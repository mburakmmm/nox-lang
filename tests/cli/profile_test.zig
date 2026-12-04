//! Faz F.2 (bkz. plan dosyası "capability sistemi"): `noxc build/check
//! --profile <hosted|freestanding>`nin uçtan-uca davranışını, GERÇEK
//! `noxc` alt süreciyle (`tests/cli/explain_test.zig`nin AYNI deseni)
//! doğrular — HER senaryo GERÇEK module_loader birleştirmesinden (bkz.
//! `compiler/module_loader.zig`nin `loadImportsRecursive`ı) GEÇTİĞİNDEN,
//! bu testler `tests/golden/typecheck_golden_test.zig`nin (tek dosya,
//! HİÇ stdlib birleştirmesi YAPMAYAN) SAF tip-kontrolü testlerinin
//! KAPSAYAMADIĞI "transitif yakalama" mekanizmasını da (bkz. plan dosyası
//! "Kritik bulgu") GERÇEKTEN kanıtlar.

const std = @import("std");
const noxc_bin = @import("noxc_bin.zig");

fn noxcPath() []const u8 {
    return noxc_bin.rel();
}

fn writeTempSource(gpa: std.mem.Allocator, io: std.Io, source: []const u8, tmp: *std.testing.TmpDir) ![]const u8 {
    try tmp.dir.writeFile(io, .{ .sub_path = "prog.nox", .data = source });
    var path_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const len = try tmp.dir.realPath(io, &path_buf);
    return std.fmt.allocPrint(gpa, "{s}/prog.nox", .{path_buf[0..len]});
}

test "noxc check --profile freestanding: izin verilen bir stdlib modülü (nox.strings) checker aşamasında KABUL EDİLİR" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try writeTempSource(gpa, io,
        \\import nox.strings
        \\
        \\parts: list[str] = nox.strings.split("a,b,c", ",")
        \\print(len(parts))
        \\
    , &tmp);
    defer gpa.free(path);

    const result = try std.process.run(gpa, io, .{ .argv = &.{ noxcPath(), "check", "--profile", "freestanding", path } });
    defer gpa.free(result.stdout);
    defer gpa.free(result.stderr);
    try std.testing.expect(result.term == .exited and result.term.exited == 0);
}

// Faz R.3+F.1 tamamlama (bkz. plan dosyası "Faz R.3 + F.1'in
// tamamlanması"): `noxc build --profile freestanding` ARTIK (bu fazDAN
// ÖNCE hiç yapmadığı şekilde) GERÇEKTEN `runtime/lib_freestanding.zig`ye
// karşı LİNKLER — F.2'nin "izin verilen" (checker-seviyesi) capability
// allowlist'i İLE "bu modülün Zig runtime'ı GERÇEKTEN freestanding hedefte
// DERLENİP LİNKLENEBİLİR" SORUSU BİLİNÇLİ olarak AYRI eksenlerdir (bkz.
// F.2'nin KENDİ "capability profili HOST hedefinden BAĞIMSIZ bir eksen"
// notu VE BU planın "Kapsam Dışı" bölümü: "stdlib_shims/* GERÇEKTEN
// freestanding-hedefte derlenebilir olup OLMADIĞI BU turda doğrulanmadı").
// `nox.strings`nin Zig shim'i (`runtime/stdlib_shims/strings.zig`)
// `lib_freestanding.zig`ye HİÇ dahil DEĞİLDİR (F.0.7'nin KENDİ, bilinçli
// dar kapsamı) — bu YÜZDEN checker'ı GEÇEN BU program, linklemede
// (`nox_strings_split_raw` GİBİ sembollerin `noxrt-freestanding.o`da
// bulunmaması YÜZÜNDEN) BAŞARISIZ OLMALIDIR — bu, GELECEKTEKİ bir fazın
// (`stdlib_shims/*`nin freestanding-uyumluluğunu TEK TEK doğrulayıp
// `lib_freestanding.zig`ye eklemesi) konusudur.
test "noxc build --profile freestanding: izin verilen bir stdlib modülü (nox.strings) artık BAĞLANIR (v2.1.57)" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try writeTempSource(gpa, io,
        \\import nox.strings
        \\
        \\parts: list[str] = nox.strings.split("a,b,c", ",")
        \\print(len(parts))
        \\
    , &tmp);
    defer gpa.free(path);

    var path_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const dir_len = try tmp.dir.realPath(io, &path_buf);
    const out_path = try std.fmt.allocPrint(gpa, "{s}/prog_bin", .{path_buf[0..dir_len]});
    defer gpa.free(out_path);

    const build_result = try std.process.run(gpa, io, .{ .argv = &.{ noxcPath(), "build", "--profile", "freestanding", path, "-o", out_path } });
    defer gpa.free(build_result.stdout);
    defer gpa.free(build_result.stderr);
    try std.testing.expect(build_result.term == .exited and build_result.term.exited == 0);
}

