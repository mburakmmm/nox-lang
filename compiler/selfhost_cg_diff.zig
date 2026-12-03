//! noxc-nightly Aşama 4 (dilim 4.0): `cg-diff` IR karşılaştırma çekirdeği — Zig codegen IR'ı ↔ Nox codegen (`selfhost/codegen.nox`) IR'ı.
//! YALNIZCA `build_options.nightly` altında derlenir; normal `noxc` bu dosyadan habersizdir.
//!
//! İki karşılaştırma kipi (K3/K7, project/selfhost-asama4-plani-2026-11-29.md):
//!   * modül: iki IR metni BAYT-BAYT aynı olmalı (üretimde kullanılabilirlik ölçütü);
//!   * işlev düzeyi (`--per-fn`): Nox'un ürettiği her işlev Zig'deki aynı adlı işlevle karşılaştırılır. Modül geneli sayaçla adlandırılan sabit dize
//!     sembolleri (`$strN`/`$fmt_litN`, LLVM'de `@…`) işlev gövdelerinde TANIMLARININ içeriğine çözülerek normalleştirilir (numara, öncesinde üretilen
//!     başka işlevlerin dizelerine bağlıdır; içerik değil). Sabit biçim başlığı ve LLVM `declare` satırları ayrıca karşılaştırılır.

const std = @import("std");

pub const Parsed = struct {
    /// Modül başındaki sabit blok (`target triple`, `dbgfile`, `$fmt_*` biçim dizeleri, LLVM `@nox_ascii_chars`).
    header: []const u8 = "",
    /// İşlev adı (sigilsiz) -> başlık satırından kapanış `}` satırına kadar tam metin (ekleme sırası korunur).
    funcs: std.StringArrayHashMapUnmanaged([]const u8) = .empty,
    /// Veri sembolü (sigilsiz) -> ` = ` sonrası tanım metni.
    data: std.StringHashMapUnmanaged([]const u8) = .empty,
    /// LLVM `declare` satırları: ad -> tam satır.
    decls: std.StringArrayHashMapUnmanaged([]const u8) = .empty,
};

fn isHeaderLine(line: []const u8) bool {
    if (std.mem.startsWith(u8, line, "target triple") or std.mem.startsWith(u8, line, "dbgfile ")) return true;
    if (std.mem.startsWith(u8, line, "@nox_ascii_chars = ")) return true;
    if (std.mem.startsWith(u8, line, "data $fmt_")) return !std.mem.startsWith(u8, line, "data $fmt_lit");
    if (std.mem.startsWith(u8, line, "@fmt_")) return !std.mem.startsWith(u8, line, "@fmt_lit");
    return false;
}

/// `export function w $main(` / `function $f(` (QBE) ya da `define i32 @main(` (LLVM) satırından sigilsiz işlev adı.
fn funcName(line: []const u8) ?[]const u8 {
    const qbe = std.mem.startsWith(u8, line, "export function ") or std.mem.startsWith(u8, line, "function ");
    const llvm = std.mem.startsWith(u8, line, "define ");
    if (!qbe and !llvm) return null;
    const sigil: u8 = if (qbe) '$' else '@';
    const s = std.mem.indexOfScalar(u8, line, sigil) orelse return null;
    const e = std.mem.indexOfScalarPos(u8, line, s, '(') orelse return null;
    return line[s + 1 .. e];
}

/// `data $sym = …` (QBE) ya da `@sym = …` (LLVM, işlev dışı) satırından (ad, tanım).
fn dataDef(line: []const u8) ?struct { []const u8, []const u8 } {
    var rest: []const u8 = undefined;
    if (std.mem.startsWith(u8, line, "data $")) {
        rest = line["data $".len..];
    } else if (line.len > 1 and line[0] == '@') {
        rest = line[1..];
    } else return null;
    const eq = std.mem.indexOf(u8, rest, " = ") orelse return null;
    return .{ rest[0..eq], rest[eq + 3 ..] };
}

fn declName(line: []const u8) ?[]const u8 {
    if (!std.mem.startsWith(u8, line, "declare ")) return null;
    const s = std.mem.indexOfScalar(u8, line, '@') orelse return null;
    const e = std.mem.indexOfScalarPos(u8, line, s, '(') orelse return null;
    return line[s + 1 .. e];
}

