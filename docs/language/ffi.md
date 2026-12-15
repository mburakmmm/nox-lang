# Foreign functions

Nox calls native code through **`extern def`**: a declaration of a function implemented outside Nox — in C, Zig, Rust (with a C ABI), or
the system libraries — callable from Nox with normal static typing at the boundary. This page covers `extern def`, raw pointers, callbacks
and the trust boundary. For richer integrations see [the three APIs](../apis/index.md): the **Nox Native Interface** for plugins that keep
the runtime's data structures private, and the WASM bridge in [Internals](../internals/wasm-bridge.md).

For a whole C library, [`noxc bindgen`](../tools/bindgen.md) writes the declarations for you from its header.

## `extern def`

```nox
extern def malloc(n: int) -> ptr from "c"
extern def free(p: ptr) -> None from "c"
extern def sqrt(x: float) -> float from "m"
```

```text
extern def NAME(PARAMS) -> RETURN from "LIBRARY" [retains(p1, p2)]
```

(`with_rt`, which passes the hidden runtime-state pointer as the first argument, exists for the standard library's own runtime shims and is
not meant for user code.)

`from "LIBRARY"` says where the symbol lives:

- a **file path** (it contains `/` or ends in `.o` / `.a`) — an object or archive that is passed to the linker: `from "./add.o"`,
  `from "build/libfoo.a"`;
- otherwise a **system library name**, linked as `-l<name>`: `"m"` (libm), `"c"`, `"sqlite3"`.

A relative file path is looked up in the **current directory** first, so `noxc run examples/app/main.nox` from the project root finds `native/libfoo.o`. If it is not there, `noxc` looks in the **project root** (the directory with `nox.json`) and passes the file to the linker by absolute path, so `cd examples/app && noxc run main.nox` works too. The search stops at the project root: it never walks into parent directories, and a script without a `nox.json` keeps the plain current-directory behaviour. An absolute path is used as written.

