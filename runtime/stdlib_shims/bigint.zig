//! `nox.bigint` Zig kabuğu (v2.1.66): keyfi hassasiyetli tamsayı. Değer, Nox tarafında değişmez bir `str` olarak taşınır (ARC/ömür sorunu yok, `__del__` gerekmez):
//!   bayt 0 = işaret (0 = sıfır ya da pozitif, 1 = negatif), kalan baytlar büyüklüğün küçük-endian ikili temsili (sondaki sıfır baytlar atılır; sıfır = yalnızca işaret baytı).
//! Hiçbir geçerli değer boş değildir: işlevler hata durumunda (sıfıra bölme, geçersiz üs/taban/ayrıştırma) sabit BOŞ `str` döner ve `nox.bigint` bunu `nox_bigint_is_error` ile ayırır.
//! Hesaplama `std.math.big.int.Managed` ile yapılır; geçici bellek her çağrıda tek bir arenadan alınır (`shim_util.scratchAllocator()`: hosted/wasm'da page_allocator,
//! çıplak çekirdekte çekirdeğin allocator'ı) — OS/libc bağımlılığı yoktur, freestanding'de de bağlanır.

const std = @import("std");
const big = std.math.big.int;
const shim_util = @import("shim_util.zig");
const str_mod = @import("../str.zig");

const Managed = big.Managed;
const Const = big.Const;
const Limb = std.math.big.Limb;

/// Geçici bellek arenası. İlk 16 KiB yığındaki bir tampondan karşılanır (küçük/orta işlemlerde sistem çağrısı yok); taşan istek `scratchAllocator()`a (hosted'ta page_allocator) düşer.
/// Önceden her işlem `page_allocator` üstünde yeni bir arena açıyordu: her çarpma bir `mmap` + `munmap` demekti (3000! hesabı C'nin 11 katıydı, 2.2 aşama 2).
/// Arena kendi içindeki tampona işaret ettiğinden değerle kopyalanamaz: `var ar: Arena = undefined; ar.start();` ile yerinde kurulur.
const Arena = struct {
    sfa: std.heap.StackFallbackAllocator(16384),
    inner: std.heap.ArenaAllocator,

    fn start(self: *Arena) void {
        self.sfa = std.heap.stackFallback(16384, shim_util.scratchAllocator());
        self.inner = std.heap.ArenaAllocator.init(self.sfa.get());
    }
    fn deinit(self: *Arena) void {
        self.inner.deinit();
    }
    fn alloc(self: *Arena) std.mem.Allocator {
        return self.inner.allocator();
    }
};

const Err = error{ Invalid, OutOfMemory };

/// Küçük-endian hedeflerde (aarch64/x86_64/riscv64/wasm32) uzuv dizisinin bayt görünümü serileştirilmiş büyüklükle aynı sıradadır: yükleme/saklama tek `memcpy`dir.
const native_le = @import("builtin").cpu.arch.endian() == .little;

/// Serileştirilmiş değerden `Managed` kurar (uzuvlar doğrudan ayrılır; ara kopya yok).
fn load(a: std.mem.Allocator, s: []const u8) Err!Managed {
    if (s.len == 0) return error.Invalid;
    const mag = s[1..];
    const nlimbs = @max(1, (mag.len + @sizeOf(Limb) - 1) / @sizeOf(Limb));
    // `Managed` işlemleri hedefi kendi büyütür; küçük değerlerde ilk büyütmeyi önlemek için varsayılan kapasite kadar ayır.
    const limbs = try a.alloc(Limb, @max(nlimbs, Managed.default_capacity));
    @memset(limbs, 0);
    if (native_le) {
        @memcpy(std.mem.sliceAsBytes(limbs)[0..mag.len], mag);
    } else {
        for (mag, 0..) |b, i| limbs[i / @sizeOf(Limb)] |= @as(Limb, b) << @intCast((i % @sizeOf(Limb)) * 8);
    }
    var len = nlimbs;
    while (len > 1 and limbs[len - 1] == 0) len -= 1;
    const is_zero = len == 1 and limbs[0] == 0;
    var m: Managed = .{ .allocator = a, .limbs = limbs, .metadata = 0 };
    m.setMetadata(s[0] == 0 or is_zero, len);
    return m;
}

/// `Managed`i serileştirir (kanonik: sondaki sıfır baytlar atılır, sıfır pozitiftir).
fn store(rt: ?*anyopaque, m: Managed) ?[*:0]u8 {
    const limbs = m.limbs[0..m.len()];
    var total: usize = 0;
    if (!m.eqlZero()) {
        const top = limbs[limbs.len - 1];
        const top_bytes = (@bitSizeOf(Limb) - @clz(top) + 7) / 8;
        total = (limbs.len - 1) * @sizeOf(Limb) + top_bytes;
    }
    const buf = str_mod.nox_str_alloc_buf(rt, total + 1) orelse return null;
    buf[0] = if (m.isPositive() or total == 0) 0 else 1;
    if (native_le) {
        @memcpy(buf[1 .. 1 + total], std.mem.sliceAsBytes(limbs)[0..total]);
        return @ptrCast(buf);
    }
    var n: usize = 0;
    outer: for (limbs) |l| {
        var k: usize = 0;
        while (k < @sizeOf(Limb)) : (k += 1) {
            if (n >= total) break :outer;
            buf[1 + n] = @truncate(l >> @intCast(k * 8));
            n += 1;
        }
    }
    return @ptrCast(buf);
}

// ---------------------------------------------------------------- küçük değer hızlı yolları
// Büyüklüğü en çok 8 bayt (tek 64-bit sözcük) olan değerler `Managed`/arena kurulmadan doğrudan 128-bit aritmetikle işlenir.
// Sonuçlar genel yolla birebir aynıdır (kanonik biçim; testte Python referans değerleriyle ve genel yolla karşılaştırılır).

fn isNeg(s: []const u8) bool {
    return s[0] != 0 and s.len > 1;
}

/// Büyüklük ≤ 8 bayt ise u64 olarak.
fn smallMag(s: []const u8) ?u64 {
    if (s.len == 0 or s.len > 9) return null;
    var buf: [8]u8 = @splat(0);
    @memcpy(buf[0 .. s.len - 1], s[1..]);
    return std.mem.readInt(u64, &buf, .little);
}

/// Büyüklük ≤ 8 bayt ise işaretli i128 olarak (|v| < 2^64).
fn smallI128(s: []const u8) ?i128 {
    const m = smallMag(s) orelse return null;
    return if (isNeg(s)) -@as(i128, m) else @as(i128, m);
}

/// İşaret + u128 büyüklükten kanonik serileştirme.
fn storeMag128(rt: ?*anyopaque, negative: bool, mag: u128) ?[*:0]u8 {
    var bytes: [16]u8 = undefined;
    std.mem.writeInt(u128, &bytes, mag, .little);
    const n: usize = 16 - @as(usize, @clz(mag)) / 8;
    return storeBytes(rt, negative, bytes[0..n]);
}

fn storeI128(rt: ?*anyopaque, v: i128) ?[*:0]u8 {
    return storeMag128(rt, v < 0, @abs(v));
}

/// İki büyüklüğün sırası (kanonik biçimde uzunluk önce, sonra en anlamlı bayttan).
fn cmpMag(a: []const u8, b: []const u8) i64 {
    if (a.len != b.len) return if (a.len < b.len) -1 else 1;
    var i = a.len;
    while (i > 0) {
        i -= 1;
        if (a[i] != b[i]) return if (a[i] < b[i]) -1 else 1;
    }
    return 0;
}

/// Taban (floor) bölme, Python `//` / `%` anlamı (kalan bölenin işaretini taşır). b != 0.
fn floorDivRem(a: i128, b: i128) struct { q: i128, r: i128 } {
    var q = @divTrunc(a, b);
    var r = @rem(a, b);
    if (r != 0 and ((r < 0) != (b < 0))) {
        q -= 1;
        r += b;
    }
    return .{ .q = q, .r = r };
}

