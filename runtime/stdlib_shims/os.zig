//! `nox.os` Zig kabuğu — stdlib fazı §J (bkz. nox-teknik-spesifikasyon.md).
//!
//! `argc`/`argv` yakalama: `main.zig`nin QBE-üretilmiş `$main`i ŞİMDİYE
//! KADAR HİÇ parametre almıyordu (`export function w $main() {`) — Nox'un
//! bunları YAKALAMASININ TEK yolu, `$main`in imzasını GERÇEK C ABI'sine
//! (`int main(int argc, char **argv)`) UYGUN hâle getirip (bkz.
//! `codegen.zig`nin `genMain`/`genMainAsync`si) HER programın (nox.os HİÇ
//! import edilmese BİLE, basitlik İÇİN KOŞULSUZ) başlangıcında bu değerleri
//! BURADAKİ statik (süreç ömrü boyunca yaşayan) değişkenlere KAYDETMESİDİR
//! — `nox_os_init`, `$main`in İLK satırlarından biri olarak çağrılır.
//!
//! **Bilinçli v1 sınırlaması:** `nox_os_arg`in sınır dışı `i` İÇİN bir
//! istisna RAISE ETMEK YERİNE BOŞ bir `str` döndürmesi — `nox.os`/`nox.fs`
//! alt-fazının TASARIM kararı GEREĞİNCE (bkz. plan dosyası) HİÇBİR yeni
//! checker/codegen özel-durumu (Alt-Faz E/G'nin `genParseOrRaise`/
//! `genStrIndex`si GİBİ) GEREKTİRMEMESİ İÇİN — yalnızca `getenv`/dosya G/Ç
//! GİBİ GERÇEKTEN başarısız OLABİLEN işlemler (bkz. `stdlib/nox/os.nox`nin
//! KENDİSİ, sıradan `if`/`raise` İLE) istisna fırlatır.

const std = @import("std");
const wasm_host = @import("../wasm_host.zig");
const builtin = @import("builtin");
const http_client = @import("shim_util.zig");
/// v2.1.58: çıplak çekirdek (freestanding, wasm DEĞİL) de wasm32-freestanding gibi bellek içi ortam tablosu kullanır (OS ortamı yok).
const free_env = wasm_host.is_freestanding_wasm or http_client.bare_kernel;

const dupeToNoxStr = http_client.dupeToNoxStr;
const arc = @import("../alloc/arc.zig");
const abi_layout = @import("abi_layout");
const str_mod = @import("../str.zig");
const stdout_flush = @import("../stdout_flush.zig");

var g_argc: i64 = 0;
var g_argv: ?[*]const ?[*:0]const u8 = null;

export fn nox_os_init(argc: i32, argv: ?[*]const ?[*:0]const u8) callconv(.c) void {
    g_argc = argc;
    g_argv = argv;
    // v2.3.0 (spec §3.648): yalnız Nox yürütülebilirinin `$main`i buraya gelir (kütüphane/gömme/host-ABI gelmez) —
    // tanılanabilir yığın taşması + büyüyebilen fiber yığınları burada kurulur (masaüstü dışı hedeflerde no-op).
    stack_guard.installProcess();
}

const stack_guard = @import("../async_rt/stack_guard.zig");

