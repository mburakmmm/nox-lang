#!/usr/bin/env python3
"""Aşama 7.5 — Zig'siz CI: çalışma zamanı yapıtları (noxrt*.o, noxclibs*.a, wasm/freestanding nesneleri, sysroot) GitHub release
varlığı olarak dağıtılır; derleyici (selfhost/) ve stdlib değişiklikleri Zig kurmadan test edilir.

Alt komutlar:
  key   [--optimize M]            çalışma zamanı içerik anahtarını ve varlık adını yazar
  pack  [--optimize M] --out DIR  `zig build` sonrası zig-out'tan paket + manifest + .sha256 üretir (runtime.yml)
  fetch [--optimize M] [--require-attestation]
                                  paketi indirir, SHA256'larını (ve istenirse runtime.yml derleme kaynağı imzasını, `gh attestation
                                  verify`) doğrular, zig-out/'a açar; stdlib'i ağaçtan kurar,
                                  selfhost/build_info.nox'u üretir. Varlık yoksa çıkış 3 (CI Zig ile derlemeye düşer).
  setup [--optimize M] [--as-noxc]  fetch + Nox derleyicisi (ReleaseFast'te iki aşama): yayımlanmış tohum `noxc` (scripts/seed.lock) selfhost/driver.nox'u
                                  stage1'e, stage1 (bu ağacın kod üreteci) zig-out/bin/noxc-nox'a, o da selfhost/noxlsp.nox'u
                                  zig-out/bin/noxlsp-nox'a derler
                                  (`sh scripts/build-noxc.sh` karşılığı). --as-noxc: noxc-nox ayrıca zig-out/bin/noxc olarak kopyalanır.
  compiler [--optimize M]         (v2.7.0, `sh scripts/build-noxc.sh`) zig-out'taki kurulu çalışma zamanıyla tohum -> stage1 -> noxc-nox (+ noxlsp-nox);
                                  ikisi zig-out/bin/noxc ve noxlsp olarak da kopyalanır. Tohum: NOX_SEED_NOXC=<yol> ya da scripts/seed.lock.
  build-info [--optimize M]       yalnız selfhost/build_info.nox'u üretir.

Paket: `runtime-<abi_hash>` etiketli release'te `noxrt-<asset>-<mod>-<anahtar>.tar.gz` + `.manifest.json`. ABI özeti
`shared/abi_layout.zig` baytlarının FNV-1a 64'üdür (Zig `ABI_HASH_HEX` ile aynı). Anahtar: Zig sürümü, mod, CPU tabanı ve çalışma
zamanını üreten izlenen dosyaların (RUNTIME_INPUTS) git blob özetleri — selfhost/, stdlib/, tests/ ve belgeler anahtara girmez.
Doğrulama: arşiv SHA256'sı manifestteki `archive_sha256` ile, açılan her dosya manifestteki özetle, manifestin anahtarı/ABI özeti
yerelde hesaplananla aynı olmalı. Ayna: NOX_RUNTIME_URL_BASE (varsayılan https://github.com/<GITHUB_REPOSITORY>/releases/download).
"""
import argparse
import hashlib
import json
import os
import platform
import re
import shutil
import subprocess
import sys
import tarfile
import urllib.error
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bootstrap  # noqa: E402

IS_WINDOWS = os.name == "nt"
EXE = ".exe" if IS_WINDOWS else ""


def _zig_version():
    with open(os.path.join(ROOT, "build.zig.zon"), encoding="utf-8") as fh:
        m = re.search(r'\.minimum_zig_version\s*=\s*"([^"]+)"', fh.read())
    return m.group(1) if m else "unknown"


