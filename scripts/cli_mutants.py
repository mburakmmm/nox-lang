#!/usr/bin/env python3
"""Selfhost Aşama 5: `noxc-nox` sürücüsü (`selfhost/driver.nox`) için mutant turu (`cg_mutants.py` modeli).

Her mutant `driver.nox`un geçici bir kopyasında TAM BİR KEZ geçen `eski` metni `yeni` ile değiştirir, stage0 `noxc build` ile derler ve
`scripts/cli_diff.py`yi o ikiliyle (`--new`) çalıştırır. Kapı mutantı öldürmeli (VERDICT FAIL). Hayatta kalan mutant korpusta bir boşluktur.
Her dilim kendi mutantlarını EKLER (eskiler kalır).

Kullanım: scripts/cli_mutants.py [--only <ad>] [-j N]      Çıkış 0: hepsi öldü. Son satır `VERDICT: …`.
"""
import argparse
import concurrent.futures
import glob
import time
import os
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DRIVER = os.path.join(ROOT, "selfhost/driver.nox")
BUILD_INFO = os.path.join(ROOT, "selfhost/build_info.nox")
STAGE0 = os.path.join(ROOT, "zig-out/bin/noxc")

# (ad, eski, yeni)
MUTANTS = [
    # 5.0: yardım/sürüm
    ("help-tr-locale-order", 'keys: list[str] = ["LC_ALL", "LC_MESSAGES", "LANG"]', 'keys: list[str] = ["LANG", "LC_MESSAGES", "LC_ALL"]'),
    ("help-tr-empty-skip", 'if v != "":\n            return len(v) >= 2', 'if True:\n            return len(v) >= 2'),
    ("help-tr-case", 'v[0:2].lower() == "tr"', 'v[0:2] == "tr"'),
    ("help-en-line", '"  check <file.nox>      type-check only (no codegen/qbe/cc, fast feedback)",', '"  check <file.nox>      type-check only",'),
    ("help-tr-line", '"Ortak seçenekler:",', '"Ortak secenekler:",'),
    ("help-to-stdout", 'nox.os.write_stderr(help_text(cli.is_tr))', 'nox.os.write_stdout(help_text(cli.is_tr))'),
    ("version-stream", 'nox.os.write_stderr("noxc " + build_info.version() + "\\n")', 'nox.os.write_stdout("noxc " + build_info.version() + "\\n")'),
    ("build-info-key", '"\\ncommit: "', '"\\nrevision: "'),
    ("build-info-any-pos", 'if a == "--build-info":', 'if a == "--build-info" and False:'),
    ("version-alias-V", 'first == "--version" or first == "-V"', 'first == "--version"'),
    ("help-alias-h", 'first == "--help" or first == "-h"', 'first == "--help"'),
    ("bare-is-help", 'if len(args) == 0:\n        return "help"', 'if len(args) == 0:\n        return "legacy"'),
    ("helpable-sbom", '"search", "sbom"]', '"search"]'),
    ("helpable-dash-h", 'rest[0] == "--help" or rest[0] == "-h"', 'rest[0] == "--help"'),
    # 5.0: global ön geçiş
    ("deny-missing-msg", '"--deny-capability expects a comma-separated list of capabilities\\n"', '"--deny-capability expects a list\\n"'),
    ("deny-eq-strip", 'if arg.startswith("--deny-capability="):\n            cli.deny_capabilities = arg[len("--deny-capability="):len(arg)]\n            r = r + 1\n            continue', 'if False:\n            r = r + 1\n            continue'),
    ("selector-missing-msg", 'print_err(cli, flag + " expects \'zig\' or \'nox\'\\n")', 'print_err(cli, flag + " expects a value\\n")'),
    ("selector-bad-value", '" expects \'zig\' or \'nox\' (got \'" + value + "\')\\n"', '" expects \'zig\' or \'nox\'\\n"'),
    ("selector-zig-rc", 'print_err(cli, flag + " zig: noxc-nox has no " + what + " (use the stable noxc)\\n")\n        nox.os.exit(1)', 'print_err(cli, flag + " zig: noxc-nox has no " + what + " (use the stable noxc)\\n")\n        nox.os.exit(2)'),
    ("vfs-missing-msg", '"--vfs-dir expects a directory\\n"', '"--vfs-dir expects a path\\n"'),
    ("vfs-eq-strip", 'if arg.startswith("--vfs-dir="):', 'if arg.startswith("--vfs-dir=x"):'),
    ("color-red", "clio.nox", 'nox.os.write_stderr("\\x1b[31m" + msg + "\\x1b[0m")', 'nox.os.write_stderr("\\x1b[32m" + msg + "\\x1b[0m")'),
    ("no-color-ignored", 'if env_or_empty("NO_COLOR") != "":\n        return False', 'if False:\n        return False'),
    ("not-part-rc", 'print_err(cli, "noxc-nox: \'" + sub + "\' is not part of noxc-nox (use the stable noxc)\\n")\n        nox.os.exit(1)', 'print_err(cli, "noxc-nox: \'" + sub + "\' is not part of noxc-nox (use the stable noxc)\\n")\n        nox.os.exit(0)'),
    # 5.1a-2: sözdizimi tanısı, bayrak ayrıştırma, check hattı
    ("sr-caret-pad", "syntax_report.nox", "        pad = col - 1\n", "        pad = col\n"),
    ("sr-crlf", "syntax_report.nox", "    if end > start and int(src[end - 1]) == 13:", "    if False:"),
    ("sr-stale-diag", "syntax_report.nox", "if (not has_diag) or sb != cur_lo:", "if not has_diag:"),
    ("sr-sink-trunc", "syntax_report.nox", "SINK_BUF: int = 2048", "SINK_BUF: int = 4096"),
    ("sr-note-first", "syntax_report.nox", "        if has_note:\n            report(out, src, label, sl, sc, note)", "        if False:\n            report(out, src, label, sl, sc, note)"),
    ("sr-layout-quote", "syntax_report.nox", "        if is_layout(found):\n            q = \"\"", "        if False:\n            q = \"\""),
    ("sr-lex-msg", "syntax_report.nox", 'msg = "unterminated string"', 'msg = "unterminated str"'),
    ("bo-release", "buildopts.nox", '        elif arg == "--release":\n            o.backend = BACKEND_LLVM', '        elif arg == "--release":\n            o.backend = BACKEND_QBE'),
    ("bo-specialize-max", "buildopts.nox", "SPECIALIZE_MAX: int = 64", "SPECIALIZE_MAX: int = 65"),
    ("bo-threads-asyncify", "buildopts.nox", '            o.target = "wasm32-freestanding-threads"\n            o.has_target = True\n            asyncify = False', '            o.target = "wasm32-freestanding-threads"\n            o.has_target = True'),
    ("bo-llvm-g", "buildopts.nox", '        if debug_info:\n            clio.fail("-g (debug info)', '        if False:\n            clio.fail("-g (debug info)'),
    ("bo-wasm-zig-probe", "buildopts.nox", 'if cc_driver() != CC_ZIG and not probe_ok(["zig", "version"]):', "if cc_driver() != CC_ZIG:"),
    ("ck-thrown", "compile.nox", "    if typecheck.ck_result_thrown():", "    if n == 0:"),
    ("ck-deny-random", "compile.nox", 'elif name == "random":', 'elif name == "rand":'),
    ("ck-usage-color", "compile.nox", 'clio.eprint("usage: noxc check', 'clio.print_err("usage: noxc check'),
    ("ck-strict-spawn", "compile.nox", "typecheck.ck_set_strict_spawn_shared(o.strict_spawn_shared)", "typecheck.ck_set_strict_spawn_shared(False)"),
    ("ck-manifest-msg", "compile.nox", '"nox.json could not be read or is invalid ("', '"nox.json could not be read ("'),
    # `qt-android-mask` (Android maskesi → iOS): `check`te EŞDEĞER (denetleyici yalnız `mobile_mask != none`a bakar); 5.1c'de (mobil kod üretimi) geri eklenecek.
    # 5.1a-3: paket getirme dalı
    ("fe-insecure", "fetch.nox", 'raise FetchError("InsecureRepoSchemeRejected")', 'raise FetchError("UnsupportedRepoScheme")'),
    ("fe-unsupported", "fetch.nox", '        raise FetchError("UnsupportedRepoScheme")\n', '        raise FetchError("GitCommandFailed")\n'),
    ("fe-sha-len", "fetch.nox", "looks_like_sha: bool = len(ref) >= 7", "looks_like_sha: bool = len(ref) >= 8"),
    ("fe-sig-required", "fetch.nox", "    if require_signed_commit:\n        verify_commit_signature", "    if False:\n        verify_commit_signature"),
    ("fe-sig-fallback", "fetch.nox", "git verify-commit failed (the commit may be unsigned", "git verify-commit failed (the commit is unsigned"),
    ("cmp-locked-sha", "compile.nox", "            if locked.repo == req.repo:\n                fetch_ref = locked.resolved", "            if False:\n                fetch_ref = locked.resolved"),
    ("cmp-lock-keep", "compile.nox", "    for lp in lock.packages:\n        new_packages.append(lp)", "    for lp in lock.packages:\n        pass"),
    ("cmp-lock-changed", "compile.nox", "        lock_changed = True", "        lock_changed = False"),
    ("cmp-fetch-msg", "compile.nox", '"Fetching " + req.alias + " (" + req.repo + "@" + fetch_ref + ")"', '"Fetching " + req.alias + " (" + req.repo + ")"'),
    ("pg-fail", "progress.nox", 'eprint(" failed\\n")', 'eprint(" fail\\n")'),
    ("pj-lock-indent", "project.nox", 'out = out + "      \\"alias\\": "', 'out = out + "     \\"alias\\": "'),
    # `pj-lock-empty` (boş kilit biçimi): `check` yolunda ERİŞİLEMEZ (kilit yalnız getirme sonrası yazılır); 5.2'de (`delete`) geri eklenecek.
    ("pj-lock-required", "project.nox", "                if not (has[0] and has[1] and has[2] and has[3]):", "                if False:"),
]


