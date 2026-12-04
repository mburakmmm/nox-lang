//! Faz O §P.6 uçtan-uca çapraz-repo golden testi: kurulu `zig-out/bin/noxc`yi
//! (bir ALT SÜREÇ olarak) gerçek bir üçüncü-taraf paket bağımlılığıyla
//! (`nox.json`'ın `requires[]`i, yerel bir git fixture repo'ya işaret eder)
//! `build`/`run` alt komutlarıyla çalıştırıp doğru derlenmiş/çalıştırılmış
//! çıktıyı doğrular. `$NOX_HOME`, `std.testing.environ.createMap` ile
//! MEVCUT ortamın bir kopyası üzerine `NOX_HOME` EKLENEREK izole edilir —
//! gerçek `~/.nox`a ASLA dokunulmaz (bkz. P.5'in AYNI hermetik-test
//! disiplini, `compiler/pkg/fetch.zig`nin `fetchToCache`i).

const std = @import("std");
const noxc_bin = @import("noxc_bin.zig");
const builtin = @import("builtin");

fn noxcPath() []const u8 {
    return noxc_bin.rel();
}

/// `noxcPath`in MUTLAK sürümü — `.cwd` İLE farklı bir çalışma dizininde
/// (ör. bir fixture proje kökünde) çalıştırılan alt süreçler İÇİN
/// GEREKLİDİR: `std.process.run`ın `argv[0]`i, GÖRELİ bir yol İSE (`"zig-
/// out/bin/noxc"` gibi) test SÜRECİNİN DEĞİL, `.cwd` İLE VERİLEN YENİ
/// çalışma dizinine göre çözülür — bu YÜZDEN `.cwd` KULLANAN çağrı
/// siteleri BURADAKİ mutlak yolu kullanmalıdır (GERÇEK bir denemede
/// `ENOENT`-benzeri bir `processSpawnPosix` çökmesiyle KEŞFEDİLDİ).
fn noxcAbsPath(io: std.Io, a: std.mem.Allocator) ![]const u8 {
    const cwd = try std.process.currentPathAlloc(io, a);
    return noxc_bin.abs(a, cwd);
}

fn absPath(io: std.Io, dir: std.Io.Dir, buf: []u8) ![]const u8 {
    const len = try dir.realPath(io, buf);
    // `nox.json` içine gömülen `\` JSON kaçışıdır (`\a`, `\t`). Git ve
    // `noxc` `D:/...` biçimini de yol sayar.
    std.mem.replaceScalar(u8, buf[0..len], '\\', '/');
    return buf[0..len];
}

fn builtBin(a: std.mem.Allocator, dir: []const u8) ![]const u8 {
    const name = if (builtin.os.tag == .windows) "main.exe" else "main";
    return std.fmt.allocPrint(a, "{s}/{s}", .{ dir, name });
}

fn initFixtureRepo(io: std.Io, allocator: std.mem.Allocator, dir_path: []const u8) !void {
    const steps = [_][]const []const u8{
        &.{ "git", "init", "-q", "-b", "main" },
        &.{ "git", "-c", "user.email=test@example.com", "-c", "user.name=test", "add", "." },
        &.{ "git", "-c", "user.email=test@example.com", "-c", "user.name=test", "commit", "-q", "-m", "init" },
    };
    for (steps) |argv| {
        const result = try std.process.run(allocator, io, .{ .argv = argv, .cwd = .{ .path = dir_path } });
        defer allocator.free(result.stdout);
        defer allocator.free(result.stderr);
        if (result.term != .exited or result.term.exited != 0) {
            std.debug.print("fixture git komutu basarisiz: {s}\n", .{result.stderr});
            return error.FixtureSetupFailed;
        }
    }
}

test "ucdan uca: nox.json requires ile ucuncu-taraf paket cozumlenir, build+run dogru calisir" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // 1) Fixture "paket": tek bir .nox dosyası ihraç eden yerel bir git repo.
    var pkg = std.testing.tmpDir(.{});
    defer pkg.cleanup();
    try pkg.dir.writeFile(io, .{
        .sub_path = "util.nox",
        .data =
        \\def double(x: int) -> int:
        \\    return x * 2
        \\
        ,
    });
    var pkg_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const pkg_path = try absPath(io, pkg.dir, &pkg_buf);
    try initFixtureRepo(io, std.testing.allocator, pkg_path);

    // 2) Fixture "proje": paketi `requires[]` ile bildiren bir nox.json + onu
    // kullanan bir main.nox.
    var proj = std.testing.tmpDir(.{});
    defer proj.cleanup();
    var proj_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const proj_path = try absPath(io, proj.dir, &proj_buf);

    const manifest_json = try std.fmt.allocPrint(a,
        \\{{"name":"proj","entry":"main.nox","requires":[{{"alias":"mypkg","repo":"{s}","ref":"main"}}]}}
    , .{pkg_path});
    try proj.dir.writeFile(io, .{ .sub_path = "nox.json", .data = manifest_json });
    try proj.dir.writeFile(io, .{
        .sub_path = "main.nox",
        .data =
        \\import mypkg.util
        \\
        \\print(mypkg.util.double(21))
        \\
        ,
    });

    // 3) Izole $NOX_HOME: gercek ~/.nox'a HIC dokunulmaz.
    var home = std.testing.tmpDir(.{});
    defer home.cleanup();
    var home_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const home_path = try absPath(io, home.dir, &home_buf);

    var env_map = try std.testing.environ.createMap(std.testing.allocator);
    defer env_map.deinit();
    try env_map.put("NOX_HOME", home_path);

    const main_path = try std.fmt.allocPrint(a, "{s}/main.nox", .{proj_path});
    const bin_path = try builtBin(a, proj_path);

    const build_result = try std.process.run(std.testing.allocator, io, .{
        .argv = &.{ noxcPath(), "build", main_path },
        .environ_map = &env_map,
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
    try std.testing.expectEqualStrings("42\n", run_result.stdout);

    // 4) nox.lock yazilmis olmali (SHA ile).
    try proj.dir.access(io, "nox.lock", .{});

    // 5) Kaynak fixture repo YOK EDILSE BILE (lock+onbellek sayesinde)
    // IKINCI bir build TAMAMEN offline basarili olmali.
    try pkg.dir.deleteTree(io, ".git");
    const built_name = if (builtin.os.tag == .windows) "main.exe" else "main";
    try proj.dir.deleteFile(io, built_name);

    const second_build = try std.process.run(std.testing.allocator, io, .{
        .argv = &.{ noxcPath(), "build", main_path },
        .environ_map = &env_map,
    });
    defer std.testing.allocator.free(second_build.stdout);
    defer std.testing.allocator.free(second_build.stderr);
    try std.testing.expect(second_build.term == .exited and second_build.term.exited == 0);
}

test "ucdan uca: bilinmeyen alias acik hata mesajiyla basarisiz olur" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var proj = std.testing.tmpDir(.{});
    defer proj.cleanup();
    var proj_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const proj_path = try absPath(io, proj.dir, &proj_buf);

    try proj.dir.writeFile(io, .{ .sub_path = "nox.json", .data = "{\"name\":\"proj\",\"entry\":\"main.nox\"}" });
    try proj.dir.writeFile(io, .{
        .sub_path = "main.nox",
        .data = "import unknownpkg.thing\n\nprint(unknownpkg.thing.foo())\n",
    });

    var home = std.testing.tmpDir(.{});
    defer home.cleanup();
    var home_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const home_path = try absPath(io, home.dir, &home_buf);

    var env_map = try std.testing.environ.createMap(std.testing.allocator);
    defer env_map.deinit();
    try env_map.put("NOX_HOME", home_path);

    const main_path = try std.fmt.allocPrint(a, "{s}/main.nox", .{proj_path});
    const result = try std.process.run(std.testing.allocator, io, .{
        .argv = &.{ noxcPath(), "build", main_path },
        .environ_map = &env_map,
    });
    defer std.testing.allocator.free(result.stdout);
    defer std.testing.allocator.free(result.stderr);

    try std.testing.expect(result.term == .exited and result.term.exited == 1);
    try std.testing.expect(std.mem.indexOf(u8, result.stderr, "unknown alias") != null);
}

