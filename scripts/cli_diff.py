#!/usr/bin/env python3
"""Selfhost Aşama 5: `noxc` (Zig, referans) ↔ `noxc-nox` (Nox sürücüsü) CLI davranış paritesi.

Her korpus satırı iki ikiliyle, her biri kendi boş geçici çalışma dizininde ve yalıtılmış ortamda (`HOME`/`NOX_HOME` geçici dizinde) çalıştırılır.
Karşılaştırılan: stdout, stderr, çıkış kodu ve çalışma dizininde oluşan/değişen dosyaların sha256'sı. Çıktıdaki geçici dizin yolu `{tmp}` ile normalleştirilir.

Korpus (`tests/cli/cli_corpus.txt`), satır başına bir çağrı:
    [AD=DEĞER ...] arg1 arg2 ...        # boşluklarla, shlex kuralları (tırnak/kaçış)
  - `#` ile başlayan satır yorumdur.
  - Satır `@nox-only rc=N [err~METİN] [out~METİN] ::` ile başlarsa çağrı yalnız `noxc-nox` ile çalışır ve bu beklentilere göre denetlenir
    (bilinçli farklar, matris §1: ör. `--frontend zig`). `METİN` tek kelime ya da tırnaklı olabilir.
  - Satır `@pty` ile başlarsa stderr bir sözde terminale bağlanır (renkli `printErr` yolu); ardından `@nox-only` gelebilir.
  - Satır başında `@tree=<depo-göreli-dizin>` dizini geçici çalışma dizinine kopyalar; `@gitrepo=<ad>:<dizin>[:<etiket>[:<dal>]]` (etiket `^` önekliyse açıklamalı; dal varsayılanı `main`) oradan sabit yazar/tarihli
    (deterministik SHA) bir git deposu kurar. Kopyalanan metinlerde `{tmp}` geçici dizinle değişir. İlerleme süreleri (`done (0.4s)`) ` done`a normalleşir.
  - Argümanlarda `{tmp}` geçici çalışma dizini, `{repo}` depo kökü ile değiştirilir.
  - `@fakereg=<depo-göreli JSON>` her ikili için ayrı, yerel bir sahte kayıt defteri HTTP sunucusu açar (`{port}` argüman/ortamda kapısıyla
    değişir; çıktı ve dosyalarda `127.0.0.1:{port}`e normalleşir). JSON: `{"YÖNTEM /yol": [{"status": N, "json": {...}} | {"raw": "..."}, ...]}`;
    yanıtta `"file": <depo-göreli yol>` ikili gövde, `"sha256_of": <yol>` `<hex>  <ad>` gövdesi, `"headers": {...}` ek başlık (`{port}` değişir; ör. `location`) verir;
    aynı yolun ardışık istekleri sıradaki yanıtı alır (sonuncusu tekrarlanır), bilinmeyen yol 404. Her istek (yöntem, yol, `authorization`,
    `content-type`, gövde) `{tmp}/fakereg.log`a yazılır: dosya anlık görüntüsüyle istek gövdeleri de karşılaştırılır.
  - Dosya anlık görüntüsü içerik özetine ek olarak izin bitlerini (`0o755`) de karşılaştırır; indirme özeti (`    386 B in 0.0s (27.5 MB/s)`) süresi normalleşir.
  - `@normhex` çıktı ve dosyalarda 32+ karakterlik küçük harf onaltılık dizileri `{hex}`e normalleştirir (rastgele anahtar üreten `sign keygen`).

Kullanım:
  scripts/cli_diff.py [--only <komut>[,<komut>]] [--ref BIN] [--new BIN] [--corpus DOSYA] [-v]
  scripts/cli_diff.py --selftest          (koşucunun kendisi: özdeşlik 0 fark, bozuk ikili fark yakalanır)
Çıkış: 0 fark yoksa, 1 fark/başarısızlık varsa. Son satır: `VERDICT: …`.
"""
import argparse
import hashlib
import os
import pickle
import threading
import concurrent.futures
import re
import shlex
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT_CORPUS = os.path.join(ROOT, "tests/cli/cli_corpus.txt")
DEFAULT_REF = os.path.join(ROOT, "zig-out/bin/noxc")
DEFAULT_NEW = os.path.join(ROOT, "zig-out/bin/noxc-nox")
TIMEOUT_S = 600
# Çocuğa geçen temel ortam: yalnız bunlar ebeveynden miras alınır (yerel ayar, renk ve kullanıcı dizini sızmasın).
INHERIT = ("PATH", "TMPDIR", "ZIG_GLOBAL_CACHE_DIR", "NOX_RESOURCE_DIR")
# Windows: süreç başlatma / geçici dizin için gereken sistem değişkenleri (yoksa `CreateProcess`/clang/lld bozulur).
IS_WINDOWS = os.name == "nt"
if IS_WINDOWS:
    INHERIT = INHERIT + ("SYSTEMROOT", "WINDIR", "TEMP", "TMP", "PATHEXT", "COMSPEC", "SYSTEMDRIVE", "USERPROFILE", "LOCALAPPDATA", "APPDATA", "PROGRAMDATA")


