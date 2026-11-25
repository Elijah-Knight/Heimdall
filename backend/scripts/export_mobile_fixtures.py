"""Run from backend: python -m scripts.export_mobile_fixtures (dev dependencies).

Exports real API response shapes using only a synthetic log and temporary DB.
"""
import json
import secrets
import tempfile
from dataclasses import replace
from pathlib import Path

from fastapi.testclient import TestClient

from heimdall.api import create_app
from heimdall.config import Settings


def main():
    backend = Path(__file__).resolve().parent.parent
    with tempfile.TemporaryDirectory() as directory:
        root = Path(directory)
        settings = replace(Settings(), api_token=secrets.token_hex(32), log_path=root / 'fixture.log', database_path=root / 'fixture.db')
        lines = (backend / 'tests/fixtures/single_player.txt').read_text(encoding='utf-8').splitlines()
        settings.log_path.write_text('\n'.join(lines[:7]) + '\n', encoding='utf-8')
        app = create_app(settings, monitor_enabled=False)
        with TestClient(app, headers={'Authorization': f'Bearer {settings.api_token}'}) as client:
            app.state.monitor.poll_once()
            fixture = {endpoint: client.get('/api/v1/' + endpoint).json()
                       for endpoint in ['health', 'server/status', 'players', 'players/online', 'activity', 'sessions']}
    target = backend.parent / 'heimdall_mobile/test/fixtures/api.json'
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(json.dumps(fixture, indent=2) + '\n', encoding='utf-8')


if __name__ == '__main__':
    main()
