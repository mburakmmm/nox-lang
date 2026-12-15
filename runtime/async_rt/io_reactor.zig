//! Kqueue/epoll tabanlı async G/Ç reaktörü (bkz. nox-teknik-spesifikasyon.md
//! §3.29, "D.0 — Async I/O Reaktörü"). `scheduler.zig`nin (Faz 21, `Task`/
//! `Channel` için TAMAMLANDI) M:1 kooperatif zamanlayıcısı ŞU ANA KADAR
//! yalnızca Task/Channel senkronizasyon noktalarında (`suspendCurrent`/
//! `markReady`) geçiş yapıyordu — GERÇEK G/Ç hazır-olma bildirimi YOKTU. Bu
//! dosya, bir fiber bir soket okunabilir/yazılabilir OLANA kadar askıya
//! alındığında, OS iş parçacığının GERÇEKTEN başka bir hazır fiber'a
//! devredilebilmesini sağlayan alt katmandır (bkz. `Scheduler.suspendForIo`/
//! `waiting_on_io`).
//!
//! **Kapsam (Faz LL.2, bkz. nox-teknik-spesifikasyon.md §3.71):** macOS
//! (kqueue), Linux (epoll) VE Windows (`WSAPoll`). Diğer POSIX benzeri
//! sistemler (BSD türevleri vb.) HÂLÂ bu fazın DIŞINDA. Windows'un
//! reaktörü GERÇEK IOCP DEĞİL, `WSAPoll` tabanlıdır (bkz. `WindowsReactor`in
//! KENDİ belge notu, "Bilinçli tasarım kararı") — kqueue/epoll'un HAZIR-
//! OLMA-bildirimi modeliyle AYNI sözleşmeyi sağlar, IOCP'nin tamamlama-
//! tabanlı modeli İSE `http_server.zig`/`http_client.zig`nin TÜM G/Ç
//! çağrılarının YENİDEN yazılmasını GEREKTİRİRDİ.
//!
//! **Faz R.1 mimari notu:** kqueue/epoll/WSAPoll YOLLARI, AYNI genel
//! `IoReactor` ADI altında, `comptime` ile SEÇİLEN AYRI struct'lardır
//! (`KqueueReactor`/`EpollReactor`/`WindowsReactor`) — HEPSİ AYNI `init`/
//! `deinit`/`register`/`poll` ARAYÜZÜNÜ sağlar, bu yüzden `scheduler.zig`/
//! `io.zig` HİÇBİR platform dallanması İÇERMEZ (`IoReactor` TEK bir somut
//! tip gibi KULLANILIR). HER bir reaktör struct'ı `if (builtin.os.tag ==
//! ...) struct {...} else struct {}` deseniyle SARILIR — bu, YANLIŞ
//! platformda derlenirken OS'e özgü tiplerin (`posix.Kevent`, `std.os.
//! linux.epoll_event`, Winsock `SOCKET`) HİÇ semantik analiz EDİLMEMESİNİ
//! garanti eder (Zig'in struct alan/imza analizinin fonksiyon
//! gövdelerinin AKSİNE "istekli/eager" olabilmesi nedeniyle KRİTİK bir
//! önlem).
//!
//! **`EV_ONESHOT`/`EPOLLONESHOT` kullanımı (kritik):** her `register` çağrısı
//! bir olayı YALNIZCA BİR KEZ bildirecek şekilde kaydeder. **Kqueue'da**
//! ateşlendikten SONRA kayıt KENDİLİĞİNDEN kaldırılır — `register`in
//! SONRAKİ çağrısı HER ZAMAN taze bir `EV_ADD`dir. **Epoll'da İSE
//! `EPOLLONESHOT` fd'yi interest LİSTESİNDEN SİLMEZ, yalnızca YENİDEN
//! `EPOLL_CTL_MOD` İLE "silahlandırılana" KADAR o fd İÇİN olay ÜRETMEYİ
//! DURDURUR** — bu yüzden `EpollReactor.register`, ÖNCE `EPOLL_CTL_ADD`
//! DENER, fd ZATEN kayıtlıysa (`EEXIST`) `EPOLL_CTL_MOD`a DÜŞER (nginx/
//! libevent gibi olgun epoll kullanıcılarının KENDİ "yeniden silahlandırma"
//! deseniyle AYNI) — fd `close()` EDİLDİĞİNDE çekirdek onu TÜM epoll
//! kümelerinden OTOMATİK kaldırır, bu yüzden bir fd numarası YENİDEN
//! KULLANILDIĞINDA (ör. `accept()`in döndürdüğü YENİ bir bağlantı) `EEXIST`
//! YANLIŞLIKLA tetiklenmez.
//!
//! Bu dosyadaki API'ler (`init`/`register`/`poll`) Nox diline/checker'a/
//! codegen'e HİÇBİR değişiklik GETİRMEZ — saf runtime altyapısıdır (`export
//! fn` DEĞİL, yalnızca Zig-seviyesi `pub fn`).
//!
//! **Faz HH.7 (bkz. nox-teknik-spesifikasyon.md §3.68) — zaman aşımlı
//! bekleyiş:** `registerWithTimeout`, bir fd'nin `filter` yönünde hazır
//! OLMASINI **VE** `timeout_ms` süresinin GEÇMESİNİ AYNI ANDA bekler,
//! HANGİSİ ÖNCE olursa `waiter`ı BİR KEZ uyandırır — okuma zaman aşımı/
//! slowloris korumasının (bkz. `http_server.zig`nin `FiberReader.stream`i)
//! temel taşı. Bu, `register`in TEK-olay bekleyişinden (bkz. yukarıdaki
//! not) YAPISAL olarak FARKLIDIR: İKİ AYRI olay KAYNAĞI (fd hazır-olma VE
//! zamanlayıcı) AYNI `WaitCtx`e YAZAR, `poll` HANGİSİNİN ateşlediğini
//! (kqueue: `ev.filter`, epoll: `data.u64`nün ETİKETLİ düşük biti — bkz.
//! `packCtx`/`unpackCtx`, epoll_event'in kqueue'nun AKSİNE "hangi filtre"
//! bilgisini TAŞIMAMASI YÜZÜNDEN gereken bir işaretçi-etiketleme hilesi)
//! ayırt edip DİĞER (ateşlemeyen) kaydı İPTAL EDER — aksi halde fiber
//! SONRADAN BAŞKA bir şey İçin AYNI fd'yi kullanırken bir SALLANAN
//! (artık geçersiz bir `WaitCtx`e işaret eden) olay GERİ gelebilirdi
//! (kullanım-sonrası-serbest-bırakma riski). `resolved` bayrağı, AYNI
//! `poll()` TURUNDA HER İKİ kaynağın da ateşlediği (nadir ama OLASI) yarış
//! durumunda `waiter`ın İKİ KEZ hazır kuyruğa EKLENMESİNİ önler.

const std = @import("std");
const builtin = @import("builtin");
const posix = std.posix;
const Fiber = @import("fiber.zig").Fiber;
/// Faz F.0.3: `unexpectedErrnoSafe`nin tanı mesajının enjekte edilebilir
/// olması İçİn. Named-module olarak import edilir — `io.zig`nin AYNI
/// belge notundaki gerekçe (`scheduler_test_mod` ÜZERİNDEN, transitif
/// olarak, KENDİ BAŞINA bir standalone modül OLARAK da derleniyor).
const diag_sink = @import("diag_sink");

comptime {
    if (builtin.os.tag != .macos and builtin.os.tag != .ios and builtin.os.tag != .linux and
        builtin.os.tag != .windows and builtin.os.tag != .freestanding and builtin.os.tag != .other and builtin.os.tag != .wasi)
    {
        @compileError("io_reactor.zig is currently implemented only for macOS (kqueue), Linux (epoll), Windows (WSAPoll) and freestanding/other (the NullReactor stub, see Phase F.0.7) (see the module header note)");
    }
}

