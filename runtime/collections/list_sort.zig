//! `list[T].sort()` çalışma zamanı desteği — Faz EE.1 (bkz. nox-teknik-
//! spesifikasyon.md §3.61). `codegen.zig`nin `genListSort`ı, listenin ham
//! başlığındaki `data` göstericisini (v2.2.43: satır içi ya da ayrı eleman tamponu)
//! VE `len`i doğrudan geçirir —
//! kapasite/başlığın KENDİSİ BURADA hiç okunmaz/DOKUNULMAZ (sıralama
//! YERİNDE, eleman SAYISI/kapasite DEĞİŞMEZ, `.append`nin AKSİNE HİÇBİR
//! yeniden-tahsis ihtimali YOKTUR).
//!
//! **v2.2.156 (perf, ABI aynı):** `int` ve (NaN'sız) `float` artık yerinde MSD taban-256 radix ("American flag")
//! sıralamayla sıralanır — eşit `int`ler (ve bit-özdeş `float`lar) ayırt edilemediğinden kararsız algoritma Python'un
//! kararlı `sort`uyla BİREBİR aynı sonucu verir. Ayırt edilebilir eşitler (`0.0` ile `-0.0` birlikte) ya da NaN
//! içeren `float` listesi ESKİ kararlı yola (`std.mem.sort`) düşer. `str` kararlı kalır (aynı içerikli farklı nesneler),
//! karşılaştırıcı 8 baytlık büyük-uçlu bloklarla hızlandırıldı. Hiçbir yol bellek tahsis etmez (imzada allocator yok).

const std = @import("std");
const str_mod = @import("../str.zig");

/// Bu boyutun altında radix'in 256'lık sayım dizisi maliyeti kazancı yer; pdqsort kullanılır.
const RADIX_MIN: usize = 256;
/// Radix özyinelemesinde bu boyuttaki kovalar ekleme sıralamasıyla bitirilir.
const INSERTION_MAX: usize = 48;

fn insertionU64(a: []u64) void {
    var i: usize = 1;
    while (i < a.len) : (i += 1) {
        const v = a[i];
        var j = i;
        while (j > 0 and a[j - 1] > v) : (j -= 1) a[j] = a[j - 1];
        a[j] = v;
    }
}

inline fn digit(x: u64, shift: u6) usize {
    return @intCast((x >> shift) & 0xff);
}

/// Bir kovayı `shift` baytına göre yerinde dağıtır; çıkışta `ends[b]` = b kovasının bitişi (başlangıcı `ends[b-1]`).
/// Ayrı (inline olmayan) işlev: `heads` dizisinin yığın çerçevesi özyinelemeden ÖNCE kapanır (fiber yığını dar).
noinline fn partitionByte(a: []u64, shift: u6, ends: *[256]u32) void {
    var heads = [_]u32{0} ** 256;
    for (a) |x| heads[digit(x, shift)] += 1;
    var sum: u32 = 0;
    for (0..256) |b| {
        const c = heads[b];
        heads[b] = sum;
        sum += c;
        ends[b] = sum;
    }
    for (0..256) |b| {
        while (heads[b] < ends[b]) {
            var v = a[heads[b]];
            var d = digit(v, shift);
            while (d != b) {
                const t = a[heads[d]];
                a[heads[d]] = v;
                heads[d] += 1;
                v = t;
                d = digit(v, shift);
            }
            a[heads[b]] = v;
            heads[b] += 1;
        }
    }
}

/// Özyineleme derinliği en çok 8 (bayt başına bir), çerçeve ~1 KiB.
fn radixU64(a: []u64, shift: u6) void {
    if (a.len <= INSERTION_MAX) return insertionU64(a);
    var ends: [256]u32 = undefined;
    partitionByte(a, shift, &ends);
    if (shift == 0) return;
    var lo: usize = 0;
    for (ends) |e| {
        const hi: usize = e;
        if (hi - lo > 1) radixU64(a[lo..hi], shift - 8);
        lo = hi;
    }
}

