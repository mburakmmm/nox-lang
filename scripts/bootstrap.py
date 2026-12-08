#!/usr/bin/env python3
"""Aşama 6.1 / 7.3 / 6.6 — selfhost sabit noktası: stage0 (tohum) → stage1 → stage2 → stage3; stage2 ≡ stage3 bayt-bayt (ikili + IR).

Kullanım: python3 scripts/bootstrap.py [--backend llvm|qbe] [--seed release|zig|<yol>] [--budget X] [--keep]
  Önce `zig build` (zig-out/lib: çalışma zamanı + stdlib; `selfhost/build_info.nox`). Çıktılar zig-out/bootstrap/<backend>/stage{1,2,3}/bin/noxc[.exe].
  --seed release (varsayılan, 7.3): önceki sürümün yayımlanmış `noxc` ikilisi; sürüm ve arşiv SHA256'ları `scripts/seed.lock`ta sabitlidir,
         arşiv indirilir, özeti doğrulanır, zig-out/seed/<sürüm>/ altına açılır (önbellek). Ayna: NOX_SEED_URL_BASE.
  --seed zig: yedek tohum, bu ağacın Zig `noxc`si (zig-out/bin/noxc). Dil/çalışma zamanı değişikliği önceki sürümle derlenemiyorsa kullanılır
         (bkz. docs/internals/bootstrap.md).
  --seed <yol>: verilen `noxc` ikilisi.
  --budget X: yalnız --seed zig ile: stage2 (Nox noxc) driver.nox derleme süresi / stage1'inki (Zig noxc) > X ise başarısız (plan 6.2, varsayılan 2).

stage1 tohumla doğrudan derlenir (`noxc build selfhost/driver.nox`; tohumun build.nox çalıştırıcısı olmayabilir, `build_info` zig build'in
`selfhost/build_info.nox`ından gelir). stage2 ve stage3 noxc'nin kendi derleme betiğiyle (6.6): `cd selfhost && <önceki> build -Dbackend=…
-Dcommit=… -Dzig=…`, her biri temiz `selfhost/.nox-build` önbelleğiyle; `build_info` betiğin `b.module`ü üretir.

Her aşama AYNI çıktı yoluna (w/bin/noxc ya da selfhost/nox-out/bin/noxc) derlenir, sonra kendi dizinine kopyalanır: Mach-O bağlayıcısı nesne yolunu (debug map) ve ad-hoc imza kimliğini
(dosya adı) ikiliye gömer; farklı yol/ad sabit noktayı yapay olarak bozardı. Tüm aşamalar bu ağacın çalışma zamanı ve stdlib'iyle derler
(`NOX_RESOURCE_DIR=zig-out`): tohumun kendi kitaplığı kullanılmaz.
"""
import argparse
import hashlib
import os
import platform
import shutil
import subprocess
import sys
import tarfile
import time
import urllib.request
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
IS_WINDOWS = os.name == "nt"
EXE = ".exe" if IS_WINDOWS else ""
SEED_LOCK = os.path.join(ROOT, "scripts", "seed.lock")
URL_BASE = "https://github.com/mburakmmm/nox-lang/releases/download"


def die(msg, code=2):
    print(f"bootstrap: {msg}", file=sys.stderr)
    sys.exit(code)


def host_asset():
    """Yayın arşivi adı (release.yml matrisi): macos-arm64, linux-x64, linux-arm64, windows-x64."""
    m = platform.machine().lower()
    arch = {"x86_64": "x64", "amd64": "x64", "arm64": "arm64", "aarch64": "arm64"}.get(m)
    osn = {"darwin": "macos", "linux": "linux", "win32": "windows"}.get(sys.platform)
    asset = f"{osn}-{arch}" if osn and arch else None
    if asset not in ("macos-arm64", "linux-x64", "linux-arm64", "windows-x64"):
        die(f"bu ana makine için yayımlanmış tohum yok ({sys.platform}/{m}); --seed zig kullanın")
    return asset


def read_seed_lock():
    """`scripts/seed.lock`: `version <etiket>` + `<arşiv-adı> <sha256>` satırları; `#` yorum."""
    version, sums = None, {}
    with open(SEED_LOCK, encoding="utf-8") as fh:
        for line in fh:
            line = line.split("#", 1)[0].strip()
            if not line:
                continue
            key, val = line.split()
            if key == "version":
                version = val
            else:
                sums[key] = val.lower()
    if not version:
        die(f"{SEED_LOCK}: 'version' satırı yok")
    return version, sums


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def safe_extract(archive, dest):
    """Arşiv üyeleri `dest` dışına yazamaz (yol geçişi / mutlak yol / bağlantı reddi)."""
    real = os.path.realpath(dest)

    def check(name):
        p = os.path.realpath(os.path.join(dest, name))
        if p != real and not p.startswith(real + os.sep):
            die(f"tohum arşivinde güvensiz yol: {name}")

    if archive.endswith(".zip"):
        with zipfile.ZipFile(archive) as z:
            for n in z.namelist():
                check(n)
            z.extractall(dest)
    else:
        with tarfile.open(archive, "r:gz") as t:
            for m in t.getmembers():
                check(m.name)
                if m.islnk() or m.issym():
                    check(os.path.join(os.path.dirname(m.name), m.linkname))
            try:
                t.extractall(dest, filter="data")
            except TypeError:  # Python < 3.12 (ve yama düzeyi eski 3.8–3.11)
                t.extractall(dest)


