//! `nox.http` sunucu Zig kabuğu — stdlib fazı §D.1.4 (bkz. nox-teknik-
//! spesifikasyon.md). İstemci kabuğunun (`http_client.zig`, D.1.3) AKSİNE
//! arka plan İŞ PARÇACIĞI KULLANMAZ — `runtime/async_rt/io.zig`nin D.0'da
//! kurulan `nonBlockingAccept`/`nonBlockingRead`/`nonBlockingWrite`i
//! üzerine KÜÇÜK, ÖZEL bir `std.Io.Reader`/`Writer` (yalnızca ZORUNLU
//! `stream`/`drain` fonksiyonlarını uygular, bkz. `Io/net.zig`nin KENDİ
//! soket Reader/Writer'ıyla AYNI desen) inşa edip DOĞRUDAN `std.http.Server`e
//! besler — bu, sunucunun GERÇEK fiber-native eşzamanlılıkla çalışmasını
//! sağlar (Keşif 1, bkz. plan dosyası): HER bağlantı KENDİ fiber'ında işlenir,
//! biri G/Ç beklerken (`receiveHead`/gövde okuma sırasında `EAGAIN` alıp
//! `suspendForIo`ya düşerse) zamanlayıcı BAŞKA bir bağlantının fiber'ına
//! GERÇEKTEN geçer (D.0'ın reaktörü sayesinde).
//!
//! **Bağlantı başına "ateşle-ve-unut" fiber (`Task[T]` SARMALAMADAN):**
//! `bridge.nox_async_spawn`ın `Task(i64)` sarmalayıcısı, sonucu `await_`
//! edilecek bir tutamaç VARSAYAR (`entryTrampoline`, işlev döndükten SONRA
//! `self.completed`/`self.result`ı YAZAR — işlev kendi `Task`ını kendi
//! SONUNDA yıkarsa bu bir kullanım-sonrası-serbest-bırakma olurdu). Bir HTTP
//! sunucusunun bağlantı işleyicileri İSE hiçbir zaman `await` EDİLMEZ (kabul
//! döngüsü bir SONRAKİ bağlantıyı beklemeye devam eder) — bu yüzden burada
//! `scheduler_mod.Scheduler`/`fiber_mod.Fiber`i (İKİSİ DE `pub`, Faz 21'den
//! beri) DOĞRUDAN kullanan, `Task` sarmalayıcısını ATLAYAN ayrı, minimal bir
//! "ateşle-ve-unut" spawn deseni uygulanır: `Fiber.create` + `scheduler.
//! live_count += 1` + `scheduler.markReady(fiber)` (`scheduler_mod.spawn`ın
//! KENDİ iç tarifiyle AYNI, yalnızca `Task` sarmalamadan) — fiber bittiğinde
//! `Scheduler.run()`ün MEVCUT temizleme yolu (`fiber.destroyKeepStack`+
//! `releaseStack`) OTOMATİK devreye girer, EK bir "task'ı yık" çağrısına
//! HİÇ GEREK KALMAZ.
//!
//! **`nox.http.serve`in çağrı-sitesi entegrasyonu (D.1.6) HENÜZ YOK:** bu
//! dosya, Nox'un `handle(req) -> HttpResponse` işlevini ÇAĞIRACAK per-call-site
//! sarmalayıcı (Keşif 5) İÇİN TEK bir genişletme noktası bırakır — `handler:
//! *const fn(?*anyopaque, ?*anyopaque) callconv(.c) ?*anyopaque` (bağlam,
//! istek tutamacı) -> yanıt tutamacı. D.1.6, `nox.http.serve(port, handle)`
//! çağrı sitesini bu imzaya uyan bir sarmalayıcıyı `nox_http_serve_raw`a
//! geçirecek şekilde ÇEVİRECEK; bu dosyanın KENDİ birim testi (aşağıda) BU
//! genişletme noktasını DOĞRUDAN (Nox'a hiç dokunmadan) elle sağlanan bir
//! Zig işleviyle egzersiz eder.

const std = @import("std");
const builtin = @import("builtin");
const posix = std.posix;
const asap = @import("../alloc/asap.zig");
const arc = @import("../alloc/arc.zig");
const dict_mod = @import("../collections/dict.zig");
const worker_pool_mod = @import("../async_rt/worker_pool.zig");
const bridge = @import("../async_rt/bridge.zig");
const io_mod = @import("../async_rt/io.zig");
const scheduler_mod = @import("../async_rt/scheduler.zig");
const fiber_mod = @import("../async_rt/fiber.zig");
const http_client = @import("http_client.zig");
const str_mod = @import("../str.zig");
const tls_server = @import("tls_server.zig");
const h2srv = @import("http2_server.zig");
const websocket_server = @import("websocket_server.zig");
const fiber_net = @import("fiber_net.zig");
const quic = @import("quic.zig");
const h3srv = @import("h3_server.zig");
const h3_client = @import("h3_client.zig");
const serve_text = @import("http_serve_text.zig");

/// Faz HH.7 (bkz. nox-teknik-spesifikasyon.md §3.68): okuma zaman aşımı —
/// bir bağlantı BAŞLIK/GÖVDE göndermeden bu süreden UZUN askıda kalırsa
/// (slowloris tarzı) bağlantı SESSİZCE kapatılır (bkz. `rawRead`in `Timeout`
/// dalı, `FiberReader.stream` üzerinden `receiveHead`/gövde döngüsüne
/// GENEL bir okuma hatası olarak YAYILIR — Q.5'in "reddetmenin KENDİSİ ek
/// kaynak tüketmemeli" ilkesiyle TUTARLI, hiçbir HTTP yanıtı YAZILMAZ).
const READ_TIMEOUT_MS: u32 = 30_000;
/// v1.158.0: yanıt yazma zaman aşımı (yavaş-okuyucu koruması, bkz. `io.nonBlockingWriteWithTimeout`).
const WRITE_TIMEOUT_MS: u32 = 30_000;

/// `nox.http.configure(...)`in süreç-genelinde ayarları (bkz. spec §3.324). `serve*` başlarken okur; çağrı `serve`den ÖNCE yapılmalıdır (çalışırken değiştirmek yalnızca YENİ bağlantıları etkiler).
/// Süreç-geneli çünkü ayarlar tüm worker'larda ortaktır (`serve_multicore`un her worker'ı modül durumunun kendi kopyasını taşır, ayar ise tek).
const ServeConfig = struct {
    max_body_bytes: std.atomic.Value(usize) = .init(MAX_REQUEST_BODY_BYTES),
    /// İstek satırı + başlıklar için bağlantı başına tampon (üst sınır = tek istek başlığının en çok boyutu). Eskiden sabit 4 KiB'tı: tarayıcı çerezleri bunu kolayca aşıp 431 aldırıyordu.
    max_header_bytes: std.atomic.Value(usize) = .init(DEFAULT_MAX_HEADER_BYTES),
    read_timeout_ms: std.atomic.Value(u32) = .init(READ_TIMEOUT_MS),
    max_concurrent: std.atomic.Value(usize) = .init(DEFAULT_MAX_CONCURRENT_CONNECTIONS),
    /// Graceful shutdown'da uçuştaki bağlantıların bitmesi için beklenecek en uzun süre.
    drain_timeout_ms: std.atomic.Value(u32) = .init(DEFAULT_DRAIN_TIMEOUT_MS),
    /// HTTP/2 (TLS'te ALPN `h2`, düz TCP'de `h2c` önceden bilinen): 1 = açık (varsayılan), 2 = kapalı.
    http2: std.atomic.Value(u8) = .init(1),
    /// Çok çekirdekli (`serve_multicore*`) dinleyici ailesi: 0 = IPv4 (varsayılan), 1 = IPv6 dual-stack (`::`, IPv4 istemciler de bağlanır), 2 = yalnızca IPv6. Windows'ta yok sayılır.
    ip_family: std.atomic.Value(u8) = .init(0),
    /// HTTP/3 (QUIC, OpenSSL >= 3.5): 0 = kapalı (varsayılan), 1 = açık. TLS sunucusuyla aynı port numarasında UDP dinler (`nox.http.set_http3`).
    http3: std.atomic.Value(u8) = .init(0),
    /// `configure(bind_address=...)` (v2.1.195, Pulse HTTP-004): 0 = tüm arayüzler (varsayılan), 4/6 = belirli bir IPv4/IPv6 literal'ine bağlan. Adres baytları aşağıdaki alanlarda.
    bind_family: std.atomic.Value(u8) = .init(0),
    bind_v4: std.atomic.Value(u32) = .init(0),
    bind_v6_lo: std.atomic.Value(u64) = .init(0),
    bind_v6_hi: std.atomic.Value(u64) = .init(0),
};
const DEFAULT_MAX_HEADER_BYTES: usize = 16 * 1024;
const MIN_HEADER_BYTES: usize = 4 * 1024;
const MAX_HEADER_BYTES_LIMIT: usize = 1024 * 1024;
const DEFAULT_DRAIN_TIMEOUT_MS: u32 = 10_000;
var g_serve_config: ServeConfig = .{};

/// `configure(bind_address=...)`: IPv4/IPv6 literal'i ayarlar (`""` = tüm arayüzler). Geçersiz bir adres 0 döner ve ayarı DEĞİŞTİRMEZ (çağıran hata verir: sessizce tüm arayüzlere açılmaz).
export fn nox_http_config_set_bind_raw(addr: ?[*:0]const u8) callconv(.c) i64 {
    const text = str_mod.nox_str_slice(addr orelse return 0);
    if (text.len == 0) {
        g_serve_config.bind_family.store(0, .monotonic);
        return 1;
    }
    if (std.Io.net.IpAddress.parseIp4(text, 0)) |a| {
        g_serve_config.bind_v4.store(@bitCast(a.ip4.bytes), .monotonic);
        g_serve_config.bind_family.store(4, .monotonic);
        return 1;
    } else |_| {}
    if (std.Io.net.IpAddress.parseIp6(text, 0)) |a| {
        g_serve_config.bind_v6_lo.store(std.mem.readInt(u64, a.ip6.bytes[0..8], .little), .monotonic);
        g_serve_config.bind_v6_hi.store(std.mem.readInt(u64, a.ip6.bytes[8..16], .little), .monotonic);
        g_serve_config.bind_family.store(6, .monotonic);
        return 1;
    } else |_| {}
    return 0;
}

fn configuredBind4() ?u32 {
    if (g_serve_config.bind_family.load(.monotonic) != 4) return null;
    return g_serve_config.bind_v4.load(.monotonic);
}

fn configuredBind6() ?[16]u8 {
    if (g_serve_config.bind_family.load(.monotonic) != 6) return null;
    var out: [16]u8 = undefined;
    std.mem.writeInt(u64, out[0..8], g_serve_config.bind_v6_lo.load(.monotonic), .little);
    std.mem.writeInt(u64, out[8..16], g_serve_config.bind_v6_hi.load(.monotonic), .little);
    return out;
}

/// Anahtar kodları `stdlib/nox/http.nox`daki `configure` ile eşleşir. Geçersiz/negatif değer yok sayılır (0 = varsayılanı koru).
export fn nox_http_config_set_raw(key: i64, value: i64) callconv(.c) void {
    if (value <= 0) return;
    if (key == 6) {
        g_serve_config.http2.store(if (value == 2) 2 else 1, .monotonic);
        tls_server.setHttp2Enabled(value != 2);
        return;
    }
    if (key == 8) {
        g_serve_config.http3.store(if (value == 2) 0 else 1, .monotonic);
        http_client.g_client_h3.store(if (value == 2) 0 else 1, .monotonic);
        return;
    }
    if (key == 7) {
        g_serve_config.ip_family.store(if (value == 2) 2 else 1, .monotonic);
        return;
    }
    const v: usize = @intCast(value);
    switch (key) {
        1 => g_serve_config.max_body_bytes.store(v, .monotonic),
        2 => g_serve_config.max_header_bytes.store(std.math.clamp(v, MIN_HEADER_BYTES, MAX_HEADER_BYTES_LIMIT), .monotonic),
        3 => g_serve_config.read_timeout_ms.store(@intCast(@min(v, std.math.maxInt(u32))), .monotonic),
        4 => g_serve_config.max_concurrent.store(v, .monotonic),
        5 => g_serve_config.drain_timeout_ms.store(@intCast(@min(v, std.math.maxInt(u32))), .monotonic),
        else => {},
    }
}

/// Graceful shutdown bayrağı (süreç-geneli): SIGTERM/SIGINT ya da `nox.http.shutdown()` ile kurulur. `serve*` kabul döngüleri yeni bağlantı almayı bırakır, uçuştaki istekler
/// biter, boştaki keep-alive bağlantılar kapatılır ve `serve` DÖNER (çağıran temizlik kodunu çalıştırabilir). Signal işleyicisinden yazıldığı için atomik, global olmak zorundadır.
var g_shutdown: std.atomic.Value(bool) = .init(false);
var g_signals_installed: std.atomic.Value(bool) = .init(false);

fn shuttingDown() bool {
    return g_shutdown.load(.acquire);
}

export fn nox_http_shutdown_raw() callconv(.c) void {
    g_shutdown.store(true, .release);
}

fn onTermSignal(sig: posix.SIG) callconv(.c) void {
    // İkinci sinyal: graceful bekleme yerine hemen çık (takılan bir handler süreci sonsuza dek tutmasın).
    if (g_shutdown.swap(true, .acq_rel)) std.c._exit(128 + @as(c_int, @intCast(@intFromEnum(sig))));
}

/// Windows (v2.2.2): Ctrl+C / Ctrl+Break / konsol kapatma / oturum kapatma / kapanış olayları graceful shutdown'a bağlanır (POSIX'in SIGINT/SIGTERM'iyle aynı: ilk olay `serve`i durdurur, ikincisi hemen çıkar).
fn winShutdownHandler(ctrl: u32) callconv(.winapi) i32 {
    switch (ctrl) {
        0, 1, 2, 5, 6 => {},
        else => return 0,
    }
    if (g_shutdown.swap(true, .acq_rel)) std.c._exit(130);
    return 1;
}

const win_console = if (builtin.os.tag == .windows) struct {
    extern "kernel32" fn SetConsoleCtrlHandler(handler: ?*const fn (u32) callconv(.winapi) i32, add: i32) callconv(.winapi) i32;
} else struct {};

/// POSIX'te SIGTERM/SIGINT'i, Windows'ta konsol olaylarını graceful shutdown'a bağlar (süreç başına bir kez).
fn installShutdownSignals() void {
    if (comptime builtin.os.tag == .windows) {
        if (g_signals_installed.swap(true, .acq_rel)) return;
        _ = win_console.SetConsoleCtrlHandler(winShutdownHandler, 1);
        return;
    }
    if (comptime builtin.os.tag == .freestanding or builtin.os.tag == .wasi) return;
    if (g_signals_installed.swap(true, .acq_rel)) return;
    const act: posix.Sigaction = .{
        .handler = .{ .handler = onTermSignal },
        .mask = posix.sigemptyset(),
        .flags = 0,
    };
    posix.sigaction(.TERM, &act, null);
    posix.sigaction(.INT, &act, null);
    // Kopan bir istemciye ikinci yazma SIGPIPE ile TÜM süreci öldürürdü (akışlı yanıtlarda ilk yazmadan sonra kaçınılmaz: `nox.http` `ResponseStream`). Sinyal yoksayılır; yazma yolları
    // EPIPE'ı `BrokenPipe` hatasına çevirir, bağlantı kapanır (Go ve Rust'ın varsayılanı da budur).
    const ign: posix.Sigaction = .{
        .handler = .{ .handler = posix.SIG.IGN },
        .mask = posix.sigemptyset(),
        .flags = 0,
    };
    posix.sigaction(.PIPE, &ign, null);
}

/// Faz LL.5 (bkz. nox-teknik-spesifikasyon.md §3.71): `std.c.close`
/// (CRT fd-tablosu İçin) Windows SOCKET'leri İçin GEÇERSİZDİR —
/// `closesocket` (Winsock) KULLANILIR.
fn closeSocket(fd: posix.fd_t) void {
    if (builtin.os.tag == .windows) {
        const sock = @intFromPtr(fd);
        // Okunmamış istemci verisi varken `closesocket` RST gönderir ve istemci yanıtı (ör. 413/431) okuyamadan kaybeder. Önce FIN gönder, sonra gelmiş veriyi (bloklamadan) at.
        _ = io_mod.WinSock.shutdown(sock, 1);
        var scratch: [4096]u8 = undefined;
        var drained: usize = 0;
        while (drained < 256 * 1024) {
            const n = io_mod.WinSock.recv(sock, &scratch, scratch.len, 0);
            if (n <= 0) break;
            drained += @intCast(n);
        }
        _ = io_mod.WinSock.closesocket(sock);
    } else {
        _ = std.c.close(fd);
    }
}

/// Faz LL.5: `posix.fd_t` Windows'ta bir İŞARETÇİ (`HANDLE`), diğer
/// platformlarda bir `c_int`tir — bu iki yardımcı, ham bir `i64` İLE
/// (`nox.thread`nin iş-parçacıkları-arası aktarım tipi, bkz.
/// `nox_http_listen_fd`nin belge notu) ARADA platform-koşulsuz ÇEVİRİ
/// yapar.
fn fdToI64(fd: posix.fd_t) i64 {
    if (builtin.os.tag == .windows) return @intCast(@intFromPtr(fd));
    return @intCast(fd);
}
fn i64ToFd(v: i64) posix.fd_t {
    if (builtin.os.tag == .windows) return @ptrFromInt(@as(usize, @intCast(v)));
    return @intCast(v);
}

/// Testlerin `fcntl(fd, F_GETFD)` İLE yaptığı "hâlâ AÇIK mı" denetiminin
/// platform-nötr eşdeğeri — `F` Windows'ta `void` OLDUĞUNDAN (bkz.
/// `io.zig`nin AYNI bulgusu) `getsockname`in BAŞARILI olup OLMADIĞINA
/// bakılır (kapalı/geçersiz bir SOCKET `WSAENOTSOCK` İLE başarısız olur).
fn socketIsOpen(fd: posix.fd_t) bool {
    if (builtin.os.tag == .windows) {
        var waddr: std.os.windows.ws2_32.sockaddr.in = undefined;
        var wlen: i32 = @sizeOf(std.os.windows.ws2_32.sockaddr.in);
        return io_mod.WinSock.getsockname(@intFromPtr(fd), &waddr, &wlen) == 0;
    }
    return std.c.fcntl(fd, std.c.F.GETFD) >= 0;
}

fn rawRead(scheduler: ?*scheduler_mod.Scheduler, fd: posix.fd_t, buf: []u8, read_timeout_ms: u32) !usize {
    if (scheduler) |s| return io_mod.nonBlockingReadWithTimeout(s, fd, buf, read_timeout_ms);
    if (builtin.os.tag == .windows) {
        while (true) {
            const rc = io_mod.WinSock.recv(@intFromPtr(fd), buf.ptr, @intCast(buf.len), 0);
            if (rc >= 0) return @intCast(rc);
            return error.Unexpected;
        }
    }
    while (true) {
        const rc = std.c.read(fd, buf.ptr, buf.len);
        if (rc >= 0) return @intCast(rc);
        switch (posix.errno(rc)) {
            .INTR => continue,
            else => |e| return posix.unexpectedErrno(e),
        }
    }
}

fn rawWriteAll(scheduler: ?*scheduler_mod.Scheduler, fd: posix.fd_t, bytes: []const u8) !void {
    var off: usize = 0;
    while (off < bytes.len) {
        const n = if (scheduler) |s|
            try io_mod.nonBlockingWriteWithTimeout(s, fd, bytes[off..], WRITE_TIMEOUT_MS)
        else if (builtin.os.tag == .windows) blk: {
            const rc = io_mod.WinSock.send(@intFromPtr(fd), bytes[off..].ptr, @intCast(bytes.len - off), 0);
            if (rc < 0) return error.Unexpected;
            break :blk @as(usize, @intCast(rc));
        } else blk: {
            while (true) {
                const rc = std.c.write(fd, bytes[off..].ptr, bytes.len - off);
                if (rc >= 0) break :blk @as(usize, @intCast(rc));
                switch (posix.errno(rc)) {
                    .INTR => continue,
                    .PIPE, .CONNRESET => return error.BrokenPipe,
                    else => |e| return posix.unexpectedErrno(e),
                }
            }
        };
        off += n;
    }
}

/// `stream`i (tek ZORUNLU `Io.Reader.VTable` alanı) D.0'ın `nonBlockingRead`ine
/// (fiber içi) ya da sıradan bloklayan `read()`e (fiber dışı) delege eder —
/// istemci kabuğunun `bridge.currentFiberScheduler` dual-path desenIYLE AYNI.
const FiberReader = struct {
    interface: std.Io.Reader,
    fd: posix.fd_t,
    scheduler: ?*scheduler_mod.Scheduler,
    read_timeout_ms: u32,

    fn init(fd: posix.fd_t, scheduler: ?*scheduler_mod.Scheduler, buffer: []u8, read_timeout_ms: u32) FiberReader {
        return .{
            .interface = .{ .vtable = &.{ .stream = stream }, .buffer = buffer, .seek = 0, .end = 0 },
            .fd = fd,
            .scheduler = scheduler,
            .read_timeout_ms = read_timeout_ms,
        };
    }

    fn stream(io_r: *std.Io.Reader, io_w: *std.Io.Writer, limit: std.Io.Limit) std.Io.Reader.StreamError!usize {
        const self: *FiberReader = @alignCast(@fieldParentPtr("interface", io_r));
        const dest = limit.slice(try io_w.writableSliceGreedy(1));
        const n = rawRead(self.scheduler, self.fd, dest, self.read_timeout_ms) catch return error.ReadFailed;
        if (n == 0) return error.EndOfStream;
        io_w.advance(n);
        return n;
    }
};

/// `drain`i (tek ZORUNLU `Io.Writer.VTable` alanı) AYNI dual-path desenle
/// gerçek bir soket yazmasına çevirir — HER `drain` çağrısı `buffer`+`data`
/// (+`splat` tekrarı) TAMAMEN yazılana kadar döngüde bekler (kısmi yazma
/// muhasebesiyle UĞRAŞILMAZ — basitlik İÇİN bilinçli, `Writer.consume`in
/// TÜM baytların yazıldığını varsayan tek-seferlik çağrısı yeterli).
const FiberWriter = struct {
    interface: std.Io.Writer,
    fd: posix.fd_t,
    scheduler: ?*scheduler_mod.Scheduler,

    fn init(fd: posix.fd_t, scheduler: ?*scheduler_mod.Scheduler, buffer: []u8) FiberWriter {
        return .{
            .interface = .{ .vtable = &.{ .drain = drain }, .buffer = buffer },
            .fd = fd,
            .scheduler = scheduler,
        };
    }

    fn drain(io_w: *std.Io.Writer, data: []const []const u8, splat: usize) std.Io.Writer.Error!usize {
        const self: *FiberWriter = @alignCast(@fieldParentPtr("interface", io_w));
        rawWriteAll(self.scheduler, self.fd, io_w.buffered()) catch return error.WriteFailed;
        for (data[0 .. data.len - 1]) |chunk| {
            rawWriteAll(self.scheduler, self.fd, chunk) catch return error.WriteFailed;
        }
        const pattern = data[data.len - 1];
        var i: usize = 0;
        while (i < splat) : (i += 1) {
            rawWriteAll(self.scheduler, self.fd, pattern) catch return error.WriteFailed;
        }
        const total = io_w.end + std.Io.Writer.countSplat(data, splat);
        return io_w.consume(total);
    }
};

/// Faz DD.1 (bkz. nox-teknik-spesifikasyon.md §3.60) — `owns_fd`:
/// `nox_http_server_close`in `listen_fd`yi GERÇEKTEN `close()`LAYIP
/// LAMAYACAĞINI belirler. Çok-çekirdekli sunum, TEK bir `listen_fd`yi
/// BİRDEN FAZLA bağımsız iş parçacığı/`ServerHandle` arasında PAYLAŞIR
/// (bkz. `nox_http_server_from_fd`) — paylaşılan bir fd'yi KOŞULSUZ
/// kapatmak, HENÜZ o fd üzerinde `accept()` bekleyen DİĞER iş
/// parçacıklarını "bad file descriptor" ile keserdi. `true` YALNIZCA
/// `nox_http_server_listen`in KENDİSİ fd'yi `socket()`/`bind()`/`listen()`
/// İLE YARATTIĞINDA (fd'nin GERÇEK sahibi OLDUĞUNDA).
const ServerHandle = struct {
    listen_fd: posix.fd_t,
    owns_fd: bool,
    /// Faz "sunucu-tarafı TLS" (bkz. plan dosyası): `SSL_CTX*`, düz-metin
    /// sunucular İçin `null`. `owns_tls_ctx` YALNIZCA bu bağlamı YARATAN
    /// `ServerHandle` İçin `true`dur (`owns_fd`in AYNI disiplini —
    /// `serve_multicore`nin PAYLAŞILAN bağlamını her worker'ın KENDİ
    /// `ServerHandle`ı SERBEST BIRAKMAMALI).
    tls_ctx: ?*anyopaque = null,
    owns_tls_ctx: bool = false,
    /// HTTP/3 için PEM yolları (yalnızca bağlamı yöntemin kendisi kuran `listen_tls`/`from_fd_tls_owned`); `gpa` ile ayrılmış, `nox_http_server_close` bırakır.
    tls_cert: ?[:0]u8 = null,
    tls_key: ?[:0]u8 = null,
    /// v2.9.0 (E4.6): `serve_multicore_tls` worker'ı — HTTP/3 UDP dinleyicisi aynı porta `SO_REUSEPORT` ile bağlanır (her worker kendi QUIC
    /// motorunu çalıştırır; Linux datagramları 4'lü özetle worker'lara dağıtır).
    h3_shared: bool = false,
};

/// `nox_http_server_listen`in socket/bind/listen mantığı — Faz DD.1'de
/// `nox_http_listen_fd`in de (ham fd'yi `ServerHandle` SARMADAN, saf bir
/// `int` olarak dönmesi için) kullanabilmesi için ÇIKARILDI. `port = 0`
/// İSE OS boş bir port ATAR.
///
/// **BULUNDU, GERÇEK bir hata (`services/noxpkg/` inşa edilirken, bkz.
/// proje belleği "noxc add/delete/publish + noxpkg merkezi sunucusu"
/// fazı — task_d6eb2053):** ÖNCEDEN bağlama adresi SABİT `127.0.0.1`
/// (`0x7f000001`) idi — Docker'ın NORMAL port-yönlendirmesi (`ports:
/// "host:container"`, konteynerin KENDİ ağ ad alanından host'a bağlanan
/// bir NAT köprüsü) bu YÜZDEN SESSİZCE ULAŞAMIYORDU (yalnızca konteynerin
/// KENDİ loopback'inden erişilebilirdi, host'un DIŞINDAN DEĞİL). DÜZELTME:
/// `0.0.0.0` (`INADDR_ANY`, `addr=0`) — Python `http.server`/Node `http.
/// createServer().listen(port)` GİBİ diğer dillerin STANDART sunucu
/// API'leriyle TUTARLI varsayılan. `127.0.0.1` HÂLÂ erişilebilir (TÜM
/// arayüzlere bağlanmak loopback'i DIŞLAMAZ) — bu YÜZDEN mevcut testler
/// (`testConnect`, aşağıda) DEĞİŞİKLİKSİZ geçer. Yalnızca-loopback
/// GÜVENLİK izolasyonu İSTEYEN dağıtımlar (ör. `services/noxpkg/`nin
/// KENDİ "sadece Cloudflare Tunnel" tasarımı) BUNU konteyner/güvenlik-
/// duvarı SEVİYESİNDE (ör. Docker `network_mode: host` + host'un KENDİ
/// güvenlik duvarı, YA DA container'ı yalnızca `127.0.0.1:port:port`
/// PORT-EŞLEMESİYLE yayınlamak) SAĞLAMALIDIR — bu artık dil-seviyesinde
/// ZORLANMIYOR, çünkü "sunucu varsayılan olarak yalnızca loopback'e
/// bağlanır" davranışı GENEL kullanım İçin SÜRPRİZ BOZUCUYDU (bu HATANIN
/// KENDİSİ bunun KANITI).
fn bindAndListen(port: i64, reuse_port: bool) ?posix.fd_t {
    // Belirli bir IPv6 adresi seçildiyse IPv6 yolu kullanılır.
    if (configuredBind6() != null) return bindAndListenV6(port, true, reuse_port);
    const want_v4: u32 = configuredBind4() orelse 0;
    if (builtin.os.tag == .windows) {
        // Faz MN.11: Windows'ta `SO_REUSEPORT` YOK (Zig 0.16'nın `ws2_32.zig`
        // bağlamalarında doğrulandı, sadece `SO_REUSEADDR` VAR — VE onun
        // semantiği POSIX'ten TEMELDEN FARKLI, port "çalma"ya İZİN VERİR,
        // yük dengelemeye DEĞİL) — `reuse_port` BURADA HİÇ KULLANILMAZ,
        // ÇAĞIRAN (`nox_http_server_listen_multicore_worker*`) Windows'ta
        // KENDİ süreç-geneli önbelleğiyle PAYLAŞIM sağlar (bkz. AŞAĞIDAKİ
        // `windows_listen_cache`).
        io_mod.ensureWinsock();
        const ws = io_mod.WinSock;
        const fd = ws.socket(ws.AF_INET, ws.SOCK_STREAM, 0);
        if (fd == ws.INVALID_SOCKET) return null;
        var reuse: c_int = 1;
        _ = ws.setsockopt(fd, ws.SOL_SOCKET, ws.SO_REUSEADDR, &reuse, @sizeOf(c_int));

        var addr: std.os.windows.ws2_32.sockaddr.in = .{
            .port = std.mem.nativeToBig(u16, @intCast(port)),
            .addr = want_v4,
        };
        if (ws.bind(fd, &addr, @sizeOf(std.os.windows.ws2_32.sockaddr.in)) != 0) {
            _ = ws.closesocket(fd);
            return null;
        }
        if (ws.listen(fd, 1024) != 0) {
            _ = ws.closesocket(fd);
            return null;
        }
        return @ptrFromInt(fd);
    }

    const fd = std.c.socket(std.c.AF.INET, std.c.SOCK.STREAM, 0);
    if (fd < 0) return null;
    var reuse: c_int = 1;
    _ = std.c.setsockopt(fd, std.c.SOL.SOCKET, std.c.SO.REUSEADDR, &reuse, @sizeOf(c_int));
    // Faz MN.11 (bkz. proje planı — kullanıcının "8 worker ping 1
    // worker'dan yavaş" raporunun kök nedeni): `serve_multicore`nin HER
    // worker'ının artık KENDİ BAĞIMSIZ soketini BU bayrakla açması İçİn
    // — TEK bir paylaşılan fd + N kqueue/epoll instance'ının OS-seviyesi
    // "thundering herd" maliyetini (standalone bir C deneyiyle KANITLANDI)
    // ORTADAN KALDIRIR. SADECE `reuse_port=true` İKEN (yalnızca YENİ
    // multicore-worker yolu) set edilir — `nox.http.listen()`/`serve`/
    // `serve_tls`nin 4 MEVCUT çağrı sitesi `false` geçer, "aynı porta
    // ikinci bağlanma denemesi hata verir" sözleşmesi KORUNUR.
    if (reuse_port) {
        _ = std.c.setsockopt(fd, std.c.SOL.SOCKET, std.c.SO.REUSEPORT, &reuse, @sizeOf(c_int));
    }

    var addr: std.c.sockaddr.in = .{
        .port = std.mem.nativeToBig(u16, @intCast(port)),
        .addr = want_v4,
    };
    if (std.c.bind(fd, @ptrCast(&addr), @sizeOf(std.c.sockaddr.in)) != 0) {
        _ = closeSocket(fd);
        return null;
    }
    // Faz HH.1 (bkz. nox-teknik-spesifikasyon.md §3.6X): ÖNCEDEN 128 —
    // `benchmarks/http_compare/zig_server.zig`nin KARŞILAŞTIRMA sunucusu
    // ZATEN 1024 kullanıyordu, Nox'un KENDİSİ dezavantajlı bir backlog İLE
    // ölçülüyordu. Düşük backlog + (Faz MN.11'DEN ÖNCE) `serve_multicore`nin
    // N iş parçacığının AYNI fd üzerinde thundering-herd `accept()`i
    // BİRLİKTE, yüksek eşzamanlılıkta gözlemlenen bağlantı reddi/soket
    // hatalarının BİR bileşeniydi — Faz MN.11 `SO_REUSEPORT` İLE bu
    // paylaşılan-fd sorununu ORTADAN KALDIRDI (bkz. yukarıdaki not).
    if (std.c.listen(fd, 1024) != 0) {
        _ = closeSocket(fd);
        return null;
    }
    return fd;
}

