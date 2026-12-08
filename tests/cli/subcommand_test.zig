//! Faz O §P.2 golden testleri: `noxc`nin bir ALT SÜREÇ olarak test edildiği
//! İLK yer (mevcut golden testlerin AKSİNE, bkz. `tests/golden/
//! codegen_golden_test.zig`'in `nox.lexer`/`parser`/`checker`/`codegen`i
//! DOĞRUDAN Zig kütüphane çağrısıyla kullanması) — burada gerçekten kurulu
//! `zig-out/bin/noxc`yi çalıştırıp `build`/`run` alt komutlarını VE
//! geriye-dönük-uyumlu çıplak-dosya (legacy) formunu doğruluyoruz.
//!
//! Önkoşul: `zig build` (bu test adımının kendisi `install` adımına bağımlı
//! olduğundan `zig build test` çalıştırıldığında ZATEN garanti edilir).

const std = @import("std");
const noxc_bin = @import("noxc_bin.zig");
const builtin = @import("builtin");

/// MinGW `-o stem` dosyayı `stem.exe` olarak yazar. `noxc` de aynı eki
/// `built:` satırına ve çalıştırdığı yola koyar.
fn outputPath(a: std.mem.Allocator, dir: []const u8, stem: []const u8) ![]const u8 {
    if (builtin.os.tag == .windows) return std.fmt.allocPrint(a, "{s}/{s}.exe", .{ dir, stem });
    return std.fmt.allocPrint(a, "{s}/{s}", .{ dir, stem });
}

fn noxcPath(a: std.mem.Allocator) ![]const u8 {
    // `build.zig`nin `test_step`i `install_noxrt`e (dolayısıyla `noxc`nin
    // KENDİSİNİN de kurulmuş olmasına) bağımlı olduğundan bu her zaman var
    // olmalıdır (bkz. build.zig, `b.installArtifact(noxc)`).
    _ = a;
    return noxc_bin.rel();
}

/// `noxcPath`in MUTLAK sürümü — `.cwd` İLE farklı bir çalışma dizininde
/// çalıştırılan alt süreçler İÇİN GEREKLİDİR: GÖRELİ bir argv[0]
/// (`"zig-out/bin/noxc"`), test SÜRECİNİN DEĞİL, `.cwd` İLE VERİLEN YENİ
/// çalışma dizinine göre çözülür (GERÇEK bir denemede `processSpawnPosix`
/// çökmesiyle KEŞFEDİLDİ — bkz. `package_resolution_test.zig`nin AYNI
/// belge notu).
fn noxcAbsPath(io: std.Io, a: std.mem.Allocator) ![]const u8 {
    const cwd = try std.process.currentPathAlloc(io, a);
    // `NOXC_BIN` mutlak olabilir (ör. bootstrap stage3, `scripts/selfhost_corpus.sh`): `noxc_bin.abs` onu olduğu gibi bırakır.
    if (std.fs.path.isAbsolute(try noxcPath(a))) return noxcPath(a);
    return std.fs.path.join(a, &.{ cwd, try noxcPath(a) });
}

test "legacy cıplak-dosya formu: build ile birebir aynı davranış" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "hello.nox", .data = "print(\"merhaba\")\n" });

    var path_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const len = try tmp.dir.realPath(io, &path_buf);
    const dir_path = path_buf[0..len];

    const noxc = try noxcPath(a);
    const src_path = try std.fmt.allocPrint(a, "{s}/hello.nox", .{dir_path});
    const bin_path = try outputPath(a, dir_path, "hello");

    const legacy_result = try std.process.run(std.testing.allocator, io, .{
        .argv = &.{ noxc, src_path },
    });
    defer std.testing.allocator.free(legacy_result.stdout);
    defer std.testing.allocator.free(legacy_result.stderr);
    try std.testing.expect(legacy_result.term == .exited and legacy_result.term.exited == 0);
    // `main.zig`nin başarı/hata mesajları `std.debug.print` ile (Zig'in
    // KENDİSİNİN sabit davranışı gereği) HER ZAMAN stderr'e yazılır — bu
    // BU turdaki bir davranış DEĞİŞİKLİĞİ DEĞİL, önceki koddan MİRAS kalan
    // (ve BİLEREK korunan) bir özellik.
    const expected_msg = try std.fmt.allocPrint(a, "built: {s}\n", .{bin_path});
    try std.testing.expectEqualStrings(expected_msg, legacy_result.stderr);

    const run_result = try std.process.run(std.testing.allocator, io, .{ .argv = &.{bin_path} });
    defer std.testing.allocator.free(run_result.stdout);
    defer std.testing.allocator.free(run_result.stderr);
    try std.testing.expectEqualStrings("merhaba\n", run_result.stdout);

    // `build` alt komutu AYNI davranışı üretmeli (yalnızca farklı kullanım
    // mesajı, bkz. main.zig'in `cmdBuild`e geçirdiği `usage` parametresi).
    const build_result = try std.process.run(std.testing.allocator, io, .{
        .argv = &.{ noxc, "build", src_path },
    });
    defer std.testing.allocator.free(build_result.stdout);
    defer std.testing.allocator.free(build_result.stderr);
    try std.testing.expect(build_result.term == .exited and build_result.term.exited == 0);
    try std.testing.expectEqualStrings(expected_msg, build_result.stderr);
}

