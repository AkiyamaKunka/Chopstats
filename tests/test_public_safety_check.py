"""scripts/check_public_safety.sh, run against throwaway repositories.

The check reads tests/ too, so every fake value below is joined at run
time: this file never holds a string the check itself would flag.
"""
import os
import shutil
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent.parent
SCRIPT = ROOT / "scripts" / "check_public_safety.sh"

pytestmark = pytest.mark.skipif(
    shutil.which("git") is None or shutil.which("bash") is None,
    reason="the check needs git and bash")

# The upload key as SECURITY.md makes it: 43 characters, no fixed shape.
UPLOAD = "Ab1_" * 10 + "-yZ"

# One fake per credential format. The history scan must know every one
# of them as well as the HEAD scan does (review 2026-11-12, C45).
CREDENTIALS = {
    "Gemini": "AI" + "za" + "SyD" + "x" * 32,
    "Gemini, the newer format": "AQ" + ".Ab8" + "x" * 46,
    # No fixed shape: known by the name beside them.
    "upload key": "ANDROID_API_" + "KEY=" + UPLOAD,
    "upload key on its way out": "ANDROID_API_" + "KEY_RETIRING=" + UPLOAD,
    "upload key in the watcher's JSON": 'ANDROID_API_' + 'KEY": "' + UPLOAD,
    "upload key in server.env": "UPLOAD_" + "KEY=" + UPLOAD,
    "upload key in a request": "x-api-" + "key: " + UPLOAD,
    "upload key from openssl": "MEAL_RELAY_API_" + "KEY=" + "ab+/" * 10 + "abc=",
    # The link that sets up a phone calls the upload key only "key".
    "setup link": "bitewise://setup?server=https%3A%2F%2Fh.example&"
                  + "key=" + UPLOAD + "&backend=claude",
    "setup link in HTML": "bitewise://setup?server=https%3A%2F%2Fh.example&amp;"
                          + "key=" + "0f" * 32 + "&amp;backend=claude",
    "setup link, key from openssl": "bitewise://setup?" + "key=" + "ab%2B%2F" * 10,
    "GLM plan": "GLM_PLAN_" + "KEY='" + UPLOAD,
    "Doubao plan": "DOUBAO_PLAN_" + "KEY=01234567-89ab-cdef-" + "0123-456789abcdef",
    "a key in JSON": 'api_' + 'key": "' + UPLOAD,
    "Garmin session": 'oauth_token_' + 'secret": "' + "Ab1x" * 9,
    "Garmin refresh": 'refresh_' + 'token": "' + "eyJ0" * 9 + "." + "x" * 40,
    "Telegram bot": "123456789" + ":" + "AA" + "Fx" * 17,
    "PushPlus": "PUSHPLUS_" + 'TOKEN = "' + "0f" * 16 + '"',
    # Inside a JSON string, as a log or .jsonl line holds it: the
    # separators are \" and \": too (a80394ef's pattern knew the backslash).
    "PushPlus in escaped JSON": '\\"PUSHPLUS_' + 'TOKEN\\": \\"' + "0f" * 16 + '\\"',
    "Anthropic":"sk-" + "ant-api03-" + "x" * 40,
    "Anthropic OAuth": "sk-" + "ant-oat01-" + "x" * 40,
    "Anthropic admin": "sk-" + "ant-admin01-" + "x" * 40,
    "OpenAI project": "sk-" + "proj-" + "x" * 40,
    "OpenAI service account": "sk-" + "svcacct-" + "x" * 40,
    "OpenAI admin": "sk-" + "admin-" + "x" * 40,
    "DeepSeek or Qwen": "sk-" + "0a" * 16,
    "OpenRouter": "sk-" + "or-v1-" + "0a" * 32,
    "xAI": "xa" + "i-" + "Ab1" * 27,
    "GLM": "0a1b2c3d" * 4 + "." + "AbCdEfGh" * 2,
    "GitHub": "gh" + "p_" + "A1" * 18,
    "GitHub fine-grained": "github" + "_pat_" + "11AB" + "x" * 78,
    "private key": "-----BEGIN " + "PRIVATE KEY-----",
    "EC private key": "-----BEGIN " + "EC PRIVATE KEY-----",
    "OpenSSH private key": "-----BEGIN " + "OPENSSH PRIVATE KEY-----",
}

