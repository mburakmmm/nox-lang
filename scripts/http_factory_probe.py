#!/usr/bin/env python3
"""serve_multicore'a FABRİKA fonksiyonu (v2.1.20): her worker fabrikayı kendi RuntimeState'inde bir kez çağırır.

Kullanım: http_factory_probe.py <noxc>. Program iki arka uçta (LLVM ve QBE) 4 worker ile çalıştırılır; fabrika bir günlük dosyasına satır ekler. Beklenen: tam 4 çağrı ve her çalışanın kendi
`hits` sayacının ardışık artması. v2.9.0 (E4.2): `NOX_POOL_WORKERS` VERİLMEZ — `serve_multicore(4)` havuzu kendiliğinden 4 işçiye büyütmelidir.
v2.9.0 (E4.1/E4.3/E4.5): ikinci senaryo `tests/golden/http_factory_cfg/` projesi — başka modülden `str` parametreli fabrika (`app.make_handler`,
`configure(handler_config=...)`), `max_body_bytes` aşımında JSON 413 (`too_large_body`/`too_large_content_type`) ve `nox.atomic.Event` ile
worker'lar arası bayrak (bir worker'daki `/stop` tüm worker'larda görünür). v2.9.0 üçüncü senaryo: `serve_multicore_tls`ye sertifika/anahtar
yolu GEÇİCİ dize olarak (`d + "x.pem"`) verilir — önceden çağrıdan önce serbest kalıyor, TLS bağlamı kurulamıyordu. Çıkış 0 = başarılı.
"""
import collections
import os
import socket
import signal
import ssl
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
root = os.path.dirname(HERE)
noxc = sys.argv[1]
if os.sep in noxc:
    noxc = os.path.abspath(noxc)


def kill_tree(proc):
    """`noxc run` bir çocuk ikili (sunucu) başlatır; yalnızca `proc.kill()` onu yetim bırakıp sonsuza dek çalıştırıyordu (ve boru açık kalıp `read()` asılıyordu). Süreç grubunu öldür."""
    try:
        os.killpg(proc.pid, signal.SIGKILL)
    except ProcessLookupError:
        pass
    proc.wait()

template = open(os.path.join(root, "tests/golden/http_multicore_factory_program.nox.in")).read()
WORKERS = 4

for backend in ("llvm", "qbe"):
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]
    s.close()
    with tempfile.TemporaryDirectory() as tmp:
        path = os.path.join(tmp, "app.nox")
        log = os.path.join(tmp, "factory.log")
        open(path, "w").write(template.replace("@PORT@", str(port)))
        open(log, "w").close()
        env = dict(os.environ, FAC_LOG=log)
        env.pop("NOX_POOL_WORKERS", None)
        p = subprocess.Popen([noxc, "run", "--backend", backend, path], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, start_new_session=True, env=env)
        try:
            up = False
            for _ in range(150):
                time.sleep(0.2)
                try:
                    urllib.request.urlopen(f"http://127.0.0.1:{port}/", timeout=1).read()
                    up = True
                    break
                except Exception:
                    if p.poll() is not None:
                        break
            if not up:
                kill_tree(p)
                print(f"[{backend}] sunucu açılmadı\n{p.stderr.read()[:1500]}")
                sys.exit(1)
            seq = collections.defaultdict(list)
            for _ in range(40):
                body = urllib.request.urlopen(f"http://127.0.0.1:{port}/", timeout=3).read().decode()
                ident, hits = body.split()
                seq[ident].append(int(hits.split(":")[1]))
            time.sleep(0.5)
            calls = open(log).read().count("factory")
            if calls != WORKERS:
                print(f"[{backend}] fabrika {calls} kez çağrıldı, beklenen {WORKERS}")
                sys.exit(1)
            for ident, v in seq.items():
                if v != list(range(v[0], v[0] + len(v))):
                    print(f"[{backend}] worker {ident} sayacı ardışık değil: {v}")
                    sys.exit(1)
        finally:
            kill_tree(p)


def free_port():
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]
    s.close()
    return port


def wait_up(p, port, backend):
    for _ in range(150):
        time.sleep(0.2)
        try:
            urllib.request.urlopen(f"http://127.0.0.1:{port}/", timeout=1).read()
            return
        except OSError:
            if p.poll() is not None:
                break
    kill_tree(p)
    print(f"[{backend}] sunucu açılmadı\n{p.stderr.read()[:1500]}")
    sys.exit(1)


