#!/usr/bin/env python3
"""tests/compat/extern_ffi_test.zig + tests/golden/ffi_callback_golden_test.zig yerine (Aşama 7.4c/d): `extern def` ile gerçek C
nesneleri (`tests/compat/c_ext/*.c`, `cc -c` ile derlenir) + sistem libm, `with_rt`, `ptr`, `dict`/`list[str]` sınırı, `@ffi.callback`
(saklanan üst-düzey / `nox.ffi.Callback` kapanışı / `nox.ffi.EventQueue`; `cb_*` anahtarları iki backend'de koşar)."""
import os
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import *  # noqa: E402,F401,F403

C_EXT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "c_ext")


def obj(name):
    """`c_ext/<name>.c`yi geçici dizine derler; yolu Nox dize sabiti olarak (Windows `\\` kaçışlı) döndürür."""
    out = os.path.join(os.path.abspath(CTX["tmp"]), name + ".o")
    if not os.path.exists(out):
        r = subprocess.run([os.environ.get("CC", "cc"), "-c", "-O1", "-fPIC", "-o", out, os.path.join(C_EXT, name + ".c")],
                           capture_output=True, text=True)
        assert r.returncode == 0, "cc başarısız:\n" + r.stderr
    return out.replace("\\", "\\\\")


def run(source, backend):
    b = compile_nox(source, name="prog_" + backend, backend=backend)
    r = subprocess.run([b], capture_output=True, timeout=120)
    return r.returncode, r.stdout.decode(errors="replace"), r.stderr.decode(errors="replace")


def golden(source, expected=None, backends=("qbe",)):
    for bk in backends:
        rc, out, err = run(source, bk)
        assert rc == 0, "[%s] program çıkışı %d\nstderr:\n%s" % (bk, rc, err)
        eq(err, "", "[%s] stderr (olası sızıntı)" % bk)
        if expected is not None:
            eq(out, expected, "[%s] stdout" % bk)


BOTH = ("qbe", "llvm")


@test("c_zig_libm")
def _():
    golden('''extern def sqrt(x: float) -> float from "m"
extern def add_two(a: int, b: int) -> int from "%s"
extern def triple(x: int) -> int from "%s"

print(sqrt(16.0))
print(add_two(3, 4))
print(triple(7))
''' % (obj("mathutil"), obj("util")), "4.0\n7\n21\n")


@test("u8_return")
def _():
    u = obj("util")
    golden('''extern def nox_test_u8_inc(x: u8) -> u8 from "%s"
extern def nox_test_u8_dirty() -> u8 from "%s"

r: u8 = nox_test_u8_inc(u8(41))
print(r)
print(nox_test_u8_inc(u8(41)))
print(str(nox_test_u8_inc(u8(1))) + "!")
print(nox_test_u8_inc(u8(1)) + u8(1))
print(nox_test_u8_dirty() + u8(1))
''' % (u, u), "42\n42\n2!\n3\n43\n")


@test("opaque_ptr")
def _():
    c = obj("counter")
    golden('''extern def counter_create(initial: int) -> ptr from "@C@"
extern def counter_get(handle: ptr) -> int from "@C@"
extern def counter_increment(handle: ptr) -> None from "@C@"
extern def counter_destroy(handle: ptr) -> None from "@C@"

h: ptr = counter_create(10)
counter_increment(h)
counter_increment(h)
print(counter_get(h))
counter_destroy(h)
'''.replace("@C@", c), "12\n")


@test("with_rt_str")
def _():
    golden('''extern def nox_test_make_greeting(name: str) -> str from "%s" with_rt

print(nox_test_make_greeting("dunya"))
''' % obj("util"), "merhaba, dunya\n")


@test("dict_arg")
def _():
    golden('''extern def nox_test_dict_lookup(d: dict[str, str], key: str) -> str from "%s" with_rt

h: dict[str, str] = {"greeting": "merhaba nox"}
print(nox_test_dict_lookup(h, "greeting"))
''' % obj("util"), "merhaba nox\n")


