#!/usr/bin/env python3
"""Aşama 7.2b/7.2c (v2.2.213): hedef başına bağlama girdileri ("sysroot") üreticisi.

Kullanıcı makinesinde C kaynağı derlenmez; çapraz/wasm/freestanding bağlama yalnız `.ll`/`.s`ten `clang -c` ile üretilen nesne + önceden derlenmiş
runtime + hedefin CRT/libc/compiler-rt dosyalarını ister. Bu betik (Zig'in bulunduğu runtime derleme adımında; `zig build` bunu çağırır) her hedef
için Zig'in gerçek bağlayıcı çağrısını (`zig cc -v`) yakalar, Zig önbelleğinden/kütüphane dizininden gelen dosyaları `<out>/<varyant>/` altına kopyalar
ve bağlama tarifini `<out>/<varyant>/link-<tür>.txt` olarak yazar. Biçim: 1. satır bağlayıcı adı (`ld.lld` / `lld-link` / `wasm-ld` / `ld64.lld`),
sonraki her satır bir argüman; yer tutucular `{S}` (varyant dizini), `{OUT}` (çıktı), `{INPUTS}` (nesneler + runtime). Sürücüler (Zig
`compiler/main.zig` `crossLink`, Nox `selfhost/buildcmd.nox` `cross_link`) tarifi okuyup bağlayıcıyı doğrudan çalıştırır.

Kullanım: python3 scripts/gen_sysroots.py --zig <zig> --out <lib/sysroot> [--only VARYANT ...] [--force]
"""
import argparse, hashlib, os, re, shutil, subprocess, sys, tempfile

# varyant -> (zig hedef üçlüsü, ek cflags, ek bağlama argümanları, türler)
DESKTOP = {
    "noxrt-linux-x64": ("x86_64-linux-gnu", [], ["-lm"], ("exe", "shared")),
    "noxrt-linux-arm64": ("aarch64-linux-gnu", [], ["-lm"], ("exe", "shared")),
    "noxrt-linux-riscv64": ("riscv64-linux-musl", [], ["-lm", "-static"], ("exe",)),
    "noxrt-windows-x64": ("x86_64-windows-gnu", [], ["-lm", "-lntdll", "-lws2_32", "-lcrypt32"], ("exe", "shared")),
}
WASM = {
    "noxrt-wasm32-wasi": ("wasm32-wasi", [], []),
    "noxrt-wasm32-wasi-asyncify": ("wasm32-wasi", [], []),
    "noxrt-wasm32-wasi-threads": ("wasm32-wasi", ["-mcpu=generic+atomics+bulk_memory"], []),
    "noxrt-wasm32-freestanding": ("wasm32-freestanding", [], ["-Wl,--no-entry"]),
    "noxrt-wasm32-freestanding-asyncify": ("wasm32-freestanding", [], ["-Wl,--no-entry"]),
    "noxrt-wasm32-freestanding-threads": ("wasm32-freestanding", ["-mcpu=generic+atomics+bulk_memory"], ["-Wl,--no-entry"]),
}
FREESTANDING = {f"freestanding-{a}": f"{a}-freestanding-none" for a in ("x86_64", "aarch64", "riscv64")}
MACOS = {"noxrt-macos-arm64": ("aarch64-macos", "arm64"), "noxrt-macos-x64": ("x86_64-macos", "x86_64")}
LINKERS = ("ld.lld", "lld-link", "wasm-ld")
DROP_PREFIX = ("-PDB:", "-PDBALTPATH:", "-IMPLIB:")
DROP = {"-DEBUG"}


def zig_env(zig):
    out = subprocess.run([zig, "env"], capture_output=True, text=True, check=True).stdout
    get = lambda k: re.search(r'\.%s = "([^"]*)"' % k, out).group(1)
    return {"lib_dir": get("lib_dir"), "cache": get("global_cache_dir"), "version": get("version")}


def run(argv, cwd):
    r = subprocess.run(argv, cwd=cwd, capture_output=True, text=True)
    if r.returncode != 0:
        raise RuntimeError("komut başarısız: %s\n%s%s" % (" ".join(argv), r.stdout, r.stderr))
    return r.stdout + r.stderr


def link_line(text):
    for ln in text.splitlines()[::-1]:
        toks = ln.split()
        if toks and os.path.basename(toks[0]) in LINKERS and " -r " not in " %s " % ln:
            return toks
    raise RuntimeError("bağlayıcı satırı bulunamadı:\n" + text[-2000:])


