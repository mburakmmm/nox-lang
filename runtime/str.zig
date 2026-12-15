//! `str` için Alt-Faz B çalışma zamanı desteği — birleştirme (`+`) ve
//! ARC release (bkz. nox-teknik-spesifikasyon.md, stdlib fazı §B).
//!
//! `str` ARC-yönetimli bir heap tipidir (bkz. codegen_qbe/codegen.zig,
//! `isHeapManaged`) — bir string literali ile dinamik (birleştirilmiş) bir
//! string'in AYNI temsili (sıfırla-sonlanan bir C dizesi, hemen önünde 8
//! baytlık bir refcount) paylaşabilmesi İÇİN bilinçli bir tasarım (bkz.
//! `.string_lit`in codegen belge notu, `PINNED_REFCOUNT` hilesi).
//!
//! **`STR_HEADER_SIZE` (bkz. `shared/abi_layout.zig`nin belge notu):** `str`
//! artık ARC refcount başlığından SONRA, GERÇEK baytlardan ÖNCE, KENDİ
//! paketlenmiş bir başlık (bayt-uzunluğu + ascii-durumu) taşır —
//! `[ARC_HEADER_SIZE][STR_HEADER_SIZE (paketlenmiş)][baytlar...NUL]`.
//! Kamuya açık `str_ptr` (bu dosyanın DÖNDÜRDÜĞÜ HER işaretçi) PAKETLENMİŞ
//! başlığın HEMEN ARDINDAN, HÂLÂ geçerli bir NUL-sonlandırılmış bayt
//! dizisine işaret eder (`extern def` geçişi BOZULMAZ). `arc.*`
//! fonksiyonları (retain/predecrement/free) İSE `str_ptr - STR_HEADER_SIZE`
//! (`strArcPtr`) üzerinde çağrılmalıdır — `list`/`class`nin AKSİNE, `str`
//! İçin "kamuya açık işaretçi" İLE "arc payload işaretçisi" AYNI DEĞİLDİR.

const std = @import("std");
const wasm_host = @import("wasm_host.zig");
const arc = @import("alloc/arc.zig");
const asap_mod = @import("alloc/asap.zig");
const abi_layout = @import("abi_layout");
const diag_sink = @import("diag_sink");
const unicode = @import("unicode.zig");

const STR_HEADER_SIZE = abi_layout.STR_HEADER_SIZE;
pub const ASCII_UNKNOWN = abi_layout.STR_ASCII_UNKNOWN;
pub const ASCII_TRUE = abi_layout.STR_ASCII_TRUE;
pub const ASCII_FALSE = abi_layout.STR_ASCII_FALSE;
const ASCII_FALSE_UTF8 = abi_layout.STR_ASCII_FALSE_UTF8;

/// `str_ptr`den ARC payload işaretçisine (`arc.*` fonksiyonlarının
/// beklediği "gerçek" işaretçi) döner.
fn strArcPtr(str_ptr: [*:0]const u8) [*]u8 {
    const bytes: [*]u8 = @ptrCast(@constCast(str_ptr));
    return bytes - STR_HEADER_SIZE;
}

fn strHeaderField(str_ptr: [*:0]const u8) *align(1) i64 {
    return @ptrCast(strArcPtr(str_ptr));
}

/// **BULUNDU (bu ABI değişikliği sırasında, GERÇEK bir veri-bozulması
/// hatası)**: runtime'ın HER YERİNDE (`json.zig`nin `callMakeJsonValue`si,
/// `dict.zig`nin str-anahtar/değer retain'i, `http_server.zig`nin
/// `HttpRequest` alan retain'i, vb.) bir `str` işaretçisi ÜZERİNDE
/// `arc.nox_rc_retain`/`nox_rc_predecrement`/`nox_rc_release` DOĞRUDAN
/// (bare) çağrılıyordu — bu fonksiyonlar `payload_ptr - ARC_HEADER_SIZE`
/// formülünü kullanır, ki bu `list`/`class`/`dict`/`closure` İçin
/// DOĞRUDUR (kamuya açık işaretçi == arc payload işaretçisi) AMA `str`
/// İçin YANLIŞTIR (`str_ptr - ARC_HEADER_SIZE` GERÇEKTE paketlenmiş
/// uzunluk+ascii başlığının KENDİSİDİR, refcount DEĞİL — bkz. bu dosyanın
/// modül üstü notu) — bu YÜZDEN bir `str` üzerinde bare `arc.nox_rc_
/// retain`/`predecrement` çağrısı SESSİZCE paketlenmiş UZUNLUK alanını
/// artırır/azaltır (GERÇEKTEN gözlemlendi: JSON'dan decode edilen "hi"
/// stringi `nox_json_make_json_value`nin __init__ retain'ini telafi eden
/// BARE `arc.nox_rc_predecrement(s)` çağrısı YÜZÜNDEN "h"e KISALDI —
/// paketlenmiş uzunluk 2'den 1'e DÜŞTÜ, GERÇEK bayt İÇERİĞİ DEĞİŞMEDİ).
/// Runtime'ın (str.zig'in KENDİSİ DIŞINDAKİ) HERHANGİ bir dosyası bir
/// `str` işaretçisini retain/predecrement/release ETMESİ GEREKTİĞİNDE
/// `arc.nox_rc_*`i DOĞRUDAN DEĞİL, BU üç fonksiyonu KULLANMALIDIR.
pub fn nox_str_retain(str_ptr: ?[*:0]const u8) void {
    const p = str_ptr orelse return;
    arc.nox_rc_retain(strArcPtr(p));
}

pub fn nox_str_predecrement(str_ptr: ?[*:0]const u8) i32 {
    const p = str_ptr orelse return 0;
    return arc.nox_rc_predecrement(strArcPtr(p));
}

/// **BULUNDU (bu ABI değişikliği sırasında)**: runtime'ın KENDİ İÇİNDE
/// (`dict.zig`nin `nox_dict_keys`i, `thread_channel.zig`nin gönderim
/// yolu) `nox_str_concat(rt, existing_str, "")` "bu string'i bağımsız
/// bir kopya olarak KLONLA" İDİOMU olarak kullanılıyordu — bare `""`
/// (HİÇBİR ARC/STR başlığı TAŞIMAYAN, derleyicinin ürettiği bir Zig
/// KAYNAK-kodu literali) artık `strArcPtr`/`strHeaderField` üzerinden
/// KENDİSİNDEN ÖNCEKİ baytları (paketlenmiş uzunluk/ascii alanı OLARAK)
/// OKUMAYA çalışıldığında ÇÖP bellek okur — GERÇEK bir çökme/bozulma.
/// Bu PINNED (asla serbest bırakılmayan, `codegen.zig`nin `.data $strN`
/// yayınıyla AYNI ruh) tekil boş `str`, `""` yerine HER YERDE GÜVENLE
/// geçirilebilir.
const PinnedEmptyStr = extern struct {
    refcount: i64 = abi_layout.PINNED_REFCOUNT,
    header: i64 = abi_layout.packStrHeader(0, abi_layout.STR_ASCII_TRUE),
    data: [1]u8 = .{0},
};
var g_pinned_empty_str: PinnedEmptyStr = .{};

/// Bare bir `""` Zig literalinin YERİNE HER YERDE (test VEYA üretim kodu)
/// güvenle geçirilebilecek, GEÇERLİ başlıklı, PINNED, boş bir `str`.
pub fn nox_empty_str() [*:0]const u8 {
    return @ptrCast(&g_pinned_empty_str.data);
}

/// `runtime/stdlib_shims/*.zig`nin (HTTP gövdesi, dosya okuma, vb.) KEYFİ
/// bayt dizilerinden `str` inşa eden KANONİK yol — `dupeToNoxStr`nin
/// (`http_client.zig`, 8 dosyada ALIAS'lı + 6 dosyada BAĞIMSIZ kopyalanmış)
/// YERİNİ alır. Ascii-durumu BİLİNMEDİĞİNDEN (`ASCII_UNKNOWN`) SIFIR
/// tarama maliyetiyle inşa edilir — çözüm `ensureAsciiResolved`e
/// ERTELENİR. Runtime'ın KENDİ test dosyaları (`http_client.zig`/
/// `http_server.zig`/`dict.zig`/`thread_channel.zig`) DA aynı sebeple
/// (bare Zig literalleri HİÇBİR ARC/STR başlığı TAŞIMADIĞINDAN
/// `nox_str_concat`/`release`/vb. fonksiyonlara DOĞRUDAN geçirilemez)
/// BUNU kullanır.
pub fn nox_str_from_bytes(rt: ?*anyopaque, bytes: []const u8) ?[*:0]u8 {
    return allocStr(rt, bytes, ASCII_UNKNOWN);
}

/// C kütüphane sarmalayıcıları (`runtime/c_glue/*.c`, `noxclibs-*.a`) için: `p[0..n]`den yeni bir Nox `str` (ikili güvenli, ASCII durumu bilinmiyor).
pub export fn nox_str_from_bytes_c(rt: ?*anyopaque, p: ?[*]const u8, n: usize) ?[*:0]u8 {
    return allocStr(rt, if (p) |pp| pp[0..n] else &.{}, ASCII_UNKNOWN);
}

/// `len` baytlık, sıfırla-sonlanan YENİ bir Nox `str` tahsis eder ve veri işaretçisini döner;
/// çağıran `len` baytı DOĞRUDAN buraya yazar (ASCII durumu "bilinmiyor"). `nox_strings_*`
/// shim'leri önceden sonucu `page_allocator`dan (her çağrıda mmap/munmap) geçici bir arabelleğe
/// kurup `nox_str_from_bytes` ile ikinci kez kopyalıyordu: `join` Python'dan ~7x yavaştı.
pub fn nox_str_alloc_buf(rt: ?*anyopaque, len: usize) ?[*]u8 {
    const raw = arc.nox_rc_alloc(rt, STR_HEADER_SIZE + len + 1) orelse return null;
    const base: [*]u8 = @ptrCast(raw);
    const header: *align(1) i64 = @ptrCast(base);
    header.* = abi_layout.packStrHeader(len, ASCII_UNKNOWN);
    const data = base + STR_HEADER_SIZE;
    data[len] = 0;
    return data;
}

/// `needle`ın `haystack` içindeki ilk konumu (SIMD ilk-bayt araması + doğrulama; `nox.strings.index_of` ile
/// `in` operatörü paylaşır). `needle` BOŞ OLMAMALI. En kötü durum (needle'ın ilk baytı çok sık) O(n×m).
pub fn fastIndexOf(haystack: []const u8, needle: []const u8) ?usize {
    if (needle.len > haystack.len) return null;
    const first = needle[0];
    if (needle.len == 1) return std.mem.indexOfScalar(u8, haystack, first);
    // v2.9.3 (F1): ilk + son bayt çifti 32 baytlık SIMD ile süzülür (aday maskesi bit bit doğrulanır). İlk baytı sık olan iğnede
    // (`"12"` sayı listesinde) her aday için yeni bir `indexOfScalarPos` taraması kurmak Rust'tan ~7x yavaştı.
    const last_off = needle.len - 1;
    const fv: AsciiVec = @splat(first);
    const lv: AsciiVec = @splat(needle[last_off]);
    var i: usize = 0;
    while (i + last_off + 32 <= haystack.len) : (i += 32) {
        const a: AsciiVec = haystack[i..][0..32].*;
        const b: AsciiVec = haystack[i + last_off ..][0..32].*;
        var mask: u32 = @bitCast((a == fv) & (b == lv));
        while (mask != 0) : (mask &= mask - 1) {
            const pos = i + @ctz(mask);
            if (std.mem.eql(u8, haystack[pos + 1 ..][0 .. last_off - 1], needle[1..last_off])) return pos;
        }
    }
    var start: usize = i;
    while (std.mem.indexOfScalarPos(u8, haystack, start, first)) |pos| {
        if (pos + needle.len > haystack.len) return null;
        if (std.mem.eql(u8, haystack[pos..][0..needle.len], needle)) return pos;
        start = pos + 1;
    }
    return null;
}

/// `needle in haystack` (v1.145.0): alt-dize varsa 1, yoksa 0. Boş `needle` HER ZAMAN 1 (Python: `"" in s`).
pub export fn nox_str_contains(haystack: ?[*:0]const u8, needle: ?[*:0]const u8) i64 {
    const h = nox_str_slice(haystack orelse return 0);
    const n = nox_str_slice(needle orelse return 0);
    if (n.len == 0) return 1;
    return if (fastIndexOf(h, n) != null) 1 else 0;
}

/// O(1) — paketlenmiş başlıktan HAM BAYT uzunluğunu okur (artık `strlen`
/// TARAMASI YOK).
pub fn strByteLen(str_ptr: [*:0]const u8) u64 {
    return abi_layout.unpackStrLength(strHeaderField(str_ptr).*);
}

/// Dışarıya açık ascii-durumu: `UNKNOWN`/`TRUE`/`FALSE`. İç `STR_ASCII_FALSE_UTF8` (ascii değil + geçerli UTF-8,
/// yalnızca bu dosya kullanır) `FALSE` olarak verilir — böylece durumu başka bir dizeye kopyalayan hiçbir yol
/// "doğrulanmış UTF-8" işaretini YAYAMAZ (yeni dize bu işareti yalnızca `markValidUtf8` ile alır).
pub fn strAsciiState(str_ptr: [*:0]const u8) u64 {
    return normAsciiState(strAsciiStateRaw(str_ptr));
}

inline fn normAsciiState(state: u64) u64 {
    return if (state == ASCII_FALSE_UTF8) ASCII_FALSE else state;
}

fn strAsciiStateRaw(str_ptr: [*:0]const u8) u64 {
    return abi_layout.unpackStrAsciiState(strHeaderField(str_ptr).*);
}

fn setStrAsciiState(str_ptr: [*:0]const u8, state: u64) void {
    const h = strHeaderField(str_ptr);
    const len = abi_layout.unpackStrLength(h.*);
    h.* = abi_layout.packStrHeaderCap(len, state, abi_layout.unpackStrCapExp(h.*));
}

/// O(1) — paketlenmiş uzunluktan bir Zig dilimi üretir; `runtime/
/// stdlib_shims/`nin `std.mem.span(nox_str_param)` (bir tam `strlen`
/// taraması) yerine kullanması İçin dışa açılır.
pub fn nox_str_slice(str_ptr: [*:0]const u8) []const u8 {
    return str_ptr[0..@intCast(strByteLen(str_ptr))];
}

/// Paketlenmiş ascii-durumunu OKUR; "bilinmiyor" İSE (artık O(1) BİLİNEN
/// uzunlukla SINIRLI) baytları BİR KEZ tarar, SONUCU header'a YAZARAK
/// önbellekler (gelecekteki TÜM çağrılar İçin), döner.
///
/// **Atomik OLMASI GEREKMEZ**: `runtime/alloc/asap.zig`nin `arc_owner_pool`
/// belge notu, Nox'un ARC nesnelerinin ASLA GERÇEK paralel erişime
/// AÇILMADIĞINI belirtir; `nox.thread`/`ThreadChannel` bir `str`i GERÇEK
/// OS iş parçacıkları ARASINDA geçirirken HER ZAMAN derin kopyalar (bkz.
/// `thread_bridge.zig`/`thread_channel.zig`) — AYNI ARC `str` nesnesi İKİ
/// GERÇEK OS iş parçacığı TARAFINDAN ASLA eşzamanlı TUTULMAZ. Düz bir
/// oku/değiştir/yaz, refcount'un KENDİSİYLE AYNI güvenlik varsayımı
/// altında yeterlidir.
const AsciiVec = @Vector(32, u8);

/// Tüm baytlar < 0x80 mi? 32 baytlık SIMD tarama + skaler kuyruk (v2.1.60: 1 MB'lık bir `len()` taraması skalerde ~0.3 ms'ydi).
pub fn isAsciiBytes(bytes: []const u8) bool {
    var i: usize = 0;
    while (i + 32 <= bytes.len) : (i += 32) {
        const v: AsciiVec = bytes[i..][0..32].*;
        if (@reduce(.Or, v >= @as(AsciiVec, @splat(0x80)))) return false;
    }
    while (i < bytes.len) : (i += 1) if (bytes[i] >= 0x80) return false;
    return true;
}

/// Stdlib kabukları için: başlıktaki ascii durumu (bilinmiyorsa bir kez taranıp önbelleklenir).
pub fn strIsAsciiCached(str_ptr: [*:0]const u8) bool {
    return ensureAsciiResolved(str_ptr);
}

/// `nox_str_alloc_buf` ile yeni tahsis edilmiş (henüz paylaşılmamış) ve tamamı ASCII olarak yazılmış dizeyi işaretler.
pub fn markFreshAscii(data: [*]u8) void {
    setStrAsciiState(@ptrCast(data), ASCII_TRUE);
}

fn ensureAsciiResolved(str_ptr: [*:0]const u8) bool {
    const state = strAsciiState(str_ptr);
    if (state != ASCII_UNKNOWN) return state == ASCII_TRUE;
    const bytes = nox_str_slice(str_ptr);
    const is_ascii = isAsciiBytes(bytes);
    setStrAsciiState(str_ptr, if (is_ascii) ASCII_TRUE else ASCII_FALSE);
    return is_ascii;
}

/// Kısa dilimler için satır içi kopya (`str` üretimi küçük dizelerle doludur: `str(i)`, `a + "x"`, f-string parçaları): her biri için libc `memmove` çağrısı yerine örtüşen 8/4/1 baytlık yükleme+saklama.
/// 16 baytı aşan kopya `@memcpy`ye gider. `dst`/`src` örtüşmez.
inline fn copyShort(dst: [*]u8, src: [*]const u8, n: usize) void {
    if (n > 16) {
        @memcpy(dst[0..n], src[0..n]);
    } else if (n >= 8) {
        const a = @as(*align(1) const u64, @ptrCast(src)).*;
        const b = @as(*align(1) const u64, @ptrCast(src + n - 8)).*;
        @as(*align(1) u64, @ptrCast(dst)).* = a;
        @as(*align(1) u64, @ptrCast(dst + n - 8)).* = b;
    } else if (n >= 4) {
        const a = @as(*align(1) const u32, @ptrCast(src)).*;
        const b = @as(*align(1) const u32, @ptrCast(src + n - 4)).*;
        @as(*align(1) u32, @ptrCast(dst)).* = a;
        @as(*align(1) u32, @ptrCast(dst + n - 4)).* = b;
    } else if (n > 0) {
        dst[0] = src[0];
        dst[n / 2] = src[n / 2];
        dst[n - 1] = src[n - 1];
    }
}

