//! `nox.http` istemci Zig kabuğu — stdlib fazı §D.1.3 (bkz. nox-teknik-
//! spesifikasyon.md). `std.http.Client`ı DOĞAL (bloklayan) haliyle
//! kullanır (D.0'ın kqueue reaktörüne uyarlamak, `std.http.Client`in
//! KENDİ `std.Io` soyutlamasını TAMAMEN yeniden uygulamayı gerektirirdi —
//! bkz. plan dosyasının "Keşif 2"si), ama HER isteği GERÇEK bir arka plan
//! OS iş parçacığında (`std.Thread.spawn`) çalıştırır. ÇAĞIRAN taraf bir
//! "tamamlanma pipe'ı" (self-pipe tekniği) üzerinden bekler:
//!   - bir Nox FIBER İÇİNDEYSEK (bkz. `bridge.currentFiberScheduler`),
//!     D.0'ın `nonBlockingRead`i ile askıya alınır — BAŞKA fiber'lar bu
//!     sırada GERÇEKTEN ilerleyebilir (thread-per-request eşzamanlılık).
//!   - fiber DIŞINDAYSAK (ör. `async` hiç kullanmayan senkron bir Nox
//!     betiği — bu durumda zamanlayıcı hiç İLKLENMEMİŞTİR), sıradan
//!     bloklayan bir `read()` yeterlidir (korunacak BAŞKA bir fiber YOK).
//!
//! **v1 bilinçli sınırlaması:** `std.http.Client.fetch`in kolaylık
//! sarmalayıcısı YERİNE düşük seviye `client.request`/`receiveHead` API'si
//! kullanılır (kullanıcının "yanıt başlıkları da dahil edilsin" kararı
//! İÇİN gerekli — `fetch()`in dönüşü yalnızca `status` taşır, header'lara
//! ERİŞEMEZ). Bunun bedeli: OTOMATİK yönlendirme (redirect) takibi YOK —
//! `redirect_behavior = .unhandled` (bir 3xx durumu OLDUĞU GİBİ status+body
//! olarak döner, TAKİP EDİLMEZ).
//!
//! **gzip/deflate çözme (bkz. `workerThreadFn`):** `std.http.Client`in
//! VARSAYILAN `accept_encoding`i (bkz. Zig std `Client.Options.default_
//! accept_encoding`) sunucudan zaten gzip/deflate SIKIŞTIRMA istiyor — bu
//! yüzden gövde `Response.readerDecompressing` İLE `Content-Encoding`e göre
//! ÇÖZÜLEREK okunur (düz `Response.reader`, GERÇEK DÜNYADA -- Cloudflare/
//! GitHub/Google DAHİL -- neredeyse HER sunucuda HAM/sıkıştırılmış bayt
//! döndürür). Gövde ikili de olabilir: `str` uzunluğu başlıkta tutar, gömülü `\0`
//! ve geçersiz UTF-8 aynen kopyalanır (v2.0.31 öncesi böyle bir gövde isteği
//! başarısız sayıyordu).
//!
//! **Zaman aşımı (v2.0.31):** `nox_http_request_raw`ın `timeout_ms > 0` değeri için bir
//! bekçi iş parçacığı süre dolunca açık soketi `shutdown` eder (bkz. `Shared`). DNS çözümleme
//! ve TCP bağlantı aşaması `std.http.Client` içinde olduğundan bu aşama bekçiyle iptal edilemez
//! (işletim sisteminin kendi bağlantı süresiyle sınırlıdır); bağlantı kurulduktan sonraki
//! gönderme, başlık ve gövde okuma süresi sınırlıdır.
//!
//! **BİLİNÇLİ kapsam dışı (ziglang/zig#19521):** bu dosya `std.http.Client`ı
//! (dolayısıyla Zig'in KENDİ, orijinal `std.crypto.tls.Client`ını, `nox.tls`/
//! `nox.smtp`/`nox.websocket`nin AKSİNE) DOĞRUDAN kullanır — `runtime/
//! vendor/tls_client.zig`nin `certificate_request` düzeltmesi BURAYA
//! UYGULANMADI. Yani teorik olarak, istemci sertifikası İSTEYEN (mTLS) NADİR
//! bir HTTPS sunucusuna karşı `https://` istekleri YİNE `TlsUnexpectedMessage`
//! İLE başarısız olabilir (sıradan HTTPS sunucuları — google.com/example.com
//! DAHİL — ETKİLENMEZ). Düzeltme BİLİNÇLİ olarak buraya UYGULANMADI: `std.
//! http.Client`ın TAMAMINI forklamayı gerektirir, fayda/risk oranı düşük.

const std = @import("std");

/// Belleğe alınan (akışsız) HTTP yanıt gövdesi sınırı (bayt); aşılırsa istek başarısız sayılır (bkz. `h3_client.max_response_body`).
const max_buffered_response_body: usize = 512 * 1024 * 1024;
const builtin = @import("builtin");
const posix = std.posix;
pub const net_dial = @import("net_dial.zig");
const h3_client = @import("h3_client.zig");
const fiber_net = @import("fiber_net.zig");
const asap = @import("../alloc/asap.zig");
const arc = @import("../alloc/arc.zig");
const dict_mod = @import("../collections/dict.zig");
const bridge = @import("../async_rt/bridge.zig");
const fiber_mod = @import("../async_rt/fiber.zig");
const io_mod = @import("../async_rt/io.zig");
const str_mod = @import("../str.zig");
const shim_util = @import("shim_util.zig");
/// Faz F.0.6 (bkz. plan dosyası "gizli http_client.zig bağımlılığının
/// KESİLMESİ"): `makeSelfPipe`/`closeFd`/`signalSelfPipe`/`readSelfPipe`
/// ÖNCEDEN BURADA tanımlıydı — `async_rt/thread_channel.zig`/`thread_
/// bridge.zig`/`pool_bridge.zig` (ÇEKİRDEK `async_rt` dosyaları) SADECE
/// bunları ödünç almak İçİn BU dosyayı (dolayısıyla `std.http.Client`ı)
/// İTHAL ETMEK ZORUNDA kalıyordu — `runtime/async_rt/completion_pipe.
/// zig`ye TAŞINDI, BURADA aşağıdaki dört satır İLE (`thread_channel.zig`
/// nin KENDİ, ZATEN kanıtlanmış `dupeToNoxStr` re-export deseninin AYNISI,
/// TERS yönde) re-export EDİLİR — davranış SIFIR değişmez.
const completion_pipe = @import("../async_rt/completion_pipe.zig");
pub const makeSelfPipe = completion_pipe.makeSelfPipe;
pub const closeFd = completion_pipe.closeFd;
pub const signalSelfPipe = completion_pipe.signalSelfPipe;
pub const readSelfPipe = completion_pipe.readSelfPipe;

/// `testServeOnceDelayed`nin kasıtlı gecikmesi İçin — `time.zig`nin
/// `WinTime.Sleep`iYLE AYNI desen (`std.c.clockid_t`nin void OLMASI
/// yüzünden `nanosleep` Windows'ta kullanılamaz, bkz. o dosyanın belge
/// notu), KÜÇÜK platform yardımcılarının dosya-başına TEKRARLANMASI
/// projenin YERLEŞİK kuralıyla (bkz. `crypto.zig`/`dict.zig`nin
/// `secureRandomBuf`ı) TUTARLI.
const WinSleep = if (builtin.os.tag == .windows) struct {
    extern "kernel32" fn Sleep(ms: u32) callconv(.c) void;
} else struct {};
fn winSleep(ms: u32) void {
    if (builtin.os.tag == .windows) WinSleep.Sleep(ms);
}

/// TÜM istekler ARASINDA PAYLAŞILAN, TEMBEL ilklenen TEK bir `std.Io.Threaded`
/// — `std.Io.Threaded.init` süreç-GENELİ bir `SIGIO`/`SIGPIPE` sinyal
/// işleyicisi KURDUĞUNDAN (bkz. Zig std kaynağı, `Threaded.init`: `posix.
/// sigaction(.IO, &act, &t.old_sig_io)` — ÖNCEKİ işleyiciyi `t.old_sig_io`ya
/// KAYDEDER), HER istek İÇİN (`workerThreadFn` içinde) AYRI bir örnek
/// oluşturmak SÜREÇ-GENELİ bu işleyiciyi TEKRAR TEKRAR üzerine yazar/geri
/// yükler — bu, `zig build test`in `--listen=-` modunda (test çalıştırıcının
/// KENDİSİ, `build/protokol` G/Ç'si İÇİN `Io.Threaded.global_single_threaded`
/// adında AYNI türden SÜREÇ-GENELİ bir örnek KULLANIR, bkz. `test_runner.zig`)
/// ölçülebilir bir çakışmaya/veri yarışına yol açtığı GERÇEK bir hatayla
/// (nadir, zamanlamaya bağlı bir SIGSEGV) KEŞFEDİLDİ — bkz. nox-teknik-
/// spesifikasyon.md §3.31. Çözüm: test çalıştırıcının KENDİ deseniyle AYNI
/// ("bir kez ilklen, HİÇBİR ZAMAN deinit ETME, süreç bitince OS geri alır" —
/// `asap.zig`'in Release modu ARC havuzuyla AYNI felsefe) TEK, paylaşılan bir
/// örnek kullanmak.
const ClientIoState = enum(u8) { uninit, initializing, ready };
var g_client_io_state: std.atomic.Value(ClientIoState) = .init(.uninit);
var g_client_io_storage: std.Io.Threaded = undefined;
/// `net_dial.install` ile yamalı vtable (sınırlı DNS + bağlanma); `g_client_io_storage.io()`nun vtable'ının kopyası.
var g_client_io_vtable: std.Io.VTable = undefined;

pub fn sharedClientIo() std.Io {
    if (g_client_io_state.cmpxchgStrong(.uninit, .initializing, .acquire, .monotonic) == null) {
        // `async_limit`/`concurrent_limit` BİLİNÇLİ olarak `.nothing` —
        // `std.http.Client`in KENDİSİ `io.async`/`io.concurrent` üzerinden
        // AYRICA arka plan iş parçacıkları BAŞLATMASIN diye (bu dosyanın
        // KENDİ arka plan iş parçacığı — `workerThreadFn` — ZATEN yeterli
        // eşzamanlılığı sağlıyor; `Threaded`in KENDİ havuzuna GEREK YOK,
        // gereksiz iş parçacığı oluşturmayı ÖNLER).
        g_client_io_storage = std.Io.Threaded.init(std.heap.page_allocator, .{
            .async_limit = .nothing,
            .concurrent_limit = .nothing,
        });
        g_client_io_vtable = g_client_io_storage.io().vtable.*;
        net_dial.install(&g_client_io_vtable);
        fiber_net.install(&g_client_io_vtable);
        g_client_io_state.store(.ready, .release);
    } else {
        while (g_client_io_state.load(.acquire) != .ready) std.Thread.yield() catch {};
    }
    return .{ .userdata = &g_client_io_storage, .vtable = &g_client_io_vtable };
}

/// İstek zaman aşımı için, arka plan iş parçacığı (`workerThreadFn`) ile bekçi iş parçacığı (`watchdogThreadFn`)
/// arasında paylaşılan küçük durum. `page_allocator` ile ayrılır (rt'den bağımsız); iki taraf da işini bitirince
/// `release` çağırır, son çağıran serbest bırakır. Bekçi, süre dolunca açık soketi `shutdown` eder: bloklanmış okuma/yazma
/// hata ile döner, yani zaman aşımı GERÇEK bir bağlantı iptalidir (istek bittikten sonra süre ölçen sahte bir kontrol değil).
pub const Shared = struct {
    lock: asap.SpinLock = .{},
    /// Açık bağlantının soket tutamacı (`handle_set` iken geçerli); `lock` altında okunur/yazılır.
    handle: usize = 0,
    handle_set: bool = false,
    done: std.atomic.Value(bool) = .init(false),
    timed_out: std.atomic.Value(bool) = .init(false),
    refs: std.atomic.Value(u32) = .init(2),
    /// Akışlı istekler (`http_stream.zig`): bir işlem sürerken `true`; bekçi yalnızca bu süre içinde sayar (işlem başına boşta kalma zaman aşımı).
    armed: std.atomic.Value(bool) = .init(false),
    /// Her yeni işlemde artar; bekçi değişimi görünce sayacı sıfırlar.
    epoch: std.atomic.Value(u32) = .init(0),

    pub fn release(self: *Shared) void {
        if (self.refs.fetchSub(1, .acq_rel) == 1) std.heap.page_allocator.destroy(self);
    }

    pub fn setHandle(self: *Shared, h: usize) void {
        self.lock.lock();
        defer self.lock.unlock();
        self.handle = h;
        self.handle_set = true;
    }

    /// Bağlantı kapanmadan ÖNCE çağrılır: bekçinin kapanmış (belki yeniden kullanılmış) bir tutamaca dokunmasını önler.
    pub fn clearHandle(self: *Shared) void {
        self.lock.lock();
        defer self.lock.unlock();
        self.handle_set = false;
    }

    pub fn abortConnection(self: *Shared) void {
        self.lock.lock();
        defer self.lock.unlock();
        if (!self.handle_set) return;
        if (builtin.os.tag == .windows) {
            const w = struct {
                extern "ws2_32" fn shutdown(s: usize, how: i32) callconv(.c) i32;
            };
            _ = w.shutdown(self.handle, 2);
        } else {
            _ = std.c.shutdown(@intCast(self.handle), 2);
        }
    }
};

pub fn sleepMs(ms: u32) void {
    if (builtin.os.tag == .windows) {
        winSleep(ms);
        return;
    }
    const ts: posix.timespec = .{ .sec = @divTrunc(ms, 1000), .nsec = @as(isize, @intCast(ms % 1000)) * std.time.ns_per_ms };
    _ = std.c.nanosleep(&ts, null);
}

const WinTick = if (builtin.os.tag == .windows) struct {
    extern "kernel32" fn GetTickCount64() callconv(.c) u64;
} else struct {};

/// Gerçekten geçen süre için monoton saat (ms). Bekçiler `sleepMs(5)` çağrılarını SAYARAK süre toplamamalı: `nanosleep(5 ms)` emülatörde / yüklü bir CI
/// makinesinde 5 ms'den ÇOK uzun sürebilir (Android emülatöründe ~7 katı ölçüldü; 1,5 sn'lik zaman aşımı 10 sn sürdü), sayaç ise gerçeği yansıtmaz.
pub fn monotonicMs() u64 {
    if (builtin.os.tag == .windows) return WinTick.GetTickCount64();
    var ts: posix.timespec = undefined;
    _ = std.c.clock_gettime(.MONOTONIC, &ts);
    return @as(u64, @intCast(ts.sec)) * 1000 + @as(u64, @intCast(@divTrunc(ts.nsec, std.time.ns_per_ms)));
}

pub fn socketHandleToUsize(h: anytype) usize {
    return switch (@typeInfo(@TypeOf(h))) {
        .pointer => @intFromPtr(h),
        else => @intCast(h),
    };
}

/// Paylaşılan bekçi: zaman aşımlı TÜM istekler ve akışlar TEK iş parçacığında izlenir (eskiden her istek için ayrı bir bekçi iş parçacığı 5 ms'de bir uyanıyordu: 60 eşzamanlı
/// istek ~125 iş parçacığı ve N x 200 uyanma/sn demekti). Kayıt `Shared` payını (bekçi payı) devralır ve `done` görülünce bırakır. İş parçacığı kayıt boşalınca çıkar, yeni kayıtta yeniden açılır.
pub const WatchKind = enum { request, stream };

const WatchEntry = struct {
    shared: *Shared,
    timeout_ms: u64,
    kind: WatchKind,
    /// `request`: kayıt anı. `stream`: son işlem başlangıcı / devre dışı kalma anı (boşta zaman aşımı sayacının sıfır noktası).
    mark_ms: u64,
    last_epoch: u32,
};