/// İşaretsiz 64-bit anahtarları artan sırada yerinde sıralar (kararsız; eşit anahtarlar bit-özdeştir).
fn sortKeys(a: []u64) void {
    if (a.len < 2) return;
    if (a.len < RADIX_MIN or a.len > std.math.maxInt(u32)) return std.sort.pdq(u64, a, {}, std.sort.asc(u64));
    // Yalnızca değişen en yüksek bayttan başla (ör. 31-bit değerlerde üst 4 bayt atlanır).
    const first = a[0];
    var diff: u64 = 0;
    for (a) |x| diff |= x ^ first;
    if (diff == 0) return;
    const top: u6 = @intCast(((63 - @clz(diff)) / 8) * 8);
    radixU64(a, top);
}

const SIGN: u64 = 0x8000_0000_0000_0000;

pub export fn nox_list_sort_int(data: [*]i64, len: i64) callconv(.c) void {
    if (len <= 1) return;
    const keys: []u64 = @as([*]u64, @ptrCast(data))[0..@intCast(len)];
    // İşaret bitini çevirmek işaretli sırayı işaretsiz sıraya eşler.
    for (keys) |*k| k.* ^= SIGN;
    sortKeys(keys);
    for (keys) |*k| k.* ^= SIGN;
}

/// IEEE-754 toplam sıra anahtarı: negatiflerin tüm bitleri, pozitiflerin işaret biti çevrilir.
inline fn floatKey(bits: u64) u64 {
    return if (bits & SIGN != 0) ~bits else bits ^ SIGN;
}

inline fn floatUnkey(key: u64) u64 {
    return if (key & SIGN != 0) key ^ SIGN else ~key;
}

pub export fn nox_list_sort_float(data: [*]f64, len: i64) callconv(.c) void {
    if (len <= 1) return;
    const n: usize = @intCast(len);
    const vals = data[0..n];
    // Hızlı yol yalnızca "eşit ⇔ bit-özdeş" olduğunda: NaN yok VE 0.0/-0.0 birlikte yok. Aksi halde kararlı eski yol
    // (Python'un kararlı sırası ve NaN'lı `<` davranışı aynen korunur).
    var has_nan = false;
    var has_pz = false;
    var has_nz = false;
    for (vals) |v| {
        const b: u64 = @bitCast(v);
        has_nan = has_nan or std.math.isNan(v);
        has_pz = has_pz or b == 0;
        has_nz = has_nz or b == SIGN;
    }
    if (has_nan or (has_pz and has_nz)) {
        std.mem.sort(f64, vals, {}, std.sort.asc(f64));
        return;
    }
    const keys: []u64 = @as([*]u64, @ptrCast(data))[0..n];
    for (keys) |*k| k.* = floatKey(k.*);
    sortKeys(keys);
    for (keys) |*k| k.* = floatUnkey(k.*);
}

/// Bayt sözlüksel sıra (`std.mem.order(u8, …)` ile aynı sonuç), 8 baytlık büyük-uçlu bloklarla.
fn orderBytes(a: []const u8, b: []const u8) std.math.Order {
    const n = @min(a.len, b.len);
    var i: usize = 0;
    while (i + 8 <= n) : (i += 8) {
        const x = std.mem.readInt(u64, a[i..][0..8], .big);
        const y = std.mem.readInt(u64, b[i..][0..8], .big);
        if (x != y) return std.math.order(x, y);
    }
    while (i < n) : (i += 1) {
        if (a[i] != b[i]) return std.math.order(a[i], b[i]);
    }
    return std.math.order(a.len, b.len);
}

/// `list[str]`in eleman deposu (bkz. modül üstü not) HER slotta bir `str`
/// İŞARETÇİSİNİN ham bit örüntüsünü (`i64` genişliğinde) taşır — bu
/// karşılaştırıcı ONU bir işaretçiye GERİ yorumlayıp GERÇEK bayt
/// içeriklerini karşılaştırır.
fn lessThanStr(_: void, a: i64, b: i64) bool {
    if (a == b) return false;
    const pa: [*:0]const u8 = @ptrFromInt(@as(usize, @intCast(@as(u64, @bitCast(a)))));
    const pb: [*:0]const u8 = @ptrFromInt(@as(usize, @intCast(@as(u64, @bitCast(b)))));
    return orderBytes(str_mod.nox_str_slice(pa), str_mod.nox_str_slice(pb)) == .lt; // v2.2.77: uzunluk-bilgili (gömülü NUL)
}