// Faz O §P.7 (bkz. plan dosyası "Faz O" bölümü, nox-teknik-spesifikasyon.md
// §3.6): planın ORİJİNAL endişesi — "iki farklı üçüncü-taraf paketi AYNI
// noktalı adı (ör. ikisi de `util.parse`) ihraç ederse mangling ÇAKIŞIR" —
// bu, P.4'ün `validateManifest`inin (bkz. `project.zig`) `requires[].alias`
// BENZERSİZLİĞİNİ ZORUNLU KILMASIYLA, ayrı bir hash-önekleme şeması
// EKLENMEDEN, ZATEN kapanmıştı: `module_loader`ın mangling'i HER ZAMAN
// alias'ı (projede BENZERSİZLİĞİ GARANTİLİ) segment zincirinin BAŞINA
// koyar, bu yüzden İKİ farklı alias ASLA aynı mangled isme ÇÖZÜLEMEZ. Bu
// test bunu KANITLAR: iki fixture paket, İKİSİ de `util.parse` adlı bir
// fonksiyon İHRAÇ EDER, TEK projede İKİ farklı alias ile TÜKETİLİR — HEM
// linker çakışması OLMADIĞI HEM her çağrı sitesinin KENDİ paketinin
// implementasyonuna (ayırt edilebilir çalışma-zamanı çıktısıyla) doğru
// çözüldüğü doğrulanır.
test "P.7: iki farkli paket ayni adli fonksiyonu ihrac ederse mangling CAKISMAZ" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var pkg_a = std.testing.tmpDir(.{});
    defer pkg_a.cleanup();
    try pkg_a.dir.writeFile(io, .{
        .sub_path = "util.nox",
        .data = "def parse(x: int) -> int:\n    return x + 100\n",
    });
    var pkg_a_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const pkg_a_path = try absPath(io, pkg_a.dir, &pkg_a_buf);
    try initFixtureRepo(io, std.testing.allocator, pkg_a_path);

    var pkg_b = std.testing.tmpDir(.{});
    defer pkg_b.cleanup();
    try pkg_b.dir.writeFile(io, .{
        .sub_path = "util.nox",
        .data = "def parse(x: int) -> int:\n    return x + 200\n",
    });
    var pkg_b_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const pkg_b_path = try absPath(io, pkg_b.dir, &pkg_b_buf);
    try initFixtureRepo(io, std.testing.allocator, pkg_b_path);

    var proj = std.testing.tmpDir(.{});
    defer proj.cleanup();
    var proj_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const proj_path = try absPath(io, proj.dir, &proj_buf);

    const manifest_json = try std.fmt.allocPrint(a,
        \\{{"name":"proj","entry":"main.nox","requires":[{{"alias":"pkga","repo":"{s}","ref":"main"}},{{"alias":"pkgb","repo":"{s}","ref":"main"}}]}}
    , .{ pkg_a_path, pkg_b_path });
    try proj.dir.writeFile(io, .{ .sub_path = "nox.json", .data = manifest_json });
    try proj.dir.writeFile(io, .{
        .sub_path = "main.nox",
        .data =
        \\import pkga.util
        \\import pkgb.util
        \\
        \\print(pkga.util.parse(1))
        \\print(pkgb.util.parse(1))
        \\
        ,
    });

    var home = std.testing.tmpDir(.{});
    defer home.cleanup();
    var home_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const home_path = try absPath(io, home.dir, &home_buf);

    var env_map = try std.testing.environ.createMap(std.testing.allocator);
    defer env_map.deinit();
    try env_map.put("NOX_HOME", home_path);

    const main_path = try std.fmt.allocPrint(a, "{s}/main.nox", .{proj_path});
    const bin_path = try builtBin(a, proj_path);

    const build_result = try std.process.run(std.testing.allocator, io, .{
        .argv = &.{ noxcPath(), "build", main_path },
        .environ_map = &env_map,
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
    try std.testing.expectEqualStrings("101\n201\n", run_result.stdout);
}

// Faz NN.2 (bkz. proje belleği "nyx v2 limitasyon listesi doğrulaması"):
// `import pkg.module` (nitelikli import, `from pkg.module import X` DEĞİL)
// sonrası, o modülün bir sınıf tipini TİP-AÇIKLAMASI konumunda (`x:
// pkg.module.ClassName`) adlandırabilmek — ÖNCEDEN parser `UnexpectedToken`
// veriyordu (tip adı İçin TEK bir `identifier` token'ı bekleniyordu, noktalı
// yol DEĞİL). Bu test var_decl + fonksiyon parametresi + dönüş tipinin
// ÜÇÜNDE de nitelikli tip adını, bir GERÇEK üçüncü-taraf paket bağımlılığı
// ÜZERİNDEN doğrular.
test "ucdan uca: nitelikli (pkg.module.Sinif) tip adi var_decl/parametre/donus tipinde calisir" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var pkg = std.testing.tmpDir(.{});
    defer pkg.cleanup();
    try pkg.dir.writeFile(io, .{
        .sub_path = "records.nox",
        .data =
        \\class Record:
        \\    def __init__(self: Record, name: str) -> None:
        \\        self.name = name
        \\
        \\def make(name: str) -> Record:
        \\    return Record(name)
        \\
        ,
    });
    var pkg_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const pkg_path = try absPath(io, pkg.dir, &pkg_buf);
    try initFixtureRepo(io, std.testing.allocator, pkg_path);

    var proj = std.testing.tmpDir(.{});
    defer proj.cleanup();
    var proj_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const proj_path = try absPath(io, proj.dir, &proj_buf);

    const manifest_json = try std.fmt.allocPrint(a,
        \\{{"name":"proj","entry":"main.nox","requires":[{{"alias":"mypkg","repo":"{s}","ref":"main"}}]}}
    , .{pkg_path});
    try proj.dir.writeFile(io, .{ .sub_path = "nox.json", .data = manifest_json });
    try proj.dir.writeFile(io, .{
        .sub_path = "main.nox",
        .data =
        \\import mypkg.records
        \\
        \\def wrap(r: mypkg.records.Record) -> mypkg.records.Record:
        \\    return r
        \\
        \\x: mypkg.records.Record = mypkg.records.make("alice")
        \\y: mypkg.records.Record = wrap(x)
        \\print(y.name)
        \\
        ,
    });

    var home = std.testing.tmpDir(.{});
    defer home.cleanup();
    var home_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const home_path = try absPath(io, home.dir, &home_buf);

    var env_map = try std.testing.environ.createMap(std.testing.allocator);
    defer env_map.deinit();
    try env_map.put("NOX_HOME", home_path);

    const main_path = try std.fmt.allocPrint(a, "{s}/main.nox", .{proj_path});
    const bin_path = try builtBin(a, proj_path);

    const build_result = try std.process.run(std.testing.allocator, io, .{
        .argv = &.{ noxcPath(), "build", main_path },
        .environ_map = &env_map,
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
    try std.testing.expectEqualStrings("alice\n", run_result.stdout);
}

// Faz NN.3 (bkz. proje belleği "nyx v2 limitasyon listesi doğrulaması",
// limitasyon #5): bir paketin KENDİ İÇ import'ları (ör. `pkg/other.nox`nin
// KENDİ `import realpkg.foo`su) ÖNCEDEN TÜKETİCİNİN seçtiği alias'a karşı
// çözülüyordu — yani paket YALNIZCA tüketici TESADÜFEN aynı alias'ı seçerse
// çalışıyordu. Bu test, paketin KENDİ `nox.json`ındaki `name` alanını
// KULLANARAK (tüketicinin BİLEREK FARKLI bir alias seçtiği bir senaryoda)
// paketin transitif kendi-içi import'unun DOĞRU çözüldüğünü kanıtlar.
test "ucdan uca: paketin kendi ic import'u KENDI adiyla cozulur (tuketici FARKLI alias secse bile)" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var pkg = std.testing.tmpDir(.{});
    defer pkg.cleanup();
    try pkg.dir.writeFile(io, .{ .sub_path = "nox.json", .data = "{\"name\":\"realpkg\",\"entry\":\"main.nox\"}" });
    try pkg.dir.writeFile(io, .{
        .sub_path = "runtime.nox",
        .data =
        \\import realpkg.other
        \\
        \\def begin() -> str:
        \\    return realpkg.other.helper()
        \\
        ,
    });
    try pkg.dir.writeFile(io, .{
        .sub_path = "other.nox",
        .data = "def helper() -> str:\n    return \"merhaba realpkg'den\"\n",
    });
    try pkg.dir.writeFile(io, .{ .sub_path = "main.nox", .data = "print(\"kullanilmayan giris\")\n" });
    var pkg_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const pkg_path = try absPath(io, pkg.dir, &pkg_buf);
    try initFixtureRepo(io, std.testing.allocator, pkg_path);

    var proj = std.testing.tmpDir(.{});
    defer proj.cleanup();
    var proj_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const proj_path = try absPath(io, proj.dir, &proj_buf);

    // Tüketici BİLEREK paketin kendi adından ("realpkg") FARKLI bir alias
    // ("consumeralias") seçiyor — düzeltmeden ÖNCE bu senaryo `error.
    // ModuleNotFound` ile başarısız OLURDU.
    const manifest_json = try std.fmt.allocPrint(a,
        \\{{"name":"proj","entry":"main.nox","requires":[{{"alias":"consumeralias","repo":"{s}","ref":"main"}}]}}
    , .{pkg_path});
    try proj.dir.writeFile(io, .{ .sub_path = "nox.json", .data = manifest_json });
    try proj.dir.writeFile(io, .{
        .sub_path = "main.nox",
        .data =
        \\import consumeralias.runtime
        \\
        \\print(consumeralias.runtime.begin())
        \\
        ,
    });

    var home = std.testing.tmpDir(.{});
    defer home.cleanup();
    var home_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const home_path = try absPath(io, home.dir, &home_buf);

    var env_map = try std.testing.environ.createMap(std.testing.allocator);
    defer env_map.deinit();
    try env_map.put("NOX_HOME", home_path);

    const main_path = try std.fmt.allocPrint(a, "{s}/main.nox", .{proj_path});
    const bin_path = try builtBin(a, proj_path);

    const build_result = try std.process.run(std.testing.allocator, io, .{
        .argv = &.{ noxcPath(), "build", main_path },
        .environ_map = &env_map,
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
    try std.testing.expectEqualStrings("merhaba realpkg'den\n", run_result.stdout);
}

// v2.2.114 (Chronos NXL-007, noxPY UR-016.1): tüketici paketi kendi adından FARKLI bir takma adla eklediğinde paket içi `realpkg.x` ile tüketicinin
// `aliasa.x`i AYNI dosyayı iki modül kimliğiyle yüklüyordu (`DuplicateDefinition: protocol already defined: Clock`). Kimlik paketin kendi adına
// kanonikleştirilir: protokol, jenerik sınıf, nitelikli tip/çağrı ve aynı pakete iki takma adla (kendi adı dahil) erişim birlikte çalışmalı.
test "ucdan uca: farkli takma adla eklenen paket kendi adiyla ic import yapsa da modul tek kimlikle yuklenir" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var pkg = std.testing.tmpDir(.{});
    defer pkg.cleanup();
    try pkg.dir.writeFile(io, .{ .sub_path = "nox.json", .data = "{\"name\":\"realpkg\",\"entry\":\"main.nox\"}" });
    try pkg.dir.writeFile(io, .{
        .sub_path = "clock.nox",
        .data =
        \\protocol Clock:
        \\    def now(self: Clock) -> int:
        \\        pass
        \\
        \\class Box[T]:
        \\    def __init__(self, v: T) -> None:
        \\        self.v = v
        \\
        \\class Fixed:
        \\    def __init__(self, t: int) -> None:
        \\        self.t = t
        \\
        \\    def now(self) -> int:
        \\        return self.t
        \\
        ,
    });
    try pkg.dir.writeFile(io, .{
        .sub_path = "engine.nox",
        .data =
        \\import realpkg.clock
        \\from realpkg.clock import Clock
        \\
        \\def read(c: Clock) -> int:
        \\    return c.now()
        \\
        \\def boxed(n: int) -> realpkg.clock.Box[int]:
        \\    return realpkg.clock.Box[int](n)
        \\
        ,
    });
    try pkg.dir.writeFile(io, .{ .sub_path = "main.nox", .data = "print(0)\n" });
    var pkg_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const pkg_path = try absPath(io, pkg.dir, &pkg_buf);
    try initFixtureRepo(io, std.testing.allocator, pkg_path);

    var proj = std.testing.tmpDir(.{});
    defer proj.cleanup();
    var proj_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const proj_path = try absPath(io, proj.dir, &proj_buf);
    const manifest_json = try std.fmt.allocPrint(a,
        \\{{"name":"proj","entry":"main.nox","requires":[{{"alias":"aliasa","repo":"{s}","ref":"main"}},{{"alias":"realpkg","repo":"{s}","ref":"main"}}]}}
    , .{ pkg_path, pkg_path });
    try proj.dir.writeFile(io, .{ .sub_path = "nox.json", .data = manifest_json });
    try proj.dir.writeFile(io, .{
        .sub_path = "main.nox",
        .data =
        \\import aliasa.clock
        \\import aliasa.engine
        \\from aliasa.clock import Clock, Fixed
        \\from realpkg.engine import read
        \\
        \\c: Clock = Fixed(7)
        \\f: aliasa.clock.Fixed = aliasa.clock.Fixed(5)
        \\b: aliasa.clock.Box[int] = aliasa.engine.boxed(3)
        \\print(read(c), aliasa.engine.read(f), b.v)
        \\
        ,
    });

    var home = std.testing.tmpDir(.{});
    defer home.cleanup();
    var home_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const home_path = try absPath(io, home.dir, &home_buf);
    var env_map = try std.testing.environ.createMap(std.testing.allocator);
    defer env_map.deinit();
    try env_map.put("NOX_HOME", home_path);

    const main_path = try std.fmt.allocPrint(a, "{s}/main.nox", .{proj_path});
    const bin_path = try builtBin(a, proj_path);
    for ([_][]const u8{ "llvm", "qbe" }) |backend| {
        const build_result = try std.process.run(std.testing.allocator, io, .{
            .argv = &.{ noxcPath(), "build", "--backend", backend, main_path },
            .environ_map = &env_map,
        });
        defer std.testing.allocator.free(build_result.stdout);
        defer std.testing.allocator.free(build_result.stderr);
        if (build_result.term != .exited or build_result.term.exited != 0) {
            std.debug.print("build ({s}) basarisiz, stderr: {s}\n", .{ backend, build_result.stderr });
        }
        try std.testing.expect(build_result.term == .exited and build_result.term.exited == 0);
        const run_result = try std.process.run(std.testing.allocator, io, .{ .argv = &.{bin_path} });
        defer std.testing.allocator.free(run_result.stdout);
        defer std.testing.allocator.free(run_result.stderr);
        try std.testing.expectEqualStrings("7 5 3\n", run_result.stdout);
    }
}

// v2.2.116 (noxPY UR-016.1): bağımlılık paketinin İÇİNDEKİ çıplak içe aktarma (`import errors`) paketin kendi kökünde (ya da `src/`) çözülür; iki kardeş
// paketin ve tüketicinin aynı adlı `errors.nox`ları ayrı modüllerdir; nitelikli tip (`errors.PkgError`), `from errors import`, çok segmentli
// (`import sub.deep`) ve yerel gölgeleme (`errors: int`) çalışır.
fn writePkgRelFixture(io: std.Io, dir: std.Io.Dir, name: []const u8, prefix: []const u8, tag: []const u8) !void {
    var buf: [512]u8 = undefined;
    try dir.writeFile(io, .{ .sub_path = "nox.json", .data = try std.fmt.bufPrint(&buf, "{{\"name\":\"{s}\",\"entry\":\"main.nox\"}}", .{name}) });
    try dir.createDirPath(io, if (prefix.len == 0) "sub" else "src/sub");
    var p1: [64]u8 = undefined;
    var e_buf: [512]u8 = undefined;
    try dir.writeFile(io, .{ .sub_path = try std.fmt.bufPrint(&p1, "{s}errors.nox", .{prefix}), .data = try std.fmt.bufPrint(&e_buf,
        \\class PkgError(Exception):
        \\    pass
        \\
        \\def tag() -> str:
        \\    return "{s}"
        \\
    , .{tag}) });
    var p2: [64]u8 = undefined;
    try dir.writeFile(io, .{ .sub_path = try std.fmt.bufPrint(&p2, "{s}sub/deep.nox", .{prefix}), .data =
        \\def depth() -> int:
        \\    return 3
        \\
    });
    var p3: [64]u8 = undefined;
    try dir.writeFile(io, .{ .sub_path = try std.fmt.bufPrint(&p3, "{s}values.nox", .{prefix}), .data =
        \\import errors
        \\import sub.deep
        \\from errors import tag
        \\
        \\def label(s: str) -> str:
        \\    if len(s) == 0:
        \\        raise errors.PkgError("empty")
        \\    return tag() + ":" + s + ":" + str(sub.deep.depth())
        \\
        \\def guarded(s: str) -> str:
        \\    try:
        \\        return label(s)
        \\    except errors.PkgError as e:
        \\        return "caught " + str(e)
        \\
        \\def shadow() -> int:
        \\    errors: int = 4
        \\    return errors + 1
        \\
        \\def make() -> errors.PkgError:
        \\    return errors.PkgError("m")
        \\
    });
    try dir.writeFile(io, .{ .sub_path = "main.nox", .data = "print(0)\n" });
}

test "ucdan uca: bagimlilik icindeki ciplak import paketin kendi kokunde cozulur (UR-016.1)" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var pa = std.testing.tmpDir(.{});
    defer pa.cleanup();
    try writePkgRelFixture(io, pa.dir, "pa", "", "A");
    var pa_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const pa_path = try absPath(io, pa.dir, &pa_buf);
    try initFixtureRepo(io, std.testing.allocator, pa_path);

    var pb = std.testing.tmpDir(.{});
    defer pb.cleanup();
    try writePkgRelFixture(io, pb.dir, "pb", "src/", "B");
    var pb_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const pb_path = try absPath(io, pb.dir, &pb_buf);
    try initFixtureRepo(io, std.testing.allocator, pb_path);

    var proj = std.testing.tmpDir(.{});
    defer proj.cleanup();
    var proj_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const proj_path = try absPath(io, proj.dir, &proj_buf);
    const manifest_json = try std.fmt.allocPrint(a,
        \\{{"name":"proj","entry":"main.nox","requires":[{{"alias":"pa","repo":"{s}","ref":"main"}},{{"alias":"pb","repo":"{s}","ref":"main"}}]}}
    , .{ pa_path, pb_path });
    try proj.dir.writeFile(io, .{ .sub_path = "nox.json", .data = manifest_json });
    try proj.dir.writeFile(io, .{ .sub_path = "errors.nox", .data = "def tag() -> str:\n    return \"P\"\n" });
    try proj.dir.writeFile(io, .{
        .sub_path = "main.nox",
        .data =
        \\import errors
        \\import pa.values
        \\import pb.values
        \\
        \\print(errors.tag(), pa.values.label("x"), pb.values.label("y"))
        \\print(pa.values.guarded(""), pb.values.guarded(""), pa.values.shadow())
        \\e: pb.errors.PkgError = pb.values.make()
        \\print(str(e))
        \\
        ,
    });

    var home = std.testing.tmpDir(.{});
    defer home.cleanup();
    var home_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const home_path = try absPath(io, home.dir, &home_buf);
    var env_map = try std.testing.environ.createMap(std.testing.allocator);
    defer env_map.deinit();
    try env_map.put("NOX_HOME", home_path);

    const main_path = try std.fmt.allocPrint(a, "{s}/main.nox", .{proj_path});
    const bin_path = try builtBin(a, proj_path);
    for ([_][]const u8{ "llvm", "qbe" }) |backend| {
        const build_result = try std.process.run(std.testing.allocator, io, .{
            .argv = &.{ noxcPath(), "build", "--backend", backend, main_path },
            .environ_map = &env_map,
        });
        defer std.testing.allocator.free(build_result.stdout);
        defer std.testing.allocator.free(build_result.stderr);
        if (build_result.term != .exited or build_result.term.exited != 0) {
            std.debug.print("build ({s}) basarisiz, stderr: {s}\n", .{ backend, build_result.stderr });
        }
        try std.testing.expect(build_result.term == .exited and build_result.term.exited == 0);
        const run_result = try std.process.run(std.testing.allocator, io, .{ .argv = &.{bin_path} });
        defer std.testing.allocator.free(run_result.stdout);
        defer std.testing.allocator.free(run_result.stderr);
        try std.testing.expectEqualStrings("P A:x:3 B:y:3\ncaught empty caught empty 5\nm\n", run_result.stdout);
    }
}

fn addFixtureCommit(io: std.Io, allocator: std.mem.Allocator, dir_path: []const u8, file_name: []const u8, contents: []const u8) !void {
    // `std.Io.Dir.openAbsolute` bu Zig sürümünde YOK — `project.zig`nin
    // `saveLockfile`i GİBİ, `Dir.cwd()`e MUTLAK bir `sub_path` geçmek
    // (bu API'nin KENDİSİ absolute yolları SAYDAM olarak destekler)
    // ZATEN kanıtlanmış desendir.
    const full_path = try std.fmt.allocPrint(allocator, "{s}/{s}", .{ dir_path, file_name });
    defer allocator.free(full_path);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = full_path, .data = contents });
    const steps = [_][]const []const u8{
        &.{ "git", "-c", "user.email=test@example.com", "-c", "user.name=test", "add", "." },
        &.{ "git", "-c", "user.email=test@example.com", "-c", "user.name=test", "commit", "-q", "-m", "update" },
    };
    for (steps) |argv| {
        const result = try std.process.run(allocator, io, .{ .argv = argv, .cwd = .{ .path = dir_path } });
        defer allocator.free(result.stdout);
        defer allocator.free(result.stderr);
        if (result.term != .exited or result.term.exited != 0) {
            std.debug.print("fixture git commit basarisiz: {s}\n", .{result.stderr});
            return error.FixtureSetupFailed;
        }
    }
}

