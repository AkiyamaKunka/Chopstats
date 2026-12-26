"""Phone-initiated OAuth re-connect for the server's Claude subscription.

The ONLY sanctioned way to authenticate a Claude subscription is Claude
Code's own OAuth Authorization-Code+PKCE flow (`claude setup-token`): the
user signs in on Anthropic's official page and the minted token authorizes
Claude Code — the genuine registered client — on THIS machine. These
helpers let the phone drive that flow's two human steps remotely:

    start_session()      spawn `claude setup-token` under a PTY, harvest
                         the official authorize URL from its output
    complete_session()   paste the user's code into the waiting process,
                         harvest the minted token

The PKCE verifier lives inside the setup-token process between those two
steps, which is why the process must stay alive and why there is exactly
ONE session at a time (spawning a second would orphan the first's
verifier). The token is applied to os.environ (the CLI child inherits it
on the next analysis — no service restart) and persisted to .env for the
next boot. It is never logged and never returned to the caller.
"""

import fcntl
import logging
import os
import pty
import re
import select
import signal
import struct
import subprocess
import tempfile
import termios
import threading
import time
from pathlib import Path
from typing import Dict, Optional

import claude_analyzer

log = logging.getLogger("claude_auth")

SESSION_TTL_SECONDS = 600  # the authorize page's code is short-lived anyway
_COMPLETE_TIMEOUT_SECONDS = 60

# The CLI starts the line that turns a code down with this cross (2.1.354,
# seen with half a code and with no way to the sign-in service), and then
# waits for another code. Without the look for it the phone waited out
# _COMPLETE_TIMEOUT_SECONDS, which still serves a CLI that words it in
# another way.
_REFUSED_MARK = "\u2718"
# The sign-in service could not be asked, so the code is not to blame. The
# system's names for it stand in the CLI's line.
_UNREACHABLE_RE = re.compile(
    r"OAuth\s*error.*?(?:ECONNREFUSED|ENOTFOUND|ETIMEDOUT|EAI_AGAIN"
    r"|ENETUNREACH|EHOSTUNREACH)", re.DOTALL)

# The URL and the token count only once what follows them has arrived
# too: the harvest reads the PTY in slices, and one written in two pieces
# with a slice's end between them matched cut, so the phone got a cut link
# or a cut token was applied with {"ok": true} (2026-12-12). The CLI ends
# each with a line break (an escape sequence also ends one).
_AUTHORIZE_URL_RE = re.compile(
    r"https://[^\s\x1b]*oauth[^\s\x1b]*(?=[\s\x1b])", re.I)
_TOKEN_RE = re.compile(r"sk-ant-oat[0-9A-Za-z_\-]+(?=[^0-9A-Za-z_\-])")
# Once the CLI has exited and its output is drained, the end of the output
# ends a token too.
_TOKEN_AT_EOF_RE = re.compile(r"sk-ant-oat[0-9A-Za-z_\-]+")
_ANSI_RE = re.compile(r"\x1b\[[0-9;?]*[A-Za-z]|\x1b\][^\x07]*\x07")

_lock = threading.Lock()
_session: Optional[Dict] = None  # {proc, fd, url, started_at, work_dir}
# Bumped by every start and every cancel. A start publishes only while it
# still holds the newest number, so the newest tap's URL is the one that
# can complete whichever CLI prints first, and a cancel also stops a start
# that is still harvesting its URL.
_generation = 0


def _strip_ansi(text: str) -> str:
    return _ANSI_RE.sub("", text)


def _read_available(fd: int, timeout: float) -> str:
    """Read whatever the PTY has within [timeout] seconds (non-blocking)."""
    chunks = []
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        remaining = max(0.05, deadline - time.monotonic())
        ready, _, _ = select.select([fd], [], [], remaining)
        if not ready:
            continue
        try:
            data = os.read(fd, 4096)
        except OSError:
            break
        if not data:
            break
        chunks.append(data.decode("utf-8", "replace"))
    return "".join(chunks)


def _kill_session(sess: Dict) -> None:
    try:
        os.close(sess["fd"])
    except OSError:
        pass
    proc = sess["proc"]
    if proc.poll() is None:
        try:
            proc.send_signal(signal.SIGTERM)
            proc.wait(timeout=5)
        except Exception:
            try:
                proc.kill()
            except Exception:
                pass
    # Every way a session ends comes through here: its private folder
    # goes with it.
    claude_analyzer.remove_cli_work_dir(sess.get("work_dir"))


