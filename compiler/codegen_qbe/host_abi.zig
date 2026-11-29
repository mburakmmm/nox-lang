//! UR-002 (NoxPy, v2.2.78): `noxc build --host-abi` — `@export` işaretli üst-düzey işlevler için `include/nox_host.h`'in belgelediği, C ABI'li SARMALAYICILAR.
//!
//! Nox işlevleri gizli bir ilk `%rt` (RuntimeState*) parametresi taşır; bu iç ABI özeldir (docs/apis/internal-abi.md) ve host'a ASLA verilmez. Üretilen sarmalayıcı:
//!   `w $nox_host_export_<modül>_<ad>(l %ctx, <parametreler>, [l %out,] l %err)`
//! bağlamdan `rt`yi alır (`nox_host_ctx_rt`; geçersiz bağlam → NOX_HOST_ERR_INVAL), `str` parametrelerini DOĞRULAYIP Nox değerine çevirir (UTF-8 hatası → ERR_UTF8; `bytes` ham geçer),
//! işlevi çağırır, bekleyen Nox istisnasını `NoxHostError`a çevirip YUTAR (`nox_host_capture`: süreç sonlanmaz; unwind tablosu yoktur — İlke #3), sonucu `out`a yazar (`str`/`bytes` →
//! host'a ait kopya tampon) ve geçici değerleri bırakır. Modül başına `nox_host_module_init_<modül>`/`nox_host_module_fini_<modül>` üst-düzey kodu/globalleri bağlam BAŞINA kurar/yıkar
//! (`$nox_lib_init`/`$nox_lib_fini`; `--host-abi` `lib_split` kipini açar). Sembol adları UR-007 `expand --json` `c_symbol` alanıyla BİREBİR aynıdır.

const std = @import("std");
const types = @import("types.zig");
const abi = @import("abi.zig");
const codegen = @import("codegen.zig");

const Codegen = codegen.Codegen;
const CodegenError = abi.CodegenError;
const HostExport = codegen.HostExport;
const HostKind = codegen.HostKind;
const QbeArg = codegen.QbeArg;

const ERR_EXCEPTION_RET = "1";
const ERR_INVAL_RET = "3";
const ERR_UTF8_RET = "5";
const ERR_INVALID_HANDLE_RET = "7";

fn qtypeOf(k: HostKind) ?types.QbeType {
    return switch (k) {
        .int, .str, .bytes, .handle, .value => .l,
        .float => .d,
        .bool => .w,
        .none => null,
    };
}

fn resetFn(self: *Codegen) void {
    self.temp_counter = 0;
    self.label_counter = 0;
    self.mod_cache.deinit(self.allocator);
    self.mod_cache = .empty;
}

/// `ctx` → `rt`; `rt == 0` ise `ERR_INVAL` (bellek yetersizliğinden sonra zehirlenmiş bağlamda `ERR_STATE`, UR-015) döner. Dönüş: `rt` temp adı.
fn emitCtxCheck(self: *Codegen) CodegenError![]const u8 {
    const rt = try self.newTemp();
    try self.qbeCall(.{ .name = rt, .ty = .l }, "$nox_host_enter", &.{.{ .ty = .l, .text = "%ctx" }}); // bağlam kilidini alır (UR-004); null = geçersiz/zehirlenmiş bağlam (kilit alınmadı)
    const bad = try self.newTemp();
    try self.qbeOp2Imm(bad, .w, "ceql", rt, 0);
    const bad_l = try self.newLabel("host_ctx_bad");
    const go_l = try self.newLabel("host_ctx_ok");
    try self.qbeJnz(bad, bad_l, go_l);
    try self.qbeLabel(bad_l);
    const st = try self.newTemp();
    try self.qbeCall(.{ .name = st, .ty = .w }, "$nox_host_ctx_status", &.{.{ .ty = .l, .text = "%ctx" }});
    try self.qbeRet(st);
    try self.qbeLabel(go_l);
    return rt;
}

/// UR-015 (v2.2.117, kullanıcı kararı 2026-11-29): bellek yetersizliği bariyeri. Dışa açık C sembolü (`sym`) parametrelerini bir yığın çerçevesine yazar ve
/// `nox_host_guarded(ctx, body, frame)`i (C trampoline, `runtime/c_glue/host_guard.c`) çağırır; gövde (`body_sym`) parametreleri AYNI adlarla çerçeveden okur ve
/// asıl işi yapar. Çalışma zamanının ayırıcısı bu bağlamda başarısız olursa trampoline'a geri atlanır (`__builtin_setjmp`/`_setjmp`; yığın çözme yok, İlke #3):
/// çağrı `NOX_HOST_ERR_NOMEM` döner, bağlam zehirlenir (sonraki çağrılar `ERR_STATE`), süreç ve diğer bağlamlar yaşar. `params[0]` her zaman `%ctx`dir.
const PDesc = struct { name: []const u8, ty: types.QbeType };

