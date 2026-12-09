#!/usr/bin/env python3
"""Aşama 7.6: `noxc bindgen` (Zig, referans) ↔ `noxc-nox bindgen` (selfhost/bindgen.nox) bayt paritesi.

Her durum iki ikiliyle, her biri kendi boş geçici çalışma dizininde çalıştırılır; karşılaştırılan: çıkış kodu, stderr (geçici dizin `{tmp}`e
normalleşir) ve çalışma dizininde oluşan her dosyanın içeriği (`.nox` binding'i, `_shim.c`; `_shim.o` nesneleri derleyici çıktısı olduğundan yalnız
varlıkları karşılaştırılır). Korpus: birim düzeyi kaynak parçaları (Zig `bindgen.zig` testleri), depodaki gerçek başlıklar (yyjson, nox_*.h,
tree-sitter), platform SDK'sının sistem başlıkları (öneksiz ve önekli), `--config` (bindgen.json) varyantları ve hata yolları.

Kullanım: scripts/bindgen_diff.py [--ref BIN] [--new BIN] [-v] [--only SUBSTR]
Çıkış: 0 fark yoksa, 1 varsa. Son satır: `VERDICT: …`.
"""
import argparse
import os
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# Zig `bindgen.zig` birim testlerinin kaynak parçaları (başlık dosyası olarak; `generateFromText`in `all_in_target` yolu CLI'da linemarker'la sağlanır).
SNIPPETS = {
    "basic": "typedef unsigned int u32_t;\ntypedef struct foo foo;\ntypedef enum { RED, GREEN = 5, BLUE } color;\nint add(int a, long b);\nfoo *foo_new(const char *name, size_t n);\nvoid foo_free(foo *f);\ncolor pick(void);\ndouble scale(double x, u32_t k);\nconst char *foo_name(const foo *f);\n",
    "inline": "typedef struct doc doc;\nstatic inline int doc_len(const doc *d) { int n = 0; while (d) { n++; } return n; }\nfloat halve(float x);\nint in(int from, int to);\nint ok(int x);\n",
    "byvalue": "typedef struct { int x; int y; } vec;\nvec vec_add(vec a, vec b);\nint logf2(const char *fmt, ...);\nlong double big(long double x);\ntypedef int (*cmp_fn)(const void *, const void *);\nvoid sort_it(void *base, int n, cmp_fn cmp);\nvoid apply(int (*cb)(int), int v);\nint total(int xs[], int n);\n",
    "consts": "typedef unsigned int xx_flag;\nstatic const xx_flag XX_READ_NOFLAG = 0;\nstatic const xx_flag XX_READ_STOP = (1 << 1);\nstatic const xx_flag XX_READ_BOTH = XX_READ_STOP | 4;\nenum xx_type { XX_NONE = 0, XX_RAW = 1 };\n#define XX_VERSION_MAJOR 0\n#define XX_VERSION_HEX ((XX_VERSION_MAJOR << 16) | 0x0a)\n#define XX_NAME \"xx\"\n#define XX_FN(x) ((x)+1)\n#define OTHER_THING 7\n#define XX_NEG (-5)\n#define XX_TERN (XX_VERSION_MAJOR ? 1 : 2)\n#define XX_CHR 'a'\n#define XX_ESC '\\n'\n#define XX_DIV (-7 / 2)\n#define XX_MOD (-7 % 2)\n#define XX_SHR (-9 >> 1)\n#define XX_NOT (!0 + ~5)\n#define XX_CAST ((int)3 + (unsigned long)4)\n#define XX_OCT 0755\n#define XX_BIN 0b1011\n#define XX_BIG 0xFFFFFFFFFFFFFFFFULL\n#define XX_HI (1ULL << 62)\n#define XX_OVF (1ULL << 63)\n#define XX_FLOAT 1.5\n#define XX_CMP ((3 < 4) && (5 >= 5) || 0)\n#define XX_SELF XX_SELF\n#define XX_LOOPA XX_LOOPB\n#define XX_LOOPB XX_LOOPA\n#define XX_BITS (0xF0 & 0x3C ^ 0x01 | 0x100)\n#define XX_PREC (1 ^ 3 & 2)\n#define XX_PREC2 (6 & 3 == 3)\n#define XX_PREC3 (1 | 6 ^ 3)\n#define XX_PREC4 (1 + 2 << 3 - 1)\n",
    "structs": "typedef struct { int x; int y; } vec;\nvec vec_add(vec a, vec b);\nstruct node { int id; const char *name; double w[3]; struct node *next; unsigned flag : 3; union { int i; float f; }; vec pos; const int fixed; vec arr[2]; struct node *kids[4]; };\nextern int counter;\nextern const char *const version;\nextern double table[4];\nextern float ratio;\nunion u { int a; double b; };\nunion u u_make(int a);\n",
    "abi": "#define __SIZEOF_LONG__ 4\n#define __CHAR_UNSIGNED__ 1\nlong f(long x, char c, long long y);\n",
    "c23bool": "__attribute__((visibility(\"default\"))) bool flag_set(const char *name, bool on);\nstatic inline bool is_on(void) { return 1; }\n",
    "classes": "typedef struct { float x; float y; } vec2;\nvec2 vec2_add(vec2 a, vec2 b);\nfloat vec2_len(vec2 a);\nint vec_open(const char *p, int flags);\nvoid vec2_scale(vec2 *v, double k);\nvec2 *vec2_clone(const vec2 *v);\n",
    "callbacks": "typedef int (*visit_fn)(void *ud, int x);\nvoid walk(visit_fn cb, void *ud);\nvoid walk2(void *ud, int (*cb)(int x, void *ud));\nvoid walk3(void (*cb)(const void *k, void *ud, int n), void *ctx, int n);\nvoid noud(int (*cb)(int));\nvoid fcb(float (*cb)(void *ud), void *ud);\ntypedef void (*evt)(void *ud, double v);\nvoid on_event(evt cb, void *ud);\n",
    "wide": "#include <stdint.h>\ndouble _Complex cmul(double _Complex a, double _Complex b);\nfloat _Complex cf(float _Complex a);\n__int128 i128_add(__int128 a, __int128 b);\nunsigned __int128 u128_id(unsigned __int128 a);\nlong double ld(long double x);\nstruct w { double _Complex z; __int128 big; long double q; };\nextern __int128 gbig;\n",
    "variadic": "int my_printf(const char *fmt, ...);\nint my_log(int lvl, const char *fmt, ...);\nvoid my_v(...);\n",
    "opaque": "typedef struct db db;\ntypedef struct stmt db_stmt;\nint db_open(const char *path, db **out);\ndb *db_connect(const char *path);\nvoid db_close(db *d);\nint db_exec(db *d, const char *sql);\ndb_stmt *db_prepare(db *d, const char *sql);\nint db_stmt_step(db_stmt *s);\nvoid db_stmt_finalize(db_stmt *s);\nconst char *db_errmsg(db *d);\n",
    "reserved": "int print(int len, int str);\nint lambda(int yield, int pass);\nstruct in { int from; int as; };\nint def(void);\nenum { None = 1, True = 2, main = 3 };\n#define class 5\n",
    "decls": "typedef int arr3[3];\ntypedef int (*fp)(int);\nint (*get_fp(void))(int);\nint m2(int a[static 3], int b[const]);\nstatic const int SC = sizeof(int);\n_Static_assert(1, \"x\");\nint x1 = 3, x2;\nconst int cx = 4;\nstatic int hidden;\nint body(int a) { return a + 1; }\nstruct fwd;\nstruct fwd *use_fwd(struct fwd *f);\ntypedef struct { char buf[16]; unsigned char raw[8]; const char *names[2]; } holder;\nint takes_holder(holder *h);\nvoid *__attribute__((malloc)) mk(unsigned long n) __attribute__((alloc_size(1)));\nint __cdecl winish(int a);\nint garbage + ;\nenum e2 { E2A = 1 << 2, E2B = E2A * 3, E2C = sizeof(int), E2D };\ntypedef enum { K0 = -2, K1, K2 = 'z' } kk;\nunsigned short us(unsigned short a, signed char b, unsigned char c, short s);\nlong long ll(unsigned long long a);\n_Bool bb(_Bool b);\nvoid vv(void);\nint *pp(int **q, const int *r);\nsize_t sz(ssize_t a, ptrdiff_t b, intptr_t c, uintptr_t d, off_t e, time_t f, int8_t g, uint64_t h);\n__builtin_va_list vl(void);\ntypeof(int) tof(int a);\nint kr();\nint nested_paren((x));\n",
}