/// Büyüklük mod küçük sözcük (d > 0): en anlamlı sözcükten 128-bit kalan zinciri.
fn magModU64(mag: []const u8, d: u64) u64 {
    var rem: u128 = 0;
    var i = mag.len;
    // baştaki eksik sözcük
    const head = mag.len % 8;
    if (head != 0) {
        var buf: [8]u8 = @splat(0);
        @memcpy(buf[0..head], mag[mag.len - head ..]);
        rem = std.mem.readInt(u64, &buf, .little) % d;
        i -= head;
    }
    while (i > 0) {
        i -= 8;
        const w = std.mem.readInt(u64, mag[i..][0..8], .little);
        rem = ((rem << 64) | w) % d;
    }
    return @intCast(rem);
}

fn gcdU64(a0: u64, b0: u64) u64 {
    var a = a0;
    var b = b0;
    while (b != 0) {
        const t = a % b;
        a = b;
        b = t;
    }
    return a;
}

/// gcd hızlı yolu: işlenenlerden biri tek sözcükse büyüğü o sözcüğe göre indirger, sonra 64-bit Öklid. Uygulanamazsa `null`.
fn gcdSmall(rt: ?*anyopaque, a: []const u8, b: []const u8) ?[*:0]u8 {
    if (a.len == 0 or b.len == 0) return null;
    const sa = smallMag(a);
    const sb = smallMag(b);
    if (sa == null and sb == null) return null;
    const small: u64, const other: []const u8 = if (sb) |v| .{ v, a } else .{ sa.?, b };
    if (small == 0) return storeBytes(rt, false, other[1..]);
    const r = magModU64(other[1..], small);
    return storeMag128(rt, false, gcdU64(small, r));
}

fn errStr() ?[*:0]u8 {
    return @constCast(str_mod.nox_empty_str());
}

fn bytesOf(p: ?[*:0]const u8) []const u8 {
    return str_mod.nox_str_slice(p orelse return &.{});
}

fn finish(rt: ?*anyopaque, r: Err!Managed) ?[*:0]u8 {
    var m = r catch return errStr();
    defer m.deinit();
    return store(rt, m);
}

pub export fn nox_bigint_is_error(s: ?[*:0]const u8) callconv(.c) i64 {
    return @intFromBool(bytesOf(s).len == 0);
}

pub export fn nox_bigint_from_i64(rt: ?*anyopaque, v: i64) callconv(.c) ?[*:0]u8 {
    return storeI128(rt, v);
}

pub export fn nox_bigint_fits_i64(s: ?[*:0]const u8) callconv(.c) i64 {
    const v = smallI128(bytesOf(s)) orelse return 0;
    return @intFromBool(v >= std.math.minInt(i64) and v <= std.math.maxInt(i64));
}

pub export fn nox_bigint_to_i64(s: ?[*:0]const u8) callconv(.c) i64 {
    const v = smallI128(bytesOf(s)) orelse return 0;
    if (v < std.math.minInt(i64) or v > std.math.maxInt(i64)) return 0;
    return @intCast(v);
}

/// Python `int(s, base)` benzeri: isteğe bağlı işaret, `_` ayırıcıları, taban 2..36. Boş/geçersiz girdide hata.
pub export fn nox_bigint_parse_raw(rt: ?*anyopaque, s: ?[*:0]const u8, base: i64) callconv(.c) ?[*:0]u8 {
    const txt = bytesOf(s);
    if (txt.len == 0 or base < 2 or base > 36) return errStr();
    var ar: Arena = undefined;
    ar.start();
    defer ar.deinit();
    var body = txt;
    var neg = false;
    if (body[0] == '+' or body[0] == '-') {
        neg = body[0] == '-';
        body = body[1..];
    }
    var digits: usize = 0;
    for (body) |c| {
        if (c == '_') continue;
        digits += 1;
    }
    if (digits == 0) return errStr();
    var m = Managed.init(ar.alloc()) catch return errStr();
    defer m.deinit();
    m.setString(@intCast(base), body) catch return errStr();
    if (neg and !m.eqlZero()) m.negate();
    return store(rt, m);
}

/// Onluk yazı. v2.9.11 (F6.5): büyüklük 64-bit sözcüklere açılır ve her geçişte 10^19'a bölünür; 128/64 bölme önceden hesaplanmış
/// tersle (Möller–Granlund 2-by-1, 10^19 ≥ 2^63 olduğundan normalleştirme gerekmez) iki çarpmaya iner. Eski 32-bit / 10^9 yolundan geçiş
/// sayısı ~2.1x, geçiş başına sözcük sayısı 2x azdır. Sonuç `Const.toString(10)` ile aynıdır (birim testleri).
const DEC_D: u64 = 10_000_000_000_000_000_000;
const DEC_V: u64 = @truncate(@as(u128, std.math.maxInt(u128)) / DEC_D); // floor((2^128-1)/d) - 2^64 (alt 64 bit)

inline fn div2by1(uh: u64, ul: u64, rem_out: *u64) u64 {
    // uh < DEC_D
    const q: u128 = @as(u128, DEC_V) * uh + ((@as(u128, uh) << 64) | ul);
    var q1: u64 = @truncate(q >> 64);
    const q0: u64 = @truncate(q);
    q1 +%= 1;
    var r: u64 = ul -% q1 *% DEC_D;
    if (r > q0) {
        q1 -%= 1;
        r +%= DEC_D;
    }
    if (r >= DEC_D) {
        q1 +%= 1;
        r -%= DEC_D;
    }
    rem_out.* = r;
    return q1;
}

fn toDecimal(rt: ?*anyopaque, al: std.mem.Allocator, s: []const u8) ?[*:0]u8 {
    const mag = s[1..];
    if (mag.len == 0) return str_mod.nox_str_from_bytes(rt, "0");
    var n: usize = (mag.len + 7) / 8;
    const w = al.alloc(u64, n) catch return errStr();
    @memset(w, 0);
    for (mag, 0..) |b, i| w[i / 8] |= @as(u64, b) << @intCast((i % 8) * 8);
    while (n > 0 and w[n - 1] == 0) n -= 1;
    const chunk_cap = (mag.len * 8) / 63 + 2; // her 10^19 parçası en az ~63.1 bit tüketir
    const chunks = al.alloc(u64, chunk_cap) catch return errStr();
    var nc: usize = 0;
    while (n > 0) {
        var rem: u64 = 0;
        var i = n;
        while (i > 0) {
            i -= 1;
            var r: u64 = undefined;
            w[i] = div2by1(rem, w[i], &r);
            rem = r;
        }
        while (n > 0 and w[n - 1] == 0) n -= 1;
        chunks[nc] = rem;
        nc += 1;
    }
    const neg = isNeg(s);
    const out = al.alloc(u8, nc * 19 + 1) catch return errStr();
    var len: usize = 0;
    if (neg) {
        out[0] = '-';
        len = 1;
    }
    var top_buf: [20]u8 = undefined;
    const top = std.fmt.bufPrint(&top_buf, "{d}", .{chunks[nc - 1]}) catch unreachable;
    @memcpy(out[len..][0..top.len], top);
    len += top.len;
    var k = nc - 1;
    while (k > 0) {
        k -= 1;
        var v = chunks[k];
        var d: usize = 19;
        while (d > 0) {
            d -= 1;
            out[len + d] = '0' + @as(u8, @intCast(v % 10));
            v /= 10;
        }
        len += 19;
    }
    return str_mod.nox_str_from_bytes(rt, out[0..len]);
}

test "v2.9.11: div2by1 10^19 tersli bölme doğrudan bölmeyle aynı" {
    var prng = std.Random.DefaultPrng.init(0xB16);
    const r = prng.random();
    var k: usize = 0;
    while (k < 20000) : (k += 1) {
        const hi = r.int(u64) % DEC_D;
        const lo = if (k % 7 == 0) std.math.maxInt(u64) else r.int(u64);
        const u: u128 = (@as(u128, hi) << 64) | lo;
        var rem: u64 = undefined;
        const q = div2by1(hi, lo, &rem);
        try std.testing.expectEqual(@as(u64, @intCast(u / DEC_D)), q);
        try std.testing.expectEqual(@as(u64, @intCast(u % DEC_D)), rem);
    }
}

