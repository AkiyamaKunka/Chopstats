"""A Mac job is left out on main only when its pull request proved it already.

.github/workflows/passed-before.yml decides that on a push, for the two
workflows with a Mac job. A wrong yes would leave code on main unchecked, so
its script runs here in a real repository, against a stand-in for `gh`, and
everything but the one clear case has to be a no.
"""
import json
import os
import re
import shutil
import stat
import subprocess
from pathlib import Path

import pytest

from gh_fake import GH, run_block

ROOT = Path(__file__).resolve().parent.parent
WORKFLOWS = ROOT / ".github" / "workflows"
ASKED = (WORKFLOWS / "passed-before.yml").read_text(encoding="utf-8")
BASH, JQ, GIT = (shutil.which(name) for name in ("bash", "jq", "git"))

runs_the_script = pytest.mark.skipif(
    None in (BASH, JQ, GIT), reason="bash, jq or git is not available")

APP = "app/lib/main.dart"
MINE = ".github/workflows/mac.yml"
SERVER = "server.py"
NOWHERE = "0" * 40


def git(folder, *args):
    return subprocess.run(
        [GIT, "-c", "user.name=t", "-c", "user.email=t@example.invalid",
         "-c", "commit.gpgsign=false", "-c", "init.defaultBranch=main",
         *args], cwd=folder, check=True, capture_output=True,
        text=True).stdout.strip()


def commit(folder, path, text):
    file = folder / path
    file.parent.mkdir(parents=True, exist_ok=True)
    file.write_text(text)
    git(folder, "add", "-A")
    git(folder, "commit", "-q", "-m", path)


def merged(tmp_path, pull=(APP,), meanwhile=(), rebase=False):
    """A pull request on main, as the checkout of the push sees it."""
    origin = tmp_path / "origin"
    origin.mkdir()
    git(origin, "init", "-q")
    git(origin, "config", "uploadpack.allowAnySHA1InWant", "true")
    for path in (APP, MINE, SERVER):
        commit(origin, path, "old\n")
    git(origin, "switch", "-q", "-c", "pull")
    for path in pull:
        commit(origin, path, "new\n")
    head = git(origin, "rev-parse", "HEAD")
    git(origin, "switch", "-q", "main")
    for path in meanwhile:
        # Beside the pull request's files, so that the merge has no conflict.
        commit(origin, path + ".2", "meanwhile\n")
    before = git(origin, "rev-parse", "HEAD")
    if rebase:
        git(origin, "cherry-pick", "main..pull")
    else:
        git(origin, "merge", "-q", "--no-ff", "-m", "merge", "pull")
    checkout = tmp_path / "checkout"
    git(tmp_path, "clone", "-q", "--depth=1", origin.as_uri(), str(checkout))
    return {"checkout": checkout, "head": head, "before": before,
            "sha": git(origin, "rev-parse", "HEAD")}


def ran(conclusion):
    return {"conclusion": conclusion}


def ask(tmp_path, push, runs=(ran("success"),), pulls=None, without=(),
        before=None):
    """The answer, GitHub's page, and the calls the script made."""
    repo = "repos/o/r/"
    if pulls is None:
        pulls = [pull(push)]
    answers = {
        f"{repo}commits/{push['sha']}/pulls": pulls,
        f"{repo}commits/{push['head']}/check-runs": {"check_runs": list(runs)},
    }
    for path in without:
        del answers[repo + path.format(**push)]
    (tmp_path / "answers.json").write_text(json.dumps(answers))
    bin_dir = tmp_path / "bin"
    bin_dir.mkdir()
    tool = bin_dir / "gh"
    tool.write_text(GH)
    tool.chmod(tool.stat().st_mode | stat.S_IXUSR)
    log, page, output = (tmp_path / n for n in ("calls", "page", "output"))
    for file in (log, page, output):
        file.touch()
    done = subprocess.run(
        [BASH, "-c", run_block(ASKED)], cwd=push["checkout"],
        capture_output=True, text=True, timeout=60,
        env={"PATH": f"{bin_dir}{os.pathsep}{os.environ['PATH']}",
             "HOME": str(tmp_path), "GH_TOKEN": "x",
             "GITHUB_REPOSITORY": "o/r", "GITHUB_SHA": push["sha"],
             "GITHUB_STEP_SUMMARY": str(page), "GITHUB_OUTPUT": str(output),
             "BEFORE": before or push["before"],
             "JOB": "iOS (unsigned, both targets)", "READS": "app",
             "WORKFLOW": MINE,
             "STAND_IN_ANSWERS": str(tmp_path / "answers.json"),
             "STAND_IN_LOG": str(log)})
    assert done.returncode == 0, "it never fails a push: " + done.stderr
    return output.read_text(), page.read_text(), log.read_text().splitlines()


def pull(push, **change):
    return {"number": 9, "merged_at": "2026-12-27T19:51:16Z",
            "merge_commit_sha": push["sha"], "head": {"sha": push["head"]},
            **change}


@runs_the_script
@pytest.mark.parametrize("rebase", [False, True])
@pytest.mark.parametrize("pulled, meanwhile", [
    ([APP], []),
    # The server is none of the job's files.
    ([APP, SERVER], []),
    ([APP], [SERVER]),
])
def test_the_same_files_that_passed_are_not_checked_again(
        tmp_path, rebase, pulled, meanwhile):
    push = merged(tmp_path, pulled, meanwhile, rebase)
    answer, page, calls = ask(tmp_path, push)
    assert answer == "same=yes\n"
    assert "passed in pull request 9" in page
    # The name as it is, with its spaces: one value of one field.
    assert any("'check_name=iOS (unsigned, both targets)'" in c for c in calls)


