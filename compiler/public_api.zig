//! UR-016.3–16.5 (NoxPy, v2.2.116): `--export-public` / `--export-modules` / `--export-select` / `--strict-export` / `--specialize`.
//!
//! Kaynak dosyalar DEĞİŞTİRİLMEZ. Strateji `host_adapt.zig` ile aynıdır (C ABI ve `include/nox_host.h` v3 değişmez):
//!   * Giriş modülündeki seçili public (`_` ile başlamayan) `def`/`class` düğümlerine ayrıştırmadan SONRA sentetik `@export` dekoratörü eklenir
//!     (`applyMarks`; sınıflar `@export("instance_locked")`, UR-016.5). Böylece UR-008/009/011 sentezi ve C sarmalayıcıları aynen çalışır.
//!   * Başka modüllerin işlevleri (`--export-modules m1,m2`) için giriş modülünün SONUNA ileten sarmalayıcılar sentezlenir:
//!     `@export def nox_hcls_<m>_<f>(...) -> R: return m.f(...)` (C sembolü `nox_host_export_<leaf>_<m>_<f>`, önek `host_adapt.class_wrapper_prefix`).
//!   * `--specialize "f[int]=f_i64"`: `@export def nox_hcls_f_i64(...) -> R: return f[int](...)`; `--specialize "Box[float]=FloatBox"`:
//!     `@export("instance_locked") class FloatBox(Box[float])` + `__init__`/yöntem iletenleri (`super()`).
//! Host ABI'yi geçemeyen semboller varsayılanda atlanır ve `Skip` olarak raporlanır; `--strict-export` seçilmiş bir sembolün atlanmasını hata yapar.

const std = @import("std");
const ast = @import("parser/ast.zig");
const lexer = @import("lexer/lexer.zig");
const parser = @import("parser/parser.zig");
const host_adapt = @import("host_adapt.zig");

pub const Specialization = struct {
    /// `mod.f[int]` içinde `mod` (giriş modülü için null).
    module: ?[]const u8,
    base: []const u8,
    args: []const ast.TypeExpr,
    /// Köşeli parantez içindeki metin (`int, str`), çağrıda olduğu gibi kullanılır.
    args_text: []const u8,
    name: []const u8,
};

pub const Spec = struct {
    public: bool = false,
    modules: []const []const u8 = &.{},
    select: []const []const u8 = &.{},
    strict: bool = false,
    specs: []const Specialization = &.{},

    pub fn active(self: Spec) bool {
        return self.public or self.modules.len > 0 or self.select.len > 0 or self.specs.len > 0;
    }
};

pub const Status = enum { exportable, needs_specialization, unsupported };

pub const Compat = struct {
    status: Status = .exportable,
    reason: ?[]const u8 = null,
    detail: ?[]const u8 = null,

    pub fn statusName(self: Compat) []const u8 {
        return @tagName(self.status);
    }
};

fn bad(status: Status, reason: []const u8, detail: ?[]const u8) Compat {
    return .{ .status = status, .reason = reason, .detail = detail };
}

pub const Skip = struct {
    module: []const u8,
    name: []const u8,
    kind: []const u8,
    compat: Compat,
};

pub const Plan = struct {
    /// Giriş modülünde `@export` eklenecek üst-düzey adlar (değer: sınıf mı).
    marks: std.StringHashMapUnmanaged(bool) = .empty,
    /// Giriş kaynağının SONUNA eklenecek Nox metni (boş: yok).
    text: []const u8 = "",
    skipped: []const Skip = &.{},
};

/// Bir modülün ayrıştırılmış (çekilmemiş) kaynak ağacı ve noktalı adı (`errors`, `sub.deep`).
pub const ModuleSrc = struct {
    dotted: []const u8,
    module: ast.Module,
};

pub const ParseError = error{ InvalidSpecialization, InvalidType, OutOfMemory };

/// Tip metnini (`list[int]`, `float | None`) Nox ayrıştırıcısıyla `TypeExpr`e çevirir.
pub fn parseTypeText(a: std.mem.Allocator, text: []const u8) ParseError!ast.TypeExpr {
    const src = try std.fmt.allocPrint(a, "def __nox_t(x: {s}) -> None:\n    pass\n", .{text});
    const toks = lexer.tokenize(a, src) catch return error.InvalidType;
    const m = parser.parseModule(a, toks) catch return error.InvalidType;
    if (m.body.len != 1 or m.body[0].kind != .func_def) return error.InvalidType;
    const fd = m.body[0].kind.func_def;
    if (fd.params.len != 1) return error.InvalidType;
    return fd.params[0].type_expr;
}

