import asyncio
from unittest.mock import patch

import pytest

from conftest import append, line, rows
from heimdall.monitor import LogMonitor
from test_events import connect, count


def test_backend_restart_and_duplicate_lines(rig):
    settings, db, monitor = rig
    append(settings, connect("A"), connect("A"), count(1))
    monitor.poll_once()
    before = rows(db, "activity_events")
    assert [e["kind"] for e in before] == ["connect", "join_count"]
    restarted = LogMonitor(db, settings)
    restarted.poll_once()
    assert rows(db, "activity_events") == before
    append(settings, line("Got handshake from client playfab/A"), count(0, lost=True))
    restarted.poll_once()
    restarted.poll_once()
    assert len(rows(db, "sessions")) == 1
    assert len(rows(db, "activity_events")) == 4


def test_nonadjacent_duplicate_identity_event_does_not_reopen_session(rig):
    settings, db, monitor = rig
    append(settings, connect("A"), count(1), count(0, lost=True), connect("A"))
    monitor.poll_once()
    assert len(rows(db, "sessions")) == 1
    assert rows(db, "sessions")[0]["state"] == "ended"


def test_truncation_closes_unknown_and_reads_from_start(rig):
    settings, db, monitor = rig
    append(settings, connect("A"), count(1))
    monitor.poll_once()
    settings.log_path.write_text(connect("B") + "\n", encoding="utf-8")
    monitor.poll_once()
    first, second = rows(db, "sessions")
    assert first["end_kind"] == "unknown"
    assert first["duration_seconds"] is None and first["disconnected_at"] is None
    assert second["state"] == "open"
    assert rows(db, "activity_events")[-2]["kind"] == "log_boundary"


def test_truncate_and_regrow_beyond_previous_size(rig):
    settings, db, monitor = rig
    append(settings, connect("A"))
    monitor.poll_once()
    settings.log_path.write_text(connect("B") + "\n" + "unrelated\n" * 100, encoding="utf-8")
    monitor.poll_once()
    assert [p["playfab_id"] for p in rows(db, "players")] == ["A", "B"]
    assert rows(db, "sessions")[0]["end_kind"] == "unknown"


def test_rotation(rig):
    settings, db, monitor = rig
    append(settings, connect("A"))
    monitor.poll_once()
    settings.log_path.rename(settings.log_path.with_suffix(".old"))
    append(settings, connect("B"))
    LogMonitor(db, settings).poll_once()
    assert len(rows(db, "players")) == 2
    assert rows(db, "sessions")[0]["end_reason"] == "rotation"


def test_partial_line_and_utf8(rig):
    settings, db, monitor = rig
    data = line("Got character ZDOID from Björn : 12:1").encode()
    split = data.index("ö".encode()) + 1
    settings.log_path.write_bytes(data[:split])
    monitor.poll_once()
    assert not rows(db, "activity_events")
    with settings.log_path.open("ab") as stream:
        stream.write(data[split:] + b"\r\n")
    monitor.poll_once()
    assert rows(db, "character_observations")[0]["name"] == "Björn"


def test_missing_file_recovery(rig):
    settings, db, monitor = rig
    monitor.poll_once()
    assert monitor.status == "missing"
    append(settings, connect("A"))
    monitor.poll_once()
    assert monitor.status == "watching"


def test_transaction_failure_rolls_back_event_and_checkpoint(rig):
    settings, db, monitor = rig
    append(settings, connect("A"), connect("B"))
    from heimdall.events import apply_event

    def fail_second(conn, event, key):
        apply_event(conn, event, key)
        if event.data.get("playfab_id") == "B":
            raise RuntimeError("synthetic crash")

    with patch("heimdall.monitor.apply_event", side_effect=fail_second):
        with pytest.raises(RuntimeError):
            monitor.poll_once()
    assert rows(db, "players") == []
    with db.connect() as conn:
        assert conn.execute("SELECT COUNT(*) FROM log_checkpoints").fetchone()[0] == 0
    monitor.poll_once()
    assert len(rows(db, "players")) == 2


def test_bounded_batches(rig):
    settings, db, monitor = rig
    append(settings, *(["unrelated"] * 1000), connect("A"))
    monitor.poll_once()
    assert not rows(db, "players")
    monitor.poll_once()
    assert len(rows(db, "players")) == 1


def test_async_monitor_stops_and_recovers_from_error(rig):
    settings, db, monitor = rig

    async def scenario():
        stop = asyncio.Event()
        with patch.object(monitor, "poll_once", side_effect=RuntimeError("synthetic error")):
            task = asyncio.create_task(monitor.run(stop))
            for _ in range(100):
                if monitor.status == "error":
                    break
                await asyncio.sleep(0.01)
            assert monitor.status == "error"
            stop.set()
            await asyncio.wait_for(task, 2)

    asyncio.run(scenario())
