"""The CI workflows run pinned code only.

Every action is pinned to a full commit, not a tag that can be moved; one
action runs the same commit in every workflow; and the three workflows
name one Flutter version, which RELEASING.md § 10 says to move together
(review 2026-11-12, C51: the Tests workflow still ran checkout@v4 and
setup-python@v5).

They also run once per change: on its pull request and again on main, not
on every push of a working branch as well.
"""
import re
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent.parent
WORKFLOWS = sorted((ROOT / ".github" / "workflows").glob("*.yml"))
USES = re.compile(r"^\s*(?:-\s+)?uses:\s*([^@\s]+)@(\S+)[ \t]*(#.*)?$", re.M)
FLUTTER = re.compile(r'(?:FLUTTER_VERSION|flutter-version):\s*"([^"]+)"')


def _uses():
    for workflow in WORKFLOWS:
        for match in USES.finditer(workflow.read_text()):
            yield workflow.name, match.group(1), match.group(2), match.group(3)


def test_the_workflows_are_all_read():
    names = {w.name for w in WORKFLOWS}
    assert {"mobile-build.yml", "release.yml", "python-tests.yml"} <= names
    assert sum(1 for _ in _uses()) >= 10


def _triggers(name):
    """The `on:` block as {event: {filter: [values]}}."""
    text = (ROOT / ".github" / "workflows" / name).read_text()
    inline = re.search(r"^on:[ \t]*\[(.*)\]", text, re.M)
    if inline:
        return {event.strip(): {} for event in inline.group(1).split(",")}
    block = re.search(r"^on:[ \t]*\n((?:[ \t]+.*\n|\n)*)", text, re.M).group(1)
    events, event, key = {}, None, None
    for line in block.splitlines():
        word = line.split(" #")[0].strip()
        if not word or word.startswith("#"):
            continue
        indent = len(line) - len(line.lstrip())
        if indent == 2:
            event = events.setdefault(word.rstrip(":"), {})
        elif indent == 4:
            key = event.setdefault(word.split(":")[0], [])
        elif word.startswith("- "):
            key.append(word[2:].strip("'\""))
    return events


@pytest.mark.parametrize("name", ["python-tests.yml", "mobile-build.yml"])
def test_a_change_is_checked_on_its_pull_request_and_on_main_only(name):
    # A push run beside the pull request's did everything twice for each
    # commit, and the second iPhone build waited for one of GitHub's Macs.
    on = _triggers(name)
    assert set(on) == {"pull_request", "push"}
    assert "branches" not in on["pull_request"], "any base branch"
    assert on["push"].get("branches") == ["main"]
    assert "tags" not in on["push"], "a tag starts release.yml alone"


def test_a_version_tag_still_starts_the_release():
    assert _triggers("release.yml")["push"] == {"tags": ["v*"]}


def test_every_action_is_pinned_to_a_commit_with_its_version_beside_it():
    loose = ["%s: %s@%s" % (name, action, ref)
             for name, action, ref, note in _uses()
             if not re.fullmatch(r"[0-9a-f]{40}", ref)
             or not re.match(r"#\s*v\d", note or "")]
    assert loose == []


def test_each_action_runs_the_same_commit_in_every_workflow():
    refs = {}
    for name, action, ref, _ in _uses():
        refs.setdefault(action, {}).setdefault(ref, []).append(name)
    assert {a: r for a, r in refs.items() if len(r) > 1} == {}


def test_the_three_workflows_name_one_flutter_version():
    versions = {}
    for workflow in WORKFLOWS:
        for version in FLUTTER.findall(workflow.read_text()):
            versions.setdefault(version, set()).add(workflow.name)
    assert len(versions) == 1, versions
    (named_by,) = versions.values()
    assert named_by == {"mobile-build.yml", "release.yml", "python-tests.yml"}
