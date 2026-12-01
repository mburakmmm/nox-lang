#!/usr/bin/env python3
"""Selfhost Aşama 4 mutasyon turu (plan §3: her dilim sonunda elle mutantlar; yakalanmayan = fixture eksik).

Depodaki kaynağa DOKUNMAZ: her mutant `selfhost/` kopyasına uygulanır. Akış (v2.2.123, hızlı bağlama):
  0. taban (mutantsız) nesnesi derlenir ve BİR KEZ `zig build nightly -Dnightly-obj=… --verbose-link` ile bağlanır: Zig tarafının (`compiler/main.zig`)
     nesnesi (`noxc-nightly_zcu.o`) ve çalışma zamanı nesnesi (`noxrt-nightly.o`) bağlama satırından okunup iş dizinine kopyalanır;
  1. her mutant için TEK akış, PARALEL (`--jobs`): `--selfhost-obj` nesnesi (stage0, `NOX_CLANG_EXTRA=-O0`: kapı yalnız davranışa bakar, -O2 nesne
     süresinin ~%85'iydi) -> `zig cc` ile bağlama (~0.3 sn; Zig tarafı yeniden DERLENMEZ — eski yolda mutant başına 12 sn ve sıralıydı) -> kapı -> silme;
  2. taban kapısı yeşil olmalı, yoksa her mutant "yakalandı" görünürdü; mutant yalnız tüm özet satırları tabanla birebir aynıysa "kaçtı" sayılır.
`--slow-link`: eski yol (her mutant `zig build nightly -Dnightly-obj=… --prefix …`, SIRALI). `--opt -O2`: ürün optimizasyonuyla derle.
Disk: nesne derlemesi sonrası `.ll` (~135 MB) ve kaynak kopyası hemen silinir; mutant dizini kapıdan sonra silinir (`--keep` ile kalır).
Mutant listesi: `scripts/cg_mutants.py` (`MUTANTS = [(ad, dosya, eski, yeni), ...]`; `eski` dosyada TAM BİR KEZ geçmelidir).

Kullanım: python3 scripts/cg_mutate.py [--work DIR] [--jobs N] [--only ad1,ad2] [--opt -O0] [--slow-link] [--keep]
  (önkoşul: `zig build` ve `zig build nightly` bir kez)
Çıkış: 0 = tüm mutantlar yakalandı ve taban yeşil; 1 = aksi.
"""
import argparse
import concurrent.futures as cf
import glob
import os
import shutil
import subprocess
import sys
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "scripts"))
import cg_mutants  # noqa: E402

STAGE0 = os.path.join(ROOT, "zig-out", "bin", "noxc")
BUILD_FLAGS = ["-Dtrace-frames=0"]  # `zig build nightly` ile aynı seçenekler (önbellek paylaşımı)


def run(cmd, env=None, cwd=ROOT):
    p = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True, env=env)
    return p.returncode, p.stdout + p.stderr


def prepare(work, name, mut):
    d = os.path.join(work, name)
    shutil.rmtree(d, ignore_errors=True)
    src = os.path.join(d, "selfhost")
    os.makedirs(src)
    for f in os.listdir(os.path.join(ROOT, "selfhost")):
        if f.endswith(".nox") or f == "nox.json":
            shutil.copy(os.path.join(ROOT, "selfhost", f), src)
    if mut is not None:
        _, fname, old, new = mut
        path = os.path.join(src, fname)
        text = open(path, encoding="utf-8").read()
        n = text.count(old)
        if n != 1:
            return d, f"eşleşme sayısı {n} (tam 1 olmalı)"
        open(path, "w", encoding="utf-8").write(text.replace(old, new))
    return d, None


def compile_obj(d, opt):
    env = dict(os.environ)
    if opt:
        # `--selfhost-obj` clang'a `-O2`den SONRA ekler; son `-O` geçerlidir.
        env["NOX_CLANG_EXTRA"] = (env.get("NOX_CLANG_EXTRA", "") + " " + opt).strip()
    rc, out = run([STAGE0, "build", "--selfhost-obj", "-o", os.path.join(d, "selfhost.o"), os.path.join(d, "selfhost", "selfhost.nox")], env=env)
    for f in os.listdir(d):
        if f.endswith(".ll"):
            os.remove(os.path.join(d, f))
    shutil.rmtree(os.path.join(d, "selfhost"), ignore_errors=True)
    return rc, out[-600:]