@test("temp_str_no_leak")
def _():
    # 50.000 taze `+` sonucu extern'e geçer; sızıntı/çökme olmamalı (değerin kendisi konu dışı).
    golden('''extern def nox_test_make_greeting(name: str) -> str from "%s" with_rt

i: int = 0
total: int = 0
while i < 50000:
    g: str = nox_test_make_greeting("kisi_" + str(i))
    total = total + len(g)
    i = i + 1
print(total)
''' % obj("util"))


@test("ffi_callback")
def _():
    golden('''def add_ints(a: int, b: int) -> int:
    return a + b

@ffi.callback("cb", "userdata")
extern def nox_test_invoke_callback(cb: (int, int, ptr) -> int, a: int, b: int, userdata: ptr) -> int from "%s"

print(nox_test_invoke_callback(add_ints, 3, 4))
''' % obj("util"), "7\n")


@test("ffi_callback_may_raise")
def _():
    # v2.9.10: hata verebilen hedefte trampolin bekleyen-istisna denetimini korur (satır içi hızlı yol); burada istisna hedefin
    # içinde yakalanır, denetim temiz görür ve değer döner.
    golden('''def guarded(a: int, b: int) -> int:
    try:
        if a > b:
            raise ValueError("big")
        return a + b
    except ValueError:
        return -1

@ffi.callback("cb", "userdata")
extern def nox_test_invoke_callback(cb: (int, int, ptr) -> int, a: int, b: int, userdata: ptr) -> int from "%s"

print(nox_test_invoke_callback(guarded, 3, 4))
print(nox_test_invoke_callback(guarded, 9, 4))
''' % obj("util"), "7\n-1\n")


@test("list_str_return")
def _():
    golden('''extern def nox_test_make_list(n: int) -> list[str] from "%s" with_rt

print(nox_test_make_list(3)[0])
print(nox_test_make_list(3)[1])
print(nox_test_make_list(3)[2])
''' % obj("util"), "item_0\nitem_1\nitem_2\n")


CB_STORE = '''@ffi.callback("cb", "userdata")
extern def nox_test_cb_store(cb: (int, ptr) -> int, userdata: ptr) -> None from "@U@"
extern def nox_test_cb_fire(x: int) -> int from "@U@"
'''


@test("cb_stored_toplevel")
def _():
    golden('''def on_event(x: int) -> int:
    return x * 2 + 1

def on_other(x: int) -> int:
    return x - 100

''' + CB_STORE.replace("@U@", obj("util")) + '''
def fire_twice(x: int) -> int:
    return nox_test_cb_fire(x) + nox_test_cb_fire(x + 1)

nox_test_cb_store(on_event)
print(nox_test_cb_fire(20))
print(fire_twice(5))
nox_test_cb_store(on_other)
print(nox_test_cb_fire(150))
''', "41\n24\n50\n", BOTH)


@test("cb_closure_handle")
def _():
    golden('''import nox.ffi
from nox.ffi import Callback

''' + CB_STORE.replace("@U@", obj("util")) + '''
def make(k: int) -> Callback[(int) -> int]:
    return Callback[(int) -> int](lambda x: x * k + 1)

a: Callback[(int) -> int] = Callback[(int) -> int](lambda x: x + 100)
nox_test_cb_store(a)
print(nox_test_cb_fire(5))

b: Callback[(int) -> int] = make(3)
nox_test_cb_store(b)
print(nox_test_cb_fire(10))
a.close()
print(nox_test_cb_fire(2))
b.close()
b.close()
c0: Callback[(int) -> int] = Callback[(int) -> int](lambda x: x - 1)
with c0 as c:
    nox_test_cb_store(c)
    print(nox_test_cb_fire(50))
''', "105\n31\n7\n49\n", BOTH)


THREAD_FIRE = '''import nox.ffi

extern def nox_test_thread_fire(cb: ptr, userdata: ptr, n: int) -> None from "@U@"
extern def nox_test_thread_join() -> None from "@U@"

'''


