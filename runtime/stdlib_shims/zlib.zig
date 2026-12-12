//! `nox.zlib` Zig kabuğu (v2.2.63, Prism): zlib (RFC 1950) ve ham deflate (RFC 1951) kapları + `crc32` (IEEE 802.3) ve `adler32` (RFC 1950) sağlama toplamları.
//!
//! Sıkıştırma/açma `gzip.zig`nin kap biçimli yolunu (`compressWith`/`decompressWith`: Zig `std.compress.flate`, gerektiğinde büyük yığınlı iş parçacığı / çıplak çekirdek
//! mini-fiber'ı; WASM/Windows/mobil/çıplak çekirdek dahil TÜM hedefler) kullanır — libdeflate yolu yoktur (yalnızca gzip kabı için eklenmişti). Sağlama toplamları saf Zig'dir
//! (Adler-32: `std.hash`; CRC-32: aşağıdaki `crc32Raw` — aarch64 `crc32x` / slice-by-16). İkili veri `nox.gzip` ile aynı biçimde `list[int]` (her eleman 0-255) taşınır.
//! Hata sinyali `nox.gzip` ile aynı "last_op_ok" desenidir (iş parçacığı-yerel bayrak).

const std = @import("std");
const scratch_util = @import("shim_util.zig");
const gzip = @import("gzip.zig");
const str_mod = @import("../str.zig");

const LastOkSlot = scratch_util.TlsSlot(bool, true);

pub export fn nox_zlib_last_op_ok() i64 {
    return if (LastOkSlot.value) 1 else 0;
}

fn containerOf(kind: i64) ?gzip.Container {
    return switch (kind) {
        0 => .raw,
        1 => .zlib,
        else => null,
    };
}

/// `kind`: 0 = ham deflate (RFC 1951), 1 = zlib (RFC 1950).
pub export fn nox_zlib_compress_raw(rt: ?*anyopaque, list_ptr: ?*anyopaque, kind: i64) ?*anyopaque {
    const container = containerOf(kind) orelse {
        LastOkSlot.value = false;
        return gzip.buildIntList(rt, &.{});
    };
    const bytes = gzip.readIntListAsBytes(list_ptr) orelse {
        LastOkSlot.value = false;
        return gzip.buildIntList(rt, &.{});
    };
    defer scratch_util.scratchAllocator().free(bytes);
    const out = gzip.compressWith(scratch_util.scratchAllocator(), bytes, container) catch {
        LastOkSlot.value = false;
        return gzip.buildIntList(rt, &.{});
    };
    defer scratch_util.scratchAllocator().free(out);
    LastOkSlot.value = true;
    return gzip.buildIntList(rt, out);
}

pub export fn nox_zlib_decompress_raw(rt: ?*anyopaque, list_ptr: ?*anyopaque, kind: i64) ?*anyopaque {
    const container = containerOf(kind) orelse {
        LastOkSlot.value = false;
        return gzip.buildIntList(rt, &.{});
    };
    const bytes = gzip.readIntListAsBytes(list_ptr) orelse {
        LastOkSlot.value = false;
        return gzip.buildIntList(rt, &.{});
    };
    defer scratch_util.scratchAllocator().free(bytes);
    const out = gzip.decompressWith(scratch_util.scratchAllocator(), bytes, container) catch {
        LastOkSlot.value = false;
        return gzip.buildIntList(rt, &.{});
    };
    defer scratch_util.scratchAllocator().free(out);
    LastOkSlot.value = true;
    return gzip.buildIntList(rt, out);
}

