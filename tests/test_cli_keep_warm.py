"""The server keeps the Claude CLI's program file in memory.

A CLI run starts in under a second when the kernel still holds the program
file, and in 6 to 12 seconds when it must be read back from a small VM's
disk. A thread therefore reads the file from start to end twice a minute
(claude_analyzer.start_cli_keep_warm). These tests use a small file as
the "program": nothing is ever run. conftest.py switches the thread off
for every test; the program fixture takes that back.
"""
import logging
import threading
import time

import pytest

import claude_analyzer as ca
import telegram_bot

KNOB = "CLAUDE_CLI_KEEP_WARM_SECONDS"


@pytest.fixture
def program(tmp_path, monkeypatch):
    """A stand-in for the CLI: an executable file of 2.5 chunks."""
    path = tmp_path / "claude"
    path.write_bytes(b"x" * int(ca.CLI_WARM_CHUNK_BYTES * 2.5))
    path.chmod(0o755)
    monkeypatch.setenv("CLAUDE_ANALYZER_BIN", str(path))
    monkeypatch.setenv("CLAUDE_ANALYZER_ENABLED", "1")
    monkeypatch.delenv(KNOB, raising=False)
    return path


class _Stop:
    """Stands in for the thread's stop event: records the waits and says
    "stop" after [rounds] of them, so the loop runs in the test's thread."""

    def __init__(self, rounds):
        self.rounds = rounds
        self.waits = []

    def wait(self, seconds):
        self.waits.append(seconds)
        return len(self.waits) >= self.rounds


# ─── The knob ────────────────────────────────────────────────────────


@pytest.mark.parametrize("raw, expected", [
    (None, ca.CLI_KEEP_WARM_SECONDS_DEFAULT),
    ("", ca.CLI_KEEP_WARM_SECONDS_DEFAULT),
    ("  ", ca.CLI_KEEP_WARM_SECONDS_DEFAULT),
    ("junk", ca.CLI_KEEP_WARM_SECONDS_DEFAULT),
    ("0", 0),
    ("-5", 0),
    ("1", ca.CLI_KEEP_WARM_SECONDS_MIN),
    (" 300 ", 300),
    ("999999", ca.CLI_KEEP_WARM_SECONDS_MAX),
])
def test_the_knob(monkeypatch, raw, expected):
    if raw is None:
        monkeypatch.delenv(KNOB, raising=False)
    else:
        monkeypatch.setenv(KNOB, raw)
    assert ca.cli_keep_warm_seconds() == expected


def test_a_value_that_is_not_a_number_is_named_in_the_journal(
        monkeypatch, caplog):
    """As for the two app-request knobs: systemd keeps a comment after a
    value as part of the value, so `…=0   # off` would leave the thread on
    without a word."""
    monkeypatch.setattr(ca, "_KEEP_WARM_JUNK_SEEN", set())
    monkeypatch.setattr(ca, "_ANSWER_MEMO_JUNK_SEEN", set())
    monkeypatch.setattr(ca, "_BUSY_WAIT_JUNK_SEEN", set())
    with caplog.at_level(logging.INFO, logger="claude_analyzer"):
        monkeypatch.setenv(KNOB, "0   # off")
        for _ in range(3):
            assert ca.cli_keep_warm_seconds() == \
                ca.CLI_KEEP_WARM_SECONDS_DEFAULT
        assert [r.getMessage() for r in caplog.records] == [
            "CLAUDE_CLI_KEEP_WARM_SECONDS is not a whole number: "
            "'0   # off'. The CLI's program file is still read every "
            f"{ca.CLI_KEEP_WARM_SECONDS_DEFAULT} s, the default. Write the "
            "number alone on its line: systemd keeps a comment after it as "
            "part of the value."]
        assert caplog.records[0].levelno == logging.WARNING
        for raw in ("0", "30", "-5", "999999", "", "   "):
            monkeypatch.setenv(KNOB, raw)
            ca.cli_keep_warm_seconds()
        assert len(caplog.records) == 1
        # Each knob has a memory of its own: the same junk on another one
        # is told as well.
        monkeypatch.setenv("CLAUDE_API_ANSWER_MEMO_SECONDS", "0   # off")
        monkeypatch.setenv("CLAUDE_API_BUSY_WAIT_SECONDS", "0   # off")
        ca.answer_memo_seconds()
        ca.busy_wait_seconds()
        assert len(caplog.records) == 3