/// `ir`i satır yapısına ayırır. Dönen dilimler `ir`e işaret eder (kopya yok).
pub fn parse(a: std.mem.Allocator, ir: []const u8) !Parsed {
    var p: Parsed = .{};
    var pos: usize = 0;
    var header_end: usize = 0;
    var in_header = true;
    var fn_start: ?usize = null;
    var fn_name: []const u8 = "";
    while (pos < ir.len) {
        const nl = std.mem.indexOfScalarPos(u8, ir, pos, '\n') orelse ir.len;
        const line = ir[pos..nl];
        const next = if (nl < ir.len) nl + 1 else nl;
        defer pos = next;
        if (fn_start) |fs| {
            if (std.mem.eql(u8, line, "}")) {
                try p.funcs.put(a, fn_name, ir[fs..next]);
                fn_start = null;
            }
            continue;
        }
        if (in_header) {
            if (isHeaderLine(line)) {
                header_end = next;
                continue;
            }
            in_header = false;
        }
        if (funcName(line)) |name| {
            fn_start = pos;
            fn_name = name;
        } else if (declName(line)) |name| {
            try p.decls.put(a, name, line);
        } else if (dataDef(line)) |d| {
            try p.data.put(a, d[0], d[1]);
        }
    }
    p.header = ir[0..header_end];
    return p;
}

fn isIdentByte(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_' or c == '.';
}

/// `$strN`/`@strN`/`$fmt_litN`/`@fmt_litN` başvurularını `data`daki tanımlarıyla değiştirir (`«tanım»`); tanımı olmayan sembol olduğu gibi kalır.
pub fn normalize(a: std.mem.Allocator, text: []const u8, data: *const std.StringHashMapUnmanaged([]const u8)) ![]const u8 {
    var out: std.ArrayListUnmanaged(u8) = .empty;
    var i: usize = 0;
    while (i < text.len) {
        const c = text[i];
        if ((c == '$' or c == '@') and (i == 0 or !isIdentByte(text[i - 1]))) {
            const body = text[i + 1 ..];
            const prefix_len: usize = if (std.mem.startsWith(u8, body, "fmt_lit")) "fmt_lit".len else if (std.mem.startsWith(u8, body, "str")) "str".len else 0;
            if (prefix_len > 0) {
                var j = prefix_len;
                while (j < body.len and std.ascii.isDigit(body[j])) j += 1;
                if (j > prefix_len and (j == body.len or !isIdentByte(body[j]))) {
                    if (data.get(body[0..j])) |def| {
                        try out.append(a, c);
                        try out.appendSlice(a, "«");
                        try out.appendSlice(a, def);
                        try out.appendSlice(a, "»");
                        i += 1 + j;
                        continue;
                    }
                }
            }
        }
        try out.append(a, c);
        i += 1;
    }
    return out.items;
}

pub const FnStats = struct {
    /// Zig IR'ındaki işlev sayısı.
    zig_fns: usize = 0,
    /// Nox'un ürettiği işlev sayısı.
    nox_fns: usize = 0,
    matched: usize = 0,
    diff: usize = 0,
    /// Nox'un ürettiği ama Zig'de olmayan işlev.
    extra: usize = 0,
    header_ok: bool = true,
    decl_diff: usize = 0,
    /// 4.2: Nox'un ürettiği adlandırılmış `data` tanımları (vtable, sınıf adı; `$strN`/`$fmt_litN` hariç — onlar başvuru normalleştirmesiyle karşılaştırılır).
    data_diff: usize = 0,
    /// İlk fark: işlev adı (ya da "<header>"/"<declare NAME>"), satır numarası (işlev içi, 1 tabanlı) ve iki satır.
    first: ?Mismatch = null,
};

pub const Mismatch = struct { what: []const u8, line: usize, zig: []const u8, nox: []const u8 };

fn firstLineDiff(what: []const u8, z: []const u8, n: []const u8) Mismatch {
    var zi = std.mem.splitScalar(u8, z, '\n');
    var ni = std.mem.splitScalar(u8, n, '\n');
    var li: usize = 1;
    while (true) : (li += 1) {
        const zl = zi.next();
        const nl = ni.next();
        if (zl == null and nl == null) break;
        if (zl == null or nl == null or !std.mem.eql(u8, zl.?, nl.?)) {
            return .{ .what = what, .line = li, .zig = zl orelse "<EOF>", .nox = nl orelse "<EOF>" };
        }
    }
    return .{ .what = what, .line = 0, .zig = "", .nox = "" };
}

