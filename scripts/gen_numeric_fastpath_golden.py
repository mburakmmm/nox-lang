#!/usr/bin/env python3
"""tests/golden/codegen_cases/numeric_fastpath_python_equivalence.{nox,expected} dosyalarını üretir.

`nox.bigint`in küçük-değer (≤ 64 bit büyüklük, 128-bit ara) hızlı yolları, büyük×tek-sözcük gcd/mod yolları, doğrudan bayt
karşılaştırması ve `nox.fraction`ın Python `fractions` algoritmalarıyla (gcd paydalar arasında) toplama/çarpma/bölmesi
rastgele (tohumlu) ve sınır değerlerinde Python `int`/`fractions.Fraction`/`decimal.Decimal` ile karşılaştırılır.
Kullanım: scripts/gen_numeric_fastpath_golden.py"""
import os, random, math, decimal, fractions

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "tests/golden/codegen_cases")
NAME = "numeric_fastpath_python_equivalence"
rnd = random.Random(20261201)
F = fractions.Fraction
D = decimal.Decimal

# Hızlı yol sınırları: 2^63 (i64), 2^64 (tek sözcük), 2^64'ü aşan ilk değerler (genel yol).
EDGES = [0, 1, -1, 2, -2, 7, -7, 255, 256, -256, 2**31, 2**32 - 1, 2**62, 2**63 - 1, -(2**63), 2**63, -(2**63) - 1,
         2**64 - 1, -(2**64 - 1), 2**64, -(2**64), 2**64 + 1, 2**65 - 3, 10**18, 10**19, -(10**19), 2**127 - 1]


def rand_int():
    k = rnd.random()
    if k < 0.35:
        v = rnd.choice(EDGES)
    elif k < 0.7:
        v = rnd.randrange(0, 2**rnd.choice([3, 16, 40, 63, 64]))
    else:
        v = rnd.randrange(0, 2**rnd.choice([65, 100, 200, 500]))
    return -v if rnd.random() < 0.4 else v


lines = ["# Üretildi: scripts/gen_numeric_fastpath_golden.py. nox.bigint/nox.fraction/nox.decimal hızlı yolları Python int/fractions/decimal ile aynı sonucu vermeli.",
         "import nox.bigint",
         "import nox.fraction",
         "import nox.decimal",
         "from nox.bigint import BigInt, parse as bp",
         "from nox.fraction import Fraction, make, from_ints",
         "from nox.decimal import Decimal",
         ""]
out = []


def py_floor(a, b):
    return a // b, a % b


# 1) BigInt: + - * // % gcd cmp abs neg bit_length fits_int/to_int ve cmp_int
for i in range(70):
    a = rand_int()
    b = rand_int()
    if rnd.random() < 0.25:
        b = rnd.choice([1, -1, 3, -3, 10, 2**64 - 1, -(2**63)])
    lines.append(f'x{i}: BigInt = bp("{a}")')
    lines.append(f'y{i}: BigInt = bp("{b}")')
    lines.append(f"print(x{i} + y{i}, x{i} - y{i}, x{i} * y{i})")
    out.append(f"{a + b} {a - b} {a * b}")
    if b != 0:
        q, r = py_floor(a, b)
        lines.append(f"print(x{i} // y{i}, x{i} % y{i})")
        out.append(f"{q} {r}")
    lines.append(f"print(x{i}.gcd(y{i}), y{i}.gcd(x{i}), x{i}.cmp(y{i}), x{i} < y{i}, x{i} == y{i}, x{i} >= y{i})")
    c = (a > b) - (a < b)
    out.append(f"{math.gcd(a, b)} {math.gcd(b, a)} {c} {a < b} {a == b} {a >= b}")
    lines.append(f"print(-x{i}, x{i}.abs(), x{i}.bit_length(), x{i}.fits_int(), x{i}.sign())")
    fits = -(2**63) <= a < 2**63
    out.append(f"{-a} {abs(a)} {a.bit_length()} {fits} {(a > 0) - (a < 0)}")
    if fits:
        lines.append(f"print(x{i}.to_int())")
        out.append(f"{a}")
    v = rnd.choice([0, 1, -1, 2**63 - 1, -(2**63), rnd.randrange(-1000, 1000)])
    lines.append(f"print(x{i}.cmp_int({v}))")
    out.append(f"{(a > v) - (a < v)}")
    lines.append(f"print(nox.bigint.from_int({v}))")
    out.append(f"{v}")