/// `Series[float]=FloatSeries`, `mod.sum_slice[int]=sum_i64`.
pub fn parseSpecialization(a: std.mem.Allocator, s: []const u8) ParseError!Specialization {
    const eq = std.mem.lastIndexOfScalar(u8, s, '=') orelse return error.InvalidSpecialization;
    const target = std.mem.trim(u8, s[0..eq], " ");
    const name = std.mem.trim(u8, s[eq + 1 ..], " ");
    if (name.len == 0 or !isIdent(name)) return error.InvalidSpecialization;
    const lb = std.mem.indexOfScalar(u8, target, '[') orelse return error.InvalidSpecialization;
    if (target.len < lb + 2 or target[target.len - 1] != ']') return error.InvalidSpecialization;
    const path = target[0..lb];
    const inner = target[lb + 1 .. target.len - 1];
    var args: std.ArrayListUnmanaged(ast.TypeExpr) = .empty;
    var depth: usize = 0;
    var start: usize = 0;
    for (inner, 0..) |c, i| {
        switch (c) {
            '[' => depth += 1,
            ']' => depth -|= 1,
            ',' => if (depth == 0) {
                try args.append(a, try parseTypeText(a, std.mem.trim(u8, inner[start..i], " ")));
                start = i + 1;
            },
            else => {},
        }
    }
    try args.append(a, try parseTypeText(a, std.mem.trim(u8, inner[start..], " ")));
    const dot = std.mem.lastIndexOfScalar(u8, path, '.');
    return .{
        .module = if (dot) |d| path[0..d] else null,
        .base = if (dot) |d| path[d + 1 ..] else path,
        .args = try args.toOwnedSlice(a),
        .args_text = inner,
        .name = name,
    };
}

fn isIdent(s: []const u8) bool {
    if (s.len == 0 or std.ascii.isDigit(s[0])) return false;
    for (s) |c| if (!(std.ascii.isAlphanumeric(c) or c == '_')) return false;
    return true;
}

/// Public ad: `_` ile başlamaz, derleyicinin sentez önekleri (`nox_host_*`, `nox_hcls_*`, `nox_hv_*`) değildir.
pub fn isPublicName(n: []const u8) bool {
    return !(std.mem.startsWith(u8, n, "_") or std.mem.startsWith(u8, n, "nox_host_") or std.mem.startsWith(u8, n, "nox_hcls_") or std.mem.startsWith(u8, n, "nox_hv_"));
}

fn hasDecorator(decs: []const ast.Decorator, name: []const u8) bool {
    for (decs) |d| if (std.mem.eql(u8, d.name, name)) return true;
    return false;
}

pub const Aliases = std.StringHashMapUnmanaged(ast.TypeExpr);

pub fn collectAliases(a: std.mem.Allocator, module: ast.Module) !Aliases {
    var al: Aliases = .empty;
    for (module.body) |st| if (st.kind == .type_alias) try al.put(a, st.kind.type_alias.name, st.kind.type_alias.target);
    return al;
}

/// `type Ad = Hedef` takma adlarını (iç içe dahil) açar; `subst` jenerik tip parametrelerini somut tiplerle değiştirir.
fn resolveTe(a: std.mem.Allocator, te: ast.TypeExpr, al: *const Aliases, subst: ?*const Aliases, depth: usize) std.mem.Allocator.Error!ast.TypeExpr {
    if (depth > 32) return te;
    switch (te) {
        .simple => |n| {
            if (subst) |sb| if (sb.get(n)) |t| return t;
            if (al.get(n)) |t| return resolveTe(a, t, al, subst, depth + 1);
            return te;
        },
        .optional => |inner| {
            const p = try a.create(ast.TypeExpr);
            p.* = try resolveTe(a, inner.*, al, subst, depth + 1);
            return .{ .optional = p };
        },
        .generic => |g| {
            const args = try a.alloc(ast.TypeExpr, g.args.len);
            for (g.args, 0..) |x, i| args[i] = try resolveTe(a, x, al, subst, depth + 1);
            return .{ .generic = .{ .name = g.name, .args = args } };
        },
        else => return te,
    }
}

fn isLiteralDefault(e: ast.Expr) bool {
    return switch (e) {
        .int_lit, .float_lit, .bool_lit, .string_lit, .bytes_lit, .none_lit => true,
        .unary => |u| u.operand.* == .int_lit or u.operand.* == .float_lit,
        else => false,
    };
}

/// İşlevin host ABI uyumluluğu (UR-016.2 `compatibility`/`reason_code`). `cls`: tutamaç olarak geçebilecek sınıflar.
pub fn funcCompat(a: std.mem.Allocator, fd: ast.FuncDef, al: *const Aliases, subst: ?*const Aliases, cls: *const host_adapt.ClassSet, skip_self: bool) !Compat {
    if (fd.type_params.len > 0 and subst == null) return bad(.needs_specialization, "GENERIC_REQUIRES_SPECIALIZATION", null);
    const params = if (skip_self and fd.params.len > 0) fd.params[1..] else fd.params;
    for (params) |p| {
        if (p.variadic or p.var_kw) return bad(.unsupported, "VARARGS_UNSUPPORTED", p.name);
        if (p.default) |d| if (!isLiteralDefault(d)) return bad(.unsupported, "NON_LITERAL_DEFAULT", p.name);
        const t = try resolveTe(a, p.type_expr, al, subst, 0);
        if (!host_adapt.crossable(t, cls, false)) return bad(.unsupported, "UNSUPPORTED_PARAM_TYPE", p.name);
    }
    const rt = try resolveTe(a, fd.return_type, al, subst, 0);
    if (!host_adapt.crossable(rt, cls, true)) return bad(.unsupported, "UNSUPPORTED_RETURN_TYPE", null);
    return .{};
}