/// Faz F.0.3 (bkz. plan dosyası "Panik/tanı çıktısı enjeksiyonu"): `io.zig`nin
/// `fiberSafeUnexpectedErrno`sıyla AYNI "stack-trace dökümünü ATLA" ilkesi
/// — AMA `rt` BURADA YAPISAL olarak MEVCUT DEĞİL (`IoReactor.init()`/
/// `sysKqueue()`/`sysKevent()` SIFIR argüman alır), bu YÜZDEN `null`
/// geçirilir. Bu dosya fiber-yığınında ÇALIŞMAZ (`io.zig`nin belge notunun
/// AÇIKÇA belirttiği ayrım) — `dumpCurrentStackTrace()` YOKLUĞU BURADA
/// güvenlik İçİn DEĞİL, SADECE freestanding-uyumluluğu İçİndir.
fn unexpectedErrnoSafe(e: posix.E) error{Unexpected} {
    diag_sink.report(null, "unexpected errno (in reactor context): {d}\n", .{@intFromEnum(e)});
    return error.Unexpected;
}

pub const Filter = enum { read, write };

/// Faz HH.7: `registerWithTimeout` İLE oluşturulan bir bekleyişin SONUCU.
pub const WaitResult = enum { ready, timed_out };

/// Faz HH.7: `register`/`registerWithTimeout`in ORTAK "olay taşıyıcısı" —
/// ÖNCEDEN (HH.7'den ÖNCE) `udata`/`data.ptr` DOĞRUDAN `*Fiber` taşıyordu;
/// ARTIK HER ZAMAN bir `*WaitCtx` taşır (`register`in BASİT — zaman
/// aşımsız — çağrıları İçin `has_timeout = false`, DİĞER alanlar
/// KULLANILMAZ) — `poll`ün TEK, TUTARLI bir yorumlama YAPMASI İçin GEREKLİ
/// (bkz. modül üstü not).
pub const WaitCtx = struct {
    fiber: *Fiber,
    result: WaitResult = .ready,
    /// `poll()`ün AYNI turda İKİ kaynağın (fd + zamanlayıcı) BİRLİKTE
    /// ateşlemesi durumunda `waiter`ı İKİ KEZ hazır kuyruğa EKLEMESİNİ
    /// önler.
    resolved: bool = false,
    has_timeout: bool = false,
    // Not: `undefined` — `posix.fd_t` Windows'ta bir İŞARETÇİ (`HANDLE`)
    // olduğundan (macOS/Linux'ta bir `c_int`in AKSİNE), TÜM platformlarda
    // TİP-UYUMLU tek sabit değer `-1` DEĞİL, `undefined`dir — bu alan HER
    // ZAMAN `register`/`registerWithTimeout` TARAFINDAN OKUNMADAN ÖNCE
    // AÇIKÇA atanır, bu yüzden başlangıç değeri hiçbir zaman GERÇEKTEN
    // okunmaz (bkz. Faz LL.2, nox-teknik-spesifikasyon.md §3.71).
    target_fd: posix.fd_t = undefined,
    target_filter: Filter = .read,
    /// Yalnızca epoll: `registerWithTimeout`in yarattığı `timerfd`— HANGİ
    /// taraf ateşlerse ateşlesin `poll()` TARAFINDAN TAM OLARAK BİR KEZ
    /// `close()`lanır (aksi halde fd SIZARDI).
    timer_fd: posix.fd_t = undefined,
    /// Faz LL.2 (bkz. nox-teknik-spesifikasyon.md §3.71): yalnızca Windows —
    /// kqueue'nun `EVFILT_TIMER`ı/epoll'un `timerfd`si GİBİ çekirdek-seviyeli
    /// bir "bu fd + zamanlayıcıyı BİRLİKTE bekle" ilkeli Windows'ta YOK
    /// (`WSAPoll`, TEK bir çağrıda TÜM bekleyen fd'ler İçin TEK bir ORTAK
    /// zaman aşımı alır — HER bekleyişin KENDİ zamanlayıcısı YOK). Bu YÜZDEN
    /// `WindowsReactor`, HER bekleyişin MUTLAK bitiş zamanını (monotonik
    /// milisaniye, `QueryPerformanceCounter` tabanlı) burada SAKLAR, `poll()`
    /// HER turda TÜM bekleyen `WaitCtx`lerin `deadline_ms`si ARASINDAKİ
    /// EN YAKINI `WSAPoll`a TEK bir zaman aşımı olarak geçirir.
    deadline_ms: i64 = 0,
};