pub const Watchdog = struct {
    lock: asap.SpinLock = .{},
    list: std.ArrayListUnmanaged(WatchEntry) = .empty,
    running: bool = false,

    /// `shared`ı izlemeye alır (bekçi payı devredilir). Başarısızlıkta (bellek ya da iş parçacığı yok) `false`: pay hâlâ ÇAĞIRANDADIR.
    pub fn register(self: *Watchdog, shared: *Shared, timeout_ms: u64, kind: WatchKind) bool {
        return self.registerAt(shared, timeout_ms, kind, monotonicMs(), true);
    }

    fn registerAt(self: *Watchdog, shared: *Shared, timeout_ms: u64, kind: WatchKind, now_ms: u64, spawn_thread: bool) bool {
        self.lock.lock();
        self.list.append(std.heap.page_allocator, .{
            .shared = shared,
            .timeout_ms = timeout_ms,
            .kind = kind,
            .mark_ms = now_ms,
            .last_epoch = shared.epoch.load(.acquire),
        }) catch {
            self.lock.unlock();
            return false;
        };
        const need_thread = !self.running;
        if (need_thread and spawn_thread) self.running = true;
        self.lock.unlock();
        if (need_thread and spawn_thread) {
            const th = std.Thread.spawn(.{}, loop, .{self}) catch {
                self.lock.lock();
                defer self.lock.unlock();
                self.running = false;
                // Kaydı geri al (bu çağıranın girdisi listenin SONUNDA olmayabilir: `shared` işaretçisiyle bul).
                for (self.list.items, 0..) |e, i| {
                    if (e.shared == shared) {
                        _ = self.list.swapRemove(i);
                        break;
                    }
                }
                return false;
            };
            th.detach();
        }
        return true;
    }

    fn loop(self: *Watchdog) void {
        while (true) {
            sleepMs(5);
            if (self.tick(monotonicMs())) return;
        }
    }

    /// Bir tur: biten girdileri bırakır, süresi dolanları iptal eder. Liste boşsa (iş parçacığı çıkmalı) `true`.
    fn tick(self: *Watchdog, now_ms: u64) bool {
        self.lock.lock();
        defer self.lock.unlock();
        var i: usize = 0;
        while (i < self.list.items.len) {
            const e = &self.list.items[i];
            if (e.shared.done.load(.acquire)) {
                e.shared.release();
                _ = self.list.swapRemove(i);
                continue;
            }
            switch (e.kind) {
                .request => if (now_ms -| e.mark_ms >= e.timeout_ms) {
                    e.shared.timed_out.store(true, .release);
                    // Bağlantı henüz kurulmamış olabilir (DNS/connect aşaması): tutamaç belirince sonraki turda yeniden denenir.
                    e.shared.abortConnection();
                },
                .stream => {
                    const ep = e.shared.epoch.load(.acquire);
                    if (ep != e.last_epoch) {
                        e.last_epoch = ep;
                        e.mark_ms = now_ms;
                    }
                    if (!e.shared.armed.load(.acquire)) {
                        e.mark_ms = now_ms;
                    } else if (now_ms -| e.mark_ms >= e.timeout_ms) {
                        e.shared.timed_out.store(true, .release);
                        e.shared.abortConnection();
                    }
                },
            }
            i += 1;
        }
        if (self.list.items.len == 0) {
            self.running = false;
            return true;
        }
        return false;
    }
};

pub var g_watchdog: Watchdog = .{};

const RequestCtx = struct {
    allocator: std.mem.Allocator,
    url: [:0]const u8,
    method: std.http.Method,
    body: ?[]const u8,
    /// Giden istek başlıkları — çağıranın (Nox tarafının) `dict[str, str]`
    /// argümanından KOPYALANDI (bkz. `copyHeaders`), arka plan iş parçacığı
    /// çalışırken orijinal Nox dict'i/string'leri serbest bırakılsa/
    /// değişse BİLE GÜVENLİDİR.
    request_headers: []const std.http.Header,
    write_fd: posix.fd_t,

    /// > 0 ise bekçi iş parçacığı bu süre (ms) dolunca bağlantıyı iptal eder (bkz. `Shared`); DNS + bağlanma aşaması da aynı süreyle sınırlıdır (`net_dial.zig`).
    shared: ?*Shared = null,
    timeout_ms: u64 = 0,
    /// Boş değilse (v2.1.195): ad ÇÖZÜMLENMEDEN bu IP'ye bağlanılır (TLS adı/sertifikası yine URL'deki ana makine adına karşı doğrulanır). Sabitlenmiş istek havuzu, HTTP/3'ü ve vekili kullanmaz.
    connect_ip: []const u8 = "",
    /// Boş değilse (v2.1.195, Nova 22): HTTPS sunucu sertifikası sistem deposu YERİNE yalnızca bu PEM dosyasındaki CA'lara karşı doğrulanır (özel/kurumsal CA, yerel TLS testi). Doğrulama kapatılmaz.
    ca_file: []const u8 = "",
    /// Boş değilse (v2.2.1) istek bu istemciye özel havuzdan geçer (`nox.http.Pool`); ctx bir başvuru tutar, işçi bitince bırakır.
    pool: ?*PoolState = null,

    status: u16 = 0,
    response_body: []u8 = &.{},
    response_headers: []std.http.Header = &.{},
    failed: bool = false,
    /// `failed` iken: 1 = zaman aşımı, 2 = diğer (DNS/bağlantı/protokol/gövde okuma).
    err_kind: u8 = 0,

    fn destroyOwned(self: *RequestCtx) void {
        // İşçi hiç başlamadan düşen yollar özel havuz başvurusunu burada bırakır (işçi başladıysa `ctx.pool` zaten null).
        if (self.pool) |pl| {
            self.pool = null;
            poolRelease(pl);
        }
        self.allocator.free(self.url);
        if (self.connect_ip.len > 0) self.allocator.free(self.connect_ip);
        if (self.ca_file.len > 0) self.allocator.free(self.ca_file);
        if (self.body) |b| self.allocator.free(b);
        for (self.request_headers) |h| {
            self.allocator.free(h.name);
            self.allocator.free(h.value);
        }
        if (self.request_headers.len > 0) self.allocator.free(self.request_headers);
    }
};

/// Süreç-genelinde TEK paylaşılan CA paketi. Eskiden her `std.http.Client` (yani her istek) HTTPS'te sistem sertifika deposunu yeniden okuyup ayrıştırıyordu (macOS'ta Keychain ~20 ms/istek):
/// iş parçacığı yolunda paralel çalıştığı için gizliydi, istekler fiber'da zamanlayıcı iş parçacığında seri çalışınca 60 eşzamanlı HTTPS isteği 470 ms yerine 1500 ms sürdü. Paket bir kez
/// yüklenir (Go'nun sistem kök sertifikalarını bir kez okumasıyla aynı: yeni bir sistem kökü için süreç yeniden başlar), sonra salt okunur paylaşılır. Yükleme başarısız olursa istemci
/// kendi yoluna düşer (aynı hata). Bellek `page_allocator`dan alınır ve süreç ömrü boyunca tutulur.
const SharedCa = struct {
    lock: asap.SpinLock = .{},
    ready: std.atomic.Value(bool) = .init(false),
    bundle: std.crypto.Certificate.Bundle = .empty,
};
var g_shared_ca: SharedCa = .{};

fn loadSharedCa(io: std.Io) bool {
    if (g_shared_ca.ready.load(.acquire)) return true;
    g_shared_ca.lock.lock();
    defer g_shared_ca.lock.unlock();
    if (g_shared_ca.ready.load(.acquire)) return true;
    var bundle: std.crypto.Certificate.Bundle = .empty;
    const now = std.Io.Clock.real.now(io);
    const ok = if (comptime builtin.os.tag == .ios) blk: {
        const apple_roots = @import("apple_roots.zig");
        break :blk apple_roots.fill(&bundle, std.heap.page_allocator, io, now);
    } else blk: {
        bundle.rescan(std.heap.page_allocator, io, now) catch break :blk false;
        break :blk true;
    };
    if (!ok) {
        bundle.deinit(std.heap.page_allocator);
        return false;
    }
    g_shared_ca.bundle = bundle;
    g_shared_ca.ready.store(true, .release);
    return true;
}

/// HTTPS isteği için `client`e paylaşılan CA paketini ÖDÜNÇ verir (sahiplik geçmez) ve geçerlilik denetimi için güncel zamanı yazar. `false`: paket yüklenemedi, istemci kendi yoluna düşer.
/// `client.deinit()`ten ÖNCE `releaseSharedCa` çağrılmalıdır (aksi halde `deinit` paylaşılan belleği serbest bırakırdı).
pub fn adoptSharedCa(client: *std.http.Client) bool {
    if (!loadSharedCa(client.io)) return false;
    client.ca_bundle = g_shared_ca.bundle;
    client.now = std.Io.Clock.real.now(client.io);
    return true;
}

pub fn releaseSharedCa(client: *std.http.Client) void {
    // Paylaşılan paketi istemciden ayır: `Client.deinit` `ca_bundle`ı serbest bırakır. Paket paylaşılmadıysa (yükleme başarısız / HTTP) bu zaten boştur ya da istemcinin kendi paketidir.
    if (g_shared_ca.ready.load(.acquire) and client.ca_bundle.bytes.items.ptr == g_shared_ca.bundle.bytes.items.ptr) client.ca_bundle = .empty;
}

/// `noxc run --sandbox` ağı kapalı başlatır (ADR-010) ve `NOX_SANDBOX_NO_NET=1` ayarlar. İşletim sistemi `connect`i zaten reddeder, ama
/// Zig'in `std.Io` katmanı beklenmeyen `EPERM`i programcı hatası sayıp süreci düşürür; bu denetim reddi temiz bir bağlantı hatasına çevirir.
pub fn networkDenied() bool {
    if (builtin.os.tag == .freestanding) return false;
    const v = std.c.getenv("NOX_SANDBOX_NO_NET") orelse return false;
    return v[0] == '1';
}

/// `tls`/`websocket`/`smtp` ham TCP bağlantısı. DNS + bağlanma `CONNECT_TIMEOUT_MS` ile sınırlıdır (`net_dial.zig`): çözülemeyen ad ya da cevap vermeyen adres işletim
/// sisteminin dakikalık süresini beklemez. IPv4/IPv6, `[::1]` literal'i ve Android dahil tüm hosted hedeflerde aynı çözümleme.
pub const CONNECT_TIMEOUT_MS: u64 = 30_000;

pub fn connectTcp(io: std.Io, host: []const u8, port: u16) !std.Io.net.Stream {
    if (networkDenied()) return error.AccessDenied;
    const host_name = try std.Io.net.HostName.init(if (host.len >= 2 and host[0] == '[' and host[host.len - 1] == ']') host[1 .. host.len - 1] else host);
    net_dial.begin(CONNECT_TIMEOUT_MS);
    defer net_dial.end();
    return host_name.connect(io, port, .{ .mode = .stream });
}

/// `connectTcp` + sabit IP (v2.2.1): ad ÇÖZÜMLENMEZ, bağlantı `ip` literal'ine kurulur (`net_dial.Pin`); çağıran TLS sunucu adını/sertifikasını `host`a karşı doğrular (SSRF / DNS-rebinding savunması).
pub fn connectTcpPinned(io: std.Io, host: []const u8, port: u16, ip: []const u8) !std.Io.net.Stream {
    const pin: net_dial.Pin = .{ .ip = ip };
    net_dial.setPin(&pin);
    defer net_dial.setPin(null);
    return connectTcp(io, host, port);
}

test "connectTcp fails on a closed local port" {
    const connected = connectTcp(std.testing.io, "127.0.0.1", 1);
    if (connected) |stream| {
        stream.close(std.testing.io);
        return error.UnexpectedConnect;
    } else |_| {}
}

/// Sunucu Content-Length/chunked gövdesini tamamlamadan bağlantıyı kapattı mı? `std.http` bunu temiz bir gövde sonundan ayırmaz;
/// bağlantı durumundan anlaşılır. Gövdesi olmayan yanıtlar (HEAD, 1xx/204/304) Content-Length taşısa da eksik sayılmaz.
pub fn responseBodyTruncated(req: *std.http.Client.Request, method: std.http.Method, status: std.http.Status) bool {
    if (method == .HEAD) return false;
    switch (status) {
        .no_content, .not_modified => return false,
        else => if (@intFromEnum(status) < 200) return false,
    }
    // gzip/deflate: sıkıştırma çözücü kendi akışının sonunda durur, taşıma katmanının son `0\r\n\r\n` parçası (ya da artık baytlar) henüz okunmamış olabilir.
    // Önce taşıma okuyucusu boşaltılır; bağlantı GERÇEKTEN kesildiyse durum yine "kalan" olarak kalır.
    switch (req.reader.state) {
        .body_remaining_content_length, .body_remaining_chunk_len => _ = req.reader.interface.discardRemaining() catch 0,
        else => {},
    }
    return switch (req.reader.state) {
        .body_remaining_content_length, .body_remaining_chunk_len => true,
        else => false,
    };
}

// ---- Giden istek bağlantı havuzu (v2.0.126, spec §3.331) ----
//
// Eskiden her istek kendi `std.http.Client`ini kurup bitince kapatıyordu: aynı sunucuya art arda istekler her seferinde yeni TCP (HTTPS'te ayrıca TLS) el sıkışması öderdi. Artık süreç-genelinde TEK
// paylaşılan istemci (ve std'nin iş parçacığı güvenli `ConnectionPool`u) kullanılır: biten isteğin bağlantısı boşta havuza döner, sonraki istek (hangi fiber/iş parçacığından olursa olsun) onu devralır.
// Boşta bağlantı, sunucu tarafından kapatılmış olabilir: bu, std'de denetlenmez, o yüzden (1) her istekten önce eşleşen boşta bağlantılar `poll` ile yoklanır (okunabilir = veri/EOF/hata → at) ve
// (2) yine de bir yarış kaybedilirse, yeniden kullanılmış bağlantıda ve yanıt başlığı gelmeden başarısız olan İDEMPOTENT bir istek (GET/HEAD/OPTIONS/PUT/DELETE/TRACE) bir kez, boşta bağlantılar
// atılarak taze bağlantıyla yeniden denenir (POST/PATCH asla yeniden denenmez). `size == 0` havuzu kapatır (eski davranış: istek başına istemci).
const PoolState = struct {
    lock: asap.SpinLock = .{},
    ready: bool = false,
    ca_tried: bool = false,
    now_refreshed_ms: u64 = 0,
    client: std.http.Client = undefined,
    /// Boşta bağlantının ilk görüldüğü an (bağlantı ADRESİ → ms). Yalnızca std havuz mutex'i (`connection_pool.mutex`) altında okunur/yazılır; anahtarlar asla dereference edilmez.
    idle_since: std.AutoHashMapUnmanaged(usize, u64) = .empty,
    /// Vekil ortam değişkenleri havuz kurulurken bir kez okunur (`applyProxyEnv`); `NO_PROXY` listesi (c_allocator, süreç ömrü).
    no_proxy: []const u8 = "",
    /// `nox.http.Pool` (v2.2.1): istemciye özel havuz. `custom == false` süreç-geneli `g_pool`dur (boyut/ömür `g_pool_size`/`g_pool_idle_timeout_ms`, temizleyici iş parçacığı vardır).
    /// Özel havuzun kendi `std.http.Client`ı, boyutu ve boşta ömrü vardır; yaş taraması istek anında (temizleyici iş parçacığı yok) ve `close`ta yapılır.
    custom: bool = false,
    size: usize = 0,
    idle_timeout_ms: u64 = 0,
    /// Havuz + uçuştaki istekler: son bırakan (`close` dahil) yok eder.
    refs: std.atomic.Value(u32) = .init(1),
    closed: std.atomic.Value(bool) = .init(false),
};
var g_pool: PoolState = .{};
var g_pool_size: std.atomic.Value(usize) = .init(32);
/// Boşta bağlantı ömrü (ms); 0 = sınırsız. Go'nun `DefaultTransport.IdleConnTimeout` değeriyle aynı varsayılan.
var g_pool_idle_timeout_ms: std.atomic.Value(u64) = .init(90_000);
var g_reaper_running: std.atomic.Value(bool) = .init(false);
const POOL_MAX_SIZE: usize = 1024;
/// std `Client.now`ı (sertifika geçerlilik denetimi) yalnızca ilk HTTPS isteğinde yazar; uzun ömürlü istemcide bayatlamaması için bu aralıkta yenilenir.
const POOL_NOW_REFRESH_MS: u64 = 10 * 60 * 1000;

/// `HTTP_PROXY`/`HTTPS_PROXY`/`ALL_PROXY` (küçük harfli karşılıkları dahil) ortam değişkenlerinden istemcinin vekillerini kurar (std `initDefaultProxies`). wasm'da ortam
/// değişkeni okunmaz (vekil yok); Windows'ta (v2.1.147) POSIX ile aynı okunur.
fn applyProxyEnv(client: *std.http.Client, arena: std.mem.Allocator) void {
    if (comptime builtin.os.tag == .wasi or builtin.os.tag == .freestanding) return;
    var map = std.process.Environ.Map.init(arena);
    const names = [_][:0]const u8{ "http_proxy", "HTTP_PROXY", "https_proxy", "HTTPS_PROXY", "all_proxy", "ALL_PROXY" };
    for (names) |n| {
        if (std.c.getenv(n.ptr)) |v| map.put(n, std.mem.span(v)) catch {};
    }
    client.initDefaultProxies(arena, &map) catch {};
    // `http://` hedefleri için standart "forward proxy" biçimi (mutlak-URI): std'nin önce-CONNECT-sonra-geri-düş yolu kullanılmaz (CONNECT reddedilince sessizce kalıcı olarak kapanıp paylaşılan
    // `Proxy` nesnesini iş parçacıkları arasında yazıyordu). `https://` hedefleri `net_dial.Tunnel` ile kendi CONNECT tünelimizden geçer, std'nin HTTPS vekil yoluna HİÇ girmez.
    if (client.http_proxy) |hp| hp.supports_connect = false;
}