/// `0.0.0.0:port`e (TÜM arayüzler, bkz. `bindAndListen`nin belge notu)
/// bağlanıp dinlemeye başlar. `port = 0` İSE OS boş bir port ATAR —
/// gerçek portu `nox_http_server_port`la öğren.
export fn nox_http_server_listen(rt: ?*anyopaque, port: i64) callconv(.c) ?*anyopaque {
    const state: *asap.RuntimeState = @ptrCast(@alignCast(rt orelse return null));
    const fd = bindAndListenShared(port) orelse return null;

    const handle = state.allocator().create(ServerHandle) catch {
        _ = closeSocket(fd);
        return null;
    };
    handle.* = .{ .listen_fd = fd, .owns_fd = true };
    return handle;
}

/// stderr'e tek satırlık bir TLS yapılandırma tanısı basar — kullanıcı
/// seçimi (bkz. plan dosyası): SSL_CTX yükleme hatası (libssl yok, yanlış
/// cert/key yolu, eşleşmeyen cert/key) sessizce yutulmaz, ama davranış
/// (mevcut `serve`/`serve_fd`/`serve_multicore`nin bind-hatası davranışıyla
/// TUTARLI) YİNE DE "sunucu hiçbir şey yapmadan döner" olarak kalır.
fn logTlsCtxFailure(reason: tls_server.CtxError) void {
    const msg = switch (reason) {
        .lib_load_failed => "could not load libssl (it may not be installed, or it was not found via NOX_OPENSSL_LIB/PATH)",
        .cert_file_failed => "could not use the certificate file (the path may be wrong or it is not in PEM format)",
        .key_file_failed => "could not use the key file (the path may be wrong or it is not in PEM format)",
        .key_mismatch => "the key does not match the certificate",
    };
    std.debug.print("nox.http.serve_tls: could not create the TLS context: {s}\n", .{msg});
}

/// Faz "sunucu-tarafı TLS": `nox_http_server_listen`in AYNISI, AMA
/// bağlanılan soketin ÜZERİNE bir `SSL_CTX` (PEM cert+key'den) İNŞA
/// EDİLİR. Başarısız OLURSA (bkz. `logTlsCtxFailure`) soket kapatılıp
/// `null` döner.
export fn nox_http_server_listen_tls(rt: ?*anyopaque, port: i64, cert_path: ?[*:0]const u8, key_path: ?[*:0]const u8) callconv(.c) ?*anyopaque {
    const state: *asap.RuntimeState = @ptrCast(@alignCast(rt orelse return null));
    const cp = cert_path orelse return null;
    const kp = key_path orelse return null;
    const fd = bindAndListenShared(port) orelse return null;
    var ctx_err: tls_server.CtxError = undefined;
    const ctx = tls_server.newServerCtx(cp, kp, &ctx_err, h2srv.supported) orelse {
        logTlsCtxFailure(ctx_err);
        _ = closeSocket(fd);
        return null;
    };

    const handle = state.allocator().create(ServerHandle) catch {
        tls_server.freeServerCtx(ctx);
        _ = closeSocket(fd);
        return null;
    };
    handle.* = .{ .listen_fd = fd, .owns_fd = true, .tls_ctx = ctx, .owns_tls_ctx = true };
    rememberTlsPaths(state.allocator(), handle, cp, kp);
    return handle;
}

/// Faz DD.1 — `bindAndListen`i çağırıp ham fd'yi (ya da hatada `-1`)
/// DOĞRUDAN döner, hiçbir `ServerHandle` YARATMAZ. Bu ham `int`, `nox.
/// thread`in ZATEN desteklediği iş-parçacıkları-arası aktarım
/// tiplerinden biridir (bkz. `thread_bridge.zig`) — çok-çekirdekli
/// sunumun TEMEL taşı: TEK bir dinleme soketi, `nox_http_server_from_fd`
/// İLE N bağımsız iş parçacığına DAĞITILABİLİR (her biri KENDİ kqueue/
/// epoll'ıyla AYNI fd üzerinde `accept()` çağırır — işletim sistemi
/// düzeyinde standart, güvenli bir davranış, nginx worker'larının
/// PAYLAŞILAN bir dinleme soketini KENDİ epoll'larıyla izlemesiyle AYNI
/// desen; bkz. `nonBlockingAccept`in ÇAĞIRANIN KENDİ zamanlayıcısı
/// üzerinden kayıt yaptığı `io.zig`).
export fn nox_http_listen_fd(rt: ?*anyopaque, port: i64) callconv(.c) i64 {
    _ = rt;
    const fd = bindAndListenShared(port) orelse return -1;
    return fdToI64(fd);
}

/// v1.142.10 (Aether/Nyx NOX_LIMITATIONS: "IPv4-only dinleyici"): OPT-IN
/// IPv6 dinleyici — `nox.http.listen_v6(port, v6_only)`. Varsayılan
/// `listen`/`serve` davranışı (AF_INET, `0.0.0.0`) DEĞİŞMEZ. `v6_only=false`
/// İKEN soket dual-stack'tir (`::`, IPV6_V6ONLY=0: IPv4 istemciler de
/// bağlanır, peer'leri `a.b.c.d:port` biçimine normalleştirilir); `v6_only=
/// true` İKEN yalnızca IPv6. Dönen fd `nox.http.serve_fd`/`serve_multicore`ın
/// kabul döngüleriyle (`sockaddr_storage` tabanlı accept) doğrudan çalışır.
/// Windows'ta da çalışır (2.3 madde 2.8: Winsock `AF_INET6`, `IPV6_V6ONLY`; gerçek Windows'ta doğrulandı).
fn bindAndListenV6(port: i64, v6_only: bool, reuse_port: bool) ?posix.fd_t {
    // Bir IPv4 adresi seçilmişken IPv6 dinleyici istenirse çelişki: tüm arayüzlere sessizce açılmak yerine başarısız ol.
    if (configuredBind4() != null) return null;
    const want_v6: [16]u8 = configuredBind6() orelse [_]u8{0} ** 16;
    if (builtin.os.tag == .windows) {
        // 2.3 madde 2.8: Winsock yolu. `SO_REUSEPORT` yok (`reuse_port` yoksayılır: Windows'ta paylaşımlı tek dinleme soketi kullanılır); Windows'ta `IPV6_V6ONLY` varsayılanı 1'dir,
        // dual-stack için açıkça 0'a çekilir (`IPPROTO_IPV6` = 41, `IPV6_V6ONLY` = 27).
        io_mod.ensureWinsock();
        const ws = io_mod.WinSock;
        const wfd = ws.socket(23, ws.SOCK_STREAM, 0); // AF_INET6
        if (wfd == ws.INVALID_SOCKET) return null;
        var wreuse: c_int = 1;
        _ = ws.setsockopt(wfd, ws.SOL_SOCKET, ws.SO_REUSEADDR, &wreuse, @sizeOf(c_int));
        var wonly: c_int = if (v6_only) 1 else 0;
        if (ws.setsockopt(wfd, 41, 27, &wonly, @sizeOf(c_int)) != 0) {
            _ = ws.closesocket(wfd);
            return null;
        }
        const WinIn6 = extern struct { family: u16, port: u16, flowinfo: u32, addr: [16]u8, scope_id: u32 };
        var waddr: WinIn6 = .{ .family = 23, .port = std.mem.nativeToBig(u16, @intCast(port)), .flowinfo = 0, .addr = want_v6, .scope_id = 0 };
        if (ws.bind(wfd, @ptrCast(&waddr), @sizeOf(WinIn6)) != 0) {
            _ = ws.closesocket(wfd);
            return null;
        }
        if (ws.listen(wfd, 1024) != 0) {
            _ = ws.closesocket(wfd);
            return null;
        }
        return @ptrFromInt(wfd);
    }
    const fd = std.c.socket(std.c.AF.INET6, std.c.SOCK.STREAM, 0);
    if (fd < 0) return null;
    var reuse: c_int = 1;
    _ = std.c.setsockopt(fd, std.c.SOL.SOCKET, std.c.SO.REUSEADDR, &reuse, @sizeOf(c_int));
    if (reuse_port) _ = std.c.setsockopt(fd, std.c.SOL.SOCKET, std.c.SO.REUSEPORT, &reuse, @sizeOf(c_int));
    // `std.c`de IPV6_V6ONLY sabiti yok: Darwin 27, Linux 26; IPPROTO_IPV6 = 41.
    const ipv6_v6only: c_int = switch (builtin.os.tag) {
        .linux => 26,
        else => 27,
    };
    var only: c_int = if (v6_only) 1 else 0;
    if (std.c.setsockopt(fd, 41, @intCast(ipv6_v6only), &only, @sizeOf(c_int)) != 0) {
        _ = closeSocket(fd);
        return null;
    }
    var addr: std.c.sockaddr.in6 = .{
        .port = std.mem.nativeToBig(u16, @intCast(port)),
        .flowinfo = 0,
        .addr = want_v6,
        .scope_id = 0,
    };
    if (std.c.bind(fd, @ptrCast(&addr), @sizeOf(std.c.sockaddr.in6)) != 0) {
        _ = closeSocket(fd);
        return null;
    }
    if (std.c.listen(fd, 1024) != 0) {
        _ = closeSocket(fd);
        return null;
    }
    return fd;
}

/// Çok çekirdekli worker dinleyicisi: `configure(ip_family=...)` ile IPv6 seçilmişse her worker (Windows'ta paylaşımlı tek soket) IPv6 soketini açar, yoksa eski IPv4 yolu.
fn bindAndListenMulticore(port: i64) ?posix.fd_t {
    const fam = g_serve_config.ip_family.load(.monotonic);
    if (fam != 0) return bindAndListenV6(port, fam == 2, true);
    return bindAndListen(port, true);
}

export fn nox_http_listen_fd_v6(rt: ?*anyopaque, port: i64, v6_only: i64) callconv(.c) i64 {
    _ = rt;
    const fd = bindAndListenV6(port, v6_only != 0, false) orelse return -1;
    return fdToI64(fd);
}

/// Faz "sunucu-tarafı TLS" — `serve_multicore_tls` İçİn: TEK bir dinleme
/// fd'si + TEK bir paylaşılan `SSL_CTX*` (OpenSSL'in KENDİ belgelerine
/// göre `SSL_new(ctx)` DIŞINDA `ctx`nin KENDİSİ HİÇ MUTASYONA UĞRAMADIĞI
/// sürece BİRDEN FAZLA iş parçacığı arasında GÜVENLE PAYLAŞILABİLİR).
/// İkisini TEK bir `nox_alloc`'lu struct'a paketleyip döner — codegen
/// (`genHttpServeMulticoreTls`) BUNU `nox_thread_spawn`ın TEK-argüman
/// payload'ı olarak GEÇİRİR (`genSpawnExpr`nin AYNI closure-paketleme
/// hilesi).
const FdTlsPayload = struct { fd: i64, tls_ctx: ?*anyopaque };

export fn nox_http_listen_fd_tls(rt: ?*anyopaque, port: i64, cert_path: ?[*:0]const u8, key_path: ?[*:0]const u8) callconv(.c) ?*anyopaque {
    const state: *asap.RuntimeState = @ptrCast(@alignCast(rt orelse return null));
    const cp = cert_path orelse return null;
    const kp = key_path orelse return null;
    const fd = bindAndListenShared(port) orelse return null;
    var ctx_err: tls_server.CtxError = undefined;
    const ctx = tls_server.newServerCtx(cp, kp, &ctx_err, h2srv.supported) orelse {
        logTlsCtxFailure(ctx_err);
        _ = closeSocket(fd);
        return null;
    };
    const payload = state.allocator().create(FdTlsPayload) catch {
        tls_server.freeServerCtx(ctx);
        _ = closeSocket(fd);
        return null;
    };
    payload.* = .{ .fd = fdToI64(fd), .tls_ctx = ctx };
    return payload;
}

/// Faz MN.11: Windows'ta `SO_REUSEPORT` YOK OLDUĞUNDAN (bkz. `bindAndListen`nin
/// belge notu), `nox_http_server_listen_multicore_worker*`nin Windows dalı
/// BUGÜNKÜ "TEK bir fd, TÜM worker'lar PAYLAŞIR" davranışını AYNEN
/// KORUMAK İçİn bu SÜREÇ-GENİŞ (process-wide) önbelleğe başvurur — BİLİNÇLİ
/// olarak `RuntimeState`nin BİR ALANI DEĞİL: QBE yolunda HER worker KENDİ
/// BAĞIMSIZ `RuntimeState`sine sahiptir (bkz. `thread_bridge.zig`nin
/// `childThreadMain`ı, `asap.nox_runtime_init()`i HER worker İçİn AYRI
/// ÇAĞIRIR) — `RuntimeState`-kapsamlı bir önbellek worker'lar ARASINDA
/// GÖRÜNMEZ OLURDU, Windows'ta İKİNCİ+ worker'ın `bind()`i "port zaten
/// kullanımda" İLE BAŞARISIZ OLURDU (GERÇEK bir fonksiyonel regresyon,
/// sadece "hızlanma YOK" DEĞİL). 8 giriş YETERLİ (bir programın TEK bir
/// `serve_multicore` portu KULLANMASI TİPİK, çoklu port NADİR AMA
/// desteklenir); girdiler ASLA TAHLİYE EDİLMEZ (soketler süreç ömrü
/// boyunca YAŞAR, `owns_fd=false` disipliniyle TUTARLI).
/// 2.2 limitasyon turu (worker ölçek raporu): macOS'ta `SO_REUSEPORT` bağlantıları worker soketleri arasında DAĞITMAZ (BSD semantiği: yeni bağlantılar tek dinleyiciye gider); 1/2/4/8 worker'da
/// çıplak `serve_multicore` ping'i ~270k istek/s'de sabit kaldı ve yalnızca bir çekirdek doldu. Windows gibi Darwin'de de TEK paylaşılan dinleme soketi kullanılır; her worker kendi `accept` döngüsünde
/// o fd'yi dinler (kernel bağlantıyı yalnızca bir `accept`e verir). Linux'ta `SO_REUSEPORT` çekirdek-düzeyi dağıtım yapar ve korunur.
const shared_listen_platform = builtin.os.tag == .windows or builtin.os.tag.isDarwin();

/// Paylaşılan dinleme soketi: `configure(ip_family)` IPv6 seçtiyse çift/yalnız-IPv6, değilse IPv4; `SO_REUSEPORT` YOK (tek soket).
fn bindAndListenShared(port: i64) ?posix.fd_t {
    const fam = g_serve_config.ip_family.load(.monotonic);
    if (fam != 0) return bindAndListenV6(port, fam == 2, false);
    return bindAndListen(port, false);
}

var windows_listen_cache: [8]?struct { port: i64, fd: i64 } = @splat(null);
var windows_listen_cache_lock: asap.SpinLock = .{};

/// Faz MN.11: `serve_multicore`nin YENİ worker-başına dinleme yolu —
/// SADECE üretilen `genHttpServeMulticoreWorker` gövdesi TARAFINDAN
/// çağrılır (kullanıcı-yüzü bir API DEĞİLDİR). POSIX'te HER çağrı TAZE,
/// BAĞIMSIZ bir soket açar (`SO_REUSEPORT` İLE — bkz. `bindAndListen`nin
/// belge notu, standalone bir C deneyiyle KANITLANMIŞ OS-seviyesi
/// "thundering herd accept()" düzeltmesi), `owns_fd=true` (HER worker'ın
/// fd'si GERÇEKTEN KENDİSİNİNDİR, `owns_fd=false` bırakılsaydı SONLU
/// `max_connections`lı [her İKİ golden test de KULLANIYOR] durumlarda
/// HER worker'ın soketi SIZARDI). Windows'ta `windows_listen_cache`
/// aracılığıyla BUGÜNKÜ "TEK paylaşılan fd" davranışını AYNEN KORUR
/// (`owns_fd=false`, SIFIR davranış değişikliği).
export fn nox_http_server_listen_multicore_worker(rt: ?*anyopaque, port: i64) callconv(.c) ?*anyopaque {
    const state: *asap.RuntimeState = @ptrCast(@alignCast(rt orelse return null));
    if (shared_listen_platform) {
        windows_listen_cache_lock.lock();
        defer windows_listen_cache_lock.unlock();
        for (windows_listen_cache) |slot| {
            if (slot) |s| {
                if (s.port == port) {
                    const handle = state.allocator().create(ServerHandle) catch return null;
                    handle.* = .{ .listen_fd = i64ToFd(s.fd), .owns_fd = false };
                    return handle;
                }
            }
        }
        const fd = bindAndListenShared(port) orelse return null;
        for (&windows_listen_cache) |*slot| {
            if (slot.* == null) {
                slot.* = .{ .port = port, .fd = fdToI64(fd) };
                break;
            }
        }
        const handle = state.allocator().create(ServerHandle) catch {
            _ = closeSocket(fd);
            return null;
        };
        handle.* = .{ .listen_fd = fd, .owns_fd = false };
        return handle;
    }
    const fd = bindAndListenMulticore(port) orelse return null;
    const handle = state.allocator().create(ServerHandle) catch {
        _ = closeSocket(fd);
        return null;
    };
    handle.* = .{ .listen_fd = fd, .owns_fd = true };
    return handle;
}

/// Faz MN.11: `nox_http_listen_fd_tls`nin ctx-inşa yarısı — `SSL_CTX*`
/// (cert/anahtar dosya ayrıştırması İçEREN, PAHALI bir adım) TEK BİR KEZ,
/// codegen TARAFINDAN worker'lar spawn edilmeden ÖNCE ÇAĞRILIR (worker
/// başına TEKRARLANMAZ) — OpenSSL'in KENDİ, belgelenmiş iş-parçacığı-
/// güvenliği sözleşmesi (`SSL_new(ctx)` DIŞINDA `ctx` HİÇ MUTASYONA
/// UĞRAMAZSA PAYLAŞIMI GÜVENLİDİR) SAYESİNDE bu ctx TÜM worker'lar
/// ARASINDA GERÇEKTEN paylaşılabilir; SADECE `fd` worker-başına olur
/// (bkz. `nox_http_server_listen_multicore_worker_tls`).
export fn nox_http_build_tls_ctx(cert_path: ?[*:0]const u8, key_path: ?[*:0]const u8) callconv(.c) ?*anyopaque {
    const cp = cert_path orelse return null;
    const kp = key_path orelse return null;
    var ctx_err: tls_server.CtxError = undefined;
    const ctx = tls_server.newServerCtx(cp, kp, &ctx_err, h2srv.supported) orelse {
        logTlsCtxFailure(ctx_err);
        return null;
    };
    // v2.9.0 (E4.6): worker'ların HTTP/3 dinleyicileri aynı PEM dosyalarından QUIC bağlamı kurar.
    tls_server.rememberCtxPaths(ctx, std.mem.span(cp), std.mem.span(kp));
    return ctx;
}

/// Faz MN.11: `FdTlsPayload`nin YENİ, port-tabanlı eşleniği — `nox_http_
/// server_listen_multicore_worker_tls`nin `%argp+8` payload'ı olarak
/// `genHttpServeMulticoreGeneric` TARAFINDAN worker'lar spawn edilmeden
/// ÖNCE, `nox_http_build_tls_ctx`nin DÖNDÜRDÜĞÜ TEK, paylaşılan `ctx`İLE
/// BİRLİKTE TEK bir `nox_alloc`'lu struct'a paketlenir (`FdTlsPayload`
/// İLE AYNI ömür/paylaşım disiplini, SADECE `fd` alanı `port` OLUR).
const PortTlsPayload = struct { port: i64, tls_ctx: ?*anyopaque };

export fn nox_http_make_port_tls_payload(rt: ?*anyopaque, port: i64, tls_ctx: ?*anyopaque) callconv(.c) ?*anyopaque {
    const state: *asap.RuntimeState = @ptrCast(@alignCast(rt orelse return null));
    const payload = state.allocator().create(PortTlsPayload) catch return null;
    payload.* = .{ .port = port, .tls_ctx = tls_ctx };
    return payload;
}

/// Faz MN.11: `nox_http_server_listen_multicore_worker`nin TLS eşleniği
/// — AYNI POSIX (`SO_REUSEPORT`, `owns_fd=true`)/Windows (paylaşılan
/// önbellek, `owns_fd=false`) fd mantığı, AMA `tls_ctx` HER ZAMAN ÖDÜNÇ
/// ALINIR (`owns_tls_ctx=false` — ctx'i SADECE `genHttpServeMulticoreGeneric`nin
/// KENDİSİ, TÜM worker'lar bittikten SONRA serbest bırakır, `nox_http_
/// listen_fd_tls`nin PAYLAŞILAN-bağlam disipliniyle TUTARLI).
export fn nox_http_server_listen_multicore_worker_tls(rt: ?*anyopaque, port: i64, tls_ctx: ?*anyopaque) callconv(.c) ?*anyopaque {
    const raw = listenMulticoreWorkerTls(rt, port, tls_ctx) orelse return null;
    // v2.9.0 (E4.6): HTTP/3 açıksa her worker kendi UDP/QUIC dinleyicisini (`SO_REUSEPORT`) açabilsin diye PEM yolları tutamaca kopyalanır.
    const h: *ServerHandle = @ptrCast(@alignCast(raw));
    const state: *asap.RuntimeState = @ptrCast(@alignCast(rt.?));
    if (tls_ctx) |c| {
        if (g_serve_config.http3.load(.monotonic) == 1) _ = tls_server.dupeCtxPaths(state.allocator(), c, &h.tls_cert, &h.tls_key);
    }
    h.h3_shared = true;
    return raw;
}

fn listenMulticoreWorkerTls(rt: ?*anyopaque, port: i64, tls_ctx: ?*anyopaque) ?*anyopaque {
    const state: *asap.RuntimeState = @ptrCast(@alignCast(rt orelse return null));
    if (shared_listen_platform) {
        windows_listen_cache_lock.lock();
        defer windows_listen_cache_lock.unlock();
        for (windows_listen_cache) |slot| {
            if (slot) |s| {
                if (s.port == port) {
                    const handle = state.allocator().create(ServerHandle) catch return null;
                    handle.* = .{ .listen_fd = i64ToFd(s.fd), .owns_fd = false, .tls_ctx = tls_ctx, .owns_tls_ctx = false };
                    return handle;
                }
            }
        }
        const fd = bindAndListenShared(port) orelse return null;
        for (&windows_listen_cache) |*slot| {
            if (slot.* == null) {
                slot.* = .{ .port = port, .fd = fdToI64(fd) };
                break;
            }
        }
        const handle = state.allocator().create(ServerHandle) catch {
            _ = closeSocket(fd);
            return null;
        };
        handle.* = .{ .listen_fd = fd, .owns_fd = false, .tls_ctx = tls_ctx, .owns_tls_ctx = false };
        return handle;
    }
    const fd = bindAndListenMulticore(port) orelse return null;
    const handle = state.allocator().create(ServerHandle) catch {
        _ = closeSocket(fd);
        return null;
    };
    handle.* = .{ .listen_fd = fd, .owns_fd = true, .tls_ctx = tls_ctx, .owns_tls_ctx = false };
    return handle;
}

/// Faz MN.11.1 (bkz. proje planı — SO_REUSEPORT'un KÜÇÜK, SABİT
/// `max_connections`ta kernel-seviyesi bağlantı dağılım DENGESİZLİĞİ
/// düzeltmesi): `nox.http.serve_multicore`nin ESKİ (Faz MN.11) tasarımında
/// HER worker `max_connections`ı KENDİ YEREL sayacına göre kontrol
/// ediyordu — AMA `SO_REUSEPORT`nin kernel-seviyesi bağlantı dağılımı
/// (adil bir SIRA DEĞİL, bir HASH fonksiyonu) 2 EŞZAMANLI bağlantıyı
/// AYNI worker'ın soketine yönlendirebilir; o worker KENDİ kotasını
/// (`max_connections=1`) doldurup döngüsünden ÇIKARKEN, HİÇ bağlantı
/// ALAMAYAN DİĞER worker `accept()`te SONSUZA KADAR bekler (GERÇEKTEN
/// gözlemlendi — `tests/compat/http_serve_multicore_pool_golden_test.zig`
/// TAKILIYORDU, standalone bir C tekrar-üretimiyle de DOĞRULANDI).
/// Düzeltme: `max_connections>0` (SINIRLI) olduğunda, worker'lar KENDİ
/// yerel sayaçları YERİNE BU struct'ı (TÜM worker'lar arasında PAYLAŞILAN,
/// tek bir `nox_http_make_shared_budget` çağrısıyla ÖNCEDEN ayrılan) —
/// atomik bir "toplam sunulan bağlantı" sayacı OLARAK kullanır. HER
/// worker'ın `accept()`i `SHARED_BUDGET_POLL_MS` SINIRLI bir pencerede
/// beklenir (bkz. `io.nonBlockingAcceptWithTimeout`) — zaman aşımında
/// paylaşılan sayaç YENİDEN kontrol edilir; kota DOLMUŞSA (BAŞKA bir
/// worker TARAFINDAN) bu worker KENDİ döngüsünden TEMİZ çıkar. Worst-case
/// EK bekleme SADECE bir poll aralığıdır (25ms) — kotayı hiç ALAMAYAN
/// bir worker'ın SONSUZA KADAR bloke olmasının YERİNE geçer.
///
/// `max_connections<=0` (SINIRSIZ — GERÇEK üretim/throughput-kritik yol)
/// İçİn BU mekanizma HİÇ DEVREYE GİRMEZ (`shared_budget == null`,
/// `serveImpl`nin ESKİ, tek başına yerel-`served` yolu AYNEN kullanılır)
/// — SIFIR ek maliyet, SIFIR davranış değişikliği.
pub const SharedServeBudget = struct {
    served: std.atomic.Value(i64) = .init(0),
    max_connections: i64,
};

/// `served >= max_connections` KOŞULUNU HER `SHARED_BUDGET_POLL_MS`de
/// bir YENİDEN kontrol etmek İçİn kullanılan zaman aşımı penceresi —
/// GERÇEK bağlantı GELDİĞİNDE `accept()` DERHAL döner (bu SADECE "kota
/// dolmuş MU" sorusunu ne SIKLIKLA sorduğumuzu SINIRLAR, throughput'u
/// ETKİLEMEZ).
const SHARED_BUDGET_POLL_MS: u32 = 25;

/// Faz TEST.5: `shared_budget == null` İKEN (yani TEK-worker `nox.http.
/// serve`/`serve_tls`/`serve_ws`, `serve_multicore`nin PAYLAŞILAN-bütçe
/// YOLU DEĞİL) accept-döngüsünün periyodik yeniden-kontrol aralığı.
/// `SHARED_BUDGET_POLL_MS`nin (25ms, ÇOK worker arası paylaşılan sayaç
/// İçİn agresif) AKSİNE, BURADA amaç SADECE `listen_fd`nin dışarıdan
/// (`nox_http_server_close`/bir test watchdogu İLE) kapatılmasını MAKUL
/// bir gecikmeyle TESPİT ETMEK — 2 saniye, GERÇEK bir üretim sunucusunun
/// boşta İKEN (bağlantı YOKKEN) katlanacağı EK uyanma MALİYETİNİ (`timerfd`
/// oluştur/ayarla/kapat döngüsü) İHMAL EDİLEBİLİR tutarken, testlerin
/// (15-20 saniyelik watchdog zaman aşımlarına göre) HÂLÂ HIZLI/AÇIK
/// başarısız olmasını SAĞLAR.
const DEFAULT_ACCEPT_POLL_MS: u32 = 250;

/// `max_connections_per_worker`, `nox.http.serve_multicore`nin `max_
/// connections` argümanının ORİJİNAL, HER ZAMAN VAR OLAN anlamıdır —
/// "HER worker'ın KENDİ bağımsız sayacı" (paylaşımsız, thundering-herd
/// döneminden BERİ AYNI). `SharedServeBudget` BUNU DEĞİŞTİRMEZ — SADECE
/// KAÇ worker'ın kotayı GERÇEKTEN dolduracağını kernel'in `SO_REUSEPORT`
/// dağılımına BIRAKMAK YERİNE, TOPLAM bütçeyi (`max_connections_per_
/// worker * num_workers`) TÜM worker'lar ARASINDA PAYLAŞTIRIR — HANGİ
/// worker'ın KAÇ bağlantı ALDIĞI ARTIK ÖNEMSİZDİR, SADECE TOPLAM sayı
/// "num_workers × max_connections_per_worker"ı AŞMAZ. Bu, ESKİ "her
/// worker KENDİ payını alır" GARANTİSİNİ (kernel routing bunu artık
/// SAĞLAYAMADIĞINDAN) "TOPLAM sayı KORUNUR" GARANTİSİNE GEVŞETİR — TEK
/// pratik fark, worker sayısı KADAR bağlantı GÖNDEREN (bkz. golden
/// testler) bir çağıranın TÜM bağlantılarının BAŞARIYLA sunulmasıdır,
/// hangi worker'IN sunduğu ÖNEMLİ DEĞİLDİR.
export fn nox_http_make_shared_budget(rt: ?*anyopaque, max_connections_per_worker: i64, num_workers: i64) callconv(.c) ?*anyopaque {
    const state: *asap.RuntimeState = @ptrCast(@alignCast(rt orelse return null));
    const budget = state.allocator().create(SharedServeBudget) catch return null;
    const workers: i64 = if (num_workers > 0) num_workers else 1;
    budget.* = .{ .max_connections = max_connections_per_worker * workers };
    return budget;
}

/// `PortTlsPayload`nin SINIRLI-bütçe eşleniği — `tls_ctx` TLS OLMAYAN
/// çağrılarda `null`dır (worker'ın payload-çözme kodu BUNU AYIRT eder,
/// bkz. `genHttpServeMulticoreWorker`). Böylece SINIRLI (`max_connections>0`)
/// serve_multicore çağrıları TLS olsun ya da olmasın TEK bir payload
/// şekli kullanır — `PortTlsPayload`/çıplak-`port` İKİ şeklinin (SINIRSIZ
/// yol) YANINA ÜÇÜNCÜ bir varyant.
const MulticoreBoundedPayload = extern struct { port: i64, tls_ctx: ?*anyopaque, budget: *SharedServeBudget };

export fn nox_http_make_bounded_payload(rt: ?*anyopaque, port: i64, tls_ctx: ?*anyopaque, budget: ?*anyopaque) callconv(.c) ?*anyopaque {
    const state: *asap.RuntimeState = @ptrCast(@alignCast(rt orelse return null));
    const b: *SharedServeBudget = @ptrCast(@alignCast(budget orelse return null));
    const payload = state.allocator().create(MulticoreBoundedPayload) catch return null;
    payload.* = .{ .port = port, .tls_ctx = tls_ctx, .budget = b };
    return payload;
}

/// `nox_http_make_shared_budget`/`nox_http_make_bounded_payload`nin
/// tahsislerini serbest bırakır — TÜM worker'lar (QBE: `nox_thread_join`
/// döngüsü TAMAMLANDIKTAN SONRA; `--release`: `nox_pool_serve` DÖNDÜKTEN
/// SONRA, İKİSİ de SENKRON olarak TÜM worker'ların bittiğini garanti
/// eder) bittiğinde codegen TARAFINDAN ÇAĞRILIR — DebugAllocator'ın
/// golden testlerin KENDİ "stderr'e HİÇBİR ŞEY yazılmadı = sızıntı YOK"
/// katı denetimini geçmek İçİn GEREKLİ (`state.allocator()` İLE tahsis
/// edilen HER şey GERÇEKTEN serbest bırakılmalı — "tek seferlik, küçük,
/// kabul edilebilir sızıntı" varsayımı BU test disipliniyle ÇELİŞİYORDU).
export fn nox_http_free_shared_budget(rt: ?*anyopaque, budget: ?*anyopaque) callconv(.c) void {
    const state: *asap.RuntimeState = @ptrCast(@alignCast(rt orelse return));
    const b: *SharedServeBudget = @ptrCast(@alignCast(budget orelse return));
    state.allocator().destroy(b);
}

