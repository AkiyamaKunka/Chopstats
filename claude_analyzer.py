"""
Claude-first food photo analysis via the Claude Code CLI.

Runs the analysis on the user's Claude subscription (headless `claude -p`
with a CLAUDE_CODE_OAUTH_TOKEN minted by `claude setup-token`) instead of a
metered API key. This module is a best-effort PRIMARY: any failure — CLI
absent, token invalid, usage-window exhausted, timeout, malformed output —
returns None and the caller falls back to Gemini, so the bot never degrades
below today's behavior.

Dispatch modes (CLAUDE_ANALYZER_DISPATCH):
  stream (default)  Single model turn: the image travels on stdin as a
                    base64 content block via `--input-format stream-json`,
                    so no temp file and no Read-tool round trip. Measured on
                    the production VM: ~8.2-8.4s wall vs 16.0s for the
                    two-turn path, num_turns=1, same-quality output. If the
                    attempt fails for CLI-shape reasons (older CLIs without
                    stream-json support exit nonzero here), the analyzer
                    logs once and retries ONCE via the file path below —
                    within the same _CLI_LOCK hold.
  file              Two model turns: the image is written to a temp file and
                    the model Reads it back. Forces the old path only —
                    a rollback knob, never combined with a stream attempt.
                    It applies only to the server's own prompts (Telegram
                    photos): a request whose prompt holds caller text (the
                    app API, allow_file_fallback=False) always runs the
                    no-tools stream dispatch and never the Read path.

Configuration (env / .env):
  CLAUDE_ANALYZER_ENABLED           truthy to enable (default: off)
  CLAUDE_ANALYZER_BIN               CLI binary (default: "claude")
  CLAUDE_ANALYZER_MODEL             optional --model override (claude backend)
  CLAUDE_ANALYZER_TIMEOUT_SECONDS   per-analysis wall clock (default: 120)
  CLAUDE_ANALYZER_EXTRA_FLAGS       optional extra CLI flags (shlex-split)
  CLAUDE_ANALYZER_DISPATCH          'stream' (default) or 'file' (see above)
  CLAUDE_API_BUSY_WAIT_SECONDS      how long an app request waits for a busy
                                    CLI before its 503 (default: 20, 0 = no
                                    wait; see busy_wait_seconds)
  CLAUDE_API_ANSWER_MEMO_SECONDS    how long the answer of an app photo or
                                    leftover analysis is kept in memory for
                                    the same request sent again (default:
                                    600, 0 = off; see answer_memo_seconds)
  CLAUDE_CLI_KEEP_WARM_SECONDS      how often the CLI's program file is read
                                    to keep it in memory (default: 30,
                                    0 = off; see start_cli_keep_warm)
  CLAUDE_CODE_OAUTH_TOKEN           subscription token (read by the CLI itself)
  GLM_PLAN_KEY                      Zhipu GLM Coding Plan key → 'glm' backend
  DOUBAO_PLAN_KEY                   Volcengine Agent Plan key → 'doubao' backend

Subscription backends (the [backend] parameter):
  The SAME Claude Code CLI can run against two other vendors' subscription
  plans — both officially document Claude Code as a supported tool, so this
  is their sanctioned use, not impersonation (facts verified 2026-07-30):
    glm     Zhipu GLM Coding Plan: ANTHROPIC_BASE_URL=
            https://open.bigmodel.cn/api/anthropic + plan key as the auth
            token. That endpoint is TEXT-ONLY, so photos go through Zhipu's
            OFFICIAL vision MCP server (@z_ai/mcp-server, GLM-4.6V) reading
            a local temp file — needs npx on this machine.
    doubao  Volcengine Ark Agent Plan: ANTHROPIC_BASE_URL=
            https://ark.cn-beijing.volces.com/api/plan + plan key. Direct
            API calls with a plan key are a documented ban risk — the plan
            is valid ONLY through whitelisted tools, and running the real
            Claude Code CLI is exactly that. Image input over this endpoint
            is undocumented: the stream dispatch sends the photo as a
            base64 block and a rejection surfaces as an ordinary failed run
            (→ None → the caller's fallback), never a crash.
  Both backends scrub CLAUDE_CODE_OAUTH_TOKEN/ANTHROPIC_API_KEY from the
  child env so a vendor run can never accidentally spend the Anthropic
  subscription or an API key.
"""

import base64
import contextlib
import copy
import fcntl
import hashlib
import json
import logging
import math
import os
import re
import selectors
import shlex
import shutil
import signal
import stat
import subprocess
import tempfile
import threading
import time
from collections import OrderedDict
from dataclasses import dataclass, field
from pathlib import Path
from typing import Callable, Dict, List, Optional, Tuple

from config import FOOD_DETECTION_PROMPT
from utils import parse_ai_json, parse_boolish

log = logging.getLogger("claude_analyzer")

class AnalyzerBusy(Exception):
    """Another photo owns the single-flight CLI right now — and still did
    after the short wait an app request gets (busy_wait_seconds), or too
    many requests were waiting for it already.

    Distinct from a None return, which means the run HAPPENED and failed
    (a junk reply) — those are terminal for this photo, and
    the app must not spend three more 120 s CLI runs on them. A timeout
    or a run that no model answered (a blind GLM run included, since
    2026-12-13) is neither: see AnalyzerTimeout and AnalyzerUnavailable. The endpoints map busy → retryable 503,
    terminal → non-retryable, timeout and unanswered → "come back later".
    """


class AnalyzerTimeout(Exception):
    """The CLI run hit the wall-clock limit before the model answered.

    Distinct from None (the model ANSWERED, with junk — terminal) and
    from PlanRefused (the plan said no). Nothing about the photo caused
    it — a slow model or a loaded VM did — and the same photo analyzes
    fine an hour later. Until 2026-10-07 this surfaced as the terminal
    "produced no usable result" and the app burned the photo for good
    while its UI promised an automatic retry. Raised ONLY to API callers
    (raise_on_busy=True); the Telegram path keeps its documented
    "None → use Gemini" contract.
    """

    def __init__(self, seconds: int):
        super().__init__(f"the analysis timed out after {seconds} s")
        self.seconds = seconds
        self.reason = f"the analysis timed out after {seconds} s"


class AnalyzerUnavailable(Exception):
    """No model answered the run, and nothing about the request says one
    never will (2026-12-12).

    The CLI could not start, or its run's folder could not be made (no
    memory, a full disk); the CLI ended with no result (a run the kernel
    killed for memory, a CLI too old for one of its arguments); or the
    API turned the run away before any answer: the plan's sign-in or key
    was refused (401, 403), or the service failed or was overloaded
    (5xx, 529). Distinct from None, which is terminal for the photo: the
    model answered junk or nothing, or the API refused the request
    itself (400, 413: the image or the prompt). Until 2026-12-12 all of
    these were None as well, and the app burned the photo for good: every
    automatic photo taken while the server's Claude token was expired,
    with a message that blamed the photo. [reason] says what happened,
    for the app to show. Raised ONLY to API callers (raise_on_busy=True),
    like AnalyzerTimeout; the Telegram path keeps "None → use Gemini".
    """

    def __init__(self, reason: str):
        super().__init__(reason)
        self.reason = reason


# The CLI is a full Node process (hundreds of MB RSS). Single-flight: only
# one run at a time, and a contended caller does NOT queue — it returns None
# immediately so the photo falls through to Gemini instead of waiting out
# another photo's full CLI run (measured ~42-63s cards on album bursts). The
# subprocess timeout bounds how long the one holder keeps the lock.
#
# Two exceptions to "a contended caller does not wait":
#
# 1. A background RESTAURANT LOOKUP (run_lookup_exclusive) never makes a
#    photo, leftover or text request wait or fail. Those callers pre-empt
#    it — the lookup's process group is killed and the caller waits at
#    most PREEMPT_WAIT_SECONDS for the lock (_acquire_cli_for_foreground).
#    The lookup job is requeued by lookup_jobs.
#
# 2. An APP request (raise_on_busy=True: /api/analyze_photo,
#    /api/analyze_leftover, /api/text_intent) has no Gemini to fall
#    through to: refused, the phone can only ask again. It was refused at
#    once until 2026-11-28, and the installed app asks again after 5 s
#    and after 10 s and then lets the photo go until its next scan — so
#    two senders scanning together (two phones, or the open app and its
#    own background scan; 2026-11-27: one upload refused twice in a row)
#    cost each other photos. Now it waits for the analysis ahead of it:
#    up to busy_wait_seconds(), and at most BUSY_WAIT_MAX_WAITERS callers
#    at a time, so request threads (each holds its photo) cannot pile up
#    on a 1 GB server — one more than that is refused at once, as before.
#    A Telegram or /upload photo still never waits for another analysis.
#
# An app photo or leftover request that is the same, in everything that
# can change the answer, as one this server finished analyzing in the
# last answer_memo_seconds() is given that answer and takes no lock at
# all (the answer memo, above analyze_text_prompt).
#
# A lookup takes AND releases _CLI_LOCK only while holding
# _LOOKUP_STATE_LOCK, so a foreground caller that holds the state lock
# sees a stable owner. While a foreground caller waits for the lock
# ("fg_waiting": for a pre-empted lookup to let go, or for the analysis
# ahead of it), no lookup may take the lock: the worker's next queued job
# can never win the (non-FIFO) race against that caller.
_CLI_LOCK = threading.Lock()
PREEMPT_WAIT_SECONDS = 5

# How long an app request waits for a busy CLI: the default and the
# ceiling of CLAUDE_API_BUSY_WAIT_SECONDS (busy_wait_seconds).
#
# Why about 20 s and not a whole run's 120: an iPhone background scan
# abandons its request 22 s after the scan began (iosRunDeadline in the
# app's background_glue.dart). A request that had waited longer than that
# would be analyzed for a phone that has stopped listening — a run of the
# owner's plan spent on an answer nobody reads, with the next photo kept
# waiting behind it. 20 s still outlasts the analysis ahead in the usual
# case (8-15 s on the first server).
#
# The limit bounds that waste; it does not end it. This server cannot see
# a phone hang up (the handler runs to its end either way), and a scan
# that sent its photo late, or waited 15 s and then needs 10 s more, is
# gone before its answer too. That was already so for a request that
# reached a free CLI late in a scan. The phone offers such a photo again.
#
# The ceiling is for a server no iPhone uses; the app itself gives a
# request 5 minutes, which a 60 s wait and a full 120 s run still fit.
BUSY_WAIT_SECONDS_DEFAULT = 20
BUSY_WAIT_SECONDS_MAX = 60
# Foreground callers that may wait for _CLI_LOCK at one time (the
# pre-empting caller of exception 1 counts as one of them).
BUSY_WAIT_MAX_WAITERS = 2
# The Retry-After (seconds) of a busy 503, for app builds to come; it is
# the pause the installed builds already take before their second try.
BUSY_RETRY_AFTER_SECONDS = 5

# Who holds _CLI_LOCK for a lookup, its process and its cancel event
# (for pre-emption), and how many foreground callers wait for the lock.
_LOOKUP_STATE_LOCK = threading.Lock()
_LOOKUP_STATE: Dict[str, object] = {
    "holding": False, "proc": None, "preempted": False, "cancel": None,
    "fg_waiting": 0}


# Values of three knobs that were not a number and that the journal has
# been told about (_warn_knob_junk), one set for each knob:
# CLAUDE_API_BUSY_WAIT_SECONDS, CLAUDE_API_ANSWER_MEMO_SECONDS and
# CLAUDE_CLI_KEEP_WARM_SECONDS. The first two are read for every app
# request, and nothing sets them while the server runs: one line for the
# value, not one for each request.
_BUSY_WAIT_JUNK_SEEN: set = set()
_ANSWER_MEMO_JUNK_SEEN: set = set()
_KEEP_WARM_JUNK_SEEN: set = set()
_KNOB_JUNK_LOCK = threading.Lock()


def _warn_knob_junk(knob: str, raw: str, seen: set, stays: str) -> None:
    """One WARNING for a value of [knob] that is not a whole number, once
    for each such value ([seen] holds the values named already). [stays]
    says what the server does instead.

    Junk used to read as the default in silence. systemd's EnvironmentFile
    keeps a comment after a value as part of the value, so a line
    `…=0   # off` left the busy wait on and nothing said so (review
    2026-11-28).

    The line shows this knob's own value, cut to 40 characters: enough to
    know the line by, and a limit on what a mangled env file can put in
    the journal. Nothing else from the environment is in it."""
    with _KNOB_JUNK_LOCK:
        if raw in seen:
            return
        seen.add(raw)
    shown = repr(raw[:40]) + ("…" if len(raw) > 40 else "")
    log.warning(
        f"{knob} is not a whole number: {shown}. {stays} "
        "Write the number alone on its line: systemd keeps a comment "
        "after it as part of the value.")


def _warn_busy_wait_junk(raw: str) -> None:
    """_warn_knob_junk for CLAUDE_API_BUSY_WAIT_SECONDS, whose default is
    "wait"."""
    _warn_knob_junk(
        "CLAUDE_API_BUSY_WAIT_SECONDS", raw, _BUSY_WAIT_JUNK_SEEN,
        f"The wait stays at its default, {BUSY_WAIT_SECONDS_DEFAULT} s.")


def busy_wait_seconds() -> int:
    """CLAUDE_API_BUSY_WAIT_SECONDS: how long an app request waits for a
    busy CLI before it is told "busy". 0 = not at all (the answer at once,
    as before 2026-11-28); junk reads as the default, and the journal says
    so (_warn_busy_wait_junk). An empty value is a knob left unset."""
    raw = os.environ.get("CLAUDE_API_BUSY_WAIT_SECONDS",
                         str(BUSY_WAIT_SECONDS_DEFAULT))
    try:
        value = int(raw)
    except ValueError:
        if raw.strip():
            _warn_busy_wait_junk(raw)
        return BUSY_WAIT_SECONDS_DEFAULT
    return min(max(value, 0), BUSY_WAIT_SECONDS_MAX)


def _wait_for_cli(seconds: float) -> bool:
    """Block until _CLI_LOCK is this thread's (True) or [seconds] have
    passed (False). The one place a foreground caller blocks, and a
    function of its own so that a test can stand in for the wait."""
    return _CLI_LOCK.acquire(timeout=seconds)


def _acquire_cli_for_foreground(
        wait_seconds: float = 0,
        note: Optional[Dict[str, float]] = None) -> bool:
    """_CLI_LOCK for a photo/leftover/text request.

    Contended by a lookup: kill the lookup and wait (bounded) for the
    lock it releases — the first such caller only.

    Contended by another FOREGROUND request, or behind the caller that
    pre-empted the lookup: with [wait_seconds] 0 (Telegram, /upload)
    False at once, as always. An app request waits up to [wait_seconds]
    for the lock instead, unless BUSY_WAIT_MAX_WAITERS callers are
    waiting already (False at once).

    Not a queue: threading.Lock promises its waiters no order, and a
    request that arrives in the very instant the lock comes free can take
    it first. The waiter then goes on waiting, inside its limit. A lookup
    never takes it from a waiter (fg_waiting).

    [note], when given, receives what the journal line needs: "waited"
    (seconds, whenever this caller blocked) and "ahead" (how many were
    waiting, when that is why it was turned away).
    """
    if _CLI_LOCK.acquire(blocking=False):
        return True
    acquired = False
    start = time.monotonic()
    with _LOOKUP_STATE_LOCK:
        if _CLI_LOCK.acquire(blocking=False):  # released meanwhile
            return True
        waiting = _LOOKUP_STATE["fg_waiting"]
        preempting = bool(_LOOKUP_STATE["holding"]) and not waiting
        if preempting:
            # Never a shorter wait than before for the caller that pre-empts.
            limit = max(PREEMPT_WAIT_SECONDS, wait_seconds)
            _preempt_locked()
        elif wait_seconds <= 0:
            return False
        elif waiting >= BUSY_WAIT_MAX_WAITERS:
            if note is not None:
                note["ahead"] = waiting
            return False
        else:
            limit = wait_seconds
        # Counted from here to the finally below, with nothing in between:
        # a count that never came down would keep every lookup out, and
        # turn app requests away at the cap, until the next restart.
        _LOOKUP_STATE["fg_waiting"] = waiting + 1
    try:
        if preempting:
            _lookup_log.info(
                "Restaurant lookup pre-empted by a foreground request.")
        acquired = _wait_for_cli(limit)
        return acquired
    finally:
        with _LOOKUP_STATE_LOCK:
            _LOOKUP_STATE["fg_waiting"] -= 1
        if note is not None:
            # A wait that ran out lasted its limit, by definition.
            note["waited"] = time.monotonic() - start if acquired else limit


def _cli_for_request(raise_on_busy: bool, kind: str, declined: str) -> bool:
    """_CLI_LOCK for one photo, leftover or text request — or, when it is
    not to be had, the journal line that says what happens to the request.

    raise_on_busy False (Telegram, /upload): never waits for another
    analysis. False at once, and [declined] names the caller's own way
    out ("falling back to Gemini for this photo.").

    raise_on_busy True (the app's API): waits up to busy_wait_seconds()
    for the analysis ahead of it, then raises AnalyzerBusy — the
    endpoint's 503 {"retry": true}, which the app retries. This path has
    no Gemini fallback, so its line must not promise one (until
    2026-11-28 the photo line did, for app requests too).
    """
    note: Dict[str, float] = {}
    wait = busy_wait_seconds() if raise_on_busy else 0
    if _acquire_cli_for_foreground(wait, note):
        if raise_on_busy and "waited" in note:
            # _CLI_LOCK is this request's already, and the caller's
            # try/finally, which gives it back, begins only after this
            # function returns. Nothing may raise in between: an error
            # from the logger here would leave the CLI "busy" until the
            # next restart. So a line that cannot be written is lost, and
            # the request goes on.
            try:
                log.info(f"Claude CLI busy — app {kind} request waited "
                         f"{note['waited']:.1f} s for it.")
            except Exception:
                pass
        return True
    if not raise_on_busy:
        log.info(f"Claude CLI busy — {declined}")
        return False
    if "waited" in note:
        how = f"after waiting {note['waited']:.0f} s"
    elif "ahead" in note:
        how = f"at once: {note['ahead']:.0f} requests already wait"
    else:
        how = "at once: waiting is off"
    log.info(f"Claude CLI busy — app {kind} request refused {how} "
             "(503, retry: true; the app retries).")
    raise AnalyzerBusy()


