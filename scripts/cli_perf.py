#!/usr/bin/env python3
"""Selfhost Aşama 5.7 kapısı: `noxc-nox build` ↔ `noxc build` süre/bellek oranı + sızıntı sayacı.

İki ölçüm kipi:
  uçtan uca   gerçek araç zinciriyle (clang/qbe/cc dahil). Plan ölçütü: medyan süre ≤ 2× ve tepe RSS ≤ 2×.
  sürücü-tek  PATH'in başına konan sahte clang/cc/qbe/zig/ld ile (yalnız sürücünün kendi işi: yükleme, denetim, codegen,
              IR yazımı). Tepe RSS her senaryoda ≤ 2×. Süre oranı yalnız `noxc` medyanı ≥ MIN_TIMED saniyeyken kapıdır
              (daha kısa koşularda süreç başlatma gürültüsü baskındır; yine de raporlanır).
Sızıntı: her senaryoda `NOX_RC_STATS=1` ile `noxc-nox` çalıştırılır; `NOXRC total` satırında alloc == free olmalıdır.

Ölçüm ReleaseFast ikililerle yapılmalıdır (Debug runtime ~100× yavaş):
  zig build -Doptimize=ReleaseFast -Dtrace-frames=0 && zig build nightly -Doptimize=ReleaseFast -Dtrace-frames=0

  python3 scripts/cli_perf.py [--runs 3] [--only <ad,...>] [--skip-e2e]
"""
import argparse
import os
import platform
import re
import shutil
import statistics
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RATIO = 2.0
MIN_TIMED = 0.25

# (ad, kaynak, backend, uçtan uca da ölçülsün mü)
SCENARIOS = [
    ("lang_perf-llvm", "benchmarks/lang_perf/lang_perf.nox", "llvm", True),
    ("lang_perf-qbe", "benchmarks/lang_perf/lang_perf.nox", "qbe", True),
    ("stdlib_perf-llvm", "benchmarks/stdlib_perf/stdlib_perf.nox", "llvm", True),
    ("stdlib_perf-qbe", "benchmarks/stdlib_perf/stdlib_perf.nox", "qbe", True),
    ("stdlib_perf2-llvm", "benchmarks/stdlib_perf/stdlib_perf2.nox", "llvm", True),
    # ~70k satırlık çok modüllü program (noxc-nox'un kendisi): IR ~345 MB, clang -O2 dakikalar sürer → yalnız sürücü-tek.
    ("selfhost-llvm", "selfhost/driver.nox", "llvm", False),
    ("selfhost-qbe", "selfhost/driver.nox", "qbe", False),
]

STUB = """#!/bin/sh
while [ $# -gt 0 ]; do
  if [ "$1" = -o ]; then shift; : > "$1"; fi
  shift
done
exit 0
"""


def make_stubs(d):
    os.makedirs(d, exist_ok=True)
    for t in ("clang", "cc", "qbe", "zig", "ld"):
        p = os.path.join(d, t)
        with open(p, "w") as f:
            f.write(STUB)
        os.chmod(p, 0o755)


def timed(argv, env):
    """(çıkış, duvar saniyesi, tepe RSS bayt, stderr) — /usr/bin/time ile (alt süreçler dahil tepe)."""
    if platform.system() == "Darwin":
        cmd = ["/usr/bin/time", "-l"] + argv
    else:
        cmd = ["/usr/bin/time", "-v"] + argv
    p = subprocess.run(cmd, cwd=ROOT, env=env, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True, errors="replace")
    err = p.stderr
    if platform.system() == "Darwin":
        m = re.search(r"([\d.]+) real", err)
        wall = float(m.group(1)) if m else -1.0
        m = re.search(r"(\d+)\s+maximum resident set size", err)
        rss = int(m.group(1)) if m else -1
    else:
        m = re.search(r"Elapsed \(wall clock\) time .*: ([\d:.]+)", err)
        wall = -1.0
        if m:
            wall = 0.0
            for part in m.group(1).split(":"):
                wall = wall * 60 + float(part)
        m = re.search(r"Maximum resident set size \(kbytes\): (\d+)", err)
        rss = int(m.group(1)) * 1024 if m else -1
    return p.returncode, wall, rss, err


