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

// ---------------------------------------------------------------------------
// v2.8.2 (Faz E2.3, Nyx 3): canlı alt süreç tutamacı (`nox.process.launch`). `run()`/`start()`ın aksine çıktı biriktirilmez: stdout/stderr
// borularından `read` ile parça parça, HAM bayt olarak (gömülü NUL dahil) okunur; `try_wait` beklemeden durum sorar, `kill` zorla bitirir.
// Zaman aşımı (`set_timeout`) tembel uygulanır: süre dolduktan sonraki ilk `read`/`try_wait`/`wait` süreci öldürür (okuma da en geç
// son tarihe kadar bekler). Okumalar çağıran iş parçacığını bloklar (fiber zamanlayıcısına teslim edilmez). stdin bağlanmaz (`ignore`).
// Çıkış durumu: normal çıkışta kod, sinyalle bitişte 128+sinyal (POSIX), zaman aşımı/`kill` sonrası sıfırdan farklı.

const ProcHandle = struct {
    allocator: std.mem.Allocator,
    id: std.process.Child.Id,
    thread_handle: if (builtin.os.tag == .windows) std.os.windows.HANDLE else void,
    out_fd: ?std.Io.File.Handle,
    err_fd: ?std.Io.File.Handle,
    deadline_ms: i64,
    exited: bool = false,
    status: i64 = -1,
};

const WinPipe = if (builtin.os.tag == .windows) struct {
    const HANDLE = std.os.windows.HANDLE;
    extern "kernel32" fn PeekNamedPipe(h: HANDLE, buf: ?*anyopaque, n: u32, read: ?*u32, avail: ?*u32, left: ?*u32) callconv(.c) i32;
    extern "kernel32" fn ReadFile(h: HANDLE, buf: [*]u8, n: u32, read: *u32, ov: ?*anyopaque) callconv(.c) i32;
    extern "kernel32" fn WaitForSingleObject(h: HANDLE, ms: u32) callconv(.c) u32;
    extern "kernel32" fn GetExitCodeProcess(h: HANDLE, code: *u32) callconv(.c) i32;
    extern "kernel32" fn TerminateProcess(h: HANDLE, code: u32) callconv(.c) i32;
    extern "kernel32" fn CloseHandle(h: HANDLE) callconv(.c) i32;
    extern "kernel32" fn GetTickCount64() callconv(.c) u64;
    extern "kernel32" fn Sleep(ms: u32) callconv(.c) void;
    extern "kernel32" fn GetProcessId(h: HANDLE) callconv(.c) u32;
} else struct {};

fn procNowMs() i64 {
    if (comptime builtin.os.tag == .windows) return @intCast(WinPipe.GetTickCount64());
    var ts: std.c.timespec = undefined;
    _ = std.c.clock_gettime(.MONOTONIC, &ts);
    return @as(i64, @intCast(ts.sec)) * 1000 + @divTrunc(@as(i64, @intCast(ts.nsec)), 1_000_000);
}

fn procCloseFd(fd: std.Io.File.Handle) void {
    if (comptime builtin.os.tag == .windows) {
        _ = WinPipe.CloseHandle(fd);
    } else {
        _ = std.c.close(fd);
    }
}

/// Beklemeden ya da bloklayarak süreci toplar; toplandıysa `true`.
fn procReap(p: *ProcHandle, block: bool) bool {
    if (p.exited) return true;
    if (comptime builtin.os.tag == .windows) {
        if (WinPipe.WaitForSingleObject(p.id, if (block) 0xFFFF_FFFF else 0) != 0) return false;
        var code: u32 = 0;
        _ = WinPipe.GetExitCodeProcess(p.id, &code);
        p.status = @intCast(code);
        p.exited = true;
        return true;
    }
    var st: c_int = 0;
    const r = std.c.waitpid(p.id, &st, if (block) 0 else std.c.W.NOHANG);
    if (r == 0) return false;
    if (r < 0) {
        // Toplanamıyor (ör. başka biri topladı): bitmiş say.
        p.exited = true;
        p.status = -1;
        return true;
    }
    const s: u32 = @bitCast(st);
    p.status = if ((s & 0x7f) == 0) @intCast((s >> 8) & 0xff) else 128 + @as(i64, @intCast(s & 0x7f));
    p.exited = true;
    return true;
}

