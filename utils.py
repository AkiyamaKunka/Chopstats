"""
Shared utilities for CalorieTracker.
"""

import json
import logging
import math
import os
import re
import socket
import socketserver
import threading
import time
from typing import List, Optional

import requests

from config import PUSHPLUS_TOKEN
# Shared with the app via shared/constants.json (shared_generated imports
# nothing, so this adds no cycle).
from shared_generated import (
    API_LEFTOVER_MAX_CHARS,
    CALORIE_MAGNITUDE_LIMIT,
    MEAL_MISMATCH_MIN_KCAL,
    MEAL_MISMATCH_PCT,
)


# At most this many '{' or '[' starts are tried when a reply and its
# first-to-last cut both fail to decode (the same cap as coerce.dart).
_AI_JSON_MAX_STARTS = 64


def _balanced_end(text: str, start: int) -> int:
    """Index of the bracket that closes the '{' or '[' at [start], counting
    only that bracket's own kind and nothing inside a JSON string (an
    escaped character is skipped); -1 when it never closes."""
    opener = text[start]
    closer = "}" if opener == "{" else "]"
    depth = 0
    in_string = False
    i = start
    while i < len(text):
        c = text[i]
        if in_string:
            if c == "\\":
                i += 2
                continue
            if c == '"':
                in_string = False
        elif c == '"':
            in_string = True
        elif c == opener:
            depth += 1
        elif c == closer:
            depth -= 1
            if depth == 0:
                return i
        i += 1
    return -1


def _opens_json_value(text: str, start: int) -> bool:
    """Whether the '{' or '[' at [start] opens a JSON value rather than
    prose such as '{note' or '[Estimate': after JSON whitespace (space,
    tab, CR, LF) a '{' is followed by '"' or '}', a '[' by '{', '[' or
    '"', or the reply ends there."""
    i = start + 1
    while i < len(text) and text[i] in " \t\r\n":
        i += 1
    if i == len(text):
        return True
    return text[i] in ('"}' if text[start] == "{" else '{["')


def _lone_json_value(text: str):
    """The one JSON object, or non-empty array of objects, among the
    balanced '{...}' and '[...]' spans of [text]; None when there is none
    or more than one. Starts are tried left to right (at most
    _AI_JSON_MAX_STARTS); a span that closes is skipped whole, decoded or
    not, so a piece of a broken object is never the answer. A start that
    never closes gives way to the next one only when it is prose
    (_opens_json_value): one that opens a JSON value means the reply was
    cut short, and a complete piece inside it is no answer either (r3parse-1
    review, 2026-12-13)."""
    found = []
    pos = 0
    for _ in range(_AI_JSON_MAX_STARTS):
        starts = [p for p in (text.find("{", pos), text.find("[", pos)) if p != -1]
        if not starts:
            break
        start = min(starts)
        end = _balanced_end(text, start)
        if end == -1:
            if _opens_json_value(text, start):
                return None
            pos = start + 1
            continue
        try:
            value = json.loads(text[start:end + 1])
        except (ValueError, RecursionError):
            value = None
        if isinstance(value, dict) or (
                isinstance(value, list) and value
                and all(isinstance(item, dict) for item in value)):
            found.append(value)
            if len(found) > 1:
                return None
        pos = end + 1
    return found[0] if found else None


def _decode_reply(text: str):
    """json.loads, with nesting deeper than it goes (a RecursionError; the
    app's jsonDecode has no such limit) raised as the JSONDecodeError of a
    reply that does not decode, so the fallback after it still runs
    (review of r4mut3, 2026-12-13)."""
    try:
        return json.loads(text)
    except RecursionError:
        raise json.JSONDecodeError(
            "Nesting too deep to decode", text, 0) from None


