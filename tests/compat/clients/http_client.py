#!/usr/bin/env python3
"""tests/compat/http_stdlib_golden_test.zig yerine (Aşama 7.4c): `nox.http` istemcisi (get/request/havuz/vekil/akış/yükleme),
`nox.transfer`, `nox.dns` ve `nox.safehttp`, Python sahte sunucularına karşı uçtan uca."""
import gzip
import os
import socket
import subprocess
import sys
import threading
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import *  # noqa: E402,F401,F403


def golden(source, expected):
    b = compile_nox(source)
    r = subprocess.run([b], capture_output=True, timeout=120)
    out, err = r.stdout.decode(errors="replace"), r.stderr.decode(errors="replace")
    assert r.returncode == 0, "program çıkışı %d\nstdout:\n%s\nstderr:\n%s" % (r.returncode, out, err)
    eq(err, "", "stderr (olası sızıntı)")
    eq(out, expected, "stdout")


def listener():
    s = socket.socket()
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    s.bind(("127.0.0.1", 0))
    s.listen(64)
    return s, s.getsockname()[1]


def bg(fn, *args):
    t = threading.Thread(target=fn, args=args, daemon=True)
    t.start()
    return t


def accept(ls, timeout=120):
    ls.settimeout(timeout)
    try:
        c, _ = ls.accept()
    except OSError:
        return None
    c.settimeout(None)
    return c


def read_head(c, buf=b""):
    """İstek başlığı tamamlanana dek okur; (başlık, artan) ya da (None, buf) döner."""
    while b"\r\n\r\n" not in buf:
        try:
            d = c.recv(8192)
        except OSError:
            return None, buf
        if not d:
            return None, buf
        buf += d
    i = buf.index(b"\r\n\r\n") + 4
    return buf[:i], buf[i:]


def write(c, data):
    try:
        c.sendall(data)
    except OSError:
        pass


def serve_once(ls, payload, hold=False):
    c = accept(ls)
    if not c:
        return
    with c:
        head, _ = read_head(c)
        if head is None:
            return
        write(c, payload)
        if hold:
            try:
                while c.recv(64):
                    pass
            except OSError:
                pass


def serve_echo(ls):
    c = accept(ls)
    if not c:
        return
    with c:
        head, _ = read_head(c)
        head = head or b""
        write(c, b"HTTP/1.1 200 OK\r\nContent-Length: %d\r\nConnection: close\r\n\r\n" % len(head) + head)


def header_value(head, name):
    for line in head.split(b"\r\n")[1:]:
        k, _, v = line.partition(b":")
        if k.strip().lower() == name:
            return v.strip()
    return None


def serve_upload_echo(ls):
    c = accept(ls)
    if not c:
        return
    with c:
        head, rest = read_head(c)
        if head is None:
            return
        data = b""
        if (header_value(head, b"transfer-encoding") or b"").lower() == b"chunked":
            pending = rest
            while True:
                while b"\r\n" not in pending:
                    d = c.recv(65536)
                    if not d:
                        return
                    pending += d
                line, pending = pending.split(b"\r\n", 1)
                size = int(line, 16)
                while len(pending) < size + 2:
                    d = c.recv(65536)
                    if not d:
                        return
                    pending += d
                if size == 0:
                    break
                data += pending[:size]
                pending = pending[size + 2:]
        else:
            need = int(header_value(head, b"content-length") or 0)
            data = rest
            while len(data) < need:
                d = c.recv(65536)
                if not d:
                    return
                data += d
        body = b"len=%d sum=%d" % (len(data), sum(data))
        write(c, b"HTTP/1.1 201 Created\r\nContent-Length: %d\r\nConnection: close\r\n\r\n" % len(body) + body)


