#!/usr/bin/env python3
"""Faz F probları: iki noxc sürümünü (ve varsa C eşini) aynı makinede, iç içe sıralı koşularla karşılaştırır.

Her prob `BENCH\t<ad>\t<ms>\t<checksum>` satırları basar. Koşular eski/yeni/C sırasıyla iç içe dönülür (ısıl ve
çekirdek-yerleşim kaymasını iki tarafa eşit dağıtmak için); her ölçüm için medyan raporlanır. Checksum'lar
uyuşmazsa satır `MISMATCH` ile işaretlenir ve çıkış kodu 1 olur.

    python3 benchmarks/faz_f/compare.py --old <eski noxc> --new zig-out/bin/noxc-nox \\
        --new-res zig-out [--backend qbe] [--reps 9] [prob.nox ...]

Prob verilmezse bu dizindeki tüm `*.nox` dosyaları koşulur. `--old-res`/`--new-res` o derleyicinin
`NOX_RESOURCE_DIR`idir (yayımlanmış bir sürüm kendi kaynağını bulur; depo içi derleme `zig-out` ister).
"""
import argparse
import os
import shutil
import statistics
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))


def build_nox(noxc, res, backend, src, out):
    env = dict(os.environ)
    if res:
        env["NOX_RESOURCE_DIR"] = os.path.abspath(res)
    cmd = [noxc, "build", "--release", "-o", out, src]
    if backend:
        cmd[2:2] = ["--backend", backend]
    r = subprocess.run(cmd, capture_output=True, text=True, env=env, cwd=os.path.dirname(out))
    if r.returncode != 0:
        sys.stderr.write("build failed: %s\n%s%s" % (" ".join(cmd), r.stdout, r.stderr))
        return False
    return True


def build_c(src, out):
    cc = shutil.which("clang") or shutil.which("cc")
    if cc is None:
        return False
    return subprocess.run([cc, "-O2", "-o", out, src], capture_output=True).returncode == 0


def run_once(exe):
    r = subprocess.run([exe], capture_output=True, text=True)
    res = {}
    for ln in r.stdout.splitlines():
        p = ln.split("\t")
        if len(p) >= 4 and p[0] == "BENCH":
            res[p[1]] = (float(p[2]), p[3])
    return res


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--old", required=True)
    ap.add_argument("--new", required=True)
    ap.add_argument("--old-res", default="")
    ap.add_argument("--new-res", default="")
    ap.add_argument("--backend", default="")
    ap.add_argument("--reps", type=int, default=9)
    ap.add_argument("probes", nargs="*")
    a = ap.parse_args()
    for attr in ("old", "new"):
        p = getattr(a, attr)
        if os.sep in p:
            setattr(a, attr, os.path.abspath(p))
    probes = a.probes or sorted(os.path.join(HERE, f) for f in os.listdir(HERE) if f.endswith(".nox"))
    work = tempfile.mkdtemp(prefix="faz_f_")
    bad = False
    print("%-28s %10s %10s %8s %10s %8s" % ("bench", "old ms", "new ms", "new/old", "C ms", "new/C"))
    for src in probes:
        src = os.path.abspath(src)
        stem = os.path.splitext(os.path.basename(src))[0]
        exes = {}
        for tag, noxc, res in (("old", a.old, a.old_res), ("new", a.new, a.new_res)):
            out = os.path.join(work, stem + "_" + tag)
            if not build_nox(noxc, res, a.backend, src, out):
                bad = True
                break
            exes[tag] = out
        if len(exes) != 2:
            continue
        csrc = os.path.splitext(src)[0] + ".c"
        if os.path.exists(csrc) and build_c(csrc, os.path.join(work, stem + "_c")):
            exes["c"] = os.path.join(work, stem + "_c")
        samples = {}
        for _ in range(a.reps):
            for tag, exe in exes.items():
                for name, (ms, chk) in run_once(exe).items():
                    samples.setdefault(name, {}).setdefault(tag, []).append((ms, chk))
        for name in sorted(samples):
            row = samples[name]
            med = {t: statistics.median(v[0] for v in row[t]) for t in row}
            chks = {t: {v[1] for v in row[t]} for t in row}
            mism = len(chks.get("old", set()) | chks.get("new", set())) != 1
            c_ms = med.get("c")
            print("%-28s %10.2f %10.2f %8.2f %10s %8s%s" % (
                name, med.get("old", float("nan")), med.get("new", float("nan")),
                med["new"] / med["old"] if "old" in med and "new" in med else float("nan"),
                "%.2f" % c_ms if c_ms else "-", "%.2f" % (med["new"] / c_ms) if c_ms else "-",
                "  MISMATCH" if mism else ""))
            bad = bad or mism
    shutil.rmtree(work, ignore_errors=True)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