def _timeout_seconds() -> int:
    try:
        value = int(os.environ.get("CLAUDE_ANALYZER_TIMEOUT_SECONDS", "120"))
    except ValueError:
        return 120
    return min(max(value, 10), 600)


def _cli_path() -> Optional[str]:
    """CLAUDE_ANALYZER_BIN (a name on PATH, or a path) as an absolute path,
    or None when it is no executable file.

    Absolute because no CLI run starts in the service's working directory
    any more (CLI_RUNS_DIR), and subprocess resolves a relative path such
    as bin/claude from the run's own folder, where it is not: every run
    would fail to start (2026-11-28)."""
    found = shutil.which(os.environ.get("CLAUDE_ANALYZER_BIN", "claude")
                         or "claude")
    return os.path.abspath(found) if found else None


def is_enabled() -> bool:
    """The CLAUDE_ANALYZER_ENABLED knob alone, ignoring CLI presence."""
    return parse_boolish(os.environ.get("CLAUDE_ANALYZER_ENABLED")) is True


def is_configured() -> bool:
    """Enabled by knob AND the CLI is actually installed.

    The OAuth token is deliberately not required here: the CLI may hold its
    own stored login, and a missing/expired token simply fails the run —
    which the caller already treats as "fall back to Gemini".
    """
    return is_enabled() and _cli_path() is not None


def status_label() -> str:
    """One-phrase analyzer state for /config and /doctor."""
    if not is_enabled():
        return "off"
    if _cli_path() is None:
        return "enabled, CLI missing"
    return "enabled"


def _dispatch_mode() -> str:
    """'file' forces the two-turn temp-file path (the rollback knob);
    anything else — unset, 'stream', or a typo — takes the stream default."""
    raw = (os.environ.get("CLAUDE_ANALYZER_DISPATCH") or "").strip().lower()
    return "file" if raw == "file" else "stream"


# ─── Subscription backends ────────────────────────────────────────────
SUBSCRIPTION_BACKENDS = ("claude", "glm", "doubao")

_BACKEND_BASE_URLS = {
    "glm": "https://open.bigmodel.cn/api/anthropic",
    "doubao": "https://ark.cn-beijing.volces.com/api/plan",
}
_BACKEND_KEY_ENVS = {"glm": "GLM_PLAN_KEY", "doubao": "DOUBAO_PLAN_KEY"}
_BACKEND_LABELS = {
    "claude": "Claude (subscription)",
    "glm": "GLM (coding plan)",
    "doubao": "Doubao (agent plan)",
}


def _backend_key(backend: str) -> Optional[str]:
    env_name = _BACKEND_KEY_ENVS.get(backend)
    if not env_name:
        return None
    key = (os.environ.get(env_name) or "").strip()
    return key or None


def _npx_path() -> Optional[str]:
    return shutil.which("npx")


def backend_available(backend: str, for_photo: bool = False) -> bool:
    """Can [backend] serve a request right now? 'claude' rides the existing
    knobs; the vendor plans need their key — and, for GLM photos only, npx
    (the official vision MCP server is an npm package)."""
    if not is_configured():
        return False
    if backend == "claude":
        return True
    if backend not in _BACKEND_KEY_ENVS:
        return False
    if _backend_key(backend) is None:
        return False
    if backend == "glm" and for_photo and _npx_path() is None:
        return False
    return True


def login_state() -> str:
    """Whether this machine holds a Claude-plan sign-in for the CLI.

    'token' when the setup-token OAuth credential the phone's "Connect
    Claude" flow mints is present in the environment, else 'none'. Surfaced
    on /api/auth_check so a freshly provisioned phone can SEE that the
    server is already signed in instead of implying a re-connect is needed
    (2026-09-28). Presence, not validity: validity is proven by the next
    real analysis, whose auth failure the app reports explicitly (an
    AnalyzerUnavailable that says the sign-in was refused). Once the API
    has refused the present token, this says 'none' (sign_in_refused).
    """
    if sign_in_refused():
        return "none"
    return "token" if _plan_token() else "none"


def _plan_token() -> str:
    return (os.environ.get("CLAUDE_CODE_OAUTH_TOKEN") or "").strip()


# The sign-in the API refused last (401 or 403), None when the last run that
# could tell was answered. The phone shows "Signed in" by login_state(), and
# it said so for as long as a dead token lay in .env, while every meal
# waited. Kept as the token itself, not as a flag: a run that began before a
# new sign-in and is refused after it says nothing about the new one. "" is
# the CLI's own stored login, used when there is no token.
_refused_sign_in: Optional[str] = None
# Whether that refusal was the account's plan (ended, a payment past due):
# the sign-in itself works, and a new one would change nothing.
_refused_for_plan = False
# The sign-in of the CLI run in progress; runs are one at a time under
# _CLI_LOCK (_run_cli sets it). Not set by _cli_env, which Connect Claude
# calls too, also while a run with the old token is under way.
_running_sign_in: Optional[str] = None


def sign_in_refused() -> bool:
    """Whether the API turned the server's present Claude sign-in away in
    the last run that could tell. A new sign-in, or an answered run, ends
    it."""
    return _present_sign_in_turned_away() and not _refused_for_plan


def plan_ended() -> bool:
    """The same for the plan of the account: its owner has to renew it."""
    return _present_sign_in_turned_away() and _refused_for_plan


def _present_sign_in_turned_away() -> bool:
    return _refused_sign_in is not None and _refused_sign_in == _plan_token()


def backend_status() -> Dict[str, str]:
    """Per-backend one-phrase state for /api/auth_check — the phone's
    'Test connection' shows these so a missing server-side plan key is
    diagnosed from the couch, not from ssh."""
    status: Dict[str, str] = {"claude": status_label()}
    for backend in ("glm", "doubao"):
        if not is_enabled():
            status[backend] = "off"
        elif _cli_path() is None:
            status[backend] = "enabled, CLI missing"
        elif _backend_key(backend) is None:
            status[backend] = f"no key ({_BACKEND_KEY_ENVS[backend]})"
        elif backend == "glm" and _npx_path() is None:
            status[backend] = "key set, npx missing (vision MCP needs node)"
        else:
            status[backend] = "ready"
    return status


def _build_prompt(image_path: str, prompt: Optional[str] = None) -> str:
    return (
        f"Read the image file at {image_path} and analyze it.\n\n"
        f"{prompt or FOOD_DETECTION_PROMPT}"
    )


# Every analysis run passes this flag: photo, leftover and text, on all
# three backends, whichever dispatch (_append_model_and_extra_flags adds
# it). Without it `claude -p` saves each session as a .jsonl transcript
# under ~/.claude/projects/ of the user the server runs as, in a folder
# named after the run's working directory: the prompt, the photo as
# base64 and the reply. The CLI deletes a transcript only after its
# cleanupPeriodDays, 30 days by default; its own settings help says to
# use this flag "to disable transcript writes entirely".
#
# Checked offline on 2026-11-28 against the installed claude 2.1.233
# (fake token, API base on a closed localhost port, throwaway HOME, so
# no run reached a model): without the flag, each run still left a
# transcript holding the prompt, and for a stream-json image message the
# image's base64; with the flag, once or twice in a row, no file under
# HOME held either, and the repeated flag was accepted without a word.
# The repeat is avoided all the same (_extra_flags).
#
# The restaurant lookup always passed it (build_lookup_argv, which keeps
# its own literal argv). The other runs did only where .env put it in
# CLAUDE_ANALYZER_EXTRA_FLAGS, as the production VM's did.
NO_SESSION_FLAG = "--no-session-persistence"


def _extra_flags() -> list:
    """CLAUDE_ANALYZER_EXTRA_FLAGS, shlex-split into argv elements, less
    any NO_SESSION_FLAG: every analysis run passes that one already, and a
    copy from .env would only repeat it.

    A malformed value (unbalanced quote) degrades to no extra flags — the
    analyzer must keep working rather than fail every photo on a typo.
    NO_SESSION_FLAG does not depend on this value, so it stays.
    """
    raw = (os.environ.get("CLAUDE_ANALYZER_EXTRA_FLAGS") or "").strip()
    if not raw:
        return []
    try:
        flags = shlex.split(raw)
    except ValueError as e:
        log.warning(f"Ignoring malformed CLAUDE_ANALYZER_EXTRA_FLAGS: {e}")
        return []
    return [flag for flag in flags if flag != NO_SESSION_FLAG]


# The app-facing per-request choices (2026-08-05). CLAUDE-ONLY, closed
# whitelists: these values become CLI argv, so free text is never accepted
# — the endpoints 400 anything else before a CLI run exists.
CLAUDE_PLAN_MODELS = ("opus", "sonnet", "haiku", "fable")
CLAUDE_PLAN_EFFORTS = ("low", "medium", "high")


def _plan_choice(backend: str, model: Optional[str],
                 effort: Optional[str]) -> Tuple[str, str]:
    """The (model, effort) of a request that a run of [backend] is given:
    a whitelisted value on the claude backend, else "" (the server's
    default). The one rule for the argv (_append_model_and_extra_flags)
    and for the answer memo's key (_answer_memo_key), so a value the run
    ignores can never split the memo."""
    if backend != "claude":
        return "", ""
    return ((model or "").strip() if model in CLAUDE_PLAN_MODELS else "",
            effort if effort in CLAUDE_PLAN_EFFORTS else "")


def _append_model_and_extra_flags(
    cmd: list, backend: str = "claude",
    model: Optional[str] = None, effort: Optional[str] = None,
) -> None:
    """Shared argv tail: NO_SESSION_FLAG, optional --model/--effort, then
    extra flags last.

    Every argv an analysis run starts the CLI with ends in this tail: the
    stream dispatch, the Read-file path, the GLM vision path and the text
    turn (tests/test_no_session_transcripts.py finds each place that
    builds one). So NO_SESSION_FLAG is added here, before anything that
    depends on a request or on .env.

    The overrides are CLAUDE-ONLY: the vendor plans map Anthropic model
    names to their own models server-side (GLM: sonnet→glm-5.2; Doubao:
    per plan tier), and an Anthropic model id pushed at them is at best
    ignored and at worst a 400 on every photo. [model]/[effort] come from
    the API endpoints PRE-VALIDATED against the whitelists above; the env
    knob remains the owner's default when no request override arrives.
    """
    cmd.append(NO_SESSION_FLAG)

    if backend == "claude":
        chosen, chosen_effort = _plan_choice(backend, model, effort)
        if not chosen:
            chosen = (os.environ.get("CLAUDE_ANALYZER_MODEL") or "").strip()
        if chosen:
            cmd += ["--model", chosen]
        if chosen_effort:
            cmd += ["--effort", chosen_effort]
    cmd += _extra_flags()


# ─── Where a CLI run works (2026-11-28) ────────────────────────────────
#
# Every CLI process this server starts works in a private folder (mode
# 0700) in CLI_RUNS_DIR, and that folder goes with everything in it when
# the run ends, whichever way it ends:
#   * a photo, leftover or text run (the stream, Read-file and GLM vision
#     dispatches and the text turn: the runs that hold _CLI_LOCK) works
#     in one fixed folder, CLI_RUNS_DIR/run (CLI_RUN_DIR_NAME), made anew
#     and empty for each run (_cli_run_dir). The copy of the photo that
#     the Read-file and GLM paths need is made in it, under a random name.
#   * the restaurant lookup and Connect Claude's `claude setup-token` get
#     a new folder of their own for each run (mkdtemp: make_cli_work_dir).
#     setup-token makes no model call and runs outside _CLI_LOCK, and
#     scripts/lookup_smoke.py runs a lookup in a process of its own.
#
# Why one fixed folder. The CLI writes the name of its working folder
# into the instructions it sends first, which it marks for the API's
# 1-hour prompt cache ("Primary working directory: ..." in that system
# block; claude 2.1.233, checked offline). With a new folder for each
# run, that block would be new for each run: every run would write it to
# the cache and no run could read it back. With one name, the runs within
# an hour of each other share it, as they did while the stream and text
# runs all started in the service's own working directory.
#
# Why made anew for each run. One run's files must never reach the next:
# a Read-file run reads files from its folder, and the GLM path's vision
# server, which the CLI starts (through npx) in the run's folder, may
# leave files there. So before each run the folder, when it is there, is
# moved aside and removed, and a new one is made; after the run it goes
# the same way. A process of an earlier run that is still at work (a
# vision server that outlived a CLI killed at its time limit) is left in
# a removed folder, not in the new one.
#
# Why the runs folder is locked. _CLI_LOCK keeps this server's runs one
# at a time, but not those of a second server process with the same home
# (one started by hand). So the runs folder itself is locked (flock) for
# as long as a run works in CLI_RUNS_DIR/run, and a run that finds it
# locked works in a new folder of its own instead (make_cli_work_dir),
# leaving the other's folder alone.
#
# Why a private folder at all. `claude -p` skips the workspace trust
# dialog (claude --help), and the CLI reads files from where it starts.
# Checked offline on 2026-11-28 against the installed claude 2.1.233
# (fake token, API base on a closed localhost port, throwaway HOME, so no
# run reached a model):
#   * from its working directory: .claude/settings.json and
#     .claude/settings.local.json. Their hooks run (a SessionStart hook
#     ran) and their env applies. setup-token reads both too.
#   * from its working directory AND every folder above it: CLAUDE.md,
#     CLAUDE.local.md, .claude/CLAUDE.md and .claude/rules/*.md go into
#     the model's context; .claude/skills, .claude/commands and
#     .claude/agents are loaded; the servers of a .mcp.json are started,
#     also with no settings file that asks for them.
# The Read-file path used to run in the system's temporary directory,
# which on Linux is /tmp, writable by every local user: a planted
# /tmp/.claude/settings.json ran code as the service's user (who can read
# .env), and a planted /tmp/CLAUDE.md gave instructions to a run that has
# the Read tool. A fresh folder under /tmp would not be enough: the CLI
# reads /tmp/CLAUDE.md and starts /tmp/.mcp.json from below it, and npx,
# which starts the GLM path's vision server in the run's folder, runs a
# package planted in /tmp/node_modules. So the folders lie under
# CLI_RUNS_DIR, in the server's own data folder: only the service's user
# and root can write it or any folder above it.
CLI_RUNS_DIR = Path.home() / "CalorieTracker" / "logs" / "cli_runs"
# The one folder in CLI_RUNS_DIR that the photo, leftover and text runs
# work in (_cli_run_dir).
CLI_RUN_DIR_NAME = "run"
# A ct_* folder in CLI_RUNS_DIR older than this was left by a run whose
# server was killed during it, so its finally never ran (in /tmp the
# system cleared such leftovers at boot; here nothing else would). No
# run lasts nearly this long: the analysis limit is at most 600 s, a
# lookup's 300 s and a sign-in session's 600 s. What a killed photo,
# leftover or text run left in CLI_RUNS_DIR/run goes with the next such
# run, which makes that folder anew.
CLI_RUN_STALE_SECONDS = 3600


def _sweep_stale_cli_work_dirs(base: str) -> None:
    """Remove the ct_* folders in [base] older than CLI_RUN_STALE_SECONDS.
    Best effort: a folder that cannot be looked at or removed stays."""
    try:
        names = os.listdir(base)
    except OSError:
        return
    now = time.time()
    for name in names:
        if not name.startswith("ct_"):
            continue
        path = os.path.join(base, name)
        try:
            st = os.lstat(path)
        except OSError:
            continue
        if stat.S_ISDIR(st.st_mode) and \
                now - st.st_mtime > CLI_RUN_STALE_SECONDS:
            shutil.rmtree(path, ignore_errors=True)


def _keep_private(path: str) -> None:
    """Raise OSError unless [path] is a folder of this user (not a link,
    not another owner's), and set its mode back to 0700 when it is
    anything else."""
    st = os.lstat(path)
    if not stat.S_ISDIR(st.st_mode) or st.st_uid != os.geteuid():
        raise OSError(f"{path} is not a folder of this user")
    if stat.S_IMODE(st.st_mode) != 0o700:
        os.chmod(path, 0o700)


def _cli_runs_base() -> str:
    """CLI_RUNS_DIR, made when it is missing and kept at mode 0700, with
    the ct_* folders an earlier, killed server left there gone.

    Raises OSError when it cannot be made, or when it is not a folder of
    this user (a symlink, another owner): the run must not happen
    somewhere else."""
    base = str(CLI_RUNS_DIR)
    os.makedirs(base, mode=0o700, exist_ok=True)
    _keep_private(base)
    _sweep_stale_cli_work_dirs(base)
    return base


def make_cli_work_dir(prefix: str) -> str:
    """A new private folder for one CLI run: made by mkdtemp (mode 0700)
    in CLI_RUNS_DIR. For the lookup and setup-token, and for a photo,
    leftover or text run that cannot have CLI_RUNS_DIR/run
    (_cli_run_dir).

    Raises OSError as _cli_runs_base does. The caller removes the folder
    with remove_cli_work_dir once the run has ended."""
    return tempfile.mkdtemp(prefix=prefix, dir=_cli_runs_base())


def remove_cli_work_dir(path: Optional[str]) -> None:
    """Remove a folder from make_cli_work_dir with everything in it (the
    CLI, an MCP server or npx may leave files there). None is a no-op."""
    if path:
        shutil.rmtree(path, ignore_errors=True)


@contextlib.contextmanager
def _cli_work_dir(prefix: str):
    """make_cli_work_dir for the length of a with block."""
    work_dir = make_cli_work_dir(prefix)
    try:
        yield work_dir
    finally:
        remove_cli_work_dir(work_dir)


def _clear_cli_run_dir(base: str, path: str) -> None:
    """Remove [path] with everything in it, when it is there. It is moved
    aside first, into a new ct_* folder in [base]: its name is then free
    for a new folder even when something in it cannot be removed (the
    hour-old sweep tries again), and a process still at work in it is
    left in a removed folder. A link is moved, never followed.

    Raises OSError when it cannot be moved."""
    if not os.path.lexists(path):
        return
    aside = tempfile.mkdtemp(prefix="ct_old_run_", dir=base)
    try:
        os.rename(path, os.path.join(aside, CLI_RUN_DIR_NAME))
    finally:
        shutil.rmtree(aside, ignore_errors=True)