def norm(p):
    return os.path.normcase(os.path.normpath(p))


class Copier:
    def __init__(self, dst, roots):
        self.dst, self.roots, self.names = dst, [norm(r) for r in roots], {}

    def owned(self, p):
        n = norm(p)
        return os.path.isabs(p) and os.path.isfile(p) and any(n.startswith(r + os.sep) for r in self.roots)

    def put(self, p):
        h = hashlib.sha256(open(p, "rb").read()).hexdigest()
        base = os.path.basename(p)
        name, i = base, 1
        while name in self.names and self.names[name] != h:
            name, i = "%d_%s" % (i, base), i + 1
        if name not in self.names:
            shutil.copyfile(p, os.path.join(self.dst, name))
            self.names[name] = h
        return "{S}/" + name


def recipe(toks, obj, out, cp):
    res = [os.path.basename(toks[0])]
    i = 1
    while i < len(toks):
        t = toks[i]
        if norm(t) == norm(obj) or os.path.basename(t) == os.path.basename(obj):
            res.append("{INPUTS}")
        elif t == "-o" and i + 1 < len(toks):
            res += ["-o", "{OUT}"]
            i += 1
        elif t.startswith("-OUT:"):
            res.append("-OUT:{OUT}")
        elif t in DROP or t.startswith(DROP_PREFIX):
            pass
        elif t == "--dynamic-linker" and i + 1 < len(toks):
            res += [t, toks[i + 1]]
            i += 1
        elif cp.owned(t):
            res.append(cp.put(t))
        else:
            m = re.match(r"^(-[A-Za-z]+:)(.+)$", t)
            res.append(m.group(1) + cp.put(m.group(2)) if m and cp.owned(m.group(2)) else t)
        i += 1
    if "{INPUTS}" not in res:
        raise RuntimeError("girdi nesnesi bağlayıcı satırında yok: " + " ".join(toks))
    # wasm-ld arşiv üyelerini okuduğu sırada çözer: Zig'in kendi bağlayıcısı arşivleri girdilerden önce verir, ama `wasm-ld`de wasi-libc'nin
    # erken çekilen bir üyesi (ör. threads varyantında `printf.o`) çalışma zamanının aynı adlı tanımıyla çakışır. Girdiler ilk arşivden önce gelir.
    if res[0] == "wasm-ld":
        res.remove("{INPUTS}")
        at = next((k for k, t in enumerate(res) if t.startswith("{S}/") and t.endswith(".a")), len(res))
        res.insert(at, "{INPUTS}")
    return res


def ar_single_object(path):
    """`ar` arşivindeki tek nesne üyesinin baytları (BSD `#1/<n>` uzun adları ve `__.SYMDEF`/`/` dizinleri atlanır)."""
    data = open(path, "rb").read()
    if not data.startswith(b"!<arch>\n"):
        raise RuntimeError("ar arşivi değil: " + path)
    i, objs = 8, []
    while i + 60 <= len(data):
        hdr = data[i:i + 60]
        name, size = hdr[0:16].decode().strip(), int(hdr[48:58].decode().strip())
        body = data[i + 60:i + 60 + size]
        if name.startswith("#1/"):
            n = int(name[3:])
            name, body = body[:n].rstrip(b"\0").decode(), body[n:]
        if not (name.startswith("__.SYMDEF") or name in ("/", "//")):
            objs.append(body)
        i += 60 + size + (size & 1)
    if len(objs) != 1:
        raise RuntimeError("%s: tek nesne üyesi bekleniyordu, %d bulundu" % (path, len(objs)))
    return objs[0]


def capture(zig, env, tmp, vdir, triple, cflags, largs, kind, src):
    cp = Copier(vdir, [env["cache"], env["lib_dir"]])
    c = os.path.join(tmp, "noxin.c")
    open(c, "w").write(src)
    obj = os.path.join(tmp, "noxin.o")
    run([zig, "cc", "-target", triple] + cflags + ["-c", c, "-o", obj], tmp)
    out = os.path.join(tmp, "noxout")
    argv = [zig, "cc", "-target", triple] + cflags + ["-O2", "-v", "-o", out, obj] + largs + (["-shared"] if kind == "shared" else [])
    return recipe(link_line(run(argv, tmp)), obj, out, cp), cp


def write_recipe(vdir, kind, rec):
    with open(os.path.join(vdir, "link-%s.txt" % kind), "w", newline="\n") as f:
        f.write("\n".join(rec) + "\n")


