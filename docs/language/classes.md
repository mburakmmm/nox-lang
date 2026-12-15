# Classes

A `class` declares a new reference type with fields and methods. Nox supports [multiple inheritance](#several-bases-multiple-inheritance), special ("dunder") methods
for operators and protocols, and structural [protocols](protocols-generics.md). There are no metaclasses and no dynamic attribute creation.

## Fields

A class's fields are fixed. They can be established three ways, and all may be used in the same class:

1. **Implicitly**, by the first `self.name = expr` assignment inside `__init__` (the type is inferred from the expression), or
2. **With an annotation**, `self.name: type = expr` inside `__init__`: the declared type is the field's type, so an empty `[]` or `{}` or a `None` needs no further hint (`self.items: list[int] = []`), or
3. **Explicitly**, with a bare `name: type` line in the class body (no initialiser — the assignment itself still happens in `__init__`).

If a field is declared explicitly it must actually be assigned in `__init__`; an unassigned declared field is a compile error, never a
zeroed value. Fields can only be *created* in `__init__`: assigning a new `self.name` from another method is a compile error. Values shared by
the whole class are [class attributes](#class-attributes-and-constants).

### Class attributes and constants

`NAME: type = literal` in a class body declares a **constant**: `int`, `float`, `bool` or `str`, with a literal value (a leading `-` is allowed). It is not a field and takes no space in an instance. Read it as `ClassName.NAME`, `self.NAME` or `obj.NAME`; the compiler replaces the read with the literal. Subclasses inherit them. The value cannot be an expression (`N: int = 1 + 2` is an error).

If the program **assigns** the name anywhere (`ClassName.NAME = value`, `ClassName.NAME += 1`, in a method, a function or another module), it is a
**mutable class attribute** instead: one storage shared by the class, its subclasses and every instance, held like a module-level variable, and
reads see the latest value. Names that are never assigned stay compile-time constants. Assign through the declaring class: `self.NAME = v` and
`Sub.NAME = v` are compile errors (instances and subclasses have no copy of a class attribute). Mixins share the attribute with the class that
declares it.

```nox
class Limits:
    MAX: int = 5
    RATE: float = 2
    count: int

    def __init__(self) -> None:
        self.count = 0

    def room(self) -> int:
        return Limits.MAX - self.count

print(Limits.MAX, Limits().room())
```

```output
5 5
```

```nox
class Counter:
    count: int = 0
    LIMIT: int = 3

    def __init__(self) -> None:
        Counter.count += 1

    @staticmethod
    def reset() -> None:
        Counter.count = 0

a: Counter = Counter()
b: Counter = Counter()
print(Counter.count, a.count, Counter.LIMIT)
Counter.reset()
print(b.count)
```

```output
2 2 3
0
```

```nox
class Account:
    """A bank account."""
    owner: str
    balance: int

    def __init__(self, owner: str, balance: int) -> None:
        self.owner = owner
        self.balance = balance

    def deposit(self, amount: int) -> None:
        self.balance += amount

    def describe(self) -> str:
        return self.owner + ": " + str(self.balance)

acct: Account = Account("ada", 100)
acct.deposit(50)
print(acct.describe())
```

```output
ada: 150
```

## `self`

`self` is the first parameter of every method. It may be written bare (`def deposit(self, amount: int)`) or explicitly typed
(`self: Account`) — they are equivalent; the compiler always infers the enclosing class. This is the single sanctioned exception to
"every parameter has a type".

## Construction and identity

`ClassName(args)` allocates an instance and runs `__init__`. A class without `__init__` takes no constructor arguments. Class values are **references**: `b: Account = acct` makes both names
refer to one object, so a change through either is visible through both. Memory is reclaimed automatically ([Memory](memory.md)).

```nox
class Cell:
    v: int
    def __init__(self, v: int) -> None:
        self.v = v

a: Cell = Cell(1)
b: Cell = a
b.v = 9
print(a.v, a == Cell(9), a == Cell(1))
```

```output
9 True False
```

Equality `==` is **structural** by default: two instances of the same class are equal when all their fields are equal (recursively).
Define `__eq__` to override.

## Inheritance

`class Dog(Animal):` declares a subclass. Subclasses inherit fields and methods and may override methods; calls dispatch dynamically
through a vtable. `super().method(...)` calls the base implementation (and `super().__init__(...)` chains constructors). A value of a
subclass can be used wherever the base class is expected, including inside `list[Base]`. `except Base:` also matches every subclass
([Exceptions](exceptions.md)).

```nox
class Animal:
    name: str
    def __init__(self, name: str) -> None:
        self.name = name
    def speak(self) -> str:
        return self.name + " makes a sound"
    def intro(self) -> str:
        return "this is " + self.speak()

class Dog(Animal):
    def __init__(self, name: str) -> None:
        super().__init__(name)
    def speak(self) -> str:
        return self.name + " barks"

class Puppy(Dog):
    def speak(self) -> str:
        return "tiny " + super().speak()

zoo: list[Animal] = [Animal("cat"), Dog("rex"), Puppy("bit")]
for a in zoo:
    print(a.intro())
```

```output
this is cat makes a sound
this is rex barks
this is tiny bit barks
```

There is no `isinstance` and no run-time type test; use a protocol, a virtual method, or an `except` clause for dispatch on type.

### Several bases (multiple inheritance)

`class C(A, B, D):` is allowed. The **first** base is the primary base class (vtable dispatch, `super()`). Methods, declared fields and constants of the other
bases are compiled into `C` (so `C` has its own copy of each method, bound to `C`'s layout). Name resolution follows Python's order:
`C`'s own members, then `A` and its bases, then `B`, then `D`.

`C` is a **subtype of every base**: a `C` can be passed or stored wherever an `A`, a `B` or a `D` is expected (parameters, `list[B]`, fields, returns), the calls and
field accesses on that `B` reach the `C`'s own methods and state (overrides included), and `except B:` catches a `C` when the bases are exception classes
(`class Timeout(Retryable, Fatal)`). All bases see the same object: there are no pointer adjustments or wrapper objects.

As in Python, a mixin's `__init__` runs only when you call it, and you call a base's method explicitly with `Base.method(self, ...)`.
The compiler turns `Mixin.method(self, args)` into a call of a private copy of that method, and `A.method(self, args)` on the real base
into `super().method(args)`. A mixin's `__init__` may create fields, so the mixin keeps its own state:

```nox
class Animal:
    def __init__(self, name: str) -> None:
        self.name: str = name

    def speak(self) -> str:
        return self.name + " makes a sound"

class Swimmer:
    def __init__(self, depth: int) -> None:
        self.depth = depth
        self.laps = 0

    def swim(self) -> str:
        self.laps += 1
        return "swims to " + str(self.depth) + ", lap " + str(self.laps)

class Duck(Animal, Swimmer):
    def __init__(self, name: str) -> None:
        super().__init__(name)
        Swimmer.__init__(self, 3)

    def speak(self) -> str:
        return self.name + " quacks, then " + Animal.speak(self)

d: Duck = Duck("Donald")
print(d.speak())
print(d.swim(), "|", d.swim(), d.laps)
```

```output
Donald quacks, then Donald makes a sound
swims to 3, lap 1 | swims to 3, lap 2 2
```

A mixin may instead declare its state as a class-level field (`depth: int`); then `C.__init__` must assign it. The shared-name rules of Python apply: a field
or method name that appears in two bases is **one** attribute of `C`, so the two definitions must agree: the same field type and the same method signature
(a mismatch is a compile-time error). `Base.__init__(self, ...)` works for the direct base in any class and in a mixin's `__init__`.

The object layout of every class in an inheritance family that contains multiple inheritance is arranged so that each field keeps one storage slot across the
family (fields that are never present together share slots, so the cost is small); families without multiple inheritance keep the ordinary layout. Limits:
`super()` is an error inside a mixin method (the method is copied into `C`); generic classes cannot be bases of a multiple-inheritance class; `@repr("C")` and
`@packed` classes cannot take part.

### Concrete generic base classes

A generic class can be instantiated with concrete type arguments and used as the base of an ordinary class:

```nox
class Stack[T]:
    items: list[T]
    def __init__(self) -> None:
        self.items = []
    def push(self, v: T) -> None:
        self.items.append(v)

class IntStack(Stack[int]):
    def total(self) -> int:
        s: int = 0
        for x in self.items:
            s = s + x
        return s
```

`Stack[int]` is instantiated once and `IntStack` inherits its fields and methods (including `super()` and overriding) like from any other base; an `IntStack` can be
assigned to a `Stack[int]` variable. A generic class itself still cannot have a base (`class B[U](A[U])` is not supported).

## Special methods

A class may define special methods; the compiler rewrites each operator into an ordinary method call, so ownership, inheritance and
both backends need no special support.

| Syntax | Method |
|---|---|
| `a + b`, `a - b`, `a * b`, `a / b`, `a // b`, `a % b`, `a ** b` | `__add__`, `__sub__`, `__mul__`, `__truediv__`, `__floordiv__`, `__mod__`, `__pow__` |
| `a & b`, `a \| b`, `a ^ b`, `a << b`, `a >> b` | `__and__`, `__or__`, `__xor__`, `__lshift__`, `__rshift__` |
| `2 * v` (left operand not a class) | `__rmul__` (likewise `__radd__`, `__rsub__`, …) |
| `a == b`, `a != b` | `__eq__`, `__ne__` (or `not __eq__`) |
| `a < b`, `a <= b`, `a > b`, `a >= b` | `__lt__`, `__le__`, `__gt__`, `__ge__` (a missing one falls back to the reflected method of the right operand) |
| `-a`, `~a` | `__neg__`, `__invert__` |
| `x in a`, `x not in a` | `__contains__` |
| `a[i]`, `a[i] = v` | `__getitem__`, `__setitem__` |
| `len(a)` | `__len__` |
| `str(a)`, `print(a)`, `f"{a}"` | `__str__` |
| `repr(a)`, and the elements of printed containers | `__repr__` (else `__str__`, else the structural form) |
| `bool(a)` | `__bool__`, else `__len__() != 0`, else `True` |
| `for x in a` | `__next__() -> T \| None` (lazy: one value per pull, `None` ends it) or `__iter__` returning a `list[T]` |

Comparison methods must return `bool`, `__len__` an `int`, `__str__`/`__repr__` a `str`. `x += y` on a class value uses `__add__`; there
is no separate in-place protocol. Comparing against `None` is never overloaded. Operand evaluation order can differ from Python only for
reflected comparisons with side-effecting operands.

```nox
class Vec:
    x: int
    y: int
    def __init__(self, x: int, y: int) -> None:
        self.x = x
        self.y = y
    def __add__(self, o: Vec) -> Vec:
        return Vec(self.x + o.x, self.y + o.y)
    def __lt__(self, o: Vec) -> bool:
        return self.x < o.x
    def __neg__(self) -> Vec:
        return Vec(-self.x, -self.y)
    def __str__(self) -> str:
        return "Vec(" + str(self.x) + "," + str(self.y) + ")"
    def __len__(self) -> int:
        return 2
    def __getitem__(self, i: int) -> int:
        if i == 0:
            return self.x
        return self.y
    def __contains__(self, v: int) -> bool:
        return v == self.x or v == self.y

a: Vec = Vec(1, 2)
b: Vec = Vec(3, 4)
print(a + b, a < b, -a, len(a), a[1], 2 in a, [a, b])
```

```output
Vec(4,6) True Vec(-1,-2) 2 2 True [Vec(1,2), Vec(3,4)]
```

### Destructors: `__del__`

A class may define `def __del__(self) -> None:`. It runs **once**, when the last reference to an instance goes away (end of scope, reassignment, `del`,
the container being released, an exception unwinding the frame), before the fields are released. A subclass inherits it or overrides it; there is no automatic
chaining to a base-class `__del__`.

```nox
class Res:
    def __init__(self, name: str) -> None:
        self.name = name

    def __del__(self) -> None:
        print("closing", self.name)

def work() -> None:
    r: Res = Res("a")
    print("working")

work()
r2: Res = Res("b")
r2 = Res("c")
print("end")
```

```output
working
closing a
closing b
end
closing c
```

Rules: an exception raised inside `__del__` is swallowed (it never propagates, and a pending exception that was already unwinding is kept intact); an object that
`__del__` stores somewhere else survives (and `__del__` does not run a second time for it); instances of a class with `__del__` are always reference counted, never
promoted to the stack or an arena. `__del__` is **not** run for objects the cycle collector reclaims, for objects created inside a `lowlevel` block (arena memory is
dropped as a whole), or for `ptr`/foreign handles. The order in which several objects of one scope are destroyed is unspecified.

### Default printing

A class without `__str__`/`__repr__` prints structurally as `Name(field=value, ...)` — recursively and with Python-style quoting for strings
inside containers — so `print(obj)` is always useful for debugging:

```nox
class Item:
    name: str
    qty: int
    def __init__(self, name: str, qty: int) -> None:
        self.name = name
        self.qty = qty

print(Item("pen", 3), [Item("ink", 1)], repr(Item("x", 0)))
```

```output
Item(name='pen', qty=3) [Item(name='ink', qty=1)] Item(name='x', qty=0)
```

## Generated methods: `@dataclass` and `@derive`

Two class decorators make the compiler write boilerplate methods from the class's **fields** (the bare `name: type` lines of the class body). The methods are
generated as ordinary Nox source before type checking, so they are type-checked like code you wrote yourself, nothing is created at run time, and an
error in a generated method points at the class.

| Decorator | Generates |
|---|---|
| `@dataclass` | `__init__(self, <every field, in order>)`; a base class must be a `@dataclass` too and its fields come first (`super().__init__` is called) |
| `@derive("order")` | `__lt__`, `__le__`, `__gt__`, `__ge__`, comparing the fields in order (fields must be `int`, `float`, `bool`, `str` or an orderable class) |
| `@derive("copy")` | `copy(self)`, a shallow copy (needs `@dataclass`) |
| `@derive("json")` | `to_json()`, `write_json(w)`, and the static `from_json(text)` / `from_json_value(v)` (needs `@dataclass` and `import nox.json`) |

`==`, `str()`/`print()` and `repr()` are already structural for every class, so there is nothing to derive for them. A class that defines one of the generated methods
itself, or a `@dataclass` that defines `__init__`, is an error. JSON supports `int`, `float`, `bool`, `str`, `list[T]`, `dict[str, T]`, `T | None` (a missing
or `null` field reads as `None`) and other classes with `@derive("json")`; a missing field or a value of the wrong type raises `JsonError`.

```nox
import nox.json
from nox.json import JsonError

@dataclass
@derive("order", "copy", "json")
class Point:
    x: int
    y: float
    label: str

@dataclass
@derive("json")
class Path:
    name: str
    points: list[Point]
    note: str | None

p: Point = Point(1, 2.5, "a")
q: Point = p.copy()
q.x = 2
print(p, p < q, p == p.copy())
path: Path = Path("tri", [p, q], None)
text: str = path.to_json()
print(text)
print(Path.from_json(text).to_json() == text)
try:
    Point.from_json("{\"x\": 1}")
except JsonError as e:
    print(e)
```

```output
Point(x=1, y=2.5, label='a') True True
{"name":"tri","points":[{"x":1,"y":2.5,"label":"a"},{"x":2,"y":2.5,"label":"a"}],"note":null}
True
missing field 'y'
```

## Value classes: `@value`

`@value` declares an **immutable value type**. Its fields are assigned only inside `__init__` (as `self.f = ...`); assigning a field anywhere
else, including from another method, is a type error, so a value can never change after it is built. When the class writes no `__init__`, one
taking every field in order is generated (as for `@dataclass`). A value class has no base class, no mixins and no subclasses, and its fields
may only be `int`, `float`, `bool`, fixed-width integers, `str` or another `@value` class. `==`, `!=` and printing compare and show the fields,
as for every class.

Because nothing can observe whether two names share a value or hold copies, the compiler is free to copy. A value class whose fields are all
numbers or `bool` keeps its local variables in stack slots: reassigning such a local copies into its slot, and a function that returns the value
writes the result straight into the caller's slot, so arithmetic like `acc = acc + p` in a loop allocates nothing. A value that is stored
somewhere longer-lived (a field, a list, a closure) is kept on the heap as usual. Values work in every position a class does.

```nox
@value
class Vec2:
    x: float
    y: float

    def __add__(self, o: Vec2) -> Vec2:
        return Vec2(self.x + o.x, self.y + o.y)

    def scale(self, k: float) -> Vec2:
        return Vec2(self.x * k, self.y * k)

def centroid(ps: list[Vec2]) -> Vec2:
    acc := Vec2(0.0, 0.0)
    for p in ps:
        acc = acc + p
    return acc.scale(1.0 / len(ps))

def demo() -> None:
    a := Vec2(1.0, 2.0)
    b := a
    a = a + Vec2(1.0, 1.0)
    print(a, b, a == Vec2(2.0, 3.0))
    print(centroid([a, b, Vec2(3.0, 4.0)]))

demo()
```

```output
Vec2(x=2.0, y=3.0) Vec2(x=1.0, y=2.0) True
Vec2(x=2.0, y=3.0)
```

## Layout control for foreign code

`@repr("C")` lays fields out with natural C alignment and padding, `@packed` removes padding, and `sizeof(T)`, `alignof(T)` and
`offsetof(T, "field")` query layouts. They exist for [foreign-function interfaces](ffi.md); a class instance additionally carries a small
runtime header, which `offsetof` accounts for. Un-decorated classes have an unspecified internal layout.

## Static methods, class methods and properties

`@staticmethod` is a function that lives in the class namespace: it takes no `self`, and is called as `Account.cap(x)` (or through an instance,
`acc.cap(x)`, as long as the receiver expression has no side effects). `@classmethod` takes `cls` as its first (un-annotated) parameter; inside the
body `cls(...)` constructs an instance and `cls.NAME` reads a class constant. `cls` is bound at compile time to the class the method is
called through, so `Sub.empty()` builds a `Sub`. `@property` turns a method into an attribute read (`acc.pretty`), and an `@name.setter` method
makes `acc.name = value` call it; a property without a setter is read-only.

```nox
class Account:
    LIMIT: int = 1000

    def __init__(self, balance: int) -> None:
        self.balance = balance

    @staticmethod
    def cap(x: int) -> int:
        if x > Account.LIMIT:
            return Account.LIMIT
        return x

    @classmethod
    def empty(cls) -> Account:
        return cls(0)

    @property
    def pretty(self) -> str:
        return "$" + str(self.balance)

    @property
    def amount(self) -> int:
        return self.balance

    @amount.setter
    def amount(self, v: int) -> None:
        self.balance = Account.cap(v)

acc: Account = Account.empty()
acc.amount = 5000
print(acc.pretty, Account.cap(12))
```

```output
$1000 12
```

These decorators cannot be combined with other decorators, are not available in generic classes, and a static/class method cannot be used as a
first-class value (`f = Account.cap`).

## What classes do not have

Per-instance or per-subclass copies of class attributes, full multiple inheritance (only mixins), metaclasses, `__slots__`,
`__getattr__`/`__setattr__`, `isinstance`/`type`, and `__call__`. Attributes cannot be added to an instance at run time.
