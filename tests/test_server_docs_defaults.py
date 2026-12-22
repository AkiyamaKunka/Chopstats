"""The restaurant-lookup knob defaults an owner reads are the code's.

docs/SERVER_DEPLOY.md (the knob table and the sentence above it) and
.env.example each state a default for the CLAUDE_LOOKUP_* knobs. An owner
sets up a server from those two files, not from the code, so a default
that changes in claude_analyzer.py or lookup_jobs.py must change there
too. These tests fail when one side moves without the other.

The same holds for the app's busy wait, CLAUDE_API_BUSY_WAIT_SECONDS
(2026-11-28), for the answer memo, CLAUDE_API_ANSWER_MEMO_SECONDS
(2026-11-28), and for the reads that keep the CLI's program file in
memory, CLAUDE_CLI_KEEP_WARM_SECONDS: their tests are at the end of this
file.
"""
import os
import re
import subprocess
import sys

import pytest

import claude_analyzer
import lookup_jobs
import shared_generated

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))

# knob -> the default the code uses, as the two files print it
CODE_DEFAULTS = {
    "CLAUDE_LOOKUP_MODEL": claude_analyzer.LOOKUP_MODEL_DEFAULT,
    "CLAUDE_LOOKUP_TIMEOUT_SECONDS": str(
        claude_analyzer.LOOKUP_TIMEOUT_SECONDS_DEFAULT),
    "CLAUDE_LOOKUP_INIT_SECONDS": str(
        claude_analyzer.LOOKUP_INIT_DEADLINE_SECONDS),
    "CLAUDE_LOOKUP_DAILY_CAP": str(lookup_jobs.DAILY_CAP_DEFAULT),
    "CLAUDE_LOOKUP_KEY_SOURCE": ",".join(
        claude_analyzer.LOOKUP_KEY_SOURCES_DEFAULT),
}


def _read(*parts):
    with open(os.path.join(ROOT, *parts), encoding="utf-8") as f:
        return f.read()


def _deploy_table():
    """{knob: (default cell, meaning cell)} from SERVER_DEPLOY.md."""
    rows = {}
    for line in _read("docs", "SERVER_DEPLOY.md").splitlines():
        m = re.match(r"^\| `(CLAUDE_LOOKUP_[A-Z_]+)` \| ([^|]+) \| (.*) \|$",
                     line)
        if m:
            assert m.group(1) not in rows, "knob listed twice: " + m.group(1)
            rows[m.group(1)] = (m.group(2).strip().strip("`"), m.group(3))
    return rows


def _env_example_lines():
    """{knob: its comment} from the commented knob lines of .env.example."""
    rows = {}
    for line in _read(".env.example").splitlines():
        m = re.match(r"^# (CLAUDE_LOOKUP_[A-Z_]+)=\s*#\s*(.*)$", line)
        if m:
            assert m.group(1) not in rows, "knob listed twice: " + m.group(1)
            rows[m.group(1)] = m.group(2)
    return rows


def _clamp(fn, monkeypatch, knob):
    """(lowest, highest) value [fn] returns for [knob]."""
    monkeypatch.setenv(knob, "-999999")
    low = fn()
    monkeypatch.setenv(knob, "999999")
    return low, fn()


def test_both_files_list_every_lookup_knob():
    knobs = set(CODE_DEFAULTS) | {"CLAUDE_LOOKUP_ENABLED"}
    assert set(_deploy_table()) == knobs
    assert set(_env_example_lines()) == knobs


@pytest.mark.parametrize("knob", sorted(CODE_DEFAULTS))
def test_deploy_guide_states_the_code_default(knob):
    assert _deploy_table()[knob][0] == CODE_DEFAULTS[knob]


def test_deploy_guide_says_the_endpoints_are_off_by_default(monkeypatch):
    monkeypatch.delenv("CLAUDE_LOOKUP_ENABLED", raising=False)
    assert lookup_jobs.is_enabled() is False
    assert _deploy_table()["CLAUDE_LOOKUP_ENABLED"][0] == "off"
    assert "(default off" in _env_example_lines()["CLAUDE_LOOKUP_ENABLED"]


