"""Every analysis run tells the Claude Code CLI to save no session file.

Without --no-session-persistence, `claude -p` saves each run as a .jsonl
transcript under ~/.claude/projects/ of the user the server runs as: the
prompt, the photo as base64 and the reply. The restaurant lookup always
passed the flag. Until 2026-11-28 the photo, leftover and text runs passed
it only where .env put it in CLAUDE_ANALYZER_EXTRA_FLAGS (the production
VM's did; claude_analyzer.NO_SESSION_FLAG has what the installed CLI did
with and without it). Pinned here:

  * every place in the server's code and scripts that builds the argv of
    a `claude -p` run is one of five known places, and each gets the
    flag: a new place fails here until it is looked at. A place is a list
    that starts with the CLI by a name with "cli" or "claude" in it (cli,
    claude_bin, claude_path, ...), with -p or --print in the list, in what
    +, +=, extend, append or insert add to it, or in a module-level list
    it names (_print_run_argvs);
  * each analysis run passes it exactly once: every plan, every dispatch,
    and every caller (Telegram and /upload, the app's three routes, an
    app request the answer memo of #119 covers), also as a real child
    process sees it;
  * a copy in CLAUDE_ANALYZER_EXTRA_FLAGS is not passed a second time, and
    a malformed value cannot take the flag away;
  * the copy of the photo that the GLM route and the Read-file path need:
    mode 0600, in the run's private 0700 folder under CLI_RUNS_DIR (#122),
    gone after the run however it ended;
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
import textwrap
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
PRINT_FLAGS = ("-p", "--print")
TAIL = "_append_model_and_extra_flags"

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


def _names_the_cli(node):
    """Whether [node], the first element of a list, is the CLI: a name,
    attribute, call or string with "cli" or "claude" as a word of its own,
    in snake_case, camelCase or a path (cli, cli_path, _cli_path(),
    self.cli, claude_bin, claude_path, CLAUDE_BIN, claudePath,
    shutil.which("claude"), "/usr/local/bin/claude"; not client, not
    claudette). The adb argv in scripts/ hold "-p" too, after "adb"."""
    if isinstance(node, ast.Starred):
        return False
    words = re.findall(r"[A-Z]+(?![a-z])|[A-Z]?[a-z]+", ast.unparse(node))
    return bool({word.lower() for word in words} & {"cli", "claude"})


def _module_lists(tree):
    """NAME -> the list or tuple, for each module-level NAME = [...]."""
    lists = {}
    for node in tree.body:
        targets, value = [], None
        if isinstance(node, ast.Assign):
            targets, value = node.targets, node.value
        elif isinstance(node, ast.AnnAssign):
            targets, value = [node.target], node.value
        if isinstance(value, (ast.List, ast.Tuple)):
            lists.update((target.id, value) for target in targets
                         if isinstance(target, ast.Name))
    return lists


def _holds(node, values, lists):
    """Whether a constant in [node] is one of [values]. A module-level
    list or tuple that [node] names ([cli, *BASE], [cli] + BASE) counts as
    written there: [lists] are those of the module (_module_lists)."""
    for sub in ast.walk(node):
        if isinstance(sub, ast.Constant) and sub.value in values:
            return True
        if isinstance(sub, ast.Name) and sub.id in lists \
                and _holds(lists[sub.id], values, {}):
            return True
    return False


def _scopes(tree):
    """(name, node) of the module and of each function in it."""
    yield "<module>", tree
    for node in ast.walk(tree):
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            yield node.name, node


def _scope_nodes(scope):
    """The nodes of [scope], less those of a function defined in it: that
    one is a scope of its own."""
    todo = list(ast.iter_child_nodes(scope))
    while todo:
        node = todo.pop()
        yield node
        if not isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            todo.extend(ast.iter_child_nodes(node))


def _sum_operands(node):
    """The operands of a + b + c, left to right; [node] alone when it is
    no such sum."""
    if isinstance(node, ast.BinOp) and isinstance(node.op, ast.Add):
        return _sum_operands(node.left) + _sum_operands(node.right)
    return [node]


def _assigned_name(node, parents):
    """NAME when [node] is the whole value of `NAME = ...` or
    `NAME: T = ...`, else None."""
    parent = parents.get(id(node))
    if isinstance(parent, ast.Assign) and parent.value is node \
            and len(parent.targets) == 1 \
            and isinstance(parent.targets[0], ast.Name):
        return parent.targets[0].id
    if isinstance(parent, ast.AnnAssign) and parent.value is node \
            and isinstance(parent.target, ast.Name):
        return parent.target.id
    return None


def _called(node, name):
    """Whether [node] is a call of the function [name], plain or as an
    attribute (claude_analyzer.name)."""
    return isinstance(node, ast.Call) and (
        isinstance(node.func, ast.Name) and node.func.id == name
        or isinstance(node.func, ast.Attribute) and node.func.attr == name)


def _added_to(name, nodes):
    """What [nodes], one scope's, add to the list NAME: NAME += x,
    NAME = NAME + x, NAME.extend(x), NAME.append(x), NAME.insert(i, x)."""
    for node in nodes:
        if isinstance(node, ast.AugAssign) and isinstance(node.op, ast.Add) \
                and isinstance(node.target, ast.Name) \
                and node.target.id == name:
            yield node.value
        elif isinstance(node, ast.Assign) \
                and [ast.unparse(t) for t in node.targets] == [name]:
            first, *rest = _sum_operands(node.value)
            if isinstance(first, ast.Name) and first.id == name:
                yield from rest
        elif isinstance(node, ast.Call) \
                and isinstance(node.func, ast.Attribute) \
                and node.func.attr in ("append", "extend", "insert") \
                and isinstance(node.func.value, ast.Name) \
                and node.func.value.id == name:
            yield from node.args


def _print_run_argvs(tree, rel):
    """Each argv in the module [tree] that starts a `claude -p` run: a list
    whose first element _names_the_cli, with -p or --print in what it is
    built from. That is the list, what + adds to it in the same expression
    and, when the whole is assigned to a NAME, what the same function adds
    to NAME (_added_to). Each comes with the file, the function and its
    node, the NAME (or None), those pieces and the module's lists."""
    lists = _module_lists(tree)
    found = []
    for place, scope in _scopes(tree):
        nodes = list(_scope_nodes(scope))
        parents = {id(child): node for node in [scope] + nodes
                   for child in ast.iter_child_nodes(node)}
        for node in nodes:
            if not (isinstance(node, ast.List) and node.elts
                    and _names_the_cli(node.elts[0])):
                continue
            whole = node
            while isinstance(parents.get(id(whole)), ast.BinOp) \
                    and isinstance(parents[id(whole)].op, ast.Add):
                whole = parents[id(whole)]
            pieces = _sum_operands(whole)
            if pieces[0] is not node:
                continue  # something else comes before the CLI
            name = _assigned_name(whole, parents)
            if name:
                pieces += list(_added_to(name, nodes))
            if any(_holds(piece, PRINT_FLAGS, lists) for piece in pieces):
                found.append(SimpleNamespace(
                    file=rel, place=place, scope=scope, name=name,
                    pieces=pieces, lists=lists))
    return found


