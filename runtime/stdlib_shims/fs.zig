//! `nox.fs` Zig kabuğu — stdlib fazı §J (bkz. nox-teknik-spesifikasyon.md).
//! Basit senkron dosya G/Ç — bu Zig sürümünde `std.fs.cwd()` KALDIRILMIŞ
//! (yalnızca `io: std.Io` bağlamı gerektiren `std.Io.Dir` VAR, bkz.
//! `compiler/main.zig`nin kullanımı) — main.zig'in AKSİNE burada bir `Io`
//! bağlamı YOK, bu yüzden `http_client.zig`/`http_server.zig` İLE AYNI
//! desen: HAM libc çağrıları (`std.c.open`/`read`/`write`/`close`)
//! DOĞRUDAN kullanılır.
//!
//! Tasarım: `read_to_string_raw`/`write_string_raw` HER ZAMAN bir değer
//! döner (hata durumunda BOŞ bir `str`/hiçbir şey), `nox_fs_last_op_ok()`
//! SON çağrının başarılı olup olmadığını AYRICA bildirir (`nox.http`in
//! `nox_http_response_ok` deseniyle AYNI) — `stdlib/nox/fs.nox`nin KENDİSİ
//! sıradan `if`/`raise` İLE `FsError` fırlatır (HİÇBİR yeni checker/codegen
//! özel-durumu GEREKMEZ).
//!
//! **`threadlocal` (Faz BB.1, bkz. nox-teknik-spesifikasyon.md §3.47):**
//! Bu bayrak ESKİDEN düz bir `var`dı, GEREKÇESİ AÇIKÇA "Nox'un M:1 fiber
//! modelinde AYNI ANDA yalnızca TEK bir fiber ÇALIŞIR, bu yüzden bir çağrı
//! SONRASI hemen okunan bu bayrakta YARIŞ DURUMU OLUŞMAZ" İDİ — BU ÖNCÜL,
//! `nox.thread.spawn`in paylaşımsız (shared-nothing) modeliyle ARTIK
//! GEÇERSİZDİR (İKİ GERÇEK OS iş parçacığı AYNI ANDA `nox.fs.*`
//! ÇAĞIRABİLİR). `threadlocal`, HER iş parçacığına KENDİ BAĞIMSIZ bayrağını
//! VERİR — SIFIR ek senkronizasyon MALİYETİYLE ÖNCÜLÜ YENİDEN GEÇERLİ KILAR.

const std = @import("std");
const builtin = @import("builtin");
const arc = @import("../alloc/arc.zig");
const http_client = if (@import("builtin").cpu.arch.isWasm()) @import("shim_util.zig") else @import("http_client.zig");
const abi_layout = @import("abi_layout");
const str_mod = @import("../str.zig");
const bridge = @import("../async_rt/bridge.zig");
/// wasm32-freestanding'de gerçek işletim sistemi yoktur: dosya işlemleri çalışma zamanının bellek içi sanal dosya sistemine (`runtime/wasm_vfs.zig`, spec §3.349) gider.
const is_vfs = builtin.cpu.arch.isWasm() and builtin.os.tag == .freestanding;
const vfs = if (is_vfs) @import("../wasm_vfs.zig") else struct {};
/// `embed.zig` (gömme yol politikası, `realpath`) freestanding'de derlenmez; orada gömme hedefi de yoktur ve tüm yollar sanal dosya sistemine aittir.
const embed = if (is_vfs) struct {
    fn allowsPath(rt: ?*anyopaque, path: ?[*:0]const u8) bool {
        _ = rt;
        _ = path;
        return true;
    }
} else @import("../embed.zig");

const dupeToNoxStr = http_client.dupeToNoxStr;
/// Faz P1.2: bkz. `strings.zig`nin AYNI re-export notu.
const FIELD_SLOT_SIZE = abi_layout.FIELD_SLOT_SIZE;

/// Faz LL.1 takibi (bkz. nox-teknik-spesifikasyon.md §3.71 — GERÇEK bir
/// `windows-latest` CI çalıştırması SIRASINDA, Windows'la İLGİSİZ olarak
/// keşfedilen bir Linux regresyonu): kullanılan Zig 0.16.0 derlemesinde
/// `std.c.fstat` VE `std.c.fstatat`nin İKİSİ DE `.linux => {}` İLE
/// (GERÇEK bir libc sembolüne BAĞLANMADAN, `void` olarak) tanımlı — İKİ
/// AYRI GERÇEK Linux CI çalıştırmasıyla (biri her ikisi de dene
/// nirken) doğrulandı. `std.c.statx` İSE (`extern "c" fn statx(...)`,
/// switch'e HİÇ girmeyen, KOŞULSUZ bir extern bildirimi) GERÇEK bir
/// glibc sembolüne bağlı KALIR — bir fd'yi (`AT.EMPTY_PATH` bayrağıyla
/// BOŞ göreli yol) stat'lamak İçin bu kullanılır. macOS'ta (VE
/// `std.c.fstat`in zaten ÇALIŞTIĞI diğer platformlarda) fstat'a
/// DOKUNULMADAN devam edilir — İKİ dal FARKLI struct döndürdüğünden
/// (`Stat` vs `Statx`), ORTAK bir `FileInfo` küçük değerine ÇEVRİLİR.
const FileInfo = struct { size: u64, mtime_sec: i64, mtime_nsec: i64 };

/// Faz LL.4 (bkz. nox-teknik-spesifikasyon.md §3.71): bu Zig sürümünde
/// `std.c.O` (bu dosyanın `open` çağrılarının HER YERDE kullandığı bayrak
/// struct'ı) VE `std.c.Stat` İKİSİ DE Windows İçin `void`dir (`.windows`
/// dalı HİÇ CASE'lenmemiş, `else => void`e düşüyor) — `std.c.readdir`
/// (`.linux`nin `fstat`i GİBİ `.windows => {}`) DE aynı şekilde bozuk.
/// Bu YÜZDEN Windows'ta dosya G/Ç'si TAMAMEN AYRI, ham Win32/MinGW-CRT
/// ilkelleriyle yapılır: `_open`/`_read`/`_write`/`_close` (MSVCRT/UCRT'nin
/// alt-seviye G/Ç ailesi — `_O_BINARY` HER ZAMAN geçilir, aksi halde
/// VARSAYILAN metin modu `\r\n`↔`\n` çevirisi YAPARDI, Nox `str`lerini
/// SESSİZCE bozardı), boyut İçin `_filelengthi64`, mtime İçin
/// `_get_osfhandle` + `GetFileTime` (CRT fd'sinin ALTINDAKİ GERÇEK Win32
/// `HANDLE`'ı ALIR), dizin listeleme İçin `FindFirstFileA`/`FindNextFileA`/
/// `FindClose`, "dizin mi" sorusu İçin `GetFileAttributesA`.
const WinFile = if (builtin.os.tag == .windows) struct {
    const O_RDONLY: c_int = 0x0000;
    const O_WRONLY: c_int = 0x0001;
    const O_APPEND: c_int = 0x0008;
    const O_CREAT: c_int = 0x0100;
    const O_TRUNC: c_int = 0x0200;
    const O_BINARY: c_int = 0x8000;
    const FILE_ATTRIBUTE_DIRECTORY: u32 = 0x10;
    const INVALID_FILE_ATTRIBUTES: u32 = 0xFFFFFFFF;
    const INVALID_HANDLE_VALUE: isize = -1;

    const WIN32_FIND_DATAA = extern struct {
        dwFileAttributes: u32,
        ftCreationTime: std.os.windows.FILETIME,
        ftLastAccessTime: std.os.windows.FILETIME,
        ftLastWriteTime: std.os.windows.FILETIME,
        nFileSizeHigh: u32,
        nFileSizeLow: u32,
        dwReserved0: u32,
        dwReserved1: u32,
        cFileName: [260]u8,
        cAlternateFileName: [14]u8,
    };

    extern "c" fn _open(path: [*:0]const u8, flags: c_int, mode: c_int) callconv(.c) c_int;
    extern "c" fn _read(fd: c_int, buf: [*]u8, count: c_uint) callconv(.c) c_int;
    extern "c" fn _write(fd: c_int, buf: [*]const u8, count: c_uint) callconv(.c) c_int;
    extern "c" fn _close(fd: c_int) callconv(.c) c_int;
    extern "c" fn _filelengthi64(fd: c_int) callconv(.c) i64;
    extern "c" fn _lseeki64(fd: c_int, offset: i64, origin: c_int) callconv(.c) i64;
    extern "c" fn _chsize_s(fd: c_int, size: i64) callconv(.c) c_int;
    extern "c" fn _get_osfhandle(fd: c_int) callconv(.c) isize;
    extern "kernel32" fn GetFileTime(h: isize, creation: ?*std.os.windows.FILETIME, access: ?*std.os.windows.FILETIME, write: ?*std.os.windows.FILETIME) callconv(.c) i32;
    extern "kernel32" fn GetFileAttributesA(path: [*:0]const u8) callconv(.c) u32;
    extern "kernel32" fn FindFirstFileA(path: [*:0]const u8, data: *WIN32_FIND_DATAA) callconv(.c) isize;
    extern "kernel32" fn FindNextFileA(h: isize, data: *WIN32_FIND_DATAA) callconv(.c) i32;
    extern "kernel32" fn FindClose(h: isize) callconv(.c) i32;
} else struct {};

