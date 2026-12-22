"""Tests for scripts/journal_latency_report.py — deterministic, no network.

The fixture is a synthetic journalctl short-precise dump that exercises every
pairing rule: boot timing, a single-flight Claude chain, an overlapping
(concurrent) pair whose FIFO pairing must be flagged, a PID change that
abandons open chains, and NL-text handling.
"""

import importlib.util
import re
from pathlib import Path

import pytest

_SPEC = importlib.util.spec_from_file_location(
    "journal_latency_report",
    Path(__file__).resolve().parent.parent / "scripts" / "journal_latency_report.py",
)
jlr = importlib.util.module_from_spec(_SPEC)
_SPEC.loader.exec_module(jlr)

FIXTURE = """\
Jul 15 20:58:08.716864 host systemd[1]: Started Calorie Tracker Telegram Bot.
Jul 15 20:58:12.025249 host python3[100]: 20:58:12 [INFO] 🤖 CalorieTracker Bot (Corrections Mode)
Jul 15 20:58:12.064528 host python3[100]: 20:58:12 [INFO] Bot is running! Listening for corrections and commands.
Jul 15 21:29:08.018696 host python3[100]: 21:29:08 [INFO] 🔍 Analyzing food from Android API upload in background...
Jul 15 21:29:30.185103 host python3[100]: 21:29:30 [INFO] ✅ Photo analyzed by Claude (subscription).
Jul 15 21:29:30.597522 host python3[100]: 21:29:30 [INFO]   ✅ API Food: test meal (~620 kcal)
Jul 15 22:00:00.000000 host python3[100]: 22:00:00 [INFO] 🔍 Analyzing food from iPhone API upload in background...
Jul 15 22:00:01.000000 host python3[100]: 22:00:01 [INFO] 🔍 Analyzing food from iPhone API upload in background...
Jul 15 22:00:05.000000 host python3[100]: 22:00:05 [INFO]   ⏭️ API Upload: Not food
Jul 15 22:00:09.000000 host python3[100]: 22:00:09 [INFO]   ✅ API Food: second meal (~100 kcal)
Jul 15 22:30:00.000000 host python3[100]: 22:30:00 [INFO] [U] Text: I weighed 71.8 kg
Jul 15 22:30:02.500000 host python3[100]: 22:30:02 [INFO]   ⚖️ NL weight logged: 71.8 kg
Jul 15 22:31:00.000000 host python3[100]: 22:31:00 [INFO] [U] Text: what should I run today?
Jul 15 22:31:00.250000 host python3[100]: 22:31:00 [INFO]   🏃 Deterministic run query answered (no Gemini spend)
Jul 15 23:00:00.000000 host python3[100]: 23:00:00 [INFO] 🔍 Analyzing food from Android API upload in background...
Jul 15 23:57:23.633858 host systemd[1]: Started Calorie Tracker Telegram Bot.
Jul 15 23:57:27.317455 host python3[200]: 23:57:27 [INFO] 🤖 CalorieTracker Bot (Corrections Mode)
Jul 15 23:57:27.347025 host python3[200]: 23:57:27 [INFO] Bot is running! Listening for corrections and commands.
Jul 15 23:58:00.000000 host python3[200]: 23:58:00 [INFO]   ✅ API Food: ghost meal from dead pid (~1 kcal)
"""


def _run(tmp_path):
    p = tmp_path / "journal.log"
    p.write_text(FIXTURE, encoding="utf-8")
    return jlr.analyze(str(p), 2026)


def test_boot_durations(tmp_path):
    boots, _, _ = _run(tmp_path)
    durations = [(r - s).total_seconds() for s, r, _ in boots if s]
    assert len(durations) == 2
    assert abs(durations[0] - 3.347664) < 1e-4
    assert abs(durations[1] - 3.713167) < 1e-4


def test_single_flight_claude_chain(tmp_path):
    _, chains, _ = _run(tmp_path)
    clean = [c for c in chains if not c.concurrent]
    assert len(clean) == 1
    c = clean[0]
    assert c.kind == "upload"
    assert c.analyzed[1] == "claude"
    assert abs((c.analyzed[0] - c.start).total_seconds() - 22.166407) < 1e-4
    assert abs((c.end[0] - c.start).total_seconds() - 22.578826) < 1e-4
    assert c.end[1] == "food"


