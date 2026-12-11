//! `nox.http.configure`in süreç-geneli METİN ayarları (v2.9.0, Faz E4.1 + E4.3):
//!
//! - `handler_config` (E4.1, Aether 1.3): `serve_multicore*` fabrikası `(str) -> handler` imzalıysa her worker fabrikayı
//!   bu dizenin KENDİ `RuntimeState`indeki bir kopyasıyla çağırır (worker'lar ARC nesnesi paylaşmaz; bayt kopyası geçer).
//! - `too_large_body` / `too_large_content_type` (E4.3, Aether 2.4): `max_body_bytes` aşıldığında HTTP/1.1, HTTP/2 ve
//!   HTTP/3 sunucularının yazdığı 413 yanıtının gövdesi ve `Content-Type`ı. Boşken eski düz metin yanıt korunur.
//!
//! Değerler `ServeConfig` sayısal alanları gibi `serve*`tan ÖNCE yazılır; okuyan (worker açılışı, 413 yolu) kilit altında
//! kendi ayırıcısına kopyalar — kilit asla bir ağ yazımı/fiber askıya alınması boyunca tutulmaz.
const std = @import("std");
const str_mod = @import("../str.zig");
const SpinLock = @import("../async_rt/spinlock.zig").SpinLock;

pub const MAX_HANDLER_CONFIG: usize = 64 * 1024;
pub const MAX_TOO_LARGE_BODY: usize = 16 * 1024;
pub const MAX_CONTENT_TYPE: usize = 255;

fn Slot(comptime cap: usize) type {
    return struct {
        lock: SpinLock = .{},
        len: usize = 0,
        buf: [cap]u8 = undefined,

        const Self = @This();

        fn set(self: *Self, bytes: []const u8) bool {
            if (bytes.len > cap) return false;
            self.lock.lock();
            defer self.lock.unlock();
            @memcpy(self.buf[0..bytes.len], bytes);
            self.len = bytes.len;
            return true;
        }

        /// Kilit altında `gpa`ya kopyalar; boşsa ya da bellek yoksa null.
        fn dupe(self: *Self, gpa: std.mem.Allocator) ?[]u8 {
            self.lock.lock();
            defer self.lock.unlock();
            if (self.len == 0) return null;
            return gpa.dupe(u8, self.buf[0..self.len]) catch null;
        }

        fn toNoxStr(self: *Self, rt: ?*anyopaque) ?[*:0]u8 {
            self.lock.lock();
            defer self.lock.unlock();
            return str_mod.nox_str_from_bytes(rt, self.buf[0..self.len]);
        }
    };
}

var g_handler_config: Slot(MAX_HANDLER_CONFIG) = .{};
var g_too_large_body: Slot(MAX_TOO_LARGE_BODY) = .{};
var g_too_large_type: Slot(MAX_CONTENT_TYPE) = .{};

fn hasCtl(bytes: []const u8) bool {
    for (bytes) |b| {
        if (b < 0x20 or b == 0x7f) return true;
    }
    return false;
}

/// `configure(handler_config=...)`: 0 = çok uzun (64 KiB üstü), 1 = tamam.
export fn nox_http_config_set_handler_config_raw(s: ?[*:0]const u8) callconv(.c) i64 {
    const text = str_mod.nox_str_slice(s orelse return 0);
    return if (g_handler_config.set(text)) 1 else 0;
}

/// Worker açılışında (`emitListenServeTail` fabrika yolu): ayarlanan dizenin bu worker'ın `RuntimeState`inde yeni bir kopyası.
export fn nox_http_handler_config_get(rt: ?*anyopaque) callconv(.c) ?[*:0]u8 {
    return g_handler_config.toNoxStr(rt);
}

/// `configure(too_large_body=..., too_large_content_type=...)`: 0 = gövde çok uzun, 2 = içerik türü geçersiz (CR/LF/denetim
/// karakteri ya da 255 bayt üstü), 1 = tamam. Hata durumunda HİÇBİR ayar değişmez.
export fn nox_http_config_set_too_large_raw(body: ?[*:0]const u8, content_type: ?[*:0]const u8) callconv(.c) i64 {
    const b = str_mod.nox_str_slice(body orelse return 0);
    const t = str_mod.nox_str_slice(content_type orelse return 2);
    if (b.len > MAX_TOO_LARGE_BODY) return 0;
    if (t.len > MAX_CONTENT_TYPE or hasCtl(t)) return 2;
    _ = g_too_large_body.set(b);
    _ = g_too_large_type.set(t);
    return 1;
}

/// 413 yanıtının gövdesi ve türü (çağıran `free`ler). Özel gövde ayarlı değilse null: çağıran eski düz metin yanıtı yazar.
pub const TooLarge = struct {
    body: []u8,
    content_type: ?[]u8,

    pub fn contentType(self: TooLarge) []const u8 {
        return self.content_type orelse "text/plain; charset=utf-8";
    }

    pub fn free(self: TooLarge, gpa: std.mem.Allocator) void {
        gpa.free(self.body);
        if (self.content_type) |t| gpa.free(t);
    }
};

pub fn tooLarge(gpa: std.mem.Allocator) ?TooLarge {
    const body = g_too_large_body.dupe(gpa) orelse return null;
    return .{ .body = body, .content_type = g_too_large_type.dupe(gpa) };
}

test "http_serve_text: 413 ayarı ve sınırlar" {
    const gpa = std.testing.allocator;
    var s: Slot(4) = .{};
    try std.testing.expect(s.set("abcd"));
    try std.testing.expect(!s.set("abcde"));
    const d = s.dupe(gpa).?;
    defer gpa.free(d);
    try std.testing.expectEqualStrings("abcd", d);
    try std.testing.expect(hasCtl("a\r\nb"));
    try std.testing.expect(!hasCtl("application/json; charset=utf-8"));
}
