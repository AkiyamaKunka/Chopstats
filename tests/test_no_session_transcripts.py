"""Every analysis run tells the Claude Code CLI to save no session file.

Without --no-session-persistence, `claude -p` saves each run as a .jsonl
transcript under ~/.claude/projects/ of the user the server runs as: the
prompt, the photo as base64 and the reply. The restaurant lookup always
passed the flag. Until 2026-11-28 the photo, leftover and text runs passed
it only where .env put it in CLAUDE_ANALYZER_EXTRA_FLAGS (the production
VM's did; claude_analyzer.NO_SESSION_FLAG has what the installed CLI did
with and without it). Pinned here:

  * every place in the server's code that builds the argv of a `claude -p`
    run is one of five known places, and each gets the flag: a new place
    fails here until it is looked at;
  * each analysis run passes it exactly once: every plan, every dispatch,
    and every caller (Telegram and /upload, the app's three routes), also
    as a real child process sees it;
  * a copy in CLAUDE_ANALYZER_EXTRA_FLAGS is not passed a second time, and
    a malformed value cannot take the flag away;
  * the copy of the photo that the GLM route and the Read-file path need:
    mode 0600, the GLM one in a 0700 folder of its own, gone after the run
    however it ended;
  * what the guides say about all of it.
"""
import ast
import base64
import json
import logging
import os
import re
import shlex
import stat
import subprocess
from pathlib import Path
from types import SimpleNamespace

import pytest

import claude_analyzer
import telegram_bot

ROOT = Path(__file__).resolve().parent.parent
FLAG = "--no-session-persistence"
CLI = "/usr/local/bin/claude"
JPEG = b"\xff\xd8\xff" + b"photo-bytes"
GOOD = {"is_food": True, "meal_description": "Latte", "total_calories": 150,
        "total_protein_g": 8, "total_carbs_g": 12, "total_fat_g": 8,
        "food_items": []}
# num_turns 2: a GLM vision run must show its tool round trip, or its
# answer is discarded as blind; the other paths do not look at it.
GOOD_REPLY = json.dumps({"type": "result", "subtype": "success",
                         "is_error": False, "num_turns": 2,
                         "result": json.dumps(GOOD)})
ORIGINAL = json.dumps({
    "meal_description": "Cafeteria tray",
    "total_calories": 965,
    "food_items": [{"name": "rice", "estimated_calories": 300}],
})


class Runs(list):
    """subprocess.run as the analyzer sees it: each item is one CLI run's
    (argv, kwargs). [answers] are the replies of the first runs, in order:
    (returncode, stdout, stderr), or "timeout"; every later run answers
    GOOD_REPLY."""

    def __init__(self):
        super().__init__()
        self.answers = []

    def run(self, cmd, **kwargs):
        self.append((list(cmd), kwargs))
        answer = self.answers.pop(0) if self.answers else (0, GOOD_REPLY, "")
        if answer == "timeout":
            raise subprocess.TimeoutExpired(cmd, kwargs.get("timeout"))
        code, out, err = answer
        return SimpleNamespace(returncode=code, stdout=out, stderr=err)


@pytest.fixture
def runs(monkeypatch):
    """The analyzer on, both plan keys set, the CLI (and npx, for GLM)
    found, no knob from the developer's environment, and every CLI run
    recorded instead of started."""
    monkeypatch.setenv("CLAUDE_ANALYZER_ENABLED", "1")
    for knob in ("CLAUDE_ANALYZER_DISPATCH", "CLAUDE_ANALYZER_EXTRA_FLAGS",
                 "CLAUDE_ANALYZER_MODEL", "CLAUDE_ANALYZER_BIN"):
        monkeypatch.delenv(knob, raising=False)
    monkeypatch.setenv("GLM_PLAN_KEY", "sk-plan-glm")
    monkeypatch.setenv("DOUBAO_PLAN_KEY", "sk-plan-doubao")
    monkeypatch.setattr(claude_analyzer.shutil, "which", lambda *a, **k: CLI)
    recorded = Runs()
    monkeypatch.setattr(claude_analyzer.subprocess, "run", recorded.run)
    return recorded