def _server_print_run_argvs():
    """_print_run_argvs of the server's code and scripts."""
    found = []
    for path in SERVER_SOURCES:
        tree = ast.parse(path.read_text(encoding="utf-8"), filename=str(path))
        found += _print_run_argvs(tree, path.relative_to(ROOT).as_posix())
    return found


def _how_it_gets_the_flag(argv):
    """How [argv] gets the flag: "written out" when the flag is in what it
    is built from; "shared tail" when its function passes its NAME to
    _append_model_and_extra_flags, once; else None."""
    if any(_holds(piece, (FLAG,), argv.lists) for piece in argv.pieces):
        return "written out"
    tails = [node for node in _scope_nodes(argv.scope)
             if _called(node, TAIL) and node.args
             and isinstance(node.args[0], ast.Name)
             and node.args[0].id == argv.name]
    return "shared tail" if argv.name and len(tails) == 1 else None


def test_every_place_that_builds_a_claude_print_argv_is_known():
    places = sorted((argv.file, argv.place)
                    for argv in _server_print_run_argvs())
    assert set(places) == CLI_ARGV_SITES, (
        "The places that build a `claude -p` argv changed: %s. A new one "
        "must end in _append_model_and_extra_flags (or write the flag out, "
        "like build_lookup_argv), and must be added to CLI_ARGV_SITES and "
        "to the runs below." % places)
    assert len(places) == len(CLI_ARGV_SITES), places


