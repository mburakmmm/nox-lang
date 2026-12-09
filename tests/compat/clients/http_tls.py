#!/usr/bin/env python3
"""tests/compat/http_serve_tls_golden_test.zig yerine (Aşama 7.4c): `nox.http.serve_tls` gerçek bir TLS istemcisiyle (Python `ssl`)
ve `nox.http.request`/`nox.tls.connect`in özel CA + IP sabitleme yolları."""
import os
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import *  # noqa: E402,F401,F403

def server_src(port, body_expr, max_conn):
    mc = ", %d" % max_conn if max_conn else ""
    return '''import nox.http

def handle(req: nox_http_HttpRequest) -> nox_http_HttpResponse:
    return nox_http_HttpResponse(200, %s, {"x": "x"})

nox.http.serve_tls(%d, handle, "%s", "%s"%s)
''' % (body_expr, port, CERT, KEY, mc)


@test("handshake_request")
def _():
    port = free_port()
    s = Server(compile_nox(server_src(port, '"ok-tls"', 1)))
    resp = tls_request(port, b"GET /hello HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n")
    out, err = s.expect_clean()
    eq(err, "", "stderr")
    has(resp, b"200")
    has(resp, b"ok-tls")


@test("interleaved_connections")
def _():
    port = free_port()
    s = Server(compile_nox(server_src(port, '"resp:" + req.target', 2)))
    res = {}

    def slow():
        res["slow"] = tls_request(port, b"GET /slow HTTP/1.1\r\nHost: localhost\r\n", b"Connection: close\r\n\r\n", 150)

    def fast():
        time.sleep(0.03)
        res["fast"] = tls_request(port, b"GET /fast HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n")
    join(threads((slow,), (fast,)))
    out, err = s.expect_clean()
    eq(err, "", "stderr")
    has(res["slow"], b"resp:/slow")
    has(res["fast"], b"resp:/fast")
    lacks(res["slow"], b"resp:/fast")
    lacks(res["fast"], b"resp:/slow")


@test("request_custom_ca_pinning")
def _():
    port = free_port()
    srv_bin = compile_nox(server_src(port, '"ok-ca"', 0), name="srv")
    cli_bin = compile_nox('''import nox.http
import nox.tls
from nox.http import HttpError
from nox.tls import TlsError

try:
    nox.tls.connect("pin-target.invalid", @P@)
except TlsError as e:
    print("tls unpinned: name not resolved", "UnknownHostName" in e.message)
try:
    nox.tls.connect("pin-target.invalid", @P@, "127.0.0.1")
except TlsError as e:
    print("tls pinned: reached the server, verified against the host name", "CertificateHostMismatch" in e.message)
try:
    nox.http.request("GET", "https://localhost:@P@/", "", {}, 5000)
    print("no ca: unexpectedly ok")
except HttpError as e:
    print("no ca: rejected")
try:
    nox.http.request("GET", "https://localhost:@P@/", "", {}, 5000, "", "/no/such/ca.pem")
except HttpError as e:
    print("missing ca file: rejected")
r1: nox_http_HttpResponse = nox.http.request("GET", "https://localhost:@P@/", "", {}, 5000, "", "@C@")
print(r1.status, r1.body)
r2: nox_http_HttpResponse = nox.http.request("GET", "https://localhost:@P@/", "", {}, 5000, "127.0.0.1", "@C@")
print(r2.status, r2.body)
'''.replace("@P@", str(port)).replace("@C@", CERT), name="cli")
    s = Server(srv_bin)
    # Sunucu dinlemeye başlayana dek bekle (Zig testi bunu bağlantı yeniden denemesiyle örtük yapıyordu).
    connect(port).close()
    r = subprocess.run([cli_bin], capture_output=True, text=True, timeout=60)
    s.signal()
    s.finish()
    eq(r.stderr, "", "istemci stderr")
    eq(r.stdout, "tls unpinned: name not resolved True\ntls pinned: reached the server, verified against the host name True\n"
       "no ca: rejected\nmissing ca file: rejected\n200 ok-ca\n200 ok-ca\n", "istemci stdout")


if __name__ == "__main__":
    main()
