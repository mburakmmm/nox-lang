//! v2.3.0 (spec §3.648): yığın koruması — tanılanabilir yığın taşması + büyüyebilen fiber yığınları.
//!
//! **Ne yapar:**
//! - (B) Bir Nox yürütülebilirinde ana iş parçacığı, çalışma zamanı iş parçacıkları ve fiber'lar yığın taşmasında
//!   `nox: stack overflow (recursion too deep)` yazar ve `OVERFLOW_EXIT_CODE` ile çıkar (eskiden sessiz SIGSEGV /
//!   Windows'ta 0xC00000FD). Taşma olmayan gerçek bellek hataları önceki işleyiciye / varsayılan çökmeye bırakılır.
//! - Fiber yığınları `RESERVE` (1 MiB) sanal alan olarak ayrılır; yalnız tepedeki `INITIAL` (192 KiB, eski sabit boyut)
//!   kullanıma açıktır. POSIX'te alt kısım `PROT_NONE` + `MAP_NORESERVE`dir (sıkı overcommit'te bile ücretlenmez); fiber
//!   192 KiB'ı aşınca SIGSEGV/SIGBUS işleyicisi (sinyal yığınında) kalan alanı açar ve bölgeyi "büyümüş" işaretler.
//!   Windows'ta fiber geçişinde TIB yığın alanları (StackBase/StackLimit/DeallocationStack) değiştirilir; çekirdeğin
//!   kendi koruma sayfası büyütmesi ve STATUS_STACK_OVERFLOW mekanizması fiber'larda da çalışır (boost.context /
//!   `SwitchToFiber` ile aynı yöntem). Havuza dönen büyümüş yığının fazla sayfaları işletim sistemine geri verilir.
//!
//! **Kapsam:** yalnızca masaüstü yürütülebilirleri (`nox_os_init` kurar: Linux [Android hariç], macOS, Windows x64).
//! Kütüphane/gömme/host-ABI/mobil/wasm/freestanding ve TSan derlemelerinde hiçbir şey kurulmaz; fiber yığınları eski
//! sabit 192 KiB yolunda kalır. `NOX_STACK_GUARD=0` ortam değişkeni korumayı kapatır (kaçış kapısı).
//!
//! Süreç geneli durum (sinyal eylemleri, kurulum bayrağı) doğası gereği süreç genelidir: `project/global-state-allowlist.tsv`.
const std = @import("std");
const builtin = @import("builtin");

const is_windows = builtin.os.tag == .windows;

/// Korumanın bu hedefte var olup olmadığı (derleme anı). Yalnız masaüstü; TSan sinyal/fiber etkileşimi nedeniyle hariç.
pub const enabled_target: bool = !builtin.sanitize_thread and switch (builtin.os.tag) {
    .linux => !builtin.abi.isAndroid() and (builtin.cpu.arch == .x86_64 or builtin.cpu.arch == .aarch64 or builtin.cpu.arch == .riscv64),
    .macos => true,
    .windows => builtin.cpu.arch == .x86_64,
    else => false,
};

/// Bir fiber yığınının toplam sanal ayrımı (koruma bölgesi dahil).
pub const RESERVE: usize = 1024 * 1024;
/// Yığının altındaki erişilemez koruma bölgesi. Tek sayfa yerine 64 KiB: büyük bir çerçeve korumayı atlayıp komşu belleğe düşmesin.
pub const GUARD: usize = 64 * 1024;
/// Başlangıçta açık (işlenmiş) tepe bölgesi = eski sabit fiber yığını boyutu (`fiber.STACK_SIZE`).
pub const INITIAL: usize = 192 * 1024;
/// Büyüyebilen yığının fiber'a verilen dilim uzunluğu (`[taban+GUARD, tepe)`); bu uzunluk yığın türünü ayırt eder.
pub const GROW_LEN: usize = RESERVE - GUARD;
/// Taşma durumunda çıkış kodu (SIGABRT kuralıyla aynı sayı; çekirdek dökümü / çökme raporu üretmez).
pub const OVERFLOW_EXIT_CODE: u8 = 134;

const overflow_msg = "nox: stack overflow (recursion too deep)\n";
const grow_fail_msg = "nox: stack overflow (could not grow task stack: out of memory)\n";