def test_overlapping_chains_are_flagged_concurrent(tmp_path):
    _, chains, _ = _run(tmp_path)
    conc = [c for c in chains if c.concurrent]
    assert len(conc) == 2
    # FIFO pairing: first start -> first terminal (5s), second -> second (8s)
    assert abs((conc[0].end[0] - conc[0].start).total_seconds() - 5.0) < 1e-6
    assert abs((conc[1].end[0] - conc[1].start).total_seconds() - 8.0) < 1e-6


def test_pid_change_abandons_open_chains(tmp_path):
    _, chains, _ = _run(tmp_path)
    # The 23:00:00 chain on pid 100 never completes; the terminal line on
    # pid 200 must NOT be paired with it (3 completed chains total, and the
    # pid-200 orphan terminal is dropped because pid 200 has no open chain).
    assert len(chains) == 3
    assert all(c.end is not None for c in chains)


def test_text_nl_and_deterministic_split(tmp_path):
    _, _, texts = _run(tmp_path)
    assert len(texts) == 2
    nl = [t for t in texts if "Deterministic" not in t[2]]
    det = [t for t in texts if "Deterministic" in t[2]]
    assert len(nl) == 1 and len(det) == 1
    assert abs((nl[0][1] - nl[0][0]).total_seconds() - 2.5) < 1e-6
    assert abs((det[0][1] - det[0][0]).total_seconds() - 0.25) < 1e-6


def test_percentile_nearest_rank():
    vals = sorted([1.0, 2.0, 3.0, 4.0, 5.0])
    assert jlr.pctl(vals, 50) == 3.0
    assert jlr.pctl(vals, 95) == 5.0
    assert jlr.pctl([7.5], 95) == 7.5
    assert jlr.pctl([], 50) is None


# ─── The server's own line for each CLI run ──────────────────────────────
#
# The app's photos write no "Analyzing food from" line, so the pairing above
# never sees them. Their one line carries its own numbers.

CLI_FIXTURE = """\
Dec 20 08:00:20.000000 host python3[300]: 08:00:20 [INFO] ✅ Photo analyzed by Claude (subscription) in 17.5s (cli=8000ms api=7900ms turns=1).
Dec 20 08:00:23.000000 host python3[300]: 08:00:23 [INFO] ✅ Photo analyzed by Claude (subscription) in 2.0s (cli=1300ms api=1200ms turns=1).
Dec 20 09:30:00.000000 host python3[300]: 09:30:00 [INFO] Claude CLI busy — app photo request waited 5.9 s for it.
Dec 20 09:30:09.000000 host python3[300]: 09:30:09 [INFO] ✅ Photo analyzed by Claude (subscription) in 9.0s (start=600ms cli=8400ms api=8300ms turns=1 ttft=6000ms out=812 think=500 cached=14000 wrote=90 model=claude-opus-5-6 effort=high image=303KB).
Dec 20 09:30:30.000000 host python3[300]: 09:30:30 [INFO] Answered from memory — app photo request: the answer is 21 s old.
Dec 20 09:31:00.000000 host python3[300]: 09:31:00 [INFO] Claude CLI busy — falling back to Gemini for this photo.
Dec 20 09:31:01.000000 host python3[300]: 09:31:01 [INFO] Claude CLI busy — app photo request refused after waiting 20 s (503, retry: true; the app retries).
Dec 20 09:40:00.000000 host python3[300]: 09:40:00 [INFO] Claude text intent ok in 8.7s (turns=1)
Dec 20 09:41:00.000000 host python3[300]: 09:41:00 [INFO] Claude text intent ok in 6.0s (start=700ms cli=5300ms api=5200ms turns=1 ttft=2000ms out=90 think=- cached=- wrote=- model=claude-opus-5-6 effort=-).
Dec 20 10:00:00.000000 host python3[300]: 10:00:00 [INFO] ✅ Photo analyzed by GLM (coding plan) in 30.0s (start=- cli=Nonems api=Nonems turns=None ttft=- out=- think=- cached=- wrote=- model=- effort=- image=250KB).
"""


