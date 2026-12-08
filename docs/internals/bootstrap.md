# Bootstrapping the compiler

The released `noxc` is written in Nox (`selfhost/driver.nox` and the modules it imports). It is compiled by an earlier `noxc`, the *seed*, through a fixed point:

```text
seed  --builds-->  stage1  --builds-->  stage2  --builds-->  stage3
                                         stage2 == stage3 (byte for byte: binary and .ll/.ssa)
```

The released binary is `stage3` of the LLVM build. Stage2 and stage3 are produced by a Nox compiler built from the same source, so they must be identical; any difference fails the build. The QBE build reaches its own fixed point as a correctness check.

## Seeds

| Seed | Use | Selected with |
| --- | --- | --- |
| Previous release | Default for CI and releases | `--seed release` |
| Zig `noxc` from this tree | Backup seed; also checks the compile-time budget (Nox `noxc` ≤ 2× Zig `noxc`) | `--seed zig` |
| Any `noxc` binary | Local experiments | `--seed <path>` |

The release seed is pinned in `scripts/seed.lock`: one release tag and the SHA256 of its archive for each platform (macOS arm64, Linux x64, Linux arm64, Windows x64). `scripts/bootstrap.py` downloads the archive for the host, checks the hash, unpacks it under `zig-out/seed/<tag>/` and reuses it on later runs. Set `NOX_SEED_URL_BASE` to use a mirror; the hash check still applies.

Every stage, including the seed, compiles against the runtime and standard library of the current tree (`NOX_RESOURCE_DIR=zig-out`). The seed's own library is never used, so the seed only has to understand the current sources, not supply them.

## Building

```sh
zig build -Doptimize=ReleaseFast          # runtime, stdlib, selfhost/build_info.nox
python3 scripts/bootstrap.py --backend llvm --seed release
zig-out/bootstrap/llvm/stage3/bin/noxc version
```

The script works on macOS, Linux and Windows (`python` and `noxc.exe` on Windows). It prints `VERDICT: PASS` or `VERDICT: FAIL`. `sh scripts/bootstrap.sh` is kept as a wrapper for older instructions.

Stage1 is a plain `noxc build selfhost/driver.nox`, because the seed may predate the `build.nox` runner; its `build_info` module is the `selfhost/build_info.nox` written by `zig build`. Stage2 and stage3 use the compiler's own build script, each with an empty `selfhost/.nox-build` cache:

```sh
cd selfhost
noxc build -Dbackend=llvm -Dcommit=<git commit> -Dzig=<zig version or none>   # -> selfhost/nox-out/bin/noxc
```

`selfhost/build.nox` generates `build_info` with `b.module` (version from `selfhost/nox.json`, host and runtime ABI digest from the runner), so a compiler built this way needs neither Zig nor the generated `selfhost/build_info.nox`. The options are `-Dtarget`, `-Doptimize=release|debug`, `-Dbackend=llvm|qbe`, `-Dcommit` and `-Dzig`. `zig build nightly` (`zig-out/bin/noxc-nox`) remains as the Zig-driven path.

## Moving the seed forward

After a release is published (not a draft or prerelease):

```sh
python3 scripts/update_seed.py v2.2.216
python3 scripts/bootstrap.py --backend llvm --seed release
python3 scripts/bootstrap.py --backend qbe --seed release
```

`update_seed.py` reads the archive hashes from the GitHub release (no download) and rewrites `scripts/seed.lock`. Commit the lock file together with the next change. Moving the seed is optional; any published release that can still compile the current sources is a valid seed.

## When the seed cannot compile the sources

The rule is that `selfhost/` and the standard library must compile with the seed. A change that uses a new language feature or a new compiler built-in in those sources breaks this rule. Land it in two releases:

1. Add the feature to the compiler (both drivers), release it.
2. Move the seed to that release (`update_seed.py`), then use the feature in `selfhost/` or the standard library.

If a release must go out before that, build with the backup seed (`--seed zig`). The Zig compiler stays in the tree for this and for building the runtime.

## Seed archive

Release archives on GitHub are the seed archive: they are not modified after publication, and `scripts/seed.lock` pins their hashes. Every release also has a build provenance attestation (`gh attestation verify <archive> --repo mburakmmm/nox-lang`). The Zig seed is the source tree itself.