pub export fn nox_bigint_to_string(rt: ?*anyopaque, s: ?[*:0]const u8, base: i64) callconv(.c) ?[*:0]u8 {
    if (base < 2 or base > 36) return errStr();
    if (base == 10 and bytesOf(s).len > 0) {
        var ard: Arena = undefined;
        ard.start();
        defer ard.deinit();
        return toDecimal(rt, ard.alloc(), bytesOf(s));
    }
    var ar: Arena = undefined;
    ar.start();
    defer ar.deinit();
    var m = load(ar.alloc(), bytesOf(s)) catch return errStr();
    defer m.deinit();
    const txt = m.toString(ar.alloc(), @intCast(base), .lower) catch return errStr();
    return str_mod.nox_str_from_bytes(rt, txt);
}

/// Öklid algoritması (`Managed.gcd` Lehmer uygulaması bazı girdilerde dizin taşması veriyor; bu yüzden kendi döngümüz). r = gcd(|x|, |y|).
/// Ara değerler kopyalanmaz, üç tampon döndürülür; bölen tek sözcüğe inince 64-bit Öklid'e geçilir.
fn gcdEuclid(al: std.mem.Allocator, r: *Managed, x: *Managed, y: *Managed) !void {
    var bufs: [3]Managed = .{ try x.clone(), try y.clone(), try Managed.init(al) };
    defer for (&bufs) |*m| m.deinit();
    var q = try Managed.init(al);
    defer q.deinit();
    var a = &bufs[0];
    var b = &bufs[1];
    var rem = &bufs[2];
    a.abs();
    b.abs();
    while (!b.eqlZero()) {
        if (b.len() == 1) {
            const d: u64 = b.limbs[0];
            const am = std.mem.sliceAsBytes(a.limbs[0..a.len()]);
            const g = gcdU64(d, if (native_le) magModU64(am, d) else blk: {
                try q.divFloor(rem, a, b);
                break :blk rem.limbs[0];
            });
            try r.set(g);
            return;
        }
        try q.divFloor(rem, a, b);
        const t = a;
        a = b;
        b = rem;
        rem = t;
    }
    try r.copy(a.toConst());
}

/// Sonsuz uzunlukta ikili tümleyen anlamıyla (Python gibi) `&`, `|`, `^`. `Managed.bitOr` karışık işaretli/farklı uzunlukta bazı girdilerde yanlış sonuç veriyor.
fn bitwise(al: std.mem.Allocator, r: *Managed, x: *const Managed, y: *const Managed, comptime op: enum { bit_and, bit_or, bit_xor }) !void {
    const n = @max(x.len(), y.len()) + 1;
    const tx = try twosComp(al, x, n);
    defer al.free(tx);
    const ty = try twosComp(al, y, n);
    defer al.free(ty);
    for (tx, ty) |*a, b| a.* = switch (op) {
        .bit_and => a.* & b,
        .bit_or => a.* | b,
        .bit_xor => a.* ^ b,
    };
    const neg = tx[n - 1] >> (@bitSizeOf(Limb) - 1) == 1;
    if (neg) {
        // büyüklük = ~sonuç + 1
        for (tx) |*a| a.* = ~a.*;
        var carry: Limb = 1;
        for (tx) |*a| {
            const sum = @addWithOverflow(a.*, carry);
            a.* = sum[0];
            carry = sum[1];
        }
    }
    var len = n;
    while (len > 1 and tx[len - 1] == 0) len -= 1;
    try r.copy(.{ .limbs = tx[0..len], .positive = !neg });
}

/// `n` uzuvluklu iki-tümleyen limb dizisi (negatifler işaret-genişletilmiş).
fn twosComp(al: std.mem.Allocator, v: *const Managed, n: usize) ![]Limb {
    const out = try al.alloc(Limb, n);
    @memset(out, 0);
    const src = v.limbs[0..v.len()];
    @memcpy(out[0..src.len], src);
    if (!v.isPositive() and !v.eqlZero()) {
        for (out) |*a| a.* = ~a.*;
        var carry: Limb = 1;
        for (out) |*a| {
            const sum = @addWithOverflow(a.*, carry);
            a.* = sum[0];
            carry = sum[1];
        }
    }
    return out;
}

/// `mul` hızlı yolu: çarpanlardan biri 8 baytı (tek 64-bit sözcüğü) aşmıyorsa `Managed` kurmadan doğrudan sözcük sözcük çarpar (`3000!` gibi biriktirmelerde her adım bir küçük çarpandır). Uygulanamazsa `null`.
/// Çıktı kanonik biçimdedir (sondaki sıfır baytlar atılır, sıfır pozitiftir); sonuç genel yolla birebir aynıdır (testte Python referans değerleriyle doğrulanır).
fn mulSmall(rt: ?*anyopaque, a: []const u8, b: []const u8) ?[*:0]u8 {
    if (a.len == 0 or b.len == 0) return null;
    const big_s, const small_s = if (b.len <= 9) .{ a, b } else if (a.len <= 9) .{ b, a } else return null;
    const mag = big_s[1..];
    const sm = small_s[1..];
    var m: u64 = 0;
    for (sm, 0..) |byte, i| m |= @as(u64, byte) << @intCast(i * 8);
    if (m == 0 or mag.len == 0) return storeBytes(rt, false, &.{});
    var ar: Arena = undefined;
    ar.start();
    defer ar.deinit();
    const words = (mag.len + 7) / 8;
    const out = ar.alloc().alloc(u8, (words + 1) * 8) catch return null;
    var carry: u64 = 0;
    var wi: usize = 0;
    while (wi < words) : (wi += 1) {
        const lo = wi * 8;
        const n = @min(8, mag.len - lo);
        var w: u64 = 0;
        if (n == 8) {
            w = std.mem.readInt(u64, mag[lo..][0..8], .little);
        } else for (mag[lo .. lo + n], 0..) |byte, k| w |= @as(u64, byte) << @intCast(k * 8);
        const prod = @as(u128, w) * m + carry;
        std.mem.writeInt(u64, out[lo..][0..8], @truncate(prod), .little);
        carry = @truncate(prod >> 64);
    }
    std.mem.writeInt(u64, out[words * 8 ..][0..8], carry, .little);
    var len: usize = out.len;
    while (len > 0 and out[len - 1] == 0) len -= 1;
    return storeBytes(rt, (big_s[0] != small_s[0]) and len > 0, out[0..len]);
}

/// Kanonik serileştirme: bayt 0 işaret, ardından büyüklük baytları.
fn storeBytes(rt: ?*anyopaque, negative: bool, mag: []const u8) ?[*:0]u8 {
    const buf = str_mod.nox_str_alloc_buf(rt, mag.len + 1) orelse return null;
    buf[0] = @intFromBool(negative and mag.len > 0);
    @memcpy(buf[1 .. 1 + mag.len], mag);
    return @ptrCast(buf);
}

/// Büyüklük baytları üzerinde doğrudan toplama/çıkarma (Managed/arena yok). `b_neg_flip`: çıkarmada b'nin işareti çevrilir.
/// Büyüklükler 256 baytı aşarsa null (genel yol).
fn addSubBytes(rt: ?*anyopaque, a: []const u8, b: []const u8, b_neg_flip: bool) ?[*:0]u8 {
    if (a.len == 0 or b.len == 0) return null;
    const am = a[1..];
    const bm = b[1..];
    if (am.len > 256 or bm.len > 256) return null;
    const an = isNeg(a);
    const bn = isNeg(b) != b_neg_flip and bm.len > 0;
    var out: [258]u8 = undefined;
    if (an == bn) {
        const n = @max(am.len, bm.len);
        var carry: u16 = 0;
        for (0..n) |i| {
            const s: u16 = @as(u16, if (i < am.len) am[i] else 0) + @as(u16, if (i < bm.len) bm[i] else 0) + carry;
            out[i] = @truncate(s);
            carry = s >> 8;
        }
        var len = n;
        if (carry != 0) {
            out[n] = 1;
            len += 1;
        }
        return storeBytes(rt, an, out[0..len]);
    }
    // farklı işaret: büyük büyüklükten küçüğü çıkar, sonuç büyüğün işaretini taşır
    const c = cmpMag(am, bm);
    if (c == 0) return storeBytes(rt, false, &.{});
    const hi, const lo, const neg = if (c > 0) .{ am, bm, an } else .{ bm, am, bn };
    var borrow: i16 = 0;
    for (0..hi.len) |i| {
        var d: i16 = @as(i16, hi[i]) - @as(i16, if (i < lo.len) lo[i] else 0) - borrow;
        borrow = 0;
        if (d < 0) {
            d += 256;
            borrow = 1;
        }
        out[i] = @intCast(d);
    }
    var len = hi.len;
    while (len > 0 and out[len - 1] == 0) len -= 1;
    return storeBytes(rt, neg, out[0..len]);
}