/// `str`-üreten HER fonksiyonun kullandığı TEK tahsis sarmalayıcısı —
/// `nox_rc_alloc(rt, STR_HEADER_SIZE + bytes.len + 1)` çağırır, paketlenmiş
/// başlığı (`ascii_state` — çağıran ÇOĞU ZAMAN bunu SIFIR maliyetle
/// biliyorsa dolduru, aksi halde `ASCII_UNKNOWN` geçirip çözümlemeyi
/// `ensureAsciiResolved`e ERTELER) yazar, baytları kopyalar, kamuya açık
/// `str_ptr`yi (paketlenmiş başlığın ARDINDAN) döner.
pub fn allocStr(rt: ?*anyopaque, bytes: []const u8, ascii_state: u64) ?[*:0]u8 {
    const raw = arc.nox_rc_alloc(rt, STR_HEADER_SIZE + bytes.len + 1) orelse return null;
    const base: [*]u8 = @ptrCast(raw);
    const header: *align(1) i64 = @ptrCast(base);
    header.* = abi_layout.packStrHeader(bytes.len, ascii_state);
    const data = base + STR_HEADER_SIZE;
    copyShort(data, bytes.ptr, bytes.len);
    data[bytes.len] = 0;
    return @ptrCast(data);
}

/// Host'un düz bir C dizisinden Nox `str`'i üretmesi için. Dönüş refcount 1
/// taşır; çağıran `nox_str_release` ile bırakır. `null` girdi `null` döner.
pub export fn nox_str_from_cstr(rt: ?*anyopaque, s: ?[*:0]const u8) ?[*:0]u8 {
    const p = s orelse return null;
    return allocStr(rt, std.mem.span(p), ASCII_UNKNOWN);
}

/// `a`+`b`nin birleşimi olan YENİ, sıfırla-sonlanan bir dize tahsis eder
/// (refcount 1 ile başlar, `nox_rc_alloc` üzerinden — ARC havuzundan
/// faydalanır). `a`/`b` NE değiştirilir NE serbest bırakılır — çağıranın
/// (codegen'in `genBinary`i) kendi ARC kuralları operandların releaser'ını
/// AYRICA yönetir. Ascii-durumu: HER İKİ operand da ÇÖZÜLMÜŞ-ascii İSE
/// sonuç ascii; HERHANGİ biri ÇÖZÜLMÜŞ-ascii-DEĞİL İSE sonuç ascii-değil
/// (KISA-DEVRE, TARAMA GEREKMEZ); AKSİ HALDE (herhangi biri "bilinmiyor")
/// sonuç DA "bilinmiyor" — concat'ı yavaşlatacak bir tarama ASLA zorlanmaz.
pub export fn nox_str_concat(rt: ?*anyopaque, a: ?[*:0]const u8, b: ?[*:0]const u8) ?[*:0]u8 {
    const pa = a orelse return null;
    const pb = b orelse return null;
    const len_a = strByteLen(pa);
    const len_b = strByteLen(pb);
    const total_len = len_a + len_b;

    const ascii_a = strAsciiState(pa);
    const ascii_b = strAsciiState(pb);
    const ascii_state: u64 = blk: {
        if (ascii_a == ASCII_FALSE or ascii_b == ASCII_FALSE) break :blk ASCII_FALSE;
        if (ascii_a == ASCII_TRUE and ascii_b == ASCII_TRUE) break :blk ASCII_TRUE;
        break :blk ASCII_UNKNOWN;
    };

    const raw = arc.nox_rc_alloc(rt, @intCast(STR_HEADER_SIZE + total_len + 1)) orelse return null;
    const base: [*]u8 = @ptrCast(raw);
    const header: *align(1) i64 = @ptrCast(base);
    header.* = abi_layout.packStrHeader(total_len, ascii_state);
    const data = base + STR_HEADER_SIZE;
    copyShort(data, pa, @intCast(len_a));
    copyShort(data + @as(usize, @intCast(len_a)), pb, @intCast(len_b));
    data[@intCast(total_len)] = 0;
    return @ptrCast(data);
}

/// 2.2 aşama 12: f-string zinciri için TEK tahsisli birleştirme. `parts`, `n` adet (etiket, değer) çiftidir (her biri 2 x i64): etiket 0 = değer bir `str` işaretçisi,
/// etiket 1 = değer düz bir `int` (ondalık yazılır). Önceden `f"{a}:{b}"` her `str(int)` için ve her `+` için ayrı bir ARC dizesi tahsis ediyordu (4 tahsis); bu işlev
/// tek bir tahsisle sonucu yazar. Anlam, parçaların soldan sağa `str(x)` + `+` zinciriyle birebir aynıdır (ASCII bayrağı dahil). Bir `str` parçası null ise `nox_str_concat` gibi null döner.
pub export fn nox_str_concat_n(rt: ?*anyopaque, parts: ?[*]const i64, n: i64) ?[*:0]u8 {
    const ps = parts orelse return null;
    const count: usize = @intCast(n);
    var total: u64 = 0;
    var any_false = false;
    var all_true = true;
    var i: usize = 0;
    while (i < count) : (i += 1) {
        const tag = ps[2 * i];
        const val = ps[2 * i + 1];
        if (tag == 0) {
            const p: [*:0]const u8 = @ptrFromInt(@as(usize, @intCast(val)));
            total += strByteLen(p);
            const st = strAsciiState(p);
            if (st == ASCII_FALSE) any_false = true;
            if (st != ASCII_TRUE) all_true = false;
        } else {
            total += intDecimalLen(val);
        }
    }
    const ascii_state: u64 = if (any_false) ASCII_FALSE else if (all_true) ASCII_TRUE else ASCII_UNKNOWN;
    const raw = arc.nox_rc_alloc(rt, @intCast(STR_HEADER_SIZE + total + 1)) orelse return null;
    const base: [*]u8 = @ptrCast(raw);
    const header: *align(1) i64 = @ptrCast(base);
    header.* = abi_layout.packStrHeader(total, ascii_state);
    const data = base + STR_HEADER_SIZE;
    var off: usize = 0;
    i = 0;
    while (i < count) : (i += 1) {
        const val = ps[2 * i + 1];
        if (ps[2 * i] == 0) {
            const p: [*:0]const u8 = @ptrFromInt(@as(usize, @intCast(val)));
            const l: usize = @intCast(strByteLen(p));
            copyShort(data + off, p, l);
            off += l;
        } else {
            off += writeIntDecimal(data + off, val);
        }
    }
    data[@intCast(total)] = 0;
    return @ptrCast(data);
}

/// `v`nin ondalık yazımının bayt uzunluğu (eksi işareti dahil; `i64` en küçük değeri dahil). `log10` tabanlı O(1) (önceden basamak başına bir bölme döngüsü).
fn intDecimalLen(v: i64) u64 {
    const u: u64 = if (v < 0) 0 -% @as(u64, @bitCast(v)) else @as(u64, @bitCast(v));
    const digits: u64 = if (u == 0) 1 else @as(u64, std.math.log10_int(u)) + 1;
    return digits + @intFromBool(v < 0);
}

const DIGIT_PAIRS: *const [200]u8 = blk: {
    var t: [200]u8 = undefined;
    for (0..100) |i| {
        t[2 * i] = '0' + @as(u8, @intCast(i / 10));
        t[2 * i + 1] = '0' + @as(u8, @intCast(i % 10));
    }
    const final = t;
    break :blk &final;
};

/// `v`yi `dst`ye ondalık yazar, yazılan bayt sayısını döner (`intDecimalLen(v)` kadar). Sondan başa, iki basamak birden.
fn writeIntDecimal(dst: [*]u8, v: i64) usize {
    var u: u64 = if (v < 0) 0 -% @as(u64, @bitCast(v)) else @as(u64, @bitCast(v));
    const len: usize = @intCast(intDecimalLen(v));
    var pos: usize = len;
    while (u >= 100) {
        const r: usize = @intCast(u % 100);
        u /= 100;
        pos -= 2;
        dst[pos] = DIGIT_PAIRS[2 * r];
        dst[pos + 1] = DIGIT_PAIRS[2 * r + 1];
    }
    if (u >= 10) {
        const r: usize = @intCast(u);
        pos -= 2;
        dst[pos] = DIGIT_PAIRS[2 * r];
        dst[pos + 1] = DIGIT_PAIRS[2 * r + 1];
    } else {
        pos -= 1;
        dst[pos] = @intCast('0' + u);
    }
    if (v < 0) dst[0] = '-';
    return len;
}

test "fastIndexOf: SIMD ilk/son bayt süzgeci std.mem.indexOf ile aynı (tüm uzunluklar, sık ilk bayt, kuyruk)" {
    var hay: [300]u8 = undefined;
    var seed: u32 = 12345;
    for (0..40) |round| {
        for (&hay) |*c| {
            seed = seed *% 1103515245 +% 12345;
            c.* = "1122xy"[(seed >> 16) % (2 + round % 5)];
        }
        var hl: usize = 0;
        while (hl <= hay.len) : (hl += 7) {
            const needles = [_][]const u8{ "1", "12", "21", "112", "1212", "2x", "y", "122112211221122112211221122112211", "zz" };
            for (needles) |nd| {
                try std.testing.expectEqual(std.mem.indexOf(u8, hay[0..hl], nd), fastIndexOf(hay[0..hl], nd));
                if (hl > 3) try std.testing.expectEqual(std.mem.indexOf(u8, hay[3..hl], nd), fastIndexOf(hay[3..hl], nd));
            }
        }
    }
}

