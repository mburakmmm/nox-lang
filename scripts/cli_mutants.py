#!/usr/bin/env python3
"""Selfhost Aşama 5: `noxc-nox` sürücüsü (`selfhost/driver.nox`) için mutant turu (`cg_mutants.py` modeli).

Her mutant `driver.nox`un geçici bir kopyasında TAM BİR KEZ geçen `eski` metni `yeni` ile değiştirir, stage0 `noxc build` ile derler ve
`scripts/cli_diff.py`yi o ikiliyle (`--new`) çalıştırır. Kapı mutantı öldürmeli (VERDICT FAIL). Hayatta kalan mutant korpusta bir boşluktur.
Her dilim kendi mutantlarını EKLER (eskiler kalır).

Kullanım: scripts/cli_mutants.py [--only <ad>] [-j N]      Çıkış 0: hepsi öldü. Son satır `VERDICT: …`.
"""
import argparse
import concurrent.futures
import glob
import time
import os
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DRIVER = os.path.join(ROOT, "selfhost/driver.nox")
BUILD_INFO = os.path.join(ROOT, "selfhost/build_info.nox")
STAGE0 = os.path.join(ROOT, "zig-out/bin/noxc")

# (ad, eski, yeni)
MUTANTS = [
    # 5.0: yardım/sürüm
    ("help-tr-locale-order", 'keys: list[str] = ["LC_ALL", "LC_MESSAGES", "LANG"]', 'keys: list[str] = ["LANG", "LC_MESSAGES", "LC_ALL"]'),
    ("help-tr-empty-skip", 'if v != "":\n            return len(v) >= 2', 'if True:\n            return len(v) >= 2'),
    ("help-tr-case", 'v[0:2].lower() == "tr"', 'v[0:2] == "tr"'),
    ("help-en-line", '"  check <file.nox>      type-check only (no codegen/qbe/cc, fast feedback)",', '"  check <file.nox>      type-check only",'),
    ("help-tr-line", '"Ortak seçenekler:",', '"Ortak secenekler:",'),
    ("help-to-stdout", 'nox.os.write_stderr(help_text(cli.is_tr))', 'nox.os.write_stdout(help_text(cli.is_tr))'),
    ("version-stream", 'nox.os.write_stderr("noxc " + build_info.version() + "\\n")', 'nox.os.write_stdout("noxc " + build_info.version() + "\\n")'),
    ("build-info-key", '"\\ncommit: "', '"\\nrevision: "'),
    ("build-info-any-pos", 'if a == "--build-info":', 'if a == "--build-info" and False:'),
    ("version-alias-V", 'first == "--version" or first == "-V"', 'first == "--version"'),
    ("help-alias-h", 'first == "--help" or first == "-h"', 'first == "--help"'),
    ("bare-is-help", 'if len(args) == 0:\n        return "help"', 'if len(args) == 0:\n        return "legacy"'),
    ("helpable-sbom", '"search", "sbom"]', '"search"]'),
    ("helpable-dash-h", 'rest[0] == "--help" or rest[0] == "-h"', 'rest[0] == "--help"'),
    # 5.0: global ön geçiş
    ("deny-missing-msg", '"--deny-capability expects a comma-separated list of capabilities\\n"', '"--deny-capability expects a list\\n"'),
    ("deny-eq-strip", 'if arg.startswith("--deny-capability="):\n            cli.deny_capabilities = arg[len("--deny-capability="):len(arg)]\n            r = r + 1\n            continue', 'if False:\n            r = r + 1\n            continue'),
    ("selector-missing-msg", 'print_err(cli, flag + " expects \'zig\' or \'nox\'\\n")', 'print_err(cli, flag + " expects a value\\n")'),
    ("selector-bad-value", '" expects \'zig\' or \'nox\' (got \'" + value + "\')\\n"', '" expects \'zig\' or \'nox\'\\n"'),
    ("selector-zig-rc", 'print_err(cli, flag + " zig: noxc-nox has no " + what + " (use the stable noxc)\\n")\n        nox.os.exit(1)', 'print_err(cli, flag + " zig: noxc-nox has no " + what + " (use the stable noxc)\\n")\n        nox.os.exit(2)'),
    ("vfs-missing-msg", '"--vfs-dir expects a directory\\n"', '"--vfs-dir expects a path\\n"'),
    ("vfs-eq-strip", 'if arg.startswith("--vfs-dir="):', 'if arg.startswith("--vfs-dir=x"):'),
    ("color-red", "clio.nox", 'nox.os.write_stderr("\\x1b[31m" + msg + "\\x1b[0m")', 'nox.os.write_stderr("\\x1b[32m" + msg + "\\x1b[0m")'),
    ("no-color-ignored", 'if env_or_empty("NO_COLOR") != "":\n        return False', 'if False:\n        return False'),
    ("not-part-rc", 'print_err(cli, "noxc-nox: \'" + sub + "\' is not part of noxc-nox (use the stable noxc)\\n")\n        nox.os.exit(1)', 'print_err(cli, "noxc-nox: \'" + sub + "\' is not part of noxc-nox (use the stable noxc)\\n")\n        nox.os.exit(0)'),
    # 5.1a-2: sözdizimi tanısı, bayrak ayrıştırma, check hattı
    ("sr-caret-pad", "syntax_report.nox", "        pad = col - 1\n", "        pad = col\n"),
    ("sr-crlf", "syntax_report.nox", "    if end > start and int(src[end - 1]) == 13:", "    if False:"),
    ("sr-stale-diag", "syntax_report.nox", "if (not has_diag) or sb != cur_lo:", "if not has_diag:"),
    ("sr-sink-trunc", "syntax_report.nox", "SINK_BUF: int = 2048", "SINK_BUF: int = 4096"),
    ("sr-note-first", "syntax_report.nox", "        if has_note:\n            report(out, src, label, sl, sc, note)", "        if False:\n            report(out, src, label, sl, sc, note)"),
    ("sr-layout-quote", "syntax_report.nox", "        if is_layout(found):\n            q = \"\"", "        if False:\n            q = \"\""),
    ("sr-lex-msg", "syntax_report.nox", 'msg = "unterminated string"', 'msg = "unterminated str"'),
    ("bo-release", "buildopts.nox", '        elif arg == "--release":\n            o.backend = BACKEND_LLVM', '        elif arg == "--release":\n            o.backend = BACKEND_QBE'),
    ("bo-specialize-max", "buildopts.nox", "SPECIALIZE_MAX: int = 64", "SPECIALIZE_MAX: int = 65"),
    ("bo-threads-asyncify", "buildopts.nox", '            o.target = "wasm32-freestanding-threads"\n            o.has_target = True\n            asyncify = False', '            o.target = "wasm32-freestanding-threads"\n            o.has_target = True'),
    ("bo-llvm-g", "buildopts.nox", '        if debug_info:\n            clio.fail("-g (debug info)', '        if False:\n            clio.fail("-g (debug info)'),
    ("bo-wasm-zig-probe", "buildopts.nox", 'if cc_driver() != CC_ZIG and not probe_ok(["zig", "version"]):', "if cc_driver() != CC_ZIG:"),
    ("ck-thrown", "compile.nox", "    if typecheck.ck_result_thrown():", "    if n == 0:"),
    ("ck-deny-random", "compile.nox", 'elif name == "random":', 'elif name == "rand":'),
    ("ck-usage-color", "compile.nox", 'clio.eprint("usage: noxc check', 'clio.print_err("usage: noxc check'),
    ("ck-strict-spawn", "compile.nox", "typecheck.ck_set_strict_spawn_shared(o.strict_spawn_shared)", "typecheck.ck_set_strict_spawn_shared(False)"),
    ("ck-manifest-msg", "compile.nox", '"nox.json could not be read or is invalid ("', '"nox.json could not be read ("'),
    # `qt-android-mask` (Android maskesi → iOS): KALICI EŞDEĞER — 5.1c'de yeniden değerlendirildi: denetleyici yalnız `cfg_mobile != 0`a bakar, kod üreteci mobil
    # hedefleri yalnız LLVM üçlüsüyle ayırır (maskeyi okumaz); Zig `mobileMaskOf` da aynı. Yerine 5.1c hedef mutantları (`bd-*`) eklendi.
    # 5.1b/5.1c: build / run (selfhost/buildcmd.nox) ve kod üreteci giriş yardımcıları
    ("bd-built-msg", "build.nox", 'clio.print_ok("built: " + out + "\\n")', 'clio.print_ok("build: " + out + "\\n")'),
    ("bd-usage-stream", "build.nox", "        clio.eprint(usage)\n", "        clio.print_err(usage)\n"),
    ("bd-legacy-usage", "driver.nox", '"usage: noxc [--dump|-v] <file.nox>  (for commands: noxc --help)\\n"', '"usage: noxc [--dump|-v] <file.nox>\\n"'),
    ("bd-not-found", "build.nox", 'clio.fail("file not found: " + path_arg + "\\n")', 'clio.fail("not found: " + path_arg + "\\n")'),
    # KALICI EŞDEĞER (çıkarıldı): bd-cross-gc (`zig cc -O2` ELF bağlamada gc-sections zaten açık; bayrak bayt-aynı ikili verir),
    # bd-static-libtool (macOS `ar` cctools `libtool` ile aynı arşivi yazar; `ar rcs` ve `libtool -static` bayt-aynı).
    ("bd-strip-ext", "build.nox", "    if slash >= 0 and dot < slash:\n        return path\n", "    if False:\n        return path\n"),
    ("bd-strip-debug-mac", "build.nox", "        if target_win or not is_mac:\n", "        if target_win or is_mac:\n"),
    ("bd-dead-strip", "build.nox", '    if host_os() == "macos":\n        return ["-Wl,-dead_strip"]', '    if host_os() == "macos":\n        return ["-Wl,-x"]'),
    ("bd-win-libs", "build.nox", '        if target_win:\n            for x3 in ["-lntdll", "-lws2_32", "-lcrypt32"]:', '        if target_win:\n            for x3 in ["-lntdll", "-lws2_32"]:'),
    ("bd-noxrt-seen", "build.nox", '    seen["zig-out/lib/noxrt.o"] = True\n', ''),
    ("bd-qbe-unknown", "build.nox", '"--target: unknown hosted target \'"', '"--target: unknown target \'"'),
    ("bd-fs-arch", "build.nox", '"--target: unknown freestanding architecture \'"', '"--target: unknown architecture \'"'),
    ("bd-riscv-asm", "build.nox", 'o.target == "riscv64" and not o.emit_asm:', 'o.target == "riscv64":'),
    ("bd-riscv-rewrite", "build.nox", "    if o.profile == PROFILE_FREESTANDING and o.has_target and o.target == \"riscv64\":\n        rewrite_riscv_abs_to_pcrel(asm_path)", "    if False:\n        rewrite_riscv_abs_to_pcrel(asm_path)"),
    ("bd-emit-desktop-llvm", "build.nox", "        if desktop and not release:", "        if False:"),
    ("bd-mobile-exe", "build.nox", "' does not emit an executable; pass --emit-obj", "' does not emit an executable; use --emit-obj"),
    ("bd-ios-shared", "build.nox", "' emits a static library; --emit-shared-lib is for Android", "' emits a static library"),
    ("bd-selfhost-obj", "build.nox", 'if o.emit == EMIT_HOST_OBJ and ((not release) or o.has_target):', 'if o.emit == EMIT_HOST_OBJ and o.has_target:'),
    ("bd-fs-release", "build.nox", "    if release and o.profile == PROFILE_FREESTANDING:", "    if False:"),
    ("bd-shared-ext", "build.nox", '    elif target_mac:\n        ext = "dylib"', '    elif target_mac:\n        ext = "so"'),
    ("bd-wasm-strip", "build.nox", '    if not info.wasm_asyncify and not info.wasm_threads:\n        flags.append("-Wl,--strip-debug")', '    if False:\n        flags.append("-Wl,--strip-debug")'),
    ("bd-wasm-abi-export", "build.nox", '"-Wl,--export=nox_host_abi_version"]', '"-Wl,--export=nox_host_alloc"]'),
    ("bd-wasm-stack", "build.nox", '"-Wl,-z,stack-size=8388608"', '"-Wl,-z,stack-size=4194304"'),
    ("bd-g-int", "codegen.nox", 'return n == "int" or n == "bool"', 'return n == "bool"'),
    ("bd-g-apple", "build.nox", 'extra = extra + ".section __DWARF,__debug_str,regular,debug\\n"', 'extra = extra + ".section __DWARF,__debug_str\\n"'),
    ("bd-g-dedupe", "codegen.nox", "        if nm not in out:\n            out.append(nm)", "        out.append(nm)"),
    ("bd-ir-raw", "build.nox", "    return nox.bytes.str_from_list(ys)", "    return bytes(xs).decode()"),
    ("rn-usage", "build.nox", '"usage: noxc run [--dump|-v] <file.nox> [argv...]\\n"', '"usage: noxc run <file.nox> [argv...]\\n"'),
    ("rn-exit-code", "build.nox", "        if code < 0:\n            return 1\n        return code", "        if code < 0:\n            return 1\n        return 0"),
    ("rn-double-dash", "build.nox", "            if not dd and arg == \"--\":", "            if arg == \"--\":"),
    ("rn-allow-msg", "build.nox", '"noxc run: --allow-net/--allow-write/--allow-read only apply together with --sandbox', '"noxc run: --allow-net/--allow-write/--allow-read only apply with --sandbox'),
    ("rn-wasm-only", "build.nox", "    if (w_allow_process or w_allow_serve) and not wasm_run:", "    if w_allow_serve and not wasm_run:"),
    ("rn-emit", "build.nox", "    if o.emit_asm or o.emit != EMIT_EXE:", "    if o.emit_asm:"),
    ("rn-cross", "build.nox", "cannot run on this machine (it is a cross-compiled binary)", "cannot run on this machine"),
    ("rn-sbx-path", "build.nox", "    if len(p) == 0 or not p.startswith(\"/\"):", "    if len(p) == 0:"),
    ("rn-sbx-wasm", "build.nox", "not supported with --target wasm32-wasi (the WASI runtime is the sandbox)", "not supported with --target wasm32-wasi"),
    ("rn-prog-args", "build.nox", "    argv: list[str] = [bin_path]\n    for pa in prog_args:\n        argv.append(pa)", "    argv: list[str] = [bin_path]"),
    ("ck-fe-propagate", "typecheck.nox", "            if k in b.rev:\n                for c in b.rev[k]:", "            if False:\n                for c in b.rev[k]:"),
    ("ck-fe-dunder", "typecheck.nox", "                    ck.fe_unsafe[d] = True", "                    pass"),
    ("ck-fe-init-self", "typecheck.nox", "            if not direct:\n                b.seeds.append(b.cur)", "            if False:\n                b.seeds.append(b.cur)"),
    ("cg-fnval-fimp", "codegen.nox", "        mg: str = from_import_of(cg, name0)", "        mg: str = \"\""),
    ("cg-hf-refcount", "codegen.nox", "        fl = fl | 2\n", "        fl = fl | 0\n"),
    ("cg-hf-ctx-rt", "codegen.nox", '    if cm:\n        load_l(cg, "%rt", "%ctx")', '    if False:\n        load_l(cg, "%rt", "%ctx")'),
    ("cg-hf-release", "codegen.nox", '        release_value_if_set(cg, clo, TI(QT_L, HK_CLOSURE))\n', '        pass\n'),
    # 5.1d-1: `-v/--dump` sahiplik raporu + AST dökümü (codegen.nox), explain/fmt/init/test (tools.nox)
    ("cg-ow-memo", "codegen.nox", "        w.memo[mk] = 2\n", "        w.memo[mk] = 1\n"),
    ("cg-ow-param-free", "codegen.nox", '        b.frees.append("end of scope")\n        ow_add_binding(s, b)\n', '        ow_add_binding(s, b)\n'),
    ("cg-ow-ext-retains", "codegen.nox", "            retained = i < len(arr) and arr[i]\n", "            retained = True\n"),
    ("cg-ad-float-small", "codegen.nox", 'return sign + "0." + ("0" * (0 - point)) + digits', 'return sign + "0." + digits'),
    ("tl-test-skipdir", "tools.nox", "            if not build.should_skip_dir(n):\n", "            if True:\n"),
    ("tl-test-pathq", "tools.nox", "        return path.find(query) >= 0\n", "        return False\n"),
    ("tl-test-catch", "tools.nox", "        clio.set_catch(True)\n        ts2", "        clio.set_catch(False)\n        ts2"),
    ("tl-test-filter-walk", "tools.nox", "    if len(sels) == 0 or (len(filters) > 0 and not walked and len(files) == 0):\n", "    if len(sels) == 0:\n"),
    ("tl-fmt-stdout", "tools.nox", "        if arg == \"--stdout\":\n            to_stdout = True\n", "        if arg == \"--stdout\":\n            to_stdout = False\n"),
    ("tl-init-exists", "tools.nox", "    if nox.fs.exists(manifest_path):\n", "    if False:\n"),
    ("tl-explain-path", "tools.nox", '.replace("<file>", path_arg)', '.replace("<file>", "<file>")'),
    ("cl-catch-exit", "clio.nox", '        raise BuildAbort("BuildFailed")\n', '        nox.os.exit(1)\n'),
    # 5.1d-2: --host-abi / --export-* / expand / public-api (hostabi.nox) + build/codegen/compile bağlantıları
    ("ha-map-order", "hostabi.nox", "    wanted: list[str] = remove_str(zig_map_order(keys), entry_mod)\n", "    wanted: list[str] = remove_str(keys, entry_mod)\n"),
    ("ha-wy-secret", "hostabi.nox", "        return u64c(2394712816, 2626209507)\n", "        return u64c(2394712816, 2626209506)\n"),
    ("ha-map-grow", "hostabi.nox", "            if ncap < 8:\n                ncap = 8\n", "            if ncap < 16:\n                ncap = 16\n"),
    ("ha-policy", "hostabi.nox", '        policy: str = "parallel"\n        if di >= 0:', '        policy: str = "instance_locked"\n        if di >= 0:'),
    ("ha-pset", "hostabi.nox", '                out = out + "@export\\ndef " + P + mp.c_name + "(" + mh.head + ") -> None:\\n    obj." + mp.name + " = a0\\n\\n"', '                out = out + "@export\\ndef " + P + mp.c_name + "(" + mh.head + ") -> None:\\n    obj." + mp.name + " = a1\\n\\n"'),
    ("ha-ta-want", "hostabi.nox", "            elif en == \"bool\":\n                want = 2\n", "            elif en == \"bool\":\n                want = 0\n"),
    ("ha-dunder", "hostabi.nox", '    return has(["__repr__", "__str__", "__eq__", "__len__",', '    return has(["__repr__", "__str__", "__eq__", "__hash__", "__len__",'),
    ("ha-nested-opt", "hostabi.nox", "        if nested and inner.k == TE_SIMPLE and is_scalar_name(inner.name)", "        if False and inner.k == TE_SIMPLE and is_scalar_name(inner.name)"),
    ("ha-skip-order", "hostabi.nox", '", \\"reason_code\\": " + jnull(s.compat.reason) + ", \\"detail\\": "', '", \\"detail\\": " + jnull(s.compat.reason) + ", \\"reason_code\\": "'),
    ("ha-strict", "hostabi.nox", "    if sp.strict:\n        se: str = strict_error(p)", "    if False:\n        se: str = strict_error(p)"),
    ("ha-select-mod", "hostabi.nox", "and bat(s, bl(mod)) == 46 and s.endswith(name):", "and s.endswith(name):"),
    ("ha-lit-neg", "hostabi.nox", '        return "{\\"type\\": \\"int\\", \\"value\\": " + str(0 - l.iv) + "}"', '        return "{\\"type\\": \\"int\\", \\"value\\": " + str(l.iv) + "}"'),
    ("ha-demangle", "hostabi.nox", "            return demangle_apply(c.dm, hostast.canon(c.ck, t))\n", "            return hostast.canon(c.ck, t)\n"),
    ("ha-merged", "hostabi.nox", "    full: str = c.prefix + name\n", "    full: str = name\n"),
    ("ha-unsafe", "hostabi.nox", '"nox.http", "nox.tls", "nox.sqlite"', '"nox.htp", "nox.tls", "nox.sqlite"'),
    ("ha-tooldir", "hostabi.nox", 'TOOL_DIRS: list[str] = ["tests",', 'TOOL_DIRS: list[str] = ["testz",'),
    ("ha-spec-trim", "hostabi.nox", "    target: str = trim_sp(byte_slice(s, 0, eq))\n", "    target: str = byte_slice(s, 0, eq)\n"),
    ("ha-spec-ident", "hostabi.nox", "    if bl(name) == 0 or not is_ident(name):\n", "    if bl(name) == 0:\n"),
    ("ha-cls-compat", "hostabi.nox", "            if class_compat(entry, t2.cls, al, cls).status != ST_OK:\n", "            if False:\n"),
    ("ha-deco-bool", "hostabi.nox", "                w = w + jbool(ck.dec_aint[k] != 0)\n", "                w = w + str(ck.dec_aint[k])\n"),
    ("ha-expand-hman", "hostabi.nox", "        if pub and not has_xs:\n            x_public = True\n", "        if False:\n            x_public = True\n"),
    ("ha-modname", "hostabi.nox", "        if not (is_alnum(c) or c == 95):\n            clio.fail(\"--module-name '\"", "        if not (is_alnum(c) or c == 95 or c == 45):\n            clio.fail(\"--module-name '\""),
    ("ha-exports-list", "hostabi.nox", '        write_text(lp, "{ global: nox_host_*; local: *; };\\n")', '        write_text(lp, "{ global: *; };\\n")'),
    ("bd-host-flags", "build.nox", "        fl = fl | 12\n", "        fl = fl | 8\n"),
    ("bd-host-emit", "build.nox", "        if o.emit == EMIT_EXE or o.emit == EMIT_HOST_OBJ:\n            clio.fail(\"--host-abi requires", "        if o.emit == EMIT_EXE:\n            clio.fail(\"--host-abi requires"),
    ("bd-host-why", "build.nox", "    if st == 2 and codegen.cg_why().startswith(\"!\"):", "    if False:"),
    ("cg-host-pname", "codegen.nox", "        return ast_name(cg, stmt_at(cg.a, fps, i), 0)\n", "        return \"?\"\n"),
    ("ll-esc-off", "codegen.nox", "    if is_heap_managed(v.heap) and (v.ar or cg.ll_depth > 0):\n        raise unsup(cg, UNSUP_GENERIC)\n", "    if False:\n        raise unsup(cg, UNSUP_GENERIC)\n"),
    ("ll-esc-depth", "codegen.nox", "    if is_heap_managed(v.heap) and (v.ar or cg.ll_depth > 0):\n", "    if is_heap_managed(v.heap) and v.ar:\n"),
    ("ll-esc-msg", "codegen.nox", "        raise unsup(cg, UNSUP_GENERIC)\n\ndef is_heap_managed", "        raise unsup(cg, \"lowlevel:escape\")\n\ndef is_heap_managed"),
    ("ll-append-arena", "codegen.nox", "    if obj.ar and obj.ga == \"\":\n", "    if False:\n"),
    ("ll-lvv-ar", "codegen.nox", "        lvv.ar = cg.lv_ga[li] != \"\"\n", "        lvv.ar = False\n"),
    ("ll-alias", "codegen.nox", "        ll_esc(cg, v)\n        emit_inline_retain(cg, v.text, v.heap)\n", "        emit_inline_retain(cg, v.text, v.heap)\n"),
    ("ll-raise", "codegen.nox", "    ll_esc(cg, obj)\n    exc_line_store(", "    exc_line_store("),
    ("ll-capture", "codegen.nox", "            ccv.ar = cg.lv_ga[li2] != \"\"\n            ll_esc(cg, ccv)\n", "            ccv.ar = cg.lv_ga[li2] != \"\"\n"),
    ("ll-strm", "codegen.nox", "    ll_esc(cg, obj)\n    vals: list[Val] = []\n", "    vals: list[Val] = []\n"),
    ("ll-uarg", "codegen.nox", "        v0: Val = gen_arg_for_target(cg, stmt_at(a, args, i), pt)\n        ll_esc(cg, v0)\n", "        v0: Val = gen_arg_for_target(cg, stmt_at(a, args, i), pt)\n"),
    ("cmp-type-pfx", "compile.nox", '        clio.print_err(pfx + "type error (" + typecheck.ck_diag_code(i)', '        clio.print_err("type error (" + typecheck.ck_diag_code(i)'),
    # 5.1a-3: paket getirme dalı
    ("fe-insecure", "fetch.nox", 'raise FetchError("InsecureRepoSchemeRejected")', 'raise FetchError("UnsupportedRepoScheme")'),
    ("fe-unsupported", "fetch.nox", '        raise FetchError("UnsupportedRepoScheme")\n', '        raise FetchError("GitCommandFailed")\n'),
    ("fe-sha-len", "fetch.nox", "looks_like_sha: bool = len(ref) >= 7", "looks_like_sha: bool = len(ref) >= 8"),
    ("fe-sig-required", "fetch.nox", "    if require_signed_commit:\n        verify_commit_signature", "    if False:\n        verify_commit_signature"),
    ("fe-sig-fallback", "fetch.nox", "git verify-commit failed (the commit may be unsigned", "git verify-commit failed (the commit is unsigned"),
    ("cmp-locked-sha", "compile.nox", "            if locked.repo == req.repo:\n                fetch_ref = locked.resolved", "            if False:\n                fetch_ref = locked.resolved"),
    ("cmp-lock-keep", "compile.nox", "    for lp in lock.packages:\n        new_packages.append(lp)", "    for lp in lock.packages:\n        pass"),
    ("cmp-lock-changed", "compile.nox", "        lock_changed = True", "        lock_changed = False"),
    ("cmp-fetch-msg", "compile.nox", '"Fetching " + req.alias + " (" + req.repo + "@" + fetch_ref + ")"', '"Fetching " + req.alias + " (" + req.repo + ")"'),
    ("pg-fail", "progress.nox", 'eprint(" failed\\n")', 'eprint(" fail\\n")'),
    ("pj-lock-indent", "project.nox", 'out = out + "      \\"alias\\": "', 'out = out + "     \\"alias\\": "'),
    ("pj-lock-empty", "project.nox", '        return "{\\n  \\"packages\\": []\\n}"\n    out: str = "{\\n  \\"packages\\": [\\n"\n    for i in range(len(lf.packages)):', '        return "{\\n  \\"packages\\": [ ]\\n}"\n    out: str = "{\\n  \\"packages\\": [\\n"\n    for i in range(len(lf.packages)):'),
    # 5.2a: paket komutları. Kalıcı eşdeğerler (silindi): pk-idx-dup (nox.json yinelenen anahtarı zaten reddeder), pk-match-empty (`find("")` 0),
    # pk-split-git (`git@host:yol`da ilk `@` sonrası `:` içerir), pk-inst-catch (başarısız derlemede iskele dizini boş kalır; kapı boş dizini görmez).
    ("pk-idx-tags", "pkg.nox", "            if not nox.json.is_array(val):\n                raise ManifestError(\"InvalidIndex\")\n            tg:", "            if False:\n                raise ManifestError(\"InvalidIndex\")\n            tg:"),
    ("pk-idx-req", "pkg.nox", "    if not (has_name and has_repo):", "    if not has_name:"),
    ("pk-idx-root", "pkg.nox", '    root: JsonValue = project.parse_json(text, "InvalidIndex")\n    if not nox.json.is_object(root):', '    root: JsonValue = project.parse_json(text, "InvalidIndex")\n    if False:'),
    ("pk-insecure", "pkg.nox", 'url.startswith("https://") or (url.startswith("http://") and env.allow_insecure_transport)', 'url.startswith("https://") or url.startswith("http://")'),
    ("pk-conn", "pkg.nox", 'raise ManifestError("ConnectionRefused")', 'raise ManifestError("IndexFetchFailed")'),
    ("pk-url-msg", "pkg.nox", '": could not fetch/parse the index ("', '": could not read/parse the index ("'),
    ("pk-match-desc", "pkg.nox", "e.name.find(q) >= 0 or e.description.find(q) >= 0", "e.name.find(q) >= 0"),
    ("pk-match-tag", "pkg.nox", "        if t == q:\n            return True", "        if t == q + \"x\":\n            return True"),
    ("pk-search-ver", "pkg.nox", 'p.name + " " + p.version + " — "', 'p.name + " — "'),
    ("pk-search-src", "pkg.nox", '" (declared by the publisher)\\n"', '"\\n"'),
    ("pk-search-tags", "pkg.nox", '", ".join(p.tags)', '",".join(p.tags)'),
    ("pk-search-env", "pkg.nox", '        return compile.env_get("NOX_INDEX_URL")', '        return DEFAULT_INDEX_URL'),
    ("pk-add-default-ref", "pkg.nox", "    if not ref_explicit:\n        try:\n            ref = fetch.resolve_default_ref(repo, env.allow_insecure_transport)\n        except FetchError as fe:\n            pass\n    root: str", "    root: str"),
    ("pk-add-upsert", "pkg.nox", "    if existing >= 0:\n        reqs[existing] = nr\n    else:\n        reqs.append(nr)", "    reqs.append(nr)"),
    ("pk-add-validate", "pkg.nox", "        project.validate_manifest(nm)\n", "        pass\n"),
    ("pk-add-source", "pkg.nox", "    n.requires = reqs\n    return n", "    n.requires = reqs\n    n.has_source = m.has_source\n    n.source = m.source\n    return n"),
    ("pk-add-next", "pkg.nox", "next step: run 'noxc fetch'", "next: run 'noxc fetch'"),
    ("pk-del-lock", "pkg.nox", "    if changed:\n        save_lockfile_or_die(root, pk)", "    if False:\n        save_lockfile_or_die(root, pk)"),
    ("pk-dep-cached", "pkg.nox", "            if nox.fs.exists(cache_dir):\n                res.outcomes.append", "            if False:\n                res.outcomes.append"),
    ("pk-dep-recache", "pkg.nox", "    recache: bool = not force_refetch and li >= 0 and lock.packages[li].repo == req.repo", "    recache: bool = False"),
    ("pk-dep-changed", "pkg.nox", "        if not same:\n            res.changed = True", "        res.changed = True"),
    ("pk-fetch-save", "pkg.nox", "    if res.changed:\n        save_lockfile_or_die(root, res.packages)", "    save_lockfile_or_die(root, res.packages)"),
    ("pk-upd-short", "pkg.nox", 'short_sha(o.previous, 7) + " -> "', 'short_sha(o.previous, 8) + " -> "'),
    ("pk-split-https", "fetch.nox", '    if spec.startswith("https://") or spec.startswith("http://"):\n        return whole\n    at:', "    at:"),
    ("pk-remote-peeled", "fetch.nox", "    if peeled_sha != \"\":\n        return peeled_sha\n", ""),
    ("pk-uptodate-ver", "pkg.nox", "            elif have.compiler_version != ver:", "            elif False:"),
    ("pk-uptodate-unknown", "pkg.nox", '                    old = "unknown"', '                    old = "?"'),
    ("pk-inst-force", "pkg.nox", "    if not force:\n        state: list[InstalledPackage]", "    if True:\n        state: list[InstalledPackage]"),
    ("pk-inst-was", "pkg.nox", "    was: bool = project.find_installed(state2, pm.bin_name) >= 0", "    was: bool = False"),
    ("pk-inst-nobin", "pkg.nox", "    if not pm.has_bin:", "    if False:"),
    ("pk-inst-path", "pkg.nox", "    if not is_dir_on_path(compile.env_get(\"PATH\"), bin_dir):", "    if True:"),
    ("pk-inst-embedded", "pkg.nox", "    if not ref_explicit and emb.has_ref:", "    if emb.has_ref:"),
    ("pk-inst-idx", "pkg.nox", 'looks_like_repo: bool = pkg_repo.find("/") >= 0 or', 'looks_like_repo: bool = True or'),
    ("pk-inst-prune", "pkg.nox", "    auto_prune(env, repo, True)\n", ""),
    ("pk-reg-cv-opt", "project.nox", "                has: list[bool] = [False, False, False, False, False, False, True]", "                has: list[bool] = [False, False, False, False, False, False, False]"),
    ("pk-reg-upsert", "project.nox", "        if p.command_name != entry.command_name:\n            out.append(p)", "        out.append(p)"),
    ("pk-man-null-src", "project.nox", '    return "null"\n\n\n# Zig `saveManifest`', '    return "nul"\n\n\n# Zig `saveManifest`'),
    ("pk-man-signed", "project.nox", '                out = out + "true"', '                out = out + "false"'),
    ("pk-uninst-rm", "pkg.nox", "        nox.fs.remove_file(env.nox_home + \"/bin/\" + name)", "        nox.fs.exists(env.nox_home + \"/bin/\" + name)"),
    ("pk-list-short", "pkg.nox", '" (" + short_sha(p.resolved_sha, 8) + ")\\n"', '" (" + short_sha(p.resolved_sha, 7) + ")\\n"'),
    ("pk-refresh-fail", "pkg.nox", "            fails = fails + 1", "            current = current + 1"),
    ("pk-refresh-info", "pkg.nox", '"[" + str(i + 1) + "/"', '"[" + str(i) + "/"'),
    ("pk-prune-keep", "pkg.nox", "                if kp == full:\n                    kept = True", "                if kp == full + \"x\":\n                    kept = True"),
    ("pk-prune-newest", "pkg.nox", "            kept: bool = i2 == newest", "            kept: bool = False"),
    ("pk-prune-sha", "pkg.nox", "    if len(name) != 40 and len(name) != 64:", "    if len(name) < 40:"),
    ("pk-prune-dry", "pkg.nox", "            if not dry_run:\n                try:\n                    nox.fs.remove_dir_all(full)", "            if True:\n                try:\n                    nox.fs.remove_dir_all(full)"),
    ("pk-cache-all", "pkg.nox", "        limits.max_age_s = -1", "        limits.max_age_s = 1000000"),
    ("pk-run-dry", "build.nox", "    if dry_run:\n        return rep\n    paths_dir", "    paths_dir"),
    ("pk-run-kept", "build.nox", "            rep.kept = rep.kept + 1\n", ""),
    ("pj-lock-required", "project.nox", "                if not (has[0] and has[1] and has[2] and has[3]):", "                if False:"),
    # sign.nox kalıcı eşdeğerler (eklenmedi): kind-len (16+ karakterlik etiket zaten eşleşmez), vl-len (`is_hex_of` uzunluğu da denetler),
    # scan-hash (`#` satırı `extern def`/`lowlevel` ile başlayamaz), auth-trim (`nox.http` yoldaki ardışık `/`ları birleştirir; sunucu farkı göremez).
    ('sg-base-env', "sign.nox", 'return compile.env_get("NOX_PUBLISH_API_BASE")', 'return DEFAULT_PUBLISH_API_BASE'),
    ('sg-hex-case', "sign.nox", '    if c >= 65 and c <= 70:\n        return c - 55', '    if c >= 65 and c <= 70:\n        return -1'),
    ('sg-hexlen', "sign.nox", '    if n != nbytes * 2:\n        return False', '    if n < nbytes * 2:\n        return False'),
    ('sg-lower', "sign.nox", '        if c >= 65 and c <= 90:\n            c = c + 32', '        if c >= 65 and c <= 89:\n            c = c + 32'),
    ('sg-jint-str', "sign.nox", '    if nox.json.is_string(v):\n        s: str = nox.json.as_string(v)', '    if False:\n        s: str = nox.json.as_string(v)'),
    ('sg-cred-req', "sign.nox", '            if not (has_server and has_token):', '            if not has_server:'),
    ('sg-cred-norm', "sign.nox", '    return s.rstrip("/")', '    return s'),
    ('sg-cred-upsert', "sign.nox", '        if norm_server(e.server) != norm_server(server):\n            out.append(e)\n    out.append(', '        out.append(e)\n    out.append('),
    ('sg-cred-json-login', "sign.nox", '"      \\"login\\": " + project.json_string(e.login)', '"      \\"login\\": " + project.json_string(e.token)'),
    ('sg-ct', "sign.nox", '        hdrs["content-type"] = "application/json"', '        hdrs["content-type"] = "text/plain"'),
    ('sg-bearer', "sign.nox", '"Bearer " + bearer', '"bearer " + bearer'),
    ('sg-insecure', "sign.nox", 'if not (url.startswith("https://") or (url.startswith("http://") and insecure)):', 'if not (url.startswith("https://") or url.startswith("http://")):'),
    ('sg-ds-interval', "sign.nox", '            d.interval = jint(x, err)', '            d.interval = 2'),
    ('sg-ds-exp', "sign.nox", '            d.expires_in = jint(x, err)', '            d.expires_in = 900'),
    ('sg-poll-min', "sign.nox", '    if interval < 1:\n        interval = 1', '    if interval < 1:\n        interval = 2'),
    ('sg-poll-errs', "sign.nox", '            if errors > 4:\n                return LoginOutcome("failed", "the server sent', '            if errors > 3:\n                return LoginOutcome("failed", "the server sent'),
    ('sg-poll-reset', "sign.nox", '        errors = 0\n', ''),
    ('sg-poll-denied', "sign.nox", 'return LoginOutcome("denied", "")', 'return LoginOutcome("expired", "")'),
    ('sg-poll-loop', "sign.nox", '    while waited <= start.expires_in:', '    while waited < start.expires_in:'),
    ('sg-poll-body', "sign.nox", '"{\\"device_code\\":" + project.json_string', '"{\\"device_code\\": " + project.json_string'),
    ('sg-login-refused', "sign.nox", 'why = "the registry refused the request"', 'why = "refused"'),
    ('sg-login-keep', "sign.nox", '            existing = cred_load(env.nox_home)', '            existing = []'),
    ('sg-logout-200', "sign.nox", '        revoked = reply.status == 200', '        revoked = True'),
    ('sg-logout-save', "sign.nox", '        cred_save(env.nox_home, cred_remove(saved, base))', '        cred_save(env.nox_home, saved)'),
    ('sg-whoami-status', "sign.nox", '    if reply.status != 200 or not who.ok:', '    if not who.ok:'),
    ('sg-kind-lower', "sign.nox", '    lower: str = ascii_lower(text)', '    lower: str = text'),
    ('sg-kind-skip', "sign.nox", '"tests", "test", "examples"', '"test", "examples"'),
    ('sg-kind-depth', "sign.nox", '    if depth > 6:\n        return\n    path', '    if depth > 5:\n        return\n    path'),
    ('sg-kind-cpp', "sign.nox", 'ext == ".hpp" or ext == ".hh"', 'ext == ".hpp"'),
    ('sg-kind-example', "sign.nox", '                if not d.has_example:', '                if True:'),
    ('sg-kind-mixed', "sign.nox", '        if n > 1:\n            return "mixed"', '        if n > 2:\n            return "mixed"'),
    ('sg-verify-msg2', "sign.nox", 'source files were found (outside tests/examples/docs)', 'source files were found'),
    ('sg-lockmsg', "sign.nox", 'LOCK_DOMAIN: str = "nox-lock-v1\\n"', 'LOCK_DOMAIN: str = "nox-lock-v1"'),
    ('sg-vl-hdr', "sign.nox", '    if lines[0].strip(" \\r") != "nox-sig-v1":', '    if lines[0] != "nox-sig-v1":'),
    ('sg-vl-revcase', "sign.nox", '        if ascii_lower(r.strip(" \\r\\t")) == ascii_lower(signer):', '        if r == signer:'),
    ('sg-vl-ff', "sign.nox", '    if not is_hex_of(sig_hex, 64) or not nox.ed25519.public_key_valid(key):', '    if not is_hex_of(sig_hex, 64):'),
    ('sg-vl-hex', "sign.nox", '    if not is_hex_of(sig_hex, 64) or not', '    if not'),
    ('sg-judge-fp', "sign.nox", '        if nox.ed25519.fingerprint(r.pub_key) != r.signer:\n            return', '        if False:\n            return'),
    ('sg-judge-rev', "sign.nox", '        if r.key_revoked:\n            return', '        if False:\n            return'),
    ('sg-judge-repo', "sign.nox", '        any_for_name = True\n        if r.commit != resolved:', '        if r.commit != resolved:'),
    ('sg-remote-status', "sign.nox", '    if reply.status != 200:\n        return []', '    if reply.status >= 600:\n        return []'),
    ('sg-listing-ok', "sign.nox", '            jbool(x, err)', '            pass'),
    ('sg-scan-dup', "sign.nox", '                    if name != "" and not (name in libs):', '                    if name != "":'),
    ('sg-scan-ll', "sign.nox", '        elif line.startswith("lowlevel:") or line == "lowlevel":', '        elif line.startswith("lowlevel:"):'),
    ('sg-scan-skip', "sign.nox", '        if build.path_has_skipped_component(rel):\n            continue\n        full', '        full'),
    ('sg-scan-bin', "sign.nox", '        if m.has_bin:\n            info.bin = True', '        if m.has_bin:\n            info.bin = False'),
    ('sg-scan-sort', "sign.nox", '    libs.sort()\n', ''),
    ('sg-purl', "sign.nox", '"pkg:github/" + repo[11:len(repo)]', '"pkg:github/" + repo'),
    ('sg-sbom-sort', "sign.nox", '        while j > 0 and lock.packages[i].alias < lock.packages[idx[j - 1]].alias:', '        while False:'),
    ('sg-sbom-scanned', "sign.nox", '            pv[3] = "true"', '            pv[3] = "false"'),
    ('sg-sbom-root', "sign.nox", 'root_name: str = "app"', 'root_name: str = "root"'),
    ('sg-sbom-empty', "sign.nox", '        out = out + "],\\n"', '        out = out + "\\n  ],\\n"'),
    ('sg-sbom-native', "sign.nox", '    if info.has_extern or info.is_lowlevel:\n        values.append("true")', '    if info.has_extern:\n        values.append("true")'),
    ('sg-sbom-o', "sign.nox", '        if args[i] == "-o" and i + 1 < len(args):', '        if args[i] == "-o":'),
    ('sg-hexfile-trim', "sign.nox", '    t: str = fr.text.strip(" \\r\\n\\t")', '    t: str = fr.text.strip("\\n")'),
    ('sg-keypath', "sign.nox", '    if "/" in k:\n        return k', '    if False:\n        return k'),
    ('sg-seed-count', "sign.nox", '    if count != 1:', '    if count == 0:'),
    ('sg-att-nokey', "sign.nox", '    if not has_key and not has_key_file(keys_dir):', '    if not has_key_file(keys_dir):'),
    ('sg-att-short', "sign.nox", '"attested: " + name + "@" + short(commit, 12)', '"attested: " + name + "@" + commit'),
    ('sg-pub-tags', "sign.nox", '                tags = args[i].split(",")', '                tags = [args[i]]'),
    ('sg-pub-unknown', "sign.nox", '        elif a.startswith("-") and nox.strings.byte_len(a) > 1:', '        elif a.startswith("--"):'),
    ('sg-pub-exit2', "sign.nox", '            nox.os.exit(2)', '            nox.os.exit(1)'),
    ('sg-pub-firstrepo', "sign.nox", '        elif not has_repo:\n            repo = a', '        elif True:\n            repo = a'),
    ('sg-pub-hasok', "sign.nox", '        if not result.has_ok:', '        if False:'),
    ('sg-pub-status', "sign.nox", 'if result.status == "published":', 'if result.status == "ok":'),
    ('sg-pub-srcarg', "sign.nox", '        if has_source:\n            dt = source_arg', '        if False:\n            dt = source_arg'),
    ('sg-keygen-char', "sign.nox", 'or c == 45 or c == 95', 'or c == 45'),
    ('sg-keygen-exists', "sign.nox", '    if nox.fs.exists(key_path):', '    if False:'),
    ('sg-lock-dir', "sign.nox", '        else:\n            dir_path = args[i]\n        i += 1\n    if not has_key:', '        i += 1\n    if not has_key:'),
    ('sg-reg-exists', "sign.nox", 'if ack.status == "exists":', 'if ack.status == "exist":'),
    ('sg-reg-raw', "sign.nox", '        a.err = "unexpected server reply"', '        a.err = "bad reply"'),
    ('sg-check-len', "sign.nox", 'nox.strings.byte_len(n) == 36', 'nox.strings.byte_len(n) >= 36'),
    ('sg-check-require', "sign.nox", '    if bad or (require and unsigned_count > 0):', '    if bad:'),
    ('sg-check-by', "sign.nox", '            by = "  by @"', '            by = " by @"'),
    ('sg-check-unsigned', "sign.nox", '        if v.status == "unsigned":\n            unsigned_count += 1', '        if v.status == "unsigned":\n            bad = True'),
    ('sg-trust-lower', "sign.nox", '    return ascii_lower(t)', '    return t'),
    ('sg-revoke-len', "sign.nox", 'nox.strings.byte_len(args[1]) != 32:', 'nox.strings.byte_len(args[1]) < 32:'),
    ('sg-revoke-append', "sign.nox", 'existing.text + args[1]', 'args[1]'),
    # 5.3 upgrade.nox kalıcı eşdeğerler (eklenmedi): stable-len (`vX.Y.Z` en az 6 karakter; 5 karakterlik etiket üç dolu parça taşıyamaz),
    # older-dash (çalışan sürüm ön sürüm değilken `-` yok), skip-exe (`bin/<exe>`i ikinci kez kopyalamak aynı sonucu verir),
    # pick-array (dizi olmayan kök de boş liste gibi çözme hatası verir), redir-rel (`nox.http` yoldaki `//`yi tek `/`ye indirir),
    # pick-obj (nesne olmayan elemanda `get_or_null` null döner, ardından gelen dize denetimi aynı hatayı verir).
    ('up-check-arg', "upgrade.nox", '        if a == "--check":\n            check_only = True', '        if a == "--chk":\n            check_only = True'),
    ('up-explicit-first', "upgrade.nox", '        elif not has_explicit:\n            explicit = a', '        elif True:\n            explicit = a'),
    ('up-uptodate-eq', "upgrade.nox", 'up_to_date: bool = tag == current_tag() or', 'up_to_date: bool = False or'),
    ('up-uptodate-older', "upgrade.nox", '(not has_explicit and is_older_than_current(tag))', '(is_older_than_current(tag))'),
    ('up-check-rc1', "upgrade.nox", '        clio.eprint("current version: " + current_tag() + "\\nlatest version: " + tag + "\\n")\n        nox.os.exit(1)', '        clio.eprint("current version: " + current_tag() + "\\nlatest version: " + tag + "\\n")\n        nox.os.exit(0)'),
    ('up-reinstall', "upgrade.nox", '    if up_to_date and not has_explicit:', '    if up_to_date:'),
    ('up-step-fail', "upgrade.nox", '            st.fail()\n            fail_exit', '            st.done()\n            fail_exit'),
    ('up-api-path', "upgrade.nox", '"/releases?per_page=100"', '"/releases?per_page=10"'),
    ('up-scheme-https', "upgrade.nox", '    if url.startswith("http://") and insecure:', '    if url.startswith("http://"):'),
    ('up-pick-draft', "upgrade.nox", '        if draft or pre or not is_stable(tag):', '        if pre or not is_stable(tag):'),
    ('up-pick-pre', "upgrade.nox", '        if draft or pre or not is_stable(tag):', '        if draft or not is_stable(tag):'),
    ('up-pick-gt', "upgrade.nox", '        if not have or compare(v, best) > 0:', '        if not have or compare(v, best) < 0:'),
    ('up-pick-tagstr', "upgrade.nox", '        if not nox.json.is_string(tv):\n            raise', '        if False:\n            raise'),
    ('up-optbool', "upgrade.nox", '    if not nox.json.is_bool(v):\n        raise UpgradeFail("UpgradeVersionResolutionFailed")', '    if not nox.json.is_bool(v):\n        return False'),
    ('up-stable-parts', "upgrade.nox", '    if len(parts) != 3:\n        raise UpgradeFail("")', '    if len(parts) < 2:\n        raise UpgradeFail("")'),
    ('up-cmp-minor', "upgrade.nox", '    if x.minor != y.minor:', '    if False:'),
    ('up-redir-max', "upgrade.nox", 'MAX_REDIRECTS: int = 5', 'MAX_REDIRECTS: int = 4'),
    ('up-fetch-200', "upgrade.nox", '    if s.status != 200:\n        s.close()\n        raise UpgradeFail("UpgradeFetchFailed")', '    if s.status >= 501:\n        s.close()\n        raise UpgradeFail("UpgradeFetchFailed")'),
    ('up-dl-404', "upgrade.nox", '        if s.status == 404:', '        if s.status == 403:'),
    ('up-dl-phrase', "upgrade.nox", '500: "Internal Server Error"', '500: "Server Error"'),
    ('up-dl-attempts', "upgrade.nox", 'DOWNLOAD_ATTEMPTS: int = 3', 'DOWNLOAD_ATTEMPTS: int = 2'),
    ('up-dl-total', "upgrade.nox", '            total = int(cl)\n            has_total = True', '            total = int(cl)\n            has_total = False'),
    ('up-dl-url', "upgrade.nox", '"/releases/download/" + tag + "/" + archive_name', '"/releases/" + tag + "/" + archive_name'),
    ('up-sha-skip', "upgrade.nox", '    if sha_ok:\n        vs: Step', '    if True:\n        vs: Step'),
    ('up-sha-cmp', "upgrade.nox", '    if actual.lower() != expected_body[0:end].lower()', '    if actual != expected_body[0:end]'),
    ('up-sha-token', "upgrade.nox", '        if c == 32 or c == 9 or c == 13 or c == 10:', '        if c == 10:'),
    ('up-strip', "upgrade.nox", '        rel: str = name[k + 1:len(name)]', '        rel: str = name'),
    ('up-exec-bit', "upgrade.nox", '        if modes[i] % 128 >= 64:', '        if modes[i] % 64 >= 32:'),
    ('up-gz-err', "upgrade.nox", '        raise UpgradeFail("ReadFailed")\n    entries: list[TarEntry]', '        raise UpgradeFail("GzipFailed")\n    entries: list[TarEntry]'),
    ('up-bin-skip', "upgrade.nox", '            if e.message == "FileNotFound":\n                continue', '            if False:\n                continue'),
    ('up-bin-msg', "upgrade.nox", '"); close running noxc/noxlsp processes', '"); close running noxc processes'),
    ('up-ins-step', "upgrade.nox", 'r.begin("Installing into " + install_root)', 'r.begin("Installing " + install_root)'),
    ('up-root-missing', "upgrade.nox", '    if not nox.fs.exists(install_root):\n        raise UpgradeFail("FileNotFound")', '    if False:\n        raise UpgradeFail("FileNotFound")'),
    ('up-isdir', "upgrade.nox", '        raise UpgradeFail("IsDir")', '        raise UpgradeFail("AccessDenied")'),
    ('up-mb-cellar', "upgrade.nox", 'root.find("/Cellar/") >= 0', 'root.find("/Cellar/") > 100'),
    ('up-mb-aur', "upgrade.nox", 'root == "/usr/lib/noxc" or root.startswith("/usr/lib/noxc/")', 'root.startswith("/usr/lib/noxc")'),
    ('up-mb-snap', "upgrade.nox", 'root.find("/snap/noxc/") >= 0', 'root.find("/snap/noxc/") > 100'),
    ('up-mb-appimg', "upgrade.nox", 'root.find("/.mount_") >= 0 or ', 'False or '),
    ('up-mb-msg', "upgrade.nox", '" (noxc upgrade would overwrite files " + mb[0] + " manages)\\n"', '" (noxc upgrade would overwrite files)\\n"'),
    ('up-info', "upgrade.nox", 'r.info("Upgrading noxc to " + tag + " (" + asset.name + ")")', 'r.info("Upgrading noxc to " + tag)'),
    ('up-ok-msg', "upgrade.nox", 'clio.print_ok("upgraded to: " + tag + "\\n")', 'clio.print_ok("upgraded: " + tag + "\\n")'),
    ('up-scratch-clean', "upgrade.nox", '        remove_tree(scratch)\n        raise e\n    remove_tree(scratch)', '        raise e\n    remove_tree(scratch)'),
    ('up-env-dl', "upgrade.nox", '        if env_has("NOX_UPGRADE_DOWNLOAD_BASE"):\n            self.download_base', '        if False:\n            self.download_base'),
    # 5.6 buildscript.nox (`build.nox` çalıştırıcısı). Kalıcı eşdeğerler (eklenmedi): RESTRICTED_CAPS içeriği (statik denetim yalnız nox.build/json/strings
    # içe aktarmaya izin verdiği için yetenek yasağı gözlemlenemez; derinlemesine savunma), `-j` toplu iş sınırı (yalnız süre), GRAPH_MARKER `rfind`→`find`
    # (betik işareti kendisi basmadıkça aynı), kurulumda `set_mode(0o755)` (`nox.fs.copy` kipi korur), `debug` → `-g` (çıktı aynı), `test` → `run` (aynı çıktı).
    ('bs-imp-allow', "buildscript.nox", 'return mod == "nox.build" or mod == "nox.json" or mod == "nox.strings"', 'return mod == "nox.build" or mod == "nox.json" or mod == "nox.strings" or mod == "nox.fs"'),
    ('bs-extern', "buildscript.nox", '        if tag == 10:\n            clio.fail(path', '        if tag == 99:\n            clio.fail(path'),
    ('bs-ban-lowlevel', "buildscript.nox", 'return w == "lowlevel" or w == "wasm_call"', 'return w == "wasm_call"'),
    ('bs-fstr', "buildscript.nox", '                if is_f and is_prefix and is_ident_start(d):', '                if False and is_ident_start(d):'),
    ('bs-comment', "buildscript.nox", '        if c == 35:\n            while', '        if c == 1035:\n            while'),
    ('bs-string', "buildscript.nox", '        if c == 34 or c == 39:', '        if c == 39:'),
    ('bs-echo-stdout', "buildscript.nox", '    if at > 0:\n        nox.os.write_stdout(text[0:at])', '    if at < 0:\n        nox.os.write_stdout(text[0:at])'),
    ('bs-unknown-opt', "buildscript.nox", '        if not known:\n            avail', '        if False:\n            avail'),
    ('bs-default-step', "buildscript.nox", '        steps.append("install")', '        steps.append("test")'),
    ('bs-plan-return', "buildscript.nox", '        nox.os.write_stdout(plan_text(g, deps))\n        return', '        nox.os.write_stdout(plan_text(g, deps))'),
    ('bs-cycle', "buildscript.nox", '    if nd.state == 1:\n        bad_graph(g, "dependency cycle', '    if nd.state == 7:\n        bad_graph(g, "dependency cycle'),
    ('bs-dotdot', "buildscript.nox", '        if part == "..":', '        if part == "...":'),
    ('bs-abs', "buildscript.nox", 'bad: bool = p == "" or p.startswith("/")', 'bad: bool = p == "" or p.startswith("//")'),
    ('bs-name-slash', "buildscript.nox", 'or ch == "_" or ch == "-" or ch == "."\n        if not ok:', 'or ch == "_" or ch == "-" or ch == "." or ch == "/"\n        if not ok:'),
    ('bs-wflag-comma', "buildscript.nox", 'or ch == "-" or ch == "=" or ch == "_"\n            if not ok:', 'or ch == "-" or ch == "=" or ch == "_" or ch == ","\n            if not ok:'),
    ('bs-cflag-o2', "buildscript.nox", '"-O1", "-O2", "-O3"', '"-O1", "-O3"'),
    ('bs-liblink', "buildscript.nox", '            if k != "exe" and (len(nd.links) > 0', '            if k == "obj" and (len(nd.links) > 0'),
    ('bs-dupstep', "buildscript.nox", '                if x == nd.fields[0]:', '                if False:'),
    ('bs-approve-check', "buildscript.nox", '        if ap.get(lp.alias) != h:', '        if False:'),
    ('bs-approve-load', "buildscript.nox", '            if nox.json.object_key(v, i) == "approved":', '            if nox.json.object_key(v, i) == "approve":'),
    ('bs-approve-save', "buildscript.nox", '    if changed:\n        save_approvals(ap)', '    if False:\n        save_approvals(ap)'),
    ('bs-dep-only-csrc', "buildscript.nox", '        ok: bool = nd.kind == "csrc" or (', '        ok: bool = True or ('),
    ('bs-dep-nocache', "buildscript.nox", '        if not nox.fs.exists(d):\n            clio.fail("dependency', '        if False:\n            clio.fail("dependency'),
    ('bs-dep-provide', "buildscript.nox", '            for p in dg.provides:\n                extra.append(compile_c(r, dg, dg.nodes[p], target, has_t))', '            for p in dg.provides:\n                pass'),
    ('bs-tool-sha', "buildscript.nox", '    if actual != spec[1].lower():', '    if False:'),
    ('bs-tool-undeclared', "buildscript.nox", '"\' is not declared in nox.json (build.tools."', '"\' is not declared (build.tools."'),
    ('bs-check-restricted', "buildscript.nox", '    check_restricted(path, text, um)\n    if append', '    if append'),
    ('bs-nobuild', "buildscript.nox", '    if append != "" and not (text.startswith("def build(")', '    if False and not (text.startswith("def build(")'),
    ('bs-cfail', "buildscript.nox", '            if o.status != 0:\n                clio.fail("C compilation failed', '            if False:\n                clio.fail("C compilation failed'),
    ('bs-run-status', "buildscript.nox", '    if code != 0:\n        clio.fail(what + " failed', '    if code < 0:\n        clio.fail(what + " failed'),
    ('bs-prefix', "buildscript.nox", '            prefix = args[i + 1]', '            prefix = "nox-out"'),
    ('bs-lib-ext', "buildscript.nox", '        out = d + "/lib" + nd.fields[0] + ".a"', '        out = d + "/" + nd.fields[0]'),
    ('bs-jobs-zero', "buildscript.nox", '    if n <= 0 or n > 256:', '    if n < 0 or n > 256:'),
    ('bs-timeout-env', "buildscript.nox", 'compile.env_get("NOX_BUILD_SCRIPT_TIMEOUT_MS")', 'compile.env_get("NOX_BUILD_TIMEOUT_MS")'),
    ('bs-codegen-out', "buildscript.nox", '    dst: str = CACHE_DIR + "/gen/" + nd.fields[1]', '    dst: str = CACHE_DIR + "/gen/x" + nd.fields[1]'),
    ('bs-script-invoke', "buildscript.nox", '    for a in args:\n        if a.endswith(".nox"):\n            return False', '    for a in args:\n        if a.endswith(".no"):\n            return False'),
    # 5.7 perf: tek-kopya metin dönüşümleri (IR tamponu, yükleyici kaynak dilimi).
    ('pf-u8-text', "build.nox", '    return nox_u8list_to_str(xs)', '    return nox_u8list_to_str(xs)[0:len(xs) - 1]'),
    ('pf-sget-len', "loader.nox", 'return nox_str_from_addr(a.src + x, y - x)', 'return nox_str_from_addr(a.src + x, y - x - 1)'),
    ('pf-sget-base', "loader.nox", 'return nox_str_from_addr(a.src + x, y - x)', 'return nox_str_from_addr(a.src + x + 1, y - x)'),
]