def test_deploy_guide_states_the_code_clamps(monkeypatch):
    table = _deploy_table()
    low, high = _clamp(claude_analyzer.lookup_timeout_seconds, monkeypatch,
                       "CLAUDE_LOOKUP_TIMEOUT_SECONDS")
    assert "(%d–%d)" % (low, high) in table["CLAUDE_LOOKUP_TIMEOUT_SECONDS"][1]
    low, high = _clamp(claude_analyzer.lookup_init_deadline_seconds,
                       monkeypatch, "CLAUDE_LOOKUP_INIT_SECONDS")
    assert "(%d–%d)" % (low, high) in table["CLAUDE_LOOKUP_INIT_SECONDS"][1]


def test_deploy_guide_sentence_names_the_default_limit():
    text = " ".join(_read("docs", "SERVER_DEPLOY.md").split())
    assert ("the default limit is %d s"
            % claude_analyzer.LOOKUP_TIMEOUT_SECONDS_DEFAULT) in text


def test_env_example_states_the_code_defaults_and_clamps(monkeypatch):
    lines = _env_example_lines()
    assert lines["CLAUDE_LOOKUP_MODEL"].startswith(
        "%s (default)" % claude_analyzer.LOOKUP_MODEL_DEFAULT)
    for knob, fn in (
            ("CLAUDE_LOOKUP_TIMEOUT_SECONDS",
             claude_analyzer.lookup_timeout_seconds),
            ("CLAUDE_LOOKUP_INIT_SECONDS",
             claude_analyzer.lookup_init_deadline_seconds),
            ("CLAUDE_LOOKUP_DAILY_CAP", lookup_jobs.daily_cap)):
        low, high = _clamp(fn, monkeypatch, knob)
        assert ("(%s, clamp %d..%d)" % (CODE_DEFAULTS[knob], low, high)
                in lines[knob]), knob
    assert ("(%s)" % CODE_DEFAULTS["CLAUDE_LOOKUP_KEY_SOURCE"]
            in lines["CLAUDE_LOOKUP_KEY_SOURCE"])


def test_both_example_env_files_name_the_default_gemini_model():
    """A server set up from an example got the model written there, not the
    default: .env.example went on naming a model that Google had retired."""
    for name in (".env.example", os.path.join("docs", "SERVER.md")):
        assert re.findall(r"(?m)^GEMINI_MODEL=(.*)$", _read(name)) == [
            shared_generated.GEMINI_MODEL_DEFAULT], name


def test_env_example_states_how_often_a_run_tries_again(monkeypatch):
    monkeypatch.delenv("CLAUDE_CODE_MAX_RETRIES", raising=False)
    assert re.findall(r"(?m)^# CLAUDE_CODE_MAX_RETRIES=(.*)$",
                      _read(".env.example")) == [
        claude_analyzer._cli_env()["CLAUDE_CODE_MAX_RETRIES"]]


def test_the_example_service_finds_the_cli_and_outlives_a_killed_run():
    """Its PATH held only the venv's bin, so a server set up from the page
    never found the `claude` that Anthropic's installer puts in
    ~/.local/bin of the service's user. And systemd's default ends the
    whole service when the kernel kills one CLI run for memory."""
    unit = _read("docs", "SERVER.md").split("[Service]")[1].split("[Install]")[0]
    (path,) = re.findall(r'(?m)^Environment="PATH=(.*)"$', unit)
    (user,) = re.findall(r"(?m)^User=(.*)$", unit)
    assert "/home/%s/.local/bin" % user in path.split(":")
    assert {"/usr/local/bin", "/usr/bin"} < set(path.split(":"))  # node, npx
    assert re.findall(r"(?m)^OOMPolicy=(.*)$", unit) == ["continue"]


def test_a_server_for_the_app_gets_an_https_address_before_the_app_uses_it():
    """The app refuses an http:// address. The guide called HTTPS optional,
    and its section for the app went on to "tap Connect Claude in the app",
    which cannot reach a server without it."""
    guide = _read("docs", "SERVER.md")
    head, _, *rows = re.search(
        r"(?ms)^## Requirements\n\n(.*?)\n\n", guide).group(1).splitlines()
    column = [cell.strip() for cell in head.split("|")].index("For the app")
    assert "https://" in " ".join(row.split("|")[column] for row in rows)
    section = guide.split("### A server for the app only")[1].split("\n### ")[0]
    before, _, _ = section.partition("**Connect Claude**")
    assert "https://" in before and "(SERVER_TLS.md)" in before


