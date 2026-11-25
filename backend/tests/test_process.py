import json
from dataclasses import replace
from datetime import datetime, timedelta, timezone
from unittest.mock import Mock, patch

import pytest
from fastapi.testclient import TestClient

from conftest import append, rows, auth_headers
from heimdall.api import create_app
from heimdall.config import Settings
from heimdall.parser import parse_line
from heimdall.process import ProcessInstance, ProcessMonitor, ProcessSample, WindowsProcessProbe, availability, record_sample
from test_events import connect, count

NOW = datetime(2026, 11, 25, 20, tzinfo=timezone.utc)
START = (NOW - timedelta(hours=4)).isoformat()


def state(evidence=None, status='online'):
    return {'last_evidence_at': evidence, 'availability': status}


def process(status='running', start=START, observed=NOW, pid=10):
    return {'status': status, 'observed_at': observed.isoformat(),
            'instances': json.dumps([{'pid': pid, 'started_at': start}]) if status == 'running' else '[]'}


def test_quiet_initialized_server_stays_online():
    result, fresh, _ = availability(state('2026-11-25T17:19:13+00:00'), process(), Settings(), 'watching', NOW)
    assert result == 'online' and not fresh


@pytest.mark.parametrize('evidence', [None, '2026-11-25T15:19:13+00:00'])
def test_running_process_is_not_initialized(evidence):
    assert availability(state(evidence), process(), Settings(), 'watching', NOW)[0] == 'starting'


def test_shutdown_does_not_prove_running_process_is_ready():
    assert availability(state(START, 'offline'), process(), Settings(), 'watching', NOW)[0] == 'offline'


def test_stopped_process_overrides_log_activity():
    assert availability(state(NOW.isoformat()), process('stopped'), Settings(), 'watching', NOW)[0] == 'offline'


def test_probe_error_falls_back_to_fresh_log_evidence():
    assert availability(state(NOW.isoformat()), process('unknown'), Settings(), 'watching', NOW)[0] == 'online'
    assert availability(state(START), process('unknown'), Settings(), 'watching', NOW)[0] == 'unknown'


def test_stale_process_probe_does_not_prove_offline():
    assert availability(state(START), process('stopped', observed=NOW-timedelta(minutes=1)), Settings(), 'watching', NOW)[0] == 'unknown'


def test_multiple_processes_are_ambiguous():
    p = process()
    p['instances'] = json.dumps([{'pid': 10, 'started_at': START}, {'pid': 11, 'started_at': START}])
    assert availability(state(NOW.isoformat()), p, Settings(), 'watching', NOW)[0] == 'unknown'


def test_restart_ends_stale_sessions_without_precise_disconnect(rig):
    settings, db, monitor = rig
    append(settings, connect('A'), count(1))
    monitor.poll_once()
    with db.connect() as conn:
        record_sample(conn, ProcessSample('running', (ProcessInstance(10, START),)))
        record_sample(conn, ProcessSample('running', (ProcessInstance(10, NOW.isoformat()),)))
    session, = rows(db, 'sessions')
    assert session['end_kind'] == 'unknown'
    assert session['disconnected_at'] is None and session['duration_seconds'] is None
    assert session['end_reason'] == 'process_restarted'


def test_stopped_process_ends_session_and_query_failures_do_not(rig):
    settings, db, monitor = rig
    append(settings, connect('A'), count(1))
    monitor.poll_once()
    with db.connect() as conn:
        record_sample(conn, ProcessSample('unknown', error='access_denied'))
    assert rows(db, 'sessions')[0]['state'] == 'open'
    with db.connect() as conn:
        record_sample(conn, ProcessSample('stopped'))
    assert rows(db, 'sessions')[0]['end_kind'] == 'unknown'


def test_same_process_preserves_quiet_sessions_across_backend_restart(rig):
    settings, db, monitor = rig
    append(settings, connect('A'), count(1))
    monitor.poll_once()
    probe = Mock(sample=Mock(return_value=ProcessSample('running', (ProcessInstance(10, START),))))
    ProcessMonitor(db, settings, probe).poll_once()
    ProcessMonitor(db, settings, probe).poll_once()
    assert rows(db, 'sessions')[0]['state'] == 'open'
    assert len([e for e in rows(db, 'activity_events') if e['kind'] == 'process_state']) == 1


