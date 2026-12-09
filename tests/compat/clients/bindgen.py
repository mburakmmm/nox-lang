#!/usr/bin/env python3
"""tests/golden/bindgen_golden_test.zig yerine (Aşama 7.6): `noxc bindgen` uçtan uca. Gerçek bir C başlığı + kaynağı `cc -c` ile nesneye
derlenir, test edilen `noxc`nin `bindgen` alt komutu Nox binding'i (+ gerekirse C kabuğu) üretir, binding'i kullanan Nox programı QBE
ve LLVM ile derlenip çalıştırılır; iki çıktı da beklenenle bire bir aynı olmalı (stderr boş: sızıntı yok). `cc` yoksa 77."""
import os
import shutil
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import *  # noqa: E402,F401,F403

BOTH = ("qbe", "llvm")

HEADER = r'''#ifndef MYLIB_H
#define MYLIB_H
#include <stdint.h>
#include <stddef.h>
#define MYLIB_VERSION 3
#define MYLIB_NAME "mylib"
typedef struct mylib_ctx mylib_ctx;
typedef enum { MYLIB_OK = 0, MYLIB_ERR = 7 } mylib_status;
static const uint32_t MYLIB_FLAG_FAST = 1 << 3;
mylib_ctx *mylib_new(const char *name);
void mylib_free(mylib_ctx *c);
mylib_status mylib_run(mylib_ctx *c, int64_t x, uint32_t flags);
int64_t mylib_total(const mylib_ctx *c);
static inline int mylib_twice(int x) { return x * 2; }
float mylib_half(float x);
int mylib_sum3(int a, int b, int c, ...);
#endif
'''

SOURCE = r'''#include "mylib.h"
#include <stdlib.h>
struct mylib_ctx { int64_t acc; };
mylib_ctx *mylib_new(const char *name) { (void)name; return calloc(1, sizeof(mylib_ctx)); }
void mylib_free(mylib_ctx *c) { free(c); }
mylib_status mylib_run(mylib_ctx *c, int64_t x, uint32_t flags) { c->acc += x; return (flags & MYLIB_FLAG_FAST) ? MYLIB_OK : MYLIB_ERR; }
int64_t mylib_total(const mylib_ctx *c) { return c->acc; }
float mylib_half(float x) { return x / 2; }
int mylib_sum3(int a, int b, int c, ...) { return a + b + c; }
'''


def cc():
    c = os.environ.get("CC", "cc")
    if not shutil.which(c):
        raise Skip("cc yok")
    return c


def tmpdir(name):
    d = os.path.join(os.path.abspath(CTX["tmp"]), name)
    os.makedirs(d, exist_ok=True)
    return d


def write(d, name, text):
    p = os.path.join(d, name)
    with open(p, "w") as f:
        f.write(text)
    return p


def cc_obj(src, out, *extra):
    r = subprocess.run([cc(), "-c", "-fPIC", *extra, src, "-o", out], capture_output=True, text=True)
    assert r.returncode == 0, "cc başarısız:\n" + r.stderr


def bindgen(*args):
    r = subprocess.run([CTX["noxc"], "bindgen", *args], capture_output=True, text=True)
    assert r.returncode == 0, "bindgen başarısız (%d):\n%s%s" % (r.returncode, r.stdout, r.stderr)


def read(p):
    with open(p) as f:
        return f.read()


def run_both(d, source, expected):
    for bk in BOTH:
        src = write(d, "prog_%s.nox" % bk, source)
        out = os.path.join(d, "prog_" + bk)
        r = subprocess.run([CTX["noxc"], "build", "--backend", bk, "-o", out, src], capture_output=True, text=True)
        assert r.returncode == 0, "[%s] derleme başarısız:\n%s%s" % (bk, r.stdout, r.stderr)
        p = subprocess.run([out], capture_output=True, timeout=120)
        err = p.stderr.decode(errors="replace")
        assert p.returncode == 0, "[%s] program çıkışı %d\nstderr:\n%s" % (bk, p.returncode, err)
        eq(err, "", "[%s] stderr (olası sızıntı)" % bk)
        eq(p.stdout.decode(errors="replace"), expected, "[%s] stdout" % bk)


def mylib(d):
    h = write(d, "mylib.h", HEADER)
    c = write(d, "mylib.c", SOURCE)
    o = os.path.join(d, "mylib.o")
    cc_obj(c, o, "-I", d)
    return h, o