@test("cb_eventqueue")
def _():
    golden(THREAD_FIRE.replace("@U@", obj("util")) + '''q: nox.ffi.EventQueue = nox.ffi.EventQueue(64)
nox_test_thread_fire(q.callback(1), q.userdata(), 5)
got: int = 0
total: int = 0
fsum: float = 0.0
while got < 5:
    if q.wait(2000):
        total = total + q.int_arg(0)
        fsum = fsum + q.float_arg(0)
        got += 1
    else:
        break
nox_test_thread_join()
print(got)
print(total)
print(fsum)
print(q.pending())
print(q.dropped())
q.close()
''', "5\n10\n5.0\n0\n0\n", BOTH)


@test("cb_eventqueue_full")
def _():
    golden(THREAD_FIRE.replace("@U@", obj("util")) + '''q: nox.ffi.EventQueue = nox.ffi.EventQueue(3)
nox_test_thread_fire(q.callback(1), q.userdata(), 10)
nox_test_thread_join()
print(q.pending())
print(q.dropped())
first: int = -1
if q.poll():
    first = q.int_arg(0)
print(first)
q.close()
''', "3\n7\n0\n", BOTH)


@test("cb_closed_abort")
def _():
    src = '''import nox.ffi
from nox.ffi import Callback

''' + CB_STORE.replace("@U@", obj("util")) + '''
a: Callback[(int) -> int] = Callback[(int) -> int](lambda x: x + 100)
nox_test_cb_store(a)
print(nox_test_cb_fire(5))
a.close()
print(nox_test_cb_fire(6))
'''
    for bk in BOTH:
        rc, out, err = run(src, bk)
        assert rc != 0, "[%s] close() sonrası çağrı sessizce başarılı oldu (sonlanma beklenirdi)" % bk
        has(err, "after the handle was closed", "[%s] stderr" % bk)



