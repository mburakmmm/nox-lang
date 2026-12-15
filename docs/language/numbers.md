# Numbers

Nox has three numeric families: the 64-bit signed integer `int`, the IEEE-754 double `float`, and the ten fixed-width integer
types. `bool` is a separate type and never behaves as a number.

## `int`

`int` is a signed 64-bit two's-complement integer. Arithmetic on plain `int` **wraps around** on overflow, identically on both
backends:

```nox
big: int = 9223372036854775807
print(big + 1)
print(3 ** 40)
```

```output
-9223372036854775808
-6289078614652622815
```

To wrap deliberately at another width, compute in `int` and mask: `(x * 31 + c) & 0xFFFFFFFF`.

### Arithmetic operators

| Operator | Meaning | Result type |
|---|---|---|
| `a + b`, `a - b`, `a * b` | addition, subtraction, multiplication | `int` (or `float` if either side is `float`) |
| `a / b` | true division | **always `float`** |
| `a // b` | floor division (rounds toward −∞) | `int` / `float` |
| `a % b` | remainder with the **sign of the divisor** | `int` / `float` |
| `a ** b` | exponentiation | `int` for two `int`s, otherwise `float` |
| `-a`, `+a` | negation, identity | same as operand |

```nox
print(7 // 2, -7 // 2, 7 % 3, -7 % 3, 7 % -3, 7 / 2)
print(5.0 // 2.0, -5.0 // 2.0, 5.5 % 2.0, -5.5 % 2.0)
```

```output
3 -4 1 2 -2 3.5
2.0 -3.0 1.5 0.5
```

**Integer power** `int ** int` is exact integer arithmetic (square-and-multiply with the same wrap-around as `*`), not a
floating-point `pow`. A negative exponent yields the truncated reciprocal, which is `0` unless the base is `1` or `-1`;
`0 ** negative` raises `ZeroDivisionError`. Use floats for fractional results: `2.0 ** -1` is `0.5`.

```nox
print(2 ** 10, (-2) ** 3, 2 ** -1, 2.0 ** -1, 2 ** 0.5)
```

```output
1024 -8 0 0.5 1.4142135623730951
```

### Division by zero

Integer `//` and `%` with a zero divisor raise `ZeroDivisionError` (catchable like any exception). Floating-point `/`, `//`
and `%` follow IEEE-754 and never raise: they produce `inf`, `-inf` or `nan`.

```nox
x: float = 1.0 / 0.0
print(x, -x, x - x)
try:
    print(1 // 0)
except ZeroDivisionError as e:
    print("caught:", e.message)
```

```output
inf -inf nan
caught: sifira bolme
```

### Bitwise operators

`&`, `|`, `^`, `~`, `<<`, `>>`, `>>>` work on `int` and on fixed-width integers. `>>` is an arithmetic shift for signed values;
`>>>` (and `>>>=`) is a logical shift that fills with zeros within the type's own width, so `i8(-1) >>> 4` is `15` and `-16 >>> 60` is
`15`. For unsigned types `>>>` and `>>` are the same. A shift count outside `[0, width)` raises `ValueError`.

```nox
print(1 << 4, 256 >> 2, 6 & 3, 6 | 3, 6 ^ 3, ~5)
```

```output
16 64 2 7 5 -6
```

## `float`

`float` is an IEEE-754 binary64. Mixed `int`/`float` arithmetic promotes the integer to `float`; `int → float` is also implicit on
assignment (`x: float = 3`). Comparisons between `int` and `float` compare mathematically.

### Printing floats

Printing follows Python's `repr`: the **shortest digit string that round-trips**, always with a `.0` for whole values, switching
to scientific notation outside `1e-4 <= |x| < 1e16`, and `inf`, `-inf`, `nan` for the special values. `print`, `str(x)`,
f-strings and the printing of containers all agree.

```nox
print(0.1 + 0.2, 1e16, 1.5e-7, 100.0, 1 / 3, 2.5, -0.0)
```

```output
0.30000000000000004 1e+16 1.5e-07 100.0 0.3333333333333333 2.5 -0.0
```

## Conversions

Everything except `int → float` is explicit. The conversion functions are spelled like the types:

| Call | From | Behaviour |
|---|---|---|
| `int(x)` | `float` | truncates toward zero (`int(-3.9) == -3`) |
| `int(x)` | `str` | parses a decimal integer; a bad string raises `ValueError` |
| `int(x)` | `bool` | `0` or `1` |
| `int(x)` | fixed-width integer | widens; a `u64`/`usize` above `9223372036854775807` terminates the program |
| `float(x)` | `int`, `bool`, fixed-width, `str` | exact where representable; a bad `str` raises `ValueError` |
| `str(x)` | `int`, `float`, `bool`, `str`, containers, classes | the same text `print` shows |
| `bool(x)` | `bool`, `int`, `float`, `str`, `list`, `dict`, classes | truthiness (zero, empty, `__bool__`) |
| `u8(x)`, `i32(x)`, … | `int`, `float`, other fixed-width | range-checked narrowing/widening |