def measure(binary, src, backend, out, env, runs):
    walls, rsss = [], []
    for _ in range(runs):
        rc, wall, rss, err = timed([binary, "build", "--backend", backend, "-o", out, src], env)
        if rc != 0 or wall < 0 or rss < 0:
            sys.stderr.write(err[-2000:])
            return None
        walls.append(wall)
        rsss.append(rss)
    return statistics.median(walls), max(rsss)


def leak_check(binary, src, backend, out, env):
    e = dict(env)
    e["NOX_RC_STATS"] = "1"
    p = subprocess.run([binary, "build", "--backend", backend, "-o", out, src], cwd=ROOT, env=e,
                       stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True, errors="replace")
    m = re.search(r"NOXRC total .*alloc=(\d+) free=(\d+)", p.stderr)
    if p.returncode != 0 or not m:
        return "rc=%d, NOXRC satırı %s" % (p.returncode, "var" if m else "yok")
    a, f = int(m.group(1)), int(m.group(2))
    return None if a == f else "alloc=%d free=%d" % (a, f)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--runs", type=int, default=3)
    ap.add_argument("--only", default="")
    ap.add_argument("--skip-e2e", action="store_true")
    a = ap.parse_args()
    zig_bin = os.path.join(ROOT, "zig-out", "bin", "noxc")
    nox_bin = os.environ.get("NOXC_BIN") or os.path.join(ROOT, "zig-out", "bin", "noxc-nox")
    for b in (zig_bin, nox_bin):
        if not os.access(b, os.X_OK):
            print("cli_perf: %s yok (ReleaseFast derleyin)" % b)
            return 2
    only = set(x for x in a.only.split(",") if x)
    tmp = tempfile.mkdtemp(prefix="nox-cli-perf.")
    stubs = os.path.join(tmp, "stub")
    make_stubs(stubs)
    real_env = dict(os.environ)
    real_env.pop("NOX_RC_STATS", None)
    stub_env = dict(real_env)
    stub_env["PATH"] = stubs + os.pathsep + real_env.get("PATH", "")
    fails = []
    rows = 0
    try:
        print("%-20s %-11s %9s %9s %6s %9s %9s %6s" % ("senaryo", "kip", "noxc s", "nox s", "×", "noxc MB", "nox MB", "×"))
        for name, src, backend, e2e in SCENARIOS:
            if only and name not in only:
                continue
            kinds = [("sürücü-tek", stub_env)]
            if e2e and not a.skip_e2e:
                kinds.append(("uçtan uca", real_env))
            for kind, env in kinds:
                zr = measure(zig_bin, src, backend, os.path.join(tmp, "z_out"), env, a.runs)
                nr = measure(nox_bin, src, backend, os.path.join(tmp, "n_out"), env, a.runs)
                if zr is None or nr is None:
                    fails.append("%s %s: derleme başarısız" % (name, kind))
                    continue
                rows += 1
                tr = nr[0] / zr[0] if zr[0] > 0 else 1.0
                mr = nr[1] / zr[1] if zr[1] > 0 else 1.0
                timed_gate = kind == "uçtan uca" or zr[0] >= MIN_TIMED
                mark = ""
                if timed_gate and tr > RATIO:
                    fails.append("%s %s: süre %.2f× > %.1f×" % (name, kind, tr, RATIO))
                    mark = " ←süre"
                if mr > RATIO:
                    fails.append("%s %s: RSS %.2f× > %.1f×" % (name, kind, mr, RATIO))
                    mark += " ←RSS"
                print("%-20s %-11s %9.2f %9.2f %5.2f%s %9d %9d %5.2f%s" % (
                    name, kind, zr[0], nr[0], tr, "" if timed_gate else "*", zr[1] >> 20, nr[1] >> 20, mr, mark))
            leak = leak_check(nox_bin, src, backend, os.path.join(tmp, "n_out"), stub_env)
            if leak:
                fails.append("%s: sızıntı (%s)" % (name, leak))
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    print("(* süre oranı bilgi amaçlı: noxc medyanı < %.2f s)" % MIN_TIMED)
    for f in fails:
        print("FAIL: " + f)
    if rows == 0:
        print("VERDICT: FAIL (ölçüm yok)")
        return 1
    print("VERDICT: %s (%d ölçüm, %d sorun)" % ("PASS" if not fails else "FAIL", rows, len(fails)))
    return 0 if not fails else 1


if __name__ == "__main__":
    sys.exit(main())
