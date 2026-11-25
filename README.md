# Heimdall

**Guardian of the Realm** — a private Android companion for a Valheim dedicated
server. Python/FastAPI/SQLite observes the server; Flutter displays the realm,
players, session history, and recent activity. It performs no server administration.

## Run the backend

From `backend/`:

```powershell
.\.venv\Scripts\python.exe -m pip install -r requirements-dev.txt
# On first setup only: Copy-Item .env.example .env
# Configure your log path and LOG_TIMEZONE=America/Chicago in .env.
.\.venv\Scripts\python.exe -m heimdall
```

It binds to `127.0.0.1:8765`. See [backend setup and evidence semantics](backend/README.md)
for Python environment creation, process detection, timezone compatibility, and
API details. Existing private configuration is preserved.

## Run the Android app

From `heimdall_mobile/`, with a running Android emulator:

```powershell
flutter pub get
flutter run
```

Settings defaults to `http://10.0.2.2:8765`, the emulator's route to the host.
The app uses a five-second refresh interval while Realm is visible and the
application is in the foreground. See [mobile setup](heimdall_mobile/README.md)
for debug builds, private Tailscale access, and cleartext restrictions.

## Verify

```powershell
# backend/
.\.venv\Scripts\python.exe -m pytest -q
# heimdall_mobile/
flutter analyze
flutter test
flutter build apk --debug
```

All automated tests use synthetic server data. Actual Valheim installations,
startup scripts, and world files are not modified. No public hosting, port
forwarding, account system, or server-control actions are configured.
