"""Every CLI run works in a private folder (2026-11-28).

A review found that the Read-file path started `claude -p`, which has the
Read tool there, in the system's temporary directory: /tmp on Linux,
which every local user can write. `-p` skips the workspace trust dialog,
and the CLI reads files from where it starts: from its working directory
.claude/settings.json and .claude/settings.local.json (hooks, env), and
from that folder and every folder above it CLAUDE.md, CLAUDE.local.md,
.claude/CLAUDE.md, .claude/rules, .claude/skills, .claude/commands,
.claude/agents and .mcp.json. The comment above
claude_analyzer.CLI_RUNS_DIR says what was checked against the installed
claude 2.1.233. The stream and text runs and Connect Claude's setup-token
started in the service's own working directory instead.

Now every run works in a private folder (mode 0700) under
claude_analyzer.CLI_RUNS_DIR, which goes when the run ends. A photo,
leftover or text run (the runs that hold _CLI_LOCK) works in one fixed
folder there, CLI_RUNS_DIR/run, made anew and empty for each run: the
CLI's cached instructions name the working folder, so a new name for each
run would never let one run read what the run before it cached. The
restaurant lookup and Connect Claude's setup-token get a new folder of
their own (mkdtemp) for each run.

These tests never start the real CLI. A stand-in takes its place: it
writes down where it runs, the prompt a photo, leftover or text run gave
it on stdin, that folder's mode, owner and contents, and which of the
files above it can see from there, then leaves files of its
own in its folder (as the CLI, an MCP server or npx may) and answers like
the CLI, fails or hangs. A folder "shared" with those files planted in it
stands in for /tmp: in each test it is the system's temporary directory
(tempfile.tempdir) and the server's own working directory (chdir), the
places the runs used to start in.
"""
import json
import os
import re
import stat
import subprocess
import sys
import time
from pathlib import Path

import pytest

import claude_analyzer
import claude_auth
import lookup_contract
from lookup_fakes import STREAMS

GOOD = {"is_food": True, "meal_description": "Latte", "total_calories": 150,
        "total_protein_g": 8, "total_carbs_g": 12, "total_fat_g": 8,
        "food_items": []}
JPEG = b"\xff\xd8\xff" + b"a photo"
SIGN_IN_URL = "https://claude.ai/oauth/authorize?code=true&state=stand-in"
LOOKUP_PROMPT = "Look up a dish at a chain.\n<data>{}</data>"

# What a local user could plant in /tmp for the next run.
PLANTED = (
    "CLAUDE.md", "CLAUDE.local.md", ".claude/CLAUDE.md",
    ".claude/rules/planted.md", ".claude/skills/planted/SKILL.md",
    ".claude/commands/planted.md", ".claude/agents/planted.md",
    ".claude/settings.json", ".claude/settings.local.json", ".mcp.json",
    "package.json", "node_modules/@z_ai/mcp-server/package.json",
)
# Where the real CLI (and npx, for the GLM path's vision server) looks:
# in its working directory only, and there and in every folder above it.
HERE_ONLY = (".claude/settings.json", ".claude/settings.local.json")
WALK_UP = ("CLAUDE.md", "CLAUDE.local.md", ".claude/CLAUDE.md",
           ".claude/rules", ".claude/skills", ".claude/commands",
           ".claude/agents", ".mcp.json", "package.json", "node_modules")

