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


if __name__ == "__main__":
    main()