fn binary(rt: ?*anyopaque, a: ?[*:0]const u8, b: ?[*:0]const u8, comptime op: enum { add, sub, mul, gcd, bit_and, bit_or, bit_xor }) ?[*:0]u8 {
    switch (op) {
        .mul => if (mulSmall(rt, bytesOf(a), bytesOf(b))) |r| return r,
        .add, .sub => {
            if (smallI128(bytesOf(a))) |x| if (smallI128(bytesOf(b))) |y|
                return storeI128(rt, if (op == .add) x + y else x - y);
            if (addSubBytes(rt, bytesOf(a), bytesOf(b), op == .sub)) |r| return r;
        },
        .gcd => if (gcdSmall(rt, bytesOf(a), bytesOf(b))) |r| return r,
        else => {},
    }
    var ar: Arena = undefined;
    ar.start();
    defer ar.deinit();
    const al = ar.alloc();
    var x = load(al, bytesOf(a)) catch return errStr();
    defer x.deinit();
    var y = load(al, bytesOf(b)) catch return errStr();
    defer y.deinit();
    var r = Managed.init(al) catch return errStr();
    defer r.deinit();
    switch (op) {
        .add => r.add(&x, &y) catch return errStr(),
        .sub => r.sub(&x, &y) catch return errStr(),
        .mul => r.mul(&x, &y) catch return errStr(),
        .gcd => gcdEuclid(al, &r, &x, &y) catch return errStr(),
        .bit_and => bitwise(al, &r, &x, &y, .bit_and) catch return errStr(),
        .bit_or => bitwise(al, &r, &x, &y, .bit_or) catch return errStr(),
        .bit_xor => bitwise(al, &r, &x, &y, .bit_xor) catch return errStr(),
    }
    return store(rt, r);
}

pub export fn nox_bigint_add(rt: ?*anyopaque, a: ?[*:0]const u8, b: ?[*:0]const u8) callconv(.c) ?[*:0]u8 {
    return binary(rt, a, b, .add);
}
pub export fn nox_bigint_sub(rt: ?*anyopaque, a: ?[*:0]const u8, b: ?[*:0]const u8) callconv(.c) ?[*:0]u8 {
    return binary(rt, a, b, .sub);
}
pub export fn nox_bigint_mul(rt: ?*anyopaque, a: ?[*:0]const u8, b: ?[*:0]const u8) callconv(.c) ?[*:0]u8 {
    return binary(rt, a, b, .mul);
}
pub export fn nox_bigint_gcd(rt: ?*anyopaque, a: ?[*:0]const u8, b: ?[*:0]const u8) callconv(.c) ?[*:0]u8 {
    return binary(rt, a, b, .gcd);
}
pub export fn nox_bigint_and(rt: ?*anyopaque, a: ?[*:0]const u8, b: ?[*:0]const u8) callconv(.c) ?[*:0]u8 {
    return binary(rt, a, b, .bit_and);
}
pub export fn nox_bigint_or(rt: ?*anyopaque, a: ?[*:0]const u8, b: ?[*:0]const u8) callconv(.c) ?[*:0]u8 {
    return binary(rt, a, b, .bit_or);
}
pub export fn nox_bigint_xor(rt: ?*anyopaque, a: ?[*:0]const u8, b: ?[*:0]const u8) callconv(.c) ?[*:0]u8 {
    return binary(rt, a, b, .bit_xor);
}

/// Taban (floor) bölme: `want_rem` yanlışsa bölüm, doğruysa kalan döner (Python `//` ve `%`: kalan bölenin işaretini taşır). Sıfıra bölmede hata.
fn divide(rt: ?*anyopaque, a: ?[*:0]const u8, b: ?[*:0]const u8, want_rem: bool) ?[*:0]u8 {
    if (smallI128(bytesOf(b))) |y| {
        if (y == 0) return errStr();
        if (smallI128(bytesOf(a))) |x| {
            const qr = floorDivRem(x, y);
            return storeI128(rt, if (want_rem) qr.r else qr.q);
        }
        // büyük / tek sözcük, yalnızca kalan istenirken: tek geçişli kalan (Python işaret kuralıyla)
        if (want_rem and native_le) {
            const as = bytesOf(a);
            if (as.len == 0) return errStr();
            const ay: i128 = @intCast(@abs(y));
            const m: i128 = magModU64(as[1..], @intCast(ay));
            // a = sa*|a|; a mod |y| (≥0) = m ya da (m>0 ve a<0 ise) |y|-m; sonra bölenin işaretine taşı
            var r: i128 = if (isNeg(as) and m != 0) ay - m else m;
            if (y < 0 and r != 0) r -= ay;
            return storeI128(rt, r);
        }
    }
    // |a| < |b| ve işaretler aynı (ya da a == 0): taban bölüm 0, kalan a — arena/Managed kurulmaz (ör. `(c + x*y) % m`).
    const as_ = bytesOf(a);
    const bs = bytesOf(b);
    if (as_.len > 0 and bs.len > 1 and (as_.len == 1 or isNeg(as_) == isNeg(bs)) and cmpMag(as_[1..], bs[1..]) < 0) {
        return if (want_rem) storeBytes(rt, isNeg(as_), as_[1..]) else storeI128(rt, 0);
    }
    var ar: Arena = undefined;
    ar.start();
    defer ar.deinit();
    const al = ar.alloc();
    var x = load(al, as_) catch return errStr();
    defer x.deinit();
    var y = load(al, bs) catch return errStr();
    defer y.deinit();
    if (y.eqlZero()) return errStr();
    var q = Managed.init(al) catch return errStr();
    defer q.deinit();
    var r = Managed.init(al) catch return errStr();
    defer r.deinit();
    q.divFloor(&r, &x, &y) catch return errStr();
    return store(rt, if (want_rem) r else q);
}

pub export fn nox_bigint_floordiv(rt: ?*anyopaque, a: ?[*:0]const u8, b: ?[*:0]const u8) callconv(.c) ?[*:0]u8 {
    return divide(rt, a, b, false);
}
pub export fn nox_bigint_mod(rt: ?*anyopaque, a: ?[*:0]const u8, b: ?[*:0]const u8) callconv(.c) ?[*:0]u8 {
    return divide(rt, a, b, true);
}

pub export fn nox_bigint_neg(rt: ?*anyopaque, a: ?[*:0]const u8) callconv(.c) ?[*:0]u8 {
    const s = bytesOf(a);
    if (s.len == 0) return errStr();
    return storeBytes(rt, !isNeg(s), s[1..]);
}

pub export fn nox_bigint_abs(rt: ?*anyopaque, a: ?[*:0]const u8) callconv(.c) ?[*:0]u8 {
    const s = bytesOf(a);
    if (s.len == 0) return errStr();
    return storeBytes(rt, false, s[1..]);
}

/// -1, 0 ya da 1. Kanonik serileştirme üzerinde doğrudan (yükleme yok).
pub export fn nox_bigint_cmp(a: ?[*:0]const u8, b: ?[*:0]const u8) callconv(.c) i64 {
    const x = bytesOf(a);
    const y = bytesOf(b);
    if (x.len == 0 or y.len == 0) return 0;
    const xn = isNeg(x);
    if (xn != isNeg(y)) return if (xn) -1 else 1;
    const c = cmpMag(x[1..], y[1..]);
    return if (xn) -c else c;
}

