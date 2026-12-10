//! WASM'da `nox.process` (spec §3.359): alt süreç çalıştırma bir HOST yeteneğidir (bit 2). `wasm32-freestanding --asyncify` + host `process` sağlayıcısı (Node: `child_process.spawn`, kabuksuz)
//! varsa gerçek çalıştırma; aksi halde `Command.run()` "could not run the process" ile `ProcessError` verir. `nox_process_*` imzaları `process.zig` ile BİREBİR aynıdır. İstek kaydı:
//! kind 13, `method` = program, `url` = çalışma dizini, `body` = argümanlar (NUL ayraçlı), `arg` = zaman aşımı (ms); yanıt: `status` = çıkış kodu (sinyal = -1), gövde = stdout, başlık alanı = stderr.

const std = @import("std");
const wasm_options = @import("wasm_options");
const str_mod = @import("../str.zig");
const shim_util = @import("shim_util.zig");
const abi_layout = @import("abi_layout");

const enabled = @import("../wasm_host.zig").is_freestanding_wasm and wasm_options.asyncify and !wasm_options.threads;
const fetch = if (enabled) @import("http_fetch.zig") else struct {};

const gpa = std.heap.page_allocator;
const FIELD_SLOT_SIZE = abi_layout.FIELD_SLOT_SIZE;

const Out = struct {
    ok: bool = false,
    status: i64 = -1,
    stdout: []u8 = &.{},
    stderr: []u8 = &.{},
};

export fn nox_process_run_raw(rt: ?*anyopaque, program: ?[*:0]const u8, args: ?*anyopaque, cwd: ?[*:0]const u8, timeout_ms: i64) callconv(.c) ?*anyopaque {
    return runImpl(rt, program, args, cwd, timeout_ms, null);
}

/// v2.2.188 `Command.env`: çiftler (`[k0, v0, ...]`) isteğin `headers` alanında NUL ayraçlı (`k0\0v0\0k1\0v1`) taşınır; host sağlayıcısı (`proc.run`un 5. argümanı) bunları
/// çocuğun ortamına ebeveynin ortamının üzerine ekler (Node `nodeProcess`: `spawn(..., { env: { ...process.env, ...env } })`).
export fn nox_process_run_env_raw(rt: ?*anyopaque, program: ?[*:0]const u8, args: ?*anyopaque, cwd: ?[*:0]const u8, timeout_ms: i64, env_pairs: ?*anyopaque) callconv(.c) ?*anyopaque {
    return runImpl(rt, program, args, cwd, timeout_ms, env_pairs);
}

/// v2.2.189 `Command.status()`: wasm'da stdio mirası yok (host sağlayıcısı çıktıyı tamponlar); çalıştırılamadı sayılır (`ProcessError`).
export fn nox_process_status_raw(rt: ?*anyopaque, program: ?[*:0]const u8, args: ?*anyopaque, cwd: ?[*:0]const u8, env_pairs: ?*anyopaque) callconv(.c) ?*anyopaque {
    _ = rt;
    _ = program;
    _ = args;
    _ = cwd;
    _ = env_pairs;
    const out = gpa.create(Out) catch return null;
    out.* = .{};
    return out;
}

/// v2.2.202 `Command.start()`: bu hedefte süreç başlatılamaz — `ok=false` tutamaç (Nox `Child.wait()` `ProcessError` verir).
export fn nox_process_start_raw(rt: ?*anyopaque, program: ?[*:0]const u8, args: ?*anyopaque, cwd: ?[*:0]const u8, timeout_ms: i64, env_pairs: ?*anyopaque) callconv(.c) ?*anyopaque {
    _ = rt;
    _ = program;
    _ = args;
    _ = cwd;
    _ = timeout_ms;
    _ = env_pairs;
    const out = gpa.create(Out) catch return null;
    out.* = .{};
    return out;
}

export fn nox_process_wait_raw(h: ?*anyopaque) callconv(.c) void {
    _ = h;
}

fn joinNul(out: *std.ArrayListUnmanaged(u8), list: ?*anyopaque) bool {
    const a = list orelse return true;
    const bytes: [*]u8 = @ptrCast(a);
    const count: usize = @intCast(@as(*align(1) i64, @ptrCast(bytes)).*);
    var i: usize = 0;
    while (i < count) : (i += 1) {
        const addr: usize = @intCast(@as(u64, @bitCast(@as(*align(1) i64, @ptrCast(abi_layout.listData(bytes) + FIELD_SLOT_SIZE * i)).*)));
        const p: [*:0]const u8 = @ptrFromInt(addr);
        if (i > 0) out.append(gpa, 0) catch return false;
        out.appendSlice(gpa, str_mod.nox_str_slice(p)) catch return false;
    }
    return true;
}