def slow_link(d):
    rc, out = run(["zig", "build", "nightly"] + BUILD_FLAGS + ["-Dnightly-obj=" + os.path.join(d, "selfhost.o"), "--prefix", os.path.join(d, "out")])
    return rc, out[-600:], os.path.join(d, "out", "bin", "noxc-nightly")


def setup_fast_link(work, base_obj):
    """Tabanı `zig build` ile bir kez bağlar; bağlama satırından Zig tarafı + çalışma zamanı nesnelerini iş dizinine kopyalar. Dönüş: (nesneler, hata)."""
    # `-Dnightly-nonce`: önbellek ıskalaması zorlanır (aynı taban nesnesiyle önceki tur önbellekten gelir ve bağlama satırı hiç basılmazdı).
    nonce = "-Dnightly-nonce=%d.%d" % (os.getpid(), time.time_ns())
    rc, out = run(["zig", "build", "nightly"] + BUILD_FLAGS + [nonce, "-Dnightly-obj=" + base_obj, "--prefix", os.path.join(work, "_link_out"), "--verbose-link"])
    # `--verbose-link` satırı (Zig 0.16 macOS: `error: zig ld -dynamic ... <nesneler>`; ön ek günlük düzeyidir, hata değil).
    # `build.zig` değiştiyse derleme betiğinin kendi bağlama satırı da basılır: yalnız `noxc-nightly` çıktılı satır alınır.
    line = next((l for l in out.splitlines() if "zig ld " in l and "noxc-nightly_zcu.o" in l), None)
    if line is None:
        return None, "bağlama satırı bulunamadı (rc=%d): %s" % (rc, out.strip()[-300:])
    toks = line.split()
    picks = [t for t in toks if t.endswith("noxrt-nightly.o") or t.endswith("_zcu.o")]
    if len(picks) != 2:
        return None, "beklenen nesneler bulunamadı: " + " ".join(picks)
    dst = os.path.join(work, "_link")
    os.makedirs(dst, exist_ok=True)
    objs = []
    for p in picks:
        src = p if os.path.isabs(p) else os.path.join(ROOT, p)
        q = os.path.join(dst, os.path.basename(p))
        shutil.copy(src, q)
        objs.append(q)
        # Nonce derlemesinin `noxc-nightly` önbellek dizini (zcu.o + ikili, yüzlerce MB) yalnız bu tura özgüdür: her tur yeni bir tane bırakıyordu
        # (`.zig-cache` 13 GB'a ulaştı, 2026-11-30). Paylaşılan `noxrt-nightly.o` dizinine dokunulmaz.
        if p.endswith("_zcu.o"):
            shutil.rmtree(os.path.dirname(src), ignore_errors=True)
    shutil.rmtree(os.path.join(work, "_link_out"), ignore_errors=True)
    return objs, None


def fast_link(d, objs):
    exe = os.path.join(d, "noxc-nightly")
    rc, out = run(["zig", "cc", "-o", exe, os.path.join(d, "selfhost.o")] + objs)
    return rc, out[-600:], exe


def gate(binp):
    env = dict(os.environ, NOX_RESOURCE_DIR=os.path.join(ROOT, "zig-out"))
    res = []
    for cmd in cg_mutants.GATES:
        argv = [binp if a == "{BIN}" else a for a in cmd]
        files = []
        for a in argv:
            # Yalnız depo yolları glob'dur; `--expect '*_release'` gibi kalıplar olduğu gibi geçer.
            if "*" in a and a.startswith("tests/"):
                files.extend(sorted(glob.glob(os.path.join(ROOT, a))))
            else:
                files.append(a)
        rc, out = run(files, env=env)
        # `ck-diff ir` kapısı (v2.2.137, denetleyici satır paritesi): özet `diff_ir=` alanı `diff=` olarak okunur.
        summ = [l.replace(" diff_ir=", " diff=") for l in out.splitlines() if l.startswith(("cg-diff: ", "ck-diff: "))]
        res.append((rc, summ[-1] if summ else out.strip()[-200:]))
    return res


def green(res):
    for rc, line in res:
        if rc != 0:
            return False
        if line.startswith("cg-diff: OK"):
            continue
        for k in (" diff=0 ", " nox_err=0 "):
            if k not in line:
                return False
        if " fn_zig=" in line:
            f = dict(kv.split("=", 1) for kv in line.split() if "=" in kv)
            for k in ("fn_diff", "fn_extra", "header_diff", "decl_diff", "data_diff"):
                if f.get(k) != "0":
                    return False
            if "missing" in f and f["missing"] != "0":
                return False
    return True