// v2.1.58: `nox.os` (ortam/argüman/çıkış) ve `nox.crypto`, `nox.gzip` da bağlanır; izinli modüller için "HENÜZ bağlı değil" durumu kalmadı.
test "noxc build --profile freestanding: nox.os, nox.crypto ve nox.gzip da BAĞLANIR (v2.1.58)" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try writeTempSource(gpa, io,
        \\import nox.os
        \\import nox.crypto
        \\import nox.gzip
        \\
        \\print(nox.os.arg_count())
        \\print(len(nox.crypto.sha256("x")))
        \\print(len(nox.gzip.compress("hello hello hello")) > 0)
        \\
    , &tmp);
    defer gpa.free(path);

    var path_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const dir_len = try tmp.dir.realPath(io, &path_buf);
    const out_path = try std.fmt.allocPrint(gpa, "{s}/prog_bin", .{path_buf[0..dir_len]});
    defer gpa.free(out_path);

    const build_result = try std.process.run(gpa, io, .{ .argv = &.{ noxcPath(), "build", "--profile", "freestanding", path, "-o", out_path } });
    defer gpa.free(build_result.stdout);
    defer gpa.free(build_result.stderr);
    try std.testing.expect(build_result.term == .exited and build_result.term.exited == 0);
}

test "noxc build --profile freestanding: dogrudan yasakli bir modul (nox.http) reddedilir" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try writeTempSource(gpa, io,
        \\import nox.http
        \\
        \\print("hic calismamali")
        \\
    , &tmp);
    defer gpa.free(path);

    const result = try std.process.run(gpa, io, .{ .argv = &.{ noxcPath(), "build", "--profile", "freestanding", path } });
    defer gpa.free(result.stdout);
    defer gpa.free(result.stderr);
    try std.testing.expect(result.term == .exited and result.term.exited == 1);
    try std.testing.expect(std.mem.indexOf(u8, result.stderr, "nox.http") != null);
    try std.testing.expect(std.mem.indexOf(u8, result.stderr, "cannot be used") != null);
}

test "noxc build --profile freestanding: TRANSITIF olarak yasakli bir modul (nox.router -> nox.http) reddedilir, hata 'nox.http'yi gosterir" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try writeTempSource(gpa, io,
        \\import nox.router
        \\
        \\print("hic calismamali")
        \\
    , &tmp);
    defer gpa.free(path);

    const result = try std.process.run(gpa, io, .{ .argv = &.{ noxcPath(), "build", "--profile", "freestanding", path } });
    defer gpa.free(result.stdout);
    defer gpa.free(result.stderr);
    try std.testing.expect(result.term == .exited and result.term.exited == 1);
    // KRİTİK: mesaj `nox.router`i DEĞİL `nox.http`yi göstermeli — router'ın
    // KENDİ, transitif bağımlılığı `module_loader.zig`nin merged body'sine
    // router'ın KENDİ statement'larından ÖNCE eklenir (bkz. plan dosyasının
    // "Kritik bulgu"), bu YÜZDEN `collectImports` router'a HİÇ ULAŞMADAN
    // http'yi yakalar.
    try std.testing.expect(std.mem.indexOf(u8, result.stderr, "nox.http") != null);
}