fn emitGuardOuter(self: *Codegen, sym: []const u8, body_sym: []const u8, params: []const PDesc) CodegenError!void {
    resetFn(self);
    try self.qbeFuncHeaderStart(.w, sym);
    for (params, 0..) |p, i| try self.qbeFuncParam(p.ty, p.name, i == 0);
    try self.qbeFuncHeaderEnd();
    const frame = try self.newTemp();
    try self.qbeAlloc(frame, .eight, params.len * 8);
    for (params, 0..) |p, i| {
        const addr = try self.newTemp();
        try self.qbeOp2Imm(addr, .l, "add", frame, @as(i64, @intCast(i)) * 8);
        try self.qbeStore(p.ty, p.name, addr);
    }
    const st = try self.newTemp();
    try self.qbeCall(.{ .name = st, .ty = .w }, "$nox_host_guarded", &.{ .{ .ty = .l, .text = "%ctx" }, .{ .ty = .l, .text = body_sym }, .{ .ty = .l, .text = frame } });
    try self.qbeRet(st);
    try self.qbeFuncEnd();
}

fn emitGuardBodyHeader(self: *Codegen, body_sym: []const u8, params: []const PDesc) CodegenError!void {
    resetFn(self);
    try self.qbeFuncHeaderStart(.w, body_sym);
    try self.qbeFuncParam(.l, "%frame", true);
    try self.qbeFuncHeaderEnd();
    for (params, 0..) |p, i| {
        const addr = try self.newTemp();
        try self.qbeOp2Imm(addr, .l, "add", "%frame", @as(i64, @intCast(i)) * 8);
        try self.qbeLoad(p.name, p.ty, p.ty, addr);
    }
}

/// Senkron/async sarmalayıcıların C parametreleri (`%ctx`, parametreler, `extra` [ör. `%out`, `%err`]) — `genHostExport`/`genHostAsyncExport` başlıklarıyla aynı sıra.
fn hostParamDescs(self: *Codegen, ex: HostExport, extra: []const []const u8) CodegenError![]const PDesc {
    var ps: std.ArrayListUnmanaged(PDesc) = .empty;
    try ps.append(self.allocator, .{ .name = "%ctx", .ty = .l });
    for (ex.params, 0..) |k, i| {
        switch (k) {
            .int, .handle, .value => try ps.append(self.allocator, .{ .name = try std.fmt.allocPrint(self.allocator, "%a{d}", .{i}), .ty = .l }),
            .float => try ps.append(self.allocator, .{ .name = try std.fmt.allocPrint(self.allocator, "%a{d}", .{i}), .ty = .d }),
            .bool => try ps.append(self.allocator, .{ .name = try std.fmt.allocPrint(self.allocator, "%a{d}", .{i}), .ty = .w }),
            .str, .bytes => {
                try ps.append(self.allocator, .{ .name = try std.fmt.allocPrint(self.allocator, "%d{d}", .{i}), .ty = .l });
                try ps.append(self.allocator, .{ .name = try std.fmt.allocPrint(self.allocator, "%n{d}", .{i}), .ty = .l });
            },
            .none => return error.Unsupported,
        }
    }
    for (extra) |e| try ps.append(self.allocator, .{ .name = e, .ty = .l });
    return ps.items;
}

/// Bekleyen istisna varsa `nox_host_capture(rt, err)` ile durumu döndürür (`on_exc` etiketine, `ok` yoksa ret'e dallanır).
fn emitLeave(self: *Codegen) CodegenError!void {
    try self.qbeCall(null, "$nox_host_leave", &.{.{ .ty = .l, .text = "%ctx" }});
}

fn emitPendingCheck(self: *Codegen, rt: []const u8, exc_label: []const u8, ok_label: []const u8) CodegenError!void {
    const pend = try self.newTemp();
    try self.qbeCall(.{ .name = pend, .ty = .w }, "$nox_exception_pending", &.{.{ .ty = .l, .text = rt }});
    try self.qbeJnz(pend, exc_label, ok_label);
}

