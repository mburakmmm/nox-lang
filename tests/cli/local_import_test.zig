//! Faz U.2 uçtan-uca golden testi: kurulu `zig-out/bin/noxc`yi (bir ALT
//! SÜREÇ olarak) `nox.json` içeren, proje-içi (birinci-taraf) çoklu-dosya
//! bir programla çalıştırıp `resolveProjectImports`in yeni `project_root`
//! katmanının (bkz. `compiler/module_loader.zig`) doğru çalıştığını
//! kanıtlar — hem doğrudan (`import helpers` -> `<root>/helpers.nox`) hem
//! iç içe (`import utils.mathy` -> `<root>/utils/mathy.nox`) yol, hem de
//! hata yolu (gerçekten var olmayan bir proje-içi modül). `$NOX_HOME`,
//! `package_resolution_test.zig` İLE AYNI izolasyon deseniyle gerçek
//! `~/.nox`a dokunmadan bir geçici dizine yönlendirilir.

const std = @import("std");
const noxc_bin = @import("noxc_bin.zig");

fn noxcPath() []const u8 {
    return noxc_bin.rel();
}

fn absPath(io: std.Io, dir: std.Io.Dir, buf: []u8) ![]const u8 {
    const len = try dir.realPath(io, buf);
    return buf[0..len];
}

fn isolatedNoxHome(io: std.Io, home_dir: std.Io.Dir, buf: []u8) !std.process.Environ.Map {
    const home_path = try absPath(io, home_dir, buf);
    var env_map = try std.testing.environ.createMap(std.testing.allocator);
    try env_map.put("NOX_HOME", home_path);
    return env_map;
}

test "U.2: dogrudan proje-ici birinci-taraf import (import helpers)" {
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
        .sub_path = "helpers.nox",
        .data = "def double(x: int) -> int:\n    return x * 2\n",
    });
    try proj.dir.writeFile(io, .{
        .sub_path = "main.nox",
        .data = "import helpers\n\nprint(helpers.double(21))\n",
    });

    var home = std.testing.tmpDir(.{});
    defer home.cleanup();
    var home_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    var env_map = try isolatedNoxHome(io, home.dir, &home_buf);
    defer env_map.deinit();

    const main_path = try std.fmt.allocPrint(a, "{s}/main.nox", .{proj_path});
    const bin_path = try std.fmt.allocPrint(a, "{s}/main", .{proj_path});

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
}

test "U.2: ic ice proje-ici birinci-taraf import (import utils.mathy)" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var proj = std.testing.tmpDir(.{});
    defer proj.cleanup();
    var proj_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const proj_path = try absPath(io, proj.dir, &proj_buf);

    try proj.dir.writeFile(io, .{ .sub_path = "nox.json", .data = "{\"name\":\"proj\",\"entry\":\"main.nox\"}" });
    try proj.dir.createDirPath(io, "utils");
    try proj.dir.writeFile(io, .{
        .sub_path = "utils/mathy.nox",
        .data = "def triple(x: int) -> int:\n    return x * 3\n",
    });
    try proj.dir.writeFile(io, .{
        .sub_path = "main.nox",
        .data = "import utils.mathy\n\nprint(utils.mathy.triple(7))\n",
    });

    var home = std.testing.tmpDir(.{});
    defer home.cleanup();
    var home_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    var env_map = try isolatedNoxHome(io, home.dir, &home_buf);
    defer env_map.deinit();

    const main_path = try std.fmt.allocPrint(a, "{s}/main.nox", .{proj_path});
    const bin_path = try std.fmt.allocPrint(a, "{s}/main", .{proj_path});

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
    try std.testing.expectEqualStrings("21\n", run_result.stdout);
}

// Faz P2.1 (bkz. proje belleği "generic sınıflar" planı): `module_loader.zig`nin
// `renameStmt`/`renameExpr`i (`.class_def`/`.generic_construct` kopyalama
// yolları) DOĞRU çalıştığını — bir generic sınıfın `type_params`ının İMPORT
// SIRASINDA kaybolmadığını (GERÇEK bir hata olarak bulunup düzeltildi) VE
// `resolved_class_name`in modüller arası TAZE bir işaretçi olarak
// kopyalandığını — kanıtlar.
test "P2.1: import edilen bir generic sinif [T](args) ile GERCEKTEN cozulur" {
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
        .sub_path = "helpers.nox",
        .data =
        \\class Box[T]:
        \\    value: T
        \\    def __init__(self: Box, value: T) -> None:
        \\        self.value = value
        \\    def get(self: Box) -> T:
        \\        return self.value
        \\
        ,
    });
    try proj.dir.writeFile(io, .{
        .sub_path = "main.nox",
        .data = "from helpers import Box\n\nprint(Box[int](9).get())\n",
    });

    var home = std.testing.tmpDir(.{});
    defer home.cleanup();
    var home_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    var env_map = try isolatedNoxHome(io, home.dir, &home_buf);
    defer env_map.deinit();

    const main_path = try std.fmt.allocPrint(a, "{s}/main.nox", .{proj_path});
    const bin_path = try std.fmt.allocPrint(a, "{s}/main", .{proj_path});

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
    // Bos stderr — hem sizinti YOK (Faz P2.1'in `isTemporaryExpr` düzeltmesi,
    // bkz. abi.zig) hem de dogru calisti kanitlanir.
    try std.testing.expectEqualStrings("", run_result.stderr);
    try std.testing.expectEqualStrings("9\n", run_result.stdout);
}