/// İşlev düzeyi karşılaştırma (K7).
pub fn compareFns(a: std.mem.Allocator, zig_ir: []const u8, nox_ir: []const u8) !FnStats {
    const z = try parse(a, zig_ir);
    const n = try parse(a, nox_ir);
    var st: FnStats = .{ .zig_fns = z.funcs.count(), .nox_fns = n.funcs.count() };
    if (!std.mem.eql(u8, z.header, n.header)) {
        st.header_ok = false;
        st.first = firstLineDiff("<header>", z.header, n.header);
    }
    var it = n.funcs.iterator();
    while (it.next()) |e| {
        const zt = z.funcs.get(e.key_ptr.*) orelse {
            st.extra += 1;
            if (st.first == null) st.first = .{ .what = e.key_ptr.*, .line = 0, .zig = "<yok>", .nox = "<üretildi>" };
            continue;
        };
        const zn = try normalize(a, zt, &z.data);
        const nn = try normalize(a, e.value_ptr.*, &n.data);
        if (std.mem.eql(u8, zn, nn)) {
            st.matched += 1;
        } else {
            st.diff += 1;
            if (st.first == null) st.first = firstLineDiff(e.key_ptr.*, zn, nn);
        }
    }
    var dit = n.decls.iterator();
    while (dit.next()) |e| {
        const zl = z.decls.get(e.key_ptr.*) orelse "<yok>";
        if (!std.mem.eql(u8, zl, e.value_ptr.*)) {
            st.decl_diff += 1;
            if (st.first == null) st.first = .{ .what = try std.fmt.allocPrint(a, "<declare {s}>", .{e.key_ptr.*}), .line = 1, .zig = zl, .nox = e.value_ptr.* };
        }
    }
    var ddit = n.data.iterator();
    while (ddit.next()) |e| {
        if (isNumberedLiteral(e.key_ptr.*)) continue;
        const zd = z.data.get(e.key_ptr.*) orelse "<yok>";
        // Selfhost tur H: adlandırılmış tablolardaki (`$__nox_decorators` vb.) `$strN+16` başvuruları da işlev gövdeleri gibi içerikle
        // normalleştirilir (numara, Nox'un üretmediği önceki işlevlerin değişmezlerine göre kayabilir).
        const zdn = try normalize(a, zd, &z.data);
        const ndn = try normalize(a, e.value_ptr.*, &n.data);
        if (!std.mem.eql(u8, zdn, ndn)) {
            st.data_diff += 1;
            if (st.first == null) st.first = .{ .what = try std.fmt.allocPrint(a, "<data {s}>", .{e.key_ptr.*}), .line = 1, .zig = zd, .nox = e.value_ptr.* };
        }
    }
    return st;
}

/// `--expect` kalıbı: tam ad, `*sonek` ya da `önek*`.
pub fn patternMatches(pat: []const u8, name: []const u8) bool {
    if (pat.len > 0 and pat[0] == '*') return std.mem.endsWith(u8, name, pat[1..]);
    if (pat.len > 0 and pat[pat.len - 1] == '*') return std.mem.startsWith(u8, name, pat[0 .. pat.len - 1]);
    return std.mem.eql(u8, pat, name);
}

/// Zig IR'ında bir `--expect` kalıbına uyan işlev ya da adlandırılmış `data` olup Nox'un ÜRETMEDİĞİ öğeler (4.2 kapısı: "bu dilim şu öğelerin
/// HEPSİNİ üretir" iddiası). İlk eksik ad `first`e yazılır.
pub fn countMissing(a: std.mem.Allocator, zig_ir: []const u8, nox_ir: []const u8, patterns: []const []const u8, first: *?[]const u8) !usize {
    return countMissingAll(a, zig_ir, nox_ir, patterns, first, null);
}

