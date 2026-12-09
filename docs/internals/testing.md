# Testing internals

Nox is tested far more heavily than a typical language implementation of its size: roughly 1,200 tests in 180 build steps, plus opt-in stress suites. This page maps them.

## Running them

```sh
sh scripts/nox_test.sh                       # golden suites with the Nox compiler (tests/suites/*.suite)
sh scripts/nox_test.sh --suite typecheck -j 8 --filter err_
zig build test --summary all                 # the remaining Zig test steps (runtime, CLI, compat)
```

The compiler is written in Nox and the Zig compiler is frozen as a backup seed, so the golden suites run against a `noxc` binary through the Nox test runner (`tests/runner/runner.nox`). `scripts/nox_test.sh` builds the runner with `$NOXC` (default `zig-out/bin/noxc-nox`; CI uses the bootstrap stage3 compiler, the one that is released) and runs every suite. Each `.suite` file lists cases and a mode:

| Mode | Command | Compared with |
|---|---|---|
| `check` | `noxc check <flags> <file>` | `<base>.expected`: `OK` or `ERROR <Code>: <message>` |
| `run` | `noxc run [--backend qbe/llvm] <file>` from the repository root | `<base>.expected` (stdout); exit 0 and empty stderr (leak check), or `!exception` / `!exception-stderr` (`<base>.stderr.expected`) |
| `fmt` | `noxc fmt --stdout <file>` | `<base>.fmt.expected`; formatting the expected file again must not change it |
| `out` | `noxc <@cmd> <file>` (e.g. `ast`, `ast --ownership`) | `<base><@suffix>` |
| `ir` | `noxc build --backend <b> [--emit-asm] -o <tmp> <file>` | the generated `.ssa`/`.ll`: `@contains` / `@forbid` texts, a `!check=<file>` (`.ircheck`) and, with `@snapshots <dir>`, `<dir>/<name>.ssa` byte for byte; `!reject=<text>`: the build must fail with that text |
| `cli` | every `=== name` scenario of a `.clitest` file, each in its own process and empty temp directory | the scenario's own steps: write files, set `env`/`cd`, `run noxc …` (or any program), then `exit`, `stdout-has`/`-not`, `stdout-eq` blocks, `exists`/`missing`, `file-has`, … (format at the top of `tests/runner/clitest.nox`); `require <cond>` or `skip-exit <n>` skips a scenario whose tools are missing |

`--update` rewrites the expected files from the actual output: use it only for an intended behaviour change and review the diff. `--fast` (or `NOX_TEST_FAST=1`) skips cases marked `!slow`. `scripts/check_fixture_registration.py` (part of the pre-commit check) fails if a `codegen_cases` or `typecheck_cases` fixture is not listed in a suite.

`zig build test` now covers only what is still written in Zig: runtime unit tests, the WASM interpreter bridge, the remaining fuzz targets and the `noxc bindgen` test (it moves with bindgen itself). Every test that drives the `noxc` binary runs in the Nox runner. After intentionally changing code generation, rewrite the IR snapshots with `sh scripts/nox_test.sh --suite ir --update` and review the diff.

## Suites

| Suite | Location | What it proves |
|---|---|---|
| Unit tests | `test` blocks next to the Zig code | each runtime/compiler function (with leak/double-free detection) |
| Typecheck goldens | `tests/golden/typecheck_cases/`, suite `typecheck` | the checker accepts valid programs and rejects invalid ones with the expected error kind |
| Codegen goldens | `tests/golden/codegen_cases/*.nox` + `.expected`, suite `fixtures` | source → program output, **on both back ends** |
| AST goldens | `tests/golden/cases/*.ast.expected`, suite `ast` | the parser's AST (`noxc ast`) |
| IR snapshots | `tests/golden/ir_snapshots/`, suite `ir` | byte-exact QBE IR per fixture from the released (Nox) code generator |
| IR properties | `tests/golden/ir_checks/*.ircheck`, suite `ir_props` | optimisation and safety decisions inside one function (`in compute` / `has` / `not` / `count`), and code-generator rejections (`!reject=`) |
| LLVM goldens | `tests/golden/llvm_cases/`, suite `llvm` | LLVM-only behaviour: output, `--strict-spawn-shared` checks, IR content (`@contains`) |
| Ownership goldens | `tests/golden/ownership_cases/`, suite `ownership` (`noxc ast --ownership`) | the escape/allocation decisions |
| Formatter goldens | `tests/golden/fmt_cases/` (`inline/` holds the former in-Zig inputs), suite `fmt` | the formatter's output and idempotence |
| Conformance | `tests/golden/conformance_cases/`, suite `conformance` | both back ends agree on tricky semantics (overflow, evaluation order, …) |
| Compat | `tests/compat/cases/*.clitest`, suite `compat` (clients in `tests/compat/clients/`, Python standard library only) | real HTTP/TLS/WebSocket/multi-core servers over sockets, the HTTP client against fake servers, `extern def` and `@ffi.callback` against real C objects (`tests/compat/c_ext/`) on both back ends |
| CLI | `tests/cli/cases/*.clitest`, suite `cli` | the `noxc` binary as a subprocess: subcommands, packages, install, upgrade, backends, plugins, real-server probes |
| Fuzz | `tests/fuzz/` | the lexer, parser and checker never crash on random input; the WASM parser likewise |
| Targets | suite `targets` (`tests/compat/clients/{targets,freestanding,wasm}.py`) | `--target` cross builds checked from the ELF/PE header; freestanding linking and booting real x86_64/aarch64/riscv64 kernels in QEMU; every WASM mode under the Node host and its drivers (fetch, TCP/TLS, PostgreSQL, redis, serve, threads); the in-browser front end produces byte-identical IR |
| Docs | `scripts/check_docs.py` | every code block in these docs compiles and its output matches |