/// Sınıfın host ABI uyumluluğu: UR-009 planı (`host_adapt.planClasses`) + dışa açılan her yöntemin imzası.
pub fn classCompat(a: std.mem.Allocator, module: ast.Module, cd: ast.ClassDef, al: *const Aliases, cls: *const host_adapt.ClassSet) !Compat {
    if (cd.type_params.len > 0) return bad(.needs_specialization, "GENERIC_REQUIRES_SPECIALIZATION", null);
    if (cd.enum_variants.len > 0) return bad(.unsupported, "ENUM_UNSUPPORTED", null);
    if (hasDecorator(cd.decorators, "dataclass") or hasDecorator(cd.decorators, "derive")) return bad(.unsupported, "DATACLASS_UNSUPPORTED", null);
    if (host_adapt.isExceptionClass(module, cd)) return .{};
    // Plan yalnızca bu sınıf işaretliymiş gibi çıkarılır (diğer sınıfların kararları bağımsızdır).
    const body = try a.alloc(ast.Stmt, module.body.len);
    for (module.body, 0..) |st, i| {
        body[i] = st;
        if (st.kind == .class_def and std.mem.eql(u8, st.kind.class_def.name, cd.name)) body[i].kind.class_def.decorators = try withExport(a, cd.decorators, true);
    }
    const plans = switch (try host_adapt.planClasses(a, .{ .body = body })) {
        .ok => |p| p,
        .err => |msg| return bad(.unsupported, "UNSUPPORTED_METHOD_SIGNATURE", std.mem.trimEnd(u8, msg, "\n")),
    };
    for (plans) |cp| {
        if (!std.mem.eql(u8, cp.name, cd.name)) continue;
        if (cp.ctor) |c| {
            const cc = try funcCompat(a, c, al, null, cls, true);
            if (cc.status != .exportable) return bad(.unsupported, "UNSUPPORTED_METHOD_SIGNATURE", "__init__");
        }
        for (cp.methods) |mp| {
            const mc = try funcCompat(a, mp.fd, al, null, cls, mp.kind != .staticmethod);
            if (mc.status != .exportable) return bad(.unsupported, "UNSUPPORTED_METHOD_SIGNATURE", mp.name);
        }
    }
    return .{};
}

/// Modülün tutamaç olarak geçebilecek sınıfları: zaten `@export` olan ya da public, jenerik/enum olmayan ve kendisi uyumlu olan sınıflar (sabit nokta:
/// uyumsuz bir sınıfı parametre alan sınıf da uyumsuzdur).
pub fn exportableClassSet(a: std.mem.Allocator, module: ast.Module, al: *const Aliases) !host_adapt.ClassSet {
    var cls: host_adapt.ClassSet = .empty;
    for (module.body) |st| if (st.kind == .class_def) {
        const cd = st.kind.class_def;
        if (cd.type_params.len == 0 and cd.enum_variants.len == 0 and (hasDecorator(cd.decorators, "export") or isPublicName(cd.name))) try cls.put(a, cd.name, {});
    };
    var changed = true;
    while (changed) {
        changed = false;
        for (module.body) |st| {
            if (st.kind != .class_def) continue;
            const cd = st.kind.class_def;
            if (!cls.contains(cd.name)) continue;
            if ((try classCompat(a, module, cd, al, &cls)).status != .exportable) {
                _ = cls.remove(cd.name);
                changed = true;
            }
        }
    }
    return cls;
}

/// Takma adları açılmış (ve `subst` ile somutlaştırılmış) tipin yüzey yazımı; yazılamayan biçimde (işlev tipi) null.
pub fn typeText(a: std.mem.Allocator, te: ast.TypeExpr, al: *const Aliases, subst: ?*const Aliases) !?[]const u8 {
    return host_adapt.textOf(a, try resolveTe(a, te, al, subst, 0));
}

