"""Contract tests pinning the google-genai SDK surface this project depends on.

telegram_bot.py constructs genai.Client(api_key=...) and calls
client.models.generate_content(...), then reads response.text. If a future
blind upgrade of google-genai renames or removes any of these, or changes
what such a call sends or raises, these tests fail fast in CI instead of at
meal time. The pins in requirements.txt are checked here too.

All assertions run offline: constructing a Client or a config object performs
no network I/O, and the calls go to an httpx MockTransport.
"""

from pathlib import Path

import pytest
from google import genai
from google.genai import types
from packaging.requirements import Requirement
from packaging.utils import canonicalize_name

ROOT = Path(__file__).resolve().parents[1]


def _requirements():
    reqs = []
    for line in (ROOT / "requirements.txt").read_text().splitlines():
        line = line.split("#", 1)[0].strip()
        if line:
            reqs.append(Requirement(line))
    return reqs


def _for_python(name, python):
    """The requirements.txt lines for [name] that pip applies on [python]."""
    env = {"python_version": python, "python_full_version": f"{python}.0"}
    return [r for r in _requirements()
            if canonicalize_name(r.name) == canonicalize_name(name)
            and (r.marker is None or r.marker.evaluate(env))]


# ─── The pins (review 2026-11-12, C43) ──────────────────────────────────

def test_the_sdk_keeps_an_exact_pin_past_the_one_that_capped_pillow():
    """A blind upgrade is what this file guards against, so the SDK keeps
    an exact pin, the same on every Python the server supports (3.9 and
    up: CI installs it on 3.9 and 3.10, the VM runs 3.10, a Mac 3.12).
    0.3.0 required pillow<12.0.0; from 1.0 on the SDK needs no Pillow."""
    for python in ("3.9", "3.10", "3.11", "3.12"):
        (sdk,) = _for_python("google-genai", python)
        (spec,) = sdk.specifier
        assert spec.operator == "==", sdk
        assert not spec.version.startswith("0."), sdk


# (Python, the newest release of the newest Pillow line it can install,
# releases it must never be left on.) 12.x needs Python 3.10, 13.x 3.11.
PILLOW_FLOORS = (
    ("3.9", "11.3.0", ("10.2.0", "11.2.1")),
    ("3.10", "12.3.0", ("11.3.0", "12.2.0")),
    ("3.11", "12.3.0", ("11.3.0", "12.2.0")),
    ("3.12", "12.3.0", ("11.3.0", "12.2.0")),
)


@pytest.mark.parametrize("python,floor,refused", PILLOW_FLOORS)
def test_the_photo_decoder_is_never_left_on_an_older_pillow(
        python, floor, refused):
    """The server decodes untrusted photos with Pillow. google-genai 0.3.0
    required pillow<12, so the VM stayed on Pillow 11.3.0, which OSV lists
    96 advisories for (2026-12-12; 12.3.0 has 62, 13.0.0 none, but 13
    needs Python 3.11 and the VM runs 3.10). A floor, not just no cap: pip
    keeps an installed Pillow that a requirement still admits."""
    (pillow,) = _for_python("Pillow", python)
    assert pillow.specifier.contains(floor), pillow
    for release in refused:
        assert not pillow.specifier.contains(release), (pillow, release)


def test_genai_exposes_client():
    assert hasattr(genai, "Client")


def test_client_models_generate_content_exists():
    # A dummy API key is fine: Client construction does not hit the network.
    client = genai.Client(api_key="test-key")
    assert hasattr(client.models, "generate_content")
    assert callable(client.models.generate_content)


def test_generate_content_config_accepts_response_mime_type():
    config = types.GenerateContentConfig(response_mime_type="application/json")
    assert config.response_mime_type == "application/json"


def test_generate_content_response_has_text_attribute():
    assert hasattr(types.GenerateContentResponse, "text")


# ─── The calls the server makes, through the real SDK (C43) ─────────────
#
# Offline: an httpx MockTransport answers in Gemini's place (every SDK
# release from 1.0 on sends through httpx). telegram_bot's own code builds
# each call, so these check what the server sends and what it reads back.

