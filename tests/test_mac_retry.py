"""A job GitHub had no Mac for is started again, and no other job is.

GitHub cancels a job that waited 15 minutes for a machine, and the commit
gets a red cross although nothing was checked. .github/workflows/mac-retry.yml
starts such a job again. Its script runs here against a stand-in for `gh`,
because a workflow_run workflow works on main only and cannot be tried on a
pull request.
"""
import json
import os
import re
import shutil
import stat
import subprocess
import sys
import textwrap
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent.parent
WORKFLOWS = ROOT / ".github" / "workflows"
RETRY = (WORKFLOWS / "mac-retry.yml").read_text(encoding="utf-8")
BASH = shutil.which("bash")
JQ = shutil.which("jq")

runs_the_script = pytest.mark.skipif(
    BASH is None or JQ is None, reason="bash or jq is not available")

# What GitHub writes on a job, word for word.
NO_MACHINE = [
    "The job was not acquired by Runner of type hosted even after multiple "
    "attempts",
    "Due to capacity constraints, jobs targeting macOS arm64 runners may "
    "experience longer queue times."]
STOPPED = ["The run was canceled by @someone."]

RUN = 700
RUN_URL = "https://github.com/o/r/actions/runs/700"

# `gh api <path>`: the answer of that path through the caller's own --jq
# filter. Every call goes to a log, without the filter.
GH = """#!%s
import json, os, subprocess, sys
args = sys.argv[1:]
assert args[0] == "api"
query = None
if "--jq" in args:
    at = args.index("--jq")
    query = args[at + 1]
    del args[at:at + 2]
with open(os.environ["STAND_IN_LOG"], "a") as log:
    log.write("gh " + " ".join(args) + "\\n")
path = next(a for a in args if a.startswith("repos/")).split("?")[0]
answers = json.load(open(os.environ["STAND_IN_ANSWERS"]))
if path not in answers:
    sys.exit("HTTP 404: " + path)
if query is not None:
    sys.exit(subprocess.run(["jq", "-r", query], text=True,
                            input=json.dumps(answers[path])).returncode)
print(json.dumps(answers[path]))
""" % sys.executable

SLEEP = '#!/bin/sh\necho "sleep $*" >> "$STAND_IN_LOG"\n'


def job(number, conclusion, steps=0):
    return {"id": number, "conclusion": conclusion, "steps": [{}] * steps}


def script():
    block = re.search(r"^        run: \|\n((?: {10}.*\n|\n)+)", RETRY, re.M)
    return textwrap.dedent(block.group(1))


def limit():
    return int(re.search(r"MAX_ATTEMPTS: (\d+)", RETRY).group(1))


def retry(tmp_path, jobs, notes, attempt=1, event="push", newest=RUN,
          newest_attempt=None, open_pulls=1, without=()):
    """The calls the script made, how it ended, and its page on GitHub."""
    repo = "repos/o/r/"
    answers = {
        f"{repo}actions/runs/{RUN}/jobs": {"jobs": jobs},
        f"{repo}actions/workflows/55/runs": {"workflow_runs": [
            {"id": newest, "run_attempt": newest_attempt or attempt}]},
        f"{repo}pulls": [{"number": 9}] * open_pulls,
    }
    for number, texts in notes.items():
        answers[f"{repo}check-runs/{number}/annotations"] = [
            {"message": text} for text in texts]
    for one in jobs:
        answers[f"{repo}actions/jobs/{one['id']}/rerun"] = {}
    for path in without:
        del answers[repo + path]
    (tmp_path / "answers.json").write_text(json.dumps(answers))
    bin_dir = tmp_path / "bin"
    bin_dir.mkdir()
    for name, text in (("gh", GH), ("sleep", SLEEP)):
        tool = bin_dir / name
        tool.write_text(text)
        tool.chmod(tool.stat().st_mode | stat.S_IXUSR)
    log, page = tmp_path / "calls.log", tmp_path / "summary.md"
    log.touch()
    page.touch()
    done = subprocess.run(
        [BASH, "-c", script()], capture_output=True, text=True, timeout=60,
        env={"PATH": f"{bin_dir}{os.pathsep}{os.environ['PATH']}",
             "HOME": str(tmp_path), "GH_TOKEN": "x",
             "GITHUB_REPOSITORY": "o/r", "GITHUB_STEP_SUMMARY": str(page),
             "RUN_ID": str(RUN), "RUN_URL": RUN_URL, "WORKFLOW_ID": "55",
             "EVENT": event, "OWNER": "someone", "BRANCH": "feat/a b",
             "ATTEMPT": str(attempt), "MAX_ATTEMPTS": str(limit()),
             "STAND_IN_ANSWERS": str(tmp_path / "answers.json"),
             "STAND_IN_LOG": str(log)})
    return log.read_text().splitlines(), done, page.read_text()


def started(calls):
    return [call.split("/")[-2] for call in calls if "-X POST" in call]


@runs_the_script
def test_a_job_no_machine_took_is_started_again(tmp_path):
    calls, done, page = retry(
        tmp_path, [job(11, "cancelled"), job(12, "success", steps=9)],
        {11: NO_MACHINE})
    assert done.returncode == 0, done.stderr
    assert calls[-1] == "gh api -X POST repos/o/r/actions/jobs/11/rerun"
    assert started(calls) == ["11"]
    assert "sleep 1m" in calls
    assert not any("pulls" in call for call in calls), "a push has none"
    assert f"Attempt 2 of {limit()} has started" in page