# Checked at HEAD only: the owner's own identifiers, and a key under the
# plainest name of all (the published history holds old ones of both).
IDENTIFIERS = {
    "a key called API_KEY": "API_" + 'KEY = "' + UPLOAD,
    "old server key": "termux-" + "super-secret-key-1",
    "old Android key": "secret-" + "android-key-123",
    "VM address": "136" + ".112." + "0.1",
    "chat id": "8675" + "309",
}


class Repo:
    def __init__(self, path: Path):
        self.path = path
        home = path.parent / (path.name + "-home")
        home.mkdir()
        self.env = {k: v for k, v in os.environ.items()
                    if not k.startswith(("GIT_", "PUBLIC_SAFETY_"))}
        self.env.update({
            "HOME": str(home),
            "GIT_CONFIG_GLOBAL": os.devnull,
            "GIT_CONFIG_NOSYSTEM": "1",
            "GIT_CEILING_DIRECTORIES": str(path.parent),
            "GIT_AUTHOR_NAME": "t", "GIT_AUTHOR_EMAIL": "t@example.invalid",
            "GIT_COMMITTER_NAME": "t",
            "GIT_COMMITTER_EMAIL": "t@example.invalid",
        })
        path.mkdir(exist_ok=True)
        self.git("init", "-q")
        self.write("README.md", "nothing secret here\n")
        self.commit("initial")

    def git(self, *args):
        return subprocess.run(["git", *args], cwd=self.path, env=self.env,
                              check=True, capture_output=True,
                              text=True).stdout.strip()

    def write(self, rel, data):
        target = self.path / rel
        target.parent.mkdir(parents=True, exist_ok=True)
        if isinstance(data, bytes):
            target.write_bytes(data)
        else:
            target.write_text(data)

    def commit(self, message):
        self.git("add", "-A")
        self.git("commit", "-q", "-m", message)
        return self.git("rev-parse", "HEAD")

    def remove(self, rel):
        self.git("rm", "-q", rel)
        return self.commit("remove " + rel)

    def check(self, history=False, refs=None, lang=None, cwd=None):
        env = dict(self.env)
        if lang:
            for name in ("LC_ALL", "LC_CTYPE"):
                env.pop(name, None)
            env["LANG"] = lang
        if history:
            env["PUBLIC_SAFETY_SCAN_HISTORY"] = "1"
        if refs:
            env["PUBLIC_SAFETY_HISTORY_REFS"] = refs
        return subprocess.run(["bash", str(SCRIPT)], cwd=cwd or self.path,
                              env=env, capture_output=True, text=True,
                              timeout=120)


@pytest.fixture
def repo(tmp_path):
    return Repo(tmp_path / "repo")


def test_a_clean_repository_passes_both_scans(repo):
    head = repo.check()
    assert head.returncode == 0, head.stderr
    assert "public safety check passed" in head.stdout
    history = repo.check(history=True)
    assert history.returncode == 0, history.stderr
    assert "history scan clean" in history.stdout


@pytest.mark.parametrize("value", CREDENTIALS.values(), ids=CREDENTIALS.keys())
def test_each_credential_fails_at_head_and_again_in_history(repo, value):
    repo.write("app/settings.py", 'KEY = "%s"\n' % value)
    added = repo.commit("add a key")
    head = repo.check()
    assert head.returncode != 0
    assert "secret-like values found in tracked files" in head.stderr
    assert "app/settings.py:1:" in head.stderr
    assert value not in head.stderr, "the report must not print the value"

    repo.remove("app/settings.py")
    assert repo.check().returncode == 0, "HEAD is clean again"
    history = repo.check(history=True)
    assert history.returncode != 0, "a removed key is still published"
    assert "HISTORY" in history.stderr
    assert added in history.stderr
    assert value not in history.stderr


@pytest.mark.parametrize("value", IDENTIFIERS.values(), ids=IDENTIFIERS.keys())
def test_the_owners_identifiers_fail_at_head(repo, value):
    repo.write("docs/notes.md", "server: %s\n" % value)
    repo.commit("add a note")
    result = repo.check()
    assert result.returncode != 0
    assert "docs/notes.md:1:" in result.stderr


