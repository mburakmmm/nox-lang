//! `nox.process` Zig kabuğu — bkz. proje belleği "4 yeni stdlib modülü"
//! planı. `std.process.run` (Zig 0.16'nın `std.Io`-parametreli API'si,
//! `compiler/main.zig`nin qbe/cc/`noxc run` İçin KULLANDIĞI AYNI API)
//! ÜZERİNE kurulu — spawn+argv/cwd/timeout+stdout/stderr yakalama+wait
//! TEK bir çağrıda.
//!
//! **Fiber-uyumlu bekleme** (`http_client.zig`nin `doRequest`ıYLA
//! BİREBİR AYNI desen, bkz. onun belge notu): `std.process.run` GERÇEK
//! bir arka plan OS iş parçacığında (`std.Thread.spawn`) çalıştırılır —
//! ÇAĞIRAN taraf bir "tamamlanma pipe'ı" (self-pipe) üzerinden bekler,
//! bir Nox FIBER İÇİNDEYSEK `bridge.currentFiberScheduler`/`nonBlockingRead`
//! İLE (zamanlayıcıyı KİLİTLEMEDEN, BAŞKA fiber'lar İLERLEYEBİLİR),
//! DEĞİLSEK sıradan bloklayan bir `read()` İLE. `sharedClientIo()`
//! (`http_client.zig`) YENİDEN KULLANILIR — AYRI bir `std.Io.Threaded`
//! havuzu GEREKMEZ.
//!
//! **v1 kapsamı (bilinçli)**: SADECE `Command.run()`in TEK, bloklayan
//! (fiber-uyumlu) çağrısı — canlı bir `Process` tutamacı/`kill()`/stdin
//! STREAMING YOK (zaman aşımı DIŞINDA). Ortam değişkenleri İçin AYRI bir
//! `.env()` API'si de YOK — çocuk süreç ebeveynin ortamının ANLIK GÖRÜNTÜSÜNÜ alır
//! (`snapshotEnv`; v2.2.0-rc.2'ye kadar paylaşılan `Io` boş ortamlı olduğundan çocuk `PATH`/`HOME` almıyordu),
//! bu yüzden `nox.os.set_var(...)` `Command(...).run()`DAN ÖNCE
//! çağrılması YETERLİDİR (AYRI bir mekanizma İCAT ETMEYE gerek YOK).
//!
//! `containsNul` — `http_client.zig`nin AYNI savunması (bkz. onun belge
//! notu): bir alt sürecin stdout/stderr'i GÖMÜLÜ bir NUL bayt İçerirse
//! (Nox string'leri NUL-sonlandırmalı OLDUĞUNDAN temsil EDİLEMEZ) `Output`
//! "başarısız" sayılır (`ok=false`) — TAMAMEN ikili/rastgele çıktı üreten
//! süreçler v1 kapsamı DIŞI, metin-tabanlı CLI araçları (git/ls/echo/...)
//! İçin sorun DEĞİL.

const std = @import("std");
const builtin = @import("builtin");
const posix = std.posix;
const asap = @import("../alloc/asap.zig");
const arc = @import("../alloc/arc.zig");
const http_client = @import("http_client.zig");
const bridge = @import("../async_rt/bridge.zig");
const io_mod = @import("../async_rt/io.zig");
const abi_layout = @import("abi_layout");
const str_mod = @import("../str.zig");

const dupeToNoxStr = http_client.dupeToNoxStr;
const CompletionFd = @import("../async_rt/completion_pipe.zig").Fd;
const FIELD_SLOT_SIZE = abi_layout.FIELD_SLOT_SIZE;

fn containsNul(s: []const u8) bool {
    return std.mem.indexOfScalar(u8, s, 0) != null;
}