/// `windows-1601-epoch` FILETIME'ı (100ns birimler) Unix epoch saniye/
/// nanosaniyeye çevirir — 1601-1970 ARASI fark (100ns birimler cinsinden)
/// SABİTTİR: 116444736000000000.
fn filetimeToUnix(ft: std.os.windows.FILETIME) struct { sec: i64, nsec: i64 } {
    const ticks: u64 = (@as(u64, ft.dwHighDateTime) << 32) | ft.dwLowDateTime;
    const unix_100ns: i64 = @as(i64, @intCast(ticks)) - 116444736000000000;
    return .{ .sec = @divFloor(unix_100ns, 10_000_000), .nsec = @mod(unix_100ns, 10_000_000) * 100 };
}

fn androidFstat(fd: c_int) ?FileInfo {
    var buf: std.os.linux.Statx = undefined;
    const mask: std.os.linux.STATX = .{ .SIZE = true, .MTIME = true };
    const flags: u32 = std.os.linux.AT.EMPTY_PATH;
    const rc = std.os.linux.statx(fd, "", flags, mask, &buf);
    const signed: isize = @bitCast(rc);
    if (signed == 0) {
        return .{ .size = buf.size, .mtime_sec = buf.mtime.sec, .mtime_nsec = buf.mtime.nsec };
    }
    const Ts = extern struct { sec: i64, nsec: i64 };
    const St = switch (builtin.cpu.arch) {
        .aarch64 => extern struct {
            dev: u64,
            ino: u64,
            mode: u32,
            nlink: u32,
            uid: u32,
            gid: u32,
            rdev: u64,
            pad1: u64,
            size: i64,
            blksize: i32,
            pad2: i32,
            blocks: i64,
            atim: Ts,
            mtim: Ts,
            ctim: Ts,
            unused4: u32,
            unused5: u32,
        },
        .x86_64 => extern struct {
            dev: u64,
            ino: u64,
            nlink: u64,
            mode: u32,
            uid: u32,
            gid: u32,
            pad0: u32,
            rdev: u64,
            size: i64,
            blksize: i64,
            blocks: i64,
            atim: Ts,
            mtim: Ts,
            ctim: Ts,
            pad3: [3]i64,
        },
        else => unreachable,
    };
    var st: St = undefined;
    const fstat_rc = struct {
        extern "c" fn fstat(fd_arg: c_int, out: *St) c_int;
    }.fstat(fd, &st);
    if (fstat_rc != 0) return null;
    return .{ .size = @intCast(st.size), .mtime_sec = st.mtim.sec, .mtime_nsec = st.mtim.nsec };
}

fn fstatCompat(fd: c_int) ?FileInfo {
    if (comptime is_vfs) {
        const info = vfs.fstat(fd) orelse return null;
        return .{ .size = @intCast(info.size), .mtime_sec = @divFloor(info.mtime_ms, 1000), .mtime_nsec = @mod(info.mtime_ms, 1000) * 1_000_000 };
    }
    if (builtin.os.tag == .windows) {
        const size = WinFile._filelengthi64(fd);
        if (size < 0) return null;
        const handle = WinFile._get_osfhandle(fd);
        var write_time: std.os.windows.FILETIME = undefined;
        if (WinFile.GetFileTime(handle, null, null, &write_time) == 0) return null;
        const t = filetimeToUnix(write_time);
        return .{ .size = @intCast(size), .mtime_sec = t.sec, .mtime_nsec = t.nsec };
    }
    if (builtin.os.tag == .linux) {
        if (comptime builtin.abi.isAndroid()) return androidFstat(fd);
        var buf: std.os.linux.Statx = undefined;
        const mask: std.os.linux.STATX = .{ .SIZE = true, .MTIME = true };
        const rc = std.c.statx(fd, "", std.os.linux.AT.EMPTY_PATH, mask, &buf);
        if (rc != 0) return null;
        return .{ .size = buf.size, .mtime_sec = buf.mtime.sec, .mtime_nsec = buf.mtime.nsec };
    }
    var st: std.c.Stat = undefined;
    if (std.c.fstat(fd, &st) != 0) return null;
    const mt = st.mtime();
    return .{ .size = @intCast(st.size), .mtime_sec = mt.sec, .mtime_nsec = mt.nsec };
}

/// `nox_fs_read_to_string_raw`/`writeAllToFile`/`nox_fs_copy_raw`nin ORTAK
/// aç/oku/yaz/kapat katmanı — Windows'ta `WinFile`nin ham `_open`/`_read`/
/// `_write`/`_close`sini, diğer platformlarda DOKUNULMADAN `std.c.open`/
/// `read`/`write`/`close`i çağırır.
/// `std.c.O` erişim kipi alanı platforma göre değişir (wasi: `.read`/`.write` bitleri, diğerleri: `ACCMODE`). `extra` yalnızca her platformda ortak olan
/// `CREAT`/`TRUNC`/`APPEND`/`DIRECTORY` bitlerini taşır.
const OExtra = struct { CREAT: bool = false, TRUNC: bool = false, APPEND: bool = false, DIRECTORY: bool = false };

fn oFlagsRead(extra: OExtra) std.c.O {
    var o: std.c.O = .{};
    if (comptime builtin.os.tag == .wasi) o.read = true else o.ACCMODE = .RDONLY;
    o.DIRECTORY = extra.DIRECTORY;
    return o;
}

fn oFlagsWrite(extra: OExtra) std.c.O {
    var o: std.c.O = .{};
    if (comptime builtin.os.tag == .wasi) o.write = true else o.ACCMODE = .WRONLY;
    o.CREAT = extra.CREAT;
    o.TRUNC = extra.TRUNC;
    o.APPEND = extra.APPEND;
    return o;
}

fn openFileRead(path: [*:0]const u8) c_int {
    if (comptime is_vfs) return vfs.open(std.mem.span(path), .read);
    if (builtin.os.tag == .windows) return WinFile._open(path, WinFile.O_RDONLY | WinFile.O_BINARY, 0);
    return std.c.open(path, oFlagsRead(.{}), @as(c_uint, 0));
}

fn openFileWrite(path: [*:0]const u8, append: bool) c_int {
    if (comptime is_vfs) return vfs.open(std.mem.span(path), if (append) .append else .write);
    if (builtin.os.tag == .windows) {
        const flags = WinFile.O_WRONLY | WinFile.O_CREAT | WinFile.O_BINARY | (if (append) WinFile.O_APPEND else WinFile.O_TRUNC);
        return WinFile._open(path, flags, 0o644);
    }
    const o = if (append) oFlagsWrite(.{ .CREAT = true, .APPEND = true }) else oFlagsWrite(.{ .CREAT = true, .TRUNC = true });
    return std.c.open(path, o, @as(c_uint, 0o644));
}

fn readFd(fd: c_int, buf: []u8) isize {
    if (comptime is_vfs) return vfs.read(fd, buf);
    if (builtin.os.tag == .windows) {
        const n = WinFile._read(fd, buf.ptr, @intCast(@min(buf.len, std.math.maxInt(c_uint))));
        return @intCast(n);
    }
    return std.c.read(fd, buf.ptr, buf.len);
}

fn writeFd(fd: c_int, buf: []const u8) isize {
    if (comptime is_vfs) return vfs.write(fd, buf);
    if (builtin.os.tag == .windows) {
        const n = WinFile._write(fd, buf.ptr, @intCast(@min(buf.len, std.math.maxInt(c_uint))));
        return @intCast(n);
    }
    return std.c.write(fd, buf.ptr, buf.len);
}

fn closeFd(fd: c_int) void {
    if (comptime is_vfs) return vfs.close(fd);
    if (builtin.os.tag == .windows) {
        _ = WinFile._close(fd);
    } else {
        _ = std.c.close(fd);
    }
}

/// Faz MN.2: bkz. `fiber.zig`nin belge notu — fiber İÇİNDE `Fiber.
/// fs_last_ok`e, DIŞINDA (senkron üst-düzey kod) BU yedeğe düşer.
threadlocal var g_fs_last_ok_fallback: bool = true;

fn fsLastOkPtr() *bool {
    if (bridge.currentFiber()) |f| return &f.fs_last_ok;
    return &g_fs_last_ok_fallback;
}