// ---------------------------------------------------------------------------
// Hızlı CRC-32 (IEEE 802.3 / zlib, yansıtılmış polinom 0xEDB88320) — v2.2.154.
//
// `std.hash.Crc32` bayt-başına tek tablo araması yapar (~0,5 GB/sn); perf süiti `zlib_crc32_4mb_x10`
// Python'dan ~79x yavaştı. İki yol, ikisi de bit-birebir zlib `crc32()` ile aynı:
//   * aarch64 + CRC uzantısı (derleme zamanında biliniyorsa doğrudan; Linux/Android'de çalışma zamanında
//     `getauxval(AT_HWCAP) & HWCAP_CRC32`): `crc32x` komutu, 3 bağımsız akış + GF(2) kaydırmayla birleştirme.
//   * diğer TÜM hedefler (x86_64, riscv64, wasm, freestanding, Windows, CRC'siz aarch64): slice-by-16 tablo.
// Durum burada "iç" (ters çevrilmiş) CRC'dir: `state = ~crc`; ön/son ters çevirme yalnızca `crc32Raw`da.
// ---------------------------------------------------------------------------

const builtin = @import("builtin");

const crc_poly: u32 = 0xEDB88320;

const crc_tables: [16][256]u32 = blk: {
    @setEvalBranchQuota(100_000);
    var t: [16][256]u32 = undefined;
    for (0..256) |i| {
        var c: u32 = @intCast(i);
        for (0..8) |_| c = if (c & 1 != 0) (c >> 1) ^ crc_poly else c >> 1;
        t[0][i] = c;
    }
    for (1..16) |k| {
        for (0..256) |i| t[k][i] = (t[k - 1][i] >> 8) ^ t[0][t[k - 1][i] & 0xFF];
    }
    break :blk t;
};

/// Slice-by-16 yazılım yolu (iç durum üzerinde).
fn crc32Soft(state_in: u32, bytes: []const u8) u32 {
    const t = &crc_tables;
    var s = state_in;
    var p = bytes;
    while (p.len >= 16) {
        const a = std.mem.readInt(u32, p[0..4], .little) ^ s;
        const b = std.mem.readInt(u32, p[4..8], .little);
        const c = std.mem.readInt(u32, p[8..12], .little);
        const d = std.mem.readInt(u32, p[12..16], .little);
        s = t[15][a & 0xFF] ^ t[14][(a >> 8) & 0xFF] ^ t[13][(a >> 16) & 0xFF] ^ t[12][a >> 24] ^
            t[11][b & 0xFF] ^ t[10][(b >> 8) & 0xFF] ^ t[9][(b >> 16) & 0xFF] ^ t[8][b >> 24] ^
            t[7][c & 0xFF] ^ t[6][(c >> 8) & 0xFF] ^ t[5][(c >> 16) & 0xFF] ^ t[4][c >> 24] ^
            t[3][d & 0xFF] ^ t[2][(d >> 8) & 0xFF] ^ t[1][(d >> 16) & 0xFF] ^ t[0][d >> 24];
        p = p[16..];
    }
    for (p) |byte| s = (s >> 8) ^ t[0][(s ^ byte) & 0xFF];
    return s;
}

/// GF(2)[x] mod P çarpımı (yansıtılmış gösterim; zlib `multmodp`).
fn crcMulModP(a: u32, b_in: u32) u32 {
    var m: u32 = @as(u32, 1) << 31;
    var p: u32 = 0;
    var b = b_in;
    while (true) {
        if (a & m != 0) {
            p ^= b;
            if (a & (m - 1) == 0) break;
        }
        m >>= 1;
        b = if (b & 1 != 0) (b >> 1) ^ crc_poly else b >> 1;
    }
    return p;
}

/// x^(8*n) mod P (yansıtılmış) — derleme zamanında kare-çarp ile.
fn crcXPow8n(comptime n: u64) u32 {
    @setEvalBranchQuota(1_000_000);
    var result: u32 = @as(u32, 1) << 31; // x^0
    var base: u32 = @as(u32, 1) << 30; // x^1
    var e: u64 = 8 * n;
    while (e != 0) : (e >>= 1) {
        if (e & 1 != 0) result = crcMulModP(result, base);
        base = crcMulModP(base, base);
    }
    return result;
}