@test("mylib")
def _():
    d = tmpdir("mylib")
    h, o = mylib(d)
    out = os.path.join(d, "mylib.nox")
    bindgen(h, "--lib", o, "--prefix", "mylib", "-o", out)
    gen = read(out)
    has(gen, "extern def mylib_run(c: ptr, x: i64, flags: u32) -> i32", "binding")
    lacks(gen, "mylib_sum3", "değişken argümanlı işlev atlanır")
    has(gen, "def mylib_half(x: float) -> float:", "float kabuğu")
    run_both(d, gen + "\n" + '''c: ptr = mylib_new("demo")
print(mylib_run(c, i64(5), MYLIB_FLAG_FAST) == MYLIB_OK)
print(mylib_run(c, i64(7), u32(0)) == MYLIB_ERR)
print(mylib_total(c))
mylib_free(c)
print(mylib_twice(i32(21)))
print(mylib_half(9.0))
print(MYLIB_VERSION)
print(MYLIB_NAME)
''', "True\nTrue\n12\n42\n4.5\n3\nmylib\n")


@test("yyjson")
def _():
    d = tmpdir("yyjson")
    src_dir = os.path.join(ROOT, "benchmarks", "yyjson")
    o = os.path.join(d, "yyjson.o")
    cc_obj(os.path.join(src_dir, "yyjson.c"), o, "-O1")
    out = os.path.join(d, "yyjson.nox")
    bindgen(os.path.join(src_dir, "yyjson.h"), "--lib", o, "--prefix", "yyjson", "-o", out,
            "--shim", os.path.join(d, "yyjson_shim.c"), "--shim-lib", os.path.join(d, "yyjson_shim.o"))
    gen = read(out)
    has(gen, "def yyjson_doc_get_root(doc: ptr) -> ptr:", "satır içi işlev kabuğu")
    has(gen, "extern def yyjson_read_opts(", "extern")
    run_both(d, gen + "\n" + '''def build_json(n: int) -> str:
    out: str = "["
    i: int = 0
    while i < n:
        if i > 0:
            out = out + ","
        out = out + "{\\"id\\":" + str(i) + ",\\"name\\":\\"item\\",\\"active\\":true,\\"tags\\":[1,2]}"
        i = i + 1
    return out + "]"

extern def malloc(n: int) -> ptr from "c"
extern def free(p: ptr) -> None from "c"

text: str = build_json(200)
doc: ptr = yyjson_read(text, usize(len(text)), YYJSON_READ_NOFLAG)
root: ptr = yyjson_doc_get_root(doc)
print(yyjson_is_arr(root))
print(yyjson_arr_size(root))
it: ptr = malloc(64)
yyjson_arr_iter_init(root, it)
total: int = 0
active: int = 0
while yyjson_arr_iter_has_next(it):
    item: ptr = yyjson_arr_iter_next(it)
    total = total + int(yyjson_get_sint(yyjson_obj_get(item, "id")))
    if yyjson_get_bool(yyjson_obj_get(item, "active")):
        active = active + 1
free(it)
print(total * 1000 + active)
lenp: ptr = malloc(8)
out: ptr = yyjson_write(doc, YYJSON_WRITE_NOFLAG, lenp)
n: int = 0
lowlevel:
    n = ptr_read_int(lenp)
print(n == len(text))
free(out)
free(lenp)
yyjson_doc_free(doc)
print(YYJSON_VERSION_STRING)
''', "True\n200\n19900200\nTrue\n0.13.0\n")