test "build -o: cikti yolu ozellestirilebilir" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "hello.nox", .data = "print(\"merhaba\")\n" });

    var path_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const len = try tmp.dir.realPath(io, &path_buf);
    const dir_path = path_buf[0..len];

    const noxc = try noxcPath(a);
    const src_path = try std.fmt.allocPrint(a, "{s}/hello.nox", .{dir_path});
    const custom_bin = try outputPath(a, dir_path, "custom_out");

    const result = try std.process.run(std.testing.allocator, io, .{
        .argv = &.{ noxc, "build", "-o", custom_bin, src_path },
    });
    defer std.testing.allocator.free(result.stdout);
    defer std.testing.allocator.free(result.stderr);
    try std.testing.expect(result.term == .exited and result.term.exited == 0);

    const custom_name = if (builtin.os.tag == .windows) "custom_out.exe" else "custom_out";
    try tmp.dir.access(io, custom_name, .{});
}

test "run: programi calistirir, derlendi mesaji basmaz, stdout'u yansitir" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "hello.nox", .data = "print(\"koştu\")\n" });

    var path_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const len = try tmp.dir.realPath(io, &path_buf);
    const dir_path = path_buf[0..len];

    const noxc = try noxcPath(a);
    const src_path = try std.fmt.allocPrint(a, "{s}/hello.nox", .{dir_path});

    var env_map = try std.testing.environ.createMap(std.testing.allocator);
    defer env_map.deinit();
    const home = try std.fmt.allocPrint(a, "{s}/nox-home", .{dir_path});
    try env_map.put("NOX_HOME", home);

    const result = try std.process.run(std.testing.allocator, io, .{
        .argv = &.{ noxc, "run", src_path },
        .environ_map = &env_map,
    });
    defer std.testing.allocator.free(result.stdout);
    defer std.testing.allocator.free(result.stderr);
    try std.testing.expect(result.term == .exited and result.term.exited == 0);
    try std.testing.expectEqualStrings("koştu\n", result.stdout);
    try std.testing.expect(!std.mem.startsWith(u8, result.stdout, "built"));

    // İkili proje klasörüne değil, NOX_HOME önbelleğine yazılır.
    try std.testing.expectError(error.FileNotFound, tmp.dir.access(io, ".nox/cache/bin/hello", .{}));
    try tmp.dir.access(io, "nox-home/cache/run/obj", .{});

    const again = try std.process.run(std.testing.allocator, io, .{
        .argv = &.{ noxc, "run", src_path },
        .environ_map = &env_map,
    });
    defer std.testing.allocator.free(again.stdout);
    defer std.testing.allocator.free(again.stderr);
    try std.testing.expect(again.term == .exited and again.term.exited == 0);
    try std.testing.expectEqualStrings("koştu\n", again.stdout);

    // Ara dosyalar (bin.ll, bin.ssa ...) kalmaz: girdide yalnızca ikili + `used` işaretçisi vardır.
    var obj = try tmp.dir.openDir(io, "nox-home/cache/run/obj", .{ .iterate = true });
    defer obj.close(io);
    var entries: usize = 0;
    var it = obj.iterate();
    while (try it.next(io)) |entry| {
        entries += 1;
        var sub = try obj.openDir(io, entry.name, .{ .iterate = true });
        defer sub.close(io);
        var sub_it = sub.iterate();
        while (try sub_it.next(io)) |f| {
            const is_bin = std.mem.eql(u8, f.name, "bin") or std.mem.eql(u8, f.name, "bin.exe");
            try std.testing.expect(is_bin or std.mem.eql(u8, f.name, "used"));
        }
    }
    try std.testing.expectEqual(@as(usize, 1), entries);

    // `noxc cache prune --all` run önbelleğini boşaltır.
    const pruned = try std.process.run(std.testing.allocator, io, .{
        .argv = &.{ noxc, "cache", "prune", "--all" },
        .environ_map = &env_map,
    });
    defer std.testing.allocator.free(pruned.stdout);
    defer std.testing.allocator.free(pruned.stderr);
    try std.testing.expect(pruned.term == .exited and pruned.term.exited == 0);
    try std.testing.expect(std.mem.indexOf(u8, pruned.stdout, "1 run-cache binaries") != null);
    var obj_after = try tmp.dir.openDir(io, "nox-home/cache/run/obj", .{ .iterate = true });
    defer obj_after.close(io);
    var after_it = obj_after.iterate();
    try std.testing.expect((try after_it.next(io)) == null);
}

