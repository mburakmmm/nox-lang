//! `nox.terminal` — terminal G/Ç denetimi (Rune): TTY algılama, boyut, ham mod, echo, bloklamayan ham girdi, ham çıktı.
//!
//! POSIX'te (`termios`, `ioctl(TIOCGWINSZ)`, `poll`). Windows'ta (v2.9.0, E4.7) Win32 konsol API'si: `GetConsoleMode`/`SetConsoleMode` (ham mod:
//! satır/echo/işlenmiş girdi kapalı, sanal terminal girdisi açık — ok tuşları POSIX'teki gibi ESC dizileri olarak gelir; çıktıda VT işleme açık,
//! otomatik satır başı kapalı), `GetConsoleScreenBufferInfo` (boyut), `PeekConsoleInputW` (bekleme) ve `ReadConsoleW` (UTF-16 → UTF-8). stdin
//! konsol değilse (boru/dosya) `is_tty` 0'dır ve ham mod -1 döner. wasm/freestanding'de TTY denetimi yoktur: `is_tty` 0, `enable_raw_mode` -1,
//! boyut 0 döner (Nox tarafı varsayılanlara düşer). `poll_input` POSIX'te bir fiber içindeyken fiber'ı askıya alır (iş parçacığını bloke etmez);
//! Windows'ta çağıran iş parçacığında bekler.
//! Terminal durumu süreç-geneli bir OS kaynağıdır; ham mod iç içe çağrılara karşı sayaçlıdır (`enable`/`disable` eşleşir) ve
//! `restore_state` sayaç ne olursa olsun özgün ayarları geri yükler (panik/`finally` kurtarması).

const std = @import("std");
const builtin = @import("builtin");
const posix = std.posix;
const str_mod = @import("../str.zig");
const stdout_flush = @import("../stdout_flush.zig");
const wasm_host = @import("../wasm_host.zig");

const supported = switch (builtin.os.tag) {
    .windows, .freestanding, .wasi, .other => false,
    else => !builtin.cpu.arch.isWasm(),
};

const fiber_net = if (!supported) struct {
    fn inFiber() bool {
        return false;
    }
    fn waitFd(_: c_int, _: bool, _: ?u32) enum { ready, timed_out } {
        return .timed_out;
    }
} else @import("fiber_net.zig");

var g_orig: ?posix.termios = null;
var g_raw_depth: u32 = 0;
/// Windows (E4.7): ham moda girmeden önceki konsol girdi/çıktı kipleri (`null`: kaydedilmedi).
var g_win_orig_in: ?u32 = null;
var g_win_orig_out: ?u32 = null;

const is_windows = builtin.os.tag == .windows;

