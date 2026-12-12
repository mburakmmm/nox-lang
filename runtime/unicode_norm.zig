//! TODO 8.7: Unicode normalizasyonu (UAX #15) — NFC / NFD / NFKC / NFKD.
//!
//! Veri `unicode_norm_data.zig`den gelir (scripts/gen_unicode_tables.py norm: Python `unicodedata` sürümü). Hangul heceleri algoritmiktir
//! (tabloda yoktur). Geçersiz UTF-8 baytları dokunulmadan geçer ve komşu karakterlerle birleşmeyi engeller.

const std = @import("std");
const data = @import("unicode_norm_data.zig");

pub const Form = enum(i32) { nfc = 0, nfd = 1, nfkc = 2, nfkd = 3 };

const S_BASE: u32 = 0xAC00;
const L_BASE: u32 = 0x1100;
const V_BASE: u32 = 0x1161;
const T_BASE: u32 = 0x11A7;
const L_COUNT: u32 = 19;
const V_COUNT: u32 = 21;
const T_COUNT: u32 = 28;
const N_COUNT: u32 = V_COUNT * T_COUNT;
const S_COUNT: u32 = L_COUNT * N_COUNT;

/// Geçersiz bayt: `RAW_BASE + bayt` olarak taşınır, çıktıda tek bayt olarak yazılır.
const RAW_BASE: u32 = 0x110000;

/// U+0300'den küçük hiçbir kod noktasının birleştirme sınıfı yoktur (Python `unicodedata.combining`: en küçük sıfırdan farklı değer U+0300) ve hiçbir kanonik bileşimin ikinci öğesi değildir (tablodaki en küçük `b` U+0300).
const MIN_COMBINING: u32 = 0x300;

/// ccc + quick-check bayrakları (iki düzeyli tablo, O(1)); ham bayt için 0.
inline fn props(cp: u32) u16 {
    if (cp >= RAW_BASE) return 0;
    return data.props(cp);
}

fn ccc(cp: u32) u8 {
    if (cp < MIN_COMBINING or cp >= RAW_BASE) return 0;
    return @truncate(data.props(cp) & data.PROP_CCC_MASK);
}

/// v2.9.11 (F6.5): `DIRECT_LIMIT`in altındaki kod noktaları için ayrışım tablosu dizini (derleme zamanında `canon_map`/`compat_map`ten;
/// 0 = girdi yok, aksi halde dizin + 1). Latin/Yunan/Kiril/Arap/Hint vb. sıcak aralıkta her karakterde yapılan ikili aramayı kaldırır;
/// üstü (CJK uyumluluk vb.) eskisi gibi `data.decomposition`.
const DIRECT_LIMIT: u32 = 0x3400;
fn buildDirect(comptime map: []const data.Decomp) [DIRECT_LIMIT]u16 {
    @setEvalBranchQuota(map.len * 4 + 10_000);
    var t = [_]u16{0} ** DIRECT_LIMIT;
    for (map, 0..) |d, i| {
        if (d.cp < DIRECT_LIMIT) t[d.cp] = @intCast(i + 1);
    }
    return t;
}
const direct_canon: [DIRECT_LIMIT]u16 = buildDirect(&data.canon_map);
const direct_compat: [DIRECT_LIMIT]u16 = buildDirect(&data.compat_map);

inline fn decompositionOf(cp: u32, compat: bool) ?[]const u32 {
    if (cp >= DIRECT_LIMIT) return data.decomposition(cp, compat);
    if (compat) {
        const ci = direct_compat[cp];
        if (ci != 0) {
            const d = data.compat_map[ci - 1];
            return data.data[d.off..][0..d.len];
        }
    }
    const i = direct_canon[cp];
    if (i == 0) return null;
    const d = data.canon_map[i - 1];
    return data.data[d.off..][0..d.len];
}

test "decompositionOf data.decomposition ile aynı" {
    var cp: u32 = 0;
    while (cp < DIRECT_LIMIT + 0x100) : (cp += 1) {
        for ([_]bool{ false, true }) |compat| {
            const a = decompositionOf(cp, compat);
            const b = data.decomposition(cp, compat);
            try std.testing.expectEqual(b == null, a == null);
            if (a) |x| try std.testing.expectEqualSlices(u32, b.?, x);
        }
    }
}

