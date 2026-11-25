import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heimdall_mobile/data/api_client.dart';
import 'package:heimdall_mobile/data/models.dart';
import 'package:heimdall_mobile/data/settings.dart';
import 'package:heimdall_mobile/state/realm_controller.dart';

import 'support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Map<String, dynamic> saved = {};
  setUp(() {
    saved = {};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SettingsStore.channel, (call) async {
          if (call.method == 'load') return saved;
          if (call.method == 'save') {
            saved = Map<String, dynamic>.from(call.arguments as Map);
            return true;
          }
          throw PlatformException(code: 'unknown');
        });
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SettingsStore.channel, null),
  );

  RealmController controller(FixtureTransport transport) {
    final c = RealmController(
      settings: const AppSettings(authToken: testToken),
      store: SettingsStore(),
      clientFactory: (url, token) =>
          ApiClient(url, token: token, transport: transport),
    );
    addTearDown(c.dispose);
    return c;
  }

  test('settings persist across repository instances', () async {
    expect((await SettingsStore().load()).refreshSeconds, 5);
    await SettingsStore().save(
      const AppSettings(
        baseUrl: 'https://realm.example.com',
        refreshSeconds: 15,
        authToken: testToken,
      ),
    );
    final loaded = await SettingsStore().load();
    expect(loaded.baseUrl, 'https://realm.example.com');
    expect(loaded.refreshSeconds, 15);
    expect(loaded.authToken, testToken);
  });

  test('persistent settings rejects out-of-range intervals', () async {
    await expectLater(
      SettingsStore().save(
        const AppSettings(refreshSeconds: 0, authToken: testToken),
      ),
      throwsA(isA<ApiException>()),
    );
  });

  test('secure storage failures do not fall back to plaintext', () async {
    var calls = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SettingsStore.channel, (call) async {
          calls++;
          throw PlatformException(
            code: 'secure_storage_failed',
            message: 'sensitive native diagnostic',
          );
        });
    await expectLater(
      SettingsStore().save(const AppSettings(authToken: testToken)),
      throwsA(
        isA<ApiException>().having(
          (e) => e.message,
          'safe message',
          contains('Secure credential storage'),
        ),
      ),
    );
    expect(calls, 1);
  });

  test(
    'lost Keystore credential is represented as unavailable, never ciphertext',
    () async {
      saved = {
        'api_base_url': 'https://realm.example.com',
        'auth_token': '',
        'credential_error': true,
      };
      final settings = await SettingsStore().load();
      expect(settings.authToken, isEmpty);
      expect(settings.credentialsUnavailable, true);
      expect(settings.baseUrl, 'https://realm.example.com');
    },
  );

  testWidgets(
    'authentication errors pause automatic polling until settings change',
    (tester) async {
      final transport = FixtureTransport()
        ..failure = const ApiException(
          'Authentication failed.',
          statusCode: 401,
          requiresSettings: true,
        );
      final c = controller(transport);
      c.start();
      await tester.pump();
      expect(c.error, contains('Authentication failed'));
      final calls = transport.calls;
      await tester.pump(const Duration(seconds: 30));
      expect(transport.calls, calls);
      c.setForeground(false);
    },
  );

  testWidgets('rate limiting honors server retry delay', (tester) async {
    final transport = FixtureTransport()
      ..failure = const ApiException(
        'Too many requests.',
        statusCode: 429,
        retryAfterSeconds: 45,
      );
    final c = controller(transport);
    c.start();
    await tester.pump();
    final calls = transport.calls;
    await tester.pump(const Duration(seconds: 30));
    expect(transport.calls, calls);
    await tester.pump(const Duration(seconds: 15));
    expect(transport.calls, greaterThan(calls));
    c.setForeground(false);
  });

  test('successful loading publishes a complete snapshot', () async {
    final c = controller(FixtureTransport());
    await c.refresh();
    expect(c.snapshot!.online.single.id, 1);
    expect(c.lastRefresh, isNotNull);
    expect(c.error, isNull);
    expect(c.busy, false);
  });

  test('empty player lists are valid data', () async {
    final data = fixtures();
    data['players']['data'] = <Json>[];
    data['players/online']['data'] = <Json>[];
    final c = controller(FixtureTransport(data));
    await c.refresh();
    expect(c.snapshot!.online, isEmpty);
    expect(c.error, isNull);
  });

  test('failure retains last successful data and marks it stale', () async {
    final transport = FixtureTransport();
    final c = controller(transport);
    await c.refresh();
    final previous = c.snapshot;
    final time = c.lastRefresh;
    transport.fail = true;
    await c.refresh();
    expect(c.snapshot, same(previous));
    expect(c.lastRefresh, time);
    expect(c.stale, true);
    expect(c.error, contains('connection failure'));
  });

  test('initial connection failure does not invent data', () async {
    final c = controller(FixtureTransport()..fail = true);
    await c.refresh();
    expect(c.snapshot, isNull);
    expect(c.error, isNotNull);
  });

  test('overlapping refresh calls share one set of requests', () async {
    final gate = Completer<void>();
    final transport = FixtureTransport()..gate = gate.future;
    final c = controller(transport);
    final first = c.refresh();
    final second = c.refresh();
    expect(transport.calls, 6);
    gate.complete();
    await Future.wait([first, second]);
    expect(transport.calls, 6);
  });

  testWidgets('polling pauses in background and history, resumes in Realm', (
    tester,
  ) async {
    final transport = FixtureTransport();
    final c = controller(transport);
    c.start();
    await tester.pump();
    expect(transport.calls, 6);
    c.setForeground(false);
    await tester.pump(const Duration(seconds: 20));
    expect(transport.calls, 6);
    c.setForeground(true);
    await tester.pump();
    expect(transport.calls, 12);
    c.selectDestination(1);
    await tester.pump(const Duration(seconds: 20));
    expect(transport.calls, 12);
    c.selectDestination(0);
    await tester.pump();
    expect(transport.calls, 18);
    await tester.pump(const Duration(seconds: 5));
    expect(transport.calls, 24);
    c.setForeground(false);
  });

  test('changing server drops obsolete responses', () async {
    final gate = Completer<void>();
    final transport = FixtureTransport()..gate = gate.future;
    final c = controller(transport);
    c.selectDestination(2);
    final request = c.refresh();
    await c.saveSettings(
      const AppSettings(
        baseUrl: 'https://new-realm.example.com',
        authToken: testToken,
      ),
    );
    gate.complete();
    await request;
    expect(c.snapshot, isNull);
    expect(c.lastRefresh, isNull);
  });
}
