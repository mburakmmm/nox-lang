//! noxc — Nox derleyicisi giriş noktası.
//! Faz 4 itibarıyla lexer + parser + zorunlu statik tip denetimi + sahiplik
//! analizi + QBE codegen (yalnızca değer tipleri) bağlıdır; qbe ve sistem
//! `cc`'si çağrılarak gerçek bir native binary üretilir.
//!
//! **Faz O §P.2/§P.3 (bkz. plan dosyası "Faz O" bölümü, nox-teknik-
//! spesifikasyon.md §3.6):** `noxc` artık Cargo/Go tarzı alt komutlar
//! tanır — `build`/`run`/`test`/`fmt`/`fetch`/`update` (bkz. Faz CC.2,
//! §3.54 — `fetch`/`update` ARTIK GERÇEK implementasyona SAHİP, REZERVE
//! DEĞİL). Çıplak `noxc <dosya.nox>` (alt komut OLMADAN) **geriye dönük
//! uyumluluk İÇİN `build`in bir takma adı olarak KORUNUR** — çıktı/mesaj/
//! çıkış kodu BİREBİR aynı (bkz. `cmdBuild`'e geçirilen `usage`
//! argümanının legacy/yeni-CLI için AYRI tutulması). İlk bayrak-olmayan
//! argüman bilinen bir alt komut anahtar kelimesiyle EŞLEŞMİYORSA (ör.
//! bir `.nox` yolu ya da `--dump`) eski tekil-dosya yoluna DÜŞÜLÜR.
//! `fmt`in GERÇEK implementasyonu Faz T.4a/T.4b'dir (bkz. `cmdFmt`/
//! `fmt/formatter.zig`).

const std = @import("std");
const builtin = @import("builtin");
const sandbox = @import("sandbox.zig");
const bindgen = @import("bindgen.zig");
const signing = @import("pkg/signing.zig");
const sbom = @import("pkg/sbom.zig");
const attest = @import("pkg/attest.zig");
const source_kind = @import("pkg/source_kind.zig");
const lexer = @import("lexer/lexer.zig");
const parser = @import("parser/parser.zig");
const syntax_report = @import("syntax_report.zig");
const frontend = @import("frontend.zig");
const wasm_link = @import("wasm_link.zig");
const ast = @import("parser/ast.zig");
const ast_dump = @import("parser/ast_dump.zig");
const ast_dump_full = @import("parser/ast_dump_full.zig");
const ast_schema = @import("parser/ast_schema.zig");
const checker = @import("typecheck/checker.zig");
const tc_types = @import("typecheck/types.zig");
const host_adapt = @import("host_adapt.zig");
const public_api = @import("public_api.zig");
const ownership = @import("ownership/analysis.zig");
const codegen = @import("codegen_qbe/codegen.zig");
const local_escape = @import("codegen_qbe/local_escape.zig");
const inlining_mod = @import("codegen_qbe/inlining.zig");
const module_loader = @import("module_loader.zig");
const project = @import("project.zig");
const qbe_target = @import("qbe_target.zig");
const test_runner = @import("pkg/test_runner.zig");
const fetch = @import("pkg/fetch.zig");
const pkg_index = @import("pkg/index.zig");
const upgrade_mod = @import("pkg/upgrade.zig");
const registry = @import("pkg/registry.zig");
const install_mod = @import("pkg/install.zig");
const cache_prune = @import("pkg/cache_prune.zig");
const progress = @import("pkg/progress.zig");
const credentials = @import("pkg/credentials.zig");
const auth = @import("pkg/auth.zig");
const run_cache = @import("pkg/run_cache.zig");
const formatter = @import("fmt/formatter.zig");
const build_options = @import("build_options");

// Faz CC.2.3 (bkz. nox-teknik-spesifikasyon.md §3.58): renkli/daha
// okunabilir CLI çıktısı. `main()`de BİR KEZ hesaplanır (`NO_COLOR`
// ortam değişkeni SAYGI görür — bkz. no-color.org; İSATTY DEĞİLSE, ör.
// çıktı bir dosyaya/pipe'a YÖNLENDİRİLMİŞSE, KOŞULSUZ devre dışı kalır)
// — TÜM `printErr`/`printOk` çağrıları BU tek, süreç-geneli bayrağı
// okur. `std.debug.print`in KENDİSİ HER ZAMAN stderr'e yazdığından (bkz.
// modül üstü not, "TÜM mesajlar HER ZAMAN stderr'e") tespit de stderr
// ÜZERİNDEN yapılır.
/// Faz 9.0 F6: `NOX_SANITIZE_THREAD=1` — LLVM yolunda derleme/bağlamaya `-fsanitize=thread -g` eklenir (noxrt.o `zig build -Dsanitize-thread` ile derlenmiş olmalı).
var g_tsan: bool = false;
/// UR-002 (NoxPy): `noxc build --host-abi [--module-name <ad>]` — `include/nox_host.h` sarmalayıcıları (yalnız kütüphane çıktısıyla; bkz. `host_abi.zig`).
var g_host_abi: bool = false;
var g_module_name: ?[]const u8 = null;
/// v2.2.116 (UR-016.3/16.4): `--export-public`, `--export-modules a,b`, `--export-select m.f,C`, `--strict-export`, `--specialize "f[int]=g"` (tekrarlanabilir).
var g_export_public: bool = false;
var g_export_modules: ?[]const u8 = null;
var g_export_select: ?[]const u8 = null;
var g_strict_export: bool = false;
var g_specialize_buf: [64][]const u8 = undefined;
var g_specialize_n: usize = 0;
var g_use_color: bool = false;

fn detectUseColor(io: std.Io, environ_map: *const std.process.Environ.Map) bool {
    if (environ_map.get("NO_COLOR")) |v| {
        if (v.len > 0) return false;
    }
    return std.Io.File.stderr().supportsAnsiEscapeCodes(io) catch false;
}

/// v2.0.135: `noxc install/upgrade/...` canlı ilerleme çubuğunu (imleç başa dönüşü + satır silme) yalnızca stderr gerçek bir
/// terminalse çizer. `NO_COLOR` rengi kapatır ama çubuğu kapatmaz (çubukta renk yoktur); `TERM=dumb` ve boru hattı/CI çıktısı
/// kapatır (orada yalnızca başlangıç/bitiş satırları basılır, bkz. `pkg/progress.zig`).
var g_progress_live: bool = false;

fn detectLiveProgress(io: std.Io, environ_map: *const std.process.Environ.Map) bool {
    if (environ_map.get("TERM")) |t| {
        if (std.mem.eql(u8, t, "dumb")) return false;
    }
    return std.Io.File.stderr().supportsAnsiEscapeCodes(io) catch false;
}

/// v2.0.144: `--deny-capability <liste>` / `--deny-capability=<liste>` / `NOX_DENY_CAPABILITY`: derleyicinin (herhangi bir hedefte) REDDETTİĞİ yetenekler
/// (`filesystem|fs`, `network|net`, `clock`, `entropy|random`, `threads`, `process`, `shared_memory|shm`, `libc_math`, `dynamic_code|dynamic`). `main()` bir kez
/// ayarlar; tüm denetleyici kurulumları `applyDeniedCapabilities` ile okur. (Güvenilmeyen kodu derleyen playground için; bkz. spec §3.346.)
var g_deny_capabilities: []const u8 = "";
/// `--frontend zig|nox` (noxc-nightly Aşama 0.4): hangi ön yüz bileşeninin kullanılacağı. Normal `noxc`te yalnızca `zig`; nightly'de `nox` bileşen hazır oldukça (şimdilik hiçbiri) o bileşeni seçer.
var g_frontend_nox: bool = build_options.nightly;
/// `--checker zig|nox` (noxc-nightly Aşama 3.14): `build`/`run` tip denetimini Zig `checker` ya da Nox denetleyicisi (`selfhost/typecheck.nox` + `selfhost_ck_bridge.zig`) ile yapar.
/// 4.13 (v2.2.184, kullanıcı kararı 2026-12-04): noxc-nightly'de varsayılan `nox` (Nox kod üreteci varsayılanının gereği); `--checker zig` Zig denetleyici + Zig kod üreteci. Normal `noxc`te yalnızca `zig`.
var g_checker_nox: bool = false;
/// `--codegen zig|nox` (noxc-nightly Aşama 4, K3): `build`/`run` kod üretimini Zig codegen ya da Nox kod üreteci (4.13, v2.2.184: noxc-nightly'de varsayılan) (`selfhost/codegen.nox` +
/// `selfhost_cg_bridge.zig`) ile yapar. `nox` Nox denetleyicisini gerektirir (K1: üreteç onun süreç içi durumunu okur) ve `--checker nox`u örtük açar;
/// Nox üretecinin kapsamadığı bir yapıda modül BÜTÜNÜYLE Zig codegen'e açık notla düşer. Normal `noxc`te yalnızca `zig`.
var g_codegen_nox: bool = false;
/// `--checker zig` açıkça verildi mi (`--codegen nox` ile çelişkiyi bildirmek için).
var g_checker_explicit_zig: bool = false;
/// `--codegen` açıkça verildi mi (4.13: verilmezse noxc-nightly Nox kod üretecini, `--checker zig` ile ise Zig kod üretecini seçer).
var g_codegen_explicit: bool = false;
/// noxc-nightly: işlem boyunca yaşayan Nox çalışma zamanı (`nightlyMain` büyük yığınlı iş parçacığında kurar); normal `noxc`te `null`.
var g_nightly_rt: ?*anyopaque = null;

/// v2.0.148: `--vfs-dir`: `noxc run --target wasm32-freestanding`ın sanal dosya sistemini kalıcı kılan dizin (boş = kalıcı değil). Yalnızca node sürücüsüne iletilir.
var g_vfs_dir: []const u8 = "";

fn applyDeniedCapabilities(ch: *checker.Checker) void {
    ch.denyCapabilities(g_deny_capabilities) catch {
        printErr("unknown capability in --deny-capability / NOX_DENY_CAPABILITY: '{s}' (valid: filesystem|fs, network|net, clock, entropy|random, threads, process, shared_memory|shm, libc_math, dynamic_code|dynamic)\n", .{g_deny_capabilities});
        std.process.exit(1);
    };
}

fn reporter(io: std.Io) progress.Reporter {
    return .{ .io = io, .live = g_progress_live };
}

/// Bulundu (kullanıcı geri bildirimi, 2026-07-24): `noxc` çıplak
/// çalıştırıldığında modern dillerin (cargo/go/npm) CLI'ları gibi bir
/// yardım ekranı GÖSTERMİYORDU, yalnızca tek satırlık bir "kullanim: noxc
/// [--dump|-v] <dosya.nox>" mesajı veriyordu — bkz. `printHelp`. Bu, o
/// yardım ekranının HANGİ dilde (Türkçe/İngilizce) gösterileceğini,
/// `detectUseColor`in `NO_COLOR`/isatty tespitiyle AYNI "BİR KEZ, main()
/// başında hesapla" deseniyle belirler. POSIX (`LC_ALL`/`LC_MESSAGES`/
/// `LANG`, TAM OLARAK bu öncelik SIRASIYLA — `gettext`in KENDİ, standart
/// çözümleme kuralı) öncelikli KAYNAK; Windows'ta bu değişkenler genelde
/// AYARLANMADIĞINDAN (PowerShell/cmd varsayılanı), hiçbiri BULUNAMAZSA
/// `GetUserDefaultUILanguage`in (kernel32) döndürdüğü LANGID'in birincil
/// dil kodu Türkçe (`0x1F`) İLE karşılaştırılarak YEDEK olarak kullanılır.
fn detectTurkishLocale(environ_map: *const std.process.Environ.Map) bool {
    inline for (.{ "LC_ALL", "LC_MESSAGES", "LANG" }) |key| {
        if (environ_map.get(key)) |v| {
            if (v.len > 0) return std.ascii.startsWithIgnoreCase(v, "tr");
        }
    }
    if (builtin.os.tag == .windows) {
        const Win32 = struct {
            extern "kernel32" fn GetUserDefaultUILanguage() callconv(.c) u16;
        };
        const langid = Win32.GetUserDefaultUILanguage();
        const primary_lang_id = langid & 0x3FF;
        const lang_turkish = 0x1F;
        return primary_lang_id == lang_turkish;
    }
    return false;
}

/// Bare `noxc` (alt komutsuz) VE `noxc --help`/`-h`/`help` İÇİN modern,
/// kategorize edilmiş bir CLI yardım ekranı — cargo/go/npm gibi araçların
/// KENDİ `--help` çıktılarıyla AYNI ruhta (kısa açıklama + "Kullanım" +
/// kategorize alt komut listesi + örnekler). Renksiz de OKUNAKLI kalacak
/// şekilde tasarlandı (`g_use_color` bu ekranda KASITLI olarak
/// KULLANILMAZ — bir yardım ekranı, bir hata/başarı durumu DEĞİLDİR).
fn printHelp(is_tr: bool) void {
    if (is_tr) {
        std.debug.print(
            \\noxc {s} — Nox dili derleyicisi ve proje aracı
            \\
            \\Kullanım:
            \\  noxc <dosya.nox>              dosyayı çalıştırılabilir bir ikiliye derler (build'in kısayolu)
            \\  noxc <alt-komut> [seçenekler]
            \\
            \\Alt komutlar:
            \\  build <dosya.nox>     derler, çalıştırılabilir bir ikili üretir
            \\  run <dosya.nox>       derler + hemen çalıştırır (-- ile argv iletilir)
            \\  test [isim|yol ...]   *_test.nox dosyalarını çalıştırır; isim dosya adında aranır
            \\  check <dosya.nox>     yalnızca tip denetimi yapar (codegen/qbe/cc yok, hızlı)
            \\  expand <dosya.nox>    decorator metadata'sını (isim/argümanlar) yazdırır
            \\  bindgen <baslik.h>    bir C basligindan Nox binding'i uretir (--lib zorunlu; noxc bindgen --help)
            \\  explain [--release] <dosya.nox>  yerel değişkenlerin stack/arena/ARC tahsis kararını ve nedenini yazdırır
            \\  fmt <dosya.nox>       dosyayı standart biçimde yeniden yazar
            \\  init [ad]             yeni bir proje iskeleti oluşturur (nox.json + main.nox)
            \\  fetch                 nox.json'daki bağımlılıkları önbelleğe doldurur
            \\  update                bağımlılıkları en son ref'lerine yeniden çözer, nox.lock'u günceller
            \\  search <q>            merkezi indekste (varsayilan: noxpkg.noxlang.com) sorgular
            \\  search <indeks> <q>   belirtilen bir paket indeksini (dosya veya URL) sorgular
            \\  add <alias> [repo]    bagimliligi nox.json'a ekler (repo verilmezse indeksten cozer)
            \\  delete <alias>        bagimliligi nox.json'dan (ve nox.lock'tan) cikarir
            \\  publish <repo>        paket metadatasini merkezi indekse gonderir (admin onayi bekler)
            \\  login                 GitHub ile giris yapar (publish icin gerekli; jeton ~/.nox/credentials'a yazilir)
            \\  logout                cikis yapar ve sunucudaki jetonu iptal eder
            \\  whoami                hangi GitHub hesabiyla girildigini gosterir
            \\  upgrade [--check] [s] noxc'nin kendisini en son (ya da belirtilen) surume gunceller
            \\  install <ad|repo>     bir paketi GLOBAL olarak kurar (paketin kendi 'bin' giris noktasi gerekir)
            \\  uninstall <komut>     global kurulu bir paketi kaldirir
            \\  list                  global kurulu paketleri listeler
            \\  refresh [paket] [--force]  global kurulu paket(ler)i gunceller; zaten guncel olani atlar (paket verilmezse TUMU; --force yeniden derler)
            \\  cache prune [--dry-run] [--all]  paket onbelleginin eski SHA dizinlerini siler (install/refresh/upgrade de otomatik yapar)
            \\  version               sürüm bilgisini yazdırır (--version/-V ile aynı)
            \\
            \\Ortak seçenekler:
            \\  --dump, -v             ayrıntılı/AST dökümü (build/run/check ile)
            \\  -o <çıktı>             çıktı ikilisinin adı (yalnızca build ile)
            \\  --profile <hosted|freestanding>  stdlib import allowlist'i (build/check ile, varsayılan: hosted)
            \\  --backend <llvm|qbe>   kod üretim backend'i (varsayılan: llvm; freestanding/--target/--emit-asm/-g yada clang ve zig yoksa qbe)
            \\  --strict-spawn-shared  lint: spawn ile paylaşılan list/dict/sınıfın eş zamanlı değiştirilmesini derleme hatası yap (varsayılan kapalı)
            \\
            \\Örnekler:
            \\  noxc run main.nox -- a b c
            \\  noxc build -o app main.nox
            \\  noxc search http
            \\  noxc search https://example.com/index.json http
            \\
            \\Daha fazla bilgi: https://github.com/mburakmmm/nox-lang
            \\
        , .{build_options.version});
    } else {
        std.debug.print(
            \\noxc {s} — the Nox language compiler and project tool
            \\
            \\Usage:
            \\  noxc <file.nox>              compile the file to an executable (shortcut for build)
            \\  noxc <subcommand> [options]
            \\
            \\Subcommands:
            \\  build <file.nox>      compile, producing an executable binary
            \\  run <file.nox>        compile + run immediately (argv after --)
            \\  test [name|path ...]  run *_test.nox files; a name matches the file name
            \\  check <file.nox>      type-check only (no codegen/qbe/cc, fast feedback)
            \\  expand <file.nox>     print decorator metadata (name/args) extracted from the file
            \\  bindgen <header.h>    generate Nox bindings from a C header (--lib required; see noxc bindgen --help)
            \\  explain [--release] <file.nox>  print each local variable's stack/arena/ARC allocation decision and why
            \\  fmt <file.nox>        rewrite the file in the standard format
            \\  init [name]           scaffold a new project (nox.json + main.nox)
            \\  fetch                 populate the dependency cache from nox.json
            \\  update                re-resolve dependencies to their latest refs, update nox.lock
            \\  search <q>            query the central index (default: noxpkg.noxlang.com)
            \\  search <index> <q>    query a specific package index (file or URL)
            \\  add <alias> [repo]    add a dependency to nox.json (resolves repo from the index if omitted)
            \\  delete <alias>        remove a dependency from nox.json (and nox.lock)
            \\  publish <repo>        submit package metadata to the central index (awaits admin approval)
            \\  login                 sign in with GitHub (required to publish; the token is saved in ~/.nox/credentials)
            \\  logout                sign out and revoke the token on the server
            \\  whoami                show which GitHub account you are signed in as
            \\  upgrade [--check] [v] self-update noxc to the latest (or a given) version
            \\  install <name|repo>   GLOBALLY install a package (needs its own 'bin' entry point)
            \\  uninstall <command>   remove a globally installed package
            \\  list                  list globally installed packages
            \\  refresh [command] [--force]  update globally installed packages; ones that are already current are skipped (--force rebuilds)
            \\  cache prune [--dry-run] [--all]  delete stale package-cache SHA dirs (install/refresh/upgrade also do this automatically)
            \\  version               print version info (same as --version/-V)
            \\
            \\Common options:
            \\  --dump, -v             verbose/AST dump (with build/run/check)
            \\  -o <output>            output binary name (build only)
            \\  --profile <hosted|freestanding>  stdlib import allowlist (with build/check, default: hosted)
            \\  --backend <llvm|qbe>   code generation backend (default: llvm; qbe for freestanding/--target/--emit-asm/-g or when clang is not found)
            \\  --strict-spawn-shared  lint: reject concurrent mutation of lists/dicts/classes shared through spawn (off by default)
            \\
            \\Examples:
            \\  noxc run main.nox -- a b c
            \\  noxc build -o app main.nox
            \\  noxc search http
            \\  noxc search https://example.com/index.json http
            \\
            \\More info: https://github.com/mburakmmm/nox-lang
            \\
        , .{build_options.version});
    }
}

/// `std.debug.print`in AYNISI, `g_use_color` İSE `fmt`i KIRMIZI ANSI
/// kaçış dizileriyle SARAR — GERÇEK bir hata/başarısızlık durumu İÇİN.
fn printErr(comptime fmt: []const u8, args: anytype) void {
    if (g_use_color) {
        std.debug.print("\x1b[31m" ++ fmt ++ "\x1b[0m", args);
    } else {
        std.debug.print(fmt, args);
    }
}

/// `printErr` İLE AYNI, YEŞİL — bir BAŞARI/tamamlanma durumu İÇİN.
fn printOk(comptime fmt: []const u8, args: anytype) void {
    if (g_use_color) {
        std.debug.print("\x1b[32m" ++ fmt ++ "\x1b[0m", args);
    } else {
        std.debug.print(fmt, args);
    }
}

/// Kullanıcı kaynağını ayrıştırır; sözdizimi hatasında okunaklı tanılamayı basıp süreci sonlandırır.
fn parseUserSource(a: std.mem.Allocator, source: []const u8, path: []const u8) !ast.Module {
    return syntax_report.parseSource(a, source, path) catch |e| switch (e) {
        error.SyntaxError => return error.SyntaxError,
        error.OutOfMemory => return e,
    };
}

pub fn main(init: std.process.Init) !void {
    if (comptime build_options.nightly) return nightlyMain(init);
    return mainImpl(init);
}

/// noxc-nightly (Aşama 1.12): TÜM derleyici 256 MiB yığınlı bir iş parçacığında (Nox bileşenleri derin özyineleme yapabilir) ve tek bir Nox çalışma zamanıyla koşar; `--frontend zig` verilmedikçe
/// Nox lexer'ı derleme hattının tüm lexer çağrılarının arkasına takılır (`realMain` bayrakları ayrıştırdıktan sonra).
fn nightlyMain(init: std.process.Init) !void {
    const glue = @import("selfhost_glue.zig");
    const Ctx = struct {
        init: std.process.Init,
        err: ?anyerror = null,
        fn run(self: *@This(), nrt: glue.Runtime) void {
            var rt_copy = nrt;
            g_nightly_rt = &rt_copy;
            mainImpl(self.init) catch |e| {
                self.err = e;
            };
        }
    };
    var ctx: Ctx = .{ .init = init };
    try glue.runOnBigStack(&ctx, Ctx.run);
    if (ctx.err) |e| return e;
}

fn mainImpl(init: std.process.Init) !void {
    return realMain(init) catch |e| {
        // `syntax_report` hatayı ZATEN okunaklı biçimde yazdı (örn. bir içe aktarılan modülde).
        const name = @errorName(e);
        if (std.mem.eql(u8, name, "SyntaxError") or std.mem.eql(u8, name, "BuildFailed")) std.process.exit(1);
        return e;
    };
}

fn realMain(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;

    g_use_color = detectUseColor(io, init.environ_map);
    g_tsan = init.environ_map.get("NOX_SANITIZE_THREAD") != null;
    g_progress_live = detectLiveProgress(io, init.environ_map);

    var all_args: std.ArrayListUnmanaged([]const u8) = .empty;
    // Faz LL.1 (bkz. nox-teknik-spesifikasyon.md §3.71): `.iterate()`
    // Windows'ta `@compileError` veriyor ("use initAllocator instead") —
    // `iterateAllocator` macOS/Linux'ta (Zig std'nin KENDİ `Args.zig`sının
    // `Posix` dalı) TAMAMEN AYNI, allocation'sız iç yolu izler (davranış
    // DEĞİŞMEZ), Windows'ta İSE GEREKEN allocator-tabanlı yolu kullanır —
    // GERÇEK bir `windows-latest` CI çalıştırmasında BULUNDU (bkz. §3.71
    // LL.1'in belge notu).
    var arg_it = try init.minimal.args.iterateAllocator(gpa);
    defer arg_it.deinit();
    _ = arg_it.next(); // program adı
    while (arg_it.next()) |arg| try all_args.append(gpa, arg);
    defer all_args.deinit(gpa);

    // `--deny-capability` her alt komutta geçerli, global bir bayraktır: listeden çıkarılır, alt komut ayrıştırıcıları görmez.
    if (init.environ_map.get("NOX_DENY_CAPABILITY")) |v| g_deny_capabilities = v;
    {
        var w: usize = 0;
        var r: usize = 0;
        while (r < all_args.items.len) : (r += 1) {
            const arg = all_args.items[r];
            if (std.mem.eql(u8, arg, "--deny-capability")) {
                if (r + 1 >= all_args.items.len) {
                    printErr("--deny-capability expects a comma-separated list of capabilities\n", .{});
                    std.process.exit(1);
                }
                r += 1;
                g_deny_capabilities = all_args.items[r];
                continue;
            }
            if (std.mem.startsWith(u8, arg, "--deny-capability=")) {
                g_deny_capabilities = arg["--deny-capability=".len..];
                continue;
            }
            // `--frontend zig|nox` / `--frontend=zig|nox` (noxc-nightly Aşama 0.4): global; alt komut ayrıştırıcıları görmez.
            var frontend_val: ?[]const u8 = null;
            if (std.mem.eql(u8, arg, "--frontend")) {
                if (r + 1 >= all_args.items.len) {
                    printErr("--frontend expects 'zig' or 'nox'\n", .{});
                    std.process.exit(1);
                }
                r += 1;
                frontend_val = all_args.items[r];
            } else if (std.mem.startsWith(u8, arg, "--frontend=")) {
                frontend_val = arg["--frontend=".len..];
            }
            if (frontend_val) |fv| {
                if (std.mem.eql(u8, fv, "zig")) {
                    g_frontend_nox = false;
                } else if (std.mem.eql(u8, fv, "nox")) {
                    if (comptime !build_options.nightly) {
                        printErr("--frontend nox: this noxc has no Nox frontend components (build the nightly with 'zig build nightly' and run noxc-nightly)\n", .{});
                        std.process.exit(1);
                    }
                    g_frontend_nox = true;
                } else {
                    printErr("--frontend expects 'zig' or 'nox' (got '{s}')\n", .{fv});
                    std.process.exit(1);
                }
                continue;
            }
            // `--checker zig|nox` / `--checker=zig|nox` (noxc-nightly Aşama 3.14): global; alt komut ayrıştırıcıları görmez.
            var checker_val: ?[]const u8 = null;
            if (std.mem.eql(u8, arg, "--checker")) {
                if (r + 1 >= all_args.items.len) {
                    printErr("--checker expects 'zig' or 'nox'\n", .{});
                    std.process.exit(1);
                }
                r += 1;
                checker_val = all_args.items[r];
            } else if (std.mem.startsWith(u8, arg, "--checker=")) {
                checker_val = arg["--checker=".len..];
            }
            if (checker_val) |cv| {
                if (std.mem.eql(u8, cv, "zig")) {
                    g_checker_nox = false;
                    g_checker_explicit_zig = true;
                } else if (std.mem.eql(u8, cv, "nox")) {
                    if (comptime !build_options.nightly) {
                        printErr("--checker nox: this noxc has no Nox type checker (build the nightly with 'zig build nightly' and run noxc-nightly)\n", .{});
                        std.process.exit(1);
                    }
                    g_checker_nox = true;
                } else {
                    printErr("--checker expects 'zig' or 'nox' (got '{s}')\n", .{cv});
                    std.process.exit(1);
                }
                continue;
            }
            // `--codegen zig|nox` / `--codegen=zig|nox` (noxc-nightly Aşama 4): global; alt komut ayrıştırıcıları görmez.
            var codegen_val: ?[]const u8 = null;
            if (std.mem.eql(u8, arg, "--codegen")) {
                if (r + 1 >= all_args.items.len) {
                    printErr("--codegen expects 'zig' or 'nox'\n", .{});
                    std.process.exit(1);
                }
                r += 1;
                codegen_val = all_args.items[r];
            } else if (std.mem.startsWith(u8, arg, "--codegen=")) {
                codegen_val = arg["--codegen=".len..];
            }
            if (codegen_val) |gv| {
                g_codegen_explicit = true;
                if (std.mem.eql(u8, gv, "zig")) {
                    g_codegen_nox = false;
                } else if (std.mem.eql(u8, gv, "nox")) {
                    if (comptime !build_options.nightly) {
                        printErr("--codegen nox: this noxc has no Nox code generator (build the nightly with 'zig build nightly' and run noxc-nightly)\n", .{});
                        std.process.exit(1);
                    }
                    g_codegen_nox = true;
                } else {
                    printErr("--codegen expects 'zig' or 'nox' (got '{s}')\n", .{gv});
                    std.process.exit(1);
                }
                continue;
            }
            // v2.0.148: `--vfs-dir <dizin>` / `--vfs-dir=<dizin>` — `noxc run --target wasm32-freestanding` için kalıcı sanal dosya sistemi (spec §3.350).
            if (std.mem.eql(u8, arg, "--vfs-dir")) {
                if (r + 1 >= all_args.items.len) {
                    printErr("--vfs-dir expects a directory\n", .{});
                    std.process.exit(1);
                }
                r += 1;
                g_vfs_dir = all_args.items[r];
                continue;
            }
            if (std.mem.startsWith(u8, arg, "--vfs-dir=")) {
                g_vfs_dir = arg["--vfs-dir=".len..];
                continue;
            }
            all_args.items[w] = arg;
            w += 1;
        }
        all_args.shrinkRetainingCapacity(w);
    }
    // 4.13 (v2.2.184, kullanıcı kararı 2026-12-04): noxc-nightly'de varsayılan kod üreteci Nox'tur; yalnız `--checker zig` verilmişse (ve `--codegen`
    // verilmemişse) Zig denetleyici + Zig kod üreteci yolu kullanılır. Normal `noxc`te Nox bileşenleri yoktur (her zaman Zig).
    if (comptime build_options.nightly) {
        if (!g_codegen_explicit) g_codegen_nox = !g_checker_explicit_zig;
    }
    // K1: Nox kod üreteci Nox denetleyicisinin süreç içi durumunu okur — `--codegen nox` `--checker nox`u örtük açar; açık `--checker zig` ile çelişir.
    if (g_codegen_nox) {
        if (g_checker_explicit_zig) {
            printErr("--codegen nox requires the Nox type checker (it reads the checker's in-process state); drop '--checker zig'\n", .{});
            std.process.exit(1);
        }
        g_checker_nox = true;
    }
    if (comptime build_options.nightly) {
        if (g_frontend_nox) @import("selfhost_glue.zig").installLexerHook(@ptrCast(@alignCast(g_nightly_rt.?)));
    }

    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const a = arena.allocator();

    // Faz O §P.6: üçüncü-taraf paket önbelleğinin KÖKÜ — `NOX_HOME` ortam
    // değişkeni VERİLMİŞSE (testlerin GERÇEK `~/.nox`a dokunmaması İÇİN
    // KRİTİK override) doğrudan KULLANILIR, aksi halde `$HOME/.nox`
    // varsayılır (bkz. plan dosyası §3.3 — "$NOX_HOME varsayılan ~/.nox").
    const nox_home_env_override = if (init.environ_map.get("NOX_HOME")) |h| try a.dupe(u8, h) else null;
    const nox_home = nox_home_env_override orelse blk: {
        const home = init.environ_map.get("HOME") orelse "";
        break :blk try std.fmt.allocPrint(a, "{s}/.nox", .{home});
    };

    // Faz Q.3: `noxc`nin KENDİ stdlib/runtime kaynak dizinleri — `NOX_HOME`
    // İLE KARIŞTIRILMAMASI GEREKEN AYRI bir override: `NOX_HOME` üçüncü-
    // taraf paket ÖNBELLEĞİNİN köküdür (bkz. `nox_home`), stdlib/runtime
    // İSE `noxc` İKİLİSİNİN KENDİ kurulumunun bir PARÇASIdır — ikisi AYNI
    // dizine denk gelmesi GEREKMEZ (ör. `tests/cli/package_resolution_test.
    // zig`nin izole `$NOX_HOME`si SADECE paket önbelleğini izole eder, HİÇ
    // stdlib/runtime İÇERMEZ). `NOX_RESOURCE_DIR` AÇIKÇA verilmişse O KÖK
    // KULLANILIR; AKSİ HALDE `noxc`nin KENDİ çalıştırılabilir dosya
    // konumundan (`<exe_dir>/../lib/...`) hesaplanır — bkz. `project.
    // resolveResourceDirs`in belge notu. Bu, `noxc`nin proje kökü DIŞINDAN
    // (ör. sistem geneli bir kurulumdan) çalıştırılabilmesini SAĞLAR.
    const resource_dir_override = if (init.environ_map.get("NOX_RESOURCE_DIR")) |h| try a.dupe(u8, h) else null;
    const resource_dirs = try project.resolveResourceDirs(a, io, resource_dir_override);

    // Faz P2.4 (bkz. proje belleği "P0/P1/P2 inceleme düzeltme listesi"
    // planı): `NOX_HOME`/`NOX_RESOURCE_DIR` İLE AYNI desen — BİR KEZ
    // okunur, `fetch.zig`ye HİÇBİR ZAMAN doğrudan ortam değişkeni
    // OKUTULMAZ (bkz. `fetch.FetchPolicy`nin belge notu). AÇIKÇA (BOŞ
    // OLMAYAN bir DEĞERLE) verilmedikçe `false` (düz-metin şemalar
    // VARSAYILAN olarak REDDEDİLİR).
    const allow_insecure_transport = if (init.environ_map.get("NOX_ALLOW_INSECURE_TRANSPORT")) |v| v.len > 0 else false;
    // `noxc run/test` ikili önbelleğinin boyut tavanı (MB; `0` = tavan yok): `NOX_HOME` ile aynı "bir kez oku, açıkça ilet" disiplini.
    const run_limits = run_cache.limitsFromEnv(init.environ_map.get("NOX_RUN_CACHE_MAX_MB"));
    const fetch_policy: fetch.FetchPolicy = .{
        .allow_insecure_transport = allow_insecure_transport,
        .parent_environ_map = init.environ_map,
    };

    const is_tr = detectTurkishLocale(init.environ_map);

    // `noxc upgrade` (bkz. `pkg/upgrade.zig`nin modül üstü notu) — YALNIZCA-
    // TEST override'ları, `NOX_HOME`/`NOX_RESOURCE_DIR` İLE AYNI "BİR KEZ
    // oku, açıkça ilet" disiplini (GERÇEK kullanımda İKİSİ de VERİLMEZ,
    // varsayılan GERÇEK GitHub URL'leri kullanılır).
    var upgrade_policy: upgrade_mod.UpgradePolicy = .{};
    if (init.environ_map.get("NOX_UPGRADE_API_BASE")) |v| upgrade_policy.api_base = try a.dupe(u8, v);
    if (init.environ_map.get("NOX_UPGRADE_DOWNLOAD_BASE")) |v| upgrade_policy.download_base = try a.dupe(u8, v);

    // `noxc add`/`noxc publish` (bkz. `pkg/registry.zig`nin modül üstü
    // notu) — `upgrade_policy` İLE AYNI desen: varsayılan GERÇEK `noxpkg`
    // URL'leri, testler/yerel geliştirme İçin env override'ları.
    var registry_policy: registry.RegistryPolicy = .{};
    if (init.environ_map.get("NOX_INDEX_URL")) |v| registry_policy.index_url = try a.dupe(u8, v);
    if (init.environ_map.get("NOX_PUBLISH_API_BASE")) |v| registry_policy.publish_api_base = try a.dupe(u8, v);

    const Subcommand = enum { sbom, sign, build, run, test_cmd, fmt, fetch, update, search, add, delete, publish, login, logout, whoami, init, check, expand, explain, bindgen, version, help, upgrade, install, uninstall, list_installed, refresh, cache, selfhost_info, lex_bench, ast_roundtrip, ast_unflat_test, parse_nox, parse_bench, fmt_bench, selfhost_contract, types_diff, types_bench, ck_diff, cg_diff, tokens_cmd, ast_cmd, legacy };
    const sub: Subcommand = blk: {
        // Bulundu (kullanıcı geri bildirimi): çıplak `noxc` ÖNCEDEN `.legacy`ye
        // düşüp `cmdBuild`i argümansız çağırıyordu — tek satırlık bir
        // "kullanim" mesajı VERİYORDU ama modern bir yardım ekranı DEĞİLDİ.
        // Artık `.help`e gider (bkz. `printHelp`) — bu, "argümansız çalıştırma"
        // hiçbir GEÇERLİ dosya derlemesi ANLAMINA GELMEDİĞİNDEN, `.legacy`nin
        // "geriye dönük uyumlu tekil-dosya" sözleşmesini BOZMAZ.
        if (all_args.items.len == 0) break :blk .help;
        const first = all_args.items[0];
        if (std.mem.eql(u8, first, "sbom")) break :blk .sbom;
        if (std.mem.eql(u8, first, "sign")) break :blk .sign;
        if (std.mem.eql(u8, first, "build")) break :blk .build;
        if (std.mem.eql(u8, first, "run")) break :blk .run;
        if (std.mem.eql(u8, first, "test")) break :blk .test_cmd;
        if (std.mem.eql(u8, first, "fmt")) break :blk .fmt;
        if (std.mem.eql(u8, first, "fetch")) break :blk .fetch;
        if (std.mem.eql(u8, first, "update")) break :blk .update;
        if (std.mem.eql(u8, first, "search")) break :blk .search;
        if (std.mem.eql(u8, first, "add")) break :blk .add;
        if (std.mem.eql(u8, first, "delete")) break :blk .delete;
        if (std.mem.eql(u8, first, "publish")) break :blk .publish;
        if (std.mem.eql(u8, first, "login")) break :blk .login;
        if (std.mem.eql(u8, first, "logout")) break :blk .logout;
        if (std.mem.eql(u8, first, "whoami")) break :blk .whoami;
        if (std.mem.eql(u8, first, "init")) break :blk .init;
        if (std.mem.eql(u8, first, "check")) break :blk .check;
        if (build_options.nightly and std.mem.eql(u8, first, "selfhost-info")) break :blk .selfhost_info;
        if (build_options.nightly and std.mem.eql(u8, first, "lex-bench")) break :blk .lex_bench;
        if (build_options.nightly and std.mem.eql(u8, first, "ast-roundtrip")) break :blk .ast_roundtrip;
        if (build_options.nightly and std.mem.eql(u8, first, "ast-unflat-test")) break :blk .ast_unflat_test;
        if (build_options.nightly and std.mem.eql(u8, first, "parse-nox")) break :blk .parse_nox;
        if (build_options.nightly and std.mem.eql(u8, first, "parse-bench")) break :blk .parse_bench;
        if (build_options.nightly and std.mem.eql(u8, first, "fmt-bench")) break :blk .fmt_bench;
        if (build_options.nightly and std.mem.eql(u8, first, "selfhost-contract")) break :blk .selfhost_contract;
        if (build_options.nightly and std.mem.eql(u8, first, "types-diff")) break :blk .types_diff;
        if (build_options.nightly and std.mem.eql(u8, first, "types-bench")) break :blk .types_bench;
        if (build_options.nightly and std.mem.eql(u8, first, "ck-diff")) break :blk .ck_diff;
        if (build_options.nightly and std.mem.eql(u8, first, "cg-diff")) break :blk .cg_diff;
        if (std.mem.eql(u8, first, "tokens")) break :blk .tokens_cmd;
        if (std.mem.eql(u8, first, "ast")) break :blk .ast_cmd;
        if (std.mem.eql(u8, first, "expand")) break :blk .expand;
        if (std.mem.eql(u8, first, "explain")) break :blk .explain;
        if (std.mem.eql(u8, first, "bindgen")) break :blk .bindgen;
        // `-v`/`--dump` ZATEN `build`in AYRINTILI-döküm bayrağı olduğundan
        // (bkz. modül üstü not), sürüm İÇİN `-V` (büyük harf, `-v` İLE
        // ÇAKIŞMAZ) VE `--version`/`version` KULLANILIR — `rustc`/`go`/`node`
        // İLE TUTARLI bir dizi eşanlamlı.
        if (std.mem.eql(u8, first, "version") or std.mem.eql(u8, first, "--version") or std.mem.eql(u8, first, "-V")) break :blk .version;
        if (std.mem.eql(u8, first, "help") or std.mem.eql(u8, first, "--help") or std.mem.eql(u8, first, "-h")) break :blk .help;
        if (std.mem.eql(u8, first, "upgrade")) break :blk .upgrade;
        if (std.mem.eql(u8, first, "install")) break :blk .install;
        if (std.mem.eql(u8, first, "uninstall")) break :blk .uninstall;
        if (std.mem.eql(u8, first, "list")) break :blk .list_installed;
        if (std.mem.eql(u8, first, "refresh")) break :blk .refresh;
        if (std.mem.eql(u8, first, "cache")) break :blk .cache;
        break :blk .legacy;
    };
    const rest: []const []const u8 = if (sub == .legacy or all_args.items.len == 0) all_args.items else all_args.items[1..];

    // 2.2 limitasyon turu (VAULT 3.1): `noxc publish --help` `--help`i `<repo>` sanıp kayıt defterine "--help" adlı bir gönderi yapıyordu (halka açık dizinde `repo: "--help"` kayıtları var). Yan etkili ya da
    // konumsal depo/paket argümanı alan alt komutlarda ilk argüman `--help`/`-h` ise yardım ekranı basılır ve hiçbir şey yapılmaz.
    const helpable = switch (sub) {
        .publish, .add, .delete, .install, .uninstall, .login, .sign, .refresh, .cache, .search, .sbom => true,
        else => false,
    };
    if (helpable and rest.len > 0 and (std.mem.eql(u8, rest[0], "--help") or std.mem.eql(u8, rest[0], "-h"))) {
        printHelp(is_tr);
        return;
    }

    switch (sub) {
        .build => try cmdBuild(gpa, io, a, rest, "usage: noxc build [--dump|-v] [-o <output>] <file.nox>\n", nox_home, resource_dirs, fetch_policy),
        .legacy => try cmdBuild(gpa, io, a, rest, "usage: noxc [--dump|-v] <file.nox>  (for commands: noxc --help)\n", nox_home, resource_dirs, fetch_policy),
        .help => printHelp(is_tr),
        .sbom => try cmdSbom(io, a, rest, nox_home),
        .sign => try cmdSign(io, a, rest, nox_home, registry_policy, fetch_policy),
        .run => try cmdRun(gpa, io, a, rest, nox_home, resource_dirs, fetch_policy, run_limits),
        .test_cmd => try cmdTest(gpa, io, a, rest, nox_home, resource_dirs, fetch_policy, run_limits),
        .fmt => try cmdFmt(gpa, io, a, rest),
        .search => try cmdSearch(io, a, rest, registry_policy, fetch_policy),
        .add => try cmdAdd(io, a, rest, registry_policy, fetch_policy),
        .delete => try cmdDelete(io, a, rest),
        .publish => try cmdPublish(io, a, rest, nox_home, registry_policy, fetch_policy),
        .login => try cmdLogin(io, a, rest, nox_home, registry_policy, fetch_policy),
        .logout => try cmdLogout(io, a, nox_home, registry_policy, fetch_policy),
        .whoami => try cmdWhoami(io, a, nox_home, registry_policy, fetch_policy),
        .version => try cmdVersion(io, rest),
        .fetch => try cmdFetch(io, a, rest, nox_home, fetch_policy),
        .update => try cmdUpdate(io, a, rest, nox_home, fetch_policy),
        .init => try cmdInit(io, a, rest),
        .check => try cmdCheck(gpa, io, a, rest, nox_home, resource_dirs, fetch_policy),
        .expand => try cmdExpand(gpa, io, a, rest, nox_home, resource_dirs, fetch_policy),
        .explain => try cmdExplain(gpa, io, a, rest, nox_home, resource_dirs, fetch_policy),
        .bindgen => {
            const code = try bindgen.runCli(gpa, io, a, rest);
            if (code != 0) std.process.exit(code);
        },
        .upgrade => try cmdUpgrade(a, io, rest, resource_dir_override, upgrade_policy, fetch_policy, nox_home),
        .install => try cmdInstall(gpa, io, a, rest, nox_home, resource_dirs, registry_policy, fetch_policy, init.environ_map),
        .uninstall => try cmdUninstall(io, a, rest, nox_home),
        .list_installed => try cmdListInstalled(io, a, nox_home),
        .refresh => try cmdRefresh(gpa, io, a, rest, nox_home, resource_dirs, fetch_policy, init.environ_map),
        .cache => try cmdCache(io, a, rest, nox_home, run_limits),
        .selfhost_info => try cmdSelfhostInfo(io, a, rest),
        .lex_bench => try cmdLexBench(io, a, rest),
        .ast_roundtrip => try cmdAstRoundtrip(gpa, io, a, rest),
        .ast_unflat_test => try cmdAstUnflatTest(gpa, io, rest),
        .parse_nox => try cmdParseNox(gpa, io, a, rest),
        .parse_bench => try cmdParseBench(io, a, rest),
        .fmt_bench => try cmdFmtBench(io, a, rest),
        .selfhost_contract => try cmdSelfhostContract(io, gpa, a),
        .types_diff => try cmdTypesDiff(io, gpa, rest),
        .types_bench => try cmdTypesBench(io, rest),
        .ck_diff => try cmdCkDiff(io, gpa, a, rest, nox_home, resource_dirs, fetch_policy),
        .cg_diff => try cmdCgDiff(io, gpa, rest, nox_home, resource_dirs, fetch_policy),
        .tokens_cmd => try cmdTokens(gpa, io, a, rest),
        .ast_cmd => try cmdAst(gpa, io, a, rest, nox_home, resource_dirs, fetch_policy),
    }
}

/// Lexer çıktısının Nox/Zig ortak, farksal-test dostu dökümü (noxc-nightly Aşama 0.5). Gizli geliştirici komutu (yardım ekranında yok; `docs/internals/testing.md`).
///   noxc tokens [--json] <dosya>
/// Metin: `SATIR:SÜTUN KIND BAŞ-SON "kaçışlı lexeme"` (bayt aralığı yarı açık); hata: `ERROR HataAdı SATIR:SÜTUN` (çıkış kodu 1, stdout).
fn cmdTokens(gpa: std.mem.Allocator, io: std.Io, a: std.mem.Allocator, rest: []const []const u8) !void {
    var json = false;
    var with_trivia = false;
    var path: ?[]const u8 = null;
    for (rest) |arg| {
        if (std.mem.eql(u8, arg, "--json")) json = true else if (std.mem.eql(u8, arg, "--trivia")) with_trivia = true else path = arg;
    }
    const p = path orelse {
        printErr("usage: noxc tokens [--json] [--trivia] <file.nox>\n", .{});
        std.process.exit(1);
    };
    const source = std.Io.Dir.cwd().readFileAlloc(io, p, gpa, .limited(64 * 1024 * 1024)) catch {
        printErr("tokens: cannot read {s}\n", .{p});
        std.process.exit(1);
    };
    defer gpa.free(source);
    var stdout_buf: [1 << 16]u8 = undefined;
    var sw = std.Io.File.stdout().writer(io, &stdout_buf);
    const w = &sw.interface;
    var lexed_tokens: ?[]lexer.Token = null;
    var lexed_err: ?lexer.LexError = null;
    var lexed_span: lexer.Span = .{};
    var lexed_trivia: []const lexer.Trivia = &.{};
    // `--frontend nox` (nightly'de varsayılan) ya da zig: seçim `lexer.hook` ile yapılır, çağıran kod aynıdır.
    if (with_trivia) {
        if (lexer.tokenizeWithTrivia(a, source)) |r| {
            lexed_tokens = r.tokens;
            lexed_trivia = r.trivia;
        } else |e| {
            lexed_err = e;
            const l = lexer.tokenizeCapturingSpan(a, source);
            lexed_span = l.err_span;
        }
    } else {
        const l = lexer.tokenizeCapturingSpan(a, source);
        lexed_tokens = l.tokens;
        lexed_err = l.err;
        lexed_span = l.err_span;
    }
    if (lexed_tokens) |tokens| {
        if (json) try w.writeAll("{\"tokens\":[");
        for (tokens, 0..) |t, i| {
            if (json) {
                if (i != 0) try w.writeByte(',');
                try w.print("{{\"kind\":\"{s}\",\"lexeme\":", .{@tagName(t.kind)});
                try writeEscaped(w, t.lexeme);
                try w.print(",\"line\":{d},\"col\":{d},\"start\":{d},\"end\":{d}}}", .{ t.line, t.col, t.start_byte, t.end_byte });
            } else {
                try w.print("{d}:{d} {s} {d}-{d} ", .{ t.line, t.col, @tagName(t.kind), t.start_byte, t.end_byte });
                try writeEscaped(w, t.lexeme);
                try w.writeByte('\n');
            }
        }
        if (json) try w.writeAll("]");
        if (with_trivia) {
            if (json) try w.writeAll(",\"trivia\":[");
            for (lexed_trivia, 0..) |tv, i| {
                const is_comment = tv.kind == .comment;
                if (json) {
                    if (i != 0) try w.writeByte(',');
                    try w.print("{{\"kind\":\"{s}\",\"line\":{d},\"trailing\":{s},\"text\":", .{ if (is_comment) "comment" else "blank_line", tv.line, if (tv.trailing) "true" else "false" });
                    try writeEscaped(w, tv.text);
                    try w.writeByte('}');
                } else {
                    try w.print("TRIVIA {s} line {d} trailing {s} ", .{ if (is_comment) "comment" else "blank_line", tv.line, if (tv.trailing) "true" else "false" });
                    try writeEscaped(w, tv.text);
                    try w.writeByte('\n');
                }
            }
            if (json) try w.writeByte(']');
        }
        if (json) try w.writeAll("}\n");
        try w.flush();
        return;
    }
    const err = lexed_err.?;
    if (err == error.OutOfMemory) return error.OutOfMemory;
    // `--trivia` kipinde Zig API'si (`tokenizeWithTrivia`) hata konumu vermez (formatter da yalnızca hata adını basar): konum yazılmaz, iki taraf aynı biçimde karşılaştırılır.
    if (json) {
        if (with_trivia) try w.print("{{\"error\":\"{s}\"}}\n", .{@errorName(err)}) else try w.print("{{\"error\":\"{s}\",\"line\":{d},\"col\":{d},\"start\":{d},\"end\":{d}}}\n", .{ @errorName(err), lexed_span.start_line, lexed_span.start_col, lexed_span.start_byte, lexed_span.end_byte });
    } else {
        if (with_trivia) try w.print("ERROR {s}\n", .{@errorName(err)}) else try w.print("ERROR {s} {d}:{d} {d}-{d}\n", .{ @errorName(err), lexed_span.start_line, lexed_span.start_col, lexed_span.start_byte, lexed_span.end_byte });
    }
    try w.flush();
    std.process.exit(1);
}

/// `"..."` biçiminde, JSON ve metin dökümünde ORTAK kaçışlama (yalnızca `"`, `\\`, `\n`, `\r`, `\t` ve <0x20/0x7f baytları `\u00XX`; diğer baytlar olduğu gibi).
fn writeEscaped(w: *std.Io.Writer, s: []const u8) !void {
    try w.writeByte('"');
    for (s) |c| switch (c) {
        '"' => try w.writeAll("\\\""),
        '\\' => try w.writeAll("\\\\"),
        '\n' => try w.writeAll("\\n"),
        '\r' => try w.writeAll("\\r"),
        '\t' => try w.writeAll("\\t"),
        0...8, 11, 12, 14...31, 127 => try w.print("\\u00{x:0>2}", .{c}),
        else => try w.writeByte(c),
    };
    try w.writeByte('"');
}

/// `noxc ast [--full] <dosya>`: yalnızca ayrıştırır (tip denetimi yok) ve AST dökümünü stdout'a yazar. Varsayılan: `build --dump`un AST bölümüyle aynı özet biçim; `--full`: AST'nin HER alanını
/// (yüzey-koruma bayrakları, `*Origin` yapıları, span'ler, ifade span'leri) kayıpsız döken kanonik biçim (`parser/ast_dump_full.zig`; noxc-nightly Aşama 2'nin oracle'ı).
fn cmdAst(gpa: std.mem.Allocator, io: std.Io, a: std.mem.Allocator, rest: []const []const u8, nox_home: []const u8, resource_dirs: project.ResourceDirs, fetch_policy: fetch.FetchPolicy) !void {
    var full = false;
    var schema = false;
    var resolved = false;
    var path: ?[]const u8 = null;
    for (rest) |arg| {
        if (std.mem.eql(u8, arg, "--full")) full = true else if (std.mem.eql(u8, arg, "--schema")) schema = true else if (std.mem.eql(u8, arg, "--resolved")) resolved = true else path = arg;
    }
    if (schema) {
        // `noxc ast --schema`: ast.zig'nin şeması (gen_selfhost_ast.py girdisi); dosya argümanı gerekmez.
        var sbuf: [1 << 14]u8 = undefined;
        var sw = std.Io.File.stdout().writer(io, &sbuf);
        try ast_schema.dumpSchema(&sw.interface);
        try sw.interface.flush();
        return;
    }
    const p = path orelse {
        printErr("usage: noxc ast [--full] [--resolved] <file.nox>\n", .{});
        std.process.exit(1);
    };
    const source = std.Io.Dir.cwd().readFileAlloc(io, p, gpa, .limited(64 * 1024 * 1024)) catch {
        printErr("ast: cannot read {s}\n", .{p});
        std.process.exit(1);
    };
    defer gpa.free(source);
    const user_module = try parseUserSource(a, source, p);
    // Selfhost Aşama 5.1a: `--resolved` içe aktarmaları `check`/`build` ile AYNI yoldan (`resolveImportsForBuild`: core.nox + modüller + yeniden adlandırma) birleştirip
    // birleşik modülü döker; `noxc-nox`un Nox modül yükleyicisinin parite referansıdır (`scripts/loader_diff.py`).
    const module = if (resolved) resolveImportsForBuild(io, a, user_module, p, nox_home, resource_dirs, fetch_policy) catch |e| switch (e) {
        error.BuildFailed => std.process.exit(1),
        else => return e,
    } else user_module;
    var stdout_buf: [1 << 16]u8 = undefined;
    var sw = std.Io.File.stdout().writer(io, &stdout_buf);
    if (full) try ast_dump_full.dumpModuleFull(&sw.interface, module) else try ast_dump.dumpModule(&sw.interface, module);
    try sw.interface.flush();
}

/// `noxc-nightly ast-roundtrip <dosya>` (Aşama 2.B): Zig parser AST'si → düz-dizi kodlama → Nox AST yazıcısı (`selfhost/ast_schema.nox`); çıktı `noxc ast --full` ile BİREBİR aynı olmalıdır.
fn cmdAstRoundtrip(gpa: std.mem.Allocator, io: std.Io, a: std.mem.Allocator, rest: []const []const u8) !void {
    if (comptime !build_options.nightly) unreachable;
    const glue = @import("selfhost_glue.zig");
    const flat_mod = @import("parser/ast_flat.zig");
    if (rest.len == 0) {
        printErr("usage: noxc-nightly ast-roundtrip <file.nox>\n", .{});
        std.process.exit(1);
    }
    const source = std.Io.Dir.cwd().readFileAlloc(io, rest[0], gpa, .limited(64 * 1024 * 1024)) catch {
        printErr("ast-roundtrip: cannot read {s}\n", .{rest[0]});
        std.process.exit(1);
    };
    defer gpa.free(source);
    const module = try parseUserSource(a, source, rest[0]);
    const flat = try flat_mod.encodeModule(a, module, source);
    const nrt: *glue.Runtime = @ptrCast(@alignCast(g_nightly_rt.?));
    const out = try nrt.astRoundtripDump(a, flat, source);
    var stdout_buf: [1 << 16]u8 = undefined;
    var sw = std.Io.File.stdout().writer(io, &stdout_buf);
    try sw.interface.writeAll(out);
    try sw.interface.flush();
}

/// `noxc-nightly ast-unflat-test <dosya...>` (Aşama 3.14): Zig `ast_flat.encodeModule` -> `ast_unflat.decodeModule` -> `ast_dump.dumpModule` bayt-bayt eşitlik testi.
fn cmdAstUnflatTest(gpa: std.mem.Allocator, io: std.Io, rest: []const []const u8) !void {
    if (comptime !build_options.nightly) unreachable;
    const flat_mod = @import("parser/ast_flat.zig");
    const unflat_mod = @import("parser/ast_unflat.zig");
    if (rest.len == 0) {
        printErr("usage: noxc-nightly ast-unflat-test <file.nox...>\n", .{});
        std.process.exit(1);
    }
    var ok_cnt: usize = 0;
    var skip_cnt: usize = 0;
    for (rest) |path| {
        var arena = std.heap.ArenaAllocator.init(gpa);
        defer arena.deinit();
        const aa = arena.allocator();
        const source = std.Io.Dir.cwd().readFileAlloc(io, path, aa, .limited(64 * 1024 * 1024)) catch {
            skip_cnt += 1;
            continue;
        };
        const module = parseUserSource(aa, source, path) catch {
            skip_cnt += 1;
            continue;
        };
        const flat = try flat_mod.encodeModule(aa, module, source);
        var expr_spans: std.AutoHashMapUnmanaged(usize, @import("span.zig").Span) = .empty;
        var defer_in: std.AutoHashMapUnmanaged(i64, []const u8) = .empty;
        var defer_out: std.AutoHashMapUnmanaged(usize, []const u8) = .empty;
        const dec_res = try unflat_mod.decodeModule(aa, flat.n.items, flat.l.items, flat.sb.items, flat.sp.items, source, flat.body_start, flat.body_len, flat.exp_start, flat.exp_len, &expr_spans, &defer_in, &defer_out);
        var w1: std.Io.Writer.Allocating = .init(aa);
        try ast_dump.dumpModule(&w1.writer, module);
        var w2: std.Io.Writer.Allocating = .init(aa);
        try ast_dump.dumpModule(&w2.writer, dec_res.module);
        if (!std.mem.eql(u8, w1.written(), w2.written())) {
            printErr("ast-unflat-test: MISMATCH in {s}\n", .{path});
            std.process.exit(1);
        }
        ok_cnt += 1;
    }
    var stdout_buf: [256]u8 = undefined;
    var sw = std.Io.File.stdout().writer(io, &stdout_buf);
    try sw.interface.print("ast-unflat-test: OK files={d} skipped={d}\n", .{ ok_cnt, skip_cnt });
    try sw.interface.flush();
}

/// `noxc-nightly parse-nox <dosya>` (Aşama 2.C): Nox parser'ı (`selfhost/parser.nox`) kaynağı ayrıştırır, düz-dizi AST'yi Nox yazıcısıyla `noxc ast --full` biçiminde basar; hatada çıkış kodu 1 (tanılama stderr'e). Gizli; yalnızca nightly.
fn cmdParseNox(gpa: std.mem.Allocator, io: std.Io, a: std.mem.Allocator, rest: []const []const u8) !void {
    if (comptime !build_options.nightly) unreachable;
    const glue = @import("selfhost_glue.zig");
    if (rest.len == 0) {
        printErr("usage: noxc-nightly parse-nox <file.nox>\n", .{});
        std.process.exit(1);
    }
    const source = std.Io.Dir.cwd().readFileAlloc(io, rest[0], gpa, .limited(64 * 1024 * 1024)) catch {
        printErr("parse-nox: cannot read {s}\n", .{rest[0]});
        std.process.exit(1);
    };
    defer gpa.free(source);
    const nrt: *glue.Runtime = @ptrCast(@alignCast(g_nightly_rt.?));
    var code: i64 = 0;
    const out = nrt.parseDump(a, source, &code) catch {
        try nrt.reportParseError(a, @import("report_sink.zig").stderr, source, rest[0], code);
        std.process.exit(1);
    };
    var stdout_buf: [1 << 16]u8 = undefined;
    var sw = std.Io.File.stdout().writer(io, &stdout_buf);
    try sw.interface.writeAll(out);
    try sw.interface.flush();
}

/// R1-P1.14: bench kapısı. Debug derleyici/çalışma zamanı ile performans ölçümü REDDEDİLİR (`--allow-debug` yalnızca tanı içindir), boş/anlamsız girdi kapıdan geçmez ve her rapor
/// başlığı kip/hedef/sürüm/commit içerir. `reps == 0` ya da `src` boşsa çıkış kodu 1.
fn benchGate(kind: []const u8, src_len: usize, reps: usize, allow_debug: bool) void {
    if (comptime !build_options.nightly) unreachable;
    printErr("[{s}] kip: derleyici={s} calisma-zamani={s} hedef={s}-{s} surum={s} commit={s}\n", .{ kind, @tagName(builtin.mode), build_options.optimize, @tagName(builtin.cpu.arch), @tagName(builtin.os.tag), build_options.version, build_options.commit });
    const debug = builtin.mode == .Debug or std.mem.eql(u8, build_options.optimize, "Debug");
    if (debug and !allow_debug) {
        printErr("{s}: Debug kipinde performans olculmez (derleyici={s}, calisma-zamani={s}); `zig build nightly -Doptimize=ReleaseFast` kullanin ya da yalnizca tani icin --allow-debug verin\n", .{ kind, @tagName(builtin.mode), build_options.optimize });
        std.process.exit(1);
    }
    if (src_len == 0 or reps == 0) {
        printErr("{s}: bos girdi ya da 0 tekrar anlamsiz sonuc uretir (kaynak={d} B, tekrar={d})\n", .{ kind, src_len, reps });
        std.process.exit(1);
    }
}

/// R1-P1.14: sonuç doğrulaması — sıfır süre/bellek ya da Zig tarafının ölçülmemesi anlamsızdır (kapıdan geçmez).
fn benchSane(kind: []const u8, best_zig: u64, best_nox: u64, zig_mem: usize, nox_mem: i64) void {
    if (best_zig == 0 or best_nox == 0 or best_nox == std.math.maxInt(u64) or zig_mem == 0 or nox_mem <= 0) {
        printErr("{s}: anlamsiz olcum (zig={d} ns/{d} B, nox={d} ns/{d} B); sonuc reddedildi\n", .{ kind, best_zig, zig_mem, best_nox, nox_mem });
        std.process.exit(1);
    }
}

/// `noxc-nightly types-diff [adet=2000] [tohum=1]` (Aşama 3.1): Zig `types.zig` ↔ Nox `selfhost/types.nox` farksal denetimi (bkz. `selfhost_types_diff.zig`). Başarıda `types-diff: OK ...`, farkta çıkış kodu 1. Gizli; yalnızca nightly.
fn cmdTypesDiff(io: std.Io, gpa: std.mem.Allocator, rest: []const []const u8) !void {
    if (comptime !build_options.nightly) unreachable;
    const glue = @import("selfhost_glue.zig");
    const count: usize = if (rest.len > 0) std.fmt.parseInt(usize, rest[0], 10) catch 2000 else 2000;
    const seed: u64 = if (rest.len > 1) std.fmt.parseInt(u64, rest[1], 10) catch 1 else 1;
    const nrt: *glue.Runtime = @ptrCast(@alignCast(g_nightly_rt.?));
    const res = @import("selfhost_types_diff.zig").run(gpa, nrt.*, seed, count) catch std.process.exit(1);
    var stdout_buf: [512]u8 = undefined;
    var sw = std.Io.File.stdout().writer(io, &stdout_buf);
    try sw.interface.print("types-diff: OK seed={d} types={d} distinct={d} pairs={d} assignable_true={d} nox_bytes={d}\n", .{ seed, res.types_built, res.distinct, res.pairs, res.assign_true, res.nox_bytes });
    try sw.interface.flush();
}

/// `noxc-nightly ck-diff scope [ops=20000] [tohum=1]` | `ck-diff assign <dosya...>` (Aşama 3.2+): Zig `typecheck/checker.zig` ↔ Nox `selfhost/typecheck.nox` farksal denetimi (bkz. `selfhost_ck_diff.zig`). Başarıda `ck-diff: OK ...`, farkta çıkış kodu 1. Gizli; yalnızca nightly.
fn cmdCkDiff(io: std.Io, gpa: std.mem.Allocator, a: std.mem.Allocator, rest: []const []const u8, nox_home: []const u8, resource_dirs: project.ResourceDirs, fetch_policy: fetch.FetchPolicy) !void {
    if (comptime !build_options.nightly) unreachable;
    const glue = @import("selfhost_glue.zig");
    const cd = @import("selfhost_ck_diff.zig");
    if (rest.len == 0) {
        printErr("usage: noxc-nightly ck-diff scope [ops] [seed] | ck-diff assign <file.nox...>\n", .{});
        std.process.exit(1);
    }
    const nrt: *glue.Runtime = @ptrCast(@alignCast(g_nightly_rt.?));
    var stdout_buf: [512]u8 = undefined;
    var sw = std.Io.File.stdout().writer(io, &stdout_buf);
    if (std.mem.eql(u8, rest[0], "scope")) {
        const ops: usize = if (rest.len > 1) std.fmt.parseInt(usize, rest[1], 10) catch 20000 else 20000;
        const seed: u64 = if (rest.len > 2) std.fmt.parseInt(u64, rest[2], 10) catch 1 else 1;
        const res = cd.runScope(gpa, nrt.*, seed, ops) catch std.process.exit(1);
        try sw.interface.print("ck-diff: OK scope seed={d} ops={d} scopes={d} captures={d} redecl_rejected={d}\n", .{ seed, res.ops, res.scopes, res.captures, res.redecl_rejected });
    } else if (std.mem.eql(u8, rest[0], "bench")) {
        // ck-diff bench [ns=64] [nn=2000] [m=2000000] [tekrar=5] [--max-ratio=x] [--allow-debug]
        var ns: usize = 64;
        var nn: usize = 2000;
        var m: usize = 2_000_000;
        var reps: usize = 5;
        var max_ratio: f64 = 0;
        var allow_debug = false;
        var pos: usize = 0;
        for (rest[1..]) |arg| {
            if (std.mem.eql(u8, arg, "--allow-debug")) {
                allow_debug = true;
            } else if (std.mem.startsWith(u8, arg, "--max-ratio=")) {
                max_ratio = std.fmt.parseFloat(f64, arg["--max-ratio=".len..]) catch 0;
            } else {
                const v = std.fmt.parseInt(usize, arg, 10) catch 0;
                switch (pos) {
                    0 => ns = v,
                    1 => nn = v,
                    2 => m = v,
                    else => reps = v,
                }
                pos += 1;
            }
        }
        benchGate("ck-bench", ns, reps, allow_debug);
        const nowNs = struct {
            fn f() u64 {
                var ts: std.c.timespec = undefined;
                _ = std.c.clock_gettime(.MONOTONIC, &ts);
                return @as(u64, @intCast(ts.sec)) * 1_000_000_000 + @as(u64, @intCast(ts.nsec));
            }
        }.f;
        var best_zig: u64 = std.math.maxInt(u64);
        var best_nox: u64 = std.math.maxInt(u64);
        var zig_mem: usize = 0;
        for (0..reps) |_| {
            var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
            defer arena.deinit();
            const names = try arena.allocator().alloc([]const u8, nn);
            for (names, 0..) |*nm, i| nm.* = try std.fmt.allocPrint(arena.allocator(), "name_{d}", .{i});
            var t = nowNs();
            const zsum = cd.benchZig(arena.allocator(), names, 12345, ns, m) catch std.process.exit(1);
            best_zig = @min(best_zig, nowNs() - t);
            zig_mem = arena.queryCapacity();
            t = nowNs();
            const nsum = nrt.check().bench(12345, @intCast(ns), @intCast(nn), @intCast(m));
            best_nox = @min(best_nox, nowNs() - t);
            if (nsum != zsum) {
                printErr("ck-bench: saglama toplami farki zig={d} nox={d}\n", .{ zsum, nsum });
                std.process.exit(1);
            }
        }
        const ratio = @as(f64, @floatFromInt(best_nox)) / @as(f64, @floatFromInt(@max(best_zig, 1)));
        try sw.interface.print("kapsam {d}, ad {d}, islem {d}\nzig Scope (StringHashMap) {d:>8} us, {d} B arena-ayrilmis\nnox SymbolId tablolari      {d:>8} us ({d:.2}x)\n", .{ ns, nn, m, best_zig / 1000, zig_mem, best_nox / 1000, ratio });
        try sw.interface.flush();
        if (max_ratio > 0 and ratio > max_ratio) {
            printErr("ck-bench: Nox over budget (time {d:.2}x)\n", .{ratio});
            std.process.exit(1);
        }
        return;
    } else if (std.mem.eql(u8, rest[0], "check")) {
        // `--why-deep`: yalnızca Nox (Zig karşılaştırması YOK); import satırları boşaltılır → import kapısının ARKASINDAki gerçek kapsam dışı nedenler sayılır.
        // Hedef yapılandırma bayrakları (`--profile`/`--mobile`/`--wasm`/`--backend`/`--deny`, bkz. `cd.TargetCfg`) alt komuttan hemen sonra gelir.
        var ci: usize = 1;
        var why_arena = std.heap.ArenaAllocator.init(gpa);
        defer why_arena.deinit();
        const tcfg = cd.parseTargetCfg(why_arena.allocator(), rest, &ci) catch std.process.exit(1);
        const want_deep = rest.len > ci and std.mem.eql(u8, rest[ci], "--why-deep");
        const want_why = want_deep or (rest.len > ci and std.mem.eql(u8, rest[ci], "--why"));
        if (want_why) ci += 1;
        var why: std.StringHashMapUnmanaged(usize) = .{};
        const res = (if (want_deep)
            cd.runWhyDeep(why_arena.allocator(), io, nrt.*, rest[ci..], &why)
        else
            cd.runCheck(why_arena.allocator(), io, nrt.*, rest[ci..], false, if (want_why) &why else null, tcfg)) catch std.process.exit(1);
        try sw.interface.print("ck-diff: OK check files={d} unsupported={d} accepted={d} rejected={d} diagnostics={d} skipped_parse={d}\n", .{ res.files, res.unsupported, res.accepted, res.rejected, res.diags, res.skipped_parse });
        if (want_why) {
            const Item = struct { k: []const u8, n: usize };
            var items: std.ArrayListUnmanaged(Item) = .empty;
            var it = why.iterator();
            while (it.next()) |e| try items.append(why_arena.allocator(), .{ .k = e.key_ptr.*, .n = e.value_ptr.* });
            std.mem.sort(Item, items.items, {}, struct {
                fn lt(_: void, x: Item, y: Item) bool {
                    return x.n > y.n;
                }
            }.lt);
            for (items.items[0..@min(items.items.len, 25)]) |e| try sw.interface.print("  {d:>6}  {s}\n", .{ e.n, e.k });
        }
    } else if (std.mem.eql(u8, rest[0], "checkm")) {
        // ck-diff checkm [--why] <dosya...>: `noxc check` ile AYNI yükleme (import çözümü + prelude) → birleşik modül → Nox ↔ Zig farksalı.
        var ci: usize = 1;
        var why_arena = std.heap.ArenaAllocator.init(gpa);
        defer why_arena.deinit();
        const tcfg = cd.parseTargetCfg(why_arena.allocator(), rest, &ci) catch std.process.exit(1);
        const want_why = rest.len > ci and std.mem.eql(u8, rest[ci], "--why");
        if (want_why) ci += 1;
        // `--keep-going`: uyuşmazlıkta durmaz; her farkı basar, sonunda `mismatch=N` ve N>0 ise çıkış 1 (yapılandırma taramaları için).
        const keep_going = rest.len > ci and std.mem.eql(u8, rest[ci], "--keep-going");
        if (keep_going) ci += 1;
        var mismatches: usize = 0;
        var why: std.StringHashMapUnmanaged(usize) = .{};
        var res: cd.CheckResult = .{ .files = 0, .skipped_parse = 0, .unsupported = 0, .accepted = 0, .rejected = 0, .diags = 0 };
        for (rest[ci..]) |path| {
            var arena = std.heap.ArenaAllocator.init(gpa);
            defer arena.deinit();
            const aa = arena.allocator();
            const source = std.Io.Dir.cwd().readFileAlloc(io, path, aa, .limited(1024 * 1024)) catch {
                res.skipped_parse += 1;
                continue;
            };
            const user_module = parseUserSource(aa, source, path) catch {
                res.skipped_parse += 1;
                continue;
            };
            const module = resolveImportsForBuild(io, aa, user_module, path, nox_home, resource_dirs, fetch_policy) catch {
                res.skipped_parse += 1;
                continue;
            };
            const flat = @import("parser/ast_flat.zig").encodeModule(aa, module, source) catch {
                res.skipped_parse += 1;
                continue;
            };
            cd.checkLoaded(why_arena.allocator(), aa, nrt.*, module, flat, source, path, &res, if (want_why) &why else null, tcfg) catch |e| {
                if (!keep_going or e != error.Mismatch) std.process.exit(1);
                mismatches += 1;
            };
        }
        _ = a;
        if (keep_going) {
            try sw.interface.print("ck-diff: checkm mismatch={d}\n", .{mismatches});
            if (mismatches > 0) {
                try sw.interface.flush();
                std.process.exit(1);
            }
        }
        try sw.interface.print("ck-diff: OK checkm files={d} unsupported={d} accepted={d} rejected={d} diagnostics={d} skipped={d}\n", .{ res.files, res.unsupported, res.accepted, res.rejected, res.diags, res.skipped_parse });
        if (want_why) {
            const Item = struct { k: []const u8, n: usize };
            var items: std.ArrayListUnmanaged(Item) = .empty;
            var it = why.iterator();
            while (it.next()) |e| try items.append(why_arena.allocator(), .{ .k = e.key_ptr.*, .n = e.value_ptr.* });
            std.mem.sort(Item, items.items, {}, struct {
                fn lt(_: void, x: Item, y: Item) bool {
                    return x.n > y.n;
                }
            }.lt);
            for (items.items[0..@min(items.items.len, 25)]) |e| try sw.interface.print("  {d:>6}  {s}\n", .{ e.n, e.k });
        }
    } else if (std.mem.eql(u8, rest[0], "assign")) {
        const res = cd.runAssign(gpa, io, nrt.*, rest[1..]) catch std.process.exit(1);
        try sw.interface.print("ck-diff: OK assign files={d} skipped={d} names={d} assigned={d}\n", .{ res.files, res.skipped, res.names, res.assigned });
    } else if (std.mem.eql(u8, rest[0], "ir")) {
        const bridge = @import("selfhost_ck_bridge.zig");
        const flat_mod = @import("parser/ast_flat.zig");
        var backend: codegen.Backend = .qbe;
        var summary = false;
        var list = false;
        var limit: usize = std.math.maxInt(usize);
        // v2.2.114: `--dump-dir D`: fark olan her dosya için `D/<ad>.zig.ir` ve `D/<ad>.nox.ir` yazılır (tam IR ile hata ayıklama).
        var dump_dir: ?[]const u8 = null;
        // v2.2.137: `-g`: iki taraf da `dbgloc` ile üretilir — denetleyicinin (sentetik dahil) HER deyim satırı karşılaştırılır.
        var debug = false;
        var files_start: usize = 1;
        while (files_start < rest.len) {
            const arg = rest[files_start];
            if (std.mem.eql(u8, arg, "--dump-dir") and files_start + 1 < rest.len) {
                dump_dir = rest[files_start + 1];
                files_start += 2;
            } else if (std.mem.eql(u8, arg, "-g")) {
                debug = true;
                files_start += 1;
            } else if (std.mem.eql(u8, arg, "--summary")) {
                summary = true;
                files_start += 1;
            } else if (std.mem.eql(u8, arg, "--list")) {
                list = true;
                files_start += 1;
            } else if (std.mem.eql(u8, arg, "--backend") and files_start + 1 < rest.len) {
                backend = if (std.mem.eql(u8, rest[files_start + 1], "llvm")) .llvm else .qbe;
                files_start += 2;
            } else if (std.mem.eql(u8, arg, "--limit") and files_start + 1 < rest.len) {
                limit = std.fmt.parseInt(usize, rest[files_start + 1], 10) catch std.math.maxInt(usize);
                files_start += 2;
            } else break;
        }
        var total: usize = 0;
        var matched: usize = 0;
        var diff_ir: usize = 0;
        var nox_err: usize = 0;
        var zig_err: usize = 0;
        var skipped: usize = 0;
        for (rest[files_start..]) |path| {
            if (total >= limit) break;
            var arena = std.heap.ArenaAllocator.init(gpa);
            defer arena.deinit();
            const aa = arena.allocator();
            const source = std.Io.Dir.cwd().readFileAlloc(io, path, aa, .limited(1024 * 1024)) catch {
                skipped += 1;
                continue;
            };
            const user_mod = parseUserSource(aa, source, path) catch {
                skipped += 1;
                continue;
            };
            const zmod = resolveImportsForBuild(io, aa, user_mod, path, nox_home, resource_dirs, fetch_policy) catch {
                skipped += 1;
                continue;
            };
            const flat = try flat_mod.encodeModule(aa, zmod, source);
            total += 1;
            const cfg: frontend.Config = .{ .backend = backend, .profile = .hosted };
            var z_an = frontend.analyze(aa, zmod, cfg, .{}) catch {
                zig_err += 1;
                if (list) try sw.interface.print("ZIG_ERR {s}\n", .{path});
                if (!summary) {
                    printErr("ck-diff ir: {s}: Zig analyze error\n", .{path});
                    std.process.exit(1);
                }
                continue;
            };
            const eopts: frontend.EmitOptions = .{ .debug_source_path = if (debug) path else null };
            const zig_ir = frontend.emit(aa, zmod, &z_an, cfg, eopts, .{}) catch {
                zig_err += 1;
                if (list) try sw.interface.print("ZIG_ERR {s}\n", .{path});
                if (!summary) {
                    printErr("ck-diff ir: {s}: Zig emit error\n", .{path});
                    std.process.exit(1);
                }
                continue;
            };
            const nox_out = bridge.analyzeNox(aa, nrt.*, flat, source, cfg, .{}) catch |err| {
                nox_err += 1;
                if (list) try sw.interface.print("NOX_ANALYZE_ERR {s}: {s}\n", .{ path, @errorName(err) });
                if (!summary) {
                    printErr("ck-diff ir: {s}: Nox bridge analyze error: {s}\n", .{ path, @errorName(err) });
                    std.process.exit(1);
                }
                continue;
            };
            const nox_ir = frontend.emit(aa, nox_out.module, &nox_out.analysis, cfg, eopts, .{}) catch |err| {
                nox_err += 1;
                if (list) try sw.interface.print("NOX_EMIT_ERR {s}: {s}\n", .{ path, @errorName(err) });
                if (!summary) {
                    printErr("ck-diff ir: {s}: Nox bridge emit error: {s}\n", .{ path, @errorName(err) });
                    std.process.exit(1);
                }
                continue;
            };
            if (std.mem.eql(u8, zig_ir, nox_ir)) {
                matched += 1;
            } else {
                diff_ir += 1;
                if (dump_dir) |dd| {
                    const base = std.fs.path.basename(path);
                    const zp = try std.fmt.allocPrint(aa, "{s}/{s}.zig.ir", .{ dd, base });
                    const np = try std.fmt.allocPrint(aa, "{s}/{s}.nox.ir", .{ dd, base });
                    std.Io.Dir.cwd().writeFile(io, .{ .sub_path = zp, .data = zig_ir }) catch {};
                    std.Io.Dir.cwd().writeFile(io, .{ .sub_path = np, .data = nox_ir }) catch {};
                }
                if (!summary or list) {
                    var li: usize = 1;
                    var zit = std.mem.splitScalar(u8, zig_ir, '\n');
                    var nit = std.mem.splitScalar(u8, nox_ir, '\n');
                    while (true) : (li += 1) {
                        const zl = zit.next();
                        const nl = nit.next();
                        if (zl == null and nl == null) break;
                        if (zl == null or nl == null or !std.mem.eql(u8, zl.?, nl.?)) {
                            if (list) {
                                try sw.interface.print("DIFF {s}: line {d} | zig: {s} | nox: {s}\n", .{ path, li, zl orelse "<EOF>", nl orelse "<EOF>" });
                            } else {
                                var fn_hdr: []const u8 = "<top>";
                                var zi2 = std.mem.splitScalar(u8, zig_ir, '\n');
                                var li2: usize = 1;
                                while (zi2.next()) |line2| : (li2 += 1) {
                                    if (li2 > li) break;
                                    if (std.mem.startsWith(u8, line2, "export function") or std.mem.startsWith(u8, line2, "function")) fn_hdr = line2;
                                }
                                printErr("ck-diff ir: {s}: line {d} mismatch (in {s})\n  zig: {s}\n  nox: {s}\n", .{ path, li, fn_hdr, zl orelse "<EOF>", nl orelse "<EOF>" });
                            }
                            break;
                        }
                    }
                    if (!summary) std.process.exit(1);
                }
            }
        }
        try sw.interface.print("ck-diff: ir backend={s} total={d} matched={d} diff_ir={d} nox_err={d} zig_err={d} skipped={d}\n", .{ @tagName(backend), total, matched, diff_ir, nox_err, zig_err, skipped });
        if (diff_ir > 0 or nox_err > 0) {
            try sw.interface.flush();
            if (!summary) std.process.exit(1);
        }
    } else {
        printErr("ck-diff: bilinmeyen alt komut {s}\n", .{rest[0]});
        std.process.exit(1);
    }
    try sw.interface.flush();
}

/// `noxc-nightly cg-diff selftest` | `cg-diff ir|snap|explain|analysis [--backend qbe|llvm] [--per-fn] [--summary] [--list] [--why] [--dump-dir D] [--limit N] [--expect PAT] <dosya...>`
/// (Aşama 4.0, K3/K4/K7): referans hat (Zig checker + Zig codegen; `snap`ta çekili `tests/golden/ir_snapshots/**.ssa`, `explain`de `noxc explain` metni) ↔
/// `--checker nox --codegen nox`. Modül kipi bayt-bayt; `--per-fn` işlev düzeyinde (dize sembolleri içeriğe normalleştirilir, bkz. `selfhost_cg_diff.zig`).
/// Nox üretecinin kapsamadığı modül `unsupported` sayılır (hata değil; `cg_regress.sh` kapanış diliminden sonra hata yapar). Fark ya da Nox iç hatası: çıkış 1.
fn cmdCgDiff(io: std.Io, gpa: std.mem.Allocator, rest: []const []const u8, nox_home: []const u8, resource_dirs: project.ResourceDirs, fetch_policy: fetch.FetchPolicy) !void {
    if (comptime !build_options.nightly) unreachable;
    const glue = @import("selfhost_glue.zig");
    const bridge = @import("selfhost_ck_bridge.zig");
    const cg_bridge = @import("selfhost_cg_bridge.zig");
    const cgd = @import("selfhost_cg_diff.zig");
    const flat_mod = @import("parser/ast_flat.zig");
    const nrt: glue.Runtime = @as(*glue.Runtime, @ptrCast(@alignCast(g_nightly_rt.?))).*;
    var stdout_buf: [4096]u8 = undefined;
    var sw = std.Io.File.stdout().writer(io, &stdout_buf);
    const out = &sw.interface;
    const usage = "usage: noxc-nightly cg-diff selftest | cg-diff ir|snap|explain|analysis [--backend qbe|llvm] [--per-fn] [--summary] [--list] [--why] [--dump-dir D] [--limit N] [--expect PAT]... <file.nox...>\n";
    if (rest.len == 0) {
        printErr(usage, .{});
        std.process.exit(1);
    }
    const sub = rest[0];
    if (std.mem.eql(u8, sub, "selftest")) {
        var arena = std.heap.ArenaAllocator.init(gpa);
        defer arena.deinit();
        cgd.selftest(arena.allocator()) catch |e| {
            printErr("cg-diff selftest: FAILED ({t})\n", .{e});
            std.process.exit(1);
        };
        try out.writeAll("cg-diff: OK selftest\n");
        try out.flush();
        return;
    }
    // 4.1: `cg-diff seam [işlem=4000] [tohum=1]` — aynı tohumlu işlem dizisi Zig `Codegen.qbe*` dikişine ve Nox dikişine (QBE, QBE+M:N, LLVM) uygulanır; metin bayt-bayt aynı olmalı.
    if (std.mem.eql(u8, sub, "seam")) {
        const ops: usize = if (rest.len > 1) std.fmt.parseInt(usize, rest[1], 10) catch 4000 else 4000;
        const seed: i64 = if (rest.len > 2) std.fmt.parseInt(i64, rest[2], 10) catch 1 else 1;
        var arena = std.heap.ArenaAllocator.init(gpa);
        defer arena.deinit();
        const aa = arena.allocator();
        const Run = struct { bk: codegen.Backend, mn: bool };
        const runs = [_]Run{ .{ .bk = .qbe, .mn = false }, .{ .bk = .qbe, .mn = true }, .{ .bk = .llvm, .mn = false } };
        var bytes: usize = 0;
        var unsup: usize = 0;
        for (runs) |r| {
            const z = try cgd.seamZig(aa, r.bk, seed, ops, r.mn);
            const api = nrt.codegen();
            if (api.seam(if (r.bk == .llvm) 1 else 0, seed, @intCast(ops), r.mn) != 0) {
                printErr("cg-diff seam: Nox internal error (backend={t} mn={})\n", .{ r.bk, r.mn });
                std.process.exit(1);
            }
            const n = try api.text(aa, 0);
            if (cgd.compareModule(z, n)) |m| {
                printErr("cg-diff seam: backend={t} mn={} seed={d}: line {d} mismatch\n  zig: {s}\n  nox: {s}\n", .{ r.bk, r.mn, seed, m.line, m.zig, m.nox });
                std.process.exit(1);
            }
            bytes += z.len;
            unsup += std.mem.count(u8, z, "<UNSUP>");
        }
        try out.print("cg-diff: OK seam ops={d} seed={d} runs={d} bytes={d} unsupported_ops={d}\n", .{ ops, seed, runs.len, bytes, unsup });
        try out.flush();
        return;
    }
    const Kind = enum { ir, snap, explain, analysis };
    const kind: Kind = if (std.mem.eql(u8, sub, "ir")) .ir else if (std.mem.eql(u8, sub, "snap")) .snap else if (std.mem.eql(u8, sub, "explain")) .explain else if (std.mem.eql(u8, sub, "analysis")) .analysis else {
        printErr("cg-diff: unknown subcommand '{s}'\n" ++ usage, .{sub});
        std.process.exit(1);
    };
    var backend: codegen.Backend = .qbe;
    var per_fn = false;
    var summary = false;
    var list = false;
    var list_all = false;
    var show_why = false;
    var dump_dir: ?[]const u8 = null;
    var limit: usize = std.math.maxInt(usize);
    // 4.2: `--expect <kalıp>` (tekrarlanabilir; tam ad, `*sonek`, `önek*`) — Zig'de kalıba uyup Nox'un üretmediği işlev/veri `missing` sayılır.
    var expects: std.ArrayListUnmanaged([]const u8) = .empty;
    defer expects.deinit(gpa);
    var missing: usize = 0;
    // Aşama 4.9: kütüphane kipleri (`--lib`: `library_mode`; `--lib-split`: + `lib_split` (`--selfhost-obj`); `--host-abi`: + `host_abi`
    // (`--module-name`, yoksa dosya adı)) — iki üreteç aynı `EmitOptions` ile karşılaştırılır.
    var lib_kind: u8 = 0;
    // 4.10a: `-g` (`dbgfile`/`dbgloc`; yol = dosya yolu).
    var cg_debug = false;
    // 4.10b: `--target <ad>` (barındırılan hedef; LLVM'de `target triple` satırı, denetleyici yapılandırması).
    var cg_target: ?qbe_target.HostedTargetInfo = null;
    // 4.10c: `--freestanding` (profil; QBE, `nox_runtime_init_freestanding`).
    var cg_free = false;
    // 4.12: `--time` — yalnız kod üretimi süreleri (Zig `frontend.emit` / Nox `cg_bridge.emit`; denetim hariç), toplam ms.
    var cg_time = false;
    var t_zig_ns: i96 = 0;
    var t_nox_ns: i96 = 0;
    var cg_module_name: ?[]const u8 = null;
    var fi: usize = 1;
    while (fi < rest.len) {
        const arg = rest[fi];
        if (std.mem.eql(u8, arg, "--backend") and fi + 1 < rest.len) {
            backend = if (std.mem.eql(u8, rest[fi + 1], "llvm")) .llvm else .qbe;
            fi += 2;
        } else if (std.mem.eql(u8, arg, "--lib")) {
            lib_kind = 1;
            fi += 1;
        } else if (std.mem.eql(u8, arg, "--lib-split")) {
            lib_kind = 2;
            fi += 1;
        } else if (std.mem.eql(u8, arg, "--host-abi")) {
            lib_kind = 3;
            fi += 1;
        } else if (std.mem.eql(u8, arg, "-g")) {
            cg_debug = true;
            fi += 1;
        } else if (std.mem.eql(u8, arg, "--time")) {
            cg_time = true;
            fi += 1;
        } else if (std.mem.eql(u8, arg, "--freestanding")) {
            cg_free = true;
            fi += 1;
        } else if (std.mem.eql(u8, arg, "--target") and fi + 1 < rest.len) {
            cg_target = qbe_target.hostedTargetInfo(rest[fi + 1]) orelse {
                printErr("cg-diff: unknown hosted target '{s}'\n", .{rest[fi + 1]});
                std.process.exit(1);
            };
            fi += 2;
        } else if (std.mem.eql(u8, arg, "--module-name") and fi + 1 < rest.len) {
            cg_module_name = rest[fi + 1];
            fi += 2;
        } else if (std.mem.eql(u8, arg, "--dump-dir") and fi + 1 < rest.len) {
            dump_dir = rest[fi + 1];
            fi += 2;
        } else if (std.mem.eql(u8, arg, "--limit") and fi + 1 < rest.len) {
            limit = std.fmt.parseInt(usize, rest[fi + 1], 10) catch std.math.maxInt(usize);
            fi += 2;
        } else if (std.mem.eql(u8, arg, "--per-fn")) {
            per_fn = true;
            fi += 1;
        } else if (std.mem.eql(u8, arg, "--summary")) {
            summary = true;
            fi += 1;
        } else if (std.mem.eql(u8, arg, "--list")) {
            list = true;
            fi += 1;
        } else if (std.mem.eql(u8, arg, "--list-all")) {
            list_all = true;
            fi += 1;
        } else if (std.mem.eql(u8, arg, "--why")) {
            show_why = true;
            fi += 1;
        } else if (std.mem.eql(u8, arg, "--expect") and fi + 1 < rest.len) {
            try expects.append(gpa, rest[fi + 1]);
            fi += 2;
        } else break;
    }
    if (expects.items.len > 0 and !per_fn) {
        printErr("cg-diff: '--expect' requires '--per-fn'\n", .{});
        std.process.exit(1);
    }
    if (kind == .snap and backend != .qbe) {
        printErr("cg-diff snap: snapshots are QBE IR; drop '--backend llvm'\n", .{});
        std.process.exit(1);
    }
    var total: usize = 0;
    var matched: usize = 0;
    var diff: usize = 0;
    var unsupported: usize = 0;
    var nox_err: usize = 0;
    var zig_err: usize = 0;
    var skipped: usize = 0;
    var fs: cgd.FnStats = .{};
    var why_arena = std.heap.ArenaAllocator.init(gpa);
    defer why_arena.deinit();
    var why_hist: std.StringArrayHashMapUnmanaged(usize) = .empty;
    for (rest[fi..]) |path| {
        if (total >= limit) break;
        var arena = std.heap.ArenaAllocator.init(gpa);
        defer arena.deinit();
        const aa = arena.allocator();
        var source = std.Io.Dir.cwd().readFileAlloc(io, path, aa, .limited(1024 * 1024)) catch {
            skipped += 1;
            continue;
        };
        var user_mod = parseUserSource(aa, source, path) catch {
            skipped += 1;
            continue;
        };
        // 4.9b: `--host-abi` — `build` yolu gibi UR-009 sınıf sarmalayıcıları ve UR-008 konteyner adaptörleri kaynağın sonuna eklenir.
        if (lib_kind == 3) {
            var synth_failed = false;
            inline for (.{ host_adapt.synthesizeClasses, host_adapt.synthesize }) |synth| {
                if (!synth_failed) switch (synth(aa, user_mod) catch .none) {
                    .none => {},
                    .err => synth_failed = true,
                    .text => |extra| {
                        source = std.mem.concat(aa, u8, &.{ source, "\n", extra }) catch unreachable;
                        user_mod = parseUserSource(aa, source, path) catch blk: {
                            synth_failed = true;
                            break :blk user_mod;
                        };
                    },
                };
            }
            if (synth_failed) {
                zig_err += 1;
                continue;
            }
        }
        // `snap`: `tests/golden/codegen_ir_diff_test.zig` ile AYNI yükleyici; diğerleri `noxc build` yükleyicisi.
        const zmod = (if (kind == .snap) module_loader.resolveImports(aa, io, user_mod) else resolveImportsForBuild(io, aa, user_mod, path, nox_home, resource_dirs, fetch_policy)) catch {
            skipped += 1;
            continue;
        };
        const flat = try flat_mod.encodeModule(aa, zmod, source);
        const cfg: frontend.Config = .{ .backend = backend, .profile = if (cg_free) .freestanding else .hosted, .hosted_info = cg_target };
        var emit_opts: frontend.EmitOptions = .{ .debug_source_path = if (cg_debug) path else null, .llvm_triple = if (cg_target != null and backend == .llvm) cg_target.?.llvmTriple() else "" };
        // Referans metin.
        const ref: []const u8 = switch (kind) {
            .ir => blk: {
                var z_an = frontend.analyze(aa, zmod, cfg, .{}) catch {
                    zig_err += 1;
                    if (list) try out.print("ZIG_ERR {s}\n", .{path});
                    continue;
                };
                if (lib_kind != 0) {
                    var ho: ?codegen.HostAbiOpts = null;
                    if (lib_kind == 3) ho = collectHostExports(aa, user_mod, &z_an.state, cg_module_name orelse moduleNameFromPath(path)) catch {
                        zig_err += 1;
                        continue;
                    };
                    emit_opts.library_mode = true;
                    emit_opts.lib_split = lib_kind >= 2;
                    emit_opts.host_abi = ho;
                }
                const tz0 = std.Io.Timestamp.now(io, .awake).nanoseconds;
                defer t_zig_ns += std.Io.Timestamp.now(io, .awake).nanoseconds - tz0;
                break :blk frontend.emit(aa, zmod, &z_an, cfg, emit_opts, .{}) catch {
                    zig_err += 1;
                    if (list) try out.print("ZIG_ERR {s}\n", .{path});
                    continue;
                };
            },
            .snap => blk: {
                const dir_base = std.fs.path.basename(std.fs.path.dirname(path) orelse ".");
                const stem = std.fs.path.stem(path);
                const snap_path = try std.fmt.allocPrint(aa, "tests/golden/ir_snapshots/{s}/{s}.ssa", .{ dir_base, stem });
                break :blk std.Io.Dir.cwd().readFileAlloc(io, snap_path, aa, .limited(16 * 1024 * 1024)) catch {
                    skipped += 1;
                    continue;
                };
            },
            .explain => zigExplainText(aa, zmod, user_mod.body.len, backend, "<file>") catch {
                zig_err += 1;
                if (list) try out.print("ZIG_ERR {s}\n", .{path});
                continue;
            },
            .analysis => zigAnalysisText(aa, zmod, user_mod.body.len, backend) catch {
                zig_err += 1;
                if (list) try out.print("ZIG_ERR {s}\n", .{path});
                continue;
            },
        };
        total += 1;
        _ = bridge.analyzeNox(aa, nrt, flat, source, cfg, .{}) catch |err| {
            nox_err += 1;
            if (list or !summary) printErr("cg-diff {s}: {s}: Nox checker error: {t}\n", .{ sub, path, err });
            continue;
        };
        // 4.9b: Nox kod üreteci `--host-abi` dışa aktarımlarını kendisi toplar (yalnız modül adı + kullanıcı deyim sayısı geçer).
        var nox_opts = emit_opts;
        // Kod üreteci darboğaz planı (karar b): `cg-diff` Zig ile bayt-birebir kapıdır — Nox'a özgü iyileştirmeler hep kapalı.
        nox_opts.nox_parity = true;
        if (lib_kind == 3) {
            nox_opts.host_abi = .{ .module_name = cg_module_name orelse moduleNameFromPath(path), .exports = &.{} };
            nox_opts.host_user_stmts = user_mod.body.len;
        }
        // 4.4c-2: `explain` Nox kip 3 (yol `<file>` etiketiyle; kullanıcı deyim sayısı prelude sınırını verir).
        const tn0 = std.Io.Timestamp.now(io, .awake).nanoseconds;
        const res = (if (kind == .explain) cg_bridge.emitExplain(aa, nrt, flat, user_mod.body.len) else cg_bridge.emit(aa, nrt, flat, if (kind == .analysis) .analysis else if (per_fn) .per_fn else .module, nox_opts)) catch |err| {
            nox_err += 1;
            if (list or !summary) printErr("cg-diff {s}: {s}: Nox codegen internal error: {t}\n", .{ sub, path, err });
            continue;
        };
        t_nox_ns += std.Io.Timestamp.now(io, .awake).nanoseconds - tn0;
        const nox_text: []const u8 = switch (res) {
            .unsupported => |why| {
                unsupported += 1;
                try cgd.addWhy(why_arena.allocator(), &why_hist, why);
                if (list) try out.print("UNSUPPORTED {s}: {s}\n", .{ path, why });
                continue;
            },
            .ir => |t| t,
        };
        var mismatch: ?cgd.Mismatch = null;
        if (per_fn) {
            try cgd.addWhy(why_arena.allocator(), &why_hist, try cg_bridge.whyLines(aa, nrt));
            const st = try cgd.compareFns(aa, ref, nox_text);
            fs.zig_fns += st.zig_fns;
            fs.nox_fns += st.nox_fns;
            fs.matched += st.matched;
            fs.diff += st.diff;
            fs.extra += st.extra;
            fs.decl_diff += st.decl_diff;
            fs.data_diff += st.data_diff;
            if (!st.header_ok) fs.header_ok = false;
            if (st.diff > 0 or st.extra > 0 or st.decl_diff > 0 or st.data_diff > 0 or !st.header_ok) mismatch = st.first;
            var first_missing: ?[]const u8 = null;
            var all_missing: std.ArrayListUnmanaged([]const u8) = .empty;
            const nm = try cgd.countMissingAll(aa, ref, nox_text, expects.items, &first_missing, if (list_all) &all_missing else null);
            missing += nm;
            for (all_missing.items) |mn| try out.print("MISS {s} {s}\n", .{ path, mn });
            if (first_missing) |fm| {
                if (list) try out.print("MISSING {s}: {s} (+{d})\n", .{ path, fm, nm - 1 });
            }
        } else {
            mismatch = cgd.compareModule(ref, nox_text);
        }
        if (mismatch) |m| {
            diff += 1;
            if (dump_dir) |dd| {
                const base = std.fs.path.basename(path);
                std.Io.Dir.cwd().writeFile(io, .{ .sub_path = try std.fmt.allocPrint(aa, "{s}/{s}.zig.ir", .{ dd, base }), .data = ref }) catch {};
                std.Io.Dir.cwd().writeFile(io, .{ .sub_path = try std.fmt.allocPrint(aa, "{s}/{s}.nox.ir", .{ dd, base }), .data = nox_text }) catch {};
            }
            if (list) {
                try out.print("DIFF {s}: {s} line {d} | zig: {s} | nox: {s}\n", .{ path, m.what, m.line, m.zig, m.nox });
            } else if (!summary) {
                printErr("cg-diff {s}: {s}: {s} line {d} mismatch\n  zig: {s}\n  nox: {s}\n", .{ sub, path, m.what, m.line, m.zig, m.nox });
            }
        } else {
            matched += 1;
        }
    }
    try out.print("cg-diff: {s} backend={t} total={d} matched={d} diff={d} unsupported={d} nox_err={d} zig_err={d} skipped={d}", .{ sub, backend, total, matched, diff, unsupported, nox_err, zig_err, skipped });
    if (per_fn) try out.print(" fn_zig={d} fn_nox={d} fn_matched={d} fn_diff={d} fn_extra={d} header_diff={d} decl_diff={d} data_diff={d}", .{ fs.zig_fns, fs.nox_fns, fs.matched, fs.diff, fs.extra, @intFromBool(!fs.header_ok), fs.decl_diff, fs.data_diff });
    if (expects.items.len > 0) try out.print(" missing={d}", .{missing});
    if (cg_time) {
        const zms = @divTrunc(t_zig_ns, 1_000_000);
        const nms = @divTrunc(t_nox_ns, 1_000_000);
        const ratio_x100: i96 = if (t_zig_ns > 0) @divTrunc(t_nox_ns * 100, t_zig_ns) else 0;
        try out.print(" zig_emit_ms={d} nox_emit_ms={d} ratio_x100={d}", .{ zms, nms, ratio_x100 });
    }
    try out.writeAll("\n");
    if (show_why) {
        var it = why_hist.iterator();
        while (it.next()) |e| try out.print("  why {s}: {d}\n", .{ e.key_ptr.*, e.value_ptr.* });
    }
    try out.flush();
    if (diff > 0 or nox_err > 0) std.process.exit(1);
}

/// `noxc-nightly types-bench [k=4096] [m=2000000] [tekrar=5] [--max-ratio=x] [--allow-debug]` (Aşama 3.1): Zig `types.zig` yapısal `eql`/`assignable`/`format` iş yükü ↔ Nox tip tablosu (hash-consing; kurma + sorgu) en iyi süre oranı. Sağlama toplamları EŞİT olmalıdır (anlamsal eşdeğerlik). Gizli; yalnızca nightly.
fn cmdTypesBench(io: std.Io, rest: []const []const u8) !void {
    if (comptime !build_options.nightly) unreachable;
    const glue = @import("selfhost_glue.zig");
    const td = @import("selfhost_types_diff.zig");
    var k: usize = 4096;
    var m: usize = 2_000_000;
    var reps: usize = 5;
    var max_ratio: f64 = 0;
    var allow_debug = false;
    var pos: usize = 0;
    for (rest) |arg| {
        if (std.mem.eql(u8, arg, "--allow-debug")) {
            allow_debug = true;
        } else if (std.mem.startsWith(u8, arg, "--max-ratio=")) {
            max_ratio = std.fmt.parseFloat(f64, arg["--max-ratio=".len..]) catch 0;
        } else {
            const v = std.fmt.parseInt(usize, arg, 10) catch 0;
            switch (pos) {
                0 => k = v,
                1 => m = v,
                else => reps = v,
            }
            pos += 1;
        }
    }
    benchGate("types-bench", k, reps, allow_debug);
    const nrt: glue.Runtime = @as(*glue.Runtime, @ptrCast(@alignCast(g_nightly_rt.?))).*;
    const api = nrt.types();
    const nowNs = struct {
        fn f() u64 {
            var ts: std.c.timespec = undefined;
            _ = std.c.clock_gettime(.MONOTONIC, &ts);
            return @as(u64, @intCast(ts.sec)) * 1_000_000_000 + @as(u64, @intCast(ts.nsec));
        }
    }.f;
    var best_zig: u64 = std.math.maxInt(u64);
    var best_nox: u64 = std.math.maxInt(u64);
    var zig_mem: usize = 0;
    var nox_mem: i64 = 0;
    for (0..reps) |_| {
        var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        defer arena.deinit();
        var t = nowNs();
        const zsum = td.benchZig(arena.allocator(), 12345, k, m) catch {
            printErr("types-bench: Zig tarafi basarisiz\n", .{});
            std.process.exit(1);
        };
        best_zig = @min(best_zig, nowNs() - t);
        zig_mem = arena.queryCapacity();
        td.benchPrepare(arena.allocator(), api) catch {
            printErr("types-bench: Nox hazirlik basarisiz\n", .{});
            std.process.exit(1);
        };
        t = nowNs();
        const nsum = api.bench(12345, @intCast(k), @intCast(m));
        best_nox = @min(best_nox, nowNs() - t);
        nox_mem = api.mem();
        if (nsum != zsum) {
            printErr("types-bench: saglama toplami farki zig={d} nox={d}\n", .{ zsum, nsum });
            std.process.exit(1);
        }
        const inv = api.validate();
        if (inv != 0) {
            printErr("types-bench: ty_validate hata kodu {d}\n", .{inv});
            std.process.exit(1);
        }
    }
    benchSane("types-bench", best_zig, best_nox, zig_mem, nox_mem);
    var stdout_buf: [512]u8 = undefined;
    var w = std.Io.File.stdout().writer(io, &stdout_buf);
    const ratio = @as(f64, @floatFromInt(best_nox)) / @as(f64, @floatFromInt(@max(best_zig, 1)));
    w.interface.print("tip havuzu {d}, sorgu {d}\nzig yapisal eql/assignable/format {d:>8} us, {d} B arena-ayrilmis\nnox hash-consing kurma+sorgu     {d:>8} us ({d:.2}x), {d} B mantiksal-canli\n", .{ k, m, best_zig / 1000, zig_mem, best_nox / 1000, ratio, nox_mem }) catch return;
    w.interface.flush() catch return;
    if (max_ratio > 0 and ratio > max_ratio) {
        printErr("types-bench: Nox over budget (time {d:.2}x)\n", .{ratio});
        std.process.exit(1);
    }
}

/// R1-P1.7/P1.8: `noxc-nightly selfhost-contract` — Zig↔Nox sınırı sözleşmesi (ardışık çağrılar, hata sonrası temizlik, hata sonrası fini, yeniden init/fini, hata kodunun asla başarı sayılmaması).
/// Başarıda `selfhost-contract: OK` basar; ihlalde neden yazıp çıkış kodu 1 döner. Gizli; yalnızca nightly.
fn cmdSelfhostContract(io: std.Io, gpa: std.mem.Allocator, a: std.mem.Allocator) !void {
    if (comptime !build_options.nightly) unreachable;
    const glue = @import("selfhost_glue.zig");
    const good = "def f(x: int) -> int:\n    return x + 1\n";
    const bad_syntax = "def f(x: int) -> int:\n    return (x +\n";
    const bad_lex = "x = $\n";
    var fail = false;
    const check = struct {
        fn ok(cond: bool, what: []const u8, f: *bool) void {
            if (!cond) {
                printErr("selfhost-contract: IHLAL: {s}\n", .{what});
                f.* = true;
            }
        }
    }.ok;
    // Temiz referans: taze çalışma zamanında iyi girdinin çıktıları.
    var ref_dump: []u8 = &.{};
    var ref_fmt: []u8 = &.{};
    {
        const r0 = try glue.Runtime.start();
        defer r0.stop();
        var c: i64 = 0;
        ref_dump = try r0.parseDump(a, good, &c);
        ref_fmt = try r0.formatSource(a, good, &c);
    }
    // (1) Ardışık çağrılar: hatalı → iyi → hatalı → iyi AYNI çalışma zamanında; hata kodu Zig'de ASLA başarı değildir; hata sonrası iyi girdi taze çalışma zamanıyla bayt-bayt aynı.
    {
        const r = try glue.Runtime.start();
        defer r.stop();
        var round: usize = 0;
        while (round < 3) : (round += 1) {
            var c: i64 = 0;
            const badp = r.parseDump(a, bad_syntax, &c);
            check(std.meta.isError(badp) and c != 0, "bozuk ayrıştırma Zig'de hata sayılmalı (kod != 0)", &fail);
            const bl = r.parseDump(a, bad_lex, &c);
            check(std.meta.isError(bl) and c >= 1 and c <= 4, "sözcük hatası 1..4 kodu vermeli", &fail);
            const badf = r.formatSource(a, bad_syntax, &c);
            check(std.meta.isError(badf) and c != 0, "bozuk biçimlendirme Zig'de hata sayılmalı", &fail);
            const gp = r.parseDump(a, good, &c) catch &[_]u8{};
            check(std.mem.eql(u8, gp, ref_dump) and c == 0, "hata sonrası ayrıştırma taze çalışma zamanıyla aynı olmalı (bekleyen durum sızmamalı)", &fail);
            const gf = r.formatSource(a, good, &c) catch &[_]u8{};
            check(std.mem.eql(u8, gf, ref_fmt) and c == 0, "hata sonrası biçimlendirme taze çalışma zamanıyla aynı olmalı", &fail);
        }
    }
    // (2) Hata sonrası fini: bozuk girdiden hemen sonra stop() çökmemeli; ardından taze bir çalışma zamanı sağlam çalışmalı (init/fini sırası + yeniden init).
    {
        var i: usize = 0;
        while (i < 3) : (i += 1) {
            const r = try glue.Runtime.start();
            var c: i64 = 0;
            _ = r.parseDump(a, bad_syntax, &c) catch {};
            _ = r.formatSource(a, bad_lex, &c) catch {};
            r.stop();
            const r2 = try glue.Runtime.start();
            defer r2.stop();
            const gp = r2.parseDump(a, good, &c) catch &[_]u8{};
            check(std.mem.eql(u8, gp, ref_dump), "hata + fini sonrası yeni çalışma zamanı sağlam olmalı", &fail);
        }
    }
    // (3) Eşzamanlı iki bağımsız çalışma zamanı: biri hatalı durumdayken diğeri etkilenmemeli (global durum paylaşımı yok).
    {
        const r1 = try glue.Runtime.start();
        const r2 = try glue.Runtime.start();
        var c: i64 = 0;
        _ = r1.parseDump(a, bad_syntax, &c) catch {};
        const gp = r2.parseDump(a, good, &c) catch &[_]u8{};
        check(std.mem.eql(u8, gp, ref_dump), "bir çalışma zamanındaki hata diğerini etkilememeli", &fail);
        r1.stop();
        const gp2 = r2.parseDump(a, good, &c) catch &[_]u8{};
        check(std.mem.eql(u8, gp2, ref_dump), "bir çalışma zamanı kapanınca diğeri çalışmaya devam etmeli", &fail);
        r2.stop();
    }
    _ = gpa;
    if (fail) std.process.exit(1);
    var stdout_buf: [64]u8 = undefined;
    var w = std.Io.File.stdout().writer(io, &stdout_buf);
    w.interface.writeAll("selfhost-contract: OK\n") catch return;
    w.interface.flush() catch return;
}

/// `noxc-nightly parse-bench <dosya> [tekrar] [--max-ratio=x] [--max-mem=x]` (Aşama 2.12/2.13): Zig (sözcük+ayrıştırma) ↔ Nox parser'ının en iyi süresi ve canlı bellek oranı. Gizli; yalnızca nightly.
fn cmdParseBench(io: std.Io, a: std.mem.Allocator, rest: []const []const u8) !void {
    if (comptime !build_options.nightly) unreachable;
    const glue = @import("selfhost_glue.zig");
    const parser_mod = @import("parser/parser.zig");
    const path = if (rest.len > 0) rest[0] else {
        printErr("usage: noxc-nightly parse-bench <file> [reps] [--max-ratio=x] [--max-mem=x]\n", .{});
        std.process.exit(1);
    };
    var reps: usize = 20;
    var max_ratio: f64 = 0;
    var max_mem: f64 = 0;
    var allow_debug = false;
    var side: u8 = 0; // R1-P1.13: 0 iki taraf, 1 yalnız Zig, 2 yalnız Nox (AYRI süreçte tepe RSS için; scripts/selfhost_bench.sh)
    for (rest[1..]) |arg| {
        if (std.mem.eql(u8, arg, "--allow-debug")) {
            allow_debug = true;
        } else if (std.mem.startsWith(u8, arg, "--side=")) {
            side = if (std.mem.eql(u8, arg["--side=".len..], "zig")) 1 else if (std.mem.eql(u8, arg["--side=".len..], "nox")) 2 else 0;
        } else if (std.mem.startsWith(u8, arg, "--max-ratio=")) {
            max_ratio = std.fmt.parseFloat(f64, arg["--max-ratio=".len..]) catch 0;
        } else if (std.mem.startsWith(u8, arg, "--max-mem=")) {
            max_mem = std.fmt.parseFloat(f64, arg["--max-mem=".len..]) catch 0;
        } else reps = std.fmt.parseInt(usize, arg, 10) catch 20;
    }
    const src = std.Io.Dir.cwd().readFileAlloc(io, path, a, .limited(256 * 1024 * 1024)) catch {
        printErr("parse-bench: cannot read {s}\n", .{path});
        std.process.exit(1);
    };
    benchGate("parse-bench", src.len, reps, allow_debug);
    const nrt: glue.Runtime = @as(*glue.Runtime, @ptrCast(@alignCast(g_nightly_rt.?))).*;
    const nowNs = struct {
        fn f() u64 {
            var ts: std.c.timespec = undefined;
            _ = std.c.clock_gettime(.MONOTONIC, &ts);
            return @as(u64, @intCast(ts.sec)) * 1_000_000_000 + @as(u64, @intCast(ts.nsec));
        }
    }.f;
    var best_zig: u64 = std.math.maxInt(u64);
    var best_nox: u64 = std.math.maxInt(u64);
    var zig_mem: usize = 0;
    var nox_mem: i64 = 0;
    _ = nrt.memStat(0); // sayımı başlat (R1-P1.13)
    for (0..reps) |_| {
        var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        defer arena.deinit();
        var t: u64 = 0;
        if (side != 2) {
            t = nowNs();
            const saved_hook = lexer.hook;
            lexer.hook = null;
            const toks = lexer.tokenize(arena.allocator(), src) catch &[_]lexer.Token{};
            lexer.hook = saved_hook;
            var p = parser_mod.Parser.init(arena.allocator(), toks);
            const m = p.parseModule() catch {
                printErr("parse-bench: Zig parser failed\n", .{});
                std.process.exit(1);
            };
            best_zig = @min(best_zig, nowNs() - t);
            zig_mem = arena.queryCapacity();
            std.mem.doNotOptimizeAway(m.body.ptr);
        }
        if (side != 1) {
            t = nowNs();
            const code = nrt.parseRaw(src);
            best_nox = @min(best_nox, nowNs() - t);
            if (code != 0) {
                printErr("parse-bench: Nox parser failed ({d})\n", .{code});
                std.process.exit(1);
            }
            nox_mem = nrt.parseMem();
            const inv = nrt.parseValidate(); // R2-E.1: düz dizi AST invariant'ları (her tekrarda; süre ölçümünün DIŞINDA)
            if (inv != 0) {
                printErr("parse-bench: AST invariant ihlali (kod {d})\n", .{inv});
                std.process.exit(1);
            }
        }
    }
    if (side == 0) benchSane("parse-bench", best_zig, best_nox, zig_mem, nox_mem);
    var stdout_buf: [512]u8 = undefined;
    var w = std.Io.File.stdout().writer(io, &stdout_buf);
    const ratio = @as(f64, @floatFromInt(best_nox)) / @as(f64, @floatFromInt(@max(best_zig, 1)));
    const mratio = @as(f64, @floatFromInt(nox_mem)) / @as(f64, @floatFromInt(@max(zig_mem, 1)));
    w.interface.print("{d:.2} MiB kaynak\nzig sözcük+ayrıştırma {d:>8} us, {d} B arena-ayrilmis\nnox ayrıştırma        {d:>8} us ({d:.2}x), {d} B mantiksal-canli (mantiksal/ayrilmis {d:.2}x: ESDEGER DEGIL, esdeger metrik: scripts/selfhost_bench.sh tepe-RSS)\n", .{ @as(f64, @floatFromInt(src.len)) / (1024.0 * 1024.0), best_zig / 1000, zig_mem, best_nox / 1000, ratio, nox_mem, mratio }) catch return;
    if (side != 1) w.interface.print("nox ARC tahsis (tekrar toplamı): {d} blok, {d} B toplam, {d} blok serbest, {d} blok canlı (tepe-canlı-heap sayacı YOK: tepe RSS için scripts/selfhost_bench.sh)\n", .{ nrt.memStat(0), nrt.memStat(2), nrt.memStat(1), nrt.memStat(0) - nrt.memStat(1) }) catch return;
    w.interface.flush() catch return;
    if ((max_ratio > 0 and ratio > max_ratio) or (max_mem > 0 and mratio > max_mem)) {
        printErr("parse-bench: Nox parser over budget (time {d:.2}x / mem {d:.2}x)\n", .{ ratio, mratio });
        std.process.exit(1);
    }
}

/// `noxc-nightly fmt-bench <dosya> [tekrar] [--max-ratio=x] [--max-mem=x]` (Aşama 2.13): Zig biçimlendirici hattı (sözcük+trivia+ayrıştırma+biçimlendirme) ↔ Nox hattı; en iyi süre ve canlı bellek oranı. Gizli; yalnızca nightly.
fn cmdFmtBench(io: std.Io, a: std.mem.Allocator, rest: []const []const u8) !void {
    if (comptime !build_options.nightly) unreachable;
    const glue = @import("selfhost_glue.zig");
    const path = if (rest.len > 0) rest[0] else {
        printErr("usage: noxc-nightly fmt-bench <file> [reps] [--max-ratio=x] [--max-mem=x]\n", .{});
        std.process.exit(1);
    };
    var reps: usize = 20;
    var max_ratio: f64 = 0;
    var max_mem: f64 = 0;
    var allow_debug = false;
    var side: u8 = 0; // R1-P1.13: 0 iki taraf, 1 yalnız Zig, 2 yalnız Nox (AYRI süreçte tepe RSS için; scripts/selfhost_bench.sh)
    for (rest[1..]) |arg| {
        if (std.mem.eql(u8, arg, "--allow-debug")) {
            allow_debug = true;
        } else if (std.mem.startsWith(u8, arg, "--side=")) {
            side = if (std.mem.eql(u8, arg["--side=".len..], "zig")) 1 else if (std.mem.eql(u8, arg["--side=".len..], "nox")) 2 else 0;
        } else if (std.mem.startsWith(u8, arg, "--max-ratio=")) {
            max_ratio = std.fmt.parseFloat(f64, arg["--max-ratio=".len..]) catch 0;
        } else if (std.mem.startsWith(u8, arg, "--max-mem=")) {
            max_mem = std.fmt.parseFloat(f64, arg["--max-mem=".len..]) catch 0;
        } else reps = std.fmt.parseInt(usize, arg, 10) catch 20;
    }
    const src = std.Io.Dir.cwd().readFileAlloc(io, path, a, .limited(256 * 1024 * 1024)) catch {
        printErr("fmt-bench: cannot read {s}\n", .{path});
        std.process.exit(1);
    };
    benchGate("fmt-bench", src.len, reps, allow_debug);
    const nrt: glue.Runtime = @as(*glue.Runtime, @ptrCast(@alignCast(g_nightly_rt.?))).*;
    const nowNs = struct {
        fn f() u64 {
            var ts: std.c.timespec = undefined;
            _ = std.c.clock_gettime(.MONOTONIC, &ts);
            return @as(u64, @intCast(ts.sec)) * 1_000_000_000 + @as(u64, @intCast(ts.nsec));
        }
    }.f;
    var best_zig: u64 = std.math.maxInt(u64);
    var best_nox: u64 = std.math.maxInt(u64);
    var zig_mem: usize = 0;
    var nox_mem: i64 = 0;
    _ = nrt.memStat(0); // sayımı başlat (R1-P1.13)
    for (0..reps) |_| {
        var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        defer arena.deinit();
        var t: u64 = 0;
        if (side != 2) {
            t = nowNs();
            const saved_hook = lexer.hook;
            lexer.hook = null;
            const res = lexer.tokenizeWithTrivia(arena.allocator(), src) catch {
                printErr("fmt-bench: Zig lexer failed\n", .{});
                std.process.exit(1);
            };
            lexer.hook = saved_hook;
            const module = parser.parseModule(arena.allocator(), res.tokens) catch {
                printErr("fmt-bench: Zig parser failed\n", .{});
                std.process.exit(1);
            };
            const out = try formatter.formatModule(arena.allocator(), module, res.trivia);
            best_zig = @min(best_zig, nowNs() - t);
            zig_mem = arena.queryCapacity();
            std.mem.doNotOptimizeAway(out.ptr);
        }
        if (side != 1) {
            t = nowNs();
            var code: i64 = 0;
            _ = nrt.formatSource(arena.allocator(), src, &code) catch {
                printErr("fmt-bench: Nox formatter failed ({d})\n", .{code});
                std.process.exit(1);
            };
            best_nox = @min(best_nox, nowNs() - t);
            nox_mem = nrt.fmtMem();
        }
    }
    if (side == 0) benchSane("fmt-bench", best_zig, best_nox, zig_mem, nox_mem);
    var stdout_buf: [512]u8 = undefined;
    var w = std.Io.File.stdout().writer(io, &stdout_buf);
    const ratio = @as(f64, @floatFromInt(best_nox)) / @as(f64, @floatFromInt(@max(best_zig, 1)));
    const mratio = @as(f64, @floatFromInt(nox_mem)) / @as(f64, @floatFromInt(@max(zig_mem, 1)));
    w.interface.print("{d:.2} MiB kaynak\nzig fmt hattı {d:>8} us, {d} B arena-ayrilmis\nnox fmt hattı {d:>8} us ({d:.2}x), {d} B mantiksal-canli (mantiksal/ayrilmis {d:.2}x: ESDEGER DEGIL, esdeger metrik: scripts/selfhost_bench.sh tepe-RSS)\n", .{ @as(f64, @floatFromInt(src.len)) / (1024.0 * 1024.0), best_zig / 1000, zig_mem, best_nox / 1000, ratio, nox_mem, mratio }) catch return;
    if (side != 1) w.interface.print("nox ARC tahsis (tekrar toplamı): {d} blok, {d} B toplam, {d} blok serbest, {d} blok canlı (tepe-canlı-heap sayacı YOK: tepe RSS için scripts/selfhost_bench.sh)\n", .{ nrt.memStat(0), nrt.memStat(2), nrt.memStat(1), nrt.memStat(0) - nrt.memStat(1) }) catch return;
    w.interface.flush() catch return;
    if ((max_ratio > 0 and ratio > max_ratio) or (max_mem > 0 and mratio > max_mem)) {
        printErr("fmt-bench: Nox formatter over budget (time {d:.2}x / mem {d:.2}x)\n", .{ ratio, mratio });
        std.process.exit(1);
    }
}

/// `noxc-nightly lex-bench <dosya> [tekrar]`: Zig lexer'ı ile Nox lexer'ının en iyi süresini ve bellek kullanımını karşılaştırır (noxc-nightly Aşama 1.11). Gizli; yalnızca nightly.
fn cmdLexBench(io: std.Io, a: std.mem.Allocator, rest: []const []const u8) !void {
    if (comptime !build_options.nightly) unreachable;
    const glue = @import("selfhost_glue.zig");
    const path = if (rest.len > 0) rest[0] else {
        printErr("usage: noxc-nightly lex-bench <file> [reps]\n", .{});
        std.process.exit(1);
    };
    const reps: usize = if (rest.len > 1) (std.fmt.parseInt(usize, rest[1], 10) catch 20) else 20;
    // `--max-ratio=<x>` (CI): Nox+dönüşüm süresi Zig'in x katını aşarsa çıkış kodu 1 (Aşama 1 bütçesi: 3,0).
    var max_ratio: f64 = 0;
    for (rest) |arg| if (std.mem.startsWith(u8, arg, "--max-ratio=")) {
        max_ratio = std.fmt.parseFloat(f64, arg["--max-ratio=".len..]) catch 0;
    };
    const src = std.Io.Dir.cwd().readFileAlloc(io, path, a, .limited(256 * 1024 * 1024)) catch {
        printErr("lex-bench: cannot read {s}\n", .{path});
        std.process.exit(1);
    };
    const Ctx = struct {
        io: std.Io,
        src: []const u8,
        reps: usize,
        max_ratio: f64,
        over_budget: bool = false,
        fn nowNs() u64 {
            var ts: std.c.timespec = undefined;
            _ = std.c.clock_gettime(.MONOTONIC, &ts);
            return @as(u64, @intCast(ts.sec)) * 1_000_000_000 + @as(u64, @intCast(ts.nsec));
        }
        fn run(self: *@This(), nrt: glue.Runtime) void {
            var best_zig: u64 = std.math.maxInt(u64);
            var best_nox: u64 = std.math.maxInt(u64);
            var best_nox_conv: u64 = std.math.maxInt(u64);
            var n_zig: usize = 0;
            var n_nox: i64 = 0;
            for (0..self.reps) |_| {
                var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
                defer arena.deinit();
                var t = nowNs();
                const saved_hook = lexer.hook; // Zig tabanı: kanca geçici olarak kapatılır (yoksa Nox ölçülürdü)
                lexer.hook = null;
                const z = lexer.tokenize(arena.allocator(), self.src) catch &[_]lexer.Token{};
                lexer.hook = saved_hook;
                best_zig = @min(best_zig, nowNs() - t);
                n_zig = z.len;
                t = nowNs();
                n_nox = nrt.lexRaw(self.src);
                best_nox = @min(best_nox, nowNs() - t);
                t = nowNs();
                const o = nrt.lex(arena.allocator(), self.src);
                best_nox_conv = @min(best_nox_conv, nowNs() - t);
                std.mem.doNotOptimizeAway(o.tokens);
            }
            var stdout_buf: [768]u8 = undefined;
            var w = std.Io.File.stdout().writer(self.io, &stdout_buf);
            const mb = @as(f64, @floatFromInt(self.src.len)) / (1024.0 * 1024.0);
            w.interface.print("{d:.2} MiB, tokens zig={d} nox={d}\nzig lexer      {d:>8} us\nnox lex_run    {d:>8} us  ({d:.2}x)\nnox + convert  {d:>8} us  ({d:.2}x, Token dizisi dahil)\nbellek: zig {d} B/token, nox ham arabellek 40 B/token\n", .{
                mb,
                n_zig,
                n_nox,
                best_zig / 1000,
                best_nox / 1000,
                @as(f64, @floatFromInt(best_nox)) / @as(f64, @floatFromInt(@max(best_zig, 1))),
                best_nox_conv / 1000,
                @as(f64, @floatFromInt(best_nox_conv)) / @as(f64, @floatFromInt(@max(best_zig, 1))),
                @sizeOf(lexer.Token),
            }) catch return;
            w.interface.flush() catch return;
            const conv_ratio = @as(f64, @floatFromInt(best_nox_conv)) / @as(f64, @floatFromInt(@max(best_zig, 1)));
            if (self.max_ratio > 0 and conv_ratio > self.max_ratio) self.over_budget = true;
        }
    };
    var ctx: Ctx = .{ .io = io, .src = src, .reps = reps, .max_ratio = max_ratio };
    ctx.run(@as(*glue.Runtime, @ptrCast(@alignCast(g_nightly_rt.?))).*); // zaten nightly'nin büyük yığınlı iş parçacığındayız
    if (ctx.over_budget) {
        printErr("lex-bench: Nox lexer is over the {d:.1}x budget\n", .{max_ratio});
        std.process.exit(1);
    }
}

/// `noxc-nightly selfhost-info [dosya]`: nightly'ye bağlı Nox bileşenlerini listeler ve deneme bileşenini (tanımlayıcı sayacı) verilen dosyada çalıştırır. Normal `noxc`te bu komut yoktur.
fn cmdSelfhostInfo(io: std.Io, a: std.mem.Allocator, rest: []const []const u8) !void {
    if (comptime !build_options.nightly) unreachable;
    const glue = @import("selfhost_glue.zig");
    const path = if (rest.len > 0) rest[0] else "selfhost/lexer.nox";
    const src = std.Io.Dir.cwd().readFileAlloc(io, path, a, .limited(16 * 1024 * 1024)) catch {
        printErr("selfhost-info: cannot read {s}\n", .{path});
        std.process.exit(1);
    };
    const nrt: *glue.Runtime = @ptrCast(@alignCast(g_nightly_rt.?));
    var arena_state = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena_state.deinit();
    const out = nrt.lex(arena_state.allocator(), src);
    var stdout_buf: [512]u8 = undefined;
    var w = std.Io.File.stdout().writer(io, &stdout_buf);
    const count: usize = if (out.tokens) |t| t.len else 0;
    try w.interface.print("noxc-nightly {s}: Nox components linked: lexer, parser, formatter, type checker, code generator; default frontend: {s}; checker: {s}; codegen: {s}\n{s}: {d} bytes, {d} tokens{s}\n", .{ build_options.version, if (g_frontend_nox) "nox" else "zig", if (g_checker_nox) "nox" else "zig", if (g_codegen_nox) "nox" else "zig", path, src.len, count, if (out.err != null) " (lex error)" else "" });
    // R1-P2.2 (v2.2.52): platform durumu AÇIKÇA raporlanır; CI'da doğrulanmayan platform "doğrulandı" sayılmaz (bkz. project/nightly-dagitim-sozlesmesi-2026-11-24.md).
    const ci_verified = (builtin.os.tag == .linux and builtin.cpu.arch == .x86_64) or (builtin.os.tag == .macos and builtin.cpu.arch == .aarch64);
    try w.interface.print("platform: {s}-{s}; nightly CI doğrulaması: linux-x86_64, macos-aarch64 → bu platform {s}\n", .{ @tagName(builtin.os.tag), @tagName(builtin.cpu.arch), if (ci_verified) "DOĞRULANMIŞ" else "DOĞRULANMAMIŞ (desteklenmiyor olabilir)" });
    try w.interface.flush();
}

/// `noxc upgrade [--check] [<sürüm>]` — bkz. `pkg/upgrade.zig`nin modül
/// üstü notu (tasarım/güvenlik modeli). `<sürüm>` (ör. `v1.3.0`) VERİLİRSE
/// ağ çağrısı OLMADAN o sürüme sabitlenir (düşürme DAHİL); VERİLMEZSE
/// GitHub'ın "latest release"i çözülür. `--check`, kurulum/indirmeyi
/// ATLAYIP yalnızca mevcut/en-son sürümü KARŞILAŞTIRIP raporlar (script'ler
/// İçin: güncelse çıkış 0, YENİ bir sürüm VARSA çıkış 1).
fn cmdUpgrade(a: std.mem.Allocator, io: std.Io, args: []const []const u8, resource_dir_override: ?[]const u8, policy: upgrade_mod.UpgradePolicy, fetch_policy: fetch.FetchPolicy, nox_home: []const u8) !void {
    var check_only = false;
    var explicit_version: ?[]const u8 = null;
    for (args) |arg| {
        if (std.mem.eql(u8, arg, "--check")) {
            check_only = true;
        } else if (explicit_version == null) {
            explicit_version = arg;
        }
    }

    const r = reporter(io);
    const resolve_step = if (explicit_version == null) r.begin("Checking the latest release", .{}) else null;
    const target_tag = upgrade_mod.resolveTargetVersion(a, io, explicit_version, policy, fetch_policy) catch |err| {
        if (resolve_step) |st| st.fail();
        printErr("failed to resolve version ({t})\n", .{err});
        std.process.exit(1);
    };
    if (resolve_step) |st| st.done();

    // Açık sürüm verilmediyse ve çözülen sürüm çalışandan KESİN eskiyse (ör. release sırası karıştı) asla düşürme yapma: "zaten güncel" say.
    const up_to_date = (upgrade_mod.isAlreadyUpToDate(a, target_tag) catch false) or (explicit_version == null and upgrade_mod.isOlderThanCurrent(a, target_tag));

    // `--check`: KURULUM/İNDİRME hiç TETİKLENMEZ, yalnızca `target_tag`
    // (açık sürüm VERİLDİYSE OYSA, aksi halde "latest release") mevcut
    // sürümle KARŞILAŞTIRILIP raporlanır. Bu, AŞAĞIDAKİ "explicit_version
    // VERİLMİŞSE zorla yeniden kur" DAVRANIŞINDAN AYRIDIR (bkz. o dalın
    // belge notu) — `--check` HİÇBİR ZAMAN kurulum YAPMADIĞINDAN, açık bir
    // sürüm PIN'i BİLE mevcutla EŞİTSE "zaten güncel" (çıkış 0) raporlamak
    // DOĞRU davranıştır.
    if (check_only) {
        const current = upgrade_mod.currentVersionTag(a) catch "?";
        if (up_to_date) {
            printOk("already up to date: {s}\n", .{current});
            std.process.exit(0);
        }
        std.debug.print("current version: {s}\nlatest version: {s}\n", .{ current, target_tag });
        std.process.exit(1);
    }

    // Açık bir sürüm VERİLMEDİYSE VE zaten güncelse, kurulum/indirmeye HİÇ
    // GEREK YOK. Açık bir sürüm VERİLDİYSE (`noxc upgrade v1.2.0`), bu AYNI
    // sürüme BİLE olsa BİLİNÇLİ bir yeniden-kurulum İSTEĞİ sayılır — devam
    // edilir (`rustup`/`brew`nin "reinstall" semantiğiyle TUTARLI).
    if (up_to_date and explicit_version == null) {
        const current = upgrade_mod.currentVersionTag(a) catch target_tag;
        printOk("already up to date: {s}\n", .{current});
        return;
    }

    const asset = upgrade_mod.currentPlatformAsset() orelse {
        printErr("no prebuilt release for this platform -- build from source: see https://noxlang.com/docs/internals/contributing/\n", .{});
        std.process.exit(1);
    };

    const install_root = try project.resolveInstallRoot(a, io, resource_dir_override);
    if (upgrade_mod.managedBy(install_root)) |manager| {
        printErr("noxc was installed by {s}: {s} (noxc upgrade would overwrite files {s} manages)\n", .{ manager.name, manager.update_hint, manager.name });
        std.process.exit(1);
    }
    r.info("Upgrading noxc to {s} ({s})", .{ target_tag, asset.name });
    upgrade_mod.performUpgrade(a, io, r, target_tag, asset, install_root, policy, fetch_policy) catch |err| {
        printErr("upgrade failed ({t})\n", .{err});
        std.process.exit(1);
    };
    printOk("upgraded to: {s}\n", .{target_tag});
    // Eski paket-önbelleği SHA'larını süpür (en iyi çaba — hata sessizce yutulur).
    autoPruneCache(io, a, nox_home, null);
}

/// Faz Y.1: `noxc search <indeks-dosyasi.json> [sorgu]` — hafif, statik
/// paket dizinini (bkz. `pkg/index.zig`nin modül üstü notu) sorgular.
/// `sorgu` VERİLMEZSE TÜM katalog LİSTELENİR. Bu KOMUT, `fetch`/`update`in
/// AKSİNE (henüz REZERVE), TAM olarak ÇALIŞIR — herhangi bir AĞ erişimi
/// GEREKMEZ (yalnızca YEREL bir JSON dosyası okur, bkz. modül üstü not
/// "gelecekte eklenebilir" tasarım kararı).
///
/// **Bulundu, kullanıcı isteği (services/noxpkg/'in GERÇEK bir merkezi
/// dizin OLARAK canlıya alınmasından SONRA):** `noxc add`nin `repo`
/// atlandığında `registry_policy.index_url`e (varsayılan: `noxpkg.
/// 2mtechnology.org`) DÜŞMESİYLE AYNI desen `search`e de eklendi — TEK
/// bir pozisyonel argüman VERİLDİĞİNDE (`noxc search <isim>`) o argüman
/// artık `<indeks>` DEĞİL `<sorgu>` olarak yorumlanır, indeks HER ZAMAN
/// varsayılan merkezi kayda düşer. Açık indeksli İKİ argümanlı form
/// (`noxc search <indeks> <sorgu>`) DEĞİŞMEDEN kalır — TEK argümanlı
/// eski "bir dosyayı sorgusuz listele" kullanımı (bu komut BU oturumda
/// YENİ eklendiği İçin GERÇEK bir kullanıcıya henüz ULAŞMADI) `noxc
/// search <indeks> ""` İLE İFADE edilebilir.
fn cmdSearch(io: std.Io, a: std.mem.Allocator, args: []const []const u8, registry_policy: registry.RegistryPolicy, fetch_policy: fetch.FetchPolicy) !void {
    if (args.len == 0) {
        std.debug.print("usage: noxc search <query> | noxc search <index-file.json|https://...> <query>\n", .{});
        std.process.exit(1);
    }
    const index_arg, const query = if (args.len == 1) .{ registry_policy.index_url, args[0] } else .{ args[0], args[1] };

    // Bulundu (bkz. proje belleği "f-string + augmented atama" görevi):
    // `pkg_index.loadIndexFromUrl` (YENİ) — `index.zig`nin KENDİ belge
    // notunun ÖNGÖRDÜĞÜ uzantı. Bir URL mi yerel yol mu olduğu, düz bir
    // önek kontrolüyle ayırt edilir (`fetch.zig`nin `resolveCloneUrl`iyle
    // AYNI basit ayrım).
    const is_url = std.mem.startsWith(u8, index_arg, "http://") or std.mem.startsWith(u8, index_arg, "https://");
    const idx = if (is_url)
        loadIndexReported(a, io, index_arg, fetch_policy) catch |e| {
            printErr("search: could not fetch/parse the index ({t}): {s}\n", .{ e, index_arg });
            std.process.exit(1);
        }
    else
        pkg_index.loadIndexFromFile(a, io, index_arg) catch |e| {
            printErr("search: could not read/parse the index ({t}): {s}\n", .{ e, index_arg });
            std.process.exit(1);
        };

    var stdout_buf: [4096]u8 = undefined;
    var stdout_writer = std.Io.File.stdout().writer(io, &stdout_buf);
    const w = &stdout_writer.interface;

    var found: usize = 0;
    for (idx.packages) |pkg| {
        if (!pkg_index.matches(pkg, query)) continue;
        found += 1;
        if (pkg.version.len > 0) try w.print("{s} {s} — {s}\n", .{ pkg.name, pkg.version, pkg.repo }) else try w.print("{s} — {s}\n", .{ pkg.name, pkg.repo });
        if (pkg.description.len > 0) try w.print("    {s}\n", .{pkg.description});
        if (pkg.source.len > 0) try w.print("    source: {s} (declared by the publisher)\n", .{pkg.source});
        if (pkg.tags.len > 0) {
            try w.writeAll("    tags: ");
            for (pkg.tags, 0..) |t, i| {
                if (i > 0) try w.writeAll(", ");
                try w.writeAll(t);
            }
            try w.writeAll("\n");
        }
    }
    if (found == 0) try w.writeAll("no matching packages found\n");
    try w.flush();
}

/// `noxc add <alias> [repo] [--ref <ref>]` — `repo` VERİLMEDİYSE
/// `registry_policy.index_url`den (URL ya da yerel dosya yolu —
/// `cmdSearch`in AYNI `is_url` ayrımı) çözülür. Alias ZATEN `requires[]`de
/// VARSA üzerine yazar (upsert — İKİNCİ bir `add` çağrısı hata VERMEZ,
/// `repo`/`ref`i günceller), YOKSA ekler.
fn cmdAdd(io: std.Io, a: std.mem.Allocator, args: []const []const u8, registry_policy: registry.RegistryPolicy, fetch_policy: fetch.FetchPolicy) !void {
    var positionals: std.ArrayListUnmanaged([]const u8) = .empty;
    var ref: []const u8 = "main";
    var ref_explicit = false;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], "--ref")) {
            i += 1;
            if (i >= args.len) {
                printErr("add: --ref expects a value\n", .{});
                std.process.exit(1);
            }
            ref = args[i];
            ref_explicit = true;
        } else {
            try positionals.append(a, args[i]);
        }
    }
    if (positionals.items.len == 0) {
        std.debug.print("usage: noxc add <alias> [repo] [--ref <ref>]\n", .{});
        std.process.exit(1);
    }
    const alias = positionals.items[0];

    const repo: []const u8 = if (positionals.items.len > 1) positionals.items[1] else blk: {
        const index_arg = registry_policy.index_url;
        const is_url = std.mem.startsWith(u8, index_arg, "http://") or std.mem.startsWith(u8, index_arg, "https://");
        const idx = if (is_url)
            loadIndexReported(a, io, index_arg, fetch_policy) catch |e| {
                printErr("add: could not fetch/parse the index ({t}): {s}\n", .{ e, index_arg });
                std.process.exit(1);
            }
        else
            pkg_index.loadIndexFromFile(a, io, index_arg) catch |e| {
                printErr("add: could not read/parse the index ({t}): {s}\n", .{ e, index_arg });
                std.process.exit(1);
            };
        const entry = registry.findByAlias(idx, alias) orelse {
            printErr("add: '{s}' not found in the index ({s}) — give the repo explicitly: noxc add {s} <repo>\n", .{ alias, index_arg, alias });
            std.process.exit(1);
        };
        break :blk entry.repo;
    };

    // Bkz. `cmdInstall`nin AYNI düzeltmesi/belge notu — `--ref` AÇIKÇA
    // verilmediyse sabit "main" varsayımı YERİNE repo'nun GERÇEK varsayılan
    // dalı sorgulanır, başarısız olursa sessizce eski davranışa DÜŞÜLÜR.
    if (!ref_explicit) {
        ref = fetch.resolveDefaultRef(a, io, repo, fetch_policy) catch ref;
    }

    const root = try findProjectRootOrExit(io, a, "add");
    const manifest = loadManifestOrExit(a, io, root);

    var new_requires: std.ArrayListUnmanaged(project.Requirement) = .empty;
    try new_requires.appendSlice(a, manifest.requires);
    var existing_idx: ?usize = null;
    for (new_requires.items, 0..) |req, idx| {
        if (std.mem.eql(u8, req.alias, alias)) {
            existing_idx = idx;
            break;
        }
    }
    const new_req: project.Requirement = .{ .alias = alias, .repo = repo, .ref = ref };
    if (existing_idx) |idx| {
        new_requires.items[idx] = new_req;
    } else {
        try new_requires.append(a, new_req);
    }

    const new_manifest: project.Manifest = .{ .name = manifest.name, .entry = manifest.entry, .bin = manifest.bin, .requires = new_requires.items };
    project.validateManifest(new_manifest) catch |e| {
        printErr("add: invalid alias '{s}' ({t})\n", .{ alias, e });
        std.process.exit(1);
    };
    try project.saveManifest(a, io, root, new_manifest);

    if (existing_idx != null) {
        printOk("updated: {s} -> {s}@{s}\n", .{ alias, repo, ref });
    } else {
        printOk("added: {s} -> {s}@{s}\n", .{ alias, repo, ref });
    }
    std.debug.print("next step: run 'noxc fetch'\n", .{});
}

/// `noxc delete <alias>` — `requires[]`den çıkarır VE `nox.lock`taki
/// eşleşen (VARSA) girdiyi de budar (bayat, referanssız bir kilit
/// girdisi KALMASIN).
fn cmdDelete(io: std.Io, a: std.mem.Allocator, args: []const []const u8) !void {
    const alias = if (args.len > 0) args[0] else {
        std.debug.print("usage: noxc delete <alias>\n", .{});
        std.process.exit(1);
    };

    const root = try findProjectRootOrExit(io, a, "delete");
    const manifest = loadManifestOrExit(a, io, root);

    var new_requires: std.ArrayListUnmanaged(project.Requirement) = .empty;
    var found = false;
    for (manifest.requires) |req| {
        if (std.mem.eql(u8, req.alias, alias)) {
            found = true;
            continue;
        }
        try new_requires.append(a, req);
    }
    if (!found) {
        printErr("delete: '{s}' not found in requires[]\n", .{alias});
        std.process.exit(1);
    }

    const new_manifest: project.Manifest = .{ .name = manifest.name, .entry = manifest.entry, .bin = manifest.bin, .requires = new_requires.items };
    try project.saveManifest(a, io, root, new_manifest);

    const lock = project.loadLockfile(a, io, root) catch project.Lockfile{};
    var new_packages: std.ArrayListUnmanaged(project.LockedPackage) = .empty;
    var lock_changed = false;
    for (lock.packages) |pkg| {
        if (std.mem.eql(u8, pkg.alias, alias)) {
            lock_changed = true;
            continue;
        }
        try new_packages.append(a, pkg);
    }
    if (lock_changed) {
        try project.saveLockfile(a, io, root, .{ .packages = new_packages.items });
    }

    printOk("removed: {s}\n", .{alias});
}

/// `noxc publish <repo> [--ref <ref>] [--description <metin>] [--tags a,b,c]`
/// — YALNIZCA METADATA gönderir (kod/tarball YOK). `noxpkg` sunucusunun
/// gönderi-kutusuna EKLENİR; onay kullanıcının KENDİSİ tarafından admin
/// panelinden yapılır (bu komut onay-BEKLEMEZ/poll ETMEZ).
fn cmdPublish(io: std.Io, a: std.mem.Allocator, args: []const []const u8, nox_home: []const u8, registry_policy: registry.RegistryPolicy, fetch_policy: fetch.FetchPolicy) !void {
    var repo_opt: ?[]const u8 = null;
    var ref: []const u8 = "main";
    var description: []const u8 = "";
    var tags: []const []const u8 = &.{};
    var key_arg: ?[]const u8 = null;
    var no_attest = false;
    var source_arg: ?[]const u8 = null;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], "--source")) {
            i += 1;
            if (i < args.len) source_arg = args[i];
        } else if (std.mem.eql(u8, args[i], "--no-attest")) {
            no_attest = true;
        } else if (std.mem.eql(u8, args[i], "--key")) {
            i += 1;
            if (i < args.len) key_arg = args[i];
        } else if (std.mem.eql(u8, args[i], "--ref")) {
            i += 1;
            if (i < args.len) ref = args[i];
        } else if (std.mem.eql(u8, args[i], "--description")) {
            i += 1;
            if (i < args.len) description = args[i];
        } else if (std.mem.eql(u8, args[i], "--tags")) {
            i += 1;
            if (i < args.len) {
                var tag_list: std.ArrayListUnmanaged([]const u8) = .empty;
                var it = std.mem.splitScalar(u8, args[i], ',');
                while (it.next()) |t| try tag_list.append(a, t);
                tags = tag_list.items;
            }
        } else if (std.mem.startsWith(u8, args[i], "-") and args[i].len > 1) {
            std.debug.print("noxc publish: unknown option '{s}' (see: noxc publish --help)\n", .{args[i]});
            std.process.exit(2);
        } else if (repo_opt == null) {
            repo_opt = args[i];
        }
    }
    const repo = repo_opt orelse {
        std.debug.print("usage: noxc publish <repo> [--ref <ref>] [--description <text>] [--tags a,b,c] [--source nox|c|cpp|rust|go|zig|mixed] [--key <name>] [--no-attest]\n", .{});
        std.process.exit(1);
    };

    const root = try findProjectRootOrExit(io, a, "publish");
    const manifest = loadManifestOrExit(a, io, root);
    if (manifest.name.len == 0) {
        printErr("publish: 'name' in nox.json is empty, but it is required to publish\n", .{});
        std.process.exit(1);
    }

    // v2.1.171 (2.2 aşama 6): kaynak dili etiketi — beyan (`--source` > `nox.json` "source") yerel dosya taramasıyla doğrulanır; beyan yoksa tarama sonucu kullanılır.
    const declared_text: ?[]const u8 = source_arg orelse manifest.source;
    var declared_kind: ?source_kind.Kind = null;
    if (declared_text) |dt| {
        declared_kind = source_kind.parse(dt) orelse {
            printErr("publish: invalid source label '{s}' (use nox, c, cpp, rust, go, zig or mixed)\n", .{dt});
            std.process.exit(1);
        };
    }
    const detected = source_kind.detect(io, a, root) catch source_kind.Detected{};
    const source_label: []const u8 = switch (try source_kind.verify(a, declared_kind, detected)) {
        .ok => |k| k.label(),
        .mismatch => |why| {
            printErr("publish: source label mismatch: {s}\n", .{why});
            std.process.exit(1);
        },
    };

    // v2.0.136: yayın için giriş ZORUNLU (ad ilk yayımlayana rezerve edilir, yayıncı yönetim panelinde görünür).
    const saved = credentials.load(a, io, nox_home) catch |e| {
        printErr("publish: could not read {s}/credentials ({t}); run 'noxc login' again\n", .{ nox_home, e });
        std.process.exit(1);
    };
    const cred = credentials.find(saved, registry_policy.publish_api_base) orelse {
        printErr("publish: you are not logged in to {s}: run 'noxc login' first\n", .{registry_policy.publish_api_base});
        std.process.exit(1);
    };

    const payload: registry.PublishPayload = .{ .name = manifest.name, .repo = repo, .ref = ref, .description = description, .tags = tags, .source = source_label };
    const result = registry.submitPublish(a, io, registry_policy.publish_api_base, payload, cred.token, fetch_policy.allow_insecure_transport) catch |e| {
        printErr("publish: could not submit ({t}): {s}\n", .{ e, registry_policy.publish_api_base });
        std.process.exit(1);
    };
    if (!result.ok) {
        printErr("publish: rejected: {s}\n", .{result.@"error"});
        std.process.exit(1);
    }
    if (std.mem.eql(u8, result.status, "published")) {
        printOk("published: {s} updated in the registry as @{s} (no approval needed: same owner, same repository)\n", .{ manifest.name, cred.login });
    } else {
        printOk("submitted: {s} (id={s}) as @{s} — awaiting approval\n", .{ manifest.name, result.id, cred.login });
    }
    if (!no_attest) publishAttestation(io, a, nox_home, registry_policy, fetch_policy, root, manifest.name, repo, ref, cred.token, key_arg);
}

/// `noxc publish` sonrası (TODO 7.4 S2): imzalama anahtarı varsa `{ad, depo, ref, commit, SBOM SHA-256}` bildirimini imzalayıp registry'ye gönderir. Hiçbir başarısızlık yayını geri almaz (uyarı basılır).
fn publishAttestation(io: std.Io, a: std.mem.Allocator, nox_home: []const u8, registry_policy: registry.RegistryPolicy, fetch_policy: fetch.FetchPolicy, root: []const u8, name: []const u8, repo: []const u8, ref: []const u8, token: []const u8, key_arg: ?[]const u8) void {
    const keys_dir = std.fmt.allocPrint(a, "{s}/keys", .{nox_home}) catch return;
    var have_key = key_arg != null;
    if (!have_key) {
        if (std.Io.Dir.cwd().openDir(io, keys_dir, .{ .iterate = true })) |kd| {
            var kdir = kd;
            defer kdir.close(io);
            var it = kdir.iterate();
            while (it.next(io) catch null) |e| {
                if (e.kind == .file and std.mem.endsWith(u8, e.name, ".key")) have_key = true;
            }
        } else |_| {}
    }
    if (!have_key) {
        printErr("note: published without a signed attestation (no signing key). `noxc sign keygen <name>` + `noxc sign register` enable it.\n", .{});
        return;
    }
    const seed = loadSigningSeed(io, a, keys_dir, key_arg) catch return;
    const kp = signing.publicKeyOf(seed) catch return;
    const fp = signing.fingerprint(kp.public_key.toBytes());
    const commit = (fetch.resolveRemoteSha(a, io, repo, ref, fetch_policy) catch null) orelse {
        printErr("warning: attestation skipped: could not resolve {s}@{s} to a commit\n", .{ repo, ref });
        return;
    };
    const sbom_text = sbom.generate(a, io, nox_home, root, build_options.version) catch {
        printErr("warning: attestation skipped: could not generate the SBOM\n", .{});
        return;
    };
    const sbom_hash = attest.sha256Hex(sbom_text);
    const text = attest.statement(a, name, repo, ref, commit, &sbom_hash) catch return;
    const sig = attest.signHex(seed, text) catch return;
    const ack = attest.submit(a, io, registry_policy.publish_api_base, token, .{ .name = name, .repo = repo, .ref = ref, .commit = commit, .sbom = &sbom_hash, .signer = &fp, .sig = &sig }, fetch_policy.allow_insecure_transport) catch |e| {
        printErr("warning: attestation not sent ({t})\n", .{e});
        return;
    };
    if (ack.ok) {
        printOk("attested: {s}@{s} signed by key {s}\n", .{ name, commit[0..@min(commit.len, 12)], &fp });
    } else {
        printErr("warning: attestation rejected: {s}\n", .{ack.@"error"});
    }
}

/// `noxc login [--no-browser]` (v2.0.136): GitHub aygıt akışıyla giriş. Kullanıcıya bir kod gösterilir, tarayıcıda github.com/login/device
/// açılır (en iyi çaba; yalnızca etkileşimli terminalde ve `--no-browser`/`NOX_NO_BROWSER` yoksa), onay beklenir; noxpkg'in API
/// jetonu `<NOX_HOME>/credentials`e `0600` ile yazılır. Bkz. `pkg/auth.zig`, `pkg/credentials.zig`, `services/noxpkg/handlers_api.nox`.
fn cmdLogin(io: std.Io, a: std.mem.Allocator, args: []const []const u8, nox_home: []const u8, registry_policy: registry.RegistryPolicy, fetch_policy: fetch.FetchPolicy) !void {
    var open_browser = g_progress_live;
    for (args) |arg| {
        if (std.mem.eql(u8, arg, "--no-browser")) open_browser = false;
    }
    if (std.c.getenv("NOX_NO_BROWSER") != null) open_browser = false;

    const base = registry_policy.publish_api_base;
    const r = reporter(io);
    const start_step = r.begin("Requesting a sign-in code from {s}", .{base});
    const start = auth.deviceStart(a, io, base, fetch_policy.allow_insecure_transport) catch |e| {
        start_step.fail();
        printErr("login: could not reach the registry ({t}): {s}\n", .{ e, base });
        std.process.exit(1);
    };
    if (!start.ok) {
        start_step.fail();
        printErr("login: {s}\n", .{if (start.@"error".len > 0) start.@"error" else "the registry refused the request"});
        std.process.exit(1);
    }
    start_step.done();

    std.debug.print("\nTo sign in, open {s} and enter this code:\n\n    {s}\n\n", .{ start.verification_uri, start.user_code });
    if (open_browser) auth.openBrowser(a, io, start.verification_uri);

    const wait_step = r.begin("Waiting for approval on GitHub (Ctrl+C to cancel)", .{});
    const outcome = auth.pollUntilDone(a, io, base, start, fetch_policy.allow_insecure_transport) catch |e| {
        wait_step.fail();
        printErr("login: {t}\n", .{e});
        std.process.exit(1);
    };
    switch (outcome) {
        .ok => |granted| {
            wait_step.done();
            const existing = credentials.load(a, io, nox_home) catch &[_]credentials.Entry{};
            const updated = try credentials.upsert(a, existing, .{ .server = base, .token = granted.token, .login = granted.login });
            credentials.save(a, io, nox_home, updated) catch |e| {
                printErr("login: could not save the token to {s}/credentials ({t})\n", .{ nox_home, e });
                std.process.exit(1);
            };
            printOk("logged in as @{s} (token saved to {s}/credentials)\n", .{ granted.login, nox_home });
        },
        .denied => {
            wait_step.fail();
            printErr("login: you denied the request on GitHub\n", .{});
            std.process.exit(1);
        },
        .expired => {
            wait_step.fail();
            printErr("login: the code expired before it was approved; run 'noxc login' again\n", .{});
            std.process.exit(1);
        },
        .failed => |why| {
            wait_step.fail();
            printErr("login: {s}\n", .{why});
            std.process.exit(1);
        },
    }
}

/// `noxc logout` (v2.0.136): yerel jetonu siler ve sunucudaki jetonu iptal etmeyi dener (sunucuya ulaşılamasa da yerel kayıt silinir).
fn cmdLogout(io: std.Io, a: std.mem.Allocator, nox_home: []const u8, registry_policy: registry.RegistryPolicy, fetch_policy: fetch.FetchPolicy) !void {
    const base = registry_policy.publish_api_base;
    const saved = credentials.load(a, io, nox_home) catch |e| {
        printErr("logout: could not read {s}/credentials ({t})\n", .{ nox_home, e });
        std.process.exit(1);
    };
    const cred = credentials.find(saved, base) orelse {
        std.debug.print("not logged in to {s}\n", .{base});
        return;
    };
    var revoked = false;
    if (auth.logout(a, io, base, cred.token, fetch_policy.allow_insecure_transport)) |status| {
        revoked = status == 200;
    } else |_| {}
    const remaining = try credentials.remove(a, saved, base);
    try credentials.save(a, io, nox_home, remaining);
    if (revoked) {
        printOk("logged out @{s} (token revoked on the server)\n", .{cred.login});
    } else {
        printOk("logged out @{s} locally; the server could not be reached to revoke the token (it expires on its own)\n", .{cred.login});
    }
}

/// `noxc whoami` (v2.0.136): sunucuya sorarak hangi GitHub hesabıyla girildiğini gösterir.
fn cmdWhoami(io: std.Io, a: std.mem.Allocator, nox_home: []const u8, registry_policy: registry.RegistryPolicy, fetch_policy: fetch.FetchPolicy) !void {
    const base = registry_policy.publish_api_base;
    const saved = credentials.load(a, io, nox_home) catch |e| {
        printErr("whoami: could not read {s}/credentials ({t})\n", .{ nox_home, e });
        std.process.exit(1);
    };
    const cred = credentials.find(saved, base) orelse {
        printErr("not logged in to {s}: run 'noxc login'\n", .{base});
        std.process.exit(1);
    };
    const reply = auth.whoami(a, io, base, cred.token, fetch_policy.allow_insecure_transport) catch |e| {
        printErr("whoami: could not verify with the registry ({t}); last known account: @{s}\n", .{ e, cred.login });
        std.process.exit(1);
    };
    if (reply.status != 200 or !reply.who.ok) {
        printErr("whoami: the saved token is no longer valid ({s}): run 'noxc login'\n", .{if (reply.who.@"error".len > 0) reply.who.@"error" else "rejected"});
        std.process.exit(1);
    }
    std.debug.print("@{s} ({s})\n", .{ reply.who.login, base });
}

/// `noxc install <paket-adi|repo> [--ref <ref>]` — bkz. `pkg/install.zig`nin
/// modül üstü notu (GLOBAL paket kurulumu tasarımı). `noxc add`in AYNI
/// "bare isimse registry'den coz, aksi halde DOGRUDAN kullan" deseni —
/// TEK fark: `add`in iki AYRI pozisyonel argümanı (alias + opsiyonel repo)
/// yerine burada TEK argüman var, çünkü komut ADI `add`in aksine kullanıcı
/// tarafından SEÇİLMEZ — paketin KENDİ `nox.json`sindeki `bin.name`den
/// GELİR.
fn cmdInstall(gpa: std.mem.Allocator, io: std.Io, a: std.mem.Allocator, args: []const []const u8, nox_home: []const u8, resource_dirs: project.ResourceDirs, registry_policy: registry.RegistryPolicy, fetch_policy: fetch.FetchPolicy, environ_map: *const std.process.Environ.Map) !void {
    var ref: []const u8 = "main";
    var ref_explicit = false;
    var force = false;
    var pkg_arg: ?[]const u8 = null;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], "--ref")) {
            i += 1;
            if (i >= args.len) {
                printErr("install: --ref expects a value\n", .{});
                std.process.exit(1);
            }
            ref = args[i];
            ref_explicit = true;
        } else if (std.mem.eql(u8, args[i], "--force")) {
            force = true;
        } else if (pkg_arg == null) {
            pkg_arg = args[i];
        }
    }
    const pkg = pkg_arg orelse {
        std.debug.print("usage: noxc install <package-name|repo[@ref]> [--ref <ref>] [--force]\n", .{});
        std.process.exit(1);
    };

    // `repo@ref` (`github.com/org/name@v1.2.3`). `--ref` verilmişse o kazanır
    // ve gömülü etiket yok sayılır; aksi halde varsayılan dal sorgusu atlanır.
    const embedded = fetch.splitEmbeddedRef(pkg);
    const pkg_repo = embedded.repo;
    if (!ref_explicit) {
        if (embedded.ref) |embedded_ref| {
            ref = embedded_ref;
            ref_explicit = true;
        }
    }

    // Bare bir kayit-defteri ismi mi (`/` ve `\` ICERMIYOR, surucu
    // harfi de yok — "nyx" gibi) yoksa dogrudan bir repo/yerel yol mu
    // (`add`in "iki pozisyonel argüman" yerine tek argümanın İÇERİĞİNE
    // bakan, daha basit bir ayrım — bkz. bu fonksiyonun belge notu).
    // Windows yerel yolu `D:\...` biçimindedir: `/` yoktur, `\` ya da
    // sürücü harfi vardır. Bunlar da kayıt defteri adı değildir.
    const looks_like_repo = std.mem.indexOfScalar(u8, pkg_repo, '/') != null or
        std.mem.indexOfScalar(u8, pkg_repo, '\\') != null or
        std.mem.startsWith(u8, pkg_repo, "git@") or
        (pkg_repo.len >= 3 and pkg_repo[1] == ':');
    const repo: []const u8 = if (looks_like_repo) pkg_repo else blk: {
        const index_arg = registry_policy.index_url;
        const is_url = std.mem.startsWith(u8, index_arg, "http://") or std.mem.startsWith(u8, index_arg, "https://");
        const idx = if (is_url)
            loadIndexReported(a, io, index_arg, fetch_policy) catch |e| {
                printErr("install: could not fetch/parse the index ({t}): {s}\n", .{ e, index_arg });
                std.process.exit(1);
            }
        else
            pkg_index.loadIndexFromFile(a, io, index_arg) catch |e| {
                printErr("install: could not read/parse the index ({t}): {s}\n", .{ e, index_arg });
                std.process.exit(1);
            };
        const entry = registry.findByAlias(idx, pkg) orelse {
            printErr("install: '{s}' not found in the index ({s}) — give the repo explicitly: noxc install <repo>\n", .{ pkg, index_arg });
            std.process.exit(1);
        };
        break :blk entry.repo;
    };

    // `--ref` AÇIKÇA verilmediyse sabit "main" varsayımına GÜVENMEK YERİNE
    // (bkz. `fetch.resolveDefaultRef`nin belge notu — repo'nun varsayılan
    // dalı `master`/başka bir isim OLABİLİR) GERÇEK varsayılan dal
    // SORGULANIR; sorgu HERHANGİ bir nedenle başarısız OLURSA sessizce
    // eski "main" varsayımına DÜŞÜLÜR (asla eskiye göre DAHA KIRILGAN hale
    // GELMEZ).
    if (!ref_explicit) {
        ref = fetch.resolveDefaultRef(a, io, repo, fetch_policy) catch ref;
    }

    _ = installOrUpdatePackage(gpa, io, a, nox_home, resource_dirs, fetch_policy, environ_map, repo, ref, force) catch std.process.exit(1);
}

/// v2.0.135: `pkg_index.loadIndexFromUrl` + "Fetching the package index" adımı (ağ beklemesi artık sessiz değil).
fn loadIndexReported(a: std.mem.Allocator, io: std.Io, url: []const u8, fetch_policy: fetch.FetchPolicy) !pkg_index.Index {
    const step = reporter(io).begin("Fetching the package index", .{});
    const idx = pkg_index.loadIndexFromUrl(a, io, url, fetch_policy) catch |e| {
        step.fail();
        return e;
    };
    step.done();
    return idx;
}

/// v1.33.0 (bkz. nox-teknik-spesifikasyon.md §3.100): `cmdInstall`nin (repo/
/// ref ZATEN çözüldükten SONRAKİ) fetch+derle+yerleştir+kayıt gövdesi —
/// `cmdRefresh` (AŞAĞIDA) tarafından da PAYLAŞILIR, ÇÜNKÜ `noxc install
/// <paket>`i TEKRAR çalıştırmak ZATEN bir "güncelleme" (fetchToCache HER
/// ZAMAN gerçek bir `git clone` yapar, önbellek SADECE çözümlenen SHA
/// ZATEN yerelse devreye girer) — `refresh` sadece BUNU keşfedilebilir/
/// toplu hale getirir. HER başarısızlık noktası KENDİ `printErr` mesajını
/// YAZAR VE hatayı ÇAĞIRANA `return` eder (`std.process.exit` ÇAĞIRMAZ)
/// — TEK-paket çağıranlar (`cmdInstall`, `cmdRefresh`nin tekli modu) bunu
/// KENDİLERİ `exit(1)`e çevirir, `cmdRefresh`nin TOPLU modu İSE yakalayıp
/// SONRAKİ pakete DEVAM eder (bkz. onun belge notu).
fn installOrUpdatePackage(
    gpa: std.mem.Allocator,
    io: std.Io,
    a: std.mem.Allocator,
    nox_home: []const u8,
    resource_dirs: project.ResourceDirs,
    fetch_policy: fetch.FetchPolicy,
    environ_map: *const std.process.Environ.Map,
    repo: []const u8,
    ref: []const u8,
    force: bool,
) !InstallOutcome {
    var sig_diag: ?[]const u8 = null;
    const r = reporter(io);

    // v2.0.143: kurulu paket zaten güncelse (aynı uzak SHA, aynı `noxc` sürümü, ikili duruyor) klonlama/derleme/yerleştirme YAPILMAZ.
    // Uzak SHA `git ls-remote` ile (klonsuz) sorulur; çözülemezse (çevrimdışı, bilinmeyen ref) normal yola düşülür, yani bu önkontrol
    // yalnızca bir atlama ipucudur ve yanlış bir "güncel" kararına yol açamaz. `--force` her zaman yeniden kurar.
    if (!force) already_current: {
        const state = project.loadInstalledRegistry(a, io, nox_home) catch break :already_current;
        var recorded: ?project.InstalledPackage = null;
        for (state.packages) |p| {
            if (std.mem.eql(u8, p.repo, repo) and std.mem.eql(u8, p.ref, ref)) {
                recorded = p;
                break;
            }
        }
        const have = recorded orelse break :already_current;
        if (have.resolved_sha.len == 0) break :already_current;
        const bin_dir_path = project.resolveGlobalBinDir(a, nox_home) catch break :already_current;
        const exe_name = install_mod.exeFileName(a, have.command_name) catch break :already_current;
        const exe_path = std.fmt.allocPrint(a, "{s}/{s}", .{ bin_dir_path, exe_name }) catch break :already_current;
        std.Io.Dir.cwd().access(io, exe_path, .{}) catch break :already_current; // ikili silinmişse yeniden kur

        const check = r.begin("Checking {s}@{s} for updates", .{ repo, ref });
        const remote = (fetch.resolveRemoteSha(a, io, repo, ref, fetch_policy) catch null) orelse {
            check.doneAs("could not check, fetching");
            break :already_current;
        };
        if (!std.mem.eql(u8, remote, have.resolved_sha)) {
            check.doneAs("new version found");
            break :already_current;
        }
        if (!std.mem.eql(u8, have.compiler_version, build_options.version)) {
            check.doneAs("source unchanged");
            r.info("noxc changed ({s} -> {s}): rebuilding {s}", .{ if (have.compiler_version.len > 0) have.compiler_version else "unknown", build_options.version, have.command_name });
            break :already_current;
        }
        check.doneAs("up to date");
        const short = have.resolved_sha[0..@min(8, have.resolved_sha.len)];
        printOk("up to date: {s} ({s}@{s})\n", .{ have.command_name, repo, short });
        return .up_to_date;
    }

    const fetch_step = r.begin("Fetching {s}@{s}", .{ repo, ref });
    const fetch_result = fetch.fetchToCache(a, io, nox_home, repo, ref, false, &sig_diag, fetch_policy) catch |e| {
        fetch_step.fail();
        printErr("install: could not fetch ({t}): {s}@{s}\n", .{ e, repo, ref });
        return e;
    };
    fetch_step.done();

    const pkg_manifest = project.loadManifest(a, io, fetch_result.cache_dir) catch |e| {
        printErr("install: the package's nox.json could not be read or is invalid ({s}): {t}\n", .{ fetch_result.cache_dir, e });
        return e;
    };
    const bin_spec = pkg_manifest.bin orelse {
        printErr("install: '{s}' does not define a 'bin' entry point for global installation\n", .{repo});
        return error.NoBinEntryPoint;
    };
    const bin_source_path = try std.fmt.allocPrint(a, "{s}/{s}", .{ fetch_result.cache_dir, bin_spec.path });

    // Derleme SCRATCH bir dizine yapılır — `noxc upgrade`nin "HERHANGİ bir
    // aşama BAŞARISIZ olursa GERÇEK kuruluma HİÇ dokunulmaz" ilkesiyle
    // TUTARLI (buradaki "gerçek kurulum", ZATEN VAR olan BAŞKA bir global
    // ikilidir — yarım kalmış bir derleme ONU asla ETKİLEMEZ).
    var suffix_bytes: [8]u8 = undefined;
    io.random(&suffix_bytes);
    const suffix = std.mem.readInt(u64, &suffix_bytes, .little);
    const scratch_dir_path = try std.fmt.allocPrint(a, "{s}/pkg/tmp/install-scratch-{x}", .{ nox_home, suffix });
    try std.Io.Dir.cwd().createDirPath(io, scratch_dir_path);
    defer std.Io.Dir.cwd().deleteTree(io, scratch_dir_path) catch {};
    const scratch_bin_path = try std.fmt.allocPrint(a, "{s}/{s}", .{ scratch_dir_path, bin_spec.name });

    r.info("Building {s}", .{bin_spec.name});
    const build_started = std.Io.Timestamp.now(io, .awake).nanoseconds;
    const compiled_path = try buildOne(gpa, io, a, bin_source_path, false, scratch_bin_path, nox_home, resource_dirs, false, .auto, .hosted, fetch_policy, null, false, .exe);
    var build_buf: [32]u8 = undefined;
    r.info("Built {s} in {s}", .{ bin_spec.name, progress.formatDuration(&build_buf, std.Io.Timestamp.now(io, .awake).nanoseconds - build_started) });

    const bin_dir_path = try project.resolveGlobalBinDir(a, nox_home);
    try std.Io.Dir.cwd().createDirPath(io, bin_dir_path);
    var bin_dir = try std.Io.Dir.openDirAbsolute(io, bin_dir_path, .{});
    defer bin_dir.close(io);

    const dest_name = try install_mod.exeFileName(a, bin_spec.name);
    try install_mod.placeBinary(a, io, compiled_path, bin_dir, dest_name);

    const registry_state = project.loadInstalledRegistry(a, io, nox_home) catch project.InstalledRegistry{};
    // v1.33.0: `refresh`in "kuruldu"/"guncellendi" ayrımı İçİn — kayıt
    // BU upsert'TEN ÖNCE zaten `command_name`i İÇERİYORSA bu bir
    // güncellemedir, DEĞİLSE İLK kurulumdur.
    const was_already_installed = project.findInstalled(registry_state, bin_spec.name) != null;
    const installed_at = try install_mod.nowAsEpochSecondsString(a, io);
    const new_packages = try project.upsertInstalled(a, registry_state, .{
        .command_name = bin_spec.name,
        .repo = repo,
        .ref = ref,
        .resolved_sha = fetch_result.resolved_sha,
        .bin_path = bin_spec.path,
        .installed_at = installed_at,
        .compiler_version = build_options.version,
    });
    try project.saveInstalledRegistry(a, io, nox_home, .{ .packages = new_packages });

    const short_sha = fetch_result.resolved_sha[0..@min(8, fetch_result.resolved_sha.len)];
    if (was_already_installed) {
        printOk("updated: {s} ({s}@{s})\n", .{ bin_spec.name, repo, short_sha });
    } else {
        printOk("installed: {s} ({s}@{s})\n", .{ bin_spec.name, repo, short_sha });
    }

    // Bu repo'nun eski (artık kurulu olmayan) SHA dizinlerini sil.
    autoPruneCache(io, a, nox_home, repo);

    const path_env = environ_map.get("PATH") orelse "";
    if (!install_mod.isDirOnPath(path_env, bin_dir_path)) {
        install_mod.printPathHint(bin_dir_path);
    }
    return if (was_already_installed) .updated else .installed;
}

/// `installOrUpdatePackage`in sonucu (`refresh` toplu özeti için).
const InstallOutcome = enum { installed, updated, up_to_date };

/// v1.33.0 (bkz. nox-teknik-spesifikasyon.md §3.100): `noxc install
/// <paket>`i TEKRAR çalıştırmanın ZATEN yaptığı (yeniden fetch+derle+
/// yerleştir, bkz. `installOrUpdatePackage`nin belge notu) işlemi
/// keşfedilebilir/toplu hale getiren AYRI bir fiil — `update`/`upgrade`
/// isimleri ZATEN BAŞKA, İLİŞKİSİZ özellikler tarafından kullanıldığından
/// (`cmdUpdate`: proje-seviyesi `nox.lock` güncellemesi; `cmdUpgrade`:
/// `noxc`nin KENDİ ikilisi) KULLANILAMADI — bkz. plan dosyası "Context".
/// Paket adı VERİLİRSE SADECE onu, VERİLMEZSE `installed.json`daki TÜM
/// paketleri günceller — toplu modda TEK bir paketin başarısızlığı
/// DİĞERLERİNİ ENGELLEMEZ (pip/cargo/apt'nin "toplu güncelleme"
/// konvansiyonuyla TUTARLI), sadece SONUNDA (en az bir başarısızlık
/// VARSA) `exit(1)` yapılır.
fn cmdRefresh(gpa: std.mem.Allocator, io: std.Io, a: std.mem.Allocator, args: []const []const u8, nox_home: []const u8, resource_dirs: project.ResourceDirs, fetch_policy: fetch.FetchPolicy, environ_map: *const std.process.Environ.Map) !void {
    var force = false;
    var name_arg: ?[]const u8 = null;
    for (args) |arg| {
        if (std.mem.eql(u8, arg, "--force")) {
            force = true;
        } else if (name_arg == null) {
            name_arg = arg;
        }
    }

    const registry_state = project.loadInstalledRegistry(a, io, nox_home) catch |e| {
        printErr("refresh: could not read the installed-package record: {t}\n", .{e});
        std.process.exit(1);
    };

    if (name_arg) |command_name| {
        const entry = project.findInstalled(registry_state, command_name) orelse {
            printErr("refresh: '{s}' is not installed globally\n", .{command_name});
            std.process.exit(1);
        };
        _ = installOrUpdatePackage(gpa, io, a, nox_home, resource_dirs, fetch_policy, environ_map, entry.repo, entry.ref, force) catch std.process.exit(1);
        return;
    }

    if (registry_state.packages.len == 0) {
        std.debug.print("refresh: no package is installed globally\n", .{});
        return;
    }
    var fail_count: usize = 0;
    var updated_count: usize = 0;
    var current_count: usize = 0;
    for (registry_state.packages, 0..) |entry, idx| {
        reporter(io).info("[{d}/{d}] {s}", .{ idx + 1, registry_state.packages.len, entry.command_name });
        const outcome = installOrUpdatePackage(gpa, io, a, nox_home, resource_dirs, fetch_policy, environ_map, entry.repo, entry.ref, force) catch {
            fail_count += 1;
            continue;
        };
        switch (outcome) {
            .up_to_date => current_count += 1,
            .installed, .updated => updated_count += 1,
        }
    }
    if (fail_count > 0) {
        printErr("refresh: {d} updated, {d} up to date, {d} failed\n", .{ updated_count, current_count, fail_count });
        std.process.exit(1);
    }
    printOk("refresh: {d} updated, {d} up to date\n", .{ updated_count, current_count });
}

/// `installed.json`daki kayıtları `cache_prune.KeepEntry` listesine çevirir.
fn installedKeepEntries(io: std.Io, a: std.mem.Allocator, nox_home: []const u8) ![]const cache_prune.KeepEntry {
    const registry_state = try project.loadInstalledRegistry(a, io, nox_home);
    const keep = try a.alloc(cache_prune.KeepEntry, registry_state.packages.len);
    for (registry_state.packages, 0..) |pkg, i| keep[i] = .{ .repo = pkg.repo, .resolved_sha = pkg.resolved_sha };
    return keep;
}

/// `install`/`refresh`/`upgrade` sonrası en-iyi-çaba önbellek temizliği:
/// `only_repo` doluysa YALNIZCA o repo'nun eski SHA'ları (en-yeni-koruma
/// KAPALI — yeni kurulan SHA zaten `installed.json`da), `null` ise tüm
/// önbellek (en-yeni-koruma AÇIK — projelerin güncel `nox.lock` sürümleri
/// yeniden indirilmesin). Her hata sessizce yutulur: temizlik asla
/// asıl komutu başarısız KILMAZ.
fn autoPruneCache(io: std.Io, a: std.mem.Allocator, nox_home: []const u8, only_repo: ?[]const u8) void {
    const keep = installedKeepEntries(io, a, nox_home) catch return;
    const report = cache_prune.prune(a, io, nox_home, keep, .{
        .only_repo = only_repo,
        .keep_newest_per_repo = only_repo == null,
    }) catch return;
    const n = report.removed_paths.len + report.removed_tmp_entries;
    if (n == 0) return;
    const size = cache_prune.formatBytes(a, report.freed_bytes) catch return;
    printOk("pruned old cache entries: {d}, {s}\n", .{ n, size });
}

/// `noxc cache prune [--dry-run] [--all]` — paket önbelleğindeki (`pkg/mod`)
/// artık SHA dizinlerini siler (bkz. `pkg/cache_prune.zig`nin modül üstü
/// notu). Varsayılan: `installed.json`daki SHA'lar + her repo'nun en yeni
/// girdisi korunur; `--all` yalnızca kurulu SHA'ları korur; `--dry-run`
/// hiçbir şey silmeden ne silineceğini ve ne kadar yer açılacağını yazar.
fn cmdCache(io: std.Io, a: std.mem.Allocator, args: []const []const u8, nox_home: []const u8, run_limits: run_cache.Limits) !void {
    if (args.len == 0 or !std.mem.eql(u8, args[0], "prune")) {
        std.debug.print("usage: noxc cache prune [--dry-run] [--all]\n", .{});
        std.process.exit(1);
    }
    var opts: cache_prune.PruneOptions = .{};
    for (args[1..]) |arg| {
        if (std.mem.eql(u8, arg, "--dry-run")) {
            opts.dry_run = true;
        } else if (std.mem.eql(u8, arg, "--all")) {
            opts.keep_newest_per_repo = false;
        } else {
            printErr("cache prune: unknown option: {s}\n", .{arg});
            std.process.exit(1);
        }
    }
    const keep = installedKeepEntries(io, a, nox_home) catch |e| {
        printErr("cache prune: could not read the installed-package record: {t}\n", .{e});
        std.process.exit(1);
    };
    const report = cache_prune.prune(a, io, nox_home, keep, opts) catch |e| {
        printErr("cache prune: failed: {t}\n", .{e});
        std.process.exit(1);
    };
    var stdout_buf: [4096]u8 = undefined;
    var stdout_writer = std.Io.File.stdout().writer(io, &stdout_buf);
    const w = &stdout_writer.interface;
    for (report.removed_paths) |p| try w.print("{s}{s}\n", .{ if (opts.dry_run) "would remove: " else "removed: ", p });
    const size = try cache_prune.formatBytes(a, report.freed_bytes);
    try w.print("{s}: {d} cache entries + {d} temporary leftovers, {s}; kept: {d}\n", .{
        if (opts.dry_run) "dry-run" else "pruned",
        report.removed_paths.len,
        report.removed_tmp_entries,
        size,
        report.kept_entries,
    });
    // `noxc run/test` ikili önbelleği (`cache/run`): `--all` HEPSİNİ siler (kullanımdaki son dakikalar dahil), aksi halde yaş + boyut tavanı uygulanır.
    const now_s: i64 = @intCast(@divFloor(std.Io.Timestamp.now(io, .real).nanoseconds, std.time.ns_per_s));
    const run_limits_eff: run_cache.Limits = if (opts.keep_newest_per_repo) run_limits else .{ .max_bytes = 0, .max_age_s = -1, .grace_s = 0 };
    const run_report = run_cache.prune(a, io, nox_home, run_limits_eff, now_s, opts.dry_run) catch run_cache.Report{};
    const run_size = try cache_prune.formatBytes(a, run_report.freed_bytes);
    try w.print("{s}: {d} run-cache binaries, {s}; kept: {d}\n", .{ if (opts.dry_run) "dry-run" else "pruned", run_report.removed, run_size, run_report.kept });
    try w.flush();
}

/// `noxc uninstall <komut-adi>` — `{nox_home}/bin/{komut-adi}[.exe]`i
/// SİLER VE `installed.json`dan ÇIKARIR. Paylaşılan (içerik-adresli)
/// paket önbelleğine (`pkg/mod/...`) DOKUNMAZ — bkz. `project.
/// removeInstalled`in belge notu.
fn cmdUninstall(io: std.Io, a: std.mem.Allocator, args: []const []const u8, nox_home: []const u8) !void {
    const command_name = if (args.len > 0) args[0] else {
        std.debug.print("usage: noxc uninstall <command-name>\n", .{});
        std.process.exit(1);
    };

    const registry_state = project.loadInstalledRegistry(a, io, nox_home) catch |e| {
        printErr("uninstall: could not read the installed-package record: {t}\n", .{e});
        std.process.exit(1);
    };
    const new_packages = try project.removeInstalled(a, registry_state, command_name) orelse {
        printErr("uninstall: '{s}' is not installed globally\n", .{command_name});
        std.process.exit(1);
    };

    const bin_dir_path = try project.resolveGlobalBinDir(a, nox_home);
    const dest_name = try install_mod.exeFileName(a, command_name);
    const bin_file_path = try std.fmt.allocPrint(a, "{s}/{s}", .{ bin_dir_path, dest_name });
    std.Io.Dir.cwd().deleteFile(io, bin_file_path) catch {};

    try project.saveInstalledRegistry(a, io, nox_home, .{ .packages = new_packages });
    printOk("uninstalled: {s}\n", .{command_name});
}

/// `noxc list` — global kurulu paketlerin insan-okunur bir tablosunu
/// yazdırır (bkz. `project.InstalledRegistry`).
fn cmdListInstalled(io: std.Io, a: std.mem.Allocator, nox_home: []const u8) !void {
    const registry_state = project.loadInstalledRegistry(a, io, nox_home) catch |e| {
        printErr("list: could not read the installed-package record: {t}\n", .{e});
        std.process.exit(1);
    };

    var stdout_buf: [4096]u8 = undefined;
    var stdout_writer = std.Io.File.stdout().writer(io, &stdout_buf);
    const w = &stdout_writer.interface;

    if (registry_state.packages.len == 0) {
        try w.writeAll("no package is installed globally (see 'noxc install --help')\n");
        try w.flush();
        return;
    }
    for (registry_state.packages) |pkg| {
        try w.print("{s}\t{s}@{s} ({s})\n", .{ pkg.command_name, pkg.repo, pkg.ref, pkg.resolved_sha[0..@min(8, pkg.resolved_sha.len)] });
    }
    try w.flush();
}

const BuildOpts = struct {
    path: ?[]const u8 = null,
    verbose: bool = false,
    output: ?[]const u8 = null,
    /// Faz T.3: `-g` — QBE IR'a `dbgfile`/`dbgloc` yönergeleri (bkz.
    /// `codegen_qbe/codegen.zig`nin modül üstü notu) yayınlanmasını
    /// TETİKLER. Varsayılan `false` — M.2'nin "sessiz varsayılan" ilkesiyle
    /// TUTARLI (opt-in, çıktı boyutunu/derleme süresini gereksiz büyütmez).
    debug_info: bool = false,
    /// v1.143.0: backend seçimi. `.auto` (varsayılan) `resolveRelease`e bırakılır: hosted +
    /// macOS/Linux + `clang` varsa LLVM (`.ll`/`clang -O2`), aksi halde QBE (freestanding,
    /// `--target`, `--emit-asm`, Windows, clang yok). `--backend qbe|llvm` ve (eski ad) `--release`
    /// seçimi açıkça sabitler.
    backend: BackendChoice = .auto,
    /// `--strict-spawn-shared`: `spawn` ile paylaşılan listeyi/sınıfı/sözlüğü eş zamanlı değiştirmeyi derleme hatası yapan lint (varsayılan kapalı).
    strict_spawn_shared: bool = false,
    /// Faz F.2 (bkz. plan dosyası "capability sistemi"): `--profile
    /// <hosted|freestanding>` — `checker_state.profile`e AKTARILIR
    /// (bkz. `buildOne`). VARSAYILAN `.hosted` — mevcut TÜM davranış
    /// DEĞİŞMEDEN kalır.
    profile: codegen.Profile = .hosted,
    /// v2.0 madde 8 (bkz. nox-teknik-spesifikasyon.md §3.196): `--target
    /// <isim>` — `profile == .freestanding` İKEN `qbe_target.nameForArch`in
    /// (x86_64/aarch64/riscv64) çıplak mimari adlarından biri; `profile ==
    /// .hosted` İKEN `qbe_target.hostedTargetInfo`nin (macos-arm64/linux-
    /// x64/linux-arm64/windows-x64) platform isimlerinden biri. VARSAYILAN
    /// `null` — SIFIR davranış değişikliği (HOST'un KENDİ mimarisi/OS'u).
    target: ?[]const u8 = null,
    /// v2.0 madde 8: `--emit-asm` — `qbe -t ...` çalıştırıldıktan HEMEN
    /// SONRA linkleme TAMAMEN ATLANIR, ham `.s` yolu döner. Eski, dâhilî
    /// `NOX_FREESTANDING_KERNEL_ARCH`in "hangi mimari" + "linklemeyi atla"
    /// İKİ SORUMLULUĞUNUN İKİNCİSİ — ARTIK profile/target-nötr, AÇIKÇA
    /// adlandırılmış BAĞIMSIZ bir bayrak.
    emit_asm: bool = false,
    /// Mobil kütüphane biçimi. `.exe` masaüstü yoludur.
    emit: EmitKind = .exe,
};

/// `host_obj`: gizli `--selfhost-obj` (noxc-nightly Aşama 0.3): masaüstü hedefte `main`siz LLVM nesnesi (`nox_lib_init`/`nox_lib_fini` + dış bağlantılı `def`ler). Kullanıcıya açık değildir.
const EmitKind = enum { exe, obj, static_lib, shared_lib, host_obj };

const BackendChoice = enum { auto, qbe, llvm };

/// LLVM yolunun C sürücüsü (7.2a): yerel `clang` ya da yok (QBE'ye düşülür); Zig kullanılmaz.
/// `.cross` (7.2b): çapraz hedef — `clang -c -target` + paketteki bağlama girdileri (`lib/sysroot/<varyant>`) ile `lld` (`crossLink`).
const CcDriver = enum { clang, cross, none };

var g_cc_driver: ?CcDriver = null;

fn probeOk(gpa: std.mem.Allocator, io: std.Io, argv: []const []const u8) bool {
    const result = std.process.run(gpa, io, .{ .argv = argv }) catch return false;
    defer gpa.free(result.stdout);
    defer gpa.free(result.stderr);
    return result.term == .exited and result.term.exited == 0;
}

fn ccDriver(gpa: std.mem.Allocator, io: std.Io) CcDriver {
    if (g_cc_driver) |v| return v;
    // Aşama 7.2a (v2.2.212): yerel derlemede `zig cc` yedeği kaldırıldı (kullanıcı kararı 2026-12-08). Unix: `clang`; Windows: yalnız MinGW hedefli
    // `clang` (LLVM-MinGW; runtime MinGW ABI'siyle derlenir, MSVC hedefli `clang` bağlayamaz). Çapraz/wasm/freestanding `.cross` (7.2b/c, `crossLink`).
    const found: CcDriver = if (builtin.os.tag == .windows)
        (if (clangIsMingw(gpa, io)) .clang else .none)
    else if (probeOk(gpa, io, &.{ "clang", "--version" })) .clang else .none;
    g_cc_driver = found;
    return found;
}

/// `clang -dumpmachine` MinGW üçlüsü mü (LLVM-MinGW: `x86_64-w64-windows-gnu` / `x86_64-w64-mingw32`).
fn clangIsMingw(gpa: std.mem.Allocator, io: std.Io) bool {
    const r = std.process.run(gpa, io, .{ .argv = &.{ "clang", "-dumpmachine" } }) catch return false;
    defer gpa.free(r.stdout);
    defer gpa.free(r.stderr);
    if (r.term != .exited or r.term.exited != 0) return false;
    return std.mem.indexOf(u8, r.stdout, "mingw") != null or std.mem.indexOf(u8, r.stdout, "windows-gnu") != null;
}

fn clangAvailable(gpa: std.mem.Allocator, io: std.Io) bool {
    return ccDriver(gpa, io) != .none;
}

/// v1.143.0: `BackendChoice.auto`yu somut bir backend'e (`true` = LLVM) çözer. LLVM varsayılandır
/// (QBE'ye göre ~1.0-1.5x daha hızlı kod, derleme süresi aynı); QBE'ye düşülen durumlar: freestanding
/// profili (LLVM'in OS iş parçacığı havuzu yok), `--target`/`--emit-asm` (yalnızca QBE yolu hedef/asm
/// çıktısını destekler), Windows ana makinesi (yalnızca `zig` varsa LLVM; aksi halde QBE) ve `clang`/`zig`in
/// PATH'te bulunmaması (bu son durumda tek satırlık bir not basılır — checker'ın `spawn` tip kuralları
/// backend'e göre farklıdır, sessiz düşüş şaşırtıcı olurdu).
fn resolveRelease(gpa: std.mem.Allocator, io: std.Io, choice: BackendChoice, profile: codegen.Profile, target: ?[]const u8, emit_asm: bool, debug_info: bool) bool {
    if (target) |t| {
        if (qbe_target.hostedTargetInfo(t)) |info| {
            if (info.wasm) {
                if (choice == .qbe) {
                    printErr("--backend qbe does not support target '{s}' (WASM is only compiled through the LLVM backend; AGENTS invariant #5)\n", .{t});
                    std.process.exit(1);
                }
                if (emit_asm or debug_info) {
                    printErr("target '{s}' uses the LLVM backend; --emit-asm and -g are not supported\n", .{t});
                    std.process.exit(1);
                }
                return true;
            }
            if (info.isMobile()) {
                if (choice == .qbe) {
                    printErr("--backend qbe does not support mobile target '{s}' (this ABI is LLVM-only until the same fixtures pass on QBE)\n", .{t});
                    std.process.exit(1);
                }
                if (emit_asm or debug_info) {
                    printErr("mobile target '{s}' uses the LLVM backend; --emit-asm and -g are not supported\n", .{t});
                    std.process.exit(1);
                }
                if (!clangAvailable(gpa, io)) {
                    printErr("mobile target '{s}' needs clang on PATH\n", .{t});
                    std.process.exit(1);
                }
                return true;
            }
            // v2.0.177 (Faz 11.1) / 7.2b: masaüstü `--target` LLVM'den de geçer (`clang -c -O2 -target <üçlü>` + `lld`, paketteki bağlama girdileri): çapraz ikililer de
            // `-O2` hızındadır ve Windows `.exe` QBE'nin `amd64_win` hatasına bağımlı olmaz. `-g` ve `--emit-asm` yalnızca QBE'dedir.
            if (profile == .hosted and info.isDesktop()) {
                switch (choice) {
                    .qbe => return false,
                    .llvm => {
                        if (debug_info or emit_asm) {
                            printErr("--backend llvm does not support -g or --emit-asm for target '{s}' (use --backend qbe)\n", .{t});
                            std.process.exit(1);
                        }
                        return true;
                    },
                    // 7.2b: çapraz bağlama `clang` + `lld` + paketteki bağlama girdileriyle (`lib/sysroot`); Zig gerekmez.
                    .auto => return !(debug_info or emit_asm),
                }
            }
        }
    }
    switch (choice) {
        .qbe => return false,
        .llvm => {
            // v2.0: `-g` (DWARF satır tablosu) yalnızca QBE yolunda üretilir; LLVM'de açıkça istenirse net bir hata ver.
            if (debug_info) {
                printErr("-g (debug info) is only supported by the QBE backend: use --backend qbe -g\n", .{});
                std.process.exit(1);
            }
            // Masaüstü `--target` (wasm/mobil yukarıda döndü) LLVM yolunda desteklenmez: `.ll` yerel
            // runtime'a bağlanır ve hata vermeden YANLIŞ platformun ikilisi (örn. Mach-O) üretilirdi.
            if (target) |t| {
                printErr("--backend llvm: unknown or unsupported target '{s}' (valid desktop targets: macos-arm64, macos-x64, linux-x64, linux-arm64, linux-riscv64, windows-x64)\n", .{t});
                std.process.exit(1);
            }
            return true;
        },
        .auto => {},
    }
    // v2.0: `-g` ile varsayilan backend QBE'ye duser (DWARF yalnizca orada uretilir).
    if (debug_info) return false;
    if (profile == .freestanding) return false;
    if (target != null or emit_asm) return false;
    // v2.0 madde 1 / 7.2a: Windows'ta LLVM yolu yalnız MinGW hedefli `clang` (LLVM-MinGW) varken otomatik seçilir; yoksa QBE + MinGW `cc` yolu.
    if (builtin.os.tag == .windows) return ccDriver(gpa, io) == .clang;
    if (!clangAvailable(gpa, io)) {
        printErr("note: clang not found, using the QBE backend (the default LLVM backend needs clang on PATH; pass --backend qbe to silence this)\n", .{});
        return false;
    }
    return true;
}

fn parseBuildOpts(args: []const []const u8) BuildOpts {
    var opts: BuildOpts = .{};
    var asyncify = false;
    var threads = false;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (std.mem.eql(u8, arg, "--dump") or std.mem.eql(u8, arg, "-v")) {
            opts.verbose = true;
        } else if (std.mem.eql(u8, arg, "-g")) {
            opts.debug_info = true;
        } else if (std.mem.eql(u8, arg, "--strict-spawn-shared")) {
            opts.strict_spawn_shared = true;
        } else if (std.mem.eql(u8, arg, "--release")) {
            opts.backend = .llvm;
        } else if (std.mem.eql(u8, arg, "--backend")) {
            i += 1;
            if (i < args.len) {
                if (std.mem.eql(u8, args[i], "qbe")) {
                    opts.backend = .qbe;
                } else if (std.mem.eql(u8, args[i], "llvm")) {
                    opts.backend = .llvm;
                } else {
                    printErr("unknown backend: '{s}' (valid values: qbe, llvm)\n", .{args[i]});
                    std.process.exit(1);
                }
            }
        } else if (std.mem.eql(u8, arg, "-o")) {
            i += 1;
            if (i < args.len) opts.output = args[i];
        } else if (std.mem.eql(u8, arg, "--profile")) {
            i += 1;
            if (i < args.len) {
                if (std.mem.eql(u8, args[i], "hosted")) {
                    opts.profile = .hosted;
                } else if (std.mem.eql(u8, args[i], "freestanding")) {
                    opts.profile = .freestanding;
                } else {
                    printErr("unknown profile: '{s}' (valid values: hosted, freestanding)\n", .{args[i]});
                    std.process.exit(1);
                }
            }
        } else if (std.mem.eql(u8, arg, "--target")) {
            i += 1;
            if (i < args.len) opts.target = args[i];
        } else if (std.mem.eql(u8, arg, "--asyncify")) {
            asyncify = true;
        } else if (std.mem.eql(u8, arg, "--threads")) {
            threads = true;
        } else if (std.mem.eql(u8, arg, "--emit-asm")) {
            opts.emit_asm = true;
        } else if (std.mem.eql(u8, arg, "--emit-obj")) {
            setEmit(&opts, .obj);
        } else if (std.mem.eql(u8, arg, "--emit-static-lib")) {
            setEmit(&opts, .static_lib);
        } else if (std.mem.eql(u8, arg, "--emit-shared-lib")) {
            setEmit(&opts, .shared_lib);
        } else if (std.mem.eql(u8, arg, "--selfhost-obj")) {
            setEmit(&opts, .host_obj);
        } else if (std.mem.eql(u8, arg, "--host-abi")) {
            g_host_abi = true;
        } else if (std.mem.eql(u8, arg, "--module-name")) {
            i += 1;
            if (i < args.len) g_module_name = args[i];
        } else if (std.mem.eql(u8, arg, "--export-public")) {
            g_export_public = true;
        } else if (std.mem.eql(u8, arg, "--strict-export")) {
            g_strict_export = true;
        } else if (std.mem.eql(u8, arg, "--export-modules")) {
            i += 1;
            if (i < args.len) g_export_modules = args[i];
        } else if (std.mem.eql(u8, arg, "--export-select")) {
            i += 1;
            if (i < args.len) g_export_select = args[i];
        } else if (std.mem.eql(u8, arg, "--specialize")) {
            i += 1;
            if (i < args.len) {
                if (g_specialize_n == g_specialize_buf.len) {
                    printErr("--specialize: at most {d} specializations\n", .{g_specialize_buf.len});
                    std.process.exit(1);
                }
                g_specialize_buf[g_specialize_n] = args[i];
                g_specialize_n += 1;
            }
        } else if (opts.path == null) {
            opts.path = arg;
        }
    }
    if (threads) {
        // `--threads` (ADR-015): wasm32-wasi'de gerçek paralel M:N (paylaşımlı bellek + atomikler + havuz; Asyncify fiber'ları içerir).
        const t = opts.target orelse "";
        if (std.mem.eql(u8, t, "wasm32-wasi")) {
            opts.target = "wasm32-wasi-threads";
            asyncify = false;
        } else if (std.mem.eql(u8, t, "wasm32-freestanding")) {
            opts.target = "wasm32-freestanding-threads";
            asyncify = false;
        } else {
            printErr("--threads only applies to --target wasm32-wasi or wasm32-freestanding\n", .{});
            std.process.exit(1);
        }
    }
    if (asyncify) {
        // `--asyncify` (ADR-014): wasm hedefinin Asyncify çalışma zamanı varyantını seçer (`<hedef>-asyncify`).
        const t = opts.target orelse "";
        if (std.mem.eql(u8, t, "wasm32-wasi")) {
            opts.target = "wasm32-wasi-asyncify";
        } else if (std.mem.eql(u8, t, "wasm32-freestanding")) {
            opts.target = "wasm32-freestanding-asyncify";
        } else if (std.mem.eql(u8, t, "wasm32-wasi-threads")) {
            // iş parçacıklı hedef zaten Asyncify fiber'larını içerir
        } else {
            printErr("--asyncify only applies to --target wasm32-wasi or wasm32-freestanding\n", .{});
            std.process.exit(1);
        }
    }
    return opts;
}

fn setEmit(opts: *BuildOpts, kind: EmitKind) void {
    if (opts.emit != .exe) {
        printErr("only one of --emit-obj, --emit-static-lib, --emit-shared-lib may be set\n", .{});
        std.process.exit(1);
    }
    opts.emit = kind;
}

/// `args`i İLK `--` argümanında ikiye böler (`run`in çocuk sürece iletilecek
/// argv'si İÇİN) — `--` bulunmazsa `after` boştur.
fn splitOnDoubleDash(args: []const []const u8) struct { before: []const []const u8, after: []const []const u8 } {
    for (args, 0..) |arg, i| {
        if (std.mem.eql(u8, arg, "--")) {
            return .{ .before = args[0..i], .after = args[i + 1 ..] };
        }
    }
    return .{ .before = args, .after = &.{} };
}

fn cmdBuild(gpa: std.mem.Allocator, io: std.Io, a: std.mem.Allocator, args: []const []const u8, usage: []const u8, nox_home: []const u8, resource_dirs: project.ResourceDirs, fetch_policy: fetch.FetchPolicy) !void {
    const opts = parseBuildOpts(args);
    const path_arg = opts.path orelse {
        std.debug.print("{s}", .{usage});
        std.process.exit(1);
    };
    const out = try buildOne(gpa, io, a, path_arg, opts.verbose, opts.output, nox_home, resource_dirs, opts.debug_info, opts.backend, opts.profile, fetch_policy, opts.target, opts.emit_asm, opts.emit);
    printOk("built: {s}\n", .{out});
}

/// v2.0 madde 8: `opts.target` HOST'un KENDİ mimarisine/platformuna karşılık
/// GELİYOR MU — `cmdRun`nin çapraz-derlenmiş bir ikiliyi ÇALIŞTIRMA
/// GİRİŞİMİNİ AÇIK bir hatayla reddetmesi İçİn.
fn isRunnableOnHost(profile: codegen.Profile, target: []const u8) bool {
    if (profile == .freestanding) return std.mem.eql(u8, target, @tagName(builtin.cpu.arch));
    const host_name: []const u8 = switch (builtin.os.tag) {
        .macos => switch (builtin.cpu.arch) {
            .aarch64 => "macos-arm64",
            else => "macos-x64",
        },
        .windows => "windows-x64",
        .linux => switch (builtin.cpu.arch) {
            .aarch64 => "linux-arm64",
            else => "linux-x64",
        },
        else => "",
    };
    return std.mem.eql(u8, target, host_name);
}

/// `noxc run`: `buildOne`ı `$NOX_HOME/cache/run/` altına, kaynak yolu ve
/// içerik özetiyle derler. Özet tutuyorsa yeniden derlemez. Çalıştırılabilir
/// dosyayı stdio'yu
/// MİRAS ALARAK çalıştırır, çocuğun çıkış kodunu AYNEN yansıtır.
/// `parseBuildOpts`in tanıdığı derleme bayrakları: `null` = derleme bayrağı değil; `false` = tek başına bayrak; `true` = bir sonraki argümanı değer olarak alır. `cmdRun`
/// betik yolunu (ilk bayrak-olmayan argüman) bulmak için kullanır; `parseBuildOpts` ile aynı listede kalmalıdır.
fn buildFlagTakesValue(arg: []const u8) ?bool {
    const valued = [_][]const u8{ "-o", "--backend", "--profile", "--target", "--module-name", "--export-modules", "--export-select", "--specialize" };
    for (valued) |f| if (std.mem.eql(u8, arg, f)) return true;
    const bare = [_][]const u8{ "--dump", "-v", "-g", "--release", "--strict-spawn-shared", "--asyncify", "--threads", "--emit-asm", "--emit-obj", "--emit-static-lib", "--emit-shared-lib", "--selfhost-obj", "--host-abi", "--export-public", "--strict-export" };
    for (bare) |f| if (std.mem.eql(u8, arg, f)) return false;
    return null;
}

fn cmdRun(gpa: std.mem.Allocator, io: std.Io, a: std.mem.Allocator, args: []const []const u8, nox_home: []const u8, resource_dirs: project.ResourceDirs, fetch_policy: fetch.FetchPolicy, run_limits: run_cache.Limits) !void {
    // `--sandbox` ailesi (ADR-010): bayraklar derleme seçeneklerinden AYRILIR, yalnızca ikilinin çalıştırılmasına uygulanır.
    // Betik modu (v2.0.175): betik yolundan SONRAKİ her argüman (Python gibi) programa iletilir; `--` isteğe bağlıdır (`#!/usr/bin/env -S noxc run` ile `./betik.nox a b` çalışır).
    // Derleme/sandbox bayrakları betik yolundan ÖNCE verilir.
    var sandboxed = false;
    var wasm_allow_process = false;
    var wasm_allow_serve = false;
    var wasm_process_allow: []const u8 = "";
    var wasm_net_allow: []const u8 = "";
    var policy: sandbox.Policy = .{};
    var kept: std.ArrayListUnmanaged([]const u8) = .empty;
    var writes: std.ArrayListUnmanaged([]const u8) = .empty;
    var reads: std.ArrayListUnmanaged([]const u8) = .empty;
    var prog_args: std.ArrayListUnmanaged([]const u8) = .empty;
    var path_seen = false;
    var dd_consumed = false;
    var ai: usize = 0;
    while (ai < args.len) : (ai += 1) {
        const arg = args[ai];
        if (path_seen) {
            if (!dd_consumed and std.mem.eql(u8, arg, "--")) {
                dd_consumed = true;
            } else {
                try prog_args.append(a, arg);
            }
            continue;
        }
        if (std.mem.eql(u8, arg, "--")) {
            // Betik yolundan önce `--`: kalan her şey programın argümanıdır (yol eksikse aşağıdaki kullanım hatası verilir).
            try prog_args.appendSlice(a, args[ai + 1 ..]);
            break;
        } else if (std.mem.eql(u8, arg, "--sandbox")) {
            sandboxed = true;
        } else if (std.mem.eql(u8, arg, "--allow-net")) {
            policy.allow_net = true;
        } else if (std.mem.eql(u8, arg, "--allow-process")) {
            wasm_allow_process = true;
        } else if (std.mem.eql(u8, arg, "--allow-serve")) {
            wasm_allow_serve = true;
        } else if (std.mem.startsWith(u8, arg, "--allow-process=")) {
            wasm_allow_process = true;
            wasm_process_allow = arg["--allow-process=".len..];
        } else if (std.mem.startsWith(u8, arg, "--net-allow=")) {
            wasm_net_allow = arg["--net-allow=".len..];
        } else if (std.mem.startsWith(u8, arg, "--allow-write=")) {
            try writes.append(a, arg["--allow-write=".len..]);
        } else if (std.mem.startsWith(u8, arg, "--allow-read=")) {
            try reads.append(a, arg["--allow-read=".len..]);
        } else if (buildFlagTakesValue(arg)) |takes_value| {
            try kept.append(a, arg);
            if (takes_value and ai + 1 < args.len) {
                ai += 1;
                try kept.append(a, args[ai]);
            }
        } else {
            // `parseBuildOpts` ile aynı kural: tanınmayan ilk argüman betik yoludur.
            try kept.append(a, arg);
            path_seen = true;
        }
    }
    policy.allow_write = writes.items;
    policy.allow_read = reads.items;
    const opts = parseBuildOpts(kept.items);
    // `--allow-net` wasm hedeflerinde `--sandbox` olmadan da geçerlidir: wasm32-freestanding --asyncify modülüne host `fetch`ini verir (spec §3.351).
    const wasm_run = isWasmTarget(opts.profile, opts.target);
    if ((wasm_allow_process or wasm_allow_serve) and !wasm_run) {
        printErr("noxc run: --allow-process/--allow-serve only apply to --target wasm32-freestanding-asyncify\n", .{});
        std.process.exit(1);
    }
    if (!sandboxed and ((policy.allow_net and !wasm_run) or writes.items.len > 0 or reads.items.len > 0)) {
        printErr("noxc run: --allow-net/--allow-write/--allow-read only apply together with --sandbox (--allow-net also applies to --target wasm32-freestanding)\n", .{});
        std.process.exit(1);
    }
    const path_arg = opts.path orelse {
        std.debug.print("usage: noxc run [--dump|-v] <file.nox> [argv...]\n", .{});
        std.process.exit(1);
    };
    // v2.0 madde 8: `--emit-asm` linklenmemiş BİR `.s` dosyası döner,
    // `runAndWait` BUNU ÇALIŞTIRAMAZ; çapraz-derlenmiş bir `--target`
    // (HOST'tan FARKLI) İSE üretilen ikili BU makinede ÇALIŞTIRILAMAZ —
    // eski `NOX_FREESTANDING_KERNEL_ARCH`in `cmdRun` reddiyle AYNI ruh,
    // ARTIK genel.
    if (opts.emit_asm or opts.emit != .exe) {
        printErr("noxc run: cannot run with --emit-asm or a library emit (use 'noxc build')\n", .{});
        std.process.exit(1);
    }
    if (opts.target) |t| {
        if (!isRunnableOnHost(opts.profile, t) and !isWasmTarget(opts.profile, t)) {
            printErr("noxc run: --target {s} cannot run on this machine (it is a cross-compiled binary) - use 'noxc build'\n", .{t});
            std.process.exit(1);
        }
    }

    const tool_stamp = try toolchainStamp(io, a, resource_dirs);
    const slot = try prepareRunCache(io, a, nox_home, path_arg, opts, null, tool_stamp);
    const bin_path = if (slot.hit) slot.bin_path else blk: {
        const built = try buildOne(gpa, io, a, path_arg, opts.verbose, slot.bin_path, nox_home, resource_dirs, opts.debug_info, opts.backend, opts.profile, fetch_policy, opts.target, opts.emit_asm, opts.emit);
        try commitRunCache(io, a, slot);
        pruneRunCache(io, a, nox_home, run_limits);
        break :blk built;
    };
    if (slot.hit) run_cache.touch(io, slot.obj_dir);

    if (isWasmTarget(opts.profile, opts.target)) {
        if (sandboxed) {
            printErr("noxc run --sandbox: not supported with --target wasm32-wasi (the WASI runtime is the sandbox)\n", .{});
            std.process.exit(1);
        }
        const is_free = if (opts.target) |t| (if (qbe_target.hostedTargetInfo(t)) |info| (info.wasm_freestanding or info.wasm_threads) else false) else false;
        const code = try runWasi(gpa, io, a, bin_path, is_free, policy.allow_net, wasm_allow_process, wasm_allow_serve, wasm_process_allow, wasm_net_allow, prog_args.items);
        std.process.exit(code);
    }
    if (sandboxed) {
        const code = try runSandboxed(io, a, bin_path, prog_args.items, policy);
        std.process.exit(code);
    }
    const code = try runAndWait(io, a, bin_path, prog_args.items);
    std.process.exit(code);
}

/// `bin_path`i işletim sistemi sandbox'ı içinde çalıştırır (bkz. `sandbox.zig`, ADR-010). Araç yoksa ya da platform desteklenmiyorsa
/// çalıştırmaz, açık bir hata verir: "sandbox istendi ama uygulanamadı" durumunda kısıtsız çalıştırmak güvenli DEĞİLDİR.
fn runSandboxed(io: std.Io, a: std.mem.Allocator, bin_path: []const u8, argv_tail: []const []const u8, policy: sandbox.Policy) !u8 {
    const cwd = try std.process.currentPathAlloc(io, a);
    const tmp_raw = std.c.getenv("TMPDIR");
    const tmp_env: []const u8 = if (tmp_raw) |t| std.mem.span(t) else "/tmp";
    var tmp_buf: [std.posix.PATH_MAX]u8 = undefined;
    var tmp_path: []const u8 = std.mem.trimEnd(u8, tmp_env, "/");
    if (tmp_path.len == 0) tmp_path = "/tmp";
    // `/tmp` ve `$TMPDIR` macOS'ta sembolik bağlardır; profil kanonik yolu ister. (Windows'ta sandbox yok: `buildArgv` zaten `Unsupported` döner.)
    if (comptime builtin.os.tag != .windows) {
        var z: [std.posix.PATH_MAX:0]u8 = undefined;
        if (tmp_path.len < z.len) {
            @memcpy(z[0..tmp_path.len], tmp_path);
            z[tmp_path.len] = 0;
            if (std.c.realpath(&z, &tmp_buf)) |p| tmp_path = std.mem.span(p);
        }
    }
    const argv = sandbox.buildArgv(a, builtin.os.tag, bin_path, argv_tail, cwd, tmp_path, policy) catch |e| switch (e) {
        error.Unsupported => {
            printErr("noxc run --sandbox: not supported on this operating system (macOS and Linux with bubblewrap only)\n", .{});
            std.process.exit(1);
        },
        error.InvalidPath => {
            printErr("noxc run --sandbox: --allow-read/--allow-write paths must be absolute and contain no quotes, parentheses or backslashes\n", .{});
            std.process.exit(1);
        },
        else => return e,
    };
    var child = std.process.spawn(io, .{ .argv = argv }) catch {
        printErr("noxc run --sandbox: could not start '{s}' (install it: macOS has sandbox-exec built in, Linux needs bubblewrap)\n", .{argv[0]});
        std.process.exit(1);
    };
    const term = try child.wait(io);
    return switch (term) {
        .exited => |c| c,
        else => 1,
    };
}

/// `compiler/wasm_host.mjs`: hem WASI (`wasm32-wasi`) hem `nox_host` (`wasm32-freestanding`) modüllerini Node'da çalıştıran tek dosyalık sürücü.
/// `noxc run --target wasm32-*` bunu çalışma önbelleğine yazar ve `node` ile çalıştırır (`wasmtime`/`wasmer` yalnızca WASI modülleri için).
const WASM_HOST_JS = @embedFile("wasm_host.mjs");

/// `noxc run --target wasm32-wasi|wasm32-freestanding`: `.wasm`ı çalıştırır. WASI modülleri için bulunan ilk çalıştırıcı (`wasmtime`, `wasmer`, `node`),
/// freestanding (`nox_host`) için her zaman `node`. Çalışma dizini ve `/tmp` WASI programına açılır. Çalıştırıcı yoksa açık hata verir.
fn runWasi(gpa: std.mem.Allocator, io: std.Io, a: std.mem.Allocator, wasm_path: []const u8, freestanding: bool, allow_net: bool, allow_process: bool, allow_serve: bool, process_allow: []const u8, net_allow: []const u8, argv_tail: []const []const u8) !u8 {
    // `freestanding` = yalnızca node sürücüsü: nox_host (ADR-013) ve iş parçacıklı wasi (ADR-015; wasmtime/wasmer wasi-threads'i kaldırdı).
    var argv: std.ArrayListUnmanaged([]const u8) = .empty;
    if (allow_net and !freestanding) printErr("note: --allow-net only applies to wasm32-freestanding --asyncify (WASI has no network); ignored\n", .{});
    if (g_vfs_dir.len > 0 and !freestanding) printErr("note: --vfs-dir only applies to wasm32-freestanding (wasm32-wasi uses the real file system through WASI preopens); ignored\n", .{});
    if (!freestanding and probeOk(gpa, io, &.{ "wasmtime", "--version" })) {
        try argv.appendSlice(a, &.{ "wasmtime", "run", "--dir", ".", "--dir", "/tmp", wasm_path, "--" });
    } else if (!freestanding and probeOk(gpa, io, &.{ "wasmer", "--version" })) {
        try argv.appendSlice(a, &.{ "wasmer", "run", "--dir", ".", wasm_path, "--" });
    } else if (probeOk(gpa, io, &.{ "node", "--version" })) {
        const runner_path = try std.fmt.allocPrint(a, "{s}.run.mjs", .{wasm_path});
        try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = runner_path, .data = WASM_HOST_JS });
        try argv.appendSlice(a, &.{ "node", "--no-warnings", runner_path, wasm_path });
        if (g_vfs_dir.len > 0 and freestanding) try argv.append(a, try std.fmt.allocPrint(a, "--vfs-dir={s}", .{g_vfs_dir}));
        if (allow_net and freestanding) try argv.append(a, "--allow-net");
        if (allow_process and freestanding) try argv.append(a, if (process_allow.len > 0) try std.fmt.allocPrint(a, "--allow-process={s}", .{process_allow}) else "--allow-process");
        if (net_allow.len > 0 and freestanding) try argv.append(a, try std.fmt.allocPrint(a, "--net-allow={s}", .{net_allow}));
        if (allow_serve and freestanding) try argv.append(a, "--allow-serve");
    } else {
        printErr("noxc run --target wasm32-*: no runtime found on PATH ({s}), or use 'noxc build' and run the .wasm yourself\n", .{if (freestanding) "install node" else "install wasmtime, wasmer or node"});
        std.process.exit(1);
    }
    try argv.appendSlice(a, argv_tail);
    var child = std.process.spawn(io, .{ .argv = argv.items }) catch {
        printErr("noxc run: could not start '{s}'\n", .{argv.items[0]});
        std.process.exit(1);
    };
    const term = try child.wait(io);
    return switch (term) {
        .exited => |c| c,
        else => 1,
    };
}

fn isWasmTarget(profile: codegen.Profile, target: ?[]const u8) bool {
    if (profile != .hosted) return false;
    const t = target orelse return false;
    const info = qbe_target.hostedTargetInfo(t) orelse return false;
    return info.wasm;
}

/// `bin_path`i (`argv_tail` argümanları AYRICA iletilerek) çalıştırır,
/// stdio'yu MİRAS ALARAK (bkz. `cmdRun`'ın belge notu), çıkış kodunu döner.
fn runAndWait(io: std.Io, a: std.mem.Allocator, bin_path: []const u8, argv_tail: []const []const u8) !u8 {
    var child_argv: std.ArrayListUnmanaged([]const u8) = .empty;
    try child_argv.append(a, bin_path);
    try child_argv.appendSlice(a, argv_tail);

    var child = try std.process.spawn(io, .{ .argv = child_argv.items });
    const term = try child.wait(io);
    return switch (term) {
        .exited => |c| c,
        else => 1,
    };
}

/// `noxc test [isim|yol ...]`. Argüman yoksa CWD altındaki her `*_test.nox`.
/// Dizin verilirse o ağaç. `.nox` dosyası TEK başına verilirse çıkış kodu
/// programın kodudur. Başka bir kelime dosya adında aranır (`smtp` →
/// `v18_smtp_test.nox`). Derleme hatası turu kesmez; dosya FAILED sayılır
/// ve kalan dosyalar çalışır.
fn cmdTest(gpa: std.mem.Allocator, io: std.Io, a: std.mem.Allocator, args: []const []const u8, nox_home: []const u8, resource_dirs: project.ResourceDirs, fetch_policy: fetch.FetchPolicy, run_limits: run_cache.Limits) !void {
    const opts = parseBuildOpts(args);
    const selectors = try testSelectors(a, args);
    const cwd_abs = try std.process.currentPathAlloc(io, a);

    if (selectors.len == 1 and std.mem.endsWith(u8, selectors[0], ".nox")) {
        const tool_stamp = try toolchainStamp(io, a, resource_dirs);
        const slot = try prepareRunCache(io, a, nox_home, selectors[0], opts, null, tool_stamp);
        const bin_path = if (slot.hit) slot.bin_path else blk: {
            const built = try buildOne(gpa, io, a, selectors[0], opts.verbose, slot.bin_path, nox_home, resource_dirs, opts.debug_info, opts.backend, opts.profile, fetch_policy, opts.target, opts.emit_asm, opts.emit);
            try commitRunCache(io, a, slot);
            pruneRunCache(io, a, nox_home, run_limits);
            break :blk built;
        };
        if (slot.hit) run_cache.touch(io, slot.obj_dir);
        const code = try runAndWait(io, a, bin_path, &.{});
        std.process.exit(code);
    }

    var files: std.ArrayListUnmanaged([]const u8) = .empty;
    var name_filters: std.ArrayListUnmanaged([]const u8) = .empty;
    var walked = false;
    for (selectors) |sel| {
        const abs = if (std.fs.path.isAbsolute(sel)) try a.dupe(u8, sel) else try std.fs.path.resolve(a, &.{ cwd_abs, sel });
        if (pathIsDir(io, abs)) {
            const found = try test_runner.discoverTestFiles(a, io, abs);
            try files.appendSlice(a, found);
            walked = true;
        } else if (std.mem.endsWith(u8, sel, ".nox")) {
            try files.append(a, abs);
        } else {
            try name_filters.append(a, sel);
        }
    }
    if (selectors.len == 0 or (name_filters.items.len > 0 and !walked and files.items.len == 0)) {
        const found = try test_runner.discoverTestFiles(a, io, cwd_abs);
        try files.appendSlice(a, found);
    }
    if (name_filters.items.len > 0) {
        var matched: std.ArrayListUnmanaged([]const u8) = .empty;
        for (files.items) |file| {
            for (name_filters.items) |query| {
                if (run_cache.matchesTestName(file, query)) {
                    try matched.append(a, file);
                    break;
                }
            }
        }
        files = matched;
    }

    if (files.items.len == 0) {
        if (name_filters.items.len == 0) {
            std.debug.print("found 0 test files (looking for *_test.nox under {s})\n", .{cwd_abs});
            return;
        }
        printErr("no test files matched\n", .{});
        std.process.exit(1);
    }

    std.mem.sort([]const u8, files.items, {}, struct {
        fn less(_: void, lhs: []const u8, rhs: []const u8) bool {
            return std.mem.order(u8, lhs, rhs) == .lt;
        }
    }.less);

    var pass_count: usize = 0;
    var fail_count: usize = 0;
    var stamps: std.StringHashMapUnmanaged([]const u8) = .empty;
    const tool_stamp = toolchainStamp(io, a, resource_dirs) catch "-";
    var built_any = false;
    for (files.items) |file| {
        var file_arena = std.heap.ArenaAllocator.init(gpa);
        defer file_arena.deinit();
        const fa = file_arena.allocator();

        const stamp = sourceStamp(io, a, &stamps, file) catch null;
        const slot = prepareRunCache(io, fa, nox_home, file, opts, stamp, tool_stamp) catch {
            printErr("FAILED: {s}\n", .{file});
            fail_count += 1;
            continue;
        };
        const bin_path = if (slot.hit) slot.bin_path else buildOne(gpa, io, fa, file, opts.verbose, slot.bin_path, nox_home, resource_dirs, opts.debug_info, opts.backend, opts.profile, fetch_policy, opts.target, opts.emit_asm, opts.emit) catch {
            printErr("FAILED: {s}\n", .{file});
            fail_count += 1;
            continue;
        };
        if (slot.hit) run_cache.touch(io, slot.obj_dir) else {
            commitRunCache(io, fa, slot) catch {};
            built_any = true;
        }
        const code = runAndWait(io, fa, bin_path, &.{}) catch 1;
        if (code == 0) {
            printOk("PASSED: {s}\n", .{file});
            pass_count += 1;
        } else {
            printErr("FAILED: {s}\n", .{file});
            fail_count += 1;
        }
    }

    if (built_any) pruneRunCache(io, a, nox_home, run_limits);
    if (fail_count > 0) {
        printErr("\n{d} passed, {d} failed ({d} total)\n", .{ pass_count, fail_count, files.items.len });
        std.process.exit(1);
    }
    printOk("\n{d} passed, {d} failed ({d} total)\n", .{ pass_count, fail_count, files.items.len });
}

fn testSelectors(a: std.mem.Allocator, args: []const []const u8) ![]const []const u8 {
    var out: std.ArrayListUnmanaged([]const u8) = .empty;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (std.mem.eql(u8, arg, "--backend") or std.mem.eql(u8, arg, "-o") or std.mem.eql(u8, arg, "--profile") or std.mem.eql(u8, arg, "--target")) {
            i += 1;
            continue;
        }
        if (std.mem.startsWith(u8, arg, "-")) continue;
        try out.append(a, arg);
    }
    return out.items;
}

fn pathIsDir(io: std.Io, path: []const u8) bool {
    var dir = std.Io.Dir.openDirAbsolute(io, path, .{}) catch return false;
    dir.close(io);
    return true;
}

/// Faz T.4b: `noxc fmt <dosya.nox>` — kaynağı `lexer.tokenizeWithTrivia` +
/// `parser.parseModule` ile ayrıştırır, `formatter.formatModule`e verir,
/// SONUCU DOSYANIN YERİNE (in-place) YAZAR (`gofmt`/`rustfmt`in varsayılan
/// davranışıyla TUTARLI). **Tip denetimi ÇALIŞTIRILMAZ** — sözdizimsel
/// olarak geçerli ama tipçe HATALI bir program (gofmt'ın DAVRANIŞIYLA AYNI)
/// YİNE DE formatlanabilir olmalıdır; yalnızca lex/parse hatası BAŞARISIZLIK
/// sayılır. `module_loader.resolveImports` KASITLI olarak ÇAĞRILMAZ —
/// KULLANICININ KENDİ dosyası formatlanır, stdlib'in TÜM merge edilmiş
/// içeriği DEĞİL (bkz. `formatter.zig`nin modül üstü notu).
/// `noxc version` (stderr, `install.sh`in güvendiği TEK satır) ve `noxc version --build-info` (stdout, makine
/// okunur `anahtar: değer` satırları): Pulse PROVENANCE-001 — derleyicinin hangi kaynak revizyonundan
/// derlendiğini ÇIKARIM yapmadan doğrulamak. `commit` derlemede `NOX_BUILD_COMMIT` ya da `git rev-parse HEAD`
/// ile alınır; kaynak arşivi gibi ikisi de yoksa "unknown" yazar.
fn cmdVersion(io: std.Io, args: []const []const u8) !void {
    var build_info = false;
    for (args) |arg| {
        if (std.mem.eql(u8, arg, "--build-info")) build_info = true;
    }
    if (!build_info) {
        std.debug.print("noxc {s}\n", .{build_options.version});
        return;
    }
    var stdout_buf: [512]u8 = undefined;
    var stdout_writer = std.Io.File.stdout().writer(io, &stdout_buf);
    const w = &stdout_writer.interface;
    try w.print("version: {s}\ncommit: {s}\nzig: {s}\ntarget: {s}-{s}\noptimize: {s}\n", .{
        build_options.version,
        build_options.commit,
        builtin.zig_version_string,
        @tagName(builtin.cpu.arch),
        @tagName(builtin.os.tag),
        @tagName(builtin.mode),
    });
    try w.flush();
}

fn cmdFmt(gpa: std.mem.Allocator, io: std.Io, a: std.mem.Allocator, args: []const []const u8) !void {
    var path_arg: ?[]const u8 = null;
    var to_stdout = false;
    for (args) |arg| {
        if (std.mem.eql(u8, arg, "--stdout")) to_stdout = true else if (path_arg == null) path_arg = arg;
    }
    if (path_arg == null) {
        std.debug.print("usage: noxc fmt [--stdout] <file.nox>\n", .{});
        std.process.exit(1);
    }
    const path = path_arg.?;
    const source = try std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(1024 * 1024));
    defer gpa.free(source);

    // noxc-nightly (Aşama 2.13): varsayılan olarak Nox biçimlendirici (`selfhost/formatter.nox`); `--frontend zig` ile Zig yolu.
    const formatted: []const u8 = if (comptime build_options.nightly) blk: {
        if (g_frontend_nox) {
            const glue = @import("selfhost_glue.zig");
            const nrt: *glue.Runtime = @ptrCast(@alignCast(g_nightly_rt.?));
            var code: i64 = 0;
            break :blk nrt.formatSource(a, source, &code) catch {
                const lex_names = [_][]const u8{ "UnexpectedCharacter", "UnterminatedString", "InconsistentIndentation", "TabsNotAllowed" };
                if (code >= 1 and code <= 4) printErr("fmt: lexer error ({s})\n", .{lex_names[@intCast(code - 1)]}) else printErr("fmt: parse error ({s})\n", .{if (code == 10) "UnexpectedToken" else if (code == 11) "InvalidNumberLiteral" else "RecursionLimitExceeded"});
                std.process.exit(1);
            };
        }
        break :blk try fmtViaZig(a, source);
    } else try fmtViaZig(a, source);

    if (to_stdout) {
        var stdout_buf: [1 << 16]u8 = undefined;
        var sw = std.Io.File.stdout().writer(io, &stdout_buf);
        try sw.interface.writeAll(formatted);
        try sw.interface.flush();
        return;
    }
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = formatted });
}

fn fmtViaZig(a: std.mem.Allocator, source: []const u8) ![]u8 {
    const result = lexer.tokenizeWithTrivia(a, source) catch |e| {
        printErr("fmt: lexer error ({t})\n", .{e});
        std.process.exit(1);
    };
    const module = parser.parseModule(a, result.tokens) catch |e| {
        printErr("fmt: parse error ({t})\n", .{e});
        std.process.exit(1);
    };
    return formatter.formatModule(a, module, result.trivia);
}

const RunSlot = struct {
    bin_path: []const u8,
    obj_dir: []const u8,
    hit: bool,
    index_path: []const u8,
    content_hex: []const u8,
    stale_dir: ?[]const u8,
};

/// İkili `$NOX_HOME/cache/run/obj/<özet>/bin` altına yazılır. Özet; sürüm,
/// backend, profil, hedef, `-g`, kaynak yolu, proje içeriği ve
/// `tool_stamp` (noxc ikilisi, `noxrt.o`, stdlib) dir. Kaynak değişince
/// önceki özet dizini `commitRunCache` ile silinir.
fn prepareRunCache(io: std.Io, a: std.mem.Allocator, nox_home: []const u8, path_arg: []const u8, opts: BuildOpts, source_stamp: ?[]const u8, tool_stamp: []const u8) !RunSlot {
    const cwd_abs = try std.process.currentPathAlloc(io, a);
    const abs_path = if (std.fs.path.isAbsolute(path_arg)) try a.dupe(u8, path_arg) else try std.fs.path.resolve(a, &.{ cwd_abs, path_arg });
    const path_dir = std.fs.path.dirname(abs_path) orelse abs_path;
    const project_root = try project.findProjectRoot(a, io, path_dir);

    var parts: std.ArrayListUnmanaged([]const u8) = .empty;
    try parts.append(a, build_options.version);
    try parts.append(a, @tagName(opts.backend));
    try parts.append(a, @tagName(opts.profile));
    try parts.append(a, opts.target orelse "-");
    try parts.append(a, if (opts.debug_info) "g" else "-");
    try parts.append(a, abs_path);
    try parts.append(a, tool_stamp);
    if (source_stamp) |stamp| {
        try parts.append(a, stamp);
    } else if (project_root) |root| {
        try appendProjectSources(io, a, root, &parts);
    } else {
        const bytes = try std.Io.Dir.cwd().readFileAlloc(io, abs_path, a, .limited(8 * 1024 * 1024));
        try parts.append(a, bytes);
    }
    try std.Io.Dir.cwd().createDirPath(io, nox_home);

    const content = run_cache.hex16(run_cache.digest(parts.items));
    const content_hex = try a.dupe(u8, &content);
    const path_key = run_cache.hex16(run_cache.digest(&.{abs_path}));
    const path_hex = try a.dupe(u8, &path_key);

    const obj_dir = try std.fmt.allocPrint(a, "{s}/cache/run/obj/{s}", .{ nox_home, content_hex });
    var home_dir = try std.Io.Dir.openDirAbsolute(io, nox_home, .{});
    defer home_dir.close(io);
    try home_dir.createDirPath(io, try std.fmt.allocPrint(a, "cache/run/obj/{s}", .{content_hex}));
    try home_dir.createDirPath(io, "cache/run/paths");
    // Girdiyi hemen "kullanımda" işaretle: ikilisiz, eski bir girdi (önceki başarısız derleme) yeniden kullanılırken başka bir sürecin `prune`u onu derleme/bağlama sürerken silebiliyordu
    // (`ld: open() failed, errno=2 .../bin`, TODO 11.10). `used` işaretçisi eskiden yalnızca derleme BİTİNCE yazılıyordu.
    run_cache.touch(io, obj_dir);

    const suffix = if (builtin.os.tag == .windows) ".exe" else "";
    const bin_path = try std.fmt.allocPrint(a, "{s}/bin{s}", .{ obj_dir, suffix });
    const index_path = try std.fmt.allocPrint(a, "{s}/cache/run/paths/{s}", .{ nox_home, path_hex });
    const hit = if (std.Io.Dir.accessAbsolute(io, bin_path, .{})) |_| true else |_| false;

    var stale_dir: ?[]const u8 = null;
    if (std.Io.Dir.cwd().readFileAlloc(io, index_path, a, .limited(64))) |prev| {
        const prev_hex = std.mem.trim(u8, prev, " \t\r\n");
        if (!std.mem.eql(u8, prev_hex, content_hex)) {
            stale_dir = try std.fmt.allocPrint(a, "{s}/cache/run/obj/{s}", .{ nox_home, prev_hex });
        }
    } else |_| {}

    return .{
        .bin_path = bin_path,
        .obj_dir = obj_dir,
        .hit = hit,
        .index_path = index_path,
        .content_hex = content_hex,
        .stale_dir = stale_dir,
    };
}

fn commitRunCache(io: std.Io, a: std.mem.Allocator, slot: RunSlot) !void {
    if (slot.stale_dir) |dir| {
        std.Io.Dir.cwd().deleteTree(io, dir) catch {};
    }
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = slot.index_path, .data = slot.content_hex });
    run_cache.dropIntermediates(a, io, slot.obj_dir, std.fs.path.basename(slot.bin_path));
    run_cache.touch(io, slot.obj_dir);
}

/// Derlemeden sonra çağrılır: eski/fazla önbellek girdilerini siler (en iyi çaba, asıl komutu asla düşürmez).
fn pruneRunCache(io: std.Io, a: std.mem.Allocator, nox_home: []const u8, limits: run_cache.Limits) void {
    const now_s: i64 = @intCast(@divFloor(std.Io.Timestamp.now(io, .real).nanoseconds, std.time.ns_per_s));
    _ = run_cache.prune(a, io, nox_home, limits, now_s, false) catch {};
}

fn appendProjectSources(io: std.Io, a: std.mem.Allocator, root: []const u8, parts: *std.ArrayListUnmanaged([]const u8)) !void {
    var files: std.ArrayListUnmanaged([]const u8) = .empty;
    var dir = try std.Io.Dir.openDirAbsolute(io, root, .{ .iterate = true });
    defer dir.close(io);
    var walker = try dir.walk(a);
    defer walker.deinit();
    while (try walker.next(io)) |entry| {
        if (entry.kind != .file) continue;
        if (!std.mem.endsWith(u8, entry.basename, ".nox")) continue;
        if (pathHasSkippedComponent(entry.path)) continue;
        try files.append(a, try a.dupe(u8, entry.path));
    }
    std.mem.sort([]const u8, files.items, {}, struct {
        fn less(_: void, lhs: []const u8, rhs: []const u8) bool {
            return std.mem.order(u8, lhs, rhs) == .lt;
        }
    }.less);
    for (files.items) |rel| {
        const full = try std.fmt.allocPrint(a, "{s}/{s}", .{ root, rel });
        const bytes = std.Io.Dir.cwd().readFileAlloc(io, full, a, .limited(8 * 1024 * 1024)) catch continue;
        try parts.append(a, rel);
        try parts.append(a, bytes);
    }
}

fn toolchainStamp(io: std.Io, a: std.mem.Allocator, resource_dirs: project.ResourceDirs) ![]const u8 {
    var parts: std.ArrayListUnmanaged([]const u8) = .empty;
    const exe = std.process.executablePathAlloc(io, a) catch "-";
    try appendFileStamp(io, a, &parts, exe);
    try appendFileStamp(io, a, &parts, resource_dirs.noxrt_path);
    if (builtin.os.tag == .windows) try appendFileStamp(io, a, &parts, resource_dirs.swap_asm_path);
    appendProjectSources(io, a, resource_dirs.stdlib_dir, &parts) catch try parts.append(a, "-");
    const hex = run_cache.hex16(run_cache.digest(parts.items));
    return try a.dupe(u8, &hex);
}

/// Aşama 7.1 (v2.2.211): runtime yapıt sözleşmesi. Bağlanacak runtime nesnesinde `shared/abi_layout.zig` `ABI_STAMP` damgasını arar; damga yoksa
/// (eski/yabancı runtime) ya da özet bu `noxc`ninkinden farklıysa açık hata verir, sessizce yanlış runtime bağlanmaz. Nox karşılığı: `selfhost/buildcmd.nox`
/// `verify_runtime_stamp`.
fn verifyRuntimeStamp(io: std.Io, a: std.mem.Allocator, path: []const u8) !void {
    const abi = @import("abi_layout");
    const data = std.Io.Dir.cwd().readFileAlloc(io, path, a, .limited(512 * 1024 * 1024)) catch {
        printErr("runtime object '{s}' is missing or unreadable\n", .{path});
        return error.BuildFailed;
    };
    defer a.free(data);
    const got = runtimeStampOf(data) orelse {
        printErr("runtime object '{s}' has no ABI stamp (built by an older or foreign toolchain); reinstall or rebuild the runtime\n", .{path});
        return error.BuildFailed;
    };
    if (!std.mem.eql(u8, got, &abi.ABI_HASH_HEX)) {
        printErr("runtime object '{s}' ABI stamp '{s}' does not match this noxc ('{s}'); reinstall or rebuild the runtime\n", .{ path, got, &abi.ABI_HASH_HEX });
        return error.BuildFailed;
    }
}

/// Aşama 7.2b/c (v2.2.213): çapraz/wasm/freestanding için LLVM aracı (`clang`, `ld.lld`, `lld-link`, `wasm-ld`, `ld64.lld`, `llvm-ar`). Sıra: `NOX_LLVM_BIN`
/// dizini, bilinen LLVM kurulumları (Homebrew `llvm*`/`lld*`, `/usr/lib/llvm-*`; tüm hedef arka uçlarını içerir — Apple `clang` wasm/riscv içermez), sonra
/// `PATH` (çıplak ad). Nox karşılığı: `selfhost/buildcmd.nox` `llvm_tool`.
fn llvmTool(io: std.Io, a: std.mem.Allocator, name: []const u8) ![]const u8 {
    const exe = if (builtin.os.tag == .windows) try std.fmt.allocPrint(a, "{s}.exe", .{name}) else name;
    if (std.c.getenv("NOX_LLVM_BIN")) |d| {
        const p = try std.fmt.allocPrint(a, "{s}/{s}", .{ std.mem.span(d), exe });
        if (std.Io.Dir.accessAbsolute(io, p, .{})) |_| return p else |_| {}
    }
    const roots = [_][]const u8{ "/opt/homebrew/opt", "/usr/local/opt", "/usr/lib" };
    for (roots) |root| {
        var dir = std.Io.Dir.openDirAbsolute(io, root, .{ .iterate = true }) catch continue;
        defer dir.close(io);
        var names: std.ArrayListUnmanaged([]const u8) = .empty;
        var it = dir.iterate();
        while (it.next(io) catch null) |e| {
            if (std.mem.eql(u8, e.name, "llvm") or std.mem.eql(u8, e.name, "lld") or std.mem.startsWith(u8, e.name, "llvm@") or
                std.mem.startsWith(u8, e.name, "lld@") or std.mem.startsWith(u8, e.name, "llvm-")) try names.append(a, try a.dupe(u8, e.name));
        }
        // Belirli sıra: sürümsüz önce, sonra ada göre azalan (en yeni sürüm önce).
        std.mem.sort([]const u8, names.items, {}, struct {
            fn lt(_: void, x: []const u8, y: []const u8) bool {
                const xv = std.mem.indexOfAny(u8, x, "@-") != null;
                const yv = std.mem.indexOfAny(u8, y, "@-") != null;
                if (xv != yv) return !xv;
                return std.mem.lessThan(u8, y, x);
            }
        }.lt);
        for (names.items) |n| {
            const p = try std.fmt.allocPrint(a, "{s}/{s}/bin/{s}", .{ root, n, exe });
            if (std.Io.Dir.accessAbsolute(io, p, .{})) |_| return p else |_| {}
        }
    }
    return name;
}

/// Çapraz/wasm/freestanding hedefin `clang -target` üçlüsü ve ek bayrakları (`.ll` ya da QBE `.s` → nesne).
fn crossClangArgs(a: std.mem.Allocator, info: ?qbe_target.HostedTargetInfo, freestanding_arch: ?[]const u8) ![]const []const u8 {
    var l: std.ArrayListUnmanaged([]const u8) = .empty;
    if (freestanding_arch) |arch| {
        try l.appendSlice(a, &.{ "-target", try std.fmt.allocPrint(a, "{s}-unknown-none-elf", .{arch}), "-ffreestanding" });
        if (std.mem.eql(u8, arch, "riscv64")) try l.appendSlice(a, &.{ "-march=rv64gc", "-mabi=lp64d" });
        return l.items;
    }
    const ht = info.?;
    if (ht.wasm) {
        try l.appendSlice(a, &.{ "-target", if (ht.wasm_freestanding) "wasm32-unknown-unknown" else "wasm32-wasi" });
        if (ht.wasm_threads) try l.appendSlice(a, &.{ "-matomics", "-mbulk-memory" });
        return l.items;
    }
    try l.appendSlice(a, &.{ "-target", ht.llvmTriple() });
    return l.items;
}

/// `clang -c -O2` ile çapraz nesne (`src`: `.ll` ya da `.s`).
fn crossCompile(gpa: std.mem.Allocator, io: std.Io, a: std.mem.Allocator, targs: []const []const u8, extra: []const []const u8, obj: []const u8, src: []const u8) !void {
    var argv: std.ArrayListUnmanaged([]const u8) = .empty;
    try argv.appendSlice(a, &.{ try llvmTool(io, a, "clang"), "-c", "-O2", "-Wno-override-module" });
    try argv.appendSlice(a, targs);
    try argv.appendSlice(a, extra);
    try argv.appendSlice(a, &.{ "-o", obj, src });
    try runLlvmTool(gpa, io, argv.items);
}

fn runLlvmTool(gpa: std.mem.Allocator, io: std.Io, argv: []const []const u8) !void {
    const r = std.process.run(gpa, io, .{ .argv = argv }) catch |err| {
        if (err == error.FileNotFound) {
            printErr("{s} not found: cross-compiling for this target needs LLVM's {s} (for example: brew install llvm lld, apt install clang lld, or LLVM-MinGW on Windows); set NOX_LLVM_BIN to its directory\n", .{ std.fs.path.basename(argv[0]), std.fs.path.basename(argv[0]) });
            return error.BuildFailed;
        }
        return err;
    };
    defer gpa.free(r.stdout);
    defer gpa.free(r.stderr);
    if (r.term != .exited or r.term.exited != 0) {
        printErr("{s} failed:\n{s}\n", .{ std.fs.path.basename(argv[0]), r.stderr });
        // Stok QBE 1.3'ün `amd64_win` arka ucu geçersiz bir `movsd %r10, ...` üretir (upstream hatası); Nox'un release arşivleriyle gelen `bin/qbe` yamalıdır.
        if (std.mem.indexOf(u8, r.stderr, "invalid operand for instruction") != null and std.mem.indexOf(u8, r.stderr, "movsd") != null) {
            printErr("hint: this is the upstream QBE 1.3 amd64_win bug. Use the qbe bundled with Nox releases (noxc upgrade) or build the patched one with scripts/build_qbe.sh\n", .{});
        }
        if (std.mem.startsWith(u8, std.fs.path.basename(argv[0]), "wasm-ld") and std.mem.indexOf(u8, r.stderr, "undefined symbol") != null) {
            printErr("note: the wasm32-wasi runtime does not provide every native symbol; an `extern def` from a native library cannot be linked into a .wasm (see docs/tools/platforms.md)\n", .{});
        }
        return error.BuildFailed;
    }
}

/// Tarif dosyasıyla bağlar (`<kök>/lib/sysroot/<varyant>/link-<tür>.txt`, `scripts/gen_sysroots.py`): `{S}` → varyant dizini, `{OUT}` → çıktı,
/// `{INPUTS}` → nesneler; `extra` en sona eklenir. Kullanıcının `-lm`/`-lc`/`-lpthread`/`-ldl`i tarifte zaten vardır ve atlanır; Windows'ta diğer
/// `-lX` → `-defaultlib:X`.
fn crossLink(gpa: std.mem.Allocator, io: std.Io, a: std.mem.Allocator, install_root: []const u8, variant: []const u8, kind: []const u8, out: []const u8, inputs: []const []const u8, extra: []const []const u8) !void {
    const dir = try std.fmt.allocPrint(a, "{s}/lib/sysroot/{s}", .{ install_root, variant });
    const path = try std.fmt.allocPrint(a, "{s}/link-{s}.txt", .{ dir, kind });
    const text = std.Io.Dir.cwd().readFileAlloc(io, path, a, .limited(1024 * 1024)) catch {
        printErr("cross-link inputs for '{s}' are missing ({s}); reinstall Nox or rebuild them with: zig build\n", .{ variant, path });
        return error.BuildFailed;
    };
    var argv: std.ArrayListUnmanaged([]const u8) = .empty;
    var lines = std.mem.splitScalar(u8, text, '\n');
    var first = true;
    var coff = false;
    while (lines.next()) |raw| {
        const ln = std.mem.trim(u8, raw, " \r\t");
        if (ln.len == 0) continue;
        if (first) {
            first = false;
            coff = std.mem.eql(u8, ln, "lld-link");
            try argv.append(a, try llvmTool(io, a, ln));
            continue;
        }
        if (std.mem.eql(u8, ln, "{INPUTS}")) {
            try argv.appendSlice(a, inputs);
            continue;
        }
        const s1 = try std.mem.replaceOwned(u8, a, ln, "{S}", dir);
        try argv.append(a, try std.mem.replaceOwned(u8, a, s1, "{OUT}", out));
    }
    if (first) {
        printErr("cross-link recipe '{s}' is empty\n", .{path});
        return error.BuildFailed;
    }
    for (extra) |x| {
        if (std.mem.eql(u8, x, "-lm") or std.mem.eql(u8, x, "-lc") or std.mem.eql(u8, x, "-lpthread") or std.mem.eql(u8, x, "-ldl")) continue;
        if (coff and std.mem.startsWith(u8, x, "-l")) {
            try argv.append(a, try std.fmt.allocPrint(a, "-defaultlib:{s}", .{x[2..]}));
            continue;
        }
        try argv.append(a, x);
    }
    try runLlvmTool(gpa, io, argv.items);
}

/// 7.2b: macOS ana makinede macOS hedefi sistem `clang`/`cc` ile bağlanır; çapraz çalışma zamanı nesnesinin Zig compiler-rt başvuruları (ör. x86-64
/// `__zig_probe_stack`) paketteki `lib/sysroot/<varyant>/compiler_rt.o` ile çözülür (varsa).
fn appendMacCompilerRt(io: std.Io, a: std.mem.Allocator, argv: *std.ArrayListUnmanaged([]const u8), install_root: []const u8, variant: []const u8) !void {
    const p = try std.fmt.allocPrint(a, "{s}/lib/sysroot/{s}/compiler_rt.o", .{ install_root, variant });
    if (std.Io.Dir.accessAbsolute(io, p, .{})) |_| try argv.append(a, p) else |_| {}
}

/// Nesne baytlarında ardından 16 küçük onaltılık hane gelen ilk `NOXRT-ABI:` damgasının özet kısmı; yoksa `null`. Önek tek başına da
/// geçebilir (Debug nesnede sabit önek ayrı bir dize olarak bulunur), bu yüzden yalnız tam biçimli damga kabul edilir.
fn runtimeStampOf(data: []const u8) ?[]const u8 {
    const pre = @import("abi_layout").ABI_STAMP_PREFIX;
    var from: usize = 0;
    while (std.mem.indexOfPos(u8, data, from, pre)) |at| {
        const start = at + pre.len;
        from = at + 1;
        if (start + 16 > data.len) return null;
        const h = data[start .. start + 16];
        for (h) |c| {
            if (!((c >= '0' and c <= '9') or (c >= 'a' and c <= 'f'))) break;
        } else return h;
    }
    return null;
}

test "runtime ABI damgası: bulunur, eksik, kesik ya da yalnız önek olur" {
    const abi = @import("abi_layout");
    try std.testing.expectEqualStrings(&abi.ABI_HASH_HEX, runtimeStampOf("\x00\x7fELF..." ++ abi.ABI_STAMP ++ "\x00rest").?);
    try std.testing.expect(runtimeStampOf("no stamp here") == null);
    try std.testing.expect(runtimeStampOf("xx" ++ abi.ABI_STAMP_PREFIX ++ "0123") == null);
    try std.testing.expectEqualStrings(&abi.ABI_HASH_HEX, runtimeStampOf(abi.ABI_STAMP_PREFIX ++ "\x00 " ++ abi.ABI_STAMP).?);
    try std.testing.expectEqualStrings("0000000000000000", runtimeStampOf("a" ++ abi.ABI_STAMP_PREFIX ++ "0000000000000000").?);
    try std.testing.expect(std.mem.startsWith(u8, abi.ABI_STAMP, abi.ABI_STAMP_PREFIX) and abi.ABI_STAMP.len == abi.ABI_STAMP_PREFIX.len + 16);
}

fn appendFileStamp(io: std.Io, a: std.mem.Allocator, parts: *std.ArrayListUnmanaged([]const u8), path: []const u8) !void {
    var file = std.Io.Dir.openFileAbsolute(io, path, .{}) catch {
        try parts.append(a, path);
        try parts.append(a, "-");
        return;
    };
    defer file.close(io);
    const st = file.stat(io) catch {
        try parts.append(a, path);
        try parts.append(a, "-");
        return;
    };
    try parts.append(a, path);
    try parts.append(a, try std.fmt.allocPrint(a, "{d}:{d}", .{ st.size, st.mtime.nanoseconds }));
}

fn sourceStamp(io: std.Io, a: std.mem.Allocator, stamps: *std.StringHashMapUnmanaged([]const u8), path_arg: []const u8) !?[]const u8 {
    const cwd_abs = try std.process.currentPathAlloc(io, a);
    const abs_path = if (std.fs.path.isAbsolute(path_arg)) path_arg else try std.fs.path.resolve(a, &.{ cwd_abs, path_arg });
    const path_dir = std.fs.path.dirname(abs_path) orelse abs_path;
    const root = (try project.findProjectRoot(a, io, path_dir)) orelse return null;
    if (stamps.get(root)) |stamp| return stamp;
    var parts: std.ArrayListUnmanaged([]const u8) = .empty;
    try appendProjectSources(io, a, root, &parts);
    const hex = run_cache.hex16(run_cache.digest(parts.items));
    const stamp = try a.dupe(u8, &hex);
    try stamps.put(a, root, stamp);
    return stamp;
}

fn pathHasSkippedComponent(path: []const u8) bool {
    var it = std.mem.splitAny(u8, path, "/\\");
    while (it.next()) |part| {
        if (run_cache.shouldSkipDir(part)) return true;
    }
    return false;
}

/// Faz O §P.6: `path_arg`in proje kökünü (`nox.json`) arar; BULAMAZSA
/// `module_loader.resolveImports`in ESKİ (P.6'dan ÖNCEKİ) davranışına
/// BİREBİR düşer (yalnızca `nox.*` stdlib, `error.ModuleNotFound` mesajı
/// DEĞİŞMEDEN) — bu, manifestsiz KULLANIMIN (ki HÂLÂ geçerlidir) hiçbir
/// şekilde ETKİLENMEMESİNİ garanti eder. BULURSA: manifesti + kilit
/// dosyasını okur, `requires[]`in HER elemanı İÇİN ÖNCE `nox.lock`ta
/// ZATEN kilitli bir SHA VARSA VE o SHA'nın önbellek dizini HÂLÂ diskte
/// İSE `git`e HİÇ dokunmadan O dizini kullanır; AKSİ HALDE (ilk kez ya da
/// önbellek silinmiş) `fetch.fetchToCache`i çağırıp kilidi GÜNCELLER
/// (tüm bağımlılıklar çözüldükten SONRA `nox.lock` TEK seferde YENİDEN
/// yazılır). Son olarak `module_loader.resolveProjectImports`i (alias→
/// önbellek-dizini haritasıyla) çağırır.
fn resolveImportsForBuild(
    io: std.Io,
    a: std.mem.Allocator,
    user_module: ast.Module,
    path_arg: []const u8,
    nox_home: []const u8,
    resource_dirs: project.ResourceDirs,
    fetch_policy: fetch.FetchPolicy,
) !ast.Module {
    const cwd_abs = try std.process.currentPathAlloc(io, a);
    const path_dir = std.fs.path.dirname(path_arg) orelse ".";
    const start_dir = if (std.fs.path.isAbsolute(path_dir))
        try a.dupe(u8, path_dir)
    else
        try std.fs.path.resolve(a, &.{ cwd_abs, path_dir });

    const root = (try project.findProjectRoot(a, io, start_dir)) orelse {
        return module_loader.resolveImportsFrom(a, io, user_module, resource_dirs.stdlib_dir) catch |e| switch (e) {
            error.ModuleNotFound => {
                printErr("import: stdlib module not found (searched under {s})\n", .{resource_dirs.stdlib_dir});
                return error.BuildFailed;
            },
            else => |err| return err,
        };
    };

    const manifest = project.loadManifest(a, io, root) catch |e| {
        printErr("nox.json could not be read or is invalid ({s}): {t}\n", .{ root, e });
        return error.BuildFailed;
    };
    const lock = project.loadLockfile(a, io, root) catch |e| {
        printErr("nox.lock could not be read or is invalid ({s}): {t}\n", .{ root, e });
        return error.BuildFailed;
    };

    var roots: std.StringHashMapUnmanaged([]const u8) = .empty;
    var new_packages: std.ArrayListUnmanaged(project.LockedPackage) = .empty;
    try new_packages.appendSlice(a, lock.packages);
    var lock_changed = false;

    for (manifest.requires) |req| {
        cached: {
            var fetch_ref = req.ref;
            if (project.findLocked(lock, req.alias)) |locked| {
                const cache_dir = try fetch.cachedDirFor(a, nox_home, locked.repo, locked.resolved);
                if (std.Io.Dir.accessAbsolute(io, cache_dir, .{})) |_| {
                    try roots.put(a, req.alias, cache_dir);
                    break :cached;
                } else |_| {}
                // Faz P2.4 (bkz. proje belleği "P0/P1/P2 inceleme düzeltme
                // listesi" planı — GERÇEK, önceden keşfedilmemiş bir hata):
                // önbellek dizini KAYBOLMUŞ AMA `nox.lock`ta ZATEN kilitli
                // bir SHA VARSA, `req.ref`i (bir dal/etiket adı, HAREKETLİ
                // olabilir) DEĞİL, kilitli SHA'nın KENDİSİNİ getir — AKSİ
                // HALDE bir dal ref'i kilitlemeden SONRA ilerlemişse, SADECE
                // önbelleği temizlemek (`~/.nox` silmek, YENİ bir makine,
                // CI önbellek KAÇIRMASI) `nox.lock`ın VAR OLMA amacını
                // (`Lockfile`in belge notu: "TEKRARLANABİLİR derlemenin
                // bütün amacı BU") SESSİZCE BOZARDI. `req.repo != locked.
                // repo` İSE (manifest'te repo'nun KENDİSİ DEĞİŞTİYSE) eski
                // SHA BAŞKA bir depoya AİT olduğundan bu YOLA GİRİLMEZ,
                // `req.ref` (ilk-çözümleme benzeri) KULLANILMAYA DEVAM eder.
                if (std.mem.eql(u8, locked.repo, req.repo)) fetch_ref = locked.resolved;
            }
            // İlk kez GÖRÜLÜYOR YA DA önbellek dizini KAYBOLMUŞ — GERÇEKTEN
            // getir. Kilitli tam SHA önbellekte duruyorsa `fetchToCache`
            // `git` çağırmaz. Dal adı SHA'yı çözmek için klon ister.
            var sig_diag: ?[]const u8 = null;
            const dep_step = reporter(io).begin("Fetching {s} ({s}@{s})", .{ req.alias, req.repo, fetch_ref });
            const result = fetch.fetchToCache(a, io, nox_home, req.repo, fetch_ref, req.require_signed_commit, &sig_diag, fetch_policy) catch |e| {
                dep_step.fail();
                if (e == error.CommitSignatureRejected) {
                    printErr("could not fetch the package (alias={s}, repo={s}): commit signature verification failed:\n{s}\n", .{ req.alias, req.repo, sig_diag orelse "(git gave no explanation)" });
                } else {
                    printErr("could not fetch the package (alias={s}, repo={s}): {t}\n", .{ req.alias, req.repo, e });
                }
                return error.BuildFailed;
            };
            dep_step.done();
            try roots.put(a, req.alias, result.cache_dir);

            var found_idx: ?usize = null;
            for (new_packages.items, 0..) |p, i| {
                if (std.mem.eql(u8, p.alias, req.alias)) {
                    found_idx = i;
                    break;
                }
            }
            const new_entry: project.LockedPackage = .{ .alias = req.alias, .repo = req.repo, .ref = req.ref, .resolved = result.resolved_sha };
            if (found_idx) |i| new_packages.items[i] = new_entry else try new_packages.append(a, new_entry);
            lock_changed = true;
        }
    }

    if (lock_changed) {
        try project.saveLockfile(a, io, root, .{ .packages = new_packages.items });
    }

    return module_loader.resolveProjectImports(a, io, user_module, roots, resource_dirs.stdlib_dir, root) catch |e| switch (e) {
        error.ModuleNotFound => {
            printErr("import: module not found (neither under 'stdlib/' nor in a dependency directory)\n", .{});
            return error.BuildFailed;
        },
        error.UnknownImportAlias => {
            printErr("import: unknown alias, or project file not found (check the 'requires' list in {s}/nox.json, or make sure the .nox file exists under '{s}')\n", .{ root, root });
            return error.BuildFailed;
        },
        else => |err| return err,
    };
}

/// CWD'den yukarı doğru `nox.json`ı arar — bulamazsa `cmd_name`e özgü bir
/// hata basıp `exit(1)` çağırır (bir `.nox` dosyası argümanı ALMAYAN
/// `fetch`/`update` İÇİN — `resolveImportsForBuild`in aksine, bir dosya
/// yolunun dizininden DEĞİL, doğrudan CWD'den arar).
fn findProjectRootOrExit(io: std.Io, a: std.mem.Allocator, cmd_name: []const u8) ![]const u8 {
    const cwd_abs = try std.process.currentPathAlloc(io, a);
    return (try project.findProjectRoot(a, io, cwd_abs)) orelse {
        printErr("{s}: nox.json not found (you must be in the project root or one of its subdirectories)\n", .{cmd_name});
        std.process.exit(1);
    };
}

fn loadManifestOrExit(a: std.mem.Allocator, io: std.Io, root: []const u8) project.Manifest {
    return project.loadManifest(a, io, root) catch |e| {
        printErr("nox.json could not be read or is invalid ({s}): {t}\n", .{ root, e });
        std.process.exit(1);
    };
}

fn loadLockfileOrExit(a: std.mem.Allocator, io: std.Io, root: []const u8) project.Lockfile {
    return project.loadLockfile(a, io, root) catch |e| {
        printErr("nox.lock could not be read or is invalid ({s}): {t}\n", .{ root, e });
        std.process.exit(1);
    };
}

/// `resolveDependencies`in bir bağımlılık İÇİN ürettiği SONUÇ — `fetch`/
/// `update`in KENDİ özet çıktısını basmak İÇİN kullanılır.
const DepAction = enum {
    cached,
    fetched,
    updated,
    unchanged,
    /// Faz P2.4 (bkz. proje belleği "P0/P1/P2 inceleme düzeltme listesi"
    /// planı): önbellek dizini KAYBOLMUŞTU AMA `nox.lock`ta ZATEN kilitli
    /// bir SHA VARDI — `req.ref` (hareketli olabilir) DEĞİL, O SHA'nın
    /// KENDİSİ yeniden getirildi (`resolveDependencies`in SHA-kayması
    /// düzeltmesi). Bu, `force_refetch=false` İKEN de git'in ÇAĞRILDIĞI
    /// TEK durumdur — `.cached`DEN farklıdır (git ÇAĞRILDI), `.fetched`/
    /// `.updated`DAN farklıdır (kilitli SHA DEĞİŞMEDİ, sadece YENİDEN
    /// önbelleklendi).
    recached,
};
const DepOutcome = struct {
    alias: []const u8,
    repo: []const u8,
    action: DepAction,
    resolved: []const u8,
    previous_resolved: ?[]const u8,
};

/// `manifest.requires[]`in HER birini çözer — `resolveImportsForBuild`in
/// AYNI iç döngüsünün (bkz. onun belge notu) `fetch`/`update` İLE
/// PAYLAŞILAN bağımsız bir çekirdeğidir. **BİLİNÇLİ olarak
/// `resolveImportsForBuild`a DOKUNULMADI** — o ZATEN test edilmiş/load-
/// bearing bir yol, bu YENİ, AYRI bir fonksiyondur (riski AZALTMAK İçin,
/// `nox.thread`/`ThreadChannel` fazlarının AYNI "mevcut load-bearing
/// koda dokunmadan yanına ekle" disiplinini SÜRDÜRÜR).
///
/// `force_refetch` `false` İSE (`fetch`in davranışı) ZATEN kilitli+
/// önbellekte mevcut bir bağımlılığa HİÇ DOKUNULMAZ (`.cached` sonucu).
/// `true` İSE (`update`) HER bağımlılık `req.ref`den YENİDEN çözülür (bir
/// dal/tag'in İLERLEMİŞ OLABİLECEĞİ varsayımıyla, Go'nun `go get -u`suyla
/// AYNI kavram) — `git` HER durumda ÇAĞRILIR, ama SONUÇ AYNI SHA'ya
/// çözülürse (`ref` ZATEN bir SHA'ysa ya da dal HİÇ ilerlemediyse)
/// `.unchanged` olarak işaretlenir (`.updated` DEĞİL — çağıranın "kaç
/// tanesi GERÇEKTEN değişti" özetini DOĞRU basabilmesi İÇİN).
fn resolveDependencies(
    a: std.mem.Allocator,
    io: std.Io,
    nox_home: []const u8,
    manifest: project.Manifest,
    lock: project.Lockfile,
    force_refetch: bool,
    fetch_policy: fetch.FetchPolicy,
) !struct { packages: []project.LockedPackage, outcomes: []DepOutcome, changed: bool } {
    var new_packages: std.ArrayListUnmanaged(project.LockedPackage) = .empty;
    try new_packages.appendSlice(a, lock.packages);
    var outcomes: std.ArrayListUnmanaged(DepOutcome) = .empty;
    var changed = false;

    for (manifest.requires) |req| {
        const locked_opt = project.findLocked(lock, req.alias);
        if (!force_refetch) {
            if (locked_opt) |locked| {
                const cache_dir = try fetch.cachedDirFor(a, nox_home, locked.repo, locked.resolved);
                if (std.Io.Dir.accessAbsolute(io, cache_dir, .{})) |_| {
                    try outcomes.append(a, .{ .alias = req.alias, .repo = req.repo, .action = .cached, .resolved = locked.resolved, .previous_resolved = null });
                    continue;
                } else |_| {}
            }
        }

        // Faz P2.4 (bkz. proje belleği "P0/P1/P2 inceleme düzeltme listesi"
        // planı — GERÇEK, önceden keşfedilmemiş bir hata, `resolveImportsForBuild`
        // İLE AYNI gerekçe): `force_refetch=false` İKEN (yani `fetch`),
        // önbellek dizini KAYBOLMUŞTU AMA ZATEN kilitli bir SHA VARSA (VE
        // `repo` DEĞİŞMEDİYSE), `req.ref`i (hareketli olabilir) DEĞİL,
        // kilitli SHA'nın KENDİSİNİ getir — `force_refetch=true` İKEN
        // (`update`) BU YOLA HİÇ GİRİLMEZ, `req.ref` HER ZAMAN yeniden
        // çözülür (bu, "update"in TAM OLARAK YAPMASI GEREKEN şey).
        const cache_was_missing_for_locked = !force_refetch and locked_opt != null and std.mem.eql(u8, locked_opt.?.repo, req.repo);
        const fetch_ref = if (cache_was_missing_for_locked) locked_opt.?.resolved else req.ref;

        const previous = if (locked_opt) |locked| locked.resolved else null;
        var sig_diag: ?[]const u8 = null;
        const dep_step = reporter(io).begin("Fetching {s} ({s}@{s})", .{ req.alias, req.repo, fetch_ref });
        const result = fetch.fetchToCache(a, io, nox_home, req.repo, fetch_ref, req.require_signed_commit, &sig_diag, fetch_policy) catch |e| {
            dep_step.fail();
            if (e == error.CommitSignatureRejected) {
                printErr("could not fetch the package (alias={s}, repo={s}): commit signature verification failed:\n{s}\n", .{ req.alias, req.repo, sig_diag orelse "(git gave no explanation)" });
            } else {
                printErr("could not fetch the package (alias={s}, repo={s}): {t}\n", .{ req.alias, req.repo, e });
            }
            std.process.exit(1);
        };
        dep_step.done();

        var found_idx: ?usize = null;
        for (new_packages.items, 0..) |p, i| {
            if (std.mem.eql(u8, p.alias, req.alias)) {
                found_idx = i;
                break;
            }
        }
        const new_entry: project.LockedPackage = .{ .alias = req.alias, .repo = req.repo, .ref = req.ref, .resolved = result.resolved_sha };
        if (found_idx) |i| new_packages.items[i] = new_entry else try new_packages.append(a, new_entry);

        const same_as_before = if (previous) |p| std.mem.eql(u8, p, result.resolved_sha) else false;
        if (!same_as_before) changed = true;

        const action: DepAction = if (cache_was_missing_for_locked) .recached else if (previous == null) .fetched else if (same_as_before) .unchanged else .updated;
        try outcomes.append(a, .{ .alias = req.alias, .repo = req.repo, .action = action, .resolved = result.resolved_sha, .previous_resolved = previous });
    }

    return .{ .packages = new_packages.items, .outcomes = outcomes.items, .changed = changed };
}

fn shortSha(sha: []const u8) []const u8 {
    return if (sha.len > 7) sha[0..7] else sha;
}

/// `noxc fetch` — Faz CC.2 (bkz. nox-teknik-spesifikasyon.md §3.54):
/// mevcut projenin `nox.json`daki `requires[]`ini, `build`/`run`/`test`in
/// ZATEN uyguladığı "otomatik, gerektiğinde getir" akışının AYNISIYLA —
/// ama BİR `.nox` dosyası derlemeden — önbelleğe DOLDURUR. ZATEN kilitli+
/// önbellekte olan bağımlılıklara DOKUNULMAZ.
fn cmdFetch(io: std.Io, a: std.mem.Allocator, args: []const []const u8, nox_home: []const u8, fetch_policy: fetch.FetchPolicy) !void {
    _ = args;
    const root = try findProjectRootOrExit(io, a, "fetch");
    const manifest = loadManifestOrExit(a, io, root);
    const lock = loadLockfileOrExit(a, io, root);

    if (manifest.requires.len == 0) {
        std.debug.print("fetch: nox.json has no dependencies ('requires' is empty)\n", .{});
        return;
    }

    const result = try resolveDependencies(a, io, nox_home, manifest, lock, false, fetch_policy);
    if (result.changed) {
        try project.saveLockfile(a, io, root, .{ .packages = result.packages });
    }

    var fetched: usize = 0;
    var cached: usize = 0;
    var recached: usize = 0;
    for (result.outcomes) |o| {
        switch (o.action) {
            .fetched => {
                fetched += 1;
                std.debug.print("fetched: {s} ({s}@{s})\n", .{ o.alias, o.repo, shortSha(o.resolved) });
            },
            .cached => {
                cached += 1;
                std.debug.print("already up to date: {s} ({s})\n", .{ o.alias, shortSha(o.resolved) });
            },
            .recached => {
                recached += 1;
                std.debug.print("cache rebuilt (from the locked SHA): {s} ({s})\n", .{ o.alias, shortSha(o.resolved) });
            },
            .updated, .unchanged => unreachable, // force_refetch=false bunlari asla uretmez
        }
    }
    std.debug.print("fetch complete: {d} fetched, {d} already up to date, {d} re-cached\n", .{ fetched, cached, recached });
}

/// `noxc update` — `fetch`in AKSİNE, HER bağımlılığı `req.ref`den
/// KOŞULSUZ yeniden çözer (bkz. `resolveDependencies`in
/// `force_refetch=true`ı) — `nox.lock`taki kilitli SHA'ları GÜNCELLER.
fn cmdUpdate(io: std.Io, a: std.mem.Allocator, args: []const []const u8, nox_home: []const u8, fetch_policy: fetch.FetchPolicy) !void {
    _ = args;
    const root = try findProjectRootOrExit(io, a, "update");
    const manifest = loadManifestOrExit(a, io, root);
    const lock = loadLockfileOrExit(a, io, root);

    if (manifest.requires.len == 0) {
        std.debug.print("update: nox.json has no dependencies ('requires' is empty)\n", .{});
        return;
    }

    const result = try resolveDependencies(a, io, nox_home, manifest, lock, true, fetch_policy);
    try project.saveLockfile(a, io, root, .{ .packages = result.packages });

    var updated: usize = 0;
    var unchanged: usize = 0;
    for (result.outcomes) |o| {
        switch (o.action) {
            .updated => {
                updated += 1;
                std.debug.print("updated: {s} {s} -> {s}\n", .{ o.alias, shortSha(o.previous_resolved.?), shortSha(o.resolved) });
            },
            .unchanged => {
                unchanged += 1;
                std.debug.print("unchanged: {s} ({s})\n", .{ o.alias, shortSha(o.resolved) });
            },
            .fetched => {
                updated += 1;
                std.debug.print("newly locked: {s} ({s}@{s})\n", .{ o.alias, o.repo, shortSha(o.resolved) });
            },
            .cached => unreachable, // force_refetch=true asla .cached uretmez
            .recached => unreachable, // force_refetch=true asla .recached uretmez (bkz. DepAction.recached'in belge notu)
        }
    }
    std.debug.print("update complete: {d} updated, {d} unchanged\n", .{ updated, unchanged });
}

/// `dir`/`name`i birleştirir — `dir == "."` İSE (varsayılan, `noxc init`in
/// argümansız çağrısı) YALIN `name`i döner (kullanıcıya "./nox.json"
/// yerine "nox.json" GİBİ temiz mesajlar/yollar basmak İÇİN).
fn joinIfNeeded(a: std.mem.Allocator, dir: []const u8, name: []const u8) ![]const u8 {
    if (std.mem.eql(u8, dir, ".")) return name;
    return std.fmt.allocPrint(a, "{s}/{s}", .{ dir, name });
}

/// `noxc init [proje-adi]` — Faz CC.2.2 (bkz. nox-teknik-spesifikasyon.md
/// §3.56): Cargo/Go tarzı proje iskeleti oluşturucu. Argüman VERİLMEZSE
/// (`cargo init` deseni) CWD'nin KENDİSİNDE, CWD'nin taban adını proje
/// adı olarak KULLANARAK; VERİLİRSE (`cargo new` deseni) O adla YENİ bir
/// alt dizin OLUŞTURUP İÇİNDE başlatır. `nox.json`/`main.nox` ZATEN
/// VARSA ÜZERİNE YAZILMAZ (net bir hatayla exit 1) — var olan bir
/// projeyi YANLIŞLIKLA silmemek İçin.
fn cmdInit(io: std.Io, a: std.mem.Allocator, args: []const []const u8) !void {
    const has_name_arg = args.len > 0 and args[0].len > 0;
    const target_dir: []const u8 = if (has_name_arg) args[0] else ".";
    const project_name: []const u8 = if (has_name_arg) args[0] else blk: {
        const cwd = try std.process.currentPathAlloc(io, a);
        break :blk std.fs.path.basename(cwd);
    };

    if (has_name_arg) {
        std.Io.Dir.cwd().createDirPath(io, target_dir) catch |e| {
            printErr("init: could not create the directory ({s}): {t}\n", .{ target_dir, e });
            std.process.exit(1);
        };
    }

    const manifest_path = try joinIfNeeded(a, target_dir, "nox.json");
    if (std.Io.Dir.cwd().access(io, manifest_path, .{})) |_| {
        printErr("init: '{s}' already exists, not overwriting\n", .{manifest_path});
        std.process.exit(1);
    } else |_| {}

    const manifest_json = try std.fmt.allocPrint(a,
        \\{{
        \\  "name": "{s}",
        \\  "entry": "main.nox"
        \\}}
        \\
    , .{project_name});
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = manifest_path, .data = manifest_json });

    const main_path = try joinIfNeeded(a, target_dir, "main.nox");
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = main_path, .data = "print(\"merhaba, nox!\")\n" });

    // `.gitignore` ZATEN VARSA (ör. `noxc init`, GİT DEPOSU olan bir
    // dizinde çalıştırıldığında) DOKUNULMAZ — SADECE YENİ bir proje İÇİN
    // makul bir varsayılan sağlanır.
    const gitignore_path = try joinIfNeeded(a, target_dir, ".gitignore");
    if (std.Io.Dir.cwd().access(io, gitignore_path, .{})) |_| {} else |_| {
        // `.nox/` — üçüncü-taraf paket önbelleği/derlenmiş-ikili önbelleği
        // (bkz. `compiler/main.zig`nin `.nox/cache/bin` notu); `main` —
        // `noxc build`in varsayılan `entry`den (`main.nox`) ürettiği
        // ikilinin adı. `nox.lock` KASITLI olarak İGNORE EDİLMEZ (VCS'e
        // commit EDİLMESİ GEREKİR — bkz. `project.zig`nin belge notu).
        try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = gitignore_path, .data = ".nox/\nmain\n" });
    }

    printOk("created: {s}, {s}\n", .{ manifest_path, main_path });
}

/// `noxc check <dosya.nox>` — Faz CC.2.2: SADECE lex→parse→import
/// çözümü→tip denetimi çalıştırır — ownership analizi/codegen/`qbe`/`cc`
/// (`buildOne`in AKSİNE) HİÇ TETİKLENMEZ. Editör entegrasyonu/hızlı geri
/// bildirim İÇİN — `noxc build`in TAM derleme MALİYETİNE (bir native
/// binary ÜRETMEK) katlanmadan "bu dosya GEÇERLİ mi?" sorusunu YANITLAR.
/// `buildOne`in AYNI ÖN EKİNİ (lex/parse/import-çözümü/checker) BİLİNÇLİ
/// olarak YİNELER (AYRI bir fonksiyon — `buildOne`a `codegen'e kadar mı
/// gidilsin` bayrağı EKLEMEK yerine, o ZATEN karmaşık fonksiyonu daha da
/// dallandırmamak İçin).
fn cmdCheck(gpa: std.mem.Allocator, io: std.Io, a: std.mem.Allocator, args: []const []const u8, nox_home: []const u8, resource_dirs: project.ResourceDirs, fetch_policy: fetch.FetchPolicy) !void {
    const opts = parseBuildOpts(args);
    const path_arg = opts.path orelse {
        std.debug.print("usage: noxc check [--profile <hosted|freestanding>] <file.nox>\n", .{});
        std.process.exit(1);
    };

    const source = try std.Io.Dir.cwd().readFileAlloc(io, path_arg, gpa, .limited(1024 * 1024));
    defer gpa.free(source);

    const user_module = try parseUserSource(a, source, path_arg);
    const module = try resolveImportsForBuild(io, a, user_module, path_arg, nox_home, resource_dirs, fetch_policy);

    var checker_state = checker.Checker.init(a);
    applyDeniedCapabilities(&checker_state);
    checker_state.profile = opts.profile;
    checker_state.mobile_mask = mobileMaskOf(if (opts.profile == .hosted and opts.target != null) qbe_target.hostedTargetInfo(opts.target.?) else null);
    checker_state.wasm_target = if (opts.profile == .hosted and opts.target != null) (if (qbe_target.hostedTargetInfo(opts.target.?)) |ht| ht.wasm else false) else false;
    checker_state.wasm_freestanding = if (opts.profile == .hosted and opts.target != null) (if (qbe_target.hostedTargetInfo(opts.target.?)) |ht| ht.wasm_freestanding else false) else false;
    // `build` ile aynı backend'e göre denetle (checker'ın `spawn` tip kuralları backend'e bağlıdır).
    checker_state.backend = if (resolveRelease(gpa, io, opts.backend, opts.profile, opts.target, opts.emit_asm, opts.debug_info)) .llvm else .qbe;
    checker_state.strict_spawn_shared_mutation = opts.strict_spawn_shared;
    checker_state.checkModule(module) catch |e| {
        printErr("type error ({t}): {s}\n", .{ e, checker_state.diagnostic orelse "(no message)" });
        std.process.exit(1);
    };
    if (checker_state.diagnostics.items.len > 0) {
        for (checker_state.diagnostics.items) |d| {
            printErr("type error ({t}): {s}\n", .{ d.code, d.message });
        }
        std.process.exit(1);
    }

    printOk("no type errors: {s}\n", .{path_arg});
}

/// `noxc expand <dosya.nox>` — Faz 1 decorator (bkz. plan dosyası
/// "Decorator sözdizimi + metadata-tabanlı metaprogramming" §6): derleyicinin
/// decorator'lardan ÇIKARDIĞI metadata'yı insan-okunur biçimde YAZDIRIR.
/// Metadata-only tasarım GEREĞİ GERÇEK bir kod dönüşümü YOKTUR — bu YÜZDEN
/// "üretilen kod" GÖSTERİLMEZ, yalnızca `checker.zig`nin `registerDecorators`
/// ının topladığı `decorated_functions` listesi (`cmdCheck` İLE AYNI
/// derleme adımlarından SONRA) DÖKÜLÜR. Kullanıcının decorator'larının
/// DOĞRU ayrıştırıldığını/geçerli argümanlar TAŞIDIĞINI DOĞRULAMASI İçİndir.
/// UR-002 (NoxPy): `@export` taşıyan ÜST-DÜZEY kullanıcı işlevlerini `--host-abi` sarmalayıcı betimleyicilerine çevirir (UR-007 `expand --json` ile AYNI küme). Desteklenen tipler:
/// `int`, `float`, `bool`, `str`, `bytes` (parametre); dönüşte ayrıca `None`. Başka tip açık iletiyle reddedilir (sınıf/liste/Optional host sınırından geçmez).
/// v2.2.116 (UR-016.3/16.4): komut satırı bayraklarından `public_api.Spec`.
fn exportSpecFromFlags(a: std.mem.Allocator) !public_api.Spec {
    var spec: public_api.Spec = .{ .public = g_export_public, .strict = g_strict_export };
    if (g_export_modules) |m| spec.modules = try splitCommaList(a, m);
    if (g_export_select) |s| spec.select = try splitCommaList(a, s);
    const specs = try a.alloc(public_api.Specialization, g_specialize_n);
    for (g_specialize_buf[0..g_specialize_n], 0..) |raw, i| {
        specs[i] = public_api.parseSpecialization(a, raw) catch {
            printErr("--specialize '{s}': expected 'Name[Type, ...]=ExportName' (e.g. \"Series[float]=FloatSeries\")\n", .{raw});
            return error.BuildFailed;
        };
    }
    spec.specs = specs;
    return spec;
}

fn splitCommaList(a: std.mem.Allocator, s: []const u8) ![]const []const u8 {
    var out: std.ArrayListUnmanaged([]const u8) = .empty;
    var it = std.mem.splitScalar(u8, s, ',');
    while (it.next()) |part| {
        const t = std.mem.trim(u8, part, " ");
        if (t.len > 0) try out.append(a, t);
    }
    return out.toOwnedSlice(a);
}

/// `entry_path`in projesinde noktalı modül adının (`errors`, `sub.deep`, `dep.values`) dosyası: `<kök>/<yol>.nox`, `<kök>/src/<yol>.nox`, ya da ilk segment bir
/// `requires[]` takma adıysa `nox.lock`taki önbellek dizini (önce `noxc fetch`).
fn resolveExportModuleFile(io: std.Io, a: std.mem.Allocator, entry_path: []const u8, nox_home: []const u8, dotted: []const u8) ![]const u8 {
    const cwd_abs = try std.process.currentPathAlloc(io, a);
    const dir = std.fs.path.dirname(entry_path) orelse ".";
    const start = if (std.fs.path.isAbsolute(dir)) try a.dupe(u8, dir) else try std.fs.path.resolve(a, &.{ cwd_abs, dir });
    const root = (try project.findProjectRoot(a, io, start)) orelse start;
    const rel = try a.dupe(u8, dotted);
    for (rel) |*c| if (c.* == '.') {
        c.* = '/';
    };
    const c1 = try std.fmt.allocPrint(a, "{s}/{s}.nox", .{ root, rel });
    if (std.Io.Dir.accessAbsolute(io, c1, .{})) |_| return c1 else |_| {}
    const c2 = try std.fmt.allocPrint(a, "{s}/src/{s}.nox", .{ root, rel });
    if (std.Io.Dir.accessAbsolute(io, c2, .{})) |_| return c2 else |_| {}
    const slash = std.mem.indexOfScalar(u8, rel, '/');
    if (slash) |sl| {
        const lock = project.loadLockfile(a, io, root) catch return error.ModuleNotFound;
        if (project.findLocked(lock, rel[0..sl])) |locked| {
            const cache = try fetch.cachedDirFor(a, nox_home, locked.repo, locked.resolved);
            const d1 = try std.fmt.allocPrint(a, "{s}/{s}.nox", .{ cache, rel[sl + 1 ..] });
            if (std.Io.Dir.accessAbsolute(io, d1, .{})) |_| return d1 else |_| {}
            const d2 = try std.fmt.allocPrint(a, "{s}/src/{s}.nox", .{ cache, rel[sl + 1 ..] });
            if (std.Io.Dir.accessAbsolute(io, d2, .{})) |_| return d2 else |_| {}
        }
    }
    return error.ModuleNotFound;
}

/// `--export-public` & co. dönüşümünü giriş modülüne uygular: plan → atlanan sembol tanıları (stderr, satır başına JSON) → sentezlenen metin kaynağın sonuna
/// eklenip yeniden ayrıştırılır → `@export` işaretleri. Dönen plan, sonraki her yeniden ayrıştırmadan sonra `public_api.applyMarks` ile yeniden uygulanmalıdır.
fn applyExportSpec(io: std.Io, a: std.mem.Allocator, user_module: *ast.Module, src: *[]const u8, path_arg: []const u8, nox_home: []const u8) !?public_api.Plan {
    const spec = try exportSpecFromFlags(a);
    if (!spec.active()) return null;
    var wanted: std.StringHashMapUnmanaged(void) = .empty;
    for (spec.modules) |m| try wanted.put(a, m, {});
    for (spec.select) |s| if (std.mem.lastIndexOfScalar(u8, s, '.')) |d| try wanted.put(a, s[0..d], {});
    for (spec.specs) |sp| if (sp.module) |m| try wanted.put(a, m, {});
    const entry_mod = moduleNameFromPath(path_arg);
    _ = wanted.remove(entry_mod);
    var others: std.ArrayListUnmanaged(public_api.ModuleSrc) = .empty;
    var wit = wanted.keyIterator();
    while (wit.next()) |k| {
        const file = resolveExportModuleFile(io, a, path_arg, nox_home, k.*) catch {
            printErr("--export-modules: module '{s}' not found (looked under the project root, its src/ and locked dependencies; run 'noxc fetch' first)\n", .{k.*});
            return error.BuildFailed;
        };
        const msrc = std.Io.Dir.cwd().readFileAlloc(io, file, a, .limited(1024 * 1024)) catch {
            printErr("--export-modules: cannot read '{s}'\n", .{file});
            return error.BuildFailed;
        };
        try others.append(a, .{ .dotted = k.*, .module = try parseUserSource(a, msrc, file) });
    }
    const p = try public_api.plan(a, user_module.*, entry_mod, spec, others.items);
    if (spec.strict) {
        if (try public_api.strictError(a, p)) |msg| {
            printErr("{s}", .{msg});
            return error.BuildFailed;
        }
    }
    if (p.skipped.len > 0) {
        var ebuf: std.Io.Writer.Allocating = .init(a);
        for (p.skipped) |s| try public_api.writeSkipJson(&ebuf.writer, s);
        printErr("{s}", .{ebuf.written()});
    }
    if (p.text.len > 0) {
        src.* = try std.mem.concat(a, u8, &.{ src.*, "\n", p.text });
        user_module.* = try parseUserSource(a, src.*, path_arg);
    }
    try public_api.applyMarks(a, user_module, &p.marks);
    return p;
}

fn validateHostModuleName(module_name: []const u8) !void {
    for (module_name) |c| {
        if (!(std.ascii.isAlphanumeric(c) or c == '_')) {
            printErr("--module-name '{s}': only letters, digits and '_' are allowed\n", .{module_name});
            return error.BuildFailed;
        }
    }
}

fn collectHostExports(a: std.mem.Allocator, user_module: ast.Module, st: *checker.Checker, module_name: []const u8) !codegen.HostAbiOpts {
    try validateHostModuleName(module_name);
    var list: std.ArrayListUnmanaged(codegen.HostExport) = .empty;
    for (user_module.body) |stmt| {
        if (stmt.kind != .func_def) continue;
        const fd = stmt.kind.func_def;
        var is_export = false;
        for (fd.decorators) |d| {
            if (std.mem.eql(u8, d.name, "export")) is_export = true;
        }
        if (!is_export) continue;
        const sig = st.functions.get(fd.name) orelse continue;
        if (fd.type_params.len > 0) {
            printErr("--host-abi: '@export def {s}' cannot be generic\n", .{fd.name});
            return error.BuildFailed;
        }
        // UR-011: `@export async def` → C başlatma sarmalayıcısı (`nox_host_async_start_<modül>_<ad>`); Nox tarafında sentezlenen `nox_host_astart_<ad>` (Task dönen, senkron) çağrılır.
        if (fd.is_async) {
            const start_name = try std.fmt.allocPrint(a, "nox_host_astart_{s}", .{fd.name});
            const asig = st.functions.get(start_name) orelse {
                printErr("--host-abi: '@export async def {s}': the async start adapter could not be generated\n", .{fd.name});
                return error.BuildFailed;
            };
            const akinds = try a.alloc(codegen.HostKind, asig.params.len);
            for (asig.params, 0..) |pt, i| {
                const orig = fd.params[i].type_expr;
                akinds[i] = if (host_adapt.isContainerish(orig)) .value else hostKindOf(pt, false) orelse {
                    printErr("--host-abi: '@export async def {s}': parameter {d} has type '{s}' which cannot cross the host ABI\n", .{ fd.name, i + 1, tc_types.toAlloc(a, pt) catch "?" });
                    return error.BuildFailed;
                };
            }
            try list.append(a, .{ .name = start_name, .params = akinds, .ret = .none, .export_name = host_adapt.exportNameOf(fd.name), .is_async = true, .param_classes = try hostParamClasses(a, st, asig.params) });
            continue;
        }
        // UR-008: konteyner/Optional imzalı işlevler için sentezlenen adaptör çağrılır (parametreler `NoxHostValue` = int, dönüş `int`), sembol adı kullanıcı işlevinindir.
        if (st.functions.get(try host_adapt.adapterName(a, fd.name))) |asig| {
            const akinds = try a.alloc(codegen.HostKind, asig.params.len);
            for (asig.params, 0..) |pt, i| akinds[i] = hostKindOf(pt, false) orelse {
                printErr("--host-abi: '@export def {s}': parameter {d} has type '{s}' which cannot cross the host ABI\n", .{ fd.name, i + 1, tc_types.toAlloc(a, pt) catch "?" });
                return error.BuildFailed;
            };
            const ark = hostKindOf(asig.return_type, true) orelse {
                printErr("--host-abi: '@export def {s}': return type '{s}' cannot cross the host ABI\n", .{ fd.name, tc_types.toAlloc(a, asig.return_type) catch "?" });
                return error.BuildFailed;
            };
            try list.append(a, .{ .name = try host_adapt.adapterName(a, fd.name), .params = akinds, .ret = ark, .export_name = host_adapt.exportNameOf(fd.name) });
            continue;
        }
        const kinds = try a.alloc(codegen.HostKind, sig.params.len);
        for (sig.params, 0..) |pt, i| {
            kinds[i] = hostKindOf(pt, false) orelse {
                printErr("--host-abi: '@export def {s}': parameter '{s}' has type '{s}' which cannot cross the host ABI (supported: int, float, bool, str, bytes, class instances as handles)\n", .{ fd.name, fd.params[i].name, tc_types.toAlloc(a, pt) catch "?" });
                return error.BuildFailed;
            };
        }
        const rk = hostKindOf(sig.return_type, true) orelse {
            printErr("--host-abi: '@export def {s}': return type '{s}' cannot cross the host ABI (supported: int, float, bool, str, bytes, class instances as handles, None)\n", .{ fd.name, tc_types.toAlloc(a, sig.return_type) catch "?" });
            return error.BuildFailed;
        };
        try list.append(a, .{ .name = fd.name, .params = kinds, .ret = rk, .export_name = if (std.mem.eql(u8, host_adapt.exportNameOf(fd.name), fd.name)) null else host_adapt.exportNameOf(fd.name), .param_classes = try hostParamClasses(a, st, sig.params) });
    }
    // UR-009: konteyner adaptörlerinin kullandığı sınıfların `nox_hv_obj_<Sınıf>` kısayolları (extern bildirimlerinden okunur).
    var classes: std.ArrayListUnmanaged([]const u8) = .empty;
    const obj_prefix = "nox_hv_obj_";
    for (user_module.body) |stmt| {
        if (stmt.kind != .extern_def) continue;
        const n = stmt.kind.extern_def.name;
        if (std.mem.startsWith(u8, n, obj_prefix) and !std.mem.eql(u8, n, "nox_hv_obj_take")) try classes.append(a, n[obj_prefix.len..]);
    }
    return .{ .module_name = module_name, .exports = try list.toOwnedSlice(a), .classes = try classes.toOwnedSlice(a) };
}

/// `.class` parametreleri için kabul edilen ad kümesi (`"Counter|SubA|SubB"`: sınıf + tüm torunları); diğer parametreler için boş.
fn hostParamClasses(a: std.mem.Allocator, st: *checker.Checker, params: []const tc_types.Type) ![]const []const u8 {
    const out = try a.alloc([]const u8, params.len);
    for (params, 0..) |pt, i| {
        out[i] = "";
        if (pt != .class) continue;
        if (st.tuple_elem_types.contains(pt.class)) continue;
        // 4.9b: torunlar ada göre sıralı (önceden hash sırası; Nox kod üreteci aynı listeyi üretir).
        var subs: std.ArrayListUnmanaged([]const u8) = .empty;
        var it = st.classes.iterator();
        while (it.next()) |e| {
            if (std.mem.eql(u8, e.key_ptr.*, pt.class)) continue;
            var cur: ?[]const u8 = e.value_ptr.*.base;
            var guard: usize = 0;
            while (cur) |b| : (guard += 1) {
                if (guard > 64) break;
                if (std.mem.eql(u8, b, pt.class)) {
                    try subs.append(a, e.key_ptr.*);
                    break;
                }
                cur = if (st.classes.get(b)) |ci| ci.base else null;
            }
        }
        std.mem.sort([]const u8, subs.items, {}, struct {
            fn lt(_: void, x: []const u8, y: []const u8) bool {
                return std.mem.lessThan(u8, x, y);
            }
        }.lt);
        var buf: std.ArrayListUnmanaged(u8) = .empty;
        try buf.appendSlice(a, pt.class);
        for (subs.items) |sn| {
            try buf.append(a, '|');
            try buf.appendSlice(a, sn);
        }
        out[i] = buf.items;
    }
    return out;
}

fn hostKindOf(t: tc_types.Type, is_ret: bool) ?codegen.HostKind {
    return switch (t) {
        .int => .int,
        .float => .float,
        .boolean => .bool,
        .str => .str,
        .bytes => .bytes,
        .class => .handle, // UR-006: sınıf örnekleri `NoxHostHandle` olarak geçer
        .none => if (is_ret) .none else null,
        else => null,
    };
}

/// UR-007 (NoxPy): `noxc expand --json` modül adı varsayılanı: dosya adı, `.nox`suz; geçersiz karakterler `_`.
fn moduleNameFromPath(path: []const u8) []const u8 {
    const base = std.fs.path.basename(path);
    return if (std.mem.endsWith(u8, base, ".nox")) base[0 .. base.len - 4] else base;
}

fn writeJsonString(w: *std.Io.Writer, s: []const u8) !void {
    try w.writeByte('"');
    for (s) |c| switch (c) {
        '"' => try w.writeAll("\\\""),
        '\\' => try w.writeAll("\\\\"),
        '\n' => try w.writeAll("\\n"),
        '\r' => try w.writeAll("\\r"),
        '\t' => try w.writeAll("\\t"),
        0...8, 11, 12, 14...31 => try w.print("\\u{x:0>4}", .{c}),
        else => try w.writeByte(c),
    };
    try w.writeByte('"');
}

/// UR-008 (NoxPy, v2.2.85): sabit varsayılan değer `{"type": ..., "value": ...}` olarak (checker yalnızca sabit literalleri kabul eder; `-` ön ekli sayılar dahil, `None` → `{"type": "None", "value": null}`);
/// varsayılan yoksa `null`. Baytlar küçük harf onaltılık dizge olarak (`"hex"`).
fn writeDefaultJson(w: *std.Io.Writer, d: ?ast.Expr) !void {
    const e = d orelse return w.writeAll("null");
    switch (e) {
        .int_lit => |v| try w.print("{{\"type\": \"int\", \"value\": {d}}}", .{v}),
        .float_lit => |v| try w.print("{{\"type\": \"float\", \"value\": {d}}}", .{v}),
        .bool_lit => |v| try w.print("{{\"type\": \"bool\", \"value\": {s}}}", .{if (v) "true" else "false"}),
        .none_lit => try w.writeAll("{\"type\": \"None\", \"value\": null}"),
        .string_lit => |s| {
            try w.writeAll("{\"type\": \"str\", \"value\": ");
            try writeJsonString(w, s);
            try w.writeAll("}");
        },
        .bytes_lit => |b| {
            try w.writeAll("{\"type\": \"bytes\", \"hex\": \"");
            for (b) |c| try w.print("{x:0>2}", .{c});
            try w.writeAll("\"}");
        },
        .unary => |u| switch (u.operand.*) {
            .int_lit => |v| try w.print("{{\"type\": \"int\", \"value\": {d}}}", .{-v}),
            .float_lit => |v| try w.print("{{\"type\": \"float\", \"value\": {d}}}", .{-v}),
            else => try w.writeAll("null"),
        },
        else => try w.writeAll("null"),
    }
}

/// UR-008 (NoxPy, v2.2.86): parametre/dönüşün C sınırındaki taşıma biçimi — `scalar` (int/float/bool), `span` (str/bytes: veri+uzunluk), `handle` (sınıf: `NoxHostHandle`),
/// `value` (konteyner/Optional/tuple: `NoxHostValue`), `none` (yalnız dönüş).
/// UR-010: `nox.host.HostObject` (derleyicinin mangled sınıf adı) — `external_ref` olarak taşınır.
const host_object_class = "nox_host_HostObject";

fn marshalOf(checker_state: *checker.Checker, t: tc_types.Type) []const u8 {
    return switch (t) {
        .int, .float, .boolean, .fixed_int => "scalar",
        .str, .bytes => "span",
        .none => "none",
        .list, .dict, .optional => "value",
        .class => |name| if (std.mem.eql(u8, name, host_object_class)) "external_ref" else if (checker_state.tuple_elem_types.contains(name)) "value" else "handle",
        else => "unsupported",
    };
}

/// UR-008 (NoxPy, v2.2.85): `expand --json` tip dizgeleri KANONİK yüzey yazımıyla verilir: sentezlenmiş `tuple__int_str` sınıfı `tuple[int, str]` olarak yazılır
/// (eleman tipleri `Checker.tuple_elem_types`ten); `list`/`dict`/`T | None` içlerinde de özyinelemeli uygulanır. Diğer tipler `types.format` ile birebir aynıdır.
fn formatCanonicalType(checker_state: *checker.Checker, t: tc_types.Type, w: *std.Io.Writer) std.Io.Writer.Error!void {
    switch (t) {
        .class => |name| {
            if (std.mem.eql(u8, name, host_object_class)) {
                try w.writeAll("HostObject");
            } else if (checker_state.tuple_elem_types.get(name)) |elems| {
                try w.writeAll("tuple[");
                for (elems, 0..) |e, i| {
                    if (i > 0) try w.writeAll(", ");
                    try formatCanonicalType(checker_state, e, w);
                }
                try w.writeAll("]");
            } else try w.writeAll(name);
        },
        .list => |elem| {
            try w.writeAll("list[");
            try formatCanonicalType(checker_state, elem.*, w);
            try w.writeAll("]");
        },
        .dict => |d| {
            try w.writeAll("dict[");
            try formatCanonicalType(checker_state, d.key.*, w);
            try w.writeAll(", ");
            try formatCanonicalType(checker_state, d.value.*, w);
            try w.writeAll("]");
        },
        .optional => |elem| {
            try formatCanonicalType(checker_state, elem.*, w);
            try w.writeAll(" | None");
        },
        else => try tc_types.format(t, w),
    }
}

/// Bir parametrenin `expand --json` kaydı (`ty == null`: tip çözümlenemedi → `unsupported`).
fn writeParamJson(a: std.mem.Allocator, w: *std.Io.Writer, checker_state: *checker.Checker, p: ast.Param, ty: ?tc_types.Type) !void {
    try w.writeAll("{\"name\": ");
    try writeJsonString(w, p.name);
    try w.writeAll(", \"type\": ");
    var tbuf: std.Io.Writer.Allocating = .init(a);
    if (ty) |t| try formatCanonicalType(checker_state, t, &tbuf.writer);
    try writeJsonString(w, tbuf.written());
    const kind: []const u8 = if (p.variadic) "var_positional" else if (p.var_kw) "var_keyword" else if (p.kw_only) "keyword_only" else if (p.pos_only) "positional_only" else "positional_or_keyword";
    try w.print(", \"marshal\": \"{s}\"", .{if (ty) |t| marshalOf(checker_state, t) else "unsupported"});
    try w.print(", \"kind\": \"{s}\", \"has_default\": {s}, \"default\": ", .{ kind, if (p.default != null) "true" else "false" });
    try writeDefaultJson(w, p.default);
    try w.writeAll("}");
}

fn docOf(fd: ast.FuncDef) ?[]const u8 {
    if (fd.body.len > 0 and fd.body[0].kind == .expr_stmt and fd.body[0].kind.expr_stmt == .string_lit) return fd.body[0].kind.expr_stmt.string_lit;
    return null;
}

fn writeParamsListJson(a: std.mem.Allocator, w: *std.Io.Writer, checker_state: *checker.Checker, params: []const ast.Param) !void {
    try w.writeAll("[");
    for (params, 0..) |p, i| {
        if (i > 0) try w.writeAll(", ");
        const ty: ?tc_types.Type = checker_state.resolveTypeExpr(p.type_expr) catch null;
        try writeParamJson(a, w, checker_state, p, ty);
    }
    try w.writeAll("]");
}

/// UR-009: `@export class` (`kind: "class"`) ve `@export class E(Exception)` (`kind: "exception"`) kayıtları; `plan` `host_adapt.planClasses`tan gelir (checker'dan ÖNCE alınmış kaynak ağacı).
fn writeClassJson(a: std.mem.Allocator, w: *std.Io.Writer, checker_state: *checker.Checker, plan: host_adapt.ClassPlan, path_arg: []const u8, module_name: []const u8) !void {
    const id = try std.fmt.allocPrint(a, "{s}::{s}", .{ module_name, plan.name });
    try w.writeAll("\n    {\"kind\": ");
    try writeJsonString(w, if (plan.is_exception) "exception" else "class");
    try w.writeAll(", \"id\": ");
    try writeJsonString(w, id);
    try w.writeAll(", \"name\": ");
    try writeJsonString(w, plan.name);
    if (plan.is_exception) {
        try w.writeAll(", \"base\": ");
        if (plan.base) |b| try writeJsonString(w, b) else try w.writeAll("null");
    }
    try w.writeAll(", \"doc\": ");
    if (plan.doc) |d| try writeJsonString(w, d) else try w.writeAll("null");
    try w.writeAll(", \"thread_policy\": ");
    try writeJsonString(w, plan.policy);
    try w.writeAll(", \"span\": {\"file\": ");
    try writeJsonString(w, path_arg);
    try w.print(", \"line\": {d}, \"column\": 1}}", .{plan.line});
    if (plan.is_exception) {
        try w.writeAll("}");
        return;
    }
    // kurucu
    try w.writeAll(", \"constructor\": {\"c_symbol\": ");
    try writeJsonString(w, try std.fmt.allocPrint(a, "nox_host_export_{s}_{s}", .{ module_name, plan.ctor_name }));
    try w.writeAll(", \"params\": ");
    try writeParamsListJson(a, w, checker_state, plan.ctor_params);
    try w.writeAll(", \"doc\": ");
    if (plan.ctor) |c| {
        if (docOf(c)) |d| try writeJsonString(w, d) else try w.writeAll("null");
    } else try w.writeAll("null");
    try w.writeAll("}, \"methods\": [");
    for (plan.methods, 0..) |mp, i| {
        if (i > 0) try w.writeAll(",");
        try w.writeAll("\n      {\"name\": ");
        try writeJsonString(w, mp.name);
        try w.print(", \"method_kind\": \"{s}\", \"has_self\": {s}, \"c_symbol\": ", .{ host_adapt.methodKindName(mp.kind), if (mp.has_self) "true" else "false" });
        try writeJsonString(w, try std.fmt.allocPrint(a, "nox_host_export_{s}_{s}", .{ module_name, mp.c_name }));
        try w.writeAll(", \"thread_policy\": ");
        try writeJsonString(w, plan.policy);
        try w.print(", \"is_async\": {s}, \"params\": ", .{if (mp.fd.is_async) "true" else "false"});
        try writeParamsListJson(a, w, checker_state, mp.params);
        const rt: tc_types.Type = if (mp.kind == .property_set) .none else (checker_state.resolveTypeExpr(mp.fd.return_type) catch .none);
        try w.print(", \"return_marshal\": \"{s}\", \"return_type\": ", .{marshalOf(checker_state, rt)});
        var rbuf: std.Io.Writer.Allocating = .init(a);
        try formatCanonicalType(checker_state, rt, &rbuf.writer);
        try writeJsonString(w, rbuf.written());
        try w.writeAll(", \"doc\": ");
        if (docOf(mp.fd)) |d| try writeJsonString(w, d) else try w.writeAll("null");
        try w.print(", \"span\": {{\"file\": ", .{});
        try writeJsonString(w, path_arg);
        try w.print(", \"line\": {d}, \"column\": 1}}}}", .{mp.fd.line});
    }
    try w.writeAll(if (plan.methods.len == 0) "]}" else "\n    ]}");
}

/// UR-007 (NoxPy): `@export` taşıyan ÜST-DÜZEY kullanıcı işlevlerinin tipli metadata'sı (şema v1, bkz. NoxPy `python/noxpy/ir.py`). Tipler/imzalar checker'ın çözümlediği
/// `functions` tablosundan (`types.format`) gelir; docstring gövdenin ilk dize deyimidir; ilk konumsal dize argümanı `thread_policy`dir (`@export("instance_locked")`).
/// `c_symbol` UR-002'nin üreteceği host sarmalayıcı adıdır (`nox_host_export_<modül>_<ad>`). Yalnızca `user_module` (birleştirilmemiş) taranır: stdlib dışa aktarılmaz.
fn writeExportMetadataJson(a: std.mem.Allocator, w: *std.Io.Writer, user_module: ast.Module, plans: []const host_adapt.ClassPlan, checker_state: *checker.Checker, path_arg: []const u8, module_name: []const u8) !void {
    try w.writeAll("{\n  \"schema_version\": 1,\n  \"compiler\": {\"name\": \"noxc\", \"version\": ");
    try writeJsonString(w, build_options.version);
    try w.writeAll(", \"commit\": ");
    try writeJsonString(w, build_options.commit);
    try w.writeAll("},\n  \"module\": {\"name\": ");
    try writeJsonString(w, module_name);
    try w.writeAll(", \"source\": ");
    try writeJsonString(w, path_arg);
    try w.writeAll("},\n  \"exports\": [");
    var first = true;
    for (user_module.body) |st| {
        if (st.kind == .class_def) {
            // UR-009: `@export class` / `@export class E(Exception)`
            for (plans) |cp| {
                if (!std.mem.eql(u8, cp.name, st.kind.class_def.name)) continue;
                if (!first) try w.writeAll(",");
                first = false;
                var cp2 = cp;
                if (cp2.line == 0) cp2.line = st.line;
                try writeClassJson(a, w, checker_state, cp2, path_arg, module_name);
            }
            continue;
        }
        if (st.kind != .func_def) continue;
        const fd = st.kind.func_def;
        var export_dec: ?ast.Decorator = null;
        for (fd.decorators) |d| {
            if (std.mem.eql(u8, d.name, "export")) export_dec = d;
        }
        const dec = export_dec orelse continue;
        const sig = checker_state.functions.get(fd.name) orelse continue;
        var policy: []const u8 = "parallel";
        if (dec.args.len > 0 and dec.args[0] == .string_lit) policy = dec.args[0].string_lit;
        if (!first) try w.writeAll(",");
        first = false;
        try w.writeAll("\n    {\"kind\": \"function\", \"id\": ");
        // v2.2.116: `--export-public`/`--specialize` ileten sarmalayıcıları (`nox_hcls_<ad>`) C'ye öneksiz adla açılır (`collectHostExports` ile aynı kural).
        const ename = host_adapt.exportNameOf(fd.name);
        const id = try std.fmt.allocPrint(a, "{s}::{s}", .{ module_name, ename });
        try writeJsonString(w, id);
        try w.writeAll(", \"name\": ");
        try writeJsonString(w, ename);
        try w.writeAll(", \"c_symbol\": ");
        const sym = try std.fmt.allocPrint(a, "nox_host_export_{s}_{s}", .{ module_name, ename });
        try writeJsonString(w, sym);
        try w.writeAll(", \"doc\": ");
        if (fd.body.len > 0 and fd.body[0].kind == .expr_stmt and fd.body[0].kind.expr_stmt == .string_lit) {
            try writeJsonString(w, fd.body[0].kind.expr_stmt.string_lit);
        } else try w.writeAll("null");
        try w.writeAll(", \"thread_policy\": ");
        try writeJsonString(w, policy);
        try w.print(", \"is_async\": {s}", .{if (fd.is_async) "true" else "false"});
        const line: u32 = if (fd.line != 0) fd.line else st.line;
        try w.print(", \"span\": {{\"file\": ", .{});
        try writeJsonString(w, path_arg);
        try w.print(", \"line\": {d}, \"column\": 1}}, \"params\": [", .{line});
        for (fd.params, 0..) |p, i| {
            if (i > 0) try w.writeAll(", ");
            try writeParamJson(a, w, checker_state, p, if (i < sig.params.len) sig.params[i] else null);
        }
        try w.print("], \"return_marshal\": \"{s}\", \"return_type\": ", .{marshalOf(checker_state, sig.return_type)});
        var rbuf: std.Io.Writer.Allocating = .init(a);
        try formatCanonicalType(checker_state, sig.return_type, &rbuf.writer);
        try writeJsonString(w, rbuf.written());
        try w.writeAll("}");
    }
    try w.writeAll(if (first) "]\n}\n" else "\n  ]\n}\n");
}

/// UR-016.2: süreç-geneli önbellek tutan, alt yorumlayıcılarla (subinterpreter) güvenli olmayan stdlib modülleri (`docs/apis/host-abi.md`, UR-013).
const unsafe_stdlib_modules = [_][]const u8{ "nox.http", "nox.tls", "nox.sqlite", "nox.postgres", "nox.terminal", "nox.signal" };

fn isTestOrToolPath(rel: []const u8) bool {
    var it = std.mem.splitAny(u8, rel, "/\\");
    while (it.next()) |part| {
        for ([_][]const u8{ "tests", "test", "examples", "example", "benchmarks", "bench", "docs", "scripts", ".nox", ".git", "node_modules", "zig-out", "vendor" }) |d| if (std.mem.eql(u8, part, d)) return true;
    }
    const base = std.fs.path.basename(rel);
    return std.mem.startsWith(u8, base, "test_") or std.mem.endsWith(u8, base, "_test.nox");
}

fn underscoredDots(a: std.mem.Allocator, dotted: []const u8) ![]const u8 {
    const out = try a.dupe(u8, dotted);
    for (out) |*c| if (c.* == '.') {
        c.* = '_';
    };
    return out;
}

/// `values.nox` → `values`, `src/sub/deep.nox` → `sub.deep` (kökten göreli).
fn dottedModuleName(a: std.mem.Allocator, rel: []const u8) ![]const u8 {
    var r = rel;
    if (std.mem.startsWith(u8, r, "src/")) r = r[4..];
    if (std.mem.endsWith(u8, r, ".nox")) r = r[0 .. r.len - 4];
    const out = try a.dupe(u8, r);
    for (out) |*c| if (c.* == '/' or c.* == '\\') {
        c.* = '.';
    };
    return out;
}

/// Birleşik modülde başka modüllerden gelen adlar mangled'dır (`errors_FieldError`); rapordaki tipler noktalı yazılır (`errors.FieldError`).
const Demangle = struct {
    prefixes: std.ArrayListUnmanaged([2][]const u8) = .empty,

    fn build(a: std.mem.Allocator, module: ast.Module) !Demangle {
        var d: Demangle = .{};
        var seen: std.StringHashMapUnmanaged(void) = .empty;
        for (module.body) |st| {
            const segs = switch (st.kind) {
                .import_stmt => |imp| imp.segments,
                .from_import_stmt => |fi| fi.segments,
                else => continue,
            };
            if (segs.len == 0) continue;
            var us: std.ArrayListUnmanaged(u8) = .empty;
            var dt: std.ArrayListUnmanaged(u8) = .empty;
            for (segs, 0..) |sg, i| {
                if (i > 0) try dt.append(a, '.');
                try us.appendSlice(a, sg);
                try us.append(a, '_');
                try dt.appendSlice(a, sg);
            }
            try dt.append(a, '.');
            if (seen.contains(us.items)) continue;
            try seen.put(a, us.items, {});
            try d.prefixes.append(a, .{ us.items, dt.items });
        }
        // En uzun önek önce (`a_b_` `a_`dan önce eşleşmeli).
        std.mem.sort([2][]const u8, d.prefixes.items, {}, struct {
            fn less(_: void, x: [2][]const u8, y: [2][]const u8) bool {
                return x[0].len > y[0].len;
            }
        }.less);
        return d;
    }

    fn apply(self: Demangle, a: std.mem.Allocator, s: []const u8) ![]const u8 {
        var out: std.ArrayListUnmanaged(u8) = .empty;
        var i: usize = 0;
        while (i < s.len) {
            if (std.ascii.isAlphabetic(s[i]) or s[i] == '_') {
                var j = i;
                while (j < s.len and (std.ascii.isAlphanumeric(s[j]) or s[j] == '_')) j += 1;
                const tok = s[i..j];
                var done = false;
                for (self.prefixes.items) |p| {
                    if (tok.len > p[0].len and std.mem.startsWith(u8, tok, p[0])) {
                        try out.appendSlice(a, p[1]);
                        try out.appendSlice(a, tok[p[0].len..]);
                        done = true;
                        break;
                    }
                }
                if (!done) try out.appendSlice(a, tok);
                i = j;
            } else {
                try out.append(a, s[i]);
                i += 1;
            }
        }
        return out.items;
    }
};

const PublicApiCtx = struct {
    a: std.mem.Allocator,
    w: *std.Io.Writer,
    st: *checker.Checker,
    dm: Demangle,
    al: public_api.Aliases,
    cls: host_adapt.ClassSet,
    orig: ast.Module,
    /// Denetlenmiş birleşik modül ve bu modülün ad öneki (`table_`; sanal giriş üzerinden yüklendiğinde). Tipler buradaki (yeniden adlandırılmış) tanımlardan çözülür.
    merged: ast.Module,
    prefix: []const u8,
    module: []const u8,
    package: ?[]const u8,
    file: []const u8,
    first: *bool,

    fn sep(self: PublicApiCtx) !void {
        if (!self.first.*) try self.w.writeAll(",");
        self.first.* = false;
        try self.w.writeAll("\n    ");
    }

    /// `mte`: birleşik modüldeki (yeniden adlandırılmış) tip; çözülemezse `te`nin (kaynak) yüzey yazımı.
    fn typeStr2(self: PublicApiCtx, te: ast.TypeExpr, mte: ?ast.TypeExpr, subst: ?*const public_api.Aliases) ![]const u8 {
        if (subst == null) {
            if (self.st.resolveTypeExpr(mte orelse te)) |t| {
                var buf: std.Io.Writer.Allocating = .init(self.a);
                try formatCanonicalType(self.st, t, &buf.writer);
                return self.dm.apply(self.a, buf.written());
            } else |_| {}
        }
        return (try public_api.typeText(self.a, te, &self.al, subst)) orelse "?";
    }

    fn typeStr(self: PublicApiCtx, te: ast.TypeExpr, subst: ?*const public_api.Aliases) ![]const u8 {
        return self.typeStr2(te, null, subst);
    }

    fn mergedTop(self: PublicApiCtx, name: []const u8) ?ast.Stmt {
        const full = std.fmt.allocPrint(self.a, "{s}{s}", .{ self.prefix, name }) catch return null;
        for (self.merged.body) |st| switch (st.kind) {
            .func_def => |fd| if (std.mem.eql(u8, fd.name, full)) return st,
            .class_def => |cd| if (std.mem.eql(u8, cd.name, full)) return st,
            else => {},
        };
        return null;
    }

    fn mergedMethod(self: PublicApiCtx, class_name: []const u8, m: ast.FuncDef) ?ast.FuncDef {
        const st = self.mergedTop(class_name) orelse return null;
        if (st.kind != .class_def) return null;
        for (st.kind.class_def.methods) |mm| if (std.mem.eql(u8, mm.name, m.name) and mm.params.len == m.params.len) return mm;
        return null;
    }

    fn qualified(self: PublicApiCtx, name: []const u8) ![]const u8 {
        if (self.package) |p| return std.fmt.allocPrint(self.a, "{s}.{s}.{s}", .{ p, self.module, name });
        return std.fmt.allocPrint(self.a, "{s}.{s}", .{ self.module, name });
    }

    fn params(self: PublicApiCtx, ps: []const ast.Param, mps: ?[]const ast.Param, subst: ?*const public_api.Aliases) !void {
        const w = self.w;
        try w.writeAll("[");
        for (ps, 0..) |p, i| {
            if (i > 0) try w.writeAll(", ");
            try w.writeAll("{\"name\": ");
            try writeJsonString(w, p.name);
            try w.writeAll(", \"type\": ");
            const mte: ?ast.TypeExpr = if (mps) |m| (if (i < m.len) m[i].type_expr else null) else null;
            try writeJsonString(w, try self.typeStr2(p.type_expr, mte, subst));
            const kind: []const u8 = if (p.variadic) "var_positional" else if (p.var_kw) "var_keyword" else if (p.kw_only) "keyword_only" else if (p.pos_only) "positional_only" else "positional_or_keyword";
            try w.print(", \"kind\": \"{s}\", \"default\": ", .{kind});
            try writeDefaultJson(w, p.default);
            try w.writeAll("}");
        }
        try w.writeAll("]");
    }

    fn compat(self: PublicApiCtx, c: public_api.Compat) !void {
        try self.w.print(", \"compatibility\": \"{s}\", \"reason_code\": ", .{c.statusName()});
        if (c.reason) |r| try writeJsonString(self.w, r) else try self.w.writeAll("null");
        try self.w.writeAll(", \"reason_detail\": ");
        if (c.detail) |d| try writeJsonString(self.w, d) else try self.w.writeAll("null");
    }

    fn span(self: PublicApiCtx, line: u32) !void {
        try self.w.writeAll(", \"span\": {\"file\": ");
        try writeJsonString(self.w, self.file);
        try self.w.print(", \"line\": {d}, \"column\": 1}}", .{line});
    }

    fn function(self: PublicApiCtx, fd: ast.FuncDef, line: u32, name: []const u8, subst: ?*const public_api.Aliases, spec_of: ?[]const u8) !void {
        const w = self.w;
        try self.sep();
        try w.writeAll("{\"kind\": \"function\", \"module\": ");
        try writeJsonString(w, self.module);
        try w.writeAll(", \"name\": ");
        try writeJsonString(w, name);
        try w.writeAll(", \"qualified_name\": ");
        try writeJsonString(w, try self.qualified(name));
        if (spec_of) |so| {
            try w.writeAll(", \"specialization_of\": ");
            try writeJsonString(w, so);
        }
        const generic = fd.type_params.len > 0 and subst == null;
        try w.print(", \"is_async\": {s}, \"is_generic\": {s}, \"type_params\": [", .{ if (fd.is_async) "true" else "false", if (generic) "true" else "false" });
        if (generic) for (fd.type_params, 0..) |tp, i| {
            if (i > 0) try w.writeAll(", ");
            try writeJsonString(w, tp);
        };
        try w.writeAll("], \"params\": ");
        // Somut (jenerik olmayan) işlevlerde tipler checker'ın çözdüğü birleşik tanımdan (takma adlar/içe aktarılan tipler çözülmüş); diğerlerinde yüzey yazımından.
        const mfd: ?ast.FuncDef = if (self.mergedTop(fd.name)) |ms| (if (ms.kind == .func_def) ms.kind.func_def else null) else null;
        try self.params(fd.params, if (mfd) |m| m.params else null, subst);
        try w.writeAll(", \"return_type\": ");
        try writeJsonString(w, try self.typeStr2(fd.return_type, if (mfd) |m| m.return_type else null, subst));
        try self.compat(try public_api.funcCompat(self.a, fd, &self.al, subst, &self.cls, false));
        try w.writeAll(", \"doc\": ");
        if (docOf(fd)) |d| try writeJsonString(w, d) else try w.writeAll("null");
        try self.span(line);
        try w.writeAll("}");
    }

    fn class(self: PublicApiCtx, cd: ast.ClassDef, line: u32) !void {
        const w = self.w;
        try self.sep();
        const is_exc = host_adapt.isExceptionClass(self.orig, cd);
        try w.writeAll("{\"kind\": ");
        try writeJsonString(w, if (is_exc) "exception" else "class");
        try w.writeAll(", \"module\": ");
        try writeJsonString(w, self.module);
        try w.writeAll(", \"name\": ");
        try writeJsonString(w, cd.name);
        try w.writeAll(", \"qualified_name\": ");
        try writeJsonString(w, try self.qualified(cd.name));
        try w.print(", \"is_generic\": {s}, \"type_params\": [", .{if (cd.type_params.len > 0) "true" else "false"});
        for (cd.type_params, 0..) |tp, i| {
            if (i > 0) try w.writeAll(", ");
            try writeJsonString(w, tp);
        }
        try w.print("], \"is_exception\": {s}, \"base\": ", .{if (is_exc) "true" else "false"});
        if (cd.base) |b| try writeJsonString(w, b) else try w.writeAll("null");
        var policy: []const u8 = "instance_locked";
        for (cd.decorators) |d| if (std.mem.eql(u8, d.name, "export") and d.args.len > 0 and d.args[0] == .string_lit) {
            policy = d.args[0].string_lit;
        };
        try w.writeAll(", \"thread_policy\": ");
        try writeJsonString(w, policy);
        try w.writeAll(", \"fields\": [");
        const mcd: ?ast.ClassDef = if (self.mergedTop(cd.name)) |ms| (if (ms.kind == .class_def) ms.kind.class_def else null) else null;
        for (cd.fields, 0..) |f, i| {
            if (i > 0) try w.writeAll(", ");
            try w.writeAll("{\"name\": ");
            try writeJsonString(w, f.name);
            try w.writeAll(", \"type\": ");
            const mte: ?ast.TypeExpr = if (mcd) |m| (if (i < m.fields.len) m.fields[i].type_expr else null) else null;
            try writeJsonString(w, try self.typeStr2(f.type_expr, mte, null));
            try w.writeAll("}");
        }
        try w.writeAll("]");
        const plan = if (is_exc or cd.type_params.len > 0 or cd.enum_variants.len > 0) null else try public_api.classPlanFor(self.a, self.orig, cd);
        try w.writeAll(", \"constructor\": ");
        if (plan) |cp| {
            try w.writeAll("{\"params\": ");
            const mctor: ?ast.FuncDef = if (cp.ctor) |c| self.mergedMethod(cd.name, c) else null;
            try self.params(cp.ctor_params, if (mctor) |m| (if (m.params.len > 0) m.params[1..] else m.params) else null, null);
            try w.writeAll("}, \"methods\": [");
            for (cp.methods, 0..) |mp, i| {
                if (i > 0) try w.writeAll(", ");
                try w.writeAll("{\"name\": ");
                try writeJsonString(w, mp.name);
                try w.print(", \"method_kind\": \"{s}\", \"is_async\": {s}, \"params\": ", .{ host_adapt.methodKindName(mp.kind), if (mp.fd.is_async) "true" else "false" });
                const mm = self.mergedMethod(cd.name, mp.fd);
                const drop: usize = if (mp.kind == .staticmethod) 0 else 1;
                try self.params(mp.params, if (mm) |m| (if (m.params.len >= drop) m.params[drop..] else m.params) else null, null);
                try w.writeAll(", \"return_type\": ");
                try writeJsonString(w, if (mp.kind == .property_set) "None" else try self.typeStr2(mp.fd.return_type, if (mm) |m| m.return_type else null, null));
                try self.compat(try public_api.funcCompat(self.a, mp.fd, &self.al, null, &self.cls, mp.kind != .staticmethod));
                try w.writeAll("}");
            }
            try w.writeAll("]");
        } else try w.writeAll("null, \"methods\": []");
        try self.compat(try public_api.classCompat(self.a, self.orig, cd, &self.al, &self.cls));
        try w.writeAll(", \"doc\": ");
        if (cd.doc) |d| try writeJsonString(w, d) else try w.writeAll("null");
        try self.span(line);
        try w.writeAll("}");
    }
};

/// UR-016.2: `noxc expand --public-api --json`. Her modül kendi dosyasından (proje kökü + bağımlılıklar `noxc check` ile aynı çözümlemeyle) denetlenir;
/// semboller `@export` gerektirmeden public (`_` ile başlamayan) üst-düzey işlev/sınıf/istisnalardır.
fn cmdPublicApi(io: std.Io, a: std.mem.Allocator, target: []const u8, package_dir: ?[]const u8, modules_filter: ?[]const u8, nox_home: []const u8, resource_dirs: project.ResourceDirs, fetch_policy: fetch.FetchPolicy) !void {
    const cwd_abs = try std.process.currentPathAlloc(io, a);
    const abs_target = if (std.fs.path.isAbsolute(target)) try a.dupe(u8, target) else try std.fs.path.resolve(a, &.{ cwd_abs, target });
    const is_dir = blk: {
        var d = std.Io.Dir.openDirAbsolute(io, abs_target, .{}) catch break :blk false;
        d.close(io);
        break :blk true;
    };
    const root: ?[]const u8 = if (package_dir) |pd|
        (if (std.fs.path.isAbsolute(pd)) try a.dupe(u8, pd) else try std.fs.path.resolve(a, &.{ cwd_abs, pd }))
    else if (is_dir)
        abs_target
    else
        try project.findProjectRoot(a, io, std.fs.path.dirname(abs_target) orelse cwd_abs);
    // Modül listesi: paket dizininde tüm `.nox` dosyaları (test/örnek/araç dizinleri hariç); tek dosyada yalnızca o.
    var files: std.ArrayListUnmanaged([]const u8) = .empty;
    if (is_dir) {
        var dir = std.Io.Dir.openDirAbsolute(io, abs_target, .{ .iterate = true }) catch {
            printErr("expand --public-api: cannot open '{s}'\n", .{target});
            std.process.exit(1);
        };
        defer dir.close(io);
        var walker = try dir.walk(a);
        defer walker.deinit();
        while (try walker.next(io)) |entry| {
            if (entry.kind != .file or !std.mem.endsWith(u8, entry.basename, ".nox")) continue;
            if (isTestOrToolPath(entry.path)) continue;
            try files.append(a, try std.fmt.allocPrint(a, "{s}/{s}", .{ abs_target, entry.path }));
        }
        std.mem.sort([]const u8, files.items, {}, struct {
            fn less(_: void, x: []const u8, y: []const u8) bool {
                return std.mem.order(u8, x, y) == .lt;
            }
        }.less);
    } else try files.append(a, abs_target);
    const filter: []const []const u8 = if (modules_filter) |m| try splitCommaList(a, m) else &.{};

    var pkg_name: ?[]const u8 = null;
    var pkg_version: ?[]const u8 = null;
    if (root) |r| {
        if (project.loadManifest(a, io, r)) |m| {
            if (m.name.len > 0) pkg_name = m.name;
        } else |_| {}
        const mpath = try std.fmt.allocPrint(a, "{s}/nox.json", .{r});
        if (std.Io.Dir.cwd().readFileAlloc(io, mpath, a, .limited(1024 * 1024))) |bytes| {
            if (std.json.parseFromSliceLeaky(std.json.Value, a, bytes, .{})) |v| {
                if (v == .object) if (v.object.get("version")) |ver| if (ver == .string) {
                    pkg_version = ver.string;
                };
            } else |_| {}
        } else |_| {}
    }

    const spec = exportSpecFromFlags(a) catch std.process.exit(1);
    var out: std.Io.Writer.Allocating = .init(a);
    const w = &out.writer;
    var mod_names: std.ArrayListUnmanaged([]const u8) = .empty;
    var unsafe: std.StringArrayHashMapUnmanaged(void) = .empty;
    var first = true;
    try w.writeAll("{\n  \"schema_version\": 2,\n  \"compiler\": ");
    try writeJsonString(w, try std.fmt.allocPrint(a, "noxc {s}", .{build_options.version}));
    try w.writeAll(",\n  \"package\": ");
    if (pkg_name) |p| try writeJsonString(w, p) else try w.writeAll("null");
    try w.writeAll(",\n  \"version\": ");
    if (pkg_version) |v| try writeJsonString(w, v) else try w.writeAll("null");
    var sym_buf: std.Io.Writer.Allocating = .init(a);
    for (files.items) |file| {
        const rel = if (root) |r| (if (std.mem.startsWith(u8, file, r) and file.len > r.len + 1) file[r.len + 1 ..] else std.fs.path.basename(file)) else std.fs.path.basename(file);
        const dotted = try dottedModuleName(a, rel);
        if (filter.len > 0) {
            var keep = false;
            for (filter) |f| if (std.mem.eql(u8, f, dotted)) {
                keep = true;
            };
            if (!keep) continue;
        }
        const src = std.Io.Dir.cwd().readFileAlloc(io, file, a, .limited(1024 * 1024)) catch {
            printErr("expand --public-api: cannot read '{s}'\n", .{file});
            std.process.exit(1);
        };
        const orig = parseUserSource(a, src, file) catch std.process.exit(1);
        // Projede modül, kökteki sanal bir `import <modül>` girişi üzerinden yüklenir: paket içi döngüsel içe aktarmalarda (table ↔ reshape) tüm modüller tek
        // kimlikle görünür (giriş olarak denetlenen modül ikinci bir kopya olurdu). Projesiz tek dosya doğrudan giriştir.
        var prefix: []const u8 = "";
        const merged = if (root) |r| blk: {
            const vpath = try std.fmt.allocPrint(a, "{s}/__nox_public_api__.nox", .{r});
            const vsrc = try std.fmt.allocPrint(a, "import {s}\n", .{dotted});
            const vmod = parseUserSource(a, vsrc, vpath) catch std.process.exit(1);
            prefix = try std.fmt.allocPrint(a, "{s}_", .{try underscoredDots(a, dotted)});
            break :blk resolveImportsForBuild(io, a, vmod, vpath, nox_home, resource_dirs, fetch_policy) catch std.process.exit(1);
        } else blk: {
            const fresh = parseUserSource(a, src, file) catch std.process.exit(1);
            break :blk resolveImportsForBuild(io, a, fresh, file, nox_home, resource_dirs, fetch_policy) catch std.process.exit(1);
        };
        var st = checker.Checker.init(a);
        applyDeniedCapabilities(&st);
        st.checkModule(merged) catch |e| {
            printErr("{s}: type error ({t}): {s}\n", .{ rel, e, st.diagnostic orelse "(no message)" });
            std.process.exit(1);
        };
        if (st.diagnostics.items.len > 0) {
            for (st.diagnostics.items) |d| printErr("{s}: type error ({t}): {s}\n", .{ rel, d.code, d.message });
            std.process.exit(1);
        }
        try mod_names.append(a, dotted);
        for (merged.body) |s2| {
            const segs = switch (s2.kind) {
                .import_stmt => |imp| imp.segments,
                .from_import_stmt => |fi| fi.segments,
                else => continue,
            };
            var j: std.ArrayListUnmanaged(u8) = .empty;
            for (segs, 0..) |sg, i| {
                if (i > 0) try j.append(a, '.');
                try j.appendSlice(a, sg);
            }
            for (unsafe_stdlib_modules) |um| {
                if (std.mem.eql(u8, j.items, um) or (j.items.len > um.len and std.mem.startsWith(u8, j.items, um) and j.items[um.len] == '.')) try unsafe.put(a, um, {});
            }
        }
        const al = try public_api.collectAliases(a, orig);
        const ctx: PublicApiCtx = .{ .a = a, .w = &sym_buf.writer, .st = &st, .dm = try Demangle.build(a, merged), .al = al, .cls = try public_api.exportableClassSet(a, orig, &al), .orig = orig, .merged = merged, .prefix = prefix, .module = dotted, .package = pkg_name, .file = rel, .first = &first };
        // Enum varyant kurucuları (`Outcome__Err`) ayrıştırıcının sentezidir; sınıf kaydıyla birlikte raporlanır.
        var enum_prefixes: std.ArrayListUnmanaged([]const u8) = .empty;
        for (orig.body) |s2| if (s2.kind == .class_def and s2.kind.class_def.enum_variants.len > 0) try enum_prefixes.append(a, try std.fmt.allocPrint(a, "{s}__", .{s2.kind.class_def.name}));
        for (orig.body) |s2| switch (s2.kind) {
            .func_def => |fd| if (public_api.isPublicName(fd.name)) {
                var synth = false;
                for (enum_prefixes.items) |ep| if (std.mem.startsWith(u8, fd.name, ep)) {
                    synth = true;
                };
                if (!synth) try ctx.function(fd, if (fd.line != 0) fd.line else s2.line, fd.name, null, null);
            },
            .class_def => |cd| if (public_api.isPublicName(cd.name)) try ctx.class(cd, s2.line),
            else => {},
        };
        // UR-016.4: `--specialize` ile verilen somut örnekler `exportable` imzalarıyla raporlanır.
        for (spec.specs) |sp| {
            if (!std.mem.eql(u8, sp.module orelse dotted, dotted)) continue;
            for (orig.body) |s2| switch (s2.kind) {
                .func_def => |fd| if (std.mem.eql(u8, fd.name, sp.base) and fd.type_params.len == sp.args.len) {
                    var subst: public_api.Aliases = .empty;
                    for (fd.type_params, 0..) |tp, i| try subst.put(a, tp, sp.args[i]);
                    try ctx.function(fd, if (fd.line != 0) fd.line else s2.line, sp.name, &subst, try std.fmt.allocPrint(a, "{s}[{s}]", .{ sp.base, sp.args_text }));
                },
                else => {},
            };
        }
    }
    try w.writeAll(",\n  \"modules\": [");
    for (mod_names.items, 0..) |m, i| {
        if (i > 0) try w.writeAll(", ");
        try writeJsonString(w, m);
    }
    try w.print("],\n  \"subinterpreter_safe\": {s},\n  \"unsafe_stdlib_imports\": [", .{if (unsafe.count() == 0) "true" else "false"});
    for (unsafe.keys(), 0..) |u, i| {
        if (i > 0) try w.writeAll(", ");
        try writeJsonString(w, u);
    }
    try w.writeAll("],\n  \"symbols\": [");
    try w.writeAll(sym_buf.written());
    try w.writeAll(if (first) "]\n}\n" else "\n  ]\n}\n");
    var stdout_buf: [4096]u8 = undefined;
    var sw = std.Io.File.stdout().writer(io, &stdout_buf);
    try sw.interface.writeAll(out.written());
    try sw.interface.flush();
}

fn cmdExpand(gpa: std.mem.Allocator, io: std.Io, a: std.mem.Allocator, args: []const []const u8, nox_home: []const u8, resource_dirs: project.ResourceDirs, fetch_policy: fetch.FetchPolicy) !void {
    _ = gpa;
    var json = false;
    var public_api_mode = false;
    var host_abi_manifest = false;
    var package_dir: ?[]const u8 = null;
    var modules_filter: ?[]const u8 = null;
    var module_name_opt: ?[]const u8 = null;
    var path_opt: ?[]const u8 = null;
    var ai: usize = 0;
    while (ai < args.len) : (ai += 1) {
        const arg = args[ai];
        if (std.mem.eql(u8, arg, "--json")) {
            json = true;
        } else if (std.mem.eql(u8, arg, "--public-api")) {
            public_api_mode = true;
        } else if (std.mem.eql(u8, arg, "--host-abi")) {
            host_abi_manifest = true;
        } else if (std.mem.eql(u8, arg, "--export-public")) {
            g_export_public = true;
        } else if (std.mem.eql(u8, arg, "--strict-export")) {
            g_strict_export = true;
        } else if (ai + 1 < args.len and (std.mem.eql(u8, arg, "--module") or std.mem.eql(u8, arg, "--module-name"))) {
            ai += 1;
            module_name_opt = args[ai];
        } else if (ai + 1 < args.len and std.mem.eql(u8, arg, "--package")) {
            ai += 1;
            package_dir = args[ai];
        } else if (ai + 1 < args.len and std.mem.eql(u8, arg, "--modules")) {
            ai += 1;
            modules_filter = args[ai];
        } else if (ai + 1 < args.len and std.mem.eql(u8, arg, "--export-modules")) {
            ai += 1;
            g_export_modules = args[ai];
        } else if (ai + 1 < args.len and std.mem.eql(u8, arg, "--export-select")) {
            ai += 1;
            g_export_select = args[ai];
        } else if (ai + 1 < args.len and std.mem.eql(u8, arg, "--specialize")) {
            ai += 1;
            if (g_specialize_n == g_specialize_buf.len) {
                printErr("--specialize: at most {d} specializations\n", .{g_specialize_buf.len});
                std.process.exit(1);
            }
            g_specialize_buf[g_specialize_n] = args[ai];
            g_specialize_n += 1;
        } else if (path_opt == null) {
            if (std.mem.startsWith(u8, arg, "--")) {
                printErr("expand: unknown option '{s}'\n", .{arg});
                std.process.exit(1);
            }
            path_opt = arg;
        }
    }
    // v2.2.116 (UR-016.2): `expand --public-api --json [--package <dir>] [--modules m1,m2] [--specialize ...] <dosya|paket>` — `@export` gerektirmeyen semantik public API raporu.
    if (public_api_mode and !host_abi_manifest) {
        if (!json) {
            printErr("expand --public-api requires --json\n", .{});
            std.process.exit(1);
        }
        const target = path_opt orelse package_dir orelse {
            printErr("usage: noxc expand --public-api --json [--package <dir>] [--modules m1,m2] [--specialize \"G[T]=Name\"] <file.nox|package-dir>\n", .{});
            std.process.exit(1);
        };
        return cmdPublicApi(io, a, target, package_dir, modules_filter, nox_home, resource_dirs, fetch_policy);
    }
    const path_arg = path_opt orelse {
        std.debug.print("usage: noxc expand [--json [--module <name>]] <file.nox>\n", .{});
        std.process.exit(1);
    };

    var source: []const u8 = try std.Io.Dir.cwd().readFileAlloc(io, path_arg, a, .limited(1024 * 1024));

    var user_module = try parseUserSource(a, source, path_arg);
    // v2.2.116 (UR-016.3): `expand --public-api --host-abi --json` — `build --host-abi --export-public` ile AYNI dönüşümün `exports[]` bildirimi (şema v1).
    if (host_abi_manifest) {
        if (!json) {
            printErr("expand --host-abi requires --json\n", .{});
            std.process.exit(1);
        }
        if (public_api_mode and g_export_select == null) g_export_public = true;
        _ = applyExportSpec(io, a, &user_module, &source, path_arg, nox_home) catch std.process.exit(1);
    }
    // UR-009: `@export class` planı checker'dan ÖNCE alınır (checker `@property`/`@staticmethod` dekoratörlerini sınıf gövdesinden çıkarır).
    const class_plans: []const host_adapt.ClassPlan = if (json) switch (try host_adapt.planClasses(a, user_module)) {
        .ok => |p| p,
        .err => |msg| {
            printErr("{s}", .{msg});
            std.process.exit(1);
        },
    } else &.{};
    const module = try resolveImportsForBuild(io, a, user_module, path_arg, nox_home, resource_dirs, fetch_policy);

    var checker_state = checker.Checker.init(a);
    applyDeniedCapabilities(&checker_state);
    checker_state.checkModule(module) catch |e| {
        printErr("type error ({t}): {s}\n", .{ e, checker_state.diagnostic orelse "(no message)" });
        std.process.exit(1);
    };
    if (checker_state.diagnostics.items.len > 0) {
        for (checker_state.diagnostics.items) |d| {
            printErr("type error ({t}): {s}\n", .{ d.code, d.message });
        }
        std.process.exit(1);
    }

    var stdout_buf: [4096]u8 = undefined;
    var stdout_writer = std.Io.File.stdout().writer(io, &stdout_buf);
    const w = &stdout_writer.interface;
    if (json) {
        const mod_name = module_name_opt orelse moduleNameFromPath(path_arg);
        try writeExportMetadataJson(a, w, user_module, class_plans, &checker_state, path_arg, mod_name);
        try w.flush();
        return;
    }
    const decorated = checker_state.decorated_functions.items;
    if (decorated.len == 0) {
        try w.print("decorator not found: {s}\n", .{path_arg});
    } else {
        try w.print("{d} decorator(s) found:\n", .{decorated.len});
        for (decorated) |d| {
            try w.print("  @{s}(", .{d.decorator_name});
            for (d.args, 0..) |arg, i| {
                if (i > 0) try w.writeAll(", ");
                switch (arg) {
                    .string => |s| try w.print("\"{s}\"", .{s}),
                    .int => |n| try w.print("{d}", .{n}),
                    .boolean => |b| try w.print("{}", .{b}),
                    .list_str => |items| {
                        try w.writeAll("[");
                        for (items, 0..) |it, k| {
                            if (k > 0) try w.writeAll(", ");
                            try w.print("\"{s}\"", .{it});
                        }
                        try w.writeAll("]");
                    },
                }
            }
            try w.print(") -> {s}", .{d.func_name});
            if (d.is_handler_shaped) {
                try w.writeAll("  [handler: (Context) -> HttpResponse]\n");
            } else {
                try w.writeAll("\n");
            }
        }
    }
    try w.flush();
}

/// HH.3 (bkz. plan dosyası "`noxc explain`"): `cmdCheck`/`cmdExpand`nin
/// AYNI lexer→parser→resolveImports→checker İSKELETİNİ İZLER, AMA
/// `checkModule` BAŞARILI OLDUKTAN SONRA `buildOne`nin (satır ~1701-1775)
/// AYNI argüman-türetme mantığını TEKRARLAYIP `codegen.generateModule`i
/// `explain_sink` DOLU olarak çağırır — HİÇBİR `.ssa`/`.ll` YAZILMAZ,
/// `qbe`/`cc`/`clang` HİÇ ÇAĞRILMAZ (bu YÜZDEN `noxc explain` GERÇEK bir
/// `noxc build`DAN DAHA UCUZDUR). `--release` bayrağı, SADECE `list`/
/// `class`/`dict` spawn-parametreli bir programın TİP-KONTROLÜNDEN
/// GEÇEBİLMESİ İçİn isteğe bağlı olarak sağlanır — `classifyVarDecl`nin
/// KENDİSİ backend'DEN BAĞIMSIZDIR (tahsis kararı HER İKİ backend İçİn
/// de AYNIDIR).
fn cmdExplain(gpa: std.mem.Allocator, io: std.Io, a: std.mem.Allocator, args: []const []const u8, nox_home: []const u8, resource_dirs: project.ResourceDirs, fetch_policy: fetch.FetchPolicy) !void {
    const opts = parseBuildOpts(args);
    const path_arg = opts.path orelse {
        std.debug.print("usage: noxc explain [--release] <file.nox>\n", .{});
        std.process.exit(1);
    };

    const source = try std.Io.Dir.cwd().readFileAlloc(io, path_arg, gpa, .limited(1024 * 1024));
    defer gpa.free(source);

    const user_module = try parseUserSource(a, source, path_arg);
    const module = try resolveImportsForBuild(io, a, user_module, path_arg, nox_home, resource_dirs, fetch_policy);

    const backend: codegen.Backend = if (resolveRelease(gpa, io, opts.backend, opts.profile, opts.target, opts.emit_asm, opts.debug_info)) .llvm else .qbe;
    var checker_state = checker.Checker.init(a);
    applyDeniedCapabilities(&checker_state);
    checker_state.backend = backend;
    checker_state.strict_spawn_shared_mutation = opts.strict_spawn_shared;
    checker_state.checkModule(module) catch |e| {
        printErr("type error ({t}): {s}\n", .{ e, checker_state.diagnostic orelse "(no message)" });
        std.process.exit(1);
    };
    if (checker_state.diagnostics.items.len > 0) {
        for (checker_state.diagnostics.items) |d| {
            printErr("type error ({t}): {s}\n", .{ d.code, d.message });
        }
        std.process.exit(1);
    }

    var generic_names: std.ArrayListUnmanaged([]const u8) = .empty;
    var generic_it = checker_state.generic_functions.keyIterator();
    while (generic_it.next()) |k| try generic_names.append(a, k.*);

    var functions_used_as_value: std.ArrayListUnmanaged([]const u8) = .empty;
    var fn_value_it = checker_state.functions_used_as_value.keyIterator();
    while (fn_value_it.next()) |k| try functions_used_as_value.append(a, k.*);

    var callback_targets: std.ArrayListUnmanaged([]const u8) = .empty;
    var cb_target_it = checker_state.callback_targets.keyIterator();
    while (cb_target_it.next()) |k| try callback_targets.append(a, k.*);

    var generic_class_names: std.ArrayListUnmanaged([]const u8) = .empty;
    var generic_class_it = checker_state.generic_classes.keyIterator();
    while (generic_class_it.next()) |k| try generic_class_names.append(a, k.*);

    var closure_infos: std.StringHashMapUnmanaged([]const []const u8) = .empty;
    var closure_it = checker_state.closure_infos.iterator();
    while (closure_it.next()) |entry| {
        const names = try a.alloc([]const u8, entry.value_ptr.captures.len);
        for (entry.value_ptr.captures, 0..) |c, i| names[i] = c.name;
        try closure_infos.put(a, entry.key_ptr.*, names);
    }

    // Bkz. `buildOne`nin AYNI `resolved_bases` belge notu (Aether
    // NOX_LIMITATIONS.md madde 13).
    var resolved_bases: std.StringHashMapUnmanaged([]const u8) = .empty;
    var class_base_it = checker_state.classes.iterator();
    while (class_base_it.next()) |e| {
        if (e.value_ptr.*.base) |b| try resolved_bases.put(a, e.key_ptr.*, b);
    }

    // `module`, `core.nox`/import edilen TÜM stdlib dosyalarını KULLANICININ
    // KENDİ `user_module.body`sinin ÖNÜNE EKLENMİŞ olarak taşır (bkz.
    // `codegen.ExplainOptions`nin belge notu) — kullanıcının KENDİ dosyasının
    // BAŞLADIĞI İNDEKS, sondaki `user_module.body.len` uzunluğundan geri
    // hesaplanır.
    const user_stmt_start = module.body.len - user_module.body.len;
    var explain_sink: std.ArrayListUnmanaged(local_escape.ExplainRecord) = .empty;
    _ = codegen.generateModuleWithMeta(a, module, checker_state.instantiations.items, generic_names.items, checker_state.class_instantiations.items, generic_class_names.items, null, closure_infos, checker_state.defer_synthetic_names, checker_state.from_imports, functions_used_as_value.items, checker_state.module_aliases, checker_state.decorated_functions.items, backend, opts.profile, .{ .sink = &explain_sink, .user_stmt_start = user_stmt_start }, callback_targets.items, resolved_bases, checker_state.class_ctors.items, false, "") catch |err| {
        printErr("explain: code generation failed ({t})\n", .{err});
        std.process.exit(1);
    };

    var stdout_buf: [4096]u8 = undefined;
    var stdout_writer = std.Io.File.stdout().writer(io, &stdout_buf);
    const w = &stdout_writer.interface;
    try writeExplainRecords(w, path_arg, explain_sink.items);
    try w.flush();
}

/// `noxc explain` çıktı biçimi (Aşama 4: `cg-diff explain` aynı metni karşılaştırır).
fn writeExplainRecords(w: *std.Io.Writer, path_arg: []const u8, records: []const local_escape.ExplainRecord) !void {
    if (records.len == 0) {
        try w.print("no local variable needing an allocation decision was found: {s}\n", .{path_arg});
        return;
    }
    for (records) |r| {
        const verdict_label = switch (r.verdict) {
            .stack => "stack",
            .arena => "arena",
            .arc => "ARC (heap, reference-counted)",
        };
        try w.print("{s}:{d}  {s}\n", .{ path_arg, r.line, r.name });
        if (r.size) |sz| {
            try w.print("  allocation: {s} ({d} bytes)\n", .{ verdict_label, sz });
        } else {
            try w.print("  allocation: {s}\n", .{verdict_label});
        }
        try w.writeAll("  reasons:\n");
        for (r.reasons) |reason| try w.print("    - {s}\n", .{reason});
        if (r.verdict == .stack) {
            try w.print("  frame budget: {d} / {d} bytes (before: {d})\n", .{ r.budget_after, inlining_mod.MAX_PROMOTED_FRAME_SIZE, r.budget_before });
        }
    }
}

/// `cg-diff explain`in Zig referansı: `frontend.analyze` + `noxc explain` ile aynı explain sink'li codegen, `writeExplainRecords` metni.
fn zigExplainText(a: std.mem.Allocator, module: ast.Module, user_body_len: usize, backend: codegen.Backend, path_arg: []const u8) ![]const u8 {
    const an = try frontend.analyze(a, module, .{ .backend = backend, .profile = .hosted }, .{});
    var sink: std.ArrayListUnmanaged(local_escape.ExplainRecord) = .empty;
    _ = try codegen.generateModuleWithMeta(a, module, an.instantiations(), an.generic_names, an.classInstantiations(), an.generic_class_names, null, an.closure_infos, an.state.defer_synthetic_names, an.state.from_imports, an.functions_used_as_value, an.state.module_aliases, an.state.decorated_functions.items, backend, .hosted, .{ .sink = &sink, .user_stmt_start = module.body.len - user_body_len }, an.callback_targets, an.resolved_bases, an.state.class_ctors.items, false, "");
    var aw: std.Io.Writer.Allocating = .init(a);
    try writeExplainRecords(&aw.writer, path_arg, sink.items);
    return aw.written();
}

/// `cg-diff analysis`in Zig referansı (4.4a): kurulum sonrası çağrı analizi dökümü (`must_not_raise`/`heap_readonly`/özyineleme/satır içi).
fn zigAnalysisText(a: std.mem.Allocator, module: ast.Module, user_body_len: usize, backend: codegen.Backend) ![]const u8 {
    const an = try frontend.analyze(a, module, .{ .backend = backend, .profile = .hosted }, .{});
    var sink: std.ArrayListUnmanaged(local_escape.ExplainRecord) = .empty;
    var buf: std.ArrayListUnmanaged(u8) = .empty;
    _ = try codegen.generateModuleWithMeta(a, module, an.instantiations(), an.generic_names, an.classInstantiations(), an.generic_class_names, null, an.closure_infos, an.state.defer_synthetic_names, an.state.from_imports, an.functions_used_as_value, an.state.module_aliases, an.state.decorated_functions.items, backend, .hosted, .{ .sink = &sink, .user_stmt_start = module.body.len - user_body_len, .analysis = &buf }, an.callback_targets, an.resolved_bases, an.state.class_ctors.items, false, "");
    return buf.items;
}

/// Faz FFI.3 (bkz. nox-teknik-spesifikasyon.md §3.148) `-rdynamic` (POSIX/
/// ELF) / `-Wl,--export-all-symbols` (Windows/PE) TÜM global sembolleri
/// dinamik sembol tablosuna koyduğundan, linker'ın "hiçbir yerden
/// erişilemeyen kodu ele" (`--gc-sections`/`-dead_strip`) mantığını FİİLEN
/// devre dışı bırakıyordu (macOS'ta `-rdynamic` OLMADAN + `-dead_strip` İLE
/// aynı program 7.68 MB'tan 1.52 MB'a İNİYOR, ama `-rdynamic`+`-dead_strip`
/// BİRLİKTE HİÇBİR fark YARATMIYOR). O turda çözüm 5 SABİT sembolü (`nox_
/// json_make_json_value`/`nox_class_release_dispatch`/`nox_trace_dispatch`/
/// `nox_gc_free_dispatch`/`nox_class_name_dispatch`) dinamik sembol
/// tablosuna KOYUP GERİ KALANIN dead-strip edilmesine İZİN vermekti — bu 5
/// sembol `runtime/`nin KENDİ `dlopen(null,...)+dlsym`iyle ÇALIŞMA ZAMANINDA
/// ARANIYORDU. Faz F.0.1'DEN İTİBAREN (bkz. proje planı "Freestanding Nox —
/// dlopen/dlsym-tabanlı dispatch'i statik, 'push' modeli bir kayıt
/// mekanizmasına çevirme") BU 5 sembol ARTIK dlsym İLE ARANMIYOR —
/// `compiler/codegen_qbe/registration.zig`'in `emitDispatchTableRegistration`ı
/// bunları `$nox_register_dispatch_table`e DOĞRUDAN, GERÇEK bir çağrı
/// argümanı OLARAK REFERANS ALIYOR (statik linkleme) — bu YÜZDEN ARTIK
/// dinamik sembol tablosuna KOYULMALARINA HİÇ GEREK YOK (zaten kullanılan
/// bir sembolü `--gc-sections`/`-dead_strip` ASLA silmez). macOS/Linux'ta
/// `-exported_symbol`/`--export-dynamic-symbol` özel-durumu TAMAMEN
/// KALDIRILDI, SADECE genel dead-stripping bayrağı KALDI. Windows BİLİNÇLİ
/// olarak DOKUNULMADI (gerçek Windows CI erişimi/link-davranışı doğrulaması
/// OLMADAN `--export-all-symbols`i KALDIRMAK riskli — AYRI, gelecekteki bir
/// tur). **2.2 aşama 9'da yapıldı:** gerçek Windows PC'de 598 golden eski/yeni bağlamayla aynı çıktıyı verdi.
fn computeLinkerVisibilityArgs() []const []const u8 {
    if (builtin.os.tag == .windows) {
        // 2.2 aşama 9: `--export-all-symbols` ölü kod atmayı fiilen kapatıyordu (Linux/macOS'ta aynı sebeple çoktan kaldırılmıştı); Windows PC'de golden korpusu eski/yeni bağlamayla aynı çıktıyı verdi.
        // Aşama 6.4: `--no-insert-timestamp` — lld PE başlığına (ve debug dizinine) bağlama anını yazmaz: aynı girdi bayt-bayt aynı `.exe`.
        // v2.2.226: `--stack,8388608` — PE ana iş parçacığı yığını varsayılan 1 MiB'tır (Linux/macOS 8 MiB); derin özyinelemeli
        // programlar (ör. selfhost `noxc-nox`) Windows'ta STATUS_STACK_OVERFLOW (0xC00000FD) ile düşüyordu. Yalnızca ayrılan adres alanı; işlenen bellek değişmez.
        return &.{ "-Wl,--gc-sections", "-Wl,--no-insert-timestamp", "-Wl,--stack,8388608" };
    }
    if (builtin.os.tag == .macos) {
        return &.{"-Wl,-dead_strip"};
    }
    // Linux (ELF/GNU ld).
    return &.{"-Wl,--gc-sections"};
}

/// Tek bir `.nox` dosyasını uçtan uca derler (lex→parse→import çözümü→tip
/// denetimi→[isteğe bağlı döküm]→codegen→qbe→cc) ve üretilen binary'nin
/// yolunu döner. Hata durumlarında (mevcut davranışla BİREBİR aynı mesaj/
/// çıkış kodu) doğrudan `std.process.exit(1)` çağırır — `cmdBuild`/`cmdRun`
/// bu davranışı DEĞİŞTİRMEDEN miras alır.
fn isScalarSlotType(te: ast.TypeExpr) bool {
    const name = switch (te) {
        .simple => |n| n,
        else => return false,
    };
    return std.mem.eql(u8, name, "int") or std.mem.eql(u8, name, "bool") or std.mem.eql(u8, name, "float") or
        std.mem.eql(u8, name, "i8") or std.mem.eql(u8, name, "i16") or std.mem.eql(u8, name, "i32") or
        std.mem.eql(u8, name, "i64") or std.mem.eql(u8, name, "isize") or std.mem.eql(u8, name, "u8") or
        std.mem.eql(u8, name, "u16") or std.mem.eql(u8, name, "u32") or std.mem.eql(u8, name, "u64") or
        std.mem.eql(u8, name, "usize");
}

fn collectFunctionScalars(a: std.mem.Allocator, body: []const ast.Stmt, out: *std.ArrayListUnmanaged([]const u8)) !void {
    for (body) |s| {
        if (s.kind != .var_decl) continue;
        const vd = s.kind.var_decl;
        if (!isScalarSlotType(vd.type_expr)) continue;
        var seen = false;
        for (out.items) |existing| {
            if (std.mem.eql(u8, existing, vd.name)) seen = true;
        }
        if (!seen) try out.append(a, vd.name);
    }
}

fn collectScalarLocalNames(a: std.mem.Allocator, module: ast.Module, out: *std.ArrayListUnmanaged([]const u8)) !void {
    for (module.body) |s| {
        switch (s.kind) {
            .func_def => |fd| try collectFunctionScalars(a, fd.body, out),
            .class_def => |cd| {
                for (cd.methods) |m| try collectFunctionScalars(a, m.body, out);
            },
            else => {},
        }
    }
}

/// Kullanıcı dosyasındaki skaler yerel adlarını `.debug_str`e ekler.
/// Birleştirilmiş modül kullanılmaz: stdlib satırları kullanıcının
/// kaynak ofsetleriyle örtüşmez.
fn appendScalarLocalNames(io: std.Io, a: std.mem.Allocator, asm_path: []const u8, qbe_arch: []const u8, user_module: ast.Module) !void {
    var names: std.ArrayListUnmanaged([]const u8) = .empty;
    try collectScalarLocalNames(a, user_module, &names);
    if (names.items.len == 0) return;

    const apple = std.mem.indexOf(u8, qbe_arch, "apple") != null;
    const win = std.mem.eql(u8, qbe_arch, "amd64_win");
    var extra: std.ArrayListUnmanaged(u8) = .empty;
    try extra.appendSlice(a, "\n");
    if (apple) {
        try extra.appendSlice(a, ".section __DWARF,__debug_str,regular,debug\n");
    } else if (win) {
        try extra.appendSlice(a, ".section .debug_str,\"dr\"\n");
    } else {
        try extra.appendSlice(a, ".section .debug_str,\"MS\",@progbits,1\n");
    }
    for (names.items) |name| {
        try extra.appendSlice(a, ".asciz \"");
        try extra.appendSlice(a, name);
        try extra.appendSlice(a, "\"\n");
    }

    const existing = try std.Io.Dir.cwd().readFileAlloc(io, asm_path, a, .limited(32 * 1024 * 1024));
    const combined = try std.mem.concat(a, u8, &.{ existing, extra.items });
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = asm_path, .data = combined });
}

fn mobileMaskOf(info: ?qbe_target.HostedTargetInfo) checker.MobileMask {
    return frontend.mobileMaskOf(info);
}

fn stripOneExt(path: []const u8) []const u8 {
    const slash = std.mem.lastIndexOfScalar(u8, path, '/');
    const dot = std.mem.lastIndexOfScalar(u8, path, '.') orelse return path;
    if (slash) |s| {
        if (dot < s) return path;
    }
    return path[0..dot];
}

fn runTool(gpa: std.mem.Allocator, io: std.Io, argv: []const []const u8) !void {
    const result = std.process.run(gpa, io, .{ .argv = argv }) catch |err| {
        if (err == error.FileNotFound) {
            printErr("command not found: {s}\n", .{argv[0]});
            return error.BuildFailed;
        }
        return err;
    };
    defer gpa.free(result.stdout);
    defer gpa.free(result.stderr);
    if (result.term != .exited or result.term.exited != 0) {
        printErr("{s} failed:\n{s}\n", .{ argv[0], result.stderr });
        return error.BuildFailed;
    }
}

fn appleSdkPath(gpa: std.mem.Allocator, io: std.Io, sdk: []const u8) ![]u8 {
    const result = std.process.run(gpa, io, .{ .argv = &.{ "xcrun", "--sdk", sdk, "--show-sdk-path" } }) catch {
        printErr("xcrun not found: an Apple SDK is required for {s}\n", .{sdk});
        return error.BuildFailed;
    };
    defer gpa.free(result.stderr);
    if (result.term != .exited or result.term.exited != 0) {
        gpa.free(result.stdout);
        printErr("xcrun --sdk {s} failed:\n{s}\n", .{ sdk, result.stderr });
        return error.BuildFailed;
    }
    const trimmed = std.mem.trim(u8, result.stdout, " \t\r\n");
    if (trimmed.len == 0) {
        gpa.free(result.stdout);
        printErr("xcrun --sdk {s} returned an empty SDK path\n", .{sdk});
        return error.BuildFailed;
    }
    const owned = try gpa.dupe(u8, trimmed);
    gpa.free(result.stdout);
    return owned;
}

fn commandSucceeds(gpa: std.mem.Allocator, io: std.Io, argv: []const []const u8) bool {
    const result = std.process.run(gpa, io, .{ .argv = argv }) catch return false;
    defer gpa.free(result.stdout);
    defer gpa.free(result.stderr);
    return result.term == .exited and result.term.exited == 0;
}

fn findNdkClang(gpa: std.mem.Allocator, io: std.Io) ?[]u8 {
    const hosts = [_][]const u8{ "darwin-arm64", "darwin-x86_64", "linux-aarch64", "linux-x86_64", "windows-x86_64" };
    var root_buf: [3]?[]const u8 = .{ null, null, null };
    var owned_parent: ?[]u8 = null;
    defer if (owned_parent) |p| gpa.free(p);
    if (std.c.getenv("ANDROID_NDK_HOME")) |p| root_buf[0] = std.mem.span(p);
    if (std.c.getenv("ANDROID_NDK_ROOT")) |p| root_buf[1] = std.mem.span(p);
    if (std.c.getenv("HOME")) |home| {
        owned_parent = std.fmt.allocPrint(gpa, "{s}/Library/Android/sdk/ndk", .{std.mem.span(home)}) catch null;
        if (owned_parent) |parent| {
            if (commandSucceeds(gpa, io, &.{ "test", "-d", parent })) {
                const listed = std.process.run(gpa, io, .{ .argv = &.{ "ls", "-1", parent } }) catch null;
                if (listed) |result| {
                    defer gpa.free(result.stdout);
                    defer gpa.free(result.stderr);
                    var last: ?[]const u8 = null;
                    var lines = std.mem.splitScalar(u8, result.stdout, '\n');
                    while (lines.next()) |line| {
                        if (line.len > 0) last = line;
                    }
                    if (last) |name| {
                        root_buf[2] = std.fmt.allocPrint(gpa, "{s}/{s}", .{ parent, name }) catch null;
                    }
                }
            }
        }
    }
    defer if (root_buf[2]) |p| gpa.free(p);
    for (root_buf) |maybe| {
        const root = maybe orelse continue;
        for (hosts) |host| {
            const path = std.fmt.allocPrint(gpa, "{s}/toolchains/llvm/prebuilt/{s}/bin/clang", .{ root, host }) catch continue;
            if (commandSucceeds(gpa, io, &.{ "test", "-x", path })) return path;
            gpa.free(path);
        }
    }
    return null;
}

fn linkMobile(gpa: std.mem.Allocator, io: std.Io, a: std.mem.Allocator, stem: []const u8, ir: []const u8, info: qbe_target.HostedTargetInfo, emit: EmitKind, output_override: ?[]const u8, resource_dirs: project.ResourceDirs) ![]const u8 {
    const base = stripOneExt(output_override orelse stem);
    const ll_path = try std.fmt.allocPrint(a, "{s}.ll", .{base});
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = ll_path, .data = ir });
    const obj_path = if (emit == .obj and output_override != null) output_override.? else try std.fmt.allocPrint(a, "{s}.o", .{base});
    var argv: std.ArrayListUnmanaged([]const u8) = .empty;
    var sdk_owned: ?[]u8 = null;
    defer if (sdk_owned) |s| gpa.free(s);
    var ndk_owned: ?[]u8 = null;
    defer if (ndk_owned) |p| gpa.free(p);
    if (info.apple_sdk.len > 0) {
        const sdk = try appleSdkPath(gpa, io, info.apple_sdk);
        sdk_owned = sdk;
        try argv.appendSlice(a, &.{ "clang", "-c", "-O2", "-Wno-override-module", "-fPIC", "-target", info.llvmTriple(), "-isysroot", sdk, "-o", obj_path, ll_path });
    } else {
        const ndk = findNdkClang(gpa, io) orelse {
            printErr("Android target '{s}' needs the NDK clang (set ANDROID_NDK_HOME)\n", .{info.llvmTriple()});
            return error.BuildFailed;
        };
        ndk_owned = ndk;
        try argv.appendSlice(a, &.{ ndk, "-c", "-O2", "-Wno-override-module", "-fPIC", "-target", info.llvmTriple(), "-o", obj_path, ll_path });
    }
    try runTool(gpa, io, argv.items);
    if (emit == .obj) return if (output_override) |p| p else obj_path;
    const rt_path = try std.fmt.allocPrint(a, "{s}/lib/{s}.o", .{ resource_dirs.install_root, info.runtime_object_name });
    if (std.Io.Dir.accessAbsolute(io, rt_path, .{})) |_| {} else |_| {
        printErr("mobile runtime '{s}' is missing; build it with: zig build mobile-rt\n", .{rt_path});
        return error.BuildFailed;
    }
    try verifyRuntimeStamp(io, a, rt_path);
    if (emit == .static_lib) {
        const archive = output_override orelse try std.fmt.allocPrint(a, "{s}.a", .{base});
        if (info.apple_sdk.len > 0) {
            try runTool(gpa, io, &.{ "libtool", "-static", "-o", archive, obj_path, rt_path });
        } else {
            try runTool(gpa, io, &.{ "ar", "rcs", archive, obj_path, rt_path });
        }
        return archive;
    }
    const shared = output_override orelse try std.fmt.allocPrint(a, "{s}.so", .{base});
    const ndk = ndk_owned orelse {
        printErr("Android shared library needs the NDK clang (set ANDROID_NDK_HOME)\n", .{});
        return error.BuildFailed;
    };
    const page = try std.fmt.allocPrint(a, "-Wl,-z,max-page-size={d}", .{info.min_page});
    const base_argv = [_][]const u8{ ndk, "-shared", "-fPIC", "-target", info.llvmTriple(), page, "-o", shared, obj_path, rt_path, "-lm", "-ldl", "-llog" };
    var strict: std.ArrayListUnmanaged([]const u8) = .empty;
    try strict.appendSlice(a, base_argv[0..6]);
    try strict.append(a, "-Wl,--no-undefined");
    try strict.appendSlice(a, base_argv[6..]);
    const strict_result = std.process.run(gpa, io, .{ .argv = strict.items }) catch return error.BuildFailed;
    defer gpa.free(strict_result.stdout);
    defer gpa.free(strict_result.stderr);
    if (strict_result.term == .exited and strict_result.term.exited == 0) return shared;
    // x86_64 Bionic, API 29'dan önce `__tls_get_addr`ı libc'de değil
    // dinamik bağlayıcıda tanımlar. Başka çözülmemiş sembol varsa bağ hata verir.
    if (onlyUndefinedSymbol(strict_result.stderr, "__tls_get_addr")) {
        try runTool(gpa, io, &base_argv);
        return shared;
    }
    printErr("{s} failed:\n{s}\n", .{ ndk, strict_result.stderr });
    return error.BuildFailed;
}

/// UR-013: bir COFF nesnesinin (x64/x86) TANIMLI dış sembollerinden `prefix` ile başlayanları `out`a ekler (sıradan 18 baytlık sembol girdileri; kısa adlar satır içi, uzunlar dize tablosunda).
fn coffDefinedExterns(a: std.mem.Allocator, bytes: []const u8, prefix: []const u8, out: *std.ArrayListUnmanaged([]const u8)) !void {
    if (bytes.len < 20) return;
    const machine = std.mem.readInt(u16, bytes[0..2], .little);
    if (machine != 0x8664 and machine != 0x14c and machine != 0xaa64) return;
    const sym_off: usize = std.mem.readInt(u32, bytes[8..12], .little);
    const nsyms: usize = std.mem.readInt(u32, bytes[12..16], .little);
    if (sym_off == 0 or sym_off + nsyms * 18 > bytes.len) return;
    const str_off = sym_off + nsyms * 18;
    var i: usize = 0;
    while (i < nsyms) {
        const e = bytes[sym_off + i * 18 ..][0..18];
        const aux: usize = e[17];
        defer i += 1 + aux;
        const section = std.mem.readInt(i16, e[12..14], .little);
        if (e[16] != 2 or section <= 0) continue; // dış (EXTERNAL) ve bir bölümde tanımlı
        var name: []const u8 = undefined;
        if (std.mem.readInt(u32, e[0..4], .little) == 0) {
            const off: usize = std.mem.readInt(u32, e[4..8], .little);
            if (str_off + off >= bytes.len) continue;
            const tail = bytes[str_off + off ..];
            name = tail[0 .. std.mem.indexOfScalar(u8, tail, 0) orelse tail.len];
        } else {
            name = e[0..8];
            name = name[0 .. std.mem.indexOfScalar(u8, name, 0) orelse 8];
        }
        if (std.mem.startsWith(u8, name, prefix)) try out.append(a, try a.dupe(u8, name));
    }
}

/// UR-001 (NoxPy, v2.2.75): masaüstü kütüphane çıktısı (LLVM). `.ll` → `-fPIC` nesne (`main`siz: `library_mode`); `--emit-static-lib` nesne + `noxrt.o`yu arşivler,
/// `--emit-shared-lib` `.so`/`.dylib`/`.dll` bağlar (ELF'te `--no-undefined`). `info == null` ana makine hedefidir. Dışa aktarım yüzeyi (`nox_host.h`) UR-002'nin işidir.
fn linkDesktopLib(gpa: std.mem.Allocator, io: std.Io, a: std.mem.Allocator, stem: []const u8, ir: []const u8, info: ?qbe_target.HostedTargetInfo, emit: EmitKind, output_override: ?[]const u8, resource_dirs: project.ResourceDirs, module: ast.Module, extern_root: ?[]const u8) ![]const u8 {
    const base = stripOneExt(output_override orelse stem);
    const ll_path = try std.fmt.allocPrint(a, "{s}.ll", .{base});
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = ll_path, .data = ir });
    const target_win = if (info) |ht| ht.is_windows else builtin.os.tag == .windows;
    const target_mac = if (info) |ht| std.mem.endsWith(u8, ht.zig_triple, "macos") else builtin.os.tag == .macos;
    // 7.2b: macOS ana makinede macOS hedefi sistem `clang -target` ile (SDK hazır); diğer çapraz hedefler `.cross`.
    const mac_native = info != null and target_mac and builtin.os.tag == .macos;
    const driver: CcDriver = if (info != null and !mac_native) .cross else ccDriver(gpa, io);
    const obj_path = if (emit == .obj and output_override != null) output_override.? else try std.fmt.allocPrint(a, "{s}.o", .{base});

    var cc: std.ArrayListUnmanaged([]const u8) = .empty;
    try cc.appendSlice(a, &.{ "clang", "-O2", "-Wno-override-module" });
    if (mac_native) try cc.appendSlice(a, &.{ "-target", info.?.llvmTriple() }) else if (builtin.os.tag == .windows) try cc.appendSlice(a, &.{ "-target", "x86_64-w64-windows-gnu" });
    if (!target_win) try cc.append(a, "-fPIC");
    if (driver == .cross) {
        try crossCompile(gpa, io, a, try crossClangArgs(a, info, null), if (target_win) &.{} else &.{"-fPIC"}, obj_path, ll_path);
    } else {
        var obj_argv: std.ArrayListUnmanaged([]const u8) = .empty;
        try obj_argv.appendSlice(a, cc.items);
        try obj_argv.appendSlice(a, &.{ "-c", "-o", obj_path, ll_path });
        runTool(gpa, io, obj_argv.items) catch |err| {
            if (err == error.FileNotFound) {
                printErr("clang not found: the LLVM backend needs 'clang' on PATH (for example: brew install llvm)\n", .{});
                return error.BuildFailed;
            }
            return err;
        };
    }
    if (emit == .obj) return obj_path;

    const rt_path: []const u8 = if (info) |ht| try std.fmt.allocPrint(a, "{s}/lib/{s}.o", .{ resource_dirs.install_root, ht.runtime_object_name }) else resource_dirs.noxrt_path;
    try verifyRuntimeStamp(io, a, rt_path);
    const swap_path: ?[]const u8 = if (!target_win) null else if (info) |ht| try std.fmt.allocPrint(a, "{s}/lib/swap_asm-{s}.o", .{ resource_dirs.install_root, ht.runtime_object_name }) else resource_dirs.swap_asm_path;
    if (emit == .static_lib) {
        const archive = output_override orelse try std.fmt.allocPrint(a, "{s}.a", .{base});
        std.Io.Dir.cwd().deleteFile(io, archive) catch {}; // `ar rcs` var olan arşive ekler: temiz başla
        var ar: std.ArrayListUnmanaged([]const u8) = .empty;
        if (builtin.os.tag == .macos and target_mac) {
            try ar.appendSlice(a, &.{ "libtool", "-static", "-o", archive });
        } else if (driver == .cross) {
            try ar.appendSlice(a, &.{ try llvmTool(io, a, "llvm-ar"), "rcs", archive });
        } else if (builtin.os.tag == .windows) {
            try ar.appendSlice(a, &.{ "llvm-ar", "rcs", archive });
        } else {
            try ar.appendSlice(a, &.{ "ar", "rcs", archive });
        }
        try ar.appendSlice(a, &.{ obj_path, rt_path });
        if (swap_path) |sp| try ar.append(a, sp);
        try runTool(gpa, io, ar.items);
        return archive;
    }
    const ext: []const u8 = if (target_win) "dll" else if (target_mac) "dylib" else "so";
    const shared = output_override orelse try std.fmt.allocPrint(a, "{s}.{s}", .{ base, ext });
    // 7.2b: çapraz paylaşımlı kütüphane — tarifle `lld` (`link-shared.txt`); bayraklar bağlayıcının kendi sözdizimiyle.
    if (driver == .cross) {
        var inputs: std.ArrayListUnmanaged([]const u8) = .empty;
        try inputs.appendSlice(a, &.{ obj_path, rt_path });
        if (swap_path) |sp| try inputs.append(a, sp);
        var extra: std.ArrayListUnmanaged([]const u8) = .empty;
        if (!target_win and !target_mac) try extra.append(a, "--no-undefined");
        if (g_host_abi and !target_win) {
            const list_path = try std.fmt.allocPrint(a, "{s}.exports", .{base});
            if (target_mac) {
                try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = list_path, .data = "_nox_host_*\n" });
                try extra.appendSlice(a, &.{ "-exported_symbols_list", list_path });
            } else {
                try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = list_path, .data = "{ global: nox_host_*; local: *; };\n" });
                try extra.append(a, try std.fmt.allocPrint(a, "--version-script={s}", .{list_path}));
            }
        }
        if (g_host_abi and target_win) try extra.append(a, try std.fmt.allocPrint(a, "-DEF:{s}", .{try writeHostAbiDef(gpa, io, a, base, obj_path, rt_path)}));
        try appendExternLinkArgs(io, a, &extra, module, extern_root, try clibsArchivePath(a, resource_dirs, info));
        try crossLink(gpa, io, a, resource_dirs.install_root, info.?.runtime_object_name, "shared", shared, inputs.items, extra.items);
        return shared;
    }
    var ld: std.ArrayListUnmanaged([]const u8) = .empty;
    try ld.appendSlice(a, cc.items);
    try ld.append(a, "-shared");
    if (!target_win and !target_mac) try ld.append(a, "-Wl,--no-undefined");
    // UR-003 (NoxPy): `--host-abi` ile YALNIZCA `nox_host_*` sembolleri dışa açılır; çalışma zamanı/kullanıcı sembolleri yerel olur (iki bağımsız Nox eklentisi aynı süreçte sembol
    // karışmadan yaşar, `nm -gU` yalnızca `nox_host_*` gösterir). Windows DLL'inde aynısı bir `.def` dışa aktarım listesiyle sağlanır (aşağıda).
    if (g_host_abi and !target_win) {
        const list_path = try std.fmt.allocPrint(a, "{s}.exports", .{base});
        if (target_mac) {
            try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = list_path, .data = "_nox_host_*\n" });
            try ld.append(a, try std.fmt.allocPrint(a, "-Wl,-exported_symbols_list,{s}", .{list_path}));
        } else {
            try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = list_path, .data = "{ global: nox_host_*; local: *; };\n" });
            try ld.append(a, try std.fmt.allocPrint(a, "-Wl,--version-script={s}", .{list_path}));
        }
    }
    // UR-013 (Windows COFF): `--host-abi` DLL'i YALNIZCA `nox_host_*` sembollerini dışa açar (mingw'in "hepsini dışa aç" varsayılanı yerine açık `.def` dışa aktarım listesi). Liste, nesne + çalışma zamanı
    // nesnesinin COFF sembol tablolarından okunur (araç bağımsız: `nm`/`dumpbin` gerekmez); `.lib` içe aktarma kitaplığı da aynı liste ile üretilir.
    const def_path: ?[]const u8 = if (g_host_abi and target_win) try writeHostAbiDef(gpa, io, a, base, obj_path, rt_path) else null;
    try ld.appendSlice(a, &.{ "-o", shared, obj_path, rt_path });
    if (def_path) |dp| try ld.append(a, dp);
    if (swap_path) |sp| try ld.append(a, sp);
    try ld.append(a, "-lm");
    if (target_win) try ld.appendSlice(a, &.{ "-lntdll", "-lws2_32", "-lcrypt32", "-Wl,--no-insert-timestamp" });
    try appendExternLinkArgs(io, a, &ld, module, extern_root, try clibsArchivePath(a, resource_dirs, info));
    if (info) |ht| try appendMacCompilerRt(io, a, &ld, resource_dirs.install_root, ht.runtime_object_name);
    const r = std.process.run(gpa, io, .{ .argv = ld.items }) catch |err| {
        if (err == error.FileNotFound) {
            printErr("clang not found: the LLVM backend needs 'clang' on PATH (for example: brew install llvm)\n", .{});
            return error.BuildFailed;
        }
        return err;
    };
    defer gpa.free(r.stdout);
    defer gpa.free(r.stderr);
    if (r.term != .exited or r.term.exited != 0) {
        printErr("clang failed:\n{s}\n", .{r.stderr});
        return error.BuildFailed;
    }
    return shared;
}

/// UR-013 (Windows COFF): `--host-abi` DLL'i YALNIZCA `nox_host_*` sembollerini dışa açar (mingw'in "hepsini dışa aç" varsayılanı yerine açık `.def` dışa aktarım
/// listesi). Liste, nesne + çalışma zamanı nesnesinin COFF sembol tablolarından okunur (araç bağımsız: `nm`/`dumpbin` gerekmez). `<base>.def` yolunu döndürür.
fn writeHostAbiDef(gpa: std.mem.Allocator, io: std.Io, a: std.mem.Allocator, base: []const u8, obj_path: []const u8, rt_path: []const u8) ![]const u8 {
    var names: std.ArrayListUnmanaged([]const u8) = .empty;
    for ([_][]const u8{ obj_path, rt_path }) |obj_file| {
        const bytes = std.Io.Dir.cwd().readFileAlloc(io, obj_file, gpa, .limited(256 * 1024 * 1024)) catch continue;
        defer gpa.free(bytes);
        try coffDefinedExterns(a, bytes, "nox_host_", &names);
    }
    std.mem.sort([]const u8, names.items, {}, struct {
        fn lt(_: void, x: []const u8, y: []const u8) bool {
            return std.mem.lessThan(u8, x, y);
        }
    }.lt);
    var def: std.ArrayListUnmanaged(u8) = .empty;
    try def.appendSlice(a, "EXPORTS\n");
    var prev: []const u8 = "";
    for (names.items) |n| {
        if (std.mem.eql(u8, n, prev)) continue;
        prev = n;
        try def.appendSlice(a, try std.fmt.allocPrint(a, "    {s}\n", .{n}));
    }
    const dp = try std.fmt.allocPrint(a, "{s}.def", .{base});
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = dp, .data = def.items });
    return dp;
}

fn linkWasm(gpa: std.mem.Allocator, io: std.Io, a: std.mem.Allocator, stem: []const u8, ir: []const u8, info: qbe_target.HostedTargetInfo, output_override: ?[]const u8, resource_dirs: project.ResourceDirs, module: ast.Module, extern_root: ?[]const u8) ![]const u8 {
    const base = stripOneExt(output_override orelse stem);
    const ll_path = try std.fmt.allocPrint(a, "{s}.ll", .{base});
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = ll_path, .data = ir });
    const out_path = output_override orelse try std.fmt.allocPrint(a, "{s}.wasm", .{base});
    const rt_path = try std.fmt.allocPrint(a, "{s}/lib/{s}.o", .{ resource_dirs.install_root, info.runtime_object_name });
    if (std.Io.Dir.accessAbsolute(io, rt_path, .{})) |_| {} else |_| {
        printErr("wasm runtime '{s}' is missing; build it with: zig build wasm-rt\n", .{rt_path});
        return error.BuildFailed;
    }
    try verifyRuntimeStamp(io, a, rt_path);
    // 7.2c (v2.2.213): `.ll` → `clang -c -target wasm32-*`, bağlama paketteki wasi-libc/compiler-rt girdileriyle `wasm-ld` (`lib/sysroot/<varyant>`); Zig gerekmez.
    const obj_path = try std.fmt.allocPrint(a, "{s}.o", .{stripOneExt(out_path)});
    try crossCompile(gpa, io, a, try crossClangArgs(a, info, null), &.{}, obj_path, ll_path);
    var inputs: std.ArrayListUnmanaged([]const u8) = .empty;
    try inputs.appendSlice(a, &.{ obj_path, rt_path });
    // Bağlanacak nesneler ve bayraklar `compiler/wasm_link.zig`de planlanır (tarayıcıdaki WASM derleyici ile ortak, spec §3.353).
    const link_plan = try wasm_link.plan(a, info, ir);
    // SQLite amalgamation'ı ayrı bir nesne olarak kurulur; yalnızca `nox_sqlite_*` çağıran programlara bağlanır (diğerleri büyümez).
    if (link_plan.sqlite) {
        const sqlite_path = try std.fmt.allocPrint(a, "{s}/lib/{s}-sqlite3.o", .{ resource_dirs.install_root, info.runtime_object_name });
        if (std.Io.Dir.accessAbsolute(io, sqlite_path, .{})) |_| {} else |_| {
            printErr("wasm sqlite object '{s}' is missing; build it with: zig build wasm-rt\n", .{sqlite_path});
            return error.BuildFailed;
        }
        try inputs.append(a, sqlite_path);
    }
    var extra: std.ArrayListUnmanaged([]const u8) = .empty;
    // `-Wl,a,b` (zig cc/clang sürücü biçimi) → `wasm-ld` argümanları `a b`.
    for (link_plan.ld_flags) |f| {
        if (std.mem.startsWith(u8, f, "-Wl,")) {
            var it = std.mem.splitScalar(u8, f["-Wl,".len..], ',');
            while (it.next()) |p| try extra.append(a, p);
        } else try extra.append(a, f);
    }
    // libc/libm: `from "m"` bildirimleri wasi-libc'ye (wasi) ya da çalışma zamanındaki (`wasm_libc.zig`/compiler-rt) tanımlara çözülür; `-lm` verilmez.
    try appendExternLinkArgs(io, a, &extra, module, extern_root, null);
    try crossLink(gpa, io, a, resource_dirs.install_root, info.runtime_object_name, "exe", out_path, inputs.items, extra.items);
    if (info.wasm_asyncify) {
        // Asyncify (ADR-014): bağlanmış modülün çağrı zinciri `wasm-opt --asyncify` ile çözülüp sarılabilir hâle getirilir. Sürücü (`nox_asyncify_run_main`) dönüşümden muaftır.
        if (!probeOk(gpa, io, &.{ "wasm-opt", "--version" })) {
            printErr("--asyncify needs 'wasm-opt' (binaryen) on PATH (brew install binaryen, apt install binaryen)\n", .{});
            return error.BuildFailed;
        }
        // `NOX_WASM_NAMES=1`: işlev adlarını (name section) çıktıda tutar — wasm yığın izleri adlı olur (tanılama).
        const keep_names = std.c.getenv("NOX_WASM_NAMES") != null;
        if (keep_names) {
            try runTool(gpa, io, &.{ "wasm-opt", out_path, "--strip-dwarf", "--enable-bulk-memory", "--enable-sign-ext", "--enable-nontrapping-float-to-int", "--enable-mutable-globals", "--asyncify", "--pass-arg=asyncify-removelist@*nox_asyncify_run*", "--pass-arg=asyncify-ignore-imports", "-O2", "-g", "-o", out_path });
        } else {
            try runTool(gpa, io, &.{ "wasm-opt", out_path, "--strip-dwarf", "--enable-bulk-memory", "--enable-sign-ext", "--enable-nontrapping-float-to-int", "--enable-mutable-globals", "--asyncify", "--pass-arg=asyncify-removelist@*nox_asyncify_run*", "--pass-arg=asyncify-ignore-imports", "-O2", "-o", out_path });
        }
    }
    return out_path;
}

fn onlyUndefinedSymbol(stderr: []const u8, name: []const u8) bool {
    var seen = false;
    var it = std.mem.splitScalar(u8, stderr, '\n');
    while (it.next()) |line| {
        const marker = "undefined symbol: ";
        const at = std.mem.indexOf(u8, line, marker) orelse continue;
        const sym = std.mem.trim(u8, line[at + marker.len ..], " \r");
        if (!std.mem.eql(u8, sym, name)) return false;
        seen = true;
    }
    return seen;
}

fn buildOne(gpa: std.mem.Allocator, io: std.Io, a: std.mem.Allocator, path_arg: []const u8, verbose: bool, output_override: ?[]const u8, nox_home: []const u8, resource_dirs: project.ResourceDirs, debug_info: bool, backend_choice: BackendChoice, profile: codegen.Profile, fetch_policy: fetch.FetchPolicy, target: ?[]const u8, emit_asm: bool, emit: EmitKind) ![]const u8 {
    const release = resolveRelease(gpa, io, backend_choice, profile, target, emit_asm, debug_info);
    const hosted_info: ?qbe_target.HostedTargetInfo = if (profile == .hosted and target != null) qbe_target.hostedTargetInfo(target.?) else null;
    if (hosted_info) |ht| {
        if (ht.isMobile()) {
            if (emit == .exe) {
                printErr("mobile target '{s}' does not emit an executable; pass --emit-obj, --emit-static-lib, or --emit-shared-lib\n", .{target.?});
                return error.BuildFailed;
            }
            if (ht.mobile != .android and emit == .shared_lib) {
                printErr("mobile target '{s}' emits a static library; --emit-shared-lib is for Android\n", .{target.?});
                return error.BuildFailed;
            }
        }
    }
    if (emit == .host_obj and (!release or target != null)) {
        printErr("--selfhost-obj needs the native LLVM backend (clang on PATH) and no --target\n", .{});
        return error.BuildFailed;
    }
    if (emit != .exe and emit != .host_obj) {
        // UR-001 (NoxPy, v2.2.75): masaüstü hosted hedeflerde (ve ana makinede) de kütüphane çıktısı — yalnız LLVM yolunda (PIC nesne + PIC `noxrt.o`).
        const mobile = hosted_info != null and hosted_info.?.isMobile();
        const desktop = profile == .hosted and (hosted_info == null or hosted_info.?.isDesktop());
        if (!mobile and !desktop) {
            printErr("--emit-obj, --emit-static-lib and --emit-shared-lib require a hosted desktop or mobile --target\n", .{});
            return error.BuildFailed;
        }
        if (desktop and !release) {
            printErr("--emit-obj, --emit-static-lib and --emit-shared-lib on desktop targets need the LLVM backend (clang on PATH); do not pass --backend qbe\n", .{});
            return error.BuildFailed;
        }
    }
    // Faz R.3+F.1 tamamlama (bkz. plan dosyası): `--release` (LLVM) yolu
    // GERÇEK OS iş parçacıklarına dayanan paylaşılan bir `WorkerPool`
    // kurar (Task[T]/Channel[T] DAHİL, TÜM `spawn`lar İçİn) — freestanding
    // profilinde (F.0.7'nin `lib_freestanding.zig`si worker_pool.zig'i
    // BİLİNÇLİ olarak HARİÇ TUTUYOR) BU HENÜZ ÇÖZÜLMEMİŞ bir etkileşimdir,
    // bu YÜZDEN v1 KOŞULSUZ olarak reddeder — TEK, ÜST-DÜZEY kontrol
    // NOKTASI (`buildOne`nin KENDİSİ) `cmdBuild`/`cmdRun`/`cmdTest`nin TÜM
    // çağrı sitelerini otomatik/ücretsiz kapsar.
    if (release and profile == .freestanding) {
        printErr("the freestanding profile currently supports ONLY the QBE backend (it cannot be combined with --release: LLVM's own WorkerPool needs real OS threads, which do not exist in freestanding)\n", .{});
        return error.BuildFailed;
    }
    // Bulundu (kullanıcı geri bildirimi): `noxc upgrade` gibi mistyped/
    // bilinmeyen bir alt komut, tanınan HİÇBİR anahtar kelimeyle
    // eşleşmediğinden `.legacy`ye (bkz. `main`'in belge notu) düşüp
    // BURAYA "upgrade" isimli bir DOSYA olarak geliyordu — ham "error:
    // FileNotFound" mesajı KAFA KARIŞTIRICIYDI. `.nox` İLE BİTMEYEN bir
    // yol İçin (GERÇEK bir `.nox` dosyası YANLIŞLIKLA silinmiş/taşınmış
    // olma İHTİMALİNİ hâlâ AYRI tutarak) bilinmeyen-komut İPUCU eklenir.
    const source = std.Io.Dir.cwd().readFileAlloc(io, path_arg, gpa, .limited(1024 * 1024)) catch |err| {
        if (err == error.FileNotFound) {
            if (std.mem.endsWith(u8, path_arg, ".nox")) {
                printErr("file not found: {s}\n", .{path_arg});
            } else {
                printErr("unknown command or file: '{s}' — for commands, run: noxc --help\n", .{path_arg});
            }
            return error.BuildFailed;
        }
        return err;
    };
    defer gpa.free(source);

    var user_module = try parseUserSource(a, source, path_arg);
    // `user_module`ün ayrıştırıldığı metin (`--checker nox` köprüsü span'leri buna göre çözer).
    var module_src: []const u8 = source;
    // UR-008: `--host-abi` + konteyner/Optional imzalı `@export` işlevleri için Nox adaptörleri kaynağın SONUNA eklenip yeniden ayrıştırılır (satır numaraları değişmez; bkz. host_adapt.zig).
    if (!g_host_abi and (exportSpecFromFlags(a) catch return error.BuildFailed).active()) {
        printErr("--export-public/--export-modules/--export-select/--specialize require --host-abi\n", .{});
        return error.BuildFailed;
    }
    if (g_host_abi) {
        var host_src: []const u8 = source;
        // v2.2.116 (UR-016.3–16.5): `--export-public` & co. — seçili public semboller sentetik `@export` alır, diğer modüller/özelleştirmeler için sarmalayıcılar eklenir.
        const export_plan = try applyExportSpec(io, a, &user_module, &host_src, path_arg, nox_home);
        // UR-009: `@export class` → üst-düzey `@export def <Sınıf>_<yöntem>` sarmalayıcıları (önce); sonra UR-008 konteyner adaptörleri bunların imzalarını da kapsar.
        switch (try host_adapt.synthesizeClasses(a, user_module)) {
            .none => {},
            .err => |msg| {
                printErr("{s}", .{msg});
                return error.BuildFailed;
            },
            .text => |extra| {
                host_src = try std.mem.concat(a, u8, &.{ host_src, "\n", extra });
                user_module = try parseUserSource(a, host_src, path_arg);
                if (export_plan) |ep| try public_api.applyMarks(a, &user_module, &ep.marks);
            },
        }
        switch (try host_adapt.synthesize(a, user_module)) {
            .none => {},
            .err => |msg| {
                printErr("{s}", .{msg});
                return error.BuildFailed;
            },
            .text => |extra| {
                host_src = try std.mem.concat(a, u8, &.{ host_src, "\n", extra });
                user_module = try parseUserSource(a, host_src, path_arg);
                if (export_plan) |ep| try public_api.applyMarks(a, &user_module, &ep.marks);
            },
        }
        module_src = host_src;
    }

    // Faz O §P.6: proje kökü (`nox.json`) BULUNAMAZSA `resolveImports`in
    // ESKİ, DEĞİŞMEMİŞ davranışına (yalnızca `nox.*` stdlib) DÜŞER;
    // BULUNURSA `requires[]`i ÇÖZÜP `resolveProjectImports`i ÇAĞIRIR (bkz.
    // `resolveImportsForBuild`'in belge notu). Her iki yol da (Faz Q.3)
    // `resource_dirs.stdlib_dir`i (CWD-göreli `"stdlib"` DEĞİL, `noxc`nin
    // KENDİ çözülmüş kaynak dizinini) kullanır.
    var module = try resolveImportsForBuild(io, a, user_module, path_arg, nox_home, resource_dirs, fetch_policy);
    _ = &module; // yalnız nightly `--checker nox` yolunda yeniden atanır

    // DENEYSEL (bkz. plan dosyası "`noxc build --release` için deneysel
    // bir LLVM backend'i"): `--release` `.ll`/`clang -O2` yoluna, bayraksız
    // `build` (varsayılan) DEĞİŞMEDEN `.ssa`/`qbe`/`cc` yoluna gider —
    // aşağıda `release`e göre dallanır (bkz. Faz LLVM.5). Faz MN.9.4:
    // `checkModule` ÇAĞRILMADAN ÖNCE hesaplanır — `Checker.backend`
    // (`isThreadTransferSafeType`/`isSpawnParamSafeType`nin backend-
    // farkındalı gevşetmesi İçİn, bkz. checker.zig) BUNU İHTİYAÇ DUYAR.
    const backend: codegen.Backend = if (release) .llvm else .qbe;

    // `checker.check`'in kullanışlı ok/err sarmalayıcısı yerine `Checker`
    // doğrudan kullanılır: Faz 10 generics'i somut örneklemeleri
    // (`checker_state.instantiations`) burada, ownership analizi ve codegen'e
    // iletmek için gereklidir (bkz. checker.zig, "Faz 10: generics" notu).
    // Tip denetimi + codegen meta verisi + IR metni `compiler/frontend.zig`dedir (CLI ve tarayıcıdaki WASM derleyici aynı kodu paylaşır, spec §3.353).
    const fe_cfg: frontend.Config = .{ .backend = backend, .profile = profile, .hosted_info = hosted_info, .deny_capabilities = g_deny_capabilities };
    var analysis: frontend.Analysis = undefined;
    var analyzed = false;
    // Aşama 4 (K1): Nox denetleyicisi başarılıysa onun düz-dizi AST'si (gövde dilimi) Nox kod üretecine verilir.
    var nox_checked_flat: ?@import("parser/ast_flat.zig").Flat = null;
    // 4.9b: Nox denetleyicisi köprüsü işlev imzalarını (`state.functions`) taşımaz; `--host-abi` dışa aktarım listesi (CLI meta verisi) Nox öncesi
    // modülün Zig analiziyle toplanır (açık iş: imza köprüsü / Nox'ta `collectHostExports`).
    const pre_nox_module = module;
    if (comptime build_options.nightly) {
        // Aşama 3.14: Nox denetleyicisi → düz-dizi AST köprüsü → aynı Zig codegen. Kapsam dışı yapı → Zig checker'a açık notla düşer.
        // v2.2.111: freestanding/mobil/wasm/backend kuralları Nox denetleyicisinde (köprü `setConfig` ile hedefi geçirir).
        if (g_checker_nox) {
            const bridge = @import("selfhost_ck_bridge.zig");
            const glue = @import("selfhost_glue.zig");
            const flat = try @import("parser/ast_flat.zig").encodeModule(a, module, module_src);
            const nrt: glue.Runtime = @as(*glue.Runtime, @ptrCast(@alignCast(g_nightly_rt.?))).*;
            if (bridge.analyzeNox(a, nrt, flat, module_src, fe_cfg, .{})) |out| {
                module = out.module;
                analysis = out.analysis;
                analyzed = true;
                nox_checked_flat = flat;
            } else |e| switch (e) {
                error.BuildFailed => return error.BuildFailed,
                error.Unsupported => printErr("note: --checker nox: this program uses a construct the Nox checker does not cover yet; falling back to the Zig checker\n", .{}),
                else => return e,
            }
        }
    }
    if (!analyzed) analysis = frontend.analyze(a, module, fe_cfg, .{}) catch |e| switch (e) {
        error.BuildFailed => return error.BuildFailed,
        else => return e,
    };
    const instantiations = analysis.instantiations();
    const generic_names = analysis.generic_names;
    const class_instantiations = analysis.classInstantiations();
    const generic_class_names = analysis.generic_class_names;

    if (verbose) {
        // `report` yalnızca BU dökümün İÇİN hesaplanır (codegen KENDİ
        // sahiplik kararlarını AYRICA/dahili olarak üretir, `report`ı asla
        // parametre olarak ALMAZ) — `verbose` DEĞİLSE `ownership.analyze`
        // çağrısının KENDİSİ de atlanır, yalnızca I/O DEĞİL, hesaplama da
        // tasarruf edilir.
        const report = try ownership.analyze(a, module, instantiations, generic_names, class_instantiations, generic_class_names);
        var stdout_buf: [4096]u8 = undefined;
        var stdout_writer = std.Io.File.stdout().writer(io, &stdout_buf);
        try stdout_writer.interface.writeAll("--- sahiplik analizi ---\n");
        try ownership.dumpReport(&stdout_writer.interface, report);
        try stdout_writer.interface.writeAll("--- AST ---\n");
        try ast_dump.dumpModule(&stdout_writer.interface, module);
        try stdout_writer.interface.flush();
    }

    // Faz T.3: `-g` VERİLDİYSE `path_arg` `dbgfile` olarak gömülür — bkz.
    // codegen.zig'in modül üstü notu (TEK dosya, stdlib-merge yanlış-atıf
    // sınırlaması bilinçli olarak KABUL EDİLDİ).
    const debug_source_path: ?[]const u8 = if (debug_info) path_arg else null;

    const library_mode = emit != .exe;
    // UR-002: `--host-abi` — `@export` işlevlerinin C ABI sarmalayıcıları (yalnız masaüstü LLVM kütüphane çıktısı).
    var host_abi_opts: ?codegen.HostAbiOpts = null;
    const host_module_name = g_module_name orelse moduleNameFromPath(path_arg);
    if (g_host_abi) {
        if (emit == .exe or emit == .host_obj) {
            printErr("--host-abi requires --emit-obj, --emit-static-lib or --emit-shared-lib\n", .{});
            return error.BuildFailed;
        }
        if (hosted_info != null and !hosted_info.?.isDesktop()) {
            printErr("--host-abi supports desktop targets only\n", .{});
            return error.BuildFailed;
        }
        try validateHostModuleName(host_module_name);
        // 4.9b: Nox kod üreteci dışa aktarımları Nox denetleyicisinin durumundan kendisi toplar; Zig listesi yalnız Zig kod üreteci için (aşağıda tembel).
        if (nox_checked_flat == null) host_abi_opts = try collectHostExports(a, user_module, &analysis.state, host_module_name);
    }
    const llvm_triple: []const u8 = if (hosted_info) |ht| (if (ht.llvmOnly() or (release and ht.isDesktop())) ht.llvmTriple() else "") else "";
    var emit_opts: frontend.EmitOptions = .{ .debug_source_path = debug_source_path, .library_mode = library_mode, .lib_split = emit == .host_obj or g_host_abi, .host_abi = host_abi_opts, .llvm_triple = llvm_triple };
    // Aşama 4 (K3): `--codegen nox` — Nox kod üreteci tam modül IR'ı üretirse o kullanılır; kapsam dışı bir yapıda modül BÜTÜNÜYLE Zig codegen'e açık notla düşer.
    var nox_ir: ?[]const u8 = null;
    if (comptime build_options.nightly) {
        if (g_codegen_nox) {
            if (nox_checked_flat) |flat| {
                const cg_bridge = @import("selfhost_cg_bridge.zig");
                const glue = @import("selfhost_glue.zig");
                const nrt: glue.Runtime = @as(*glue.Runtime, @ptrCast(@alignCast(g_nightly_rt.?))).*;
                var nox_opts = emit_opts;
                // Kod üreteci darboğaz planı (karar b): `NOX_CG_PARITY=1` Nox'a özgü iyileştirmeleri kapatır (`cli_diff` sha256 kapısı).
                nox_opts.nox_parity = std.c.getenv("NOX_CG_PARITY") != null;
                if (g_host_abi) {
                    nox_opts.host_abi = .{ .module_name = host_module_name, .exports = &.{} };
                    nox_opts.host_user_stmts = user_module.body.len;
                }
                switch (try cg_bridge.emit(a, nrt, flat, .module, nox_opts)) {
                    .ir => |t| nox_ir = t,
                    .unsupported => |why| printErr("note: --codegen nox: this program uses a construct the Nox code generator does not cover yet ({s}); falling back to the Zig code generator\n", .{why}),
                }
            } else {
                printErr("note: --codegen nox: the Nox type checker did not check this program; falling back to the Zig code generator\n", .{});
            }
        }
    }
    // Zig kod üreteci + `--host-abi` + Nox denetleyicisi: köprü işlev imzalarını taşımadığından dışa aktarımlar Nox öncesi modülün Zig analiziyle toplanır.
    if (nox_ir == null and g_host_abi and host_abi_opts == null) {
        var z_an = frontend.analyze(a, pre_nox_module, fe_cfg, .{}) catch |e| switch (e) {
            error.BuildFailed => return error.BuildFailed,
            else => return e,
        };
        host_abi_opts = try collectHostExports(a, user_module, &z_an.state, host_module_name);
        emit_opts.host_abi = host_abi_opts;
    }
    const ir = if (nox_ir) |t| t else (frontend.emit(a, module, &analysis, fe_cfg, emit_opts, .{}) catch |e| switch (e) {
        error.BuildFailed => return error.BuildFailed,
        else => return e,
    });

    const stem = output_override orelse stemOf(path_arg);
    if (emit == .host_obj) {
        const base = stripOneExt(stem);
        const ll_path = try std.fmt.allocPrint(a, "{s}.ll", .{base});
        try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = ll_path, .data = ir });
        const obj_path = try std.fmt.allocPrint(a, "{s}.o", .{base});
        // R2-A.1 (v2.2.54): `NOX_FRAME_POINTERS=1` ile çerçeve işaretçileri korunur (profilleyici çağıran zincirleri için; yalnızca ölçüm — varsayılan kod üretimi DEĞİŞMEZ).
        // R2-H (v2.2.58): `NOX_CLANG_EXTRA` (boşlukla ayrılmış ek clang bayrakları, ör. `-O3` / `-mllvm -inline-threshold=400`) YALNIZCA ölçüm/deney içindir; varsayılan davranış değişmez.
        var argv_list: std.ArrayListUnmanaged([]const u8) = .empty;
        try argv_list.appendSlice(a, &.{ "clang", "-c", "-O2" });
        if (std.c.getenv("NOX_FRAME_POINTERS") != null) try argv_list.append(a, "-fno-omit-frame-pointer");
        if (std.c.getenv("NOX_CLANG_EXTRA")) |extra| {
            var it = std.mem.tokenizeScalar(u8, std.mem.span(extra), ' ');
            while (it.next()) |tok| try argv_list.append(a, tok);
        }
        try argv_list.appendSlice(a, &.{ "-Wno-override-module", "-fPIC", "-o", obj_path, ll_path });
        try runTool(gpa, io, argv_list.items);
        return obj_path;
    }
    // Faz LL.6 (bkz. nox-teknik-spesifikasyon.md §3.71): MinGW'in `cc`si,
    // `-o` AÇIKÇA verilmiş olsa BİLE, PE (Windows) çıktı dosyasına HER ZAMAN
    // `.exe` uzantısı EKLER (`stem` zaten `.exe` İLE BİTMİYORSA) — `noxc`
    // BUNU BİLMEZSE, diskteki GERÇEK dosya `stem.exe` iken `noxc run`ın
    // ÇALIŞTIRMAYA ÇALIŞTIĞI yol UZANTISIZ `stem` OLURDU (bulunamaz hatası).
    const bin_path = if (builtin.os.tag == .windows and !std.mem.endsWith(u8, stem, ".exe"))
        try std.fmt.allocPrint(a, "{s}.exe", .{stem})
    else
        stem;

    // Faz R.3/LL.6/FFI.3/F.0.1 (bkz. YUKARIDAKİ `computeLinkerVisibilityArgs`in
    // belge notu): `.qbe` VE `.llvm` yollarının İKİSİ de AYNI, genel dead-
    // stripping bayrağına İHTİYAÇ DUYAR — TEK yerde hesaplanır.
    const linker_visibility_args = computeLinkerVisibilityArgs();
    const extern_root = externProjectRoot(io, a, path_arg);

    // Faz LLVM.5 (bkz. plan dosyası "`noxc build --release` için deneysel
    // bir LLVM backend'i"): `--release` İKEN `.ssa`/`qbe`/`cc` boru hattı
    // YERİNE TEK bir `.ll`/`clang -O2` çağrısı — geleneksel `opt|llc|cc`
    // boru hattı DEĞİL (bilinçli, bkz. plan). Kapsam BİLİNÇLİ olarak dar
    // (SADECE macOS/arm64, bkz. planın "Kapsam DIŞI" bölümü) — Windows'un
    // MinGW-özel bağlama argümanları (`swap_asm_path`/`-lntdll` vb.) bu
    // yola EKLENMEDİ.
    if (release) {
        if (hosted_info) |ht| {
            if (ht.isMobile()) {
                return linkMobile(gpa, io, a, stem, ir, ht, emit, output_override, resource_dirs);
            }
            if (ht.wasm) return linkWasm(gpa, io, a, stem, ir, ht, output_override, resource_dirs, module, extern_root);
        }
        if (emit != .exe) return linkDesktopLib(gpa, io, a, stem, ir, if (hosted_info) |ht| (if (ht.isDesktop()) ht else null) else null, emit, output_override, resource_dirs, module, extern_root);
        const ll_path = try std.fmt.allocPrint(a, "{s}.ll", .{stem});
        // ThreadSanitizer: clang yalnız `sanitize_thread` özniteliği taşıyan işlevleri araçlar; `.ll` girdisinde öznitelik her işlev başlığına eklenir.
        const ir_out: []const u8 = if (g_tsan) try std.mem.replaceOwned(u8, a, ir, ") nounwind {", ") nounwind sanitize_thread {") else ir;
        try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = ll_path, .data = ir_out });

        // v2.0.177 / 7.2b (v2.2.213): masaüstü `--target`: macOS ana makinede macOS hedefi sistem `clang -target <üçlü>` ile (SDK hazır); diğer çapraz hedefler
        // `clang -c -target` + paketteki bağlama girdileriyle `lld` (`crossLink`, `lib/sysroot/<varyant>`). Zig gerekmez.
        const cross: ?qbe_target.HostedTargetInfo = if (hosted_info) |ht| (if (ht.isDesktop()) ht else null) else null;
        const target_win = if (cross) |ht| ht.is_windows else builtin.os.tag == .windows;
        const cross_mac = if (cross) |ht| std.mem.endsWith(u8, ht.zig_triple, "macos") else false;
        if (cross) |ht| if (!(cross_mac and builtin.os.tag == .macos)) {
            var cextra: std.ArrayListUnmanaged([]const u8) = .empty;
            if (std.c.getenv("NOX_CLANG_EXTRA")) |extra| {
                var it = std.mem.tokenizeScalar(u8, std.mem.span(extra), ' ');
                while (it.next()) |tok| try cextra.append(a, tok);
            }
            const obj_path = try std.fmt.allocPrint(a, "{s}.o", .{stem});
            try crossCompile(gpa, io, a, try crossClangArgs(a, ht, null), cextra.items, obj_path, ll_path);
            const rt_path = try std.fmt.allocPrint(a, "{s}/lib/{s}.o", .{ resource_dirs.install_root, ht.runtime_object_name });
            try verifyRuntimeStamp(io, a, rt_path);
            var inputs: std.ArrayListUnmanaged([]const u8) = .empty;
            try inputs.appendSlice(a, &.{ obj_path, rt_path });
            if (target_win) try inputs.append(a, try std.fmt.allocPrint(a, "{s}/lib/swap_asm-{s}.o", .{ resource_dirs.install_root, ht.runtime_object_name }));
            var lextra: std.ArrayListUnmanaged([]const u8) = .empty;
            if (!target_win and !cross_mac) try lextra.append(a, "--strip-debug");
            try appendExternLinkArgs(io, a, &lextra, module, extern_root, try clibsArchivePath(a, resource_dirs, cross));
            try crossLink(gpa, io, a, resource_dirs.install_root, ht.runtime_object_name, "exe", bin_path, inputs.items, lextra.items);
            return bin_path;
        };
        var clang_argv: std.ArrayListUnmanaged([]const u8) = .empty;
        try clang_argv.appendSlice(a, &.{ "clang", "-O2", "-Wno-override-module" });
        if (g_tsan) try clang_argv.appendSlice(a, &.{ "-fsanitize=thread", "-g" });
        if (cross) |ht| try clang_argv.appendSlice(a, &.{ "-target", ht.llvmTriple() }) else if (builtin.os.tag == .windows) try clang_argv.appendSlice(a, &.{ "-target", "x86_64-w64-windows-gnu" });
        // v2.2.188: `NOX_CLANG_EXTRA` (yalnız ölçüm/geliştirme; `--selfhost-obj` yoluyla aynı) masaüstü LLVM yolunda da uygulanır — ör. mutant turları `-O0` ile
        // derler (`noxc-nox` derlemesinin ~%70'i `clang -O2`). Ortam değişkeni yoksa davranış değişmez.
        if (std.c.getenv("NOX_CLANG_EXTRA")) |extra| {
            var it = std.mem.tokenizeScalar(u8, std.mem.span(extra), ' ');
            while (it.next()) |tok| try clang_argv.append(a, tok);
        }
        // Bağlayıcı görünürlük bayrağı HEDEFİN biçimine göre seçilir (ana makineninki değil): PE/ELF `--gc-sections`, Mach-O `-dead_strip`.
        if (cross) |ht| {
            try clang_argv.append(a, if (ht.is_windows) "-Wl,--gc-sections" else if (std.mem.endsWith(u8, ht.zig_triple, "macos")) "-Wl,-dead_strip" else "-Wl,--gc-sections");
            if (ht.is_windows) try clang_argv.append(a, "-Wl,--stack,8388608"); // v2.2.226: Linux/macOS ile aynı 8 MiB ana yığın (bkz. computeLinkerVisibilityArgs)
        } else try clang_argv.appendSlice(a, linker_visibility_args);
        // 2.2 aşama 9: LLVM yolu yalnızca `-g` OLMADAN çalışır (`resolveRelease`); çalışma zamanı nesnesinin Zig DWARF'ı (ELF'te ~14 MB) ve PE hata ayıklama bilgisi çıktıya girmesin.
        // macOS bağlayıcısı DWARF'ı zaten kopyalamaz.
        if (target_win or !(if (cross) |ht| std.mem.endsWith(u8, ht.zig_triple, "macos") else builtin.os.tag == .macos)) try clang_argv.append(a, "-Wl,--strip-debug");
        const rt_path: []const u8 = if (cross) |ht| try std.fmt.allocPrint(a, "{s}/lib/{s}.o", .{ resource_dirs.install_root, ht.runtime_object_name }) else resource_dirs.noxrt_path;
        try verifyRuntimeStamp(io, a, rt_path);
        try clang_argv.appendSlice(a, &.{ "-o", bin_path, ll_path, rt_path });
        // Windows'ta fiber bağlam değişimi assembly'si `noxrt.o`nun dışında ayrı kurulur (QBE yolundaki ile aynı).
        if (target_win) {
            const swap_path: []const u8 = if (cross) |ht| try std.fmt.allocPrint(a, "{s}/lib/swap_asm-{s}.o", .{ resource_dirs.install_root, ht.runtime_object_name }) else resource_dirs.swap_asm_path;
            try clang_argv.append(a, swap_path);
        }
        try clang_argv.append(a, "-lm");
        if (target_win) try clang_argv.appendSlice(a, &.{ "-lntdll", "-lws2_32", "-lcrypt32" });
        try appendExternLinkArgs(io, a, &clang_argv, module, extern_root, try clibsArchivePath(a, resource_dirs, cross));
        if (cross) |ht| try appendMacCompilerRt(io, a, &clang_argv, resource_dirs.install_root, ht.runtime_object_name);

        const clang_result = std.process.run(gpa, io, .{ .argv = clang_argv.items }) catch |err| {
            if (err == error.FileNotFound) {
                printErr("clang not found: the LLVM backend needs 'clang' on PATH (for example: brew install llvm); alternative: --backend qbe\n", .{});
                return error.BuildFailed;
            }
            return err;
        };
        defer gpa.free(clang_result.stdout);
        defer gpa.free(clang_result.stderr);
        if (clang_result.term != .exited or clang_result.term.exited != 0) {
            printErr("clang failed:\n{s}\n", .{clang_result.stderr});
            return error.BuildFailed;
        }
        return bin_path;
    }

    const ssa_path = try std.fmt.allocPrint(a, "{s}.ssa", .{stem});
    const asm_path = try std.fmt.allocPrint(a, "{s}.s", .{stem});

    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = ssa_path, .data = ir });

    // v2.0 madde 8 (bkz. nox-teknik-spesifikasyon.md §3.196): kamuya açık
    // `--target <isim>` — `profile`e göre YORUMLANIR: `.freestanding`
    // İKEN `nameForArch`in çıplak mimari adları (x86_64/aarch64/riscv64),
    // `.hosted` İKEN `hostedTargetInfo`nin platform isimleri (macos-arm64/
    // linux-x64/linux-arm64/linux-riscv64/windows-x64) — İKİ sözlük ASLA ÇAKIŞMAZ, bu
    // YÜZDEN YANLIŞ profil İçİn bir isim vermek DOĞAL olarak (AYRI bir
    // uyuşmazlık kontrolüne GEREK KALMADAN) "bilinmeyen hedef" hatasına
    // düşer. Eski, dâhilî `NOX_FREESTANDING_KERNEL_ARCH` TAMAMEN SİLİNDİ —
    // `--target`/`--emit-asm` YERİNİ ALDI.
    const hosted_target: ?qbe_target.HostedTargetInfo = if (profile == .hosted and target != null)
        (qbe_target.hostedTargetInfo(target.?) orelse {
            printErr("--target: unknown hosted target '{s}' (valid values: macos-arm64, macos-x64, linux-x64, linux-arm64, linux-riscv64, windows-x64, wasm32-wasi, wasm32-freestanding, wasm32-wasi-asyncify, wasm32-freestanding-asyncify, wasm32-wasi-threads, wasm32-freestanding-threads, ios-arm64, ios-simulator-arm64, android-arm64, android-x64)\n", .{target.?});
            return error.BuildFailed;
        })
    else
        null;

    const qbe_arch_name: []const u8 = if (hosted_target) |ht|
        ht.qbe_target
    else if (profile == .freestanding and target != null)
        (qbe_target.nameForArch(target.?) orelse {
            printErr("--target: unknown freestanding architecture '{s}' (valid values: x86_64, aarch64, riscv64)\n", .{target.?});
            return error.BuildFailed;
        })
    else
        qbe_target.name(profile == .freestanding);

    // v2.0 madde 8: `runtime/async_rt/fiber.zig`nin mimari kapısı riscv64
    // İçİn HİÇBİR context-switch İMPLEMENTASYONU TAŞIMIYOR (bkz. plan
    // dosyasının araştırma notu) — `noxrt-freestanding-riscv64.o` BUGÜN
    // İNŞA EDİLEMEZ, bu YÜZDEN GERÇEK bir link denemesi (yani `--emit-asm`
    // OLMADAN) AÇIK bir hatayla reddedilir. `--emit-asm` İLE (SADECE ham
    // `.s`, linksiz) YİNE de çalışır.
    if (profile == .freestanding and target != null and std.mem.eql(u8, target.?, "riscv64") and !emit_asm) {
        printErr("--target riscv64: there is no freestanding runtime yet (no boot chain) - hosted riscv64 is 'noxc build --target linux-riscv64'; freestanding can only emit a raw .s file with --emit-asm\n", .{});
        return error.BuildFailed;
    }

    const qbe_result = try std.process.run(gpa, io, .{
        .argv = &.{ "qbe", "-t", qbe_arch_name, "-o", asm_path, ssa_path },
    });
    defer gpa.free(qbe_result.stdout);
    defer gpa.free(qbe_result.stderr);
    if (qbe_result.term != .exited or qbe_result.term.exited != 0) {
        printErr("qbe failed:\n{s}\n", .{qbe_result.stderr});
        return error.BuildFailed;
    }

    // v2.1.151 (TODO 1.11): QBE'nin riscv64 çıktısı adresleri mutlak `lui %hi(sym)` + `addi %lo(sym)` ile kurar (R_RISCV_HI20: yalnızca ilk 2 GiB). QEMU `virt` RAM'i 0x80000000'dadır;
    // çıplak çekirdek için çiftleri PC-göreli `lla sym`e (auipc+addi, ±2 GiB) çeviririz. Hosted riscv64 (Linux) etkilenmez.
    if (profile == .freestanding and target != null and std.mem.eql(u8, target.?, "riscv64")) try rewriteRiscvAbsToPcrel(io, a, asm_path);

    // `-g`: QBE değişken yönergesi bilmez. Fonksiyon gövdesinin en üstündeki
    // skaler yereller tek bir `alloc` yuvasında durur; adları hedefe uygun
    // `.debug_str` bölümüne yazılır. macOS `ld` bu bölümü bağlı ikiliden
    // düşürmeye devam eder (bkz. docs/tools/debugging.md).
    if (debug_info) try appendScalarLocalNames(io, a, asm_path, qbe_arch_name, user_module);

    // v2.0 madde 8: `--emit-asm` — `qbe -t ...` çalıştırıldıktan HEMEN
    // SONRA linkleme TAMAMEN ATLANIR, ham `.s` yolu döner (eski `kernel_
    // arch != null`in "return asm_path" davranışının BİREBİR AYNISI, AMA
    // ARTIK profile-nötr, AÇIKÇA adlandırılmış BAĞIMSIZ bir bayrak).
    if (emit_asm) {
        return asm_path;
    }

    // Faz R.3+F.1 / 7.2c: `--profile freestanding` bağlayıcısı host `cc` değil `ld.lld`dir (macOS'un `ld`si ELF işleyemez): `.s` → `clang -c -target
    // <arch>-unknown-none-elf`, bağlama paketteki tarifle (`lib/sysroot/freestanding-<arch>`). `linker_visibility_args`/`-lm` bilinçli olarak atlanır.
    if (profile == .freestanding) {
        // v2.0 madde 8: `target` VARSA (`--target x86_64`/`aarch64`) SABİT
        // hedefli `noxrt-freestanding-generic-{arch}.o`ya (bkz. build.zig'in
        // `addFreestandingRuntimeChain`ı) bağlanır — YOKSA (VARSAYILAN,
        // SIFIR davranış değişikliği) `builtin.cpu.arch`in HOST-arch'lı
        // `resource_dirs.noxrt_freestanding_path`ine.
        const freestanding_arch_name: []const u8 = target orelse @tagName(builtin.cpu.arch);
        const freestanding_runtime_path: []const u8 = if (target != null)
            try std.fmt.allocPrint(a, "{s}/lib/noxrt-freestanding-generic-{s}.o", .{ resource_dirs.install_root, freestanding_arch_name })
        else
            resource_dirs.noxrt_freestanding_path;
        try verifyRuntimeStamp(io, a, freestanding_runtime_path);
        // 7.2c (v2.2.213): `.s` → `clang -c -target <arch>-unknown-none-elf`, bağlama `ld.lld` (paketteki tarif `lib/sysroot/freestanding-<arch>`); Zig gerekmez.
        const fobj = try std.fmt.allocPrint(a, "{s}.o", .{stripOneExt(asm_path)});
        try crossCompile(gpa, io, a, try crossClangArgs(a, null, freestanding_arch_name), &.{}, fobj, asm_path);
        var fextra: std.ArrayListUnmanaged([]const u8) = .empty;
        try appendExternLinkArgs(io, a, &fextra, module, extern_root, null);
        try crossLink(gpa, io, a, resource_dirs.install_root, try std.fmt.allocPrint(a, "freestanding-{s}", .{freestanding_arch_name}), "exe", bin_path, &.{ fobj, freestanding_runtime_path }, fextra.items);
        return bin_path;
    }

    // v2.0 madde 8 / 7.2b: `hosted_target` VARSA (`--target linux-x64`/vb.)
    // `clang -c -target` + `lld` İLE ÇAPRAZ-derlenmiş linkleme; YOKSA
    // (VARSAYILAN, SIFIR davranış değişikliği) host `cc` + `resource_
    // dirs.noxrt_path`. `-lntdll`/`-lws2_32`/`-lcrypt32`/`swap_asm`
    // eklemeleri `builtin.os.tag == .windows` (HOST) YERİNE `target_is_
    // windows` (HEDEFİN OS'u) KOŞULUYLA yapılır.
    const target_is_windows = if (hosted_target) |ht| ht.is_windows else builtin.os.tag == .windows;
    // Faz Q.3: runtime nesne dosyasının yolu artık `resource_dirs.noxrt_path`
    // (bkz. `project.resolveResourceDirs`) — `noxc`nin KENDİ çalıştırılabilir
    // dosya konumuna göre çözülür, CWD'ye (proje köküne) BAĞIMLI DEĞİLDİR.
    //
    // Faz R.3/FFI.3/F.0.1 (bkz. `computeLinkerVisibilityArgs`in belge
    // notu): Faz F.0.1'DEN İTİBAREN `runtime/`de dlsym-tabanlı bir sembol
    // arama KALMADI (`nox_register_dispatch_table` statik linklemeyle
    // çözülüyor) — bu YÜZDEN ARTIK blanket `-rdynamic`nin YOL AÇTIĞI dead-
    // stripping sorununu ÇÖZMEK İçİn ÖZEL bir "5 sembolü dinamik tabloya
    // koy" işlemine GEREK YOK, SADECE genel dead-stripping bayrağı yeterli.
    // Faz LL.6 (bkz. nox-teknik-spesifikasyon.md §3.71): MinGW'in `cc`si
    // `-rdynamic`yi TANIMAZ (`cc: error: unrecognized command-line option
    // '-rdynamic'` — GERÇEK Windows CI'de doğrulandı) — PE bağlayıcısının
    // "TÜM genel sembolleri dışa aç" karşılığı `-Wl,--export-all-symbols`dir
    // (`linker_visibility_args`, YUKARIDA — LLVM yoluyla PAYLAŞILDI).
    var cc_argv: std.ArrayListUnmanaged([]const u8) = .empty;
    const runtime_object_path: []const u8 = if (hosted_target) |ht|
        try std.fmt.allocPrint(a, "{s}/lib/{s}.o", .{ resource_dirs.install_root, ht.runtime_object_name })
    else
        resource_dirs.noxrt_path;
    try verifyRuntimeStamp(io, a, runtime_object_path);
    // 7.2b (v2.2.213): çapraz QBE hedefi — `.s` → `clang -c -target`, bağlama paketteki tarifle `lld` (macOS ana makinede macOS hedefi: `cc -target`).
    if (hosted_target) |ht| if (!(std.mem.endsWith(u8, ht.zig_triple, "macos") and builtin.os.tag == .macos)) {
        const qobj = try std.fmt.allocPrint(a, "{s}.o", .{stripOneExt(asm_path)});
        try crossCompile(gpa, io, a, try crossClangArgs(a, ht, null), &.{}, qobj, asm_path);
        var qin: std.ArrayListUnmanaged([]const u8) = .empty;
        try qin.appendSlice(a, &.{ qobj, runtime_object_path });
        if (target_is_windows) try qin.append(a, try std.fmt.allocPrint(a, "{s}/lib/swap_asm-{s}.o", .{ resource_dirs.install_root, ht.runtime_object_name }));
        var qextra: std.ArrayListUnmanaged([]const u8) = .empty;
        if (!debug_info and !target_is_windows and !std.mem.endsWith(u8, ht.zig_triple, "macos")) try qextra.append(a, "--strip-debug");
        try appendExternLinkArgs(io, a, &qextra, module, extern_root, try clibsArchivePath(a, resource_dirs, hosted_target));
        try crossLink(gpa, io, a, resource_dirs.install_root, ht.runtime_object_name, "exe", bin_path, qin.items, qextra.items);
        return bin_path;
    };
    if (hosted_target) |ht| {
        try cc_argv.appendSlice(a, &.{ "cc", "-target", ht.llvmTriple() });
    } else {
        // 7.2a: Windows'ta MinGW hedefli `clang` (LLVM-MinGW) varsa o, yoksa MinGW `cc`; Unix'te `cc`.
        try cc_argv.append(a, if (builtin.os.tag == .windows and ccDriver(gpa, io) == .clang) "clang" else "cc");
    }
    // Hedefe göre görünürlük/ölü kod bayrağı (çapraz derlemede ANA MAKİNENİN değil hedefin biçimi) ve `-g` yoksa çalışma zamanı DWARF'ının çıktıya girmemesi (2.2 aşama 9).
    const qbe_macos = if (hosted_target) |ht| std.mem.endsWith(u8, ht.zig_triple, "macos") else builtin.os.tag == .macos;
    if (hosted_target) |_| try cc_argv.append(a, if (qbe_macos) "-Wl,-dead_strip" else "-Wl,--gc-sections") else try cc_argv.appendSlice(a, linker_visibility_args);
    if (!debug_info and !qbe_macos) try cc_argv.append(a, "-Wl,--strip-debug");
    try cc_argv.appendSlice(a, &.{ "-o", bin_path, asm_path, runtime_object_path });
    // Faz LL.6 (bkz. nox-teknik-spesifikasyon.md §3.71): Windows'ta fiber
    // bağlam değişimi assembly'si `noxrt.o`nun DIŞINDA, AYRI kurulur (bkz.
    // `ResourceDirs.swap_asm_path`ın belge notu) — bu YÜZDEN NİHAİ bağlamaya
    // AYRI bir girdi olarak eklenmesi GEREKİR.
    if (target_is_windows) {
        const swap_asm_path: []const u8 = if (hosted_target) |ht|
            try std.fmt.allocPrint(a, "{s}/lib/swap_asm-{s}.o", .{ resource_dirs.install_root, ht.runtime_object_name })
        else
            resource_dirs.swap_asm_path;
        try cc_argv.append(a, swap_asm_path);
    }
    try cc_argv.append(a, "-lm");
    // Faz LL.6 (bkz. nox-teknik-spesifikasyon.md §3.71): Zig'in KENDİ std
    // kütüphanesi (Windows dosya/iş parçacığı/zamanlayıcı ilkelleri İçin
    // `ntdll.dll`nin `Nt*`/`Rtl*`/`Ldr*` sembollerini, `std.http.Client`in
    // TLS sertifika DOĞRULAMASI İçin `crypt32.dll`nin `Cert*` sembollerini,
    // `runtime/async_rt/io.zig`nin `WinSock`u İSE `ws2_32.dll`nin
    // `WSAGetLastError`/`accept`/... sembollerini KULLANIR) MinGW'in
    // VARSAYILAN bağlama kütüphaneleri ARASINDA DEĞİLDİR — AÇIKÇA
    // eklenmesi GEREKİR (GERÇEK Windows CI'de `undefined reference to
    // 'WSAGetLastError'`/`'NtCreateFile'`/`'CertOpenSystemStoreW'`/... İLE
    // doğrulandı).
    if (target_is_windows) try cc_argv.appendSlice(a, &.{ "-lntdll", "-lws2_32", "-lcrypt32" });
    try appendExternLinkArgs(io, a, &cc_argv, module, extern_root, try clibsArchivePath(a, resource_dirs, hosted_target));
    if (hosted_target) |ht| try appendMacCompilerRt(io, a, &cc_argv, resource_dirs.install_root, ht.runtime_object_name);

    const cc_result = try std.process.run(gpa, io, .{
        .argv = cc_argv.items,
    });
    defer gpa.free(cc_result.stdout);
    defer gpa.free(cc_result.stderr);
    if (cc_result.term != .exited or cc_result.term.exited != 0) {
        printErr("cc failed:\n{s}\n", .{cc_result.stderr});
        // Stok QBE 1.3'ün `amd64_win` arka ucu geçersiz bir `movsd %r10, ...` üretir (upstream hatası); Nox'un release arşivleriyle gelen `bin/qbe` yamalıdır.
        if (target_is_windows and std.mem.indexOf(u8, cc_result.stderr, "invalid operand for instruction") != null) {
            printErr("hint: this is the upstream QBE 1.3 amd64_win bug. Use the qbe bundled with Nox releases (noxc upgrade) or build the patched one with scripts/build_qbe.sh\n", .{});
        }
        return error.BuildFailed;
    }

    return bin_path;
}

fn stemOf(path: []const u8) []const u8 {
    if (std.mem.endsWith(u8, path, ".nox")) return path[0 .. path.len - 4];
    return path;
}

/// Modüldeki her `extern def ... from "X"` için son `cc` bağlama komutuna
/// bir argüman ekler (bkz. nox-teknik-spesifikasyon.md §3.20, "Sözdizimi"):
/// `X` bir dosya yolu GÖRÜNÜYORSA (`/` içeriyor ya da `.o`/`.a` ile
/// bitiyorsa) DOĞRUDAN eklenir (Zig'le `zig build-obj` ile üretilmiş bir
/// `.o` DAHİL — ayrı bir "Zig FFI'si" yok, aynı yol); aksi halde bir SİSTEM
/// kütüphanesi ADI sayılıp `-l<ad>` olarak eklenir. Aynı `from_lib` birden
/// çok `extern def`de kullanılmışsa yalnızca BİR KEZ eklenir. **Düzeltme
/// (stdlib fazı §D.1.5):** `"zig-out/lib/noxrt.o"` `seen`e ÖNCEDEN eklenir
/// (çağıran ZATEN runtime nesne dosyasını — Faz Q.3'ten beri `resource_dirs.
/// noxrt_path`, ÇÖZÜLMÜŞ MUTLAK yol — koşulsuz argv'ye ekliyor, bkz. üstteki
/// çağrı sitesi) — `noxrt.o`nun İÇİNDEKİ bir sembole `extern def ... from
/// "zig-out/lib/noxrt.o" with_rt` İLE başvuran stdlib dosyaları (ör. `stdlib/
/// nox/http.nox`) İÇİN bu dosyayı `cc`ye İKİNCİ KEZ GEÇMEMEK için — macOS'un
/// `ld64`sü AYNI `.o` dosyası İKİ KEZ geçildiğinde "duplicate symbol" hatası
/// verir. **ÖNEMLİ:** `seen`e eklenen `"zig-out/lib/noxrt.o"` LİTERALİ,
/// runtime'ın GERÇEK (çözülmüş) yolu DEĞİL, stdlib yazarlarının KENDİ
/// `extern def`lerinde KULLANDIKLARI SABİT KURAL/SENTİNEL'dir (bkz. stdlib/
/// nox/*.nox — HEPSİ bu TAM literal dizgeyi `from_lib` olarak yazar) — bu
/// yüzden gerçek `noxrt_path` ne olursa olsun (sistem geneli bir kurulumda
/// CWD-göreli DEĞİL, mutlak bir yol) eşleşme DOĞRU çalışır.
/// v2.0.178 (Faz 11.9): `extern def ... from "yol"` göreli bir YOLsa ve dosya çalışma dizininde YOKSA, derlenen kaynağın proje kökünde (`nox.json`un bulunduğu dizin) aranır; bulunursa
/// clang'e MUTLAK yolla verilir. Çalışma dizininde varsa o kazanır (bugünkü davranış), mutlak yol olduğu gibi kalır, proje kökünün ÜSTÜNE çıkılmaz (rastgele bir üst dizindeki dosya
/// sessizce bağlanmasın; `extern def` zaten çıplak native kod yetkisidir, AGENTS §9.5) ve `nox.json` yoksa hiçbir şey değişmez. Kütüphane adları (`-lsqlite3`) bu işleme girmez.
fn resolveExternPath(io: std.Io, a: std.mem.Allocator, from_lib: []const u8, project_root: ?[]const u8) []const u8 {
    if (std.fs.path.isAbsolute(from_lib)) return from_lib;
    if (std.Io.Dir.cwd().access(io, from_lib, .{})) |_| return from_lib else |_| {}
    const root = project_root orelse return from_lib;
    const candidate = std.fs.path.join(a, &.{ root, from_lib }) catch return from_lib;
    if (std.Io.Dir.accessAbsolute(io, candidate, .{})) |_| return candidate else |_| {}
    return from_lib;
}

/// Derlenen kaynağın proje kökü (`nox.json`un bulunduğu dizin); manifest yoksa `null`.
fn externProjectRoot(io: std.Io, a: std.mem.Allocator, path_arg: []const u8) ?[]const u8 {
    const abs = if (std.fs.path.isAbsolute(path_arg)) path_arg else blk: {
        const cwd_abs = std.process.currentPathAlloc(io, a) catch return null;
        break :blk std.fs.path.resolve(a, &.{ cwd_abs, path_arg }) catch return null;
    };
    const dir = std.fs.path.dirname(abs) orelse return null;
    return project.findProjectRoot(a, io, dir) catch null;
}

/// 2.2 aşama 8: gömülü C kütüphaneleri arşivinin (`noxclibs-<hedef>.a`) yolu. Programın modülleri `from "zig-out/lib/noxclibs.a"` bildiren `extern def`ler içeriyorsa
/// (`nox.lz4`, `nox.xxhash`, `nox.yyjson`, `nox.zstd.compress`...) `appendExternLinkArgs` onu bağlar; arşiv `noxrt.o`dan ayrı ve isteğe bağlıdır (Windows dahil tüm hosted masaüstü hedeflerde).
/// Yerel hedefte `<install>/lib/noxclibs.a`, çapraz hedefte `<install>/lib/noxclibs-<hedef>.a` (`noxrt-<hedef>`in karşılığı).
fn clibsArchivePath(a: std.mem.Allocator, resource_dirs: project.ResourceDirs, hosted: ?qbe_target.HostedTargetInfo) !?[]const u8 {
    if (hosted) |ht| {
        const prefix = "noxrt-";
        if (!std.mem.startsWith(u8, ht.runtime_object_name, prefix)) return null;
        return try std.fmt.allocPrint(a, "{s}/lib/noxclibs-{s}.a", .{ resource_dirs.install_root, ht.runtime_object_name[prefix.len..] });
    }
    return try std.fmt.allocPrint(a, "{s}/lib/noxclibs.a", .{resource_dirs.install_root});
}

const clibs_extern_from = "zig-out/lib/noxclibs.a";

fn appendExternLinkArgs(io: std.Io, allocator: std.mem.Allocator, argv: *std.ArrayListUnmanaged([]const u8), module: ast.Module, project_root: ?[]const u8, clibs_path: ?[]const u8) !void {
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    try seen.put(allocator, "zig-out/lib/noxrt.o", {});
    for (module.body) |stmt| {
        if (stmt.kind != .extern_def) continue;
        const from_lib = stmt.kind.extern_def.from_lib;
        if (seen.contains(from_lib)) continue;
        try seen.put(allocator, from_lib, {});
        if (std.mem.eql(u8, from_lib, clibs_extern_from)) {
            const cp = clibs_path orelse {
                printErr("this target has no embedded C libraries (needed by nox.lz4, nox.xxhash, nox.yyjson, nox.zstd.compress): they are available for macOS, Linux and Windows desktop targets\n", .{});
                return error.BuildFailed;
            };
            if (std.Io.Dir.accessAbsolute(io, cp, .{})) |_| {} else |_| {
                printErr("the embedded C library archive '{s}' is missing; build it with: zig build\n", .{cp});
                return error.BuildFailed;
            }
            try argv.append(allocator, cp);
            continue;
        }

        const looks_like_path = std.mem.indexOfScalar(u8, from_lib, '/') != null or
            std.mem.endsWith(u8, from_lib, ".o") or
            std.mem.endsWith(u8, from_lib, ".a");
        if (looks_like_path) {
            try argv.append(allocator, resolveExternPath(io, allocator, from_lib, project_root));
        } else {
            // Windows (MinGW/UCRT): C kütüphanesi sürücü tarafından zaten bağlanır ve `libc.a` YOKTUR — `from "c"` için `-lc`
            // eklemek bağlamayı "unable to find library -lc" ile düşürür (çapraz bağlama yolu `crossLink` bunu zaten süzer).
            if (builtin.os.tag == .windows and std.mem.eql(u8, from_lib, "c")) continue;
            try argv.append(allocator, try std.fmt.allocPrint(allocator, "-l{s}", .{from_lib}));
        }
    }
}

// ---- `noxc sign` (ADR-011): nox.lock imzalama ---------------------------------------------------------------------------------------

/// `--key <ad|yol>` verilmediyse `keys/` altındaki TEK `.key` dosyasını kullanır; birden çoksa ya da hiç yoksa net bir hatayla çıkar.
fn loadSigningSeed(io: std.Io, a: std.mem.Allocator, keys_dir: []const u8, key_arg: ?[]const u8) ![32]u8 {
    var seed: [32]u8 = undefined;
    if (key_arg) |k| {
        const path = if (std.mem.indexOfScalar(u8, k, '/') != null) k else try std.fmt.allocPrint(a, "{s}/{s}.key", .{ keys_dir, k });
        try readHexFile(io, a, path, &seed);
        return seed;
    }
    var found: ?[]const u8 = null;
    var count: usize = 0;
    if (std.Io.Dir.cwd().openDir(io, keys_dir, .{ .iterate = true })) |kd| {
        var kdir = kd;
        defer kdir.close(io);
        var it = kdir.iterate();
        while (try it.next(io)) |e| {
            if (e.kind == .file and std.mem.endsWith(u8, e.name, ".key")) {
                count += 1;
                found = try std.fmt.allocPrint(a, "{s}/{s}", .{ keys_dir, e.name });
            }
        }
    } else |_| {}
    if (count != 1) {
        printErr("sign: {s}; pass --key <name> (create one with `noxc sign keygen <name>`)\n", .{if (count == 0) "no signing key found" else "several signing keys found"});
        std.process.exit(1);
    }
    try readHexFile(io, a, found.?, &seed);
    return seed;
}

fn readHexFile(io: std.Io, a: std.mem.Allocator, path: []const u8, out: []u8) !void {
    const text = std.Io.Dir.cwd().readFileAlloc(io, path, a, .limited(4096)) catch {
        printErr("noxc sign: cannot read {s}\n", .{path});
        std.process.exit(1);
    };
    const trimmed = std.mem.trim(u8, text, " \r\n\t");
    _ = std.fmt.hexToBytes(out, trimmed) catch {
        printErr("noxc sign: {s} is not valid hex of the expected length\n", .{path});
        std.process.exit(1);
    };
    if (trimmed.len != out.len * 2) {
        printErr("noxc sign: {s} is not valid hex of the expected length\n", .{path});
        std.process.exit(1);
    }
}

/// `noxc sbom [dir] [-o dosya]`: CycloneDX 1.5 SBOM'u (stdout ya da dosya) — bkz. `compiler/pkg/sbom.zig`.
fn cmdSbom(io: std.Io, a: std.mem.Allocator, args: []const []const u8, nox_home: []const u8) !void {
    var dir: []const u8 = ".";
    var out_path: ?[]const u8 = null;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], "-o") and i + 1 < args.len) {
            i += 1;
            out_path = args[i];
        } else if (std.mem.startsWith(u8, args[i], "-")) {
            printErr("usage: noxc sbom [dir] [-o file]   write a CycloneDX 1.5 SBOM of nox.json + nox.lock (deterministic)\n", .{});
            std.process.exit(1);
        } else dir = args[i];
    }
    const cwd_abs = try std.process.currentPathAlloc(io, a);
    const abs_dir = if (std.fs.path.isAbsolute(dir)) try a.dupe(u8, dir) else try std.fs.path.resolve(a, &.{ cwd_abs, dir });
    const text = try sbom.generate(a, io, nox_home, abs_dir, build_options.version);
    if (out_path) |op| {
        try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = op, .data = text });
        printErr("wrote {s}\n", .{op});
    } else {
        var stdout_buf: [4096]u8 = undefined;
        var stdout_writer = std.Io.File.stdout().writer(io, &stdout_buf);
        try stdout_writer.interface.writeAll(text);
        try stdout_writer.interface.flush();
    }
}

fn cmdSign(io: std.Io, a: std.mem.Allocator, args: []const []const u8, nox_home: []const u8, registry_policy: registry.RegistryPolicy, fetch_policy: fetch.FetchPolicy) !void {
    const usage =
        "usage: noxc sign keygen <name>                create an Ed25519 key pair in $NOX_HOME/keys\n" ++
        "       noxc sign lock [--key <name|file>] [dir]  sign dir/nox.lock -> dir/nox.lock.sig\n" ++
        "       noxc sign trust <pubkey-file>          trust a publisher key (verification then accepts it)\n" ++
        "       noxc sign revoke <fingerprint>         never trust that key again\n" ++
        "       noxc sign verify [dir]                 verify dir/nox.lock.sig offline (exit 0 only when valid)\n" ++
        "       noxc sign register [--key <name>] [--label <text>]   bind a public key to your registry account (needs `noxc login`)\n" ++
        "       noxc sign check [dir] [--require]      verify each locked dependency against its registry attestation (exit 1 with --require unless every one is signed)\n";
    if (args.len == 0) {
        std.debug.print("{s}", .{usage});
        std.process.exit(1);
    }
    const cwd = std.Io.Dir.cwd();
    const keys_dir = try std.fmt.allocPrint(a, "{s}/keys", .{nox_home});
    const trusted_dir = try std.fmt.allocPrint(a, "{s}/trusted", .{nox_home});
    const revoked_path = try std.fmt.allocPrint(a, "{s}/revoked.txt", .{nox_home});
    const sub = args[0];

    if (std.mem.eql(u8, sub, "keygen")) {
        if (args.len < 2) {
            std.debug.print("{s}", .{usage});
            std.process.exit(1);
        }
        const name = args[1];
        for (name) |c| if (!(std.ascii.isAlphanumeric(c) or c == '-' or c == '_')) {
            printErr("noxc sign keygen: the name may only contain letters, digits, '-' and '_'\n", .{});
            std.process.exit(1);
        };
        try cwd.createDirPath(io, keys_dir);
        const key_path = try std.fmt.allocPrint(a, "{s}/{s}.key", .{ keys_dir, name });
        const pub_path = try std.fmt.allocPrint(a, "{s}/{s}.pub", .{ keys_dir, name });
        if (cwd.access(io, key_path, .{})) |_| {
            printErr("noxc sign keygen: {s} already exists (it is never overwritten)\n", .{key_path});
            std.process.exit(1);
        } else |_| {}
        var seed: [32]u8 = undefined;
        try io.randomSecure(&seed);
        const kp = try signing.publicKeyOf(seed);
        const seed_hex = std.fmt.bytesToHex(seed, .lower);
        const pub_hex = std.fmt.bytesToHex(kp.public_key.toBytes(), .lower);
        try cwd.writeFile(io, .{ .sub_path = key_path, .data = &seed_hex, .flags = .{ .permissions = if (builtin.os.tag == .windows) .default_file else .fromMode(0o600) } });
        try cwd.writeFile(io, .{ .sub_path = pub_path, .data = &pub_hex });
        std.debug.print("key: {s}\npublic key: {s}\nfingerprint: {s}\nKeep the .key file secret; share the .pub file with consumers.\n", .{ key_path, pub_path, signing.fingerprint(kp.public_key.toBytes()) });
        return;
    }

    if (std.mem.eql(u8, sub, "lock")) {
        var key_arg: ?[]const u8 = null;
        var dir: []const u8 = ".";
        var i: usize = 1;
        while (i < args.len) : (i += 1) {
            if (std.mem.eql(u8, args[i], "--key") and i + 1 < args.len) {
                key_arg = args[i + 1];
                i += 1;
            } else dir = args[i];
        }
        const key_path = if (key_arg) |k| (if (std.mem.indexOfScalar(u8, k, '/') != null) k else try std.fmt.allocPrint(a, "{s}/{s}.key", .{ keys_dir, k })) else {
            printErr("noxc sign lock: pass --key <name|file> (create one with 'noxc sign keygen <name>')\n", .{});
            std.process.exit(1);
        };
        var seed: [32]u8 = undefined;
        try readHexFile(io, a, key_path, &seed);
        const lock_path = try std.fmt.allocPrint(a, "{s}/nox.lock", .{dir});
        const lock_bytes = cwd.readFileAlloc(io, lock_path, a, .limited(4 * 1024 * 1024)) catch {
            printErr("noxc sign lock: cannot read {s} (run 'noxc fetch' first)\n", .{lock_path});
            std.process.exit(1);
        };
        const sig_text = try signing.signLock(a, seed, lock_bytes);
        const sig_path = try std.fmt.allocPrint(a, "{s}/nox.lock.sig", .{dir});
        try cwd.writeFile(io, .{ .sub_path = sig_path, .data = sig_text });
        std.debug.print("signed {s} -> {s}\n", .{ lock_path, sig_path });
        return;
    }

    if (std.mem.eql(u8, sub, "register")) {
        var key_arg: ?[]const u8 = null;
        var label: []const u8 = "";
        var ai: usize = 1;
        while (ai < args.len) : (ai += 1) {
            if (std.mem.eql(u8, args[ai], "--key") and ai + 1 < args.len) {
                ai += 1;
                key_arg = args[ai];
            } else if (std.mem.eql(u8, args[ai], "--label") and ai + 1 < args.len) {
                ai += 1;
                label = args[ai];
            }
        }
        const seed = try loadSigningSeed(io, a, keys_dir, key_arg);
        const kp = try signing.publicKeyOf(seed);
        const pub_hex = std.fmt.bytesToHex(kp.public_key.toBytes(), .lower);
        const saved = credentials.load(a, io, nox_home) catch &[_]credentials.Entry{};
        const cred = credentials.find(saved, registry_policy.publish_api_base) orelse {
            printErr("sign register: you are not logged in to {s}: run 'noxc login' first\n", .{registry_policy.publish_api_base});
            std.process.exit(1);
        };
        const ack = attest.registerKey(a, io, registry_policy.publish_api_base, cred.token, &pub_hex, label, fetch_policy.allow_insecure_transport) catch |e| {
            printErr("sign register: could not reach the registry ({t})\n", .{e});
            std.process.exit(1);
        };
        if (!ack.ok) {
            printErr("sign register: rejected: {s}\n", .{ack.@"error"});
            std.process.exit(1);
        }
        printOk("key {s} {s} for @{s}\n", .{ ack.fingerprint, if (std.mem.eql(u8, ack.status, "exists")) "was already registered" else "registered", cred.login });
        return;
    }

    if (std.mem.eql(u8, sub, "check")) {
        var dir: []const u8 = ".";
        var require = false;
        for (args[1..]) |arg| {
            if (std.mem.eql(u8, arg, "--require")) require = true else dir = arg;
        }
        const lock = project.loadLockfile(a, io, dir) catch {
            printErr("sign check: cannot read {s}/nox.lock\n", .{dir});
            std.process.exit(1);
        };
        var trusted_fps: std.ArrayListUnmanaged([]const u8) = .empty;
        if (cwd.openDir(io, trusted_dir, .{ .iterate = true })) |td| {
            var tdir = td;
            defer tdir.close(io);
            var it = tdir.iterate();
            while (try it.next(io)) |e| {
                if (e.kind == .file and std.mem.endsWith(u8, e.name, ".pub") and e.name.len == 36) try trusted_fps.append(a, try a.dupe(u8, e.name[0..32]));
            }
        } else |_| {}
        var bad = false;
        var unsigned_count: usize = 0;
        for (lock.packages) |p| {
            const remote = attest.fetchRemote(a, io, registry_policy.publish_api_base, p.alias, fetch_policy.allow_insecure_transport) catch &[_]attest.Remote{};
            const verdict = attest.judge(remote, p.repo, p.resolved, trusted_fps.items);
            const label = switch (verdict.status) {
                .signed_trusted => "signed (trusted key)",
                .signed => "signed (key not trusted locally: run `noxc sign trust`)",
                .unsigned => "UNSIGNED (no attestation)",
                .mismatch => "MISMATCH (attestations exist, but not for this commit)",
                .bad_signature => "BAD SIGNATURE",
                .key_revoked => "KEY REVOKED",
            };
            std.debug.print("{s}  {s}@{s}  {s}{s}{s}\n", .{ p.alias, p.repo, p.resolved[0..@min(p.resolved.len, 12)], label, if (verdict.publisher.len > 0) "  by @" else "", verdict.publisher });
            switch (verdict.status) {
                .signed_trusted, .signed => {},
                .unsigned => unsigned_count += 1,
                else => bad = true,
            }
        }
        if (bad or (require and unsigned_count > 0)) std.process.exit(1);
        return;
    }

    if (std.mem.eql(u8, sub, "trust")) {
        if (args.len < 2) {
            std.debug.print("{s}", .{usage});
            std.process.exit(1);
        }
        var pub_bytes: [32]u8 = undefined;
        try readHexFile(io, a, args[1], &pub_bytes);
        const fp = signing.fingerprint(pub_bytes);
        try cwd.createDirPath(io, trusted_dir);
        const dest = try std.fmt.allocPrint(a, "{s}/{s}.pub", .{ trusted_dir, fp });
        const hex = std.fmt.bytesToHex(pub_bytes, .lower);
        try cwd.writeFile(io, .{ .sub_path = dest, .data = &hex });
        std.debug.print("trusted key {s}\n", .{fp});
        return;
    }

    if (std.mem.eql(u8, sub, "revoke")) {
        if (args.len < 2 or args[1].len != 32) {
            printErr("noxc sign revoke: pass the 32-character fingerprint\n", .{});
            std.process.exit(1);
        }
        const existing = cwd.readFileAlloc(io, revoked_path, a, .limited(1024 * 1024)) catch "";
        const updated = try std.fmt.allocPrint(a, "{s}{s}\n", .{ existing, args[1] });
        try cwd.createDirPath(io, nox_home);
        try cwd.writeFile(io, .{ .sub_path = revoked_path, .data = updated });
        std.debug.print("revoked {s}\n", .{args[1]});
        return;
    }

    if (std.mem.eql(u8, sub, "verify")) {
        const dir: []const u8 = if (args.len > 1) args[1] else ".";
        const lock_path = try std.fmt.allocPrint(a, "{s}/nox.lock", .{dir});
        const sig_path = try std.fmt.allocPrint(a, "{s}/nox.lock.sig", .{dir});
        const lock_bytes = cwd.readFileAlloc(io, lock_path, a, .limited(4 * 1024 * 1024)) catch {
            printErr("noxc sign verify: cannot read {s}\n", .{lock_path});
            std.process.exit(1);
        };
        const sig_text = cwd.readFileAlloc(io, sig_path, a, .limited(4096)) catch {
            printErr("noxc sign verify: {s} is missing (the lock file is not signed)\n", .{sig_path});
            std.process.exit(1);
        };
        var trusted: std.ArrayListUnmanaged(signing.Trusted) = .empty;
        if (cwd.openDir(io, trusted_dir, .{ .iterate = true })) |td_const| {
            var td = td_const;
            defer td.close(io);
            var it = td.iterate();
            while (try it.next(io)) |entry| {
                if (!std.mem.endsWith(u8, entry.name, ".pub")) continue;
                const path = try std.fmt.allocPrint(a, "{s}/{s}", .{ trusted_dir, entry.name });
                var kb: [32]u8 = undefined;
                try readHexFile(io, a, path, &kb);
                try trusted.append(a, .{ .fingerprint = signing.fingerprint(kb), .key = kb });
            }
        } else |_| {}
        var revoked: std.ArrayListUnmanaged([]const u8) = .empty;
        const revoked_text = cwd.readFileAlloc(io, revoked_path, a, .limited(1024 * 1024)) catch "";
        var lines = std.mem.splitScalar(u8, revoked_text, '\n');
        while (lines.next()) |l| if (l.len > 0) try revoked.append(a, l);
        const verdict = signing.verifyLock(sig_text, lock_bytes, trusted.items, revoked.items);
        switch (verdict) {
            .ok => std.debug.print("ok: {s} is signed by a trusted key\n", .{lock_path}),
            .malformed => {
                printErr("noxc sign verify: {s} is malformed\n", .{sig_path});
                std.process.exit(1);
            },
            .revoked => {
                printErr("noxc sign verify: the signing key has been revoked\n", .{});
                std.process.exit(1);
            },
            .untrusted_signer => {
                printErr("noxc sign verify: the signer is not trusted (use 'noxc sign trust <pubkey-file>' after checking the fingerprint with the publisher)\n", .{});
                std.process.exit(1);
            },
            .bad_signature => {
                printErr("noxc sign verify: the signature does not match nox.lock (the file changed after signing, or the key is wrong)\n", .{});
                std.process.exit(1);
            },
        }
        return;
    }

    std.debug.print("{s}", .{usage});
    std.process.exit(1);
}

/// `lui R, %hi(S)` + hemen ardından `addi R, R, %lo(S)` çiftlerini `lla R, S`ye çevirir (bkz. çağıran yer). Çevrilmeyen satırlar aynen geçer.
fn rewriteRiscvAbsToPcrel(io: std.Io, a: std.mem.Allocator, asm_path: []const u8) !void {
    const text = try std.Io.Dir.cwd().readFileAlloc(io, asm_path, a, .limited(256 * 1024 * 1024));
    var out: std.ArrayListUnmanaged(u8) = .empty;
    var it = std.mem.splitScalar(u8, text, '\n');
    var pending: ?[]const u8 = null; // bekleyen `lui` satırı
    while (it.next()) |line| {
        if (pending) |lui_line| {
            pending = null;
            if (riscvPair(lui_line, line)) |pair| {
                try out.print(a, "\tlla {s}, {s}\n", .{ pair.reg, pair.sym });
                continue;
            }
            try out.appendSlice(a, lui_line);
            try out.append(a, '\n');
        }
        if (std.mem.startsWith(u8, line, "\tlui ") and std.mem.indexOf(u8, line, "%hi(") != null) {
            pending = line;
            continue;
        }
        try out.appendSlice(a, line);
        if (it.peek() != null) try out.append(a, '\n');
    }
    if (pending) |lui_line| try out.appendSlice(a, lui_line);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = asm_path, .data = out.items });
}

const RiscvPair = struct { reg: []const u8, sym: []const u8 };

fn riscvPair(lui_line: []const u8, addi_line: []const u8) ?RiscvPair {
    // "\tlui a0, %hi(sym)" / "\taddi a0, a0, %lo(sym)"
    if (!std.mem.startsWith(u8, lui_line, "\tlui ") or !std.mem.startsWith(u8, addi_line, "\taddi ")) return null;
    const lui_rest = lui_line["\tlui ".len..];
    const comma = std.mem.indexOf(u8, lui_rest, ", %hi(") orelse return null;
    const reg = lui_rest[0..comma];
    const sym_start = comma + ", %hi(".len;
    const close = std.mem.lastIndexOfScalar(u8, lui_rest, ')') orelse return null;
    if (close < sym_start) return null;
    const sym = lui_rest[sym_start..close];
    var expect: [256]u8 = undefined;
    const want = std.fmt.bufPrint(&expect, "\taddi {s}, {s}, %lo({s})", .{ reg, reg, sym }) catch return null;
    if (!std.mem.eql(u8, std.mem.trimEnd(u8, addi_line, " \r"), want)) return null;
    return .{ .reg = reg, .sym = sym };
}

test "riscv64: lui %hi + addi %lo çifti lla olur, çiftsizler dokunulmaz" {
    try std.testing.expect(riscvPair("\tlui a0, %hi(foo)", "\taddi a0, a0, %lo(foo)") != null);
    const p = riscvPair("\tlui t1, %hi(.Lstr.7)", "\taddi t1, t1, %lo(.Lstr.7)").?;
    try std.testing.expectEqualStrings("t1", p.reg);
    try std.testing.expectEqualStrings(".Lstr.7", p.sym);
    try std.testing.expect(riscvPair("\tlui a0, %hi(foo)", "\taddi a1, a1, %lo(foo)") == null);
    try std.testing.expect(riscvPair("\tlui a0, %hi(foo)", "\taddi a0, a0, %lo(bar)") == null);
    try std.testing.expect(riscvPair("\tlui a0, 5", "\taddi a0, a0, 1") == null);
}