@contextlib.contextmanager
def _cli_run_dir(prefix: str):
    """The folder a photo, leftover or text run works in, for the length
    of a with block: CLI_RUNS_DIR/run, made anew (mode 0700) before the
    run and removed after it, with the runs folder locked meanwhile. The
    caller holds _CLI_LOCK.

    When another process holds the runs folder, or CLI_RUNS_DIR/run
    cannot be made anew, the run works in a new folder of its own
    instead (make_cli_work_dir([prefix])): never in a folder where
    another run's files may be. Raises OSError as _cli_runs_base does."""
    base = _cli_runs_base()
    path = os.path.join(base, CLI_RUN_DIR_NAME)
    lock = os.open(base, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        why = None
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError as e:
            why = f"another process holds {base} ({e.strerror or e})"
        else:
            try:
                _clear_cli_run_dir(base, path)
                os.mkdir(path, 0o700)
                _keep_private(path)
            except OSError as e:
                why = f"{path} could not be made anew ({e})"
        if why is not None:
            log.warning(f"Claude CLI: {why}; this run works in a new "
                        "folder of its own.")
            with _cli_work_dir(prefix) as work_dir:
                yield work_dir
            return
        try:
            yield path
        finally:
            # Never an error from here: the run is over, and its answer
            # must not be lost to the clean-up.
            try:
                _clear_cli_run_dir(base, path)
            except OSError:
                shutil.rmtree(path, ignore_errors=True)
    finally:
        os.close(lock)  # gives the lock up


def _cli_env(backend: str = "claude") -> Dict[str, str]:
    # The CLI phones home for updates/telemetry on every run; both knobs
    # shave that off (and are harmless no-ops on CLIs that predate them).
    #
    # Auto memory goes off too (CLAUDE_CODE_DISABLE_AUTO_MEMORY), and that
    # changes what every run sends the model, not only what it leaves on
    # disk. With auto memory on, as in the server code before 2026-11-28,
    # the CLI puts about 13 KB of instructions for its memory files (they
    # name MEMORY.md) into the system prompt of every -p run, also with
    # --tools "" and --no-session-persistence. Checked offline on
    # 2026-11-28 with claude 2.1.233 (fake token, API base on a closed
    # localhost port, throwaway HOME): the request body was 28,684
    # characters with it on and 15,462 with it off, and the system block
    # the CLI caches about 27,000 and 14,000, so each run sends roughly
    # 3,000 tokens fewer. It stays off because no analysis run can write
    # a memory file (no tools, or only Read or the vision tool): those
    # instructions only ever came with an empty memory. The answers may
    # still differ slightly from before. With it on, the CLI would also
    # make ~/.claude/projects/<working folder>/memory for each working
    # folder: one for CLI_RUNS_DIR/run, and one more for each folder that
    # _cli_run_dir gives a run of its own. The lookup's --safe-mode turns
    # auto memory off by itself.
    #
    # Attachments go off as well (CLAUDE_CODE_DISABLE_ATTACHMENTS). A prompt
    # holds text from outside (a text request is its caller's, a meal has a
    # name), and with them on the CLI gives "@" and a path in it a meaning of
    # its own, also with --tools "". Off, all of it is plain text. The photo
    # itself is no such attachment: the stream run sends it as an image, and
    # the Read-file and vision runs read it with their tool.
    env = dict(os.environ)
    env["DISABLE_AUTOUPDATER"] = "1"
    env["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"] = "1"
    env["CLAUDE_CODE_DISABLE_AUTO_MEMORY"] = "1"
    env["CLAUDE_CODE_DISABLE_ATTACHMENTS"] = "1"
    # The CLI's own default, 10 more tries with a longer wait before each,
    # outlasts the time limit of a run (_timeout_seconds). A service that
    # was down or overloaded then read as "timed out", and held the one
    # CLI for two minutes. 5 tries end after about 20 s with the real
    # reason, and still outlast a short failure. An operator's number wins.
    if not env.get("CLAUDE_CODE_MAX_RETRIES", "").strip():
        env["CLAUDE_CODE_MAX_RETRIES"] = "5"
    if backend in _BACKEND_BASE_URLS:
        env["ANTHROPIC_BASE_URL"] = _BACKEND_BASE_URLS[backend]
        env["ANTHROPIC_AUTH_TOKEN"] = _backend_key(backend) or ""
        # Scrub the Anthropic credentials: a vendor-plan run must never be
        # able to fall through to (and spend) the Claude subscription or an
        # API key — and the CLI prefers some of these over AUTH_TOKEN.
        env.pop("CLAUDE_CODE_OAUTH_TOKEN", None)
        env.pop("ANTHROPIC_API_KEY", None)
        # Zhipu's own Claude Code setup doc prescribes a long API timeout;
        # harmless for Ark. Never override an operator's explicit value.
        env.setdefault("API_TIMEOUT_MS", "3000000")
    return env


# ─── Keeping the CLI's program file in memory ─────────────────────────
# The CLI is one program file of about 250 MB, and a run reads most of it
# while it starts. From memory that takes under a second. From the disk of
# a small VM it takes 6 to 12: in a month of the production VM's journal a
# run within a minute of the one before needed 0.7 s to start, and one
# after ten quiet minutes or more needed 6 to 10 s (medians), which is
# about as long as the model itself needs for a meal. Meals are mostly
# photographed one at a time, hours apart, so most of them paid it. An
# iPhone's background scan gives up on its request after 22 s, so those
# seconds could also cost the answer.
#
# What empties the memory on that VM, a Google E2 machine, is its host.
# It takes up to 320 MB for a moment (the memory balloon; every ten
# minutes in the hour the VM was watched), and the kernel drops what it
# holds of files to make room (docs/SERVER_DEPLOY.md, "The first photo
# after a quiet while").
#
# So a thread reads the file from start to end again and again and throws
# the bytes away. About half of a file in use that often outlasts such a
# moment (measured on an emulated VM), and the next read brings the rest
# back. The pause between two reads is therefore about the longest time a
# photo can find the file gone: with a moment like that every ten minutes,
# 4 % of the time at 30 s, and 20 % at 240 s. While the file is in memory
# a read takes about 0.05 s on that VM. The memory is the kernel's file
# cache, which it takes back whenever a program needs it. The thread
# starts no process, makes no request and needs no sign-in.
CLI_KEEP_WARM_SECONDS_DEFAULT = 30
CLI_KEEP_WARM_SECONDS_MIN = 10
CLI_KEEP_WARM_SECONDS_MAX = 3600
CLI_WARM_CHUNK_BYTES = 1024 * 1024
# After a read the thread rests at least this many times as long as the
# read took. A read from memory is over at once, and this changes nothing.
# One from the disk takes about 6 s on that VM, and where the memory has
# no room for the file every read is one: twice a minute, they would take
# a sixth of the disk's time for nothing. This makes it a fortieth. The
# limit is for a read that seems to take hours because the machine was
# stopped in the middle of it.
_CLI_WARM_REST_TIMES = 40
_CLI_WARM_REST_SECONDS_MAX = 600
# A read this slow came from the disk, or a good part of it did.
_CLI_WARM_FROM_DISK_SECONDS = 2.0
# At most one journal line about reads from the disk in this time.
_CLI_WARM_TELL_SECONDS = 3600


def cli_keep_warm_seconds() -> int:
    """CLAUDE_CLI_KEEP_WARM_SECONDS: the pause between two reads of the
    CLI's program file (default 30, clamp 10..3600). 0 = never read. Junk
    reads as the default, and the journal says so once (_warn_knob_junk).
    An empty value is a knob left unset."""
    raw = os.environ.get("CLAUDE_CLI_KEEP_WARM_SECONDS",
                         str(CLI_KEEP_WARM_SECONDS_DEFAULT))
    try:
        value = int(raw)
    except ValueError:
        if raw.strip():
            _warn_knob_junk(
                "CLAUDE_CLI_KEEP_WARM_SECONDS", raw, _KEEP_WARM_JUNK_SEEN,
                "The CLI's program file is still read every "
                f"{CLI_KEEP_WARM_SECONDS_DEFAULT} s, the default.")
        return CLI_KEEP_WARM_SECONDS_DEFAULT
    if value <= 0:
        return 0
    return min(max(value, CLI_KEEP_WARM_SECONDS_MIN),
               CLI_KEEP_WARM_SECONDS_MAX)


def read_cli_program() -> Optional[int]:
    """Read the CLI's program file from start to end and throw the bytes
    away. Its size, or None when no CLI is installed. Raises OSError when
    the file cannot be read.

    The path is looked up each time, so a CLI that was updated meanwhile
    (the installer points a link at the new version) is the one read."""
    path = _cli_path()
    if path is None:
        return None
    total = 0
    chunk = bytearray(CLI_WARM_CHUNK_BYTES)
    with open(path, "rb", buffering=0) as program:
        while True:
            count = program.readinto(chunk)
            if not count:
                return total
            total += count


def _cli_keep_warm_loop(seconds: int, stop) -> None:
    """Read the program file now and every [seconds] until [stop] is set,
    less often while reads are slow (_CLI_WARM_REST_TIMES).

    Not while a run holds _CLI_LOCK: the program is in use then, and
    memory is at its tightest. The lock is only looked at, never taken, so
    a request that arrives during a read starts its run at once."""
    from_disk = 0  # reads from the disk since the last journal line
    told_at = None
    failure_told = False
    while True:
        pause = seconds
        if not _CLI_LOCK.locked():
            begin = time.monotonic()
            try:
                size = read_cli_program()
            except Exception as e:
                if not failure_told:
                    failure_told = True
                    log.warning("Could not keep the Claude CLI's program "
                                f"in memory: {type(e).__name__}.")
            else:
                now = time.monotonic()
                took = now - begin
                pause = max(seconds, min(_CLI_WARM_REST_TIMES * took,
                                         _CLI_WARM_REST_SECONDS_MAX))
                if size is not None and took >= _CLI_WARM_FROM_DISK_SECONDS:
                    from_disk += 1
                    if told_at is None or \
                            now - told_at >= _CLI_WARM_TELL_SECONDS:
                        times = "" if from_disk == 1 else \
                            f", {from_disk} times since the last such line"
                        log.info("The Claude CLI's program "
                                 f"({round(size / 1e6)} MB) was read back "
                                 f"from the disk in {took:.1f} s{times}.")
                        told_at = now
                        from_disk = 0
        if stop.wait(pause):
            return


def start_cli_keep_warm() -> Optional[threading.Event]:
    """Start the thread that keeps the CLI's program file in memory, and
    return the event that stops it; None when there is nothing to keep
    (the analyzer is off, no CLI is installed, or the knob is 0) or when
    the thread cannot start: the server works without it, only slower.

    A daemon thread: a stopping server does not wait for a read."""
    # The knob last: a server that has no CLI to keep is not told that its
    # program file is still read.
    if not is_configured():
        return None
    seconds = cli_keep_warm_seconds()
    if not seconds:
        return None
    stop = threading.Event()
    try:
        threading.Thread(target=_cli_keep_warm_loop, args=(seconds, stop),
                         name="cli-keep-warm", daemon=True).start()
    except RuntimeError as e:  # no room for one more thread
        log.warning(f"Could not start the cli-keep-warm thread: {e}")
        return None
    return stop


def _stream_stdin(image_bytes: bytes, prompt: Optional[str] = None) -> str:
    """One stream-json user message: the analysis prompt plus the image as a
    base64 content block. Callers pass already-normalized JPEG bytes (the
    single-decode photo pipeline), hence the fixed image/jpeg media type."""
    message = {
        "type": "user",
        "message": {
            "role": "user",
            "content": [
                {
                    "type": "text",
                    "text": "Analyze the attached image.\n\n"
                            f"{prompt or FOOD_DETECTION_PROMPT}",
                },
                {
                    "type": "image",
                    "source": {
                        "type": "base64",
                        "media_type": "image/jpeg",
                        "data": base64.b64encode(image_bytes).decode("ascii"),
                    },
                },
            ],
        },
    }
    return json.dumps(message) + "\n"


def _parse_stream_result(stdout: str) -> Optional[Dict]:
    """The LAST {"type": "result"} line of the stream-json JSONL output —
    the same envelope shape as `--output-format json` (is_error, result,
    duration_ms, duration_api_ms, num_turns). Non-JSON lines and result-less
    events (init/assistant messages, stray warnings) are tolerated noise."""
    envelope = None
    for line in (stdout or "").splitlines():
        line = line.strip()
        if not line:
            continue
        try:
            candidate = json.loads(line)
        except ValueError:
            continue
        if isinstance(candidate, dict) and candidate.get("type") == "result":
            envelope = candidate
    return envelope


def _printed_result(stdout: str) -> Optional[Dict]:
    """The envelope of a run with --output-format json: the whole output,
    or its last result line when the CLI printed something before it (a
    warning). ValueError when there is neither."""
    try:
        return json.loads(stdout or "")
    except ValueError:
        envelope = _parse_stream_result(stdout)
        if envelope is None:
            raise
        return envelope


def _run_cli(cmd: List[str], **kwargs) -> subprocess.CompletedProcess:
    """subprocess.run for the photo, leftover and text runs. An answer the
    CLI has printed counts, whatever its process does after that: when it
    does not end within the time limit, or ends with an error code, the run
    comes back as one that ended well. The answer used to be thrown away,
    and the photo paid for again at the next scan.

    Its output is read as UTF-8 whatever the service's locale, with a mark
    in place of a byte that is not: one such byte, also in a side message
    on stderr, used to cost the whole answer.
    """
    global _running_sign_in
    _running_sign_in = (
        (kwargs.get("env") or {}).get("CLAUDE_CODE_OAUTH_TOKEN") or "").strip()
    try:
        proc = subprocess.run(
            cmd, capture_output=True, text=True, encoding="utf-8",
            errors="replace", timeout=_timeout_seconds(), **kwargs)
    except subprocess.TimeoutExpired as e:
        # What was read so far, as bytes even in text mode.
        out = e.stdout or b""
        if isinstance(out, bytes):
            out = out.decode("utf-8", "replace")
        if _result_text(_parse_stream_result(out)) is None:
            raise
        log.warning("Claude CLI printed its answer and did not end; "
                    "the answer is used.")
        return subprocess.CompletedProcess(cmd, 0, out, "")
    if proc.returncode != 0 and _result_text(
            _parse_stream_result(proc.stdout)) is not None:
        log.warning(f"Claude CLI exited {proc.returncode} after its answer; "
                    "the answer is used.")
        return subprocess.CompletedProcess(cmd, 0, proc.stdout, proc.stderr)
    return proc


def _result_text(envelope) -> Optional[str]:
    """The result string of a non-error envelope; None for any other shape."""
    if not isinstance(envelope, dict) or envelope.get("is_error"):
        return None
    text = envelope.get("result")
    if not isinstance(text, str) or not text.strip():
        return None
    return text


class PlanRefused(Exception):
    """The plan itself refused this run — not a CLI-shape failure.

    Distinct from None (the run happened and answered junk) and from
    AnalyzerBusy (contention). The model is simply not served by this
    subscription right now: a usage window is exhausted, or the chosen
    model needs purchased credits the plan does not include (Fable 5 on
    a Pro plan, verified live 2026-08-06). Retrying NOW — in place OR via
    the file path — reproduces it exactly, so callers must surface the
    REASON to the user instead of a generic 'no usable result'.

    [terminal] separates the two refusals, because only one of them is
    forever (2026-10-07): a model that needs credits stays refused until
    the user switches models, but a closed usage window reopens on its
    own schedule and the photo must survive until then. The API endpoints
    answer "retry": False for the first and "retry": "later" for the
    second; the installed app burned photos on False.

    [window_closed]: the CLI says that the plan's usage window is closed
    (rate_limit_info names the window), and [resets_at] when it opens
    again (epoch seconds), None when it does not say. A 429 without that
    is not the plan's: the service limits requests for a moment.
    [window] is the CLI's name for that window, None when it gives none.
    [retry_after] is set on a refusal that is kept for the app's next
    automatic photos (_hold_closed_window): for how many more seconds
    they get this answer without a run.
    """

    def __init__(self, reason: str, terminal: bool = False,
                 window_closed: bool = False,
                 resets_at: Optional[float] = None,
                 window: Optional[str] = None):
        super().__init__(reason)
        self.reason = reason
        self.terminal = terminal
        self.window_closed = window_closed
        self.resets_at = resets_at
        self.window = window
        self.retry_after: Optional[int] = None


def _plan_refusal(stdout: str,
                  backend: str = "claude") -> Optional[PlanRefused]:
    """The PlanRefused (not raised) a stream output describes, or None.

    The CLI reports these as a terminal result envelope carrying
    is_error with an api_error_status (429), and/or a rate_limit_event
    whose errorCode is credits_required. Its own `result` text is already
    written for a human ("Fable 5 requires usage credits."), so it is
    preferred verbatim over anything we could invent.

    terminal is True only for the credits case — the errorCode says
    credits_required, or the CLI's sentence says credits — and for a model
    that the API does not know or does not give this account (404, on the
    Claude plan, whose models the app offers). Anything else
    is refused for now. window_closed is True for a rejected
    rate_limit_info that says which window of the plan it is
    (rateLimitType) or when it opens again (resetsAt), unless usage
    credits pay for the run (isUsingOverage). A 429 with neither is not:
    the service limits requests for a moment, whatever the plan has left.
    For that one the CLI writes a rejected rate_limit_info too, only
    {"status": "rejected", "isUsingOverage": false} (seen 2026-12-22 with
    CLI 2.1.354).
    """
    refused = False
    terminal = False
    window_closed = False
    message = None
    resets_at = None
    window = None
    for line in (stdout or "").splitlines():
        line = line.strip()
        if not line:
            continue
        try:
            event = json.loads(line)
        except ValueError:
            continue
        if not isinstance(event, dict):
            continue
        if event.get("type") == "rate_limit_event":
            info = event.get("rate_limit_info")
            if isinstance(info, dict):
                if info.get("errorCode") == "credits_required":
                    refused = True
                    terminal = True
                elif info.get("status") == "rejected":
                    refused = True
                    at = info.get("resetsAt")
                    if (isinstance(at, (int, float))
                            and not isinstance(at, bool)
                            and math.isfinite(at)):
                        resets_at = float(at)
                    if ((info.get("rateLimitType") or resets_at is not None)
                            and info.get("isUsingOverage") is not True):
                        window_closed = True
                        if isinstance(info.get("rateLimitType"), str):
                            window = info["rateLimitType"]
        if event.get("type") == "result" and event.get("is_error"):
            status = event.get("api_error_status")
            text = event.get("result")
            says_credits = isinstance(text, str) and "credit" in text.lower()
            if status == 429 or says_credits:
                refused = True
            if says_credits:
                terminal = True
            if isinstance(text, str) and text.strip():
                message = text.strip()
            if status == 404 and backend == "claude":
                # No such model, or not for this account: the same for every
                # photo until another is chosen. The app pauses on these
                # words (server_analyzer.dart _refusesModel).
                refused = terminal = True
                name = _MODEL_NAME_RE.search(message or "")
                message = "this plan cannot serve the selected model" + (
                    f" ({name.group(1)})" if name else "")
    if not refused:
        return None
    return PlanRefused(
        message or "this plan cannot serve the selected model right now",
        terminal=terminal, window_closed=window_closed, resets_at=resets_at,
        window=window)


def _log_cli_exit(proc) -> None:
    # Why the API or the CLI turned the run away stands in the result line.
    # The output before it starts with one long line about the session,
    # which says nothing of that.
    envelope = _parse_stream_result(proc.stdout) or {}
    words = _cli_words(envelope.get("result")) if envelope.get("is_error") \
        else None
    text = (words or proc.stderr or proc.stdout or "").strip()
    # Redact BEFORE truncating: a CLI that echoes a bad argument back into
    # stderr (e.g. "MCP config file not found: {...Z_AI_API_KEY...}") must
    # not put a plan key into the server log — and truncating first could
    # leave a recognizable key fragment straddling the cut.
    for backend in _BACKEND_KEY_ENVS:
        key = _backend_key(backend)
        if key:
            text = text.replace(key, "[redacted-plan-key]")
    snippet = text[:300]
    if "limit" in snippet.lower():
        log.warning(f"Claude CLI usage window likely exhausted: {snippet}")
    else:
        log.warning(f"Claude CLI exited {proc.returncode}: {snippet}")


# API statuses that turn away the REQUEST itself (an image the API cannot
# read, a request too large): the same request fails the same way again,
# so they stay terminal for the photo. 401 and 403 refuse the plan's
# sign-in or key instead, which the owner can put right.
_REQUEST_REFUSED_STATUSES = (400, 413)
_SIGN_IN_REFUSED_STATUSES = (401, 403)
# The CLI's words when it has no sign-in to use. It then asks no API, so
# there is no status; 2.1.354 also gives "api_error": "no_credential".
_NO_SIGN_IN_WORDS = "Not logged in"
# What the CLI says of a 403. 2.1.354: "Claude Code can't use your Claude
# subscription, usually because your plan has ended or a payment is past
# due", and "API Error: 403 Forbidden" when a page came back in place of
# the API's own answer.
_PLAN_ENDED_RE = re.compile(r"plan has ended|payment is past due", re.I)
_SIGN_IN_WORDS_RE = re.compile(r"authenticat|oauth|/login", re.I)
_MODEL_NAME_RE = re.compile(r"\(([A-Za-z0-9._:/\[\]-]{1,80})\)")
_BACKEND_NAMES = {"claude": "Claude", "glm": "GLM", "doubao": "Doubao"}
# The CLI's own words in a reason the app shows: at most this many
# characters.
_REASON_WORDS_MAX = 200


def _cli_words(text) -> Optional[str]:
    """The CLI's [text] fit for a reason the app shows: no plan key (as
    in _log_cli_exit, replaced before anything is cut), one line, at most
    _REASON_WORDS_MAX characters. None when it is not text or blank."""
    if not isinstance(text, str):
        return None
    for backend in _BACKEND_KEY_ENVS:
        key = _backend_key(backend)
        if key:
            text = text.replace(key, "[redacted-plan-key]")
    words = " ".join(text.split())
    if len(words) > _REASON_WORDS_MAX:
        words = words[:_REASON_WORDS_MAX - 3].rstrip() + "..."
    return words or None


def _claude_sign_in_refused(why: str,
                            plan: bool = False) -> AnalyzerUnavailable:
    """Keep that the run's sign-in, or with [plan] its account's plan, does
    not work, and say so. The app knows the sentences by their words
    (core/outcome_kind.dart, ui/outcome_text.dart)."""
    global _refused_sign_in, _refused_for_plan
    _refused_sign_in, _refused_for_plan = _running_sign_in, plan
    if plan:
        return AnalyzerUnavailable(
            f"the server's Claude sign-in was refused ({why}): its plan has "
            "ended or a payment is past due; renew it at claude.ai")
    return AnalyzerUnavailable(
        f"the server's Claude sign-in was refused ({why}); "
        "connect Claude again from the app")


def _unanswered(envelope, returncode: int,
                backend: str) -> Optional[AnalyzerUnavailable]:
    """Why no model answered a run that gave nothing usable, as an
    AnalyzerUnavailable (not raised). None when there IS an answer to
    judge: the model answered (blank, or junk), or the API refused the
    request itself (_REQUEST_REFUSED_STATUSES). Those stay terminal.

    [envelope] is the run's result envelope, or None when it wrote
    none; [returncode] is the CLI's exit code."""
    name = _BACKEND_NAMES.get(backend, backend)
    if isinstance(envelope, dict):
        if not envelope.get("is_error"):
            return None
        status = envelope.get("api_error_status")
        if isinstance(status, bool) or not isinstance(status, int):
            words = _cli_words(envelope.get("result"))
            if backend == "claude" and (
                    envelope.get("api_error") == "no_credential"
                    or (words or "").startswith(_NO_SIGN_IN_WORDS)):
                return _claude_sign_in_refused("not signed in")
            return AnalyzerUnavailable(
                f"the {name} run failed: {words}" if words
                else f"the {name} run failed")
        if status in _REQUEST_REFUSED_STATUSES:
            return None
        if status in _SIGN_IN_REFUSED_STATUSES:
            if backend == "claude":
                words = _cli_words(envelope.get("result")) or ""
                if status == 403 and _PLAN_ENDED_RE.search(words):
                    return _claude_sign_in_refused(f"API {status}", plan=True)
                if status == 401 or _SIGN_IN_WORDS_RE.search(words):
                    return _claude_sign_in_refused(f"API {status}")
                # A 403 of another kind, such as a proxy's or a region's.
                return AnalyzerUnavailable(
                    f"the Claude API refused the server (API {status})")
            return AnalyzerUnavailable(
                f"the server's {name} plan key was refused (API {status})")
        return AnalyzerUnavailable(
            f"the {name} API could not answer (API {status})")
    if returncode < 0:
        return AnalyzerUnavailable(
            f"the Claude CLI was stopped (signal {-returncode})")
    if returncode > 0:
        return AnalyzerUnavailable(f"the Claude CLI exited {returncode}")
    return AnalyzerUnavailable("the Claude CLI gave no result")


def _raise_unanswered(proc, backend: str, envelope=None) -> None:
    """For an API caller, after a run [proc] that gave nothing usable:
    raise why no model answered it, the plan's refusal (PlanRefused) or
    AnalyzerUnavailable. Returns when the model did answer, or the API
    refused the request itself: terminal, the caller's None.

    [envelope] is the result envelope the caller already read; None
    reads the last result line of the run's output."""
    refusal = _plan_refusal(proc.stdout, backend)
    if refusal:
        # A CLI that reports the refusal with exit 0: as if exit 1.
        log.warning(
            f"Claude plan refused the run "
            f"({'terminal' if refusal.terminal else 'usage window'})"
            f": {refusal.reason}")
        raise refusal
    if envelope is None:
        envelope = _parse_stream_result(proc.stdout)
    unanswered = _unanswered(envelope, proc.returncode, backend)
    if unanswered is not None:
        log.warning(f"No model answered the run: {unanswered.reason}")
        raise unanswered


def _service_gave_no_answer(proc, backend: str, envelope=None) -> bool:
    """Whether the failed run [proc] reached no AI service that would
    answer: down, overloaded, or the sign-in refused. The run's result says
    so, with the API's status, or with "API Error" when nothing could be
    reached. Logs why. A second run would ask the same service again.

    False when the CLI itself failed, or when the API refused the request
    (_REQUEST_REFUSED_STATUSES): a run made in another way can still work.

    [envelope] is as in _raise_unanswered."""
    if envelope is None:
        envelope = _parse_stream_result(proc.stdout)
    if envelope is None:
        return False
    unanswered = _unanswered(envelope, proc.returncode, backend)
    if unanswered is None:
        return False
    status = envelope.get("api_error_status")
    has_status = isinstance(status, int) and not isinstance(status, bool)
    if not has_status and not str(envelope.get("result")).startswith(
            ("API Error", _NO_SIGN_IN_WORDS)):
        return False
    log.warning(f"No model answered the run: {unanswered.reason}")
    return True


def _could_not_start(error: OSError) -> AnalyzerUnavailable:
    """An OSError before any CLI answer (the run's folder could not be
    made, the CLI could not be started) as an AnalyzerUnavailable. Its
    reason names the error, never a path."""
    why = error.strerror or "its run's folder could not be used"
    return AnalyzerUnavailable(
        f"the server could not start the Claude CLI ({why})")


# Larger than any number of milliseconds or tokens a run can have.
_RUN_NUMBER_LIMIT = 10 ** 15


def _whole(value) -> Optional[int]:
    """[value] as a whole number, or None for anything that is no number
    of a run: text, a list, NaN, or one past _RUN_NUMBER_LIMIT (JSON may
    hold a number of thousands of digits)."""
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return None
    return int(round(value)) if abs(value) < _RUN_NUMBER_LIMIT else None


def _run_numbers(envelope: Dict, wall: float, effort: Optional[str] = None,
                 image_bytes: Optional[int] = None) -> str:
    """Where one run's time and tokens went, for its journal line.

    start is the time outside the CLI's own count: the process start, and
    on a small VM the reading of the program file from the disk (see
    start_cli_keep_warm). cli and api are the CLI's own times, and turns=1
    is one model turn. ttft is the time to the first token; out, think,
    cached and wrote are tokens. A number this CLI did not send, or sent
    as something else, is "None" in cli, api and turns and "-" in the
    others. Numbers and the model's name only, never the prompt or the
    answer.

    The line is a report, and a report must not cost an answer: whatever
    goes wrong here, the line names the kind of error and the caller goes
    on."""
    try:
        return " ".join(_run_number_parts(envelope, wall, effort,
                                          image_bytes))
    except Exception as e:
        return f"no numbers: {type(e).__name__}"


def _run_number_parts(envelope: Dict, wall: float, effort: Optional[str],
                      image_bytes: Optional[int]) -> List[str]:
    """The name=value pairs of _run_numbers."""
    def ms(value) -> str:
        number = _whole(value)
        return "-" if number is None else f"{number}ms"

    def count(value) -> str:
        number = _whole(value)
        return "-" if number is None else str(number)

    def mapping(value) -> Dict:
        return value if isinstance(value, dict) else {}

    cli_ms = _whole(envelope.get("duration_ms"))
    start_ms = None if cli_ms is None else max(0, wall * 1000 - cli_ms)
    usage = mapping(envelope.get("usage"))
    models = mapping(envelope.get("modelUsage"))
    model = max(models, default="", key=lambda name: _whole(
        mapping(models[name]).get("outputTokens")) or 0)
    if not re.fullmatch(r"[A-Za-z0-9._:/\[\]-]{1,80}", str(model)):
        model = "-"
    thinking = mapping(usage.get("output_tokens_details"))
    parts = [
        f"start={ms(start_ms)}",
        f"cli={cli_ms}ms",
        f"api={_whole(envelope.get('duration_api_ms'))}ms",
        f"turns={_whole(envelope.get('num_turns'))}",
        f"ttft={ms(envelope.get('ttft_ms'))}",
        f"out={count(usage.get('output_tokens'))}",
        f"think={count(thinking.get('thinking_tokens'))}",
        f"cached={count(usage.get('cache_read_input_tokens'))}",
        f"wrote={count(usage.get('cache_creation_input_tokens'))}",
        f"model={model}",
        f"effort={effort or '-'}",
    ]
    if image_bytes is not None:
        parts.append(f"image={round(image_bytes / 1000)}KB")
    return parts


def _finish_analysis(
    envelope: Dict, result_text: str, start: float,
    backend: str = "claude",
    require_is_food: bool = True,
    effort: Optional[str] = None,
    image_bytes: Optional[int] = None,
) -> Optional[Dict]:
    """is_food-contract validation + success instrumentation, shared by all
    dispatch paths. None here means the MODEL answered junk — callers must
    treat it as terminal and never retry-spend on a model that answered.

    [require_is_food] False is the LEFTOVER estimation contract
    (2026-08-05): those replies are {same_meal, leftover_fraction, items}
    — still a dict, but the food gate does not apply; the app's pure
    apply layer owns every numeric clamp."""
    try:
        analysis = parse_ai_json(result_text)
    except (json.JSONDecodeError, ValueError) as e:
        # Keep the evidence: an empty reply, a rate-limit sentence and a
        # truncated object all read as "Expecting value" — the snippet is
        # what tells them apart next time (2026-09-29, 1 of 46 photos).
        snippet = repr((result_text or "")[:200])
        log.warning(f"Could not parse Claude analysis JSON: {e} "
                    f"(len={len(result_text or '')}, head={snippet})")
        return None
    if not isinstance(analysis, dict):
        log.warning("Claude analysis JSON was not an object.")
        return None
    if require_is_food and "is_food" not in analysis:
        log.warning("Claude analysis JSON missing the is_food contract.")
        return None
    # The CLI has no JSON mode, so is_food may arrive as a quoted
    # "false" — truthy downstream. Coerce to a real bool or reject.
    if require_is_food and not isinstance(analysis["is_food"], bool):
        coerced = parse_boolish(analysis["is_food"])
        if coerced is None:
            log.warning("Claude analysis is_food was not boolean-like.")
            return None
        analysis["is_food"] = coerced
    # The evidence trail for tuning without touching the model choice;
    # scripts/journal_latency_report.py reads this line.
    wall = time.time() - start
    label = _BACKEND_LABELS.get(backend, backend)
    log.info(
        f"✅ Photo analyzed by {label} in {wall:.1f}s "
        f"({_run_numbers(envelope, wall, effort, image_bytes)})."
    )
    return analysis


def _attempt_stream(
    cli: str, image_bytes: bytes, env: Dict[str, str], start: float,
    prompt: Optional[str] = None, backend: str = "claude",
    require_is_food: bool = True,
    model: Optional[str] = None, effort: Optional[str] = None,
    no_answer_raises: bool = False,
) -> Tuple[Optional[Dict], bool]:
    """Single-turn dispatch: image on stdin, no temp file, no tool turns.

    Returns (analysis, retry_via_file). retry_via_file is True only for
    CLI-shape failures — nonzero exit, no result line, unusable envelope —
    the cases an older CLI without stream-json support produces, and for a
    request that the API refused. A model that answered junk is terminal
    (None, False): retrying would double-spend the subscription for the
    same photo. So is a service that gave no answer
    (_service_gave_no_answer): the CLI has tried it again by itself, and
    the photo's next analyzer (Gemini) need not wait. A timeout raises
    AnalyzerTimeout — never a file-path retry either (it would double the
    wall clock for one photo), but the photo is fine to try again LATER.

    [no_answer_raises] is for API callers, which take no file-path
    retry: a failure that no model answered raises AnalyzerUnavailable
    (or the plan's PlanRefused) instead, the CLI that could not start
    included (_raise_unanswered); a failure with an answer to judge
    still returns (None, True)."""
    cmd = [
        cli, "-p",
        # stdin carries the image; --input-format stream-json ERRORS unless
        # the output format matches, and -p only streams with --verbose.
        "--input-format", "stream-json",
        "--output-format", "stream-json",
        "--verbose",
        "--tools", "",  # no tools: the answer must land in turn one
    ]
    _append_model_and_extra_flags(cmd, backend, model=model, effort=effort)
    try:
        # The photo, leftover and text runs' folder, even with no file to
        # put there: the run used to inherit the service's working
        # directory (see CLI_RUNS_DIR).
        with _cli_run_dir("ct_stream_") as work_dir:
            proc = _run_cli(
                cmd,
                input=_stream_stdin(image_bytes, prompt),
                cwd=work_dir,
                env=env,
            )
        if proc.returncode != 0:
            # A PLAN refusal exits nonzero too, but it is not a CLI-shape
            # failure: the file fallback would reproduce it verbatim and
            # the user needs the reason, not a retry (Fable-on-Pro,
            # 2026-08-06).
            refusal = _plan_refusal(proc.stdout, backend)
            if refusal:
                log.warning(
                    f"Claude plan refused the run "
                    f"({'terminal' if refusal.terminal else 'usage window'})"
                    f": {refusal.reason}")
                raise refusal
            _log_cli_exit(proc)
            if no_answer_raises:
                _raise_unanswered(proc, backend)
            return None, not _service_gave_no_answer(proc, backend)
        envelope = _parse_stream_result(proc.stdout)
        if envelope is None:
            log.warning("Claude CLI stream output had no result line.")
            if no_answer_raises:
                _raise_unanswered(proc, backend)
            return None, True
        text = _result_text(envelope)
        if text is None:
            log.warning("Claude CLI stream result envelope was unusable.")
            if no_answer_raises:
                _raise_unanswered(proc, backend, envelope)
            return None, not _service_gave_no_answer(proc, backend, envelope)
        return _finish_analysis(
            envelope, text, start, backend, require_is_food=require_is_food,
            effort=_plan_choice(backend, model, effort)[1],
            image_bytes=len(image_bytes)), False
    except subprocess.TimeoutExpired:
        log.warning(f"Claude CLI timed out after {_timeout_seconds()}s.")
        # Raised from inside the handler, so the catch-all below does not
        # see it (sibling clauses never catch each other's raises).
        raise AnalyzerTimeout(_timeout_seconds())
    except (PlanRefused, AnalyzerUnavailable):
        # Must reach the caller: the catch-all below would turn an
        # actionable "this plan cannot serve that model" into a silent
        # None, which is exactly the failure this class exists to end.
        raise
    except OSError as e:
        # No CLI ran: its run's folder could not be made, or the CLI
        # could not be started (no memory, a full disk).
        log.warning(f"Claude analyzer failed unexpectedly: {type(e).__name__}: {e}")
        if no_answer_raises:
            raise _could_not_start(e)
        return None, False
    except Exception as e:
        log.warning(f"Claude analyzer failed unexpectedly: {type(e).__name__}: {e}")
        return None, False


# The vision server a GLM photo runs, which npx fetches from the npm
# registry. One exact version: the name alone would run whatever was
# published last, as the server's user. Raise it on purpose, and try one
# GLM photo.
ZAI_MCP_PACKAGE = "@z_ai/mcp-server@0.1.6"


def _zai_mcp_config(key: str) -> str:
    """Inline --mcp-config JSON for Zhipu's OFFICIAL vision MCP server
    (docs.bigmodel.cn coding-plan vision-mcp doc): the coding-plan key IS
    the intended credential, Z_AI_MODE=ZHIPU selects the mainland platform."""
    return json.dumps({
        "mcpServers": {
            "zai": {
                "command": "npx",
                "args": ["-y", ZAI_MCP_PACKAGE],
                "env": {"Z_AI_API_KEY": key, "Z_AI_MODE": "ZHIPU"},
            }
        }
    })


# What a GLM photo run gets of its environment, by name. The CLI hands all
# it has to the vision server, an npm package, and the bot's token, the
# upload key and the other providers' keys are none of its business.
_GLM_VISION_ENV_KEYS = frozenset((
    "PATH", "HOME", "LANG", "LC_ALL", "LC_CTYPE", "TMPDIR",
    # From _cli_env: the plan's address and key, and the CLI's switches.
    "ANTHROPIC_BASE_URL", "ANTHROPIC_AUTH_TOKEN", "API_TIMEOUT_MS",
    "DISABLE_AUTOUPDATER", "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC",
    "CLAUDE_CODE_DISABLE_AUTO_MEMORY", "CLAUDE_CODE_DISABLE_ATTACHMENTS",
    "CLAUDE_CODE_MAX_RETRIES",
    # An owner's own: how long the CLI waits for the vision server, and
    # what node needs on this machine.
    "MCP_TIMEOUT", "MCP_TOOL_TIMEOUT", "NODE_OPTIONS", "NODE_EXTRA_CA_CERTS",
))


def _glm_vision_env(env: Dict[str, str]) -> Dict[str, str]:
    """The variables of [env] that a GLM photo run needs: the ones named
    above, and the proxy and npm settings, by which npx reaches the
    registry (both are read in capitals and in small letters)."""
    return {
        name: value for name, value in env.items()
        if name in _GLM_VISION_ENV_KEYS
        or name.lower() in ("http_proxy", "https_proxy", "all_proxy", "no_proxy")
        or name.lower().startswith("npm_config_")
    }


# A blind GLM run (the zai vision tool did not start, so no model saw the
# photo) answered an app request with the terminal "produced no usable
# result" until 2026-12-13, so one vision-tool outage marked every
# automatic photo of the backlog failed (r4contract-2). It now raises
# AnalyzerUnavailable to API callers: the endpoints' 503 "retry": "later",
# and the app keeps the photo for a later scan. A blind run also starts a
# cool-down: for GLM_BLIND_COOLDOWN_SECONDS every GLM photo request from
# the app is answered "later" at once, with no CLI run and no tool
# started, so an outage costs one plan prompt per cool-down, not one per
# photo. The first photo after it is one real attempt (requests are one at
# a time under _CLI_LOCK, and the check is made again with the lock held).
# A leftover estimate is never held back: the user starts it on the
# leftover screen and waits for it, so it always makes its run (a blind
# one answers "later" and starts the cool-down; one whose tool ran ends
# it). The no-raise path (no_answer_raises False) keeps "None → use
# Gemini" and is never refused; no production caller sends GLM there
# (Telegram photos run on the Claude plan).
GLM_BLIND_COOLDOWN_SECONDS = 600
GLM_BLIND_REASON = ("the GLM vision tool did not start; the photo is kept "
                    "and tried again later")
_GLM_BLIND_LOCK = threading.Lock()
_glm_blind_until: Optional[float] = None
# The clock the cool-down reads; tests stand in their own.
_glm_blind_clock: Callable[[], float] = time.monotonic


def _arm_glm_blind_cooldown() -> None:
    global _glm_blind_until
    with _GLM_BLIND_LOCK:
        _glm_blind_until = _glm_blind_clock() + GLM_BLIND_COOLDOWN_SECONDS


def clear_glm_blind_cooldown() -> None:
    global _glm_blind_until
    with _GLM_BLIND_LOCK:
        _glm_blind_until = None


def _refuse_glm_during_blind_cooldown() -> None:
    """AnalyzerUnavailable while the cool-down after a blind run holds."""
    with _GLM_BLIND_LOCK:
        until = _glm_blind_until
    if until is not None and _glm_blind_clock() < until:
        log.info("GLM vision cool-down after a blind run: app request "
                 "answered 'later' without a run.")
        raise AnalyzerUnavailable(GLM_BLIND_REASON)


# While the Claude plan's usage window is closed, every run is refused, and
# the phone's automatic scan offers its waiting photos again and again:
# each one started a CLI run that could only be refused. So the first
# refusal is kept, and the scan's next photos on that model get it as their
# answer at once, with no run, until the time the CLI named
# (rate_limit_info.resetsAt), CLOSED_WINDOW_SECONDS at most: a window can
# open before its time (usage credits, a larger plan), and that is the
# longest this can hold photos back then.
#
# Only photos the app marks "automatic". What the user starts and waits for
# always makes its run: a photo added by hand, a leftover estimate, typed
# text. So does the Telegram path, which keeps "None → use Gemini".
#
# Kept per chosen model, since a plan's windows can differ by model. Any
# answered run on that model ends it, and a new sign-in ends them all
# (claude_auth.apply_token_to_env).
CLOSED_WINDOW_SECONDS = 600
_CLOSED_WINDOW_LOCK = threading.Lock()
# {model: (when an automatic photo makes the next run, the refusal's words,
#          when the CLI said the window opens, in epoch seconds, or None,
#          and its name for the window, or None)}
_closed_windows: Dict[
    str, Tuple[float, str, Optional[float], Optional[str]]] = {}
# The clocks it reads, one for how long and one for resetsAt; tests stand
# in their own.
_closed_window_clock: Callable[[], float] = time.monotonic
_closed_window_wall_clock: Callable[[], float] = time.time


def _hold_closed_window(model: str, refusal: PlanRefused) -> None:
    """Keep [refusal] for the app's next automatic photos on [model]."""
    hold = float(CLOSED_WINDOW_SECONDS)
    if refusal.resets_at is not None:
        left = refusal.resets_at - _closed_window_wall_clock()
        if left > 0:
            hold = min(left, hold)
    with _CLOSED_WINDOW_LOCK:
        _closed_windows[model] = (_closed_window_clock() + hold,
                                  refusal.reason, refusal.resets_at,
                                  refusal.window)
    refusal.retry_after = math.ceil(hold)


def window_opens_at(refusal: PlanRefused) -> Optional[int]:
    """When the plan answers again after [refusal], in epoch seconds. None
    when it is not a closed usage window, or the CLI gave no time that is
    still to come."""
    at = refusal.resets_at
    if not refusal.window_closed or at is None \
            or at <= _closed_window_wall_clock():
        return None
    return int(at)


# Whose limit a closed window is, by the CLI's name for it (rateLimitType).
# The plan's weekly limit for one model leaves the other models open, so it
# is not the plan's. A name that is not here is neither.
_WINDOW_CODES = {
    "five_hour": "plan_limit",
    "seven_day": "plan_limit",
    "seven_day_opus": "model_limit",
    "seven_day_sonnet": "model_limit",
}


def window_code(refusal: PlanRefused) -> Optional[str]:
    """'plan_limit' or 'model_limit' for a closed usage window; None when it
    is not one, or not known whose."""
    if not refusal.window_closed or refusal.window is None:
        return None
    return _WINDOW_CODES.get(refusal.window)


def _refuse_while_window_closed(model: str) -> None:
    """The kept refusal of [model] (PlanRefused), while it holds."""
    with _CLOSED_WINDOW_LOCK:
        kept = _closed_windows.get(model)
    if kept is None:
        return
    until, reason, resets_at, window = kept
    left = until - _closed_window_clock()
    if left <= 0:
        return
    log.info("Claude usage window closed: automatic photo answered 'later' "
             "without a run.")
    refusal = PlanRefused(reason, window_closed=True, resets_at=resets_at,
                          window=window)
    refusal.retry_after = math.ceil(left)
    raise refusal


def _open_closed_window(model: str) -> None:
    """A run on [model] was answered: its window is open, and the sign-in
    works."""
    global _refused_sign_in
    _refused_sign_in = None
    with _CLOSED_WINDOW_LOCK:
        _closed_windows.pop(model, None)


def forget_closed_windows() -> None:
    """A new sign-in: another account's windows are its own, and what was
    refused was the old one."""
    global _refused_sign_in
    _refused_sign_in = None
    with _CLOSED_WINDOW_LOCK:
        _closed_windows.clear()


def _attempt_glm_vision(
    cli: str, image_bytes: bytes, env: Dict[str, str], start: float,
    prompt: Optional[str] = None,
    require_is_food: bool = True,
    no_answer_raises: bool = False,
    honor_cooldown: bool = False,
) -> Optional[Dict]:
    """GLM-backend photo dispatch: temp file + the official zai vision MCP.

    [no_answer_raises] as for _attempt_stream: an API caller is told why
    no model answered (the plan's PlanRefused, or AnalyzerUnavailable),
    never None for it.

    [honor_cooldown] the app's photo requests only (_food_photo_run): with
    no_answer_raises, the blind-run cool-down answers "later" without a
    run. A leftover passes False and always makes its run.

    The GLM coding-plan Anthropic endpoint is TEXT-ONLY — an image content
    block never reaches a vision model there. Zhipu's sanctioned photo path
    for plan users is their first-party vision MCP server (GLM-4.6V) reading
    a LOCAL file, so this dispatch mirrors _attempt_file's temp-file shape
    but offers ONLY the zai MCP tools — never Read — and attaches no file
    that the prompt names with "@" (_cli_env). A steered prompt could at
    worst point the vision tool at another IMAGE on this machine; it cannot
    read .env or any text secret, which is the exfiltration class the
    allow_file_fallback rule exists to stop.

    The vision server is an npm package: one fixed version of it runs
    (ZAI_MCP_PACKAGE), and of [env] the run gets what it needs
    (_glm_vision_env), not the server's other keys.
    """
    key = _backend_key("glm")
    if key is None:
        return None
    if _npx_path() is None:
        log.warning("GLM vision needs npx (node) for @z_ai/mcp-server — "
                    "not installed on this machine.")
        return None
    if no_answer_raises and honor_cooldown:
        # With _CLI_LOCK held: a photo that waited behind the one
        # attempt after a cool-down does not make a second one.
        _refuse_glm_during_blind_cooldown()
    cfg_path = None
    try:
        # A working directory that holds the image only: the image and the
        # config used to share /tmp, so the run's cwd contained the
        # plan-key file. It is the photo, leftover and text runs' folder
        # in CLI_RUNS_DIR, made anew for this run, not a folder in /tmp:
        # npx starts the vision server there and would run a package
        # planted in /tmp/node_modules, with the plan key in its
        # environment (2026-11-28).
        with _cli_run_dir("ct_glm_run_") as work_dir:
            with tempfile.NamedTemporaryFile(
                prefix="ct_glm_", suffix=".jpg", delete=False, dir=work_dir
            ) as tmp:
                tmp_path = tmp.name
                tmp.write(image_bytes)
            # The mcp-config goes through a 0600 TEMP FILE, never inline
            # argv: inline JSON put the plan key into /proc/<pid>/cmdline
            # for the whole run, and a CLI that echoes a rejected argument
            # into stderr would hand it to _log_cli_exit (review
            # 2026-07-30). The config lives OUTSIDE work_dir on purpose
            # (see above).
            with tempfile.NamedTemporaryFile(
                prefix="ct_glm_cfg_", suffix=".json", mode="w", delete=False
            ) as cfg:
                cfg_path = cfg.name
                cfg.write(_zai_mcp_config(key))

            # The prompt goes in on stdin, never in argv, which every
            # local account can read for the whole run (ps,
            # /proc/<pid>/cmdline), as with the key above: it holds the
            # dietary profile and the recent meals, or a leftover's
            # original meal (review 2026-11-12). The stream and text runs
            # do the same. As text, so with each lone surrogate as U+FFFD
            # (_utf8_safe), as the text run's.
            cmd = [
                cli, "-p",
                "--output-format", "json",
                "--mcp-config", cfg_path,
                "--allowedTools", "mcp__zai",
                # --allowedTools is an AUTO-APPROVE list, not a disable
                # list: the CLI's own tools stay available to a prompt that
                # carries caller-influenced text (the app's dietary
                # profile). This turns all of them off, also those that a
                # later CLI brings, and leaves the vision tool.
                "--tools", "",
                "--strict-mcp-config",
            ]
            _append_model_and_extra_flags(cmd, "glm")
            proc = _run_cli(
                cmd,
                input=_utf8_safe(
                    f"Use the zai vision tool to analyze the image file "
                    f"at {tmp_path}, then answer.\n\n"
                    f"{prompt or FOOD_DETECTION_PROMPT}"),
                cwd=work_dir,
                env=_glm_vision_env(env),
            )
        if proc.returncode != 0:
            _log_cli_exit(proc)
            if no_answer_raises:
                _raise_unanswered(proc, "glm")
            return None
        try:
            envelope = _printed_result(proc.stdout)
        except ValueError as e:
            log.warning(f"Could not parse GLM CLI output: {e}")
            if no_answer_raises:
                # No result to read (nothing, or not the CLI's JSON): no
                # model answered, as _attempt_stream's no result line.
                _raise_unanswered(proc, "glm")
            return None
        text = _result_text(envelope)
        if text is None:
            log.warning("GLM CLI returned an unusable result envelope.")
            if no_answer_raises:
                _raise_unanswered(proc, "glm", envelope)
            return None
        # PROVE the vision tool actually ran. If the MCP server fails
        # after launch (npm registry unreachable, startup crash) the CLI
        # continues WITHOUT the tool and the model answers about an image
        # it never saw — and the prompt's "unclear → not food" rule makes
        # that a contract-valid wrong verdict. A real tool round-trip is
        # ≥2 turns; a single-turn envelope here is a blind run.
        turns = envelope.get("num_turns")
        if not isinstance(turns, int) or turns < 2:
            log.warning(
                f"GLM vision run had no tool round-trip (num_turns={turns})"
                " — the zai MCP server likely failed to start; discarding "
                "the blind answer.")
            _arm_glm_blind_cooldown()
            if no_answer_raises:
                raise AnalyzerUnavailable(GLM_BLIND_REASON)
            return None
        # The tool ran: whatever cool-down a blind run started is over.
        clear_glm_blind_cooldown()
        return _finish_analysis(envelope, text, start, "glm",
                                require_is_food=require_is_food,
                                image_bytes=len(image_bytes))
    except subprocess.TimeoutExpired:
        log.warning(f"GLM CLI timed out after {_timeout_seconds()}s.")
        raise AnalyzerTimeout(_timeout_seconds())
    except (PlanRefused, AnalyzerUnavailable):
        raise
    except (json.JSONDecodeError, ValueError) as e:
        log.warning(f"Could not parse GLM CLI output: {e}")
        return None
    except OSError as e:
        # No CLI ran: as in _attempt_stream.
        log.warning(f"GLM analyzer failed unexpectedly: {type(e).__name__}: {e}")
        if no_answer_raises:
            raise _could_not_start(e)
        return None
    except Exception as e:
        log.warning(f"GLM analyzer failed unexpectedly: {type(e).__name__}: {e}")
        return None
    finally:
        # Whatever happened, the photo's copy and the config (it holds the
        # plan key) go. Both were made by tempfile, so mode 0600. The
        # config lies outside the run's folder and goes here. The photo
        # went with the folder (mode 0700) at the end of the with block:
        # the folder goes as a whole, since it is the run's working
        # directory, where the CLI or the vision server could leave a file
        # of its own (os.rmdir used to leave the folder and such a file
        # behind).
        if cfg_path:
            try:
                os.unlink(cfg_path)
            except OSError:
                pass


def _attempt_file(
    cli: str, image_bytes: bytes, env: Dict[str, str], start: float,
    prompt: Optional[str] = None,
    model: Optional[str] = None, effort: Optional[str] = None,
) -> Optional[Dict]:
    """Two-turn dispatch: temp image file + a Read-tool prompt. The
    compatibility fallback for CLIs without stream-json support, and the
    forced path under CLAUDE_ANALYZER_DISPATCH=file.

    The model that sees the photo, and any text in it, has a tool here, so
    the argv leaves it nothing on this server but the photo: Read is the
    only tool offered, it is approved for that one file, and dontAsk
    refuses what is not approved. No MCP server is started, and no settings
    file is read but an administrator's: a permission rule the server's
    user saved for their own sessions could approve every path. By itself
    the CLI also allows the run's folder, which holds nothing but the
    photo, and its own folder for this run under ~/.claude/projects, where
    no run saves anything. Checked offline with claude 2.1.233: the photo
    was read; .env (by its full path, ../, ~ and a link in the run's
    folder), the CLI's credentials file, the user's other sessions and
    /etc/hosts were refused.

    The run works in the photo, leftover and text runs' private folder,
    made anew for it (_cli_run_dir), which holds the image and goes with
    it at the end of the with block (CLI_RUNS_DIR). Until 2026-11-28 it
    worked in the system's temporary directory, beside the image: /tmp
    on Linux, where any local user could plant a .claude/settings.json
    or a CLAUDE.md for this run, the one that has the Read tool."""
    try:
        with _cli_run_dir("ct_file_") as work_dir:
            with tempfile.NamedTemporaryFile(
                prefix="ct_claude_", suffix=".jpg", delete=False,
                dir=work_dir
            ) as tmp:
                # A failed write (e.g. ENOSPC) still leaves the file
                # inside work_dir, which goes as a whole.
                tmp_path = tmp.name
                tmp.write(image_bytes)

            # The prompt goes in on stdin, never in argv: it holds the
            # owner's dietary profile (as on the GLM path).
            cmd = [
                cli, "-p",
                "--output-format", "json",
                "--tools", "Read",
                "--allowedTools", f"Read(./{os.path.basename(tmp_path)})",
                "--permission-mode", "dontAsk",
                "--strict-mcp-config",
                "--setting-sources", "",
            ]
            _append_model_and_extra_flags(cmd, model=model, effort=effort)
            proc = _run_cli(
                cmd,
                # By its real path: the CLI refuses the photo when a link
                # leads to the folder (a data folder on another disk).
                input=_build_prompt(os.path.realpath(tmp_path), prompt),
                cwd=work_dir,
                env=env,
            )
        if proc.returncode != 0:
            _log_cli_exit(proc)
            return None

        # `claude -p --output-format json` wraps the reply in a result envelope.
        envelope = _printed_result(proc.stdout)
        text = _result_text(envelope)
        if text is None:
            log.warning("Claude CLI returned an unusable result envelope.")
            return None
        return _finish_analysis(
            envelope, text, start,
            effort=_plan_choice("claude", model, effort)[1],
            image_bytes=len(image_bytes))
    except subprocess.TimeoutExpired:
        log.warning(f"Claude CLI timed out after {_timeout_seconds()}s.")
        raise AnalyzerTimeout(_timeout_seconds())
    except (json.JSONDecodeError, ValueError) as e:
        log.warning(f"Could not parse Claude CLI output: {e}")
        return None
    except Exception as e:
        log.warning(f"Claude analyzer failed unexpectedly: {type(e).__name__}: {e}")
        return None


# ─── The answer memo: an app photo sent again (2026-11-28) ────────────
#
# Why. An iPhone background scan gives up on its request 22 s after the
# scan began (iosRunDeadline in the app's background_glue.dart), and the
# open app's scan stops when its user leaves it. The server cannot see a
# phone hang up: werkzeug runs the view to its end and only then finds
# the connection gone. So the analysis was finished and its answer thrown
# away, and a phone that sent the same photo again soon paid for a second
# full run on the owner's plan: the open app's scan when its user came
# back, the app's own retry seconds later, a copy that waited behind its
# first. One background scan to the next is usually not soon: as each
# background run starts, workmanager_apple asks iOS for the next one no
# sooner than AppDelegate.swift's 30 minutes later, past the default
# window, so that send is a run of its own. Each start of the app asks
# iOS again with no wait, though (enableBackgroundScan registers the task
# again with no initialDelay), so a background scan soon after the app
# was opened can be answered from memory too.
#
# What. The answer of each app photo or leftover analysis that succeeded
# is kept in memory for answer_memo_seconds() (default 600), at most
# ANSWER_MEMO_MAX_ENTRIES of them, the oldest dropped first. A request
# that is the same in everything that goes into the run gets that answer
# as it is (the endpoint's usual 200 body) and no CLI run. It is looked up
# twice: before the request waits for the CLI (a hit takes no lock and is
# no waiter), and again once the request holds the lock (a duplicate that
# waited behind its own first run does not start a second one).
#
# The key is a SHA-256 over what goes into the run and over nothing else:
# the kind of analysis, the endpoint and which of the two upload keys
# authenticated the request (memo_scope), the backend, the model and
# effort the run is given (_plan_choice), whether the Read-tool path is
# allowed, the prompt as composed (the profile, the recent meals and the
# reply language are all in it) and the image bytes as the analyzer gets
# them. What a caller sends and the server ignores (an unknown field, a
# blank profile, the client header) is not in it. The server's own
# settings are not in it. Those in its .env change with a restart, which
# empties the memo. Two things can change while it runs and leave the
# memo as it is: the CLI binary, looked up again for each run
# (_cli_path), and the CLI's own stored login (used when no token is in
# the environment), which can be signed in again on the server. An
# answer kept from before either is handed out until its time is up, as
# it would have been a moment before the change.
#
# The plan's token can change while the server runs too, with a sign-in
# from the phone (claude_auth.apply_token_to_env), and that empties the
# memo (clear_answer_memo), since the new token may be another account
# with another default model. A run that began before the sign-in keeps
# no answer: it reads _ANSWER_MEMO_EPOCH with the CLI's lock held, just
# before it reads the token (_cli_env), and _remember_answer keeps
# nothing once a clear has moved the epoch on since. The epoch is not in
# the key, so a request that waited across the sign-in and ran after it
# is kept for the copies that come after it. (Review 2026-11-28: the
# epoch used to be read when a request arrived and be part of its key. A
# copy that waited across a sign-in then got its first copy's old-token
# answer, and a request that waited across one and then ran was kept
# under a key that no later request made.)
#
# The memo keeps only the hash and the answer: never the photo, never on
# disk, never in a log. The journal's line for a hit says how old the
# answer is, nothing more. Telegram and /upload photos and text requests
# pass no memo_scope and never use it (a person may type the same words
# twice on purpose).
ANSWER_MEMO_SECONDS_DEFAULT = 600
ANSWER_MEMO_SECONDS_MAX = 3600
# One analysis takes 8-15 s, so 64 answers are 8 to 16 minutes of
# analyses back to back: about the default window. Each is a small JSON
# object.
ANSWER_MEMO_MAX_ENTRIES = 64
_ANSWER_MEMO_KEY_VERSION = "chopstats answer memo 1"

# key (SHA-256 digest) -> (_memo_clock() when stored, the answer)
_ANSWER_MEMO: "OrderedDict[bytes, Tuple[float, Dict]]" = OrderedDict()
_ANSWER_MEMO_LOCK = threading.Lock()
# clear_answer_memo moves it on; a run's answer is kept only under the
# epoch the run began in (_remember_answer).
_ANSWER_MEMO_EPOCH = 0


def _memo_clock() -> float:
    """The memo's clock, in seconds (monotonic). A function of its own so
    that a test can move time on without waiting for it."""
    return time.monotonic()


def answer_memo_seconds() -> int:
    """CLAUDE_API_ANSWER_MEMO_SECONDS: how long the answer of an app photo
    or leftover analysis is kept for the same request sent again (default
    600, clamp 0..3600). 0 = off: nothing is kept and nothing is looked
    up. Junk reads as the default, and the journal says so once
    (_warn_knob_junk). An empty value is a knob left unset."""
    raw = os.environ.get("CLAUDE_API_ANSWER_MEMO_SECONDS",
                         str(ANSWER_MEMO_SECONDS_DEFAULT))
    try:
        value = int(raw)
    except ValueError:
        if raw.strip():
            _warn_knob_junk(
                "CLAUDE_API_ANSWER_MEMO_SECONDS", raw, _ANSWER_MEMO_JUNK_SEEN,
                "Answers are still kept for its default, "
                f"{ANSWER_MEMO_SECONDS_DEFAULT} s.")
        return ANSWER_MEMO_SECONDS_DEFAULT
    return min(max(value, 0), ANSWER_MEMO_SECONDS_MAX)


def _answer_memo_key(kind: str, scope: Optional[Tuple[str, ...]],
                     image_bytes: bytes, prompt: str, backend: str,
                     model: Optional[str], effort: Optional[str],
                     read_fallback: bool) -> Optional[bytes]:
    """The memo key of one run (the section comment says what is in it),
    or None when the caller passed no [scope]: then there is no memo for
    the call."""
    if scope is None:
        return None
    chosen_model, chosen_effort = _plan_choice(backend, model, effort)
    digest = hashlib.sha256()

    def part(value) -> None:
        # Each part with its length in front, so that two different
        # requests can never run together into the same bytes.
        # surrogatepass: caller text can hold a lone surrogate (JSON
        # carries one as an escape), which strict UTF-8 refuses to encode.
        # This encodes every str, and two different ones never alike.
        data = value if isinstance(value, bytes) else str(value).encode(
            "utf-8", "surrogatepass")
        digest.update(len(data).to_bytes(8, "big"))
        digest.update(data)

    part(_ANSWER_MEMO_KEY_VERSION)
    part(kind)
    part(len(scope))
    for item in scope:
        part(item)
    part(backend)
    part(chosen_model)
    part(chosen_effort)
    part("read fallback" if read_fallback else "no read fallback")
    part(prompt)
    part(image_bytes)
    return digest.digest()


def _remembered_answer(key: Optional[bytes], kind: str) -> Optional[Dict]:
    """The answer kept under [key] if it is no older than
    answer_memo_seconds(), as a copy, with one journal line that says how
    old it is; else None. An entry past the limit is dropped here."""
    if key is None:
        return None
    limit = answer_memo_seconds()
    if limit <= 0:
        return None
    with _ANSWER_MEMO_LOCK:
        entry = _ANSWER_MEMO.get(key)
        if entry is None:
            return None
        stored_at, kept = entry
        # The clock is read with the lock held. Read before it, a store
        # that took the lock first looked younger than "now", and its
        # answer was dropped as if it came from the future (review
        # 2026-11-28).
        age = _memo_clock() - stored_at
        if age < 0 or age > limit:
            del _ANSWER_MEMO[key]
            return None
        answer = copy.deepcopy(kept)
    # A second lookup runs with _CLI_LOCK held, and the caller's finally
    # gives it back; still, an answer in hand is not lost to a logger.
    try:
        log.info(f"Answered from memory — app {kind} request: the answer is "
                 f"{age:.0f} s old, and the CLI did not run.")
    except Exception:
        pass
    return answer


def _remember_answer(key: Optional[bytes], answer, epoch: int) -> None:
    """Keep a copy of [answer] under [key]: a successful analysis only, a
    non-empty dict (a busy, refused or timed-out request raised before
    this, and an empty one is None). Called as the run returns, before the
    endpoint answers, so it happens also when the phone has gone. The
    oldest entries go first: those past the limit, then any past
    ANSWER_MEMO_MAX_ENTRIES.

    [epoch] is _ANSWER_MEMO_EPOCH as the run read it, before it read the
    plan's token. When a clear has moved the epoch on since (a sign-in
    from the phone), the run may have had the old token, and nothing is
    kept."""
    if key is None or not isinstance(answer, dict) or not answer:
        return
    limit = answer_memo_seconds()
    if limit <= 0:
        return
    try:
        kept = copy.deepcopy(answer)
    except Exception as e:  # pragma: no cover - parsed JSON always copies
        # The request keeps its answer; the memo does without this one.
        log.warning(f"Answer memo: an answer could not be kept "
                    f"({type(e).__name__}).")
        return
    with _ANSWER_MEMO_LOCK:
        # Checked with the lock held, which clear_answer_memo takes to
        # move the epoch on: a clear is either before this check, and
        # nothing is kept, or after the store, and empties it.
        if epoch != _ANSWER_MEMO_EPOCH:
            return
        # With the lock held, as in _remembered_answer: the memo is then
        # oldest first in time as well as in order, and the pruning below
        # can stop at the first answer still in time.
        now = _memo_clock()
        _ANSWER_MEMO.pop(key, None)
        _ANSWER_MEMO[key] = (now, kept)
        while _ANSWER_MEMO:
            oldest, (stored_at, _) = next(iter(_ANSWER_MEMO.items()))
            if (len(_ANSWER_MEMO) > ANSWER_MEMO_MAX_ENTRIES
                    or now - stored_at > limit):
                del _ANSWER_MEMO[oldest]
            else:
                break


def clear_answer_memo() -> None:
    """Forget every kept answer, and keep none from a run that began
    before this: the epoch moves on, and _remember_answer keeps nothing
    for a run that read the one before. A run that begins after this is
    kept as usual. A sign-in from the phone calls this once the new token
    is set (claude_auth.apply_token_to_env), and so do the tests; a
    restart does the same."""
    global _ANSWER_MEMO_EPOCH
    with _ANSWER_MEMO_LOCK:
        _ANSWER_MEMO.clear()
        _ANSWER_MEMO_EPOCH += 1


# A UTF-16 surrogate code point. Python text holds one alone where JSON
# carried one as an escape (\ud83c), which strict UTF-8 cannot encode.
_SURROGATE_RE = re.compile("[\ud800-\udfff]")


def _utf8_safe(text: str) -> str:
    """[text] with each lone surrogate as U+FFFD, the character a UTF-8
    reader puts for what it cannot read; all else as it is. The app's
    jsonEncode writes one for a string cut inside an emoji. subprocess
    encodes stdin text as strict UTF-8, so the text request, and a GLM
    photo or leftover, failed after its CLI had started, with retry:
    false (2026-12-12); the stream run's stdin is JSON, which escapes
    it."""
    return _SURROGATE_RE.sub("�", text)


def analyze_text_prompt(prompt: str, backend: str = "claude",
                        model: Optional[str] = None,
                        effort: Optional[str] = None,
                        raise_on_busy: bool = False) -> Optional[Dict]:
    """Run an arbitrary JSON-answering prompt through the CLI (subscription).

    Used by the app-facing /api/text_intent endpoint so the phone's NL
    corrections cost no API money either. Same discipline as the photo path:
    single turn, no tools, serialized by _CLI_LOCK, and a contended CLI
    returns None (caller decides) rather than queueing behind a 120 s
    photo run — or, for the endpoint (raise_on_busy), waits its short
    turn and then raises AnalyzerBusy (_cli_for_request). Text works on
    ALL three backends: the vendor plans' Anthropic endpoints are
    text-native.
    """
    if backend not in SUBSCRIPTION_BACKENDS:
        return None
    if not backend_available(backend):
        return None
    cli = _cli_path()
    if cli is None or not (prompt or "").strip():
        return None
    if not _cli_for_request(raise_on_busy, "text",
                            "text intent declined."):
        return None
    start = time.time()
    try:
        # The CLI takes a prompt that begins with "/" as one of its own
        # commands, also with -p. Only this run's prompt begins with its
        # caller's words, so this run has the commands off.
        # stream-json, as for a photo: with json the CLI prints the result
        # alone, without the event that says which usage window is closed and
        # when it opens, so the phone could not say it for typed words
        # (2026-12-26, seen with CLI 2.1.354).
        cmd = [cli, "-p", "--output-format", "stream-json", "--verbose",
               "--tools", "", "--disable-slash-commands"]
        _append_model_and_extra_flags(cmd, backend, model=model,
                                      effort=effort)
        # The photo, leftover and text runs' folder (see CLI_RUNS_DIR): it
        # used to inherit the service's working directory.
        with _cli_run_dir("ct_text_") as work_dir:
            proc = _run_cli(
                cmd,
                input=_utf8_safe(prompt),
                cwd=work_dir,
                env=_cli_env(backend),
            )
        if proc.returncode != 0:
            # The plan's own refusal (a closed usage window, or a model
            # that needs credits) is said once, in the CLI's words, like
            # the photo path does: a generic "no usable result" hid the
            # reset time (review 1.7.0).
            refusal = _plan_refusal(proc.stdout, backend)
            if refusal:
                log.warning(
                    f"Claude plan refused the text intent "
                    f"({'terminal' if refusal.terminal else 'usage window'})"
                    f": {refusal.reason}")
                if raise_on_busy:
                    raise refusal
                return None
            _log_cli_exit(proc)
            if raise_on_busy:
                _raise_unanswered(proc, backend)
            return None
        envelope = _parse_stream_result(proc.stdout)
        if envelope is None:
            log.warning("Claude CLI text output had no result line.")
            if raise_on_busy:
                # No result to read (nothing, or not the CLI's JSON): no
                # model answered, as on the photo path.
                _raise_unanswered(proc, backend)
            return None
        text = _result_text(envelope)
        if text is None:
            log.warning("Claude CLI text envelope was unusable.")
            if raise_on_busy:
                _raise_unanswered(proc, backend, envelope)
            return None
        if backend == "claude":
            _open_closed_window(_plan_choice(backend, model, effort)[0])
        parsed = parse_ai_json(text)
        if not isinstance(parsed, (dict, list)):
            log.warning("Claude text reply was not a JSON object/array.")
            return None
        wall = time.time() - start
        log.info(
            f"Claude text intent ok in {wall:.1f}s "
            f"({_run_numbers(envelope, wall, _plan_choice(backend, model, effort)[1])})."
        )
        return {"result": parsed}
    except (PlanRefused, AnalyzerUnavailable):
        raise
    except subprocess.TimeoutExpired:
        log.warning(f"Claude CLI text intent timed out after {_timeout_seconds()}s.")
        if raise_on_busy:
            raise AnalyzerTimeout(_timeout_seconds())
        return None
    except OSError as e:
        # No CLI ran: as in _attempt_stream.
        log.warning(f"Claude text intent failed: {type(e).__name__}: {e}")
        if raise_on_busy:
            raise _could_not_start(e)
        return None
    except Exception as e:
        log.warning(f"Claude text intent failed: {type(e).__name__}: {e}")
        return None
    finally:
        _CLI_LOCK.release()


def analyze_leftover_photo(
    image_bytes: bytes,
    prompt: str,
    backend: str = "claude",
    raise_on_busy: bool = False,
    model: Optional[str] = None,
    effort: Optional[str] = None,
    memo_scope: Optional[Tuple[str, ...]] = None,
) -> Optional[Dict]:
    """Estimate leftover fractions for a previously analyzed meal.

    [prompt] is ALWAYS composed server-side (the leftover template plus a
    re-sanitized compact original analysis) — and this path NEVER takes
    the Read-tool file fallback: the embedded original analysis came over
    the network, so the exfiltration rule for analyze_food_photo applies
    with no exceptions. The reply skips the is_food gate (leftover
    contract); every numeric clamp lives in the app's pure apply layer.

    [memo_scope] as for analyze_food_photo: the app's endpoint passes it,
    and the same leftover request sent again within answer_memo_seconds()
    gets the answer already worked out.
    """
    if backend not in SUBSCRIPTION_BACKENDS:
        return None
    if not backend_available(backend, for_photo=True):
        return None
    cli = _cli_path()
    if cli is None or not image_bytes or not (prompt or "").strip():
        return None
    memo_key = _answer_memo_key("leftover", memo_scope, image_bytes, prompt,
                                backend, model, effort, read_fallback=False)
    remembered = _remembered_answer(memo_key, "leftover")
    if remembered is not None:
        return remembered  # no lock taken, no waiter counted
    # No blind-run cool-down here: the user started this estimate and waits
    # for it, so it always makes its run (_attempt_glm_vision).
    if not _cli_for_request(raise_on_busy, "leftover",
                            "leftover estimation declined."):
        return None
    try:
        # Again with the lock held: the run this request waited behind
        # may have been its own first copy.
        remembered = _remembered_answer(memo_key, "leftover")
        if remembered is not None:
            return remembered
        # Before _cli_env reads the plan's token, never after: a sign-in
        # sets the token and then moves the epoch, so a run that reads the
        # new epoch here reads the new token below.
        epoch = _ANSWER_MEMO_EPOCH
        start = time.time()
        env = _cli_env(backend)
        if backend == "glm":
            analysis = _attempt_glm_vision(cli, image_bytes, env, start,
                                           prompt, require_is_food=False,
                                           no_answer_raises=raise_on_busy)
        else:
            try:
                analysis, _retry = _attempt_stream(
                    cli, image_bytes, env, start, prompt, backend,
                    require_is_food=False, model=model, effort=effort,
                    no_answer_raises=raise_on_busy)
            except PlanRefused:
                if raise_on_busy:
                    raise
                return None
        if backend == "claude" and analysis is not None:
            _open_closed_window(_plan_choice(backend, model, effort)[0])
        _remember_answer(memo_key, analysis, epoch)
        return analysis
    except AnalyzerTimeout:
        # Same opt-in as PlanRefused: only the API endpoints want the
        # distinct signal; every other caller keeps None.
        if raise_on_busy:
            raise
        return None
    finally:
        _CLI_LOCK.release()


def _food_photo_run(
    cli: str, image_bytes: bytes, prompt: Optional[str],
    allow_file_fallback: bool, backend: str, raise_on_busy: bool,
    model: Optional[str], effort: Optional[str],
) -> Optional[Dict]:
    """One photo run, with _CLI_LOCK held by analyze_food_photo (which
    also turns AnalyzerTimeout into None for callers without
    raise_on_busy): the GLM vision path, the Doubao stream, or the stream
    with its file fallback. A run that no model answered raises
    AnalyzerUnavailable to raise_on_busy callers only, which never take
    the file fallback."""
    start = time.time()
    env = _cli_env(backend)
    if backend == "glm":
        # Text-only Anthropic endpoint: the stream dispatch cannot
        # carry the image; the vision MCP path is the ONLY photo path.
        return _attempt_glm_vision(cli, image_bytes, env, start, prompt,
                                   no_answer_raises=raise_on_busy,
                                   honor_cooldown=True)
    if backend == "doubao":
        try:
            analysis, _ = _attempt_stream(
                cli, image_bytes, env, start, prompt, backend,
                no_answer_raises=raise_on_busy)
        except PlanRefused:
            if raise_on_busy:
                raise
            return None
        return analysis
    # A caller-influenced prompt (allow_file_fallback=False) always takes
    # the tools-off stream dispatch, even under the 'file' rollback knob:
    # the Read-enabled path must never see network text.
    if _dispatch_mode() == "stream" or not allow_file_fallback:
        try:
            analysis, retry_via_file = _attempt_stream(
                cli, image_bytes, env, start, prompt,
                model=model, effort=effort,
                no_answer_raises=raise_on_busy and not allow_file_fallback)
        except PlanRefused:
            # Only API callers want the reason; the Telegram path keeps
            # its documented "None -> fall back to Gemini" contract.
            if raise_on_busy:
                raise
            return None
        if not retry_via_file:
            return analysis
        if not allow_file_fallback:
            # Caller-influenced prompt: refuse the Read-enabled path.
            log.warning(
                "Claude stream dispatch failed for an API-originated "
                "request — NOT falling back to the Read-tool path."
            )
            return None
        log.warning(
            "Claude stream-json dispatch failed — retrying once via the "
            "two-turn Read-file path."
        )
    return _attempt_file(cli, image_bytes, env, start, prompt,
                         model=model, effort=effort)


def analyze_food_photo(
    image_bytes: bytes,
    prompt: Optional[str] = None,
    allow_file_fallback: bool = True,
    backend: str = "claude",
    raise_on_busy: bool = False,
    model: Optional[str] = None,
    effort: Optional[str] = None,
    memo_scope: Optional[Tuple[str, ...]] = None,
    automatic: bool = False,
) -> Optional[Dict]:
    """Analyze a food photo via the Claude Code CLI; None means 'use Gemini'.

    [prompt] overrides the built-in FOOD_DETECTION_PROMPT (the API endpoint
    composes one from the app's dietary profile).

    [memo_scope] turns the answer memo on for this call (the section above
    analyze_text_prompt): the endpoint and which upload key authenticated
    the request, the caller's part of the memo key. The same request sent
    again within answer_memo_seconds() then gets the answer already worked
    out, without a run. Only the app's endpoints pass it; None (Telegram,
    /upload) keeps every call a run of its own.

    [automatic]: the app's scan found the photo and nobody waits for the
    answer. While the Claude plan's usage window is closed it gets the
    refusal that is kept (_refuse_while_window_closed), without a run.

    [allow_file_fallback] MUST be False whenever any part of the prompt came
    from a network caller. The stream dispatch runs with `--tools ""`, but
    the file fallback necessarily enables the Read tool to load the temp
    image. That run may read the image alone (_attempt_file), but only the
    CLI's own permission check keeps it to that; text from the network
    gets no tool at all. Reaching the fallback does not even need the
    rollback knob: a prompt that produces no output makes the stream
    attempt look like a CLI-shape failure.

    [backend] selects whose subscription pays: 'claude' (default, the
    existing path), 'glm' (coding plan; photos via the official vision MCP),
    or 'doubao' (agent plan; stream dispatch only — its Read-file fallback
    is refused unconditionally since image-block support there is already
    the experiment, and a Read-enabled retry adds the exfiltration surface
    on top of an unknown).
    """
    if backend not in SUBSCRIPTION_BACKENDS:
        return None
    if not backend_available(backend, for_photo=True):
        return None
    cli = _cli_path()
    if cli is None or not image_bytes:
        return None

    memo_key = _answer_memo_key(
        "photo", memo_scope, image_bytes, prompt or FOOD_DETECTION_PROMPT,
        backend, model, effort, read_fallback=allow_file_fallback)
    remembered = _remembered_answer(memo_key, "photo")
    if remembered is not None:
        return remembered  # no lock taken, no waiter counted

    # Contended-CLI bypass: another photo already owns the (up to 120s) CLI
    # run. Don't queue behind it — Gemini answers this photo in seconds.
    # Default False keeps the TELEGRAM contract ("None → use Gemini")
    # byte-identical; only the API endpoints opt in, because only they
    # need to tell the app "retry in seconds" from "do not retry" — and
    # only their requests, which have no Gemini, wait a short turn for
    # the CLI before they are told so (_cli_for_request).
    if backend == "glm" and raise_on_busy:
        _refuse_glm_during_blind_cooldown()  # at once, no wait for the CLI
    app_on_claude = raise_on_busy and backend == "claude"
    held_back = app_on_claude and automatic
    chosen_model = _plan_choice(backend, model, effort)[0]
    if held_back:
        _refuse_while_window_closed(chosen_model)  # at once, as above
    if not _cli_for_request(raise_on_busy, "photo",
                            "falling back to Gemini for this photo."):
        return None

    # One photo = one CLI occupancy: the lock is held across BOTH attempts
    # of the stream→file fallback chain, so a burst can never stack the
    # memory-heavy CLI even mid-fallback.
    try:
        # Again with the lock held: the run this request waited behind
        # may have been its own first copy.
        remembered = _remembered_answer(memo_key, "photo")
        if remembered is not None:
            return remembered
        if held_back:
            # And here: that run may have found the window closed.
            _refuse_while_window_closed(chosen_model)
        # Before _food_photo_run reads the plan's token (_cli_env), never
        # after: as in analyze_leftover_photo.
        epoch = _ANSWER_MEMO_EPOCH
        try:
            analysis = _food_photo_run(cli, image_bytes, prompt,
                                       allow_file_fallback, backend,
                                       raise_on_busy, model, effort)
        except PlanRefused as refusal:
            # Only what the CLI calls the plan's window. Not once a sign-in
            # moved the epoch: the refusal is the window of the account the
            # run started with.
            if (app_on_claude and refusal.window_closed
                    and not refusal.terminal
                    and epoch == _ANSWER_MEMO_EPOCH):
                _hold_closed_window(chosen_model, refusal)
            raise
        if backend == "claude" and analysis is not None:
            _open_closed_window(chosen_model)
        _remember_answer(memo_key, analysis, epoch)
        return analysis
    except AnalyzerTimeout:
        # Every dispatch (stream, file, GLM vision) raises this on the
        # wall-clock limit. Only API callers want it as a signal — the
        # Telegram path keeps "None -> fall back to Gemini" — and no
        # dispatch is retried after it: the lock was held for the full
        # limit already.
        if raise_on_busy:
            raise
        return None
    finally:
        _CLI_LOCK.release()


# ─── Restaurant lookup (R3a): WebSearch-only runner, streaming init guard ──
#
# The ONLY CLI path that gets a network tool, so every part of it is
# pinned here rather than shared with the photo/text paths:
#   * argv: build_lookup_argv — one builder, never CLAUDE_ANALYZER_EXTRA_FLAGS
#     or a caller-chosen flag; the prompt goes in on stdin;
#   * env: exactly LOOKUP_ENV_KEYS plus three fixed switches — no upload
#     key, plan key or API key reaches a process that reads web pages, and
#     "@" and a path in a dish name attach no file (_cli_env says why);
#   * the first stdout line must be the system/init event and match
#     LOOKUP_INIT_EXPECT, or the process group is SIGKILLed before another
#     line is read. Only system/ui_invalidate lines may come before it:
#     claude 2.1.354 asks its own screen to redraw with one, and it says
#     nothing about the run. That version also lists the plugins that are
#     part of its program (_built_in_plugin); any other is a kill. Verified on 2026-10-23 against the installed
#     claude 2.1.233 with this exact argv (offline: fake token, API base
#     on a closed localhost port): tools == [StructuredOutput, WebSearch]
#     (--json-schema adds StructuredOutput), mcp_servers == [],
#     plugins == [], permissionMode dontAsk, memory_paths absent under
#     --safe-mode (present without it), apiKeySource "none" with
#     CLAUDE_CODE_OAUTH_TOKEN set, init 1.2 s after spawn;
#   * a tool_use for any other tool later in the stream is also a kill;
#   * cited URLs come only from the structured WebSearch link list, never
#     from model-written text;
#   * its own logging: status, verdict, duration and counts. Never the
#     prompt, queries, URLs or output — those hold restaurant and dish
#     names (_finish_analysis / _log_cli_exit are never called here).

LOOKUP_DISALLOWED_TOOLS = ("Bash,Read,Write,Edit,Glob,Grep,LS,WebFetch,"
                           "NotebookEdit,Task,mcp__*")
LOOKUP_INIT_EXPECT = {
    "tools": frozenset({"WebSearch", "StructuredOutput"}),
    "mcp_servers": [],
    "permissionMode": "dontAsk",
    "absent": ("memory_paths",),
}
LOOKUP_KEY_SOURCES_DEFAULT = ("none",)
LOOKUP_ENV_KEYS = ("PATH", "HOME", "LANG", "CLAUDE_CODE_OAUTH_TOKEN")
LOOKUP_MODEL_DEFAULT = "sonnet"
LOOKUP_TIMEOUT_SECONDS_DEFAULT = 180  # for CLAUDE_LOOKUP_TIMEOUT_SECONDS
LOOKUP_INIT_DEADLINE_SECONDS = 10  # default for CLAUDE_LOOKUP_INIT_SECONDS
LOOKUP_READ_SLICE_SECONDS = 0.25  # how often a blocked read checks cancel
LOOKUP_EXIT_GRACE_SECONDS = 5
LOOKUP_MAX_OUTPUT_BYTES = 8 * 1024 * 1024
LOOKUP_MAX_LINE_BYTES = 2 * 1024 * 1024
LOOKUP_EVIDENCE_TEXT_CAP = 4000
LOOKUP_MAX_URLS = 20
LOOKUP_URL_CAP = 500

_lookup_log = logging.getLogger("claude_analyzer.lookup")
_LOOKUP_MODEL_RE = re.compile(r"^[A-Za-z0-9._\[\]-]{1,64}$")
_LOOKUP_CODE_RE = re.compile(r"^[a-z_]{1,40}$")
_LINKS_PREFIX = "Links: "


def lookup_model() -> str:
    """CLAUDE_LOOKUP_MODEL (default 'sonnet'); anything that is not a
    plain model name/alias falls back to the default — it becomes argv.
    'haiku' uses less plan usage but was wrong on build-your-own items
    in the first live runs (2026-11-05: sonnet 4 of 4 lookups correct,
    haiku 2 of 4)."""
    raw = (os.environ.get("CLAUDE_LOOKUP_MODEL") or "").strip()
    return raw if raw and _LOOKUP_MODEL_RE.match(raw) else LOOKUP_MODEL_DEFAULT


def lookup_timeout_seconds() -> int:
    """CLAUDE_LOOKUP_TIMEOUT_SECONDS: the wall clock one lookup may take
    (default 180, clamp 20..300). A lookup took about 25-135 s in the
    first live runs (2026-11-05)."""
    try:
        value = int(os.environ.get("CLAUDE_LOOKUP_TIMEOUT_SECONDS",
                                   str(LOOKUP_TIMEOUT_SECONDS_DEFAULT)))
    except ValueError:
        return LOOKUP_TIMEOUT_SECONDS_DEFAULT
    return min(max(value, 20), 300)


def lookup_init_deadline_seconds() -> float:
    """CLAUDE_LOOKUP_INIT_SECONDS: how long the CLI may take to print its
    init event (default 10, clamp 5..30) — a cold Node start on a small
    VM can be slow; the smoke script prints the measured latency."""
    raw = os.environ.get("CLAUDE_LOOKUP_INIT_SECONDS")
    if raw is None or not raw.strip():
        return LOOKUP_INIT_DEADLINE_SECONDS
    try:
        value = int(raw)
    except ValueError:
        return LOOKUP_INIT_DEADLINE_SECONDS
    return min(max(value, 5), 30)


def lookup_key_sources() -> frozenset:
    """apiKeySource values the init guard accepts. Default {'none'} — what
    2.1.233 reports for an OAuth token; CLAUDE_LOOKUP_KEY_SOURCE
    (comma-separated) overrides it once the VM smoke shows its value."""
    raw = os.environ.get("CLAUDE_LOOKUP_KEY_SOURCE")
    parts = [p.strip() for p in (raw or "").split(",") if p.strip()]
    return frozenset(parts or LOOKUP_KEY_SOURCES_DEFAULT)


def build_lookup_argv(cli: str, schema_json: str, model: str) -> List[str]:
    """The lookup argv — the single builder, pinned by tests."""
    return [
        cli, "-p",
        "--safe-mode",
        "--output-format", "stream-json",
        "--verbose",
        "--tools", "WebSearch",
        "--allowedTools", "WebSearch",
        "--disallowedTools", LOOKUP_DISALLOWED_TOOLS,
        "--permission-mode", "dontAsk",
        "--strict-mcp-config",
        "--no-session-persistence",
        "--json-schema", schema_json,
        "--model", model,
    ]


def lookup_env() -> Dict[str, str]:
    """The lookup child's ENTIRE environment: an allowlist, not a scrub."""
    env = {k: os.environ[k] for k in LOOKUP_ENV_KEYS if os.environ.get(k)}
    env.setdefault("LANG", "C.UTF-8")
    env["DISABLE_AUTOUPDATER"] = "1"
    env["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"] = "1"
    env["CLAUDE_CODE_DISABLE_ATTACHMENTS"] = "1"
    return env


def _built_in_plugin(plugin) -> bool:
    """Whether an entry of the init event's plugins is part of the CLI's own
    program (claude 2.1.354 lists six, also under --safe-mode), not one
    installed on this machine, whose path is a folder."""
    if not isinstance(plugin, dict):
        return False
    name = plugin.get("name")
    return (isinstance(name, str) and bool(name)
            and plugin.get("path") == "builtin"
            and plugin.get("source") == f"{name}@builtin")


def _is_ui_redraw(event) -> bool:
    return (isinstance(event, dict) and event.get("type") == "system"
            and event.get("subtype") == "ui_invalidate")


def lookup_init_verdict(event, key_sources=None) -> Optional[str]:
    """None when the init event matches LOOKUP_INIT_EXPECT, else the name
    of the first field that does not (missing counts as different)."""
    if not isinstance(event, dict) or event.get("type") != "system" \
            or event.get("subtype") != "init":
        return "not_init"
    tools = event.get("tools")
    expected = LOOKUP_INIT_EXPECT["tools"]
    if not isinstance(tools, list) or len(tools) != len(expected) \
            or not all(isinstance(t, str) for t in tools) \
            or set(tools) != expected:
        return "tools"
    for key in ("mcp_servers", "permissionMode"):
        if key not in event or event[key] != LOOKUP_INIT_EXPECT[key]:
            return key
    plugins = event.get("plugins")
    if not isinstance(plugins, list) \
            or not all(_built_in_plugin(p) for p in plugins):
        return "plugins"
    for key in LOOKUP_INIT_EXPECT["absent"]:
        if key in event:
            return key
    source = event.get("apiKeySource")
    sources = lookup_key_sources() if key_sources is None else key_sources
    if not isinstance(source, str) or source not in sources:
        return "apiKeySource"
    return None


def _init_summary(event) -> Dict:
    """The non-secret init facts the smoke script prints."""
    if not isinstance(event, dict):
        return {}
    tools = event.get("tools")
    source = event.get("apiKeySource")
    version = event.get("claude_code_version")
    mode = event.get("permissionMode")
    return {
        "tools": (sorted(t for t in tools if isinstance(t, str))
                  if isinstance(tools, list) else None),
        "apiKeySource": source[:40] if isinstance(source, str) else None,
        "claude_code_version": version[:20] if isinstance(version, str) else None,
        "permissionMode": mode[:20] if isinstance(mode, str) else None,
        "mcp_servers": (len(event["mcp_servers"])
                        if isinstance(event.get("mcp_servers"), list) else None),
        "plugins": (len(event["plugins"])
                    if isinstance(event.get("plugins"), list) else None),
        "memory_paths": "memory_paths" in event,
    }


@dataclass
class LookupRun:
    """One lookup CLI run. status: ok | init_ok (stop_after_init) |
    guard_fail | timeout | preempted | cli_error | bad_output |
    plan_refused | unavailable | refused. verdict refines it with a fixed
    code (guard_fail:<field>, no_result, …) — never caller or model text."""
    status: str
    verdict: str = ""
    result: Optional[Dict] = None
    cited_urls: List[str] = field(default_factory=list)
    evidence: List[Dict] = field(default_factory=list)
    searches: int = 0
    duration_s: float = 0.0
    init_s: float = 0.0
    lines_read: int = 0
    started: bool = False
    init: Dict = field(default_factory=dict)


class _ReadTimeout(Exception):
    pass


class _OutputOverflow(Exception):
    pass


class _Cancelled(Exception):
    pass


class _LineReader:
    """Line-at-a-time reads from a pipe with a deadline (a selector +
    os.read), so the caller decides about EACH line before the next is
    parsed, and a silent or flooding child can never hold the CLI lock
    past the limit. A set [cancel] event ends a blocked read within
    LOOKUP_READ_SLICE_SECONDS — a pre-emption never waits for pipe EOF,
    which a descendant that left the process group could hold open."""

    def __init__(self, fd: int, cancel: Optional[threading.Event] = None):
        self._fd = fd
        self._cancel = cancel
        self._buf = b""
        self._eof = False
        self._total = 0
        # selectors, not select.select: no FD_SETSIZE limit in a
        # long-running process with many sockets.
        self._selector = selectors.DefaultSelector()
        self._selector.register(fd, selectors.EVENT_READ)

    def close(self) -> None:
        try:
            self._selector.close()
        except (OSError, ValueError):  # pragma: no cover - best effort
            pass

    def readline(self, deadline: float) -> bytes:
        while True:
            nl = self._buf.find(b"\n")
            if nl >= 0:
                line, self._buf = self._buf[:nl + 1], self._buf[nl + 1:]
                return line
            if self._eof:
                line, self._buf = self._buf, b""
                return line
            if len(self._buf) > LOOKUP_MAX_LINE_BYTES:
                raise _OutputOverflow()
            if self._cancel is not None and self._cancel.is_set():
                raise _Cancelled()
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise _ReadTimeout()
            if self._cancel is not None:
                remaining = min(remaining, LOOKUP_READ_SLICE_SECONDS)
            if not self._selector.select(remaining):
                continue  # re-checks cancel and the deadline
            chunk = os.read(self._fd, 65536)
            if not chunk:
                self._eof = True
                continue
            self._total += len(chunk)
            if self._total > LOOKUP_MAX_OUTPUT_BYTES:
                raise _OutputOverflow()
            self._buf += chunk


def _signal_group(proc) -> None:
    """SIGKILL the lookup's whole process group (it runs in its own
    session). Only while the leader is unreaped, so the group id cannot
    have been recycled. Never waits."""
    if proc is not None and proc.returncode is None:
        try:
            os.killpg(proc.pid, signal.SIGKILL)
        except OSError:
            pass


def _safe_lookup_url(value) -> Optional[str]:
    if not isinstance(value, str) or len(value) > LOOKUP_URL_CAP:
        return None
    if not re.match(r"^https?://[^\s/?#]+", value):
        return None
    if any(ch.isspace() or ord(ch) < 32 or ord(ch) == 127 for ch in value):
        return None
    return value


def _tool_result_text(content) -> str:
    if isinstance(content, str):
        return content
    if isinstance(content, list):
        return "\n".join(
            b["text"] for b in content
            if isinstance(b, dict) and isinstance(b.get("text"), str))
    return ""


def _links_from_structured(tool_use_result) -> Optional[Tuple[list, str]]:
    """(urls, text) from the WebSearch tool's structured result
    {query, results: [{tool_use_id, content: [{title, url}]} | str],
    durationSeconds}; None when it is not that shape. Only the link
    objects' url fields count — strings are the search's prose."""
    if not isinstance(tool_use_result, dict):
        return None
    results = tool_use_result.get("results")
    if not isinstance(results, list):
        return None
    urls, texts = [], []
    for entry in results:
        if isinstance(entry, str):
            texts.append(entry)
        elif isinstance(entry, dict) and isinstance(entry.get("content"), list):
            urls.extend(link.get("url") for link in entry["content"]
                        if isinstance(link, dict))
    return urls, "\n".join(texts)


def _links_from_text(text: str) -> Tuple[list, str]:
    """(urls, prose) from a WebSearch tool_result's text: each line that
    STARTS with 'Links: ' followed by a JSON array of {title, url} objects
    and nothing else is parsed with json (raw_decode), never a URL regex;
    an array of any other shape is just prose. The header line (the
    search query) and the CLI's REMINDER line are not evidence."""
    decoder = json.JSONDecoder()
    urls, prose = [], []
    for line in text.splitlines():
        if line.startswith(_LINKS_PREFIX):
            try:
                arr, end = decoder.raw_decode(line, len(_LINKS_PREFIX))
            except ValueError:
                arr, end = None, 0
            if isinstance(arr, list) and arr and not line[end:].strip() \
                    and all(isinstance(e, dict) and set(e) <= {"title", "url"}
                            for e in arr):
                urls.extend(e.get("url") for e in arr)
                continue
        if line.startswith("Web search results for query:") \
                or line.startswith("REMINDER:"):
            continue
        prose.append(line)
    return urls, "\n".join(prose)


def _collect_search_results(event: Dict, ws_ids: set, searches: list) -> None:
    message = event.get("message")
    content = message.get("content") if isinstance(message, dict) else None
    if not isinstance(content, list):
        return
    blocks = [b for b in content
              if isinstance(b, dict) and b.get("type") == "tool_result"
              and isinstance(b.get("tool_use_id"), str)
              and b["tool_use_id"] in ws_ids]
    # The event-level tool_use_result belongs to the event's tool result;
    # it is only unambiguous when there is exactly one.
    structured = (_links_from_structured(event.get("tool_use_result"))
                  if len(blocks) == 1 else None)
    for block in blocks:
        if block.get("is_error"):
            continue
        if structured is not None:
            urls, text = structured
        else:
            urls, text = _links_from_text(
                _tool_result_text(block.get("content")))
        clean: List[str] = []
        for url in urls:
            url = _safe_lookup_url(url)
            if url and url not in clean:
                clean.append(url)
        searches.append({"urls": clean,
                         "text": text.strip()[:LOOKUP_EVIDENCE_TEXT_CAP]})


# Tool calls a lookup may make, per content-block type. Any other block
# whose type ends in "tool_use" (server_tool_use web_fetch or
# code_execution, mcp_tool_use, a type a future CLI adds) is a kill.
_LOOKUP_TOOL_USES = {
    "tool_use": frozenset({"WebSearch", "StructuredOutput"}),
    # The API's own search tool, the one WebSearch wraps.
    "server_tool_use": frozenset({"web_search"}),
}


def _unexpected_tool_use(event: Dict, ws_ids: set) -> bool:
    """Record WebSearch tool_use ids; True for any tool outside the
    expected set (the init guard's promise, re-checked per call)."""
    message = event.get("message")
    content = message.get("content") if isinstance(message, dict) else None
    if not isinstance(content, list):
        return False
    for block in content:
        if not isinstance(block, dict):
            continue
        kind = block.get("type")
        if not isinstance(kind, str) or not kind.endswith("tool_use"):
            continue
        name = block.get("name")
        if name not in _LOOKUP_TOOL_USES.get(kind, ()):
            return True
        if kind == "tool_use" and name == "WebSearch" \
                and isinstance(block.get("id"), str):
            ws_ids.add(block["id"])
    return False


def _finish_lookup(run: LookupRun, envelope: Dict, refused: bool) -> None:
    if envelope.get("is_error"):
        text = envelope.get("result")
        if refused or envelope.get("api_error_status") == 429 or (
                isinstance(text, str) and "credit" in text.lower()):
            run.status = run.verdict = "plan_refused"
        else:
            subtype = envelope.get("subtype")
            run.status = "cli_error"
            run.verdict = (subtype if isinstance(subtype, str)
                           and _LOOKUP_CODE_RE.match(subtype) else "is_error")
        return
    result = envelope.get("structured_output")
    if not isinstance(result, dict):
        result = None
        text = envelope.get("result")
        if isinstance(text, str) and text.strip():
            try:
                parsed = parse_ai_json(text)
            except (ValueError, RecursionError):
                parsed = None
            result = parsed if isinstance(parsed, dict) else None
    if result is None:
        run.status = run.verdict = "bad_output"
        return
    run.result = result
    run.status = run.verdict = "ok"


def _read_lookup_stream(proc, run: LookupRun, start: float,
                        on_line, stop_after_init: bool,
                        cancel: Optional[threading.Event] = None) -> None:
    reader = _LineReader(proc.stdout.fileno(), cancel)
    deadline = start + lookup_timeout_seconds()
    ws_ids: set = set()
    searches: list = []
    envelope = None
    refused = False
    try:
        init_deadline = min(deadline, start + lookup_init_deadline_seconds())
        while True:
            line = reader.readline(init_deadline)
            if not line:
                run.status, run.verdict = "cli_error", "no_init"
                return
            try:
                event = json.loads(line)
            except (ValueError, RecursionError):
                event = None
            if not _is_ui_redraw(event):
                break
            # Not counted in lines_read: no init in time is init_timeout,
            # with or without such a line before the wait.
            if time.monotonic() >= init_deadline:
                raise _ReadTimeout()
        run.lines_read = 1
        run.init_s = round(time.monotonic() - start, 2)
        verdict = lookup_init_verdict(event)
        if verdict is not None:
            _signal_group(proc)  # before ANY further line is read
            run.status, run.verdict = "guard_fail", f"guard_fail:{verdict}"
            run.init = _init_summary(event)
            return
        run.init = _init_summary(event)
        if on_line is not None:
            on_line(line.decode("utf-8", "replace"))
        if stop_after_init:
            _signal_group(proc)
            run.status = run.verdict = "init_ok"
            return
        while True:
            line = reader.readline(deadline)
            if not line:
                break
            run.lines_read += 1
            if on_line is not None:
                on_line(line.decode("utf-8", "replace"))
            try:
                event = json.loads(line)
            except (ValueError, RecursionError):
                continue
            if not isinstance(event, dict):
                continue
            kind = event.get("type")
            if kind == "assistant":
                if _unexpected_tool_use(event, ws_ids):
                    _signal_group(proc)
                    run.status, run.verdict = "guard_fail", "guard_fail:tool_use"
                    return
            elif kind == "user":
                _collect_search_results(event, ws_ids, searches)
            elif kind == "rate_limit_event":
                info = event.get("rate_limit_info")
                if isinstance(info, dict) and (
                        info.get("status") == "rejected"
                        or info.get("errorCode") == "credits_required"):
                    refused = True
            elif kind == "result":
                envelope = event
                break
    except _ReadTimeout:
        _signal_group(proc)
        if run.lines_read == 0:
            run.status, run.verdict = "guard_fail", "guard_fail:init_timeout"
        else:
            run.status, run.verdict = "timeout", "timeout"
        return
    except _OutputOverflow:
        _signal_group(proc)
        run.status, run.verdict = "cli_error", "output_too_large"
        return
    except _Cancelled:
        # Pre-empted: the group is already dead or dying; do not wait
        # for EOF (an escaped descendant could hold the pipe open).
        _signal_group(proc)
        run.status = run.verdict = "preempted"
        return
    except (OSError, ValueError):
        _signal_group(proc)
        run.status, run.verdict = "cli_error", "read_error"
        return
    finally:
        reader.close()
        run.searches = len(ws_ids)
        cited: List[str] = []
        for search in searches:
            for url in search["urls"]:
                if url not in cited and len(cited) < LOOKUP_MAX_URLS:
                    cited.append(url)
        run.cited_urls = cited
        run.evidence = searches
    _signal_group(proc)  # the answer is in; nothing else is needed
    if envelope is None:
        run.status, run.verdict = "cli_error", "no_result"
        return
    _finish_lookup(run, envelope, refused)


def lookup_restaurant(
    prompt_text: str,
    schema_json: str,
    model: Optional[str] = None,
    on_proc: Optional[Callable] = None,
    on_line: Optional[Callable[[str], None]] = None,
    stop_after_init: bool = False,
    cancel: Optional[threading.Event] = None,
) -> LookupRun:
    """Run ONE restaurant lookup through the CLI (Claude backend only).

    [prompt_text] is composed server-side (lookup_contract.compose_prompt)
    and goes in on stdin. [on_proc] is called with the Popen right after
    spawn (False → kill at once: pre-empted before it began) and with None
    right before the child is reaped. [on_line] sees each raw line the
    runner processed (the smoke script's fixture recorder).
    [stop_after_init] kills the run right after a PASSING init guard —
    the smoke script's zero-usage check of the guard on the VM.
    [cancel] set (pre-emption) ends the run as 'preempted' at once: no
    spawn if it is already set, and a blocked read stops within
    LOOKUP_READ_SLICE_SECONDS instead of waiting for pipe EOF.

    Never raises for run failures; the LookupRun says what happened.
    Does NOT take _CLI_LOCK — run_lookup_exclusive does.
    """
    start = time.monotonic()
    run = LookupRun(status="unavailable", verdict="cli_missing")
    cli = _cli_path()
    if not is_configured() or cli is None:
        _log_lookup(run)
        return run
    if not (prompt_text or "").strip():
        run.verdict = "empty_prompt"
        _log_lookup(run)
        return run
    if cancel is not None and cancel.is_set():
        run.status = run.verdict = "preempted"
        _log_lookup(run)
        return run
    work_dir = None
    proc = None
    try:
        try:
            # Under CLI_RUNS_DIR like every CLI run. Its fresh folder in
            # the system's temporary directory was safe already, since
            # --safe-mode loads nothing from the folders above it; one
            # place for every run is simpler to check. A new folder of
            # its own, not CLI_RUNS_DIR/run: scripts/lookup_smoke.py
            # runs a lookup in a process of its own, beside the
            # service's runs. A folder that cannot be made is a CLI that
            # cannot start.
            work_dir = make_cli_work_dir("ct_lookup_")
            proc = subprocess.Popen(
                build_lookup_argv(cli, schema_json, model or lookup_model()),
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL,
                cwd=work_dir,
                env=lookup_env(),
                start_new_session=True,
            )
        except OSError:
            run.status, run.verdict = "cli_error", "spawn_failed"
            return run
        run.started = True
        if on_proc is not None and on_proc(proc) is False:
            _signal_group(proc)
            run.status = run.verdict = "preempted"
            return run
        try:
            proc.stdin.write(prompt_text.encode("utf-8"))
            proc.stdin.close()
        except OSError:
            pass  # the child died early; the reader sees its exit
        _read_lookup_stream(proc, run, start, on_line, stop_after_init,
                            cancel)
        return run
    finally:
        if proc is not None:
            if on_proc is not None:
                on_proc(None)
            _signal_group(proc)
            try:
                proc.wait(timeout=LOOKUP_EXIT_GRACE_SECONDS)
            except subprocess.TimeoutExpired:
                pass
            for pipe in (proc.stdin, proc.stdout):
                try:
                    pipe.close()
                except (OSError, AttributeError):
                    pass
        remove_cli_work_dir(work_dir)
        run.duration_s = round(time.monotonic() - start, 2)
        if run.status != "unavailable":
            _log_lookup(run)


def _log_lookup(run: LookupRun) -> None:
    level = logging.WARNING if run.status in (
        "guard_fail", "cli_error", "bad_output") else logging.INFO
    _lookup_log.log(
        level, "Restaurant lookup %s (%s) in %.1fs; searches=%d lines=%d",
        run.status, run.verdict, run.duration_s, run.searches, run.lines_read)


def _register_lookup_proc(proc) -> bool:
    with _LOOKUP_STATE_LOCK:
        _LOOKUP_STATE["proc"] = proc
        return not (proc is not None and _LOOKUP_STATE["preempted"])


def _preempt_locked() -> None:
    """Mark the holding lookup pre-empted, wake its reader and kill its
    process group. Call with _LOOKUP_STATE_LOCK held. Its caller is
    _acquire_cli_for_foreground (a photo, leftover or text request), which
    also keeps the next lookup from taking the lock while the request
    waits."""
    _LOOKUP_STATE["preempted"] = True
    cancel = _LOOKUP_STATE["cancel"]
    if cancel is not None:
        cancel.set()
    _signal_group(_LOOKUP_STATE["proc"])


def run_lookup_exclusive(
    prompt_text: str,
    schema_json: str,
    model: Optional[str] = None,
    on_start: Optional[Callable[[], bool]] = None,
) -> Optional[LookupRun]:
    """lookup_restaurant under _CLI_LOCK, pre-emptible by any photo,
    leftover or text request. None = the CLI is busy right now, or a
    foreground request is waiting for it (the job worker polls again).
    [on_start] runs once the lock is held and before the CLI starts;
    False aborts with status 'refused' (the daily cap)."""
    with _LOOKUP_STATE_LOCK:
        if _LOOKUP_STATE["fg_waiting"] or not _CLI_LOCK.acquire(blocking=False):
            return None
        cancel = threading.Event()
        _LOOKUP_STATE.update(holding=True, proc=None, preempted=False,
                             cancel=cancel)
    try:
        if on_start is not None and not on_start():
            return LookupRun(status="refused", verdict="refused")
        run = lookup_restaurant(prompt_text, schema_json, model,
                                on_proc=_register_lookup_proc, cancel=cancel)
        with _LOOKUP_STATE_LOCK:
            preempted = bool(_LOOKUP_STATE["preempted"])
        if preempted and run.status != "ok":
            run.status = run.verdict = "preempted"
        return run
    finally:
        with _LOOKUP_STATE_LOCK:
            _LOOKUP_STATE.update(holding=False, proc=None, preempted=False,
                                 cancel=None)
            _CLI_LOCK.release()