test "nox_str_concat_n: str + int parçaları str(x) + zinciriyle birebir aynı sonucu verir" {
    const asap = @import("alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    const colon = nox_str_from_bytes(rt, ":") orelse return error.AllocFailed;
    defer nox_str_release(rt, colon);
    const tail = nox_str_from_bytes(rt, " caf\xc3\xa9") orelse return error.AllocFailed;
    defer nox_str_release(rt, tail);
    const cases = [_]i64{ 0, 7, 9, 10, 99, 100, 101, 999, 1000, -1, -9, -10, -99, -100, 42, -42, 12345, 1234567890123, std.math.maxInt(i64), std.math.minInt(i64) };
    for (cases) |a| {
        for (cases) |b| {
            const parts = [_]i64{ 1, a, 0, @intCast(@intFromPtr(colon)), 1, b, 0, @intCast(@intFromPtr(tail)) };
            const got = nox_str_concat_n(rt, &parts, 4) orelse return error.ConcatFailed;
            defer nox_str_release(rt, got);
            var buf: [128]u8 = undefined;
            const want = try std.fmt.bufPrint(&buf, "{d}:{d} caf\xc3\xa9", .{ a, b });
            try std.testing.expectEqualStrings(want, std.mem.span(got));
            try std.testing.expectEqual(@as(u64, want.len), strByteLen(got));
            // `nox_str_from_bytes` ASCII durumunu taramaz (UNKNOWN): birleşik durum `nox_str_concat` ile aynı kurala uyar.
            try std.testing.expectEqual(ASCII_UNKNOWN, strAsciiState(got));
        }
    }
    // saf ASCII parçalar: ASCII bayrağı doğru
    const ascii_colon = allocStr(rt, ":", ASCII_TRUE) orelse return error.AllocFailed;
    defer nox_str_release(rt, ascii_colon);
    const parts2 = [_]i64{ 1, 5, 0, @intCast(@intFromPtr(ascii_colon)) };
    const g2 = nox_str_concat_n(rt, &parts2, 2) orelse return error.ConcatFailed;
    defer nox_str_release(rt, g2);
    try std.testing.expectEqualStrings("5:", std.mem.span(g2));
    try std.testing.expectEqual(ASCII_TRUE, strAsciiState(g2));
    // gerçekten ASCII olmayan parça: durum FALSE
    const non_ascii = allocStr(rt, "\xc3\xa9", ASCII_FALSE) orelse return error.AllocFailed;
    defer nox_str_release(rt, non_ascii);
    const parts3 = [_]i64{ 1, 5, 0, @intCast(@intFromPtr(non_ascii)) };
    const g3 = nox_str_concat_n(rt, &parts3, 2) orelse return error.ConcatFailed;
    defer nox_str_release(rt, g3);
    try std.testing.expectEqual(ASCII_FALSE, strAsciiState(g3));
}

/// Sınıf `__str__`/`__repr__` sonucunu stdout'a yazar. QBE'nin Windows
/// variadic `printf("%s", p)` çağrısı yerine uzunluğu başlıktan okur;
/// `null` ve boş dize bir şey yazmaz (Windows CRT `printf("%s", NULL)`
/// erişim ihlali yapar). Satır sonu EKLEMEZ.
pub export fn nox_print_str(s: ?[*:0]const u8) void {
    const p = s orelse return;
    const bytes = nox_str_slice(p);
    if (bytes.len == 0) return;
    const builtin = @import("builtin");
    // Freestanding'de libc yok; `printf("%s")` ile aynı tanı çıkışına yazılır.
    // Hosted'de QBE'nin kendi `printf` çağrılarıyla AYNI stdio tamponu
    // kullanılmalı — ham `write` tamponu atlar ve `[` köşeli parantezi
    // metinden SONRA görünür.
    if (comptime wasm_host.is_freestanding_wasm) {
        // wasm32-freestanding (ADR-013): stdout `nox_host.write(1, ...)`.
        _ = wasm_host.write(1, bytes.ptr, bytes.len);
        return;
    }
    if (comptime builtin.os.tag == .freestanding or builtin.os.tag == .other) {
        diag_sink.diagSink()(null, bytes.ptr, bytes.len);
        return;
    }
    const c = struct {
        extern "c" fn printf(fmt: [*:0]const u8, ...) c_int;
    };
    _ = c.printf("%s", p);
    @import("stdout_flush.zig").flushStdout();
}

/// `print(s)` (tek `str` argümanı) için: metin + satır sonu TEK `printf` çağrısıyla yazılır, böylece M:N havuzunda iki işçinin çıktısı satır ortasında birbirine girmez (`nox_print_str` +
/// ayrı `printf("\n")` iki çağrıydı). `null`/boş dize yalnızca satır sonu basar.
pub export fn nox_println_str(s: ?[*:0]const u8) void {
    const builtin = @import("builtin");
    if (comptime wasm_host.is_freestanding_wasm) {
        if (s) |p| {
            const bytes = nox_str_slice(p);
            if (bytes.len > 0) _ = wasm_host.write(1, bytes.ptr, bytes.len);
        }
        _ = wasm_host.write(1, "\n", 1);
        return;
    }
    if (comptime builtin.os.tag == .freestanding or builtin.os.tag == .other) {
        if (s) |p| {
            const bytes = nox_str_slice(p);
            if (bytes.len > 0) diag_sink.diagSink()(null, bytes.ptr, bytes.len);
        }
        diag_sink.diagSink()(null, "\n", 1);
        return;
    }
    const c = struct {
        extern "c" fn printf(fmt: [*:0]const u8, ...) c_int;
    };
    if (s) |p| {
        if (nox_str_slice(p).len > 0) {
            _ = c.printf("%s\n", p);
        } else _ = c.printf("\n");
    } else _ = c.printf("\n");
    @import("stdout_flush.zig").flushStdout();
}

test "nox_str_from_cstr baslikli bir str uretir" {
    const asap = @import("alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    const copied = nox_str_from_cstr(rt, "nox") orelse return error.AllocFailed;
    defer nox_str_release(rt, copied);
    const suffix = nox_str_from_cstr(rt, "/suite.txt") orelse return error.AllocFailed;
    defer nox_str_release(rt, suffix);
    const joined = nox_str_concat(rt, copied, suffix) orelse return error.AllocFailed;
    defer nox_str_release(rt, joined);
    try std.testing.expectEqualStrings("nox/suite.txt", std.mem.span(joined));
}

test "nox_print_str null ve bos dizide yazmadan doner" {
    nox_print_str(null);
    const asap = @import("alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    const empty = allocStr(rt, "", ASCII_TRUE) orelse return error.AllocFailed;
    defer nox_str_release(rt, empty);
    nox_print_str(empty);
}

/// v1.142.17: `s = s + x` (yerel `s`, `x` ifadelerinde `s` geçmiyor) için yerinde büyütme. `a`
/// (değişkenin KENDİ referansı) TÜKETİLİR, dönen dize +1 sahiplidir; `b` ödünç alınır.
/// Münhasır (refcount == 1, literal/pinned DEĞİL) ve kapasite yetiyorsa aynı blokta ekler; yoksa
/// (amortize) büyütülmüş yeni blok açar, eskisini serbest bırakır. Küçük bloklar (havuz sınıfı ≤ 8 KiB)
/// havuz sınıfının örtük boşluğundan yararlanır (serbest bırakma boyutu aynı sınıfa düşer);
/// büyük bloklar başlıktaki `cap_exp` ile 2'nin kuvvetine yuvarlanır. Önceden her ekleme tüm
/// dizeyi kopyalıyordu (200K `s = s + "ab"` = 2.6 s, O(n²)).
pub export fn nox_str_append(rt: ?*anyopaque, a: ?[*:0]u8, b: ?[*:0]const u8) ?[*:0]u8 {
    const pa = a orelse return nox_str_concat(rt, a, b);
    const pb = b orelse {
        const r = nox_str_concat(rt, a, b);
        nox_str_release(rt, a);
        return r;
    };
    const hdr_ptr = strHeaderField(pa);
    const hdr = hdr_ptr.*;
    const len_a: usize = @intCast(abi_layout.unpackStrLength(hdr));
    const len_b: usize = @intCast(strByteLen(pb));
    const total = len_a + len_b;
    const cap_exp = abi_layout.unpackStrCapExp(hdr);

    const ascii_a = normAsciiState(abi_layout.unpackStrAsciiState(hdr));
    const ascii_b = strAsciiState(pb);
    const ascii_state: u64 = blk: {
        if (ascii_a == ASCII_FALSE or ascii_b == ASCII_FALSE) break :blk ASCII_FALSE;
        if (ascii_a == ASCII_TRUE and ascii_b == ASCII_TRUE) break :blk ASCII_TRUE;
        break :blk ASCII_UNKNOWN;
    };

    const arc_ptr = strArcPtr(pa);
    const rc_word: *const i64 = @ptrCast(@alignCast(arc_ptr - abi_layout.ARC_HEADER_SIZE));
    // Faz 9.0 F6: başka bir işçinin az önce bıraktığı (atomik azaltılmış) referansı görmek için acquire — Rust `Arc::get_mut` ile aynı desen.
    const unique = (if (comptime @import("builtin").cpu.arch.isWasm()) rc_word.* else @atomicLoad(i64, rc_word, .acquire)) == 1;
    const need_payload = STR_HEADER_SIZE + total + 1;
    if (unique) {
        const cap_payload: usize = if (cap_exp != 0)
            (@as(usize, 1) << @intCast(cap_exp))
        else
            arc.poolSlotPayloadSize(STR_HEADER_SIZE + len_a + 1);
        if (need_payload <= cap_payload) {
            const data: [*]u8 = @ptrCast(pa);
            @memcpy(data[len_a..][0..len_b], pb[0..len_b]); // tek baytlık eklemede libc `memcpy` satır içi kopyadan ~%30 hızlı ölçüldü (str_concat_1M)
            data[total] = 0;
            hdr_ptr.* = abi_layout.packStrHeaderCap(total, ascii_state, cap_exp);
            return pa;
        }
    }
    return strAppendGrow(rt, a, pa, pb, len_a, len_b, ascii_state, need_payload);
}

/// `nox_str_append`ın yavaş yolu (paylaşılan ya da kapasitesi yetmeyen dize: yeni blok açılır). Ayrı ve `noinline`: aksi halde tahsis/serbest bırakma kodu `nox_str_append`a
/// satır içi girip işlevin yığın çerçevesini/yedeklenen yazmaç sayısını büyütür ve her tek baytlık eklemenin (hızlı yol) maliyetini ~2x artırırdı (v2.2.9, str_concat_1M).
noinline fn strAppendGrow(rt: ?*anyopaque, a: ?[*:0]u8, pa: [*:0]u8, pb: [*:0]const u8, len_a: usize, len_b: usize, ascii_state: u64, need_payload: usize) ?[*:0]u8 {
    @branchHint(.cold);
    const total = len_a + len_b;
    // Yeni blok: büyük boyutta kapasiteyi 2'nin kuvvetine yuvarla (amortize büyüme).
    var alloc_payload: usize = need_payload;
    var new_cap_exp: u64 = 0;
    if (!arc.poolFits(need_payload)) {
        alloc_payload = std.math.ceilPowerOfTwo(usize, need_payload) catch need_payload;
        if (alloc_payload != need_payload) new_cap_exp = std.math.log2_int(usize, alloc_payload);
    }
    const raw = arc.nox_rc_alloc(rt, alloc_payload) orelse return null;
    const base: [*]u8 = @ptrCast(raw);
    const nh: *align(1) i64 = @ptrCast(base);
    nh.* = abi_layout.packStrHeaderCap(total, ascii_state, new_cap_exp);
    const data = base + STR_HEADER_SIZE;
    @memcpy(data[0..len_a], pa[0..len_a]);
    @memcpy(data[len_a..][0..len_b], pb[0..len_b]);
    data[total] = 0;
    nox_str_release(rt, a);
    return @ptrCast(data);
}

/// `ptr`nin refcount'unu bir azaltır; sıfıra/altına düşerse belleği
/// (`STR_HEADER_SIZE + bayt-uzunluğu + 1` — `nox_rc_alloc`a verilenle AYNI
/// hesap) gerçekten serbest bırakır. Pinned (literal) dizeler İÇİN
/// predecrement asla sıfıra düşmeyeceğinden bu HİÇBİR ZAMAN gerçekten
/// serbest bırakmaz.
pub export fn nox_str_release(rt: ?*anyopaque, ptr: ?[*:0]u8) void {
    const p = ptr orelse return;
    const arc_ptr = strArcPtr(p);
    if (arc.nox_rc_predecrement(arc_ptr) != 0) {
        arc.nox_rc_free_payload(rt, arc_ptr, abi_layout.strPayloadSize(strHeaderField(p).*));
    }
}

/// Faz GG.1 (bkz. nox-teknik-spesifikasyon.md — performans fazı): `nox_str_release`in
/// AYNISI, ama predecrement adımı ÇIKARILMIŞ — `codegen.zig`nin `releaseValueIfSet`i
/// ARTIK predecrement'i (`emitInlinePredecrement` İLE AYNI desen) DOĞRUDAN QBE IR'ına
/// inline ediyor (`nox_rc_retain`/`predecrement`in class/list İçin ZATEN yaptığı GİBİ) —
/// bu, HER `str` release'inde (pinned/literal dizeler DAHİL, ki HİÇBİR ZAMAN
/// gerçekten serbest bırakılmazlar) tam bir fonksiyon çağrısı maliyetini ORTADAN
/// KALDIRIR; yalnızca refcount GERÇEKTEN sıfıra/altına düştüğünde (NADİR yol) BU
/// fonksiyon çağrılır — gerçek serbest bırakma İçin. `ptr`nin KENDİSİ null OLAMAZ
/// (çağıran taraf, `releaseValueIfSet`in KENDİ null-kontrolü ZATEN GEÇTİKTEN SONRA
/// buraya gelir).
pub export fn nox_str_free_now(rt: ?*anyopaque, ptr: [*:0]u8) void {
    const arc_ptr = strArcPtr(ptr);
    arc.nox_rc_free_payload(rt, arc_ptr, abi_layout.strPayloadSize(strHeaderField(ptr).*));
}

test "nox_str_contains alt-dize arar (boş needle her zaman 1)" {
    const asap = @import("alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    const hay = allocStr(rt, "hello world", ASCII_UNKNOWN) orelse return error.AllocFailed;
    defer nox_str_release(rt, hay);
    const yes = allocStr(rt, "lo w", ASCII_UNKNOWN) orelse return error.AllocFailed;
    defer nox_str_release(rt, yes);
    const no = allocStr(rt, "xyz", ASCII_UNKNOWN) orelse return error.AllocFailed;
    defer nox_str_release(rt, no);
    const longer = allocStr(rt, "hello world!", ASCII_UNKNOWN) orelse return error.AllocFailed;
    defer nox_str_release(rt, longer);
    const empty = allocStr(rt, "", ASCII_UNKNOWN) orelse return error.AllocFailed;
    defer nox_str_release(rt, empty);

    try std.testing.expectEqual(@as(i64, 1), nox_str_contains(hay, yes));
    try std.testing.expectEqual(@as(i64, 0), nox_str_contains(hay, no));
    try std.testing.expectEqual(@as(i64, 0), nox_str_contains(hay, longer));
    try std.testing.expectEqual(@as(i64, 1), nox_str_contains(hay, empty));
    try std.testing.expectEqual(@as(i64, 1), nox_str_contains(empty, empty));
}

test "nox_str_alloc_buf yazılabilir, uzunluk başlıklı, sıfırla sonlanan dize verir" {
    const asap = @import("alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    const buf = nox_str_alloc_buf(rt, 5) orelse return error.AllocFailed;
    @memcpy(buf[0..5], "salut");
    const s: [*:0]u8 = @ptrCast(buf);
    defer nox_str_release(rt, s);
    try std.testing.expectEqual(@as(u64, 5), strByteLen(s));
    try std.testing.expectEqualStrings("salut", std.mem.sliceTo(s, 0));

    const empty = nox_str_alloc_buf(rt, 0) orelse return error.AllocFailed;
    const e: [*:0]u8 = @ptrCast(empty);
    defer nox_str_release(rt, e);
    try std.testing.expectEqual(@as(u64, 0), strByteLen(e));
    try std.testing.expectEqual(@as(u8, 0), e[0]);
}

test "nox_str_concat iki dizeyi doğru birleştirir, sıfırla sonlanır" {
    const asap = @import("alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    const a = allocStr(rt, "merhaba ", ASCII_UNKNOWN) orelse return error.AllocFailed;
    defer nox_str_release(rt, a);
    const b = allocStr(rt, "dünya", ASCII_UNKNOWN) orelse return error.AllocFailed;
    defer nox_str_release(rt, b);

    const result = nox_str_concat(rt, a, b) orelse return error.ConcatFailed;
    defer nox_str_release(rt, result);
    try std.testing.expectEqualStrings("merhaba dünya", std.mem.sliceTo(result, 0));
    try std.testing.expectEqual(@as(u64, "merhaba dünya".len), strByteLen(result));
}

/// Stdlib fazı §E: `str(x)`/`int(s)`/`float(s)` çekirdek dönüşüm
/// yerleşiklerinin çalışma zamanı desteği — `print`/`len` İLE AYNI, checker/
/// codegen'de ÖZEL işlenen (bkz. `checker.zig`nin `checkCall`ı,
/// `codegen.zig`nin `genCall`ı) yerleşikler, `extern def` DEĞİLLER.
///
/// `nox_int_to_str`/`nox_float_to_str` HER ZAMAN başarılıdır (bir `int`/
/// `float` değeri ASLA "geçersiz" olamaz) — ARC'lı YENİ bir `str` döner;
/// çıktı (rakam/`.`/`-`) HER ZAMAN ascii, SIFIR maliyetle `ASCII_TRUE`
/// sabitlenir. `nox_str_to_int`/`nox_str_to_float` İSE ayrıştırma
/// BAŞARISIZ olabilir — bu yüzden codegen ÖNCE karşılık gelen
/// `nox_str_is_valid_*`yi çağırıp (bir `ValueError` `raise` etmesi
/// gerekip gerekmediğine karar vermek için), YALNIZCA geçerliyse gerçek
/// dönüşüm fonksiyonunu çağırır.
pub export fn nox_int_to_str(rt: ?*anyopaque, n: i64) ?[*:0]u8 {
    // Tek tahsis, rakamlar (iki rakamlık tablo) doğrudan dizenin içine yazılır; `std.fmt` yok, ara tampon kopyası yok.
    const len: usize = @intCast(intDecimalLen(n));
    const raw = arc.nox_rc_alloc(rt, STR_HEADER_SIZE + len + 1) orelse return null;
    const base: [*]u8 = @ptrCast(raw);
    const header: *align(1) i64 = @ptrCast(base);
    header.* = abi_layout.packStrHeader(len, ASCII_TRUE);
    const data = base + STR_HEADER_SIZE;
    _ = writeIntDecimal(data, n);
    data[len] = 0;
    return @ptrCast(data);
}

/// v2.0 madde 4: `u64`/`usize` (VE zaten sıfır-genişletilmiş küçük
/// işaretsiz kind'ler) İçİn — `nox_int_to_str`nin İMZALI `%lld`
/// karşılığı BÜYÜK (>= 2^63) değerleri YANLIŞLIKLA negatif yazdırır,
/// bu YÜZDEN AYRI bir işaretsiz biçimlendirici gerekir (bkz. `genPrint`in
/// AYNI `$fmt_uint` gerekçesi).
pub export fn nox_uint_to_str(rt: ?*anyopaque, n: u64) ?[*:0]u8 {
    var buf: [24]u8 = undefined;
    const s = std.fmt.bufPrint(&buf, "{d}", .{n}) catch return null;
    return allocStr(rt, s, ASCII_TRUE);
}

/// v1.160.0: Python'un `repr(float)` biçimi — en kısa gidiş-dönüşlü (round-trip) rakamlar; ondalık üssü
/// `-5 < e < 16` aralığında sabit gösterim (`2.0`, `0.0001`, `123456789.125`), dışında bilimsel (`1e+20`,
/// `1.5e-07`); `inf`/`-inf`/`nan`. (Eskiden `print` `%g` (6 anlamlı hane: `0.1+0.2` → `0.3`) ve `str()` `{d}`
/// (`2.0` → `2`) kullanıyordu — iki yol da Python'dan sapıyor ve birbirinden farklıydı.)
pub fn formatFloatRepr(out: *[64]u8, f: f64) []const u8 {
    if (formatFloatReprFast(out, f)) |r| return r;
    return formatFloatReprSlow(out, f);
}

const fast_pow10 = [_]f64{ 1e0, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9, 1e10, 1e11, 1e12, 1e13, 1e14, 1e15, 1e16, 1e17 };

/// Hızlı yol: `1e-4 <= |f| < 1e15` ve tamsayı olmayan, en çok 15 anlamlı basamakla gidiş-dönüşlü yazılabilen değerler (`0.25`, `12.5`, `0.0125`).
/// `r = round(|f| * 10^k)` (`r < 2^50`) için `r / 10^k == |f|` (Clinger: `r < 2^53`, `10^k` tam → bölme TAM yuvarlanır); ilk eşleşen en küçük `k` en kısa
/// rakam dizisidir (`r < 2^50` iken komşu `r`ler aynı çifte yuvarlanamaz, yani eşleşme tektir). Eşleşme yoksa `null` → genel (Zig `{e}`) yol.
fn formatFloatReprFast(out: *[64]u8, f: f64) ?[]const u8 {
    const ax = @abs(f);
    if (!(ax >= 1e-4 and ax < 1e15)) return null;
    if (ax == @trunc(ax)) return null;
    var k: usize = 1;
    var r: u64 = 0;
    while (k < fast_pow10.len) : (k += 1) {
        const prod = ax * fast_pow10[k];
        if (prod >= 1125899906842624.0) return null; // 2^50
        const rf = @round(prod);
        if (rf / fast_pow10[k] == ax) {
            r = @intFromFloat(rf);
            break;
        }
    } else return null;
    var tmp: [20]u8 = undefined;
    var i: usize = tmp.len;
    var v = r;
    while (v != 0) {
        i -= 1;
        tmp[i] = @intCast('0' + v % 10);
        v /= 10;
    }
    const nd = tmp.len - i;
    var w: usize = 0;
    if (f < 0) {
        out[w] = '-';
        w += 1;
    }
    if (nd > k) {
        const int_len = nd - k;
        @memcpy(out[w .. w + int_len], tmp[i .. i + int_len]);
        w += int_len;
        out[w] = '.';
        w += 1;
        @memcpy(out[w .. w + k], tmp[i + int_len ..]);
        w += k;
    } else {
        out[w] = '0';
        out[w + 1] = '.';
        w += 2;
        var z: usize = k - nd;
        while (z > 0) : (z -= 1) {
            out[w] = '0';
            w += 1;
        }
        @memcpy(out[w .. w + nd], tmp[i..]);
        w += nd;
    }
    return out[0..w];
}

fn formatFloatReprSlow(out: *[64]u8, f: anytype) []const u8 {
    if (std.math.isNan(f)) return std.fmt.bufPrint(out, "nan", .{}) catch unreachable;
    if (std.math.isInf(f)) return std.fmt.bufPrint(out, "{s}", .{if (f < 0) "-inf" else "inf"}) catch unreachable;
    var sci: [64]u8 = undefined;
    const t = std.fmt.bufPrint(&sci, "{e}", .{f}) catch unreachable; // "-d.ddde[-]x"
    var pos: usize = 0;
    var neg = false;
    if (t[0] == '-') {
        neg = true;
        pos = 1;
    }
    const e_idx = std.mem.indexOfScalar(u8, t, 'e').?;
    var digits: [32]u8 = undefined;
    var nd: usize = 0;
    for (t[pos..e_idx]) |c| {
        if (c != '.') {
            digits[nd] = c;
            nd += 1;
        }
    }
    const exp = std.fmt.parseInt(i32, t[e_idx + 1 ..], 10) catch 0;
    var w: usize = 0;
    if (neg) {
        out[w] = '-';
        w += 1;
    }
    if (exp < -4 or exp >= 16) {
        out[w] = digits[0];
        w += 1;
        if (nd > 1) {
            out[w] = '.';
            w += 1;
            @memcpy(out[w .. w + nd - 1], digits[1..nd]);
            w += nd - 1;
        }
        const es = std.fmt.bufPrint(out[w..], "e{c}{d:0>2}", .{ @as(u8, if (exp < 0) '-' else '+'), @abs(exp) }) catch unreachable;
        return out[0 .. w + es.len];
    }
    if (exp < 0) {
        out[w] = '0';
        out[w + 1] = '.';
        w += 2;
        var z: i32 = exp + 1;
        while (z < 0) : (z += 1) {
            out[w] = '0';
            w += 1;
        }
        @memcpy(out[w .. w + nd], digits[0..nd]);
        w += nd;
    } else {
        const int_len: usize = @intCast(exp + 1);
        var k: usize = 0;
        while (k < int_len) : (k += 1) {
            out[w] = if (k < nd) digits[k] else '0';
            w += 1;
        }
        out[w] = '.';
        w += 1;
        if (nd > int_len) {
            @memcpy(out[w .. w + nd - int_len], digits[int_len..nd]);
            w += nd - int_len;
        } else {
            out[w] = '0';
            w += 1;
        }
    }
    return out[0..w];
}

pub export fn nox_float_to_str(rt: ?*anyopaque, f: f64) ?[*:0]u8 {
    var buf: [64]u8 = undefined;
    const s = formatFloatRepr(&buf, f);
    return allocStr(rt, s, ASCII_TRUE);
}

/// v2.9.17: SIMD vektörü -> str (`f64x4(1.0, 2.0, 3.0, 4.0)`). `addr` şeritlerin bellekteki başlangıcı, `kind` derleyicinin
/// `VEC_NAMES` sırası (f64x2 f64x4 f32x4 f32x8 i64x2 i64x4 i32x4 i32x8 u8x16 u8x32).
const vec_names = [_][]const u8{ "f64x2", "f64x4", "f32x4", "f32x8", "i64x2", "i64x4", "i32x4", "i32x8", "u8x16", "u8x32" };
const vec_lanes = [_]usize{ 2, 4, 4, 8, 2, 4, 4, 8, 16, 32 };

fn formatVec(out: []u8, addr: usize, kind: usize) []const u8 {
    var w: usize = 0;
    const name = vec_names[kind];
    @memcpy(out[0..name.len], name);
    w = name.len;
    out[w] = '(';
    w += 1;
    var i: usize = 0;
    while (i < vec_lanes[kind]) : (i += 1) {
        if (i > 0) {
            out[w] = ',';
            out[w + 1] = ' ';
            w += 2;
        }
        var buf: [64]u8 = undefined;
        const lane: []const u8 = switch (kind) {
            0, 1 => formatFloatRepr(&buf, @as(*const f64, @ptrFromInt(addr + i * 8)).*),
            2, 3 => formatFloatReprSlow(&buf, @as(*const f32, @ptrFromInt(addr + i * 4)).*),
            4, 5 => std.fmt.bufPrint(&buf, "{d}", .{@as(*const i64, @ptrFromInt(addr + i * 8)).*}) catch unreachable,
            6, 7 => std.fmt.bufPrint(&buf, "{d}", .{@as(*const i32, @ptrFromInt(addr + i * 4)).*}) catch unreachable,
            else => std.fmt.bufPrint(&buf, "{d}", .{@as(*const u8, @ptrFromInt(addr + i)).*}) catch unreachable,
        };
        @memcpy(out[w .. w + lane.len], lane);
        w += lane.len;
    }
    out[w] = ')';
    return out[0 .. w + 1];
}

pub export fn nox_vec_to_str(rt: ?*anyopaque, addr: i64, kind: i64) ?[*:0]u8 {
    var buf: [32 * 28 + 16]u8 = undefined;
    const s = formatVec(&buf, @intCast(addr), @intCast(kind));
    return allocStr(rt, s, ASCII_TRUE);
}

test "nox_vec_to_str biçimi" {
    var buf: [32 * 28 + 16]u8 = undefined;
    const d = [_]f64{ 1.0, -2.5 };
    try std.testing.expectEqualStrings("f64x2(1.0, -2.5)", formatVec(&buf, @intFromPtr(&d), 0));
    const f = [_]f32{ 0.1, 2.0, 3.0, 4.0 };
    try std.testing.expectEqualStrings("f32x4(0.1, 2.0, 3.0, 4.0)", formatVec(&buf, @intFromPtr(&f), 2));
    const m = [_]i32{ -1, 0, -1, 0 };
    try std.testing.expectEqualStrings("i32x4(-1, 0, -1, 0)", formatVec(&buf, @intFromPtr(&m), 6));
}

/// v2.9.16: `f32` -> str; `float` ile aynı düzen, rakamlar f32'nin en kısa gidiş-dönüş gösterimi.
pub export fn nox_f32_to_str(rt: ?*anyopaque, f: f32) ?[*:0]u8 {
    var buf: [64]u8 = undefined;
    const s = formatFloatReprSlow(&buf, f);
    return allocStr(rt, s, ASCII_TRUE);
}

test "nox_f32_to_str en kısa f32 gösterimi" {
    const cases = [_]struct { v: f32, want: []const u8 }{
        .{ .v = 0.1, .want = "0.1" },
        .{ .v = 2.0, .want = "2.0" },
        .{ .v = -1.5, .want = "-1.5" },
        .{ .v = 16777216.0, .want = "16777216.0" },
        .{ .v = 1e20, .want = "1e+20" },
        .{ .v = 3.4028235e38, .want = "3.4028235e+38" },
        .{ .v = std.math.inf(f32), .want = "inf" },
    };
    for (cases) |c| {
        var buf: [64]u8 = undefined;
        try std.testing.expectEqualStrings(c.want, formatFloatReprSlow(&buf, c.v));
    }
}

test "formatFloatRepr Python repr ile birebir" {
    const cases = [_]struct { v: f64, want: []const u8 }{
        .{ .v = 2.0, .want = "2.0" },
        .{ .v = 3.5, .want = "3.5" },
        .{ .v = -0.0, .want = "-0.0" },
        .{ .v = 0.0, .want = "0.0" },
        .{ .v = @as(f64, @bitCast(@as(u64, 0x3FB999999999999A))) + @as(f64, @bitCast(@as(u64, 0x3FC999999999999A))), .want = "0.30000000000000004" },
        .{ .v = 1e15, .want = "1000000000000000.0" },
        .{ .v = 1e16, .want = "1e+16" },
        .{ .v = 1e20, .want = "1e+20" },
        .{ .v = 123456789.125, .want = "123456789.125" },
        .{ .v = 0.0001, .want = "0.0001" },
        .{ .v = 0.00001, .want = "1e-05" },
        .{ .v = 1.5e-7, .want = "1.5e-07" },
        .{ .v = 1.7976931348623157e308, .want = "1.7976931348623157e+308" },
        .{ .v = 5e-324, .want = "5e-324" },
        .{ .v = 100.0, .want = "100.0" },
        .{ .v = -12.5, .want = "-12.5" },
        .{ .v = std.math.inf(f64), .want = "inf" },
        .{ .v = -std.math.inf(f64), .want = "-inf" },
        .{ .v = std.math.nan(f64), .want = "nan" },
    };
    for (cases) |c| {
        var buf: [64]u8 = undefined;
        try std.testing.expectEqualStrings(c.want, formatFloatRepr(&buf, c.v));
    }
}

/// `int()`/`float()` ayrıştırması, Python gibi baştaki/sondaki ASCII boşluğu (`" \t\n\r\x0b\x0c"`)
/// yok sayar; iç boşluk ve boş dize hâlâ geçersizdir.
fn trimNumberWs(bytes: []const u8) []const u8 {
    return std.mem.trim(u8, bytes, " \t\n\r\x0b\x0c");
}

pub export fn nox_str_is_valid_int(s: ?[*:0]const u8) i32 {
    const p = s orelse return 0;
    _ = std.fmt.parseInt(i64, trimNumberWs(nox_str_slice(p)), 10) catch return 0;
    return 1;
}

pub export fn nox_str_to_int(s: ?[*:0]const u8) i64 {
    const p = s orelse return 0;
    return std.fmt.parseInt(i64, trimNumberWs(nox_str_slice(p)), 10) catch 0;
}

pub export fn nox_str_is_valid_float(s: ?[*:0]const u8) i32 {
    const p = s orelse return 0;
    _ = std.fmt.parseFloat(f64, trimNumberWs(nox_str_slice(p))) catch return 0;
    return 1;
}

pub export fn nox_str_to_float(s: ?[*:0]const u8) f64 {
    const p = s orelse return 0;
    return std.fmt.parseFloat(f64, trimNumberWs(nox_str_slice(p))) catch 0;
}

/// v1.142.18: 128 ASCII karakterin ÖNCEDEN kurulmuş, PINNED (`PINNED_REFCOUNT`) tek karakterlik
/// dizeleri — `s[i]` (ve çağıran derleyici kodu) ASCII bayt için tahsis ETMEZ, serbest
/// bırakma refcount azaltmaktan ibarettir (asla sıfıra düşmez). Düzen string literalleriyle
/// AYNI: `{ refcount: i64, packed_header: i64, bayt, NUL, dolgu }` (24 bayt); dize işaretçisi
/// `&tablo[b].ch`dir (`tablo + b*24 + 16`).
pub const AsciiChar = extern struct {
    rc: i64,
    header: i64,
    ch: u8,
    nul: u8 = 0,
    pad: [6]u8 = .{0} ** 6,
};

pub export var nox_ascii_chars: [128]AsciiChar = blk: {
    var t: [128]AsciiChar = undefined;
    for (&t, 0..) |*e, i| {
        e.* = .{
            .rc = abi_layout.PINNED_REFCOUNT,
            .header = abi_layout.packStrHeader(1, abi_layout.STR_ASCII_TRUE),
            .ch = @intCast(i),
        };
    }
    break :blk t;
};

// ---- v2.2.153: ASCII-olmayan dizelerde codepoint erişimi (doğrulama önbelleği + seyrek indeks) ----
//
// Önceden `s[i]` her çağrıda dizeyi baştan UTF-8 doğrulayıp indekse kadar yürüyordu, `s[a:b]` ise dört tam geçiş
// yapıyordu (10k codepoint'lik dizede rastgele erişim Python'dan ~760-950x yavaştı). Şimdi:
//  * Doğrulama BİR KEZ yapılır ve başlığın kullanılmayan dördüncü ascii-durumuna (`ASCII_FALSE_UTF8`) yazılır
//    (başlık düzeni/bit anlamları değişmez; derleyicinin satır içi `== TRUE` okuması bunu "ascii değil" görür).
//  * `STR_INDEX_MIN_BYTES` ve üstü dizeler için her 64 codepoint'te bir bayt ofseti tutan seyrek indeks,
//    `RuntimeState.str_index_cache`te (küçük, döngüsel, `STR_INDEX_SLOTS` girişli) saklanır.
//
// İndeks girişinin GÜVENLİĞİ (adres yeniden kullanımı): giriş `(adres, paketlenmiş başlık)` ile anahtarlanır ve yalnızca
// başlık `ASCII_FALSE_UTF8` taşırken (ya da dize hiç serbest bırakılmayan pinned bir literal iken) eşleşir. Yeni tahsis edilen
// her dize taze bir başlık alır (bu işareti hiçbir yapıcı yaymaz: `strAsciiState` onu `FALSE` verir); `STR_INDEX_MIN_BYTES`
// ve üstü bir dize bu işareti YALNIZCA `indexedInfo` ile alır, o da önce aynı adresteki eski girişi siler. Böylece serbest
// bırakılmış bir dizenin girişi, aynı adrese gelen yeni bir dizeyle asla eşleşmez. Yerinde ekleme (`nox_str_append`) başlığı
// yeniden yazdığından (uzunluk + işaret düşer) girişi de geçersiz kılar. Önbellek yalnızca bir `WorkerPool` hiç kurulmamışken
// (tek OS iş parçacığı) kullanılır; havuz kurulduktan sonra (`pool_ever_active` tek yönlüdür) hiç okunmaz.

const STR_INDEX_MIN_BYTES: usize = 512;
const STR_INDEX_SHIFT: u6 = 6;
const STR_INDEX_MASK: usize = (@as(usize, 1) << STR_INDEX_SHIFT) - 1;
const STR_INDEX_SLOTS: usize = 4;

const StrIndexEntry = struct {
    key_ptr: usize = 0,
    key_header: i64 = 0,
    cp_count: usize = 0,
    offs: []u32 = &.{},
};

const StrIndexCache = struct {
    entries: [STR_INDEX_SLOTS]StrIndexEntry = [_]StrIndexEntry{.{}} ** STR_INDEX_SLOTS,
    next: usize = 0,
};

const Utf8Kind = enum { ascii, valid, invalid };
/// `count`: ascii/geçersizde bayt sayısı, geçerlide codepoint sayısı. `offs`: varsa seyrek indeks (her 64 codepoint'in bayt ofseti).
const Utf8Info = struct { kind: Utf8Kind, count: usize, offs: []const u32 = &.{} };

inline fn utf8SeqLen(lead: u8) usize {
    if (lead < 0x80) return 1;
    if (lead < 0xE0) return 2;
    if (lead < 0xF0) return 3;
    return 4;
}

/// GEÇERLİ UTF-8 baytlarındaki codepoint sayısı (devam baytı olmayanları sayar; 32 baytlık SIMD + skaler kuyruk).
fn countCodepointsValid(bytes: []const u8) usize {
    var n: usize = 0;
    var i: usize = 0;
    while (i + 32 <= bytes.len) : (i += 32) {
        const v: AsciiVec = bytes[i..][0..32].*;
        const cont: u32 = @bitCast((v & @as(AsciiVec, @splat(0xC0))) == @as(AsciiVec, @splat(0x80)));
        n += 32 - @popCount(cont);
    }
    while (i < bytes.len) : (i += 1) {
        if (bytes[i] & 0xC0 != 0x80) n += 1;
    }
    return n;
}

/// `pos`tan (bir codepoint başı) `n` codepoint ileri (geçerli UTF-8).
fn advanceCps(bytes: []const u8, pos0: usize, n: usize) usize {
    var pos = pos0;
    var i: usize = 0;
    while (i < n) : (i += 1) pos += utf8SeqLen(bytes[pos]);
    return pos;
}

/// Geçerli UTF-8'de `k`. codepoint'in bayt ofseti (`k >= count` → `bytes.len`); indeks varsa O(64).
fn cpByteOffset(bytes: []const u8, info: Utf8Info, k: usize) usize {
    if (k >= info.count) return bytes.len;
    if (info.offs.len != 0) return advanceCps(bytes, info.offs[k >> STR_INDEX_SHIFT], k & STR_INDEX_MASK);
    return advanceCps(bytes, 0, k);
}

/// Pinned (literal / çalışma zamanı sabiti) dize mi? Bunlar asla serbest bırakılmaz; LLVM literalleri salt-okunur bellektedir
/// (başlığa YAZILMAZ).
fn strIsPinned(p: [*:0]const u8) bool {
    const rc_word: *align(1) const i64 = @ptrCast(strArcPtr(p) - abi_layout.ARC_HEADER_SIZE);
    return (rc_word.* & 0xFFFF_FFFF) >= @divTrunc(abi_layout.PINNED_REFCOUNT, 2);
}

/// `p` ascii değil ve geçerli UTF-8: başlığa `ASCII_FALSE_UTF8` yazar (pinned dizelere asla). Güvenlik kuralı için yukarıdaki
/// bölüm notuna bkz.: `STR_INDEX_MIN_BYTES` ve üstü dizelerde yalnızca `indexedInfo`/havuz kipinde çağrılır.
fn markValidUtf8(p: [*:0]const u8) void {
    if (strIsPinned(p)) return;
    setStrAsciiState(p, ASCII_FALSE_UTF8);
}

fn strIndexCacheDeinit(rt: ?*anyopaque) void {
    const st: *asap_mod.RuntimeState = @ptrCast(@alignCast(rt orelse return));
    const c: *StrIndexCache = @ptrCast(@alignCast(st.str_index_cache orelse return));
    const a = st.baseAllocator();
    for (&c.entries) |*e| {
        if (e.offs.len != 0) a.free(e.offs);
    }
    a.destroy(c);
    st.str_index_cache = null;
}

fn strIndexCacheOf(st: *asap_mod.RuntimeState) ?*StrIndexCache {
    if (st.str_index_cache) |c| return @ptrCast(@alignCast(c));
    const c = st.baseAllocator().create(StrIndexCache) catch return null;
    c.* = .{};
    st.str_index_cache = c;
    st.str_index_deinit = &strIndexCacheDeinit;
    return c;
}

/// Önbelleksiz yol: doğrula (işaret yoksa), istenirse işaretle, SIMD ile say.
fn plainUtf8Info(p: [*:0]const u8, bytes: []const u8, raw: u64, may_mark: bool) Utf8Info {
    if (raw != ASCII_FALSE_UTF8) {
        if (!std.unicode.utf8ValidateSlice(bytes)) return .{ .kind = .invalid, .count = bytes.len };
        if (may_mark) markValidUtf8(p);
    }
    return .{ .kind = .valid, .count = countCodepointsValid(bytes) };
}

/// Büyük dize + kullanılabilir önbellek: eşleşen girişi döner ya da (geçerliyse) indeksi kurar.
fn indexedUtf8Info(st: *asap_mod.RuntimeState, p: [*:0]const u8, bytes: []const u8, raw: u64) Utf8Info {
    const cache = strIndexCacheOf(st) orelse return plainUtf8Info(p, bytes, raw, false);
    const key = @intFromPtr(p);
    if (raw == ASCII_FALSE_UTF8 or strIsPinned(p)) {
        const hdr = strHeaderField(p).*;
        for (&cache.entries) |*e| {
            if (e.key_ptr == key and e.key_header == hdr and e.offs.len != 0)
                return .{ .kind = .valid, .count = e.cp_count, .offs = e.offs };
        }
    }
    // Iska: bu adresteki eski (önceki bir sakinden kalmış olabilecek) girişi ÖNCE sil.
    const a = st.baseAllocator();
    for (&cache.entries) |*e| {
        if (e.key_ptr == key) {
            if (e.offs.len != 0) a.free(e.offs);
            e.* = .{};
        }
    }
    if (raw != ASCII_FALSE_UTF8 and !std.unicode.utf8ValidateSlice(bytes)) return .{ .kind = .invalid, .count = bytes.len };
    markValidUtf8(p);
    const count = countCodepointsValid(bytes);
    const n_offs = (count + STR_INDEX_MASK) >> STR_INDEX_SHIFT;
    const offs = a.alloc(u32, n_offs) catch return .{ .kind = .valid, .count = count };
    var pos: usize = 0;
    var cp: usize = 0;
    while (pos < bytes.len) : (cp += 1) {
        if (cp & STR_INDEX_MASK == 0) offs[cp >> STR_INDEX_SHIFT] = @intCast(pos);
        pos += utf8SeqLen(bytes[pos]);
    }
    const e = &cache.entries[cache.next];
    cache.next = (cache.next + 1) % STR_INDEX_SLOTS;
    if (e.offs.len != 0) a.free(e.offs);
    e.* = .{ .key_ptr = key, .key_header = strHeaderField(p).*, .cp_count = count, .offs = offs };
    return .{ .kind = .valid, .count = count, .offs = offs };
}

/// `p`nin UTF-8 sınıfı + birim sayısı (+ büyük dizelerde seyrek indeks). Geçersiz UTF-8 bayt semantiğine düşer (eski davranış).
fn utf8Info(rt: ?*anyopaque, p: [*:0]const u8) Utf8Info {
    const bytes = nox_str_slice(p);
    if (ensureAsciiResolved(p)) return .{ .kind = .ascii, .count = bytes.len };
    const raw = strAsciiStateRaw(p);
    if (bytes.len < STR_INDEX_MIN_BYTES or bytes.len > std.math.maxInt(u32)) return plainUtf8Info(p, bytes, raw, true);
    const r = rt orelse return plainUtf8Info(p, bytes, raw, false);
    const st: *asap_mod.RuntimeState = @ptrCast(@alignCast(r));
    // Havuz kurulduysa önbellek bir daha hiç okunmaz: işaret güvenle yazılabilir.
    if (st.pool_ever_active.load(.monotonic)) return plainUtf8Info(p, bytes, raw, true);
    return indexedUtf8Info(st, p, bytes, raw);
}

/// Stdlib fazı §G: `s[i]` string indekslemesinin çalışma zamanı desteği.
/// Sınır KONTROLÜ BURADA yapılMAZ — codegen'in `genIndex`i (QBE'de
/// `nox_str_char_count`+karşılaştırma ile) `idx`nin GEÇERLİ olduğunu
/// ÖNCEDEN doğrular. `idx`. CODEPOINT'e (Unicode "karakter") KADAR
/// `std.unicode.Utf8View` İLE yürür. GEÇERSİZ UTF-8 baytlara (ör.
/// `nox.fs`den gelen Latin-1 dosya İçeriği) karşı GÜVENLİ bir geri
/// düşüş: doğrulama BAŞARISIZ olursa HAM bayt semantiğine düşülür.
/// TEK karakterlik YENİ bir ARC'lı `str` döner — ascii-durumu o TEK
/// çıkarılan karakterden ZATEN biliniyor (SIFIR ek tarama maliyeti).
pub export fn nox_str_char_at(rt: ?*anyopaque, s: ?[*:0]const u8, idx: i64) ?[*:0]u8 {
    const p = s orelse return null;
    if (idx < 0) return null;
    // v1.142.18: ASCII dizelerde O(1) (ascii durumu başlıkta önbellekli) — önceden her çağrı tüm
    // dizeyi UTF-8 doğruluyor ve indekse kadar yürüyordu (O(n)): alan üzerinden `self.src[self.pos]`
    // döngüsü 120 KB'ta 3.85 s sürüyordu.
    if (ensureAsciiResolved(p)) {
        const len: usize = @intCast(strByteLen(p));
        if (@as(usize, @intCast(idx)) >= len) return null;
        return @ptrCast(&nox_ascii_chars[p[@intCast(idx)]].ch);
    }
    const bytes = nox_str_slice(p);
    const info = utf8Info(rt, p);
    const k: usize = @intCast(idx);
    if (k >= info.count) return null;
    if (info.kind == .invalid) {
        const byte = bytes[k];
        const ascii_state: u64 = if (byte < 0x80) ASCII_TRUE else ASCII_FALSE;
        return allocStr(rt, bytes[k..][0..1], ascii_state);
    }
    // v2.2.153: doğrulama başlıkta önbellekli, büyük dizede seyrek indeksten O(64) — eskiden her çağrı tam doğrulama + O(idx) yürüyüş.
    const off = cpByteOffset(bytes, info, k);
    const l = utf8SeqLen(bytes[off]);
    if (l == 1) return @ptrCast(&nox_ascii_chars[bytes[off]].ch);
    return allocStr(rt, bytes[off..][0..l], ASCII_FALSE_UTF8);
}

/// `for c in s` (v1.148.0): `s`in her karakterini (UTF-8 codepoint; geçersiz UTF-8'de bayt semantiği, `nox_str_char_at` ile
/// aynı) TEK karakterlik bir `str` olarak içeren yeni bir `list[str]` döner (liste düzeni: 8 bayt uzunluk + 8 bayt kapasite + `data` göstericisi +
/// eleman işaretçileri). ASCII karakterler paylaşılan pinned tablodan gelir (tahsis yok).
pub export fn nox_str_chars(rt: ?*anyopaque, s: ?[*:0]const u8) ?*anyopaque {
    const p = s orelse return null;
    const bytes = nox_str_slice(p);
    const info = utf8Info(rt, p);
    const valid = info.kind != .invalid;
    const count: usize = info.count;
    const raw = arc.nox_list_new(rt, count, 8) orelse return null;
    const base: [*]u8 = @ptrCast(raw);
    const data = abi_layout.listData(base);
    var out_i: usize = 0;
    if (valid) {
        var it = std.unicode.Utf8View.initUnchecked(bytes).iterator();
        while (it.nextCodepointSlice()) |slice| : (out_i += 1) {
            const elem: ?[*:0]u8 = if (slice.len == 1)
                @ptrCast(&nox_ascii_chars[slice[0]].ch)
            else
                allocStr(rt, slice, ASCII_FALSE_UTF8);
            @as(*align(1) i64, @ptrCast(data + 8 * out_i)).* = @bitCast(@as(u64, @intCast(@intFromPtr(elem))));
        }
    } else {
        for (bytes, 0..) |b, i| {
            const elem: ?[*:0]u8 = if (b < 0x80) @ptrCast(&nox_ascii_chars[b].ch) else allocStr(rt, bytes[i..][0..1], ASCII_FALSE);
            @as(*align(1) i64, @ptrCast(data + 8 * i)).* = @bitCast(@as(u64, @intCast(@intFromPtr(elem))));
        }
    }
    return raw;
}

/// Bulundu (bkz. proje belleği "UTF-8 farkındalığı" görevi): `len(s)`
/// codepoint sayar (bayt sayısı, "café" İçin YANLIŞ olurdu: 5, BEKLENEN
/// 4). Artık ÖNCE `ensureAsciiResolved`e danışır — string ASCII İSE
/// (çözülmüş ya da bu çağrıda İLK KEZ çözülmüş OLSUN) O(1) bayt-uzunluğu
/// DOĞRUDAN codepoint sayısına eşittir, GERÇEK UTF-8 taramasına GEREK
/// YOKTUR; SADECE ascii-DEĞİLSE `std.unicode.utf8CountCodepoints`e düşülür.
pub export fn nox_str_char_count(s: ?[*:0]const u8) i64 {
    const p = s orelse return 0;
    if (ensureAsciiResolved(p)) return @intCast(strByteLen(p));
    const bytes = nox_str_slice(p);
    // v2.2.153: doğrulanmış (`ASCII_FALSE_UTF8`) dizede doğrulamasız SIMD sayım. `rt` olmadığından büyük dizeler burada
    // işaretlenmez (indeks önbelleği güvenlik kuralı, bkz. `utf8Info` bölüm notu).
    if (strAsciiStateRaw(p) == ASCII_FALSE_UTF8) return @intCast(countCodepointsValid(bytes));
    if (!std.unicode.utf8ValidateSlice(bytes)) return @intCast(bytes.len);
    if (bytes.len < STR_INDEX_MIN_BYTES) markValidUtf8(p);
    return @intCast(countCodepointsValid(bytes));
}

/// v2.9.4 (F1.1): derleyicinin `len(s)` yavaş yolu (başlık ascii değil/bilinmiyor). `nox_str_char_count`tan farkı `rt`:
/// `STR_INDEX_MIN_BYTES` ve üstü geçerli UTF-8 dizede kod noktası sayısı `utf8Info` önbelleğinden gelir (ilk çağrı tek SIMD
/// geçişi + indeks, sonrakiler O(1)); havuz kipinde dize `ASCII_FALSE_UTF8` işaretlenir (doğrulama bir kez, sayım SIMD).
/// Önceden büyük bir Unicode dizede her `len` UTF-8 doğrulamasını yeniliyordu (40 KB: 16 µs/çağrı).
pub export fn nox_str_len_rt(rt: ?*anyopaque, s: ?[*:0]const u8) i64 {
    const p = s orelse return 0;
    const bytes = nox_str_slice(p);
    if (bytes.len < STR_INDEX_MIN_BYTES) return nox_str_char_count(p);
    if (ensureAsciiResolved(p)) return @intCast(bytes.len);
    const info = utf8Info(rt, p);
    return @intCast(info.count);
}

test "nox_str_len_rt: büyük/küçük, ascii/UTF-8/geçersiz dizelerde nox_str_char_count ile aynı; önbellekten tekrar" {
    const asap = @import("alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    const cases = [_][]const u8{ "", "abc", "çağrı", "\xff\xfe", "é" ** 600, "a" ** 700, "é" ** 300 ++ "\xff", "🚀x" ** 200 };
    for (cases) |c| {
        const s = allocStr(rt, c, ASCII_UNKNOWN) orelse return error.AllocFailed;
        defer nox_str_release(rt, s);
        const want = blk: {
            break :blk if (std.unicode.utf8ValidateSlice(c)) std.unicode.utf8CountCodepoints(c) catch unreachable else c.len;
        };
        try std.testing.expectEqual(@as(i64, @intCast(want)), nox_str_len_rt(rt, s));
        try std.testing.expectEqual(@as(i64, @intCast(want)), nox_str_len_rt(rt, s));
        try std.testing.expectEqual(@as(i64, @intCast(want)), nox_str_char_count(s));
    }
}

/// `compiler/codegen_qbe/optimizations.zig`nin `enterStrLenCacheScope`si
/// BU fonksiyonu döngüye girmeden HEMEN ÖNCE BİR KEZ çağırıp sonucu
/// önbelleğe alır — artık `ensureAsciiResolved` ÜZERİNDEN O(1) (İLK
/// çağrıda tek seferlik bir tarama + HEADER'A önbellekleme, sonraki
/// TÜM çağrılar — BAŞKA bir döngü/fonksiyon İÇİNDEN OLSA BİLE — O(1)).
pub export fn nox_str_is_ascii(s: ?[*:0]const u8) i64 {
    const p = s orelse return 1;
    return if (ensureAsciiResolved(p)) 1 else 0;
}

/// Test başvurusu: eski (v2.2.151) algoritma — codepoint dilimlerini baştan yürüyerek `s[lo:hi:step]`.
fn refSliceUtf8(buf: []u8, bytes: []const u8, sp: SliceSpec) []const u8 {
    var n: usize = 0;
    var j: i64 = 0;
    var it = std.unicode.Utf8View.initUnchecked(bytes).iterator();
    // önce seçilenleri kaynak sırasıyla topla, negatif adımda ters çevir
    var tmp: [4096]u8 = undefined;
    var starts: [1024]usize = undefined;
    var lens: [1024]usize = undefined;
    var m: usize = 0;
    var t: usize = 0;
    while (it.nextCodepointSlice()) |cp| : (j += 1) {
        if (!selectedAt(sp, j)) continue;
        @memcpy(tmp[t..][0..cp.len], cp);
        starts[m] = t;
        lens[m] = cp.len;
        t += cp.len;
        m += 1;
    }
    var q: usize = 0;
    while (q < m) : (q += 1) {
        const src = if (sp.step > 0) q else m - 1 - q;
        @memcpy(buf[n..][0..lens[src]], tmp[starts[src]..][0..lens[src]]);
        n += lens[src];
    }
    return buf[0..n];
}

test "v2.2.153: buyuk ASCII-olmayan dizede indeks/dilim eski algoritmayla birebir (seyrek indeks + tek gecis)" {
    const asap = @import("alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    // ~1.6 KB, karışık 1-4 baytlık codepoint'ler (indeks eşiğinin üstü)
    var src: [2048]u8 = undefined;
    const unit = "aÿ€😀ğü şİ🚀z";
    var len: usize = 0;
    while (len + unit.len <= 1600) : (len += unit.len) @memcpy(src[len..][0..unit.len], unit);
    const bytes = src[0..len];
    const n_cp = try std.unicode.utf8CountCodepoints(bytes);
    try std.testing.expect(len >= STR_INDEX_MIN_BYTES);
    const s = nox_str_from_bytes(rt, bytes) orelse return error.AllocFailed;
    defer nox_str_release(rt, s);
    try std.testing.expectEqual(@as(i64, @intCast(n_cp)), nox_str_char_count(s));
    // her indeks
    var it = std.unicode.Utf8View.initUnchecked(bytes).iterator();
    var i: i64 = 0;
    while (it.nextCodepointSlice()) |cp| : (i += 1) {
        const c = nox_str_char_at(rt, s, i) orelse return error.ConvFailed;
        try std.testing.expectEqualStrings(cp, nox_str_slice(c));
        nox_str_release(rt, c);
    }
    try std.testing.expect(nox_str_char_at(rt, s, @intCast(n_cp)) == null);
    try std.testing.expectEqual(ASCII_FALSE_UTF8, strAsciiStateRaw(s));
    try std.testing.expectEqual(ASCII_FALSE, strAsciiState(s)); // işaret dışarı yayılmaz
    // dilimler: çeşitli sınırlar ve adımlar
    const cases = [_][3]i64{ .{ 0, 48, 1 }, .{ 70, 200, 1 }, .{ -50, -3, 1 }, .{ 5, 400, 3 }, .{ 300, 10, -3 }, .{ -1, -400, -7 }, .{ 0, 10000, 64 }, .{ 129, 130, 1 }, .{ 63, 65, 1 } };
    var refbuf: [4096]u8 = undefined;
    for (cases) |c| {
        const sp = computeSlice(n_cp, c[0], true, c[1], true, c[2], true);
        const want = refSliceUtf8(&refbuf, bytes, sp);
        const got = nox_str_slice_op(rt, s, c[0], 1, c[1], 1, c[2], 1) orelse return error.ConvFailed;
        try std.testing.expectEqualStrings(want, nox_str_slice(got));
        try std.testing.expectEqual(@as(i64, @intCast(try std.unicode.utf8CountCodepoints(want))), nox_str_char_count(got));
        nox_str_release(rt, got);
    }
    // varsayılan sınırlar (s[::-1])
    {
        const sp = computeSlice(n_cp, 0, false, 0, false, -1, true);
        const want = refSliceUtf8(&refbuf, bytes, sp);
        const got = nox_str_slice_op(rt, s, 0, 0, 0, 0, -1, 1) orelse return error.ConvFailed;
        try std.testing.expectEqualStrings(want, nox_str_slice(got));
        nox_str_release(rt, got);
    }
    // for c in s
    const lst = nox_str_chars(rt, s) orelse return error.ConvFailed;
    const lb: [*]u8 = @ptrCast(lst);
    try std.testing.expectEqual(@as(i64, @intCast(n_cp)), @as(*align(1) i64, @ptrCast(lb)).*);
    const ld = abi_layout.listData(lb);
    var e: usize = 0;
    while (e < n_cp) : (e += 1) {
        const ep: [*:0]u8 = @ptrFromInt(@as(usize, @bitCast(@as(*align(1) i64, @ptrCast(ld + 8 * e)).*)));
        if (e == 3) try std.testing.expectEqualStrings("😀", nox_str_slice(ep));
        nox_str_release(rt, ep);
    }
    arc.nox_list_release_raw(rt, lst, 8);
}

test "v2.2.153: gecersiz UTF-8 bayt semantigi korunur; ayni adrese gelen yeni dize eski indeksi kullanmaz" {
    const asap = @import("alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    var a: [1024]u8 = undefined;
    var b: [1024]u8 = undefined;
    // a: 512 × "ğ"; b: aynı bayt uzunluğu, farklı codepoint düzeni (256 × "€" + 256 ASCII olmayan-dışı "é"...)
    var k: usize = 0;
    while (k < 512) : (k += 1) @memcpy(a[k * 2 ..][0..2], "ğ");
    @memset(b[0..], 'x');
    k = 0;
    while (k < 300) : (k += 3) @memcpy(b[k..][0..3], "€");
    // geçersiz: tek başına devam baytı
    var bad: [600]u8 = undefined;
    @memset(bad[0..], 'q');
    bad[10] = 0x80;
    bad[11] = 0xC3;
    const sb = nox_str_from_bytes(rt, &bad) orelse return error.AllocFailed;
    try std.testing.expectEqual(@as(i64, 600), nox_str_char_count(sb));
    const cb = nox_str_char_at(rt, sb, 10) orelse return error.ConvFailed;
    try std.testing.expectEqualSlices(u8, &.{0x80}, nox_str_slice(cb));
    nox_str_release(rt, cb);
    const slb = nox_str_slice_op(rt, sb, 9, 1, 13, 1, 0, 0) orelse return error.ConvFailed;
    try std.testing.expectEqualSlices(u8, &.{ 'q', 0x80, 0xC3, 'q' }, nox_str_slice(slb));
    nox_str_release(rt, slb);
    nox_str_release(rt, sb);

    var round: usize = 0;
    while (round < 4) : (round += 1) {
        const sa = nox_str_from_bytes(rt, &a) orelse return error.AllocFailed;
        const ca = nox_str_char_at(rt, sa, 300) orelse return error.ConvFailed; // indeksi kurar
        try std.testing.expectEqualStrings("ğ", nox_str_slice(ca));
        nox_str_release(rt, ca);
        const addr = @intFromPtr(sa);
        nox_str_release(rt, sa);
        // Aynı boyutta yeni dize büyük olasılıkla aynı adrese düşer: sonuç YİNE doğru olmalı.
        const s2 = nox_str_from_bytes(rt, &b) orelse return error.AllocFailed;
        _ = addr;
        const c2 = nox_str_char_at(rt, s2, 99) orelse return error.ConvFailed;
        try std.testing.expectEqualStrings("€", nox_str_slice(c2));
        nox_str_release(rt, c2);
        const c3 = nox_str_char_at(rt, s2, 150) orelse return error.ConvFailed;
        try std.testing.expectEqualStrings("x", nox_str_slice(c3));
        nox_str_release(rt, c3);
        try std.testing.expectEqual(@as(i64, 1024 - 200), nox_str_char_count(s2));
        nox_str_release(rt, s2);
    }

    // yerinde ekleme indeksi geçersiz kılar
    var s3: [*:0]u8 = nox_str_from_bytes(rt, &a) orelse return error.AllocFailed;
    const c4 = nox_str_char_at(rt, s3, 511) orelse return error.ConvFailed;
    nox_str_release(rt, c4);
    const tail = nox_str_from_bytes(rt, "€!") orelse return error.AllocFailed;
    s3 = nox_str_append(rt, s3, tail).?;
    nox_str_release(rt, tail);
    const c5 = nox_str_char_at(rt, s3, 512) orelse return error.ConvFailed;
    try std.testing.expectEqualStrings("€", nox_str_slice(c5));
    nox_str_release(rt, c5);
    try std.testing.expectEqual(@as(i64, 514), nox_str_char_count(s3));
    nox_str_release(rt, s3);
}

test "nox_str_char_at gecerli indekste dogru karakteri doner (ASCII)" {
    const asap = @import("alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    const hello = allocStr(rt, "hello", ASCII_UNKNOWN) orelse return error.AllocFailed;
    defer nox_str_release(rt, hello);

    const c0 = nox_str_char_at(rt, hello, 0) orelse return error.ConvFailed;
    defer nox_str_release(rt, c0);
    try std.testing.expectEqualStrings("h", std.mem.sliceTo(c0, 0));

    const c4 = nox_str_char_at(rt, hello, 4) orelse return error.ConvFailed;
    defer nox_str_release(rt, c4);
    try std.testing.expectEqualStrings("o", std.mem.sliceTo(c4, 0));
}

test "nox_str_char_at cok baytli UTF-8 karakteri BOLMEDEN dogru doner" {
    const asap = @import("alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    // "café" -- 'é' = 2 baytlik UTF-8 (0xC3 0xA9), toplam 5 bayt, 4 codepoint.
    const cafe = allocStr(rt, "café", ASCII_UNKNOWN) orelse return error.AllocFailed;
    defer nox_str_release(rt, cafe);
    const c3 = nox_str_char_at(rt, cafe, 3) orelse return error.ConvFailed;
    defer nox_str_release(rt, c3);
    try std.testing.expectEqualStrings("é", std.mem.sliceTo(c3, 0));

    // "日本語" -- her biri 3 baytlik UTF-8, toplam 9 bayt, 3 codepoint.
    const nihon = allocStr(rt, "日本語", ASCII_UNKNOWN) orelse return error.AllocFailed;
    defer nox_str_release(rt, nihon);
    const c1 = nox_str_char_at(rt, nihon, 1) orelse return error.ConvFailed;
    defer nox_str_release(rt, c1);
    try std.testing.expectEqualStrings("本", std.mem.sliceTo(c1, 0));
}

test "nox_str_char_count ASCII'de bayt-uzunluguyla ayni (O(1) yoldan), cok baytli UTF-8'de codepoint sayar" {
    const asap = @import("alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    const hello = allocStr(rt, "hello", ASCII_UNKNOWN) orelse return error.AllocFailed;
    defer nox_str_release(rt, hello);
    try std.testing.expectEqual(@as(i64, 5), nox_str_char_count(hello));

    const cafe = allocStr(rt, "café", ASCII_UNKNOWN) orelse return error.AllocFailed;
    defer nox_str_release(rt, cafe);
    try std.testing.expectEqual(@as(i64, 4), nox_str_char_count(cafe));

    const nihon = allocStr(rt, "日本語", ASCII_UNKNOWN) orelse return error.AllocFailed;
    defer nox_str_release(rt, nihon);
    try std.testing.expectEqual(@as(i64, 3), nox_str_char_count(nihon));

    const empty = allocStr(rt, "", ASCII_UNKNOWN) orelse return error.AllocFailed;
    defer nox_str_release(rt, empty);
    try std.testing.expectEqual(@as(i64, 0), nox_str_char_count(empty));
}

test "nox_str_is_ascii ASCII dizelerde 1, cok baytli UTF-8 iceren dizelerde 0 doner" {
    const asap = @import("alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    const hello = allocStr(rt, "hello", ASCII_UNKNOWN) orelse return error.AllocFailed;
    defer nox_str_release(rt, hello);
    try std.testing.expectEqual(@as(i64, 1), nox_str_is_ascii(hello));

    const empty = allocStr(rt, "", ASCII_UNKNOWN) orelse return error.AllocFailed;
    defer nox_str_release(rt, empty);
    try std.testing.expectEqual(@as(i64, 1), nox_str_is_ascii(empty));

    const cafe = allocStr(rt, "café", ASCII_UNKNOWN) orelse return error.AllocFailed;
    defer nox_str_release(rt, cafe);
    try std.testing.expectEqual(@as(i64, 0), nox_str_is_ascii(cafe));

    const nihon = allocStr(rt, "日本語", ASCII_UNKNOWN) orelse return error.AllocFailed;
    defer nox_str_release(rt, nihon);
    try std.testing.expectEqual(@as(i64, 0), nox_str_is_ascii(nihon));
}

test "ascii-durumu ONCEDEN bilinen (ASCII_TRUE/ASCII_FALSE) bir str icin ensureAsciiResolved taramayi hic yapmadan onbellekten okur" {
    const asap = @import("alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    // nox_int_to_str: ASCII_TRUE onceden sabitlenir.
    const n = nox_int_to_str(rt, 42) orelse return error.ConvFailed;
    defer nox_str_release(rt, n);
    try std.testing.expectEqual(@as(u64, ASCII_TRUE), strAsciiState(n));
    try std.testing.expectEqual(@as(i64, 1), nox_str_is_ascii(n));
}

test "ASCII_UNKNOWN ile insa edilen bir str, ilk erisimde COZULUP HEADER'A yazilir (sonraki cagrilar O(1))" {
    const asap = @import("alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    const s = allocStr(rt, "hello", ASCII_UNKNOWN) orelse return error.AllocFailed;
    defer nox_str_release(rt, s);
    try std.testing.expectEqual(@as(u64, ASCII_UNKNOWN), strAsciiState(s));
    try std.testing.expectEqual(@as(i64, 1), nox_str_is_ascii(s));
    // ensureAsciiResolved SONUCU onbelleklemis olmali:
    try std.testing.expectEqual(@as(u64, ASCII_TRUE), strAsciiState(s));
}

test "nox_str_concat ascii bayragini 4 durumda da dogru turetir (kisa-devre, tarama yok)" {
    const asap = @import("alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    const ascii_a = nox_int_to_str(rt, 1) orelse return error.ConvFailed; // ASCII_TRUE
    defer nox_str_release(rt, ascii_a);
    const ascii_b = nox_int_to_str(rt, 2) orelse return error.ConvFailed; // ASCII_TRUE
    defer nox_str_release(rt, ascii_b);
    const unknown = allocStr(rt, "x", ASCII_UNKNOWN) orelse return error.AllocFailed;
    defer nox_str_release(rt, unknown);
    const non_ascii = allocStr(rt, "é", ASCII_UNKNOWN) orelse return error.AllocFailed;
    defer nox_str_release(rt, non_ascii);
    _ = nox_str_is_ascii(non_ascii); // ASCII_FALSE olarak COZUP onbellekler.

    // ascii + ascii -> ascii (kisa-devre, TARAMASIZ).
    const r1 = nox_str_concat(rt, ascii_a, ascii_b) orelse return error.ConcatFailed;
    defer nox_str_release(rt, r1);
    try std.testing.expectEqual(@as(u64, ASCII_TRUE), strAsciiState(r1));

    // ascii + bilinmiyor -> bilinmiyor (TARAMA ZORLANMAZ).
    const r2 = nox_str_concat(rt, ascii_a, unknown) orelse return error.ConcatFailed;
    defer nox_str_release(rt, r2);
    try std.testing.expectEqual(@as(u64, ASCII_UNKNOWN), strAsciiState(r2));

    // ascii + ascii-degil -> ascii-degil (KISA-DEVRE).
    const r3 = nox_str_concat(rt, ascii_a, non_ascii) orelse return error.ConcatFailed;
    defer nox_str_release(rt, r3);
    try std.testing.expectEqual(@as(u64, ASCII_FALSE), strAsciiState(r3));

    // bilinmiyor + bilinmiyor -> bilinmiyor.
    const r4 = nox_str_concat(rt, unknown, unknown) orelse return error.ConcatFailed;
    defer nox_str_release(rt, r4);
    try std.testing.expectEqual(@as(u64, ASCII_UNKNOWN), strAsciiState(r4));
}

/// Bulundu (bkz. proje belleği "4 yeni stdlib modülü" planı, nox.url):
/// `byte_at`i GÜVENLE bayt-bayt gezmek İçin HAM BAYT SAYISI (`strlen`)
/// gerekiyordu — artık O(1) header okuması.
pub export fn nox_str_byte_len(s: ?[*:0]const u8) i64 {
    const p = s orelse return 0;
    return @intCast(strByteLen(p));
}

/// Faz EE.1 (bkz. nox-teknik-spesifikasyon.md §3.61) — `nox_str_char_at`
/// İLE AYNI "çağıran ÖNCEDEN sınırı doğruladı" sözleşmesi, ama HİÇBİR
/// TAHSİS YAPMAZ: ham bayt değerini doğrudan bir `int` olarak döner —
/// header'a HİÇ bakmaz (çağıranın ÖNCEDEN doğruladığı ham bayt indeksi
/// üzerinde doğrudan `p[idx]`), bu YÜZDEN başlıksız (bare) bir işaretçiyle
/// BİLE güvenlidir.
pub export fn nox_str_byte_at(s: ?[*:0]const u8, idx: i64) i64 {
    const p = s orelse return 0;
    if (idx < 0) return 0;
    return p[@intCast(idx)];
}

test "nox_str_byte_at gecerli indekste dogru bayti tahsissiz doner" {
    try std.testing.expectEqual(@as(i64, 'h'), nox_str_byte_at("hello", 0));
    try std.testing.expectEqual(@as(i64, 'o'), nox_str_byte_at("hello", 4));
}

/// `nox_str_byte_at`nin TERSİ (bkz. proje belleği "4 yeni stdlib modülü"
/// planı, nox.url) — HAM bir bayt DEĞERİNİ (0-255) TEK baytlık bir `str`e
/// çevirir. `b == 0` gömülü bir NUL baytlı 1 uzunluklu `str` üretir
/// (`str` uzunluk başlığı taşır, NUL içerebilir; v2.1.30 öncesi boş dönüyordu,
/// NOX-STR-001). 0-255 DIŞI girdi boş `str` verir (geçersiz bayt).
pub export fn nox_char_from_byte(rt: ?*anyopaque, b: i64) ?[*:0]u8 {
    if (b < 0 or b > 255) return allocStr(rt, &.{}, ASCII_TRUE);
    const byte: u8 = @intCast(b);
    const ascii_state: u64 = if (byte < 0x80) ASCII_TRUE else ASCII_FALSE;
    return allocStr(rt, &[_]u8{byte}, ascii_state);
}

/// v1.162.0: `chr(n)` — Unicode kod noktasını (0..0x10FFFF, vekil aralığı hariç) UTF-8 `str`e çevirir; geçersizse boş `str`.
pub export fn nox_chr_raw(rt: ?*anyopaque, cp: i64) ?[*:0]u8 {
    // `chr(0)` NUL karakteridir (`str` uzunluk başlığı taşır, NUL içerebilir); geçersiz kod noktaları boş dize verir.
    if (cp < 0 or cp > 0x10FFFF or (cp >= 0xD800 and cp <= 0xDFFF)) return allocStr(rt, &.{}, ASCII_TRUE);
    var buf: [4]u8 = undefined;
    const n = std.unicode.utf8Encode(@intCast(cp), &buf) catch return allocStr(rt, &.{}, ASCII_TRUE);
    return allocStr(rt, buf[0..n], if (cp < 0x80) ASCII_TRUE else ASCII_FALSE);
}

/// v2.1.159: `hex(n)`/`oct(n)`/`bin(n)` — `n`in `base` (16/8/2) tabanındaki Python biçimi: `0x1f`, `-0o17`, `0b101` (ASCII).
pub export fn nox_int_to_base_raw(rt: ?*anyopaque, n: i64, base: i64) ?[*:0]u8 {
    const b: u64 = switch (base) {
        16 => 16,
        8 => 8,
        2 => 2,
        else => return allocStr(rt, &.{}, ASCII_TRUE),
    };
    var buf: [72]u8 = undefined;
    var i: usize = buf.len;
    var mag: u64 = if (n < 0) 0 -% @as(u64, @bitCast(n)) else @intCast(n);
    if (mag == 0) {
        i -= 1;
        buf[i] = '0';
    }
    while (mag != 0) : (mag /= b) {
        i -= 1;
        buf[i] = "0123456789abcdef"[@intCast(mag % b)];
    }
    i -= 2;
    buf[i] = '0';
    buf[i + 1] = switch (b) {
        16 => 'x',
        8 => 'o',
        else => 'b',
    };
    if (n < 0) {
        i -= 1;
        buf[i] = '-';
    }
    return allocStr(rt, buf[i..], ASCII_TRUE);
}

test "nox_int_to_base_raw Python hex/oct/bin ile birebir" {
    const asap = @import("alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    const cases = [_]struct { n: i64, base: i64, want: []const u8 }{
        .{ .n = 255, .base = 16, .want = "0xff" },
        .{ .n = 0, .base = 16, .want = "0x0" },
        .{ .n = -255, .base = 16, .want = "-0xff" },
        .{ .n = 8, .base = 8, .want = "0o10" },
        .{ .n = 5, .base = 2, .want = "0b101" },
        .{ .n = -5, .base = 2, .want = "-0b101" },
        .{ .n = std.math.maxInt(i64), .base = 16, .want = "0x7fffffffffffffff" },
        .{ .n = std.math.minInt(i64), .base = 16, .want = "-0x8000000000000000" },
        .{ .n = std.math.minInt(i64), .base = 2, .want = "-0b1000000000000000000000000000000000000000000000000000000000000000" },
    };
    for (cases) |c| {
        const got = nox_int_to_base_raw(rt, c.n, c.base) orelse return error.AllocFailed;
        defer nox_str_release(rt, got);
        try std.testing.expectEqualStrings(c.want, std.mem.span(got));
    }
}

/// R2-F (v2.2.55): `list[int]`e `s`in TÜM baytlarını (her biri 8 baytlık elemana genişletilerek) tek çağrıda ekler — biçimlendirici `w(pr, "...")` karakter başına `append(ord(s[i]))` yerine.
/// Büyüme/OOM davranışı `arc.nox_list_extend_from_bytes` ile aynıdır.
pub export fn nox_u8list_extend_from_str(rt: ?*anyopaque, list: ?*anyopaque, s: ?[*:0]const u8) void {
    const p = s orelse return;
    const n: i64 = @intCast(strByteLen(p));
    arc.nox_u8list_extend_from_bytes(rt, list, @intCast(@intFromPtr(p)), n);
}

/// Selfhost 5.7 (v2.2.203): `list[u8]` → BAYT-TAM `str` tek kopyada (gömülü NUL / geçersiz UTF-8 aynen korunur). `noxc-nox`un IR tamponunu (`codegen.cg_ir()`) metne
/// çevirmesi için; önceki yol bayt başına `list[int]`e genişletip `nox_bytes_str_from_list_raw` çağırıyordu (IR boyutunun 8 katı geçici bellek + bayt başına döngü).
pub export fn nox_u8list_to_str(rt: ?*anyopaque, list: ?*anyopaque) ?[*:0]u8 {
    const b: [*]u8 = @ptrCast(list orelse return nox_str_from_bytes(rt, ""));
    const len = abi_layout.listLen(b);
    return nox_str_from_bytes(rt, abi_layout.listData(b)[0..len]);
}

/// Selfhost 5.7 (v2.2.203): `base` adresindeki `n` bayttan BAYT-TAM `str` (taban `int` olarak gelir; `nox_u8list_extend_from_bytes` ile aynı sözleşme). `noxc-nox`
/// yükleyicisinin kaynak dilimi okuması (`loader.sget`) için: önceden bayt başına `list[int]` + `nox_bytes_str_from_list_raw` (iki ara tahsis) kullanılıyordu.
pub export fn nox_str_from_addr(rt: ?*anyopaque, base: i64, n: i64) ?[*:0]u8 {
    if (n <= 0 or base == 0) return nox_str_from_bytes(rt, "");
    const p: [*]const u8 = @ptrFromInt(@as(usize, @intCast(base)));
    return nox_str_from_bytes(rt, p[0..@intCast(n)]);
}

test "nox_str_from_addr slices raw memory byte-exact" {
    const asap = @import("alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    const raw = [_]u8{ 'x', 0, 0xfe, 'y', 'z' };
    const s = nox_str_from_addr(rt, @intCast(@intFromPtr(&raw)), 4) orelse return error.AllocFailed;
    defer nox_str_release(rt, s);
    try std.testing.expectEqual(@as(u64, 4), strByteLen(s));
    try std.testing.expectEqualSlices(u8, raw[0..4], s[0..4]);
    const e = nox_str_from_addr(rt, @intCast(@intFromPtr(&raw)), 0) orelse return error.AllocFailed;
    defer nox_str_release(rt, e);
    try std.testing.expectEqual(@as(u64, 0), strByteLen(e));
}

test "nox_u8list_to_str copies bytes verbatim (embedded NUL, invalid UTF-8, grown buffer)" {
    const asap = @import("alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    const list = arc.nox_list_new(rt, 0, 1) orelse return error.AllocFailed;
    defer arc.nox_list_free_payload(rt, list, 1);
    const empty = nox_u8list_to_str(rt, list) orelse return error.AllocFailed;
    try std.testing.expectEqual(@as(usize, 0), strByteLen(empty));
    nox_str_release(rt, empty);
    const raw = [_]u8{ 'a', 0, 0xff, 'z' };
    arc.nox_u8list_extend_from_bytes(rt, list, @intCast(@intFromPtr(&raw)), raw.len);
    var big: [5000]u8 = undefined;
    for (&big, 0..) |*c, i| c.* = @intCast(i % 251);
    arc.nox_u8list_extend_from_bytes(rt, list, @intCast(@intFromPtr(&big)), big.len);
    const s = nox_u8list_to_str(rt, list) orelse return error.AllocFailed;
    defer nox_str_release(rt, s);
    try std.testing.expectEqual(@as(usize, raw.len + big.len), strByteLen(s));
    try std.testing.expectEqualSlices(u8, &raw, s[0..raw.len]);
    try std.testing.expectEqualSlices(u8, &big, s[raw.len .. raw.len + big.len]);
}

/// R2 (v2.2.62): lexer tek/çift tırnaklı dize gövdesi taraması. `start` konumundan başlayıp ilk KAÇIRILMAMIŞ `q` baytının dizinini döner; kaçış (`\`) sonraki baytı atlar; bulunamazsa `n` (veya taşma
/// durumunda `n`ye indirgenmiş değer). Önceki Nox döngüsüyle (bayt başına `at()`) aynı anlam; uzun dizelerde bayt başına çağrı yerine vektörlü arama.
pub export fn nox_scan_str_end(base: i64, start: i64, n: i64, q: i64) i64 {
    const end: usize = @intCast(n);
    var i: usize = @intCast(start);
    const p: [*]const u8 = @ptrFromInt(@as(usize, @intCast(base)));
    const qb: u8 = @intCast(q);
    while (i < end) {
        const k = std.mem.indexOfAny(u8, p[i..end], &[_]u8{ qb, '\\' }) orelse return n;
        i += k;
        if (p[i] == qb) return @intCast(i);
        i += if (i + 1 < end) 2 else 1; // sondaki tek `\`: önceki döngüyle aynı (i+1 → döngü biter)
    }
    return @intCast(@min(i, end));
}

/// v1.162.0: `ord(s)` — `s`in ilk kod noktası; boş `str` için -1.
pub export fn nox_ord_raw(s: ?[*:0]const u8) i64 {
    const p = s orelse return -1;
    // R2-F (v2.2.55): ASCII hızlı yolu — ilk bayt 1..0x7F ise dize boş değildir ve kod noktası o bayttır (aşağıdaki yolla aynı sonuç; dilim kurma/UTF-8 çözme atlanır).
    if (p[0] != 0 and p[0] < 0x80) return p[0];
    const sl = nox_str_slice(p);
    if (sl.len == 0) return -1;
    const len = std.unicode.utf8ByteSequenceLength(sl[0]) catch return sl[0];
    if (len > sl.len) return sl[0];
    return std.unicode.utf8Decode(sl[0..len]) catch sl[0];
}

test "nox_chr_raw/nox_ord_raw gidis-donus" {
    const asap = @import("alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    const cases = [_]i64{ 65, 0xE9, 0x20AC, 0x1F600 };
    for (cases) |cp| {
        const s = nox_chr_raw(rt, cp) orelse return error.ConvFailed;
        defer nox_str_release(rt, s);
        try std.testing.expectEqual(cp, nox_ord_raw(s));
    }
    const bad = nox_chr_raw(rt, -5) orelse return error.ConvFailed;
    defer nox_str_release(rt, bad);
    try std.testing.expectEqual(@as(usize, 0), std.mem.span(bad).len);
}

test "nox_char_from_byte gecerli baytlardan tek karakterlik str uretir" {
    const asap = @import("alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    const s1 = nox_char_from_byte(rt, 'A') orelse return error.ConvFailed;
    defer nox_str_release(rt, s1);
    try std.testing.expectEqualStrings("A", std.mem.span(s1));
    const s2 = nox_char_from_byte(rt, 0xC3) orelse return error.ConvFailed;
    defer nox_str_release(rt, s2);
    try std.testing.expectEqual(@as(usize, 1), std.mem.span(s2).len);
    // 0-255 dışı girdi boş `str` verir; 0 ise tek NUL baytlı `str` (NOX-STR-001).
    const s3 = nox_char_from_byte(rt, 300) orelse return error.ConvFailed;
    defer nox_str_release(rt, s3);
    try std.testing.expectEqual(@as(usize, 0), std.mem.span(s3).len);
    const s4 = nox_char_from_byte(rt, 0) orelse return error.ConvFailed;
    defer nox_str_release(rt, s4);
    try std.testing.expectEqual(@as(usize, 1), nox_str_slice(s4).len);
    try std.testing.expectEqual(@as(u8, 0), nox_str_slice(s4)[0]);
}

test "nox_int_to_str/nox_float_to_str dogru bicimlendirir" {
    const asap = @import("alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    const s1 = nox_int_to_str(rt, 42) orelse return error.ConvFailed;
    defer nox_str_release(rt, s1);
    try std.testing.expectEqualStrings("42", std.mem.sliceTo(s1, 0));

    const s2 = nox_int_to_str(rt, -7) orelse return error.ConvFailed;
    defer nox_str_release(rt, s2);
    try std.testing.expectEqualStrings("-7", std.mem.sliceTo(s2, 0));

    const s3 = nox_float_to_str(rt, 3.5) orelse return error.ConvFailed;
    defer nox_str_release(rt, s3);
    try std.testing.expectEqualStrings("3.5", std.mem.sliceTo(s3, 0));
}

test "int()/float() baştaki ve sondaki ASCII boşluğunu yok sayar, iç boşluğu reddeder" {
    const asap = @import("alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    const Case = struct { text: []const u8, valid: bool, int_value: i64 = 0 };
    const cases = [_]Case{
        .{ .text = " 5 ", .valid = true, .int_value = 5 },
        .{ .text = "5\n", .valid = true, .int_value = 5 },
        .{ .text = "\t-42\r\n", .valid = true, .int_value = -42 },
        .{ .text = "1 2", .valid = false },
        .{ .text = "   ", .valid = false },
        .{ .text = "", .valid = false },
    };
    for (cases) |c| {
        const str = allocStr(rt, c.text, ASCII_UNKNOWN) orelse return error.AllocFailed;
        defer nox_str_release(rt, str);
        try std.testing.expectEqual(@as(i32, if (c.valid) 1 else 0), nox_str_is_valid_int(str));
        if (c.valid) try std.testing.expectEqual(c.int_value, nox_str_to_int(str));
    }

    const f = allocStr(rt, " 2.5\n", ASCII_UNKNOWN) orelse return error.AllocFailed;
    defer nox_str_release(rt, f);
    try std.testing.expectEqual(@as(i32, 1), nox_str_is_valid_float(f));
    try std.testing.expectEqual(@as(f64, 2.5), nox_str_to_float(f));
    const g = allocStr(rt, "2 .5", ASCII_UNKNOWN) orelse return error.AllocFailed;
    defer nox_str_release(rt, g);
    try std.testing.expectEqual(@as(i32, 0), nox_str_is_valid_float(g));
}

test "nox_str_is_valid_int/nox_str_to_int gecerli/gecersiz girdiyi ayirt eder" {
    const asap = @import("alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    const valid = allocStr(rt, "42", ASCII_UNKNOWN) orelse return error.AllocFailed;
    defer nox_str_release(rt, valid);
    try std.testing.expectEqual(@as(i32, 1), nox_str_is_valid_int(valid));
    try std.testing.expectEqual(@as(i64, 42), nox_str_to_int(valid));

    const invalid = allocStr(rt, "abc", ASCII_UNKNOWN) orelse return error.AllocFailed;
    defer nox_str_release(rt, invalid);
    try std.testing.expectEqual(@as(i32, 0), nox_str_is_valid_int(invalid));
}

test "nox_str_is_valid_float/nox_str_to_float gecerli/gecersiz girdiyi ayirt eder" {
    const asap = @import("alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    const valid = allocStr(rt, "3.5", ASCII_UNKNOWN) orelse return error.AllocFailed;
    defer nox_str_release(rt, valid);
    try std.testing.expectEqual(@as(i32, 1), nox_str_is_valid_float(valid));
    try std.testing.expectEqual(@as(f64, 3.5), nox_str_to_float(valid));

    const invalid = allocStr(rt, "abc", ASCII_UNKNOWN) orelse return error.AllocFailed;
    defer nox_str_release(rt, invalid);
    try std.testing.expectEqual(@as(i32, 0), nox_str_is_valid_float(invalid));
}

test "nox_str_release: refcount sıfıra düşünce gerçekten serbest bırakır (sızıntı yok, DebugAllocator doğrular)" {
    const asap = @import("alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    const a = allocStr(rt, "a", ASCII_UNKNOWN) orelse return error.AllocFailed;
    defer nox_str_release(rt, a);
    const b = allocStr(rt, "b", ASCII_UNKNOWN) orelse return error.AllocFailed;
    defer nox_str_release(rt, b);

    const result = nox_str_concat(rt, a, b) orelse return error.ConcatFailed;
    arc.nox_rc_retain(strArcPtr(result));
    nox_str_release(rt, result); // refcount: 1 — hâlâ canlı
    nox_str_release(rt, result); // refcount: 0 — serbest bırakıldı
}

test "v1.142.17: nox_str_append — yerinde büyüme, alias'ta kopya, büyük bloklarda kapasite üssü, doğru serbest bırakma" {
    const asap = @import("alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer {
        const state: *asap.RuntimeState = @ptrCast(@alignCast(rt));
        _ = state;
        asap.nox_runtime_deinit(rt);
    }
    const a1 = nox_str_from_bytes(rt, "ab") orelse return error.AllocFailed;
    var s: [*:0]u8 = a1;
    const piece = nox_str_from_bytes(rt, "xy") orelse return error.AllocFailed;
    defer nox_str_release(rt, piece);
    // alias: ikinci sahip VARKEN ekleme eski bloğu bozmamalı
    arc.nox_rc_retain(strArcPtr(s));
    const alias = s;
    s = nox_str_append(rt, s, piece).?;
    try std.testing.expect(s != alias);
    try std.testing.expectEqualStrings("ab", std.mem.sliceTo(alias, 0));
    try std.testing.expectEqualStrings("abxy", std.mem.sliceTo(s, 0));
    nox_str_release(rt, alias);
    // münhasır ve büyüyen: yüzlerce ekleme sonrası içerik ve uzunluk doğru
    var i: usize = 0;
    while (i < 5000) : (i += 1) s = nox_str_append(rt, s, piece).?;
    try std.testing.expectEqual(@as(u64, 4 + 5000 * 2), strByteLen(s));
    try std.testing.expectEqualStrings("abxyxy", std.mem.sliceTo(s, 0)[0..6]);
    try std.testing.expectEqual(@as(u8, 0), std.mem.sliceTo(s, 0).ptr[strByteLen(s)]);
    // kendini ekleme
    const t = nox_str_from_bytes(rt, "qq") orelse return error.AllocFailed;
    var tt: [*:0]u8 = t;
    tt = nox_str_append(rt, tt, tt).?;
    try std.testing.expectEqualStrings("qqqq", std.mem.sliceTo(tt, 0));
    nox_str_release(rt, tt);
    nox_str_release(rt, s);
}

/// v1.153.0: Python dilim çözümlemesi — `len` elemanlı bir dizi için `[lo:hi:step]`in (başlangıç, eleman sayısı, adım)ı. Sınırlar
/// Python gibi sıkıştırılır (hata yok); adım 0 çağıran tarafından önceden reddedilmelidir (burada 1'e düşer).
pub const SliceSpec = struct { start: i64, count: usize, step: i64 };

pub fn computeSlice(len_u: usize, lo_in: i64, has_lo: bool, hi_in: i64, has_hi: bool, step_in: i64, has_step: bool) SliceSpec {
    const len: i64 = @intCast(len_u);
    const step: i64 = if (has_step and step_in != 0) step_in else 1;
    var lo: i64 = undefined;
    var hi: i64 = undefined;
    if (step > 0) {
        lo = if (has_lo) lo_in else 0;
        hi = if (has_hi) hi_in else len;
        if (lo < 0) {
            lo += len;
            if (lo < 0) lo = 0;
        } else if (lo > len) lo = len;
        if (hi < 0) {
            hi += len;
            if (hi < 0) hi = 0;
        } else if (hi > len) hi = len;
        const count: i64 = if (hi > lo) @divTrunc(hi - lo + step - 1, step) else 0;
        return .{ .start = lo, .count = @intCast(count), .step = step };
    }
    lo = if (has_lo) lo_in else len - 1;
    hi = if (has_hi) hi_in else -1;
    if (has_lo) {
        if (lo < 0) {
            lo += len;
            if (lo < 0) lo = -1;
        } else if (lo >= len) lo = len - 1;
    }
    if (has_hi) {
        if (hi < 0) {
            hi += len;
            if (hi < 0) hi = -1;
        } else if (hi >= len) hi = len - 1;
    }
    const nstep = -step;
    const count: i64 = if (lo > hi) @divTrunc(lo - hi + nstep - 1, nstep) else 0;
    return .{ .start = lo, .count = @intCast(count), .step = step };
}

/// `s[lo:hi:step]` (codepoint tabanlı; geçersiz UTF-8'de bayt semantiği, `nox_str_char_at` ile aynı). Her zaman YENİ bir `str` döner.
pub export fn nox_str_slice_op(rt: ?*anyopaque, s: ?[*:0]const u8, lo: i64, has_lo: i32, hi: i64, has_hi: i32, step: i64, has_step: i32) ?[*:0]u8 {
    const p = s orelse return null;
    const bytes = nox_str_slice(p);
    const info = utf8Info(rt, p);
    const ascii = info.kind == .ascii;
    const byte_mode = info.kind != .valid;
    const n_units: usize = info.count;
    const sp = computeSlice(n_units, lo, has_lo != 0, hi, has_hi != 0, step, has_step != 0);
    const result_ascii: u64 = if (ascii) ASCII_TRUE else ASCII_UNKNOWN;
    if (sp.count == 0) return allocStr(rt, "", ASCII_TRUE);
    if (byte_mode) {
        if (sp.step == 1) return allocStr(rt, bytes[@intCast(sp.start)..][0..sp.count], result_ascii);
        const buf = nox_str_alloc_buf(rt, sp.count) orelse return null;
        var k: usize = 0;
        var idx: i64 = sp.start;
        while (k < sp.count) : ({
            k += 1;
            idx += sp.step;
        }) buf[k] = bytes[@intCast(idx)];
        if (ascii) setStrAsciiState(@ptrCast(buf), ASCII_TRUE);
        return @ptrCast(buf);
    }
    // v2.2.153: geçerli, ASCII olmayan UTF-8 — yalnızca seçili aralık yürünür (indeksle başlangıca O(64) atlanır).
    const start: usize = @intCast(sp.start);
    if (sp.step == 1) {
        const b0 = cpByteOffset(bytes, info, start);
        const b1 = if (info.offs.len != 0) cpByteOffset(bytes, info, start + sp.count) else advanceCps(bytes, b0, sp.count);
        const sub = bytes[b0..b1];
        const st: u64 = if (isAsciiBytes(sub)) ASCII_TRUE else if (sub.len < STR_INDEX_MIN_BYTES) ASCII_FALSE_UTF8 else ASCII_FALSE;
        return allocStr(rt, sub, st);
    }
    const abs_step: usize = @intCast(if (sp.step > 0) sp.step else -sp.step);
    const first_cp: usize = if (sp.step > 0) start else start - (sp.count - 1) * abs_step;
    const b_first = cpByteOffset(bytes, info, first_cp);
    var total: usize = 0;
    var pos = b_first;
    var k: usize = 0;
    while (k < sp.count) : (k += 1) {
        total += utf8SeqLen(bytes[pos]);
        if (k + 1 < sp.count) pos = advanceCps(bytes, pos, abs_step);
    }
    // Sonuç geçerli UTF-8; ascii'liği bayt/codepoint sayısından bilinir (sonradan `len()` taraması gerekmez).
    const res_state: u64 = if (total == sp.count) ASCII_TRUE else if (total < STR_INDEX_MIN_BYTES) ASCII_FALSE_UTF8 else ASCII_FALSE;
    const buf = nox_str_alloc_buf(rt, total) orelse return null;
    var write_pos: usize = 0;
    var write_end: usize = total;
    pos = b_first;
    k = 0;
    while (k < sp.count) : (k += 1) {
        const l = utf8SeqLen(bytes[pos]);
        if (sp.step > 0) {
            @memcpy(buf[write_pos..][0..l], bytes[pos..][0..l]);
            write_pos += l;
        } else {
            write_end -= l;
            @memcpy(buf[write_end..][0..l], bytes[pos..][0..l]);
        }
        if (k + 1 < sp.count) pos = advanceCps(bytes, pos, abs_step);
    }
    setStrAsciiState(@ptrCast(buf), res_state);
    return @ptrCast(buf);
}

fn selectedAt(sp: SliceSpec, j: i64) bool {
    if (sp.step > 0) {
        if (j < sp.start) return false;
        const d = j - sp.start;
        return @mod(d, sp.step) == 0 and @divExact(d, sp.step) < @as(i64, @intCast(sp.count));
    }
    if (j > sp.start) return false;
    const d = sp.start - j;
    return @mod(d, -sp.step) == 0 and @divExact(d, -sp.step) < @as(i64, @intCast(sp.count));
}

/// `s * n` / `n * s` — `s`in `n` kez art arda birleşimi (`n <= 0` → boş dize), tek tahsisle.
pub export fn nox_str_repeat(rt: ?*anyopaque, s: ?[*:0]const u8, n: i64) ?[*:0]u8 {
    const p = s orelse return null;
    if (n <= 0) return allocStr(rt, "", ASCII_TRUE);
    const bytes = nox_str_slice(p);
    const count: usize = @intCast(n);
    const buf = nox_str_alloc_buf(rt, bytes.len * count) orelse return null;
    // v2.1.85: kalıp bir kez kopyalanır, dolu bölge ikiye katlanarak çoğaltılır (eskiden `count` adet küçük `memcpy`); tek baytlıkta `memset`.
    const total = bytes.len * count;
    if (bytes.len == 1) {
        @memset(buf[0..total], bytes[0]);
    } else if (total > 0) {
        @memcpy(buf[0..bytes.len], bytes);
        var filled: usize = bytes.len;
        while (filled < total) {
            const chunk = @min(filled, total - filled);
            @memcpy(buf[filled..][0..chunk], buf[0..chunk]);
            filled += chunk;
        }
    }
    if (ensureAsciiResolved(p)) setStrAsciiState(@ptrCast(buf), ASCII_TRUE);
    return @ptrCast(buf);
}

test "v1.153.0: computeSlice Python dilim semantiği" {
    const t = std.testing;
    // [1,2,3,4,5][1:4] → start 1 count 3
    var sp = computeSlice(5, 1, true, 4, true, 0, false);
    try t.expectEqual(@as(i64, 1), sp.start);
    try t.expectEqual(@as(usize, 3), sp.count);
    // negatif sınırlar: [-2:] → start 3 count 2
    sp = computeSlice(5, -2, true, 0, false, 0, false);
    try t.expectEqual(@as(i64, 3), sp.start);
    try t.expectEqual(@as(usize, 2), sp.count);
    // aralık dışı: [10:20] → boş; [-100:100] → hepsi
    sp = computeSlice(5, 10, true, 20, true, 0, false);
    try t.expectEqual(@as(usize, 0), sp.count);
    sp = computeSlice(5, -100, true, 100, true, 0, false);
    try t.expectEqual(@as(usize, 5), sp.count);
    // adım 2: [::2] → 0,2,4
    sp = computeSlice(5, 0, false, 0, false, 2, true);
    try t.expectEqual(@as(usize, 3), sp.count);
    // adım -1: [::-1] → start 4 count 5
    sp = computeSlice(5, 0, false, 0, false, -1, true);
    try t.expectEqual(@as(i64, 4), sp.start);
    try t.expectEqual(@as(usize, 5), sp.count);
    // [3:0:-1] → 3,2,1
    sp = computeSlice(5, 3, true, 0, true, -1, true);
    try t.expectEqual(@as(usize, 3), sp.count);
    // [::-2] on len 5 → 4,2,0
    sp = computeSlice(5, 0, false, 0, false, -2, true);
    try t.expectEqual(@as(usize, 3), sp.count);
    // boş dizi
    sp = computeSlice(0, 0, false, 0, false, -1, true);
    try t.expectEqual(@as(usize, 0), sp.count);
}

/// v1.156.0 (`s.find(sub)`): `needle`ın ilk konumunun CODEPOINT indeksi (yoksa -1; boş needle → 0). ASCII dizelerde bayt indeksi = codepoint indeksi.
pub export fn nox_str_find(s: ?[*:0]const u8, needle: ?[*:0]const u8) i64 {
    const p = s orelse return -1;
    const bytes = nox_str_slice(p);
    const nb = nox_str_slice(needle orelse return -1);
    if (nb.len == 0) return 0;
    const idx = fastIndexOf(bytes, nb) orelse return -1;
    if (ensureAsciiResolved(p)) return @intCast(idx);
    const cps = std.unicode.utf8CountCodepoints(bytes[0..idx]) catch idx;
    return @intCast(cps);
}

/// `s.count(sub)`: çakışmayan geçiş sayısı; boş `sub` → `len(s) + 1` (Python).
pub export fn nox_str_count(s: ?[*:0]const u8, needle: ?[*:0]const u8) i64 {
    const p = s orelse return 0;
    const bytes = nox_str_slice(p);
    const nb = nox_str_slice(needle orelse return 0);
    if (nb.len == 0) return nox_str_char_count(p) + 1;
    var n: i64 = 0;
    var start: usize = 0;
    while (start <= bytes.len) {
        const pos = fastIndexOf(bytes[start..], nb) orelse break;
        n += 1;
        start += pos + nb.len;
    }
    return n;
}

/// `s.isdigit()`(0) / `isalpha()`(1) / `isalnum()`(2) / `isspace()`(3) / `isupper()`(4) / `islower()`(5) / `isdecimal()`(6) /
/// `isnumeric()`(7); boş dize → 0. ASCII dizelerde hızlı yol, aksi halde Unicode sınıflandırması (`unicode.zig`).
pub export fn nox_str_char_class(s: ?[*:0]const u8, kind: i32) i64 {
    const bytes = nox_str_slice(s orelse return 0);
    if (bytes.len == 0) return 0;
    var non_ascii = kind >= 6;
    if (!non_ascii) for (bytes) |c| if (c >= 0x80) {
        non_ascii = true;
        break;
    };
    if (non_ascii) return if (unicode.charClass(bytes, @enumFromInt(kind))) 1 else 0;
    var cased = false;
    for (bytes) |c| {
        const ok = switch (kind) {
            0 => std.ascii.isDigit(c),
            1 => std.ascii.isAlphabetic(c),
            2 => std.ascii.isAlphanumeric(c),
            3 => std.ascii.isWhitespace(c),
            4 => blk: {
                if (std.ascii.isLower(c)) break :blk false;
                if (std.ascii.isUpper(c)) cased = true;
                break :blk true;
            },
            5 => blk: {
                if (std.ascii.isUpper(c)) break :blk false;
                if (std.ascii.isLower(c)) cased = true;
                break :blk true;
            },
            else => false,
        };
        if (!ok) return 0;
    }
    if (kind == 4 or kind == 5) return if (cased) 1 else 0;
    return 1;
}

/// `s.ljust(w[, f])`(0) / `rjust`(1) / `center`(2) / `zfill`(3): codepoint genişliğine göre doldurma; `fill` boş/null ise boşluk (`zfill` için '0'),
/// çok karakterliyse ilk codepoint kullanılır. `zfill` işaret ('+'/'-') duyarlıdır.
pub export fn nox_str_just(rt: ?*anyopaque, s: ?[*:0]const u8, width: i64, fill: ?[*:0]const u8, mode: i32) ?[*:0]u8 {
    const p = s orelse return null;
    const bytes = nox_str_slice(p);
    const cur: i64 = nox_str_char_count(p);
    if (width <= cur) return allocStr(rt, bytes, if (ensureAsciiResolved(p)) ASCII_TRUE else ASCII_UNKNOWN);
    const pad: usize = @intCast(width - cur);
    var fill_bytes: []const u8 = if (mode == 3) "0" else " ";
    if (fill) |f| {
        const fb = nox_str_slice(f);
        if (fb.len > 0) {
            const l = std.unicode.utf8ByteSequenceLength(fb[0]) catch 1;
            fill_bytes = fb[0..@min(@as(usize, l), fb.len)];
        }
    }
    var left: usize = 0;
    var sign_len: usize = 0;
    switch (mode) {
        0 => left = 0,
        1 => left = pad,
        2 => left = pad / 2 + (pad & @as(usize, @intCast(width)) & 1),
        else => {
            left = pad;
            if (bytes.len > 0 and (bytes[0] == '-' or bytes[0] == '+')) sign_len = 1;
        },
    }
    const right = pad - left;
    const total = bytes.len + pad * fill_bytes.len;
    const buf = nox_str_alloc_buf(rt, total) orelse return null;
    var w: usize = 0;
    if (mode == 3) {
        @memcpy(buf[0..sign_len], bytes[0..sign_len]);
        w = sign_len;
    }
    var i: usize = 0;
    while (i < left) : (i += 1) {
        @memcpy(buf[w..][0..fill_bytes.len], fill_bytes);
        w += fill_bytes.len;
    }
    const body = if (mode == 3) bytes[sign_len..] else bytes;
    @memcpy(buf[w..][0..body.len], body);
    w += body.len;
    i = 0;
    while (i < right) : (i += 1) {
        @memcpy(buf[w..][0..fill_bytes.len], fill_bytes);
        w += fill_bytes.len;
    }
    return @ptrCast(buf);
}

test "v1.156.0: nox_str_find/count/char_class/just" {
    const asap = @import("alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    const s = allocStr(rt, "héllo hello", ASCII_UNKNOWN) orelse return error.Failed;
    defer nox_str_release(rt, s);
    const sub = allocStr(rt, "llo", ASCII_UNKNOWN) orelse return error.Failed;
    defer nox_str_release(rt, sub);
    try std.testing.expectEqual(@as(i64, 2), nox_str_find(s, sub));
    try std.testing.expectEqual(@as(i64, 2), nox_str_count(s, sub));
    const d = allocStr(rt, "12a", ASCII_UNKNOWN) orelse return error.Failed;
    defer nox_str_release(rt, d);
    try std.testing.expectEqual(@as(i64, 0), nox_str_char_class(d, 0));
    const d2 = allocStr(rt, "123", ASCII_UNKNOWN) orelse return error.Failed;
    defer nox_str_release(rt, d2);
    try std.testing.expectEqual(@as(i64, 1), nox_str_char_class(d2, 0));
    const neg = allocStr(rt, "-42", ASCII_UNKNOWN) orelse return error.Failed;
    defer nox_str_release(rt, neg);
    const z = nox_str_just(rt, neg, 6, null, 3) orelse return error.Failed;
    defer nox_str_release(rt, z);
    try std.testing.expectEqualStrings("-00042", nox_str_slice(z));
    const ab = allocStr(rt, "ab", ASCII_UNKNOWN) orelse return error.Failed;
    defer nox_str_release(rt, ab);
    const c = nox_str_just(rt, ab, 5, null, 2) orelse return error.Failed;
    defer nox_str_release(rt, c);
    try std.testing.expectEqualStrings("  ab ", nox_str_slice(c));
}

test "isAsciiBytes: SIMD blok sınırlarında ve kuyrukta ASCII-dışı baytı yakalar" {
    var b: [100]u8 = @splat('a');
    try std.testing.expect(isAsciiBytes(&b));
    for ([_]usize{ 0, 31, 32, 63, 64, 95, 99 }) |pos| {
        b[pos] = 0xC3;
        try std.testing.expect(!isAsciiBytes(&b));
        b[pos] = 'a';
    }
    try std.testing.expect(isAsciiBytes(""));
}

test "formatFloatRepr: hızlı yol genel yolla birebir aynı (rastgele ondalıklar + rastgele çiftler)" {
    var prng = std.Random.DefaultPrng.init(0xF10A7);
    const rnd = prng.random();
    var a: [64]u8 = undefined;
    var b: [64]u8 = undefined;
    var fast_hits: usize = 0;
    var n: usize = 0;
    while (n < 400000) : (n += 1) {
        var f: f64 = undefined;
        switch (n % 3) {
            0 => f = @as(f64, @floatFromInt(rnd.intRangeAtMost(i64, -(1 << 40), 1 << 40))) / fast_pow10[rnd.intRangeAtMost(usize, 0, 9)],
            1 => f = @as(f64, @floatFromInt(rnd.intRangeAtMost(i64, 1, 100000))) * 0.5 + 0.25,
            else => f = @bitCast(rnd.int(u64)),
        }
        if (formatFloatReprFast(&a, f)) |fast| {
            fast_hits += 1;
            try std.testing.expectEqualStrings(formatFloatReprSlow(&b, f), fast);
        }
    }
    try std.testing.expect(fast_hits > 100000);
    // sınırlar
    for ([_]f64{ 0.0001, 0.00011, 0.5, 0.1, 0.2, 0.3, 1.1, 99999999999999.9, -0.0001, -123.456, 0.000099999 }) |f| {
        if (formatFloatReprFast(&a, f)) |fast| try std.testing.expectEqualStrings(formatFloatReprSlow(&b, f), fast);
    }
}

test "nox_int_to_str: uç değerler std.fmt ile aynı ve kısa kopya sınırları (0, 1, 3, 4, 7, 8, 15, 16, 17 bayt) doğru" {
    const asap = @import("alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    const cases = [_]i64{ 0, 1, -1, 9, 10, 99, 100, 999, 1000, 12345, -12345, 2147483647, -2147483648, 4294967296, 999999999999999, 1000000000000000, std.math.maxInt(i64), std.math.minInt(i64) };
    for (cases) |n| {
        const s = nox_int_to_str(rt, n) orelse return error.AllocFailed;
        defer nox_str_release(rt, s);
        var buf: [24]u8 = undefined;
        const want = try std.fmt.bufPrint(&buf, "{d}", .{n});
        try std.testing.expectEqualStrings(want, std.mem.sliceTo(s, 0));
        try std.testing.expectEqual(@as(u64, want.len), strByteLen(s));
    }
    // allocStr/concat: her kısa-kopya uzunluk sınıfı
    var src: [40]u8 = undefined;
    for (&src, 0..) |*c, i| c.* = @intCast('a' + (i % 26));
    var n: usize = 0;
    while (n <= 40) : (n += 1) {
        const s = allocStr(rt, src[0..n], ASCII_TRUE) orelse return error.AllocFailed;
        defer nox_str_release(rt, s);
        try std.testing.expectEqualStrings(src[0..n], std.mem.sliceTo(s, 0));
        const a = allocStr(rt, src[0..n], ASCII_TRUE) orelse return error.AllocFailed;
        defer nox_str_release(rt, a);
        const b = allocStr(rt, src[n..], ASCII_TRUE) orelse return error.AllocFailed;
        defer nox_str_release(rt, b);
        const c = nox_str_concat(rt, a, b) orelse return error.AllocFailed;
        defer nox_str_release(rt, c);
        try std.testing.expectEqualStrings(src[0..40], std.mem.sliceTo(c, 0));
    }
}

/// v2.2.77: UZUNLUK-bilgili eşitlik/sıralama. Önceden `strcmp` (NUL sonlandırmalı) kullanılıyordu: gömülü `\x00` içeren `str`/`bytes` değerleri yanlış eşit/sıralı çıkıyordu
/// (`"ab\x00x" == "ab"` doğru sanılıyordu). Başlıktaki bayt uzunluğu önce karşılaştırılır (uzunluk farkı ucuz kısa devre), sonra `memcmp`.
pub export fn nox_str_eq(a: ?[*:0]const u8, b: ?[*:0]const u8) i32 {
    const sa: []const u8 = if (a) |p| nox_str_slice(p) else "";
    const sb: []const u8 = if (b) |p| nox_str_slice(p) else "";
    return if (std.mem.eql(u8, sa, sb)) 1 else 0;
}

/// Bayt sözlük sırası (UTF-8'de codepoint sırasıyla aynı): <0, 0, >0. Ortak önek eşitse kısa olan küçüktür.
pub export fn nox_str_cmp(a: ?[*:0]const u8, b: ?[*:0]const u8) i32 {
    const sa: []const u8 = if (a) |p| nox_str_slice(p) else "";
    const sb: []const u8 = if (b) |p| nox_str_slice(p) else "";
    return switch (std.mem.order(u8, sa, sb)) {
        .lt => -1,
        .eq => 0,
        .gt => 1,
    };
}

test "nox_str_eq/nox_str_cmp gomulu NUL'u gorur" {
    const asap = @import("alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    const a = nox_str_from_bytes(rt, "ab\x00x") orelse return error.OutOfMemory;
    defer nox_str_release(rt, a);
    const b = nox_str_from_bytes(rt, "ab") orelse return error.OutOfMemory;
    defer nox_str_release(rt, b);
    try std.testing.expectEqual(@as(i32, 0), nox_str_eq(a, b));
    try std.testing.expectEqual(@as(i32, 1), nox_str_eq(a, a));
    try std.testing.expectEqual(@as(i32, 1), nox_str_cmp(a, b));
    try std.testing.expectEqual(@as(i32, -1), nox_str_cmp(b, a));
    const e = nox_str_from_bytes(rt, "") orelse return error.OutOfMemory;
    defer nox_str_release(rt, e);
    const z = nox_str_from_bytes(rt, "\x00") orelse return error.OutOfMemory;
    defer nox_str_release(rt, z);
    try std.testing.expectEqual(@as(i32, -1), nox_str_cmp(e, z));
}

// ---------------------------------------------------------------------------------------------------------------------
// v2.2.77: yerleşik `bytes` tipi (bkz. `project/bytes-tipi-gorev-belgesi-2026-11.md`). `bytes` değerleri `str` ile AYNI bellek düzenindedir
// (ARC başlığı + paketlenmiş uzunluk başlığı + baytlar + NUL); aşağıdakiler BAYT tabanlı ilkellerdir (codepoint semantiği YOK). Dil yüzeyi
// (`len`, indeks, dilim, yineleme, `decode`...) `stdlib/nox/core.nox` içindeki `__nox_bytes_*` Nox işlevleriyle bunların üstüne kurulur.
// Not: bu dosya WASM hedeflerine de derlenir — `std.heap.page_allocator` KULLANILMAZ; çıktılar `allocStrLen` ile yerinde doldurulur.
// ---------------------------------------------------------------------------------------------------------------------

/// `len` baytlık (içeriği çağıranın dolduracağı) yeni bir `str`/`bytes` ayırır: başlık yazılır, sondaki NUL konur; döner: veri işaretçisi.
fn allocStrLen(rt: ?*anyopaque, len: usize) ?[*]u8 {
    const raw = arc.nox_rc_alloc(rt, STR_HEADER_SIZE + len + 1) orelse return null;
    const base: [*]u8 = @ptrCast(raw);
    const header: *align(1) i64 = @ptrCast(base);
    header.* = abi_layout.packStrHeader(len, ASCII_UNKNOWN);
    const data = base + STR_HEADER_SIZE;
    data[len] = 0;
    return data;
}

pub export fn nox_bt_len(s: ?[*:0]const u8) i64 {
    return nox_str_byte_len(s);
}

/// Çağıran `0 <= idx < len` doğruladı (Nox sarmalayıcısı `IndexError` fırlatır).
pub export fn nox_bt_get(s: ?[*:0]const u8, idx: i64) i64 {
    return nox_str_byte_at(s, idx);
}

/// `b[lo:hi]` için bayt kopyası; sınırlar `[0, len]`e KIRPILIR, `hi < lo` boş sonuç verir (Python dilim semantiği; negatif indeksler Nox sarmalayıcısında çözülür).
pub export fn nox_bt_sub(rt: ?*anyopaque, s: ?[*:0]const u8, lo: i64, hi: i64) ?[*:0]u8 {
    const p = s orelse return nox_str_from_bytes(rt, "");
    const bytes = nox_str_slice(p);
    const n: i64 = @intCast(bytes.len);
    const l = std.math.clamp(lo, 0, n);
    const h = std.math.clamp(hi, 0, n);
    if (h <= l) return nox_str_from_bytes(rt, "");
    return nox_str_from_bytes(rt, bytes[@intCast(l)..@intCast(h)]);
}

/// `bytes(list[int])`: her eleman 0..255 (Nox sarmalayıcısı aralığı ÖNCEDEN doğrular; burada `& 0xFF`).
pub export fn nox_bt_from_ints(rt: ?*anyopaque, list_ptr: ?*anyopaque) ?[*:0]u8 {
    const lp = list_ptr orelse return nox_str_from_bytes(rt, "");
    const base: [*]u8 = @ptrCast(lp);
    const len: usize = @intCast(@as(*align(1) i64, @ptrCast(base)).*);
    const src = abi_layout.listData(base);
    const out = allocStrLen(rt, len) orelse return null;
    for (0..len) |i| {
        const v = @as(*align(1) i64, @ptrCast(src + 8 * i)).*;
        out[i] = @truncate(@as(u64, @bitCast(v)));
    }
    return @ptrCast(out);
}

/// `for x in b` / `b.to_list()`: baytları `list[int]` olarak (her eleman 8 bayt) döner.
pub export fn nox_bt_to_ints(rt: ?*anyopaque, s: ?[*:0]const u8) ?*anyopaque {
    const bytes: []const u8 = if (s) |p| nox_str_slice(p) else "";
    const raw = arc.nox_list_new(rt, bytes.len, 8) orelse return null;
    const base: [*]u8 = @ptrCast(raw);
    const data = abi_layout.listData(base);
    for (bytes, 0..) |b, i| @as(*align(1) i64, @ptrCast(data + 8 * i)).* = b;
    return raw;
}

pub export fn nox_bt_is_utf8(s: ?[*:0]const u8) i64 {
    const p = s orelse return 1;
    return if (std.unicode.utf8ValidateSlice(nox_str_slice(p))) 1 else 0;
}

/// `bytes` -> `str` ve `str` -> `bytes`: bayt-tam kopya (UTF-8 doğrulaması Nox sarmalayıcısında: `decode`).
pub export fn nox_bt_to_str(rt: ?*anyopaque, s: ?[*:0]const u8) ?[*:0]u8 {
    const p = s orelse return nox_str_from_bytes(rt, "");
    return nox_str_from_bytes(rt, nox_str_slice(p));
}

pub export fn nox_str_to_bytes(rt: ?*anyopaque, s: ?[*:0]const u8) ?[*:0]u8 {
    const p = s orelse return nox_str_from_bytes(rt, "");
    return nox_str_from_bytes(rt, nox_str_slice(p));
}

pub export fn nox_bt_hex(rt: ?*anyopaque, s: ?[*:0]const u8) ?[*:0]u8 {
    const bytes: []const u8 = if (s) |p| nox_str_slice(p) else "";
    const out = allocStrLen(rt, bytes.len * 2) orelse return null;
    const digits = "0123456789abcdef";
    for (bytes, 0..) |b, i| {
        out[2 * i] = digits[b >> 4];
        out[2 * i + 1] = digits[b & 0xF];
    }
    return @ptrCast(out);
}

/// `repr(bytes)` kaçışı: tek bir bayt için üretilen metin uzunluğu (`quote`: kaçışlanacak tırnak).
fn bytesReprLen(b: u8, quote: u8) usize {
    if (b == '\\' or b == '\n' or b == '\r' or b == '\t') return 2;
    if (b >= 0x20 and b <= 0x7E) return if (b == quote) 2 else 1;
    return 4;
}

fn bytesReprWrite(out: [*]u8, b: u8, quote: u8) usize {
    const hex = "0123456789abcdef";
    const esc: u8 = switch (b) {
        '\\' => '\\',
        '\n' => 'n',
        '\r' => 'r',
        '\t' => 't',
        else => 0,
    };
    if (esc != 0) {
        out[0] = '\\';
        out[1] = esc;
        return 2;
    }
    if (b >= 0x20 and b <= 0x7E) {
        if (b == quote) {
            out[0] = '\\';
            out[1] = b;
            return 2;
        }
        out[0] = b;
        return 1;
    }
    out[0] = '\\';
    out[1] = 'x';
    out[2] = hex[b >> 4];
    out[3] = hex[b & 0xF];
    return 4;
}

/// Python `repr(bytes)` biçimi: `b'...'`; içerik yalnız `'` taşıyorsa `b"..."`, ikisini de taşıyorsa `'` ve `\'` kaçışı.
pub export fn nox_bt_repr(rt: ?*anyopaque, s: ?[*:0]const u8) ?[*:0]u8 {
    const bytes: []const u8 = if (s) |p| nox_str_slice(p) else "";
    const has_sq = std.mem.indexOfScalar(u8, bytes, '\'') != null;
    const has_dq = std.mem.indexOfScalar(u8, bytes, '"') != null;
    const quote: u8 = if (has_sq and !has_dq) '"' else '\'';
    var total: usize = 3; // b + açılış + kapanış tırnağı
    for (bytes) |b| total += bytesReprLen(b, quote);
    const out = allocStrLen(rt, total) orelse return null;
    out[0] = 'b';
    out[1] = quote;
    var at: usize = 2;
    for (bytes) |b| at += bytesReprWrite(out + at, b, quote);
    out[at] = quote;
    return @ptrCast(out);
}

test "bytes ilkelleri: uzunluk, kirpmali dilim, onaltilik, repr ve UTF-8" {
    const asap = @import("alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    const b = nox_str_from_bytes(rt, "a\x00\xffb'") orelse return error.OutOfMemory;
    defer nox_str_release(rt, b);
    try std.testing.expectEqual(@as(i64, 5), nox_bt_len(b));
    try std.testing.expectEqual(@as(i64, 0xff), nox_bt_get(b, 2));
    const sub = nox_bt_sub(rt, b, -3, 99) orelse return error.OutOfMemory;
    defer nox_str_release(rt, sub);
    try std.testing.expectEqual(@as(i64, 5), nox_bt_len(sub));
    const sub2 = nox_bt_sub(rt, b, 1, 3) orelse return error.OutOfMemory;
    defer nox_str_release(rt, sub2);
    try std.testing.expectEqual(@as(i64, 2), nox_bt_len(sub2));
    const hx = nox_bt_hex(rt, b) orelse return error.OutOfMemory;
    defer nox_str_release(rt, hx);
    try std.testing.expectEqualStrings("6100ff6227", std.mem.span(hx));
    const rp = nox_bt_repr(rt, b) orelse return error.OutOfMemory;
    defer nox_str_release(rt, rp);
    try std.testing.expectEqualStrings("b\"a\\x00\\xffb'\"", std.mem.span(rp));
    try std.testing.expectEqual(@as(i64, 0), nox_bt_is_utf8(b));
    const ok = nox_str_from_bytes(rt, "caf\xc3\xa9") orelse return error.OutOfMemory;
    defer nox_str_release(rt, ok);
    try std.testing.expectEqual(@as(i64, 1), nox_bt_is_utf8(ok));
    try std.testing.expectEqual(@as(i64, 5), nox_bt_len(ok)); // BAYT uzunluğu (codepoint değil)
}