/// Sınıfın UR-009 planı (yalnızca bu sınıf `@export` işaretliymiş gibi); plan çıkarılamazsa null.
pub fn classPlanFor(a: std.mem.Allocator, module: ast.Module, cd: ast.ClassDef) !?host_adapt.ClassPlan {
    const body = try a.alloc(ast.Stmt, module.body.len);
    for (module.body, 0..) |st, i| {
        body[i] = st;
        if (st.kind == .class_def and std.mem.eql(u8, st.kind.class_def.name, cd.name) and !hasDecorator(cd.decorators, "export")) body[i].kind.class_def.decorators = try withExport(a, cd.decorators, true);
    }
    const plans = switch (try host_adapt.planClasses(a, .{ .body = body })) {
        .ok => |p| p,
        .err => return null,
    };
    for (plans) |cp| if (std.mem.eql(u8, cp.name, cd.name)) return cp;
    return null;
}

fn withExport(a: std.mem.Allocator, decs: []const ast.Decorator, is_class: bool) ![]const ast.Decorator {
    const out = try a.alloc(ast.Decorator, decs.len + 1);
    @memcpy(out[0..decs.len], decs);
    const args: []ast.Expr = if (is_class) blk: {
        const x = try a.alloc(ast.Expr, 1);
        x[0] = .{ .string_lit = "instance_locked" };
        break :blk x;
    } else &.{};
    out[decs.len] = .{ .name = "export", .args = args };
    return out;
}

/// `plan.marks` içindeki giriş modülü sembollerine (`@export` yoksa) sentetik `@export` ekler. Her yeniden ayrıştırmadan sonra yeniden çağrılmalıdır.
pub fn applyMarks(a: std.mem.Allocator, module: *ast.Module, marks: *const std.StringHashMapUnmanaged(bool)) !void {
    for (module.body) |*st| switch (st.kind) {
        .func_def => |*fd| if (marks.get(fd.name)) |is_class| {
            if (!is_class and !hasDecorator(fd.decorators, "export")) fd.decorators = try withExport(a, fd.decorators, false);
        },
        .class_def => |*cd| if (marks.get(cd.name)) |is_class| {
            if (is_class and !hasDecorator(cd.decorators, "export")) cd.decorators = try withExport(a, cd.decorators, true);
        },
        else => {},
    };
}

fn selected(spec: Spec, mod: []const u8, name: []const u8, is_entry: bool) bool {
    if (spec.select.len > 0) {
        for (spec.select) |s| {
            if (is_entry and std.mem.eql(u8, s, name)) return true;
            if (s.len == mod.len + 1 + name.len and std.mem.startsWith(u8, s, mod) and s[mod.len] == '.' and std.mem.endsWith(u8, s, name)) return true;
        }
        return false;
    }
    if (is_entry) return spec.public;
    for (spec.modules) |m| if (std.mem.eql(u8, m, mod)) return true;
    return false;
}

fn underscored(a: std.mem.Allocator, dotted: []const u8) ![]const u8 {
    const out = try a.dupe(u8, dotted);
    for (out) |*c| if (c.* == '.') {
        c.* = '_';
    };
    return out;
}

fn literalText(a: std.mem.Allocator, e: ast.Expr) ![]const u8 {
    return switch (e) {
        .int_lit => |v| std.fmt.allocPrint(a, "{d}", .{v}),
        .float_lit => |v| std.fmt.allocPrint(a, "{d}", .{v}),
        .bool_lit => |v| if (v) "True" else "False",
        .none_lit => "None",
        .string_lit => |s| blk: {
            var buf: std.ArrayListUnmanaged(u8) = .empty;
            try buf.append(a, '"');
            for (s) |c| switch (c) {
                '"' => try buf.appendSlice(a, "\\\""),
                '\\' => try buf.appendSlice(a, "\\\\"),
                '\n' => try buf.appendSlice(a, "\\n"),
                '\t' => try buf.appendSlice(a, "\\t"),
                '\r' => try buf.appendSlice(a, "\\r"),
                else => try buf.append(a, c),
            };
            try buf.append(a, '"');
            break :blk buf.items;
        },
        .bytes_lit => |b| blk: {
            var buf: std.ArrayListUnmanaged(u8) = .empty;
            try buf.appendSlice(a, "b\"");
            for (b) |c| try buf.appendSlice(a, try std.fmt.allocPrint(a, "\\x{x:0>2}", .{c}));
            try buf.append(a, '"');
            break :blk buf.items;
        },
        .unary => |u| switch (u.operand.*) {
            .int_lit => |v| std.fmt.allocPrint(a, "-{d}", .{v}),
            .float_lit => |v| std.fmt.allocPrint(a, "-{d}", .{v}),
            else => "None",
        },
        else => "None",
    };
}

