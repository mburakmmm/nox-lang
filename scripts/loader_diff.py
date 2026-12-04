#!/usr/bin/env python3
"""Selfhost Aşama 5.1a: Zig modül yükleyicisi (`noxc ast --full --resolved`) ↔ Nox modül yükleyicisi (`selfhost/loader.nox`, `zig-out/nightly/loader_dump`).

Her girdi dosyası iki yoldan birleştirilir (core.nox + içe aktarılan modüller + yeniden adlandırma + `__all__` + takma değişkenler); çıkış kodu, stdout (birleşik
modülün tam dökümü) ve stderr bayt-birebir karşılaştırılır. Kapsam dışı (sonraki dilim): kullanıcı dosyasında sözdizimi hatası (`syntax_report`, 5.1a-2) ve
paket getirme (`fetch`, Nox çıkış 3) — bunlar ATLANIR ve sayılır.

Korpus: varsayılan `tests/golden/**/*.nox`, `tests/fixtures/**/*.nox`, `stdlib/**/*.nox`, `examples/**/*.nox`, `selfhost/*.nox` + `tests/loader/` proje fikstürleri.
Kullanım: scripts/loader_diff.py [--build] [-j N] [--limit N] [-v] [yol ...]      Son satır `VERDICT: …`; çıkış 0 = fark yok.
"""
import argparse
import concurrent.futures
import glob
import os
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ZIG = os.path.join(ROOT, "zig-out/bin/noxc")
NOX = os.path.join(ROOT, "zig-out/nightly/loader_dump")
DEFAULT_GLOBS = ["tests/golden/**/*.nox", "tests/fixtures/**/*.nox", "stdlib/**/*.nox", "examples/**/*.nox", "selfhost/*.nox", "tests/loader/**/*.nox"]


def build():
    r = subprocess.run([ZIG, "build", "-o", NOX, "loader_dump.nox"], cwd=os.path.join(ROOT, "selfhost"), capture_output=True, text=True)
    if r.returncode != 0:
        print(r.stdout + r.stderr)
        raise SystemExit("VERDICT: FAIL (loader_dump derlenemedi)")


def run(argv, env, cwd):
    p = subprocess.run(argv, env=env, cwd=cwd, capture_output=True, timeout=300)
    return p.returncode, p.stdout, p.stderr


def one(path, env):
    cwd = ROOT
    z = run([ZIG, "ast", "--full", "--resolved", path], env, cwd)
    n = run([NOX, path], env, cwd)
    if n[0] == 2 and b"syntax error" in z[2]:
        return path, "skip-syntax", z, n
    if n[0] == 3:
        return path, "skip-fetch", z, n
    if z == n:
        return path, "ok", z, n
    return path, "diff", z, n


def first_diff(a, b):
    i = 0
    m = min(len(a), len(b))
    while i < m and a[i] == b[i]:
        i += 1
    lo = max(0, i - 200)
    return i, a[lo:i + 200], b[lo:i + 200]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("paths", nargs="*")
    ap.add_argument("--build", action="store_true")
    ap.add_argument("-j", type=int, default=os.cpu_count() or 4)
    ap.add_argument("--limit", type=int, default=0)
    ap.add_argument("-v", "--verbose", action="store_true")
    ap.add_argument("--nox", default=None, help="karşılaştırılacak Nox ikilisi (varsayılan zig-out/nightly/loader_dump; mutant turu)")
    a = ap.parse_args()
    global NOX
    if a.nox:
        NOX = a.nox
    if not a.nox and (a.build or not os.path.exists(NOX)):
        build()
    files = a.paths
    if not files:
        seen = set()
        for g in DEFAULT_GLOBS:
            for f in sorted(glob.glob(os.path.join(ROOT, g), recursive=True)):
                if f not in seen:
                    seen.add(f)
                    files.append(f)
    if a.limit:
        files = files[: a.limit]
    home = tempfile.mkdtemp(prefix="nox-loaderdiff-")
    env = {k: os.environ[k] for k in ("PATH", "TMPDIR") if k in os.environ}
    env.update({"HOME": home, "NOX_HOME": os.environ.get("LOADER_DIFF_NOX_HOME", os.path.join(ROOT, "tests/loader/home")), "NOX_RESOURCE_DIR": os.path.join(ROOT, "zig-out"), "LANG": "C"})
    counts = {"ok": 0, "diff": 0, "skip-syntax": 0, "skip-fetch": 0}
    with concurrent.futures.ThreadPoolExecutor(max_workers=a.j) as ex:
        for path, st, z, n in ex.map(lambda f: one(f, env), files):
            counts[st] += 1
            rel = os.path.relpath(path, ROOT)
            if st == "diff":
                print(f"FARK  {rel}: rc zig={z[0]} nox={n[0]}")
                for k, label in ((1, "stdout"), (2, "stderr")):
                    if z[k] != n[k]:
                        i, za, na = first_diff(z[k], n[k])
                        print(f"    {label} bayt {i}:\n      zig: {za!r}\n      nox: {na!r}")
            elif a.verbose:
                print(f"{st:11} {rel}")
    total = len(files)
    print(f"ok={counts['ok']} fark={counts['diff']} atlanan(sözdizimi)={counts['skip-syntax']} atlanan(getirme)={counts['skip-fetch']} / {total}")
    print(f"VERDICT: {'PASS' if counts['diff'] == 0 and counts['ok'] > 0 else 'FAIL'} (loader_diff)")
    return 0 if counts["diff"] == 0 and counts["ok"] > 0 else 1


if __name__ == "__main__":
    sys.exit(main())