export fn nox_http_free_bounded_payload(rt: ?*anyopaque, payload: ?*anyopaque) callconv(.c) void {
    const state: *asap.RuntimeState = @ptrCast(@alignCast(rt orelse return));
    const p: *MulticoreBoundedPayload = @ptrCast(@alignCast(payload orelse return));
    state.allocator().destroy(p);
}

/// Faz DD.1 — `nox_http_listen_fd`İLE elde edilmiş, ZATEN dinlemede olan
/// PAYLAŞILAN bir fd'yi ÇAĞIRAN iş parçacığının KENDİ (`state.
/// allocator()`) taze bir `ServerHandle`ına SARAR — YENİDEN bağlamaz/
/// dinlemez. `owns_fd = false`: bu `ServerHandle` ÜZERİNDE `nox_http_
/// server_close` çağrılırsa YALNIZCA bu KÜÇÜK struct serbest bırakılır,
/// PAYLAŞILAN fd'nin KENDİSİ kapatılmaz (bkz. `ServerHandle`in belge
/// notu).
export fn nox_http_server_from_fd(rt: ?*anyopaque, fd: i64) callconv(.c) ?*anyopaque {
    const state: *asap.RuntimeState = @ptrCast(@alignCast(rt orelse return null));
    if (fd < 0) return null;
    const handle = state.allocator().create(ServerHandle) catch return null;
    handle.* = .{ .listen_fd = i64ToFd(fd), .owns_fd = false };
    return handle;
}

/// `nox_http_server_from_fd`in TLS eşleniği — `tls_ctx` PAYLAŞILAN
/// bağlamdır (bkz. `nox_http_listen_fd_tls`in belge notu), bu YÜZDEN
/// `owns_tls_ctx = false` (bu worker'ın `nox_http_server_close`ı bağlamı
/// SERBEST BIRAKMAZ — YALNIZCA `serve_multicore_tls`in KENDİSİ, TÜM
/// worker'lar bittikten SONRA, yapar — bkz. `genHttpServeMulticoreTls`).
export fn nox_http_server_from_fd_tls(rt: ?*anyopaque, fd: i64, tls_ctx: ?*anyopaque) callconv(.c) ?*anyopaque {
    const state: *asap.RuntimeState = @ptrCast(@alignCast(rt orelse return null));
    if (fd < 0) return null;
    const handle = state.allocator().create(ServerHandle) catch return null;
    handle.* = .{ .listen_fd = i64ToFd(fd), .owns_fd = false, .tls_ctx = tls_ctx, .owns_tls_ctx = false };
    return handle;
}

/// Faz "sunucu-tarafı TLS" — `serve_fd_tls`/`serve_fd_ws_tls` İçİn:
/// ÇAĞIRANIN VERDİĞİ (ZATEN dinlemede olan) bir `fd`yi SARAR, AMA
/// `nox_http_server_from_fd_tls`nin AKSİNE `tls_ctx`yi (paylaşılan/dıştan
/// verilen DEĞİL) BİZZAT `cert_path`/`key_path`DEN YARATIR VE SAHİPLENİR
/// (`owns_tls_ctx = true` — `owns_fd = false` KALIR, `fd` HÂLÂ ÇAĞIRANIN
/// mülkiyetindedir, `nox_http_server_from_fd`in AYNI disiplini).
export fn nox_http_server_from_fd_tls_owned(rt: ?*anyopaque, fd: i64, cert_path: ?[*:0]const u8, key_path: ?[*:0]const u8) callconv(.c) ?*anyopaque {
    const state: *asap.RuntimeState = @ptrCast(@alignCast(rt orelse return null));
    if (fd < 0) return null;
    const cp = cert_path orelse return null;
    const kp = key_path orelse return null;
    var ctx_err: tls_server.CtxError = undefined;
    const ctx = tls_server.newServerCtx(cp, kp, &ctx_err, h2srv.supported) orelse {
        logTlsCtxFailure(ctx_err);
        return null;
    };
    const handle = state.allocator().create(ServerHandle) catch {
        tls_server.freeServerCtx(ctx);
        return null;
    };
    handle.* = .{ .listen_fd = i64ToFd(fd), .owns_fd = false, .tls_ctx = ctx, .owns_tls_ctx = true };
    rememberTlsPaths(state.allocator(), handle, cp, kp);
    return handle;
}

/// HTTP/3 için sertifika/anahtar yollarını saklar (bellek yoksa h3 sessizce devre dışı kalır).
fn rememberTlsPaths(gpa: std.mem.Allocator, h: *ServerHandle, cert: [*:0]const u8, key: [*:0]const u8) void {
    h.tls_cert = gpa.dupeZ(u8, std.mem.span(cert)) catch return;
    h.tls_key = gpa.dupeZ(u8, std.mem.span(key)) catch {
        gpa.free(h.tls_cert.?);
        h.tls_cert = null;
        return;
    };
}

export fn nox_http_server_port(server: ?*anyopaque) callconv(.c) i64 {
    const h: *ServerHandle = @ptrCast(@alignCast(server orelse return 0));
    if (builtin.os.tag == .windows) {
        var waddr: std.os.windows.ws2_32.sockaddr.in = undefined;
        var wlen: i32 = @sizeOf(std.os.windows.ws2_32.sockaddr.in);
        if (io_mod.WinSock.getsockname(@intFromPtr(h.listen_fd), &waddr, &wlen) != 0) return 0;
        return std.mem.bigToNative(u16, waddr.port);
    }
    var addr: std.c.sockaddr.in = undefined;
    var len: std.c.socklen_t = @sizeOf(std.c.sockaddr.in);
    if (std.c.getsockname(h.listen_fd, @ptrCast(&addr), &len) != 0) return 0;
    return std.mem.bigToNative(u16, addr.port);
}

export fn nox_http_server_close(rt: ?*anyopaque, server: ?*anyopaque) callconv(.c) void {
    const state: *asap.RuntimeState = @ptrCast(@alignCast(rt orelse return));
    const h: *ServerHandle = @ptrCast(@alignCast(server orelse return));
    if (h.owns_tls_ctx) if (h.tls_ctx) |ctx| tls_server.freeServerCtx(ctx);
    if (h.owns_fd) _ = closeSocket(h.listen_fd);
    if (h.tls_cert) |c| state.allocator().free(c);
    if (h.tls_key) |k| state.allocator().free(k);
    state.allocator().destroy(h);
}

fn blockingAccept(listen_fd: posix.fd_t) !io_mod.AcceptResult {
    if (builtin.os.tag == .windows) {
        while (true) {
            var waddr: io_mod.WinPeerStorage = .{};
            var wlen: i32 = @sizeOf(io_mod.WinPeerStorage);
            const rc = io_mod.WinSock.accept(@intFromPtr(listen_fd), &waddr, &wlen);
            if (rc != io_mod.WinSock.INVALID_SOCKET) {
                const conn_fd: posix.fd_t = @ptrFromInt(rc);
                io_mod.setTcpNodelay(conn_fd);
                return .{ .fd = conn_fd, .peer_addr = io_mod.formatPeerAddrWin(&waddr) };
            }
            return error.Unexpected;
        }
    }
    while (true) {
        var addr: std.c.sockaddr.storage = undefined;
        var len: std.c.socklen_t = @sizeOf(std.c.sockaddr.storage);
        const rc = std.c.accept(listen_fd, @ptrCast(&addr), &len);
        if (rc >= 0) {
            io_mod.setTcpNodelay(rc);
            return .{ .fd = rc, .peer_addr = io_mod.formatPeerAddrStorage(&addr) };
        }
        switch (posix.errno(rc)) {
            .INTR => continue,
            else => |e| return posix.unexpectedErrno(e),
        }
    }
}

/// D.1.6'nın `nox.http.serve(port, handle)` İÇİN üreteceği per-call-site
/// sarmalayıcının uyacağı imza — bkz. modül üstü not.
pub const HandlerFn = *const fn (?*anyopaque, ?*anyopaque) callconv(.c) ?*anyopaque;

/// Faz Q.5 (bkz. docs/uretim-hazirlik-analizi.md, P0 bulgusu: "sıfır HTTP
/// sunucusu DoS koruması") — İKİ somut kaynak-tüketimi vektörüne karşı
/// SABİT güvenlik sınırları: (1) tek bir isteğin gövdesi BELLEĞİ sınırsız
/// büyütemez (`connectionEntry`nin ÖNCEDEN `streamRemaining` ile SINIRSIZ
/// okuduğu yer, bkz. aşağı); (2) bir saldırgan `accept()`i sınırsız
/// tekrarlayıp HER biri İÇİN bir fiber+yığın (havuzdan ya da taze 256 KiB)
/// tükettiremez (`nox_http_serve_raw`nin kabul döngüsü, bkz. aşağı).
/// **Bilinçli KAPSAM DIŞI (dürüstçe belgelenen bir sınırlama):** bir
/// bağlantının BAŞLIK/GÖVDE göndermeden (slowloris tarzı) SINIRSIZ süre
/// askıda kalmasına karşı bir OKUMA ZAMAN AŞIMI henüz YOK — bu, `runtime/
/// async_rt`in kqueue reaktörüne bir ZAMANLAYICI (`EVFILT_TIMER`) desteği
/// EKLENMESİNİ gerektirir (mevcut reaktör YALNIZCA soket G/Ç olaylarını
/// dinler, bkz. `nox.time.sleep_ms`in "bloklayıcı" belge notuyla AYNI kök
/// neden) — bu, GELECEKTEKİ bir faza (muhtemelen R fazlarıyla BİRLİKTE,
/// reaktöre zamanlayıcı desteği eklenirken) bırakıldı. Bu sınırlama,
/// AŞAĞIDAKİ eşzamanlı-bağlantı SINIRI ile KISMEN azaltılır (askıda kalan
/// bağlantılar da bu sınıra dahildir, yani sınırsız ÇOĞALAMAZLAR).
const MAX_REQUEST_BODY_BYTES: usize = 10 * 1024 * 1024;
const DEFAULT_MAX_CONCURRENT_CONNECTIONS: usize = 4096;

/// v1.142.3: eşzamanlı-bağlantı sayacı. ESKİDEN `serveImpl`in YIĞIN
/// çerçevesindeki bir yerel `std.atomic.Value(usize)`ydi ve her `ConnCtx`
/// ona bir İŞARETÇİ taşıyordu. `max_connections`a ulaşıldığında `serveImpl`
/// son bağlantı fiber'ı HENÜZ ÇALIŞMADAN döner (bkz. aşağıdaki kabul-
/// döngüsü notu) — çerçeve ÇIKARILIR, sayaç yığın belleği başka bir şey
/// için (ör. `nox_thread_join`ın yerelleri) yeniden KULLANILIR, sonradan
/// çalışan fiber'ın `fetchSub(1)`i O belleği SESSİZCE azaltırdı: Linux x86-64
/// CI'de `serve_multicore` N=2 testinin aralıklı SEGV'si (join'in
/// `ThreadHandle` işaretçi yerelinin 1-2 eksilmesi) ve aarch64'ün
/// "stack smashing detected" çökmesinin KÖK NEDENİ. Artık yığında DEĞİL:
/// `serveImpl` ve HER canlı `ConnCtx` birer referans tutar, SON referans
/// bırakan serbest bırakır (`refs`, `ThreadHandle.owners` ile aynı disiplin).
const ConnCounter = struct {
    active: std.atomic.Value(usize) = .init(0),
    refs: std.atomic.Value(usize) = .init(1), // serveImpl'in KENDİ referansı
    /// Canlı bağlantıların kaydı (graceful shutdown'da BOŞTA bekleyenleri uyandırıp kapatmak için). Kayıt bağlantı oluşturulurken (`serveImpl`), silme `connectionEntry` bitişinde
    /// (çalınmış fiber başka işçide olabilir) yapılır: bu yüzden kilitli.
    lock: asap.SpinLock = .{},
    head: ?*ConnCtx = null,

    fn register(self: *ConnCounter, conn: *ConnCtx) void {
        self.lock.lock();
        defer self.lock.unlock();
        conn.prev = null;
        conn.next = self.head;
        if (self.head) |h| h.prev = conn;
        self.head = conn;
    }

    fn unregister(self: *ConnCounter, conn: *ConnCtx) void {
        self.lock.lock();
        defer self.lock.unlock();
        if (conn.prev) |p| p.next = conn.next else if (self.head == conn) self.head = conn.next;
        if (conn.next) |n| n.prev = conn.prev;
        conn.prev = null;
        conn.next = null;
    }

    /// Yeni istek beklemekte olan (`idle`) bağlantıların okuma yönünü kapatır: askıdaki `read` EOF ile döner ve bağlantı kendini temizler. `force` ise uçuştaki isteği olanlar da dahil.
    fn shutdownIdle(self: *ConnCounter, force: bool) void {
        if (comptime builtin.os.tag == .windows) return;
        self.lock.lock();
        defer self.lock.unlock();
        var it = self.head;
        while (it) |c| : (it = c.next) {
            if (force or c.idle.load(.acquire)) _ = std.c.shutdown(c.fd, std.c.SHUT.RD);
        }
    }

    fn unref(self: *ConnCounter, allocator: std.mem.Allocator) void {
        if (self.refs.fetchSub(1, .acq_rel) == 1) allocator.destroy(self);
    }
};

// Faz HH.1: bir `ConnCtx` havuzu (Scheduler.stack_pool'un AYNI "geri
// dönüştür" deseni) DENENDİ, ama GERÇEK bir kullanım-sonrası-serbest-
// bırakma tuzağı bulundu: `serveImpl` (fiber yolunda) `max_connections`
// bağlantıyı KABUL EDER etmez DÖNER — henüz TAMAMLANMAMIŞ bağlantı
// fiber'ları (ör. "yavaş" bir istemci) `serveImpl`nin KENDİ yığın çerçevesi
// GERİ DÖNDÜKTEN ÇOK SONRA (zamanlayıcı onları HÂLÂ çalıştırırken)
// tamamlanabilir — havuz `serveImpl`nin yerel bir değişkeni OLSAYDI, o
// GERİ DÖNDÜKTEN sonra fiber'ın `defer`i SALLANAN bir işaretçiye yazardı.
// `ConnCtx` KÜÇÜK bir struct (birkaç işaretçi/usize) olduğundan, bu riski
// (havuzu `Scheduler`e taşıyıp modüller arası bağımlılık YARATMAK yerine)
// üstlenmeye DEĞMEDİ — `gpa.create`/`gpa.destroy` KORUNDU.
const ConnCtx = struct {
    allocator: std.mem.Allocator,
    // Faz HH.2: `connectionEntry`nin ARC-sahipli istek alanları inşa
    // edebilmesi (`nox_rc_alloc`/`dupeToNoxStr` `rt` GEREKTİRİR) İÇİN
    // eklendi — ÖNCEDEN yalnızca `allocator` (`state.allocator()`)
    // taşınıyordu, HAM `rt` işaretçisinin KENDİSİ YOKTU.
    rt: ?*anyopaque,
    fd: posix.fd_t,
    /// Aether NOX_LIMITATIONS.md yol haritası, Faz A.3 (bkz. nox-teknik-
    /// spesifikasyon.md ilgili bölüm): `accept()`in doldurduğu karşı
    /// tarafın "`ip:port`" adresi — `blockingAccept`/`nonBlockingAccept
    /// WithTimeout`DAN `serveImpl` TARAFINDAN BURAYA taşınır, `connectionEntry`
    /// TARAFINDAN `ServerRequest.peer_addr`e (ARC-sahipli bir `str`e)
    /// çevrilir.
    peer_addr: io_mod.PeerAddr,
    handler: HandlerFn,
    handler_ctx: ?*anyopaque,
    max_body_bytes: usize,
    /// Faz MN.12: `*std.atomic.Value(usize)` (ÖNCEDEN çıplak `*usize`) —
    /// bkz. `serveImpl`nin YEREL `active_connections`ının belge notu.
    active_connections: *ConnCounter,
    /// Faz HH.7: bkz. `READ_TIMEOUT_MS`in belge notu — `serveImpl`nin
    /// `max_body_bytes`/`max_concurrent`İYLE AYNI "gerçekçi varsayılanı
    /// BEKLEMEDEN testlerin KÜÇÜK/HIZLI değerlerle sınırı EGZERSİZ
    /// edebilmesi" gerekçesiyle PARAMETRE olarak taşınır.
    read_timeout_ms: u32,
    /// Faz "sunucu-tarafı TLS": `ServerHandle.tls_ctx`nin (bkz. onun belge
    /// notu) bağlantı-başına KOPYASI — `null` İSE bu bağlantı düz-metin
    /// (TLS'siz) İŞLENİR. `serveImpl` TARAFINDAN `h.tls_ctx`DEN DOLDURULUR.
    tls_ctx: ?*anyopaque = null,
    /// Faz "sunucu-tarafı WebSocket Upgrade": AYARLIYSA, `receiveHead`
    /// SONRASI HER istek ÖNCE `websocket_server.tryHandleUpgrade`e
    /// SUNULUR — Upgrade İSE bu, bağlantının TÜM ömrünü SAHİPLENİR (bkz.
    /// `connectionEntry`nin `.upgraded` dalı); DEĞİLSE MEVCUT `handler`a
    /// (DEĞİŞMEDEN) DÜŞÜLÜR. `handler_ctx` HER İKİSİ İçİn de PAYLAŞILIR
    /// (`WsHandlerFn`nin (ctx, tutamaç) sırası `HandlerFn`la AYNI).
    ws_handler: ?websocket_server.WsHandlerFn = null,
    /// Performans (bkz. proje planı, "Nox tavan hızı" bölümü, Madde 2):
    /// `genHttpServeWrapper`nin DERLEME-ZAMANINDA (`UsedRequestFields.
    /// headers` — handler'ın KAYNAK kodu `req.headers`e HİÇ dokunmuyorsa)
    /// hesapladığı bilgi — `false` İKEN `connectionEntry`nin header
    /// kopyalama döngüsü (HER header İçİn 2 ARC tahsisi) TAMAMEN atlanır.
    /// Varsayılan `true` (GÜVENLİ yön — headers KOPYALANIR) SADECE
    /// codegen'in (`http_intrinsics.zig`) BİLİNÇLİ olarak `false` GEÇTİĞİ
    /// çağrı sitelerinde DEĞİŞİR.
    needs_headers: bool = true,
    /// v2.0.127 (HTTP/2): `connectionEntry` TLS bağlantısını / düz okuyucunun zaman aşımı alanını HTTP/2 kancalarına açar.
    tls_conn: ?*tls_server.TlsConn = null,
    reader_timeout: ?*u32 = null,
    /// Faz B.2: `handler_ctx` bir `HandlerCtx` (atomik referans sayaçlı,
    /// first-class closure handler'ı taşır) İSE `true` — `serveImpl` her
    /// bağlantı İçin bir referans ALIR, `connectionEntry` BİTİNCE bırakır
    /// (bağlantı fiber'ları `serveImpl` döndükten SONRA da handler'ı
    /// çağırabilir, bkz. HH.1 notu — closure'ın ömrü bu sayaçla korunur).
    ctx_refcounted: bool = false,
    /// `ConnCounter` kaydı için bağlı liste bağları ve "yeni istek bekliyor" bayrağı (graceful shutdown).
    prev: ?*ConnCtx = null,
    next: ?*ConnCtx = null,
    idle: std.atomic.Value(bool) = .init(false),
    /// İstek satırı + başlıklar için tampon boyutu (`ServeConfig.max_header_bytes`).
    head_buf_len: usize = DEFAULT_MAX_HEADER_BYTES,
};

// Faz HH.2 (bkz. nox-teknik-spesifikasyon.md §3.68): `method`/`target`/
// `body`/header isim-değerleri ARTIK `connectionEntry` TARAFINDAN
// DOĞRUDAN ARC-sahipli (`nox_rc_alloc` tabanlı, `http_client.dupeToNoxStr`
// İLE AYNI temsil) olarak inşa edilir — `nox_http_request_*` erişimcileri
// ARTIK BİR DAHA kopyalamaz, YALNIZCA `nox_rc_retain` yapar (bkz. onların
// belge notu). Bu, ÖNCEDEN VAR OLAN "ÖNCE `gpa.dupe` İLE düz bir kopya,
// SONRA `nox_http_request_*` çağrıldığında `dupeToNoxStr` İLE İKİNCİ bir
// ARC kopyası" çift-kopya desenini GİDERİR.
const ServerRequest = struct {
    method: ?[*:0]u8,
    target: ?[*:0]u8,
    body: ?[*:0]u8,
    headers: []const std.http.Header,
    /// Faz A.3: `connectionEntry` TARAFINDAN `conn.peer_addr`DEN
    /// (`accept()`in doldurduğu karşı taraf adresi) ARC-sahipli bir `str`
    /// olarak inşa edilir — `method`/`target`/`body` İLE AYNI disiplin.
    peer_addr: ?[*:0]u8,
    /// v2.0.124 (akışlı yanıt, spec §3.329): `connectionEntry` tarafından yalnızca handler çağrısı boyunca geçerli olan istek/tahsisçi göstericileri; `HttpRequest.conn`
    /// bu `ServerRequest`in adresini taşır ve `nox_http_stream_*` işlevleri onu geri çözer. `stream`, `req.stream(...)` çağrısıyla kurulur.
    http_request: ?*std.http.Server.Request = null,
    gpa: ?std.mem.Allocator = null,
    stream: ?*StreamState = null,
    /// HTTP/2 akışı (v2.0.127): doluysa `nox_http_respstream_*` HTTP/2 yazma yolunu kullanır.
    h2: ?*h2srv.Stream = null,
    /// HTTP/3 akış denetimi (v2.1.116): doluysa `nox_http_respstream_*` HTTP/3 yazma yolunu kullanır.
    h3: ?*h3srv.StreamCtl = null,
    /// HTTP/1.1 chunked istek trailer'ları ham metin ("Ad: değer\n" satırları); `req.trailer(ad)`.
    trailers_blob: []const u8 = &.{},
};

/// Akışlı (chunked) yanıtın durumu. `body.writer.buffer` `buf`ı gösterir; bu yüzden durum yığında değil yığında-dışı (heap) tutulur ve adresi sabittir.
const StreamState = struct {
    body: std.http.BodyWriter,
    buf: [2048]u8 = undefined,
    failed: bool = false,
    ended: bool = false,
    /// Chunked yanıtın trailer'ları (`ResponseStream.trailers`); ARC-sahipli dizeler, akış bitince bırakılır.
    trailers: []const std.http.Header = &.{},
    rt: ?*anyopaque = null,
    chunked: bool = true,
};

/// Akışı kapatır (son chunk; varsa trailer'larla). Yalnızca bir kez etkili.
fn finishH1Stream(st: *StreamState) bool {
    if (st.ended) return !st.failed;
    st.ended = true;
    if (st.failed) return false;
    const rc = if (st.trailers.len > 0 and st.chunked) st.body.endChunked(.{ .trailers = st.trailers }) else st.body.end();
    rc catch {
        st.failed = true;
        return false;
    };
    return true;
}

// Faz HH.3 (bkz. nox-teknik-spesifikasyon.md §3.68): `body`/`headers`
// ARTIK KOPYALANMAZ — `nox_http_response_new`nin TEK gerçek çağrı sitesi
// (`genHttpServeWrapper`) BUNLARI HER ZAMAN Nox'un KENDİ ARC-sahipli
// `HttpResponse.body`/`.headers` alanlarından geçirdiğinden, `retain`
// YETERLİDİR (bkz. `ServerRequest`in AYNI gerekçesi, HH.2).
const ServerResponse = struct {
    status: u16,
    body: ?[*:0]u8,
    headers: []const std.http.Header,
};

fn destroyResponse(rt: ?*anyopaque, gpa: std.mem.Allocator, resp: *ServerResponse) void {
    if (resp.body) |p| str_mod.nox_str_release(rt, p);
    for (resp.headers) |h| {
        str_mod.nox_str_release(rt, @ptrCast(@constCast(h.name.ptr)));
        str_mod.nox_str_release(rt, @ptrCast(@constCast(h.value.ptr)));
    }
    if (resp.headers.len > 0) gpa.free(resp.headers);
    gpa.destroy(resp);
}

/// `headers_dict`in HER isim/değerini `retain` edip (kopyalamadan)
/// `[]std.http.Header`e AKTARIR — `http_client.copyHeaders`nin (İSTEMCİ
/// kabuğunun arka plan iş parçacığına GEÇİŞ İÇİN KASITLI olarak BAĞIMSIZ
/// bir kopya çıkardığı, bkz. onun belge notu) AKSİNE, bu fonksiyon
/// YALNIZCA sunucu yolunda (`nox_http_response_new`), fiber'ın ÇALIŞTIĞI
/// AYNI OS iş parçacığında (ARC sahibi) çağrılır — cross-thread bir ARC
/// paylaşımı SÖZ KONUSU DEĞİLDİR, bu yüzden `copyHeaders`in KENDİSİ
/// DEĞİŞTİRİLMEDEN (istemci yolunu ETKİLEMEDEN) AYRI bir fonksiyon olarak
/// eklendi.
/// Güvenlik bulgusu M-1 (bkz. güvenlik raporu) — `http_client.
/// containsCrOrLf`nin AYNISI: `std.http`nin KENDİ başlık doğrulaması
/// yalnızca `assert`/`runtime_safety` İLE yapıldığından `ReleaseFast`te
/// TAMAMEN devre dışıydı — bir Nox `handle`in kullanıcı girdisini bir
/// yanıt başlığına yansıtması (ör. `HttpResponse(200, body, {"X-Echo":
/// query_param})`), ÜRETİM derlemesinde SESSİZCE CRLF enjekte edip yanıt
/// bölmesine (response splitting) yol açabiliyordu.
fn containsCrOrLf(s: []const u8) bool {
    return std.mem.indexOfScalar(u8, s, '\r') != null or std.mem.indexOfScalar(u8, s, '\n') != null;
}

fn retainHeaders(rt: ?*anyopaque, gpa: std.mem.Allocator, headers_dict: ?*anyopaque) ![]std.http.Header {
    const d: *dict_mod.Dict = @ptrCast(@alignCast(headers_dict orelse return &.{}));
    if (d.entries.items.len == 0) return &.{};
    // Aynı adlı birden çok başlık (Set-Cookie, Link, Vary ...) için değer `\n` ile birleştirilir (`nox.http.multi`): her parça ayrı bir başlık satırı olur. Önce toplam satır sayısı ve
    // doğrulama (CR, NUL, adda LF yasak), sonra tahsis.
    var total: usize = 0;
    for (d.entries.items) |e| {
        const key = str_mod.nox_str_slice(@ptrFromInt(@as(usize, @bitCast(e.key))));
        const value = str_mod.nox_str_slice(@ptrFromInt(@as(usize, @bitCast(e.value))));
        if (std.mem.indexOfAny(u8, key, "\r\n\x00") != null or std.mem.indexOfAny(u8, value, "\r\x00") != null) return error.InvalidHeaderValue;
        var parts: usize = 0;
        var it = std.mem.splitScalar(u8, value, '\n');
        while (it.next()) |seg| {
            if (seg.len > 0) parts += 1;
        }
        total += @max(parts, 1);
    }
    const out = try gpa.alloc(std.http.Header, total);
    errdefer gpa.free(out);
    var filled: usize = 0;
    // Hata durumunda o ana kadar alınmış referanslar geri verilir (aksi halde kalıcı sızıntı).
    errdefer for (out[0..filled]) |h| {
        str_mod.nox_str_release(rt, @ptrCast(@constCast(h.name.ptr)));
        str_mod.nox_str_release(rt, @ptrCast(@constCast(h.value.ptr)));
    };
    for (d.entries.items) |e| {
        const key_ptr: [*:0]u8 = @ptrFromInt(@as(usize, @bitCast(e.key)));
        const value_ptr: [*:0]u8 = @ptrFromInt(@as(usize, @bitCast(e.value)));
        const key = str_mod.nox_str_slice(key_ptr);
        const value = str_mod.nox_str_slice(value_ptr);
        if (std.mem.indexOfScalar(u8, value, '\n') == null) {
            str_mod.nox_str_retain(key_ptr);
            str_mod.nox_str_retain(value_ptr);
            out[filled] = .{ .name = key, .value = value };
            filled += 1;
            continue;
        }
        var it = std.mem.splitScalar(u8, value, '\n');
        var emitted: usize = 0;
        while (it.next()) |seg| {
            if (seg.len == 0) continue;
            const seg_str = http_client.dupeToNoxStr(rt, seg) orelse return error.OutOfMemory;
            str_mod.nox_str_retain(key_ptr);
            out[filled] = .{ .name = key, .value = str_mod.nox_str_slice(seg_str) };
            filled += 1;
            emitted += 1;
        }
        if (emitted == 0) {
            // Yalnızca ayırıcılardan oluşan değer: tek boş değerli başlık.
            const empty = http_client.dupeToNoxStr(rt, "") orelse return error.OutOfMemory;
            str_mod.nox_str_retain(key_ptr);
            out[filled] = .{ .name = key, .value = str_mod.nox_str_slice(empty) };
            filled += 1;
        }
    }
    return out;
}

/// Bir `handler`ın DÖNECEĞİ yanıt tutamacını inşa eder — Faz HH.3'ten beri
/// `body`/`headers` KOPYALANMAZ, `retain` edilir (bkz. modül üstü not).
export fn nox_http_response_new(rt: ?*anyopaque, status: i64, body: ?[*:0]const u8, headers: ?*anyopaque) callconv(.c) ?*anyopaque {
    const state: *asap.RuntimeState = @ptrCast(@alignCast(rt orelse return null));
    const gpa = state.allocator();
    const resp = gpa.create(ServerResponse) catch return null;
    const body_ptr: ?[*:0]u8 = if (body) |b| @ptrCast(@constCast(b)) else null;
    if (body_ptr) |p| str_mod.nox_str_retain(p);
    // Güvenlik M-1: bir başlık CR/LF İÇERİYORSA (bkz. `retainHeaders`in
    // belge notu) TÜM yanıt REDDEDİLİR (`null` döner) — `connectionEntry`
    // BUNU ZATEN, `gpa.create` OOM'uyla AYNI, GÜVENLE ele alınan "handler
    // null döndürdü" yoluyla (temiz bir 500 Internal Server Error'a
    // düşerek) karşılar (bkz. onun `if (resp_payload) |r| ... else ...`i)
    // — bozuk başlığı SESSİZCE ATLAMAK YERİNE.
    const hdrs = retainHeaders(rt, gpa, headers) catch {
        if (body_ptr) |p| str_mod.nox_str_release(rt, p);
        gpa.destroy(resp);
        return null;
    };
    resp.* = .{ .status = @intCast(status), .body = body_ptr, .headers = hdrs };
    return resp;
}

/// Faz HH.2: `connectionEntry` ZATEN `r.method`i ARC-sahipli olarak inşa
/// ETTİĞİNDEN, burada YENİDEN kopyalamaya GEREK YOK — yalnızca `retain`
/// edilip AYNI işaretçi döner (O(1), `memcpy` YOK). `connectionEntry`nin
/// KENDİ referansı (bkz. onun `defer`i) bu çağrıdan BAĞIMSIZ olarak HER
/// ZAMAN serbest bırakılır — standart retain/release disiplini, "transfer"
/// bookkeeping'i GEREKMEZ.
export fn nox_http_request_method(rt: ?*anyopaque, req: ?*anyopaque) callconv(.c) ?[*:0]u8 {
    _ = rt;
    const r: *ServerRequest = @ptrCast(@alignCast(req orelse return null));
    if (r.method) |p| str_mod.nox_str_retain(p);
    return r.method;
}

export fn nox_http_request_target(rt: ?*anyopaque, req: ?*anyopaque) callconv(.c) ?[*:0]u8 {
    _ = rt;
    const r: *ServerRequest = @ptrCast(@alignCast(req orelse return null));
    if (r.target) |p| str_mod.nox_str_retain(p);
    return r.target;
}