@pytest.mark.parametrize("damaged", [False, True])
def test_the_import_gate_of_a_deploy_sees_a_database_that_does_not_open(
        tmp_path, damaged):
    """The import itself keeps that error for the program that starts, so
    the gate has to ask for it."""
    if damaged:
        (tmp_path / "CalorieTracker").mkdir()
        (tmp_path / "CalorieTracker" / "meals.db").write_bytes(b"junk" * 500)
    (code,) = re.findall(r"(?m)^GATE=.* -c '([^']+)'",
                         _read("docs", "SERVER_DEPLOY.md"))
    proc = subprocess.run(
        [sys.executable, "-c", code], cwd=ROOT, capture_output=True,
        text=True, timeout=120, env={**os.environ, "HOME": str(tmp_path)})
    assert ("import ok" in proc.stdout.splitlines()) is not damaged, (
        proc.stdout[-300:], proc.stderr[-300:])


# ─── CLAUDE_API_BUSY_WAIT_SECONDS: the app's wait for a busy CLI ────────
#
# SERVER_DEPLOY.md gives the knob a table of its own ("Two app requests
# at once"), SERVER.md repeats the numbers in its response contract, and
# .env.example lists the knob with the other analyzer knobs.

BUSY_KNOB = "CLAUDE_API_BUSY_WAIT_SECONDS"


def _busy_deploy_row():
    """(default cell, meaning cell) of the knob's row in SERVER_DEPLOY.md."""
    rows = [m.groups() for m in (
        re.match(r"^\| `%s` \| ([^|]+) \| (.*) \|$" % BUSY_KNOB, line)
        for line in _read("docs", "SERVER_DEPLOY.md").splitlines()) if m]
    assert len(rows) == 1, rows
    return rows[0][0].strip().strip("`"), rows[0][1]


def _busy_env_comment():
    lines = re.findall(r"(?m)^# %s=\s*#\s*(.*)$" % BUSY_KNOB,
                       _read(".env.example"))
    assert len(lines) == 1, lines
    return lines[0]


def test_both_files_state_the_busy_wait_default_and_clamp(monkeypatch):
    monkeypatch.delenv(BUSY_KNOB, raising=False)
    default = claude_analyzer.busy_wait_seconds()
    assert default == claude_analyzer.BUSY_WAIT_SECONDS_DEFAULT
    low, high = _clamp(claude_analyzer.busy_wait_seconds, monkeypatch,
                       BUSY_KNOB)
    assert (low, high) == (0, claude_analyzer.BUSY_WAIT_SECONDS_MAX)

    cell, meaning = _busy_deploy_row()
    assert cell == str(default)
    assert "(%d–%d)" % (low, high) in meaning
    # 0 is a documented setting, not only the bottom of the clamp.
    assert "`0` switches the wait off" in meaning
    assert "(%d, clamp %d..%d)" % (default, low, high) in _busy_env_comment()
    # Under systemd a comment after the number is part of the value, the
    # value is then junk, and junk reads as the default: `…=0   # off`
    # left the wait on. Both entries say so, with the default (review
    # 2026-11-28). The journal's line for it is pinned in
    # tests/test_claude_analyzer.py.
    advice = ("Write the number alone on its line: systemd keeps a comment "
              "after it as part of the value, the value is then not a "
              "number, and the wait stays at %d s" % default)
    assert advice in meaning
    assert advice in " ".join(
        _read(".env.example").replace("\n# ", " ").split())


def test_the_guides_state_the_busy_wait_numbers_the_code_uses():
    """The default wait, how many requests may wait, and the Retry-After
    of the busy 503: said in both guides. .env.example says how many may
    wait as well (its default and clamp are pinned above)."""
    wait = "the default wait is %d s" % claude_analyzer.BUSY_WAIT_SECONDS_DEFAULT
    places = "at most %d requests wait" % claude_analyzer.BUSY_WAIT_MAX_WAITERS
    header = "`Retry-After: %d`" % claude_analyzer.BUSY_RETRY_AFTER_SECONDS
    for name in ("SERVER_DEPLOY.md", "SERVER.md"):
        text = " ".join(_read("docs", name).split())
        assert wait in text, name
        assert places in text.lower(), name
        assert header in text, name
    assert places in " ".join(
        _read(".env.example").replace("\n# ", " ").split())


def _iphone_scan_deadline():
    """Seconds after which an iPhone background scan gives up on a request
    still running: iosRunDeadline in the app's background scan code."""
    found = re.findall(
        r"(?m)^const Duration iosRunDeadline = Duration\(seconds: (\d+)\);$",
        _read("app", "lib", "ui", "background_glue.dart"))
    assert len(found) == 1, (
        "app/lib/ui/background_glue.dart should have exactly one line "
        "`const Duration iosRunDeadline = Duration(seconds: N);` and has "
        "%d. The guides quote that deadline as the reason to keep the "
        "wait near 20 s: read it from where it is now." % len(found))
    return int(found[0])