/// **Kqueue (macOS).** Yalnızca `builtin.os.tag == .macos` İKEN GERÇEK
/// gövdesiyle derlenir — Linux'ta bu `struct {}`e (boş, hiçbir OS-özgü tip
/// REFERANSI OLMAYAN) indirgenir, bkz. modül üstü not.
const KqueueReactor = if (builtin.os.tag == .macos or builtin.os.tag == .ios) struct {
    kq: posix.fd_t,

    /// Zig'in std'sinde `kqueue()`/`kevent()` İÇİN yüksek seviye (hata
    /// kümesi döndüren) bir sarmalayıcı YOK — burada `std.Io.Kqueue`nun
    /// (Zig'in KENDİ `std.Io.Threaded` arka ucu) KULLANDIĞI AYNI ham
    /// `posix.system.*` + `posix.errno` deseni elle uygulanır.
    fn sysKqueue() !posix.fd_t {
        const rc = posix.system.kqueue();
        return switch (posix.errno(rc)) {
            .SUCCESS => @intCast(rc),
            .MFILE => error.ProcessFdQuotaExceeded,
            .NFILE => error.SystemFdQuotaExceeded,
            else => |err| unexpectedErrnoSafe(err),
        };
    }

    fn sysKevent(
        kq: posix.fd_t,
        changelist: []const posix.Kevent,
        eventlist: []posix.Kevent,
        timeout: ?*const posix.timespec,
    ) !usize {
        while (true) {
            const rc = posix.system.kevent(
                kq,
                changelist.ptr,
                std.math.cast(c_int, changelist.len) orelse return error.Overflow,
                eventlist.ptr,
                std.math.cast(c_int, eventlist.len) orelse return error.Overflow,
                timeout,
            );
            return switch (posix.errno(rc)) {
                .SUCCESS => @intCast(rc),
                .INTR => continue,
                .ACCES => error.AccessDenied,
                .NOMEM => error.SystemResources,
                // Faz [YENİ] (bkz. plan dosyası "SO_REUSEPORT flake'inin
                // araştırılması"): `cancel()`nin KENDİ belge notu ZATEN
                // ENOENT'i ("kayıt zaten ateşleyip KENDİLİĞİNDEN kalkmış
                // OLABİLİR") GÜVENLE/SESSİZCE yok saydığını İDDİA EDİYORDU
                // — AMA bu switch `unexpectedErrnoSafe`e DÜŞTÜĞÜNDEN, PRINT
                // (diag_sink.report) `cancel()`nin KENDİ `catch {}`INDEN
                // ÖNCE, KOŞULSUZ gerçekleşiyordu (hata SESSİZCE yutulsa
                // BİLE stderr'e ZATEN YAZILMIŞ oluyordu). GERÇEK CI'de
                // KANITLANDI (`http_serve_multicore_pool_golden_test.zig`,
                // SharedServeBudget yolu): `poll()`nin `cancel()` çağrısı,
                // registerWithTimeout'un EŞLEŞTİRİLMİŞ fd+zamanlayıcı
                // EV_ONESHOT çiftinden BİRİ (zamanlayıcı) kernel TARAFINDAN
                // ZATEN KENDİLİĞİNDEN kaldırıldıktan SONRA EV_DELETE
                // denediğinde ENOENT alıyor — TAM OLARAK `cancel()`nin
                // ÖNGÖRDÜĞÜ, BENİGN bir yarış (süreç ÇÖKMEDİ, HER İKİ
                // istemci de DOĞRU sunuldu — SADECE gereksiz bir tanı
                // PRINT'i vardı). BURADA `unexpectedErrnoSafe`e (VE onun
                // PRINT'ine) DÜŞMEDEN AYRI bir hata döndürülür — `register`/
                // `registerWithTimeout`nin KENDİ panik-üzerinde-BAŞARISIZLIK
                // semantiği (`Scheduler.suspendForIo*`nin `catch @panic`ı)
                // DEĞİŞMEZ, SADECE gürültülü/YANLIŞ bir PRINT ORTADAN KALKAR.
                .NOENT => error.StaleKqueueEvent,
                else => |err| unexpectedErrnoSafe(err),
            };
        }
    }

    pub fn init() !@This() {
        return .{ .kq = try sysKqueue() };
    }

    pub fn deinit(self: *@This()) void {
        _ = std.c.close(self.kq);
    }

    fn keventFilter(filter: Filter) i16 {
        return switch (filter) {
            .read => std.c.EVFILT.READ,
            .write => std.c.EVFILT.WRITE,
        };
    }

    /// `fd` `filter` yönünde (okunabilir/yazılabilir) hazır olduğunda
    /// `ctx.fiber`ı BİR KEZ bildirir (bkz. modül üstü not, `EV_ONESHOT`) —
    /// `poll` bu olayı görünce `ctx.fiber`ı hazır kuyruğa GERİ koyar.
    pub fn register(self: *@This(), fd: posix.fd_t, filter: Filter, ctx: *WaitCtx) !void {
        var changes = [_]posix.Kevent{.{
            .ident = @intCast(fd),
            .filter = keventFilter(filter),
            .flags = std.c.EV.ADD | std.c.EV.ONESHOT,
            .fflags = 0,
            .data = 0,
            .udata = @intFromPtr(ctx),
        }};
        _ = try sysKevent(self.kq, &changes, &.{}, null);
    }

    /// Faz HH.7: `fd` `filter` yönünde hazır OLANA KADAR **VEYA**
    /// `timeout_ms` GEÇENE KADAR (HANGİSİ ÖNCE olursa) bekler — bkz. modül
    /// üstü not. TEK bir `kevent()` çağrısında İKİ değişiklik (fd + zamanlayıcı)
    /// birlikte gönderilir.
    pub fn registerWithTimeout(self: *@This(), fd: posix.fd_t, filter: Filter, timeout_ms: u32, ctx: *WaitCtx) !void {
        ctx.has_timeout = true;
        ctx.target_fd = fd;
        ctx.target_filter = filter;
        var changes = [_]posix.Kevent{
            .{
                .ident = @intCast(fd),
                .filter = keventFilter(filter),
                .flags = std.c.EV.ADD | std.c.EV.ONESHOT,
                .fflags = 0,
                .data = 0,
                .udata = @intFromPtr(ctx),
            },
            .{
                // Darwin'de EVFILT_TIMER'ın VARSAYILAN birimi (özel bir
                // NOTE_SECONDS/NOTE_NSECONDS bayrağı OLMADIĞINDA) milisaniyedir.
                .ident = @intCast(fd),
                .filter = std.c.EVFILT.TIMER,
                .flags = std.c.EV.ADD | std.c.EV.ONESHOT,
                .fflags = 0,
                .data = timeout_ms,
                .udata = @intFromPtr(ctx),
            },
        };
        _ = try sysKevent(self.kq, &changes, &.{}, null);
    }

    /// `ident`teki BEKLEYEN (henüz ateşlememiş) `filter` kaydını iptal eder
    /// — `ENOENT` (kayıt zaten ateşleyip KENDİLİĞİNDEN kalkmış OLABİLİR,
    /// bkz. `EV_ONESHOT`) SESSİZCE yok sayılır.
    fn cancel(self: *@This(), ident: posix.fd_t, filter: i16) void {
        var del = [_]posix.Kevent{.{
            .ident = @intCast(ident),
            .filter = filter,
            .flags = std.c.EV.DELETE,
            .fflags = 0,
            .data = 0,
            .udata = 0,
        }};
        _ = sysKevent(self.kq, &del, &.{}, null) catch {};
    }

    /// En az bir olay hazır olana kadar BLOKE OLUR (`timeout == null`) —
    /// `scheduler.run()` yalnızca YAPACAK BAŞKA İŞİ (hazır fiber) KALMADIĞINDA
    /// çağırır, bu yüzden bloklamak GÜVENLİDİR. HER olayın `udata`sındaki
    /// `WaitCtx`i (bkz. onun belge notu) çözüp `scheduler.markReady(...)`
    /// ile hazır kuyruğa ekler — `scheduler` parametresi `anytype`dır (Zig
    /// dosyaları arası ÇAPRAZ bağımlılığı `Scheduler`in TAM tipine değil,
    /// yalnızca `markReady(*Fiber) void` imzasına indirger).
    pub fn poll(self: *@This(), scheduler: anytype) !usize {
        return self.pollWith(scheduler, true);
    }

    /// v2.9.19 (FD3.3): engellemeden yoklar (hazır olay yoksa hemen 0); `nox.tasks.poll_ready_until` için.
    pub fn pollNow(self: *@This(), scheduler: anytype) !usize {
        return self.pollWith(scheduler, false);
    }

    fn pollWith(self: *@This(), scheduler: anytype, block: bool) !usize {
        var events: [64]posix.Kevent = undefined;
        const zero: posix.timespec = .{ .sec = 0, .nsec = 0 };
        const n = try sysKevent(self.kq, &.{}, &events, if (block) null else &zero);
        for (events[0..n]) |ev| {
            const ctx: *WaitCtx = @ptrFromInt(ev.udata);
            if (ctx.resolved) continue;
            ctx.resolved = true;
            if (ev.filter == std.c.EVFILT.TIMER) {
                ctx.result = .timed_out;
                if (ctx.has_timeout) self.cancel(ctx.target_fd, keventFilter(ctx.target_filter));
            } else {
                ctx.result = .ready;
                if (ctx.has_timeout) self.cancel(ctx.target_fd, std.c.EVFILT.TIMER);
            }
            scheduler.markReady(ctx.fiber);
        }
        return n;
    }
} else struct {};