# Aşama 5.1a-2 kapısı: CLI korpusu + `check_diff` alt kümesi (tip/sözdizimi/yükleyici fikstürleri; varsayılan, sıkı-spawn ve Android hedefi).
CHECK_SUBSET = ["tests/golden/typecheck_cases/*.nox", "tests/fixtures/parser_edge/*.nox", "tests/fixtures/ck_edge/**/*.nox", "tests/loader/**/*.nox"]
CHECK_FLAGS = ["", "--strict-spawn-shared", "--target android-arm64"]


def check_files():
    out = []
    for g in CHECK_SUBSET:
        for f in sorted(glob.glob(os.path.join(ROOT, g), recursive=True)):
            if f not in out:
                out.append(f)
    return out


def gate_env():
    # Mutant ikilisi geçici dizinde: stdlib/runtime'ı kendi konumundan değil depodan bulsun (referans `noxc` da `zig-out` kökünü kullanır).
    # Bu verilmezse her `check` satırı mutasyondan bağımsız farklanır ve kapı anlamsızlaşır (`null-baseline` bunu yakalar).
    menv = dict(os.environ)
    menv["NOX_RESOURCE_DIR"] = os.path.join(ROOT, "zig-out")
    return menv


def prepare_refs(work, files, inner_jobs):
    """Referans (`noxc`) sonuçları turda değişmez: bir kez hesaplanıp önbelleğe yazılır (her mutant yalnız kendi ikilisini koşar)."""
    env = gate_env()
    refs = {"cli": os.path.join(work, "ref-cli.pkl")}
    subprocess.run([sys.executable, os.path.join(ROOT, "scripts/cli_diff.py"), "--ref-cache", refs["cli"], "-j", str(os.cpu_count() or 4)], capture_output=True, env=env)
    for i, fl in enumerate(CHECK_FLAGS):
        refs[fl] = os.path.join(work, f"ref-check-{i}.pkl")
        subprocess.run([sys.executable, os.path.join(ROOT, "scripts/check_diff.py"), "--ref-cache", refs[fl], "--flags=" + fl, "-j", str(os.cpu_count() or 4)] + files, capture_output=True, env=env)
    return refs