export fn nox_http_request_body(rt: ?*anyopaque, req: ?*anyopaque) callconv(.c) ?[*:0]u8 {
    _ = rt;
    const r: *ServerRequest = @ptrCast(@alignCast(req orelse return null));
    if (r.body) |p| str_mod.nox_str_retain(p);
    return r.body;
}

/// Faz A.3 (Aether NOX_LIMITATIONS.md madde 10, bkz. nox-teknik-
/// spesifikasyon.md ilgili bölüm): `method`/`target`/`body` İLE AYNI
/// retain-SADECE disiplini — `connectionEntry` ZATEN `r.peer_addr`i
/// ARC-sahipli olarak inşa etti.
fn requestFromConn(conn: i64) ?*ServerRequest {
    if (conn <= 0) return null;
    return @ptrFromInt(@as(usize, @intCast(conn)));
}

fn releaseHeaderList(rt: ?*anyopaque, gpa: std.mem.Allocator, hdrs: []const std.http.Header) void {
    for (hdrs) |h| {
        str_mod.nox_str_release(rt, @ptrCast(@constCast(h.name.ptr)));
        str_mod.nox_str_release(rt, @ptrCast(@constCast(h.value.ptr)));
    }
    if (hdrs.len > 0) gpa.free(hdrs);
}

/// `req.stream(status, headers)`: durum satırını ve başlıkları HEMEN yazıp gönderir (chunked; HTTP/1.0 istemcisine kapanana dek ham akış). `1` başarılı, `0` başarısız (akış zaten başlamış, geçersiz
/// durum/başlık, `conn` yok). Bağlantı akıştan sonra kapanır (`Connection: close`).
export fn nox_http_respstream_start_raw(rt: ?*anyopaque, conn: i64, status: i64, headers: ?*anyopaque) callconv(.c) i64 {
    const r = requestFromConn(conn) orelse return 0;
    if (r.h2) |st| {
        if (status < 200 or status > 599 or status == 204 or status == 304) return 0;
        const gpa2 = r.gpa orelse return 0;
        const hdrs2 = retainHeaders(rt, gpa2, headers) catch return 0;
        defer releaseHeaderList(rt, gpa2, hdrs2);
        return if (h2srv.streamBegin(st, @intCast(status), hdrs2)) 1 else 0;
    }
    if (r.h3) |ctl| {
        if (status < 200 or status > 599 or status == 204 or status == 304) return 0;
        const gpa3 = r.gpa orelse return 0;
        const hdrs3 = retainHeaders(rt, gpa3, headers) catch return 0;
        defer releaseHeaderList(rt, gpa3, hdrs3);
        return if (h3srv.ctlBegin(ctl, @intCast(status), @ptrCast(hdrs3))) 1 else 0;
    }
    if (r.stream != null) return 0;
    const request = r.http_request orelse return 0;
    const gpa = r.gpa orelse return 0;
    if (status < 200 or status > 599 or status == 204 or status == 304) return 0;
    const hdrs = retainHeaders(rt, gpa, headers) catch return 0;
    defer releaseHeaderList(rt, gpa, hdrs);
    const st = gpa.create(StreamState) catch return 0;
    st.* = .{ .body = undefined, .rt = rt };
    const http10 = request.head.version == .@"HTTP/1.0";
    st.chunked = !http10;
    st.body = request.respondStreaming(&st.buf, .{ .respond_options = .{
        .status = @enumFromInt(status),
        .keep_alive = false,
        .extra_headers = hdrs,
        .transfer_encoding = if (http10) .none else null,
    } }) catch {
        gpa.destroy(st);
        return 0;
    };
    // Başlıklar yazıcıya girdi; istemcinin HEMEN görmesi için gönder.
    st.body.flush() catch {
        st.failed = true;
    };
    r.stream = st;
    return if (st.failed) 0 else 1;
}

/// Bir parçayı yazıp hemen gönderir. `1` yazıldı; `0` akış yok/bitmiş ya da istemci gitti (bundan sonra hiçbir şey yazılmaz).
export fn nox_http_respstream_send_raw(conn: i64, data: ?[*:0]const u8) callconv(.c) i64 {
    const r = requestFromConn(conn) orelse return 0;
    if (r.h2) |hs| {
        const b2: []const u8 = if (data) |d| str_mod.nox_str_slice(@constCast(d)) else &.{};
        return if (h2srv.streamSend(hs, b2)) 1 else 0;
    }
    if (r.h3) |ctl| {
        const b3: []const u8 = if (data) |d| str_mod.nox_str_slice(@constCast(d)) else &.{};
        return if (h3srv.ctlSend(ctl, b3)) 1 else 0;
    }
    const st = r.stream orelse return 0;
    if (st.failed or st.ended) return 0;
    const bytes: []const u8 = if (data) |d| str_mod.nox_str_slice(@constCast(d)) else &.{};
    if (bytes.len == 0) return 1;
    st.body.writer.writeAll(bytes) catch {
        st.failed = true;
        return 0;
    };
    st.body.writer.flush() catch {
        st.failed = true;
        return 0;
    };
    st.body.flush() catch {
        st.failed = true;
        return 0;
    };
    return 1;
}

/// Akışı bitirir (son chunk). Tekrar çağrı zararsızdır. `1` temiz bitti, `0` yazılamadı.
export fn nox_http_respstream_end_raw(conn: i64) callconv(.c) i64 {
    const r = requestFromConn(conn) orelse return 0;
    if (r.h2) |hs| {
        h2srv.streamEnd(hs);
        return 1;
    }
    if (r.h3) |ctl| {
        h3srv.ctlEnd(ctl);
        return 1;
    }
    const st = r.stream orelse return 0;
    return if (finishH1Stream(st)) 1 else 0;
}

/// `ResponseStream.trailers(headers)`: akış bitmeden önce chunked/HTTP/2 yanıt trailer'larını kaydeder. `1` kabul edildi; `0` akış yok/bitmiş, HTTP/1.0 (trailer yok) ya da geçersiz başlık.
export fn nox_http_respstream_trailers_raw(rt: ?*anyopaque, conn: i64, headers: ?*anyopaque) callconv(.c) i64 {
    const r = requestFromConn(conn) orelse return 0;
    const gpa = r.gpa orelse return 0;
    const hdrs = retainHeaders(rt, gpa, headers) catch return 0;
    if (r.h2) |hs| {
        defer releaseHeaderList(rt, gpa, hdrs);
        return if (h2srv.streamTrailers(hs, hdrs)) 1 else 0;
    }
    if (r.h3) |ctl| {
        defer releaseHeaderList(rt, gpa, hdrs);
        return if (h3srv.ctlTrailers(ctl, @ptrCast(hdrs))) 1 else 0;
    }
    const st = r.stream orelse {
        releaseHeaderList(rt, gpa, hdrs);
        return 0;
    };
    if (st.ended or st.failed or !st.chunked or st.trailers.len > 0) {
        releaseHeaderList(rt, gpa, hdrs);
        return 0;
    }
    st.trailers = hdrs;
    return 1;
}

/// `req.trailer(ad)`: gövdeden sonra gelen istek trailer'ı (chunked HTTP/1.1 ya da HTTP/2); yoksa "". Çoklu değerler ", " ile birleşir.
export fn nox_http_request_trailer_raw(rt: ?*anyopaque, conn: i64, name: ?[*:0]const u8) callconv(.c) ?[*:0]u8 {
    const empty = str_mod.nox_str_from_bytes(rt, "");
    const r = requestFromConn(conn) orelse return empty;
    const gpa = r.gpa orelse return empty;
    const wanted: []const u8 = if (name) |n| str_mod.nox_str_slice(@constCast(n)) else "";
    var out: std.ArrayListUnmanaged(u8) = .empty;
    defer out.deinit(gpa);
    if (r.h2) |hs| {
        _ = h2srv.requestTrailer(hs, wanted, &out, gpa);
    } else if (r.h3) |ctl| {
        _ = h3srv.ctlRequestTrailer(ctl, wanted, &out, gpa);
    } else {
        var lines = std.mem.splitScalar(u8, r.trailers_blob, '\n');
        var found = false;
        while (lines.next()) |line| {
            const colon = std.mem.indexOfScalar(u8, line, ':') orelse continue;
            if (!std.ascii.eqlIgnoreCase(std.mem.trim(u8, line[0..colon], " \t"), wanted)) continue;
            if (found) out.appendSlice(gpa, ", ") catch break;
            out.appendSlice(gpa, std.mem.trim(u8, line[colon + 1 ..], " \t\r")) catch break;
            found = true;
        }
    }
    if (empty) |e| str_mod.nox_str_release(rt, e);
    return str_mod.nox_str_from_bytes(rt, out.items);
}

/// `req.read_chunk(n)` (v2.1.43): akış kipindeki bir HTTP/2 isteğinin (gRPC) gövdesinden en çok `max` bayt okur. Veri gelene ya da istek bitene dek KOOPERATİF bekler; `""` = gövde bitti.
/// Akış kipinde olmayan istekler (HTTP/1.1, gövdesi `req.body`de olanlar) için her zaman `""` döner.
export fn nox_http_request_read_raw(rt: ?*anyopaque, conn: i64, max: i64) callconv(.c) ?[*:0]u8 {
    const r = requestFromConn(conn) orelse return str_mod.nox_str_from_bytes(rt, "");
    const hs = r.h2 orelse return str_mod.nox_str_from_bytes(rt, "");
    if (!hs.ws_mode) return str_mod.nox_str_from_bytes(rt, "");
    const cap: usize = @intCast(@min(@max(max, 1), 1 << 20));
    const gpa = r.gpa orelse return str_mod.nox_str_from_bytes(rt, "");
    const buf = gpa.alloc(u8, cap) catch return str_mod.nox_str_from_bytes(rt, "");
    defer gpa.free(buf);
    const n = h2srv.inboundRead(hs, buf) orelse return str_mod.nox_str_from_bytes(rt, "");
    return str_mod.nox_str_from_bytes(rt, buf[0..n]);
}

/// Akış açık mı: başlamış, hata almamış, bitirilmemiş ve sunucu kapanmıyor.
export fn nox_http_respstream_open_raw(conn: i64) callconv(.c) i64 {
    const r = requestFromConn(conn) orelse return 0;
    if (r.h2) |hs| return if (h2srv.streamOpen(hs)) 1 else 0;
    if (r.h3) |ctl| return if (h3srv.ctlOpen(ctl)) 1 else 0;
    const st = r.stream orelse return 0;
    return if (!st.failed and !st.ended and !shuttingDown()) 1 else 0;
}

/// Akış döngülerinde bekleme: fiber içindeysek KOOPERATİF (diğer bağlantılar ilerler; QBE'nin tek iş parçacığı kilitlenmez), kapanış başlarsa erken döner.
export fn nox_http_respstream_sleep_raw(ms: i64) callconv(.c) void {
    var left: u64 = if (ms > 0) @intCast(ms) else 0;
    while (left > 0 and !shuttingDown()) {
        const slice: u32 = @intCast(@min(left, 100));
        if (!fiber_net.sleepCooperative(slice)) http_client.sleepMs(slice);
        left -= slice;
    }
}

export fn nox_http_request_peer_addr(rt: ?*anyopaque, req: ?*anyopaque) callconv(.c) ?[*:0]u8 {
    _ = rt;
    const r: *ServerRequest = @ptrCast(@alignCast(req orelse return null));
    if (r.peer_addr) |p| str_mod.nox_str_retain(p);
    return r.peer_addr;
}

/// Faz HH.2: `r.headers`nin isim/değerleri ZATEN `connectionEntry`
/// TARAFINDAN ARC-sahipli olarak inşa edildi — burada YENİDEN `dupeToNoxStr`
/// İLE kopyalamak YERİNE `retain` edilip dict'e AYNEN eklenir (`nox_dict_set`
/// KENDİSİ retain YAPMAZ, çağıranın ZATEN retain ETTİĞİNİ VARSAYAR — bkz.
/// dict.zig'in modül üstü notu).
export fn nox_http_request_headers(rt: ?*anyopaque, req: ?*anyopaque) callconv(.c) ?*anyopaque {
    const r: *ServerRequest = @ptrCast(@alignCast(req orelse return null));
    const d = dict_mod.nox_dict_new(rt, 1) orelse return null;
    for (r.headers, 0..) |h, i| {
        // Aynı adlı (birebir) önceki bir başlık varsa bu giriş onunla birleştirildi: atla.
        var seen_before = false;
        for (r.headers[0..i]) |prev| {
            if (std.mem.eql(u8, prev.name, h.name)) {
                seen_before = true;
                break;
            }
        }
        if (seen_before) continue;
        const k: [*:0]u8 = @ptrCast(@constCast(h.name.ptr));
        var count: usize = 0;
        for (r.headers[i..]) |other| {
            if (std.mem.eql(u8, other.name, h.name)) count += 1;
        }
        if (count == 1) {
            const v: [*:0]u8 = @ptrCast(@constCast(h.value.ptr));
            str_mod.nox_str_retain(k);
            str_mod.nox_str_retain(v);
            dict_mod.nox_dict_set(rt, d, 1, 1, 0, @bitCast(@intFromPtr(k)), @bitCast(@intFromPtr(v)));
            continue;
        }
        // Yinelenen başlık (RFC 9110 §5.3): değerler istek sırasıyla birleştirilir (`, `; `Cookie` için `; `) — eskiden sonuncusu öncekileri sessizce eziyordu. Her eşleşen giriş
        // sırayla katılır; `max_header` sınırı zaten başlık tamponuyla bağlı.
        const sep: []const u8 = if (std.ascii.eqlIgnoreCase(h.name, "cookie")) "; " else ", ";
        var combined: std.ArrayListUnmanaged(u8) = .empty;
        defer combined.deinit(std.heap.page_allocator);
        var first = true;
        for (r.headers[i..]) |other| {
            if (!std.mem.eql(u8, other.name, h.name)) continue;
            if (!first) combined.appendSlice(std.heap.page_allocator, sep) catch break;
            combined.appendSlice(std.heap.page_allocator, other.value) catch break;
            first = false;
        }
        const v = http_client.dupeToNoxStr(rt, combined.items) orelse continue;
        str_mod.nox_str_retain(k);
        dict_mod.nox_dict_set(rt, d, 1, 1, 0, @bitCast(@intFromPtr(k)), @bitCast(@intFromPtr(v)));
    }
    return d;
}

/// Bir bağlantının TÜM ömrü — kabul edildikten SONRA `Fiber.create` ile bare
/// (Task SARMALAMADAN, bkz. modül üstü not) bir fiber olarak çalıştırılır:
/// fiber-native Reader/Writer inşa eder, `std.http.Server` üzerinden GERÇEK
/// bir istek alır, `conn.handler`ı (D.1.6'nın Nox sarmalayıcısı YA DA bu
/// dosyanın kendi testindeki elle yazılmış bir Zig işlevi) çağırıp yanıtı
/// yazar, bağlantıyı kapatır.
/// Faz HH.6 (bkz. nox-teknik-spesifikasyon.md §3.68): TEK bir bağlantının
/// sonsuza dek (okuma zaman aşımı HH.7'ye kadar YOK olduğundan) bir
/// fiber'ı MONOPOLİZE etmesini önleyen ek bir DoS sınırı — Q.5'in
/// `MAX_REQUEST_BODY_BYTES`/`DEFAULT_MAX_CONCURRENT_CONNECTIONS`iyle AYNI
/// ruhta, TAMAMLAYICI bir üst sınır.
const MAX_REQUESTS_PER_CONNECTION: usize = 1000;

/// İstek başlığı doğrulaması (request-smuggling / ayrıştırma belirsizliği savunması). std ayrıştırıcısının kabul ettiği ama RFC 9110/9112'ye göre reddedilmesi gereken biçimler:
/// başlıkta NUL, iki nokta üstüste olmayan satır, alan adında boşluk/kontrol/ayırıcı karakter (`X A: v`), HTTP/1.1'de `Host` yokluğu, `Content-Length` ile `Transfer-Encoding` birlikte,
/// `chunked` dışında/ek bir `Transfer-Encoding` (ör. `gzip, chunked`: sıkıştırma çözücümüz yok → 501).
const HeadVerdict = enum { ok, bad_request, not_implemented };

fn isTchar(c: u8) bool {
    return switch (c) {
        '!', '#', '$', '%', '&', '\'', '*', '+', '-', '.', '^', '_', '`', '|', '~' => true,
        '0'...'9', 'a'...'z', 'A'...'Z' => true,
        else => false,
    };
}

fn validateRequestHead(head_buffer: []const u8, is_http11: bool) HeadVerdict {
    if (std.mem.indexOfScalar(u8, head_buffer, 0) != null) return .bad_request;
    var lines = std.mem.splitSequence(u8, head_buffer, "\r\n");
    _ = lines.next(); // istek satırı
    var has_host = false;
    var has_cl = false;
    var te_value: ?[]const u8 = null;
    while (lines.next()) |line| {
        if (line.len == 0) break;
        const colon = std.mem.indexOfScalar(u8, line, ':') orelse return .bad_request;
        if (colon == 0) return .bad_request;
        const name = line[0..colon];
        for (name) |c| if (!isTchar(c)) return .bad_request;
        const value = std.mem.trim(u8, line[colon + 1 ..], " \t");
        if (std.ascii.eqlIgnoreCase(name, "host")) has_host = true;
        if (std.ascii.eqlIgnoreCase(name, "content-length")) has_cl = true;
        if (std.ascii.eqlIgnoreCase(name, "transfer-encoding")) {
            if (te_value != null) return .bad_request; // yinelenen Transfer-Encoding
            te_value = value;
        }
    }
    if (is_http11 and !has_host) return .bad_request;
    if (te_value) |te| {
        if (has_cl) return .bad_request; // CL + TE: smuggling vektörü, RFC 9112 §6.1 "hata olarak ele alınmalı"
        if (!std.ascii.eqlIgnoreCase(te, "chunked")) return .not_implemented;
    }
    return .ok;
}

/// `Transfer-Encoding: chunked` istek gövdesinin sonucu (bkz. `readChunkedBody`).
/// 413 (`max_body_bytes` aşıldı): `configure(too_large_body=, too_large_content_type=)` ayarlıysa o gövde/tür, değilse düz metin (v2.9.0, E4.3).
fn respondTooLarge(request: *std.http.Server.Request, gpa: std.mem.Allocator) void {
    if (serve_text.tooLarge(gpa)) |tl| {
        defer tl.free(gpa);
        request.respond(tl.body, .{
            .status = .payload_too_large,
            .keep_alive = false,
            .extra_headers = &.{.{ .name = "content-type", .value = tl.contentType() }},
        }) catch {};
        return;
    }
    request.respond("Payload Too Large", .{ .status = .payload_too_large, .keep_alive = false }) catch {};
}

const ChunkedResult = enum { ok, too_large, invalid, closed };

/// RFC 9112 §7.1 chunked gövdesini KENDİ çözücümüzle okur. Zig std'nin `http.Reader` chunked çözücüsü `FFFFFFFFFFFFFFFF` gibi bir parça boyutunda `chunk_len + 2` toplamında tamsayı
/// taşmasıyla paniğe düşüyordu: tek bir kötü istek tüm sunucuyu öldürüyordu (HTTP fuzz testi buldu). Burada boyut en çok 16 onaltılık basamak, toplam gövde `max_bytes` ile sınırlıdır,
/// parça uzantıları (`;ext`) yok sayılır, artçı başlıklar (trailer) en çok 8 KiB okunup atılır; hiçbir adımda taşma olamaz.
fn readChunkedBody(in: *std.Io.Reader, out: *std.Io.Writer, max_bytes: usize, trailers_out: *std.ArrayListUnmanaged(u8), gpa: std.mem.Allocator) ChunkedResult {
    var total: usize = 0;
    while (true) {
        const line = in.takeDelimiterInclusive('\n') catch |err| return switch (err) {
            error.StreamTooLong => .invalid,
            else => .closed,
        };
        // "<hex>[;ext]\r\n"
        var end = line.len;
        while (end > 0 and (line[end - 1] == '\n' or line[end - 1] == '\r')) end -= 1;
        const hex_end = std.mem.indexOfScalar(u8, line[0..end], ';') orelse end;
        const digits = std.mem.trim(u8, line[0..hex_end], " \t");
        if (digits.len == 0 or digits.len > 16) return .invalid;
        var size: u64 = 0;
        for (digits) |c| {
            const d = std.fmt.charToDigit(c, 16) catch return .invalid;
            size = (size << 4) | d;
        }
        if (size == 0) {
            // Artçı başlıklar (trailer): boş satıra kadar okunur ve `trailers_out`a "Ad: değer\n" satırları olarak toplanır.
            var trailer_bytes: usize = 0;
            while (true) {
                const t = in.takeDelimiterInclusive('\n') catch |err| return switch (err) {
                    error.StreamTooLong => .invalid,
                    else => .closed,
                };
                trailer_bytes += t.len;
                if (trailer_bytes > 8 * 1024) return .invalid;
                const tl = std.mem.trim(u8, t, "\r\n");
                if (tl.len == 0) return .ok;
                trailers_out.appendSlice(gpa, tl) catch return .invalid;
                trailers_out.append(gpa, '\n') catch return .invalid;
            }
        }
        if (size > max_bytes or total > max_bytes - @as(usize, @intCast(size))) return .too_large;
        total += @intCast(size);
        in.streamExact64(out, size) catch return .closed;
        // Parça verisinin ardından CRLF.
        const crlf = in.takeArray(2) catch return .closed;
        if (crlf[0] != '\r' or crlf[1] != '\n') return .invalid;
    }
}

// ---- HTTP/3 yapıştırıcı (v2.1.115, spec §3.455) -------------------------------------------------------------------------------------------------------------

/// HTTP/3 çalışırken HTTP/1.1 ve HTTP/2 yanıtlarına eklenen `alt-svc` değeri (`h3=":port"; ma=86400`); motor kapalıyken uzunluk 0.
var g_alt_svc: [48]u8 = undefined;
var g_alt_svc_len: std.atomic.Value(usize) = .init(0);

/// `headers`ta `alt-svc` yoksa ve HTTP/3 açıksa, başlıklara `alt-svc` ekleyen YENİ bir dilim (çağıran `gpa` ile serbest bırakır); aksi halde `null` (özgün başlıklar kullanılır).
fn headersWithAltSvc(gpa: std.mem.Allocator, headers: []const std.http.Header) ?[]std.http.Header {
    const n = g_alt_svc_len.load(.acquire);
    if (n == 0) return null;
    for (headers) |h| if (std.ascii.eqlIgnoreCase(h.name, "alt-svc")) return null;
    const out = gpa.alloc(std.http.Header, headers.len + 1) catch return null;
    @memcpy(out[0..headers.len], headers);
    out[headers.len] = .{ .name = "alt-svc", .value = g_alt_svc[0..n] };
    return out;
}

/// `serveImpl` başına bir HTTP/3 (QUIC) motoru: TLS sunucusuyla AYNI port numarasında UDP dinler, AYNI handler'ı çağırır. Motor tek bir sabitlenmiş fiber'dır (`h3_server.run`).
const H3Ctx = struct {
    gpa: std.mem.Allocator,
    rt: ?*anyopaque,
    handler: HandlerFn,
    handler_ctx: ?*anyopaque,
    ctx_refcounted: bool,
    needs_headers: bool,
    max_body_bytes: usize,
    qctx: quic.Ctx,
    listener: quic.Listener,
    stop: std.atomic.Value(bool) = .init(false),
    done: std.atomic.Value(bool) = .init(false),
};

/// Genel amaçlı bağlı fiber başlatır (`h2SpawnFiber`ın bağlantı bağımsız hali).
fn spawnFiberGeneric(gpa: std.mem.Allocator, entry: *const fn (*anyopaque) void, arg: *anyopaque, pinned: bool) bool {
    const s = bridge.currentFiberScheduler() orelse return false;
    const stack = s.acquireStack() catch return false;
    const fiber = fiber_mod.Fiber.createWithStack(gpa, entry, arg, stack) catch {
        s.releaseStack(stack);
        return false;
    };
    if (s.pool_live_count) |plc| {
        _ = plc.fetchAdd(1, .monotonic);
    } else {
        s.live_count += 1;
    }
    if (pinned) {
        if (s.pool_activity_epoch) |epoch| _ = epoch.fetchAdd(1, .release);
        s.markReady(fiber);
    } else if (s.ownDeque()) |d| {
        d.pushBottom(fiber) catch s.markReady(fiber);
        if (s.pool_activity_epoch) |epoch| _ = epoch.fetchAdd(1, .release);
    } else {
        s.markReady(fiber);
    }
    return true;
}

fn h3Spawn(user: *anyopaque, entry: *const fn (*anyopaque) void, arg: *anyopaque, pinned: bool) bool {
    const c: *H3Ctx = @ptrCast(@alignCast(user));
    return spawnFiberGeneric(c.gpa, entry, arg, pinned);
}

fn h3ShuttingDown() bool {
    return shuttingDown();
}

/// Geri basınçta handler'ın kooperatif ~1 ms beklemesi (diğer fiber'lar ilerler).
fn h3Pause() void {
    if (!fiber_net.sleepCooperative(1)) http_client.sleepMs(1);
}

/// Bir HTTP/3 isteğinin handler fiber'ı: isteği Nox değerlerine çevirir, uygulama handler'ını çağırır, yanıtı motorun sahip olacağı belleğe kopyalar (HTTP/2 yolunun `h2ServeStream` gövdesiyle aynı sözleşme).
fn h3Serve(user: *anyopaque, gpa: std.mem.Allocator, req: *const h3srv.Request, out: *h3srv.Response) bool {
    const c: *H3Ctx = @ptrCast(@alignCast(user));
    const rt = c.rt;
    const method_str = http_client.dupeToNoxStr(rt, req.method) orelse return false;
    defer str_mod.nox_str_release(rt, method_str);
    const target_str = http_client.dupeToNoxStr(rt, req.path) orelse return false;
    defer str_mod.nox_str_release(rt, target_str);
    // v2.9.0 (E4.6, Aether 2.1): QUIC bağlantısının karşı uç adresi (önceden hep boştu).
    const peer_addr_str = http_client.dupeToNoxStr(rt, req.peer_addr) orelse return false;
    defer str_mod.nox_str_release(rt, peer_addr_str);

    var headers_list: std.ArrayListUnmanaged(std.http.Header) = .empty;
    defer {
        for (headers_list.items) |h| {
            str_mod.nox_str_release(rt, @ptrCast(@constCast(h.name.ptr)));
            str_mod.nox_str_release(rt, @ptrCast(@constCast(h.value.ptr)));
        }
        headers_list.deinit(gpa);
    }
    if (c.needs_headers) {
        for (req.headers) |h| {
            const name_copy = http_client.dupeToNoxStr(rt, h.name) orelse continue;
            const value_copy = http_client.dupeToNoxStr(rt, h.value) orelse {
                str_mod.nox_str_release(rt, name_copy);
                continue;
            };
            headers_list.append(gpa, .{ .name = str_mod.nox_str_slice(name_copy), .value = str_mod.nox_str_slice(value_copy) }) catch {
                str_mod.nox_str_release(rt, name_copy);
                str_mod.nox_str_release(rt, value_copy);
                continue;
            };
        }
    }
    const body_str = http_client.dupeToNoxStr(rt, req.body) orelse return false;
    defer str_mod.nox_str_release(rt, body_str);

    var req_handle: ServerRequest = .{
        .method = method_str,
        .target = target_str,
        .body = body_str,
        .headers = headers_list.items,
        .peer_addr = peer_addr_str,
        .gpa = gpa,
        .h3 = req.ctl,
    };
    const resp_payload = c.handler(c.handler_ctx, &req_handle);
    // `req.stream(...)` kullanıldıysa yanıt zaten akışta; motor `ctlEnd` ile bitirir (handler istisna fırlatsa bile akış başlamışsa kesilmeden kapanır).
    if (h3srv.ctlStarted(req.ctl)) {
        if (resp_payload) |rp| destroyResponse(rt, gpa, @ptrCast(@alignCast(rp)));
        out.* = .{ .status = 200, .streamed = true };
        return true;
    }
    const resp: *ServerResponse = @ptrCast(@alignCast(resp_payload orelse return false));
    defer destroyResponse(rt, gpa, resp);

    const body_slice: []const u8 = if (resp.body) |p| str_mod.nox_str_slice(p) else &.{};
    const body_copy = gpa.dupe(u8, body_slice) catch return false;
    errdefer gpa.free(body_copy);
    const hs = gpa.alloc(h3srv.Header, resp.headers.len) catch return false;
    var n: usize = 0;
    errdefer {
        for (hs[0..n]) |h| {
            gpa.free(h.name);
            gpa.free(h.value);
        }
        gpa.free(hs);
    }
    for (resp.headers) |h| {
        const nm = gpa.dupe(u8, h.name) catch return false;
        const vl = gpa.dupe(u8, h.value) catch {
            gpa.free(nm);
            return false;
        };
        hs[n] = .{ .name = nm, .value = vl };
        n += 1;
    }
    out.* = .{ .status = resp.status, .headers = hs, .body = body_copy };
    return true;
}

fn h3EngineEntry(arg: *anyopaque) void {
    const c: *H3Ctx = @ptrCast(@alignCast(arg));
    h3srv.run(c.gpa, &c.listener, .{
        .max_body_bytes = c.max_body_bytes,
        .max_header_bytes = g_serve_config.max_header_bytes.load(.monotonic),
    }, .{
        .user = c,
        .serve = h3Serve,
        .spawn = h3Spawn,
        .shuttingDown = h3ShuttingDown,
        .pause = h3Pause,
    }, &c.stop);
    c.done.store(true, .release);
}

/// `h` TLS sertifikası saklıyorsa, HTTP/3 açıksa ve OpenSSL >= 3.5 varsa UDP QUIC motorunu başlatır; aksi halde `null` (sessiz: HTTP/1.1 + HTTP/2 etkilenmez).
fn startH3(rt: ?*anyopaque, gpa: std.mem.Allocator, h: *ServerHandle, handler: HandlerFn, handler_ctx: ?*anyopaque, needs_headers: bool, ctx_refcounted: bool, max_body_bytes: usize) ?*H3Ctx {
    if (comptime !quic.supported) return null;
    if (g_serve_config.http3.load(.monotonic) != 1) return null;
    const cert = h.tls_cert orelse return null;
    const key = h.tls_key orelse return null;
    if (bridge.currentFiberScheduler() == null) return null;
    if (!quic.available()) {
        std.debug.print("nox.http: HTTP/3 requested but OpenSSL >= 3.5 (QUIC) is not available; serving HTTP/1.1 + HTTP/2 only\n", .{});
        return null;
    }
    const port: u16 = @intCast(nox_http_server_port(h));
    var qctx = quic.newServerCtx(cert.ptr, key.ptr) catch |e| {
        std.debug.print("nox.http: HTTP/3 disabled: QUIC context failed ({t})\n", .{e});
        return null;
    };
    // v2.9.0 (E4.6): `serve_multicore_tls` worker'ları aynı UDP portunu `SO_REUSEPORT` ile paylaşır (POSIX). Windows'ta paylaşım yoktur:
    // ilk worker bağlanır, diğerleri HTTP/3'ü sessizce atlar (istekler o worker'a gelir).
    const shared = h.h3_shared;
    const bound: quic.Error!quic.Listener = if (configuredBind4()) |a|
        quic.Listener.openOpts(&qctx, .{ .v4 = @bitCast(a) }, port, shared)
    else if (configuredBind6()) |a|
        quic.Listener.openOpts(&qctx, .{ .v6 = a }, port, shared)
    else
        quic.Listener.openAnyAddrOpts(&qctx, port, shared);
    const listener = bound catch |e| {
        if (!(shared and builtin.os.tag == .windows)) std.debug.print("nox.http: HTTP/3 disabled: UDP port {d} could not be opened ({t})\n", .{ port, e });
        qctx.deinit();
        return null;
    };
    const c = gpa.create(H3Ctx) catch {
        var l = listener;
        l.deinit();
        qctx.deinit();
        return null;
    };
    c.* = .{
        .gpa = gpa,
        .rt = rt,
        .handler = handler,
        .handler_ctx = handler_ctx,
        .ctx_refcounted = ctx_refcounted,
        .needs_headers = needs_headers,
        .max_body_bytes = max_body_bytes,
        .qctx = qctx,
        .listener = listener,
    };
    if (ctx_refcounted) handlerCtxRetain(handler_ctx);
    if (!spawnFiberGeneric(gpa, h3EngineEntry, c, true)) {
        if (ctx_refcounted) handlerCtxRelease(handler_ctx);
        c.listener.deinit();
        c.qctx.deinit();
        gpa.destroy(c);
        return null;
    }
    if (std.fmt.bufPrint(&g_alt_svc, "h3=\":{d}\"; ma=86400", .{port})) |v| g_alt_svc_len.store(v.len, .release) else |_| {}
    return c;
}