/// `a` ile 64-bit `v`yi karşılaştırır (-1/0/1); geçici BigInt kurmadan `x > 1` gibi sınamalar için.
pub export fn nox_bigint_cmp_i64(a: ?[*:0]const u8, v: i64) callconv(.c) i64 {
    const s = bytesOf(a);
    if (s.len == 0) return 0;
    const x = smallI128(s) orelse return if (isNeg(s)) -1 else 1;
    return if (x < v) -1 else if (x > v) 1 else 0;
}

pub export fn nox_bigint_sign(a: ?[*:0]const u8) callconv(.c) i64 {
    const s = bytesOf(a);
    if (s.len <= 1) return 0;
    return if (s[0] == 0) 1 else -1;
}

pub export fn nox_bigint_pow(rt: ?*anyopaque, a: ?[*:0]const u8, e: i64) callconv(.c) ?[*:0]u8 {
    if (e < 0 or e > std.math.maxInt(u32)) return errStr();
    var ar: Arena = undefined;
    ar.start();
    defer ar.deinit();
    const al = ar.alloc();
    var x = load(al, bytesOf(a)) catch return errStr();
    defer x.deinit();
    var r = Managed.init(al) catch return errStr();
    defer r.deinit();
    r.pow(&x, @intCast(e)) catch return errStr();
    return store(rt, r);
}

/// n! (n < 2 için 1). Ürün tek bir uzuv tamponunda yerinde biriktirilir; ardışık çarpanlar 64-bite sığdıkça tek çarpana paketlenir
/// (3000! için ~600 geçiş; Nox tarafındaki çarpan başına nesne/çağrı yükü yok). Sonuç ardışık `mul` ile birebir aynıdır.
pub export fn nox_bigint_fact(rt: ?*anyopaque, n: i64) callconv(.c) ?[*:0]u8 {
    if (n < 2) return storeMag128(rt, false, 1);
    var ar: Arena = undefined;
    ar.start();
    defer ar.deinit();
    const al = ar.alloc();
    var words = std.ArrayList(u64).initCapacity(al, 16) catch return errStr();
    words.appendAssumeCapacity(1);
    var i: u64 = 2;
    const top: u64 = @intCast(n);
    while (i <= top) {
        var m: u64 = 1;
        while (i <= top) {
            const p = @mulWithOverflow(m, i);
            if (p[1] != 0) break;
            m = p[0];
            i += 1;
        }
        var carry: u64 = 0;
        for (words.items) |*wd| {
            const prod = @as(u128, wd.*) * m + carry;
            wd.* = @truncate(prod);
            carry = @truncate(prod >> 64);
        }
        if (carry != 0) words.append(al, carry) catch return errStr();
    }
    const bytes = std.mem.sliceAsBytes(words.items);
    const buf = al.alloc(u8, bytes.len) catch return errStr();
    for (words.items, 0..) |wd, k| std.mem.writeInt(u64, buf[k * 8 ..][0..8], wd, .little);
    var len = buf.len;
    while (len > 0 and buf[len - 1] == 0) len -= 1;
    return storeBytes(rt, false, buf[0..len]);
}

/// `base ** exp mod m` (m > 0, exp >= 0); sonuç `[0, m)` aralığında.
pub export fn nox_bigint_powmod(rt: ?*anyopaque, a: ?[*:0]const u8, e: ?[*:0]const u8, m: ?[*:0]const u8) callconv(.c) ?[*:0]u8 {
    var ar: Arena = undefined;
    ar.start();
    defer ar.deinit();
    const al = ar.alloc();
    var base = load(al, bytesOf(a)) catch return errStr();
    defer base.deinit();
    var ex = load(al, bytesOf(e)) catch return errStr();
    defer ex.deinit();
    var md = load(al, bytesOf(m)) catch return errStr();
    defer md.deinit();
    if (!ex.isPositive() and !ex.eqlZero()) return errStr();
    if (!md.isPositive() or md.eqlZero()) return errStr();
    var result = Managed.initSet(al, 1) catch return errStr();
    defer result.deinit();
    var q = Managed.init(al) catch return errStr();
    defer q.deinit();
    var tmp = Managed.init(al) catch return errStr();
    defer tmp.deinit();
    // base %= m
    q.divFloor(&tmp, &base, &md) catch return errStr();
    base.copy(tmp.toConst()) catch return errStr();
    // result %= m (m == 1 ise sonuç 0)
    q.divFloor(&tmp, &result, &md) catch return errStr();
    result.copy(tmp.toConst()) catch return errStr();
    const bits = ex.bitCountAbs();
    var i: usize = 0;
    while (i < bits) : (i += 1) {
        if (ex.toConst().limbs[i / @bitSizeOf(Limb)] >> @intCast(i % @bitSizeOf(Limb)) & 1 == 1) {
            tmp.mul(&result, &base) catch return errStr();
            q.divFloor(&result, &tmp, &md) catch return errStr();
        }
        tmp.sqr(&base) catch return errStr();
        q.divFloor(&base, &tmp, &md) catch return errStr();
    }
    return store(rt, result);
}

pub export fn nox_bigint_shl(rt: ?*anyopaque, a: ?[*:0]const u8, n: i64) callconv(.c) ?[*:0]u8 {
    if (n < 0 or n > (1 << 31)) return errStr();
    var ar: Arena = undefined;
    ar.start();
    defer ar.deinit();
    const al = ar.alloc();
    var x = load(al, bytesOf(a)) catch return errStr();
    defer x.deinit();
    var r = Managed.init(al) catch return errStr();
    defer r.deinit();
    r.shiftLeft(&x, @intCast(n)) catch return errStr();
    return store(rt, r);
}

/// Aritmetik (taban) sağa kaydırma: Python `>>` gibi negatif değerler -inf'e yuvarlanır.
pub export fn nox_bigint_shr(rt: ?*anyopaque, a: ?[*:0]const u8, n: i64) callconv(.c) ?[*:0]u8 {
    if (n < 0) return errStr();
    var ar: Arena = undefined;
    ar.start();
    defer ar.deinit();
    const al = ar.alloc();
    var x = load(al, bytesOf(a)) catch return errStr();
    defer x.deinit();
    var r = Managed.init(al) catch return errStr();
    defer r.deinit();
    r.shiftRight(&x, @intCast(@min(n, std.math.maxInt(u32)))) catch return errStr();
    return store(rt, r);
}

pub export fn nox_bigint_bit_length(a: ?[*:0]const u8) callconv(.c) i64 {
    const s = bytesOf(a);
    if (s.len <= 1) return 0;
    const top = s[s.len - 1];
    return @intCast((s.len - 2) * 8 + (8 - @as(usize, @clz(top))));
}

pub export fn nox_bigint_isqrt(rt: ?*anyopaque, a: ?[*:0]const u8) callconv(.c) ?[*:0]u8 {
    var ar: Arena = undefined;
    ar.start();
    defer ar.deinit();
    const al = ar.alloc();
    var x = load(al, bytesOf(a)) catch return errStr();
    defer x.deinit();
    if (!x.isPositive() and !x.eqlZero()) return errStr();
    var r = Managed.init(al) catch return errStr();
    defer r.deinit();
    r.sqrt(&x) catch return errStr();
    return store(rt, r);
}

pub export fn nox_bigint_is_odd(a: ?[*:0]const u8) callconv(.c) i64 {
    const s = bytesOf(a);
    return @intFromBool(s.len > 1 and s[1] & 1 == 1);
}

/// FNV-1a: eşit değerler (kanonik temsil) eşit özet verir.
pub export fn nox_bigint_hash(a: ?[*:0]const u8) callconv(.c) i64 {
    var h: u64 = 0xcbf29ce484222325;
    for (bytesOf(a)) |b| {
        h ^= b;
        h *%= 0x100000001b3;
    }
    return @bitCast(h & 0x7fff_ffff_ffff_ffff);
}