cfg_dir = os.path.join(root, "tests/golden/http_factory_cfg")
for backend in ("llvm", "qbe"):
    port = free_port()
    with tempfile.TemporaryDirectory() as tmp:
        for name in os.listdir(cfg_dir):
            if name.endswith(".in"):
                body = open(os.path.join(cfg_dir, name)).read().replace("@PORT@", str(port))
                open(os.path.join(tmp, name[:-3]), "w").write(body)
        log = os.path.join(tmp, "factory.log")
        open(log, "w").close()
        env = dict(os.environ, FAC_LOG=log)
        env.pop("NOX_POOL_WORKERS", None)
        p = subprocess.Popen([noxc, "run", "--backend", backend, os.path.join(tmp, "main.nox")], cwd=tmp, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, start_new_session=True, env=env)
        try:
            wait_up(p, port, backend)
            try:
                urllib.request.urlopen(urllib.request.Request(f"http://127.0.0.1:{port}/", data=b"x" * 100, method="POST"), timeout=3)
                print(f"[{backend}] 413 beklendi, 2xx geldi")
                sys.exit(1)
            except urllib.error.HTTPError as e:
                got = (e.code, e.headers.get("Content-Type"), e.read().decode())
                if got != (413, "application/json", '{"error":{"code":"too_large"}}'):
                    print(f"[{backend}] 413 yanıtı yanlış: {got}")
                    sys.exit(1)
            if urllib.request.urlopen(f"http://127.0.0.1:{port}/stop", timeout=3).read().decode() != "stopping":
                print(f"[{backend}] /stop yanıtı yanlış")
                sys.exit(1)
            # Yeni bağlantılar farklı worker'lara düşer: hepsi Event'in kurulduğunu görmeli.
            seen = set(urllib.request.urlopen(f"http://127.0.0.1:{port}/", timeout=3).read().decode() for _ in range(24))
            if seen != {"set:True"}:
                print(f"[{backend}] Event worker'lar arasında görünmedi: {seen}")
                sys.exit(1)
            time.sleep(0.3)
            lines = [l for l in open(log).read().splitlines() if l.startswith("factory:")]
            if len(lines) != WORKERS or len(set(lines)) != 1 or not lines[0][len("factory:"):].isdigit():
                print(f"[{backend}] fabrika çağrıları yanlış: {lines}")
                sys.exit(1)
        finally:
            kill_tree(p)

TLS_PROGRAM = """import nox.http
import nox.os
from nox.http import HttpRequest, HttpResponse

def make_handler() -> (HttpRequest) -> HttpResponse:
    def handle(req: HttpRequest) -> HttpResponse:
        return HttpResponse(200, "tls-ok", {})
    return handle

d: str = nox.os.getenv("CERT_DIR")
nox.http.serve_multicore_tls(@PORT@, make_handler, 2, d + "/quic_test_cert.pem", d + "/quic_test_key.pem")
"""
unverified = ssl.create_default_context()
unverified.check_hostname = False
unverified.verify_mode = ssl.CERT_NONE
for backend in ("llvm", "qbe"):
    port = free_port()
    with tempfile.TemporaryDirectory() as tmp:
        path = os.path.join(tmp, "tls.nox")
        open(path, "w").write(TLS_PROGRAM.replace("@PORT@", str(port)))
        env = dict(os.environ, CERT_DIR=os.path.join(root, "runtime/stdlib_shims/testdata"))
        p = subprocess.Popen([noxc, "run", "--backend", backend, path], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, start_new_session=True, env=env)
        try:
            body = None
            for _ in range(150):
                time.sleep(0.2)
                try:
                    body = urllib.request.urlopen(f"https://127.0.0.1:{port}/", timeout=1, context=unverified).read().decode()
                    break
                except OSError:
                    if p.poll() is not None:
                        break
            if body != "tls-ok":
                kill_tree(p)
                print(f"[{backend}] TLS (geçici yol) sunucusu yanıt vermedi: {body!r}\n{p.stderr.read()[:1500]}")
                sys.exit(1)
        finally:
            kill_tree(p)
print("ok")
