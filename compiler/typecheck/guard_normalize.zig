//! v1.156.0 (roadmap 1.12): koruma (guard) tarzı Optional daraltma — `if x is None: return` SONRASINDA `x` None-dışıdır.
//!
//! Genel bir akış analizi yerine, mevcut (kanıtlanmış) `if/else` daraltma mekanizmasına İNDİRGENİR: bir `if` deyiminin koşulu bir
//! `ident == None` yaprağı içeriyorsa (yalnızca `or` zincirleri üzerinden), `then` gövdesi HER ZAMAN çıkıyorsa (`return`/`raise`/
//! `break`/`continue`), `elif`/`else` yoksa, bloğun KALAN deyimleri `else` gövdesine taşınır (orijinal konumları `pass` olur). Anlamca
//! özdeştir (then her zaman çıkar), ama `else` dalında `x`in daraltılması checker ve codegen'de HAZIR çalışır. Nox'ta blok kapsamı
//! olmadığından (yerel değişkenler fonksiyon boyunca görünür) değişken görünürlüğü etkilenmez. Yalnızca FONKSİYON/METOD gövdelerinde
//! uygulanır (modül üst düzeyindeki `var_decl`ların global terfisi bozulmasın).

const std = @import("std");
const ast = @import("../parser/ast.zig");

pub fn run(a: std.mem.Allocator, body: []ast.Stmt) std.mem.Allocator.Error!void {
    for (body) |*stmt| switch (stmt.kind) {
        .func_def => |fd| try normalizeBlock(a, fd.body),
        .class_def => |cd| for (cd.methods) |m| try normalizeBlock(a, m.body),
        else => {},
    };
}

fn hasNoneCheckLeaf(cond: ast.Expr) bool {
    return switch (cond) {
        .binary => |b| switch (b.op) {
            .eq => ((b.left.* == .identifier or b.left.* == .attribute) and b.right.* == .none_lit) or ((b.right.* == .identifier or b.right.* == .attribute) and b.left.* == .none_lit), // D1.6: özellik yolları da (`if n.l is None: return`)
            .or_ => hasNoneCheckLeaf(b.left.*) or hasNoneCheckLeaf(b.right.*),
            else => false,
        },
        else => false,
    };
}

fn alwaysExits(stmts: []const ast.Stmt) bool {
    if (stmts.len == 0) return false;
    return switch (stmts[stmts.len - 1].kind) {
        .return_stmt, .raise_stmt, .break_stmt, .continue_stmt => true,
        .if_stmt => |f| blk: {
            if (f.else_body == null) break :blk false;
            if (!alwaysExits(f.then_body)) break :blk false;
            for (f.elif_clauses) |ec| if (!alwaysExits(ec.body)) break :blk false;
            break :blk alwaysExits(f.else_body.?);
        },
        else => false,
    };
}

fn normalizeBlock(a: std.mem.Allocator, stmts: []ast.Stmt) std.mem.Allocator.Error!void {
    var i: usize = 0;
    while (i < stmts.len) : (i += 1) {
        const stmt = &stmts[i];
        if (stmt.kind == .if_stmt) {
            const f = &stmt.kind.if_stmt;
            if (f.else_body == null and f.elif_clauses.len == 0 and i + 1 < stmts.len and hasNoneCheckLeaf(f.cond) and alwaysExits(f.then_body)) {
                const rest = try a.alloc(ast.Stmt, stmts.len - i - 1);
                @memcpy(rest, stmts[i + 1 ..]);
                f.else_body = rest;
                // Koruma deyimi bloğun SON konumuna taşınır (öncekiler `pass`): son deyimin `if/else` olması "tüm yollarda return" analizini korur.
                const guard = stmt.*;
                for (stmts[i .. stmts.len - 1]) |*r| r.kind = .pass_stmt;
                stmts[stmts.len - 1] = guard;
                // `f` (stmts[i]'yi gösteriyordu) artık `pass_stmt` ile ÜZERİNE YAZILDI — Debug'da yük 0xAA ile doldurulur (Linux CI'da
                // çöktü). `guard` kopyasından (artık bloğun son konumunda aynı `then_body` dilimini taşıyan) okunur.
                try normalizeBlock(a, guard.kind.if_stmt.then_body);
                try normalizeBlock(a, rest);
                return;
            }
        }
        try normalizeChildren(a, stmt);
    }
}

