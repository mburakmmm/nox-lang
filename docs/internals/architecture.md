# Architecture

This section explains how Nox is built, for contributors and the curious. It is a summary of the engineering rules that govern the project (`AGENTS.md`) and of the design history
(`nox-teknik-spesifikasyon.md`, one numbered section per change). If a summary here and those documents ever disagree, the engineering documents win.

## The pipeline

```text
.nox source
  → lexer → parser → AST                       selfhost/lexer.nox, selfhost/parser.nox, selfhost/loader.nox
  → type checker (mandatory static types,      selfhost/typecheck.nox, selfhost/types.nox
    generics by monomorphisation, protocols,
    checker-driven AST rewrites)
  → ownership (ASAP vs ARC decision)           selfhost/codegen.nox (escape analysis inside the code generator)
  → typed IR → QBE IL  or  LLVM IR             selfhost/codegen.nox  (one `qbe*` emission seam, two back ends)
  → native code, linked statically with the Zig runtime     runtime/
```

Both back ends consume the **same typed IR** through one emission seam (`qbe*` helpers that either write QBE text or LLVM text), so every code-generation change is exercised by both and the whole corpus
runs on both. The Zig runtime provides allocation, reference counting, the cycle collector, the fiber scheduler, error values, strings, lists and dictionaries, and the WASM bridge.

## Repository layout

```text
selfhost/    the compiler, written in Nox: driver, lexer, parser, loader, typecheck, codegen, formatter, packages, noxlsp, bindgen
             (`*.nox.in` templates + scripts/gen_selfhost_*.py generate the matching `*.nox`; selfhost/schema holds the token,
             Unicode, reserved-symbol and WASM ABI tables they read)
runtime/     alloc (ASAP/ARC/cycle/lowlevel), async_rt (fibers, scheduler, worker pool, reactor), errors, collections,
             stdlib_shims (Zig side of nox.*), wasm_bridge, freestanding
stdlib/nox/  the standard library, written in Nox
tests/       golden (source → output and IR snapshots), compat (real C/WASM/NNI extensions), cli, fuzz; suites run by scripts/nox_test.sh
docs/        this documentation
editors/     tree-sitter grammar, VS Code extension
services/    the noxpkg registry and the website (both written in Nox)
include/     nox_nni.h — the public native interface header
```

## The seven non-negotiable invariants

1. **Ownership never appears in user syntax.** No `mut`/`read`/`owned`/`Annotated`. When the compiler cannot prove ownership it falls back silently to reference counting — never an error, never a hint request.
2. **Static typing everywhere — including `lowlevel`.** `lowlevel` relaxes only the allocation strategy.
3. **No unwind tables or landing pads** in generated code. Error propagation is an implicit error-union return chain.
4. **No raw `PyObject*` and no Nox heap address ever reaches a C extension.** Everything crosses through opaque handles.
5. **WebAssembly is a compilation target through LLVM, never through QBE.** `--target wasm32-wasi` compiles Nox to a `.wasm` ([WebAssembly](../tools/wasm.md)); there is no QBE WASM back end. Importing a WASM module into a Nox program is a separate library-import mechanism.
6. **No global or hidden mutable state.** The runtime takes its allocator explicitly; the runtime state is threaded through generated code as a hidden first parameter. (One narrow, documented exception: the freestanding runtime's one-time bootstrap state.)
7. **Every language feature ships with at least one golden test.**

Changes that would violate one of these are not accepted; they are raised with the maintainers instead.

## The compiler is written in Nox

Since v2.4.0 the compiler, the language server (`noxlsp`) and `bindgen` exist only in Nox (`selfhost/`); the runtime stays in Zig. The compiler is
built from a **seed**: the previous release's `noxc` (pinned with SHA256 sums in `scripts/seed.lock`) compiles `selfhost/driver.nox` into stage1,
and stage1 — this tree's code generator — runs `selfhost/build.nox`, which builds `noxc` and `noxlsp` against this tree's runtime.
`sh scripts/build-noxc.sh` does all of it (`zig build` for the runtime, then `scripts/runtime_artifacts.py compiler`; `NOX_SEED_NOXC=<path>`
uses a local seed instead). Since v2.7.0 `selfhost/build.nox` is the compiler's only build definition; `build.zig` builds the runtime only. Releases additionally check the bootstrap fixed point
(stage2 ≡ stage3 byte for byte); see [Bootstrapping the compiler](bootstrap.md).

A language change goes into `selfhost/` directly. If the previous release cannot compile the new compiler (it uses the new feature itself), the
change is made in two releases, or built through an intermediate compiler passed with `--seed <path>`.

## Where to read next

| Topic | Page |
|---|---|
| lexer, parser, module loading | [Compiler front end](compiler.md) |
| type rules, generics, rewrites | [The type checker](type-checker.md) |
| memory strategy decisions | [Ownership analysis](ownership.md) |
| IR, back ends, optimisations | [Code generation](codegen.md) |
| ARC, cycles, errors, strings | [The runtime](runtime.md) |
| fibers, work stealing | [The scheduler](scheduler.md) |
| the WASM bridge | [WebAssembly bridge](wasm-bridge.md) |
| test suites | [Testing internals](testing.md) |
| how to send a change | [Contributing](contributing.md) |
| how a release happens | [Releasing](releasing.md) |
