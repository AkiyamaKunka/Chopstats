"""Run 3 decision 4 (#186): the Gemini daily-quota pause lives in
service_health.json and only a success cleared it, so a new GEMINI_API_KEY
plus a restart still waited out the old key's pause (up to 12 h). The bot
process now clears ONLY that pause when it starts; every other health field
stays, and a missing or broken file never stops the start. daily_report.py
runs on a timer and must never clear it, or the pause would never hold."""

import json
import logging
import sys
from types import SimpleNamespace

import pytest

import daily_report
import telegram_bot

PAUSE = {
    "quota_pause_until": "2026-12-14T09:00:00",
    "quota_pause_set_at": "2026-12-13T21:00:00",
    "quota_pause_reason": "429 RESOURCE_EXHAUSTED per day",
}


def _health_with_pause():
    return {
        "gemini": {
            **PAUSE,
            "last_ok_at": "2026-12-13T08:00:00",
            "last_error_at": "2026-12-13T21:00:00",
            "last_error_type": "quota",
            "consecutive_failures": 3,
            "events": [{"at": "2026-12-13T21:00:00", "ok": False,
                        "type": "quota", "probe": False}],
        },
        "daily_report": {"last_ok_at": "2026-12-13T21:30:00"},
        "telegram": {"last_poll_error_at": "2026-12-12T10:00:00"},
    }


def _boot(monkeypatch, health_path, key="gemini-test-key-value"):
    """main() up to its first poll, with nothing real started."""
    order = []

    class BootBot:
        def __init__(self, token):
            order.append("bot")

        def get_updates(self, timeout=30):
            raise KeyboardInterrupt

    monkeypatch.setattr(telegram_bot, "SERVICE_HEALTH_PATH", health_path)
    monkeypatch.setattr(telegram_bot, "TelegramBot", BootBot)
    monkeypatch.setattr(telegram_bot, "BOT_TOKEN", "tok")
    monkeypatch.setattr(telegram_bot, "GEMINI_API_KEY", key)
    monkeypatch.setattr(telegram_bot, "ALLOWED_CHAT_ID", 1)
    monkeypatch.setattr(telegram_bot, "ANDROID_API_KEY", "android")
    monkeypatch.setattr(telegram_bot.genai, "Client",
                        lambda api_key: SimpleNamespace())
    monkeypatch.setattr(telegram_bot, "_start_watchdog_heartbeat", lambda: None)
    monkeypatch.setattr(telegram_bot, "_sd_notify", lambda state: None)
    monkeypatch.setattr(telegram_bot, "_record_boot_and_maybe_alert",
                        lambda bot: None)
    monkeypatch.setattr(telegram_bot, "_sweep_stranded_pending_uploads",
                        lambda bot: None)
    monkeypatch.setattr(telegram_bot, "_failed_upload_items", lambda: [])
    monkeypatch.setattr(telegram_bot, "_build_api_app",
                        lambda bot, client: SimpleNamespace())
    monkeypatch.setattr(telegram_bot, "_serve_api",
                        lambda app, host, port: None)
    monkeypatch.setattr(telegram_bot, "_record_clean_shutdown",
                        lambda: order.append("clean-shutdown"))
    monkeypatch.delenv("TELEGRAM_POLLING", raising=False)
    telegram_bot.main()
    return order


def test_bot_start_clears_only_the_gemini_quota_pause(monkeypatch, tmp_path, caplog):
    health_path = tmp_path / "service_health.json"
    before = _health_with_pause()
    health_path.write_text(json.dumps(before))

    with caplog.at_level(logging.INFO, logger="calorie_bot"):
        order = _boot(monkeypatch, health_path)

    assert order[-1] == "clean-shutdown"
    after = json.loads(health_path.read_text())
    expected = _health_with_pause()
    for key in PAUSE:
        expected["gemini"].pop(key)
    assert after == expected, "only the three quota_pause_* fields may go"
    assert telegram_bot._gemini_quota_pause() is None

    logged = [r.getMessage() for r in caplog.records
              if "quota pause" in r.getMessage().lower()]
    assert len(logged) == 1, logged
    everything = "\n".join(r.getMessage() for r in caplog.records)
    assert "gemini-test-key-value" not in everything
    assert "RESOURCE_EXHAUSTED" not in everything