@pytest.mark.parametrize("rel, line", [
    ("app/settings.py", 'KEY = "%s"  # placeholder\n'),
    ("docs/EXAMPLE_setup.md", "export DEEPSEEK_API_KEY=%s\n"),
    ("tests/fixtures.py", 'FAKE_TOKEN = "%s"\n'),
])
def test_an_allowed_word_beside_a_key_does_not_excuse_it(repo, rel, line):
    # The allow-list is for values that are themselves marked fake. Before
    # 2026-12, one word anywhere in the line or the path let a key through.
    repo.write(rel, line % CREDENTIALS["DeepSeek or Qwen"])
    repo.commit("add a key")
    result = repo.check()
    assert result.returncode != 0
    assert rel + ":1:" in result.stderr


@pytest.mark.parametrize("value", [
    "sk-" + "EXAMPLE" * 5,
    "sk-" + "placeholder" * 3,
    "sk-" + "ant-oat01-" + "NEW" + "x" * 30,
    "ANDROID_API_" + "KEY=replace-with-random-upload-api-key",
    'ANDROID_API_' + 'KEY": "same-random-value-as-server',
    "GLM_PLAN_" + "KEY=SENTINEL_GLM_PLAN_KEY_99",
])
def test_a_value_marked_fake_passes_both_scans(repo, value):
    repo.write("docs/setup.md", "API key: %s\n" % value)
    repo.commit("document the key format")
    head = repo.check()
    assert head.returncode == 0, head.stderr
    repo.remove("docs/setup.md")
    history = repo.check(history=True)
    assert history.returncode == 0, history.stderr


def test_a_whole_google_key_fails_at_head_even_when_marked_fake(repo):
    # GitHub's secret scanning goes by the shape alone: two made-up keys in
    # tests sent the owner an alarm on 2026-12-26.
    fake = "SyA_" + "EXAMPLE" * 4 + "abc"
    assert len(fake) == 35
    repo.write("test/key_test.dart", "const a = 'AIza%s';\n" % fake)
    repo.commit("a made-up key in one piece")
    result = repo.check()
    assert result.returncode != 0
    assert "write it in two" in result.stderr
    assert "test/key_test.dart:1" in result.stderr

    repo.write("test/key_test.dart", "const a = 'AIza' '%s';\n" % fake)
    repo.commit("in two pieces")
    assert repo.check().returncode == 0, "in two it is no key to a scanner"
    assert repo.check(history=True).returncode == 0, "the history may keep it"


def test_code_that_only_names_a_key_passes_both_scans(repo):
    repo.write("app/client.py", "\n".join([
        'ANDROID_API_KEY = _clean_env("ANDROID_API_KEY")',
        'post(url, headers={"X-API-Key": ANDROID_API_KEY})',
        'login(api_key=settings.upload_key_of_this_server)',
        'curl -H "X-API-Key: $UPLOAD_KEY" https://example.invalid/ping',
        'export GLM_PLAN_KEY="${{ secrets.GLM_PLAN_KEY_OF_THE_SERVER }}"',
        'DOUBAO_PLAN_KEY=',
    ]) + "\n")
    repo.commit("read the keys")
    result = repo.check(history=True)
    assert result.returncode == 0, result.stderr


@pytest.mark.parametrize("lang", [None, "en_US.UTF-8"])
def test_a_key_inside_a_binary_file_fails_both_scans(repo, lang):
    # The history scan reads binaries on purpose: .pyc files once held
    # live keys. HEAD reads them the same way. In a UTF-8 locale, git 2.49
    # from Homebrew matched nothing on a line with non-UTF-8 bytes around
    # the key, so the check matches bytes (LC_ALL=C) whatever the caller's
    # locale.
    blob = (b"\x00\x01\x02compiled\x00" + CREDENTIALS["Gemini"].encode()
            + b"\x00\xff\xfe")
    repo.write("build/cache.bin", blob)
    added = repo.commit("add a build artifact")
    head = repo.check(lang=lang)
    assert head.returncode != 0
    assert "build/cache.bin" in head.stderr
    repo.remove("build/cache.bin")
    history = repo.check(history=True, lang=lang)
    assert history.returncode != 0
    assert added in history.stderr


