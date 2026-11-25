import json
from dataclasses import replace
from unittest.mock import patch

import pytest
from fastapi.testclient import TestClient

from conftest import auth_headers
from heimdall.api import create_app
from heimdall.config import Settings
from heimdall.security import TokenBucket

ENDPOINTS = ['health', 'server/status', 'players', 'players/online', 'activity', 'sessions']


@pytest.mark.parametrize('endpoint', ENDPOINTS)
def test_every_api_requires_authentication(rig, endpoint):
    settings, _, _ = rig
    with TestClient(create_app(settings, monitor_enabled=False)) as client:
        response = client.get('/api/v1/' + endpoint)
        assert response.status_code == 401
        assert response.headers['WWW-Authenticate'] == 'Bearer'
        assert response.headers['Cache-Control'] == 'no-store'
        assert client.get('/api/v1/' + endpoint, headers=auth_headers(settings)).status_code == 200


@pytest.mark.parametrize('credential', ['Bearer wrong', 'Basic abc', 'Bearer ', 'Bearer a b', 'bearer wrong', 'Bearer ' + 'x' * 500])
def test_invalid_credentials_are_rejected(rig, credential):
    settings, _, _ = rig
    with TestClient(create_app(settings, monitor_enabled=False)) as client:
        response = client.get('/api/v1/health', headers={'Authorization': credential})
        assert response.status_code == 401
        assert 'wrong' not in response.text


def test_duplicate_authorization_headers_are_rejected(rig):
    settings, _, _ = rig
    with TestClient(create_app(settings, monitor_enabled=False)) as client:
        assert client.get('/api/v1/health', headers=[('Authorization', f'Bearer {settings.api_token}'),
                                                    ('Authorization', 'Bearer invalid')]).status_code == 401


@pytest.mark.parametrize('token', [None, '', 'password', 'a' * 64, '0123456789abcdef' * 4, 'a' * 63, 'F' * 64, ' ' * 64])
def test_missing_or_invalid_configuration_refuses_startup(rig, token):
    settings, db, _ = rig
    with pytest.raises(ValueError, match='HEIMDALL_API_TOKEN') as error:
        create_app(replace(settings, api_token=token), monitor_enabled=False)
    assert 'password' not in str(error.value)


def test_environment_token_and_redacted_config(monkeypatch, rig):
    settings, _, _ = rig
    monkeypatch.setenv('HEIMDALL_API_TOKEN', settings.api_token)
    assert Settings.from_env().api_token == settings.api_token
    assert settings.api_token not in repr(settings)
    monkeypatch.delenv('HEIMDALL_API_TOKEN')
    with patch('heimdall.config.load_dotenv'):
        assert Settings.from_env().api_token is None


def test_constant_time_comparison_is_used_without_logging_secret(rig, caplog):
    import secrets
    settings, _, _ = rig
    with patch('heimdall.security.secrets.compare_digest', wraps=secrets.compare_digest) as compare:
        with TestClient(create_app(settings, monitor_enabled=False)) as client:
            assert client.get('/api/v1/health', headers=auth_headers(settings)).status_code == 200
        assert compare.call_count == 1
        assert all(len(value) == 32 for value in compare.call_args.args)
    assert settings.api_token not in caplog.text


def test_bucket_is_bounded_and_refills_monotonically():
    now = [0.0]
    bucket = TokenBucket(60, 2, clock=lambda: now[0])
    assert [bucket.retry_after() for _ in range(3)] == [0, 0, 1]
    now[0] = 0.5
    assert bucket.retry_after() == 1
    now[0] = 1
    assert bucket.retry_after() == 0
    now[0] = 10000
    assert [bucket.retry_after() for _ in range(3)] == [0, 0, 1]


def test_authorized_rate_limit_and_proxy_header_spoofing(rig):
    settings, _, _ = rig
    settings = replace(settings, api_rate_limit_per_minute=1, api_rate_limit_burst=2)
    with TestClient(create_app(settings, monitor_enabled=False), headers=auth_headers(settings)) as client:
        assert client.get('/api/v1/health').status_code == 200
        assert client.get('/api/v1/health').status_code == 200
        response = client.get('/api/v1/health', headers={'CF-Connecting-IP': '192.0.2.9', 'X-Forwarded-For': '192.0.2.10'})
        assert response.status_code == 429
        assert int(response.headers['Retry-After']) >= 1
        assert response.json()['error']['code'] == 429


def test_failed_auth_attempts_are_bounded_but_do_not_lock_out_valid_client(rig):
    settings, _, _ = rig
    with TestClient(create_app(settings, monitor_enabled=False)) as client:
        for _ in range(10):
            assert client.get('/api/v1/health').status_code == 401
        assert client.get('/api/v1/health').status_code == 429
        assert client.get('/api/v1/health', headers=auth_headers(settings)).status_code == 200


def test_docs_and_openapi_are_not_exposed(rig):
    settings, _, _ = rig
    with TestClient(create_app(settings, monitor_enabled=False), headers=auth_headers(settings)) as client:
        for path in ['/docs', '/redoc', '/openapi.json']:
            assert client.get(path).status_code == 404


def test_sensitive_identifiers_stay_in_database_not_responses(rig):
    from pathlib import Path
    settings, db, monitor = rig
    settings.log_path.write_bytes((Path(__file__).parent / 'fixtures/single_player.txt').read_bytes())
    monitor.poll_once()
    with db.connect() as conn:
        assert conn.execute('SELECT platform_id FROM players').fetchone()[0] == 'Steam_123456789'
        # Future parser fields also remain private unless explicitly allowed.
        conn.execute("UPDATE activity_events SET details=? WHERE kind='platform'", (json.dumps({
            'playfab_id': 'ABC123', 'platform_id': 'Steam_123456789', 'nested_private': {'secret': 'hidden'}}),))
    with TestClient(create_app(settings, monitor_enabled=False), headers=auth_headers(settings)) as client:
        for endpoint in ENDPOINTS:
            response = client.get('/api/v1/' + endpoint)
            assert response.status_code == 200
            for forbidden in ['ABC123', 'Steam_123456789', '1337785894', 'playfab_id', 'platform_id', 'zdoid', 'nested_private', settings.api_token]:
                assert forbidden not in response.text