/// Win32 konsol API'si (kernel32). Yalnız Windows'ta başvurulur.
const win = struct {
    const HANDLE = ?*anyopaque;
    const BOOL = c_int;
    const DWORD = u32;
    const STD_INPUT_HANDLE: DWORD = @bitCast(@as(i32, -10));
    const STD_OUTPUT_HANDLE: DWORD = @bitCast(@as(i32, -11));
    const STD_ERROR_HANDLE: DWORD = @bitCast(@as(i32, -12));
    const ENABLE_PROCESSED_INPUT: DWORD = 0x0001;
    const ENABLE_LINE_INPUT: DWORD = 0x0002;
    const ENABLE_ECHO_INPUT: DWORD = 0x0004;
    const ENABLE_VIRTUAL_TERMINAL_INPUT: DWORD = 0x0200;
    const ENABLE_PROCESSED_OUTPUT: DWORD = 0x0001;
    const ENABLE_VIRTUAL_TERMINAL_PROCESSING: DWORD = 0x0004;
    const DISABLE_NEWLINE_AUTO_RETURN: DWORD = 0x0008;
    const WAIT_OBJECT_0: DWORD = 0;
    const INFINITE: DWORD = 0xFFFFFFFF;
    const KEY_EVENT: u16 = 0x0001;
    const COORD = extern struct { X: i16, Y: i16 };
    const SMALL_RECT = extern struct { Left: i16, Top: i16, Right: i16, Bottom: i16 };
    const CONSOLE_SCREEN_BUFFER_INFO = extern struct {
        dwSize: COORD,
        dwCursorPosition: COORD,
        wAttributes: u16,
        srWindow: SMALL_RECT,
        dwMaximumWindowSize: COORD,
    };
    const KEY_EVENT_RECORD = extern struct {
        bKeyDown: BOOL,
        wRepeatCount: u16,
        wVirtualKeyCode: u16,
        wVirtualScanCode: u16,
        uChar: u16,
        dwControlKeyState: DWORD,
    };
    /// `INPUT_RECORD`: 2 baytlık olay türü + 2 bayt dolgu + 16 baytlık birleşim (en büyük üye `KEY_EVENT_RECORD`).
    const INPUT_RECORD = extern struct {
        EventType: u16,
        _pad: u16 = 0,
        Event: extern union { Key: KEY_EVENT_RECORD, raw: [16]u8 },
    };
    extern "kernel32" fn GetStdHandle(n: DWORD) callconv(.winapi) HANDLE;
    extern "kernel32" fn GetConsoleMode(h: HANDLE, mode: *DWORD) callconv(.winapi) BOOL;
    extern "kernel32" fn SetConsoleMode(h: HANDLE, mode: DWORD) callconv(.winapi) BOOL;
    extern "kernel32" fn GetConsoleScreenBufferInfo(h: HANDLE, info: *CONSOLE_SCREEN_BUFFER_INFO) callconv(.winapi) BOOL;
    extern "kernel32" fn GetNumberOfConsoleInputEvents(h: HANDLE, n: *DWORD) callconv(.winapi) BOOL;
    extern "kernel32" fn PeekConsoleInputW(h: HANDLE, buf: [*]INPUT_RECORD, len: DWORD, read: *DWORD) callconv(.winapi) BOOL;
    extern "kernel32" fn ReadConsoleInputW(h: HANDLE, buf: [*]INPUT_RECORD, len: DWORD, read: *DWORD) callconv(.winapi) BOOL;
    extern "kernel32" fn ReadConsoleW(h: HANDLE, buf: [*]u16, len: DWORD, read: *DWORD, ctl: ?*anyopaque) callconv(.winapi) BOOL;
    extern "kernel32" fn WaitForSingleObject(h: HANDLE, ms: DWORD) callconv(.winapi) DWORD;
    extern "kernel32" fn GetTickCount64() callconv(.winapi) u64;

    fn stdHandle(fd: i64) HANDLE {
        return GetStdHandle(switch (fd) {
            0 => STD_INPUT_HANDLE,
            1 => STD_OUTPUT_HANDLE,
            else => STD_ERROR_HANDLE,
        });
    }

    fn consoleMode(h: HANDLE) ?DWORD {
        if (h == null) return null;
        var m: DWORD = 0;
        return if (GetConsoleMode(h, &m) != 0) m else null;
    }

    /// Konsol girdi kuyruğunda okunacak karakter üreten bir tuş-basma olayı var mı? Karakter üretmeyen olaylar (tuş bırakma, odak, fare,
    /// pencere boyutu, salt Shift/Ctrl) kuyruktan atılır — yoksa `WaitForSingleObject` hazır der ama `ReadConsoleW` bloklardı.
    fn keyReady(h: HANDLE) bool {
        var recs: [32]INPUT_RECORD = undefined;
        while (true) {
            var n: DWORD = 0;
            if (GetNumberOfConsoleInputEvents(h, &n) == 0 or n == 0) return false;
            var got: DWORD = 0;
            if (PeekConsoleInputW(h, &recs, recs.len, &got) == 0 or got == 0) return false;
            var junk: DWORD = 0;
            for (recs[0..got]) |r| {
                if (r.EventType == KEY_EVENT and r.Event.Key.bKeyDown != 0 and r.Event.Key.uChar != 0) break;
                junk += 1;
            }
            if (junk < got) {
                if (junk == 0) return true;
            }
            // Baştaki karakter üretmeyen olayları tüket; kalan varsa yeniden bak.
            var consumed: DWORD = 0;
            if (ReadConsoleInputW(h, &recs, junk, &consumed) == 0) return false;
            if (junk < got) return true;
        }
    }

    /// stdin konsolunda okunabilir karakter için en çok `timeout_ms` bekler (`< 0`: süresiz).
    fn pollConsole(h: HANDLE, timeout_ms: i64) i32 {
        const deadline: ?u64 = if (timeout_ms < 0) null else GetTickCount64() + @as(u64, @intCast(timeout_ms));
        while (true) {
            if (keyReady(h)) return 1;
            var wait: DWORD = INFINITE;
            if (deadline) |d| {
                const now = GetTickCount64();
                if (now >= d) return 0;
                wait = @intCast(@min(d - now, INFINITE - 1));
            }
            if (WaitForSingleObject(h, wait) != WAIT_OBJECT_0) return 0;
        }
    }
};