export fn nox_fs_last_op_ok() callconv(.c) i32 {
    return if (fsLastOkPtr().*) 1 else 0;
}

/// Faz III.3 (bkz. nox-teknik-spesifikasyon.md §3.69) — ÖNCEKİ sürüm
/// `std.heap.page_allocator`la BÜYÜYEN bir `ArrayListUnmanaged(u8)`e
/// okuyup SONRA `dupeToNoxStr` İLE İKİNCİ bir kopya çıkarıyordu (ÇAĞRI
/// başına 2 tahsis — `path.zig`nin EE.1-SONRASI `join` düzeltmesinden
/// ÖNCEKİ hâliyle AYNI desen, bkz. onun belge notu). Burada ÖNCE `fstat`
/// İLE GERÇEK dosya boyutu alınıp TEK bir `arc.nox_rc_alloc` yapılır,
/// doğrudan O BUFFER'a okunur — `path_bench`teki ~9.9x kazanımla AYNI
/// stratejinin `nox.fs`e uygulanışı (bkz. `benchmarks/fs_bench`). Dosya
/// okuma SIRASINDA BÜYÜRSE/küçülürse (nadir yarış) `fstat` ANINDAKİ
/// boyut ESAS alınır — bilinçli v1 basitleştirmesi.
export fn nox_fs_read_to_string_raw(rt: ?*anyopaque, path: ?[*:0]const u8) callconv(.c) ?[*:0]u8 {
    if (!embed.allowsPath(rt, path)) {
        fsLastOkPtr().* = false;
        return dupeToNoxStr(rt, "");
    }
    const p = path orelse {
        fsLastOkPtr().* = false;
        return dupeToNoxStr(rt, "");
    };

    const fd = openFileRead(p);
    if (fd < 0) {
        fsLastOkPtr().* = false;
        return dupeToNoxStr(rt, "");
    }
    defer closeFd(fd);

    const info = fstatCompat(fd) orelse {
        fsLastOkPtr().* = false;
        return dupeToNoxStr(rt, "");
    };
    const size: usize = @intCast(info.size);

    // v2.1.169: dosya içeriği DOĞRUDAN yeni bir Nox `str`in veri alanına okunur (`nox_str_alloc_buf`; önceden page_allocator tamponuna okunup `dupeToNoxStr` ile
    // ikinci kez kopyalanıyordu: 64 MiB'ta ~2x süre + mmap/sayfa hatası). Dosya okuma sırasında küçüldüyse (okunan < boyut) başlıktaki uzunluk düzeltilir.
    const data = str_mod.nox_str_alloc_buf(rt, size) orelse {
        fsLastOkPtr().* = false;
        return dupeToNoxStr(rt, "");
    };
    var total_read: usize = 0;
    while (total_read < size) {
        const n = readFd(fd, data[total_read..size]);
        if (n <= 0) break;
        total_read += @intCast(n);
    }
    if (total_read != size) {
        const hdr: *align(1) i64 = @ptrCast(data - abi_layout.STR_HEADER_SIZE);
        hdr.* = abi_layout.packStrHeader(total_read, abi_layout.STR_ASCII_UNKNOWN);
        data[total_read] = 0;
    }
    fsLastOkPtr().* = true;
    return @ptrCast(data);
}

fn writeAllToFile(append: bool, path: [*:0]const u8, content: [*:0]const u8) void {
    const fd = openFileWrite(path, append);
    if (fd < 0) {
        fsLastOkPtr().* = false;
        return;
    }
    defer closeFd(fd);

    const bytes = str_mod.nox_str_slice(content);
    var off: usize = 0;
    while (off < bytes.len) {
        const n = writeFd(fd, bytes[off..]);
        if (n <= 0) {
            fsLastOkPtr().* = false;
            return;
        }
        off += @intCast(n);
    }
    fsLastOkPtr().* = true;
}

export fn nox_fs_write_string_raw(rt: ?*anyopaque, path: ?[*:0]const u8, content: ?[*:0]const u8) callconv(.c) void {
    if (!embed.allowsPath(rt, path)) {
        fsLastOkPtr().* = false;
        return;
    }
    const p = path orelse {
        fsLastOkPtr().* = false;
        return;
    };
    const c = content orelse {
        fsLastOkPtr().* = false;
        return;
    };
    writeAllToFile(false, p, c);
}

/// Faz III.3 (bkz. nox-teknik-spesifikasyon.md §3.69) — `write_string`nin
/// AKSİNE dosyayı KISALTMAZ (`TRUNC` YOK), `content`i dosyanın SONUNA
/// ekler (`APPEND` — VAR OLMAYAN dosya İçin `CREAT` İLE OLUŞTURULUR, tıpkı
/// `write_string` gibi).
export fn nox_fs_append_string_raw(rt: ?*anyopaque, path: ?[*:0]const u8, content: ?[*:0]const u8) callconv(.c) void {
    if (!embed.allowsPath(rt, path)) {
        fsLastOkPtr().* = false;
        return;
    }
    const p = path orelse {
        fsLastOkPtr().* = false;
        return;
    };
    const c = content orelse {
        fsLastOkPtr().* = false;
        return;
    };
    writeAllToFile(true, p, c);
}

/// Faz EE.1 (bkz. nox-teknik-spesifikasyon.md §3.61) — `read_to_string`/
/// `write_string`nin AKSİNE bunlar `g_last_ok`ı HİÇ DOKUNMAZ/OKUMAZ: var
/// OLMAMA burada GEÇERLİ, BEKLENEN bir sonuçtur (kullanıcı `read_to_string`i
/// deneyip `FsError` yakalamak YERİNE ÖNCE sorabilir) — `.nox` sarmalayıcısı
/// (bkz. `stdlib/nox/fs.nox`) ASLA `raise` ETMEZ.
///
/// **`std.c.stat` DEĞİL, `access`/`open(O_DIRECTORY)`:** bu Zig sürümünün
/// `std.c.stat` cross-platform sarmalayıcısı aarch64-macOS İÇİN bağlı
/// DEĞİL (`private.stat` sembolü YOK — GERÇEKTEN derleme HATASI vererek
/// keşfedildi). `access`/`open` İSE HER platformda DOĞRUDAN bağlı,
/// TAM bir `stat` yapısına gerek OLMADAN "var mı"/"dizin mi" sorularını
/// yanıtlamaya YETERLİ.
export fn nox_fs_exists_raw(rt: ?*anyopaque, path: ?[*:0]const u8) callconv(.c) i32 {
    if (!embed.allowsPath(rt, path)) return 0;
    const p = path orelse return 0;
    if (comptime is_vfs) return if (vfs.stat(std.mem.span(p)) != null) 1 else 0;
    return if (std.c.access(p, std.c.F_OK) == 0) 1 else 0;
}

/// `O_DIRECTORY` İLE açmak YALNIZCA hedef GERÇEKTEN bir dizinse başarılı
/// olur (`ENOTDIR` İLE başarısız olur AKSİ HALDE) — TAM bir `stat`
/// olmadan "dizin mi" sorusunu GÜVENİLİR şekilde yanıtlar.
/// **Windows'ta `O_DIRECTORY` YOK** (Linux/BSD'ye özgü bir uzantı,
/// `std.c.O` zaten Windows'ta `void` — bkz. `WinFile`nin belge notu) —
/// `GetFileAttributesA` (TEK bir Win32 çağrısı, `FILE_ATTRIBUTE_DIRECTORY`
/// bitini KONTROL eder) KULLANILIR.
export fn nox_fs_is_dir_raw(rt: ?*anyopaque, path: ?[*:0]const u8) callconv(.c) i32 {
    if (!embed.allowsPath(rt, path)) return 0;
    const p = path orelse return 0;
    if (comptime is_vfs) return if (vfs.stat(std.mem.span(p))) |info| @intFromBool(info.is_dir) else 0;
    if (builtin.os.tag == .windows) {
        const attrs = WinFile.GetFileAttributesA(p);
        if (attrs == WinFile.INVALID_FILE_ATTRIBUTES) return 0;
        return if ((attrs & WinFile.FILE_ATTRIBUTE_DIRECTORY) != 0) 1 else 0;
    }
    const o_dir = oFlagsRead(.{ .DIRECTORY = true });
    const fd = std.c.open(p, o_dir, @as(c_uint, 0));
    if (fd < 0) return 0;
    _ = std.c.close(fd);
    return 1;
}

/// "Dosya" burada "var VE dizin DEĞİL" olarak TANIMLANIR (sembolik
/// link/özel dosya AYRIMI yapılmaz — `nox.fs`in ZATEN belgelenen v1
/// basitleştirmeleriyle TUTARLI, bkz. bu dosyanın modül-üstü notu).
export fn nox_fs_is_file_raw(rt: ?*anyopaque, path: ?[*:0]const u8) callconv(.c) i32 {
    if (!embed.allowsPath(rt, path)) return 0;
    const p = path orelse return 0;
    if (comptime is_vfs) return if (vfs.stat(std.mem.span(p))) |info| @intFromBool(!info.is_dir) else 0;
    if (std.c.access(p, std.c.F_OK) != 0) return 0;
    return if (nox_fs_is_dir_raw(rt, p) == 0) 1 else 0;
}

