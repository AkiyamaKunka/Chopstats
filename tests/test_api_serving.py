"""The phone API's server holds no connection forever (r3ssec-1).

main() used to serve the API with Flask's app.run: werkzeug's threaded
server, one thread per connection, with no socket timeout and no cap. A
connection that never finished its request line or headers (a probe from
anywhere, a phone gone from the network mid-upload) held its thread and
its file descriptor forever, before the key gate could run, so no key was
needed. About a thousand of them used up the process's descriptors, and
sqlite, Telegram and the CLI then failed with EMFILE.

These tests drive the real server main() starts (_make_api_server) over
real sockets on 127.0.0.1, with the timeout and the cap made small.
"""
import contextlib
import json
import socket
import sqlite3
import threading
import time
from types import SimpleNamespace

import pytest

import claude_analyzer
import meal_relay
import telegram_bot

KEY = "secret-key"  # the client fixture's ANDROID_API_KEY
HALF_REQUEST = b"POST /api/analyze_photo HTTP/1.1\r\nHost: x\r\n"  # no key


@contextlib.contextmanager
def _api_server(client, monkeypatch, timeout_s=1, max_connections=None):
    monkeypatch.setattr(telegram_bot, "_API_SOCKET_TIMEOUT_S", timeout_s)
    if max_connections is not None:
        monkeypatch.setattr(telegram_bot, "_API_MAX_CONNECTIONS",
                            max_connections)
    server = telegram_bot._make_api_server(client.http.application,
                                           "127.0.0.1", 0)
    serving = threading.Thread(
        target=lambda: server.serve_forever(poll_interval=0.05), daemon=True)
    serving.start()
    try:
        yield server
    finally:
        server.shutdown()
        server.server_close()
        serving.join(5)


def _half_requests(port, n):
    socks = []
    for _ in range(n):
        s = socket.create_connection(("127.0.0.1", port), timeout=10)
        s.sendall(HALF_REQUEST)
        socks.append(s)
    return socks


def _dropped_by(sock, deadline):
    """True when the server closed [sock] (b'', or a 408 first) before the
    monotonic [deadline]."""
    try:
        sock.settimeout(max(0.05, deadline - time.monotonic()))
        data = sock.recv(1024)
        return data == b"" or data.startswith(b"HTTP/1.1 408")
    except socket.timeout:
        return False
    except ConnectionError:
        return True  # a reset is a drop as well


def _still_open(sock):
    """True while the server holds [sock] open and has sent nothing."""
    sock.setblocking(False)
    try:
        sock.recv(1, socket.MSG_PEEK)
        return False  # closed (b'') or answered
    except BlockingIOError:
        return True
    finally:
        sock.setblocking(True)


def _wait_for(condition, seconds):
    deadline = time.monotonic() + seconds
    while not condition():
        if time.monotonic() > deadline:
            return False
        time.sleep(0.05)
    return True