def survived(res, base):
    """Mutant yalnız kapı yeşil VE her özet satırı tabanınkiyle BİREBİR aynıysa kaçmış sayılır (4.2: üretilen işlev sayısındaki her düşüş —
    Nox'u bir öğede kapsam dışına düşüren mutant — da yakalanır; dosya başına tek işlev varsayımı yok)."""
    return green(res) and [line for _, line in res] == [line for _, line in base]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--work", default=os.path.join(os.environ.get("TMPDIR", "/tmp"), "cg_mutate"))
    ap.add_argument("--jobs", type=int, default=max(2, (os.cpu_count() or 4) // 2))
    ap.add_argument("--only", default="")
    ap.add_argument("--opt", default="-O0", help="mutant nesneleri için clang optimizasyonu (boş = ürün -O2)")
    ap.add_argument("--slow-link", action="store_true", help="eski yol: her mutant `zig build nightly` ile SIRALI bağlanır")
    ap.add_argument("--keep", action="store_true", help="mutant derleme dizinlerini silme (hata ayıklama)")
    args = ap.parse_args()
    if not os.path.exists(STAGE0):
        print("cg_mutate: zig-out/bin/noxc yok (önce `zig build`)", file=sys.stderr)
        return 1
    muts = cg_mutants.MUTANTS
    if args.only:
        want = set(args.only.split(","))
        muts = [m for m in muts if m[0] in want]
    t0 = time.time()
    os.makedirs(args.work, exist_ok=True)
    status, results = {}, {}

    # 0. taban: nesne + (hızlı yolda) bağlama girdilerinin kurulumu + kapı.
    bd, err = prepare(args.work, "_taban", None)
    rc, out = compile_obj(bd, args.opt)
    if rc != 0:
        print("taban: NESNE HATASI:", out.strip()[-300:])
        return 1
    objs = None
    if not args.slow_link:
        objs, err = setup_fast_link(args.work, os.path.join(bd, "selfhost.o"))
        if err:
            print("cg_mutate: hızlı bağlama kurulamadı (" + err + "); --slow-link ile yeniden deneyin", file=sys.stderr)
            return 1
    link = slow_link if args.slow_link else (lambda d: fast_link(d, objs))
    rc, out, exe = link(bd)
    if rc != 0:
        print("taban: BAĞLAMA HATASI:", out.strip()[-300:])
        return 1
    base = gate(exe)
    if not args.keep:
        shutil.rmtree(bd, ignore_errors=True)
    t1 = time.time()
    if not green(base):
        print("taban: KIRMIZI — kapı mutantsız kaynakta geçmiyor; tur geçersiz:", base)
        return 1
    print("taban: yeşil")

    def one(mut):
        name = mut[0]
        d, err = prepare(args.work, name, mut)
        try:
            if err:
                return name, "ATLANDI (" + err + ")", None
            rc, out = compile_obj(d, args.opt)
            if rc != 0:
                return name, "NESNE HATASI: " + (out.strip().splitlines()[-1] if out.strip() else ""), None
            rc, out, exe = link(d)
            if rc != 0:
                return name, "BAĞLAMA HATASI: " + out.strip()[-300:], None
            return name, None, gate(exe)
        finally:
            if not args.keep:
                shutil.rmtree(d, ignore_errors=True)

    # 1. mutantlar: derle -> bağla -> kapı, paralel (eski yolda bağlama depo içine ortak .o yazdığı için tek iş).
    jobs = 1 if args.slow_link else args.jobs
    with cf.ThreadPoolExecutor(jobs) as ex:
        for name, st, res in ex.map(one, muts):
            if st:
                status[name] = st
            else:
                results[name] = res
    t2 = time.time()
    if objs and not args.keep:
        shutil.rmtree(os.path.join(args.work, "_link"), ignore_errors=True)

    ok = True
    killed = 0
    for m in muts:
        name = m[0]
        if name in status:
            ok = False
            print(f"{name}: {status[name]}")
            continue
        caught = not survived(results[name], base)
        killed += caught
        if not caught:
            ok = False
        detail = " | ".join(line for _, line in results[name])
        print(f"{name}: {'YAKALANDI' if caught else 'KAÇTI'} | {detail[:300]}")
    mode = "yavaş bağlama" if args.slow_link else "hızlı bağlama"
    print(f"cg_mutate: {killed}/{len(muts)} yakalandı; süre taban={t1 - t0:.0f}s mutantlar={t2 - t1:.0f}s toplam={t2 - t0:.0f}s jobs={jobs} opt={args.opt or '-O2'} ({mode})")
    return 0 if ok and killed == len(muts) else 1


if __name__ == "__main__":
    sys.exit(main())
