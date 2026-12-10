const std = @import("std");
const builtin = @import("builtin");

/// Faz R.4 (bkz. docs/uretim-hazirlik-analizi.md): `build.zig.zon`nin
/// `minimum_zig_version`i Zig'in KENDİ araç zincirinin uyguladığı bir
/// TABANDIR (daha ESKİ bir derleyiciyi REDDEDER) — ama DAHA YENİ bir
/// derleyiciyi ASLA reddetmez. Zig HENÜZ 1.0 ÖNCESİ olduğundan (sık sık
/// KIRICI değişiklikler), "en az bu sürüm" TEK BAŞINA yeterli bir
/// tekrarlanabilirlik garantisi DEĞİLDİR — bu proje TAM OLARAK bu sürümle
/// geliştirilip doğrulanmıştır (bkz. `.github/workflows/ci.yml`nin AYNI
/// `version: "0.16.0"` PİNİ). Bu sabit, GERÇEK derleyici sürümüyle
/// (`builtin.zig_version`) AŞAĞIDA KARŞILAŞTIRILIR — EŞLEŞMEZSE (daha ESKİ
/// YA DA daha YENİ FARK ETMEZ) net bir UYARI basılır (KOŞULSUZ bir
/// `@compileError` DEĞİL — bir sonraki Zig sürümüne GEÇİŞ SIRASINDA
/// projenin build.zig.zon'daki `minimum_zig_version`i GÜNCELLEMEDEN bu
/// sabiti de GÜNCELLEMESİ gerektiğini HATIRLATAN, ama geliştiriciyi
/// TAMAMEN ENGELLEMEYEN bir denetim — sert bir hata DEĞİL, ÇÜNKÜ yama
/// sürümleri (ör. 0.16.1) çoğunlukla GERİYE UYUMLUDUR).
const EXPECTED_ZIG_VERSION = std.SemanticVersion{ .major = 0, .minor = 16, .patch = 0 };

fn pathFromRootCompat(b: *std.Build, path: []const u8) []const u8 {
    if (comptime @hasDecl(std.Build, "pathFromRoot")) {
        return b.pathFromRoot(path);
    }
    return path;
}

/// Faz HH.4 (bkz. nox-teknik-spesifikasyon.md, "build artifact izolasyonu"):
/// `-Doptimize` moduna göre dosya-sistemi-güvenli bir etiket — `zig-out/
/// <slug>/` altında HER modun KENDİ, izole kaynak-kökünü adlandırmak İçİn
/// (bkz. `pub fn build`in `install_*_tagged` adımları).
/// Windows CI'de `-Dwin-test-timeout=N` verilmişse test ikilisini
/// `tests/support/win_test_timeout.zig` ile çalıştırır. Koşucu her testin
/// adını basar ve `N` saniye dolunca `TIMEOUT: <ad>` ile çıkar. Seçenek
/// yoksa ya da hedef Windows değilse Zig'in kendi koşucusu durur.
fn addTimedTestRun(
    b: *std.Build,
    exe: *std.Build.Step.Compile,
    timeout_s: u64,
) *std.Build.Step.Run {
    const arm = timeout_s != 0 and exe.rootModuleTarget().os.tag == .windows;
    if (arm) {
        exe.test_runner = .{
            .path = b.path("tests/support/win_test_timeout.zig"),
            .mode = .simple,
        };
    }
    const run = b.addRunArtifact(exe);
    if (arm) {
        run.expectExitCode(0);
        run.setEnvironmentVariable("NOX_WIN_TEST_TIMEOUT_SEC", b.fmt("{d}", .{timeout_s}));
    }
    return run;
}

fn optimizeModeSlug(mode: std.builtin.OptimizeMode) []const u8 {
    return switch (mode) {
        .Debug => "debug",
        .ReleaseSafe => "release-safe",
        .ReleaseFast => "release-fast",
        .ReleaseSmall => "release-small",
    };
}

/// v2.0 madde 8 (bkz. plan dosyası §2): `noxrt_freestanding`/`noxrt_kernel`in
/// ZATEN KANITLANMIŞ şablonu (`b.resolveTargetQuery` + KENDİ `swap_asm`
/// derlemesi + `bundle_compiler_rt`) — HOST mimarisinden BAĞIMSIZ, SABİT
/// bir mimari İçİn `runtime/lib_freestanding.zig` kökünden bir runtime
/// nesnesi zinciri kurar. TEK bir yerde toplanır (`--target` bayrağının
/// desteklediği HER freestanding mimarisi İçİn NEREDEYSE-özdeş bloğun
/// TEKRARINI önlemek İçİn — 2 çağrı sitesi, kod tekrarı YOK).
fn addFreestandingRuntimeChain(
    b: *std.Build,
    optimize: std.builtin.OptimizeMode,
    arch: std.Target.Cpu.Arch,
    root_file: []const u8,
    install_name: []const u8,
) *std.Build.Step.Compile {
    const fs_target = b.resolveTargetQuery(.{ .cpu_arch = arch, .os_tag = .freestanding, .abi = .none });
    const abi_layout_mod = b.createModule(.{
        .root_source_file = b.path("shared/abi_layout.zig"),
        .target = fs_target,
        .optimize = optimize,
    });
    const diag_sink_mod = b.createModule(.{
        .root_source_file = b.path("runtime/errors/diag_sink.zig"),
        .imports = &.{.{ .name = "test_tuning", .module = tuningModule(b) }},
        .target = fs_target,
        .optimize = optimize,
    });
    const mod = b.createModule(.{
        .root_source_file = b.path(root_file),
        .target = fs_target,
        .optimize = optimize,
        .link_libc = false,
        // riscv64 `virt` RAM 0x80000000'dadır: medlow (±2 GiB) kod modeli o adrese erişemez.
        .code_model = if (arch == .riscv64) .medium else .default,
        .imports = &.{
            .{ .name = "abi_layout", .module = abi_layout_mod },
            .{ .name = "diag_sink", .module = diag_sink_mod },
        },
    });
    const swap_src: []const u8 = switch (arch) {
        .aarch64 => "runtime/async_rt/swap_aarch64.S",
        .x86_64 => "runtime/async_rt/swap_x86_64.S",
        .riscv64 => "runtime/async_rt/swap_riscv64.S",
        else => @panic("addFreestandingRuntimeChain: desteklenmeyen mimari"),
    };
    const swap_o_path = b.fmt("runtime/async_rt/swap_{s}_{s}.o", .{ @tagName(arch), install_name });
    const compile_swap = b.addSystemCommand(&.{
        b.graph.zig_exe, "cc",
        "-target",       b.fmt("{s}-freestanding-none", .{@tagName(arch)}),
        "-c",            "-o",
        swap_o_path,     swap_src,
    });
    mod.addObjectFile(b.path(swap_o_path));
    const obj = b.addObject(.{ .name = install_name, .root_module = mod });
    // `noxrt_freestanding`/`noxrt_kernel`in AYNI, ÖLÇÜLMÜŞ gerekçesi —
    // `b.addObject`nin (`.kind == .obj`) ürettiği nesne dosyaları İçİn
    // `bundle_compiler_rt`in VARSAYILANI `false`dır.
    obj.bundle_compiler_rt = true;
    // v2.0 madde 8: BU turda GERÇEK bir derlemeyle ÖLÇÜLEREK bulundu —
    // `lib_freestanding.zig`nin `printfReal`i (`x86_64`in `VaList`ı/
    // `@cVaStart`ı İçİn, `builtin.cpu.arch == .x86_64` İKEN AKTİF) Zig'in
    // SELF-HOSTED x86_64 backend'inin (VARSAYILAN, `-fllvm` OLMADAN)
    // "auto does not support var args" İLE REDDETTİĞİ bir varargs
    // fonksiyonu — `noxrt_kernel`in `lidt`-özgü `use_llvm` gerekçesinden
    // FARKLI AMA AYNI çözüm: LLVM backend'i varargs'ı DOĞRU işliyor.
    if (arch == .x86_64) obj.use_llvm = true;
    obj.step.dependOn(&compile_swap.step);
    const install = b.addInstallFile(obj.getEmittedBin(), b.fmt("lib/{s}.o", .{install_name}));
    b.getInstallStep().dependOn(&install.step);
    return obj;
}

/// v2.1.63: `nox.gzip` macOS ve Linux hedeflerinde libdeflate (MIT, `third_party/libdeflate`) kullanır: sıkıştırma ve açma Zig `std.compress.flate`ten ~2-3x hızlıdır.
/// WebAssembly, mobil, çıplak çekirdek ve WINDOWS hedeflerinde bağlanmaz (kaynakta `gzip.zig`nin `use_libdeflate` koşuluyla aynı; COFF tek nesneye birden çok nesne gömemez, swap asm'in ayrı
/// gönderilmesiyle aynı sınır); `zig cc` ile C olarak çalışma zamanı modülüne derlenir.
/// UR-015 (v2.2.117): `--host-abi` bellek yetersizliği bariyeri (`runtime/c_glue/host_guard.c`; `runtime/host.zig` ondan `nox_host_guarded`/`nox_host_oom_longjmp`
/// alır). `runtime/lib.zig` kökünü kullanan her çalışma zamanı modülüne eklenir. Windows'ta EKLENMEZ: COFF `build-obj` C kaynağı varken Zig kodunu
/// atar (Faz LL.6); orada aynı kod `swap_x86_64.S`in `_WIN32` bölümünde (ayrı fiber nesnesi `swap_asm.o`) taşınır.
fn addHostGuard(b: *std.Build, mod: *std.Build.Module, os_tag: std.Target.Os.Tag) void {
    if (os_tag == .windows) return;
    mod.addCSourceFile(.{ .file = b.path("runtime/c_glue/host_guard.c"), .flags = &.{ "-O2", "-fno-sanitize=undefined", "-fno-stack-protector" } });
}

fn addLibdeflate(b: *std.Build, mod: *std.Build.Module, arch: std.Target.Cpu.Arch, os_tag: std.Target.Os.Tag) void {
    if (os_tag != .macos and os_tag != .linux) return;
    mod.addIncludePath(b.path("third_party/libdeflate"));
    mod.addIncludePath(b.path("third_party/libdeflate/lib"));
    const common = [_][]const u8{ "lib/adler32.c", "lib/crc32.c", "lib/deflate_compress.c", "lib/deflate_decompress.c", "lib/gzip_compress.c", "lib/gzip_decompress.c", "lib/utils.c" };
    // v2.1.114: bazı CI koşucu CPU'larında (AVX-512 var, evex512 yok) Zig'in clang'ı `adler32` AVX-512 VNNI varyantlarını derleyemiyor ("requires target feature 'evex512'", rastgele
    // kırmızı CI). libdeflate'in resmi kaçış makrosu o iki AVX-512 varyantını çıkarır; AVX2/AVX-VNNI/PCLMUL yolları kalır, kaynak dosyalarına dokunulmaz.
    const flags = [_][]const u8{ "-O3", "-DNDEBUG", "-fno-sanitize=undefined", "-fno-strict-aliasing", "-DLIBDEFLATE_ASSEMBLER_DOES_NOT_SUPPORT_AVX512VNNI", "-DLIBDEFLATE_ASSEMBLER_DOES_NOT_SUPPORT_VPCLMULQDQ" };
    mod.addCSourceFiles(.{ .root = b.path("third_party/libdeflate"), .files = &common, .flags = &flags });
    const arch_file: ?[]const u8 = switch (arch) {
        .x86_64, .x86 => "lib/x86/cpu_features.c",
        .aarch64, .arm => "lib/arm/cpu_features.c",
        else => null,
    };
    if (arch_file) |f| mod.addCSourceFiles(.{ .root = b.path("third_party/libdeflate"), .files = &.{f}, .flags = &flags });
}

/// 2.2 aşama 8: gömülü C kütüphaneleri (zstd, lz4, xxHash, yyjson, PCRE2, brotli açıcı) — `noxclibs-<hedef>.a` ADLI, ayrı bir statik arşiv. `noxrt.o`ya GÖMÜLMEZ: derleyici
/// (`compiler/main.zig`) arşivi yalnızca programın modülleri `from "zig-out/lib/noxclibs.a"` bildiriyorsa bağlar (kullanılmayan program büyümez) ve linker yalnızca başvurulan
/// üyeleri alır. Böylece macOS, Linux VE Windows (COFF'un `noxrt.o`ya çok sayıda C nesnesi gömememesi sınırı arşivi etkilemez) aynı modül yüzeyine sahiptir.
/// Her `.c` dosyası `zig cc -c` ile ayrı derlenir, `zig ar` (llvm-ar) ile arşivlenir: Zig'in kendi arşiv yazıcısı Mach-O üyelerini 8 bayta hizalamaz ve Apple `ld` reddeder.
fn addClibsArchive(b: *std.Build, arch: std.Target.Cpu.Arch, os_tag: std.Target.Os.Tag, abi: std.Target.Abi, install_name: []const u8) void {
    const tgt = b.resolveTargetQuery(.{ .cpu_arch = arch, .os_tag = os_tag, .abi = abi });
    const triple = tgt.result.zigTriple(b.allocator) catch @panic("OOM");
    const Src = struct { dir: []const u8, file: []const u8, flags: []const []const u8 };
    const common = [_][]const u8{ "-O3", "-DNDEBUG", "-fno-sanitize=undefined", "-fno-strict-aliasing" };
    const zstd_flags = common ++ [_][]const u8{ "-DZSTD_DISABLE_ASM=1", "-Ithird_party/zstd/lib", "-Ithird_party/zstd/lib/common" };
    const lz4_flags = common ++ [_][]const u8{ "-Ithird_party/lz4", "-DXXH_NAMESPACE=LZ4_", "-Iruntime/c_glue" }; // lz4'ün paketli xxhash'i ayrı ad alanında
    const xxh_flags = common ++ [_][]const u8{ "-Ithird_party/xxhash", "-Iruntime/c_glue" };
    const yy_flags = common ++ [_][]const u8{ "-Ithird_party/yyjson", "-Iruntime/c_glue" };
    // PCRE2 8-bit + JIT (sljit) + Unicode; `config.h` yapılandırılmamış (generic) sürümdür, özellikler -D ile açılır.
    const pcre_flags = common ++ [_][]const u8{ "-DHAVE_CONFIG_H", "-DPCRE2_CODE_UNIT_WIDTH=8", "-DSUPPORT_PCRE2_8", "-DSUPPORT_UNICODE", "-DSUPPORT_JIT", "-DPCRE2_STATIC", "-Ithird_party/pcre2/src", "-Ithird_party/pcre2/deps/sljit" };
    const pcre_glue_flags = common ++ [_][]const u8{ "-DPCRE2_STATIC", "-Ithird_party/pcre2/src", "-Iruntime/c_glue" };
    const pcre_files = [_][]const u8{
        "pcre2_auto_possess.c", "pcre2_chartables.c", "pcre2_chkdint.c",   "pcre2_compile.c", "pcre2_compile_cgroup.c", "pcre2_compile_class.c", "pcre2_config.c",     "pcre2_context.c",
        "pcre2_convert.c",      "pcre2_dfa_match.c",  "pcre2_error.c",     "pcre2_extuni.c",  "pcre2_find_bracket.c",   "pcre2_jit_compile.c",   "pcre2_maketables.c", "pcre2_match.c",
        "pcre2_match_data.c",   "pcre2_match_next.c", "pcre2_newline.c",   "pcre2_ord2utf.c", "pcre2_pattern_info.c",   "pcre2_script_run.c",    "pcre2_serialize.c",  "pcre2_string_utils.c",
        "pcre2_study.c",        "pcre2_substitute.c", "pcre2_substring.c", "pcre2_tables.c",  "pcre2_ucd.c",            "pcre2_valid_utf.c",     "pcre2_xclass.c",
    };
    const brotli_flags = common ++ [_][]const u8{ "-Ithird_party/brotli/c/include", "-Iruntime/c_glue" };
    const zstd_glue_flags = common ++ [_][]const u8{ "-Ithird_party/zstd/lib", "-Iruntime/c_glue" };
    const zstd_files = [_][]const u8{
        "lib/common/debug.c",                      "lib/common/entropy_common.c",      "lib/common/error_private.c",             "lib/common/fse_decompress.c",
        "lib/common/xxhash.c",                     "lib/common/zstd_common.c",         "lib/compress/fse_compress.c",            "lib/compress/hist.c",
        "lib/compress/huf_compress.c",             "lib/compress/zstd_compress.c",     "lib/compress/zstd_compress_literals.c",  "lib/compress/zstd_compress_sequences.c",
        "lib/compress/zstd_compress_superblock.c", "lib/compress/zstd_double_fast.c",  "lib/compress/zstd_fast.c",               "lib/compress/zstd_lazy.c",
        "lib/compress/zstd_ldm.c",                 "lib/compress/zstd_opt.c",          "lib/compress/zstd_preSplit.c",           "lib/decompress/huf_decompress.c",
        "lib/decompress/zstd_ddict.c",             "lib/decompress/zstd_decompress.c", "lib/decompress/zstd_decompress_block.c",
    };
    var srcs: std.ArrayListUnmanaged(Src) = .empty;
    for (zstd_files) |f| srcs.append(b.allocator, .{ .dir = "third_party/zstd", .file = f, .flags = &zstd_flags }) catch @panic("OOM");
    for ([_][]const u8{ "lz4.c", "lz4hc.c", "lz4frame.c", "xxhash.c" }) |f| srcs.append(b.allocator, .{ .dir = "third_party/lz4", .file = f, .flags = &lz4_flags }) catch @panic("OOM");
    srcs.append(b.allocator, .{ .dir = "third_party/xxhash", .file = "xxhash.c", .flags = &xxh_flags }) catch @panic("OOM");
    srcs.append(b.allocator, .{ .dir = "runtime/c_glue", .file = "lz4_glue.c", .flags = &lz4_flags }) catch @panic("OOM");
    srcs.append(b.allocator, .{ .dir = "runtime/c_glue", .file = "zstd_glue.c", .flags = &zstd_glue_flags }) catch @panic("OOM");
    srcs.append(b.allocator, .{ .dir = "runtime/c_glue", .file = "xxh_glue.c", .flags = &xxh_flags }) catch @panic("OOM");
    for (pcre_files) |f| srcs.append(b.allocator, .{ .dir = "third_party/pcre2/src", .file = f, .flags = &pcre_flags }) catch @panic("OOM");
    srcs.append(b.allocator, .{ .dir = "runtime/c_glue", .file = "pcre2_glue.c", .flags = &pcre_glue_flags }) catch @panic("OOM");
    for ([_][]const u8{ "common/constants.c", "common/context.c", "common/dictionary.c", "common/platform.c", "common/shared_dictionary.c", "common/transform.c", "dec/bit_reader.c", "dec/decode.c", "dec/huffman.c", "dec/prefix.c", "dec/state.c", "dec/static_init.c" }) |f| srcs.append(b.allocator, .{ .dir = "third_party/brotli/c", .file = f, .flags = &brotli_flags }) catch @panic("OOM");
    srcs.append(b.allocator, .{ .dir = "runtime/c_glue", .file = "brotli_glue.c", .flags = &brotli_flags }) catch @panic("OOM");
    srcs.append(b.allocator, .{ .dir = "third_party/yyjson", .file = "yyjson.c", .flags = &yy_flags }) catch @panic("OOM");
    srcs.append(b.allocator, .{ .dir = "runtime/c_glue", .file = "yyjson_glue.c", .flags = &yy_flags }) catch @panic("OOM");

    const ar = b.addSystemCommand(&.{ b.graph.zig_exe, "ar", "rcs" });
    const out_a = ar.addOutputFileArg(b.fmt("{s}.a", .{install_name}));
    for (srcs.items, 0..) |src, idx| {
        const cc = b.addSystemCommand(&.{ b.graph.zig_exe, "cc", "-target", triple });
        cc.addArgs(src.flags);
        if (os_tag != .windows) cc.addArg("-fPIC"); // UR-001 (NoxPy): paylaşılan kütüphane bağlanabilsin
        cc.addArg("-c");
        cc.addFileArg(b.path(b.fmt("{s}/{s}", .{ src.dir, src.file })));
        cc.addArg("-o");
        // Aynı dosya adı (xxhash.c, ...) farklı dizinlerde olabilir: indeksle benzersiz nesne adı.
        const obj = cc.addOutputFileArg(b.fmt("{d}_{s}.o", .{ idx, std.fs.path.basename(src.file) }));
        ar.addFileArg(obj);
    }
    const install = b.addInstallFile(out_a, b.fmt("lib/{s}.a", .{install_name}));
    b.getInstallStep().dependOn(&install.step);
}