ZIG_VERSION = _zig_version()
REPO = os.environ.get("GITHUB_REPOSITORY", "mburakmmm/nox-lang")
# Çalışma zamanı paketini üreten girdiler (build.zig'in `b.path` kökleri; stdlib/tests/benchmarks yalnız kurulum/test girdisidir).
# v2.4.0: `compiler/` ve `tools/` çıkarıldı — çalışma zamanı nesneleri onları içe aktarmaz (yalnız pakete girmeyen tarayıcı ön yüzü,
# EXCLUDE); `build.zig.zon` ise `.version` satırı olmadan özetlenir (sürüm yalnız derleyiciye gömülür). Böylece her sürüm artışı yeni bir
# anahtar üretip CI'ı "paket yok → Zig ile yerelde derle" yoluna (~15 dk) düşürmez.
RUNTIME_INPUTS = ("runtime/", "shared/", "third_party/", "build.zig",
                  "scripts/gen_sysroots.py", "scripts/runtime_artifacts.py")
ZON = "build.zig.zon"


def _zon_without_version():
    with open(os.path.join(ROOT, ZON), encoding="utf-8") as fh:
        return re.sub(r'(?m)^\s*\.version\s*=\s*"[^"]*",\s*\n', "", fh.read())
# Pakete girmeyenler: stdlib ağaçtan kurulur; tarayıcı ön yüzü (Zig derleyicisi, stdlib gömülü) Zig arşividir.
EXCLUDE = ("lib/nox", "lib/noxc-frontend.wasm", "wasm-rt-fast/lib/nox")
# release.yml ile aynı CPU tabanları: paket, onu derleyen koşucunun yerel CPU'suna (ör. AVX-512) bağlanmaz.
CPU = {"macos-arm64": "apple_m1", "linux-x64": "x86_64_v2", "linux-arm64": "baseline", "windows-x64": "x86_64_v2"}
ZIG_TARGET = {"macos-arm64": "aarch64-macos", "linux-x64": "x86_64-linux", "linux-arm64": "aarch64-linux", "windows-x64": "x86_64-windows"}
SLUG = {"Debug": "debug", "ReleaseFast": "release-fast", "ReleaseSafe": "release-safe", "ReleaseSmall": "release-small"}


def die(msg, code=2):
    print(f"runtime_artifacts: {msg}", file=sys.stderr)
    sys.exit(code)


def abi_hash():
    with open(os.path.join(ROOT, "shared", "abi_layout.zig"), "rb") as fh:
        data = fh.read()
    h = 0xCBF29CE484222325
    for c in data:
        h = ((h ^ c) * 0x100000001B3) & 0xFFFFFFFFFFFFFFFF
    return "%016x" % h


def runtime_key(optimize, asset):
    out = subprocess.run(["git", "ls-files", "-s", "--", *RUNTIME_INPUTS], cwd=ROOT, capture_output=True, text=True, check=True).stdout
    h = hashlib.sha256()
    h.update(f"zig {ZIG_VERSION}\noptimize {optimize}\nasset {asset}\ncpu {CPU[asset]}\n".encode())
    # Çalışma ağacındaki (henüz işlenmemiş) değişiklikler de anahtara girer: yerelde bayat paket kullanılmaz.
    dirty = subprocess.run(["git", "diff", "HEAD", "--stat", "--", *RUNTIME_INPUTS], cwd=ROOT, capture_output=True, text=True, check=True).stdout
    for line in sorted(out.splitlines()):
        _mode, blob, _stage, path = line.split(None, 3)
        h.update(f"{path} {blob}\n".encode())
    if dirty.strip():
        h.update(b"dirty\n" + subprocess.run(["git", "diff", "HEAD", "--", *RUNTIME_INPUTS], cwd=ROOT, capture_output=True, check=True).stdout)
    # Çalışma ağacındaki içerik (işlenmemiş değişiklik dahil), sürüm satırı hariç.
    h.update(f"{ZON}\n".encode() + _zon_without_version().encode())
    return h.hexdigest()[:20]


def names(optimize):
    asset = bootstrap.host_asset()
    if optimize not in SLUG:
        die(f"bilinmeyen mod: {optimize}")
    key = runtime_key(optimize, asset)
    base = f"noxrt-{asset}-{SLUG[optimize]}-{key}"
    return asset, key, abi_hash(), base


def excluded(rel):
    return any(rel == e or rel.startswith(e + "/") for e in EXCLUDE)