// NOT: dört fonksiyondan ÜÇÜ (`arg_count`/`arg`/`exit`) `_raw` SONEKİYLE
// biter — `stdlib/nox/os.nox`nin AYNI KISA adlı bir sarmalayıcıya SAHİP
// olması (`arg_count()`/`arg(i)`/`exit(code)`) YÜZÜNDEN ZORUNLU: `module_
// loader.zig`nin mangleWith'i sarmalayıcıyı "nox_os_arg_count" gibi
// MANGLE EDER — extern def'in KENDİSİ bu isme SAHİP OLSAYDI (`_raw` SONEKİ
// OLMADAN), checker'ın `registerExternFunc`ı BUNU "fonksiyon zaten
// tanımlı" olarak REDDEDERDİ (BU HATA GERÇEKTEN YAPILDI VE YAKALANDI —
// bkz. stdlib fazı §J'nin doğrulama notu). `getenv`in kendisi "nox_os_
// getenv_raw" İSMİNİ ZATEN TAŞIDIĞINDAN (sarmalayıcı "nox_os_getenv"e
// mangle EDİLİR, FARKLI bir dize) bu çakışma yoktu; `has_env`in KISA adlı
// bir sarmalayıcısı hiç OLMADIĞINDAN o da ÇAKIŞMAZ.
export fn nox_os_arg_count_raw() callconv(.c) i64 {
    // Çıplak çekirdekte önyükleyici argv vermez: wasm32-freestanding gibi `arg(0)` = "nox".
    if (comptime http_client.bare_kernel) return if (g_argv == null) 1 else g_argc;
    return g_argc;
}

export fn nox_os_arg_raw(rt: ?*anyopaque, i: i64) callconv(.c) ?[*:0]u8 {
    if (comptime http_client.bare_kernel) {
        if (g_argv == null) return dupeToNoxStr(rt, if (i == 0) "nox" else "");
    }
    if (i < 0 or i >= g_argc) return dupeToNoxStr(rt, "");
    const argv = g_argv orelse return dupeToNoxStr(rt, "");
    const arg = argv[@intCast(i)] orelse return dupeToNoxStr(rt, "");
    return dupeToNoxStr(rt, std.mem.span(arg));
}

/// wasm32-freestanding (ADR-013): işletim sistemi ortamı yoktur; `set_var`/`getenv` modüle özel, başlangıçta BOŞ bir tabloyla çalışır (modül başına tek örnek).
const FreeEnv = struct {
    var map: std.StringHashMapUnmanaged([]u8) = .empty;

    fn get(name: []const u8) ?[]const u8 {
        return map.get(name);
    }

    fn set(name: []const u8, value: []const u8) void {
        const a = http_client.scratchAllocator();
        const v = a.dupe(u8, value) catch return;
        if (map.getPtr(name)) |slot| {
            a.free(slot.*);
            slot.* = v;
            return;
        }
        const k = a.dupe(u8, name) catch {
            a.free(v);
            return;
        };
        map.put(a, k, v) catch {
            a.free(k);
            a.free(v);
        };
    }
};

export fn nox_os_has_env(name: ?[*:0]const u8) callconv(.c) i32 {
    const n = name orelse return 0;
    if (comptime free_env) return if (FreeEnv.get(std.mem.span(n)) != null) 1 else 0;
    return if (std.c.getenv(n) != null) 1 else 0;
}

export fn nox_os_getenv_raw(rt: ?*anyopaque, name: ?[*:0]const u8) callconv(.c) ?[*:0]u8 {
    const n = name orelse return dupeToNoxStr(rt, "");
    if (comptime free_env) return dupeToNoxStr(rt, FreeEnv.get(std.mem.span(n)) orelse "");
    const v = std.c.getenv(n) orelse return dupeToNoxStr(rt, "");
    return dupeToNoxStr(rt, std.mem.span(v));
}

/// VAULT 1.4: ortam değişkeni numaralandırması — `AD=değer` biçiminde girdilerden oluşan bir `list[str]` döner
/// (POSIX `environ`, Windows ortam bloğu, wasm/çıplak çekirdekte bellek içi tablo). Boş/`=` ile başlayan adlar
/// (Windows'un `=C:` sürücü girdileri) atlanır.
const ENV_SLOT_SIZE = abi_layout.FIELD_SLOT_SIZE;
extern "kernel32" fn GetEnvironmentStringsA() callconv(.winapi) ?[*]u8;
extern "kernel32" fn FreeEnvironmentStringsA(block: [*]u8) callconv(.winapi) c_int;

