#!/usr/bin/env python3
"""tests/compat/http_serve_ws_golden_test.zig yerine (Aşama 7.4c): `nox.http.serve_ws` RFC 6455 el sıkışması ve çerçeve kuralları."""
import base64
import hashlib
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import *  # noqa: E402,F401,F403

GUID = b"258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
PROGRAM = '''import nox.http
import nox.websocket
from nox.websocket import WebSocketServerConn

def handle(req: nox_http_HttpRequest) -> nox_http_HttpResponse:
    return nox_http_HttpResponse(200, "ok", {})

def ws_handle(conn: WebSocketServerConn) -> None:
    msg: str = conn.recv()
@ECHO@
nox.http.serve_ws(@P@, handle, ws_handle, 1)
'''


def start(echo):
    port = free_port()
    src = PROGRAM.replace("@P@", str(port)).replace("@ECHO@", "    conn.send_text(msg)\n" if echo else "")
    return Server(compile_nox(src)), port


def handshake(port):
    s = connect(port)
    key = base64.b64encode(b"0123456789ABCDEF")
    s.sendall(b"GET /ws HTTP/1.1\r\nHost: 127.0.0.1\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: " + key + b"\r\nSec-WebSocket-Version: 13\r\n\r\n")
    head = b""
    while not head.endswith(b"\r\n\r\n"):
        d = s.recv(1)
        assert d, "el sıkışma yanıtı kesildi: %r" % head
        head += d
    return s, key, head


def recv_exact(s, n):
    out = b""
    while len(out) < n:
        d = s.recv(n - len(out))
        assert d, "bağlantı kapandı"
        out += d
    return out


@test("echo")
def _():
    srv, port = start(True)
    s, key, head = handshake(port)
    has(head, b"101", "durum")
    accept = base64.b64encode(hashlib.sha1(key + GUID).digest())
    has(head, accept, "Sec-WebSocket-Accept")
    payload = b"merhaba-ws"
    mask = b"\x11\x22\x33\x44"
    s.sendall(bytes([0x81, 0x80 | len(payload)]) + mask + bytes(b ^ mask[i % 4] for i, b in enumerate(payload)))
    h = recv_exact(s, 2)
    assert not h[1] & 0x80, "sunucu çerçevesi maskeli olmamalı"
    eq(recv_exact(s, h[1] & 0x7F), payload, "yankı")
    s.close()
    out, err = srv.expect_clean()
    eq(err, "", "stderr")


@test("unmasked_rejected")
def _():
    srv, port = start(False)
    s, _key, _head = handshake(port)
    s.sendall(bytes([0x81, 10]) + b"kural-ihlali"[:10])
    s.settimeout(10)
    try:
        r = s.recv(16)
    except OSError:
        r = b""
    if r:
        assert r[0] != 0x81, "maskesiz çerçeve yankılanmamalı: %r" % r
    s.close()
    out, err = srv.expect_clean()
    eq(err, "", "stderr")


if __name__ == "__main__":
    main()
