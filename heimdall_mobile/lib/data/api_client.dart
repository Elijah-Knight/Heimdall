import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'models.dart';

class ApiException implements Exception {
  final String message;
  const ApiException(this.message);
  @override
  String toString() => message;
}

abstract class ApiTransport {
  Future<Json> get(Uri uri);
}

class HttpTransport implements ApiTransport {
  final Duration timeout;
  const HttpTransport({this.timeout = const Duration(seconds: 8)});

  @override
  Future<Json> get(Uri uri) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      return await (() async {
        final request = await client.getUrl(uri);
        request.headers.set(HttpHeaders.acceptHeader, 'application/json');
        final response = await request.close();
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
        'Connection timed out. Check the server address and private connection.',
      );
    } on SocketException {
      throw const ApiException(
        'Could not reach the realm service. Check the server address and connection.',
      );
    } on FormatException {
      throw const ApiException('The server returned an unreadable response.');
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
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      (uri.path != '' && uri.path != '/')) {
    throw const FormatException(
      'Enter an http:// or https:// server address, without a path.',
    );
  }
  return uri.replace(path: '').toString();
}

class ApiClient {
  final String baseUrl;
  final ApiTransport transport;
  ApiClient(String baseUrl, {this.transport = const HttpTransport()})
    : baseUrl = normalizeBaseUrl(baseUrl);

  Future<Json> _get(String path, [Map<String, String>? query]) => transport.get(
    Uri.parse('$baseUrl/api/v1/$path').replace(queryParameters: query),
  );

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