/// Miller-Rabin: ilk 12 asal taban (n < 3.3e24 için kesin), `rounds` fazladan sabit-türetilmiş taban (büyük n için olasılıksal). 1 = muhtemelen asal.
pub export fn nox_bigint_is_probable_prime(a: ?[*:0]const u8, extra_rounds: i64) callconv(.c) i64 {
    var ar: Arena = undefined;
    ar.start();
    defer ar.deinit();
    const al = ar.alloc();
    var n = load(al, bytesOf(a)) catch return 0;
    defer n.deinit();
    if (!n.isPositive() or n.eqlZero()) return 0;
    if (n.fits(u64)) {
        const v = n.toInt(u64) catch return 0;
        if (v < 2) return 0;
        for ([_]u64{ 2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37 }) |p| {
            if (v == p) return 1;
            if (v % p == 0) return 0;
        }
    } else if (n.isEven()) return 0;
    // n - 1 = d * 2^s
    var nm1 = Managed.initSet(al, 1) catch return 0;
    defer nm1.deinit();
    var one = Managed.initSet(al, 1) catch return 0;
    defer one.deinit();
    nm1.sub(&n, &one) catch return 0;
    var s: usize = 0;
    var d = nm1.clone() catch return 0;
    defer d.deinit();
    var tmp0 = Managed.init(al) catch return 0;
    defer tmp0.deinit();
    while (d.isEven() and !d.eqlZero()) {
        tmp0.shiftRight(&d, 1) catch return 0;
        d.copy(tmp0.toConst()) catch return 0;
        s += 1;
    }
    var bases: [12 + 64]u64 = undefined;
    const fixed = [_]u64{ 2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37 };
    @memcpy(bases[0..12], &fixed);
    const extra: usize = @intCast(@min(@max(extra_rounds, 0), 64));
    var prng = std.Random.DefaultPrng.init(0x9e3779b97f4a7c15 ^ @as(u64, @intCast(n.bitCountAbs())));
    for (0..extra) |i| bases[12 + i] = prng.random().int(u64) | 2;
    var x = Managed.init(al) catch return 0;
    defer x.deinit();
    var tmp = Managed.init(al) catch return 0;
    defer tmp.deinit();
    var q = Managed.init(al) catch return 0;
    defer q.deinit();
    var base = Managed.init(al) catch return 0;
    defer base.deinit();
    for (bases[0 .. 12 + extra]) |bv| {
        base.set(bv) catch return 0;
        q.divFloor(&tmp, &base, &n) catch return 0;
        if (tmp.eqlZero()) continue;
        base.copy(tmp.toConst()) catch return 0;
        // x = base ** d mod n (soldan-sağa kare-çarp)
        x.set(1) catch return 0;
        var i: usize = d.bitCountAbs();
        while (i > 0) {
            i -= 1;
            tmp.sqr(&x) catch return 0;
            q.divFloor(&x, &tmp, &n) catch return 0;
            if (d.toConst().limbs[i / @bitSizeOf(Limb)] >> @intCast(i % @bitSizeOf(Limb)) & 1 == 1) {
                tmp.mul(&x, &base) catch return 0;
                q.divFloor(&x, &tmp, &n) catch return 0;
            }
        }
        if (x.toConst().order(one.toConst()) == .eq or x.toConst().order(nm1.toConst()) == .eq) continue;
        var composite = true;
        var r: usize = 1;
        while (r < s) : (r += 1) {
            tmp.sqr(&x) catch return 0;
            q.divFloor(&x, &tmp, &n) catch return 0;
            if (x.toConst().order(nm1.toConst()) == .eq) {
                composite = false;
                break;
            }
        }
        if (composite) return 0;
    }
    return 1;
}

// ---------------------------------------------------------------- testler

fn testRt() ?*anyopaque {
    return @import("../alloc/asap.zig").nox_runtime_init();
}

/// Testlerde üretilen `str`leri izleyip sonda bırakır (sızıntı denetimi).
const Bag = struct {
    rt: ?*anyopaque,
    items: std.ArrayList([*:0]u8) = .empty,

    fn deinit(self: *Bag) void {
        for (self.items.items) |p| str_mod.nox_str_release(self.rt, p);
        self.items.deinit(std.testing.allocator);
    }
    fn keep(self: *Bag, p: ?[*:0]u8) [*:0]u8 {
        const q = p.?;
        self.items.append(std.testing.allocator, q) catch unreachable;
        return q;
    }
    fn dec(self: *Bag, txt: []const u8) [*:0]u8 {
        return self.keep(nox_bigint_parse_raw(self.rt, self.keep(str_mod.nox_str_from_bytes(self.rt, txt)), 10));
    }
    fn int(self: *Bag, v: i64) [*:0]u8 {
        return self.keep(nox_bigint_from_i64(self.rt, v));
    }
    fn show(self: *Bag, v: [*:0]const u8) []const u8 {
        return str_mod.nox_str_slice(self.keep(nox_bigint_to_string(self.rt, v, 10)));
    }
};

test "bigint: bayt düzeyi toplama/çıkarma hızlı yolu (Python referans değerleri)" {
    const asap = @import("../alloc/asap.zig");
    const rt = testRt() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    var g: Bag = .{ .rt = rt };
    defer g.deinit();
    const Case = struct { a: []const u8, b: []const u8, s: []const u8, d: []const u8 };
    const cases = [_]Case{
        .{ .a = "115792089237316195423570985008687907853269984665640564039457584007913129639747", .b = "123456789012345678901234567890", .s = "115792089237316195423570985008687907853269984665764020828469929686814364207637", .d = "115792089237316195423570985008687907853269984665517107250445238329011895071857" },
        .{ .a = "115792089237316195423570985008687907853269984665640564039457584007913129639747", .b = "-123456789012345678901234567890", .s = "115792089237316195423570985008687907853269984665517107250445238329011895071857", .d = "115792089237316195423570985008687907853269984665764020828469929686814364207637" },
        .{ .a = "-115792089237316195423570985008687907853269984665640564039457584007913129639747", .b = "123456789012345678901234567890", .s = "-115792089237316195423570985008687907853269984665517107250445238329011895071857", .d = "-115792089237316195423570985008687907853269984665764020828469929686814364207637" },
        .{ .a = "123456789012345678901234567890", .b = "-115792089237316195423570985008687907853269984665640564039457584007913129639747", .s = "-115792089237316195423570985008687907853269984665517107250445238329011895071857", .d = "115792089237316195423570985008687907853269984665764020828469929686814364207637" },
        .{ .a = "115792089237316195423570985008687907853269984665640564039457584007913129639747", .b = "-115792089237316195423570985008687907853269984665640564039457584007913129639747", .s = "0", .d = "231584178474632390847141970017375815706539969331281128078915168015826259279494" },
        .{ .a = "1606938044258990275541962092341162602522202993782792835301375", .b = "1", .s = "1606938044258990275541962092341162602522202993782792835301376", .d = "1606938044258990275541962092341162602522202993782792835301374" },
        .{ .a = "-1606938044258990275541962092341162602522202993782792835301376", .b = "1", .s = "-1606938044258990275541962092341162602522202993782792835301375", .d = "-1606938044258990275541962092341162602522202993782792835301377" },
        .{ .a = "1606938044258990275541962092341162602522202993782792835301376", .b = "-1606938044258990275541962092341162602522202993782792835301375", .s = "1", .d = "3213876088517980551083924184682325205044405987565585670602751" },
        .{ .a = "18446744073709551616", .b = "18446744073709551616", .s = "36893488147419103232", .d = "0" },
    };
    const z = g.int(0);
    for (cases) |c| {
        const a = g.dec(c.a);
        const b = g.dec(c.b);
        const s = g.keep(nox_bigint_add(rt, a, b));
        const d = g.keep(nox_bigint_sub(rt, a, b));
        try std.testing.expectEqualStrings(c.s, g.show(s));
        try std.testing.expectEqualStrings(c.d, g.show(d));
        // kanonik sıfır: genel yolla üretilen sıfırla bayt bayt aynı
        if (c.s.len == 1 and c.s[0] == '0') try std.testing.expectEqualSlices(u8, bytesOf(z), bytesOf(s));
        if (c.d.len == 1 and c.d[0] == '0') try std.testing.expectEqualSlices(u8, bytesOf(z), bytesOf(d));
    }
}

