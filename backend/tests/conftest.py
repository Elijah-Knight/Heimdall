from dataclasses import replace

import pytest

from heimdall.config import Settings
from heimdall.database import Database
from heimdall.monitor import LogMonitor


@pytest.fixture
def rig(tmp_path):
    settings = replace(Settings(), log_path=tmp_path / "synthetic.log", database_path=tmp_path / "test.db")
    db = Database(settings.database_path)
    db.initialize()
    monitor = LogMonitor(db, settings)
    return settings, db, monitor


def append(settings, *lines):
    with settings.log_path.open("a", encoding="utf-8", newline="\n") as stream:
        stream.write("\n".join(lines) + "\n")


def line(message, time="11:19:13"):
    return f"11/25/2026 {time}: {message}"


def rows(db, table):
    with db.connect() as conn:
        return [dict(row) for row in conn.execute(f"SELECT * FROM {table} ORDER BY id")]