/// **Epoll (Linux, Faz R.1).** Yalnızca `builtin.os.tag == .linux` İKEN
/// GERÇEK gövdesiyle derlenir (bkz. modül üstü not).
const EpollReactor = if (builtin.os.tag == .linux) struct {
    epfd: posix.fd_t,

    const linux = std.os.linux;

    /// **KRİTİK (bkz. bu fonksiyonların İLK sürümünün GERÇEK bir hatasıyla
    /// keşfedildi — Docker/aarch64-linux'ta GERÇEKTEN çalıştırılıp KANITLANDI,
    /// bkz. commit geçmişi):** `std.os.linux.epoll_*` HAM sistem çağrısı
    /// sarmalayıcılarıdır — `usize` döner, hata negatif errno'yu BÜYÜK bir
    /// `usize` olarak KODLAR, libc'nin TLS `errno` DEĞİŞKENİNE ASLA
    /// DOKUNMAZ. `posix.errno()` İSE (bu proje libc'ye BAĞLANDIĞINDA,
    /// `KqueueReactor`nin `posix.system.kqueue/kevent` KULLANIMIYLA TUTARLI
    /// olması İÇİN) libc'nin TLS `errno`SUNU okur — bu İKİSİNİ KARIŞTIRMAK
    /// (ham `linux.epoll_ctl` + `posix.errno`) HATA DURUMUNU SESSİZCE
    /// `.SUCCESS` olarak YANLIŞ yorumlar (rc'nin KENDİSİ hataliyken bile).
    /// Çözüm: `posix.system.epoll_*` KULLANILIR — bu, libc BAĞLIYSA
    /// `std.c.epoll_*`e (GERÇEK errno YAN ETKİSİYLE, `c_int` `-1`/`errno`
    /// sözleşmesiyle) çözülür, `KqueueReactor`nin `posix.system.kqueue()`
    /// deseniyle BİREBİR AYNI.
    fn sysEpollCreate() !posix.fd_t {
        const rc = posix.system.epoll_create1(0);
        return switch (posix.errno(rc)) {
            .SUCCESS => rc,
            .MFILE => error.ProcessFdQuotaExceeded,
            .NFILE => error.SystemFdQuotaExceeded,
            .NOMEM => error.SystemResources,
            else => |err| unexpectedErrnoSafe(err),
        };
    }

    /// `EEXIST` (fd ZATEN kayıtlı — bkz. modül üstü not, ONESHOT yeniden
    /// silahlandırma) `error.AlreadyRegistered` OLARAK ayırt edilir; geri
    /// kalan HER hata `posix.unexpectedErrno`ya düşer.
    fn sysEpollCtl(epfd: posix.fd_t, op: u32, fd: posix.fd_t, event: *linux.epoll_event) !void {
        const rc = posix.system.epoll_ctl(epfd, op, fd, event);
        return switch (posix.errno(rc)) {
            .SUCCESS => {},
            .EXIST => error.AlreadyRegistered,
            .NOMEM => error.SystemResources,
            .NOSPC => error.SystemResources,
            else => |err| unexpectedErrnoSafe(err),
        };
    }

    fn sysEpollWait(epfd: posix.fd_t, events: []linux.epoll_event, timeout_ms: i32) !usize {
        while (true) {
            const rc = posix.system.epoll_wait(epfd, events.ptr, @intCast(events.len), timeout_ms);
            return switch (posix.errno(rc)) {
                .SUCCESS => @intCast(rc),
                .INTR => continue,
                else => |err| unexpectedErrnoSafe(err),
            };
        }
    }

    /// Faz HH.7: `posix.system.timerfd_create`/`settime` — `sysEpollCreate`nin
    /// AYNI "ham linux.* ÇAĞIRMA, libc TLS errno'suyla KARIŞTIRMA" dersini
    /// (bkz. `sysEpollCreate`nin belge notu) İZLER: `posix.system.*` libc
    /// bağlıyken `std.c.timerfd_*`e çözülür, GERÇEK errno yan etkisiyle.
    fn sysTimerfdCreate() !posix.fd_t {
        const rc = posix.system.timerfd_create(posix.timerfd_clockid_t.MONOTONIC, 0);
        return switch (posix.errno(rc)) {
            .SUCCESS => rc,
            .MFILE => error.ProcessFdQuotaExceeded,
            .NFILE => error.SystemFdQuotaExceeded,
            .NODEV => error.SystemResources,
            .NOMEM => error.SystemResources,
            else => |err| unexpectedErrnoSafe(err),
        };
    }

    /// `timeout_ms` SONRA (yalnızca BİR KEZ — `it_interval = 0`, tekrar
    /// YOK) ateşleyecek şekilde `fd`yi silahlandırır.
    ///
    /// v2.1.156: `timerfd_settime`, SIFIR `it_value`yi "zamanlayıcıyı KAPAT" diye
    /// yorumlar (hemen ateşlemez) — `timeout_ms == 0` bu yüzden zamanlayıcıyı hiç
    /// silahlandırmıyor, fd hazır olmazsa fiber SONSUZA dek uyuyordu (QUIC `pump`ı,
    /// olay süresi dolmuşken 0 ms verir; Linux x86-64 CI'daki HTTP/3 askısının kök
    /// nedeni). 0 ms en az 1 ns'ye yükseltilir: zamanlayıcı hemen ateşlenir.
    fn sysTimerfdSettime(fd: posix.fd_t, timeout_ms: u32) !void {
        const ns_total: u64 = @max(@as(u64, timeout_ms) * std.time.ns_per_ms, 1);
        const spec: linux.itimerspec = .{
            .it_interval = .{ .sec = 0, .nsec = 0 },
            .it_value = .{
                .sec = @intCast(ns_total / std.time.ns_per_s),
                .nsec = @intCast(ns_total % std.time.ns_per_s),
            },
        };
        const rc = posix.system.timerfd_settime(fd, 0, &spec, null);
        return switch (posix.errno(rc)) {
            .SUCCESS => {},
            else => |err| unexpectedErrnoSafe(err),
        };
    }

    pub fn init() !@This() {
        return .{ .epfd = try sysEpollCreate() };
    }

    pub fn deinit(self: *@This()) void {
        _ = std.c.close(self.epfd);
    }

    fn epollFilterBits(filter: Filter) u32 {
        return switch (filter) {
            .read => linux.EPOLL.IN,
            .write => linux.EPOLL.OUT,
        };
    }

    fn addOrRearm(self: *@This(), fd: posix.fd_t, ev: *linux.epoll_event) !void {
        sysEpollCtl(self.epfd, linux.EPOLL.CTL_ADD, fd, ev) catch |err| switch (err) {
            error.AlreadyRegistered => try sysEpollCtl(self.epfd, linux.EPOLL.CTL_MOD, fd, ev),
            else => return err,
        };
    }

    /// Faz HH.7: `WaitCtx`in İŞARETÇİSİNİ (8 baytlık hizalama SAYESİNDE
    /// DÜŞÜK 3 biti HER ZAMAN sıfır olan) `epoll_event.data.u64`ye HANGİ
    /// KAYDIN (asıl fd mi zamanlayıcı mı) ait OLDUĞUNU DÜŞÜK bit'e
    /// ETİKETLEYEREK gömer — kqueue'nun `ev.filter`iyle DOĞRUDAN elde
    /// ettiği ayrımı, `epoll_event`in TAŞIMADIĞI İÇİN burada elle taklit
    /// eder (STANDART bir "etiketli işaretçi" tekniği).
    fn packCtx(ctx: *WaitCtx, is_timer: bool) u64 {
        return @as(u64, @intFromPtr(ctx)) | @intFromBool(is_timer);
    }
    fn unpackCtx(bits: u64) struct { ctx: *WaitCtx, is_timer: bool } {
        return .{ .ctx = @ptrFromInt(bits & ~@as(u64, 1)), .is_timer = (bits & 1) != 0 };
    }

    /// `fd` `filter` yönünde hazır olduğunda `ctx.fiber`ı BİR KEZ bildirir
    /// (`EPOLLONESHOT`) — ÖNCE `EPOLL_CTL_ADD` DENER, fd ZATEN kayıtlıysa
    /// (bir ÖNCEKİ `register`in ONESHOT'u ateşlenmiş ama fd HÂLÂ interest
    /// listesindeyse) `EPOLL_CTL_MOD`a DÜŞER — bkz. modül üstü not.
    pub fn register(self: *@This(), fd: posix.fd_t, filter: Filter, ctx: *WaitCtx) !void {
        var ev: linux.epoll_event = .{
            .events = epollFilterBits(filter) | linux.EPOLL.ONESHOT,
            .data = .{ .u64 = packCtx(ctx, false) },
        };
        try self.addOrRearm(fd, &ev);
    }

    /// Faz HH.7: `fd` `filter` yönünde hazır OLANA KADAR **VEYA**
    /// `timeout_ms` GEÇENE KADAR (HANGİSİ ÖNCE olursa) bekler — bkz. modül
    /// üstü not. Linux'ta GERÇEK bir zamanlayıcı ilkeli (`EVFILT_TIMER`)
    /// olmadığından, STANDART Linux idiomu izlenir: bir `timerfd` yaratılıp
    /// SIRADAN bir okunabilir fd GİBİ epoll'a kaydedilir.
    pub fn registerWithTimeout(self: *@This(), fd: posix.fd_t, filter: Filter, timeout_ms: u32, ctx: *WaitCtx) !void {
        ctx.has_timeout = true;
        ctx.target_fd = fd;
        ctx.target_filter = filter;

        const timer_fd = try sysTimerfdCreate();
        errdefer _ = std.c.close(timer_fd);
        try sysTimerfdSettime(timer_fd, timeout_ms);
        ctx.timer_fd = timer_fd;

        var io_ev: linux.epoll_event = .{
            .events = epollFilterBits(filter) | linux.EPOLL.ONESHOT,
            .data = .{ .u64 = packCtx(ctx, false) },
        };
        try self.addOrRearm(fd, &io_ev);

        var timer_ev: linux.epoll_event = .{
            .events = linux.EPOLL.IN | linux.EPOLL.ONESHOT,
            .data = .{ .u64 = packCtx(ctx, true) },
        };
        try sysEpollCtl(self.epfd, linux.EPOLL.CTL_ADD, timer_fd, &timer_ev);
    }

    /// En az bir olay hazır olana kadar BLOKE OLUR (`timeout_ms = -1`) —
    /// `KqueueReactor.poll` İLE AYNI kullanım sözleşmesi (bkz. onun belge
    /// notu). HER olayın `data.u64`sündeki `WaitCtx`i (bkz. `unpackCtx`)
    /// çözüp `scheduler.markReady(...)` ile hazır kuyruğa ekler.
    pub fn poll(self: *@This(), scheduler: anytype) !usize {
        return self.pollWith(scheduler, true);
    }

    /// v2.9.19 (FD3.3): engellemeden yoklar; bkz. kqueue sürümü.
    pub fn pollNow(self: *@This(), scheduler: anytype) !usize {
        return self.pollWith(scheduler, false);
    }

    fn pollWith(self: *@This(), scheduler: anytype, block: bool) !usize {
        var events: [64]linux.epoll_event = undefined;
        const n = try sysEpollWait(self.epfd, &events, if (block) -1 else 0);
        for (events[0..n]) |ev| {
            const unpacked = unpackCtx(ev.data.u64);
            const ctx = unpacked.ctx;
            if (ctx.resolved) continue;
            ctx.resolved = true;
            if (unpacked.is_timer) {
                ctx.result = .timed_out;
                // Bekleyen asıl-fd kaydını iptal et — `EPOLL_CTL_DEL`
                // (`close()` EDEMEYİZ, fd BAĞLANTININ SAHİBİDİR).
                var dummy: linux.epoll_event = undefined;
                _ = posix.system.epoll_ctl(self.epfd, linux.EPOLL.CTL_DEL, ctx.target_fd, &dummy);
            } else {
                ctx.result = .ready;
            }
            // HANGİ taraf ateşlerse ateşlesin `timerfd` TAM OLARAK BİR KEZ
            // kapatılır — `close()` onu OTOMATİK olarak epoll kümesinden de
            // kaldırır (bkz. modül üstü not).
            if (ctx.has_timeout) _ = std.c.close(ctx.timer_fd);
            scheduler.markReady(ctx.fiber);
        }
        return n;
    }
} else struct {};