const has_aarch64_crc_comptime = builtin.cpu.arch == .aarch64 and std.Target.aarch64.featureSetHas(builtin.cpu.features, .crc);
const aarch64_runtime_probe = builtin.cpu.arch == .aarch64 and !has_aarch64_crc_comptime and builtin.os.tag == .linux;

inline fn hwCrc32x(s: u32, v: u64) u32 {
    return asm (".arch_extension crc\n\tcrc32x %[out:w], %[s:w], %[v:x]"
        : [out] "=r" (-> u32),
        : [s] "r" (s),
          [v] "r" (v),
    );
}

inline fn hwCrc32b(s: u32, v: u8) u32 {
    return asm (".arch_extension crc\n\tcrc32b %[out:w], %[s:w], %[v:w]"
        : [out] "=r" (-> u32),
        : [s] "r" (s),
          [v] "r" (@as(u32, v)),
    );
}

/// 3 akışlı blok boyu (akış başına bayt). 3 bağımsız `crc32x` zinciri komut gecikmesini (3 çevrim) gizler.
const hw_lane: usize = 8192;
const hw_shift_1: u32 = crcXPow8n(hw_lane);
const hw_shift_2: u32 = crcXPow8n(2 * hw_lane);

fn crc32HwSerial(state_in: u32, bytes: []const u8) u32 {
    var s = state_in;
    var p = bytes;
    while (p.len >= 32) {
        s = hwCrc32x(s, std.mem.readInt(u64, p[0..8], .little));
        s = hwCrc32x(s, std.mem.readInt(u64, p[8..16], .little));
        s = hwCrc32x(s, std.mem.readInt(u64, p[16..24], .little));
        s = hwCrc32x(s, std.mem.readInt(u64, p[24..32], .little));
        p = p[32..];
    }
    while (p.len >= 8) {
        s = hwCrc32x(s, std.mem.readInt(u64, p[0..8], .little));
        p = p[8..];
    }
    for (p) |byte| s = hwCrc32b(s, byte);
    return s;
}

fn crc32Hw(state_in: u32, bytes: []const u8) u32 {
    var s = state_in;
    var p = bytes;
    while (p.len >= 3 * hw_lane) {
        var a = s;
        var b: u32 = 0;
        var c: u32 = 0;
        var i: usize = 0;
        while (i < hw_lane) : (i += 8) {
            a = hwCrc32x(a, std.mem.readInt(u64, p[i..][0..8], .little));
            b = hwCrc32x(b, std.mem.readInt(u64, p[hw_lane + i ..][0..8], .little));
            c = hwCrc32x(c, std.mem.readInt(u64, p[2 * hw_lane + i ..][0..8], .little));
        }
        // crc(A||B||C) = A·x^(16K) ⊕ B·x^(8K) ⊕ C  (iç durum doğrusal)
        s = crcMulModP(a, hw_shift_2) ^ crcMulModP(b, hw_shift_1) ^ c;
        p = p[3 * hw_lane ..];
    }
    return crc32HwSerial(s, p);
}

/// Linux/Android aarch64: `AT_HWCAP & HWCAP_CRC32`, `/proc/self/auxv`dan HAM sistem çağrılarıyla okunur.
/// libc `getauxval` bilerek kullanılmaz (yeni bir ayrılmış libc sembolü getirirdi); önbellek de yok (İlke #6) —
/// bu yüzden yalnız `hw_probe_min` ve üstü girdilerde çağrılır (yoklama ~birkaç µs, yazılım yolunun yanında ihmal edilir).
/// Okunamazsa (seccomp, /proc yok) `false` → doğru yazılım yolu.
fn aarch64HasCrcRuntime() bool {
    if (!aarch64_runtime_probe) return false;
    const linux = std.os.linux;
    const AT_NULL: u64 = 0;
    const AT_HWCAP: u64 = 16;
    const HWCAP_CRC32: u64 = 1 << 7;
    const rc = linux.openat(linux.AT.FDCWD, "/proc/self/auxv", .{ .ACCMODE = .RDONLY, .CLOEXEC = true }, 0);
    if (linux.errno(rc) != .SUCCESS) return false;
    const fd: i32 = @intCast(rc);
    defer _ = linux.close(fd);
    var buf: [4096]u8 align(8) = undefined;
    var got: usize = 0;
    while (got < buf.len) {
        const n = linux.read(fd, buf[got..].ptr, buf.len - got);
        if (linux.errno(n) != .SUCCESS or n == 0) break;
        got += n;
    }
    var i: usize = 0;
    while (i + 16 <= got) : (i += 16) {
        const key = std.mem.readInt(u64, buf[i..][0..8], .little);
        if (key == AT_NULL) break;
        if (key == AT_HWCAP) return std.mem.readInt(u64, buf[i + 8 ..][0..8], .little) & HWCAP_CRC32 != 0;
    }
    return false;
}

