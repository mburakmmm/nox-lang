//! `import nox.http` gibi bir deyimin çözümlenmesi — stdlib fazı §A (bkz.
//! nox-teknik-spesifikasyon.md). Nox'ta HENÜZ ayrı derleme birimi/nesne
//! dosyası bağlama YOK (AGENTS.md'nin "tek derleme birimi" whole-program
//! modeliyle TUTARLI) — bunun yerine, `import` edilen HER stdlib `.nox`
//! dosyası (kendi `import`larını da ÖZYİNELEMELİ olarak çözerek) ayrıştırılıp
//! kullanıcının modülüyle AYNI `ast.Module`a BİRLEŞTİRİLİR.
//!
//! **Ad çakışması önleme (mangling):** stdlib modülünün KENDİ üst-düzey
//! `func_def`/`class_def` adları (yalnızca bunlar — metodlar/parametreler
//! DEĞİL), noktalı içe aktarma yoluyla nitelikli erişimde kullanılacak
//! sembol adına (`nox.http.get` → `nox_http_get`) YENİDEN ADLANDIRILIR —
//! hem TANIM sitesinde hem stdlib dosyasının KENDİ İÇİNDEKİ tüm başvuru
//! sitelerinde (çağrılar, tip ifadeleri — `self: ClassName` DAHİL). Bu,
//! kullanıcının kendi (aynı kısa adlı) bir fonksiyon/sınıf tanımlamasıyla
//! ÇAKIŞMAYI önler (`self.functions`/`self.classes` tek, düz bir ad alanı
//! kullandığından). Çağrı SİTELERİNİN (`nox.http.get(...)`) mangled isme
//! çözümlenmesi BURADA DEĞİL, `checker.zig`'in `tryResolveQualifiedCall`ında
//! yapılır (bkz. onun belge notu) — bu dosya yalnızca stdlib dosyasının
//! KENDİ gövdesini, kendi (kısa) adlarına göre tutarlı kılar.
//!
//! `extern def` YENİDEN ADLANDIRILMAZ (bilinçli): bir `extern def`in adı
//! GERÇEK bir C ABI sembolüne bağlanır (bkz. checker.zig'in `registerExternFunc`
//! belge notu) — mangling bunu bağlantı zamanında ÇÖZÜLEMEZ hale getirirdi.
//! stdlib yazarları extern def'leri ZATEN çakışmasız (ör. `nox_http_shim_get`
//! gibi önekli) adlandırmalıdır — bu bir dil garantisi değil, bir kural.

const std = @import("std");
const builtin = @import("builtin");
const lexer = @import("lexer/lexer.zig");
const syntax_report = @import("syntax_report.zig");
const report_sink = @import("report_sink.zig");
const parser = @import("parser/parser.zig");
const ast = @import("parser/ast.zig");
const project = @import("project.zig");

/// Kaynak dosyalara erişim ve tanılama yazımı. Varsayılan: `io` üzerinden gerçek dosya sistemi + stderr (`noxc`, LSP). Gömülü kullanımda (tarayıcıdaki WASM ön yüzü, spec §3.353) çağıran
/// bellek içi bir dosya tablosu (`exists_fn`/`read_fn`) ve kendi `Sink`ini verir; `io` orada kullanılmaz (`std.Io.failing`).
pub const LoadEnv = struct {
    io: std.Io,
    ctx: ?*anyopaque = null,
    exists_fn: ?*const fn (ctx: ?*anyopaque, path: []const u8) bool = null,
    read_fn: ?*const fn (ctx: ?*anyopaque, a: std.mem.Allocator, path: []const u8) error{ FileNotFound, OutOfMemory }![]u8 = null,
    sink: report_sink.Sink = report_sink.stderr,

    fn exists(self: LoadEnv, path: []const u8) bool {
        if (self.exists_fn) |f| return f(self.ctx, path);
        if (comptime builtin.os.tag == .freestanding) return false;
        if (std.Io.Dir.accessAbsolute(self.io, path, .{})) |_| return true else |_| return false;
    }

    fn read(self: LoadEnv, a: std.mem.Allocator, path: []const u8) ![]u8 {
        if (self.read_fn) |f| return f(self.ctx, a, path);
        if (comptime builtin.os.tag == .freestanding) return error.FileNotFound;
        return std.Io.Dir.cwd().readFileAlloc(self.io, path, a, .limited(1024 * 1024));
    }
};

pub const LoadError = error{ ModuleNotFound, UnknownImportAlias, SyntaxError } || lexer.LexError || parser.ParseError || std.Io.Dir.ReadFileAllocError;

/// `user_module`ün (KENDİSİ hiç değiştirilmez/yeniden adlandırılmaz) `import`
/// deyimlerini (özyinelemeli olarak) çözer; sonuç, çözülen TÜM stdlib
/// bildirimlerinin (yeniden adlandırılmış) `user_module.body`den ÖNCE
/// eklendiği YENİ bir `ast.Module`dır.
///
/// **Stdlib fazı §E:** `stdlib/nox/core.nox` (ör. `ValueError`) HİÇBİR
/// `import` deyimi GEREKMEDEN, HER modüle KOŞULSUZ olarak (MANGLE EDİLMEDEN
/// — `print`/`len` gibi çekirdek yerleşiklerle AYNI "her yerde hazır"
/// statüsü) önce eklenir. Bu yüzden, önceki sürümün AKSİNE, `extra` ARTIK
/// HİÇBİR `import` yokken bile BOŞ DEĞİLDİR — bu fonksiyon eskisi gibi
/// `user_module`ü DEĞİŞTİRMEDEN döndürmez, HER ZAMAN en az `core.nox`u
/// içeren YENİ bir modül döner.
pub fn resolveImports(a: std.mem.Allocator, io: std.Io, user_module: ast.Module) LoadError!ast.Module {
    return resolveImportsImpl(a, .{ .io = io }, user_module, null, "stdlib", null);
}

/// Faz Q.3 (bkz. docs/uretim-hazirlik-analizi.md, main.zig'in
/// `resolveResourceDirs`e bağlanması): `resolveImports`in stdlib KÖK
/// DİZİNİ parametreli hali — `noxc`nin KENDİSİ (`main.zig`) `project.
/// resolveResourceDirs`in çözdüğü MUTLAK `stdlib_dir`i geçirir (proje
/// kökünden/CWD'den BAĞIMSIZ çalışabilmek için, ör. sistem geneli bir
/// kurulumdan). `resolveImports`ın KENDİSİ (İMZASI ASLA DEĞİŞTİRİLMEYEN,
/// bkz. modül üstü not — golden testler CWD'si HER ZAMAN proje kökü
/// olduğundan sabit `"stdlib"` göreli kökünü kullanmaya DEVAM eder)
/// DEĞİŞMEDEN bu fonksiyonun `stdlib_root = "stdlib"` özel durumudur.
pub fn resolveImportsFrom(a: std.mem.Allocator, io: std.Io, user_module: ast.Module, stdlib_root: []const u8) LoadError!ast.Module {
    return resolveImportsImpl(a, .{ .io = io }, user_module, null, stdlib_root, null);
}

/// Faz O §P.6 (bkz. plan dosyası "Faz O" bölümü, nox-teknik-spesifikasyon.md
/// §3.6): `resolveImports`in EK (imzası ASLA DEĞİŞTİRİLMEYEN, bkz. modül
/// üstü not) bir GENİŞLEMESİ — `alias_roots` (bir üçüncü-taraf `requires[]`
/// alias'ının KENDİ ÇÖZÜLMÜŞ önbellek dizinine eşlenmesi, main.zig'in
/// `resolveImportsForBuild`i TARAFINDAN `nox.json` bulunduğunda inşa edilir)
/// VERİLDİĞİNDE, `import somepkg.util` gibi bir deyimin İLK segmenti
/// (`"somepkg"`) `"nox"` OLMAYIP `alias_roots`ta eşleşiyorsa, dosya
/// `<stdlib_root>/{yol}.nox` YERİNE `<alias_roots["somepkg"]>/{kalan-yol}.nox`dan
/// okunur — GERİ KALAN HER ŞEY (özyineleme, mangling, `core.nox` önceliği)
/// `resolveImports` İLE BİREBİR AYNI kalır. İlk segment `"nox"` DEĞİLSE VE
/// `alias_roots`ta da YOKSA `error.UnknownImportAlias` döner (`resolveImports`ın
/// KENDİSİ hiçbir zaman bu hatayı üretmez — `alias_roots == null` olduğunda
/// HER ZAMAN eski `error.ModuleNotFound` yoluna düşülür, bkz. `loadImportsRecursive`).
/// **`stdlib_root` (Faz Q.3'te eklendi):** `resolveImportsFrom` İLE AYNI
/// gerekçeyle — `noxc`nin KENDİ çözülmüş stdlib dizinini geçirmesi için.
/// Faz U.1'in `alias_roots`ından SONRA eklenen ÜÇÜNCÜ (isteğe bağlı) çözümleme
/// katmanı: `project_root` (main.zig'in `resolveImportsForBuild`ı TARAFINDAN
/// `nox.json` bulunduğunda geçirilen, MUTLAK proje kökü) VERİLDİĞİNDE, İLK
/// segmenti `"nox"` OLMAYAN VE HİÇBİR `alias_roots` GİRDİSİYLE eşleşmeyen bir
/// import, `<project_root>/{yol}.nox`da ARANIR — bu, KULLANICININ KENDİ
/// projesini `requires[]`e HİÇ İHTİYAÇ DUYMADAN birden çok dosyaya
/// bölebilmesini sağlar (`import helpers` → `<proje kökü>/helpers.nox`,
/// `import utils.strings` → `<proje kökü>/utils/strings.nox`). Öncelik SIRASI
/// BİLİNÇLİDİR: `"nox"` (stdlib, HER ZAMAN rezerve) → `requires[]` alias'ı
/// (AÇIKÇA `nox.json`da BİLDİRİLMİŞ, "açık örtükten iyidir") → proje-içi
/// dosya (ÖRTÜK, yalnızca YUKARIDAKİ İKİSİ eşleşmezse denenir). `alias_roots
/// == null` OLAN (`resolveImports`/`resolveImportsFrom`, İMZALARI DONDURULMUŞ)
/// çağrılarda bu katman HİÇ DEVREYE GİRMEZ (manifestsiz kullanım TEK dosyalı
/// KALIR — proje-içi çoklu-dosya importu bir `nox.json` GEREKTİRİR, Cargo/
/// Go modüllerinin AYNI ön koşuluyla TUTARLI).
pub fn resolveProjectImports(
    a: std.mem.Allocator,
    io: std.Io,
    user_module: ast.Module,
    alias_roots: std.StringHashMapUnmanaged([]const u8),
    stdlib_root: []const u8,
    project_root: ?[]const u8,
) LoadError!ast.Module {
    return resolveImportsImpl(a, .{ .io = io }, user_module, &alias_roots, stdlib_root, project_root);
}