def collect_files():
    zo = os.path.join(ROOT, "zig-out")
    files = []
    for top in ("lib", "wasm-rt-fast/lib"):
        d = os.path.join(zo, top)
        if not os.path.isdir(d):
            continue
        for dp, dns, fns in os.walk(d):
            dns.sort()
            for fn in sorted(fns):
                full = os.path.join(dp, fn)
                rel = os.path.relpath(full, zo).replace(os.sep, "/")
                if not excluded(rel) and os.path.isfile(full) and not os.path.islink(full):
                    files.append(rel)
    return files


def cmd_key(a):
    asset, key, abi, base = names(a.optimize)
    print(f"asset {asset}\nabi_hash {abi}\nkey {key}\ntag runtime-{abi}\nname {base}")


REQUIRED_FILES = ("lib/noxrt.o", "lib/noxrt-wasm32-wasi.o", "lib/noxrt-wasm32-freestanding.o", "lib/compiler-rt-wasm32.a",
                  "wasm-rt-fast/lib/noxrt-wasm32-freestanding-asyncify.o")


def cmd_pack(a):
    asset, key, abi, base = names(a.optimize)
    zo = os.path.join(ROOT, "zig-out")
    # Paketin eksiksizliği: `wasm-rt` varsayılan `install`a bağlı değildir; unutulursa wasm hedef testleri CI'da çalışma zamanı bulamaz.
    for rel in REQUIRED_FILES:
        if not os.path.isfile(os.path.join(zo, rel)):
            die(f"zig-out/{rel} yok; önce: zig build -Doptimize={a.optimize} wasm-rt wasm-rt-fast install")
    os.makedirs(a.out, exist_ok=True)
    files = collect_files()
    manifest = {"format": 1, "asset": asset, "optimize": a.optimize, "cpu": CPU[asset], "zig": ZIG_VERSION, "abi_hash": abi,
                "key": key, "commit": bootstrap.source_commit(), "files": {}}
    for rel in files:
        manifest["files"][rel] = bootstrap.sha256_file(os.path.join(zo, rel))
    archive = os.path.join(a.out, base + ".tar.gz")
    with tarfile.open(archive, "w:gz", compresslevel=6) as t:
        for rel in files:
            ti = t.gettarinfo(os.path.join(zo, rel), arcname=rel)
            ti.uid = ti.gid = 0
            ti.uname = ti.gname = ""
            ti.mtime = 0
            with open(os.path.join(zo, rel), "rb") as fh:
                t.addfile(ti, fh)
    manifest["archive"] = os.path.basename(archive)
    manifest["archive_sha256"] = bootstrap.sha256_file(archive)
    with open(os.path.join(a.out, base + ".manifest.json"), "w") as fh:
        json.dump(manifest, fh, indent=1, sort_keys=True)
        fh.write("\n")
    with open(archive + ".sha256", "w") as fh:
        fh.write(f"{manifest['archive_sha256']}  {manifest['archive']}\n")
    print(f"paket: {archive} ({os.path.getsize(archive)} bayt, {len(files)} dosya)\ntag runtime-{abi}")


def download(url, dest):
    tmp = dest + ".part"
    try:
        with urllib.request.urlopen(url, timeout=600) as r, open(tmp, "wb") as out:
            shutil.copyfileobj(r, out)
    except urllib.error.HTTPError as e:
        if os.path.exists(tmp):
            os.remove(tmp)
        if e.code == 404:
            return False
        raise
    except urllib.error.URLError as e:  # file:// aynası: eksik dosya
        if os.path.exists(tmp):
            os.remove(tmp)
        if isinstance(e.reason, (FileNotFoundError, NotADirectoryError)):
            return False
        raise
    os.replace(tmp, dest)
    return True


