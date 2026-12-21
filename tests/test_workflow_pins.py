"""The CI workflows run pinned code only.

Every action is pinned to a full commit, not a tag that can be moved; one
action runs the same commit in every workflow; and the three workflows
name one Flutter version, which RELEASING.md § 10 says to move together
(review 2026-11-12, C51: the Tests workflow still ran checkout@v4 and
setup-python@v5).
"""
import re
from pathlib import Path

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


def test_the_flutter_version_refuses_the_forged_https_certificates():
    # Below 3.47.8 an Android build trusts certificates made with the
    # compromised eMudhra keys (GHSA-frr6-h895-5pxp), so someone on the same
    # network could read the AI key and the photos.
    versions = {v for w in WORKFLOWS for v in FLUTTER.findall(w.read_text())}
    assert versions
    old = [v for v in versions
           if tuple(int(n) for n in v.split(".")) < (3, 47, 8)]
    assert old == []
