//! noxc-nightly Aşama 3.14: Nox tip denetleyicisi (`selfhost/typecheck.nox`) → Zig codegen (`frontend.Analysis` + `ast.Module`) serileştirme köprüsü.
//! YALNIZCA `build_options.nightly` altında derlenir; normal `noxc` ve `compiler/codegen_qbe/*` bu dosyadan habersizdir.

const std = @import("std");
const ast = @import("parser/ast.zig");
const ast_flat = @import("parser/ast_flat.zig");
const ast_unflat = @import("parser/ast_unflat.zig");
const checker = @import("typecheck/checker.zig");
const frontend = @import("frontend.zig");
const glue = @import("selfhost_glue.zig");
const report_sink = @import("report_sink.zig");

pub const MAGIC: i64 = 826277889; // 0x31400001

pub const BridgeOut = struct {
    module: ast.Module,
    analysis: frontend.Analysis,
};

const MetaReader = struct {
    meta: []const i64,
    sb: []const u8,
    src: []const u8,
    cur: usize = 0,

    fn next(self: *MetaReader) !i64 {
        if (self.cur >= self.meta.len) return error.InvalidBridgeMeta;
        const v = self.meta[self.cur];
        self.cur += 1;
        return v;
    }

    fn nextUsize(self: *MetaReader) !usize {
        const v = try self.next();
        if (v < 0) return error.InvalidBridgeMeta;
        return @intCast(v);
    }

    fn nextStr(self: *MetaReader) ![]const u8 {
        const x = try self.next();
        const y = try self.next();
        if (y <= 0) return "";
        const len: usize = @intCast(y);
        if (x >= 0) {
            const s: usize = @intCast(x);
            const e: usize = @intCast(y);
            if (e > self.src.len or e < s) return error.InvalidBridgeMeta;
            return self.src[s..e];
        } else {
            const off: usize = @intCast(-x - 1);
            if (off + len > self.sb.len) return error.InvalidBridgeMeta;
            return self.sb[off .. off + len];
        }
    }
};

