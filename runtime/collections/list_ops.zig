//! `list[T]` ek işlemleri — v1.150.0 (bkz. nox-teknik-spesifikasyon.md §3.267): `copy`, `+`, `*`, dilimleme, `reverse`,
//! `insert`, `remove`/`del`/`pop(i)`. Listenin ham düzeni `append`/`sort` ile aynıdır (v2.2.43, bkz. `shared/abi_layout.zig`): 8 bayt uzunluk + 8 bayt kapasite +
//! 8 bayt `data` göstericisi + (başlangıçta `data`nın işaret ettiği satır içi) `esz` baytlık elemanlar (`bool`/`u8`/`i8` 1, `u16`/`i16` 2, `i32`/`u32` 4, diğerleri 8).
//!
//! **Sahiplik (`kind`):** yeni liste üreten işlemler (`copy`/`concat`/`repeat`/`slice`) kopyalanan elemanları RETAIN eder (liste
//! başına bağımsız bir ikinci sahip, Python'un yüzeysel kopyası): `kind == 0` skaler (retain yok), `1` `str` (paketlenmiş
//! başlıklı: `nox_str_retain`), `2` düz ARC işaretçisi (sınıf/liste/dict/closure/kutulanmış skaler: `nox_rc_retain`).
//! `reverse`/`move_last`/`remove_at` yalnızca YERİNDE bayt taşır (elemanların refcount'u değişmez); silinen elemanı
//! serbest bırakmak ÇAĞIRANIN (codegen) işidir.

const std = @import("std");
const arc = @import("../alloc/arc.zig");
const str_mod = @import("../str.zig");
const abi_layout = @import("abi_layout");
const errors = @import("../errors/handle.zig");

/// Listenin eleman tamponu (`data` göstericisi): satır içi ya da büyümeden sonra ayrı tampon.
inline fn dat(p: [*]const u8) [*]u8 {
    return abi_layout.listData(@constCast(p));
}

// Faz 9.0 F6: uzunluk sözcüğü paylaşılan listelerde kilitsiz okunur (`len(xs)`) — gevşek (monotonic) atomik erişim yarış yok sayılmaz, maliyeti sıfırdır.
// (wasm32'de 64-bit atomik yok: tek iş parçacıklı, düz erişim.)
fn hdrLen(list: [*]u8) usize {
    if (comptime @import("builtin").cpu.arch.isWasm()) return @intCast(@as(*align(1) i64, @ptrCast(list)).*);
    return @intCast(@atomicLoad(i64, @as(*align(8) i64, @ptrCast(@alignCast(list))), .monotonic));
}

fn setLen(list: [*]u8, n: usize) void {
    if (comptime @import("builtin").cpu.arch.isWasm()) {
        @as(*align(1) i64, @ptrCast(list)).* = @intCast(n);
        return;
    }
    @atomicStore(i64, @as(*align(8) i64, @ptrCast(@alignCast(list))), @intCast(n), .monotonic);
}

fn retainElem(slot: [*]const u8, kind: i32) void {
    if (kind == 0) return;
    const v: i64 = @as(*align(1) const i64, @ptrCast(slot)).*;
    if (v == 0) return;
    const p: usize = @intCast(v);
    if (kind == 1) {
        str_mod.nox_str_retain(@ptrFromInt(p));
    } else {
        arc.nox_rc_retain(@ptrFromInt(p));
    }
}

/// R1-P0.2 (v2.2.65): bellek yoksa fail-stop (`nox_out_of_memory`; codegen'in append/literal yollarıyla AYNI politika). Eskiden null dönüp çağıranın bir sonraki erişiminde boş-gösterici çökmesine yol açıyordu.
fn newList(rt: ?*anyopaque, n: usize, esz: usize) [*]u8 {
    const raw = arc.nox_list_new(rt, n, esz) orelse errors.nox_out_of_memory();
    return @ptrCast(raw);
}

/// `[src.lo, src.hi)` aralığını yeni bir listeye kopyalar (retain'li). `lo <= hi <= len` çağıran tarafından sağlanır.
fn sliceRaw(rt: ?*anyopaque, src: [*]const u8, lo: usize, hi: usize, esz: usize, kind: i32) ?*anyopaque {
    const n = hi - lo;
    const out = newList(rt, n, esz);
    if (n > 0) @memcpy(dat(out)[0 .. n * esz], dat(src)[lo * esz ..][0 .. n * esz]);
    if (kind != 0) {
        var i: usize = 0;
        while (i < n) : (i += 1) retainElem(dat(out) + i * esz, kind);
    }
    return @ptrCast(out);
}