def parse_ai_json(text: str) -> dict:
    """Parse JSON from a model's reply, tolerating markdown fences and prose
    around the payload (spec §3.4). The whole reply first, then the cut from
    its first '{' or '[' to its last '}' or ']'; when a bracket in the prose
    breaks that cut, the reply's one balanced object or array of objects
    (_lone_json_value). Raises the cut's JSONDecodeError when none is
    found, two are or the reply was cut short (r3parse-1, 2026-12-13); a
    part nested too deep to decode is a part that does not decode."""
    content = (text or "").strip()
    if content.startswith("```"):
        content = re.sub(r"^```(?:json)?\s*", "", content, flags=re.IGNORECASE)
        content = re.sub(r"\s*```$", "", content)

    try:
        return _decode_reply(content)
    except json.JSONDecodeError:
        start_candidates = [pos for pos in (content.find("{"), content.find("[")) if pos != -1]
        if not start_candidates:
            raise

        start = min(start_candidates)
        end_obj = content.rfind("}")
        end_arr = content.rfind("]")
        end = max(end_obj, end_arr)
        if end <= start:
            raise

        try:
            return _decode_reply(content[start:end + 1])
        except json.JSONDecodeError:
            lone = _lone_json_value(content)
            if lone is None:
                raise
            return lone


def finite_for_json(value):
    """[value] (parsed JSON: dicts, lists, scalars) with every float that
    is not finite replaced by None, at any depth; a copy of each dict and
    list on the way, nothing else changed.

    json.loads reads a model's NaN, Infinity and -Infinity literals, and
    turns 1e400 into Infinity. JSON has no such numbers: Flask writes them
    as bare NaN/Infinity tokens, which a strict reader (the app's
    jsonDecode) refuses together with the whole reply (2026-12-12). None,
    not 0: the app reads a missing number as it reads the Infinity its
    own providers' 1e400 gives (safeNumber's 0, no leftover fraction),
    where a 0 fraction would say nothing is left. For what the app API
    sends; the Telegram path stores the raw answer and its readers guard
    (safe_number)."""
    if isinstance(value, float):
        return value if math.isfinite(value) else None
    if isinstance(value, dict):
        return {key: finite_for_json(item) for key, item in value.items()}
    if isinstance(value, list):
        return [finite_for_json(item) for item in value]
    return value


def _as_number(value):
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return None
    # Magnitude guard: absurd values from hallucinated JSON (400-digit ints,
    # 1e400 -> inf) overflow int/float arithmetic downstream, and inf/NaN are
    # never real calorie counts. NaN fails this range test too.
    if not (-CALORIE_MAGNITUDE_LIMIT < value < CALORIE_MAGNITUDE_LIMIT):
        return None
    return value


def safe_number(value, default=0):
    """Bounded numeric coercion for untrusted analysis fields.

    Returns `default` for anything _as_number rejects (non-numerics, bools,
    inf/NaN, absurd magnitudes) so accumulations can never raise.
    """
    number = _as_number(value)
    return default if number is None else number


def report_number(value):
    """A report's sum or difference as it prints: a float without the
    binary noise its arithmetic left, so 23.7 + 69.4 + 14.9 reads 108.0,
    not 108.00000000000001 (h1213 review of r4math-1/2).

    Rounds a finite float to 6 decimals: far finer than any stored value
    and far coarser than the noise of a day's sums. A noise-sized negative
    becomes 0.0, not -0.0. Anything else (an int, a non-finite float) is
    returned as it is.
    """
    if isinstance(value, float) and math.isfinite(value):
        return round(value, 6) + 0.0
    return value


def safe_food_items(analysis):
    """The analysis's food_items as a list of dicts, tolerating any shape.

    Gemini's JSON mode guarantees syntax, not schema: food_items may be a
    scalar, and entries may be strings. Renderers iterate this instead of
    trusting the raw field.
    """
    if not isinstance(analysis, dict):
        return []
    items = analysis.get("food_items")
    if not isinstance(items, list):
        return []
    return [item for item in items if isinstance(item, dict)]


def meal_calorie_mismatch(analysis: dict):
    """Return the item-calorie sum when it contradicts the stored meal total.

    Gemini sometimes hallucinates a meal total that disagrees with its own
    per-item breakdown (observed in production: items summing to 135 kcal
    under a 1335 kcal total). Returns the item sum when the disagreement
    exceeds max(100 kcal, 20%), else None. Missing or non-numeric data is
    treated as consistent — a crashed warning would be worse than the bug
    it flags.
    """
    item_sum = 0
    counted = 0
    for item in safe_food_items(analysis):
        cal = _as_number(item.get("estimated_calories"))
        if cal is not None:
            item_sum += cal
            counted += 1
    total = _as_number(analysis.get("total_calories")) if isinstance(analysis, dict) else None
    if not counted or item_sum <= 0 or total is None:
        return None
    if abs(total - item_sum) > max(MEAL_MISMATCH_MIN_KCAL,
                                   MEAL_MISMATCH_PCT * max(total, item_sum)):
        return int(item_sum)
    return None


