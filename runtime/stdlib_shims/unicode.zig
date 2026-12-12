//! `nox.unicode` Zig kabuğu (TODO 8.7): Unicode normalizasyonu. Algoritma `../unicode_norm.zig`dedir.
//!
//! Performans (P0.6): quick-check `yes` (saf ASCII dahil) ise girdi tek tahsisle kopyalanır; tam yolun karalama
//! tamponları önce yığındaki sabit bir tampondan alınır (kısa dizelerde `page_allocator` mmap/munmap'ı yok), taşarsa
//! `page_allocator`a düşer. Durum çağrılar arasında paylaşılmaz (İlke #6).

const std = @import("std");
const str_mod = @import("../str.zig");
const norm = @import("../unicode_norm.zig");

/// Yığın karalama tamponu: ~600 baytlık girdiye kadar (u32 kod noktaları + UTF-8 çıktı) yığın taşması/tahsis yok.
const STACK_SCRATCH = 4096;

fn formOf(form: i64) norm.Form {
    return switch (form) {
        1 => .nfd,
        2 => .nfkc,
        3 => .nfkd,
        else => .nfc,
    };
}

fn dupStr(rt: ?*anyopaque, bytes: []const u8) ?[*:0]u8 {
    const buf = str_mod.nox_str_alloc_buf(rt, bytes.len) orelse return null;
    @memcpy(buf[0..bytes.len], bytes);
    return @ptrCast(buf);
}

/// `form`: 0=NFC, 1=NFD, 2=NFKC, 3=NFKD. Bellek yetersizse girdinin kopyasını döner.
export fn nox_unicode_normalize_raw(rt: ?*anyopaque, s: ?[*:0]const u8, form: i64) callconv(.c) ?[*:0]u8 {
    const slice = str_mod.nox_str_slice(s orelse return null);
    const f = formOf(form);
    if (norm.quickCheck(slice, f) == .yes) return dupStr(rt, slice);
    var sfa = std.heap.stackFallback(STACK_SCRATCH, std.heap.page_allocator);
    const a = sfa.get();
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(a);
    norm.normalizeFull(a, slice, f, &out) catch return dupStr(rt, slice); // quick-check yukarıda yapıldı (iki kez taranmaz)
    return dupStr(rt, out.items);
}

test "nox_unicode_normalize_raw modülü derlenir" {
    _ = norm;
}