/// Gömülü kullanım için: kaynaklar `env`den (bellek içi tablo + `Sink`) okunur, proje/alias çözümü yoktur (yalnızca `nox.*` stdlib ve verilen sanal dosyalar).
pub fn resolveImportsWithEnv(a: std.mem.Allocator, env: LoadEnv, user_module: ast.Module, stdlib_root: []const u8) LoadError!ast.Module {
    return resolveImportsImpl(a, env, user_module, null, stdlib_root, null);
}

fn resolveImportsImpl(
    a: std.mem.Allocator,
    env: LoadEnv,
    user_module: ast.Module,
    alias_roots: ?*const std.StringHashMapUnmanaged([]const u8),
    stdlib_root: []const u8,
    project_root: ?[]const u8,
) LoadError!ast.Module {
    var loaded: std.StringHashMapUnmanaged(void) = .empty;
    var extra: std.ArrayListUnmanaged(ast.Stmt) = .empty;
    var module_exports: std.ArrayListUnmanaged(ast.ModuleExports) = .empty;

    const core_path = try std.fmt.allocPrint(a, "{s}/nox/core.nox", .{stdlib_root});
    const core_source = try env.read(a, core_path);
    const core_tokens = try lexer.tokenize(a, core_source);
    const core_module = try parser.parseModule(a, core_tokens);
    try extra.appendSlice(a, core_module.body);

    // 2.2 limitasyon turu (Chronos NXL-007): proje kendi `nox.json` adıyla da içe aktarma yapabilir (`from chronos.time import X`); aynı kaynak bir bağımlılık olarak yüklendiğinde de çalışır.
    // Böylece paket hem kendi kaynak dizininde hem tüketicide AYNI içe aktarma biçimini kullanır. Manifest yoksa/geçersizse eski davranış.
    var own_name: ?[]const u8 = null;
    if (alias_roots != null and project_root != null and comptime builtin.os.tag != .freestanding) {
        if (project.loadManifest(a, env.io, project_root.?)) |m| {
            if (m.name.len > 0) own_name = m.name;
        } else |_| {}
    }
    var vars_reg: VarRegistry = .empty;
    var aliased: std.StringHashMapUnmanaged(void) = .empty;
    var pkg_canon: PkgCanon = .empty;
    try loadImportsRecursive(a, env, user_module.body, &loaded, &vars_reg, &aliased, &extra, &module_exports, alias_roots, stdlib_root, project_root, own_name, own_name, if (own_name != null) project_root else null, &pkg_canon, null);

    const combined = try a.alloc(ast.Stmt, extra.items.len + user_module.body.len);
    @memcpy(combined[0..extra.items.len], extra.items);
    @memcpy(combined[extra.items.len..], user_module.body);
    // Gerçek span sistemi (bkz. plan dosyası "Gerçek span sistemi +
    // yapılandırılmış tanılamalar", Bulgu #2 — DOĞRULANMIŞ, GERÇEK bir
    // hata): bu fonksiyon HER GERÇEK derlemede (boş `import` listesiyle
    // BİLE — `core.nox` KOŞULSUZ birleştirilir) çalışan TEK choke point'tir
    // (`noxc build`/`noxc check` VE `noxlsp`nin `resolveImportsFrom`
    // ÇAĞRISI, HEPSİ buraya YÖNLENİR). `user_module.expr_spans`i BURADA
    // TAŞIMAMAK, TÜM argüman span verisini SESSİZCE SIFIRLARDI — yalnızca
    // `Stmt` DİZİSİ (üst-düzey pointer'lar) FİZİKSEL olarak `@memcpy` İLE
    // taşınır, İÇ İÇE `[]Stmt`/`Call.args`/boxed `*Expr` alanları DEĞER
    // OLARAK (pointer/len) kopyalanır — bu YÜZDEN `expr_spans`teki anahtarlar
    // (`@intFromPtr(&arg)`) BU birleştirmeden SONRA da GEÇERLİ kalır,
    // yeter ki haritanın KENDİSİ de birlikte TAŞINSIN.
    return .{ .body = combined, .expr_spans = user_module.expr_spans, .exports = try module_exports.toOwnedSlice(a) };
}

/// Windows NT nesne adı `/` kabul etmez (`OBJECT_NAME_INVALID` paniği).
/// Aday yollar burada ters eğik çizgiye çevrilir; diğer sistemlerde aynı dilim döner.
fn toNativePath(a: std.mem.Allocator, path: []const u8) ![]const u8 {
    if (builtin.os.tag != .windows) return path;
    const out = try a.dupe(u8, path);
    for (out) |*c| {
        if (c.* == '/') c.* = '\\';
    }
    return out;
}

/// `loadImportsRecursive`in dosya yolu seçimi, birleştirmeden AYRI.
/// LSP çapraz-dosya gezinmesi bunu kullanır: span'ler hedef dosyanın
/// KENDİ kaynağına aittir. `alias_roots == null` iken yalnızca stdlib
/// denenir; dolu (boş harita DAHİL) iken proje kökü de denenir.
pub fn resolveImportFilePath(
    a: std.mem.Allocator,
    io: std.Io,
    segments: []const []const u8,
    alias_roots: ?*const std.StringHashMapUnmanaged([]const u8),
    stdlib_root: []const u8,
    project_root: ?[]const u8,
) LoadError![]const u8 {
    if (segments.len == 0) return error.ModuleNotFound;
    const env: LoadEnv = .{ .io = io };
    const is_nox_stdlib = std.mem.eql(u8, segments[0], "nox");
    if (alias_roots) |roots| {
        if (!is_nox_stdlib) {
            if (roots.get(segments[0])) |root| {
                const rest = try joinWith(a, segments[1..], '/');
                return toNativePath(a, try std.fmt.allocPrint(a, "{s}/{s}.nox", .{ root, rest }));
            }
            if (project_root) |proot| {
                const rel_path = try joinWith(a, segments, '/');
                const candidate = try toNativePath(a, try std.fmt.allocPrint(a, "{s}/{s}.nox", .{ proot, rel_path }));
                if (env.exists(candidate)) return candidate;
            }
            return error.UnknownImportAlias;
        }
    }
    const rel_path = try joinWith(a, segments, '/');
    const path = try toNativePath(a, try std.fmt.allocPrint(a, "{s}/{s}.nox", .{ stdlib_root, rel_path }));
    if (!env.exists(path)) return error.ModuleNotFound;
    return path;
}

/// Faz NN.3 (bkz. proje belleği "nyx v2 limitasyon listesi doğrulaması",
/// limitasyon #5): `current_own_name`/`current_own_root` — ŞU AN gövdesi
/// işlenmekte olan paketin KENDİ `nox.json`ından okunan `name` alanı VE bu
/// paketin kök dizini (varsa). Bir paketin KENDİ İÇ `import X.Y` deyimleri
/// ÖNCEDEN her zaman TÜKETİCİNİN `alias_roots`ına (`nox.json`daki
/// `requires[].alias`) karşı çözülüyordu — yani paket YALNIZCA tüketici
/// TESADÜFEN aynı alias'ı seçerse doğru çalışıyordu (nyx İçin bu, `alias:
/// "nyx"` ZORUNLULUĞU anlamına geliyordu). Bu ikili, `segments[0]`in
/// `alias_roots`a bakılmadan ÖNCE bu paketin KENDİ adına eşit olup
/// OLMADIĞINI kontrol etmek İçin kullanılır — eşleşirse KENDİ kökü
/// KULLANILIR (tüketicinin alias'ı NE OLURSA olsun). `null`/`null` üst-düzey
/// kullanıcı modülü İçin (VE `nox.json`ı olmayan/geçersiz olan paketler İçin).
/// Üst-düzey `__all__: list[str] = [<dize literalleri>]` bildirimini `ModuleExports`a çevirir; başka her deyim (ve literal olmayan `__all__`) için `null`.
fn extractExportList(a: std.mem.Allocator, s: ast.Stmt, segments: []const []const u8) std.mem.Allocator.Error!?ast.ModuleExports {
    const vd = switch (s.kind) {
        .var_decl => |v| v,
        else => return null,
    };
    if (!std.mem.eql(u8, vd.name, "__all__")) return null;
    const items = switch (vd.value) {
        .list_lit => |l| l,
        else => return null,
    };
    var names: std.ArrayListUnmanaged([]const u8) = .empty;
    for (items) |it| switch (it) {
        .string_lit => |str| try names.append(a, str),
        else => return null,
    };
    return .{ .module = try joinWith(a, segments, '.'), .names = try names.toOwnedSlice(a) };
}

