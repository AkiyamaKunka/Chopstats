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
refused the request itself (400 or 413: the image or the prompt), a plan
that needs credits, and a GLM run whose vision tool never ran.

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
    left, the model answers GOOD."""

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


def _later(resp):
    """The come-back-later 503, and its reason."""
    assert resp.status_code == 503, (resp.status_code, resp.get_data())
    body = resp.get_json()
    assert body["error"] == "claude_unavailable"
    assert body["retry"] == "later", body
    assert not isinstance(body["retry"], bool)
    assert set(body) == {"error", "reason", "retry"}
    assert "Retry-After" not in resp.headers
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


def test_a_blind_glm_run_stays_terminal(client, server, monkeypatch):
    """The vision tool never ran, and the model answered about a photo it
    never saw: the run happened, so the verdict stays."""
    monkeypatch.setenv("GLM_PLAN_KEY", GLM_KEY)
    _Cli(monkeypatch, (0, json.dumps(_answer(json.dumps(GOOD), turns=1))))
    _terminal(_photo(client, backend="glm"))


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
    (1, _stream(INIT, EXPIRED)),
    (-9, ""),
], ids=["signed-out", "killed"])
def test_a_telegram_photo_still_takes_the_file_path_then_gemini(
        server, monkeypatch, outcome):
    """A Telegram photo's prompt is the server's own: a stream run that
    gave no answer is still tried once on the Read-file path, and a
    failure there is still None, for Gemini. Nothing is raised."""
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