fn winConsoleRawEnter() i32 {
    const hin = win.stdHandle(0);
    const in_mode = win.consoleMode(hin) orelse return -1;
    var raw_in = in_mode & ~(win.ENABLE_LINE_INPUT | win.ENABLE_ECHO_INPUT | win.ENABLE_PROCESSED_INPUT);
    raw_in |= win.ENABLE_VIRTUAL_TERMINAL_INPUT;
    if (win.SetConsoleMode(hin, raw_in) == 0) {
        // Eski konsollar (VT girdisi yok): VT bayrağı olmadan dene.
        if (win.SetConsoleMode(hin, raw_in & ~win.ENABLE_VIRTUAL_TERMINAL_INPUT) == 0) return -1;
    }
    g_win_orig_in = in_mode;
    const hout = win.stdHandle(1);
    if (win.consoleMode(hout)) |out_mode| {
        // POSIX `OPOST` kapalıyla aynı: `\n` satır başına dönmez; ESC dizileri yorumlanır.
        if (win.SetConsoleMode(hout, out_mode | win.ENABLE_PROCESSED_OUTPUT | win.ENABLE_VIRTUAL_TERMINAL_PROCESSING | win.DISABLE_NEWLINE_AUTO_RETURN) != 0 or
            win.SetConsoleMode(hout, out_mode | win.ENABLE_PROCESSED_OUTPUT | win.ENABLE_VIRTUAL_TERMINAL_PROCESSING) != 0)
        {
            g_win_orig_out = out_mode;
        }
    }
    return 0;
}

fn winConsoleRestore() i32 {
    var rc: i32 = 0;
    if (g_win_orig_in) |m| {
        if (win.SetConsoleMode(win.stdHandle(0), m) == 0) rc = -1;
        g_win_orig_in = null;
    }
    if (g_win_orig_out) |m| {
        _ = win.SetConsoleMode(win.stdHandle(1), m);
        g_win_orig_out = null;
    }
    return rc;
}

fn fdOk(fd: i64) ?posix.fd_t {
    if (fd < 0 or fd > 2) return null;
    return @intCast(fd);
}

/// `fd` (0 stdin, 1 stdout, 2 stderr) bir terminale mi bağlı?
pub export fn nox_terminal_is_tty_raw(fd: i64) i32 {
    if (comptime is_windows) {
        if (fd < 0 or fd > 2) return 0;
        return if (win.consoleMode(win.stdHandle(fd)) != null) 1 else 0;
    }
    if (comptime !supported) return 0;
    const f = fdOk(fd) orelse return 0;
    return if (std.c.isatty(f) != 0) 1 else 0;
}

/// Terminal boyutu: `which` 0 = sütun, 1 = satır. stdout (sonra stderr, stdin) bir terminal değilse ya da desteklenmiyorsa 0.
pub export fn nox_terminal_size_raw(which: i64) i64 {
    if (comptime is_windows) {
        for ([_]i64{ 1, 2 }) |fd| {
            var info: win.CONSOLE_SCREEN_BUFFER_INFO = undefined;
            if (win.GetConsoleScreenBufferInfo(win.stdHandle(fd), &info) != 0) {
                const cols: i64 = @as(i64, info.srWindow.Right) - info.srWindow.Left + 1;
                const rows: i64 = @as(i64, info.srWindow.Bottom) - info.srWindow.Top + 1;
                if (cols > 0 and rows > 0) return if (which == 0) cols else rows;
            }
        }
        return 0;
    }
    if (comptime !supported) return 0;
    for ([_]posix.fd_t{ 1, 2, 0 }) |fd| {
        var ws: posix.winsize = undefined;
        if (std.c.ioctl(fd, std.c.T.IOCGWINSZ, @intFromPtr(&ws)) == 0 and ws.col > 0 and ws.row > 0) {
            return if (which == 0) ws.col else ws.row;
        }
    }
    return 0;
}