const hw_probe_min: usize = 256 * 1024;

/// v2.9.11 (F6.3): libdeflate bağlanan hedeflerde (macOS/Linux, `gzip.zig`nin `use_libdeflate` koşulu) büyük girdiler libdeflate'in CRC-32'sine gider:
/// çalışma zamanında seçilen PMULL (ARMv8 crypto) / PCLMULQDQ-AVX katlamalı yol, `crc32x` üç-şeritli yoldan ~1.5x hızlı. Sözleşme zlib ile aynı.
const use_libdeflate_crc = (builtin.os.tag == .macos or builtin.os.tag == .linux) and !builtin.abi.isAndroid() and !builtin.cpu.arch.isWasm();
const ld_crc = if (use_libdeflate_crc) struct {
    extern fn libdeflate_crc32(crc: u32, buf: ?*const anyopaque, len: usize) u32;
} else struct {};
const ld_crc_min: usize = 4096;

/// zlib `crc32(prev, buf, len)` ile bit-birebir aynı (nihai CRC girer, nihai CRC çıkar).
pub fn crc32Raw(prev: u32, bytes: []const u8) u32 {
    if (comptime use_libdeflate_crc) {
        if (bytes.len >= ld_crc_min) return ld_crc.libdeflate_crc32(prev, bytes.ptr, bytes.len);
    }
    const s = ~prev;
    if (has_aarch64_crc_comptime) return ~crc32Hw(s, bytes);
    if (aarch64_runtime_probe and bytes.len >= hw_probe_min and aarch64HasCrcRuntime()) return ~crc32Hw(s, bytes);
    return ~crc32Soft(s, bytes);
}

/// `prev` önceki (nihai) CRC-32'dir; `0` yeni bir toplam başlatır (zlib `crc32(prev, ...)` ile aynı sözleşme). Geçersiz bayt listesi → `last_op_ok` düşer, `prev` döner.
fn crc32Update(prev: i64, bytes: []const u8) i64 {
    return @intCast(crc32Raw(@truncate(@as(u64, @bitCast(prev))), bytes));
}

/// `prev` önceki Adler-32'dir; `1` yeni bir toplam başlatır (zlib `adler32(prev, ...)`).
fn adler32Update(prev: i64, bytes: []const u8) i64 {
    var h = std.hash.Adler32{ .adler = @truncate(@as(u64, @bitCast(prev))) };
    h.update(bytes);
    return @intCast(h.adler);
}

pub export fn nox_zlib_crc32_raw(list_ptr: ?*anyopaque, prev: i64) i64 {
    const bytes = gzip.readIntListAsBytes(list_ptr) orelse {
        LastOkSlot.value = false;
        return prev;
    };
    defer scratch_util.scratchAllocator().free(bytes);
    LastOkSlot.value = true;
    return crc32Update(prev, bytes);
}

pub export fn nox_zlib_adler32_raw(list_ptr: ?*anyopaque, prev: i64) i64 {
    const bytes = gzip.readIntListAsBytes(list_ptr) orelse {
        LastOkSlot.value = false;
        return prev;
    };
    defer scratch_util.scratchAllocator().free(bytes);
    LastOkSlot.value = true;
    return adler32Update(prev, bytes);
}