/// `countMissing`; `all` verilirse eksik her işlev adı (veri tanımları hariç) eklenir (`cg-diff --list-all`).
pub fn countMissingAll(a: std.mem.Allocator, zig_ir: []const u8, nox_ir: []const u8, patterns: []const []const u8, first: *?[]const u8, all: ?*std.ArrayListUnmanaged([]const u8)) !usize {
    if (patterns.len == 0) return 0;
    const z = try parse(a, zig_ir);
    const n = try parse(a, nox_ir);
    var missing: usize = 0;
    var it = z.funcs.iterator();
    while (it.next()) |e| {
        for (patterns) |p| if (patternMatches(p, e.key_ptr.*)) {
            if (!n.funcs.contains(e.key_ptr.*)) {
                missing += 1;
                if (first.* == null) first.* = e.key_ptr.*;
                if (all) |l| try l.append(a, e.key_ptr.*);
            }
            break;
        };
    }
    var dit = z.data.iterator();
    while (dit.next()) |e| {
        if (isNumberedLiteral(e.key_ptr.*)) continue;
        for (patterns) |p| if (patternMatches(p, e.key_ptr.*)) {
            if (!n.data.contains(e.key_ptr.*)) {
                missing += 1;
                if (first.* == null) first.* = e.key_ptr.*;
            }
            break;
        };
    }
    return missing;
}

/// `strN` / `fmt_litN`: numaraları modül geneli olan değişmez havuzu sembolleri (işlev düzeyinde içerikle normalleştirilir, adla karşılaştırılmaz).
fn isNumberedLiteral(name: []const u8) bool {
    const p: usize = if (std.mem.startsWith(u8, name, "fmt_lit")) "fmt_lit".len else if (std.mem.startsWith(u8, name, "str")) "str".len else return false;
    if (name.len == p) return false;
    for (name[p..]) |c| if (!std.ascii.isDigit(c)) return false;
    return true;
}

/// Modül kipi: ilk farklı satır (`null` = bayt-bayt aynı).
pub fn compareModule(zig_ir: []const u8, nox_ir: []const u8) ?Mismatch {
    if (std.mem.eql(u8, zig_ir, nox_ir)) return null;
    return firstLineDiff("<module>", zig_ir, nox_ir);
}

/// Kip 1 why satırları -> (etiket, sayı) histogramı (`--why`).
pub fn addWhy(a: std.mem.Allocator, hist: *std.StringArrayHashMapUnmanaged(usize), lines: []const u8) !void {
    var it = std.mem.splitScalar(u8, lines, '\n');
    while (it.next()) |l| {
        if (l.len == 0) continue;
        const key = try a.dupe(u8, l);
        const gop = try hist.getOrPut(a, key);
        if (!gop.found_existing) gop.value_ptr.* = 0;
        gop.value_ptr.* += 1;
    }
}

/// `noxc-nightly cg-diff selftest`: ayrıştırma/normalleştirme sözleşmesi (nightly dosyaları `zig build test` köklerinde değil; bu yüzden ikili içinden koşar).
pub fn selftest(a: std.mem.Allocator) !void {
    const zig_ir =
        \\data $fmt_int = { b "%lld\n", b 0 }
        \\export function $A_release(l %rt, l %p) {
        \\@start
        \\    %t0 =l add $str0, 16
        \\    ret
        \\}
        \\export function w $main(w %argc, l %argv) {
        \\@start
        \\    %t0 =l add $str1, 16
        \\    call $printf(l $fmt_lit0)
        \\    ret 0
        \\}
        \\data $str0 = { l 1, l 2, b "A", b 0 }
        \\data $str1 = { l 1, l 2, b "hi", b 0 }
        \\data $fmt_lit0 = { b "None", b 0 }
        \\
    ;
    const nox_ir =
        \\data $fmt_int = { b "%lld\n", b 0 }
        \\export function w $main(w %argc, l %argv) {
        \\@start
        \\    %t0 =l add $str0, 16
        \\    call $printf(l $fmt_lit0)
        \\    ret 0
        \\}
        \\data $str0 = { l 1, l 2, b "hi", b 0 }
        \\data $fmt_lit0 = { b "None", b 0 }
        \\
    ;
    const st = try compareFns(a, zig_ir, nox_ir);
    if (st.zig_fns != 2 or st.nox_fns != 1 or st.matched != 1 or st.diff != 0 or !st.header_ok) return error.SelftestFailed;
    // Farklı içerikli dize: normalleştirme farkı GİZLEMEMELİ.
    const bad = try std.mem.replaceOwned(u8, a, nox_ir, "b \"hi\"", "b \"ho\"");
    const st2 = try compareFns(a, zig_ir, bad);
    if (st2.diff != 1 or st2.first == null or st2.first.?.line != 3) return error.SelftestFailed;
    // `$str10` `$str1` öneki gibi eşleşmemeli; tanımsız sembol olduğu gibi kalır.
    var data: std.StringHashMapUnmanaged([]const u8) = .empty;
    try data.put(a, "str1", "X");
    const n1 = try normalize(a, "l $str10, l $str1, l $str1x, l @str1)", &data);
    if (!std.mem.eql(u8, n1, "l $str10, l $«X», l $str1x, l @«X»)")) return error.SelftestFailed;
    // LLVM başlığı ve declare karşılaştırması.
    const zl =
        \\@fmt_int = private unnamed_addr global [6 x i8] c"%lld\0A\00"
        \\@nox_ascii_chars = external global [3072 x i8]
        \\define i32 @main(i32 %argc, i64 %argv) nounwind {
        \\start:
        \\    ret i32 0
        \\}
        \\declare void @printf(i64) nounwind
        \\
    ;
    const st3 = try compareFns(a, zl, zl);
    if (st3.matched != 1 or !st3.header_ok or st3.decl_diff != 0) return error.SelftestFailed;
    const zl2 = try std.mem.replaceOwned(u8, a, zl, "@printf(i64)", "@printf(i64, ...)");
    const st4 = try compareFns(a, zl, zl2);
    if (st4.decl_diff != 1) return error.SelftestFailed;
    if (compareModule(zig_ir, zig_ir) != null or compareModule(zig_ir, nox_ir) == null) return error.SelftestFailed;
}

