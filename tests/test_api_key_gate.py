"""The phone API's key gate fails closed in every server shape (review N4,
2026-12-12).

test_api_analyze_endpoints.test_every_route_refuses_a_caller_without_the_key
walks the real url_map on a server whose key is set, with no header and a
wrong key. This file adds the shapes it does not reach, on every route and
every method:

  * a server with NO key configured. config._clean_env reads an unset or
    empty variable as None, and str(None) is 'None': without the
    "no key, no entry" guard, the header `X-API-Key: None` (or an empty
    one) would open every route of a server set up without a key;
  * a server with no retiring key, the normal shape: the retiring check
    must stay off, or 'None' gets in the same way;
  * a key rotation: the grace window lets the old key in, never an empty
    or junk one.

Every refusal is the exact 401 body, before any work: no CLI, no session,
no analysis, no heartbeat, no Telegram message, no meal or ledger row.

  * a server still on the docs' example key (r3ssec-3). docs/SERVER.md and
    .env.example show ANDROID_API_KEY=replace-with-random-upload-api-key,
    and generating the real key is a separate step: a server started
    before it was done was open to anyone who had read the public repo
    (text_intent ran a stranger's prompt on the owner's Claude plan).

The legacy meal relay (meal_relay.py) keeps its own copy of the gate, so
the same shapes are checked there too (the last tests below).
"""
import io
import json
import re
from pathlib import Path

import pytest

import claude_analyzer
import claude_auth
import config
import database
import meal_relay
import telegram_bot

from conftest import _ledger_rows, _meals

# Routes meant to be reachable without the key. Only Flask's own static
# route; a public route must be added here on purpose.
_PUBLIC_ENDPOINTS = {"static"}

# One body that would carry every route past its own input checks.
_BODY = {"timezone": "+0800", "hashes": ["ab" * 16], "date": "2026-08-02",
         "code": "good-code#state", "image_b64": "aGk=", "prompt": "hi",
         "original_analysis": "{}", "job_id": "abcdefgh12",
         "items": [{"name": "taco"}]}

_REFUSED = ({}, {"X-API-Key": ""}, {"X-API-Key": "None"},
            {"X-API-Key": "wrong"}, {"X-API-Key": "null"})


def _record_work(monkeypatch):
    """Every side effect a route could start, recorded instead of run."""
    touched = []
    for module, name in (
            (telegram_bot, "maybe_warn_android_vpn_inactive"),
            (telegram_bot.database, "update_android_heartbeat"),
            (telegram_bot.database, "get_today_hashes"),
            (telegram_bot.database, "reserve_photo_hash"),
            (claude_analyzer, "_cli_path"),
            (claude_analyzer, "analyze_food_photo"),
            (claude_analyzer, "analyze_leftover_photo"),
            (claude_analyzer, "analyze_text_prompt"),
            (claude_auth, "start_session"),
            (claude_auth, "complete_session"),
            (claude_auth, "cancel_session")):
        monkeypatch.setattr(module, name,
                            lambda *a, _n=name, **k: touched.append(_n))
    return touched


def _guarded_rules(client):
    app = client.http.application
    rules = [r for r in app.url_map.iter_rules()
             if r.endpoint not in _PUBLIC_ENDPOINTS]
    # 13 at the time of writing: a route that disappears is noticed.
    assert len(rules) >= 13, [r.rule for r in rules]
    return rules


def _assert_every_route_refuses(client, monkeypatch, refused):
    touched = _record_work(monkeypatch)
    meals, ledger = _meals(), _ledger_rows()
    asked = 0
    for rule in _guarded_rules(client):
        for method in sorted(rule.methods - {"HEAD", "OPTIONS"}):
            for headers in refused:
                resp = client.http.open(rule.rule, method=method,
                                        headers=headers, json=_BODY)
                asked += 1
                assert resp.status_code == 401, (rule.rule, method, headers)
                assert resp.get_json() == {"error": "Unauthorized"}, (
                    rule.rule, method, headers)
    assert asked >= 13 * len(refused)
    assert touched == []
    assert client.bot.messages == []
    assert (_meals(), _ledger_rows()) == (meals, ledger)
    assert telegram_bot.database.get_last_android_heartbeat() is None