fn stopH3(c: ?*H3Ctx) void {
    const ctx = c orelse return;
    g_alt_svc_len.store(0, .release);
    ctx.stop.store(true, .release);
    while (!ctx.done.load(.acquire)) drainPause();
    ctx.listener.deinit();
    ctx.qctx.deinit();
    if (ctx.ctx_refcounted) handlerCtxRelease(ctx.handler_ctx);
    ctx.gpa.destroy(ctx);
}

// ---- HTTP/2 yapıştırıcı (v2.0.127, spec §3.332) -----------------------------------------------------------------------------------------------------------

/// Aynı süreçte bağlı bir fiber başlatır (bkz. `serveImpl`nin bağlantı fiber'ı başlatma kalıbı: `acquireStack` + `createWithStack` + canlı sayaç + deque'e it).
fn h2SpawnFiber(user: *anyopaque, entry: h2srv.FiberFn, arg: *anyopaque, pinned: bool) bool {
    const conn: *ConnCtx = @ptrCast(@alignCast(user));
    const s = bridge.currentFiberScheduler() orelse return false;
    const stack = s.acquireStack() catch return false;
    const fiber = fiber_mod.Fiber.createWithStack(conn.allocator, entry, arg, stack) catch {
        s.releaseStack(stack);
        return false;
    };
    if (s.pool_live_count) |plc| {
        _ = plc.fetchAdd(1, .monotonic);
    } else {
        s.live_count += 1;
    }
    if (pinned) {
        // Çalınamaz: deque'e girmez, bu işçinin hazır listesinde kalır (bkz. `spawnPinnedSized`).
        if (s.pool_activity_epoch) |epoch| _ = epoch.fetchAdd(1, .release);
        s.markReady(fiber);
    } else if (s.ownDeque()) |d| {
        d.pushBottom(fiber) catch s.markReady(fiber);
        if (s.pool_activity_epoch) |epoch| _ = epoch.fetchAdd(1, .release);
    } else {
        s.markReady(fiber);
    }
    return true;
}

fn h2ShuttingDown() bool {
    return shuttingDown();
}

fn h2CloseRead(user: *anyopaque) void {
    const conn: *ConnCtx = @ptrCast(@alignCast(user));
    if (builtin.os.tag == .windows) {
        _ = io_mod.WinSock.shutdown(@intFromPtr(conn.fd), 0);
    } else {
        _ = std.c.shutdown(conn.fd, 0);
    }
}

fn h2SetLingerTimeout(user: *anyopaque, ms: u32) void {
    const conn: *ConnCtx = @ptrCast(@alignCast(user));
    if (conn.tls_conn) |tc| {
        tc.read_timeout_ms = ms;
    } else if (conn.reader_timeout) |t| {
        t.* = ms;
    }
}

fn h2AfterPreface(user: *anyopaque, wake: *const fn (*anyopaque) void, wake_arg: *anyopaque) void {
    const conn: *ConnCtx = @ptrCast(@alignCast(user));
    if (conn.tls_conn) |tc| {
        tc.read_timeout_ms = std.math.maxInt(u32);
        tls_server.enterSharedMode(tc, wake, wake_arg);
    } else if (conn.reader_timeout) |t| {
        t.* = std.math.maxInt(u32);
    }
}

fn h2FlushTransport(user: *anyopaque) void {
    const conn: *ConnCtx = @ptrCast(@alignCast(user));
    if (conn.tls_conn) |tc| tls_server.tlsFlush(tc) catch {};
}

/// Bir HTTP/2 akışının handler fiber'ı: isteği Nox değerlerine çevirir, uygulama handler'ını çağırır ve yanıtı akışa yazar (HTTP/1.1 yolunun `connectionEntry` gövdesiyle aynı sözleşme).
fn h2ServeStream(user: *anyopaque, st: *h2srv.Stream) void {
    const conn: *ConnCtx = @ptrCast(@alignCast(user));
    const gpa = conn.allocator;
    const rt = conn.rt;
    if (st.ws_connect) return h2ServeWebSocket(conn, st);
    const method_str = http_client.dupeToNoxStr(rt, st.method) orelse return;
    defer str_mod.nox_str_release(rt, method_str);
    const target_str = http_client.dupeToNoxStr(rt, st.path) orelse return;
    defer str_mod.nox_str_release(rt, target_str);
    const peer_addr_str = http_client.dupeToNoxStr(rt, conn.peer_addr.slice()) orelse return;
    defer str_mod.nox_str_release(rt, peer_addr_str);

    var headers_list: std.ArrayListUnmanaged(std.http.Header) = .empty;
    defer {
        for (headers_list.items) |h| {
            str_mod.nox_str_release(rt, @ptrCast(@constCast(h.name.ptr)));
            str_mod.nox_str_release(rt, @ptrCast(@constCast(h.value.ptr)));
        }
        headers_list.deinit(gpa);
    }
    if (conn.needs_headers) {
        for (st.headers.items) |h| {
            const name_copy = http_client.dupeToNoxStr(rt, h.name) orelse continue;
            const value_copy = http_client.dupeToNoxStr(rt, h.value) orelse {
                str_mod.nox_str_release(rt, name_copy);
                continue;
            };
            headers_list.append(gpa, .{ .name = str_mod.nox_str_slice(name_copy), .value = str_mod.nox_str_slice(value_copy) }) catch {
                str_mod.nox_str_release(rt, name_copy);
                str_mod.nox_str_release(rt, value_copy);
                continue;
            };
        }
    }
    const body_str = http_client.dupeToNoxStr(rt, st.body.items) orelse return;
    defer str_mod.nox_str_release(rt, body_str);

    var req_handle: ServerRequest = .{
        .method = method_str,
        .target = target_str,
        .body = body_str,
        .headers = headers_list.items,
        .peer_addr = peer_addr_str,
        .gpa = gpa,
        .h2 = st,
    };
    const resp_payload = conn.handler(conn.handler_ctx, &req_handle);
    defer if (resp_payload) |r| destroyResponse(rt, gpa, @ptrCast(@alignCast(r)));

    // `req.stream(...)` kullanıldıysa yanıt zaten akışta; motor `ensureFinished` ile bitirir.
    if (h2srv.responseStarted(st)) return;
    if (resp_payload) |r| {
        const resp: *ServerResponse = @ptrCast(@alignCast(r));
        const body_slice: []const u8 = if (resp.body) |p| str_mod.nox_str_slice(p) else &.{};
        const alt = headersWithAltSvc(gpa, resp.headers);
        defer if (alt) |a| gpa.free(a);
        h2srv.respond(st, @intCast(resp.status), alt orelse resp.headers, body_slice);
    }
    // payload yoksa (handler istisna fırlattı): motor 500 döner.
}

/// RFC 8441: HTTP/2 akışı üstünde WebSocket. Akışın gelen DATA'sı `Reader`, giden DATA `Writer` olur; mevcut `websocket_server` çerçeveleme/handler kodu DEĞİŞMEDEN çalışır.
const H2WsReader = struct {
    interface: std.Io.Reader,
    st: *h2srv.Stream,

    fn stream(io_r: *std.Io.Reader, io_w: *std.Io.Writer, limit: std.Io.Limit) std.Io.Reader.StreamError!usize {
        const self: *H2WsReader = @alignCast(@fieldParentPtr("interface", io_r));
        const dest = limit.slice(try io_w.writableSliceGreedy(1));
        const n = h2srv.inboundRead(self.st, dest) orelse return error.EndOfStream;
        io_w.advance(n);
        return n;
    }
};

const H2WsWriter = struct {
    interface: std.Io.Writer,
    st: *h2srv.Stream,

    fn drain(io_w: *std.Io.Writer, data: []const []const u8, splat: usize) std.Io.Writer.Error!usize {
        const self: *H2WsWriter = @alignCast(@fieldParentPtr("interface", io_w));
        if (!h2srv.streamSend(self.st, io_w.buffered())) return error.WriteFailed;
        for (data[0 .. data.len - 1]) |chunk| {
            if (!h2srv.streamSend(self.st, chunk)) return error.WriteFailed;
        }
        const pattern = data[data.len - 1];
        var i: usize = 0;
        while (i < splat) : (i += 1) {
            if (!h2srv.streamSend(self.st, pattern)) return error.WriteFailed;
        }
        return io_w.consume(io_w.end + std.Io.Writer.countSplat(data, splat));
    }
};

fn h2ServeWebSocket(conn: *ConnCtx, st: *h2srv.Stream) void {
    const ws_handler = conn.ws_handler orelse {
        h2srv.respond(st, 501, &.{}, "Not Implemented");
        return;
    };
    var version_ok = false;
    for (st.headers.items) |h| {
        if (std.ascii.eqlIgnoreCase(h.name, "sec-websocket-version") and std.mem.eql(u8, std.mem.trim(u8, h.value, " \t"), "13")) version_ok = true;
    }
    if (!version_ok) {
        h2srv.respond(st, 400, &.{.{ .name = "sec-websocket-version", .value = "13" }}, "Bad Request");
        return;
    }
    // El sıkışma: HTTP/2'de yalnızca `200` (Sec-WebSocket-Accept yok); ardından akışın DATA'sı WebSocket çerçeveleridir.
    if (!h2srv.streamBegin(st, 200, &.{})) return;
    var rbuf: [4096]u8 = undefined;
    var wbuf: [4096]u8 = undefined;
    var reader: H2WsReader = .{ .interface = .{ .vtable = &.{ .stream = H2WsReader.stream }, .buffer = &rbuf, .seek = 0, .end = 0 }, .st = st };
    var writer: H2WsWriter = .{ .interface = .{ .vtable = &.{ .drain = H2WsWriter.drain }, .buffer = &wbuf }, .st = st };
    var wsc: websocket_server.WsServerConn = .{ .reader = &reader.interface, .writer = &writer.interface };
    ws_handler(conn.handler_ctx, &wsc);
    writer.interface.flush() catch {};
    h2srv.streamEnd(st);
}

/// Bağlantıyı HTTP/2 olarak yürütür (ALPN `h2` ya da düz TCP'de `PRI` ön eki).
fn runHttp2(conn: *ConnCtx, reader: *std.Io.Reader, writer: *std.Io.Writer, tls_conn: ?*tls_server.TlsConn, plain_timeout: *u32) void {
    conn.tls_conn = tls_conn;
    conn.reader_timeout = plain_timeout;
    const cfg: h2srv.Config = .{
        .max_body_bytes = conn.max_body_bytes,
        .max_header_bytes = g_serve_config.max_header_bytes.load(.monotonic),
        .read_timeout_ms = conn.read_timeout_ms,
        .ws_enabled = conn.ws_handler != null,
    };
    const hooks: h2srv.Hooks = .{
        .user = conn,
        .serveStream = h2ServeStream,
        .spawn = h2SpawnFiber,
        .shuttingDown = h2ShuttingDown,
        .closeRead = h2CloseRead,
        .setLingerTimeout = h2SetLingerTimeout,
        .afterPreface = h2AfterPreface,
        .flushTransport = h2FlushTransport,
    };
    h2srv.run(conn.allocator, reader, writer, cfg, hooks);
}

fn connectionEntry(arg: *anyopaque) void {
    const conn: *ConnCtx = @ptrCast(@alignCast(arg));
    const gpa = conn.allocator;
    const rt = conn.rt;
    defer gpa.destroy(conn);
    // `gpa.destroy(conn)`den ÖNCE çalışmalı (LIFO) — `conn.handler_ctx`i okur.
    defer if (conn.ctx_refcounted) handlerCtxRelease(conn.handler_ctx);
    defer _ = closeSocket(conn.fd);
    // Faz MN.12: bu ARTIK atomik — bkz. `ConnCtx.active_connections`'ın
    // belge notu (`serveImpl`) — bağlantı fiber'ı ÇALINMIŞSA bu `defer`
    // KABUL EDEN worker'DAN FARKLI bir OS iş parçacığında çalışabilir.
    defer {
        _ = conn.active_connections.active.fetchSub(1, .monotonic);
        conn.active_connections.unref(gpa);
    }

    // Kayıttan çıkış, fd kapanmadan ve sayaç serbest kalmadan ÖNCE çalışmalı (LIFO: en son bildirilen ilk çalışır) — aksi halde `shutdownIdle` kapanmış/yeniden kullanılmış bir fd'ye dokunurdu.
    defer conn.active_connections.unregister(conn);

    const scheduler = bridge.currentFiberScheduler();

    // İstek satırı + başlıkların sığacağı tampon (yapılandırılabilir, varsayılan 16 KiB; eskiden yığında sabit 4 KiB). Yığında değil öbekte: bağlantı fiber'ının yığını (192 KiB) handler'a kalsın.
    const read_buf = gpa.alloc(u8, conn.head_buf_len) catch return;
    defer gpa.free(read_buf);
    var write_buf: [4096]u8 = undefined;
    var fiber_reader = FiberReader.init(conn.fd, scheduler, read_buf, conn.read_timeout_ms);
    var fiber_writer = FiberWriter.init(conn.fd, scheduler, &write_buf);

    // Faz "sunucu-tarafı TLS": `conn.tls_ctx` AYARLIYSA `std.http.Server`e
    // VERİLECEK Reader/Writer ÇİFTİ `fiber_reader`/`fiber_writer` YERİNE bu
    // İKİSİNİN TLS eşleniği OLUR — `connectionEntry`nin GERİ KALANI
    // (`server.receiveHead`/gövde okuma/`request.respond`) `reader_ptr`/
    // `writer_ptr`nin ARKASINDA TLS OLUP OLMADIĞINDAN TAMAMEN BİHABERDİR
    // (bkz. plan dosyasının "ŞEFFAF katman" tasarım ilkesi).
    var tls_conn: ?*tls_server.TlsConn = null;
    defer if (tls_conn) |tc| tls_server.tlsShutdown(tc, gpa);
    var tls_read_buf: [4096]u8 = undefined;
    var tls_write_buf: [4096]u8 = undefined;
    var tls_reader: tls_server.TlsServerReader = undefined;
    var tls_writer: tls_server.TlsServerWriter = undefined;

    var reader_ptr: *std.Io.Reader = &fiber_reader.interface;
    var writer_ptr: *std.Io.Writer = &fiber_writer.interface;

    if (conn.tls_ctx) |ctx| {
        const tc = tls_server.acceptHandshake(ctx, conn.fd, scheduler, conn.read_timeout_ms, gpa) catch return;
        tls_conn = tc;
        tls_reader = tls_server.TlsServerReader.init(tc, &tls_read_buf);
        tls_writer = tls_server.TlsServerWriter.init(tc, &tls_write_buf);
        reader_ptr = &tls_reader.interface;
        writer_ptr = &tls_writer.interface;
    }

    // HTTP/2: TLS'te ALPN `h2` seçildiyse ya da düz TCP'de bağlantı `PRI` (istemci ön eki) ile başlıyorsa (h2c önceden bilinen) bağlantı HTTP/2 motoruna devredilir; HTTP/1.1 yolu
    // aşağıda DEĞİŞMEDEN sürer. Motor fiber ister (okuyucu/yazıcı/handler fiber'ları): fiber dışı eşzamanlı kabulde kullanılmaz.
    if (h2srv.supported and scheduler != null and g_serve_config.http2.load(.monotonic) != 2) {
        var use_h2 = false;
        if (tls_conn) |tc| {
            use_h2 = tc.alpn_h2;
        } else {
            conn.idle.store(true, .release);
            if (reader_ptr.peek(3)) |first| {
                use_h2 = std.mem.eql(u8, first, "PRI");
            } else |_| {}
            conn.idle.store(false, .release);
        }
        if (use_h2) {
            runHttp2(conn, reader_ptr, writer_ptr, tls_conn, &fiber_reader.read_timeout_ms);
            return;
        }
    }

    // Faz HH.6: `std.http.Server` ZATEN "aynı bağlantıda birden çok
    // isteği" desteklemek İçin tasarlanmıştır (bkz. `Server.zig`nin modül
    // üstü notu) — TEK `receiveHead()` çağrısı YERİNE bir döngüye alınır.
    // HER turun `defer`leri (Zig'in blok-kapsamlı defer semantiği
    // sayesinde) O TURUN sonunda (bir SONRAKİ `receiveHead`den ÖNCE)
    // ateşlenir — ÖNCEKİ (tek-istekli) davranışla AYNI temizlik disiplini,
    // yalnızca TEKRARLANIR.
    var server: std.http.Server = .init(reader_ptr, writer_ptr);
    var requests_served: usize = 0;
    while (requests_served < MAX_REQUESTS_PER_CONNECTION) : (requests_served += 1) {
        // Yeni istek beklenirken "boşta": graceful shutdown bu bağlantının okumasını EOF'a çevirip kapatabilir. Bayrak önce kurulur, sonra kapanış denetlenir — iki yönden biri mutlaka yakalar.
        conn.idle.store(true, .release);
        if (shuttingDown()) break;
        var request = server.receiveHead() catch |err| {
            conn.idle.store(false, .release);
            // Ayrıştırılabilen ama kabul edilmeyen istekler için istemciye bir durum kodu ver (eskiden bağlantı sessizce kesiliyordu); okuma/kopma hatalarında yalnızca kapat.
            const status_line: ?[]const u8 = switch (err) {
                error.HttpHeadersOversize => "HTTP/1.1 431 Request Header Fields Too Large\r\nConnection: close\r\nContent-Length: 0\r\n\r\n",
                error.HttpHeadersInvalid => "HTTP/1.1 400 Bad Request\r\nConnection: close\r\nContent-Length: 0\r\n\r\n",
                else => null,
            };
            if (status_line) |sl| {
                writer_ptr.writeAll(sl) catch {};
                writer_ptr.flush() catch {};
            }
            break;
        };

        conn.idle.store(false, .release);
        switch (validateRequestHead(request.head_buffer, request.head.version == .@"HTTP/1.1")) {
            .ok => {},
            .bad_request => {
                request.respond("Bad Request", .{ .status = .bad_request, .keep_alive = false }) catch {};
                break;
            },
            .not_implemented => {
                request.respond("Not Implemented", .{ .status = .not_implemented, .keep_alive = false }) catch {};
                break;
            },
        }

        // Faz "sunucu-tarafı WebSocket Upgrade": `conn.ws_handler` AYARLIYSA
        // HER istek ÖNCE Upgrade ADAYI olarak SUNULUR. `reader_ptr`/
        // `writer_ptr` (yukarıda, TLS var/yok FARK ETMEKSİZİN `std.http.
        // Server.init`e VERİLEN AYNI işaretçiler) `tryHandleUpgrade`e
        // GEÇİRİLİR — `std.http.Server.receiveHead`in İÇ arabelleğinde
        // headers SONRASI fazla baytlar (erken bir WS frame'i) OLABİLECEĞİ
        // İçİn bu ZORUNLUDUR (bkz. plan dosyasının "kritik doğruluk kısıtı").
        if (conn.ws_handler) |wsh| {
            const upgrade_result = websocket_server.tryHandleUpgrade(rt, &request, reader_ptr, writer_ptr, wsh, conn.handler_ctx) catch break;
            switch (upgrade_result) {
                // Handler DÖNDÜĞÜNDE bağlantının TÜM ömrü ZATEN TÜKETİLDİ —
                // İstek döngüsüne ASLA GERİ DÖNÜLMEZ (fonksiyonun ÜST
                // seviye `defer`leri fd'yi/`conn`u/TLS oturumunu YİNE DE
                // temizler).
                .upgraded => return,
                .rejected => {
                    request.respond("Bad Request", .{ .status = .bad_request, .keep_alive = false }) catch {};
                    break;
                },
                .not_upgrade => {},
            }
        }

        // Faz HH.2: ÖNCEDEN `gpa.dupe` (düz kopya) — `nox_http_request_*`
        // ÇAĞRILDIĞINDA `dupeToNoxStr` İKİNCİ bir ARC kopyası çıkarırdı.
        // ARTIK TEK kopya DOĞRUDAN burada, ARC-sahipli olarak inşa edilir;
        // `connectionEntry`nin KENDİ referansı `defer` İLE HER ZAMAN
        // serbest bırakılır (erişimciler `retain` eder, bu `defer`i
        // ETKİLEMEZ).
        const method_str = http_client.dupeToNoxStr(rt, @tagName(request.head.method)) orelse break;
        defer str_mod.nox_str_release(rt, method_str);
        const target_str = http_client.dupeToNoxStr(rt, request.head.target) orelse break;
        defer str_mod.nox_str_release(rt, target_str);
        const peer_addr_str = http_client.dupeToNoxStr(rt, conn.peer_addr.slice()) orelse break;
        defer str_mod.nox_str_release(rt, peer_addr_str);

        var headers_list: std.ArrayListUnmanaged(std.http.Header) = .empty;
        defer {
            for (headers_list.items) |h| {
                str_mod.nox_str_release(rt, @ptrCast(@constCast(h.name.ptr)));
                str_mod.nox_str_release(rt, @ptrCast(@constCast(h.value.ptr)));
            }
            headers_list.deinit(gpa);
        }
        // Performans (bkz. proje planı, "Nox tavan hızı" bölümü, Madde 2):
        // handler'ın KAYNAK kodu `req.headers`e HİÇ dokunmuyorsa (`conn.
        // needs_headers == false`, `genHttpServeWrapper`nin DERLEME-
        // ZAMANI `UsedRequestFields.headers` analizinden GELİR) bu döngü
        // TAMAMEN atlanır — `headers_list` BOŞ kalır, header başına 2
        // ARC tahsisi (`dupeToNoxStr`) HİÇ YAPILMAZ.
        if (conn.needs_headers) {
            var it = request.iterateHeaders();
            while (it.next()) |h| {
                if (builtin.is_test) test_header_loop_iterations += 1;
                const name_copy = http_client.dupeToNoxStr(rt, h.name) orelse continue;
                const value_copy = http_client.dupeToNoxStr(rt, h.value) orelse {
                    str_mod.nox_str_release(rt, name_copy);
                    continue;
                };
                headers_list.append(gpa, .{ .name = str_mod.nox_str_slice(name_copy), .value = str_mod.nox_str_slice(value_copy) }) catch {
                    str_mod.nox_str_release(rt, name_copy);
                    str_mod.nox_str_release(rt, value_copy);
                    continue;
                };
            }
        }

        // `Expect: 100-continue`: std `readerExpectNone` bunu varsaymaz (assert); onay satırını yazıp bayrağı temizle, geçersiz beklentiyi 417 ile reddet.
        if (request.head.expect != null) {
            request.writeExpectContinue() catch |err| {
                if (err == error.HttpExpectationFailed) request.respond("Expectation Failed", .{ .status = .expectation_failed, .keep_alive = false }) catch {};
                break;
            };
        }
        var transfer_buffer: [1024]u8 = undefined;
        const chunked_body = request.head.method.requestHasBody() and request.head.transfer_encoding == .chunked;
        const body_reader: *std.Io.Reader = if (chunked_body) .ending else request.readerExpectNone(&transfer_buffer);
        // Gövde HÂLÂ düz (ARC-DIŞI) bir `Writer.Allocating`e PARÇA PARÇA
        // okunur — soket okumaları ARC bloklarının aksine artımlı olarak
        // BÜYÜYEMEDİĞİNDEN bu ADIM KAÇINILMAZDIR. ARC'a geçiş, TÜM gövde
        // toplandıktan SONRA TEK bir `dupeToNoxStr` çağrısıyla (aşağıda)
        // olur — `nox_http_request_body`nin ARTIK YENİDEN kopyalamaması
        // İÇİN yeterli (ikinci kopya BURADA, TEK kopyaya indirgenir).
        var trailer_blob: std.ArrayListUnmanaged(u8) = .empty;
        defer trailer_blob.deinit(gpa);
        var body_out: std.Io.Writer.Allocating = .init(gpa);
        defer body_out.deinit();
        // Faz Q.5: `streamRemaining` (SINIRSIZ) YERİNE `conn.max_body_bytes`e
        // kadar PARÇA PARÇA okunur — her `stream` çağrısı `FiberReader.stream`
        // aracılığıyla TEK bir soket okumasına denk geldiğinden (bkz. modül
        // üstü not), sınır AŞILDIĞI ANDA daha fazla veri OKUNMADAN durulur
        // (saldırganın gönderdiği KALAN baytlar HİÇ tüketilmez/tahsis edilmez).
        var body_too_large = false;
        if (chunked_body) {
            // Kendi chunked çözücümüz (std'ninki dev parça boyutunda taşma paniğine düşüyordu).
            switch (readChunkedBody(reader_ptr, &body_out.writer, conn.max_body_bytes, &trailer_blob, gpa)) {
                .ok => server.reader.state = .ready,
                .too_large => {
                    respondTooLarge(&request, gpa);
                    break;
                },
                .invalid => {
                    writer_ptr.writeAll("HTTP/1.1 400 Bad Request\r\nConnection: close\r\nContent-Length: 0\r\n\r\n") catch {};
                    writer_ptr.flush() catch {};
                    break;
                },
                .closed => break,
            }
        }
        while (!chunked_body) {
            const n = body_reader.stream(&body_out.writer, .unlimited) catch |err| switch (err) {
                error.EndOfStream => break,
                else => break,
            };
            if (n == 0) break;
            if (body_out.written().len > conn.max_body_bytes) {
                respondTooLarge(&request, gpa);
                body_too_large = true;
                break;
            }
        }
        if (body_too_large) break;
        // Content-Length'ten az gövde geldiyse (bağlantı yarıda kesildi) istek tamamlanmış sayılmaz: handler'a kesik gövde verilmez.
        if (!chunked_body and request.head.method.requestHasBody()) {
            if (request.head.content_length) |cl| {
                if (body_out.written().len < cl) {
                    request.respond("Bad Request", .{ .status = .bad_request, .keep_alive = false }) catch {};
                    break;
                }
            }
        }

        const body_str = http_client.dupeToNoxStr(rt, body_out.written()) orelse break;
        defer str_mod.nox_str_release(rt, body_str);

        var req_handle: ServerRequest = .{
            .method = method_str,
            .target = target_str,
            .body = body_str,
            .headers = headers_list.items,
            .peer_addr = peer_addr_str,
            .http_request = &request,
            .gpa = gpa,
            .trailers_blob = trailer_blob.items,
        };

        const resp_payload = conn.handler(conn.handler_ctx, &req_handle);
        defer if (resp_payload) |r| destroyResponse(rt, gpa, @ptrCast(@alignCast(r)));

        // Handler akışlı yanıt başlattıysa (`req.stream(...)`): başlık ve gövde parçaları ZATEN yazıldı. Dönüş değeri (ya da istisna) yok sayılır, kapanış parçası yazılır, bağlantı kapatılır
        // (akıştan sonra keep-alive yok: bir sonraki istek ile çerçeveleme karışmasın).
        if (req_handle.stream) |st| {
            defer gpa.destroy(st);
            defer releaseHeaderList(rt, gpa, st.trailers);
            _ = finishH1Stream(st);
            break;
        }

        if (resp_payload) |r| {
            const resp: *ServerResponse = @ptrCast(@alignCast(r));
            const body_slice: []const u8 = if (resp.body) |p| str_mod.nox_str_slice(p) else &.{};
            const alt = headersWithAltSvc(gpa, resp.headers);
            defer if (alt) |a| gpa.free(a);
            request.respond(body_slice, .{
                .status = @enumFromInt(resp.status),
                .keep_alive = keepAliveAllowed(requests_served),
                .extra_headers = alt orelse resp.headers,
            }) catch break;
        } else {
            request.respond("Internal Server Error", .{
                .status = .internal_server_error,
                .keep_alive = keepAliveAllowed(requests_served),
            }) catch break;
        }

        // Faz HH.6 — DÜZELTME: ÖNCEDEN `server.reader.state != .ready`
        // kontrol ediliyordu, ama BU YANLIŞTI: `connectionEntry` gövdeyi
        // `respond()`DAN ÖNCE ELLE TÜKETTİĞİNDEN (bkz. yukarıdaki `body_
        // reader.stream` döngüsü — `MAX_REQUEST_BODY_BYTES` sınırını
        // PARÇA PARÇA denetleyebilmek İÇİN GEREKLİ), `reader`in İÇ durumu
        // `respond()` ÇAĞRILMADAN ÖNCE ZATEN `.received_head`in ÖTESİNE
        // (`.ready`e) GEÇMİŞ olur — `discardBody`nin "kapanıyor OLARAK
        // işaretle" dalı YALNIZCA `.received_head`DEN geçiş yaptığından
        // (bkz. Zig std'sinin `Server.zig`si), gövdeli (POST/PUT) istekler
        // İçin bu bayrak HİÇ tetiklenmez — `state` HER ZAMAN `.ready`
        // GÖRÜNÜR, İSTEMCİ `Connection: close` GÖNDERMİŞ OLSA BİLE (GERÇEK
        // bir SONSUZ askıda kalma İLE — `zig build test`nin gövdeli-istek
        // golden testlerinde — YAKALANDI). Bunun yerine İSTEMCİNİN
        // BEYAN ETTİĞİ tercih (`request.head.keep_alive`) DOĞRUDAN
        // kullanılır — `respond()`e HER ZAMAN `.keep_alive = true`
        // GEÇTİĞİMİZDEN, Zig'in KENDİ `server_keep_alive AND request.head.
        // keep_alive` formülü BUNA (`request.head.keep_alive`in KENDİSİNE)
        // İNDİRGENİR; bu, HTTP SÜRÜM varsayılanını (HTTP/1.0 vs 1.1) DA
        // ZATEN İÇERİR (bkz. `Request.Head.parse`).
        if (!request.head.keep_alive or !keepAliveAllowed(requests_served)) break;
    }
}

/// Eşzamanlı bağlantı sınırı dolu: istemci neden reddedildiğini görsün diye TEK bir en-iyi-çaba `503` yazılıp soket kapatılır (okuma/yazma beklenmez, tampon doluysa yazı kaybolur ve istemci yalnızca
/// kapanışı görür; eskiden her zaman yalnızca kapanış görülürdü). Maliyet: reddedilen bağlantı başına bir `write` + `close`.
fn rejectOverloaded(fd: posix.fd_t) void {
    const msg = "HTTP/1.1 503 Service Unavailable\r\nConnection: close\r\nRetry-After: 1\r\nContent-Length: 0\r\n\r\n";
    if (builtin.os.tag == .windows) {
        _ = io_mod.WinSock.send(@intFromPtr(fd), msg.ptr, @intCast(msg.len), 0);
    } else {
        _ = std.c.write(fd, msg.ptr, msg.len);
    }
    closeSocket(fd);
}

/// Bu bağlantıda `requests_served` (0 tabanlı) numaralı isteğin yanıtı bağlantıyı açık tutabilir mi? Kapanıyorsak ya da bu son izinli istekse (`MAX_REQUESTS_PER_CONNECTION`) hayır: yanıt `Connection: close`
/// taşımalı ki istemci kapanışı beklenmedik bir kopma (okuma hatası, kalıcı bağlantıda yeniden deneme) olarak görmesin.
fn keepAliveAllowed(requests_served: usize) bool {
    return !shuttingDown() and requests_served + 1 < MAX_REQUESTS_PER_CONNECTION;
}

