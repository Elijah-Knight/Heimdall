# Heimdall

**Guardian of the Realm** — a private Android companion for observing a Valheim
dedicated server. FastAPI/SQLite tracks log evidence, Windows process continuity,
players, and sessions; Flutter presents Realm, History, and Settings.

Remote access uses an authenticated HTTPS API through a manually started
Cloudflare Quick Tunnel. It needs no mobile VPN, router port forwarding, or
publicly bound backend. Nothing here creates or starts a tunnel automatically,
or modifies Playit.gg, the Valheim installation, startup script, or world files.

## 1. Configure and launch the backend

From `backend/` in PowerShell, reuse your Python 3.12 virtual environment:

```powershell
.\.venv\Scripts\python.exe -m pip install -r requirements-dev.txt
if (-not (Test-Path .env)) { Copy-Item .env.example .env }
.\.venv\Scripts\python.exe -c "import secrets; print(secrets.token_hex(32))"
```

The last command deliberately displays a newly generated secret so you can
configure it. It draws 32 cryptographically random bytes (256 bits); do not use
a password, repeated string, or committed test token. Store the result privately
and edit your existing `backend/.env` without overwriting the other settings:

```dotenv
HEIMDALL_API_TOKEN=<paste-the-generated-64-lowercase-hexadecimal-characters>
API_HOST=127.0.0.1
API_PORT=8765
LOG_TIMEZONE=America/Chicago
```

The placeholder above is intentionally invalid. All endpoints, including health,
require the same token in `Authorization: Bearer ...`. Startup refuses a missing
or invalid token. Credentials are not embedded in source, the APK, or a URL.
`.env`, databases, private logs, keys, and tunnel credential directories are
excluded from Git. The existing private `.env` is not changed by this assignment.

Launch (or restart an older backend from its terminal) after configuration:

```powershell
.\.venv\Scripts\python.exe -m heimdall
```

Leave this terminal running. The backend listens on **127.0.0.1:8765**. Browsing
`/api/v1/health` without credentials now returns **401**, which is expected.
`/docs`, `/redoc`, and `/openapi.json` are disabled. Use the app's authenticated
Test Connection button to check backend availability.

See [backend details](backend/README.md) for initial Python environment setup,
process/timezone handling, privacy, rate limiting, and token rotation.

## 2. Install cloudflared on Windows

In another PowerShell terminal:

```powershell
winget install --id Cloudflare.cloudflared --exact
```

Reopen the terminal if PATH changed, then verify:

```powershell
cloudflared --version
```