/// Büyüyebilen bir fiber yığınının durumu (`Fiber` içinde yaşar).
pub const Region = struct {
    /// Ayrımın tabanı (koruma bölgesinin başı) ve tepesi.
    base: usize,
    top: usize,
    /// POSIX: büyüme alanı açıldı mı (havuza dönüşte geri verilecek).
    grown: bool = false,
    /// Windows: çekirdeğin son bildirdiği işlenmiş alt sınır (TIB StackLimit).
    win_limit: usize = 0,

    pub fn fromStack(stack_ptr: usize, stack_len: usize) Region {
        const top = stack_ptr + stack_len;
        return .{ .base = stack_ptr - GUARD, .top = top, .win_limit = top - INITIAL };
    }
};

/// Fiber'a girerken kaydedilen, çıkarken geri yüklenen iş parçacığı durumu.
pub const Saved = struct {
    prev: ?*Region = null,
    tib_base: usize = 0,
    tib_limit: usize = 0,
    tib_dealloc: usize = 0,
};

var g_installed = std.atomic.Value(bool).init(false);

/// Koruma bu süreçte kurulduysa `true` (yalnız `enabled_target`ta olabilir).
pub fn isInstalled() bool {
    if (comptime !enabled_target) return false;
    return g_installed.load(.acquire);
}

// --- İş parçacığı-yerel durum (yalnız işaretçi/sayı: büyük TLS yok, bkz. runtime/lib.zig `signal_stack_size`) ---
threadlocal var tls_fiber: ?*Region = null;
threadlocal var tls_thread_lo: usize = 0;
threadlocal var tls_altstack: usize = 0;

const ALTSTACK_SIZE: usize = 64 * 1024;
/// İş parçacığı yığınının altında taşma sayılan pencere (Linux ana yığın koruma boşluğu 256 sayfa = 1 MiB).
const THREAD_SLACK: usize = 1024 * 1024;

// ======================================================================================================== POSIX

const posix = std.posix;

var g_old_segv: posix.Sigaction = undefined;
var g_old_bus: posix.Sigaction = undefined;

const PthreadNp = struct {
    extern "c" fn pthread_getattr_np(thread: std.c.pthread_t, attr: *std.c.pthread_attr_t) c_int;
    extern "c" fn pthread_attr_getstack(attr: *const std.c.pthread_attr_t, addr: *?*anyopaque, size: *usize) c_int;
    extern "c" fn pthread_attr_destroy(attr: *std.c.pthread_attr_t) c_int;
    extern "c" fn pthread_get_stackaddr_np(thread: std.c.pthread_t) ?*anyopaque;
    extern "c" fn pthread_get_stacksize_np(thread: std.c.pthread_t) usize;
};

/// Özel anonim eşleme bayrakları; `NORESERVE` hedefte varsa (ör. riscv64 Linux'ta Zig std tanımlamaz) eklenir.
fn mapFlags(fixed: bool) std.c.MAP {
    var m: std.c.MAP = .{ .TYPE = .PRIVATE, .ANONYMOUS = true };
    if (comptime @hasField(std.c.MAP, "NORESERVE")) m.NORESERVE = true;
    if (fixed) m.FIXED = true;
    return m;
}

fn writeStderr(msg: []const u8) void {
    if (comptime is_windows) {
        const h = Win.GetStdHandle(Win.STD_ERROR_HANDLE);
        var written: u32 = 0;
        _ = Win.WriteFile(h, msg.ptr, @intCast(msg.len), &written, null);
    } else {
        _ = std.c.write(2, msg.ptr, msg.len);
    }
}

fn overflowExit(msg: []const u8) noreturn {
    writeStderr(msg);
    if (comptime is_windows) {
        _ = Win.TerminateProcess(Win.GetCurrentProcess(), OVERFLOW_EXIT_CODE);
        unreachable;
    } else {
        std.c._exit(OVERFLOW_EXIT_CODE);
    }
}

fn faultAddr(info: *const posix.siginfo_t) usize {
    return switch (builtin.os.tag) {
        .macos => @intFromPtr(info.addr),
        .linux => @intFromPtr(info.fields.sigfault.addr),
        else => comptime unreachable,
    };
}

fn pageSize() usize {
    return std.heap.pageSize();
}