## Opt-in, slow suites

| Step | What it does |
|---|---|
| `zig build stress-test` | many rounds of cross-worker channel/task stress |
| `sh scripts/nox_test.sh --suite stress` | seed-driven concurrency torture (`NOX_TORTURE[2]_SEED_COUNT`, `NOX_TORTURE[2]_TASKS`) and a multi-core + TLS server under sustained load (`NOX_SOAK_SECONDS`) |
| `python3 scripts/wasm_corpus.py --target <mode>` | the whole fixture corpus in a WASM mode, compared with the native output |
| `zig build worker-pool-test`, `async-rt-test` | the scheduler in isolation (the latter also runs on Windows CI) |

These run in a separate workflow and in the release gate.

## Writing a test for a change

1. A language feature: add a `.nox` fixture plus `.expected` under `codegen_cases/` and list it in `tests/suites/fixtures.suite` (it runs on both back ends); add typecheck goldens for each new error to `tests/suites/typecheck.suite`.
2. A memory change: a leak test and a double-free test, with the debug allocator on.
3. An error-handling change: success path, failure path and a `finally`/`with` interaction.
4. A foreign-code change: a scenario against a real C object in `tests/compat` (a key in a client under `tests/compat/clients/`, listed in its `.clitest`).
5. A standard-library change: a fixture, and the page in these docs with a checked example.

A feature without a golden test is not accepted.

## What the tests have found

The most valuable bugs were found by writing real programs, not by unit tests: `for` over module-level lists, a router that ignored query strings, integer power computed through floating point, spawn statements that leaked their handle,
`int()` of fixed-width values, `print(None)`, `return` inside `with`. This documentation is itself a test: writing and running every example found several of them, which is why `check_docs.py` is part of the process.

## Performance regression gate

`benchmarks/gate.py` runs the core-language kernels (`benchmarks/lang_perf`) and the two standard-library suites (`benchmarks/stdlib_perf`, 39 jobs) and compares them with a checked-in baseline. Install a release build first (`zig build -Doptimize=ReleaseFast`; a Debug runtime is about 100 times slower, and a full `zig build test` leaves `zig-out` in Debug).

```sh
benchmarks/gate.py --check            # exit status 1 if a job is more than 35% slower than the baseline
benchmarks/gate.py --update           # rewrite benchmarks/baseline.json (review the diff before committing)
```

The baseline is machine independent where it can be: a job that has a C reference (`stdlib_perf*.c`, compiled with `clang -O2`) is stored as the Nox/C ratio, the others as milliseconds, which only mean something on the same machine. The gate also fails any job that is more than 40 times slower than its C reference. Jobs under 1 ms are treated as noise.

## Front-end diagnostics and the differential runner (noxc-nightly)

Two hidden developer commands print the front end's output in a stable form: `noxc tokens [--json] <file>` (one line per token: `line:col kind start-end "lexeme"`, or `ERROR <name> line:col` with exit code 1 on a lexical error) and `noxc ast <file>` (parse only, then the AST dump that `build --dump` prints). They are not in the help screen.

`scripts/frontend_diff.py` runs a Zig and a Nox front-end component over every `.nox` file in the repository and compares exit code and output (`--component lexer|ast`; `--zig-only` checks the runner itself; `--selftest` proves it catches a difference and shrinks it to a minimal example). `zig build frontend-diff-test` runs the self-check plus a Zig-against-Zig pass. The global `--frontend zig|nox` flag selects the component; the ordinary `noxc` accepts only `zig`.

`noxc tokens` also takes `--trivia` (print the comment and blank-line channel the formatter uses). In the nightly binary `--frontend nox tokens` runs the lexer written in Nox (`selfhost/lexer.nox`, generated from `selfhost/lexer.nox.in` by `scripts/gen_selfhost_lexer.py`), and `noxc-nightly lex-bench <file>` compares its speed with the Zig lexer. `frontend_diff.py --fuzz N --seed S` adds N randomly damaged inputs (broken quotes, tabs, truncated UTF-8) so error paths are compared too; `--sub-args=--trivia` passes extra flags to the sub-command.

`frontend_diff.py --component check` compares the whole front half of the pipeline (module loading, parsing, type checking) between the stable `noxc` and `noxc-nightly`, whose default front end is the Nox lexer. `noxc-nightly lex-bench <file> [N] --max-ratio=3.0` fails when the Nox lexer is more than three times slower than the Zig one.

## The standalone Nox driver (noxc-nox)

`noxc-nox` (see [Architecture](architecture.md)) is checked against the stable `noxc` with ReleaseFast builds of both:

```sh
zig build -Doptimize=ReleaseFast -Dtrace-frames=0 && zig build nightly -Doptimize=ReleaseFast -Dtrace-frames=0
python3 scripts/cli_diff.py            # every line of tests/cli/cli_corpus.txt: stdout, stderr, exit code and written files must match
python3 scripts/cli_mutants.py -j 2    # each mutant of the driver sources must make cli_diff fail
python3 scripts/cli_perf.py            # build time and peak memory within 2x of noxc; NOX_RC_STATS alloc == free
NOXC_BIN=zig-out/bin/noxc-nox zig build cli-test
```

Corpus lines marked `@nox-only` describe intended differences and check only the `noxc-nox` result. `cli_perf.py` measures twice: once with the real toolchain (clang/qbe included) and once with stub tools on `PATH`, so the driver's own work is visible on its own.