pub export fn nox_list_copy(rt: ?*anyopaque, src: ?*anyopaque, esz: i64, kind: i32) ?*anyopaque {
    const s: [*]const u8 = @ptrCast(src orelse return null);
    return sliceRaw(rt, s, 0, hdrLen(@constCast(s)), @intCast(esz), kind);
}

pub export fn nox_list_concat(rt: ?*anyopaque, a: ?*anyopaque, b: ?*anyopaque, esz_i: i64, kind: i32) ?*anyopaque {
    const pa: [*]const u8 = @ptrCast(a orelse return null);
    const pb: [*]const u8 = @ptrCast(b orelse return null);
    const esz: usize = @intCast(esz_i);
    const la = hdrLen(@constCast(pa));
    const lb = hdrLen(@constCast(pb));
    const out = newList(rt, la + lb, esz);
    if (la > 0) @memcpy(dat(out)[0 .. la * esz], dat(pa)[0 .. la * esz]);
    if (lb > 0) @memcpy(dat(out)[la * esz ..][0 .. lb * esz], dat(pb)[0 .. lb * esz]);
    if (kind != 0) {
        var i: usize = 0;
        while (i < la + lb) : (i += 1) retainElem(dat(out) + i * esz, kind);
    }
    return @ptrCast(out);
}

/// `list * n` (n <= 0 → boş liste).
pub export fn nox_list_repeat(rt: ?*anyopaque, a: ?*anyopaque, n_i: i64, esz_i: i64, kind: i32) ?*anyopaque {
    const pa: [*]const u8 = @ptrCast(a orelse return null);
    const esz: usize = @intCast(esz_i);
    const la = hdrLen(@constCast(pa));
    const reps: usize = if (n_i <= 0) 0 else @intCast(n_i);
    const out = newList(rt, la * reps, esz);
    // v2.1.85: kalıp bir kez kopyalanır, sonra dolu bölge ikiye katlanarak çoğaltılır (O(log n) `memcpy`; `[x] * n` için eskiden n adet 1-8 baytlık
    // kopya vardı). Tek baytlık elemanda (`list[bool]`/`u8`) doğrudan `memset`.
    const total = la * reps * esz;
    if (total > 0) {
        const unit = la * esz;
        const dst = dat(out);
        if (unit == 1) {
            @memset(dst[0..total], dat(pa)[0]);
        } else {
            @memcpy(dst[0..unit], dat(pa)[0..unit]);
            var filled: usize = unit;
            while (filled < total) {
                const chunk = @min(filled, total - filled);
                @memcpy(dst[filled..][0..chunk], dst[0..chunk]);
                filled += chunk;
            }
        }
    }
    if (kind != 0) {
        var i: usize = 0;
        while (i < la * reps) : (i += 1) retainElem(dat(out) + i * esz, kind);
    }
    return @ptrCast(out);
}

/// Python dilimi `a[lo:hi:step]`: negatif sınırlar sondan sayılır, aralık dışı sınırlar sıkıştırılır, hata fırlatmaz (adım 0'ı
/// çağıran reddeder). `has_*` yanlışsa ilgili bölüm atlanmıştır. Yeni liste, kopyalanan elemanları retain eder.
pub export fn nox_list_slice(rt: ?*anyopaque, a: ?*anyopaque, lo_i: i64, has_lo: i32, hi_i: i64, has_hi: i32, step_i: i64, has_step: i32, esz_i: i64, kind: i32) ?*anyopaque {
    const pa: [*]const u8 = @ptrCast(a orelse return null);
    const esz: usize = @intCast(esz_i);
    const sp = str_mod.computeSlice(hdrLen(@constCast(pa)), lo_i, has_lo != 0, hi_i, has_hi != 0, step_i, has_step != 0);
    if (sp.step == 1) {
        const lo: usize = if (sp.count == 0) 0 else @intCast(sp.start);
        return sliceRaw(rt, pa, lo, lo + sp.count, esz, kind);
    }
    const out = newList(rt, sp.count, esz);
    var k: usize = 0;
    var idx: i64 = sp.start;
    while (k < sp.count) : ({
        k += 1;
        idx += sp.step;
    }) {
        const src = dat(pa) + @as(usize, @intCast(idx)) * esz;
        @memcpy(dat(out)[k * esz ..][0..esz], src[0..esz]);
        retainElem(dat(out) + k * esz, kind);
    }
    return @ptrCast(out);
}

