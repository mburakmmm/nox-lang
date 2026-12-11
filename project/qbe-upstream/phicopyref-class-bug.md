# copy.c: `phicopyref` replaces an `l` phi with a `w` jnz argument (silent miscompile on amd64)

**Affected:** QBE 1.3 and current master (checked at `180d2eb4157b706dc480bce50ff6d03a65ec334b`, 2026-10-13).
**Component:** `copy.c`, `phicopyref()`, the "can be replaced by a dominating jnz arg" rule.
**Impact:** wrong code, no diagnostic. We hit it on amd64 in a real compiler (details below).
**Fix:** one line (attached patch `0001-copy-phicopyref-class.patch`). `make check` passes with it.

## Summary

`phicopyref()` recognises a two-argument phi whose arguments are the constants 1 and 0 and whose
incoming edges come from a `jnz` on a 0/1 value. It then replaces the phi by the `jnz` argument.

The rule does not compare classes. The `jnz` argument is always `w` (it must pass `isw1()`), but the
phi can be `l`. After the rewrite, `l` instructions read a `w` temporary. In QBE's IL the upper 32
bits of a `w` value are unspecified, so this is not a valid substitution. The backends then treat the
value as 64 bits: the spiller gives it a 4-byte slot (it is a `w` temporary), and an `l` comparison
reads 8 bytes from that slot.

## Minimal IL (`min.ssa`)

```
export function w $f(w %a) {
@start
	%c =w ceqw %a, 7
	jnz %c, @yes, @no
@yes
	jmp @join
@no
	jmp @join
@join
	%p =l phi @yes 1, @no 0
	%r =w ceql %p, 0
	ret %r
}
```

`qbe -d C min.ssa`, master:

```
@join
	%r =w ceql %c, 0
	retw %r
```

`ceql` (a 64-bit comparison) now takes `%c`, a `w` temporary. With the patch the phi is kept:

```
@join
	%p =l phi @yes 1, @no 0
	%r =w ceql %p, 0
```

In this small function the value stays in a register, and `setz`/`movzbl` happen to clear the upper
half. So the output is correct by luck. The bug becomes visible only when the `w` temporary is spilled.
We could not force a spill in a small program: in every small variant we tried, the spiller reloads the
value with `movl` (zero-extending) or keeps it in a callee-saved register. So we give the real-world
case below.

## Real-world miscompile

The Nox compiler (a self-hosted compiler that emits QBE IL) began to miscompile one function on
Linux x86-64. The function is about 105k lines of IL. The same IL ran correctly on arm64, and LLVM
compiled the equivalent code correctly.

The source construct was a string comparison inside a condition:

```
not (root != "" and own_root == root)
```

Our code generator lowers `str ==` to `storel 1` / `storel 0` into a stack slot, followed by a
`loadl`. After `promote`/`loadopt` this becomes `%p =l phi @a 1, @b 0`, and `phicopyref` replaces
it with the `w` result of the comparison that fed the `jnz`.

In the generated amd64 assembly, the `w` value was spilled with a 4-byte store and tested with an
8-byte compare on the same slot:

```
	movl %eax, -968(%rbp)        # w spill: 4 bytes
	...
	cmpq $0, -968(%rbp)          # l use: 8 bytes; bytes -964..-961 belong to a neighbouring slot
```

The upper 4 bytes came from the neighbouring slot, which held an earlier condition value (1). So
the condition was true even when the comparison was false. The visible symptom in our compiler was
that some `import` statements were silently dropped.

How we narrowed it down:

1. We turned QBE passes off one at a time. Only disabling `loadopt` hid the bug, but the IL after
   `loadopt` was identical on amd64 and arm64. So `loadopt` only created the phi pattern.
2. A binary search over functions (4429 functions) isolated the one function.
3. We compared good and bad amd64 binaries under gdb. The first divergence was the condition above.
   The asm showed the `movl` / `cmpq` pair on slot `-968(%rbp)`.
4. With the patch below, the original IL compiles correctly on amd64 with all passes enabled.

arm64 was not affected only because this function did not spill the value there. The rewrite itself
is target-independent.

## Patch

```diff
--- a/copy.c
+++ b/copy.c
@@ -414,6 +414,7 @@ phicopyref(Fn *fn, Blk *b, Phi *p)
 	 * dominating jnz arg */
 	d = b->idom;
 	if (p->narg != 2
+	|| p->cls != Kw
 	|| d->jmp.type != Jjnz
 	|| !isw1(fn, d->jmp.arg))
 		return R;
```

This is the smallest safe fix: the rule only fires when the phi has the same class as the `jnz`
argument. An alternative that keeps the optimisation for `l` phis would insert `%x =l extuw %c` and
return `%x`. Since `isw1()` proves the value is 0 or 1, `extuw` is exact. We chose the one-line
version because the `l` case is rare in practice and the extension would need a new instruction in a
pass that currently only returns refs.

With the patch, `make check` reports "All is fine!" (host: arm64 macOS). We have shipped the same
change in our bundled QBE since our 2.9.1 release, across macOS, Linux and Windows builds, and have
had no regressions.

## Self-check used by our build

To detect an unpatched `qbe`, we run `qbe -d C` on `min.ssa` and check that the `ceql` still reads
`%p` and not `%c`.

## Files

- `min.ssa` — the minimal IL above.
- `0001-copy-phicopyref-class.patch` — `git diff` against master.

The full 105k-line function is available on request. It is large and depends on our runtime, so it
is not attached here.