def _shape(argv):
    """Which of the four analysis argv this is."""
    if "--input-format" in argv:
        return "stream"
    if "--mcp-config" in argv:
        return "glm-vision"
    if "--allowedTools" in argv \
            and argv[argv.index("--allowedTools") + 1] == "Read":
        return "read-file"
    if "--tools" in argv and argv[argv.index("--tools") + 1] == "":
        return "text"
    return "unknown"


def _assert_flag_once(argv):
    assert argv[:2] == [CLI, "-p"], argv
    assert argv.count(FLAG) == 1, argv


# ─── Every place that builds a `claude -p` argv ─────────────────────────

SERVER_SOURCES = sorted(ROOT.glob("*.py")) + sorted(ROOT.glob("scripts/*.py"))

# The four analysis argv end in the shared tail
# (_append_model_and_extra_flags), which adds the flag before anything
# else; the lookup's own builder writes it out.
CLI_ARGV_SITES = {
    ("claude_analyzer.py", "_attempt_stream"),
    ("claude_analyzer.py", "_attempt_glm_vision"),
    ("claude_analyzer.py", "_attempt_file"),
    ("claude_analyzer.py", "analyze_text_prompt"),
    ("claude_analyzer.py", "build_lookup_argv"),
}


def _starts_a_print_run(node):
    """A list literal that holds "-p" or "--print" and starts with the CLI:
    a name, attribute or call with "cli" as a word of its own (cli,
    cli_path, _cli_path(), self.cli; not client), or a string ending in
    "claude". (The adb argv in scripts/ hold "-p" too, after "adb".)"""
    if not isinstance(node, ast.List) or not node.elts:
        return False
    if not any(isinstance(e, ast.Constant) and e.value in ("-p", "--print")
               for e in node.elts):
        return False
    first = ast.unparse(node.elts[0])
    words = {part.lower() for name in re.findall(r"[A-Za-z_]+", first)
             for part in name.split("_")}
    return "cli" in words or first.strip("'\"").endswith("claude")


def _print_run_argv_lists():
    """(file, name of the function the list is in, that function, the
    list) for every such list in the server's code and scripts."""
    found = []

    def visit(node, rel, func):
        for child in ast.iter_child_nodes(node):
            if isinstance(child, (ast.FunctionDef, ast.AsyncFunctionDef)):
                visit(child, rel, child)
                continue
            if _starts_a_print_run(child):
                found.append((rel, func.name if func else "<module>", func,
                              child))
            visit(child, rel, func)

    for path in SERVER_SOURCES:
        tree = ast.parse(path.read_text(encoding="utf-8"), filename=str(path))
        visit(tree, path.relative_to(ROOT).as_posix(), None)
    return found


def test_every_place_that_builds_a_claude_print_argv_is_known():
    found = _print_run_argv_lists()
    places = sorted((rel, name) for rel, name, _, _ in found)
    assert set(places) == CLI_ARGV_SITES, (
        "The places that build a `claude -p` argv changed: %s. A new one "
        "must end in _append_model_and_extra_flags (or write the flag out, "
        "like build_lookup_argv), and must be added to CLI_ARGV_SITES and "
        "to the runs below." % places)
    assert len(places) == len(CLI_ARGV_SITES), places


def test_each_of_them_gets_the_flag():
    for rel, name, func, argv in _print_run_argv_lists():
        if any(isinstance(e, ast.Constant) and e.value == FLAG
               for e in argv.elts):
            assert name == "build_lookup_argv", (rel, name)
            continue
        tails = [node for node in ast.walk(func)
                 if isinstance(node, ast.Call)
                 and isinstance(node.func, ast.Name)
                 and node.func.id == "_append_model_and_extra_flags"]
        assert len(tails) == 1, (
            f"{rel}: {name} builds a `claude -p` argv that does not end in "
            "_append_model_and_extra_flags, so it would run without "
            f"{FLAG}")