/// Elemanları yerinde ters çevirir. Yaygın eleman genişlikleri (1/2/4/8 bayt) tipli döngülerle çevrilir (LLVM vektörleştirir); önceden her eleman bayt bayt takas ediliyordu (1M `list[int]` için ~1,6 ms → ~0,3 ms).
pub export fn nox_list_reverse(list: ?*anyopaque, esz_i: i64) void {
    const base: [*]u8 = @ptrCast(list orelse return);
    const esz: usize = @intCast(esz_i);
    const n = hdrLen(base);
    if (n < 2) return;
    switch (esz) {
        1 => reverseTyped(u8, base, n),
        2 => reverseTyped(u16, base, n),
        4 => reverseTyped(u32, base, n),
        8 => reverseTyped(u64, base, n),
        else => {
            var i: usize = 0;
            var j: usize = n - 1;
            while (i < j) : ({
                i += 1;
                j -= 1;
            }) {
                var k: usize = 0;
                while (k < esz) : (k += 1) {
                    const d = dat(base);
                    const tmp = d[i * esz + k];
                    d[i * esz + k] = d[j * esz + k];
                    d[j * esz + k] = tmp;
                }
            }
        },
    }
}

inline fn reverseTyped(comptime T: type, base: [*]u8, n: usize) void {
    const p: [*]align(1) T = @ptrCast(dat(base));
    var i: usize = 0;
    var j: usize = n - 1;
    while (i < j) : ({
        i += 1;
        j -= 1;
    }) {
        const tmp = p[i];
        p[i] = p[j];
        p[j] = tmp;
    }
}

/// `insert` için: eleman ZATEN sona eklenmiştir (`append` büyütme yolunu paylaşır); son elemanı Python `list.insert(i, x)`
/// semantiğiyle `i` konumuna taşır (negatif `i` sondan sayılır, sınırlar `[0, eski_uzunluk]`e sıkıştırılır).
pub export fn nox_list_move_last(list: ?*anyopaque, idx: i64, esz_i: i64) void {
    const base: [*]u8 = @ptrCast(list orelse return);
    const esz: usize = @intCast(esz_i);
    const n = hdrLen(base);
    if (n < 2) return;
    const orig: i64 = @intCast(n - 1);
    var i: i64 = idx;
    if (i < 0) i += orig;
    i = std.math.clamp(i, 0, orig);
    const pos: usize = @intCast(i);
    if (pos == n - 1) return;
    var tmp: [8]u8 = undefined;
    const d = dat(base);
    @memcpy(tmp[0..esz], d[(n - 1) * esz ..][0..esz]);
    @memmove(d[(pos + 1) * esz ..][0 .. (n - 1 - pos) * esz], d[pos * esz ..][0 .. (n - 1 - pos) * esz]); // v2.2.156: tek memmove
    @memcpy(d[pos * esz ..][0..esz], tmp[0..esz]);
}

/// `idx`indeki elemanı kaldırır: sonrakileri bir aşağı kaydırır, uzunluğu bir azaltır. Elemanı serbest bırakmak (ya da
/// sonucu devralmak) çağıranın işidir; `idx` geçerli olmalıdır.
pub export fn nox_list_remove_at(list: ?*anyopaque, idx_i: i64, esz_i: i64) void {
    const base: [*]u8 = @ptrCast(list orelse return);
    const esz: usize = @intCast(esz_i);
    const n = hdrLen(base);
    const idx: usize = @intCast(idx_i);
    if (idx >= n) return;
    // v2.2.156: tek `memmove` (eskiden bayt bayt `copyForwards` döngüsü: `pop(0)` Python'dan ~11× yavaştı).
    if (idx + 1 < n) @memmove(dat(base)[idx * esz ..][0 .. (n - 1 - idx) * esz], dat(base)[(idx + 1) * esz ..][0 .. (n - 1 - idx) * esz]);
    setLen(base, n - 1);
}

