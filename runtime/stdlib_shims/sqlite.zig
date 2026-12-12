//! `nox.sqlite` Zig kabuğu — bkz. plan dosyası "nox.sqlite — libsqlite3'e
//! `extern def` ile bağlanan bir SQLite sürücüsü".
//!
//! **Bulundu (GERÇEK bir regresyon, testler SIRASINDA yakalandı) — bu
//! dosyanın ARTIK dinamik yükleme (`std.DynLib`, `dlopen`/`dlsym`)
//! KULLANMASININ NEDENİ:** İLK sürüm `sqlite3_*` C fonksiyonlarını
//! `extern "c" fn` İLE STATİK olarak bildiriyordu — bu, `noxrt.o`nun
//! (HER Nox programına KOŞULSUZ bağlanan TEK runtime nesnesi) İÇİNDE
//! ÇÖZÜLMEMİŞ `sqlite3_*` sembolleri BIRAKTI. Sonuç: `libsqlite3`
//! KULLANMAYAN (ör. `print("merhaba")`den İBARET) HERHANGİ bir Nox
//! programı `cc` bağlama AŞAMASINDA "symbol(s) not found" İLE
//! BAŞARISIZ olmaya BAŞLADI (GERÇEKTEN gözlemlendi) — bu, planın KENDİ
//! "sqlite KULLANMAYAN hiçbir Nox programı YENİ bir sistem bağımlılığı
//! KAZANMAZ" ilkesini AÇIKÇA BOZDU. Çözüm: `libsqlite3`yi (İLK
//! `nox.sqlite` çağrısında, TEMBEL/lazy) `std.DynLib.open` İLE ÇALIŞMA
//! ZAMANINDA yükleyip HER fonksiyonu `dlsym` (`DynLib.lookup`) İLE
//! ÇÖZMEK — `noxrt.o`nun KENDİSİ ARTIK `sqlite3_*`e dair HİÇBİR bağlama-
//! zamanı referansı TAŞIMAZ, bu YÜZDEN `stdlib/nox/sqlite.nox`nin KENDİSİ
//! de ARTIK `from "sqlite3"` extern def'i İÇERMEZ (TÜM sqlite erişimi
//! BU dosyanın `nox_sqlite_*_raw` sarmalayıcılarından geçer) — `-lsqlite3`
//! ARTIK HİÇBİR Nox programının `cc` bağlama komutuna EKLENMEZ, `libsqlite3`
//! yalnızca `nox.sqlite`yi GERÇEKTEN KULLANAN bir programın ÇALIŞMA
//! ZAMANINDA (İLK çağrıda) yüklenir — kütüphane KURULU DEĞİLSE, o programın
//! `nox.sqlite.open()`ı temiz bir `SqliteError` fırlatır (çökme YOK),
//! sqlite KULLANMAYAN HERHANGİ bir program ETKİLENMEZ.

const std = @import("std");
const builtin = @import("builtin");
const arc = @import("../alloc/arc.zig");
const str_mod = @import("../str.zig");

fn libraryFileName() [:0]const u8 {
    return switch (builtin.os.tag) {
        .macos, .ios => "libsqlite3.dylib",
        .windows => "sqlite3.dll",
        else => if (builtin.abi.isAndroid()) "libsqlite.so" else "libsqlite3.so.0",
    };
}