/// İleten sarmalayıcının başlığı (`a: int, /, b: str = "", *, c: float`) ve çağrı argümanları (`a, b, c=c`).
fn signatureText(a: std.mem.Allocator, params: []const ast.Param, al: *const Aliases, subst: ?*const Aliases, head: *std.ArrayListUnmanaged(u8), call: *std.ArrayListUnmanaged(u8)) !void {
    var seen_kw = false;
    for (params, 0..) |p, i| {
        if (i > 0) try head.appendSlice(a, ", ");
        if (p.kw_only and !seen_kw) {
            try head.appendSlice(a, "*, ");
            seen_kw = true;
        }
        const t = try resolveTe(a, p.type_expr, al, subst, 0);
        const tt = (try host_adapt.textOf(a, t)) orelse "int";
        try head.appendSlice(a, try std.fmt.allocPrint(a, "{s}: {s}", .{ p.name, tt }));
        if (p.default) |d| try head.appendSlice(a, try std.fmt.allocPrint(a, " = {s}", .{try literalText(a, d)}));
        if (p.pos_only and (i + 1 == params.len or !params[i + 1].pos_only)) try head.appendSlice(a, ", /");
        if (i > 0) try call.appendSlice(a, ", ");
        if (p.kw_only) {
            try call.appendSlice(a, try std.fmt.allocPrint(a, "{s}={s}", .{ p.name, p.name }));
        } else try call.appendSlice(a, p.name);
    }
}

fn retText(a: std.mem.Allocator, te: ast.TypeExpr, al: *const Aliases, subst: ?*const Aliases) ![]const u8 {
    const t = try resolveTe(a, te, al, subst, 0);
    return (try host_adapt.textOf(a, t)) orelse "None";
}

fn isNoneType(te: ast.TypeExpr) bool {
    return te == .simple and std.mem.eql(u8, te.simple, "None");
}

fn findTop(module: ast.Module, name: []const u8) ?ast.Stmt {
    for (module.body) |st| switch (st.kind) {
        .func_def => |fd| if (std.mem.eql(u8, fd.name, name)) return st,
        .class_def => |cd| if (std.mem.eql(u8, cd.name, name)) return st,
        else => {},
    };
    return null;
}

fn emitForwarder(a: std.mem.Allocator, out: *std.ArrayListUnmanaged(u8), wrapper: []const u8, fd: ast.FuncDef, callee: []const u8, al: *const Aliases, subst: ?*const Aliases) !void {
    var head: std.ArrayListUnmanaged(u8) = .empty;
    var call: std.ArrayListUnmanaged(u8) = .empty;
    try signatureText(a, fd.params, al, subst, &head, &call);
    const rt = try retText(a, fd.return_type, al, subst);
    const kw: []const u8 = if (fd.is_async) "async def" else "def";
    const ret_kw: []const u8 = if (isNoneType(try resolveTe(a, fd.return_type, al, subst, 0))) "" else "return ";
    const aw: []const u8 = if (fd.is_async) "await " else "";
    try out.appendSlice(a, try std.fmt.allocPrint(a, "@export\n{s} {s}{s}({s}) -> {s}:\n    {s}{s}{s}({s})\n\n", .{ kw, host_adapt.class_wrapper_prefix, wrapper, head.items, rt, ret_kw, aw, callee, call.items }));
}

/// Jenerik sınıfın somut alt sınıfı: `@export("instance_locked") class Ad(Taban[args])` + kurucu ve yöntem iletenleri. Host ABI'yi geçemeyen yöntemler atlanır.
fn emitClassSpecialization(a: std.mem.Allocator, out: *std.ArrayListUnmanaged(u8), sp: Specialization, base_ref: []const u8, cd: ast.ClassDef, al: *const Aliases, subst: *const Aliases, cls: *const host_adapt.ClassSet, skipped: *std.ArrayListUnmanaged(Skip), mod_label: []const u8) !void {
    try out.appendSlice(a, try std.fmt.allocPrint(a, "@export(\"instance_locked\")\nclass {s}({s}[{s}]):\n", .{ sp.name, base_ref, sp.args_text }));
    var any = false;
    for (cd.methods) |m| {
        const is_init = std.mem.eql(u8, m.name, "__init__");
        const dunder = std.mem.startsWith(u8, m.name, "__") and std.mem.endsWith(u8, m.name, "__");
        if (!is_init and (std.mem.startsWith(u8, m.name, "_") and !dunder)) continue;
        if (!is_init and dunder) continue; // dunder'lar taban üzerinden kalıtılır; dışa açılmaları UR-009 kuralıyla aynı değil
        if (m.decorators.len > 0 or m.type_params.len > 0) {
            try skipped.append(a, .{ .module = mod_label, .name = try std.fmt.allocPrint(a, "{s}.{s}", .{ sp.name, m.name }), .kind = "method", .compat = bad(.unsupported, "DECORATED_METHOD_UNSUPPORTED", m.name) });
            continue;
        }
        const c = try funcCompat(a, m, al, subst, cls, true);
        if (c.status != .exportable) {
            if (is_init) {
                try skipped.append(a, .{ .module = mod_label, .name = sp.name, .kind = "class", .compat = bad(.unsupported, "UNSUPPORTED_METHOD_SIGNATURE", "__init__") });
                return error.SpecializationFailed;
            }
            try skipped.append(a, .{ .module = mod_label, .name = try std.fmt.allocPrint(a, "{s}.{s}", .{ sp.name, m.name }), .kind = "method", .compat = c });
            continue;
        }
        var head: std.ArrayListUnmanaged(u8) = .empty;
        var call: std.ArrayListUnmanaged(u8) = .empty;
        const rest = if (m.params.len > 0) m.params[1..] else m.params;
        try head.appendSlice(a, "self");
        if (rest.len > 0) try head.appendSlice(a, ", ");
        try signatureText(a, rest, al, subst, &head, &call);
        any = true;
        if (is_init) {
            try out.appendSlice(a, try std.fmt.allocPrint(a, "    def __init__({s}) -> None:\n        super().__init__({s})\n\n", .{ head.items, call.items }));
            continue;
        }
        const rt = try retText(a, m.return_type, al, subst);
        const none = isNoneType(try resolveTe(a, m.return_type, al, subst, 0));
        const kw: []const u8 = if (m.is_async) "async def" else "def";
        const aw: []const u8 = if (m.is_async) "await " else "";
        try out.appendSlice(a, try std.fmt.allocPrint(a, "    {s} {s}({s}) -> {s}:\n        {s}{s}super().{s}({s})\n\n", .{ kw, m.name, head.items, rt, if (none) "" else "return ", aw, m.name, call.items }));
    }
    if (!any) try out.appendSlice(a, "    pass\n\n");
}