CONFIGS = {
    "variadic": '{"variadic":[{"function":"my_printf","name":"my_printf_s","args":["str"]},{"function":"my_printf","name":"my_printf_i","args":["int","long","double","ptr","size"]},{"function":"my_log","name":"my_log_x","args":["bogus"]}],"long_double":"f64"}',
    "wide_f64": '{"long_double":"f64","unchecked_accessors":true}',
    "opaque": '{"classes":[{"record":"db","free":"db_close"},{"record":"db_stmt","free":"db_stmt_finalize"},{"record":"nope","free":"nope_free"}],"owned_returns":["db_connect","db_prepare"],"event_callbacks":["on_event"]}',
    "callbacks_evt": '{"event_callbacks":["on_event","walk"]}',
    "bad_json": '{"variadic": [',
    "bad_type": '{"variadic": 3}',
    "missing_field": '{"classes":[{"record":"x"}]}',
    "unknown_fields": '{"whatever": {"a": [1, 2.5e-3, null, true]}, "long_double": "f32"}',
    "dup_field": '{"long_double": "f64", "long_double": "f64"}',
    "null_field": '{"event_callbacks": null}',
    "no_args": '{"variadic":[{"function":"my_printf","name":"x"}]}',
    "not_object": '[1, 2]',
    "trailing": '{"long_double": "f64"} x',
    "bad_lit": '{"unchecked_accessors": tru}',
    "eof_lit": '{"unchecked_accessors": tr',
    "bad_num": '{"x": 01}',
    "bad_esc": '{"x": "a\\q"}',
    "trailing_comma": '{"long_double": "f64",}',
    "empty": '',
    "ws_only": '  \n ',
    "nested_dup": '{"classes":[{"record":"db","record":"db","free":"f"}]}',
    "bool_type": '{"unchecked_accessors": "yes"}',
    "args_type": '{"variadic":[{"function":"f","name":"g","args":[1]}]}',
}


