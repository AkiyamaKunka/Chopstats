"""A run that no model answered keeps the app's photo (2026-12-12).

The installed app reads a 503's "retry" (ServerAnalyzer.unavailableRetry):
  true     the CLI was busy, ask again in seconds;
  false    the run HAPPENED and the model answered junk: the photo is
           marked failed, and automatic scans never send it again;
  "later"  (any non-bool) keep the photo and offer it at the next scan.

Until 2026-12-12 every run that ended without a model answer also came
back as None, so as false: the server's Claude token expired or revoked
(API 401), an overloaded or failing API (529, 5xx), a run the kernel
killed for memory, a CLI too old for an argument, a full disk or no
memory to start the CLI, a vendor plan key that was refused. Every
automatic photo taken meanwhile was burned, with a message that blamed
the photo ("the analysis ran but produced no usable result"). Those now
answer "later", with a reason that says what happened.

What stays terminal: a model that answered junk or nothing, an API that
refused the request itself (400 or 413: the image or the prompt), and a
plan that needs credits. A GLM run whose vision tool never ran (a blind
run: no model saw the photo) was terminal too until 2026-12-13; it now
answers "later", and a cool-down keeps an outage of the tool from
spending one plan prompt per photo (r4contract-2).

Through the real endpoints and the real analyzer: only the CLI process
(subprocess.run) and where the CLI and npx are (shutil.which) are stood
in for.
"""
import base64
import errno
import json
import logging
from types import SimpleNamespace

import pytest

import claude_analyzer


KEY = {"X-API-Key": "secret-key"}
JPEG = b"\xff\xd8\xff\xe0" + b"tonight's dinner"
GOOD = {"is_food": True, "meal_description": "Char siu rice",
        "total_calories": 640, "food_items": []}
INIT = {"type": "system", "subtype": "init", "model": "claude-sonnet-5"}
GLM_KEY = "glm-plan-key-0123456789"


def _stream(*events):
    return "\n".join(json.dumps(e) for e in events) + "\n"


def _api_error(status, text):
    """The result line the CLI writes when the API turns a run away (the
    429 one is pinned live in test_plan_model_effort.py); exit code 1."""
    event = {"type": "result", "subtype": "success", "is_error": True,
             "num_turns": 1, "duration_ms": 812, "duration_api_ms": 0,
             "result": text}
    if status is not None:
        event["api_error_status"] = status
    return event


def _answer(text, turns=1):
    return {"type": "result", "subtype": "success", "is_error": False,
            "num_turns": turns, "result": text}


EXPIRED = _api_error(
    401, 'Failed to authenticate. API Error: 401 {"type":"error","error":'
         '{"type":"authentication_error","message":"OAuth token has '
         'expired. Please obtain a new token or refresh your existing '
         'token."}}')
REVOKED = _api_error(401, "OAuth token revoked · Please run /login")
FORBIDDEN = _api_error(
    403, 'API Error: 403 {"type":"error","error":{"type":"permission_error",'
         '"message":"OAuth authentication is currently not allowed for '
         'this organization."}}')
OVERLOADED = _api_error(
    529, 'API Error: 529 {"type":"error","error":{"type":'
         '"overloaded_error","message":"Overloaded"}}')
FAILING = _api_error(
    500, 'API Error: 500 {"type":"error","error":{"type":"api_error",'
         '"message":"Internal server error"}}')
BAD_IMAGE = _api_error(
    400, 'API Error: 400 {"type":"error","error":{"type":'
         '"invalid_request_error","message":"Could not process image"}}')

SIGN_IN_REFUSED = ("the server's Claude sign-in was refused (API {}); "
                   "connect Claude again from the app")


class _Cli:
    """subprocess.run for the analyzer: each start takes the next
    outcome, (returncode, stdout) or an exception to raise; with none
    left, the model answers GOOD. As the real CLI does, a run asked for
    --output-format json prints its result alone, without the events."""

    def __init__(self, monkeypatch, *outcomes):
        self.runs = []
        self.outcomes = list(outcomes)
        monkeypatch.setattr(claude_analyzer.subprocess, "run", self)

    def __call__(self, cmd, **kwargs):
        self.runs.append(cmd)
        outcome = self.outcomes.pop(0) if self.outcomes else (
            0, _stream(INIT, _answer(json.dumps(GOOD))))
        if isinstance(outcome, BaseException):
            raise outcome
        returncode, stdout = outcome
        if cmd[cmd.index("--output-format") + 1] == "json":
            stdout = "".join(stdout.splitlines(keepends=True)[-1:])
        return SimpleNamespace(returncode=returncode, stdout=stdout,
                               stderr="")


@pytest.fixture
def server(monkeypatch):
    """The analyzer on, every knob at its default, the CLI and npx
    installed."""
    monkeypatch.setenv("CLAUDE_ANALYZER_ENABLED", "1")
    for knob in ("CLAUDE_ANALYZER_DISPATCH", "CLAUDE_ANALYZER_MODEL",
                 "CLAUDE_ANALYZER_EXTRA_FLAGS", "CLAUDE_API_BUSY_WAIT_SECONDS",
                 "CLAUDE_ANALYZER_TIMEOUT_SECONDS",
                 "CLAUDE_API_ANSWER_MEMO_SECONDS", "GLM_PLAN_KEY",
                 "DOUBAO_PLAN_KEY"):
        monkeypatch.delenv(knob, raising=False)
    monkeypatch.setattr(claude_analyzer.shutil, "which",
                        lambda name, *a, **k: f"/opt/fake/bin/{name}")


def _photo(client, backend="claude"):
    return client.http.post("/api/analyze_photo", headers=KEY, json={
        "image_b64": base64.b64encode(JPEG).decode(),
        "dietary_profile": "No pork", "backend": backend})


def _leftover(client, backend="claude"):
    return client.http.post("/api/analyze_leftover", headers=KEY, json={
        "image_b64": base64.b64encode(JPEG).decode(), "backend": backend,
        "original_analysis": json.dumps({
            "meal_description": "Char siu rice", "total_calories": 640,
            "food_items": [{"name": "rice", "estimated_calories": 300}]})})


def _text(client, backend="claude"):
    return client.http.post("/api/text_intent", headers=KEY, json={
        "prompt": "fix meal 2: it was half a bowl", "backend": backend})


def _later(resp, retry_after=None):
    """The come-back-later 503, and its reason. [retry_after]: the seconds
    its Retry-After header names; None, no such header."""
    assert resp.status_code == 503, (resp.status_code, resp.get_data())
    body = resp.get_json()
    assert body["error"] == "claude_unavailable"
    assert body["retry"] == "later", body
    assert not isinstance(body["retry"], bool)
    # Only a closed usage window with a time to come adds when it opens.
    more = set(body) - {"error", "reason", "retry"}
    assert more in (set(), {"code", "resets_at"}), body
    assert body.get("code") in (None, "plan_limit", "model_limit")
    assert resp.headers.get("Retry-After") == (
        None if retry_after is None else str(retry_after))
    return body["reason"]