// Faz III.3 (bkz. nox-teknik-spesifikasyon.md §3.69) — `metadata()`nin
// Zig-tarafı: TEK bir `open`+`fstat`+`close` YAPIP sonucu `threadlocal`
// (Faz BB.1'in AYNI "iki gerçek OS iş parçacığı" gerekçesiyle) statiklere
// ÖNBELLEKLER; `stdlib/nox/fs.nox` (`DateTime`nin AYNI Nox-tarafı sınıf
// inşa deseniyle) İKİ AYRI accessor çağrısıyla `FileMetadata`yı kurar.
// **`std.c.stat` (yol-tabanlı) DEĞİL `std.c.fstat` (fd-tabanlı) kullanılır**
// — `is_dir_raw`nin belge notundaki "yol-tabanlı stat aarch64-macOS'ta
// bağlı değil" kısıtlaması YALNIZCA `std.c.stat`i etkiliyor, `fstat`
// (zaten AÇIK bir fd üzerinden) GERÇEKTEN test EDİLİP ÇALIŞTIĞI
// DOĞRULANDI.
/// Faz MN.2: bkz. `fsLastOkPtr`in AYNI fiber-affine+yedek deseni.
threadlocal var g_fs_last_size_fallback: i64 = 0;
threadlocal var g_fs_last_mtime_ms_fallback: i64 = 0;

fn fsLastSizePtr() *i64 {
    if (bridge.currentFiber()) |f| return &f.fs_last_size;
    return &g_fs_last_size_fallback;
}
fn fsLastMtimePtr() *i64 {
    if (bridge.currentFiber()) |f| return &f.fs_last_mtime_ms;
    return &g_fs_last_mtime_ms_fallback;
}

export fn nox_fs_stat_raw(rt: ?*anyopaque, path: ?[*:0]const u8) callconv(.c) void {
    if (!embed.allowsPath(rt, path)) {
        fsLastOkPtr().* = false;
        return;
    }
    const p = path orelse {
        fsLastOkPtr().* = false;
        return;
    };
    if (comptime is_vfs) {
        // Dizinler de sorgulanabilir (POSIX'te bir dizini `open(O_RDONLY)` ile açıp `fstat` etmek de çalışır).
        const info = vfs.stat(std.mem.span(p)) orelse {
            fsLastOkPtr().* = false;
            return;
        };
        fsLastSizePtr().* = info.size;
        fsLastMtimePtr().* = info.mtime_ms;
        fsLastOkPtr().* = true;
        return;
    }
    const fd = openFileRead(p);
    if (fd < 0) {
        fsLastOkPtr().* = false;
        return;
    }
    defer closeFd(fd);

    const info = fstatCompat(fd) orelse {
        fsLastOkPtr().* = false;
        return;
    };
    fsLastSizePtr().* = @intCast(info.size);
    fsLastMtimePtr().* = info.mtime_sec * 1000 + @divTrunc(@as(i64, @intCast(info.mtime_nsec)), 1_000_000);
    fsLastOkPtr().* = true;
}

export fn nox_fs_stat_size_raw() callconv(.c) i64 {
    return fsLastSizePtr().*;
}

export fn nox_fs_stat_mtime_ms_raw() callconv(.c) i64 {
    return fsLastMtimePtr().*;
}

/// Faz III.3 — `list[str]` DÖNÜŞ desteğinin (Alt-Faz F, `nox_strings_
/// split_raw`nin AYNI 8-bayt-uzunluk+8-bayt-kapasite+işaretçi başlık
/// düzeni — bkz. `strings.zig`nin belge notu) BAŞKA bir kullanıcısı.
/// `.`/`..` GİRDİLERİ ATLANIR (Python'un `os.listdir`/Rust'ın `read_dir`
/// İLE TUTARLI). Bu Zig sürümünde `std.fs.Dir`/`std.Io.Dir` bir `Io`
/// bağlamı GEREKTİRDİĞİNDEN (bu dosyanın modül-üstü notu — burada YOK),
/// HAM libc `opendir`/`readdir`/`closedir` KULLANILIR — Windows'ta İSE
/// (`readdir` `void`dir, bkz. `WinFile`nin belge notu) `FindFirstFileA`/
/// `FindNextFileA`/`FindClose` kullanılır (Win32'nin KENDİ dizin-listeleme
/// API'si, `path\*` joker deseni GEREKTİRİR).
fn collectDirNames(path: [*:0]const u8, names: *std.ArrayListUnmanaged([]const u8)) !void {
    if (comptime is_vfs) {
        // `wasm_vfs` adları `page_allocator` ile tahsis eder (bu dosyanın serbest bırakma yoluyla aynı).
        if (!vfs.readDir(std.mem.span(path), names)) return error.OpenDirFailed;
        return;
    }
    if (builtin.os.tag == .windows) {
        // `path` bu fonksiyonun C sözleşmesidir: Linux `opendir` gibi HAM
        // bir NUL-sonlu dizgi. `nox_str_slice` işaretçinin 8 bayt ÖNCESİNİ
        // uzunluk başlığı sanır; Zig testleri ve `std.c` yolları başlıksız
        // geçtiği için bu, Windows'ta yanlış bir dizini (ya da taşan bir
        // kalıbı) listeler. Nox `str` yükü de NUL ile biter, `span` ikisine
        // de uyar.
        var pattern_buf: [4096]u8 = undefined;
        const pattern = std.fmt.bufPrintZ(&pattern_buf, "{s}/*", .{std.mem.span(path)}) catch return error.PathTooLong;
        var data: WinFile.WIN32_FIND_DATAA = undefined;
        const h = WinFile.FindFirstFileA(pattern.ptr, &data);
        if (h == WinFile.INVALID_HANDLE_VALUE) return error.OpenDirFailed;
        defer _ = WinFile.FindClose(h);
        while (true) {
            const name = std.mem.sliceTo(&data.cFileName, 0);
            if (!std.mem.eql(u8, name, ".") and !std.mem.eql(u8, name, "..")) {
                const owned = try std.heap.page_allocator.dupe(u8, name);
                try names.append(std.heap.page_allocator, owned);
            }
            if (WinFile.FindNextFileA(h, &data) == 0) break;
        }
        return;
    }
    const dir = std.c.opendir(path) orelse return error.OpenDirFailed;
    defer _ = std.c.closedir(dir);
    while (std.c.readdir(dir)) |entry| {
        // wasi-libc: `struct dirent { ino_t d_ino; unsigned char d_type; char d_name[]; }` — Zig'in wasi `dirent` türü boştur.
        const name = if (comptime builtin.os.tag == .wasi)
            std.mem.sliceTo(@as([*:0]const u8, @ptrCast(@as([*]const u8, @ptrCast(entry)) + 9)), 0)
        else
            std.mem.sliceTo(&entry.name, 0);
        if (std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) continue;
        const owned = try std.heap.page_allocator.dupe(u8, name);
        try names.append(std.heap.page_allocator, owned);
    }
}

export fn nox_fs_read_dir_raw(rt: ?*anyopaque, path: ?[*:0]const u8) callconv(.c) ?*anyopaque {
    if (!embed.allowsPath(rt, path)) {
        fsLastOkPtr().* = false;
        return null;
    }
    const p = path orelse {
        fsLastOkPtr().* = false;
        return null;
    };

    var names: std.ArrayListUnmanaged([]const u8) = .empty;
    defer {
        for (names.items) |n| std.heap.page_allocator.free(n);
        names.deinit(std.heap.page_allocator);
    }
    collectDirNames(p, &names) catch {
        fsLastOkPtr().* = false;
        return null;
    };

    const raw = arc.nox_list_new(rt, names.items.len, FIELD_SLOT_SIZE) orelse {
        fsLastOkPtr().* = false;
        return null;
    };
    const bytes: [*]u8 = @ptrCast(raw);
    @as(*align(1) i64, @ptrCast(bytes)).* = @intCast(names.items.len);
    @as(*align(1) i64, @ptrCast(bytes + 8)).* = @intCast(names.items.len);
    for (names.items, 0..) |name, i| {
        const dup = dupeToNoxStr(rt, name) orelse {
            fsLastOkPtr().* = false;
            return null;
        };
        const slot = abi_layout.listData(bytes) + FIELD_SLOT_SIZE * i;
        @as(*align(1) i64, @ptrCast(slot)).* = @as(i64, @bitCast(@as(u64, @intFromPtr(dup))));
    }
    fsLastOkPtr().* = true;
    return @ptrCast(bytes);
}

