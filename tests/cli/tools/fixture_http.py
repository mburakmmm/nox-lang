#!/usr/bin/env python3
"""CLI senaryoları için tek seferlik yerel HTTP fikstür sunucusu (Aşama 7.4b-2b).

Kullanım:
  fixture_http.py [--route SONEK KAYNAK]... [--env K=V]... [--subst DOSYA]... -- komut [arg...]

127.0.0.1 üzerinde rastgele bir bağlantı noktası açar, `{PORT}` belirtecini
argümanlarda, `--env` değerlerinde, `--route text:` gövdelerinde ve `--subst`
dosyalarının içeriğinde gerçek bağlantı noktasıyla değiştirir, komutu çalıştırır;
komutun stdout/stderr'ini ve çıkış kodunu aynen aktarır.

İstek yolu bir rotanın SONEK'iyle bitiyorsa (ilk eşleşen) o rota yanıtlanır, yoksa 404.
KAYNAK biçimleri:
  text:<metin>          metin gövde ({ veya [ ile başlıyorsa application/json)
  file:<yol>            dosyanın baytları
  gz:<yol>              dosya gzip'lenir, `Content-Encoding: gzip` ile gönderilir
  sha:<yol>:<ad>        "<sha256 hex>  <ad>\\n"
`--route` verilmezse sunucu bağlantıyı kabul eder ama hiçbir rotası yoktur (404).
"""
import gzip
import hashlib
import http.server
import os
import subprocess
import sys
import threading


def main() -> int:
    args = sys.argv[1:]
    if "--" not in args:
        sys.stderr.write("fixture_http: '--' ve komut gerekli\n")
        return 2
    cut = args.index("--")
    opts, cmd = args[:cut], args[cut + 1:]
    routes, envs, substs = [], [], []
    i = 0
    while i < len(opts):
        k, v = opts[i], opts[i + 1]
        if k == "--route":
            routes.append((v, opts[i + 2]))
            i += 1
        elif k == "--env":
            envs.append(v)
        elif k == "--subst":
            substs.append(v)
        else:
            sys.stderr.write("fixture_http: bilinmeyen seçenek " + k + "\n")
            return 2
        i += 2

    state = {"port": 0}

    def body_of(spec: str):
        kind, _, rest = spec.partition(":")
        if kind == "text":
            data = rest.replace("{PORT}", str(state["port"])).encode()
            ctype = "application/json" if rest[:1] in "{[" else "text/plain"
            return data, ctype, None
        if kind == "file":
            return open(rest, "rb").read(), "application/octet-stream", None
        if kind == "gz":
            return gzip.compress(open(rest, "rb").read()), "application/json", "gzip"
        if kind == "sha":
            path, _, name = rest.partition(":")
            digest = hashlib.sha256(open(path, "rb").read()).hexdigest()
            return (digest + "  " + name + "\n").encode(), "text/plain", None
        raise ValueError("bilinmeyen kaynak: " + spec)

    class Handler(http.server.BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, *a):
            pass

        def handle_any(self):
            n = int(self.headers.get("Content-Length") or 0)
            if n:
                self.rfile.read(n)
            for suf, spec in routes:
                if self.path.endswith(suf):
                    data, ctype, enc = body_of(spec)
                    self.send_response(200)
                    self.send_header("Content-Type", ctype)
                    if enc:
                        self.send_header("Content-Encoding", enc)
                    self.send_header("Content-Length", str(len(data)))
                    self.send_header("Connection", "close")
                    self.end_headers()
                    self.wfile.write(data)
                    return
            self.send_response(404)
            self.send_header("Content-Length", "0")
            self.send_header("Connection", "close")
            self.end_headers()

        do_GET = handle_any
        do_POST = handle_any
        do_PUT = handle_any

    srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    srv.daemon_threads = True
    state["port"] = srv.server_address[1]
    threading.Thread(target=srv.serve_forever, daemon=True).start()

    port = str(state["port"])
    for f in substs:
        s = open(f).read().replace("{PORT}", port)
        open(f, "w").write(s)
    env = dict(os.environ)
    for e in envs:
        k, _, v = e.partition("=")
        env[k] = v.replace("{PORT}", port)
    cmd = [c.replace("{PORT}", port) for c in cmd]
    p = subprocess.run(cmd, env=env, capture_output=True)
    sys.stdout.buffer.write(p.stdout)
    sys.stderr.buffer.write(p.stderr)
    srv.shutdown()
    return p.returncode


if __name__ == "__main__":
    sys.exit(main())