def fetch_release_seed():
    version, sums = read_seed_lock()
    asset = host_asset()
    ext = "zip" if asset.startswith("windows") else "tar.gz"
    name = f"nox-lang-{version}-{asset}"
    archive_name = f"{name}.{ext}"
    want = sums.get(archive_name)
    if not want:
        die(f"{SEED_LOCK}: {archive_name} için SHA256 yok")
    cache = os.path.join(ROOT, "zig-out", "seed", version)
    noxc = os.path.join(cache, name, "bin", "noxc" + EXE)
    stamp = os.path.join(cache, archive_name + ".ok")
    if os.path.isfile(noxc) and os.path.isfile(stamp) and open(stamp).read().strip() == want:
        return noxc, version
    os.makedirs(cache, exist_ok=True)
    archive = os.path.join(cache, archive_name)
    base = os.environ.get("NOX_SEED_URL_BASE", URL_BASE).rstrip("/")
    url = f"{base}/{version}/{archive_name}"
    print(f"tohum indiriliyor: {url}", flush=True)
    tmp = archive + ".part"
    with urllib.request.urlopen(url, timeout=300) as r, open(tmp, "wb") as out:
        shutil.copyfileobj(r, out)
    got = sha256_file(tmp)
    if got != want:
        os.remove(tmp)
        die(f"tohum SHA256 uyuşmuyor: {archive_name}: beklenen {want}, gelen {got}", 1)
    os.replace(tmp, archive)
    shutil.rmtree(os.path.join(cache, name), ignore_errors=True)
    safe_extract(archive, cache)
    os.remove(archive)
    if not os.path.isfile(noxc):
        die(f"tohum arşivinde {os.path.relpath(noxc, cache)} yok", 1)
    if not IS_WINDOWS:
        os.chmod(noxc, os.stat(noxc).st_mode | 0o111)
    with open(stamp, "w") as fh:
        fh.write(want + "\n")
    return noxc, version


def source_commit():
    """`noxc version --build-info` commit alanı: NOX_BUILD_COMMIT, yoksa HEAD (+ `-dirty`), git yoksa `unknown` (Zig `sourceCommit` ile aynı)."""
    if os.environ.get("NOX_BUILD_COMMIT"):
        return os.environ["NOX_BUILD_COMMIT"]
    try:
        head = subprocess.run(["git", "rev-parse", "HEAD"], cwd=ROOT, capture_output=True, text=True, check=True).stdout.strip()
        dirty = subprocess.run(["git", "status", "--porcelain", "--untracked-files=no"], cwd=ROOT, capture_output=True, text=True, check=True).stdout.strip()
    except (OSError, subprocess.CalledProcessError):
        return "unknown"
    if len(head) < 7:
        return "unknown"
    return head + ("-dirty" if dirty else "")


def zig_version():
    """build_info `zig` alanı: PATH'teki `zig version`, Zig'siz ortamda `none`."""
    z = shutil.which("zig")
    if not z:
        return "none"
    try:
        return subprocess.run([z, "version"], capture_output=True, text=True, check=True).stdout.strip() or "none"
    except (OSError, subprocess.CalledProcessError):
        return "none"