# Mutasyonun dokunduğu dosyaya göre önce koşulacak korpus komutları (`cli_diff --prefer`): ölen mutant ilk farkı erken verir, kalan satırlar başlatılmaz.
PREFER = {
    "build.nox": "build,run,file", "buildopts.nox": "build,run,file", "codegen.nox": "build,run,file",
    "compile.nox": "check,build,run,file", "typecheck.nox": "check,build", "syntax_report.nox": "check,build",
    "fetch.nox": "install,add,check", "project.nox": "add,delete,uninstall,check", "progress.nox": "check",
    "pkg.nox": "install,refresh,search,add,delete,fetch,update,uninstall,list,cache",
    "sign.nox": "sign,publish,login,logout,whoami,sbom",
    "upgrade.nox": "upgrade", "buildscript.nox": "build,run",
    "tools.nox": "explain,fmt,init,test", "clio.nox": "test,build", "hostabi.nox": "expand,build",
}


def run_mutant(m, work, files, refs, inner_jobs):
    if len(m) == 3:
        name, old, new = m
        fname = "driver.nox"
    else:
        name, fname, old, new = m
    src = open(os.path.join(ROOT, "selfhost", fname), encoding="utf-8").read()
    n = src.count(old)
    if name == "null-baseline":
        n = 1
    if n != 1:
        return name, "HATA", f"eski metin {fname} içinde {n} kez geçiyor (tam 1 olmalı)"
    d = os.path.join(work, name)
    shutil.copytree(os.path.join(ROOT, "selfhost"), d, ignore=shutil.ignore_patterns("spike", "tests", "*.in"))
    try:
        with open(os.path.join(d, fname), "w", encoding="utf-8") as f:
            f.write(src.replace(old, new))
        exe = os.path.join(d, "noxc-nox")
        # Kapı yalnız davranışa bakar: `-O0` (`clang -O2` derleme süresinin ~%70'i; `cg_mutate` ile aynı ilke).
        benv = dict(os.environ)
        benv["NOX_CLANG_EXTRA"] = "-O0"
        b = subprocess.run([STAGE0, "build", "-o", exe, "driver.nox"], cwd=d, capture_output=True, text=True, env=benv)
        if b.returncode != 0:
            return name, "HATA", "derlenemedi: " + ((b.stdout + b.stderr).strip().splitlines() or ["?"])[-1]
        env = gate_env()
        r = subprocess.run([sys.executable, os.path.join(ROOT, "scripts/cli_diff.py"), "--new", exe, "--fail-fast", "--ref-cache", refs["cli"], "-j", str(inner_jobs), "--prefer", PREFER.get(fname, "")], capture_output=True, text=True, env=env)
        if r.returncode != 0:
            return name, "öldü", "cli_diff: " + (r.stdout.strip().splitlines() or [""])[0]
        for fl in CHECK_FLAGS:
            c = subprocess.run([sys.executable, os.path.join(ROOT, "scripts/check_diff.py"), "--nox", exe, "--fail-fast", "--ref-cache", refs[fl], "-j", str(inner_jobs), "--flags=" + fl] + files, capture_output=True, text=True, env=env)
            if c.returncode != 0:
                return name, "öldü", f"check_diff {fl!r}: " + (c.stdout.strip().splitlines() or [""])[0]
        return name, "HAYATTA", "cli_diff + check_diff geçti"
    finally:
        shutil.rmtree(d, ignore_errors=True)


