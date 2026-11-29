#!/usr/bin/env python3
"""nox.redis'i GERÇEK redis-server'lara karşı sınar (Ember NL-001): komutlar, ikili yük, Streams, betik/NOSCRIPT, AUTH/ACL, kopan bağlantı.

Kullanım: redis_probe.py <noxc>. İki geçici sunucu başlatılır (biri `requirepass secret`). Çıkış 0 = başarılı, 77 = redis-server yok (atlandı).
Program iki arka uçta (LLVM ve QBE) çalıştırılır; stdout `tests/golden/redis_program.expected` ile aynı olmalıdır.
"""
import os
import shutil
import socket
import subprocess
import sys
import tempfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
server = shutil.which("redis-server") or shutil.which("valkey-server")
if not server:
    sys.exit(77)
noxc = sys.argv[1]


def free_port():
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    p = s.getsockname()[1]
    s.close()
    return p


def start(port, tmp, extra=()):
    args = [server, "--port", str(port), "--bind", "127.0.0.1", "--save", "", "--appendonly", "no", "--dir", tmp, *extra]
    proc = subprocess.Popen(args, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    for _ in range(100):
        try:
            socket.create_connection(("127.0.0.1", port), timeout=0.2).close()
            return proc
        except OSError:
            time.sleep(0.05)
    proc.kill()
    sys.exit("redis-server başlamadı")


procs = []
try:
    with tempfile.TemporaryDirectory() as tmp:
        port, auth_port = free_port(), free_port()
        procs.append(start(port, tmp))
        procs.append(start(auth_port, tmp, ("--requirepass", "secret")))
        template = open(os.path.join(ROOT, "tests/golden/redis_program.nox.in")).read()
        expected = open(os.path.join(ROOT, "tests/golden/redis_program.expected")).read()
        path = os.path.join(tmp, "program.nox")
        open(path, "w").write(template.replace("@PORT@", str(port)).replace("@AUTHPORT@", str(auth_port)))
        for backend in ("llvm", "qbe"):
            r = subprocess.run([noxc, "run", "--backend", backend, path], capture_output=True, text=True, timeout=300)
            if r.returncode != 0 or r.stdout != expected:
                print(f"[{backend}] beklenmeyen sonuç (çıkış {r.returncode})\n--- stdout\n{r.stdout}\n--- stderr\n{r.stderr}\n--- beklenen\n{expected}")
                sys.exit(1)

        # Okuma zaman aşımı + pipeline (v2.1.195): ağ yerel; wasm ana makine soketlerinde zaman aşımı yok, bu yüzden ortak programdan ayrı.
        tt = open(os.path.join(ROOT, "tests/golden/redis_timeout_program.nox.in")).read()
        te = open(os.path.join(ROOT, "tests/golden/redis_timeout_program.expected")).read()
        tpath = os.path.join(tmp, "timeout_program.nox")
        open(tpath, "w").write(tt.replace("@PORT@", str(port)))
        for backend in ("llvm", "qbe"):
            r = subprocess.run([noxc, "run", "--backend", backend, tpath], capture_output=True, text=True, timeout=300)
            if r.returncode != 0 or r.stdout != te:
                print(f"[timeout {backend}] beklenmeyen sonuç (çıkış {r.returncode})\n--- stdout\n{r.stdout}\n--- stderr\n{r.stderr}\n--- beklenen\n{te}")
                sys.exit(1)

        # Sunucu düşünce reconnect/close (Ember NX-008, v2.2.114): başarısız reconnect sonrası ikinci deneme ve close tekrarı çökmemeli; sunucu dönünce reconnect çalışmalı.
        dt = open(os.path.join(ROOT, "tests/golden/redis_down_program.nox.in")).read()
        de = open(os.path.join(ROOT, "tests/golden/redis_down_program.expected")).read()
        for backend in ("llvm", "qbe"):
            dport = free_port()
            dproc = start(dport, tmp)
            marker = os.path.join(tmp, "down_" + backend)
            dpath = os.path.join(tmp, "down_program_" + backend + ".nox")
            dbin = os.path.join(tmp, "down_program_" + backend)
            open(dpath, "w").write(dt.replace("@PORT@", str(dport)).replace("@MARKER@", marker))
            b = subprocess.run([noxc, "build", "--backend", backend, dpath, "-o", dbin], capture_output=True, text=True, timeout=300)
            if b.returncode != 0:
                dproc.kill()
                print(f"[down {backend}] derleme başarısız\n{b.stdout}{b.stderr}")
                sys.exit(1)
            prog = subprocess.Popen([dbin], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)

            def wait_file(path):
                for _ in range(600):
                    if os.path.exists(path) or prog.poll() is not None:
                        return
                    time.sleep(0.05)

            wait_file(marker + ".ready")
            dproc.kill()
            dproc.wait()
            open(marker + ".down", "w").write("1")
            wait_file(marker + ".failed")
            dproc = start(dport, tmp)
            open(marker + ".up", "w").write("1")
            try:
                out, err = prog.communicate(timeout=60)
            except subprocess.TimeoutExpired:
                prog.kill()
                out, err = prog.communicate()
            dproc.kill()
            if prog.returncode != 0 or out != de:
                print(f"[down {backend}] beklenmeyen sonuç (çıkış {prog.returncode})\n--- stdout\n{out}\n--- stderr\n{err}\n--- beklenen\n{de}")
                sys.exit(1)

    # --- TLS: özel CA (ca_file) ile güvenilir bağlantı ve güvenilmeyen kendinden imzalı sertifikanın reddi (v2.1.39). redis-server TLS'siz derlenmişse ya da openssl yoksa atlanır. ---
    if shutil.which("openssl"):
        with tempfile.TemporaryDirectory() as tdir:
            key, cert = os.path.join(tdir, "key.pem"), os.path.join(tdir, "cert.pem")
            subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", key, "-out", cert, "-days", "2", "-subj", "/CN=localhost", "-addext", "subjectAltName=DNS:localhost,IP:127.0.0.1"], check=True, capture_output=True)
            tport = free_port()
            tproc = subprocess.Popen([server, "--port", "0", "--tls-port", str(tport), "--bind", "127.0.0.1", "--tls-cert-file", cert, "--tls-key-file", key, "--tls-ca-cert-file", cert, "--tls-auth-clients", "no", "--save", "", "--appendonly", "no", "--dir", tdir], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            procs.append(tproc)
            up = False
            for _ in range(60):
                if tproc.poll() is not None:
                    break
                try:
                    socket.create_connection(("127.0.0.1", tport), timeout=0.2).close()
                    up = True
                    break
                except OSError:
                    time.sleep(0.05)
            if up:
                ttemplate = open(os.path.join(ROOT, "tests/golden/redis_tls_program.nox.in")).read()
                texpected = open(os.path.join(ROOT, "tests/golden/redis_tls_program.expected")).read()
                tpath = os.path.join(tdir, "tls_program.nox")
                open(tpath, "w").write(ttemplate.replace("@PORT@", str(tport)).replace("@CA@", cert))
                for backend in ("llvm", "qbe"):
                    r = subprocess.run([noxc, "run", "--backend", backend, tpath], capture_output=True, text=True, timeout=300)
                    if r.returncode != 0 or r.stdout != texpected or r.stderr.strip():
                        print(f"[tls {backend}] beklenmeyen sonuç (çıkış {r.returncode})\n--- stdout\n{r.stdout}\n--- stderr\n{r.stderr}\n--- beklenen\n{texpected}")
                        sys.exit(1)
                # --- IP SAN (v2.2.63, Ember NX-006): `127.0.0.1` ve `rediss://127.0.0.1` sertifikanın IP SAN'ıyla doğrulanır (yalnızca yerel; wasm sürücüsü DNS adı kullanır). ---
                itemplate = open(os.path.join(ROOT, "tests/golden/redis_tls_ip_program.nox.in")).read()
                iexpected = open(os.path.join(ROOT, "tests/golden/redis_tls_ip_program.expected")).read()
                ipath = os.path.join(tdir, "tls_ip_program.nox")
                open(ipath, "w").write(itemplate.replace("@PORT@", str(tport)).replace("@CA@", cert))
                for backend in ("llvm", "qbe"):
                    r = subprocess.run([noxc, "run", "--backend", backend, ipath], capture_output=True, text=True, timeout=300)
                    if r.returncode != 0 or r.stdout != iexpected or r.stderr.strip():
                        print(f"[tls-ip {backend}] beklenmeyen sonuç (çıkış {r.returncode})\n--- stdout\n{r.stdout}\n--- stderr\n{r.stderr}\n--- beklenen\n{iexpected}")
                        sys.exit(1)
                # --- mTLS: sunucu istemci sertifikası ister (--tls-auth-clients yes); ECDSA P-256/P-384, Ed25519 ve RSA-PSS (2048/4096 bit) istemci anahtarları ---
                mtemplate = open(os.path.join(ROOT, "tests/golden/redis_mtls_program.nox.in")).read()
                mexpected = open(os.path.join(ROOT, "tests/golden/redis_mtls_program.expected")).read()
                kinds = {
                    "p256": ["-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:prime256v1"],
                    "p384": ["-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:secp384r1"],
                    "ed25519": ["-newkey", "ed25519"],
                    "rsa2048": ["-newkey", "rsa:2048"],
                    "rsa4096": ["-newkey", "rsa:4096"],
                }
                for kind, keyargs in kinds.items():
                    ckey, ccert = os.path.join(tdir, f"c_{kind}.key"), os.path.join(tdir, f"c_{kind}.crt")
                    gen = subprocess.run(["openssl", "req", "-x509", *keyargs, "-nodes", "-keyout", ckey, "-out", ccert, "-days", "2", "-subj", "/CN=client-" + kind], capture_output=True)
                    if gen.returncode != 0:
                        print(f"skip mtls {kind}")
                        continue
                    mport = free_port()
                    mproc = subprocess.Popen([server, "--port", "0", "--tls-port", str(mport), "--bind", "127.0.0.1", "--tls-cert-file", cert, "--tls-key-file", key, "--tls-ca-cert-file", ccert, "--tls-auth-clients", "yes", "--save", "", "--appendonly", "no", "--dir", tdir], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                    procs.append(mproc)
                    for _ in range(60):
                        try:
                            socket.create_connection(("127.0.0.1", mport), timeout=0.2).close()
                            break
                        except OSError:
                            time.sleep(0.05)
                    mpath = os.path.join(tdir, f"mtls_{kind}.nox")
                    open(mpath, "w").write(mtemplate.replace("@PORT@", str(mport)).replace("@CA@", cert).replace("@CERT@", ccert).replace("@KEY@", ckey))
                    for backend in ("llvm", "qbe"):
                        r = subprocess.run([noxc, "run", "--backend", backend, mpath], capture_output=True, text=True, timeout=300)
                        if r.returncode != 0 or r.stdout != mexpected or r.stderr.strip():
                            print(f"[mtls {kind} {backend}] beklenmeyen sonuç (çıkış {r.returncode})\n--- stdout\n{r.stdout}\n--- stderr\n{r.stderr}\n--- beklenen\n{mexpected}")
                            sys.exit(1)
            else:
                print("skip: redis-server TLS desteği yok")
finally:
    for p in procs:
        p.kill()
        p.wait()
print("ok")