test "run: yakalanmamis istisna cikis kodunu sifirdan farkli yansitir" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const source =
        \\class Boom:
        \\    def __init__(self: Boom, message: str) -> None:
        \\        self.message = message
        \\
        \\raise Boom("patladi")
        \\
    ;
    try tmp.dir.writeFile(io, .{ .sub_path = "raiser.nox", .data = source });

    var path_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const len = try tmp.dir.realPath(io, &path_buf);
    const dir_path = path_buf[0..len];

    const noxc = try noxcPath(a);
    const src_path = try std.fmt.allocPrint(a, "{s}/raiser.nox", .{dir_path});

    const result = try std.process.run(std.testing.allocator, io, .{
        .argv = &.{ noxc, "run", src_path },
    });
    defer std.testing.allocator.free(result.stdout);
    defer std.testing.allocator.free(result.stderr);
    try std.testing.expect(result.term == .exited and result.term.exited != 0);
}

test "test: *_test.nox kesfi, karisik gecen/kalan, toplam ozet + cikis kodu" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{
        .sub_path = "ok_test.nox",
        .data = "import nox.test\nnox.test.assert_eq_int(2 + 2, 4, \"toplama\")\n",
    });
    try tmp.dir.createDirPath(io, "sub");
    try tmp.dir.writeFile(io, .{
        .sub_path = "sub/broken_test.nox",
        .data = "import nox.test\nnox.test.assert_eq_int(2 + 2, 5, \"yanlis\")\n",
    });
    try tmp.dir.writeFile(io, .{ .sub_path = "helper.nox", .data = "print(\"yardimci\")\n" });

    var path_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const len = try tmp.dir.realPath(io, &path_buf);
    const dir_path = path_buf[0..len];

    const noxc = try noxcPath(a);
    const result = try std.process.run(std.testing.allocator, io, .{
        .argv = &.{ noxc, "test", dir_path },
    });
    defer std.testing.allocator.free(result.stdout);
    defer std.testing.allocator.free(result.stderr);

    try std.testing.expect(result.term == .exited and result.term.exited == 1);
    try std.testing.expect(std.mem.indexOf(u8, result.stderr, "ok_test.nox") != null);
    try std.testing.expect(std.mem.indexOf(u8, result.stderr, "broken_test.nox") != null);
    try std.testing.expect(std.mem.indexOf(u8, result.stderr, "1 passed, 1 failed (2 total)") != null);
}

test "test: bos dizin -> 0 test dosyasi, cikis kodu 0" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    var path_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const len = try tmp.dir.realPath(io, &path_buf);
    const dir_path = path_buf[0..len];

    const noxc = try noxcPath(a);
    const result = try std.process.run(std.testing.allocator, io, .{
        .argv = &.{ noxc, "test", dir_path },
    });
    defer std.testing.allocator.free(result.stdout);
    defer std.testing.allocator.free(result.stderr);

    try std.testing.expect(result.term == .exited and result.term.exited == 0);
    try std.testing.expect(std.mem.indexOf(u8, result.stderr, "found 0 test files") != null);
}

test "test: isim yalnizca eslesen dosyayi calistirir" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{
        .sub_path = "smtp_case_test.nox",
        .data = "import nox.test\nnox.test.assert_eq_int(1, 1, \"smtp\")\n",
    });
    try tmp.dir.writeFile(io, .{
        .sub_path = "other_test.nox",
        .data = "import nox.test\nnox.test.assert_eq_int(1, 2, \"other\")\n",
    });

    var path_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const len = try tmp.dir.realPath(io, &path_buf);
    const dir_path = path_buf[0..len];
    const noxc = try noxcAbsPath(io, a);
    var env_map = try std.testing.environ.createMap(std.testing.allocator);
    defer env_map.deinit();
    try env_map.put("NOX_HOME", try std.fmt.allocPrint(a, "{s}/nox-home", .{dir_path}));

    const result = try std.process.run(std.testing.allocator, io, .{
        .argv = &.{ noxc, "test", "smtp" },
        .cwd = .{ .path = dir_path },
        .environ_map = &env_map,
    });
    defer std.testing.allocator.free(result.stdout);
    defer std.testing.allocator.free(result.stderr);
    try std.testing.expect(result.term == .exited and result.term.exited == 0);
    try std.testing.expect(std.mem.indexOf(u8, result.stderr, "smtp_case_test.nox") != null);
    try std.testing.expect(std.mem.indexOf(u8, result.stderr, "other_test.nox") == null);
    try std.testing.expect(std.mem.indexOf(u8, result.stderr, "1 passed, 0 failed (1 total)") != null);
}