def _cli(tmp_path):
    p = tmp_path / "journal.log"
    p.write_text(CLI_FIXTURE, encoding="utf-8")
    return jlr.cli_lines(str(p), 2026)


def test_each_cli_run_is_read_from_its_own_line(tmp_path):
    runs, _ = _cli(tmp_path)
    assert [r["kind"] for r in runs] == [
        "photo", "photo", "photo", "text", "text", "photo"]
    full = runs[2]
    assert full["wall"] == 9.0
    assert full["start"] == 0.6 and full["cli"] == 8.4
    assert full["api"] == 8.3 and full["ttft"] == 6.0
    assert full["out"] == 812 and full["think"] == 500
    assert full["cached"] == 14000 and full["wrote"] == 90
    assert full["model"] == "claude-opus-5-6" and full["effort"] == "high"
    assert full["image"] == 303


def test_a_line_without_start_gets_it_from_the_wall_time(tmp_path):
    """The lines of server code before start= was written."""
    runs, _ = _cli(tmp_path)
    assert abs(runs[0]["start"] - 9.5) < 1e-9
    assert abs(runs[1]["start"] - 0.7) < 1e-9
    assert runs[0]["model"] is None and runs[0]["out"] is None


def test_numbers_the_cli_did_not_send_stay_unknown(tmp_path):
    runs, _ = _cli(tmp_path)
    glm = runs[-1]
    assert glm["wall"] == 30.0
    for key in ("start", "cli", "api", "ttft", "out", "model", "effort"):
        assert glm[key] is None, key


def test_the_quiet_time_before_a_run_is_counted_from_the_run_before(tmp_path):
    """From the end of the run before to the start of this one."""
    runs, _ = _cli(tmp_path)
    assert runs[0]["quiet"] is None, "nothing is known before the first line"
    assert runs[1]["quiet"] == 1.0
    assert runs[2]["quiet"] == 89 * 60 + 37


def test_what_happened_to_requests_that_met_a_busy_cli(tmp_path):
    _, met = _cli(tmp_path)
    assert met == {"waited": [5.9], "refused": 1, "to Gemini": 1,
                   "from memory": 1}


def test_the_report_prints_the_cli_runs(tmp_path, capsys, monkeypatch):
    p = tmp_path / "journal.log"
    p.write_text(CLI_FIXTURE, encoding="utf-8")
    monkeypatch.setattr("sys.argv", ["report", str(p)])
    jlr.main()
    out = capsys.readouterr().out
    assert "photo  model=claude-opus-5-6 effort=high" in out
    assert "photo  model=? effort=?" in out
    assert "start of the CLI" in out
    assert "more than an hour" in out
    assert "waited 1" in out and "refused 1" in out
    assert "to Gemini 1" in out and "from memory 1" in out


def _photo(when, start, wall=10.0):
    """A photo's line, written at [when], whose CLI took [start] seconds to
    start."""
    return (f"{when}.000000 host python3[300]: {when[-8:]} [INFO] ✅ Photo "
            f"analyzed by Claude (subscription) in {wall}s "
            f"(cli={round((wall - start) * 1000)}ms api=1ms turns=1).\n")


def _start_table(tmp_path, monkeypatch, capsys, lines):
    """{row: (how many runs, the lowest, the highest)} of the printed table
    "start of the CLI, by the quiet time"."""
    p = tmp_path / "journal.log"
    p.write_text("".join(lines), encoding="utf-8")
    monkeypatch.setattr("sys.argv", ["report", str(p)])
    jlr.main()
    table = capsys.readouterr().out.split("start of the CLI, by the quiet")[1]
    rows = {}
    for line in table.split("\n==")[0].splitlines()[1:]:
        m = re.match(r"  (\S.*?)\s+n=(\d+)(?:\s+min=\s*([\d.]+).*"
                     r"max=\s*([\d.]+))?$", line)
        if m:
            rows[m.group(1)] = (int(m.group(2)),) + tuple(
                float(v) for v in m.groups()[2:] if v)
    return rows