// v4 Faz B, madde 1 (bkz. nox-teknik-spesifikasyon.md §3.2xx): BU test
// ÖNCEDEN "nox.random nox.math UZERINDEN TRANSİTİF olarak reddedilir"i
// kanıtlıyordu. v4 Faz B madde 1 SONRASI semver düzeltmesi (bkz.
// nox-teknik-spesifikasyon.md ilgili bölüm): `nox.math`nin `libc_math`
// capability'si GERİ GETİRİLDİ (ESKİ çıplak-çağrı davranışını KORUMAK
// İçİn) — AMA `random.nox` ARTIK `nox.math` DEĞİL capability-siz
// `nox.mathx`i import ettiğinden (bkz. `random.nox`nin KENDİ belge notu)
// `nox.random` YİNE DE capability SEVİYESİNDE SERBESTTİR. `noxc check`in
// (`build` DEĞİL) kullanılması BİLİNÇLİDİR — `random.zig`nin KENDİSİ
// (OTOMATİK tohumlama İçİn `clock_gettime` ÇAĞIRIR, bkz. onun belge
// notu) HENÜZ `lib_freestanding.zig`e KABLOLANMADI (`nox.strings`nin
// AYNI, ÖNCEDEN KABUL EDİLMİŞ "capability-serbest AMA henüz linklenemez"
// boşluğu, bkz. aşağıdaki "izin verilen bir stdlib modülü" testi) — BU
// test SADECE capability DÜZEYİNİ (checker) kanıtlar, TAM linklemeyi
// DEĞİL.
test "noxc check --profile freestanding: nox.random ARTIK capability-serbesttir (nox.mathx kullanır)" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try writeTempSource(gpa, io,
        \\import nox.random
        \\
        \\print(1)
        \\
    , &tmp);
    defer gpa.free(path);

    const result = try std.process.run(gpa, io, .{ .argv = &.{ noxcPath(), "check", "--profile", "freestanding", path } });
    defer gpa.free(result.stdout);
    defer gpa.free(result.stderr);
    try std.testing.expect(result.term == .exited and result.term.exited == 0);
}

// v4 Faz B madde 1 SONRASI semver düzeltmesi (bkz. nox-teknik-
// spesifikasyon.md ilgili bölüm): libc-bağımsız/build+link-edilebilir
// davranış KALICI olarak `nox.mathx`e TAŞINDI (`nox.math`nin KENDİSİ
// ESKİ libm-bağımlı/hosted-only haline GERİ DÖNDÜRÜLDÜ, bkz. AŞAĞIDAKİ
// "nox.math HÂLÂ reddedilir" testi) — `runtime/stdlib_shims/math.zig`
// (SAF Zig/`std.math`, HİÇBİR OS bağımlılığı) `lib_freestanding.zig`nin
// KÖKÜNE DOĞRUDAN import EDİLDİ (`http_client.zig`/vb.nin AKSİNE, bkz.
// onun belge notu).
test "noxc build --profile freestanding: nox.mathx GERÇEKTEN build+link olur (libc-bağımsız std.math)" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try writeTempSource(gpa, io,
        \\import nox.mathx
        \\
        \\print(nox.mathx.sqrt(4.0))
        \\print(nox.mathx.pow(2.0, 10.0))
        \\print(nox.mathx.sin(0.0))
        \\
    , &tmp);
    defer gpa.free(path);

    var path_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const dir_len = try tmp.dir.realPath(io, &path_buf);
    const out_path = try std.fmt.allocPrint(gpa, "{s}/prog_bin", .{path_buf[0..dir_len]});
    defer gpa.free(out_path);

    const build_result = try std.process.run(gpa, io, .{ .argv = &.{ noxcPath(), "build", "--profile", "freestanding", path, "-o", out_path } });
    defer gpa.free(build_result.stdout);
    defer gpa.free(build_result.stderr);
    try std.testing.expect(build_result.term == .exited and build_result.term.exited == 0);
}

// Restorasyon (bkz. yukarıdaki belge notu): `nox.math`nin KENDİSİ ESKİ
// (pre-1.119.0) libm-bağımlı/hosted-only davranışına GERİ DÖNDÜRÜLDÜĞÜNDEN,
// freestanding'de `build` seviyesinde de (SADECE `check`/typecheck
// seviyesinde DEĞİL) REDDEDİLMESİ gerekir — v1.119.0'dan ÖNCE var olan
// AMA O COMMIT'TE kaldırılan testin GERİ GETİRİLMİŞ hâli.
test "noxc build --profile freestanding: nox.math HÂLÂ reddedilir (libm bağımlılığı geri döndü)" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try writeTempSource(gpa, io,
        \\import nox.math
        \\
        \\print(nox.math.min(3.0, 5.0))
        \\
    , &tmp);
    defer gpa.free(path);

    const result = try std.process.run(gpa, io, .{ .argv = &.{ noxcPath(), "build", "--profile", "freestanding", path } });
    defer gpa.free(result.stdout);
    defer gpa.free(result.stderr);
    try std.testing.expect(result.term == .exited and result.term.exited == 1);
    try std.testing.expect(std.mem.indexOf(u8, result.stderr, "nox.math") != null);
}