/// Faz 9.0 F5: ilk `esz` baytlık yuvası `ptr`ye (kimlik) eşit elemanın indeksini döner, yoksa -1 (kullanıcı `__eq__`ı kilit dışında çalışırken canlı listede aynı elemanı bulmak için).
pub export fn nox_list_find_ptr(list: ?*anyopaque, ptr: i64, esz_i: i64) i64 {
    const base: [*]u8 = @ptrCast(list orelse return -1);
    const esz: usize = @intCast(esz_i);
    const n = hdrLen(base);
    var i: usize = 0;
    while (i < n) : (i += 1) {
        const slot: *align(1) const i64 = @ptrCast(dat(base) + i * esz);
        if (slot.* == ptr) return @intCast(i);
    }
    return -1;
}

/// Faz 9.0 F5: listenin TÜM elemanlarını (sahiplikleriyle, retain yok) yeni bir bloğa taşır ve listeyi boşaltır; çağıran kilidi bıraktıktan SONRA yeni bloğu serbest bırakarak
/// `__del__` gibi kullanıcı kodunu kilit DIŞINDA çalıştırır. Bellek yoksa null (liste değişmez).
pub export fn nox_list_take_all(rt: ?*anyopaque, list: ?*anyopaque, esz_i: i64) ?*anyopaque {
    const base: [*]u8 = @ptrCast(list orelse return null);
    const esz: usize = @intCast(esz_i);
    const n = hdrLen(base);
    const blk = arc.nox_list_new(rt, n, esz) orelse return null;
    const dst: [*]u8 = @ptrCast(blk);
    @memcpy(dat(dst)[0 .. n * esz], dat(base)[0 .. n * esz]);
    setLen(base, 0);
    return blk;
}

fn testFreeEsz(rt: ?*anyopaque, p: ?*anyopaque, esz: usize) void {
    _ = arc.nox_rc_predecrement(p.?);
    arc.nox_list_free_payload(rt, p, esz);
}

fn testFree(rt: ?*anyopaque, p: ?*anyopaque) void {
    testFreeEsz(rt, p, 8);
}

/// v1.154.0 (comprehension): boş liste (len = cap = 0).
pub export fn nox_list_empty(rt: ?*anyopaque) ?*anyopaque {
    const out = newList(rt, 0, 8);
    return @ptrCast(out);
}

/// v1.154.0 (comprehension): `value`nun düşük `esz` baytını listenin sonuna ekler; kapasite dolunca ikiye katlar (ilk büyüme 4). v2.2.43: başlık adresi
/// ARTIK değişmez (büyüme yalnızca `data` tamponunu yeniden boyutlandırır); işaretçi hâlâ döndürülür (çağıranlar uyumlu kalır). Bellek yoksa fail-stop (R1-P0.2).
pub export fn nox_list_push(rt: ?*anyopaque, list: ?*anyopaque, value: i64, esz_i: i64) ?*anyopaque {
    const base: [*]u8 = @ptrCast(list orelse return null);
    const esz: usize = @intCast(esz_i);
    const len = hdrLen(base);
    const cap = abi_layout.listCap(base);
    if (len == cap) _ = arc.nox_list_grow(rt, base, esz) orelse errors.nox_out_of_memory();
    const bytes: [8]u8 = @bitCast(value);
    @memcpy(dat(base)[len * esz ..][0..esz], bytes[0..esz]);
    setLen(base, len + 1);
    return @ptrCast(base);
}

/// v2.1.162 (comprehension ön-ayırma): `list`e en az `extra` eleman daha sığacak kapasiteyi bir kerede ayırır (`extra <= 0` ya da yeterli kapasite varsa liste
/// aynen döner). v2.2.43: başlık adresi değişmez; yalnızca eleman tamponu büyür.
pub export fn nox_list_reserve(rt: ?*anyopaque, list: ?*anyopaque, extra: i64, esz_i: i64) ?*anyopaque {
    const base: [*]u8 = @ptrCast(list orelse return null);
    if (extra <= 0) return @ptrCast(base);
    const esz: usize = @intCast(esz_i);
    const len = hdrLen(base);
    const cap = abi_layout.listCap(base);
    const need = len + @as(usize, @intCast(extra));
    if (need <= cap) return @ptrCast(base);
    _ = arc.nox_list_reserve_cap(rt, base, need, esz) orelse return @ptrCast(base);
    return @ptrCast(base);
}