# 2) Fraction: Python algoritmalarıyla + - * / (sıfır, tamsayı, eş paydalı, büyük paydalı durumlar)
def rand_frac():
    k = rnd.random()
    if k < 0.15:
        return F(0)
    if k < 0.3:
        return F(rand_int())
    if k < 0.45:
        d = rnd.choice([2, 3, 4, 6, 12, 2**64, 10**20])
        return F(rnd.randrange(-50, 50), d)
    n = rand_int()
    d = 0
    while d == 0:
        d = abs(rand_int())
    return F(n, d)


for i in range(60):
    a = rand_frac()
    b = rand_frac()
    lines.append(f'p{i}: Fraction = make(bp("{a.numerator}"), bp("{a.denominator}"))')
    lines.append(f'q{i}: Fraction = make(bp("{b.numerator}"), bp("{b.denominator}"))')
    lines.append(f"print(p{i} + q{i}, p{i} - q{i}, p{i} * q{i}, q{i} - q{i}, p{i} * p{i})")
    out.append(f"{a + b} {a - b} {a * b} {b - b} {a * a}")
    if b != 0:
        lines.append(f"print(p{i} / q{i})")
        out.append(f"{a / b}")
    lines.append(f"print(p{i} == q{i}, p{i} < q{i}, p{i}.is_integer())")
    out.append(f"{a == b} {a < b} {a.denominator == 1}")

# 3) Harmonik toplam (paydalar arası gcd yolu) ve dönüşümlü işaretli seri
lines.append("h: Fraction = from_ints(0, 1)")
lines.append("alt: Fraction = from_ints(0, 1)")
lines.append("k: int = 1")
lines.append("while k <= 300:")
lines.append("    h = h + from_ints(1, k)")
lines.append("    if k % 2 == 0:")
lines.append("        alt = alt - from_ints(k, k + 1)")
lines.append("    else:")
lines.append("        alt = alt + from_ints(k, k + 1)")
lines.append("    k = k + 1")
lines.append("print(h)")
lines.append("print(alt)")
lines.append("print(h * alt, h / alt)")
h = F(0)
alt = F(0)
for k in range(1, 301):
    h += F(1, k)
    alt = alt - F(k, k + 1) if k % 2 == 0 else alt + F(k, k + 1)
out += [str(h), str(alt), f"{h * alt} {h / alt}"]

# 4) Decimal: eş üslü toplama hızlı yolu, quantize (half_even) ve fatura döngüsü
lines.append('dp: Decimal = nox.decimal.parse("19.99")')
lines.append('dq: Decimal = nox.decimal.parse("3")')
lines.append('dt: Decimal = nox.decimal.parse("1.18")')
lines.append("tot: Decimal = nox.decimal.from_int(0)")
lines.append('neg: Decimal = nox.decimal.parse("-0.005")')
lines.append("j: int = 0")
lines.append("while j < 500:")
lines.append("    tot = tot + (dp * dq * dt).quantize(2)")
lines.append("    tot = tot - neg.quantize(2)")
lines.append("    j = j + 1")
lines.append("print(tot, (dp * dt).quantize(1), neg.quantize(2), (neg - dp).quantize(3), tot.compare(dp), dp.compare(dp))")
ctx = decimal.Context(prec=200)
dp, dq, dt, neg = D("19.99"), D("3"), D("1.18"), D("-0.005")
tot = D(0)
for _ in range(500):
    tot = ctx.add(tot, ctx.multiply(ctx.multiply(dp, dq), dt).quantize(D("0.01"), decimal.ROUND_HALF_EVEN, ctx))
    tot = ctx.subtract(tot, neg.quantize(D("0.01"), decimal.ROUND_HALF_EVEN, ctx))


def plain(d):
    s = format(d, "f")
    if s.startswith("-") and d == 0:
        s = s[1:]
    return s


q = lambda d, n: d.quantize(D(1).scaleb(-n), decimal.ROUND_HALF_EVEN, ctx)
out.append(f"{plain(tot)} {plain(q(dp * dt, 1))} {plain(q(neg, 2))} {plain(q(neg - dp, 3))} {(tot > dp) - (tot < dp)} 0")

with open(os.path.join(OUT, NAME + ".nox"), "w") as f:
    f.write("\n".join(lines) + "\n")
with open(os.path.join(OUT, NAME + ".expected"), "w") as f:
    f.write("\n".join(out) + "\n")
print(f"{NAME}: {len(out)} satır")