/// Bulundu (GERÇEK bir platform hatası, `windows-x64` release CI'sinde
/// YAKALANDI — bkz. nox-teknik-spesifikasyon.md): Zig 0.16'nın `std.
/// DynLib`i Windows İçin HİÇBİR implementasyon TAŞIMAZ (bkz. std kaynağı
/// `dynamic_library.zig`, `switch (native_os)`in `else` dalı BİLİNÇLİ bir
/// `@compileError("unsupported platform")`dır — geçici bir eksiklik
/// DEĞİL, bu Zig sürümünün KENDİ tasarım kararı). Bu, `noxrt.o`nun
/// (HER Nox programına koşulsuz bağlı) Windows'ta HİÇ DERLENEMEMESİNE
/// yol açan bir regresyondu — `crypto.zig`nin `SystemFunction036`/
/// `advapi32` özel-durumuyla AYNI desen İZLENİR: Windows'ta `std.DynLib`
/// YERİNE `kernel32.dll`nin KENDİ `LoadLibraryA`/`GetProcAddress`si
/// DOĞRUDAN kullanılır (ASCII kütüphane/sembol adları YETERLİ, geniş
/// karakter dönüşümüne GEREK YOK).
const Kernel32 = if (builtin.os.tag == .windows) struct {
    extern "kernel32" fn LoadLibraryA(lpLibFileName: [*:0]const u8) callconv(.c) ?*anyopaque;
    extern "kernel32" fn LoadLibraryExA(lpLibFileName: [*:0]const u8, hFile: ?*anyopaque, dwFlags: u32) callconv(.c) ?*anyopaque;
    extern "kernel32" fn GetProcAddress(hModule: ?*anyopaque, lpProcName: [*:0]const u8) callconv(.c) ?*anyopaque;
    /// Yalnızca System32. PATH'teki `sqlite3.dll` (Python vb.) DllMain'de
    /// çökmeden önce denenmez.
    const LOAD_LIBRARY_SEARCH_SYSTEM32: u32 = 0x00000800;
} else struct {};

/// Windows'ta ham bir kütüphane handle'ı (`kernel32.LoadLibraryA`nın
/// döndürdüğü); diğer TÜM platformlarda (`std.DynLib`nin GERÇEKTEN
/// desteklediği macOS/Linux/BSD) olağan `std.DynLib`. `ensureLoaded`/
/// `loadAll` bu ikisini TEK bir kod yolunda BİRLEŞTİRİR (`openLib`/
/// `lookupSym` yardımcıları ÜZERİNDEN) — geri kalan TÜM `nox_sqlite_*_raw`
/// dışa aktarımları bu platform farkından TAMAMEN İZOLE KALIR.
const is_wasm = builtin.cpu.arch.isWasm();

/// WASM'da dinamik yükleme yoktur: `sqlite3.c` amalgamation'ı çalışma zamanı nesnesine STATİK bağlanır (Android ile aynı yol, bkz. `loadAll`).
const LibHandle = if (builtin.os.tag == .windows) ?*anyopaque else if (is_wasm) void else std.DynLib;

fn openLib() ?LibHandle {
    if (comptime is_wasm) return null;
    if (builtin.os.tag == .windows) {
        // `LoadLibraryA("sqlite3.dll")` önce exe dizinine, sonra System32'ye,
        // sonra PATH'e bakar. GitHub `windows-2025` imajı PATH'e Python
        // koyar; o ağaçtaki `sqlite3.dll` kendi `python3xx.dll`ine bağlıdır
        // ve DllMain'i Nox bir `SqliteError` basamadan süreci düşürür
        // (boş stderr, çıkış kodu erişim ihlali). Windows 10+ System32'deki
        // `winsqlite3.dll` aynı `sqlite3_*` adlarını dışa aktarır ve bir
        // konak çalışma zamanına bağlı değildir. Bayrak eski bir çekirdekte
        // reddedilirse düz `LoadLibraryA("winsqlite3.dll")` aynı dosyayı
        // standart aramayla dener. Kullanıcının kurduğu `sqlite3.dll` son
        // çaredir.
        if (Kernel32.LoadLibraryExA("winsqlite3.dll", null, Kernel32.LOAD_LIBRARY_SEARCH_SYSTEM32)) |handle| return handle;
        if (Kernel32.LoadLibraryA("winsqlite3.dll")) |handle| return handle;
        return Kernel32.LoadLibraryA(libraryFileName());
    }
    return std.DynLib.open(libraryFileName()) catch null;
}

fn lookupSym(lib: *LibHandle, comptime T: type, name: [:0]const u8) ?T {
    if (comptime is_wasm) return null;
    if (builtin.os.tag == .windows) {
        const handle = lib.* orelse return null;
        const addr = Kernel32.GetProcAddress(handle, name.ptr) orelse return null;
        return @ptrCast(@alignCast(addr));
    }
    return lib.lookup(T, name);
}