def test_the_guides_give_the_iphone_scan_deadline_the_app_has():
    """The reason to keep the wait near 20 s is a number of the app's, not
    of the server's: how long an iPhone background scan gives its request.
    The deploy guide and .env.example quote it, and so does SERVER.md,
    where it says that such a scan often does not get its answer in time.
    When the app changes the number, these sentences change with it, and
    the default wait is looked at again (tests/test_claude_analyzer.py
    compares the two)."""
    seconds = _iphone_scan_deadline()
    assert ("An iPhone background scan gives up on its request %d s after "
            "the scan began." % seconds) in " ".join(
                _read("docs", "SERVER_DEPLOY.md").split())
    assert ("it gives up on its request %d s after the scan began"
            % seconds) in " ".join(_read("docs", "SERVER.md").split())
    assert ("an iPhone background scan gives up on its request after %d s"
            % seconds) in " ".join(
                _read(".env.example").replace("\n# ", " ").split())


def test_the_guides_say_how_long_a_reply_can_take(monkeypatch):
    """A reply to the app can take the wait for a busy CLI and then one
    whole analysis. SERVER_TLS.md gives those numbers to whoever puts a
    proxy in front: it said "about two minutes", which was the analysis
    alone. And curl in the deploy guide's smoke test F must be given more
    than the longest case, or a slow pass is cut off and reads as a
    failure: its 170 s were set before the wait existed (review
    2026-11-28)."""
    monkeypatch.delenv("CLAUDE_ANALYZER_TIMEOUT_SECONDS", raising=False)
    analysis = claude_analyzer._timeout_seconds()
    wait = claude_analyzer.BUSY_WAIT_SECONDS_DEFAULT
    highest = claude_analyzer.BUSY_WAIT_SECONDS_MAX
    tls = " ".join(_read("docs", "SERVER_TLS.md").split())
    assert ("a photo or text analysis is given up to %d s" % analysis) in tls
    assert ("first waits for it, up to %d s." % wait) in tls
    assert ("So a reply can take up to %d s, and up to %d s with `%s` at "
            "its highest (%d)." % (analysis + wait, analysis + highest,
                                   BUSY_KNOB, highest)) in tls

    deploy = _read("docs", "SERVER_DEPLOY.md")
    limits = re.findall(
        r"curl -s -m (\d+) -o /tmp/photo_reply\.json[^\n]*\\\n"
        r"[^\n]*/api/analyze_photo\n", deploy)
    assert len(limits) == 1, limits
    assert int(limits[0]) > analysis + highest
    assert ("curl gives it %s s: the longest wait for a busy CLI, %d s, "
            "then one analysis at its limit, %d s" % (
                limits[0], highest, analysis)) in deploy


def test_the_deploy_guide_quotes_the_journal_lines_the_code_writes():
    """The busy-wait section tells the owner what to look for in the
    journal: the start of every line about a request that found another
    analysis on the CLI, and the line of a lookup that a request stopped
    (a Telegram photo that stopped one and then ran has no other line:
    tests/test_claude_analyzer.py). Both are the analyzer's own words."""
    guide = " ".join(_read("docs", "SERVER_DEPLOY.md").split())
    source = _read("claude_analyzer.py")
    for line in ("Claude CLI busy",
                 "Restaurant lookup pre-empted by a foreground request."):
        assert "`%s`" % line in guide, line
        assert '"%s' % line in source, line



def test_the_day_one_check_counts_lines_the_server_writes():
    """The deploy guide's day-one check counts journal lines by their
    words (#148, #178, #198): each must be the code's own, or the count
    reads 0 for a line that is there."""
    guide = _read("docs", "SERVER_DEPLOY.md")
    for words, name in (
            ("No model answered the run", "claude_analyzer.py"),
            ("body stopped part way", "telegram_bot.py"),
            ("Connection limit (", "utils.py"),
            ("GLM vision cool-down", "claude_analyzer.py"),
            ("Could not clear the Gemini quota pause", "telegram_bot.py")):
        assert words in _read(name), (words, name)
        assert "|%s" % words.replace("(", "\\(") in guide, words