fn handlePosix(sig: posix.SIG, info: *const posix.siginfo_t, ctx: ?*anyopaque) callconv(.c) void {
    const addr = faultAddr(info);
    if (tls_fiber) |r| {
        if (addr >= r.base and addr < r.top) {
            const grow_lo = r.base + GUARD;
            const grow_hi = r.top - INITIAL;
            if (addr >= grow_lo and addr < grow_hi and !r.grown) {
                const p: [*]align(std.heap.page_size_min) u8 = @ptrFromInt(grow_lo);
                if (std.c.mprotect(p, grow_hi - grow_lo, .{ .READ = true, .WRITE = true }) == 0) {
                    r.grown = true;
                    return; // hatalı komut yeniden çalışır, artık yazılabilir
                }
                overflowExit(grow_fail_msg);
            }
            if (addr < grow_lo) overflowExit(overflow_msg);
        }
    }
    const lo = tls_thread_lo;
    if (lo != 0 and addr < lo + 2 * pageSize() and addr + THREAD_SLACK >= lo) overflowExit(overflow_msg);
    chainPosix(sig, info, ctx);
}

/// Bizim olmayan hata: önceki işleyiciye ilet; yoksa varsayılana dön (komut yeniden hata verir, varsayılan eylem: çökme).
fn chainPosix(sig: posix.SIG, info: *const posix.siginfo_t, ctx: ?*anyopaque) void {
    const old = if (sig == .BUS) &g_old_bus else &g_old_segv;
    if ((old.flags & posix.SA.SIGINFO) != 0) {
        if (old.handler.sigaction) |f| {
            if (@intFromPtr(f) != @intFromPtr(posix.SIG.DFL) and @intFromPtr(f) != @intFromPtr(posix.SIG.IGN)) {
                f(sig, info, ctx);
                return;
            }
        }
    } else if (old.handler.handler) |f| {
        if (@intFromPtr(f) != @intFromPtr(posix.SIG.DFL) and @intFromPtr(f) != @intFromPtr(posix.SIG.IGN)) {
            f(sig);
            return;
        }
    }
    const dfl: posix.Sigaction = .{ .handler = .{ .handler = posix.SIG.DFL }, .mask = posix.sigemptyset(), .flags = 0 };
    posix.sigaction(sig, &dfl, null);
}

fn threadStackLo() usize {
    const self = std.c.pthread_self();
    switch (builtin.os.tag) {
        .linux => {
            var attr: std.c.pthread_attr_t = undefined;
            if (PthreadNp.pthread_getattr_np(self, &attr) != 0) return 0;
            defer _ = PthreadNp.pthread_attr_destroy(&attr);
            var a: ?*anyopaque = null;
            var sz: usize = 0;
            if (PthreadNp.pthread_attr_getstack(&attr, &a, &sz) != 0) return 0;
            return @intFromPtr(a);
        },
        .macos => {
            const top = @intFromPtr(PthreadNp.pthread_get_stackaddr_np(self));
            const sz = PthreadNp.pthread_get_stacksize_np(self);
            if (top == 0 or sz == 0 or sz > top) return 0;
            return top - sz;
        },
        else => return 0,
    }
}

// ====================================================================================================== Windows

const Win = if (is_windows) struct {
    const windows = std.os.windows;
    const STD_ERROR_HANDLE: u32 = @bitCast(@as(i32, -12));
    extern "kernel32" fn GetStdHandle(n: u32) callconv(.winapi) ?*anyopaque;
    extern "kernel32" fn WriteFile(h: ?*anyopaque, buf: [*]const u8, n: u32, written: *u32, ov: ?*anyopaque) callconv(.winapi) i32;
    extern "kernel32" fn TerminateProcess(h: ?*anyopaque, code: u32) callconv(.winapi) i32;
    extern "kernel32" fn GetCurrentProcess() callconv(.winapi) ?*anyopaque;
    extern "kernel32" fn SetThreadStackGuarantee(size: *u32) callconv(.winapi) i32;
    extern "kernel32" fn AddVectoredExceptionHandler(first: u32, h: *const fn (*windows.EXCEPTION_POINTERS) callconv(.winapi) c_long) callconv(.winapi) ?*anyopaque;
    extern "kernel32" fn VirtualAlloc(addr: ?*anyopaque, size: usize, kind: u32, protect: u32) callconv(.winapi) ?*anyopaque;
    extern "kernel32" fn VirtualFree(addr: *anyopaque, size: usize, kind: u32) callconv(.winapi) i32;
    const MEM_COMMIT: u32 = 0x1000;
    const MEM_RESERVE: u32 = 0x2000;
    const MEM_DECOMMIT: u32 = 0x4000;
    const MEM_RELEASE: u32 = 0x8000;
    const PAGE_NOACCESS: u32 = 0x01;
    const PAGE_READWRITE: u32 = 0x04;
    const PAGE_GUARD: u32 = 0x100;
    // x64 TEB ofsetleri (NT_TIB.StackBase/StackLimit, TEB.DeallocationStack; wine `winternl.h`, boost.context ile aynı).
    const TEB_STACK_BASE: usize = 0x08;
    const TEB_STACK_LIMIT: usize = 0x10;
    const TEB_DEALLOC_STACK: usize = 0x1478;

    fn tebField(off: usize) *usize {
        const t: [*]u8 = @ptrCast(windows.teb());
        return @ptrCast(@alignCast(t + off));
    }

    fn veh(info: *windows.EXCEPTION_POINTERS) callconv(.winapi) c_long {
        if (info.ExceptionRecord.ExceptionCode == windows.EXCEPTION_STACK_OVERFLOW) overflowExit(overflow_msg);
        return windows.EXCEPTION_CONTINUE_SEARCH;
    }
} else struct {};