fn noProxyEnv() ?[]const u8 {
    if (comptime builtin.os.tag == .wasi or builtin.os.tag == .freestanding) return null;
    if (std.c.getenv("NO_PROXY")) |v| return std.mem.span(v);
    if (std.c.getenv("no_proxy")) |v| return std.mem.span(v);
    return null;
}

/// `NO_PROXY` (virgül/boşlukla ayrılmış): `*` hepsi, `example.com` kendisi ve alt alanları, `.example.com` yalnızca alt alanlar, `host:port` portu yok sayar. IP aralıkları (CIDR) desteklenmez; tam IP eşleşir.
fn noProxyMatches(list: []const u8, host: []const u8) bool {
    var it = std.mem.tokenizeAny(u8, list, ", \t");
    while (it.next()) |raw| {
        var e: []const u8 = raw;
        if (std.mem.eql(u8, e, "*")) return true;
        if (std.mem.lastIndexOfScalar(u8, e, ':')) |ci| {
            const port = e[ci + 1 ..];
            var digits = port.len > 0;
            for (port) |ch| digits = digits and ch >= '0' and ch <= '9';
            if (digits and std.mem.indexOfScalar(u8, e, ']') == null) e = e[0..ci];
        }
        if (e.len > 0 and e[0] == '.') e = e[1..];
        if (e.len == 0) continue;
        if (std.ascii.eqlIgnoreCase(host, e)) return true;
        if (host.len > e.len and host[host.len - e.len - 1] == '.' and std.ascii.eqlIgnoreCase(host[host.len - e.len ..], e)) return true;
    }
    return false;
}

fn poolClientFor(ps: *PoolState, io: std.Io, https: bool) error{CaUnavailable}!*std.http.Client {
    ps.lock.lock();
    defer ps.lock.unlock();
    if (!ps.ready) {
        ps.client = .{ .allocator = std.heap.c_allocator, .io = io };
        ps.client.connection_pool.free_size = if (ps.custom) ps.size else g_pool_size.load(.monotonic);
        // Vekil ayarları süreç ömrü boyunca tutulur (arena asla serbest bırakılmaz); ortam değişkenleri ilk havuzlu istekte okunur, sonraki değişiklikler yok sayılır.
        if (std.heap.c_allocator.create(std.heap.ArenaAllocator) catch null) |pa| {
            pa.* = std.heap.ArenaAllocator.init(std.heap.c_allocator);
            applyProxyEnv(&ps.client, pa.allocator());
        }
        ps.no_proxy = if (noProxyEnv()) |v| (std.heap.c_allocator.dupe(u8, v) catch "") else "";
        ps.ready = true;
    }
    const c = &ps.client;
    if (https) {
        const now_ms = monotonicMs();
        if (!ps.ca_tried) {
            // Paylaşılan sistem CA paketini bir kez ödünç ver (asla `deinit` edilmez). Yüklenemezse iOS'ta istek başarısız olur, diğerlerinde std kendi paketini yükler.
            if (!adoptSharedCa(c) and builtin.os.tag == .ios) return error.CaUnavailable;
            ps.ca_tried = true;
            ps.now_refreshed_ms = now_ms;
        } else if (c.now != null and now_ms -| ps.now_refreshed_ms >= POOL_NOW_REFRESH_MS) {
            c.ca_bundle_lock.lockUncancelable(io);
            c.now = std.Io.Clock.real.now(io);
            c.ca_bundle_lock.unlock(io);
            ps.now_refreshed_ms = now_ms;
        }
    }
    return c;
}

/// Boşta bir bağlantı güvenilir mi değil mi: soket okunabilir (karşı taraf kapattı/veri gönderdi/hata) ise güvenilmezdir. Windows/wasm'da yoklama yapılmaz (yeniden deneme yedeği vardır).
fn idleSocketDead(c: *std.http.Client.Connection) bool {
    if (comptime builtin.os.tag == .windows or builtin.os.tag == .wasi or builtin.os.tag == .freestanding) return false;
    var pfd = [1]posix.pollfd{.{ .fd = c.stream_reader.stream.socket.handle, .events = posix.POLL.IN, .revents = 0 }};
    const rc = std.c.poll(&pfd, 1, 0);
    return rc > 0;
}

/// `uri`nin sunucusuna ait boşta bağlantıları sondan başa (std `findConnection` en son bırakılanı seçer) yoklar: ölü olanları (ya da `force_all` ise hepsini) kapatır, ilk canlı eşleşmede durur — bu isteğin
/// kullanacağı bağlantı odur; daha eskileri ona ihtiyaç olunca yoklanır (istek başına tek `poll`, havuz büyüklüğünden bağımsız). Dönüş: bu istek için canlı, yeniden kullanılabilir bir boşta bağlantı var mı.
fn prunePool(ps: *PoolState, client: *std.http.Client, uri: std.Uri, https: bool, force_all: bool) bool {
    var host_buf: [std.Io.net.HostName.max_len]u8 = undefined;
    const host = uri.getHost(&host_buf) catch return false;
    const protocol: std.http.Client.Protocol = if (https) .tls else .plain;
    const port: u16 = uri.port orelse (if (https) @as(u16, 443) else @as(u16, 80));
    const io = client.io;
    const pool = &client.connection_pool;
    pool.mutex.lockUncancelable(io);
    defer pool.mutex.unlock(io);
    var node = pool.free.last;
    while (node) |n| {
        node = n.prev;
        const c: *std.http.Client.Connection = @alignCast(@fieldParentPtr("pool_node", n));
        if (c.protocol != protocol or c.port != port or !c.host().eql(host)) continue;
        if (force_all or idleSocketDead(c)) {
            pool.free.remove(n);
            pool.free_len -= 1;
            _ = ps.idle_since.remove(@intFromPtr(c));
            c.destroy(io);
        } else {
            // Bu bağlantı şimdi kullanılacak: yaş damgası silinir (yeniden bırakıldığında taze görülsün).
            _ = ps.idle_since.remove(@intFromPtr(c));
            return true;
        }
    }
    return false;
}

/// `pool.mutex` altında: (1) artık boşta olmayan bağlantıların damgalarını siler, (2) ilk kez görülen boşta bağlantılara damga vurur, (3) `timeout_ms`i aşan boşta bağlantıları kapatır.
/// Damga "ilk görülme" anıdır: temizleyici ≤ aralık kadar geç görebilir, yani yaş en fazla bir aralık eksik tahmin edilir (fazla DEĞİL: bağlantı erken kapatılmaz).
fn sweepIdleLocked(ps: *PoolState, pool: *std.http.Client.ConnectionPool, io: std.Io, now_ms: u64, timeout_ms: u64) void {
    // Boşta olmayanları ele: damga tablosunu bir "görüldü" kümesiyle karşılaştır.
    var seen: std.AutoHashMapUnmanaged(usize, void) = .empty;
    defer seen.deinit(std.heap.c_allocator);
    var node = pool.free.first;
    while (node) |n| {
        node = n.next;
        const c: *std.http.Client.Connection = @alignCast(@fieldParentPtr("pool_node", n));
        const key = @intFromPtr(c);
        if (ps.idle_since.get(key)) |since| {
            if (timeout_ms != 0 and now_ms -| since >= timeout_ms) {
                pool.free.remove(n);
                pool.free_len -= 1;
                _ = ps.idle_since.remove(key);
                c.destroy(io);
                continue;
            }
        } else {
            ps.idle_since.put(std.heap.c_allocator, key, now_ms) catch {};
        }
        seen.put(std.heap.c_allocator, key, {}) catch {};
    }
    var it = ps.idle_since.keyIterator();
    var stale: std.ArrayListUnmanaged(usize) = .empty;
    defer stale.deinit(std.heap.c_allocator);
    while (it.next()) |k| if (!seen.contains(k.*)) stale.append(std.heap.c_allocator, k.*) catch {};
    for (stale.items) |k| _ = ps.idle_since.remove(k);
}

/// Temizleyici iş parçacığı: havuzda boşta bağlantı oldukça yaşa göre eskileri kapatır; havuz 5 sn boş kalınca çıkar (sonraki istek gerekirse yeniden başlatır).
fn reaperLoop() void {
    var empty_ms: u64 = 0;
    while (true) {
        const timeout = g_pool_idle_timeout_ms.load(.monotonic);
        const interval: u64 = if (timeout == 0) 1000 else std.math.clamp(timeout / 4, 50, 1000);
        sleepMs(@intCast(interval));
        g_pool.lock.lock();
        const ready = g_pool.ready;
        g_pool.lock.unlock();
        if (!ready) continue;
        const io = g_pool.client.io;
        const pool = &g_pool.client.connection_pool;
        pool.mutex.lockUncancelable(io);
        sweepIdleLocked(&g_pool, pool, io, monotonicMs(), timeout);
        const idle = pool.free_len;
        pool.mutex.unlock(io);
        if (idle == 0) {
            empty_ms += interval;
            if (empty_ms >= 5000) {
                g_reaper_running.store(false, .release);
                // Bu arada bir istek bağlantı bıraktıysa (ve yeni temizleyici başlatmadıysa) devam et.
                if (g_pool.client.connection_pool.free_len > 0 and !g_reaper_running.swap(true, .acq_rel)) {
                    empty_ms = 0;
                    continue;
                }
                return;
            }
        } else empty_ms = 0;
    }
}

/// Havuzda (ipucu olarak, kilitsiz okunan) boşta bağlantı varsa ve yaş sınırı açıksa temizleyiciyi başlatır.
fn ensureReaper() void {
    if (g_pool_idle_timeout_ms.load(.monotonic) == 0) return;
    if (!g_pool.ready or g_pool.client.connection_pool.free_len == 0) return;
    if (g_reaper_running.swap(true, .acq_rel)) return;
    const th = std.Thread.spawn(.{}, reaperLoop, .{}) catch {
        g_reaper_running.store(false, .release);
        return;
    };
    th.detach();
}

/// Boşta havuzu `new_size` bağlantıya indirir (en eskiler kapanır) ve üst sınırı ayarlar.
fn resizePool(new_size: usize) void {
    g_pool_size.store(new_size, .monotonic);
    if (new_size == 0) h3_client.poolClear();
    g_pool.lock.lock();
    defer g_pool.lock.unlock();
    if (!g_pool.ready) return;
    const io = g_pool.client.io;
    const pool = &g_pool.client.connection_pool;
    pool.mutex.lockUncancelable(io);
    defer pool.mutex.unlock(io);
    while (pool.free_len > new_size) {
        const n = pool.free.popFirst() orelse break;
        pool.free_len -= 1;
        const c: *std.http.Client.Connection = @alignCast(@fieldParentPtr("pool_node", n));
        c.destroy(io);
    }
    pool.free_size = new_size;
}

/// `nox.http.client_pool(max_idle)`: süreç-geneli boşta bağlantı üst sınırı; 0 havuzu kapatır (boştakiler hemen kapanır, sonraki istekler istek başına istemciyle yapılır).
export fn nox_http_client_pool_set_raw(max_idle: i64) callconv(.c) void {
    const n: usize = if (max_idle < 0) 0 else @min(@as(usize, @intCast(max_idle)), POOL_MAX_SIZE);
    resizePool(n);
}

/// `nox.http.client_pool(.., idle_timeout_ms)`: boşta bağlantı ömrü (0 = sınırsız). Yeni değer bir sonraki taramada uygulanır.
export fn nox_http_client_pool_idle_timeout_raw(ms: i64) callconv(.c) void {
    g_pool_idle_timeout_ms.store(if (ms < 0) 0 else @intCast(ms), .monotonic);
}

/// Şu an havuzda bekleyen boşta bağlantı sayısı (`nox.http.client_idle_connections()`).
export fn nox_http_client_pool_idle_raw() callconv(.c) i64 {
    g_pool.lock.lock();
    defer g_pool.lock.unlock();
    if (!g_pool.ready) return 0;
    const io = g_pool.client.io;
    const pool = &g_pool.client.connection_pool;
    pool.mutex.lockUncancelable(io);
    defer pool.mutex.unlock(io);
    return @intCast(pool.free_len);
}

// ---- `nox.http.Pool`: istemciye özel bağlantı havuzu (v2.2.1) -------------------------------------------------------------------------------------------

fn poolRelease(ps: *PoolState) void {
    if (ps.refs.fetchSub(1, .acq_rel) != 1) return;
    // Son başvuru: boşta bağlantıları kapat ve belleği geri ver.
    ps.lock.lock();
    const was_ready = ps.ready;
    ps.lock.unlock();
    if (was_ready) {
        releaseSharedCa(&ps.client);
        ps.client.deinit();
        ps.idle_since.deinit(std.heap.c_allocator);
        if (ps.no_proxy.len > 0) std.heap.c_allocator.free(ps.no_proxy);
    }
    std.heap.c_allocator.destroy(ps);
}

/// `nox.http.new_pool(max_idle, idle_timeout_ms)`: kendi bağlantı havuzu olan bir `Pool` (süreç-geneli havuzdan AYRI: bağlantılar paylaşılmaz). `max_idle` 0..1024; `idle_timeout_ms` 0 = sınırsız.
export fn nox_http_pool_new_raw(max_idle: i64, idle_timeout_ms: i64) callconv(.c) ?*anyopaque {
    const ps = std.heap.c_allocator.create(PoolState) catch return null;
    ps.* = .{
        .custom = true,
        .size = if (max_idle < 0) 0 else @min(@as(usize, @intCast(max_idle)), POOL_MAX_SIZE),
        .idle_timeout_ms = if (idle_timeout_ms < 0) 0 else @intCast(idle_timeout_ms),
    };
    return ps;
}

/// Havuzu kapatır: boştaki bağlantılar hemen, uçuştaki istekler bittiğinde kapanır; bundan sonra bu havuzla yapılan istekler başarısız olur. İkinci çağrı etkisizdir.
export fn nox_http_pool_close_raw(h: ?*anyopaque) callconv(.c) void {
    const ps: *PoolState = @ptrCast(@alignCast(h orelse return));
    if (ps.closed.swap(true, .acq_rel)) return;
    ps.lock.lock();
    if (ps.ready) {
        const io = ps.client.io;
        const pool = &ps.client.connection_pool;
        pool.mutex.lockUncancelable(io);
        while (pool.free.popFirst()) |n| {
            pool.free_len -= 1;
            const c: *std.http.Client.Connection = @alignCast(@fieldParentPtr("pool_node", n));
            c.destroy(io);
        }
        pool.mutex.unlock(io);
    }
    ps.lock.unlock();
    poolRelease(ps);
}

export fn nox_http_is_null_ptr(p: ?*anyopaque) callconv(.c) i64 {
    return if (p == null) 1 else 0;
}

/// Bu havuzda şu an bekleyen boşta bağlantı sayısı.
export fn nox_http_pool_idle_raw(h: ?*anyopaque) callconv(.c) i64 {
    const ps: *PoolState = @ptrCast(@alignCast(h orelse return 0));
    ps.lock.lock();
    defer ps.lock.unlock();
    if (!ps.ready) return 0;
    const io = ps.client.io;
    const pool = &ps.client.connection_pool;
    pool.mutex.lockUncancelable(io);
    defer pool.mutex.unlock(io);
    return @intCast(pool.free_len);
}

/// Yeniden deneme güvenli mi: yeniden kullanılmış bir bağlantıda, ilk denemede, zaman aşımı olmadan, idempotent bir yöntemle.
fn canRetryOnStale(ctx: *RequestCtx, reused: bool, attempt: u8) bool {
    if (!reused or attempt != 0) return false;
    if (ctx.shared) |sh| if (sh.timed_out.load(.acquire)) return false;
    return switch (ctx.method) {
        .GET, .HEAD, .OPTIONS, .PUT, .DELETE, .TRACE => true,
        else => false,
    };
}

// ---- HTTP/3 (Alt-Svc ile keşif, v2.1.116, spec §3.456) ----------------------------------------------------------------------------------------------------

/// `nox.http.set_http3(True)` istemciyi de açar: bir `https` kaynağı yanıtında `alt-svc: h3=":port"` bildirirse sonraki istekler (tarayıcı gibi) HTTP/3 ile denenir; olmazsa TCP'ye düşülür.
pub var g_client_h3: std.atomic.Value(u8) = .init(0);

const ALT_MAX: usize = 32;
const AltEntry = struct {
    used: bool = false,
    host: [96]u8 = undefined,
    host_len: u8 = 0,
    origin_port: u16 = 0,
    h3_port: u16 = 0,
    expires_ms: i64 = 0,
};
var g_alt: [ALT_MAX]AltEntry = @splat(.{});
var g_alt_lock: asap.SpinLock = .{};