/// Faz LL.2 (bkz. nox-teknik-spesifikasyon.md §3.71): Windows'un `WSAPoll`sı
/// — kqueue/epoll'un AKSİNE — bir "interest listesi" KAYDETMEZ; her çağrıda
/// TAM bir fd dizisi + TEK bir ortak zaman aşımı alıp o dizideki HANGİ
/// fd'lerin hazır olduğunu döner (POSIX `poll()`e daha yakın bir model).
/// `EVFILT_TIMER`/`timerfd` GİBİ çekirdek-seviyeli bir zamanlayıcı ilkeli
/// OLMADIĞINDAN, `WindowsReactor` BEKLEYEN TÜM `WaitCtx`leri KENDİSİ bir
/// listede tutar (`pending`), her `poll()` turunda o listeden TAZE bir
/// `WSAPOLLFD` dizisi kurar, EN YAKIN `deadline_ms`i (varsa) TEK zaman
/// aşımı olarak geçirir. **Bilinçli tasarım kararı — GERÇEK IOCP DEĞİL:**
/// IOCP'nin KENDİSİ tamamlama-tabanlıdır (bir okuma/yazmayı BAŞLATIP
/// BİTTİĞİNDE haber alırsınız), kqueue/epoll'un (VE bu reaktörün TÜM
/// çağıranlarının, `io.zig`nin `nonBlockingRead/Write` deseninin)
/// VARSAYDIĞI "hazır-olma bildirimi, OKUMA/YAZMA KENDİN yap" modeliyle
/// YAPISAL olarak UYUŞMAZ — IOCP'ye GEÇMEK `http_server.zig`/
/// `http_client.zig`nin TÜM G/Ç çağrılarının OVERLAPPED işlemlere
/// YENİDEN yazılmasını gerektirirdi (LL.5'in kapsamını KATLARDI).
/// `WSAPoll` İSE AYNI hazır-olma sözleşmesini sağladığından `scheduler.zig`/
/// `io.zig` HİÇBİR platform dallanması GEREKTİRMEDEN ÇALIŞMAYA devam eder —
/// tıpkı kqueue/epoll gibi.
const WindowsReactor = if (builtin.os.tag == .windows) struct {
    /// Bu Zig sürümünün `std.os.windows.ws2_32`sı (bkz. modül üstü
    /// araştırma notu) `WSAStartup`/`WSAPoll`i BAĞLAMIYOR — burada ELLE
    /// bildirilir. Win32 ABI'si `WSAStartup`tan (Windows 2000'den beri)
    /// BU YANA DEĞİŞMEDİĞİNDEN düşük risklidir.
    const SOCKET = usize;
    const WSAPOLLFD = extern struct {
        fd: SOCKET,
        events: i16,
        revents: i16,
    };
    const POLLRDNORM: i16 = 0x0100;
    const POLLWRNORM: i16 = 0x0010;
    const POLLERR: i16 = 0x0001;
    const POLLHUP: i16 = 0x0002;
    const POLLNVAL: i16 = 0x0004;

    extern "ws2_32" fn WSAStartup(version_requested: u16, data: *[512]u8) callconv(.c) i32;
    extern "ws2_32" fn WSAPoll(fds: [*]WSAPOLLFD, nfds: u32, timeout_ms: i32) callconv(.c) i32;
    extern "kernel32" fn QueryPerformanceCounter(count: *i64) callconv(.c) i32;
    extern "kernel32" fn QueryPerformanceFrequency(freq: *i64) callconv(.c) i32;

    /// `QueryPerformanceCounter`/`Frequency`den türetilmiş monotonik
    /// milisaniye — `deadline_ms` hesaplarında kullanılır. Frekans süreç
    /// ömrü boyunca DEĞİŞMEDİĞİNDEN bir kez sorgulanıp önbelleklenir.
    var g_qpc_freq: i64 = 0;
    fn monotonicMs() i64 {
        if (g_qpc_freq == 0) {
            var freq: i64 = 0;
            _ = QueryPerformanceFrequency(&freq);
            g_qpc_freq = freq;
        }
        var counter: i64 = 0;
        _ = QueryPerformanceCounter(&counter);
        return @divTrunc(counter * 1000, g_qpc_freq);
    }

    pending: std.ArrayListUnmanaged(*WaitCtx) = .empty,
    gpa: std.mem.Allocator,

    pub fn init() !@This() {
        var wsa_data: [512]u8 = undefined;
        _ = WSAStartup(0x0202, &wsa_data);
        return .{ .gpa = std.heap.page_allocator };
    }

    pub fn deinit(self: *@This()) void {
        self.pending.deinit(self.gpa);
    }

    fn pollBits(filter: Filter) i16 {
        return switch (filter) {
            .read => POLLRDNORM,
            .write => POLLWRNORM,
        };
    }

    pub fn register(self: *@This(), fd: posix.fd_t, filter: Filter, ctx: *WaitCtx) !void {
        ctx.target_fd = fd;
        ctx.target_filter = filter;
        try self.pending.append(self.gpa, ctx);
    }

    /// Faz HH.7 eşdeğeri (bkz. modül üstü not — Windows'ta bunun İçin
    /// AYRI bir çekirdek-nesnesi YOK, `deadline_ms` BURADA hesaplanıp
    /// `poll()`ün KENDİ zaman aşımı hesaplamasına BIRAKILIR).
    pub fn registerWithTimeout(self: *@This(), fd: posix.fd_t, filter: Filter, timeout_ms: u32, ctx: *WaitCtx) !void {
        ctx.has_timeout = true;
        ctx.deadline_ms = monotonicMs() + @as(i64, timeout_ms);
        try self.register(fd, filter, ctx);
    }

    /// En az bir bekleyiş çözülene (hazır OLANA ya da zaman aşımına
    /// UĞRAYANA) kadar BLOKE olur — `KqueueReactor`/`EpollReactor.poll` İLE
    /// AYNI kullanım sözleşmesi. HER turda `pending`den TAZE bir
    /// `WSAPOLLFD` dizisi kurar; TÜM zaman-aşımsız bekleyişler arasındaki
    /// EN YAKIN `deadline_ms`i TEK ortak zaman aşımı olarak geçirir (HİÇBİRİ
    /// zaman-aşımlı DEĞİLSE sonsuz bekler, `timeout_ms = -1`).
    pub fn poll(self: *@This(), scheduler: anytype) !usize {
        return self.pollWith(scheduler, true);
    }

    /// v2.9.19 (FD3.3): engellemeden yoklar; bkz. kqueue sürümü.
    pub fn pollNow(self: *@This(), scheduler: anytype) !usize {
        return self.pollWith(scheduler, false);
    }

    fn pollWith(self: *@This(), scheduler: anytype, block: bool) !usize {
        if (self.pending.items.len == 0) return 0;

        var pollfds = try self.gpa.alloc(WSAPOLLFD, self.pending.items.len);
        defer self.gpa.free(pollfds);
        for (self.pending.items, 0..) |ctx, i| {
            pollfds[i] = .{
                .fd = @intFromPtr(ctx.target_fd),
                .events = pollBits(ctx.target_filter),
                .revents = 0,
            };
        }

        const now_before = monotonicMs();
        var timeout_ms: i32 = -1;
        for (self.pending.items) |ctx| {
            if (!ctx.has_timeout) continue;
            const remaining: i64 = @max(0, ctx.deadline_ms - now_before);
            const remaining_i32: i32 = @intCast(@min(remaining, std.math.maxInt(i32)));
            if (timeout_ms == -1 or remaining_i32 < timeout_ms) timeout_ms = remaining_i32;
        }

        if (!block) timeout_ms = 0;
        const rc = WSAPoll(pollfds.ptr, @intCast(pollfds.len), timeout_ms);
        if (rc < 0) return error.Unexpected;

        const now_after = monotonicMs();
        var still_pending: std.ArrayListUnmanaged(*WaitCtx) = .empty;
        var n: usize = 0;
        for (self.pending.items, 0..) |ctx, i| {
            const revents = pollfds[i].revents;
            const matched = (revents & (pollBits(ctx.target_filter) | POLLERR | POLLHUP | POLLNVAL)) != 0;
            if (matched) {
                ctx.result = .ready;
                scheduler.markReady(ctx.fiber);
                n += 1;
            } else if (ctx.has_timeout and now_after >= ctx.deadline_ms) {
                ctx.result = .timed_out;
                scheduler.markReady(ctx.fiber);
                n += 1;
            } else {
                try still_pending.append(self.gpa, ctx);
            }
        }
        self.pending.deinit(self.gpa);
        self.pending = still_pending;
        return n;
    }

    // ---- Yalnızca test yardımcıları (bkz. dosyanın altındaki testler) ----
    //
    // Windows'ta `std.c.socketpair`/`AF.UNIX` YOK (bkz. Zig std'nin KENDİ
    // belge notu, "AF_UNIX comes to Windows ama socketpair() YOK") — bu
    // YÜZDEN testler İçin BAĞLANMIŞ (connected) bir UDP-loopback ÇİFTİ
    // kurulur (TCP'nin listen/accept'ine GEREK KALMADAN, socketpair'in
    // "iki uçlu, karşılıklı okunabilir/yazılabilir" DAVRANIŞINI taklit
    // eder). `std.c.read`/`write`/`close` DEĞİL, `recv`/`send`/`closesocket`
    // KULLANILMASI GEREKİR (bkz. modül üstü not — CRT'nin `read`/`write`/
    // `close`si CRT fd-tablosu İÇİNDİR, ham Winsock `SOCKET`leri İÇİN
    // GEÇERSİZDİR).
    const ws2_32 = std.os.windows.ws2_32;
    extern "ws2_32" fn socket(af: i32, socket_type: i32, protocol: i32) callconv(.c) SOCKET;
    extern "ws2_32" fn bind(s: SOCKET, addr: *const ws2_32.sockaddr.in, namelen: i32) callconv(.c) i32;
    extern "ws2_32" fn connect(s: SOCKET, addr: *const ws2_32.sockaddr.in, namelen: i32) callconv(.c) i32;
    extern "ws2_32" fn getsockname(s: SOCKET, addr: *ws2_32.sockaddr.in, namelen: *i32) callconv(.c) i32;
    extern "ws2_32" fn send(s: SOCKET, buf: [*]const u8, len: i32, flags: i32) callconv(.c) i32;
    extern "ws2_32" fn recv(s: SOCKET, buf: [*]u8, len: i32, flags: i32) callconv(.c) i32;
    extern "ws2_32" fn closesocket(s: SOCKET) callconv(.c) i32;

    const INVALID_SOCKET: SOCKET = ~@as(SOCKET, 0);

    fn bindLoopback(s: SOCKET) !ws2_32.sockaddr.in {
        var addr: ws2_32.sockaddr.in = .{
            .port = 0,
            .addr = std.mem.nativeToBig(u32, 0x7F000001), // 127.0.0.1
        };
        if (bind(s, &addr, @sizeOf(ws2_32.sockaddr.in)) != 0) return error.BindFailed;
        var len: i32 = @sizeOf(ws2_32.sockaddr.in);
        if (getsockname(s, &addr, &len) != 0) return error.GetSockNameFailed;
        return addr;
    }

    /// `std.c.socketpair`in YERİNE — bkz. yukarıdaki belge notu.
    pub fn makeLoopbackPair() ![2]posix.fd_t {
        _ = try init(); // WSAStartup çağrısını GARANTİLER (testler reactor.init()'i AYRICA çağırabilir, bu ZARARSIZ tekrar bir WSAStartup'tır).
        const a = socket(ws2_32.AF.INET, ws2_32.SOCK.DGRAM, 0);
        if (a == INVALID_SOCKET) return error.SocketFailed;
        errdefer _ = closesocket(a);
        const b = socket(ws2_32.AF.INET, ws2_32.SOCK.DGRAM, 0);
        if (b == INVALID_SOCKET) return error.SocketFailed;
        errdefer _ = closesocket(b);

        const addr_a = try bindLoopback(a);
        const addr_b = try bindLoopback(b);
        if (connect(a, &addr_b, @sizeOf(ws2_32.sockaddr.in)) != 0) return error.ConnectFailed;
        if (connect(b, &addr_a, @sizeOf(ws2_32.sockaddr.in)) != 0) return error.ConnectFailed;

        return .{ @ptrFromInt(a), @ptrFromInt(b) };
    }

    pub fn testWrite(fd: posix.fd_t, bytes: []const u8) i32 {
        return send(@intFromPtr(fd), bytes.ptr, @intCast(bytes.len), 0);
    }

    pub fn testRead(fd: posix.fd_t, buf: []u8) i32 {
        return recv(@intFromPtr(fd), buf.ptr, @intCast(buf.len), 0);
    }

    pub fn testClose(fd: posix.fd_t) void {
        _ = closesocket(@intFromPtr(fd));
    }
} else struct {};