fn normalizeChildren(a: std.mem.Allocator, stmt: *ast.Stmt) std.mem.Allocator.Error!void {
    switch (stmt.kind) {
        .if_stmt => |*f| {
            try normalizeBlock(a, f.then_body);
            for (f.elif_clauses) |*ec| try normalizeBlock(a, ec.body);
            if (f.else_body) |eb| try normalizeBlock(a, eb);
        },
        .while_stmt => |*w| try normalizeBlock(a, w.body),
        .for_stmt => |*f| try normalizeBlock(a, f.body),
        .try_stmt => |*t| {
            try normalizeBlock(a, t.try_body);
            for (t.except_clauses) |ec| try normalizeBlock(a, ec.body);
            if (t.finally_body) |fb| try normalizeBlock(a, fb);
        },
        .with_stmt => |*w| try normalizeBlock(a, w.body),
        .lowlevel_stmt => |ll| try normalizeBlock(a, ll.body),
        .func_def => |fd| try normalizeBlock(a, fd.body),
        else => {},
    }
}

// ---- v2.2.117 (Pulse NOX-TYPE-002, kullanıcı kararı 2026-11-29): modül üst düzeyinde koruma sonrası daraltma ----
//
// Üst düzeyde kalan deyimleri `else` gövdesine taşımak global terfisini bozacağından (yukarıdaki not), modül düzeyi için BLOK değil AKIŞ daraltması
// yapılır: `if x is None [or ...]: <her zaman çıkar>` deyiminden SONRAKİ tüm üst düzey deyimlerde `x` None-dışıdır — YALNIZCA `x` "fiilen sabit" ise:
//   * modül üst düzeyinde `x: T | None = ...` olarak (koruma deyiminden önce) bildirilmiştir,
//   * bildirimi DIŞINDA programın hiçbir yerinde (üst düzey, iç bloklar, tüm işlev/metot gövdeleri) ona yazılmaz (atama, yeniden bildirim, `for`/
//     `with`/`except` bağlaması, `del`), ve hiçbir nitelikli atama (`m.x = ...`) son segmentiyle onu hedefleyebilecek biçimde değildir.
// Böylece hiçbir işlev çağrısı, görev ya da sonradan çağrılan lambda değeri `None` yapamaz (statik ve sağlam; çalışma anında `None` açma yok).
// Karar tamamen sözdizimseldir: checker, iki backend'in codegen'i ve Nox denetleyicisi AYNI kümeyi hesaplar. Anahtar: koruma `if`inin
// `then_body.ptr`si (deyim değer olarak kopyalansa da — codegen'in gevşek deyim listesi — aynı kalır).

pub const TopGuards = std.AutoHashMapUnmanaged(usize, []const []const u8);

pub fn guardKey(f: ast.IfStmt) usize {
    return @intFromPtr(f.then_body.ptr);
}

const NameSet = std.StringHashMapUnmanaged(void);

/// Saf ad zinciri (`a.b.c`) ise segmentleri `_` ile birleştirir (`a_b_c`: modül değişkeninin birleşik modüldeki adı); değilse null.
fn dottedUnderscore(a: std.mem.Allocator, e: ast.Expr) std.mem.Allocator.Error!?[]const u8 {
    return switch (e) {
        .identifier => |n| n,
        .attribute => |at| blk: {
            const base = (try dottedUnderscore(a, at.obj.*)) orelse break :blk null;
            break :blk try std.fmt.allocPrint(a, "{s}_{s}", .{ base, at.attr });
        },
        else => null,
    };
}