def test_the_shared_tail_and_the_lookup_builder_hold_the_flag(monkeypatch):
    monkeypatch.delenv("CLAUDE_ANALYZER_EXTRA_FLAGS", raising=False)
    assert claude_analyzer.NO_SESSION_FLAG == FLAG
    for backend in claude_analyzer.SUBSCRIPTION_BACKENDS:
        cmd = [CLI, "-p"]
        claude_analyzer._append_model_and_extra_flags(
            cmd, backend, model="haiku", effort="low")
        _assert_flag_once(cmd)
    _assert_flag_once(claude_analyzer.build_lookup_argv(CLI, "{}", "sonnet"))


# ─── Each analysis run, as the analyzer starts it ───────────────────────

ANALYSIS_RUNS = [
    # (what runs, extra env, answers of the first runs, the argv shapes)
    pytest.param(lambda: claude_analyzer.analyze_food_photo(JPEG),
                 {}, [], ["stream"], id="photo-claude-stream"),
    pytest.param(lambda: claude_analyzer.analyze_food_photo(JPEG),
                 {}, [(1, "", "error: unknown input format")],
                 ["stream", "read-file"],
                 id="photo-claude-stream-then-read-file"),
    pytest.param(lambda: claude_analyzer.analyze_food_photo(JPEG),
                 {"CLAUDE_ANALYZER_DISPATCH": "file"}, [], ["read-file"],
                 id="photo-claude-dispatch-file"),
    pytest.param(lambda: claude_analyzer.analyze_food_photo(
        JPEG, prompt="composed by the server", allow_file_fallback=False,
        raise_on_busy=True, model="haiku", effort="low"),
                 {}, [], ["stream"], id="photo-claude-app-request"),
    pytest.param(lambda: claude_analyzer.analyze_food_photo(
        JPEG, backend="doubao"), {}, [], ["stream"], id="photo-doubao"),
    pytest.param(lambda: claude_analyzer.analyze_food_photo(
        JPEG, backend="glm"), {}, [], ["glm-vision"], id="photo-glm"),
    pytest.param(lambda: claude_analyzer.analyze_leftover_photo(
        JPEG, "leftover prompt"), {}, [], ["stream"], id="leftover-claude"),
    pytest.param(lambda: claude_analyzer.analyze_leftover_photo(
        JPEG, "leftover prompt", backend="doubao"), {}, [], ["stream"],
                 id="leftover-doubao"),
    pytest.param(lambda: claude_analyzer.analyze_leftover_photo(
        JPEG, "leftover prompt", backend="glm"), {}, [], ["glm-vision"],
                 id="leftover-glm"),
    pytest.param(lambda: claude_analyzer.analyze_text_prompt("fix meal 2"),
                 {}, [], ["text"], id="text-claude"),
    pytest.param(lambda: claude_analyzer.analyze_text_prompt(
        "fix meal 2", backend="doubao"), {}, [], ["text"], id="text-doubao"),
    pytest.param(lambda: claude_analyzer.analyze_text_prompt(
        "fix meal 2", backend="glm"), {}, [], ["text"], id="text-glm"),
]


@pytest.mark.parametrize("call,env,answers,shapes", ANALYSIS_RUNS)
def test_every_analysis_run_passes_the_flag_once(runs, monkeypatch, tmp_path,
                                                  call, env, answers, shapes):
    monkeypatch.setattr(claude_analyzer.tempfile, "tempdir", str(tmp_path))
    for knob, value in env.items():
        monkeypatch.setenv(knob, value)
    runs.answers = list(answers)

    assert call(), "the run must have gone through to its reply"

    assert [_shape(argv) for argv, _ in runs] == shapes
    for argv, _ in runs:
        _assert_flag_once(argv)