def _terminal(resp, reason="the analysis ran but produced no usable result"):
    assert resp.status_code == 503, (resp.status_code, resp.get_data())
    assert resp.get_json() == {"error": "claude_unavailable",
                               "reason": reason, "retry": False}


# ─── The Claude plan ─────────────────────────────────────────────────

@pytest.mark.parametrize("event,status", [(EXPIRED, 401), (REVOKED, 401),
                                          (FORBIDDEN, 403)],
                         ids=["expired", "revoked", "forbidden"])
def test_a_refused_sign_in_keeps_the_photo_for_later(client, server,
                                                     monkeypatch, event,
                                                     status):
    """The owner's plan token expired or was revoked: no model saw the
    photo. The reason says what to do, and the run is not tried again on
    the Read-tool path (the prompt holds the caller's profile)."""
    cli = _Cli(monkeypatch, (1, _stream(INIT, event)))
    assert _later(_photo(client)) == SIGN_IN_REFUSED.format(status)
    assert len(cli.runs) == 1
    assert "--allowedTools" not in cli.runs[0]
    assert claude_analyzer._ANSWER_MEMO == {}
    assert claude_analyzer._CLI_LOCK.locked() is False


@pytest.mark.parametrize("event,status", [(OVERLOADED, 529),
                                          (FAILING, 500)],
                         ids=["overloaded", "server-error"])
def test_an_api_that_could_not_answer_keeps_the_photo_for_later(
        client, server, monkeypatch, event, status):
    cli = _Cli(monkeypatch, (1, _stream(INIT, event)))
    assert _later(_photo(client)) == (
        f"the Claude API could not answer (API {status})")
    assert len(cli.runs) == 1


@pytest.mark.parametrize("backend,event,words", [
    ("claude", BAD_IMAGE, "Could not process image"),
    ("claude", OVERLOADED, "Overloaded"),
    ("glm", _api_error(None, f"MCP server zai failed (key {GLM_KEY})"),
     "MCP server zai failed (key [redacted-plan-key])"),
], ids=["bad-image", "overloaded", "plan-key"])
def test_the_journal_says_why_the_run_was_turned_away(
        client, server, monkeypatch, caplog, backend, event, words):
    """The CLI's reason is in its result line. Before it comes a long line
    about the start of the session, which was all the journal had."""
    monkeypatch.setenv("GLM_PLAN_KEY", GLM_KEY)
    start = {**INIT, "cwd": "/srv/runs/run", "slash_commands": ["x" * 400]}
    # GLM's run writes one result, not a stream (--output-format json).
    _Cli(monkeypatch, (1, json.dumps(event) if backend == "glm"
                       else _stream(start, event)))
    with caplog.at_level(logging.WARNING, logger="claude_analyzer"):
        _photo(client, backend=backend)
    (line,) = [message for message in caplog.messages
               if message.startswith("Claude CLI exited 1: ")]
    assert words in line
    assert "/srv/runs" not in line and GLM_KEY not in line


def test_an_answer_counts_though_its_run_exits_badly(
        client, server, monkeypatch, caplog):
    """The answer is used, and the journal says so without what somebody
    ate."""
    start = {**INIT, "slash_commands": ["x" * 400]}
    _Cli(monkeypatch, (1, _stream(start, _answer(json.dumps(GOOD)))))
    with caplog.at_level(logging.WARNING, logger="claude_analyzer"):
        resp = _photo(client)
    assert resp.status_code == 200
    assert resp.get_json()["analysis"]["meal_description"] == "Char siu rice"
    assert "Claude CLI exited 1 after its answer" in caplog.text
    assert "Char siu" not in caplog.text


def test_an_error_result_with_exit_zero_is_read_the_same_way(
        client, server, monkeypatch):
    cli = _Cli(monkeypatch, (0, _stream(INIT, EXPIRED)))
    assert _later(_photo(client)) == SIGN_IN_REFUSED.format(401)
    assert len(cli.runs) == 1


def test_an_error_result_without_a_status_gives_the_clis_own_words(
        client, server, monkeypatch):
    """Nothing else says what went wrong: the CLI's sentence, on one
    line."""
    _Cli(monkeypatch, (1, _stream(INIT, _api_error(
        None, "Invalid API key\n · Please run /login"))))
    assert _later(_photo(client)) == (
        "the Claude run failed: Invalid API key · Please run /login")


# What claude 2.1.354 makes of these replies of the API, seen offline.
PLAN_ENDED = _api_error(
    403, "Claude Code can't use your Claude subscription, usually because "
         "your plan has ended or a payment is past due \u00b7 Pay or renew at "
         "https://claude.ai/settings/billing (if you just paid, try again "
         "shortly)")
PROXY_PAGE = {**_api_error(403, "API Error: 403 Forbidden"),
              "api_error": "request_forbidden"}
NO_SUCH_MODEL = _api_error(
    404, "There's an issue with the selected model (claude-opus-5). It may "
         "not exist or you may not have access to it.")


def test_a_plan_that_ended_does_not_ask_for_a_new_sign_in(
        client, server, monkeypatch):
    """A new sign-in to the same account changes nothing."""
    monkeypatch.setenv("CLAUDE_CODE_OAUTH_TOKEN", "sk-ant-oat01-old")
    _Cli(monkeypatch, (1, _stream(INIT, PLAN_ENDED)))
    reason = _later(_photo(client))
    assert reason == ("the server's Claude sign-in was refused (API 403): its "
                      "plan has ended or a payment is past due; renew it at "
                      "claude.ai")
    assert claude_analyzer.plan_ended() is True
    assert claude_analyzer.sign_in_refused() is False
    assert _login(client) == "token"
    assert _photo(client).status_code == 200
    assert claude_analyzer.plan_ended() is False


def test_a_page_in_the_apis_place_says_nothing_of_the_sign_in(
        client, server, monkeypatch):
    _Cli(monkeypatch, (1, _stream(INIT, PROXY_PAGE)))
    assert _later(_photo(client)) == "the Claude API refused the server (API 403)"
    assert claude_analyzer.sign_in_refused() is False
    assert claude_analyzer.plan_ended() is False


@pytest.mark.parametrize("send", [_photo, _text], ids=["photo", "text"])
def test_a_model_the_account_does_not_have_asks_for_another(
        client, server, monkeypatch, send):
    """It was "kept and retried later", at every scan, for good. The app
    pauses on these words and names the model setting."""
    cli = _Cli(monkeypatch, (1, _stream(INIT, NO_SUCH_MODEL)))
    resp = send(client)
    assert resp.status_code == 503
    assert resp.get_json() == {
        "error": "claude_unavailable", "retry": False,
        "reason": "this plan cannot serve the selected model (claude-opus-5)"}
    assert len(cli.runs) == 1


