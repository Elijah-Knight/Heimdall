from pathlib import Path

from conftest import append, line, rows


def connect(remote):
    return line(f"PlayFab listen socket child connected to remote player {remote}")


def count(n, lost=False):
    return line(f'Player {"connection lost" if lost else "joined"} server "My server" that has join code 123456, now {n} player(s)', "11:22:14" if lost else "11:19:13")


def test_single_player_fixture(rig):
    settings, db, monitor = rig
    settings.log_path.write_bytes((Path(__file__).parent / "fixtures/single_player.txt").read_bytes())
    monitor.poll_once()
    player, = rows(db, "players")
    assert player["playfab_id"] == "ABC123"
    assert player["platform_id"] == "Steam_123456789"
    session, = rows(db, "sessions")
    assert session["duration_seconds"] == 181
    assert session["end_kind"] == "confirmed"
    assert session["state"] == "ended"
    observation, = rows(db, "character_observations")
    assert observation["name"] == "Olaf"
    assert observation["identity_confidence"] == "inferred"
    assert observation["session_id"] == session["id"]
    assert player["first_seen"].endswith("+00:00")


def test_interleaved_players_never_use_last_connected(rig):
    settings, db, monitor = rig
    append(settings, connect("A"), connect("B"),
           line("PlayFab socket with remote ID playfab/A received local Platform ID Steam_A"),
           count(2), line("Got character ZDOID from Olaf : 12:1"),
           line("PlayFab socket with remote ID playfab/B received local Platform ID Xbox_B"),
           line("Got character ZDOID from Freya : 13:1"))
    monitor.poll_once()
    assert [p["platform_id"] for p in rows(db, "players")] == ["Steam_A", "Xbox_B"]
    assert len(rows(db, "sessions")) == 2
    assert all(c["session_id"] is None and c["identity_confidence"] == "ambiguous" for c in rows(db, "character_observations"))


def test_ambiguous_disconnect_and_zero_count(rig):
    settings, db, monitor = rig
    append(settings, connect("A"), connect("B"), count(2),
           line("RPC_Disconnect"), "ZPlayFabSocket::Dispose. State: CLOSED", count(1, lost=True))
    monitor.poll_once()
    assert all(s["state"] == "uncertain" and s["disconnected_at"] is None for s in rows(db, "sessions"))
    append(settings, count(0, lost=True))
    monitor.poll_once()
    assert all(s["state"] == "ended" and s["end_kind"] == "inferred" for s in rows(db, "sessions"))


def test_rpc_and_zdo_cleanup_do_not_close_sessions(rig):
    settings, db, monitor = rig
    append(settings, connect("A"), count(1), line("RPC_Disconnect"),
           line("Destroying abandoned non persistent zdo 12:1 owner 12"))
    monitor.poll_once()
    assert rows(db, "sessions")[0]["state"] == "open"


def test_explicit_identity_disconnect(rig):
    settings, db, monitor = rig
    append(settings, connect("A"), connect("B"), count(2),
           line("PlayFab socket with remote ID playfab/A disconnected", "11:20:13"))
    monitor.poll_once()
    first, second = rows(db, "sessions")
    assert first["end_kind"] == "confirmed"
    assert first["duration_seconds"] == 60
    assert second["state"] == "open"


def test_restart_infers_end_and_reconnects_same_player(rig):
    settings, db, monitor = rig
    append(settings, connect("A"), line("Starting server", "11:25:13"),
           line("PlayFab listen socket child connected to remote player A", "11:26:13"))
    monitor.poll_once()
    first, second = rows(db, "sessions")
    assert first["end_kind"] == "inferred" and first["end_reason"] == "restart"
    assert first["duration_seconds"] == 360
    assert second["state"] == "open"
    assert len(rows(db, "players")) == 1


def test_repeated_activation_is_not_restart(rig):
    settings, db, monitor = rig
    append(settings, connect("A"), count(1), line('Session "My server" is active with 1 player(s)'))
    monitor.poll_once()
    assert rows(db, "sessions")[0]["state"] == "open"


def test_missing_timestamp_keeps_unknown_connection_and_duration(rig):
    settings, db, monitor = rig
    append(settings, "PlayFab listen socket child connected to remote player A", count(1), count(0, lost=True))
    monitor.poll_once()
    session, = rows(db, "sessions")
    assert session["connected_at"] is None and session["duration_seconds"] is None
    assert rows(db, "activity_events")[0]["timestamp_source"] == "missing"


def test_contradictory_character_evidence_retracts_inference(rig):
    settings, db, monitor = rig
    append(settings, connect("A"), count(1), line("Got character ZDOID from Olaf : 12:1"),
           line("Got character ZDOID from Freya : 13:1"), line("Got character ZDOID from Thor : 14:1"))
    monitor.poll_once()
    assert all(c["session_id"] is None for c in rows(db, "character_observations"))


def test_no_transport_does_not_fabricate_player(rig):
    settings, db, monitor = rig
    append(settings, count(2), line("Got character ZDOID from Olaf : 12:1"))
    monitor.poll_once()
    assert rows(db, "players") == []
    assert rows(db, "sessions") == []
    assert rows(db, "character_observations")[0]["identity_confidence"] == "unknown"


def test_known_platform_identifiers_are_preserved(rig):
    settings, db, monitor = rig
    append(settings, connect("A"),
           line("PlayFab socket with remote ID playfab/A received local Platform ID Steam_1"),
           line("PlayFab socket with remote ID playfab/A received local Platform ID Xbox_2"))
    monitor.poll_once()
    with db.connect() as conn:
        assert {row[0] for row in conn.execute("SELECT value FROM player_identifiers")} == {"Steam_1", "Xbox_2"}