/// v2.0 madde 8: `addFreestandingRuntimeChain`in hosted karşılığı — SABİT
/// bir (mimari, OS) çifti İçİn `runtime/lib.zig` kökünden bir runtime
/// nesnesi zinciri kurar. Windows hedefi KENDİ çapraz-derlenmiş `swap_
/// asm`ını da üretir (Faz LL.6'nın COFF-özgü `build-obj` hatası —
/// `compiler/main.zig`nin bağlama adımına AYRI bir girdi olarak verilir,
/// `noxrt.o`nun İÇİNE GÖMÜLMEZ, bkz. `swap_asm_path`ın belge notu).
fn addHostedRuntimeChain(
    b: *std.Build,
    optimize: std.builtin.OptimizeMode,
    arch: std.Target.Cpu.Arch,
    os_tag: std.Target.Os.Tag,
    abi: std.Target.Abi,
    install_name: []const u8,
) struct { obj: *std.Build.Step.Compile, swap_asm_o_path: ?[]const u8 } {
    // `noxrt-<hedef>` → `noxclibs-<hedef>.a` (derleyici arşivi `compiler/main.zig`de bu adla arar).
    if (std.mem.startsWith(u8, install_name, "noxrt-")) addClibsArchive(b, arch, os_tag, abi, b.fmt("noxclibs-{s}", .{install_name["noxrt-".len..]}));
    const os_target = b.resolveTargetQuery(.{ .cpu_arch = arch, .os_tag = os_tag, .abi = abi });
    const abi_layout_mod = b.createModule(.{
        .root_source_file = b.path("shared/abi_layout.zig"),
        .target = os_target,
        .optimize = optimize,
    });
    const diag_sink_mod = b.createModule(.{
        .root_source_file = b.path("runtime/errors/diag_sink.zig"),
        .imports = &.{.{ .name = "test_tuning", .module = tuningModule(b) }},
        .target = os_target,
        .optimize = optimize,
    });
    const wasm_bridge_mod = b.createModule(.{
        .root_source_file = b.path("runtime/wasm_bridge/lib.zig"),
        .target = os_target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{},
    });
    const mod = b.createModule(.{
        .root_source_file = b.path("runtime/lib.zig"),
        .target = os_target,
        .optimize = optimize,
        .pic = if (os_tag == .windows) null else true, // UR-001 (NoxPy): `noxc build --emit-shared-lib` ELF'te yalnız PIC nesneleri bağlayabilir
        .strip = if (optimize == .Debug or os_tag == .windows) null else true, // 2.2 aşama 9 (bkz. native `noxrt_mod`; Windows'ta strip .pdata'yı da atar ve ölçümde boyutu küçültmedi)
        .link_libc = true,
        .imports = &.{
            .{ .name = "wasm_bridge", .module = wasm_bridge_mod },
            .{ .name = "abi_layout", .module = abi_layout_mod },
            .{ .name = "diag_sink", .module = diag_sink_mod },
        },
    });
    addLibdeflate(b, mod, arch, os_tag);
    addHostGuard(b, mod, os_tag);
    // 2.2 aşama 9: işlev/veri başına bölüm (bağlayıcı `--gc-sections`/`-dead_strip` kullanılmayan çalışma zamanı parçalarını atabilsin). COFF'ta bir nesne 32767 bölümü aşarsa GNU ld
    // bölüm numaralarını yanlış çözer: Debug nesnesi ~42 bin bölüm üretir (bölümlenmez), ReleaseFast ~12 bin (ölçüldü) ve güvenli aralıkta.
    const split_sections = os_tag != .windows or optimize != .Debug;
    const swap_src: []const u8 = switch (arch) {
        .aarch64 => "runtime/async_rt/swap_aarch64.S",
        .x86_64 => "runtime/async_rt/swap_x86_64.S",
        .riscv64 => "runtime/async_rt/swap_riscv64.S",
        else => @panic("addHostedRuntimeChain: desteklenmeyen mimari"),
    };
    // Faz LL.6'nın AYNI kural: Windows (COFF) hedefinde `swap_asm.o`
    // `noxrt.o`nun İÇİNE GÖMÜLMEZ, AYRI bir dosya olarak kurulur.
    if (os_tag != .windows) {
        const swap_o_path = b.fmt("runtime/async_rt/swap_{s}_{s}.o", .{ @tagName(arch), install_name });
        const compile_swap = b.addSystemCommand(&.{
            b.graph.zig_exe, "cc",
            "-target",       b.fmt("{s}-{s}-{s}", .{ @tagName(arch), @tagName(os_tag), @tagName(abi) }),
            "-c",            "-o",
            swap_o_path,     swap_src,
        });
        mod.addObjectFile(b.path(swap_o_path));
        const obj_pre = b.addObject(.{ .name = install_name, .root_module = mod });
        obj_pre.link_function_sections = split_sections;
        obj_pre.link_data_sections = split_sections;
        obj_pre.step.dependOn(&compile_swap.step);
        const install = b.addInstallFile(obj_pre.getEmittedBin(), b.fmt("lib/{s}.o", .{install_name}));
        b.getInstallStep().dependOn(&install.step);
        return .{ .obj = obj_pre, .swap_asm_o_path = null };
    } else {
        const swap_o_path = b.fmt("runtime/async_rt/swap_{s}_{s}.o", .{ @tagName(arch), install_name });
        const compile_swap = b.addSystemCommand(&.{
            b.graph.zig_exe, "cc",
            "-target",       b.fmt("{s}-{s}-{s}", .{ @tagName(arch), @tagName(os_tag), @tagName(abi) }),
            "-c",            "-o",
            swap_o_path,     swap_src,
        });
        const obj = b.addObject(.{ .name = install_name, .root_module = mod });
        obj.step.dependOn(&compile_swap.step);
        obj.link_function_sections = split_sections;
        obj.link_data_sections = split_sections;
        const install = b.addInstallFile(obj.getEmittedBin(), b.fmt("lib/{s}.o", .{install_name}));
        b.getInstallStep().dependOn(&install.step);
        const install_swap = b.addInstallFile(b.path(swap_o_path), b.fmt("lib/swap_asm-{s}.o", .{install_name}));
        install_swap.step.dependOn(&compile_swap.step);
        b.getInstallStep().dependOn(&install_swap.step);
        addWindowsSelfContainedLib(b, os_target, optimize, obj, b.fmt("lib/{s}.lib", .{install_name}));
        return .{ .obj = obj, .swap_asm_o_path = b.fmt("lib/swap_asm-{s}.o", .{install_name}) };
    }
}

/// UR-017 (NoxPy, v2.2.116): Windows için kendi kendine yeten çalışma zamanı arşivi (`noxrt.lib`): runtime nesnesi + fiber bağlamı (`nox_swap_context`) + Zig
/// compiler-rt. MSVC `link` / `lld-link` `--host-abi --emit-obj` nesnelerini (CPython `.pyd`) yalnızca bu arşiv ve sistem kütüphaneleriyle bağlayabilir
/// (`ntdll`/`ws2_32`/`crypt32`/`advapi32` fiber üyesindeki `.drectve` yönergesiyle, bkz. `runtime/async_rt/swap_x86_64_winlib.S`). `noxrt.o` + `swap_asm.o`
/// ayrı dosyaları aynen kurulmaya devam eder (`noxc`nin kendi `zig cc` bağlama yolu değişmez). Yalnız x86-64.
fn addWindowsSelfContainedLib(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, obj: *std.Build.Step.Compile, install_rel: []const u8) void {
    if (target.result.cpu.arch != .x86_64) return;
    const triple = target.result.zigTriple(b.allocator) catch @panic("OOM");
    const swap_cc = b.addSystemCommand(&.{ b.graph.zig_exe, "cc", "-target", triple, "-c" });
    swap_cc.addFileArg(b.path("runtime/async_rt/swap_x86_64_winlib.S"));
    swap_cc.addArg("-o");
    const swap_o = swap_cc.addOutputFileArg("swap_winlib.o");
    const crt_mod = b.createModule(.{ .root_source_file = b.path("runtime/win_host_crt.zig"), .target = target, .optimize = optimize });
    const crt = b.addLibrary(.{ .name = "noxrt-compiler-rt", .linkage = .static, .root_module = crt_mod });
    crt.bundle_compiler_rt = true;
    // `qcsL`: üyeleri ekle, dizin yaz, `L` ile compiler-rt arşivinin üyelerini düzleştir.
    const ar = b.addSystemCommand(&.{ b.graph.zig_exe, "ar", "qcsL" });
    const out = ar.addOutputFileArg("noxrt.lib");
    ar.addFileArg(obj.getEmittedBin());
    ar.addFileArg(swap_o);
    ar.addFileArg(crt.getEmittedBin());
    const install = b.addInstallFile(out, install_rel);
    b.getInstallStep().dependOn(&install.step);
}

/// Mobil hosted runtime. Masaüstü `zig build` bu nesnelere bağlı değildir;
/// `zig build mobile-rt` dört üçlüyü de üretir ve SDK/libc hatasını yutmaz.
/// v2.0.76 (Faz 10, WASM): `noxrt-wasm32-wasi.o` — LLVM backend'in `wasm32-wasi` hedefi için çalışma zamanı. Kök `runtime/lib_wasm.zig`
/// (OS iş parçacığı / soket / dlopen / fiber yığın değiştirme İÇERMEZ; async, aynı yığında yuvalanmış bir benzetimle çalışır).
fn addWasmRuntimeChain(b: *std.Build, optimize: std.builtin.OptimizeMode, root: []const u8, install_name: []const u8, freestanding: bool, asyncify: bool, threads: bool) *std.Build.Step {
    return addWasmRuntimeChainTo(b, optimize, root, install_name, freestanding, asyncify, threads, "lib");
}

/// `addWasmRuntimeChain`in kurulum dizini (`<prefix>/<lib_dir>/`) seçilebilen hâli. Regresyon testi (v2.0.171) ReleaseFast çalışma zamanı nesnelerini `zig build test` Debug iken
/// bile ayrı bir kökte (`wasm-rt-fast/lib`) kurar; böylece `-Doptimize=ReleaseFast`e özgü bir WASM miscompile/yığın hatası yalnızca CI'daki ReleaseFast adımında değil her koşuda görünür.
fn addWasmRuntimeChainTo(b: *std.Build, optimize: std.builtin.OptimizeMode, root: []const u8, install_name: []const u8, freestanding: bool, asyncify: bool, threads: bool, lib_dir: []const u8) *std.Build.Step {
    // `threads` (ADR-015): paylaşımlı bellek + atomikler; aksi halde tek iş parçacıklı.
    const thread_features = std.Target.wasm.featureSet(&.{ .atomics, .bulk_memory });
    const no_features = std.Target.Cpu.Feature.Set.empty;
    const os_target = if (freestanding)
        b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .freestanding, .abi = .none, .cpu_features_add = if (threads) thread_features else no_features })
    else
        b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .wasi, .abi = .musl, .cpu_features_add = if (threads) thread_features else no_features });
    const abi_layout_mod = b.createModule(.{
        .root_source_file = b.path("shared/abi_layout.zig"),
        .target = os_target,
        .optimize = optimize,
    });
    const diag_sink_mod = b.createModule(.{
        .root_source_file = b.path("runtime/errors/diag_sink.zig"),
        .imports = &.{.{ .name = "test_tuning", .module = tuningModule(b) }},
        .target = os_target,
        .optimize = optimize,
    });
    const wasm_options = b.addOptions();
    wasm_options.addOption(bool, "asyncify", asyncify);
    wasm_options.addOption(bool, "threads", threads);
    const mod = b.createModule(.{
        .root_source_file = b.path(root),
        .target = os_target,
        .optimize = optimize,
        .link_libc = !freestanding,
        .single_threaded = !threads,
        .imports = &.{
            .{ .name = "abi_layout", .module = abi_layout_mod },
            .{ .name = "diag_sink", .module = diag_sink_mod },
            .{ .name = "wasm_options", .module = wasm_options.createModule() },
        },
    });
    // v2.0.146 (spec §3.348): SQLite amalgamation'ı WASM çalışma zamanı nesnesine derlenip bağlanır (dlopen yok). Kullanılmayan işlevler wasm-ld GC ile atılır, yani
    // `nox.sqlite` kullanmayan programlar büyümez. C kodu her zaman wasi başlıklarıyla derlenir (freestanding hedefin libc başlığı yoktur; semboller çalışma zamanından
    // gelir, `runtime/wasm_libc_sqlite.zig`).
    const sqlite_target = b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .wasi, .abi = .musl, .cpu_features_add = if (threads) thread_features else no_features });
    const sqlite_mod = b.createModule(.{
        .target = sqlite_target,
        .optimize = .ReleaseSmall,
        .link_libc = true,
        .single_threaded = !threads,
    });
    const sqlite_common = [_][]const u8{
        "-DSQLITE_THREADSAFE=0",        "-DSQLITE_OMIT_LOAD_EXTENSION=1", "-DSQLITE_OMIT_WAL=1",     "-DSQLITE_OMIT_SHARED_CACHE=1",
        "-DSQLITE_DEFAULT_MEMSTATUS=0", "-DSQLITE_OMIT_DEPRECATED=1",     "-DSQLITE_TEMP_STORE=3",   "-DSQLITE_OMIT_PROGRESS_CALLBACK=1",
        "-DSQLITE_OMIT_LOCALTIME=1",    "-DSQLITE_USE_ALLOCA=0",          "-fno-sanitize=undefined",
    };
    const sqlite_wasi_extra = [_][]const u8{ "-D_WASI_EMULATED_GETPID", "-D_WASI_EMULATED_SIGNAL", "-D_WASI_EMULATED_PROCESS_CLOCKS", "-DSQLITE_ENABLE_LOCKING_STYLE=0" };
    const sqlite_free_extra = [_][]const u8{"-DSQLITE_OS_OTHER=1"};
    // wasm32-freestanding: amalgamation + OS katmanı tek çeviri biriminde (`nox_sqlite_freestanding.c`); Zig bir nesneye birden çok C dosyasını yazmaz.
    sqlite_mod.addCSourceFile(.{
        .file = b.path(if (freestanding) "third_party/sqlite/nox_sqlite_freestanding.c" else "third_party/sqlite/sqlite3.c"),
        .flags = if (freestanding) &(sqlite_common ++ sqlite_free_extra) else &(sqlite_common ++ sqlite_wasi_extra),
    });
    if (freestanding) sqlite_mod.addIncludePath(b.path("third_party/sqlite"));
    // Ayrı nesne olarak kurulur (`mod.addObject` çalışma zamanının kendi kodunu düşürüyordu): `linkWasm`, yalnızca `nox_sqlite_*` kullanan programlara ekler.
    const sqlite_obj = b.addObject(.{ .name = b.fmt("{s}-sqlite3", .{install_name}), .root_module = sqlite_mod });
    const sqlite_install = b.addInstallFile(sqlite_obj.getEmittedBin(), b.fmt("{s}/{s}-sqlite3.o", .{ lib_dir, install_name }));
    sqlite_install.step.dependOn(&sqlite_obj.step);

    const obj = b.addObject(.{ .name = install_name, .root_module = mod });
    const install = b.addInstallFile(obj.getEmittedBin(), b.fmt("{s}/{s}.o", .{ lib_dir, install_name }));
    install.step.dependOn(&obj.step);
    install.step.dependOn(&sqlite_install.step);
    return &install.step;
}