fn nowMs() i64 {
    return @intCast(monotonicMs());
}

fn altFind(host: []const u8, origin_port: u16) ?*AltEntry {
    for (&g_alt) |*e| {
        if (e.used and e.origin_port == origin_port and std.ascii.eqlIgnoreCase(e.host[0..e.host_len], host)) return e;
    }
    return null;
}

/// `alt-svc` başlık değerini işler: `clear` kaydı siler; `h3=":port"[; ma=saniye]` kaydeder (ana makine boş olmalı: başka ana makineye yönlendirme yok sayılır).
pub fn altSvcRecord(host: []const u8, origin_port: u16, value: []const u8) void {
    if (host.len == 0 or host.len > 96) return;
    g_alt_lock.lock();
    defer g_alt_lock.unlock();
    if (std.mem.eql(u8, std.mem.trim(u8, value, " \t"), "clear")) {
        if (altFind(host, origin_port)) |e| e.used = false;
        return;
    }
    var it = std.mem.splitScalar(u8, value, ',');
    while (it.next()) |raw| {
        const alt = std.mem.trim(u8, raw, " \t");
        if (!std.mem.startsWith(u8, alt, "h3=\"")) continue; // yalnızca RFC 9114 `h3` (taslak sürümleri değil)
        const rest = alt[4..];
        const q = std.mem.indexOfScalar(u8, rest, '"') orelse continue;
        const auth = rest[0..q];
        if (auth.len < 2 or auth[0] != ':') continue; // yalnızca aynı ana makine (":port")
        const port = std.fmt.parseInt(u16, auth[1..], 10) catch continue;
        var ma: i64 = 86400;
        if (std.mem.indexOf(u8, rest[q..], "ma=")) |mi| {
            const tail = rest[q + mi + 3 ..];
            var end: usize = 0;
            while (end < tail.len and std.ascii.isDigit(tail[end])) end += 1;
            ma = std.fmt.parseInt(i64, tail[0..end], 10) catch 86400;
        }
        ma = @min(ma, 86400);
        if (ma <= 0) {
            if (altFind(host, origin_port)) |e| e.used = false;
            return;
        }
        const slot: *AltEntry = altFind(host, origin_port) orelse blk: {
            var oldest: *AltEntry = &g_alt[0];
            for (&g_alt) |*e| {
                if (!e.used) break :blk e;
                if (e.expires_ms < oldest.expires_ms) oldest = e;
            }
            break :blk oldest;
        };
        slot.* = .{ .used = true, .host_len = @intCast(host.len), .origin_port = origin_port, .h3_port = port, .expires_ms = nowMs() + ma * 1000 };
        @memcpy(slot.host[0..host.len], host);
        return;
    }
}

/// Bu kaynak için geçerli bir HTTP/3 duyurusu varsa UDP portunu döner.
pub fn altSvcLookup(host: []const u8, origin_port: u16) ?u16 {
    g_alt_lock.lock();
    defer g_alt_lock.unlock();
    const e = altFind(host, origin_port) orelse return null;
    if (e.expires_ms <= nowMs()) {
        e.used = false;
        return null;
    }
    return e.h3_port;
}

pub fn altSvcForget(host: []const u8, origin_port: u16) void {
    g_alt_lock.lock();
    defer g_alt_lock.unlock();
    if (altFind(host, origin_port)) |e| e.used = false;
}

fn proxyConfigured() bool {
    const names = [_][*:0]const u8{ "HTTPS_PROXY", "https_proxy", "ALL_PROXY", "all_proxy" };
    for (names) |n| if (std.c.getenv(n)) |v| if (std.mem.span(v).len > 0) return true;
    return false;
}

/// HTTP/3 denemesi: `true` ise istek HTTP/3 ile bitti (başarıyla ya da `ctx.failed` ile); `false` ise TCP yoluna düşülmelidir (hiçbir bayt gönderilmedi).
fn tryH3(ctx: *RequestCtx, uri: std.Uri, host: []const u8, origin_port: u16, h3_port: u16) bool {
    if (proxyConfigured()) return false;
    var path_buf: [4096]u8 = undefined;
    var w: std.Io.Writer = .fixed(&path_buf);
    uri.path.formatPath(&w) catch return false;
    if (uri.query) |q| {
        w.writeByte('?') catch return false;
        q.formatQuery(&w) catch return false;
    }
    var path: []const u8 = w.buffered();
    if (path.len == 0) path = "/";
    var auth_buf: [160]u8 = undefined;
    const bracket = std.mem.indexOfScalar(u8, host, ':') != null; // IPv6 literal: [::1]
    const authority = if (origin_port == 443 and !bracket)
        host
    else if (origin_port == 443)
        (std.fmt.bufPrint(&auth_buf, "[{s}]", .{host}) catch return false)
    else if (bracket)
        (std.fmt.bufPrint(&auth_buf, "[{s}]:{d}", .{ host, origin_port }) catch return false)
    else
        (std.fmt.bufPrint(&auth_buf, "{s}:{d}", .{ host, origin_port }) catch return false);
    const hdrs: []const h3_client.Header = @ptrCast(ctx.request_headers);
    const outcome = h3_client.request(ctx.allocator, host, h3_port, authority, @tagName(ctx.method), path, hdrs, ctx.body, @intCast(@min(ctx.timeout_ms, std.math.maxInt(u32))), g_pool_size.load(.monotonic));
    switch (outcome) {
        .fallback => {
            altSvcForget(host, origin_port);
            return false;
        },
        .failed => {
            ctx.failed = true;
            return true;
        },
        .done => |r| {
            ctx.status = r.status;
            ctx.response_headers = @ptrCast(r.headers);
            ctx.response_body = r.body;
            return true;
        },
    }
}

fn workerThreadFn(ctx: *RequestCtx) void {
    // `write_fd` BURADA (fonksiyon GİRİŞİNDE) YEREL bir değişkene
    // KOPYALANIR — GERÇEK bir yarış durumu (Linux/x86-64 CI'de bir
    // segfault olarak GÖZLEMLENDİ) `ctx.write_fd`nin AŞAĞIDAKİ `defer`
    // İÇİNDE DOĞRUDAN okunmasından kaynaklanıyordu: `write()` TAMAMLANIR
    // TAMAMLANMAZ ÇAĞIRAN taraf (`doRequest`, pipe'ı OKUYAN) UYANIR ve
    // `ctx`yi (`gpa.destroy(ctx)` İLE, `rt` yıkıldığında) SERBEST
    // BIRAKABİLİR — TAM O SIRADA BU `defer` HÂLÂ `close(ctx.write_fd)`
    // İÇİN `ctx`yi DEREFERANS ETMEYE ÇALIŞIYORSA, ARTIK SERBEST BIRAKILMIŞ
    // belleği OKUR (KULLANIM-SONRASI-SERBEST). Yerel kopya, sinyal
    // YAZILDIKTAN SONRA `ctx`ye HİÇ dokunulmamasını GARANTİ eder.
    const write_fd = ctx.write_fd;
    defer {
        signalSelfPipe(write_fd);
        closeFd(write_fd);
    }
    // Bu defer, yukarıdakinden ÖNCE çalışır (LIFO): sinyalden sonra `ctx`ye dokunulmaz.
    defer {
        const sh = ctx.shared;
        if (ctx.failed) ctx.err_kind = if (sh) |x| (if (x.timed_out.load(.acquire)) @as(u8, 1) else 2) else 2;
        if (sh) |x| {
            x.done.store(true, .release);
            x.release();
        }
    }

    // Özel havuz başvurusu işçi bitince (arayıcıya sinyal verilmeden ÖNCE) bırakılır; bkz. `doRequest`.
    const pool_ref = ctx.pool;
    ctx.pool = null; // sahiplik işçiye geçti (`destroyOwned` tekrar bırakmasın)
    defer if (pool_ref) |pl| poolRelease(pl);

    if (networkDenied()) {
        ctx.failed = true;
        return;
    }

    const io = sharedClientIo();

    const uri = std.Uri.parse(ctx.url) catch {
        ctx.failed = true;
        return;
    };
    const https = std.ascii.eqlIgnoreCase(uri.scheme, "https");

    // HTTP/3: önceki bir yanıt `alt-svc: h3` bildirdiyse önce QUIC denenir (hiçbir bayt gönderilmeden başarısız olursa TCP yoluna düşülür).
    var alt_host_buf: [std.Io.net.HostName.max_len]u8 = undefined;
    var alt_host: []const u8 = "";
    var alt_port: u16 = 443;
    if (https and ctx.connect_ip.len == 0 and ctx.ca_file.len == 0 and g_client_h3.load(.monotonic) == 1) {
        if (uri.getHost(&alt_host_buf)) |hn| {
            alt_host = hn.bytes;
            alt_port = uri.port orelse 443;
            if (altSvcLookup(alt_host, alt_port)) |h3_port| {
                if (tryH3(ctx, uri, alt_host, alt_port, h3_port)) return;
            }
        } else |_| {}
    }

    // Havuz kapalıyken (ya da kapatıldığında) eski yol: İstek ömrü kadar bir arena. `std.http.Client` başarısız bağlantıda
    // (Windows AFD) bıraktığı ara tahsisler Nox'un DebugAllocator sızıntı sayacına düşmesin; istek bitince arena hepsini geri verir.
    var request_arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer request_arena.deinit();
    var local_client: std.http.Client = .{ .allocator = request_arena.allocator(), .io = io };
    // `ctx.pool` doluysa istemciye özel havuz (`nox.http.Pool`) kullanılır; sabitlenmiş (`connect_ip`) / özel CA'lı (`ca_file`) istekler yine havuzu atlar.
    const ps: *PoolState = if (pool_ref) |p| p else &g_pool;
    const pooled = (pool_ref != null or g_pool_size.load(.monotonic) > 0) and ctx.connect_ip.len == 0 and ctx.ca_file.len == 0;
    defer if (!pooled) {
        releaseSharedCa(&local_client); // `deinit`ten ÖNCE
        local_client.deinit();
    };
    const client: *std.http.Client = if (pooled)
        poolClientFor(ps, io, https) catch {
            ctx.failed = true;
            return;
        }
    else blk: {
        // Sabitlenmiş istek vekilsiz doğrudan gider (vekil adı çözer: sabitleme anlamını yitirirdi).
        if (ctx.connect_ip.len == 0) applyProxyEnv(&local_client, request_arena.allocator());
        // iOS'ta sistem kökleri yalnızca bu yolla alınabilir: yüklenemezse istek başarısız olur. Diğer platformlarda yükleme başarısızlığı istemcinin kendi yoluna düşer (aynı hata).
        if (https and ctx.ca_file.len > 0) {
            // Özel CA: yalnızca bu dosyadaki kökler güvenilir (sistem deposu yüklenmez); bundle istek arenasına aittir, `local_client.deinit` serbest bırakır.
            local_client.now = std.Io.Clock.real.now(io);
            local_client.ca_bundle.addCertsFromFilePath(request_arena.allocator(), io, local_client.now.?, std.Io.Dir.cwd(), ctx.ca_file) catch {
                ctx.failed = true;
                return;
            };
        } else if (https and !adoptSharedCa(&local_client) and builtin.os.tag == .ios) {
            ctx.failed = true;
            return;
        }
        break :blk &local_client;
    };

    defer if (pooled and !ps.custom) ensureReaper();

    var attempt: u8 = 0;
    retry: while (true) {
        // Bayat boşta bağlantıları ayıkla; canlı eşleşen biri kaldıysa bu istek onu kullanacak ("yeniden kullanılmış"). Yeniden denemede boşta bağlantıların hepsi atılır: taze bağlantı garanti.
        if (pooled and ps.custom and ps.idle_timeout_ms > 0) {
            // Özel havuzda temizleyici iş parçacığı yok: boşta ömrü istek anında uygulanır.
            const pl = &client.connection_pool;
            pl.mutex.lockUncancelable(io);
            sweepIdleLocked(ps, pl, io, monotonicMs(), ps.idle_timeout_ms);
            pl.mutex.unlock(io);
        }
        const reused = pooled and prunePool(ps, client, uri, https, attempt > 0);

        // DNS + bağlanma `timeout_ms` ile sınırlı (bkz. `net_dial.zig`); bağlantı kurulunca (ya da başarısız olunca) son tarih kalkar.
        if (ctx.timeout_ms > 0) net_dial.begin(ctx.timeout_ms);
        // Vekil yönlendirmesi: (1) `NO_PROXY` eşleşen ana makine → vekilsiz doğrudan bağlantı (std yalnızca HTTP_PROXY/HTTPS_PROXY'yi bilir, bağlantıyı kendimiz açıp isteğe veriyoruz);
        // (2) `https://` hedef + HTTPS_PROXY → vekile CONNECT tüneli (`net_dial.Tunnel`), üstünde std hedef adına TLS kurar; tünel kurulamazsa istek BAŞARISIZ olur (düz metin geri düşüşü yok);
        // (3) `http://` hedef + HTTP_PROXY → std'nin mutlak-URI forward-proxy yolu.
        var direct_conn: ?*std.http.Client.Connection = null;
        var tunnel: net_dial.Tunnel = undefined;
        if (client.http_proxy != null or client.https_proxy != null) route: {
            var host_buf: [std.Io.net.HostName.max_len]u8 = undefined;
            const hn = uri.getHost(&host_buf) catch break :route;
            const port: u16 = uri.port orelse (if (https) @as(u16, 443) else @as(u16, 80));
            const list = if (pooled) ps.no_proxy else (noProxyEnv() orelse "");
            const bypass = list.len != 0 and noProxyMatches(list, hn.bytes);
            if (!bypass and !https) break :route;
            if (!bypass) {
                const px = client.https_proxy orelse break :route;
                if (px.protocol == .tls) {
                    // `https://` vekil URL'si (vekile TLS) desteklenmiyor: sessizce doğrudan/düz metin gitmek yerine başarısız ol.
                    net_dial.end();
                    ctx.failed = true;
                    return;
                }
                tunnel = .{ .proxy_host = px.host.bytes, .proxy_port = px.port, .target_host = hn.bytes, .target_port = port, .authorization = px.authorization };
                net_dial.setTunnel(&tunnel);
            }
            direct_conn = client.connectTcp(hn, port, if (https) .tls else .plain) catch {
                net_dial.setTunnel(null);
                net_dial.end();
                if (net_dial.timedOut()) if (ctx.shared) |sh| sh.timed_out.store(true, .release);
                ctx.failed = true;
                return;
            };
            net_dial.setTunnel(null);
        }
        if (ctx.connect_ip.len > 0) pin: {
            var host_buf: [std.Io.net.HostName.max_len]u8 = undefined;
            const hn = uri.getHost(&host_buf) catch {
                net_dial.end();
                ctx.failed = true;
                return;
            };
            const port: u16 = uri.port orelse (if (https) @as(u16, 443) else @as(u16, 80));
            const pin: net_dial.Pin = .{ .ip = ctx.connect_ip };
            net_dial.setPin(&pin);
            direct_conn = client.connectTcp(hn, port, if (https) .tls else .plain) catch {
                net_dial.setPin(null);
                net_dial.end();
                if (net_dial.timedOut()) if (ctx.shared) |sh| sh.timed_out.store(true, .release);
                ctx.failed = true;
                return;
            };
            net_dial.setPin(null);
            break :pin;
        }
        var req = client.request(ctx.method, uri, .{
            .extra_headers = ctx.request_headers,
            .redirect_behavior = .unhandled,
            .connection = direct_conn,
        }) catch |err| {
            net_dial.end();
            if (net_dial.timedOut()) if (ctx.shared) |sh| sh.timed_out.store(true, .release);
            if (comptime (builtin.abi.isAndroid() or builtin.os.tag == .ios) and builtin.mode == .Debug) {
                const c = struct {
                    extern "c" fn nox_host_log_debug(text: [*:0]const u8) void;
                };
                c.nox_host_log_debug(@errorName(err));
            }
            ctx.failed = true;
            return;
        };
        net_dial.end();
        defer req.deinit();
        // Zaman aşımı bekçisi için açık soketi yayınla; bağlantı havuza dönmeden/kapanmadan ÖNCE geri al (LIFO: req.deinit'ten önce çalışır) — bekçi havuzdaki bağlantıya asla dokunmaz.
        if (ctx.shared) |sh| {
            if (req.connection) |conn| sh.setHandle(socketHandleToUsize(conn.stream_reader.stream.socket.handle));
        }
        defer if (ctx.shared) |sh| sh.clearHandle();

        const sent_ok = sent: {
            if (ctx.body) |b| {
                req.transfer_encoding = .{ .content_length = b.len };
                var body_writer = req.sendBodyUnflushed(&.{}) catch break :sent false;
                body_writer.writer.writeAll(b) catch break :sent false;
                body_writer.end() catch break :sent false;
                const conn = req.connection orelse break :sent false;
                conn.flush() catch break :sent false;
            } else {
                req.sendBodiless() catch break :sent false;
            }
            break :sent true;
        };
        if (!sent_ok) {
            if (canRetryOnStale(ctx, reused, attempt)) {
                attempt += 1;
                continue :retry;
            }
            ctx.failed = true;
            return;
        }

        var redirect_buffer: [8 * 1024]u8 = undefined;
        var response = req.receiveHead(&redirect_buffer) catch {
            if (canRetryOnStale(ctx, reused, attempt)) {
                attempt += 1;
                continue :retry;
            }
            ctx.failed = true;
            return;
        };

        ctx.status = @intFromEnum(response.head.status);

        var headers_list: std.ArrayListUnmanaged(std.http.Header) = .empty;
        var it = response.head.iterateHeaders();
        while (it.next()) |h| {
            const name_copy = ctx.allocator.dupe(u8, h.name) catch continue;
            const value_copy = ctx.allocator.dupe(u8, h.value) catch {
                ctx.allocator.free(name_copy);
                continue;
            };
            headers_list.append(ctx.allocator, .{ .name = name_copy, .value = value_copy }) catch {
                ctx.allocator.free(name_copy);
                ctx.allocator.free(value_copy);
                continue;
            };
        }
        if (https and alt_host.len > 0 and g_client_h3.load(.monotonic) == 1) {
            for (headers_list.items) |h| {
                if (std.ascii.eqlIgnoreCase(h.name, "alt-svc")) altSvcRecord(alt_host, alt_port, h.value);
            }
        }
        ctx.response_headers = headers_list.toOwnedSlice(ctx.allocator) catch &.{};
        // Düzeltme 1/2 gövde-okuma başarısızlıklarının (decompress tamponu
        // tahsisi, desteklenmeyen kodlama, `streamRemaining`, gömülü NUL) HEPSİ
        // BURADAN SONRA, yani `ctx.response_headers` ZATEN doldurulduktan SONRA
        // gerçekleşir — bu ARTIK BAŞARISIZ olan istekler İÇİN de `response_
        // headers`ın serbest bırakılmasını GARANTİ eder (`doRequest`nin
        // başarısızlık yolu, `destroyOwned` ÜZERİNDEN yalnızca `request_
        // headers`ı serbest bırakır, `response_headers`ı DEĞİL — bu olmadan
        // gerçek bir bellek sızıntısı olurdu, testle YAKALANDI).
        var headers_committed = false;
        defer if (!headers_committed) {
            for (ctx.response_headers) |header| {
                ctx.allocator.free(header.name);
                ctx.allocator.free(header.value);
            }
            if (ctx.response_headers.len > 0) ctx.allocator.free(ctx.response_headers);
            ctx.response_headers = &.{};
        };

        // Nova 8 (RFC 7230 §3.3.3): HEAD yanıtı ve 1xx/204/304 `Content-Length` taşısa da GÖVDE OLMAZ.
        // Okuyucuyu çalıştırmak, keep-alive bağlantıda hiç gelmeyecek baytları sonsuza dek beklerdi.
        if (ctx.method == .HEAD or response.head.status == .no_content or response.head.status == .not_modified or
            @intFromEnum(response.head.status) < 200)
        {
            ctx.response_body = &.{};
            headers_committed = true;
            break :retry;
        }

        var transfer_buffer: [1024]u8 = undefined;
        // `std.http.Client`in varsayılan `accept_encoding`i (bkz. Zig std
        // `Client.Options.default_accept_encoding`) sunucudan zaten gzip/deflate
        // İSTEDİĞİNDEN, düz `Response.reader` GERÇEK DÜNYADA (Cloudflare/GitHub/
        // Google DAHİL) neredeyse HER zaman HAM/sıkıştırılmış bayt döndürür —
        // `readerDecompressing` İLE `Content-Encoding`e göre ÇÖZÜLEREK okunur
        // (bkz. Zig std'nin KENDİ `Client.fetch`i, AYNI desen).
        const decompress_buffer: []u8 = switch (response.head.content_encoding) {
            .identity => &.{},
            .deflate, .gzip => ctx.allocator.alloc(u8, std.compress.flate.max_window_len) catch {
                ctx.failed = true;
                return;
            },
            // İstemcinin varsayılan `accept_encoding`i yalnızca gzip/deflate/
            // identity'i talep ettiğinden buraya ULAŞILMASI BEKLENMEZ — sunucu
            // yine de gönderirse (standart-dışı davranış) güvenle reddedilir.
            .zstd, .compress => {
                ctx.failed = true;
                return;
            },
        };
        defer if (decompress_buffer.len > 0) ctx.allocator.free(decompress_buffer);
        var decompress: std.http.Decompress = undefined;
        const reader = response.readerDecompressing(&transfer_buffer, &decompress, decompress_buffer);
        var body_out: std.Io.Writer.Allocating = .init(ctx.allocator);
        defer body_out.deinit();
        // Faz 9.18: gövde belleğe alınırken (sıkıştırma bombası dahil) 512 MiB sınırı YAZMA SIRASINDA uygulanır; çok büyük gövdeler için akışlı API kullanılır.
        var body_remaining: usize = max_buffered_response_body + 1;
        while (body_remaining > 0) {
            const n = reader.stream(&body_out.writer, .limited(body_remaining)) catch |e| switch (e) {
                error.EndOfStream => break,
                else => {
                    ctx.failed = true;
                    return;
                },
            };
            body_remaining -= n;
        }
        if (body_out.written().len > max_buffered_response_body) {
            ctx.failed = true;
            return;
        }
        // Sunucu Content-Length/chunked gövdesini tamamlamadan bağlantıyı kapattıysa `streamRemaining` bunu temiz bir gövde sonu
        // sayar; eksik gövde sessizce başarı olarak dönmesin (v2.0.69).
        if (responseBodyTruncated(&req, ctx.method, response.head.status)) {
            ctx.failed = true;
            return;
        }
        const body: []u8 = body_out.toOwnedSlice() catch &.{};

        // Gövde ikili olabilir (gömülü `\0`, geçersiz UTF-8): `str` uzunluğu başlıkta taşıdığı için
        // `nox_str_from_bytes` hepsini aynen kopyalar; gövde reddedilmez.
        ctx.response_body = body;
        headers_committed = true;
        break :retry;
    }
}