def sdk_include() -> str:
    try:
        sdk = subprocess.run(["xcrun", "--show-sdk-path"], capture_output=True, text=True).stdout.strip()
        if sdk:
            return os.path.join(sdk, "usr", "include")
    except OSError:
        pass
    return "/usr/include"


def cases():
    out = []
    for name in SNIPPETS:
        out.append((f"snip:{name}", [f"{{tmp}}/{name}.h", "--lib", "libx", "--no-compile"], {f"{name}.h": SNIPPETS[name]}))
        out.append((f"snip:{name}:noclasses", [f"{{tmp}}/{name}.h", "--lib", "libx", "--no-compile", "--no-classes", "-o", "{tmp}/raw.nox"], {f"{name}.h": SNIPPETS[name]}))
    out.append(("snip:consts:prefix", ["{tmp}/consts.h", "--lib", "libx", "--no-compile", "--prefix", "xx_"], {"consts.h": SNIPPETS["consts"]}))
    out.append(("snip:consts:multiprefix", ["{tmp}/consts.h", "--lib", "libx", "--no-compile", "--prefix", "XX_READ,other_,,"], {"consts.h": SNIPPETS["consts"]}))
    out.append(("snip:reserved:prefix", ["{tmp}/reserved.h", "--lib", "libx", "--no-compile", "--prefix", "c,m,N,T"], {"reserved.h": SNIPPETS["reserved"]}))
    for cname, cfg in CONFIGS.items():
        src = "variadic" if cname == "variadic" else ("opaque" if cname == "opaque" else ("callbacks" if cname == "callbacks_evt" else "wide"))
        out.append((f"config:{cname}", [f"{{tmp}}/{src}.h", "--lib", "libx", "--no-compile", "--config", "{tmp}/bindgen.json"], {f"{src}.h": SNIPPETS[src], "bindgen.json": cfg}))
    out.append(("config:missing_file", ["{tmp}/basic.h", "--lib", "libx", "--config", "{tmp}/nope.json"], {"basic.h": SNIPPETS["basic"]}))
    # derlenen kabuk (cc gerçekten çalışır; nesne dosyası varlığı karşılaştırılır)
    out.append(("compile:inline", ["{tmp}/inline.h", "--lib", "libx", "--shim", "{tmp}/s.c", "--shim-lib", "{tmp}/s.o", "-D", "FOO=1", "-I{tmp}"], {"inline.h": SNIPPETS["inline"]}))
    out.append(("compile:structs", ["{tmp}/structs.h", "--lib", "libx", "-o", "{tmp}/st.nox"], {"structs.h": SNIPPETS["structs"]}))
    out.append(("compile:fail", ["{tmp}/inline.h", "--lib", "libx", "--cc", "cc", "-D", "doc_len=("], {"inline.h": SNIPPETS["inline"]}))
    # depodaki gerçek başlıklar
    for rel, prefix in [("third_party/yyjson/yyjson.h", "yyjson"), ("include/nox_embed.h", "nox"), ("include/nox_host.h", "nox"), ("include/nox_nni.h", ""),
                        ("editors/tree-sitter-nox/src/tree_sitter/parser.h", ""), ("editors/tree-sitter-nox/src/tree_sitter/array.h", "")]:
        args = [os.path.join(ROOT, rel), "--lib", "libz", "--no-compile", "-o", "{tmp}/out.nox"]
        if prefix:
            args += ["--prefix", prefix]
        out.append((f"repo:{rel}:{prefix or '-'}", args, {}))
    out.append(("repo:yyjson:noprefix", [os.path.join(ROOT, "third_party/yyjson/yyjson.h"), "--lib", "libz", "--no-compile", "-o", "{tmp}/o.nox"], {}))
    # sistem başlıkları
    inc = sdk_include()
    for h, prefix in [("stdio.h", ""), ("stdio.h", "f"), ("stdlib.h", ""), ("string.h", "str,mem"), ("math.h", ""), ("math.h", "sin,cos,M_,FP_"), ("time.h", ""),
                      ("pthread.h", "pthread"), ("sys/socket.h", ""), ("sys/stat.h", ""), ("zlib.h", "z,Z_,deflate,inflate"), ("sqlite3.h", "sqlite3,SQLITE_"),
                      ("signal.h", ""), ("errno.h", "E"), ("fcntl.h", "O_,F_,open"), ("limits.h", "INT,LONG,CHAR,UINT"), ("stdint.h", "INT,UINT,SIZE"),
                      ("dirent.h", ""), ("netdb.h", ""), ("locale.h", ""), ("setjmp.h", ""), ("wchar.h", "w"), ("complex.h", "c"), ("iconv.h", "iconv"),
                      ("regex.h", "reg,REG_"), ("termios.h", ""), ("unistd.h", "")]:
        path = os.path.join(inc, h)
        if not os.path.exists(path):
            continue
        args = [path, "--lib", "c", "--no-compile", "-o", "{tmp}/sys.nox"]
        if prefix:
            args += ["--prefix", prefix]
        out.append((f"sys:{h}:{prefix or '-'}", args, {}))
    # hata yolları
    out.append(("err:noargs", [], {}))
    out.append(("err:help", ["--help"], {}))
    out.append(("err:h", ["-h"], {}))
    out.append(("err:nolib", ["{tmp}/basic.h"], {"basic.h": SNIPPETS["basic"]}))
    out.append(("err:missingval", ["{tmp}/basic.h", "--lib"], {"basic.h": SNIPPETS["basic"]}))
    out.append(("err:unknown", ["{tmp}/basic.h", "--lib", "x", "--frob"], {"basic.h": SNIPPETS["basic"]}))
    out.append(("err:extra", ["{tmp}/basic.h", "{tmp}/other.h", "--lib", "x"], {"basic.h": SNIPPETS["basic"]}))
    out.append(("err:nofile", ["{tmp}/nope.h", "--lib", "x"], {}))
    out.append(("err:badcc", ["{tmp}/basic.h", "--lib", "x", "--cc", "/nonexistent/cc"], {"basic.h": SNIPPETS["basic"]}))
    out.append(("default-out", ["{tmp}/basic.h", "--lib", "C:\\libs\\x.lib", "--no-compile"], {"basic.h": SNIPPETS["basic"]}))
    return out