def _expired(sess: Dict) -> bool:
    return time.monotonic() - sess["started_at"] > SESSION_TTL_SECONDS


def cancel_session() -> bool:
    """Kill the published session, and make any start still harvesting its
    URL kill its own CLI instead of publishing; True if a published session
    existed."""
    global _session, _generation
    with _lock:
        _generation += 1
        sess, _session = _session, None
    if sess is None:
        return False
    _kill_session(sess)
    return True


def reap_expired_session() -> bool:
    """Sweep for periodic callers (the bot's poll loop). True if a stale
    session was killed.

    Without it an abandoned consent (the ordinary "tapped Connect, then
    closed the sheet" path — the app never calls /cancel) left a full Node
    process holding a PTY master fd, waiting on stdin forever, on a 1 GB
    VM. TTL was consulted but nothing ever acted on it."""
    with _lock:
        sess = _session
        if sess is None or not _expired(sess):
            return False
        globals()["_session"] = None
    log.info("Reaping an expired claude setup-token session.")
    _kill_session(sess)
    return True


def start_session(cli_path: str, env: Dict[str, str]) -> Dict:
    """Spawn `claude setup-token` and return {'url': ...} or {'error': ...}.

    Replaces any prior session — its PKCE verifier dies with its process,
    so a stale session's code can never be completed (by design: one
    in-flight consent at a time keeps the attack surface at one code).

    The newest start wins. Two can overlap (Flask serves requests on
    threads, and the app can tap Connect again from a fresh screen while a
    slow CLI still starts); the screen that tapped first is gone by then,
    so the user signs in with the newer URL. A start that finishes its
    harvest after a newer start (or a cancel) began therefore kills its own
    CLI and answers an error instead of publishing over that session.
    """
    global _session, _generation
    with _lock:
        _generation += 1
        generation = _generation
        prior, _session = _session, None
    if prior is not None:
        _kill_session(prior)
    master, slave = pty.openpty()
    # A wide window: with none (0x0) the CLI falls back to 80 columns and
    # hard-wraps every line, which cut the ~350-character authorize URL
    # (and would cut the ~108-character token) at the first row break.
    fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 50, 1000, 0, 0))
    # A new private folder of its own for the whole session, in
    # claude_analyzer.CLI_RUNS_DIR like every CLI run's: setup-token reads
    # .claude/settings.json and .claude/settings.local.json from where it
    # starts (2.1.233, checked offline), and it used to start in the
    # service's working directory. Not the analysis runs' CLI_RUNS_DIR/run:
    # a sign-in holds no _CLI_LOCK and makes no model call.
    try:
        work_dir = claude_analyzer.make_cli_work_dir("ct_auth_")
    except OSError as e:
        os.close(master)
        os.close(slave)
        log.warning("No private folder for setup-token: %s", e)
        return {"error": "could not make a private folder for the CLI"}
    try:
        proc = subprocess.Popen(
            [cli_path, "setup-token"],
            stdin=slave,
            stdout=slave,
            stderr=slave,
            cwd=work_dir,
            env=env,
            close_fds=True,
            start_new_session=True,  # its own group: SIGTERM cleans up node
        )
    except OSError as e:
        os.close(master)
        os.close(slave)
        claude_analyzer.remove_cli_work_dir(work_dir)
        return {"error": f"could not launch the CLI: {e}"}
    os.close(slave)
    # Non-blocking master so a wedged CLI cannot hang the Flask worker.
    fcntl.fcntl(master, fcntl.F_SETFL,
                fcntl.fcntl(master, fcntl.F_GETFL) | os.O_NONBLOCK)

    output = ""
    deadline = time.monotonic() + 30
    url = None
    while time.monotonic() < deadline:
        output += _read_available(master, 1.0)
        m = _AUTHORIZE_URL_RE.search(_strip_ansi(output))
        if m:
            url = m.group(0).rstrip(").,")
            break
        if proc.poll() is not None:
            break
    if url is None:
        _kill_session({"proc": proc, "fd": master, "work_dir": work_dir})
        # Output may embed escape sequences but never secrets at this stage.
        log.warning("setup-token produced no authorize URL (exit=%s)",
                    proc.poll())
        return {"error": "the CLI did not produce a sign-in URL"}

    replaced = None
    with _lock:
        superseded = generation != _generation
        if not superseded:
            # Nothing is published at this point: this start's bump took
            # any earlier session, and only the holder of the newest number
            # publishes. Kill rather than overwrite should that ever
            # change: an overwritten process keeps its PTY open where
            # neither cancel nor the reaper can ever see it again.
            replaced, _session = _session, {
                "proc": proc,
                "fd": master,
                "url": url,
                "started_at": time.monotonic(),
                "work_dir": work_dir,
            }
    if superseded:
        _kill_session({"proc": proc, "fd": master, "work_dir": work_dir})
        log.info("A newer sign-in start or a cancel came in while this "
                 "start harvested its URL; its CLI was stopped.")
        return {"error": "a newer sign-in (or a cancel) replaced this one "
                         "before its link was ready"}
    if replaced is not None:
        _kill_session(replaced)
    log.info("Claude re-auth session started (URL harvested).")
    return {"url": url}