pub fn analyzeNox(
    a: std.mem.Allocator,
    nrt: glue.Runtime,
    flat: ast_flat.Flat,
    src: []const u8,
    cfg: frontend.Config,
    sink: report_sink.Sink,
) !BridgeOut {
    const tapi = nrt.types();
    const api = nrt.check();
    _ = tapi.reset();
    nrt.loadAst(flat, src);
    const b_val: i64 = if (cfg.backend == .llvm) 1 else 0;
    const p_val: i64 = @intFromEnum(cfg.profile);
    const mob_val: i64 = @intFromEnum(frontend.mobileMaskOf(cfg.hosted_info));
    const wasm_val = if (cfg.hosted_info) |ht| ht.wasm else false;
    const wasm_fs_val = if (cfg.hosted_info) |ht| ht.wasm_freestanding else false;
    // `--deny-capability`: Zig `Checker.denyCapabilities` ile aynı ayrıştırma ve hata iletisi (`frontend.analyze`); bit = `Capability` enum sırası (Nox `cap_from_name`).
    var deny_parse = checker.Checker.init(a);
    deny_parse.denyCapabilities(cfg.deny_capabilities) catch {
        sink.print("unknown capability in --deny-capability / NOX_DENY_CAPABILITY: '{s}' (valid: filesystem|fs, network|net, clock, entropy|random, threads, process, shared_memory|shm, libc_math, dynamic_code|dynamic)\n", .{cfg.deny_capabilities});
        return error.BuildFailed;
    };
    api.setConfig(b_val, p_val, mob_val, wasm_val, wasm_fs_val, @intCast(deny_parse.denied_capabilities));

    const status = api.checkLoadedBridge(flat.body_start, flat.body_len, flat.exp_start, flat.exp_len);
    if (status == 1) {
        // `frontend.analyze` ile aynı çıktı. Nox (text 0/1) Zig `checker.check`i taklit eder: `checkModule` fırlattıysa birincil = fırlatılan hata (öncesinde kaydedilen tanılar ayrı),
        // fırlatmadıysa birincil = ilk tanı. Fırlatma → yalnız birincil basılır; aksi halde tüm tanı listesi.
        const pcode = try api.text(a, 0, 0);
        const pmsg = try api.text(a, 1, 0);
        const thrown = pcode.len > 0 and (api.diagN() == 0 or
            !std.mem.eql(u8, pcode, try api.text(a, 2, 0)) or !std.mem.eql(u8, pmsg, try api.text(a, 3, 0)));
        if (thrown) {
            sink.print("type error ({s}): {s}\n", .{ pcode, if (pmsg.len > 0) pmsg else "(no message)" });
            return error.BuildFailed;
        }
        const dn = api.diagN();
        var di: i64 = 0;
        while (di < dn) : (di += 1) {
            const code = try api.text(a, 2, di);
            const msg = try api.text(a, 3, di);
            sink.print("type error ({s}): {s}\n", .{ code, msg });
        }
        return error.BuildFailed;
    }
    if (status == 2) return error.Unsupported;
    if (status != 0) return error.InternalError;

    const n_vec = api.astVec(0);
    const l_vec = api.astVec(1);
    const sb_i64 = api.astVec(2);
    const sp_ids = api.astVec(3);
    const sp_vals = api.astVec(4);
    const meta_vec = api.astVec(5);

    const sb = try a.alloc(u8, sb_i64.len);
    for (sb_i64, 0..) |b, i| sb[i] = @intCast(b);

    const sp_len = @min(sp_ids.len, sp_vals.len);
    const sp = try a.alloc(i64, sp_len * 2);
    for (0..sp_len) |i| {
        sp[i * 2] = sp_ids[i];
        sp[i * 2 + 1] = sp_vals[i];
    }

    var mr = MetaReader{ .meta = meta_vec, .sb = sb, .src = src };
    if ((try mr.next()) != MAGIC) return error.InvalidBridgeMeta;

    const out_body_start = try mr.next();
    const out_body_len = try mr.next();
    const out_exp_start = try mr.next();
    const out_exp_len = try mr.next();

    // 1. instantiations (FuncDef id'leri)
    const inst_fn_cnt = try mr.nextUsize();
    const inst_fd_ids = try a.alloc(i64, inst_fn_cnt);
    for (inst_fd_ids) |*id| id.* = try mr.next();

    // 2. generic_names
    const gfn_cnt = try mr.nextUsize();
    const generic_names = try a.alloc([]const u8, gfn_cnt);
    for (generic_names) |*s| s.* = try mr.nextStr();

    // 3. class_instantiations (ClassDef id'leri)
    const inst_cd_cnt = try mr.nextUsize();
    const inst_cd_ids = try a.alloc(i64, inst_cd_cnt);
    for (inst_cd_ids) |*id| id.* = try mr.next();

    // 4. generic_class_names
    const gcls_cnt = try mr.nextUsize();
    const generic_class_names = try a.alloc([]const u8, gcls_cnt);
    for (generic_class_names) |*s| s.* = try mr.nextStr();

    // 5. closure_infos (capture sırası Zig StringHashMapUnmanaged.keyIterator sırasıyla hizalanır)
    var closure_infos: std.StringHashMapUnmanaged([]const []const u8) = .empty;
    const clos_cnt = try mr.nextUsize();
    for (0..clos_cnt) |_| {
        const key = try mr.nextStr();
        const cap_n = try mr.nextUsize();
        var cap_set: std.StringHashMapUnmanaged(void) = .empty;
        for (0..cap_n) |_| try cap_set.put(a, try mr.nextStr(), {});
        const caps = try a.alloc([]const u8, cap_set.count());
        var cap_it = cap_set.keyIterator();
        var ci_idx: usize = 0;
        while (cap_it.next()) |ck_p| : (ci_idx += 1) caps[ci_idx] = ck_p.*;
        try closure_infos.put(a, key, caps);
    }

    // 6. defer_synthetic_names (node_id -> name; decodeModule içinde pointer adresine çevrilir)
    var defer_node_map: std.AutoHashMapUnmanaged(i64, []const u8) = .empty;
    const def_cnt = try mr.nextUsize();
    for (0..def_cnt) |_| {
        const nid = try mr.next();
        const nm = try mr.nextStr();
        try defer_node_map.put(a, nid, nm);
    }

    var state = checker.Checker.init(a);

    // 7. from_imports
    const fimp_cnt = try mr.nextUsize();
    for (0..fimp_cnt) |_| {
        const loc = try mr.nextStr();
        const mng = try mr.nextStr();
        try state.from_imports.put(a, loc, mng);
    }

    // 8. functions_used_as_value (StringHashMapUnmanaged sırası frontend.analyze ile birebir eşleşsin)
    const fnv_cnt = try mr.nextUsize();
    for (0..fnv_cnt) |_| {
        try state.functions_used_as_value.put(a, try mr.nextStr(), {});
    }
    var fnv_list: std.ArrayListUnmanaged([]const u8) = .empty;
    var fnv_it = state.functions_used_as_value.keyIterator();
    while (fnv_it.next()) |k| try fnv_list.append(a, k.*);
    const functions_used_as_value = fnv_list.items;

    // 9. module_aliases
    const al_cnt = try mr.nextUsize();
    for (0..al_cnt) |_| {
        const al_name = try mr.nextStr();
        const seg_n = try mr.nextUsize();
        const segs = try a.alloc([]const u8, seg_n);
        for (segs) |*sg| sg.* = try mr.nextStr();
        try state.module_aliases.put(a, al_name, segs);
    }

    // 10. decorated_functions
    const dec_cnt = try mr.nextUsize();
    for (0..dec_cnt) |_| {
        const fn_name = try mr.nextStr();
        const dec_name = try mr.nextStr();
        const ret_ty = try mr.nextStr();
        const kind: u8 = @intCast(try mr.next());
        const owner = try mr.nextStr();
        const is_hdl = (try mr.next()) != 0;
        const an = try mr.nextUsize();
        const args = try a.alloc(checker.DecoratorArg, an);
        for (args) |*da| {
            const tag = try mr.next();
            da.* = switch (tag) {
                0 => .{ .string = try mr.nextStr() },
                1 => .{ .int = try mr.next() },
                2 => .{ .boolean = (try mr.next()) != 0 },
                else => blk: {
                    const ln = try mr.nextUsize();
                    const ls = try a.alloc([]const u8, ln);
                    for (ls) |*item| item.* = try mr.nextStr();
                    break :blk .{ .list_str = ls };
                },
            };
        }
        const pn = try mr.nextUsize();
        const params = try a.alloc(checker.ParamMeta, pn);
        for (params) |*pm| {
            pm.* = .{ .name = try mr.nextStr(), .type_name = try mr.nextStr() };
        }
        try state.decorated_functions.append(a, .{
            .func_name = fn_name,
            .decorator_name = dec_name,
            .args = args,
            .params = params,
            .return_type = ret_ty,
            .kind = kind,
            .owner = owner,
            .is_handler_shaped = is_hdl,
        });
    }

    // 11. callback_targets (StringHashMapUnmanaged sırası frontend.analyze ile birebir eşleşsin)
    const cb_cnt = try mr.nextUsize();
    for (0..cb_cnt) |_| {
        try state.callback_targets.put(a, try mr.nextStr(), {});
    }
    var cb_list: std.ArrayListUnmanaged([]const u8) = .empty;
    var cb_it = state.callback_targets.keyIterator();
    while (cb_it.next()) |k| try cb_list.append(a, k.*);
    const callback_targets = cb_list.items;

    // 12. resolved_bases
    var resolved_bases: std.StringHashMapUnmanaged([]const u8) = .empty;
    const rb_cnt = try mr.nextUsize();
    for (0..rb_cnt) |_| {
        const cls_nm = try mr.nextStr();
        const base_nm = try mr.nextStr();
        try resolved_bases.put(a, cls_nm, base_nm);
    }

    // 13. class_ctors
    const ctor_cnt = try mr.nextUsize();
    for (0..ctor_cnt) |_| {
        const cnm = try mr.nextStr();
        const pn = try mr.nextUsize();
        const params = try a.alloc(checker.ParamMeta, pn);
        for (params) |*pm| {
            pm.* = .{ .name = try mr.nextStr(), .type_name = try mr.nextStr() };
        }
        try state.class_ctors.append(a, .{ .class_name = cnm, .params = params });
    }

    // Düz-dizi AST'yi çöz (modül + instantiations + class_instantiations, ortak Dec ile)
    var expr_spans: std.AutoHashMapUnmanaged(usize, @import("span.zig").Span) = .empty;
    var dec_res = try ast_unflat.decodeModule(
        a,
        n_vec,
        l_vec,
        sb,
        sp,
        src,
        out_body_start,
        out_body_len,
        out_exp_start,
        out_exp_len,
        &expr_spans,
        &defer_node_map,
        &state.defer_synthetic_names,
    );
    for (inst_fd_ids) |fid| {
        try state.instantiations.append(a, try dec_res.dec.decodeFuncDef(fid));
    }
    for (inst_cd_ids) |cid| {
        try state.class_instantiations.append(a, try dec_res.dec.decodeClassDef(cid));
    }
    dec_res.module.expr_spans = expr_spans;

    return .{
        .module = dec_res.module,
        .analysis = .{
            .state = state,
            .generic_names = generic_names,
            .functions_used_as_value = functions_used_as_value,
            .callback_targets = callback_targets,
            .resolved_bases = resolved_bases,
            .generic_class_names = generic_class_names,
            .closure_infos = closure_infos,
        },
    };
}