pub const PlanError = error{ OutOfMemory, SpecializationFailed };

/// `entry`: giriş modülünün çekilmemiş kaynak ağacı; `others`: `--export-modules`/`--specialize mod.X` için okunmuş diğer modüller.
pub fn plan(a: std.mem.Allocator, entry: ast.Module, entry_mod: []const u8, spec: Spec, others: []const ModuleSrc) !Plan {
    var result: Plan = .{};
    var skipped: std.ArrayListUnmanaged(Skip) = .empty;
    // `--specialize` ile somutlaştırılan jenerikler (`mod\x00ad`) "atlandı" diye raporlanmaz.
    var specialized: std.StringHashMapUnmanaged(void) = .empty;
    for (spec.specs) |sp| try specialized.put(a, try std.fmt.allocPrint(a, "{s}\x00{s}", .{ sp.module orelse entry_mod, sp.base }), {});
    var text: std.ArrayListUnmanaged(u8) = .empty;
    const al = try collectAliases(a, entry);
    // Tutamaç olarak geçebilecek sınıflar: zaten `@export` olan + bu planda işaretlenecek + özelleştirilmiş sınıflar.
    var cls: host_adapt.ClassSet = .empty;
    var taken: std.StringHashMapUnmanaged(void) = .empty;
    for (entry.body) |st| switch (st.kind) {
        .func_def => |fd| try taken.put(a, fd.name, {}),
        .class_def => |cd| {
            try taken.put(a, cd.name, {});
            if (cd.type_params.len == 0 and cd.enum_variants.len == 0 and (hasDecorator(cd.decorators, "export") or (isPublicName(cd.name) and selected(spec, entry_mod, cd.name, true)))) try cls.put(a, cd.name, {});
        },
        else => {},
    };
    for (spec.specs) |sp| if (sp.module == null) {
        if (findTop(entry, sp.base)) |st| if (st.kind == .class_def) try cls.put(a, sp.name, {});
    };
    // Sınıflardan uyumsuz olanlar tutamaç kümesinden çıkarılır (onları parametre alan işlevler de atlanır); sabit noktaya kadar.
    var changed = true;
    while (changed) {
        changed = false;
        for (entry.body) |st| {
            if (st.kind != .class_def) continue;
            const cd = st.kind.class_def;
            if (!cls.contains(cd.name) or hasDecorator(cd.decorators, "export")) continue;
            const c = try classCompat(a, entry, cd, &al, &cls);
            if (c.status != .exportable) {
                _ = cls.remove(cd.name);
                changed = true;
            }
        }
    }

    // 1) Giriş modülü.
    for (entry.body) |st| {
        switch (st.kind) {
            .func_def => |fd| {
                if (!isPublicName(fd.name) or hasDecorator(fd.decorators, "export") or !selected(spec, entry_mod, fd.name, true)) continue;
                const c = try funcCompat(a, fd, &al, null, &cls, false);
                if (c.status == .needs_specialization and specialized.contains(try std.fmt.allocPrint(a, "{s}\x00{s}", .{ entry_mod, fd.name }))) continue;
                if (c.status == .exportable) try result.marks.put(a, fd.name, false) else try skipped.append(a, .{ .module = entry_mod, .name = fd.name, .kind = "function", .compat = c });
            },
            .class_def => |cd| {
                if (!isPublicName(cd.name) or hasDecorator(cd.decorators, "export") or !selected(spec, entry_mod, cd.name, true)) continue;
                const c = try classCompat(a, entry, cd, &al, &cls);
                if (c.status == .needs_specialization and specialized.contains(try std.fmt.allocPrint(a, "{s}\x00{s}", .{ entry_mod, cd.name }))) continue;
                if (c.status == .exportable and cls.contains(cd.name)) try result.marks.put(a, cd.name, true) else try skipped.append(a, .{ .module = entry_mod, .name = cd.name, .kind = if (host_adapt.isExceptionClass(entry, cd)) "exception" else "class", .compat = if (c.status == .exportable) bad(.unsupported, "UNSUPPORTED_METHOD_SIGNATURE", null) else c });
            },
            else => {},
        }
    }

    // 2) Diğer modüller: işlevler ileten sarmalayıcıyla; sınıf/istisna örnekleri yalnız giriş modülünden dışa açılır (tutamaç sınıf etiketi giriş modülüne aittir).
    var imported: std.StringHashMapUnmanaged(void) = .empty;
    const empty_cls: host_adapt.ClassSet = .empty;
    for (others) |om| {
        const oal = try collectAliases(a, om.module);
        for (om.module.body) |st| {
            switch (st.kind) {
                .func_def => |fd| {
                    if (!isPublicName(fd.name) or !selected(spec, om.dotted, fd.name, false)) continue;
                    var c = try funcCompat(a, fd, &oal, null, &empty_cls, false);
                    if (c.status == .needs_specialization and specialized.contains(try std.fmt.allocPrint(a, "{s}\x00{s}", .{ om.dotted, fd.name }))) continue;
                    const c_name = try std.fmt.allocPrint(a, "{s}_{s}", .{ try underscored(a, om.dotted), fd.name });
                    if (c.status == .exportable and taken.contains(c_name)) c = bad(.unsupported, "NAME_COLLISION", c_name);
                    if (c.status != .exportable) {
                        try skipped.append(a, .{ .module = om.dotted, .name = fd.name, .kind = "function", .compat = c });
                        continue;
                    }
                    try taken.put(a, c_name, {});
                    if (!imported.contains(om.dotted)) {
                        try imported.put(a, om.dotted, {});
                        try text.appendSlice(a, try std.fmt.allocPrint(a, "import {s}\n\n", .{om.dotted}));
                    }
                    try emitForwarder(a, &text, c_name, fd, try std.fmt.allocPrint(a, "{s}.{s}", .{ om.dotted, fd.name }), &oal, null);
                },
                .class_def => |cd| {
                    if (!isPublicName(cd.name) or !selected(spec, om.dotted, cd.name, false)) continue;
                    try skipped.append(a, .{ .module = om.dotted, .name = cd.name, .kind = if (host_adapt.isExceptionClass(om.module, cd)) "exception" else "class", .compat = bad(.unsupported, "CLASS_OUTSIDE_ENTRY_MODULE", null) });
                },
                else => {},
            }
        }
    }

    // 3) `--specialize`.
    for (spec.specs) |sp| {
        const label = sp.module orelse entry_mod;
        const src_mod: ?ast.Module = if (sp.module) |m| blk: {
            for (others) |om| if (std.mem.eql(u8, om.dotted, m)) break :blk om.module;
            break :blk null;
        } else entry;
        const sm = src_mod orelse {
            try skipped.append(a, .{ .module = label, .name = sp.name, .kind = "specialization", .compat = bad(.unsupported, "MODULE_NOT_FOUND", sp.module) });
            continue;
        };
        const sal = try collectAliases(a, sm);
        const st = findTop(sm, sp.base) orelse {
            try skipped.append(a, .{ .module = label, .name = sp.name, .kind = "specialization", .compat = bad(.unsupported, "SYMBOL_NOT_FOUND", sp.base) });
            continue;
        };
        if (taken.contains(sp.name)) {
            try skipped.append(a, .{ .module = label, .name = sp.name, .kind = "specialization", .compat = bad(.unsupported, "NAME_COLLISION", sp.name) });
            continue;
        }
        const tps: []const []const u8 = switch (st.kind) {
            .func_def => |fd| fd.type_params,
            .class_def => |cd| cd.type_params,
            else => &.{},
        };
        if (tps.len == 0 or tps.len != sp.args.len) {
            try skipped.append(a, .{ .module = label, .name = sp.name, .kind = "specialization", .compat = bad(.unsupported, "TYPE_ARGUMENT_MISMATCH", sp.base) });
            continue;
        }
        var subst: Aliases = .empty;
        for (tps, 0..) |tp, i| try subst.put(a, tp, sp.args[i]);
        if (sp.module) |m| if (!imported.contains(m)) {
            try imported.put(a, m, {});
            try text.appendSlice(a, try std.fmt.allocPrint(a, "import {s}\n\n", .{m}));
        };
        const ref = if (sp.module) |m| try std.fmt.allocPrint(a, "{s}.{s}", .{ m, sp.base }) else sp.base;
        switch (st.kind) {
            .func_def => |fd| {
                const c = try funcCompat(a, fd, &sal, &subst, if (sp.module == null) &cls else &empty_cls, false);
                if (c.status != .exportable) {
                    try skipped.append(a, .{ .module = label, .name = sp.name, .kind = "function", .compat = c });
                    continue;
                }
                try taken.put(a, sp.name, {});
                try emitForwarder(a, &text, sp.name, fd, try std.fmt.allocPrint(a, "{s}[{s}]", .{ ref, sp.args_text }), &sal, &subst);
            },
            .class_def => |cd| {
                var cls_text: std.ArrayListUnmanaged(u8) = .empty;
                emitClassSpecialization(a, &cls_text, sp, ref, cd, &sal, &subst, if (sp.module == null) &cls else &empty_cls, &skipped, label) catch |e| switch (e) {
                    error.SpecializationFailed => continue,
                    else => |x| return x,
                };
                try taken.put(a, sp.name, {});
                try text.appendSlice(a, cls_text.items);
            },
            else => {},
        }
    }

    if (text.items.len > 0) result.text = try std.mem.concat(a, u8, &.{ "\n# --- UR-016: --export-public / --specialize sarmalayicilari (compiler/public_api.zig tarafindan sentezlendi) ---\n", text.items });
    result.skipped = try skipped.toOwnedSlice(a);
    return result;
}