STANDIN_BODY = r'''
import json
import os
import stat
import sys
import time


def would_load(cwd):
    found = [os.path.join(cwd, name) for name in HERE_ONLY
             if os.path.lexists(os.path.join(cwd, name))]
    folder = cwd
    while True:
        found += [os.path.join(folder, name) for name in WALK_UP
                  if os.path.lexists(os.path.join(folder, name))]
        parent = os.path.dirname(folder)
        if parent == folder:
            return found
        folder = parent


def write_record(argv, stdin):
    cwd = os.getcwd()
    st = os.stat(cwd)
    files = {}
    for name in os.listdir(cwd):
        info = os.lstat(os.path.join(cwd, name))
        files[name] = {"mode": stat.S_IMODE(info.st_mode),
                       "size": info.st_size}
    text = json.dumps({
        "argv": argv, "stdin": stdin, "cwd": cwd,
        "mode": stat.S_IMODE(st.st_mode),
        "uid": st.st_uid, "files": files, "would_load": would_load(cwd),
        "at": time.time()})
    tmp = os.path.join(RECORDS, ".run-%d.tmp" % os.getpid())
    with open(tmp, "w") as f:
        f.write(text)
    os.replace(tmp, os.path.join(RECORDS, "run-%d.json" % os.getpid()))


def leave_files():
    """What a CLI, an MCP server or npx may leave in its folder."""
    with open("left-by-the-run.txt", "w") as f:
        f.write("x")
    os.makedirs(os.path.join("cache", "deep"), exist_ok=True)
    with open(os.path.join("cache", "deep", "left.bin"), "w") as f:
        f.write("y")


def takes_stdin_first(argv):
    """A photo, leftover or text run: its prompt (or the photo) comes on
    stdin, written whole and then closed, so it is read before the record
    is written, and goes into it. A lookup's runner writes its prompt only
    after it has seen the child start, and setup-token reads its code
    later: theirs is not read here."""
    if "-p" not in argv or "--json-schema" in argv:
        return False
    after_p = argv[argv.index("-p") + 1:argv.index("-p") + 2]
    return after_p != [] and after_p[0].startswith("--")


def main(argv):
    first = takes_stdin_first(argv)
    write_record(argv, sys.stdin.read() if first else None)
    leave_files()
    if "setup-token" in argv:
        if BEHAVIOR == "fails":
            sys.stdout.write("something went wrong before any url\r\n")
            sys.exit(1)
        sys.stdout.write("Visit: " + SIGN_IN_URL + "\r\n")
        sys.stdout.flush()
        sys.stdin.readline()  # the code; never a good one here
        sys.stdout.write("Invalid code.\r\n")
        sys.stdout.flush()
        sys.exit(1)
    after_p = argv[argv.index("-p") + 1] if argv.index("-p") + 1 < len(argv) else ""
    if after_p.startswith("--") and not first:
        sys.stdin.read()  # the lookup's prompt comes on stdin
    if BEHAVIOR == "hangs":
        time.sleep(60)
    if BEHAVIOR == "fails":
        sys.stderr.write("stand-in: failing as asked\n")
        sys.exit(1)
    if "--json-schema" in argv:
        with open(LOOKUP_STREAM) as f:
            sys.stdout.write(f.read())
        return
    turns = 2 if "--mcp-config" in argv else 1
    sys.stdout.write(json.dumps({
        "type": "result", "subtype": "success", "is_error": False,
        "num_turns": turns, "result": ANSWER}) + "\n")


main(sys.argv[1:])
'''


@pytest.fixture
def shared(tmp_path, monkeypatch):
    """The stand-in for /tmp, every file planted: the system's temporary
    directory and the server's working directory for this test."""
    folder = tmp_path / "shared"
    for rel in PLANTED:
        path = folder / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text("planted by another local user\n")
    monkeypatch.setattr(claude_analyzer.tempfile, "tempdir", str(folder))
    monkeypatch.chdir(folder)
    return folder


@pytest.fixture
def standin(tmp_path, monkeypatch):
    """make(behavior) writes the stand-in CLI and points the analyzer at
    it; behavior is "answers", "fails" or "hangs"."""
    records = tmp_path / "records"
    records.mkdir()

    def make(behavior="answers"):
        constants = {
            "RECORDS": str(records), "BEHAVIOR": behavior,
            "ANSWER": json.dumps(GOOD), "SIGN_IN_URL": SIGN_IN_URL,
            "LOOKUP_STREAM": str(STREAMS / "found_chipotle.jsonl"),
            "HERE_ONLY": HERE_ONLY, "WALK_UP": WALK_UP,
        }
        script = tmp_path / "claude"
        script.write_text(
            f"#!{sys.executable}\n"
            + "".join(f"{k} = {v!r}\n" for k, v in constants.items())
            + STANDIN_BODY)
        script.chmod(0o755)
        monkeypatch.setenv("CLAUDE_ANALYZER_ENABLED", "1")
        monkeypatch.setenv("CLAUDE_ANALYZER_BIN", str(script))
        # config.py loads the developer's .env into this process: no real
        # token in a test, and no knob from it either.
        monkeypatch.setenv("CLAUDE_CODE_OAUTH_TOKEN", "fake-oauth-for-tests")
        for knob in ("CLAUDE_ANALYZER_DISPATCH", "CLAUDE_ANALYZER_EXTRA_FLAGS",
                     "CLAUDE_ANALYZER_MODEL", "CLAUDE_ANALYZER_TIMEOUT_SECONDS",
                     "CLAUDE_LOOKUP_MODEL", "CLAUDE_LOOKUP_KEY_SOURCE",
                     "CLAUDE_LOOKUP_TIMEOUT_SECONDS",
                     "CLAUDE_LOOKUP_INIT_SECONDS"):
            monkeypatch.delenv(knob, raising=False)
        return str(script)

    return make