/// Faz III.3 — TAŞINABİLİR (macOS'a-özgü `copyfile()` KULLANILMAZ):
/// kaynağı OKUYUP hedefe YAZAR, 4096-baytlık parçalar hâlinde (Nox `str`
/// yuvarlağına HİÇ GİRMEDEN — ARC tahsisi GEREKMEZ).
export fn nox_fs_copy_raw(rt: ?*anyopaque, src: ?[*:0]const u8, dst: ?[*:0]const u8) callconv(.c) void {
    if (!embed.allowsPath(rt, src) or !embed.allowsPath(rt, dst)) {
        fsLastOkPtr().* = false;
        return;
    }
    const s = src orelse {
        fsLastOkPtr().* = false;
        return;
    };
    const d = dst orelse {
        fsLastOkPtr().* = false;
        return;
    };

    const src_fd = openFileRead(s);
    if (src_fd < 0) {
        fsLastOkPtr().* = false;
        return;
    }
    defer closeFd(src_fd);

    const dst_fd = openFileWrite(d, false);
    if (dst_fd < 0) {
        fsLastOkPtr().* = false;
        return;
    }
    defer closeFd(dst_fd);

    var chunk: [4096]u8 = undefined;
    while (true) {
        const n = readFd(src_fd, &chunk);
        if (n < 0) {
            fsLastOkPtr().* = false;
            return;
        }
        if (n == 0) break;
        var off: usize = 0;
        const want: usize = @intCast(n);
        while (off < want) {
            const w = writeFd(dst_fd, chunk[off..want]);
            if (w <= 0) {
                fsLastOkPtr().* = false;
                return;
            }
            off += @intCast(w);
        }
    }
    fsLastOkPtr().* = true;
}

export fn nox_fs_rename_raw(rt: ?*anyopaque, old: ?[*:0]const u8, new: ?[*:0]const u8) callconv(.c) void {
    if (!embed.allowsPath(rt, old) or !embed.allowsPath(rt, new)) {
        fsLastOkPtr().* = false;
        return;
    }
    const o = old orelse {
        fsLastOkPtr().* = false;
        return;
    };
    const n = new orelse {
        fsLastOkPtr().* = false;
        return;
    };
    if (comptime is_vfs) {
        fsLastOkPtr().* = vfs.rename(std.mem.span(o), std.mem.span(n));
        return;
    }
    if (comptime builtin.os.tag == .windows) {
        // C `rename` Windows'ta var olan hedefin üzerine YAZMAZ (POSIX'ten farklı); `write_string_atomic` ve `rename` aynı anlamı taşısın diye
        // MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH kullanılır. Hedef bir dizinse yine başarısız olur.
        const w = struct {
            extern "kernel32" fn MoveFileExA(existing: [*:0]const u8, new_name: [*:0]const u8, flags: u32) callconv(.c) i32;
        };
        fsLastOkPtr().* = w.MoveFileExA(o, n, 0x1 | 0x8) != 0;
        return;
    }
    fsLastOkPtr().* = std.c.rename(o, n) == 0;
}

export fn nox_fs_remove_file_raw(rt: ?*anyopaque, path: ?[*:0]const u8) callconv(.c) void {
    if (!embed.allowsPath(rt, path)) {
        fsLastOkPtr().* = false;
        return;
    }
    const p = path orelse {
        fsLastOkPtr().* = false;
        return;
    };
    if (comptime is_vfs) {
        fsLastOkPtr().* = vfs.remove(std.mem.span(p));
        return;
    }
    fsLastOkPtr().* = std.c.unlink(p) == 0;
}

/// v2.2.198: POSIX izin bitleri (`chmod(path, mode & 0o7777)`). Windows'ta ve WASM sanal dosya sisteminde POSIX kipi yoktur:
/// dosya varsa başarılı sayılır (no-op), yoksa başarısız.
export fn nox_fs_set_mode_raw(rt: ?*anyopaque, path: ?[*:0]const u8, mode: i64) callconv(.c) void {
    if (!embed.allowsPath(rt, path)) {
        fsLastOkPtr().* = false;
        return;
    }
    const p = path orelse {
        fsLastOkPtr().* = false;
        return;
    };
    if (mode < 0 or mode > 0o7777) {
        fsLastOkPtr().* = false;
        return;
    }
    if (comptime is_vfs) {
        fsLastOkPtr().* = vfs.stat(std.mem.span(p)) != null;
        return;
    }
    if (comptime builtin.os.tag == .windows) {
        fsLastOkPtr().* = std.c.access(p, std.c.F_OK) == 0;
        return;
    }
    fsLastOkPtr().* = std.c.chmod(p, @intCast(mode)) == 0;
}

export fn nox_fs_create_dir_raw(rt: ?*anyopaque, path: ?[*:0]const u8) callconv(.c) void {
    if (!embed.allowsPath(rt, path)) {
        fsLastOkPtr().* = false;
        return;
    }
    const p = path orelse {
        fsLastOkPtr().* = false;
        return;
    };
    if (comptime is_vfs) {
        fsLastOkPtr().* = vfs.createDir(std.mem.span(p));
        return;
    }
    fsLastOkPtr().* = std.c.mkdir(p, 0o755) == 0;
}

/// Boş bir dizini siler (`rmdir`); boş değilse ya da yoksa başarısız olur. `remove_file` dizin silmez, bu yüzden ayrı bir işlemdir.
export fn nox_fs_remove_dir_raw(rt: ?*anyopaque, path: ?[*:0]const u8) callconv(.c) void {
    if (!embed.allowsPath(rt, path)) {
        fsLastOkPtr().* = false;
        return;
    }
    const p = path orelse {
        fsLastOkPtr().* = false;
        return;
    };
    if (comptime is_vfs) {
        fsLastOkPtr().* = vfs.removeDir(std.mem.span(p));
        return;
    }
    if (comptime builtin.os.tag == .windows) {
        const w = struct {
            extern "kernel32" fn RemoveDirectoryA(path: [*:0]const u8) callconv(.c) i32;
        };
        fsLastOkPtr().* = w.RemoveDirectoryA(p) != 0;
        return;
    }
    fsLastOkPtr().* = std.c.rmdir(p) == 0;
}

/// Akışlı dosya G/Ç (v2.0.69, Nova N.4): `read_to_string`/`write_string` bütün dosyayı belleğe alır; büyük dosyalar için
/// açık bir dosya tanımlayıcısı (`fd`) saf bir `int` olarak Nox tarafına verilir ve parça parça okunur/yazılır. `fd` bir
/// işaretçi DEĞİL, işletim sistemi tanımlayıcısıdır: Nox sınıfı (`FileReader`/`FileWriter`) onu tek sahip olarak tutar, çift
/// kapatmayı sınıf engeller. `nox_fs_last_op_ok` bu çağrılarda da son işlemin sonucunu bildirir.
///
/// `mode`: 0 = oku, 1 = yaz (kısalt/oluştur), 2 = sonuna ekle (oluştur). Başarısızlıkta `-1` döner.
export fn nox_fs_open_raw(rt: ?*anyopaque, path: ?[*:0]const u8, mode: i64) callconv(.c) i64 {
    if (!embed.allowsPath(rt, path)) {
        fsLastOkPtr().* = false;
        return -1;
    }
    const p = path orelse {
        fsLastOkPtr().* = false;
        return -1;
    };
    const fd: c_int = switch (mode) {
        0 => openFileRead(p),
        1 => openFileWrite(p, false),
        2 => openFileWrite(p, true),
        else => -1,
    };
    if (fd < 0) {
        fsLastOkPtr().* = false;
        return -1;
    }
    fsLastOkPtr().* = true;
    return fd;
}

/// En fazla `n` bayt okur; dosya sonuna gelinmedikçe tam `n` bayt döner (kısa okumalar içeride tamamlanır), dosya sonunda
/// kalan baytlar, daha sonra boş `str`. `n` en çok 64 MiB'tır (daha büyük istek bu sınıra kırpılır). Okuma hatasında boş
/// `str` ve `nox_fs_last_op_ok() == 0`.
export fn nox_fs_read_chunk_raw(rt: ?*anyopaque, fd: i64, n: i64) callconv(.c) ?[*:0]u8 {
    const max_chunk: i64 = 64 * 1024 * 1024;
    if (fd < 0 or n <= 0) {
        fsLastOkPtr().* = fd >= 0;
        return dupeToNoxStr(rt, "");
    }
    const want: usize = @intCast(@min(n, max_chunk));
    var stack_buf: [64 * 1024]u8 = undefined;
    const heap_buf: ?[]u8 = if (want > stack_buf.len) (std.heap.page_allocator.alloc(u8, want) catch null) else null;
    defer if (heap_buf) |b| std.heap.page_allocator.free(b);
    if (want > stack_buf.len and heap_buf == null) {
        fsLastOkPtr().* = false;
        return dupeToNoxStr(rt, "");
    }
    const buf: []u8 = if (heap_buf) |b| b else stack_buf[0..want];
    var total: usize = 0;
    while (total < want) {
        const got = readFd(@intCast(fd), buf[total..want]);
        if (got < 0) {
            fsLastOkPtr().* = false;
            return dupeToNoxStr(rt, "");
        }
        if (got == 0) break;
        total += @intCast(got);
    }
    fsLastOkPtr().* = true;
    return dupeToNoxStr(rt, buf[0..total]);
}

