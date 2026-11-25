"""Configuration is independent of the server installation and working directory."""
import os
import re
from dataclasses import dataclass, field
from datetime import timedelta, timezone
from pathlib import Path
from zoneinfo import ZoneInfo

from dotenv import load_dotenv

BASE_DIR = Path(__file__).resolve().parent.parent


def log_timezone(offset: str) -> timezone:
    if not re.fullmatch(r"[+-]\d{2}:\d{2}", offset):
        raise ValueError("LOG_UTC_OFFSET must use +HH:MM or -HH:MM")
    hours, minutes = map(int, offset[1:].split(":"))
    if hours > 23 or minutes > 59:
        raise ValueError("Invalid LOG_UTC_OFFSET")
    return timezone(timedelta(hours=hours, minutes=minutes) * (1 if offset[0] == "+" else -1))


@dataclass(frozen=True)
class Settings:
    api_token: str | None = field(default=None, repr=False)
    api_rate_limit_per_minute: int = 240
    api_rate_limit_burst: int = 30
    log_path: Path = Path(r"C:\Heimdall\logs\valheim.log")
    database_path: Path = BASE_DIR / "data/heimdall.db"
    server_name: str = "My server"
    world_name: str = "VanderBros"
    max_players: int = 10
    api_host: str = "127.0.0.1"
    api_port: int = 8765
    log_utc_offset: str | None = None
    log_timezone_name: str = "America/Chicago"
    process_name: str = "valheim_server.exe"
    process_poll_interval: float = 3.0
    poll_interval: float = 0.5
    status_stale_seconds: int = 120

    def __post_init__(self):
        self.timezone
        if self.max_players < 1 or not 1 <= self.api_port <= 65535:
            raise ValueError("Invalid player capacity or API port")
        if self.poll_interval <= 0 or self.status_stale_seconds <= 0 or self.process_poll_interval <= 0:
            raise ValueError("Polling interval and status timeout must be positive")
        if not self.process_name.strip() or any(c in self.process_name for c in '/\\'):
            raise ValueError("VALHEIM_PROCESS_NAME must be an executable name")
        if not 1 <= self.api_rate_limit_per_minute <= 10000 or not 1 <= self.api_rate_limit_burst <= 1000:
            raise ValueError("API rate limits must be positive and bounded")

    @property
    def timezone(self):
        return log_timezone(self.log_utc_offset) if self.log_utc_offset else ZoneInfo(self.log_timezone_name)

    @classmethod
    def from_env(cls):
        load_dotenv(BASE_DIR / ".env", override=False)

        def path(name, default):
            value = Path(os.getenv(name, str(default))).expanduser()
            return value if value.is_absolute() else BASE_DIR / value

        return cls(
            api_token=os.getenv("HEIMDALL_API_TOKEN"),
            api_rate_limit_per_minute=int(os.getenv("API_RATE_LIMIT_PER_MINUTE", cls.api_rate_limit_per_minute)),
            api_rate_limit_burst=int(os.getenv("API_RATE_LIMIT_BURST", cls.api_rate_limit_burst)),
            log_path=path("VALHEIM_LOG_PATH", cls.log_path),
            database_path=path("DATABASE_PATH", cls.database_path),
            server_name=os.getenv("SERVER_NAME", cls.server_name),
            world_name=os.getenv("WORLD_NAME", cls.world_name),
            max_players=int(os.getenv("MAX_PLAYERS", cls.max_players)),
            api_host=os.getenv("API_HOST", cls.api_host),
            api_port=int(os.getenv("API_PORT", cls.api_port)),
            log_utc_offset=(os.getenv("LOG_UTC_OFFSET") or None) if not os.getenv("LOG_TIMEZONE") else None,
            log_timezone_name=os.getenv("LOG_TIMEZONE", cls.log_timezone_name),
            process_name=os.getenv("VALHEIM_PROCESS_NAME", cls.process_name),
            process_poll_interval=float(os.getenv("PROCESS_POLL_INTERVAL", cls.process_poll_interval)),
            poll_interval=float(os.getenv("POLL_INTERVAL", cls.poll_interval)),
            status_stale_seconds=int(os.getenv("STATUS_STALE_SECONDS", cls.status_stale_seconds)),
        )
