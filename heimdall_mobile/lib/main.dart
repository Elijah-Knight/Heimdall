import 'package:material_ui/material_ui.dart';

import 'data/settings.dart';
import 'state/realm_controller.dart';
import 'ui/app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = SettingsStore();
  AppSettings settings;
  String? warning;
  try {
    settings = await store.load();
  } catch (_) {
    settings = const AppSettings();
    warning = 'Saved settings could not be read. Using the emulator defaults.';
  }
  runApp(
    HeimdallApp(
      controller: RealmController(settings: settings, store: store),
      startupWarning: warning,
    ),
  );
}