fn decomposeInto(list: *std.ArrayList(u32), a: std.mem.Allocator, cp: u32, compat: bool) std.mem.Allocator.Error!void {
    if (cp >= S_BASE and cp < S_BASE + S_COUNT) {
        const s = cp - S_BASE;
        try list.append(a, L_BASE + s / N_COUNT);
        try list.append(a, V_BASE + (s % N_COUNT) / T_COUNT);
        if (s % T_COUNT != 0) try list.append(a, T_BASE + s % T_COUNT);
        return;
    }
    // Tablo bayrağı ayrışımı olmayan kod noktalarında ikili aramayı atlar.
    const mask: u16 = if (compat) data.PROP_NFKD_NO else data.PROP_NFD_NO;
    if (props(cp) & mask != 0) if (decompositionOf(cp, compat)) |d| {
        // Ayrışımlar kısadır (çoğu 2-3 öğe): öğe öğe eklenir, küçük `memcpy` çağrısı yapılmaz.
        try list.ensureUnusedCapacity(a, d.len);
        for (d) |x| list.appendAssumeCapacity(x);
        return;
    };
    try list.append(a, cp);
}

pub const QuickCheck = enum { yes, no, maybe };

/// UAX #15 §9 quick-check: `yes` ise `s` zaten `form` biçimindedir (normalleştirme kimliktir); `no` ise değildir;
/// `maybe` ise tam normalleştirme gerekir. Bayraklar Python `unicodedata`dan üretilir (No = tek başına kararsız
/// kod noktası, Maybe = bir birincil bileşimin ikinci öğesi); kümeler resmi NFC_QC/NFD_QC tablolarına eşit ya da
/// (Maybe) üst kümedir, dolayısıyla `yes` her zaman doğrudur. Geçersiz UTF-8 baytı ccc=0 başlangıç gibi davranır
/// (tam yolda da bileşimi keser ve dokunulmadan geçer).
pub fn quickCheck(s: []const u8, form: Form) QuickCheck {
    const no_mask: u16 = switch (form) {
        .nfc => data.PROP_NFC_NO,
        .nfd => data.PROP_NFD_NO,
        .nfkc => data.PROP_NFKC_NO,
        .nfkd => data.PROP_NFKD_NO,
    };
    const maybe_mask: u16 = if (form == .nfc or form == .nfkc) data.PROP_COMP_MAYBE else 0;
    var result: QuickCheck = .yes;
    var last: u16 = 0;
    var i: usize = 0;
    while (i < s.len) {
        // ASCII koşusu: 8 baytlık sözcüklerle atla (ASCII'nin ccc'si, ayrışımı ve bileşimi yoktur).
        if (s[i] < 0x80) {
            last = 0;
            i += 1;
            while (i + 8 <= s.len and std.mem.readInt(u64, s[i..][0..8], .little) & 0x8080808080808080 == 0) i += 8;
            continue;
        }
        const l = std.unicode.utf8ByteSequenceLength(s[i]) catch {
            last = 0;
            i += 1;
            continue;
        };
        if (i + l > s.len) {
            last = 0;
            i += 1;
            continue;
        }
        const cp = std.unicode.utf8Decode(s[i..][0..l]) catch {
            last = 0;
            i += 1;
            continue;
        };
        i += l;
        const p = props(cp);
        const cc = p & data.PROP_CCC_MASK;
        if (cc != 0 and last > cc) return .no;
        if (p & no_mask != 0) return .no;
        if (p & maybe_mask != 0) result = .maybe;
        last = cc;
    }
    return result;
}

/// Python `unicodedata.is_normalized` karşılığı: quick-check, yalnız `maybe`de tam normalleştirip karşılaştırır.
pub fn isNormalized(a: std.mem.Allocator, s: []const u8, form: Form) std.mem.Allocator.Error!bool {
    switch (quickCheck(s, form)) {
        .yes => return true,
        .no => return false,
        .maybe => {},
    }
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(a);
    try normalizeFull(a, s, form, &out);
    return std.mem.eql(u8, out.items, s);
}