/// Modül-düzeyi değişken kayıt defteri (dogfood D2.3): anahtar `"mod.yolu\x00AD"`, değer değişkenin (yeniden adlandırılmış) tip ifadesi. `from M import VAR` için yerel takma değişken üretiminde kullanılır.
const VarRegistry = std.StringHashMapUnmanaged(ast.TypeExpr);

/// v2.2.114 (Chronos NXL-007, noxPY UR-016.1): bağımlılık takma adı -> kanonik paket adı (bağımlılığın `nox.json` `name`i; "" = kanonikleştirme yok).
const PkgCanon = std.StringHashMapUnmanaged([]const u8);

/// Tüketicinin `alias` takma adıyla eklediği bağımlılık kendini `nox.json` `name`iyle (N ≠ alias) içe aktarıyorsa aynı dosya iki modül kimliğiyle
/// (`alias.x` ve `N.x`) yüklenir ve tanımlar iki kez görünür (`DuplicateDefinition`). Bu durumda kimlik N'ye kanonikleştirilir. Çakışmada (N başka bir köke
/// giden bir takma ad, projenin kendi adı ya da `nox`) eski davranış korunur.
fn canonicalPackageName(
    a: std.mem.Allocator,
    env: LoadEnv,
    roots: *const std.StringHashMapUnmanaged([]const u8),
    alias: []const u8,
    project_name: ?[]const u8,
    cache: *PkgCanon,
) LoadError!?[]const u8 {
    if (cache.get(alias)) |c| return if (c.len == 0) null else c;
    const n: []const u8 = blk: {
        if (comptime builtin.os.tag == .freestanding) break :blk "";
        const root = roots.get(alias) orelse break :blk "";
        const m = project.loadManifest(a, env.io, root) catch break :blk "";
        const name = m.name;
        if (name.len == 0 or std.mem.eql(u8, name, alias) or std.mem.eql(u8, name, "nox")) break :blk "";
        if (roots.get(name)) |other| if (!std.mem.eql(u8, other, root)) break :blk "";
        if (project_name) |pn| if (std.mem.eql(u8, pn, name)) break :blk "";
        break :blk name;
    };
    try cache.put(a, alias, n);
    return if (n.len == 0) null else n;
}

/// v2.2.116 (UR-016.1): paket kökünde `<kök>/<yol>.nox`; yoksa ve `<kök>/src/<yol>.nox` varsa o (`src/` düzenli paketler). İkisi de yoksa ilk aday döner
/// (eski hata iletisi korunur).
fn pkgFile(a: std.mem.Allocator, env: LoadEnv, root: []const u8, rest_segs: []const []const u8) LoadError![]const u8 {
    const rest = try joinWith(a, rest_segs, '/');
    const c1 = try std.fmt.allocPrint(a, "{s}/{s}.nox", .{ root, rest });
    if (env.exists(c1)) return c1;
    const c2 = try std.fmt.allocPrint(a, "{s}/src/{s}.nox", .{ root, rest });
    if (env.exists(c2)) return c2;
    return c1;
}

/// v2.2.116 (UR-016.1): bağımlılık P'nin kökünde paket-göreli dosya (`<P>/a/b.nox`, yoksa `<P>/src/a/b.nox`). P'nin kendi `requires[]` takma adı olan ilk
/// segment paket-göreli sayılmaz (takma ad önceliklidir).
fn packageRelativePath(a: std.mem.Allocator, env: LoadEnv, root: []const u8, segments: []const []const u8) LoadError!?[]const u8 {
    if (comptime builtin.os.tag == .freestanding) return null;
    if (project.loadManifest(a, env.io, root)) |m| {
        for (m.requires) |r| if (std.mem.eql(u8, r.alias, segments[0])) return null;
    } else |_| {}
    const rel = try joinWith(a, segments, '/');
    const c1 = try toNativePath(a, try std.fmt.allocPrint(a, "{s}/{s}.nox", .{ root, rel }));
    if (env.exists(c1)) return c1;
    const c2 = try toNativePath(a, try std.fmt.allocPrint(a, "{s}/src/{s}.nox", .{ root, rel }));
    if (env.exists(c2)) return c2;
    return null;
}