test "nox_list_reserve: kapasite bir kerede ayrılır, elemanlar korunur, push yeniden ayırmaz" {
    const asap = @import("../alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    var l = nox_list_empty(rt) orelse return error.AllocFailed;
    l = nox_list_push(rt, l, 7, 8) orelse return error.AllocFailed;
    const r = nox_list_reserve(rt, l, 100, 8) orelse return error.AllocFailed;
    const base: [*]u8 = @ptrCast(r);
    try std.testing.expectEqual(@as(usize, 1), hdrLen(base));
    try std.testing.expect(abi_layout.listCap(base) >= 101);
    var cur = r;
    var i: i64 = 0;
    while (i < 100) : (i += 1) cur = nox_list_push(rt, cur, i, 8) orelse return error.AllocFailed;
    try std.testing.expectEqual(r, cur); // yeniden ayırma yok
    try std.testing.expectEqual(@as(usize, 101), hdrLen(@ptrCast(cur)));
    // yeterli kapasite / extra <= 0: aynı işaretçi
    try std.testing.expectEqual(cur, nox_list_reserve(rt, cur, 0, 8));
    try std.testing.expectEqual(cur, nox_list_reserve(rt, cur, -5, 8));
    testFree(rt, cur);
}

test "nox_list_ops: copy/concat/repeat/slice/reverse/move_last/remove_at (int elemanlar)" {
    const asap = @import("../alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    const l = newList(rt, 4, 8);
    defer testFree(rt, l);
    for (0..4) |i| @as(*align(1) i64, @ptrCast(dat(l) + i * 8)).* = @intCast(i + 1); // 1 2 3 4
    const rd = struct {
        fn at(p: ?*anyopaque, i: usize) i64 {
            const b: [*]const u8 = @ptrCast(p.?);
            return @as(*align(1) const i64, @ptrCast(dat(b) + i * 8)).*;
        }
        fn len(p: ?*anyopaque) usize {
            const b: [*]u8 = @ptrCast(p.?);
            return hdrLen(b);
        }
    };
    const c = nox_list_copy(rt, l, 8, 0);
    defer testFree(rt, c);
    try std.testing.expectEqual(@as(usize, 4), rd.len(c));
    try std.testing.expectEqual(@as(i64, 3), rd.at(c, 2));
    const cc = nox_list_concat(rt, l, c, 8, 0);
    defer testFree(rt, cc);
    try std.testing.expectEqual(@as(usize, 8), rd.len(cc));
    try std.testing.expectEqual(@as(i64, 1), rd.at(cc, 4));
    const rp = nox_list_repeat(rt, l, 3, 8, 0);
    defer testFree(rt, rp);
    try std.testing.expectEqual(@as(usize, 12), rd.len(rp));
    try std.testing.expectEqual(@as(i64, 2), rd.at(rp, 9));
    const z = nox_list_repeat(rt, l, 0, 8, 0);
    defer testFree(rt, z);
    try std.testing.expectEqual(@as(usize, 0), rd.len(z));
    const sl = nox_list_slice(rt, l, 1, 1, 3, 1, 1, 0, 8, 0); // [2,3]
    defer testFree(rt, sl);
    try std.testing.expectEqual(@as(usize, 2), rd.len(sl));
    try std.testing.expectEqual(@as(i64, 2), rd.at(sl, 0));
    const neg = nox_list_slice(rt, l, -2, 1, 0, 0, 1, 0, 8, 0); // [3,4]
    defer testFree(rt, neg);
    try std.testing.expectEqual(@as(usize, 2), rd.len(neg));
    try std.testing.expectEqual(@as(i64, 3), rd.at(neg, 0));
    const rev = nox_list_slice(rt, l, 0, 0, 0, 0, -1, 1, 8, 0); // [4,3,2,1]
    defer testFree(rt, rev);
    try std.testing.expectEqual(@as(usize, 4), rd.len(rev));
    try std.testing.expectEqual(@as(i64, 4), rd.at(rev, 0));
    try std.testing.expectEqual(@as(i64, 1), rd.at(rev, 3));
    const evens = nox_list_slice(rt, l, 0, 0, 0, 0, 2, 1, 8, 0); // [1,3]
    defer testFree(rt, evens);
    try std.testing.expectEqual(@as(usize, 2), rd.len(evens));
    try std.testing.expectEqual(@as(i64, 3), rd.at(evens, 1));
    const empty = nox_list_slice(rt, l, 3, 1, 1, 1, 1, 0, 8, 0);
    defer testFree(rt, empty);
    try std.testing.expectEqual(@as(usize, 0), rd.len(empty));
    nox_list_reverse(c, 8);
    try std.testing.expectEqual(@as(i64, 4), rd.at(c, 0));
    try std.testing.expectEqual(@as(i64, 1), rd.at(c, 3));
    nox_list_remove_at(c, 1, 8); // 4 2 1 (3 silindi)
    try std.testing.expectEqual(@as(usize, 3), rd.len(c));
    try std.testing.expectEqual(@as(i64, 2), rd.at(c, 1));
    // move_last: [1,2,3,4] + sona 99 eklenmiş gibi
    const m = newList(rt, 5, 8);
    defer testFree(rt, m);
    for (0..4) |i| @as(*align(1) i64, @ptrCast(dat(m) + i * 8)).* = @intCast(i + 1);
    @as(*align(1) i64, @ptrCast(dat(m) + 4 * 8)).* = 99;
    nox_list_move_last(m, 1, 8);
    try std.testing.expectEqual(@as(i64, 99), rd.at(m, 1));
    try std.testing.expectEqual(@as(i64, 2), rd.at(m, 2));
    try std.testing.expectEqual(@as(i64, 4), rd.at(m, 4));
}

test "v2.2.156: remove_at/move_last memmove — öndan/sondan, 1/4/8 bayt elemanlar sırayı korur" {
    const asap = @import("../alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    inline for (.{ u8, u32, u64 }) |T| {
        const esz = @sizeOf(T);
        const n = 37;
        const l = newList(rt, n, esz);
        defer testFreeEsz(rt, l, esz);
        const b: [*]u8 = @ptrCast(l);
        for (0..n) |i| @as(*align(1) T, @ptrCast(dat(b) + i * esz)).* = @intCast(i);
        nox_list_remove_at(l, 0, esz); // pop(0)
        nox_list_remove_at(l, n - 2, esz); // pop() (son)
        nox_list_remove_at(l, 10, esz); // ortadan (eski 11)
        try std.testing.expectEqual(@as(usize, n - 3), hdrLen(b));
        var want: T = 1;
        for (0..n - 3) |i| {
            if (want == 11) want += 1;
            try std.testing.expectEqual(want, @as(*align(1) const T, @ptrCast(dat(b) + i * esz)).*);
            want += 1;
        }
        nox_list_remove_at(l, @intCast(n), esz); // aralık dışı: değişmez
        try std.testing.expectEqual(@as(usize, n - 3), hdrLen(b));
        // move_last öne: son eleman (35) 0. konuma, geri kalanlar bir kayar
        nox_list_move_last(l, 0, esz);
        try std.testing.expectEqual(@as(T, 35), @as(*align(1) const T, @ptrCast(dat(b))).*);
        try std.testing.expectEqual(@as(T, 1), @as(*align(1) const T, @ptrCast(dat(b) + esz)).*);
        try std.testing.expectEqual(@as(T, 34), @as(*align(1) const T, @ptrCast(dat(b) + (n - 4) * esz)).*);
    }
}

test "v1.154.0: nox_list_empty/nox_list_push büyür, bayt genişlikleri doğru" {
    const asap = @import("../alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    var l = nox_list_empty(rt);
    var i: i64 = 0;
    while (i < 11) : (i += 1) l = nox_list_push(rt, l, i * 3, 8);
    const b: [*]u8 = @ptrCast(l.?);
    try std.testing.expectEqual(@as(usize, 11), hdrLen(b));
    try std.testing.expectEqual(@as(i64, 30), @as(*align(1) i64, @ptrCast(dat(b) + 10 * 8)).*);
    testFree(rt, l);
    var bl = nox_list_empty(rt);
    var k: i64 = 0;
    while (k < 6) : (k += 1) bl = nox_list_push(rt, bl, if (@mod(k, 2) == 0) 1 else 0, 1);
    const bb: [*]u8 = @ptrCast(bl.?);
    try std.testing.expectEqual(@as(usize, 6), hdrLen(bb));
    try std.testing.expectEqual(@as(u8, 1), dat(bb)[4]);
    try std.testing.expectEqual(@as(u8, 0), dat(bb)[5]);
    testFreeEsz(rt, bl, 1);
}