/// stdin'i ham moda alır (kanonik mod, echo, sinyal tuşları, çıktı işleme kapalı; okuma bloklamaz). İç içe çağrılar sayılır. Başarılıysa 0, değilse -1.
pub export fn nox_terminal_enable_raw_raw() i32 {
    if (comptime !supported and !is_windows) return -1;
    if (g_raw_depth > 0) {
        g_raw_depth += 1;
        return 0;
    }
    if (comptime is_windows) {
        if (winConsoleRawEnter() != 0) return -1;
        g_raw_depth = 1;
        return 0;
    }
    const orig = posix.tcgetattr(0) catch return -1;
    var raw = orig;
    raw.iflag.BRKINT = false;
    raw.iflag.ICRNL = false;
    raw.iflag.INPCK = false;
    raw.iflag.ISTRIP = false;
    raw.iflag.IXON = false;
    raw.oflag.OPOST = false;
    raw.cflag.CSIZE = .CS8;
    raw.lflag.ECHO = false;
    raw.lflag.ICANON = false;
    raw.lflag.IEXTEN = false;
    raw.lflag.ISIG = false;
    raw.cc[@intFromEnum(posix.V.MIN)] = 0;
    raw.cc[@intFromEnum(posix.V.TIME)] = 0;
    posix.tcsetattr(0, .FLUSH, raw) catch return -1;
    g_orig = orig;
    g_raw_depth = 1;
    return 0;
}

/// `enable_raw`ın eşi: son eşleşen çağrıda özgün ayarlar geri yüklenir.
pub export fn nox_terminal_disable_raw_raw() i32 {
    if (g_raw_depth == 0) return 0; // eşleşmemiş disable zararsızdır (desteklenmeyen hedeflerde de)
    if (comptime !supported and !is_windows) return -1;
    g_raw_depth -= 1;
    if (g_raw_depth > 0) return 0;
    if (comptime is_windows) return winConsoleRestore();
    const orig = g_orig orelse return 0;
    posix.tcsetattr(0, .FLUSH, orig) catch return -1;
    g_orig = null;
    return 0;
}

pub export fn nox_terminal_is_raw_raw() i32 {
    return if (g_raw_depth > 0) 1 else 0;
}

/// Sayaçtan bağımsız: özgün terminal ayarlarını (varsa) geri yükler ve ham mod sayacını sıfırlar.
pub export fn nox_terminal_restore_raw() i32 {
    if (comptime is_windows) {
        g_raw_depth = 0;
        return winConsoleRestore();
    }
    if (comptime !supported) return -1;
    g_raw_depth = 0;
    const orig = g_orig orelse return 0;
    posix.tcsetattr(0, .FLUSH, orig) catch return -1;
    g_orig = null;
    return 0;
}

/// stdin echo'sunu açar/kapatır (parola girişi). Başarılıysa 0, değilse -1. Ham moddayken ECHO zaten kapalıdır; `restore` ile geri gelir.
pub export fn nox_terminal_set_echo_raw(enabled: i32) i32 {
    if (comptime is_windows) {
        const h = win.stdHandle(0);
        var m = win.consoleMode(h) orelse return -1;
        // Konsolda echo yalnız satır girdisiyle birlikte anlamlıdır; ham moddayken satır girdisi kapalı kalır.
        if (enabled != 0) m |= win.ENABLE_ECHO_INPUT else m &= ~win.ENABLE_ECHO_INPUT;
        if (enabled != 0 and (m & win.ENABLE_LINE_INPUT) == 0) m &= ~win.ENABLE_ECHO_INPUT;
        return if (win.SetConsoleMode(h, m) != 0) 0 else -1;
    }
    if (comptime !supported) return -1;
    var t = posix.tcgetattr(0) catch return -1;
    t.lflag.ECHO = enabled != 0;
    posix.tcsetattr(0, .FLUSH, t) catch return -1;
    return 0;
}

/// stdin'de okunabilir veri var mı? En çok `timeout_ms` bekler (`< 0`: süresiz). Fiber içinde yalnızca çağıran fiber askıya alınır.
pub export fn nox_terminal_poll_raw(timeout_ms: i64) i32 {
    if (comptime is_windows) {
        const h = win.stdHandle(0);
        if (win.consoleMode(h) == null) return 1; // boru/dosya: okuma bloklamadan ya da EOF ile döner
        return win.pollConsole(h, timeout_ms);
    }
    if (comptime !supported) return 0;
    if (fiber_net.inFiber()) {
        if (timeout_ms == 0) return pollNow(0);
        if (pollNow(0) == 1) return 1;
        const t: ?u32 = if (timeout_ms < 0) null else @intCast(@min(timeout_ms, std.math.maxInt(u32)));
        return switch (fiber_net.waitFd(0, false, t)) {
            .ready => 1,
            .timed_out => 0,
        };
    }
    return pollNow(@intCast(@min(timeout_ms, std.math.maxInt(i32))));
}