/// Güvenlik bulgusu M-1 (bkz. güvenlik raporu) — `std.http`nin KENDİ
/// başlık adı/değeri doğrulaması yalnızca `assert`/`std.debug.runtime_
/// safety` İLE yapılıyordu, bu da `ReleaseFast`/`ReleaseSmall`
/// derlemelerinde TAMAMEN devre dışı kalıyordu — kullanıcı verisini bir
/// başlık değeri olarak yansıtan bir Nox programı (ör. `nox.http.get(url,
/// {"X-Debug": kullanici_girdisi})`), ÜRETİM derlemesinde SESSİZCE CRLF
/// enjekte edip başlık/yanıt bölme (header/response splitting)
/// yapabiliyordu; Debug/ReleaseSafe'de İSE AYNI girdi bu SEFER bir
/// panikle SÜREÇ ÇÖKMESİNE (DoS) yol açıyordu — İKİ modda da güvenli
/// DEĞİLDİ. Bu fonksiyon HER build modunda ÇALIŞAN, GERÇEK bir `if`
/// kontrolüyle CR/LF baytlarını reddeder.
fn containsCrOrLf(s: []const u8) bool {
    return std.mem.indexOfScalar(u8, s, '\r') != null or std.mem.indexOfScalar(u8, s, '\n') != null;
}

/// Bir `dict[str, str]` handle'ından (ya da `null`) arka plan iş
/// parçacığına GÜVENLE devredilebilecek, BAĞIMSIZ (kopyalanmış) bir
/// `std.http.Header` dizisi inşa eder (bkz. `RequestCtx.request_headers`in
/// belge notu). Bir başlık adı/değeri CR/LF İÇERİYORSA `error.
/// InvalidHeaderValue` döner — ÇAĞIRAN (bkz. `doRequest`) bunu, DİĞER
/// TÜM istek-inşası hatalarıyla (URL/govde kopyalama başarısızlığı gibi)
/// AYNI şekilde, İSTEĞİN TAMAMEN REDDİ olarak ele alır (yalnızca
/// bozuk başlığı SESSİZCE ATLAMAZ — bu, kullanıcının GÖNDERDİĞİNİ
/// SANDIĞI GÜVENLİK-İLGİLİ bir başlığın [ör. `Authorization`]
/// FARK ETTİRMEDEN kaybolmasını ÖNLER).
pub fn copyHeaders(allocator: std.mem.Allocator, headers_dict: ?*anyopaque) ![]std.http.Header {
    const d: *dict_mod.Dict = @ptrCast(@alignCast(headers_dict orelse return &.{}));
    if (d.entries.items.len == 0) return &.{};
    var out = try allocator.alloc(std.http.Header, d.entries.items.len);
    errdefer allocator.free(out);
    var filled: usize = 0;
    errdefer for (out[0..filled]) |h| {
        allocator.free(h.name);
        allocator.free(h.value);
    };
    for (d.entries.items) |e| {
        const key_ptr: [*:0]const u8 = @ptrFromInt(@as(usize, @intCast(@as(u64, @bitCast(e.key)))));
        const value_ptr: [*:0]const u8 = @ptrFromInt(@as(usize, @intCast(@as(u64, @bitCast(e.value)))));
        const key = str_mod.nox_str_slice(key_ptr);
        const value = str_mod.nox_str_slice(value_ptr);
        if (containsCrOrLf(key) or containsCrOrLf(value)) return error.InvalidHeaderValue;
        out[filled] = .{
            .name = try allocator.dupe(u8, key),
            .value = try allocator.dupe(u8, value),
        };
        filled += 1;
    }
    return out;
}

/// GERÇEK bir HTTP isteği (GET/POST) gönderir; tamamlanana kadar ÇAĞIRAN
/// fiber'ı (varsa) askıya alır, YOKSA sıradan bloklar (bkz. modül üstü
/// not). Başarısızlıkta `null` döner (DNS/bağlantı/protokol hatası — Nox
/// sarmalayıcısı bunu `HttpError` olarak `raise` eder, bkz. D.1.5).
/// Başarıda bir "yanıt tutamacı" (opak `ptr`) döner — `nox_http_response_*`
/// erişimcileriyle okunur, `nox_http_response_free` ile serbest bırakılır.
fn doRequest(
    rt: ?*anyopaque,
    method: std.http.Method,
    url: ?[*:0]const u8,
    body: ?[*:0]const u8,
    headers_dict: ?*anyopaque,
    timeout_ms: i64,
    /// `true` ise başarısız bir istek de (`ok == 0`, `error_kind` ile) tutamaç olarak döner; `false` ise `null` (eski davranış).
    keep_failed: bool,
    /// Boş değilse bağlantı bu IP'ye (literal) kurulur; ad çözümlenmez.
    connect_ip: []const u8,
    /// Boş değilse HTTPS sertifikası yalnızca bu PEM dosyasındaki CA'lara karşı doğrulanır.
    ca_file: []const u8,
    /// `nox.http.Pool` tutamacı (`nox_http_pool_new_raw`) ya da `null` (süreç-geneli havuz).
    pool_handle: ?*anyopaque,
) ?*anyopaque {
    const state: *asap.RuntimeState = @ptrCast(@alignCast(rt orelse return null));
    const gpa = state.allocator();
    const u = url orelse return null;

    const ctx = gpa.create(RequestCtx) catch return null;

    const fds = makeSelfPipe() orelse {
        gpa.destroy(ctx);
        return null;
    };

    const url_copy = gpa.dupeZ(u8, str_mod.nox_str_slice(u)) catch {
        closeFd(fds[0]);
        closeFd(fds[1]);
        gpa.destroy(ctx);
        return null;
    };
    const body_copy: ?[]const u8 = if (body) |b| (gpa.dupe(u8, str_mod.nox_str_slice(b)) catch null) else null;
    // Güvenlik M-1: `copyHeaders`in `error.InvalidHeaderValue`si (bkz. onun
    // belge notu) İSTEĞİN TAMAMI reddedilerek ele alınır — `url_copy`
    // başarısızlığıyla AYNI "temizle, `null` dön" deseni.
    const headers_copy = copyHeaders(gpa, headers_dict) catch {
        gpa.free(url_copy);
        if (body_copy) |b| gpa.free(b);
        closeFd(fds[0]);
        closeFd(fds[1]);
        gpa.destroy(ctx);
        return null;
    };

    // Özel havuz başvurusu: kapalı ya da yok edilmekte olan havuzla istek reddedilir (geçersiz istek).
    const pool_acquired: ?*PoolState = if (pool_handle) |h| blk: {
        const ps: *PoolState = @ptrCast(@alignCast(h));
        if (ps.closed.load(.acquire)) {
            gpa.free(url_copy);
            if (body_copy) |b| gpa.free(b);
            for (headers_copy) |hd| {
                gpa.free(hd.name);
                gpa.free(hd.value);
            }
            if (headers_copy.len > 0) gpa.free(headers_copy);
            closeFd(fds[0]);
            closeFd(fds[1]);
            gpa.destroy(ctx);
            return null;
        }
        _ = ps.refs.fetchAdd(1, .acq_rel);
        break :blk ps;
    } else null;

    ctx.* = .{
        .allocator = gpa,
        .url = url_copy,
        .method = method,
        .body = body_copy,
        .request_headers = headers_copy,
        .write_fd = fds[1],
        .timeout_ms = if (timeout_ms > 0) @intCast(timeout_ms) else 0,
        .connect_ip = if (connect_ip.len > 0) (gpa.dupe(u8, connect_ip) catch "") else "",
        .ca_file = if (ca_file.len > 0) (gpa.dupe(u8, ca_file) catch "") else "",
        .pool = pool_acquired,
    };
    // Sabitleme istendi ama IP kopyalanamadı: sabitlemeden SESSİZCE vazgeçme (güvenlik), isteği reddet.
    if ((connect_ip.len > 0 and ctx.connect_ip.len == 0) or (ca_file.len > 0 and ctx.ca_file.len == 0)) {
        if (ctx.connect_ip.len > 0) gpa.free(ctx.connect_ip);
        if (ctx.ca_file.len > 0) gpa.free(ctx.ca_file);
        ctx.connect_ip = "";
        ctx.ca_file = "";
        ctx.destroyOwned();
        gpa.destroy(ctx);
        closeFd(fds[0]);
        closeFd(fds[1]);
        return null;
    }

    if (timeout_ms > 0) {
        const shared = std.heap.page_allocator.create(Shared) catch {
            ctx.destroyOwned();
            gpa.destroy(ctx);
            closeFd(fds[0]);
            closeFd(fds[1]);
            return null;
        };
        shared.* = .{};
        if (!g_watchdog.register(shared, @intCast(timeout_ms), .request)) {
            std.heap.page_allocator.destroy(shared);
            ctx.destroyOwned();
            gpa.destroy(ctx);
            closeFd(fds[0]);
            closeFd(fds[1]);
            return null;
        }
        ctx.shared = shared;
    }

    // Zamanlayıcıdaki bir fiber içindeysek (POSIX): isteği ayrı bir OS iş parçacığında DEĞİL, büyük yığınlı bir fiber'da çalıştır (ağ G/Ç'si kooperatiftir, bkz. `fiber_net.zig`).
    // Aksi halde (sıradan iş parçacığı, Windows, wasm) eski iş parçacığı yolu.
    if (!trySpawnWorkerFiber(ctx)) {
        const thread = std.Thread.spawn(.{}, workerThreadFn, .{ctx}) catch {
            if (ctx.shared) |sh| {
                // İşçi hiç başlamadı: kendi payını bırak, bekçi `done` görünce çıkıp kendi payını bırakır.
                sh.done.store(true, .release);
                sh.release();
            }
            ctx.destroyOwned();
            gpa.destroy(ctx);
            closeFd(fds[0]);
            closeFd(fds[1]);
            return null;
        };
        thread.detach();
    }

    if (bridge.currentFiberScheduler()) |scheduler| {
        // Faz [YENİ] (bkz. plan dosyası "setNonBlocking'in her okuma/
        // yazmada gereksiz tekrarını gidermek"): bu self-pipe fd'si
        // `nonBlockingAccept`/`bindAndListen`den GEÇMEDEN doğrudan
        // `makeSelfPipe()`den geldiğinden, `nonBlockingReadOnce` İLE
        // TEK SEFERLİK non-blocking ayarı YAPILIR.
        var buf: [1]u8 = undefined;
        _ = io_mod.nonBlockingReadOnce(scheduler, fds[0], &buf) catch {};
    } else {
        var buf: [1]u8 = undefined;
        readSelfPipe(fds[0], &buf);
    }
    closeFd(fds[0]);

    if (ctx.failed and !keep_failed) {
        ctx.destroyOwned();
        gpa.destroy(ctx);
        return null;
    }
    return ctx;
}

