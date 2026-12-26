"""scripts/build_share_apk.sh builds no APK with a Flutter that is too old.

An Android app built with a Flutter below 3.47.8 accepts some forged https
certificates (GHSA-frr6-h895-5pxp). CI pins its version; this script takes
the one on the PATH, and pubspec.yaml lets an older one through. The script
runs here on a copy of the few files it reads, with a stand-in for flutter.
"""
import os
import re
import shutil
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent.parent
SCRIPT = ROOT / "scripts" / "build_share_apk.sh"
BASH = shutil.which("bash")

pytestmark = pytest.mark.skipif(BASH is None, reason="bash is not available")

STAND_IN = """#!/bin/sh
if [ "$1" = --version ]; then
  printf '{\\n  "frameworkVersion": "%s",\\n  "channel": "stable"\\n}\\n' "$STAND_IN_VERSION"
  exit 0
fi
echo "$@" >> "$HOME/flutter_calls.log"
mkdir -p build/app/outputs/flutter-apk
echo apk > build/app/outputs/flutter-apk/app-release.apk
"""


def run(tmp_path, version, by_path=True):
    repo = tmp_path / "repo"
    (repo / "scripts").mkdir(parents=True)
    (repo / "app" / "android").mkdir(parents=True)
    shutil.copy(SCRIPT, repo / "scripts")
    (repo / "app" / "pubspec.yaml").write_text("version: 9.8.7+1\n")
    bin_dir = tmp_path / "bin"
    bin_dir.mkdir()
    flutter = bin_dir / "flutter"
    flutter.write_text(STAND_IN)
    flutter.chmod(0o755)
    home = tmp_path / "home"
    home.mkdir()
    env = {"HOME": str(home), "PATH": os.environ["PATH"],
           "STAND_IN_VERSION": version}
    if by_path:
        env["PATH"] = f"{bin_dir}{os.pathsep}{env['PATH']}"
    else:
        env["FLUTTER"] = str(flutter)
    done = subprocess.run([BASH, str(repo / "scripts" / SCRIPT.name)],
                          env=env, capture_output=True, text=True, timeout=30)
    log = home / "flutter_calls.log"
    return done, log.read_text() if log.exists() else "", home


@pytest.mark.parametrize("version", ["3.44.2", "3.47.7", "3.9.0", "2.10.5", ""])
def test_an_old_or_unknown_flutter_builds_nothing(tmp_path, version):
    done, calls, home = run(tmp_path, version)
    assert done.returncode == 1
    assert calls == ""
    assert "forged https certificates" in done.stderr
    assert not (home / "Desktop").exists()


@pytest.mark.parametrize("version", ["3.47.8", "3.47.9", "3.47.10", "3.50.0",
                                     "4.0.0", "3.48.0-1.0.pre"])
@pytest.mark.parametrize("by_path", [True, False])
def test_a_newer_one_builds_the_apk(tmp_path, version, by_path):
    done, calls, home = run(tmp_path, version, by_path)
    assert done.returncode == 0, done.stderr
    assert calls == "build apk --release --target-platform android-arm64\n"
    assert (home / "Desktop" / "Chopstats-share" / "Chopstats-9.8.7.apk").exists()


def test_ci_builds_with_a_flutter_the_script_accepts():
    oldest = re.search(r"^OLDEST=(\S+)$", SCRIPT.read_text(), re.M).group(1)
    pinned = re.search(r'FLUTTER_VERSION: "([^"]+)"',
                       (ROOT / ".github" / "workflows" / "release.yml").read_text())
    def key(version):
        return tuple(int(part) for part in version.split("."))
    assert key(pinned.group(1)) >= key(oldest)
    assert f"Flutter {oldest} or later" in (ROOT / "README.md").read_text()
