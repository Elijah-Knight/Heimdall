import 'package:material_ui/material_ui.dart';

import '../data/api_client.dart';
import '../data/settings.dart';
import '../state/realm_controller.dart';
import 'components.dart';
import 'theme.dart';

class SettingsScreen extends StatefulWidget {
  final RealmController controller;
  const SettingsScreen({super.key, required this.controller});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _url, _interval, _token;
  bool _busy = false;
  String? _message;
  @override
  void initState() {
    super.initState();
    _url = TextEditingController(text: widget.controller.settings.baseUrl);
    _token = TextEditingController(text: widget.controller.settings.authToken);
    _interval = TextEditingController(
      text: '${widget.controller.settings.refreshSeconds}',
    );
  }

  @override
  void dispose() {
    _url.dispose();
    _interval.dispose();
    _token.dispose();
    super.dispose();
  }

  Future<void> _saveOrTest(bool test) async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final url = normalizeBaseUrl(_url.text);
      if (test) {
        final health = await widget.controller
            .clientFactory(url, _token.text.trim())
            .health();
        if (health.backend != 'available' || health.database != 'available') {
          throw const ApiException('Backend is not ready.');
        }
        if (mounted) {
          setState(
            () => _message = 'Connected to Heimdall. Backend available; game availability is shown in Realm.',
          );
        }
      } else {
        await widget.controller.saveSettings(
          AppSettings(
            baseUrl: url,
            refreshSeconds: int.parse(_interval.text),
            authToken: _token.text.trim(),
          ),
        );
        if (mounted) {
          setState(() => _message = 'Settings saved on this device.');
        }
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => _message = e is ApiException
              ? e.message
              : 'Could not complete this request. Please try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PageBody(
    children: [
      const SectionTitle(
        'Keep your watch',
        caption: 'A private connection to your realm',
      ),
      RealmCard(
        child: Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Realm service',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 20),
              TextFormField(
                controller: _url,
                key: const Key('api-url'),
                autocorrect: false,
                enableSuggestions: false,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: 'API base URL',
                  hintText: 'http://10.0.2.2:8765',
                ),
                validator: (value) {
                  try {
                    normalizeBaseUrl(value ?? '');
                    return null;
                  } on FormatException catch (e) {
                    return e.message;
                  }
                },
              ),
              const SizedBox(height: 12),
              const Text(
                'Use the HTTPS URL printed by cloudflared. Quick Tunnel addresses change when the tunnel restarts. Emulator development: http://10.0.2.2:8765.',
                style: TextStyle(
                  color: secondaryText,
                  fontSize: 12,
                  height: 1.6,
                ),
              ),
              const SizedBox(height: 24),
              TextFormField(
                controller: _token,
                key: const Key('auth-token'),
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                enableIMEPersonalizedLearning: false,
                keyboardType: TextInputType.visiblePassword,
                decoration: const InputDecoration(
                  labelText: 'Authentication token',
                  helperText: 'Stored encrypted with Android Keystore',
                ),
                validator: (value) => validTokenFormat((value ?? '').trim())
                    ? null
                    : 'Enter the 64-character token from your backend.',
              ),
              if (widget.controller.settings.credentialsUnavailable)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: Text(
                    'The saved token could not be decrypted. Re-enter it and save.',
                    style: TextStyle(color: gold),
                  ),
                ),
              const SizedBox(height: 24),
              TextFormField(
                controller: _interval,
                key: const Key('refresh-interval'),
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Refresh interval (seconds)',
                  helperText: '2–300 seconds · defaults to 5',
                ),
                validator: (value) {
                  final n = int.tryParse(value ?? '');
                  return n == null || n < 2 || n > 300
                      ? 'Choose between 2 and 300 seconds.'
                      : null;
                },
              ),
              const SizedBox(height: 24),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  FilledButton.icon(
                    onPressed: _busy ? null : () => _saveOrTest(false),
                    icon: const Icon(Icons.check),
                    label: const Text('Save settings'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : () => _saveOrTest(true),
                    icon: const Icon(Icons.link),
                    label: const Text('Test connection'),
                  ),
                ],
              ),
              if (_busy)
                const Padding(
                  padding: EdgeInsets.only(top: 16),
                  child: LinearProgressIndicator(),
                ),
              if (_message != null)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Text(_message!, style: const TextStyle(color: gold)),
                ),
            ],
          ),
        ),
      ),
      const SectionTitle('About the guardian'),
      const RealmCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Heimdall',
              style: TextStyle(color: gold, fontSize: 20, fontFamily: 'serif'),
            ),
            SizedBox(height: 6),
            Text(
              'Guardian of the Realm',
              style: TextStyle(color: secondaryText),
            ),
            SizedBox(height: 16),
            Text('Version $appVersion'),
            SizedBox(height: 12),
            Text(
              'Your realm, quietly observed. Player names and departure times retain the uncertainty of the server’s evidence.',
              style: TextStyle(color: secondaryText, fontSize: 12, height: 1.7),
            ),
          ],
        ),
      ),
    ],
  );
}
