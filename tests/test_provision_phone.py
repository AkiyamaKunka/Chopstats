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

Review of the setup lane: the app also refuses a link whose server port no
socket can use (outside 1-65535) or whose key holds anything but printable
ASCII, or is shorter than 8 or longer than 256 characters
(app/lib/core/setup_link.dart). The script built such links, said Done, and
the phone said only "not valid". It refuses them here too, naming the line
and never echoing the key.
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


def _run(tmp_path, backend_line, server_line=None, key_line=None):
    """The script's --print run with an env file of the fake address and
    key, and [backend_line] after them (None: no BACKEND line at all).
    [server_line] and [key_line] replace the address's and the key's."""
    env_file = tmp_path / "server.env"
    lines = [
        server_line or f"SERVER_URL={FAKE_SERVER}",
        key_line or f"UPLOAD_KEY={FAKE_KEY}",
    ]
    if backend_line is not None:
        lines.append(backend_line)
    env_file.write_text("\n".join(lines) + "\n", encoding="utf-8")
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


@requires_bash
@pytest.mark.parametrize(
    "server",
    [
        "https://h.example:65536",
        "https://h.example:84430",
        "https://h.example:99999999999999999999",
        "https://h.example:0",
        "https://h.example:00",
        "https://h.example:44a3",
        "https://[2001:db8::1]:70000",
    ],
)
def test_a_port_no_socket_can_use_is_refused_on_the_mac(tmp_path, server):
    run = _run(tmp_path, None, server_line=f"SERVER_URL={server}")
    assert run.returncode != 0
    assert run.stdout == "", "no link is printed"
    assert "SERVER_URL" in run.stderr
    assert "1 to 65535" in run.stderr
    assert FAKE_KEY not in run.stderr, "the key is never echoed"


@requires_bash
@pytest.mark.parametrize(
    "server, encoded",
    [
        ("https://h.example:1", "https%3A%2F%2Fh.example%3A1"),
        ("https://h.example:65535", "https%3A%2F%2Fh.example%3A65535"),
        ("https://h.example:8443", "https%3A%2F%2Fh.example%3A8443"),
        ("https://h.example:08443", "https%3A%2F%2Fh.example%3A08443"),
        ("https://h.example/", "https%3A%2F%2Fh.example%2F"),
        ("https://[2001:db8::1]", "https%3A%2F%2F%5B2001%3Adb8%3A%3A1%5D"),
        (
            "https://[2001:db8::1]:8443",
            "https%3A%2F%2F%5B2001%3Adb8%3A%3A1%5D%3A8443",
        ),
    ],
)
def test_a_usable_port_or_none_still_gives_the_link(tmp_path, server, encoded):
    run = _run(tmp_path, None, server_line=f"SERVER_URL={server}")
    assert run.returncode == 0, run.stderr
    assert run.stdout.strip() == (
        f"bitewise://setup?server={encoded}&key={FAKE_KEY}&backend=claude"
    )


@requires_bash
@pytest.mark.parametrize(
    "server",
    [
        "https://h.exa\u200bmple",  # a zero-width space, from a copy
        "https://h.example\u200b/",  # one at the host's end
        "https://h .example",  # a space
        "https://h.example\uff1a8443",  # a full-width colon
        "https://h\uff0eexample",  # a full-width stop
        "https://h\uff11.example",  # a full-width digit in the host
        "https://h.example:\uff18\uff14\uff14\uff13",  # and in the port
        "https://h.ex\u00a0ample",  # a no-break space
        "https://b\u00fccher.example",  # an accented letter
        "https://h.ex\tample",  # a tab
    ],
)
def test_a_host_the_app_refuses_is_refused_on_the_mac(tmp_path, server):
    """After it trims the address (see the next test), the app refuses a
    link whose host holds a space or anything but printable ASCII
    (app/lib/core/server_transport.dart's serverAddressUnusable, #184):
    Dart's Uri escapes it and no request can reach the result, so the phone
    said only "not valid"."""
    run = _run(tmp_path, None, server_line=f'SERVER_URL="{server}"')
    assert run.returncode != 0
    assert run.stdout == "", "no link is printed"
    assert "SERVER_URL" in run.stderr
    assert "plain ASCII" in run.stderr
    assert FAKE_KEY not in run.stderr, "the key is never echoed"