# Aşama 5.1a-2 kapısı: CLI korpusu + `check_diff` alt kümesi (tip/sözdizimi/yükleyici fikstürleri; varsayılan, sıkı-spawn ve Android hedefi).
CHECK_SUBSET = ["tests/golden/typecheck_cases/*.nox", "tests/fixtures/parser_edge/*.nox", "tests/fixtures/ck_edge/**/*.nox", "tests/loader/**/*.nox"]
CHECK_FLAGS = ["", "--strict-spawn-shared", "--target android-arm64"]


def check_files():
    out = []
    for g in CHECK_SUBSET:
        for f in sorted(glob.glob(os.path.join(ROOT, g), recursive=True)):
            if f not in out:
                out.append(f)
    return out


def gate_env():
    # Mutant ikilisi geçici dizinde: stdlib/runtime'ı kendi konumundan değil depodan bulsun (referans `noxc` da `zig-out` kökünü kullanır).
    # Bu verilmezse her `check` satırı mutasyondan bağımsız farklanır ve kapı anlamsızlaşır (`null-baseline` bunu yakalar).
    menv = dict(os.environ)
    menv["NOX_RESOURCE_DIR"] = os.path.join(ROOT, "zig-out")
    return menv


def prepare_refs(work, files, inner_jobs):
    """Referans (`noxc`) sonuçları turda değişmez: bir kez hesaplanıp önbelleğe yazılır (her mutant yalnız kendi ikilisini koşar)."""
    env = gate_env()
    refs = {"cli": os.path.join(work, "ref-cli.pkl")}
    subprocess.run([sys.executable, os.path.join(ROOT, "scripts/cli_diff.py"), "--ref-cache", refs["cli"], "-j", str(os.cpu_count() or 4)], capture_output=True, env=env)
    for i, fl in enumerate(CHECK_FLAGS):
        refs[fl] = os.path.join(work, f"ref-check-{i}.pkl")
        subprocess.run([sys.executable, os.path.join(ROOT, "scripts/check_diff.py"), "--ref-cache", refs[fl], "--flags=" + fl, "-j", str(os.cpu_count() or 4)] + files, capture_output=True, env=env)
    return refs