test "bigint: |a| < |b| bölme hızlı yolu (Python referans değerleri)" {
    const asap = @import("../alloc/asap.zig");
    const rt = testRt() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    var g: Bag = .{ .rt = rt };
    defer g.deinit();
    const big_txt = "115792089237316195423570985008687907853269984665640564039457584007913129639747";
    const pb = g.dec(big_txt);
    const nb = g.dec("-" ++ big_txt);
    const pa = g.dec("123456789012345678901234567890");
    const na = g.dec("-123456789012345678901234567890");
    const z = g.int(0);
    const Case = struct { a: [*:0]u8, b: [*:0]u8, q: []const u8, r: []const u8 };
    const cases = [_]Case{
        .{ .a = pa, .b = pb, .q = "0", .r = "123456789012345678901234567890" },
        .{ .a = na, .b = nb, .q = "0", .r = "-123456789012345678901234567890" },
        // karışık işaret: genel yol (q = -1)
        .{ .a = na, .b = pb, .q = "-1", .r = "115792089237316195423570985008687907853269984665517107250445238329011895071857" },
        .{ .a = pa, .b = nb, .q = "-1", .r = "-115792089237316195423570985008687907853269984665517107250445238329011895071857" },
        .{ .a = z, .b = pb, .q = "0", .r = "0" },
        .{ .a = z, .b = nb, .q = "0", .r = "0" },
        // |a| == |b|: hızlı yola girmez
        .{ .a = pb, .b = pb, .q = "1", .r = "0" },
    };
    for (cases) |c| {
        try std.testing.expectEqualStrings(c.q, g.show(g.keep(nox_bigint_floordiv(rt, c.a, c.b))));
        const r = g.keep(nox_bigint_mod(rt, c.a, c.b));
        try std.testing.expectEqualStrings(c.r, g.show(r));
        // kanonik biçim: sıfır kalan tek bayt, işaret yok
        if (c.r.len == 1 and c.r[0] == '0') try std.testing.expectEqual(@as(i64, 0), nox_bigint_cmp(r, z));
    }
}

test "bigint: ayrıştırma, yazdırma, aritmetik (Python referans değerleri)" {
    const asap = @import("../alloc/asap.zig");
    const rt = testRt() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    var g: Bag = .{ .rt = rt };
    defer g.deinit();
    const a = g.dec("123456789012345678901234567890");
    const b = g.dec("-987654321098765432109876543210");
    try std.testing.expectEqualStrings("-864197532086419753208641975320", g.show(g.keep(nox_bigint_add(rt, a, b))));
    try std.testing.expectEqualStrings("-121932631137021795226185032733622923332237463801111263526900", g.show(g.keep(nox_bigint_mul(rt, a, b))));
    try std.testing.expectEqualStrings("1111111110111111111011111111100", g.show(g.keep(nox_bigint_sub(rt, a, b))));
    // taban bölme/kalan: Python (-7) // 2 == -4, (-7) % 2 == 1; 7 // -2 == -4, 7 % -2 == -1
    const m7 = g.int(-7);
    const two = g.int(2);
    try std.testing.expectEqual(@as(i64, -4), nox_bigint_to_i64(g.keep(nox_bigint_floordiv(rt, m7, two))));
    try std.testing.expectEqual(@as(i64, 1), nox_bigint_to_i64(g.keep(nox_bigint_mod(rt, m7, two))));
    const p7 = g.int(7);
    const m2 = g.int(-2);
    try std.testing.expectEqual(@as(i64, -4), nox_bigint_to_i64(g.keep(nox_bigint_floordiv(rt, p7, m2))));
    try std.testing.expectEqual(@as(i64, -1), nox_bigint_to_i64(g.keep(nox_bigint_mod(rt, p7, m2))));
    const zero = g.int(0);
    try std.testing.expectEqual(@as(i64, 1), nox_bigint_is_error(nox_bigint_floordiv(rt, p7, zero)));
    const nz = g.keep(nox_bigint_neg(rt, zero));
    try std.testing.expectEqual(@as(i64, 0), nox_bigint_sign(nz));
    try std.testing.expectEqual(@as(i64, 0), nox_bigint_cmp(nz, zero));
    // ayrıştırma hataları ve işaret
    try std.testing.expectEqual(@as(i64, 1), nox_bigint_is_error(nox_bigint_parse_raw(rt, g.keep(str_mod.nox_str_from_bytes(rt, "12x")), 10)));
    try std.testing.expectEqual(@as(i64, 1), nox_bigint_is_error(nox_bigint_parse_raw(rt, g.keep(str_mod.nox_str_from_bytes(rt, "-")), 10)));
}

test "bigint: pow, powmod, gcd, kaydırma, isqrt, asallık" {
    const asap = @import("../alloc/asap.zig");
    const rt = testRt() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    var g: Bag = .{ .rt = rt };
    defer g.deinit();
    const two = g.int(2);
    const p = g.keep(nox_bigint_pow(rt, two, 100));
    try std.testing.expectEqualStrings("1267650600228229401496703205376", g.show(p));
    try std.testing.expectEqual(@as(i64, 101), nox_bigint_bit_length(p));
    const md = g.int(1000000007);
    try std.testing.expectEqual(@as(i64, 0x8200cd5), nox_bigint_to_i64(g.keep(nox_bigint_powmod(rt, g.int(3), g.int(200), md))));
    try std.testing.expectEqual(@as(i64, 21), nox_bigint_to_i64(g.keep(nox_bigint_gcd(rt, g.int(1071), g.int(462)))));
    // Python: -5 >> 1 == -3, 5 << 70 >> 70 == 5
    try std.testing.expectEqual(@as(i64, -3), nox_bigint_to_i64(g.keep(nox_bigint_shr(rt, g.int(-5), 1))));
    try std.testing.expectEqual(@as(i64, 5), nox_bigint_to_i64(g.keep(nox_bigint_shr(rt, g.keep(nox_bigint_shl(rt, g.int(5), 70)), 70))));
    try std.testing.expectEqual(@as(i64, 31622), nox_bigint_to_i64(g.keep(nox_bigint_isqrt(rt, g.int(1000000000)))));
    try std.testing.expectEqual(@as(i64, 1), nox_bigint_is_probable_prime(g.int(1000000007), 0));
    try std.testing.expectEqual(@as(i64, 0), nox_bigint_is_probable_prime(g.int(1000000011), 0));
    try std.testing.expectEqual(@as(i64, 1), nox_bigint_is_probable_prime(g.dec("170141183460469231731687303715884105727"), 4)); // 2^127 - 1
    try std.testing.expectEqual(@as(i64, 0), nox_bigint_is_probable_prime(g.int(561), 0)); // Carmichael
    try std.testing.expectEqual(@as(i64, 0), nox_bigint_is_probable_prime(g.dec("170141183460469231731687303715884105729"), 4));
}

test "bigint: tek sözcüklü çarpan hızlı yolu genel yolla aynı sonucu verir (Python referansı)" {
    const asap = @import("../alloc/asap.zig");
    const rt = testRt() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    var g: Bag = .{ .rt = rt };
    defer g.deinit();
    const Case = struct { x: []const u8, y: []const u8, want: []const u8 };
    const cases = [_]Case{
        .{ .x = "123456789012345678901234567890", .y = "987654321", .want = "121932631124828532112482853211126352690" },
        .{ .x = "-123456789012345678901234567890", .y = "987654321", .want = "-121932631124828532112482853211126352690" },
        .{ .x = "123456789012345678901234567890", .y = "-18446744073709551615", .want = "-2277375791072698140124934049010216029110176642350" },
        .{ .x = "18446744073709551615", .y = "18446744073709551615", .want = "340282366920938463426481119284349108225" },
        .{ .x = "1606938044258990275541962092341162602522202993782792835313721", .y = "9223372036854775808", .want = "14821387422376473014217086081112052205218558037201992197164433280807852801261568" },
        .{ .x = "0", .y = "5", .want = "0" },
        .{ .x = "7", .y = "0", .want = "0" },
        .{ .x = "-1", .y = "-1", .want = "1" },
        .{ .x = "123456789012345678901234567890", .y = "1", .want = "123456789012345678901234567890" },
        .{ .x = "123456789012345678901234567890", .y = "-1", .want = "-123456789012345678901234567890" },
    };
    for (cases) |c| {
        const r = g.keep(nox_bigint_mul(rt, g.dec(c.x), g.dec(c.y)));
        try std.testing.expectEqualStrings(c.want, g.show(r));
        const r2 = g.keep(nox_bigint_mul(rt, g.dec(c.y), g.dec(c.x))); // değişme: büyük/küçük rolleri yer değiştirir
        try std.testing.expectEqualStrings(c.want, g.show(r2));
    }
    // 30! = 265252859812191058636308480000000, tek sözcüklü çarpanlarla biriktirilerek
    var acc = g.int(1);
    var k: i64 = 2;
    while (k <= 30) : (k += 1) acc = g.keep(nox_bigint_mul(rt, acc, g.int(k)));
    try std.testing.expectEqualStrings("265252859812191058636308480000000", g.show(acc));
    // kanonik biçim: sıfır işareti ve sondaki sıfır bayt yok
    const z = g.keep(nox_bigint_mul(rt, g.int(-5), g.int(0)));
    try std.testing.expectEqual(@as(i64, 0), nox_bigint_sign(z));
    try std.testing.expectEqual(@as(i64, 0), nox_bigint_cmp(z, g.int(0)));
}