fn procKill(p: *ProcHandle) void {
    if (p.exited) return;
    if (comptime builtin.os.tag == .windows) {
        _ = WinPipe.TerminateProcess(p.id, 1);
    } else {
        _ = std.c.kill(p.id, std.c.SIG.KILL);
    }
    _ = procReap(p, true);
}

/// Süre dolduysa süreci öldürür; dolduysa `true`.
fn procCheckDeadline(p: *ProcHandle) bool {
    if (p.deadline_ms <= 0 or p.exited) return false;
    if (procNowMs() < p.deadline_ms) return false;
    procKill(p);
    return true;
}

export fn nox_process_spawn_raw(rt: ?*anyopaque, program: ?[*:0]const u8, args: ?*anyopaque, cwd: ?[*:0]const u8, timeout_ms: i64, env_pairs: ?*anyopaque) callconv(.c) ?*anyopaque {
    const state: *asap.RuntimeState = @ptrCast(@alignCast(rt orelse return null));
    const gpa = state.allocator();
    const prog = program orelse return null;
    const extra = copyStrList(gpa, args) catch return null;
    defer {
        for (extra) |a| gpa.free(a);
        if (extra.len > 0) gpa.free(extra);
    }
    const argv = gpa.alloc([]const u8, extra.len + 1) catch return null;
    defer gpa.free(argv);
    argv[0] = str_mod.nox_str_slice(prog);
    for (extra, 0..) |a, i| argv[i + 1] = a;

    const cwd_copy: ?[]u8 = if (cwd) |c| blk: {
        const s = str_mod.nox_str_slice(c);
        if (s.len == 0) break :blk null;
        break :blk windowsCwd(gpa, s) catch null;
    } else null;
    defer if (cwd_copy) |c| gpa.free(c);

    var env = snapshotEnv(gpa);
    defer if (env) |*m| m.deinit();
    if (env_pairs != null) {
        const pairs = copyStrList(gpa, env_pairs) catch &.{};
        defer {
            for (pairs) |s| gpa.free(s);
            if (pairs.len > 0) gpa.free(pairs);
        }
        if (env) |*m| {
            var k: usize = 0;
            while (k + 1 < pairs.len) : (k += 2) {
                const key: []const u8 = pairs[k];
                if (key.len == 0 or std.mem.indexOfAny(u8, key, "=\x00") != null) continue;
                m.put(key, pairs[k + 1]) catch {};
            }
        }
    }

    var local_threaded: std.Io.Threaded = std.Io.Threaded.init_single_threaded;
    const use_local = comptime builtin.os.tag != .windows;
    if (use_local) {
        local_threaded.environ = .{ .process_environ = .{ .block = .{ .slice = std.mem.span(std.c.environ) } } };
        local_threaded.environ_initialized = false;
        local_threaded.allocator = gpa;
    }
    const io = if (use_local) local_threaded.io() else http_client.sharedClientIo();
    const child = std.process.spawn(io, .{
        .argv = argv,
        .cwd = if (cwd_copy) |c| .{ .path = c } else .inherit,
        .environ_map = if (env) |*m| m else null,
        .stdin = .ignore,
        .stdout = .pipe,
        .stderr = .pipe,
    }) catch return null;

    const p = gpa.create(ProcHandle) catch {
        var c2 = child;
        c2.kill(io);
        return null;
    };
    p.* = .{
        .allocator = gpa,
        .id = child.id.?,
        .thread_handle = child.thread_handle,
        .out_fd = if (child.stdout) |f| f.handle else null,
        .err_fd = if (child.stderr) |f| f.handle else null,
        .deadline_ms = if (timeout_ms > 0) procNowMs() + timeout_ms else 0,
    };
    return p;
}

export fn nox_process_proc_pid_raw(h: ?*anyopaque) callconv(.c) i64 {
    const p: *ProcHandle = @ptrCast(@alignCast(h orelse return -1));
    if (comptime builtin.os.tag == .windows) return @intCast(WinPipe.GetProcessId(p.id));
    return @intCast(p.id);
}

export fn nox_process_proc_kill_raw(h: ?*anyopaque) callconv(.c) void {
    const p: *ProcHandle = @ptrCast(@alignCast(h orelse return));
    procKill(p);
}