The package is listed in [Microsoft's WinGet manifests](https://github.com/microsoft/winget-pkgs/tree/master/manifests/c/Cloudflare/cloudflared).
If WinGet is unavailable, download and run the Windows installer appropriate
for your architecture from [Cloudflare's official downloads](https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/downloads/).
Windows installations require manual updates; use `winget upgrade --id
Cloudflare.cloudflared --exact` when updating a WinGet installation.

## 3. Manually start the Quick Tunnel

Keep the backend running. In a separate terminal, run:

```powershell
cloudflared tunnel --url http://127.0.0.1:8765
```

Copy the **HTTPS URL printed by cloudflared**. Do not append `/api/v1` or a
particular endpoint. No public hostname is hardcoded into Heimdall. Leave
`cloudflared` running; stop it with Ctrl+C when you want remote access to end.

Quick Tunnels require no Cloudflare account or domain, but their hostname is
temporary and changes when recreated. The URL stops working when the process
stops. The public URL is reachable by others; Heimdall's bearer authentication
protects the API. The Android-to-Cloudflare connection uses validated HTTPS;
the origin connection from cloudflared to FastAPI is localhost HTTP.
See [Cloudflare Quick Tunnels](https://developers.cloudflare.com/tunnel/get-started/quick-tunnels/).

Quick Tunnels have no uptime guarantee and are intended for testing/development.
No named tunnel, service registration, email login gate, or remote configuration
is added. The application itself can accept a stable HTTPS URL later. If a
local cloudflared config interferes with a Quick Tunnel, review it manually
against Cloudflare's instructions; do not change any existing Playit.gg setup.

## 4. Build and install the Android app

From `heimdall_mobile/` with Flutter/Android SDK installed:

```powershell
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
```

The debug APK is `heimdall_mobile/build/app/outputs/flutter-apk/app-debug.apk`.
To install it on a physical Android device, enable that device's Developer
Options and USB debugging, connect it by USB, and approve the computer's USB
debugging prompt. List devices and install to the selected physical device:

```powershell
flutter devices
flutter install --debug -d YOUR_ANDROID_DEVICE_ID
```

Alternatively, using the SDK's adb from `heimdall_mobile/`:

```powershell
$heimdallAdb = Join-Path $env:LOCALAPPDATA 'Android\sdk\platform-tools\adb.exe'
& $heimdallAdb devices
& $heimdallAdb -s YOUR_ANDROID_DEVICE_ID install -r .\build\app\outputs\flutter-apk\app-debug.apk
```

Use your actual SDK path if it differs. `-r` updates an existing installation
while preserving compatible local settings. This is a development/debug build;
release signing and distribution are outside this assignment.

## 5. Configure Android Settings

Open **Heimdall → Settings**:

1. Set **API base URL** to the current HTTPS URL printed by cloudflared.
2. Paste the same 64-character **Authentication token** from the backend's `.env`.
   Entry is obscured; the saved token is encrypted with an Android Keystore key.
3. Keep the default five-second refresh interval or choose 2–300 seconds.
4. Tap **Test connection**. It tests the entered values before saving and confirms
   backend/database availability, separately from Valheim availability.
5. Tap **Save settings**, then return to **Realm**.

Remote URLs must use HTTPS with a valid certificate. TLS certificate validation
is never disabled. Debug-only HTTP development is restricted to the exact hosts
`localhost`, `127.0.0.1`, and emulator host bridge `10.0.2.2` in both Dart and
Android network policy. LAN and other remote HTTP addresses are rejected.

When a Quick Tunnel restarts, replace **only its URL** with the new generated
HTTPS address, test, and save again. The backend token does not change merely
because a tunnel restarts. If you intentionally rotate the backend token,
restart the backend and replace the saved token on every device. No reinstall
or APK rebuild is needed to change either setting.

## Errors and limits

* **Authentication failed / 401 or 403:** check the saved token against the backend
  configuration. Automatic retries pause until settings are corrected or you
  explicitly refresh. The API itself uses 401 for missing/invalid credentials.
* **429:** wait for `Retry-After` or increase the refresh interval. Backend defaults
  allow 240 authenticated requests/minute with a burst of 30. A normal refresh
  makes six requests. The app honors the response's retry delay.
* **Unreachable, tunnel unavailable, or address changed:** check the network and
  both running terminals, then copy cloudflared's current URL into Settings.
  DNS failure alone cannot distinguish an expired address from a network outage.
* **Certificate error:** check the HTTPS URL and device clock. The app does not
  bypass certificate verification or follow redirects with credentials.
* **Saved token unavailable:** re-enter and save the token. Keystore loss or
  corrupted ciphertext fails closed; there is no plaintext fallback. If the key
  remains unusable, clear app data and configure again. Reinstallation also
  removes local settings/credentials. App backup and device transfer are disabled.

Existing successful monitoring data stays visible with a stale-data indication
during connectivity errors. Player identity and inferred/unknown session endings
retain their original uncertainty. The shared token has no automatic expiry or
individual-device revocation; rotate it manually if needed. Cloudflare terminates
public HTTPS, so it is part of the trusted transport path. Rate limiting is
bounded in-process protection, not a network-level DoS solution.

## Automated verification

```powershell
# backend/
.\.venv\Scripts\python.exe -m pytest -q
# heimdall_mobile/
flutter analyze
flutter test
flutter build apk --debug
```

Native Keystore tests also run against an Android emulator, using isolated test
preferences and keys. From `heimdall_mobile/android/` (adjust JDK/device if needed):

```powershell
$env:JAVA_HOME = Join-Path $env:ProgramFiles 'Android\Android Studio\jbr'
$env:ANDROID_SERIAL = 'emulator-5554'
.\gradlew.bat :app:connectedDebugAndroidTest
```

They verify real encrypted persistence, nonexportable keys, randomized ciphertext,
tamper rejection, and recovery after key loss. All fixtures are synthetic;
monitoring tests never write to the live Valheim log or world files. Public
Cloudflare connectivity is left for your manual tunnel launch and connection
test. See [mobile implementation details](heimdall_mobile/README.md).