def parse_boolish(value) -> Optional[bool]:
    """Tri-state boolean parse: True/False for documented spellings, else None."""
    if value is None:
        return None

    normalized = str(value).strip().lower()
    if normalized in {"1", "true", "yes", "y", "on"}:
        return True
    if normalized in {"0", "false", "no", "n", "off"}:
        return False
    return None


def telegram_polling_enabled() -> bool:
    """Whether the chat bot runs: yes, unless TELEGRAM_POLLING switches it
    off. Then the server serves the app only, and no command sent to the
    chat gets an answer."""
    return parse_boolish(os.environ.get("TELEGRAM_POLLING")) is not False


# How often, at most, a server says it closed connections at its cap.
_CAP_LOG_EVERY_S = 60


class ConnectionCapMixIn:
    """Put before socketserver.ThreadingMixIn (werkzeug's ThreadedWSGIServer,
    http.server.ThreadingHTTPServer), with ConnectionDeadlineMixIn on the
    handler. At most [max_connections] connections are served at once, one
    thread each: one more is closed at once, before a thread starts for it
    or a byte of it is read, and a warning says so (once a minute at most),
    so a flood of connections cannot use up the process's threads and file
    descriptors (r3ssec-1). A slot comes back when its connection's thread
    ends.

    And a deadline: [deadline_s] seconds after it was accepted a connection
    is shut down, unread and unanswered, unless its handler has let it stay
    (stay_past_deadline). A handler's socket timeout bounds ONE read: a
    client that sent a byte just inside it kept its connection, and its
    slot, for good, and as many such clients as the cap shut everyone else
    out (review of r3ssec-1). serve_forever's loop enforces it
    (service_actions), to its poll interval.
    """

    def __init__(self, *args, max_connections: int, deadline_s: float,
                 **kwargs):
        if not isinstance(self, socketserver.ThreadingMixIn):
            # A slot comes back when its connection's thread ends: with no
            # thread per connection none would, and after [max_connections]
            # requests every connection would be closed unanswered.
            raise TypeError(
                f"{type(self).__name__}: ConnectionCapMixIn needs a "
                "socketserver.ThreadingMixIn server")
        self._connection_slots = threading.BoundedSemaphore(max_connections)
        self._max_connections = max_connections
        self._deadline_s = deadline_s
        # socket -> monotonic deadline; None once it passed (shut down).
        self._deadlines = {}
        self._deadlines_lock = threading.Lock()
        self._refused = 0  # closed at the cap since the last warning
        self._refusal_logged_at = None
        super().__init__(*args, **kwargs)

    def process_request(self, request, client_address):
        if not self._connection_slots.acquire(blocking=False):
            self._refused += 1
            if (self._refusal_logged_at is None
                    or time.monotonic() - self._refusal_logged_at
                    >= _CAP_LOG_EVERY_S):
                self._log_refusals()
            self.shutdown_request(request)
            return
        with self._deadlines_lock:
            self._deadlines[request] = time.monotonic() + self._deadline_s
        try:
            super().process_request(request, client_address)
        except Exception:
            # No thread started (none left?): the slot is not in use.
            self._forget(request)
            self._connection_slots.release()
            raise

    def process_request_thread(self, request, client_address):
        try:
            super().process_request_thread(request, client_address)
        finally:
            self._forget(request)
            self._connection_slots.release()

    def _forget(self, request):
        with self._deadlines_lock:
            self._deadlines.pop(request, None)

    def _log_refusals(self):
        logging.getLogger("calorie_bot").warning(
            f"Connection limit ({self._max_connections} at once) reached: "
            f"{self._refused} new connection(s) closed unanswered. Slow or "
            "idle clients hold the slots; a reverse proxy or firewall in "
            "front stops a flood.")
        self._refused = 0
        self._refusal_logged_at = time.monotonic()

    def deadline_passed(self, request) -> bool:
        """True once [request]'s deadline shut it down: answer nothing."""
        with self._deadlines_lock:
            return (request in self._deadlines
                    and self._deadlines[request] is None)

    def stay_past_deadline(self, request) -> bool:
        """Lift [request]'s deadline; False when it passed first (the
        socket is shut down: answer nothing)."""
        with self._deadlines_lock:
            if (request in self._deadlines
                    and self._deadlines[request] is None):
                return False
            self._deadlines.pop(request, None)
            return True

    def service_actions(self):
        super().service_actions()
        now = time.monotonic()
        with self._deadlines_lock:
            late = [s for s, due in self._deadlines.items()
                    if due is not None and due <= now]
            for s in late:
                self._deadlines[s] = None
        for s in late:
            try:
                s.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass  # already closed
        if (self._refused and self._refusal_logged_at is not None
                and now - self._refusal_logged_at >= _CAP_LOG_EVERY_S):
            self._log_refusals()