// ---- `cg-diff seam` (4.1): dikiş farksal iş yükü — `selfhost/codegen.nox.in` `nox_cg_seam` ile AYNI üreteç (aynı LCG, aynı seçim sırası) ----

const codegen = @import("codegen_qbe/codegen.zig");
const qtypes = @import("codegen_qbe/types.zig");
const qbe_emit = @import("codegen_qbe/qbe_emit.zig");
const QT = qtypes.QbeType;

const Sg = struct {
    x: i64,
    fn pick(self: *Sg, n: usize) usize {
        self.x = (self.x *% 1103515245 +% 12345) & 2147483647;
        return @intCast(@mod(self.x >> 8, @as(i64, @intCast(n))));
    }
};

const SG_QT = [_]QT{ .w, .l, .d };
const SG_VAL = [_][]const u8{ "%a0", "%a1", "%a2", "7", "-3", "0", "$sym", "d_1.5", "d_2" };
const SG_ADDR = [_][]const u8{ "%p0", "%p1", "$g0" };
const SG_OP1 = [_][]const u8{ "copy", "neg", "extuw", "extsw", "extub", "extsb", "extuh", "extsh", "sltof", "ultof", "uwtof", "dtosi", "cast", "bogus" };
const SG_ARITH = [_][]const u8{ "add", "sub", "mul", "div", "rem", "udiv", "urem", "or", "and", "xor", "shl", "sar", "shr", "bogus" };
const CMP_MN = [_][]const u8{ "ceqd", "cned", "cltd", "cled", "cgtd", "cged", "ceqw", "cnew", "ceql", "cnel", "csltl", "cslel", "csgtl", "csgel", "csltw", "cslew", "csgtw", "csgew", "cultw", "culew", "cugtw", "cugew", "cultl", "culel", "cugtl", "cugel" };
const SG_DST = [_][]const u8{ "%a0", "%a1", "%a2", "%r" };
const SG_LBL = [_][]const u8{ "@L0", "@L1", "@L2", "@L3" };
const SG_FN = [_][]const u8{ "$f0", "$printf", "$nox_x" };
const SG_RET = [_]?QT{ null, .w, .l, .d };

const SeamCtx = struct {
    g: Sg,
    allocs: std.ArrayListUnmanaged([]const u8) = .empty,
    mark: ?usize = null,
    a: std.mem.Allocator,

    fn val(self: *SeamCtx) []const u8 {
        const i = self.g.pick(SG_VAL.len + self.allocs.items.len);
        return if (i < SG_VAL.len) SG_VAL[i] else self.allocs.items[i - SG_VAL.len];
    }
    fn addr(self: *SeamCtx) []const u8 {
        const i = self.g.pick(SG_ADDR.len + self.allocs.items.len);
        return if (i < SG_ADDR.len) SG_ADDR[i] else self.allocs.items[i - SG_ADDR.len];
    }
    fn mn2(self: *SeamCtx) []const u8 {
        const i = self.g.pick(CMP_MN.len + SG_ARITH.len);
        return if (i < CMP_MN.len) CMP_MN[i] else SG_ARITH[i - CMP_MN.len];
    }
    fn args(self: *SeamCtx, out: *std.ArrayListUnmanaged(qbe_emit.QbeArg)) !void {
        const n = self.g.pick(3);
        for (0..n) |_| {
            const q = SG_QT[self.g.pick(3)];
            const v = self.val();
            try out.append(self.a, .{ .ty = q, .text = v });
        }
    }
};