// ================================================================================================ Genel arayüz

/// Süreç başına bir kez, yürütülebilirin `$main`inden (`nox_os_init`) çağrılır; ana iş parçacığını da bağlar.
pub fn installProcess() void {
    if (comptime !enabled_target) return;
    if (g_installed.load(.acquire)) return;
    if (std.c.getenv("NOX_STACK_GUARD")) |v| {
        if (v[0] == '0' and v[1] == 0) return;
    }
    if (comptime is_windows) {
        if (Win.AddVectoredExceptionHandler(1, Win.veh) == null) return;
    } else {
        const act: posix.Sigaction = .{
            .handler = .{ .sigaction = handlePosix },
            .mask = posix.sigemptyset(),
            .flags = posix.SA.SIGINFO | posix.SA.ONSTACK,
        };
        posix.sigaction(.SEGV, &act, &g_old_segv);
        posix.sigaction(.BUS, &act, &g_old_bus);
    }
    g_installed.store(true, .release);
    attachThread();
}

/// Koruma kuruluysa çağıran iş parçacığına sinyal yığını bağlar ve yığın sınırını kaydeder (çalışma zamanının kendi
/// iş parçacıkları başlarken; `thread_spawn.spawn`, `thread_bridge`). Kurulu değilse hiçbir şey yapmaz.
pub fn attachThread() void {
    if (!isInstalled()) return;
    attachThreadLazy();
}

fn attachThreadLazy() void {
    if (comptime !enabled_target) return;
    if (tls_altstack != 0) return;
    if (comptime is_windows) {
        var g: u32 = 64 * 1024;
        _ = Win.SetThreadStackGuarantee(&g);
        tls_altstack = 1; // Windows: yalnız "bağlandı" işareti (VEH taşmada iş parçacığının garanti bölgesinde koşar)
        return;
    }
    // Başarısızlıkta `1` ("denendi") işareti: her fiber geçişinde yeniden denenmez.
    const mem = posix.mmap(null, ALTSTACK_SIZE, .{ .READ = true, .WRITE = true }, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0) catch {
        tls_altstack = 1;
        return;
    };
    posix.sigaltstack(&.{ .sp = mem.ptr, .flags = 0, .size = ALTSTACK_SIZE }, null) catch {
        posix.munmap(mem);
        tls_altstack = 1;
        return;
    };
    tls_altstack = @intFromPtr(mem.ptr);
    tls_thread_lo = threadStackLo();
}

/// `attachThread`in karşılığı (iş parçacığı biterken).
pub fn detachThread() void {
    if (comptime !enabled_target) return;
    if (tls_altstack == 0) return;
    if (comptime is_windows) {
        tls_altstack = 0;
        return;
    }
    if (tls_altstack == 1) { // yalnız "denendi" işareti; eşleme yok
        tls_altstack = 0;
        return;
    }
    posix.sigaltstack(&.{ .sp = undefined, .flags = std.c.SS.DISABLE, .size = 0 }, null) catch return;
    const p: [*]align(std.heap.page_size_min) u8 = @ptrFromInt(tls_altstack);
    posix.munmap(p[0..ALTSTACK_SIZE]);
    tls_altstack = 0;
    tls_thread_lo = 0;
}