/// `.handle` parametresi için sınıf denetimi (`param_classes[i]` doluysa): `obj` beklenen sınıfın (ya da torununun) örneği değilse `ERR_INVALID_HANDLE` ile döner.
fn emitHandleTypeCheck(self: *Codegen, ex: HostExport, i: usize, obj: []const u8, rt: []const u8) CodegenError!void {
    if (i >= ex.param_classes.len or ex.param_classes[i].len == 0) return;
    const spec = try self.internFmtString(ex.param_classes[i]);
    const ok = try self.newTemp();
    try self.qbeCall(.{ .name = ok, .ty = .w }, "$nox_host_obj_is_type", &.{ .{ .ty = .l, .text = rt }, .{ .ty = .l, .text = obj }, .{ .ty = .l, .text = spec } });
    const bad_l = try self.newLabel("host_type_bad");
    const next_l = try self.newLabel("host_type_ok");
    try self.qbeJnz(ok, next_l, bad_l);
    try self.qbeLabel(bad_l);
    try emitLeave(self);
    try self.qbeRet(ERR_INVALID_HANDLE_RET);
    try self.qbeLabel(next_l);
}

pub fn genHostModuleEntry(self: *Codegen, mod: []const u8) CodegenError!void {
    resetFn(self);
    // nox_host_module_init_<mod>(ctx, err) — üst düzey kod da bellek yetersizliği bariyeri altında çalışır (UR-015).
    const init_sym = try std.fmt.allocPrint(self.allocator, "$nox_host_module_init_{s}", .{mod});
    const init_body = try std.fmt.allocPrint(self.allocator, "$nox_host_body_module_init_{s}", .{mod});
    const init_ps = [_]PDesc{ .{ .name = "%ctx", .ty = .l }, .{ .name = "%err", .ty = .l } };
    try emitGuardOuter(self, init_sym, init_body, &init_ps);
    try emitGuardBodyHeader(self, init_body, &init_ps);
    const rt = try emitCtxCheck(self);
    try self.qbeCall(null, "$nox_lib_init", &.{.{ .ty = .l, .text = rt }});
    const exc_l = try self.newLabel("host_init_exc");
    const ok_l = try self.newLabel("host_init_ok");
    try emitPendingCheck(self, rt, exc_l, ok_l);
    try self.qbeLabel(exc_l);
    const st = try self.newTemp();
    try self.qbeCall(.{ .name = st, .ty = .w }, "$nox_host_capture", &.{ .{ .ty = .l, .text = "%ctx" }, .{ .ty = .l, .text = "%err" } });
    try emitLeave(self);
    try self.qbeRet(st);
    try self.qbeLabel(ok_l);
    try emitLeave(self);
    try self.qbeRet("0");
    try self.qbeFuncEnd();

    resetFn(self);
    // nox_host_module_fini_<mod>(ctx)
    const fini_sym = try std.fmt.allocPrint(self.allocator, "$nox_host_module_fini_{s}", .{mod});
    try self.qbeFuncHeaderStart(null, fini_sym);
    try self.qbeFuncParam(.l, "%ctx", true);
    try self.qbeFuncHeaderEnd();
    const rt2 = try self.newTemp();
    try self.qbeCall(.{ .name = rt2, .ty = .l }, "$nox_host_enter", &.{.{ .ty = .l, .text = "%ctx" }});
    const none = try self.newTemp();
    try self.qbeOp2Imm(none, .w, "ceql", rt2, 0);
    const skip_l = try self.newLabel("host_fini_skip");
    const do_l = try self.newLabel("host_fini_do");
    try self.qbeJnz(none, skip_l, do_l);
    try self.qbeLabel(do_l);
    try self.qbeCall(null, "$nox_lib_fini", &.{.{ .ty = .l, .text = rt2 }});
    try emitLeave(self);
    try self.qbeRet(null);
    try self.qbeLabel(skip_l);
    try self.qbeRet(null);
    try self.qbeFuncEnd();
}