fn fixtureHeadSha(io: std.Io, allocator: std.mem.Allocator, dir_path: []const u8) ![]const u8 {
    const result = try std.process.run(allocator, io, .{ .argv = &.{ "git", "rev-parse", "HEAD" }, .cwd = .{ .path = dir_path } });
    defer allocator.free(result.stdout);
    defer allocator.free(result.stderr);
    return allocator.dupe(u8, std.mem.trim(u8, result.stdout, " \t\r\n"));
}

// Faz CC.2 (bkz. nox-teknik-spesifikasyon.md §3.54): `noxc fetch`,
// `resolveImportsForBuild`in "otomatik, gerektiğinde getir" davranışının
// AYNISINI — bir `.nox` dosyası derlemeden, standalone — uygular. İKİNCİ
// çalıştırmanın (fixture repo'nun `.git`i SİLİNDİKTEN SONRA BİLE) BAŞARILI
// olması, `nox.lock`taki kilitli SHA'nın GERÇEKTEN kullanıldığını (`git`e
// TEKRAR dokunulmadığını) kanıtlar — `package_resolution_test`in İLK
// testindeki AYNI "ikinci build offline" deseni.
test "noxc fetch: bagimliligi getirip nox.lock yazar, ikinci calistirmada onbellekten (offline) gecer" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var pkg = std.testing.tmpDir(.{});
    defer pkg.cleanup();
    try pkg.dir.writeFile(io, .{ .sub_path = "util.nox", .data = "def double(x: int) -> int:\n    return x * 2\n" });
    var pkg_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const pkg_path = try absPath(io, pkg.dir, &pkg_buf);
    try initFixtureRepo(io, std.testing.allocator, pkg_path);

    var proj = std.testing.tmpDir(.{});
    defer proj.cleanup();
    var proj_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const proj_path = try absPath(io, proj.dir, &proj_buf);
    const manifest_json = try std.fmt.allocPrint(a,
        \\{{"name":"proj","entry":"main.nox","requires":[{{"alias":"mypkg","repo":"{s}","ref":"main"}}]}}
    , .{pkg_path});
    try proj.dir.writeFile(io, .{ .sub_path = "nox.json", .data = manifest_json });

    var home = std.testing.tmpDir(.{});
    defer home.cleanup();
    var home_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const home_path = try absPath(io, home.dir, &home_buf);
    var env_map = try std.testing.environ.createMap(std.testing.allocator);
    defer env_map.deinit();
    try env_map.put("NOX_HOME", home_path);

    const noxc_abs = try noxcAbsPath(io, a);
    const fetch1 = try std.process.run(std.testing.allocator, io, .{
        .argv = &.{ noxc_abs, "fetch" },
        .cwd = .{ .path = proj_path },
        .environ_map = &env_map,
    });
    defer std.testing.allocator.free(fetch1.stdout);
    defer std.testing.allocator.free(fetch1.stderr);
    if (fetch1.term != .exited or fetch1.term.exited != 0) {
        std.debug.print("fetch basarisiz, stderr: {s}\n", .{fetch1.stderr});
    }
    try std.testing.expect(fetch1.term == .exited and fetch1.term.exited == 0);
    try std.testing.expect(std.mem.indexOf(u8, fetch1.stderr, "fetched: mypkg") != null);
    try proj.dir.access(io, "nox.lock", .{});

    // Fixture repo'nun `.git`i SİLİNİR — ikinci `fetch` `git`e HİÇ
    // dokunmadan (lock+önbellekten) BAŞARILI olmalı, "zaten guncel" basmalı.
    try pkg.dir.deleteTree(io, ".git");
    const fetch2 = try std.process.run(std.testing.allocator, io, .{
        .argv = &.{ noxc_abs, "fetch" },
        .cwd = .{ .path = proj_path },
        .environ_map = &env_map,
    });
    defer std.testing.allocator.free(fetch2.stdout);
    defer std.testing.allocator.free(fetch2.stderr);
    try std.testing.expect(fetch2.term == .exited and fetch2.term.exited == 0);
    try std.testing.expect(std.mem.indexOf(u8, fetch2.stderr, "already up to date: mypkg") != null);
}