fn runImpl(rt: ?*anyopaque, program: ?[*:0]const u8, args: ?*anyopaque, cwd: ?[*:0]const u8, timeout_ms: i64, env_pairs: ?*anyopaque) ?*anyopaque {
    _ = rt;
    const out = gpa.create(Out) catch return null;
    out.* = .{};
    if (comptime !enabled) return out;
    if (!fetch.processAvailable()) return out;
    const prog = str_mod.nox_str_slice(program orelse return out);
    // Argümanlar NUL ile ayrılır (Nox `str` değerleri NUL içeremez).
    var joined: std.ArrayListUnmanaged(u8) = .empty;
    defer joined.deinit(gpa);
    if (!joinNul(&joined, args)) return out;
    var env_text: std.ArrayListUnmanaged(u8) = .empty;
    defer env_text.deinit(gpa);
    if (!joinNul(&env_text, env_pairs)) return out;
    const cwd_s: []const u8 = if (cwd) |c| str_mod.nox_str_slice(c) else "";
    const req = fetch.submit(.{ .kind = .proc_run, .method = prog, .url = cwd_s, .body = joined.items, .headers_text = env_text.items, .timeout_ms = timeout_ms }, false) orelse return out;
    const resp = fetch.waitFor(req) orelse return out;
    defer fetch.responseFree(resp);
    if (!resp.ok) return out;
    out.stdout = gpa.dupe(u8, resp.body) catch return out;
    out.stderr = gpa.dupe(u8, resp.headers) catch {
        gpa.free(out.stdout);
        out.stdout = &.{};
        return out;
    };
    out.status = resp.status;
    out.ok = true;
    return out;
}

fn outOf(h: ?*anyopaque) ?*Out {
    return @ptrCast(@alignCast(h orelse return null));
}

export fn nox_process_output_ok_raw(h: ?*anyopaque) callconv(.c) i64 {
    const o = outOf(h) orelse return 0;
    return if (o.ok) 1 else 0;
}

export fn nox_process_output_status_raw(h: ?*anyopaque) callconv(.c) i64 {
    const o = outOf(h) orelse return -1;
    return o.status;
}

export fn nox_process_output_stdout_raw(rt: ?*anyopaque, h: ?*anyopaque) callconv(.c) ?[*:0]u8 {
    const o = outOf(h) orelse return shim_util.dupeToNoxStr(rt, "");
    return shim_util.dupeToNoxStr(rt, o.stdout);
}

export fn nox_process_output_stderr_raw(rt: ?*anyopaque, h: ?*anyopaque) callconv(.c) ?[*:0]u8 {
    const o = outOf(h) orelse return shim_util.dupeToNoxStr(rt, "");
    return shim_util.dupeToNoxStr(rt, o.stderr);
}

export fn nox_process_output_free_raw(h: ?*anyopaque) callconv(.c) void {
    const o = outOf(h) orelse return;
    if (o.stdout.len > 0) gpa.free(o.stdout);
    if (o.stderr.len > 0) gpa.free(o.stderr);
    gpa.destroy(o);
}

// v2.8.2 `nox.process.launch`: bu hedefte canlı süreç başlatılamaz — `null` tutamaç (Nox `launch()` `ProcessError` verir); diğerleri etkisiz.
export fn nox_process_spawn_raw(rt: ?*anyopaque, program: ?[*:0]const u8, args: ?*anyopaque, cwd: ?[*:0]const u8, timeout_ms: i64, env_pairs: ?*anyopaque) callconv(.c) ?*anyopaque {
    _ = rt;
    _ = program;
    _ = args;
    _ = cwd;
    _ = timeout_ms;
    _ = env_pairs;
    return null;
}

export fn nox_process_proc_pid_raw(h: ?*anyopaque) callconv(.c) i64 {
    _ = h;
    return -1;
}

export fn nox_process_proc_kill_raw(h: ?*anyopaque) callconv(.c) void {
    _ = h;
}

export fn nox_process_proc_try_wait_raw(h: ?*anyopaque) callconv(.c) i64 {
    _ = h;
    return -1;
}

export fn nox_process_proc_wait_raw(h: ?*anyopaque) callconv(.c) i64 {
    _ = h;
    return -1;
}

export fn nox_process_proc_read_raw(rt: ?*anyopaque, h: ?*anyopaque, which: i64, n: i64) callconv(.c) ?[*:0]u8 {
    _ = h;
    _ = which;
    _ = n;
    return shim_util.dupeToNoxStr(rt, "");
}

export fn nox_process_proc_free_raw(h: ?*anyopaque) callconv(.c) void {
    _ = h;
}