def complete_session(code: str, apply_token) -> Dict:
    """Paste [code] into the waiting CLI; on success call apply_token(tok).

    Returns {'ok': True} or {'error': ...}. The token itself never leaves
    this module except through [apply_token].
    """
    global _session
    with _lock:
        sess = _session
        _session = None  # one attempt per session: codes are one-shot
    if sess is None:
        return {"error": "no sign-in in progress — start again"}
    if _expired(sess):
        _kill_session(sess)
        return {"error": "the sign-in expired — start again"}

    code = (code or "").strip()
    try:
        # Carriage return: the CLI reads its input raw, where only CR is
        # Enter (a line feed is Ctrl+J and never submits the code).
        typed = (code + "\r").encode("utf-8")
    except UnicodeEncodeError:
        # A lone surrogate (a JSON \ud83c escape) has no UTF-8 form. It
        # used to raise at the write below, past the OSError handler:
        # a 500, and this session, already taken off _session, was never
        # killed, so its CLI, PTY and folder stayed until a restart
        # (2026-12-12).
        typed = None
    if (typed is None or not code or len(code) > 512
            or any(c.isspace() for c in code)):
        _kill_session(sess)
        return {"error": "that does not look like a valid code"}

    try:
        os.write(sess["fd"], typed)
    except OSError as e:
        _kill_session(sess)
        return {"error": f"could not hand the code to the CLI: {e}"}

    output = ""
    deadline = time.monotonic() + _COMPLETE_TIMEOUT_SECONDS
    token = None
    while time.monotonic() < deadline:
        output += _read_available(sess["fd"], 1.0)
        m = _TOKEN_RE.search(_strip_ansi(output))
        if m:
            token = m.group(0)
            break
        if _REFUSED_MARK in _strip_ansi(output):
            # It says why and waits for another code, which the phone
            # never sends to this session. The rest of its line may still
            # be on the way.
            output += _read_available(sess["fd"], 0.5)
            break
        if sess["proc"].poll() is not None and not token:
            # Process ended; one last drain, then give up.
            output += _read_available(sess["fd"], 0.5)
            m = _TOKEN_AT_EOF_RE.search(_strip_ansi(output))
            token = m.group(0) if m else None
            break
    _kill_session(sess)
    if token is None:
        if _UNREACHABLE_RE.search(_strip_ansi(output)):
            log.warning("setup-token could not reach the sign-in service.")
            return {"error": "the server could not reach Anthropic's "
                             "sign-in service"}
        log.warning("setup-token completion produced no token "
                    "(likely a wrong/expired code).")
        return {"error": "sign-in failed — the code was not accepted"}
    apply_token(token)
    log.info("Claude subscription token refreshed via phone re-auth.")
    return {"ok": True}


# A save of .env writes a new file under this name first, in the same
# folder. Git ignores it, like every .env.*, and only the server's user can
# read it.
_ENV_SAVE_PREFIX = ".env.saving-"
# The token's line in .env, also with "export" or with spaces around the "=":
# python-dotenv reads those too.
_TOKEN_LINE_RE = re.compile(
    r"\s*(export[ \t]+)?CLAUDE_CODE_OAUTH_TOKEN[ \t]*=")


def _env_file(env_path: Optional[Path] = None) -> str:
    """The .env that holds the server's keys, with links followed: a .env
    that is a link stays one, and the file it leads to is the one saved."""
    return os.path.realpath(
        env_path or Path(__file__).resolve().parent / ".env")