def test_bot_start_without_a_pause_leaves_the_file_alone(monkeypatch, tmp_path, caplog):
    health_path = tmp_path / "service_health.json"
    health = _health_with_pause()
    for key in PAUSE:
        health["gemini"].pop(key)
    raw = json.dumps(health)
    health_path.write_text(raw)

    with caplog.at_level(logging.INFO, logger="calorie_bot"):
        order = _boot(monkeypatch, health_path)

    assert order[-1] == "clean-shutdown"
    assert health_path.read_text() == raw
    assert not [r for r in caplog.records if "quota pause" in r.getMessage().lower()]


@pytest.mark.parametrize("content", [
    None,                                   # no file at all
    b"{not json",
    b"\xff\xfe\x00 not utf-8 \x80",
    b"[1, 2, 3]",
    b'{"gemini": "not an object"}',
    b'{"gemini": null}',
], ids=["missing", "bad-json", "bad-utf8", "list", "gemini-string", "gemini-null"])
def test_the_start_clear_survives_a_missing_or_broken_health_file(monkeypatch, tmp_path, content):
    """The start-time clear alone: _boot() stubs the boot record, which
    has its own pin below (test_the_real_boot_record_survives_...)."""
    health_path = tmp_path / "service_health.json"
    if content is not None:
        health_path.write_bytes(content)

    order = _boot(monkeypatch, health_path)

    assert order[-1] == "clean-shutdown", "the start-time clear must not stop the start"
    if content is None:
        assert not health_path.exists(), "no pause, nothing to write"
    else:
        assert health_path.read_bytes() == content, "a file we cannot read is left as it was"


@pytest.mark.parametrize("content", [
    b"{not json",
    b"\xff\xfe\x00 not utf-8 \x80",
], ids=["bad-json", "bad-utf8"])
def test_the_real_boot_record_survives_a_broken_health_file(monkeypatch, tmp_path, content):
    """main() records the boot (the crash-loop tripwire) before the clear,
    through service_health.update. A non-UTF-8 file raised
    UnicodeDecodeError out of service_health.load and stopped the start,
    and systemd's Restart=always then looped. It now gets the same
    fail-open treatment as invalid JSON: read as empty, the boot recorded."""
    health_path = tmp_path / "service_health.json"
    health_path.write_bytes(content)
    monkeypatch.setattr(telegram_bot, "SERVICE_HEALTH_PATH", health_path)

    telegram_bot._record_boot_and_maybe_alert(None)   # one boot: no alert

    data = json.loads(health_path.read_text())
    assert len(data["recent_crash_boots"]) == 1


def test_daily_report_never_clears_the_gemini_quota_pause(monkeypatch, tmp_path):
    """daily_report.py runs on a timer: if it cleared the pause, the pause
    would never hold. Its whole run, success path, keeps all three fields."""
    health_path = tmp_path / "service_health.json"
    health_path.write_text(json.dumps(_health_with_pause()))
    monkeypatch.setattr(daily_report, "SERVICE_HEALTH_PATH", health_path)
    monkeypatch.setattr(sys, "argv", ["daily_report.py", "2026-12-13"])
    monkeypatch.setattr(daily_report, "_sync_garmin_activity",
                        lambda target_date: daily_report._record_activity_health(
                            True, target_date, source="garmin"))
    monkeypatch.setattr(daily_report, "generate_report", lambda d: "report")
    monkeypatch.setattr(daily_report, "save_report_file",
                        lambda d, r: tmp_path / "report.txt")
    monkeypatch.setattr(daily_report, "send_telegram", lambda r: True)
    monkeypatch.setattr(daily_report, "send_wechat", lambda r, d: None)

    assert daily_report.main() == 0

    gemini = json.loads(health_path.read_text())["gemini"]
    for key, value in PAUSE.items():
        assert gemini[key] == value


def test_only_the_bot_process_has_the_start_clear():
    """Pin the split: the clear lives in telegram_bot.main(), and
    daily_report.py has no code path that touches the pause."""
    import inspect
    source = inspect.getsource(daily_report)
    assert "quota_pause" not in source
    assert "_clear_gemini_quota_pause_at_start" not in source
    assert "_clear_gemini_quota_pause_at_start()" in inspect.getsource(telegram_bot.main)