class ConnectionDeadlineMixIn:
    """Put before an http.server.BaseHTTPRequestHandler subclass (werkzeug's
    WSGIRequestHandler is one) served by a ConnectionCapMixIn server. Once
    the request line and headers are in, a request that may_stay() is let
    past the server's deadline; any other (one without the key) must be
    done, answer and all, within it. Past the deadline nothing is answered.
    """

    def may_stay(self) -> bool:
        return True

    def parse_request(self):
        server, sock = self.server, self.connection
        if not hasattr(server, "deadline_passed"):
            return super().parse_request()
        if server.deadline_passed(sock):  # during the request line
            self.close_connection = True
            return False
        ok = super().parse_request()  # reads the headers
        if server.deadline_passed(sock):
            self.close_connection = True
            return False
        if ok and self.may_stay() and not server.stay_past_deadline(sock):
            self.close_connection = True
            return False
        return ok


def push_wechat(title: str, content: str, topic: Optional[str] = None) -> bool:
    """Send a plain-text WeChat notification via PushPlus. Never raises.

    Shared by the daily report and the bot's Telegram-outage alert — WeChat
    is the channel that still reaches the user when Telegram itself is down.
    Template "txt" renders `content` literally, so callers may pass user
    text without HTML-escaping it for PushPlus. Returns False (no-op)
    without PUSHPLUS_TOKEN, True only on a confirmed code-200 delivery.
    """
    if not PUSHPLUS_TOKEN:
        return False
    payload = {
        "token": PUSHPLUS_TOKEN,
        "title": title,
        "content": content,
        "template": "txt",
    }
    if topic is not None:
        payload["topic"] = topic
    try:
        response = requests.post("https://www.pushplus.plus/send", json=payload, timeout=10)
        response.raise_for_status()
        result = response.json()
        if result.get("code") == 200:
            return True
        logging.getLogger("calorie_bot").warning(f"PushPlus API error: {result}")
        return False
    except Exception as e:
        # Alert paths call this while already handling an outage; a push
        # failure must degrade to False, never become a second crash.
        logging.getLogger("calorie_bot").warning(f"PushPlus send failed: {e}")
        return False


def utf16_len(text: str) -> int:
    """Telegram measures message limits in UTF-16 code units, not codepoints."""
    return len(text.encode("utf-16-le")) // 2


def telegram_message_chunks(text: str, limit: int = 3900) -> List[str]:
    """Split a Telegram message into <=limit chunks without breaking normal lines.

    ``limit`` counts UTF-16 code units (Telegram's yardstick): astral emoji
    are 2 units each. Overlong lines are split codepoint-by-codepoint, so a
    boundary can never fall inside a surrogate pair.
    """
    chunks = []
    current = ""
    current_units = 0
    for line in str(text).splitlines(keepends=True):
        line_units = utf16_len(line)
        if line_units > limit:
            if current:
                chunks.append(current.rstrip())
                current = ""
                current_units = 0
            piece = ""
            piece_units = 0
            for ch in line:
                ch_units = 2 if ord(ch) > 0xFFFF else 1
                if piece_units + ch_units > limit:
                    chunks.append(piece.rstrip())
                    piece = ""
                    piece_units = 0
                piece += ch
                piece_units += ch_units
            if piece:
                chunks.append(piece.rstrip())
            continue

        if current and current_units + line_units > limit:
            chunks.append(current.rstrip())
            current = line
            current_units = line_units
        else:
            current += line
            current_units += line_units

    if current:
        chunks.append(current.rstrip())
    return chunks or [""]


