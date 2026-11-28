//! noxc-nightly Aşama 3.14: `ast_flat.zig` (`Enc`) düz-dizi AST kodlamasının birebir yansıma-tabanlı çözücüsü (`Dec`).
//! Nox tip denetleyicisinin (`selfhost/typecheck.nox`) ürettiği düz-dizi çıkışını (`N`, `L`, `sb`, `sp`) yeniden Zig `ast.Module`'e,
//! örnekleme `ast.FuncDef`/`ast.ClassDef` düğümlerine ve `expr_spans`/`defer_synthetic_names` adres haritalarına çözer.

const std = @import("std");
const ast = @import("ast.zig");
const ast_flat = @import("ast_flat.zig");
const span_mod = @import("../span.zig");

pub const Dec = struct {
    a: std.mem.Allocator,
    n: []const i64,
    l: []const i64,
    sb: []const u8,
    src: []const u8,
    sp_map: std.AutoHashMapUnmanaged(i64, i64) = .empty,
    expr_spans: *std.AutoHashMapUnmanaged(usize, span_mod.Span),
    defer_node_map: *const std.AutoHashMapUnmanaged(i64, []const u8),
    defer_out: *std.AutoHashMapUnmanaged(usize, []const u8),
    depth: usize = 0,

    pub fn init(
        a: std.mem.Allocator,
        n: []const i64,
        l: []const i64,
        sb: []const u8,
        sp: []const i64,
        src: []const u8,
        expr_spans: *std.AutoHashMapUnmanaged(usize, span_mod.Span),
        defer_node_map: *const std.AutoHashMapUnmanaged(i64, []const u8),
        defer_out: *std.AutoHashMapUnmanaged(usize, []const u8),
    ) !Dec {
        var sp_map: std.AutoHashMapUnmanaged(i64, i64) = .empty;
        var i: usize = 0;
        while (i + 1 < sp.len) : (i += 2) {
            try sp_map.put(a, sp[i], sp[i + 1]);
        }
        return .{
            .a = a,
            .n = n,
            .l = l,
            .sb = sb,
            .src = src,
            .sp_map = sp_map,
            .expr_spans = expr_spans,
            .defer_node_map = defer_node_map,
            .defer_out = defer_out,
        };
    }

    fn isNodeType(comptime T: type) bool {
        return switch (@typeInfo(T)) {
            .@"struct", .@"union" => true,
            .pointer => |p| p.size == .one and isNodeType(p.child),
            else => false,
        };
    }

    fn isMap(comptime T: type) bool {
        return @typeInfo(T) == .@"struct" and std.mem.indexOf(u8, @typeName(T), "HashMap") != null;
    }

    fn readStr(self: *const Dec, x: i64, y: i64) ![]const u8 {
        if (y <= 0) return "";
        const len: usize = @intCast(y);
        if (x >= 0) {
            const start: usize = @intCast(x);
            const end: usize = @intCast(y);
            if (end > self.src.len or end < start) return error.InvalidFlatAst;
            return self.src[start..end];
        } else {
            const off: usize = @intCast(-x - 1);
            if (off + len > self.sb.len) return error.InvalidFlatAst;
            return self.sb[off .. off + len];
        }
    }

    fn recordExprMeta(self: *Dec, id: i64, ptr_addr: usize) !void {
        if (self.sp_map.get(id)) |sid| {
            const s = try self.readNode(span_mod.Span, sid);
            try self.expr_spans.put(self.a, ptr_addr, s);
        }
        if (self.defer_node_map.get(id)) |name| {
            try self.defer_out.put(self.a, ptr_addr, name);
        }
    }

    fn readComps(self: *Dec, comptime T: type, slice: []const i64, cur: *usize) anyerror!T {
        switch (@typeInfo(T)) {
            .bool => {
                if (cur.* >= slice.len) return error.InvalidFlatAst;
                const v = slice[cur.*] != 0;
                cur.* += 1;
                return v;
            },
            .int => {
                if (cur.* >= slice.len) return error.InvalidFlatAst;
                const raw = slice[cur.*];
                cur.* += 1;
                if (@typeInfo(T).int.signedness == .unsigned and raw < 0) return 0;
                return @intCast(raw);
            },
            .float => {
                if (cur.* >= slice.len) return error.InvalidFlatAst;
                const f: f64 = @bitCast(slice[cur.*]);
                cur.* += 1;
                return @floatCast(f);
            },
            .@"enum" => {
                if (cur.* >= slice.len) return error.InvalidFlatAst;
                const v: T = @enumFromInt(slice[cur.*]);
                cur.* += 1;
                return v;
            },
            .@"struct", .@"union" => {
                if (cur.* >= slice.len) return error.InvalidFlatAst;
                const id = slice[cur.*];
                cur.* += 1;
                return try self.readNode(T, id);
            },
            .optional => |o| {
                const Inner = o.child;
                if (comptime isNodeType(Inner)) {
                    if (cur.* >= slice.len) return error.InvalidFlatAst;
                    if (slice[cur.*] < 0) {
                        cur.* += 1;
                        return null;
                    }
                    return try self.readComps(Inner, slice, cur);
                } else switch (@typeInfo(Inner)) {
                    .pointer => |p| {
                        if (p.size == .slice) {
                            if (cur.* + 1 >= slice.len) return error.InvalidFlatAst;
                            if (slice[cur.*] == ast_flat.NONE) {
                                cur.* += 2;
                                return null;
                            }
                            return try self.readComps(Inner, slice, cur);
                        } else @compileError("ast_unflat: desteklenmeyen opt(ptr) " ++ @typeName(T));
                    },
                    else => @compileError("ast_unflat: desteklenmeyen opt " ++ @typeName(T)),
                }
            },
            .pointer => |p| switch (p.size) {
                .one => {
                    if (cur.* >= slice.len) return error.InvalidFlatAst;
                    const id_or_val = slice[cur.*];
                    const ptr = try self.a.create(p.child);
                    ptr.* = try self.readComps(p.child, slice, cur);
                    if (p.child == ast.Expr) {
                        try self.recordExprMeta(id_or_val, @intFromPtr(ptr));
                    }
                    return ptr;
                },
                .slice => {
                    if (cur.* + 1 >= slice.len) return error.InvalidFlatAst;
                    if (p.child == u8) {
                        const x = slice[cur.*];
                        const y = slice[cur.* + 1];
                        cur.* += 2;
                        return try self.readStr(x, y);
                    } else {
                        const start_i = slice[cur.*];
                        const len_i = slice[cur.* + 1];
                        cur.* += 2;
                        if (len_i <= 0) return &.{};
                        const start: usize = @intCast(start_i);
                        const len: usize = @intCast(len_i);
                        const items = try self.a.alloc(p.child, len);
                        var lc: usize = start;
                        for (items) |*item| {
                            const item_id = if (lc < self.l.len) self.l[lc] else -1;
                            item.* = try self.readComps(p.child, self.l, &lc);
                            if (p.child == ast.Expr) {
                                try self.recordExprMeta(item_id, @intFromPtr(item));
                            }
                        }
                        return items;
                    }
                },
                else => @compileError("ast_unflat: desteklenmeyen işaretçi " ++ @typeName(T)),
            },
            else => @compileError("ast_unflat: desteklenmeyen tür " ++ @typeName(T)),
        }
    }

    pub fn readNode(self: *Dec, comptime T: type, id: i64) anyerror!T {
        if (T == span_mod.Span and id < 0) return .{};
        if (id < 0 or @as(usize, @intCast(id)) >= self.n.len) return error.InvalidFlatAst;
        if (self.depth > 512) {
            std.debug.print("ast_unflat cycle: type={s} id={d}\n", .{ @typeName(T), id });
            return error.InvalidFlatAst;
        }
        self.depth += 1;
        defer self.depth -= 1;
        var cur: usize = @intCast(id);
        switch (@typeInfo(T)) {
            .@"struct" => |s| {
                var out: T = undefined;
                inline for (s.fields) |f| {
                    if (comptime isMap(f.type)) {
                        @field(out, f.name) = .{};
                    } else {
                        @field(out, f.name) = try self.readComps(f.type, self.n, &cur);
                    }
                }
                return out;
            },
            .@"union" => {
                if (cur >= self.n.len) return error.InvalidFlatAst;
                const tag_val = self.n[cur];
                cur += 1;
                const Tag = std.meta.Tag(T);
                const tag: Tag = @enumFromInt(tag_val);
                inline for (std.meta.fields(T)) |f| {
                    if (tag == @field(Tag, f.name)) {
                        if (f.type == void) {
                            return @unionInit(T, f.name, {});
                        } else {
                            const payload = try self.readComps(f.type, self.n, &cur);
                            return @unionInit(T, f.name, payload);
                        }
                    }
                }
                return error.InvalidFlatAst;
            },
            else => @compileError("ast_unflat.readNode: " ++ @typeName(T)),
        }
    }

    pub fn decodeFuncDef(self: *Dec, id: i64) !ast.FuncDef {
        return try self.readNode(ast.FuncDef, id);
    }

    pub fn decodeClassDef(self: *Dec, id: i64) !ast.ClassDef {
        return try self.readNode(ast.ClassDef, id);
    }
};

