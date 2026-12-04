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
  - Argümanlarda `{tmp}` geçici çalışma dizini, `{repo}` depo kökü ile değiştirilir.

Kullanım:
  scripts/cli_diff.py [--only <komut>[,<komut>]] [--ref BIN] [--new BIN] [--corpus DOSYA] [-v]
  scripts/cli_diff.py --selftest          (koşucunun kendisi: özdeşlik 0 fark, bozuk ikili fark yakalanır)
Çıkış: 0 fark yoksa, 1 fark/başarısızlık varsa. Son satır: `VERDICT: …`.
"""
import argparse
import hashlib
import os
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


class Case:
    def __init__(self, lineno, env, argv, nox_only=None, pty=False):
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
            if line.startswith("@pty"):
                use_pty = True
                line = line[len("@pty"):].strip()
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
            cases.append(Case(i, env, toks, nox_only, use_pty))
    return cases


def snapshot(d):
    out = {}
    for base, dirs, files in os.walk(d):
        dirs[:] = [x for x in dirs if x not in (".home",)]
        for fn in files:
            p = os.path.join(base, fn)
            rel = os.path.relpath(p, d)
            try:
                with open(p, "rb") as fh:
                    out[rel] = hashlib.sha256(fh.read()).hexdigest()
            except OSError:
                out[rel] = "?"
    return out


def run_with_pty_stderr(argv, cwd, env):
    """stdout boru, stderr sözde terminal (`isatty(2)` doğru): `printErr` renk yolu. Terminalin satır sonu çevirisi (`\\n`→`\\r\\n`) geri alınır."""
    import pty
    master, slave = pty.openpty()
    try:
        p = subprocess.Popen(argv, cwd=cwd, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=slave)
        os.close(slave)
        slave = -1
        chunks = []
        while True:
            try:
                b = os.read(master, 65536)
            except OSError:
                break
            if not b:
                break
            chunks.append(b)
        so = p.stdout.read()
        rc = p.wait(timeout=TIMEOUT_S)
        return rc, so, b"".join(chunks).replace(b"\r\n", b"\n")
    finally:
        if slave >= 0:
            os.close(slave)
        os.close(master)


def run_one(binary, case):
    tmp = tempfile.mkdtemp(prefix="nox-clidiff-")
    try:
        home = os.path.join(tmp, ".home")
        os.makedirs(home)
        env = {k: os.environ[k] for k in INHERIT if k in os.environ}
        env.update({"HOME": home, "NOX_HOME": os.path.join(home, ".nox"), "LANG": "C"})
        for k, v in case.env.items():
            env[k] = v.replace("{tmp}", tmp).replace("{repo}", ROOT)
        argv = [binary] + [a.replace("{tmp}", tmp).replace("{repo}", ROOT) for a in case.argv]
        try:
            if case.pty:
                rc, so, se = run_with_pty_stderr(argv, tmp, env)
            else:
                p = subprocess.run(argv, cwd=tmp, env=env, capture_output=True, timeout=TIMEOUT_S)
                rc, so, se = p.returncode, p.stdout, p.stderr
        except subprocess.TimeoutExpired:
            rc, so, se = "timeout", b"", b""
        files = snapshot(tmp)

        def norm(b):
            return b.replace(tmp.encode(), b"{tmp}").replace(os.path.realpath(tmp).encode(), b"{tmp}")

        return {"rc": rc, "stdout": norm(so), "stderr": norm(se), "files": files}
    finally:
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


def run_corpus(cases, ref_bin, new_bin, only, verbose, quiet=False):
    sel = [c for c in cases if not only or c.command() in only]
    fails = 0
    for c in sel:
        new = run_one(new_bin, c)
        if c.nox_only is not None:
            bad = check_nox_only(new, c.nox_only, verbose)
            if bad:
                fails += 1
                if not quiet:
                    print(f"FARK  L{c.lineno} [{c.label()}] (@nox-only): {'; '.join(bad)}")
            elif verbose:
                print(f"ok    L{c.lineno} [{c.label()}] (@nox-only)")
            continue
        ref = run_one(ref_bin, c)
        if ref["rc"] == "timeout" or new["rc"] == "timeout":
            fails += 1
            if not quiet:
                print(f"FARK  L{c.lineno} [{c.label()}]: zaman aşımı")
            continue
        d = compare(ref, new, c, verbose)
        if d:
            fails += 1
            if not quiet:
                print(f"FARK  L{c.lineno} [{c.label()}]: {','.join(d)}")
        elif verbose:
            print(f"ok    L{c.lineno} [{c.label()}]")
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
    n, f = run_corpus(cases, a.ref, a.new, only, a.verbose)
    if n == 0:
        print("VERDICT: FAIL (seçilen satır yok)")
        return 1
    print(f"VERDICT: {'PASS' if f == 0 else 'FAIL'} ({n} çağrı, {f} fark)")
    return 0 if f == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