/// wasm32 hedefleri için Zig'in compiler-rt'sini (`__multi3`, `__lshrti3`, ...) tek bir statik arşive paketler. `noxc`nin `zig cc` bağlama yolu bunu kendiliğinden alır; `zig`i olmayan
/// bir bağlayıcı (tarayıcıda clang/wasm-ld, spec §3.352) çalışma zamanı nesnesiyle birlikte bunu bağlamalıdır. `threads`: atomics + bulk_memory özellikli varyant.
fn addWasmCompilerRt(b: *std.Build, install_name: []const u8, threads: bool) *std.Build.Step {
    const wasm_target = b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .freestanding, .abi = .none, .cpu_features_add = if (threads) std.Target.wasm.featureSet(&.{ .atomics, .bulk_memory }) else std.Target.Cpu.Feature.Set.empty });
    const mod = b.createModule(.{
        .root_source_file = b.path("runtime/wasm_compiler_rt_root.zig"),
        .target = wasm_target,
        .optimize = .ReleaseSmall,
        .single_threaded = !threads,
    });
    const lib = b.addLibrary(.{ .name = install_name, .linkage = .static, .root_module = mod });
    lib.bundle_compiler_rt = true;
    const install = b.addInstallFile(lib.getEmittedBin(), b.fmt("lib/{s}.a", .{install_name}));
    install.step.dependOn(&lib.step);
    return &install.step;
}