fn seamOp(gen: *codegen.Codegen, c: *SeamCtx) !void {
    const g = &c.g;
    const k = g.pick(43);
    switch (k) {
        0 => {
            const d = SG_DST[g.pick(4)];
            const q = SG_QT[g.pick(3)];
            const m = SG_OP1[g.pick(SG_OP1.len)];
            const av = c.val();
            try gen.qbeOp1(d, q, m, av);
        },
        1, 2 => {
            const d = SG_DST[g.pick(4)];
            const q = SG_QT[g.pick(3)];
            const m = c.mn2();
            const av = c.val();
            if (k == 1) {
                const bv = c.val();
                try gen.qbeOp2(d, q, m, av, bv);
            } else {
                const imm: i64 = @as(i64, @intCast(g.pick(100))) - 50;
                try gen.qbeOp2Imm(d, q, m, av, imm);
            }
        },
        3, 18, 20 => {
            const d = SG_DST[g.pick(4)];
            const dq = SG_QT[g.pick(3)];
            const mq = SG_QT[g.pick(3)];
            const ad = c.addr();
            switch (k) {
                3 => try gen.qbeLoad(d, dq, mq, ad),
                18 => try gen.qbeLoadUnaligned(d, dq, mq, ad),
                else => try gen.qbeLoadVolatile(d, dq, mq, ad),
            }
        },
        4, 8 => {
            const d = SG_DST[g.pick(4)];
            const ad = c.addr();
            if (k == 4) try gen.qbeLoadL(d, ad) else try gen.qbeLoadAtomicL(d, ad);
        },
        5, 19, 21 => {
            const q = SG_QT[g.pick(3)];
            const v = c.val();
            const ad = c.addr();
            switch (k) {
                5 => try gen.qbeStore(q, v, ad),
                19 => try gen.qbeStoreUnaligned(q, v, ad),
                else => try gen.qbeStoreVolatile(q, v, ad),
            }
        },
        6, 9, 16, 17, 26, 27 => {
            const v = c.val();
            const ad = c.addr();
            switch (k) {
                6 => try gen.qbeStoreL(v, ad),
                9 => try gen.qbeStoreAtomicL(v, ad),
                16 => try gen.qbeStoreB(v, ad),
                17 => try gen.qbeStoreH(v, ad),
                26 => try gen.qbeStoreBVolatile(v, ad),
                else => try gen.qbeStoreHVolatile(v, ad),
            }
        },
        7 => {
            const imm: i64 = @as(i64, @intCast(g.pick(100))) - 50;
            const ad = c.addr();
            try gen.qbeStoreImmL(imm, ad);
        },
        10, 11 => {
            const ad = c.addr();
            const imm: i64 = @intCast(g.pick(8) + 1);
            if (k == 10) _ = try gen.qbeAtomicAdd(ad, imm) else _ = try gen.qbeAtomicSub(ad, imm);
        },
        12, 13, 14, 15, 22, 23, 24, 25 => {
            const d = SG_DST[g.pick(4)];
            const ad = c.addr();
            switch (k) {
                12 => try gen.qbeLoadUB(d, ad),
                13 => try gen.qbeLoadSB(d, ad),
                14 => try gen.qbeLoadUH(d, ad),
                15 => try gen.qbeLoadSH(d, ad),
                22 => try gen.qbeLoadUBVolatile(d, ad),
                23 => try gen.qbeLoadSBVolatile(d, ad),
                24 => try gen.qbeLoadUHVolatile(d, ad),
                else => try gen.qbeLoadSHVolatile(d, ad),
            }
        },
        28 => try gen.qbeMemoryFence(),
        29 => try gen.qbeCompilerFence(),
        30 => {
            const nm = try std.fmt.allocPrint(c.a, "%s{d}", .{c.allocs.items.len});
            const sz: qbe_emit.QbeAllocSize = if (g.pick(2) == 1) .eight else .four;
            const n: usize = (g.pick(4) + 1) * 8;
            try gen.qbeAlloc(nm, sz, n);
            try c.allocs.append(c.a, nm);
        },
        31 => {
            const d = SG_DST[g.pick(4)];
            const q = SG_QT[g.pick(3)];
            const l1 = SG_LBL[g.pick(4)];
            const v1 = c.val();
            const l2 = SG_LBL[g.pick(4)];
            const v2 = c.val();
            try gen.qbePhi(d, q, l1, v1, l2, v2);
        },
        32, 33, 34 => {
            const cv = c.val();
            const t = SG_LBL[g.pick(4)];
            const f = SG_LBL[g.pick(4)];
            switch (k) {
                32 => try gen.qbeJnz(cv, t, f),
                33 => try gen.qbeJnzCold(cv, t, f),
                else => try gen.qbeJnzL(cv, t, f),
            }
        },
        35 => try gen.qbeJmp(SG_LBL[g.pick(4)]),
        36 => try gen.qbeLabel(SG_LBL[g.pick(4)]),
        37, 38 => {
            const has = g.pick(2);
            const dq = SG_QT[g.pick(3)];
            const fname = SG_FN[g.pick(3)];
            var qs: std.ArrayListUnmanaged(qbe_emit.QbeArg) = .empty;
            try c.args(&qs);
            const dst: ?qbe_emit.QbeCallDst = if (has == 1) .{ .name = "%c", .ty = dq } else null;
            if (k == 37) {
                try gen.qbeCall(dst, fname, qs.items);
            } else {
                var vs: std.ArrayListUnmanaged(qbe_emit.QbeArg) = .empty;
                try c.args(&vs);
                try gen.qbeCallVariadic(dst, fname, qs.items, vs.items);
            }
        },
        39 => {
            const hv = g.pick(2);
            const v = c.val();
            try gen.qbeRet(if (hv == 1) v else null);
        },
        40 => c.mark = gen.beginCold(),
        41 => if (c.mark) |m| {
            try gen.stashCold(m);
            c.mark = null;
        },
        else => gen.setMemTag(@enumFromInt(g.pick(4))),
    }
}