fn pollNow(timeout_ms: i32) i32 {
    var pfd = [1]posix.pollfd{.{ .fd = 0, .events = posix.POLL.IN, .revents = 0 }};
    const n = posix.poll(&pfd, timeout_ms) catch return -1;
    return if (n > 0 and (pfd[0].revents & (posix.POLL.IN | posix.POLL.HUP)) != 0) 1 else 0;
}

/// stdin'den en çok `max_bytes` bayt okur (hazır olanı; beklemez). Ham baytlar `str` içinde aynen korunur (çok baytlı UTF-8 parça parça gelebilir).
pub export fn nox_terminal_stdin_read_raw(rt: ?*anyopaque, max_bytes: i64) ?*anyopaque {
    var buf: [4096]u8 = undefined;
    const cap: usize = @intCast(@max(1, @min(max_bytes, buf.len)));
    var n: usize = 0;
    if (comptime supported) {
        const r = std.c.read(0, &buf, cap);
        if (r > 0) n = @intCast(r);
    } else if (comptime builtin.os.tag == .windows) {
        const h = win.stdHandle(0);
        if (win.consoleMode(h) != null) {
            // v2.9.0 (E4.7): konsol — UTF-16 okunup UTF-8'e çevrilir. Ham modda POSIX `VMIN=0` gibi hazır karakter yoksa beklemeden boş döner.
            if (g_raw_depth > 0 and !win.keyReady(h)) return @ptrCast(str_mod.nox_str_from_bytes(rt, buf[0..0]));
            var wbuf: [1024]u16 = undefined;
            const want: u32 = @intCast(@max(1, @min(cap / 3, wbuf.len - 1)));
            var got: u32 = 0;
            if (win.ReadConsoleW(h, &wbuf, want, &got, null) != 0 and got > 0) {
                // Yarım vekil çift kalmasın: son birim yüksek vekilse eşini de oku.
                if (wbuf[got - 1] >= 0xD800 and wbuf[got - 1] <= 0xDBFF) {
                    var more: u32 = 0;
                    if (win.ReadConsoleW(h, wbuf[got..].ptr, 1, &more, null) != 0) got += more;
                }
                n = std.unicode.utf16LeToUtf8(&buf, wbuf[0..got]) catch 0;
            }
            return @ptrCast(str_mod.nox_str_from_bytes(rt, buf[0..n]));
        }
        // v2.2.223 (Aşama 7.6, Nox `noxlsp`): Windows'ta CRT `_read`; bayt-güvenli sözleşme için stdin ikili kipe alınır (CRLF çevirisi yok).
        _ = win_crt._setmode(0, win_crt.O_BINARY);
        const r = win_crt._read(0, &buf, @intCast(cap));
        if (r > 0) n = @intCast(r);
    }
    return @ptrCast(str_mod.nox_str_from_bytes(rt, buf[0..n]));
}

const win_crt = struct {
    const O_BINARY: c_int = 0x8000;
    extern "c" fn _setmode(fd: c_int, mode: c_int) c_int;
    extern "c" fn _read(fd: c_int, buf: [*]u8, n: c_uint) c_int;
};

/// stdin/stdout'u ikili kipe alır: Windows'ta CRT `_setmode(_O_BINARY)` (ham yazmada `\n` → `\r\n` çevirisi kapanır; bayt sayılı
/// protokoller — ör. LSP `Content-Length` çerçevesi — için gerekir). POSIX'te zaten ikilidir: 0 döner. Başarısızsa -1.
pub export fn nox_terminal_set_binary_raw() i32 {
    if (comptime builtin.os.tag == .windows) {
        stdout_flush.flushStdout();
        if (win_crt._setmode(0, win_crt.O_BINARY) < 0) return -1;
        if (win_crt._setmode(1, win_crt.O_BINARY) < 0) return -1;
        return 0;
    }
    return 0;
}