def _records(tmp_path):
    runs = [json.loads(p.read_text())
            for p in (tmp_path / "records").glob("run-*.json")]
    return sorted(runs, key=lambda r: r["at"])


def _wait_for_records(tmp_path, count, seconds=60.0):
    """Until the stand-in has written its record. It writes it whole, as
    its first act; the limit only stops a child that never started."""
    end = time.monotonic() + seconds
    while len(_records(tmp_path)) < count:
        assert time.monotonic() < end, "the stand-in never started"
        time.sleep(0.02)


def _inside(path, folder):
    path, folder = os.path.realpath(path), os.path.realpath(folder)
    return path == folder or path.startswith(folder + os.sep)


def _photo_prefix(argv):
    """The copy of the photo a run needs in its folder, by its argv: the
    GLM run's (its vision server reads it) and the Read-file run's."""
    if "--mcp-config" in argv:
        return "ct_glm_"
    if "--tools" in argv and argv[argv.index("--tools") + 1] == "Read":
        return "ct_claude_"
    return None


def _run_dir():
    """The one folder that every photo, leftover and text run works in."""
    return Path(claude_analyzer.CLI_RUNS_DIR) / "run"


def _the_run_dir():
    """_run_dir as a run sees it (os.getcwd(): no link in its path)."""
    return os.path.join(os.path.realpath(claude_analyzer.CLI_RUNS_DIR), "run")


def _a_folder_of_its_own(record):
    """A lookup and a sign-in each get a new folder of their own."""
    argv = record["argv"]
    return "setup-token" in argv or "--json-schema" in argv


def _check_run(record, shared, fallback=False):
    """Where one run worked: in CLI_RUNS_DIR, mode 0700, this user's,
    holding nothing but the copy of the photo its run needs when the run
    began, and with no planted file in it or above it. That folder is
    CLI_RUNS_DIR/run for a photo, leftover or text run, else (and when
    another process holds that one: [fallback]) a new ct_* folder."""
    cwd = record["cwd"]
    assert [p for p in record["would_load"] if _inside(p, shared)] == []
    assert not _inside(cwd, shared)
    if _a_folder_of_its_own(record) or fallback:
        assert os.path.dirname(os.path.realpath(cwd)) == \
            os.path.realpath(claude_analyzer.CLI_RUNS_DIR)
        assert os.path.basename(cwd).startswith("ct_")
    else:
        assert cwd == _the_run_dir()
    assert record["mode"] == 0o700
    assert record["uid"] == os.geteuid()
    prefix = _photo_prefix(record["argv"])
    if prefix is None:
        assert record["files"] == {}
    else:
        (name, info), = record["files"].items()
        assert name.startswith(prefix) and name.endswith(".jpg")
        assert info == {"mode": 0o600, "size": len(JPEG)}
        # ...and the prompt names that very file. It comes on stdin: argv
        # can be read by every local account for the whole run.
        assert [a for a in record["argv"] if "image file at" in a] == []
        named = re.search(r"image file at (\S+?\.jpg)",
                          record["stdin"]).group(1)
        assert os.path.realpath(named) == \
            os.path.join(os.path.realpath(cwd), name)


def _check_nothing_left(shared):
    assert list(Path(claude_analyzer.CLI_RUNS_DIR).iterdir()) == []
    assert [p.name for p in shared.iterdir() if p.name.startswith("ct_")] == []