class Case:
    def __init__(self, lineno, env, argv, nox_only=None, pty=False, setup=None):
        self.setup = setup or []  # [("tree", src) | ("gitrepo", name, src, tag)]
        self.pty = pty  # stderr bir sözde terminale bağlı (renk/ilerleme yolu)
        self.lineno = lineno
        self.env = env
        self.argv = argv
        self.nox_only = nox_only  # None ya da {"rc": int, "err": [..], "out": [..]}

    def command(self):
        for a in self.argv:
            if not a.startswith("-"):
                return a
        return self.argv[0] if self.argv else "help"

    def label(self):
        e = " ".join(f"{k}={v}" for k, v in self.env.items())
        return (e + " " if e else "") + shlex.join(self.argv)


def parse_corpus(path):
    cases = []
    with open(path, encoding="utf-8") as f:
        for i, raw in enumerate(f, 1):
            line = raw.strip()
            if not line or line.startswith("#"):
                continue
            nox_only = None
            use_pty = False
            setup = []
            if line.startswith("@pty"):
                use_pty = True
                line = line[len("@pty"):].strip()
            while line.startswith("@tree=") or line.startswith("@gitrepo=") or line.startswith("@fakereg=") or line.startswith("@normhex"):
                tok, _, rest = line.partition(" ")
                if tok.startswith("@tree="):
                    setup.append(("tree", tok[len("@tree="):]))
                elif tok.startswith("@fakereg="):
                    setup.append(("fakereg", tok[len("@fakereg="):]))
                elif tok == "@normhex":
                    setup.append(("normhex",))
                else:
                    parts = tok[len("@gitrepo="):].split(":")
                    setup.append(("gitrepo", parts[0], parts[1], parts[2] if len(parts) > 2 else "", parts[3] if len(parts) > 3 else "main"))
                line = rest.strip()

            if line.startswith("@nox-only"):
                head, sep, tail = line.partition("::")
                if not sep:
                    raise SystemExit(f"{path}:{i}: '@nox-only' satırında '::' yok")
                nox_only = {"rc": None, "err": [], "out": []}
                for tok in shlex.split(head)[1:]:
                    if tok.startswith("rc="):
                        nox_only["rc"] = int(tok[3:])
                    elif tok.startswith("err~"):
                        nox_only["err"].append(tok[4:])
                    elif tok.startswith("out~"):
                        nox_only["out"].append(tok[4:])
                    else:
                        raise SystemExit(f"{path}:{i}: bilinmeyen beklenti '{tok}'")
                if nox_only["rc"] is None:
                    raise SystemExit(f"{path}:{i}: '@nox-only' için rc=N gerekli")
                line = tail.strip()
            toks = shlex.split(line)
            env = {}
            while toks and "=" in toks[0] and not toks[0].startswith("-") and toks[0].split("=", 1)[0].isupper():
                k, v = toks.pop(0).split("=", 1)
                env[k] = v
            cases.append(Case(i, env, toks, nox_only, use_pty, setup))
    return cases


INSTALLED_AT_RE = re.compile(rb'"installed_at": "\d+"')


def normalize_pe_debug_dir(b, pe):
    """PE hata ayıklama dizini (`-g`): lld, CodeView `RSDS` kaydına içerik özetinden bir GUID yazar; özet DWARF'taki kaynak yolunu (geçici dizin) kapsar.
    Kayıtların zaman damgası ve GUID'i sıfırlanır; yolun kendisi metin normalleştirmesiyle (`{tmp}`) karşılaştırılır."""
    if pe + 26 > len(b):
        return
    opt = pe + 24
    nsec = int.from_bytes(b[pe + 6:pe + 8], "little")
    opt_size = int.from_bytes(b[pe + 20:pe + 22], "little")
    magic = int.from_bytes(b[opt:opt + 2], "little")
    dd = opt + (112 if magic == 0x20B else 96) + 6 * 8  # veri dizini 6 = IMAGE_DIRECTORY_ENTRY_DEBUG
    if dd + 8 > opt + opt_size:
        return
    rva = int.from_bytes(b[dd:dd + 4], "little")
    size = int.from_bytes(b[dd + 4:dd + 8], "little")
    if rva == 0 or size == 0:
        return
    sec = opt + opt_size
    off = None
    for i in range(nsec):
        s = sec + 40 * i
        va = int.from_bytes(b[s + 12:s + 16], "little")
        vsz = max(int.from_bytes(b[s + 8:s + 12], "little"), int.from_bytes(b[s + 16:s + 20], "little"))
        if va <= rva < va + vsz:
            off = int.from_bytes(b[s + 20:s + 24], "little") + (rva - va)
            break
    if off is None:
        return
    for e in range(off, min(off + size, len(b) - 27), 28):
        b[e + 4:e + 8] = b"\0\0\0\0"  # TimeDateStamp
        raw = int.from_bytes(b[e + 24:e + 28], "little")
        if int.from_bytes(b[e + 12:e + 16], "little") == 2 and raw + 20 <= len(b) and b[raw:raw + 4] == b"RSDS":
            b[raw + 4:raw + 20] = b"\0" * 16  # CodeView GUID