try:
    import httpx
except ImportError:  # the 0.x SDK sent through requests
    httpx = None

pinned_sdk = pytest.mark.skipif(
    httpx is None or int(genai.__version__.split(".")[0]) < 1,
    reason="the installed google-genai is older than requirements.txt's "
           "pin: pip install -r requirements.txt")


def _client(handler):
    return genai.Client(
        api_key="test-key",
        http_options=types.HttpOptions(
            client_args={"transport": httpx.MockTransport(handler)}))


def _reply(text):
    return {"candidates": [{"content": {"role": "model",
                                        "parts": [{"text": text}]},
                            "finishReason": "STOP"}]}


def _field(obj, snake, camel):
    return obj[snake] if snake in obj else obj[camel]


@pinned_sdk
@pytest.mark.parametrize("normalized", [True, False],
                         ids=["the normalized JPEG", "the original bytes"])
def test_a_photo_reaches_gemini_as_the_prompt_and_one_jpeg(normalized):
    """The worker's normalized JPEG goes as an inline Part; without one,
    _prepare_image_for_gemini hands the SDK a PIL image to encode."""
    import base64
    import io
    import json

    import telegram_bot
    from PIL import Image

    buf = io.BytesIO()
    Image.new("RGB", (1600, 1200), (200, 120, 60)).save(buf, format="JPEG")
    photo = buf.getvalue()
    analysis = {"is_food": True, "meal_description": "Noodles",
                "total_calories": 520}
    sent = []

    def handler(request):
        sent.append(request)
        return httpx.Response(200, json=_reply(json.dumps(analysis)))

    out = telegram_bot._analyze_food_photo_once(
        _client(handler), photo,
        normalized_bytes=(telegram_bot._normalize_photo_for_analysis(photo)
                          if normalized else None))

    assert out == analysis
    (request,) = sent
    assert request.url.path.endswith(
        f"/models/{telegram_bot.GEMINI_MODEL}:generateContent")
    assert request.headers["x-goog-api-key"] == "test-key"
    body = json.loads(request.content)
    (content,) = body["contents"]
    prompt, image = content["parts"]
    assert prompt == {"text": telegram_bot.FOOD_DETECTION_PROMPT}
    blob = _field(image, "inline_data", "inlineData")
    data = blob["data"]
    jpeg = base64.b64decode(data + "=" * (-len(data) % 4), altchars=b"-_")
    assert _field(blob, "mime_type", "mimeType") == "image/jpeg"
    decoded = Image.open(io.BytesIO(jpeg))
    assert decoded.format == "JPEG"
    assert decoded.size == ((1568, 1176) if normalized else (1024, 768))
    config = _field(body, "generation_config", "generationConfig")
    assert _field(config, "response_mime_type", "responseMimeType") == \
        "application/json"


@pinned_sdk
def test_the_probe_and_a_text_edit_read_the_reply_text():
    import json

    import telegram_bot

    sent = []

    def handler(request):
        sent.append(json.loads(request.content))
        return httpx.Response(200, json=_reply("OK"))

    client = _client(handler)
    probe = telegram_bot._generate_content_with_deadline(
        client, model=telegram_bot.GEMINI_MODEL,
        contents="Reply with exactly OK.")
    edit = telegram_bot._generate_content_with_deadline(
        client, model=telegram_bot.GEMINI_MODEL, contents=["make lunch 600"],
        config=telegram_bot.GEMINI_JSON_CONFIG)

    assert probe.text == "OK" and edit.text == "OK"
    assert [content["parts"] for body in sent for content in body["contents"]] \
        == [[{"text": "Reply with exactly OK."}], [{"text": "make lunch 600"}]]