def test_telegram_and_upload_photos_pass_it_on_both_of_their_dispatches(
        runs, monkeypatch, tmp_path):
    """Telegram photos and /upload photos reach the CLI the same way:
    telegram_bot.analyze_food_photo_with_retries, with the stream dispatch
    and, when that fails like an older CLI, the Read-file retry."""
    monkeypatch.setattr(claude_analyzer.tempfile, "tempdir", str(tmp_path))
    runs.answers = [(1, "", "error: unknown input format")]

    result = telegram_bot.analyze_food_photo_with_retries(object(), JPEG)

    assert result["analyzed_by"] == "claude"
    assert [_shape(argv) for argv, _ in runs] == ["stream", "read-file"]
    for argv, _ in runs:
        _assert_flag_once(argv)


B64 = base64.b64encode(JPEG).decode()


@pytest.mark.parametrize("backend", claude_analyzer.SUBSCRIPTION_BACKENDS)
@pytest.mark.parametrize("route,body", [
    ("/api/analyze_photo", {"image_b64": B64}),
    ("/api/analyze_leftover", {"image_b64": B64,
                               "original_analysis": ORIGINAL}),
    ("/api/text_intent", {"prompt": "fix meal 2"}),
])
def test_each_app_route_runs_the_cli_with_the_flag(client, runs, monkeypatch,
                                                    tmp_path, route, body,
                                                    backend):
    monkeypatch.setattr(claude_analyzer.tempfile, "tempdir", str(tmp_path))
    resp = client.http.post(route, headers={"X-API-Key": "secret-key"},
                            json=dict(body, backend=backend))

    assert resp.status_code == 200, resp.get_json()
    assert resp.get_json()["analyzed_by"] == backend
    (argv, _), = runs
    _assert_flag_once(argv)


def test_a_real_child_process_gets_the_flag_as_one_argument(monkeypatch,
                                                            tmp_path):
    """No stand-in for subprocess.run: a script in the CLI's place writes
    down the arguments it was started with, one file per run."""
    seen = tmp_path / "argv"
    seen.mkdir()
    reply = tmp_path / "reply.json"
    reply.write_text(GOOD_REPLY)
    cli = tmp_path / "claude"
    cli.write_text(
        "#!/bin/sh\n"
        f'printf "%s\\0" "$@" > "{seen}/run.$$"\n'
        f'cat "{reply}"\n')
    cli.chmod(0o755)
    monkeypatch.setenv("CLAUDE_ANALYZER_ENABLED", "1")
    monkeypatch.setenv("CLAUDE_ANALYZER_BIN", str(cli))
    monkeypatch.setenv("CLAUDE_ANALYZER_EXTRA_FLAGS",
                       f"{FLAG} --strict-mcp-config")
    for knob in ("CLAUDE_ANALYZER_DISPATCH", "CLAUDE_ANALYZER_MODEL",
                 "CLAUDE_ANALYZER_TIMEOUT_SECONDS"):
        monkeypatch.delenv(knob, raising=False)
    monkeypatch.setattr(claude_analyzer.tempfile, "tempdir", str(tmp_path))

    assert claude_analyzer.analyze_food_photo(JPEG) == GOOD
    assert claude_analyzer.analyze_text_prompt("fix meal 2") == {"result": GOOD}
    monkeypatch.setenv("CLAUDE_ANALYZER_DISPATCH", "file")
    assert claude_analyzer.analyze_food_photo(JPEG) == GOOD

    started = [p.read_bytes().decode().split("\0")[:-1]
               for p in seen.iterdir()]
    assert sorted(_shape(argv) for argv in started) == \
        ["read-file", "stream", "text"]
    for argv in started:
        assert argv.count(FLAG) == 1, argv


# ─── A copy in CLAUDE_ANALYZER_EXTRA_FLAGS ──────────────────────────────