def write_build_info(optimize, abi):
    asset = bootstrap.host_asset()
    with open(os.path.join(ROOT, "build.zig.zon"), encoding="utf-8") as fh:
        m = re.search(r'\.version\s*=\s*"([^"]+)"', fh.read())
    if not m:
        die("build.zig.zon: .version yok")
    text = (
        "# ÜRETİLMİŞ DOSYA (scripts/runtime_artifacts.py): elle düzenlemeyin, git'e eklenmez.\n"
        f'def version() -> str:\n    return "{m.group(1)}"\n\n'
        f'def commit() -> str:\n    return "{bootstrap.source_commit()}"\n\n'
        f'def zig() -> str:\n    return "{bootstrap.zig_version()}"\n\n'
        f'def target() -> str:\n    return "{ZIG_TARGET[asset]}"\n\n'
        f'def optimize() -> str:\n    return "{optimize}"\n\n'
        "# Aşama 7.1: runtime yapıt sözleşmesi — beklenen `shared/abi_layout.zig` ABI özeti (Zig `verifyRuntimeStamp` ile aynı).\n"
        f'def abi_hash() -> str:\n    return "{abi}"\n'
    )
    with open(os.path.join(ROOT, "selfhost", "build_info.nox"), "w", encoding="utf-8", newline="\n") as fh:
        fh.write(text)


def install_stdlib():
    for dest in (os.path.join(ROOT, "zig-out", "lib", "nox", "stdlib"), os.path.join(ROOT, "zig-out", "wasm-rt-fast", "lib", "nox", "stdlib")):
        if dest.find("wasm-rt-fast") >= 0 and not os.path.isdir(os.path.dirname(os.path.dirname(dest))):
            continue
        shutil.rmtree(dest, ignore_errors=True)
        shutil.copytree(os.path.join(ROOT, "stdlib"), dest, ignore=shutil.ignore_patterns(".DS_Store"))


def cmd_fetch(a):
    asset, key, abi, base = names(a.optimize)
    zo = os.path.join(ROOT, "zig-out")
    stamp = os.path.join(zo, "runtime.stamp")
    want_stamp = f"{base}\n"
    if not (os.path.isfile(stamp) and open(stamp).read() == want_stamp):
        url_base = os.environ.get("NOX_RUNTIME_URL_BASE", f"https://github.com/{REPO}/releases/download").rstrip("/")
        cache = os.path.join(zo, "runtime-cache")
        os.makedirs(cache, exist_ok=True)
        man_path = os.path.join(cache, base + ".manifest.json")
        arc_path = os.path.join(cache, base + ".tar.gz")
        print(f"çalışma zamanı paketi: {url_base}/runtime-{abi}/{base}.tar.gz", flush=True)
        if not download(f"{url_base}/runtime-{abi}/{base}.manifest.json", man_path):
            print(f"runtime_artifacts: yayımlanmış paket yok ({base}); Zig ile derleyin (zig build -Doptimize={a.optimize})", file=sys.stderr)
            return 3
        with open(man_path) as fh:
            man = json.load(fh)
        if man.get("key") != key or man.get("abi_hash") != abi or man.get("asset") != asset or man.get("optimize") != a.optimize:
            die(f"manifest bu ağaçla uyuşmuyor ({base})", 1)
        if not download(f"{url_base}/runtime-{abi}/{base}.tar.gz", arc_path):
            die(f"manifest var ama arşiv yok: {base}.tar.gz", 1)
        got = bootstrap.sha256_file(arc_path)
        if got != man.get("archive_sha256"):
            os.remove(arc_path)
            die(f"arşiv SHA256 uyuşmuyor: beklenen {man.get('archive_sha256')}, gelen {got}", 1)
        if a.require_attestation:
            verify_attestation(arc_path)
        for top in ("lib", "wasm-rt-fast"):
            shutil.rmtree(os.path.join(zo, top), ignore_errors=True)
        with tarfile.open(arc_path, "r:gz") as t:
            for m in t.getmembers():
                if not m.isfile() or m.name not in man["files"]:
                    die(f"arşivde beklenmeyen üye: {m.name}", 1)
        bootstrap.safe_extract(arc_path, zo)
        for rel, sha in man["files"].items():
            p = os.path.join(zo, rel)
            if not os.path.isfile(p) or bootstrap.sha256_file(p) != sha:
                die(f"dosya özeti uyuşmuyor: {rel}", 1)
        os.remove(arc_path)
        with open(stamp, "w") as fh:
            fh.write(want_stamp)
        print(f"doğrulandı: {len(man['files'])} dosya (abi {abi}, anahtar {key}, kaynak commit {man.get('commit')})")
    else:
        print(f"çalışma zamanı paketi güncel: {base}")
    install_stdlib()
    write_build_info(a.optimize, abi)
    return 0