/// Faz F.0.7 (bkz. plan dosyası "Kritik düzeltme #3"in çözümü): freestanding
/// hedefler İçİn kqueue/epoll/WSAPoll'un YERİNE geçen bir STUB reaktör —
/// F.2'nin capability allowlist'i `nox.thread`/`nox.fs`/`nox.http`/vb. TÜM
/// G/Ç-yetenekli modülleri ZATEN reddettiğinden, freestanding profilinde
/// `register`/`registerWithTimeout`/`poll` HİÇBİR ZAMAN GERÇEKTEN ÇAĞRILAMAZ
/// (bkz. plan dosyasının "Araştırma bulguları"). `init` BAŞARILI dönmelidir
/// (`Scheduler.init`in KENDİSİ BAŞARISIZ OLMASIN diye) — diğer TÜM metodlar
/// `error.Unsupported` döner (asla GERÇEKTEN çağrılamayacakları KANITLANDI).
const NullReactor = if (builtin.os.tag == .freestanding or builtin.os.tag == .other or builtin.os.tag == .wasi) struct {
    pub fn init() !@This() {
        return .{};
    }
    pub fn deinit(self: *@This()) void {
        _ = self;
    }
    pub fn register(self: *@This(), fd: posix.fd_t, filter: Filter, ctx: *WaitCtx) !void {
        _ = self;
        _ = fd;
        _ = filter;
        _ = ctx;
        return error.Unsupported;
    }
    pub fn registerWithTimeout(self: *@This(), fd: posix.fd_t, filter: Filter, timeout_ms: u32, ctx: *WaitCtx) !void {
        _ = self;
        _ = fd;
        _ = filter;
        _ = timeout_ms;
        _ = ctx;
        return error.Unsupported;
    }
    pub fn poll(self: *@This(), scheduler: anytype) !usize {
        _ = self;
        _ = scheduler;
        return error.Unsupported;
    }
    pub fn pollNow(self: *@This(), scheduler: anytype) !usize {
        _ = self;
        _ = scheduler;
        return 0;
    }
} else struct {};