/// Kabul döngüsü — `bridge.currentFiberScheduler()`e göre fiber-native
/// (`nonBlockingAccept`, bağlantı BAŞINA bare bir fiber SPAWN edilir, kabul
/// döngüsünün KENDİSİ hemen bir SONRAKİ bağlantıyı beklemeye döner) YA DA
/// senkron (fiber DIŞI — bağlantılar SIRAYLA, doğrudan `connectionEntry`
/// çağrılarak işlenir, eşzamanlılık YOK ama YİNE DE doğru çalışır) davranır.
/// `max_connections <= 0` İSE SINIRSIZ (gerçek bir sunucu programı İÇİN);
/// pozitifse TAM O SAYIDA bağlantı kabul edilince döner (bu dosyanın KENDİ
/// testinin deterministik olması İÇİN gerekli).
/// `shared_budget` (Faz MN.11.1): `null`/`0` İSE (SINIRSIZ serve, HER
/// tek-worker `nox.http.serve`/`serve_tls`/`serve_ws`/`serve_fd*` çağrısı
/// VE `serve_multicore`nin SINIRSIZ [`max_connections<=0`] yolu) davranış
/// AYNEN eski `served`-yerel-sayaçlı yoldur. DOLU İSE (SADECE `serve_
/// multicore`nin SINIRLI yolu) bkz. `SharedServeBudget`nin belge notu.
export fn nox_http_serve_raw(rt: ?*anyopaque, server: ?*anyopaque, handler: HandlerFn, handler_ctx: ?*anyopaque, max_connections: i64, needs_headers: i32, shared_budget: ?*anyopaque) callconv(.c) void {
    serveImpl(rt, server, handler, handler_ctx, null, max_connections, g_serve_config.max_concurrent.load(.monotonic), g_serve_config.max_body_bytes.load(.monotonic), g_serve_config.read_timeout_ms.load(.monotonic), (needs_headers & SERVE_FLAG_NEEDS_HEADERS) != 0, (needs_headers & SERVE_FLAG_REFCOUNTED_CTX) != 0, @ptrCast(@alignCast(shared_budget)));
}

/// `nox_http_serve_raw`/`nox_http_serve_ws_raw`nin `needs_headers`
/// parametresi ARTIK bir BAYRAK ALANIDIR: bit 0 = header'lar okunuyor,
/// bit 1 = `handler_ctx` bir `HandlerCtx`. Mevcut çağıranlar 0/1 geçer
/// (bit 1 HİÇ set değil) — davranış BİREBİR AYNI.
const SERVE_FLAG_NEEDS_HEADERS: i32 = 1;
const SERVE_FLAG_REFCOUNTED_CTX: i32 = 2;

/// Faz B.2 (Aether NOX_LIMITATIONS.md madde 4+19): `nox.http.serve*`e bir
/// closure/bağlı-değer handler'ı geçirebilmek için sarmalayıcıya (`HandlerFn`
/// `(ctx, req)` imzası DEĞİŞTİRİLMEDEN) taşınan bağlam. QBE sarmalayıcısı
/// `rt`yi `@0`, closure'ı `@8`den OKUR — bu düzen ABI'dir.
/// Ömür: `refs` ATOMİK (bağlantı fiber'ları M:N havuzunda başka bir
/// worker'da bitebilir); serve çağrısının KENDİ payı + her bağlantının payı.
/// Sıfıra inince closure bırakılır, bağlam serbest bırakılır.
const HandlerCtx = extern struct {
    rt: ?*anyopaque,
    closure: ?*anyopaque,
    refs: usize,
};

/// `closure`ı retain eder, `refs = 1` ile yeni bir bağlam döner (çağıranın
/// payı). Başarısızlıkta `null`.
export fn nox_http_handler_ctx_new(rt: ?*anyopaque, closure: ?*anyopaque) callconv(.c) ?*anyopaque {
    const state: *asap.RuntimeState = @ptrCast(@alignCast(rt orelse return null));
    const ctx = state.allocator().create(HandlerCtx) catch return null;
    arc.nox_rc_retain(closure);
    ctx.* = .{ .rt = rt, .closure = closure, .refs = 1 };
    return ctx;
}

fn handlerCtxRetain(p: ?*anyopaque) void {
    const ctx: *HandlerCtx = @ptrCast(@alignCast(p orelse return));
    _ = @atomicRmw(usize, &ctx.refs, .Add, 1, .monotonic);
}

fn handlerCtxRelease(p: ?*anyopaque) void {
    const ctx: *HandlerCtx = @ptrCast(@alignCast(p orelse return));
    if (@atomicRmw(usize, &ctx.refs, .Sub, 1, .acq_rel) != 1) return;
    const rt = ctx.rt;
    if (ctx.closure) |c| {
        const base: [*]const u8 = @ptrCast(c);
        const rel_addr: *align(1) const usize = @ptrCast(base + 8);
        const rel_fn: *const fn (?*anyopaque, ?*anyopaque) callconv(.c) void = @ptrFromInt(rel_addr.*);
        rel_fn(rt, c);
    }
    const state: *asap.RuntimeState = @ptrCast(@alignCast(rt orelse return));
    state.allocator().destroy(ctx);
}

/// `nox_http_handler_ctx_new`in döndürdüğü çağıran payını bırakır.
export fn nox_http_handler_ctx_release(ctx: ?*anyopaque) callconv(.c) void {
    handlerCtxRelease(ctx);
}

/// Faz "sunucu-tarafı WebSocket Upgrade": `nox_http_serve_raw`nin AYNISI,
/// AMA EK bir `ws_handler` İLE — `handler_ctx` HER İKİ handler İçİn de
/// PAYLAŞILIR (bkz. `ConnCtx.ws_handler`nin belge notu). `handler`,
/// Upgrade OLMAYAN (`.not_upgrade`) istekler İçİn ÇALIŞMAYA DEVAM eder —
/// TEK bir sunucu HEM normal HTTP rotalarını HEM DE WS Upgrade'i
/// KARIŞIK sunabilir. `shared_budget`: bkz. `nox_http_serve_raw`nin notu.
export fn nox_http_serve_ws_raw(rt: ?*anyopaque, server: ?*anyopaque, handler: HandlerFn, handler_ctx: ?*anyopaque, ws_handler: websocket_server.WsHandlerFn, max_connections: i64, needs_headers: i32, shared_budget: ?*anyopaque) callconv(.c) void {
    serveImpl(rt, server, handler, handler_ctx, ws_handler, max_connections, g_serve_config.max_concurrent.load(.monotonic), g_serve_config.max_body_bytes.load(.monotonic), g_serve_config.read_timeout_ms.load(.monotonic), (needs_headers & SERVE_FLAG_NEEDS_HEADERS) != 0, (needs_headers & SERVE_FLAG_REFCOUNTED_CTX) != 0, @ptrCast(@alignCast(shared_budget)));
}

/// `nox_http_serve_raw`nin GERÇEK gövdesi — `max_concurrent`/`max_body_bytes`/
/// `read_timeout_ms` PARAMETRE olarak ALINIR (dışa açık C ABI'nin İMZASINI
/// DEĞİŞTİRMEDEN, bkz. `genHttpServe`'in `nox_http_serve_raw`ı SABİT
/// 5-argümanlı imzayla çağırması) — bu, `MAX_REQUEST_BODY_BYTES`/`DEFAULT_
/// MAX_CONCURRENT_CONNECTIONS`/`READ_TIMEOUT_MS` gibi GERÇEKÇİ (büyük)
/// varsayılanları BEKLEMEDEN, testlerin KÜÇÜK/HIZLI değerlerle sınırları
/// GERÇEKTEN EGZERSİZ edebilmesi İÇİNDİR (bkz. aşağıdaki testler).
fn serveImpl(rt: ?*anyopaque, server: ?*anyopaque, handler: HandlerFn, handler_ctx: ?*anyopaque, ws_handler: ?websocket_server.WsHandlerFn, max_connections: i64, max_concurrent: usize, max_body_bytes: usize, read_timeout_ms: u32, needs_headers: bool, ctx_refcounted: bool, shared_budget: ?*SharedServeBudget) void {
    const state: *asap.RuntimeState = @ptrCast(@alignCast(rt orelse return));
    const h: *ServerHandle = @ptrCast(@alignCast(server orelse return));
    const gpa = state.allocator();

    // Faz Q.5 (bkz. Faz MN.12'nin DÜZELTMESİ, aşağı): eşzamanlı bağlantı
    // SAYACI. **ESKİ varsayım (ARTIK YANLIŞ)**: "kabul döngüsü VE bağlantı
    // fiber'ları AYNI OS iş parçacığında çalıştığından atomik olmayan
    // sıradan bir `usize` GÜVENLİDİR" — Faz MN.11.1 SONRASI bağlantı
    // fiber'ları `--release`/M:N havuzunda ÇALINABİLİR hale geldiğinden
    // (bkz. aşağıdaki `s.ownDeque()` dalı) bu ARTIK DOĞRU DEĞİL: ARTIRMA/
    // OKUMA HÂLÂ tek iş parçacıklıdır (HER ZAMAN kabul eden worker'ın
    // KENDİ döngüsü), AMA AZALTMA (`connectionEntry`nin temizlik `defer`ı)
    // bir fiber ÇALINDIYSA TAMAMEN FARKLI bir worker'da çalışabilir —
    // bu YÜZDEN `std.atomic.Value(usize)` (`.monotonic` yeterli, BU sayaç
    // BAŞKA hiçbir belleği senkronize ETMİYOR, salt kabul-kontrolü
    // muhasebesi).
    const counter = gpa.create(ConnCounter) catch return;
    counter.* = .{};
    defer counter.unref(gpa);

    installShutdownSignals();

    // HTTP/3 (opt-in, `nox.http.set_http3`): TLS ile aynı port numarasında UDP/QUIC; accept döngüsü bitince (ve bağlantılar boşaldıktan sonra) kapatılır.
    const h3_ctx = startH3(rt, gpa, h, handler, handler_ctx, needs_headers, ctx_refcounted, max_body_bytes);
    defer stopH3(h3_ctx);

    var served: i64 = 0;
    accept_loop: while (true) {
        // Graceful shutdown: yeni bağlantı kabul etme (aşağıdaki drain uçuştakileri bitirir).
        if (shuttingDown()) break :accept_loop;
        // Faz MN.11.1: `shared_budget` DOLU İSE (SADECE `serve_multicore`nin
        // SINIRLI yolu) döngü koşulu PAYLAŞILAN atomik sayaca göre kontrol
        // edilir — YEREL `served` YERİNE (bkz. `SharedServeBudget`nin belge
        // notu). BOŞSA (SINIRSIZ YA DA tek-worker serve) davranış AYNEN
        // eskisi gibi kalır.
        if (shared_budget) |b| {
            if (b.served.load(.acquire) >= b.max_connections) break :accept_loop;
        } else if (!(max_connections <= 0 or served < max_connections)) {
            break :accept_loop;
        }

        const scheduler = bridge.currentFiberScheduler();
        // Faz TEST.5: `shared_budget`e göre SADECE poll ARALIĞI değişir,
        // mantık aynı kalır — `io_mod.nonBlockingAccept` (zaman-aşımsız)
        // ARTIK HİÇ kullanılmıyor (unused ama ZARARSIZ, bilinçli olarak
        // SİLİNMEDİ, bkz. plan dosyası).
        const accept_poll_ms: u32 = if (shared_budget != null) SHARED_BUDGET_POLL_MS else DEFAULT_ACCEPT_POLL_MS;
        const accept_result = if (scheduler) |s|
            (io_mod.nonBlockingAcceptWithTimeout(s, h.listen_fd, accept_poll_ms) catch |e| {
                if (e == error.Timeout) continue :accept_loop;
                break :accept_loop;
            })
        else
            blockingAccept(h.listen_fd) catch break :accept_loop;
        const conn_fd = accept_result.fd;
        served += 1;

        // Faz MN.11.1: BAŞKA bir worker AYNI ANDA kotayı ZATEN doldurmuş
        // OLABİLİR (kernel'in `SO_REUSEPORT` dağılımı bu worker'a YİNE de
        // bir bağlantı yönlendirmiş olsa BİLE) — bu FAZLA bağlantı, hiçbir
        // HTTP yanıtı YAZILMADAN sessizce reddedilir (Q.5'in `max_concurrent`
        // reddiyle AYNI, en-ucuz-tepki ilkesi).
        if (shared_budget) |b| {
            const prev = b.served.fetchAdd(1, .acq_rel);
            if (prev >= b.max_connections) {
                _ = closeSocket(conn_fd);
                continue :accept_loop;
            }
        }

        // Faz Q.5: eşzamanlı bağlantı SINIRI — bir saldırganın `accept()`i
        // sınırsız tekrarlayıp HER biri İÇİN bir fiber+yığın tükettirmesini
        // ÖNLER. Bağlantı DAHA `receiveHead`i bile ÇAĞIRMADAN reddedilir
        // (fd sessizce kapatılır, hiçbir HTTP yanıtı YAZILMAZ — reddetmenin
        // KENDİSİNİN ek kaynak tüketmemesi İÇİN en ucuz tepki).
        if (counter.active.load(.monotonic) >= max_concurrent) {
            rejectOverloaded(conn_fd);
            continue :accept_loop;
        }

        const conn = gpa.create(ConnCtx) catch {
            _ = closeSocket(conn_fd);
            continue;
        };
        conn.* = .{
            .allocator = gpa,
            .rt = rt,
            .fd = conn_fd,
            .peer_addr = accept_result.peer_addr,
            .handler = handler,
            .handler_ctx = handler_ctx,
            .max_body_bytes = max_body_bytes,
            .active_connections = counter,
            .read_timeout_ms = read_timeout_ms,
            .tls_ctx = h.tls_ctx,
            .ws_handler = ws_handler,
            .needs_headers = needs_headers,
            .ctx_refcounted = ctx_refcounted,
            .head_buf_len = g_serve_config.max_header_bytes.load(.monotonic),
        };
        _ = counter.refs.fetchAdd(1, .monotonic); // conn'un referansı (connectionEntry bırakır)
        counter.register(conn);
        if (ctx_refcounted) handlerCtxRetain(handler_ctx);
        // **KÖK NEDEN düzeltmesi (kullanım-sonrası-serbest-bırakma, TLS +
        // fiber zamanlaması — bkz. `tls_server.ctxTakeExtraRef`nin belge
        // notu):** `max_connections` sınırına TAM OLARAK bu bağlantıda
        // ULAŞILIRSA, bu döngü (dolayısıyla `nox_http_serve_raw`) bu
        // bağlantının fiber'ı HENÜZ BİR KEZ BİLE ÇALIŞTIRILMADAN döner —
        // codegen'in HEMEN ARDINDAN çağırdığı `nox_http_server_close`
        // (bkz. `emitServeAndClose`), `owns_tls_ctx` İSE, PAYLAŞILAN
        // `SSL_CTX*`yi bu fiber `SSL_new(ctx)`yi HİÇ ÇAĞIRMADAN SERBEST
        // BIRAKIR — bağlantı fiber'ı SONRADAN çalıştırıldığında `SSL_new`
        // ÇOKTAN yok edilmiş bir `ctx`i dereferans edip GERÇEK, tekrarlanabilir
        // bir `EXC_BAD_ACCESS`e (`libssl`de) düşer. Düzeltme: `ctx`nin
        // OpenSSL'in KENDİ atomik referans sayacına, bu bağlantı ADINA
        // fazladan BİR referans EKLENİR — `acceptHandshake` `SSL_new`
        // çağrısından HEMEN SONRA (bkz. onun belge notu) bunu geri verir,
        // bu ARADA `ctx` sunucunun KENDİ referansı ERKEN bırakılsa BİLE
        // CANLI kalır.
        if (conn.tls_ctx) |ctx| tls_server.ctxTakeExtraRef(ctx);
        // `connectionEntry`nin (fiber İÇİNDE YA DA senkron çağrıldığında
        // AYNI şekilde) `defer ... active_connections.fetchSub(1, ...)`i
        // bunu HER ZAMAN dengeler — spawn/çağrı BAŞARISIZ OLURSA (aşağıdaki `catch`
        // dalları) `connectionEntry` HİÇ ÇALIŞMAZ, bu yüzden O durumlarda
        // sayaç ELLE geri alınır (bkz. aşağı).
        _ = counter.active.fetchAdd(1, .monotonic);

        if (scheduler) |s| {
            // Dil stabilizasyonu fazı §M.4: ÖNCEDEN `Fiber.create` DOĞRUDAN
            // çağrılıyordu — bu HER ZAMAN taze bir 256 KiB yığın tahsis
            // eder, `Scheduler`in fiber-yığın HAVUZUNU (performans fazında
            // `async_task_churn` İÇİN inşa edilmişti) HİÇ KULLANMAZ. Bağlantı
            // fiber'ı TAMAMLANINCA `Scheduler.run()`ün MEVCUT temizleme yolu
            // (`destroyKeepStack`+`releaseStack`) yığını YİNE DE havuza GERİ
            // KOYARDI — yani havuz DOLAR ama HİÇ ÇEKİLMEZDİ, her YENİ
            // bağlantı YİNE DE taze bir tahsis öderdi (`spawn`ın KENDİSİNİN
            // ZATEN çözdüğü AYNI darboğaz, sunucu yolunda YENİDEN ortaya
            // çıkmış — bkz. `benchmarks/http_bench.zig`nin ÖNCESİ/SONRASI
            // ölçümü). Düzeltme: `spawn` İLE AYNI `acquireStack`+
            // `createWithStack` çifti.
            const stack = s.acquireStack() catch {
                // `connectionEntry`/`acceptHandshake` ARTIK HİÇ ÇALIŞMAYACAĞINDAN
                // (bu yüzden `ctxReleaseExtraRef`e ASLA ULAŞMAYACAĞINDAN),
                // yukarıda alınan fazladan referans BURADA elle geri verilir
                // (bkz. `ctxTakeExtraRef`nin belge notu) — aksi halde `ctx`
                // ASLA GERÇEKTEN sıfır referansa DÜŞMEZ (kalıcı bir "referans
                // sızıntısı", çökme DEĞİL ama YİNE DE bir kaynak sızıntısı).
                if (conn.tls_ctx) |ctx| tls_server.ctxReleaseExtraRef(ctx);
                _ = counter.active.fetchSub(1, .monotonic);
                counter.unregister(conn);
                counter.unref(gpa); // conn'un referansı (fiber hiç çalışmayacak)
                gpa.destroy(conn);
                _ = closeSocket(conn_fd);
                continue;
            };
            const fiber = fiber_mod.Fiber.createWithStack(gpa, connectionEntry, conn, stack) catch {
                if (conn.tls_ctx) |ctx| tls_server.ctxReleaseExtraRef(ctx);
                _ = counter.active.fetchSub(1, .monotonic);
                counter.unregister(conn);
                counter.unref(gpa); // conn'un referansı (fiber hiç çalışmayacak)
                s.releaseStack(stack);
                gpa.destroy(conn);
                _ = closeSocket(conn_fd);
                continue;
            };
            // `scheduler_mod.spawn`ın KENDİ iç tarifiyle AYNI (bkz. modül
            // üstü not) — `Task` sarmalamadan `live_count`ı elle artırıyoruz,
            // `Scheduler.run()`ün MEVCUT temizleme yolu bunu dengeler.
            //
            // **GERÇEK, Faz MN.7b'nin (`nox.http.serve_multicore`nin havuz-
            // tabanlı lowering'i) DENEYEREK bulduğu hata**: BU kod SADECE
            // `self.live_count`e (havuzSUZ sayaç) dokunuyordu — `serve_
            // multicore` HER ZAMAN havuzSUZ, bağımsız bir `RuntimeState`
            // ÇALIŞTIRDIĞI SÜRECE (`nox_thread_spawn` tabanlı ESKİ yol)
            // bu DOĞRUYDU. AMA `nox_pool_serve` (Faz MN.7b) worker'ları TEK
            // paylaşılan bir `WorkerPool`a BAĞLADIĞINDA (`s.pool_live_count
            // != null`), `Scheduler.run()`ün "fiber bitti" temizleme yolu
            // (bkz. `scheduler.zig`) `self.pool_live_count`I DEĞİL `self.
            // live_count`ı ASLA kullanmaz (`if (self.pool_live_count) |plc|
            // ... else self.live_count -= 1`) — BU bağlantı fiber'ı BİTTİĞİNDE
            // `pool_live_count` (HİÇ artırılmamışken) YİNE DE `fetchSub`
            // EDİLİYORDU — `usize` ALTINA TAŞMA (SIFIRIN ALTINA) İLE dev bir
            // sayıya SIÇRIYOR, `poolWideDeadlockCheck`nin `live > 0` kontrolü
            // BU YÜZDEN HER ZAMAN doğru kalıp (worker'lar GERÇEKTE TAMAMEN
            // boşta olsa BİLE) YANLIŞ pozitif bir "kilitlenme tespit edildi"
            // İLAN EDİYORDU (`nox_pool_serve` İLE N=2 worker, max_connections=1
            // fixture'ında 2 GERÇEK istemci de 200 ALDIKTAN SONRA GERÇEKTEN
            // gözlemlendi). Düzeltme: `scheduler_mod.spawn`nin KENDİ deseni
            // BİREBİR izlenir — havuzluysa `pool_live_count` artırılır,
            // `self.live_count`e HİÇ dokunulmaz.
            if (s.pool_live_count) |plc| {
                _ = plc.fetchAdd(1, .monotonic);
            } else {
                s.live_count += 1;
            }
            // Faz MN.12 (bkz. proje planı — SO_REUSEPORT'un [Faz MN.11]
            // worker'lar arası dengesiz bağlantı dağılımının, Aether'in
            // GERÇEK per-istek maliyetli handler'ında `--release` altında
            // 8 worker'ı 1 worker'DAN DAHA YAVAŞ hale getirmesinin
            // düzeltmesi): ÖNCEDEN bu fiber KOŞULSUZ `s.markReady(fiber)`
            // İLE DOĞRUDAN `s`nin KENDİ `ready` listesine ekleniyordu —
            // Chase-Lev work-stealing deque'ine ASLA GİRMİYORDU (bkz.
            // Faz MN.7b'nin BULDUĞU, ARTIK ESKİMİŞ "bağlantılar worker'lar
            // arası ÇALINAMAZ" notu, `tests/compat/http_serve_multicore_
            // pool_golden_test.zig`). Bu, `SO_REUSEPORT`nin bir worker'a
            // FAZLA bağlantı yönlendirdiği durumda O worker'ın TÜM bu
            // bağlantıları TEK BAŞINA, SONSUZA KADAR işlemesi (hiçbir boşta
            // kardeş YARDIM EDEMEMESİ) demekti — ucuz handler'larda (bare
            // ping) görünmez, GERÇEK dispatch maliyetinde (Aether: routing+
            // JSON) ciddi bir darboğaz. Düzeltme: `scheduler_mod.spawn`nin
            // (bkz. onun belge notu) AYNI "deque'e it, İLK-çalıştırmadan
            // SONRA sabitlen" desenini BİREBİR izle — `s.ownDeque()`
            // `sibling_deques.len == 0` İKEN (QBE'nin bağımsız worker'ları,
            // tek-worker `nox.http.serve()`) `null` döndüğünden, BU SADECE
            // `--release`/M:N havuzu yolunu etkiler, QBE'de SIFIR davranış
            // değişikliği.
            if (s.ownDeque()) |d| {
                d.pushBottom(fiber) catch s.markReady(fiber);
                if (s.pool_activity_epoch) |epoch| _ = epoch.fetchAdd(1, .release);
            } else {
                s.markReady(fiber);
            }
        } else {
            connectionEntry(conn);
        }
    }

    // Graceful shutdown: kabul bitti; uçuştaki istekler `drain_timeout_ms` içinde bitsin. Boştaki keep-alive bağlantıları sürekli uyandırıp kapatırız (bir bağlantı yanıtını bitirip boşa
    // çıktıkça yeni tur gerekir); süre dolarsa kalanlar da zorla kapatılır ve `serve` yine DÖNER (takılan bir handler süreci sonsuza dek tutmasın).
    if (shuttingDown()) {
        const drain_ms = g_serve_config.drain_timeout_ms.load(.monotonic);
        const start = monotonicNowMs();
        while (counter.active.load(.acquire) > 0) {
            const waited = monotonicNowMs() - start;
            if (waited >= drain_ms) {
                counter.shutdownIdle(true);
                break;
            }
            counter.shutdownIdle(false);
            drainPause();
        }
    }
}

fn monotonicNowMs() u64 {
    return http_client.monotonicMs();
}

/// Drain beklemesi: fiber içindeysek kooperatif (diğer bağlantı fiber'ları ilerlesin), değilse kısa uyku.
fn drainPause() void {
    if (fiber_net.sleepCooperative(10)) return;
    http_client.sleepMs(10);
}

test "ConnCounter: serveImpl + her ConnCtx birer referans tutar, SON bırakan serbest bırakır (sızıntı/çift-free yok)" {
    const a = std.testing.allocator;
    const c = try a.create(ConnCounter);
    c.* = .{};
    // İki bağlantı referansı al (serveImpl'in kendi başlangıç referansı + 2).
    _ = c.refs.fetchAdd(1, .monotonic);
    _ = c.refs.fetchAdd(1, .monotonic);
    _ = c.active.fetchAdd(2, .monotonic);
    // serveImpl ÖNCE döner (eski hatalı senaryo: sayaç yığındaydı ve sarkıyordu).
    c.unref(a);
    // Bağlantılar SONRADAN biter — sayaç hâlâ geçerli bellek.
    _ = c.active.fetchSub(1, .monotonic);
    c.unref(a);
    try std.testing.expectEqual(@as(usize, 1), c.active.load(.monotonic));
    _ = c.active.fetchSub(1, .monotonic);
    c.unref(a); // SON referans: allocator'a geri verilir (std.testing.allocator sızıntıyı yakalar)
}

// ---- Birim testleri ----------------------------------------------------
//
// **DİKKAT (bkz. `http_client.zig`nin "BLOKE OLMAZ" testinin belge notu VE
// nox-teknik-spesifikasyon.md §3.31'in "İKİNCİ, DAHA DERİN keşif"i):**
// `DebugAllocator`in yığın-izi yakalaması bir fiber'ın SIĞ, sahte-köklü
// çağrı zincirinin ÖTESİNE geçemez. Bu testin `handler` geri çağrısı
// KASITLI OLARAK HİÇBİR `gpa.alloc`/`free` YAPMAZ (yalnızca `page_allocator`
// ile günlük tutar VE sabit bir `nox_http_response_new` çağrısı yapar — BU
// çağrı `state.allocator()` ÜZERİNDEN tahsis YAPAR, ama `connectionEntry`
// (fiber'ın giriş noktasına `fiber.trampoline`den yalnızca 1 çerçeve
// UZAKTA) zaten KENDİSİ `gpa.dupe`/`ArrayList.append` ile TAHSİS yaptığından
// VE testler ZATEN yeşil ÇIKTIĞINDAN, bu senaryoda GERÇEK çağrı derinliği
// (DebugAllocator'ın KENDİ iç izleme çağrılarıyla BİRLİKTE) yeterli
// görünüyor — yine de bu KIRILGAN bir denge olduğundan, GELECEKTE bu testte
// bir "asılı kalma"/segfault gözlemlenirse ÖNCE bu notu OKUYUN.

/// Faz TEST.5: `tests/compat/child_watchdog.zig`nin `ChildWatchdog`ıyla
/// AYNI ilke (arm/disarm, arka-plan iş parçacığı, zaman-aşımında zorla
/// müdahale) — AMA bir `std.process.Child` YERİNE HAM bir POSIX fd
/// üzerinde çalışır (bu dosyanın İÇ testleri GERÇEK bir alt-süreç DEĞİL,
/// AYNI süreç İçİNDE bir `listen_fd` kullanır). `timeout_ms` İçİnde
/// `disarm()` ÇAĞRILMAZSA `listen_fd`yi `closeSocket` İLE kapatır — bu,
/// (a) senkron `blockingAccept`i DOĞRUDAN kesintiye uğratır (POSIX'te
/// BAŞKA bir iş parçacığının bloke ETTİĞİ bir `accept()`/`read()`
/// çağrısını `close()` GÜVENİLİR şekilde `EBADF`YLE SONLANDIRIR), (b)
/// fiber/reaktör yolunda İSE Parça 1'in periyodik yeniden-denemesinin
/// BİR SONRAKİ turunda (en fazla `DEFAULT_ACCEPT_POLL_MS` SONRA) TESPİT
/// EDİLİR. Bu dosyanın KENDİ İÇ testleri DIŞINDA HİÇ KULLANILMADIĞINDAN
/// (paylaşılan bir dosyaya ÇIKARILMASI GEREKMEZ).
const FdWatchdog = struct {
    done: std.atomic.Value(bool) = .init(false),
    thread: std.Thread = undefined,
    active: bool = false,

    fn arm(self: *FdWatchdog, fd: posix.fd_t, timeout_ms: u32) !void {
        self.thread = try std.Thread.spawn(.{}, run, .{ self, fd, timeout_ms });
        self.active = true;
    }

    fn run(self: *FdWatchdog, fd: posix.fd_t, timeout_ms: u32) void {
        const step_ms: i64 = 200;
        var waited: i64 = 0;
        while (waited < timeout_ms) : (waited += step_ms) {
            if (self.done.load(.acquire)) return;
            sleepMs(step_ms);
        }
        if (self.done.load(.acquire)) return;
        _ = closeSocket(fd);
    }

    fn disarm(self: *FdWatchdog) void {
        if (!self.active) return;
        self.done.store(true, .release);
        self.thread.join();
    }
};

const WinSleep = if (builtin.os.tag == .windows) struct {
    extern "kernel32" fn Sleep(dwMilliseconds: u32) callconv(.c) void;
} else struct {};

fn sleepMs(ms: i64) void {
    if (builtin.os.tag == .windows) {
        WinSleep.Sleep(@intCast(ms));
        return;
    }
    const ts: posix.timespec = .{
        .sec = @divTrunc(ms, std.time.ms_per_s),
        .nsec = @mod(ms, std.time.ms_per_s) * std.time.ns_per_ms,
    };
    _ = std.c.nanosleep(&ts, null);
}

fn testWrite(fd: posix.fd_t, bytes: []const u8) isize {
    if (builtin.os.tag == .windows) {
        return io_mod.WinSock.send(@intFromPtr(fd), bytes.ptr, @intCast(bytes.len), 0);
    }
    return std.c.write(fd, bytes.ptr, bytes.len);
}

fn testRead(fd: posix.fd_t, buf: []u8) isize {
    if (builtin.os.tag == .windows) {
        return io_mod.WinSock.recv(@intFromPtr(fd), buf.ptr, @intCast(buf.len), 0);
    }
    return std.c.read(fd, buf.ptr, buf.len);
}

fn testConnect(port: u16) !posix.fd_t {
    if (builtin.os.tag == .windows) {
        io_mod.ensureWinsock();
        const ws = io_mod.WinSock;
        const fd = ws.socket(ws.AF_INET, ws.SOCK_STREAM, 0);
        if (fd == ws.INVALID_SOCKET) return error.SocketFailed;
        var waddr: std.os.windows.ws2_32.sockaddr.in = .{
            .port = std.mem.nativeToBig(u16, port),
            .addr = std.mem.nativeToBig(u32, 0x7f000001),
        };
        if (ws.connect(fd, &waddr, @sizeOf(std.os.windows.ws2_32.sockaddr.in)) != 0) {
            _ = ws.closesocket(fd);
            return error.ConnectFailed;
        }
        return @ptrFromInt(fd);
    }
    const fd = std.c.socket(std.c.AF.INET, std.c.SOCK.STREAM, 0);
    if (fd < 0) return error.SocketFailed;
    var addr: std.c.sockaddr.in = .{
        .port = std.mem.nativeToBig(u16, port),
        .addr = std.mem.nativeToBig(u32, 0x7f000001),
    };
    if (std.c.connect(fd, @ptrCast(&addr), @sizeOf(std.c.sockaddr.in)) != 0) {
        _ = closeSocket(fd);
        return error.ConnectFailed;
    }
    return fd;
}

fn testSendGet(fd: posix.fd_t, path: []const u8) void {
    var buf: [256]u8 = undefined;
    const req = std.fmt.bufPrint(&buf, "GET {s} HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n", .{path}) catch unreachable;
    var off: usize = 0;
    while (off < req.len) {
        const n = testWrite(fd, req[off..]);
        if (n <= 0) break;
        off += @intCast(n);
    }
}