The function name is the C symbol and is **never mangled**, so `extern def` functions are called unqualified after an import
([Modules](modules.md#qualified-access-has-two-quirks)). A library used by several declarations is linked once.

### Type mapping

| Nox | C ABI |
|---|---|
| `int` | `int64_t` |
| `float` | `double` |
| `bool` | integer `0`/`1` |
| `str` | `const char*` — NUL-terminated UTF-8, valid for the duration of the call |
| `None` (return) | `void` |
| `u8 … u64`, `i8 … i64`, `usize`, `isize` | the same-width C integer (`uint8_t`, …) |
| `f32` | `float` |
| `ptr`, `ptr[T]` | `void*` / `T*` |
| a `@repr("C")` class `T` | the C struct `T`, by value (argument and return), see [C structs](#c-structs) |
| `ptr[T]` given a `@repr("C")` object | `T*` to a temporary C copy, copied back after the call |
| `BytesView` | two arguments `const uint8_t*`, `size_t`; as a return, `struct { const uint8_t*; size_t; }`, see [Byte views](#byte-views-bytesview) |
| `(P…, ptr) -> R` | a C function pointer, see [Callbacks](#callbacks) |
| `dict[str, str]` | an opaque handle (runtime shims only) |

Only these types may cross the boundary; other classes, lists, `Optional` values and so on are rejected at compile time. The *return* of a
`str` from native code is reserved for the runtime's own shims (the string must be built with the runtime's allocator); plugins that need
to return text use the [Nox Native Interface](../apis/nni.md).

```nox
extern def malloc(n: int) -> ptr from "c"
extern def free(p: ptr) -> None from "c"

def demo() -> int:
    total: int = 0
    lowlevel:
        raw: ptr = malloc(16)
        p: ptr[i32] = ptr[i32](ptr_to_int(raw))
        ptr_write(ptr_offset(p, 0), i32(7))
        ptr_write(ptr_offset(p, 1), i32(35))
        total = int(ptr_read(ptr_offset(p, 0))) + int(ptr_read(ptr_offset(p, 1)))
        free(raw)
    return total

print(demo())
```

```output
42
```

A call to a native function that returns a fixed-width integer keeps its type (`print(f(u8(41)))` prints `42`).

### C structs

A class marked `@repr("C")` crosses the boundary **by value**: the compiler copies its fields into a temporary buffer laid out exactly like
the C struct (natural alignment, fields in declaration order) and passes that buffer the way the platform's C ABI passes the struct
(registers or stack on AArch64 and x86-64 System V, homogeneous float aggregates included). A struct return builds a fresh Nox object.
C never sees the Nox object itself, only the copy.

```nox
@repr("C")
class Vec2:
    x: float
    y: float

    def __init__(self, x: float, y: float) -> None:
        self.x = x
        self.y = y

extern def vec2_scale(v: Vec2, k: float) -> Vec2 from "c"
extern def vec2_normalize(v: ptr[Vec2]) -> None from "c"

def demo() -> float:
    v: Vec2 = vec2_scale(Vec2(3.0, 4.0), 2.0)
    vec2_normalize(v)       # C writes through the pointer; the fields are copied back into v
    return v.x
```

- **Fields** may be `int`, `float`, `f32`, `bool` (C `_Bool`, one byte), fixed-width integers, `ptr`/`ptr[T]`, another `@repr("C")`
  class (embedded as a nested struct) and `array[T, N]` of those (a C array `T[N]`).
- **`ptr[T]` parameter given an object:** C receives a pointer to a temporary copy; when the call returns the fields are copied back into
  the object (nested objects and arrays in place). The pointer is valid only during the call. `@value` classes cannot be passed this way.
- **`@packed` classes** cross only through `ptr[T]` (the C ABI has no by-value rule for packed structs).
- A struct class must not have a base class or mixins. `sizeof(T)` and `offsetof(T, ...)` describe the *Nox* object (which has an
  8-byte header); the C view is computed separately and needs no annotation.
- By-value structs work with the QBE backend and with the LLVM backend on AArch64 / x86-64 (macOS, Linux) and Windows x64 (including
  `--target windows-x64` cross builds, since 2.9.20). WebAssembly targets report the call as not supported (a native library cannot be
  linked into a `.wasm` anyway).

### Byte views (`BytesView`)

`BytesView` hands bytes to C, or receives bytes from C, **without copying**.

- **Nox → C:** a parameter `data: BytesView` becomes two C arguments, `const uint8_t *p, size_t n`. Pass a `bytes`, `str`, `list[u8]` or
  `array[u8, N]` value; C reads the Nox buffer directly and must not keep the pointer after the call.
- **C → Nox:** an extern that returns `BytesView` (C: `struct { const uint8_t *p; size_t n; }`), or an `@ffi.callback` target with a
  `BytesView` parameter (C passes `p, n`), gives Nox a read-only view of memory C owns: `len(v)`, `v[i]` (an `int`, negative indexes
  allowed, `IndexError` outside), `for b in v`, and `bytes(v)` for a copy that outlives the view. The callback can be a top-level
  function or a closure wrapped in `nox.ffi.Callback[(BytesView) -> int]` (since 2.9.20), and the same extern can also take
  `BytesView` arguments.

```nox
extern def crc32(data: BytesView) -> int from "c"
extern def current_frame() -> BytesView from "c"

def checksum(xs: list[u8]) -> int:
    frame: BytesView = current_frame()
    keep: bytes = bytes(frame)          # a copy that is safe to store
    return crc32(b"header") + crc32(xs) + crc32(frame) + len(keep)
```

A view is valid only while C keeps its memory alive, so the compiler stops it from escaping: a `BytesView` can be a local variable or a
parameter, and nothing else. Using it as a class field, a module-level variable, a list/dict/`Optional` element, a return value, a
variable captured by a lambda or nested function, a parameter of an `async` or generator function, or a generic class argument is a
compile error. Copy the bytes with `bytes(v)` to keep them.

### Calling your own native code

```text
// add.c  —  cc -c add.c -o add.o
#include <stdint.h>
int64_t c_add(int64_t a, int64_t b) { return a + b; }
```

```nox-fragment
extern def c_add(a: int, b: int) -> int from "add.o"
print(c_add(2, 40))        # 42
```

The same mechanism links a Zig object (`zig build-obj`), a static archive, or a system library — to Nox they are indistinguishable.

### Ownership across the call: `retains` and `@ffi.escape`

By default the compiler assumes native code **does not keep** the pointers and strings it is given beyond the call, so Nox values may be
freed or reused immediately after. If a function stores an argument (a registry, a handle that outlives the call), list the
parameter in `retains(…)` or decorate the declaration with `@ffi.escape("param", …)`; `@ffi.noescape("param")` states the default
explicitly. Contradictory annotations are a compile error.

```nox-fragment
extern def take_list(xs: list[int]) -> None from "libexample.a" retains(xs)

@ffi.escape("xs")
extern def keep_ref(xs: ptr) -> None from "libexample.a"
```

### Errors

An `extern def` call has no exception channel of its own, but most C APIs follow one of three conventions. Declare which with **`@ffi.errors`** and
every call raises a Nox exception on failure instead of returning a code you must remember to check:

```nox-fragment
class SysError(Exception):
    pass

def describe(code: int) -> str:
    return "code " + str(code)

@ffi.errors(raises=SysError, ok=0, errno=True, message="describe")
extern def chdir(path: str) -> int from "c"          # 0 = success, -1 = failure with errno set

@ffi.errors(raises=SysError, ok_min=0)
extern def dup(fd: int) -> int from "c"              # >= 0 = success

@ffi.errors(raises=SysError, null_is_error=True, errno=True)
extern def fopen(path: str, mode: str) -> ptr from "c"   # NULL = failure
```

| Argument | Meaning |
|---|---|
| `raises=E` | the exception class raised on failure (required); it is built from one message string |
| `ok=V` / `ok_min=V` / `null_is_error=True` | the success test, **exactly one**: result `== V`; result `>= V`; result is not NULL/0 |
| `errno=True` | append `strerror(errno)` to the message (needs `import nox.ffi`; the value is read right after the call) |
| `message="fn"` | append `fn(code)` where `def fn(code: int) -> str` is a top-level function of yours |

The raised message reads `chdir failed (code -1): describe(-1): No such file or directory`. The result type must be an integer (`ok=`/`ok_min=`) or a `ptr`/integer
(`null_is_error=True`); `@ffi.errors` cannot be combined with `@ffi.callback`. Calls are compiled through a small wrapper the compiler writes for you, so the
raw declaration keeps its C symbol name. For APIs with other conventions (an out-parameter, a separate `get_last_error()`), wrap the call in a Nox function
that checks it and raises.

## Callbacks

Native code may call back into Nox through an ordinary top-level function, using the **trailing-userdata convention** that most C libraries
(`qsort_r`, GLib, libuv) follow: the callback's last parameter is a `void*` that the library hands back untouched. Mark the declaration
with `@ffi.callback("cb", "userdata")`, naming the callback parameter and the `userdata` parameter; the compiler fills `userdata` itself
(you do **not** write that argument at the call site) and generates the trampoline.

```nox-fragment
def add_ints(a: int, b: int) -> int:
    return a + b

@ffi.callback("cb", "userdata")
extern def c_apply(cb: (int, int, ptr) -> int, a: int, b: int, userdata: ptr) -> int from "add.o"

print(c_apply(add_ints, 3, 4))
```

Rules: the callback type's last parameter must be `ptr`; every parameter and the result must be `int`, `float`, `bool` or `ptr`; the target must
be a plain top-level, non-`async`, non-`extern` `def`, passed by name, **or** a `nox.ffi.Callback[F]` handle that wraps a lambda, closure or bound method (see below). An exception escaping the callback
terminates the program.

The userdata does not have to be the callback's last parameter: `@ffi.callback("cb", "userdata", ud_index=0)` says it is parameter 0 of the callback type (C APIs such as `sqlite3_exec` put it
first). Pass `None` where the callback goes to give the library a NULL function pointer (and a NULL userdata) when it accepts "no callback".

### Stored callbacks

The native side may keep the callback and call it **later**, from any later point of the program: register it in one call (`reg_set(on_event)`),
fire it from another (`reg_fire(20)`), replace it by registering a different function. The compiler passes the same hidden `userdata` both times, so
nothing else is needed. Two rules keep this safe: call the stored function **only on a thread Nox started** (the main thread or one of its own worker
threads) — never from an OS thread the native library created itself — and **never after the program has finished** (an event loop that outlives
`main`). To pass a **lambda, closure or bound method**, wrap it in a `nox.ffi.Callback[F]` handle and give the handle where the callback goes; close it with `close()` when the library is done with it ([`nox.ffi`](../stdlib/ffi.md)).

## Raw pointers

`ptr` is an opaque address; `ptr[T]` is a typed address. They are only usable in [`lowlevel`](memory.md#lowlevel-blocks) code and exist
for FFI, kernels and device access:

| Operation | Meaning |
|---|---|
| `ptr[T](addr)` | a typed pointer from an `int` address |
| `ptr_to_int(p)`, `ptr_from_int(n)` | address ↔ integer |
| `ptr_offset(p, i)` | `p + i` elements (typed) |
| `ptr_read(p)`, `ptr_write(p, v)` | typed load / store |
| `ptr_read_volatile`, `ptr_write_volatile` | loads/stores the optimiser must not elide (memory-mapped I/O) |
| `memory_fence()`, `compiler_fence()` | ordering barriers |
| `ptr_of(xs)` | the data pointer of a `list[int]`, `list[float]` or a list of fixed-width integers, as `ptr[T]` — zero-copy hand-over to native code (see below) |
| `detach(x)`, `adopt(p)` | turn a managed object into a raw pointer, and take a raw pointer back as a managed object of a given class |

Typed reads and writes are type-checked: `ptr_write(p, v)` requires `v` to have the pointee type. The [`nox.mem`](../stdlib/mem.md) module wraps
the common patterns (`copy`, `move`, `set`, volatile access) so ordinary code rarely needs a `lowlevel` block of its own.

### Passing a list to native code without copying

`ptr_of(xs)` (inside `lowlevel`) gives the address of a list's elements, laid out contiguously at their natural width (`list[int]` as 8-byte integers, `list[u8]` as bytes, `list[float]` as doubles, and so on), typed as `ptr[T]`. Native code can then read or fill the list in place:

```nox-fragment
extern def memset(p: ptr, c: int, n: int) -> ptr from "c"

buf: list[u8] = [u8(0), u8(0), u8(0), u8(0)]
lowlevel:
    memset(ptr_from_int(ptr_to_int(ptr_of(buf))), 255, 4)
print(buf[0])      # 255
```

Rules: the argument must be a variable or a field (not a call result, whose list would be freed with the temporary); only `list[int]`, `list[float]` and lists of fixed-width integers are accepted. The pointer is valid until the list is released **or grows** (`append` moves the elements to a bigger buffer; the list itself stays put, so call `ptr_of` again after growing), exactly like any other `lowlevel` pointer, and lies inside the [trust boundary](#the-trust-boundary). Compared with copying the elements into a native buffer, this costs nothing per element (0.08 ns/element against 0.36 ns in the FFI benchmark).

**What is stable and what is not.** The only supported ways to hand a list's elements to native code are `ptr_of(xs)` (above) and the `nox.ffi` wrappers. Everything else about the in-memory representation is an implementation detail and may change between releases:

- A list is a reference-counted block whose header holds `len`, `cap` and a `data` pointer; the elements may live inline or in a separate buffer, and growing replaces the buffer while the header stays put. Native code must never walk backwards from `data` to find a reference-counting header (an assumption such as "`data - 16` is the reference count" is wrong for lists), never free or `realloc` a list's buffer, and never keep a pointer across an `append`, `insert`, `extend` or any call that may grow the list.
- There is no "detach" or "adopt" operation that transfers ownership of a list buffer to or from native code. To keep a list alive on the native side use `retains(xs)` on the `extern def` ([Ownership across the call](#ownership-across-the-call-retains-and-ffiescape)); to receive native memory, copy it into a Nox list.
- A list that several workers use at the same time must not be handed out as a raw pointer: growth is not synchronised against native readers. Lists that the compiler treats as shared (module-level lists used by `spawn`ed work) are accessed through locked operations only, and `spawn` arguments that are mutated are rejected at compile time (`SpawnSharedMutation`).

## Sizes and layouts

`sizeof(T)`, `alignof(T)` and `offsetof(T, "field")` work for every type; `@repr("C")` and `@packed` give classes a defined layout to share
with C structs ([Classes](classes.md#layout-control-for-foreign-code)).

## The trust boundary

**`extern def` is raw native code execution.** The compiler marshals types and tracks reference counts around the call, but it cannot
constrain what the native function does: it runs with the full authority of the process — memory access, files, network — outside Nox's
type and ownership guarantees. Consequently:

- A bug in native code (bad alignment, an out-of-bounds write, retaining a pointer it was told not to) can corrupt the whole program.
- `lowlevel` blocks are part of the same boundary: they relax the allocation strategy, but `extern def` calls inside them are no safer.
- A **dependency** listed in `nox.json` may declare its own `extern def`s; adding it means trusting its native code
  ([Security](../reference/security.md)).
- The standard library's `nox.fs` and `nox.os` perform no path validation; sanitise untrusted paths yourself.

Nox deliberately has no "safe mode" for `extern def` in 2.0 — a sandbox needs a dedicated security design.

## Other foreign-code mechanisms

- **Nox Native Interface (NNI)** — a stable C ABI with opaque handles for plugins that must not depend on the runtime's layouts
  ([NNI](../apis/nni.md), [Plugin API](../apis/plugin-api.md)).
- **WebAssembly** — a WASM module can be imported like a native library; importing a WASM module is separate from compiling Nox *to* WASM (`--target wasm32-wasi`, [WebAssembly](../tools/wasm.md)).