test "test: derleme hatasi kalan dosyalari calistirmaya devam eder" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{
        .sub_path = "good_test.nox",
        .data = "import nox.test\nnox.test.assert_eq_int(2, 2, \"good\")\n",
    });
    try tmp.dir.writeFile(io, .{
        .sub_path = "bad_test.nox",
        .data = "def (\n",
    });

    var path_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const len = try tmp.dir.realPath(io, &path_buf);
    const dir_path = path_buf[0..len];
    const noxc = try noxcAbsPath(io, a);
    var env_map = try std.testing.environ.createMap(std.testing.allocator);
    defer env_map.deinit();
    try env_map.put("NOX_HOME", try std.fmt.allocPrint(a, "{s}/nox-home", .{dir_path}));

    const result = try std.process.run(std.testing.allocator, io, .{
        .argv = &.{ noxc, "test", dir_path },
        .environ_map = &env_map,
    });
    defer std.testing.allocator.free(result.stdout);
    defer std.testing.allocator.free(result.stderr);
    try std.testing.expect(result.term == .exited and result.term.exited == 1);
    try std.testing.expect(std.mem.indexOf(u8, result.stderr, "good_test.nox") != null);
    try std.testing.expect(std.mem.indexOf(u8, result.stderr, "bad_test.nox") != null);
    try std.testing.expect(std.mem.indexOf(u8, result.stderr, "1 passed, 1 failed (2 total)") != null);
}

// Faz CC.2 (bkz. nox-teknik-spesifikasyon.md §3.54): `fetch`/`update`
// ARTIK GERÇEK bir implementasyona SAHİP (ÖNCEDEN "henuz uygulanmadi"
// basıp exit 1 dönen bir REZERVASYONDU) — buradaki test, HERHANGİ bir
// `nox.json` BULUNAMAYAN bir dizinden çalıştırıldıklarında net bir hata
// İLE (exit 1) BAŞARISIZ OLDUKLARINI doğrular. GERÇEK bir PROJE üzerinde
// getirme/güncelleme davranışı `tests/cli/package_resolution_test.zig`de
// (izole `$NOX_HOME` + yerel git fixture repo'larıyla) doğrulanır.
test "fetch/update: nox.json bulunamayan bir dizinden calistirilirsa net hatayla basarisiz olur" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const noxc = try noxcAbsPath(io, a);

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var path_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const len = try tmp.dir.realPath(io, &path_buf);
    const dir_path = path_buf[0..len];

    inline for (.{ "fetch", "update" }) |sub| {
        const result = try std.process.run(std.testing.allocator, io, .{
            .argv = &.{ noxc, sub },
            .cwd = .{ .path = dir_path },
        });
        defer std.testing.allocator.free(result.stdout);
        defer std.testing.allocator.free(result.stderr);
        try std.testing.expect(result.term == .exited and result.term.exited == 1);
        try std.testing.expect(std.mem.indexOf(u8, result.stderr, "nox.json not found") != null);
    }
}