def test_restart_detection_preserves_new_process_sessions(rig):
    settings, db, monitor = rig
    with db.connect() as conn:
        record_sample(conn, ProcessSample('running', (ProcessInstance(9, '2026-11-25T10:00:00+00:00'),)))
    append(settings, connect('A'), count(1))
    monitor.poll_once()
    with db.connect() as conn:
        record_sample(conn, ProcessSample('running', (ProcessInstance(10, START),)))
    assert rows(db, 'sessions')[0]['state'] == 'open'


def test_platform_unsupported_and_access_failure():
    with patch('heimdall.process.sys.platform', 'linux'):
        assert WindowsProcessProbe().sample('test').status == 'unknown'
    with patch('heimdall.process.sys.platform', 'win32'), patch.object(WindowsProcessProbe, '_sample', side_effect=OSError):
        assert WindowsProcessProbe().sample('test').status == 'unknown'


def test_injected_probe_and_api_preserve_identity_uncertainty(rig):
    settings, db, monitor = rig
    append(settings, connect('A'), connect('B'), count(2), count(1, lost=True))
    monitor.poll_once()
    probe = Mock(sample=Mock(return_value=ProcessSample('running', (ProcessInstance(10, START),))))
    app = create_app(settings, monitor_enabled=False, process_probe=probe)
    with TestClient(app, headers=auth_headers(settings)) as client:
        app.state.process_monitor.poll_once()
        status = client.get('/api/v1/server/status').json()['data']
        assert status['availability'] == 'online'
        assert status['process']['name'] == 'valheim_server.exe'
        assert all(p['session']['state'] == 'uncertain' for p in client.get('/api/v1/players/online').json()['data'])


def test_quiet_process_continuity_supports_observed_presence(rig):
    settings, db, monitor = rig
    append(settings, connect('A'), count(1), 'PlayFab socket with remote ID playfab/A received local Platform ID Steam_A')
    monitor.poll_once()
    probe = Mock(sample=Mock(return_value=ProcessSample('running', (ProcessInstance(10, START),))))
    app = create_app(settings, monitor_enabled=False, process_probe=probe)
    with TestClient(app, headers=auth_headers(settings)) as client:
        app.state.process_monitor.poll_once()
        assert client.get('/api/v1/players/online').json()['data'][0]['presence'] == 'observed_online'
        with db.connect() as conn:
            record_sample(conn, ProcessSample('unknown', error='access_denied'))
        assert client.get('/api/v1/players/online').json()['data'][0]['presence'] == 'possibly_online'


def test_untimestamped_identity_does_not_reuse_shutdown_as_initialization(rig):
    settings, db, monitor = rig
    append(settings, '11/25/2026 11:20:00: Shutting down server',
           'PlayFab socket with remote ID playfab/A received local Platform ID Steam_A')
    monitor.poll_once()
    assert rows(db, 'server_state')[0]['availability'] == 'offline'


def test_zoneinfo_applies_dst_and_preserves_legacy_offset(monkeypatch):
    for key in ('LOG_TIMEZONE', 'LOG_UTC_OFFSET'):
        monkeypatch.delenv(key, raising=False)
    settings = Settings()
    winter = parse_line('11/25/2026 11:00:00: RPC_Disconnect', settings.timezone)
    summer = parse_line('07/25/2026 11:00:00: RPC_Disconnect', settings.timezone)
    assert winter.occurred_at == '2026-11-25T17:00:00+00:00'
    assert summer.occurred_at == '2026-07-25T16:00:00+00:00'
    assert parse_line('07/25/2026 11:00:00: RPC_Disconnect', replace(settings, log_utc_offset='-06:00').timezone).occurred_at == '2026-07-25T17:00:00+00:00'
    monkeypatch.setenv('LOG_TIMEZONE', 'America/Chicago')
    monkeypatch.setenv('LOG_UTC_OFFSET', '-06:00')
    assert Settings.from_env().log_utc_offset is None


@pytest.mark.parametrize('prefix', ['11/01/2026 01:30:00', '03/08/2026 02:30:00'])
def test_dst_ambiguous_and_nonexistent_times_remain_unknown(prefix):
    assert parse_line(prefix + ': RPC_Disconnect', Settings().timezone).occurred_at is None