def test_each_of_them_gets_the_flag():
    for argv in _server_print_run_argvs():
        how = _how_it_gets_the_flag(argv)
        if argv.place == "build_lookup_argv":
            assert how == "written out", (argv.file, argv.place, how)
            continue
        assert how == "shared tail", (
            f"{argv.file}: {argv.place} builds a `claude -p` argv that does "
            f"not end in {TAIL} ({how}), so it would run without {FLAG}")


def _found_in(source):
    """(function, _how_it_gets_the_flag) of each `claude -p` argv that the
    tripwire finds in [source]."""
    tree = ast.parse(textwrap.dedent(source))
    return [(argv.place, _how_it_gets_the_flag(argv))
            for argv in _print_run_argvs(tree, "example.py")]


@pytest.mark.parametrize("source", [
    # The CLI by any of its names, -p or --print in the list.
    'def build(cli): return [cli, "-p", "x"]',
    'def build(claude_bin): return [claude_bin, "-p", "x"]',
    'def build(claude_path): return [claude_path, "--print", "x"]',
    'def build(self): return [self.claude_path, "-p"]',
    'def build(): return [CLAUDE_BIN, "-p"]',
    'def build(claudePath): return [claudePath, "-p"]',
    'def build(): return [shutil.which("claude"), "-p"]',
    'def build(): return ["/usr/local/bin/claude", "-p"]',
    # An argv built up.
    'def build(cli):\n    cmd = [cli]\n    cmd += ["-p", "x"]',
    'def build(claude_bin):\n    cmd: list = [claude_bin, "--verbose"]\n'
    '    cmd += ["--print"]',
    'def build(cli):\n    cmd = [cli]\n    cmd = cmd + ["-p"]',
    'def build(cli):\n    cmd = [cli]\n    cmd.extend(["-p", "x"])',
    'def build(cli):\n    cmd = [cli]\n    cmd.append("-p")',
    'def build(cli):\n    cmd = [cli]\n    cmd.insert(1, "-p")',
    'def build(cli): return [cli] + ["-p", "x"]',
    'BASE = ["-p", "x"]\ndef build(cli): return [cli, *BASE]',
    'BASE = ("-p", "x")\ndef build(cli): return [cli] + list(BASE)',
])
def test_the_tripwire_finds_each_way_of_writing_one(source):
    """None of these calls the shared tail, so each would fail the test
    above."""
    assert _found_in(source) == [("build", None)]


@pytest.mark.parametrize("source", [
    'def build(cli): return [cli, "--version"]',
    'def build(cli): return [cli, "setup-token"]',
    'def build(client): return [client, "-p"]',
    'def build(claudette): return [claudette, "-p"]',
    'def build(serial): return ["adb", "-s", serial, "shell", "-p"]',
    'def build(cli):\n    cmd = [cli, "--version"]\n    other = []\n'
    '    other += ["-p"]',
])
def test_the_tripwire_leaves_out_what_starts_no_claude_print_run(source):
    assert _found_in(source) == []


def test_the_tripwire_takes_the_shared_tail_only_on_the_argv_itself():
    assert _found_in("""
        def build(cli):
            cmd = [cli, "-p"]
            _append_model_and_extra_flags(cmd, "glm")
    """) == [("build", "shared tail")]
    assert _found_in("""
        def build(cli):
            cmd = [cli]
            cmd += ["-p"]
            claude_analyzer._append_model_and_extra_flags(cmd)
    """) == [("build", "shared tail")]
    assert _found_in("""
        def build(cli):
            cmd = [cli, "-p"]
            other = []
            _append_model_and_extra_flags(other)
    """) == [("build", None)]
    assert _found_in("""
        def build(cli):
            return [cli, "-p", "--no-session-persistence"]
    """) == [("build", "written out")]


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