# ─── One read ────────────────────────────────────────────────────────


def test_one_read_goes_through_the_whole_file(program):
    assert ca.read_cli_program() == program.stat().st_size


def test_a_link_is_read_through_to_the_program(program, tmp_path, monkeypatch):
    """The installer puts a link on PATH and the program under versions/."""
    link = tmp_path / "bin-claude"
    link.symlink_to(program)
    monkeypatch.setenv("CLAUDE_ANALYZER_BIN", str(link))
    assert ca.read_cli_program() == program.stat().st_size


def test_no_cli_is_nothing_to_read(monkeypatch):
    monkeypatch.setenv("CLAUDE_ANALYZER_BIN", "/nowhere/claude")
    assert ca.read_cli_program() is None


# ─── The loop ────────────────────────────────────────────────────────


def _count_reads(monkeypatch, result=1000):
    reads = []

    def read():
        reads.append(1)
        if isinstance(result, Exception):
            raise result
        return result
    monkeypatch.setattr(ca, "read_cli_program", read)
    return reads


def test_it_reads_at_once_and_then_at_every_interval(program, monkeypatch):
    reads = _count_reads(monkeypatch)
    stop = _Stop(3)
    ca._cli_keep_warm_loop(30, stop)
    assert len(reads) == 3
    assert stop.waits == [30, 30, 30]


def test_a_run_in_progress_is_left_alone(program, monkeypatch):
    """The program is in use then, so its pages are fresh, and memory is
    at its tightest."""
    reads = _count_reads(monkeypatch)
    assert ca._CLI_LOCK.acquire(blocking=False)
    try:
        ca._cli_keep_warm_loop(30, _Stop(2))
        assert reads == []
    finally:
        ca._CLI_LOCK.release()
    ca._cli_keep_warm_loop(30, _Stop(1))
    assert len(reads) == 1


def test_a_read_never_holds_the_cli_lock(program, monkeypatch):
    """A photo that arrives during a read starts its run at once."""
    seen = []

    def read():
        free = ca._CLI_LOCK.acquire(blocking=False)
        if free:
            ca._CLI_LOCK.release()
        seen.append(free)
        return 1000
    monkeypatch.setattr(ca, "read_cli_program", read)
    ca._cli_keep_warm_loop(30, _Stop(1))
    assert seen == [True]


def test_an_error_neither_ends_the_loop_nor_fills_the_journal(
        program, monkeypatch, caplog):
    reads = _count_reads(monkeypatch, OSError(5, "I/O error"))
    with caplog.at_level(logging.INFO, logger="claude_analyzer"):
        ca._cli_keep_warm_loop(30, _Stop(4))
    assert len(reads) == 4
    told = [r for r in caplog.records if "keep" in r.message.lower()]
    assert len(told) == 1
    assert "OSError" in told[0].message
    # A path can hold the account's name: the line names the error only.
    assert str(program) not in caplog.text


def _clock(monkeypatch, read_seconds):
    """A clock on which read i lasts read_seconds[i] and a wait as long as
    the loop asked for."""
    now = {"t": 1000.0}
    seconds = iter(read_seconds)

    def read():
        now["t"] += next(seconds)
        return 249_000_000

    class Stop(_Stop):
        def wait(self, s):
            now["t"] += s
            return super().wait(s)
    monkeypatch.setattr(ca, "read_cli_program", read)
    monkeypatch.setattr(ca.time, "monotonic", lambda: now["t"])
    return Stop


def test_a_read_from_the_disk_is_told_at_most_once_an_hour(
        program, monkeypatch, caplog):
    """That line is the evidence of whether the thread does its work: the
    number in it says how often the file had to come from the disk."""
    reads = [6.5, 0.1, 6.5, 6.5] + [0.1] * 120 + [6.5]
    Stop = _clock(monkeypatch, reads)
    with caplog.at_level(logging.INFO, logger="claude_analyzer"):
        ca._cli_keep_warm_loop(30, Stop(len(reads)))
    lines = [r.message for r in caplog.records if "from the disk" in r.message]
    assert len(lines) == 2
    assert "249 MB" in lines[0] and "6.5 s" in lines[0]
    # The two that were not told are counted in the next line.
    assert "3 times" in lines[1]