def normalize_artifact(data):
    """Derleme çıktısında çalışma dizinine bağlı, anlamsız baytları sıfırlar: `ar` üye başlıklarının zaman damgası/uid/gid (libtool/ar), Mach-O `LC_UUID`
    ve `LC_CODE_SIGNATURE` bölgesi (yol içeren dylib'de içerik özeti; geçici dizin adı her koşuda farklıdır). Geri kalan her bayt karşılaştırılır."""
    if data.startswith(b"!<arch>\n"):
        b = bytearray(data)
        off = 8
        while off + 60 <= len(b):
            size_txt = bytes(b[off + 48:off + 58]).strip()
            if not size_txt.isdigit():
                break
            b[off + 16:off + 40] = b"0".ljust(24)  # mtime(12) + uid(6) + gid(6)
            size = int(size_txt)
            nxt = off + 60 + size + (size & 1)
            body = bytes(b[off + 60:off + 60 + size])
            b[off + 60:off + 60 + size] = normalize_artifact(body) if body.startswith(b"\xcf\xfa\xed\xfe") else body
            off = nxt
        return bytes(b)
    if data[:2] == b"MZ" and len(data) >= 0x40:
        # PE/COFF (Windows `.exe`/`.dll`): lld, COFF dosya başlığının `TimeDateStamp` alanına bağlama anını yazar (iki derleme arasında saniye farkı).
        b = bytearray(data)
        pe = int.from_bytes(b[0x3C:0x40], "little")
        if pe + 12 <= len(b) and b[pe:pe + 4] == b"PE\0\0":
            b[pe + 8:pe + 12] = b"\0\0\0\0"
            normalize_pe_debug_dir(b, pe)
        return bytes(b)
    if data[:4] == b"\xcf\xfa\xed\xfe" and len(data) >= 32:
        b = bytearray(data)
        ncmds = int.from_bytes(b[16:20], "little")
        off = 32
        for _ in range(ncmds):
            if off + 8 > len(b):
                break
            cmd = int.from_bytes(b[off:off + 4], "little")
            size = int.from_bytes(b[off + 4:off + 8], "little")
            if cmd == 0x1B:  # LC_UUID
                b[off + 8:off + 24] = bytes(16)
            elif cmd == 0x1D:  # LC_CODE_SIGNATURE
                doff = int.from_bytes(b[off + 8:off + 12], "little")
                dsz = int.from_bytes(b[off + 12:off + 16], "little")
                b[doff:doff + dsz] = bytes(dsz)
            if size <= 0:
                break
            off += size
        return bytes(b)
    if data[:4] == b"\x7fELF" and len(data) >= 64 and data[4] == 2 and data[5] == 1 and int.from_bytes(data[16:18], "little") in (2, 3):
        return normalize_elf_exec(data)
    if data.startswith(b'.file "'):
        # v2.3.0: Nox sürücüsü QBE `.s` dosyasının başına sabit `.file "<ad>"` yazar (v2.2.219, ELF yeniden üretilebilirliği); donmuş Zig sürücüsü yazmaz.
        nl = data.find(b"\n")
        if nl > 0:
            return data[nl + 1:]
    # `installed.json`daki kurulum zamanı (saniye) koşuya bağlıdır.
    return INSTALLED_AT_RE.sub(b'"installed_at": "0"', data)


def normalize_elf_exec(data):
    """v2.3.0: ELF64 yürütülebilir/paylaşımlı nesne → yüklenen içerik: ELF başlığı (bölüm tablosu alanları sıfırlanmış) + program başlıkları + her
    `PT_LOAD` bölütünün dosya baytları. Yüklenmeyen `.symtab`/`.strtab` dışarıda kalır: Zig sürücüsünün QBE yolunda `cc x.s` geçici nesneyi rastgele
    `/tmp/ccXXXXXX.o` adıyla derler ve bu ad STT_FILE sembolü olarak ikiliye girer (her koşuda farklı); Nox sürücüsü sabit `.file` yazar. Çalışan kod ve
    veri (bütün yüklenen baytlar) birebir karşılaştırılmaya devam eder."""
    data = bytearray(data)
    data[0x28:0x30] = bytes(8)  # e_shoff (ilk PT_LOAD dosya başını da kapsar: başlık kopyası orada da sıfırlanır)
    data[0x3A:0x40] = bytes(6)  # e_shentsize, e_shnum, e_shstrndx
    hdr = bytes(data[:64])
    phoff = int.from_bytes(data[0x20:0x28], "little")
    phentsize = int.from_bytes(data[0x36:0x38], "little")
    phnum = int.from_bytes(data[0x38:0x3A], "little")
    # `NT_GNU_BUILD_ID` özeti bağlayıcının tüm dosya (sembol tablosu dahil) üzerinden hesapladığı bir karmadır: tanımlayıcısı sıfırlanır.
    for i in range(phnum):
        ph = data[phoff + i * phentsize:phoff + (i + 1) * phentsize]
        if len(ph) >= 56 and int.from_bytes(ph[0:4], "little") == 4:  # PT_NOTE
            p = int.from_bytes(ph[8:16], "little")
            end = p + int.from_bytes(ph[32:40], "little")
            while p + 12 <= end:
                namesz = int.from_bytes(data[p:p + 4], "little")
                descsz = int.from_bytes(data[p + 4:p + 8], "little")
                ntype = int.from_bytes(data[p + 8:p + 12], "little")
                desc = p + 12 + ((namesz + 3) & ~3)
                if ntype == 3 and data[p + 12:p + 12 + namesz].rstrip(b"\0") == b"GNU":
                    data[desc:desc + descsz] = bytes(descsz)
                p = desc + ((descsz + 3) & ~3)
    out = [hdr]
    for i in range(phnum):
        ph = bytes(data[phoff + i * phentsize:phoff + (i + 1) * phentsize])
        if len(ph) < 56:
            return bytes(data)
        out.append(ph)
        if int.from_bytes(ph[0:4], "little") == 1:  # PT_LOAD
            off = int.from_bytes(ph[8:16], "little")
            filesz = int.from_bytes(ph[32:40], "little")
            out.append(bytes(data[off:off + filesz]))
    return b"".join(out)