# v2.9.19 (FD3.1): `@repr("C")` sınıflar değerle (AArch64/x86-64 C ABI sınıflandırması: tamsayı, HFA, karışık, > 16 bayt, kayıt baskısı),
# struct dönüşü (taze nesne ağacı), `ptr[C]` geri kopyası (iç içe + sabit dizi), `@packed` işaretçiyle; iki backend.
CSTRUCT_SRC = '@repr("C")\nclass Pt:\n    x: i32\n    y: i32\n\n    def __init__(self, x: i32, y: i32) -> None:\n        self.x = x\n        self.y = y\n\n@repr("C")\nclass Vec2:\n    x: float\n    y: float\n\n    def __init__(self, x: float, y: float) -> None:\n        self.x = x\n        self.y = y\n\n@repr("C")\nclass Rgba:\n    r: f32\n    g: f32\n    b: f32\n    a: f32\n\n    def __init__(self, r: f32, g: f32, b: f32, a: f32) -> None:\n        self.r = r\n        self.g = g\n        self.b = b\n        self.a = a\n\n@repr("C")\nclass Mixed:\n    id: int\n    w: float\n\n    def __init__(self, id: int, w: float) -> None:\n        self.id = id\n        self.w = w\n\n@repr("C")\nclass Small:\n    tag: u8\n    ok: bool\n    s: i16\n    f: f32\n\n    def __init__(self) -> None:\n        self.tag = 3\n        self.ok = True\n        self.s = -2\n        self.f = f32(4.75)\n\n@repr("C")\nclass Seg:\n    a: Pt\n    b: Pt\n    n: int\n\n    def __init__(self, a: Pt, b: Pt, n: int) -> None:\n        self.a = a\n        self.b = b\n        self.n = n\n\n@repr("C")\nclass Arr:\n    v: array[i32, 3]\n    pts: array[Vec2, 2]\n    k: u8\n\n    def __init__(self) -> None:\n        self.v = [i32(4), i32(5), i32(6)]\n        self.pts = [Vec2(1.0, 2.0), Vec2(3.0, 4.0)]\n        self.k = 7\n\n@packed\nclass Pk:\n    a: u8\n    b: i32\n    c: u16\n\n    def __init__(self) -> None:\n        self.a = 1\n        self.b = 2\n        self.c = 3\n\nextern def cs_pt_sum(p: Pt) -> int from "%(lib)s"\nextern def cs_pt_make(x: i32, y: i32) -> Pt from "%(lib)s"\nextern def cs_vec_dot(a: Vec2, b: Vec2) -> float from "%(lib)s"\nextern def cs_vec_scale(v: Vec2, k: float) -> Vec2 from "%(lib)s"\nextern def cs_rgba_inv(c: Rgba) -> Rgba from "%(lib)s"\nextern def cs_mixed(m: Mixed) -> float from "%(lib)s"\nextern def cs_mixed_make(id: int, w: float) -> Mixed from "%(lib)s"\nextern def cs_small(s: Small) -> int from "%(lib)s"\nextern def cs_small_make() -> Small from "%(lib)s"\nextern def cs_seg_len2(s: Seg) -> int from "%(lib)s"\nextern def cs_seg_make(k: i32) -> Seg from "%(lib)s"\nextern def cs_arr_sum(a: Arr) -> float from "%(lib)s"\nextern def cs_arr_make() -> Arr from "%(lib)s"\nextern def cs_many(a: int, b: int, c: int, d: int, e: int, m: Mixed) -> int from "%(lib)s"\nextern def cs_pt_move(p: ptr[Pt], dx: i32) -> None from "%(lib)s"\nextern def cs_seg_flip(s: ptr[Seg]) -> None from "%(lib)s"\nextern def cs_arr_fill(a: ptr[Arr]) -> None from "%(lib)s"\nextern def cs_pk_read(p: ptr[Pk]) -> int from "%(lib)s"\nextern def cs_pk_bump(p: ptr[Pk]) -> None from "%(lib)s"\n\ndef demo() -> None:\n    p: Pt = Pt(i32(3), i32(4))\n    print("pt_sum", cs_pt_sum(p))\n    q: Pt = cs_pt_make(i32(-5), i32(9))\n    print("pt_make", q.x, q.y)\n    print("dot", cs_vec_dot(Vec2(1.0, 2.0), Vec2(3.0, 4.0)))\n    v: Vec2 = cs_vec_scale(Vec2(1.5, -2.0), 2.0)\n    print("scale", v.x, v.y)\n    c: Rgba = cs_rgba_inv(Rgba(f32(0.25), f32(0.5), f32(0.75), f32(1.0)))\n    print("rgba", c.r, c.g, c.b, c.a)\n    print("mixed", cs_mixed(Mixed(40, 2.5)))\n    m: Mixed = cs_mixed_make(7, 0.125)\n    print("mixed_make", m.id, m.w)\n    print("small", cs_small(Small()))\n    sm: Small = cs_small_make()\n    print("small_make", sm.tag, sm.ok, sm.s, sm.f)\n    sg: Seg = Seg(Pt(i32(1), i32(1)), Pt(i32(4), i32(5)), 100)\n    print("seg_len2", cs_seg_len2(sg))\n    s2: Seg = cs_seg_make(i32(10))\n    print("seg_make", s2.a.x, s2.a.y, s2.b.x, s2.b.y, s2.n)\n    ar: Arr = Arr()\n    print("arr_sum", cs_arr_sum(ar))\n    a2: Arr = cs_arr_make()\n    print("arr_make", a2.v[0], a2.v[1], a2.v[2], a2.pts[0].x, a2.pts[1].y, a2.k)\n    print("many", cs_many(1, 2, 3, 4, 5, Mixed(6, 7.0)))\n    cs_pt_move(p, i32(10))\n    print("pt_move", p.x, p.y)\n    cs_seg_flip(sg)\n    print("seg_flip", sg.a.x, sg.a.y, sg.b.x, sg.b.y, sg.n)\n    cs_arr_fill(ar)\n    print("arr_fill", ar.v[0], ar.v[1], ar.v[2], ar.pts[1].x, ar.pts[1].y, ar.k)\n    pk: Pk = Pk()\n    print("pk_read", cs_pk_read(pk))\n    cs_pk_bump(pk)\n    print("pk_bump", pk.a, pk.b, pk.c)\n\ndemo()\n'

