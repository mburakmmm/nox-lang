#!/usr/bin/env python3
"""R2-L (v2.2.60): döngü çözücü (GC) duraklama kapısı — benchmarks/cycle_gc_pause.nox.

Program her döngü yinelemesinin süresini ölçer; en uzun yineleme ≈ en uzun toplama duraklaması. Ölçüm (macOS aarch64, ReleaseFast): ort. ≈ 145 ns/yineleme (±%3), en kötü ≈ 9–10 ms @ 500 bin canlı düğüm.
Eşikler CI koşucusu yavaşlığı için cömerttir (ort. ≤ 400 ns, en kötü ≤ 40 ms): bir algoritmik gerileme (ör. toplayıcının her yinelemede çalışması, paralel yolun bozulması) bunu aşar.
Gerekli: ReleaseFast `zig-out/bin/noxc` + çalışma zamanı.   Kullanım: python3 scripts/gc_pause_gate.py [--repeat N] [--max-avg-ns NS] [--max-worst-us US]
v2.9.12: --repeat N programı N kez koşar, her `live` satırında medyanı kapıya sokar. Paylaşımlı CI koşucusu (ubuntu-latest)
aynı commit'te gece gece ort. 330–916 ns / en kötü 21–70 ms verdiği için gecelik iş kendi eşiklerini geçer (nightly.yml);
varsayılan eşikler yerel (macOS aarch64) eşiklerdir.
"""
import argparse
import os
import re
import statistics
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
NOXC = os.path.join(ROOT, "zig-out/bin/noxc")
SRC = os.path.join(ROOT, "benchmarks/cycle_gc_pause.nox")
MAX_AVG_NS = 400
MAX_WORST_US = 40000
ROW_RE = r"live (\d+) iters (\d+) worst_us (\d+) over1ms (\d+) avg_ns (\d+)"


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--repeat", type=int, default=1)
    ap.add_argument("--max-avg-ns", type=int, default=MAX_AVG_NS)
    ap.add_argument("--max-worst-us", type=int, default=MAX_WORST_US)
    a = ap.parse_args()
    runs = []
    with tempfile.TemporaryDirectory() as tmp:
        exe = os.path.join(tmp, "gcp")
        b = subprocess.run([NOXC, "build", SRC, "-o", exe], capture_output=True, text=True)
        if b.returncode != 0:
            print(b.stdout + b.stderr)
            return 2
        for _ in range(max(1, a.repeat)):
            out = subprocess.run([exe], capture_output=True, text=True, timeout=600)
            rows = re.findall(ROW_RE, out.stdout)
            if not rows or (runs and len(rows) != len(runs[0])):
                print("gc_pause_gate: çıktı çözümlenemedi:\n" + out.stdout + out.stderr)
                return 2
            runs.append(rows)
    bad = 0
    for i, (live, _iters, _w, _o, _a) in enumerate(runs[0]):
        worst = int(statistics.median(int(r[i][2]) for r in runs))
        over = int(statistics.median(int(r[i][3]) for r in runs))
        avg = int(statistics.median(int(r[i][4]) for r in runs))
        ok = avg <= a.max_avg_ns and worst <= a.max_worst_us
        print(f"live={live:>7} worst_us={worst:>6} over1ms={over} avg_ns={avg:>4}  {'tamam' if ok else 'GERİLEME'}")
        bad += 0 if ok else 1
    print(f"gc_pause_gate: {len(runs)} koşu medyanı, eşikler ort. ≤ {a.max_avg_ns} ns, en kötü ≤ {a.max_worst_us} µs → {'GEÇTİ' if not bad else 'KALDI'}")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
