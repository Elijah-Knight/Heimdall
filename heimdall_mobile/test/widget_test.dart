import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heimdall_mobile/data/api_client.dart';
import 'package:heimdall_mobile/data/models.dart';
import 'package:heimdall_mobile/data/settings.dart';
import 'package:heimdall_mobile/state/realm_controller.dart';
import 'package:heimdall_mobile/ui/app.dart';

import 'support.dart';

void main() {
  Future<void> showApp(WidgetTester tester, FixtureTransport transport) async {
    final c = RealmController(
      settings: const AppSettings(),
      store: SettingsStore(),
      clientFactory: (url) => ApiClient(url, transport: transport),
    );
    await tester.pumpWidget(HeimdallApp(controller: c));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets(
    'Realm shows real data with unknown availability and uncertain presence',
    (tester) async {
      final data = fixtures();
      data['server/status']['data']['availability'] = 'unknown';
      await showApp(tester, FixtureTransport(data));
      expect(find.text('HEIMDALL'), findsOneWidget);
      expect(find.text('VanderBros'), findsOneWidget);
      expect(find.text('Unknown'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Olaf'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Olaf'), findsWidgets);
      expect(find.text('Presence uncertain'), findsOneWidget);
      expect(find.textContaining('Steam_'), findsNothing);
      expect(find.textContaining('ABC123'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('empty realm and history are readable and settings editable', (
    tester,
  ) async {
    final data = fixtures();
    for (final key in ['players', 'players/online', 'sessions', 'activity']) {
      data[key]['data'] = <Json>[];
    }
    await showApp(tester, FixtureTransport(data));
    await tester.scrollUntilVisible(
      find.text('No travelers observed'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('No travelers observed'), findsOneWidget);
    await tester.tap(find.text('History'));
    await tester.pump();
    expect(find.text('No sessions recorded'), findsOneWidget);
    await tester.tap(find.text('Settings'));
    await tester.pump();
    expect(find.byKey(const Key('api-url')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('api-url')), 'invalid');
    await tester.ensureVisible(find.text('Save settings'));
    await tester.tap(find.text('Save settings'));
    await tester.pump();
    expect(find.textContaining('Enter an http://'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'initial failure offers refresh and settings with no invented server',
    (tester) async {
      await showApp(tester, FixtureTransport()..fail = true);
      expect(find.textContaining('Connection unavailable'), findsOneWidget);
      expect(find.text('Awaiting the realm'), findsOneWidget);
      expect(find.text('VanderBros'), findsNothing);
      expect(find.text('Refresh realm'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('narrow screen and large text do not overflow', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await showApp(tester, FixtureTransport());
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('History'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Settings'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