fn testReadAll(fd: posix.fd_t) void {
    var buf: [256]u8 = undefined;
    while (true) {
        const n = testRead(fd, &buf);
        if (n <= 0) break;
    }
}

/// Performans (bkz. proje planı, "Nox tavan hızı" bölümü, Madde 2):
/// `connectionEntry`nin header-kopyalama döngüsünün `conn.needs_headers
/// == false` İKEN GERÇEKTEN atlandığını (SADECE sonuç sözlüğünün boş
/// OLDUĞUNU DEĞİL) DOĞRUDAN kanıtlamak İçİn — `builtin.is_test` İLE
/// KAPILI, SADECE test derlemelerinde artan bir sayaç.
var test_header_loop_iterations: usize = 0;

const TestHandlerLog = struct {
    var log: std.ArrayListUnmanaged([]const u8) = .empty;
    var rt_ptr: ?*anyopaque = null;
    /// v2.9.0 (E4.6): son isteğin `peer_addr`ı (HTTP/3 testinde doğrulanır).
    var last_peer: [64]u8 = undefined;
    var last_peer_len: usize = 0;

    fn handle(_: ?*anyopaque, req: ?*anyopaque) callconv(.c) ?*anyopaque {
        const r: *ServerRequest = @ptrCast(@alignCast(req.?));
        const target = std.mem.span(r.target.?);
        if (r.peer_addr) |pa| {
            const ps = str_mod.nox_str_slice(pa);
            last_peer_len = @min(ps.len, last_peer.len);
            @memcpy(last_peer[0..last_peer_len], ps[0..last_peer_len]);
        } else last_peer_len = 0;
        log.append(std.heap.page_allocator, if (std.mem.eql(u8, target, "/slow")) "slow tamamlandi" else "fast tamamlandi") catch unreachable;
        // Faz HH.3: `nox_http_response_new` ARTIK `body`nin GERÇEK bir ARC
        // `str` (8 baytlık görünmez başlığı OLAN) OLDUĞUNU varsayıp `retain`
        // eder — düz bir C literal'i DOĞRUDAN geçirmek (`retain`in literal'in
        // BAŞLIĞI OLMAYAN belleğine YAZMASINA yol AÇARDI) artık GÜVENSİZ;
        // önce `dupeToNoxStr` İLE gerçek bir ARC dizesi inşa edilir.
        const body = http_client.dupeToNoxStr(rt_ptr, "hi") orelse return null;
        defer str_mod.nox_str_release(rt_ptr, body);
        return nox_http_response_new(rt_ptr, 200, body, null);
    }
};

const ServeArgs = struct {
    rt: ?*anyopaque,
    server: ?*anyopaque,
    max_connections: i64,
    max_concurrent: usize = DEFAULT_MAX_CONCURRENT_CONNECTIONS,
    max_body_bytes: usize = MAX_REQUEST_BODY_BYTES,
    read_timeout_ms: u32 = READ_TIMEOUT_MS,
    ws_handler: ?websocket_server.WsHandlerFn = null,
    needs_headers: bool = true,
    shared_budget: ?*SharedServeBudget = null,
};

fn testServeEntry(arg: *anyopaque) callconv(.c) i64 {
    const args: *ServeArgs = @ptrCast(@alignCast(arg));
    serveImpl(args.rt, args.server, TestHandlerLog.handle, null, args.ws_handler, args.max_connections, args.max_concurrent, args.max_body_bytes, args.read_timeout_ms, args.needs_headers, false, args.shared_budget);
    return 0;
}

fn testSendPost(fd: posix.fd_t, path: []const u8, body: []const u8) void {
    var header_buf: [256]u8 = undefined;
    const header = std.fmt.bufPrint(&header_buf, "POST {s} HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: {d}\r\nConnection: close\r\n\r\n", .{ path, body.len }) catch unreachable;
    var off: usize = 0;
    while (off < header.len) {
        const n = testWrite(fd, header[off..]);
        if (n <= 0) return;
        off += @intCast(n);
    }
    off = 0;
    while (off < body.len) {
        const n = testWrite(fd, body[off..]);
        if (n <= 0) return;
        off += @intCast(n);
    }
}

fn testReadResponse(fd: posix.fd_t, buf: []u8) usize {
    var total: usize = 0;
    while (total < buf.len) {
        const n = testRead(fd, buf[total..]);
        if (n <= 0) break;
        total += @intCast(n);
    }
    return total;
}

test "nox_http_serve_raw: GERÇEK bir TCP bağlantısı kabul edip std.http.Server üzerinden GERÇEK bir istek/yanıt tamamlar" {
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    const server = nox_http_server_listen(rt, 0) orelse return error.ListenFailed;
    defer nox_http_server_close(rt, server);
    const port: u16 = @intCast(nox_http_server_port(server));

    const h: *ServerHandle = @ptrCast(@alignCast(server));
    var watchdog: FdWatchdog = .{};
    try watchdog.arm(h.listen_fd, 15_000);
    defer watchdog.disarm();

    TestHandlerLog.log.clearRetainingCapacity();
    TestHandlerLog.rt_ptr = rt;

    const client_thread = try std.Thread.spawn(.{}, struct {
        fn run(p: u16) void {
            const fd = testConnect(p) catch return;
            defer _ = closeSocket(fd);
            testSendGet(fd, "/hello");
            testReadAll(fd);
        }
    }.run, .{port});
    defer client_thread.join();

    var args: ServeArgs = .{ .rt = rt, .server = server, .max_connections = 1 };
    _ = testServeEntry(&args);

    try std.testing.expectEqual(@as(usize, 1), TestHandlerLog.log.items.len);
    try std.testing.expectEqualStrings("fast tamamlandi", TestHandlerLog.log.items[0]);
}

test "Performans: needs_headers=false iken header kopyalama döngüsü GERÇEKTEN atlanır, true iken çalışır" {
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    const server = nox_http_server_listen(rt, 0) orelse return error.ListenFailed;
    defer nox_http_server_close(rt, server);
    const port: u16 = @intCast(nox_http_server_port(server));

    const h: *ServerHandle = @ptrCast(@alignCast(server));
    var watchdog: FdWatchdog = .{};
    try watchdog.arm(h.listen_fd, 15_000);
    defer watchdog.disarm();

    const sendWithHeaders = struct {
        fn run(p: u16) void {
            const fd = testConnect(p) catch return;
            defer _ = closeSocket(fd);
            var buf: [256]u8 = undefined;
            const req = std.fmt.bufPrint(&buf, "GET /hello HTTP/1.1\r\nHost: 127.0.0.1\r\nX-A: 1\r\nX-B: 2\r\nX-C: 3\r\nConnection: close\r\n\r\n", .{}) catch unreachable;
            var off: usize = 0;
            while (off < req.len) {
                const n = testWrite(fd, req[off..]);
                if (n <= 0) break;
                off += @intCast(n);
            }
            testReadAll(fd);
        }
    }.run;

    // Tur 1: `needs_headers = false` — döngü TAMAMEN atlanmalı (sayaç 0
    // KALMALI), sonuç DEĞİŞMEDEN doğru olmalı (handler HÂLÂ ÇAĞRILIR).
    TestHandlerLog.log.clearRetainingCapacity();
    TestHandlerLog.rt_ptr = rt;
    test_header_loop_iterations = 0;
    {
        const client_thread = try std.Thread.spawn(.{}, struct {
            fn run(p: u16, send: @TypeOf(sendWithHeaders)) void {
                send(p);
            }
        }.run, .{ port, sendWithHeaders });
        defer client_thread.join();
        var args: ServeArgs = .{ .rt = rt, .server = server, .max_connections = 1, .needs_headers = false };
        _ = testServeEntry(&args);
    }
    try std.testing.expectEqual(@as(usize, 1), TestHandlerLog.log.items.len);
    try std.testing.expectEqual(@as(usize, 0), test_header_loop_iterations);

    // Tur 2: AYNI sunucu, AYNI istek şekli, `needs_headers = true` —
    // döngü GERÇEKTEN çalışmalı (sayaç > 0).
    TestHandlerLog.log.clearRetainingCapacity();
    test_header_loop_iterations = 0;
    {
        const client_thread = try std.Thread.spawn(.{}, struct {
            fn run(p: u16, send: @TypeOf(sendWithHeaders)) void {
                send(p);
            }
        }.run, .{ port, sendWithHeaders });
        defer client_thread.join();
        var args: ServeArgs = .{ .rt = rt, .server = server, .max_connections = 1, .needs_headers = true };
        _ = testServeEntry(&args);
    }
    try std.testing.expectEqual(@as(usize, 1), TestHandlerLog.log.items.len);
    try std.testing.expect(test_header_loop_iterations > 0);
}

test "nox_http_serve_raw: bir fiber İÇİNDEN çalıştırıldığında eşzamanlı İKİ bağlantı GERÇEKTEN çakışır (yavaş bağlantı hızlıyı BLOKE ETMEZ)" {
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    bridge.nox_async_init(rt);
    defer bridge.nox_async_deinit(rt);

    const server = nox_http_server_listen(rt, 0) orelse return error.ListenFailed;
    defer nox_http_server_close(rt, server);
    const port: u16 = @intCast(nox_http_server_port(server));

    const h: *ServerHandle = @ptrCast(@alignCast(server));
    var watchdog: FdWatchdog = .{};
    try watchdog.arm(h.listen_fd, 15_000);
    defer watchdog.disarm();

    TestHandlerLog.log.clearRetainingCapacity();
    TestHandlerLog.rt_ptr = rt;

    // "slow" istemci: bağlanır ama isteği GÖNDERMEDEN ÖNCE kısa bir süre
    // bekler — sunucunun bu bağlantı İÇİN `receiveHead`i (dolayısıyla
    // `FiberReader.stream`i) EAGAIN alıp `suspendForIo`ya düşmesini
    // ZORLAR (D.0'ın `nonBlockingRead` testiyle AYNI "sıra kanıtı" deseni).
    const slow_thread = try std.Thread.spawn(.{}, struct {
        fn run(p: u16) void {
            const fd = testConnect(p) catch return;
            defer _ = closeSocket(fd);
            sleepMs(150);
            testSendGet(fd, "/slow");
            testReadAll(fd);
        }
    }.run, .{port});
    defer slow_thread.join();

    const fast_thread = try std.Thread.spawn(.{}, struct {
        fn run(p: u16) void {
            const fd = testConnect(p) catch return;
            defer _ = closeSocket(fd);
            testSendGet(fd, "/fast");
            testReadAll(fd);
        }
    }.run, .{port});
    defer fast_thread.join();

    var args: ServeArgs = .{ .rt = rt, .server = server, .max_connections = 2 };
    const serve_task = bridge.nox_async_spawn(rt, testServeEntry, &args).?;
    try std.testing.expectEqual(@as(i32, 0), bridge.nox_async_run_to_completion(rt));
    _ = bridge.nox_async_await(rt, serve_task);
    bridge.nox_async_destroy_task(rt, serve_task);

    // Sıra KANITI: "slow" bağlantı GÖNDERMEDEN önce beklerken, sunucu
    // BLOKE OLMADAN "fast" bağlantıyı ÖNCE tamamlayabildi.
    try std.testing.expectEqual(@as(usize, 2), TestHandlerLog.log.items.len);
    try std.testing.expectEqualStrings("fast tamamlandi", TestHandlerLog.log.items[0]);
    try std.testing.expectEqualStrings("slow tamamlandi", TestHandlerLog.log.items[1]);
}

/// HTTP/3 testleri için: TCP dinleyicisi ve QUIC için gereken AYNI numaralı UDP portu birlikte boş olan bir port bulur (işletim sistemi TCP için rastgele port verir, aynı numara başka bir testin
/// QUIC istemci soketi tarafından UDP'de kullanılıyor olabilir: `UDP port N could not be opened`). Boş UDP portu önceden yoklanır; TCP dinleyicisi o portta açılır, olmazsa yeniden denenir.
fn listenTlsWithFreeUdp(rt: ?*anyopaque, cert: [*:0]const u8, key: [*:0]const u8) ?*anyopaque {
    if (comptime !quic.supported) return null;
    if (comptime builtin.os.tag == .windows) {
        const win = @import("win_udp.zig");
        var wattempt: usize = 0;
        while (wattempt < 20) : (wattempt += 1) {
            const s = win.udpSocket(win.AF_INET) orelse return null;
            const wport = win.bind4(s, .{ 127, 0, 0, 1 }, 0) orelse {
                win.close(s);
                continue;
            };
            win.close(s);
            if (nox_http_server_listen_tls(rt, @intCast(wport), cert, key)) |srv| return srv;
        }
        return null;
    }
    const c = std.c;
    var attempt: usize = 0;
    while (attempt < 20) : (attempt += 1) {
        const fd = c.socket(c.AF.INET, c.SOCK.DGRAM, 0);
        if (fd < 0) return null;
        var addr: c.sockaddr.in = std.mem.zeroes(c.sockaddr.in);
        addr.family = c.AF.INET;
        addr.addr = std.mem.nativeToBig(u32, 0x7f000001);
        if (c.bind(fd, @ptrCast(&addr), @sizeOf(c.sockaddr.in)) != 0) {
            _ = c.close(fd);
            continue;
        }
        var len: c.socklen_t = @sizeOf(c.sockaddr.in);
        if (c.getsockname(fd, @ptrCast(&addr), &len) != 0) {
            _ = c.close(fd);
            continue;
        }
        const port: u16 = std.mem.bigToNative(u16, addr.port);
        _ = c.close(fd);
        if (nox_http_server_listen_tls(rt, @intCast(port), cert, key)) |srv| return srv;
    }
    return null;
}

test "HTTP/3: serve_tls + set_http3 aynı handler'ı QUIC (UDP) üzerinden çağırır (yerel QUIC istemcisiyle)" {
    if (!quic.supported) return error.SkipZigTest;
    if (!quic.available()) return error.SkipZigTest;
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    bridge.nox_async_init(rt);
    defer bridge.nox_async_deinit(rt);

    g_serve_config.http3.store(1, .monotonic);
    defer g_serve_config.http3.store(0, .monotonic);
    const server = listenTlsWithFreeUdp(rt, "runtime/stdlib_shims/testdata/quic_test_cert.pem", "runtime/stdlib_shims/testdata/quic_test_key.pem") orelse return error.ListenFailed;
    defer nox_http_server_close(rt, server);
    const port: u16 = @intCast(nox_http_server_port(server));

    TestHandlerLog.log.clearRetainingCapacity();
    TestHandlerLog.rt_ptr = rt;

    const Client = struct {
        var status: [8]u8 = undefined;
        var status_len: usize = 0;
        var body: [64]u8 = undefined;
        var body_len: usize = 0;
        fn run(p: u16) void {
            defer nox_http_shutdown_raw();
            var arena_state = std.heap.ArenaAllocator.init(std.heap.page_allocator);
            defer arena_state.deinit();
            const a = arena_state.allocator();
            var cctx = quic.newClientCtx("runtime/stdlib_shims/testdata/quic_test_cert.pem", true) catch |e| {
                std.debug.print("HTTP/3 testi: istemci bağlamı kurulamadı: {s}\n", .{@errorName(e)});
                return;
            };
            defer cctx.deinit();
            // R1-P3.1 (v2.2.54): UDP/QUIC yüklü CI koşucusunda (macOS) ilk el sıkışma/istek kaybolabilir; önceden hata sessizce yutulup durum boş kalıyordu. Bağlantı + istek birlikte
            // yeniden denenir ve her başarısızlık yazdırılır; sunucu YALNIZCA bir kez isteği işler (başarısız denemeler işleyiciye ulaşmaz).
            var attempt: usize = 0;
            while (attempt < 8) : (attempt += 1) {
                var conn = quic.Conn.connect(&cctx, .{ .v4 = .{ 127, 0, 0, 1 } }, p, "localhost", 3000) catch |e| {
                    std.debug.print("HTTP/3 testi: bağlantı denemesi {d} başarısız: {s}\n", .{ attempt, @errorName(e) });
                    continue;
                };
                defer conn.deinit();
                const r = h3srv.testRequest(a, &conn, "GET", "/h3", "") catch |e| {
                    std.debug.print("HTTP/3 testi: istek denemesi {d} başarısız: {s}\n", .{ attempt, @errorName(e) });
                    continue;
                };
                status_len = @min(r.status.len, status.len);
                @memcpy(status[0..status_len], r.status[0..status_len]);
                body_len = @min(r.body.len, body.len);
                @memcpy(body[0..body_len], r.body[0..body_len]);
                return;
            }
            std.debug.print("HTTP/3 testi: 8 denemenin hiçbiri başarılı olmadı\n", .{});
        }
    };
    const t = try std.Thread.spawn(.{}, Client.run, .{port});
    defer t.join();

    var args: ServeArgs = .{ .rt = rt, .server = server, .max_connections = 0 };
    const serve_task = bridge.nox_async_spawn(rt, testServeEntry, &args).?;
    const rc = bridge.nox_async_run_to_completion(rt);
    _ = bridge.nox_async_await(rt, serve_task);
    bridge.nox_async_destroy_task(rt, serve_task);
    g_shutdown.store(false, .release);
    try std.testing.expectEqual(@as(i32, 0), rc);
    try std.testing.expectEqualStrings("200", Client.status[0..Client.status_len]);
    try std.testing.expectEqualStrings("hi", Client.body[0..Client.body_len]);
    try std.testing.expectEqual(@as(usize, 1), TestHandlerLog.log.items.len);
    // v2.9.0 (E4.6): HTTP/3 isteğinde `peer_addr` QUIC bağlantısının karşı ucudur (IPv4-eşlemeli adres IPv4 biçimine normalleşir). OpenSSL
    // 3.5/3.6 `SSL_get_peer_addr` sağlamaz: orada boş kalır.
    const peer = TestHandlerLog.last_peer[0..TestHandlerLog.last_peer_len];
    if (quic.peerAddrSupported()) {
        try std.testing.expect(std.mem.startsWith(u8, peer, "127.0.0.1:"));
    } else {
        try std.testing.expectEqualStrings("", peer);
    }
}

test "HTTP/3: h3_client.request sunucuya GET/POST yapar, yanıt başlıkları ve gövde gelir (alt-svc önbelleği ve geri düşme dahil)" {
    if (!quic.supported) return error.SkipZigTest;
    if (!quic.available()) return error.SkipZigTest;
    // OpenSSL varsayılan güven deposu: test sertifikasını SSL_CERT_FILE ile güvenilir yap (istemci bağlamı ilk kullanımda yüklenir).
    const libc = if (builtin.os.tag == .windows) struct {
        extern "c" fn _putenv_s(name: [*:0]const u8, value: [*:0]const u8) c_int;
        fn setenv(name: [*:0]const u8, value: [*:0]const u8, _: c_int) c_int {
            return _putenv_s(name, value);
        }
    } else struct {
        extern "c" fn setenv(name: [*:0]const u8, value: [*:0]const u8, overwrite: c_int) c_int;
    };
    _ = libc.setenv("SSL_CERT_FILE", "runtime/stdlib_shims/testdata/quic_test_cert.pem", 1);
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    bridge.nox_async_init(rt);
    defer bridge.nox_async_deinit(rt);

    g_serve_config.http3.store(1, .monotonic);
    defer g_serve_config.http3.store(0, .monotonic);
    const server = listenTlsWithFreeUdp(rt, "runtime/stdlib_shims/testdata/quic_test_cert.pem", "runtime/stdlib_shims/testdata/quic_test_key.pem") orelse return error.ListenFailed;
    defer nox_http_server_close(rt, server);
    const port: u16 = @intCast(nox_http_server_port(server));

    TestHandlerLog.log.clearRetainingCapacity();
    TestHandlerLog.rt_ptr = rt;

    const Client = struct {
        var status: u16 = 0;
        var body: [64]u8 = undefined;
        var body_len: usize = 0;
        var post_status: u16 = 0;
        var have_len_header: bool = false;
        var closed_port_fallback: bool = false;
        var pool_after_first: usize = 99;
        var pool_after_second: usize = 99;
        var v6_status: u16 = 0;
        fn run(p: u16) void {
            defer nox_http_shutdown_raw();
            const gpa = std.heap.page_allocator;
            var attempt: usize = 0;
            while (attempt < 8) : (attempt += 1) { // macOS CI koşucusunda ilk el sıkışma(lar) ara sıra `fallback` döner
                switch (h3_client.request(gpa, "127.0.0.1", p, "localhost", "GET", "/h3c", &.{.{ .name = "X-Probe", .value = "1" }}, null, 5000, 4)) {
                    .done => |r| {
                        var rr = r;
                        defer rr.deinit(gpa);
                        status = rr.status;
                        body_len = @min(rr.body.len, body.len);
                        @memcpy(body[0..body_len], rr.body[0..body_len]);
                        for (rr.headers) |h| if (std.mem.eql(u8, h.name, "content-length")) {
                            have_len_header = true;
                        };
                        break;
                    },
                    else => |o| std.debug.print("h3 test: GET attempt {d}: {s}\n", .{ attempt, @tagName(o) }),
                }
            }
            pool_after_first = h3_client.poolIdleCount();
            switch (h3_client.request(gpa, "127.0.0.1", p, "localhost", "POST", "/h3c", &.{}, "payload", 5000, 4)) {
                .done => |r| {
                    var rr = r;
                    defer rr.deinit(gpa);
                    post_status = rr.status;
                },
                else => {},
            }
            pool_after_second = h3_client.poolIdleCount();
            // IPv6 (çift yığınlı dinleyici): yalnızca makinede ::1 varsa anlamlı; yoksa `.fallback` döner ve doğrulama atlanır.
            switch (h3_client.request(gpa, "::1", p, "[::1]", "GET", "/v6", &.{}, null, 3000, 0)) {
                .done => |r| {
                    var rr = r;
                    defer rr.deinit(gpa);
                    v6_status = rr.status;
                },
                else => {},
            }
            h3_client.poolClear();
            // Dinleyen kimse olmayan UDP portu: el sıkışma hiç bitmez -> hiçbir bayt gönderilmeden `.fallback`.
            switch (h3_client.request(gpa, "127.0.0.1", 1, "localhost", "GET", "/", &.{}, null, 1500, 0)) {
                .fallback => closed_port_fallback = true,
                else => {},
            }
        }
    };
    const t = try std.Thread.spawn(.{}, Client.run, .{port});
    defer t.join();

    var args: ServeArgs = .{ .rt = rt, .server = server, .max_connections = 0 };
    const serve_task = bridge.nox_async_spawn(rt, testServeEntry, &args).?;
    const rc = bridge.nox_async_run_to_completion(rt);
    _ = bridge.nox_async_await(rt, serve_task);
    bridge.nox_async_destroy_task(rt, serve_task);
    g_shutdown.store(false, .release);
    try std.testing.expectEqual(@as(i32, 0), rc);
    try std.testing.expectEqual(@as(u16, 200), Client.status);
    try std.testing.expectEqualStrings("hi", Client.body[0..Client.body_len]);
    try std.testing.expect(Client.have_len_header);
    try std.testing.expectEqual(@as(u16, 200), Client.post_status);
    try std.testing.expect(Client.closed_port_fallback);
    // Havuz: her istek bağlantısını boşta bırakır; ikinci istek aynı bağlantıyı yeniden kullandığından boşta sayısı 1 kalır.
    try std.testing.expectEqual(@as(usize, 1), Client.pool_after_first);
    try std.testing.expectEqual(@as(usize, 1), Client.pool_after_second);
    const v6_ok = Client.v6_status == 200;
    const expected_calls: usize = if (v6_ok) 3 else 2;
    try std.testing.expectEqual(expected_calls, TestHandlerLog.log.items.len);
}

test "HTTP/3: headersWithAltSvc yalnızca HTTP/3 açıkken ve başlık yokken ekler" {
    const gpa = std.testing.allocator;
    const hs = [_]std.http.Header{.{ .name = "x-a", .value = "1" }};
    g_alt_svc_len.store(0, .release);
    try std.testing.expect(headersWithAltSvc(gpa, &hs) == null);
    const v = "h3=\":8443\"; ma=86400";
    @memcpy(g_alt_svc[0..v.len], v);
    g_alt_svc_len.store(v.len, .release);
    defer g_alt_svc_len.store(0, .release);
    const out = headersWithAltSvc(gpa, &hs).?;
    defer gpa.free(out);
    try std.testing.expectEqual(@as(usize, 2), out.len);
    try std.testing.expectEqualStrings("alt-svc", out[1].name);
    try std.testing.expectEqualStrings(v, out[1].value);
    const own = [_]std.http.Header{.{ .name = "Alt-Svc", .value = "clear" }};
    try std.testing.expect(headersWithAltSvc(gpa, &own) == null);
}

/// Faz DD.1 (bkz. nox-teknik-spesifikasyon.md §3.60) — çok-çekirdekli
/// sunumun ÇEKİRDEK varsayımını, derleyiciden TAMAMEN İZOLE doğrular:
/// TEK bir paylaşılan `listen_fd` üzerinde İKİ BAĞIMSIZ OS iş parçacığı
/// (HER BİRİ KENDİ `RuntimeState`i VE KENDİ `ServerHandle`ı — `nox_http_
/// server_from_fd` İLE, `owns_fd = false`) senkron (bloklayıcı,
/// `serveImpl`nin `scheduler == null` dalı) `accept()` çağırdığında,
/// GERÇEKTEN ikisi de kendi bağlantısını ALIR — çökme/veri bozulması
/// OLMADAN. `nox_http_server_close`in HİÇBİRİ paylaşılan fd'yi kapatmaz
/// (`owns_fd = false`), bu yüzden HER İKİ İŞ PARÇACIĞI da SORUNSUZ
/// tamamlanabilir.
const ThreadSafeCounter = struct {
    var served: std.atomic.Value(u32) = .init(0);

    // `ctx`, `serveImpl`nin `handler_ctx` olarak GEÇİRDİĞİ, ÇAĞIRAN iş
    // parçacığının KENDİ `rt`sidir (bkz. `sharedFdServeEntry`) — İKİ
    // BAĞIMSIZ iş parçacığı ARASINDA PAYLAŞILAN TEK bir `rt_ptr`
    // KULLANILMASI (ÖNCEKİ, HATALI tasarım) bir iş parçacığının YANIT
    // nesnesini DİĞERİNİN allocator'ıyla oluşturmasına, dolayısıyla
    // `destroyResponse`nin YANLIŞ (çapraz-iş-parçacığı) bir allocator ile
    // serbest bırakmaya ÇALIŞMASINA yol açan GERÇEK bir hataydı
    // (DebugAllocator'ın "bucket eşleşmiyor" doğrulamasıyla YAKALANDI).
    fn handle(ctx: ?*anyopaque, req: ?*anyopaque) callconv(.c) ?*anyopaque {
        _ = req;
        _ = served.fetchAdd(1, .monotonic);
        // Faz HH.3: bkz. `TestHandlerLog.handle`nin AYNI notu — `ctx`
        // ÇAĞIRAN iş parçacığının KENDİ `rt`si OLDUĞUNDAN (bkz. modül üstü
        // not) burada ARC tahsisi yapmak GÜVENLİDİR (aynı iş parçacığı).
        const body = http_client.dupeToNoxStr(ctx, "ok") orelse return null;
        defer str_mod.nox_str_release(ctx, body);
        return nox_http_response_new(ctx, 200, body, null);
    }
};

fn sharedFdServeEntry(args: *ServeArgs) void {
    serveImpl(args.rt, args.server, ThreadSafeCounter.handle, args.rt, args.ws_handler, args.max_connections, args.max_concurrent, args.max_body_bytes, args.read_timeout_ms, args.needs_headers, false, args.shared_budget);
}

// Faz DD.1 — `owns_fd`in KENDİSİNİ (bkz. `ServerHandle`in belge notu),
// zamanlama/yarışa BAĞIMLI OLMAYAN, DETERMİNİSTİK bir şekilde doğrular:
// `nox_http_server_from_fd` İLE SARILAN bir `ServerHandle` (`owns_fd =
// false`) üzerinde `nox_http_server_close` çağrıldıktan SONRA, ALTTAKİ
// paylaşılan fd HÂLÂ GEÇERLİ olmalıdır (`fcntl(fd, F_GETFD)` başarılı) —
// `nox_http_server_listen` İLE YARATILAN (`owns_fd = true`) bir handle
// İSE AKSİNE fd'yi GERÇEKTEN kapatmalıdır.
test "Faz DD.1: nox_http_server_close — owns_fd=false PAYLAŞILAN fd'yi KAPATMAZ, owns_fd=true KENDİ fd'sini kapatır" {
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    const shared_fd = bindAndListen(0, false) orelse return error.ListenFailed;
    defer _ = closeSocket(shared_fd);

    const wrapped = nox_http_server_from_fd(rt, fdToI64(shared_fd)) orelse return error.WrapFailed;
    nox_http_server_close(rt, wrapped);
    // `owns_fd = false`: `shared_fd` HÂLÂ geçerli bir dosya tanımlayıcısı
    // OLMALI.
    try std.testing.expect(socketIsOpen(shared_fd));

    const owned = nox_http_server_listen(rt, 0) orelse return error.ListenFailed;
    const owned_h: *ServerHandle = @ptrCast(@alignCast(owned));
    const owned_fd = owned_h.listen_fd;
    nox_http_server_close(rt, owned);
    // `owns_fd = true`: `owned_fd` GERÇEKTEN kapatılmış OLMALI.
    try std.testing.expect(!socketIsOpen(owned_fd));
}

test "Faz DD.1: PAYLAŞILAN bir listen_fd üzerinde İKİ BAĞIMSIZ iş parçacığı/ServerHandle GERÇEKTEN kendi bağlantısını kabul eder" {
    const fd = bindAndListen(0, false) orelse return error.ListenFailed;
    defer _ = closeSocket(fd);
    var port: u16 = undefined;
    if (builtin.os.tag == .windows) {
        var waddr: std.os.windows.ws2_32.sockaddr.in = undefined;
        var wlen: i32 = @sizeOf(std.os.windows.ws2_32.sockaddr.in);
        _ = io_mod.WinSock.getsockname(@intFromPtr(fd), &waddr, &wlen);
        port = std.mem.bigToNative(u16, waddr.port);
    } else {
        var addr: std.c.sockaddr.in = undefined;
        var len: std.c.socklen_t = @sizeOf(std.c.sockaddr.in);
        _ = std.c.getsockname(fd, @ptrCast(&addr), &len);
        port = std.mem.bigToNative(u16, addr.port);
    }

    var watchdog: FdWatchdog = .{};
    try watchdog.arm(fd, 15_000);
    defer watchdog.disarm();

    const rt1 = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt1);
    const rt2 = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt2);

    // `owns_fd = false` — HİÇBİRİ paylaşılan `fd`yi kapatmaz (bkz.
    // `nox_http_server_close`in belge notu); `defer`ler bu yüzden HER
    // ZAMAN güvenlidir, sıraları ÖNEMSİZDİR.
    const server1 = nox_http_server_from_fd(rt1, fdToI64(fd)) orelse return error.WrapFailed;
    defer nox_http_server_close(rt1, server1);
    const server2 = nox_http_server_from_fd(rt2, fdToI64(fd)) orelse return error.WrapFailed;
    defer nox_http_server_close(rt2, server2);

    ThreadSafeCounter.served.store(0, .monotonic);

    var args1: ServeArgs = .{ .rt = rt1, .server = server1, .max_connections = 1 };
    var args2: ServeArgs = .{ .rt = rt2, .server = server2, .max_connections = 1 };
    const server_thread1 = try std.Thread.spawn(.{}, sharedFdServeEntry, .{&args1});
    const server_thread2 = try std.Thread.spawn(.{}, sharedFdServeEntry, .{&args2});

    const client_thread1 = try std.Thread.spawn(.{}, struct {
        fn run(p: u16) void {
            const fd_c = testConnect(p) catch return;
            defer _ = closeSocket(fd_c);
            testSendGet(fd_c, "/a");
            testReadAll(fd_c);
        }
    }.run, .{port});
    const client_thread2 = try std.Thread.spawn(.{}, struct {
        fn run(p: u16) void {
            const fd_c = testConnect(p) catch return;
            defer _ = closeSocket(fd_c);
            testSendGet(fd_c, "/b");
            testReadAll(fd_c);
        }
    }.run, .{port});

    client_thread1.join();
    client_thread2.join();
    server_thread1.join();
    server_thread2.join();

    // İKİ bağlantı da GERÇEKTEN sunuldu — paylaşılan fd'nin İKİ bağımsız
    // kqueue/epoll örneği tarafından SORUNSUZ izlenebildiğinin KANITI.
    try std.testing.expectEqual(@as(u32, 2), ThreadSafeCounter.served.load(.monotonic));
}