const OpenFn = *const fn (filename: [*:0]const u8, ppDb: *?*anyopaque) callconv(.c) c_int;
const CloseFn = *const fn (db: ?*anyopaque) callconv(.c) c_int;
const ErrmsgFn = *const fn (db: ?*anyopaque) callconv(.c) ?[*:0]const u8;
const PrepareFn = *const fn (db: ?*anyopaque, sql: [*:0]const u8, nbyte: c_int, ppStmt: *?*anyopaque, pzTail: ?*?[*:0]const u8) callconv(.c) c_int;
const StepFn = *const fn (stmt: ?*anyopaque) callconv(.c) c_int;
const FinalizeFn = *const fn (stmt: ?*anyopaque) callconv(.c) c_int;
const ResetFn = *const fn (stmt: ?*anyopaque) callconv(.c) c_int;
const ColumnCountFn = *const fn (stmt: ?*anyopaque) callconv(.c) c_int;
const ColumnTypeFn = *const fn (stmt: ?*anyopaque, i: c_int) callconv(.c) c_int;
const ColumnTextFn = *const fn (stmt: ?*anyopaque, i: c_int) callconv(.c) ?[*:0]const u8;
const ColumnBytesFn = *const fn (stmt: ?*anyopaque, i: c_int) callconv(.c) c_int;
const ColumnNameFn = *const fn (stmt: ?*anyopaque, i: c_int) callconv(.c) ?[*:0]const u8;
const BindInt64Fn = *const fn (stmt: ?*anyopaque, idx: c_int, val: i64) callconv(.c) c_int;
const BindDoubleFn = *const fn (stmt: ?*anyopaque, idx: c_int, val: f64) callconv(.c) c_int;
const BindTextFn = *const fn (stmt: ?*anyopaque, idx: c_int, text: [*:0]const u8, nbyte: c_int, destructor: ?*const anyopaque) callconv(.c) c_int;
const BindNullFn = *const fn (stmt: ?*anyopaque, idx: c_int) callconv(.c) c_int;
const ChangesFn = *const fn (db: ?*anyopaque) callconv(.c) c_int;
const LastInsertRowidFn = *const fn (db: ?*anyopaque) callconv(.c) i64;

const Funcs = struct {
    open: OpenFn,
    close: CloseFn,
    errmsg: ErrmsgFn,
    prepare_v2: PrepareFn,
    step: StepFn,
    finalize: FinalizeFn,
    reset: ResetFn,
    clear_bindings: ResetFn,
    column_count: ColumnCountFn,
    column_type: ColumnTypeFn,
    column_text: ColumnTextFn,
    column_bytes: ColumnBytesFn,
    column_name: ColumnNameFn,
    bind_int64: BindInt64Fn,
    bind_double: BindDoubleFn,
    bind_text: BindTextFn,
    bind_null: BindNullFn,
    changes: ChangesFn,
    total_changes: ChangesFn,
    last_insert_rowid: LastInsertRowidFn,
};

/// `http_client.zig`nin `sharedClientIo`sıyla AYNI atomik durum-makinesi
/// deseni (bkz. onun belge notu) — çok sayıda fiber/iş parçacığı AYNI ANDA
/// İLK `nox.sqlite` çağrısını yaparsa, YALNIZCA biri GERÇEKTEN yüklesin,
/// diğerleri BEKLESİN.
const LoadState = enum(u8) { uninit, initializing, ready, failed };
var g_state: std.atomic.Value(LoadState) = .init(.uninit);
var g_lib: LibHandle = undefined;
var g_funcs: Funcs = undefined;