/// Windows `CreateProcess` `/tmp`yi geçerli bir dizin saymaz. Golden
/// sözleşmesi mutlak POSIX yolunu geçerli sürücünün köküne bağlar:
/// `/tmp` → `X:\tmp`.
fn windowsCwd(allocator: std.mem.Allocator, path: []const u8) ![]u8 {
    if (comptime builtin.os.tag != .windows) return allocator.dupe(u8, path);
    if (!(path.len > 0 and (path[0] == '/' or path[0] == '\\'))) return allocator.dupe(u8, path);
    const k = struct {
        extern "kernel32" fn GetCurrentDirectoryA(nBufferLength: u32, lpBuffer: [*]u8) callconv(.c) u32;
    };
    var drive_buf: [260]u8 = undefined;
    const n = k.GetCurrentDirectoryA(drive_buf.len, &drive_buf);
    const drive: u8 = if (n >= 2 and drive_buf[1] == ':') drive_buf[0] else 'C';
    const out = try allocator.alloc(u8, 2 + path.len);
    out[0] = drive;
    out[1] = ':';
    for (path, 0..) |c, i| out[2 + i] = if (c == '/') '\\' else c;
    return out;
}

/// `list[str]` argümanının HAM payload'ını (bkz. `strings.zig`nin
/// `nox_strings_join_raw`ıYLA AYNI düzen: [8 bayt count][8 baytlık
/// işaretçi yuvası]*count) okuyup HER elemanın KENDİ (ebeveynden
/// BAĞIMSIZ) bir kopyasını üretir — arka plan iş parçacığı çalışırken
/// orijinal Nox listesi serbest bırakılsa/değişse BİLE GÜVENLİDİR
/// (`http_client.zig`nin `copyHeaders`iYLE AYNI gerekçe).
fn copyStrList(gpa: std.mem.Allocator, list_ptr: ?*anyopaque) ![][:0]u8 {
    const bytes: [*]u8 = @ptrCast(list_ptr orelse return &.{});
    const count: usize = @intCast(@as(*align(1) i64, @ptrCast(bytes)).*);
    if (count == 0) return &.{};
    var out = try gpa.alloc([:0]u8, count);
    errdefer gpa.free(out);
    var i: usize = 0;
    errdefer for (out[0..i]) |s| gpa.free(s);
    while (i < count) : (i += 1) {
        const addr: usize = @bitCast(@as(*align(1) i64, @ptrCast(abi_layout.listData(bytes) + FIELD_SLOT_SIZE * i)).*);
        const p: [*:0]const u8 = @ptrFromInt(addr);
        out[i] = try gpa.dupeZ(u8, str_mod.nox_str_slice(p));
    }
    return out;
}

/// Çağıran iş parçacığında, çocuk başlamadan HEMEN ÖNCE ebeveynin ortamının anlık görüntüsü (`nox.os.set_var` ile yapılan değişiklikler dahil). Eskiden `std.process.run`a `environ_map = null` verilip
/// çocuğun ebeveyni miras alacağı varsayılıyordu; oysa paylaşılan `std.Io.Threaded` BOŞ bir ortamla kuruludur: çocuk `PATH`/`HOME`/`USERPROFILE` olmadan çalışıyordu (Windows'ta `noxc run` çocuğu
/// `zig`/`cc`yi bulamayıp `FileNotFound` veriyordu, VAULT 1.5). `null`: görüntü alınamadı (wasm/freestanding ya da bellek) — eski davranışa düşülür.
fn snapshotEnv(gpa: std.mem.Allocator) ?std.process.Environ.Map {
    if (comptime builtin.cpu.arch.isWasm() or builtin.os.tag == .freestanding or builtin.os.tag == .wasi) return null;
    const env: std.process.Environ = if (comptime builtin.os.tag == .windows)
        .{ .block = .global }
    else
        .{ .block = .{ .slice = std.mem.span(std.c.environ) } };
    return env.createMap(gpa) catch null;
}

const RunCtx = struct {
    allocator: std.mem.Allocator,
    argv: [][:0]u8,
    cwd: ?[]u8,
    /// Ebeveyn ortamının anlık görüntüsü (`snapshotEnv`); `null` ise `std.process.run` varsayılanı.
    env: ?std.process.Environ.Map = null,
    timeout_ms: i64,
    write_fd: posix.fd_t,
    /// v2.2.189 `Command.status()`: stdio ebeveynden miras alınır (çıktı yakalanmaz), yalnız çıkış kodu döner.
    inherit: bool = false,
    /// v2.2.202 `Command.start()`: tamamlanma borusunun okuma ucu; `null` = beklendi (ya da hiç beklenmeyecek, `run`/`status`).
    pending_read: ?CompletionFd = null,

    ok: bool = false,
    status: i64 = -1,
    stdout: []u8 = &.{},
    stderr: []u8 = &.{},

    fn destroyOwned(self: *RunCtx) void {
        if (self.env) |*m| m.deinit();
        for (self.argv) |a| self.allocator.free(a);
        if (self.argv.len > 0) self.allocator.free(self.argv);
        if (self.cwd) |c| self.allocator.free(c);
        if (self.stdout.len > 0) self.allocator.free(self.stdout);
        if (self.stderr.len > 0) self.allocator.free(self.stderr);
    }
};