def cache_rel(path):
    """Zig `sanitizeRepoForCachePath` (`compiler/pkg/fetch.zig`): baştaki `/`ler atılır, `[A-Za-z0-9._/-]` dışı her bayt `_` olur
    (Windows'ta `C:\\...` → `C__...`). POSIX geçici dizin adlarında bu bir kimlik dönüşümüdür."""
    return re.sub(r"[^A-Za-z0-9._/-]", "_", path.lstrip("/"))


def snapshot(d, tmp=None, norm=None):
    out = {}
    for base, dirs, files in os.walk(d):
        dirs[:] = [x for x in dirs if x not in (".home", ".git")]
        for fn in files:
            p = os.path.join(base, fn)
            rel = os.path.relpath(p, d)
            if tmp:
                # Paket önbelleği yolu (`pkg/mod/<temiz repo>/...`) geçici dizinin adını içerir.
                for t in (os.path.realpath(tmp), tmp):
                    rel = rel.replace(cache_rel(t), "{tmp}")
            try:
                with open(p, "rb") as fh:
                    data = normalize_artifact(fh.read())
                if tmp:
                    for t in (tmp, os.path.realpath(tmp)):
                        data = data.replace(t.encode(), b"{tmp}")
                        if "\\" in t:
                            # Windows: JSON dosyalarında (`nox.json`, `installed.json`) yol `\\` kaçışlıdır.
                            data = data.replace(t.replace("\\", "\\\\").encode(), b"{tmp}")
                if norm:
                    data = norm(data)
                out[rel] = hashlib.sha256(data).hexdigest() + " " + oct(os.stat(p).st_mode & 0o777)
            except OSError:
                out[rel] = "?"
    return out


