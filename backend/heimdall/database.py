"""Short SQLite transactions; each worker uses its own connection."""
import sqlite3
from contextlib import contextmanager
from pathlib import Path

SCHEMA = """
CREATE TABLE IF NOT EXISTS players (
 id INTEGER PRIMARY KEY, playfab_id TEXT NOT NULL UNIQUE,
 platform_id TEXT, first_seen TEXT, last_seen TEXT
);
CREATE TABLE IF NOT EXISTS sessions (
 id INTEGER PRIMARY KEY, player_id INTEGER REFERENCES players(id),
 connected_at TEXT, disconnected_at TEXT, duration_seconds REAL,
 state TEXT NOT NULL DEFAULT 'open', end_kind TEXT, end_reason TEXT,
 identity_confidence TEXT NOT NULL DEFAULT 'confirmed',
 CHECK(state IN ('open','uncertain','ended')),
 CHECK(end_kind IS NULL OR end_kind IN ('confirmed','inferred','unknown'))
);
CREATE TABLE IF NOT EXISTS player_identifiers (
 player_id INTEGER NOT NULL REFERENCES players(id), value TEXT NOT NULL,
 first_seen TEXT, last_seen TEXT, PRIMARY KEY(player_id,value)
);
CREATE UNIQUE INDEX IF NOT EXISTS one_open_session ON sessions(player_id) WHERE state != 'ended';
CREATE TABLE IF NOT EXISTS character_observations (
 id INTEGER PRIMARY KEY, name TEXT NOT NULL, zdoid TEXT NOT NULL,
 session_id INTEGER REFERENCES sessions(id), occurred_at TEXT,
 identity_confidence TEXT NOT NULL, candidate_session_ids TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS activity_events (
 id INTEGER PRIMARY KEY, source_key TEXT NOT NULL UNIQUE,
 kind TEXT NOT NULL, occurred_at TEXT, observed_at TEXT NOT NULL,
 timestamp_source TEXT NOT NULL, details TEXT NOT NULL, fingerprint TEXT
);
CREATE TABLE IF NOT EXISTS server_state (
 id INTEGER PRIMARY KEY CHECK(id=1), reported_player_count INTEGER,
 availability TEXT NOT NULL DEFAULT 'unknown', last_evidence_at TEXT,
 last_observed_at TEXT, last_event_kind TEXT
);
INSERT OR IGNORE INTO server_state(id) VALUES(1);
CREATE TABLE IF NOT EXISTS process_state (
 id INTEGER PRIMARY KEY CHECK(id=1), status TEXT NOT NULL DEFAULT 'unknown',
 instances TEXT NOT NULL DEFAULT '[]', observed_at TEXT, error TEXT
);
INSERT OR IGNORE INTO process_state(id) VALUES(1);
CREATE TABLE IF NOT EXISTS log_checkpoints (
 path TEXT PRIMARY KEY, file_identity TEXT NOT NULL, generation TEXT NOT NULL,
 offset INTEGER NOT NULL, anchor TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS activity_time ON activity_events(occurred_at);
CREATE INDEX IF NOT EXISTS activity_fingerprint ON activity_events(fingerprint);
"""


class Database:
    def __init__(self, path: Path):
        self.path = Path(path)

    @contextmanager
    def connect(self):
        conn = sqlite3.connect(self.path, timeout=10)
        conn.row_factory = sqlite3.Row
        conn.execute("PRAGMA foreign_keys=ON")
        try:
            with conn:
                yield conn
        finally:
            conn.close()

    def initialize(self):
        self.path.parent.mkdir(parents=True, exist_ok=True)
        with self.connect() as conn:
            conn.execute("PRAGMA journal_mode=WAL")
            conn.executescript(SCHEMA)