// Bulundu (bkz. proje belleği "from-import class type annotations" görevi):
// `from X import Widget` İLE bağlanan ÇIPLAK bir isim, bir KURUCU ÇAĞRISI
// olarak (`checkCall`in `.identifier` dalının `from_imports` geri düşüşü
// SAYESİNDE) ZATEN çalışıyordu — ama bir TİP ANNOTASYONU (bir `var_decl`
// bildiriminde YA DA bir fonksiyon PARAMETRESİNDE) olarak KULLANILDIĞINDA
// `error.UnknownType: bilinmeyen tip: Widget` İLE BAŞARISIZ olurdu, çünkü
// (a) `checker.zig`nin `typeExprToType`ı `self.from_imports`e HİÇ
// bakmıyordu, VE (b) `.from_import_stmt` (`self.from_imports`i DOLDURAN
// deyim) checker'ın ANA (Geçiş 3) döngüsünde, PARAMETRE tiplerini çözen
// `registerSignatures` (Geçiş 2) TAMAMLANDIKTAN SONRA işleniyordu — bu YÜZDEN
// BİR fonksiyon PARAMETRESİ olarak kullanım, `typeExprToType` düzeltilse
// BİLE, HÂLÂ başarısız OLURDU (SIRALAMA hatası, AYRICA düzeltildi: import/
// from-import bildirimleri artık `collectImports` İLE, `registerSignatures`
// DEN ÖNCE toplanıyor). Bu test HER İKİ kullanımı da (bir `var_decl`
// bildiriminde VE bir fonksiyon PARAMETRESİNDE) DOĞRU ÇALIŞTIĞINI kanıtlar
// — codegen'in KENDİ (checker'dan BAĞIMSIZ) `resolveType`ının da AYNI
// `from_imports` haritasına (`Codegen.from_imports`, `main.zig` TARAFINDAN
// `checker_state.from_imports`den kopyalanmadan aktarılır) İHTİYAÇ
// DUYDUĞU AYRICA doğrulanır (yalnızca tip DENETİMİ değil, GERÇEK
// derleme+çalıştırma).
test "bulundu: import edilen (generic OLMAYAN, PLAIN) bir sinif hem kurucu cagrisi hem de tip annotasyonu (var_decl VE fonksiyon parametresi) OLARAK calisir" {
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
        .sub_path = "helpers.nox",
        .data =
        \\class Widget:
        \\    x: int
        \\    def __init__(self: Widget, x: int) -> None:
        \\        self.x = x
        \\    def get(self: Widget) -> int:
        \\        return self.x
        \\
        ,
    });
    try proj.dir.writeFile(io, .{
        .sub_path = "main.nox",
        .data =
        \\from helpers import Widget
        \\
        \\def take(w: Widget) -> int:
        \\    return w.get()
        \\
        \\w: Widget = Widget(9)
        \\print(take(w))
        \\
        ,
    });

    var home = std.testing.tmpDir(.{});
    defer home.cleanup();
    var home_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    var env_map = try isolatedNoxHome(io, home.dir, &home_buf);
    defer env_map.deinit();

    const main_path = try std.fmt.allocPrint(a, "{s}/main.nox", .{proj_path});
    const bin_path = try std.fmt.allocPrint(a, "{s}/main", .{proj_path});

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
    try std.testing.expectEqualStrings("", run_result.stderr);
    try std.testing.expectEqualStrings("9\n", run_result.stdout);
}

test "U.2: gercekten var olmayan proje-ici modul acik hata mesajiyla basarisiz olur" {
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
        .data = "import nonexistent_module\n\nprint(nonexistent_module.foo(1))\n",
    });

    var home = std.testing.tmpDir(.{});
    defer home.cleanup();
    var home_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    var env_map = try isolatedNoxHome(io, home.dir, &home_buf);
    defer env_map.deinit();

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

// Bulundu (task_32f43efe, bkz. proje belleği "noxc add/delete/publish +
// noxpkg merkezi sunucusu" fazı — `services/noxpkg/` inşa edilirken):
// birinci-sınıf fonksiyon-değer mekanizması (v1.4.0, `checker.zig`nin
// `resolveIdentifierAsFunctionValue`ı + `codegen_qbe/expr.zig`nin
// `buildFunctionValueForIdentifier`ı) ÖNCEDEN yalnızca AYNI dosyada
// tanımlı üst-düzey fonksiyonlar İçin çalışıyordu — `from helpers import
// greet` İLE alınan `greet`, bir ÇAĞRI DIŞINDA bir DEĞER olarak (ör. bir
// `list[(str)->str]`e KONULDUĞUNDA) `UndefinedVariable: greet` verirdi,
// ÇÜNKÜ HER İKİ fonksiyon da yalnızca YEREL (mangle EDİLMEMİŞ) `self.
// functions` anahtarını dener, `self.from_imports`e HİÇ bakmazdı —
// `checkCall`nin `.identifier` dalının (DOĞRUDAN çağrı İçin) ZATEN
// yaptığı AYNI geri düşüş EKSİKTİ. Düzeltildi: HER İKİSİ de artık ÖNCE
// `self.functions`/`self.from_imports`i dener, from_imports EŞLEŞMESİ
// VARSA mangled adı KULLANIR (checker `functions_used_as_value`e mangled
// adı KAYDEDER, codegen'in trampoline üretimi/kullanım-sitesi AYNI
// mangled adı BAĞIMSIZ olarak yeniden türetir — `registration.zig`/
// `exceptions.zig`nin ZATEN kurduğu `from_imports` geri düşüş DESENİYLE
// TUTARLI). Bu test hem from_imports geri düşüşünü (`greet` bir DEĞER
// olarak) HEM DE dolaylı çağrının (`fns[0](...)`, Faz U.4/Gap 2)
// SONUCUNU DOĞRU üretmesini kanıtlar.
test "task_32f43efe: from-import edilen bir fonksiyon ÇAĞRI DISINDA bir DEGER olarak (list icinde, dolayli cagriyla) calisir" {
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
        .sub_path = "helpers.nox",
        .data = "def greet(name: str) -> str:\n    return \"hello \" + name\n",
    });
    try proj.dir.writeFile(io, .{
        .sub_path = "main.nox",
        .data =
        \\from helpers import greet
        \\
        \\fns: list[(str) -> str] = [greet]
        \\print(fns[0]("world"))
        \\
        ,
    });

    var home = std.testing.tmpDir(.{});
    defer home.cleanup();
    var home_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    var env_map = try isolatedNoxHome(io, home.dir, &home_buf);
    defer env_map.deinit();

    const main_path = try std.fmt.allocPrint(a, "{s}/main.nox", .{proj_path});
    const bin_path = try std.fmt.allocPrint(a, "{s}/main", .{proj_path});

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
    try std.testing.expectEqualStrings("", run_result.stderr);
    try std.testing.expectEqualStrings("hello world\n", run_result.stdout);
}