pub export fn nox_list_sort_str(data: [*]i64, len: i64) callconv(.c) void {
    if (len <= 1) return;
    std.mem.sort(i64, data[0..@intCast(len)], {}, lessThanStr);
}

test "nox_list_sort_int artan sirada siralar" {
    var data = [_]i64{ 3, 1, 4, 1, 5, 9, 2, 6 };
    nox_list_sort_int(&data, data.len);
    try std.testing.expectEqualSlices(i64, &.{ 1, 1, 2, 3, 4, 5, 6, 9 }, &data);
}

test "nox_list_sort_int bos/tek elemanli listede cokmez" {
    var empty: [0]i64 = .{};
    nox_list_sort_int(&empty, 0);
    var one = [_]i64{42};
    nox_list_sort_int(&one, 1);
    try std.testing.expectEqual(@as(i64, 42), one[0]);
}

test "v2.2.156: nox_list_sort_int radix yolu referans siralamayla birebir (negatif, uc degerler, tekrarlar)" {
    const a = std.testing.allocator;
    var prng = std.Random.DefaultPrng.init(0x5eed);
    const r = prng.random();
    for ([_]usize{ 2, 47, 255, 256, 257, 1000, 5000, 40000 }) |n| {
        for (0..4) |mode| {
            const data = try a.alloc(i64, n);
            defer a.free(data);
            for (data, 0..) |*x, i| x.* = switch (mode) {
                0 => r.int(i64), // tüm 64 bit
                1 => r.intRangeAtMost(i64, -50, 50), // yoğun tekrar
                2 => @as(i64, @intCast(n - i)) * 1000 - 7, // ters sıralı
                else => if (i % 3 == 0) std.math.minInt(i64) else if (i % 3 == 1) std.math.maxInt(i64) else 0,
            };
            const ref = try a.dupe(i64, data);
            defer a.free(ref);
            std.mem.sort(i64, ref, {}, std.sort.asc(i64));
            nox_list_sort_int(data.ptr, @intCast(n));
            try std.testing.expectEqualSlices(i64, ref, data);
        }
    }
}

test "nox_list_sort_float artan sirada siralar" {
    var data = [_]f64{ 3.5, -1.2, 0.0, 2.1 };
    nox_list_sort_float(&data, data.len);
    try std.testing.expectEqualSlices(f64, &.{ -1.2, 0.0, 2.1, 3.5 }, &data);
}

test "v2.2.156: nox_list_sort_float radix yolu referansla birebir; 0.0/-0.0 kararli, NaN eski yol" {
    const a = std.testing.allocator;
    var prng = std.Random.DefaultPrng.init(0xf10a7);
    const r = prng.random();
    for ([_]usize{ 3, 300, 4096 }) |n| {
        const data = try a.alloc(f64, n);
        defer a.free(data);
        for (data, 0..) |*x, i| x.* = switch (i % 5) {
            0 => (r.float(f64) - 0.5) * 1e300,
            1 => -r.float(f64),
            2 => std.math.inf(f64) * (if (i % 2 == 0) @as(f64, 1) else -1),
            3 => 0.0, // yalnızca +0.0: hızlı yol
            else => @floatFromInt(r.intRangeAtMost(i32, -3, 3)),
        };
        const ref = try a.dupe(f64, data);
        defer a.free(ref);
        std.mem.sort(f64, ref, {}, std.sort.asc(f64));
        nox_list_sort_float(data.ptr, @intCast(n));
        for (ref, data) |x, y| try std.testing.expectEqual(@as(u64, @bitCast(x)), @as(u64, @bitCast(y)));
    }
    // 0.0 ve -0.0 birlikte: Python gibi kararlı (ilk geliş sırası korunur).
    var z = [_]f64{ 1.0, 0.0, -0.0, -1.0, -0.0, 0.0 } ** 60;
    nox_list_sort_float(&z, z.len);
    try std.testing.expectEqual(@as(f64, -1.0), z[0]);
    const pattern = [_]bool{ true, false, false, true }; // her bloktaki sıfırlar: 0.0, -0.0, -0.0, 0.0
    var zi: usize = 60;
    while (zi < 300) : (zi += 1) {
        const b: u64 = @bitCast(z[zi]);
        try std.testing.expectEqual(pattern[(zi - 60) % 4], b == 0);
    }
    try std.testing.expectEqual(@as(f64, 1.0), z[300]);
}

