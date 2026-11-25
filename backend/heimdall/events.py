"""Apply evidence conservatively. Transport identities never depend on arrival order."""
import hashlib
import json
from datetime import datetime, timezone

from .parser import Event


def utc_now():
    return datetime.now(timezone.utc).isoformat()


def end_session(conn, session, at, kind, reason):
    duration = None
    if at and session["connected_at"] and kind != "unknown":
        seconds = (datetime.fromisoformat(at) - datetime.fromisoformat(session["connected_at"])).total_seconds()
        if seconds >= 0:
            duration = seconds
    conn.execute(
        "UPDATE sessions SET state='ended', disconnected_at=?, duration_seconds=?, end_kind=?, end_reason=? WHERE id=?",
        (at, duration, kind, reason, session["id"]),
    )


def boundary(conn, source_key, reason):
    # A lost stream is evidence of lost continuity, not an exact disconnect time.
    for session in conn.execute("SELECT * FROM sessions WHERE state!='ended'").fetchall():
        end_session(conn, session, None, "unknown", reason)
    conn.execute("UPDATE server_state SET availability='unknown', reported_player_count=NULL WHERE id=1")
    conn.execute(
        "INSERT OR IGNORE INTO activity_events(source_key,kind,observed_at,timestamp_source,details) VALUES(?,?,?,'observation',?)",
        (source_key, "log_boundary", utc_now(), json.dumps({"reason": reason})),
    )