fn loadAll() bool {
    if (comptime builtin.abi.isAndroid() or is_wasm) {
        // Sistem libsqlite.so uygulama ad alanında libandroidicu ister ve
        // yüklenmez. Android çalışma zamanı sqlite birleştirmesini kendi
        // nesnesine bağlar; dlopen yoktur. WASM'da da dlopen yoktur: v2.0.146'dan
        // itibaren `third_party/sqlite/sqlite3.c`, WASM çalışma zamanı nesnesine
        // derlenip bağlanır (bkz. `build.zig` `addWasmRuntimeChain`, spec §3.348).
        const linked = struct {
            extern fn sqlite3_vfs_find(name: ?[*:0]const u8) callconv(.c) ?*anyopaque;
            extern fn sqlite3_vfs_register(vfs: ?*anyopaque, make_default: c_int) callconv(.c) c_int;
            extern fn sqlite3_open(filename: [*:0]const u8, ppDb: *?*anyopaque) callconv(.c) c_int;
            extern fn sqlite3_close(db: ?*anyopaque) callconv(.c) c_int;
            extern fn sqlite3_errmsg(db: ?*anyopaque) callconv(.c) ?[*:0]const u8;
            extern fn sqlite3_prepare_v2(db: ?*anyopaque, sql: [*:0]const u8, nbyte: c_int, ppStmt: *?*anyopaque, pzTail: ?*?[*:0]const u8) callconv(.c) c_int;
            extern fn sqlite3_step(stmt: ?*anyopaque) callconv(.c) c_int;
            extern fn sqlite3_finalize(stmt: ?*anyopaque) callconv(.c) c_int;
            extern fn sqlite3_reset(stmt: ?*anyopaque) callconv(.c) c_int;
            extern fn sqlite3_clear_bindings(stmt: ?*anyopaque) callconv(.c) c_int;
            extern fn sqlite3_column_count(stmt: ?*anyopaque) callconv(.c) c_int;
            extern fn sqlite3_column_type(stmt: ?*anyopaque, i: c_int) callconv(.c) c_int;
            extern fn sqlite3_column_text(stmt: ?*anyopaque, i: c_int) callconv(.c) ?[*:0]const u8;
            extern fn sqlite3_column_bytes(stmt: ?*anyopaque, i: c_int) callconv(.c) c_int;
            extern fn sqlite3_column_name(stmt: ?*anyopaque, i: c_int) callconv(.c) ?[*:0]const u8;
            extern fn sqlite3_bind_int64(stmt: ?*anyopaque, idx: c_int, val: i64) callconv(.c) c_int;
            extern fn sqlite3_bind_double(stmt: ?*anyopaque, idx: c_int, val: f64) callconv(.c) c_int;
            extern fn sqlite3_bind_text(stmt: ?*anyopaque, idx: c_int, text: [*:0]const u8, nbyte: c_int, destructor: ?*const anyopaque) callconv(.c) c_int;
            extern fn sqlite3_bind_null(stmt: ?*anyopaque, idx: c_int) callconv(.c) c_int;
            extern fn sqlite3_changes(db: ?*anyopaque) callconv(.c) c_int;
            extern fn sqlite3_total_changes(db: ?*anyopaque) callconv(.c) c_int;
            extern fn sqlite3_last_insert_rowid(db: ?*anyopaque) callconv(.c) i64;
        };
        // WASI: sqlite'ın unix VFS'i kilit için `fcntl(F_SETLK)` kullanır, wasi-libc'de yoktur. Kilitsiz "unix-none" varsayılan yapılır (tek süreç/ön-açılmış dizinler).
        if (comptime is_wasm and builtin.os.tag == .wasi) {
            if (linked.sqlite3_vfs_find("unix-none")) |none| _ = linked.sqlite3_vfs_register(none, 1);
        }
        g_lib = undefined;
        g_funcs = .{
            .open = linked.sqlite3_open,
            .close = linked.sqlite3_close,
            .errmsg = linked.sqlite3_errmsg,
            .prepare_v2 = linked.sqlite3_prepare_v2,
            .step = linked.sqlite3_step,
            .finalize = linked.sqlite3_finalize,
            .reset = linked.sqlite3_reset,
            .clear_bindings = linked.sqlite3_clear_bindings,
            .column_count = linked.sqlite3_column_count,
            .column_type = linked.sqlite3_column_type,
            .column_text = linked.sqlite3_column_text,
            .column_bytes = linked.sqlite3_column_bytes,
            .column_name = linked.sqlite3_column_name,
            .bind_int64 = linked.sqlite3_bind_int64,
            .bind_double = linked.sqlite3_bind_double,
            .bind_text = linked.sqlite3_bind_text,
            .bind_null = linked.sqlite3_bind_null,
            .changes = linked.sqlite3_changes,
            .total_changes = linked.sqlite3_total_changes,
            .last_insert_rowid = linked.sqlite3_last_insert_rowid,
        };
        return true;
    }
    var lib = openLib() orelse return false;
    const open_fn = lookupSym(&lib, OpenFn, "sqlite3_open") orelse return false;
    const close_fn = lookupSym(&lib, CloseFn, "sqlite3_close") orelse return false;
    const errmsg_fn = lookupSym(&lib, ErrmsgFn, "sqlite3_errmsg") orelse return false;
    const prepare_fn = lookupSym(&lib, PrepareFn, "sqlite3_prepare_v2") orelse return false;
    const step_fn = lookupSym(&lib, StepFn, "sqlite3_step") orelse return false;
    const finalize_fn = lookupSym(&lib, FinalizeFn, "sqlite3_finalize") orelse return false;
    const reset_fn = lookupSym(&lib, ResetFn, "sqlite3_reset") orelse return false;
    const clear_bindings_fn = lookupSym(&lib, ResetFn, "sqlite3_clear_bindings") orelse return false;
    const column_count_fn = lookupSym(&lib, ColumnCountFn, "sqlite3_column_count") orelse return false;
    const column_type_fn = lookupSym(&lib, ColumnTypeFn, "sqlite3_column_type") orelse return false;
    const column_text_fn = lookupSym(&lib, ColumnTextFn, "sqlite3_column_text") orelse return false;
    const column_bytes_fn = lookupSym(&lib, ColumnBytesFn, "sqlite3_column_bytes") orelse return false;
    const column_name_fn = lookupSym(&lib, ColumnNameFn, "sqlite3_column_name") orelse return false;
    const bind_int64_fn = lookupSym(&lib, BindInt64Fn, "sqlite3_bind_int64") orelse return false;
    const bind_double_fn = lookupSym(&lib, BindDoubleFn, "sqlite3_bind_double") orelse return false;
    const bind_text_fn = lookupSym(&lib, BindTextFn, "sqlite3_bind_text") orelse return false;
    const bind_null_fn = lookupSym(&lib, BindNullFn, "sqlite3_bind_null") orelse return false;
    const changes_fn = lookupSym(&lib, ChangesFn, "sqlite3_changes") orelse return false;
    const total_changes_fn = lookupSym(&lib, ChangesFn, "sqlite3_total_changes") orelse return false;
    const last_insert_rowid_fn = lookupSym(&lib, LastInsertRowidFn, "sqlite3_last_insert_rowid") orelse return false;

    g_lib = lib;
    g_funcs = .{
        .open = open_fn,
        .close = close_fn,
        .errmsg = errmsg_fn,
        .prepare_v2 = prepare_fn,
        .step = step_fn,
        .finalize = finalize_fn,
        .reset = reset_fn,
        .clear_bindings = clear_bindings_fn,
        .column_count = column_count_fn,
        .column_type = column_type_fn,
        .column_text = column_text_fn,
        .column_bytes = column_bytes_fn,
        .column_name = column_name_fn,
        .bind_int64 = bind_int64_fn,
        .bind_double = bind_double_fn,
        .bind_text = bind_text_fn,
        .bind_null = bind_null_fn,
        .changes = changes_fn,
        .total_changes = total_changes_fn,
        .last_insert_rowid = last_insert_rowid_fn,
    };
    return true;
}