@test("shapes")
def _():
    d = tmpdir("shapes")
    h = write(d, "shapes.h", r'''#ifndef SHAPES_H
#define SHAPES_H
typedef struct { double x, y; } vec2;
typedef struct node { int id; const char *name; double w[3]; struct node *next; unsigned flag : 3; const int fixed; } node;
vec2 vec2_add(vec2 a, vec2 b);
double vec2_len2(vec2 v);
node *node_make(int id, const char *name);
extern int shapes_counter;
extern const char *const shapes_version;
float shapes_scale(float x);
#endif
''')
    c = write(d, "shapes.c", r'''#include "shapes.h"
#include <stdlib.h>
#include <string.h>
int shapes_counter = 40;
const char *const shapes_version = "1.2";
vec2 vec2_add(vec2 a, vec2 b) { vec2 r = { a.x + b.x, a.y + b.y }; return r; }
double vec2_len2(vec2 v) { return v.x * v.x + v.y * v.y; }
node *node_make(int id, const char *name) { node *n = calloc(1, sizeof(node)); n->id = id; n->name = strdup(name); return n; }
float shapes_scale(float x) { return x * 2; }
''')
    o = os.path.join(d, "shapes.o")
    cc_obj(c, o, "-I", d)
    out = os.path.join(d, "shapes.nox")
    bindgen(h, "--lib", o, "--prefix", "shapes_,vec2,node", "-o", out)
    # v2.1.127 (9.5): sınır dışı dizi indeksi denetimli erişimcilerde 0.0 döner ve yazma yok sayılır.
    run_both(d, "import nox.ffi\n" + read(out) + "\n" + '''a: ptr = vec2_new()
vec2_set_x(a, 1.5)
vec2_set_y(a, 2.0)
b: ptr = vec2_new()
vec2_set_x(b, 2.0)
vec2_set_y(b, 3.5)
c: ptr = vec2_add(a, b)
print(vec2_get_x(c))
print(vec2_get_y(c))
print(vec2_len2(c))
vec2_free(a)
vec2_free(b)
vec2_free(c)
n: ptr = node_make(7, "alpha")
print(node_get_id(n))
print(nox.ffi.cstr(node_get_name(n)))
node_set_flag(n, u32(5))
print(node_get_flag(n))
node_set_w(n, usize(1), 2.5)
print(node_get_w(n, usize(1)))
print(node_w_LEN)
node_set_w(n, usize(5), 9.9)
print(node_get_w(n, usize(5)))
print(node_get_w(n, usize(1)))
print(nox.ffi.is_null(node_get_next(n)))
node_free(n)
print(shapes_counter_get())
shapes_counter_set(42)
print(shapes_counter_get())
print(nox.ffi.cstr(shapes_version_get()))
print(shapes_scale(3.0))
''', "3.5\n5.5\n42.5\n7\nalpha\n5\n2.5\n3\n0.0\n2.5\nTrue\n40\n42\n1.2\n6.0\n")


@test("callbacks")
def _():
    d = tmpdir("callbacks")
    h = write(d, "cbs.h", r'''#ifndef CBS_H
#define CBS_H
typedef int (*visit_fn)(void *ud, int key, const char *val);
int walk_items(int n, visit_fn cb, void *ud);
int sum_with(void *ud, int (*step)(int, void *), int n);
#endif
''')
    c = write(d, "cbs.c", r'''#include "cbs.h"
int walk_items(int n, visit_fn cb, void *ud) { if (!cb) return -1; int total = 0; for (int i = 0; i < n; i++) total += cb(ud, i, "v"); return total; }
int sum_with(void *ud, int (*step)(int, void *), int n) { int total = 0; for (int i = 0; i < n; i++) total += step(i, ud); return total; }
''')
    o = os.path.join(d, "cbs.o")
    cc_obj(c, o, "-I", d)
    out = os.path.join(d, "cbs.nox")
    bindgen(h, "--lib", o, "--prefix", "walk,sum", "-o", out)
    gen = read(out)
    has(gen, '@ffi.callback("cb", "ud", ud_index=0)', "userdata ilk")
    has(gen, '@ffi.callback("step", "ud")', "userdata son")
    run_both(d, "import nox.ffi\nfrom nox.ffi import Callback\n" + gen + "\n" + '''def visitor(key: i32, val: ptr) -> i32:
    return key * i32(10) + i32(len(nox.ffi.cstr(val)))

def stepper(i: i32) -> i32:
    return i * i

print(walk_items(i32(3), visitor))
print(sum_with(stepper, i32(4)))
base: i32 = i32(100)
h: Callback[(i32, ptr) -> i32] = Callback[(i32, ptr) -> i32](lambda k, v: k + base)
print(walk_items(i32(3), h))
h.close()
print(walk_items(i32(3), None))
''', "33\n14\n303\n-1\n")