fn composeCp(first: u32, second: u32) ?u32 {
    if (first >= L_BASE and first < L_BASE + L_COUNT and second >= V_BASE and second < V_BASE + V_COUNT) {
        return S_BASE + ((first - L_BASE) * V_COUNT + (second - V_BASE)) * T_COUNT;
    }
    if (first >= S_BASE and first < S_BASE + S_COUNT and (first - S_BASE) % T_COUNT == 0 and second > T_BASE and second < T_BASE + T_COUNT) {
        return first + (second - T_BASE);
    }
    if (first >= RAW_BASE or second >= RAW_BASE) return null;
    return data.composePair(first, second);
}

fn reorder(cps: []u32) void {
    var i: usize = 0;
    while (i < cps.len) {
        if (ccc(cps[i]) == 0) {
            i += 1;
            continue;
        }
        var j = i;
        while (j < cps.len and ccc(cps[j]) != 0) j += 1;
        // [i, j) aynı ccc≠0 koşusu: kararlı ekleme sıralaması
        var k = i + 1;
        while (k < j) : (k += 1) {
            const v = cps[k];
            const vc = ccc(v);
            var m = k;
            while (m > i and ccc(cps[m - 1]) > vc) : (m -= 1) cps[m] = cps[m - 1];
            cps[m] = v;
        }
        i = j;
    }
}

fn compose(cps: []u32) usize {
    if (cps.len == 0) return 0;
    var out: usize = 0; // yazma konumu
    var starter: ?usize = null;
    var last_class: u32 = 0;
    for (cps, 0..) |ch, idx| {
        const cc: u32 = ccc(ch);
        if (idx == 0) {
            cps[0] = ch;
            out = 1;
            if (cc == 0) {
                starter = 0;
                last_class = 0;
            } else last_class = 256;
            continue;
        }
        if (starter) |sp| {
            // Yalnız bir birincil bileşimin ikinci öğesi olabilen (Maybe) kod noktaları için çift tablosuna bak.
            if (ch >= MIN_COMBINING and props(ch) & data.PROP_COMP_MAYBE != 0) if (composeCp(cps[sp], ch)) |comp| {
                if (last_class < cc or last_class == 0) {
                    cps[sp] = comp;
                    continue;
                }
            };
        }
        if (cc == 0) {
            starter = out;
        }
        last_class = cc;
        cps[out] = ch;
        out += 1;
    }
    return out;
}

/// `s`yi `form`a göre normalleştirip UTF-8 olarak `out`a ekler. Quick-check `yes` (saf ASCII dahil) ise kopyalar.
pub fn normalize(a: std.mem.Allocator, s: []const u8, form: Form, out: *std.ArrayList(u8)) std.mem.Allocator.Error!void {
    if (quickCheck(s, form) == .yes) {
        try out.appendSlice(a, s);
        return;
    }
    try normalizeFull(a, s, form, out);
}

