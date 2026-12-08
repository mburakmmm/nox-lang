# nox.build

The API of a project's optional **`build.nox`** script: a programmable build graph, like Zig's `build.zig`. `nox.json` stays the manifest (name,
dependencies, lock); `build.nox` only describes *how* to build. A project without `build.nox` keeps working exactly as before.

```text
from nox.build import Build, Artifact, CSource, Step, Generated, BuildError
```

**Availability:** the `build.nox` runner is part of `noxc-nox` (the Nox-written driver, selfhost stage 5.6). `noxc build <file.nox>` is unchanged.

## Running

In a directory that contains `build.nox`, `noxc build` without a `.nox` file argument runs the script:

| Command | Effect |
|---|---|
| `noxc build` | runs the `install` step (the default) |
| `noxc build <step>...` | runs the named steps (`install`, `test` and every `b.step(...)`) |
| `noxc build --plan` | prints the graph (options, steps, flags, dependencies) **without** building anything |
| `-D<name>=<value>` | sets an option declared with `option_bool`/`option_str` (`-D<name>` alone means `true`); an undeclared option is an error |
| `--prefix <dir>` | install directory (default `nox-out`: executables in `bin/`, libraries and objects in `lib/`) |
| `-j <n>` | how many C compilations run at the same time (default 8) |
| `--approve-build-scripts` | approves the `build.nox` of dependencies (see below) |

Build outputs are cached by content in `.nox-build/` (inputs, flags, compiler and toolchain); a second build with nothing changed does no work.
`NOX_BUILD_SCRIPT_TIMEOUT_MS` (default 120000) limits how long the script itself may run.

## Restricted profile

The script is compiled and run as a separate program, but it cannot do anything by itself: it only **declares** steps, and the runner checks and
executes them. A build script

- may import only `nox.build`, `nox.json` and `nox.strings`;
- may not use `extern def`, `lowlevel`, `wasm_call`, `ptr_from_int`, `ptr_to_int`, `ffi_box` or `__nox_*` names;
- is compiled with the capabilities `filesystem`, `network`, `process`, `shared_memory`, `dynamic_code`, `entropy` and `threads` denied.

Every path in the graph must be relative to the package and must not contain `..`. C flags are limited to `-O*`, `-g`, warning names `-W<name>`
(no `-Wl,`/`-Wa,`/`-Wp,`), `-std=*`, `-D*`, `-U*`, `-fPIC`, `-pedantic` and a few code-generation flags.

## `Build`

| Method | Description |
|---|---|
| `standard_target()` | `-Dtarget=` (the `noxc build --target` values; empty = host) |
| `standard_optimize()` | `-Doptimize=release` (default; a normal `noxc build`) or `debug` (`-g`) |
| `option_bool(name, desc, default)`, `option_str(name, desc, default)` | declare an option and return its value |
| `exe(name, root)`, `lib(name, root)`, `obj(name, root)` | an executable, a static library (`lib<name>.a`) or an object file built from the Nox file `root` |
| `c_source(path, flags)` | a C file compiled with the system C compiler (`clang -target` for another target) |
| `install(artifact)` | copies the artifact into the prefix; part of the `install` step |
| `test(path)` | runs `noxc test <path>`; part of the `test` step |
| `run(exe, args)` | runs an executable of the graph |
| `tool(name, args)` | runs an external tool declared in `nox.json` (`"build": {"tools": {"<name>": {"path": ..., "sha256": ...}}}`); the file's SHA-256 is checked first |
| `codegen(root, output)` | runs the Nox program `root` (restricted like the script) and writes its stdout to `.nox-build/gen/<output>`; returns a `Generated` (`path`, `step()`) |
| `module(name)` | a generated constant module `.nox-build/gen/<name>.nox`; returns a `Module` |
| `host_target()` | the machine running the build, `<arch>-<os>` (e.g. `aarch64-macos`, `x86_64-windows`) |
| `abi_hash()` | the ABI digest of the runtime the build links against |
| `package_version()` | the `version` field of the project's `nox.json` (empty if missing) |
| `step(name, desc)` | a named step (`noxc build <name>`) |
| `install_step()`, `test_step()` | the two built-in steps |
| `provide(c_source)`, `provide_system(lib)` | for a **dependency's** `build.nox`: link this C source / system library into every executable of the project that uses the package |

`Artifact`: `set_target(t)`, `set_optimize(mode)`, `set_backend(b)` (`llvm` or `qbe`; default: the `noxc build` choice), `link(c_source)` and
`link_system(lib)` (executables only), `uses(generated)`, `import_module(module)`, `step()`.
`Module`: `add_str(key, value)` adds `def <key>() -> str` returning `value`. Module and key names must be identifiers (not keywords); a key may be
added once. An artifact that calls `import_module(m)` can `import <name>`: the generated directory is searched before the project's own files,
and the module's text is part of the artifact's cache key (a changed value rebuilds it).
`Step`: `depends_on(step)` (returns the step). Wrong option values and duplicate declarations raise `BuildError`, which the runner reports.

```text
from nox.build import Build, Artifact, CSource, Step


def build(b: Build) -> None:
    target: str = b.standard_target()
    opt: str = b.standard_optimize()
    shim: CSource = b.c_source("native/add.c", ["-O2", "-Wall"])
    app: Artifact = b.exe("app", "src/main.nox")
    if target != "":
        app.set_target(target)
    app.set_optimize(opt)
    app.link(shim)
    b.install(app)
    b.step("run", "run the app").depends_on(b.run(app, []))
    b.test("src/main_test.nox")
```

`noxc init --build-nox [name]` creates a project with such a template.

Build information baked into a program (the way the compiler itself records `noxc version --build-info`, see `selfhost/build.nox`):

```text
from nox.build import Build, Artifact, Module


def build(b: Build) -> None:
    commit: str = b.option_str("commit", "source commit", "unknown")
    info: Module = b.module("build_info")
    info.add_str("version", b.package_version())
    info.add_str("commit", commit)
    info.add_str("target", b.host_target())
    app: Artifact = b.exe("app", "main.nox")
    app.import_module(info)
    b.install(app)
```

## Dependencies with a `build.nox`

A dependency (`nox.json` `requires`, already fetched and locked) may ship a `build.nox` that provides C sources or system libraries. Such a script
runs at build time, so it needs your approval: `noxc build` stops and lists the scripts with their SHA-256; `noxc build --plan` shows what each one
declares (it is run in the restricted profile, nothing is built or approved); `noxc build --approve-build-scripts` records the hashes in
`build.nox.lock`. When a dependency's `build.nox` changes, it must be approved again. A dependency script may declare only `c_source`, `provide`
and `provide_system`; its paths are relative to the package directory.
