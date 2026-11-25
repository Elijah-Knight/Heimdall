# Heimdall backend

Python 3.12, FastAPI, and SQLite backend for a private Valheim companion. All
backend files are contained in `backend/`; the Android app is in `../heimdall_mobile/`.
The monitor only reads its configured log; it does not access the Valheim
installation, worlds, or Flutter application.

## Setup and startup

Run these PowerShell commands from `backend/`:

```powershell
py -3.12 -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements-dev.txt
if (-not (Test-Path .env)) { Copy-Item .env.example .env }
.\.venv\Scripts\python.exe -c "import secrets; print(secrets.token_hex(32))"
# Save the generated token as HEIMDALL_API_TOKEN in .env; enter it in Android Settings.
# Configure the log path and LOG_TIMEZONE=America/Chicago in .env.
.\.venv\Scripts\python.exe -m heimdall
```

An existing Python 3.12 virtual environment can be reused. If the `py` launcher
is unavailable, use the full path to your Python 3.12 executable for the first
command. For runtime dependencies alone, install `requirements.txt`.
That file preserves the supplied environment's pinned dependency versions;
`pyproject.toml` also declares the small set of direct runtime dependencies.

The API defaults to **http://127.0.0.1:8765**. All API endpoints, including health,
require bearer authentication. Interactive docs and `/openapi.json` are disabled.
Run one worker: each process starts a log monitor and its own rate limiter.
No server log file needs to exist at startup; the monitor retries until it
appears. SQLite tables and the database parent directory are created at startup.

The `.env` file is loaded from `backend/`, regardless of the working directory.
Existing process environment variables take precedence. Relative database and
log paths resolve against `backend/`. All paths, host settings, and server
labels are configurable so moving the backend requires configuration changes
rather than changes to source code.

| Variable | Default | Meaning |
| --- | --- | --- |
| `VALHEIM_LOG_PATH` | `C:\Heimdall\logs\valheim.log` | Read-only source log |
| `DATABASE_PATH` | `data/heimdall.db` | Persistent SQLite database |
| `SERVER_NAME` | `My server` | Configured display name |
| `WORLD_NAME` | `VanderBros` | Configured world label, not discovered from the game |
| `MAX_PLAYERS` | `10` | Configured capacity |
| `API_HOST` | `127.0.0.1` | Localhost bind address |
| `API_PORT` | `8765` | API port |
| `HEIMDALL_API_TOKEN` | missing: startup refused | Required 64 lowercase hexadecimal characters from `secrets.token_hex(32)` |
| `API_RATE_LIMIT_PER_MINUTE` | `240` | Global authenticated request refill per minute |
| `API_RATE_LIMIT_BURST` | `30` | Maximum authenticated burst tokens |
| `LOG_TIMEZONE` | `America/Chicago` | IANA timezone of timestamps written by the server |
| `LOG_UTC_OFFSET` | unset | Legacy fixed offset, used only when LOG_TIMEZONE is absent |
| `VALHEIM_PROCESS_NAME` | `valheim_server.exe` | Exact executable name to monitor |
| `PROCESS_POLL_INTERVAL` | `3` | Seconds between read-only process queries |
| `POLL_INTERVAL` | `0.5` | Seconds between monitor polls |
| `STATUS_STALE_SECONDS` | `120` | Maximum age of evidence used to report availability |

Actual `.env` files, virtual environments, SQLite files and sidecars, private
logs, data directories, and Python caches are ignored by `backend/.gitignore`.
The supplied fixture uses synthetic identifiers and a reserved example IP.

## Authentication, privacy, and rate limits