/// Tam yol: ayrıştır → kanonik sırala → (NFC/NFKC) yeniden birleştir. Quick-check'i çağıran zaten yaptıysa doğrudan çağrılabilir.
pub fn normalizeFull(a: std.mem.Allocator, s: []const u8, form: Form, out: *std.ArrayList(u8)) std.mem.Allocator.Error!void {
    const compat = form == .nfkc or form == .nfkd;
    var cps: std.ArrayList(u32) = .empty;
    defer cps.deinit(a);
    try cps.ensureTotalCapacity(a, s.len + s.len / 4);
    try out.ensureUnusedCapacity(a, s.len + s.len / 4);
    var i: usize = 0;
    while (i < s.len) {
        const b = s[i];
        if (b < 0x80) {
            try cps.append(a, b);
            i += 1;
            continue;
        }
        const l = std.unicode.utf8ByteSequenceLength(b) catch {
            try cps.append(a, RAW_BASE + b);
            i += 1;
            continue;
        };
        if (i + l > s.len) {
            try cps.append(a, RAW_BASE + b);
            i += 1;
            continue;
        }
        const cp = std.unicode.utf8Decode(s[i..][0..l]) catch {
            try cps.append(a, RAW_BASE + b);
            i += 1;
            continue;
        };
        try decomposeInto(&cps, a, cp, compat);
        i += l;
    }
    reorder(cps.items);
    var n = cps.items.len;
    if (form == .nfc or form == .nfkc) n = compose(cps.items);
    // v2.9.11 (F6.5): baytlar doğrudan yazılır (kod noktası başına küçük `appendSlice` → libc `memcpy` çağrısı profilde sürenin ~%25'iydi).
    try out.ensureUnusedCapacity(a, n * 4);
    for (cps.items[0..n]) |cp| {
        if (cp >= RAW_BASE) {
            out.appendAssumeCapacity(@intCast(cp - RAW_BASE));
        } else if (cp < 0x80) {
            out.appendAssumeCapacity(@intCast(cp));
        } else if (cp < 0x800) {
            out.appendAssumeCapacity(@intCast(0xC0 | (cp >> 6)));
            out.appendAssumeCapacity(@intCast(0x80 | (cp & 0x3F)));
        } else if (cp < 0x10000) {
            if (cp >= 0xD800 and cp <= 0xDFFF) continue; // `utf8Encode` gibi: vekil yarısı yazılmaz
            out.appendAssumeCapacity(@intCast(0xE0 | (cp >> 12)));
            out.appendAssumeCapacity(@intCast(0x80 | ((cp >> 6) & 0x3F)));
            out.appendAssumeCapacity(@intCast(0x80 | (cp & 0x3F)));
        } else {
            out.appendAssumeCapacity(@intCast(0xF0 | (cp >> 18)));
            out.appendAssumeCapacity(@intCast(0x80 | ((cp >> 12) & 0x3F)));
            out.appendAssumeCapacity(@intCast(0x80 | ((cp >> 6) & 0x3F)));
            out.appendAssumeCapacity(@intCast(0x80 | (cp & 0x3F)));
        }
    }
}

test "NFC/NFD/NFKC/NFKD temel örnekler" {
    const a = std.testing.allocator;
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(a);
    try normalize(a, "e\u{301}", .nfc, &out);
    try std.testing.expectEqualStrings("\u{E9}", out.items);
    out.clearRetainingCapacity();
    try normalize(a, "\u{E9}", .nfd, &out);
    try std.testing.expectEqualStrings("e\u{301}", out.items);
    out.clearRetainingCapacity();
    try normalize(a, "\u{FB01}", .nfkc, &out);
    try std.testing.expectEqualStrings("fi", out.items);
    out.clearRetainingCapacity();
    try normalize(a, "\u{AC01}", .nfd, &out);
    try std.testing.expectEqualStrings("\u{1100}\u{1161}\u{11A8}", out.items);
    out.clearRetainingCapacity();
    try normalize(a, "\u{1100}\u{1161}\u{11A8}", .nfc, &out);
    try std.testing.expectEqualStrings("\u{AC01}", out.items);
    out.clearRetainingCapacity();
    // kanonik sıralama: ccc 220 < 230
    try normalize(a, "a\u{301}\u{323}", .nfd, &out);
    try std.testing.expectEqualStrings("a\u{323}\u{301}", out.items);
}