/// Büyüyebilen bir fiber'a geçmeden hemen önce (`Fiber.resume_`, çağıranın yığınında). Dönüş `leaveFiber`e verilir.
pub inline fn enterFiber(r: *Region) Saved {
    // Fiber koşturan her iş parçacığının sinyal yığını olmalı (büyüme hatası yığın sınırında gelir); bağlanmamışsa şimdi bağla.
    if (tls_altstack == 0) attachThreadLazy();
    var s: Saved = .{ .prev = tls_fiber };
    tls_fiber = r;
    if (comptime is_windows) {
        const b = Win.tebField(Win.TEB_STACK_BASE);
        const l = Win.tebField(Win.TEB_STACK_LIMIT);
        const d = Win.tebField(Win.TEB_DEALLOC_STACK);
        s.tib_base = b.*;
        s.tib_limit = l.*;
        s.tib_dealloc = d.*;
        b.* = r.top;
        l.* = r.win_limit;
        d.* = r.base;
    }
    return s;
}

/// Fiber kendi iş parçacığında, çağırana geri geçmeden hemen önce (`Fiber.yield`; bitiş de buradan geçer).
pub inline fn leaveFiber(r: *Region, s: Saved) void {
    if (comptime is_windows) {
        r.win_limit = Win.tebField(Win.TEB_STACK_LIMIT).*;
        Win.tebField(Win.TEB_STACK_BASE).* = s.tib_base;
        Win.tebField(Win.TEB_STACK_LIMIT).* = s.tib_limit;
        Win.tebField(Win.TEB_DEALLOC_STACK).* = s.tib_dealloc;
    }
    tls_fiber = s.prev;
}

// ================================================================================================ Tahsis

pub const AllocError = error{GrowableStackUnavailable};

/// `RESERVE` baytlık büyüyebilen yığın ayırır; dönen dilim `[taban+GUARD, tepe)` (uzunluk `GROW_LEN`). Yalnız tepedeki
/// `INITIAL` bayt açıktır. Başarısızlıkta (adres alanı/commit sınırı) çağıran eski sabit yığına düşer.
pub fn allocGrowable(comptime alignment: usize) AllocError![]align(alignment) u8 {
    if (comptime !enabled_target) return error.GrowableStackUnavailable;
    if (comptime is_windows) {
        const base = Win.VirtualAlloc(null, RESERVE, Win.MEM_RESERVE, Win.PAGE_NOACCESS) orelse return error.GrowableStackUnavailable;
        const b = @intFromPtr(base);
        if (!winCommitTop(b)) {
            _ = Win.VirtualFree(base, 0, Win.MEM_RELEASE);
            return error.GrowableStackUnavailable;
        }
        const p: [*]align(alignment) u8 = @ptrFromInt(b + GUARD);
        return p[0..GROW_LEN];
    }
    const region = posix.mmap(null, RESERVE, .{}, mapFlags(false), -1, 0) catch return error.GrowableStackUnavailable;
    const b = @intFromPtr(region.ptr);
    if (!posixOpenTop(b)) {
        posix.munmap(region);
        return error.GrowableStackUnavailable;
    }
    const p: [*]align(alignment) u8 = @ptrFromInt(b + GUARD);
    return p[0..GROW_LEN];
}

/// POSIX toplu tahsis: tek `mmap` ile `out.len` ayrım, her biri için bir `mprotect` (eski toplu yolla aynı sistem çağrısı sayısı).
pub fn allocGrowableBatch(comptime alignment: usize, out: [][]align(alignment) u8) AllocError!usize {
    if (comptime !enabled_target or is_windows) {
        out[0] = try allocGrowable(alignment);
        return 1;
    }
    const region = posix.mmap(null, RESERVE * out.len, .{}, mapFlags(false), -1, 0) catch {
        out[0] = try allocGrowable(alignment);
        return 1;
    };
    for (out, 0..) |*slot, i| {
        const b = @intFromPtr(region.ptr) + i * RESERVE;
        if (!posixOpenTop(b)) {
            const rest: [*]align(std.heap.page_size_min) u8 = @ptrFromInt(b);
            posix.munmap(rest[0 .. RESERVE * (out.len - i)]);
            if (i == 0) return error.GrowableStackUnavailable;
            return i;
        }
        const p: [*]align(alignment) u8 = @ptrFromInt(b + GUARD);
        slot.* = p[0..GROW_LEN];
    }
    return out.len;
}