def run_plain(argv, cwd, env):
    """`subprocess.run(..., timeout=TIMEOUT_S)` eşdeğeri. Windows'ta zaman aşımında tüm süreç ağacı (`taskkill /T`) öldürülür; torun süreç
    (ör. `build-script.exe`) yine de boruları açık tutarsa en fazla 10 sn daha beklenir ve satır zaman aşımı sayılır (koşu kilitlenmez)."""
    p = subprocess.Popen(argv, cwd=cwd, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    try:
        so, se = p.communicate(timeout=TIMEOUT_S)
    except subprocess.TimeoutExpired:
        if IS_WINDOWS:
            subprocess.run(["taskkill", "/F", "/T", "/PID", str(p.pid)], capture_output=True)
        p.kill()
        try:
            p.communicate(timeout=10)
        except subprocess.TimeoutExpired:
            # Ağaç öldürülemediyse (yetim torun boruyu tutuyor) bekleme: satır zaman aşımı olarak raporlanır.
            pass
        raise subprocess.TimeoutExpired(argv, TIMEOUT_S)
    return p.returncode, so, se


def run_with_pty_stderr(argv, cwd, env):
    """stdout boru, stderr sözde terminal (`isatty(2)` doğru): `printErr` renk yolu. Terminalin satır sonu çevirisi (`\\n`→`\\r\\n`) geri alınır.
    macOS'ta yan uç kapanınca okunmamış veri düşebildiğinden (paralel koşuda gözlendi) yan uç süreç bitene dek ebeveynde açık tutulur; ana uç çocuk
    çalışırken `select` ile okunur ve sonunda boşaltılır."""
    import pty
    import select
    master, slave = pty.openpty()
    chunks = []
    try:
        p = subprocess.Popen(argv, cwd=cwd, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=slave)
        out_box = []
        th = threading.Thread(target=lambda: out_box.append(p.stdout.read()))
        th.start()
        while True:
            r, _, _ = select.select([master], [], [], 0.02)
            if r:
                chunks.append(os.read(master, 65536))
                continue
            if p.poll() is not None:
                while select.select([master], [], [], 0.05)[0]:
                    chunks.append(os.read(master, 65536))
                break
        th.join()
        rc = p.wait(timeout=TIMEOUT_S)
        return rc, (out_box[0] if out_box else b""), b"".join(chunks).replace(b"\r\n", b"\n")
    finally:
        os.close(slave)
        os.close(master)


GIT_FIXED = {"GIT_AUTHOR_NAME": "nox", "GIT_AUTHOR_EMAIL": "nox@example.invalid", "GIT_COMMITTER_NAME": "nox", "GIT_COMMITTER_EMAIL": "nox@example.invalid",
             "GIT_AUTHOR_DATE": "2026-01-01T00:00:00+0000", "GIT_COMMITTER_DATE": "2026-01-01T00:00:00+0000", "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null"}


def copy_tree(src, dst, tmp, port=None):
    """`src` içeriğini `dst`ye kopyalar; metin dosyalarında `{tmp}` geçici dizinle (`@fakereg` varsa `{port}` sunucu kapısıyla) değiştirilir."""
    for base, dirs, files in os.walk(src):
        # `@tmp@` yol bileşeni geçici dizinin (baştaki `/` olmadan) yoluna açılır (`pkg/mod/<temiz repo>` önbellek fikstürleri).
        rel = os.path.relpath(base, src).replace("@tmp@", cache_rel(tmp))
        os.makedirs(os.path.join(dst, rel), exist_ok=True)
        for fn in files:
            with open(os.path.join(base, fn), "rb") as fh:
                data = fh.read()
            with open(os.path.join(dst, rel, fn), "wb") as fh:
                data = data.replace(b"{tmp}", tmp.encode())
                fh.write(data.replace(b"{port}", str(port).encode()) if port else data)


def start_fakereg(spec, tmp):
    """`@fakereg` sunucusu (bkz. modül notu); `(sunucu, port)` döner."""
    import http.server
    import json
    with open(os.path.join(ROOT, spec), encoding="utf-8") as fh:
        routes = json.load(fh)
    counters = {}
    lock = threading.Lock()
    log_path = os.path.join(tmp, "fakereg.log")

    class Handler(http.server.BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, *args):
            pass

        def handle_any(self):
            n = int(self.headers.get("content-length") or 0)
            body = self.rfile.read(n) if n else b""
            key = f"{self.command} {self.path}"
            extra = []
            with lock:
                i = counters.get(key, 0)
                counters[key] = i + 1
                with open(log_path, "ab") as fh:
                    fh.write(f"{key} auth={self.headers.get('authorization', '')} ct={self.headers.get('content-type', '')}\n".encode() + body + b"\n")
            seq = routes.get(key)
            if not seq:
                status, out = 404, b'{"ok": false, "error": "no route"}'
            else:
                r = seq[min(i, len(seq) - 1)]
                status = r.get("status", 200)
                if "file" in r:
                    with open(os.path.join(ROOT, r["file"]), "rb") as fh:
                        out = fh.read()
                elif "sha256_of" in r:
                    with open(os.path.join(ROOT, r["sha256_of"]), "rb") as fh:
                        out = (hashlib.sha256(fh.read()).hexdigest() + "  " + os.path.basename(r["sha256_of"]) + "\n").encode()
                elif "raw" in r:
                    out = r["raw"].encode()
                else:
                    out = json.dumps(r.get("json", {})).encode()
                for hk, hv in r.get("headers", {}).items():
                    extra.append((hk, hv.replace("{port}", str(port_box[0]))))
            self.send_response(status)
            self.send_header("content-type", "application/octet-stream" if seq and ("file" in r) else "application/json")
            for hk, hv in extra:
                self.send_header(hk, hv)
            self.send_header("content-length", str(len(out)))
            self.end_headers()
            self.wfile.write(out)

        do_GET = handle_any
        do_POST = handle_any

    port_box = [0]
    class Server(http.server.ThreadingHTTPServer):
        def handle_error(self, request, client_address):
            pass  # istemcinin erken kapattığı bağlantılar (yönlendirme yanıtları) gürültü değildir

    srv = Server(("127.0.0.1", 0), Handler)
    port_box[0] = srv.server_address[1]
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    return srv, srv.server_address[1]


HEX_RE = re.compile(rb"[0-9a-f]{32,}")


def windows_skip_reason(case):
    """Windows'ta koşulamayan satırın nedeni ("" = koşulur). Bunlar macOS/Linux kapısında aynen koşar:
    `pty` (sözde terminal yok) ve `git` yoksa git deposu fikstürleri."""
    if not IS_WINDOWS:
        return ""
    if case.pty:
        return "pty"
    for st in case.setup:
        if st[0] not in ("tree", "fakereg", "normhex") and shutil.which("git") is None:
            return "git yok"
    return ""


# Windows'ta Zig std (0.16) bazı hataları yanlış adlandırır; macOS/Linux'ta aynı Zig yolu doğru adı verir. Nox (noxc-nox) her platformda doğru
# adı verir (kullanıcı kararı, 2026-12-08: Nox doğru kalır, Zig emekliye ayrılıyor). Yalnız referansın stderr'inde, parantezli hata adı olarak
# ve yalnız Windows'ta eşlenir: kapalı porta bağlanma `Unexpected` → `ConnectionRefused`, `ftp://` dizin yolu `BadPathName` → `FileNotFound`.
WINDOWS_ZIG_ERROR_NAMES = ((b"(Unexpected)", b"(ConnectionRefused)"), (b"(BadPathName)", b"(FileNotFound)"))


def windows_error_name_equiv(stderr):
    if not IS_WINDOWS or not isinstance(stderr, bytes):
        return None
    for zig_name, nox_name in WINDOWS_ZIG_ERROR_NAMES:
        stderr = stderr.replace(zig_name, nox_name)
    return stderr


def apply_setup(case, tmp, port=None):
    for st in case.setup:
        if st[0] in ("fakereg", "normhex"):
            continue
        if st[0] == "tree":
            copy_tree(os.path.join(ROOT, st[1]), tmp, tmp, port)
        else:
            _, name, src, tag, branch = st
            d = os.path.join(tmp, name)
            copy_tree(os.path.join(ROOT, src), d, tmp)
            genv = dict(os.environ)
            genv.update(GIT_FIXED)
            for argv in (["git", "init", "-q", "-b", branch], ["git", "add", "-A"], ["git", "commit", "-q", "-m", "fixture"]):
                subprocess.run(argv, cwd=d, env=genv, check=True, capture_output=True)
            if tag.startswith("^"):  # açıklamalı etiket
                subprocess.run(["git", "tag", "-a", "-m", "fixture", tag[1:]], cwd=d, env=genv, check=True, capture_output=True)
            elif tag:
                subprocess.run(["git", "tag", tag], cwd=d, env=genv, check=True, capture_output=True)


# İlerleme satırlarının süresi (`done (0.4s)`) zamanlamaya bağlıdır: karşılaştırmadan önce ` done` olarak normalleştirilir (100 ms eşiği dahil).
DURATION_RE = re.compile(rb" done \((?:\d+\.\d+s|\d+m \d\ds)\)")
# `noxc install` derleme süresi (`==> Built foo in 1.2s`).
BUILT_RE = re.compile(rb"(==> Built \S+ in )(?:\d+\.\d+s|\d+m \d\ds|\d+ms|\d+s)")
# `run` önbellek girdisinin adı derleyici ikilisinin damgasını içerir (iki ikilide doğası gereği farklı): `cache/run/obj/{hex}`.
RUNCACHE_RE = re.compile(rb"cache/run/obj/[0-9a-f]{16}")
# İndirme özeti (`    386 B in 0.0s (27.5 MB/s)`, `noxc upgrade`): süre ve hız zamanlamaya bağlıdır.
DLRATE_RE = re.compile(rb"(\n    [0-9.]+ [KMG]?i?B in )[^\n]*")


def run_one(binary, case):
    tmp = tempfile.mkdtemp(prefix="nox-clidiff-")
    try:
        srv, port = None, None
        for st in case.setup:
            if st[0] == "fakereg":
                srv, port = start_fakereg(st[1], tmp)
        apply_setup(case, tmp, port)
        normhex = any(st[0] == "normhex" for st in case.setup)

        def subst(v):
            v = v.replace("{tmp}", tmp).replace("{repo}", ROOT)
            return v.replace("{port}", str(port)) if port else v

        def norm_data(b):
            if port:
                b = b.replace(f"127.0.0.1:{port}".encode(), b"127.0.0.1:{port}")
            return HEX_RE.sub(b"{hex}", b) if normhex else b

        home = os.path.join(tmp, ".home")
        os.makedirs(home)
        env = {k: os.environ[k] for k in INHERIT if k in os.environ}
        # Kod üreteci darboğaz planı (karar b): Nox'a özgü kod üreteci iyileştirmeleri kapalı — derlenen ikililer Zig ile sha256-aynı kalır
        # (Zig `noxc` bu değişkeni okumaz). İyileştirmelerin davranış kapısı `cg_e2e.py`dir.
        env.update({"HOME": home, "NOX_HOME": os.path.join(home, ".nox"), "LANG": "C", "NOX_CG_PARITY": "1"})
        for k, v in case.env.items():
            env[k] = subst(v)
        argv = [binary] + [subst(a) for a in case.argv]
        try:
            if case.pty:
                rc, so, se = run_with_pty_stderr(argv, tmp, env)
            else:
                rc, so, se = run_plain(argv, tmp, env)
        except subprocess.TimeoutExpired:
            rc, so, se = "timeout", b"", b""
        if srv:
            srv.shutdown()
            srv.server_close()
        files = snapshot(tmp, tmp, norm_data)

        def norm(b):
            b = RUNCACHE_RE.sub(b"cache/run/obj/{hex}", BUILT_RE.sub(rb"\1{dur}", DLRATE_RE.sub(rb"\1{dur}", DURATION_RE.sub(b" done", b))))
            for t in (tmp, os.path.realpath(tmp)):
                b = b.replace(t.encode(), b"{tmp}")
                if "\\" in t:
                    # Windows: JSON çıktısında (`expand --json`) yol `\\` kaçışlıdır.
                    b = b.replace(t.replace("\\", "\\\\").encode(), b"{tmp}")
            return norm_data(b)

        return {"rc": rc, "stdout": norm(so), "stderr": norm(se), "files": files}
    finally:
        # Tanılama: `CLI_DIFF_KEEP=1` geçici dizinleri silmez (yol stderr'e basılır).
        if os.environ.get("CLI_DIFF_KEEP"):
            sys.stderr.write(f"kept: {binary} {case.lineno} {tmp}\n")
        else:
            shutil.rmtree(tmp, ignore_errors=True)


def show(b, limit=600):
    s = b.decode("utf-8", "replace")
    return s if len(s) <= limit else s[:limit] + f"… (+{len(s) - limit})"


def compare(ref, new, case, verbose):
    diffs = []
    for key in ("rc", "stdout", "stderr", "files"):
        if ref[key] != new[key]:
            diffs.append(key)
    if diffs and verbose:
        for key in diffs:
            r, n = ref[key], new[key]
            if isinstance(r, bytes):
                print(f"    {key}: ref={show(r)!r}\n    {' ' * len(key)}  new={show(n)!r}")
            else:
                print(f"    {key}: ref={r!r} new={n!r}")
    return diffs


def check_nox_only(new, exp, verbose):
    bad = []
    if new["rc"] != exp["rc"]:
        bad.append(f"rc={new['rc']} (beklenen {exp['rc']})")
    se = new["stderr"].decode("utf-8", "replace")
    so = new["stdout"].decode("utf-8", "replace")
    for t in exp["err"]:
        if t not in se:
            bad.append(f"stderr '{t}' içermiyor")
    for t in exp["out"]:
        if t not in so:
            bad.append(f"stdout '{t}' içermiyor")
    if bad and verbose:
        print(f"    stderr={show(new['stderr'])!r}")
    return bad


def load_ref_cache(path, cases, ref_bin, jobs):
    """Referans (`noxc`) sonuçları mutantlar arasında değişmez: bir kez hesaplanıp `path`e yazılır, sonraki çağrılar dosyadan okur."""
    if path and os.path.exists(path):
        with open(path, "rb") as fh:
            return pickle.load(fh)
    plain = [c for c in cases if c.nox_only is None and not windows_skip_reason(c)]
    with concurrent.futures.ThreadPoolExecutor(max_workers=jobs) as ex:
        res = dict(zip([c.lineno for c in plain], ex.map(lambda c: run_one(ref_bin, c), plain)))
    if path:
        with open(path, "wb") as fh:
            pickle.dump(res, fh)
    return res


def eval_case(c, ref_bin, new_bin, ref_cache, verbose):
    """Bir satırı değerlendirir: (fark var mı, basılacak satırlar)."""
    out = []
    why = windows_skip_reason(c)
    if why:
        return False, ([f"atla  L{c.lineno} [{c.label()}] (Windows: {why})"] if verbose else [])
    new = run_one(new_bin, c)
    if c.nox_only is not None:
        bad = check_nox_only(new, c.nox_only, False)
        if bad:
            return True, [f"FARK  L{c.lineno} [{c.label()}] (@nox-only): {'; '.join(bad)}"]
        return False, ([f"ok    L{c.lineno} [{c.label()}] (@nox-only)"] if verbose else [])
    ref = ref_cache[c.lineno] if ref_cache is not None and c.lineno in ref_cache else run_one(ref_bin, c)
    if ref["rc"] == "timeout" or new["rc"] == "timeout":
        return True, [f"FARK  L{c.lineno} [{c.label()}]: zaman aşımı"]
    d = [k for k in ("rc", "stdout", "stderr", "files") if ref[k] != new[k]]
    if d == ["stderr"] and windows_error_name_equiv(ref["stderr"]) == new["stderr"]:
        return False, ([f"ok    L{c.lineno} [{c.label()}] (Windows: Zig std hata adı eşdeğerliği)"] if verbose else [])
    if d:
        out.append(f"FARK  L{c.lineno} [{c.label()}]: {','.join(d)}")
        if verbose:
            for key in d:
                r, n = ref[key], new[key]
                if isinstance(r, bytes):
                    out.append(f"    {key}: ref={show(r)!r}\n    {' ' * len(key)}  new={show(n)!r}")
                else:
                    out.append(f"    {key}: ref={r!r} new={n!r}")
        return True, out
    return False, ([f"ok    L{c.lineno} [{c.label()}]"] if verbose else [])


# Paralel (`jobs`); `fail_fast`: ilk farkta kalan satırlar başlatılmaz (mutant turu). Çıktı satır sırasıyla basılır.
# `prefer`: bu komutların satırları önce başlatılır (mutant turu: mutasyonun dokunduğu komut ilk farkı erken verir; `file` = tekil dosya biçimi).
def run_corpus(cases, ref_bin, new_bin, only, verbose, quiet=False, jobs=1, fail_fast=False, ref_cache=None, prefer=None):
    sel = [c for c in cases if not only or c.command() in only]
    if prefer:
        def hot(c):
            cmd = c.command()
            return cmd in prefer or ("file" in prefer and cmd.endswith(".nox"))
        sel = [c for c in sel if hot(c)] + [c for c in sel if not hot(c)]
    results = {}
    stop = threading.Event()

    def task(c):
        if stop.is_set():
            return None
        r = eval_case(c, ref_bin, new_bin, ref_cache, verbose)
        if r[0] and fail_fast:
            stop.set()
        return r

    with concurrent.futures.ThreadPoolExecutor(max_workers=max(1, jobs)) as ex:
        for c, r in zip(sel, ex.map(task, sel)):
            results[c.lineno] = r
    fails = 0
    for c in sel:
        r = results.get(c.lineno)
        if r is None:
            continue
        if r[0]:
            fails += 1
        if not quiet:
            for line in r[1]:
                print(line)
    return len(sel), fails


def selftest(cases, ref_bin):
    # 1) Özdeşlik: referans kendisiyle 0 fark (koşucu belirleyici mi; geçici yol normalleştirmesi çalışıyor mu).
    plain = [c for c in cases if c.nox_only is None]
    n, f = run_corpus(plain, ref_bin, ref_bin, None, False)
    if f:
        print(f"selftest: özdeşlik koşusunda {f} fark (koşucu belirleyici değil)")
        return False
    # 2) Bozuk ikili (stderr'e bir satır ekleyen sarmalayıcı) her satırda fark olarak yakalanmalı.
    d = tempfile.mkdtemp(prefix="nox-clidiff-st-")
    try:
        wrap = os.path.join(d, "noxc-bozuk")
        with open(wrap, "w") as fh:
            fh.write(f'#!/bin/sh\n"{ref_bin}" "$@"\nrc=$?\necho bozuk >&2\nexit $rc\n')
        os.chmod(wrap, 0o755)
        n2, f2 = run_corpus(plain, ref_bin, wrap, None, False, quiet=True)
    finally:
        shutil.rmtree(d, ignore_errors=True)
    if f2 != n2:
        print(f"selftest: bozuk ikili {n2} satırın yalnız {f2} tanesinde yakalandı")
        return False
    print(f"selftest: özdeşlik {n} satır 0 fark; bozuk ikili {n2}/{n2} yakalandı")
    return True


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--only", default="", help="virgülle ayrılmış komut adları (ilk tire-sız argüman)")
    ap.add_argument("--ref", default=DEFAULT_REF)
    ap.add_argument("--new", default=DEFAULT_NEW)
    ap.add_argument("--corpus", default=DEFAULT_CORPUS)
    ap.add_argument("--selftest", action="store_true")
    ap.add_argument("-v", "--verbose", action="store_true")
    ap.add_argument("-j", type=int, default=os.cpu_count() or 4, help="paralel çağrı sayısı")
    ap.add_argument("--fail-fast", action="store_true", help="ilk farkta dur (mutant turu)")
    ap.add_argument("--prefer", default="", help="önce başlatılacak komutlar (virgüllü; `file` = tekil dosya biçimi)")
    ap.add_argument("--ref-cache", default="", help="referans sonuçları önbelleği (yoksa yazılır, varsa okunur)")
    a = ap.parse_args()
    cases = parse_corpus(a.corpus)
    for b in ([a.ref] if a.selftest else [a.ref, a.new]):
        if not os.access(b, os.X_OK):
            print(f"VERDICT: FAIL (ikili yok: {b}; `zig build nightly` gerekir)")
            return 1
    if a.selftest:
        ok = selftest(cases, a.ref)
        print("VERDICT: " + ("PASS" if ok else "FAIL") + " (cli_diff selftest)")
        return 0 if ok else 1
    only = set(x for x in a.only.split(",") if x)
    ref_cache = load_ref_cache(a.ref_cache, cases, a.ref, a.j) if a.ref_cache else None
    n, f = run_corpus(cases, a.ref, a.new, only, a.verbose, jobs=a.j, fail_fast=a.fail_fast, ref_cache=ref_cache, prefer=set(x for x in a.prefer.split(",") if x))
    if n == 0:
        print("VERDICT: FAIL (seçilen satır yok)")
        return 1
    skipped = sum(1 for c in cases if windows_skip_reason(c) and (not only or c.command() in only))
    extra = f", {skipped} satır Windows'ta atlandı" if skipped else ""
    print(f"VERDICT: {'PASS' if f == 0 else 'FAIL'} ({n} çağrı, {f} fark{extra})")
    return 0 if f == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