# ─── CLAUDE_API_ANSWER_MEMO_SECONDS: the answer kept for the same request
# (2026-11-28) ─────────────────────────────────────────────────────────
#
# SERVER_DEPLOY.md gives the knob a table of its own ("The same photo
# again"), SERVER.md repeats the numbers in its response contract, and
# .env.example lists the knob after the busy wait.

MEMO_KNOB = "CLAUDE_API_ANSWER_MEMO_SECONDS"


def _knob_deploy_row(knob):
    """(default cell, meaning cell) of [knob]'s row in SERVER_DEPLOY.md."""
    rows = [m.groups() for m in (
        re.match(r"^\| `%s` \| ([^|]+) \| (.*) \|$" % knob, line)
        for line in _read("docs", "SERVER_DEPLOY.md").splitlines()) if m]
    assert len(rows) == 1, rows
    return rows[0][0].strip().strip("`"), rows[0][1]


def _knob_env_comment(knob):
    lines = re.findall(r"(?m)^# %s=\s*#\s*(.*)$" % knob,
                       _read(".env.example"))
    assert len(lines) == 1, lines
    return lines[0]


def _flat(text):
    return " ".join(text.replace("\n# ", " ").split())


def test_both_files_state_the_answer_memo_default_and_clamp(monkeypatch):
    monkeypatch.delenv(MEMO_KNOB, raising=False)
    default = claude_analyzer.answer_memo_seconds()
    assert default == claude_analyzer.ANSWER_MEMO_SECONDS_DEFAULT
    low, high = _clamp(claude_analyzer.answer_memo_seconds, monkeypatch,
                       MEMO_KNOB)
    assert (low, high) == (0, claude_analyzer.ANSWER_MEMO_SECONDS_MAX)

    cell, meaning = _knob_deploy_row(MEMO_KNOB)
    assert cell == str(default)
    assert "(%d–%d)" % (low, high) in meaning
    # 0 is a documented setting, not only the bottom of the clamp.
    assert "`0` switches it off" in meaning
    assert ("(%d, clamp %d..%d)" % (default, low, high)
            in _knob_env_comment(MEMO_KNOB))
    # The same systemd trap as the busy wait's: a comment after the value
    # makes it junk, and junk reads as the default, which is "on". The
    # journal's line for it is pinned in tests/test_answer_memo.py.
    advice = ("Write the number alone on its line: systemd keeps a comment "
              "after it as part of the value, the value is then not a "
              "number, and answers are still kept for %d s" % default)
    assert advice in meaning
    assert advice in _flat(_read(".env.example"))


def test_the_guides_state_the_answer_memo_numbers_the_code_uses():
    """How long an answer is kept and how many: in both guides and in
    .env.example, from the code's constants. The 10 minutes of the smoke
    test F paragraph and of the "on purpose" paragraph are the default,
    said in minutes."""
    seconds = claude_analyzer.ANSWER_MEMO_SECONDS_DEFAULT
    assert seconds % 60 == 0, seconds
    minutes = seconds // 60
    entries = claude_analyzer.ANSWER_MEMO_MAX_ENTRIES
    deploy = _flat(_read("docs", "SERVER_DEPLOY.md"))
    assert ("the default is %d s (%d minutes). At most %d answers are kept"
            % (seconds, minutes, entries)) in deploy
    assert "A repeat within %d minutes proves nothing new" % minutes in deploy
    assert ("A request you repeat on purpose within the %d minutes"
            % minutes) in deploy
    server = _flat(_read("docs", "SERVER.md"))
    assert ("keep each answer in memory for %d minutes" % minutes) in server
    assert ("(the default is %d s, at most %d answers)" % (seconds, entries)
            ) in server
    assert "at most %d answers" % entries in _flat(_read(".env.example"))


def test_the_memo_section_gives_the_iphone_scan_deadline_the_app_has():
    """The reason the memo exists is the app's deadline, as for the busy
    wait: the new section in the deploy guide quotes it too."""
    seconds = _iphone_scan_deadline()
    assert ("an iPhone background scan gives up on its request %d s after "
            "the scan began, and the app's own scan stops when you leave "
            "the app" % seconds) in _flat(_read("docs", "SERVER_DEPLOY.md"))