fn addMobileRuntimeChain(
    b: *std.Build,
    optimize: std.builtin.OptimizeMode,
    query: std.Target.Query,
    cc_target: []const u8,
    log_target: []const u8,
    apple_sdk: []const u8,
    install_name: []const u8,
) *std.Build.Step {
    const arch = query.cpu_arch orelse @panic("addMobileRuntimeChain: cpu_arch");
    const os_target = b.resolveTargetQuery(query);
    const abi_layout_mod = b.createModule(.{
        .root_source_file = b.path("shared/abi_layout.zig"),
        .target = os_target,
        .optimize = optimize,
        .pic = true, // v2.1.39: Android API 29'da Zig yerel ELF TLS üretir; -shared bağlamada PIC gerekir (API<29'da emulated TLS buna gerek bırakmıyordu).
    });
    const diag_sink_mod = b.createModule(.{
        .root_source_file = b.path("runtime/errors/diag_sink.zig"),
        .imports = &.{.{ .name = "test_tuning", .module = tuningModule(b) }},
        .target = os_target,
        .optimize = optimize,
        .pic = true, // v2.1.39: Android API 29'da Zig yerel ELF TLS üretir; -shared bağlamada PIC gerekir (API<29'da emulated TLS buna gerek bırakmıyordu).
    });
    const wasm_bridge_mod = b.createModule(.{
        .root_source_file = b.path("runtime/wasm_bridge/lib.zig"),
        .target = os_target,
        .optimize = optimize,
        .pic = true, // v2.1.39: Android API 29'da Zig yerel ELF TLS üretir; -shared bağlamada PIC gerekir (API<29'da emulated TLS buna gerek bırakmıyordu).
        .link_libc = true,
        .imports = &.{},
    });
    const mod = b.createModule(.{
        .root_source_file = b.path("runtime/lib.zig"),
        .target = os_target,
        .optimize = optimize,
        .pic = true, // v2.1.39: Android API 29'da Zig yerel ELF TLS üretir; -shared bağlamada PIC gerekir (API<29'da emulated TLS buna gerek bırakmıyordu).
        .link_libc = true,
        .imports = &.{
            .{ .name = "wasm_bridge", .module = wasm_bridge_mod },
            .{ .name = "abi_layout", .module = abi_layout_mod },
            .{ .name = "diag_sink", .module = diag_sink_mod },
        },
    });
    const swap_src: []const u8 = switch (arch) {
        .aarch64 => "runtime/async_rt/swap_aarch64.S",
        .x86_64 => "runtime/async_rt/swap_x86_64.S",
        else => @panic("addMobileRuntimeChain: desteklenmeyen mimari"),
    };
    const swap_o_path = b.fmt("runtime/async_rt/swap_{s}_{s}.o", .{ @tagName(arch), install_name });
    const compile_swap = b.addSystemCommand(&.{
        b.graph.zig_exe, "cc",
        "-target",       cc_target,
        "-c",            "-o",
        swap_o_path,     swap_src,
    });
    mod.addObjectFile(b.path(swap_o_path));
    addHostGuard(b, mod, query.os_tag orelse .linux);
    const log_src: []const u8 = if (query.os_tag == .ios) "runtime/mobile/log_apple.c" else "runtime/mobile/log_android.c";
    const log_o = b.fmt("runtime/mobile/{s}.o", .{install_name});
    const compile_log = if (query.os_tag == .ios)
        b.addSystemCommand(&.{ "xcrun", "--sdk", apple_sdk, "clang", "-c", "-target", log_target, "-o", log_o, log_src })
    else
        b.addSystemCommand(&.{
            "sh",  "-c",
            \\set -eu
            \\ndk="${ANDROID_NDK_HOME:-${ANDROID_NDK_ROOT:-$HOME/Library/Android/sdk/ndk}}"
            \\if [ -d "$ndk" ] && [ ! -x "$ndk/toolchains/llvm/prebuilt/darwin-x86_64/bin/clang" ] && [ ! -x "$ndk/toolchains/llvm/prebuilt/linux-x86_64/bin/clang" ] && [ ! -x "$ndk/toolchains/llvm/prebuilt/darwin-arm64/bin/clang" ]; then
            \\  ndk=$(ls -1d "$ndk"/* | tail -n 1)
            \\fi
            \\clang=""
            \\for pre in darwin-arm64 darwin-x86_64 linux-aarch64 linux-x86_64 windows-x86_64; do
            \\  cand="$ndk/toolchains/llvm/prebuilt/$pre/bin/clang"
            \\  if [ -x "$cand" ]; then clang="$cand"; break; fi
            \\done
            \\test -n "$clang"
            \\"$clang" -c -target "$1" -o "$2" "$3"
            ,
            "ndk", log_target,
            log_o, log_src,
        });
    mod.addObjectFile(b.path(log_o));
    const compile_sqlite: ?*std.Build.Step.Run = if (query.abi != .android) null else blk: {
        const sqlite_o = b.fmt("third_party/sqlite/{s}.o", .{install_name});
        const step = b.addSystemCommand(&.{
            "sh",     "-c",
            \\set -eu
            \\ndk="${ANDROID_NDK_HOME:-${ANDROID_NDK_ROOT:-$HOME/Library/Android/sdk/ndk}}"
            \\if [ -d "$ndk" ] && [ ! -x "$ndk/toolchains/llvm/prebuilt/darwin-x86_64/bin/clang" ] && [ ! -x "$ndk/toolchains/llvm/prebuilt/linux-x86_64/bin/clang" ] && [ ! -x "$ndk/toolchains/llvm/prebuilt/darwin-arm64/bin/clang" ]; then
            \\  ndk=$(ls -1d "$ndk"/* | tail -n 1)
            \\fi
            \\clang=""
            \\for pre in darwin-arm64 darwin-x86_64 linux-aarch64 linux-x86_64 windows-x86_64; do
            \\  cand="$ndk/toolchains/llvm/prebuilt/$pre/bin/clang"
            \\  if [ -x "$cand" ]; then clang="$cand"; break; fi
            \\done
            \\test -n "$clang"
            \\"$clang" -c -fPIC -O2 -DSQLITE_OMIT_LOAD_EXTENSION=1 -DSQLITE_THREADSAFE=1 -target "$1" -o "$2" "$3"
            ,
            "ndk",    log_target,
            sqlite_o, "third_party/sqlite/sqlite3.c",
        });
        mod.addObjectFile(b.path(sqlite_o));
        break :blk step;
    };
    const obj = b.addObject(.{ .name = install_name, .root_module = mod });
    obj.step.dependOn(&compile_swap.step);
    obj.step.dependOn(&compile_log.step);
    if (compile_sqlite) |step| obj.step.dependOn(&step.step);
    const install = b.addInstallFile(obj.getEmittedBin(), b.fmt("lib/{s}.o", .{install_name}));
    install.step.dependOn(&obj.step);
    return &install.step;
}

/// Derlenen kaynağın git commit'i (40 hex) ya da "unknown" (bkz. `version_options` notu).
fn sourceCommit(b: *std.Build) []const u8 {
    if (b.graph.environ_map.get("NOX_BUILD_COMMIT")) |c| {
        if (c.len > 0) return b.dupe(c);
    }
    const r = std.process.run(b.allocator, b.graph.io, .{
        .argv = &.{ "git", "-C", b.build_root.path orelse ".", "rev-parse", "HEAD" },
    }) catch return "unknown";
    if (r.term != .exited or r.term.exited != 0) return "unknown";
    const t = std.mem.trim(u8, r.stdout, " \t\r\n");
    if (t.len < 7) return "unknown";
    // Kirli çalışma ağacı (izlenen dosyalarda yerel değişiklik) commit'e EŞİT bir kaynağı temsil etmez: açıkça işaretlenir.
    const dirty = std.process.run(b.allocator, b.graph.io, .{
        .argv = &.{ "git", "-C", b.build_root.path orelse ".", "status", "--porcelain", "--untracked-files=no" },
    }) catch return b.dupe(t);
    if (dirty.term == .exited and dirty.term.exited == 0 and std.mem.trim(u8, dirty.stdout, " \t\r\n").len > 0) {
        return b.fmt("{s}-dirty", .{t});
    }
    return b.dupe(t);
}

/// v2.1.86: `zig build -Dtrace-frames=N` — Debug çalışma zamanındaki `DebugAllocator`ın tahsis/serbest bırakma başına yakaladığı yığın izi derinliği
/// (varsayılan 6, eski davranış). Yerel hızlı test koşuları için 0 (güvenlik denetimleri `.safety = true` aynen açık kalır; yalnızca sızıntı
/// raporlarında yığın izi yoktur). Bilinçli olarak `diag_sink` modülü üzerinden taşınır (asap.zig'i içeren her modülde zaten vardır).
fn tuningModule(b: *std.Build) *std.Build.Module {
    const S = struct {
        var cached: ?*std.Build.Module = null;
    };
    if (S.cached) |m| return m;
    const opts = b.addOptions();
    opts.addOption(u8, "trace_frames", b.option(u8, "trace-frames", "DebugAllocator yığın izi derinliği (varsayılan 6; yerel hızlı test için 0)") orelse 6);
    S.cached = opts.createModule();
    return S.cached.?;
}

pub fn build(b: *std.Build) void {
    if (builtin.zig_version.order(EXPECTED_ZIG_VERSION) != .eq) {
        std.debug.print(
            "UYARI: bu proje Zig {f} ile geliştirilip doğrulandı, ama şu an Zig {f} ile derleniyorsunuz. " ++
                "Zig henüz 1.0 öncesi olduğundan sürüm farkları beklenmeyen derleme/çalışma zamanı hatalarına yol açabilir " ++
                "(bkz. nox-teknik-spesifikasyon.md §3.11, Faz R.4). Devam ediliyor...\n",
            .{ EXPECTED_ZIG_VERSION, builtin.zig_version },
        );
    }

    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const win_test_timeout_s = b.option(
        u64,
        "win-test-timeout",
        "Windows: bir test bu kadar saniyede bitmezse adiyla dusurulur (0 kapali)",
    ) orelse 0;

    // Faz F.1 (bkz. plan dosyası "Cross-compile İSKELETİ"): Windows'un
    // KENDİ, ZATEN kanıtlanmış `target.result.os.tag == .windows` deseniyle
    // PARALEL bir kontrol — SADECE İSKELET (link_libc/WASM hariç tutma),
    // `noxrt_mod`nin KÖK dosyası BU turda HÂLÂ `runtime/lib.zig`DİR (`lib_
    // freestanding.zig` HENÜZ YOK — fiber.zig/self_pipe.zig'in OS-fallback
    // kodu comptime-gate'lenmediğinden, freestanding hedefte `noxrt_mod`
    // HÂLÂ BAŞARISIZ olur, bu BEKLENEN/belgelenmiş bir durumdur, bkz.
    // nox-teknik-spesifikasyon.md §3.167).
    const is_freestanding = target.result.os.tag == .freestanding or target.result.os.tag == .other;

    // ---- Faz 21: async çalışma zamanı çekirdeği (`runtime/async_rt`) ----
    //
    // nox-teknik-spesifikasyon.md §3.21: Go tarzı yığınlı (stackful) fiber
    // ilkeli — elle yazılmış montaj bağlam değişimi (Zig'in kendisi 0.11'den
    // beri dilde async/await İÇERMEDİĞİNDEN, ve `callconv(.naked)` Zig'de
    // normal çağrı sözdizimiyle ÇAĞRILAMADIĞINDAN). Faz R.2: aarch64 VE
    // x86-64 destekleniyor (bkz. fiber.zig'deki comptime denetim) — HANGİ
    // `.S` dosyasının derleneceği HEDEF'in `cpu.arch`ına göre SEÇİLİR.
    // `noxrt_mod`dan ÖNCE tanımlanmalı ki hem gerçek `noxrt.o`ya (aşama 4'ten
    // beri `runtime/async_rt/bridge.zig` üzerinden) HEM standalone
    // fiber/scheduler/channel testlerine bağlanabilsin.
    //
    // Faz R.1: dosyalar `.S` (BÜYÜK harf) uzantısına sahiptir ki `cc` onları
    // C ÖN İŞLEMCİSİNDEN geçirsin (`SYM(...)` makrosu Mach-O/ELF sembol
    // adlandırma FARKINI çözer, bkz. dosyaların KENDİ belge notu) — macOS/
    // Linux AYNI kaynaktan doğru sembol adıyla derlenir.
    //
    // **Bilinçli sınırlama (Faz R.3'e bırakıldı):** `cc` burada HER ZAMAN
    // HOST derleyicisidir — `-Dtarget` ile ÇAPRAZ derleme yapılırken bu
    // adım HÂLÂ host'un KENDİ mimarisi İÇİN derler (`zig cc -target ...`e
    // geçiş, GERÇEK çapraz derleme desteği İÇİN, Faz R.3'ün kapsamıdır).
    const swap_asm_arch: enum { aarch64, x86_64 } = switch (target.result.cpu.arch) {
        .aarch64 => .aarch64,
        .x86_64 => .x86_64,
        else => @panic("runtime/async_rt şu an yalnızca aarch64/x86-64 hedeflerini destekler"),
    };
    const swap_asm_src, const swap_asm_o_path = switch (swap_asm_arch) {
        .aarch64 => .{ "runtime/async_rt/swap_aarch64.S", "runtime/async_rt/swap_aarch64.o" },
        .x86_64 => .{ "runtime/async_rt/swap_x86_64.S", "runtime/async_rt/swap_x86_64.o" },
    };
    // Faz R.3+F.1 tamamlama (bkz. plan dosyası "Faz R.3 + F.1'in
    // tamamlanması"): `is_freestanding` İKEN (top-level `-Dtarget`
    // freestanding bir OS'a işaret ediyorsa) HOST `cc` YERİNE `zig cc
    // -target <arch>-freestanding-none` — `tests/golden/
    // freestanding_link_test.zig`nin (Faz F.1) ZATEN kanıtladığı, TEK
    // linker sürücüsü macOS'un native `ld`sinin ELF nesnelerini
    // işleyemediği İçİn (`compile_swap_asm_freestanding`, aşağıda, AYNI
    // çağrı şeklini KULLANIR). Hosted derlemede (`is_freestanding ==
    // false`, EZİCİ ÇOĞUNLUK) bu dal HİÇ tetiklenmez — SIFIR davranış
    // değişikliği.
    const compile_swap_asm = if (is_freestanding) b.addSystemCommand(&.{
        b.graph.zig_exe, "cc",
        "-target",       b.fmt("{s}-freestanding-none", .{@tagName(target.result.cpu.arch)}),
        "-c",            "-o",
        swap_asm_o_path, swap_asm_src,
    }) else b.addSystemCommand(&.{
        "cc", "-c", "-o", swap_asm_o_path, swap_asm_src,
    });
    // v2.2.120: çalışma zamanını İÇERMEYEN yalıtılmış async_rt testleri (fiber/scheduler/channel/io/worker_pool) için `NOX_NO_HOST_GUARD`lı ayrı nesne:
    // Windows'ta `swap_x86_64.S` UR-015 bariyerini (`nox_host_guarded` -> `runtime/host.zig` sembolleri) de taşır ve COFF bağlayıcısı nesneyi bütünüyle alır.
    // Diğer platformlarda tanım etkisizdir (bariyer orada `host_guard.c`dedir).
    const swap_asm_pure_o_path = switch (swap_asm_arch) {
        .aarch64 => "runtime/async_rt/swap_aarch64_pure.o",
        .x86_64 => "runtime/async_rt/swap_x86_64_pure.o",
    };
    const compile_swap_asm_pure = if (is_freestanding) b.addSystemCommand(&.{
        b.graph.zig_exe,       "cc",
        "-target",             b.fmt("{s}-freestanding-none", .{@tagName(target.result.cpu.arch)}),
        "-DNOX_NO_HOST_GUARD", "-c",
        "-o",                  swap_asm_pure_o_path,
        swap_asm_src,
    }) else b.addSystemCommand(&.{
        "cc", "-DNOX_NO_HOST_GUARD", "-c", "-o", swap_asm_pure_o_path, swap_asm_src,
    });

    // Faz P1.2: derleyici (`nox_mod`) VE çalışma zamanı (`noxrt_mod`) İKİ
    // BAĞIMSIZ Zig modülü olduğundan (aşağıda), ABI/bellek-düzeni
    // sabitlerinin (`LIST_HEADER_SIZE`/`TAG_SIZE`/`ARC_HEADER_SIZE`/vb.)
    // TEK doğruluk kaynağı olması İçin ÜÇÜNCÜ, bağımsız bir yaprak modül —
    // `wasm_bridge_mod` İLE AYNI desen (aşağıda), HER İKİ
    // tarafa da named import olarak verilir. Hiçbir şey import ETMEZ (saf
    // sabitler) — bu yüzden `nox_mod`/`noxrt_mod`dan ÖNCE tanımlanabilir.
    const abi_layout_mod = b.addModule("abi_layout", .{
        .root_source_file = b.path("shared/abi_layout.zig"),
        .target = target,
        .optimize = optimize,
    });

    // Faz F.0.3 (bkz. plan dosyası "Panik/tanı çıktısı enjeksiyonu"):
    // `abi_layout_mod` İLE AYNI gerekçe — `runtime/errors/diag_sink.zig`
    // (SIFIR bağımlılıklı, `runtime/`nin İÇİNDE yaşıyor OLSA da) `runtime/
    // async_rt/fiber.zig`/`io.zig`/`io_reactor.zig` TARAFINDAN import
    // ediliyor VE bu üç dosya, `noxrt_mod` (kökü `runtime/lib.zig`) DIŞINDA,
    // KENDİ BAŞLARINA AYRI modül kökleri OLARAK da derleniyor (`fiber_test_
    // mod`/`scheduler_test_mod`/`channel_test_mod`/`io_test_mod`, aşağıda —
    // kökleri `runtime/async_rt/`, `runtime/errors/`in BİR ÜST DİZİNİ) —
    // relative bir import (`../errors/diag_sink.zig`) bu YÜZDEN o AYRI
    // modül köklerinde SINIRI aşardı ("import of file outside module
    // path"). Named-module olarak PAYLAŞMAK bu sınırı ORTADAN KALDIRIR.
    const diag_sink_mod = b.addModule("diag_sink", .{
        .root_source_file = b.path("runtime/errors/diag_sink.zig"),
        .imports = &.{.{ .name = "test_tuning", .module = tuningModule(b) }},
        .target = target,
        .optimize = optimize,
    });

    // ---- noxc-nox: Nox derleyicisi (v2.4.0: Zig derleyicisi kaldırıldı; tohum + iki aşama) ----
    // `scripts/runtime_artifacts.py compiler`: tohum `noxc` (NOX_SEED_NOXC=<yol> ya da scripts/seed.lock'taki yayımlanmış sürüm) `selfhost/driver.nox`u
    // stage1'e, stage1 (bu ağacın kod üreteci) yine `driver.nox`u bu ağacın kurulu çalışma zamanıyla zig-out/bin/noxc-nox'a derler; noxc-nox
    // `selfhost/noxlsp.nox`u derler. İkisi zig-out/bin/noxc ve noxlsp olarak da kopyalanır (betiklerin/editörlerin varsayılan yolu).
    const build_zig_zon = @import("build.zig.zon");
    const noxc_nox_step = b.step("noxc-nox", "Nox derleyicisi: tohum noxc -> stage1 -> zig-out/bin/noxc-nox (= noxc) + noxlsp-nox (= noxlsp)");
    {
        // `selfhost/build_info.nox` (git'te değil) `noxc version --build-info` alanlarını taşır.
        const usf_build_info = b.addUpdateSourceFiles();
        usf_build_info.addBytesToSource(b.fmt(
            \\# ÜRETİLMİŞ DOSYA (build.zig): elle düzenlemeyin, git'e eklenmez.
            \\def version() -> str:
            \\    return "{s}"
            \\
            \\def commit() -> str:
            \\    return "{s}"
            \\
            \\def zig() -> str:
            \\    return "{s}"
            \\
            \\def target() -> str:
            \\    return "{s}-{s}"
            \\
            \\def optimize() -> str:
            \\    return "{s}"
            \\
            \\# Aşama 7.1: runtime yapıt sözleşmesi — beklenen `shared/abi_layout.zig` ABI özeti.
            \\def abi_hash() -> str:
            \\    return "{s}"
            \\
        , .{ build_zig_zon.version, sourceCommit(b), builtin.zig_version_string, @tagName(target.result.cpu.arch), @tagName(target.result.os.tag), @tagName(optimize), &@import("shared/abi_layout.zig").ABI_HASH_HEX }), "selfhost/build_info.nox");
        b.getInstallStep().dependOn(&usf_build_info.step);
        const compile_nox = b.addSystemCommand(&.{ if (builtin.os.tag == .windows) "python" else "python3", "scripts/runtime_artifacts.py", "compiler", "--optimize", @tagName(optimize) });
        compile_nox.has_side_effects = true; // girdisi tüm selfhost/ + stdlib + kurulu çalışma zamanı
        compile_nox.step.dependOn(b.getInstallStep());
        noxc_nox_step.dependOn(&compile_nox.step);
    }

    // Faz 12/13'ün köprüleri (Faz 14'ten beri `noxrt_mod`ün BİR PARÇASI —
    // bkz. runtime/wasm_call.zig, `nox_wasm_call`); bu
    // yüzden `noxrt_mod`dan ÖNCE tanımlanmalılar ki ona named import olarak
    // verilebilsinler.
    // NOT: `wasm_bridge_mod`, `noxrt_mod`a İTHAL EDİLDİĞİNDE
    // ONUN `.link_libc = true`SUNU (aşağıdaki Faz R.1 notu) MİRAS ALIYOR
    // GİBİ GÖRÜNSE de, KENDİ BAĞIMSIZ test hedefi (`wasm_bridge_test`,
    // aşağıda) bu modülü KENDİ KÖK modülü olarak derliyor — bu YÜZDEN `link_libc`
    // AYRICA (`noxrt_mod`dan BAĞIMSIZ) tanımlı OLMALI. GERÇEK bir Linux CI çalıştırmasında BULUNDU:
    // `std.c.arc4random_buf` ÇAĞRISI (dict.zig'in
    // Faz LL.4 deseni) `link_libc` OLMADAN "dependency on libc must be
    // explicitly specified"/"type 'void' not a function" hatalarıyla
    // BAŞARISIZ oluyordu.
    const wasm_bridge_mod = b.addModule("wasm_bridge", .{
        .root_source_file = b.path("runtime/wasm_bridge/lib.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = !is_freestanding,
        .imports = &.{},
    });

    // Faz 9.0 F6: `-Dsanitize-thread` çalışma zamanını (fiber geçişleri `__tsan_*` ile açıklanmış) ThreadSanitizer ile derler; `NOX_SANITIZE_THREAD=1 noxc build --backend llvm` ile birlikte kullanılır (scripts/tsan_check.sh).
    // Profil için: Release çalışma zamanı nesnesi varsayılan olarak strip'lidir (ikili boyutu); `-Dkeep-symbols` sembolleri korur (`sample`/`perf` işlev adlarını görür).
    const keep_symbols = b.option(bool, "keep-symbols", "Release noxrt.o'da sembolleri koru (profil çıkarmak için; ikili boyutunu büyütür)") orelse false;
    const sanitize_thread = b.option(bool, "sanitize-thread", "noxrt.o'yu ThreadSanitizer ile derle (yalnız ana makine, hosted; scripts/tsan_check.sh)") orelse false;
    const noxrt_mod = b.createModule(.{
        .sanitize_thread = if (sanitize_thread) true else null,
        // 2.2 aşama 9: Release* çalışma zamanı nesnesi DWARF taşımaz (kullanıcı ikilisine zaten girmez: bağlayıcı `--strip-debug`; paketlenen `noxrt.o` Linux'ta 30 MB'tan küçülür).
        .strip = if (optimize == .Debug or keep_symbols or target.result.os.tag == .windows) null else true,
        // Faz F.0.7 (bkz. plan dosyası "Kritik düzeltme #3"in çözümü):
        // freestanding hedeflerde `runtime/lib_freestanding.zig` KÖK olarak
        // kullanılır (SADECE ARC/scheduler/dict/handle çekirdeği — bkz. onun
        // modül üstü notu) — hosted derlemeler `runtime/lib.zig`yi DEĞİŞMEDEN
        // kullanmaya DEVAM eder (SIFIR davranış değişikliği).
        .root_source_file = b.path(if (is_freestanding) "runtime/lib_freestanding.zig" else "runtime/lib.zig"),
        .target = target,
        .optimize = optimize,
        .pic = if (is_freestanding or target.result.os.tag == .windows) null else true, // UR-001 (NoxPy): kütüphane çıktısı için PIC çalışma zamanı
        // Faz R.1: `runtime/`nin HER YERİNDE (async_rt, stdlib_shims, alloc)
        // `std.c.*` (soket/dosya sistemi ilkelleri, kqueue/epoll) KULLANILIYOR
        // — macOS'ta bu HER ZAMAN ÖRTÜK olarak çalışıyordu (Darwin ikilileri
        // libSystem'i KOŞULSUZ bağlar), ama Linux'ta `std.c.*` KULLANIMI
        // AÇIKÇA `link_libc` İSTEMEDEN "libc'ye bağımlılık AÇIKÇA belirtilmeli"
        // derleme hatası verir (bkz. Faz R.1'in Docker/aarch64-linux
        // doğrulaması sırasında keşfedilen gerçek hata). Faz F.1: freestanding
        // hedefte libc HİÇ YOK — `is_freestanding` İSE `false` (bkz. yukarıdaki
        // `is_freestanding` notu — bu SADECE `link_libc` YÜZÜNDEN ANLAMSIZ bir
        // hatayı ÖNLER, `noxrt_mod`nin KENDİSİ YİNE DE fiber.zig/self_pipe.zig'in
        // comptime-gate'lenmemiş OS-fallback kodu YÜZÜNDEN BAŞARISIZ OLUR).
        .link_libc = !is_freestanding,
        .imports = if (is_freestanding) &.{
            .{ .name = "abi_layout", .module = abi_layout_mod },
            .{ .name = "diag_sink", .module = diag_sink_mod },
        } else &.{
            .{ .name = "wasm_bridge", .module = wasm_bridge_mod },
            .{ .name = "abi_layout", .module = abi_layout_mod },
            .{ .name = "diag_sink", .module = diag_sink_mod },
        },
    });
    if (!is_freestanding) addLibdeflate(b, noxrt_mod, target.result.cpu.arch, target.result.os.tag);
    if (!is_freestanding) addHostGuard(b, noxrt_mod, target.result.os.tag);
    // Faz 21: `runtime/async_rt/bridge.zig` (Faz 21 aşama 4, `runtime/lib.zig`
    // üzerinden `noxrt_mod`a bağlı), `fiber.zig` aracılığıyla AYNI
    // `nox_swap_context` sembolüne ihtiyaç duyar.
    //
    // Faz LL.6 (bkz. nox-teknik-spesifikasyon.md §3.71) — **GERÇEK bir Zig
    // derleyici hatası, elle YALITILMIŞ ve DOĞRULANMIŞ (macOS'ta, `zig
    // build-obj -target x86_64-windows-gnu` DOĞRUDAN çağrılarak):** `zig
    // build-obj`, COFF (Windows) hedefi İçİN, `addObjectFile` İLE eklenmiş
    // HAM bir nesne dosyası VARKEN, Zig'in KENDİ derlediği TÜM içeriği
    // SESSİZCE (hata VERMEDEN) atıp yalnızca O HAM dosyayı ÇIKTI olarak
    // veriyor (`noxrt.o` bu YÜZDEN 515 bayta — TEK `nox_swap_context`
    // sembolüne — düşüyordu; `use_llvm=true`/`link_gc_sections=false`
    // denemeleri BU YÜZDEN HİÇBİR ŞEYİ DEĞİŞTİRMEDİ, GERÇEK neden ne
    // ARKA UÇ ne de GC-sections'dı). **ELF/Mach-O'da bu hata YOK**
    // (macOS/Linux'ta `addObjectFile` + `build-obj` proje BOYUNCA binlerce
    // kez doğrulandı) — bu YÜZDEN çözüm YALNIZCA Windows'ta FARKLI bir yol
    // izlemek: `swap_asm.o`yu `noxrt.o`nun İÇİNE GÖMMEK YERİNE AYRI bir
    // dosya olarak kurup (`install_swap_asm`, aşağıda) NİHAİ `cc` bağlama
    // adımına (`compiler/main.zig`nin `cc_argv`ı) AYRI bir girdi olarak
    // vermek — tıpkı `noxrt.o`nun KENDİSİ gibi, sıradan bir statik bağlama.
    // (`fiber_test`/`scheduler_test`/`channel_test`/`io_test` — AŞAĞIDA,
    // KENDİ `addObjectFile` çağrılarıyla — Windows'ta ZATEN ÇALIŞIYOR
    // olması bu hatanın `build-obj`/`.kind == .obj`e ÖZGÜ olduğunu, `addTest`
    // gibi yürütülebilir ÜRETEN hedefleri ETKİLEMEDİĞİNİ DOĞRULAR.)
    if (target.result.os.tag != .windows) noxrt_mod.addObjectFile(b.path(swap_asm_o_path));

    // Not: b.addLibrary(.static) burada bir .a arşivi üretiyor ama macOS'ta
    // bazı Zig sürümlerinde ar üyesi hizalama hatası veriyor (bkz. ld hatası:
    // "64-bit mach-o member not 8-byte aligned"). Tek bir çeviri birimi olan
    // bir runtime için doğrudan nesne dosyası üretmek daha güvenilir.
    const noxrt = b.addObject(.{
        .name = "noxrt",
        .root_module = noxrt_mod,
    });
    // Faz FFI.3 (bkz. plan dosyası "-rdynamic'in dead-code-stripping'i
    // engellemesi"): GERÇEK bir Linux (aarch64 VE x86-64) CI koşusunda
    // BULUNAN bir ek boşluk — `Compile.link_function_sections`/`link_data_
    // sections`in VARSAYILANI `false` OLDUĞUNDAN, `noxrt.o` (ELF hedeflerinde)
    // TEK, MONOLİTİK bir `.text` bölümü OLARAK üretiliyordu (`readelf -SW`
    // İLE doğrulandı) — bu YÜZDEN linker'ın `--gc-sections`/`-dead_strip`ı
    // (`compiler/main.zig`nin `computeLinkerVisibilityArgs`ı) HİÇBİR ŞEYİ
    // silemiyordu (BÖLÜM-seviyesi granülerlik YOKTU). macOS'ta (Mach-O)
    // Zig ZATEN per-fonksiyon bölüm ÜRETİYOR (BU YÜZDEN macOS'ta `-dead_
    // strip` ÖNCEDEN ÖLÇÜLDÜĞÜ GİBİ ÇALIŞIYORDU) — ELF hedefleri İçİn BU
    // AÇIKÇA İSTENMELİDİR.
    // v2.1.158: Windows (COFF) HARİÇ. COFF sembol tablosunun `SectionNumber` alanı işaretli 16 bittir: bir nesnede
    // 32767'den fazla bölüm varsa GNU ld bölüm numaralarını yanlış çözer ("relocation truncated to fit:
    // IMAGE_REL_AMD64_REL32 against `.rdata`"). Debug `noxrt.o` (kendi x86-64 backend'i, fonksiyon/veri başına bölüm)
    // v2.1.148'de ~42 bin bölüme ulaşıp Windows bağlamasını kırdı; COFF'ta tek `.text`/`.rdata` kullanılır.
    const split_sections = target.result.os.tag != .windows or optimize != .Debug;
    noxrt.link_function_sections = split_sections;
    noxrt.link_data_sections = split_sections;
    noxrt.step.dependOn(&compile_swap_asm.step);
    const install_noxrt = b.addInstallFile(noxrt.getEmittedBin(), "lib/noxrt.o");
    if (target.result.os.tag == .windows and !is_freestanding) addWindowsSelfContainedLib(b, target, optimize, noxrt, "lib/noxrt.lib");

    // v2.1.172: yerel hedefin C kütüphane arşivi (`zig-out/lib/noxclibs.a`); `noxrt.o`ya gömülmez, programın IR'ı `nxc_` sembollerine başvurursa bağlanır.
    switch (target.result.os.tag) {
        .macos, .linux, .windows => if (!is_freestanding and !target.result.abi.isAndroid()) addClibsArchive(b, target.result.cpu.arch, target.result.os.tag, target.result.abi, "noxclibs"),
        else => {},
    }
    b.getInstallStep().dependOn(&install_noxrt.step);
    // Aşama 7.2b/c (v2.2.213): çapraz/wasm/freestanding bağlama girdileri (`<prefix>/lib/sysroot/<varyant>/`, `scripts/gen_sysroots.py`). Zig'in kendi bağlayıcı
    // çağrısından yakalanır; kullanıcı makinesinde `clang` + `lld` bunlarla bağlar (Zig gerekmez). Damga (`.stamp`: Zig sürümü + betik özeti) değişmedikçe hızlı geçer.
    const gen_sysroot = b.addSystemCommand(&.{ if (builtin.os.tag == .windows) "python" else "python3", "scripts/gen_sysroots.py", "--zig", b.graph.zig_exe, "--out", b.pathJoin(&.{ b.install_prefix, "lib", "sysroot" }) });
    gen_sysroot.has_side_effects = true;
    b.getInstallStep().dependOn(&gen_sysroot.step);

    // Faz LL.6: `swap_asm.o`nun Windows'taki AYRI kurulumu — bkz. yukarıdaki
    // belge notu. `compiler/project.zig`nin `ResourceDirs.swap_asm_path`ıyla
    // EŞLEŞİR.
    // `zig build test`, `getInstallStep`ten bağımsızdır. Windows golden
    // testleri `swap_asm.o`yu ayrıca bağlar; kurulum adımı teste de bağlıdır.
    const swap_asm_install_step: ?*std.Build.Step = if (target.result.os.tag == .windows) blk: {
        const install_swap_asm = b.addInstallFile(b.path(swap_asm_o_path), "lib/swap_asm.o");
        install_swap_asm.step.dependOn(&compile_swap_asm.step);
        b.getInstallStep().dependOn(&install_swap_asm.step);
        break :blk &install_swap_asm.step;
    } else null;

    // Faz R.3+F.1 tamamlama (bkz. plan dosyası "Faz R.3 + F.1'in
    // tamamlanması"): host'un KENDİ mimarisi + freestanding OS İçİn,
    // top-level `-Dtarget`DEN TAMAMEN BAĞIMSIZ, HER `zig build`/`zig build
    // test` çağrısında (host mimarisi + freestanding OS İçİn) ÇALIŞAN YENİ
    // bir ikinci derleme zinciri — F.0.7'nin SADECE ELLE `zig build-obj`
    // İLE doğrulanan çalışmasını KALICI bir regresyon KORUMASINA çevirir,
    // VE `noxc build --profile freestanding`nin GERÇEKTEN LİNKLEYECEĞİ
    // STABİL bir `noxrt-freestanding.o` SAĞLAR. (`noxrt_mod`/`noxc_mod`/
    // `noxlsp_mod`nin MEVCUT `target`i HİÇ DEĞİŞMEZ — BU zincir TAMAMEN
    // AYRI/PARALEL, SIFIR etkileşim.)
    const freestanding_target = b.resolveTargetQuery(.{
        .cpu_arch = b.graph.host.result.cpu.arch,
        .os_tag = .freestanding,
        .abi = .none,
    });
    const abi_layout_mod_fs = b.createModule(.{
        .root_source_file = b.path("shared/abi_layout.zig"),
        .target = freestanding_target,
        .optimize = optimize,
    });
    const diag_sink_mod_fs = b.createModule(.{
        .root_source_file = b.path("runtime/errors/diag_sink.zig"),
        .imports = &.{.{ .name = "test_tuning", .module = tuningModule(b) }},
        .target = freestanding_target,
        .optimize = optimize,
    });
    const noxrt_freestanding_mod = b.createModule(.{
        .root_source_file = b.path("runtime/lib_freestanding.zig"),
        .target = freestanding_target,
        .optimize = optimize,
        .link_libc = false,
        .imports = &.{
            .{ .name = "abi_layout", .module = abi_layout_mod_fs },
            .{ .name = "diag_sink", .module = diag_sink_mod_fs },
        },
    });
    // `swap_asm_arch`in (yukarıda, TOP-LEVEL `-Dtarget`e bağlı) AYNI arch-
    // seçme deseni, AMA HOST mimarisi İçİn (BU zincir top-level target'tan
    // BAĞIMSIZ OLDUĞUNDAN) — `compile_swap_asm_freestanding`nin AYNI `zig
    // cc -target ...` deseni (`compile_swap_asm`nin `is_freestanding` dalı
    // İLE AYNI, YENİ bir mekanizma İCAT EDİLMEZ).
    const freestanding_swap_arch: enum { aarch64, x86_64 } = switch (b.graph.host.result.cpu.arch) {
        .aarch64 => .aarch64,
        .x86_64 => .x86_64,
        else => @panic("runtime/async_rt şu an yalnızca aarch64/x86-64 hedeflerini destekler"),
    };
    const swap_asm_freestanding_src, const swap_asm_freestanding_o_path = switch (freestanding_swap_arch) {
        .aarch64 => .{ "runtime/async_rt/swap_aarch64.S", "runtime/async_rt/swap_aarch64_freestanding.o" },
        .x86_64 => .{ "runtime/async_rt/swap_x86_64.S", "runtime/async_rt/swap_x86_64_freestanding.o" },
    };
    const compile_swap_asm_freestanding = b.addSystemCommand(&.{
        b.graph.zig_exe,              "cc",
        "-target",                    b.fmt("{s}-freestanding-none", .{@tagName(b.graph.host.result.cpu.arch)}),
        "-c",                         "-o",
        swap_asm_freestanding_o_path, swap_asm_freestanding_src,
    });
    noxrt_freestanding_mod.addObjectFile(b.path(swap_asm_freestanding_o_path));
    const noxrt_freestanding = b.addObject(.{
        .name = "noxrt-freestanding",
        .root_module = noxrt_freestanding_mod,
    });
    // Faz R.3+F.1 tamamlama: GERÇEK bir freestanding link denemesiyle
    // ÖLÇÜLEREK BULUNDU — `Compile.bundle_compiler_rt`in VARSAYILANI
    // (`compile.kind == .exe or compile.isDynamicLibrary()`) SADECE
    // yürütülebilir/dinamik kütüphaneler İçİn `true`dır, `b.addObject`nin
    // (`.kind == .obj`) ÜRETTİĞİ NESNE dosyaları İçİn DEĞİL — bu YÜZDEN
    // Zig'in `memcpy`/`memset`/`memmove`/`__udivti3`/`__umodti3` GİBİ
    // KENDİ derleyici-runtime (compiler-rt) sembolleri VARSAYILAN olarak
    // BU nesneye GÖMÜLMÜYORDU (libc OLMADAN, `-nostdlib` bağlamında BUNLAR
    // BAŞKA HİÇBİR yerden GELMEZ) — AÇIKÇA `true` YAPILMASI GEREKİR.
    noxrt_freestanding.bundle_compiler_rt = true;
    // Faz F.4 (bkz. plan dosyası "Gerçek bare-metal boot zinciri"): `aarch64`
    // host'ta BU alana HİÇ DOKUNULMAZ (VARSAYILAN backend seçimi — F.0.7'DEN
    // BERİ ZATEN kanıtlanmış, DEĞİŞMEYEN davranış; `printf`nin `@cVaStart`ı
    // ARTIK `builtin.cpu.arch == .x86_64` İLE `comptime`-gate'li OLDUĞUNDAN
    // — bkz. `lib_freestanding.zig` — aarch64'te HİÇ analiz EDİLMİYOR, bu
    // YÜZDEN Zig'in `VaList`in aarch64+LLVM İçİn KOŞULSUZ `@compileError`ı
    // BURADA hiç tetiklenmez). `x86_64` host'ta İSE (kernel_x86_64'ün AYNI
    // hedefte force-ref edildiği durum) LLVM GEREKİR (aşağıdaki `noxrt_
    // kernel`in AYNI gerekçesi — self-hosted x86_64 backend'in inline-asm
    // ayrıştırıcısı `lidt`in bellek-operandı sözdizimini REDDEDİYOR).
    if (freestanding_swap_arch == .x86_64) noxrt_freestanding.use_llvm = true;
    noxrt_freestanding.step.dependOn(&compile_swap_asm_freestanding.step);
    const install_noxrt_freestanding = b.addInstallFile(noxrt_freestanding.getEmittedBin(), "lib/noxrt-freestanding.o");
    b.getInstallStep().dependOn(&install_noxrt_freestanding.step);

    // Faz F.4 (bkz. plan dosyası "Gerçek bare-metal boot zinciri (x86_64)"):
    // ÜÇÜNCÜ, SABİT x86_64 freestanding zinciri — İKİNCİ zincirin (yukarıda,
    // host mimarisine bağlı) AKSİNE, HER ZAMAN x86_64 hedefler (host'tan
    // BAĞIMSIZ — Zig'in cross-compile'ı BU makinede (aarch64) GERÇEKTEN
    // denenip DOĞRULANDI, bkz. plan dosyasının "Doğrulanmış zemin" bölümü).
    // `noxrt_kernel_mod`nin KÖKÜ artık `runtime/lib_freestanding_kernel.zig`
    // dir (ARTIK ARCH-NÖTR `lib_freestanding.zig`nin KENDİSİ DEĞİL) — GERÇEK
    // bir x86_64 Linux CI çalıştırmasıyla BULUNAN bir bug'ın düzeltmesi:
    // `kernel_x86_64`in force-ref'i ÖNCEDEN `lib_freestanding.zig`nin
    // KENDİSİNDE `if (builtin.cpu.arch == .x86_64)` KOŞULUYLA yaşıyordu —
    // BU koşul, HOST mimarisi TESADÜFEN x86_64 OLDUĞUNDA (ör. bir x86_64
    // Linux runner'ı), İKİNCİ (host-arch, GENEL AMAÇLI) zincirin de AYNI
    // koşulu SAĞLAMASINA VE `kernel.zig`yi (boot.S'e bağımlı `_kernel_end`/
    // `nox_isr_table` extern'leriyle) YANLIŞLIKLA force-ref etmesine yol
    // açıyordu (İKİNCİ zincirin LİNK adımında "undefined symbol" hatası).
    // Çözüm: force-ref'i `lib_freestanding.zig`nin KENDİSİNDEN tamamen
    // ÇIKARIP SADECE `lib_freestanding_kernel.zig`ye (noxrt_kernel_mod'un KÖKÜNE, HİÇBİR
    // ZAMAN İKİNCİ zincir TARAFINDAN kullanılmayan bir dosyaya) taşımak —
    // `builtin.cpu.arch` TEK BAŞINA "hangi zincir" sorusunu AYIRT EDEMEZ,
    // AMA "hangi KÖK dosyadan derlendiği" HER ZAMAN AYIRT EDER.
    const kernel_target = b.resolveTargetQuery(.{
        .cpu_arch = .x86_64,
        .os_tag = .freestanding,
        .abi = .none,
    });
    const abi_layout_mod_k = b.createModule(.{
        .root_source_file = b.path("shared/abi_layout.zig"),
        .target = kernel_target,
        .optimize = optimize,
    });
    const diag_sink_mod_k = b.createModule(.{
        .root_source_file = b.path("runtime/errors/diag_sink.zig"),
        .imports = &.{.{ .name = "test_tuning", .module = tuningModule(b) }},
        .target = kernel_target,
        .optimize = optimize,
    });
    const noxrt_kernel_mod = b.createModule(.{
        .root_source_file = b.path("runtime/lib_freestanding_kernel.zig"),
        .target = kernel_target,
        .optimize = optimize,
        .link_libc = false,
        .imports = &.{
            .{ .name = "abi_layout", .module = abi_layout_mod_k },
            .{ .name = "diag_sink", .module = diag_sink_mod_k },
        },
    });
    // `swap_x86_64.S`nin SABİT x86_64 hedefi İçİn AYRI bir derlemesi
    // (`compile_swap_asm_freestanding`nin AYNI `zig cc -target ...` deseni,
    // AMA host mimarisinden BAĞIMSIZ — HER ZAMAN x86_64). Yol BİLİNÇLİ
    // olarak bir `const` DEĞİŞKENE ÇIKARILIR (`swap_asm_o_path`/`swap_asm_
    // freestanding_o_path`nin AYNI deseni) — b DOT path'e (BU YORUMDA
    // BİLE, Faz CI.1'in `tracked-files-check`inin grep'inin YAKALAMAMASI
    // İçİn TIRNAK İÇİNDE bir LİTERAL string OLARAK YAZILAMAZ) DOĞRUDAN
    // bir string LİTERALİ verilseydi, bu dosyanın (ÇALIŞMA-ZAMANINDA
    // üretilen, git'te İZLENMEYEN bir build ARTİFAKTI OLDUĞUNDAN)
    // YANLIŞLIKLA "izlenmiyor" diye REDDEDİLMESİNE yol AÇARDI (bu turda
    // GERÇEK bir CI koşusuyla KANITLANDI — grep TIRNAK İÇİNDEKİ metni
    // YORUM/KOD AYRIMI YAPMADAN eşleştirir).
    const swap_asm_kernel_o_path = "runtime/async_rt/swap_x86_64_kernel.o";
    const compile_swap_asm_kernel = b.addSystemCommand(&.{
        b.graph.zig_exe,        "cc",
        "-target",              "x86_64-freestanding-none",
        "-c",                   "-o",
        swap_asm_kernel_o_path, "runtime/async_rt/swap_x86_64.S",
    });
    noxrt_kernel_mod.addObjectFile(b.path(swap_asm_kernel_o_path));
    const noxrt_kernel = b.addObject(.{
        .name = "noxrt-freestanding-x86_64",
        .root_module = noxrt_kernel_mod,
    });
    // `noxrt_freestanding.bundle_compiler_rt`in AYNI, ÖLÇÜLMÜŞ gerekçesi
    // (`b.addObject`nin `.kind == .obj` çıktıları İçİn `bundle_compiler_rt`
    // VARSAYILAN olarak `false`dır).
    noxrt_kernel.bundle_compiler_rt = true;
    // Faz F.4: GERÇEK bir derlemeyle ÖLÇÜLEREK bulundu — `kernel.zig`nin
    // `idtInstall()`ındaki `lidt (%[p])` inline-asm'i, Zig'in SELF-HOSTED
    // x86_64 backend'inin (VARSAYILAN, `-fllvm` OLMADAN) inline-asm
    // ayrıştırıcısı TARAFINDAN "invalid memory operand" İLE REDDEDİLİYOR —
    // LLVM backend'i (`use_llvm = true`) BU sözdizimini DOĞRU işliyor.
    // `x86_64`in `VaList`ı (`printf`nin `@cVaStart`ı İçİn) freestanding
    // OS'ta backend'DEN BAĞIMSIZ ÇALIŞTIĞINDAN (bkz. `std.builtin.VaList`,
    // KISIT SADECE `.uefi`/`.windows`e ÖZGÜ) BU değişiklik `printf`i ETKİLEMEZ.
    noxrt_kernel.use_llvm = true;
    noxrt_kernel.step.dependOn(&compile_swap_asm_kernel.step);
    const install_noxrt_kernel = b.addInstallFile(noxrt_kernel.getEmittedBin(), "lib/noxrt-freestanding-x86_64.o");
    b.getInstallStep().dependOn(&install_noxrt_kernel.step);

    // v2.0 madde 8 (bkz. plan dosyası §2): kamuya açık `--target` bayrağının
    // freestanding tarafı — HOST mimarisinden BAĞIMSIZ, SABİT x86_64/aarch64
    // zincirleri. `noxrt-freestanding-generic-*` İSİMLERİ BİLEREK `noxrt_
    // kernel`in `noxrt-freestanding-x86_64.o`SUNDAN (YUKARIDA, KERNEL-özgü,
    // `kernel.zig`yi force-ref eden `lib_freestanding_kernel.zig` kökünden)
    // AYRIŞTIRILIR — İKİSİ FARKLI kök dosyalardan (`lib_freestanding.zig`
    // vs `lib_freestanding_kernel.zig`) derlenen FARKLI nesnelerdir, AYNI
    // dosya adını PAYLAŞAMAZLAR. riscv64 İçİn zincir EKLENMEZ (`fiber.zig`nin
    // mimari kapısına çarpar — bkz. plan dosyasının araştırma notu).
    _ = addFreestandingRuntimeChain(b, optimize, .x86_64, "runtime/lib_freestanding.zig", "noxrt-freestanding-generic-x86_64");
    _ = addFreestandingRuntimeChain(b, optimize, .aarch64, "runtime/lib_freestanding.zig", "noxrt-freestanding-generic-aarch64");
    // v2.1.151 (TODO 1.11): QEMU `virt` çekirdek zincirleri (UART + çıkış + yığın havuzu; bkz. `runtime/freestanding/<arch>/`).
    _ = addFreestandingRuntimeChain(b, optimize, .aarch64, "runtime/lib_freestanding_kernel_aarch64.zig", "noxrt-freestanding-aarch64");
    _ = addFreestandingRuntimeChain(b, optimize, .riscv64, "runtime/lib_freestanding_kernel_riscv64.zig", "noxrt-freestanding-riscv64");

    // v2.0 madde 8: kamuya açık `--target` bayrağının hosted tarafı.
    // Sürüm varlığı hâlâ `macos-arm64`/`linux-x64`/`linux-arm64`/
    // `windows-x64`. `macos-x64` bir sürüm varlığı değil; Rosetta altında
    // çalıştırmak için derleyici hedefi.
    // NOT (BU turda GERÇEK bir derlemeyle ÖLÇÜLEREK bulundu): `.gnu` ABI'si
    // (glibc, VERSİYON PİNLENMEDEN) Zig'in VARSAYILAN, GENİŞ-uyumluluk
    // glibc TABANINDA `arc4random_buf`i (glibc 2.36'da EKLENDİ) TAŞIMIYOR —
    // "type 'void' not a function" İLE BAŞARISIZ oluyordu. Düzeltme:
    // `runtime/collections/dict.zig`/`stdlib_
    // shims/crypto.zig`, Linux'ta `arc4random_buf` YERİNE `std.c.getrandom`
    // KULLANACAK şekilde güncellendi (`getrandom` glibc'de ≥2.25 [2017]
    // İKEN, musl'da KOŞULSUZ gerçek bir implementasyona sahip — ÇOK DAHA
    // GENİŞ bir uyumluluk tabanı, native CI derlemeleriyle (glibc, dinamik)
    // AYNI ABI/bağlama biçimini KORUR).
    _ = addHostedRuntimeChain(b, optimize, .aarch64, .macos, .none, "noxrt-macos-arm64");
    _ = addHostedRuntimeChain(b, optimize, .x86_64, .macos, .none, "noxrt-macos-x64");
    _ = addHostedRuntimeChain(b, optimize, .x86_64, .linux, .gnu, "noxrt-linux-x64");
    _ = addHostedRuntimeChain(b, optimize, .aarch64, .linux, .gnu, "noxrt-linux-arm64");
    _ = addHostedRuntimeChain(b, optimize, .x86_64, .windows, .gnu, "noxrt-windows-x64");
    // v2.0.4: hosted riscv64. musl, qemu-user'ın sysroot'suz çalıştırabildiği
    // statik ikili için. Freestanding riscv64 zinciri yok (boot kanıtı yok).
    _ = addHostedRuntimeChain(b, optimize, .riscv64, .linux, .musl, "noxrt-linux-riscv64");

    // Mobil runtime nesneleri varsayılan kuruluma bağlı değildir. Üç masaüstü
    // CI'ı Xcode veya NDK istemez. `zig build mobile-rt` dördünü de üretir.
    const ios_min: std.Target.Query.OsVersion = .{ .semver = .{ .major = 17, .minor = 0, .patch = 0 } };
    const mobile_rt_step = b.step("mobile-rt", "Build noxrt objects for the four mobile triples");
    mobile_rt_step.dependOn(addMobileRuntimeChain(b, optimize, .{
        .cpu_arch = .aarch64,
        .os_tag = .ios,
        .abi = .none,
        .os_version_min = ios_min,
    }, "aarch64-ios-none", "arm64-apple-ios17.0", "iphoneos", "noxrt-ios-arm64"));
    const simulator_rt = addMobileRuntimeChain(b, optimize, .{
        .cpu_arch = .aarch64,
        .os_tag = .ios,
        .abi = .simulator,
        .os_version_min = ios_min,
    }, "aarch64-ios-simulator", "arm64-apple-ios17.0-simulator", "iphonesimulator", "noxrt-ios-simulator-arm64");
    mobile_rt_step.dependOn(simulator_rt);
    const android_arm64_rt = addMobileRuntimeChain(b, optimize, .{
        .cpu_arch = .aarch64,
        .os_tag = .linux,
        .abi = .android,
        .android_api_level = 29,
    }, "aarch64-linux-android", "aarch64-linux-android29", "", "noxrt-android-arm64");
    const android_x64_rt = addMobileRuntimeChain(b, optimize, .{
        .cpu_arch = .x86_64,
        .os_tag = .linux,
        .abi = .android,
        .android_api_level = 29,
    }, "x86_64-linux-android", "x86_64-linux-android29", "", "noxrt-android-x64");
    mobile_rt_step.dependOn(android_arm64_rt);
    mobile_rt_step.dependOn(android_x64_rt);
    // wasm çalışma zamanı nesneleri Debug derlemede de optimize (ReleaseSafe) üretilir: Asyncify gölge yığın çerçeveleri ve satır içi kararları optimizasyona bağlıdır
    // ve kullanıcıya giden çıktı hep optimizedir. Debug çalışma zamanı, yalnızca optimize derlemede görünen hataları (v2.0.84: swap çerçeve sızıntısı) gizlerdi.
    const wasm_optimize: std.builtin.OptimizeMode = if (optimize == .Debug) .ReleaseSafe else optimize;
    const wasm_rt_step = b.step("wasm-rt", "Build the noxrt object for wasm32-wasi");
    wasm_rt_step.dependOn(addWasmRuntimeChain(b, wasm_optimize, "runtime/lib_wasm.zig", "noxrt-wasm32-wasi", false, false, false));
    wasm_rt_step.dependOn(addWasmRuntimeChain(b, wasm_optimize, "runtime/lib_wasm_freestanding.zig", "noxrt-wasm32-freestanding", true, false, false));
    wasm_rt_step.dependOn(addWasmRuntimeChain(b, wasm_optimize, "runtime/lib_wasm.zig", "noxrt-wasm32-wasi-asyncify", false, true, false));
    wasm_rt_step.dependOn(addWasmRuntimeChain(b, wasm_optimize, "runtime/lib_wasm_freestanding.zig", "noxrt-wasm32-freestanding-asyncify", true, true, false));
    wasm_rt_step.dependOn(addWasmRuntimeChain(b, wasm_optimize, "runtime/lib_wasm.zig", "noxrt-wasm32-wasi-threads", false, true, true));
    wasm_rt_step.dependOn(addWasmRuntimeChain(b, wasm_optimize, "runtime/lib_wasm_freestanding.zig", "noxrt-wasm32-freestanding-threads", true, true, true));
    wasm_rt_step.dependOn(addWasmCompilerRt(b, "compiler-rt-wasm32", false));
    wasm_rt_step.dependOn(addWasmCompilerRt(b, "compiler-rt-wasm32-threads", true));
    const mobile_rt_simulator = b.step("mobile-rt-simulator", "Build the iOS simulator noxrt object");
    mobile_rt_simulator.dependOn(simulator_rt);
    const mobile_rt_android = b.step("mobile-rt-android", "Build the Android noxrt objects");
    mobile_rt_android.dependOn(android_arm64_rt);
    mobile_rt_android.dependOn(android_x64_rt);

    // `boot.S` (Multiboot1 header + 32-bit boot stub + long-mode geçişi +
    // GDT + ISR trambolinleri) — `noxrt_kernel_mod`nin PARÇASI DEĞİL, ayrı
    // derlenip `kernel_boot_x86_64_test.zig`nin KENDİ, SONRAKİ link adımında
    // (madde 9) DOĞRUDAN kullanılır (`swap_asm_o_path`nin AYNI, kaynak-
    // ağacı-İçİ nesne-dosyası konvansiyonu).
    const compile_boot_x86_64 = b.addSystemCommand(&.{
        b.graph.zig_exe,                             "cc",
        "-target",                                   "x86_64-freestanding-none",
        "-c",                                        "-o",
        "runtime/freestanding/x86_64/boot_x86_64.o", "runtime/freestanding/x86_64/boot.S",
    });
    b.getInstallStep().dependOn(&compile_boot_x86_64.step);
    const compile_boot_aarch64 = b.addSystemCommand(&.{
        b.graph.zig_exe,                               "cc",
        "-target",                                     "aarch64-freestanding-none",
        "-c",                                          "-o",
        "runtime/freestanding/aarch64/boot_aarch64.o", "runtime/freestanding/aarch64/boot.S",
    });
    b.getInstallStep().dependOn(&compile_boot_aarch64.step);
    const compile_boot_riscv64 = b.addSystemCommand(&.{
        b.graph.zig_exe,                       "cc",
        "-target",                             "riscv64-freestanding-none",
        "-mcmodel=medany",                     "-c",
        "-o",                                  "runtime/freestanding/riscv64/boot_riscv64.o",
        "runtime/freestanding/riscv64/boot.S",
    });
    b.getInstallStep().dependOn(&compile_boot_riscv64.step);

    // Faz O §P.1: `noxc`nin proje kökü DIŞINDAN çalıştırılabilmesi İÇİN
    // `stdlib/` ağacı da (`noxrt.o` İLE AYNI kurulum kökü altına,
    // `compiler/project.zig`nin `ResourceDirs`i İLE EŞLEŞECEK şekilde)
    // kurulur (bkz. project.zig'in belge notu).
    const install_stdlib = b.addInstallDirectory(.{
        .source_dir = b.path("stdlib"),
        .install_dir = .lib,
        .install_subdir = "nox/stdlib",
    });
    b.getInstallStep().dependOn(&install_stdlib.step);

    // Faz HH.4 (bkz. plan dosyası "build artifact izolasyonu"): PAYLAŞILAN
    // `zig-out/bin/noxc`/`zig-out/lib/noxrt.o`/`zig-out/lib/nox/stdlib`
    // yollarına HİÇ DOKUNMADAN (mevcut TÜM tüketiciler SIFIR değişiklikle
    // çalışmaya devam eder), HER `zig build` çağrısının KENDİ `-Doptimize`
    // moduna göre adlandırılmış, KALICI bir EK kopyası bırakılır —
    // `compiler/project.zig`nin ZATEN VAR OLAN `NOX_RESOURCE_DIR` ortam
    // değişkeni (bkz. `resolveResourceDirs`) bu dizini DOĞRUDAN bir
    // kaynak-kökü olarak kabul eder (ör. `NOX_RESOURCE_DIR=$PWD/zig-out/
    // release-fast zig-out/release-fast/bin/noxc build --release ...`).
    // Bu, BU OTURUMDA İKİ KEZ yaşanan GERÇEK bir kontaminasyon hatasını
    // (bir ReleaseFast ölçümünün SONRADAN, İLGİSİZ bir `zig build test`
    // [Debug] çağrısıyla SESSİZCE bozulması) kalıcı olarak çözer.
    const mode_slug = optimizeModeSlug(optimize);
    const install_noxrt_tagged = b.addInstallFile(noxrt.getEmittedBin(), b.fmt("{s}/lib/noxrt.o", .{mode_slug}));
    const install_stdlib_tagged = b.addInstallDirectory(.{
        .source_dir = b.path("stdlib"),
        .install_dir = .prefix,
        .install_subdir = b.fmt("{s}/lib/nox/stdlib", .{mode_slug}),
    });
    b.getInstallStep().dependOn(&install_noxrt_tagged.step);
    b.getInstallStep().dependOn(&install_stdlib_tagged.step);
    if (target.result.os.tag == .windows) {
        const install_swap_asm_tagged = b.addInstallFile(b.path(swap_asm_o_path), b.fmt("{s}/lib/swap_asm.o", .{mode_slug}));
        install_swap_asm_tagged.step.dependOn(&compile_swap_asm.step);
        b.getInstallStep().dependOn(&install_swap_asm_tagged.step);
    }

    // ---- Benchmark suite (bkz. benchmarks/run.zig) ----
    //
    // `noxc`/`noxrt.o` KENDİSİNİ derlemek için kullanır (yeni bir alt süreç
    // olarak `zig-out/bin/noxc`'yi çağırır), bu yüzden bu ikilinin önceden
    // kurulmuş olmasına bağımlıdır — proje kökünden çalıştırılmalıdır
    // (`.nox` dosya yolları ve `zig-out/...` yolları göreli).
    const noxbench_mod = b.createModule(.{
        .root_source_file = b.path("benchmarks/run.zig"),
        .target = target,
        .optimize = optimize,
    });
    const noxbench = b.addExecutable(.{
        .name = "noxbench",
        .root_module = noxbench_mod,
    });
    const run_noxbench = b.addRunArtifact(noxbench);
    run_noxbench.step.dependOn(b.getInstallStep());
    const bench_step = b.step("bench", "Nox benchmark takımını çalıştır");
    bench_step.dependOn(&run_noxbench.step);

    // ---- `nox.http.serve` verim (throughput) ölçümü (bkz. benchmarks/
    // http_bench.zig) — `noxbench`den AYRI bir adım: burada ölçülen şey tek
    // bir sürecin duvar-saati süresi DEĞİL, UZUN SÜRE çalışan bir sunucunun
    // GERÇEK eşzamanlı ağ isteklerini işleme HIZIdır ----
    const http_bench_mod = b.createModule(.{
        .root_source_file = b.path("benchmarks/http_bench.zig"),
        .target = target,
        .optimize = optimize,
    });
    const http_bench = b.addExecutable(.{
        .name = "noxhttpbench",
        .root_module = http_bench_mod,
    });
    const run_http_bench = b.addRunArtifact(http_bench);
    run_http_bench.step.dependOn(b.getInstallStep());
    const bench_http_step = b.step("bench-http", "nox.http.serve verim ölçümünü çalıştır");
    bench_http_step.dependOn(&run_http_bench.step);

    const test_step = b.step("test", "Tüm unit ve golden testleri çalıştır");
    // codegen golden testleri, üretilen binary'leri `zig-out/lib/noxrt.o`'ya
    // karşı linklemek için bu adımın önceden tamamlanmış olmasına ihtiyaç duyar.
    test_step.dependOn(&install_noxrt.step);
    if (swap_asm_install_step) |swap_step| test_step.dependOn(swap_step);
    // Faz R.3+F.1 tamamlama: `noxrt-freestanding.o`nun HER `zig build test`
    // çağrısında GERÇEKTEN derlendiğinden emin olmak İçİn (bkz. yukarıdaki
    // `install_noxrt_freestanding`nin belge notu — F.0.7'nin manuel
    // doğrulamasını KALICI bir regresyon KORUMASINA çevirir).
    test_step.dependOn(&install_noxrt_freestanding.step);
    // Aşama 7.1 (v2.2.211): runtime `NOXRT-ABI` damgası uçtan uca (doğru damga bağlanır; bozuk/eksik damga açık hata). v2.4.0: derleyici
    // gerektirdiğinden `zig build test`ten (yalnız çalışma zamanı + Zig birim testleri, Debug) ayrıldı; `zig build rt-stamp-e2e` ile ya da
    // `scripts/test-fast.sh` / CI'da kurulu Nox derleyicisinden sonra `sh scripts/rt_stamp_e2e.sh` ile koşar.
    const rt_stamp_e2e = b.addSystemCommand(&.{ "sh", "scripts/rt_stamp_e2e.sh" });
    rt_stamp_e2e.has_side_effects = true;
    rt_stamp_e2e.step.dependOn(noxc_nox_step);
    b.step("rt-stamp-e2e", "Runtime NOXRT-ABI damgası uçtan uca (Nox derleyicisini de derler)").dependOn(&rt_stamp_e2e.step);
    // Faz HH.4: `zig build test`nin KENDİSİ de PAYLAŞILAN yolları YENİDEN
    // KURDUĞUNDAN (test_step, `b.getInstallStep()`DEN BAĞIMSIZ KENDİ
    // bağımlılıklarını taşır) — kontaminasyon senaryosunun İKİNCİ YARISINI
    // (`zig build test` çağrısının KENDİSİ) da kapsamak İçİn, YUKARIDAKİ
    // etiketli adımlar BURAYA da bağlanır (bkz. plan dosyası "build
    // artifact izolasyonu").
    test_step.dependOn(&install_noxrt_tagged.step);
    // Faz R.3 (bkz. docs/uretim-hazirlik-analizi.md): `install_stdlib`
    // ÖNCEDEN yalnızca `b.getInstallStep()`e (varsayılan `zig build` hedefi)
    // bağlıydı, `test_step`e DEĞİL — `zig build test`, `zig-out/lib/nox/
    // stdlib/`nin `zig-out`u TAMAMEN silmeden ÖNCEKİ bir `zig build`
    // çalışmasından KALMA olmasına SESSİZCE güveniyordu (GERÇEK bir hata,
    // temiz bir `zig-out` üzerinde `zig build test` doğrudan çalıştırıldığında
    // `stdlib/nox/core.nox: FileNotFound` ile ORTAYA ÇIKAR — Faz R.3'ün
    // Docker doğrulaması SIRASINDA GERÇEKTEN yakalandı).
    test_step.dependOn(&install_stdlib.step);
    // Faz HH.4: bkz. yukarıdaki `install_noxrt_tagged`in belge notu.
    test_step.dependOn(&install_stdlib_tagged.step);

    // Zig runtime'ının kendi içindeki testler (bkz. runtime/alloc/asap.zig).
    // Windows'ta `noxrt_mod`a `addObjectFile` EKLENMEZ: COFF `build-obj`
    // ham nesne varken Zig kodunu sessizce atar (Faz LL.6). Test ikilisi
    // ise `nox_swap_context`i bağlamak zorunda; bu yüzden AYRI bir modül.
    const noxrt_test_mod = if (target.result.os.tag == .windows) blk: {
        const m = b.createModule(.{
            .root_source_file = b.path("runtime/lib.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = &.{
                .{ .name = "wasm_bridge", .module = wasm_bridge_mod },
                .{ .name = "abi_layout", .module = abi_layout_mod },
                .{ .name = "diag_sink", .module = diag_sink_mod },
            },
        });
        m.addObjectFile(b.path(swap_asm_o_path));
        break :blk m;
    } else noxrt_mod;
    // v2.2.2: iOS/Android'in saf Zig PostgreSQL istemcisi (istemci tarafı zaman aşımı/iptal) masaüstünde GERÇEK PostgreSQL'e karşı. PostgreSQL ikilileri (initdb/postgres) yoksa test atlanır.
    const pg_mobile_test_mod = b.createModule(.{
        .root_source_file = b.path("runtime/pg_mobile_test_root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "abi_layout", .module = abi_layout_mod },
            .{ .name = "diag_sink", .module = diag_sink_mod },
        },
    });
    pg_mobile_test_mod.addObjectFile(b.path(swap_asm_pure_o_path)); // `nox_swap_context` (fiber bağlam değiştirme); v2.2.122: bariyersiz nesne (çalışma zamanı yok)
    const pg_mobile_test = b.addTest(.{ .root_module = pg_mobile_test_mod });
    pg_mobile_test.step.dependOn(&compile_swap_asm_pure.step);
    test_step.dependOn(&addTimedTestRun(b, pg_mobile_test, win_test_timeout_s).step);
    const pg_mobile_test_step = b.step("pg-mobile-test", "Saf Zig (iOS/Android) PostgreSQL istemcisinin zaman aşımı/iptal testini gerçek PostgreSQL'e karşı çalıştırır (initdb/postgres yoksa atlanır)");
    pg_mobile_test_step.dependOn(&addTimedTestRun(b, pg_mobile_test, win_test_timeout_s).step);

    // v2.1.66: `-Druntime-test-filter=<alt dize>` + `zig build runtime-test` yalnızca runtime birim testlerini (shim'ler dahil) süzerek çalıştırır.
    const runtime_test_filter = b.option([]const u8, "runtime-test-filter", "runtime-test adımında yalnızca adı bu alt dizeyi içeren testleri çalıştır");
    const noxrt_test = b.addTest(.{ .root_module = noxrt_test_mod, .filters = if (runtime_test_filter) |f| b.dupeStrings(&.{f}) else &.{} });
    noxrt_test.step.dependOn(&compile_swap_asm.step);
    test_step.dependOn(&addTimedTestRun(b, noxrt_test, win_test_timeout_s).step);
    const runtime_test_step = b.step("runtime-test", "Yalnızca runtime birim testleri (-Druntime-test-filter=<ad> ile süzülebilir)");
    runtime_test_step.dependOn(&addTimedTestRun(b, noxrt_test, win_test_timeout_s).step);
    // Faz MN.8: `worker-pool-test`/`async-rt-test` İLE AYNI desen — SADECE
    // `noxrt_test`i (pool_bridge.zig/scheduler.zig/http_server.zig DAHİL
    // TÜM Zig-seviyesi runtime testleri) TAM takımın 700+ saniyelik golden/
    // codegen fixture'larını BEKLEMEDEN hızlı yineleme İçİn.
    const noxrt_test_step = b.step("noxrt-test", "Yalnızca noxrt_test'i (runtime/ altındaki TÜM Zig-seviyesi testler) çalıştırır (hızlı yineleme İçİn)");
    noxrt_test_step.dependOn(&addTimedTestRun(b, noxrt_test, win_test_timeout_s).step);

    // v2.0 madde 9 (bkz. plan dosyası "Freestanding Allocator ABI"):
    // `lib_freestanding.zig`, `noxrt_freestanding_mod`/`noxrt_kernel_mod`
    // ÜZERİNDEN SADECE freestanding-OS hedeflerine (host'ta ÇALIŞTIRILAMAZ)
    // derleniyordu — `nox_allocator_install`/`kernel_vtable` mekanizmasını
    // GERÇEK bir QEMU/kernel GEREKMEDEN sınamak İçİn, `noxrt_freestanding_
    // mod`nin AYNI "kendi bağımsız target/abi_layout/diag_sink" deseni, AMA
    // OS freestanding DEĞİL — host'un KENDİSİ (native, `zig test` İLE
    // DOĞRUDAN ÇALIŞTIRILABİLİR) bir kök. `dict.zig`nin `secureRandomBuf`ı
    // (hosted OS dalında `std.c.arc4random_buf`/`getrandom` ÇAĞIRDIĞINDAN)
    // `link_libc = true` GEREKTİRİR (`noxrt_mod`nin AYNI Faz R.1 gerekçesi).
    const alloc_abi_target = b.resolveTargetQuery(.{});
    const abi_layout_mod_alloc = b.createModule(.{
        .root_source_file = b.path("shared/abi_layout.zig"),
        .target = alloc_abi_target,
        .optimize = optimize,
    });
    const diag_sink_mod_alloc = b.createModule(.{
        .root_source_file = b.path("runtime/errors/diag_sink.zig"),
        .imports = &.{.{ .name = "test_tuning", .module = tuningModule(b) }},
        .target = alloc_abi_target,
        .optimize = optimize,
    });
    // `noxrt_test`in `noxrt_mod`u DOĞRUDAN test ETTİĞİ (root_module =
    // tested file'ın KENDİSİ) AYNI desen — `g_kernel_alloc_fn`/`g_kernel_
    // heap_backing`/`kernel_vtable` dosya-ÖZEL (pub OLMAYAN) OLDUĞUNDAN,
    // testler `lib_freestanding.zig`nin KENDİ İÇİNDE (`test "..." {...}`
    // bloğu OLARAK) yaşamalı — AYRI bir dış test dosyası bu duruma HİÇ
    // erişemezdi.
    const alloc_abi_test_mod = b.createModule(.{
        .root_source_file = b.path("runtime/lib_freestanding.zig"),
        .target = alloc_abi_target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "abi_layout", .module = abi_layout_mod_alloc },
            .{ .name = "diag_sink", .module = diag_sink_mod_alloc },
        },
    });
    const alloc_abi_swap_arch: enum { aarch64, x86_64 } = switch (alloc_abi_target.result.cpu.arch) {
        .aarch64 => .aarch64,
        .x86_64 => .x86_64,
        else => @panic("runtime/async_rt şu an yalnızca aarch64/x86-64 hedeflerini destekler"),
    };
    const alloc_abi_swap_src, const alloc_abi_swap_o_path = switch (alloc_abi_swap_arch) {
        .aarch64 => .{ "runtime/async_rt/swap_aarch64.S", "runtime/async_rt/swap_aarch64_alloc_abi.o" },
        .x86_64 => .{ "runtime/async_rt/swap_x86_64.S", "runtime/async_rt/swap_x86_64_alloc_abi.o" },
    };
    // v2.2.123: kök `lib_freestanding.zig` `runtime/host.zig`i içermez; Windows'ta UR-015 bariyeri (`nox_host_guarded`) bağlanamaz → bariyersiz derle.
    const compile_alloc_abi_swap_asm = b.addSystemCommand(&.{
        "cc", "-DNOX_NO_HOST_GUARD", "-c", "-o", alloc_abi_swap_o_path, alloc_abi_swap_src,
    });
    alloc_abi_test_mod.addObjectFile(b.path(alloc_abi_swap_o_path));
    addLibdeflate(b, alloc_abi_test_mod, alloc_abi_target.result.cpu.arch, alloc_abi_target.result.os.tag);
    const alloc_abi_test = b.addTest(.{ .root_module = alloc_abi_test_mod });
    // `addFreestandingRuntimeChain`nin AYNI, ÖLÇÜLMÜŞ gerekçesi —
    // `lib_freestanding.zig`nin `printfReal`i x86_64'te (OS'tan BAĞIMSIZ,
    // SADECE `builtin.cpu.arch`e bağlı) self-hosted backend'in reddettiği
    // bir varargs fonksiyonu.
    if (alloc_abi_swap_arch == .x86_64) alloc_abi_test.use_llvm = true;
    alloc_abi_test.step.dependOn(&compile_alloc_abi_swap_asm.step);
    test_step.dependOn(&addTimedTestRun(b, alloc_abi_test, win_test_timeout_s).step);
    const alloc_abi_test_step = b.step("alloc-abi-test", "Yalnızca freestanding allocator ABI'sinin (nox_allocator_install) host-natif testini çalıştırır (hızlı yineleme İçİn)");
    alloc_abi_test_step.dependOn(&addTimedTestRun(b, alloc_abi_test, win_test_timeout_s).step);

    // Aşama 7.4 (v2.2.218–221): codegen golden testleri Nox koşucusunda (`tests/suites/*.suite`); `hostLinkArgv` birim testi bindgen testine taşındı.

    // ---- Faz 13: WASM köprüsü uyumluluk testi ----
    //
    // AGENTS.md §11: gömülü WASM runtime seçimi olarak NATIF bir Zig
    // yorumlayıcısı seçildi (wasmtime/wasmer yerine) — bu, üçüncü bir yeni
    // sistem bağımlılığı eklemeden (QBE'den sonra) kendi kendine
    // yeten bir çözüm sağlar. Test fixture'ı, `zig`in KENDİSİYLE (zaten
    // zorunlu bir araç) `wasm32-freestanding` hedefine derlenmiş GERÇEK bir
    // `.wasm` ikilisidir — WABT/wasmtime gibi ek bir araç GEREKMEZ.
    const wasm_bridge_test = b.addTest(.{ .root_module = wasm_bridge_mod });
    test_step.dependOn(&addTimedTestRun(b, wasm_bridge_test, win_test_timeout_s).step);

    // Faz X.2: `wasm_bridge.module.parse`nin fuzz hedefi (bkz. tests/fuzz/
    // wasm_parser_fuzz.zig'in modül üstü notu) — `wasm_bridge_mod`ü
    // DOĞRUDAN İTHAL EDEN, `wasm_bridge_test`ten AYRI bir hedef (`module.
    // zig`nin KENDİ gömülü testlerinden AYRI tutulur, çünkü BU dosya
    // `tests/fuzz/`nin KENDİSİNDE yaşamalıdır — görev tanımının AÇIKÇA
    // istediği KONUM).
    const wasm_fuzz_mod = b.createModule(.{
        .root_source_file = b.path("tests/fuzz/wasm_parser_fuzz.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "wasm_bridge", .module = wasm_bridge_mod },
        },
    });
    const wasm_fuzz_test = b.addTest(.{ .root_module = wasm_fuzz_mod });
    test_step.dependOn(&addTimedTestRun(b, wasm_fuzz_test, win_test_timeout_s).step);

    const wasm_out_path = "tests/compat/wasm_ext/addone.wasm";
    const compile_wasm = b.addSystemCommand(&.{
        b.graph.zig_exe,
        "build-exe",
        "tests/compat/wasm_ext/addone.zig",
        "-target",
        "wasm32-freestanding",
        "-fno-entry",
        "--export=add_one",
        "--export=add_two",
        "-OReleaseSmall",
        b.fmt("-femit-bin={s}", .{wasm_out_path}),
    });

    const wasm_build_options = b.addOptions();
    wasm_build_options.addOption([]const u8, "addone_wasm_path", pathFromRootCompat(b, wasm_out_path));

    const wasm_compat_mod = b.createModule(.{
        .root_source_file = b.path("tests/compat/wasm_tier0_test.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "wasm_bridge", .module = wasm_bridge_mod },
            .{ .name = "build_options", .module = wasm_build_options.createModule() },
        },
    });
    const wasm_compat_test = b.addTest(.{ .root_module = wasm_compat_mod });
    wasm_compat_test.step.dependOn(&compile_wasm.step);
    test_step.dependOn(&addTimedTestRun(b, wasm_compat_test, win_test_timeout_s).step);
    const wasm_ops_mod = b.createModule(.{
        .root_source_file = b.path("tests/compat/wasm_ops_test.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "wasm_bridge", .module = wasm_bridge_mod },
        },
    });
    const wasm_ops_test = b.addTest(.{ .root_module = wasm_ops_mod });
    const wasm_simd_mod = b.createModule(.{
        .root_source_file = b.path("tests/compat/wasm_simd_test.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "wasm_bridge", .module = wasm_bridge_mod },
        },
    });
    const wasm_simd_test = b.addTest(.{ .root_module = wasm_simd_mod });
    const wasm_atomics_mod = b.createModule(.{
        .root_source_file = b.path("tests/compat/wasm_atomics_test.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "wasm_bridge", .module = wasm_bridge_mod },
        },
    });
    const wasm_atomics_test = b.addTest(.{ .root_module = wasm_atomics_mod });
    const wasm_threads_mod = b.createModule(.{
        .root_source_file = b.path("tests/compat/wasm_threads_test.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "wasm_bridge", .module = wasm_bridge_mod },
        },
    });
    const wasm_threads_test = b.addTest(.{ .root_module = wasm_threads_mod });
    const wasm_interp_mod = b.createModule(.{
        .root_source_file = b.path("tests/compat/wasm_interp_test.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "wasm_bridge", .module = wasm_bridge_mod },
        },
    });
    const wasm_interp_test = b.addTest(.{ .root_module = wasm_interp_mod });
    const wasm_programs_mod = b.createModule(.{
        .root_source_file = b.path("tests/compat/wasm_programs_test.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "wasm_bridge", .module = wasm_bridge_mod },
        },
    });
    const wasm_programs_test = b.addTest(.{ .root_module = wasm_programs_mod });
    test_step.dependOn(&addTimedTestRun(b, wasm_programs_test, win_test_timeout_s).step);
    test_step.dependOn(&addTimedTestRun(b, wasm_interp_test, win_test_timeout_s).step);
    test_step.dependOn(&addTimedTestRun(b, wasm_ops_test, win_test_timeout_s).step);
    test_step.dependOn(&addTimedTestRun(b, wasm_simd_test, win_test_timeout_s).step);
    test_step.dependOn(&addTimedTestRun(b, wasm_atomics_test, win_test_timeout_s).step);
    test_step.dependOn(&addTimedTestRun(b, wasm_threads_test, win_test_timeout_s).step);
    const wasm_bridge_test_step = b.step("wasm-bridge-test", "Yalnızca WASM köprüsü testlerini çalıştırır (birim + uyumluluk + farksal)");
    wasm_bridge_test_step.dependOn(&addTimedTestRun(b, wasm_bridge_test, win_test_timeout_s).step);
    wasm_bridge_test_step.dependOn(&addTimedTestRun(b, wasm_compat_test, win_test_timeout_s).step);
    wasm_bridge_test_step.dependOn(&addTimedTestRun(b, wasm_ops_test, win_test_timeout_s).step);
    wasm_bridge_test_step.dependOn(&addTimedTestRun(b, wasm_simd_test, win_test_timeout_s).step);
    wasm_bridge_test_step.dependOn(&addTimedTestRun(b, wasm_atomics_test, win_test_timeout_s).step);
    wasm_bridge_test_step.dependOn(&addTimedTestRun(b, wasm_threads_test, win_test_timeout_s).step);
    wasm_bridge_test_step.dependOn(&addTimedTestRun(b, wasm_fuzz_test, win_test_timeout_s).step);
    wasm_bridge_test_step.dependOn(&addTimedTestRun(b, wasm_interp_test, win_test_timeout_s).step);
    wasm_bridge_test_step.dependOn(&addTimedTestRun(b, wasm_programs_test, win_test_timeout_s).step);

    // Aşama 7.4c/d (v2.2.221): `extern def` (extern_ffi) ve `@ffi.callback` (ffi_callback_golden) testleri Nox koşucusunda
    // (`tests/compat/clients/extern_ffi.py`, C yardımcıları `tests/compat/c_ext/*.c`; eski `zig_ext/util.zig` → `c_ext/util.c`).
    // Aşama 7.6: `noxc bindgen` uçtan uca testi (eski `tests/golden/bindgen_golden_test.zig`) → `tests/compat/clients/bindgen.py` (Nox koşucusu, compat.suite).

    // Aşama 7.4c (v2.2.221): `http_stdlib_golden` → `tests/compat/clients/http_client.py`; search/upgrade/publish → `tests/cli/cases/*.clitest` (7.4b-2b).

    // HTTP/2 çerçeve + HPACK katmanı (v2.0.127): derleyici modülünden bağımsız, yalnızca std — HPACK fuzz hedefi bununla kurulur.
    const http2_mod = b.createModule(.{
        .root_source_file = b.path("runtime/stdlib_shims/http2.zig"),
        .target = target,
        .optimize = optimize,
    });
    // v2.0.180 (Faz 11.4c): HPACK/Huffman çözücüsünün fuzz hedefi (bkz. tests/fuzz/hpack_fuzz.zig): yalnızca std + `http2` modülü.
    const hpack_fuzz_mod = b.createModule(.{
        .root_source_file = b.path("tests/fuzz/hpack_fuzz.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "http2", .module = http2_mod },
        },
    });
    const hpack_fuzz_test = b.addTest(.{ .root_module = hpack_fuzz_mod });
    test_step.dependOn(&addTimedTestRun(b, hpack_fuzz_test, win_test_timeout_s).step);
    // MySQL protokol ayrıştırıcıları (sunucudan gelen baytlar): yalnızca std + `mysql_proto` modülü.
    const mysql_proto_mod = b.createModule(.{
        .root_source_file = b.path("runtime/stdlib_shims/mysql_proto.zig"),
        .target = target,
        .optimize = optimize,
    });
    const mysql_fuzz_mod = b.createModule(.{
        .root_source_file = b.path("tests/fuzz/mysql_proto_fuzz.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "mysql_proto", .module = mysql_proto_mod },
        },
    });
    const mysql_fuzz_test = b.addTest(.{ .root_module = mysql_fuzz_mod });
    test_step.dependOn(&addTimedTestRun(b, mysql_fuzz_test, win_test_timeout_s).step);
    const hpack_fuzz_step = b.step("hpack-fuzz-test", "Yalnızca stdlib protokol ayrıştırıcılarının (HPACK/Huffman, MySQL) fuzz hedeflerini ve deterministik taramalarını çalıştırır");
    hpack_fuzz_step.dependOn(&addTimedTestRun(b, hpack_fuzz_test, win_test_timeout_s).step);
    hpack_fuzz_step.dependOn(&addTimedTestRun(b, mysql_fuzz_test, win_test_timeout_s).step);
    // Aşama 7.4c (v2.2.221): `http_serve*`/router/multicore/tls/ws compat testleri Nox koşucusunda (`tests/suites/compat.suite`, Python istemcileri `tests/compat/clients/`).

    // ---- Faz 21 standalone testleri (`runtime/async_rt`, `noxrt.o`dan
    // BAĞIMSIZ doğrulama — bkz. bu dosyanın başındaki `compile_swap_asm`) ----
    const fiber_test_mod = b.createModule(.{
        .root_source_file = b.path("runtime/async_rt/fiber.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "diag_sink", .module = diag_sink_mod },
        },
    });
    fiber_test_mod.addObjectFile(b.path(swap_asm_pure_o_path));
    const fiber_test = b.addTest(.{ .root_module = fiber_test_mod });
    fiber_test.step.dependOn(&compile_swap_asm_pure.step);
    test_step.dependOn(&addTimedTestRun(b, fiber_test, win_test_timeout_s).step);

    // ---- Planlanan Faz 21, aşama 2: zamanlayıcı + Task[T] ----
    //
    // `scheduler.zig`, `fiber.zig`yi içe aktardığından (transitively) AYNI
    // `nox_swap_context` sembolüne ihtiyaç duyar — aynı derlenmiş nesne
    // dosyası burada da bağlanır.
    const scheduler_test_mod = b.createModule(.{
        .root_source_file = b.path("runtime/async_rt/scheduler.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "diag_sink", .module = diag_sink_mod },
        },
    });
    scheduler_test_mod.addObjectFile(b.path(swap_asm_pure_o_path));
    const scheduler_test = b.addTest(.{ .root_module = scheduler_test_mod });
    scheduler_test.step.dependOn(&compile_swap_asm_pure.step);
    test_step.dependOn(&addTimedTestRun(b, scheduler_test, win_test_timeout_s).step);

    // ---- Planlanan Faz 21, aşama 3: Channel[T] + deadlock tespiti ----
    const channel_test_mod = b.createModule(.{
        .root_source_file = b.path("runtime/async_rt/channel.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "diag_sink", .module = diag_sink_mod },
        },
    });
    channel_test_mod.addObjectFile(b.path(swap_asm_pure_o_path));
    const channel_test = b.addTest(.{ .root_module = channel_test_mod });
    channel_test.step.dependOn(&compile_swap_asm_pure.step);
    test_step.dependOn(&addTimedTestRun(b, channel_test, win_test_timeout_s).step);

    // ---- D.0: Async I/O reaktörü (kqueue) + non-blocking soket ilkelleri
    // (bkz. nox-teknik-spesifikasyon.md §3.29) — `io.zig`, `scheduler.zig`
    // (dolayısıyla `fiber.zig`) aracılığıyla AYNI `nox_swap_context`e
    // ihtiyaç duyar. `io_reactor.zig`nin KENDİ testleri `scheduler_test`
    // (yukarı, transitif import yoluyla) TARAFINDAN ZATEN çalıştırılıyor —
    // burada YALNIZCA `io.zig`nin KENDİ (henüz başka hiçbir dosya tarafından
    // içe aktarılmayan) testleri için ayrı bir hedef gerekir.
    const io_test_mod = b.createModule(.{
        .root_source_file = b.path("runtime/async_rt/io.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "diag_sink", .module = diag_sink_mod },
        },
    });
    io_test_mod.addObjectFile(b.path(swap_asm_pure_o_path));
    const io_test = b.addTest(.{ .root_module = io_test_mod });
    io_test.step.dependOn(&compile_swap_asm_pure.step);
    test_step.dependOn(&addTimedTestRun(b, io_test, win_test_timeout_s).step);

    // Faz LL.2/LL.3 (bkz. nox-teknik-spesifikasyon.md §3.71): `fiber_test`/
    // `scheduler_test`/`channel_test`/`io_test` (yukarıda) `runtime/
    // stdlib_shims`e (os/fs/http gibi HENÜZ Windows'a taşınmamış dosyalara)
    // HİÇ BAĞIMLI DEĞİL — yalnızca `swap_asm_o_path`e (bu derlemenin
    // `.S` dosyasına) VE birbirlerine bağımlılar. Bu YÜZDEN `noxrt`in
    // TAMAMI (dolayısıyla TÜM stdlib_shims'in Windows'a taşınmasını)
    // BEKLEMEDEN, YALNIZCA fiber/reaktör/zamanlayıcı katmanının Windows'ta
    // GERÇEKTEN çalıştığını doğrulayan İZOLE bir adım — `windows-frontend`
    // CI işinin `zig build async-rt-test` İLE çağırdığı TAM OLARAK budur.
    const async_rt_test_step = b.step("async-rt-test", "Yalnızca runtime/async_rt testlerini çalıştırır (stdlib_shims'e bağımlı DEĞİL)");
    async_rt_test_step.dependOn(&addTimedTestRun(b, fiber_test, win_test_timeout_s).step);
    async_rt_test_step.dependOn(&addTimedTestRun(b, scheduler_test, win_test_timeout_s).step);
    async_rt_test_step.dependOn(&addTimedTestRun(b, channel_test, win_test_timeout_s).step);
    async_rt_test_step.dependOn(&addTimedTestRun(b, io_test, win_test_timeout_s).step);

    // Faz MN.3b: `worker_pool.zig`nin KENDİ eşzamanlı stres testi — `noxrt`in
    // TAMAMINI (TÜM stdlib_shims) BEKLEMEDEN hızlı yineleme İçİn AYRI, DAR
    // bir hedef (`fiber_test`/`scheduler_test` İLE AYNI desen, TEK FARKLA:
    // `arc.zig`/`cycle_detector.zig` `abi_layout`e ihtiyaç duyar). `test_step`e
    // de eklenir (tam regresyonun BİR PARÇASI olsun diye).
    const worker_pool_test_mod = b.createModule(.{
        .root_source_file = b.path("runtime/worker_pool_test_root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "abi_layout", .module = abi_layout_mod },
            .{ .name = "diag_sink", .module = diag_sink_mod },
        },
    });
    worker_pool_test_mod.addObjectFile(b.path(swap_asm_pure_o_path));
    const worker_pool_test = b.addTest(.{ .root_module = worker_pool_test_mod });
    worker_pool_test.step.dependOn(&compile_swap_asm_pure.step);
    const worker_pool_test_step = b.step("worker-pool-test", "Yalnızca Faz MN.3b'nin worker_pool.zig testini çalıştırır (hızlı yineleme İçİn)");
    worker_pool_test_step.dependOn(&addTimedTestRun(b, worker_pool_test, win_test_timeout_s).step);
    test_step.dependOn(&addTimedTestRun(b, worker_pool_test, win_test_timeout_s).step);

    // v1.31.0 (bkz. plan dosyası "Eşzamanlılık stres-test altyapısı"):
    // `worker_pool.zig`nin ZATEN kanıtlanmış İKİ 20-tekrarlı çapraz-worker
    // stres testini (Channel/Task await_()) ÇOK DAHA FAZLA tur İLE
    // çalıştıran, GERÇEKTEN opt-in bir hedef — AYNI `worker_pool_test`
    // ikilisini (YUKARIDA ZATEN derlenmiş) YENİDEN KULLANIR, SADECE
    // `NOX_STRESS_ROUNDS` ortam değişkenini `worker_pool.zig`nin
    // `stressRoundsFromEnv`inin okuyacağı ŞEKİLDE AYARLAR. BİLİNÇLİ:
    // `test_step.dependOn(...)` YOK — bu, deponun İLK GERÇEKTEN opt-in
    // (varsayılan `zig build test`in PARÇASI OLMAYAN) test hedefidir; HER
    // push'ta çalışan hızlı paketi YAVAŞLATMADAN, gecelik bir CI cron
    // işinin (`.github/workflows/stress.yml`) çağırması İçİndir.
    const stress_rounds = b.option(usize, "stress-rounds", "stress-test adımının çapraz-worker Channel/Task stres tur sayısı (varsayılan: 2000)") orelse 2000;
    const stress_run = addTimedTestRun(b, worker_pool_test, win_test_timeout_s);
    stress_run.setEnvironmentVariable("NOX_STRESS_ROUNDS", b.fmt("{d}", .{stress_rounds}));
    const stress_test_step = b.step("stress-test", "worker_pool.zig'in çapraz-worker Channel/Task stres testlerini ÇOK DAHA FAZLA tur (-Dstress-rounds, varsayılan 2000) İLE çalıştırır — opt-in, YAVAŞ, 'test' adımının PARÇASI DEĞİL");
    stress_test_step.dependOn(&stress_run.step);

    // Aşama 7.4c (v2.2.221): `http-soak-test` / `concurrency-torture[2]-test` Nox koşucusuna taşındı: `sh scripts/nox_test.sh --suite stress`
    // (opt-in paket `tests/suites/stress.suite`; ölçek NOX_SOAK_SECONDS / NOX_TORTURE[2]_SEED_COUNT / NOX_TORTURE[2]_TASKS ortamından).

    // Aşama 7.4d (v2.2.221): ikili üzerinden çalışan golden testleri Nox koşucusunda — `--target` bayrakları
    // (`tests/compat/clients/targets.py`), freestanding bağlama + x86_64/aarch64/riscv64 QEMU çekirdek önyüklemesi + dogfood korpusu
    // (`freestanding.py`), wasm hedefleri/sürücüleri ve tarayıcı ön yüzü paritesi (`wasm.py`): `tests/suites/targets.suite`.
    // Tüm wasm korpusu: `python3 scripts/wasm_corpus.py`. Bu testlerin girdileri (freestanding çekirdek nesneleri, wasm çalışma zamanları,
    // `noxc-frontend.wasm`) kurulum adımlarıyla üretilmeye devam eder.

    // v2.0.171: ReleaseFast WASM çalışma zamanı ayrı bir kökte (`zig-out/wasm-rt-fast`): yalnızca ReleaseFast çerçeve yerleşiminde görünen
    // Asyncify gölge yığın hatasının (bkz. `asyncify.HOST_RESERVE`) regresyon koruması. `wasm.py postgres_releasefast_rt` bu kökü kullanır
    // (`NOX_RESOURCE_DIR`); yoksa atlanır.
    const wasm_fast_rt = addWasmRuntimeChainTo(b, .ReleaseFast, "runtime/lib_wasm_freestanding.zig", "noxrt-wasm32-freestanding-asyncify", true, true, false, "wasm-rt-fast/lib");
    const wasm_fast_stdlib = b.addInstallDirectory(.{
        .source_dir = b.path("stdlib"),
        .install_dir = .prefix,
        .install_subdir = "wasm-rt-fast/lib/nox/stdlib",
    });
    // 7.2c: bu kökün de bağlama tarifi olmalı (yalnız kendi varyantı).
    const wasm_fast_sysroot = b.addSystemCommand(&.{ if (builtin.os.tag == .windows) "python" else "python3", "scripts/gen_sysroots.py", "--zig", b.graph.zig_exe, "--out", b.pathJoin(&.{ b.install_prefix, "wasm-rt-fast", "lib", "sysroot" }), "--only", "noxrt-wasm32-freestanding-asyncify" });
    wasm_fast_sysroot.has_side_effects = true;
    const wasm_rt_fast_step = b.step("wasm-rt-fast", "ReleaseFast wasm32-freestanding-asyncify çalışma zamanı kökü (zig-out/wasm-rt-fast; wasm.py postgres_releasefast_rt)");
    wasm_rt_fast_step.dependOn(wasm_fast_rt);
    wasm_rt_fast_step.dependOn(&wasm_fast_stdlib.step);
    wasm_rt_fast_step.dependOn(&wasm_fast_sysroot.step);
}