test "U.2: nox.json olmadan (manifestsiz) proje-ici import ESKI davranisla basarisiz olur" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var proj = std.testing.tmpDir(.{});
    defer proj.cleanup();
    var proj_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const proj_path = try absPath(io, proj.dir, &proj_buf);

    // Kasitli olarak nox.json YOK — proje-ici import mekanizmasi devreye
    // GIRMEMELI, tek-dosya/manifestsiz kullanim ESKI ("yalnizca stdlib")
    // davranisini korumali (bkz. plan: "Birinci-parti importlar nox.json
    // GEREKTIRIR").
    try proj.dir.writeFile(io, .{
        .sub_path = "helpers.nox",
        .data = "def double(x: int) -> int:\n    return x * 2\n",
    });
    try proj.dir.writeFile(io, .{
        .sub_path = "main.nox",
        .data = "import helpers\n\nprint(helpers.double(21))\n",
    });

    const main_path = try std.fmt.allocPrint(a, "{s}/main.nox", .{proj_path});
    const result = try std.process.run(std.testing.allocator, io, .{
        .argv = &.{ noxcPath(), "build", main_path },
    });
    defer std.testing.allocator.free(result.stdout);
    defer std.testing.allocator.free(result.stderr);

    try std.testing.expect(result.term == .exited and result.term.exited == 1);
    try std.testing.expect(std.mem.indexOf(u8, result.stderr, "stdlib module not found") != null);
}

// Bulundu (bkz. `.github/workflows/external-fixtures.yml`nin Nyx işi, HER
// push'ta v1.81.0'dan bu yana BAŞARISIZDI — proje belleği "external-fixtures
// CI hatası" görevi): GERÇEK, önceden keşfedilmemiş bir hata — `checker.zig`nin
// `from_imports` mangling'i (`collectImports`) `from X import Y`nin `Y`sinin
// `X`TE DOĞRUDAN tanımlı OLDUĞUNU VARSAYAR (`X_Y`). Bir dosya (`b.nox`)
// BAŞKA bir modülden (`a.nox`) aldığı bir sınıfı KENDİSİ YENİDEN VİHRAÇ
// EDİYORSA (`from a import Widget`, `b.nox`nin KENDİSİ `Widget`i TANIMLAMAZ)
// VE bu YENİDEN vihracı BAŞKA bir dosya (`main.nox`) `from b import Widget`
// İLE tükettiğinde, naif tahmin ("b_Widget") HİÇ VAR OLMAYAN bir sembole
// işaret eder — GERÇEK sembol "a_Widget"dir. Daha da KÖTÜSÜ: `b.nox`nin
// KENDİ İÇİNDEKİ (`touch` GİBİ) bir fonksiyonun `Widget`i PARAMETRE tipi
// olarak kullanması bile (`b.nox` "Widget"i KENDİSİ hiç mangle ETMEDİĞİNDEN,
// `module_loader.zig`nin yeniden-adlandırması yalnızca DOĞRUDAN tanımları
// kapsar) checker'ın (birleştirilmiş TEK derleme birimindeki) PAYLAŞILAN
// `from_imports` haritasına BAĞIMLIDIR — `stdlib/nox/sqlite.nox`nin
// `nox.db`den paylaşılan `Statement`i (bkz. proje belleği "nox.sqlite
// sürücüsü") TAM OLARAK bu deseni sergiler, bu YÜZDEN Nyx'in `nyx.db`si
// (`nox.sqlite`den `Statement`i YENİDEN vihraç eden) HER derlemede
// `stdlib/nox/sqlite.nox`nin KENDİ (95. satır) fonksiyon imzasını BOZUYORDU.
// Düzeltme: `checker.zig`nin YENİ `resolveReExportChains`i (bkz. onun
// belge notu) — bu test HEM zincirin ORTASINDAKİ dosyanın (`b.nox`) KENDİ
// iç kullanımını HEM DE zinciri TÜKETEN son dosyanın (`main.nox`, HİÇBİR
// ZAMAN yeniden adlandırılmayan giriş modülü) kullanımını AYNI ANDA
// kanıtlar.
test "bulundu: iki-katmanli YENIDEN VIHRAC zinciri (from a import X; from b import X) HEM b'nin KENDI ICINDE HEM main'de calisir" {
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
        .sub_path = "a.nox",
        .data =
        \\class Widget:
        \\    n: int
        \\    def __init__(self: Widget, n: int) -> None:
        \\        self.n = n
        \\
        ,
    });
    try proj.dir.writeFile(io, .{
        .sub_path = "b.nox",
        .data =
        \\from a import Widget
        \\
        \\def touch(w: Widget) -> int:
        \\    return w.n
        \\
        \\def make(n: int) -> Widget:
        \\    return Widget(n)
        \\
        ,
    });
    try proj.dir.writeFile(io, .{
        .sub_path = "main.nox",
        .data =
        \\import b
        \\from b import Widget
        \\
        \\x: Widget = b.make(42)
        \\print(b.touch(x))
        \\
        ,
    });

    var home = std.testing.tmpDir(.{});
    defer home.cleanup();
    var home_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    var env_map = try isolatedNoxHome(io, home.dir, &home_buf);
    defer env_map.deinit();

    const main_path = try std.fmt.allocPrint(a, "{s}/main.nox", .{proj_path});
    const bin_path = try std.fmt.allocPrint(a, "{s}/main", .{proj_path});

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
}

