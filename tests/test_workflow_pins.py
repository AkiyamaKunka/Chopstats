"""The CI workflows run pinned code only.

Every action is pinned to a full commit, not a tag that can be moved; one
action runs the same commit in every workflow; and the four workflows with
Flutter name one version, which RELEASING.md § 10 says to move together
(review 2026-11-12, C51: the Tests workflow still ran checkout@v4 and
setup-python@v5). The app's packages are the versions pubspec.lock names,
and the Gradle download is checked against its checksum.

They also run once per change: on its pull request and again on main, not
on every push of a working branch as well. The tests run on the push of a
release or hotfix branch too, because its own commit can be tagged.

GitHub does not always have a Mac, so only a change to the app asks for one:
the builds and the layout tests start when a file they read has changed.

The app's suite runs in parts side by side, and once more on a Mac for the
tests that measure with the iPhone's fonts: no file may fall between them.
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
    assert {"mobile-build.yml", "release.yml", "python-tests.yml",
            "layout-tests.yml", "mac-retry.yml"} <= names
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


# What the two app builds read: app/, without its tests and store pages, and
# the one script their job runs.
BUILT = ["app/**", "scripts/android_permissions.sh",
         ".github/workflows/mobile-build.yml", "!**.md", "!app/test/**",
         "!app/test_driver/**", "!app/test_live/**",
         "!app/integration_test/**", "!app/android/store/**",
         "!app/android/whatsnew/**", "!app/ios/store/**"]

# What the layout tests read: the app's Dart code and its tests.
MEASURED = ["app/**", ".github/workflows/layout-tests.yml", "!**.md",
            "!app/android/**", "!app/ios/**"]

# The branches a release can be tagged on. release.yml runs no tests, and a
# pull request's run tests the branch merged into its base, not the commit
# that gets the tag.
TAGGED = ["main", "release/**", "hotfix/**"]

# The whole `on:` block of the workflows that check a change. A push run
# beside the pull request's does everything twice for each commit, and the
# second iPhone build waits for one of GitHub's Macs, so a working branch has
# no push run. The mobile build needs none on a release or hotfix branch
# either, because release.yml builds both apps from the tag.
CHECKS = {
    "python-tests.yml": {
        "pull_request": {},
        "push": {"branches": TAGGED},
    },
    "layout-tests.yml": {
        "pull_request": {"paths": MEASURED},
        "push": {"branches": TAGGED, "paths": MEASURED},
    },
    "mobile-build.yml": {
        "pull_request": {"paths": BUILT},
        "push": {"branches": ["main"], "paths": BUILT},
    },
}


@pytest.mark.parametrize("name", sorted(CHECKS))
def test_a_workflow_that_checks_a_change_starts_on_these_events_only(name):
    assert _triggers(name) == CHECKS[name]


def test_a_workflow_with_a_path_list_names_the_scripts_it_runs():
    # A path the list lacks starts nothing: a change to that script would
    # reach main without the job that uses it.
    for name, events in CHECKS.items():
        text = (ROOT / ".github" / "workflows" / name).read_text(
            encoding="utf-8")
        code = re.sub(r"(?<!\S)#.*", "", text.split("\njobs:\n")[1])
        scripts = set(re.findall(r"\bscripts/[\w.]+", code))
        paths = events["pull_request"].get("paths")
        if paths is not None:
            assert scripts <= set(paths), name


def test_a_red_tests_check_is_never_a_missing_mac():
    # Its jobs run on Linux only; the two workflows with a Mac job are
    # started again by mac-retry.yml when GitHub had no Mac for them.
    machines = re.findall(r"^ +runs-on: (.*)$", _tests_workflow(), re.M)
    assert machines and all(m.startswith("ubuntu-") for m in machines)


def test_every_branch_a_release_may_run_from_is_tested_on_its_push():
    # RELEASING.md § 6.3 lists those branches, for GitHub's settings page.
    guide = (ROOT / "docs" / "RELEASING.md").read_text(encoding="utf-8")
    listed = re.search(r"\*Deployment branches and tags\* = selected: "
                       r"(.*?) and tags", " ".join(guide.split())).group(1)
    for workflow in ("python-tests.yml", "layout-tests.yml"):
        pushed = _triggers(workflow)["push"]["branches"]
        assert ({n.split("/")[0] for n in re.findall(r"`([^`]+)`", listed)}
                == {n.split("/")[0] for n in pushed}), workflow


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


def test_every_job_with_flutter_first_installs_the_versions_in_the_lockfile():
    # Plain `flutter pub get` picks other versions when pubspec.lock no
    # longer fits, rewrites it on the runner and succeeds. `flutter build`,
    # `test` and `analyze` run that plain form by themselves, and after one
    # of them --enforce-lockfile accepts the rewritten file. So this command
    # comes first in each job, and no job installs packages another way.
    command = r"\b(?:flutter|dart) "
    for workflow in WORKFLOWS:
        code = re.sub(r"(?<!\S)#.*", "", workflow.read_text(encoding="utf-8"))
        _, *jobs = code.split("uses: subosito/flutter-action@")
        first = [re.search(command + r".*\S", job) for job in jobs]
        assert [match and match.group(0) for match in first] == [
            "flutter pub get --enforce-lockfile"] * len(jobs), workflow.name
        installs = re.findall(command + r"(?:pub|packages)\b", code)
        assert len(installs) == len(jobs), workflow.name


def test_the_gradle_download_is_checked_against_its_checksum():
    # Gradle's wrapper compares the two before it unpacks a download, and
    # stops the build when they differ. A new Gradle version needs its own
    # value from https://gradle.org/release-checksums/.
    wrapper = ROOT / "app/android/gradle/wrapper/gradle-wrapper.properties"
    assert re.search(r"^distributionSha256Sum=[0-9a-f]{64}$",
                     wrapper.read_text(), re.M)


def test_the_gradle_cache_is_made_anew_when_its_downloads_change():
    # A cache found under its key is never saved again. Without the lockfile
    # in the key, eleven plugin updates left it without what they need: each
    # build fetched that from Maven Central, and five in two hours failed
    # with 429 "Too Many Requests" (2026-12-22).
    lists = {}
    for workflow in WORKFLOWS:
        text = workflow.read_text(encoding="utf-8")
        for java in text.split("uses: actions/setup-java@")[1:]:
            step = re.split(r"\n\s*\n", java)[0]
            named = re.search(r"cache-dependency-path: \|\n((?: +\S+\n?)+)",
                              step)
            lists[workflow.name] = named and named.group(1).split()
    assert set(lists) == {"mobile-build.yml", "release.yml"}
    # One list, or a release would not find the cache main has filled.
    assert lists["mobile-build.yml"] == lists["release.yml"]
    # The plugins' versions, and Flutter's.
    assert {"app/pubspec.lock", ".github/workflows/mobile-build.yml"} <= set(
        lists["release.yml"])
    # setup-java stops the job when none of the files is there.
    for pattern in lists["release.yml"]:
        assert any(ROOT.glob(pattern)), pattern


def test_the_workflows_name_one_flutter_version():
    versions = {}
    for workflow in WORKFLOWS:
        for version in FLUTTER.findall(workflow.read_text()):
            versions.setdefault(version, set()).add(workflow.name)
    assert len(versions) == 1, versions
    (named_by,) = versions.values()
    assert named_by == {"mobile-build.yml", "release.yml", "python-tests.yml",
                        "layout-tests.yml"}


def test_the_flutter_version_refuses_the_forged_https_certificates():
    # Below 3.47.8 an Android build trusts certificates made with the
    # compromised eMudhra keys (GHSA-frr6-h895-5pxp), so someone on the same
    # network could read the AI key and the photos.
    versions = {v for w in WORKFLOWS for v in FLUTTER.findall(w.read_text())}
    assert versions
    old = [v for v in versions
           if tuple(int(n) for n in v.split(".")) < (3, 47, 8)]
    assert old == []


def _tests_workflow():
    return (ROOT / ".github" / "workflows" / "python-tests.yml").read_text(
        encoding="utf-8")


def test_the_parts_of_the_app_suite_hold_every_test_file_once():
    text = _tests_workflow()
    parts = [int(n) for n in
             re.search(r"^ +part: \[([\d, ]+)\]", text, re.M).group(1).split(",")]
    # awk 'NR % 3 == <part>': a part the list lacks would never be tested.
    (divisor,) = re.findall(r"NR % (\d+) == \$\{\{ matrix\.part \}\}", text)
    assert parts == list(range(int(divisor)))
    # A step that is for one part only names one there is.
    named = re.findall(r"if: matrix\.part == (\d+)", text)
    assert named and {int(n) for n in named} <= set(parts)


def test_the_layout_job_runs_every_file_that_skips_without_the_fonts():
    layout = (ROOT / ".github" / "workflows" / "layout-tests.yml").read_text(
        encoding="utf-8")
    pattern = re.search(r"grep -rlE '([^']+)' test --include='\*_test\.dart'",
                        layout).group(1)
    app = ROOT / "app"
    missed = [str(f.relative_to(app))
              for f in sorted((app / "test").rglob("*_test.dart"))
              for text in [f.read_text(encoding="utf-8")]
              if re.search(r"SFNS\.ttf|sfFontPath|cjkFontPath|loadIphoneFonts",
                           text)
              and "skip:" in text and not re.search(pattern, text)]
    assert missed == []