fn workerThreadFn(ctx: *RunCtx) void {
    const write_fd = ctx.write_fd;
    defer {
        http_client.signalSelfPipe(write_fd);
        http_client.closeFd(write_fd);
    }

    // Program adı (`/` içermeyen) PATH'te aranır: Zig `Threaded` bunu KENDİ `environ`undan okur. Ortak `global_single_threaded` örneğinin ortamı boştur
    // (varsayılan `/usr/bin:/bin`e düşülürdü: `zig`/Homebrew araçları "bulunamadı" — selfhost 5.1a-2'de bulundu). POSIX'te her çalıştırma, ebeveynin
    // GÜNCEL ortamıyla (set_var dahil) kurulmuş yerel bir `Threaded` kullanır; wasm/Windows'ta eski yol.
    var local_threaded: std.Io.Threaded = std.Io.Threaded.init_single_threaded;
    const use_local = comptime !(builtin.cpu.arch.isWasm() or builtin.os.tag == .freestanding or builtin.os.tag == .wasi or builtin.os.tag == .windows);
    if (use_local) {
        local_threaded.environ = .{ .process_environ = .{ .block = .{ .slice = std.mem.span(std.c.environ) } } };
        local_threaded.environ_initialized = false;
        local_threaded.allocator = ctx.allocator;
    }
    const io = if (use_local) local_threaded.io() else http_client.sharedClientIo();

    var argv_view = ctx.allocator.alloc([]const u8, ctx.argv.len) catch {
        ctx.ok = false;
        return;
    };
    defer ctx.allocator.free(argv_view);
    for (ctx.argv, 0..) |a, i| argv_view[i] = a;

    const cwd: std.process.Child.Cwd = if (ctx.cwd) |c| .{ .path = c } else .inherit;
    const timeout: std.Io.Timeout = if (ctx.timeout_ms > 0)
        .{ .duration = .{ .raw = .{ .nanoseconds = @as(i96, ctx.timeout_ms) * std.time.ns_per_ms }, .clock = .awake } }
    else
        .none;

    if (ctx.inherit) {
        var child = std.process.spawn(io, .{
            .argv = argv_view,
            .cwd = cwd,
            .environ_map = if (ctx.env) |*m| m else null,
        }) catch {
            ctx.ok = false;
            return;
        };
        const term = child.wait(io) catch {
            ctx.ok = false;
            return;
        };
        ctx.status = switch (term) {
            .exited => |code| code,
            .signal, .stopped, .unknown => -1,
        };
        ctx.ok = true;
        return;
    }
    const result = (if (comptime builtin.os.tag == .windows)
        runWindows(ctx.allocator, io, argv_view, cwd, if (ctx.env) |*m| m else null, ctx.timeout_ms)
    else
        std.process.run(ctx.allocator, io, .{
            .argv = argv_view,
            .cwd = cwd,
            .timeout = timeout,
            .environ_map = if (ctx.env) |*m| m else null,
        })) catch {
        ctx.ok = false;
        return;
    };

    if (containsNul(result.stdout) or containsNul(result.stderr)) {
        ctx.allocator.free(result.stdout);
        ctx.allocator.free(result.stderr);
        ctx.ok = false;
        return;
    }

    ctx.status = switch (result.term) {
        .exited => |code| code,
        .signal, .stopped, .unknown => -1,
    };
    ctx.stdout = result.stdout;
    ctx.stderr = result.stderr;
    ctx.ok = true;
}