pub export fn nox_zlib_crc32_str_raw(s: ?[*:0]const u8, prev: i64) i64 {
    // O(1) uzunluk str başlığından (gömülü NUL'lu ikili str'ler de tam hesaplanır; `std.mem.span` taraması yok).
    const text = str_mod.nox_str_slice(s orelse return prev);
    LastOkSlot.value = true;
    return crc32Update(prev, text);
}

pub export fn nox_zlib_adler32_str_raw(s: ?[*:0]const u8, prev: i64) i64 {
    const text = str_mod.nox_str_slice(s orelse return prev);
    LastOkSlot.value = true;
    return adler32Update(prev, text);
}

test "crc32/adler32: bilinen degerler ve parcali hesaplama" {
    try std.testing.expectEqual(@as(i64, 0xCBF43926), crc32Update(0, "123456789"));
    try std.testing.expectEqual(@as(i64, 0), crc32Update(0, ""));
    const part1 = crc32Update(0, "1234");
    try std.testing.expectEqual(@as(i64, 0xCBF43926), crc32Update(part1, "56789"));
    try std.testing.expectEqual(@as(i64, 0x091E01DE), adler32Update(1, "123456789"));
    try std.testing.expectEqual(@as(i64, 1), adler32Update(1, ""));
    const a1 = adler32Update(1, "12345");
    try std.testing.expectEqual(@as(i64, 0x091E01DE), adler32Update(a1, "6789"));
}

test "crc32 hizli yol: bilinen vektorler (zlib/IEEE)" {
    try std.testing.expectEqual(@as(u32, 0xCBF43926), crc32Raw(0, "123456789"));
    try std.testing.expectEqual(@as(u32, 0x414FA339), crc32Raw(0, "The quick brown fox jumps over the lazy dog"));
    try std.testing.expectEqual(@as(u32, 0xE8B7BE43), crc32Raw(0, "a"));
    try std.testing.expectEqual(@as(u32, 0x352441C2), crc32Raw(0, "abc"));
    try std.testing.expectEqual(@as(u32, 0), crc32Raw(0, ""));
    const zeros = [_]u8{0} ** 32;
    try std.testing.expectEqual(@as(u32, 0x190A55AD), crc32Raw(0, &zeros));
    const ones = [_]u8{0xFF} ** 32;
    try std.testing.expectEqual(@as(u32, 0xFF6CAB0B), crc32Raw(0, &ones));
    // crc32 x^(8n) kaydırması: crc(A||B) = shift(crc(A)) ^ crc(B) (iç durumda)
    try std.testing.expectEqual(crcMulModP(@as(u32, 1) << 31, 0x12345678), 0x12345678);
}

test "crc32 hizli yol: slice-by-16 ve donanim yolu std referansla bit-birebir (blok sinirlari, hizasiz)" {
    const a = std.testing.allocator;
    const n = 3 * hw_lane * 2 + 777;
    const buf = try a.alloc(u8, n);
    defer a.free(buf);
    var prng = std.Random.DefaultPrng.init(0x6e6f78);
    prng.random().bytes(buf);
    const lens = [_]usize{ 0, 1, 7, 8, 15, 16, 17, 31, 32, 33, 63, 64, 65, 1000, 3 * hw_lane - 1, 3 * hw_lane, 3 * hw_lane + 1, 3 * hw_lane + 9, 6 * hw_lane, n - 8 };
    const hw_ok = has_aarch64_crc_comptime or (aarch64_runtime_probe and aarch64HasCrcRuntime());
    for ([_]usize{ 0, 1, 3, 7 }) |off| {
        for (lens) |len| {
            if (off + len > n) continue;
            const data = buf[off..][0..len];
            const want = std.hash.Crc32.hash(data);
            try std.testing.expectEqual(want, crc32Raw(0, data));
            try std.testing.expectEqual(want, ~crc32Soft(0xFFFF_FFFF, data));
            if (hw_ok) try std.testing.expectEqual(want, ~crc32Hw(0xFFFF_FFFF, data));
            // parçalı devam: zlib `crc32(crc32(0, A), B)`
            const cut = len / 3;
            try std.testing.expectEqual(want, crc32Raw(crc32Raw(0, data[0..cut]), data[cut..]));
        }
    }
}

