#!/usr/bin/env python3
"""tests/compat/http_serve_golden_test.zig yerine (Aşama 7.4c): nox.http.serve uçtan uca; Nox programı sunucu, bu betik istemci."""
import os
import signal
import socket
import struct
import sys
import threading
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import *  # noqa: E402,F401,F403
import h2  # noqa: E402


def src(text, **kw):
    for k, v in kw.items():
        text = text.replace("@" + k + "@", str(v))
    return text


@test("concurrent_two")
def _():
    port = free_port()
    b = compile_nox(src('''import nox.http

def handle(req: nox_http_HttpRequest) -> nox_http_HttpResponse:
    print(req.target)
    return nox_http_HttpResponse(200, "ok", {"x": "x"})

nox.http.serve(@P@, handle, 2)
''', P=port))
    s = Server(b)
    join(threads((connect_send_drain, port, "/slow", 150), (connect_send_drain, port, "/fast", 0)))
    out, err = s.expect_clean()
    eq(err, "", "stderr (olası sızıntı)")
    eq(out, "/fast\n/slow\n", "sıra kanıtı")


def upstream_serve_many(lsock, count):
    hs = []
    lsock.settimeout(30)
    for _ in range(count):
        try:
            c, _a = lsock.accept()
        except OSError:
            break

        def run(c=c):
            with c:
                buf = b""
                while b"\r\n\r\n" not in buf:
                    d = c.recv(4096)
                    if not d:
                        break
                    buf += d
                time.sleep(0.1)
                c.sendall(b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok")
        t = threading.Thread(target=run)
        t.start()
        hs.append(t)
    join(hs)


def upstream_listener():
    ls = socket.socket()
    ls.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    ls.bind(("127.0.0.1", 0))
    ls.listen(64)
    return ls, ls.getsockname()[1]


@test("handler_outbound_request")
def _():
    n = 8
    ls, up_port = upstream_listener()
    up = threads((upstream_serve_many, ls, n))
    port = free_port()
    b = compile_nox(src('''import nox.http

def handle(req: nox_http_HttpRequest) -> nox_http_HttpResponse:
    try:
        up: nox_http_HttpResponse = nox.http.request("GET", "http://127.0.0.1:@U@/", "", {}, 5000)
        print("up:" + up.body)
        return nox_http_HttpResponse(200, "via:" + up.body, {"x": "x"})
    except nox_http_HttpError:
        print("up:error")
        return nox_http_HttpResponse(502, "bad gateway", {"x": "x"})

nox.http.serve(@P@, handle, @N@)
''', U=up_port, P=port, N=n))
    s = Server(b, timeout=60)
    join(threads(*[(connect_send_drain, port, "/x", 0)] * n))
    out, err = s.expect_clean()
    join(up)
    ls.close()
    eq(err, "", "stderr")
    lines = [l for l in out.split("\n") if l]
    eq(lines, ["up:ok"] * n, "üst akım yanıtları")


@test("uncaught_exception_500")
def _():
    port = free_port()
    b = compile_nox(src('''import nox.http

class AppError(Exception):
    pass

def handle(req: nox_http_HttpRequest) -> nox_http_HttpResponse:
    if req.target == "/boom":
        raise AppError("kaboom")
    if req.target == "/idx":
        xs: list[int] = [1, 2]
        return nox_http_HttpResponse(200, str(xs[5]), {})
    if req.target == "/div":
        z: int = len(req.body)
        return nox_http_HttpResponse(200, str(10 // z), {})
    return nox_http_HttpResponse(200, "ok", {})

nox.http.serve(@P@, handle, 7)
''', P=port))
    s = Server(b, timeout=60)
    paths = ["/ok", "/boom", "/ok", "/idx", "/ok", "/div", "/ok"]
    got = [fetch_status(port, p) for p in paths]
    out, err = s.expect_clean()
    eq(got, [200, 500, 200, 500, 200, 500, 200], "durumlar")
    lines = [l for l in err.split("\n") if l]
    for l in lines:
        assert l.startswith("nox: uncaught exception in a server handler: "), l
    eq(len(lines), 3, "istisna raporu sayısı")
    has(err, "AppError (line 8)")
    has(err, "IndexError")
    has(err, "ZeroDivisionError")


@test("malformed_requests")
def _():
    port = free_port()
    b = compile_nox(src('''import nox.http

def handle(req: nox_http_HttpRequest) -> nox_http_HttpResponse:
    return nox_http_HttpResponse(200, str(len(req.body)), {})

nox.http.serve(@P@, handle, 10)
''', P=port))
    s = Server(b, timeout=60)
    cases = [
        (b"POST /x HTTP/1.1\r\nHost: x\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\nFFFFFFFFFFFFFFFF\r\nabc\r\n", 413),
        (b"POST /x HTTP/1.1\r\nHost: x\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\nZZ\r\nabc\r\n0\r\n\r\n", 400),
        (b"POST /x HTTP/1.1\r\nHost: x\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n5;ext=1\r\nhello\r\n0\r\nX-T: v\r\n\r\n", 200),
        (b"POST /x HTTP/1.1\r\nHost: x\r\nContent-Length: 4\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n0\r\n\r\n", 400),
        (b"GET /x HTTP/1.1\r\nHost: x\r\nX A: v\r\nConnection: close\r\n\r\n", 400),
        (b"GET /x HTTP/1.1\r\nHost: x\r\nX-A: a\x00b\r\nConnection: close\r\n\r\n", 400),
        (b"GET /x HTTP/1.1\r\nConnection: close\r\n\r\n", 400),
        (b"POST /x HTTP/1.1\r\nHost: x\r\nContent-Length: 100\r\nConnection: close\r\n\r\nshort", 400),
        (b"POST /x HTTP/1.1\r\nHost: x\r\nContent-Length: 5\r\nConnection: close\r\n\r\nhello", 200),
        (b"GET /x HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n", 200),
    ]
    got = [raw_status(port, p) for p, _w in cases]
    out, err = s.expect_clean()
    eq(got, [w for _p, w in cases], "durumlar")
    eq(err, "", "stderr")


@test("sigterm_graceful")
def _():
    port = free_port()
    b = compile_nox(src('''import nox.http
import nox.time

def handle(req: nox_http_HttpRequest) -> nox_http_HttpResponse:
    if req.target == "/slow":
        nox.time.sleep_ms(700)
        print("slow finished")
        return nox_http_HttpResponse(200, "slow-done", {})
    return nox_http_HttpResponse(200, "ok", {})

nox.http.serve(@P@, handle)
print("drained")
''', P=port))
    s = Server(b, timeout=60)
    idle = connect(port)
    idle.sendall(b"GET /x HTTP/1.1\r\nHost: x\r\n\r\n")
    idle.recv(256)
    res = {}
    t = threads((lambda: res.__setitem__("slow", fetch_status(port, "/slow")),))
    time.sleep(0.25)
    s.signal(signal.SIGTERM)
    join(t)
    idle.settimeout(3)
    try:
        idle_closed = idle.recv(16) == b""
    except socket.timeout:
        idle_closed = False
    except OSError:
        idle_closed = True
    idle.close()
    out, err = s.expect_clean()
    eq(res["slow"], 200, "uçuştaki istek")
    assert idle_closed, "boşta keep-alive kapanmadı"
    eq(out, "slow finished\ndrained\n", "stdout")
    eq(err, "", "stderr")


@test("configure_limits_shutdown")
def _():
    port = free_port()
    b = compile_nox(src('''import nox.http

def handle(req: nox_http_HttpRequest) -> nox_http_HttpResponse:
    if req.target == "/stop":
        nox.http.shutdown()
    return nox_http_HttpResponse(200, str(len(req.body)), {})

nox.http.configure(max_body_bytes=10, max_header_bytes=4096, drain_timeout_ms=2000)
nox.http.serve(@P@, handle)
print("bye")
''', P=port))
    s = Server(b, timeout=60)
    big = ("GET /x HTTP/1.1\r\nHost: x\r\nCookie: %s\r\nConnection: close\r\n\r\n" % ("c" * 5000)).encode()
    cases = [
        (b"POST /x HTTP/1.1\r\nHost: x\r\nContent-Length: 10\r\nConnection: close\r\n\r\n0123456789", 200),
        (b"POST /x HTTP/1.1\r\nHost: x\r\nContent-Length: 11\r\nConnection: close\r\n\r\n01234567890", 413),
        (big, 431),
        (b"GET /stop HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n", 200),
    ]
    got = [raw_status(port, p) for p, _w in cases]
    out, err = s.expect_clean()
    eq(got, [w for _p, w in cases], "durumlar")
    eq(out, "bye\n", "stdout")
    eq(err, "", "stderr")


@test("multi_headers")
def _():
    port = free_port()
    b = compile_nox(src('''import nox.http

def handle(req: nox_http_HttpRequest) -> nox_http_HttpResponse:
    h: dict[str, str] = {}
    h["Set-Cookie"] = nox.http.multi(["a=1; Path=/", "b=2; Path=/; HttpOnly"])
    h["X-Accept"] = req.headers["Accept"]
    h["X-Cookie"] = req.headers["Cookie"]
    return nox_http_HttpResponse(200, "ok", h)

nox.http.serve(@P@, handle, 1)
''', P=port))
    s = Server(b)
    resp = raw_response(port, b"GET / HTTP/1.1\r\nHost: x\r\nAccept: text/html\r\nAccept: application/json\r\nCookie: x=1\r\nCookie: y=2\r\nConnection: close\r\n\r\n")
    out, err = s.expect_clean()
    for want in (b"Set-Cookie: a=1; Path=/\r\n", b"Set-Cookie: b=2; Path=/; HttpOnly\r\n", b"X-Accept: text/html, application/json\r\n", b"X-Cookie: x=1; y=2\r\n"):
        has(resp, want, "yanıt")
    eq(err, "", "stderr")


@test("sse_stream")
def _():
    port = free_port()
    b = compile_nox(src('''import nox.http

def handle(req: nox_http_HttpRequest) -> nox_http_HttpResponse:
    if req.target == "/events":
        s: nox_http_ResponseStream = req.sse()
        i: int = 0
        while i < 3:
            s.event("n" + str(i), "tick")
            s.sleep_ms(300)
            i = i + 1
        print("stream done")
        return s.end()
    print("fast served")
    return nox_http_HttpResponse(200, "fast", {})

nox.http.serve(@P@, handle, 2)
''', P=port))
    s = Server(b, timeout=60)
    res = {}
    t = threads((lambda: res.__setitem__("r", raw_response(port, b"GET /events HTTP/1.1\r\nHost: x\r\n\r\n")),))
    time.sleep(0.2)
    fast = fetch_status(port, "/fast")
    join(t)
    out, err = s.expect_clean()
    resp = res["r"]
    low = resp.lower()
    eq(fast, 200, "hızlı istek")
    assert resp.startswith(b"HTTP/1.1 200 OK\r\n"), resp
    for w in (b"transfer-encoding: chunked\r\n", b"content-type: text/event-stream", b"connection: close\r\n"):
        has(low, w, "başlık")
    for i in range(3):
        has(resp, b"event: tick\ndata: n%d\n\n" % i, "olay")
    assert resp.endswith(b"0\r\n\r\n"), resp[-20:]
    eq(out, "fast served\nstream done\n", "stdout")
    eq(err, "", "stderr")


@test("stream_client_disconnect")
def _():
    port = free_port()
    b = compile_nox(src('''import nox.http

def handle(req: nox_http_HttpRequest) -> nox_http_HttpResponse:
    s: nox_http_ResponseStream = req.sse()
    while s.is_open():
        if not s.comment("hb"):
            print("peer gone")
            return s.end()
        s.sleep_ms(30)
    print("shutdown")
    return s.end()

nox.http.serve(@P@, handle)
print("drained")
''', P=port))
    s = Server(b, timeout=60)
    c = connect(port)
    c.sendall(b"GET /events HTTP/1.1\r\nHost: x\r\n\r\n")
    assert c.recv(512).startswith(b"HTTP/1.1 200 OK\r\n")
    c.close()
    time.sleep(0.7)
    c2 = connect(port)
    c2.sendall(b"GET /events HTTP/1.1\r\nHost: x\r\n\r\n")
    assert c2.recv(512).startswith(b"HTTP/1.1 200 OK\r\n")
    s.signal()
    out, err = s.expect_clean()
    c2.close()
    eq(out, "peer gone\nshutdown\ndrained\n", "stdout")
    eq(err, "", "stderr")


@test("keepalive_1000th_close")
def _():
    port = free_port()
    b = compile_nox(src('''import nox.http

def handle(req: nox_http_HttpRequest) -> nox_http_HttpResponse:
    return nox_http_HttpResponse(200, "ok", {})

nox.http.serve(@P@, handle, 1)
''', P=port))
    s = Server(b, timeout=60)
    c = connect(port)
    closes_before, last_close = 0, False
    for i in range(1000):
        c.sendall(b"GET / HTTP/1.1\r\nHost: x\r\n\r\n")
        got = b""
        while not got.endswith(b"ok"):
            d = c.recv(512)
            if not d:
                break
            got += d
        hc = b"connection: close" in got.lower()
        if i + 1 < 1000:
            closes_before += hc
        else:
            last_close = hc
    c.settimeout(5)
    eof = c.recv(8) == b""
    c.close()
    s.expect_clean()
    eq(closes_before, 0, "erken Connection: close")
    assert last_close, "1000. yanıtta Connection: close yok"
    assert eof, "bağlantı kapanmadı"


@test("max_connections_503")
def _():
    port = free_port()
    b = compile_nox(src('''import nox.http

def handle(req: nox_http_HttpRequest) -> nox_http_HttpResponse:
    s: nox_http_ResponseStream = req.sse()
    while s.is_open():
        if not s.comment("hb"):
            break
        s.sleep_ms(30)
    return s.end()

nox.http.configure(max_connections=1)
nox.http.serve(@P@, handle)
''', P=port))
    s = Server(b, timeout=60)
    hold = connect(port)
    hold.sendall(b"GET /a HTTP/1.1\r\nHost: x\r\n\r\n")
    assert hold.recv(256).startswith(b"HTTP/1.1 200 OK\r\n")
    rej = raw_response(port, b"GET /b HTTP/1.1\r\nHost: x\r\n\r\n", limit=512)
    assert rej.startswith(b"HTTP/1.1 503 Service Unavailable\r\n"), rej
    has(rej, b"Retry-After: 1\r\n")
    s.signal()
    out, err = s.expect_clean()
    hold.close()
    eq(err, "", "stderr")


def post_req(target, body, extra=""):
    return ("POST %s HTTP/1.1\r\nHost: 127.0.0.1\r\n%sContent-Length: %d\r\nConnection: close\r\n\r\n" % (target, extra, len(body.encode()))).encode() + body.encode()


@test("request_fields")
def _():
    port = free_port()
    b = compile_nox(src('''import nox.http

def handle(req: nox_http_HttpRequest) -> nox_http_HttpResponse:
    h: dict[str, str] = req.headers
    line: str = req.method + " " + req.target + " " + req.body + " " + h["x-test"]
    print(line)
    return nox_http_HttpResponse(200, "echo:" + req.body, {"y": "y"})

nox.http.serve(@P@, handle, 1)
''', P=port))
    s = Server(b)
    resp = raw_response(port, post_req("/yol", "gövde-verisi", "x-test: baslik-degeri\r\n"))
    out, err = s.expect_clean()
    eq(err, "", "stderr")
    eq(out, "POST /yol gövde-verisi baslik-degeri\n", "stdout")
    has(resp, "echo:gövde-verisi".encode())


@test("dynamic_response")
def _():
    port = free_port()
    b = compile_nox(src('''import nox.http

def handle(req: nox_http_HttpRequest) -> nox_http_HttpResponse:
    govde: str = "yanki:" + req.body
    return nox_http_HttpResponse(200, govde, {"birinci": "1-degeri", "ikinci": "2-degeri"})

nox.http.serve(@P@, handle, 1)
''', P=port))
    s = Server(b)
    resp = raw_response(port, post_req("/", "canli-veri"))
    out, err = s.expect_clean()
    eq(err, "", "stderr")
    for w in (b"yanki:canli-veri", b"birinci: 1-degeri", b"ikinci: 2-degeri"):
        has(resp, w)


@test("lazy_unused_req")
def _():
    port = free_port()
    b = compile_nox(src('''import nox.http

def handle(req: nox_http_HttpRequest) -> nox_http_HttpResponse:
    return nox_http_HttpResponse(200, "ok", {"x": "x"})

nox.http.serve(@P@, handle, 1)
''', P=port))
    s = Server(b)
    resp = raw_response(port, post_req("/onemsiz-yol", "onemsiz-govde", "X-Onemsiz: deger\r\n"))
    out, err = s.expect_clean()
    eq(err, "", "stderr")
    for w in (b"200", b"x: x", b"ok"):
        has(resp, w)


@test("module_alias")
def _():
    port = free_port()
    b = compile_nox(src('''import nox.http as h

def handle(req: nox_http_HttpRequest) -> nox_http_HttpResponse:
    return nox_http_HttpResponse(200, "ok-alias", {})

h.serve(@P@, handle, 1)
''', P=port))
    s = Server(b)
    resp = raw_response(port, get_req("/"))
    out, err = s.expect_clean()
    eq(err, "", "stderr")
    has(resp, b"200")
    has(resp, b"ok-alias")


@test("keepalive_two_requests")
def _():
    port = free_port()
    b = compile_nox(src('''import nox.http

def handle(req: nox_http_HttpRequest) -> nox_http_HttpResponse:
    print(req.target)
    return nox_http_HttpResponse(200, "ok:" + req.target, {"x": "x"})

nox.http.serve(@P@, handle, 1)
''', P=port))
    s = Server(b)
    c = connect(port)
    c.sendall(b"GET /birinci HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n")
    r1 = b""
    while b"ok:/birinci" not in r1:
        d = c.recv(256)
        if not d:
            break
        r1 += d
    c.sendall(b"GET /ikinci HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n")
    r2 = read_all(c)
    c.close()
    out, err = s.expect_clean()
    eq(err, "", "stderr")
    has(r1, b"ok:/birinci")
    has(r2, b"ok:/ikinci")
    lacks(r1, b"connection: close")
    has(r2, b"connection: close")


@test("peer_addr")
def _():
    port = free_port()
    b = compile_nox(src('''import nox.http

def handle(req: nox_http_HttpRequest) -> nox_http_HttpResponse:
    print(req.peer_addr)
    return nox_http_HttpResponse(200, "ok", {})

nox.http.serve(@P@, handle, 1)
''', P=port))
    s = Server(b)
    c = connect(port)
    lp = c.getsockname()[1]
    c.sendall(get_req("/").encode())
    read_all(c)
    c.close()
    out, err = s.expect_clean()
    eq(err, "", "stderr")
    eq(out, "127.0.0.1:%d\n" % lp, "peer_addr")


@test("closure_handler")
def _():
    port = free_port()
    b = compile_nox(src('''import nox.http
class App:
    def __init__(self: App, greeting: str) -> None:
        self.greeting = greeting
        self.hits = 0

def make_handler(app: App) -> (nox_http_HttpRequest) -> nox_http_HttpResponse:
    def handle(req: nox_http_HttpRequest) -> nox_http_HttpResponse:
        app.hits = app.hits + 1
        print(app.greeting + req.target + " " + str(app.hits))
        return nox_http_HttpResponse(200, "ok", {"x": "y"})
    return handle

app: App = App("merhaba ")
nox.http.serve(@P@, make_handler(app), 2)
''', P=port))
    s = Server(b)
    join(threads((connect_send_drain, port, "/slow", 150), (connect_send_drain, port, "/fast", 0)))
    out, err = s.expect_clean()
    eq(err, "", "stderr")
    eq(out, "merhaba /fast 1\nmerhaba /slow 2\n", "stdout")


@test("serve_fd_closure")
def _():
    port = free_port()
    b = compile_nox(src('''import nox.http

class App:
    def __init__(self: App, greeting: str) -> None:
        self.greeting = greeting

def make_handler(app: App) -> (nox_http_HttpRequest) -> nox_http_HttpResponse:
    def handle(req: nox_http_HttpRequest) -> nox_http_HttpResponse:
        print(app.greeting + req.target)
        return nox_http_HttpResponse(200, "ok", {"x": "y"})
    return handle

app: App = App("selam ")
h: (nox_http_HttpRequest) -> nox_http_HttpResponse = make_handler(app)
fd: int = nox.http.listen(@P@)
nox.http.serve_fd(fd, h, 1)
''', P=port))
    s = Server(b)
    connect_send_drain(port, "/fd")
    out, err = s.expect_clean()
    eq(err, "", "stderr")
    eq(out, "selam /fd\n", "stdout")


# ---- HTTP/2 (h2c) + serve_ws ----

H2_PROGRAM = '''import nox.http
import nox.websocket
from nox.websocket import WebSocketServerConn

def handle(req: nox_http_HttpRequest) -> nox_http_HttpResponse:
    if req.target == "/echo":
        return nox_http_HttpResponse(200, req.method + ":" + str(len(req.body)), {})
    if req.target == "/big":
        return nox_http_HttpResponse(200, "x" * 300000, {"Content-Type": "application/octet-stream"})
    if req.target == "/slow":
        s: nox_http_ResponseStream = req.stream(200, {})
        s.sleep_ms(300)
        s.send("slow")
        return s.end()
    if req.target == "/events":
        e: nox_http_ResponseStream = req.sse()
        i: int = 0
        while i < 3 and e.is_open():
            e.event("tick " + str(i), "tick")
            i = i + 1
            e.sleep_ms(250)
        if e.is_open():
            print("events done")
        else:
            print("events aborted")
        return e.end()
    if req.target == "/forever":
        f: nox_http_ResponseStream = req.stream(200, {})
        while f.is_open():
            if not f.comment("hb"):
                break
            f.sleep_ms(30)
        print("forever closed")
        return f.end()
    if req.target == "/trailers":
        t: nox_http_ResponseStream = req.stream(200, {})
        t.send("body")
        t.trailers({"X-Checksum": "abc", "Grpc-Status": "0"})
        return t.end()
    if req.target == "/reqtrailer":
        return nox_http_HttpResponse(200, req.body + ":" + req.trailer("X-Sum"), {})
    if req.target == "/boom":
        raise ValueError("boom")
    cookie: str = ""
    if "Cookie" in req.headers:
        cookie = req.headers["Cookie"]
    return nox_http_HttpResponse(200, "hello " + req.method + " " + req.target, {"X-Host": req.headers["Host"], "X-Cookie": cookie})

def ws_handle(conn: WebSocketServerConn) -> None:
    msg: str = conn.recv()
    conn.send_text("echo:" + msg)
    msg2: str = conn.recv()
    conn.send_text("echo:" + msg2)

nox.http.serve_ws(@P@, handle, ws_handle)
print("drained")
'''


def h2_server():
    port = free_port()
    b = compile_nox(src(H2_PROGRAM, P=port), name="h2srv")
    return Server(b, timeout=90), port


def h2_stop(s, stderr_prefix=""):
    s.signal()
    out, err = s.expect_clean()
    if stderr_prefix:
        assert err.startswith(stderr_prefix), err[:2000]
        lacks(err, "leak", "stderr")
    else:
        eq(err[:3000], "", "h2 sunucu stderr")
    return out


def hdr(r, name):
    return [v for n, v in r.headers if n == name]


@test("h2_basic")
def _():
    s, port = h2_server()
    c = h2.Conn(port)
    c.handshake()
    eq(c.server_max_streams, 100, "MAX_CONCURRENT_STREAMS")
    r1 = c.get(1, "/hello")
    eq(r1.status, 200)
    eq(r1.body, b"hello GET /hello")
    eq(hdr(r1, "x-host"), ["localhost"], "x-host")
    for n, _v in r1.headers:
        assert n not in ("connection", "keep-alive", "proxy-connection", "transfer-encoding", "upgrade"), n
    c.send_frame(h2.PING, 0, 0, b"12345678")
    c.send_frame(0xFA, 0, 0, b"ignored")
    r3 = c.get(3, "/hello")
    eq(r3.body, b"hello GET /hello")
    eq(c.ping_acks, 1, "PING ACK")
    c.request(5, "POST", "/echo", body=b"p" * (100 * 1024))
    assert c.await_streams([5])
    eq(c.resps[5].body, b"POST:102400")
    c.request(7, "GET", "/hello", extra=[("cookie", "a=1"), ("cookie", "b=2")])
    assert c.await_streams([7])
    ck = hdr(c.resps[7], "x-cookie")
    assert ck and "a=1" in ck[0] and "b=2" in ck[0], ck
    eq(c.get(9, "/boom").status, 500)
    eq(c.get(11, "/hello").status, 200)
    c.close()
    out = h2_stop(s, "nox: uncaught exception in a server handler")
    eq(out, "drained\n", "stdout")


@test("h2_multiplex_flow")
def _():
    s, port = h2_server()
    c = h2.Conn(port)
    c.handshake()
    for sid, p in ((1, "/slow"), (3, "/slow"), (5, "/hello")):
        c.request(sid, "GET", p)
    order = []
    assert c.await_streams([1, 3, 5], order)
    eq(order[0], 5, "hızlı akış önce")
    eq(c.resps[1].body, b"slow")
    eq(c.resps[3].body, b"slow")
    c.auto_window = False
    c.request(7, "GET", "/big")
    total, ended = 0, False
    for kind, flags, sid, p in c.frames(600):
        if sid == 7 and kind == h2.DATA:
            total += len(p)
            ended = ended or bool(flags & h2.END_STREAM)
    eq(total, 65535, "pencere dolunca durmalı")
    assert not ended
    inc = struct.pack(">I", 1 << 20)
    c.send_frame(h2.WINDOW_UPDATE, 0, 0, inc)
    c.send_frame(h2.WINDOW_UPDATE, 0, 7, inc)
    while not ended:
        f = c.read_frame(5000)
        if f is None:
            break
        kind, flags, sid, p = f
        if sid == 7 and kind == h2.DATA:
            total += len(p)
            ended = bool(flags & h2.END_STREAM)
    assert ended
    eq(total, 300000)
    c.auto_window = True
    sid = 101
    for _i in range(101):
        c.request(sid, "GET", "/slow")
        sid += 2
    refused = completed = seen = 0
    while seen < 101:
        f = c.read_frame(5000)
        if f is None:
            break
        done = c.absorb(f)
        if done:
            seen += 1
            r = c.resps[done]
            if r.rst is not None:
                refused += r.rst == 7
            else:
                completed += 1
    eq(refused, 1, "REFUSED_STREAM")
    eq(completed, 100)
    c.close()
    h2_stop(s)


def expect_goaway(c, codes=None, timeout=3000):
    got = None
    for kind, _f, _sid, p in c.frames(timeout):
        if kind == h2.GOAWAY:
            got = int.from_bytes(p[4:8], "big")
    assert got is not None, "GOAWAY gelmedi"
    if codes is not None:
        assert got in codes, got
    return got


@test("h2_errors")
def _():
    s, port = h2_server()
    c = h2.Conn(port)
    c.handshake()
    c.request(1, "GET", "/hello", extra=[("X-Upper", "1")])
    c.request(3, "GET", "/hello", extra=[("connection", "close")])
    c.send_frame(h2.HEADERS, h2.END_HEADERS | h2.END_STREAM, 5, h2.encode_block([(":method", "GET"), (":scheme", "http")]))
    assert c.await_streams([1, 3, 5])
    for sid in (1, 3, 5):
        eq(c.resps[sid].rst, 1, "akış %d RST" % sid)
    eq(c.get(7, "/hello").status, 200)
    c.close()
    for kind, flags, sid, p in ((h2.DATA, 0, 0, b"x"), (h2.WINDOW_UPDATE, 0, 0, b"\0\0\0\0"), (h2.SETTINGS, 0, 1, b""),
                                (h2.PUSH_PROMISE, 4, 1, b"\0\0\0\2"), (h2.PING, 0, 0, b"short")):
        c = h2.Conn(port)
        c.handshake()
        c.send_frame(kind, flags, sid, p)
        expect_goaway(c, (1, 6))
        c.close()
    blk = h2.encode_block([(":method", "GET"), (":scheme", "http"), (":path", "/hello"), (":authority", "localhost")])
    mid = len(blk) // 2
    c = h2.Conn(port)
    c.handshake()
    c.send_frame(h2.HEADERS, h2.END_STREAM, 1, blk[:mid])
    c.send_frame(h2.CONTINUATION, h2.END_HEADERS, 1, blk[mid:])
    assert c.await_streams([1])
    eq(c.resps[1].body, b"hello GET /hello")
    c.send_frame(h2.HEADERS, h2.END_STREAM, 3, blk[:mid])
    c.send_frame(h2.PING, 0, 0, b"12345678")
    expect_goaway(c)
    c.close()
    c = h2.Conn(port)
    c.handshake()
    c.send_raw(h2.frame(h2.SETTINGS, 0, 0) * 5000)
    eq(expect_goaway(c), 11, "SETTINGS seli")
    c.close()
    c = h2.Conn(port)
    c.handshake()
    slow = h2.encode_block([(":method", "GET"), (":scheme", "http"), (":path", "/slow"), (":authority", "localhost")])
    batch = b"".join(h2.frame(h2.HEADERS, h2.END_HEADERS | h2.END_STREAM, sid, slow) + h2.frame(h2.RST_STREAM, 0, sid, struct.pack(">I", h2.CANCEL))
                     for sid in range(1, 2001, 2))
    c.send_raw(batch)
    eq(expect_goaway(c), 11, "rapid reset")
    c.close()
    c = h2.Conn(port)
    c.handshake()
    eq(c.get(1, "/hello").status, 200)
    c.close()
    bad = connect(port)
    bad.sendall(b"PRI * HTTP/2.0\r\n\r\nXX\r\n\r\n")
    bad.settimeout(3)
    try:
        assert bad.recv(16) == b"", "bozuk önsöz kabul edildi"
    except socket.timeout:
        pass
    except OSError:
        pass
    bad.close()
    h2_stop(s)


def masked_text_frame(text):
    key = b"\x11\x22\x33\x44"
    t = text.encode()
    return bytes([0x81, len(t) | 0x80]) + key + bytes(ch ^ key[i % 4] for i, ch in enumerate(t))


@test("h2_continue_trailers")
def _():
    s, port = h2_server()
    c = h2.Conn(port)
    c.handshake()
    assert c.server_connect_protocol, "ENABLE_CONNECT_PROTOCOL yok"
    c.send_frame(h2.HEADERS, h2.END_HEADERS, 1, h2.encode_block([(":method", "POST"), (":scheme", "http"), (":path", "/echo"), (":authority", "localhost"), ("expect", "100-continue")]))
    got100 = False
    for f in c.frames(3000):
        c.absorb(f)
        if f[0] == h2.HEADERS and f[2] == 1:
            got100 = c.resps[1].status == 100
            break
    assert got100, "100-continue yok"
    c.send_frame(h2.DATA, h2.END_STREAM, 1, b"hello")
    assert c.await_streams([1])
    eq(c.resps[1].status, 200)
    eq(c.resps[1].body, b"POST:5")
    c.request(3, "GET", "/trailers")
    data_end = trailer_end = seen_tr = False
    for f in c.frames(5000):
        kind, flags, sid, _p = f
        if sid == 3 and kind == h2.DATA and flags & h2.END_STREAM:
            data_end = True
        if sid == 3 and kind == h2.HEADERS and 3 in c.resps and c.resps[3].status == 200:
            trailer_end = bool(flags & h2.END_STREAM)
            seen_tr = True
        if c.absorb(f) == 3:
            break
    r = c.resps[3]
    assert not data_end and seen_tr and trailer_end, (data_end, seen_tr, trailer_end)
    eq(r.body, b"body")
    eq(hdr(r, "x-checksum"), ["abc"])
    eq(hdr(r, "grpc-status"), ["0"])
    c.send_frame(h2.HEADERS, h2.END_HEADERS, 5, h2.encode_block([(":method", "POST"), (":scheme", "http"), (":path", "/reqtrailer"), (":authority", "localhost")]))
    c.send_frame(h2.DATA, 0, 5, b"hello")
    c.send_frame(h2.HEADERS, h2.END_HEADERS | h2.END_STREAM, 5, h2.encode_block([("x-sum", "42")]))
    assert c.await_streams([5])
    eq(c.resps[5].body, b"hello:42")
    c.close()
    h2_stop(s)


@test("h1_chunked_trailers")
def _():
    s, port = h2_server()
    resp = raw_response(port, b"GET /trailers HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n")
    assert resp.startswith(b"HTTP/1.1 200 OK\r\n"), resp
    zero = resp.find(b"\r\n0\r\n")
    assert zero >= 0, resp
    has(resp[:zero], b"body")
    tail = resp[zero + 5:].lower()
    has(tail, b"x-checksum: abc\r\n")
    has(tail, b"grpc-status: 0\r\n")
    assert resp.endswith(b"\r\n\r\n")
    r2 = raw_response(port, b"POST /reqtrailer HTTP/1.1\r\nHost: x\r\nTransfer-Encoding: chunked\r\nTrailer: X-Sum\r\nConnection: close\r\n\r\n5\r\nhello\r\n0\r\nX-Sum: 42\r\n\r\n")
    assert r2.endswith(b"hello:42"), r2
    h2_stop(s)


@test("h2_websocket")
def _():
    s, port = h2_server()
    c = h2.Conn(port)
    c.handshake()
    assert c.server_connect_protocol
    c.send_frame(h2.HEADERS, h2.END_HEADERS | h2.END_STREAM, 1, h2.encode_block([(":method", "CONNECT"), (":authority", "example.com:443")]))
    assert c.await_streams([1])
    assert c.resps[1].status == 501 or c.resps[1].rst is not None
    c.send_frame(h2.HEADERS, h2.END_HEADERS, 3, h2.encode_block([(":method", "CONNECT"), (":protocol", "websocket"), (":scheme", "http"), (":path", "/ws"), (":authority", "localhost"), ("sec-websocket-version", "13")]))
    for f in c.frames(3000):
        c.absorb(f)
        if f[0] == h2.HEADERS and f[2] == 3:
            break
    eq(c.resps[3].status, 200)
    assert not c.resps[3].ended
    for msg in ("merhaba", "tekrar"):
        c.send_frame(h2.DATA, 0, 3, masked_text_frame(msg))
        want = ("echo:" + msg).encode()
        got = b""
        while len(got) < 2 + len(want):
            f = c.read_frame(5000)
            if f is None:
                break
            if f[2] == 3 and f[0] == h2.DATA:
                got += f[3]
            c.absorb(f)
        eq(got[:2 + len(want)], bytes([0x81, len(want)]) + want, "ws yankısı")
    if not c.resps[3].ended:
        assert c.await_streams([3])
    assert c.resps[3].ended
    c.close()
    h2_stop(s)


@test("h2_sse_rst_sigterm")
def _():
    s, port = h2_server()
    c = h2.Conn(port)
    c.handshake()
    c.request(1, "GET", "/events")
    first = None
    t0 = time.monotonic()
    done = False
    while not done:
        f = c.read_frame(5000)
        if f is None:
            break
        if f[2] == 1 and f[0] == h2.DATA and first is None and f[3]:
            first = (time.monotonic() - t0) * 1000
        done = c.absorb(f) == 1
    assert done
    assert first is not None and first < 400, first
    eq(c.resps[1].body, b"event: tick\ndata: tick 0\n\nevent: tick\ndata: tick 1\n\nevent: tick\ndata: tick 2\n\n")
    c.request(3, "GET", "/events")
    for f in c.frames(3000):
        if f[2] == 3 and f[0] == h2.DATA:
            break
    c.send_frame(h2.RST_STREAM, 0, 3, struct.pack(">I", h2.CANCEL))
    time.sleep(0.5)
    c.request(5, "GET", "/forever")
    for f in c.frames(3000):
        if f[2] == 5 and f[0] == h2.DATA:
            break
    s.signal()
    for f in c.frames(8000):
        c.absorb(f)
    eq(c.goaway, 0, "GOAWAY(NO_ERROR)")
    out, err = s.expect_clean()
    c.close()
    lines = [l for l in out.split("\n") if l]
    eq(len(lines), 4, "stdout satırları: %r" % lines)
    eq(lines[0], "events done")
    eq(lines[3], "drained")
    assert sorted(lines[1:3]) == ["events aborted", "forever closed"], lines
    eq(err, "", "stderr")



# tests/compat/router_module_state_golden_test.zig yerine: `nox.router` + `serve`, Router istek başına ya da modül düzeyinde bir kez kurulur.
ROUTER_HEAD = '''import nox.http
from nox.router import Router, Context
from nox.http import HttpRequest, HttpResponse

def hello(ctx: Context) -> HttpResponse:
    return HttpResponse(200, "hello", {})

'''


def router_case(body):
    port = free_port()
    s = Server(compile_nox(src(ROUTER_HEAD + body + "\nnox.http.serve(@P@, handle, 1)\n", P=port)))
    resp = raw_response(port, get_req("/"))
    out, err = s.expect_clean()
    eq(err, "", "stderr")
    has(resp, b"200")
    has(resp, b"hello")


@test("router_per_request")
def _():
    router_case('''def build_router() -> Router:
    r: Router = Router()
    r.get("/", hello)
    return r

def handle(req: HttpRequest) -> HttpResponse:
    r: Router = build_router()
    return r.dispatch(req)
''')


@test("router_module_level")
def _():
    router_case('''r: Router = Router()
r.get("/", hello)

def handle(req: HttpRequest) -> HttpResponse:
    return r.dispatch(req)
''')


if __name__ == "__main__":
    main()