test "8.3: degisebilir sinif ozniteligi moduller arasi (from-import, import, alias) okunur ve atanir" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var proj = std.testing.tmpDir(.{});
    defer proj.cleanup();
    var proj_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const proj_path = try absPath(io, proj.dir, &proj_buf);

    try proj.dir.writeFile(io, .{ .sub_path = "nox.json", .data = "{\"name\":\"proj\",\"entry\":\"main.nox\"}" });
    try proj.dir.createDirPath(io, "cfg");
    try proj.dir.writeFile(io, .{
        .sub_path = "cfg/settings.nox",
        .data = "class Settings:\n    debug: bool = False\n    retries: int = 3\n    LIMIT: int = 7\n\ndef describe() -> str:\n    return \"debug=\" + str(Settings.debug) + \" retries=\" + str(Settings.retries)\n",
    });
    try proj.dir.writeFile(io, .{
        .sub_path = "main.nox",
        .data = "import cfg.settings as cs\nfrom cfg.settings import Settings, describe\n\nprint(describe())\nSettings.debug = True\nSettings.retries += 2\ncs.Settings.retries = cs.Settings.retries * 2\nprint(describe(), Settings.LIMIT, cs.Settings.LIMIT)\n",
    });

    var home = std.testing.tmpDir(.{});
    defer home.cleanup();
    var home_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    var env_map = try isolatedNoxHome(io, home.dir, &home_buf);
    defer env_map.deinit();

    const main_path = try std.fmt.allocPrint(a, "{s}/main.nox", .{proj_path});
    const bin_path = try std.fmt.allocPrint(a, "{s}/main", .{proj_path});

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
    try std.testing.expectEqualStrings("debug=False retries=3\ndebug=True retries=10 7 7\n", run_result.stdout);
}

// Nova 9: `spawn` içe aktarılan `async def`'i (`from m import f` ve `m.f`) ve bir sınıf metodunu (`obj.metod(...)`) başlatabilir.
// Metot için sarmalayıcı sentezlenir; sınıf örneği göreve geçtiğinden bu yalnızca varsayılan (LLVM) arka uçta geçerlidir.
test "spawn: iceri aktarilan async def, modul-nitelikli cagri ve sinif metodu" {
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
        .sub_path = "amod.nox",
        .data = "async def af(x: int) -> int:\n    return x + 7\n\nclass Worker:\n    base: int\n\n    def __init__(self, base: int) -> None:\n        self.base = base\n\n    async def run(self, k: int) -> int:\n        return self.base + k\n\n    async def note(self, k: int) -> None:\n        print(self.base * k)\n",
    });
    try proj.dir.writeFile(io, .{
        .sub_path = "main.nox",
        .data = "from amod import af, Worker\nimport amod\n\nasync def go() -> None:\n    t: Task[int] = spawn af(5)\n    print(await t)\n    t2: Task[int] = spawn amod.af(6)\n    print(await t2)\n    w: Worker = Worker(100)\n    t3: Task[int] = spawn w.run(1)\n    print(await t3)\n    t4: Task[None] = spawn w.note(2)\n    await t4\n\nm: Task[None] = spawn go()\nawait m\n",
    });

    var home = std.testing.tmpDir(.{});
    defer home.cleanup();
    var home_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    var env_map = try isolatedNoxHome(io, home.dir, &home_buf);
    defer env_map.deinit();

    const main_path = try std.fmt.allocPrint(a, "{s}/main.nox", .{proj_path});
    const run_result = try std.process.run(std.testing.allocator, io, .{
        .argv = &.{ noxcPath(), "run", main_path },
        .environ_map = &env_map,
    });
    defer std.testing.allocator.free(run_result.stdout);
    defer std.testing.allocator.free(run_result.stderr);
    if (run_result.term != .exited or run_result.term.exited != 0) {
        std.debug.print("run basarisiz, stderr: {s}\n", .{run_result.stderr});
    }
    try std.testing.expect(run_result.term == .exited and run_result.term.exited == 0);
    try std.testing.expectEqualStrings("12\n13\n101\n200\n", run_result.stdout);
}

test "enum: proje-ici modulden `from m import E` ve `import m` (nitelikli) ile kullanilir" {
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
        .sub_path = "shapes.nox",
        .data =
        \\enum Shape:
        \\    Circle(radius: float)
        \\    Rect(w: float, h: float)
        \\    Empty
        \\
        \\    def area(self) -> float:
        \\        match self:
        \\            case Shape.Circle(r):
        \\                return 3.0 * r * r
        \\            case Shape.Rect(w, h):
        \\                return w * h
        \\            case Shape.Empty:
        \\                return 0.0
        \\
        \\def unit() -> Shape:
        \\    return Shape.Rect(1.0, 1.0)
        \\
        ,
    });
    try proj.dir.writeFile(io, .{
        .sub_path = "main.nox",
        .data =
        \\import shapes
        \\from shapes import Shape, unit
        \\
        \\def name(s: Shape) -> str:
        \\    match s:
        \\        case Shape.Circle(r):
        \\            return "circle"
        \\        case Shape.Rect(w, h):
        \\            return "rect"
        \\        case Shape.Empty:
        \\            return "empty"
        \\
        \\def qualified(s: shapes.Shape) -> str:
        \\    match s:
        \\        case shapes.Shape.Circle(radius=r):
        \\            return "circle " + str(r)
        \\        case _:
        \\            return "other"
        \\
        \\print(name(Shape.Circle(1.0)), name(Shape.Empty), name(unit()))
        \\print(Shape.Rect(2.0, 5.0).area())
        \\print(qualified(shapes.Shape.Circle(1.5)), qualified(shapes.unit()))
        \\
        ,
    });

    var home = std.testing.tmpDir(.{});
    defer home.cleanup();
    var home_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    var env_map = try isolatedNoxHome(io, home.dir, &home_buf);
    defer env_map.deinit();

    const main_path = try std.fmt.allocPrint(a, "{s}/main.nox", .{proj_path});
    const bin_path = try std.fmt.allocPrint(a, "{s}/main", .{proj_path});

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
    try std.testing.expectEqualStrings("circle empty rect\n10.0\ncircle 1.5 other\n", run_result.stdout);
}

test "enum: jenerik enum proje-ici modulden `from m import Option, first` ile kullanilir" {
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
        .sub_path = "opt.nox",
        .data =
        \\enum Option[T]:
        \\    Some(value: T)
        \\    Nothing
        \\
        \\    def unwrap_or(self, default: T) -> T:
        \\        match self:
        \\            case Option.Some(v):
        \\                return v
        \\            case Option.Nothing:
        \\                return default
        \\
        \\def first[T](xs: list[T]) -> Option[T]:
        \\    if len(xs) == 0:
        \\        return Option.Nothing
        \\    return Option.Some(xs[0])
        \\
        ,
    });
    try proj.dir.writeFile(io, .{
        .sub_path = "main.nox",
        .data =
        \\from opt import Option, first
        \\
        \\def show(o: Option[str]) -> str:
        \\    match o:
        \\        case Option.Some(v):
        \\            return "some " + v
        \\        case Option.Nothing:
        \\            return "nothing"
        \\
        \\names: list[str] = ["ann", "bob"]
        \\empty: list[str] = []
        \\print(show(first(names)), show(first(empty)))
        \\n: Option[int] = Option.Nothing
        \\print(n.unwrap_or(7))
        \\
        ,
    });

    var home = std.testing.tmpDir(.{});
    defer home.cleanup();
    var home_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    var env_map = try isolatedNoxHome(io, home.dir, &home_buf);
    defer env_map.deinit();

    const main_path = try std.fmt.allocPrint(a, "{s}/main.nox", .{proj_path});
    const bin_path = try std.fmt.allocPrint(a, "{s}/main", .{proj_path});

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
    try std.testing.expectEqualStrings("some ann nothing\n7\n", run_result.stdout);
}

