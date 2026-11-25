import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:heimdall_mobile/data/api_client.dart';

import 'support.dart';

void main() {
  test(
    'every endpoint carries Bearer authorization, never query credentials',
    () async {
      final transport = FixtureTransport();
      await ApiClient(
        'https://realm.example.com',
        token: testToken,
        transport: transport,
      ).snapshot();
      expect(transport.requestHeaders, hasLength(6));
      expect(
        transport.requestHeaders.every(
          (headers) => headers['Authorization'] == 'Bearer $testToken',
        ),
        true,
      );
    },
  );

  test('missing token fails locally without sending a request', () async {
    final transport = FixtureTransport();
    await expectLater(
      ApiClient('https://realm.example.com', transport: transport).health(),
      throwsA(
        isA<ApiException>().having(
          (e) => e.requiresSettings,
          'requires settings',
          true,
        ),
      ),
    );
    expect(transport.calls, 0);
  });

  test('remote HTTP and misleading loopback names are rejected', () {
    for (final url in [
      'http://example.com',
      'http://100.64.0.1:8765',
      'http://192.168.1.2:8765',
      'http://localhost.example.com',
      'http://10.0.2.2.example.com',
      'https://example.com:70000',
      'https://example.com?token=secret',
      'https://user:secret@example.com',
    ]) {
      expect(() => normalizeBaseUrl(url), throwsFormatException);
    }
    for (final url in [
      'http://localhost:8765',
      'http://127.0.0.1:8765',
      'http://10.0.2.2:8765',
    ]) {
      expect(normalizeBaseUrl(url), url);
    }
    expect(
      normalizeBaseUrl('https://new-realm.example.com/'),
      'https://new-realm.example.com',
    );
  });

  test('real transport sends authorization and refuses redirects', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var requests = 0;
    String? authorization;
    final listener = server.listen((request) async {
      requests++;
      authorization = request.headers.value('authorization');
      if (request.uri.path == '/api/v1/health') {
        request.response.write(jsonEncode(fixtures()['health']));
      } else {
        request.response.statusCode = 302;
        request.response.headers.set('location', '/api/v1/health');
      }
      await request.response.close();
    });
    addTearDown(() async {
      await listener.cancel();
      await server.close(force: true);
    });
    final base = 'http://127.0.0.1:${server.port}';
    final api = ApiClient(base, token: testToken);
    expect((await api.health()).backend, 'available');
    expect(authorization, 'Bearer $testToken');
    await expectLater(
      const HttpTransport().get(
        Uri.parse('$base/redirect'),
        headers: {'Authorization': 'Bearer $testToken'},
      ),
      throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 302)),
    );
    expect(requests, 2);
  });

  test(
    'authentication, rate limit and unavailable tunnel errors are actionable',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final listener = server.listen((request) async {
        request.response.statusCode = int.parse(request.uri.path.substring(1));
        request.response.headers.set('retry-after', '45');
        await request.response.close();
      });
      addTearDown(() async {
        await listener.cancel();
        await server.close(force: true);
      });
      final base = 'http://127.0.0.1:${server.port}';
      for (final status in [401, 403]) {
        await expectLater(
          const HttpTransport().get(Uri.parse('$base/$status')),
          throwsA(
            isA<ApiException>()
                .having((e) => e.requiresSettings, 'requires settings', true)
                .having(
                  (e) => e.message,
                  'message',
                  contains('Authentication failed'),
                ),
          ),
        );
      }
      await expectLater(
        const HttpTransport().get(Uri.parse('$base/429')),
        throwsA(
          isA<ApiException>().having(
            (e) => e.retryAfterSeconds,
            'retry-after',
            45,
          ),
        ),
      );
      for (final status in [404, 410, 502, 503, 530]) {
        await expectLater(
          const HttpTransport().get(Uri.parse('$base/$status')),
          throwsA(
            isA<ApiException>().having(
              (e) => e.message,
              'message',
              contains('address changed'),
            ),
          ),
        );
      }
    },
  );
}