/// Fiber işçisinin yığın boyutu: `std.http.Client` + TLS, ReleaseSafe'te ölçülen ~128-192 KiB yığın ister (192 KiB'de çalışır, 128'de çöker); Debug ve derin sertifika zincirleri için
/// pay bırakılır. Adres alanı yalnızca ayrılır (mmap), dokunulan sayfalar fiziksel bellek tutar; bitince büyük-yığın havuzuna döner (en çok `MAX_POOLED_BIG_STACKS`).
const HTTP_FIBER_STACK: usize = 768 * 1024;

fn workerFiberEntry(arg: *anyopaque) void {
    workerThreadFn(@ptrCast(@alignCast(arg)));
}

/// Çağıran bir zamanlayıcıdaki fiber ise (POSIX) `ctx`'i büyük yığınlı bir fiber olarak başlatır ve `true` döner; aksi halde (ya da yığın/fiber kurulamazsa) `false` — çağıran iş parçacığı
/// yoluna düşer. Fiber, çağıranın zamanlayıcısına yapışık çalışır (çalınmaz): istek soketi ve bekleyen çağıran aynı iş parçacığında kalır.
fn trySpawnWorkerFiber(ctx: *RequestCtx) bool {
    if (comptime !fiber_net.enabled) return false;
    const s = bridge.currentFiberScheduler() orelse return false;
    const stack = s.acquireStackSized(HTTP_FIBER_STACK) catch return false;
    const fiber = fiber_mod.Fiber.createWithStack(s.allocator, workerFiberEntry, ctx, stack) catch {
        s.releaseStack(stack);
        return false;
    };
    // `scheduler.spawnPinned` ile aynı muhasebe: havuzluysa paylaşılan canlı sayaç, değilse yerel; `run()` fiber bitince dengeler ve yığını havuza geri verir.
    if (s.pool_live_count) |plc| {
        _ = plc.fetchAdd(1, .monotonic);
    } else {
        s.live_count += 1;
    }
    if (s.pool_activity_epoch) |epoch| _ = epoch.fetchAdd(1, .release);
    s.markReady(fiber);
    return true;
}

pub fn parseMethod(name: []const u8) ?std.http.Method {
    const table = [_]struct { name: []const u8, method: std.http.Method }{
        .{ .name = "GET", .method = .GET },
        .{ .name = "POST", .method = .POST },
        .{ .name = "PUT", .method = .PUT },
        .{ .name = "PATCH", .method = .PATCH },
        .{ .name = "DELETE", .method = .DELETE },
        .{ .name = "HEAD", .method = .HEAD },
        .{ .name = "OPTIONS", .method = .OPTIONS },
    };
    for (table) |e| if (std.mem.eql(u8, name, e.name)) return e.method;
    return null;
}

export fn nox_http_get_raw(rt: ?*anyopaque, url: ?[*:0]const u8, headers: ?*anyopaque) callconv(.c) ?*anyopaque {
    return doRequest(rt, .GET, url, null, headers, 0, false, "", "", null);
}

export fn nox_http_post_raw(rt: ?*anyopaque, url: ?[*:0]const u8, body: ?[*:0]const u8, headers: ?*anyopaque) callconv(.c) ?*anyopaque {
    return doRequest(rt, .POST, url, body, headers, 0, false, "", "", null);
}

/// Genel istek: `method` GET/POST/PUT/PATCH/DELETE/HEAD/OPTIONS (büyük harf) olmalıdır; bilinmeyen ad sessizce GET'e
/// DÜŞMEZ, `null` döner. `timeout_ms > 0` ise bağlantı kurulduktan sonra gerçek bir zaman aşımı uygulanır (bkz. modül
/// notu). Başarısız istek de bir tutamaç döner (`nox_http_response_ok == 0`, `nox_http_response_error_kind` ile neden).
/// `has_body != 0` yalnızca POST/PUT/PATCH ile geçerlidir; GET/HEAD/DELETE/OPTIONS + gövde `null` döner.
export fn nox_http_request_raw(
    rt: ?*anyopaque,
    method: ?[*:0]const u8,
    url: ?[*:0]const u8,
    body: ?[*:0]const u8,
    has_body: i32,
    headers: ?*anyopaque,
    timeout_ms: i64,
) callconv(.c) ?*anyopaque {
    const m = parseMethod(str_mod.nox_str_slice(method orelse return null)) orelse return null;
    // `std.http` yalnızca POST/PUT/PATCH'te gövde gönderebilir; diğer metodlarda gövde SESSİZCE düşürülmez, istek reddedilir.
    if (has_body != 0 and !m.requestHasBody()) return null;
    return doRequest(rt, m, url, if (has_body != 0) body else null, headers, timeout_ms, true, "", "", null);
}

/// `nox_http_request_raw` + isteğe bağlı `connect_ip` / `ca_file` (v2.1.195). `connect_ip` doluysa ad çözümlenmeden o IP literal'ine bağlanılır (SSRF/DNS-rebinding savunması: önce `nox.dns.resolve`, adresleri
/// doğrula, sonra bu IP'ye bağlan); TLS sunucu adı ve sertifika doğrulaması URL'deki ORİJİNAL ana makine adına karşı yapılır. `ca_file` doluysa HTTPS sertifikası sistem deposu yerine yalnızca bu PEM
/// dosyasındaki CA'lara karşı doğrulanır (doğrulama kapatılmaz). İkisi de boşsa `nox_http_request_raw` ile aynıdır. Her ikisi de havuzu, HTTP/3'ü (ve sabitlemede vekili) devre dışı bırakır.
export fn nox_http_request_ex_raw(
    rt: ?*anyopaque,
    method: ?[*:0]const u8,
    url: ?[*:0]const u8,
    body: ?[*:0]const u8,
    has_body: i32,
    headers: ?*anyopaque,
    connect_ip: ?[*:0]const u8,
    ca_file: ?[*:0]const u8,
    timeout_ms: i64,
) callconv(.c) ?*anyopaque {
    const m = parseMethod(str_mod.nox_str_slice(method orelse return null)) orelse return null;
    if (has_body != 0 and !m.requestHasBody()) return null;
    const ip: []const u8 = if (connect_ip) |p| str_mod.nox_str_slice(p) else "";
    const ca: []const u8 = if (ca_file) |p| str_mod.nox_str_slice(p) else "";
    return doRequest(rt, m, url, if (has_body != 0) body else null, headers, timeout_ms, true, ip, ca, null);
}

/// `nox.http.Pool.request`: `pool` (`nox_http_pool_new_raw`) kendi bağlantı havuzuyla çalışan sıradan bir istek. Kapalı havuz ya da geçersiz istek `null` döner.
export fn nox_http_request_pool_raw(
    rt: ?*anyopaque,
    method: ?[*:0]const u8,
    url: ?[*:0]const u8,
    body: ?[*:0]const u8,
    has_body: i32,
    headers: ?*anyopaque,
    pool: ?*anyopaque,
    timeout_ms: i64,
) callconv(.c) ?*anyopaque {
    const m = parseMethod(str_mod.nox_str_slice(method orelse return null)) orelse return null;
    if (has_body != 0 and !m.requestHasBody()) return null;
    return doRequest(rt, m, url, if (has_body != 0) body else null, headers, timeout_ms, true, "", "", pool orelse return null);
}

/// 0 = başarılı, 1 = zaman aşımı, 2 = diğer hata, 3 = geçersiz istek (tutamaç `null`: bilinmeyen metod, gövdesiz metodda gövde,
/// bozuk başlık, tahsis hatası).
export fn nox_http_response_error_kind(h: ?*anyopaque) callconv(.c) i64 {
    const ctx: *RequestCtx = @ptrCast(@alignCast(h orelse return 3));
    if (!ctx.failed) return 0;
    return ctx.err_kind;
}

export fn nox_http_response_ok(h: ?*anyopaque) callconv(.c) i32 {
    const ctx: *RequestCtx = @ptrCast(@alignCast(h orelse return 0));
    return if (ctx.failed) 0 else 1;
}

export fn nox_http_response_status(h: ?*anyopaque) callconv(.c) i64 {
    const ctx: *RequestCtx = @ptrCast(@alignCast(h orelse return 0));
    return ctx.status;
}

/// Dönen `str` YENİ, `rt` üzerinden tahsis edilmiş bağımsız bir ARC
/// nesnesidir (tutamaçtan ayrı, `nox_http_response_free`den ETKİLENMEZ) —
/// Nox'un `nox_str_release`i bunu her zamanki gibi serbest bırakabilir.
export fn nox_http_response_body(rt: ?*anyopaque, h: ?*anyopaque) callconv(.c) ?[*:0]u8 {
    const ctx: *RequestCtx = @ptrCast(@alignCast(h orelse return null));
    return dupeToNoxStr(rt, ctx.response_body);
}

/// Yanıt başlıklarını YENİ bir `dict[str, str]` (`rt` üzerinden tahsis
/// edilmiş, tutamaçtan BAĞIMSIZ) olarak döner — `runtime/collections/dict.zig`nin
/// `pub` yapılmış `nox_dict_new`/`nox_dict_set`i DOĞRUDAN kullanılır (bkz.
/// nox-teknik-spesifikasyon.md §3.30, D.1.2).
export fn nox_http_response_headers(rt: ?*anyopaque, h: ?*anyopaque) callconv(.c) ?*anyopaque {
    const ctx: *RequestCtx = @ptrCast(@alignCast(h orelse return null));
    return headersToMergedDict(rt, ctx.allocator, ctx.response_headers);
}

/// Yanıt başlıklarını Nox `dict[str, str]`ye çevirir; aynı adlı başlıklar (büyük/küçük harf duyarsız) `\n` ile birleştirilir. Tamponlu istemci ve
/// akışlı istemci (`http_stream.zig`, v2.8.2) ortak kullanır.
pub fn headersToMergedDict(rt: ?*anyopaque, gpa: std.mem.Allocator, headers: []const std.http.Header) ?*anyopaque {
    const d = dict_mod.nox_dict_new(rt, 1) orelse return null;
    // 2.2 limitasyon turu (Nova 16): aynı adlı yanıt başlıkları (birden çok `Set-Cookie`, `Link`, `Vary` ...) ÖNCEDEN sonuncusu dışında kayboluyordu. Şimdi (ad büyük/küçük harf duyarsız) tek anahtarda
    // `\n` ile birleştirilir: sunucu tarafındaki `nox.http.multi` kuralının simetriği (`nox.strings.split(v, "\n")` ile ayrılabilir). İlk görülen yazım anahtar olur; yinelenmeyen başlıklar değişmez.
    const Merged = struct { name: []const u8, value: []u8 };
    var merged: std.ArrayListUnmanaged(Merged) = .empty;
    defer {
        for (merged.items) |m| gpa.free(m.value);
        merged.deinit(gpa);
    }
    for (headers) |header| {
        var found: ?usize = null;
        for (merged.items, 0..) |m, idx| {
            if (std.ascii.eqlIgnoreCase(m.name, header.name)) {
                found = idx;
                break;
            }
        }
        if (found) |idx| {
            const old = merged.items[idx].value;
            const joined = gpa.alloc(u8, old.len + 1 + header.value.len) catch continue;
            @memcpy(joined[0..old.len], old);
            joined[old.len] = '\n';
            @memcpy(joined[old.len + 1 ..], header.value);
            gpa.free(old);
            merged.items[idx].value = joined;
        } else {
            const copy = gpa.dupe(u8, header.value) catch continue;
            merged.append(gpa, .{ .name = header.name, .value = copy }) catch {
                gpa.free(copy);
                continue;
            };
        }
    }
    for (merged.items) |m| {
        const key_str = dupeToNoxStr(rt, m.name) orelse continue;
        const value_str = dupeToNoxStr(rt, m.value) orelse continue;
        dict_mod.nox_dict_set(rt, d, 1, 1, 0, @as(i64, @bitCast(@as(u64, @intFromPtr(key_str)))), @as(i64, @bitCast(@as(u64, @intFromPtr(value_str)))));
        // `nox_dict_set` KENDİ kopyasını SAKLAR (str'i doğrudan payload olarak depolar — "sahiplik ÇAĞIRANDAN devralınır"): `dupeToNoxStr`nin ürettiği YENİ referans artık dict'in mülkiyetindedir.
    }
    return d;
}

/// Bkz. `shim_util.zig` — yeniden dışa aktarım (eski çağıranlar için).
pub const dupeToNoxStr = shim_util.dupeToNoxStr;

/// Tutamacı VE İÇİNDEKİ TÜM (henüz `nox_http_response_body`/`headers`
/// aracılığıyla Nox'a devredilmemiş dahi olsa) ham arabellekleri serbest
/// bırakır — `nox_http_response_body`/`headers`in DÖNDÜRDÜĞÜ değerler
/// BAĞIMSIZ kopyalar olduğundan (bkz. onların belge notu) bundan
/// ETKİLENMEZ.
export fn nox_http_response_free(h: ?*anyopaque) callconv(.c) void {
    const ctx: *RequestCtx = @ptrCast(@alignCast(h orelse return));
    const gpa = ctx.allocator;
    ctx.destroyOwned();
    if (ctx.response_body.len > 0) gpa.free(ctx.response_body);
    for (ctx.response_headers) |header| {
        gpa.free(header.name);
        gpa.free(header.value);
    }
    if (ctx.response_headers.len > 0) gpa.free(ctx.response_headers);
    gpa.destroy(ctx);
}

// ---- Birim testleri ----------------------------------------------------
//
// `std.http.Client`in bağlanacağı GERÇEK bir yerel TCP sunucusu — D.0'ın
// `io.zig`si GİBİ ham POSIX soket çağrılarıyla (`std.c.socket`/`bind`/
// `listen`/`accept`) elle kurulur (`std.Io.net`in tam soyutlamasına
// GİRMEDEN — bu yalnızca test tarafının sahte sunucusu, D.1.4'ün GERÇEK
// fiber-native sunucu kabuğu AYRI bir dosyada, ayrı bir sonraki adımdır).

pub fn testListenerOn127001(port_out: *u16) !posix.fd_t {
    if (builtin.os.tag == .windows) {
        io_mod.ensureWinsock();
        const ws = io_mod.WinSock;
        const fd = ws.socket(ws.AF_INET, ws.SOCK_STREAM, 0);
        if (fd == ws.INVALID_SOCKET) return error.SocketFailed;
        var reuse: c_int = 1;
        _ = ws.setsockopt(fd, ws.SOL_SOCKET, ws.SO_REUSEADDR, &reuse, @sizeOf(c_int));

        var addr: std.os.windows.ws2_32.sockaddr.in = .{ .port = 0, .addr = std.mem.nativeToBig(u32, 0x7f000001) };
        if (ws.bind(fd, &addr, @sizeOf(std.os.windows.ws2_32.sockaddr.in)) != 0) return error.BindFailed;
        if (ws.listen(fd, 1) != 0) return error.ListenFailed;

        var got: std.os.windows.ws2_32.sockaddr.in = undefined;
        var got_len: i32 = @sizeOf(std.os.windows.ws2_32.sockaddr.in);
        if (ws.getsockname(fd, &got, &got_len) != 0) return error.GetsocknameFailed;
        port_out.* = std.mem.bigToNative(u16, got.port);
        return @ptrFromInt(fd);
    }
    const fd = std.c.socket(std.c.AF.INET, std.c.SOCK.STREAM, 0);
    if (fd < 0) return error.SocketFailed;
    var reuse: c_int = 1;
    _ = std.c.setsockopt(fd, std.c.SOL.SOCKET, std.c.SO.REUSEADDR, &reuse, @sizeOf(c_int));

    var addr: std.c.sockaddr.in = .{ .port = 0, .addr = std.mem.nativeToBig(u32, 0x7f000001) };
    const bind_rc = std.c.bind(fd, @ptrCast(&addr), @sizeOf(std.c.sockaddr.in));
    if (bind_rc != 0) return error.BindFailed;
    if (std.c.listen(fd, 1) != 0) return error.ListenFailed;

    var got: std.c.sockaddr.in = undefined;
    var got_len: std.c.socklen_t = @sizeOf(std.c.sockaddr.in);
    if (std.c.getsockname(fd, @ptrCast(&got), &got_len) != 0) return error.GetsocknameFailed;
    port_out.* = std.mem.bigToNative(u16, got.port);
    return fd;
}