// C15d (limitasyon kaydı): modül önekli jenerik tip açıklaması ve çağrısı — `m.Box[int]`, `m.Option[str]`, `m.Box[m.Box[int]]`,
// `m.Box[int](5)`, `m.first[int](xs)`. Parametre, dönüş, alan, liste elemanı ve iç içe konumlar; boş stderr = sızıntı yok.
test "C15d: modul onekli jenerik tip aciklamasi ve cagrisi (m.Box[int])" {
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
        .sub_path = "m.nox",
        .data =
        \\class Box[T]:
        \\    value: T
        \\    def __init__(self: Box, value: T) -> None:
        \\        self.value = value
        \\    def get(self: Box) -> T:
        \\        return self.value
        \\
        \\enum Option[T]:
        \\    Some(value: T)
        \\    Nothing
        \\
        \\def first[T](xs: list[T]) -> T:
        \\    return xs[0]
        \\
        ,
    });
    try proj.dir.writeFile(io, .{
        .sub_path = "main.nox",
        .data =
        \\import m
        \\
        \\class Holder:
        \\    def __init__(self: Holder, b: m.Box[str]) -> None:
        \\        self.b = b
        \\
        \\def unwrap(b: m.Box[int]) -> int:
        \\    return b.get()
        \\
        \\def make(n: int) -> m.Box[int]:
        \\    return m.Box[int](n)
        \\
        \\def pick(o: m.Option[str]) -> str:
        \\    match o:
        \\        case m.Option.Some(s):
        \\            return s
        \\        case m.Option.Nothing:
        \\            return "none"
        \\
        \\boxes: list[m.Box[int]] = [make(1), make(2)]
        \\print(unwrap(boxes[1]))
        \\h: Holder = Holder(m.Box[str]("held"))
        \\print(h.b.get())
        \\print(m.first[int]([7, 8]))
        \\print(pick(m.Option.Some("x")), pick(m.Option.Nothing))
        \\nested: m.Box[m.Box[int]] = m.Box[m.Box[int]](make(5))
        \\print(nested.get().get())
        \\
        ,
    });

    var home = std.testing.tmpDir(.{});
    defer home.cleanup();
    var home_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    var env_map = try isolatedNoxHome(io, home.dir, &home_buf);
    defer env_map.deinit();

    const main_path = try std.fmt.allocPrint(a, "{s}/main.nox", .{proj_path});
    const bin_path = try std.fmt.allocPrint(a, "{s}/main", .{proj_path});

    for ([_][]const u8{ "llvm", "qbe" }) |backend| {
        const build_result = try std.process.run(std.testing.allocator, io, .{
            .argv = &.{ noxcPath(), "build", "--backend", backend, main_path },
            .environ_map = &env_map,
        });
        defer std.testing.allocator.free(build_result.stdout);
        defer std.testing.allocator.free(build_result.stderr);
        if (build_result.term != .exited or build_result.term.exited != 0) {
            std.debug.print("build basarisiz ({s}), stderr: {s}\n", .{ backend, build_result.stderr });
        }
        try std.testing.expect(build_result.term == .exited and build_result.term.exited == 0);

        const run_result = try std.process.run(std.testing.allocator, io, .{ .argv = &.{bin_path} });
        defer std.testing.allocator.free(run_result.stdout);
        defer std.testing.allocator.free(run_result.stderr);
        try std.testing.expectEqualStrings("", run_result.stderr);
        try std.testing.expectEqualStrings("2\nheld\n7\nx none\n5\n", run_result.stdout);
    }
}

/// 2.2 limitasyon turu: proje dosyalarını (ad, içerik) yazar, `main.nox`u iki arka uçta derleyip çalıştırır ve stdout'u karşılaştırır (stderr boş olmalı).
fn expectProjectOutput(files: []const [2][]const u8, expected: []const u8) !void {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var proj = std.testing.tmpDir(.{});
    defer proj.cleanup();
    var proj_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const proj_path = try absPath(io, proj.dir, &proj_buf);
    for (files) |f| {
        if (std.mem.lastIndexOfScalar(u8, f[0], '/')) |slash| try proj.dir.createDirPath(io, f[0][0..slash]);
        try proj.dir.writeFile(io, .{ .sub_path = f[0], .data = f[1] });
    }

    var home = std.testing.tmpDir(.{});
    defer home.cleanup();
    var home_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    var env_map = try isolatedNoxHome(io, home.dir, &home_buf);
    defer env_map.deinit();

    const main_path = try std.fmt.allocPrint(a, "{s}/main.nox", .{proj_path});
    const bin_path = try std.fmt.allocPrint(a, "{s}/main", .{proj_path});
    for ([_][]const u8{ "llvm", "qbe" }) |backend| {
        const build_result = try std.process.run(std.testing.allocator, io, .{
            .argv = &.{ noxcPath(), "build", "--backend", backend, main_path },
            .environ_map = &env_map,
        });
        defer std.testing.allocator.free(build_result.stdout);
        defer std.testing.allocator.free(build_result.stderr);
        if (build_result.term != .exited or build_result.term.exited != 0) {
            std.debug.print("build basarisiz ({s}), stderr: {s}\n", .{ backend, build_result.stderr });
        }
        try std.testing.expect(build_result.term == .exited and build_result.term.exited == 0);
        const run_result = try std.process.run(std.testing.allocator, io, .{ .argv = &.{bin_path} });
        defer std.testing.allocator.free(run_result.stdout);
        defer std.testing.allocator.free(run_result.stderr);
        try std.testing.expectEqualStrings("", run_result.stderr);
        try std.testing.expectEqualStrings(expected, run_result.stdout);
    }
}