test "2.2 aşama 2: hızlı yollar (ASCII kimlik, U+0300 alt sınırı) bütün biçimlerde sonuç değiştirmez" {
    const a = std.testing.allocator;
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(a);
    // saf ASCII: dört biçimde de kimlik
    inline for (.{ Form.nfc, Form.nfd, Form.nfkc, Form.nfkd }) |f| {
        out.clearRetainingCapacity();
        try normalize(a, "plain ASCII text 123", f, &out);
        try std.testing.expectEqualStrings("plain ASCII text 123", out.items);
    }
    // ASCII + birleştirme işareti: bileşim hâlâ çalışır (a + U+0308 -> ä, ASCII 'b' sonrası işaret yok)
    out.clearRetainingCapacity();
    try normalize(a, "ab a\u{308}b", .nfc, &out);
    try std.testing.expectEqualStrings("ab \u{E4}b", out.items);
    // sıralama: ccc 230 işaret ccc 220 işaretten önce gelirse yeniden sıralanır (q + U+0307 + U+0323 -> q + U+0323 + U+0307)
    out.clearRetainingCapacity();
    try normalize(a, "q\u{307}\u{323}", .nfd, &out);
    try std.testing.expectEqualStrings("q\u{323}\u{307}", out.items);
    // Hangul: algoritmik bileşim ikinci öğesi >= U+1161
    out.clearRetainingCapacity();
    try normalize(a, "\u{1100}\u{1161}\u{11A8}", .nfc, &out);
    try std.testing.expectEqualStrings("\u{AC01}", out.items);
    // geçersiz UTF-8 baytı geçer
    out.clearRetainingCapacity();
    try normalize(a, "a\xffb", .nfc, &out);
    try std.testing.expectEqualStrings("a\xffb", out.items);
}

test "P0.6: quick-check sağlamlığı — her kod noktası ve (taban + işaret) çiftinde `yes` ⇒ tam yol kimliktir" {
    // 4,4M tam normalleştirme: izleyen test ayırıcısı yerine her yinelemede sıfırlanan sabit tampon.
    var mem: [4096]u8 = undefined;
    var fba = std.heap.FixedBufferAllocator.init(&mem);
    const a = fba.allocator();
    var buf: [16]u8 = undefined;
    var cp: u32 = 0;
    while (cp < 0x110000) : (cp += 1) {
        if (cp >= 0xD800 and cp <= 0xDFFF) continue;
        fba.reset();
        var out: std.ArrayList(u8) = .empty;
        // tek kod noktası, ve 'a' + kod noktası (bileşim/sıralama bağlamı)
        const l = std.unicode.utf8Encode(@intCast(cp), buf[1..]) catch unreachable;
        buf[0] = 'a';
        for ([_][]const u8{ buf[1 .. 1 + l], buf[0 .. 1 + l] }) |s| {
            inline for (.{ Form.nfc, Form.nfd, Form.nfkc, Form.nfkd }) |f| {
                out.clearRetainingCapacity();
                try normalizeFull(a, s, f, &out);
                const same = std.mem.eql(u8, out.items, s);
                switch (quickCheck(s, f)) {
                    .yes => try std.testing.expect(same),
                    .no => try std.testing.expect(!same),
                    .maybe => {},
                }
                try std.testing.expectEqual(same, try isNormalized(a, s, f));
            }
        }
    }
}

test "P0.6: quick-check — sıralama ihlali `no`, birleşebilen işaret `maybe`, normal metin `yes`" {
    try std.testing.expectEqual(QuickCheck.yes, quickCheck("Merhaba d\u{FC}nya \u{11F}\u{FC}\u{15F}\u{F6}\u{E7}", .nfc));
    try std.testing.expectEqual(QuickCheck.no, quickCheck("Merhaba d\u{FC}nya", .nfd));
    try std.testing.expectEqual(QuickCheck.maybe, quickCheck("e\u{301}", .nfc));
    try std.testing.expectEqual(QuickCheck.yes, quickCheck("e\u{301}", .nfd));
    try std.testing.expectEqual(QuickCheck.no, quickCheck("q\u{307}\u{323}", .nfd));
    try std.testing.expectEqual(QuickCheck.yes, quickCheck("\u{AC01}", .nfc));
    try std.testing.expectEqual(QuickCheck.no, quickCheck("\u{AC01}", .nfd));
    try std.testing.expectEqual(QuickCheck.no, quickCheck("\u{FB01}", .nfkc));
    try std.testing.expectEqual(QuickCheck.yes, quickCheck("\u{FB01}", .nfc));
    try std.testing.expectEqual(QuickCheck.yes, quickCheck("a\xffb", .nfd));
    try std.testing.expectEqual(QuickCheck.yes, quickCheck("", .nfc));
}