fn envListFromEntries(rt: ?*anyopaque, entries: []const []const u8) ?*anyopaque {
    const raw = arc.nox_list_new(rt, entries.len, ENV_SLOT_SIZE) orelse return null;
    const bytes: [*]u8 = @ptrCast(raw);
    @as(*align(1) i64, @ptrCast(bytes)).* = @intCast(entries.len);
    @as(*align(1) i64, @ptrCast(bytes + 8)).* = @intCast(entries.len);
    for (entries, 0..) |entry, i| {
        const dup = dupeToNoxStr(rt, entry) orelse return null;
        const slot = abi_layout.listData(bytes) + ENV_SLOT_SIZE * i;
        @as(*align(1) i64, @ptrCast(slot)).* = @as(i64, @bitCast(@as(u64, @intFromPtr(dup))));
    }
    return @ptrCast(bytes);
}

fn envEntryValid(entry: []const u8) bool {
    const eq = std.mem.indexOfScalar(u8, entry, '=') orelse return false;
    return eq > 0;
}

export fn nox_os_environ_raw(rt: ?*anyopaque) callconv(.c) ?*anyopaque {
    const a = http_client.scratchAllocator();
    var entries: std.ArrayListUnmanaged([]const u8) = .empty;
    defer entries.deinit(a);
    var owned: std.ArrayListUnmanaged([]u8) = .empty;
    defer {
        for (owned.items) |o| a.free(o);
        owned.deinit(a);
    }
    if (comptime free_env) {
        var it = FreeEnv.map.iterator();
        while (it.next()) |kv| {
            const joined = std.fmt.allocPrint(a, "{s}={s}", .{ kv.key_ptr.*, kv.value_ptr.* }) catch return null;
            owned.append(a, joined) catch return null;
            entries.append(a, joined) catch return null;
        }
    } else if (builtin.os.tag == .windows) {
        const block = GetEnvironmentStringsA() orelse return envListFromEntries(rt, &.{});
        defer _ = FreeEnvironmentStringsA(block);
        var off: usize = 0;
        while (block[off] != 0) {
            const entry = std.mem.span(@as([*:0]const u8, @ptrCast(block + off)));
            if (envEntryValid(entry)) entries.append(a, entry) catch return null;
            off += entry.len + 1;
        }
    } else {
        const env = std.c.environ;
        var i: usize = 0;
        while (env[i]) |e| : (i += 1) {
            const entry = std.mem.span(e);
            if (envEntryValid(entry)) entries.append(a, entry) catch return null;
        }
    }
    return envListFromEntries(rt, entries.items);
}

export fn nox_os_exit_raw(code: i64) callconv(.c) noreturn {
    if (comptime http_client.bare_kernel) @import("../errors/handle.zig").exitProcess(code);
    wasm_host.exitProcess(@intCast(code));
}

// Faz III.5 (bkz. nox-teknik-spesifikasyon.md §3.69) — `setenv` bu Zig
// sürümünün `std.c`sinde YOK (`getenv`nin AKSİNE) — `runtime/foreign_
// bridge.zig`nin AYNI "std.c'de eksikse ham `extern \"c\" fn` bildir"
// deseniyle DOĞRUDAN bağlanır.
const setenv = if (free_env) struct {
    fn f(name: [*:0]const u8, value: [*:0]const u8, _: c_int) c_int {
        FreeEnv.set(std.mem.span(name), std.mem.span(value));
        return 0;
    }
}.f else struct {
    extern "c" fn setenv(name: [*:0]const u8, value: [*:0]const u8, overwrite: c_int) c_int;
}.setenv;
/// Faz LL.4 (bkz. nox-teknik-spesifikasyon.md §3.71): Windows'un MinGW
/// CRT'si `setenv`i (POSIX) DEĞİL, `_putenv_s`i (ISO C uyumlu isimlendirme)
/// sağlar — imzası da farklıdır (`overwrite` bayrağı YOK, HER ZAMAN
/// üzerine yazar, `nox_os_set_var_raw`nin zaten VARSAYDIĞI davranışla
/// AYNI).
extern "c" fn _putenv_s(name: [*:0]const u8, value: [*:0]const u8) c_int;