def test_the_deploy_guide_quotes_the_memo_line_the_code_writes(monkeypatch,
                                                               caplog):
    """The deploy guide's example of the journal's line for an answer
    from memory is what the analyzer writes for an answer 42 s old,
    word for word."""
    import logging
    monkeypatch.delenv(MEMO_KNOB, raising=False)
    now = [5000.0]
    monkeypatch.setattr(claude_analyzer, "_memo_clock", lambda: now[0])
    key = b"k" * 32
    claude_analyzer.clear_answer_memo()
    claude_analyzer._remember_answer(key, {"is_food": True},
                                     claude_analyzer._ANSWER_MEMO_EPOCH)
    now[0] += 42
    with caplog.at_level(logging.INFO, logger="claude_analyzer"):
        assert claude_analyzer._remembered_answer(key, "photo") == {
            "is_food": True}
    claude_analyzer.clear_answer_memo()
    lines = [r.getMessage() for r in caplog.records
             if r.name == "claude_analyzer"]
    assert len(lines) == 1, lines
    assert "`%s`" % lines[0] in _flat(_read("docs", "SERVER_DEPLOY.md"))
    assert lines[0].startswith("Answered from memory — app photo request")


# ─── What the memo serves, and what the endpoints write (review
# 2026-11-28) ──────────────────────────────────────────────────────────

def _ios_background_gap_seconds():
    """How long after one iPhone background scan begins the next may: the
    frequency AppDelegate.swift registers with workmanager_apple, whose
    task handler (0.9.1+2, handlePeriodicTask) submits the next request
    that far ahead as each run starts."""
    found = re.findall(
        r"(?m)^\s*frequency: NSNumber\(value: (\d+) \* 60\)\)$",
        _read("app", "ios", "Runner", "AppDelegate.swift"))
    assert len(found) == 1, (
        "app/ios/Runner/AppDelegate.swift should register the background "
        "scan with exactly one `frequency: NSNumber(value: N * 60))` and "
        "has %d. The guides say the memo does not reach from one "
        "background scan to the next because of that gap: read it from "
        "where it is now." % len(found))
    return int(found[0]) * 60


def _assert_an_app_start_asks_ios_with_no_wait():
    """Each start of the app asks iOS for the next background scan with no
    wait: di.dart's start calls syncBackgroundScan, whose iOS branch of
    enableBackgroundScan cancels the task and registers it again, and that
    registration passes no initialDelay, which workmanager_apple (0.9.1+2,
    registerPeriodicTask) submits as an earliest begin of now
    (initialDelaySeconds ?? 0). A delay there would change what the guides
    say about a background scan soon after the app was opened."""
    background = _read("app", "lib", "services", "photo", "background.dart")
    assert "Workmanager().registerPeriodicTask(" in background
    assert "initialDelay" not in background, (
        "app/lib/services/photo/background.dart now registers the "
        "background scan with an initialDelay. The guides say each start "
        "of the app asks iOS again with no wait, so a background scan soon "
        "after the app was opened can be answered from memory: say what "
        "is true now, in .env.example, docs/SERVER.md and "
        "docs/SERVER_DEPLOY.md.")