CSTRUCT_OUT = 'pt_sum 7\npt_make -5 9\ndot 11.0\nscale 3.0 -4.0\nrgba 0.75 0.5 0.25 1.0\nmixed 42.5\nmixed_make 7 0.125\nsmall 3102\nsmall_make 200 True -7 2.5\nseg_len2 125\nseg_make 10 11 12 13 100\narr_sum 32.0\narr_make 1 2 3 0.5 3.5 9\nmany 28\npt_move 13 -6\nseg_flip 4 5 1 1 -100\narr_fill 40 50 60 3.0 99.0 255\npk_read 100023\npk_bump 2 3 4\n'


@test("cstruct_byval_ptr")
def _():
    golden(CSTRUCT_SRC % {"lib": obj("cstruct")}, CSTRUCT_OUT, BOTH)


# v2.9.19 (FD3.2): `BytesView` — Nox -> C (`bytes`/`str`/`list[u8]`/`array[u8, N]`/görünüm, iki C argümanı), C -> Nox (struct dönüşü,
# `@ffi.callback` parametresi): `len`, `v[i]` (negatif indeks, IndexError), `for`, `bytes(v)` kopyası; iki backend.
BYTESVIEW_SRC = 'extern def cs_bv_sum(data: BytesView) -> int from "%(lib)s"\nextern def cs_bv_sum2(a: BytesView, k: int, b: BytesView) -> int from "%(lib)s"\nextern def cs_bv_blob() -> BytesView from "%(lib)s"\nextern def cs_bv_empty() -> BytesView from "%(lib)s"\n@ffi.callback("cb", "ud")\nextern def cs_bv_feed(cb: (BytesView, ptr) -> int, ud: ptr) -> int from "%(lib)s"\n\ndef on_chunk(v: BytesView) -> int:\n    t: int = 0\n    for b in v:\n        t = t * 1000 + b\n    return t + len(v)\n\ndef show(v: BytesView) -> None:\n    print("len", len(v), "first", v[0], "last", v[-1], "copy", bytes(v))\n\ndef demo() -> None:\n    print("sum bytes", cs_bv_sum(b"\\x01\\x02\\xff"))\n    print("sum str", cs_bv_sum("AB"))\n    xs: list[u8] = [u8(10), u8(20), u8(30)]\n    print("sum list", cs_bv_sum(xs))\n    arr: array[u8, 2] = [u8(5), u8(6)]\n    print("sum array", cs_bv_sum(arr))\n    print("sum2", cs_bv_sum2(b"\\x02", 10, b"\\x03\\x04"))\n    v: BytesView = cs_bv_blob()\n    show(v)\n    print("roundtrip", cs_bv_sum(v))\n    total: int = 0\n    for b in v:\n        total += b\n    print("loop", total)\n    e: BytesView = cs_bv_empty()\n    print("empty", len(e), bytes(e))\n    try:\n        print(v[6])\n    except IndexError as ex:\n        print("IndexError:", ex)\n    try:\n        print(e[0])\n    except IndexError as ex2:\n        print("IndexError:", ex2)\n    print("feed", cs_bv_feed(on_chunk))\n\ndemo()\n'

BYTESVIEW_OUT = "sum bytes 258\nsum str 131\nsum list 60\nsum array 11\nsum2 27\nlen 6 first 1 last 7 copy b'\\x01\\x02\\x03\\xfa\\x00\\x07'\nroundtrip 263\nloop 263\nempty 0 b''\nIndexError: BytesView index out of range\nIndexError: BytesView index out of range\nfeed 2003250004\n"


WIN64_SRC = '''@repr("C")
class Pt:
    x: i32
    y: i32

    def __init__(self, x: i32, y: i32) -> None:
        self.x = x
        self.y = y

@repr("C")
class V2:
    x: float
    y: float

    def __init__(self, x: float, y: float) -> None:
        self.x = x
        self.y = y

@repr("C")
class Seg:
    a: Pt
    b: Pt
    tag: i64

    def __init__(self, a: Pt, b: Pt, tag: i64) -> None:
        self.a = a
        self.b = b
        self.tag = tag

extern def w_pt(p: Pt) -> int from "LIB"
extern def w_pt_make(x: i32, y: i32) -> Pt from "LIB"
extern def w_v2(a: V2, b: V2) -> float from "LIB"
extern def w_v2_make(k: float) -> V2 from "LIB"
extern def w_seg_make(n: i32) -> Seg from "LIB"
extern def w_bv(d: BytesView) -> int from "LIB"
extern def w_bv_ret() -> BytesView from "LIB"

def demo() -> None:
    p: Pt = w_pt_make(i32(1), i32(2))
    v: V2 = w_v2_make(2.0)
    s: Seg = w_seg_make(i32(3))
    print(w_pt(p), w_v2(v, v), s.tag, w_bv(b"ab"), len(w_bv_ret()))

demo()
'''