# v2.2.223: derleme kaynağı imzası. SHA256 manifesti bozulmaya karşı korur; manifest ile arşiv aynı release'te durduğundan release'e yazabilen
# biri ikisini birlikte değiştirebilir. `runtime.yml` her arşivi `actions/attest-build-provenance` ile (Sigstore) imzalar; burada arşivin
# bu deponun `runtime.yml` iş akışında derlendiği `gh attestation verify` ile kanıtlanır. CI'da zorunludur (setup-nox), yerelde isteğe bağlı.
def verify_attestation(arc_path):
    gh = shutil.which("gh")
    if not gh:
        die("--require-attestation: `gh` bulunamadı (GitHub CLI gerekli)", 1)
    cmd = [gh, "attestation", "verify", arc_path, "--repo", REPO,
           "--signer-workflow", f"{REPO}/.github/workflows/runtime.yml"]
    print("+ " + " ".join(cmd), flush=True)
    r = subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True)
    if r.returncode != 0:
        os.remove(arc_path)
        die("derleme kaynağı imzası doğrulanamadı (paket bu deponun runtime.yml iş akışından gelmiyor ya da imzasız):\n"
            + (r.stdout + r.stderr).strip(), 1)
    print("derleme kaynağı imzası: doğrulandı (runtime.yml)", flush=True)


def run(cmd, **kw):
    print("+ " + " ".join(cmd), flush=True)
    cwd = kw.pop("cwd", ROOT)
    r = subprocess.run(cmd, cwd=cwd, **kw)
    if r.returncode != 0:
        die(f"komut başarısız (çıkış {r.returncode}): {' '.join(cmd)}", 1)


def cmd_setup(a):
    rc = cmd_fetch(a)
    if rc != 0:
        return rc
    return build_compiler(a.optimize, a.as_noxc, "1" if a.optimize == "Debug" else "2")


# v2.4.0: Zig derleyicisi kaldırıldı; yerel `sh scripts/build-noxc.sh` da bu yolu kullanır (çalışma zamanı + stdlib zig-out'ta kurulu, paket indirilmez).
# Her zaman iki aşama: test edilen derleyici bu ağacın kod üreteciyle bu ağacın çalışma zamanına derlenir. Tohum: NOX_SEED_NOXC (yerel bir `noxc`,
# ör. ağsız makinede ya da yayımlanmış tohumu olmayan bir ana makinede) yoksa scripts/seed.lock'taki yayımlanmış sürüm.
def cmd_compiler(a):
    return build_compiler(a.optimize, True, "2")