fn loadImportsRecursive(
    a: std.mem.Allocator,
    env: LoadEnv,
    stmts: []ast.Stmt,
    loaded: *std.StringHashMapUnmanaged(void),
    vars_reg: *VarRegistry,
    aliased: *std.StringHashMapUnmanaged(void),
    out: *std.ArrayListUnmanaged(ast.Stmt),
    exports: *std.ArrayListUnmanaged(ast.ModuleExports),
    alias_roots: ?*const std.StringHashMapUnmanaged([]const u8),
    stdlib_root: []const u8,
    project_root: ?[]const u8,
    project_name: ?[]const u8,
    current_own_name: ?[]const u8,
    current_own_root: ?[]const u8,
    pkg_canon: *PkgCanon,
    mod_alias_out: ?*RenameMap,
) LoadError!void {
    for (stmts) |*stmt_ptr| {
        // Faz U.3: `from X.Y import foo` DA `import X.Y`İLE AYNI dosya
        // çözümlemesini tetikler — YALNIZCA `segments` (modül YOLU) İLGİLİDİR,
        // `.from_import_stmt`in `names`i (YEREL takma adlar) checker'ın
        // ilgisidir, bu dosyanın DEĞİL.
        var segments: []const []const u8 = switch (stmt_ptr.kind) {
            .import_stmt => |imp| imp.segments,
            .from_import_stmt => |fi| fi.segments,
            else => continue,
        };
        // v2.2.114 (NXL-007): bağımlılık takma adı kanonik paket adına çevrilir (deyim yerinde yeniden yazılır; tüketicideki `alias.x.Y` nitelikli
        // kullanımları sentetik `import N as alias` takma adıyla aynı kimliğe çözülür). Dosya yine takma adın kökünden okunur.
        var forced_root: ?[]const u8 = null;
        if (alias_roots) |roots| {
            if (segments.len > 1 and !std.mem.eql(u8, segments[0], "nox") and !(current_own_name != null and std.mem.eql(u8, segments[0], current_own_name.?))) {
                if (try canonicalPackageName(a, env, roots, segments[0], project_name, pkg_canon)) |canon| {
                    const alias_name = segments[0];
                    forced_root = roots.get(alias_name).?;
                    const ns = try a.alloc([]const u8, segments.len);
                    ns[0] = canon;
                    @memcpy(ns[1..], segments[1..]);
                    switch (stmt_ptr.kind) {
                        .import_stmt => |*imp| imp.segments = ns,
                        .from_import_stmt => |*fi| fi.segments = ns,
                        else => {},
                    }
                    segments = ns;
                    const key = try std.fmt.allocPrint(a, "\x01pkg-alias\x00{s}", .{alias_name});
                    if (!loaded.contains(key)) {
                        try loaded.put(a, key, {});
                        const alias_segs = try a.alloc([]const u8, 1);
                        alias_segs[0] = canon;
                        try out.append(a, .{ .kind = .{ .import_stmt = .{ .segments = alias_segs, .alias = alias_name } }, .line = stmt_ptr.line, .span = stmt_ptr.span });
                    }
                }
            }
        }
        // v2.2.116 (noxPY UR-016.1): bir BAĞIMLILIK paketinin (P) içindeki çıplak içe aktarma (`import errors`, `from errors import X`, `import sub.mod`)
        // P'nin kendi kökünde (`<P>/errors.nox`, yoksa `<P>/src/errors.nox`) çözülür; tüketicinin dizinine hiç düşülmez. Öncelik: `nox.*` → P'nin kendi
        // `requires[]` takma adları → paket-göreli dosya. Kimlik `P.errors` olur (deyim yerinde yeniden yazılır; adlar `P_errors_*` ile ayrışır, iki kardeş
        // paketin `errors.nox`u çakışmaz). Takma adsız `import errors` için P'nin gövdesinde `errors` kökü, P'ye özel ve tüketicinin yazamayacağı
        // `__nox_pkg_<P>__errors` takma adına çevrilir (yerel gölgeleme `shadowedMap` ile korunur).
        var pkg_rel_path: ?[]const u8 = null;
        if (alias_roots != null and current_own_name != null and current_own_root != null and segments.len > 0 and
            !std.mem.eql(u8, segments[0], "nox") and !std.mem.eql(u8, segments[0], current_own_name.?) and
            !(project_root != null and std.mem.eql(u8, current_own_root.?, project_root.?)))
        {
            if (try packageRelativePath(a, env, current_own_root.?, segments)) |path| {
                const own = current_own_name.?;
                pkg_rel_path = path;
                const ns = try a.alloc([]const u8, segments.len + 1);
                ns[0] = own;
                @memcpy(ns[1..], segments);
                const had_alias = switch (stmt_ptr.kind) {
                    .import_stmt => |*imp| blk: {
                        imp.segments = ns;
                        break :blk imp.alias != null;
                    },
                    .from_import_stmt => |*fi| blk: {
                        fi.segments = ns;
                        break :blk true;
                    },
                    else => true,
                };
                if (!had_alias) {
                    const alias_name = try std.fmt.allocPrint(a, "__nox_pkg_{s}__{s}", .{ own, segments[0] });
                    if (mod_alias_out) |mo| try mo.put(a, segments[0], alias_name);
                    const key = try std.fmt.allocPrint(a, "\x01pkg-rel\x00{s}", .{alias_name});
                    if (!loaded.contains(key)) {
                        try loaded.put(a, key, {});
                        const asegs = try a.alloc([]const u8, 2);
                        asegs[0] = own;
                        asegs[1] = segments[0];
                        try out.append(a, .{ .kind = .{ .import_stmt = .{ .segments = asegs, .alias = alias_name } }, .line = stmt_ptr.line, .span = stmt_ptr.span });
                    }
                }
                segments = ns;
            }
        }
        const stmt = stmt_ptr.*;

        const joined_dot = try joinWith(a, segments, '.');
        if (loaded.contains(joined_dot)) {
            try emitFromImportVarAliases(a, stmt, joined_dot, vars_reg, aliased, out);
            continue;
        }
        try loaded.put(a, joined_dot, {});

        // **Kritik davranış korunumu:** `alias_roots == null` OLDUĞUNDA
        // (yani `resolveImports`ın KENDİSİ çağrıldığında) bu dal HİÇ
        // ÇALIŞMAZ — davranış, imzası DONDURULMUŞ `resolveImports`ın ESKİ
        // (P.6'dan ÖNCEKİ) haliyle BİREBİR aynı kalır: İLK segment ne
        // OLURSA olsun HER ZAMAN `stdlib/{yol}.nox` denenir, bulunamazsa
        // (eskisi gibi) `error.ModuleNotFound`. `alias_roots` VERİLDİĞİNDE
        // (yalnızca `resolveProjectImports`) VE ilk segment `"nox"`
        // DEĞİLSE, ÖNCE alias haritasına, SONRA (Faz U.2) `project_root`a
        // bakılır — bkz. `resolveProjectImports`in belge notu.
        const is_nox_stdlib = segments.len == 0 or std.mem.eql(u8, segments[0], "nox");
        var pkg_root: ?[]const u8 = null;
        const file_path = blk: {
            if (pkg_rel_path) |pp| {
                pkg_root = current_own_root.?;
                break :blk pp;
            }
            if (forced_root) |root| {
                pkg_root = root;
                break :blk try pkgFile(a, env, root, segments[1..]);
            }
            // Faz NN.3: BU paketin KENDİ İÇİNDEYKEN (`current_own_name`
            // set VE `segments[0]` ONA eşitse), tüketicinin `alias_roots`ına
            // HİÇ BAKMADAN doğrudan `current_own_root` kullanılır — bir
            // paketin kendi iç import'ları KENDİ adıyla ÇALIŞIR, tüketicinin
            // SEÇTİĞİ alias NE OLURSA olsun.
            if (current_own_name) |own| {
                // Projenin KENDİ adı (bir bağımlılığınki değil): `<kök>/<ad>/<yol>.nox` gibi bir dosya zaten varsa (proje içinde ad-dizini olan düzenler) eski çözümleme korunur.
                const is_project_self = project_root != null and current_own_root != null and std.mem.eql(u8, current_own_root.?, project_root.?);
                const legacy_exists = is_project_self and blk2: {
                    const rel = try joinWith(a, segments, '/');
                    const cand = try std.fmt.allocPrint(a, "{s}/{s}.nox", .{ project_root.?, rel });
                    break :blk2 env.exists(cand);
                };
                if (segments.len > 0 and std.mem.eql(u8, segments[0], own) and !legacy_exists) {
                    const root = current_own_root.?;
                    pkg_root = root;
                    break :blk try pkgFile(a, env, root, segments[1..]);
                }
            }
            if (alias_roots) |roots| {
                if (!is_nox_stdlib) {
                    if (roots.get(segments[0])) |root| {
                        pkg_root = root;
                        break :blk try pkgFile(a, env, root, segments[1..]);
                    }
                    if (project_root) |proot| {
                        const rel_path = try joinWith(a, segments, '/');
                        const candidate = try std.fmt.allocPrint(a, "{s}/{s}.nox", .{ proot, rel_path });
                        if (env.exists(candidate)) break :blk candidate;
                        // v2.2.116: `src/` düzenli projeler (`<kök>/src/<yol>.nox`).
                        const cand_src = try std.fmt.allocPrint(a, "{s}/src/{s}.nox", .{ proot, rel_path });
                        if (env.exists(cand_src)) break :blk cand_src;
                    }
                    return error.UnknownImportAlias;
                }
            }
            const rel_path = try joinWith(a, segments, '/');
            break :blk try std.fmt.allocPrint(a, "{s}/{s}.nox", .{ stdlib_root, rel_path });
        };

        // ÖNEMLİ: `source` ARENA (`a`) üzerinden tahsis edilir ve HİÇBİR ZAMAN
        // erken serbest bırakılmaz — ayrıştırılan AST'nin tanımlayıcı/dizge
        // dilimleri (lexeme'ler) DOĞRUDAN bu arabelleğin İÇİNE işaret eder
        // (bkz. lexer.zig'in token temsili). `gpa` gibi ayrı bir kısa ömürlü
        // allocator'la okuyup erken `free` etmek, AST tüm derleme boyunca
        // KULLANILMAYA DEVAM EDERKEN bu belleği serbest bırakır — sallanan
        // işaretçi (use-after-free) ile sonuçlanır (ör. `registerFunc`de
        // "bilinmeyen tip: <çöp baytlar>" gibi bozuk hatalar).
        const source = env.read(a, file_path) catch |e| switch (e) {
            error.FileNotFound => return error.ModuleNotFound,
            else => return e,
        };

        const stdlib_module = try syntax_report.parseSourceTo(env.sink, a, source, file_path);

        // Faz NN.3: BU dosyanın (varsa) kendi paket kökünün KENDİ `nox.json`
        // adını best-effort okur (yok/geçersizse SESSİZCE yok sayılır —
        // her paketin bir `nox.json`ı OLMASI gerekmez, ör. eski/basit
        // paketler) — bu, AŞAĞIDAKİ özyinelemeli çağrının "şu an bu paketin
        // İÇİNDEYİZ" bağlamını KURAR.
        const next_own_name: ?[]const u8, const next_own_root: ?[]const u8 = if (pkg_root) |root| blk: {
            if (comptime builtin.os.tag == .freestanding) break :blk .{ null, null }; // gömülü kullanımda paket manifesti yoktur
            const manifest = project.loadManifest(a, env.io, root) catch break :blk .{ null, null };
            if (manifest.name.len == 0) break :blk .{ null, null };
            break :blk .{ manifest.name, root };
        } else if (!is_nox_stdlib and project_name != null and project_root != null)
            // Proje içi (birinci taraf) dosya: kendi iç içe aktarmaları da projenin adıyla çalışır.
            .{ project_name, project_root }
        else
            .{ null, null };

        // ÖNCE bu stdlib modülünün KENDİ import'larını özyinelemeli çöz
        // (transitif — bir stdlib modülü başka bir stdlib modülünü import
        // edebilir).
        var child_aliases: RenameMap = .empty;
        try loadImportsRecursive(a, env, stdlib_module.body, loaded, vars_reg, aliased, out, exports, alias_roots, stdlib_root, project_root, project_name, next_own_name, next_own_root, pkg_canon, &child_aliases);

        // Bu modülün KENDİ üst-düzey `func_def`/`class_def` adlarını topla.
        var rename_map: std.StringHashMapUnmanaged([]const u8) = .empty;
        for (stdlib_module.body) |s| {
            switch (s.kind) {
                .func_def => |fd| try rename_map.put(a, fd.name, try mangleWith(a, segments, fd.name)),
                .class_def => |cd| try rename_map.put(a, cd.name, try mangleWith(a, segments, cd.name)),
                // `type Ad = Tip` takma adları modül kapsamlıdır (GPT-6 P1.9): sınıf/işlevlerle AYNI önekleme; çözümleme `type_alias.zig`de.
                .type_alias => |ta| try rename_map.put(a, ta.name, try mangleWith(a, segments, ta.name)),
                // Modül-düzeyi değişkenler (dogfood D2.3): farklı modüllerde AYNI adlı global tek yuvayı paylaşıyordu (`a.G` ↔ `b.G`: sessiz yanlış sonuç). Modül önekiyle ayrılır; `__all__` ve sınıf-sabit deposu (zaten sınıf adından türetilir) hariç.
                .var_decl => |v| if (v.class_attr == null and !std.mem.eql(u8, v.name, "__all__")) try rename_map.put(a, v.name, try mangleWith(a, segments, v.name)),
                else => {},
            }
        }
        // v2.2.116 (UR-016.1): bu modülün gerçek tanımları (`P_mod_ad`) kaydedilir; bağımlılık gövdelerindeki `from X import n` başvuruları aşağıda
        // doğrudan bu adlara çevrilir.
        var def_it = rename_map.valueIterator();
        while (def_it.next()) |v| try loaded.put(a, try std.fmt.allocPrint(a, "\x02def\x00{s}", .{v.*}), {});
        // `from X import n [as m]` birleşik modülde global bir bağlamadır: iki kardeş paket aynı adı (ör. kendi `errors.tag`ları) içe aktarınca son
        // yüklenen kazanırdı. Bağımlılık paketinin gövdesinde `m` başvuruları X'in gerçek tanım adına (`X_n`) çevrilir; X adı kendisi tanımlamıyorsa
        // (cephe/yeniden dışa aktarma) checker'ın eski çözümü korunur.
        const in_dependency = next_own_root != null and !(project_root != null and std.mem.eql(u8, next_own_root.?, project_root.?));
        if (in_dependency) {
            for (stdlib_module.body) |s2| {
                const fi = switch (s2.kind) {
                    .from_import_stmt => |f| f,
                    else => continue,
                };
                for (fi.names) |nm| {
                    const local = nm.alias orelse nm.name;
                    if (rename_map.contains(local)) continue;
                    const mangled = try mangleWith(a, fi.segments, nm.name);
                    if (loaded.contains(try std.fmt.allocPrint(a, "\x02def\x00{s}", .{mangled}))) try rename_map.put(a, local, mangled);
                }
            }
        }
        // v2.2.116 (UR-016.1): paket-göreli modül kökleri (`errors` → `__nox_pkg_<P>__errors`); aynı adlı üst-düzey tanım önceliklidir.
        var ca_it = child_aliases.iterator();
        while (ca_it.next()) |e| {
            if (!rename_map.contains(e.key_ptr.*)) try rename_map.put(a, e.key_ptr.*, e.value_ptr.*);
        }

        // Şimdi TÜM üst-düzey deyimlerini (kendi `import`ları DAHİL — bu
        // deyimlerin `checker.zig`nin `imported_modules` kümesine girmesi
        // GEREKİR ki bu modülün İÇİNDEKİ nitelikli çağrılar da çözülebilsin)
        // yeniden adlandırarak `out`a ekle.
        // `__all__: list[str] = ["a", "b"]` (açık dışa aktarım listesi, 2.3 madde 3.8b): gövdeden ayıklanır (modül değişkeni olarak birleştirilmez, aksi halde modüller arası ad çakışırdı)
        // ve `exports`a yazılır. Yalnızca düz bir dize-literal listesi tanınır; başka bir biçim sıradan bir modül değişkeni olarak kalır.
        for (stdlib_module.body) |s| {
            if (try extractExportList(a, s, segments)) |ex| {
                try exports.append(a, ex);
                continue;
            }
            const renamed = try renameStmt(a, s, &rename_map);
            if (renamed.kind == .var_decl and s.kind == .var_decl and s.kind.var_decl.class_attr == null and rename_map.contains(s.kind.var_decl.name)) {
                const key = try std.fmt.allocPrint(a, "{s}\x00{s}", .{ joined_dot, s.kind.var_decl.name });
                try vars_reg.put(a, key, renamed.kind.var_decl.type_expr);
            }
            try out.append(a, renamed);
        }
        try emitFromImportVarAliases(a, stmt, joined_dot, vars_reg, aliased, out);
    }
}