def test_another_plans_404_is_still_a_run_for_later(client, server, monkeypatch):
    """Their models are not chosen in the app."""
    monkeypatch.setenv("DOUBAO_PLAN_KEY", "made-up")
    _Cli(monkeypatch, (1, _stream(INIT, NO_SUCH_MODEL)))
    assert _later(_text(client, backend="doubao")) == (
        "the Doubao API could not answer (API 404)")


@pytest.mark.parametrize("extra", [{"api_error": "no_credential"}, {}],
                         ids=["2.1.354", "older"])
def test_a_server_that_never_signed_in_asks_for_connect_claude(
        client, server, monkeypatch, extra):
    """The CLI has no sign-in to use, so it asks no API and gives no status.
    The phone said "kept and retried later" for every meal, for good."""
    monkeypatch.delenv("CLAUDE_CODE_OAUTH_TOKEN", raising=False)
    nobody = {**_api_error(None, "Not logged in \u00b7 Please run /login"),
              **extra}
    cli = _Cli(monkeypatch, *[(1, _stream(INIT, nobody))] * 2,
               (1, json.dumps(nobody)))
    reason = SIGN_IN_REFUSED.format(401).replace("API 401", "not signed in")
    assert _later(_photo(client)) == reason
    assert claude_analyzer.sign_in_refused() is True
    # A Telegram photo does not start the CLI twice to hear it again.
    assert claude_analyzer.analyze_food_photo(JPEG) is None
    assert len(cli.runs) == 2


def test_a_run_of_the_old_sign_in_says_nothing_of_the_new_one(
        client, server, monkeypatch):
    """Connect Claude tapped again while a photo still runs on the old
    token: its refusal was taken for the new token's."""
    monkeypatch.setenv("CLAUDE_CODE_OAUTH_TOKEN", "old")

    def run(cmd, **kwargs):
        monkeypatch.setenv("CLAUDE_CODE_OAUTH_TOKEN", "new")
        claude_analyzer._cli_env()  # what /api/claude_auth/start gives it
        return SimpleNamespace(returncode=1, stdout=_stream(INIT, EXPIRED),
                               stderr="")
    monkeypatch.setattr(claude_analyzer.subprocess, "run", run)
    assert _later(_photo(client)) == SIGN_IN_REFUSED.format(401)
    assert claude_analyzer.sign_in_refused() is False


def test_the_clis_words_are_cut_and_carry_no_plan_key(client, server,
                                                      monkeypatch):
    """The reason travels to the phone: like the journal's line
    (_log_cli_exit), it never holds a plan key, and it stays short."""
    monkeypatch.setenv("GLM_PLAN_KEY", GLM_KEY)
    _Cli(monkeypatch, (1, json.dumps(_api_error(
        None, f"MCP server zai failed (Z_AI_API_KEY={GLM_KEY}) " + "x" * 400))))
    reason = _later(_photo(client, backend="glm"))
    assert GLM_KEY not in reason
    assert reason.startswith("the GLM run failed: MCP server zai failed "
                             "(Z_AI_API_KEY=[redacted-plan-key]) xxx")
    assert len(reason) <= len("the GLM run failed: ") + 200
    assert reason.endswith("...")


@pytest.mark.parametrize("outcome,reason", [
    ((-9, ""), "the Claude CLI was stopped (signal 9)"),
    ((1, "error: unknown option '--input-format'\n"),
     "the Claude CLI exited 1"),
    ((0, ""), "the Claude CLI gave no result"),
], ids=["killed", "old-cli", "no-result-line"])
def test_a_cli_that_ended_without_a_result_keeps_the_photo_for_later(
        client, server, monkeypatch, outcome, reason):
    """The kernel killed the run for memory, a CLI too old for an
    argument refused it, or the CLI wrote no result at all."""
    cli = _Cli(monkeypatch, outcome)
    assert _later(_photo(client)) == reason
    assert len(cli.runs) == 1


def test_a_cli_that_cannot_start_keeps_the_photo_for_later(client, server,
                                                           monkeypatch):
    cli = _Cli(monkeypatch, OSError(errno.ENOMEM, "Cannot allocate memory"))
    assert _later(_photo(client)) == (
        "the server could not start the Claude CLI (Cannot allocate memory)")
    assert len(cli.runs) == 1
    assert claude_analyzer._CLI_LOCK.locked() is False


def test_a_run_folder_that_cannot_be_made_keeps_the_photo_for_later(
        client, server, monkeypatch, tmp_path):
    """No CLI starts at all: the runs folder cannot be made (here a file
    stands where a folder must be; on a server, a full disk)."""
    blocker = tmp_path / "not-a-folder"
    blocker.write_text("")
    monkeypatch.setattr(claude_analyzer, "CLI_RUNS_DIR",
                        blocker / "cli_runs")
    cli = _Cli(monkeypatch)
    assert _later(_photo(client)) == (
        "the server could not start the Claude CLI (Not a directory)")
    assert cli.runs == []


def test_the_journal_says_why_no_model_answered(client, server, monkeypatch,
                                                caplog):
    _Cli(monkeypatch, (1, _stream(INIT, OVERLOADED)))
    with caplog.at_level(logging.WARNING, logger="claude_analyzer"):
        _later(_photo(client))
    assert ("No model answered the run: the Claude API could not answer "
            "(API 529)") in [r.getMessage() for r in caplog.records]


def test_a_photo_once_kept_for_later_is_analyzed_at_the_next_scan(
        client, server, monkeypatch):
    """The owner connects Claude again; the photo the phone kept is
    analyzed and logged like any other."""
    cli = _Cli(monkeypatch, (1, _stream(INIT, EXPIRED)))
    _later(_photo(client))
    resp = _photo(client)
    assert resp.status_code == 200
    assert resp.get_json()["analysis"] == GOOD
    assert len(cli.runs) == 2


# ─── What stays terminal ─────────────────────────────────────────────

@pytest.mark.parametrize("outcome", [
    (1, _stream(INIT, BAD_IMAGE)),
    (1, _stream(INIT, _api_error(413, "API Error: 413 request too large"))),
    (0, _stream(INIT, _answer("   "))),
    (0, _stream(INIT, _answer("I cannot see a meal in this picture."))),
], ids=["bad-image", "too-large", "blank-answer", "junk-answer"])
def test_a_request_the_api_refused_or_the_model_answered_stays_terminal(
        client, server, monkeypatch, outcome):
    """The same photo would fail the same way again: one run, no more."""
    cli = _Cli(monkeypatch, outcome)
    _terminal(_photo(client))
    assert len(cli.runs) == 1


def test_a_plan_that_needs_credits_stays_terminal(client, server,
                                                  monkeypatch):
    _Cli(monkeypatch, (1, _stream(INIT, _api_error(
        400, "Fable 5 requires usage credits."))))
    _terminal(_photo(client), reason="Fable 5 requires usage credits.")


