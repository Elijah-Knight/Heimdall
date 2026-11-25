# Heimdall · Guardian of the Realm

Private Android Valheim companion using Material 3, forest-green surfaces,
antique-gold accents, and a vector guardian crest. Realm, History, and Settings
are the three primary destinations. No raw platform IDs are displayed.

## Launch

Use Flutter 3.50.1 / Dart 3.14 or a compatible newer stable SDK and Android SDK
with a configured emulator. The project aligns its Android Gradle Plugin and
Gradle wrapper with the installed Flutter SDK's template (9.3.1 / 9.5.0).
The standalone `material_ui` package is used per the
[Flutter Material migration guide](https://docs.flutter.dev/release/breaking-changes/material-ui-and-cupertino-ui).

Start the backend on localhost using `../backend/README.md`, then:

```powershell
flutter pub get
flutter devices
flutter run
```

The default API base URL is **http://10.0.2.2:8765**. Android emulators route
this address to the development host's localhost interface. Settings offers
an editable base URL, obscured token entry, authenticated connection test,
a refresh interval from 2 to 300 seconds (default 5), and app version. For
remote access, enter cloudflared's current HTTPS URL and your backend token.
Save before returning to Realm. Full installation and tunnel steps are in
the [root README](../README.md).

Connection settings use the existing `com.heimdall/settings` platform channel.
The token is encrypted using AES-256-GCM with a random IV and authenticated
context. Its nonexportable encryption key is created in Android Keystore
(hardware protection depends on the device). Only versioned ciphertext and IV
are saved to Android private preferences; URL and refresh interval are not
secret and remain ordinary preferences. The key is never serialized into the
app's files. See [Android Keystore](https://developer.android.com/privacy-and-security/keystore).

Saving URL, interval, and encrypted token is atomic. Encryption and disk work
run on a serialized background executor. Decryption/key errors return an empty,
unavailable credential; neither Dart nor Android falls back to plaintext.
Backup and device-transfer exclusions prevent restoring ciphertext without its
device key. No native storage plugin or Windows symlink support is required.
Settings persist across app restarts; clearing data/uninstalling removes them.
The bridge targets Android; other template platforms are not supported.

## Behavior

* Realm shows server/world labels, online/starting/offline/unknown availability,
  reported count/capacity, observed player sessions, live elapsed estimates,
  recent join/departure activity, and last successful refresh. Manual refresh
  and pull-to-refresh are supported. Counts remain labeled as reported evidence.
* Player names appear only from a session-linked character observation. Inferred
  links are labeled. Unidentified players appear as “Unnamed traveler.” Uncertain
  presence stays explicit; a running server process does not identify a player.
* History displays sessions and reverse-order activity, with incremental loading
  of 50 records per endpoint. Inferred and unknown endings have distinct labels;
  estimated durations are not shown as confirmed departure times. On a busy
  server, offset pagination may shift between requests; duplicate IDs are removed.
* Polling runs only while Realm is visible and the app is in the foreground.
  Backgrounding pauses timers; returning to Realm or resuming triggers refresh.
  Overlapping refreshes share one request group. A one-second foreground timer
  updates durations locally, without additional network traffic.
* Requests have an eight-second deadline, including response reading. All six
  existing endpoints are consumed with the backend's `data` and `pagination`
  envelopes. Independent requests run together. A snapshot is published only
  when all required responses succeed. Last successful data and refresh time
  survive temporary network errors, with a visible stale-data banner. Data is
  retained in memory, not cached on disk across app restarts.
* UTC timestamps are parsed as instants and displayed in the device's local
  timezone. Missing timestamps stay unknown. Durations freeze at the last
  refresh while data is stale. History refresh is manual to keep reading stable.
* Changing the server URL or token clears the previous snapshot and discards
  obsolete responses in flight. Test Connection uses the currently entered URL
  and token before saving, and confirms backend/database availability separately
  from game-server initialization.
* Every endpoint, including health, sends `Authorization: Bearer ...`. An absent
  or malformed token fails locally. Authentication errors pause automatic polling
  until correction/manual refresh; 429 responses delay polling using Retry-After.
  Tokens are never placed in query strings or included in diagnostic messages.

## Android networking and private access

The main manifest declares internet permission. Cleartext HTTP is allowed only
in the **debug** manifest's network-security configuration, for the exact hosts
`10.0.2.2`, `127.0.0.1`, and `localhost`. There is no global cleartext allowance
and no cleartext override for release builds.

For physical-device remote access, manually run `cloudflared tunnel --url
http://127.0.0.1:8765` on the server host and configure its generated HTTPS base
URL in the app. URLs may change each time the Quick Tunnel starts. Update the
saved address after a restart; no hostname is hardcoded and no rebuild is needed.
Quick Tunnels are temporary development endpoints with no uptime guarantee.
See the [Cloudflare Quick Tunnel guide](https://developers.cloudflare.com/tunnel/get-started/quick-tunnels/).

Dart validates the URL independently of Android's policy: HTTPS is required for
remote hosts. Exact loopback/emulator HTTP addresses are accepted only in debug
builds. Query strings, credentials embedded in URLs, fragments, invalid ports,
and non-root paths are rejected. HttpClient keeps standard TLS verification;
redirects are not followed so credentials cannot be forwarded to another host.
Errors distinguish invalid credentials, rate limits, certificate problems, and
unavailable/expired tunnel addresses. No tunnel, router forwarding, mobile VPN,
backend rebinding, or certificate bypass is configured automatically.

## Test and build

```powershell
flutter analyze
flutter test
flutter build apk --debug
```

APK output: `build/app/outputs/flutter-apk/app-debug.apk`. Install/run with
`flutter run -d <android-device-id>` or use `flutter install --debug` for a
connected Android device. The app version in `lib/data/settings.dart` matches
`pubspec.yaml` (1.0.0+1); update both when incrementing the version.

Tests cover all six API response shapes, unknown availability, identity/session
uncertainty, empty lists, successful loading, stale data retention, failures,
timeouts, nonoverlapping refreshes, lifecycle polling, formatting, settings
persistence, navigation, and narrow-screen/large-text layout. Security tests cover
authenticated headers, token validation, secure-channel errors, HTTPS policy,
redirect rejection, auth errors, and Retry-After behavior. Native Keystore tests
run on an emulator and verify encrypted persistence, random IVs, ciphertext
tampering, and key loss. Public tunnel connectivity still requires your manual
launch and authenticated Test Connection; no public tunnel is activated by tests.

`test/fixtures/api.json` is exported from actual FastAPI responses using a
temporary synthetic log/database. Regenerate from `backend/` with:

```powershell
.\.venv\Scripts\python.exe -m scripts.export_mobile_fixtures
```

## Source layout

* `lib/data/`: typed models, HTTP transport/client, settings channel.
* `lib/state/`: refresh lifecycle, retained data, pagination, settings changes.
* `lib/ui/`: theme, crest/components, formatting, Realm/History/Settings, shell.
* `android/app/src/main/`: application name, permission, settings bridge.
* `android/app/src/debug/`: narrowly scoped emulator HTTP configuration.
* `android/app/src/androidTest/`: actual Android Keystore persistence tests with isolated keys/preferences.
* `test/`: contract fixtures, model/network, controller/settings, and widget tests.
