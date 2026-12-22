"""Signing in: the setup code, sessions that really end, and guessing that is slowed down."""

import asyncio
import json
import re
import time

import httpx
import pytest
from fastapi.testclient import TestClient

from app import config as config_mod
from app import main
from app.config import AppConfig
from app.engine import Engine


@pytest.fixture
def client(monkeypatch, tmp_path):
    """A fresh appliance without a password."""
    monkeypatch.setattr(main, "UPDATE_DIR", tmp_path / "updates")
    monkeypatch.setattr(main, "save_config",
                        lambda cfg: config_mod.save_config(cfg, tmp_path / "config.yaml"))
    monkeypatch.setattr(main, "engine", Engine(AppConfig()))
    return TestClient(main.app)


def set_up(client, password="first-password"):
    r = client.post("/api/password", json={"new_password": password,
                                           "setup_code": main._setup_code()})
    assert r.status_code == 200


def sign_in(client, password="first-password"):
    return client.post("/api/login", json={"password": password})


def signed_in(client) -> bool:
    return client.get("/api/config").status_code == 200


# --- before a password is set -------------------------------------------------------------
PUBLIC = {"/api/status", "/api/health", "/api/session", "/api/login", "/api/logout",
          "/api/password"}


def test_nothing_is_open_before_a_password_is_set(client, tmp_path):
    # Every endpoint there is, so a new one without a login has to be listed here.
    calls = [(m, r.path) for r in main.app.routes if getattr(r, "path", "").startswith("/api/")
             for m in r.methods - {"HEAD"} if r.path not in PUBLIC]
    assert len(calls) > 25
    for method, path in calls:
        r = client.request(method, re.sub(r"{\w+}", "1", path))
        assert r.status_code == 401, (method, path)
    r = client.post("/api/update/upload", files={"file": ("x.tar.gz", b"x")})
    assert r.status_code == 401 and not (tmp_path / "updates").exists()


def test_the_first_password_needs_the_setup_code(client):
    for code in (None, "", "WRONG"):
        r = client.post("/api/password", json={"new_password": "mine-now", "setup_code": code})
        assert r.status_code == 401 and not main.engine.cfg.ui_password_hash
    typed = main._setup_code().lower().replace("-", " ")
    r = client.post("/api/password", json={"new_password": "mine-now", "setup_code": typed})
    assert r.status_code == 200
    assert not main.SETUP_CODE_FILE.exists()
    assert sign_in(client, "mine-now").status_code == 200 and signed_in(client)


def test_the_setup_code_is_private_and_survives_a_restart(client):
    code = main._setup_code()
    assert main._setup_code() == code and len(code) == 9
    assert main.SETUP_CODE_FILE.stat().st_mode & 0o777 == 0o600


def test_the_service_starts_even_if_the_code_cannot_be_written(client, monkeypatch, tmp_path):
    monkeypatch.setattr(main.db, "init_db", lambda: None)
    monkeypatch.setattr(main, "load_config", AppConfig)
    (tmp_path / "file").write_text("")
    monkeypatch.setattr(main, "SETUP_CODE_FILE", tmp_path / "file" / "setup-code")
    with client:
        assert client.get("/api/health").status_code == 200


def test_the_setup_code_does_not_replace_the_current_password(client):
    code = main._setup_code()
    set_up(client)
    r = client.post("/api/password", json={"new_password": "takeover", "setup_code": code})
    assert r.status_code == 401
    assert sign_in(client).status_code == 200


# --- sessions -----------------------------------------------------------------------------
def test_signing_out_ends_the_session_for_a_copied_cookie_too(client):
    set_up(client)
    sign_in(client)
    copied = client.cookies.get(main.SESSION_COOKIE)
    other = TestClient(main.app)
    sign_in(other)
    client.post("/api/logout")
    client.cookies.clear()
    client.cookies.set(main.SESSION_COOKIE, copied)
    assert not signed_in(client)
    assert signed_in(other)  # only this one


def test_signing_out_without_a_session_records_nothing(client):
    set_up(client)
    client.cookies.set(main.SESSION_COOKIE, "made-up")
    assert client.post("/api/logout").status_code == 200
    assert not main.REVOKED_SESSIONS.exists()


def test_expired_sign_outs_are_forgotten(client):
    main.REVOKED_SESSIONS.write_text(json.dumps({"old": time.time() - 1}))
    main._revoke_session("new")
    assert set(main._revoked_sessions()) == {"new"}


def test_a_new_password_ends_every_other_session(client):
    set_up(client)
    other = TestClient(main.app)
    sign_in(client)
    sign_in(other)
    r = client.post("/api/password", json={"new_password": "second-password",
                                           "current_password": "first-password"})
    assert r.status_code == 200
    assert signed_in(client) and not signed_in(other)


# --- guessing -----------------------------------------------------------------------------
def test_guessing_has_to_wait_and_the_right_password_works_afterwards(client, monkeypatch):
    set_up(client)
    codes = [sign_in(client, "wrong").status_code for _ in range(main.ATTEMPTS_FREE + 1)]
    assert codes == [401] * main.ATTEMPTS_FREE + [429]
    r = sign_in(client)  # not even the right one, or the answer would tell
    assert r.status_code == 429 and int(r.headers["Retry-After"]) > 0
    now = time.monotonic()
    monkeypatch.setattr(main.time, "monotonic", lambda: now + main.ATTEMPT_WAIT_MAX_S + 1)
    assert sign_in(client).status_code == 200
    assert main._attempts == {}


def test_the_current_password_cannot_be_guessed_either(client):
    set_up(client)
    codes = [client.post("/api/password", json={"new_password": "x" * 8,
                                                "current_password": "wrong"}).status_code
             for _ in range(main.ATTEMPTS_FREE + 1)]
    assert codes[-1] == 429


async def test_parallel_guesses_do_not_get_past_the_limit(client, monkeypatch):
    set_up(client)
    monkeypatch.setattr(main, "_attempt_lock", asyncio.Lock())  # bound to this test's loop
    transport = httpx.ASGITransport(app=main.app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as c:
        answers = await asyncio.gather(
            *(c.post("/api/login", json={"password": "wrong"}) for _ in range(12)))
    assert [r.status_code for r in answers].count(401) == main.ATTEMPTS_FREE


def test_one_address_does_not_lock_out_another(client):
    set_up(client)
    for _ in range(main.ATTEMPTS_FREE):
        sign_in(client, "wrong")
    assert sign_in(client).status_code == 429
    elsewhere = TestClient(main.app, client=("192.0.2.7", 1234))
    assert sign_in(elsewhere).status_code == 200


def test_the_list_of_addresses_stays_bounded(client, monkeypatch):
    monkeypatch.setattr(main, "ATTEMPT_CLIENTS_MAX", 3)
    for i in range(10):
        main._attempt_failed(f"192.0.2.{i}")
    assert list(main._attempts) == ["192.0.2.7", "192.0.2.8", "192.0.2.9"]
