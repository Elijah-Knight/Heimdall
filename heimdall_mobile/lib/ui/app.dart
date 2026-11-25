import 'package:material_ui/material_ui.dart';

import '../state/realm_controller.dart';
import 'history_screen.dart';
import 'realm_screen.dart';
import 'settings_screen.dart';
import 'theme.dart';

class HeimdallApp extends StatefulWidget {
  final RealmController controller;
  final String? startupWarning;
  const HeimdallApp({super.key, required this.controller, this.startupWarning});
  @override
  State<HeimdallApp> createState() => _HeimdallAppState();
}

class _HeimdallAppState extends State<HeimdallApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.controller.start();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      widget.controller.setForeground(state == AppLifecycleState.resumed);
  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Heimdall',
    debugShowCheckedModeBanner: false,
    theme: heimdallTheme(),
    home: AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final c = widget.controller;
        return Scaffold(
          appBar: AppBar(
            title: const Text(
              'H E I M D A L L',
              style: TextStyle(fontSize: 13),
            ),
            centerTitle: true,
            leading: const Icon(Icons.shield_outlined, size: 20),
            actions: [
              IconButton(
                tooltip: 'Refresh',
                onPressed: c.busy ? null : c.refresh,
                icon: const Icon(Icons.refresh, size: 21),
              ),
            ],
          ),
          body: SafeArea(
            child: Column(
              children: [
                if (c.busy) const LinearProgressIndicator(minHeight: 2),
                if (widget.startupWarning != null)
                  _Banner(widget.startupWarning!),
                if (c.error != null)
                  _Banner(
                    '${c.snapshot == null ? 'Connection unavailable' : 'Showing stale data'} · ${c.error}',
                  ),
                if (c.error == null && c.snapshot != null && c.stale)
                  const _Banner(
                    'Showing the last successful refresh. Refresh to update.',
                  ),
                Expanded(
                  child: IndexedStack(
                    index: c.destination,
                    children: [
                      RealmScreen(controller: c),
                      HistoryScreen(controller: c),
                      SettingsScreen(controller: c),
                    ],
                  ),
                ),
              ],
            ),
          ),
          bottomNavigationBar: DecoratedBox(
            decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: border)),
            ),
            child: NavigationBar(
              selectedIndex: c.destination,
              onDestinationSelected: c.selectDestination,
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.shield_outlined),
                  selectedIcon: Icon(Icons.shield),
                  label: 'Realm',
                ),
                NavigationDestination(
                  icon: Icon(Icons.menu_book_outlined),
                  selectedIcon: Icon(Icons.menu_book),
                  label: 'History',
                ),
                NavigationDestination(
                  icon: Icon(Icons.tune),
                  label: 'Settings',
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

class _Banner extends StatelessWidget {
  final String message;
  const _Banner(this.message);
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
    color: surface,
    child: Text(
      message,
      style: const TextStyle(color: gold, fontSize: 12, height: 1.5),
    ),
  );
}