pub const IoReactor = if (builtin.os.tag == .macos or builtin.os.tag == .ios)
    KqueueReactor
else if (builtin.os.tag == .linux)
    EpollReactor
else if (builtin.os.tag == .windows)
    WindowsReactor
else if (builtin.os.tag == .freestanding or builtin.os.tag == .other or builtin.os.tag == .wasi)
    NullReactor
else
    @compileError("unsupported platform (see the module-level comptime check)");

const MarkReadySpy = struct {
    marked: ?*Fiber = null,
    fn markReady(self: *@This(), fiber: *Fiber) void {
        self.marked = fiber;
    }
};

// Faz LL.2 (bkz. nox-teknik-spesifikasyon.md §3.71): testlerin platform-nötr
// yardımcıları — POSIX'te `std.c.socketpair(AF.UNIX,...)`/`write`/`read`/
// `close`, Windows'ta `WindowsReactor`nin UDP-loopback ÇİFTİ/`send`/`recv`/
// `closesocket`si. `builtin.os.tag` KOŞULU comptime-BİLİNEN OLDUĞUNDAN Zig
// alınmayan dalı ELER (bkz. `fiber.zig`nin AYNI teknikle yazılmış x86_64
// dalı) — bu YÜZDEN Windows-özgü `WindowsReactor.makeLoopbackPair` gibi
// çağrılar, YALNIZCA Windows'ta GERÇEKTEN semantik analiz edilir.
/// Windows'ta kooperatif uyku (`fiber_net.sleepCooperative`) için hiç yazılmayan bir soket çifti: okuma ucu reaktörde zaman aşımıyla beklenir. POSIX'te `pipe` kullanılır, bu yardımcı yalnızca Windows içindir.
pub fn makeIdlePair() ![2]posix.fd_t {
    return testSocketPair();
}

pub fn closeIdleFd(fd: posix.fd_t) void {
    testCloseFd(fd);
}

/// Bir iş parçacığının/fiber'ın (ör. HTTP/2 yazıcısı) başka bir iş parçacığı tarafından uyandırılması için bloklamayan ÇİFT (v2.1.143): POSIX'te `pipe`, Windows'ta UDP-loopback soket çifti
/// (`makeIdlePair`ın bloklamayan hâli). Okuma ucu (`[0]`) reaktörde beklenir; yazma ucu (`[1]`) `wakeSignal` ile tetiklenir.
pub fn makeWakePair() ![2]posix.fd_t {
    const io_mod = @import("io.zig");
    var fds: [2]posix.fd_t = undefined;
    if (builtin.os.tag == .windows) {
        fds = try WindowsReactor.makeLoopbackPair();
    } else {
        var raw: [2]c_int = undefined;
        if (std.c.pipe(&raw) != 0) return error.PipeFailed;
        fds = .{ raw[0], raw[1] };
    }
    io_mod.setNonBlocking(fds[0]);
    io_mod.setNonBlocking(fds[1]);
    return fds;
}

/// `makeWakePair` çiftinin yazma ucuna bir bayt yazar (dolu/bloklayan durumda sessizce vazgeçer: okuma ucu zaten hazırdır).
pub fn wakeSignal(fd: posix.fd_t) void {
    const b = [1]u8{1};
    _ = testWrite(fd, &b);
}

/// Okuma ucundaki bekleyen tüm baytları boşaltır (bloklamaz).
pub fn wakeDrain(fd: posix.fd_t) void {
    var buf: [64]u8 = undefined;
    while (true) {
        const n = testRead(fd, &buf);
        if (n <= 0) break;
    }
}

pub fn closeWakeFd(fd: posix.fd_t) void {
    testCloseFd(fd);
}

fn testSocketPair() ![2]posix.fd_t {
    if (builtin.os.tag == .windows) return WindowsReactor.makeLoopbackPair();
    var fds: [2]posix.fd_t = undefined;
    if (std.c.socketpair(posix.AF.UNIX, posix.SOCK.STREAM, 0, &fds) != 0) return error.SocketPairFailed;
    return fds;
}

fn testWrite(fd: posix.fd_t, bytes: []const u8) isize {
    if (builtin.os.tag == .windows) return @intCast(WindowsReactor.testWrite(fd, bytes));
    return std.c.write(fd, bytes.ptr, bytes.len);
}

fn testRead(fd: posix.fd_t, buf: []u8) isize {
    if (builtin.os.tag == .windows) return @intCast(WindowsReactor.testRead(fd, buf));
    return std.c.read(fd, buf.ptr, buf.len);
}

fn testCloseFd(fd: posix.fd_t) void {
    if (builtin.os.tag == .windows) {
        WindowsReactor.testClose(fd);
    } else {
        _ = std.c.close(fd);
    }
}

test "IoReactor: bir soket çiftinde yazma tarafı, okuma tarafını hazır bildirir" {
    const fds = try testSocketPair();
    defer testCloseFd(fds[0]);
    defer testCloseFd(fds[1]);

    var reactor = try IoReactor.init();
    defer reactor.deinit();

    // Sahte bir "fiber" işaretçisi (bu test yalnızca reaktörün olay
    // taşıyıcısında (kqueue: `udata`, epoll: `data.u64`) `WaitCtx`i doğru
    // taşıdığını doğrular — gerçek bir Fiber'a ihtiyaç yoktur, ama doğru
    // HİZALAMAYI garantilemek için gerçek `Fiber` tipi kullanılır).
    var fake_fiber_storage: Fiber = undefined;
    const fake_fiber: *Fiber = &fake_fiber_storage;
    var ctx: WaitCtx = .{ .fiber = fake_fiber };

    try reactor.register(fds[0], .read, &ctx);

    const written = testWrite(fds[1], "merhaba");
    try std.testing.expectEqual(@as(isize, 7), written);

    var spy = MarkReadySpy{};
    const n = try reactor.poll(&spy);
    try std.testing.expectEqual(@as(usize, 1), n);
    try std.testing.expectEqual(@as(?*Fiber, fake_fiber), spy.marked);
    try std.testing.expectEqual(WaitResult.ready, ctx.result);
}