/// WASM `--threads`'te sqlite `SQLITE_THREADSAFE=0` ile derlenir (mutex yok); birden çok iş parçacığı aynı anda içeri girmesin diye TÜM dışa aktarımlar küçük bir
/// döner kilitle seri hale getirilir. Tek iş parçacıklı derlemelerde (masaüstü, WASM varsayılan/asyncify) kilit derleme zamanında yok olur.
const needs_lock = is_wasm and !builtin.single_threaded;
var g_lock: std.atomic.Value(u8) = .init(0);

inline fn lock() void {
    if (comptime needs_lock) {
        while (g_lock.cmpxchgWeak(0, 1, .acquire, .monotonic) != null) {}
    }
}

inline fn unlock() void {
    if (comptime needs_lock) g_lock.store(0, .release);
}

/// `true` dönerse `g_funcs` KULLANIMA HAZIRDIR. `false` dönerse (kütüphane
/// KURULU DEĞİL VEYA beklenmeyen bir ABI'ye sahip) ÇAĞIRAN taraf (HER
/// `nox_sqlite_*_raw` fonksiyonu) `null`/`0` gibi bir başarısızlık
/// sentinel'i döner — `.nox` tarafı (`open()`) bunu `SqliteError` OLARAK
/// TEMİZ bir şekilde fırlatır, ÇÖKME YOK.
fn ensureLoaded() bool {
    if (g_state.cmpxchgStrong(.uninit, .initializing, .acquire, .monotonic) == null) {
        g_state.store(if (loadAll()) .ready else .failed, .release);
    } else {
        while (true) {
            const s = g_state.load(.acquire);
            if (s == .ready or s == .failed) break;
            if (comptime !is_wasm) std.Thread.yield() catch {};
        }
    }
    return g_state.load(.acquire) == .ready;
}