// Faz T.4b: `noxc fmt` artık GERÇEK bir formatlayıcıdır (bkz.
// `compiler/fmt/formatter.zig`) — `fetch`/`update`in AKSİNE "henüz
// uygulanmadı" DEMEZ, dosyayı YERİNDE (in-place) yeniden yazar.
test "fmt: gercek formatlayici dosyayi yerinde yeniden yazar, IDEMPOTENTTIR" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "messy.nox", .data = "x:int=1+2\nprint(x)\n" });

    var path_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const len = try tmp.dir.realPath(io, &path_buf);
    const dir_path = path_buf[0..len];

    const noxc = try noxcPath(a);
    const src_path = try std.fmt.allocPrint(a, "{s}/messy.nox", .{dir_path});

    const fmt_result = try std.process.run(std.testing.allocator, io, .{
        .argv = &.{ noxc, "fmt", src_path },
    });
    defer std.testing.allocator.free(fmt_result.stdout);
    defer std.testing.allocator.free(fmt_result.stderr);
    try std.testing.expect(fmt_result.term == .exited and fmt_result.term.exited == 0);

    const once = try tmp.dir.readFileAlloc(io, "messy.nox", a, .limited(4096));
    try std.testing.expectEqualStrings("x: int = 1 + 2\nprint(x)\n", once);

    // İkinci kez formatlamak (İDEMPOTENT olmalı) dosyayı DEĞİŞTİRMEMELİ.
    const fmt_again = try std.process.run(std.testing.allocator, io, .{
        .argv = &.{ noxc, "fmt", src_path },
    });
    defer std.testing.allocator.free(fmt_again.stdout);
    defer std.testing.allocator.free(fmt_again.stderr);
    try std.testing.expect(fmt_again.term == .exited and fmt_again.term.exited == 0);
    const twice = try tmp.dir.readFileAlloc(io, "messy.nox", a, .limited(4096));
    try std.testing.expectEqualStrings(once, twice);
}

// Pulse PROVENANCE-001: `noxc version --build-info` stdout'a makine okunur satırlar basar; `commit` ya 7+ karakterlik
// bir revizyon (isteğe bağlı `-dirty` soneki) ya da kaynak git'siz derlendiyse dürüstçe "unknown"dır.
test "version --build-info: surum, commit, zig, hedef ve optimize satirlarini stdout'a basar" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const noxc = try noxcPath(a);

    const r = try std.process.run(std.testing.allocator, io, .{ .argv = &.{ noxc, "version", "--build-info" } });
    defer std.testing.allocator.free(r.stdout);
    defer std.testing.allocator.free(r.stderr);
    try std.testing.expect(r.term == .exited and r.term.exited == 0);
    try std.testing.expect(std.mem.startsWith(u8, r.stdout, "version: "));
    const commit_at = std.mem.indexOf(u8, r.stdout, "\ncommit: ") orelse return error.MissingCommit;
    const rest = r.stdout[commit_at + "\ncommit: ".len ..];
    const commit = rest[0 .. std.mem.indexOfScalar(u8, rest, '\n') orelse rest.len];
    try std.testing.expect(std.mem.eql(u8, commit, "unknown") or commit.len >= 7);
    for ([_][]const u8{ "\nzig: ", "\ntarget: ", "\noptimize: " }) |key| {
        try std.testing.expect(std.mem.indexOf(u8, r.stdout, key) != null);
    }
    // Düz `version` değişmez: tek `noxc <sürüm>` satırı (install.sh'ın güvendiği biçim), stdout boş.
    const plain = try std.process.run(std.testing.allocator, io, .{ .argv = &.{ noxc, "version" } });
    defer std.testing.allocator.free(plain.stdout);
    defer std.testing.allocator.free(plain.stderr);
    try std.testing.expectEqual(@as(usize, 0), plain.stdout.len);
    try std.testing.expect(std.mem.startsWith(u8, plain.stderr, "noxc "));
}

// Pulse NOX-FMT-001/002/003: biçimlendirici anlamı korumalı. Jenerik sınıfın `[T]`si
// silinmez, NUL gibi kontrol baytları metin kaçışı kalır, büyük/küçük float'lar
// `NoSpaceLeft` vermez ve bilimsel gösterimle yeniden yazılır; ikinci geçiş aynı çıktıyı verir.
test "fmt: jenerik sinif parametresi, kontrol kacislari ve buyuk float korunur" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const src =
        "class Box[T]:\n    v: T\n    def __init__(self, v: T) -> None:\n        self.v = v\n" ++
        "z: str = \"A\\x00B\\r\\x7f\"\nbig: float = 1.0e300\ntiny: float = 5e-324\nmid: float = 2.5\n";
    try tmp.dir.writeFile(io, .{ .sub_path = "g.nox", .data = src });

    var path_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const len = try tmp.dir.realPath(io, &path_buf);
    const src_path = try std.fmt.allocPrint(a, "{s}/g.nox", .{path_buf[0..len]});
    const noxc = try noxcPath(a);

    var once: []const u8 = "";
    for (0..2) |round| {
        const r = try std.process.run(std.testing.allocator, io, .{ .argv = &.{ noxc, "fmt", src_path } });
        defer std.testing.allocator.free(r.stdout);
        defer std.testing.allocator.free(r.stderr);
        try std.testing.expect(r.term == .exited and r.term.exited == 0);
        const out = try tmp.dir.readFileAlloc(io, "g.nox", a, .limited(4096));
        try std.testing.expect(std.mem.indexOfScalar(u8, out, 0) == null);
        try std.testing.expect(std.mem.indexOf(u8, out, "class Box[T]:") != null);
        try std.testing.expect(std.mem.indexOf(u8, out, "\"A\\x00B\\r\\x7f\"") != null);
        try std.testing.expect(std.mem.indexOf(u8, out, "big: float = 1.0e300") != null);
        try std.testing.expect(std.mem.indexOf(u8, out, "tiny: float = 5.0e-324") != null);
        if (round == 0) once = out else try std.testing.expectEqualStrings(once, out);
    }
    const chk = try std.process.run(std.testing.allocator, io, .{ .argv = &.{ noxc, "check", src_path } });
    defer std.testing.allocator.free(chk.stdout);
    defer std.testing.allocator.free(chk.stderr);
    try std.testing.expect(chk.term == .exited and chk.term.exited == 0);
}