Generate the secret using the command above. Python's `secrets.token_hex(32)`
uses 32 cryptographically random bytes (256 bits), represented as 64 lowercase
hexadecimal characters. Do not use a password, repeated pattern, example, or
test credential. Startup rejects missing/malformed tokens and common repeated
patterns before initializing the database or monitor. A validator cannot prove
the entropy/provenance of an arbitrary manually entered string; using this
generator is part of the configuration requirement. See [Python secrets](https://docs.python.org/3/library/secrets.html).

Send `Authorization: Bearer <your-token>` in the request header, never in a URL
or query string. Missing, malformed, duplicated, and invalid credentials return
`401` with `WWW-Authenticate: Bearer`. The expected and supplied values are
hashed to fixed-size digests and compared with `secrets.compare_digest`.
Configuration reprs omit the token, errors never echo it, and the recommended
`python -m heimdall` launcher disables Uvicorn access logging and proxy-header
trust. Do not enable request/header/HTTP wire debug logging in deployments.

Two global token buckets use constant memory, independent of client IPs or
spoofable `X-Forwarded-For` / `CF-Connecting-IP` headers. Authenticated traffic
defaults to a burst of 30 with four requests/second refill (240/minute).
Failed authentication has a separate burst of 10 and 30/minute refill, so failed
attempts do not consume the valid client's bucket. Limits return JSON `429`
with `Retry-After` seconds. They are in-process, reset on restart, and assume
one backend worker. They are not a distributed or network-level DoS defense.
The normal six-request snapshot every five seconds fits the default budget.

All responses use `Cache-Control: no-store`. Players and sessions expose only
internal numeric references needed for joins, names, timestamps, and confidence.
PlayFab IDs, Steam/platform IDs, identifier lists, and ZDOIDs remain in SQLite
for tracking but are excluded from API responses. Activity details use an
allowlist so new parser identity fields remain private by default. Local raw
logs and the database still contain identities and should remain private.

Rotate the token by generating another value, changing `.env`, restarting the
backend, and updating each Android device's saved token. The shared token has
no automatic expiration or per-device revocation. Never commit `.env` or actual
tokens. No production credential has been generated or installed by this work.

For Cloudflare Quick Tunnel setup, see the [root launch instructions](../README.md).
Keep the origin at `127.0.0.1`; HTTPS is provided at the tunnel edge. No CORS
exceptions, trusted proxy lists, inbound firewall rules, or public bind are
needed for the native Android client.

## API contract

Successful responses wrap their payload in `{"data": ...}`. Lists also include
`"pagination": {"limit": 100, "offset": 0}`; request `limit` between 1 and 500
and a nonnegative `offset`. Players sort by ascending ID; activity and sessions
sort by descending ID. HTTP errors use
`{"error": {"code": 422, "message": "Invalid request parameters"}}`.

| GET endpoint | Payload |
| --- | --- |
| `/api/v1/health` | Backend/database availability and monitor state/error type |
| `/api/v1/server/status` | Configured labels, evidence freshness, availability, reported count, observed open/uncertain session counts |
| `/api/v1/players` | Internal player references, linked character observations, current session; no external identifiers |
| `/api/v1/players/online` | Players with an open or uncertain session, labeled `observed_online` or `possibly_online` |
| `/api/v1/activity` | Parsed activity, character observations including unassigned names, ambiguity candidates, and stream boundaries |
| `/api/v1/sessions` | Internal session/player references, connection/end timestamps, duration, state, ending classification and reason |

`health` describes the backend, not the game server. A Windows Toolhelp process
snapshot and process creation time distinguish process continuity from game
initialization. The process module never launches, kills, or alters a process.

* One running process plus initialization/player evidence dated within that
  process lifetime reports `online`, including when the log becomes quiet.
* A running process without initialization evidence reports `starting`. A fresh
  successful query finding no matching process reports `offline`.
  An explicit shutdown from the current process lifetime also reports `offline`,
  even if the process is still exiting.
* Multiple matching processes report `unknown`, since the log cannot be reliably
  associated with a particular process. Permission/query failures, unsupported
  platforms, or stale process samples fall back to fresh log evidence. Otherwise
  availability is `unknown`; inactive logs alone never imply `offline`.
* PID plus creation time detects restarts, including PID reuse across backend
  restarts. Sessions predating the new process or observed after a confirmed
  process stop close with unknown end times. New-process sessions are preserved.
  Query errors and log silence alone do not close sessions.
* Open sessions with initialization and matching process continuity are
  `observed_online`. Ambiguous sessions or uncertain continuity remain
  `possibly_online`. These observations are not individual player heartbeats.

The status response retains all existing fields and adds `process` with name,
status, observation time, and error type. Player session references add
`connected_at`; character observations add `session_id`; sessions add their
linked character observations. These additions support the mobile UI without
changing endpoint paths, pagination, or the `data` envelope. Reported player
counts remain log observations with an evidence timestamp, not process-derived
live counts. `evidence_fresh` describes log age independently of availability.
The new `process_state` table is created automatically alongside existing tables;
existing players, sessions, checkpoints, and stored UTC timestamps are preserved.

Process snapshots are independent of the log monitor, polled every three
seconds by default. An abrupt exit may take one polling interval to appear.
`ProcessProbe` is an injectable interface for future Linux implementations.

## Evidence and session semantics

* A connection records the explicit PlayFab ID. Platform messages associate
  their platform ID with that exact PlayFab ID, including interleaved messages.
  IDs are never merged based on character names or platform similarities.
  A handshake without a preceding connection creates a session with an inferred
  start; its timestamp is the first observed evidence, not a known socket start.
* Character names and ZDOIDs are recorded as separate observations. Only a sole
  open session plus an explicit reported count of one permits an **inferred**
  link to a transport identity. Multiple candidates remain **ambiguous** with
  their session IDs recorded. No candidates means **unknown**. Contradictory
  character evidence retracts the current session's earlier inferred link.
  A ZDOID is not treated as a permanent account identifier across restarts.
* Generic `RPC_Disconnect`, socket disposal, and abandoned ZDO cleanup do not
  identify a player and do not independently end a session. A partial count
  decrease marks candidate sessions **uncertain**, with no fabricated end time.
  They remain uncertain until stronger evidence or a lifecycle boundary.
* A count decrease from one to zero confirms the sole open session's ending.
  Reaching zero with multiple/uncertain candidates infers their endings; it
  cannot prove when each individual left. A disconnect explicitly naming a
  remote ID confirms that session's ending. Additional server log dialects
  require their own evidence-backed parser patterns.
* Recognized `Starting server`, `Valheim version:`, and `Initializing world
  generator` markers infer a restart boundary. Shutdown also infers session
  endings. Periodic `Session ... is active` messages are not restart markers.
  File rotation/truncation means lost continuity: sessions end with **unknown**
  endings and null disconnection times, rather than invented disconnect events.
* Session `identity_confidence` describes its transport/start evidence;
  character observations carry their own confidence. `end_kind` independently
  distinguishes `confirmed`, `inferred`, and `unknown`. Duration is the
  nonnegative difference between known start/end timestamps. For inferred
  endings it is an estimate; unknown or reversed timestamps leave it null.
* Aggregate counts can exceed identified sessions. Counts alone do not create
  fictional player identities or sessions. Unassigned characters are available
  through activity even when they cannot appear under a known player.

## Time handling

Log prefixes use `MM/DD/YYYY HH:MM:SS` with no timezone. They are interpreted
using Python `zoneinfo` and `LOG_TIMEZONE=America/Chicago`, then stored as ISO
8601 UTC (`+00:00`). `tzdata` supplies IANA rules on Windows. Standard/daylight
offsets are selected for each log date automatically. Set the timezone for the
machine writing the log, not the mobile device or backend host.

For an existing `.env`, add `LOG_TIMEZONE=America/Chicago` to switch to automatic
handling; the new variable takes precedence over `LOG_UTC_OFFSET`. An old
offset-only configuration continues to work. Existing UTC database values and
checkpoints are never rewritten. An offset-free log time inside a fall-back
repeated hour or spring-forward gap has no unambiguous UTC instant: the event
is preserved with an unknown timestamp. Process continuity can still establish
availability from earlier valid initialization evidence.

Every activity has a UTC `observed_at`. Missing or invalid log timestamps stay
null with `timestamp_source="missing"`; ingestion time is never substituted
as a precise gameplay time. Untimestamped lines can still supply evidence,
but cannot independently establish fresh availability or exact durations.
The mobile app converts UTC values to the device's local timezone for display.

## Reliability and limitations

The async lifespan starts a background monitor. Blocking file/SQLite work runs
in a thread; API queries use separate, short-lived SQLite connections with WAL.
Each poll handles at most 1,000 complete UTF-8 lines. Partial lines, including
partial multibyte characters, wait for their terminating newline.

SQLite commits each batch's events, derived state, and byte checkpoint in one
transaction. A failed transaction replays safely. Checkpoints include file
identity and a SHA-256 anchor of the last 256 processed bytes, detecting file
replacement, truncation, and most truncate-and-regrow cases even across backend
restarts. Restarting only the backend preserves existing sessions.

Immediately repeated identical timestamped events are suppressed. Timestamped
identity events are also deduplicated within a file generation, so replayed
connect lines do not reopen ended sessions. Identical identity messages within
the same second cannot be distinguished from duplicates. Untimestamped events
are only protected from byte replay by checkpoints. A replacement file starts
a new generation; copied historical content in a new generation may be imported
again. In-place rewrites that preserve file identity, length, and checkpoint
anchor are indistinguishable from ordinary appends. Old rotated-file tails
written between polls can be missed. These gaps produce unknown continuity,
not proof of server downtime. Preserve the database for restart protection.

Log entries must have a terminating newline and be at most 1 MiB per line;
an oversized/incomplete line pauses progress until the stream is corrected.
Log access/SQLite failures are retried and surfaced through health. This
foundation has no retention policy or general schema-upgrade migration runner yet.
Use one backend instance per database/source. The origin uses HTTP on localhost;
authenticated remote requests use HTTPS through Cloudflare. Keep the default
localhost binding and do not configure router port forwarding.

## Tests

```powershell
.\.venv\Scripts\python.exe -m pytest -q
```

Tests exclusively use temporary SQLite databases and synthetic logs. They cover
single/multiple players, interleaving, character uncertainty, disconnects,
durations, duplicate entries, persistent replay prevention, atomic rollback,
partial UTF-8 lines, missing files, truncation/regrowth, rotation, server and
backend restarts, async lifecycle, configuration, and all six API endpoints.

## Recommended next steps

1. Point `.env` at the server's log and confirm its timestamp offset. Review
   representative sanitized log samples against these conservative parser rules.
2. Add explicit lifecycle/identity patterns only when real samples provide the
   required evidence; add matching synthetic regression fixtures.
3. Run the mobile app using `../heimdall_mobile/README.md`. Follow `../README.md`
   to start a Cloudflare Quick Tunnel manually and configure its current HTTPS
   URL and the shared token in Android Settings. Quick Tunnel URLs are temporary.
   No tunnel, service installation, or router change is performed automatically.

## Mobile contract fixtures

From `backend/`, run `.\.venv\Scripts\python.exe -m scripts.export_mobile_fixtures`
to regenerate the mobile deserialization fixture from real FastAPI responses.
The exporter uses a synthetic log and temporary SQLite database, never `.env`,
the live database, or the live server log. Additional backend tests exercise
process lifecycle, stale probes, permission failures, session continuity, DST,
and backward-compatible configuration.