/// `--strict-export`: seçilmiş (atlanmış) bir sembol varsa hata iletisi; yoksa null.
pub fn strictError(a: std.mem.Allocator, p: Plan) !?[]const u8 {
    if (p.skipped.len == 0) return null;
    var buf: std.ArrayListUnmanaged(u8) = .empty;
    try buf.appendSlice(a, "--strict-export: these selected symbols cannot be exported:\n");
    for (p.skipped) |s| try buf.appendSlice(a, try std.fmt.allocPrint(a, "  {s}.{s} ({s}): {s}{s}{s}\n", .{ s.module, s.name, s.kind, s.compat.reason orelse "?", if (s.compat.detail != null) " " else "", s.compat.detail orelse "" }));
    return buf.items;
}

/// Atlanan sembollerin yapılandırılmış tanısı (stderr'e satır başına bir JSON nesnesi).
pub fn writeSkipJson(w: *std.Io.Writer, s: Skip) !void {
    try w.writeAll("{\"diagnostic\": \"export_skipped\", \"module\": ");
    try jsonStr(w, s.module);
    try w.writeAll(", \"name\": ");
    try jsonStr(w, s.name);
    try w.writeAll(", \"kind\": ");
    try jsonStr(w, s.kind);
    try w.writeAll(", \"compatibility\": ");
    try jsonStr(w, s.compat.statusName());
    try w.writeAll(", \"reason_code\": ");
    if (s.compat.reason) |r| try jsonStr(w, r) else try w.writeAll("null");
    try w.writeAll(", \"detail\": ");
    if (s.compat.detail) |d| try jsonStr(w, d) else try w.writeAll("null");
    try w.writeAll("}\n");
}