# Gemini's error bodies, and the health category the bot files each under.
GEMINI_ERRORS = {
    "rate limit": (429, "RESOURCE_EXHAUSTED", "Resource has been exhausted "
                   "(e.g. check quota).", [], "quota_rate_limit"),
    "daily free-tier quota": (
        429, "RESOURCE_EXHAUSTED", "You exceeded your current quota. Quota "
        "exceeded for metric: generativelanguage.googleapis.com/"
        "generate_content_free_tier_requests, limit: 20",
        [{"@type": "type.googleapis.com/google.rpc.QuotaFailure",
          "violations": [{"quotaId": "GenerateRequestsPerDayPerProject"
                                     "PerModel-FreeTier"}]}],
        "daily_quota_exhausted"),
    "bad key": (400, "INVALID_ARGUMENT", "API key not valid. Please pass a "
                "valid API key.",
                [{"@type": "type.googleapis.com/google.rpc.ErrorInfo",
                  "reason": "API_KEY_INVALID"}], "auth"),
    # The bot knows a 402 by the status at the start of the error's text.
    "unpaid account": (402, "RESOURCE_EXHAUSTED", "Payment required.", [],
                       "billing"),
    "project to verify": (
        403, "PERMISSION_DENIED", "The caller does not have permission",
        [{"@type": "type.googleapis.com/google.rpc.ErrorInfo",
          "reason": "FREE_TIER_VERIFICATION_REQUIRED"}], "project_blocked"),
    "overloaded": (503, "UNAVAILABLE", "The model is overloaded. Please try "
                   "again later.", [], "network_service"),
    "no such model": (404, "NOT_FOUND", "models/gemini-x is not found for "
                      "API version v1beta.", [], "model_error"),
}


@pinned_sdk
@pytest.mark.parametrize("case", list(GEMINI_ERRORS))
def test_an_error_reply_keeps_its_health_category_and_is_sent_once(case):
    """_classify_gemini_error reads the error's text, and the bot's own
    retry loop decides on a retry: the SDK must raise once, not retry by
    itself (no retry_options), and say the status in its message."""
    import telegram_bot

    code, status, message, details, category = GEMINI_ERRORS[case]
    sent = []

    def handler(request):
        sent.append(request)
        return httpx.Response(code, json={"error": {
            "code": code, "message": message, "status": status,
            "details": details}})

    with pytest.raises(Exception) as caught:
        telegram_bot._generate_content_with_deadline(
            _client(handler), model=telegram_bot.GEMINI_MODEL,
            contents=["x"], config=telegram_bot.GEMINI_JSON_CONFIG)

    assert len(sent) == 1
    assert telegram_bot._classify_gemini_error(caught.value) == category


# A failed connection, as the SDK raises it once it sends through httpx:
# only the OS's words. 0.3.0 raised requests errors, whose text always
# named the HTTPSConnectionPool, and the CONNECTION token filed them under
# network_service (review 2026-12-12).
TRANSPORT_ERRORS = {
    "no DNS": ("ConnectError",
               "[Errno -3] Temporary failure in name resolution"),
    "no route": ("ConnectError", "[Errno 101] Network is unreachable"),
    "TLS cut": ("ConnectError",
                "EOF occurred in violation of protocol (_ssl.c:1006)"),
    "dropped": ("RemoteProtocolError",
                "Server disconnected without sending a response."),
    "read timeout": ("ReadTimeout", "The read operation timed out"),
    # A proxy's own answer, not Gemini's: no unpaid bill.
    "proxy refusal": ("ProxyError", "402 Payment Required"),
}


@pinned_sdk
@pytest.mark.parametrize("case", list(TRANSPORT_ERRORS))
def test_a_failed_connection_is_filed_as_network_trouble(case):
    import telegram_bot

    kind, message = TRANSPORT_ERRORS[case]
    sent = []

    def handler(request):
        sent.append(request)
        raise getattr(httpx, kind)(message, request=request)

    with pytest.raises(httpx.TransportError) as caught:
        telegram_bot._generate_content_with_deadline(
            _client(handler), model=telegram_bot.GEMINI_MODEL,
            contents=["x"], config=telegram_bot.GEMINI_JSON_CONFIG)

    assert len(sent) == 1
    assert telegram_bot._classify_gemini_error(caught.value) == \
        "network_service"