def compact_leftover_original(raw) -> "Optional[str]":
    """Re-sanitize the app's compact original-analysis JSON for the
    leftover prompt (2026-08-05).

    The client already sends a whitelisted compact form, but this server
    NEVER embeds network JSON into a CLI prompt verbatim: the object is
    parsed and REBUILT from a field whitelist (numbers coerced, names
    stringified and length-capped), so no smuggled keys or oversized
    strings ride into the prompt. None = unusable input (caller 400s).
    """
    if isinstance(raw, (dict,)):
        parsed = raw
    else:
        if not isinstance(raw, str) or not raw.strip():
            return None
        if len(raw) > API_LEFTOVER_MAX_CHARS:
            return None
        try:
            parsed = json.loads(raw)
        except (json.JSONDecodeError, ValueError, RecursionError):
            # RecursionError: a deeply nested array bomb under the size
            # cap crashed the endpoint with a 500 (pressure-test find).
            return None
    if not isinstance(parsed, dict):
        return None
    try:
        # Force any lurking deep structure through a bounded round-trip
        # BEFORE fields are str()'d into the compact.
        json.dumps(parsed)
    except (RecursionError, ValueError, TypeError):
        return None

    def _num(v):
        n = safe_number(v, 0)
        return n if isinstance(n, (int, float)) else 0

    compact = {
        "meal_description": str(parsed.get("meal_description", "Meal"))[:300],
        "total_calories": _num(parsed.get("total_calories")),
        "total_protein_g": _num(parsed.get("total_protein_g")),
        "total_carbs_g": _num(parsed.get("total_carbs_g")),
        "total_fat_g": _num(parsed.get("total_fat_g")),
        "food_items": [
            {
                "name": str(item.get("name", "?"))[:200],
                "estimated_calories": _num(item.get("estimated_calories")),
            }
            for item in safe_food_items(parsed)[:30]
        ],
    }
    out = json.dumps(compact, ensure_ascii=False)
    if len(out) > API_LEFTOVER_MAX_CHARS:
        compact["food_items"] = []
        out = json.dumps(compact, ensure_ascii=False)
    return out


def compact_recent_meals(raw) -> "Optional[list]":
    """Sanitize the app's recent-meals list for the AUTO leftover check
    (2026-08-05): parsed and REBUILT from a whitelist per meal — same
    posture as compact_leftover_original. None = unusable (caller 400s);
    a valid-but-empty list is fine (no check requested).
    """
    if raw is None:
        return []
    if not isinstance(raw, list):
        return None
    out = []
    for meal in raw[:5]:
        if not isinstance(meal, dict):
            return None
        out.append({
            "time": str(meal.get("time", ""))[:20],
            "meal_description": str(meal.get("meal_description", "Meal"))[:300],
            "total_calories": safe_number(meal.get("total_calories"), 0),
            "food_items": [
                {
                    "name": str(item.get("name", "?"))[:200],
                    "estimated_calories": safe_number(
                        item.get("estimated_calories"), 0),
                }
                for item in safe_food_items(meal)[:30]
            ],
        })
    return out


def _dart_round(value) -> int:
    """Dart's num.round(): the nearest integer, a half away from zero
    ((152.5).round() == 153, (-2.5).round() == -3). Python's round() takes
    a half to the even neighbour (152, -2). [value] is finite
    (safe_number). value - trunc(value) is exact, so only a true half is
    moved; all else is round()'s nearest integer."""
    whole = math.trunc(value)
    if abs(value - whole) == 0.5:
        return whole + (1 if value > 0 else -1)
    return round(value)


def build_recent_meals_block(compacts) -> str:
    """The RECENT MEALS prompt block — BYTE-IDENTICAL to the Dart
    formatRecentMealsBlock (core/leftover_logic.dart), pinned by
    tests: same analysis text on both platforms or the model behaves
    differently per provider path. Its kcal round as Dart's .round()
    does (_dart_round).
    """
    if not compacts:
        return ""
    lines = ["", "RECENT MEALS (today, for the leftover check):"]
    for i, c in enumerate(compacts):
        items = c.get("food_items") or []
        bits = ", ".join(
            f"{it.get('name', '?')} (~{_dart_round(safe_number(it.get('estimated_calories'), 0))} kcal)"
            for it in items
        )
        line = (
            f"[{i}] {c.get('time', '')} — {c.get('meal_description', 'Meal')} "
            f"(~{_dart_round(safe_number(c.get('total_calories'), 0))} kcal)"
        )
        if bits:
            line += f": {bits}"
        lines.append(line)
    return "\n".join(lines)
