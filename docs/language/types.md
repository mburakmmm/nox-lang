# Types

Every Nox value has a static type known at compile time. Types are written in annotations and are **mandatory** on variable
declarations, parameters and return values. There is no `Any` and no implicit dynamic fallback — not even inside
[`lowlevel`](memory.md#lowlevel-blocks) blocks.

## Declaring variables

A name is introduced by its first assignment, which must carry the type:

```nox
count: int = 0
name: str = "nox"
ratio: float = 0.5
ready: bool = True
count = count + 1      # later assignments omit the annotation
print(count, name, ratio, ready)
```

```output
1 nox 0.5 True
```

### Inferred local declarations (`:=`)

Inside a function or method you may leave the type off and let the compiler take it from the value with `name := expression`. The result is exactly
the same as writing the type yourself — the type is still static and fixed for the scope:

```nox
def total(xs: list[int]) -> int:
    n := len(xs)          # int
    scale := 1.5          # float
    label := f"{n} items" # str
    s := 0
    for x in xs:
        s = s + x
    print(label, scale * s)
    return s

total([1, 2, 3])
```

```output
3 items 9.0
```

Rules: `:=` is for function and method locals only (module-level names, class fields and parameters still carry their type). The right-hand side must
carry its own type, so `x := None`, `xs := []` and `d := {}` are errors — write `xs: list[int] = []` there. A call that returns `None` cannot be
assigned. `x := find(k)` gives the optional type `T | None` and must be narrowed before use. A variable captured by `nonlocal` needs an explicit type
on its first declaration. Style rule of thumb: use `:=` when the right-hand side already shows the type (`Node(...)`, `len(xs)`, a literal) and
write the annotation when it does not.

Assigning a value of the wrong type is a compile error. Re-declaring a name in the same scope with a *different* type is a
compile error too (this includes reusing a loop variable name for loops over different element types). The one implicit
conversion is `int → float` on assignment and in mixed arithmetic.

## Type aliases

`type Name = <type>` gives a type a second name. It is a module-level statement; every use of the alias is replaced by the type it stands for before type checking, so an alias and its target are the same type:

```nox
type Scores = dict[str, list[int]]
type Id = int

def best(s: Scores, who: str) -> Id:
    top: Id = 0
    for v in s[who]:
        if v > top:
            top = v
    return top

print(best({"ann": [3, 9, 4]}, "ann"))
```

```output
9
```

Aliases are **module scoped**. An alias defined in an imported module is reached as `module.Name` (also through `import module as m`) or with `from module import Name`, and two modules may define aliases of the same name without clashing. If the module has an `__all__` list, an alias that is not listed there cannot be used from outside. Aliases may refer to each other in a chain of any length; a real cycle (`type A = list[A]`, or `A` → `B` → `A`) is an error that names the chain.

Aliases may refer to one another (a cycle is an error), may be used before their definition, and cannot share a name with a class or function. Generic aliases (`type Pair[T] = …`) and aliases inside functions are not supported, and an alias is not exported from its module (import the target type instead).

## The scalar types

| Type | Values | Notes |
|---|---|---|
| `int` | signed 64-bit integer | wraps on overflow ([Numbers](numbers.md)) |
| `float` | IEEE-754 double | printed like Python's `repr` |
| `bool` | `True`, `False` | never converts to or from `int` implicitly |
| `str` | immutable UTF-8 text | indexed by code point ([Strings](strings.md)) |
| `bytes` | immutable byte string | indexed by byte (`0..255`); never converts to or from `str` implicitly |
| `None` | the single value `None` | the type of "no value"; also the return type of procedures |

### Binary data: `bytes`

`bytes` is an immutable sequence of bytes (`0..255`), distinct from `str`: a `str` is text, `bytes` is raw data (a network packet, a file's contents, a hash). The two never
convert implicitly; use `s.encode()` (UTF-8) and `b.decode()` (raises `ValueError` on invalid UTF-8). Literals are `b"..."` with the escapes `\n \t \r \\ \' \" \0 \xHH`; only
ASCII characters may appear literally.

Everything is **byte-based**: `len(b)`, `b[i]` (an `int`, negative indices count from the end, out of range raises `IndexError`), `b[lo:hi]` (no step), `for x in b`
(each `x` is an `int`), `+`, the comparisons (byte order), `x in b` (an `int` byte, or a `bytes` sub-sequence) and use as a `dict` key. Conversions: `bytes([104, 105])`
(from `list[int]`/`list[u8]`, values must be `0..255`), `b.to_list()` (a `list[u8]`), `b.hex()`. `print(b)` and `repr(b)` show Python's `b'...'` form. Embedded
zero bytes are ordinary data (comparison, hashing and dictionary keys are length-aware).

```nox
data: bytes = b"ab\x00\xff"
print(len(data), data[1], data[1:3])
print(data.hex(), "é".encode())
total: int = 0
for x in data:
    total = total + x
print(total, 255 in data, data + b"!" == b"ab\x00\xff!")
print(bytes([72, 105]).decode())
```

```output
4 98 b'b\x00'
616200ff b'\xc3\xa9'
450 True True
Hi
```

### Fixed-width integers

For byte-level work, binary formats and `lowlevel` code there are ten more integer types:

`i8 i16 i32 i64 isize` and `u8 u16 u32 u64 usize`.

They never mix implicitly — with each other, with `int` or with `float`. Convert explicitly with the type name used as a
function: `u8(200)`, `int(b)`. **Overflow of `+`, `-` and `*` on a fixed-width integer terminates the program** with a message,
identically on both backends; plain `int` wraps. `list[u8]` and friends are stored byte-packed.

```nox
b: u8 = u8(200)
c: u8 = u8(55)
print(int(b) + int(c), b + c)
```

```output
255 255
```

## Collection types

| Type | Written as | Literal |
|---|---|---|
| list | `list[T]` | `[1, 2, 3]` |
| dictionary | `dict[K, V]` | `{"a": 1}` |
| set | `set[T]` | `{1, 2, 3}` (and `set()` for the empty set) |
| tuple | `tuple[A, B, ...]` | `(1, "x")` |

- A `list[T]` is a growable array; elements may be of any single type, including other lists and classes.
- A `dict[K, V]` keeps **insertion order**. Keys are `int`, `float`, `bool` or `str`; values are `int`, `float`, `bool`, `str`,
  a class, a `list[T]` or a `dict`.
- A `set[T]` holds unique elements of type `int`, `float`, `bool` or `str` and iterates in insertion order.
- A tuple is an immutable value with a fixed number of elements of possibly different types; it cannot be a dictionary key and
  cannot be iterated.

The empty literals `[]` and `{}` take their type from the surrounding context (an annotated declaration, a parameter, a return
type):

```nox
names: list[str] = []
table: dict[str, int] = {}
names.append("ada")
table["ada"] = 1
pair: tuple[str, int] = ("ada", 1)
unique: set[int] = {3, 1, 3}
print(names, table, pair, len(unique))
```

```output
['ada'] {'ada': 1} ('ada', 1) 2
```

The same holds for empty literals nested inside a literal whose type is known: `grid: list[list[int]] = [[], [1, 2]]` and
`index: dict[str, list[int]] = {"a": []}` are accepted. The type also flows into these places:

- assignment to an optional variable: `found: list[str] | None = None` then `found = []`;
- the element of a comprehension whose result type is known: `rows: list[list[int]] = [[] for i in range(3)]`, `table: dict[str, list[int]] = {k: [] for k in keys}`;
- the argument of `append`, `insert` and `extend` on a typed list: `grid.append([])`;
- the right operand of `+` / `+=` on lists: `grid += [[]]`;
- both branches of a conditional expression: `r: list[int] = [] if empty else [1]`;
- the default of `get`: `table.get("k", [])`.

An empty literal with no surrounding type (`len([])`) is still an error: declare the type first.

See [Expressions](expressions.md) and [Built-in functions](builtins.md) for the operations on collections.

### Fixed-size arrays: `array[T, N]`

`array[T, N]` is a list whose length never changes. `N` is an integer literal or a module-level `int` constant that is never
reassigned (between 1 and 16777216). Build one with `array[T, N](fill)` (the fill value is evaluated once) or with a list literal of
exactly `N` elements where an array is expected. Reading, indexed assignment, `for`, `in`, `sort`, `reverse`, slicing, `print` and
`==` behave as for lists; `a.copy()` is again an array, while slices, `a + b`, `a * k` and `sorted(a)` give a new `list[T]`.

- `len(a)` is the constant `N`, and an index known at compile time is checked at compile time: `a[0]`/`a[N - 1]` need no runtime
  bounds check, and an out-of-range constant index is a type error.
- `append`, `extend`, `insert`, `pop`, `remove`, `clear` and `del a[i]` are type errors on an array, as is a literal of the wrong
  length, a comprehension or `*` unpacking.
- An array can be passed wherever a `list[T]` is expected: it is the same object, not a copy. If code that sees it as a list tries to
  change its length, the operation raises `ValueError` and leaves the array unchanged. A `list[T]` cannot be used as an array.

```nox
SIZE: int = 4

def total(xs: list[int]) -> int:
    return sum(xs)

def grow(xs: list[int]) -> None:
    xs.append(0)

grid: array[int, SIZE] = array[int, SIZE](0)
grid[1] = 5
rgb: array[float, 3] = [1.0, 0.5, 0.25]
print(len(grid), grid, rgb[2], total(grid))
try:
    grow(grid)
except ValueError as e:
    print(e)
```

```output
4 [0, 5, 0, 0] 0.25 5
an 'array' has a fixed size; its length cannot change
```

## Class and protocol types

Every `class` declares a type of the same name; every `protocol` declares a structural interface type (see [Classes](classes.md)
and [Protocols and generics](protocols-generics.md)). Class instances are reference values: assigning one to another variable
shares the object.

## Optional types

`T | None` means "a `T` or `None`". It is available for `str`, `list`, `dict`, classes and the scalar types:

```nox
def first_word(text: str) -> str | None:
    if text == "":
        return None
    return text.split(" ")[0]

w: str | None = first_word("hello world")
if w is not None:
    print(w.upper())
```

```output
HELLO
```

Use `x is None` / `x is not None` (or `== None` / `!= None`) to test. After such a test the optional is **narrowed** to `T`
inside the matching branch, through `and`/`or`/`not`, and after a guard whose branch always exits:

```nox
def length_or_zero(s: str | None) -> int:
    if s is None:
        return 0
    return len(s)

print(length_or_zero(None), length_or_zero("abc"))
```

```output
0 3
```

A field can be narrowed too, as long as the optional holds a class, list, dict or `str` (`n.next != None`, `a.b.c is None`): inside the branch (and after a guard that exits) `n.next` is a plain `T`. The narrowing is dropped as soon as the compiler can no longer prove it: an assignment to the field or to any name on its path (`n.next = x`, `n = other`), a call to your own function or method (it might clear the field), or an `await`. Scalar optionals (`int | None`) are not narrowed through a field; copy the field into a local first.

The default-filling form narrows too: after `if x is None: x = <value of type T>` (no `elif`/`else`, the assignment at the top level of the body) `x` is a plain `T` for the rest of the block, because both paths leave it non-`None`. This applies to `str`, `list`, `dict` and class optionals; an assignment inside a nested `if` does not count.

The guard form (`if x is None: raise ...` / `return`) narrows function and method locals and parameters. It does not narrow **module-level** variables in top-level script code (they are program-wide globals): wrap the code in a function or use the `if x is not None:` form there.

Using an un-narrowed optional where a plain `T` is needed is a compile error. `print(x)` shows `None` or the value; `str(x)` and
f-strings need a narrowed value. A scalar optional (`int | None`) is boxed internally — this is invisible to the program.

## Function types

A function type is written `(P1, P2) -> R`. Top-level functions, nested functions, lambdas and bound closures are values of
function type and can be stored, passed and returned ([Functions](functions.md)):

```nox
def apply(f: (int) -> int, x: int) -> int:
    return f(x)

def double(n: int) -> int:
    return n * 2

print(apply(double, 21), apply(lambda n: n + 1, 41))
```

```output
42 42
```

## Generic types

User code can declare generic functions, methods and classes with type parameters in square brackets (`def first[T](xs: list[T])
-> T`, `class Box[T]`). Each use is specialised at compile time (monomorphisation); nothing is boxed or erased. The built-in
generic types are `Task[T]`, `Channel[T]`, `ThreadHandle[T]` and `ThreadChannel[T]` ([Concurrency](concurrency.md)), and
`ptr[T]` ([Foreign functions](ffi.md)). See [Protocols and generics](protocols-generics.md).

## Pointers

`ptr` is an opaque machine pointer and `ptr[T]` a typed one; they exist for foreign-function interfaces and `lowlevel` code and
are covered in [Foreign functions](ffi.md). Ordinary Nox code never needs them.

## Type compatibility summary

- Types are **nominal** for classes and **structural** for protocols.
- There is no subtyping among the built-in types; `int` and `float` mix in arithmetic (result `float`), everything else is an
  explicit conversion: `float(x)`, `int(x)`, `str(x)`, `bool(x)`, `list(x)`.
- A subclass instance can be used where its base class is expected (single inheritance).
- Two function types are compatible when their parameter and return types are identical.