def test_a_machine_with_no_room_for_the_file_is_left_in_peace(
        program, monkeypatch):
    """There every read comes from the disk, and 250 MB twice a minute
    would only keep it busy: the thread rests 40 times as long as the read
    took, at most ten minutes. After a read from memory the knob decides."""
    reads = [6.0, 6.0, 3.0, 20.0, 0.05, 0.05]
    stop = _clock(monkeypatch, reads)(len(reads))
    ca._cli_keep_warm_loop(30, stop)
    assert stop.waits == pytest.approx([240, 240, 120, 600, 30, 30])


def test_the_long_rest_belongs_to_the_slow_read_alone(program, monkeypatch):
    """The next look finds a run in progress and reads nothing: the one
    after it comes at the usual pause."""
    class BusyAtTheSecondLook(_clock(monkeypatch, [6.0, 0.05])):
        def wait(self, s):
            done = super().wait(s)
            if len(self.waits) == 1:
                assert ca._CLI_LOCK.acquire(blocking=False)
            elif len(self.waits) == 2:
                ca._CLI_LOCK.release()
            return done

    stop = BusyAtTheSecondLook(3)
    ca._cli_keep_warm_loop(30, stop)
    assert stop.waits == [240, 30, 30]


def test_the_pause_is_never_shorter_than_the_knob_says(program, monkeypatch):
    stop = _clock(monkeypatch, [6.0, 0.05, 20.0])(3)
    ca._cli_keep_warm_loop(1800, stop)
    assert stop.waits == [1800] * 3


@pytest.mark.parametrize("trouble", [0, 1200])
def test_the_program_is_soon_back_when_the_host_empties_the_memory(
        program, monkeypatch, caplog, trouble):
    """The host of the production VM takes the memory of the file every ten
    minutes. A day of that, on a clock of the test's own and with the times
    measured there: 0.05 s to read the file from memory, 5.7 s from the
    disk. A photo finds the file gone in less than a twentieth of the time,
    and each such moment costs one read from the disk, no more. Also after
    [trouble] seconds in which nothing stayed in memory at all: a rest that
    outlasts the ten minutes would find the file gone at every read."""
    day, period = 86_400, 600
    now, last_read_began = 0.0, -1.0
    gone, from_disk = 0.0, 0

    def read():
        nonlocal now, last_read_began, gone, from_disk
        taken_at = now // period * period
        cold = taken_at > last_read_began or now < trouble
        last_read_began = now
        now += 5.7 if cold else 0.05
        if cold and now > trouble:
            from_disk += 1
            gone += now - max(taken_at, trouble)
        return 249_000_000

    class Stop:
        def wait(self, seconds):
            nonlocal now
            now += seconds
            return now >= day

    monkeypatch.setattr(ca, "read_cli_program", read)
    monkeypatch.setattr(ca.time, "monotonic", lambda: now)
    with caplog.at_level(logging.INFO, logger="claude_analyzer"):
        ca._cli_keep_warm_loop(ca.CLI_KEEP_WARM_SECONDS_DEFAULT, Stop())
    assert gone / day < 0.05
    assert from_disk == (day - trouble) / period
    assert 12 <= len(caplog.records) <= 24, "about one line an hour"


def test_reads_from_memory_are_not_told(program, monkeypatch, caplog):
    Stop = _clock(monkeypatch, [0.1] * 5)
    with caplog.at_level(logging.INFO, logger="claude_analyzer"):
        ca._cli_keep_warm_loop(30, Stop(5))
    assert caplog.text == ""


# ─── The thread ──────────────────────────────────────────────────────


def test_the_thread_reads_and_stops(program, monkeypatch):
    reads = _count_reads(monkeypatch)
    stop = ca.start_cli_keep_warm()
    assert stop is not None
    try:
        deadline = time.monotonic() + 5
        while not reads and time.monotonic() < deadline:
            time.sleep(0.01)
        assert reads
        thread = [t for t in threading.enumerate()
                  if t.name == "cli-keep-warm"]
        assert len(thread) == 1
        assert thread[0].daemon, "a stopping server must not wait for it"
    finally:
        stop.set()
    thread[0].join(5)
    assert not thread[0].is_alive()