/// `from M import VAR [as Y]` içindeki modül-düzeyi DEĞİŞKENLER için, içe aktaran tarafta yerel adla görünen bir takma değişken üretir (`Y: <tip> = M_VAR`; Python'daki gibi içe aktarma anında bağlama). Değişken adı modül önekiyle ayrıldığından (D2.3) çıplak ad artık başka modülün değişkeniyle çakışmaz.
fn emitFromImportVarAliases(
    a: std.mem.Allocator,
    stmt: ast.Stmt,
    joined_dot: []const u8,
    vars_reg: *VarRegistry,
    aliased: *std.StringHashMapUnmanaged(void),
    out: *std.ArrayListUnmanaged(ast.Stmt),
) LoadError!void {
    const fi = switch (stmt.kind) {
        .from_import_stmt => |f| f,
        else => return,
    };
    for (fi.names) |nm| {
        const key = try std.fmt.allocPrint(a, "{s}\x00{s}", .{ joined_dot, nm.name });
        const ty = vars_reg.get(key) orelse continue;
        const local = nm.alias orelse nm.name;
        if (aliased.contains(local)) continue;
        try aliased.put(a, local, {});
        const dotted = try mangleWith(a, fi.segments, nm.name);
        out.append(a, .{ .kind = .{ .var_decl = .{ .name = local, .type_expr = ty, .value = .{ .identifier = dotted } } }, .line = stmt.line, .span = stmt.span }) catch return error.OutOfMemory;
    }
}

fn joinWith(a: std.mem.Allocator, segments: []const []const u8, sep: u8) ![]const u8 {
    var buf: std.ArrayListUnmanaged(u8) = .empty;
    for (segments, 0..) |seg, i| {
        if (i != 0) try buf.append(a, sep);
        try buf.appendSlice(a, seg);
    }
    return buf.toOwnedSlice(a);
}

fn mangleWith(a: std.mem.Allocator, segments: []const []const u8, name: []const u8) ![]const u8 {
    var buf: std.ArrayListUnmanaged(u8) = .empty;
    for (segments) |seg| {
        try buf.appendSlice(a, seg);
        try buf.append(a, '_');
    }
    try buf.appendSlice(a, name);
    return buf.toOwnedSlice(a);
}

const RenameMap = std.StringHashMapUnmanaged([]const u8);

fn renameTypeExpr(a: std.mem.Allocator, te: ast.TypeExpr, map: *const RenameMap) std.mem.Allocator.Error!ast.TypeExpr {
    return switch (te) {
        .simple => |name| if (map.get(name)) |mangled| .{ .simple = mangled } else te,
        .generic => |g| blk: {
            const args = try a.alloc(ast.TypeExpr, g.args.len);
            for (g.args, 0..) |arg, i| args[i] = try renameTypeExpr(a, arg, map);
            // Modül-yerel bir jenerik sınıfa başvuru (`_Handle[T]`) da modül önekiyle yeniden adlandırılır (kurucu çağrısıyla aynı kural); yerleşikler (`list`, `Task`, ...) haritada yoktur.
            break :blk .{ .generic = .{ .name = if (map.get(g.name)) |m| m else g.name, .args = args } };
        },
        // Faz U.4: içindeki tip ifadelerinde (parametreler/dönüş) sınıf adı
        // yeniden adlandırması GEREKEBİLİR (`.simple`/`.generic` İLE AYNI
        // gerekçe) — bir stdlib modülünün fonksiyon tipi imzasında KENDİ
        // sınıflarından birine başvurması olası bir senaryodur.
        .func_type => |ft| blk: {
            const params = try a.alloc(ast.TypeExpr, ft.params.len);
            for (ft.params, 0..) |p, i| params[i] = try renameTypeExpr(a, p, map);
            const ret = try a.create(ast.TypeExpr);
            ret.* = try renameTypeExpr(a, ft.return_type.*, map);
            break :blk .{ .func_type = .{ .params = params, .return_type = ret } };
        },
        // Faz FF.6: `T | None` — içindeki taban tipte de sınıf adı
        // yeniden adlandırması GEREKEBİLİR (`.func_type` İLE AYNI gerekçe).
        .optional => |inner| blk: {
            const boxed = try a.create(ast.TypeExpr);
            boxed.* = try renameTypeExpr(a, inner.*, map);
            break :blk .{ .optional = boxed };
        },
        // Faz NN.2: nitelikli (`pkg.module.X`) bir tip adı, `map`in yeniden
        // adlandırdığı ÇIPLAK isimlerden biri DEĞİLDİR — çözümlemesi
        // (alias ikamesi + mangling) checker'da (`typeExprToType`in
        // `.qualified` dalı) DENETİM ZAMANINDA yapılır, bu ERKEN birleştirme/
        // yeniden-adlandırma geçişinde DEĞİL. Değiştirmeden olduğu gibi
        // bırak.
        // v2.2.116 (UR-016.1): yalnızca paket-göreli modül kökü (`errors.PkgError` → `__nox_pkg_<P>__errors.PkgError`) yeniden yazılır.
        .qualified => |segs| blk: {
            if (segs.len == 0) break :blk te;
            const m = map.get(segs[0]) orelse break :blk te;
            if (!std.mem.startsWith(u8, m, "__nox_pkg_")) break :blk te;
            const ns = try a.alloc([]const u8, segs.len);
            ns[0] = m;
            @memcpy(ns[1..], segs[1..]);
            break :blk .{ .qualified = ns };
        },
    };
}

/// v1.154.0: comprehension yan tümcesini yeniden adlandırır; `for` değişkeni adı bir modül-özel ad ile çakışıyorsa o ad ilgili
/// kapsamda yeniden adlandırma dışı bırakılır (bağlayıcı ve kullanımlar tutarlı kalır).
fn renameCompClause(a: std.mem.Allocator, cl: ast.CompClause, cur: *(*const RenameMap), owned: *?RenameMap) std.mem.Allocator.Error!ast.CompClause {
    switch (cl) {
        .for_clause => |fc| {
            const it = try renameExpr(a, fc.iterable, cur.*);
            if (cur.*.contains(fc.var_name)) {
                var m = try cur.*.clone(a);
                _ = m.remove(fc.var_name);
                owned.* = m;
                cur.* = &owned.*.?;
            }
            return .{ .for_clause = .{ .var_name = fc.var_name, .iterable = it } };
        },
        .if_clause => |c| return .{ .if_clause = try renameExpr(a, c, cur.*) },
    }
}

fn renameExprBox(a: std.mem.Allocator, e: ast.Expr, map: *const RenameMap) std.mem.Allocator.Error!*ast.Expr {
    const p = try a.create(ast.Expr);
    p.* = try renameExpr(a, e, map);
    return p;
}