// v4 Faz B (bkz. nox-teknik-spesifikasyon.md §3.2xx): `nox.console` —
// `nox.log` İLE AYNI seviyeli format, AMA ZAMAN DAMGASI (`nox.time`/
// `clock`) YOK — bu YÜZDEN GERÇEKTEN build+link OLUR (hiçbir Zig shim/
// extern def İÇERMEZ, SAF Nox). `nox.log`nin KENDİSİ İçİNE zaman-damgasız
// bir varyant EKLEMEK mimari olarak İŞE YARAMAZ OLDUĞU (bkz. AŞAĞIDAKİ
// "nox.log HÂLÂ yasaklı" testi + proje belleği) İçİn AYRI bir modül
// olarak eklendi.
test "noxc build --profile freestanding: nox.console GERÇEKTEN build+link olur (zaman damgasiz, clock bagimsiz)" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try writeTempSource(gpa, io,
        \\import nox.console
        \\
        \\nox.console.debug("x")
        \\print(nox.console.format("INFO", "y"))
        \\
    , &tmp);
    defer gpa.free(path);

    var path_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const dir_len = try tmp.dir.realPath(io, &path_buf);
    const out_path = try std.fmt.allocPrint(gpa, "{s}/prog_bin", .{path_buf[0..dir_len]});
    defer gpa.free(out_path);

    const build_result = try std.process.run(gpa, io, .{ .argv = &.{ noxcPath(), "build", "--profile", "freestanding", path, "-o", out_path } });
    defer gpa.free(build_result.stdout);
    defer gpa.free(build_result.stderr);
    try std.testing.expect(build_result.term == .exited and build_result.term.exited == 0);
}

// `nox.console` eklenmesinin `nox.log`a HİÇBİR ŞEKİLDE dokunmadığının
// regresyon kanıtı — `nox.log`nin KENDİ MODÜL-seviyesi capability'si
// (`.clock`) DEĞİŞMEDEN kaldı, bu YÜZDEN freestanding'de TAMAMEN yasaklı
// kalmaya devam eder. (`nox.time`nin KENDİSİ v4 Faz B devamında — bkz.
// nox-teknik-spesifikasyon.md §3.2xx — MODÜL-seviyesinde capability-siz
// hâle GETİRİLDİ, ama `nox.log`nin KENDİ girdisi BUNDAN ETKİLENMEDİ; hata
// artık 'nox.time' DEĞİL 'nox.log' adını gösterir.)
test "noxc check --profile freestanding: nox.log HÂLÂ (degismeden) yasaklidir" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try writeTempSource(gpa, io,
        \\import nox.log
        \\
        \\print(1)
        \\
    , &tmp);
    defer gpa.free(path);

    const result = try std.process.run(gpa, io, .{ .argv = &.{ noxcPath(), "check", "--profile", "freestanding", path } });
    defer gpa.free(result.stdout);
    defer gpa.free(result.stderr);
    try std.testing.expect(result.term == .exited and result.term.exited != 0);
    try std.testing.expect(std.mem.indexOf(u8, result.stderr, "nox.log") != null);
}

// v4 Faz B devamı (bkz. nox-teknik-spesifikasyon.md §3.2xx): `nox.time`
// ARTIK MODÜL olarak serbest — AMA `now_ms`/`sleep_ms`/`now`/`instant_now`
// (GERÇEKTEN saat OKUYAN fonksiyonlar) sembol-seviyesinde `@capability.
// requires("clock")` İLE işaretli (`nox.crypto`nin AYNI deseni, bkz.
// YUKARIDAKİ "secure_random_hex" testi).
test "noxc check --profile freestanding: nox.time MODUL olarak serbest ama now_ms CAGRISI capability eksikliginden reddedilir" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try writeTempSource(gpa, io,
        \\import nox.time
        \\
        \\print(nox.time.now_ms())
        \\
    , &tmp);
    defer gpa.free(path);

    const result = try std.process.run(gpa, io, .{ .argv = &.{ noxcPath(), "check", "--profile", "freestanding", path } });
    defer gpa.free(result.stdout);
    defer gpa.free(result.stderr);
    try std.testing.expect(result.term == .exited and result.term.exited != 0);
    try std.testing.expect(std.mem.indexOf(u8, result.stderr, "clock") != null);
}