test "bigint: küçük değer/tek sözcük hızlı yolları (64-bit sınırları, Python referansı)" {
    const asap = @import("../alloc/asap.zig");
    const rt = testRt() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    var g: Bag = .{ .rt = rt };
    defer g.deinit();
    // i128 toplama/çıkarma 2^64 sınırında taşmaz
    try std.testing.expectEqualStrings("36893488147419103230", g.show(g.keep(nox_bigint_add(rt, g.dec("18446744073709551615"), g.dec("18446744073709551615")))));
    try std.testing.expectEqualStrings("-36893488147419103230", g.show(g.keep(nox_bigint_sub(rt, g.dec("-18446744073709551615"), g.dec("18446744073709551615")))));
    try std.testing.expectEqualStrings("0", g.show(g.keep(nox_bigint_sub(rt, g.int(5), g.int(5)))));
    // taban bölme, karışık işaretler (Python): -(2**64-1) // 7 == -2635249153387078803, % == 6
    try std.testing.expectEqualStrings("-2635249153387078803", g.show(g.keep(nox_bigint_floordiv(rt, g.dec("-18446744073709551615"), g.int(7)))));
    try std.testing.expectEqualStrings("6", g.show(g.keep(nox_bigint_mod(rt, g.dec("-18446744073709551615"), g.int(7)))));
    // büyük % tek sözcük: (10**30 + 7) % -1000000007 == -342993, -(10**30+7) % 1000000007 == 342993
    try std.testing.expectEqualStrings("-342993", g.show(g.keep(nox_bigint_mod(rt, g.dec("1000000000000000000000000000007"), g.int(-1000000007)))));
    try std.testing.expectEqualStrings("342993", g.show(g.keep(nox_bigint_mod(rt, g.dec("-1000000000000000000000000000007"), g.int(1000000007)))));
    // gcd: büyük × küçük ve büyük × büyük (tek uzuva inerek): gcd(2**100 * 3, 6) == 6; gcd(2**70*15, 2**65*35) == 5 * 2**65
    try std.testing.expectEqualStrings("6", g.show(g.keep(nox_bigint_gcd(rt, g.dec("3802951800684688204490109616128"), g.int(-6)))));
    try std.testing.expectEqualStrings("184467440737095516160", g.show(g.keep(nox_bigint_gcd(rt, g.dec("17708874310761169551360"), g.dec("1291272085159668613120")))));
    try std.testing.expectEqualStrings("12", g.show(g.keep(nox_bigint_gcd(rt, g.int(0), g.int(-12)))));
    // karşılaştırma ve i64 dönüşümleri
    try std.testing.expectEqual(@as(i64, -1), nox_bigint_cmp(g.dec("-18446744073709551616"), g.dec("-18446744073709551615")));
    try std.testing.expectEqual(@as(i64, 1), nox_bigint_cmp(g.int(0), g.int(-1)));
    try std.testing.expectEqual(@as(i64, 1), nox_bigint_cmp_i64(g.dec("9223372036854775808"), std.math.maxInt(i64)));
    try std.testing.expectEqual(@as(i64, -1), nox_bigint_cmp_i64(g.dec("-9223372036854775809"), std.math.minInt(i64)));
    try std.testing.expectEqual(@as(i64, 0), nox_bigint_cmp_i64(g.int(1), 1));
    try std.testing.expectEqual(@as(i64, 1), nox_bigint_fits_i64(g.int(std.math.minInt(i64))));
    try std.testing.expectEqual(@as(i64, 0), nox_bigint_fits_i64(g.dec("9223372036854775808")));
    try std.testing.expectEqual(@as(i64, std.math.minInt(i64)), nox_bigint_to_i64(g.int(std.math.minInt(i64))));
    try std.testing.expectEqual(@as(i64, 65), nox_bigint_bit_length(g.dec("-18446744073709551616")));
    try std.testing.expectEqualStrings("18446744073709551616", g.show(g.keep(nox_bigint_abs(rt, g.dec("-18446744073709551616")))));
    try std.testing.expectEqual(@as(i64, 0), nox_bigint_sign(g.keep(nox_bigint_neg(rt, g.int(0)))));
}

test "bigint: onluk yazı ve faktöriyel (Python referansı)" {
    const asap = @import("../alloc/asap.zig");
    const rt = testRt() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    var g: Bag = .{ .rt = rt };
    defer g.deinit();
    // 10^9 parça sınırları ve iç sıfır dolgusu
    for ([_][]const u8{ "0", "7", "-1", "999999999", "1000000000", "-1000000001", "18446744073709551616", "100000000000000000000000000000000000001", "-4294967296000000000" }) |txt|
        try std.testing.expectEqualStrings(txt, g.show(g.dec(txt)));
    // 30! ve 100! (Python math.factorial); küçük n için 1
    try std.testing.expectEqualStrings("265252859812191058636308480000000", g.show(g.keep(nox_bigint_fact(rt, 30))));
    try std.testing.expectEqualStrings("93326215443944152681699238856266700490715968264381621468592963895217599993229915608941463976156518286253697920827223758251185210916864000000000000000000000000", g.show(g.keep(nox_bigint_fact(rt, 100))));
    try std.testing.expectEqualStrings("1", g.show(g.keep(nox_bigint_fact(rt, 0))));
    try std.testing.expectEqualStrings("1", g.show(g.keep(nox_bigint_fact(rt, -5))));
    // ardışık çarpımla aynı (genel yol karşılaştırması)
    var acc = g.int(1);
    var k: i64 = 2;
    while (k <= 400) : (k += 1) acc = g.keep(nox_bigint_mul(rt, acc, g.int(k)));
    try std.testing.expectEqual(@as(i64, 0), nox_bigint_cmp(acc, g.keep(nox_bigint_fact(rt, 400))));
    // v2.9.11: 10^19 parça sınırları
    for ([_][]const u8{ "9999999999999999999", "10000000000000000000", "-10000000000000000001", "100000000000000000000000000000000000000", "18446744073709551615", "340282366920938463463374607431768211456" }) |txt|
        try std.testing.expectEqualStrings(txt, g.show(g.dec(txt)));
    // hızlı onluk yol, std'nin genel `toString(10)`u ile aynı (1000! ve 2000!-1)
    for ([_]i64{ 1000, 2000 }) |fn_| {
        const v = g.keep(nox_bigint_fact(rt, fn_));
        var ar: Arena = undefined;
        ar.start();
        defer ar.deinit();
        const al = ar.alloc();
        var m = try load(al, bytesOf(v));
        defer m.deinit();
        if (fn_ == 2000) try m.addScalar(&m, -1);
        const want = try m.toConst().toStringAlloc(std.testing.allocator, 10, .lower);
        defer std.testing.allocator.free(want);
        const mv = g.keep(store(rt, m));
        try std.testing.expectEqualStrings(want, g.show(mv));
    }
}