@pytest.mark.parametrize("rel, data", [
    ("AuthKey_TEST1234.p8", "not a real key\n"),
    ("android/app/release.keystore", b"\xfe\xed\xfe\xed\x00\x00\x00\x02"),
    ("ios/profile.mobileprovision", b"0\x82\x01\x00fake"),
    ("server/.env", "HOST=example.invalid\n"),
    ("server.env", "HOST=example.invalid\n"),
    ("server.env.bak", "HOST=example.invalid\n"),
    ("old/server.env~", "HOST=example.invalid\n"),
    ("android/calorie_tracker_upload.json", "{}\n"),
    (".calorie_tracker_upload.json.old", "{}\n"),
    ("tokens/oauth1_token.json", "{}\n"),
    ("tokens/oauth2_token.json", "{}\n"),
    ("garmin_tokens/session.json", "{}\n"),
    ("backup/.garminconnect_cn/session.json", "{}\n"),
    ("logs/2026/bot.log", "started\n"),
    ("dietary_profile.txt", "a profile written today\n"),
])
def test_a_forbidden_file_fails_at_head_and_again_in_history(repo, rel, data):
    repo.write(rel, data)
    added = repo.commit("add " + rel)
    head = repo.check()
    assert head.returncode != 0
    assert rel in head.stderr
    repo.remove(rel)
    assert repo.check().returncode == 0
    history = repo.check(history=True)
    assert history.returncode != 0, "a deleted file is still published"
    assert "%s:%s" % (added, rel) in history.stderr


TEMPLATES = (".env.example", "scripts/provider_keys.env.example",
             "android/calorie_tracker_upload.example.json")


def test_a_template_of_a_forbidden_file_passes_both_scans(repo):
    for rel in TEMPLATES:
        repo.write(rel, "GEMINI_API_KEY=\n")
    repo.commit("add the templates")
    assert repo.check().returncode == 0
    history = repo.check(history=True)
    assert history.returncode == 0, history.stderr


def test_git_ignores_the_files_that_hold_keys(repo):
    # The repository's own .gitignore keeps `git add` from taking one, so
    # the check only has to stop a forced or an older one.
    shutil.copy(ROOT / ".gitignore", repo.path / ".gitignore")
    keys = [".env", ".env.predeploy", "server.env", "server.env.bak",
            "old/server.env~", "calorie_tracker_upload.json",
            "android/.calorie_tracker_upload.json",
            "tokens/oauth1_token.json", "tokens/oauth2_token.json",
            "garmin_tokens/session.json", ".garminconnect_cn/session.json"]
    for rel in [*keys, *TEMPLATES]:
        repo.write(rel, "made up\n")
    repo.commit("everything git sees")
    tracked = repo.git("ls-files").splitlines()
    assert [rel for rel in keys if rel in tracked] == []
    assert [rel for rel in TEMPLATES if rel not in tracked] == []


def test_the_history_refs_setting_limits_what_is_scanned(repo):
    repo.write("app/settings.py", 'KEY = "%s"\n' % CREDENTIALS["xAI"])
    repo.commit("add a key")
    repo.remove("app/settings.py")
    repo.write("app/other.py", "x = 1\n")
    repo.commit("later work")
    # The publish path narrows the scan to what it ships.
    narrowed = repo.check(history=True, refs="HEAD~1..HEAD")
    assert narrowed.returncode == 0, narrowed.stderr
    assert repo.check(history=True).returncode != 0


@pytest.mark.parametrize("refs", [
    "mian",
    "--exclude=refs/remotes/archive/*",
    "HEAD..HEAD",
], ids=["a typo", "an exclusion without --all", "an empty range"])
def test_history_refs_that_name_no_commits_fail(repo, refs):
    # rev-list's error was swallowed, the scan read nothing, and a key
    # in the history passed as "history scan clean".
    repo.write("app/settings.py", 'KEY = "%s"\n' % CREDENTIALS["xAI"])
    repo.commit("add a key")
    repo.remove("app/settings.py")
    result = repo.check(history=True, refs=refs)
    assert result.returncode != 0
    assert "history scan clean" not in result.stdout
    assert "PUBLIC_SAFETY_HISTORY_REFS" in result.stderr