/// `content`in TÜM baytlarını (gömülü NUL dahil) `fd`ye yazar.
export fn nox_fs_write_fd_raw(fd: i64, content: ?[*:0]const u8) callconv(.c) void {
    const c = content orelse {
        fsLastOkPtr().* = false;
        return;
    };
    if (fd < 0) {
        fsLastOkPtr().* = false;
        return;
    }
    const bytes = str_mod.nox_str_slice(c);
    var off: usize = 0;
    while (off < bytes.len) {
        const n = writeFd(@intCast(fd), bytes[off..]);
        if (n <= 0) {
            fsLastOkPtr().* = false;
            return;
        }
        off += @intCast(n);
    }
    fsLastOkPtr().* = true;
}

/// v2.8.2 (Faz E2.1): dosyanın SHA-256 özeti, 64 KiB'lık parçalarla (dosya belleğe alınmaz). `nox.crypto.sha256_file`in çalışma zamanı tarafı
/// (`crypto.zig` çağırır; `nox.crypto` `nox.fs`e bağımlı olmasın — freestanding profilde `nox.fs` yasak). Açılamaz/okunamazsa `false`.
pub fn sha256File(rt: ?*anyopaque, path: ?[*:0]const u8, out: *[32]u8) bool {
    if (!embed.allowsPath(rt, path)) return false;
    const p = path orelse return false;
    const fd = openFileRead(p);
    if (fd < 0) return false;
    defer closeFd(fd);
    var h = std.crypto.hash.sha2.Sha256.init(.{});
    var buf: [64 * 1024]u8 = undefined;
    while (true) {
        const n = readFd(fd, &buf);
        if (n < 0) return false;
        if (n == 0) break;
        h.update(buf[0..@intCast(n)]);
    }
    h.final(out);
    return true;
}

/// v2.8.2 (Faz E2.2, Nyx 2): dosyayı `size` bayta KISALTIR (önek korunur, dosya belleğe alınmaz). `size` mevcut boyuttan büyükse ya da
/// negatifse başarısız (dosya değişmez); eşitse dokunulmaz. Dosya oluşturulmaz.
export fn nox_fs_truncate_raw(rt: ?*anyopaque, path: ?[*:0]const u8, size: i64) callconv(.c) void {
    fsLastOkPtr().* = false;
    if (!embed.allowsPath(rt, path)) return;
    const p = path orelse return;
    if (size < 0) return;
    const fd: c_int = if (comptime is_vfs)
        vfs.open(std.mem.span(p), .append)
    else if (builtin.os.tag == .windows)
        WinFile._open(p, WinFile.O_WRONLY | WinFile.O_BINARY, 0)
    else
        std.c.open(p, oFlagsWrite(.{}), @as(c_uint, 0));
    if (fd < 0) return;
    defer closeFd(fd);
    const info = fstatCompat(fd) orelse return;
    const cur: i64 = @intCast(info.size);
    if (size > cur) return;
    if (size == cur) {
        fsLastOkPtr().* = true;
        return;
    }
    fsLastOkPtr().* = if (comptime is_vfs)
        vfs.truncate(fd, @intCast(size))
    else if (builtin.os.tag == .windows)
        WinFile._chsize_s(fd, size) == 0
    else
        std.c.ftruncate(fd, @intCast(size)) == 0;
}

/// Mutlak konuma (dosya başından `offset` bayt) gider; yeni konumu döner, hata `-1`.
export fn nox_fs_seek_raw(fd: i64, offset: i64) callconv(.c) i64 {
    if (fd < 0 or offset < 0) {
        fsLastOkPtr().* = false;
        return -1;
    }
    const pos: i64 = if (comptime is_vfs)
        vfs.seek(@intCast(fd), offset)
    else if (builtin.os.tag == .windows)
        WinFile._lseeki64(@intCast(fd), offset, 0)
    else
        @intCast(std.c.lseek(@intCast(fd), @intCast(offset), std.c.SEEK.SET));
    fsLastOkPtr().* = pos >= 0;
    return pos;
}

/// Açık dosyanın şimdiki boyutu (bayt); hata `-1`.
export fn nox_fs_fd_size_raw(fd: i64) callconv(.c) i64 {
    if (fd < 0) {
        fsLastOkPtr().* = false;
        return -1;
    }
    const info = fstatCompat(@intCast(fd)) orelse {
        fsLastOkPtr().* = false;
        return -1;
    };
    fsLastOkPtr().* = true;
    return @intCast(info.size);
}

export fn nox_fs_close_raw(fd: i64) callconv(.c) void {
    if (fd < 0) return;
    closeFd(@intCast(fd));
}

/// Faz LL.4 (bkz. nox-teknik-spesifikasyon.md §3.71): testler `/tmp`i
/// SABİT bir yol olarak varsayıyordu — Windows'ta `/tmp` YOKTUR, GERÇEK
/// yazılabilir geçici dizin `%TEMP%` ortam değişkenidir (Windows'un
/// KENDİSİ HER ZAMAN AYARLAR). Diğer platformlarda DOKUNULMADAN `/tmp`
/// döner.
fn hostPid() u32 {
    if (builtin.os.tag == .windows) return std.os.windows.GetCurrentProcessId();
    return @intCast(std.c.getpid());
}

fn testTmpPrefix() []const u8 {
    if (builtin.os.tag == .windows) {
        if (std.c.getenv("TEMP")) |t| return std.mem.span(t);
        return "C:/Windows/Temp";
    }
    return "/tmp";
}

/// GitHub Actions Windows `TEMP` değeri
/// `C:\Users\runneradmin\AppData\Local\Temp` (39 bayt). Sonek + pid + NUL
/// 64 baytlık bir tamponu aşar (`NoSpaceLeft`). 512, bu önekleri ve
/// `max_path` altındaki test yollarını karşılar.
const test_path_cap = 512;