```nox
print(int(3.9), int(-3.9), int("42"), float("2.5"), float(3), str(3.0), int(True))
```

```output
3 -3 42 2.5 3.0 3.0 1
```

## Rounding and the numeric built-ins

`round(x)` rounds half to even and returns an `int` (`round(2.5) == 2`, `round(3.5) == 4`). `round(x, n)` returns a `float`
and rounds the *exact binary value* like Python, so `round(2.675, 2)` is `2.67`. `abs`, `min`, `max`, `sum` and `divmod` are
described in [Built-in functions](builtins.md); `nox.math` ([stdlib](../stdlib/math.md)) has the transcendental functions.

```nox
print(round(2.5), round(3.5), round(-2.5), round(2.675, 2), round(3.14159, 3))
print(abs(-3), abs(-2.5), min(1, 2), max(1.5, 2.0), divmod(17, 5))
```

```output
2 4 -2 2.67 3.142
3 2.5 1 2.0 (3, 2)
```

## Fixed-width integers

`i8 i16 i32 i64 isize` and `u8 u16 u32 u64 usize` exist for byte-level code, binary formats and `lowlevel`. Their rules differ
deliberately from `int`:

- They **never mix implicitly** — with each other, with `int`, or with `float`. `u8 + i32` and `u8 + int` are compile errors.
- A literal fits implicitly where the value is in range: `b: u8 = 200` is fine, `b: u8 = 300` is a compile error.
- So does a **constant**: a module-level `NAME: int = <literal>` that is never reassigned anywhere in the program, and any expression built only from literals and such
  names with `+ - * | & ^ << >> ~` (`FLAG_A | FLAG_B`), is accepted where a fixed-width integer is expected when its value is in range (`x: i32 = FLAG_A | FLAG_B`,
  `f(FLAG_A)` for an `i32` parameter). A value that does not fit is a compile error naming the constant value; a variable that is ever reassigned is not a constant.
  This is what lets the `#define` flags that [`noxc bindgen`](../tools/bindgen.md) writes be passed to C functions without `i32(...)`.
- Conversion is explicit and **range-checked on every backend**: `u8(300)` terminates the program, `u8(-1)` too.
- **Overflow of `+`, `-` and `*` terminates the program** with a message (`'u8' integer overflow`), on both backends. Plain `int`
  wraps; fixed-width does not.
- `usize`/`isize` are as wide as the pointer (64 bits on all supported targets).
- `%`, `//` and `**` are not defined on fixed-width values; convert with `int(x)` first. Unary `-` on an unsigned type is a
  compile error.
- Comparisons use the signedness of the type.
- `list[u8]` and the other fixed-width list types are stored byte-packed.

```nox
a: u8 = 200
b: u8 = 55
total: u8 = a + b
print(total, int(total) // 7, u8(int(total) % 2))
```

```output
255 36 1
```

## `f32`

`f32` is a 32-bit IEEE-754 float, for code that wants half the memory of `float` or matches a 32-bit C/GPU/SIMD
interface. It follows the fixed-width rule:

- It **never mixes implicitly** with `float`, `int` or fixed-width integers; convert with `f32(x)`, `float(a)` or `int(a)`
  (`int` truncates toward zero). A numeric **literal** adapts: `a * 2`, `x: f32 = 0.1`, `scale(1.5, 2)`.
- `+ - * /` give an `f32`; unary `-` and the comparisons work as for `float`. `%`, `//` and `**` are not defined; convert to
  `float` first.
- Printing and `str()` use the shortest digits that read back as the same `f32`, so `f32(0.1)` prints `0.1`.
- `f32` works in locals, parameters, return values and class fields (including `@value` classes). It cannot be a container
  element yet (`list[f32]`, `array[f32, N]`, `dict[K, f32]`, `f32 | None`); that is a compile error.

```nox
def demo() -> None:
    a: f32 = 0.1
    acc: f32 = 0
    for i in range(10):
        acc += a
    print(a + 0.2, acc, float(a))

demo()
```

```output
0.3 1.0000001 0.10000000149011612
```

## SIMD vectors

`f64x2`, `f64x4`, `f32x4` and `f32x8` are built-in vectors of 2–8 float lanes; `i64x2`, `i64x4` (lanes of `int`),
`i32x4`, `i32x8` (lanes of `i32`) and `u8x16`, `u8x32` (lanes of `u8`) hold integers. Each operation works on all lanes at once; on
the LLVM backend this compiles to the CPU's vector instructions, on QBE to the same result lane by lane. No import is
needed — the types and the `simd.` functions are always available.