@pytest.mark.parametrize("backend", claude_analyzer.SUBSCRIPTION_BACKENDS)
@pytest.mark.parametrize("kind", ["photo", "leftover"])
def test_a_request_with_a_memo_scope_runs_once_with_the_flag(
        runs, monkeypatch, tmp_path, kind, backend):
    """The app's photo and leftover requests carry a memo scope since #119
    (the answer memo). The first one runs the CLI through the argv
    builders above (analyze_food_photo by way of _food_photo_run); the
    same request sent again gets the answer kept from that run and starts
    no CLI at all."""
    monkeypatch.setattr(claude_analyzer.tempfile, "tempdir", str(tmp_path))
    monkeypatch.delenv("CLAUDE_API_ANSWER_MEMO_SECONDS", raising=False)

    def send():
        if kind == "photo":
            return claude_analyzer.analyze_food_photo(
                JPEG, prompt="composed by the server",
                allow_file_fallback=False, backend=backend,
                raise_on_busy=True, memo_scope=("analyze_photo", "current"))
        return claude_analyzer.analyze_leftover_photo(
            JPEG, "leftover prompt", backend=backend, raise_on_busy=True,
            memo_scope=("analyze_leftover", "current"))

    first = send()
    again = send()

    assert first == again == GOOD
    (argv, _), = runs
    assert _shape(argv) == ("glm-vision" if backend == "glm" else "stream")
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

def _a_run_folder(folder):
    """Whether [folder] is the folder a photo run works in: CLI_RUNS_DIR/run,
    made anew for each run (#122; conftest moves CLI_RUNS_DIR into each
    test's tmp_path)."""
    return folder == Path(claude_analyzer.CLI_RUNS_DIR) / "run"


def _looking_run(seen, outcome):
    """subprocess.run for a run that reads the photo from a file: it notes
    the files of the run while it runs, then ends as [outcome] says."""

    def run(cmd, **kwargs):
        cwd = kwargs.get("cwd")
        seen["cwd"] = cwd
        seen["cwd_mode"] = stat.S_IMODE(os.stat(cwd).st_mode)
        prompt = kwargs["input"]  # on stdin, never in argv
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
    # The system's temporary directory, a folder of its own: conftest puts
    # the runs folder (CLI_RUNS_DIR) in tmp_path too.
    temp = tmp_path / "temp"
    temp.mkdir()
    monkeypatch.setattr(claude_analyzer.tempfile, "tempdir", str(temp))
    seen = {}
    monkeypatch.setattr(claude_analyzer.subprocess, "run",
                        _looking_run(seen, outcome))

    if kind == "photo":
        result = claude_analyzer.analyze_food_photo(JPEG, backend="glm")
    else:
        result = claude_analyzer.analyze_leftover_photo(
            JPEG, "leftover prompt", backend="glm")

    assert (result == GOOD) == (outcome in ("answers", "leaves-a-file"))
    # While the run ran: the photo in the run's own folder, which was the
    # run's working directory; only the server's user could open either.
    # #122 moved that folder from the system's temporary directory to the
    # runs folder (CLI_RUNS_DIR): npx starts the vision server in it, and
    # from a folder in /tmp it ran a package planted in /tmp/node_modules.
    folder = Path(seen["cwd"])
    assert _a_run_folder(folder)
    assert seen["cwd_mode"] == 0o700
    assert Path(seen["photo"]).parent == folder
    assert seen["photo_mode"] == 0o600
    assert seen["photo_bytes"] == JPEG
    # The MCP config holds the plan key: also 0600, and not in that
    # folder: in the system's temporary directory, as before.
    assert Path(seen["config"]).parent == temp
    assert seen["config_mode"] == 0o600
    # After it, however it ended: nothing of it is left, in either place.
    assert list(temp.iterdir()) == []
    assert list(Path(claude_analyzer.CLI_RUNS_DIR).iterdir()) == []


@pytest.mark.parametrize("outcome", ["answers", "cli-error", "timeout",
                                     "cannot-start"])
