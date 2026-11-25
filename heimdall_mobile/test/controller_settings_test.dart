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
      settings: const AppSettings(),
      store: SettingsStore(),
      clientFactory: (url) => ApiClient(url, transport: transport),
    );
    addTearDown(c.dispose);
    return c;
  }

  test('settings persist across repository instances', () async {
    expect((await SettingsStore().load()).refreshSeconds, 5);
    await SettingsStore().save(
      const AppSettings(baseUrl: 'http://100.64.0.2:8765', refreshSeconds: 15),
    );
    final loaded = await SettingsStore().load();
    expect(loaded.baseUrl, 'http://100.64.0.2:8765');
    expect(loaded.refreshSeconds, 15);
  });

  test('persistent settings rejects out-of-range intervals', () async {
    await expectLater(
      SettingsStore().save(const AppSettings(refreshSeconds: 0)),
      throwsA(isA<ApiException>()),
    );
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
    await c.saveSettings(const AppSettings(baseUrl: 'http://100.64.0.3:8765'));
    gate.complete();
    await request;
    expect(c.snapshot, isNull);
    expect(c.lastRefresh, isNull);
  });
}