test "nox_fs_exists/is_file/is_dir_raw dogru sonuc doner" {
    const asap = @import("../alloc/asap.zig");
    const str = @import("../str.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    var full_buf: [128]u8 = undefined;
    const full_path = try std.fmt.bufPrintZ(&full_buf, "{s}/nox_ee1_fs_test_{d}.txt", .{ testTmpPrefix(), hostPid() });
    defer _ = std.c.unlink(full_path.ptr);

    try std.testing.expectEqual(@as(i32, 0), nox_fs_exists_raw(null, "/definitely/does/not/exist/nox_ee1_test"));

    // `content` (`path` DEĞİL — bkz. dosya başındaki `writeAllToFile`nin
    // AYRIMI) `nox_str_slice`den GEÇTİĞİNDEN GEÇERLİ bir Nox `str` başlığı
    // GEREKTİRİR; `path` argümanları İSE HAM libc syscall'larına (bkz.
    // `nox_fs_exists_raw` vb.) DOĞRUDAN geçtiğinden başlıksız KALABİLİR.
    const hi = str.nox_str_from_bytes(rt, "hi") orelse return error.AllocFailed;
    defer str.nox_str_release(rt, hi);
    nox_fs_write_string_raw(null, full_path.ptr, hi);
    try std.testing.expectEqual(@as(i32, 1), nox_fs_exists_raw(null, full_path.ptr));
    try std.testing.expectEqual(@as(i32, 1), nox_fs_is_file_raw(null, full_path.ptr));
    try std.testing.expectEqual(@as(i32, 0), nox_fs_is_dir_raw(null, full_path.ptr));

    const tmp_z = try std.fmt.allocPrintSentinel(std.heap.page_allocator, "{s}", .{testTmpPrefix()}, 0);
    defer std.heap.page_allocator.free(tmp_z);
    try std.testing.expectEqual(@as(i32, 1), nox_fs_exists_raw(null, tmp_z.ptr));
    try std.testing.expectEqual(@as(i32, 1), nox_fs_is_dir_raw(null, tmp_z.ptr));
    try std.testing.expectEqual(@as(i32, 0), nox_fs_is_file_raw(null, tmp_z.ptr));
}

test "Faz III.3: nox_fs_read_to_string_raw (fstat-tabanli tek-tahsis) dogru calisir" {
    const asap = @import("../alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    var full_buf: [test_path_cap]u8 = undefined;
    const full_path = try std.fmt.bufPrintZ(&full_buf, "{s}/nox_iii3_read_test_{d}.txt", .{ testTmpPrefix(), hostPid() });
    defer _ = std.c.unlink(full_path.ptr);

    const str = @import("../str.zig");
    const hello_world = str.nox_str_from_bytes(rt, "hello world") orelse return error.AllocFailed;
    defer str.nox_str_release(rt, hello_world);
    nox_fs_write_string_raw(rt, full_path.ptr, hello_world);
    try std.testing.expect(fsLastOkPtr().*);

    const content = nox_fs_read_to_string_raw(rt, full_path.ptr) orelse return error.Failed;
    defer str.nox_str_release(rt, content);
    try std.testing.expectEqualStrings("hello world", std.mem.sliceTo(content, 0));
    try std.testing.expect(fsLastOkPtr().*);
}

test "Faz III.3: nox_fs_append_string_raw dosyayi KISALTMAZ, SONUNA ekler" {
    const asap = @import("../alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    var full_buf: [test_path_cap]u8 = undefined;
    const full_path = try std.fmt.bufPrintZ(&full_buf, "{s}/nox_iii3_append_test_{d}.txt", .{ testTmpPrefix(), hostPid() });
    defer _ = std.c.unlink(full_path.ptr);

    const str = @import("../str.zig");
    const abc = str.nox_str_from_bytes(rt, "abc") orelse return error.AllocFailed;
    defer str.nox_str_release(rt, abc);
    const def = str.nox_str_from_bytes(rt, "def") orelse return error.AllocFailed;
    defer str.nox_str_release(rt, def);
    nox_fs_write_string_raw(rt, full_path.ptr, abc);
    nox_fs_append_string_raw(rt, full_path.ptr, def);
    try std.testing.expect(fsLastOkPtr().*);
    const content = nox_fs_read_to_string_raw(rt, full_path.ptr) orelse return error.Failed;
    defer str.nox_str_release(rt, content);
    try std.testing.expectEqualStrings("abcdef", std.mem.sliceTo(content, 0));
}

test "v2.8.2: nox_fs_truncate_raw kuyruğu keser, büyütmeyi/eksik dosyayı reddeder" {
    const asap = @import("../alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    var full_buf: [test_path_cap]u8 = undefined;
    const full_path = try std.fmt.bufPrintZ(&full_buf, "{s}/nox_truncate_test_{d}.txt", .{ testTmpPrefix(), hostPid() });
    defer _ = std.c.unlink(full_path.ptr);
    const str = @import("../str.zig");
    const data = str.nox_str_from_bytes(rt, "abcdef") orelse return error.AllocFailed;
    defer str.nox_str_release(rt, data);
    nox_fs_write_string_raw(rt, full_path.ptr, data);
    nox_fs_truncate_raw(rt, full_path.ptr, 10);
    try std.testing.expect(!fsLastOkPtr().*);
    nox_fs_truncate_raw(rt, full_path.ptr, 6);
    try std.testing.expect(fsLastOkPtr().*);
    nox_fs_truncate_raw(rt, full_path.ptr, 3);
    try std.testing.expect(fsLastOkPtr().*);
    const content = nox_fs_read_to_string_raw(rt, full_path.ptr) orelse return error.Failed;
    defer str.nox_str_release(rt, content);
    try std.testing.expectEqualStrings("abc", std.mem.sliceTo(content, 0));
    _ = std.c.unlink(full_path.ptr);
    nox_fs_truncate_raw(rt, full_path.ptr, 0);
    try std.testing.expect(!fsLastOkPtr().*);
}

test "v2.0.69: akisli okuma/yazma — parcali okuma, gomulu NUL, seek, buyuk parca, ekleme" {
    const asap = @import("../alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    const str = @import("../str.zig");

    var full_buf: [test_path_cap]u8 = undefined;
    const full_path = try std.fmt.bufPrintZ(&full_buf, "{s}/nox_stream_fs_test_{d}.bin", .{ testTmpPrefix(), hostPid() });
    defer _ = std.c.unlink(full_path.ptr);

    // 200 KiB'lık, gömülü NUL içeren desen; 64 KiB yığın tamponunu aşan parça yolunu da sınar.
    const total: usize = 200 * 1024;
    const pattern = try std.testing.allocator.alloc(u8, total);
    defer std.testing.allocator.free(pattern);
    for (pattern, 0..) |*b, i| b.* = @intCast((i * 31 + 7) % 256);

    const wfd = nox_fs_open_raw(rt, full_path.ptr, 1);
    try std.testing.expect(wfd >= 0);
    var off: usize = 0;
    while (off < total) {
        const end = @min(off + 50_000, total);
        const piece = str.nox_str_from_bytes(rt, pattern[off..end]) orelse return error.AllocFailed;
        defer str.nox_str_release(rt, piece);
        nox_fs_write_fd_raw(wfd, piece);
        try std.testing.expect(fsLastOkPtr().*);
        off = end;
    }
    try std.testing.expectEqual(@as(i64, @intCast(total)), nox_fs_fd_size_raw(wfd));
    nox_fs_close_raw(wfd);

    const rfd = nox_fs_open_raw(rt, full_path.ptr, 0);
    try std.testing.expect(rfd >= 0);
    var got: std.ArrayList(u8) = .empty;
    defer got.deinit(std.testing.allocator);
    while (true) {
        const chunk = nox_fs_read_chunk_raw(rt, rfd, 70_000) orelse return error.Failed;
        defer str.nox_str_release(rt, chunk);
        const bytes = str.nox_str_slice(chunk);
        if (bytes.len == 0) break;
        try std.testing.expect(bytes.len <= 70_000);
        try got.appendSlice(std.testing.allocator, bytes);
    }
    try std.testing.expectEqualSlices(u8, pattern, got.items);

    // seek + yeniden okuma
    try std.testing.expectEqual(@as(i64, 1000), nox_fs_seek_raw(rfd, 1000));
    const tail = nox_fs_read_chunk_raw(rt, rfd, 16) orelse return error.Failed;
    defer str.nox_str_release(rt, tail);
    try std.testing.expectEqualSlices(u8, pattern[1000..1016], str.nox_str_slice(tail));
    nox_fs_close_raw(rfd);

    // olmayan dosya ve geçersiz tanımlayıcı
    try std.testing.expectEqual(@as(i64, -1), nox_fs_open_raw(rt, "/definitely/does/not/exist/nox_stream", 0));
    try std.testing.expect(!fsLastOkPtr().*);
    const bad = nox_fs_read_chunk_raw(rt, -1, 10) orelse return error.Failed;
    defer str.nox_str_release(rt, bad);
    try std.testing.expectEqual(@as(usize, 0), str.nox_str_slice(bad).len);
    try std.testing.expect(!fsLastOkPtr().*);

    // ekleme kipi
    const afd = nox_fs_open_raw(rt, full_path.ptr, 2);
    try std.testing.expect(afd >= 0);
    const extra = str.nox_str_from_bytes(rt, "END") orelse return error.AllocFailed;
    defer str.nox_str_release(rt, extra);
    nox_fs_write_fd_raw(afd, extra);
    nox_fs_close_raw(afd);
    const sfd = nox_fs_open_raw(rt, full_path.ptr, 0);
    try std.testing.expectEqual(@as(i64, @intCast(total + 3)), nox_fs_fd_size_raw(sfd));
    nox_fs_close_raw(sfd);
}

test "Faz III.3: nox_fs_stat_raw boyut/mtime dogru doner" {
    const asap = @import("../alloc/asap.zig");
    const str = @import("../str.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    var full_buf: [test_path_cap]u8 = undefined;
    const full_path = try std.fmt.bufPrintZ(&full_buf, "{s}/nox_iii3_stat_test_{d}.txt", .{ testTmpPrefix(), hostPid() });
    defer _ = std.c.unlink(full_path.ptr);

    const digits = str.nox_str_from_bytes(rt, "12345") orelse return error.AllocFailed;
    defer str.nox_str_release(rt, digits);
    nox_fs_write_string_raw(null, full_path.ptr, digits);
    nox_fs_stat_raw(null, full_path.ptr);
    try std.testing.expect(fsLastOkPtr().*);
    try std.testing.expectEqual(@as(i64, 5), nox_fs_stat_size_raw());
    try std.testing.expect(nox_fs_stat_mtime_ms_raw() > 0);

    nox_fs_stat_raw(null, "/definitely/does/not/exist/nox_iii3_test");
    try std.testing.expect(!fsLastOkPtr().*);
}

test "Faz III.3: nox_fs_read_dir_raw dizin girdilerini dogru doner (./.. haric)" {
    const asap = @import("../alloc/asap.zig");
    const str = @import("../str.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    var dir_buf: [test_path_cap]u8 = undefined;
    const dir_path = try std.fmt.bufPrintZ(&dir_buf, "{s}/nox_iii3_readdir_{d}", .{ testTmpPrefix(), hostPid() });
    _ = std.c.mkdir(dir_path.ptr, 0o755);
    defer _ = std.c.rmdir(dir_path.ptr);

    const x_content = str.nox_str_from_bytes(rt, "x") orelse return error.AllocFailed;
    defer str.nox_str_release(rt, x_content);
    const y_content = str.nox_str_from_bytes(rt, "y") orelse return error.AllocFailed;
    defer str.nox_str_release(rt, y_content);

    var f1_buf: [test_path_cap]u8 = undefined;
    const f1_path = try std.fmt.bufPrintZ(&f1_buf, "{s}/nox_iii3_readdir_{d}/a.txt", .{ testTmpPrefix(), hostPid() });
    defer _ = std.c.unlink(f1_path.ptr);
    nox_fs_write_string_raw(null, f1_path.ptr, x_content);

    var f2_buf: [test_path_cap]u8 = undefined;
    const f2_path = try std.fmt.bufPrintZ(&f2_buf, "{s}/nox_iii3_readdir_{d}/b.txt", .{ testTmpPrefix(), hostPid() });
    defer _ = std.c.unlink(f2_path.ptr);
    nox_fs_write_string_raw(null, f2_path.ptr, y_content);

    const list_ptr = nox_fs_read_dir_raw(rt, dir_path.ptr) orelse return error.Failed;
    const bytes: [*]u8 = @ptrCast(list_ptr);
    const count: usize = @intCast(@as(*align(1) i64, @ptrCast(bytes)).*);

    var saw_a = false;
    var saw_b = false;
    var i: usize = 0;
    while (i < count) : (i += 1) {
        const addr: usize = @intCast(@as(u64, @bitCast(@as(*align(1) i64, @ptrCast(abi_layout.listData(bytes) + FIELD_SLOT_SIZE * i)).*)));
        const p: [*:0]u8 = @ptrFromInt(addr);
        defer str.nox_str_release(rt, p);
        const name = std.mem.sliceTo(p, 0);
        if (std.mem.eql(u8, name, "a.txt")) saw_a = true;
        if (std.mem.eql(u8, name, "b.txt")) saw_b = true;
    }
    // Sayım tutmazsa `expectEqual` döner; listeyi ÖNCE bırakmak sızıntı
    // raporunun asıl hatayı örtmesini engeller.
    arc.nox_list_release_raw(rt, list_ptr, FIELD_SLOT_SIZE);
    try std.testing.expectEqual(@as(usize, 2), count);
    try std.testing.expect(saw_a);
    try std.testing.expect(saw_b);
}

test "Faz III.3: nox_fs_copy_raw/rename_raw/remove_file_raw/create_dir_raw dogru calisir" {
    const asap = @import("../alloc/asap.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    const str = @import("../str.zig");
    var src_buf: [test_path_cap]u8 = undefined;
    const src_path = try std.fmt.bufPrintZ(&src_buf, "{s}/nox_iii3_copy_src_{d}.txt", .{ testTmpPrefix(), hostPid() });
    var dst_buf: [test_path_cap]u8 = undefined;
    const dst_path = try std.fmt.bufPrintZ(&dst_buf, "{s}/nox_iii3_copy_dst_{d}.txt", .{ testTmpPrefix(), hostPid() });
    var ren_buf: [test_path_cap]u8 = undefined;
    const ren_path = try std.fmt.bufPrintZ(&ren_buf, "{s}/nox_iii3_copy_ren_{d}.txt", .{ testTmpPrefix(), hostPid() });
    defer _ = std.c.unlink(src_path.ptr);
    defer _ = std.c.unlink(dst_path.ptr);
    defer _ = std.c.unlink(ren_path.ptr);

    const copy_me = str.nox_str_from_bytes(rt, "copy me") orelse return error.AllocFailed;
    defer str.nox_str_release(rt, copy_me);
    nox_fs_write_string_raw(rt, src_path.ptr, copy_me);
    nox_fs_copy_raw(null, src_path.ptr, dst_path.ptr);
    try std.testing.expect(fsLastOkPtr().*);
    {
        const content = nox_fs_read_to_string_raw(rt, dst_path.ptr) orelse return error.Failed;
        defer str.nox_str_release(rt, content);
        try std.testing.expectEqualStrings("copy me", std.mem.sliceTo(content, 0));
    }
    try std.testing.expectEqual(@as(i32, 1), nox_fs_exists_raw(null, src_path.ptr));

    nox_fs_rename_raw(null, dst_path.ptr, ren_path.ptr);
    try std.testing.expect(fsLastOkPtr().*);
    try std.testing.expectEqual(@as(i32, 0), nox_fs_exists_raw(null, dst_path.ptr));
    try std.testing.expectEqual(@as(i32, 1), nox_fs_exists_raw(null, ren_path.ptr));

    nox_fs_remove_file_raw(null, src_path.ptr);
    try std.testing.expect(fsLastOkPtr().*);
    try std.testing.expectEqual(@as(i32, 0), nox_fs_exists_raw(null, src_path.ptr));

    var dir_buf: [test_path_cap]u8 = undefined;
    const dir_path = try std.fmt.bufPrintZ(&dir_buf, "{s}/nox_iii3_mkdir_{d}", .{ testTmpPrefix(), hostPid() });
    defer _ = std.c.rmdir(dir_path.ptr);
    nox_fs_create_dir_raw(null, dir_path.ptr);
    try std.testing.expect(fsLastOkPtr().*);
    try std.testing.expectEqual(@as(i32, 1), nox_fs_is_dir_raw(null, dir_path.ptr));
}

// Faz BB.1: `g_last_ok`nin `threadlocal` OLMASININ, İKİ GERÇEK OS iş
// parçacığının AYNI ANDA `nox.fs` ÇAĞIRDIĞINDA birbirinin bayrağını
// EZMEDİĞİNİ kanıtlar — biri BAŞARISIZ (var olmayan yol), diğeri BAŞARILI
// (gerçek yazma+okuma) işlemi TEKRAR TEKRAR, AYNI ANDA yapar; HER iş
// parçacığı KENDİ `nox_fs_last_op_ok()` sonucunu GÖZLEMLER — paylaşılan bir
// bayrak OLSAYDI bu SONUÇLAR ARA SIRA birbirini EZERDİ.
test "g_last_ok threadlocal: iki gerçek OS iş parçacığı bağımsız bayrak görür" {
    const asap = @import("../alloc/asap.zig");
    const str = @import("../str.zig");
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    // Bu dosya ZATEN "ham libc çağrıları" katmanında (bkz. modül üstü not) —
    // `std.testing.tmpDir`/`std.Io.Dir` KARMAŞIKLIĞINDAN kaçınmak İÇİN
    // `/tmp` altında PID'e göre BENZERSİZ bir yol DOĞRUDAN inşa edilir.
    var full_buf: [test_path_cap]u8 = undefined;
    const full_path = try std.fmt.bufPrintZ(&full_buf, "{s}/nox_bb1_fs_test_{d}.txt", .{ testTmpPrefix(), hostPid() });
    defer _ = std.c.unlink(full_path.ptr);

    // `content` GEÇERLİ bir Nox `str` başlığı GEREKTİRDİĞİNDEN (bkz.
    // dosyanın üst kısmındaki testlerin AYNI notu) TEK bir headed `str`
    // İNŞA EDİLİP HER İKİ iş parçacığı ARASINDA (SADECE OKUNDUĞU İÇİN
    // GÜVENLE) PAYLAŞILIR.
    const hi = str.nox_str_from_bytes(rt, "hi") orelse return error.AllocFailed;
    defer str.nox_str_release(rt, hi);

    const Worker = struct {
        fn failing(iterations: usize, all_false: *bool) void {
            var i: usize = 0;
            while (i < iterations) : (i += 1) {
                _ = nox_fs_read_to_string_raw(null, "/definitely/does/not/exist/nox_bb1_test");
                if (nox_fs_last_op_ok() != 0) all_false.* = false;
            }
        }
        fn succeeding(iterations: usize, path: [*:0]const u8, content: [*:0]const u8, all_true: *bool) void {
            var i: usize = 0;
            while (i < iterations) : (i += 1) {
                nox_fs_write_string_raw(null, path, content);
                if (nox_fs_last_op_ok() == 0) all_true.* = false;
            }
        }
    };

    var all_false = true;
    var all_true = true;
    const thread_a = try std.Thread.spawn(.{}, Worker.failing, .{ 2000, &all_false });
    const thread_b = try std.Thread.spawn(.{}, Worker.succeeding, .{ 2000, full_path.ptr, hi, &all_true });
    thread_a.join();
    thread_b.join();

    try std.testing.expect(all_false);
    try std.testing.expect(all_true);
}