pub fn genHostExport(self: *Codegen, mod: []const u8, ex: HostExport) CodegenError!void {
    if (ex.is_async) return genHostAsyncExport(self, mod, ex);
    const ename_s = ex.export_name orelse ex.name;
    const sym = try std.fmt.allocPrint(self.allocator, "$nox_host_export_{s}_{s}", .{ mod, ename_s });
    const body_sym = try std.fmt.allocPrint(self.allocator, "$nox_host_body_{s}_{s}", .{ mod, ename_s });
    const descs = try hostParamDescs(self, ex, if (ex.ret != .none) &.{ "%out", "%err" } else &.{"%err"});
    try emitGuardOuter(self, sym, body_sym, descs);
    try emitGuardBodyHeader(self, body_sym, descs);

    const rt = try emitCtxCheck(self);

    // 1) `str` parametrelerinin UTF-8 doğrulaması (değer oluşturulmadan ÖNCE: erken dönüşte sızıntı olmaz).
    for (ex.params, 0..) |k, i| {
        if (k != .str) continue;
        const ok = try self.newTemp();
        try self.qbeCall(.{ .name = ok, .ty = .w }, "$nox_host_utf8_ok", &.{
            .{ .ty = .l, .text = try std.fmt.allocPrint(self.allocator, "%d{d}", .{i}) },
            .{ .ty = .l, .text = try std.fmt.allocPrint(self.allocator, "%n{d}", .{i}) },
        });
        const bad_l = try self.newLabel("host_utf8_bad");
        const next_l = try self.newLabel("host_utf8_ok");
        try self.qbeJnz(ok, next_l, bad_l);
        try self.qbeLabel(bad_l);
        try emitLeave(self);
        try self.qbeRet(ERR_UTF8_RET);
        try self.qbeLabel(next_l);
    }

    // 1b) `class` parametreleri: handle'lar ÖNCEDEN doğrulanır (geçersiz/sahte/başka bağlamın handle'ı → ERR_INVALID_HANDLE); nesneler BORÇLU geçer.
    var handle_objs: std.ArrayListUnmanaged([]const u8) = .empty;
    for (ex.params, 0..) |k, i| {
        if (k != .handle) {
            try handle_objs.append(self.allocator, "");
            continue;
        }
        const obj = try self.newTemp();
        try self.qbeCall(.{ .name = obj, .ty = .l }, "$nox_host_handle_obj", &.{
            .{ .ty = .l, .text = "%ctx" },
            .{ .ty = .l, .text = try std.fmt.allocPrint(self.allocator, "%a{d}", .{i}) },
        });
        const isnull = try self.newTemp();
        try self.qbeOp2Imm(isnull, .w, "ceql", obj, 0);
        const bad_l = try self.newLabel("host_handle_bad");
        const next_l = try self.newLabel("host_handle_ok");
        try self.qbeJnz(isnull, bad_l, next_l);
        try self.qbeLabel(bad_l);
        try emitLeave(self);
        try self.qbeRet(ERR_INVALID_HANDLE_RET);
        try self.qbeLabel(next_l);
        try emitHandleTypeCheck(self, ex, i, obj, rt);
        try handle_objs.append(self.allocator, obj);
    }

    // 2) Nox değerlerini kur: `str`/`bytes` kopyalanır (host belleği Nox'a ödünç verilmez); `bool` 0/1'e normalleştirilir (C ABI üst bitleri garanti etmez).
    var call_args: std.ArrayListUnmanaged(QbeArg) = .empty;
    try call_args.append(self.allocator, .{ .ty = .l, .text = rt });
    var owned: std.ArrayListUnmanaged([]const u8) = .empty; // çağrı sonrası bırakılacak `str` temp'leri
    for (ex.params, 0..) |k, i| {
        switch (k) {
            .int, .value => try call_args.append(self.allocator, .{ .ty = .l, .text = try std.fmt.allocPrint(self.allocator, "%a{d}", .{i}) }),
            .handle => try call_args.append(self.allocator, .{ .ty = .l, .text = handle_objs.items[i] }),
            .float => try call_args.append(self.allocator, .{ .ty = .d, .text = try std.fmt.allocPrint(self.allocator, "%a{d}", .{i}) }),
            .bool => {
                const masked = try self.newTemp();
                try self.qbeOp2Imm(masked, .w, "and", try std.fmt.allocPrint(self.allocator, "%a{d}", .{i}), 255);
                const norm = try self.newTemp();
                try self.qbeOp2Imm(norm, .w, "cnew", masked, 0);
                try call_args.append(self.allocator, .{ .ty = .w, .text = norm });
            },
            .str, .bytes => {
                const s = try self.newTemp();
                try self.qbeCall(.{ .name = s, .ty = .l }, "$nox_host_str_new", &.{
                    .{ .ty = .l, .text = rt },
                    .{ .ty = .l, .text = try std.fmt.allocPrint(self.allocator, "%d{d}", .{i}) },
                    .{ .ty = .l, .text = try std.fmt.allocPrint(self.allocator, "%n{d}", .{i}) },
                });
                try owned.append(self.allocator, s);
                try call_args.append(self.allocator, .{ .ty = .l, .text = s });
            },
            .none => return error.Unsupported,
        }
    }

    // 3) çağrı
    const fn_sym = try self.userFnSym(ex.name);
    const rty = qtypeOf(ex.ret);
    const result: ?[]const u8 = if (rty != null) try self.newTemp() else null;
    try self.qbeCall(if (result) |r| .{ .name = r, .ty = rty.? } else null, fn_sym, call_args.items);

    // 4) istisna?
    const exc_l = try self.newLabel("host_exc");
    const ok_l = try self.newLabel("host_ok");
    try emitPendingCheck(self, rt, exc_l, ok_l);

    try self.qbeLabel(exc_l);
    const st = try self.newTemp();
    try self.qbeCall(.{ .name = st, .ty = .w }, "$nox_host_capture", &.{ .{ .ty = .l, .text = "%ctx" }, .{ .ty = .l, .text = "%err" } });
    for (owned.items) |s| try self.qbeCall(null, "$nox_str_release", &.{ .{ .ty = .l, .text = rt }, .{ .ty = .l, .text = s } });
    try emitLeave(self);
    try self.qbeRet(st);

    // 5) başarı: sonucu `out`a yaz
    try self.qbeLabel(ok_l);
    var status: []const u8 = "0";
    if (result) |r| {
        switch (ex.ret) {
            .int, .value => try self.qbeStore(.l, r, "%out"),
            .handle => {
                // handle sahipliği (ARC +1) bağlam tablosuna geçer; tablo dolu/bellek yoksa nesne bırakılır ve ERR_NOMEM döner.
                const hh = try self.newTemp();
                try self.qbeCall(.{ .name = hh, .ty = .l }, "$nox_host_handle_new", &.{ .{ .ty = .l, .text = "%ctx" }, .{ .ty = .l, .text = r } });
                try self.qbeStore(.l, hh, "%out");
                const bad = try self.newTemp();
                try self.qbeOp2Imm(bad, .w, "ceql", hh, 0);
                const st3 = try self.newTemp();
                try self.qbeOp2Imm(st3, .w, "mul", bad, 2);
                status = st3;
            },
            .float => try self.qbeStore(.d, r, "%out"),
            .bool => try self.qbeStoreB(r, "%out"),
            .str, .bytes => {
                const st2 = try self.newTemp();
                try self.qbeCall(.{ .name = st2, .ty = .w }, "$nox_host_str_out", &.{ .{ .ty = .l, .text = r }, .{ .ty = .l, .text = "%out" } });
                try self.qbeCall(null, "$nox_str_release", &.{ .{ .ty = .l, .text = rt }, .{ .ty = .l, .text = r } });
                status = st2;
            },
            .none => {},
        }
    }
    for (owned.items) |s| try self.qbeCall(null, "$nox_str_release", &.{ .{ .ty = .l, .text = rt }, .{ .ty = .l, .text = s } });
    try emitLeave(self);
    try self.qbeRet(status);
    try self.qbeFuncEnd();
}