def test_the_read_file_copy_of_the_photo_is_private_and_gone_after_the_run(
        runs, monkeypatch, tmp_path, outcome):
    """Telegram and /upload photos only (an app request never takes this
    path): the file sits in the run's own folder, which is the run's
    working directory. Until #122 both were the system's temporary
    directory itself, where another local user could plant files for
    this run, the one with the Read tool."""
    temp = tmp_path / "temp"
    temp.mkdir()
    monkeypatch.setattr(claude_analyzer.tempfile, "tempdir", str(temp))
    monkeypatch.setenv("CLAUDE_ANALYZER_DISPATCH", "file")
    seen = {}
    monkeypatch.setattr(claude_analyzer.subprocess, "run",
                        _looking_run(seen, outcome))

    result = claude_analyzer.analyze_food_photo(JPEG)

    assert (result == GOOD) == (outcome == "answers")
    assert _a_run_folder(Path(seen["cwd"]))
    assert seen["cwd_mode"] == 0o700
    assert Path(seen["photo"]).parent == Path(seen["cwd"])
    assert seen["photo_mode"] == 0o600
    assert seen["photo_bytes"] == JPEG
    assert list(temp.iterdir()) == []
    assert list(Path(claude_analyzer.CLI_RUNS_DIR).iterdir()) == []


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


def test_the_env_example_says_the_flag_takes_no_value(monkeypatch):
    """Only the bare flag is a copy that _extra_flags drops. With a value
    it is passed on as written, and the CLI refuses it: claude 2.1.233
    exits 1 with `error: unknown option '--no-session-persistence=true'`
    (checked offline on 2026-11-28, as in NO_SESSION_FLAG's comment).
    .env.example says so."""
    monkeypatch.setenv("CLAUDE_ANALYZER_EXTRA_FLAGS", f"{FLAG}=true")
    assert claude_analyzer._extra_flags() == [f"{FLAG}=true"]
    assert ('The flag takes no value: %s=true is not a form the CLI accepts '
            '("unknown option"), so such a copy is not dropped and fails '
            'every run.' % FLAG) in _env_example()


def test_the_deploy_guide_quotes_the_line_a_cli_without_the_flag_leaves(
        client, runs, caplog):
    """The deploy guide tells the owner what an older CLI that does not
    know the flag does: the journal line, and the app's 503 that keeps
    the photo for later (no model answered it). Both as the code has
    them."""
    unknown = "error: unknown option '%s'" % FLAG
    runs.answers = [(1, "", unknown)]

    with caplog.at_level(logging.WARNING, logger="claude_analyzer"):
        resp = client.http.post("/api/analyze_photo",
                                headers={"X-API-Key": "secret-key"},
                                json={"image_b64": B64})

    assert resp.status_code == 503
    assert resp.get_json() == {"error": "claude_unavailable",
                               "reason": "the Claude CLI exited 1",
                               "retry": "later"}
    line = "Claude CLI exited 1: " + unknown
    assert line in [r.getMessage() for r in caplog.records]
    guide = _flat("docs", "SERVER_DEPLOY.md")
    assert "`%s`" % line in guide
    assert ("the app gets `503` with `retry: \"later\"` and keeps the "
            "photo") in guide


def test_the_guides_state_the_modes_of_the_photo_copy():
    """The modes and the folder the two tests above find are the ones
    SERVER.md and the deploy guide give. #122 moved the folder: the GLM
    photo's was a new one in the system's temporary directory and the
    Read-file photo sat in that directory itself; both now sit in the
    photo, leftover and text runs' folder under CLI_RUNS_DIR."""
    server = _flat("docs", "SERVER.md")
    assert "Python's `tempfile` makes each such file with mode 600" in server
    assert ("in the run's working folder, `~/CalorieTracker/logs/cli_runs/"
            "run/` (mode 700)") in server
    deploy = _flat("docs", "SERVER_DEPLOY.md")
    assert ("a mode-600 file in the run's working folder, "
            "`~/CalorieTracker/logs/cli_runs/run/` (mode 700), which goes "
            "with everything in it when the run ends however it ended") \
        in deploy