/// `-1`: hâlâ çalışıyor; aksi çıkış durumu.
export fn nox_process_proc_try_wait_raw(h: ?*anyopaque) callconv(.c) i64 {
    const p: *ProcHandle = @ptrCast(@alignCast(h orelse return -1));
    _ = procCheckDeadline(p);
    if (!procReap(p, false)) return -1;
    return p.status;
}

/// Bitene kadar bekler (zaman aşımı varsa en geç son tarihte öldürür) ve çıkış durumunu döner.
export fn nox_process_proc_wait_raw(h: ?*anyopaque) callconv(.c) i64 {
    const p: *ProcHandle = @ptrCast(@alignCast(h orelse return -1));
    if (p.deadline_ms <= 0) {
        _ = procReap(p, true);
        return p.status;
    }
    while (!procReap(p, false)) {
        if (procCheckDeadline(p)) break;
        if (comptime builtin.os.tag == .windows) {
            WinPipe.Sleep(5);
        } else {
            var ts: std.c.timespec = .{ .sec = 0, .nsec = 5 * std.time.ns_per_ms };
            _ = std.c.nanosleep(&ts, null);
        }
    }
    return p.status;
}

/// `which` 1 = stdout, 2 = stderr. En çok `n` bayt döner; veri gelene kadar bloklar, akış bittiyse (ya da süre dolduysa) `""`.
export fn nox_process_proc_read_raw(rt: ?*anyopaque, h: ?*anyopaque, which: i64, n: i64) callconv(.c) ?[*:0]u8 {
    const p: *ProcHandle = @ptrCast(@alignCast(h orelse return dupeToNoxStr(rt, "")));
    const slot: *?std.Io.File.Handle = if (which == 2) &p.err_fd else &p.out_fd;
    const fd = slot.* orelse return dupeToNoxStr(rt, "");
    if (n <= 0) return dupeToNoxStr(rt, "");
    var buf: [64 * 1024]u8 = undefined;
    const want: usize = @intCast(@min(n, @as(i64, buf.len)));
    if (comptime builtin.os.tag == .windows) {
        while (true) {
            var avail: u32 = 0;
            if (WinPipe.PeekNamedPipe(fd, null, 0, null, &avail, null) == 0) break;
            if (avail > 0) {
                var got: u32 = 0;
                if (WinPipe.ReadFile(fd, &buf, @intCast(@min(want, avail)), &got, null) == 0 or got == 0) break;
                return dupeToNoxStr(rt, buf[0..got]);
            }
            if (procCheckDeadline(p)) break;
            WinPipe.Sleep(5);
        }
    } else {
        while (true) {
            var timeout: c_int = -1;
            if (p.deadline_ms > 0 and !p.exited) {
                const left = p.deadline_ms - procNowMs();
                if (left <= 0) {
                    procKill(p);
                    // Süreç öldü; borudaki artık veri yine okunabilir.
                    timeout = 0;
                } else timeout = @intCast(@min(left, std.math.maxInt(c_int)));
            }
            var pfd = [1]std.c.pollfd{.{ .fd = fd, .events = std.c.POLL.IN, .revents = 0 }};
            const r = std.c.poll(&pfd, 1, timeout);
            if (r < 0) {
                if (std.c._errno().* == @intFromEnum(std.c.E.INTR)) continue;
                break;
            }
            if (r == 0) {
                if (timeout == 0) break;
                continue;
            }
            const got = std.c.read(fd, &buf, want);
            if (got < 0 and std.c._errno().* == @intFromEnum(std.c.E.INTR)) continue;
            if (got <= 0) break;
            return dupeToNoxStr(rt, buf[0..@intCast(got)]);
        }
    }
    procCloseFd(fd);
    slot.* = null;
    return dupeToNoxStr(rt, "");
}

/// Tutamacı bırakır: süreç hâlâ çalışıyorsa öldürülür ve toplanır (zombi kalmaz), borular kapanır.
export fn nox_process_proc_free_raw(h: ?*anyopaque) callconv(.c) void {
    const p: *ProcHandle = @ptrCast(@alignCast(h orelse return));
    procKill(p);
    if (p.out_fd) |fd| procCloseFd(fd);
    if (p.err_fd) |fd| procCloseFd(fd);
    if (comptime builtin.os.tag == .windows) {
        _ = WinPipe.CloseHandle(p.thread_handle);
        _ = WinPipe.CloseHandle(p.id);
    }
    const gpa = p.allocator;
    gpa.destroy(p);
}