// Kurulum betiğinin (`install.sh`) doğrulama adımının GÜVENDİĞİ komut —
// `noxc version`/`--version`/`-V` ÜÇÜ de `noxc <build.zig.zon'daki
// version>\n`i basar (bkz. build.zig'in `build_options.version`ı, `main.
// zig`nin `cmdVersion` dalı) — `std.debug.print` KULLANDIĞINDAN (bu
// dosyanın İLK testindeki AYNI not gibi) stderr'e yazılır, stdout'a DEĞİL.
// `-v` (küçük harf) `build`in AYRINTILI-döküm bayrağıyla ÇAKIŞTIĞINDAN
// BİLEREK `-V` (büyük harf) kullanılır.
test "version: version/--version/-V ÜÇÜ de AYNI 'noxc <surum>' satırını basar" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const noxc = try noxcPath(a);

    inline for (.{ "version", "--version", "-V" }) |flag| {
        const result = try std.process.run(std.testing.allocator, io, .{
            .argv = &.{ noxc, flag },
        });
        defer std.testing.allocator.free(result.stdout);
        defer std.testing.allocator.free(result.stderr);
        try std.testing.expect(result.term == .exited and result.term.exited == 0);
        try std.testing.expect(std.mem.startsWith(u8, result.stderr, "noxc "));
        try std.testing.expect(result.stderr.len > "noxc \n".len);
    }
}

// Faz CC.2.2 (bkz. nox-teknik-spesifikasyon.md §3.56): `noxc init`
// (argümansız) CWD'nin KENDİSİNDE bir `nox.json`/`main.nox`/`.gitignore`
// oluşturur — üretilen proje GERÇEKTEN `noxc build` + çalıştırılabilir
// olmalı (yalnızca dosyaların VAR OLMASI değil, İÇERİKLERİNİN de GEÇERLİ
// olduğu kanıtlanır). İKİNCİ bir `init` ÇAĞRISI (var olan bir projeyi
// YANLIŞLIKLA silmemek İçin) net bir hatayla (exit 1) BAŞARISIZ OLMALI.
test "init: argumansiz CWD'de proje iskeleti olusturur, uretilen proje GERCEKTEN calisir, ikinci init reddeder" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const noxc = try noxcAbsPath(io, a);

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var path_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const len = try tmp.dir.realPath(io, &path_buf);
    const dir_path = path_buf[0..len];

    const init1 = try std.process.run(std.testing.allocator, io, .{
        .argv = &.{ noxc, "init" },
        .cwd = .{ .path = dir_path },
    });
    defer std.testing.allocator.free(init1.stdout);
    defer std.testing.allocator.free(init1.stderr);
    if (init1.term != .exited or init1.term.exited != 0) {
        std.debug.print("init basarisiz, stderr: {s}\n", .{init1.stderr});
    }
    try std.testing.expect(init1.term == .exited and init1.term.exited == 0);
    try tmp.dir.access(io, "nox.json", .{});
    try tmp.dir.access(io, "main.nox", .{});
    try tmp.dir.access(io, ".gitignore", .{});

    // Uretilen main.nox GERCEKTEN derlenip calisir olmali.
    const main_path = try std.fmt.allocPrint(a, "{s}/main.nox", .{dir_path});
    const bin_path = try std.fmt.allocPrint(a, "{s}/main", .{dir_path});
    const build_result = try std.process.run(std.testing.allocator, io, .{
        .argv = &.{ noxc, "build", main_path },
    });
    defer std.testing.allocator.free(build_result.stdout);
    defer std.testing.allocator.free(build_result.stderr);
    if (build_result.term != .exited or build_result.term.exited != 0) {
        std.debug.print("build basarisiz, stderr: {s}\n", .{build_result.stderr});
    }
    try std.testing.expect(build_result.term == .exited and build_result.term.exited == 0);

    const run_result = try std.process.run(std.testing.allocator, io, .{ .argv = &.{bin_path} });
    defer std.testing.allocator.free(run_result.stdout);
    defer std.testing.allocator.free(run_result.stderr);
    try std.testing.expectEqualStrings("merhaba, nox!\n", run_result.stdout);

    // Ikinci init AYNI dizinde -- var olan projeyi SILMEMELI, net hatayla basarisiz olmali.
    const init2 = try std.process.run(std.testing.allocator, io, .{
        .argv = &.{ noxc, "init" },
        .cwd = .{ .path = dir_path },
    });
    defer std.testing.allocator.free(init2.stdout);
    defer std.testing.allocator.free(init2.stderr);
    try std.testing.expect(init2.term == .exited and init2.term.exited == 1);
    try std.testing.expect(std.mem.indexOf(u8, init2.stderr, "already exists") != null);
}