/// Windows: Zig 0.16 `std.process.run`ın `timeout`u Windows boru okumasında UYGULANMAZ (`MultiReader.fill` süresiz bekler) —
/// sonsuz döngüdeki bir çocuk (ör. `build.nox` betiği) hiç öldürülmez. Aynı `run` gövdesi, artı bir bekçi iş parçacığı:
/// `WaitForSingleObject(hProcess, timeout)` süre dolarsa `TerminateProcess` çağırır (borular kapanır, okuma biter) ve
/// sonuç POSIX'teki gibi `error.Timeout` olur. `timeout_ms <= 0` → bekçi yok (süresiz).
const WinProc = struct {
    const HANDLE = std.os.windows.HANDLE;
    extern "kernel32" fn WaitForSingleObject(h: HANDLE, ms: u32) callconv(.c) u32;
    extern "kernel32" fn TerminateProcess(h: HANDLE, code: u32) callconv(.c) i32;
    const WAIT_TIMEOUT: u32 = 0x102;

    fn watchdog(h: HANDLE, ms: u32, fired: *std.atomic.Value(bool)) void {
        if (WaitForSingleObject(h, ms) == WAIT_TIMEOUT) {
            fired.store(true, .release);
            _ = TerminateProcess(h, 1);
        }
    }
};

fn runWindows(gpa: std.mem.Allocator, io: std.Io, argv: []const []const u8, cwd: std.process.Child.Cwd, env: ?*const std.process.Environ.Map, timeout_ms: i64) !std.process.RunResult {
    var child = try std.process.spawn(io, .{
        .argv = argv,
        .cwd = cwd,
        .environ_map = env,
        .stdin = .ignore,
        .stdout = .pipe,
        .stderr = .pipe,
    });
    defer child.kill(io);

    var fired = std.atomic.Value(bool).init(false);
    var guard: ?std.Thread = null;
    if (comptime builtin.os.tag == .windows) {
        if (timeout_ms > 0) {
            const ms: u32 = @intCast(@min(timeout_ms, 0xFFFF_FFFE));
            guard = try std.Thread.spawn(.{}, WinProc.watchdog, .{ child.id.?, ms, &fired });
        }
    }
    // Bekçi, `wait`/`kill` süreç tutamacını kapatmadan ÖNCE bitmiş olmalı (süreç çıkınca `WaitForSingleObject` hemen döner).
    defer if (guard) |g| g.join();

    var multi_reader_buffer: std.Io.File.MultiReader.Buffer(2) = undefined;
    var multi_reader: std.Io.File.MultiReader = undefined;
    multi_reader.init(gpa, io, multi_reader_buffer.toStreams(), &.{ child.stdout.?, child.stderr.? });
    defer multi_reader.deinit();

    while (multi_reader.fill(64, .none)) |_| {} else |err| switch (err) {
        error.EndOfStream => {},
        else => |e| return e,
    }
    try multi_reader.checkAnyError();
    if (guard) |g| {
        g.join();
        guard = null;
    }
    if (fired.load(.acquire)) return error.Timeout;
    const term = try child.wait(io);
    const stdout_slice = try multi_reader.toOwnedSlice(0);
    errdefer gpa.free(stdout_slice);
    const stderr_slice = try multi_reader.toOwnedSlice(1);
    return .{ .stdout = stdout_slice, .stderr = stderr_slice, .term = term };
}

export fn nox_process_run_raw(
    rt: ?*anyopaque,
    program: ?[*:0]const u8,
    args: ?*anyopaque,
    cwd: ?[*:0]const u8,
    timeout_ms: i64,
) callconv(.c) ?*anyopaque {
    return runImpl(rt, program, args, cwd, timeout_ms, null);
}

/// Selfhost Aşama 5.1a-3: `Command.env(k, v)` — `env_pairs` (`list[str]`, `[k0, v0, k1, v1, ...]`) çocuğun ortamında ebeveyn ortamının (anlık görüntü) ÜZERİNE
/// yazılır; ebeveynin kendi ortamı DEĞİŞMEZ (`noxc`nin `git` çağrılarındaki `GIT_TERMINAL_PROMPT=0` gibi). Program adı yine ebeveynin PATH'inde aranır (Zig `std.process.run` ile aynı).
export fn nox_process_run_env_raw(
    rt: ?*anyopaque,
    program: ?[*:0]const u8,
    args: ?*anyopaque,
    cwd: ?[*:0]const u8,
    timeout_ms: i64,
    env_pairs: ?*anyopaque,
) callconv(.c) ?*anyopaque {
    return runImpl(rt, program, args, cwd, timeout_ms, env_pairs);
}