# ─── The leftover and text requests ──────────────────────────────────

def test_a_leftover_request_keeps_its_photo_for_later(client, server,
                                                      monkeypatch):
    _Cli(monkeypatch, (1, _stream(INIT, EXPIRED)))
    assert _later(_leftover(client)) == SIGN_IN_REFUSED.format(401)
    _Cli(monkeypatch, OSError(errno.ENOSPC, "No space left on device"))
    assert _later(_leftover(client)) == (
        "the server could not start the Claude CLI (No space left on device)")
    _Cli(monkeypatch, (0, _stream(INIT, _answer("no json here"))))
    _terminal(_leftover(client),
              reason="the estimation ran but produced no usable result")


@pytest.mark.parametrize("outcome,reason", [
    ((1, json.dumps(EXPIRED)), SIGN_IN_REFUSED.format(401)),
    ((0, json.dumps(OVERLOADED)), "the Claude API could not answer (API 529)"),
    ((-9, ""), "the Claude CLI was stopped (signal 9)"),
    (OSError(errno.ENOMEM, "Cannot allocate memory"),
     "the server could not start the Claude CLI (Cannot allocate memory)"),
], ids=["signed-out", "overloaded-exit-0", "killed", "cannot-start"])
def test_a_text_request_comes_back_later_too(client, server, monkeypatch,
                                             outcome, reason):
    cli = _Cli(monkeypatch, outcome)
    assert _later(_text(client)) == reason
    assert len(cli.runs) == 1


def test_a_text_reply_that_is_junk_stays_terminal(client, server,
                                                  monkeypatch):
    _Cli(monkeypatch, (0, json.dumps(_answer("   "))))
    _terminal(_text(client))


# A run that ended (exit 0) and wrote no result: nothing at all, or a
# line that is not the CLI's JSON. No model answered it, as with the
# photo's "no-result-line" above; the text and GLM runs read their output
# as one JSON value, and took both for an answer (review 2026-12-12).
NO_RESULT = [(0, ""), (0, "this is not the CLI's JSON\n")]
NO_RESULT_IDS = ["nothing", "not-json"]


@pytest.mark.parametrize("backend", ["claude", "glm"])
@pytest.mark.parametrize("outcome", NO_RESULT, ids=NO_RESULT_IDS)
def test_a_text_run_that_wrote_no_result_comes_back_later(
        client, server, monkeypatch, outcome, backend):
    monkeypatch.setenv("GLM_PLAN_KEY", GLM_KEY)
    cli = _Cli(monkeypatch, outcome)
    assert _later(_text(client, backend=backend)) == (
        "the Claude CLI gave no result")
    assert len(cli.runs) == 1


@pytest.mark.parametrize("ask", [_photo, _leftover], ids=["photo", "leftover"])
@pytest.mark.parametrize("outcome", NO_RESULT, ids=NO_RESULT_IDS)
def test_a_glm_run_that_wrote_no_result_keeps_the_photo_for_later(
        client, server, monkeypatch, outcome, ask):
    monkeypatch.setenv("GLM_PLAN_KEY", GLM_KEY)
    cli = _Cli(monkeypatch, outcome)
    assert _later(ask(client, backend="glm")) == (
        "the Claude CLI gave no result")
    assert len(cli.runs) == 1
    assert claude_analyzer._ANSWER_MEMO == {}


# ─── The vendor plans ────────────────────────────────────────────────

def test_a_refused_glm_plan_key_keeps_the_photo_for_later(client, server,
                                                          monkeypatch):
    monkeypatch.setenv("GLM_PLAN_KEY", GLM_KEY)
    _Cli(monkeypatch, (1, json.dumps(_api_error(
        401, 'API Error: 401 {"error":{"code":"1000","message":'
             '"Authentication failed"}}'))))
    assert _later(_photo(client, backend="glm")) == (
        "the server's GLM plan key was refused (API 401)")
    _Cli(monkeypatch, OSError(errno.ENOSPC, "No space left on device"))
    assert _later(_leftover(client, backend="glm")) == (
        "the server could not start the Claude CLI (No space left on device)")


def test_a_closed_glm_usage_window_comes_back_later_in_its_own_words(
        client, server, monkeypatch):
    """As on the Claude plan: the plan's own sentence, which says when it
    opens again."""
    monkeypatch.setenv("GLM_PLAN_KEY", GLM_KEY)
    _Cli(monkeypatch, (1, json.dumps(_api_error(
        429, "You have hit your usage limit. It resets at 3pm."))))
    assert _later(_photo(client, backend="glm")) == (
        "You have hit your usage limit. It resets at 3pm.")


# ─── A blind GLM run: the vision tool did not start (r4contract-2) ───

BLIND = (0, json.dumps(_answer(json.dumps(GOOD), turns=1)))
SEEN = (0, json.dumps(_answer(json.dumps(GOOD), turns=2)))
BLIND_LATER = {"error": "claude_unavailable",
               "reason": "the GLM vision tool did not start; the photo is "
                         "kept and tried again later",
               "retry": "later"}


@pytest.fixture
def clock(monkeypatch):
    """The cool-down's clock, moved by hand: no sleeps."""
    now = [1000.0]
    monkeypatch.setattr(claude_analyzer, "_glm_blind_clock", lambda: now[0])
    return now


def _blind_later(resp):
    """The exact reply the app reads as "keep the photo, offer it at the
    next scan" (ServerAnalyzer.unavailableRetry: a non-bool retry)."""
    assert resp.status_code == 503, (resp.status_code, resp.get_data())
    assert resp.get_json() == BLIND_LATER
    assert "Retry-After" not in resp.headers


def test_a_blind_glm_run_keeps_the_photo_for_later(client, server,
                                                    monkeypatch, clock):
    """The vision tool never ran, so no model saw the photo: an outage of
    the tool, not a verdict on the photo. Until 2026-12-13 this was the
    terminal retry False, and one outage marked the whole backlog failed.
    The blind answer is still never used."""
    monkeypatch.setenv("GLM_PLAN_KEY", GLM_KEY)
    cli = _Cli(monkeypatch, BLIND)
    _blind_later(_photo(client, backend="glm"))
    assert len(cli.runs) == 1
    assert claude_analyzer._ANSWER_MEMO == {}
    assert claude_analyzer._CLI_LOCK.locked() is False


