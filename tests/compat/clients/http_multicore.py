#!/usr/bin/env python3
"""tests/compat/http_serve_multicore_golden_test.zig + http_serve_multicore_pool_golden_test.zig yerine (Aşama 7.4c):
`nox.http.serve_multicore` (QBE iş parçacıklı ve LLVM havuz yolu) ile `listen` + `thread.start` + `serve_fd` ilkelleri."""
import os
import signal
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import *  # noqa: E402,F401,F403

OK_HANDLER = '''import nox.http

def handle(req: nox_http_HttpRequest) -> nox_http_HttpResponse:
    return nox_http_HttpResponse(200, "ok", {"x": "x"})

'''


def ok_get(port, path, res, i):
    try:
        s = connect(port)
    except AssertionError:
        res[i] = False
        return
    with s:
        send_all(s, get_req(path))
        res[i] = s.recv(256).startswith(b"HTTP/1.1 200")


def two_clients(port):
    res = [False, False]
    join(threads((ok_get, port, "/a", res, 0), (ok_get, port, "/b", res, 1)))
    return res


@test("two_workers")
def _():
    port = free_port()
    b = compile_nox(OK_HANDLER + "nox.http.serve_multicore(%d, handle, 2, 1)\n" % port)
    for _round in range(12):
        s = Server(b)
        res = two_clients(port)
        out, err = s.expect_clean()
        eq(err, "", "stderr")
        eq(res, [True, True], "iki istemci")


@test("listen_thread_serve_fd")
def _():
    port = free_port()
    b = compile_nox('''import nox.http
import nox.thread

def handle(req: nox_http_HttpRequest) -> nox_http_HttpResponse:
    return nox_http_HttpResponse(200, "ok", {"x": "x"})

async def worker(fd: int) -> None:
    nox.http.serve_fd(fd, handle, 2)

fd: int = nox.http.listen(%d)
t: ThreadHandle[None] = nox.thread.start(worker, fd)
await t.join()
''' % port)
    s = Server(b)
    res = two_clients(port)
    out, err = s.expect_clean()
    eq(err, "", "stderr")
    eq(res, [True, True], "iki istemci")


@test("one_thread")
def _():
    port = free_port()
    b = compile_nox(OK_HANDLER + "nox.http.serve_multicore(%d, handle, 1, 1)\n" % port)
    s = Server(b)
    res = [False]
    ok_get(port, "/only", res, 0)
    out, err = s.expect_clean()
    eq(err, "", "stderr")
    assert res[0], "yanıt 200 değil"


def get_body(port):
    try:
        s = connect(port)
    except AssertionError:
        return None
    with s:
        send_all(s, get_req("/"))
        r = read_all(s, 512)
    if not r.startswith(b"HTTP/1.1 200") or b"\r\n\r\n" not in r:
        return None
    return r.split(b"\r\n\r\n", 1)[1]


@test("spread_over_workers")
def _():
    port = free_port()
    b = compile_nox('''import nox.http
import nox.time

def handle(req: nox_http_HttpRequest) -> nox_http_HttpResponse:
    t0: int = nox.time.monotonic_ns()
    h: int = 7
    i: int = 0
    while i < 2000000:
        h = (h * 31 + i) % 1000003
        i = i + 1
    t1: int = nox.time.monotonic_ns()
    return nox_http_HttpResponse(200, str(t0) + " " + str(t1), {})

nox.http.serve_multicore(@P@, handle, 4)
'''.replace("@P@", str(port)))
    s = Server(b, timeout=60)
    bodies = []

    def client():
        for _i in range(4):
            bodies.append(get_body(port))
    join(threads(*[(client,)] * 16))
    s.signal(signal.SIGTERM)
    out, err = s.expect_clean()
    eq(err, "", "stderr")
    spans = []
    for body in bodies:
        assert body, "boş/başarısız yanıt"
        a, b2 = body.split(b" ")
        spans.append((int(a), int(b2)))
    eq(len(spans), 64, "yanıt sayısı")
    overlapping = sum(1 for x in range(64) for y in range(x + 1, 64) if spans[x][0] < spans[y][1] and spans[y][0] < spans[x][1])
    assert overlapping > 0, "64 isteğin hiçbiri zamanca çakışmadı: hepsi tek worker'da"


@test("pool_two_workers")
def _():
    port = free_port()
    b = compile_nox(OK_HANDLER + "nox.http.serve_multicore(%d, handle, 2, 1)\n" % port, backend="llvm", extra=("--release",))
    s = Server(b)
    res = two_clients(port)
    out, err = s.expect_clean()
    eq(err, "", "stderr")
    eq(res, [True, True], "iki istemci")


@test("pool_many_sequential")
def _():
    port = free_port()
    b = compile_nox(OK_HANDLER + "nox.http.serve_multicore(%d, handle, 4, 0)\n" % port, backend="llvm", extra=("--release",))
    s = Server(b)
    for _i in range(20):
        res = [False]
        ok_get(port, "/", res, 0)
        assert res[0], "yanıt 200 değil"
    s.p.kill()
    s.finish()


if __name__ == "__main__":
    main()