fn dupeToNoxStr(rt: ?*anyopaque, bytes: []const u8) ?[*:0]u8 {
    return str_mod.nox_str_from_bytes(rt, bytes);
}

fn dupeEmpty(rt: ?*anyopaque) ?[*:0]u8 {
    return dupeToNoxStr(rt, "");
}

/// `SQLITE_TRANSIENT` — bkz. ÖNCEKİ sürümün AYNI belge notu (`((sqlite3_
/// destructor_type)-1)`, SQLite'ın KENDİ "verdiğim metnin kopyasını çıkar"
/// makrosu).
const SQLITE_TRANSIENT: ?*const anyopaque = @ptrFromInt(std.math.maxInt(usize));

pub export fn nox_sqlite_open_raw(rt: ?*anyopaque, path: ?[*:0]const u8) callconv(.c) ?*anyopaque {
    lock();
    defer unlock();
    // `embed.zig` (yol politikası, `realpath`) wasm32-freestanding'de derlenmez; orada gömme hedefi de yoktur.
    // v2.0.186: `":memory:"` dosya sistemine hiç dokunmaz; gömme (mobil) kök denetiminden muaftır (eskiden "not under an allowed root" diye reddediliyordu ve mobilde bellek içi veritabanı açılamıyordu).
    const is_memory = if (path) |pz| std.mem.eql(u8, std.mem.span(pz), ":memory:") else false;
    if (!is_memory and comptime !(is_wasm and builtin.os.tag == .freestanding)) {
        const embed = @import("../embed.zig");
        if (!embed.allowsPath(rt, path)) return null;
    }
    const p = path orelse return null;
    if (!ensureLoaded()) return null;
    var db: ?*anyopaque = null;
    _ = g_funcs.open(p, &db);
    return db;
}

pub export fn nox_sqlite_errmsg_raw(rt: ?*anyopaque, db: ?*anyopaque) callconv(.c) ?[*:0]u8 {
    lock();
    defer unlock();
    if (!ensureLoaded()) return dupeToNoxStr(rt, "could not load libsqlite3 (it may not be installed on the system)");
    const opened = db orelse return dupeToNoxStr(rt, "sqlite database is not open");
    const msg = g_funcs.errmsg(opened) orelse return dupeEmpty(rt);
    return dupeToNoxStr(rt, std.mem.span(msg));
}

pub export fn nox_sqlite_prepare_raw(db: ?*anyopaque, sql: ?[*:0]const u8) callconv(.c) ?*anyopaque {
    lock();
    defer unlock();
    const opened = db orelse return null;
    const s = sql orelse return null;
    if (!ensureLoaded()) return null;
    var stmt: ?*anyopaque = null;
    _ = g_funcs.prepare_v2(opened, s, -1, &stmt, null);
    return stmt;
}