def test_a_server_with_no_key_configured_opens_no_route(client, monkeypatch):
    # What config gives for an unset (or empty) ANDROID_API_KEY.
    monkeypatch.setattr(telegram_bot, "ANDROID_API_KEY", None)
    monkeypatch.setattr(telegram_bot, "ANDROID_API_KEY_RETIRING", None)
    _assert_every_route_refuses(client, monkeypatch, _REFUSED)


def test_with_no_retiring_key_only_the_key_gets_in(client, monkeypatch):
    monkeypatch.setattr(telegram_bot, "ANDROID_API_KEY_RETIRING", None)
    _assert_every_route_refuses(client, monkeypatch, _REFUSED)
    # The gate is not refusing everything: the key itself is let in.
    resp = client.http.post("/api/auth_check",
                            headers={"X-API-Key": "secret-key"})
    assert resp.status_code == 200


def test_a_key_rotation_lets_the_old_key_in_and_nothing_else(client,
                                                              monkeypatch):
    monkeypatch.setattr(telegram_bot, "ANDROID_API_KEY_RETIRING", "old-key")
    _assert_every_route_refuses(client, monkeypatch, _REFUSED)
    for key in ("secret-key", "old-key"):
        resp = client.http.post("/api/auth_check", headers={"X-API-Key": key})
        assert resp.status_code == 200, key


# ── The docs' example key (r3ssec-3) ─────────────────────────────────────

_ROOT = Path(__file__).resolve().parent.parent

# Every file that shows a self-hoster an example key to paste.
_EXAMPLE_FILES = ("docs/SERVER.md", ".env.example",
                  "android/install_and_start.sh",
                  "android/calorie_tracker_upload.example.json")


def _example_values():
    """Each 'replace-with…' example value those files show, by file."""
    found = {}
    for name in _EXAMPLE_FILES:
        text = (_ROOT / name).read_text(encoding="utf-8")
        found[name] = set(re.findall(r"replace-with[\w-]*", text))
    return found


def _documented_key(name):
    text = (_ROOT / name).read_text(encoding="utf-8")
    m = re.search(r"^ANDROID_API_KEY=(\S+)$", text, re.M)
    assert m, f"{name} no longer shows an ANDROID_API_KEY line"
    return m.group(1)


@pytest.mark.parametrize("doc", ["docs/SERVER.md", ".env.example"])
def test_a_server_still_on_the_documented_placeholder_opens_no_route(
        client, monkeypatch, doc):
    placeholder = _documented_key(doc)
    monkeypatch.setattr(telegram_bot, "ANDROID_API_KEY", placeholder)
    monkeypatch.setattr(telegram_bot, "ANDROID_API_KEY_RETIRING", None)
    monkeypatch.setattr(claude_analyzer, "backend_available",
                        lambda *a, **k: True)
    _assert_every_route_refuses(
        client, monkeypatch, _REFUSED + ({"X-API-Key": placeholder},))


def test_the_placeholder_as_the_retiring_key_lets_only_the_real_key_in(
        client, monkeypatch):
    placeholder = _documented_key("docs/SERVER.md")
    monkeypatch.setattr(telegram_bot, "ANDROID_API_KEY_RETIRING", placeholder)
    _assert_every_route_refuses(
        client, monkeypatch, _REFUSED + ({"X-API-Key": placeholder},))
    resp = client.http.post("/api/auth_check",
                            headers={"X-API-Key": "secret-key"})
    assert resp.status_code == 200


