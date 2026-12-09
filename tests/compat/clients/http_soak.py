#!/usr/bin/env python3
"""tests/compat/http_soak_test.zig yerine (Aşama 7.4c): `serve_multicore` ve `serve_tls` sunucularına 8 sürekli istemciyle
`NOX_SOAK_SECONDS` (varsayılan 5) saniye kesintisiz yük; varsayılan (LLVM) backend ile derlenir."""
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import *  # noqa: E402,F401,F403


CLIENTS = 8


def soak(port, one, minimum):
    seconds = int(os.environ.get("NOX_SOAK_SECONDS", "5") or 5)
    deadline = time.monotonic() + seconds
    counts = [0] * CLIENTS

    def worker(i):
        while time.monotonic() < deadline:
            try:
                if one(port):
                    counts[i] += 1
            except OSError:
                pass
    join(threads(*[(worker, i) for i in range(CLIENTS)]))
    assert sum(counts) > CLIENTS * minimum, "çok az başarılı istek: %r" % counts


def plain(port):
    with connect(port) as s:
        send_all(s, b"GET /soak HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n")
        return b"200" in read_all(s, 512)


def tls(port):
    return b"200" in tls_request(port, b"GET /soak HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n")


HANDLER = '''import nox.http

def handle(req: nox_http_HttpRequest) -> nox_http_HttpResponse:
    return nox_http_HttpResponse(200, "ok", {})

'''


@test("multicore")
def _():
    port = free_port()
    s = Server(compile_nox(HANDLER + "nox.http.serve_multicore(%d, handle, 4, 0)\n" % port, backend="llvm"), timeout=120)
    try:
        soak(port, plain, 5)
    finally:
        s.p.kill()
        s.finish()


@test("tls")
def _():
    port = free_port()
    s = Server(compile_nox(HANDLER + 'nox.http.serve_tls(%d, handle, "%s", "%s", 0)\n' % (port, CERT, KEY), backend="llvm"), timeout=120)
    try:
        soak(port, tls, 3)
    finally:
        s.p.kill()
        s.finish()


if __name__ == "__main__":
    main()