pub fn decodeModule(
    a: std.mem.Allocator,
    n: []const i64,
    l: []const i64,
    sb: []const u8,
    sp: []const i64,
    src: []const u8,
    body_start: i64,
    body_len: i64,
    exp_start: i64,
    exp_len: i64,
    expr_spans_out: *std.AutoHashMapUnmanaged(usize, span_mod.Span),
    defer_node_map: *const std.AutoHashMapUnmanaged(i64, []const u8),
    defer_out: *std.AutoHashMapUnmanaged(usize, []const u8),
) !struct { module: ast.Module, dec: Dec } {
    var dec = try Dec.init(a, n, l, sb, sp, src, expr_spans_out, defer_node_map, defer_out);
    var body_hdr = [_]i64{ body_start, body_len };
    var bc: usize = 0;
    const body = try dec.readComps([]ast.Stmt, &body_hdr, &bc);
    var exp_hdr = [_]i64{ exp_start, exp_len };
    var ec: usize = 0;
    const exports = try dec.readComps([]const ast.ModuleExports, &exp_hdr, &ec);
    return .{
        .module = .{
            .body = body,
            .expr_spans = expr_spans_out.*,
            .exports = exports,
        },
        .dec = dec,
    };
}

test "ast_flat <-> ast_unflat roundtrip" {
    const lexer = @import("../lexer/lexer.zig");
    const parser_mod = @import("parser.zig");
    const ast_dump = @import("ast_dump.zig");

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const src =
        \\class Box[T]:
        \\    v: T
        \\    def __init__(self, v: T) -> None:
        \\        self.v = v
        \\def add(x: int, y: int = 2) -> int:
        \\    b: Box[int] = Box[int](x)
        \\    if x > 0:
        \\        return b.v + y
        \\    return 0
        \\print(add(3))
        \\
    ;
    const toks = try lexer.tokenize(a, src);
    const mod = try parser_mod.parseModule(a, toks);
    const flat = try ast_flat.encodeModule(a, mod, src);
    var expr_spans: std.AutoHashMapUnmanaged(usize, span_mod.Span) = .empty;
    var defer_in: std.AutoHashMapUnmanaged(i64, []const u8) = .empty;
    var defer_out: std.AutoHashMapUnmanaged(usize, []const u8) = .empty;
    const dec_res = try decodeModule(a, flat.n.items, flat.l.items, flat.sb.items, flat.sp.items, src, flat.body_start, flat.body_len, flat.exp_start, flat.exp_len, &expr_spans, &defer_in, &defer_out);

    var w1: std.Io.Writer.Allocating = .init(a);
    try ast_dump.dumpModule(&w1.writer, mod);
    var w2: std.Io.Writer.Allocating = .init(a);
    try ast_dump.dumpModule(&w2.writer, dec_res.module);
    try std.testing.expectEqualStrings(w1.written(), w2.written());
}