/// Faz TEST.4 (bkz. plan dosyası): `tests/cli/search_test.zig`/`publish_
/// test.zig`/`upgrade_test.zig`/`tests/compat/http_stdlib_golden_test.zig`nin
/// (Faz TEST.1, v1.80.6) AYNI, ZATEN kanıtlanmış `acceptWithTimeout`
/// yardımcısının BİREBİR bir kopyası — o dört dosya düzeltilirken BU dosyanın
/// KENDİ iç testlerinin (`nox_http_get_raw`) AYNI zaman-aşımsız `std.c.
/// accept()` hatasını taşıdığı GÖZDEN KAÇMIŞTI (istemci bağlantısı
/// KURULAMAZSA `accept()` SONSUZA KADAR bekler, `defer server_thread.
/// join()` de test sürecini SONSUZA KADAR askıda bırakır).
pub fn acceptWithTimeout(listen_fd: posix.fd_t, timeout_ms: i32) posix.fd_t {
    var pfd = [1]std.c.pollfd{.{ .fd = listen_fd, .events = std.c.POLL.IN, .revents = 0 }};
    const n = std.c.poll(&pfd, 1, timeout_ms);
    if (n <= 0) return -1;
    return std.c.accept(listen_fd, null, null);
}

/// Bir bağlantı kabul eder, isteği (yalnızca `\r\n\r\n`e kadar) okur, SABİT
/// bir HTTP/1.1 yanıtı (durum 200, `X-Nox-Test: merhaba` başlığı, `"hello"`
/// gövdesi) yazar, bağlantıyı kapatır.
fn testServeOnce(listen_fd: posix.fd_t) void {
    testServeOnceDelayed(listen_fd, 0);
}

/// `testServeOnce` İLE AYNI, `delay_ms > 0` İSE yanıtı YAZMADAN ÖNCE
/// KASITLI olarak bekler — `http_server.zig`nin "yavaş istemci" testinin
/// (150ms `nanosleep`, bkz. onun belge notu) AYNI "EAGAIN'i ZORLA" deseni,
/// burada SUNUCU tarafına uygulanır. **Neden gerekli (Linux/x86-64 CI'de
/// GERÇEKTEN gözlemlenen bir flake):** gecikme OLMADAN, loopback'teki TÜM
/// istek/yanıt döngüsü BAZEN zamanlayıcının `nonBlockingRead`in İLK
/// deneme'sini yapıp `EAGAIN` GÖZLEMLEMESİNDEN (dolayısıyla fiber'ın
/// GERÇEKTEN askıya ALINIP `suspendForIo`ya DÜŞMESİNDEN) DAHA HIZLI
/// tamamlanabiliyordu — bu durumda istek fiber'ı HİÇ askıya ALINMADAN
/// (BAŞKA fiber'a GEÇİŞ OLMADAN) tek seferde TAMAMLANIYORDU, "sıra kanıtı"
/// testinin (bkz. aşağıdaki test) BEKLEDİĞİ "diger fiber calisti" ÖNCE
/// gelir garantisini BOZUYORDU.
fn windowsAccept(listen: usize, timeout_ms: i32) usize {
    switch (comptime builtin.os.tag) {
        .windows => {
            const poll = struct {
                const Fd = extern struct {
                    fd: usize,
                    events: i16,
                    revents: i16,
                };
                extern "ws2_32" fn WSAPoll(fds: [*]Fd, nfds: u32, timeout: i32) callconv(.c) i32;
            };
            var pfd = [1]poll.Fd{.{ .fd = listen, .events = 0x0100, .revents = 0 }};
            if (poll.WSAPoll(&pfd, 1, timeout_ms) <= 0) return io_mod.WinSock.INVALID_SOCKET;
            return io_mod.WinSock.accept(listen, null, null);
        },
        else => unreachable,
    }
}

fn testServeOnceDelayed(listen_fd: posix.fd_t, delay_ms: i64) void {
    if (builtin.os.tag == .windows) {
        const ws = io_mod.WinSock;
        const conn = windowsAccept(@intFromPtr(listen_fd), 15_000);
        if (conn == ws.INVALID_SOCKET) return;
        defer _ = ws.closesocket(conn);

        var req_buf: [4096]u8 = undefined;
        var total: usize = 0;
        while (total < req_buf.len) {
            const n = ws.recv(conn, req_buf[total..].ptr, @intCast(req_buf.len - total), 0);
            if (n <= 0) break;
            total += @intCast(n);
            if (std.mem.indexOf(u8, req_buf[0..total], "\r\n\r\n") != null) break;
        }

        if (delay_ms > 0) winSleep(@intCast(delay_ms));

        const response = "HTTP/1.1 200 OK\r\nContent-Length: 5\r\nX-Nox-Test: merhaba\r\nConnection: close\r\n\r\nhello";
        var written: usize = 0;
        while (written < response.len) {
            const n = ws.send(conn, response[written..].ptr, @intCast(response.len - written), 0);
            if (n <= 0) break;
            written += @intCast(n);
        }
        return;
    }
    const conn = acceptWithTimeout(listen_fd, 15_000);
    if (conn < 0) return;
    defer _ = std.c.close(conn);

    var req_buf: [4096]u8 = undefined;
    var total: usize = 0;
    while (total < req_buf.len) {
        const n = std.c.read(conn, req_buf[total..].ptr, req_buf.len - total);
        if (n <= 0) break;
        total += @intCast(n);
        if (std.mem.indexOf(u8, req_buf[0..total], "\r\n\r\n") != null) break;
    }

    if (delay_ms > 0) {
        const ts: posix.timespec = .{
            .sec = @divTrunc(delay_ms, std.time.ms_per_s),
            .nsec = @mod(delay_ms, std.time.ms_per_s) * std.time.ns_per_ms,
        };
        _ = std.c.nanosleep(&ts, null);
    }

    const response = "HTTP/1.1 200 OK\r\nContent-Length: 5\r\nX-Nox-Test: merhaba\r\nConnection: close\r\n\r\nhello";
    var written: usize = 0;
    while (written < response.len) {
        const n = std.c.write(conn, response[written..].ptr, response.len - written);
        if (n <= 0) break;
        written += @intCast(n);
    }
}

test "nox_http_get_raw: gerçek yerel HTTP sunucusuna GET isteği — status/body/header doğru okunur (senkron, fiber DIŞI)" {
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    var port: u16 = 0;
    const listen_fd = try testListenerOn127001(&port);
    defer closeFd(listen_fd);

    const server_thread = try std.Thread.spawn(.{}, testServeOnce, .{listen_fd});
    defer server_thread.join();

    var url_buf: [128]u8 = undefined;
    const url_slice = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/hello", .{port});
    const url = str_mod.nox_str_from_bytes(rt, url_slice) orelse return error.AllocFailed;
    defer str_mod.nox_str_release(rt, url);

    const resp = nox_http_get_raw(rt, url, null) orelse return error.RequestFailed;
    defer nox_http_response_free(resp);

    try std.testing.expectEqual(@as(i32, 1), nox_http_response_ok(resp));
    try std.testing.expectEqual(@as(i64, 200), nox_http_response_status(resp));

    const body = nox_http_response_body(rt, resp) orelse return error.NoBody;
    defer str_mod.nox_str_release(rt, body);
    try std.testing.expectEqualStrings("hello", std.mem.sliceTo(body, 0));

    const headers = nox_http_response_headers(rt, resp) orelse return error.NoHeaders;
    defer dict_mod.nox_dict_release(rt, headers, 1, 1, 0);
    // v2.2.77: sözlük anahtar eşitliği/karması bayt uzunluğunu başlıktan okur → arama anahtarı gerçek bir Nox `str` (başlıklı) olmalıdır.
    const key = str_mod.nox_str_from_bytes(rt, "X-Nox-Test") orelse return error.AllocFailed;
    defer str_mod.nox_str_release(rt, key);
    const value_payload = dict_mod.nox_dict_get(rt, headers, 1, @bitCast(@intFromPtr(key)));
    try std.testing.expect(value_payload != 0);
    const value_ptr: [*:0]const u8 = @ptrFromInt(@as(usize, @bitCast(value_payload)));
    try std.testing.expectEqualStrings("merhaba", std.mem.sliceTo(value_ptr, 0));
}

test "nox_http_get_raw: bir fiber İÇİNDEN çağrıldığında zamanlayıcı BLOKE OLMAZ (currentFiberScheduler devreye girer, D.0'ın reaktörü üzerinden tamamlanma pipe'ı beklenir)" {
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    bridge.nox_async_init(rt);
    defer bridge.nox_async_deinit(rt);

    var port: u16 = 0;
    const listen_fd = try testListenerOn127001(&port);
    defer closeFd(listen_fd);

    // `150` — `http_server.zig`nin "yavaş istemci" testiyle AYNI değer
    // (bkz. `testServeOnceDelayed`in belge notu) — EAGAIN'in GERÇEKTEN
    // gözlemlenmesini (dolayısıyla fiber'ın GERÇEKTEN askıya alınmasını)
    // ZORLAR.
    const server_thread = try std.Thread.spawn(.{}, testServeOnceDelayed, .{ listen_fd, 150 });
    defer server_thread.join();

    var url_buf: [128]u8 = undefined;
    const url_slice = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/hello", .{port});
    const url = str_mod.nox_str_from_bytes(rt, url_slice) orelse return error.AllocFailed;
    defer str_mod.nox_str_release(rt, url);

    // `nox_async_spawn`ın (bkz. `bridge.zig`) ÇAĞIRDIĞI sarmalayıcı — codegen'in
    // GERÇEK bir `spawn <fn>(url)` çağrı sitesi İÇİN ürettiği sarmalayıcıyla
    // AYNI rol: `arg`ı (burada DOĞRUDAN url'in kendisi) paketten çıkarıp GERÇEK
    // fonksiyonu ("işi", `nox_http_get_raw`ı) çağırır.
    // `resp_handle`: `nox_http_response_free`i BİLEREK fiber'ın KENDİ
    // çağrı yığınının İÇİNDEN DEĞİL, testin dış (normal derinlikte) yığınından
    // çağırmak İÇİN — `DebugAllocator`in `stack_trace_frames` (varsayılan
    // AÇIK) izleme özelliği bir tahsis/serbest bırakma sitesinin geri
    // izini YAKALAMAYA çalışır; fiber'ın yığını `fiber.zig`nin KENDİ
    // testinin belge notunda AÇIKÇA UYARDIĞI gibi ("sahte önyükleme
    // çerçevesi... GERÇEK bir çağrı zincirini TEMSİL ETMEZ") sığ VE
    // sahte-köklü olduğundan, bu izleme fiber'ın GERÇEK çerçevelerinin
    // ÖTESİNE (istenen çerçeve sayısına ulaşmak İÇİN) geçmeye çalışırsa
    // geçersiz belleğe düşer (segfault) — bu, `nox_http_response_free`nin
    // KENDİSİNDE bir hata DEĞİL, saf bir tanılama-aracı/fiber-yığını
    // etkileşimi (GERÇEK derlenmiş Nox programları, QBE'nin ürettiği ÇOK
    // katmanlı çağrı zinciri sayesinde bu sığlığa ASLA ulaşmaz).
    const Fn = struct {
        var rt_ptr: ?*anyopaque = null;
        var log: std.ArrayListUnmanaged([]const u8) = .empty;
        var resp_handle: ?*anyopaque = null;

        fn requestOne(arg: *anyopaque) callconv(.c) i64 {
            const u: [*:0]const u8 = @ptrCast(arg);
            const resp = nox_http_get_raw(rt_ptr, u, null);
            log.append(std.heap.page_allocator, "istek tamamlandi") catch unreachable;
            resp_handle = resp;
            if (resp) |r| return nox_http_response_status(r);
            return -1;
        }
    };
    defer Fn.log.deinit(std.heap.page_allocator);
    Fn.rt_ptr = rt;
    Fn.log.clearRetainingCapacity();

    // BAŞKA bir fiber, `nox_http_get_raw` sunucudan yanıt BEKLERKEN
    // GERÇEKTEN ilerleyebiliyor mu? — D.0'ın `nonBlockingRead` testiyle
    // AYNI "sıra kanıtı" deseni: bu fiber ÖNCE çalışır (hazır kuyrukta ilk),
    // hemen tamamlanır; istek-fiber'ı ise sunucu yanıt verene kadar askıda
    // kalır — zamanlayıcı BLOKE OLMADIĞI İÇİN bu fiber istek fiber'ından
    // ÖNCE `log`a yazabilir.
    const OtherFiber = struct {
        fn run(_: *anyopaque) callconv(.c) i64 {
            Fn.log.append(std.heap.page_allocator, "diger fiber calisti") catch unreachable;
            return 0;
        }
    };

    var dummy: i64 = 0;
    const req_task = bridge.nox_async_spawn(rt, Fn.requestOne, url).?;
    const other_task = bridge.nox_async_spawn(rt, OtherFiber.run, &dummy).?;

    try std.testing.expectEqual(@as(i32, 0), bridge.nox_async_run_to_completion(rt));
    try std.testing.expectEqual(@as(i64, 200), bridge.nox_async_await(rt, req_task));
    _ = bridge.nox_async_await(rt, other_task);
    bridge.nox_async_destroy_task(rt, req_task);
    bridge.nox_async_destroy_task(rt, other_task);

    // Bkz. `Fn.resp_handle`in belge notu — bilerek fiber'ın DIŞINDA
    // (testin normal derinlikteki yığınında) serbest bırakılıyor.
    nox_http_response_free(Fn.resp_handle);

    try std.testing.expectEqual(@as(usize, 2), Fn.log.items.len);
    try std.testing.expectEqualStrings("diger fiber calisti", Fn.log.items[0]);
    try std.testing.expectEqualStrings("istek tamamlandi", Fn.log.items[1]);
}

// Güvenlik bulgusu M-1 (bkz. güvenlik raporu, 20 Temmuz 2026) — DÜZELTİLDİ:
// `copyHeaders` ÖNCEDEN CR/LF baytlarını HİÇ DENETLEMİYORDU — bu testler
// `assert`e DEĞİL GERÇEK bir `if` kontrolüne dayandığından, HER build
// modunda (`ReleaseFast` DAHİL) geçerlidir.
test "Güvenlik M-1: copyHeaders CR/LF İÇEREN bir başlık DEĞERİNDE InvalidHeaderValue döner" {
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    const d = dict_mod.nox_dict_new(rt, 1) orelse return error.NewFailed;
    defer dict_mod.nox_dict_release(rt, d, 1, 1, 0);
    const key = str_mod.nox_str_from_bytes(rt, "X-Echo") orelse return error.ConcatFailed;
    const value = str_mod.nox_str_from_bytes(rt, "zararli\r\nSet-Cookie: pwned=1") orelse return error.ConcatFailed;
    dict_mod.nox_dict_set(rt, d, 1, 1, 0, @bitCast(@intFromPtr(key)), @bitCast(@intFromPtr(value)));

    try std.testing.expectError(error.InvalidHeaderValue, copyHeaders(std.testing.allocator, d));
}

test "Güvenlik M-1: copyHeaders CR/LF İÇEREN bir başlık ADINDA da InvalidHeaderValue döner" {
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    const d = dict_mod.nox_dict_new(rt, 1) orelse return error.NewFailed;
    defer dict_mod.nox_dict_release(rt, d, 1, 1, 0);
    const key = str_mod.nox_str_from_bytes(rt, "X-Bad\r\nSet-Cookie: pwned=1") orelse return error.ConcatFailed;
    const value = str_mod.nox_str_from_bytes(rt, "zararsiz") orelse return error.ConcatFailed;
    dict_mod.nox_dict_set(rt, d, 1, 1, 0, @bitCast(@intFromPtr(key)), @bitCast(@intFromPtr(value)));

    try std.testing.expectError(error.InvalidHeaderValue, copyHeaders(std.testing.allocator, d));
}

test "Güvenlik M-1: copyHeaders normal (CR/LF'siz) başlıklarda HÂLÂ doğru çalışır (yanlış-pozitif YOK)" {
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    const d = dict_mod.nox_dict_new(rt, 1) orelse return error.NewFailed;
    defer dict_mod.nox_dict_release(rt, d, 1, 1, 0);
    const key = str_mod.nox_str_from_bytes(rt, "X-Normal") orelse return error.ConcatFailed;
    const value = str_mod.nox_str_from_bytes(rt, "deger1") orelse return error.ConcatFailed;
    dict_mod.nox_dict_set(rt, d, 1, 1, 0, @bitCast(@intFromPtr(key)), @bitCast(@intFromPtr(value)));

    const headers = try copyHeaders(std.testing.allocator, d);
    defer {
        for (headers) |h| {
            std.testing.allocator.free(h.name);
            std.testing.allocator.free(h.value);
        }
        std.testing.allocator.free(headers);
    }
    try std.testing.expectEqual(@as(usize, 1), headers.len);
    try std.testing.expectEqualStrings("X-Normal", headers[0].name);
    try std.testing.expectEqualStrings("deger1", headers[0].value);
}

// ---- v2.0.31: genel metod, gerçek zaman aşımı, ikili gövde ---------------

const CustomMode = enum { echo_method, stall, binary, head_keepalive };

