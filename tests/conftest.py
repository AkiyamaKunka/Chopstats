import atexit
import os
import shutil
import site
import sys
import tempfile
from pathlib import Path

import pytest

# A home folder of the suite's own, before anything imports a server module
# (2026-12-12). database.py runs init_db() on
# Path.home()/CalorieTracker/meals.db when it is imported, and config,
# service_health and telegram_bot fix their files under Path.home() at
# import: collection created or migrated the developer's real meals.db,
# tests with no database of their own read it, and config read the real
# dietary profile. Children inherit this HOME too; PYTHONUSERBASE keeps
# the packages `pip install --user` put in place where Python found them
# (it looks for them through HOME otherwise). tests/test_suite_home.py.
REAL_HOME = str(Path.home())
os.environ.setdefault("PYTHONUSERBASE", site.getuserbase())
TEST_HOME = tempfile.mkdtemp(prefix="ct_test_home_")
os.environ["HOME"] = TEST_HOME
atexit.register(shutil.rmtree, TEST_HOME, ignore_errors=True)

sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), '..')))


@pytest.fixture(autouse=True)
def _isolate_service_health_ledger(tmp_path, monkeypatch):
    """Keep every test away from the real ~/CalorieTracker/logs/service_health.json.

    telegram_bot and daily_report resolve their ledger path through a module
    global (SERVICE_HEALTH_PATH, defaulting to the production path under
    Path.home()). Tests that exercise those code paths without patching it
    read AND write the developer's real ledger — real-world state such as an
    active gemini quota_pause_until then flips test outcomes (a pause that
    expired mid-run caused the 2026-07-16 22:46 one-off suite failure).
    Redirect the global to a per-test file by default; tests that patch
    SERVICE_HEALTH_PATH themselves simply override this.
    """
    path = tmp_path / "_autouse_service_health.json"
    for mod_name in ("telegram_bot", "daily_report"):
        mod = sys.modules.get(mod_name)
        if mod is not None and hasattr(mod, "SERVICE_HEALTH_PATH"):
            monkeypatch.setattr(mod, "SERVICE_HEALTH_PATH", path)


@pytest.fixture(autouse=True)
def _isolate_cli_run_folders(tmp_path, monkeypatch):
    """Every CLI run works in a private folder under
    claude_analyzer.CLI_RUNS_DIR, which is ~/CalorieTracker/logs/cli_runs
    on a server (2026-11-28). Keep every test out of the developer's real
    one: a per-test folder by default, which a test can look into after
    its run (tmp_path / "cli_runs"); tests that patch CLI_RUNS_DIR
    themselves override this."""
    import claude_analyzer
    monkeypatch.setattr(claude_analyzer, "CLI_RUNS_DIR",
                        tmp_path / "cli_runs")


@pytest.fixture(autouse=True)
def _no_cli_keep_warm_thread(monkeypatch):
    """telegram_bot.main() starts a thread that reads the installed CLI's
    program file, about 250 MB, again and again until the process ends.
    config loads the developer's .env, so with the analyzer on there each
    test of main() would leave one more behind, and tests that count
    threads would fail after it. test_cli_keep_warm.py, whose program is a
    small file, takes the knob back."""
    monkeypatch.setenv("CLAUDE_CLI_KEEP_WARM_SECONDS", "0")


@pytest.fixture(autouse=True)
def _clear_android_timezone_cache():
    """database.get_android_timezone carries a 30s in-process TTL cache.

    Tests swap DB_PATH per test, so a cached offset from one test's database
    must never leak into the next (tests that monkeypatch the function itself
    bypass the cache entirely and don't need this). Cleared on both sides so
    a test can neither inherit nor bequeath a stale entry.
    """
    import database
    database.clear_android_timezone_cache()
    yield
    database.clear_android_timezone_cache()


@pytest.fixture(autouse=True)
def _no_settings_of_the_developers_server(monkeypatch):
    """config loads the .env of the checkout into the environment. These
    settings change what the server says or which day it is, so a server's
    own would fail its owner's test run. A test that needs one sets it."""
    for name in ("CLAUDE_CODE_MAX_RETRIES", "TELEGRAM_POLLING", "USER_TIMEZONE"):
        monkeypatch.delenv(name, raising=False)


@pytest.fixture(autouse=True)
def _no_real_pushplus_pushes(monkeypatch):
    """Tests must never send a real WeChat push.

    config loads the developer's .env, so utils.PUSHPLUS_TOKEN can hold a
    LIVE token during test runs — and code paths like the getUpdates
    streak-6 outage alert call utils.push_wechat as a side effect of
    ordinary backoff tests. push_wechat reads the module global at call
    time; null it by default. Tests exercising push_wechat set their own
    token (their setattr runs after this one and wins).
    """
    utils_mod = sys.modules.get("utils")
    if utils_mod is None:
        import utils as utils_mod
    monkeypatch.setattr(utils_mod, "PUSHPLUS_TOKEN", None)