/// UR-011: `@export async def` — `nox_host_async_start_<modül>_<ad>(ctx, <parametreler>, on_done, user_data, *out_task, err)`.
/// Parametreler senkron sarmalayıcıyla AYNI doğrulanır/dönüştürülür; ama Nox işlevi çağrılmaz: dönüştürülen değerler 8 baytlık sözcükler olarak bir argüman bloğuna yazılır ve `nox_host_async_submit` ile işçiye verilir.
/// İşçi, `$nox_host_athunk_<modül>_<ad>(rt, argv)`yi çalıştırır: değerleri okur, Nox'un `Task[int]` dönen başlatma işlevini çağırır (`spawn` argümanları kendi sahipliğini alır), bu başlatma için ayrılan geçici kopyaları
/// (str/bytes kopyaları, sınıf nesnesi başvurusu) bırakır. Konteyner (`NoxHostValue`) parametreleri görev için çoğaltılır (görev bırakır). Başlatma hatası yalnızca durum kodudur (`*err` NULL'lanır).
fn genHostAsyncExport(self: *Codegen, mod: []const u8, ex: HostExport) CodegenError!void {
    const ename = ex.export_name orelse ex.name;
    const thunk_sym = try std.fmt.allocPrint(self.allocator, "$nox_host_athunk_{s}_{s}", .{ mod, ename });

    // ---- işçi tarafı: thunk ----
    resetFn(self);
    try self.qbeFuncHeaderStart(.l, thunk_sym);
    try self.qbeFuncParam(.l, "%rt", true);
    try self.qbeFuncParam(.l, "%argv", false);
    try self.qbeFuncHeaderEnd();
    var targs: std.ArrayListUnmanaged(QbeArg) = .empty;
    try targs.append(self.allocator, .{ .ty = .l, .text = "%rt" });
    var to_release: std.ArrayListUnmanaged(struct { name: []const u8, is_str: bool }) = .empty;
    for (ex.params, 0..) |k, i| {
        const addr = try self.newTemp();
        try self.qbeOp2Imm(addr, .l, "add", "%argv", @as(i64, @intCast(i)) * 8);
        const v = try self.newTemp();
        switch (k) {
            .float => try self.qbeLoad(v, .d, .d, addr),
            .bool => try self.qbeLoad(v, .w, .w, addr),
            .none => return error.Unsupported,
            else => try self.qbeLoad(v, .l, .l, addr),
        }
        const ty: types.QbeType = switch (k) {
            .float => .d,
            .bool => .w,
            else => .l,
        };
        try targs.append(self.allocator, .{ .ty = ty, .text = v });
        if (k == .str or k == .bytes) try to_release.append(self.allocator, .{ .name = v, .is_str = true });
        if (k == .handle) try to_release.append(self.allocator, .{ .name = v, .is_str = false });
    }
    const fn_sym = try self.userFnSym(ex.name);
    const task = try self.newTemp();
    try self.qbeCall(.{ .name = task, .ty = .l }, fn_sym, targs.items);
    for (to_release.items) |r| {
        if (r.is_str) {
            try self.qbeCall(null, "$nox_str_release", &.{ .{ .ty = .l, .text = "%rt" }, .{ .ty = .l, .text = r.name } });
        } else {
            try self.qbeCall(null, "$nox_host_obj_release", &.{ .{ .ty = .l, .text = "%rt" }, .{ .ty = .l, .text = r.name } });
        }
    }
    try self.qbeCall(null, "$nox_host_async_free_args", &.{.{ .ty = .l, .text = "%argv" }});
    try self.qbeRet(task);
    try self.qbeFuncEnd();

    // ---- host tarafı: başlatma sarmalayıcısı (UR-015 bariyeri altında; argüman kopyaları bağlamın ayırıcısını kullanır) ----
    const sym = try std.fmt.allocPrint(self.allocator, "$nox_host_async_start_{s}_{s}", .{ mod, ename });
    const body_sym = try std.fmt.allocPrint(self.allocator, "$nox_host_body_async_start_{s}_{s}", .{ mod, ename });
    const descs = try hostParamDescs(self, ex, &.{ "%on_done", "%ud", "%out_task", "%err" });
    try emitGuardOuter(self, sym, body_sym, descs);
    try emitGuardBodyHeader(self, body_sym, descs);

    const rt = try emitCtxCheck(self);
    try self.qbeCall(null, "$nox_host_clear_err", &.{.{ .ty = .l, .text = "%err" }});

    // 0) çıkış işaretçisi ve geri çağrı zorunlu
    for ([_][]const u8{ "%out_task", "%on_done" }) |p| {
        const isnull = try self.newTemp();
        try self.qbeOp2Imm(isnull, .w, "ceql", p, 0);
        const bad_l = try self.newLabel("host_async_arg_bad");
        const next_l = try self.newLabel("host_async_arg_ok");
        try self.qbeJnz(isnull, bad_l, next_l);
        try self.qbeLabel(bad_l);
        try emitLeave(self);
        try self.qbeRet(ERR_INVAL_RET);
        try self.qbeLabel(next_l);
    }

    // 1) str doğrulaması
    for (ex.params, 0..) |k, i| {
        if (k != .str) continue;
        const ok = try self.newTemp();
        try self.qbeCall(.{ .name = ok, .ty = .w }, "$nox_host_utf8_ok", &.{
            .{ .ty = .l, .text = try std.fmt.allocPrint(self.allocator, "%d{d}", .{i}) },
            .{ .ty = .l, .text = try std.fmt.allocPrint(self.allocator, "%n{d}", .{i}) },
        });
        const bad_l = try self.newLabel("host_utf8_bad");
        const next_l = try self.newLabel("host_utf8_ok");
        try self.qbeJnz(ok, next_l, bad_l);
        try self.qbeLabel(bad_l);
        try emitLeave(self);
        try self.qbeRet(ERR_UTF8_RET);
        try self.qbeLabel(next_l);
    }
    // 1b) handle ve değer handle'ları geçerli mi
    var handle_objs: std.ArrayListUnmanaged([]const u8) = .empty;
    for (ex.params, 0..) |k, i| {
        try handle_objs.append(self.allocator, "");
        if (k == .handle) {
            const obj = try self.newTemp();
            try self.qbeCall(.{ .name = obj, .ty = .l }, "$nox_host_handle_obj", &.{
                .{ .ty = .l, .text = "%ctx" },
                .{ .ty = .l, .text = try std.fmt.allocPrint(self.allocator, "%a{d}", .{i}) },
            });
            const isnull = try self.newTemp();
            try self.qbeOp2Imm(isnull, .w, "ceql", obj, 0);
            const bad_l = try self.newLabel("host_handle_bad");
            const next_l = try self.newLabel("host_handle_ok");
            try self.qbeJnz(isnull, bad_l, next_l);
            try self.qbeLabel(bad_l);
            try emitLeave(self);
            try self.qbeRet(ERR_INVALID_HANDLE_RET);
            try self.qbeLabel(next_l);
            try emitHandleTypeCheck(self, ex, i, obj, rt);
            handle_objs.items[i] = obj;
        } else if (k == .value) {
            const ok = try self.newTemp();
            try self.qbeCall(.{ .name = ok, .ty = .w }, "$nox_host_value_check", &.{
                .{ .ty = .l, .text = "%ctx" },
                .{ .ty = .l, .text = try std.fmt.allocPrint(self.allocator, "%a{d}", .{i}) },
            });
            const bad_l = try self.newLabel("host_value_bad");
            const next_l = try self.newLabel("host_value_ok");
            try self.qbeJnz(ok, next_l, bad_l);
            try self.qbeLabel(bad_l);
            try emitLeave(self);
            try self.qbeRet(ERR_INVALID_HANDLE_RET);
            try self.qbeLabel(next_l);
        }
    }
    // 2) argüman bloğu + değerleri yaz
    const argv = try self.newTemp();
    try self.qbeCall(.{ .name = argv, .ty = .l }, "$nox_host_async_args", &.{
        .{ .ty = .l, .text = "%ctx" },
        .{ .ty = .l, .text = try std.fmt.allocPrint(self.allocator, "{d}", .{ex.params.len}) },
    });
    {
        const isnull = try self.newTemp();
        try self.qbeOp2Imm(isnull, .w, "ceql", argv, 0);
        const bad_l = try self.newLabel("host_async_nomem");
        const next_l = try self.newLabel("host_async_mem_ok");
        try self.qbeJnz(isnull, bad_l, next_l);
        try self.qbeLabel(bad_l);
        try emitLeave(self);
        try self.qbeRet("2");
        try self.qbeLabel(next_l);
    }
    var owned_strs: std.ArrayListUnmanaged([]const u8) = .empty;
    var owned_objs: std.ArrayListUnmanaged([]const u8) = .empty;
    var owned_vals: std.ArrayListUnmanaged([]const u8) = .empty;
    for (ex.params, 0..) |k, i| {
        const addr = try self.newTemp();
        try self.qbeOp2Imm(addr, .l, "add", argv, @as(i64, @intCast(i)) * 8);
        const a = try std.fmt.allocPrint(self.allocator, "%a{d}", .{i});
        switch (k) {
            .int => try self.qbeStore(.l, a, addr),
            .float => try self.qbeStore(.d, a, addr),
            .bool => {
                const masked = try self.newTemp();
                try self.qbeOp2Imm(masked, .w, "and", a, 255);
                const norm = try self.newTemp();
                try self.qbeOp2Imm(norm, .w, "cnew", masked, 0);
                try self.qbeStore(.w, norm, addr);
            },
            .str, .bytes => {
                const s = try self.newTemp();
                try self.qbeCall(.{ .name = s, .ty = .l }, "$nox_host_str_new", &.{
                    .{ .ty = .l, .text = rt },
                    .{ .ty = .l, .text = try std.fmt.allocPrint(self.allocator, "%d{d}", .{i}) },
                    .{ .ty = .l, .text = try std.fmt.allocPrint(self.allocator, "%n{d}", .{i}) },
                });
                try owned_strs.append(self.allocator, s);
                try self.qbeStore(.l, s, addr);
            },
            .handle => {
                try self.qbeCall(null, "$nox_host_obj_retain", &.{.{ .ty = .l, .text = handle_objs.items[i] }});
                try owned_objs.append(self.allocator, handle_objs.items[i]);
                try self.qbeStore(.l, handle_objs.items[i], addr);
            },
            .value => {
                const d = try self.newTemp();
                try self.qbeCall(.{ .name = d, .ty = .l }, "$nox_host_value_dup", &.{ .{ .ty = .l, .text = "%ctx" }, .{ .ty = .l, .text = a } });
                try owned_vals.append(self.allocator, d);
                try self.qbeStore(.l, d, addr);
            },
            .none => return error.Unsupported,
        }
    }
    // 3) işçiye ver
    const st = try self.newTemp();
    try self.qbeCall(.{ .name = st, .ty = .w }, "$nox_host_async_submit", &.{
        .{ .ty = .l, .text = "%ctx" },
        .{ .ty = .l, .text = thunk_sym },
        .{ .ty = .l, .text = argv },
        .{ .ty = .l, .text = try std.fmt.allocPrint(self.allocator, "{d}", .{ex.params.len}) },
        .{ .ty = .l, .text = "%on_done" },
        .{ .ty = .l, .text = "%ud" },
        .{ .ty = .l, .text = "%out_task" },
    });
    const fail_l = try self.newLabel("host_async_fail");
    const ok_l = try self.newLabel("host_async_ok");
    try self.qbeJnz(st, fail_l, ok_l);
    try self.qbeLabel(fail_l);
    for (owned_strs.items) |s| try self.qbeCall(null, "$nox_str_release", &.{ .{ .ty = .l, .text = rt }, .{ .ty = .l, .text = s } });
    for (owned_objs.items) |o| try self.qbeCall(null, "$nox_host_obj_release", &.{ .{ .ty = .l, .text = rt }, .{ .ty = .l, .text = o } });
    for (owned_vals.items) |v| try self.qbeCall(null, "$nox_host_value_drop", &.{ .{ .ty = .l, .text = "%ctx" }, .{ .ty = .l, .text = v } });
    try self.qbeCall(null, "$nox_host_async_free_args", &.{.{ .ty = .l, .text = argv }});
    try emitLeave(self);
    try self.qbeRet(st);
    try self.qbeLabel(ok_l);
    try emitLeave(self);
    try self.qbeRet("0");
    try self.qbeFuncEnd();
}