@pytest.mark.parametrize("extra", [
    FLAG,
    f"{FLAG} {FLAG}",
    f'--strict-mcp-config {FLAG} --note "two words"',
])
def test_a_copy_in_extra_flags_is_not_passed_again(runs, monkeypatch, tmp_path,
                                                   extra):
    """The production VM's .env passes the flag this way. The CLI took it
    twice without a word (claude 2.1.233, 2026-11-28), but one is enough:
    the copy is dropped, and the operator's other flags stay, in their
    order, last."""
    monkeypatch.setattr(claude_analyzer.tempfile, "tempdir", str(tmp_path))
    monkeypatch.setenv("CLAUDE_ANALYZER_EXTRA_FLAGS", extra)

    assert claude_analyzer.analyze_food_photo(JPEG)
    assert claude_analyzer.analyze_text_prompt("fix meal 2")
    assert claude_analyzer.analyze_food_photo(JPEG, backend="glm")
    monkeypatch.setenv("CLAUDE_ANALYZER_DISPATCH", "file")
    assert claude_analyzer.analyze_food_photo(JPEG)

    assert [_shape(argv) for argv, _ in runs] == \
        ["stream", "text", "glm-vision", "read-file"]
    others = [flag for flag in shlex.split(extra) if flag != FLAG]
    for argv, _ in runs:
        _assert_flag_once(argv)
        assert argv[len(argv) - len(others):] == others


def test_a_malformed_extra_flags_value_cannot_take_the_flag_away(runs,
                                                                 monkeypatch):
    monkeypatch.setenv("CLAUDE_ANALYZER_EXTRA_FLAGS",
                       f'{FLAG} --broken "unclosed')

    assert claude_analyzer.analyze_food_photo(JPEG) == GOOD

    (argv, _), = runs
    _assert_flag_once(argv)
    assert "--broken" not in argv


# ─── The copy of the photo that a GLM run and the Read-file path need ───

def _looking_run(seen, outcome):
    """subprocess.run for a run that reads the photo from a file: it notes
    the files of the run while it runs, then ends as [outcome] says."""

    def run(cmd, **kwargs):
        cwd = kwargs.get("cwd")
        seen["cwd"] = cwd
        seen["cwd_mode"] = stat.S_IMODE(os.stat(cwd).st_mode)
        prompt = cmd[2]
        photo = next(word.rstrip(",") for word in prompt.split()
                     if word.rstrip(",").endswith(".jpg"))
        seen["photo"] = photo
        seen["photo_mode"] = stat.S_IMODE(os.stat(photo).st_mode)
        with open(photo, "rb") as f:
            seen["photo_bytes"] = f.read()
        if "--mcp-config" in cmd:
            config = cmd[cmd.index("--mcp-config") + 1]
            seen["config"] = config
            seen["config_mode"] = stat.S_IMODE(os.stat(config).st_mode)
        if outcome == "leaves-a-file":
            with open(os.path.join(cwd, "left-by-the-cli.txt"), "w") as f:
                f.write("x")
        if outcome == "timeout":
            raise subprocess.TimeoutExpired(cmd, kwargs.get("timeout"))
        if outcome == "cannot-start":
            raise OSError("the CLI vanished")
        if outcome == "cli-error":
            return SimpleNamespace(returncode=1, stdout="", stderr="boom")
        return SimpleNamespace(returncode=0, stdout=GOOD_REPLY, stderr="")

    return run


@pytest.mark.parametrize("outcome", [
    "answers", "cli-error", "timeout", "cannot-start", "leaves-a-file"])
@pytest.mark.parametrize("kind", ["photo", "leftover"])
def test_the_glm_copy_of_the_photo_is_private_and_gone_after_the_run(
        runs, monkeypatch, tmp_path, kind, outcome):
    monkeypatch.setattr(claude_analyzer.tempfile, "tempdir", str(tmp_path))
    seen = {}
    monkeypatch.setattr(claude_analyzer.subprocess, "run",
                        _looking_run(seen, outcome))

    if kind == "photo":
        result = claude_analyzer.analyze_food_photo(JPEG, backend="glm")
    else:
        result = claude_analyzer.analyze_leftover_photo(
            JPEG, "leftover prompt", backend="glm")

    assert (result == GOOD) == (outcome in ("answers", "leaves-a-file"))
    # While the run ran: the photo in a folder of its own in the system's
    # temporary directory, which was the run's working directory; only
    # the server's user could open either.
    folder = Path(seen["cwd"])
    assert folder.parent == tmp_path and folder.name.startswith("ct_glm_run_")
    assert seen["cwd_mode"] == 0o700
    assert Path(seen["photo"]).parent == folder
    assert seen["photo_mode"] == 0o600
    assert seen["photo_bytes"] == JPEG
    # The MCP config holds the plan key: also 0600, and not in that folder.
    assert Path(seen["config"]).parent == tmp_path
    assert seen["config_mode"] == 0o600
    # After it, however it ended: nothing of it is left.
    assert list(tmp_path.iterdir()) == []


