#!/usr/bin/env python3
"""Selfhost Aşama 5.1a-2: `noxc check` (Zig) ↔ `noxc-nox check` (Nox: parser + modül yükleyici + tip denetleyici, köprüsüz) paritesi.

Her girdi dosyası iki ikiliyle aynı bayraklarla denetlenir; çıkış kodu, stdout ve stderr bayt-birebir karşılaştırılır. Korpus `loader_diff.py` ile aynıdır.
Kullanım: scripts/check_diff.py [--flags "<bayraklar>"] [-j N] [--limit N] [-v] [yol ...]     Son satır `VERDICT: …`.
"""
import argparse
import concurrent.futures
import os
import pickle
import threading
import shlex
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import loader_diff  # noqa: E402

ROOT = loader_diff.ROOT
ZIG = os.path.join(ROOT, "zig-out/bin/noxc")
NOX = os.path.join(ROOT, "zig-out/bin/noxc-nox")


def one(path, env, flags, ref_cache=None, stop=None):
    if stop is not None and stop.is_set():
        return path, "skip", None, None
    z = ref_cache[path] if ref_cache is not None and path in ref_cache else loader_diff.run([ZIG, "check"] + flags + [path], env, ROOT)
    n = loader_diff.run([NOX, "check"] + flags + [path], env, ROOT)
    st = "ok" if z == n else "diff"
    if st == "diff" and stop is not None:
        stop.set()
    return path, st, z, n


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("paths", nargs="*")
    ap.add_argument("--flags", default="")
    ap.add_argument("-j", type=int, default=os.cpu_count() or 4)
    ap.add_argument("--limit", type=int, default=0)
    ap.add_argument("-v", "--verbose", action="store_true")
    ap.add_argument("--nox", default=None)
    ap.add_argument("--fail-fast", action="store_true", help="ilk farkta dur (mutant turu)")
    ap.add_argument("--ref-cache", default="", help="Zig sonuçları önbelleği (bayrak kümesine özgü dosya; yoksa yazılır)")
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
    ref_cache = None
    if a.ref_cache:
        if os.path.exists(a.ref_cache):
            with open(a.ref_cache, "rb") as fh:
                ref_cache = pickle.load(fh)
        else:
            with concurrent.futures.ThreadPoolExecutor(max_workers=a.j) as ex:
                ref_cache = dict(zip(files, ex.map(lambda f: loader_diff.run([ZIG, "check"] + flags + [f], env, ROOT), files)))
            with open(a.ref_cache, "wb") as fh:
                pickle.dump(ref_cache, fh)
    stop = threading.Event() if a.fail_fast else None
    counts = {"ok": 0, "diff": 0, "skip": 0}
    with concurrent.futures.ThreadPoolExecutor(max_workers=a.j) as ex:
        for path, st, z, n in ex.map(lambda f: one(f, env, flags, ref_cache, stop), files):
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
    print(f"bayraklar={a.flags!r} ok={counts['ok']} fark={counts['diff']} / {len(files)}")
    ok = counts["diff"] == 0 and counts["ok"] > 0
    print(f"VERDICT: {'PASS' if ok else 'FAIL'} (check_diff)")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