pub fn jsonStr(w: *std.Io.Writer, s: []const u8) !void {
    try w.writeByte('"');
    for (s) |c| switch (c) {
        '"' => try w.writeAll("\\\""),
        '\\' => try w.writeAll("\\\\"),
        '\n' => try w.writeAll("\\n"),
        '\r' => try w.writeAll("\\r"),
        '\t' => try w.writeAll("\\t"),
        0...8, 11, 12, 14...31 => try w.print("\\u{x:0>4}", .{c}),
        else => try w.writeByte(c),
    };
    try w.writeByte('"');
}

test "parseSpecialization: işlev, sınıf, nitelikli, çok parametreli" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const s1 = try parseSpecialization(a, "Series[float]=FloatSeries");
    try std.testing.expectEqualStrings("Series", s1.base);
    try std.testing.expect(s1.module == null);
    try std.testing.expectEqualStrings("FloatSeries", s1.name);
    try std.testing.expectEqual(@as(usize, 1), s1.args.len);
    const s2 = try parseSpecialization(a, "util.pair[int, list[str]]=pair_is");
    try std.testing.expectEqualStrings("util", s2.module.?);
    try std.testing.expectEqualStrings("pair", s2.base);
    try std.testing.expectEqual(@as(usize, 2), s2.args.len);
    try std.testing.expect(s2.args[1] == .generic);
    try std.testing.expectError(error.InvalidSpecialization, parseSpecialization(a, "Series=X"));
    try std.testing.expectError(error.InvalidSpecialization, parseSpecialization(a, "Series[int]=1x"));
}

test "isPublicName" {
    try std.testing.expect(isPublicName("label"));
    try std.testing.expect(!isPublicName("_helper"));
    try std.testing.expect(!isPublicName("nox_hcls_x"));
}