@runs_the_script
@pytest.mark.parametrize("jobs, notes", [
    # It failed on its machine.
    ([job(11, "failure", steps=9)], {11: ["Process completed with exit code 1."]}),
    # A person, or a newer commit, stopped it before a machine came.
    ([job(11, "cancelled")], {11: STOPPED}),
    # The same, while it ran.
    ([job(11, "cancelled", steps=4)], {11: STOPPED}),
    # A machine was lost half way: it ran, so its result is for a person.
    ([job(11, "cancelled", steps=4)], {11: NO_MACHINE}),
    ([job(11, "timed_out", steps=9), job(12, "skipped")], {11: []}),
])
def test_any_other_job_keeps_its_result(tmp_path, jobs, notes):
    calls, done, page = retry(tmp_path, jobs, notes)
    assert done.returncode == 0, done.stderr
    assert started(calls) == []
    assert not any(call.startswith("sleep") for call in calls), "nor a wait"
    assert "Its result stands" in page


@runs_the_script
def test_a_failed_job_beside_it_is_not_started_again(tmp_path):
    # `gh run rerun --failed` would take both, and a test that fails now and
    # then could turn green that way.
    calls, done, _ = retry(
        tmp_path, [job(12, "failure", steps=9), job(11, "cancelled")],
        {11: NO_MACHINE, 12: ["Process completed with exit code 1."]})
    assert done.returncode == 0, done.stderr
    assert started(calls) == ["11"]


@runs_the_script
def test_the_waits_grow_and_fit_into_the_job(tmp_path):
    waits = []
    for attempt in range(1, limit()):
        folder = tmp_path / str(attempt)
        folder.mkdir()
        calls, done, _ = retry(folder, [job(11, "cancelled")],
                               {11: NO_MACHINE}, attempt=attempt)
        assert done.returncode == 0, done.stderr
        assert started(calls) == ["11"]
        waits += [int(re.fullmatch(r"sleep (\d+)m", call).group(1))
                  for call in calls if call.startswith("sleep")]
    assert waits == [1, 20, 40, 60, 80]
    allowed = int(re.search(r"timeout-minutes: (\d+)", RETRY).group(1))
    assert max(waits) + 10 <= allowed


@runs_the_script
def test_after_the_last_attempt_it_says_that_nothing_was_checked(tmp_path):
    calls, done, page = retry(tmp_path, [job(11, "cancelled")],
                              {11: NO_MACHINE}, attempt=limit())
    assert done.returncode == 0, done.stderr
    assert started(calls) == []
    assert not any(call.startswith("sleep") for call in calls)
    assert "nothing was checked" in page and "Re-run failed jobs" in page
    assert "::warning" in done.stdout


@runs_the_script
@pytest.mark.parametrize("change, words", [
    # Starting the old run again would stop the new one: one run per branch.
    ({"newest": RUN + 1}, "newer run"),
    ({"newest_attempt": 2}, "newer run or attempt"),
    ({"event": "pull_request", "open_pulls": 0}, "merged or closed"),
])
def test_a_run_that_no_longer_matters_is_left_alone(tmp_path, change, words):
    calls, done, page = retry(tmp_path, [job(11, "cancelled")],
                              {11: NO_MACHINE}, **change)
    assert done.returncode == 0, done.stderr
    assert started(calls) == []
    assert words in page


@runs_the_script
def test_an_open_pull_request_gets_its_job_again(tmp_path):
    calls, done, _ = retry(tmp_path, [job(11, "cancelled")], {11: NO_MACHINE},
                           event="pull_request")
    assert done.returncode == 0, done.stderr
    assert started(calls) == ["11"]
    # The branch of that person, with its space: not a word of its own.
    assert any("head=someone:feat/a b" in call for call in calls)


@runs_the_script
@pytest.mark.parametrize("path", [
    f"actions/runs/{RUN}/jobs", "check-runs/11/annotations",
    "actions/workflows/55/runs", "actions/jobs/11/rerun"])
def test_it_fails_when_github_does_not_answer(tmp_path, path):
    calls, done, page = retry(tmp_path, [job(11, "cancelled")],
                              {11: NO_MACHINE}, without=[path])
    assert done.returncode != 0
    assert "has started" not in page


def _code(text):
    """The workflow without its comments."""
    return re.sub(r"(?m)^\s*#.*$|(?<=\s)#\s.*$", "", text)


def test_it_runs_nothing_of_the_run_it_looks_at():
    # workflow_run has a token that may write, for a fork's pull request too.
    code = _code(RETRY)
    assert "uses:" not in code
    assert "${{" not in script(), "a branch name could be a command"
    assert re.search(r"^permissions: \{\}$", code, re.M)
    granted = re.search(r"^    permissions:\n((?: {6}.*\n)+)", code, re.M)
    assert sorted(granted.group(1).split("\n")[:-1]) == [
        "      actions: write ", "      checks: read ",
        "      pull-requests: read "]


def test_it_watches_every_workflow_with_a_mac_job_except_the_release():
    watched = re.search(r"workflows:\n((?:\s+- .*\n)+)", RETRY).group(1)
    watched = {line.strip()[2:] for line in watched.splitlines()}
    with_a_mac = {}
    for workflow in WORKFLOWS.glob("*.yml"):
        code = _code(workflow.read_text(encoding="utf-8"))
        if re.search(r"runs-on:.*macos", code):
            name = re.search(r"^name: (.*)$", code, re.M).group(1)
            with_a_mac[name] = code
    # The release's Mac job sends the app to Apple: a person starts it again.
    del with_a_mac["Release"]
    assert watched == set(with_a_mac)

    # Every second attempt asks for the Intel Mac.
    even = ", ".join('"%d"' % n for n in range(2, limit() + 1, 2))
    for name, code in with_a_mac.items():
        machines = re.findall(r"runs-on: (.*macos.*)$", code, re.M)
        assert machines == [
            "${{ contains(fromJSON('[%s]'), github.run_attempt) "
            "&& 'macos-26-intel' || 'macos-26' }}" % even], name