test "nox_list_sort_str dizeleri sozluksel sirada siralar" {
    // v2.2.77'den beri karşılaştırma uzunluk-bilgilidir: elemanlar başlıklı GERÇEK Nox `str` değerleri olmalıdır (ham Zig sabitleri başlık taşımaz).
    const asap = @import("../alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    const words = [_][]const u8{ "banana", "apple", "cherry" };
    var data: [3]i64 = undefined;
    var made: usize = 0;
    defer for (data[0..made]) |d| str_mod.nox_str_release(rt, @ptrFromInt(@as(usize, @bitCast(d))));
    for (words, 0..) |w, i| {
        const s = str_mod.nox_str_from_bytes(rt, w) orelse return error.OutOfMemory;
        data[i] = @bitCast(@as(isize, @intCast(@intFromPtr(s))));
        made += 1;
    }
    nox_list_sort_str(&data, data.len);

    const p0: [*:0]const u8 = @ptrFromInt(@as(usize, @bitCast(data[0])));
    const p1: [*:0]const u8 = @ptrFromInt(@as(usize, @bitCast(data[1])));
    const p2: [*:0]const u8 = @ptrFromInt(@as(usize, @bitCast(data[2])));
    try std.testing.expectEqualStrings("apple", std.mem.sliceTo(p0, 0));
    try std.testing.expectEqualStrings("banana", std.mem.sliceTo(p1, 0));
    try std.testing.expectEqualStrings("cherry", std.mem.sliceTo(p2, 0));
}

test "v2.2.156: orderBytes std.mem.order ile ayni (blok sinirlari, onek, gomulu NUL, yuksek baytlar)" {
    const cases = [_][]const u8{ "", "a", "ab", "abcdefg", "abcdefgh", "abcdefghi", "abcdefgh\x00", "abcdefgg\xff", "\xffabc", "s_123456789", "s_12345678", "s_1234567a" };
    for (cases) |x| for (cases) |y| try std.testing.expectEqual(std.mem.order(u8, x, y), orderBytes(x, y));
}

test "v2.2.156: nox_list_sort_str kararli — esit icerikli farkli nesneler ilk gelis sirasini korur" {
    const asap = @import("../alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    const words = [_][]const u8{ "pear", "fig", "pear", "apple_tree_long", "fig", "pear", "apple_tree_lonG" };
    var data: [words.len]i64 = undefined;
    var orig: [words.len]i64 = undefined;
    var made: usize = 0;
    defer for (data[0..made]) |d| str_mod.nox_str_release(rt, @ptrFromInt(@as(usize, @bitCast(d))));
    for (words, 0..) |w, i| {
        const s = str_mod.nox_str_from_bytes(rt, w) orelse return error.OutOfMemory;
        data[i] = @bitCast(@as(isize, @intCast(@intFromPtr(s))));
        orig[i] = data[i];
        made += 1;
    }
    nox_list_sort_str(&data, data.len);
    // apple_tree_lonG < apple_tree_long < fig(1) < fig(4) < pear(0) < pear(2) < pear(5)
    try std.testing.expectEqualSlices(i64, &.{ orig[6], orig[3], orig[1], orig[4], orig[0], orig[2], orig[5] }, &data);
}
