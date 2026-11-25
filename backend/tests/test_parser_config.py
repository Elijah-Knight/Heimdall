from datetime import timezone

import pytest

from heimdall.config import BASE_DIR, Settings, log_timezone
from heimdall.parser import parse_line


def test_timestamp_offset_and_invalid_timestamp():
    event = parse_line("11/25/2026 11:19:13: RPC_Disconnect", log_timezone("-06:00"))
    assert event.occurred_at == "2026-11-25T17:19:13+00:00"
    assert parse_line("99/25/2026 11:19:13: RPC_Disconnect", timezone.utc).occurred_at is None
    assert parse_line("noise", timezone.utc) is None


def test_env_configuration(monkeypatch):
    monkeypatch.setenv("DATABASE_PATH", "custom/test.db")
    monkeypatch.setenv("SERVER_NAME", "Synthetic server")
    monkeypatch.setenv("API_PORT", "8766")
    settings = Settings.from_env()
    assert settings.database_path == BASE_DIR / "custom/test.db"
    assert settings.server_name == "Synthetic server"
    assert settings.api_port == 8766


@pytest.mark.parametrize("offset", ["garbage", "24:00", "+25:00", "+01:99"])
def test_invalid_timezone(offset):
    with pytest.raises(ValueError):
        log_timezone(offset)


def test_invalid_interval():
    with pytest.raises(ValueError):
        Settings(poll_interval=0)
