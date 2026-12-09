#!/usr/bin/env python3
"""Codegen ↔ çalışma zamanı imza uyumu (v2.2.223): IR anlık görüntü korpusundaki (`tests/golden/ir_snapshots/**/*.ssa`) her harici
`nox_*` çağrısının argüman sayısı, argüman sınıfları (QBE `l`/`w`/`d`/`s`) ve dönüş sınıfı, çalışma zamanının `export fn` imzasıyla
(`project/native-runtime-symbols.tsv`, `scripts/gen_runtime_abi_manifest.py`) karşılaştırılır.

Neden: ABI damgası (`shared/abi_layout.zig`) yalnız bellek düzenini kapsar. Kod üreteci bir runtime işlevini yanlış sayıda/sınıfta
argümanla çağırırsa bağlama başarılı olur ve hata sessiz kalır (yanlış değer, bozuk yığın). Bu denetim aynı ağaçtaki kod üreteci ile
çalışma zamanının birbirine uyduğunu statik olarak kanıtlar.

Eşleme: f64→d, f32→s; i8..i32/u8..u32/c_int/c_uint/bool/c_char→w (QBE alt-sözcük sınıfları ub/sb/uh/sh de w sayılır); diğer her şey
(i64/u64/usize/isize, işaretçiler, işlev işaretçileri, opak tutamaçlar)→l. İmzalar Zig kaynağından dengeli parantezle okunur. `l` bir
tamsayıyı `w` parametresine geçirmek izinlidir (çağrılan alt 32 biti okur). Dönüş SIKI: 32 bit (`w`) dönen işlevin sonucu 64 bit (`=l`)
okunursa üst 32 bit ABI gereği tanımsızdır (negatif `i32` de yanlış genişler) — stdlib `extern def`i `-> i32` bildirip `int(...)` ile
genişletmelidir. void/noreturn → atama olmamalı. Aynı ad birden çok dosyada (yerel/wasm/freestanding uygulaması) varsa herhangi biriyle eşleşmek yeterlidir.
Değişken argümanlı (`...`) imzalarda yalnız sabit kısım denetlenir.

Kullanım: scripts/check_runtime_call_abi.py [-v]   (çıkış 1 = uyumsuz çağrı var)
"""
import glob
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TSV = os.path.join(ROOT, "project", "native-runtime-symbols.tsv")
W_TYPES = {"i8", "u8", "i16", "u16", "i32", "u32", "c_int", "c_uint", "bool", "c_char", "c_short", "c_ushort", "u1"}
CALL_RE = re.compile(r"^\s*(?:%[\w.]+\s*=([lwsd])\s+)?call \$(nox_\w+)\((.*)\)\s*$")


def split_top(s):
    out, depth, cur = [], 0, ""
    for c in s:
        if c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
        if c == "," and depth == 0:
            out.append(cur)
            cur = ""
        else:
            cur += c
    if cur.strip():
        out.append(cur)
    return [x.strip() for x in out if x.strip()]


def cls_of(zig_type):
    t = zig_type.strip()
    t = re.sub(r"^callconv\(\.c\)\s*", "", t)
    if t in ("f64", "c_longdouble"):
        return "d"
    if t == "f32":
        return "s"
    if t in W_TYPES:
        return "w"
    if t in ("void", "noreturn"):
        return ""
    return "l"


def zig_signature(path, line, name):
    """`export fn <name>(` imzasını kaynaktan dengeli parantezle okur (manifestin `params` sütunu iç içe işlev işaretçilerinde kırpılır)."""
    with open(os.path.join(ROOT, path), encoding="utf-8") as fh:
        src = fh.read()
    lines = src.split("\n")
    off = sum(len(x) + 1 for x in lines[:max(0, int(line) - 1)])
    at = src.find("fn " + name + "(", max(0, off - 2000))
    if at < 0:
        return None
    i = at + len("fn " + name + "(")
    depth, start = 1, i
    while i < len(src) and depth:
        if src[i] == "(":
            depth += 1
        elif src[i] == ")":
            depth -= 1
        i += 1
    params = src[start:i - 1]
    j = src.find("{", i)
    ret = re.sub(r"\s+", " ", src[i:j]).strip()
    return params, ret