/// Tek bağlantı kabul edip isteği (başlık sonuna kadar) okur; `mode`a göre yanıt verir. Yalnızca POSIX (testler Windows'ta atlanır).
const TSock = if (builtin.os.tag == .windows) usize else c_int;

fn tAccept(listen_fd: posix.fd_t) ?TSock {
    if (builtin.os.tag == .windows) {
        const c = windowsAccept(@intFromPtr(listen_fd), 15_000);
        return if (c == io_mod.WinSock.INVALID_SOCKET) null else c;
    }
    const c = acceptWithTimeout(listen_fd, 15_000);
    return if (c < 0) null else c;
}

fn tRead(c: TSock, buf: []u8) isize {
    if (builtin.os.tag == .windows) return io_mod.WinSock.recv(c, buf.ptr, @intCast(buf.len), 0);
    return std.c.read(c, buf.ptr, buf.len);
}

fn tWrite(c: TSock, bytes: []const u8) void {
    if (builtin.os.tag == .windows) {
        _ = io_mod.WinSock.send(c, bytes.ptr, @intCast(bytes.len), 0);
        return;
    }
    _ = std.c.write(c, bytes.ptr, bytes.len);
}

fn tClose(c: TSock) void {
    if (builtin.os.tag == .windows) {
        _ = io_mod.WinSock.closesocket(c);
        return;
    }
    _ = std.c.close(c);
}

/// Karşı taraf veri gönderene/kapatana ya da `ms` dolana dek bekler.
fn tWaitIn(c: TSock, ms: i32) void {
    if (builtin.os.tag == .windows) {
        _ = @import("win_udp.zig").pollReady(c, false, @intCast(ms));
        return;
    }
    var pfd = [1]posix.pollfd{.{ .fd = c, .events = posix.POLL.IN, .revents = 0 }};
    _ = posix.poll(&pfd, ms) catch 0;
}

fn testServeCustom(listen_fd: posix.fd_t, mode: CustomMode) void {
    const conn = tAccept(listen_fd) orelse return;
    defer tClose(conn);

    var req_buf: [4096]u8 = undefined;
    var total: usize = 0;
    while (total < req_buf.len) {
        const n = tRead(conn, req_buf[total..]);
        if (n <= 0) break;
        total += @intCast(n);
        if (std.mem.indexOf(u8, req_buf[0..total], "\r\n\r\n") != null) break;
    }
    const head = req_buf[0..total];

    switch (mode) {
        .stall => {
            // İstemci bağlantıyı iptal edene (EOF) kadar yanıt vermeden bekle; üst sınır `read` blokajı + istemci kapanışıdır.
            var scratch: [64]u8 = undefined;
            while (true) {
                const n = tRead(conn, &scratch);
                if (n <= 0) break;
            }
        },
        .echo_method => {
            const method = head[0 .. std.mem.indexOfScalar(u8, head, ' ') orelse 0];
            var out: [256]u8 = undefined;
            const is_head = std.mem.eql(u8, method, "HEAD");
            const text = std.fmt.bufPrint(&out, "HTTP/1.1 200 OK\r\nContent-Length: {d}\r\nX-Method: {s}\r\nConnection: close\r\n\r\n{s}", .{ method.len, method, if (is_head) "" else method }) catch return;
            tWrite(conn, text);
        },
        .head_keepalive => {
            // Nova 8: HEAD yanıtı gerçek bir sunucudaki gibi `Content-Length` bildirir ama gövde göndermez ve bağlantıyı
            // AÇIK tutar (keep-alive). İstemci gövde beklerse burada kapanana kadar (1.5 sn) takılır.
            const header = "HTTP/1.1 200 OK\r\nContent-Length: 64\r\nContent-Type: text/plain\r\n\r\n";
            tWrite(conn, header);
            tWaitIn(conn, 1500);
        },
        .binary => {
            const body = [_]u8{ 0x00, 0xff, 0x80, 'a', 0x00 };
            const header = "HTTP/1.1 200 OK\r\nContent-Length: 5\r\nConnection: close\r\n\r\n";
            tWrite(conn, header);
            tWrite(conn, &body);
        },
    }
}

fn testUrl(rt: ?*anyopaque, port: u16, buf: []u8) !?[*:0]u8 {
    const slice = try std.fmt.bufPrint(buf, "http://127.0.0.1:{d}/x", .{port});
    return str_mod.nox_str_from_bytes(rt, slice);
}

test "nox_http_request_raw: PUT/PATCH/DELETE/OPTIONS/HEAD gerçek metodla gider, bilinmeyen metod reddedilir" {
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    const methods = [_][]const u8{ "PUT", "PATCH", "DELETE", "OPTIONS", "HEAD" };
    for (methods) |m| {
        var port: u16 = 0;
        const listen_fd = try testListenerOn127001(&port);
        defer closeFd(listen_fd);
        const server = try std.Thread.spawn(.{}, testServeCustom, .{ listen_fd, CustomMode.echo_method });
        defer server.join();

        var url_buf: [64]u8 = undefined;
        const url = (try testUrl(rt, port, &url_buf)) orelse return error.AllocFailed;
        defer str_mod.nox_str_release(rt, url);
        const method = str_mod.nox_str_from_bytes(rt, m) orelse return error.AllocFailed;
        defer str_mod.nox_str_release(rt, method);
        const body = str_mod.nox_str_from_bytes(rt, "payload") orelse return error.AllocFailed;
        defer str_mod.nox_str_release(rt, body);

        const sends_body = std.mem.eql(u8, m, "PUT") or std.mem.eql(u8, m, "PATCH");
        if (!sends_body) try std.testing.expect(nox_http_request_raw(rt, method, url, body, 1, null, 0) == null);
        const resp = nox_http_request_raw(rt, method, url, body, if (sends_body) 1 else 0, null, 0) orelse return error.RequestFailed;
        defer nox_http_response_free(resp);
        try std.testing.expectEqual(@as(i32, 1), nox_http_response_ok(resp));
        try std.testing.expectEqual(@as(i64, 200), nox_http_response_status(resp));
        const got = nox_http_response_body(rt, resp) orelse return error.NoBody;
        defer str_mod.nox_str_release(rt, got);
        if (std.mem.eql(u8, m, "HEAD")) {
            try std.testing.expectEqualStrings("", str_mod.nox_str_slice(got));
        } else {
            try std.testing.expectEqualStrings(m, str_mod.nox_str_slice(got));
        }
    }

    const bad = str_mod.nox_str_from_bytes(rt, "FETCH") orelse return error.AllocFailed;
    defer str_mod.nox_str_release(rt, bad);
    const url = str_mod.nox_str_from_bytes(rt, "http://127.0.0.1:1/") orelse return error.AllocFailed;
    defer str_mod.nox_str_release(rt, url);
    try std.testing.expect(nox_http_request_raw(rt, bad, url, null, 0, null, 0) == null);
}

test "nox_http_request_raw: HEAD + Content-Length + keep-alive gövde BEKLEMEZ (Nova 8, RFC 7230 §3.3.3)" {
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    var port: u16 = 0;
    const listen_fd = try testListenerOn127001(&port);
    defer closeFd(listen_fd);
    const server = try std.Thread.spawn(.{}, testServeCustom, .{ listen_fd, CustomMode.head_keepalive });
    defer server.join();

    var url_buf: [64]u8 = undefined;
    const url = (try testUrl(rt, port, &url_buf)) orelse return error.AllocFailed;
    defer str_mod.nox_str_release(rt, url);
    const method = str_mod.nox_str_from_bytes(rt, "HEAD") orelse return error.AllocFailed;
    defer str_mod.nox_str_release(rt, method);

    const t0 = monotonicMs();
    const resp = nox_http_request_raw(rt, method, url, null, 0, null, 0) orelse return error.RequestFailed;
    defer nox_http_response_free(resp);
    const elapsed = monotonicMs() - t0;
    try std.testing.expectEqual(@as(i32, 1), nox_http_response_ok(resp));
    try std.testing.expectEqual(@as(i64, 200), nox_http_response_status(resp));
    const got = nox_http_response_body(rt, resp) orelse return error.NoBody;
    defer str_mod.nox_str_release(rt, got);
    try std.testing.expectEqualStrings("", str_mod.nox_str_slice(got));
    // Sunucu bağlantıyı 1.5 sn tutar: gövde bekleseydik bundan uzun sürerdi.
    try std.testing.expect(elapsed < 1000);
}

test "Watchdog: süre sayılan adımlarla değil monoton saatle ölçülür (geç gelen tur yine tetikler)" {
    var wd: Watchdog = .{};
    var shared: Shared = .{};
    try std.testing.expect(wd.registerAt(&shared, 300, .request, 1000, false));
    // Süre dolmadan: tetiklenmez.
    try std.testing.expect(!wd.tick(1100));
    try std.testing.expect(!shared.timed_out.load(.acquire));
    // Çok geç gelen tek tur (yavaş uyku / yüklü makine) yine de tetikler.
    try std.testing.expect(!wd.tick(1000 + 5000));
    try std.testing.expect(shared.timed_out.load(.acquire));
    // İş bitince girdi bırakılır ve liste boşalır (iş parçacığı çıkabilir).
    shared.done.store(true, .release);
    try std.testing.expect(wd.tick(7000));
    try std.testing.expectEqual(@as(usize, 0), wd.list.items.len);
    try std.testing.expectEqual(@as(u32, 1), shared.refs.load(.acquire)); // bekçi payı bırakıldı
    wd.list.deinit(std.heap.page_allocator);
}

test "Watchdog: akış kipinde boşta sayacı silahsızken ve yeni işlemde (epoch) sıfırlanır" {
    var wd: Watchdog = .{};
    var shared: Shared = .{};
    try std.testing.expect(wd.registerAt(&shared, 100, .stream, 0, false));
    // Silahsız (işlem yok): süre ne kadar geçerse geçsin tetiklenmez, sayaç sürekli sıfırlanır.
    _ = wd.tick(10_000);
    try std.testing.expect(!shared.timed_out.load(.acquire));
    // Silahlandı: sıfır noktası son tur (10_000); 100 ms dolmadan tetiklenmez.
    shared.armed.store(true, .release);
    _ = wd.tick(10_050);
    try std.testing.expect(!shared.timed_out.load(.acquire));
    // Yeni işlem (epoch arttı): sayaç yeniden başlar.
    _ = shared.epoch.fetchAdd(1, .acq_rel);
    _ = wd.tick(10_140);
    try std.testing.expect(!shared.timed_out.load(.acquire));
    _ = wd.tick(10_250);
    try std.testing.expect(shared.timed_out.load(.acquire));
    shared.done.store(true, .release);
    _ = wd.tick(10_300);
    wd.list.deinit(std.heap.page_allocator);
}

test "Watchdog: 100 eşzamanlı kayıt TEK iş parçacığıyla izlenir, hepsi tetiklenir, iş parçacığı boşalınca çıkar" {
    var wd: Watchdog = .{};
    const N = 100;
    var shareds: [N]*Shared = undefined;
    for (&shareds) |*sh| {
        sh.* = try std.heap.page_allocator.create(Shared);
        sh.*.* = .{};
        try std.testing.expect(wd.register(sh.*, 50, .request));
    }
    // Hepsi gerçek bekçi iş parçacığı tarafından tetiklenir.
    var waited: usize = 0;
    while (waited < 400) : (waited += 1) {
        var all = true;
        for (shareds) |sh| {
            if (!sh.timed_out.load(.acquire)) all = false;
        }
        if (all) break;
        sleepMs(5);
    }
    for (shareds) |sh| try std.testing.expect(sh.timed_out.load(.acquire));
    // İşler bitti: bekçi girdileri bırakır, liste boşalır ve iş parçacığı çıkar.
    for (shareds) |sh| sh.done.store(true, .release);
    waited = 0;
    while (waited < 400) : (waited += 1) {
        wd.lock.lock();
        const idle = wd.list.items.len == 0 and !wd.running;
        wd.lock.unlock();
        if (idle) break;
        sleepMs(5);
    }
    wd.lock.lock();
    try std.testing.expectEqual(@as(usize, 0), wd.list.items.len);
    try std.testing.expect(!wd.running);
    wd.lock.unlock();
    for (shareds) |sh| {
        try std.testing.expectEqual(@as(u32, 1), sh.refs.load(.acquire)); // yalnızca "çağıran" payı kaldı
        std.heap.page_allocator.destroy(sh);
    }
    wd.list.deinit(std.heap.page_allocator);
}

test "nox_http_request_raw: sessiz sunucuda timeout_ms gerçek zaman aşımı verir (error_kind 1), bağlantı iptal edilir" {
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    var port: u16 = 0;
    const listen_fd = try testListenerOn127001(&port);
    defer closeFd(listen_fd);
    const server = try std.Thread.spawn(.{}, testServeCustom, .{ listen_fd, CustomMode.stall });
    defer server.join();

    var url_buf: [64]u8 = undefined;
    const url = (try testUrl(rt, port, &url_buf)) orelse return error.AllocFailed;
    defer str_mod.nox_str_release(rt, url);
    const method = str_mod.nox_str_from_bytes(rt, "GET") orelse return error.AllocFailed;
    defer str_mod.nox_str_release(rt, method);

    const t0 = monotonicMs();
    const resp = nox_http_request_raw(rt, method, url, null, 0, null, 300) orelse return error.RequestFailed;
    defer nox_http_response_free(resp);
    const elapsed_ms: i64 = @intCast(monotonicMs() - t0);

    try std.testing.expectEqual(@as(i32, 0), nox_http_response_ok(resp));
    try std.testing.expectEqual(@as(i64, 1), nox_http_response_error_kind(resp));
    try std.testing.expect(elapsed_ms >= 250);
    try std.testing.expect(elapsed_ms < 5000);
}

test "nox_http_request_raw: ikili gövde (gömülü NUL, 0x80+ baytlar) reddedilmez, aynen döner" {
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    var port: u16 = 0;
    const listen_fd = try testListenerOn127001(&port);
    defer closeFd(listen_fd);
    const server = try std.Thread.spawn(.{}, testServeCustom, .{ listen_fd, CustomMode.binary });
    defer server.join();

    var url_buf: [64]u8 = undefined;
    const url = (try testUrl(rt, port, &url_buf)) orelse return error.AllocFailed;
    defer str_mod.nox_str_release(rt, url);

    const resp = nox_http_get_raw(rt, url, null) orelse return error.RequestFailed;
    defer nox_http_response_free(resp);
    const got = nox_http_response_body(rt, resp) orelse return error.NoBody;
    defer str_mod.nox_str_release(rt, got);
    try std.testing.expectEqualSlices(u8, &[_]u8{ 0x00, 0xff, 0x80, 'a', 0x00 }, str_mod.nox_str_slice(got));
}

test "HTTP/3 keşfi: alt-svc kaydı, arama, süre sonu, clear ve yabancı ana makine/taslak sürümleri yok sayılır" {
    // Önceki testlerden kalan kayıtları sil.
    for (&g_alt) |*e| e.used = false;
    altSvcRecord("example.test", 443, "h3=\":8443\"; ma=60, h3-29=\":443\"");
    try std.testing.expectEqual(@as(?u16, 8443), altSvcLookup("example.test", 443));
    try std.testing.expectEqual(@as(?u16, 8443), altSvcLookup("EXAMPLE.test", 443)); // ana makine büyük/küçük harf duyarsız
    try std.testing.expectEqual(@as(?u16, null), altSvcLookup("example.test", 444)); // başka kaynak portu
    try std.testing.expectEqual(@as(?u16, null), altSvcLookup("other.test", 443));
    // Başka ana makineye yönlendirme ve taslak sürümleri yok sayılır.
    altSvcRecord("a.test", 443, "h3=\"other.test:443\"");
    altSvcRecord("b.test", 443, "h3-29=\":443\"");
    try std.testing.expectEqual(@as(?u16, null), altSvcLookup("a.test", 443));
    try std.testing.expectEqual(@as(?u16, null), altSvcLookup("b.test", 443));
    // ma=0 ve clear kaydı siler.
    altSvcRecord("example.test", 443, "h3=\":8443\"; ma=0");
    try std.testing.expectEqual(@as(?u16, null), altSvcLookup("example.test", 443));
    altSvcRecord("c.test", 443, "h3=\":443\"");
    try std.testing.expect(altSvcLookup("c.test", 443) != null);
    altSvcRecord("c.test", 443, "clear");
    try std.testing.expectEqual(@as(?u16, null), altSvcLookup("c.test", 443));
    // Sona erme.
    altSvcRecord("d.test", 443, "h3=\":443\"; ma=1");
    for (&g_alt) |*e| if (e.used) {
        e.expires_ms = nowMs() - 1;
    };
    try std.testing.expectEqual(@as(?u16, null), altSvcLookup("d.test", 443));
    for (&g_alt) |*e| e.used = false;
}