def test_the_cool_down_answers_later_at_once_then_allows_one_attempt(
        client, server, monkeypatch, clock):
    """For 10 minutes after a blind run, every GLM photo is answered
    "later" without a CLI run (one plan prompt per cool-down during an
    outage, not one per photo). At 600 s, one real attempt."""
    monkeypatch.setenv("GLM_PLAN_KEY", GLM_KEY)
    cli = _Cli(monkeypatch, BLIND, SEEN)
    _blind_later(_photo(client, backend="glm"))
    assert len(cli.runs) == 1

    for offset in (0.0, 1.0, 300.0, 599.0, 599.999):
        clock[0] = 1000.0 + offset
        _blind_later(_photo(client, backend="glm"))
    assert len(cli.runs) == 1, "no tool may start during the cool-down"

    clock[0] = 1000.0 + claude_analyzer.GLM_BLIND_COOLDOWN_SECONDS
    resp = _photo(client, backend="glm")
    assert resp.status_code == 200, resp.get_data()
    assert len(cli.runs) == 2


def test_a_glm_leftover_is_never_held_back_and_a_seen_run_ends_the_cool_down(
        client, server, monkeypatch, clock):
    """A leftover estimate is never automatic: the user starts it on the
    leftover screen and waits for it. So the cool-down never answers one
    without a run. A blind leftover answers "later" too; a leftover whose
    tool ran ends the cool-down, and the next photo runs at once."""
    monkeypatch.setenv("GLM_PLAN_KEY", GLM_KEY)
    cli = _Cli(monkeypatch, BLIND, BLIND, SEEN, SEEN)
    _blind_later(_photo(client, backend="glm"))     # cool-down to 1600
    assert len(cli.runs) == 1

    clock[0] = 1300.0
    _blind_later(_leftover(client, backend="glm"))  # a real run, blind
    assert len(cli.runs) == 2                       # cool-down to 1900
    clock[0] = 1301.0
    assert _leftover(client, backend="glm").get_json() != BLIND_LATER
    assert len(cli.runs) == 3                       # the tool ran

    clock[0] = 1302.0                               # inside both windows
    resp = _photo(client, backend="glm")
    assert resp.status_code == 200, resp.get_data()
    assert len(cli.runs) == 4


def test_the_cool_down_answers_a_photo_before_it_waits_for_the_cli(
        client, server, monkeypatch, clock):
    """"At once" means before the CLI lock: during the cool-down a GLM
    photo is answered "later" while another run holds _CLI_LOCK, with no
    wait for it (the in-lock check alone would make it wait up to
    CLAUDE_API_BUSY_WAIT_SECONDS, then answer busy). A GLM leftover still
    asks for the CLI."""
    monkeypatch.setenv("GLM_PLAN_KEY", GLM_KEY)
    cli = _Cli(monkeypatch)
    asked = []

    def cli_for_request(raise_on_busy, kind, declined):
        asked.append(kind)
        return False                    # as if still busy: no run

    monkeypatch.setattr(claude_analyzer, "_cli_for_request",
                        cli_for_request)
    claude_analyzer._arm_glm_blind_cooldown()
    assert claude_analyzer._CLI_LOCK.acquire(blocking=False)
    try:
        _blind_later(_photo(client, backend="glm"))
        assert asked == []
        _leftover(client, backend="glm")
        assert asked == ["leftover"]
    finally:
        claude_analyzer._CLI_LOCK.release()
    assert cli.runs == []


def test_a_blind_attempt_after_the_cool_down_starts_a_new_one(
        client, server, monkeypatch, clock):
    monkeypatch.setenv("GLM_PLAN_KEY", GLM_KEY)
    cli = _Cli(monkeypatch, BLIND, BLIND, SEEN)
    _blind_later(_photo(client, backend="glm"))
    clock[0] = 1600.0                       # the cool-down just ended
    _blind_later(_leftover(client, backend="glm"))
    assert len(cli.runs) == 2
    clock[0] = 2199.999                     # the new one holds to the end
    _blind_later(_photo(client, backend="glm"))
    assert len(cli.runs) == 2
    clock[0] = 2200.0
    assert _photo(client, backend="glm").status_code == 200
    assert len(cli.runs) == 3


def test_a_request_that_waited_behind_the_attempt_makes_no_second_one(
        server, monkeypatch, clock):
    """The check is made again with _CLI_LOCK held: a request that waited
    for the CLI while the one attempt went blind is answered "later"
    without starting the tool."""
    monkeypatch.setenv("GLM_PLAN_KEY", GLM_KEY)
    cli = _Cli(monkeypatch)
    claude_analyzer._arm_glm_blind_cooldown()
    with pytest.raises(claude_analyzer.AnalyzerUnavailable) as refused:
        claude_analyzer._attempt_glm_vision(
            "/opt/fake/bin/claude", JPEG, {}, 0.0, no_answer_raises=True,
            honor_cooldown=True)
    assert refused.value.reason == BLIND_LATER["reason"]
    assert cli.runs == []


def test_the_glm_cool_down_holds_back_no_other_plan(client, server,
                                                     monkeypatch, clock):
    monkeypatch.setenv("GLM_PLAN_KEY", GLM_KEY)
    cli = _Cli(monkeypatch, BLIND)
    _blind_later(_photo(client, backend="glm"))
    assert _photo(client).status_code == 200    # the Claude plan
    assert len(cli.runs) == 2


def test_a_telegram_glm_photo_keeps_none_and_is_never_held_back(
        server, monkeypatch, clock):
    """The no-raise path keeps "None → use Gemini": a blind run is None,
    and the cool-down never refuses it. No production caller takes this
    path today: Telegram photos run on the Claude plan (telegram_bot
    calls analyze_food_photo with the default backend), so this pins the
    analyzer's contract, not a live GLM route."""
    monkeypatch.setenv("GLM_PLAN_KEY", GLM_KEY)
    cli = _Cli(monkeypatch, BLIND, BLIND)
    assert claude_analyzer.analyze_food_photo(JPEG, backend="glm") is None
    assert claude_analyzer.analyze_food_photo(JPEG, backend="glm") is None
    assert len(cli.runs) == 2


def test_a_refused_doubao_plan_key_keeps_the_photo_for_later(
        client, server, monkeypatch):
    monkeypatch.setenv("DOUBAO_PLAN_KEY", "ark-plan-key")
    _Cli(monkeypatch, (1, _stream(INIT, _api_error(
        403, 'API Error: 403 {"error":{"code":"AccountOverdueError",'
             '"message":"The request failed because your account has an '
             'overdue balance."}}'))))
    assert _later(_photo(client, backend="doubao")) == (
        "the server's Doubao plan key was refused (API 403)")
    _Cli(monkeypatch, (1, _stream(INIT, OVERLOADED)))
    assert _later(_text(client, backend="doubao")) == (
        "the Doubao API could not answer (API 529)")


# ─── The Telegram path keeps None → Gemini ───────────────────────────