// `nox.time`nin SAF takvim aritmetiği (`DateTime`/`from_epoch_ms`/
// `to_epoch_ms`) GERÇEKTEN build+link OLUR (`nox.math`/`nox.console`nin
// AYNI deseni — `time.zig`nin `now_ms_raw`/`sleep_ms_raw`/`monotonic_
// ms_raw`ı `is_freestanding` guard'ıyla sıfır döner, ASLA GERÇEKTEN
// çağrılmaz, SADECE linker'ın sembolleri çözebilmesi İçİn VARDIR).
test "noxc build --profile freestanding: nox.time SAF takvim aritmetigi GERÇEKTEN build+link olur" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try writeTempSource(gpa, io,
        \\import nox.time
        \\
        \\dt: nox.time.DateTime = nox.time.DateTime(2024, 3, 15, 10, 30, 0)
        \\print(dt.to_str())
        \\print(dt.to_epoch_ms())
        \\print(nox.time.from_epoch_ms(dt.to_epoch_ms()).to_str())
        \\
    , &tmp);
    defer gpa.free(path);

    var path_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const dir_len = try tmp.dir.realPath(io, &path_buf);
    const out_path = try std.fmt.allocPrint(gpa, "{s}/prog_bin", .{path_buf[0..dir_len]});
    defer gpa.free(out_path);

    const build_result = try std.process.run(gpa, io, .{ .argv = &.{ noxcPath(), "build", "--profile", "freestanding", path, "-o", out_path } });
    defer gpa.free(build_result.stdout);
    defer gpa.free(build_result.stderr);
    try std.testing.expect(build_result.term == .exited and build_result.term.exited == 0);
}

// Bulundu (bkz. nox-teknik-spesifikasyon.md §3.219 SONRASI incelemesi,
// dış bir incelemenin doğru tespiti): `instant_now()`nin KENDİ
// `@capability.requires("clock")` kapısı `Instant(0)` GİBİ DOĞRUDAN bir
// inşayı HİÇ ENGELLEMİYORDU — `Instant.elapsed_ms()`/`elapsed()` ÖNCEDEN
// HİÇBİR capability kontrolünden GEÇMEDEN (checker SADECE SERBEST
// fonksiyon çağrılarını kontrol ediyordu, METOD çağrılarını DEĞİL) GERÇEK
// bir raw clock extern'i çağırabiliyordu — freestanding'de SESSİZCE
// YANLIŞ bir sonuç (çökme DEĞİL) RİSKİYDİ. Checker'a METOD-seviyesinde
// capability kontrolü EKLENDİ (`checkMethodCapabilityCall`); bu test
// `instant_now()`nin kapısını ATLAYAN bu YOLUN artık GERÇEKTEN
// reddedildiğini kanıtlar.
test "noxc check --profile freestanding: Instant(0).elapsed_ms() instant_now() kapisini ATLAYAMAZ, METOD-seviyesinde reddedilir" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try writeTempSource(gpa, io,
        \\from nox.time import Instant
        \\
        \\i: Instant = Instant(0)
        \\print(i.elapsed_ms())
        \\
    , &tmp);
    defer gpa.free(path);

    const result = try std.process.run(gpa, io, .{ .argv = &.{ noxcPath(), "check", "--profile", "freestanding", path } });
    defer gpa.free(result.stdout);
    defer gpa.free(result.stderr);
    try std.testing.expect(result.term == .exited and result.term.exited != 0);
    try std.testing.expect(std.mem.indexOf(u8, result.stderr, "CapabilityNotGranted") != null);
}