def test_the_archive_exclusion_skips_the_archive_and_nothing_else(repo):
    # The value given to the owner for a full scan of a clone that keeps
    # the pre-rewrite history under refs/remotes/archive/.
    refs = "--exclude=refs/remotes/archive/* --all"
    repo.git("checkout", "-q", "-b", "old")
    repo.write("app/settings.py", 'KEY = "%s"\n' % CREDENTIALS["xAI"])
    archived = repo.commit("an old key")
    repo.git("update-ref", "refs/remotes/archive/main", archived)
    repo.git("checkout", "-q", "-")
    repo.git("branch", "-q", "-D", "old")
    only_archive = repo.check(history=True, refs=refs)
    assert only_archive.returncode == 0, only_archive.stderr
    assert "history scan clean" in only_archive.stdout
    assert repo.check(history=True).returncode != 0, "--all reads it"

    repo.write("app/other.py", 'KEY = "%s"\n' % CREDENTIALS["GitHub"])
    added = repo.commit("a new key")
    repo.remove("app/other.py")
    result = repo.check(history=True, refs=refs)
    assert result.returncode != 0
    assert added in result.stderr
    assert archived not in result.stderr


@pytest.mark.parametrize("where", ["inside .git", "a bare clone"])
def test_it_fails_where_there_is_no_work_tree(repo, tmp_path, where):
    # git rev-parse --is-inside-work-tree succeeds there (it prints
    # "false"), every scan then failed quietly, and a key tracked at HEAD
    # passed.
    repo.write("app/settings.py",
               'KEY = "%s"\n' % CREDENTIALS["DeepSeek or Qwen"])
    repo.commit("add a key")
    if where == "inside .git":
        cwd = repo.path / ".git"
    else:
        cwd = tmp_path / "bare.git"
        repo.git("clone", "-q", "--bare", str(repo.path), str(cwd))
    result = repo.check(cwd=cwd)
    assert result.returncode != 0
    assert "public safety check passed" not in result.stdout


def test_from_a_subdirectory_it_still_reads_the_whole_tree(repo):
    # Every pathspec was read from the caller's folder: a run from docs/
    # passed with a key in app/ and a tracked .env at the top.
    repo.write("app/settings.py", 'KEY = "%s"\n' % CREDENTIALS["xAI"])
    repo.write("docs/notes.md", "nothing secret here\n")
    repo.commit("add a key")
    keyed = repo.check(cwd=repo.path / "docs")
    assert keyed.returncode != 0
    assert "app/settings.py:1:" in keyed.stderr

    repo.remove("app/settings.py")
    repo.write(".env", "HOST=example.invalid\n")
    repo.git("add", "-f", ".env")
    repo.commit("track an env file")
    tracked = repo.check(cwd=repo.path / "docs")
    assert tracked.returncode != 0
    assert ".env" in tracked.stderr


def test_it_fails_outside_a_repository(tmp_path):
    # Every git command failed quietly here and the check "passed".
    outside = tmp_path / "not-a-repo"
    outside.mkdir()
    env = {k: v for k, v in os.environ.items()
           if not k.startswith(("GIT_", "PUBLIC_SAFETY_"))}
    env["GIT_CEILING_DIRECTORIES"] = str(tmp_path)
    result = subprocess.run(["bash", str(SCRIPT)], cwd=outside, env=env,
                            capture_output=True, text=True, timeout=60)
    assert result.returncode != 0
    assert "public safety check passed" not in result.stdout


def test_this_repository_passes_at_head():
    # The gate CI runs, so that a pattern which flags the repository's own
    # files fails here first. A git archive export (the deploy runbook's
    # local test run) has no history to check.
    inside = subprocess.run(["git", "rev-parse", "--show-toplevel"],
                            cwd=ROOT, capture_output=True, text=True)
    if inside.returncode != 0 or Path(inside.stdout.strip()) != ROOT:
        pytest.skip("not a git checkout")
    env = {k: v for k, v in os.environ.items()
           if not k.startswith("PUBLIC_SAFETY_")}
    result = subprocess.run(["bash", str(SCRIPT)], cwd=ROOT, env=env,
                            capture_output=True, text=True, timeout=300)
    assert result.returncode == 0, result.stderr