@requires_bash
@pytest.mark.parametrize(
    "server_line, encoded",
    [
        # a no-break space from a web copy, unquoted
        ("SERVER_URL=https://h.example\u00a0", "https%3A%2F%2Fh.example"),
        # a full-width space from a Chinese IME
        ('SERVER_URL="https://h.example\u3000"', "https%3A%2F%2Fh.example"),
        ('SERVER_URL="https://h.example "', "https%3A%2F%2Fh.example"),
        ('SERVER_URL="https://h.example\u2009"', "https%3A%2F%2Fh.example"),
        # a Windows line end
        ("SERVER_URL=https://h.example\r", "https%3A%2F%2Fh.example"),
        ('SERVER_URL="\u3000https://h.example"', "https%3A%2F%2Fh.example"),
        (
            'SERVER_URL="https://h.example:8443\u00a0"',
            "https%3A%2F%2Fh.example%3A8443",
        ),
        ('SERVER_URL="https://h.example/\ufeff"', "https%3A%2F%2Fh.example%2F"),
    ],
)
def test_an_invisible_space_at_either_end_is_trimmed_as_the_app_does(
    tmp_path, server_line, encoded
):
    """The app trims the server value before it reads it
    (app/lib/core/setup_link.dart; Dart's String.trim(): Unicode White_Space
    and U+FEFF), so these set the phone up. The host check refused the
    trailing ones (review of the non-ASCII host check); the script trims the
    same way first, and the link carries the trimmed address."""
    run = _run(tmp_path, None, server_line=server_line)
    assert run.returncode == 0, run.stderr
    assert run.stdout.strip() == (
        f"bitewise://setup?server={encoded}&key={FAKE_KEY}&backend=claude"
    )


BAD_KEYS = [
    "fakeKEY12345\u200b67890",  # a zero-width space, from a copy
    "fakeKEY1234567890\u00e9",  # an accented letter
    "fakeKEY12345\u00a067890",  # a no-break space
    "fakeKEY12345\t67890",  # a tab
    "fakeKEY12345\x7f67890",  # DEL
    "fakeKEY12345 67890",  # a space
    "fakeKEY",  # 7 characters: the app takes 8 to 256
    "k" * 257,
]


@requires_bash
@pytest.mark.parametrize("key", BAD_KEYS, ids=range(len(BAD_KEYS)))
def test_a_key_the_app_refuses_is_refused_on_the_mac(tmp_path, key):
    run = _run(tmp_path, None, key_line=f'UPLOAD_KEY="{key}"')
    assert run.returncode != 0
    assert run.stdout == "", "no link is printed"
    assert "UPLOAD_KEY" in run.stderr
    assert key not in run.stderr, "the key is never echoed"
    assert key.strip()[:12] not in run.stderr


@requires_bash
@pytest.mark.parametrize(
    "key",
    [
        "Ab3-_xYz9_q-7wE2Rt5uI8oP0aS1dF4gH6jKl9Mn2Bv5Cx8Zz1Qw",
        "k1234567890~!@%^*()+=[]{}|;:,.<>?/",
        "k" * 256,
        "fakeKEY1",
    ],
)
def test_a_printable_ascii_key_still_gives_the_link(tmp_path, key):
    run = _run(tmp_path, None, key_line=f"UPLOAD_KEY='{key}'")
    assert run.returncode == 0, run.stderr
    from urllib.parse import quote

    assert run.stdout.strip() == (
        "bitewise://setup?server=https%3A%2F%2Fh.example"
        f"&key={quote(key, safe='')}&backend=claude"
    )
