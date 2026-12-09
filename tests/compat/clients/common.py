"""tests/compat Python istemci testleri için ortak yardımcılar (Aşama 7.4c).

Her test modülü `@test("anahtar")` ile işlev kaydeder ve `main()` çağırır:
  python3 <modül>.py <noxc> <geçici dizin> <anahtar>   → testi koşar, başarıda "OK" basar
  python3 <modül>.py --list                              → anahtarları listeler
Başarısızlık AssertionError/istisna ile bildirilir (çıkış 1). Sunucular `Server` ile arka planda
başlatılır; bekçi süresi dolarsa süreç öldürülür (Zig `child_watchdog` karşılığı).
"""
import os
import signal
import socket
import ssl
import subprocess
import sys
import threading
import time

TESTS = {}
CTX = {}


def test(key):
    def deco(fn):
        TESTS[key] = fn
        return fn
    return deco


START_CWD = os.getcwd()


class Skip(Exception):
    """Ortamda gereken araç/yetenek yok: test atlanır (çıkış 77; clitest `skip-exit 77`)."""


def main():
    if sys.argv[1:] == ["--list"]:
        print("\n".join(TESTS))
        return
    noxc, tmp, key = sys.argv[1], sys.argv[2], sys.argv[3]
    # İstemci modülü içe aktarılırken `os.chdir(ROOT)` yapmış olabilir: göreli yollar çağıranın dizinine göre çözülür.
    CTX["noxc"] = os.path.join(START_CWD, noxc) if os.sep in noxc and not os.path.isabs(noxc) else noxc
    CTX["tmp"] = os.path.join(START_CWD, tmp)
    os.makedirs(CTX["tmp"], exist_ok=True)
    try:
        TESTS[key]()
    except Skip as e:
        sys.stderr.write("ATLANDI: %s\n" % e)
        sys.exit(77)
    print("OK")


def compile_nox(source, name="prog", backend="qbe", extra=()):
    """Kaynağı `noxc build` ile ikiliye derler (Zig koşucusunun QBE yolu); ikili yolunu döndürür."""
    src = os.path.join(CTX["tmp"], name + ".nox")
    out = os.path.join(CTX["tmp"], name)
    with open(src, "w") as f:
        f.write(source)
    r = subprocess.run([CTX["noxc"], "build", "--backend", backend, *extra, "-o", out, src], capture_output=True, text=True)
    assert r.returncode == 0, "derleme başarısız:\n" + r.stdout + r.stderr
    return out


def free_port():
    s = socket.socket()
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    s.bind(("127.0.0.1", 0))
    p = s.getsockname()[1]
    s.close()
    return p


def connect(port, tries=1000):
    """Sunucu dinlemeye başlayana kadar 10 ms aralıkla yeniden dener (en çok ~10 sn)."""
    for _ in range(tries):
        try:
            return socket.create_connection(("127.0.0.1", port))
        except OSError:
            time.sleep(0.01)
    raise AssertionError("bağlanılamadı: %d" % port)


def send_all(s, data):
    if isinstance(data, str):
        data = data.encode()
    s.sendall(data)


def read_all(s, limit=1 << 26):
    out = b""
    while len(out) < limit:
        try:
            b = s.recv(65536)
        except OSError:
            break
        if not b:
            break
        out += b
    return out


def get_req(path):
    return "GET %s HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n" % path


def status_of(resp):
    if len(resp) < 12 or not resp.startswith(b"HTTP/1."):
        return 0
    try:
        return int(resp[9:12])
    except ValueError:
        return 0


def fetch_status(port, path):
    try:
        s = connect(port)
    except AssertionError:
        return 0
    with s:
        send_all(s, get_req(path))
        return status_of(read_all(s, 512))


def raw_response(port, payload, shut_wr=False, limit=1 << 26):
    try:
        s = connect(port)
    except AssertionError:
        return b""
    with s:
        send_all(s, payload)
        if shut_wr:
            try:
                s.shutdown(socket.SHUT_WR)
            except OSError:
                pass
        return read_all(s, limit)


def raw_status(port, payload):
    return status_of(raw_response(port, payload, shut_wr=True, limit=512))


def connect_send_drain(port, path, delay_ms=0):
    try:
        s = connect(port)
    except AssertionError:
        return
    with s:
        if delay_ms:
            time.sleep(delay_ms / 1000)
        send_all(s, get_req(path))
        read_all(s)


def threads(*targets):
    ts = [threading.Thread(target=fn, args=args) for fn, *args in targets]
    for t in ts:
        t.start()
    return ts


def join(ts):
    for t in ts:
        t.join()


class Server:
    """İkiliyi arka planda başlatır; `finish()` çıktıları okuyup süreci bekler."""

    def __init__(self, argv, timeout=45, env=None, stdin=None):
        self.p = subprocess.Popen(argv if isinstance(argv, list) else [argv], stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                  stdin=stdin, env=env)
        self.killed = False
        self.timer = threading.Timer(timeout, self._kill)
        self.timer.start()
        self.out = self.err = b""

    def _kill(self):
        self.killed = True
        self.p.kill()

    def signal(self, sig=signal.SIGTERM):
        self.p.send_signal(sig)

    def finish(self):
        out, err = self.p.communicate()
        self.timer.cancel()
        self.out, self.err = out.decode(errors="replace"), err.decode(errors="replace")
        self.rc = self.p.returncode
        return self.rc, self.out, self.err

    def expect_clean(self, rc=0):
        self.finish()
        assert not self.killed, "bekçi süreci öldürdü (askı?)\nstdout:\n%s\nstderr:\n%s" % (self.out, self.err)
        assert self.rc == rc, "çıkış %s (beklenen %d)\nstdout:\n%s\nstderr:\n%s" % (self.rc, rc, self.out, self.err)
        return self.out, self.err


def eq(got, want, what=""):
    assert got == want, "%s\n  beklenen: %r\n  gelen:    %r" % (what, want, got)


def has(hay, needle, what=""):
    assert needle in hay, "%s: %r bulunamadı:\n%s" % (what, needle, hay)


def lacks(hay, needle, what=""):
    assert needle not in hay, "%s: %r beklenmiyordu:\n%s" % (what, needle, hay)


ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
CERT = os.path.join(ROOT, "tests/fixtures/tls/test_cert.pem")
KEY = os.path.join(ROOT, "tests/fixtures/tls/test_key.pem")


def tls_request(port, part1, part2=b"", delay_ms=0):
    ctx = ssl.create_default_context(cafile=CERT)
    # Test sertifikası yalnız CN=localhost taşır (SAN yok); Python ad eşleşmesini yalnız SAN'dan yapar. Zincir doğrulaması
    # (CERT_REQUIRED + bu CA) korunur; ad denetiminin kendisi `request_custom_ca_pinning`te Nox istemcisiyle sınanır.
    ctx.check_hostname = False
    raw = connect(port)
    with ctx.wrap_socket(raw, server_hostname="localhost") as s:
        s.sendall(part1)
        if delay_ms:
            time.sleep(delay_ms / 1000)
        if part2:
            s.sendall(part2)
        out = b""
        while True:
            try:
                d = s.recv(4096)
            except (ssl.SSLError, OSError):
                break
            if not d:
                break
            out += d
        return out
