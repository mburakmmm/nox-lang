# Architecture

This section explains how Nox is built, for contributors and the curious. It is a summary of the engineering rules that govern the project (`AGENTS.md`) and of the design history
(`nox-teknik-spesifikasyon.md`, one numbered section per change). If a summary here and those documents ever disagree, the engineering documents win.

## The pipeline

```text
.nox source
  → lexer → parser → AST                       compiler/lexer, compiler/parser
  → type checker (mandatory static types,      compiler/typecheck
    generics by monomorphisation, protocols,
    checker-driven AST rewrites)
  → ownership analysis (ASAP vs ARC decision)  compiler/ownership
  → typed IR → QBE IL  or  LLVM IR             compiler/codegen_qbe  (qbe_emit / llvm_emit seam)
  → native code, linked statically with the Zig runtime     runtime/
```

Both back ends consume the **same typed IR** through one emission seam (`qbe*` helpers that either write QBE text or LLVM text), so every code-generation change is exercised by both and the whole corpus
runs on both. The Zig runtime provides allocation, reference counting, the cycle collector, the fiber scheduler, error values, strings, lists and dictionaries, and the WASM bridge.

## Repository layout

```text
compiler/    lexer, parser, typecheck, ownership, codegen_qbe, fmt, pkg (fetch/index/install/upgrade), lsp, main
runtime/     alloc (ASAP/ARC/cycle/lowlevel), async_rt (fibers, scheduler, worker pool, reactor), errors, collections,
             stdlib_shims (Zig side of nox.*), wasm_bridge, freestanding
stdlib/nox/  the standard library, written in Nox
tests/       unit, golden (source → output and IR snapshots), compat (real C/WASM/NNI extensions), cli, fuzz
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

## noxc-nightly (experimental)

`zig build nightly` builds `zig-out/bin/noxc-nightly`: the normal compiler plus components written in Nox itself (`selfhost/`), linked into one binary. The installed `noxc` compiles the Nox sources with a hidden, unsupported flag (`noxc build --selfhost-obj`) into an object without `main` that exports `nox_lib_init(rt)`, `nox_lib_fini(rt)` and every top-level `def` as a C symbol; the Zig side (`compiler/selfhost_glue.zig`) calls them over the C ABI. The ordinary `noxc` never contains these components and `zig build test` does not need them. The plan and progress list are in `project/noxc-nightly-selfhost-plani-2026-11.md`.

## noxc-nox (experimental, standalone)

`zig build nightly` also builds `zig-out/bin/noxc-nox`, a complete compiler driver whose `main` is written in Nox (`selfhost/driver.nox`). It uses no Zig bridge: the stable `noxc` compiles it like any other program, and it runs the Nox lexer, parser, module loader, type checker, ownership analysis and code generator in one process. It covers the same commands as `noxc` (`check`, `build`, `run`, `test`, `fmt`, `explain`, `expand`, `init`, the package and signing commands, `upgrade`) except the developer-only dump commands, and includes `bindgen`. The language server is a separate Nox program, `selfhost/noxlsp.nox` (`zig build noxc-nox` also builds it as `zig-out/bin/noxlsp-nox`; the released `noxlsp` is this program). It also runs a project's optional `build.nox` script (see [nox.build](../stdlib/build.md)).

Its output must match `noxc`: help text, diagnostics, exit codes, written files and the generated `.ll`/`.ssa` are compared byte for byte (`scripts/cli_diff.py`). Its speed and memory are kept within 2× of `noxc` (`scripts/cli_perf.py`). Since v2.2.216 the released `noxc` is this Nox driver, built from a bootstrap fixed point whose seed is the previous release (see [Bootstrapping the compiler](bootstrap.md)); the Zig `noxc` remains as the backup seed and as the runtime build tool.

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
