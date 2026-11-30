#!/usr/bin/env python3
"""Selfhost Aşama 4 mutasyon turu (plan §3: her dilim sonunda 8–12 elle mutant; yakalanmayan = fixture eksik).

Depodaki kaynağa DOKUNMAZ: her mutant `selfhost/` kopyasına uygulanır. Akış:
  0. taban (mutantsız) — kapı taban üzerinde yeşil olmalı, yoksa her mutant "yakalandı" görünürdü;
  1. her kopyanın `--selfhost-obj` nesnesi stage0 `zig-out/bin/noxc` ile PARALEL derlenir (asıl maliyet, ~25 sn/nesne);
  2. her nesne `zig build nightly -Dnightly-obj=… --prefix …` ile bağlanır (stage0/kurulum atlanır; SIRALI — derleme grafiği depo içine ortak .o yazar);
  3. kapı komutları her bağlamanın hemen ardından koşar (`NOX_RESOURCE_DIR=<depo>/zig-out`), mutant dizini sonra silinir (`--keep` ile kalır).
Disk: nesne derlemesi sonrası `.ll`/kaynak kopyası silinir; tepe kullanım ≈ mutant sayısı × nesne + tek bağlanmış ikili.
Mutant listesi: `scripts/cg_mutants.py` (`MUTANTS = [(ad, dosya, eski, yeni), ...]`; `eski` dosyada TAM BİR KEZ geçmelidir).

Kullanım: python3 scripts/cg_mutate.py [--work DIR] [--jobs N] [--only ad1,ad2]   (önkoşul: `zig build` ve `zig build nightly` bir kez)
Çıkış: 0 = tüm mutantlar yakalandı ve taban yeşil; 1 = aksi.
"""
import argparse
import concurrent.futures as cf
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


def compile_obj(d):
    rc, out = run([STAGE0, "build", "--selfhost-obj", "-o", os.path.join(d, "selfhost.o"), os.path.join(d, "selfhost", "selfhost.nox")])
    # Disk bütçesi (v2.2.122: 35 mutant × ~100 MB tmp diskini doldurdu): ara `.ll` ve kaynak kopyası nesne çıkınca gereksizdir.
    for f in os.listdir(d):
        if f.endswith(".ll"):
            os.remove(os.path.join(d, f))
    shutil.rmtree(os.path.join(d, "selfhost"), ignore_errors=True)
    return rc, out[-600:]


def link(d):
    rc, out = run(["zig", "build", "nightly"] + BUILD_FLAGS + ["-Dnightly-obj=" + os.path.join(d, "selfhost.o"), "--prefix", os.path.join(d, "out")])
    return rc, out[-600:]


def gate(d):
    env = dict(os.environ, NOX_RESOURCE_DIR=os.path.join(ROOT, "zig-out"))
    binp = os.path.join(d, "out", "bin", "noxc-nightly")
    res = []
    for cmd in cg_mutants.GATES:
        argv = [binp if a == "{BIN}" else a for a in cmd]
        files = []
        for a in argv:
            if "*" in a:
                import glob
                files.extend(sorted(glob.glob(os.path.join(ROOT, a))))
            else:
                files.append(a)
        rc, out = run(files, env=env)
        summ = [l for l in out.splitlines() if l.startswith("cg-diff: ")]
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
            for k in (" fn_diff=0 ", " fn_extra=0 ", " header_diff=0 ", " decl_diff=0"):
                if k not in line:
                    return False
            # Kapı dosyalarının (`m_*`) HER birinde `$main` üretilmeli: Nox'u kapsam dışına düşüren mutant da yakalanır.
            f = dict(kv.split("=", 1) for kv in line.split() if "=" in kv)
            if f.get("fn_nox") != f.get("total") or f.get("fn_matched") != f.get("total"):
                return False
    return True


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--work", default=os.path.join(os.environ.get("TMPDIR", "/tmp"), "cg_mutate"))
    ap.add_argument("--jobs", type=int, default=max(2, (os.cpu_count() or 4) // 2))
    ap.add_argument("--only", default="")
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
    items = [("_taban", None)] + [(m[0], m) for m in muts]
    dirs, status = {}, {}
    for name, mut in items:
        d, err = prepare(args.work, name, mut)
        dirs[name] = d
        if err:
            status[name] = "ATLANDI (" + err + ")"
    todo = [n for n, _ in items if n not in status]
    with cf.ThreadPoolExecutor(args.jobs) as ex:
        for name, (rc, out) in zip(todo, ex.map(lambda n: compile_obj(dirs[n]), todo)):
            if rc != 0:
                status[name] = "NESNE HATASI: " + out.strip().splitlines()[-1] if out.strip() else "NESNE HATASI"
    t1 = time.time()
    # Bağla → kapı → sil (mutant başına; aynı anda tek bağlanmış ikili kalır).
    results = {}
    for name in [n for n in todo if n not in status]:
        rc, out = link(dirs[name])
        if rc != 0:
            status[name] = "BAĞLAMA HATASI: " + out.strip()[-300:]
        else:
            results[name] = gate(dirs[name])
        if not args.keep:
            shutil.rmtree(dirs[name], ignore_errors=True)
    t2 = time.time()
    t3 = t2
    ok = True
    base = results.get("_taban")
    if base is None or not green(base):
        ok = False
        print("taban: KIRMIZI — kapı mutantsız kaynakta geçmiyor; tur geçersiz:", status.get("_taban", ""), base)
    else:
        print("taban: yeşil")
    killed = 0
    for name, _ in items[1:]:
        if name in status:
            ok = False
            print(f"{name}: {status[name]}")
            continue
        caught = not green(results[name])
        killed += caught
        if not caught:
            ok = False
        detail = " | ".join(line for _, line in results[name])
        print(f"{name}: {'YAKALANDI' if caught else 'KAÇTI'} | {detail[:300]}")
    print(f"cg_mutate: {killed}/{len(muts)} yakalandı; süre nesne={t1 - t0:.0f}s bağlama+kapı={t2 - t1:.0f}s toplam={t3 - t0:.0f}s jobs={args.jobs}")
    return 0 if ok and killed == len(muts) else 1


if __name__ == "__main__":
    sys.exit(main())