@test("wide")
def _():
    d = tmpdir("wide")
    h = write(d, "wide.h", r'''#include <stdint.h>
typedef struct { int flags; unsigned a : 3; unsigned b : 5; double w; } packed_t;
double _Complex cmul(double _Complex x, double _Complex y);
float _Complex cscale(float _Complex x, float k);
__int128 big_add(__int128 a, __int128 b);
unsigned __int128 ubig_mul(unsigned __int128 a, uint64_t b);
long double ld_half(long double x);
int ld_sum(long double a, long double b);
int my_log(const char *fmt, ...);
int my_logn(int level, const char *fmt, ...);
packed_t *packed_new(void);
''')
    c = write(d, "wide.c", r'''#include "wide.h"
#include <stdlib.h>
#include <stdio.h>
#include <stdarg.h>
double _Complex cmul(double _Complex x, double _Complex y) { return x * y; }
float _Complex cscale(float _Complex x, float k) { return x * k; }
__int128 big_add(__int128 a, __int128 b) { return a + b; }
unsigned __int128 ubig_mul(unsigned __int128 a, uint64_t b) { return a * b; }
long double ld_half(long double x) { return x / 2; }
int ld_sum(long double a, long double b) { return (int)(a + b); }
int my_log(const char *fmt, ...) { va_list ap; va_start(ap, fmt); int n = vsnprintf(NULL, 0, fmt, ap); va_end(ap); return n; }
int my_logn(int level, const char *fmt, ...) { va_list ap; va_start(ap, fmt); int n = vsnprintf(NULL, 0, fmt, ap); va_end(ap); return n + level * 1000; }
packed_t *packed_new(void) { packed_t *p = calloc(1, sizeof *p); p->a = 5; p->b = 17; return p; }
''')
    cfg = write(d, "bindgen.json", '{"variadic":[{"function":"my_log","name":"my_log_s","args":["str"]},{"function":"my_log","name":"my_log_i","args":["int"]},{"function":"my_logn","name":"my_logn_si","args":["str","int"]}],"long_double":"f64"}')
    o = os.path.join(d, "wide.o")
    cc_obj(c, o, "-I", d)
    out = os.path.join(d, "wide.nox")
    bindgen(h, "--lib", o, "--config", cfg, "-o", out)
    run_both(d, read(out) + "\n" + '''p1: ptr = cdouble_make(1.0, 2.0)
p2: ptr = cdouble_make(3.0, 4.0)
r: ptr = cmul(p1, p2)
print(cdouble_re(r))
print(cdouble_im(r))
cdouble_free(p1)
cdouble_free(p2)
cdouble_free(r)
c1: ptr = cfloat_make(1.5, 2.0)
c2: ptr = cscale(c1, 2.0)
print(cfloat_re(c2))
print(cfloat_im(c2))
cfloat_free(c1)
cfloat_free(c2)
x: ptr = i128_make(u64(0), u64(1))
y: ptr = i128_make(u64(5), u64(1))
z: ptr = big_add(x, y)
print(i128_lo(z))
print(i128_hi(z))
i128_free(x)
i128_free(y)
i128_free(z)
m: u64 = u64(4294967295) * u64(4294967297)
u: ptr = u128_make(m, u64(0))
w: ptr = ubig_mul(u, u64(3))
print(u128_lo(w))
print(u128_hi(w))
u128_free(u)
u128_free(w)
print(ld_half(5.0))
print(ld_sum(1.5, 2.5))
print(my_log_s("hello %s", "world"))
print(my_log_i("n=%d", 42))
print(my_logn_si(2, "x=%s %d", "ab", 7))
pk: ptr = packed_new()
print(packed_t_get_a(pk))
print(packed_t_get_b(pk))
packed_t_set_a(pk, u32(7))
print(packed_t_get_a(pk))
''', "-5.0\n10.0\n3.0\n4.0\n5\n2\n18446744073709551613\n2\n2.5\n4\n11\n4\n2006\n5\n17\n7\n")


@test("classes")
def _():
    d = tmpdir("classes")
    h, o = mylib(d)
    cfg = write(d, "bindgen.json", '{"classes":[{"record":"mylib_ctx","free":"mylib_free"}],"owned_returns":["mylib_new"]}')
    out = os.path.join(d, "mylib.nox")
    bindgen(h, "--lib", o, "--prefix", "mylib", "-o", out, "--config", cfg)
    gen = read(out)
    has(gen, "class MylibCtx:", "otomatik sınıf")
    has(gen, "mylib_free(self._p)", "yıkıcı")
    has(gen, "def run(self: MylibCtx, x: i64, flags: u32) -> i32:", "metot")
    run_both(d, gen + "\n" + '''c: MylibCtx = MylibCtx.new("demo")
print(c.run(i64(5), MYLIB_FLAG_FAST) == MYLIB_OK)
print(c.run(i64(7), u32(0)) == MYLIB_ERR)
print(c.total())
i: int = 0
while i < 200:
    t: MylibCtx = MylibCtx.new("x")
    i = i + 1
print(i)
''', "True\nTrue\n12\n200\n")


if __name__ == "__main__":
    main()