@pytest.mark.parametrize("outcome", [
    (1, "error: unknown option '--input-format'\n"),
    (-9, ""),
], ids=["old-cli", "killed"])
def test_a_telegram_photo_still_takes_the_file_path_then_gemini(
        server, monkeypatch, outcome):
    """A Telegram photo's prompt is the server's own: a stream run that
    the CLI could not finish is still tried once on the Read-file path,
    and a failure there is still None, for Gemini. Nothing is raised."""
    cli = _Cli(monkeypatch, outcome, (1, ""))
    assert claude_analyzer.analyze_food_photo(JPEG) is None
    assert len(cli.runs) == 2
    assert "--allowedTools" in cli.runs[1]


def test_a_telegram_photo_whose_cli_cannot_start_is_none_at_once(
        server, monkeypatch):
    cli = _Cli(monkeypatch, *[OSError(errno.ENOMEM, "Cannot allocate memory")
                              for _ in range(3)])
    assert claude_analyzer.analyze_food_photo(JPEG) is None
    assert len(cli.runs) == 1, "no Read-file run after a CLI that never ran"
    assert claude_analyzer.analyze_leftover_photo(JPEG, "the prompt") is None
    assert claude_analyzer.analyze_text_prompt("fix meal 2") is None
    assert len(cli.runs) == 3


def test_callers_that_do_not_opt_in_get_none_on_every_backend(
        server, monkeypatch):
    monkeypatch.setenv("GLM_PLAN_KEY", GLM_KEY)
    monkeypatch.setenv("DOUBAO_PLAN_KEY", "ark-plan-key")
    cli = _Cli(monkeypatch, *[(1, json.dumps(EXPIRED))] * 4)
    assert claude_analyzer.analyze_food_photo(JPEG, backend="glm") is None
    assert claude_analyzer.analyze_food_photo(JPEG, backend="doubao") is None
    assert claude_analyzer.analyze_leftover_photo(
        JPEG, "the prompt", backend="glm") is None
    assert claude_analyzer.analyze_text_prompt("fix meal 2",
                                               backend="doubao") is None
    assert len(cli.runs) == 4


@pytest.mark.parametrize("outcome", NO_RESULT, ids=NO_RESULT_IDS)
def test_callers_that_do_not_opt_in_get_none_for_a_run_with_no_result(
        server, monkeypatch, outcome):
    monkeypatch.setenv("GLM_PLAN_KEY", GLM_KEY)
    cli = _Cli(monkeypatch, *[outcome] * 3)
    assert claude_analyzer.analyze_food_photo(JPEG, backend="glm") is None
    assert claude_analyzer.analyze_leftover_photo(
        JPEG, "the prompt", backend="glm") is None
    assert claude_analyzer.analyze_text_prompt("fix meal 2") is None
    assert len(cli.runs) == 3


# ─── A closed Claude usage window is remembered ──────────────────────

NOW = 1_790_000_000
CLOSED = "You have hit your usage limit. It resets at 3pm."


def _closed(resets_at=None, window="five_hour"):
    """A run the plan refused: its usage window is closed. [resets_at] is
    when the CLI says it opens again; None, it does not say."""
    info = {"status": "rejected", "rateLimitType": window,
            "isUsingOverage": False}
    if window is None:
        del info["rateLimitType"]
    if resets_at is not None:
        info["resetsAt"] = resets_at
    return (1, _stream(INIT, {"type": "rate_limit_event",
                              "rate_limit_info": info},
                       _api_error(429, CLOSED)))


def _scanned(client, model=None, backend="claude"):
    """A photo that the app's automatic scan found: nobody waits for it."""
    return client.http.post("/api/analyze_photo", headers=KEY, json={
        "image_b64": base64.b64encode(JPEG).decode(), "backend": backend,
        "automatic": True, **({"model": model} if model else {})})


@pytest.fixture
def window_clock(monkeypatch):
    """Both clocks of the closed window, moved together by hand."""
    now = [0.0]
    monkeypatch.setattr(claude_analyzer, "_closed_window_clock",
                        lambda: 1000.0 + now[0])
    monkeypatch.setattr(claude_analyzer, "_closed_window_wall_clock",
                        lambda: NOW + now[0])
    return now


def test_a_closed_window_is_one_run_until_the_time_the_cli_names(
        client, server, monkeypatch, window_clock):
    """Every photo of a scan started a run that the same closed window
    refused. The first refusal answers the scan's next photos, without a
    run, until the window opens; then a photo runs again."""
    cli = _Cli(monkeypatch, _closed(NOW + 300))
    assert _later(_scanned(client), retry_after=300) == CLOSED
    for offset, left in ((0.0, 300), (60.5, 240), (299.5, 1)):
        window_clock[0] = offset
        assert _later(_scanned(client), retry_after=left) == CLOSED
    assert len(cli.runs) == 1
    window_clock[0] = 300.0
    assert _scanned(client).status_code == 200
    assert len(cli.runs) == 2


def test_a_closed_window_is_asked_again_every_ten_minutes(
        client, server, monkeypatch, window_clock):
    """The window can open before the time the CLI named (usage credits, a
    larger plan): then the scan's photos are held back for ten minutes at
    most."""
    cli = _Cli(monkeypatch, _closed(NOW + 5 * 3600), _closed(NOW + 5 * 3600))
    _later(_scanned(client), retry_after=600)
    window_clock[0] = 599.0
    _later(_scanned(client), retry_after=1)
    assert len(cli.runs) == 1
    window_clock[0] = 600.0
    _later(_scanned(client), retry_after=600)    # still closed: one run
    _later(_scanned(client), retry_after=600)
    assert len(cli.runs) == 2
    window_clock[0] = 1200.0                     # opened early
    assert _scanned(client).status_code == 200
    assert _scanned(client).status_code == 200


@pytest.mark.parametrize("resets_at", [
    None, 0, NOW - 60, "soon", True, float("inf")],
    ids=["none", "zero", "past", "words", "bool", "infinite"])
def test_a_closed_window_without_a_usable_time_is_held_ten_minutes(
        client, server, monkeypatch, window_clock, resets_at):
    cli = _Cli(monkeypatch, _closed(resets_at))
    _later(_scanned(client), retry_after=600)
    window_clock[0] = 599.0
    _later(_scanned(client), retry_after=1)
    assert len(cli.runs) == 1
    window_clock[0] = 600.0
    assert _scanned(client).status_code == 200


def test_a_photo_added_by_hand_always_makes_its_run(
        client, server, monkeypatch, window_clock):
    """The user waits for it, and may just have bought usage credits. Its
    answer opens the window for the scan's photos too."""
    cli = _Cli(monkeypatch, _closed(NOW + 5 * 3600), _closed(NOW + 5 * 3600))
    _later(_scanned(client), retry_after=600)
    window_clock[0] = 60.0
    _later(_photo(client), retry_after=600)      # a run, refused as well
    assert len(cli.runs) == 2
    window_clock[0] = 120.0
    _later(_scanned(client), retry_after=540)
    assert len(cli.runs) == 2
    assert _photo(client).status_code == 200
    assert _scanned(client).status_code == 200
    assert len(cli.runs) == 4