@pytest.fixture(autouse=True)
def _empty_parked_photo_queue():
    """telegram_bot._parked_photo_paths is a module-level drain queue.

    A test that parks a photo and stubs the drain left its path behind,
    and the next test whose upload ran the REAL drain analyzed that stale
    photo into its own database: test_crash_recovery's kill-window test
    found a second meal whenever it ran after
    test_parked_photo_kicks_immediate_drain_and_notes_caption. Empty on
    both sides, so no test inherits or bequeaths a parked photo.
    """
    tb = sys.modules.get("telegram_bot")
    if tb is not None:
        tb._parked_photo_paths.clear()
    yield
    tb = sys.modules.get("telegram_bot")
    if tb is not None:
        tb._parked_photo_paths.clear()


@pytest.fixture(autouse=True)
def _forget_answered_strangers():
    """telegram_bot remembers for a day which strangers it answered. The
    tests use the same made-up chat ids, so without this only the first
    one would see a reply. Empty on both sides."""
    def forget():
        tb = sys.modules.get("telegram_bot")
        if tb is not None:
            tb._stranger_replied_at.clear()

    forget()
    yield
    forget()


@pytest.fixture(autouse=True)
def _empty_answer_memo():
    """claude_analyzer keeps the answers of app photo and leftover
    analyses in a module-level memo (2026-11-28). A test that analyzed a
    request through the real analyzer left its answer there, and the next
    test that sent the same request got it back without a CLI run: one of
    the busy-wait tests then saw a 200 where it holds the lock to get a
    503. Empty on both sides, as the parked-photo queue is."""
    import claude_analyzer
    claude_analyzer.clear_answer_memo()
    yield
    claude_analyzer.clear_answer_memo()


@pytest.fixture(autouse=True)
def _no_glm_blind_cooldown():
    """A blind GLM run starts a module-level cool-down (2026-12-13): a
    test that made one must not have the next test's GLM requests
    answered "later" without a run. Off on both sides."""
    import claude_analyzer
    claude_analyzer.clear_glm_blind_cooldown()
    yield
    claude_analyzer.clear_glm_blind_cooldown()


@pytest.fixture(autouse=True)
def _no_refused_garmin_sign_in():
    """The garmin module remembers a refused sign-in between fetches: never
    for the next test's."""
    import garmin
    garmin._sign_in_refused = garmin._unsure_since = None
    yield
    garmin._sign_in_refused = garmin._unsure_since = None


@pytest.fixture(autouse=True)
def _no_closed_window():
    """A refusal by the Claude plan's closed usage window is kept in the
    module for the next app photos: never for the next test's."""
    import claude_analyzer
    claude_analyzer.forget_closed_windows()
    yield
    claude_analyzer.forget_closed_windows()


# ─── Shared app-API test harness (moved from test_api_analyze_endpoints.py:
# fixtures in conftest need no imports, which keeps ruff F811 quiet in every
# suite that uses them) ───
from types import SimpleNamespace  # noqa: E402

import database  # noqa: E402
import telegram_bot  # noqa: E402


class FakeBot:
    def __init__(self):
        self.messages = []

    def send_message(self, chat_id, text, **kw):
        self.messages.append((chat_id, text))
        return {"ok": True}

    def send_photo(self, *a, **kw):
        self.messages.append(("photo", a, kw))
        return {"ok": True}

    def _redact(self, e):
        return str(e)


@pytest.fixture
def client(monkeypatch, tmp_path):
    monkeypatch.setattr(database, "DB_PATH", tmp_path / "api.db")
    database.init_db()
    monkeypatch.setattr(telegram_bot, "ALLOWED_CHAT_ID", 12345)
    monkeypatch.setattr(telegram_bot, "ANDROID_API_KEY", "secret-key")
    monkeypatch.setattr(telegram_bot, "API_UPLOAD_PENDING_DIR", tmp_path / "pending")
    monkeypatch.setattr(telegram_bot, "API_UPLOAD_FAILED_DIR", tmp_path / "failed")
    monkeypatch.setattr(telegram_bot, "SERVICE_HEALTH_PATH", tmp_path / "health.json")
    monkeypatch.setattr(telegram_bot, "maybe_warn_android_vpn_inactive",
                        lambda *a, **kw: None)
    bot = FakeBot()
    app = telegram_bot._build_api_app(bot, object())
    return SimpleNamespace(http=app.test_client(), bot=bot)


def _meals():
    import sqlite3
    with sqlite3.connect(database.DB_PATH) as conn:
        return conn.execute("SELECT COUNT(*) FROM meals").fetchone()[0]


def _ledger_rows():
    import sqlite3
    with sqlite3.connect(database.DB_PATH) as conn:
        return conn.execute("SELECT COUNT(*) FROM photo_ingestions").fetchone()[0]
