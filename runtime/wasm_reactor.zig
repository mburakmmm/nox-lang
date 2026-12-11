//! v2.9.0 (E4.4, Studio NOX-001): `wasm32-freestanding --reactor` — tarayıcı/gömücü için REAKTÖR modülü. `_start` yerine `_initialize` dışa açılır: üst düzey kodu
//! (`nox_lib_init`) BİR KEZ çalıştırır ve modül durumu (globaller, sınıf örnekleri) çağrılar arasında korunur. `@export def` işlevleri aynı adla WASM dışa aktarımı olur
//! (sarmalayıcıları kod üreteci yazar: `nox_wexp_<ad>`, `"wasm-export-name"` özniteliği).
//!
//! Host ayırıcısı `nox_reactor_alloc`/`nox_reactor_free` adını taşır: `nox_alloc`/`nox_free` çalışma zamanının kendi (rt parametreli) iç ayırıcısıdır.
//!
//! ABI (JS tarafı `runtime/wasm_host/wasm_host.mjs` `loadNoxReactor`):
//!   * `int` -> `i64` (JS `BigInt`), `float` -> `f64`, `bool` -> `i32` (0/1).
//!   * `str` parametresi: iki `i32` (işaretçi, bayt uzunluğu) — UTF-8 bayt dizisi doğrusal bellekte. Host `nox_reactor_alloc(n)` ile ayırır, çağrıdan sonra `nox_reactor_free` ile bırakır
//!     (modül baytları kopyalar, işaretçiyi tutmaz). Geçersiz UTF-8 çağrıyı `ValueError` ile reddeder.
//!   * `str` dönüşü: `i32` işaretçi -> `[u32 uzunluk (LE)][UTF-8 baytlar]` tamponu; sahibi host'tur (`nox_reactor_free`). Hata ya da bellek yetersizliğinde 0.
//!   * `None` dönüşü: dönüş değeri yok.
//!   * İstisna: dışa aktarım sıfır değer döner (`0`, `0.0`, `false`, 0 işaretçi) ve `nox_reactor_error()` `"Sınıf: ileti"` metnini aynı tampon biçiminde verir (yoksa 0; okununca
//!     temizlenir). `_initialize` sırasında yükselen istisna da böyle bildirilir.
//!
//! Durum: tek örnekli modülün host köprüsü (`g_rt`, `g_err`) — AGENTS §2.6'nın `wasm-host` dar istisnası (`project/global-state-allowlist.tsv`).
//! Dışa aktarımlar senkron çalışır; `spawn`/`await` varsayılan kipin iç içe çalıştırma benzetimiyle tamamlanır. `--asyncify`/`--threads` ile reaktör YOKTUR (sürücü reddeder):
//! host'a askıya alma bir sürücü kökü gerektirir.

const std = @import("std");
const asap = @import("alloc/asap.zig");
const errors_handle = @import("errors/handle.zig");
const str_mod = @import("str.zig");
const dispatch_registry = @import("alloc/dispatch_registry.zig");
const abi_ptr = @import("abi_ptr.zig");
const abi_layout = @import("abi_layout");

const ba = std.heap.wasm_allocator;

/// Derlenmiş modülün üst düzey kodu (kod üreteci `lib_split` kipinde yazar; Nox IR'ında işaretçiler 64-bit sözcüktür). Zayıf: reaktör olmayan modülde tanımsızdır
/// ve `_initialize` dışa açılmadığından hiç çağrılmaz.
const nox_lib_init = @extern(?*const fn (u64) callconv(.c) void, .{ .name = "nox_lib_init", .linkage = .weak });
extern fn nox_os_init(argc: i32, argv: ?[*]const ?[*:0]const u8) void;

var g_rt: ?*anyopaque = null;
var g_err: ?[]u8 = null;
var g_argv0 = [_]?[*:0]const u8{ "nox", null };

// ---- Host bellek yönetimi ---------------------------------------------------------------------------------------------------------------------------------------

/// `n` baytlık tampon (8 baytlık gizli boyut başlığından sonra). Başarısızlıkta 0.
export fn nox_reactor_alloc(n: u32) callconv(.c) u32 {
    const total = @as(usize, n) + 8;
    const mem = ba.alignedAlloc(u8, .@"8", total) catch return 0;
    std.mem.writeInt(u64, mem[0..8], total, .little);
    return @intCast(@intFromPtr(mem.ptr) + 8);
}

/// `nox_reactor_alloc` ya da bir dışa aktarımın döndürdüğü tamponu bırakır (0 zararsız).
export fn nox_reactor_free(p: u32) callconv(.c) void {
    if (p == 0) return;
    const base: [*]align(8) u8 = @ptrFromInt(@as(usize, p) - 8);
    const total: usize = @intCast(std.mem.readInt(u64, base[0..8], .little));
    ba.free(base[0..total]);
}

/// `[u32 uzunluk][baytlar]` tamponu (host `nox_reactor_free` ile bırakır). Başarısızlıkta 0.
fn packBytes(bytes: []const u8) u32 {
    const p = nox_reactor_alloc(@intCast(bytes.len + 4));
    if (p == 0) return 0;
    const dst: [*]u8 = @ptrFromInt(@as(usize, p));
    std.mem.writeInt(u32, dst[0..4], @intCast(bytes.len), .little);
    @memcpy(dst[4 .. 4 + bytes.len], bytes);
    return p;
}

fn setError(msg: []const u8) void {
    clearError();
    g_err = ba.dupe(u8, msg) catch null;
}