def test_every_example_value_in_the_docs_reads_as_a_placeholder():
    """A docs edit cannot quietly reopen the gate: whatever example value
    the files show is still recognised, in any case or padding."""
    found = _example_values()
    assert "replace-with-random-upload-api-key" in found["docs/SERVER.md"]
    assert "replace-with-random-upload-api-key" in found[".env.example"]
    assert "replace-with-the-same-random-value-as-server" in found[
        "android/install_and_start.sh"]
    for name, values in found.items():
        assert values, name
        for value in values:
            for shown in (value, value.upper(), f"  {value}\n"):
                assert config.is_placeholder_secret(shown), (name, shown)
    for real in ("k" * 43, "secret-key", "replace", "my-replace-with-key",
                 "", None, 0):
        assert not config.is_placeholder_secret(real), real


# ── The legacy meal relay ────────────────────────────────────────────────
# RELAY_API_KEY is MEAL_RELAY_API_KEY or ANDROID_API_KEY: None (config's
# _clean_env) or '' when neither is set. hmac.compare_digest(str(provided),
# str(RELAY_API_KEY)) alone would then let `X-API-Key: None` in, or no
# header at all against '', and do_POST would save the meal. The relay's
# "no key, no entry" guard is what stops it.

_RELAY_MEAL = {"analysis": {"is_food": True, "meal_description": "Taco",
                            "total_calories": 300},
               "image_hash": "cd" * 16, "time": "12:30 PM"}


@pytest.fixture
def relay(monkeypatch, tmp_path):
    """A relay whose saves land in a database of the test's own."""
    monkeypatch.setattr(database, "DB_PATH", tmp_path / "relay.db")
    database.init_db()
    monkeypatch.setattr(meal_relay, "TELEGRAM_CHAT_ID", "12345")


def _relay_post(headers):
    """do_POST with [headers] and a food meal: the statuses sent, the body
    written, and how much of the request body was read."""
    body = json.dumps(_RELAY_MEAL).encode()
    handler = object.__new__(meal_relay.MealHandler)
    handler.headers = {**headers, "Content-Length": str(len(body))}
    handler.rfile = io.BytesIO(body)
    handler.wfile = io.BytesIO()
    statuses = []
    handler.send_response = statuses.append
    handler.end_headers = lambda: None
    handler.do_POST()
    return statuses, handler.wfile.getvalue(), handler.rfile.tell()


def _assert_the_relay_refuses(refused):
    meals, ledger = _meals(), _ledger_rows()
    for headers in refused:
        handler = object.__new__(meal_relay.MealHandler)
        handler.headers = headers
        assert handler._authorized() is False, headers
        statuses, body, read = _relay_post(headers)
        assert statuses == [401], headers
        assert body == b'{"error": "Unauthorized"}', headers
        assert read == 0, headers
    assert (_meals(), _ledger_rows()) == (meals, ledger)


@pytest.mark.parametrize("unset", [None, ""], ids=["None", "empty"])
def test_a_meal_relay_with_no_key_configured_saves_nothing(relay, monkeypatch,
                                                           unset):
    monkeypatch.setattr(meal_relay, "RELAY_API_KEY", unset)
    _assert_the_relay_refuses(_REFUSED)


def test_a_meal_relay_lets_its_key_in_and_nothing_else(relay, monkeypatch):
    monkeypatch.setattr(meal_relay, "RELAY_API_KEY", "relay-key")
    _assert_the_relay_refuses(_REFUSED)
    # The gate is not refusing everything: the key itself saves the meal.
    statuses, body, _ = _relay_post({"X-API-Key": "relay-key"})
    assert statuses == [200]
    assert json.loads(body) == {"status": "saved"}
    assert _meals() == 1


def test_a_meal_relay_still_on_the_documented_placeholder_saves_nothing(
        relay, monkeypatch):
    placeholder = _documented_key("docs/SERVER.md")
    monkeypatch.setattr(meal_relay, "RELAY_API_KEY", placeholder)
    _assert_the_relay_refuses(_REFUSED + ({"X-API-Key": placeholder},))