def load_sigs():
    sigs = {}
    with open(TSV, encoding="utf-8") as fh:
        next(fh)
        for line in fh:
            cols = line.rstrip("\n").split("\t")
            name, path, ln = cols[0], cols[1], cols[2]
            sig = zig_signature(path, ln, name)
            if sig is None:
                continue
            params, ret = sig
            ps = split_top(re.sub(r"//[^\n]*", "", params))
            variadic = any(p.endswith("...") or p == "..." for p in ps)
            fixed = [p for p in ps if p != "..." and not p.endswith("...")]
            arg_cls = [cls_of(p.split(":", 1)[1] if ":" in p else p) for p in fixed]
            sigs.setdefault(name, []).append((arg_cls, variadic, cls_of(ret)))
    return sigs


def arg_classes(argstr):
    out = []
    for a in split_top(argstr):
        if a == "...":
            continue
        k = a.split()[0]
        out.append("w" if k in ("ub", "sb", "uh", "sh", "w") else k)
    return out


def arg_ok(got, want):
    # Tamsayı argümanını daha dar (`w`) bir parametreye geçirmek SysV/AAPCS'de zararsızdır: çağrılan yalnız alt 32 biti okur.
    return got == want or (got == "l" and want == "w")


def matches(sig, got_args, got_ret):
    arg_cls, variadic, r = sig
    if (len(got_args) < len(arg_cls)) if variadic else (len(got_args) != len(arg_cls)):
        return False
    if not all(arg_ok(g, w) for g, w in zip(got_args, arg_cls)):
        return False
    if r is None:
        return True
    if r == "":
        return got_ret is None
    return got_ret is None or got_ret == r


def main():
    verbose = "-v" in sys.argv[1:]
    sigs = load_sigs()
    files = sorted(glob.glob(os.path.join(ROOT, "tests/golden/ir_snapshots/**/*.ssa"), recursive=True))
    if not files:
        print("IR anlık görüntüsü yok")
        return 1
    bad = {}
    calls = 0
    checked = set()
    for f in files:
        with open(f, encoding="utf-8", errors="ignore") as fh:
            text = fh.read()
        defined = set(re.findall(r"function[^$\n]*\$(\w+)\(", text))
        for line in text.split("\n"):
            m = CALL_RE.match(line)
            if not m:
                continue
            ret, name, argstr = m.group(1), m.group(2), m.group(3)
            if name in defined or name not in sigs:
                continue  # programın kendi işlevi / runtime dışı (bağlama başarısız olur, ayrı denetlenir)
            calls += 1
            checked.add(name)
            got = arg_classes(argstr)
            if not any(matches(s, got, ret) for s in sigs[name]):
                key = (name, tuple(got), ret)
                bad.setdefault(key, os.path.relpath(f, ROOT))
    if bad:
        print("kod üreteci ↔ çalışma zamanı imza uyuşmazlığı:")
        for (name, got, ret), where in sorted(bad.items()):
            want = " | ".join("(%s)%s -> %s" % (", ".join(a), ", ..." if v else "", r if r is not None else "?") for a, v, r in sigs[name])
            print("  %s: çağrı (%s) -> %s; runtime %s  [örnek: %s]" % (name, ", ".join(got), ret or "-", want, where))
        print("Düzeltme: çağrıyı ya da `export fn` imzasını düzeltin; imza değiştiyse `python3 scripts/gen_runtime_abi_manifest.py --write`.")
        print("VERDICT: FAIL (%d çağrı, %d sembol, %d uyuşmazlık)" % (calls, len(checked), len(bad)))
        return 1
    if verbose:
        print("denetlenen semboller: " + " ".join(sorted(checked)))
    print("VERDICT: PASS (%d çağrı, %d sembol, %d dosya)" % (calls, len(checked), len(files)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