def _post(port, path, body, headers=(), pieces=1, pause_s=0.0,
          one_write=False):
    """A raw HTTP/1.1 POST; the body is sent in [pieces] parts with
    [pause_s] between them, or with the head in one write ([one_write]).
    Returns the whole answer as bytes.

    A body still unread when the answer is written is read out by
    werkzeug (run_wsgi: rfile.read(10_000_000) once the socket is
    readable), which waits for more until the client closes. This client
    closes only after the answer ends, so a body that came in after the
    head was read keeps the connection until the socket timeout or the
    deadline ends it. In one write the body reaches the handler's buffer
    with the head, and the handler ends at once."""
    payload = json.dumps(body).encode("utf-8")
    head = (f"POST {path} HTTP/1.1\r\nHost: 127.0.0.1\r\n"
            "Content-Type: application/json\r\n"
            + "".join(f"{k}: {v}\r\n" for k, v in headers)
            + f"Content-Length: {len(payload)}\r\nConnection: close\r\n\r\n"
            ).encode("ascii")
    s = socket.create_connection(("127.0.0.1", port), timeout=15)
    try:
        if one_write:
            head, payload = head + payload, b""
        s.sendall(head)
        step = max(1, -(-len(payload) // pieces))  # 1: no body left
        for i in range(0, len(payload), step):
            if i:
                time.sleep(pause_s)
            s.sendall(payload[i:i + step])
        answer = b""
        while chunk := s.recv(65536):
            answer += chunk
        return answer
    finally:
        s.close()


def test_idle_half_requests_without_a_key_are_dropped_after_the_timeout(
        client, monkeypatch):
    with _api_server(client, monkeypatch, timeout_s=1) as server:
        baseline = threading.active_count()
        socks = _half_requests(server.port, 25)
        try:
            deadline = time.monotonic() + 1 + 3  # the timeout, and slack
            held = [s for s in socks if not _dropped_by(s, deadline)]
        finally:
            for s in socks:
                s.close()
        assert held == [], (
            f"{len(held)}/25 keyless half-requests were still held after "
            "the socket timeout: each pins a thread and a descriptor")
        assert _wait_for(lambda: threading.active_count() <= baseline, 5), (
            "the handler threads of the dropped connections did not end")


def test_a_slow_analysis_and_a_body_sent_in_pieces_still_get_their_answer(
        client, monkeypatch):
    """The timeout is per socket read or write, never the whole request:
    an analysis that runs past it touches no socket while it runs, and a
    body whose pieces arrive within it is read whole."""
    ran = []

    def slow_analysis(prompt, **kwargs):
        ran.append(prompt)
        time.sleep(4)  # twice the socket timeout below
        return {"result": {"ok": 1}}

    monkeypatch.setattr(claude_analyzer, "backend_available",
                        lambda *a, **k: True)
    monkeypatch.setattr(claude_analyzer, "analyze_text_prompt", slow_analysis)
    with _api_server(client, monkeypatch, timeout_s=2) as server:
        answer = _post(server.port, "/api/text_intent",
                       {"prompt": "a bowl of rice " * 20},
                       headers=[("X-API-Key", KEY)], pieces=2, pause_s=0.5)
    assert answer.startswith(b"HTTP/1.1 200"), answer[:120]
    body = json.loads(answer.split(b"\r\n\r\n", 1)[1])
    assert body["ok"] is True and body["result"] == {"ok": 1}
    assert len(ran) == 1 and ran[0].startswith("a bowl of rice")


def test_past_the_cap_a_connection_is_closed_at_once_and_the_key_gets_in_later(
        client, monkeypatch):
    with _api_server(client, monkeypatch, timeout_s=3,
                     max_connections=3) as server:
        # The server accepts in order: the three idle connections take the
        # three slots before the fourth is looked at.
        idle = _half_requests(server.port, 3)
        try:
            fourth = socket.create_connection(("127.0.0.1", server.port),
                                              timeout=10)
            try:
                fourth.sendall(HALF_REQUEST)
                assert _dropped_by(fourth, time.monotonic() + 1.5), (
                    "a connection past the cap was held, not closed")
            finally:
                fourth.close()
            assert all(_still_open(s) for s in idle), (
                "the idle connections should still hold their slots")
            # The timeout frees their slots.
            deadline = time.monotonic() + 3 + 3
            assert all(_dropped_by(s, deadline) for s in idle)
        finally:
            for s in idle:
                s.close()
        answer = b""
        for _ in range(30):  # a slot comes back just after its socket closes
            try:
                answer = _post(server.port, "/api/auth_check", {},
                               headers=[("X-API-Key", KEY)])
            except ConnectionError:
                answer = b""
            if answer:
                break
            time.sleep(0.1)
    assert answer.startswith(b"HTTP/1.1 200"), answer[:120]


def _drip(sock, data, every_s, stop):
    """Sends [data] on [sock] one byte every [every_s] seconds (each well
    inside the socket timeout) until [stop] is set or the server hangs up."""
    def run():
        for i in range(len(data)):
            if stop.is_set():
                return
            try:
                sock.sendall(data[i:i + 1])
            except OSError:
                return
            stop.wait(every_s)
    threading.Thread(target=run, daemon=True).start()


def _read_until_closed(sock, deadline):
    """(what the server sent, whether it closed [sock] before the
    monotonic [deadline])."""
    answer = b""
    while True:
        try:
            sock.settimeout(max(0.05, deadline - time.monotonic()))
            chunk = sock.recv(65536)
        except socket.timeout:
            return answer, False
        except ConnectionError:
            return answer, True
        if not chunk:
            return answer, True
        answer += chunk


def _keyed_auth_check(port):
    """POST /api/auth_check with the key; a few tries, since a slot comes
    back just after its connection's thread ends."""
    answer = b""
    for _ in range(30):
        try:
            answer = _post(port, "/api/auth_check", {},
                           headers=[("X-API-Key", KEY)])
        except ConnectionError:
            answer = b""
        if answer:
            return answer
        time.sleep(0.1)
    return answer


def test_heads_sent_a_byte_at_a_time_lose_their_slots_within_the_timeout(
        client, monkeypatch):
    """The socket timeout bounds ONE read: a client that sent a header byte
    just inside it kept its connection, and its slot, for good, and as many
    such clients as the cap shut the phone out of its own server. The
    request line and headers now have the timeout in all."""
    stop = threading.Event()
    with _api_server(client, monkeypatch, timeout_s=1,
                     max_connections=3) as server:
        socks = []
        try:
            for _ in range(3):
                s = socket.create_connection(("127.0.0.1", server.port),
                                             timeout=10)
                s.sendall(b"POST /api/analyze_photo HTTP/1.1\r\n")
                _drip(s, b"X-Slow: " + b"x" * 400, 0.3, stop)
                socks.append(s)
            deadline = time.monotonic() + 1 + 1.5
            held = [s for s in socks if not _read_until_closed(s, deadline)[1]]
            assert held == [], (
                f"{len(held)}/3 heads sent a byte at a time still held "
                "their slots past the timeout")
            answer = _keyed_auth_check(server.port)
        finally:
            stop.set()
            for s in socks:
                s.close()
    assert answer.startswith(b"HTTP/1.1 200"), answer[:120]


def test_a_request_without_the_key_is_gone_within_the_timeout_however_it_sends(
        client, monkeypatch):
    """The key gate answers 401 at once, but werkzeug then reads out the
    unread body: one sent a byte at a time held the connection for good."""
    stop = threading.Event()
    with _api_server(client, monkeypatch, timeout_s=1) as server:
        s = socket.create_connection(("127.0.0.1", server.port), timeout=10)
        try:
            # More body than werkzeug's first buffered read takes with the
            # head, so its read-out finds some waiting, then a drip.
            s.sendall(b"POST /api/analyze_photo HTTP/1.1\r\nHost: x\r\n"
                      b"Content-Type: application/json\r\n"
                      b"Content-Length: 1000000\r\n\r\n" + b"x" * 30000)
            _drip(s, b"x" * 1000, 0.3, stop)
            answer, closed = _read_until_closed(s, time.monotonic() + 1 + 1.5)
        finally:
            stop.set()
            s.close()
    assert answer.startswith(b"HTTP/1.1 401"), answer[:120]
    assert closed, ("a keyless request sending its body a byte at a time "
                    "still held its connection past the timeout")


def test_a_keyed_body_sent_slowly_past_the_timeout_still_gets_its_answer(
        client, monkeypatch):
    """Only a request without the key has the timeout in all: the phone's
    upload on a slow network may take as long as it needs, as long as no
    single read waits the timeout out."""
    monkeypatch.setattr(claude_analyzer, "backend_available",
                        lambda *a, **k: True)
    monkeypatch.setattr(claude_analyzer, "analyze_text_prompt",
                        lambda prompt, **k: {"result": {"ok": 1}})
    with _api_server(client, monkeypatch, timeout_s=1) as server:
        started = time.monotonic()
        answer = _post(server.port, "/api/text_intent",
                       {"prompt": "a bowl of rice " * 40},
                       headers=[("X-API-Key", KEY)], pieces=6, pause_s=0.4)
        assert time.monotonic() - started > 1.5
    assert answer.startswith(b"HTTP/1.1 200"), answer[:120]


def test_closing_connections_at_the_cap_is_logged_once_a_minute(
        client, monkeypatch, caplog):
    with _api_server(client, monkeypatch, timeout_s=5,
                     max_connections=1) as server:
        idle = _half_requests(server.port, 1)
        try:
            with caplog.at_level("WARNING"):
                for _ in range(4):
                    extra = socket.create_connection(
                        ("127.0.0.1", server.port), timeout=10)
                    try:
                        assert _dropped_by(extra, time.monotonic() + 1.5)
                    finally:
                        extra.close()
        finally:
            for s in idle:
                s.close()
    lines = [r.getMessage() for r in caplog.records
             if r.levelname == "WARNING" and "limit" in r.getMessage()]
    assert len(lines) == 1, lines
    assert "1" in lines[0]


def _stalled_body(port, path, body, wait_s=10):
    """A keyed POST whose body stops half way and never goes on: the head
    and half the body, then silence. Returns the server's whole answer."""
    payload = json.dumps(body).encode("utf-8")
    head = (f"POST {path} HTTP/1.1\r\nHost: 127.0.0.1\r\n"
            "Content-Type: application/json\r\n"
            f"X-API-Key: {KEY}\r\n"
            f"Content-Length: {len(payload)}\r\nConnection: close\r\n\r\n"
            ).encode("ascii")
    s = socket.create_connection(("127.0.0.1", port), timeout=wait_s)
    try:
        s.sendall(head + payload[:len(payload) // 2])
        answer = b""
        while chunk := s.recv(65536):
            answer += chunk
        return answer
    finally:
        s.close()


@pytest.mark.parametrize("path, body", [
    ("/api/text_intent", {"prompt": "a bowl of rice " * 50}),
    ("/api/analyze_photo", {"image_b64": "A" * 4000, "dietary_profile": ""}),
])
def test_a_keyed_body_that_stops_part_way_gets_a_503_the_app_retries(
        client, monkeypatch, path, body):
    """A phone whose upload stalls past the socket timeout (a lift, a
    tunnel) used to get werkzeug's HTML '400 BAD REQUEST': the app reads
    a 400 as "this request is wrong, never retry" and gave the photo up
    for good. A 503 with no reason is what it keeps and tries again (its
    generic 'HTTP 503', transient); a reason would be shown verbatim, in
    English, in the Chinese UI."""
    monkeypatch.setattr(claude_analyzer, "backend_available",
                        lambda *a, **k: True)
    with _api_server(client, monkeypatch, timeout_s=1) as server:
        answer = _stalled_body(server.port, path, body)
    assert answer.startswith(b"HTTP/1.1 503"), answer[:200]
    head, _, payload = answer.partition(b"\r\n\r\n")
    assert b"application/json" in head.lower()
    assert json.loads(payload) == {"error": "upload_incomplete"}


def test_serve_api_serves_what_make_api_server_builds(monkeypatch):
    """_serve_api (what main() calls) serves the server _make_api_server
    builds: the limits above are the ones in production. The port is opened
    on the caller's thread, which alone can tell main() that it failed; the
    requests are served on another, since main() goes on."""
    built, served = [], []
    done = threading.Event()

    def serve_forever():
        served.append(threading.current_thread())
        done.set()

    server = SimpleNamespace(serve_forever=serve_forever)
    monkeypatch.setattr(
        telegram_bot, "_make_api_server",
        lambda app, host, port: built.append(
            (app, host, port, threading.current_thread())) or server)
    app = object()
    telegram_bot._serve_api(app, "0.0.0.0", 5000)
    assert built == [(app, "0.0.0.0", 5000, threading.current_thread())]
    assert done.wait(5), "nothing serves the API"
    assert served[0] is not threading.current_thread()
    assert served[0].daemon, "a thread that never ends would stop the exit"


# ── The legacy meal relay ────────────────────────────────────────────────
# meal_relay.main() served with the stdlib HTTPServer: ONE request at a
# time and no handler timeout, so a single keyless connection that sent
# nothing stopped every other client, the phone's meal posts and the
# health check included.

@contextlib.contextmanager
def _relay_server():
    server = meal_relay.make_server("127.0.0.1", 0)
    serving = threading.Thread(
        target=lambda: server.serve_forever(poll_interval=0.05), daemon=True)
    serving.start()
    try:
        yield server
    finally:
        server.shutdown()
        server.server_close()
        serving.join(5)


def _relay_health(port, wait_s):
    """The relay's health check, answered within [wait_s] seconds."""
    probe = socket.create_connection(("127.0.0.1", port), timeout=wait_s)
    try:
        probe.sendall(b"GET / HTTP/1.0\r\n\r\n")
        answer = b""
        while chunk := probe.recv(4096):
            answer += chunk
        return answer
    finally:
        probe.close()


def test_the_relay_answers_its_health_check_while_a_connection_idles(
        monkeypatch):
    """Answered at once, not after the idle connection's timeout: a
    single-threaded server would make the probe wait the 5 s out."""
    assert isinstance(meal_relay.MealHandler.timeout, (int, float))
    assert 0 < meal_relay.MealHandler.timeout <= 60
    monkeypatch.setattr(meal_relay.MealHandler, "timeout", 5)
    with _relay_server() as server:
        port = server.server_address[1]
        idle = socket.create_connection(("127.0.0.1", port), timeout=10)
        try:
            idle.sendall(b"GET / HTTP/1.1\r\n")  # never finished, no key
            time.sleep(0.2)
            started = time.monotonic()
            answer = _relay_health(port, wait_s=1)
            assert time.monotonic() - started < 1
            assert answer.startswith(b"HTTP/"), answer[:80]
            assert b'"status": "ok"' in answer
            assert _still_open(idle)
        finally:
            idle.close()


def test_the_relay_drops_an_idle_connection_after_its_timeout(monkeypatch):
    monkeypatch.setattr(meal_relay.MealHandler, "timeout", 1)
    with _relay_server() as server:
        idle = socket.create_connection(
            ("127.0.0.1", server.server_address[1]), timeout=10)
        try:
            idle.sendall(b"GET / HTTP/1.1\r\n")
            assert _dropped_by(idle, time.monotonic() + 1 + 3)
        finally:
            idle.close()


def test_a_relay_head_sent_a_byte_at_a_time_is_dropped_within_the_timeout(
        monkeypatch):
    monkeypatch.setattr(meal_relay.MealHandler, "timeout", 1)
    stop = threading.Event()
    with _relay_server() as server:
        s = socket.create_connection(
            ("127.0.0.1", server.server_address[1]), timeout=10)
        try:
            s.sendall(b"POST / HTTP/1.1\r\n")
            _drip(s, b"X-Slow: " + b"x" * 400, 0.3, stop)
            assert _read_until_closed(s, time.monotonic() + 1 + 1.5)[1]
        finally:
            stop.set()
            s.close()


def test_the_relay_gives_every_slot_back(monkeypatch):
    """More requests one after another than the cap: a slot that never
    came back would close every connection from the fourth on."""
    monkeypatch.setattr(meal_relay, "MAX_CONNECTIONS", 3)
    with _relay_server() as server:
        for _ in range(8):
            answer = _relay_health(server.server_address[1], wait_s=5)
            assert b'"status": "ok"' in answer, answer[:80]


def test_the_api_gives_every_slot_back(client, monkeypatch):
    with _api_server(client, monkeypatch, timeout_s=5,
                     max_connections=2) as server:
        for _ in range(6):
            answer = _post(server.port, "/api/auth_check", {},
                           headers=[("X-API-Key", KEY)])
            assert answer.startswith(b"HTTP/1.1 200"), answer[:120]


# A connection without the key (a scanner, a 401, a health check) never
# reaches stay_past_deadline, so only its thread's end forgets it: without
# that, server._deadlines keeps one socket per such connection for the life
# of the process, and service_actions walks them all at every poll.

def test_finished_keyless_api_connections_leave_no_deadline_entry(
        client, monkeypatch):
    with _api_server(client, monkeypatch, timeout_s=5,
                     max_connections=4) as server:
        for _ in range(6):
            answer = _post(server.port, "/api/auth_check", {},  # no key
                           one_write=True)
            assert answer.startswith(b"HTTP/1.1 4"), answer[:120]
        # Each thread forgets its connection as it ends. In one write the
        # body is read with the head, so each ends as soon as it answers,
        # well inside the 5 s deadline (with the body sent apart, the
        # post-answer read-out in _post's docstring could hold one until
        # the deadline shut it).
        assert _wait_for(lambda: not server._deadlines, 3), (
            f"{len(server._deadlines)} finished connection(s) still held")


def test_finished_relay_health_checks_leave_no_deadline_entry(monkeypatch):
    monkeypatch.setattr(meal_relay, "MAX_CONNECTIONS", 3)
    with _relay_server() as server:
        for _ in range(5):
            answer = _relay_health(server.server_address[1], wait_s=5)
            assert b'"status": "ok"' in answer, answer[:80]
        assert _wait_for(lambda: not server._deadlines, 3), (
            f"{len(server._deadlines)} finished connection(s) still held")


def test_a_connection_whose_thread_cannot_start_gives_its_slot_back(
        client, monkeypatch):
    """Thread.start can raise "can't start new thread" (memory pressure):
    the connection is closed unanswered, its slot comes back and its
    deadline entry is forgotten. A slot kept for each such failure would,
    after the cap's worth of them, close every connection until the
    process restarts; an entry kept would hold the closed socket in
    server._deadlines for the life of the process."""
    real_start = threading.Thread.start
    failures_left = {"n": 2}

    def flaky_start(self):
        target = getattr(self, "_target", None)
        if (failures_left["n"] > 0
                and getattr(target, "__name__", "") == "process_request_thread"):
            failures_left["n"] -= 1
            raise RuntimeError("can't start new thread")
        return real_start(self)

    with _api_server(client, monkeypatch, timeout_s=5,
                     max_connections=2) as server:
        # serve_forever's own thread is already running.
        monkeypatch.setattr(threading.Thread, "start", flaky_start)
        for _ in range(2):  # no thread: closed unanswered (or reset)
            try:
                answer = _post(server.port, "/api/auth_check", {},
                               headers=[("X-API-Key", KEY)], one_write=True)
            except ConnectionError:
                answer = b""
            assert answer == b"", answer[:120]
        assert failures_left["n"] == 0
        assert _wait_for(lambda: not server._deadlines, 3), (
            f"{len(server._deadlines)} unserved connection(s) still held")
        # One write: no post-answer read-out until the 5 s socket timeout.
        answer = _post(server.port, "/api/auth_check", {},
                       headers=[("X-API-Key", KEY)], one_write=True)
        assert answer.startswith(b"HTTP/1.1 200"), answer[:120]


def test_the_cap_refuses_a_server_without_a_thread_per_connection():
    """Without ThreadingMixIn no handler thread ends, so no slot would
    ever come back: refused when the server is built."""
    from http.server import BaseHTTPRequestHandler, HTTPServer

    from utils import ConnectionCapMixIn

    class _OneAtATime(ConnectionCapMixIn, HTTPServer):
        pass

    with pytest.raises(TypeError, match="ThreadingMixIn"):
        _OneAtATime(("127.0.0.1", 0), BaseHTTPRequestHandler,
                    max_connections=4, deadline_s=1)


def test_the_relay_main_serves_through_its_factory(monkeypatch):
    made = []

    def make(host, port):
        made.append((host, port))

        def serve_forever():
            raise KeyboardInterrupt
        return SimpleNamespace(serve_forever=serve_forever,
                               server_close=lambda: made.append("closed"))
    monkeypatch.setattr(meal_relay, "make_server", make)
    monkeypatch.setattr(meal_relay.sys, "argv", ["meal_relay.py"])
    meal_relay.main()
    assert made == [(meal_relay.HOST, meal_relay.PORT), "closed"]


def test_the_relay_does_not_start_without_its_database(monkeypatch):
    """All it does is store meals: it must not take one that it cannot."""
    broken = sqlite3.DatabaseError("file is not a database")
    monkeypatch.setattr(meal_relay.database, "init_error", broken)
    monkeypatch.setattr(meal_relay, "make_server", None)
    monkeypatch.setattr(meal_relay.sys, "argv", ["meal_relay.py"])
    with pytest.raises(sqlite3.DatabaseError, match="not a database"):
        meal_relay.main()
