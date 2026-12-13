"""scripts/provision_phone.sh: the setup link's backend (hunt r2setup-3).

The script builds the app's bitewise://setup link from a private env file.
It sets BACKEND=claude, then sources that file, whose header calls BACKEND
optional: a blank `BACKEND=` line there overrode the default with nothing,
and the script built `...&backend=` (`&backend=%20` for a space, and passed
a typo such as `gemini` along), said Done, and the app refused the whole
link as "not valid" without saying which part. A blank or left-out BACKEND
means claude now, and one the app does not know is refused here, on the
Mac, with the three it knows named.

Every case runs the real script in --print mode (nothing is opened, no
phone is asked) under a temporary HOME, with BITEWISE_SERVER_ENV pointing at
a temporary env file holding a fake address and a fake key only: the real
~/.bitewise/server.env is never read.
"""

import os
import shutil
import subprocess
from pathlib import Path

import pytest

BASH = shutil.which("bash")
REPO_ROOT = Path(__file__).resolve().parent.parent
SCRIPT = REPO_ROOT / "scripts" / "provision_phone.sh"

requires_bash = pytest.mark.skipif(BASH is None, reason="bash is not available")

FAKE_SERVER = "https://h.example"
FAKE_KEY = "fakeKEY1234567890"
LINK_START = (
    "bitewise://setup?server=https%3A%2F%2Fh.example&key=fakeKEY1234567890"
)


def _run(tmp_path, backend_line):
    """The script's --print run with an env file of the fake address and
    key, and [backend_line] after them (None: no BACKEND line at all)."""
    env_file = tmp_path / "server.env"
    lines = [f"SERVER_URL={FAKE_SERVER}", f"UPLOAD_KEY={FAKE_KEY}"]
    if backend_line is not None:
        lines.append(backend_line)
    env_file.write_text("\n".join(lines) + "\n")
    env = {
        "HOME": str(tmp_path),
        "PATH": os.environ.get("PATH", "/usr/bin:/bin"),
        "BITEWISE_SERVER_ENV": str(env_file),
    }
    return subprocess.run(
        [BASH, str(SCRIPT), "--print"],
        env=env,
        capture_output=True,
        text=True,
        timeout=60,
    )


@requires_bash
@pytest.mark.parametrize(
    "backend_line, backend",
    [
        (None, "claude"),
        ("BACKEND=", "claude"),
        ('BACKEND=""', "claude"),
        ('BACKEND=" "', "claude"),
        ("BACKEND=claude", "claude"),
        ("BACKEND=Claude", "claude"),
        ("BACKEND=glm", "glm"),
        ('BACKEND="doubao "', "doubao"),
    ],
)
def test_a_blank_or_left_out_backend_is_claude(tmp_path, backend_line, backend):
    run = _run(tmp_path, backend_line)
    assert run.returncode == 0, run.stderr
    assert run.stdout.strip() == f"{LINK_START}&backend={backend}"


@requires_bash
@pytest.mark.parametrize("value", ["gemini", "openai", "claude-pro"])
def test_a_backend_the_app_does_not_know_is_refused_on_the_mac(tmp_path, value):
    run = _run(tmp_path, f"BACKEND={value}")
    assert run.returncode != 0
    assert run.stdout == "", "no link is printed"
    for name in ("claude", "glm", "doubao"):
        assert name in run.stderr
    assert FAKE_KEY not in run.stderr, "the key is never echoed"


@requires_bash
def test_the_https_rule_still_holds_with_a_blank_backend(tmp_path):
    env_file = tmp_path / "server.env"
    env_file.write_text(
        f"SERVER_URL=http://h.example\nUPLOAD_KEY={FAKE_KEY}\nBACKEND=\n"
    )
    run = subprocess.run(
        [BASH, str(SCRIPT), "--print"],
        env={
            "HOME": str(tmp_path),
            "PATH": os.environ.get("PATH", "/usr/bin:/bin"),
            "BITEWISE_SERVER_ENV": str(env_file),
        },
        capture_output=True,
        text=True,
        timeout=60,
    )
    assert run.returncode != 0
    assert run.stdout == ""
    assert "https://" in run.stderr
    assert FAKE_KEY not in run.stderr