export fn nox_os_set_var_raw(name: ?[*:0]const u8, value: ?[*:0]const u8) callconv(.c) void {
    const n = name orelse return;
    const v = value orelse return;
    if (builtin.os.tag == .windows) {
        _ = _putenv_s(n, v);
    } else {
        _ = setenv(n, v, 1);
    }
}

export fn nox_os_current_dir_raw(rt: ?*anyopaque) callconv(.c) ?[*:0]u8 {
    if (comptime free_env) return dupeToNoxStr(rt, "/");
    var buf: [std.c.PATH_MAX]u8 = undefined;
    const result = std.c.getcwd(&buf, buf.len) orelse return dupeToNoxStr(rt, "");
    const z: [*:0]u8 = @ptrCast(result);
    return dupeToNoxStr(rt, std.mem.span(z));
}

/// Selfhost Aşama 5.0: `nox.os.write_stdout/write_stderr` — ham (tamponsuz, ikili güvenli) yazım. `print` tamponlu stdout'a yazar; sırayı korumak için
/// önce o boşaltılır (`nox.terminal.write_raw` ile aynı kural). `fd` yalnız 1 ya da 2. Başarı 0, hata -1. Çıplak çekirdekte (`bare_kernel`) desteklenmez (-1).
export fn nox_os_write_fd_raw(fd: i64, s: ?[*:0]const u8) callconv(.c) i64 {
    if (fd != 1 and fd != 2) return -1;
    const p = s orelse return 0;
    var bytes: []const u8 = str_mod.nox_str_slice(p);
    if (comptime http_client.bare_kernel) return -1;
    if (comptime wasm_host.is_freestanding_wasm) {
        _ = wasm_host.write(@intCast(fd), bytes.ptr, bytes.len);
        return 0;
    }
    stdout_flush.flushStdout();
    if (comptime builtin.os.tag == .windows) {
        const crt = struct {
            extern "c" fn _write(f: c_int, buf: [*]const u8, n: c_uint) c_int;
        };
        while (bytes.len > 0) {
            const chunk: c_uint = @intCast(@min(bytes.len, 1 << 30));
            const w = crt._write(@intCast(fd), bytes.ptr, chunk);
            if (w <= 0) return -1;
            bytes = bytes[@intCast(w)..];
        }
        return 0;
    }
    while (bytes.len > 0) {
        const w = std.c.write(@intCast(fd), bytes.ptr, bytes.len);
        if (w < 0) {
            if (std.posix.errno(w) == .INTR) continue;
            return -1;
        }
        bytes = bytes[@intCast(w)..];
    }
    return 0;
}

/// Selfhost Aşama 5.0: `nox.os.executable_path()` — çalışan ikilinin mutlak yolu (`noxc`nin `resolveResourceDirs`/`toolchainStamp` girdisi).
/// Bulunamazsa (wasm/çekirdek ya da işletim sistemi hatası) boş dize.
export fn nox_os_executable_path_raw(rt: ?*anyopaque) callconv(.c) ?[*:0]u8 {
    if (comptime free_env or builtin.os.tag == .wasi) return dupeToNoxStr(rt, "");
    var buf: [std.fs.max_path_bytes]u8 = undefined;
    const n = std.process.executablePath(std.Io.Threaded.global_single_threaded.io(), &buf) catch return dupeToNoxStr(rt, "");
    return dupeToNoxStr(rt, buf[0..n]);
}

/// Selfhost Aşama 6.4 (Windows): `noxc`nin `detectTurkishLocale` son adımı — Windows'ta kullanıcı arayüzü dilinin LANGID'i
/// (`GetUserDefaultUILanguage`); diğer tüm hedeflerde 0. Yalnız `selfhost/driver.nox` kullanır (stdlib API'si değildir).
export fn nox_os_ui_language_raw() callconv(.c) i64 {
    if (comptime builtin.os.tag != .windows) return 0;
    const Win32 = struct {
        extern "kernel32" fn GetUserDefaultUILanguage() callconv(.c) u16;
    };
    return Win32.GetUserDefaultUILanguage();
}