@pytest.mark.parametrize("setup", ["knob off", "analyzer off", "no CLI"])
def test_no_thread_when_there_is_nothing_to_keep(program, monkeypatch, setup):
    if setup == "knob off":
        monkeypatch.setenv(KNOB, "0")
    elif setup == "analyzer off":
        monkeypatch.setenv("CLAUDE_ANALYZER_ENABLED", "")
    else:
        monkeypatch.setenv("CLAUDE_ANALYZER_BIN", "/nowhere/claude")
    assert ca.start_cli_keep_warm() is None
    assert not [t for t in threading.enumerate() if t.name == "cli-keep-warm"]


def test_a_server_without_the_cli_is_told_nothing_about_the_knob(
        program, monkeypatch, caplog):
    """The line about a bad value says that the file is still read, which
    would be wrong there."""
    monkeypatch.setattr(ca, "_KEEP_WARM_JUNK_SEEN", set())
    monkeypatch.setenv(KNOB, "off")
    with caplog.at_level(logging.INFO, logger="claude_analyzer"):
        monkeypatch.setenv("CLAUDE_ANALYZER_BIN", "/nowhere/claude")
        assert ca.start_cli_keep_warm() is None
        monkeypatch.setenv("CLAUDE_ANALYZER_ENABLED", "")
        assert ca.start_cli_keep_warm() is None
    assert caplog.text == ""


def test_the_suite_starts_no_such_thread_by_itself(tmp_path, monkeypatch):
    """config.py loads the .env of the checkout, so a test that runs the
    server's main() on a developer's machine would start the real thread:
    the developer's own CLI, about 250 MB, read again and again until the
    session ends. conftest.py switches it off."""
    cli = tmp_path / "claude"
    cli.write_bytes(b"x")
    cli.chmod(0o755)
    monkeypatch.setenv("CLAUDE_ANALYZER_BIN", str(cli))
    monkeypatch.setenv("CLAUDE_ANALYZER_ENABLED", "1")
    stop = ca.start_cli_keep_warm()
    if stop is not None:
        stop.set()
    assert stop is None


def test_a_server_that_cannot_start_the_thread_still_starts(
        program, monkeypatch, caplog):
    def no_room(self):
        raise RuntimeError("can't start new thread")
    monkeypatch.setattr(ca.threading.Thread, "start", no_room)
    with caplog.at_level(logging.WARNING, logger="claude_analyzer"):
        assert ca.start_cli_keep_warm() is None
    assert "cli-keep-warm" in caplog.text


@pytest.mark.parametrize("polling", ["1", "0"])
def test_the_server_starts_it_once_its_api_is_up(monkeypatch, polling):
    """Both kinds of server run the CLI: with the chat bot and without."""
    order = []

    class Bot:
        def __init__(self, token):
            pass

        def get_updates(self, timeout=30):
            raise KeyboardInterrupt

    def idle():
        raise KeyboardInterrupt

    class Thread:
        def __init__(self, target=None, **kwargs):
            self.target = target

        def start(self):
            self.target()

    for name, value in {
            "TelegramBot": Bot, "BOT_TOKEN": "tok", "ALLOWED_CHAT_ID": 1,
            "GEMINI_API_KEY": "", "ANDROID_API_KEY": "android",
            "_start_watchdog_heartbeat": lambda: None,
            "_sd_notify": lambda state: None,
            "_record_boot_and_maybe_alert": lambda bot: None,
            "_clear_gemini_quota_pause_at_start": lambda: None,
            "_sweep_stranded_pending_uploads": lambda bot: None,
            "_failed_upload_items": lambda: [],
            "_build_api_app": lambda bot, client: None,
            "_serve_api": lambda app, host, port: order.append("api"),
            "_api_only_idle_loop": idle,
            "_record_clean_shutdown": lambda: None}.items():
        monkeypatch.setattr(telegram_bot, name, value)
    monkeypatch.setattr(telegram_bot.threading, "Thread", Thread)
    monkeypatch.setattr(ca, "start_cli_keep_warm",
                        lambda: order.append("keep warm"))
    monkeypatch.setenv("TELEGRAM_POLLING", polling)
    telegram_bot.main()
    assert order == ["api", "keep warm"]
