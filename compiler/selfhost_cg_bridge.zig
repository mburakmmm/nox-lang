//! noxc-nightly Aşama 4: Nox kod üreteci (`selfhost/codegen.nox`) çağrı köprüsü. YALNIZCA `build_options.nightly` altında derlenir; normal `noxc` ve
//! `compiler/codegen_qbe/*` bu dosyadan habersizdir.
//!
//! K1: üreteç Nox denetleyicisinin süreç içi (denetim sonrası) AST'sini ve `Ck` durumunu okur — bu yüzden önkoşul, AYNI çalışma zamanında
//! `selfhost_ck_bridge.analyzeNox`un başarıyla dönmüş olmasıdır. K3: kip 0'da kapsam dışı bir yapı modülü BÜTÜNÜYLE Zig codegen'e düşürür.

const std = @import("std");
const ast_flat = @import("parser/ast_flat.zig");
const frontend = @import("frontend.zig");
const glue = @import("selfhost_glue.zig");

pub const Mode = enum(i64) {
    /// Tam modül IR'ı (üretim; `--codegen nox`).
    module = 0,
    /// İşlev düzeyi kısmi IR + why satırları (`cg-diff --per-fn`; yalnız ölçüm).
    per_fn = 1,
    /// Çağrı analizi dökümü (`cg-diff analysis`, 4.4a; `codegen.writeCallAnalysis` ile aynı metin).
    analysis = 2,
    /// `explain` kayıtları (`cg-diff explain`, 4.4c-2; `writeExplainRecords` metni, yol yerine `<file>`). Bayrak sözcüğü = kullanıcı deyim sayısı.
    explain = 3,
};

pub const Result = union(enum) {
    ir: []const u8,
    /// Kip 0: Nox codegen'in kapsamadığı ilk yapının `why` etiketi.
    unsupported: []const u8,
};

/// `frontend.EmitOptions` -> Nox `nox_cg_emit` bayrakları (bkz. `selfhost/codegen.nox.in`). 4.0'da her bayrak kapsam dışıdır.
pub fn optFlags(opts: frontend.EmitOptions) i64 {
    var f: i64 = 0;
    if (opts.debug_source_path != null) f |= 1;
    if (opts.library_mode) f |= 2;
    if (opts.lib_split) f |= 4;
    if (opts.host_abi != null) f |= 8;
    if (opts.llvm_triple.len > 0) f |= 16;
    if (opts.nox_parity) f |= 32;
    return f;
}

/// 4.9b/4.10a: Nox giriş metni (`parse_cg_input`), satır başına bir kayıt (alanlar `\t`):
/// `H <modül adı> <kullanıcı deyim sayısı>` (`--host-abi`; dışa aktarımları Nox kod üreteci kendisi toplar), `G <kaynak yolu>` (`-g`), `T <LLVM üçlüsü>` (`--target`).
fn inputText(a: std.mem.Allocator, opts: frontend.EmitOptions) ![]u8 {
    var b: std.ArrayListUnmanaged(u8) = .empty;
    if (opts.host_abi) |h| try b.print(a, "H\t{s}\t{d}\n", .{ h.module_name, opts.host_user_stmts });
    if (opts.debug_source_path) |p| try b.print(a, "G\t{s}\n", .{p});
    if (opts.llvm_triple.len > 0) try b.print(a, "T\t{s}\n", .{opts.llvm_triple});
    return b.items;
}

pub fn emit(a: std.mem.Allocator, nrt: glue.Runtime, flat: ast_flat.Flat, mode: Mode, opts: frontend.EmitOptions) !Result {
    const api = nrt.codegen();
    api.setInput(try inputText(a, opts));
    const st = api.emit(@intFromEnum(mode), flat.body_start, flat.body_len, optFlags(opts));
    return switch (st) {
        0 => .{ .ir = try api.text(a, 0) },
        2 => .{ .unsupported = try api.text(a, 1) },
        else => error.InternalError,
    };
}

/// Kip 3: `explain` metni (`user_len` = modül gövdesinin sonundaki kullanıcı deyimleri; öncesi prelude).
pub fn emitExplain(a: std.mem.Allocator, nrt: glue.Runtime, flat: ast_flat.Flat, user_len: usize) !Result {
    const api = nrt.codegen();
    const st = api.emit(@intFromEnum(Mode.explain), flat.body_start, flat.body_len, @intCast(user_len));
    return switch (st) {
        0 => .{ .ir = try api.text(a, 0) },
        2 => .{ .unsupported = try api.text(a, 1) },
        else => error.InternalError,
    };
}

/// Kip 1'in why satırları (`emit` başarıyla döndükten sonra; satır başına bir etiket).
pub fn whyLines(a: std.mem.Allocator, nrt: glue.Runtime) ![]u8 {
    return nrt.codegen().text(a, 1);
}