test "nox_process_spawn_raw: parça parça stdout/stderr (NUL dahil), try_wait, kill, zaman aşımı" {
    if (comptime builtin.os.tag == .windows or builtin.cpu.arch.isWasm()) return error.SkipZigTest;
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    const prog = str_mod.nox_str_from_bytes(rt, "/bin/sh") orelse return error.AllocFailed;
    defer str_mod.nox_str_release(rt, prog);

    const script = "printf 'a\\000b'; printf err >&2; exit 3";
    const a1 = str_mod.nox_str_from_bytes(rt, "-c") orelse return error.AllocFailed;
    defer str_mod.nox_str_release(rt, a1);
    const a2 = str_mod.nox_str_from_bytes(rt, script) orelse return error.AllocFailed;
    defer str_mod.nox_str_release(rt, a2);
    var list_buf: [64 + 2 * FIELD_SLOT_SIZE]u8 align(8) = undefined;
    const lst = testStrList(&list_buf, &.{ a1, a2 });
    const h = nox_process_spawn_raw(rt, prog, lst, null, 0, null) orelse return error.SpawnFailed;
    defer nox_process_proc_free_raw(h);
    try std.testing.expect(nox_process_proc_pid_raw(h) > 0);
    var out: std.ArrayListUnmanaged(u8) = .empty;
    defer out.deinit(std.testing.allocator);
    while (true) {
        const c = nox_process_proc_read_raw(rt, h, 1, 1) orelse return error.Failed;
        defer str_mod.nox_str_release(rt, c);
        const sl = str_mod.nox_str_slice(c);
        if (sl.len == 0) break;
        try out.appendSlice(std.testing.allocator, sl);
    }
    try std.testing.expectEqualSlices(u8, "a\x00b", out.items);
    const e = nox_process_proc_read_raw(rt, h, 2, 100) orelse return error.Failed;
    defer str_mod.nox_str_release(rt, e);
    try std.testing.expectEqualStrings("err", str_mod.nox_str_slice(e));
    try std.testing.expectEqual(@as(i64, 3), nox_process_proc_wait_raw(h));
    try std.testing.expectEqual(@as(i64, 3), nox_process_proc_try_wait_raw(h));

    const s2 = str_mod.nox_str_from_bytes(rt, "sleep 5") orelse return error.AllocFailed;
    defer str_mod.nox_str_release(rt, s2);
    var list_buf2: [64 + 2 * FIELD_SLOT_SIZE]u8 align(8) = undefined;
    const lst2 = testStrList(&list_buf2, &.{ a1, s2 });
    const h2 = nox_process_spawn_raw(rt, prog, lst2, null, 100, null) orelse return error.SpawnFailed;
    defer nox_process_proc_free_raw(h2);
    try std.testing.expectEqual(@as(i64, -1), nox_process_proc_try_wait_raw(h2));
    const t0 = procNowMs();
    const empty = nox_process_proc_read_raw(rt, h2, 1, 10) orelse return error.Failed;
    defer str_mod.nox_str_release(rt, empty);
    try std.testing.expectEqual(@as(usize, 0), str_mod.nox_str_slice(empty).len);
    try std.testing.expect(procNowMs() - t0 < 3000);
    try std.testing.expect(nox_process_proc_try_wait_raw(h2) != 0);
}

/// Test yardımcısı: `copyStrList`in okuduğu `list[str]` düzeni ([8 bayt count][işaretçi yuvaları]).
fn testStrList(buf: []align(8) u8, items: []const [*:0]u8) ?*anyopaque {
    @memset(buf, 0);
    @as(*align(1) i64, @ptrCast(buf.ptr)).* = @intCast(items.len);
    const data: [*]u8 = buf.ptr + 64;
    abi_layout.listSetData(buf.ptr, data);
    for (items, 0..) |it, i| {
        @as(*align(1) i64, @ptrCast(data + FIELD_SLOT_SIZE * i)).* = @bitCast(@intFromPtr(it));
    }
    return buf.ptr;
}