test "NXL-003: kapsamdaki bir degisken (modul-duzeyi, yerel, parametre) ice aktarilan modul adini golgeler" {
    try expectProjectOutput(&.{
        .{ "nox.json", "{\"name\":\"proj\",\"entry\":\"main.nox\"}" },
        .{ "clock.nox", "class FakeClock:\n    ms: int\n\n    def __init__(self: FakeClock, ms: int) -> None:\n        self.ms = ms\n\n    def advance(self: FakeClock, d: int) -> None:\n        self.ms = self.ms + d\n\n    def now(self: FakeClock) -> int:\n        return self.ms\n\ndef real_now() -> int:\n    return 999\n" },
        .{ "main.nox", "import clock\nfrom clock import FakeClock\n\n" ++
            "# modul-duzeyi degisken, `clock` modulunun adini tasir\nclock: FakeClock = FakeClock(10)\nclock.advance(5)\nprint(clock.now())\n\n" ++
            "def local_shadow() -> int:\n    clock: FakeClock = FakeClock(1)\n    clock.advance(2)\n    return clock.now()\n\n" ++
            "def param_shadow(clock: FakeClock) -> int:\n    clock.advance(100)\n    return clock.now()\n\n" ++
            "print(local_shadow())\nprint(param_shadow(FakeClock(7)))\n" },
    }, "15\n3\n107\n");
}

test "NXL-007: paket kendi nox.json adiyla ice aktarir (kok, ic ice modul, ad-dizini olan duzen) ve davranis iki arka uctur" {
    try expectProjectOutput(&.{
        .{ "nox.json", "{\"name\":\"widgets\",\"entry\":\"main.nox\"}" },
        .{ "units.nox", "def twice(x: int) -> int:\n    return x * 2\n" },
        .{ "shapes/area.nox", "from widgets.units import twice\n\ndef square_area(side: int) -> int:\n    return twice(side) * side // 2\n" },
        .{ "main.nox", "import widgets.units\nfrom widgets.shapes.area import square_area\n\nprint(widgets.units.twice(21))\nprint(square_area(4))\n" },
    }, "42\n16\n");
}

test "NXL-007 geriye uyum: proje adiyla ayni adli alt dizin varsa (<kok>/<ad>/modul.nox) eski cozumleme korunur" {
    try expectProjectOutput(&.{
        .{ "nox.json", "{\"name\":\"kit\",\"entry\":\"main.nox\"}" },
        .{ "kit/core.nox", "def label() -> str:\n    return \"from-dir\"\n" },
        .{ "core.nox", "def label() -> str:\n    return \"from-root\"\n" },
        .{ "main.nox", "import kit.core\n\nprint(kit.core.label())\n" },
    }, "from-dir\n");
}

// 2.3 madde 3.8b: `__all__: list[str] = [...]` açık dışa aktarım listesi. Listesi olan bir modülün listede OLMAYAN ad(lar)ına başka bir modülden erişim (nitelikli çağrı, sınıf kurucusu,
// tip açıklaması, `from m import x`) derleme hatasıdır; listedeki adlar ve modülün kendi iç çağrıları çalışır; listesi olmayan modülde her şey açıktır.
const visibility_util =
    "__all__: list[str] = [\"public_add\", \"Box\"]\n\n" ++
    "def public_add(a: int, b: int) -> int:\n    return _helper(a) + b\n\n" ++
    "def _helper(a: int) -> int:\n    return a * 10\n\n" ++
    "def internal_only(a: int) -> int:\n    return a\n\n" ++
    "class Box:\n    value: int\n\n    def __init__(self: Box, value: int) -> None:\n        self.value = value\n\n" ++
    "class Hidden:\n    n: int\n\n    def __init__(self: Hidden, n: int) -> None:\n        self.n = n\n";

fn buildProject(io: std.Io, a: std.mem.Allocator, main_src: []const u8, util_src: []const u8) !struct { ok: bool, stderr: []const u8, stdout: []const u8 } {
    var proj = std.testing.tmpDir(.{});
    defer proj.cleanup();
    var proj_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const proj_path = try absPath(io, proj.dir, &proj_buf);
    try proj.dir.writeFile(io, .{ .sub_path = "nox.json", .data = "{\"name\":\"vis\",\"entry\":\"main.nox\"}" });
    try proj.dir.writeFile(io, .{ .sub_path = "util.nox", .data = util_src });
    try proj.dir.writeFile(io, .{ .sub_path = "main.nox", .data = main_src });
    var home = std.testing.tmpDir(.{});
    defer home.cleanup();
    var home_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    var env_map = try isolatedNoxHome(io, home.dir, &home_buf);
    defer env_map.deinit();
    const main_path = try std.fmt.allocPrint(a, "{s}/main.nox", .{proj_path});
    const res = try std.process.run(a, io, .{ .argv = &.{ noxcPath(), "run", main_path }, .environ_map = &env_map });
    return .{ .ok = res.term == .exited and res.term.exited == 0, .stderr = res.stderr, .stdout = res.stdout };
}

test "3.8b: __all__ listedeki adlar kullanılabilir, listede olmayanlar başka modülden erişilemez" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const good = try buildProject(io, a, "import util\nfrom util import public_add, Box\n\nprint(util.public_add(1, 2))\nprint(public_add(3, 4))\nb: util.Box = util.Box(5)\nprint(b.value, Box(6).value)\n", visibility_util);
    if (!good.ok) std.debug.print("beklenmedik hata: {s}\n", .{good.stderr});
    try std.testing.expect(good.ok);
    try std.testing.expectEqualStrings("12\n34\n5 6\n", good.stdout);

    const bad_cases = [_]struct { src: []const u8, name: []const u8 }{
        .{ .src = "import util\nprint(util.internal_only(1))\n", .name = "internal_only" },
        .{ .src = "import util\nprint(util.Hidden(1).n)\n", .name = "Hidden" },
        .{ .src = "from util import internal_only\nprint(internal_only(1))\n", .name = "internal_only" },
        .{ .src = "import util\nh: util.Hidden = None\n", .name = "Hidden" },
    };
    for (bad_cases) |c| {
        const r = try buildProject(io, a, c.src, visibility_util);
        try std.testing.expect(!r.ok);
        const want = try std.fmt.allocPrint(a, "'{s}' is not part of the public API of module 'util'", .{c.name});
        if (std.mem.indexOf(u8, r.stderr, want) == null) std.debug.print("beklenen mesaj yok ({s}): {s}\n", .{ c.name, r.stderr });
        try std.testing.expect(std.mem.indexOf(u8, r.stderr, want) != null);
    }
}