def run_mutant(m, work, files, refs, inner_jobs):
    if len(m) == 3:
        name, old, new = m
        fname = "driver.nox"
    else:
        name, fname, old, new = m
    src = open(os.path.join(ROOT, "selfhost", fname), encoding="utf-8").read()
    n = src.count(old)
    if name == "null-baseline":
        n = 1
    if n != 1:
        return name, "HATA", f"eski metin {fname} içinde {n} kez geçiyor (tam 1 olmalı)"
    d = os.path.join(work, name)
    shutil.copytree(os.path.join(ROOT, "selfhost"), d, ignore=shutil.ignore_patterns("spike", "tests", "*.in"))
    try:
        with open(os.path.join(d, fname), "w", encoding="utf-8") as f:
            f.write(src.replace(old, new))
        exe = os.path.join(d, "noxc-nox")
        # Kapı yalnız davranışa bakar: `-O0` (`clang -O2` derleme süresinin ~%70'i; `cg_mutate` ile aynı ilke).
        benv = dict(os.environ)
        benv["NOX_CLANG_EXTRA"] = "-O0"
        b = subprocess.run([STAGE0, "build", "-o", exe, "driver.nox"], cwd=d, capture_output=True, text=True, env=benv)
        if b.returncode != 0:
            return name, "HATA", "derlenemedi: " + ((b.stdout + b.stderr).strip().splitlines() or ["?"])[-1]
        env = gate_env()
        r = subprocess.run([sys.executable, os.path.join(ROOT, "scripts/cli_diff.py"), "--new", exe, "--fail-fast", "--ref-cache", refs["cli"], "-j", str(inner_jobs)], capture_output=True, text=True, env=env)
        if r.returncode != 0:
            return name, "öldü", "cli_diff: " + (r.stdout.strip().splitlines() or [""])[0]
        for fl in CHECK_FLAGS:
            c = subprocess.run([sys.executable, os.path.join(ROOT, "scripts/check_diff.py"), "--nox", exe, "--fail-fast", "--ref-cache", refs[fl], "-j", str(inner_jobs), "--flags=" + fl] + files, capture_output=True, text=True, env=env)
            if c.returncode != 0:
                return name, "öldü", f"check_diff {fl!r}: " + (c.stdout.strip().splitlines() or [""])[0]
        return name, "HAYATTA", "cli_diff + check_diff geçti"
    finally:
        shutil.rmtree(d, ignore_errors=True)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--only", default="")
    ap.add_argument("--null", action="store_true", help="yalnız etkisiz mutant (taban) denetimi de koşsun")
    ap.add_argument("-j", type=int, default=max(1, (os.cpu_count() or 2) // 2), help="aynı anda derlenen/denetlenen mutant sayısı")
    ap.add_argument("--inner-jobs", type=int, default=2, help="mutant başına kapı paralelliği")
    a = ap.parse_args()
    if not os.path.exists(BUILD_INFO):
        print("VERDICT: FAIL (selfhost/build_info.nox yok; önce `zig build nightly`)")
        return 1
    sel = [m for m in MUTANTS if not a.only or m[0] == a.only]
    if a.null or not a.only:
        # Etkisiz mutant: kapı ancak değişmemiş kopya 0 farkla geçiyorsa anlamlıdır.
        sel = [("null-baseline", "driver.nox", "import clio\n", "import clio\n")] + sel
    work = tempfile.mkdtemp(prefix="nox-climut-")
    bad = 0
    try:
        with concurrent.futures.ThreadPoolExecutor(max_workers=a.j) as ex:
            files = check_files()
            t0 = time.time()
            refs = prepare_refs(work, files, a.inner_jobs)
            print(f"referans önbellekleri hazır ({time.time() - t0:.1f} sn)", flush=True)
            for name, status, info in ex.map(lambda m: run_mutant(m, work, files, refs, a.inner_jobs), sel):
                print(f"{status:8} {name}: {info}", flush=True)
                if name == "null-baseline":
                    if status != "HAYATTA":
                        bad += 1
                        print("    TABAN HATASI: değişmemiş kopya kapıdan geçmiyor; sonuçlar anlamsız")
                elif status != "öldü":
                    bad += 1
    finally:
        shutil.rmtree(work, ignore_errors=True)
    print(f"VERDICT: {'PASS' if bad == 0 else 'FAIL'} ({len(sel)} mutant, {len(sel) - bad} öldü, {bad} hayatta/hata)")
    return 0 if bad == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