test "init: isimli cagri YENI bir alt dizin olusturup icinde baslatir" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const noxc = try noxcAbsPath(io, a);

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var path_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const len = try tmp.dir.realPath(io, &path_buf);
    const dir_path = path_buf[0..len];

    const result = try std.process.run(std.testing.allocator, io, .{
        .argv = &.{ noxc, "init", "myproj" },
        .cwd = .{ .path = dir_path },
    });
    defer std.testing.allocator.free(result.stdout);
    defer std.testing.allocator.free(result.stderr);
    try std.testing.expect(result.term == .exited and result.term.exited == 0);

    const manifest = try tmp.dir.readFileAlloc(io, "myproj/nox.json", a, .limited(4096));
    try std.testing.expect(std.mem.indexOf(u8, manifest, "\"myproj\"") != null);
}

// Faz CC.2.2: `noxc check`, `build`in AKSİNE codegen/`qbe`/`cc`
// TETİKLEMEMELİ — GEÇERLİ bir dosyada exit 0 + "tip hatasi yok" basmalı,
// HİÇBİR `.ssa`/`.s`/ikili ARTIFACT ÜRETMEMELİ; tip hatalı bir dosyada
// exit 1 + "tip hatasi" içeren bir mesaj basmalı.
test "check: gecerli dosyada codegen'e HIC girmeden basarili, hatali dosyada net tip hatasi" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const noxc = try noxcAbsPath(io, a);

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "ok.nox", .data = "print(\"merhaba\")\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "bad.nox", .data = "x: int = \"yanlis tip\"\n" });
    var path_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const len = try tmp.dir.realPath(io, &path_buf);
    const dir_path = path_buf[0..len];

    const ok_path = try std.fmt.allocPrint(a, "{s}/ok.nox", .{dir_path});
    const ok_result = try std.process.run(std.testing.allocator, io, .{
        .argv = &.{ noxc, "check", ok_path },
    });
    defer std.testing.allocator.free(ok_result.stdout);
    defer std.testing.allocator.free(ok_result.stderr);
    if (ok_result.term != .exited or ok_result.term.exited != 0) {
        std.debug.print("check basarisiz, stderr: {s}\n", .{ok_result.stderr});
    }
    try std.testing.expect(ok_result.term == .exited and ok_result.term.exited == 0);
    try std.testing.expect(std.mem.indexOf(u8, ok_result.stderr, "no type errors") != null);
    // `check` codegen/`qbe`/`cc`e HIC GIRMEMELI -- hicbir artifact YOK.
    try std.testing.expectError(error.FileNotFound, tmp.dir.access(io, "ok.ssa", .{}));
    try std.testing.expectError(error.FileNotFound, tmp.dir.access(io, "ok", .{}));

    const bad_path = try std.fmt.allocPrint(a, "{s}/bad.nox", .{dir_path});
    const bad_result = try std.process.run(std.testing.allocator, io, .{
        .argv = &.{ noxc, "check", bad_path },
    });
    defer std.testing.allocator.free(bad_result.stdout);
    defer std.testing.allocator.free(bad_result.stderr);
    try std.testing.expect(bad_result.term == .exited and bad_result.term.exited == 1);
    try std.testing.expect(std.mem.indexOf(u8, bad_result.stderr, "type error") != null);
}