test "3.8b: __all__ bilinmeyen bir adı listelerse hata; liste olmayan modülde her şey açık kalır" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const typo = try buildProject(io, a, "import util\nprint(util.public_add(1, 2))\n", "__all__: list[str] = [\"public_add\", \"nope\"]\n\ndef public_add(a: int, b: int) -> int:\n    return a + b\n");
    try std.testing.expect(!typo.ok);
    try std.testing.expect(std.mem.indexOf(u8, typo.stderr, "lists 'nope', which is not a function or class defined there") != null);

    const open = try buildProject(io, a, "import util\nprint(util.anything(2))\n", "def anything(a: int) -> int:\n    return a + 1\n");
    try std.testing.expect(open.ok);
    try std.testing.expectEqualStrings("3\n", open.stdout);
}

const NamedSrc = struct { name: []const u8, data: []const u8 };

/// `files` (biri `main.nox`) ile geçici bir proje kurar ve verilen arka uçla çalıştırır.
fn runFiles(io: std.Io, a: std.mem.Allocator, files: []const NamedSrc, backend: []const u8) !struct { ok: bool, stderr: []const u8, stdout: []const u8 } {
    var proj = std.testing.tmpDir(.{});
    defer proj.cleanup();
    var proj_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const proj_path = try absPath(io, proj.dir, &proj_buf);
    try proj.dir.writeFile(io, .{ .sub_path = "nox.json", .data = "{\"name\":\"vis\",\"entry\":\"main.nox\"}" });
    for (files) |f| try proj.dir.writeFile(io, .{ .sub_path = f.name, .data = f.data });
    var home = std.testing.tmpDir(.{});
    defer home.cleanup();
    var home_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    var env_map = try isolatedNoxHome(io, home.dir, &home_buf);
    defer env_map.deinit();
    const main_path = try std.fmt.allocPrint(a, "{s}/main.nox", .{proj_path});
    const res = try std.process.run(a, io, .{ .argv = &.{ noxcPath(), "run", "--backend", backend, main_path }, .environ_map = &env_map });
    return .{ .ok = res.term == .exited and res.term.exited == 0, .stderr = res.stderr, .stdout = res.stdout };
}

test "v2.2.63 (Prism): __all__ modul duzeyi sabitleri ve from-import yeniden disa aktarimi listeleyebilir (iki backend)" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const consts = "__all__: list[str] = [\"MAX_K\", \"NAME\", \"Thing\", \"helper\"]\nMAX_K: int = 7\nNAME: str = \"n\"\n\nclass Thing:\n    v: int\n\n    def __init__(self, v: int) -> None:\n        self.v = v\n\ndef helper() -> int:\n    return 1\n\ndef hidden() -> int:\n    return 2\n";
    const facade = "from consts import MAX_K, Thing, helper\n\n__all__: list[str] = [\"MAX_K\", \"Thing\", \"helper\"]\n";
    const main_src = "from consts import MAX_K, NAME, Thing, helper\n\nprint(MAX_K)\nprint(NAME)\nprint(Thing(3).v)\nprint(helper())\n";
    const facade_main = "from facade import MAX_K, Thing, helper\n\nprint(MAX_K)\nprint(Thing(4).v)\nprint(helper())\n";
    for ([_][]const u8{ "llvm", "qbe" }) |backend| {
        const r = try runFiles(io, a, &.{ .{ .name = "consts.nox", .data = consts }, .{ .name = "main.nox", .data = main_src } }, backend);
        if (!r.ok) std.debug.print("[{s}] beklenmedik hata: {s}\n", .{ backend, r.stderr });
        try std.testing.expect(r.ok);
        try std.testing.expectEqualStrings("7\nn\n3\n1\n", r.stdout);
        const f = try runFiles(io, a, &.{ .{ .name = "consts.nox", .data = consts }, .{ .name = "facade.nox", .data = facade }, .{ .name = "main.nox", .data = facade_main } }, backend);
        if (!f.ok) std.debug.print("[{s}] facade hata: {s}\n", .{ backend, f.stderr });
        try std.testing.expect(f.ok);
        try std.testing.expectEqualStrings("7\n4\n1\n", f.stdout);
    }
    // listede olmayan ad hâlâ reddedilir; var olmayan ad hâlâ yazım hatası olarak yakalanır.
    const bad = try runFiles(io, a, &.{ .{ .name = "consts.nox", .data = consts }, .{ .name = "main.nox", .data = "from consts import hidden\nprint(hidden())\n" } }, "llvm");
    try std.testing.expect(!bad.ok);
    try std.testing.expect(std.mem.indexOf(u8, bad.stderr, "'hidden' is not part of the public API of module 'consts'") != null);
}