pub export fn nox_sqlite_step_raw(stmt: ?*anyopaque) callconv(.c) i64 {
    lock();
    defer unlock();
    const active = stmt orelse return 1;
    if (!ensureLoaded()) return 1; // SQLITE_ERROR
    return g_funcs.step(active);
}

pub export fn nox_sqlite_finalize_raw(stmt: ?*anyopaque) callconv(.c) i64 {
    lock();
    defer unlock();
    const active = stmt orelse return 0;
    if (!ensureLoaded()) return 1;
    return g_funcs.finalize(active);
}

/// v2.9.11 (F6.4): hazırlanmış ifade önbelleği için — deyimi ilk durumuna döndürür ve bağlamaları temizler (`sqlite3_reset` + `sqlite3_clear_bindings`).
/// Dönüş `sqlite3_reset`in kodudur (son adım başarısızsa o hatanın kodu; deyim yine de yeniden kullanılabilir).
pub export fn nox_sqlite_reset_raw(stmt: ?*anyopaque) callconv(.c) i64 {
    lock();
    defer unlock();
    const active = stmt orelse return 0;
    if (!ensureLoaded()) return 1;
    const rc = g_funcs.reset(active);
    _ = g_funcs.clear_bindings(active);
    return rc;
}

pub export fn nox_sqlite_close_raw(db: ?*anyopaque) callconv(.c) i64 {
    lock();
    defer unlock();
    const opened = db orelse return 0;
    if (!ensureLoaded()) return 1;
    return g_funcs.close(opened);
}

pub export fn nox_sqlite_column_count_raw(stmt: ?*anyopaque) callconv(.c) i64 {
    lock();
    defer unlock();
    const active = stmt orelse return 0;
    if (!ensureLoaded()) return 0;
    return g_funcs.column_count(active);
}

pub export fn nox_sqlite_column_type_raw(stmt: ?*anyopaque, i: i64) callconv(.c) i64 {
    lock();
    defer unlock();
    const active = stmt orelse return 5;
    if (!ensureLoaded()) return 5; // SQLITE_NULL
    return g_funcs.column_type(active, @intCast(i));
}

pub export fn nox_sqlite_bind_int_raw(stmt: ?*anyopaque, idx: i64, val: i64) callconv(.c) i64 {
    lock();
    defer unlock();
    const active = stmt orelse return 1;
    if (!ensureLoaded()) return 1;
    return g_funcs.bind_int64(active, @intCast(idx), val);
}

pub export fn nox_sqlite_bind_double_raw(stmt: ?*anyopaque, idx: i64, val: f64) callconv(.c) i64 {
    lock();
    defer unlock();
    const active = stmt orelse return 1;
    if (!ensureLoaded()) return 1;
    return g_funcs.bind_double(active, @intCast(idx), val);
}

pub export fn nox_sqlite_bind_text_raw(stmt: ?*anyopaque, idx: i64, value: ?[*:0]const u8) callconv(.c) i64 {
    lock();
    defer unlock();
    const active = stmt orelse return 1;
    if (!ensureLoaded()) return 1;
    // v2.5.0 (3.0 yol haritası A3): `value` uzunluk önekli bir Nox `str`idir; bayt uzunluğuyla bağlanır (`-1` = strlen, gömülü NUL'da keserdi).
    const v = value orelse return g_funcs.bind_text(active, @intCast(idx), "", 0, SQLITE_TRANSIENT);
    const n = str_mod.strByteLen(v);
    if (n > std.math.maxInt(c_int)) return 1;
    return g_funcs.bind_text(active, @intCast(idx), v, @intCast(n), SQLITE_TRANSIENT);
}

pub export fn nox_sqlite_bind_null_raw(stmt: ?*anyopaque, idx: i64) callconv(.c) i64 {
    lock();
    defer unlock();
    const active = stmt orelse return 1;
    if (!ensureLoaded()) return 1;
    return g_funcs.bind_null(active, @intCast(idx));
}