fn addExprTargets(a: std.mem.Allocator, e: ast.Expr, names: *NameSet, attrs: *NameSet) std.mem.Allocator.Error!void {
    switch (e) {
        .identifier => |n| try names.put(a, n, {}),
        // Nitelikli yazım (`m.x = ...`) yalnızca hedef saf bir ad zinciriyse modül değişkeni olabilir; `a_b_x` biçiminde kaydedilir.
        .attribute => if (try dottedUnderscore(a, e)) |d| try attrs.put(a, d, {}),
        .tuple_lit, .list_lit => |items| for (items) |it| try addExprTargets(a, it, names, attrs),
        else => {},
    }
}

/// Bir işlev gövdesinde YEREL olarak bağlanan adlar (parametreler ve `bindings`e eklenir): `var_decl`, `for`/`with`/`except` bağlamaları (iç bloklar dahil,
/// iç `def`ler hariç — onların kendi kapsamı vardır).
fn collectLocalBindings(a: std.mem.Allocator, stmts: []const ast.Stmt, out: *NameSet) std.mem.Allocator.Error!void {
    for (stmts) |st| switch (st.kind) {
        .var_decl => |v| try out.put(a, v.name, {}),
        .for_stmt => |f| {
            try out.put(a, f.var_name, {});
            try collectLocalBindings(a, f.body, out);
        },
        .while_stmt => |w| try collectLocalBindings(a, w.body, out),
        .if_stmt => |f| {
            try collectLocalBindings(a, f.then_body, out);
            for (f.elif_clauses) |ec| try collectLocalBindings(a, ec.body, out);
            if (f.else_body) |eb| try collectLocalBindings(a, eb, out);
        },
        .try_stmt => |t| {
            try collectLocalBindings(a, t.try_body, out);
            for (t.except_clauses) |ec| {
                if (ec.bind_name) |n| try out.put(a, n, {});
                try collectLocalBindings(a, ec.body, out);
            }
            if (t.finally_body) |fb| try collectLocalBindings(a, fb, out);
        },
        .with_stmt => |w| {
            if (w.binding) |n| try out.put(a, n, {});
            try collectLocalBindings(a, w.body, out);
        },
        .lowlevel_stmt => |ll| try collectLocalBindings(a, ll.body, out),
        .func_def => |fd| try out.put(a, fd.name, {}),
        else => {},
    };
}

/// İşlevin (ve iç `def`lerinin) MODÜL değişkenlerine yazdığı adlar: atama/`del` hedefi olup işlevde yerel bağlanmamış ad ya da `global` bildirilmiş ad.
/// Nitelikli hedeflerin (`m.x = ...`) son segmenti `attrs`a eklenir.
fn collectFuncGlobalWrites(a: std.mem.Allocator, fd: ast.FuncDef, names: *NameSet, attrs: *NameSet) std.mem.Allocator.Error!void {
    var local: NameSet = .empty;
    for (fd.params) |p| try local.put(a, p.name, {});
    try collectLocalBindings(a, fd.body, &local);
    for (fd.globals) |g| _ = local.remove(g);
    var writes: NameSet = .empty;
    try collectBodyWrites(a, fd.body, &writes, attrs, names);
    var it = writes.keyIterator();
    while (it.next()) |k| if (!local.contains(k.*)) try names.put(a, k.*, {});
}

/// Gövdedeki atama/`del` hedefleri (iç bloklar dahil); iç `def`/sınıf yöntemleri kendi kapsamlarıyla `collectFuncGlobalWrites` üzerinden `globals`a yazar.
fn collectBodyWrites(a: std.mem.Allocator, stmts: []const ast.Stmt, writes: *NameSet, attrs: *NameSet, globals: *NameSet) std.mem.Allocator.Error!void {
    for (stmts) |st| switch (st.kind) {
        .assign => |asg| try addExprTargets(a, asg.target, writes, attrs),
        .del_stmt => |e| try addExprTargets(a, e, writes, attrs),
        .for_stmt => |f| try collectBodyWrites(a, f.body, writes, attrs, globals),
        .while_stmt => |w| try collectBodyWrites(a, w.body, writes, attrs, globals),
        .if_stmt => |f| {
            try collectBodyWrites(a, f.then_body, writes, attrs, globals);
            for (f.elif_clauses) |ec| try collectBodyWrites(a, ec.body, writes, attrs, globals);
            if (f.else_body) |eb| try collectBodyWrites(a, eb, writes, attrs, globals);
        },
        .try_stmt => |t| {
            try collectBodyWrites(a, t.try_body, writes, attrs, globals);
            for (t.except_clauses) |ec| try collectBodyWrites(a, ec.body, writes, attrs, globals);
            if (t.finally_body) |fb| try collectBodyWrites(a, fb, writes, attrs, globals);
        },
        .with_stmt => |w| try collectBodyWrites(a, w.body, writes, attrs, globals),
        .lowlevel_stmt => |ll| try collectBodyWrites(a, ll.body, writes, attrs, globals),
        .func_def => |inner| try collectFuncGlobalWrites(a, inner, globals, attrs),
        .class_def => |cd| for (cd.methods) |m| try collectFuncGlobalWrites(a, m, globals, attrs),
        else => {},
    };
}