fn renameExpr(a: std.mem.Allocator, e: ast.Expr, map: *const RenameMap) std.mem.Allocator.Error!ast.Expr {
    return switch (e) {
        .identifier => |name| if (map.get(name)) |mangled| .{ .identifier = mangled } else e,
        .unary => |u| .{ .unary = .{ .op = u.op, .operand = try renameExprBox(a, u.operand.*, map) } },
        .binary => |b| .{ .binary = .{ .op = b.op, .left = try renameExprBox(a, b.left.*, map), .right = try renameExprBox(a, b.right.*, map) } },
        .kwarg => |k| .{ .kwarg = .{ .name = k.name, .value = try renameExprBox(a, k.value.*, map) } },
        .ternary => |t| .{ .ternary = .{ .cond = try renameExprBox(a, t.cond.*, map), .then_expr = try renameExprBox(a, t.then_expr.*, map), .else_expr = try renameExprBox(a, t.else_expr.*, map) } },
        .call => |c| blk: {
            const args = try a.alloc(ast.Expr, c.args.len);
            for (c.args, 0..) |arg, i| args[i] = try renameExpr(a, arg, map);
            break :blk .{ .call = .{ .callee = try renameExprBox(a, c.callee.*, map), .args = args } };
        },
        // `a.attr` (bir metod/alan ADI) hiçbir zaman yeniden adlandırılmaz —
        // yalnızca TABAN ifadesindeki (`a.obj`) olası bir üst-düzey isim
        // başvurusu yeniden adlandırılabilir.
        .attribute => |at| .{ .attribute = .{ .obj = try renameExprBox(a, at.obj.*, map), .attr = at.attr } },
        .list_comp => |lc| blk: {
            var cur: *const RenameMap = map;
            var owned: ?RenameMap = null;
            const clauses = try a.alloc(ast.CompClause, lc.clauses.len);
            for (lc.clauses, 0..) |cl, i| clauses[i] = try renameCompClause(a, cl, &cur, &owned);
            break :blk .{ .list_comp = .{ .elem = try renameExprBox(a, lc.elem.*, cur), .clauses = clauses } };
        },
        .dict_comp => |dc| blk: {
            var cur: *const RenameMap = map;
            var owned: ?RenameMap = null;
            const clauses = try a.alloc(ast.CompClause, dc.clauses.len);
            for (dc.clauses, 0..) |cl, i| clauses[i] = try renameCompClause(a, cl, &cur, &owned);
            break :blk .{ .dict_comp = .{ .key = try renameExprBox(a, dc.key.*, cur), .value = try renameExprBox(a, dc.value.*, cur), .clauses = clauses } };
        },
        .lambda => |lam| blk: {
            var cur: *const RenameMap = map;
            var owned: ?RenameMap = null;
            for (lam.params) |pn| {
                if (cur.contains(pn)) {
                    var m = try cur.clone(a);
                    _ = m.remove(pn);
                    owned = m;
                    cur = &owned.?;
                }
            }
            break :blk .{ .lambda = .{ .params = lam.params, .body = try renameExprBox(a, lam.body.*, cur) } };
        },
        .slice => |s| .{ .slice = .{ .obj = try renameExprBox(a, s.obj.*, map), .lo = if (s.lo) |x| try renameExprBox(a, x.*, map) else null, .hi = if (s.hi) |x| try renameExprBox(a, x.*, map) else null, .step = if (s.step) |x| try renameExprBox(a, x.*, map) else null } },
        .index => |idx| .{ .index = .{ .obj = try renameExprBox(a, idx.obj.*, map), .index = try renameExprBox(a, idx.index.*, map) } },
        .list_lit => |elems| blk: {
            const out = try a.alloc(ast.Expr, elems.len);
            for (elems, 0..) |el, i| out[i] = try renameExpr(a, el, map);
            break :blk .{ .list_lit = out };
        },
        .tuple_lit => |elems| blk: {
            const out = try a.alloc(ast.Expr, elems.len);
            for (elems, 0..) |el, i| out[i] = try renameExpr(a, el, map);
            break :blk .{ .tuple_lit = out };
        },
        .dict_lit => |pairs| blk: {
            const out = try a.alloc(ast.DictPair, pairs.len);
            for (pairs, 0..) |p, i| out[i] = .{ .key = try renameExpr(a, p.key, map), .value = try renameExpr(a, p.value, map) };
            break :blk .{ .dict_lit = out };
        },
        .await_expr => |op| .{ .await_expr = try renameExprBox(a, op.*, map) },
        .spawn_expr => |op| .{ .spawn_expr = try renameExprBox(a, op.*, map) },
        .generic_construct => |g| blk: {
            const args = try a.alloc(ast.Expr, g.args.len);
            for (g.args, 0..) |arg, i| args[i] = try renameExpr(a, arg, map);
            const type_args = try a.alloc(ast.TypeExpr, g.type_args.len);
            for (g.type_args, 0..) |ta, i| type_args[i] = try renameTypeExpr(a, ta, map);
            // Faz P2.1: `Channel`/`ThreadChannel` (yerleşikler) HİÇBİR ZAMAN
            // `map`de OLMADIĞINDAN bu ikisi İçin davranış DEĞİŞMEZ — ama
            // ARTIK bir KULLANICI generic sınıfı da BU sözdizimiyle inşa
            // edilebildiğinden (bkz. `ast.GenericConstruct`nin belge notu),
            // `g.name` de `.call`in callee'siyle AYNI şekilde `map` üzerinden
            // çözülmelidir (aksi halde `from mod import Box` sonrası
            // `Box[int](5)` YANLIŞ isimle KALIRDI). `resolved_class_name`
            // İçin TAZE bir işaretçi ayrılır — ESKİ işaretçi modüller arası
            // PAYLAŞILMAZ (checker'ın bu kopyaya yazacağı karar, orijinal
            // düğümü ETKİLEMEMELİDİR).
            const resolved_class_name = try a.create(?[]const u8);
            resolved_class_name.* = null;
            break :blk .{ .generic_construct = .{
                .name = if (map.get(g.name)) |m| m else g.name,
                .type_args = type_args,
                .args = args,
                .resolved_class_name = resolved_class_name,
            } };
        },
        .int_lit, .float_lit, .bool_lit, .string_lit, .bytes_lit, .none_lit => e,
    };
}

fn renameStmts(a: std.mem.Allocator, stmts: []const ast.Stmt, map: *const RenameMap) std.mem.Allocator.Error![]ast.Stmt {
    const out = try a.alloc(ast.Stmt, stmts.len);
    for (stmts, 0..) |s, i| out[i] = try renameStmt(a, s, map);
    return out;
}

fn renameNames(a: std.mem.Allocator, names: []const []const u8, map: *const RenameMap) std.mem.Allocator.Error![]const []const u8 {
    if (names.len == 0) return names;
    const out = try a.alloc([]const u8, names.len);
    for (names, 0..) |n, i| out[i] = try renameDottedName(a, n, map);
    return out;
}

/// Dize olarak tutulan ad (`except X`, sınıf tabanı): çıplak ad `map`ten; noktalı ad (`errors.PkgError`) yalnızca kökü paket-göreli modül takma adıysa
/// (`__nox_pkg_*`, v2.2.116 UR-016.1) yeniden yazılır.
fn renameDottedName(a: std.mem.Allocator, name: []const u8, map: *const RenameMap) std.mem.Allocator.Error![]const u8 {
    if (map.get(name)) |m| return m;
    const dot = std.mem.indexOfScalar(u8, name, '.') orelse return name;
    const m = map.get(name[0..dot]) orelse return name;
    if (!std.mem.startsWith(u8, m, "__nox_pkg_")) return name;
    return std.fmt.allocPrint(a, "{s}{s}", .{ m, name[dot..] });
}

fn renameConsts(a: std.mem.Allocator, consts: []const ast.ConstDecl, map: *const RenameMap) std.mem.Allocator.Error![]const ast.ConstDecl {
    if (consts.len == 0) return consts;
    const out = try a.alloc(ast.ConstDecl, consts.len);
    for (consts, 0..) |c, i| out[i] = .{ .name = c.name, .type_expr = try renameTypeExpr(a, c.type_expr, map), .value = try renameExpr(a, c.value, map), .line = c.line, .owner = if (c.owner) |o| (map.get(o) orelse o) else null, .promoted = c.promoted };
    return out;
}

/// Metod gövdeleri İÇİN: metodun KENDİ adı (`m.name`) hiçbir zaman yeniden
/// adlandırılmaz (metodlar `map`e hiç GİRMEZ — yalnızca üst-düzey `func_def`/
/// `class_def` adları girer) — ama `self: ClassName` DAHİL parametre/dönüş
/// tip ifadeleri VE gövde YENİDEN adlandırılır (bkz. modül üstü not).
/// Bir fonksiyon gövdesinde BAĞLANAN adlar: `var_decl`, `for` değişkeni, `with ... as`, `except ... as` ve iç içe `def` adları (iç bloklar dahil; iç
/// fonksiyonların KENDİ yerelleri o fonksiyonun yeniden adlandırılmasında ayrıca ele alınır). Atamalar (`x = ...`) yeni ad BAĞLAMAZ (modül değişkenine yazar).
fn collectBoundNames(a: std.mem.Allocator, stmts: []const ast.Stmt, out: *std.StringHashMapUnmanaged(void)) std.mem.Allocator.Error!void {
    for (stmts) |stmt| {
        switch (stmt.kind) {
            .var_decl => |v| try out.put(a, v.name, {}),
            .for_stmt => |f| {
                try out.put(a, f.var_name, {});
                try collectBoundNames(a, f.body, out);
            },
            .if_stmt => |f| {
                try collectBoundNames(a, f.then_body, out);
                for (f.elif_clauses) |ec| try collectBoundNames(a, ec.body, out);
                if (f.else_body) |eb| try collectBoundNames(a, eb, out);
            },
            .while_stmt => |w| try collectBoundNames(a, w.body, out),
            .func_def => |fd| try out.put(a, fd.name, {}),
            .try_stmt => |t| {
                try collectBoundNames(a, t.try_body, out);
                for (t.except_clauses) |ec| {
                    if (ec.bind_name) |n| try out.put(a, n, {});
                    try collectBoundNames(a, ec.body, out);
                }
                if (t.finally_body) |fb| try collectBoundNames(a, fb, out);
            },
            .lowlevel_stmt => |ll| try collectBoundNames(a, ll.body, out),
            .with_stmt => |w| {
                if (w.binding) |n| try out.put(a, n, {});
                try collectBoundNames(a, w.body, out);
            },
            else => {},
        }
    }
}