// `noxc update`, `fetch`in AKSİNE HER bağımlılığı `ref`den KOŞULSUZ
// yeniden çözer — fixture repo'ya İKİNCİ bir commit eklenip `main`
// dalının GERÇEKTEN İLERLEDİĞİ senaryoda, `nox.lock`taki kilitli SHA'nın
// YENİ commit'e GÜNCELLENDİĞİ doğrulanır (eski SHA ARTIK lock'ta
// GÖRÜNMEMELİ).
test "noxc update: dal ilerleyince nox.lock'taki kilitli SHA yeni commit'e guncellenir" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var pkg = std.testing.tmpDir(.{});
    defer pkg.cleanup();
    try pkg.dir.writeFile(io, .{ .sub_path = "util.nox", .data = "def double(x: int) -> int:\n    return x * 2\n" });
    var pkg_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const pkg_path = try absPath(io, pkg.dir, &pkg_buf);
    try initFixtureRepo(io, std.testing.allocator, pkg_path);
    const sha1 = try fixtureHeadSha(io, a, pkg_path);

    var proj = std.testing.tmpDir(.{});
    defer proj.cleanup();
    var proj_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const proj_path = try absPath(io, proj.dir, &proj_buf);
    const manifest_json = try std.fmt.allocPrint(a,
        \\{{"name":"proj","entry":"main.nox","requires":[{{"alias":"mypkg","repo":"{s}","ref":"main"}}]}}
    , .{pkg_path});
    try proj.dir.writeFile(io, .{ .sub_path = "nox.json", .data = manifest_json });

    var home = std.testing.tmpDir(.{});
    defer home.cleanup();
    var home_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const home_path = try absPath(io, home.dir, &home_buf);
    var env_map = try std.testing.environ.createMap(std.testing.allocator);
    defer env_map.deinit();
    try env_map.put("NOX_HOME", home_path);

    const noxc_abs = try noxcAbsPath(io, a);
    const fetch1 = try std.process.run(std.testing.allocator, io, .{
        .argv = &.{ noxc_abs, "fetch" },
        .cwd = .{ .path = proj_path },
        .environ_map = &env_map,
    });
    defer std.testing.allocator.free(fetch1.stdout);
    defer std.testing.allocator.free(fetch1.stderr);
    try std.testing.expect(fetch1.term == .exited and fetch1.term.exited == 0);

    const lock_after_fetch = try proj.dir.readFileAlloc(io, "nox.lock", a, .limited(4096));
    try std.testing.expect(std.mem.indexOf(u8, lock_after_fetch, sha1) != null);

    try addFixtureCommit(io, std.testing.allocator, pkg_path, "extra.nox", "def triple(x: int) -> int:\n    return x * 3\n");
    const sha2 = try fixtureHeadSha(io, a, pkg_path);
    try std.testing.expect(!std.mem.eql(u8, sha1, sha2));

    const update_result = try std.process.run(std.testing.allocator, io, .{
        .argv = &.{ noxc_abs, "update" },
        .cwd = .{ .path = proj_path },
        .environ_map = &env_map,
    });
    defer std.testing.allocator.free(update_result.stdout);
    defer std.testing.allocator.free(update_result.stderr);
    if (update_result.term != .exited or update_result.term.exited != 0) {
        std.debug.print("update basarisiz, stderr: {s}\n", .{update_result.stderr});
    }
    try std.testing.expect(update_result.term == .exited and update_result.term.exited == 0);
    try std.testing.expect(std.mem.indexOf(u8, update_result.stderr, "updated: mypkg") != null);

    const lock_after_update = try proj.dir.readFileAlloc(io, "nox.lock", a, .limited(4096));
    try std.testing.expect(std.mem.indexOf(u8, lock_after_update, sha2) != null);
    try std.testing.expect(std.mem.indexOf(u8, lock_after_update, sha1) == null);
}