/// Üst düzey (iç bloklar dahil, işlevler hariç) yazımlar: `skip` (bildirim) dışındaki atama/yeniden bildirim/bağlama/`del`; üst düzey `var_decl` sayıları.
fn collectTopWrites(a: std.mem.Allocator, stmts: []const ast.Stmt, skip: ?*const ast.Stmt, names: *NameSet, attrs: *NameSet) std.mem.Allocator.Error!void {
    for (stmts) |*st| {
        if (skip != null and st == skip.?) continue;
        switch (st.kind) {
            .var_decl => |v| if (v.class_attr == null) try names.put(a, v.name, {}),
            .assign => |asg| try addExprTargets(a, asg.target, names, attrs),
            .del_stmt => |e| try addExprTargets(a, e, names, attrs),
            .for_stmt => |f| {
                try names.put(a, f.var_name, {});
                try collectTopWrites(a, f.body, skip, names, attrs);
            },
            .while_stmt => |w| try collectTopWrites(a, w.body, skip, names, attrs),
            .if_stmt => |f| {
                try collectTopWrites(a, f.then_body, skip, names, attrs);
                for (f.elif_clauses) |ec| try collectTopWrites(a, ec.body, skip, names, attrs);
                if (f.else_body) |eb| try collectTopWrites(a, eb, skip, names, attrs);
            },
            .try_stmt => |t| {
                try collectTopWrites(a, t.try_body, skip, names, attrs);
                for (t.except_clauses) |ec| {
                    if (ec.bind_name) |n| try names.put(a, n, {});
                    try collectTopWrites(a, ec.body, skip, names, attrs);
                }
                if (t.finally_body) |fb| try collectTopWrites(a, fb, skip, names, attrs);
            },
            .with_stmt => |w| {
                if (w.binding) |n| try names.put(a, n, {});
                try collectTopWrites(a, w.body, skip, names, attrs);
            },
            .lowlevel_stmt => |ll| try collectTopWrites(a, ll.body, skip, names, attrs),
            .func_def => |fd| try collectFuncGlobalWrites(a, fd, names, attrs),
            .class_def => |cd| for (cd.methods) |m| try collectFuncGlobalWrites(a, m, names, attrs),
            else => {},
        }
    }
}

fn collectNoneLeaves(cond: ast.Expr, out: *std.ArrayListUnmanaged([]const u8), a: std.mem.Allocator) std.mem.Allocator.Error!void {
    switch (cond) {
        .binary => |b| switch (b.op) {
            .eq => {
                if (b.left.* == .identifier and b.right.* == .none_lit) try out.append(a, b.left.identifier);
                if (b.right.* == .identifier and b.left.* == .none_lit) try out.append(a, b.right.identifier);
            },
            .or_ => {
                try collectNoneLeaves(b.left.*, out, a);
                try collectNoneLeaves(b.right.*, out, a);
            },
            else => {},
        },
        else => {},
    }
}

