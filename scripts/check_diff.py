#!/usr/bin/env python3
"""Selfhost Aşama 5.1a-2: `noxc check` (Zig) ↔ `noxc-nox check` (Nox: parser + modül yükleyici + tip denetleyici, köprüsüz) paritesi.

Her girdi dosyası iki ikiliyle aynı bayraklarla denetlenir; çıkış kodu, stdout ve stderr bayt-birebir karşılaştırılır. Getirme gerektiren projeler
(5.1a-3) atlanır ve sayılır. Korpus `loader_diff.py` ile aynıdır.
Kullanım: scripts/check_diff.py [--flags "<bayraklar>"] [-j N] [--limit N] [-v] [yol ...]     Son satır `VERDICT: …`.
"""
import argparse
import concurrent.futures
import os
import shlex
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import loader_diff  # noqa: E402

ROOT = loader_diff.ROOT
ZIG = os.path.join(ROOT, "zig-out/bin/noxc")
NOX = os.path.join(ROOT, "zig-out/bin/noxc-nox")


def one(path, env, flags):
    z = loader_diff.run([ZIG, "check"] + flags + [path], env, ROOT)
    n = loader_diff.run([NOX, "check"] + flags + [path], env, ROOT)
    if b"is not implemented yet (selfhost stage 5.1a-3)" in n[2]:
        return path, "skip-fetch", z, n
    return path, ("ok" if z == n else "diff"), z, n


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("paths", nargs="*")
    ap.add_argument("--flags", default="")
    ap.add_argument("-j", type=int, default=os.cpu_count() or 4)
    ap.add_argument("--limit", type=int, default=0)
    ap.add_argument("-v", "--verbose", action="store_true")
    ap.add_argument("--nox", default=None)
    a = ap.parse_args()
    global NOX
    if a.nox:
        NOX = a.nox
    flags = shlex.split(a.flags)
    files = a.paths or loader_diff.default_files()
    if a.limit:
        files = files[: a.limit]
    home = tempfile.mkdtemp(prefix="nox-checkdiff-")
    env = {k: os.environ[k] for k in ("PATH", "TMPDIR") if k in os.environ}
    env.update({"HOME": home, "NOX_HOME": os.path.join(ROOT, "tests/loader/home"), "NOX_RESOURCE_DIR": os.path.join(ROOT, "zig-out"), "LANG": "C"})
    counts = {"ok": 0, "diff": 0, "skip-fetch": 0}
    with concurrent.futures.ThreadPoolExecutor(max_workers=a.j) as ex:
        for path, st, z, n in ex.map(lambda f: one(f, env, flags), files):
            counts[st] += 1
            rel = os.path.relpath(path, ROOT)
            if st == "diff":
                print(f"FARK  {rel}: rc zig={z[0]} nox={n[0]}")
                for k, label in ((1, "stdout"), (2, "stderr")):
                    if z[k] != n[k]:
                        i, za, na = loader_diff.first_diff(z[k], n[k])
                        print(f"    {label} bayt {i}:\n      zig: {za!r}\n      nox: {na!r}")
            elif a.verbose:
                print(f"{st:10} {rel}")
    print(f"bayraklar={a.flags!r} ok={counts['ok']} fark={counts['diff']} atlanan(getirme)={counts['skip-fetch']} / {len(files)}")
    ok = counts["diff"] == 0 and counts["ok"] > 0
    print(f"VERDICT: {'PASS' if ok else 'FAIL'} (check_diff)")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