@pytest.mark.parametrize("outcome", ["answers", "cli-error", "timeout",
                                     "cannot-start"])
def test_the_read_file_copy_of_the_photo_is_private_and_gone_after_the_run(
        runs, monkeypatch, tmp_path, outcome):
    """Telegram and /upload photos only (an app request never takes this
    path): the file sits in the temporary directory itself, which is the
    run's working directory."""
    monkeypatch.setattr(claude_analyzer.tempfile, "tempdir", str(tmp_path))
    monkeypatch.setenv("CLAUDE_ANALYZER_DISPATCH", "file")
    seen = {}
    monkeypatch.setattr(claude_analyzer.subprocess, "run",
                        _looking_run(seen, outcome))

    result = claude_analyzer.analyze_food_photo(JPEG)

    assert (result == GOOD) == (outcome == "answers")
    assert Path(seen["cwd"]) == tmp_path
    assert Path(seen["photo"]).parent == tmp_path
    assert seen["photo_mode"] == 0o600
    assert seen["photo_bytes"] == JPEG
    assert list(tmp_path.iterdir()) == []


# ─── What the guides say ────────────────────────────────────────────────

def _flat(*parts):
    return " ".join(ROOT.joinpath(*parts).read_text(encoding="utf-8").split())


def _env_example():
    text = ROOT.joinpath(".env.example").read_text(encoding="utf-8")
    return " ".join(text.replace("\n# ", " ").split())


def test_the_guides_say_the_server_always_passes_the_flag():
    flag = claude_analyzer.NO_SESSION_FLAG
    for doc in ("SERVER.md", "SERVER_DEPLOY.md"):
        assert ("passes `%s` on every analysis run" % flag) in \
            _flat("docs", doc), doc
    assert ("every analysis run passes `%s`" % flag) in \
        _flat("docs", "ARCHITECTURE.md")
    env = _env_example()
    assert ("The server passes %s on every analysis run itself" % flag) in env
    # It used to be offered there as a candidate for the extra flags.
    assert ("Candidates that shave CLI startup overhead: --strict-mcp-config "
            "--no-session-persistence") not in env


def test_the_deploy_guide_quotes_the_line_a_cli_without_the_flag_leaves(
        client, runs, caplog):
    """The deploy guide tells the owner what an older CLI that does not
    know the flag does: the journal line, and the app's 503 retry:false.
    Both as the code has them."""
    unknown = "error: unknown option '%s'" % FLAG
    runs.answers = [(1, "", unknown)]

    with caplog.at_level(logging.WARNING, logger="claude_analyzer"):
        resp = client.http.post("/api/analyze_photo",
                                headers={"X-API-Key": "secret-key"},
                                json={"image_b64": B64})

    assert resp.status_code == 503
    assert resp.get_json()["retry"] is False
    line = "Claude CLI exited 1: " + unknown
    assert line in [r.getMessage() for r in caplog.records]
    guide = _flat("docs", "SERVER_DEPLOY.md")
    assert "`%s`" % line in guide
    assert "the app gets `503` with `retry: false`" in guide


def test_the_guides_state_the_modes_of_the_photo_copy():
    """The modes the two tests above find are the ones SERVER.md and the
    deploy guide give."""
    server = _flat("docs", "SERVER.md")
    assert "Python's `tempfile` makes each such file with mode 600" in server
    assert "a new folder of its own in the system's temporary directory, " \
           "mode 700" in server
    deploy = _flat("docs", "SERVER_DEPLOY.md")
    assert "a mode-600 file, deleted when the run ends however it ended" \
        in deploy
    assert "a new folder of its own (mode 700)" in deploy