/// v2.2.189 `Command.status()`: stdio miras alınarak çalıştırır (stdout/stderr yakalanmaz; `noxc run` gibi), bitmesini bekler. Tutamaç `nox_process_output_*` ile okunur
/// (stdout/stderr boş); sinyalle biten süreçte durum -1. Ortam çiftleri ve PATH araması `nox_process_run_env_raw` ile aynı.
export fn nox_process_status_raw(rt: ?*anyopaque, program: ?[*:0]const u8, args: ?*anyopaque, cwd: ?[*:0]const u8, env_pairs: ?*anyopaque) callconv(.c) ?*anyopaque {
    return runImplMode(rt, program, args, cwd, 0, env_pairs, true, true);
}

/// v2.2.202 `Command.start()`: `nox_process_run_env_raw` ile aynı (çıktı yakalanır, zaman aşımı, ortam çiftleri) ama BEKLEMEDEN döner; işçi iş parçacığı
/// arka planda çalışır. Tutamaç `nox_process_wait_raw` ile beklenmeden `nox_process_output_*` okunmaz (Nox `Child.wait()` bunu garanti eder).
/// Böylece birden çok süreç aynı anda çalışabilir (`noxc build` C derlemelerini paralel yürütür).
export fn nox_process_start_raw(rt: ?*anyopaque, program: ?[*:0]const u8, args: ?*anyopaque, cwd: ?[*:0]const u8, timeout_ms: i64, env_pairs: ?*anyopaque) callconv(.c) ?*anyopaque {
    return runImplMode(rt, program, args, cwd, timeout_ms, env_pairs, false, false);
}

/// `nox_process_start_raw` tutamacının bitmesini bekler (fiber içindeyse zamanlayıcıyı kilitlemeden). İkinci çağrı ve `null` etkisizdir.
export fn nox_process_wait_raw(h: ?*anyopaque) callconv(.c) void {
    const ctx: *RunCtx = @ptrCast(@alignCast(h orelse return));
    const fd = ctx.pending_read orelse return;
    waitCompletion(fd);
    ctx.pending_read = null;
}

fn waitCompletion(fd: CompletionFd) void {
    if (bridge.currentFiberScheduler()) |scheduler| {
        // Faz [YENİ] — bkz. http_client.zig'nin AYNI notu.
        var buf: [1]u8 = undefined;
        _ = io_mod.nonBlockingReadOnce(scheduler, fd, &buf) catch {};
    } else {
        var buf: [1]u8 = undefined;
        http_client.readSelfPipe(fd, &buf);
    }
    http_client.closeFd(fd);
}

fn runImpl(rt: ?*anyopaque, program: ?[*:0]const u8, args: ?*anyopaque, cwd: ?[*:0]const u8, timeout_ms: i64, env_pairs: ?*anyopaque) ?*anyopaque {
    return runImplMode(rt, program, args, cwd, timeout_ms, env_pairs, false, true);
}