// Faz P2.4 (bkz. proje belleği "P0/P1/P2 inceleme düzeltme listesi" planı —
// GERÇEK, önceden keşfedilmemiş bir hata): `nox.lock`ın VAR OLMA amacı
// ("TEKRARLANABİLİR derlemenin bütün amacı BU", bkz. `project.zig`nin
// `Lockfile`/`LockedPackage` belge notu) — bir `main` dalı kilitlendikten
// SONRA İLERLESE BİLE, `noxc fetch` (`update` DEĞİL) HER ZAMAN kilitli
// SHA'yı kullanmalıdır, ÖNBELLEK dizini SİLİNMİŞ olsa BİLE. Bu test
// DÜZELTMEDEN ÖNCE KIRMIZI olmalıydı (`nox.lock` yanlışlıkla `sha2`ye
// güncellenirdi) — DÜZELTMEDEN SONRA `nox.lock` `sha1`de KALIR.
test "noxc fetch: onbellek silinse bile kilitli SHA'dan sapmaz (dal ilerlemis olsa bile)" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var pkg = std.testing.tmpDir(.{});
    defer pkg.cleanup();
    try pkg.dir.writeFile(io, .{ .sub_path = "util.nox", .data = "def double(x: int) -> int:\n    return x * 2\n" });
    var pkg_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const pkg_path = try absPath(io, pkg.dir, &pkg_buf);
    try initFixtureRepo(io, std.testing.allocator, pkg_path);
    const sha1 = try fixtureHeadSha(io, a, pkg_path);

    var proj = std.testing.tmpDir(.{});
    defer proj.cleanup();
    var proj_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const proj_path = try absPath(io, proj.dir, &proj_buf);
    const manifest_json = try std.fmt.allocPrint(a,
        \\{{"name":"proj","entry":"main.nox","requires":[{{"alias":"mypkg","repo":"{s}","ref":"main"}}]}}
    , .{pkg_path});
    try proj.dir.writeFile(io, .{ .sub_path = "nox.json", .data = manifest_json });

    var home = std.testing.tmpDir(.{});
    defer home.cleanup();
    var home_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const home_path = try absPath(io, home.dir, &home_buf);
    var env_map = try std.testing.environ.createMap(std.testing.allocator);
    defer env_map.deinit();
    try env_map.put("NOX_HOME", home_path);

    const noxc_abs = try noxcAbsPath(io, a);

    // 1) Ilk fetch: sha1'i kilitler.
    const fetch1 = try std.process.run(std.testing.allocator, io, .{
        .argv = &.{ noxc_abs, "fetch" },
        .cwd = .{ .path = proj_path },
        .environ_map = &env_map,
    });
    defer std.testing.allocator.free(fetch1.stdout);
    defer std.testing.allocator.free(fetch1.stderr);
    try std.testing.expect(fetch1.term == .exited and fetch1.term.exited == 0);

    const lock_after_fetch1 = try proj.dir.readFileAlloc(io, "nox.lock", a, .limited(4096));
    try std.testing.expect(std.mem.indexOf(u8, lock_after_fetch1, sha1) != null);

    // 2) Fixture deposunun "main" dali ILERLER (sha2) — AMA nox.lock HALA sha1 diyor.
    try addFixtureCommit(io, std.testing.allocator, pkg_path, "extra.nox", "def triple(x: int) -> int:\n    return x * 3\n");
    const sha2 = try fixtureHeadSha(io, a, pkg_path);
    try std.testing.expect(!std.mem.eql(u8, sha1, sha2));

    // 3) Onbellek TAMAMEN silinir (ör. "~/.nox'u temizledim", yeni makine,
    // CI onbellek kacirmasi) — nox.lock DOKUNULMAZ, hala sha1 diyor.
    home.dir.deleteTree(io, "pkg") catch {};

    // 4) Ikinci fetch (update DEGIL): onbellek eksik oldugundan git YENIDEN
    // cagrilir, AMA kilitli SHA'nin (sha1) KENDISI getirilmelidir - "main"
    // ADI DEGIL (o ARTIK sha2'ye isaret ediyor).
    const fetch2 = try std.process.run(std.testing.allocator, io, .{
        .argv = &.{ noxc_abs, "fetch" },
        .cwd = .{ .path = proj_path },
        .environ_map = &env_map,
    });
    defer std.testing.allocator.free(fetch2.stdout);
    defer std.testing.allocator.free(fetch2.stderr);
    if (fetch2.term != .exited or fetch2.term.exited != 0) {
        std.debug.print("ikinci fetch basarisiz, stderr: {s}\n", .{fetch2.stderr});
    }
    try std.testing.expect(fetch2.term == .exited and fetch2.term.exited == 0);
    // Yeni `.recached` DepAction'in KENDI mesaji basilmali (bkz. `DepAction.recached`in belge notu) —
    // `.fetched`/`.updated` DEGIL (kilitli SHA DEGISMEDI, sadece YENIDEN onbelleklendi).
    try std.testing.expect(std.mem.indexOf(u8, fetch2.stderr, "cache rebuilt") != null);

    const lock_after_fetch2 = try proj.dir.readFileAlloc(io, "nox.lock", a, .limited(4096));
    try std.testing.expect(std.mem.indexOf(u8, lock_after_fetch2, sha1) != null);
    try std.testing.expect(std.mem.indexOf(u8, lock_after_fetch2, sha2) == null);
}