MAIN = "int main(void) { return 0; }\n"
LIBSRC = "int noxin_dummy(void) { return 0; }\n"
START = "void _start(void) { for (;;) {} }\n"


def gen(zig, env, outdir, only):
    todo = []
    for v, (t, cf, la, kinds) in DESKTOP.items():
        for k in kinds:
            todo.append((v, t, cf, la, k, MAIN if k == "exe" else LIBSRC))
    for v, (t, cf, la) in WASM.items():
        todo.append((v, t, cf, la, "exe", MAIN if "wasi" in t else LIBSRC))
    for v, t in FREESTANDING.items():
        todo.append((v, t, ["-ffreestanding"], ["-nostdlib", "-static"], "exe", START))
    made = set()
    for v, t, cf, la, k, src in todo:
        if only and v not in only:
            continue
        vdir = os.path.join(outdir, v)
        if v not in made:
            shutil.rmtree(vdir, ignore_errors=True)
            os.makedirs(vdir)
            made.add(v)
        with tempfile.TemporaryDirectory(prefix="noxsr_") as tmp:
            rec, _ = capture(zig, env, tmp, vdir, t, cf, la, k, src)
        write_recipe(vdir, k, rec)
        print("sysroot: %s link-%s (%d argüman)" % (v, k, len(rec) - 1))
    # macOS: Zig kendi Mach-O bağlayıcısını kullanır; tarif `ld64.lld` için elle kurulur (libSystem.tbd + compiler-rt Zig'den).
    for v, (t, arch) in MACOS.items():
        if only and v not in only:
            continue
        vdir = os.path.join(outdir, v)
        shutil.rmtree(vdir, ignore_errors=True)
        os.makedirs(os.path.join(vdir, "usr", "lib"))
        shutil.copyfile(os.path.join(env["lib_dir"], "libc", "darwin", "libSystem.tbd"), os.path.join(vdir, "usr", "lib", "libSystem.tbd"))
        with tempfile.TemporaryDirectory(prefix="noxsr_") as tmp:
            c = os.path.join(tmp, "noxin.c")
            open(c, "w").write(MAIN)
            txt = run([zig, "cc", "-target", t, "-O2", "-v", "-o", os.path.join(tmp, "noxout"), c], tmp)
            rt = [x for x in txt.split() if x.endswith("libcompiler_rt.a") and os.path.isfile(x)]
            pv = re.search(r"-platform_version macos (\S+) (\S+)", txt)
            if not rt or not pv:
                raise RuntimeError("macOS bağlama satırı çözümlenemedi:\n" + txt[-2000:])
            # Zig'in arşivi Apple `ld`nin istediği 8 bayt üye hizasını tutmaz; tek Mach-O üyesi `compiler_rt.o` olarak çıkarılır (bağlayıcı `-dead_strip` atar).
            open(os.path.join(vdir, "compiler_rt.o"), "wb").write(ar_single_object(rt[-1]))
        base = ["ld64.lld", "-arch", arch, "-platform_version", "macos", pv.group(1), pv.group(2), "-syslibroot", "{S}", "-dead_strip"]
        write_recipe(vdir, "exe", base + ["-o", "{OUT}", "{INPUTS}", "-lSystem", "{S}/compiler_rt.o"])
        write_recipe(vdir, "shared", base + ["-dylib", "-o", "{OUT}", "{INPUTS}", "-lSystem", "{S}/compiler_rt.o"])
        print("sysroot: %s link-exe/shared (ld64.lld)" % v)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--zig", default="zig")
    ap.add_argument("--out", required=True)
    ap.add_argument("--only", nargs="*", default=[])
    ap.add_argument("--force", action="store_true")
    a = ap.parse_args()
    env = zig_env(a.zig)
    me = hashlib.sha256(open(os.path.abspath(__file__), "rb").read()).hexdigest()
    stamp = "zig=%s script=%s only=%s\n" % (env["version"], me, ",".join(sorted(a.only)))
    sp = os.path.join(a.out, ".stamp")
    if not a.force and os.path.isfile(sp) and open(sp).read() == stamp:
        print("sysroot: güncel (%s)" % a.out)
        return 0
    os.makedirs(a.out, exist_ok=True)
    gen(a.zig, env, a.out, set(a.only))
    with open(sp, "w") as f:
        f.write(stamp)
    return 0


if __name__ == "__main__":
    sys.exit(main())
