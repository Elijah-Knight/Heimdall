import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:heimdall_mobile/data/api_client.dart';
import 'package:heimdall_mobile/data/models.dart';
import 'package:heimdall_mobile/ui/format.dart';

import 'support.dart';

void main() {
  test('deserializes all six real backend response fixtures', () async {
    final transport = FixtureTransport();
    final data = await ApiClient(
      'http://localhost:8765',
      token: testToken,
      transport: transport,
    ).snapshot();
    expect(transport.calls, 6);
    expect(data.health.backend, 'available');
    expect(data.status.worldName, 'VanderBros');
    expect(data.online.single.characters.single.name, 'Olaf');
    expect(data.online.single.session!.connectedAt!.isUtc, true);
    expect(
      data.sessions.items.single.characters.single.sessionId,
      data.sessions.items.single.id,
    );
    expect(
      data.activity.items.first.id,
      greaterThan(data.activity.items.last.id),
    );
  });

  test('unknown availability and nullable count remain unknown', () {
    final json = fixtures()['server/status']['data'] as Json;
    json['availability'] = 'future_unknown_state';
    json['reported_player_count'] = null;
    final status = ServerStatus.fromJson(json);
    expect(status.availability, Availability.unknown);
    expect(status.reportedPlayers, isNull);
  });

  test('uncertain player presence never becomes confirmed', () {
    final json = (fixtures()['players/online']['data'] as List).single as Json;
    json['session']['state'] = 'uncertain';
    final player = Player.fromJson(json);
    expect(player.presence, 'possibly_online');
    expect(player.session!.state, 'uncertain');
    expect(player.characterFor(999), isNull);
  });

  test('inferred and unknown endings have distinct labels', () {
    final json = (fixtures()['sessions']['data'] as List).single as Json;
    json['state'] = 'ended';
    json['end_kind'] = 'inferred';
    expect(Session.fromJson(json).statusLabel, 'Ended · inferred');
    json['end_kind'] = 'unknown';
    expect(Session.fromJson(json).statusLabel, 'Ending unknown');
  });

  test('duration formatting handles unknown, negative, and long sessions', () {
    expect(formatDuration(null), 'Unknown duration');
    expect(formatDuration(const Duration(seconds: -5)), '0s');
    expect(formatDuration(const Duration(seconds: 181)), '3m 1s');
    expect(formatDuration(const Duration(hours: 27, minutes: 2)), '27h 2m');
    expect(formatTime(null), 'Time unknown');
  });

  test('base URL validation accepts private addresses and rejects paths and credentials', () {
    expect(normalizeBaseUrl(' http://10.0.2.2:8765/ '), 'http://10.0.2.2:8765');
    expect(
      normalizeBaseUrl('https://realm.example.com'),
      'https://realm.example.com',
    );
    for (final url in [
      'ftp://server',
      'server',
      'http://a/api/v1',
      'http://a?x=1',
      'http://user:secret@host',
    ]) {
      expect(() => normalizeBaseUrl(url), throwsFormatException);
    }
  });

  test(
    'HTTP transport reports invalid JSON, HTTP errors, and timeout',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final listener = server.listen((request) async {
        if (request.uri.path == '/slow') {
          await Future<void>.delayed(const Duration(milliseconds: 200));
        } else if (request.uri.path == '/error') {
          request.response.statusCode = 503;
        } else {
          request.response.write('not json');
        }
        await request.response.close();
      });
      addTearDown(() async {
        await listener.cancel();
        await server.close(force: true);
      });
      final base = 'http://127.0.0.1:${server.port}';
      const transport = HttpTransport(timeout: Duration(milliseconds: 75));
      await expectLater(
        transport.get(Uri.parse('$base/invalid')),
        throwsA(isA<ApiException>()),
      );
      await expectLater(
        transport.get(Uri.parse('$base/error')),
        throwsA(isA<ApiException>()),
      );
      await expectLater(
        transport.get(Uri.parse('$base/slow')),
        throwsA(isA<ApiException>()),
      );
    },
  );
}