/// Zig dikişi üzerinde `nox_cg_seam` ile aynı iş yükü; çıktı = `gen.out` + (LLVM) biriken `declare` satırları.
pub fn seamZig(a: std.mem.Allocator, backend: codegen.Backend, seed: i64, ops: usize, mn_qbe: bool) ![]const u8 {
    var gen: codegen.Codegen = .{ .diag_sink = .{}, .allocator = a, .out = .init(a), .closure_infos = .empty, .defer_synthetic_names = .empty, .from_imports = .empty, .module_aliases = .empty, .backend = backend, .profile = .hosted, .resolved_bases = .empty, .library_mode = false, .lib_split = false, .host_abi = null, .llvm_triple = "" };
    gen.mn_qbe = mn_qbe;
    var c: SeamCtx = .{ .g = .{ .x = seed & 2147483647 }, .a = a };
    const nf = ops / 20 + 1;
    for (0..nf) |f| {
        gen.temp_counter = 0;
        gen.label_counter = 0;
        const rq = SG_RET[c.g.pick(4)];
        try gen.qbeFuncHeaderStart(rq, try std.fmt.allocPrint(a, "$fn{d}", .{f}));
        const np = c.g.pick(3);
        for (0..np) |p| {
            const pq = SG_QT[c.g.pick(3)];
            try gen.qbeFuncParam(pq, try std.fmt.allocPrint(a, "%p{d}", .{p}), p == 0);
        }
        try gen.qbeFuncHeaderEnd();
        c.allocs = .empty;
        c.mark = null;
        for (0..20) |_| {
            seamOp(&gen, &c) catch |e| switch (e) {
                error.Unsupported => try gen.out.writer.writeAll("<UNSUP>\n"),
                else => return e,
            };
        }
        gen.setMemTag(.none);
        try gen.qbeFuncEnd();
    }
    for (gen.llvm_pending_declares.items) |d| try gen.out.writer.writeAll(d.line);
    return gen.out.written();
}
