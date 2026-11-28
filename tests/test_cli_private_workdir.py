"""Every CLI run works in a private folder of its own (2026-11-28).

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

Now each run gets a new folder (mkdtemp, mode 0700) under
claude_analyzer.CLI_RUNS_DIR, which goes when the run ends. These tests
never start the real CLI. A stand-in takes its place: it writes down
where it runs, that folder's mode, owner and contents, and which of the
files above it can see from there, then answers like the CLI, fails or
hangs. A folder "shared" with those files planted in it stands in for
/tmp: in each test it is the system's temporary directory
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


def write_record(argv):
    cwd = os.getcwd()
    st = os.stat(cwd)
    files = {}
    for name in os.listdir(cwd):
        info = os.lstat(os.path.join(cwd, name))
        files[name] = {"mode": stat.S_IMODE(info.st_mode),
                       "size": info.st_size}
    text = json.dumps({
        "argv": argv, "cwd": cwd, "mode": stat.S_IMODE(st.st_mode),
        "uid": st.st_uid, "files": files, "would_load": would_load(cwd),
        "at": time.time()})
    tmp = os.path.join(RECORDS, ".run-%d.tmp" % os.getpid())
    with open(tmp, "w") as f:
        f.write(text)
    os.replace(tmp, os.path.join(RECORDS, "run-%d.json" % os.getpid()))


def main(argv):
    write_record(argv)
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
    if after_p.startswith("--"):
        sys.stdin.read()  # the prompt (or the photo) comes on stdin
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
    """The copy of the photo a run needs in its folder, by its argv."""
    if "--mcp-config" in argv:
        return "ct_glm_"
    if any(a.startswith("Read the image file at ") for a in argv):
        return "ct_claude_"
    return None


def _check_run(record, shared):
    """Where one run worked: a new folder of its own in CLI_RUNS_DIR, mode
    0700, this user's, holding nothing but the copy of the photo its run
    needs, and with no planted file in it or above it."""
    cwd = record["cwd"]
    assert [p for p in record["would_load"] if _inside(p, shared)] == []
    assert not _inside(cwd, shared)
    assert os.path.dirname(os.path.realpath(cwd)) == \
        os.path.realpath(claude_analyzer.CLI_RUNS_DIR)
    assert os.path.basename(cwd).startswith("ct_")
    assert record["mode"] == 0o700
    assert record["uid"] == os.geteuid()
    prefix = _photo_prefix(record["argv"])
    if prefix is None:
        assert record["files"] == {}
    else:
        (name, info), = record["files"].items()
        assert name.startswith(prefix) and name.endswith(".jpg")
        assert info == {"mode": 0o600, "size": len(JPEG)}
        # ...and the prompt names that very file.
        prompt = record["argv"][record["argv"].index("-p") + 1]
        named = re.search(r"image file at (\S+?\.jpg)", prompt).group(1)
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
        proc = real(cmd, cwd=kwargs.get("cwd"), env=kwargs.get("env"),
                    stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL)
        try:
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
    assert len({r["cwd"] for r in runs}) == len(runs)  # one folder each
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
    """With a new folder for each run, the CLI's auto memory made an empty
    ~/.claude/projects/<folder>/memory for each one (2.1.233, checked
    offline); the variable turns it off, on every backend."""
    for backend in ("claude", "glm", "doubao"):
        assert claude_analyzer._cli_env(backend)[
            "CLAUDE_CODE_DISABLE_AUTO_MEMORY"] == "1"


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
