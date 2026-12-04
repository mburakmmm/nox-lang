#!/usr/bin/env python3
"""Selfhost Aşama 5.1a: Nox modül yükleyicisi (`selfhost/loader.nox`, üretilmiş) için mutant turu (`cli_mutants.py` modeli).

Her mutant `selfhost/`un geçici bir kopyasında `loader.nox`ta TAM BİR KEZ geçen metni değiştirir, `loader_dump`ı derler ve `scripts/loader_diff.py --nox`
ile koşar; kapı mutantı öldürmeli. Korpus: yükleyiciye özgü fikstürler (`tests/loader`) + içe aktarma yoğun golden/stdlib örneklemi.
Kullanım: scripts/loader_mutants.py [--only <ad>] [-j N]    Son satır `VERDICT: …`.
"""
import argparse
import concurrent.futures
import glob
import os
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
STAGE0 = os.path.join(ROOT, "zig-out/bin/noxc")

MUTANTS = [
    ("listcomp-genexpr-default", "return mk_Expr_list_comp(d, mk_ListComp(d, el, co.st, co.n, -1, 0))", "return mk_Expr_list_comp(d, mk_ListComp(d, el, co.st, co.n, -1, 1))"),
    ("comp-for-shadow", "            if vn in cur:\n                cur = mclone_minus(cur, [vn])", "            if False:\n                cur = mclone_minus(cur, [vn])"),
    ("lambda-shadow", "        for pn in params:\n            if pn in cur:", "        for pn in params:\n            if False:"),
    ("shadowed-map", "    if not anyb:\n        return m", "    if True:\n        return m"),
    ("var-alias-once", "        if local in L.aliased:\n            continue", "        if False:\n            continue"),
    ("canon-nox", 'ok: bool = not (len(name) == 0 or name == alias or name == "nox")', "ok: bool = not (len(name) == 0 or name == alias)"),
    ("pkg-rel-alias", 'alias2: str = "__nox_pkg_" + own + "__" + segs[0]', 'alias2: str = "__nox_pk_" + own + "__" + segs[0]'),
    ("dep-from-rename", "                    if local in rename_map:\n                        continue", "                    if True:\n                        continue"),
    ("renamed-span-zero", "    return mk_Span(d, 0, 0, 0, 0, 0, 0)", "    return mk_Span(d, 0, 0, 1, 0, 0, 0)"),
    ("dotted-pkg", "    return mm + name[dot:len(name)]", "    return name"),
    ("funcdef-line-drop", "nls, nln, 0, 0, 0, 0)", "nls, nln, 0, 0, 0, 1)"),
    ("pkg-src-layout", 'c2: str = root + "/src/" + r + ".nox"', 'c2: str = root + "/lib/" + r + ".nox"'),
    ("vars-reg-key", 'L.vars_reg[joined + "\\x00" + ovn]', "L.vars_reg[ovn]"),
    ("class-attr-name", '"__nox_cls_" + cls + "_" + can', '"__nox_cls_" + can'),
    ("qualified-te", '        if not mm.startswith("__nox_pkg_"):\n            return cp_TypeExpr(d, s, te)', "        if True:\n            return cp_TypeExpr(d, s, te)"),
    ("call-flags-drop", "return mk_Call(d, callee, ast_, an, 0, 0,", "return mk_Call(d, callee, ast_, an, 1, 0,"),
    ("gc-name-rename", "        if gname in m:\n            gname = m[gname]\n        gr: int = snew(d, gname)\n        return mk_Expr_generic_construct", "        gr: int = snew(d, gname)\n        return mk_Expr_generic_construct"),
    ("legacy-exists", "segs[0] == cur_own_name and not legacy_exists:", "segs[0] == cur_own_name:"),
    ("export-list", "            if ex >= 0:\n                L.exports.append(ex)\n                continue", "            if False:\n                L.exports.append(ex)\n                continue"),
    ("core-first", "    for c in extra_core:\n        L.out.append(c)", "    for c in extra_core:\n        pass"),
    ("stdlib-mangle", '        out = out + s + "_"', '        out = out + s + "."'),
    ("var-decl-class-attr-excluded", 'if sm.n[p2 + 4] < 0 and vnm != "__all__":', 'if vnm != "__all__":'),
]

REF_CACHE = [""]

CORPUS = ["tests/loader/**/*.nox", "tests/golden/codegen_cases/*import*.nox", "tests/golden/codegen_cases/*module*.nox", "tests/golden/codegen_cases/from_*.nox",
          "tests/golden/codegen_cases/*class*.nox", "stdlib/nox/*.nox", "examples/**/*.nox"]


def corpus():
    out = []
    for g in CORPUS:
        for f in sorted(glob.glob(os.path.join(ROOT, g), recursive=True)):
            if f not in out:
                out.append(f)
    return out


def run_mutant(m, work, files):
    name, old, new = m
    src = open(os.path.join(ROOT, "selfhost/loader.nox"), encoding="utf-8").read()
    n = src.count(old)
    if name == "null-baseline":
        n = 1
    if n != 1:
        return name, "HATA", f"eski metin {n} kez geçiyor"
    d = os.path.join(work, name)
    shutil.copytree(os.path.join(ROOT, "selfhost"), d, ignore=shutil.ignore_patterns("spike", "tests", "*.in"))
    with open(os.path.join(d, "loader.nox"), "w", encoding="utf-8") as f:
        f.write(src.replace(old, new))
    exe = os.path.join(d, "loader_dump")
    try:
        # Kapı yalnız davranışa bakar: `-O0` (`cg_mutate`/`cli_mutants` ile aynı ilke).
        benv = dict(os.environ)
        benv["NOX_CLANG_EXTRA"] = "-O0"
        b = subprocess.run([STAGE0, "build", "-o", exe, "loader_dump.nox"], cwd=d, capture_output=True, text=True, env=benv)
        if b.returncode != 0:
            return name, "HATA", "derlenemedi: " + (b.stdout + b.stderr).strip().splitlines()[-1]
        r = subprocess.run([sys.executable, os.path.join(ROOT, "scripts/loader_diff.py"), "--nox", exe, "-j", "2", "--fail-fast", "--ref-cache", REF_CACHE[0]] + files, capture_output=True, text=True)
        last = (r.stdout.strip().splitlines() or [""])[-2:]
        return name, ("HAYATTA" if r.returncode == 0 else "öldü"), " | ".join(last)
    finally:
        shutil.rmtree(d, ignore_errors=True)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--only", default="")
    ap.add_argument("-j", type=int, default=max(1, (os.cpu_count() or 2) // 4))
    a = ap.parse_args()
    sel = [m for m in MUTANTS if not a.only or m[0] == a.only]
    if not a.only:
        # Etkisiz mutant: kapı ancak değişmemiş kopya 0 farkla geçiyorsa anlamlıdır.
        sel = [("null-baseline", "import nox.fs\n", "import nox.fs\n")] + sel
    files = corpus()
    work = tempfile.mkdtemp(prefix="nox-ldmut-")
    # Zig dökümleri turda değişmez: bir kez hesaplanır (her mutant yalnız kendi ikilisini koşar).
    REF_CACHE[0] = os.path.join(work, "ref-loader.pkl")
    subprocess.run([sys.executable, os.path.join(ROOT, "scripts/loader_diff.py"), "--ref-cache", REF_CACHE[0]] + files, capture_output=True)
    bad = 0
    try:
        with concurrent.futures.ThreadPoolExecutor(max_workers=a.j) as ex:
            for name, status, info in ex.map(lambda m: run_mutant(m, work, files), sel):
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