def _killed_then(outcome, tmp_path, real):
    """A stand-in for subprocess.run or Popen ([real]) for the two ends
    the stand-in cannot reach quickly by itself: the child starts where
    the analyzer says and writes its record, then it is killed and the
    call times out ("hangs") or raises ("raises")."""

    def call(cmd, **kwargs):
        before = len(_records(tmp_path))
        # subprocess.run's input, for a photo, leftover or text run: the
        # child gets it as from the real call.
        given = kwargs.get("input")
        proc = real(cmd, cwd=kwargs.get("cwd"), env=kwargs.get("env"),
                    stdin=subprocess.DEVNULL if given is None
                    else subprocess.PIPE,
                    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        try:
            if given is not None:
                proc.stdin.write(given.encode() if isinstance(given, str)
                                 else given)
                proc.stdin.close()
            _wait_for_records(tmp_path, before + 1)
        finally:
            proc.kill()
            proc.wait()
        if outcome == "hangs":
            raise subprocess.TimeoutExpired(cmd, kwargs.get("timeout"))
        raise OSError("the CLI could not be started")

    return call


# ─── The stand-in is not blind ────────────────────────────────────────

def test_the_stand_in_sees_what_is_planted_from_the_old_places(
        standin, shared, tmp_path):
    """From the shared folder itself (the Read-file path's working
    directory until now) it sees every planted file. From a fresh private
    folder below it (the lookup's and the GLM path's until now) it still
    sees all but the two settings files, as the real CLI does: so a
    private folder under /tmp was not enough."""
    cli = standin("fails")
    below = shared / "ct_glm_run_old"
    below.mkdir(mode=0o700)
    for cwd in (shared, below):
        subprocess.run([cli, "-p", "a prompt"], cwd=cwd, timeout=60,
                       stdin=subprocess.DEVNULL, capture_output=True)
    at, under = _records(tmp_path)

    def planted(record):
        return {os.path.relpath(os.path.realpath(p), os.path.realpath(shared))
                for p in record["would_load"] if _inside(p, shared)}

    assert planted(at) == set(HERE_ONLY) | set(WALK_UP)
    assert planted(under) == set(WALK_UP)


# ─── Each photo and text site ─────────────────────────────────────────

def _photo(**kwargs):
    return lambda: claude_analyzer.analyze_food_photo(JPEG, **kwargs)


SITES = {
    "stream photo": (_photo(), GOOD),
    "leftover photo": (lambda: claude_analyzer.analyze_leftover_photo(
        JPEG, "How much is left?"), GOOD),
    "Read-file photo": (_photo(), GOOD),
    "GLM photo": (_photo(backend="glm"), GOOD),
    "text request": (lambda: claude_analyzer.analyze_text_prompt(
        "Describe a meal: a latte"), {"result": GOOD}),
}


@pytest.mark.parametrize("outcome", ["answers", "fails", "hangs", "raises"])
@pytest.mark.parametrize("site", list(SITES))
def test_each_run_works_in_a_private_folder_and_leaves_nothing(
        standin, shared, tmp_path, monkeypatch, site, outcome):
    standin("hangs" if outcome in ("hangs", "raises") else outcome)
    if site == "Read-file photo":
        monkeypatch.setenv("CLAUDE_ANALYZER_DISPATCH", "file")
    if site == "GLM photo":
        monkeypatch.setenv("GLM_PLAN_KEY", "test-plan-key")
        monkeypatch.setattr(claude_analyzer, "_npx_path",
                            lambda: "/usr/local/bin/npx")
    if outcome in ("hangs", "raises"):
        monkeypatch.setattr(claude_analyzer.subprocess, "run",
                            _killed_then(outcome, tmp_path, subprocess.Popen))
    call, answer = SITES[site]

    result = call()

    assert result == (answer if outcome == "answers" else None)
    runs = _records(tmp_path)
    # A failed stream run of a Telegram photo is tried once more through
    # the Read-file path; nothing else runs twice.
    assert len(runs) == (2 if (site, outcome) == ("stream photo", "fails")
                         else 1)
    for record in runs:
        _check_run(record, shared)
    # The Read-file retry of a failed stream run works in the same folder,
    # made anew: the stream run's files are gone (_check_run).
    assert {r["cwd"] for r in runs} == {_the_run_dir()}
    _check_nothing_left(shared)


# ─── One folder for the photo, leftover and text runs ─────────────────

def _site_env(monkeypatch, site):
    monkeypatch.setenv("CLAUDE_ANALYZER_DISPATCH",
                       "file" if site == "Read-file photo" else "stream")
    if site == "GLM photo":
        monkeypatch.setenv("GLM_PLAN_KEY", "test-plan-key")
        monkeypatch.setattr(claude_analyzer, "_npx_path",
                            lambda: "/usr/local/bin/npx")


def test_one_run_after_another_works_in_one_folder_made_anew(
        standin, shared, tmp_path, monkeypatch):
    """The CLI puts the working folder's name into the instructions it
    caches for an hour (claude 2.1.233: "Primary working directory: ..."
    in the system block it marks for the 1-hour cache, checked offline),
    so every photo, leftover and text run starts the CLI in the same
    folder: CLI_RUNS_DIR/run. It is made anew for each run: what one run
    left there (here each stand-in leaves a file and a folder, as the CLI,
    a vision server or npx may), and what a killed server left, is gone
    when the next one begins, and nothing is left after the last."""
    standin("answers")
    left = _run_dir()
    (left / "cache").mkdir(parents=True)
    (left / "ct_claude_from_a_killed_server.jpg").write_bytes(JPEG)
    (left / "cache" / "left.bin").write_bytes(b"z")
    order = ["stream photo", "GLM photo", "text request", "leftover photo",
             "Read-file photo", "GLM photo", "stream photo"]

    for site in order:
        _site_env(monkeypatch, site)
        call, answer = SITES[site]
        assert call() == answer, site

    runs = _records(tmp_path)
    assert len(runs) == len(order)
    for record in runs:
        _check_run(record, shared)  # holds only its own photo copy, if any
    assert {r["cwd"] for r in runs} == {_the_run_dir()}
    _check_nothing_left(shared)


HOLD = """
import fcntl, os, sys
fd = os.open(sys.argv[1], os.O_RDONLY)
fcntl.flock(fd, fcntl.LOCK_EX)
print("held", flush=True)
sys.stdin.read()
"""


def test_a_run_folder_another_server_works_in_is_left_alone(
        standin, shared, tmp_path, monkeypatch, caplog):
    """_CLI_LOCK keeps this server's runs one at a time, but a second
    server process with the same home (one started by hand) would share
    the folder: the runs folder is locked (flock) for as long as a run
    works in CLI_RUNS_DIR/run. While another process holds it, a run here
    works in a new folder of its own and leaves the other's run as it is;
    once it is free, the next run takes the folder again."""
    standin("answers")
    base = Path(claude_analyzer.CLI_RUNS_DIR)
    theirs = base / "run"
    theirs.mkdir(parents=True, mode=0o700)
    (theirs / "ct_claude_theirs.jpg").write_bytes(JPEG)
    holder = subprocess.Popen([sys.executable, "-c", HOLD, str(base)],
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                              text=True)
    try:
        assert holder.stdout.readline().strip() == "held"
        assert claude_analyzer.analyze_text_prompt(
            "Describe a meal: a latte") == {"result": GOOD}
        (record,) = _records(tmp_path)
        _check_run(record, shared, fallback=True)
        assert record["cwd"] != str(theirs)
        assert [p.name for p in theirs.iterdir()] == ["ct_claude_theirs.jpg"]
        assert [p.name for p in base.iterdir()] == ["run"]
        assert "this run works in a new folder of its own" in caplog.text
    finally:
        holder.stdin.close()
        holder.wait(timeout=30)

    assert claude_analyzer.analyze_text_prompt(
        "Describe a meal: a latte") == {"result": GOOD}
    _, again = _records(tmp_path)
    _check_run(again, shared)
    _check_nothing_left(shared)


def test_a_link_in_place_of_the_run_folder_is_never_followed(
        standin, shared, tmp_path):
    """Only this user (or root) can write CLI_RUNS_DIR, but a link there
    still must not take a run, or its clean-up, into the folder it names:
    the link itself goes and the run works in a real folder."""
    standin("answers")
    _run_dir().parent.mkdir(mode=0o700)
    _run_dir().symlink_to(shared, target_is_directory=True)

    assert claude_analyzer.analyze_text_prompt(
        "Describe a meal: a latte") == {"result": GOOD}

    (record,) = _records(tmp_path)
    _check_run(record, shared)
    assert all((shared / rel).exists() for rel in PLANTED)
    _check_nothing_left(shared)


def test_a_clean_up_that_fails_keeps_the_answer(
        standin, shared, tmp_path, monkeypatch):
    """The folder is moved aside before it is removed, so that its name is
    free for the next run even when something in it cannot be removed.
    When even the move fails, the folder is removed where it is, and the
    run's answer is not lost to the clean-up."""
    standin("answers")

    def refused(*args, **kwargs):
        raise OSError("rename refused")

    monkeypatch.setattr(claude_analyzer.os, "rename", refused)
    for _ in range(2):
        assert claude_analyzer.analyze_text_prompt(
            "Describe a meal: a latte") == {"result": GOOD}

    for record in _records(tmp_path):
        _check_run(record, shared)
    _check_nothing_left(shared)


def test_a_cli_path_relative_to_the_service_folder_still_starts_the_cli(
        standin, shared, tmp_path, monkeypatch):
    """.env.example calls CLAUDE_ANALYZER_BIN a name or a path, and a path
    such as bin/claude is relative to the service's working directory. The
    runs no longer start there, and subprocess resolves such a path from
    the run's folder, so every run failed to start (FileNotFoundError).
    The server makes it absolute first; a bare name is still looked up on
    PATH."""
    cli = Path(standin("answers"))
    (shared / "bin").mkdir()
    os.replace(cli, shared / "bin" / "claude")
    monkeypatch.setenv("CLAUDE_ANALYZER_BIN", "bin/claude")

    found = claude_analyzer._cli_path()

    assert found == str(shared / "bin" / "claude") and os.path.isabs(found)
    assert claude_analyzer.analyze_text_prompt(
        "Describe a meal: a latte") == {"result": GOOD}
    assert claude_analyzer.analyze_food_photo(JPEG) == GOOD
    for record in _records(tmp_path):
        _check_run(record, shared)
    _check_nothing_left(shared)


# ─── The restaurant lookup ────────────────────────────────────────────

@pytest.mark.parametrize("outcome", ["answers", "fails", "hangs", "raises"])
def test_a_lookup_works_in_a_private_folder_and_leaves_nothing(
        standin, shared, tmp_path, monkeypatch, outcome):
    standin("hangs" if outcome in ("hangs", "raises") else outcome)
    real_popen = subprocess.Popen
    if outcome == "hangs":
        # The runner's own limit ends it: the init deadline, once the
        # stand-in has started and written its record.
        def popen(*args, **kwargs):
            proc = real_popen(*args, **kwargs)
            _wait_for_records(tmp_path, 1)
            return proc

        monkeypatch.setattr(claude_analyzer.subprocess, "Popen", popen)
        monkeypatch.setattr(claude_analyzer, "lookup_init_deadline_seconds",
                            lambda: 0.2)
    if outcome == "raises":
        monkeypatch.setattr(claude_analyzer.subprocess, "Popen",
                            _killed_then(outcome, tmp_path, real_popen))

    run = claude_analyzer.lookup_restaurant(
        LOOKUP_PROMPT, lookup_contract.lookup_schema_json())

    assert (run.status, run.verdict) == {
        "answers": ("ok", "ok"),
        "fails": ("cli_error", "no_init"),
        "hangs": ("guard_fail", "guard_fail:init_timeout"),
        "raises": ("cli_error", "spawn_failed"),
    }[outcome]
    (record,) = _records(tmp_path)
    _check_run(record, shared)
    _check_nothing_left(shared)


# ─── Connect Claude's setup-token ─────────────────────────────────────

@pytest.fixture
def no_session():
    claude_auth.cancel_session()
    yield
    claude_auth.cancel_session()


@pytest.mark.parametrize("ending", ["cancel", "a wrong code", "expiry"])
def test_setup_token_works_in_a_private_folder_for_its_whole_session(
        standin, shared, tmp_path, monkeypatch, no_session, ending):
    cli = standin("answers")

    started = claude_auth.start_session(cli, dict(os.environ))

    assert started == {"url": SIGN_IN_URL}
    (record,) = _records(tmp_path)
    _check_run(record, shared)
    # The folder stays while the CLI waits for the code...
    assert [p.name for p in Path(claude_analyzer.CLI_RUNS_DIR).iterdir()] \
        == [os.path.basename(record["cwd"])]
    # ...and goes with the session, however it ends.
    if ending == "cancel":
        assert claude_auth.cancel_session() is True
    elif ending == "a wrong code":
        out = claude_auth.complete_session(
            "not-the-code", lambda token: pytest.fail("no token here"))
        assert "error" in out
    else:
        monkeypatch.setattr(claude_auth, "SESSION_TTL_SECONDS", 0)
        time.sleep(0.01)
        assert claude_auth.reap_expired_session() is True
    _check_nothing_left(shared)


def test_a_setup_token_start_that_a_newer_one_replaced_leaves_nothing(
        standin, shared, tmp_path, monkeypatch, no_session, caplog):
    """A cancel (or a newer start) that comes in while a start still reads
    its CLI's output for the link makes that start stop its own CLI
    instead of publishing it. Its folder goes with that CLI."""
    cli = standin("answers")
    real_read = claude_auth._read_available

    def a_cancel_comes_in(fd, timeout):
        claude_auth.cancel_session()
        return real_read(fd, timeout)

    monkeypatch.setattr(claude_auth, "_read_available", a_cancel_comes_in)

    started = claude_auth.start_session(cli, dict(os.environ))

    assert "a newer sign-in" in started["error"] and "url" not in started
    assert "its CLI was stopped" in caplog.text
    (record,) = _records(tmp_path)
    _check_run(record, shared)
    _check_nothing_left(shared)


@pytest.mark.parametrize("outcome", ["fails", "raises"])
def test_setup_token_that_never_gives_a_link_leaves_nothing(
        standin, shared, tmp_path, monkeypatch, no_session, outcome):
    cli = standin("fails" if outcome == "fails" else "hangs")
    if outcome == "raises":
        monkeypatch.setattr(claude_auth.subprocess, "Popen",
                            _killed_then(outcome, tmp_path, subprocess.Popen))

    started = claude_auth.start_session(cli, dict(os.environ))

    assert "error" in started and "url" not in started
    (record,) = _records(tmp_path)
    _check_run(record, shared)
    _check_nothing_left(shared)


# ─── The folder the run folders go in ─────────────────────────────────

def test_the_runs_folder_is_made_private_and_kept_private():
    base = Path(claude_analyzer.CLI_RUNS_DIR)
    assert not base.exists()

    work = claude_analyzer.make_cli_work_dir("ct_test_")

    assert stat.S_IMODE(base.stat().st_mode) == 0o700
    assert Path(work).parent == base
    assert stat.S_IMODE(os.stat(work).st_mode) == 0o700
    claude_analyzer.remove_cli_work_dir(work)
    assert not os.path.exists(work)
    # Changed by hand, opened up or closed too far: the next run puts
    # mode 0700 back, and works.
    for mode in (0o755, 0o500):
        base.chmod(mode)
        work = claude_analyzer.make_cli_work_dir("ct_test_")
        assert stat.S_IMODE(base.stat().st_mode) == 0o700
        claude_analyzer.remove_cli_work_dir(work)
    assert list(base.iterdir()) == []


@pytest.mark.parametrize("case", ["a link to a shared folder",
                                  "another user's folder"])
def test_a_runs_folder_that_is_not_this_users_stops_the_run(
        standin, shared, tmp_path, monkeypatch, caplog, case):
    """The run does not happen at all, rather than somewhere else."""
    standin("answers")
    if case == "a link to a shared folder":
        link = tmp_path / "linked_runs"
        link.symlink_to(shared, target_is_directory=True)
        monkeypatch.setattr(claude_analyzer, "CLI_RUNS_DIR", link)
    else:
        Path(claude_analyzer.CLI_RUNS_DIR).mkdir(mode=0o700)
        me = os.geteuid()
        monkeypatch.setattr(claude_analyzer.os, "geteuid", lambda: me + 1)

    assert claude_analyzer.analyze_food_photo(JPEG) is None

    assert _records(tmp_path) == []  # the CLI never started
    assert "is not a folder of this user" in caplog.text
    assert [p.name for p in shared.iterdir() if p.name.startswith("ct_")] == []


def test_folders_a_killed_server_left_go_with_the_next_run():
    """A run whose server was killed during it never reached its
    finally. Its folder goes once it is older than any run can be; a
    younger one, and anything not named like a run folder, stays."""
    base = Path(claude_analyzer.CLI_RUNS_DIR)
    base.mkdir(mode=0o700)
    left = base / "ct_file_left"
    left.mkdir()
    (left / "ct_claude_x.jpg").write_bytes(JPEG)
    long_ago = time.time() - claude_analyzer.CLI_RUN_STALE_SECONDS - 60
    os.utime(left, (long_ago, long_ago))
    running = base / "ct_stream_running"
    running.mkdir()
    other = base / "not-a-run"
    other.mkdir()
    os.utime(other, (long_ago, long_ago))

    work = claude_analyzer.make_cli_work_dir("ct_text_")

    assert not left.exists()
    assert running.is_dir() and other.is_dir() and os.path.isdir(work)


def test_runs_have_auto_memory_off():
    """The variable turns the CLI's auto memory off, on every backend.
    With it on, every run's system prompt carried about 13 KB of
    instructions for memory files that no analysis run can write, and the
    CLI made ~/.claude/projects/<folder>/memory for each working folder
    (2.1.233, checked offline)."""
    for backend in ("claude", "glm", "doubao"):
        assert claude_analyzer._cli_env(backend)[
            "CLAUDE_CODE_DISABLE_AUTO_MEMORY"] == "1"


def test_the_code_and_the_guide_say_auto_memory_off_changes_the_input():
    """Turning auto memory off is not only about folders on disk: it takes
    the memory instructions out of what every run sends the model. The
    code's comment and the deploy guide say so, with the sizes measured
    offline (claude 2.1.233), and no longer that the model loses nothing.
    """
    source = ROOT.joinpath("claude_analyzer.py").read_text(encoding="utf-8")
    deploy = _flat("docs", "SERVER_DEPLOY.md")
    for text in (" ".join(source.split()), deploy):
        assert "28,684" in text and "15,462" in text
        assert "about 13 KB" in text
    assert "the model loses nothing" not in source
    assert ("That changes what every photo, leftover, text and GLM run "
            "sends the model") in deploy


# ─── What the guides say ──────────────────────────────────────────────

ROOT = Path(__file__).resolve().parent.parent


def _flat(*parts):
    return " ".join(ROOT.joinpath(*parts).read_text(encoding="utf-8").split())


def test_the_guides_state_the_folder_and_the_numbers_the_code_uses():
    """An owner checks the folder's parents from the deploy guide, not from
    the code: the folder, the hour after which a leftover goes and the
    auto-memory knob must be the code's. (conftest moves CLI_RUNS_DIR for
    every test, so the code's own value is read from its source.)"""
    source = ROOT.joinpath("claude_analyzer.py").read_text(encoding="utf-8")
    assert ('CLI_RUNS_DIR = Path.home() / "CalorieTracker" / "logs" / '
            '"cli_runs"\n') in source
    server, deploy = _flat("docs", "SERVER.md"), _flat("docs", "SERVER_DEPLOY.md")
    for text in (server, deploy):
        assert "`~/CalorieTracker/logs/cli_runs/`" in text
        assert "(mode 700)" in text
    assert claude_analyzer.CLI_RUN_STALE_SECONDS == 3600
    assert "once it is an hour old" in deploy
    assert "`CLAUDE_CODE_DISABLE_AUTO_MEMORY=1`" in deploy
    # The check prints the folders from / down to the one the runs go in.
    assert ("sudo stat -c '%U %A %n' / /home /home/ubuntu "
            "/home/ubuntu/CalorieTracker /home/ubuntu/CalorieTracker/logs"
            ) in deploy
    # The one folder of the photo, leftover and text runs, and why there is
    # one: the CLI's cached instructions name the working folder.
    assert 'CLI_RUN_DIR_NAME = "run"\n' in source
    for text in (server, deploy):
        assert "`~/CalorieTracker/logs/cli_runs/run/`" in text
    assert "prompt cache" in deploy
    # SERVER.md names every folder the check covers, logs/ included
    # (logs/CLAUDE.md or logs/.mcp.json would reach every run too), and
    # the GLM run's old exposure under /tmp.
    assert ("every folder from `/` down to `~/CalorieTracker/logs` must be "
            "writable only by the server's user and root") in server
    assert ("npx would have run a package planted in `/tmp/node_modules`, "
            "with the GLM plan key in its environment") in server


def test_the_deploy_guide_says_what_no_longer_applies_to_the_runs():
    """The stream, text and sign-in runs used to start in the service's
    working directory, the app folder in the example unit, so settings
    tied to that folder applied to them. They no longer do, while what
    the CLI reads from the folders above its own (the app folder is one
    of them now) reaches the GLM runs too, which ran in /tmp. The
    Read-file run passes --setting-sources "" and reads none of it. The
    deploy guide says which, and how to look for them without opening
    them."""
    deploy = _flat("docs", "SERVER_DEPLOY.md")
    for name in ("`~/CalorieTracker/.claude/settings.json`",
                 "`~/CalorieTracker/.claude/settings.local.json`",
                 "`~/.claude.json`"):
        assert name in deploy, name
    assert ("What it reads from every folder above its own now reaches "
            "every run, the GLM runs too") in deploy
    assert ("The Read-file run is the exception: it reads none of them, "
            "and no settings file.") in deploy
    assert ("sudo ls -a /home/ubuntu/CalorieTracker "
            "/home/ubuntu/CalorieTracker/logs | grep") in deploy


def test_the_deploy_guide_says_this_change_is_on_the_vm():
    """This change reached the VM with 9ca541d8, which the third rollout
    replaced: the deploy guide's "What is on the VM" section names that
    commit and the new folder, and its "Waiting for the next deploy" line
    no longer lists it. What the change does to each run (the folders,
    auto memory off, the prompt cache) is pinned in "Before you start"
    by the tests above."""
    text = ROOT.joinpath("docs", "SERVER_DEPLOY.md").read_text(
        encoding="utf-8")
    on_vm = " ".join(text[text.index("## What is on the VM"):
                          text.index("## Before you start")].split())
    assert "9ca541d8 (#122)" in on_vm
    assert "`~/CalorieTracker/logs/cli_runs/`" in on_vm
    waiting = on_vm[on_vm.index("Waiting for the next deploy:"):]
    assert "#122" not in waiting