test "IoReactor: AYNI fd birden çok kez register edilebilir (EAGAIN-tekrar-dene döngüsünün gerçek deseni)" {
    // Faz R.1: epoll'un `EPOLLONESHOT`u kqueue'nun `EV_ONESHOT`unun AKSİNE
    // ateşlendikten SONRA fd'yi interest LİSTESİNDEN SİLMEZ — `register`in
    // (`io.zig`nin nonBlockingRead/Write/Accept döngülerinin HER `EAGAIN`
    // sonrası TEKRAR çağırdığı, bkz. o dosyanın belge notu) AYNI fd İÇİN
    // İKİNCİ KEZ çağrılması, `EpollReactor`in ÖNCE `EPOLL_CTL_ADD` DENEYİP
    // `EEXIST` alınca `EPOLL_CTL_MOD`a DÜŞMESİ OLMADAN `error.AlreadyRegistered`
    // ile BAŞARISIZ olurdu — bu test TAM OLARAK bu ikinci-kez-register
    // senaryosunu (kqueue'da zaten trivial-doğru, epoll'da GERÇEK bir
    // mantık gerektiren) egzersiz eder.
    const fds = try testSocketPair();
    defer testCloseFd(fds[0]);
    defer testCloseFd(fds[1]);

    var reactor = try IoReactor.init();
    defer reactor.deinit();

    var fake_fiber_storage: Fiber = undefined;
    const fake_fiber: *Fiber = &fake_fiber_storage;

    // İLK tur: register + ateşle + tüket.
    var ctx1: WaitCtx = .{ .fiber = fake_fiber };
    try reactor.register(fds[0], .read, &ctx1);
    _ = testWrite(fds[1], "a");
    var spy1 = MarkReadySpy{};
    _ = try reactor.poll(&spy1);
    try std.testing.expectEqual(@as(?*Fiber, fake_fiber), spy1.marked);
    var drain_buf: [1]u8 = undefined;
    _ = testRead(fds[0], &drain_buf);

    // İKİNCİ tur: AYNI fd (fds[0]) TEKRAR register edilir — epoll'da bu,
    // ADD→EEXIST→MOD yoluna GİRMEK ZORUNDADIR (fd hâlâ interest listesinde).
    var ctx2: WaitCtx = .{ .fiber = fake_fiber };
    try reactor.register(fds[0], .read, &ctx2);
    _ = testWrite(fds[1], "b");
    var spy2 = MarkReadySpy{};
    const n2 = try reactor.poll(&spy2);
    try std.testing.expectEqual(@as(usize, 1), n2);
    try std.testing.expectEqual(@as(?*Fiber, fake_fiber), spy2.marked);
}

// Faz HH.7 (bkz. nox-teknik-spesifikasyon.md §3.68): `registerWithTimeout`in
// İKİ AYRI GİDİŞ YOLUNU (zaman aşımına UĞRAMA VE fd'nin ZAMANINDA hazır
// OLMASI) DOĞRUDAN, `Scheduler`/`Fiber` KARIŞIKLIĞI OLMADAN (bu dosyanın
// KENDİ testleriyle AYNI "sahte fiber + spy" deseni) doğrular.

test "IoReactor.registerWithTimeout: fd HIC hazir OLMAZSA zaman asimina UGRAR" {
    const fds = try testSocketPair();
    defer testCloseFd(fds[0]);
    defer testCloseFd(fds[1]);

    var reactor = try IoReactor.init();
    defer reactor.deinit();

    var fake_fiber_storage: Fiber = undefined;
    const fake_fiber: *Fiber = &fake_fiber_storage;
    var ctx: WaitCtx = .{ .fiber = fake_fiber };

    // `fds[1]`e HİÇBİR ŞEY YAZILMAZ — `fds[0]` ASLA okunabilir OLMAZ, bu
    // yüzden KISA (50ms) zaman aşımı GERÇEKTEN ateşlemek ZORUNDADIR.
    try reactor.registerWithTimeout(fds[0], .read, 50, &ctx);

    // v1.99.0 (GERÇEK Windows CI koşusunda GÖZLEMLENDİ — bkz. nox-teknik-
    // spesifikasyon.md): `WindowsReactor.poll`nin `timeout_ms` hesaplaması
    // `WSAPoll`e GEÇİRİLİYOR — AMA Windows'un KENDİ varsayılan zamanlayıcı
    // GRANÜLERLİĞİ (~15.6ms, `timeBeginPeriod` çağrılmadığı SÜRECE) YÜZÜNDEN
    // `WSAPoll`, İSTENEN sürenin TAMAMI DOLMADAN (birkaç ms ERKEN) dönebilir
    // — BU durumda `now_after >= ctx.deadline_ms` KOŞULU henüz SAĞLANMAZ,
    // `ctx` `still_pending`e GERİ konur VE TEK bir `poll()` çağrısı `n=0`
    // döner (GERÇEK bir mantık hatası DEĞİL — kqueue/epoll'un DAHA İNCE
    // zamanlayıcı çözünürlüğü YÜZÜNDEN macOS/Linux'ta pratikte NEREDEYSE
    // HİÇ tetiklenmez, ama Windows'ta GERÇEKTEN gözlemlendi). ÜRETİM kodu
    // (`Scheduler.run()`) `poll()`ü zaten BİR DÖNGÜDE tekrar tekrar çağırır
    // — BU test de AYNI, GERÇEKÇİ kullanım desenini izler: `n >= 1`
    // OLANA kadar (makul, SINIRLI bir deneme sayısıyla — sonsuz bir askı
    // RİSKİNİ ORTADAN KALDIRMAK İçİn) tekrar `poll()` çağırır.
    var spy = MarkReadySpy{};
    var n: usize = 0;
    var attempt: usize = 0;
    while (n == 0 and attempt < 20) : (attempt += 1) {
        n = try reactor.poll(&spy);
    }
    try std.testing.expectEqual(@as(usize, 1), n);
    try std.testing.expectEqual(@as(?*Fiber, fake_fiber), spy.marked);
    try std.testing.expectEqual(WaitResult.timed_out, ctx.result);
}

test "IoReactor.registerWithTimeout: 0 ms zaman asimi HEMEN ateslenir (timerfd sifir = kapali tuzagi)" {
    const fds = try testSocketPair();
    defer testCloseFd(fds[0]);
    defer testCloseFd(fds[1]);

    var reactor = try IoReactor.init();
    defer reactor.deinit();

    var fake_fiber_storage: Fiber = undefined;
    const fake_fiber: *Fiber = &fake_fiber_storage;
    var ctx: WaitCtx = .{ .fiber = fake_fiber };

    // fd HİÇ hazır olmaz; 0 ms'lik zaman aşımı yine de ateşlenmeli (aksi halde `poll()` sonsuza dek bloke olur).
    try reactor.registerWithTimeout(fds[0], .read, 0, &ctx);
    var spy = MarkReadySpy{};
    var n: usize = 0;
    var attempt: usize = 0;
    while (n == 0 and attempt < 20) : (attempt += 1) {
        n = try reactor.poll(&spy);
    }
    try std.testing.expectEqual(@as(usize, 1), n);
    try std.testing.expectEqual(WaitResult.timed_out, ctx.result);
}

test "IoReactor.registerWithTimeout: fd ZAMANINDA hazir olursa .ready doner, zamanlayici SESSIZCE iptal edilir" {
    const fds = try testSocketPair();
    defer testCloseFd(fds[0]);
    defer testCloseFd(fds[1]);

    var reactor = try IoReactor.init();
    defer reactor.deinit();

    var fake_fiber_storage: Fiber = undefined;
    const fake_fiber: *Fiber = &fake_fiber_storage;
    var ctx: WaitCtx = .{ .fiber = fake_fiber };

    // BÜYÜK (30s) bir zaman aşımıyla register edilir — test HEMEN veri
    // YAZDIĞINDAN fd'nin KENDİSİ önce hazır olmalı; test bu 30s'yi ASLA
    // BEKLEMEZ (yalnızca ZAMANLAYICININ İPTAL EDİLİP test'in HIZLI bitmesi
    // GEREKTİĞİNİN dolaylı kanıtı — `poll()` GERÇEKTEN 30s BLOKE OLSAYDI
    // bu test ZATEN pratikte asılı kalırdı).
    try reactor.registerWithTimeout(fds[0], .read, 30_000, &ctx);
    _ = testWrite(fds[1], "merhaba");

    var spy = MarkReadySpy{};
    const n = try reactor.poll(&spy);
    try std.testing.expectEqual(@as(usize, 1), n);
    try std.testing.expectEqual(@as(?*Fiber, fake_fiber), spy.marked);
    try std.testing.expectEqual(WaitResult.ready, ctx.result);
}