def apply_event(conn, event: Event, source_key: str):
    now = utc_now()
    fingerprint = hashlib.sha256(json.dumps(
        [event.kind, event.occurred_at, event.data], sort_keys=True).encode()).hexdigest()
    previous = conn.execute("SELECT fingerprint FROM activity_events ORDER BY id DESC LIMIT 1").fetchone()
    # Untimestamped repetitions can be separate real events; do not collapse them.
    if event.occurred_at and previous and previous[0] == fingerprint:
        return
    if event.occurred_at and event.kind in {"connect", "platform", "handshake", "character", "disconnect_id"}:
        generation = source_key.split(":", 1)[0]
        if conn.execute("SELECT 1 FROM activity_events WHERE fingerprint=? AND source_key LIKE ?",
                        (fingerprint, generation + ":%" )).fetchone():
            return
    if conn.execute("SELECT 1 FROM activity_events WHERE source_key=?", (source_key,)).fetchone():
        return
    data = dict(event.data)
    at = event.occurred_at
    active = conn.execute("SELECT * FROM sessions WHERE state!='ended' ORDER BY id").fetchall()
    if event.kind in {"connect", "platform", "handshake"}:
        remote = data["playfab_id"]
        conn.execute("INSERT INTO players(playfab_id,first_seen,last_seen) VALUES(?,?,?) "
                     "ON CONFLICT(playfab_id) DO UPDATE SET last_seen=COALESCE(excluded.last_seen,players.last_seen)",
                     (remote, at, at))
        player = conn.execute("SELECT * FROM players WHERE playfab_id=?", (remote,)).fetchone()
        if event.kind == "platform":
            conn.execute("UPDATE players SET platform_id=? WHERE id=?", (data["platform_id"], player["id"]))
            conn.execute("INSERT INTO player_identifiers(player_id,value,first_seen,last_seen) VALUES(?,?,?,?) "
                         "ON CONFLICT(player_id,value) DO UPDATE SET last_seen=COALESCE(excluded.last_seen,player_identifiers.last_seen)",
                         (player["id"], data["platform_id"], at, at))
        if event.kind in {"connect", "handshake"}:
            existing = conn.execute("SELECT id FROM sessions WHERE player_id=? AND state!='ended'", (player["id"],)).fetchone()
            if not existing:
                conn.execute("INSERT INTO sessions(player_id,connected_at,identity_confidence) VALUES(?,?,?)",
                             (player["id"], at, "confirmed" if event.kind == "connect" else "inferred"))
    elif event.kind == "character":
        count = conn.execute("SELECT reported_player_count FROM server_state WHERE id=1").fetchone()[0]
        # A sole candidate plus an explicit count of one permits an inference,
        # never a confirmed identity link. Multiple candidates remain unassigned.
        candidate = active[0] if len(active) == 1 and count == 1 and active[0]["state"] == "open" else None
        if candidate and conn.execute(
            "SELECT 1 FROM character_observations WHERE identity_confidence='ambiguous' AND candidate_session_ids=?",
            (json.dumps([candidate["id"]]),),
        ).fetchone():
            candidate = None
        # A second distinct character on that session contradicts this inference.
        if candidate and conn.execute("SELECT 1 FROM character_observations WHERE session_id=? AND zdoid!=?",
                                      (candidate["id"], data["zdoid"])).fetchone():
            conn.execute("UPDATE character_observations SET session_id=NULL,identity_confidence='ambiguous' WHERE session_id=?",
                         (candidate["id"],))
            candidate = None
        confidence = "inferred" if candidate else "ambiguous" if active else "unknown"
        data.update(identity_confidence=confidence, candidate_session_ids=[s["id"] for s in active])
        conn.execute("INSERT INTO character_observations(name,zdoid,session_id,occurred_at,identity_confidence,candidate_session_ids) VALUES(?,?,?,?,?,?)",
                     (data["name"], data["zdoid"], candidate["id"] if candidate else None, at,
                      confidence, json.dumps(data["candidate_session_ids"])))
    elif event.kind == "disconnect_id":
        session = conn.execute("SELECT s.* FROM sessions s JOIN players p ON s.player_id=p.id WHERE p.playfab_id=? AND s.state!='ended'",
                               (data["playfab_id"],)).fetchone()
        if session:
            end_session(conn, session, at, "confirmed", "explicit_remote_id")
    elif event.kind in {"count", "active", "join_count", "disconnect_count"}:
        count = data["count"]
        previous_count = conn.execute("SELECT reported_player_count FROM server_state WHERE id=1").fetchone()[0]
        conn.execute("UPDATE server_state SET reported_player_count=? WHERE id=1", (count,))
        if count == 0 and active:
            for session in active:
                kind = "confirmed" if (len(active) == 1 and session["state"] == "open"
                                       and previous_count == 1 and event.kind == "disconnect_count") else "inferred"
                end_session(conn, session, at, kind, "reported_zero_players")
        elif (event.kind == "disconnect_count" or
              previous_count is not None and count < previous_count) and active:
            conn.execute("UPDATE sessions SET state='uncertain' WHERE state!='ended'")
            data["candidate_session_ids"] = [s["id"] for s in active]
            data["identity_confidence"] = "ambiguous"
    elif event.kind in {"restart", "shutdown"}:
        for session in active:
            end_session(conn, session, at, "inferred", event.kind)
        conn.execute("UPDATE server_state SET reported_player_count=NULL WHERE id=1")

    # Only meaningful server evidence updates freshness; an API request never does.
    evidence_kinds = {"connect", "handshake", "active", "count", "join_count", "disconnect_count", "character", "restart", "shutdown", "platform", "disconnect_id"}
    if event.kind in evidence_kinds:
        availability = "offline" if event.kind == "shutdown" else "starting" if event.kind == "restart" else "online"
        # Untimestamped identity messages cannot turn earlier shutdown evidence
        # into timestamped initialization evidence. They may preserve readiness
        # already established by a valid event in this process lifetime.
        conn.execute("UPDATE server_state SET availability=CASE WHEN ? IS NOT NULL OR ? IN ('restart','shutdown') THEN ? ELSE availability END, "
                     "last_evidence_at=COALESCE(?,last_evidence_at),last_observed_at=?,last_event_kind=? WHERE id=1",
                     (at, event.kind, availability, at, now, event.kind))
    conn.execute("INSERT INTO activity_events(source_key,kind,occurred_at,observed_at,timestamp_source,details,fingerprint) VALUES(?,?,?,?,?,?,?)",
                 (source_key, event.kind, at, now, "log" if at else "missing", json.dumps(data), fingerprint))