test "v2.2.63 (Prism): Sinif.fabrika().yontem() zinciri, baska sinifin ayni adli static metodu yuzunden reddedilmez (iki backend)" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const nodes = "class Node:\n    k: int\n\n    def __init__(self, k: int) -> None:\n        self.k = k\n\n    @staticmethod\n    def crop(x: int) -> Node:\n        return Node(x)\n";
    const graph = "from nodes import Node\n\nclass Graph:\n    nodes: list[Node]\n\n    def __init__(self, nodes: list[Node]) -> None:\n        self.nodes = nodes\n\n    @staticmethod\n    def empty() -> Graph:\n        return Graph([])\n\n    def append(self, n: Node) -> Graph:\n        out: list[Node] = []\n        for m in self.nodes:\n            out.append(m)\n        out.append(n)\n        return Graph(out)\n\n    def crop(self, x: int) -> Graph:\n        return self.append(Node.crop(x))\n\n    def flip(self) -> Graph:\n        return self.append(Node.crop(0))\n";
    const main_src = "from graph import Graph\n\ng: Graph = Graph.empty().crop(1).flip().crop(2)\nprint(len(g.nodes))\nh: Graph = Graph.empty()\nh = h.flip().crop(3)\nprint(len(h.nodes))\n";
    for ([_][]const u8{ "llvm", "qbe" }) |backend| {
        const r = try runFiles(io, a, &.{ .{ .name = "nodes.nox", .data = nodes }, .{ .name = "graph.nox", .data = graph }, .{ .name = "main.nox", .data = main_src } }, backend);
        if (!r.ok) std.debug.print("[{s}] beklenmedik hata: {s}\n", .{ backend, r.stderr });
        try std.testing.expect(r.ok);
        try std.testing.expectEqualStrings("3\n2\n", r.stdout);
    }
    // Gerçek static metodu yan etkili bir alıcı üzerinden çağırmak hâlâ reddedilir.
    const bad_src = "class G:\n    n: int\n\n    def __init__(self, n: int) -> None:\n        self.n = n\n\n    @staticmethod\n    def make(k: int) -> G:\n        return G(k)\n\ndef mk() -> G:\n    return G(1)\n\nprint(mk().make(2).n)\n";
    const bad = try runFiles(io, a, &.{.{ .name = "main.nox", .data = bad_src }}, "llvm");
    try std.testing.expect(!bad.ok);
    try std.testing.expect(std.mem.indexOf(u8, bad.stderr, "the receiver expression has side effects") != null);
}

test "GPT-6 P1.9: type takma adlari MODUL KAPSAMLIDIR (iki modulde ayni ad, nitelikli/from/import-as erisim, iki backend)" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var proj = std.testing.tmpDir(.{});
    defer proj.cleanup();
    var proj_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const proj_path = try absPath(io, proj.dir, &proj_buf);

    try proj.dir.writeFile(io, .{ .sub_path = "nox.json", .data = "{\"name\":\"proj\",\"entry\":\"main.nox\"}" });
    try proj.dir.writeFile(io, .{ .sub_path = "ma.nox", .data = "type Id = int\ntype Ids = list[Id]\n\ndef make(n: int) -> Ids:\n    r: Ids = []\n    for i in range(n):\n        r.append(i)\n    return r\n" });
    try proj.dir.writeFile(io, .{ .sub_path = "mb.nox", .data = "type Id = str\ntype Names = list[Id]\n\ndef names() -> Names:\n    return [\"x\", \"y\"]\n" });
    try proj.dir.writeFile(io, .{
        .sub_path = "main.nox",
        .data = "import ma\nimport mb as bee\nfrom ma import Ids\nfrom mb import Id as BId\n\ntype Id = float\n\ndef total(xs: Ids) -> int:\n    t: int = 0\n    for x in xs:\n        t = t + x\n    return t\n\na: ma.Id = 5\nb: bee.Id = \"s\"\nc: BId = \"t\"\nd: Id = 2.5\ne: bee.Names = bee.names()\nprint(total(ma.make(4)), a, b, c, d, e)\n",
    });

    var home = std.testing.tmpDir(.{});
    defer home.cleanup();
    var home_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    var env_map = try isolatedNoxHome(io, home.dir, &home_buf);
    defer env_map.deinit();

    const main_path = try std.fmt.allocPrint(a, "{s}/main.nox", .{proj_path});
    for ([_][]const u8{ "llvm", "qbe" }) |backend| {
        const bin_path = try std.fmt.allocPrint(a, "{s}/main_{s}", .{ proj_path, backend });
        const build_result = try std.process.run(std.testing.allocator, io, .{
            .argv = &.{ noxcPath(), "build", "--backend", backend, "-o", bin_path, main_path },
            .environ_map = &env_map,
        });
        defer std.testing.allocator.free(build_result.stdout);
        defer std.testing.allocator.free(build_result.stderr);
        if (build_result.term != .exited or build_result.term.exited != 0) {
            std.debug.print("build basarisiz ({s}), stderr: {s}\n", .{ backend, build_result.stderr });
        }
        try std.testing.expect(build_result.term == .exited and build_result.term.exited == 0);

        const run_result = try std.process.run(std.testing.allocator, io, .{ .argv = &.{bin_path} });
        defer std.testing.allocator.free(run_result.stdout);
        defer std.testing.allocator.free(run_result.stderr);
        try std.testing.expectEqualStrings("6 5 s t 2.5 ['x', 'y']\n", run_result.stdout);
    }
}

test "GPT-6 P1.9: __all__ disinda kalan takma ad nitelikli kullanimda reddedilir" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var proj = std.testing.tmpDir(.{});
    defer proj.cleanup();
    var proj_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const proj_path = try absPath(io, proj.dir, &proj_buf);

    try proj.dir.writeFile(io, .{ .sub_path = "nox.json", .data = "{\"name\":\"proj\",\"entry\":\"main.nox\"}" });
    try proj.dir.writeFile(io, .{ .sub_path = "mb.nox", .data = "__all__: list[str] = [\"names\"]\ntype Id = str\n\ndef names() -> list[str]:\n    return [\"x\"]\n" });
    try proj.dir.writeFile(io, .{ .sub_path = "main.nox", .data = "import mb\nx: mb.Id = \"s\"\nprint(x)\n" });

    var home = std.testing.tmpDir(.{});
    defer home.cleanup();
    var home_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    var env_map = try isolatedNoxHome(io, home.dir, &home_buf);
    defer env_map.deinit();

    const main_path = try std.fmt.allocPrint(a, "{s}/main.nox", .{proj_path});
    const r = try std.process.run(std.testing.allocator, io, .{ .argv = &.{ noxcPath(), "check", main_path }, .environ_map = &env_map });
    defer std.testing.allocator.free(r.stdout);
    defer std.testing.allocator.free(r.stderr);
    try std.testing.expect(!(r.term == .exited and r.term.exited == 0));
    try std.testing.expect(std.mem.indexOf(u8, r.stderr, "not part of the public API") != null or std.mem.indexOf(u8, r.stdout, "not part of the public API") != null);
}