// v4 (Faz A madde 1): `@capability.requires("entropy")` — capability
// modelinin SEMBOL-seviyesi (alt-modül/fonksiyon) tarafı, MODÜL-seviyesi
// yukarıdaki testlerin AKSİNE. `nox.crypto`nin KENDİSİ HİÇBİR capability
// GEREKTİRMEZ (`sha256` GİBİ SAF hesaplama fonksiyonları HER profilde
// çalışır) — ama `secure_random_hex` GERÇEK OS entropisi istediğinden TEK
// BAŞINA işaretlenmiştir. Bu, ÖNERİNİN flagship örneğinin (`nox.crypto` vs
// `nox.crypto.random`) sembol-seviyesinde, HİÇBİR sembol yeniden adlandırma/
// TAŞIMA OLMADAN nasıl KARŞILANDIĞINI kanıtlar (madde 12'nin nyx/aether
// regresyonuyla AYNI hatayı TEKRARLAMAMAK İçİn BİLİNÇLİ bir tasarım kararı,
// bkz. proje belleği).
test "noxc build --profile freestanding: nox.crypto MODUL olarak serbest ama secure_random_hex CAGRISI capability eksikliginden reddedilir" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try writeTempSource(gpa, io,
        \\import nox.crypto
        \\
        \\h: str = nox.crypto.secure_random_hex(16)
        \\print(h)
        \\
    , &tmp);
    defer gpa.free(path);

    const result = try std.process.run(gpa, io, .{ .argv = &.{ noxcPath(), "check", "--profile", "freestanding", path } });
    defer gpa.free(result.stdout);
    defer gpa.free(result.stderr);
    try std.testing.expect(result.term == .exited and result.term.exited == 1);
    try std.testing.expect(std.mem.indexOf(u8, result.stderr, "CapabilityNotGranted") != null);
    try std.testing.expect(std.mem.indexOf(u8, result.stderr, "entropy") != null);
}

test "noxc check --profile freestanding: nox.crypto.sha256 (capability-siz sembol) SERBESTCE kabul edilir" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try writeTempSource(gpa, io,
        \\import nox.crypto
        \\
        \\h: str = nox.crypto.sha256("merhaba")
        \\print(h)
        \\
    , &tmp);
    defer gpa.free(path);

    const result = try std.process.run(gpa, io, .{ .argv = &.{ noxcPath(), "check", "--profile", "freestanding", path } });
    defer gpa.free(result.stdout);
    defer gpa.free(result.stderr);
    try std.testing.expect(result.term == .exited and result.term.exited == 0);
}

test "noxc build (varsayilan profil = hosted): nox.http HALA serbestce kullanilabilir (regresyon-yok)" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try writeTempSource(gpa, io,
        \\import nox.router
        \\
        \\print("ok")
        \\
    , &tmp);
    defer gpa.free(path);

    var path_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const dir_len = try tmp.dir.realPath(io, &path_buf);
    const out_path = try std.fmt.allocPrint(gpa, "{s}/prog_bin", .{path_buf[0..dir_len]});
    defer gpa.free(out_path);

    const result = try std.process.run(gpa, io, .{ .argv = &.{ noxcPath(), "build", path, "-o", out_path } });
    defer gpa.free(result.stdout);
    defer gpa.free(result.stderr);
    try std.testing.expect(result.term == .exited and result.term.exited == 0);
}

test "noxc check --profile freestanding: izin verilen modul kabul, yasakli modul red (link gerekmeden)" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    {
        const ok_path = try writeTempSource(gpa, io, "import nox.json\n\nprint(1)\n", &tmp);
        defer gpa.free(ok_path);
        const result = try std.process.run(gpa, io, .{ .argv = &.{ noxcPath(), "check", "--profile", "freestanding", ok_path } });
        defer gpa.free(result.stdout);
        defer gpa.free(result.stderr);
        try std.testing.expect(result.term == .exited and result.term.exited == 0);
    }

    var tmp2 = std.testing.tmpDir(.{});
    defer tmp2.cleanup();
    {
        const bad_path = try writeTempSource(gpa, io, "import nox.thread\n\nprint(1)\n", &tmp2);
        defer gpa.free(bad_path);
        const result = try std.process.run(gpa, io, .{ .argv = &.{ noxcPath(), "check", "--profile", "freestanding", bad_path } });
        defer gpa.free(result.stdout);
        defer gpa.free(result.stderr);
        try std.testing.expect(result.term == .exited and result.term.exited == 1);
        try std.testing.expect(std.mem.indexOf(u8, result.stderr, "nox.thread") != null);
    }
}

test "noxc build --profile bilinmeyen-bir-isim: acik 'bilinmeyen profil' hatasiyla exit 1" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try writeTempSource(gpa, io, "print(1)\n", &tmp);
    defer gpa.free(path);

    const result = try std.process.run(gpa, io, .{ .argv = &.{ noxcPath(), "build", "--profile", "bilinmeyen-bir-isim", path } });
    defer gpa.free(result.stdout);
    defer gpa.free(result.stderr);
    try std.testing.expect(result.term == .exited and result.term.exited == 1);
    try std.testing.expect(std.mem.indexOf(u8, result.stderr, "unknown profile") != null);
}