def snapshot(d: str) -> dict:
    snap = {}
    for base, _dirs, files in os.walk(d):
        for f in files:
            p = os.path.join(base, f)
            rel = os.path.relpath(p, d)
            if rel.endswith(".o"):
                snap[rel] = b"<object>"
            else:
                with open(p, "rb") as fh:
                    snap[rel] = fh.read().replace(d.encode(), b"{tmp}")
    return snap


def run_one(binary: str, args: list, files: dict) -> tuple:
    tmp = tempfile.mkdtemp(prefix="bgdiff-")
    tmp = os.path.realpath(tmp)
    try:
        for name, text in files.items():
            with open(os.path.join(tmp, name), "w") as fh:
                fh.write(text)
        before = set(files)
        argv = [binary, "bindgen"] + [a.replace("{tmp}", tmp) for a in args]
        r = subprocess.run(argv, cwd=tmp, capture_output=True, timeout=300)
        snap = {k: v for k, v in snapshot(tmp).items() if k not in before}
        return (r.returncode, r.stdout.replace(tmp.encode(), b"{tmp}"), r.stderr.replace(tmp.encode(), b"{tmp}"), snap)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--ref", default=os.path.join(ROOT, "zig-out", "bin", "noxc"))
    ap.add_argument("--new", default=os.path.join(ROOT, "zig-out", "bin", "noxc-nox"))
    ap.add_argument("--only", default="")
    ap.add_argument("-v", action="store_true")
    a = ap.parse_args()
    if not shutil.which("cc"):
        print("VERDICT: SKIP (cc yok)")
        return 0
    fails = 0
    n = 0
    for name, args, files in cases():
        if a.only and a.only not in name:
            continue
        n += 1
        ref = run_one(a.ref, args, files)
        new = run_one(a.new, args, files)
        if ref == new:
            if a.v:
                print(f"ok   {name}")
            continue
        fails += 1
        print(f"DIFF {name}")
        labels = ["rc", "stdout", "stderr"]
        for i in range(3):
            if ref[i] != new[i]:
                print(f"  {labels[i]}: ref={ref[i]!r:.400}\n  {' ' * len(labels[i])}  new={new[i]!r:.400}")
        for k in sorted(set(ref[3]) | set(new[3])):
            rv = ref[3].get(k)
            nv = new[3].get(k)
            if rv != nv:
                if rv is None or nv is None:
                    print(f"  file {k}: ref={'yok' if rv is None else 'var'} new={'yok' if nv is None else 'var'}")
                    continue
                rl = rv.split(b"\n")
                nl = nv.split(b"\n")
                for j in range(max(len(rl), len(nl))):
                    x = rl[j] if j < len(rl) else None
                    y = nl[j] if j < len(nl) else None
                    if x != y:
                        print(f"  file {k} line {j + 1}:\n    ref={x!r:.300}\n    new={y!r:.300}")
                        break
    print(f"VERDICT: {'PASS' if fails == 0 else 'FAIL'} ({n} durum, {fails} fark)")
    return 0 if fails == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