def main():
    for stream in (sys.stdout, sys.stderr):
        # Windows konsolu/yönlendirmesi cp125x olabilir: Türkçe ve `≡` yazımı düşmesin.
        if hasattr(stream, "reconfigure"):
            stream.reconfigure(encoding="utf-8", errors="replace")
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--backend", choices=("llvm", "qbe"), default="llvm")
    ap.add_argument("--seed", default="release")
    ap.add_argument("--budget", type=float, default=2.0)
    ap.add_argument("--keep", action="store_true")
    args = ap.parse_args()

    lib = os.path.join(ROOT, "zig-out", "lib")
    if not os.path.isdir(lib):
        die(f"{lib} yok; önce: zig build")
    if not os.path.isfile(os.path.join(ROOT, "selfhost", "build_info.nox")):
        die("selfhost/build_info.nox yok; önce: zig build")
    if args.seed == "release":
        stage0, ver = fetch_release_seed()
        seed_desc = f"yayımlanmış noxc {ver}"
    elif args.seed == "zig":
        stage0 = os.path.join(ROOT, "zig-out", "bin", "noxc" + EXE)
        seed_desc = "Zig noxc"
    else:
        stage0 = os.path.abspath(args.seed)
        seed_desc = stage0
    if not os.path.isfile(stage0):
        die(f"{stage0} yok" + ("; önce: zig build" if args.seed == "zig" else ""))

    out = os.path.join(ROOT, "zig-out", "bootstrap", args.backend)
    shutil.rmtree(out, ignore_errors=True)
    wbin = os.path.join(out, "w", "bin")
    os.makedirs(wbin)
    w = os.path.join(wbin, "noxc" + EXE)
    env = dict(os.environ, NOX_RESOURCE_DIR=os.path.join(ROOT, "zig-out"))

    sh = os.path.join(ROOT, "selfhost")
    nox_out = os.path.join(sh, "nox-out")
    defs = [f"-Dbackend={args.backend}", f"-Dcommit={source_commit()}", f"-Dzig={zig_version()}"]

    def build(cc, st):
        if st == "stage1":
            cmd, cwd, src = [cc, "build", "--backend", args.backend, "-o", w, "selfhost/driver.nox"], ROOT, wbin
        else:
            shutil.rmtree(os.path.join(sh, ".nox-build"), ignore_errors=True)
            shutil.rmtree(nox_out, ignore_errors=True)
            cmd, cwd, src = [cc, "build"] + defs, sh, os.path.join(nox_out, "bin")
        t0 = time.perf_counter()
        r = subprocess.run(cmd, cwd=cwd, env=env, capture_output=True, text=True, errors="replace")
        dt = time.perf_counter() - t0
        with open(os.path.join(out, f"{st}.log"), "w", encoding="utf-8") as fh:
            fh.write(r.stdout + r.stderr)
        if r.returncode != 0:
            print(f"bootstrap: {st} derlemesi başarısız ({cc}):\n{r.stdout}{r.stderr}", file=sys.stderr)
            sys.exit(1)
        sbin = os.path.join(out, st, "bin")
        os.makedirs(sbin)
        for fn in os.listdir(src):
            if fn.startswith("noxc"):
                shutil.copy2(os.path.join(src, fn), os.path.join(sbin, fn))
        if not IS_WINDOWS:
            # Aşama ikilisi doğrudan da çalışsın (ör. selfhost_corpus.sh): <kök>/lib çözümlemesi.
            os.symlink(lib, os.path.join(out, st, "lib"))
        return os.path.join(sbin, "noxc" + EXE), dt

    s1, t1 = build(stage0, "stage1")
    print(f"stage1 (stage0={seed_desc} ile): {t1:.3f} sn")
    s2, t2 = build(s1, "stage2")
    print(f"stage2 (stage1 ile, selfhost/build.nox): {t2:.3f} sn")
    s3, t3 = build(s2, "stage3")
    print(f"stage3 (stage2 ile, selfhost/build.nox): {t3:.3f} sn")

    fail = False
    d2, d3 = os.path.dirname(s2), os.path.dirname(s3)
    names = sorted(set(os.listdir(d2)) | set(os.listdir(d3)))
    for fn in names:
        a, b = os.path.join(d2, fn), os.path.join(d3, fn)
        if os.path.isfile(a) and os.path.isfile(b) and open(a, "rb").read() == open(b, "rb").read():
            print(f"sabit nokta: {fn} stage2 ≡ stage3")
        else:
            print(f"SABİT NOKTA BOZUK: {fn} stage2 ≠ stage3", file=sys.stderr)
            fail = True
    print(f"ikili boyutu: {os.path.getsize(s3)} bayt")
    ratio = t2 / t1 if t1 > 0 else 0.0
    if args.seed == "zig":
        print(f"derleme süresi oranı (Nox noxc / Zig noxc, driver.nox): {ratio:.2f}× (bütçe ≤ {args.budget}×)")
        if ratio > args.budget:
            print("BÜTÇE AŞILDI", file=sys.stderr)
            fail = True
    else:
        print(f"derleme süresi oranı (stage2 / tohum): {ratio:.2f}× (bütçe yalnız --seed zig ile denetlenir)")
    if not args.keep:
        shutil.rmtree(os.path.join(out, "w"), ignore_errors=True)
        shutil.rmtree(os.path.join(sh, ".nox-build"), ignore_errors=True)
        shutil.rmtree(nox_out, ignore_errors=True)
    print(f"VERDICT: {'FAIL' if fail else 'PASS'} ({args.backend}, tohum: {seed_desc})")
    return 1 if fail else 0


if __name__ == "__main__":
    sys.exit(main())
