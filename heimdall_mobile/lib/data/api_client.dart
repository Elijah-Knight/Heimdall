import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'models.dart';

class ApiException implements Exception {
  final String message;
  final int? statusCode, retryAfterSeconds;
  final bool requiresSettings;
  const ApiException(
    this.message, {
    this.statusCode,
    this.retryAfterSeconds,
    this.requiresSettings = false,
  });
  @override
  String toString() => message;
}

abstract class ApiTransport {
  Future<Json> get(Uri uri, {Map<String, String> headers = const {}});
}

class HttpTransport implements ApiTransport {
  final Duration timeout;
  const HttpTransport({this.timeout = const Duration(seconds: 8)});

  @override
  Future<Json> get(Uri uri, {Map<String, String> headers = const {}}) async {
    normalizeBaseUrl(
      uri.origin,
    ); // Enforce transport policy even outside ApiClient.
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      return await (() async {
        final request = await client.getUrl(uri);
        request.followRedirects =
            false; // Never forward a bearer token to a redirect target.
        request.headers.set(HttpHeaders.acceptHeader, 'application/json');
        headers.forEach(request.headers.set);
        final response = await request.close();
        if (response.statusCode == 401 || response.statusCode == 403) {
          throw ApiException(
            'Authentication failed. Check or replace the token in Settings.',
            statusCode: response.statusCode,
            requiresSettings: true,
          );
        }
        if (response.statusCode == 429) {
          final retry =
              int.tryParse(response.headers.value('retry-after') ?? '') ?? 60;
          throw ApiException(
            'Too many requests. Wait before refreshing or increase the refresh interval.',
            statusCode: 429,
            retryAfterSeconds: retry.clamp(1, 3600),
          );
        }
        if (response.statusCode >= 300 && response.statusCode < 400 ||
            [404, 410, 502, 503, 530].contains(response.statusCode)) {
          throw ApiException(
            'Tunnel unavailable or address changed. Check the backend and cloudflared, then update the HTTPS URL in Settings.',
            statusCode: response.statusCode,
          );
        }
        if (response.statusCode != 200) {
          throw ApiException(
            'The realm service returned HTTP ${response.statusCode}.',
          );
        }
        final body = await utf8.decoder.bind(response).join();
        final decoded = jsonDecode(body);
        if (decoded is! Json || !decoded.containsKey('data')) {
          throw const ApiException(
            'The server response was not a Heimdall response.',
          );
        }
        return decoded;
      })().timeout(timeout);
    } on TimeoutException {
      throw const ApiException(
        'Connection timed out. Check connectivity, the backend, and the current tunnel URL in Settings.',
      );
    } on HandshakeException {
      throw const ApiException(
        'HTTPS certificate verification failed. Check the address and device clock.',
        requiresSettings: true,
      );
    } on SocketException {
      throw const ApiException(
        'Could not reach the realm service. Check connectivity; if the Quick Tunnel restarted, update its HTTPS URL in Settings.',
      );
    } on FormatException {
      throw const ApiException(
        'The address did not return a Heimdall response. Check the current tunnel URL in Settings.',
      );
    } on HttpException {
      throw const ApiException(
        'The connection to the realm service was interrupted.',
      );
    } finally {
      client.close(force: true);
    }
  }
}

String normalizeBaseUrl(String text) {
  final uri = Uri.tryParse(text.trim());
  if (uri == null ||
      !['http', 'https'].contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.port < 1 ||
      uri.port > 65535 ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      (uri.path != '' && uri.path != '/')) {
    throw const FormatException(
      'Enter an http:// or https:// server address, without a path.',
    );
  }
  if (uri.scheme != 'https' &&
      !(kDebugMode &&
          const {
            'localhost',
            '127.0.0.1',
            '10.0.2.2',
          }.contains(uri.host.toLowerCase()))) {
    throw const FormatException(
      'Remote connections require HTTPS. HTTP is limited to localhost and the emulator in debug builds.',
    );
  }
  return uri.replace(path: '').toString();
}

bool validTokenFormat(String token) =>
    RegExp(r'^[0-9a-f]{64}$').hasMatch(token);

class ApiClient {
  final String baseUrl;
  final ApiTransport transport;
  final String token;
  ApiClient(
    String baseUrl, {
    this.token = '',
    this.transport = const HttpTransport(),
  }) : baseUrl = normalizeBaseUrl(baseUrl);

  Future<Json> _get(String path, [Map<String, String>? query]) async {
    if (!validTokenFormat(token)) {
      throw const ApiException(
        'Enter the 64-character authentication token in Settings.',
        requiresSettings: true,
      );
    }
    return transport.get(
      Uri.parse('$baseUrl/api/v1/$path').replace(queryParameters: query),
      headers: {'Authorization': 'Bearer $token'},
    );
  }

  Future<Health> health() async =>
      Health.fromJson((await _get('health'))['data'] as Json);
  Future<ServerStatus> status() async =>
      ServerStatus.fromJson((await _get('server/status'))['data'] as Json);

  Future<PageResult<T>> _page<T>(
    String path,
    T Function(Json) parse,
    int offset,
    int limit,
  ) async {
    final json = await _get(path, {'offset': '$offset', 'limit': '$limit'});
    final page = json['pagination'] as Json;
    return PageResult(
      objects(json['data']).map(parse).toList(),
      page['limit'] as int,
      page['offset'] as int,
    );
  }

  Future<PageResult<Player>> players({
    bool online = false,
    int offset = 0,
    int limit = 100,
  }) => _page(
    online ? 'players/online' : 'players',
    Player.fromJson,
    offset,
    limit,
  );
  Future<PageResult<Session>> sessions({int offset = 0, int limit = 50}) =>
      _page('sessions', Session.fromJson, offset, limit);
  Future<PageResult<Activity>> activity({int offset = 0, int limit = 50}) =>
      _page('activity', Activity.fromJson, offset, limit);

  Future<List<Player>> _allPlayers(bool online) async {
    final result = <Player>[];
    while (true) {
      final page = await players(
        online: online,
        offset: result.length,
        limit: 500,
      );
      result.addAll(page.items);
      if (!page.hasMore) return result;
    }
  }

  Future<RealmSnapshot> snapshot() async {
    final results = await Future.wait<Object>([
      health(),
      status(),
      _allPlayers(false),
      _allPlayers(true),
      sessions(),
      activity(),
    ]);
    return RealmSnapshot(
      results[0] as Health,
      results[1] as ServerStatus,
      results[2] as List<Player>,
      results[3] as List<Player>,
      results[4] as PageResult<Session>,
      results[5] as PageResult<Activity>,
    );
  }
}