/// UR-009: kapsayıcı adaptörleri (`host_adapt.zig`) sınıf örneklerini `extern def nox_hv_obj_<Sınıf>(h) -> Sınıf` / `nox_hv_new_obj_<Sınıf>(o: Sınıf) -> int` ile alır/verir: `extern def` sembol adı = Nox adı olduğundan
/// her sınıf için ince bir kısayol gerekir; ikisi de çalışma zamanının sınıf-bağımsız ilkellerine (`nox_hv_obj_take`/`nox_hv_new_obj`) devreder (ARC sözleşmesi: dönen sınıf nesnesi +1, parametre ödünç).
fn genHostClassStubs(self: *Codegen, cn: []const u8) CodegenError!void {
    resetFn(self);
    const take_sym = try std.fmt.allocPrint(self.allocator, "$nox_hv_obj_{s}", .{cn});
    try self.qbeFuncHeaderStart(.l, take_sym);
    try self.qbeFuncParam(.l, "%rt", true);
    try self.qbeFuncParam(.l, "%h", false);
    try self.qbeFuncHeaderEnd();
    const r1 = try self.newTemp();
    try self.qbeCall(.{ .name = r1, .ty = .l }, "$nox_hv_obj_take", &.{ .{ .ty = .l, .text = "%rt" }, .{ .ty = .l, .text = "%h" } });
    try self.qbeRet(r1);
    try self.qbeFuncEnd();

    resetFn(self);
    const new_sym = try std.fmt.allocPrint(self.allocator, "$nox_hv_new_obj_{s}", .{cn});
    try self.qbeFuncHeaderStart(.l, new_sym);
    try self.qbeFuncParam(.l, "%rt", true);
    try self.qbeFuncParam(.l, "%o", false);
    try self.qbeFuncHeaderEnd();
    const r2 = try self.newTemp();
    try self.qbeCall(.{ .name = r2, .ty = .l }, "$nox_hv_new_obj", &.{ .{ .ty = .l, .text = "%rt" }, .{ .ty = .l, .text = "%o" } });
    try self.qbeRet(r2);
    try self.qbeFuncEnd();
}

/// `generateModule`nin `registerFunc` geçişinden SONRA, işlev gövdeleri üretilmeden ÖNCE çağrılır (bkz. `ffi_callback.zig`nin aynı konumu).
pub fn genHostAbi(self: *Codegen, opts: codegen.HostAbiOpts) CodegenError!void {
    try genHostModuleEntry(self, opts.module_name);
    for (opts.classes) |cn| try genHostClassStubs(self, cn);
    for (opts.exports) |ex| try genHostExport(self, opts.module_name, ex);
}