test "nox_os_ui_language_raw Windows disinda 0" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    try std.testing.expectEqual(@as(i64, 0), nox_os_ui_language_raw());
}

test "nox_os_executable_path_raw mutlak ve var olan bir yol doner" {
    if (comptime free_env or builtin.os.tag == .wasi) return error.SkipZigTest;
    const asap = @import("../alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    const p = nox_os_executable_path_raw(rt) orelse return error.Failed;
    defer str_mod.nox_str_release(rt, p);
    const slice = std.mem.sliceTo(p, 0);
    try std.testing.expect(slice.len > 0);
    try std.testing.expect(std.fs.path.isAbsolute(slice));
}

test "nox_os_write_fd_raw gecersiz fd'yi reddeder" {
    try std.testing.expectEqual(@as(i64, -1), nox_os_write_fd_raw(0, "x"));
    try std.testing.expectEqual(@as(i64, -1), nox_os_write_fd_raw(3, "x"));
    try std.testing.expectEqual(@as(i64, 0), nox_os_write_fd_raw(1, null));
}

test "Faz III.5: nox_os_set_var_raw ortam degiskenini gercekten ayarlar" {
    try std.testing.expectEqual(@as(i32, 0), nox_os_has_env("NOX_III5_TEST_VAR"));
    nox_os_set_var_raw("NOX_III5_TEST_VAR", "merhaba");
    try std.testing.expectEqual(@as(i32, 1), nox_os_has_env("NOX_III5_TEST_VAR"));

    const asap = @import("../alloc/asap.zig");
    const str = @import("../str.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    const v = nox_os_getenv_raw(rt, "NOX_III5_TEST_VAR") orelse return error.Failed;
    defer str.nox_str_release(rt, v);
    try std.testing.expectEqualStrings("merhaba", std.mem.sliceTo(v, 0));
}

test "Faz III.5: nox_os_current_dir_raw bos olmayan bir mutlak yol doner" {
    const asap = @import("../alloc/asap.zig");
    const str = @import("../str.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    const cwd = nox_os_current_dir_raw(rt) orelse return error.Failed;
    defer str.nox_str_release(rt, cwd);
    const slice = std.mem.sliceTo(cwd, 0);
    try std.testing.expect(slice.len > 0);
    // Faz LL.4 (bkz. nox-teknik-spesifikasyon.md §3.71): Windows'ta mutlak
    // yollar `/` İLE DEĞİL bir sürücü harfiyle (`C:\...`) BAŞLAR.
    if (builtin.os.tag == .windows) {
        try std.testing.expect(slice.len >= 2 and slice[1] == ':');
    } else {
        try std.testing.expect(slice[0] == '/');
    }
}

test "nox_os_environ_raw set_var ile eklenen degiskeni AD=deger olarak listeler" {
    const asap = @import("../alloc/asap.zig");
    const str = @import("../str.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    nox_os_set_var_raw("NOX_ENVIRON_TEST_VAR", "v=1");
    const list_ptr = nox_os_environ_raw(rt) orelse return error.Failed;
    const bytes: [*]u8 = @ptrCast(list_ptr);
    const count: usize = @intCast(@as(*align(1) i64, @ptrCast(bytes)).*);
    var seen = false;
    var i: usize = 0;
    while (i < count) : (i += 1) {
        const addr: usize = @intCast(@as(u64, @bitCast(@as(*align(1) i64, @ptrCast(abi_layout.listData(bytes) + ENV_SLOT_SIZE * i)).*)));
        const p: [*:0]u8 = @ptrFromInt(addr);
        defer str.nox_str_release(rt, p);
        if (std.mem.eql(u8, std.mem.sliceTo(p, 0), "NOX_ENVIRON_TEST_VAR=v=1")) seen = true;
    }
    arc.nox_list_release_raw(rt, list_ptr, ENV_SLOT_SIZE);
    try std.testing.expect(seen);
}