test "zlib ve ham deflate kaplari gidis-donus yapar, zlib basligi dogru, bozuk veri reddedilir" {
    const a = std.testing.allocator;
    const data = "nox.zlib " ** 400;
    for ([_]gzip.Container{ .raw, .zlib }) |c| {
        const z = try gzip.compressWith(a, data, c);
        defer a.free(z);
        try std.testing.expect(z.len < data.len);
        if (c == .zlib) {
            // CMF=0x78 (deflate, 32K pencere); (CMF*256+FLG) % 31 == 0
            try std.testing.expectEqual(@as(u8, 0x78), z[0]);
            try std.testing.expectEqual(@as(u32, 0), (@as(u32, z[0]) * 256 + z[1]) % 31);
            // Adler-32 son 4 bayt (büyük bayt sıralı)
            try std.testing.expectEqual(std.hash.Adler32.hash(data), std.mem.readInt(u32, z[z.len - 4 ..][0..4], .big));
        }
        const back = try gzip.decompressWith(a, z, c);
        defer a.free(back);
        try std.testing.expectEqualSlices(u8, data, back);
        if (gzip.decompressWith(a, z[0 .. z.len / 2], c)) |bad| {
            a.free(bad);
            return error.TestExpectedError;
        } else |_| {}
    }
    const empty = try gzip.compressWith(a, "", .zlib);
    defer a.free(empty);
    const back0 = try gzip.decompressWith(a, empty, .zlib);
    defer a.free(back0);
    try std.testing.expectEqual(@as(usize, 0), back0.len);
}

test "zlib kabi: bozuk baslik, bozuk Adler-32 ve kesik akis her hedefte reddedilir (libdeflate yolu dahil)" {
    const a = std.testing.allocator;
    const data = "zlib container checks " ** 100;
    const z = try gzip.compressWith(a, data, .zlib);
    defer a.free(z);
    for ([_]usize{ 0, 1 }) |i| { // CMF/FLG bozulur
        const bad = try a.dupe(u8, z);
        defer a.free(bad);
        bad[i] ^= 0x55;
        if (gzip.decompressWith(a, bad, .zlib)) |o| {
            a.free(o);
            return error.BadHeaderAccepted;
        } else |_| {}
    }
    const bad_sum = try a.dupe(u8, z);
    defer a.free(bad_sum);
    bad_sum[bad_sum.len - 1] ^= 0xFF;
    if (gzip.decompressWith(a, bad_sum, .zlib)) |o| {
        a.free(o);
        return error.BadChecksumAccepted;
    } else |_| {}
    var cut: usize = 0;
    while (cut < z.len) : (cut += 1) {
        if (gzip.decompressWith(a, z[0..cut], .zlib)) |o| {
            a.free(o);
            return error.TruncatedAccepted;
        } else |_| {}
    }
}

test "v2.9.11: büyük girdide CRC-32 (libdeflate yolu) yazılım yoluyla aynı ve parçalı hesaplama tutarlı" {
    const a = std.testing.allocator;
    const buf = try a.alloc(u8, 300_000);
    defer a.free(buf);
    for (buf, 0..) |*b, k| b.* = @truncate(k *% 2654435761 >> 7);
    for ([_]usize{ 4095, 4096, 4097, 65_537, 300_000 }) |n| {
        const want = ~crc32Soft(~@as(u32, 0), buf[0..n]);
        try std.testing.expectEqual(want, crc32Raw(0, buf[0..n]));
        const half = n / 2;
        try std.testing.expectEqual(want, crc32Raw(crc32Raw(0, buf[0..half]), buf[half..n]));
    }
}