fn runImplMode(
    rt: ?*anyopaque,
    program: ?[*:0]const u8,
    args: ?*anyopaque,
    cwd: ?[*:0]const u8,
    timeout_ms: i64,
    env_pairs: ?*anyopaque,
    inherit: bool,
    wait: bool,
) ?*anyopaque {
    const state: *asap.RuntimeState = @ptrCast(@alignCast(rt orelse return null));
    const gpa = state.allocator();
    const prog = program orelse return null;

    const ctx = gpa.create(RunCtx) catch return null;

    const fds = http_client.makeSelfPipe() orelse {
        gpa.destroy(ctx);
        return null;
    };

    const extra_args = copyStrList(gpa, args) catch {
        http_client.closeFd(fds[0]);
        http_client.closeFd(fds[1]);
        gpa.destroy(ctx);
        return null;
    };
    var argv = gpa.alloc([:0]u8, extra_args.len + 1) catch {
        for (extra_args) |a| gpa.free(a);
        if (extra_args.len > 0) gpa.free(extra_args);
        http_client.closeFd(fds[0]);
        http_client.closeFd(fds[1]);
        gpa.destroy(ctx);
        return null;
    };
    argv[0] = gpa.dupeZ(u8, str_mod.nox_str_slice(prog)) catch {
        gpa.free(argv);
        for (extra_args) |a| gpa.free(a);
        if (extra_args.len > 0) gpa.free(extra_args);
        http_client.closeFd(fds[0]);
        http_client.closeFd(fds[1]);
        gpa.destroy(ctx);
        return null;
    };
    for (extra_args, 0..) |a, i| argv[i + 1] = a;
    if (extra_args.len > 0) gpa.free(extra_args);

    const cwd_copy: ?[]u8 = if (cwd) |c| blk: {
        const s = str_mod.nox_str_slice(c);
        if (s.len == 0) break :blk null;
        if (builtin.os.tag == .windows) break :blk windowsCwd(gpa, s) catch null;
        break :blk gpa.dupe(u8, s) catch null;
    } else null;

    ctx.* = .{
        .allocator = gpa,
        .argv = argv,
        .cwd = cwd_copy,
        .timeout_ms = timeout_ms,
        .write_fd = fds[1],
        .env = snapshotEnv(gpa),
        .inherit = inherit,
    };
    if (env_pairs != null) {
        const pairs = copyStrList(gpa, env_pairs) catch &.{};
        defer {
            for (pairs) |s| gpa.free(s);
            if (pairs.len > 0) gpa.free(pairs);
        }
        if (ctx.env) |*m| {
            var k: usize = 0;
            while (k + 1 < pairs.len) : (k += 2) {
                // `Environ.Map.put` geçersiz anahtarı `assert` ile reddeder: boş ya da `=`/NUL içeren ad atlanır (Nox tarafı `ProcessError` verir).
                const key: []const u8 = pairs[k];
                if (key.len == 0 or std.mem.indexOfAny(u8, key, "=\x00") != null) continue;
                m.put(key, pairs[k + 1]) catch {};
            }
        }
    }

    const thread = std.Thread.spawn(.{}, workerThreadFn, .{ctx}) catch {
        ctx.destroyOwned();
        gpa.destroy(ctx);
        http_client.closeFd(fds[0]);
        http_client.closeFd(fds[1]);
        return null;
    };
    thread.detach();

    if (!wait) {
        ctx.pending_read = fds[0];
        return ctx;
    }
    waitCompletion(fds[0]);
    return ctx;
}

export fn nox_process_output_ok_raw(h: ?*anyopaque) callconv(.c) i64 {
    const ctx: *RunCtx = @ptrCast(@alignCast(h orelse return 0));
    return if (ctx.ok) 1 else 0;
}

export fn nox_process_output_status_raw(h: ?*anyopaque) callconv(.c) i64 {
    const ctx: *RunCtx = @ptrCast(@alignCast(h orelse return -1));
    return ctx.status;
}

export fn nox_process_output_stdout_raw(rt: ?*anyopaque, h: ?*anyopaque) callconv(.c) ?[*:0]u8 {
    const ctx: *RunCtx = @ptrCast(@alignCast(h orelse return dupeToNoxStr(rt, "")));
    return dupeToNoxStr(rt, ctx.stdout);
}

export fn nox_process_output_stderr_raw(rt: ?*anyopaque, h: ?*anyopaque) callconv(.c) ?[*:0]u8 {
    const ctx: *RunCtx = @ptrCast(@alignCast(h orelse return dupeToNoxStr(rt, "")));
    return dupeToNoxStr(rt, ctx.stderr);
}

export fn nox_process_output_free_raw(h: ?*anyopaque) callconv(.c) void {
    const ctx: *RunCtx = @ptrCast(@alignCast(h orelse return));
    // Beklenmemiş bir `start` tutamacı: işçi hâlâ `ctx`ye yazıyor olabilir — önce bitmesi beklenir.
    if (ctx.pending_read) |fd| {
        waitCompletion(fd);
        ctx.pending_read = null;
    }
    const gpa = ctx.allocator;
    ctx.destroyOwned();
    gpa.destroy(ctx);
}