def test_the_guides_say_when_the_memo_reaches_the_next_background_scan():
    """The memo serves a photo sent again within its window: the open app,
    the app's retry, a copy behind its first. One iPhone background scan
    to the next is usually past it: as each background run starts, the
    next one is asked for no sooner than the app's gap after it began,
    past the default window.

    The guides first said "the phone sends the same photo again at its
    next scan" and "That answer is not lost" (review 2026-11-28), and
    then that the memo does not serve one background scan to the next at
    all. That was not true either (second review, 2026-11-28): each start
    of the app asks iOS again with no wait, so a background scan soon
    after the app was opened can come within minutes and be answered from
    memory. Now the guides say both, with the gap read from the app. The
    pin fails before they are wrong: when the default window is not
    shorter than the gap, or when a start of the app asks with a delay."""
    gap = _ios_background_gap_seconds()
    assert gap % 60 == 0, gap
    assert claude_analyzer.ANSWER_MEMO_SECONDS_DEFAULT < gap
    _assert_an_app_start_asks_ios_with_no_wait()
    sentence = ("the next one no sooner than %d minutes after that scan "
                "began" % (gap // 60))
    deploy = _flat(_read("docs", "SERVER_DEPLOY.md"))
    assert ("It usually does not serve one background scan to the next. "
            "After a background scan, the app asks iOS for " + sentence
            ) in deploy
    assert ("is past the default %d minutes, and it is analyzed again"
            % (claude_analyzer.ANSWER_MEMO_SECONDS_DEFAULT // 60)) in deploy
    assert ("Each start of the app asks iOS again with no wait: when you "
            "open the app and leave it before its scan sends the photo "
            "again, the next background scan can come within minutes, and "
            "then it gets the answer from memory.") in deploy
    assert "It does not serve one background scan to the next" not in deploy
    assert "sends the same photo again at its next scan" not in deploy
    server = _flat(_read("docs", "SERVER.md"))
    assert ("It usually does not serve the next background scan: after a "
            "background scan the app asks iOS for " + sentence) in server
    assert ("Each start of the app asks iOS again with no wait, though, so "
            "a background scan soon after the app was opened can be "
            "answered from memory.") in server
    assert "does not serve the next background scan: the app" not in server
    assert "That answer is not lost" not in server
    env = _flat(_read(".env.example"))
    assert sentence in env
    assert ("each start of the app asks iOS again with no wait, so a "
            "background scan soon after it can get the answer from memory"
            ) in env


def _app_string(key):
    """[key]'s English text in the app (app/lib/l10n/app_en.arb)."""
    import json
    return json.loads(_read("app", "lib", "l10n", "app_en.arb"))[key]


def test_the_deploy_guide_names_every_place_that_repeats_a_request():
    """A request repeated on purpose within the window gets the same
    answer back. The guide named two places that do that and missed the
    third, the one a user reaches for after a meal was taken for not food:
    Log › From recent photos picks the photo again, reads the same
    original bytes and sends the same request (review 2026-11-28). The
    names are the app's own."""
    deploy = _flat(_read("docs", "SERVER_DEPLOY.md"))
    start = deploy.index("A request you repeat on purpose within the")
    paragraph = deploy[start:deploy.index("Set the knob to `0`", start)]
    assert "Three places in the app do that" in paragraph
    for label in (_app_string("testProvider"),
                  _app_string("covAnalyzeAgain"),
                  "%s › %s" % (_app_string("fabLog"),
                               _app_string("addFromPhotos"))):
        assert "**%s**" % label in paragraph, label


def _api_view_docstring(name):
    """The docstring of the app endpoint [name] in telegram_bot.py."""
    import ast
    tree = ast.parse(_read("telegram_bot.py"))
    found = [ast.get_docstring(node) for node in ast.walk(tree)
             if isinstance(node, ast.FunctionDef) and node.name == name]
    assert len(found) == 1, found
    return found[0]


def test_the_guides_promise_no_meal_row_not_nothing_on_disk(monkeypatch):
    """An app analysis still writes to the server's disk, so the
    endpoints' contract is "no meal row, no ledger entry", and "nothing on
    disk" is said of the answer memo alone (review 2026-11-28). Pinned
    here, as the code has it: the GLM path writes the photo to a temp file
    for its run. (The CLI also makes an empty folder under
    ~/.claude/projects for each new working directory, a GLM run's among
    them, which holds no session file: claude 2.1.233, checked offline on
    2026-11-28.)

    Until #121 (2026-11-28) there was a second reason: the photo, leftover
    and text runs started the CLI without --no-session-persistence unless
    .env added it, and without the flag the CLI saves each session, the
    prompt and the photo, to disk. Every analysis run passes it since, so
    the pin of a stream argv without it went
    (tests/test_no_session_transcripts.py pins every analysis argv with
    it).

    When the temp file goes too, this pin changes with the guides."""
    seen = []

    def run(cmd, **kwargs):
        seen.append(cmd)
        path = re.search(r"image file at (\S+), then answer",
                         kwargs["input"]).group(1)
        with open(path, "rb") as f:
            seen.append(f.read())
        return type("Proc", (), {"returncode": 1, "stdout": "",
                                 "stderr": ""})()

    for knob in ("CLAUDE_ANALYZER_EXTRA_FLAGS", "CLAUDE_ANALYZER_MODEL"):
        monkeypatch.delenv(knob, raising=False)
    monkeypatch.setenv("GLM_PLAN_KEY", "test-plan-key")
    monkeypatch.setattr(claude_analyzer, "_npx_path",
                        lambda: "/usr/local/bin/npx")
    monkeypatch.setattr(claude_analyzer.subprocess, "run", run)
    photo = b"\xff\xd8\xff" + b"a photo"
    claude_analyzer._attempt_glm_vision("/usr/local/bin/claude", photo, {},
                                        0.0, "the prompt")
    glm, glm_file = seen
    assert "--mcp-config" in glm and glm_file == photo

    server = _flat(_read("docs", "SERVER.md"))
    assert ("analysis routes are *pure* — they return the analysis and "
            "write no meal row and no ledger entry;") in server
    deploy = _read("docs", "SERVER_DEPLOY.md")
    assert ("# F. one whole analysis through the API (ONE plan run; no meal "
            "row): expect http 200") in deploy
    for text in (server, _flat(deploy)):
        assert "nothing to disk" not in text
        assert "writes nothing to disk" not in text
    doc = _api_view_docstring("api_analyze_photo")
    assert "no meal row, no ledger entry, no Telegram card:" in doc
    assert "disk" not in doc
    # The memo itself keeps nothing on disk, and the guides say so of it.
    assert ("The memo holds only the answer and a hash of the request, "
            "never the photo, and only in memory: none of it goes to disk"
            ) in _flat(deploy)


# ─── CLAUDE_CLI_KEEP_WARM_SECONDS: the CLI's program file is kept in memory
#
# SERVER_DEPLOY.md gives the knob a table of its own ("The first photo
# after a quiet while"), and .env.example lists it after the answer memo.

WARM_KNOB = "CLAUDE_CLI_KEEP_WARM_SECONDS"


def _keep_warm_section():
    guide = _flat(_read("docs", "SERVER_DEPLOY.md"))
    start = guide.index("## The first photo after a quiet while")
    return guide[start:guide.index("## Restaurant lookup", start)]


def test_both_files_state_the_keep_warm_default_and_clamp(monkeypatch):
    monkeypatch.delenv(WARM_KNOB, raising=False)
    default = claude_analyzer.cli_keep_warm_seconds()
    assert default == claude_analyzer.CLI_KEEP_WARM_SECONDS_DEFAULT
    monkeypatch.setenv(WARM_KNOB, "1")
    low = claude_analyzer.cli_keep_warm_seconds()
    monkeypatch.setenv(WARM_KNOB, "10000000")
    high = claude_analyzer.cli_keep_warm_seconds()
    monkeypatch.setenv(WARM_KNOB, "0")
    assert claude_analyzer.cli_keep_warm_seconds() == 0

    cell, meaning = _knob_deploy_row(WARM_KNOB)
    assert cell == str(default)
    assert "(%d–%d)" % (low, high) in meaning
    assert "`0` switches it off" in meaning
    assert ("(%d, 0 = off, clamp %d..%d)" % (default, low, high)
            in _knob_env_comment(WARM_KNOB))
    # The systemd trap of the two knobs above it.
    advice = ("Write the number alone on its line: systemd keeps a comment "
              "after it as part of the value, the value is then not a "
              "number, and the file is still read every %d s" % default)
    assert advice in meaning
    assert advice in _flat(_read(".env.example"))


def test_the_deploy_guide_says_how_often_the_program_is_read():
    section = _keep_warm_section()
    assert ("reads the file from start to end every %d s"
            % claude_analyzer.CLI_KEEP_WARM_SECONDS_DEFAULT) in section
    seconds = claude_analyzer._CLI_WARM_REST_SECONDS_MAX
    assert seconds % 60 == 0, seconds
    assert ("rests %d times as long as the read took, up to %d minutes"
            % (claude_analyzer._CLI_WARM_REST_TIMES, seconds // 60)) in section


def test_the_deploy_guide_quotes_the_keep_warm_line_of_the_journal():
    source = " ".join(_read("claude_analyzer.py").split())
    section = _keep_warm_section()
    assert "The Claude CLI's program " in source
    assert "was read back " in source
    assert "`The Claude CLI's program (… MB) was read back from the disk in … s`" in section
    assert 'f"start={' in source and "`start=`" in section


def test_the_deploy_guide_names_what_empties_the_memory():
    """Without it the hourly line sends the owner looking for a program
    that does not exist: on an E2 machine the host takes the memory."""
    section = _keep_warm_section()
    assert "`virtio_balloon`" in section
    assert "`grep balloon_inflate /proc/vmstat`" in section


def test_the_day_one_check_names_every_knob_that_can_hold_junk():
    """The guide has the owner count "is not a whole number" in the
    journal: each knob that can write that line is named there."""
    knobs = re.findall(r'_warn_knob_junk\(\s*"([A-Z_]+)"',
                       _read("claude_analyzer.py"))
    assert sorted(knobs) == sorted([BUSY_KNOB, MEMO_KNOB, WARM_KNOB])
    guide = _flat(_read("docs", "SERVER_DEPLOY.md"))
    start = guide.index("`is not a whole number` (")
    named = guide[start:guide.index(")", start)]
    for knob in knobs:
        assert "`%s`" % knob in named, knob