- Build with `f64x4(1, 2, 3, 4)` (one value per lane), `f64x4.splat(x)` (every lane `x`) or `f64x4.load(xs, i)`, which
  reads `xs[i]` … `xs[i + 3]` with a single bounds check. Float vectors load from a `list[float]` (`f32` vectors convert
  the values); integer vectors from a list of their lane type: `list[int]`, `list[i32]`, `list[u8]` (or `array[...]`).
  `simd.store(v, xs, i)` writes the lanes back.
- `+ - * /` and unary `-` are lane-wise. One side may be a scalar of the lane type (or a number literal), which is used in
  every lane: `v * 2`, `1 - v`.
- Integer vectors have `+ - *`, which **wrap** around in every lane (`u8x16.splat(250) + 10` has lanes `4`), unary `-`
  (signed types), `& | ^ ~`, and shifts by one `int` for all lanes: `v << n`, `v >> n` (arithmetic for signed lanes),
  `v >>> n` (logical). The amount is taken modulo the lane width, so `i32x4 << 33` is `<< 1`. There is no `/`.
- `v[i]` reads one lane; `i` must be a constant.
- `a == b` is `True` when every lane is equal; `!=` is its negation. There is no `<` on vectors.
- Lane-wise comparisons return a **mask**: `simd.eq ne lt le gt ge(a, b)`. A mask has the integer vector type of the
  same shape (`f64x4` → `i64x4`, `f32x4` → `i32x4`; an integer vector's mask has its own type, `u8` lanes compare
  unsigned), each lane all ones (`-1`, or `255` for `u8`) or `0`. Masks combine with `& | ^`, and
  are tested with `simd.any(m)` / `simd.all(m)` or used to choose lanes with `simd.select(m, a, b)`.
- `simd.sum(v)`, `simd.min(v)`, `simd.max(v)` reduce left to right (an integer sum wraps in the lane type). `simd.min(a, b)` and `simd.max(a, b)` are lane-wise.
  `simd.sqrt(v)` (float) and `simd.abs(v)` (float and signed integer) apply to each lane.
- `print` and `str()` show `f64x2(1.0, 2.0)`.
- Vectors are values: assignment copies, and nothing can change a vector in place. They can be locals, parameters and
  return values. They cannot yet be stored in a list, dict, class field, `Optional` or module-level variable; keep the data
  in a list and load it.

```nox
def dot(xs: list[float], ys: list[float]) -> float:
    acc: f64x4 = f64x4.splat(0)
    i: int = 0
    while i + 4 <= len(xs):
        acc = acc + f64x4.load(xs, i) * f64x4.load(ys, i)
        i += 4
    s: float = simd.sum(acc)
    while i < len(xs):
        s += xs[i] * ys[i]
        i += 1
    return s

def demo() -> None:
    v: f64x4 = f64x4(1, -2, 3, -4)
    neg: i64x4 = simd.lt(v, f64x4.splat(0))
    print(simd.select(neg, -v, v), simd.any(neg))
    print(dot([1.0, 2.0, 3.0, 4.0, 5.0], [1.0, 1.0, 1.0, 1.0, 2.0]))

demo()
```

```output
f64x4(1.0, 2.0, 3.0, 4.0) True
20.0
```

```nox
def count_byte(bs: list[u8], b: u8) -> int:
    key: u8x16 = u8x16.splat(b)
    n: int = 0
    i: int = 0
    while i + 16 <= len(bs):
        n += int(simd.sum(simd.eq(u8x16.load(bs, i), key) & 1))
        i += 16
    while i < len(bs):
        if bs[i] == b:
            n += 1
        i += 1
    return n

def demo() -> None:
    bs: list[u8] = []
    for i in range(40):
        bs.append(u8(i % 7))
    print(count_byte(bs, u8(3)), u8x16.splat(250) + 10 == u8x16.splat(4), i32x4(1, -8, 3, 4) >> 1)

demo()
```

```output
6 True i32x4(0, -4, 1, 2)
```

`sizeof(T)`, `alignof(T)` and `offsetof(T, "field")` query sizes; `@repr("C")` and `@packed` choose class layouts (see
[Foreign functions](ffi.md)).

## Booleans

`bool` has the two values `True` and `False`. It does not participate in arithmetic (`True + 1` is a compile error) — convert with
`int(b)` when a number is needed. `and`, `or` and `not` operate on `bool` and short-circuit; conditions in `if`, `while`, `assert` and
the ternary must be `bool` (there is no implicit truthiness except through `bool(x)`).