test "Faz Q.5: govde boyutu siniri asilirsa 413 Payload Too Large doner, handler HIC CAGRILMAZ" {
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    const server = nox_http_server_listen(rt, 0) orelse return error.ListenFailed;
    defer nox_http_server_close(rt, server);
    const port: u16 = @intCast(nox_http_server_port(server));

    const h: *ServerHandle = @ptrCast(@alignCast(server));
    var watchdog: FdWatchdog = .{};
    try watchdog.arm(h.listen_fd, 15_000);
    defer watchdog.disarm();

    TestHandlerLog.log.clearRetainingCapacity();
    TestHandlerLog.rt_ptr = rt;

    var resp_buf: [256]u8 = undefined;
    var resp_len: usize = 0;

    const client_thread = try std.Thread.spawn(.{}, struct {
        fn run(p: u16, out: []u8, out_len: *usize) void {
            const fd = testConnect(p) catch return;
            defer _ = closeSocket(fd);
            // 27 bayt gövde — aşağıdaki KASITLI KÜÇÜK 16 baytlık test
            // sınırının (gerçek varsayılan 10 MiB'ı BEKLEMEDEN testin HIZLI/
            // deterministik olması İÇİN) ÜZERİNDE.
            testSendPost(fd, "/upload", "0123456789ABCDEF0123456789");
            out_len.* = testReadResponse(fd, out);
        }
    }.run, .{ port, &resp_buf, &resp_len });

    serveImpl(rt, server, TestHandlerLog.handle, null, null, 1, DEFAULT_MAX_CONCURRENT_CONNECTIONS, 16, READ_TIMEOUT_MS, true, false, null);
    client_thread.join();

    try std.testing.expectEqual(@as(usize, 0), TestHandlerLog.log.items.len);
    try std.testing.expect(std.mem.indexOf(u8, resp_buf[0..resp_len], "413") != null);
}

test "Faz Q.5: esizamanli baglanti siniri asilinca fazla baglanti 503 ile (handler CAGRILMADAN) reddedilir" {
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    bridge.nox_async_init(rt);
    defer bridge.nox_async_deinit(rt);

    const server = nox_http_server_listen(rt, 0) orelse return error.ListenFailed;
    defer nox_http_server_close(rt, server);
    const port: u16 = @intCast(nox_http_server_port(server));

    const h: *ServerHandle = @ptrCast(@alignCast(server));
    var watchdog: FdWatchdog = .{};
    try watchdog.arm(h.listen_fd, 15_000);
    defer watchdog.disarm();

    TestHandlerLog.log.clearRetainingCapacity();
    TestHandlerLog.rt_ptr = rt;

    // "slow" istemci: bağlanır, isteği "fast" istemci reddedilene (ya da güvenlik zaman aşımına) KADAR göndermez — bu sürede bağlantısı "aktif" sayılıp
    // `max_concurrent = 1` sınırını DOLDURUR. Eskiden sabit 150ms uyku vardı; yüklü bir CI koşucusunda sunucu "fast" bağlantıyı kabul etmeden bu süre
    // dolabiliyor, "slow" bitip sayacı boşaltıyor ve "fast" 503 yerine normal işleniyordu (macOS CI'da görülen aralıklı hata). Artık sıra belirleyici.
    var fast_done: std.atomic.Value(bool) = .init(false);
    const slow_thread = try std.Thread.spawn(.{}, struct {
        fn run(p: u16, done: *std.atomic.Value(bool)) void {
            const fd = testConnect(p) catch return;
            defer _ = closeSocket(fd);
            var waited: u32 = 0;
            while (!done.load(.acquire) and waited < 10_000) : (waited += 5) sleepMs(5);
            testSendGet(fd, "/slow");
            testReadAll(fd);
        }
    }.run, .{ port, &fast_done });

    // Sunucunun "slow" bağlantıyı kabul edip sayacı 1'e çıkarmasını beklemek
    // İÇİN kısa bir emniyet payı (kabul döngüsü mikrosaniyeler içinde tepki
    // verir — 30ms fazlasıyla yeterli).
    sleepMs(30);

    // "fast" istemci: `max_concurrent = 1` ZATEN DOLU olduğundan reddedilmesi
    // BEKLENİR — v2.0.125'ten beri istemci kapanıştan önce tek bir
    // `503 Service Unavailable` (Retry-After: 1) okur (eskiden sıfır bayt).
    var fast_rejected: bool = false;
    const fast_thread = try std.Thread.spawn(.{}, struct {
        fn run(p: u16, rejected: *bool, done: *std.atomic.Value(bool)) void {
            defer done.store(true, .release);
            const fd = testConnect(p) catch return;
            defer _ = closeSocket(fd);
            var buf: [64]u8 = undefined;
            const n = testRead(fd, &buf);
            rejected.* = n > 12 and std.mem.startsWith(u8, buf[0..@intCast(n)], "HTTP/1.1 503");
        }
    }.run, .{ port, &fast_rejected, &fast_done });

    var args: ServeArgs = .{ .rt = rt, .server = server, .max_connections = 2, .max_concurrent = 1 };
    const serve_task = bridge.nox_async_spawn(rt, testServeEntry, &args).?;
    try std.testing.expectEqual(@as(i32, 0), bridge.nox_async_run_to_completion(rt));
    _ = bridge.nox_async_await(rt, serve_task);
    bridge.nox_async_destroy_task(rt, serve_task);

    slow_thread.join();
    fast_thread.join();
    try std.testing.expect(fast_rejected);
    // Yalnızca "slow" GERÇEKTEN işlendi (handler ÇAĞRILDI) — "fast" daha
    // `receiveHead`e bile ULAŞAMADAN reddedildi.
    try std.testing.expectEqual(@as(usize, 1), TestHandlerLog.log.items.len);
    try std.testing.expectEqualStrings("slow tamamlandi", TestHandlerLog.log.items[0]);
}

// Faz HH.7 (bkz. nox-teknik-spesifikasyon.md §3.68): okuma zaman aşımı —
// GERÇEK (30 saniyelik) varsayılanı BEKLEMEDEN test edebilmek İçin
// `ServeArgs.read_timeout_ms` (bkz. onun belge notu, `max_body_bytes`
// testinin AYNI "küçük/hızlı değer" gerekçesi) KISA bir değere (100ms)
// ayarlanır.

test "Faz HH.7: baglanti HICBIR sey gondermezse okuma zaman asimiyla sessizce kapatilir, handler HIC CAGRILMAZ" {
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    bridge.nox_async_init(rt);
    defer bridge.nox_async_deinit(rt);

    const server = nox_http_server_listen(rt, 0) orelse return error.ListenFailed;
    defer nox_http_server_close(rt, server);
    const port: u16 = @intCast(nox_http_server_port(server));

    const h: *ServerHandle = @ptrCast(@alignCast(server));
    var watchdog: FdWatchdog = .{};
    try watchdog.arm(h.listen_fd, 15_000);
    defer watchdog.disarm();

    TestHandlerLog.log.clearRetainingCapacity();
    TestHandlerLog.rt_ptr = rt;

    // İstemci bağlanır, HİÇBİR ŞEY GÖNDERMEZ — sunucunun `receiveHead`i
    // (dolayısıyla `FiberReader.stream`i) EAGAIN alıp `suspendForIoOrTimeout`a
    // düşmesini ZORLAR (D.0'ın "sıra kanıtı" testleriyle AYNI teknik) —
    // KISA zaman aşımı (100ms) GERÇEKTEN ateşlemek ZORUNDADIR.
    var timed_out: bool = false;
    const client_thread = try std.Thread.spawn(.{}, struct {
        fn run(p: u16, out: *bool) void {
            const fd = testConnect(p) catch return;
            defer _ = closeSocket(fd);
            var buf: [16]u8 = undefined;
            const n = testRead(fd, &buf);
            out.* = (n <= 0);
        }
    }.run, .{ port, &timed_out });

    var args: ServeArgs = .{ .rt = rt, .server = server, .max_connections = 1, .read_timeout_ms = 100 };
    const serve_task = bridge.nox_async_spawn(rt, testServeEntry, &args).?;
    try std.testing.expectEqual(@as(i32, 0), bridge.nox_async_run_to_completion(rt));
    _ = bridge.nox_async_await(rt, serve_task);
    bridge.nox_async_destroy_task(rt, serve_task);

    client_thread.join();
    // Bağlantı HİÇBİR HTTP yanıtı ALMADAN (sıfır bayt okuyarak) kapanmalı
    // — reddetmenin KENDİSİ ek kaynak tüketmemeli (bkz. Q.5'in AYNI ilkesi).
    try std.testing.expect(timed_out);
    try std.testing.expectEqual(@as(usize, 0), TestHandlerLog.log.items.len);
}

test "Faz HH.7: zaman asimi ICINDE tamamlanan normal bir istek YANLIS-POZITIF olmadan islenir" {
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    bridge.nox_async_init(rt);
    defer bridge.nox_async_deinit(rt);

    const server = nox_http_server_listen(rt, 0) orelse return error.ListenFailed;
    defer nox_http_server_close(rt, server);
    const port: u16 = @intCast(nox_http_server_port(server));

    const h: *ServerHandle = @ptrCast(@alignCast(server));
    var watchdog: FdWatchdog = .{};
    try watchdog.arm(h.listen_fd, 15_000);
    defer watchdog.disarm();

    TestHandlerLog.log.clearRetainingCapacity();
    TestHandlerLog.rt_ptr = rt;

    // İstemci bağlanır, KISA bir gecikmeyle (zaman aşımının İÇİNDE, sınırın
    // %10'u kadar) isteği gönderir — bu, YANLIŞ-POZİTİF (normal, biraz
    // gecikmeli trafiğin de zaman aşımına UĞRAMASI) OLMADIĞININ kanıtı.
    // GERÇEK bir CI koşusuyla bulunan flake düzeltmesi: ÖNCEKİ 100ms/40ms
    // değerleri (60ms MARJ) YÜKLÜ bir CI runner'ında iş parçacığı
    // zamanlama gecikmesiyle (nanosleep SONRASI GERÇEK uyanma + testSendGet'in
    // KENDİ syscall gecikmesi) AŞILABİLİYORDU — MUTLAK marj `2000ms/200ms`ye
    // (1800ms) BÜYÜTÜLDÜ, ORANTI (%10) KORUNARAK — test HÂLÂ HIZLI (normalde
    // ~200ms'de biter), AMA CI zamanlama JİTTER'ına karşı ÇOK DAHA SAĞLAM.
    const client_thread = try std.Thread.spawn(.{}, struct {
        fn run(p: u16) void {
            const fd = testConnect(p) catch return;
            defer _ = closeSocket(fd);
            sleepMs(200);
            testSendGet(fd, "/normal");
            testReadAll(fd);
        }
    }.run, .{port});

    var args: ServeArgs = .{ .rt = rt, .server = server, .max_connections = 1, .read_timeout_ms = 2000 };
    const serve_task = bridge.nox_async_spawn(rt, testServeEntry, &args).?;
    try std.testing.expectEqual(@as(i32, 0), bridge.nox_async_run_to_completion(rt));
    _ = bridge.nox_async_await(rt, serve_task);
    bridge.nox_async_destroy_task(rt, serve_task);

    client_thread.join();
    try std.testing.expectEqual(@as(usize, 1), TestHandlerLog.log.items.len);
    try std.testing.expectEqualStrings("fast tamamlandi", TestHandlerLog.log.items[0]);
}

// Güvenlik bulgusu M-1 (bkz. güvenlik raporu, 20 Temmuz 2026) — DÜZELTİLDİ:
// `retainHeaders`/`nox_http_response_new` ÖNCEDEN CR/LF baytlarını HİÇ
// DENETLEMİYORDU. Bu testler `assert`e DEĞİL GERÇEK bir `if` kontrolüne
// dayandığından HER build modunda (`ReleaseFast` DAHİL) geçerlidir.
test "Güvenlik M-1: nox_http_response_new CR/LF İÇEREN bir başlık DEĞERİNDE null döner (500'e düşer)" {
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    const d = dict_mod.nox_dict_new(rt, 1) orelse return error.NewFailed;
    defer dict_mod.nox_dict_release(rt, d, 1, 1, 0);
    const key = str_mod.nox_str_from_bytes(rt, "X-Echo") orelse return error.ConcatFailed;
    const value = str_mod.nox_str_from_bytes(rt, "zararli\r\nSet-Cookie: pwned=1") orelse return error.ConcatFailed;
    dict_mod.nox_dict_set(rt, d, 1, 1, 0, @bitCast(@intFromPtr(key)), @bitCast(@intFromPtr(value)));

    const resp = nox_http_response_new(rt, 200, null, d);
    try std.testing.expect(resp == null);
}

test "Güvenlik M-1: nox_http_response_new normal (CR/LF'siz) başlıklarda HÂLÂ doğru çalışır (yanlış-pozitif YOK)" {
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    const d = dict_mod.nox_dict_new(rt, 1) orelse return error.NewFailed;
    defer dict_mod.nox_dict_release(rt, d, 1, 1, 0);
    const key = str_mod.nox_str_from_bytes(rt, "X-Normal") orelse return error.ConcatFailed;
    const value = str_mod.nox_str_from_bytes(rt, "deger1") orelse return error.ConcatFailed;
    dict_mod.nox_dict_set(rt, d, 1, 1, 0, @bitCast(@intFromPtr(key)), @bitCast(@intFromPtr(value)));

    const resp = nox_http_response_new(rt, 200, null, d) orelse return error.UnexpectedNull;
    const state: *asap.RuntimeState = @ptrCast(@alignCast(rt));
    defer destroyResponse(rt, state.allocator(), @ptrCast(@alignCast(resp)));
    const r: *ServerResponse = @ptrCast(@alignCast(resp));
    try std.testing.expectEqual(@as(usize, 1), r.headers.len);
    try std.testing.expectEqualStrings("X-Normal", r.headers[0].name);
    try std.testing.expectEqualStrings("deger1", r.headers[0].value);
}

// ---- Faz MN.12: bağlantı fiber'larının çapraz-worker ÇALINABİLİR olduğunun
// kanıtı — `tests/compat/http_serve_multicore_pool_golden_test.zig`nin
// ARTIK YANLIŞ olan "bağlantılar worker'lar arası ÇALINAMAZ" iddiasını
// DOĞRUDAN çürütür. `worker_pool.zig`nin KANITLANMIŞ "GERÇEK spawn/await...
// çapraz-worker çalma" deseni (`stolen_count > 0`, bkz. o dosyanın AYNI
// isimli testi) İZLENİR, AMA GERÇEK `serveImpl`/`connectionEntry` üretim
// yolu ÜZERİNDEN — sentetik bir `scheduler_mod.spawn` DEĞİL.

const StealProofCtx = struct {
    mutex: asap.SpinLock = .{},
    slots_seen: std.ArrayListUnmanaged(usize) = .empty,
    rt: ?*anyopaque = null,
};

fn stealProofHandle(handler_ctx: ?*anyopaque, req: ?*anyopaque) callconv(.c) ?*anyopaque {
    _ = req;
    const ctx: *StealProofCtx = @ptrCast(@alignCast(handler_ctx.?));
    // `asap.currentWorkerSlot()` — HANGİ worker'ın BU isteği GERÇEKTEN
    // işlediğini belirler; slot 0 DIŞINDA bir değer, bağlantı fiber'ının
    // KABUL EDEN worker'DAN (HER ZAMAN slot 0, aşağıdaki tek-soket
    // kurulumu SAYESİNDE) BAŞKA bir worker'a ÇALINDIĞININ doğrudan kanıtıdır.
    const slot = asap.currentWorkerSlot();
    ctx.mutex.lock();
    ctx.slots_seen.append(std.heap.page_allocator, slot) catch {};
    ctx.mutex.unlock();
    const body = http_client.dupeToNoxStr(ctx.rt, "ok") orelse return null;
    defer str_mod.nox_str_release(ctx.rt, body);
    return nox_http_response_new(ctx.rt, 200, body, null);
}

const StealProofServeArgs = struct {
    rt: ?*anyopaque,
    server: ?*anyopaque,
    max_connections: i64,
    ctx: *StealProofCtx,
};

fn stealProofServeEntry(arg: *anyopaque) callconv(.c) i64 {
    const args: *StealProofServeArgs = @ptrCast(@alignCast(arg));
    serveImpl(args.rt, args.server, stealProofHandle, args.ctx, null, args.max_connections, DEFAULT_MAX_CONCURRENT_CONNECTIONS, MAX_REQUEST_BODY_BYTES, READ_TIMEOUT_MS, true, false, null);
    return 0;
}

/// `runtime/async_rt/pool_bridge.zig`nin `poolWorkerMain`iyle AYNI desen
/// (o fonksiyon `pub` DEĞİL, BU YÜZDEN BURADA YİNELENİR) — KENDİLERİNE AİT
/// HİÇBİR İŞİ OLMAYAN, SADECE `run()` çağırıp ÇALINABİLİR hale gelen
/// kardeş worker'lar. `worker_pool.zig`nin `stealTestWorkerEntry`sindeki
/// AYNI "slot 0 ENTRY'yi spawn ETMEDEN ÖNCE run()a ULAŞMA" yarışını
/// ÖNLEMEK İçİn `ready` bayrağını bekler.
fn stealProofSiblingEntry(rt: *anyopaque, slot: usize, ready: *std.atomic.Value(bool)) void {
    _ = slot;
    bridge.nox_async_init(rt);
    while (!ready.load(.acquire)) std.Thread.yield() catch {};
    _ = bridge.nox_async_run_to_completion(rt);
    bridge.nox_async_deinit(rt);
}

fn stealProofClientRun(port: u16) void {
    const fd = testConnect(port) catch return;
    testSendGet(fd, "/x");
    testReadAll(fd);
    _ = closeSocket(fd);
}

test "serveImpl: GERÇEK çapraz-worker bağlantı çalma — SO_REUSEPORT dengesizliğinde idle worker'lar YARDIM EDEBİLİYOR (Faz MN.12)" {
    const testing = std.testing;
    const pool = try worker_pool_mod.WorkerPool.create(std.heap.page_allocator, 3);
    defer pool.destroy();

    var ready: std.atomic.Value(bool) = .init(false);
    try pool.spawnWorkers(*std.atomic.Value(bool), stealProofSiblingEntry, &ready);

    // Slot 0 (çağıran iş parçacığı, `WorkerPool.create` TARAFINDAN ZATEN
    // slot 0 OLARAK bağlandı) — TEK, `SO_REUSEPORT`SUZ soket: kernel
    // hash'ine BAĞIMLI OLMADAN "bir worker TÜM bağlantıları aldı" en-kötü
    // senaryosunu DETERMİNİSTİK olarak üretir (bkz. `nox_http_server_
    // listen`, port=0 → OS otomatik atar).
    bridge.nox_async_init(pool.rt);
    const server = nox_http_server_listen(pool.rt, 0) orelse return error.ListenFailed;
    defer nox_http_server_close(pool.rt, server);
    const port: u16 = @intCast(nox_http_server_port(server));

    const h: *ServerHandle = @ptrCast(@alignCast(server));
    var watchdog: FdWatchdog = .{};
    try watchdog.arm(h.listen_fd, 15_000);
    defer watchdog.disarm();

    var ctx = StealProofCtx{ .rt = pool.rt };
    const k = 24;
    var args = StealProofServeArgs{ .rt = pool.rt, .server = server, .max_connections = k, .ctx = &ctx };
    const entry_task = bridge.nox_async_spawn(pool.rt, stealProofServeEntry, &args) orelse return error.SpawnFailed;
    // `entry_task` spawn EDİLDİKTEN SONRA `ready`i AYARLA (`pool_live_
    // count` ARTIK >= 1 — kardeşlerin `poolWorkerMain`ın KENDİ belgelediği
    // "run()'a slot 0'DAN ÖNCE ULAŞMA" yarışı YAPISAL olarak KAPANIR).
    ready.store(true, .release);

    // K istemci iş parçacığı EŞZAMANLI bağlanıp GET gönderir — accept
    // backlog'unu doldurup ARDIŞIK non-blocking `accept()` çağrılarının
    // ARADA yield ETMEDEN BİRDEN FAZLA bağlantıyı deque'e İTMESİNİ sağlar,
    // kardeşlerin ÇALABİLECEĞİ bir pencere açar.
    var threads: [k]std.Thread = undefined;
    var i: usize = 0;
    while (i < k) : (i += 1) {
        threads[i] = try std.Thread.spawn(.{}, stealProofClientRun, .{port});
    }
    for (threads) |t| t.join();

    const rc = bridge.nox_async_run_to_completion(pool.rt);
    try testing.expectEqual(@as(i32, 0), rc);
    bridge.nox_async_destroy_task(pool.rt, entry_task);
    bridge.nox_async_deinit(pool.rt);

    pool.joinAll();

    try testing.expectEqual(@as(usize, k), ctx.slots_seen.items.len);
    var stolen: usize = 0;
    for (ctx.slots_seen.items) |s| {
        if (s != 0) stolen += 1;
    }
    // Kanıt: EN AZ bir bağlantı, KABUL EDEN worker (slot 0) DIŞINDA bir
    // worker TARAFINDAN işlendi — ÖNCEDEN (Faz MN.11'e kadar) bu SIFIR
    // olmak ZORUNDAYDI (`s.markReady(fiber)` koşulsuz KENDİ `ready`
    // listesine EKLERDİ, hiçbir kardeş bunu GÖREMEZDİ).
    try testing.expect(stolen > 0);
}

test "v1.142.10: IPv6 dual-stack dinleyici — ::1 peer'i [::1]:port, 127.0.0.1 peer'i eski a.b.c.d:port biçiminde raporlanır" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    const lfd = bindAndListenV6(0, false, false) orelse return error.SkipZigTest;
    defer _ = closeSocket(lfd);
    var laddr: std.c.sockaddr.in6 = undefined;
    var llen: std.c.socklen_t = @sizeOf(std.c.sockaddr.in6);
    try std.testing.expect(std.c.getsockname(lfd, @ptrCast(&laddr), &llen) == 0);
    const port = laddr.port; // ağ sırasında, doğrudan connect'e verilir

    // IPv6 istemci (::1) — makinede IPv6 loopback yoksa test atlanır.
    const c6 = std.c.socket(std.c.AF.INET6, std.c.SOCK.STREAM, 0);
    try std.testing.expect(c6 >= 0);
    defer _ = closeSocket(c6);
    var a6: std.c.sockaddr.in6 = .{ .port = port, .flowinfo = 0, .addr = [_]u8{0} ** 15 ++ [_]u8{1}, .scope_id = 0 };
    if (std.c.connect(c6, @ptrCast(&a6), @sizeOf(std.c.sockaddr.in6)) != 0) return error.SkipZigTest;
    const r6 = try blockingAccept(lfd);
    defer _ = closeSocket(r6.fd);
    var expect6: [32]u8 = undefined;
    var cl6: std.c.sockaddr.in6 = undefined;
    var cl6len: std.c.socklen_t = @sizeOf(std.c.sockaddr.in6);
    try std.testing.expect(std.c.getsockname(c6, @ptrCast(&cl6), &cl6len) == 0);
    const want6 = try std.fmt.bufPrint(&expect6, "[::1]:{d}", .{std.mem.bigToNative(u16, cl6.port)});
    try std.testing.expectEqualStrings(want6, r6.peer_addr.slice());

    // IPv4 istemci (127.0.0.1) dual-stack dinleyiciye bağlanır; peer IPv4 biçiminde.
    const c4 = std.c.socket(std.c.AF.INET, std.c.SOCK.STREAM, 0);
    try std.testing.expect(c4 >= 0);
    defer _ = closeSocket(c4);
    var a4: std.c.sockaddr.in = .{ .port = port, .addr = std.mem.nativeToBig(u32, 0x7f000001) };
    try std.testing.expect(std.c.connect(c4, @ptrCast(&a4), @sizeOf(std.c.sockaddr.in)) == 0);
    const r4 = try blockingAccept(lfd);
    defer _ = closeSocket(r4.fd);
    var expect4: [32]u8 = undefined;
    var cl4: std.c.sockaddr.in = undefined;
    var cl4len: std.c.socklen_t = @sizeOf(std.c.sockaddr.in);
    try std.testing.expect(std.c.getsockname(c4, @ptrCast(&cl4), &cl4len) == 0);
    const want4 = try std.fmt.bufPrint(&expect4, "127.0.0.1:{d}", .{std.mem.bigToNative(u16, cl4.port)});
    try std.testing.expectEqualStrings(want4, r4.peer_addr.slice());
}

test "v1.142.10: v6_only=true dinleyici IPv4 istemciyi KABUL ETMEZ" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    const lfd = bindAndListenV6(0, true, false) orelse return error.SkipZigTest;
    defer _ = closeSocket(lfd);
    var laddr: std.c.sockaddr.in6 = undefined;
    var llen: std.c.socklen_t = @sizeOf(std.c.sockaddr.in6);
    try std.testing.expect(std.c.getsockname(lfd, @ptrCast(&laddr), &llen) == 0);
    const c4 = std.c.socket(std.c.AF.INET, std.c.SOCK.STREAM, 0);
    try std.testing.expect(c4 >= 0);
    defer _ = closeSocket(c4);
    var a4: std.c.sockaddr.in = .{ .port = laddr.port, .addr = std.mem.nativeToBig(u32, 0x7f000001) };
    try std.testing.expect(std.c.connect(c4, @ptrCast(&a4), @sizeOf(std.c.sockaddr.in)) != 0);
}

test "serve_multicore dinleyicisi: Darwin/Windows'ta tüm worker'lar TEK paylaşılan dinleme soketini kullanır, Linux'ta her worker kendi SO_REUSEPORT soketini açar" {
    // macOS'ta `SO_REUSEPORT` yük dağıtmadığından worker başına soket, tüm bağlantıları tek worker'a yığıyordu (2.2 limitasyon turu, worker ölçek raporu).
    const rt1 = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt1);
    const rt2 = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt2);
    // boş bir port: 0'a bağlanıp çekirdeğin seçtiğini oku
    const probe = bindAndListen(0, false) orelse return error.SkipZigTest;
    var addr: std.c.sockaddr.in = undefined;
    var alen: std.c.socklen_t = @sizeOf(std.c.sockaddr.in);
    if (std.c.getsockname(probe, @ptrCast(&addr), &alen) != 0) {
        _ = closeSocket(probe);
        return error.SkipZigTest;
    }
    const port: i64 = std.mem.bigToNative(u16, addr.port);
    _ = closeSocket(probe);

    const h1: *ServerHandle = @ptrCast(@alignCast(nox_http_server_listen_multicore_worker(rt1, port) orelse return error.SkipZigTest));
    const h2: *ServerHandle = @ptrCast(@alignCast(nox_http_server_listen_multicore_worker(rt2, port) orelse return error.SkipZigTest));
    defer {
        if (builtin.os.tag == .windows or builtin.os.tag.isDarwin()) {
            _ = closeSocket(h1.listen_fd); // paylaşılan soketi (önbellekteki tek fd) test kapatır
            nox_http_server_close(rt1, h1);
            nox_http_server_close(rt2, h2);
        } else {
            nox_http_server_close(rt1, h1);
            nox_http_server_close(rt2, h2);
        }
    }
    // Beklenti sabit koda DEĞİL platforma bağlıdır: `shared_listen_platform` yanlışlıkla daraltılırsa bu test kırılır.
    if (builtin.os.tag == .windows or builtin.os.tag.isDarwin()) {
        try std.testing.expectEqual(h1.listen_fd, h2.listen_fd);
    } else {
        try std.testing.expect(h1.listen_fd != h2.listen_fd);
    }
}

test "configure(bind_address): dinleyici yalnızca seçilen IPv4 adresine bağlanır; geçersiz adres ayarı değiştirmez; boş adres tüm arayüzlere döner" {
    if (builtin.os.tag == .windows or builtin.os.tag == .wasi or builtin.cpu.arch.isWasm()) return error.SkipZigTest;
    const str = @import("../str.zig");
    const asap_mod = @import("../alloc/asap.zig");
    const rt = asap_mod.nox_runtime_init() orelse return error.InitFailed;
    defer asap_mod.nox_runtime_deinit(rt);
    defer g_serve_config.bind_family.store(0, .monotonic);

    const loop = str.nox_str_from_bytes(rt, "127.0.0.1") orelse return error.Failed;
    defer str.nox_str_release(rt, loop);
    const junk = str.nox_str_from_bytes(rt, "not-an-ip") orelse return error.Failed;
    defer str.nox_str_release(rt, junk);
    const empty = str.nox_str_from_bytes(rt, "") orelse return error.Failed;
    defer str.nox_str_release(rt, empty);

    try std.testing.expectEqual(@as(i64, 1), nox_http_config_set_bind_raw(loop));
    try std.testing.expectEqual(@as(i64, 0), nox_http_config_set_bind_raw(junk));
    try std.testing.expectEqual(@as(u8, 4), g_serve_config.bind_family.load(.monotonic)); // geçersiz adres önceki ayarı bozmadı

    const fd = bindAndListen(0, false) orelse return error.BindFailed;
    defer _ = closeSocket(fd);
    var sa: std.c.sockaddr.in = undefined;
    var len: std.c.socklen_t = @sizeOf(std.c.sockaddr.in);
    try std.testing.expectEqual(@as(c_int, 0), std.c.getsockname(fd, @ptrCast(&sa), &len));
    try std.testing.expectEqual(@as(u32, @bitCast([4]u8{ 127, 0, 0, 1 })), sa.addr);

    // Bir IPv4 adresi seçiliyken IPv6 dinleyici istemek çelişkidir: tüm arayüzlere açılmak yerine başarısız olur.
    try std.testing.expect(bindAndListenV6(0, false, false) == null);

    try std.testing.expectEqual(@as(i64, 1), nox_http_config_set_bind_raw(empty));
    const fd_any = bindAndListen(0, false) orelse return error.BindFailed;
    defer _ = closeSocket(fd_any);
    var sa2: std.c.sockaddr.in = undefined;
    var len2: std.c.socklen_t = @sizeOf(std.c.sockaddr.in);
    try std.testing.expectEqual(@as(c_int, 0), std.c.getsockname(fd_any, @ptrCast(&sa2), &len2));
    try std.testing.expectEqual(@as(u32, 0), sa2.addr);
}

test "v2.8.2: tek dinleyici (listen/serve) configure(ip_family) ayarına uyar" {
    if (comptime builtin.os.tag == .windows or builtin.cpu.arch.isWasm()) return error.SkipZigTest;
    const prev = g_serve_config.ip_family.load(.monotonic);
    defer g_serve_config.ip_family.store(prev, .monotonic);
    g_serve_config.ip_family.store(2, .monotonic);
    const fd6 = nox_http_listen_fd(null, 0);
    if (fd6 < 0) return error.SkipZigTest; // IPv6 olmayan ortam
    defer closeSocket(i64ToFd(fd6));
    var ss: std.c.sockaddr.storage = undefined;
    var len: std.c.socklen_t = @sizeOf(std.c.sockaddr.storage);
    try std.testing.expectEqual(@as(c_int, 0), std.c.getsockname(i64ToFd(fd6), @ptrCast(&ss), &len));
    try std.testing.expectEqual(@as(std.c.sa_family_t, std.c.AF.INET6), ss.family);
    g_serve_config.ip_family.store(0, .monotonic);
    const fd4 = nox_http_listen_fd(null, 0);
    try std.testing.expect(fd4 >= 0);
    defer closeSocket(i64ToFd(fd4));
    len = @sizeOf(std.c.sockaddr.storage);
    try std.testing.expectEqual(@as(c_int, 0), std.c.getsockname(i64ToFd(fd4), @ptrCast(&ss), &len));
    try std.testing.expectEqual(@as(std.c.sa_family_t, std.c.AF.INET), ss.family);
}