# clang'ın `-target x86_64-w64-windows-gnu` ile aynı C bildirimleri için ürettiği imzalar (işaretçi argümanı Nox'ta `i64`, aynı yazmaç).
WIN64_DECLS = [
    "declare i64 @w_pt(i64)",
    "declare i64 @w_pt_make(i32, i32)",
    "declare double @w_v2(ptr, ptr)",
    "declare void @w_v2_make(ptr sret([16 x i8]) align 8, double)",
    "declare void @w_seg_make(ptr sret([24 x i8]) align 8, i32)",
    "declare i64 @w_bv(i64, i64)",
    "declare void @w_bv_ret(ptr sret([16 x i8]) align 8)",
]


@test("cstruct_win64_abi")
def _():
    # v2.9.20: Windows x64 C ABI (LLVM çapraz derleme): değerle struct ve `BytesView` bildirimleri. Bağlama başarısız olabilir
    # (`LIB` yok); `.ll` ondan önce yazılır. Çapraz araç zinciri yoksa atlanır.
    src = os.path.join(CTX["tmp"], "win64.nox")
    out = os.path.join(CTX["tmp"], "win64")
    with open(src, "w") as f:
        f.write(WIN64_SRC)
    r = subprocess.run([CTX["noxc"], "build", "--target", "windows-x64", "-o", out, src], capture_output=True, text=True)
    ll = out + ".ll"
    if not os.path.exists(ll):
        assert "type error" not in r.stderr and "unsupported" not in r.stderr, r.stderr
        print("SKIP: no LLVM cross toolchain for windows-x64")
        sys.exit(77)
    decls = [ln.split(" nounwind")[0] for ln in open(ll).read().splitlines() if ln.startswith("declare ") and "@w_" in ln]
    for want in WIN64_DECLS:
        assert want in decls, "eksik bildirim: %s\nbulunan:\n%s" % (want, "\n".join(decls))


BYTESVIEW_CLO_SRC = '''import nox.ffi
from nox.ffi import Callback

@ffi.callback("cb", "ud")
extern def cs_bv_feed(cb: (BytesView, ptr) -> int, ud: ptr) -> int from "%(lib)s"
@ffi.callback("cb", "ud")
extern def cs_bv_split(data: BytesView, cb: (BytesView, ptr) -> int, ud: ptr) -> int from "%(lib)s"

def weigher(k: int) -> Callback[(BytesView) -> int]:
    return Callback[(BytesView) -> int](lambda v: len(v) * k)

def last_or_zero(v: BytesView) -> int:
    if len(v) == 0:
        return 0
    return v[-1]

def demo() -> None:
    w: Callback[(BytesView) -> int] = weigher(7)
    print("feed closure", cs_bv_feed(w))
    print("split closure", cs_bv_split(b"\\x01\\x02\\x03\\x04\\x05", w))
    s: Callback[(BytesView) -> int] = Callback[(BytesView) -> int](last_or_zero)
    print("split fn", cs_bv_split("ABCD", s))
    print("split list", cs_bv_split([u8(9), u8(8), u8(7)], s))
    w.close()
    s.close()

demo()
'''

BYTESVIEW_CLO_OUT = "feed closure 28\nsplit closure 14021\nsplit fn 66068\nsplit list 9007\n"


@test("bytesview_closure")
def _():
    golden(BYTESVIEW_CLO_SRC % {"lib": obj("cstruct")}, BYTESVIEW_CLO_OUT, BOTH)


@test("bytesview")
def _():
    golden(BYTESVIEW_SRC % {"lib": obj("cstruct")}, BYTESVIEW_OUT, BOTH)

if __name__ == "__main__":
    main()
