"""Read-only process probing; other operating systems can implement ProcessProbe."""
import asyncio
import ctypes
import json
import logging
import sys
import uuid
from dataclasses import asdict, dataclass
from datetime import datetime, timedelta, timezone
from typing import Protocol

from .events import end_session, utc_now


@dataclass(frozen=True)
class ProcessInstance:
    pid: int
    started_at: str


@dataclass(frozen=True)
class ProcessSample:
    status: str  # running, stopped, unknown
    instances: tuple[ProcessInstance, ...] = ()
    error: str | None = None


class ProcessProbe(Protocol):
    def sample(self, name: str) -> ProcessSample: ...


class WindowsProcessProbe:
    def sample(self, name: str) -> ProcessSample:
        if sys.platform != "win32":
            return ProcessSample("unknown", error="unsupported_platform")
        try:
            return self._sample(name)
        except OSError:
            return ProcessSample("unknown", error="process_query_failed")

    def _sample(self, name):
        from ctypes import wintypes as w

        class Entry(ctypes.Structure):
            _fields_ = [("dwSize", w.DWORD), ("cntUsage", w.DWORD),
                        ("th32ProcessID", w.DWORD), ("th32DefaultHeapID", ctypes.c_size_t),
                        ("th32ModuleID", w.DWORD), ("cntThreads", w.DWORD),
                        ("th32ParentProcessID", w.DWORD), ("pcPriClassBase", w.LONG),
                        ("dwFlags", w.DWORD), ("szExeFile", w.WCHAR * 260)]

        kernel = ctypes.WinDLL("kernel32", use_last_error=True)
        kernel.CreateToolhelp32Snapshot.argtypes = [w.DWORD, w.DWORD]
        kernel.CreateToolhelp32Snapshot.restype = w.HANDLE
        kernel.Process32FirstW.argtypes = [w.HANDLE, ctypes.POINTER(Entry)]
        kernel.Process32FirstW.restype = w.BOOL
        kernel.Process32NextW.argtypes = [w.HANDLE, ctypes.POINTER(Entry)]
        kernel.Process32NextW.restype = w.BOOL
        kernel.OpenProcess.argtypes = [w.DWORD, w.BOOL, w.DWORD]
        kernel.OpenProcess.restype = w.HANDLE
        kernel.GetProcessTimes.argtypes = [w.HANDLE] + [ctypes.POINTER(w.FILETIME)] * 4
        kernel.GetProcessTimes.restype = w.BOOL
        kernel.CloseHandle.argtypes = [w.HANDLE]
        kernel.CloseHandle.restype = w.BOOL
        snapshot = kernel.CreateToolhelp32Snapshot(2, 0)
        if snapshot == ctypes.c_void_p(-1).value:
            raise ctypes.WinError(ctypes.get_last_error())
        instances = []
        try:
            entry = Entry()
            entry.dwSize = ctypes.sizeof(entry)
            present = kernel.Process32FirstW(snapshot, ctypes.byref(entry))
            while present:
                if entry.szExeFile.casefold() == name.casefold():
                    handle = kernel.OpenProcess(0x1000, False, entry.th32ProcessID)
                    if not handle:
                        raise ctypes.WinError(ctypes.get_last_error())
                    try:
                        created, exited, system, user = (w.FILETIME() for _ in range(4))
                        if not kernel.GetProcessTimes(handle, ctypes.byref(created), ctypes.byref(exited), ctypes.byref(system), ctypes.byref(user)):
                            raise ctypes.WinError(ctypes.get_last_error())
                        ticks = (created.dwHighDateTime << 32) | created.dwLowDateTime
                        start = datetime(1601, 1, 1, tzinfo=timezone.utc) + timedelta(microseconds=ticks // 10)
                        instances.append(ProcessInstance(entry.th32ProcessID, start.isoformat()))
                    finally:
                        kernel.CloseHandle(handle)
                present = kernel.Process32NextW(snapshot, ctypes.byref(entry))
            if ctypes.get_last_error() != 18:  # ERROR_NO_MORE_FILES
                raise ctypes.WinError(ctypes.get_last_error())
        finally:
            kernel.CloseHandle(snapshot)
        return ProcessSample("running" if instances else "stopped", tuple(sorted(instances, key=lambda p: p.pid)))


def record_sample(conn, sample: ProcessSample):
    previous = conn.execute("SELECT * FROM process_state WHERE id=1").fetchone()
    now = utc_now()
    instances = json.dumps([asdict(p) for p in sample.instances], sort_keys=True)
    old_instances = json.loads(previous["instances"])
    # Preserve the last identity across query failures to detect PID reuse later.
    if sample.status == "unknown":
        conn.execute("UPDATE process_state SET status='unknown',observed_at=?,error=? WHERE id=1", (now, sample.error))
        return
    changed = bool(old_instances) and json.loads(instances) != old_instances
    for session in conn.execute("SELECT * FROM sessions WHERE state!='ended'").fetchall():
        old_start = (len(sample.instances) == 1 and session["connected_at"] and
                     datetime.fromisoformat(session["connected_at"]) < datetime.fromisoformat(sample.instances[0].started_at).replace(microsecond=0))
        if sample.status == "stopped" or (changed and not session["connected_at"]) or old_start:
            end_session(conn, session, None, "unknown", "process_stopped" if sample.status == "stopped" else "process_restarted")
    if sample.status == "stopped":
        conn.execute("UPDATE server_state SET availability='unknown',reported_player_count=NULL WHERE id=1")
    if previous["status"] != sample.status or json.loads(instances) != old_instances:
        conn.execute("INSERT INTO activity_events(source_key,kind,observed_at,timestamp_source,details) VALUES(?, 'process_state', ?, 'observation', ?)",
                     (f"process:{uuid.uuid4().hex}", now, json.dumps({"status": sample.status, "instance_count": len(sample.instances)})))
    conn.execute("UPDATE process_state SET status=?,instances=?,observed_at=?,error=NULL WHERE id=1", (sample.status, instances, now))


def availability(state, process, settings, log_status, now=None):
    now = now or datetime.now(timezone.utc)
    evidence = datetime.fromisoformat(state["last_evidence_at"]) if state["last_evidence_at"] else None
    fresh = evidence is not None and 0 <= (now - evidence).total_seconds() <= settings.status_stale_seconds
    observed = datetime.fromisoformat(process["observed_at"]) if process["observed_at"] else None
    process_fresh = observed is not None and 0 <= (now - observed).total_seconds() <= max(15, settings.process_poll_interval * 3)
    process_status = process["status"] if process_fresh else "unknown"
    instances = json.loads(process["instances"])
    result = "unknown"
    if process_status == "stopped":
        result = "offline"
    elif process_status == "running":
        if len(instances) == 1:
            start = datetime.fromisoformat(instances[0]["started_at"]).replace(microsecond=0)
            current_evidence = evidence is not None and start <= evidence <= now
            result = state["availability"] if current_evidence and state["availability"] in {"online", "offline"} else "starting"
    elif fresh and log_status == "watching":
        result = state["availability"]
    return result, bool(fresh), process_status


class ProcessMonitor:
    def __init__(self, db, settings, probe=None):
        self.db, self.settings = db, settings
        self.probe = probe or WindowsProcessProbe()

    def poll_once(self):
        sample = self.probe.sample(self.settings.process_name)
        with self.db.connect() as conn:
            record_sample(conn, sample)

    async def run(self, stop):
        while not stop.is_set():
            try:
                await asyncio.to_thread(self.poll_once)
            except Exception:
                logging.getLogger(__name__).exception("Process monitoring failed; retrying")
            try:
                await asyncio.wait_for(stop.wait(), self.settings.process_poll_interval)
            except TimeoutError:
                pass