// Faz 1 decorator (bkz. plan dosyası "Decorator sözdizimi + metadata-tabanlı
// metaprogramming" §6): `noxc expand`, decorator metadata'sını STDOUT'a
// yazdırır (`check`in AKSİNE codegen'e HİÇ GİRMEDEN) — kullanıcının
// decorator'larının DOĞRU ayrıştırıldığını doğrulaması içindir.
test "expand: decorator metadata'sini stdout'a yazdirir, decoratorsuz dosyada 'bulunamadi' basar" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const noxc = try noxcPath(a);

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{
        .sub_path = "deco.nox",
        .data =
        \\from nox.router import Context
        \\from nox.http import HttpResponse
        \\
        \\@get("/users/:id")
        \\def show_user(ctx: Context) -> HttpResponse:
        \\    return HttpResponse(200, "hi", {})
        \\
        \\@admin("only", "x")
        \\def other() -> int:
        \\    return 1
        \\
        ,
    });
    try tmp.dir.writeFile(io, .{ .sub_path = "plain.nox", .data = "print(\"merhaba\")\n" });

    var path_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const len = try tmp.dir.realPath(io, &path_buf);
    const dir_path = path_buf[0..len];

    const deco_path = try std.fmt.allocPrint(a, "{s}/deco.nox", .{dir_path});
    const deco_result = try std.process.run(std.testing.allocator, io, .{
        .argv = &.{ noxc, "expand", deco_path },
    });
    defer std.testing.allocator.free(deco_result.stdout);
    defer std.testing.allocator.free(deco_result.stderr);
    if (deco_result.term != .exited or deco_result.term.exited != 0) {
        std.debug.print("expand basarisiz, stderr: {s}\n", .{deco_result.stderr});
    }
    try std.testing.expect(deco_result.term == .exited and deco_result.term.exited == 0);
    try std.testing.expect(std.mem.indexOf(u8, deco_result.stdout, "2 decorator(s) found") != null);
    try std.testing.expect(std.mem.indexOf(u8, deco_result.stdout, "@get(\"/users/:id\") -> show_user") != null);
    try std.testing.expect(std.mem.indexOf(u8, deco_result.stdout, "[handler: (Context) -> HttpResponse]") != null);
    try std.testing.expect(std.mem.indexOf(u8, deco_result.stdout, "@admin(\"only\", \"x\") -> other") != null);

    const plain_path = try std.fmt.allocPrint(a, "{s}/plain.nox", .{dir_path});
    const plain_result = try std.process.run(std.testing.allocator, io, .{
        .argv = &.{ noxc, "expand", plain_path },
    });
    defer std.testing.allocator.free(plain_result.stdout);
    defer std.testing.allocator.free(plain_result.stderr);
    try std.testing.expect(plain_result.term == .exited and plain_result.term.exited == 0);
    try std.testing.expect(std.mem.indexOf(u8, plain_result.stdout, "decorator not found") != null);
}

// Faz CC.2.3 (bkz. nox-teknik-spesifikasyon.md §3.58): `noxc` çıktısı
// artık `printErr`/`printOk` İLE (TTY VE `NO_COLOR` tespitine göre) ANSI
// renk kodlarıyla SARILABİLİR — AMA `std.process.run`ın YAKALADIĞI stdout/
// stderr HER ZAMAN bir BORU HATTIDIR (GERÇEK bir TTY DEĞİL), bu yüzden
// GÜVENLİ VARSAYILAN davranış (renklendirme OTOMATİK devre dışı kalır,
// script/CI TÜKETİCİLERİ ham metni GÖRÜR) BURADA AÇIKÇA doğrulanır —
// HİÇBİR `\x1b` (ESC) baytı stderr'e SIZMAMALI.
test "renklendirme: TTY olmayan (boru hatti) ciktida HICBIR ANSI kacis dizisi sizmaz" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const noxc = try noxcPath(a);

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "bad.nox", .data = "x: int = \"yanlis tip\"\n" });
    var path_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const len = try tmp.dir.realPath(io, &path_buf);
    const dir_path = path_buf[0..len];
    const bad_path = try std.fmt.allocPrint(a, "{s}/bad.nox", .{dir_path});

    const result = try std.process.run(std.testing.allocator, io, .{
        .argv = &.{ noxc, "check", bad_path },
    });
    defer std.testing.allocator.free(result.stdout);
    defer std.testing.allocator.free(result.stderr);
    try std.testing.expect(result.term == .exited and result.term.exited == 1);
    try std.testing.expect(std.mem.indexOf(u8, result.stderr, "type error") != null);
    try std.testing.expect(std.mem.indexOfScalar(u8, result.stderr, 0x1b) == null);
}
