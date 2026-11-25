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
an editable base URL, connection test, a refresh interval from 2 to 300 seconds
(default 5), and app version. Save before returning to Realm.

Local settings use Android's private `SharedPreferences` through a small
`com.heimdall/settings` platform channel. Saving both values is atomic and
runs off the platform UI thread. No preferences plugin or Windows Developer
Mode is required. Settings persist across app restarts; clearing application
data/uninstalling removes them. This assignment targets Android: the storage
bridge is not implemented on the other template platforms.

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
* Changing the server URL clears data from the previous server and discards
  responses still in flight from it. A connection test confirms backend/database
  availability, independently of game-server initialization.

## Android networking and private access

The main manifest declares internet permission. Cleartext HTTP is allowed only
in the **debug** manifest's network-security configuration, for the exact hosts
`10.0.2.2`, `127.0.0.1`, and `localhost`. There is no global cleartext allowance
and no cleartext override for release builds.

For a physical device/production remote access, use a **private Tailscale HTTPS
endpoint** forwarding to the backend's localhost port, then save that HTTPS base
URL in Settings. Use a trusted certificate. Tailscale routing alone does not
make a `127.0.0.1` listener remotely reachable; a private proxy/Serve endpoint
must forward to it. No Tailscale setup, backend rebinding, firewall/router change,
or public ingress is performed here. If testing HTTP to a particular private
Tailscale address before HTTPS is available, add only that exact host to the
debug domain list and rebuild. Editing the URL alone cannot bypass Android's
cleartext restriction. Never configure router port forwarding.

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
persistence, navigation, and narrow-screen/large-text layout. The native settings
channel is mocked in Flutter tests; a device launch is still needed to exercise
the installed app's Android storage and real network route end to end.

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
* `test/`: contract fixtures, model/network, controller/settings, and widget tests.