/// Modül gövdesindeki üst düzey koruma `if`lerinin (anahtar `guardKey`) sonrasında daraltılan değişken adları.
pub fn topLevelGuards(a: std.mem.Allocator, body: []const ast.Stmt) std.mem.Allocator.Error!TopGuards {
    var result: TopGuards = .empty;
    // Bildirim konumu: üst düzey `x: T | None = ...` (sınıf sabiti değil).
    var decl_at: std.StringHashMapUnmanaged(usize) = .empty;
    var any_guard = false;
    for (body, 0..) |st, i| switch (st.kind) {
        .var_decl => |v| if (v.class_attr == null and v.type_expr == .optional and !decl_at.contains(v.name)) try decl_at.put(a, v.name, i),
        .if_stmt => |f| if (f.else_body == null and f.elif_clauses.len == 0 and hasNoneCheckLeaf(f.cond) and alwaysExits(f.then_body)) {
            any_guard = true;
        },
        else => {},
    };
    if (!any_guard or decl_at.count() == 0) return result;
    var aliases: std.StringHashMapUnmanaged([]const u8) = .empty;
    for (body) |st| if (st.kind == .import_stmt) if (st.kind.import_stmt.alias) |al| {
        var buf: std.ArrayListUnmanaged(u8) = .empty;
        for (st.kind.import_stmt.segments, 0..) |sg, si| {
            if (si > 0) try buf.append(a, '_');
            try buf.appendSlice(a, sg);
        }
        try aliases.put(a, al, buf.items);
    };
    for (body, 0..) |st, i| {
        const f = switch (st.kind) {
            .if_stmt => |x| x,
            else => continue,
        };
        if (!(f.else_body == null and f.elif_clauses.len == 0 and hasNoneCheckLeaf(f.cond) and alwaysExits(f.then_body))) continue;
        var leaves: std.ArrayListUnmanaged([]const u8) = .empty;
        try collectNoneLeaves(f.cond, &leaves, a);
        var keep: std.ArrayListUnmanaged([]const u8) = .empty;
        for (leaves.items) |n| {
            const at = decl_at.get(n) orelse continue;
            if (at >= i) continue;
            var names: NameSet = .empty;
            var attrs: NameSet = .empty;
            try collectTopWrites(a, body, &body[at], &names, &attrs);
            if (names.contains(n) or try attrWritesName(a, &attrs, &aliases, n)) continue;
            var dup = false;
            for (keep.items) |k| if (std.mem.eql(u8, k, n)) {
                dup = true;
            };
            if (!dup and keep.items.len < 8) try keep.append(a, n);
        }
        if (keep.items.len > 0) try result.put(a, guardKey(f), try keep.toOwnedSlice(a));
    }
    return result;
}

/// Başka modülden nitelikli yazım (`m.x = ...`): birleşik modülde ad `m_x`dir. `aliases`: üst düzey `import a.b as m` takma adları (`m` → `a_b`).
fn attrWritesName(a: std.mem.Allocator, attrs: *const NameSet, aliases: *const std.StringHashMapUnmanaged([]const u8), name: []const u8) std.mem.Allocator.Error!bool {
    var it = attrs.keyIterator();
    while (it.next()) |k| {
        if (std.mem.eql(u8, k.*, name)) return true;
        const us = std.mem.indexOfScalar(u8, k.*, '_') orelse continue;
        if (aliases.get(k.*[0..us])) |full| {
            if (std.mem.eql(u8, try std.fmt.allocPrint(a, "{s}{s}", .{ full, k.*[us..] }), name)) return true;
        }
    }
    return false;
}

test "topLevelGuards: yazanı olmayan Optional modül değişkeni koruma sonrası daraltılır" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const lexer = @import("../lexer/lexer.zig");
    const parser = @import("../parser/parser.zig");
    const src =
        \\v: int | None = 3
        \\w: int | None = 4
        \\def f() -> None:
        \\    w = None
        \\if v is None or w is None:
        \\    raise ValueError("x")
        \\print(v)
        \\
    ;
    const m = try parser.parseModule(a, try lexer.tokenize(a, src));
    const g = try topLevelGuards(a, m.body);
    try std.testing.expectEqual(@as(u32, 1), g.count());
    var it = g.valueIterator();
    const names = it.next().?.*;
    try std.testing.expectEqual(@as(usize, 1), names.len);
    try std.testing.expectEqualStrings("v", names[0]);
}