@pytest.mark.parametrize("marked", ["yes", 1, None, False])
def test_only_true_marks_an_automatic_photo(
        client, server, monkeypatch, window_clock, marked):
    cli = _Cli(monkeypatch, _closed(NOW + 300))
    _later(_scanned(client), retry_after=300)
    reply = client.http.post("/api/analyze_photo", headers=KEY, json={
        "image_b64": base64.b64encode(JPEG).decode(), "automatic": marked})
    assert reply.status_code == 200
    assert len(cli.runs) == 2


@pytest.mark.parametrize("events", [
    [],
    [{"type": "rate_limit_event", "rate_limit_info": {
        "status": "rejected", "isUsingOverage": False}}],
], ids=["bare", "as_the_cli_writes_it"])
def test_a_short_limit_of_the_service_is_no_closed_window(
        client, server, monkeypatch, window_clock, events):
    """A 429 with no word about the plan's window: the service limits
    requests for a moment, and the next photo may go through at once. The
    CLI writes a rejected rate_limit_info for it as well, one that names
    no window and no time (2.1.354)."""
    words = ("API Error: Server is temporarily limiting requests "
             "(not your usage limit)")
    cli = _Cli(monkeypatch,
               (1, _stream(INIT, *events, _api_error(429, words))))
    assert _later(_scanned(client)) == words
    assert _scanned(client).status_code == 200
    assert len(cli.runs) == 2


def test_a_run_that_usage_credits_pay_for_is_no_closed_window(
        client, server, monkeypatch, window_clock):
    """The plan's window is used up, but credits let the run through: when
    the service then limits requests for a moment, the scan's next photo
    may go through at once too."""
    cli = _Cli(monkeypatch, (1, _stream(
        INIT, {"type": "rate_limit_event", "rate_limit_info": {
            "status": "rejected", "resetsAt": NOW + 300,
            "rateLimitType": "five_hour", "overageStatus": "allowed",
            "isUsingOverage": True}},
        _api_error(429, "API Error: Server is temporarily limiting "
                        "requests (not your usage limit)"))))
    _later(_scanned(client))
    assert _scanned(client).status_code == 200
    assert len(cli.runs) == 2


def test_a_closed_window_answers_before_it_waits_for_the_cli(
        client, server, monkeypatch, window_clock):
    cli = _Cli(monkeypatch, _closed(NOW + 300))
    _later(_scanned(client), retry_after=300)
    assert claude_analyzer._CLI_LOCK.acquire(blocking=False)
    try:
        _later(_scanned(client), retry_after=300)
    finally:
        claude_analyzer._CLI_LOCK.release()
    assert len(cli.runs) == 1


def test_a_photo_that_waited_behind_the_refused_run_makes_no_second_one(
        client, server, monkeypatch, window_clock):
    """The check is made again with the CLI in hand."""
    cli = _Cli(monkeypatch)

    def cli_for_request(raise_on_busy, kind, declined):
        # The run this photo waited behind was refused meanwhile.
        claude_analyzer._hold_closed_window(
            "", claude_analyzer.PlanRefused(
                CLOSED, window_closed=True, resets_at=NOW + 300))
        return claude_analyzer._CLI_LOCK.acquire(blocking=False)

    monkeypatch.setattr(claude_analyzer, "_cli_for_request",
                        cli_for_request)
    _later(_scanned(client), retry_after=300)
    assert cli.runs == []
    assert claude_analyzer._CLI_LOCK.locked() is False


def test_a_closed_window_holds_back_only_photos_on_that_model(
        client, server, monkeypatch, window_clock):
    """Another model, or another plan, can have a window of its own."""
    monkeypatch.setenv("DOUBAO_PLAN_KEY", "doubao-plan-key-0123456789")
    cli = _Cli(monkeypatch, _closed(NOW + 300))
    _later(_scanned(client, "opus"), retry_after=300)
    assert _scanned(client, "sonnet").status_code == 200
    assert _scanned(client).status_code == 200
    assert _scanned(client, backend="doubao").status_code == 200
    assert len(cli.runs) == 4
    _later(_scanned(client, "opus"), retry_after=300)
    assert len(cli.runs) == 4


@pytest.mark.parametrize("ask", [_leftover, _text])
def test_an_answered_request_opens_the_closed_window_again(
        client, server, monkeypatch, window_clock, ask):
    """What the user starts and waits for always makes its run."""
    cli = _Cli(monkeypatch, _closed(NOW + 300), _closed(NOW + 300),
               (0, _stream(INIT, _answer(json.dumps(GOOD))))
               if ask is _leftover
               else (0, json.dumps(_answer(json.dumps({"actions": []})))))
    _later(_scanned(client), retry_after=300)
    assert _later(ask(client)) == CLOSED    # its own run, refused as well
    assert len(cli.runs) == 2
    _later(_scanned(client), retry_after=300)
    assert len(cli.runs) == 2
    assert ask(client).status_code == 200
    assert _scanned(client).status_code == 200
    assert len(cli.runs) == 4


def test_a_new_sign_in_opens_the_closed_window_again(
        client, server, monkeypatch, window_clock, tmp_path):
    """The new token may be another account's."""
    import claude_auth
    monkeypatch.setenv("CLAUDE_CODE_OAUTH_TOKEN", "old")
    cli = _Cli(monkeypatch, _closed(NOW + 300))
    _later(_scanned(client), retry_after=300)
    claude_auth.apply_token_to_env("new", env_path=tmp_path / ".env")
    assert _scanned(client).status_code == 200
    assert len(cli.runs) == 2


def test_a_refusal_of_the_old_account_does_not_hold_the_new_one(
        client, server, monkeypatch, window_clock, tmp_path):
    """The sign-in changed while the refused run was on its way."""
    import claude_auth
    monkeypatch.setenv("CLAUDE_CODE_OAUTH_TOKEN", "old")
    cli = _Cli(monkeypatch, _closed(NOW + 300))
    refused = claude_analyzer.subprocess.run

    def run(cmd, **kwargs):
        if len(cli.runs) == 0:
            claude_auth.apply_token_to_env("new", env_path=tmp_path / ".env")
        return refused(cmd, **kwargs)

    monkeypatch.setattr(claude_analyzer.subprocess, "run", run)
    _later(_scanned(client))
    assert _scanned(client).status_code == 200


def test_credits_are_no_closed_window(client, server, monkeypatch,
                                      window_clock):
    """Terminal, as before: said for every photo, by a run of its own."""
    words = "Fable 5 requires usage credits. /model to switch models."
    cli = _Cli(monkeypatch, (1, _stream(INIT, _api_error(429, words))),
               (1, _stream(INIT, _api_error(429, words))))
    _terminal(_scanned(client), reason=words)
    _terminal(_scanned(client), reason=words)
    assert len(cli.runs) == 2


