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
    return st;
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
