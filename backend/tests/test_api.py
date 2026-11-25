from datetime import datetime, timedelta, timezone

from fastapi.testclient import TestClient

from conftest import append, auth_headers
from heimdall.api import create_app
from test_events import connect, count


def test_api_empty_and_errors(rig):
    settings, db, monitor = rig
    app = create_app(settings, monitor_enabled=False)
    with TestClient(app, headers=auth_headers(settings)) as client:
        assert client.get("/api/v1/health").json()["data"]["backend"] == "available"
        status = client.get("/api/v1/server/status").json()["data"]
        assert status["availability"] == "unknown"
        assert status["reported_player_count"] is None
        for endpoint in ("players", "players/online", "activity", "sessions"):
            response = client.get(f"/api/v1/{endpoint}")
            assert response.status_code == 200
            assert response.json()["data"] == []
            assert client.get(f"/api/v1/{endpoint}?limit=0").status_code == 422
        assert client.get("/missing").json()["error"]["code"] == 404
        assert client.post("/api/v1/sessions").status_code == 405


def test_populated_api_pagination_and_uncertainty(rig):
    settings, db, monitor = rig
    append(settings, connect("A"), connect("B"), count(2), count(1, lost=True))
    monitor.poll_once()
    with TestClient(create_app(settings, monitor_enabled=False), headers=auth_headers(settings)) as client:
        online = client.get("/api/v1/players/online").json()["data"]
        assert len(online) == 2
        assert all(p["session"]["state"] == "uncertain" for p in online)
        assert len(client.get("/api/v1/players?limit=1&offset=1").json()["data"]) == 1
        assert len(client.get("/api/v1/sessions").json()["data"]) == 2
        activity = client.get("/api/v1/activity").json()["data"]
        assert activity[0]["details"]["identity_confidence"] == "ambiguous"
        assert activity[0]["id"] > activity[-1]["id"]
        assert client.get("/api/v1/server/status").json()["data"]["reported_player_count"] == 1


def test_server_status_uses_log_time_not_ingestion_time(rig):
    settings, db, monitor = rig
    app = create_app(settings, monitor_enabled=False)
    with TestClient(app, headers=auth_headers(settings)) as client:
        with db.connect() as conn:
            conn.execute("UPDATE server_state SET availability='online',last_evidence_at=?", ((datetime.now(timezone.utc) - timedelta(days=1)).isoformat(),))
        assert client.get("/api/v1/server/status").json()["data"]["availability"] == "unknown"
        with db.connect() as conn:
            conn.execute("UPDATE server_state SET last_evidence_at=?", (datetime.now(timezone.utc).isoformat(),))
        assert client.get("/api/v1/server/status").json()["data"]["availability"] == "unknown"
        app.state.monitor.status = "watching"
        assert client.get("/api/v1/server/status").json()["data"]["availability"] == "online"
        app.state.monitor.status = "missing"
        assert client.get("/api/v1/server/status").json()["data"]["availability"] == "unknown"


def test_real_lifespan_monitor_reads_synthetic_file(rig):
    import time

    settings, db, monitor = rig
    append(settings, connect("A"))
    with TestClient(create_app(settings), headers=auth_headers(settings)) as client:
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline:
            response = client.get("/api/v1/players")
            if response.json()["data"]:
                break
            time.sleep(0.01)
        assert response.json()["data"][0]["id"] == 1
        assert client.get("/api/v1/health").json()["data"]["monitor"] == "watching"