def _keep_owner_and_mode(path: str, fd: int) -> None:
    """Give the open file [fd] the owner, group and mode of [path]. Raises
    PermissionError when [path] belongs to another user and this one is not
    root, who alone can give a file away."""
    try:
        old = os.stat(path)
    except FileNotFoundError:
        return  # a first .env: this user's, mode 0600, as mkstemp made it
    new = os.fstat(fd)
    mode = old.st_mode & 0o777
    if (old.st_uid, old.st_gid) != (new.st_uid, new.st_gid):
        try:
            os.fchown(fd, old.st_uid, old.st_gid)
        except PermissionError:
            if old.st_uid != new.st_uid:
                raise
            # A group this user is not in. The new file is in another one,
            # which gets none of the old one's access.
            mode &= 0o700
    # Keys that every user of the machine could read become private.
    os.fchmod(fd, 0o600 if mode & 0o007 else mode)


def _replace_env(path: str, text: str) -> None:
    """Make [text] the content of the file [path] in one step: at every
    moment the file is the old one or the new one, and whole. Writing into
    the file itself empties it first, so a full disk or a kill at that
    moment lost every key, and the bot does not start without them.

    Raises OSError, with the old file as it was, when anything fails."""
    fd, tmp = tempfile.mkstemp(prefix=_ENV_SAVE_PREFIX,
                               dir=os.path.dirname(path))
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(text)
            f.flush()
            _keep_owner_and_mode(path, f.fileno())
            os.fsync(f.fileno())  # on the disk before it takes the name
        os.replace(tmp, path)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def remove_unfinished_env_saves(env_path: Optional[Path] = None) -> None:
    """Remove the new file of a save during which the server was killed: it
    holds a copy of every key. The bot calls this as it starts."""
    folder = os.path.dirname(_env_file(env_path))
    try:
        names = os.listdir(folder)
    except OSError:
        return
    for name in names:
        if not name.startswith(_ENV_SAVE_PREFIX):
            continue
        try:
            os.unlink(os.path.join(folder, name))
            log.warning("Removed the file of an unfinished .env save: %s", name)
        except OSError as e:
            log.warning("Could not remove %s, a copy of .env: %s", name, e)


def apply_token_to_env(token: str, env_path: Optional[Path] = None) -> None:
    """Make [token] effective NOW (os.environ → next CLI child inherits)
    and persist it to .env for the next boot. Never logs the value.

    The analyzer's answer memo is emptied too: the new token may be
    another account, whose default model is another one. No request that
    looks in the memo after this gets an answer worked out with the old
    token: the answers kept are dropped, and an analysis that began
    before this keeps none (claude_analyzer.clear_answer_memo) (review
    2026-11-28). So is what it remembers of a closed usage window."""
    os.environ["CLAUDE_CODE_OAUTH_TOKEN"] = token
    # After the token, never before it: a run reads the memo's epoch and
    # then the token, so a run that sees the epoch this moves on sees the
    # new token too. The other way round, a run could read the new epoch
    # and the old token, and its answer would be kept.
    claude_analyzer.clear_answer_memo()
    claude_analyzer.forget_closed_windows()
    path = _env_file(env_path)
    try:
        try:
            # "r+" also asks whether this user may write the file: to put a
            # new one in its place takes the folder's permission alone.
            with open(path, "r+", encoding="utf-8") as f:
                lines = f.read().splitlines(True)
        except FileNotFoundError:
            lines = []
        key = "CLAUDE_CODE_OAUTH_TOKEN="
        old = [i for i, line in enumerate(lines)
               if _TOKEN_LINE_RE.match(line)]
        if old:
            # Of two such lines the last one counts at the next start, so an
            # old token must not stay behind the new one.
            export = _TOKEN_LINE_RE.match(lines[old[0]]).group(1) or ""
            lines[old[0]] = f"{export}{key}{token}\n"
            for i in reversed(old[1:]):
                del lines[i]
        else:
            if lines and not lines[-1].endswith("\n"):
                lines[-1] += "\n"
            lines.append(f"{key}{token}\n")
        _replace_env(path, "".join(lines))
    except OSError as e:
        # The in-memory token still works until restart; say so honestly.
        log.error("Token active for this run but .env update failed: %s", e)