def build_compiler(optimize, as_noxc, default_stages):
    local_seed = os.environ.get("NOX_SEED_NOXC")
    if local_seed:
        if not os.path.isfile(local_seed):
            die(f"NOX_SEED_NOXC bulunamadı: {local_seed}", 1)
        seed, ver = os.path.abspath(local_seed), "yerel"
    else:
        seed, ver = bootstrap.fetch_release_seed()
    env = dict(os.environ, NOX_RESOURCE_DIR=os.path.join(ROOT, "zig-out"))
    bindir = os.path.join(ROOT, "zig-out", "bin")
    os.makedirs(bindir, exist_ok=True)
    noxc_nox = os.path.join(bindir, "noxc-nox")
    stage1 = os.path.join(bindir, "noxc-nox-stage1")
    # İki aşama (v2.2.223): tohumun (eski) kod üreteci yalnız stage1'i derler; test edilen noxc-nox'u bu ağacın kod üreteci (stage1) bu ağacın
    # çalışma zamanıyla derler. Böylece CI'daki derleyici ikilisi de "eski kod üreteci + yeni çalışma zamanı" karışımı olmaz. Yalnız ReleaseFast:
    # Debug çalışma zamanıyla bağlanan stage1, driver.nox'u ~25 dk'da derler; Debug kurulumu tek aşamadır (kod üreteci ↔ çalışma zamanı imza
    # uyumunu orada scripts/check_runtime_call_abi.py statik olarak denetler). NOX_SETUP_STAGES=1|2 ile zorlanabilir.
    # v2.7.0 (faz C): son aşama derleyicinin TEK tanımı olan selfhost/build.nox'u çalıştırır (noxc + noxlsp, `build_info` betiğin modülü).
    # Tohum build.nox çalıştırıcısına güvenilmez: ilk aşama `noxc build -o` ile doğrudan derlenir, `build_info`yu da bu betik yazar.
    write_build_info(optimize, abi_hash())
    stages = os.environ.get("NOX_SETUP_STAGES") or default_stages
    builder = seed
    # v2.8.4: Windows'ta `zig` yoksa tohum varsayılan olarak QBE (amd64_win) seçer; QBE'nin amd64 çıktısı derleyicinin kendi büyük
    # işlevlerini yanlış derliyor (stage1 `check driver.nox` → `DuplicateDefinition: nox_str_from_addr`; v2.8.3 Linux bulgusunun eşi).
    # Derleyici ikilileri her iki aşamada da LLVM (clang) ile derlenir; QBE backend'i test paketlerinde ayrıca sınanmaya devam eder.
    backend_args = ["--backend", "llvm"] if IS_WINDOWS else []
    if stages == "2":
        print(f"Nox derleyicisi: tohum noxc {ver} -> stage1 -> selfhost/build.nox -> noxc-nox + noxlsp-nox", flush=True)
        run([seed, "build", *backend_args, "-o", stage1, "selfhost/driver.nox"], env=env)
        builder = stage1 + EXE
    else:
        print(f"Nox derleyicisi: tohum noxc {ver} -> selfhost/build.nox -> noxc-nox + noxlsp-nox", flush=True)
    prefix = os.path.join(ROOT, "zig-out", "noxc-build")
    shutil.rmtree(prefix, ignore_errors=True)
    run([builder, "build", "--prefix", prefix, f"-Dcommit={bootstrap.source_commit()}", f"-Dzig={bootstrap.zig_version()}",
         f"-Druntime={optimize}", *(["-Dbackend=llvm"] if IS_WINDOWS else [])], env=env, cwd=os.path.join(ROOT, "selfhost"))
    for name in ("noxc", "noxlsp"):
        shutil.copy2(os.path.join(prefix, "bin", name + EXE), os.path.join(bindir, name + "-nox" + EXE))
    shutil.rmtree(prefix, ignore_errors=True)
    if stages == "2":
        os.remove(stage1 + EXE)
    if as_noxc:
        shutil.copy2(noxc_nox + EXE, os.path.join(bindir, "noxc" + EXE))
        shutil.copy2(os.path.join(bindir, "noxlsp-nox" + EXE), os.path.join(bindir, "noxlsp" + EXE))
    return 0


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("cmd", choices=("key", "pack", "fetch", "setup", "compiler", "build-info"))
    ap.add_argument("--optimize", default="ReleaseFast")
    ap.add_argument("--out", default=os.path.join(ROOT, "zig-out", "runtime-pack"))
    ap.add_argument("--as-noxc", action="store_true")
    ap.add_argument("--require-attestation", action="store_true",
                    default=os.environ.get("NOX_RUNTIME_REQUIRE_ATTESTATION") == "1",
                    help="indirilen arşivin runtime.yml derleme kaynağı imzasını gh ile doğrula (CI'da açık)")
    a = ap.parse_args()
    if a.cmd == "key":
        return cmd_key(a) or 0
    if a.cmd == "pack":
        return cmd_pack(a) or 0
    if a.cmd == "fetch":
        return cmd_fetch(a)
    if a.cmd == "build-info":
        write_build_info(a.optimize, abi_hash())
        return 0
    if a.cmd == "compiler":
        return cmd_compiler(a)
    return cmd_setup(a)


if __name__ == "__main__":
    sys.exit(main())