/// Fonksiyon parametreleri ve yerel bağlamalar, aynı adlı modül düzeyi tanımları (işlev/sınıf/değişken) GÖLGELER: gövde yeniden adlandırılırken bu adlar `map`ten
/// çıkarılır. Aksi halde `def format(level: str)` ile modülde `def level()` birlikte bulunca `level` parametresi işlevin mangled adına çevrilirdi (v2.0.93).
/// Gölgelenen ad yoksa `map` aynen döner (kopya yok); varsa `owned`a bir kopya kurulur.
fn shadowedMap(a: std.mem.Allocator, map: *const RenameMap, params: []const ast.Param, body: []const ast.Stmt, owned: *?RenameMap) std.mem.Allocator.Error!*const RenameMap {
    var bound: std.StringHashMapUnmanaged(void) = .empty;
    defer bound.deinit(a);
    for (params) |p| try bound.put(a, p.name, {});
    try collectBoundNames(a, body, &bound);
    var any = false;
    var it = bound.keyIterator();
    while (it.next()) |k| {
        if (map.contains(k.*)) {
            any = true;
            break;
        }
    }
    if (!any) return map;
    var m = try map.clone(a);
    it = bound.keyIterator();
    while (it.next()) |k| _ = m.remove(k.*);
    owned.* = m;
    return &owned.*.?;
}

fn renameMethodDef(a: std.mem.Allocator, m: ast.FuncDef, map: *const RenameMap) std.mem.Allocator.Error!ast.FuncDef {
    const params = try a.alloc(ast.Param, m.params.len);
    for (m.params, 0..) |p, i| {
        params[i] = p;
        params[i].type_expr = try renameTypeExpr(a, p.type_expr, map);
    }
    var owned: ?RenameMap = null;
    const body_map = try shadowedMap(a, map, m.params, m.body, &owned);
    return .{
        .name = m.name,
        .type_params = m.type_params,
        .params = params,
        .return_type = try renameTypeExpr(a, m.return_type, map),
        .body = try renameStmts(a, m.body, body_map),
        .is_async = m.is_async,
        .nonlocals = m.nonlocals,
        // Bulundu (bkz. proje belleği "v4 pre20 stdlib roadmap"nin §3.219
        // SONRASI incelemesi — `Instant.elapsed_ms` üzerindeki `@capability.
        // requires("clock")` bulgusu): `renameTopLevelFuncDef`in Faz A
        // madde 1'de DÜZELTİLEN AYNI hatası (decorator'ların struct-
        // literal'da EKSİK olması YÜZÜNDEN SESSİZCE DÜŞMESİ) BU fonksiyonu
        // HİÇ ETKİLEMEMİŞTİ — METODLAR o zaman HİÇ decorator TAŞIMIYORDU
        // (parser BUNU henüz DESTEKLEMİYORDU), bu YÜZDEN eksiklik GİZLİ
        // kalmıştı. Decorator argümanları (`capability.requires`in SADECE
        // string LİTERALİ alan argümanları) HİÇBİR Nox SEMBOLÜNE atıfta
        // BULUNMADIĞINDAN yeniden adlandırma GEREKMEZ, m.decorators
        // OLDUĞU GİBİ kopyalanır.
        .decorators = m.decorators,
    };
}

/// Üst-düzey `func_def`ler İÇİN: `fd.name`in KENDİSİ de `map`den mangled
/// isme çevrilir (bu fonksiyon yalnızca `map`de ZATEN kayıtlı olduğu bilinen
/// üst-düzey tanımlar için çağrılır — bkz. `loadImportsRecursive`).
fn renameTopLevelFuncDef(a: std.mem.Allocator, fd: ast.FuncDef, map: *const RenameMap) std.mem.Allocator.Error!ast.FuncDef {
    const params = try a.alloc(ast.Param, fd.params.len);
    for (fd.params, 0..) |p, i| {
        params[i] = p;
        params[i].type_expr = try renameTypeExpr(a, p.type_expr, map);
    }
    var owned: ?RenameMap = null;
    const body_map = try shadowedMap(a, map, fd.params, fd.body, &owned);
    return .{
        .name = map.get(fd.name).?,
        .type_params = fd.type_params,
        .params = params,
        .return_type = try renameTypeExpr(a, fd.return_type, map),
        .body = try renameStmts(a, fd.body, body_map),
        .is_async = fd.is_async,
        .nonlocals = fd.nonlocals,
        // v4 (Faz A madde 1, bkz. nox-teknik-spesifikasyon.md §3.2xx):
        // GERÇEK, önceden keşfedilmemiş bir hata — BU struct-literal
        // `fd.decorators`i HİÇ KOPYALAMIYORDU, `ast.FuncDef.decorators`in
        // VARSAYILAN DEĞERİNE (`&.{}`, BOŞ) SESSİZCE düşüyordu. `@route`/
        // `@get` GİBİ decorator'lar HER ZAMAN KULLANICI kodunda YAZILDIĞI
        // İçİn (STDLİB'in KENDİ .nox dosyaları İçİNDE HİÇ KULLANILMADIĞI
        // İçİn) BU yol daha ÖNCE HİÇ egzersiz EDİLMEMİŞTİ — `nox.crypto.
        // secure_random_hex`e `@capability.requires("entropy")` EKLENİNCE
        // (BU madde) GERÇEKTEN denenip YAKALANDI (decorator SESSİZCE
        // KAYBOLUYOR, checker HİÇBİR hata VERMİYORDU).
        .decorators = fd.decorators,
    };
}

/// Faz U.4.2: İÇ İÇE (nested) `func_def`ler İÇİN — `renameTopLevelFuncDef`nin
/// AKSİNE, `fd.name`in KENDİSİ `map`de KAYITLI DEĞİLDİR (yalnızca üst-düzey
/// `func_def`/`class_def` adları kaydedilir, bkz. `loadImportsRecursive`)
/// VE olmamalıdır — iç içe bir fonksiyonun adı DIŞ kapsama YEREL bir
/// değişken bağlar (Faz U.4.2), qualified-call mangling'in KONUSU DEĞİLDİR.
/// `renameStmt`in `.func_def` dalı, `fd.name`in `map`de olup OLMADIĞINA
/// bakarak bu iki fonksiyon arasında dispatch eder.
fn renameNestedFuncDef(a: std.mem.Allocator, fd: ast.FuncDef, map: *const RenameMap) std.mem.Allocator.Error!ast.FuncDef {
    const params = try a.alloc(ast.Param, fd.params.len);
    for (fd.params, 0..) |p, i| {
        params[i] = p;
        params[i].type_expr = try renameTypeExpr(a, p.type_expr, map);
    }
    var owned: ?RenameMap = null;
    const body_map = try shadowedMap(a, map, fd.params, fd.body, &owned);
    return .{
        .name = fd.name,
        .type_params = fd.type_params,
        .params = params,
        .return_type = try renameTypeExpr(a, fd.return_type, map),
        .body = try renameStmts(a, fd.body, body_map),
        .is_async = fd.is_async,
        .nonlocals = fd.nonlocals,
        // `renameTopLevelFuncDef`in AYNI düzeltmesi (bkz. onun belge notu).
        .decorators = fd.decorators,
    };
}

/// Faz FF.5 (bkz. nox-teknik-spesifikasyon.md §3.64): `renameMethodDef`nin
/// AYNI "tip ifadesi DAHİL yeniden adlandır" deseni — AÇIKÇA bildirilen bir
/// sınıf alanının tipi BAŞKA (`import`la GELEN, mangled) bir sınıfa
/// başvurabilir, bu yüzden `renameTypeExpr` BURADA da ÇAĞRILMALIDIR.
/// GÜNCELLENMEZSE (bkz. modül üstü not, "self: ClassName DAHİL... YENİDEN
/// adlandırılır"), `import nox.X` üzerinden GELEN alan bildirimleri
/// SESSİZCE DÜŞERDİ (dosya HÂLÂ derlenirdi — yalnızca o alan çıkarım-only
/// semantiğe geri dönerdi).
/// `enum` varyantlarının payload alan tiplerini `renameFieldDecls` ile aynı kurallarla yeniden adlandırır (varyant adları ve etiketler aynen kalır).
fn renameEnumVariants(a: std.mem.Allocator, variants: []const ast.EnumVariant, map: *const std.StringHashMapUnmanaged([]const u8)) !([]const ast.EnumVariant) {
    if (variants.len == 0) return variants;
    const out = try a.alloc(ast.EnumVariant, variants.len);
    for (variants, 0..) |v, i| {
        out[i] = v;
        out[i].fields = try renameFieldDecls(a, v.fields, map);
    }
    return out;
}

fn renameFieldDecls(a: std.mem.Allocator, fields: []const ast.FieldDecl, map: *const RenameMap) std.mem.Allocator.Error![]ast.FieldDecl {
    const out = try a.alloc(ast.FieldDecl, fields.len);
    for (fields, 0..) |fd, i| out[i] = .{ .name = fd.name, .type_expr = try renameTypeExpr(a, fd.type_expr, map) };
    return out;
}