fn posixOpenTop(base: usize) bool {
    const p: [*]align(std.heap.page_size_min) u8 = @ptrFromInt(base + RESERVE - INITIAL);
    return std.c.mprotect(p, INITIAL, .{ .READ = true, .WRITE = true }) == 0;
}

fn winCommitTop(base: usize) bool {
    if (comptime !is_windows) return false;
    const page = pageSize();
    const top = base + RESERVE;
    // Tepe INITIAL bayt RW + hemen altında tek PAGE_GUARD sayfası (Windows'un iş parçacığı yığınlarıyla aynı düzen).
    if (Win.VirtualAlloc(@ptrFromInt(top - INITIAL), INITIAL, Win.MEM_COMMIT, Win.PAGE_READWRITE) == null) return false;
    if (Win.VirtualAlloc(@ptrFromInt(top - INITIAL - page), page, Win.MEM_COMMIT, Win.PAGE_READWRITE | Win.PAGE_GUARD) == null) return false;
    return true;
}

/// Büyüyebilen yığını tamamen serbest bırakır (`stack` = `allocGrowable` dilimi).
pub fn freeGrowable(stack_ptr: usize) void {
    if (comptime !enabled_target) return;
    const base = stack_ptr - GUARD;
    if (comptime is_windows) {
        _ = Win.VirtualFree(@ptrFromInt(base), 0, Win.MEM_RELEASE);
        return;
    }
    const p: [*]align(std.heap.page_size_min) u8 = @ptrFromInt(base);
    posix.munmap(p[0..RESERVE]);
}

/// Havuza dönen yığın büyüdüyse fazla sayfaları işletim sistemine geri verir ve bölgeyi ilk durumuna döndürür.
/// Büyümemiş yığında (sık yol) sistem çağrısı yapmaz.
pub fn shrinkIfGrown(r: *Region) void {
    if (comptime !enabled_target) return;
    if (comptime is_windows) {
        const page = pageSize();
        const keep_lo = r.top - INITIAL;
        if (r.win_limit >= keep_lo) return;
        // Tepe dışındaki her şeyi (kaymış koruma sayfaları dahil) geri ver, koruma sayfasını yeniden kur.
        _ = Win.VirtualFree(@ptrFromInt(r.base), keep_lo - r.base, Win.MEM_DECOMMIT);
        _ = Win.VirtualAlloc(@ptrFromInt(keep_lo - page), page, Win.MEM_COMMIT, Win.PAGE_READWRITE | Win.PAGE_GUARD);
        r.win_limit = keep_lo;
        return;
    }
    if (!r.grown) return;
    const lo = r.base + GUARD;
    const len = r.top - INITIAL - lo;
    // Tek çağrı: MAP_FIXED ile aynı aralığı yeni PROT_NONE eşlemeyle değiştirmek sayfaları hemen serbest bırakır (Linux + macOS).
    const res = std.c.mmap(@ptrFromInt(lo), len, .{}, mapFlags(true), -1, 0);
    if (res != std.c.MAP_FAILED) r.grown = false;
}

test "stack_guard: sabitler tutarlı" {
    try std.testing.expect(GROW_LEN > INITIAL);
    try std.testing.expect(RESERVE % std.heap.page_size_max == 0);
    try std.testing.expect(INITIAL % std.heap.page_size_max == 0);
    try std.testing.expect(GUARD % std.heap.page_size_max == 0);
}

test "stack_guard: büyüyebilen yığın ayrılır, tepe yazılabilir, serbest bırakılır" {
    if (comptime !enabled_target) return error.SkipZigTest;
    const s = try allocGrowable(16);
    try std.testing.expectEqual(GROW_LEN, s.len);
    s[s.len - 1] = 0xAB;
    s[s.len - INITIAL] = 0xCD;
    try std.testing.expectEqual(@as(u8, 0xAB), s[s.len - 1]);
    var r = Region.fromStack(@intFromPtr(s.ptr), s.len);
    shrinkIfGrown(&r); // büyümemiş: sistem çağrısı yok, durum aynı
    try std.testing.expect(!r.grown);
    freeGrowable(@intFromPtr(s.ptr));
}