/// `s`yi satır sonu eklemeden stdout'a yazar (kısmi yazmalara karşı döngülü). Başarılıysa 0.
pub export fn nox_terminal_stdout_write_raw(s: ?[*:0]const u8) i32 {
    const p = s orelse return 0;
    var bytes: []const u8 = str_mod.nox_str_slice(p);
    // TTY denetimi olmayan hedeflerde (Windows, wasm) de düz stdout yazımı çalışır (yönlendirilmiş dosya/boru dahil; Pulse NOX-IO-001: `write_raw` Windows'ta hep `TerminalError` veriyordu).
    if (comptime builtin.os.tag == .windows) {
        stdout_flush.flushStdout();
        const crt = struct {
            extern "c" fn _write(fd: c_int, buf: [*]const u8, n: c_uint) c_int;
        };
        while (bytes.len > 0) {
            const chunk: c_uint = @intCast(@min(bytes.len, 1 << 30));
            const w = crt._write(1, bytes.ptr, chunk);
            if (w <= 0) return -1;
            bytes = bytes[@intCast(w)..];
        }
        return 0;
    }
    if (comptime wasm_host.is_freestanding_wasm) {
        _ = wasm_host.write(1, bytes.ptr, bytes.len);
        return 0;
    }
    if (comptime builtin.os.tag == .wasi) {
        stdout_flush.flushStdout();
        while (bytes.len > 0) {
            const w = std.c.write(1, bytes.ptr, bytes.len);
            if (w < 0) return -1;
            bytes = bytes[@intCast(w)..];
        }
        return 0;
    }
    if (comptime !supported) return -1;
    // `print` tamponlu stdout'a yazar; sırayı korumak için önce o boşaltılır.
    stdout_flush.flushStdout();
    while (bytes.len > 0) {
        const w = std.c.write(1, bytes.ptr, bytes.len);
        if (w < 0) {
            if (posix.errno(w) == .INTR) continue;
            return -1;
        }
        bytes = bytes[@intCast(w)..];
    }
    return 0;
}

/// `print` tamponunu boşaltır (ham yazma zaten tamponsuzdur).
pub export fn nox_terminal_flush_raw() void {
    stdout_flush.flushStdout();
}

test "terminal: desteklenmeyen/terminal olmayan ortamda güvenli varsayılanlar" {
    // Test koşucusu çoğunlukla bir terminale bağlı değildir; yalnızca çökmeme ve tutarlılık denetlenir.
    _ = nox_terminal_is_tty_raw(0);
    _ = nox_terminal_size_raw(0);
    try std.testing.expectEqual(@as(i32, 0), nox_terminal_is_raw_raw());
    try std.testing.expectEqual(@as(i32, 0), nox_terminal_is_tty_raw(7)); // geçersiz fd
    try std.testing.expectEqual(@as(i32, 0), nox_terminal_disable_raw_raw()); // eşleşmemiş disable zararsız
}

test "terminal: set_binary POSIX'te etkisiz, Windows'ta stdio'yu ikili kipe alır" {
    try std.testing.expectEqual(@as(i32, 0), nox_terminal_set_binary_raw());
    try std.testing.expectEqual(@as(i32, 0), nox_terminal_set_binary_raw()); // tekrar çağrı zararsız
}

test "terminal: Windows konsolu — ham mod girer/çıkar ve özgün kipleri geri yükler; konsol değilse -1" {
    if (comptime !is_windows) return error.SkipZigTest;
    const hin = win.stdHandle(0);
    if (win.consoleMode(hin)) |before| {
        try std.testing.expectEqual(@as(i32, 1), nox_terminal_is_tty_raw(0));
        try std.testing.expectEqual(@as(i32, 0), nox_terminal_enable_raw_raw());
        try std.testing.expectEqual(@as(i32, 1), nox_terminal_is_raw_raw());
        const raw = win.consoleMode(hin).?;
        try std.testing.expect(raw & (win.ENABLE_LINE_INPUT | win.ENABLE_ECHO_INPUT | win.ENABLE_PROCESSED_INPUT) == 0);
        try std.testing.expectEqual(@as(i32, 0), nox_terminal_enable_raw_raw()); // iç içe
        try std.testing.expectEqual(@as(i32, 0), nox_terminal_disable_raw_raw());
        try std.testing.expectEqual(@as(i32, 1), nox_terminal_is_raw_raw());
        try std.testing.expectEqual(@as(i32, 0), nox_terminal_restore_raw());
        try std.testing.expectEqual(before, win.consoleMode(hin).?);
    } else {
        // CI: stdin boru/NUL — TTY değil, ham mod yok, bekleme hemen döner.
        try std.testing.expectEqual(@as(i32, 0), nox_terminal_is_tty_raw(0));
        try std.testing.expectEqual(@as(i32, -1), nox_terminal_enable_raw_raw());
        try std.testing.expectEqual(@as(i32, 0), nox_terminal_is_raw_raw());
        try std.testing.expectEqual(@as(i32, 1), nox_terminal_poll_raw(10));
    }
}