// Aether NOX_LIMITATIONS.md madde 13 — çapraz-modül sınıf kalıtımı: `from
// pkg.mod import Base` İLE bağlanan bir sınıfın `class Derived(Base):`
// TABANI olarak kullanılması ÖNCEDEN `sınıf 'Derived' bilinmeyen bir taban
// sınıfa sahip: Base` İLE REDDEDİLİYORDU — `registerClassSignatures`in
// (checker.zig) `self.classes.get(base_name)`si `typeExprToType`/constructor-
// call çözümlemesinin ZATEN kullandığı `from_imports` GERİ DÜŞÜŞÜNE SAHİP
// DEĞİLDİ. Bu test (1) tip hatası ALMADAN derlenmesini, (2) tabanın `__init__`
// İÇİNDE AÇIKÇA bir `FieldDecl` OLMADAN ÇIKARSANAN bir alanın (`self.tag =
// ...`) türetilen sınıfa (`__init__`ini HİÇ override ETMESE BİLE) doğru
// yayıldığını, (3) `super().__init__()`in çapraz-modül tabanı DOĞRU
// çağırdığını GERÇEK bir build+run İLE doğrular.
test "ucdan uca: capraz-modul sinif kalitimi (from pkg import Base; class D(Base)) dogru calisir" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var pkg = std.testing.tmpDir(.{});
    defer pkg.cleanup();
    try pkg.dir.writeFile(io, .{
        .sub_path = "container.nox",
        .data =
        \\class Injectable:
        \\    def __init__(self: Injectable) -> None:
        \\        self.tag = "base"
        \\
        \\    def describe(self: Injectable) -> str:
        \\        return self.tag
        \\
        ,
    });
    var pkg_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const pkg_path = try absPath(io, pkg.dir, &pkg_buf);
    try initFixtureRepo(io, std.testing.allocator, pkg_path);

    var proj = std.testing.tmpDir(.{});
    defer proj.cleanup();
    var proj_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const proj_path = try absPath(io, proj.dir, &proj_buf);

    const manifest_json = try std.fmt.allocPrint(a,
        \\{{"name":"proj","entry":"main.nox","requires":[{{"alias":"aether","repo":"{s}","ref":"main"}}]}}
    , .{pkg_path});
    try proj.dir.writeFile(io, .{ .sub_path = "nox.json", .data = manifest_json });
    try proj.dir.writeFile(io, .{
        .sub_path = "main.nox",
        .data =
        \\from aether.container import Injectable
        \\
        \\class Svc(Injectable):
        \\    def __init__(self: Svc, extra: str) -> None:
        \\        super().__init__()
        \\        self.extra = extra
        \\
        \\class PlainSvc(Injectable):
        \\    def shout(self: PlainSvc) -> str:
        \\        return self.tag + "!"
        \\
        \\s: Svc = Svc("hello")
        \\print(s.describe())
        \\print(s.extra)
        \\p: PlainSvc = PlainSvc()
        \\print(p.shout())
        \\
        ,
    });

    var home = std.testing.tmpDir(.{});
    defer home.cleanup();
    var home_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const home_path = try absPath(io, home.dir, &home_buf);

    var env_map = try std.testing.environ.createMap(std.testing.allocator);
    defer env_map.deinit();
    try env_map.put("NOX_HOME", home_path);

    const main_path = try std.fmt.allocPrint(a, "{s}/main.nox", .{proj_path});
    const bin_path = try builtBin(a, proj_path);

    const build_result = try std.process.run(std.testing.allocator, io, .{
        .argv = &.{ noxcPath(), "build", main_path },
        .environ_map = &env_map,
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
    try std.testing.expectEqualStrings("base\nhello\nbase!\n", run_result.stdout);
}