@runs_the_script
@pytest.mark.parametrize("pulled, meanwhile, words", [
    # main got something in between, which no Mac has seen together with this.
    ([APP], [APP], "not the same as in pull request 9"),
    ([APP], [MINE], "not the same as in pull request 9"),
    # A new Flutter version, say: main stores its cache for everyone.
    ([APP, MINE], [], "this push changes " + MINE),
])
def test_other_files_are_checked(tmp_path, pulled, meanwhile, words):
    if MINE in meanwhile:
        # The workflow itself, not a file beside it.
        push = merged(tmp_path, pulled)
        origin = tmp_path / "origin"
        git(origin, "reset", "-q", "--hard", push["before"])
        commit(origin, MINE, "meanwhile\n")
        push["before"] = git(origin, "rev-parse", "HEAD")
        git(origin, "merge", "-q", "--no-ff", "-m", "merge", "pull")
        push["sha"] = git(origin, "rev-parse", "HEAD")
        shutil.rmtree(push["checkout"])
        git(tmp_path, "clone", "-q", "--depth=1", origin.as_uri(),
            str(push["checkout"]))
    else:
        push = merged(tmp_path, pulled, meanwhile)
    answer, page, _ = ask(tmp_path, push)
    assert answer == "same=no\n"
    assert words in page


@runs_the_script
@pytest.mark.parametrize("runs, words", [
    ([], "no run"),
    ([ran(None)], "open"),
    ([ran("failure")], "failure"),
    ([ran("cancelled")], "cancelled"),
    ([ran("skipped")], "skipped"),
    # It passes now and then: a person should see that.
    ([ran("success"), ran("failure")], "failure success"),
    ([ran("success"), ran(None)], "open success"),
])
def test_a_job_that_did_not_pass_runs(tmp_path, runs, words):
    answer, page, _ = ask(tmp_path, merged(tmp_path), runs)
    assert answer == "same=no\n"
    assert f"has not passed in pull request 9 ({words})" in page


@runs_the_script
@pytest.mark.parametrize("change", [
    None,
    {"merged_at": None},
    {"merge_commit_sha": "1" * 40},
    {"merge_commit_sha": None},
])
def test_a_commit_that_is_no_merge_is_checked(tmp_path, change):
    push = merged(tmp_path)
    pulls = [] if change is None else [pull(push, **change)]
    answer, page, _ = ask(tmp_path, push, pulls=pulls)
    assert answer == "same=no\n"
    assert "not the merge of a pull request" in page


@runs_the_script
def test_another_pull_request_with_the_commit_does_not_count(tmp_path):
    push = merged(tmp_path)
    other = pull(push, number=8, merge_commit_sha="1" * 40,
                 head={"sha": "2" * 40})
    answer, page, _ = ask(tmp_path, push, pulls=[other, pull(push)])
    assert answer == "same=yes\n"
    assert "pull request 9" in page


@runs_the_script
@pytest.mark.parametrize("path", ["commits/{sha}/pulls",
                                  "commits/{head}/check-runs"])
def test_no_answer_from_github_is_a_no(tmp_path, path):
    answer, page, _ = ask(tmp_path, merged(tmp_path), without=[path])
    assert answer == "same=no\n"
    assert "GitHub did not say" in page


@runs_the_script
def test_files_it_cannot_read_are_a_no(tmp_path):
    # The first push of a branch has no commit before it.
    answer, page, _ = ask(tmp_path, merged(tmp_path), before=NOWHERE)
    assert answer == "same=no\n"
    assert "could not be read" in page


def _code(text):
    """The workflow without its comments."""
    return re.sub(r"(?m)^\s*#.*$|(?<=\s)#\s.*$", "", text)


def test_it_reads_only_and_takes_no_word_as_a_command():
    code = _code(ASKED)
    assert "${{" not in run_block(ASKED)
    assert re.search(r"^permissions: \{\}$", code, re.M)
    assert ": write" not in code


def test_every_mac_job_of_a_push_asks_with_its_own_name_and_files():
    asks = {}
    for workflow in sorted(WORKFLOWS.glob("*.yml")):
        code = _code(workflow.read_text(encoding="utf-8"))
        jobs = re.split(r"(?m)^  (?=[\w-]+:$)", code.split("\njobs:\n")[-1])
        mac = [j for j in jobs if re.search(r"runs-on:.*macos", j)]
        # A release is built from its tag, whatever ran before.
        if not mac or workflow.name == "release.yml":
            assert "passed-before.yml" not in code, workflow.name
            continue
        (job,) = mac
        (question,) = [j for j in jobs if "uses: ./.github/workflows/" in j]
        assert question.startswith("passed-before:\n")
        assert "    if: github.event_name == 'push'\n" in question
        given = dict(re.findall(r"^      (job|reads|workflow): (.*\S)",
                                question, re.M))
        key = job.split(":")[0]
        name = re.search(r"^    name: (.*\S)", job, re.M)
        assert given["job"] == (name.group(1) if name else key)
        assert given["workflow"] == f".github/workflows/{workflow.name}"
        # A path that is not there is the same everywhere: always a yes.
        assert all((ROOT / path).exists() for path in given["reads"].split())
        assert "    needs: passed-before\n" in job
        assert ("    if: ${{ !cancelled() && "
                "needs.passed-before.outputs.same != 'yes' }}\n") in job
        asks[workflow.name] = given["reads"]
    # What starts the workflow in app/ is part of app/.
    assert asks == {"layout-tests.yml": "app", "mobile-build.yml": "app"}
