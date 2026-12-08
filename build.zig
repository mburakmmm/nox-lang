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

    // CI.4 (bkz. project/ci-hizlandirma-plani-2026-11.md): golden fixture korpusunu (`tests/golden/codegen_golden_test.zig`nin
    // "TÜM golden fixture'lar" testi) runner'lara bölmek için. Varsayılanlar (1 parça, golden dahil) `zig build test`i DEĞİŞTİRMEZ.
    //   zig build test-golden -Dtest-shard-count=4 -Dtest-shard-index=K   → yalnızca golden dosyası, K. parça (fixture'lar addan Wyhash ile bölünür)
    //   zig build test -Dtest-skip-golden=true                            → golden dışındaki HER ŞEY (golden shard işleriyle birlikte tam kapsam)
    // `test-golden`, `zig build` (tam kurulum) SONRASI çalıştırılmalıdır (ci.yml'in soğuk-önbellek yarışı notu).
    const test_shard_count = b.option(u32, "test-shard-count", "golden fixture korpusunu kac parcaya boler (varsayilan 1)") orelse 1;
    const test_shard_index = b.option(u32, "test-shard-index", "bu kosunun golden parcasi: 0..test-shard-count-1 (varsayilan 0)") orelse 0;
    const test_skip_golden = b.option(bool, "test-skip-golden", "`zig build test`ten golden (codegen_golden_test) dosyasini cikarir") orelse false;
    if (test_shard_count == 0 or test_shard_index >= test_shard_count) {
        std.debug.panic("-Dtest-shard-index ({d}) 0 <= indeks < -Dtest-shard-count ({d}) olmali", .{ test_shard_index, test_shard_count });
    }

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
    // Golden ve compat testleri ayrı modül kökleridir. Bağlama kuyruğu
    // relative import ile paylaşılmaz (`diag_sink` ile aynı gerekçe).
    const host_link_mod = b.createModule(.{
        .root_source_file = b.path("shared/host_link.zig"),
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

    const nox_mod = b.addModule("nox", .{
        .root_source_file = b.path("compiler/lib.zig"),
        .target = target,
        .optimize = optimize,
        // Derleyici testi libc sembollerini bağlar.
        .link_libc = true,
        .imports = &.{
            .{ .name = "abi_layout", .module = abi_layout_mod },
        },
    });

    const noxc_mod = b.createModule(.{
        .root_source_file = b.path("compiler/main.zig"),
        .target = target,
        .optimize = optimize,
        // Faz F.4: `buildOne`nin `NOX_FREESTANDING_KERNEL_ARCH` dâhilî
        // kancası `std.c.getenv` KULLANIR — macOS'ta libSystem HER ZAMAN
        // ÖRTÜK olarak linklendiğinden BU sessizce çalışıyordu, AMA Linux'ta
        // (`zig build-exe`nin VARSAYILANI libc-SİZ) "dependency on libc must
        // be explicitly specified" İLE DERLEME hatasına yol AÇTI — GERÇEK
        // CI çalışmasıyla BULUNDU. `noxc` SIRADAN bir HOST CLI aracı
        // OLDUĞUNDAN (freestanding runtime İLE KARIŞTIRILMAMALI) libc'yi
        // AÇIKÇA istemek GÜVENLİ/standart bir çözümdür.
        .link_libc = true,
        // Faz P1.2: `noxc_mod`, `nox_mod`dan BAĞIMSIZ bir modül grafiğidir
        // (relative import'larla `compiler/`i KENDİ İÇİNDE yeniden derler,
        // bkz. bu dosyanın modül üstü notu) — bu yüzden `codegen_qbe/
        // types.zig`nin `@import("abi_layout")`sinin BURADA da AYRICA
        // sağlanması gerekir (`nox_mod`a eklemek YETERLİ DEĞİLDİR).
        .imports = &.{
            .{ .name = "abi_layout", .module = abi_layout_mod },
        },
    });

    // `noxc --version`/`noxc version` (bkz. `compiler/main.zig`nin `cmdVersion`ı)
    // İÇİN — `build.zig.zon`nin `version` alanı TEK doğruluk kaynağıdır,
    // BURADA yinelenmez (Zig'in build.zig'in KENDİ `build.zig.zon`sunu
    // comptime struct olarak `@import` edebilme desteği kullanılır).
    const build_zig_zon = @import("build.zig.zon");
    const version_options = b.addOptions();
    version_options.addOption([]const u8, "version", build_zig_zon.version);
    // Pulse PROVENANCE-001: `noxc version --build-info` derlemenin KAYNAK commit'ini gösterir. Önce
    // `NOX_BUILD_COMMIT` (sürüm CI'ı etiketli commit'i verir), yoksa `git rev-parse HEAD`; ikisi de
    // yoksa (git'siz kaynak arşivi) "unknown" — asla uydurulmaz.
    version_options.addOption([]const u8, "commit", sourceCommit(b));
    version_options.addOption(bool, "nightly", false); // `zig build nightly` ayrı bir seçenek kümesiyle true yapar (compiler/main.zig `build_options.nightly`)
    noxc_mod.addOptions("build_options", version_options);
    // `compiler/pkg/upgrade.zig` (bkz. `noxc upgrade`nin belge notu) `nox_mod`
    // (lib_test'in kökü, bkz. `compiler/lib.zig`) ÜZERİNDEN de erişildiği
    // İçin (birim testlerinin `currentVersionTag`/`isAlreadyUpToDate`yi
    // ÇAĞIRABİLMESİ İçin) AYNI `version_options` BURAYA da eklenir.
    nox_mod.addOptions("build_options", version_options);

    const noxc = b.addExecutable(.{
        .name = "noxc",
        .root_module = noxc_mod,
    });
    const install_noxc = b.addInstallArtifact(noxc, .{});
    b.getInstallStep().dependOn(&install_noxc.step);

    // ---- noxc-nightly (project/noxc-nightly-selfhost-plani-2026-11.md, Aşama 0.3) ----
    // `zig build nightly`: kurulu `noxc` (stage0) `selfhost/selfhost.nox`u (lexer + AST şeması) `--selfhost-obj` ile `main`siz nesneye derler; nesne + `noxrt.o` + `compiler/main.zig` (nightly seçeneği açık) tek ikilide
    // birleşir: `zig-out/bin/noxc-nightly`. İsteğe bağlı adım — `zig build`/`zig build test` bunu çalıştırmaz.
    const nightly_options = b.addOptions();
    nightly_options.addOption([]const u8, "version", build_zig_zon.version);
    nightly_options.addOption([]const u8, "commit", sourceCommit(b));
    nightly_options.addOption(bool, "nightly", true);
    nightly_options.addOption([]const u8, "optimize", @tagName(optimize)); // R1-P1.14: bench kapısı (Debug ile perf reddi) çalışma zamanı kipini buradan okur
    // v2.2.123: `-Dnightly-nonce=<x>` (kullanılmayan değer) önbellek ıskalamasını zorlar: mutasyon turu (`scripts/cg_mutate.py`) tabanı bir kez GERÇEKTEN
    // bağlatıp `--verbose-link` satırından `noxc-nightly_zcu.o`/`noxrt-nightly.o` yollarını okur, mutantları bunlarla `zig cc` ile bağlar.
    nightly_options.addOption([]const u8, "nightly_nonce", b.option([]const u8, "nightly-nonce", "noxc-nightly: önbellek ıskalaması için kullanılmayan değer (mutasyon turu)") orelse "");
    const noxc_nightly_mod = b.createModule(.{
        .root_source_file = b.path("compiler/main.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "abi_layout", .module = abi_layout_mod },
        },
    });
    noxc_nightly_mod.addOptions("build_options", nightly_options);
    const nightly_obj_rel = "nightly/selfhost.o";
    const nightly_obj_path = b.pathJoin(&.{ b.install_prefix, nightly_obj_rel });
    const nightly_mkdir = b.addSystemCommand(&.{ "mkdir", "-p", b.pathJoin(&.{ b.install_prefix, "nightly" }) });
    const nightly_stage0 = b.addSystemCommand(&.{ b.pathJoin(&.{ b.install_prefix, "bin", "noxc" }), "build", "--selfhost-obj", "-o", nightly_obj_path, "selfhost/selfhost.nox" });
    nightly_stage0.step.dependOn(&nightly_mkdir.step);
    nightly_stage0.step.dependOn(b.getInstallStep()); // stage0 noxc + stdlib + noxrt.o kurulu olmalı
    // v2.2.120: `-Dnightly-obj=<yol>` hazır bir `--selfhost-obj` nesnesini bağlar; stage0 ve tam kurulum adımı atlanır (yalnız bağlama). Mutasyon turu
    // (`scripts/cg_mutate.py`) mutant nesnelerini paralel derleyip her birini ayrı `--prefix`e bağlar. Çalıştırırken stdlib için `NOX_RESOURCE_DIR=<depo>/zig-out`.
    const nightly_prebuilt_obj = b.option([]const u8, "nightly-obj", "noxc-nightly: stage0 yerine bu hazır selfhost nesnesini bağla (mutasyon turu)");
    noxc_nightly_mod.addObjectFile(.{ .cwd_relative = nightly_prebuilt_obj orelse nightly_obj_path });
    // v2.2.115: çalışma zamanı nesnesi aşağıda (`noxrt_nightly`, `noxrt_mod` tanımından sonra) bağlanır.
    const noxc_nightly = b.addExecutable(.{ .name = "noxc-nightly", .root_module = noxc_nightly_mod });
    if (nightly_prebuilt_obj == null) noxc_nightly.step.dependOn(&nightly_stage0.step);
    const install_nightly = b.addInstallArtifact(noxc_nightly, .{});
    const nightly_step = b.step("nightly", "noxc-nightly: noxc + Nox ile yazılmış bileşenler (selfhost/) -> zig-out/bin/noxc-nightly");
    // R1-P2.2 (v2.2.52): Windows'ta nightly DESTEKLENMEZ (build adımı `mkdir -p`/stage0 kabuk komutlarına ve POSIX yollarına dayanır; CI matrisi yalnızca ubuntu+macos). Belirsiz bir
    // bağlama hatası yerine açık hata verilir; "doğrulandı" raporlanmaz.
    // ---- noxc-nox (selfhost Aşama 5, K1: bağımsız ikili) ----
    // `main`i Nox'ta (`selfhost/driver.nox`) olan derleyici. Stage0 `noxc` onu NORMAL `noxc build` ile derler (`--selfhost-obj` yok) ve `noxrt.o` ile bağlar.
    // Aşama 6.4 hazırlığı: `zig build noxc-nox` Windows dahil her ana makinede çalışır (yalnız `noxc build`e dayanır; POSIX kabuk komutu yok).
    const noxc_nox_step = b.step("noxc-nox", "noxc-nox: main'i Nox'ta olan sürücü (selfhost/driver.nox) -> zig-out/bin/noxc-nox");
    {
        // `selfhost/build_info.nox` (git'te değil) `noxc version --build-info` alanlarını taşır; Zig `cmdVersion` ile aynı değerler.
        const usf_build_info = b.addUpdateSourceFiles();
        usf_build_info.addBytesToSource(b.fmt(
            \\# ÜRETİLMİŞ DOSYA (build.zig, `zig build nightly`): elle düzenlemeyin, git'e eklenmez.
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
            \\# Aşama 7.1: runtime yapıt sözleşmesi — beklenen `shared/abi_layout.zig` ABI özeti (Zig `verifyRuntimeStamp` ile aynı).
            \\def abi_hash() -> str:
            \\    return "{s}"
            \\
        , .{ build_zig_zon.version, sourceCommit(b), builtin.zig_version_string, @tagName(target.result.cpu.arch), @tagName(target.result.os.tag), @tagName(optimize), &@import("shared/abi_layout.zig").ABI_HASH_HEX }), "selfhost/build_info.nox");
        // Windows'ta stage0 `noxc.exe`dir; `-o .../noxc-nox` çıktısına `noxc` `.exe`yi kendisi ekler.
        const stage0_noxc = b.pathJoin(&.{ b.install_prefix, "bin", b.fmt("noxc{s}", .{target.result.exeFileExt()}) });
        const noxc_nox_build = b.addSystemCommand(&.{ stage0_noxc, "build", "-o", b.pathJoin(&.{ b.install_prefix, "bin", "noxc-nox" }), "selfhost/driver.nox" });
        noxc_nox_build.has_side_effects = true; // girdisi tüm selfhost/ + stdlib; önbellek yerine stage0'ın kendi çalışma önbelleği kullanılır
        noxc_nox_build.step.dependOn(&usf_build_info.step);
        // Aşama 6.4/7.3: `scripts/bootstrap.py` (CI, release) yalnız `zig build` sonrasında `selfhost/driver.nox`u derler; dosya varsayılan kurulumda da üretilir.
        b.getInstallStep().dependOn(&usf_build_info.step);
        noxc_nox_build.step.dependOn(b.getInstallStep());
        noxc_nox_step.dependOn(&noxc_nox_build.step);
    }
    // noxc-nightly (`--selfhost-obj` + `mkdir -p` kabuk adımı) Windows'ta DESTEKLENMEZ; `noxc-nox` destekli.
    if (target.result.os.tag == .windows) {
        nightly_step.dependOn(&b.addFail("noxc-nightly Windows'ta desteklenmiyor (bkz. project/nightly-dagitim-sozlesmesi-2026-11-24.md); noxc-nox için: zig build noxc-nox").step);
    } else {
        nightly_step.dependOn(&install_nightly.step);
        nightly_step.dependOn(noxc_nox_step);
    }

    // noxc-nightly Aşama 0.6: farksal test koşucusu. `frontend-diff-test` koşucunun kendi sağlamlık denetimini (fark yakalama + küçültme) ve Zig↔Zig özdeşlik koşusunu çalıştırır; Nox bileşenleri
    // (Aşama 1+) geldikçe `--component lexer` Zig'i `noxc-nightly --frontend nox` ile karşılaştırır (`scripts/frontend_diff.py`). Opt-in: `zig build test`in parçası değildir.
    const frontend_diff_selftest = b.addSystemCommand(&.{ "python3", "scripts/frontend_diff.py", "--selftest" });
    frontend_diff_selftest.step.dependOn(b.getInstallStep());
    const frontend_diff_zig = b.addSystemCommand(&.{ "python3", "scripts/frontend_diff.py", "--component", "lexer", "--zig-only" });
    frontend_diff_zig.step.dependOn(&frontend_diff_selftest.step);
    // Aşama 1: gerçek Zig↔Nox lexer farkı (depo + 1 500 mutasyonlu girdi; düz, `--trivia` ve JSON+trivia biçimleri). `noxc-nightly` gerekir.
    const frontend_diff_nox = b.addSystemCommand(&.{ "python3", "scripts/frontend_diff.py", "--component", "lexer", "--fuzz", "1500" });
    frontend_diff_nox.step.dependOn(&frontend_diff_zig.step);
    frontend_diff_nox.step.dependOn(&install_nightly.step);
    const frontend_diff_nox_trivia = b.addSystemCommand(&.{ "python3", "scripts/frontend_diff.py", "--component", "lexer", "--sub-args=--trivia", "--fuzz", "1500", "--seed", "2" });
    frontend_diff_nox_trivia.step.dependOn(&frontend_diff_nox.step);
    const frontend_diff_nox_json = b.addSystemCommand(&.{ "python3", "scripts/frontend_diff.py", "--component", "lexer", "--sub-args=--json --trivia", "--fuzz", "800", "--seed", "3" });
    frontend_diff_nox_json.step.dependOn(&frontend_diff_nox_trivia.step);
    // Tüm hat: kararlı `noxc check` ↔ `noxc-nightly check` (Nox lexer varsayılan; modül yükleme + ayrıştırma + tip denetimi çıktıları aynı olmalı).
    // Aşama 2.B: Zig `ast --full` ↔ (Zig AST → düz diziler → Nox yazıcısı) bayt-bayt aynı (depo + mutasyonlu girdiler).
    const frontend_diff_astdump = b.addSystemCommand(&.{ "python3", "scripts/frontend_diff.py", "--component", "astdump", "--fuzz", "800", "--seed", "4" });
    frontend_diff_astdump.step.dependOn(&frontend_diff_nox_json.step);
    // Aşama 2.C: Zig `ast --full` ↔ Nox parser'ı (`noxc-nightly parse-nox`): depo + mutasyonlu girdiler; çıkış kodu, döküm VE sözdizimi hata iletisi (stderr) bayt-bayt aynı.
    const frontend_diff_parser = b.addSystemCommand(&.{ "python3", "scripts/frontend_diff.py", "--component", "parser", "--stderr", "--fuzz", "1500", "--seed", "5" });
    frontend_diff_parser.step.dependOn(&frontend_diff_astdump.step);
    frontend_diff_parser.step.dependOn(&install_nightly.step);
    // Aşama 2.13: kararlı `noxc fmt --stdout` ↔ `noxc-nightly fmt --stdout` (Nox lexer + Nox parser + Nox biçimlendirici) bayt-bayt aynı çıktı (depo + mutasyonlu girdiler).
    const frontend_diff_fmt = b.addSystemCommand(&.{ "python3", "scripts/frontend_diff.py", "--component", "fmt", "--stderr", "--fuzz", "1500", "--seed", "6" });
    frontend_diff_fmt.step.dependOn(&frontend_diff_parser.step);
    frontend_diff_fmt.step.dependOn(&install_nightly.step);
    // R1-P1.7/P1.8: Zig↔Nox sınırı sözleşmesi (ardışık çağrılar, hata sonrası temizlik/fini, yeniden init, iki bağımsız çalışma zamanı).
    const selfhost_contract_cmd = b.addSystemCommand(&.{ "zig-out/bin/noxc-nightly", "selfhost-contract" });
    selfhost_contract_cmd.step.dependOn(&install_nightly.step);
    // Aşama 3.1: Zig types.zig ↔ Nox types.nox farksal denetimi (tohumlu rastgele tip ağaçları; bkz. compiler/selfhost_types_diff.zig).
    const types_diff_cmd = b.addSystemCommand(&.{ "zig-out/bin/noxc-nightly", "types-diff", "4000", "1" });
    types_diff_cmd.step.dependOn(&install_nightly.step);
    // Aşama 3.2: Zig Scope/stmtsAssignName ↔ Nox typecheck.nox farksal denetimi (rastgele işlem dizisi + depo korpusu).
    const ck_diff_scope_cmd = b.addSystemCommand(&.{ "zig-out/bin/noxc-nightly", "ck-diff", "scope", "30000", "1" });
    ck_diff_scope_cmd.step.dependOn(&install_nightly.step);
    const ck_diff_assign_cmd = b.addSystemCommand(&.{ "sh", "-c", "zig-out/bin/noxc-nightly ck-diff assign $(git ls-files 'stdlib/*.nox' 'tests/*.nox' 'selfhost/*.nox' | head -600)" });
    ck_diff_assign_cmd.step.dependOn(&install_nightly.step);
    // Aşama 3.3: Nox denetleyicisi (kapsam-içi altküme) ↔ Zig `check()`: tanı kodu/ileti/satır/span eşitliği. Gerçek korpus + tohumlu program üreteci (kasıtlı hatalı programlar dahil).
    const ck_diff_check_cmd = b.addSystemCommand(&.{ "sh", "-c", "zig-out/bin/noxc-nightly ck-diff check $(git ls-files 'tests/golden/typecheck_cases/*.nox')" });
    ck_diff_check_cmd.step.dependOn(&install_nightly.step);
    // Birleşik (import çözülmüş) modül köprüsü: Zig yükleyicisi → düz-dizi AST → Nox denetleyicisi ↔ Zig check(). Import işleme (3.12) gelene dek hepsi kapsam dışı (`toplevel#10`) çıkar; köprünün çökmediğini/eşit durum verdiğini doğrular.
    const ck_diff_checkm_cmd = b.addSystemCommand(&.{ "sh", "-c", "zig-out/bin/noxc-nightly ck-diff checkm $(git ls-files 'tests/golden/typecheck_cases/*.nox')" });
    ck_diff_checkm_cmd.step.dependOn(&install_nightly.step);
    const ck_diff_gen_cmd = b.addSystemCommand(&.{ "sh", "-c", "d=$(mktemp -d) && python3 scripts/ck_gen.py --out $d --count 1500 --seed 11 && zig-out/bin/noxc-nightly ck-diff check $d/*.nox && python3 scripts/ck_gen.py --out $d/a --count 1000 --seed 12 --async && zig-out/bin/noxc-nightly ck-diff check $d/a/*.nox && python3 scripts/ck_gen.py --out $d/m --count 1000 --seed 13 --methods && zig-out/bin/noxc-nightly ck-diff check $d/m/*.nox; rc=$?; rm -rf $d; exit $rc" });
    ck_diff_gen_cmd.step.dependOn(&install_nightly.step);
    // R1-P1.10/P1.12: fixture oracle (pozitif gerçekten ayrışır, negatif hata türü+konum sabit) ve biçimlendirici özellik denetimi (idempotence + semantik koruma + CRLF; bilinen ihlaller tabanda).
    const fixture_oracle_cmd = b.addSystemCommand(&.{ "python3", "scripts/fixture_oracle.py" });
    const fmt_properties_cmd = b.addSystemCommand(&.{ "python3", "scripts/fmt_properties.py", "--baseline", "scripts/fmt_properties_baseline.txt" });
    fmt_properties_cmd.step.dependOn(&fixture_oracle_cmd.step);
    const frontend_diff_check = b.addSystemCommand(&.{ "python3", "scripts/frontend_diff.py", "--component", "check" });
    frontend_diff_check.step.dependOn(&fmt_properties_cmd.step);
    frontend_diff_check.step.dependOn(&selfhost_contract_cmd.step);
    frontend_diff_check.step.dependOn(&types_diff_cmd.step);
    frontend_diff_check.step.dependOn(&ck_diff_scope_cmd.step);
    frontend_diff_check.step.dependOn(&ck_diff_assign_cmd.step);
    frontend_diff_check.step.dependOn(&ck_diff_check_cmd.step);
    frontend_diff_check.step.dependOn(&ck_diff_checkm_cmd.step);
    frontend_diff_check.step.dependOn(&ck_diff_gen_cmd.step);
    // Aşama 4.0: Nox kod üreteci farksalı — `cg-diff` sözleşme selftest'i + 4.0 kapısı (`tests/fixtures/cg_main/m_*` her dosyada `$main` iki backend'de Zig ile birebir).
    // Tam regresyon (depo, snapshot, üretilmiş programlar, uçtan uca): `sh scripts/cg_regress.sh`.
    const cg_diff_cmd = b.addSystemCommand(&.{ "sh", "-c", "zig-out/bin/noxc-nightly cg-diff selftest && zig-out/bin/noxc-nightly cg-diff seam 20000 1 && zig-out/bin/noxc-nightly cg-diff ir --per-fn --summary tests/fixtures/cg_main/m_*.nox && zig-out/bin/noxc-nightly cg-diff ir --per-fn --summary --backend llvm tests/fixtures/cg_main/m_*.nox" });
    cg_diff_cmd.step.dependOn(&install_nightly.step);
    frontend_diff_check.step.dependOn(&cg_diff_cmd.step);
    frontend_diff_check.step.dependOn(&frontend_diff_fmt.step);
    frontend_diff_check.step.dependOn(&frontend_diff_parser.step);
    frontend_diff_check.step.dependOn(&frontend_diff_astdump.step);
    frontend_diff_check.step.dependOn(&frontend_diff_nox_json.step);
    const frontend_diff_step = b.step("frontend-diff-test", "noxc-nightly farksal test koşucusu: kendi sağlamlık denetimi + Zig↔Zig özdeşliği + Zig↔Nox lexer farkı (opt-in; `zig build nightly` gerekir)");
    frontend_diff_step.dependOn(&frontend_diff_check.step);

    // Faz W.2: `noxlsp` — minimal LSP sunucusu (bkz. compiler/lsp_main.zig'in
    // modül üstü notu). `noxc_mod` İLE AYNI desen (kendi kök dosyası, relative
    // import'lar — `nox_mod`a İHTİYAÇ YOK, `main.zig` GİBİ `compiler/`
    // İÇİNDEN doğrudan lexer/parser/checker/module_loader/project'i import eder).
    const noxlsp_mod = b.createModule(.{
        .root_source_file = b.path("compiler/lsp_main.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "abi_layout", .module = abi_layout_mod },
        },
    });
    const noxlsp = b.addExecutable(.{
        .name = "noxlsp",
        .root_module = noxlsp_mod,
    });
    const install_noxlsp = b.addInstallArtifact(noxlsp, .{});
    b.getInstallStep().dependOn(&install_noxlsp.step);

    // Faz LL.1 (bkz. nox-teknik-spesifikasyon.md §3.71): `noxc`/`noxlsp`
    // HİÇBİR POSIX-özgü çağrı (`std.posix.*`/`std.c.*`) İÇERMEZ — runtime'ın
    // (`noxrt_mod`/`compile_swap_asm`, aşağıda) AKSİNE, Windows'ta İLKE
    // OLARAK derlenip çalışabilirler. Bu adım `noxrt`e (VE onun İÇİNDEN
    // `io_reactor.zig`nin şu anki macOS/Linux-only `@compileError`ına) HİÇ
    // DOKUNMADAN yalnızca derleyici ÖN-UCUNU (+ ÇALIŞMASI İÇİN gereken
    // `stdlib/`i — `noxc check`in KENDİSİ `core.nox`u module_loader
    // üzerinden ÇÖZER, bu YÜZDEN `install_stdlib`e de bağımlı; DAHA AŞAĞIDA
    // tanımlandığından burada YALNIZCA referans TUTULUR, bağımlılık asıl
    // `install_stdlib` tanımlandıktan SONRA eklenir) kurar — `.github/
    // workflows/ci.yml`nin `windows-frontend` işinin `zig build noxc` İLE
    // çağırdığı TAM OLARAK budur.
    const noxc_only_step = b.step("noxc", "Yalnızca noxc + noxlsp'yi (+ stdlib'i) derler (runtime'a bağımlı DEĞİL)");
    noxc_only_step.dependOn(&install_noxc.step);
    noxc_only_step.dependOn(&install_noxlsp.step);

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

    // v2.2.115: noxc-nightly'nin gömülü çalışma zamanı ayrı derlenir: aynı kaynak, yalnızca `DebugAllocator` yığın izi derinliği varsayılan 0
    // (`-Dnightly-trace-frames=N`). Debug'da her tahsis/serbest bırakmada yakalanan iz, Zig 0.16'nın DWARF unwind önbelleğinde (global arena) hiç
    // bırakılmadan birikiyordu: `ck-diff checkm` 200 dosyada 3,2 GB / 126 sn (0 ile 33 MB / 3,9 sn). `.safety = true` (sızıntı/UAF/çift serbest
    // bırakma denetimi) aynen açıktır; yalnız raporlarda tahsis yığın izi yoktur. Kurulu `lib/noxrt.o` (kullanıcı programları) etkilenmez.
    const nightly_tuning = b.addOptions();
    nightly_tuning.addOption(u8, "trace_frames", b.option(u8, "nightly-trace-frames", "noxc-nightly çalışma zamanının DebugAllocator yığın izi derinliği (varsayılan 0)") orelse 0);
    const diag_sink_nightly_mod = b.createModule(.{
        .root_source_file = b.path("runtime/errors/diag_sink.zig"),
        .imports = &.{.{ .name = "test_tuning", .module = nightly_tuning.createModule() }},
        .target = target,
        .optimize = optimize,
    });
    const noxrt_nightly_mod = b.createModule(.{
        .strip = if (optimize == .Debug or keep_symbols or target.result.os.tag == .windows) null else true,
        .root_source_file = b.path("runtime/lib.zig"),
        .target = target,
        .optimize = optimize,
        .pic = if (target.result.os.tag == .windows) null else true,
        .link_libc = true,
        .imports = &.{
            .{ .name = "wasm_bridge", .module = wasm_bridge_mod },
            .{ .name = "abi_layout", .module = abi_layout_mod },
            .{ .name = "diag_sink", .module = diag_sink_nightly_mod },
        },
    });
    if (is_freestanding) {
        noxc_nightly_mod.addObjectFile(.{ .cwd_relative = b.pathJoin(&.{ b.install_prefix, "lib", "noxrt.o" }) });
    } else {
        addLibdeflate(b, noxrt_nightly_mod, target.result.cpu.arch, target.result.os.tag);
        addHostGuard(b, noxrt_nightly_mod, target.result.os.tag);
        if (target.result.os.tag != .windows) noxrt_nightly_mod.addObjectFile(b.path(swap_asm_o_path));
        const noxrt_nightly = b.addObject(.{ .name = "noxrt-nightly", .root_module = noxrt_nightly_mod });
        noxrt_nightly.link_function_sections = split_sections;
        noxrt_nightly.link_data_sections = split_sections;
        noxrt_nightly.step.dependOn(&compile_swap_asm.step);
        noxc_nightly_mod.addObject(noxrt_nightly);
    }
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
    // v2.0.151 (spec §3.353): tarayıcıda çalışan Nox derleyicisinin ön yüzü (`compiler/wasm_compiler.zig`), stdlib gömülü, wasm32-freestanding.
    var fc_install_step: *std.Build.Step = undefined;
    {
        const bundler = b.addExecutable(.{
            .name = "bundle_stdlib",
            .root_module = b.createModule(.{ .root_source_file = b.path("tools/bundle_stdlib.zig"), .target = b.graph.host, .optimize = .Debug }),
        });
        const bundle_run = b.addRunArtifact(bundler);
        // Her stdlib `.nox` dosyası İZLENEN bir girdidir (içeriği önbellek anahtarına girer): düz `addArg("stdlib")` ile stdlib değiştiğinde gömülü paket
        // bayat kalıyordu, tarayıcı derleyicisi yerel `noxc`den farklı IR üretiyordu (bkz. wasm_frontend_test). `addDirectoryArg` dizin içeriğini
        // hash'lemez; bu yüzden dosyalar tek tek eklenir.
        bundle_run.addArg("stdlib");
        {
            const bio = b.graph.io;
            const root_handle = if (comptime @hasField(std.Build, "build_root")) b.build_root.handle else b.root.root_dir.handle;
            var sdir = root_handle.openDir(bio, "stdlib", .{ .iterate = true }) catch @panic("stdlib/ acilamadi");
            defer sdir.close(bio);
            var walker = sdir.walk(b.allocator) catch @panic("stdlib/ gezilemedi");
            defer walker.deinit();
            while (walker.next(bio) catch @panic("stdlib/ gezilemedi")) |entry| {
                if (entry.kind != .file or !std.mem.endsWith(u8, entry.basename, ".nox")) continue;
                bundle_run.addFileInput(b.path(b.fmt("stdlib/{s}", .{entry.path})));
            }
        }
        bundle_run.has_side_effects = false;
        const stdlib_bundle_file = bundle_run.captureStdOut(.{});
        const fc_target = b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .freestanding, .abi = .none });
        const abi_layout_wasm = b.createModule(.{ .root_source_file = b.path("shared/abi_layout.zig"), .target = fc_target, .optimize = .ReleaseSmall });
        const fc_mod = b.createModule(.{
            .root_source_file = b.path("compiler/wasm_compiler.zig"),
            .target = fc_target,
            .optimize = .ReleaseSmall,
            .single_threaded = true,
            .imports = &.{.{ .name = "abi_layout", .module = abi_layout_wasm }},
        });
        fc_mod.addAnonymousImport("stdlib_bundle", .{ .root_source_file = stdlib_bundle_file });
        const fc_exe = b.addExecutable(.{ .name = "noxc-frontend", .root_module = fc_mod });
        fc_exe.entry = .disabled;
        fc_exe.rdynamic = true;
        const fc_install = b.addInstallFile(fc_exe.getEmittedBin(), "lib/noxc-frontend.wasm");
        fc_install.step.dependOn(&fc_exe.step);
        const fc_step = b.step("wasm-compiler", "Tarayıcıda çalışan Nox derleyicisinin ön yüzünü (noxc-frontend.wasm) derler");
        fc_step.dependOn(&fc_install.step);
        fc_install_step = &fc_install.step;
    }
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
    // Faz LL.1: bkz. `noxc_only_step`in yukarıdaki belge notu.
    noxc_only_step.dependOn(&install_stdlib.step);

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
    const install_noxc_tagged = b.addInstallFile(noxc.getEmittedBin(), b.fmt("{s}/bin/noxc", .{mode_slug}));
    const install_noxrt_tagged = b.addInstallFile(noxrt.getEmittedBin(), b.fmt("{s}/lib/noxrt.o", .{mode_slug}));
    const install_stdlib_tagged = b.addInstallDirectory(.{
        .source_dir = b.path("stdlib"),
        .install_dir = .prefix,
        .install_subdir = b.fmt("{s}/lib/nox/stdlib", .{mode_slug}),
    });
    b.getInstallStep().dependOn(&install_noxc_tagged.step);
    b.getInstallStep().dependOn(&install_noxrt_tagged.step);
    b.getInstallStep().dependOn(&install_stdlib_tagged.step);
    noxc_only_step.dependOn(&install_noxc_tagged.step);
    noxc_only_step.dependOn(&install_stdlib_tagged.step);
    if (target.result.os.tag == .windows) {
        const install_swap_asm_tagged = b.addInstallFile(b.path(swap_asm_o_path), b.fmt("{s}/lib/swap_asm.o", .{mode_slug}));
        install_swap_asm_tagged.step.dependOn(&compile_swap_asm.step);
        b.getInstallStep().dependOn(&install_swap_asm_tagged.step);
    }

    const run_noxc = b.addRunArtifact(noxc);
    run_noxc.step.dependOn(b.getInstallStep());
    if (comptime @hasField(std.Build, "args")) {
        if (@field(b, "args")) |args| run_noxc.addArgs(args);
    }
    const run_step = b.step("run", "noxc'yi çalıştır");
    run_step.dependOn(&run_noxc.step);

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
    // Aşama 7.1 (v2.2.211): runtime `NOXRT-ABI` damgası uçtan uca (doğru damga bağlanır; bozuk/eksik damga açık hata).
    const rt_stamp_e2e = b.addSystemCommand(&.{ "sh", "scripts/rt_stamp_e2e.sh" });
    rt_stamp_e2e.has_side_effects = true;
    rt_stamp_e2e.step.dependOn(b.getInstallStep());
    test_step.dependOn(&rt_stamp_e2e.step);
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
    // Faz O §P.2: `tests/cli/subcommand_test.zig`, kurulu `zig-out/bin/noxc`yi
    // BİR ALT SÜREÇ olarak çalıştırıyor — `test_step`in bu adıma da bağımlı
    // olması GEREKİR, aksi halde `zig build test` `noxc`yi YENİDEN KURMADAN
    // (mevcut/eski bir ikiliye karşı) çalışabilir, bu da CLI'deki GERÇEK bir
    // regresyonu SESSİZCE KAÇIRABİLİR (bu eksiklik, tam da bu senaryoyu
    // sınayan bir kasıtlı-boz-restore ile keşfedildi).
    test_step.dependOn(&install_noxc.step);
    // Faz HH.4: bkz. yukarıdaki `install_noxrt_tagged`in belge notu.
    test_step.dependOn(&install_noxc_tagged.step);
    // Faz W.2: `noxlsp`nin KENDİSİ İÇİN AYRI bir golden/entegrasyon test
    // hedefi YOK (bkz. `tests/cli/lsp_test.zig`nin belge notu — protokol
    // seviyesinde stdio üzerinden ALT SÜREÇ olarak çalıştırılıp doğrulanır),
    // ama BU adım en azından `noxlsp`nin HER `zig build test`te GERÇEKTEN
    // DERLENDİĞİNİ garanti eder (`install_noxc`in YUKARIDAKİ AYNI gerekçesi).
    test_step.dependOn(&install_noxlsp.step);

    // CI.4: `test-golden` aynı kurulum önkoşullarını paylaşır (yukarıdaki install_* adımları; bu noktada test_step'in
    // bağımlılıkları YALNIZCA bunlardır) — golden dosyasını tek başına çalıştırmak ayrı bir kurulum listesi gerektirmez.
    const test_golden_step = b.step("test-golden", "Yalnızca golden dosyasi (codegen_golden_test); -Dtest-shard-count/-Dtest-shard-index ile bolunur");
    for (test_step.dependencies.items) |dep| test_golden_step.dependOn(dep);

    // "nox" modülünün kendi içindeki (lexer/parser dosyalarına gömülü) testler.
    const lib_test = b.addTest(.{ .root_module = nox_mod });
    test_step.dependOn(&addTimedTestRun(b, lib_test, win_test_timeout_s).step);

    // Faz LL.1: `lib_test` (yukarıda) `compiler/lib.zig`nin (lexer/parser/
    // checker/module_loader) testleridir — bunlar da (noxc/noxlsp gibi)
    // runtime'a bağımlı DEĞİL, Windows'ta İLKE OLARAK çalışabilir. `ci.yml`nin
    // `windows-frontend` işinin `zig build frontend-test` İLE çağırdığı budur.
    const frontend_test_step = b.step("frontend-test", "Yalnızca derleyici ön-ucu (lexer/parser/checker) testlerini çalıştırır — runtime'a bağımlı DEĞİL");
    frontend_test_step.dependOn(&addTimedTestRun(b, lib_test, win_test_timeout_s).step);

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

    // "nox" modülünü dışarıdan tüketen ayrı test dosyaları (tests/unit, tests/golden).
    const external_test_files = [_][]const u8{
        "tests/unit/lexer_test.zig",
        "tests/unit/parser_test.zig",
        "tests/unit/project_test.zig",
        "tests/unit/test_runner_test.zig",
        "tests/unit/fetch_test.zig",
        "tests/unit/module_loader_test.zig",
        "tests/cli/subcommand_test.zig",
        "tests/cli/package_resolution_test.zig",
        "tests/cli/add_delete_test.zig",
        "tests/cli/local_import_test.zig",
        "tests/cli/terminal_pty_test.zig",
        "tests/cli/postgres_diagnostics_test.zig",
        "tests/cli/redis_test.zig",
        "tests/cli/redis_cluster_test.zig",
        "tests/cli/grpc_test.zig",
        "tests/cli/http_multicore_factory_test.zig",
        "tests/cli/selfhost_obj_test.zig",
        "tests/cli/tokens_ast_test.zig",
        "tests/cli/selfhost_contract_test.zig",
        "tests/cli/match_scalar_test.zig",
        "tests/cli/module_globals_test.zig",
        "tests/cli/optional_narrowing_safety_test.zig",
        "tests/cli/run_script_args_test.zig",
        "tests/cli/extern_path_test.zig",
        "tests/cli/path_confine_test.zig",
        "tests/cli/sbom_test.zig",
        "tests/cli/lsp_test.zig",
        "tests/cli/sqlite_test.zig",
        "tests/cli/nni_test.zig",
        "tests/cli/orm_test.zig",
        "tests/cli/shared_mem_test.zig",
        "tests/cli/http_handler_check_test.zig",
        "tests/cli/install_test.zig",
        "tests/cli/help_screen_test.zig",
        "tests/cli/explain_test.zig",
        "tests/cli/profile_test.zig",
        "tests/cli/deny_capability_test.zig",
        "tests/cli/backend_default_test.zig",
        "tests/cli/mobile_target_test.zig",
        "tests/cli/desktop_lib_emit_test.zig",
        "tests/cli/expand_json_test.zig",
        "tests/cli/host_abi_test.zig",
        "tests/cli/embed_abi_corpus_test.zig",
        "tests/cli/sandbox_run_test.zig",
        "tests/cli/sign_test.zig",
        "tests/cli/no_zig_cc_test.zig",
        "tests/cli/plugin_test.zig",
        "tests/cli/freestanding_build_test.zig",
        "tests/cli/binary_size_test.zig",
        "tests/cli/lowlevel_manual_test.zig",
        "tests/fuzz/lexer_parser_checker_fuzz.zig",
        "tests/golden/golden_test.zig",
        "tests/golden/typecheck_golden_test.zig",
        "tests/golden/ownership_golden_test.zig",
        "tests/golden/fmt_golden_test.zig",
        "tests/golden/codegen_ir_diff_test.zig",
        "tests/golden/llvm_golden_test.zig",
        "tests/golden/backend_conformance_test.zig",
    };

    const sys_compat_mod = b.createModule(.{
        .root_source_file = b.path("tests/sys_compat.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    // Aşama 5.5 kapısı: yalnız `tests/cli/*` (ör. `NOXC_BIN=zig-out/bin/noxc-nox zig build cli-test`).
    const cli_test_step = b.step("cli-test", "Yalnızca tests/cli/* CLI testlerini çalıştırır (NOXC_BIN ile ikili seçilir)");
    for (external_test_files) |path| {
        const mod = b.createModule(.{
            .root_source_file = b.path(path),
            .target = target,
            .optimize = optimize,
            // NOT: `tests/cli/shared_mem_test.zig`nin KENDİSİ `std.c.getpid()`
            // ÇAĞIRIYOR (paylaşımlı bellek testinin İKİ ayrı process'i AYNI
            // PID uzayında OLMADIĞINI doğrulamak İçİn) — `wasm_bridge_mod`
            // İLE AYNI, GERÇEK bir Linux CI çalıştırmasında
            // BULUNAN sınıf hatası: `std.c.*` KULLANIMI Linux'ta `link_libc`
            // OLMADAN "dependency on libc must be explicitly specified"
            // derleme hatası verir. Bu döngüdeki DİĞER dosyaların HİÇBİRİ
            // `std.c.*` KULLANMASA da `link_libc` EKLEMEK ZARARSIZDIR — bu
            // YÜZDEN dosya-başına özel durum AYIRT ETMEK yerine TÜMÜNE
            // uygulanır.
            .link_libc = true,
            .imports = if (std.mem.endsWith(u8, path, "fmt_golden_test.zig") or std.mem.endsWith(u8, path, "llvm_golden_test.zig") or std.mem.endsWith(u8, path, "backend_conformance_test.zig"))
                &.{
                    .{ .name = "nox", .module = nox_mod },
                    .{ .name = "sys_compat", .module = sys_compat_mod },
                    .{ .name = "host_link", .module = host_link_mod },
                }
            else
                &.{
                    .{ .name = "nox", .module = nox_mod },
                    .{ .name = "sys_compat", .module = sys_compat_mod },
                },
        });
        const t = b.addTest(.{ .root_module = mod });
        const run_t = addTimedTestRun(b, t, win_test_timeout_s);
        test_step.dependOn(&run_t.step);
        if (std.mem.startsWith(u8, path, "tests/cli/")) cli_test_step.dependOn(&run_t.step);
        if (std.mem.endsWith(u8, path, "codegen_ir_diff_test.zig")) {
            const ir_diff = b.step("ir-diff-test", "Compare golden QBE text to the checked-in snapshots");
            ir_diff.dependOn(&run_t.step);
        }
    }

    // `codegen_golden_test.zig` ayrıca (Faz 14'ten beri) `wasm_call`
    // golden testleri içerir — bunlar aşağıda tanımlanan
    // `compile_ext`/`compile_wasm` adımlarının ÖNCEDEN tamamlanmış olmasını
    // gerektirir (gerçek `.so`/`.wasm` fixture'ları diske yazılmalı). Bu
    // yüzden generic döngünün dışında, çalıştırma adımını daha sonra
    // bağımlılık ekleyebilmek için ayrıca tutuyoruz.
    const codegen_test_mod = b.createModule(.{
        .root_source_file = b.path("tests/golden/codegen_golden_test.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "nox", .module = nox_mod },
            .{ .name = "sys_compat", .module = sys_compat_mod },
            .{ .name = "host_link", .module = host_link_mod },
        },
    });
    const codegen_test = b.addTest(.{ .root_module = codegen_test_mod });
    const codegen_test_run = addTimedTestRun(b, codegen_test, win_test_timeout_s);
    if (test_shard_count > 1) {
        codegen_test_run.setEnvironmentVariable("NOX_FIXTURE_SHARD", b.fmt("{d}/{d}", .{ test_shard_index, test_shard_count }));
    }
    if (!test_skip_golden) test_step.dependOn(&codegen_test_run.step);
    test_golden_step.dependOn(&codegen_test_run.step);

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

    // Faz 14: `codegen_golden_test.zig`deki `wasm_call` golden testi gerçek
    // `addone.wasm`ın önceden derlenmiş olmasını gerektirir.
    codegen_test_run.step.dependOn(&compile_wasm.step);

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

    // ---- Planlanan Faz 20: Zig/C ABI FFI (`extern def`) uyumluluk testi ----
    //
    // nox-teknik-spesifikasyon.md §3.20: WASM köprüsünden BAĞIMSIZ,
    // derleme/bağlama zamanında çözülen, kutulanmamış bir C ABI FFI'si.
    // Hem GERÇEK bir C dosyası (`cc -c`) HEM GERÇEK bir Zig dosyası (`zig
    // build-obj`, `export fn ... callconv(.c)`) ayrı ayrı nesne dosyalarına
    // derlenip AYNI mekanizmayla (`extern def ... from "<yol>"`) bağlanarak
    // test edilir — hiçbir YENİ sistem bağımlılığı gerekmez (`cc`/`zig`
    // zaten zorunlu), bu yüzden ana (koşulsuz) test takımında yer alır.
    const c_ext_o_path = "tests/compat/c_ext/mathutil.o";
    const compile_c_ext = b.addSystemCommand(&.{
        "cc", "-c", "-o", c_ext_o_path, "tests/compat/c_ext/mathutil.c",
    });

    // Faz 20'nin ikinci artımı (opak `ptr` tipi, bkz. nox-teknik-
    // spesifikasyon.md §3.20): `counter.c`, `FILE*`/`sqlite3*` gibi
    // handle-tabanlı GERÇEK bir C API desenini örnekler — AYNI derleme
    // deseniyle (`cc -c`) bağlanır.
    const counter_ext_o_path = "tests/compat/c_ext/counter.o";
    const compile_counter_ext = b.addSystemCommand(&.{
        "cc", "-c", "-o", counter_ext_o_path, "tests/compat/c_ext/counter.c",
    });

    const zig_ext_o_path = "tests/compat/zig_ext/util.o";
    const compile_zig_ext = b.addSystemCommand(&.{
        b.graph.zig_exe,
        "build-obj",
        "tests/compat/zig_ext/util.zig",
        b.fmt("-femit-bin={s}", .{zig_ext_o_path}),
        // `cc -c` (yukarıdaki `compile_c_ext`/`compile_counter_ext`) HOST
        // dağıtımının PIE-varsayılan davranışını KENDİLİĞİNDEN
        // devralır (Linux'ta modern GCC/Clang'ın SİSTEM ÖNTANIMLI
        // yapılandırması) — AMA `zig build-obj` AYRI bir araç zincirdir,
        // BUNU otomatik yapmaz. Linux/x86-64 CI'de GERÇEKTEN gözlemlenen
        // bir link hatası (`relocation R_X86_64_32S ... recompile with
        // -fPIE`) `util.o`nun PIC-UYUMSUZ relokasyonlarla derlendiğini
        // (sonra PIE-varsayılan bir `cc`ye BAĞLANMAYA ÇALIŞILDIĞINI)
        // KANITLADI — `-fPIC` BUNU çözer (macOS/aarch64'te ZATEN ZARARSIZ
        // bir no-op, o platformlarda kod ZATEN PIC).
        "-fPIC",
    });

    const ffi_build_options = b.addOptions();
    ffi_build_options.addOption([]const u8, "mathutil_o_path", pathFromRootCompat(b, c_ext_o_path));
    ffi_build_options.addOption([]const u8, "util_o_path", pathFromRootCompat(b, zig_ext_o_path));
    ffi_build_options.addOption([]const u8, "counter_o_path", pathFromRootCompat(b, counter_ext_o_path));

    const ffi_test_mod = b.createModule(.{
        .root_source_file = b.path("tests/compat/extern_ffi_test.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "nox", .module = nox_mod },
            .{ .name = "sys_compat", .module = sys_compat_mod },
            .{ .name = "build_options", .module = ffi_build_options.createModule() },
            .{ .name = "host_link", .module = host_link_mod },
        },
    });
    const ffi_test = b.addTest(.{ .root_module = ffi_test_mod });
    ffi_test.step.dependOn(&compile_c_ext.step);
    ffi_test.step.dependOn(&compile_zig_ext.step);
    ffi_test.step.dependOn(&compile_counter_ext.step);
    ffi_test.step.dependOn(&install_noxrt.step);
    test_step.dependOn(&addTimedTestRun(b, ffi_test, win_test_timeout_s).step);
    // v2.1.100/101: saklanan + closure callback'leri iki backend'de uçtan uca (C yardımcıları `tests/compat/zig_ext/util.zig`te).
    const ffi_cb_options = b.addOptions();
    ffi_cb_options.addOption([]const u8, "util_o_path", pathFromRootCompat(b, zig_ext_o_path));
    const ffi_cb_mod = b.createModule(.{
        .root_source_file = b.path("tests/golden/ffi_callback_golden_test.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "nox", .module = nox_mod },
            .{ .name = "host_link", .module = host_link_mod },
            .{ .name = "build_options", .module = ffi_cb_options.createModule() },
        },
    });
    const ffi_cb_test = b.addTest(.{ .root_module = ffi_cb_mod });
    ffi_cb_test.step.dependOn(&compile_zig_ext.step);
    ffi_cb_test.step.dependOn(&install_noxrt.step);
    test_step.dependOn(&addTimedTestRun(b, ffi_cb_test, win_test_timeout_s).step);
    // v2.1.103: `noxc bindgen` uçtan uca (gerçek C başlığı/kaynağı, iki backend).
    const bindgen_mod = b.createModule(.{
        .root_source_file = b.path("tests/golden/bindgen_golden_test.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "nox", .module = nox_mod },
            .{ .name = "host_link", .module = host_link_mod },
        },
    });
    const bindgen_test = b.addTest(.{ .root_module = bindgen_mod });
    bindgen_test.step.dependOn(&install_noxrt.step);
    test_step.dependOn(&addTimedTestRun(b, bindgen_test, win_test_timeout_s).step);
    const ffi_test_step = b.step("ffi-test", "Yalnızca extern def / @ffi.callback uyumluluk testlerini çalıştırır");
    ffi_test_step.dependOn(&addTimedTestRun(b, ffi_test, win_test_timeout_s).step);
    ffi_test_step.dependOn(&addTimedTestRun(b, ffi_cb_test, win_test_timeout_s).step);
    ffi_test_step.dependOn(&addTimedTestRun(b, bindgen_test, win_test_timeout_s).step);

    // ---- Stdlib fazı §D.1.5: `stdlib/nox/http.nox` uçtan uca golden
    // testleri — yalnızca `zig-out/lib/noxrt.o`ya ihtiyaç duyar (EK bir
    // ayrı .o GEREKMEZ, `nox_http_*` sembolleri ZATEN `runtime/lib.zig`
    // üzerinden `noxrt.o`ya dahil) ----
    const http_stdlib_test_mod = b.createModule(.{
        .root_source_file = b.path("tests/compat/http_stdlib_golden_test.zig"),
        .target = target,
        .optimize = optimize,
        // Faz R.3: bu dosya `std.c.socket` (serbest port arama) DOĞRUDAN
        // ÇAĞIRIR — Linux'ta AÇIKÇA `link_libc` GEREKİR (bkz. `noxrt_mod`in
        // AYNI gerekçeli notu).
        .link_libc = true,
        .imports = &.{
            .{ .name = "nox", .module = nox_mod },
            .{ .name = "sys_compat", .module = sys_compat_mod },
            .{ .name = "host_link", .module = host_link_mod },
        },
    });
    const http_stdlib_test = b.addTest(.{ .root_module = http_stdlib_test_mod });
    http_stdlib_test.step.dependOn(&install_noxrt.step);
    test_step.dependOn(&addTimedTestRun(b, http_stdlib_test, win_test_timeout_s).step);
    const http_stdlib_step = b.step("http-stdlib-test", "Yalnızca nox.http istemci/stdlib uçtan uca golden testlerini çalıştırır");
    http_stdlib_step.dependOn(&addTimedTestRun(b, http_stdlib_test, win_test_timeout_s).step);

    // Bulundu (bkz. proje belleği "f-string + augmented atama" görevi):
    // `noxc search`in YENİ `loadIndexFromUrl` yolunu GERÇEK bir yerel HTTP
    // sunucusuna karşı doğrulayan `search_test.zig`, `http_stdlib_test_mod`la
    // AYNI gerekçeyle (`std.c.socket` DOĞRUDAN çağrısı) `link_libc`
    // gerektirir — bu YÜZDEN `external_test_files`in GENEL listesinden
    // ÇIKARILIP burada KENDİ modülü olarak tanımlandı.
    const search_test_mod = b.createModule(.{
        .root_source_file = b.path("tests/cli/search_test.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{.{ .name = "sys_compat", .module = sys_compat_mod }},
    });
    const search_test = b.addTest(.{ .root_module = search_test_mod });
    const search_test_run = addTimedTestRun(b, search_test, win_test_timeout_s);
    test_step.dependOn(&search_test_run.step);
    cli_test_step.dependOn(&search_test_run.step);

    // `noxc upgrade` (bkz. `compiler/pkg/upgrade.zig`nin modül üstü notu)
    // uçtan uca testleri — `search_test_mod` İLE AYNI gerekçeyle (`std.c.
    // socket` DOĞRUDAN çağrısı, birden fazla yolu YÖNLENDİREN bir yerel
    // sunucu) `link_libc` gerektirir, KENDİ modülü olarak tanımlandı.
    const upgrade_test_mod = b.createModule(.{
        .root_source_file = b.path("tests/cli/upgrade_test.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{.{ .name = "sys_compat", .module = sys_compat_mod }},
    });
    const upgrade_test = b.addTest(.{ .root_module = upgrade_test_mod });
    const upgrade_test_run = addTimedTestRun(b, upgrade_test, win_test_timeout_s);
    test_step.dependOn(&upgrade_test_run.step);
    cli_test_step.dependOn(&upgrade_test_run.step);

    // `noxc publish` (bkz. `compiler/pkg/registry.zig`nin modül üstü notu)
    // uçtan uca testleri — `search_test_mod`/`upgrade_test_mod` İLE AYNI
    // gerekçeyle (`std.c.socket` DOĞRUDAN çağrısı) `link_libc` gerektirir.
    const publish_test_mod = b.createModule(.{
        .root_source_file = b.path("tests/cli/publish_test.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{.{ .name = "sys_compat", .module = sys_compat_mod }},
    });
    const publish_test = b.addTest(.{ .root_module = publish_test_mod });
    const publish_test_run = addTimedTestRun(b, publish_test, win_test_timeout_s);
    test_step.dependOn(&publish_test_run.step);
    cli_test_step.dependOn(&publish_test_run.step);

    // ---- Stdlib fazı §D.1.6: `nox.http.serve` özel yerleşiğinin uçtan uca
    // golden testi — `http_stdlib_test` İLE AYNI bağımlılık (yalnızca
    // `zig-out/lib/noxrt.o`), AYRI bir dosya (bkz. http_serve_golden_test.zig'in
    // modül üstü notu: `std.process.spawn` ile ARKA PLANDA çalıştırılan bir
    // ikili + eşzamanlı istemci soketleri gerektirdiğinden `http_stdlib_test`in
    // `compileAndRun`ından FARKLI bir çalıştırma modeli kullanır) ----
    // HTTP/2 çerçeve + HPACK katmanı (v2.0.127): derleyici modülünden bağımsız, yalnızca std — compat testleri sahte bir h2c istemcisini bununla kurar.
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
    const http_serve_test_mod = b.createModule(.{
        .root_source_file = b.path("tests/compat/http_serve_golden_test.zig"),
        .target = target,
        .optimize = optimize,
        // Faz R.3: `std.c.socket` (serbest port arama) DOĞRUDAN ÇAĞRILIR —
        // bkz. `http_stdlib_test_mod`in AYNI gerekçeli notu.
        .link_libc = true,
        .imports = &.{
            .{ .name = "nox", .module = nox_mod },
            .{ .name = "sys_compat", .module = sys_compat_mod },
            .{ .name = "host_link", .module = host_link_mod },
            .{ .name = "http2", .module = http2_mod },
        },
    });
    const http_serve_test = b.addTest(.{ .root_module = http_serve_test_mod });
    http_serve_test.step.dependOn(&install_noxrt.step);
    test_step.dependOn(&addTimedTestRun(b, http_serve_test, win_test_timeout_s).step);
    const http_serve_step = b.step("http-serve-test", "Yalnızca nox.http.serve uçtan uca golden testlerini (HTTP/1.1, HTTP/2) çalıştırır");
    http_serve_step.dependOn(&addTimedTestRun(b, http_serve_test, win_test_timeout_s).step);

    // ---- `stdlib/nox/router.nox` + `nox.http.serve*` etkileşiminin
    // regresyon testi (bkz. router_module_state_golden_test.zig'in modül
    // üstü notu — `services/noxpkg/` inşa edilirken BULUNAN, GERÇEK bir
    // kısıt) — `http_serve_test` İLE AYNI bağımlılık/model ----
    const router_module_state_test_mod = b.createModule(.{
        .root_source_file = b.path("tests/compat/router_module_state_golden_test.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "nox", .module = nox_mod },
            .{ .name = "sys_compat", .module = sys_compat_mod },
            .{ .name = "host_link", .module = host_link_mod },
        },
    });
    const router_module_state_test = b.addTest(.{ .root_module = router_module_state_test_mod });
    router_module_state_test.step.dependOn(&install_noxrt.step);
    test_step.dependOn(&addTimedTestRun(b, router_module_state_test, win_test_timeout_s).step);

    // ---- Faz DD.1: çok-çekirdekli `nox.http.serve` uçtan uca golden
    // testleri — `http_serve_test` İLE AYNI bağımlılık/model, AYRI bir
    // dosya (bkz. http_serve_multicore_golden_test.zig'in modül üstü notu) ----
    const http_serve_multicore_test_mod = b.createModule(.{
        .root_source_file = b.path("tests/compat/http_serve_multicore_golden_test.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "nox", .module = nox_mod },
            .{ .name = "sys_compat", .module = sys_compat_mod },
            .{ .name = "host_link", .module = host_link_mod },
        },
    });
    const http_serve_multicore_test = b.addTest(.{ .root_module = http_serve_multicore_test_mod });
    http_serve_multicore_test.step.dependOn(&install_noxrt.step);
    test_step.dependOn(&addTimedTestRun(b, http_serve_multicore_test, win_test_timeout_s).step);
    const http_multicore_step = b.step("http-multicore-test", "Yalnızca nox.http.serve_multicore uçtan uca golden testlerini çalıştırır (hızlı yineleme için)");
    http_multicore_step.dependOn(&addTimedTestRun(b, http_serve_multicore_test, win_test_timeout_s).step);

    // ---- Faz MN.7b: `nox.http.serve_multicore`nin havuz-tabanlı
    // (`--release`/LLVM) lowering'i İçİn AYNI uçtan uca golden desen —
    // AYRI dosya (bkz. http_serve_multicore_pool_golden_test.zig'in modül
    // üstü notu) — `llvm_golden_test.zig`nin AKSİNE `std.c.*` (socket/
    // connect) KULLANDIĞINDAN `http_serve_multicore_test`in AYNI `link_libc`
    // + AÇIK `install_noxrt.step` bağımlılığı deseni İZLENİR.
    const http_serve_multicore_pool_test_mod = b.createModule(.{
        .root_source_file = b.path("tests/compat/http_serve_multicore_pool_golden_test.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "nox", .module = nox_mod },
            .{ .name = "sys_compat", .module = sys_compat_mod },
            .{ .name = "host_link", .module = host_link_mod },
        },
    });
    const http_serve_multicore_pool_test = b.addTest(.{ .root_module = http_serve_multicore_pool_test_mod });
    http_serve_multicore_pool_test.step.dependOn(&install_noxrt.step);
    test_step.dependOn(&addTimedTestRun(b, http_serve_multicore_pool_test, win_test_timeout_s).step);

    // ---- Faz "sunucu-tarafı TLS terminasyonu + WebSocket Upgrade" —
    // `nox.http.serve_tls`/`serve_ws` uçtan uca golden testleri — `http_
    // serve_test` İLE AYNI bağımlılık/model, AYRI dosyalar (bkz. ilgili
    // dosyaların modül üstü notu) ----
    const http_serve_tls_test_mod = b.createModule(.{
        .root_source_file = b.path("tests/compat/http_serve_tls_golden_test.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "nox", .module = nox_mod },
            .{ .name = "sys_compat", .module = sys_compat_mod },
            .{ .name = "host_link", .module = host_link_mod },
        },
    });
    const http_serve_tls_test = b.addTest(.{ .root_module = http_serve_tls_test_mod });
    http_serve_tls_test.step.dependOn(&install_noxrt.step);
    test_step.dependOn(&addTimedTestRun(b, http_serve_tls_test, win_test_timeout_s).step);
    const http_serve_tls_step = b.step("http-serve-tls-test", "Yalnızca nox.http.serve_tls (+ özel CA / IP sabitleme istemcisi) golden testlerini çalıştırır (hızlı yineleme için)");
    http_serve_tls_step.dependOn(&addTimedTestRun(b, http_serve_tls_test, win_test_timeout_s).step);

    const http_serve_ws_test_mod = b.createModule(.{
        .root_source_file = b.path("tests/compat/http_serve_ws_golden_test.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "nox", .module = nox_mod },
            .{ .name = "sys_compat", .module = sys_compat_mod },
            .{ .name = "host_link", .module = host_link_mod },
        },
    });
    const http_serve_ws_test = b.addTest(.{ .root_module = http_serve_ws_test_mod });
    http_serve_ws_test.step.dependOn(&install_noxrt.step);
    test_step.dependOn(&addTimedTestRun(b, http_serve_ws_test, win_test_timeout_s).step);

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

    // v1.36.0 (bkz. plan dosyası "HTTP/TLS için gecelik soak testi"):
    // `stress-test`in (v1.31.0) AYNI "gerçekten opt-in" ilkesi — GERÇEK
    // `zig-out/bin/noxc`yi çağıran (`benchmarks/http_bench.zig`nin AYNI
    // deseni, checker/codegen İç API'lerine bağımlı DEĞİL) bir soak testi.
    // `b.getInstallStep()`e bağımlı (GERÇEK `noxc`/`noxrt.o`nin İNŞA
    // EDİLDİĞİNDEN emin olmak İçİn — `bench_http_step`in AYNI deseni).
    // BİLİNÇLİ: `test_step.dependOn(...)` YOK — GERÇEK ağ I/O + BİRDEN
    // FAZLA saniye süren bir test, HER push'ta çalışan hızlı paketi
    // YAVAŞLATMAMALI.
    const http_soak_test_mod = b.createModule(.{
        .root_source_file = b.path("tests/compat/http_soak_test.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{.{ .name = "sys_compat", .module = sys_compat_mod }},
    });
    const http_soak_test = b.addTest(.{ .root_module = http_soak_test_mod });
    http_soak_test.step.dependOn(b.getInstallStep());

    const soak_seconds = b.option(u32, "soak-seconds", "http-soak-test adımının süresi (saniye, varsayılan: 5)") orelse 5;
    const soak_run = addTimedTestRun(b, http_soak_test, win_test_timeout_s);
    soak_run.setEnvironmentVariable("NOX_SOAK_SECONDS", b.fmt("{d}", .{soak_seconds}));
    const http_soak_test_step = b.step("http-soak-test", "nox.http.serve_multicore/serve_tls soak testi (-Dsoak-seconds, varsayılan 5) — opt-in, YAVAŞ, 'test' adımının PARÇASI DEĞİL");
    http_soak_test_step.dependOn(&soak_run.step);

    // v1.100.0 (bkz. plan dosyası "v2.0 stabilizasyon yol haritası, Madde
    // 1 — Concurrency Torture Suite"): `stress-test`/`http-soak-test`nin
    // AYNI "gerçekten opt-in" ilkesi — seed-tabanlı, deterministik olarak
    // reproduce edilebilir bir eşzamanlılık torture testi. GERÇEK `noxc
    // build --release`yi çağırır (`nox.thread.pool_run`, `--release`
    // GEREKTİRDİĞİNDEN), `b.getInstallStep()`e bağımlı.
    const concurrency_torture_test_mod = b.createModule(.{
        .root_source_file = b.path("tests/compat/concurrency_torture_test.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{.{ .name = "sys_compat", .module = sys_compat_mod }},
    });
    const concurrency_torture_test = b.addTest(.{ .root_module = concurrency_torture_test_mod });
    concurrency_torture_test.step.dependOn(b.getInstallStep());

    const torture_seed_count = b.option(u32, "torture-seed-count", "concurrency-torture-test adımının deneyeceği seed sayısı (varsayılan: 3)") orelse 3;
    const torture_tasks = b.option(u32, "torture-tasks", "concurrency-torture-test adımının seed başına görev sayısı (varsayılan: 3000)") orelse 3000;
    const torture_run = addTimedTestRun(b, concurrency_torture_test, win_test_timeout_s);
    torture_run.setEnvironmentVariable("NOX_TORTURE_SEED_COUNT", b.fmt("{d}", .{torture_seed_count}));
    torture_run.setEnvironmentVariable("NOX_TORTURE_TASKS", b.fmt("{d}", .{torture_tasks}));
    const concurrency_torture_test_step = b.step("concurrency-torture-test", "seed-tabanlı eşzamanlılık torture testi (-Dtorture-seed-count/-Dtorture-tasks) — opt-in, YAVAŞ, 'test' adımının PARÇASI DEĞİL");
    concurrency_torture_test_step.dependOn(&torture_run.step);

    // v3 sertleştirme yol haritası, madde 6 (bkz. nox-teknik-spesifikasyon.md
    // ilgili bölüm) — "Concurrency Torture Suite 2": YUKARIDAKİ Suite 1'in
    // AYNI "gerçekten opt-in, GERÇEK --release derlemesi" deseni, AMA
    // ThreadChannel[T]/Channel[T]/spawn sınırı üzerinden list[T] transferini
    // hedefleyen AYRI bir kaynak/AYRI env değişkenleri (`NOX_TORTURE2_*`) —
    // İKİ suite'in meta-koşuları BİRBİRİNİ ETKİLEMEZ.
    const concurrency_torture2_test_mod = b.createModule(.{
        .root_source_file = b.path("tests/compat/concurrency_torture2_test.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{.{ .name = "sys_compat", .module = sys_compat_mod }},
    });
    const concurrency_torture2_test = b.addTest(.{ .root_module = concurrency_torture2_test_mod });
    concurrency_torture2_test.step.dependOn(b.getInstallStep());

    const torture2_seed_count = b.option(u32, "torture2-seed-count", "concurrency-torture2-test adımının deneyeceği seed sayısı (varsayılan: 3)") orelse 3;
    const torture2_tasks = b.option(u32, "torture2-tasks", "concurrency-torture2-test adımının seed başına görev sayısı (varsayılan: 300)") orelse 300;
    const torture2_run = addTimedTestRun(b, concurrency_torture2_test, win_test_timeout_s);
    torture2_run.setEnvironmentVariable("NOX_TORTURE2_SEED_COUNT", b.fmt("{d}", .{torture2_seed_count}));
    torture2_run.setEnvironmentVariable("NOX_TORTURE2_TASKS", b.fmt("{d}", .{torture2_tasks}));
    const concurrency_torture2_test_step = b.step("concurrency-torture2-test", "ThreadChannel[T]/Channel[T]/list[T]-transfer seed-tabanlı torture testi (-Dtorture2-seed-count/-Dtorture2-tasks) — opt-in, YAVAŞ, 'test' adımının PARÇASI DEĞİL");
    concurrency_torture2_test_step.dependOn(&torture2_run.step);

    // v3 sertleştirme yol haritası, madde 9 (bkz. nox-teknik-spesifikasyon.md
    // ilgili bölüm) — "derleyici fuzzing": `tests/golden/codegen_cases`nin
    // TÜM (~265) fixture'ını HEM QBE HEM LLVM'de derleyip çalıştırır, stdout'ları
    // karşılaştırır — `backend_conformance_test.zig`nin (SADECE ~25 ELLE
    // seçilmiş fixture, 'test' adımının PARÇASI) AYNI fikrinin TÜM korpusa
    // genişletilmiş hâli. Fixture başına 2 backend × (QBE: qbe+cc, LLVM:
    // clang) alt-süreç zinciri GEREKTİRDİĞİNDEN (HTTP soak/concurrency
    // torture İLE AYNI gerekçeyle) 'test' adımının PARÇASI DEĞİLDİR — opt-in.
    const backend_differential_corpus_test_mod = b.createModule(.{
        .root_source_file = b.path("tests/golden/backend_differential_corpus_test.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "nox", .module = nox_mod },
            .{ .name = "sys_compat", .module = sys_compat_mod },
            .{ .name = "host_link", .module = host_link_mod },
        },
    });
    const backend_differential_corpus_test = b.addTest(.{ .root_module = backend_differential_corpus_test_mod });
    backend_differential_corpus_test.step.dependOn(b.getInstallStep());
    const backend_differential_corpus_test_step = b.step("backend-differential-corpus-test", "codegen_cases korpusunun TAMAMını QBE/LLVM'de çalıştırıp fark testine tabi tutar — opt-in, YAVAŞ, 'test' adımının PARÇASI DEĞİL");
    backend_differential_corpus_test_step.dependOn(&addTimedTestRun(b, backend_differential_corpus_test, win_test_timeout_s).step);

    // Faz F.1 (bkz. plan dosyası "Cross-compile İSKELETİ"): QBE'nin çıktısı
    // freestanding, statik bir ELF olarak linklenebiliyor mu deneyini
    // (`wasm_build_options`nin AYNI "zig'in KENDİ yolunu build_options
    // üzerinden testin İçİNE geçir" deseni) kalıcı bir teste çevirir.
    // `windows-frontend` CI işi `zig build frontend-test` çağırır (bkz.
    // yukarıdaki `frontend_test_step`) — bu YÜZDEN `test_step`e EKLENEN
    // bu test Windows'ta HİÇ çalışmaz, AYRI bir hariç-tutma GEREKMEZ.
    const freestanding_link_options = b.addOptions();
    freestanding_link_options.addOption([]const u8, "zig_exe_path", b.graph.zig_exe);
    const freestanding_link_mod = b.createModule(.{
        .root_source_file = b.path("tests/golden/freestanding_link_test.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "build_options", .module = freestanding_link_options.createModule() },
        },
    });
    const freestanding_link_test = b.addTest(.{ .root_module = freestanding_link_mod });
    test_step.dependOn(&addTimedTestRun(b, freestanding_link_test, win_test_timeout_s).step);

    // Faz F.4 (bkz. plan dosyası "Gerçek bare-metal boot zinciri (x86_64)"):
    // `freestanding_link_test`in AYNI `b.addOptions()` deseni — GERÇEK QEMU
    // boot testinin (`tests/golden/kernel_boot_x86_64_test.zig`) İhtiyaç
    // duyduğu TÜM yolları (zig'in KENDİ yürütülebilir dosyası + `noxc`/
    // linker-script/boot-nesnesi/runtime-nesnesi/kernel-kaynağı) TEK bir
    // yerden (bu dosyadan) geçirir — testin KENDİSİ bu yolları İKİNCİ KEZ
    // hardcode ETMEZ.
    // Aşama 6.3: `-Dnoxc-bin=<yol>` ikili üzerinden çalışan test gruplarını (kernel/dogfood/target_flag/wasm/frontend) başka bir `noxc` ile koşar
    // (ör. `scripts/bootstrap.sh`in stage3 Nox derleyicisi; `scripts/selfhost_corpus.sh`). `tests/cli` için karşılığı `NOXC_BIN`.
    const noxc_bin = b.option([]const u8, "noxc-bin", "İkili üzerinden çalışan testlerin kullanacağı noxc (varsayılan zig-out/bin/noxc)") orelse "zig-out/bin/noxc";
    const kernel_boot_options = b.addOptions();
    kernel_boot_options.addOption([]const u8, "zig_exe_path", b.graph.zig_exe);
    kernel_boot_options.addOption([]const u8, "noxc_path", noxc_bin);
    kernel_boot_options.addOption([]const u8, "kernel_ld_path", "runtime/freestanding/x86_64/kernel.ld");
    kernel_boot_options.addOption([]const u8, "boot_obj_path", "runtime/freestanding/x86_64/boot_x86_64.o");
    kernel_boot_options.addOption([]const u8, "noxrt_kernel_obj_path", "zig-out/lib/noxrt-freestanding-x86_64.o");
    kernel_boot_options.addOption([]const u8, "kernel_src_path", "runtime/freestanding/x86_64/kernel_demo.nox");
    const kernel_boot_mod = b.createModule(.{
        .root_source_file = b.path("tests/golden/kernel_boot_x86_64_test.zig"),
        .target = target,
        .optimize = optimize,
        // `shared_mem_test.zig`'in AYNI gerekçesi — bu dosya `std.c.
        // nanosleep`i (ChildWatchdog'un poll döngüsü) KULLANIR.
        .link_libc = true,
        .imports = &.{
            .{ .name = "build_options", .module = kernel_boot_options.createModule() },
        },
    });
    const kernel_boot_test = b.addTest(.{ .root_module = kernel_boot_mod });
    kernel_boot_test.step.dependOn(&install_noxc.step);
    kernel_boot_test.step.dependOn(&install_noxrt_kernel.step);
    kernel_boot_test.step.dependOn(&compile_boot_x86_64.step);
    kernel_boot_test.step.dependOn(&install_stdlib.step);
    const kernel_boot_test_run = addTimedTestRun(b, kernel_boot_test, win_test_timeout_s);
    test_step.dependOn(&kernel_boot_test_run.step);
    // Faz F.5'in (gelecekteki, AYRI bir tur) İhtiyaç duyacağı TEK çağrı
    // noktası — CI'ye qemu KURULMADAN BU adım ZATEN test_step İçİnde
    // SESSİZCE atlanıyor (bkz. testin KENDİ "qemu yoksa SkipZigTest" notu),
    // AMA opt-in bir `zig build kernel-boot-test` de HAZIR bekler.
    // v2.1.151 (TODO 1.11): aarch64 + riscv64 QEMU `virt` boot testleri (`tests/golden/kernel_boot_qemu_test.zig`; qbe/qemu yoksa atlanır).
    const kernel_boot_qemu_options = b.addOptions();
    kernel_boot_qemu_options.addOption([]const u8, "zig_exe_path", b.graph.zig_exe);
    kernel_boot_qemu_options.addOption([]const u8, "noxc_path", noxc_bin);
    const kernel_boot_qemu_mod = b.createModule(.{
        .root_source_file = b.path("tests/golden/kernel_boot_qemu_test.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true, // `std.c.nanosleep` (Linux'ta libc açıkça bağlanmalı; macOS'ta örtük)
        .imports = &.{
            .{ .name = "build_options", .module = kernel_boot_qemu_options.createModule() },
        },
    });
    const kernel_boot_qemu_test = b.addTest(.{ .root_module = kernel_boot_qemu_mod });
    kernel_boot_qemu_test.step.dependOn(&install_noxc.step);
    kernel_boot_qemu_test.step.dependOn(b.getInstallStep());
    kernel_boot_qemu_test.step.dependOn(&install_stdlib.step);
    const kernel_boot_qemu_run = addTimedTestRun(b, kernel_boot_qemu_test, win_test_timeout_s);
    test_step.dependOn(&kernel_boot_qemu_run.step);
    const kernel_boot_qemu_step = b.step("kernel-boot-qemu-test", "aarch64 + riscv64 QEMU virt çıplak çekirdek boot testlerini çalıştırır (qbe + qemu-system-<arch> gerekir)");
    kernel_boot_qemu_step.dependOn(&kernel_boot_qemu_run.step);

    const kernel_boot_test_step = b.step("kernel-boot-test", "Faz F.4'ün x86_64 QEMU boot testini (GERÇEK bare-metal çalıştırma) çalıştırır — qemu/qbe PATH'te olmalı");
    kernel_boot_test_step.dependOn(&kernel_boot_test_run.step);

    // v4 Faz C madde 1+2 (bkz. nox-teknik-spesifikasyon.md §3.2xx):
    // `kernel_boot_options`in AYNI yol kümesi + `noxc_path`in (hosted
    // karşılaştırma İçİn `noxc run`) VE `dogfood_corpus_path`in (hosted
    // çalıştırma İçİn GERÇEK bir dosya yolu — `@embedFile` SADECE
    // freestanding derlemesi İçİn KULLANILIR) EKLENMESİ.
    const dogfood_options = b.addOptions();
    dogfood_options.addOption([]const u8, "zig_exe_path", b.graph.zig_exe);
    dogfood_options.addOption([]const u8, "noxc_path", noxc_bin);
    dogfood_options.addOption([]const u8, "kernel_ld_path", "runtime/freestanding/x86_64/kernel.ld");
    dogfood_options.addOption([]const u8, "boot_obj_path", "runtime/freestanding/x86_64/boot_x86_64.o");
    dogfood_options.addOption([]const u8, "noxrt_kernel_obj_path", "zig-out/lib/noxrt-freestanding-x86_64.o");
    dogfood_options.addOption([]const u8, "dogfood_corpus_path", "tests/golden/freestanding_dogfood_corpus.nox");
    const dogfood_mod = b.createModule(.{
        .root_source_file = b.path("tests/golden/freestanding_dogfood_test.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "build_options", .module = dogfood_options.createModule() },
        },
    });
    const dogfood_test = b.addTest(.{ .root_module = dogfood_mod });
    dogfood_test.step.dependOn(&install_noxc.step);
    dogfood_test.step.dependOn(&install_noxrt_kernel.step);
    dogfood_test.step.dependOn(&compile_boot_x86_64.step);
    dogfood_test.step.dependOn(&install_stdlib.step);
    const dogfood_test_run = addTimedTestRun(b, dogfood_test, win_test_timeout_s);
    test_step.dependOn(&dogfood_test_run.step);
    const dogfood_test_step = b.step("freestanding-dogfood-test", "Faz C'nin paylaşılan dogfood korpusunu HEM hosted HEM GERÇEK QEMU'da çalıştırıp karşılaştırır — qemu/qbe PATH'te olmalı");
    dogfood_test_step.dependOn(&dogfood_test_run.step);

    // v2.0 madde 8 (bkz. plan dosyası, Faz E): kamuya açık `--target`/
    // `--emit-asm` bayraklarının GERÇEK `noxc build` çağrılarıyla
    // doğrulanması — `kernel_boot_options`nin AYNI `noxc_path` deseni.
    const target_flag_options = b.addOptions();
    target_flag_options.addOption([]const u8, "noxc_path", noxc_bin);
    // v2.0.175: CI (ve release), `scripts/build_qbe.sh` ile yamalı QBE kurar ve `-Drequire-patched-qbe=true` verir; bu durumda yamasız bir QBE `--target windows-x64` tam
    // derlemesinde testi ATLATMAZ, DÜŞÜRÜR (yamanın sessizce kaybolmasını önler). Yerel geliştirmede (stok QBE) test atlanır.
    target_flag_options.addOption(bool, "require_patched_qbe", b.option(bool, "require-patched-qbe", "windows-x64 çapraz bağlama testinde yamasız QBE'yi atlamak yerine başarısız say (CI)") orelse false);
    const target_flag_mod = b.createModule(.{
        .root_source_file = b.path("tests/golden/target_flag_test.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "build_options", .module = target_flag_options.createModule() },
        },
    });
    const target_flag_test = b.addTest(.{ .root_module = target_flag_mod });
    // Bu test `noxc`nin KENDİSİ DIŞINDA (bkz. yukarıdaki `install_noxc`)
    // TÜM YENİ hedef-özgü runtime nesnelerine (`noxrt-linux-x64.o`/vb.)
    // İHTİYAÇ DUYAR — `run_noxc`nin AYNI "TAM kurulum adımına bağımlı ol"
    // deseni (satır ~754).
    target_flag_test.step.dependOn(b.getInstallStep());
    test_step.dependOn(&addTimedTestRun(b, target_flag_test, win_test_timeout_s).step);

    // Faz 10 (WASM): `--target wasm32-wasi` uçtan uca — hem hızlı bir duman kümesi (`test`in parçası; `node`/`zig` yoksa atlar) hem TÜM korpus
    // (opt-in, yavaş: `zig build wasm-corpus-test`).
    const wasm_options = b.addOptions();
    wasm_options.addOption([]const u8, "noxc_path", noxc_bin);
    wasm_options.addOption([]const u8, "runner_path", "compiler/wasm_host.mjs");
    wasm_options.addOption([]const u8, "fetch_driver_path", "tests/golden/wasm_fetch_driver.mjs");
    wasm_options.addOption([]const u8, "signal_driver_path", "tests/golden/wasm_signal_driver.mjs");
    wasm_options.addOption([]const u8, "threads_net_driver_path", "tests/golden/wasm_threads_net_driver.mjs");
    wasm_options.addOption([]const u8, "threads_net_program_path", "tests/golden/wasm_threads_net_program.nox.in");
    wasm_options.addOption([]const u8, "wasm_host_path", "compiler/wasm_host.mjs");
    wasm_options.addOption([]const u8, "tcp_driver_path", "tests/golden/wasm_tcp_driver.mjs");
    wasm_options.addOption([]const u8, "grpc_tls_driver_path", "tests/golden/wasm_grpc_tls_driver.mjs");
    wasm_options.addOption([]const u8, "grpc_tls_program_path", "tests/golden/wasm_grpc_tls_program.nox.in");
    wasm_options.addOption([]const u8, "redis_driver_path", "tests/golden/wasm_redis_driver.mjs");
    wasm_options.addOption([]const u8, "redis_program_path", "tests/golden/redis_program.nox.in");
    wasm_options.addOption([]const u8, "redis_tls_program_path", "tests/golden/redis_tls_program.nox.in");
    wasm_options.addOption([]const u8, "pg_driver_path", "tests/golden/wasm_pg_driver.mjs");
    wasm_options.addOption([]const u8, "serve_driver_path", "tests/golden/wasm_serve_driver.mjs");
    wasm_options.addOption([]const u8, "pg_program_path", "tests/golden/wasm_pg_program.nox.in");
    // v2.0.171: ReleaseFast WASM çalışma zamanı kökü (`NOX_RESOURCE_DIR` olarak noxc'ye verilir); bkz. aşağıdaki `wasm_fast_rt`.
    wasm_options.addOption([]const u8, "wasm_fast_resource_dir", "zig-out/wasm-rt-fast");
    wasm_options.addOption([]const u8, "mysql_driver_path", "tests/golden/wasm_mysql_driver.mjs");
    wasm_options.addOption([]const u8, "policy_driver_path", "tests/golden/wasm_policy_driver.mjs");
    wasm_options.addOption([]const u8, "mysql_program_path", "tests/golden/wasm_mysql_program.nox.in");
    wasm_options.addOption([]const u8, "tcp_program_path", "tests/golden/wasm_tcp_program.nox.in");
    const wasm_target_mod = b.createModule(.{
        .root_source_file = b.path("tests/golden/wasm_target_test.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "build_options", .module = wasm_options.createModule() },
        },
    });
    const wasm_target_test = b.addTest(.{ .root_module = wasm_target_mod });
    wasm_target_test.step.dependOn(b.getInstallStep());
    wasm_target_test.step.dependOn(wasm_rt_step);
    // v2.0.171 regresyon koruması: `wasm-rt` Debug derlemede ReleaseSafe nesne üretir, yani yalnızca `-Doptimize=ReleaseFast` ile görünen bir WASM çalışma zamanı hatası
    // (v2.0.171: host çağrılarının askıdaki programın gölge yığın çerçevelerini ezmesi, bkz. `asyncify.HOST_RESERVE`) `zig build test` Debug'da gizli kalırdı.
    // Bu yüzden asyncify+freestanding çalışma zamanı AYRICA her zaman ReleaseFast olarak, ayrı bir kökte (`zig-out/wasm-rt-fast`) kurulur ve PG testi ona karşı da koşar.
    const wasm_fast_rt = addWasmRuntimeChainTo(b, .ReleaseFast, "runtime/lib_wasm_freestanding.zig", "noxrt-wasm32-freestanding-asyncify", true, true, false, "wasm-rt-fast/lib");
    const wasm_fast_stdlib = b.addInstallDirectory(.{
        .source_dir = b.path("stdlib"),
        .install_dir = .prefix,
        .install_subdir = "wasm-rt-fast/lib/nox/stdlib",
    });
    wasm_target_test.step.dependOn(wasm_fast_rt);
    wasm_target_test.step.dependOn(&wasm_fast_stdlib.step);
    // 7.2c: bu kökün de bağlama tarifi olmalı (yalnız kendi varyantı).
    const wasm_fast_sysroot = b.addSystemCommand(&.{ if (builtin.os.tag == .windows) "python" else "python3", "scripts/gen_sysroots.py", "--zig", b.graph.zig_exe, "--out", b.pathJoin(&.{ b.install_prefix, "wasm-rt-fast", "lib", "sysroot" }), "--only", "noxrt-wasm32-freestanding-asyncify" });
    wasm_fast_sysroot.has_side_effects = true;
    wasm_target_test.step.dependOn(&wasm_fast_sysroot.step);
    const wasm_target_run = addTimedTestRun(b, wasm_target_test, win_test_timeout_s);
    test_step.dependOn(&wasm_target_run.step);
    const wasm_test_step = b.step("wasm-test", "wasm32-wasi ve wasm32-freestanding duman testleri (node + zig gerekir) — 'test'in alt kümesi");
    wasm_test_step.dependOn(&wasm_target_run.step);

    // v2.0.151 (spec §3.353): tarayıcıda çalışan derleyici ön yüzü, yerel `noxc` ile byte-birebir aynı IR'ı üretmeli.
    {
        const fe_options = b.addOptions();
        fe_options.addOption([]const u8, "noxc_path", noxc_bin);
        fe_options.addOption([]const u8, "frontend_wasm_path", "zig-out/lib/noxc-frontend.wasm");
        fe_options.addOption([]const u8, "frontend_driver_path", "tests/golden/wasm_frontend_driver.mjs");
        const fe_test_mod = b.createModule(.{
            .root_source_file = b.path("tests/golden/wasm_frontend_test.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "build_options", .module = fe_options.createModule() }},
        });
        const fe_test = b.addTest(.{ .root_module = fe_test_mod });
        fe_test.step.dependOn(b.getInstallStep());
        fe_test.step.dependOn(wasm_rt_step);
        fe_test.step.dependOn(fc_install_step);
        const fe_run = addTimedTestRun(b, fe_test, win_test_timeout_s);
        test_step.dependOn(&fe_run.step);
        const fe_step = b.step("wasm-frontend-test", "Tarayıcı derleyicisinin ön yüzü yerel noxc ile aynı IR'ı üretiyor mu");
        fe_step.dependOn(&fe_run.step);
    }

    const wasm_corpus_mod = b.createModule(.{
        .root_source_file = b.path("tests/golden/wasm_corpus_test.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "build_options", .module = wasm_options.createModule() },
        },
    });
    const wasm_corpus_test = b.addTest(.{ .root_module = wasm_corpus_mod });
    wasm_corpus_test.step.dependOn(b.getInstallStep());
    wasm_corpus_test.step.dependOn(wasm_rt_step);
    const wasm_corpus_test_step = b.step("wasm-corpus-test", "codegen_cases korpusunun TAMAMINI wasm32-wasi'de (Node WASI) çalıştırıp native .expected ile karşılaştırır — opt-in, YAVAŞ, 'test' adımının PARÇASI DEĞİL");
    wasm_corpus_test_step.dependOn(&addTimedTestRun(b, wasm_corpus_test, win_test_timeout_s).step);
}
