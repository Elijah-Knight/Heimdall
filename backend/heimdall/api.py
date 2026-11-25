"""Read-only API. SQLite work runs in FastAPI's worker thread pool."""
import asyncio
import json
from contextlib import asynccontextmanager
from datetime import datetime

from fastapi import FastAPI, Query, Request
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from starlette.exceptions import HTTPException

from .config import Settings
from .database import Database
from .monitor import LogMonitor
from .process import ProcessMonitor, availability
from .security import SecurityMiddleware, public_activity_details, validate_token


def create_app(settings: Settings | None = None, *, monitor_enabled=True, process_probe=None):
    settings = settings or Settings.from_env()
    validate_token(settings.api_token)
    db = Database(settings.database_path)
    monitor = LogMonitor(db, settings)
    process_monitor = ProcessMonitor(db, settings, process_probe)

    @asynccontextmanager
    async def lifespan(app):
        await asyncio.to_thread(db.initialize)
        stop = asyncio.Event()
        task = asyncio.create_task(monitor.run(stop)) if monitor_enabled else None
        process_task = asyncio.create_task(process_monitor.run(stop)) if monitor_enabled else None
        try:
            yield
        finally:
            stop.set()
            if task:
                await task
            if process_task:
                await process_task

    app = FastAPI(title="Heimdall", version="0.1.0", lifespan=lifespan,
                  docs_url=None, redoc_url=None, openapi_url=None)
    app.add_middleware(SecurityMiddleware, token=settings.api_token,
                       per_minute=settings.api_rate_limit_per_minute, burst=settings.api_rate_limit_burst)
    app.state.database = db
    app.state.monitor = monitor
    app.state.process_monitor = process_monitor

    @app.exception_handler(HTTPException)
    async def http_error(request: Request, exc: HTTPException):
        return JSONResponse(status_code=exc.status_code,
                            content={"error": {"code": exc.status_code, "message": str(exc.detail)}})

    @app.exception_handler(RequestValidationError)
    async def validation_error(request: Request, exc: RequestValidationError):
        return JSONResponse(status_code=422, content={"error": {"code": 422, "message": "Invalid request parameters"}})

    @app.get("/api/v1/health")
    def health():
        with db.connect() as conn:
            conn.execute("SELECT 1").fetchone()
        return {"data": {"backend": "available", "database": "available",
                         "monitor": monitor.status, "monitor_error": monitor.last_error}}

    @app.get("/api/v1/server/status")
    def status():
        with db.connect() as conn:
            state = dict(conn.execute("SELECT * FROM server_state WHERE id=1").fetchone())
            process = dict(conn.execute("SELECT * FROM process_state WHERE id=1").fetchone())
            sessions = conn.execute("SELECT state, COUNT(*) AS n FROM sessions WHERE state!='ended' GROUP BY state").fetchall()
        state.pop("id")
        state["availability"], state["evidence_fresh"], process_status = availability(state, process, settings, monitor.status)
        state["process"] = {"status": process_status, "name": settings.process_name,
                            "observed_at": process["observed_at"], "error": process["error"]}
        state.update(server_name=settings.server_name, world_name=settings.world_name,
                     max_players=settings.max_players,
                     observed_open_sessions=sum(row["n"] for row in sessions),
                     uncertain_sessions=sum(row["n"] for row in sessions if row["state"] == "uncertain"))
        return {"data": state}

    def player_rows(conn, online_only, limit, offset):
        server = dict(conn.execute("SELECT * FROM server_state WHERE id=1").fetchone())
        process = dict(conn.execute("SELECT * FROM process_state WHERE id=1").fetchone())
        current_availability, _, process_status = availability(server, process, settings, monitor.status)
        instances = json.loads(process["instances"])
        where = "WHERE EXISTS (SELECT 1 FROM sessions s WHERE s.player_id=p.id AND s.state!='ended')" if online_only else ""
        rows = conn.execute(f"SELECT p.id,p.first_seen,p.last_seen FROM players p {where} ORDER BY p.id LIMIT ? OFFSET ?", (limit, offset)).fetchall()
        result = []
        for row in rows:
            player = dict(row)
            player["character_observations"] = [dict(item) for item in conn.execute(
                "SELECT c.name,c.identity_confidence,c.occurred_at,c.session_id FROM character_observations c "
                "JOIN sessions s ON c.session_id=s.id WHERE s.player_id=? ORDER BY c.id", (row["id"],))]
            session = conn.execute("SELECT id,state,identity_confidence,connected_at FROM sessions WHERE player_id=? AND state!='ended'", (row["id"],)).fetchone()
            player["session"] = dict(session) if session else None
            # Process continuity supports observed presence, never certainty about
            # the individual connection. Ambiguous sessions remain uncertain.
            supported = (session and session["state"] == "open" and session["connected_at"]
                         and current_availability == "online" and process_status == "running"
                         and len(instances) == 1 and datetime.fromisoformat(session["connected_at"]) >=
                         datetime.fromisoformat(instances[0]["started_at"]).replace(microsecond=0))
            player["presence"] = "observed_online" if supported else "possibly_online" if session else "no_open_session"
            result.append(player)
        return result

    @app.get("/api/v1/players")
    def players(limit: int = Query(100, ge=1, le=500), offset: int = Query(0, ge=0)):
        with db.connect() as conn:
            return {"data": player_rows(conn, False, limit, offset), "pagination": {"limit": limit, "offset": offset}}

    @app.get("/api/v1/players/online")
    def online(limit: int = Query(100, ge=1, le=500), offset: int = Query(0, ge=0)):
        with db.connect() as conn:
            return {"data": player_rows(conn, True, limit, offset), "pagination": {"limit": limit, "offset": offset}}

    @app.get("/api/v1/activity")
    def activity(limit: int = Query(100, ge=1, le=500), offset: int = Query(0, ge=0)):
        with db.connect() as conn:
            rows = [dict(row) for row in conn.execute(
                "SELECT id,kind,occurred_at,observed_at,timestamp_source,details FROM activity_events ORDER BY id DESC LIMIT ? OFFSET ?", (limit, offset))]
        for row in rows:
            row["details"] = public_activity_details(json.loads(row["details"]))
        return {"data": rows, "pagination": {"limit": limit, "offset": offset}}

    @app.get("/api/v1/sessions")
    def sessions(limit: int = Query(100, ge=1, le=500), offset: int = Query(0, ge=0)):
        with db.connect() as conn:
            rows = [dict(row) for row in conn.execute(
                "SELECT id,player_id,connected_at,disconnected_at,duration_seconds,state,end_kind,end_reason,identity_confidence FROM sessions ORDER BY id DESC LIMIT ? OFFSET ?", (limit, offset))]
            for row in rows:
                row["character_observations"] = [dict(c) for c in conn.execute(
                    "SELECT name,identity_confidence,occurred_at,session_id FROM character_observations WHERE session_id=? ORDER BY id", (row["id"],))]
        return {"data": rows, "pagination": {"limit": limit, "offset": offset}}

    return app