/// `;` ile ayrılmış birden çok SQL deyimini sırayla çalıştırır (satır döndüren deyimlerin satırları atılır).
/// Dönüş: toplam değişen satır (>= 0); -1 = hazırlama hatası, -2 = çalıştırma hatası (ayrıntı `errmsg`te).
pub export fn nox_sqlite_script_raw(db: ?*anyopaque, sql: ?[*:0]const u8) callconv(.c) i64 {
    lock();
    defer unlock();
    const opened = db orelse return -1;
    var cursor: [*:0]const u8 = sql orelse return -1;
    if (!ensureLoaded()) return -1;
    const before: i64 = g_funcs.total_changes(opened);
    var total: i64 = 0;
    while (true) {
        var stmt: ?*anyopaque = null;
        var tail: ?[*:0]const u8 = null;
        if (g_funcs.prepare_v2(opened, cursor, -1, &stmt, &tail) != 0) return -1;
        if (stmt) |st| {
            var rc = g_funcs.step(st);
            while (rc == 100) rc = g_funcs.step(st);
            const fin = g_funcs.finalize(st);
            if (rc != 101 or fin != 0) return -2;
            total = g_funcs.total_changes(opened) - before;
        }
        const next = tail orelse break;
        if (next[0] == 0) break;
        cursor = next;
    }
    return total;
}

pub export fn nox_sqlite_changes_raw(db: ?*anyopaque) callconv(.c) i64 {
    lock();
    defer unlock();
    const opened = db orelse return 0;
    if (!ensureLoaded()) return 0;
    return g_funcs.changes(opened);
}

pub export fn nox_sqlite_last_insert_rowid_raw(db: ?*anyopaque) callconv(.c) i64 {
    lock();
    defer unlock();
    const opened = db orelse return 0;
    if (!ensureLoaded()) return 0;
    return g_funcs.last_insert_rowid(opened);
}

pub export fn nox_sqlite_column_text_raw(rt: ?*anyopaque, stmt: ?*anyopaque, i: i64) callconv(.c) ?[*:0]u8 {
    lock();
    defer unlock();
    const active = stmt orelse return dupeEmpty(rt);
    if (!ensureLoaded()) return dupeEmpty(rt);
    const txt = g_funcs.column_text(active, @intCast(i)) orelse return dupeEmpty(rt);
    // v2.2.63 (Chronos NXL-009): metin NUL'da kesilmez — `sqlite3_column_bytes` (column_text'ten SONRA çağrılmalı) tam bayt sayısını verir; `str` uzunluk önekli olduğundan gömülü NUL korunur.
    const n: usize = @intCast(@max(g_funcs.column_bytes(active, @intCast(i)), 0));
    return dupeToNoxStr(rt, txt[0..n]);
}

pub export fn nox_sqlite_column_name_raw(rt: ?*anyopaque, stmt: ?*anyopaque, i: i64) callconv(.c) ?[*:0]u8 {
    lock();
    defer unlock();
    const active = stmt orelse return dupeEmpty(rt);
    if (!ensureLoaded()) return dupeEmpty(rt);
    const name = g_funcs.column_name(active, @intCast(i)) orelse return dupeEmpty(rt);
    return dupeToNoxStr(rt, std.mem.span(name));
}

/// Bulundu (bkz. plan dosyası): `ptr` yalnızca AYNI tip VEYA sayısal
/// tiplerle karşılaştırılabilir — `handle == 0` TİP HATASI verir.
pub export fn nox_sqlite_is_null_ptr(p: ?*anyopaque) callconv(.c) i64 {
    return if (p == null) 1 else 0;
}

test "v2.0.186: gomme kok denetimi etkinken \":memory:\" acilir, kok disindaki dosya yolu reddedilir" {
    const asap = @import("../alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    if (!ensureLoaded()) return error.SkipZigTest;
    const state: *asap.RuntimeState = @ptrCast(@alignCast(rt));
    state.embed_active = true;
    state.embed_roots[0] = "/app/documents";
    defer state.embed_active = false;
    const mem = nox_sqlite_open_raw(rt, ":memory:");
    try std.testing.expect(mem != null);
    _ = nox_sqlite_close_raw(mem);
    try std.testing.expect(nox_sqlite_open_raw(rt, "/tmp/nox_outside_root.db") == null);
    try std.testing.expect(nox_sqlite_open_raw(rt, "relative.db") == null);
}
