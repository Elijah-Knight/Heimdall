"""Bounded polling on a worker thread, with atomic event/checkpoint commits."""
import asyncio
import hashlib
import logging
import os
import uuid

from .events import apply_event, boundary
from .parser import parse_line

logger = logging.getLogger(__name__)


def anchor_at(stream, offset):
    stream.seek(max(0, offset - 256))
    return hashlib.sha256(stream.read(min(offset, 256))).hexdigest()


class LogMonitor:
    def __init__(self, database, settings):
        self.database = database
        self.settings = settings
        self.path = settings.log_path.resolve()
        self.status = "starting"
        self.last_error = None

    def poll_once(self):
        try:
            # Open before stat so rotation cannot mix metadata from two files.
            with self.path.open("rb") as stream, self.database.connect() as conn:
                stat = os.fstat(stream.fileno())
                identity = f"{stat.st_dev}:{stat.st_ino}"
                checkpoint = conn.execute("SELECT * FROM log_checkpoints WHERE path=?", (str(self.path),)).fetchone()
                offset, generation = 0, uuid.uuid4().hex
                if checkpoint:
                    offset, generation = checkpoint["offset"], checkpoint["generation"]
                    reason = None
                    if checkpoint["file_identity"] != identity:
                        reason = "rotation"
                    elif stat.st_size < offset or anchor_at(stream, offset) != checkpoint["anchor"]:
                        reason = "truncation_or_rewrite"
                    if reason:
                        offset, generation = 0, uuid.uuid4().hex
                        boundary(conn, f"{generation}:boundary", reason)
                stream.seek(offset)
                # Bound each transaction so a large historical log cannot starve reads.
                for _ in range(1000):
                    start = stream.tell()
                    line = stream.readline(1024 * 1024)
                    if not line or not line.endswith(b"\n"):
                        # Incomplete lines stay pending until the writer finishes them.
                        stream.seek(start)
                        break
                    event = parse_line(line.decode("utf-8", errors="replace"), self.settings.timezone)
                    if event:
                        apply_event(conn, event, f"{generation}:{start}")
                    offset = stream.tell()
                anchor = anchor_at(stream, offset)
                conn.execute("INSERT INTO log_checkpoints(path,file_identity,generation,offset,anchor) VALUES(?,?,?,?,?) "
                             "ON CONFLICT(path) DO UPDATE SET file_identity=excluded.file_identity,generation=excluded.generation,offset=excluded.offset,anchor=excluded.anchor",
                             (str(self.path), identity, generation, offset, anchor))
            self.status, self.last_error = "watching", None
        except FileNotFoundError:
            self.status, self.last_error = "missing", None
        except OSError as exc:
            self.status, self.last_error = "error", type(exc).__name__
            logger.warning("Log monitor filesystem error: %s", type(exc).__name__)

    async def run(self, stop: asyncio.Event):
        while not stop.is_set():
            try:
                await asyncio.to_thread(self.poll_once)
            except Exception as exc:
                self.status, self.last_error = "error", type(exc).__name__
                logger.exception("Log monitor failed; retrying")
            try:
                await asyncio.wait_for(stop.wait(), timeout=self.settings.poll_interval)
            except TimeoutError:
                pass