def test_a_telegram_photo_is_not_held_back_by_a_closed_window(
        client, server, monkeypatch, window_clock):
    cli = _Cli(monkeypatch, _closed(NOW + 300), _closed(NOW + 300))
    _later(_scanned(client), retry_after=300)
    assert claude_analyzer.analyze_food_photo(JPEG) is None
    assert len(cli.runs) == 2


# ─── When the plan answers again ─────────────────────────────────────

@pytest.mark.parametrize("ask", [_photo, _leftover, _text])
def test_a_closed_window_says_when_it_opens(client, server, window_clock,
                                            monkeypatch, ask):
    """Retry-After is only how long automatic photos are held back here (ten
    minutes at most); the phone shows the user the plan's own time."""
    _Cli(monkeypatch, _closed(NOW + 7200.9))
    body = ask(client).get_json()
    assert (body["code"], body["resets_at"]) == ("plan_limit", NOW + 7200)


def test_a_photo_held_back_without_a_run_says_it_too(
        client, server, window_clock, monkeypatch):
    cli = _Cli(monkeypatch, _closed(NOW + 7200))
    for _ in range(2):
        body = _scanned(client).get_json()
        assert (body["code"], body["resets_at"]) == ("plan_limit", NOW + 7200)
    assert len(cli.runs) == 1


@pytest.mark.parametrize("window, code", [
    ("five_hour", "plan_limit"), ("seven_day", "plan_limit"),
    ("seven_day_opus", "model_limit"), ("seven_day_sonnet", "model_limit"),
    ("seven_day_something_new", None), (None, None), (["odd"], None)])
def test_a_limit_of_one_model_is_not_called_the_plans(
        client, server, window_clock, monkeypatch, window, code):
    """Another model on the same plan may answer at once. A window this
    server does not know is called neither. The answer without a run says
    the same."""
    cli = _Cli(monkeypatch, _closed(NOW + 7200, window))
    for _ in range(2):
        body = _scanned(client, model="opus").get_json()
        assert body.get("code") == code
        assert body.get("resets_at") == (NOW + 7200 if code else None)
        assert body["reason"] == CLOSED
    assert len(cli.runs) == 1


@pytest.mark.parametrize("at", [None, 0, NOW - 60, NOW])
def test_a_time_that_is_over_is_not_sent(client, server, window_clock,
                                         monkeypatch, at):
    _Cli(monkeypatch, _closed(at))
    assert set(_photo(client).get_json()) == {"error", "reason", "retry"}


# ─── The sign-in the phone sees ──────────────────────────────────────

def _login(client):
    return client.http.post("/api/auth_check", headers=KEY,
                            json={}).get_json()["claude_login"]


def test_a_refused_sign_in_is_not_shown_as_signed_in(client, server,
                                                     monkeypatch):
    """The phone's page said "Signed in" while every meal waited for a new
    sign-in."""
    monkeypatch.setenv("CLAUDE_CODE_OAUTH_TOKEN", "sk-ant-oat01-old")
    claude_analyzer.forget_closed_windows()
    assert _login(client) == "token"
    _Cli(monkeypatch, (1, _stream(INIT, OVERLOADED)),
         (1, _stream(INIT, EXPIRED)))
    _text(client)
    assert _login(client) == "token"  # the service was down, no more
    _text(client)
    assert _login(client) == "none"
    assert _text(client).status_code == 200
    assert _login(client) == "token"


def test_a_new_sign_in_is_shown_even_when_an_old_run_ends_after_it(
        client, server, monkeypatch):
    monkeypatch.setenv("CLAUDE_CODE_OAUTH_TOKEN", "sk-ant-oat01-old")

    def run(cmd, **kwargs):
        # The phone signs in while the run with the old token is under way.
        monkeypatch.setenv("CLAUDE_CODE_OAUTH_TOKEN", "sk-ant-oat01-new")
        claude_analyzer.forget_closed_windows()
        return SimpleNamespace(returncode=1, stdout=_stream(INIT, EXPIRED),
                               stderr="")
    monkeypatch.setattr(claude_analyzer.subprocess, "run", run)
    assert _later(_text(client)) == SIGN_IN_REFUSED.format(401)
    assert _login(client) == "token"


def test_another_plans_refused_key_leaves_the_sign_in_alone(
        client, server, monkeypatch):
    monkeypatch.setenv("CLAUDE_CODE_OAUTH_TOKEN", "sk-ant-oat01-old")
    monkeypatch.setenv("GLM_PLAN_KEY", GLM_KEY)
    claude_analyzer.forget_closed_windows()
    _Cli(monkeypatch, (1, _stream(INIT, EXPIRED)))
    _text(client, backend="glm")
    assert _login(client) == "token"


# ─── An answer that was printed counts (a real CLI process) ──────────

def _real_cli(monkeypatch, tmp_path, body):
    """A stand-in CLI that runs [body] with the result line in RESULT.
    Returns the file that gets one letter for each run."""
    import sys
    runs = tmp_path / "runs"
    cli = tmp_path / "claude"
    cli.write_text(
        f"#!{sys.executable}\nimport sys, time\nsys.stdin.read()\n"
        f"open({str(runs)!r}, 'a').write('x')\n"
        f"RESULT = {json.dumps(_answer(json.dumps(GOOD)))!r}\n" + body)
    cli.chmod(0o755)
    monkeypatch.setattr(claude_analyzer.shutil, "which",
                        lambda name, *a, **k: str(cli))
    monkeypatch.setenv("CLAUDE_ANALYZER_BIN", str(cli))
    monkeypatch.setattr(claude_analyzer, "_timeout_seconds", lambda: 2)
    return runs


@pytest.mark.parametrize("ask", [_photo, _text])
@pytest.mark.parametrize("body", [
    "print(RESULT, flush=True)\ntime.sleep(30)\n",
    "print(RESULT)\nsys.exit(1)\n",
    "sys.stderr.buffer.write(b'caf\\xe9')\nprint(RESULT)\n",
    "sys.stdout.buffer.write(b'caf\\xe9\\n')\n"
    "sys.stdout.flush()\nprint(RESULT)\n",
    "print('Warning: something')\nprint(RESULT)\n",
], ids=["does-not-end", "exits-1", "odd-byte-on-stderr", "odd-byte",
        "a-warning-first"])
def test_a_printed_answer_is_used(client, server, monkeypatch, tmp_path,
                                  ask, body):
    runs = _real_cli(monkeypatch, tmp_path, body)
    assert ask(client).status_code == 200
    assert runs.read_text() == "x"


def test_a_run_that_printed_no_answer_still_times_out(
        client, server, monkeypatch, tmp_path):
    _real_cli(monkeypatch, tmp_path,
              "print(RESULT[:40], flush=True)\ntime.sleep(30)\n")
    assert "timed out" in _later(_photo(client))