fn renameStmt(a: std.mem.Allocator, s: ast.Stmt, map: *const RenameMap) std.mem.Allocator.Error!ast.Stmt {
    const kind: ast.StmtKind = switch (s.kind) {
        .expr_stmt => |e| .{ .expr_stmt = try renameExpr(a, e, map) },
        .var_decl => |v| blk: {
            // Sınıf sabiti deposu: ad, (yeniden adlandırılmış) sınıf adından türetilir ki modüller arası çakışmasın.
            // `infer_assign`/`is_match_temp` korunur (dogfood D2.3: önceden düşüyordu → `y := 2` ve tuple/match geçicileri içe aktarılan modülde "undefined variable"); `unpack_origin` yalnızca biçimlendirici içindir, düşer.
            if (v.class_attr) |ca| {
                const cls = map.get(ca.class) orelse ca.class;
                break :blk .{ .var_decl = .{
                    .name = try std.fmt.allocPrint(a, "__nox_cls_{s}_{s}", .{ cls, ca.name }),
                    .type_expr = try renameTypeExpr(a, v.type_expr, map),
                    .value = try renameExpr(a, v.value, map),
                    .class_attr = .{ .class = cls, .name = ca.name },
                } };
            }
            break :blk .{ .var_decl = .{
                .name = map.get(v.name) orelse v.name,
                .type_expr = try renameTypeExpr(a, v.type_expr, map),
                .value = try renameExpr(a, v.value, map),
                .is_match_temp = v.is_match_temp,
                .infer_assign = v.infer_assign,
            } };
        },
        .assign => |asg| .{ .assign = .{ .target = try renameExpr(a, asg.target, map), .value = try renameExpr(a, asg.value, map), .ann = if (asg.ann) |ann| try renameTypeExpr(a, ann, map) else null } },
        .if_stmt => |f| blk: {
            const elifs = try a.alloc(ast.ElifClause, f.elif_clauses.len);
            for (f.elif_clauses, 0..) |ec, i| elifs[i] = .{ .cond = try renameExpr(a, ec.cond, map), .body = try renameStmts(a, ec.body, map) };
            break :blk .{ .if_stmt = .{
                .cond = try renameExpr(a, f.cond, map),
                .then_body = try renameStmts(a, f.then_body, map),
                .elif_clauses = elifs,
                .else_body = if (f.else_body) |eb| try renameStmts(a, eb, map) else null,
            } };
        },
        .while_stmt => |w| .{ .while_stmt = .{ .cond = try renameExpr(a, w.cond, map), .body = try renameStmts(a, w.body, map) } },
        .for_stmt => |f| .{ .for_stmt = .{ .var_name = f.var_name, .iterable = try renameExpr(a, f.iterable, map), .body = try renameStmts(a, f.body, map), .is_async = f.is_async } },
        // Faz U.4.2: `fd.name`in `map`de olup OLMAMASI, bu deyimin ÜST-DÜZEY
        // (mangled edilmeli) mi YOKSA İÇ İÇE/nested (mangled EDİLMEMELİ,
        // bkz. `renameNestedFuncDef`in belge notu) bir `func_def` mi
        // OLDUĞUNU AYIRT EDER.
        .func_def => |fd| if (map.contains(fd.name))
            .{ .func_def = try renameTopLevelFuncDef(a, fd, map) }
        else
            .{ .func_def = try renameNestedFuncDef(a, fd, map) },
        .class_def => |cd| blk: {
            const methods = try a.alloc(ast.FuncDef, cd.methods.len);
            for (cd.methods, 0..) |m, i| methods[i] = try renameMethodDef(a, m, map);
            const fields = try renameFieldDecls(a, cd.fields, map);
            // Faz P2.1 (bkz. proje belleği "generic sınıflar" planı):
            // `cd.type_params` BURADA korunmazsa, `import`la GELEN bir
            // generic sınıf (`Box[T]`) SESSİZCE "generic OLMAYAN" bir
            // sınıfa DÖNÜŞÜR (`type_params.len == 0` varsayılan DEĞERİNE
            // düşer) — checker'ın `collectClassNames`ı onu `self.classes`e
            // (YANLIŞLIKLA, `T` HÂLÂ çözülmemiş bir alan/metod tipi
            // OLARAK) doğrudan kaydeder, `error.UnknownType: T` İLE
            // SONUÇLANIR (GERÇEK bir hata olarak BULUNDU/doğrulandı).
            //
            // Faz OO.3 (bkz. nox-teknik-spesifikasyon.md §3.84): `cd.base`
            // AYNI gerekçeyle BURADA EKSİKTİ — Faz 7 (tekli kalıtım)
            // `ClassDef`e `base` alanını EKLEDİĞİNDE bu struct literal'ı
            // GÜNCELLENMEMİŞTİ (`base: ?[]const u8 = null` varsayılanına
            // SESSİZCE düşüyordu). Stdlib'in `Exception` taban sınıfını
            // TÜM `*Error` sınıflarına EKLEDİĞİMİZDE (bu sınıfların HEPSİ
            // qualified/mangled bir stdlib modülünde YAŞAR) İLK KEZ ortaya
            // ÇIKTI: `class SharedMemError(Exception): pass` `import
            // nox.sharedmem`DEN SONRA `base = null`a DÜŞÜYORDU — checker
            // sınıfı TABANSIZ kaydediyor, `init_sig`i HİÇ MİRAS ALMIYORDU
            // (`SharedMemError("...")` çağrısı "0 argüman bekler" İLE
            // ÇÖKÜYORDU). GERÇEK bir tekrar-üretimle DOĞRULANDI. `base`
            // KENDİSİ bir `TypeExpr` DEĞİL, ÇIPLAK bir isim STRING'İDİR —
            // `renameTypeExpr`nin `.qualified` dalıyla AYNI gerekçeyle
            // (bkz. onun belge notu) YENİDEN ADLANDIRILMAZ: taban ya BU
            // MODÜLÜN KENDİ (mangled) bir sınıfıdır (`map.get` İLE
            // BULUNUR) YA DA `core.nox`nin ÇIPLAK/mangle-EDİLMEYEN bir
            // sınıfıdır (`Exception` GİBİ, `map`de YOKTUR, OLDUĞU GİBİ
            // KALIR) — HER İKİ durumda da checker'ın `self.classes.get(
            // base_name)`i DOĞRU sonucu BULUR.
            break :blk .{ .class_def = .{ .name = map.get(cd.name).?, .base = if (cd.base) |b| try renameDottedName(a, b, map) else null, .extra_bases = try renameNames(a, cd.extra_bases, map), .consts = try renameConsts(a, cd.consts, map), .doc = cd.doc, .type_params = cd.type_params, .methods = methods, .fields = fields, .decorators = cd.decorators, .enum_variants = try renameEnumVariants(a, cd.enum_variants, map) } };
        },
        .protocol_def => |pd| blk: {
            const methods = try a.alloc(ast.FuncDef, pd.methods.len);
            for (pd.methods, 0..) |m, i| methods[i] = try renameMethodDef(a, m, map);
            break :blk .{ .protocol_def = .{ .name = pd.name, .methods = methods } };
        },
        // Bilinçli DEĞİŞMEZ — bkz. modül üstü not ("extern def YENİDEN
        // ADLANDIRILMAZ").
        .extern_def => return s,
        .return_stmt => |r| .{ .return_stmt = if (r) |e| try renameExpr(a, e, map) else null },
        .raise_stmt => |e| .{ .raise_stmt = try renameExpr(a, e, map) },
        .del_stmt => |e| .{ .del_stmt = try renameExpr(a, e, map) },
        .try_stmt => |t| blk: {
            const ecs = try a.alloc(ast.ExceptClause, t.except_clauses.len);
            for (t.except_clauses, 0..) |ec, i| ecs[i] = .{
                .class_name = if (ec.class_name) |cn| try renameDottedName(a, cn, map) else null,
                .bind_name = ec.bind_name,
                .body = try renameStmts(a, ec.body, map),
            };
            break :blk .{ .try_stmt = .{
                .try_body = try renameStmts(a, t.try_body, map),
                .except_clauses = ecs,
                .finally_body = if (t.finally_body) |fb| try renameStmts(a, fb, map) else null,
            } };
        },
        .lowlevel_stmt => |ll| .{ .lowlevel_stmt = .{ .body = try renameStmts(a, ll.body, map) } },
        // Bir stdlib modülünün KENDİ `import`u — segmentler stdlib DOSYA
        // YOLUdur, Nox bildirim adı DEĞİLDİR; yeniden adlandırmaya gerek yok.
        // (Zaten `loadImportsRecursive` tarafından AYRICA işlenir.)
        .import_stmt => return s,
        // Takma ad bildirimi: ad modül önekiyle yeniden adlandırılır, hedef tip modül-yerel ad/sınıflara göre yeniden yazılır.
        .type_alias => |ta| .{ .type_alias = .{ .name = map.get(ta.name) orelse ta.name, .target = try renameTypeExpr(a, ta.target, map) } },
        // Faz U.3: `.import_stmt` İLE AYNI gerekçe — `from ... import`ın
        // `segments`i de bir DOSYA YOLUdur, `names`teki üye adları YEREL
        // takma adlardır (Nox bildirim adları DEĞİL) — yeniden adlandırmaya
        // gerek yok.
        .from_import_stmt => return s,
        .pass_stmt, .break_stmt, .continue_stmt => return s,
        .with_stmt => |w| .{ .with_stmt = .{
            .ctx_expr = try renameExpr(a, w.ctx_expr, map),
            .binding = w.binding,
            .body = try renameStmts(a, w.body, map),
            .is_async = w.is_async,
        } },
        .defer_stmt => |d| blk: {
            const renamed = try renameExpr(a, .{ .call = d.call }, map);
            break :blk .{ .defer_stmt = .{ .call = renamed.call } };
        },
    };
    return .{ .kind = kind, .line = s.line };
}