def default_jobs():
    # Her mutant tüm selfhost'u derler (~1 çekirdek, ~2-3 GB tepe): çekirdek VE bellek sınırı (16 GB'ta 4-5; fazlası takasa düşer, tur uzar).
    try:
        mem_gb = os.sysconf("SC_PAGE_SIZE") * os.sysconf("SC_PHYS_PAGES") / 2**30
    except (ValueError, OSError):
        mem_gb = 8
    return max(1, min((os.cpu_count() or 2) - 2, int(mem_gb // 3)))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--only", default="")
    ap.add_argument("--null", action="store_true", help="yalnız etkisiz mutant (taban) denetimi de koşsun")
    ap.add_argument("-j", type=int, default=default_jobs(), help="aynı anda derlenen/denetlenen mutant sayısı")
    ap.add_argument("--inner-jobs", type=int, default=2, help="mutant başına kapı paralelliği")
    a = ap.parse_args()
    if not os.path.exists(BUILD_INFO):
        print("VERDICT: FAIL (selfhost/build_info.nox yok; önce `zig build nightly`)")
        return 1
    sel = [m for m in MUTANTS if not a.only or m[0] in a.only.split(",")]
    if a.null or not a.only:
        # Etkisiz mutant: kapı ancak değişmemiş kopya 0 farkla geçiyorsa anlamlıdır.
        sel = [("null-baseline", "driver.nox", "import clio\n", "import clio\n")] + sel
    work = tempfile.mkdtemp(prefix="nox-climut-")
    bad = 0
    try:
        with concurrent.futures.ThreadPoolExecutor(max_workers=a.j) as ex:
            files = check_files()
            t0 = time.time()
            refs = prepare_refs(work, files, a.inner_jobs)
            print(f"referans önbellekleri hazır ({time.time() - t0:.1f} sn)", flush=True)
            for name, status, info in ex.map(lambda m: run_mutant(m, work, files, refs, a.inner_jobs), sel):
                print(f"{status:8} {name}: {info}", flush=True)
                if name == "null-baseline":
                    if status != "HAYATTA":
                        bad += 1
                        print("    TABAN HATASI: değişmemiş kopya kapıdan geçmiyor; sonuçlar anlamsız")
                elif status != "öldü":
                    bad += 1
    finally:
        shutil.rmtree(work, ignore_errors=True)
    print(f"VERDICT: {'PASS' if bad == 0 else 'FAIL'} ({len(sel)} mutant, {len(sel) - bad} öldü, {bad} hayatta/hata)")
    return 0 if bad == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