def test_each_run_is_in_the_row_of_its_quiet_time(tmp_path, monkeypatch,
                                                  capsys):
    """A run on a bound belongs to the longer time; the first run of a dump
    belongs to no row, since nothing is known before it."""
    assert _start_table(tmp_path, monkeypatch, capsys, [
        _photo("Dec 20 08:00:00", 9.9),
        _photo("Dec 20 08:01:00", 0.5),     # 50 s of quiet, and 10 s of run
        _photo("Dec 20 08:01:30", 0.6),
        _photo("Dec 20 08:02:40", 1.1),     # a minute exactly
        _photo("Dec 20 08:12:50", 7.1),     # ten minutes exactly
        _photo("Dec 20 08:45:00", 7.7),
        _photo("Dec 20 09:45:10", 9.1),     # an hour exactly
        _photo("Dec 20 19:00:00", 9.3),
        _photo("Dec 21 07:00:00", 9.5),
    ]) == {"less than a minute": (2, 0.5, 0.6),
           "1 to 10 minutes": (1, 1.1, 1.1),
           "10 minutes to an hour": (2, 7.1, 7.7),
           "more than an hour": (3, 9.1, 9.5)}


def test_the_first_run_of_a_new_year_comes_after_a_long_quiet(
        tmp_path, monkeypatch, capsys):
    """The journal's lines name no year. Read with the year of December 31,
    a photo on January 1 would be earlier than the one before it, and its
    slow start would count as one after less than a minute."""
    assert _start_table(tmp_path, monkeypatch, capsys, [
        _photo("Dec 31 23:00:00", 1.0),
        _photo("Jan 01 12:00:00", 9.0),
        _photo("Jan 01 12:00:30", 0.7),
    ]) == {"less than a minute": (1, 0.7, 0.7),
           "1 to 10 minutes": (0,), "10 minutes to an hour": (0,),
           "more than an hour": (1, 9.0, 9.0)}


def test_nothing_is_known_before_the_first_run_of_a_joined_dump(
        tmp_path, monkeypatch, capsys):
    """Two dumps in one file, the older one second: its first run is in no
    row, the runs after it are as usual."""
    lines = [_photo("Dec 20 23:00:00", 1.0),
             _photo("Dec 10 12:00:00", 9.0), _photo("Dec 10 12:00:30", 0.7)]
    assert _start_table(tmp_path, monkeypatch, capsys, lines) == {
        "less than a minute": (1, 0.7, 0.7),
        "1 to 10 minutes": (0,), "10 minutes to an hour": (0,),
        "more than an hour": (0,)}
    runs, _ = jlr.cli_lines(str(tmp_path / "journal.log"), 2026)
    assert [r["quiet"] for r in runs] == [None, None, 20.0]


@pytest.mark.parametrize("year, days", [(2027, 1), (2026, 366), (2028, 1096)])
def test_a_leap_day_is_read_with_any_year(tmp_path, year, days):
    """The dump begins in December 2027. With another year the time to the
    leap day comes out too long, and the report is still printed."""
    p = tmp_path / "journal.log"
    p.write_text("".join([
        _photo("Dec 31 12:00:00", 1.0), _photo("Feb 28 12:00:00", 1.0),
        _photo("Feb 29 12:00:00", 1.0), _photo("Mar 01 12:00:00", 1.0)]),
        encoding="utf-8")
    runs, _ = jlr.cli_lines(str(p), year)
    assert [r["quiet"] for r in runs[2:]] == [
        days * 86_400 - 10.0, 86_400 - 10.0]


def test_a_photo_chain_across_new_year_has_its_real_length(tmp_path):
    p = tmp_path / "journal.log"
    p.write_text(
        "Dec 31 23:59:58.000000 host python3[300]: Analyzing food from a.jpg\n"
        "Jan 01 00:00:06.000000 host python3[300]: ✅ API Food: noodles\n",
        encoding="utf-8")
    _, (chain,), _ = jlr.analyze(str(p), 2026)
    assert (chain.end[0] - chain.start).total_seconds() == 8.0