fn clearError() void {
    if (g_err) |e| ba.free(e);
    g_err = null;
}

/// Son hatanın metni (`[u32 uzunluk][UTF-8]`, sahibi host) ya da 0; okununca temizlenir.
export fn nox_reactor_error() callconv(.c) u32 {
    const e = g_err orelse return 0;
    const p = packBytes(e);
    clearError();
    return p;
}

// ---- Yaşam döngüsü ----------------------------------------------------------------------------------------------------------------------------------------------

/// Reaktör girişi: çalışma zamanını kurar ve üst düzey kodu bir kez çalıştırır (ikinci çağrı etkisiz).
export fn _initialize() callconv(.c) void {
    if (g_rt != null) return;
    const rt = asap.nox_runtime_init() orelse {
        setError("MemoryError: the Nox runtime could not be initialized");
        return;
    };
    g_rt = rt;
    nox_os_init(1, @ptrCast(&g_argv0));
    const init = nox_lib_init orelse {
        setError("RuntimeError: this module was not built with --reactor");
        return;
    };
    init(@intFromPtr(rt));
    _ = takePending(rt);
}

// ---- Kod üretecinin sarmalayıcılarının çağırdığı ilkeller (yalnız 64/32-bit tamsayı imzalı: wasm32 işaretçi uyarlama tablosu gerekmez) --------------------------------

/// Dışa aktarım başı: önceki hatayı temizler ve çalışma zamanını döner; `_initialize` çağrılmadıysa 0 (hata kaydedilir).
export fn nox_reactor_enter() callconv(.c) u64 {
    clearError();
    const rt = g_rt orelse {
        setError("RuntimeError: call _initialize() before calling an exported function");
        return 0;
    };
    return @intFromPtr(rt);
}

/// Host'un UTF-8 baytlarından yeni bir Nox `str` (sahibi sarmalayıcı; çağrıdan sonra bırakır). Geçersiz UTF-8 ya da bellek yetersizliğinde 0 (hata kaydedilir).
export fn nox_reactor_str_in(rt: u64, p: u32, n: u32) callconv(.c) u64 {
    const bytes: []const u8 = if (n == 0) "" else @as([*]const u8, @ptrFromInt(@as(usize, p)))[0..n];
    if (!std.unicode.utf8ValidateSlice(bytes)) {
        setError("ValueError: a str argument is not valid UTF-8");
        return 0;
    }
    const s = str_mod.nox_str_from_bytes(@ptrFromInt(@as(usize, @intCast(rt))), bytes) orelse {
        setError("MemoryError: out of memory");
        return 0;
    };
    return @intFromPtr(s);
}

/// Nox `str` sonucunu host tamponuna kopyalar ve `str`yi bırakır. `s == 0` ise 0.
export fn nox_reactor_str_out(rt: u64, s: u64) callconv(.c) u32 {
    if (s == 0) return 0;
    const sp: [*:0]u8 = @ptrFromInt(@as(usize, @intCast(s)));
    const rtp: ?*anyopaque = @ptrFromInt(@as(usize, @intCast(rt)));
    const p = packBytes(str_mod.nox_str_slice(sp));
    if (p == 0) setError("MemoryError: out of memory");
    str_mod.nox_str_release(rtp, sp);
    return p;
}

/// Çağrıdan sonra: bekleyen istisna varsa alınır, `"Sınıf: ileti"` olarak kaydedilir ve 1 döner; yoksa 0.
export fn nox_reactor_fail(rt: u64) callconv(.c) u32 {
    return if (takePending(@ptrFromInt(@as(usize, @intCast(rt))))) 1 else 0;
}

fn takePending(rt: ?*anyopaque) bool {
    if (errors_handle.nox_exception_pending(rt) == 0) return false;
    const exc = errors_handle.nox_exception_take(rt) orelse {
        setError("Exception: unknown error");
        return true;
    };
    var name: []const u8 = "Exception";
    const w: [*]const i64 = @ptrCast(@alignCast(exc));
    if (w[0] == errors_handle.TRAP_TAG_OVERFLOW) {
        setError("OverflowError: integer overflow");
        return true;
    }
    if (dispatch_registry.classNameFn()) |f| name = std.mem.span(abi_ptr.cstr(f(abi_ptr.arg(rt), w[0], abi_ptr.arg(exc))));
    const base: [*]const u8 = @ptrCast(exc);
    const slot: *align(1) const i64 = @ptrCast(base + abi_layout.TAG_SIZE + abi_layout.VTABLE_PTR_SIZE);
    const mp: usize = @intCast(@as(u64, @bitCast(slot.*)));
    const msg: []const u8 = if (mp == 0) "" else str_mod.nox_str_slice(@as([*:0]const u8, @ptrFromInt(mp)));
    clearError();
    g_err = std.fmt.allocPrint(ba, "{s}: {s}", .{ name, msg }) catch null;
    if (dispatch_registry.classReleaseFn()) |rf| rf(abi_ptr.arg(rt), w[0], abi_ptr.arg(exc));
    return true;
}

test "wasm_reactor: nox_alloc/nox_free ve paketlenmiş tampon" {
    if (comptime !@import("builtin").cpu.arch.isWasm()) return error.SkipZigTest;
    const p = packBytes("héllo");
    try std.testing.expect(p != 0);
    const dst: [*]const u8 = @ptrFromInt(@as(usize, p));
    try std.testing.expectEqual(@as(u32, 6), std.mem.readInt(u32, dst[0..4], .little));
    nox_reactor_free(p);
}