class Upstream:
    """Keep-alive yukarı akış: bağlantı/istek sayar; kip `keep`, `close_after_response` ya da `drop_second_request`."""

    def __init__(self, mode="keep"):
        self.ls, self.port = listener()
        self.mode = mode
        self.conns = self.reqs = 0
        self.lock = threading.Lock()
        self.stop = False
        self.handlers = []
        self.th = bg(self.loop)

    def loop(self):
        self.ls.settimeout(0.1)
        while not self.stop:
            try:
                c, _ = self.ls.accept()
            except OSError:
                continue
            c.settimeout(None)
            with self.lock:
                self.conns += 1
            self.handlers.append(bg(self.conn, c))

    def conn(self, c):
        with c:
            buf, n_on = b"", 0
            while True:
                head, buf = read_head(c, buf)
                if head is None:
                    return
                need = int(header_value(head, b"content-length") or 0)
                while len(buf) < need:
                    d = c.recv(8192)
                    if not d:
                        return
                    buf += d
                buf = buf[need:]
                n_on += 1
                with self.lock:
                    self.reqs += 1
                if self.mode == "drop_second_request" and n_on == 2:
                    return
                write(c, b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: keep-alive\r\n\r\nok")
                if self.mode == "close_after_response":
                    return

    def close(self):
        self.stop = True
        self.th.join()
        for h in self.handlers:
            h.join(5)
        self.ls.close()


def pool_scenario(mode, body, expected, conns, reqs):
    up = Upstream(mode)
    try:
        golden('import nox.http\nimport nox.time\n\nurl: str = "http://127.0.0.1:%d/x"\n\n' % up.port + body, expected)
    finally:
        up.close()
    eq((up.conns, up.reqs), (conns, reqs), "(bağlantı, istek)")


@test("get_basic")
def _():
    ls, port = listener()
    bg(serve_once, ls, b"HTTP/1.1 200 OK\r\nContent-Length: 5\r\nX-Nox-Test: merhaba\r\nConnection: close\r\n\r\nhello")
    golden('''import nox.http

headers: dict[str, str] = {"X-Req": "1"}
resp: nox_http_HttpResponse = nox.http.get("http://127.0.0.1:%d/hello", headers)
print(resp.status)
print(resp.body)
print(resp.headers["X-Nox-Test"])
''' % port, "200\nhello\nmerhaba\n")


@test("pool_reuse")
def _():
    pool_scenario("keep", '''i: int = 0
while i < 5:
    print(nox.http.get(url, {}).status)
    i = i + 1
print(nox.http.client_idle_connections())
nox.http.client_pool(0)
print(nox.http.client_idle_connections())
print(nox.http.get(url, {}).status)
print(nox.http.get(url, {}).status)
print(nox.http.client_idle_connections())
''', "200\n200\n200\n200\n200\n1\n0\n200\n200\n0\n", 3, 7)


@test("pool_private")
def _():
    pool_scenario("keep", '''p1: nox_http_Pool = nox.http.new_pool(4, 90000)
p2: nox_http_Pool = nox.http.new_pool(4, 90000)
i: int = 0
while i < 3:
    p1.get(url, {})
    p2.get(url, {})
    i = i + 1
print(p1.idle_connections(), p2.idle_connections(), nox.http.client_idle_connections())
p1.close()
try:
    p1.get(url, {})
except nox_http_HttpError:
    print("closed pool rejected")
print(p1.idle_connections(), p2.get(url, {}).status)
p2.close()
''', "1 1 0\nclosed pool rejected\n0 200\n", 2, 7)


@test("pool_stale_evicted")
def _():
    pool_scenario("close_after_response", '''i: int = 0
while i < 4:
    print(nox.http.get(url, {}).status)
    nox.time.sleep_ms(100)
    i = i + 1
''', "200\n200\n200\n200\n", 4, 4)


@test("pool_retry_get_not_post")
def _():
    pool_scenario("drop_second_request", '''print(nox.http.get(url, {}).status)
print(nox.http.get(url, {}).status)
print(nox.http.get(url, {}).status)
try:
    print(nox.http.post(url, "payload", {}).status)
except nox_http_HttpError:
    print("post failed")
''', "200\n200\n200\npost failed\n", 3, 6)


@test("pool_max_age")
def _():
    pool_scenario("keep", '''nox.http.client_pool(32, 300)
print(nox.http.get(url, {}).status)
print(nox.http.client_idle_connections())
nox.time.sleep_ms(1500)
print(nox.http.client_idle_connections())
print(nox.http.get(url, {}).status)
print(nox.http.client_idle_connections())
''', "200\n1\n0\n200\n1\n", 2, 2)


@test("pool_age_refresh")
def _():
    # Toplam yaş (3,6 sn) sınırı (3 sn) aşar, boşta süre (1,8 sn) aşmaz; yoğun CI'da 1,2 sn pay.
    pool_scenario("keep", '''nox.http.client_pool(32, 3000)
print(nox.http.get(url, {}).status)
nox.time.sleep_ms(1800)
print(nox.http.get(url, {}).status)
nox.time.sleep_ms(1800)
print(nox.http.client_idle_connections())
nox.http.client_pool(32, 0)
nox.time.sleep_ms(1500)
print(nox.http.client_idle_connections())
''', "200\n200\n1\n1\n", 1, 2)


@test("proxy_env")
def _():
    up = Upstream("keep")
    px_ls, px_port = listener()
    lines, tunnel = [], {}
    stop = [False]

    def px_conn(c):
        with c:
            buf = b""
            while True:
                head, buf = read_head(c, buf)
                if head is None:
                    return
                lines.append(head.split(b"\r\n", 1)[0])
                if head.startswith(b"CONNECT "):
                    write(c, b"HTTP/1.1 200 Connection established\r\n\r\n")
                    hello = buf
                    while len(hello) < 6:
                        d = c.recv(2048)
                        if not d:
                            break
                        hello += d
                    tunnel["first"] = hello[:1]
                    tunnel["sni"] = b"secure.example.invalid" in hello
                    return
                write(c, b"HTTP/1.1 200 OK\r\nContent-Length: 7\r\nConnection: keep-alive\r\n\r\nproxied")

    def px_loop():
        px_ls.settimeout(0.1)
        hs = []
        while not stop[0]:
            try:
                c, _ = px_ls.accept()
            except OSError:
                continue
            c.settimeout(None)
            hs.append(bg(px_conn, c))
        for h in hs:
            h.join(5)
    pt = bg(px_loop)
    try:
        golden('''import nox.http
import nox.os

nox.os.set_var("HTTP_PROXY", "http://127.0.0.1:%d")
nox.os.set_var("HTTPS_PROXY", "http://127.0.0.1:%d")
nox.os.set_var("NO_PROXY", "127.0.0.1, .skip.test")
print(nox.http.get("http://via.example.invalid:8080/a", {}).body)
print(nox.http.get("http://127.0.0.1:%d/b", {}).body)
try:
    print(nox.http.get("https://secure.example.invalid/x", {}).status)
except nox_http_HttpError:
    print("tunnel failed")
''' % (px_port, px_port, up.port), "proxied\nok\ntunnel failed\n")
    finally:
        stop[0] = True
        pt.join()
        up.close()
    assert any(l.startswith(b"GET http://via.example.invalid:8080/a ") for l in lines), lines
    assert any(l.startswith(b"CONNECT secure.example.invalid:443") for l in lines), lines
    for l in lines:
        lacks(l, b"/b", "NO_PROXY'li hedef vekile uğramamalı")
        assert not l.startswith(b"CONNECT via.example.invalid") and not l.startswith(b"GET https://"), l
    eq(tunnel.get("first"), b"\x16", "tünelde TLS el sıkışması")
    assert tunnel.get("sni"), "ClientHello'da SNI yok"
    eq(up.reqs, 1, "doğrudan bağlantı istek sayısı")


def fiber_tasks(get_one, url, n):
    src = get_one
    src += "".join('t%d: Task[int] = spawn get_one("%s")\n' % (i, url) for i in range(n))
    src += "total: int = 0\n" + "".join("total = total + await t%d\n" % i for i in range(n)) + "print(total)\n"
    return src


@test("fiber_concurrent_requests")
def _():
    ls, port = listener()

    def serve_many():
        hs = []
        for _i in range(12):
            c = accept(ls, 20)
            if not c:
                break

            def one(c=c):
                with c:
                    read_head(c)
                    time.sleep(0.08)
                    write(c, b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok")
            hs.append(bg(one))
        for h in hs:
            h.join()
    bg(serve_many)
    golden(fiber_tasks('''import nox.http

async def get_one(url: str) -> int:
    try:
        r: nox_http_HttpResponse = nox.http.request("GET", url, "", {}, 5000)
        if r.status == 200 and r.body == "ok":
            return 1
        return 0
    except nox_http_HttpError:
        return 0

''', "http://127.0.0.1:%d/" % port, 12), "12\n")


@test("fiber_timeout")
def _():
    ls, port = listener()

    def hold():
        cs = []
        for _i in range(6):
            c = accept(ls, 20)
            if not c:
                break
            cs.append(c)
        time.sleep(2.5)
        for c in cs:
            c.close()
    bg(hold)
    golden(fiber_tasks('''import nox.http

async def get_one(url: str) -> int:
    try:
        r: nox_http_HttpResponse = nox.http.request("GET", url, "", {}, 300)
        return 0
    except nox_http_HttpTimeoutError:
        return 1
    except nox_http_HttpError:
        return 2

''', "http://127.0.0.1:%d/" % port, 6), "6\n")


@test("connect_error")
def _():
    golden('''import nox.http

req_headers: dict[str, str] = {"a": "a"}
try:
    resp: nox_http_HttpResponse = nox.http.get("http://127.0.0.1:%d/hello", req_headers)
    print(resp.status)
except nox_http_HttpError as e:
    print("hata yakalandi")
''' % free_port(), "hata yakalandi\n")


@test("gzip")
def _():
    body = gzip.compress(b"merhaba sikistirilmis dunya")
    ls, port = listener()
    bg(serve_once, ls, b"HTTP/1.1 200 OK\r\nContent-Length: %d\r\nContent-Encoding: gzip\r\nConnection: close\r\n\r\n" % len(body) + body)
    golden('''import nox.http

headers: dict[str, str] = {"X-Req": "1"}
resp: nox_http_HttpResponse = nox.http.get("http://127.0.0.1:%d/hello", headers)
print(resp.status)
print(resp.body)
''' % port, "200\nmerhaba sikistirilmis dunya\n")


@test("gzip_chunked")
def _():
    gz = gzip.compress(b"chunked sikistirilmis dunya")
    ls, port = listener()
    bg(serve_once, ls, b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nContent-Encoding: gzip\r\nConnection: close\r\n\r\n"
       + b"%x\r\n" % len(gz) + gz + b"\r\n0\r\n\r\n")
    golden('''import nox.http

resp: nox_http_HttpResponse = nox.http.get("http://127.0.0.1:%d/c", {})
print(resp.status)
print(resp.body)
''' % port, "200\nchunked sikistirilmis dunya\n")


@test("body_with_nul")
def _():
    body = b"onc\x00esi"
    ls, port = listener()
    bg(serve_once, ls, b"HTTP/1.1 200 OK\r\nContent-Length: %d\r\nConnection: close\r\n\r\n" % len(body) + body)
    golden('''import nox.http

headers: dict[str, str] = {"X-Req": "1"}
try:
    resp: nox_http_HttpResponse = nox.http.get("http://127.0.0.1:%d/hello", headers)
    print(resp.status)
    print(len(resp.body))
except nox_http_HttpError as e:
    print("hata yakalandi")
''' % port, "200\n7\n")


@test("stream_chunked")
def _():
    ls, port = listener()
    bg(serve_once, ls, b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nX-Nox-Test: akis\r\nConnection: close\r\n\r\n"
       b"3\r\nabc\r\n3\r\n\x00\x01\xff\r\n5\r\ndefgh\r\n0\r\n\r\n")
    golden('''import nox.http
import nox.strings

s: nox_http_HttpStream = nox.http.stream("GET", "http://127.0.0.1:%d/x", {})
print(s.status)
print(s.headers["X-Nox-Test"])
total: int = 0
sum: int = 0
while True:
    c: str = s.read_chunk(4)
    n: int = nox.strings.byte_len(c)
    if n == 0:
        break
    i: int = 0
    while i < n:
        sum = sum + nox.strings.byte_at(c, i)
        i = i + 1
    total = total + n
print(total)
print(sum)
s.close()
s.close()
try:
    s.read_chunk(1)
except nox_http_HttpError:
    print("kapali")
''' % port, "200\nakis\n11\n1060\nkapali\n")


@test("stream_truncated")
def _():
    ls, port = listener()
    bg(serve_once, ls, b"HTTP/1.1 200 OK\r\nContent-Length: 100\r\nConnection: close\r\n\r\n0123456789")
    golden('''import nox.http

s: nox_http_HttpStream = nox.http.stream("GET", "http://127.0.0.1:%d/x", {})
print(s.read_chunk(100))
try:
    s.read_chunk(100)
    print("sessiz basari")
except nox_http_HttpError:
    print("kesik")
''' % port, "0123456789\nkesik\n")


@test("stream_idle_timeout")
def _():
    ls, port = listener()
    bg(serve_once, ls, b"HTTP/1.1 200 OK\r\nContent-Length: 1000\r\nConnection: close\r\n\r\nxxxxxxxxxx", True)
    golden('''import nox.http

s: nox_http_HttpStream = nox.http.stream("GET", "http://127.0.0.1:%d/x", {}, "", 300)
print(s.read_chunk(100))
try:
    s.read_chunk(100)
except nox_http_HttpTimeoutError:
    print("zaman asimi")
try:
    s.read_chunk(100)
except nox_http_HttpError:
    print("kapali")
''' % port, "xxxxxxxxxx\nzaman asimi\nkapali\n")


@test("stream_upload")
def _():
    l1, p1 = listener()
    l2, p2 = listener()
    bg(serve_upload_echo, l1)
    bg(serve_upload_echo, l2)
    golden('''import nox.http

a: nox_http_HttpStream = nox.http.stream_upload("PUT", "http://127.0.0.1:%d/up", {}, 11)
print(a.status)
a.write("hello ")
a.write("world")
a.finish()
print(a.status)
print(a.read_chunk(100))
a.close()

b: nox_http_HttpStream = nox.http.stream_upload("POST", "http://127.0.0.1:%d/up", {})
b.write("abc\\x00def")
b.write("ghi")
b.finish()
print(b.read_chunk(100))
b.close()

try:
    z: nox_http_HttpStream = nox.http.stream_upload("POST", "http://127.0.0.1:1/never", {}, 3)
    z.write("toolong")
except nox_http_HttpError:
    print("baglanti hatasi")
''' % (p1, p2), "0\n201\nlen=11 sum=1116\nlen=10 sum=909\nbaglanti hatasi\n")


@test("transfer_files")
def _():
    raw = bytes((i * 7 + 3) % 256 for i in range(70000))
    l1, p1 = listener()
    l2, p2 = listener()
    l3, p3 = listener()
    bg(serve_once, l1, b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n" + b"%x\r\n" % len(raw) + raw + b"\r\n0\r\n\r\n")
    bg(serve_once, l2, b"HTTP/1.1 404 Not Found\r\nContent-Length: 3\r\nConnection: close\r\n\r\nnop")
    bg(serve_upload_echo, l3)
    tmp = os.path.abspath(CTX["tmp"]).replace("\\", "\\\\")
    s = sum(raw)
    golden('''import nox.transfer
import nox.fs
import nox.strings

dst: str = "%s/nox_stream_dl_test.bin"
print(nox.transfer.download_to_file("http://127.0.0.1:%d/f", dst, {}))
r: nox_fs_FileReader = nox.fs.open_read(dst)
print(r.size())
sum: int = 0
while True:
    c: str = r.read_chunk(8192)
    n: int = nox.strings.byte_len(c)
    if n == 0:
        break
    i: int = 0
    while i < n:
        sum = sum + nox.strings.byte_at(c, i)
        i = i + 1
r.close()
print(sum)

print(nox.transfer.download_to_file("http://127.0.0.1:%d/f", dst + ".none", {}))
print(nox.fs.exists(dst + ".none"))
print(nox.fs.exists(dst + ".none.nox-part"))

resp: nox_http_HttpResponse = nox.transfer.upload_file("POST", "http://127.0.0.1:%d/up", dst, {})
print(resp.status)
print(resp.body)
nox.fs.remove_file(dst)
''' % (tmp, p1, p2, p3), "200\n70000\n%d\n404\nFalse\nFalse\n201\nlen=70000 sum=%d\n" % (s, s))


@test("repeated_headers")
def _():
    ls, port = listener()
    bg(serve_once, ls, b"HTTP/1.1 200 OK\r\nSet-Cookie: a=1; Path=/\r\nset-cookie: b=2; Path=/\r\nX-One: only\r\nLink: <x>; rel=next\r\n"
       b"Link: <y>; rel=prev\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok")
    golden('''import nox.http
import nox.strings

resp: nox_http_HttpResponse = nox.http.get("http://127.0.0.1:%d/", {})
cookies: list[str] = nox.strings.split(resp.headers["Set-Cookie"], "\\n")
print(len(cookies), cookies[0], cookies[1])
print(resp.headers["X-One"])
print(resp.headers["Link"] == "<x>; rel=next\\n<y>; rel=prev")
''' % port, "2 a=1; Path=/ b=2; Path=/\nonly\nTrue\n")


@test("dns_connect_ip")
def _():
    ls, port = listener()
    bg(serve_once, ls, b"HTTP/1.1 200 OK\r\nContent-Length: 6\r\nConnection: close\r\n\r\npinned")
    golden('''import nox.http
import nox.dns

print(nox.dns.resolve("127.0.0.1", 1000))
print(nox.dns.resolve("[2001:db8::1]"))
try:
    nox.dns.resolve("no-such-host.invalid", 3000)
except nox.dns.DnsError as e:
    print("dns error")
try:
    nox.http.request("GET", "http://pin-target.invalid:%d/", "", {}, 3000, "not-an-ip")
except nox.http.HttpError as e:
    print("bad ip rejected")
resp: nox_http_HttpResponse = nox.http.request("GET", "http://pin-target.invalid:%d/", "", {}, 3000, "127.0.0.1")
print(resp.status, resp.body)
''' % (port, port), "['127.0.0.1']\n['2001:db8::1']\ndns error\nbad ip rejected\n200 pinned\n")


@test("stream_connect_ip_dup_headers")
def _():
    # v2.8.2 (Faz E2.9/E2.10): akışlı istemci `connect_ip` ile ad çözmeden bağlanır; aynı adlı yanıt başlıkları `\n` ile birleşir.
    ls, port = listener()
    bg(serve_once, ls, b"HTTP/1.1 200 OK\r\nSet-Cookie: a=1\r\nset-cookie: b=2\r\nContent-Length: 6\r\nConnection: close\r\n\r\npinned")
    golden('''import nox.http

s: nox_http_HttpStream = nox.http.stream("GET", "http://pin-target.invalid:%d/", {}, "", 3000, "127.0.0.1")
print(s.status, s.read_chunk(100))
print(s.headers["Set-Cookie"] == "a=1\\nb=2")
s.close()
try:
    nox.http.stream("GET", "http://pin-target.invalid:%d/", {}, "", 3000, "not-an-ip")
except nox.http.HttpError as e:
    print("bad ip rejected")
try:
    nox.http.stream_upload("POST", "https://pin-target.invalid:%d/", {}, -1, 3000, "", "/no/such/ca.pem")
except nox.http.HttpError as e:
    print("bad ca rejected")
''' % (port, port, port), "200 pinned\nTrue\nbad ip rejected\nbad ca rejected\n")


@test("safehttp_strip_auth_port")
def _():
    la, pa = listener()
    lb, pb = listener()
    bg(serve_once, la, b"HTTP/1.1 302 Found\r\nLocation: http://127.0.0.1:%d/x\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" % pb)
    bg(serve_echo, lb)
    golden('''import nox.http
import nox.safehttp

r: nox_http_HttpResponse = nox.safehttp.request("GET", "http://127.0.0.1:%d/", "", {"Authorization": "secret", "Cookie": "sid=1", "X-Keep": "yes"}, 3000, 5, False, "127.0.0.1")
print("secret" in r.body, "sid=1" in r.body, "X-Keep" in r.body)
''' % pa, "False False True\n")


@test("safehttp_downgrade")
def _():
    golden('''import nox.safehttp

print(nox.safehttp._downgrade("https://a.example/x", "http://a.example/x"))
print(nox.safehttp._downgrade("http://a.example/x", "https://a.example/x"))
print(nox.safehttp._downgrade("https://a.example/x", "https://b.example/x"))
''', "True\nFalse\nFalse\n")


@test("safehttp_blocking")
def _():
    la, pa = listener()
    lb, pb = listener()
    lc, pc = listener()
    bg(serve_once, la, b"HTTP/1.1 302 Found\r\nLocation: http://169.254.169.254/latest/meta-data\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
    bg(serve_once, lb, b"HTTP/1.1 307 Temporary Redirect\r\nLocation: http://127.0.0.1:%d/final\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" % pc)
    bg(serve_once, lc, b"HTTP/1.1 200 OK\r\nContent-Length: 5\r\nConnection: close\r\n\r\nfinal")
    golden('''import nox.http
import nox.safehttp

try:
    nox.safehttp.request("GET", "http://127.0.0.1:%d/", "", {}, 3000)
except nox.safehttp.SafeHttpBlockedError as e:
    print("loopback blocked")
try:
    nox.safehttp.request("GET", "http://127.0.0.1:%d/", "", {}, 3000, 5, False, "127.0.0.1")
except nox.safehttp.SafeHttpBlockedError as e:
    print("redirect to metadata blocked:", "169.254.169.254" in e.message)
r: nox_http_HttpResponse = nox.safehttp.request("GET", "http://127.0.0.1:%d/", "", {"Authorization": "secret"}, 3000, 5, False, "127.0.0.1")
print(r.status, r.body)
try:
    nox.safehttp.request("GET", "ftp://example.com/", "", {})
except nox.safehttp.SafeHttpError as e:
    print("scheme rejected")
''' % (pa, pa, pb), "loopback blocked\nredirect to metadata blocked: True\n200 final\nscheme rejected\n")


if __name__ == "__main__":
    main()
