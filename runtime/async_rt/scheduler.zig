//! Nox async runtime — M:1 zamanlayıcı + `Task[T]` (bkz. nox-teknik-
//! spesifikasyon.md §3.21, aşama 2). `fiber.zig`deki yığınlı fiber
//! ilkeli üzerine kurulu: TEK bir OS iş parçacığı üzerinde kooperatif
//! çoklu görev çalıştırma + deadlock TESPİTİ (yapısal önleme değil).
//!
//! **Deadlock tespiti burada, Task/Channel'dan BAĞIMSIZ olarak yaşar:**
//! zamanlayıcı TÜM görevleri kendi yönettiğinden (M:1), "hazır kuyruk boş
//! AMA hâlâ bitmemiş görev var" durumu HER ZAMAN gözlemlenebilir bir
//! global durumdur — `run()` bunu tespit edip `error.Deadlock` döner
//! (süreç sonsuza dek asılı KALMAZ). Bu, alttaki askıya alma ilkelinin
//! (`suspendCurrent`/`markReady`) kaynağı Task mı Channel mı olduğuna
//! bakmaksızın çalışır — bkz. bu dosyadaki "dairesel await" testi.
//!
//! **Yığın (stack) havuzu (performans fazı):** `oop_arc_churn`e benzer bir
//! senaryonun (çok sayıda kısa ömürlü `spawn`, ör. bir döngüde) profillenmesi,
//! her `spawn`ın `fiber.zig`'in 256 KiB'lik yığınını TAZEDEN tahsis edip her
//! tamamlanmada serbest bıraktığını, bunun da (blok BÜYÜK olduğundan genel
//! amaçlı ayırıcının küçük-nesne hızlı yolunu atlayıp doğrudan işletim
//! sistemine gittiğini) baskın bir maliyet olduğunu gösterdi — 200.000 `spawn`
//! ~0.6s (çoğu "system" süresi). Çözüm: `runtime/alloc/arc.zig`'in ARC
//! nesneleri için kullandığı BENZER "geri dönüştür" fikri — bir görev bitince
//! yığını GERÇEKTEN serbest bırakmak yerine `stack_pool`a (basit bir yığın/
//! `ArrayListUnmanaged`) eklenir; bir sonraki `spawn` önce havuzu dener.

const std = @import("std");
const atomic_compat = @import("atomic_compat.zig");
const thread_spawn = @import("thread_spawn.zig");
const task_arg = @import("task_arg.zig");
/// Görev girişi argüman tipi (bkz. `task_arg.zig`).
pub const TaskArg = task_arg.TaskArg;
pub const taskArg = task_arg.taskArg;
const builtin = @import("builtin");
const posix = std.posix;

/// Faz F.0.7 (bkz. plan dosyası "Kritik düzeltme #3"in çözümü): `Scheduler.
/// init`in `std.Thread.getCurrentId()` çağrısını gate'lemek İçİn.
/// `+atomics` açık wasm (ADR-015) iş parçacıklı olduğundan yerel (freestanding olmayan) yolları kullanır; çıplak donanım/tek iş parçacıklı wasm "freestanding" kalır.
const is_freestanding = (builtin.os.tag == .freestanding or builtin.os.tag == .other) and !(builtin.cpu.arch.isWasm() and std.Target.wasm.featureSetHas(builtin.cpu.features, .atomics));

const fiber_mod = @import("fiber.zig");
const Fiber = fiber_mod.Fiber;
const Context = fiber_mod.Context;
const io_reactor = @import("io_reactor.zig");
/// wasm32 `--asyncify`: tüm program host'a (JS olay döngüsüne) dönmek üzere askıya alınabilir (`asyncify.hostSuspend`, spec §3.351): hazır fiber kalmayıp bir fiber
/// host'tan sonuç bekliyorsa (`waiting_on_host > 0`) `run` programı askıya alır.
const host_async = if (builtin.cpu.arch.isWasm()) @import("wasm_options").asyncify else false;
const asyncify_mod = if (host_async) @import("asyncify.zig") else struct {};
const IoReactor = io_reactor.IoReactor;
/// Faz MN.4/5.8: `SpinLock`in TEK doğruluk kaynağı `runtime/async_rt/
/// spinlock.zig`ye taşındı (bkz. onun belge notu) — `runtime/alloc/asap.zig`
/// BURADAN KESİNLİKLE İTHAL EDİLEMEZ: `fiber.zig`/`scheduler.zig`/
/// `channel.zig`/`io.zig` BİLİNÇLİ olarak `runtime/alloc/`den (dolayısıyla
/// `runtime/stdlib_shims`den) BAĞIMSIZ kalacak şekilde tasarlanmıştır
/// (bkz. `build.zig`nin `async-rt-test` adımı — Windows CI'ın kullandığı,
/// `noxrt`in TAMAMINI BEKLEMEDEN SADECE bu katmanı doğrulayan standalone
/// hedef, VE `scheduler_test`/`channel_test`in `runtime/async_rt/
/// scheduler.zig`yi KENDİ modül KÖKÜ olarak kullanması).
const SpinLock = @import("spinlock.zig").SpinLock;

/// Bekletilen büyük (standart dışı boyutlu) yığın sayısı üst sınırı (zamanlayıcı başına).
const MAX_POOLED_BIG_STACKS: usize = 4;

/// Perf P0.4 (v2.2.152) — standart yığın havuzu politikası (M:N):
/// - **İşçi-yerel havuz** (`Scheduler.stack_pool`): kilitsiz; `releaseStack` önce buraya koyar, `acquireStack` önce buradan alır.
/// - **Aktarım** (yalnız havuzlu modda, `shared_stacks != null`): yerel havuz `LOCAL_STACK_POOL_HIGH`a ulaşınca en üstteki `STACK_TRANSFER_BATCH`
///   yığın TEK kilitle `SharedStackPool`a taşınır; yerel havuz boşken önce paylaşılan havuzdan `STACK_TRANSFER_BATCH`e kadar yığın geri alınır.
///   Gerekçe: M:N'de görevi spawn eden işçi (yığını edinen) ile bitiren işçi (yığını geri veren) çoğu zaman FARKLIdır; aktarım olmadan
///   spawn eden işçinin havuzu hiç dolmaz, her dalga taze `mmap` + ilk-dokunuş sayfa hatası öder ve diğer işçilerin havuzları şişer (ölçüm: 20 işçide
///   aynı 50k dalgası tekrarlandıkça RSS ~0,6 → ~2,2 GB, tek işçide ise havuz yeniden kullanımıyla dalga ~5× hızlı).
/// - **Taze tahsis**: iki havuz da boşsa POSIX'te `fiber_mod.allocGuardedStackBatch` ile toplu (tek `mmap`, yığın başına bir koruma `mprotect`);
///   toplu boyut zamanlayıcı başına 1'den başlayıp her boş-havuz isabetinde ikiye katlanır (`MAX_FRESH_STACK_BATCH`e kadar) — az fiber açan
///   programlar gereksiz adres alanı ayırmaz. Fazlalar (hiç dokunulmamış, RSS'siz) yerel havuza girer.
/// - **Sınır / boşaltma**: havuzlar (önceki tek-işçi davranışıyla aynı) eşzamanlı canlı fiber TEPE sayısıyla sınırlıdır ve program/havuz ömrü
///   boyunca küçültülmez; yığınlar `Scheduler.deinit` (yerel) ve `WorkerPool.destroy` (paylaşılan → `SharedStackPool.deinit`) ile işletim
///   sistemine geri verilir. Koruma sayfası her yığının HEMEN ALTINDA kalır; havuzdan yeniden kullanım korumaya dokunmaz.
const LOCAL_STACK_POOL_HIGH: usize = 64;
const STACK_TRANSFER_BATCH: usize = 32;
const MAX_FRESH_STACK_BATCH: usize = 32;

const StackSlice = []align(fiber_mod.STACK_ALIGN) u8;

/// Perf P0.4: havuzdaki TÜM işçilerin paylaştığı standart-boyut yığın aktarım havuzu (bkz. yukarıdaki politika notu). Global DEĞİLDİR
/// (İlke #6): `WorkerPool`un bir alanıdır, `PoolLink.shared_stacks` ile açıkça geçirilir ve `WorkerPool.destroy` (tüm işçiler `join`
/// edildikten SONRA) `deinit` eder. Yalnızca standart `STACK_SIZE` yığınlar girer.
pub const SharedStackPool = struct {
    lock: SpinLock = .{},
    stacks: std.ArrayListUnmanaged(StackSlice) = .empty,
    allocator: std.mem.Allocator,

    pub fn init(allocator: std.mem.Allocator) SharedStackPool {
        return .{ .allocator = allocator };
    }

    /// Tüm yığınları işletim sistemine geri verir. Yalnızca hiçbir işçi artık havuza erişmezken (join sonrası) çağrılır.
    pub fn deinit(self: *SharedStackPool) void {
        for (self.stacks.items) |s| fiber_mod.freeGuardedStack(s);
        self.stacks.deinit(self.allocator);
    }

    /// `items`i havuza ekler. OOM'da `false` döner (çağıran yığınları kendisi serbest bırakmalıdır).
    fn pushMany(self: *SharedStackPool, items: []const StackSlice) bool {
        self.lock.lock();
        defer self.lock.unlock();
        self.stacks.appendSlice(self.allocator, items) catch return false;
        return true;
    }

    /// En çok `dst`nin boş kapasitesi kadar yığını `dst`e taşır; taşınan sayıyı döner.
    fn popInto(self: *SharedStackPool, dst: *std.ArrayListUnmanaged(StackSlice)) usize {
        const room = dst.capacity - dst.items.len;
        if (room == 0) return 0;
        self.lock.lock();
        defer self.lock.unlock();
        const n = @min(room, self.stacks.items.len);
        const start = self.stacks.items.len - n;
        dst.appendSliceAssumeCapacity(self.stacks.items[start..]);
        self.stacks.shrinkRetainingCapacity(start);
        return n;
    }

    pub fn count(self: *SharedStackPool) usize {
        self.lock.lock();
        defer self.lock.unlock();
        return self.stacks.items.len;
    }
};
/// Faz MN.4/5.8: `chase_lev_deque.zig` (MN.3a) TAMAMEN bağımsız (SADECE
/// std/builtin) — `runtime/async_rt/`nin AYNI "runtime/alloc/den bağımsız"
/// sınırı İçİNDE GÜVENLE İTHAL EDİLEBİLİR. **`worker_pool.zig` İSE ASLA
/// İTHAL EDİLEMEZ** — `asap.zig`ye (dolayısıyla `runtime/alloc/`e)
/// bağımlı OLDUĞUNDAN, `Scheduler`nin havuz-farkındalılığı BURADA
/// `worker_pool.Worker`/`WorkerPool`nin TAM TİPLERİNE DEĞİL, SADECE
/// bu dosyanın (`own_slot`/`sibling_deques`/`pool_*` alanları — aşağıya
/// bkz.) TANIMLADIĞI İLKEL (std-only) tiplere DAYANIR — `bridge.zig`nin
/// `nox_async_init`i (HEM `scheduler.zig`yi HEM `worker_pool.zig`yi
/// SINIRSIZ ithal edebilen TAM `noxrt_mod` bağlamında) `WorkerPool`dan
/// bu İLKEL değerleri ÇIKARIP `attachToPool`e GEÇİRİR (bkz. onun belge
/// notu) — İKİ dosya birbirini HİÇ TANIMAZ.
const chase_lev_deque = @import("chase_lev_deque.zig");
const Deque = chase_lev_deque.ChaseLevDeque(*Fiber, 256);
/// Faz MN.6: self-pipe yardımcıları BURAYA taşındı — bkz. onun modül üstü
/// notu (`cycle_detector.zig`nin STW round'unu `signalWakeFd` İLE
/// UYANDIRABİLMESİ İçİn gereken paylaşım).
const self_pipe = @import("self_pipe.zig");
const slot_stat = @import("slot_stat.zig");

/// Faz MN.6: `attachToPool`in TEK parametresi — `own_slot`/`sibling_deques`
/// + havuz-çapında YEDİ atomik/fonksiyon işaretçisinin TAMAMINI TEK bir
/// struct'a SARAR (ARTIK ~11 alan, ayrı parametreler OLARAK sürdürülemez).
/// `bridge.zig`nin `nox_async_init`i (HEM `scheduler.zig`yi HEM `worker_
/// pool.zig`yi İTHAL EDEBİLEN, SINIRSIZ bağlam) `WorkerPool`dan bu İLKEL
/// değerleri ÇIKARIP İNŞA EDER.
pub const PoolLink = struct {
    own_slot: usize,
    sibling_deques: []const *Deque,
    live_count: *std.atomic.Value(usize),
    waiting_on_io: *std.atomic.Value(usize),
    idle_workers: *std.atomic.Value(usize),
    /// Bkz. `asap.RuntimeState.pool_ready_total`.
    ready_total: *std.atomic.Value(usize),
    /// Faz MN.8, Bulgu B: `poolWideDeadlockCheck`nin epoch-doğrulamalı
    /// kök-neden düzeltmesi İçİn (bkz. `asap.RuntimeState`nin `pool_
    /// activity_epoch`inin AYNI belge notu).
    activity_epoch: *atomic_compat.Value(u64),
    /// Faz MN.6: STW bariyerinin ÜÇ paylaşılan atomiği (bkz. `asap.
    /// RuntimeState`nin AYNI-adlı alanlarının belge notu).
    stw_requested: *std.atomic.Value(bool),
    stw_arrived: *std.atomic.Value(usize),
    stw_sense: *std.atomic.Value(bool),
    /// Faz [YENİ] (bkz. plan dosyası "STW bariyeri kilitlenmesi düzeltmesi"
    /// — bkz. `asap.PoolExtension.pool_stw_lock`in belge notu, GERÇEK bir
    /// gdb backtrace'İYLE bulunan yarışın TAM açıklaması).
    stw_lock: *SpinLock,
    active_workers: *std.atomic.Value(usize),
    stw_round_n: *std.atomic.Value(usize),
    /// v2.1.142: başlatılmış işçi sayısına (büyüyebilen havuz) ve bu işçinin ilerleme damgasına işaretçiler; `null` = sabit havuz (eski davranış).
    started_workers: ?*std.atomic.Value(usize) = null,
    my_stat: ?*slot_stat.SlotStat = null,
    /// Perf P0.4: havuz-çapında yığın aktarım havuzu (bkz. `SharedStackPool`); `null` = yalnız işçi-yerel havuz (eski davranış).
    shared_stacks: ?*SharedStackPool = null,
    /// Faz MN.6: HER worker'ın wake-fd YAZMA ucuna işaretçilerin dizisi
    /// (`RuntimeState.pool_wake_fds`e karşılık gelir, AYNI `own_slot`
    /// İNDEKSİYLE) — `attachToPool`, KENDİ `wake_write_fd`sini `wake_fds
    /// [own_slot]`e YAYINLAR (bkz. `cycle_detector.zig`nin BUNU nasıl
    /// KULLANDIĞI İçİn `self_pipe.zig`nin modül üstü notu).
    wake_fds: []std.atomic.Value(i32),
    /// Faz MN.6: `nox_cycle_collect`e (Zig FONKSİYON DEĞERİ olarak,
    /// `extern fn`e BİLE GEREK YOK — bkz. proje planı, tasarım #3)
    /// enjekte edilen işaretçi. `scheduler.zig` `cycle_detector.zig`yi
    /// (dolayısıyla `runtime/alloc/`i) ASLA İTHAL ETMEZ — standalone
    /// `async-rt-test` sınırı BÖYLECE KORUNUR.
    collect_fn: *const fn (rt: ?*anyopaque) callconv(.c) void,
    rt: ?*anyopaque,
};

/// Faz MN.9.1: "BU OS iş parçacığı ŞU AN HANGİ `Scheduler`ı ÇALIŞTIRIYOR"
/// sorusunun standalone (`runtime/alloc/`den BAĞIMSIZ) doğruluk kaynağı.
/// `bridge.zig`nin `g_scheduler`ı (Scheduler struct'ının KENDİSİNİ TLS'te
/// TUTAN, "full" dünyanın threadlocal'ı) `nox_async_init`/`nox_async_deinit`
/// SIRASINDA `setCurrentScheduler`İLE BUNU eşitler (bkz. onun belge notu).
///
/// **BULUNAN, AYRI bir GERÇEK hata İçİn eklendi (Faz MN.9.1):** `Channel(T).
/// send`/`recv` ESKİDEN `self.scheduler`i (OLUŞTURMA-ANINDA SABİTLENEN bir
/// alan) `.current`/`suspendCurrent`/`markReady` İçİn kullanıyordu — checker'ın
/// `isSpawnParamSafeType`si BİR `Channel[T]`nin `spawn`e argüman OLARAK
/// GEÇİRİLMESİNE İZİN VERDİĞİNDEN (M:N iş-çalma ALTINDA, ÇALINABİLİR bir
/// alt göreve), OLUŞTURAN fiber'DAN BAŞKA bir fiber BU Channel'ı KULLANIRSA
/// (VE o fiber BAŞKA bir worker'a ÇALINDIYSA) `self.scheduler` ARTIK GERÇEKTEN
/// ÇALIŞAN worker'ı DEĞİL, OLUŞTURAN worker'ı GÖSTERİYORDU — `.current`/
/// `suspendCurrent`/`markReady` YANLIŞ worker'ın durumuna dokunuyordu.
/// `currentScheduler()` (ÇAĞIRANIN KENDİ, GERÇEKTEN ÇALIŞAN worker'ının
/// scheduler'ı) BU YÜZDEN `self.scheduler` YERİNE kullanılmalıdır.
/// Bulundu (bkz. proje belleği "v4 pre20 stdlib roadmap"): `threadlocal
/// var` freestanding'de GERÇEK bir #GP çökmesine yol AÇIYORDU — bare-metal
/// kernel'in boot zinciri (`boot.S`) HİÇBİR ZAMAN TLS kurmaz (`FS_BASE`
/// MSR'ı HİÇ initialize EDİLMEZ), bu YÜZDEN `%fs:offset`-bağıl bir erişim
/// anlamsız bir adrese çözümleniyordu (GERÇEK bir QEMU/GDB oturumuyla
/// KANITLANDI — bkz. `nox_async_init`in `g_scheduler = Scheduler.init(...)`
/// ataması). Çözüm: freestanding (HER ZAMAN tek-çekirdekli, GERÇEK OS
/// iş parçacığı ASLA YOK) İçİn düz (threadlocal OLMAYAN) bir `var`a
/// düşülür — hosted'da (`is_freestanding == false`, comptime'da ELENİR)
/// `threadlocal` davranışı BİREBİR DEĞİŞMEDEN kalır.
const CurrentSchedulerSlot = if (is_freestanding) struct {
    var value: ?*Scheduler = null;
} else struct {
    threadlocal var value: ?*Scheduler = null;
};
pub fn currentScheduler() ?*Scheduler {
    return CurrentSchedulerSlot.value;
}
pub fn setCurrentScheduler(s: ?*Scheduler) void {
    CurrentSchedulerSlot.value = s;
}

pub const Scheduler = struct {
    allocator: std.mem.Allocator,
    ready: std.ArrayListUnmanaged(*Fiber) = .empty,
    /// Faz MN.4/5: `ready`yi korur — HEM YEREL (worker KENDİ fiber'ını
    /// uyandırır, ÇOK SIK) HEM YABANCI (havuzdaki BAŞKA bir worker `task.
    /// scheduler` ÜZERİNDEN bir waiter'ı uyandırır, NADİR) yol AYNI, TEK
    /// kilidi kullanır — bkz. `markReady`/`run`. Çekişmesiz `cmpxchgWeak`
    /// UCUZ olduğundan havuzsuz/tek-iş-parçacıklı kullanımda da HER ZAMAN
    /// AKTİF (dallanma YOK, TEK kod yolu HER ZAMAN doğru).
    ready_lock: SpinLock = .{},
    /// Zamanlayıcı döngüsünün (fiber DIŞI, "kök") bağlamı — bir fiber'a
    /// `resume_` edildiğinde buraya "geri dönülür".
    root_ctx: Context = .{},
    /// Şu an ÇALIŞAN fiber (zamanlayıcı döngüsünün kendisi çalışırken null).
    current: ?*Fiber = null,
    /// Henüz BİTMEMİŞ (canlı) görev sayısı — hazır kuyruk boşken bu sıfır
    /// değilse TÜM canlı görevler bloke demektir (bkz. `run`).
    live_count: usize = 0,
    /// Tamamlanmış fiber'lardan geri dönüştürülen, henüz yeniden kullanılmamış
    /// yığınların havuzu — bkz. modül üstü not.
    stack_pool: std.ArrayListUnmanaged([]align(fiber_mod.STACK_ALIGN) u8) = .empty,
    /// Standart dışı boyutlu (büyük) yığınlar için ayrı havuz (en çok `MAX_POOLED_BIG_STACKS` tutulur); bkz. `acquireStackSized`.
    big_stack_pool: std.ArrayListUnmanaged([]align(fiber_mod.STACK_ALIGN) u8) = .empty,
    /// Perf P0.4: bir sonraki taze toplu yığın tahsisinin boyutu (1 → `MAX_FRESH_STACK_BATCH`, bkz. `LOCAL_STACK_POOL_HIGH` üstündeki politika notu).
    fresh_stack_batch: usize = 1,
    /// Perf P0.4: havuzlu modda paylaşılan yığın aktarım havuzu (`attachToPool` kurar); `null` = yalnız yerel havuz.
    shared_stacks: ?*SharedStackPool = null,
    /// D.0 (bkz. nox-teknik-spesifikasyon.md §3.29): gerçek G/Ç hazır-olma
    /// bildirimi için kqueue reaktörü.
    reactor: IoReactor,
    /// Şu an bir G/Ç olayı BEKLEYEN (`suspendForIo` ile askıya alınmış)
    /// fiber sayısı — `run`ün deadlock kararını GENİŞLETİR: hazır kuyruk
    /// boş VE `waiting_on_io > 0` İSE bu bir deadlock DEĞİLDİR, `reactor.poll`
    /// çağrılıp beklenir (bkz. `run`).
    waiting_on_io: usize = 0,
    /// wasm32 `--asyncify`: host'tan (ör. `fetch`) sonuç bekleyen (`suspendForHost`) fiber sayısı; `run` hazır fiber kalmayınca programı host'a döndürür.
    waiting_on_host: usize = 0,
    /// Faz MN.4/5: bu zamanlayıcının `init()` SIRASINDA kaydedilen sahibi —
    /// `markReady`nin ÇAĞIRAN iş parçacığının KENDİ zamanlayıcısı MI
    /// (yerel, ÇOK SIK) YOKSA YABANCI (havuzdaki BAŞKA bir worker, NADİR)
    /// MI olduğunu ayırt etmesi İçİn — SADECE `worker != null` İKEN
    /// anlamlıdır (bkz. `markReady`).
    owner_tid: thread_spawn.Id = undefined,
    /// Faz MN.4/5.8: havuzdaki KENDİ konumu (`attachToPool`in `own_slot`
    /// parametresi) — SADECE `pool_live_count != null` İKEN anlamlıdır.
    own_slot: usize = 0,
    /// Faz MN.4/5.8: havuzdaki TÜM worker'ların deque'lerine (KENDİSİ
    /// DAHİL, `own_slot` İNDEKSİNDE) İşaretçilerin dizisi — `bridge.zig`
    /// TARAFINDAN `WorkerPool.deque_list`den GEÇİRİLİR (bkz. modül üstü
    /// not). BOŞ dizi (`&.{}`) İSE havuzsuz kullanım.
    sibling_deques: []const *Deque = &.{},
    /// v2.1.142: büyüyebilen havuz için başlatılmış işçi sayısı ve bu işçinin ilerleme damgası (`null` = sabit havuz).
    started_workers: ?*std.atomic.Value(usize) = null,
    my_stat: ?*slot_stat.SlotStat = null,
    /// Faz MN.4/5.8: havuz-çapında YAKLAŞIK deadlock tespiti İçİn ÜÇ
    /// PAYLAŞILAN atomik sayaca DOĞRUDAN işaretçiler (bkz. `asap.
    /// RuntimeState`nin `pool_live_count`/`pool_waiting_on_io`/
    /// `pool_idle_workers`ı — `bridge.zig` `WorkerPool` ÜZERİNDEN BUNLARI
    /// ÇIKARIP GEÇİRİR). `null` İSE (BUGÜNKÜ, paylaşımsız kullanım)
    /// `markReady`/`run` DAVRANIŞI BİREBİR DEĞİŞMEZ — bu ÜÇ alan "havuzlu
    /// muyum" sorusunun TEK doğruluk kaynağıdır (`pool_live_count != null`).
    pool_live_count: ?*std.atomic.Value(usize) = null,
    pool_waiting_on_io: ?*std.atomic.Value(usize) = null,
    pool_idle_workers: ?*std.atomic.Value(usize) = null,
    pool_ready_total: ?*std.atomic.Value(usize) = null,
    /// Faz MN.8, Bulgu B: bkz. `PoolLink.activity_epoch`in belge notu.
    pool_activity_epoch: ?*atomic_compat.Value(u64) = null,
    /// Faz MN.6: STW bariyerinin ÜÇ paylaşılan atomiğine işaretçiler —
    /// `null` İSE (havuzsuz) `stwParticipate` HİÇ ÇALIŞMAZ (bkz. onun
    /// gövdesi, İLK satır).
    stw_requested: ?*std.atomic.Value(bool) = null,
    stw_arrived: ?*std.atomic.Value(usize) = null,
    stw_sense: ?*std.atomic.Value(bool) = null,
    /// Faz [YENİ]: bkz. `PoolLink`in AYNI-adlı alanlarının belge notu.
    stw_lock: ?*SpinLock = null,
    active_workers: ?*std.atomic.Value(usize) = null,
    stw_round_n: ?*std.atomic.Value(usize) = null,
    /// Faz MN.6: BU worker'ın KENDİ "sense" biti — PAYLAŞILMAZ, SADECE
    /// bu `Scheduler`ın KENDİ iş parçacığı OKUR/YAZAR (bkz. proje planı,
    /// "sense-reversing barrier" tasarım notu — TEK bir paylaşılan bayrağın
    /// YENİDEN KULLANIMININ ABA-tipi bir bariyer-kilitlenmesi YARATTIĞI
    /// bulundu, düzeltmesi BUDUR).
    stw_local_sense: bool = false,
    /// Faz MN.6: `nox_cycle_collect`e (bkz. `PoolLink`in AYNI-adlı alanının
    /// belge notu) enjekte edilen fonksiyon işaretçisi + onu ÇAĞIRMAK İçİn
    /// gereken `rt`.
    collect_fn: ?*const fn (rt: ?*anyopaque) callconv(.c) void = null,
    rt: ?*anyopaque = null,
    /// Faz MN.4/5: çapraz-worker uyandırma İçİn self-pipe ÇİFTİ — SADECE
    /// `attachToPool` çağrıldığında (havuzlu kullanım) kurulur, AKSİ HALDE
    /// `null` kalır.
    wake_read_fd: ?posix.fd_t = null,
    wake_write_fd: ?posix.fd_t = null,
    /// Runtime darboğaz planı R1 (v2.2.205): bu zamanlayıcı uyandırma borusunda/reaktörde BLOKE mi (`parkBegin`/`parkEnd`). Yabancı `markReady` yalnız `true` iken
    /// boruya bayt yazar; meşgul bir işçiye her çapraz uyandırmada bir `write` sistem çağrısı (bloke eden 50k fiber deseninde ~%40 süre) artık yapılmaz.
    parked: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),
    /// Wake-fd'nin reaktöre KAYDI İçİn sahte, ASLA GERÇEKTEN resume EDİLMEYEN
    /// bir "fiber" yer tutucusu — `markReady` bunun ADRESİNİ gördüğünde hazır
    /// kuyruğa EKLEMEK yerine SADECE byte'ı tüketip fd'yi YENİDEN kaydeder
    /// (bkz. `armWakeFd`/`markReady`). İÇERİĞİ HİÇBİR ZAMAN okunmaz/yazılmaz
    /// (`undefined` GÜVENLİDİR) — SADECE ADRESİ bir kimlik olarak kullanılır.
    wake_sentinel: Fiber = undefined,
    wake_ctx: io_reactor.WaitCtx = undefined,
    /// UR-011 (Host ABI görevleri): `run()` döngüsüne bağlanan host kancası — `what`: 0 = her turun başı (fiber dilimleri arası; yeni görev enjeksiyonu), 1 = reaktörde BLOKLAMADAN önce, 2 = bloklamadan sonra.
    /// Host, 1'de bağlam kilidini bırakır, 2'de geri alır (böylece görevler beklerken host çağrıları ilerler). `null` (varsayılan) = davranış DEĞİŞMEZ.
    host_hook: ?*const fn (?*anyopaque, u8) callconv(.c) void = null,
    host_hook_ctx: ?*anyopaque = null,
    /// v2.9.19 (FD3.3): dış uyandırıcı (`nox.tasks.set_waker`). Başka bir iş parçacığı bu zamanlayıcıya bir fiber hazır ettiğinde
    /// (`markReady`nin yabancı yolu) çağrılır; host olay döngüsü uyanıp `poll_ready_until` çağırır. C imzası `void fn(void* ctx)`;
    /// herhangi bir iş parçacığından çağrılabilir, Nox kodu çalıştırmaz. `null` = davranış değişmez.
    /// Atomik okunur/yazılır (yabancı iş parçacıkları `markReady`de okur): önce bağlam, sonra işlev yayımlanır.
    ext_waker: ?*const fn (?*anyopaque) callconv(.c) void = null,
    ext_waker_ctx: ?*anyopaque = null,
    /// v2.9.19 (FD3.3): fiber içinden `poll_ready_until` — açık "yoklama penceresi". `poll_waiter` sırasını bırakmış çağıran fiber'dır;
    /// `run()` pencere boyunca çalıştırdığı her başka fiber'ı sayar (`poll_ran`), `poll_left` biter, süre (`poll_deadline`, ns; 0 = yok)
    /// dolar ya da hazır iş kalmazsa (G/Ç bir kez engellemeden yoklandıktan sonra) çağıranı hemen sürdürür. Yalnız bu zamanlayıcının kendi
    /// iş parçacığı dokunur (çağıran fiber ve `run()` aynı iş parçacığında).
    poll_waiter: ?*Fiber = null,
    poll_left: usize = 0,
    poll_ran: usize = 0,
    poll_deadline: u64 = 0,
    poll_io_done: bool = false,

    pub fn init(allocator: std.mem.Allocator) !Scheduler {
        // Faz F.0.7 (bkz. plan dosyası "Kritik düzeltme #3"in çözümü):
        // `std.Thread.getCurrentId()` freestanding'de (OS iş parçacığı
        // KAVRAMI YOK, Zig'in KENDİ `UnsupportedImpl`i `@compileError`
        // verir) HİÇ ÇAĞRILAMAZ — TEK/tek-çekirdekli bir programda "sahibin
        // kimliği" ANLAMSIZDIR, SABİT `0` YETERLİDİR (`markReady`nin
        // `owner_tid` karşılaştırması SADECE `pool_live_count != null`
        // İKEN anlamlı — freestanding'de HİÇBİR ZAMAN GERÇEK bir havuz
        // OLAMAYACAĞINDAN bu YOL zaten ÇALIŞMAZ).
        const tid: thread_spawn.Id = if (comptime is_freestanding) 0 else thread_spawn.currentId();
        return .{ .allocator = allocator, .reactor = try IoReactor.init(), .owner_tid = tid };
    }

    pub fn deinit(self: *Scheduler) void {
        self.reactor.deinit();
        self.ready.deinit(self.allocator);
        for (self.stack_pool.items) |stack| fiber_mod.freeGuardedStack(stack);
        self.stack_pool.deinit(self.allocator);
        for (self.big_stack_pool.items) |stack| fiber_mod.freeGuardedStack(stack);
        self.big_stack_pool.deinit(self.allocator);
        if (self.wake_read_fd) |fd| self_pipe.closeSelfPipeFd(fd);
        if (self.wake_write_fd) |fd| self_pipe.closeSelfPipeFd(fd);
    }

    /// Faz MN.4/5: bu zamanlayıcıyı bir `WorkerPool`e BAĞLAR — `bridge.zig`nin
    /// `nox_async_init`i, `rt`nin `RuntimeState.worker_pool`u SET İSE bunu
    /// OTOMATİK çağırır (bkz. onun belge notu). Self-pipe kurar VE HEMEN
    /// reaktöre kaydeder (`armWakeFd`) — `run`, İLK `reactor.poll()`
    /// çağrısından İTİBAREN çapraz-worker uyandırmaya HAZIR olur.
    pub fn attachToPool(self: *Scheduler, link: PoolLink) !void {
        self.own_slot = link.own_slot;
        self.sibling_deques = link.sibling_deques;
        self.started_workers = link.started_workers;
        self.my_stat = link.my_stat;
        self.shared_stacks = link.shared_stacks;
        self.pool_live_count = link.live_count;
        self.pool_waiting_on_io = link.waiting_on_io;
        self.pool_idle_workers = link.idle_workers;
        self.pool_ready_total = link.ready_total;
        self.pool_activity_epoch = link.activity_epoch;
        self.stw_requested = link.stw_requested;
        self.stw_arrived = link.stw_arrived;
        self.stw_sense = link.stw_sense;
        self.stw_lock = link.stw_lock;
        self.active_workers = link.active_workers;
        self.stw_round_n = link.stw_round_n;
        self.collect_fn = link.collect_fn;
        self.rt = link.rt;
        const fds = try self_pipe.makeSelfPipe();
        self.wake_read_fd = fds[0];
        self.wake_write_fd = fds[1];
        self.armWakeFd();
        // Faz MN.6: KENDİ wake-fd'mizin YAZMA ucunu YAYINLA — `cycle_
        // detector.zig`nin YENİ bir STW round'u BAŞLATTIĞINDA (bkz.
        // `nox_cycle_possible_root`) TÜM worker'ları uyandırabilmesi İçİn.
        // Windows'ta `wake_write_fd == null` OLDUĞUNDAN (bkz. `self_pipe.
        // zig`) bu adım SESSİZCE ATLANIR — YENİ bir regresyon DEĞİL,
        // wake-fd mekanizmasının KENDİSİ ZATEN Windows'ta YOK.
        // wasm32'de (wasi ya da freestanding) uyandırma borusu yoktur: işçiler kısa beklemelerle yoklar (bkz. `self_pipe.zig`).
        if (builtin.os.tag != .windows and comptime !builtin.cpu.arch.isWasm()) {
            if (self.wake_write_fd) |wfd| {
                link.wake_fds[link.own_slot].store(@intCast(wfd), .release);
            }
        }
    }

    /// Faz MN.4/5.8: `sibling_deques[own_slot]` — BU worker'ın KENDİ
    /// deque'i (spawn/pop İçİn). `sibling_deques.len == 0` (havuzsuz —
    /// QBE'nin bağımsız worker'ları, tek-worker `nox.http.serve()`) İKEN
    /// `null` döner.
    /// Faz MN.12: `pub` — `runtime/stdlib_shims/http_server.zig`nin
    /// `serveImpl`i de (`acquireStack`/`releaseStack` GİBİ, bkz. onların
    /// AYNI gerekçeli belge notu) ARTIK bunu ÇAĞIRIYOR: kabul edilen
    /// bağlantı fiber'larını `spawn()`İLE BİREBİR AYNI "deque'e it, İLK-
    /// çalıştırmadan SONRA sabitlen" desenine taşıyıp `SO_REUSEPORT`nin
    /// (Faz MN.11) worker'lar arası dengesiz bağlantı dağılımını work-
    /// stealing İLE KENDİLİĞİNDEN düzeltilebilir hale getirmek İçİn
    /// (havuzsuz durumda `null` dönmesi SAYESİNDE QBE/tek-worker yolunda
    /// SIFIR davranış değişikliği).
    pub fn ownDeque(self: *Scheduler) ?*Deque {
        if (self.sibling_deques.len == 0) return null;
        return self.sibling_deques[self.own_slot];
    }

    fn armWakeFd(self: *Scheduler) void {
        const fd = self.wake_read_fd orelse return;
        self.wake_ctx = .{ .fiber = &self.wake_sentinel };
        self.reactor.register(fd, .read, &self.wake_ctx) catch {};
    }

    /// UR-011: havuzsuz bir zamanlayıcıyı BAŞKA iş parçacıklarından uyandırılabilir yapar (self-pipe + reaktör kaydı): host iş parçacığı yeni görev/iptal bildirdiğinde `wakeFromForeign`.
    pub fn enableWake(self: *Scheduler) !void {
        if (self.wake_read_fd != null) return;
        const fds = try self_pipe.makeSelfPipe();
        self.wake_read_fd = fds[0];
        self.wake_write_fd = fds[1];
        self.armWakeFd();
    }

    /// Reaktörde bloke olmuş zamanlayıcıyı uyandırır (herhangi bir iş parçacığından; `enableWake` çağrılmışsa).
    pub fn wakeFromForeign(self: *Scheduler) void {
        if (self.wake_write_fd) |fd| self_pipe.signalWakeFd(fd);
    }

    /// Havuzdan bir yığın alır (varsa); yoksa genel ayırıcıdan taze tahsis eder.
    /// Dil stabilizasyonu fazı §M.4: `pub` — `runtime/stdlib_shims/
    /// http_server.zig`nin bağlantı fiber'ları İÇİN de (`spawn`ın KENDİSİ
    /// GİBİ) havuzu KULLANABİLMESİ için (bkz. onun belge notu — ÖNCEDEN
    /// `Fiber.create`yi DOĞRUDAN çağırıp havuzu HİÇ KULLANMIYORDU).
    pub fn acquireStack(self: *Scheduler) ![]align(fiber_mod.STACK_ALIGN) u8 {
        if (self.stack_pool.pop()) |stack| {
            // GG.23: `NOX_STACK_PAINT` AYARLIYSA (varsayılan: HAYIR, SIFIR
            // maliyet) — bkz. `fiber_mod.paintStackForResearch`in belge
            // notu. Havuzdan geri kazanılan yığın da (taze tahsis GİBİ)
            // her EDİNİMDE YENİDEN boyanır (bir ÖNCEKİ kullanımın kalıntı
            // izlerini SİLER).
            fiber_mod.paintStackForResearch(stack);
            return stack;
        }
        // Perf P0.4: yerel havuz boş — havuzlu modda önce paylaşılan aktarım havuzundan toplu geri al (bkz. politika notu).
        if (self.shared_stacks) |sh| {
            if (self.stack_pool.ensureUnusedCapacity(self.allocator, STACK_TRANSFER_BATCH)) |_| {
                if (sh.popInto(&self.stack_pool) > 0) {
                    const stack = self.stack_pool.pop().?;
                    fiber_mod.paintStackForResearch(stack);
                    return stack;
                }
            } else |_| {}
        }
        // Faz MN.8, Bulgu C: TAZE yığınlar koruma-sayfalı tahsis edilir (bkz. `fiber_mod.allocGuardedStack`). Perf P0.4: POSIX'te uyarlamalı
        // boyutta TOPLU (`allocGuardedStackBatch`); fazlalar yerel havuza girer. Havuz listesi büyütülemezse tekli tahsise düşülür.
        var want = self.fresh_stack_batch;
        if (want > 1) self.stack_pool.ensureUnusedCapacity(self.allocator, want - 1) catch {
            want = 1;
        };
        var buf: [MAX_FRESH_STACK_BATCH]StackSlice = undefined;
        const n = try fiber_mod.allocGuardedStackBatch(buf[0..want]);
        if (self.fresh_stack_batch < MAX_FRESH_STACK_BATCH) self.fresh_stack_batch *= 2;
        for (buf[1..n]) |extra| self.stack_pool.appendAssumeCapacity(extra);
        const stack = buf[0];
        fiber_mod.paintStackForResearch(stack);
        return stack;
    }

    /// Standart `STACK_SIZE` dışında bir boyut isteyen fiber'lar için (ör. `std.http`+TLS). Aynı boyuttaki geri dönüştürülmüş yığın varsa onu verir. Boyut standartsa `acquireStack`.
    pub fn acquireStackSized(self: *Scheduler, size: usize) ![]align(fiber_mod.STACK_ALIGN) u8 {
        if (size == fiber_mod.STACK_SIZE) return self.acquireStack();
        var i: usize = self.big_stack_pool.items.len;
        while (i > 0) {
            i -= 1;
            if (self.big_stack_pool.items[i].len == size) {
                const stack = self.big_stack_pool.swapRemove(i);
                fiber_mod.paintStackForResearch(stack);
                return stack;
            }
        }
        const stack = try fiber_mod.allocGuardedStackSized(size);
        fiber_mod.paintStackForResearch(stack);
        return stack;
    }

    /// Bir yığını (artık kullanılmayan) genel ayırıcıya GERİ VERMEK yerine
    /// havuza ekler. Havuzun kendisi büyütülemezse (OOM — son derece
    /// olası değil ama Zig'in `try` sözleşmesi bunu ele almayı gerektirir),
    /// akışı bozmamak için bloğu doğrudan serbest bırakır. `pub` — bkz.
    /// `acquireStack`in AYNI gerekçesi.
    pub fn releaseStack(self: *Scheduler, stack: []align(fiber_mod.STACK_ALIGN) u8) void {
        // GG.23: `NOX_STACK_PAINT` AYARLIYSA — bkz. `fiber_mod.
        // measureStackHwmForResearch`in belge notu. Yığın havuza/genel
        // ayırıcıya GERİ VERİLMEDEN HEMEN ÖNCE (BU kullanımın yüksek-su-
        // işaretinin HÂLÂ okunabilir OLDUĞU SON an).
        fiber_mod.measureStackHwmForResearch(stack);
        if (!fiber_mod.isStandardStack(stack)) {
            // Büyük yığınlar: sınırlı havuz (bellek sayfaları dokunuldukça fiziksel olarak tutulur; çok sayıda büyük yığını bekletmeyiz).
            if (self.big_stack_pool.items.len >= MAX_POOLED_BIG_STACKS) {
                fiber_mod.freeGuardedStack(stack);
                return;
            }
            self.big_stack_pool.append(self.allocator, stack) catch fiber_mod.freeGuardedStack(stack);
            return;
        }
        self.stack_pool.append(self.allocator, stack) catch {
            fiber_mod.freeGuardedStack(stack);
            return;
        };
        // Perf P0.4: havuzlu modda yerel havuz eşiği aştıysa en üstteki bir grubu paylaşılan havuza aktar (bkz. politika notu).
        if (self.shared_stacks) |sh| {
            const len = self.stack_pool.items.len;
            if (len >= LOCAL_STACK_POOL_HIGH) {
                const keep = len - STACK_TRANSFER_BATCH;
                const moved = self.stack_pool.items[keep..];
                if (!sh.pushMany(moved)) {
                    for (moved) |s| fiber_mod.freeGuardedStack(s);
                }
                self.stack_pool.shrinkRetainingCapacity(keep);
            }
        }
    }

    /// Bir fiber'ı hazır kuyruğuna ekler — HEM ilk `spawn`da HEM bir görev
    /// tamamlanıp bekleyenini uyandırırken kullanılır. Faz MN.4/5: ARTIK
    /// `ready_lock` İLE korunuyor VE `wake_sentinel`i (bkz. onun belge
    /// notu) ÖZEL olarak ele alıyor; ÇAĞIRAN iş parçacığı bu zamanlayıcının
    /// SAHİBİ DEĞİLSE (havuzdaki YABANCI bir worker — bkz. `owner_tid`)
    /// kilitli `append` SONRASI wake-fd'ye bir bayt yazarak hedef worker'ı
    /// (`reactor.poll()`da BLOKE olmuş olsa BİLE) uyandırır.
    pub fn markReady(self: *Scheduler, fiber: *Fiber) void {
        if (fiber == &self.wake_sentinel) {
            // Wake-fd ateşledi — GERÇEK bir fiber DEĞİL, sadece byte'ı
            // tüket VE reaktöre YENİDEN kaydol (EV_ONESHOT/EPOLLONESHOT
            // her ateşlemeden sonra SÖKÜLÜR/silahsızlanır).
            if (self.wake_read_fd) |fd| self_pipe.drainWakeFd(fd);
            self.armWakeFd();
            return;
        }
        // Faz F.0.7 (bkz. plan dosyası "Kritik düzeltme #3"in çözümü):
        // `std.Thread.getCurrentId()` freestanding'de HİÇ ÇAĞRILAMAZ —
        // `self.pool_live_count`in KENDİSİ HER ZAMAN `null` OLACAĞINDAN
        // (F.2'nin capability sistemi GERÇEK bir WorkerPool'u freestanding'de
        // İMKANSIZ kıldığından) `is_foreign` HER ZAMAN `false` olurdu, bu
        // YÜZDEN çağrıyı TAMAMEN atlamak DAVRANIŞI DEĞİŞTİRMEZ.
        const is_foreign = if (comptime is_freestanding) false else (self.pool_live_count != null or self.host_hook != null or @atomicLoad(?*const fn (?*anyopaque) callconv(.c) void, &self.ext_waker, .acquire) != null) and thread_spawn.currentId() != self.owner_tid;
        // Sayaç, listeden ÖNCE artar (gözlemci hiçbir zaman gerçek sayıdan az görmez); bkz. `asap.RuntimeState.pool_ready_total`.
        if (self.pool_ready_total) |rt_total| _ = rt_total.fetchAdd(1, .acq_rel);
        self.ready_lock.lock();
        self.ready.append(self.allocator, fiber) catch @panic("OOM: could not grow the scheduler ready queue");
        self.ready_lock.unlock();
        if (is_foreign) {
            // Faz MN.8, Bulgu B: çapraz-worker bir uyandırma — BİR
            // worker'ın `poolWideDeadlockCheck`i TAM O ANDA "boş"
            // GÖRDÜĞÜ kendi ready/deque'sini BU EKLEMEDEN HEMEN ÖNCE
            // kontrol ETMİŞ olabileceğinden, epoch'u İŞARETLE — deadlock
            // İLANI, GÖZLEM PENCERESİ boyunca BU artışın OLMADIĞINI
            // KANITLAMAK ZORUNDA kalacak.
            if (self.pool_activity_epoch) |epoch| _ = epoch.fetchAdd(1, .release);
            // R1: yalnız hedef bloke ise (ya da boruyu kendi yöneten bir uyandırma sağlayıcısı varsa) sinyal; bkz. `parkBegin`.
            if (self.wake_write_fd) |fd| {
                if (self.parked.load(.seq_cst) or self_pipe.hasWakeProvider()) self_pipe.signalWakeFd(fd);
            }
            if (@atomicLoad(?*const fn (?*anyopaque) callconv(.c) void, &self.ext_waker, .acquire)) |wk| wk(@atomicLoad(?*anyopaque, &self.ext_waker_ctx, .acquire));
        }
    }

    /// v2.9.19 (FD3.3): `nox.tasks.poll_ready_until` — hazır fiber'lardan en çok `max_tasks` tanesini, ya da `budget_ns` dolana kadar
    /// çalıştırır ve çalıştırılan sayıyı döner; hiç beklemez. Hazır liste boşsa (havuzluysa kendi deque'i de) G/Ç reaktörü bir kez
    /// engellemeden yoklanır. `run()`ın aksine deadlock denetimi, çalma ve park yoktur: host olay döngüsü bunu tekrar tekrar çağırır,
    /// kalan iş programın sonundaki `run()` ile tamamlanır. Fiber içinden çağrılamaz (çağıran `self.current == null` denetler).
    /// `nox.tasks.set_waker`: `wake == null` kaydı kaldırır.
    pub fn setWaker(self: *Scheduler, wake: ?*const fn (?*anyopaque) callconv(.c) void, ctx: ?*anyopaque) void {
        @atomicStore(?*anyopaque, &self.ext_waker_ctx, ctx, .release);
        @atomicStore(?*const fn (?*anyopaque) callconv(.c) void, &self.ext_waker, wake, .release);
    }

    /// Fiber içinden (`self.current != null`): çağıran fiber sırayı bırakır; `run()` en çok `max_tasks` başka görevi ya da `budget_ns`
    /// dolana kadar çalıştırıp onu sürdürür. Dönen değer pencerede çalıştırılan görev sayısıdır.
    pub fn pollReadyFromFiber(self: *Scheduler, max_tasks: usize, budget_ns: u64) usize {
        if (max_tasks == 0) return 0;
        self.poll_waiter = self.current.?;
        self.poll_left = max_tasks;
        self.poll_ran = 0;
        self.poll_io_done = false;
        self.poll_deadline = if (budget_ns > 0) monotonicNs() +% budget_ns else 0;
        self.suspendCurrent();
        return self.poll_ran;
    }

    /// Pencere doldu mu (sayı ya da süre): doluysa bekleyen fiber'ı pencereden çıkarıp döner.
    fn takeDuePollWaiter(self: *Scheduler) ?*Fiber {
        const pw = self.poll_waiter orelse return null;
        const due = self.poll_left == 0 or (self.poll_deadline != 0 and monotonicNs() >= self.poll_deadline);
        if (!due) return null;
        self.poll_waiter = null;
        return pw;
    }

    pub fn pollReady(self: *Scheduler, max_tasks: usize, budget_ns: u64) usize {
        var n: usize = 0;
        var polled_io = false;
        const start = monotonicNs();
        while (n < max_tasks) {
            self.stwParticipate();
            if (self.host_hook) |hk| hk(self.host_hook_ctx, 0);
            self.ready_lock.lock();
            var maybe_fiber: ?*Fiber = if (self.ready.items.len > 0) self.ready.swapRemove(0) else null;
            self.ready_lock.unlock();
            if (maybe_fiber != null) if (self.pool_ready_total) |rt_total| {
                var cur = rt_total.load(.acquire);
                while (cur > 0) cur = rt_total.cmpxchgWeak(cur, cur - 1, .acq_rel, .acquire) orelse break;
            };
            if (maybe_fiber == null and self.pool_live_count != null) maybe_fiber = self.ownDeque().?.popBottom();
            const fiber = maybe_fiber orelse {
                if (polled_io) break;
                polled_io = true;
                const waiting = if (self.pool_waiting_on_io) |w| w.load(.monotonic) > 0 else self.waiting_on_io > 0;
                if (!waiting) break;
                _ = self.reactor.pollNow(self) catch 0;
                continue;
            };
            self.current = fiber;
            fiber.resume_(&self.root_ctx);
            self.current = null;
            if (fiber.finished) {
                if (self.pool_live_count) |plc| {
                    _ = plc.fetchSub(1, .release);
                } else {
                    self.live_count -= 1;
                }
                self.releaseStack(fiber.destroyKeepStack());
            }
            n += 1;
            if (budget_ns > 0 and monotonicNs() -% start >= budget_ns) break;
        }
        return n;
    }

    /// ŞU AN çalışan fiber tarafından çağrılır (yalnızca fiber bağlamında
    /// anlamlıdır): kontrolü zamanlayıcı döngüsüne geri verir. `markReady`
    /// TEKRAR çağrılana kadar hazır kuyruğuna EKLENMEZ — yani bu bir
    /// "bloke ol" ilkelidir (kooperatif "sırayı bırak" değil).
    pub fn suspendCurrent(self: *Scheduler) void {
        const fiber = self.current.?;
        fiber.yield();
    }

    /// `suspendCurrent` ile AYNI çağıran-fiber varsayımıyla, ama Task/Channel
    /// senkronizasyonu YERİNE bir G/Ç olayı (bkz. `io_reactor.zig`) bekler:
    /// ÖNCE reaktöre kaydolur (`fd` `filter` yönünde hazır olunca `waiter`ı
    /// BİR KEZ bildirir — bkz. `IoReactor.register`), `waiting_on_io`yu
    /// artırır, SONRA askıya alır. Fiber TEKRAR çalıştırıldığında (reaktör
    /// `poll` ile hazır kuyruğa koyduktan SONRA `run` sırası geldiğinde)
    /// `waiting_on_io` azaltılır. Çağıran (bkz. `runtime/async_rt/io.zig`)
    /// bu noktadan SONRA işlemi (accept/read/write) TEKRAR DENEMELİDİR —
    /// kqueue yalnızca "hazır" der, işlemin KENDİSİNİ YAPMAZ.
    pub fn suspendForIo(self: *Scheduler, fd: std.posix.fd_t, filter: io_reactor.Filter) void {
        const fiber = self.current.?;
        var ctx: io_reactor.WaitCtx = .{ .fiber = fiber };
        self.reactor.register(fd, filter, &ctx) catch @panic("kqueue register failed");
        self.waiting_on_io += 1;
        if (self.pool_waiting_on_io) |pwio| _ = pwio.fetchAdd(1, .monotonic);
        fiber.yield();
        self.waiting_on_io -= 1;
        if (self.pool_waiting_on_io) |pwio| _ = pwio.fetchSub(1, .monotonic);
    }

    /// Çağıran fiber'ı host bir sonuç iletene kadar (`markReady` ile uyandırılana dek) askıya alır. Yalnızca wasm32 `--asyncify`de anlamlıdır; `run` hazır fiber kalmayınca
    /// tüm programı host'a döndürür (`asyncify.hostSuspend`), host sonucu iletip `markReady` çağırınca döngü devam eder.
    pub fn suspendForHost(self: *Scheduler) void {
        const fiber = self.current.?;
        self.waiting_on_host += 1;
        fiber.yield();
        self.waiting_on_host -= 1;
    }

    /// Faz HH.7 (bkz. nox-teknik-spesifikasyon.md §3.68): `suspendForIo`
    /// İLE AYNI, ama `fd` `filter` yönünde hazır OLANA KADAR **VEYA**
    /// `timeout_ms` GEÇENE KADAR (HANGİSİ ÖNCE olursa) bekler — bkz.
    /// `io_reactor.zig`nin `registerWithTimeout`i. `ctx`, BU fonksiyonun
    /// KENDİ yığın çerçevesinde (fiber askıya ALINDIĞI SÜRECE CANLI kalan
    /// bellek) yaşar — `reactor.poll()`, fiber TEKRAR ÇALIŞTIRILMADAN ÖNCE
    /// `ctx.result`ı yazar, bu yüzden `fiber.yield()`DEN DÖNÜLDÜĞÜNDE
    /// sonuç ZATEN hazırdır.
    pub fn suspendForIoOrTimeout(self: *Scheduler, fd: std.posix.fd_t, filter: io_reactor.Filter, timeout_ms: u32) io_reactor.WaitResult {
        const fiber = self.current.?;
        var ctx: io_reactor.WaitCtx = .{ .fiber = fiber };
        self.reactor.registerWithTimeout(fd, filter, timeout_ms, &ctx) catch @panic("kqueue register failed");
        self.waiting_on_io += 1;
        if (self.pool_waiting_on_io) |pwio| _ = pwio.fetchAdd(1, .monotonic);
        fiber.yield();
        self.waiting_on_io -= 1;
        if (self.pool_waiting_on_io) |pwio| _ = pwio.fetchSub(1, .monotonic);
        return ctx.result;
    }

    /// Faz MN.6: kooperatif "dünyayı-durdur" (STW) bariyerine KATILIM —
    /// `run()`nün `while (true) { ... }` döngüsünün TAM İLK SATIRI olarak
    /// çağrılır, bu YÜZDEN HER ZAMAN `fiber.resume_()` ÇAĞRILARI ARASINDA
    /// çalışır (bir worker BURADAYKEN HİÇBİR fiber'ın ORTASINDA OLAMAZ) —
    /// `cycle_detector.zig`nin `nox_cycle_collect`i (mark/scan geçişinde
    /// BAŞKA nesnelerin refcount'unu ATOMİK OLMAYAN şekilde okur/yazar,
    /// bkz. onun belge notu) SADECE `collect_fn` BURADAN, TÜM `n` worker
    /// KANITLANMIŞ ŞEKİLDE bariyerdeyken ÇAĞRILDIĞINDAN GÜVENLİDİR.
    ///
    /// **"Sense-reversing barrier" — bkz. proje planı, tasarım #1:** TEK
    /// bir paylaşılan `bool`ün (HEM giriş kapısı HEM bekleme-koşulu
    /// OLARAK) YENİDEN KULLANILMASI, art arda İKİ round HIZLI
    /// tetiklendiğinde bir "straggler" worker'ın YANLIŞLIKLA SONRAKİ
    /// round'u "önceki round HÂLÂ sürüyor" SANIP SONSUZA KADAR BLOKE
    /// KALMASINA (TÜM sonraki toplama round'larının SESSİZCE DURMASINA)
    /// yol açan GERÇEK bir ABA-tipi hata İDİ — HER worker'ın KENDİ
    /// (paylaşılmayan) `stw_local_sense`i + PAYLAŞILAN `stw_sense`in
    /// SADECE round TAMAMLANDIĞINDA lider TARAFINDAN YAZILMASI BUNU
    /// yapısal olarak İMKANSIZ kılar.
    fn stwParticipate(self: *Scheduler) void {
        const reqp = self.stw_requested orelse return;
        if (!reqp.load(.acquire)) return;
        self.stw_local_sense = !self.stw_local_sense;
        const arrived = self.stw_arrived.?;
        // Faz [YENİ] (bkz. plan dosyası "STW bariyeri kilitlenmesi
        // düzeltmesi"): ARTIK SABİT `sibling_deques.len` DEĞİL — bu round
        // TALEP EDİLDİĞİNDE (`pool_stw_lock` ALTINDA) `pool_active_workers`in
        // O ANKİ değerinden KOPYALANAN, BU ROUND'a ÖZGÜ katılımcı sayısı
        // (bkz. `tryPermanentExit`/`nox_cycle_possible_root`). `reqp.load(
        // .acquire)`in (YUKARIDA) BU değerin YAZILMASINDAN (SIRALI olarak
        // ÖNCE, cycle_detector.zig'in `pool_stw_lock` ALTINDAKİ store'u)
        // SONRA TETİKLENEN release-store'u GÖRMESİ, release-acquire
        // senkronizasyonu SAYESİNDE BU okumanın da DOĞRU/GÜNCEL değeri
        // GÖRMESİNİ GARANTİ eder.
        const n = self.stw_round_n.?.load(.acquire);
        if (arrived.fetchAdd(1, .acq_rel) + 1 == n) {
            // SON varan → lider. TÜM n worker ARTIK KANITLANMIŞ şekilde
            // fiber'ın ORTASINDA DEĞİL — collect'i GÜVENLE çalıştırabiliriz.
            if (self.collect_fn) |f| f(self.rt);
            arrived.store(0, .release);
            // KRİTİK SIRA: ÖNCE `reqp`i temizle, SONRA straggler'ları
            // `stw_sense` ÜZERİNDEN SERBEST BIRAK — TERSİ (sense ÖNCE)
            // GERÇEK bir yarış İçERİR: uyanan bir straggler `stwParticipate`i
            // HEMEN TERK EDİP (bu testte/production `run()`nün döngüsünde)
            // GERİ DÖNÜP `reqp`i TEKRAR OKUYABİLİR — leader HENÜZ `reqp`i
            // TEMİZLEMEMİŞSE, straggler AYNI (ESKİ) round İçİn İKİNCİ KEZ
            // `stwParticipate`e GİRER (`local_sense`ini TEKRAR TERSİNE
            // ÇEVİRİP `arrived`e TEKRAR `fetchAdd` eder) — bu da `local_
            // sense`in kalıcı olarak SENKRONİZASYONUNU BOZAR (GERÇEKTEN
            // GÖZLEMLENDİ: `zig build test`in TAM takımında `Thread.yield()`
            // içinde SONSUZA KADAR dönen bir livelock). `reqp`i ÖNCE
            // temizlemek, `stw_sense`i acquire-load EDEN HER straggler'ın
            // (release-acquire senkronizasyonu SAYESİNDE) `reqp == false`yi
            // ZATEN GÖRMESİNİ GARANTİ eder — geri döndüğünde ya YENİ bir
            // GERÇEK round'u (reqp tekrar true İSE) ya HİÇBİR ŞEYİ (henüz
            // İSE) görür, ASLA ESKİ round'u TEKRAR görmez.
            reqp.store(false, .release);
            self.stw_sense.?.store(self.stw_local_sense, .release);
        } else {
            // K3 (2.3): 1 ms'lik yoklama her STW turuna ≤1 ms ek bariyer çıkış gecikmesi ekliyordu. Önce kısa bir yield döngüsü (lider çoğunlukla µs içinde biter), sonra 50 µs'lik uyku (Windows'ta `Sleep` zaten ≥1 ms).
            var spins: u32 = 0;
            while (self.stw_sense.?.load(.acquire) != self.stw_local_sense) {
                if (comptime is_freestanding or builtin.cpu.arch.isWasm()) {
                    sleepMs(1);
                } else if (spins < 200) {
                    spins += 1;
                    std.Thread.yield() catch {};
                } else {
                    sleepMicros(50);
                }
            }
        }
    }

    /// Faz [YENİ] (bkz. plan dosyası "STW bariyeri kilitlenmesi düzeltmesi"
    /// — GERÇEK bir gdb backtrace'İYLE bulunan yarışın DOĞRUDAN düzeltmesi):
    /// `run()`nün İKİ KALICI-çıkış noktası (aşağıda) bu yardımcıyı çağırır,
    /// `sibling_deques.len`e SABİT değil, `pool_active_workers`e DİNAMİK
    /// bağlı BİR katılımcı sayısı gerektiren STW bariyerinden GÜVENLE
    /// çıkabilmek İçİn. `pool_stw_lock` (bkz. `PoolExtension`nin AYNI-adlı
    /// alanının belge notu), "bu worker KALICI olarak çıkıyor" KARARIYLA
    /// "BAŞKA bir worker YENİ bir STW round'u TALEP EDİYOR" (cycle_detector.
    /// zig) kararını KARŞILIKLI-DIŞLAR — bu İKİSİ AYRI/bağımsız atomikler
    /// (`stw_requested`/`active_workers`) OLDUĞUNDAN, kilitSİZ hallerinde
    /// memory-ordering'in ÇÖZEMEYECEĞİ GERÇEK bir wall-clock TOCTOU yarışı
    /// vardı (BİR worker'ın plc==0/stw_requested==false GÖRDÜĞÜ TAM ANDA
    /// BAŞKA bir worker'ın stw_requested'ı true YAPMASI — ARALARINDA HİÇBİR
    /// happens-before edge OLMAYAN, GENUİNE eş zamanlı İKİ olay).
    ///
    /// `true` dönerse ÇAĞIRAN GÜVENLE `return`/`return error.Deadlock`
    /// edebilir (bu worker artık HİÇBİR STW round'unun beklediği sayıya
    /// DAHİL DEĞİL — `pool_active_workers` ZATEN azaltıldı). `false`
    /// dönerse (TAM O ANDA bir round TALEP EDİLDİĞİ İçİn, bu worker HÂLÂ
    /// beklenen sayıya DAHİL) ÇAĞIRAN `stwParticipate()`i çağırıp
    /// `continue` ETMELİDİR — round KAPANDIKTAN SONRA çıkış YENİDEN
    /// denenir (bir SONRAKİ `while(true)` turunda).
    fn tryPermanentExit(self: *Scheduler) bool {
        const lockp = self.stw_lock orelse return true; // havuzsuz — bariyer YOK
        lockp.lock();
        defer lockp.unlock();
        if (self.stw_requested) |reqp| {
            if (reqp.load(.monotonic)) return false;
        }
        if (self.active_workers) |aw| _ = aw.fetchSub(1, .monotonic);
        return true;
    }

    /// Faz MN.4: KENDİ deque'i BOŞ İKEN kardeşlerden (round-robin, KENDİ
    /// slotundan HEMEN SONRAKİNDEN başlayarak) TEK bir fiber çalmayı
    /// DENER — Cilk'in klasik "SADECE spawn edilmiş, henüz BAŞLAMAMIŞ
    /// görevler çalınabilir" basitleştirmesi (bkz. proje planı, tasarım
    /// #1): bir fiber BİR KEZ çalınıp ÇALIŞTIRILDIKTAN SONRA KALICI olarak
    /// bu worker'a SABİTLENİR (`markReady`nin `owner_tid` kontrolü bunu
    /// doğal olarak sağlar — bu fonksiyon SADECE İLK, hazır-kuyruğa HİÇ
    /// GİRMEMİŞ fiber'ları çalar).
    fn tryStealFromSiblings(self: *Scheduler) ?*Fiber {
        const siblings = self.sibling_deques;
        // büyüyebilen havuzda yalnız BAŞLATILMIŞ işçilerin kuyrukları taranır (`started_workers`); sabit havuzda tüm dilim
        const n = if (self.started_workers) |sw| @min(sw.load(.acquire), siblings.len) else siblings.len;
        if (n == 0) return null;
        var i: usize = 0;
        while (i < n) : (i += 1) {
            const idx = (self.own_slot + 1 + i) % n;
            if (idx == self.own_slot) continue;
            if (siblings[idx].steal()) |f| return f;
        }
        return null;
    }

    /// Faz MN.5: havuz-çapında YAKLAŞIK deadlock tespiti — bkz. proje
    /// planı, tasarım #4 ("Go'nun checkdead()'inin BASİTLEŞTİRİLMİŞ hali,
    /// TAM bir dağıtık-sonlanma algoritması DEĞİL"). Bu worker'ın KENDİ
    /// hazır kuyruğu+deque'i BOŞ VE kardeşlerden çalma BAŞARISIZ OLDUĞUNDA
    /// çağrılır. **KRİTİK doğruluk noktası**: `pool_live_count > 0` TEK
    /// BAŞINA deadlock'a İŞARET ETMEZ — BAŞKA bir worker HÂLÂ MEŞGUL
    /// olabilir (TAMAMEN NORMAL, dengesiz bir iş yükü) — bu YÜZDEN ÖNCE
    /// `self`i `pool_idle_workers`e SAYAR, SONRA SABİT KÜÇÜK bir sayıda
    /// KISA bekleme+yeniden-çalma-denemesi+yeniden-kontrol turu (ANLIK
    /// bir yarışı — ör. BAŞKA bir worker'ın TAM O ANDA bir `spawn` yapması
    /// — yanlış-pozitife çevirmemek İçİn) SONUNDA `pool_idle_workers ==
    /// (havuzdaki TOPLAM worker sayısı)` **VE** `pool_live_count > 0`
    /// **VE** `pool_waiting_on_io == 0` İSE deadlock İLAN eder — yani
    /// SADECE TÜM worker'lar AYNI ANDA boştaysa.
    /// **GERÇEK, Faz MN.7a'da DENEYEREK bulunan bir hata İçİn EKLENDİ**:
    /// `poolWideDeadlockCheck`nin (aşağıda) döngüsü SADECE `tryStealFrom
    /// Siblings`e (KARDEŞ DEQUE'LERİNİ kontrol eder) VE pool-çapında
    /// SAYAÇLARA (`live`/`waiting_io`/`idle`) bakıyordu — `self.ready`
    /// (BAŞKA bir worker'ın `markReady` İLE, kilit ALTINDA, ÇAPRAZ-worker
    /// EKLEDİĞİ hazır fiber'lar) HİÇ KONTROL EDİLMİYORDU. Somut senaryo:
    /// worker A `entry()`i askıya alır (`await t`), `t` BAŞKA bir worker
    /// TARAFINDAN ÇALINIP tamamlanır VE `entryTrampoline` `t.scheduler`
    /// (= worker A) ÜZERİNDEN `markReady(entry_fiber)` ÇAĞIRIR — BU,
    /// `entry_fiber`ı worker A'nın `self.ready`SİNE EKLER, AMA worker A
    /// O ANDA `poolWideDeadlockCheck`nin 20-denemelik döngüsü İçİNDEYSE,
    /// BU YENİ hazır fiber'ı ASLA GÖRMEZ (`tryStealFromSiblings` DEQUE'
    /// LERE bakar, `ready` LİSTESİNE DEĞİL) — TÜM worker'lar AYNI ANDA
    /// (BAŞKA hiçbir DEQUE'de İş YOKKEN, AMA worker A'nın `ready`sinde
    /// TAM OLARAK bu fiber VARKEN) "idle" SAYILDIĞINDA, FONKSİYON YANLIŞ
    /// pozitif bir DEADLOCK ilan eder. `noxc build --release` İLE GERÇEK
    /// bir `nox.thread.pool_run` programında (`spawn`/`await`nin AYNI
    /// döngüde TEKRARLANDIĞI, 4 worker'lı) ARALIKLI olarak GERÇEKTEN
    /// gözlemlendi. Düzeltme: `self.ready`nin (kilit ALTINDA) DOLU olup
    /// OLMADIĞINI da kontrol et — DOLUYSA, BU deadlock DEĞİL, SADECE
    /// worker'ın run() döngüsünün BAŞINA DÖNÜP `ready`den POP ETMESİ
    /// GEREKEN bir an.
    /// Bloke olmadan ÖNCE: `parked = true`, SONRA hazır kuyruğa `ready_lock` altında yeniden bakılır. `markReady` önce kilit altında ekleyip SONRA `parked`ı okur;
    /// iki kilit bölümünden hangisi önce gelirse gelsin biri diğerini görür (kayıp uyandırma yok): iş varsa `false` döner ve işçi bloke olmaz.
    fn parkBegin(self: *Scheduler) bool {
        self.parked.store(true, .seq_cst);
        if (self.hasLocalReadyWork()) {
            self.parked.store(false, .seq_cst);
            return false;
        }
        return true;
    }

    fn parkEnd(self: *Scheduler) void {
        self.parked.store(false, .seq_cst);
    }

    fn hasLocalReadyWork(self: *Scheduler) bool {
        self.ready_lock.lock();
        defer self.ready_lock.unlock();
        return self.ready.items.len > 0;
    }

    /// **Faz MN.8, Bulgu B — epoch-doğrulamalı kök-neden düzeltmesi**
    /// (bkz. proje planı): MN.7a/7b doğrulamasında TEKRAR TEKRAR
    /// GERÇEKTEN gözlemlenen ("toplu spawn + sıralı await" deseni —
    /// GERÇEK bir fan-out/fan-in kullanımı, YAPAY bir stres deseni
    /// DEĞİL) YANLIŞ pozitif deadlock tespitinin HEDEFİ. Aşağıdaki
    /// 20-denemelik retry döngüsü (GENUİNE meşgul-ama-henüz-üretmemiş
    /// durumlara ZAMAN TANIMAK İçİn) DEĞİŞMEDEN KALIR — YENİ olan,
    /// deadlock İLAN ETMEDEN HEMEN ÖNCEKİ SON kontroldür: `pool_
    /// activity_epoch`un (bkz. `markReady`nin `is_foreign` dalı VE
    /// `spawn`nin deque-push dalı — BUNLAR HER "çalınabilir YENİ İş
    /// üretimi" olayında `fetchAdd(1, .release)` yapar) GÖZLEM
    /// PENCERESİNİN (bu fonksiyon ÇAĞRILDIĞI ANDAN deadlock kararı
    /// verileceği ANA KADAR) BAŞINDA VE SONUNDA okunan İKİ değerinin
    /// EŞİT OLDUĞU `.acquire` sıralı okumalarla KANITLANMASI — SADECE
    /// "son anlık görüntü boş GÖRÜNDÜ" DEĞİL, TÜM pencerede HİÇBİR
    /// ÜRETİM olayının GERÇEKLEŞMEDİĞİ. Epoch DEĞİŞTİYSE (BİR ŞEY
    /// üretildi — belki TAM O ANDA bir görev BİTİP bir bekleyeni
    /// UYANDIRDI), deadlock İLAN EDİLMEZ — çağıran `run()` döngüsü
    /// BAŞA DÖNÜP YENİDEN dener (bu FONKSİYON YENİDEN çağrılır).
    fn poolWideDeadlockCheck(self: *Scheduler) bool {
        const n_workers = if (self.started_workers) |sw| sw.load(.acquire) else self.sibling_deques.len;
        const live = self.pool_live_count.?;
        const waiting_io = self.pool_waiting_on_io.?;
        const idle = self.pool_idle_workers.?;
        const epoch = self.pool_activity_epoch.?;
        const ready_total = self.pool_ready_total.?;
        _ = idle.fetchAdd(1, .monotonic);
        var counted = true;
        defer if (counted) {
            _ = idle.fetchSub(1, .monotonic);
        };

        const epoch_before = epoch.load(.acquire);

        // v2.9.10 (F5.1): park etmeden önce kısa, sınırlı bir dönme aşaması (Go'nun dönen M'leri gibi). Bu sürede `parked` false kalır, böylece
        // çapraz-işçi bir `markReady` (ör. dolu kanaldan alan tüketicinin engellenmiş göndericiyi uyandırması) uyandırma borusuna `write` yapmaz ve
        // bu işçi `poll`dan kalkmak zorunda kalmaz; el değiştirmeler sık olduğunda her biri bir sistem çağrısı çiftine dönüşmez. Yalnız yerel hazır
        // listeye bakılır (çalma, boşta sayılma kuralı nedeniyle aşağıdaki döngüde kalır).
        if (comptime !is_freestanding and !builtin.cpu.arch.isWasm()) {
            var spin: u32 = 0;
            while (spin < IDLE_SPIN_ROUNDS) : (spin += 1) {
                var k: u32 = 0;
                while (k < 32) : (k += 1) std.atomic.spinLoopHint();
                if (self.hasLocalReadyWork()) return false;
                if (live.load(.monotonic) == 0) return false;
            }
        }

        var attempt: usize = 0;
        while (attempt < 20) : (attempt += 1) {
            // `sleepMs(1)` yerine uyandırma borusunda bekle: yabancı bir `markReady` (çapraz-worker kanal/Task uyandırması) bir bayt yazınca işçi anında kalkar.
            // Aksi halde her el değiştirme 1 ms'lik uyku granülünü bekler ve iki işçiye yayılmış bir üretici/tüketici çifti mesaj başına ~1 ms'ye düşerdi.
            if (comptime !is_freestanding) {
                if (self.wake_read_fd) |wfd| {
                    if (!self.parkBegin()) return false;
                    const waited = self_pipe.waitAndDrain(wfd, 1);
                    self.parkEnd();
                    if (!waited) sleepMs(1);
                } else sleepMs(1);
            } else sleepMs(1);
            if (self.hasLocalReadyWork()) return false;
            // Çalma sırasında bu işçi "boşta" SAYILMAZ: çalınan fiber `markReady` ile yayımlanana kadar ne bir deque'de ne de bir `ready` listesindedir. İşçi bu
            // aralıkta (aşırı CPU açlığında 20 ms'den uzun) zamanlayıcıdan düşerse, boşta sayılmaya devam etseydi diğer işçiler "herkes boşta, iş yok, epoch aynı" görüp
            // YANLIŞ-POZİTİF deadlock ilan ederdi (yük altında `async_task_churn_long` wasm-threads'te ~%10 tekrar üretildi). `.acq_rel`: çalmanın etkisini
            // gören bir gözlemci bu azaltmayı da görür.
            _ = idle.fetchSub(1, .acq_rel);
            counted = false;
            if (self.tryStealFromSiblings()) |f| {
                self.markReady(f);
                return false;
            }
            _ = idle.fetchAdd(1, .acq_rel);
            counted = true;
            if (live.load(.monotonic) == 0) return false;
            if (waiting_io.load(.monotonic) > 0) return false;
            if (idle.load(.monotonic) < n_workers) return false;
            if (ready_total.load(.acquire) > 0) return false;
        }
        if (self.hasLocalReadyWork()) return false;
        // Başka bir (belki zamanlayıcıdan düşmüş) işçinin hazır listesinde bekleyen fiber varsa bu deadlock değildir.
        if (ready_total.load(.acquire) > 0) return false;
        if (!(idle.load(.monotonic) >= n_workers and
            live.load(.monotonic) > 0 and
            waiting_io.load(.monotonic) == 0))
        {
            return false;
        }
        return epoch.load(.acquire) == epoch_before;
    }

    pub const RunError = error{Deadlock};

    /// Hazır kuyruk boşalana kadar (ya da TÜM canlı görevler bloke olup
    /// hazır kuyruk boşaldığında `error.Deadlock` ile) çalışır. **D.0
    /// güncellemesi:** hazır kuyruk boşken artık İKİ olası durum var —
    /// TÜM canlı görevler Task/Channel'da tıkanmış (GERÇEK deadlock,
    /// DEĞİŞMEDEN `error.Deadlock`) ya da bir/daha fazla görev bir G/Ç
    /// olayı BEKLİYOR (`waiting_on_io > 0`) — bu durumda YAPACAK BAŞKA İŞ
    /// olmadığından reaktörde BLOKLAYARAK beklemek GÜVENLİDİR (`reactor.poll`),
    /// en az bir fiber'ı hazır kuyruğa geri koyar VE döngü DEVAM eder.
    pub fn run(self: *Scheduler) RunError!void {
        while (true) {
            // Faz MN.6: STW bariyerine katılım — döngünün TAM İLK satırı
            // (bkz. `stwParticipate`nin belge notu, "HER ZAMAN fiber.
            // resume_() ÇAĞRILARI ARASINDA" garantisi). `continue` İLE
            // buraya DÖNEN HER yol (G/Ç-poll SONRASI, çalma/deadlock-
            // kontrolü BAŞARISIZ OLDUĞUNDA) DA kapsanır.
            self.stwParticipate();
            if (self.host_hook) |hk| hk(self.host_hook_ctx, 0);
            // Faz MN.4/5: `ready` ARTIK BİRDEN FAZLA iş parçacığı TARAFINDAN
            // (yerel `run` döngüsü BURADA pop eder, YABANCI worker'lar
            // `markReady` İLE append eder) dokunulabilir — okuma (uzunluk
            // kontrolü) VE pop (`swapRemove`) AYNI `ready_lock` ALTINDA,
            // TEK bir kritik bölümde yapılır (aksi halde BAŞKA bir iş
            // parçacığının `append`i SIRASINDA `.items` alanını [ptr+len]
            // KİLİTSİZ okumak GERÇEK bir veri yarışı olurdu).
            self.ready_lock.lock();
            // `swapRemove(0)` — bkz. HTTP yüksek-eşzamanlılık araştırması
            // (benchmarks/RESULTS.md "Bölüm 3"): `orderedRemove(0)` HER
            // fiber devralımında hazır kuyruğun TÜM KALAN elemanlarını BİR
            // konum KAYDIRIR (O(n)) — `reactor.poll` TEK bir çağrıda EN
            // FAZLA 64 fiber'ı BİRDEN hazır kuyruğa EKLEYEBİLDİĞİNDEN (bkz.
            // `io_reactor.zig`nin `events: [64]` arabelleği), yoğun G/Ç
            // altında BU PARTİYİ boşaltmak O(n²) TOPLAM kaydırmaya
            // dönüşürdü. Zamanlayıcının hazır kuyruğu YALNIZCA ADALET
            // (her fiber ER YA DA GEÇ çalışır) GARANTİ eder — SIRALAMA
            // (FIFO) davranışsal olarak GEREKMEZ (bkz. `io.zig`nin "reader
            // ÖNCE spawn edilir" testi — 2 elemanlı bir kuyrukta
            // `swapRemove(0)`, `orderedRemove(0)` İLE AYNI sonucu verir,
            // bu yüzden O test DEĞİŞMEDEN geçer); `swapRemove`, kaldırılan
            // elemanın YERİNE kuyruğun SON elemanını taşıyarak O(1) yapar.
            const due_waiter: ?*Fiber = self.takeDuePollWaiter();
            const maybe_fiber: ?*Fiber = if (due_waiter != null) null else if (self.ready.items.len > 0) self.ready.swapRemove(0) else null;
            self.ready_lock.unlock();
            // Listeden ÇIKTIKTAN sonra azalır. Havuza bağlanmadan ÖNCE eklenmiş bir fiber sayaçta yoktur: taşmayı önlemek için sıfırın altına inilmez.
            if (maybe_fiber != null) if (self.pool_ready_total) |rt_total| {
                var cur = rt_total.load(.acquire);
                while (cur > 0) cur = rt_total.cmpxchgWeak(cur, cur - 1, .acq_rel, .acquire) orelse break;
            };
            const fiber = due_waiter orelse maybe_fiber orelse blk: {
                // v2.9.19 (FD3.3): açık yoklama penceresinde hazır iş yok — G/Ç'yi bir kez engellemeden yokla, hâlâ yoksa çağıranı sürdür
                // (park, çalma, deadlock denetimi yok: çağıran kendi olay döngüsüne döner).
                if (self.poll_waiter) |pw| {
                    if (self.pool_live_count != null) if (self.ownDeque().?.popBottom()) |f| break :blk f;
                    if (!self.poll_io_done) {
                        self.poll_io_done = true;
                        const waiting_io = if (self.pool_waiting_on_io) |wio| wio.load(.monotonic) > 0 else self.waiting_on_io > 0;
                        if (waiting_io) {
                            _ = self.reactor.pollNow(self) catch 0;
                            continue;
                        }
                    }
                    self.poll_waiter = null;
                    break :blk pw;
                }
                // Faz MN.4: KENDİ hazır kuyruğu BOŞ — havuzluysa (bkz.
                // `pool_live_count`) ÖNCE KENDİ deque'inden pop, SONRA
                // kardeşlerden çal DENE (bkz. tasarım #1 — "spawn-anında
                // çal, İLK-çalıştırmadan SONRA sabitlen").
                if (self.pool_live_count) |plc| {
                    if (self.ownDeque().?.popBottom()) |f| break :blk f;
                    if (self.tryStealFromSiblings()) |f| break :blk f;
                    // **KRİTİK**: BURADAN SONRA YEREL `self.live_count`/
                    // `self.waiting_on_io` ARTIK GÜVENİLMEZ — bir fiber'ı
                    // KİMİN `spawn` ETTİĞİ (o zamanlayıcının `live_count`unu
                    // artırır) İLE KİMİN ÇALIŞTIRIP BİTİRDİĞİ (çalınmış
                    // olabilir, BAŞKA bir worker) FARKLI olabileceğinden,
                    // `self.live_count` BU worker'ın kendi spawn ETTİKLERİNİ
                    // bile TAM YANSITMAZ (bkz. aşağıdaki tamamlanma dalı —
                    // `pool_live_count` KULLANILIR, `self.live_count`e ASLA
                    // dokunulmaz). Bu YÜZDEN pool-çapında karar SADECE
                    // `pool_live_count`/`pool_waiting_on_io`ya bakar.
                    //
                    // **GERÇEK, worker_pool.zig'in KENDİ STW-stres testinde
                    // DENEYEREK bulunan bir hata İçİN EKLENDİ (37+ dakika
                    // ASILI KALAN bir test İLE gözlemlendi, `sample` İLE
                    // teşhis edildi — Faz MN.7a/MN.11)**: BU worker `plc==0`
                    // GÖRÜP run()'DAN KALICI olarak `return` ettiğinde, EĞER
                    // TAM O ANDA BAŞKA bir worker'ın (henüz TAMAMLANMAMIŞ)
                    // fiber'ı bir STW round'u ZATEN İSTEMİŞSE bariyerin
                    // GEREKTİRDİĞİ katılımcı SAYISI KALICI olarak EKSİK KALIR,
                    // KALAN worker'lar `stw_sense`i SONSUZA KADAR BEKLER.
                    // MN.11'in ORİJİNAL düzeltmesi (`self.stw_requested.load(
                    // .acquire)` — `plc`nin `.release` fetchSub'ıyla release-
                    // sequence İLE eşleşen) SADECE "BU worker'ın KENDİ pcl==0
                    // GÖRME ANI İLE AYNI fiber'ın ÖNCESİNDE yazdığı istek"
                    // durumunu KAPSIYORDU — Faz [YENİ]nin GERÇEK gdb kanıtıyla
                    // bulduğu (bkz. `tryPermanentExit`nin belge notu) daha
                    // GENİŞ TOCTOU yarışını (BAŞKA/İLİŞKİSİZ bir worker'ın,
                    // BAĞIMSIZ bir atomik ÜZERİNDEN, GERÇEKTEN eş zamanlı
                    // İSTEĞİ) KAPSAMIYORDU — `tryPermanentExit`, İKİSİNİ de
                    // (kilit ALTINDA) KAPSAYAN TAM/genel çözümdür.
                    if (plc.load(.acquire) == 0) {
                        if (self.tryPermanentExit()) return;
                        self.stwParticipate();
                        continue;
                    }
                    if (self.waiting_on_io > 0) {
                        // KENDİ fiber'larımızdan biri G/Ç bekliyor —
                        // reaktörümüzde bloklamak TAMAMEN GÜVENLİ (`suspendForIo`
                        // ile AYNI zamanlayıcı KAYDOLUR/uyandırılır, bkz.
                        // onun belge notu — bir fiber PINLENDIKTEN sonra
                        // KENDİ G/Ç uyandırması HİÇ göç ETMEZ).
                        if (self.parkBegin()) {
                            _ = self.reactor.poll(self) catch @panic("kqueue poll failed");
                            self.parkEnd();
                        }
                        continue;
                    }
                    if (self.poolWideDeadlockCheck()) {
                        // Faz MN.11 (bkz. plan dosyası "poolWideDeadlockCheck'in
                        // kaçırdığı STW-katılım yolu") + Faz [YENİ] (bkz.
                        // `tryPermanentExit`nin belge notu — AYNI hata SINIFI,
                        // AYNI/GENELLEŞTİRİLMİŞ çözüm): bu worker KALICI olarak
                        // `run()`dan ÇIKMADAN ÖNCE, TAM O ANDA bir STW round'u
                        // TALEP EDİLMİŞ Mİ diye (`pool_stw_lock` ALTINDA, BAŞKA
                        // bir worker'ın GERÇEKTEN eş zamanlı isteğini de
                        // KAPSAYACAK şekilde) kontrol eder; EDİLDİYSE ÖNCE
                        // katılır, SONRA (round KAPANDIKTAN SONRA) deadlock
                        // durumu YENİDEN değerlendirilir.
                        if (self.tryPermanentExit()) return error.Deadlock;
                        self.stwParticipate();
                        continue;
                    }
                    continue;
                }
                // Havuzsuz kullanım — BİREBİR ESKİ (Faz MN.4/5 ÖNCESİ)
                // davranış, SIFIR değişiklik.
                if (self.live_count == 0) return;
                if (self.waiting_on_io > 0) {
                    if (self.host_hook) |hk| hk(self.host_hook_ctx, 1);
                    _ = self.reactor.poll(self) catch @panic("kqueue poll failed");
                    if (self.host_hook) |hk| hk(self.host_hook_ctx, 2);
                    continue;
                }
                if (comptime host_async) {
                    if (self.waiting_on_host > 0) {
                        asyncify_mod.hostSuspend();
                        continue;
                    }
                }
                return error.Deadlock;
            };
            self.current = fiber;
            if (self.my_stat) |st| {
                st.tick.store(st.tick.load(.monotonic) +% 1, .monotonic);
                st.busy.store(true, .monotonic);
            }
            fiber.resume_(&self.root_ctx);
            if (self.my_stat) |st| st.busy.store(false, .monotonic);
            self.current = null;
            if (self.poll_waiter) |pw| if (pw != fiber) {
                self.poll_ran += 1;
                self.poll_left -|= 1;
            };
            if (fiber.finished) {
                // Faz MN.4/5: havuzluysa `pool_live_count` (PAYLAŞILAN,
                // HANGİ worker'ın azalttığından BAĞIMSIZ doğru) azaltılır —
                // YEREL `self.live_count` KESİNLİKLE dokunulmaz (bkz.
                // YUKARIDAKİ "KRİTİK" not — bu fiber BAŞKA bir worker
                // TARAFINDAN spawn EDİLMİŞ olabilir, `self.live_count -= 1`
                // O DURUMDA YANLIŞ worker'ın sayacını azaltır VE (0'dan
                // başladığından) usize TAŞMASIYLA PANİKLER).
                if (self.pool_live_count) |plc| {
                    // `.release` — YUKARIDAKİ (`plc==0` çıkış yolu) `.acquire`
                    // okumasıyla EŞLEŞİR; bir fiber'ın BİTİŞ-ÖNCESİ yazdığı
                    // `stw_requested`in, plc'yi 0'a indiren fetchSub'ı GÖREN
                    // HERHANGİ bir worker'a GARANTİLİ olarak GÖRÜNÜR OLMASI
                    // İçİN (release-sequence kuralı) GEREKLİ.
                    _ = plc.fetchSub(1, .release);
                } else {
                    self.live_count -= 1;
                }
                self.releaseStack(fiber.destroyKeepStack());
            }
        }
    }
};

/// Faz MN.5: `poolWideDeadlockCheck`nin KISA bekleme turları İçİn — `std.
/// Thread`da bir `sleep` metodu YOK (Zig 0.16.0'da doğrulandı) — `runtime/
/// stdlib_shims/time.zig`nin `nox_time_sleep_ms_raw`ı İLE AYNI desen
/// (`std.c.nanosleep`/Windows'ta `kernel32.Sleep`).
const WinSleep = if (builtin.os.tag == .windows) struct {
    extern "kernel32" fn Sleep(ms: u32) callconv(.c) void;
} else struct {};
/// v2.9.19: `pollReady` bütçesi için monoton saat (ns); saat olmayan hedeflerde 0 (bütçe yalnız `max_tasks` ile sınırlanır).
const WinClock = if (builtin.os.tag == .windows) struct {
    extern "kernel32" fn QueryPerformanceCounter(count: *i64) callconv(.c) i32;
    extern "kernel32" fn QueryPerformanceFrequency(freq: *i64) callconv(.c) i32;
} else struct {};

fn monotonicNs() u64 {
    if (comptime is_freestanding or builtin.cpu.arch.isWasm()) return 0;
    if (comptime builtin.os.tag == .windows) {
        var freq: i64 = 0;
        var counter: i64 = 0;
        _ = WinClock.QueryPerformanceFrequency(&freq);
        _ = WinClock.QueryPerformanceCounter(&counter);
        if (freq <= 0) return 0;
        const c: u64 = @intCast(counter);
        const f: u64 = @intCast(freq);
        return (c / f) *% std.time.ns_per_s +% (c % f) *% std.time.ns_per_s / f;
    }
    var ts: std.c.timespec = undefined;
    _ = std.c.clock_gettime(std.c.CLOCK.MONOTONIC, &ts);
    return @as(u64, @intCast(ts.sec)) *% std.time.ns_per_s +% @as(u64, @intCast(ts.nsec));
}

/// `sleepMs`in mikro-saniye ikizi (posix'te `nanosleep`; diğer hedeflerde `sleepMs(1)`'e düşer).
fn sleepMicros(us: i64) void {
    if (comptime builtin.os.tag == .windows or builtin.cpu.arch.isWasm() or is_freestanding) return sleepMs(1);
    const ts: std.c.timespec = .{ .sec = 0, .nsec = @intCast(us * std.time.ns_per_us) };
    _ = std.c.nanosleep(&ts, null);
}

/// v2.9.10 (F5.1): boşta işçinin park etmeden önceki dönme turu sayısı (tur başına 32 `spinLoopHint` + yerel hazır liste denetimi; toplam
/// birkaç on µs). Bkz. `poolWideDeadlockCheck`.
const IDLE_SPIN_ROUNDS: u32 = 1024;

fn sleepMs(ms: i64) void {
    // Faz F.0.7 (bkz. plan dosyası "Kritik düzeltme #3"in çözümü):
    // freestanding'de `std.c.timespec`/`std.c.nanosleep` (libc'siz hedefte
    // `void`e çöker) YOK — `stwParticipate`/`poolWideDeadlockCheck`nin BU
    // çağrıları F.2'nin capability sistemi ZATEN GERÇEK bir WorkerPool'u
    // freestanding'de İMKANSIZ kıldığından PRATİKTE hiç tetiklenmez, bu
    // YÜZDEN no-op GÜVENLİDİR.
    if (comptime builtin.cpu.arch.isWasm() and builtin.os.tag == .freestanding) {
        // wasm32-freestanding (ADR-013): bekleme `nox_host.sleep_ms` ile (modül sınırı nedeniyle burada yeniden bildirilir).
        const host = struct {
            extern "nox_host" fn sleep_ms(ms: i64) void;
        };
        host.sleep_ms(ms);
        return;
    }
    if (comptime is_freestanding) return;
    if (builtin.os.tag == .windows) {
        WinSleep.Sleep(@intCast(ms));
        return;
    }
    const ts: std.c.timespec = .{
        .sec = @intCast(@divTrunc(ms, std.time.ms_per_s)),
        .nsec = @intCast(@mod(ms, std.time.ms_per_s) * std.time.ns_per_ms),
    };
    _ = std.c.nanosleep(&ts, null);
}

/// `T` dönen bir `spawn`dan gelen tutamaç. `await_` çağrıldığında görev
/// tamamlanmışsa sonucu HEMEN döner; değilse ÇAĞIRAN fiber'ı bu görevin
/// "bekleyeni" olarak kaydedip askıya alır (bkz. `Scheduler.suspendCurrent`)
/// — görev tamamlanınca `entryTrampoline` bekleyeni tekrar hazır kuyruğuna
/// ekler.
pub fn Task(comptime T: type) type {
    return struct {
        const Self = @This();

        /// Faz MN.8, Bulgu B (KÖK NEDEN düzeltmesi) — `state`nin özel
        /// değerleri: `PENDING`(0) görev HENÜZ bitmedi, hiçbir bekleyen
        /// KAYITLI DEĞİL; `COMPLETED`(1) görev bitti (`result` GÜVENLE
        /// okunabilir); BAŞKA HERHANGİ bir değer KAYITLI bir bekleyenin
        /// `*Fiber` işaretçisidir (Fiber'lar HER ZAMAN >=8-bayt hizalı
        /// tahsis edildiğinden 0/1 İLE ASLA ÇAKIŞMAZ).
        pub const PENDING: usize = 0;
        pub const COMPLETED: usize = 1;

        /// **v1.29.1 — GERÇEK, DIŞARIDAN bulunup DOĞRULANMIŞ bir hata İçİN
        /// eklendi (Channel[T]'nin MN.9.1'de aldığı AYNI düzeltmenin
        /// Task[T]'ye uygulanmamış hali).** `checker.zig`nin `isSpawnParamSafeType`si
        /// `Task[T]`yi bir `spawn`e argüman OLARAK ZATEN İZİN VERİYORDU — bir
        /// fiber KENDİ oluşturduğu bir `Task`ı BAŞKA bir spawn edilmiş
        /// fonksiyona geçirebilir, O fonksiyonun fiber'ı BAŞKA bir worker'a
        /// ÇALINABİLİR, VE `await_()` O ÇALINMIŞ fiber'DAN çağrılırsa
        /// ESKİDEN `self.scheduler`i (görev OLUŞTURULDUĞUNDA sabitlenen,
        /// yani BAŞKA bir worker'ın scheduler'ı) kullanıyordu — Channel'ın
        /// AYNI hatasıyla BİREBİR (bkz. `currentScheduler()`nin belge notu).
        /// Düzeltme: Channel'ın `RecvSlot`/`SendSlot` deseninin AYNISI —
        /// bekleyenin fiber'I + O fiber'ın PİNLİ OLDUĞU (askıya alma ANINDA
        /// `currentScheduler()` İLE KAYDEDİLEN) scheduler'ı BİRLİKTE
        /// saklanır, `entryTrampoline` uyandırmayı O KAYITLI scheduler
        /// ÜZERİNDEN yapar.
        const Waiter = struct {
            fiber: *Fiber,
            scheduler: *Scheduler,
        };

        scheduler: *Scheduler,
        fiber: *Fiber = undefined,
        /// `callconv(.c)`: bu alan çoğunlukla QBE'nin ÜRETTİĞİ (dolayısıyla
        /// C ABI'siyle derlenmiş) bir sarmalayıcı fonksiyonu tutar (bkz.
        /// `runtime/async_rt/bridge.zig`, `nox_async_spawn`) — çağrı
        /// kuralının AÇIKÇA belirtilmesi (Zig'in imzaya göre değişebilen
        /// varsayılanına GÜVENMEK yerine) bu FFI sınırında zorunludur.
        func: *const fn (TaskArg) callconv(.c) T,
        arg: TaskArg,
        result: T = undefined,
        /// Faz MN.8, Bulgu B — `entryTrampoline`/`await_` ARASINDAKİ
        /// "kayıp uyandırma" (lost wakeup) yarışının KÖK NEDEN düzeltmesi:
        /// ESKİDEN `completed: bool`/`waiter: ?*Fiber` İKİ AYRI, PLAIN
        /// (senkronize-OLMAYAN) alandı — `nox.thread.pool_run`ın 1000/
        /// 10000 görevlik toplu-spawn+sıralı-await stres testinde
        /// GERÇEKTEN, TEKRARLANABİLİR şekilde bulundu: `entryTrampoline`
        /// (BİR worker'da) `completed=true` YAZARKEN, `await_` (BAŞKA
        /// bir worker'da, ÇALINAN bir görevin sonucunu bekleyen) `self.
        /// waiter = current_fiber` YAZARKEN ARASINDA HİÇBİR bellek
        /// bariyeri YOKTU — M:1 modelde SORUN DEĞİLDİ (TEK iş parçacığı,
        /// program SIRASI YETERLİYDİ), M:N work-stealing'de GERÇEK bir
        /// veri yarışıydı VE `poolWideDeadlockCheck`nin `pool_activity_
        /// epoch`u BİLE BUNU YAKALAYAMADI (o mekanizma "YANLIŞ pozitif
        /// deadlock tespiti"ni HEDEFLİYORDU — BURADAKİ SORUN "algılama"
        /// DEĞİL, waiter'ın HİÇ KAYDEDİLMEMESİ/HİÇ UYANDIRILMAMASIYDI,
        /// yani GERÇEK bir kayıp-uyandırma). Düzeltme: TEK bir atomik
        /// `state` alanı + CAS tabanlı protokol (klasik "single-shot
        /// future" deseni) — `await_`, `PENDING`DEN KENDİ fiber'ına CAS
        /// yapmayı DENER; BAŞARILIYSA GERÇEKTEN kaydolmuş VE askıya
        /// alınmış olur; BAŞARISIZSA (state ZATEN `COMPLETED`) `result`
        /// (CAS'ın KENDİ `.acquire`si SAYESİNDE) GÜVENLE GÖRÜNÜRDÜR, HİÇ
        /// askıya ALINMADAN döner. `entryTrampoline` KOŞULSUZ `swap
        /// (COMPLETED, .acq_rel)` yapar — ESKİ değer `PENDING` İSE
        /// bekleyen YOK; BAŞKA (bir `*Fiber`) İSE O ANDA doğru bekleyeni
        /// GÜVENLE (kaçırmadan) uyandırır. `result`ın uyandırılan
        /// tarafta GÖRÜNÜRLÜĞÜ AYRICA `markReady`nin KENDİ `ready_lock`
        /// (`asap.SpinLock`, `.acquire`/`.release`) SENKRONİZASYONUNDAN
        /// GELİR (çapraz-worker uyandırmanın ZATEN KANITLANMIŞ mekanizması
        /// — bkz. MN.4/5'in "GERÇEK çapraz-worker fiber çalma" tasarımı).
        state: std.atomic.Value(usize) = .init(PENDING),

        /// **v1.29.12 — GERÇEK, DIŞARIDAN bulunup DOĞRULANMIŞ (canlı bir
        /// SIGSEGV reprodüksiyonuyla) bir hata İçİn eklendi.** `Task[T]`
        /// (`Channel[T]` İLE AYNI) `isHeapManaged`in DIŞINDA tutulduğundan
        /// (bkz. `compiler/codegen_qbe/types.zig`) bir `spawn`e argüman
        /// olarak GEÇİLDİĞİNDE (`checker.zig`nin `isSpawnParamSafeType`i
        /// BUNA İZİN VERİR) SESSİZCE HİÇBİR retain OLMAZDI — ham işaretçi
        /// kopyası. Sahip kapsamı bittiğinde `nox_async_destroy_task` TEK
        /// referans SANIP (v1.29.11'in `state`-protokolü İLE) temizlerdi,
        /// spawn edilen çocuk HENÜZ `self`i KULLANMAMIŞ/BİTİRMEMİŞ olsa
        /// BİLE — `entryTrampoline`nin `DETACHED`ye ERKEN geçmesi, o
        /// çocuğun DAHA SONRA `await_()` çağırdığında `state`in `PENDING`
        /// OLMAMASI YÜZÜNDEN `sched.suspendCurrent()` HİÇ ÇAĞRILMADAN
        /// `self.result`in (HENÜZ YAZILMAMIŞ, TANIMSIZ) değerini SESSİZCE
        /// döndürmesine yol AÇARDI. `1`den BAŞLAYAN GERÇEK bir sayaç
        /// (`ThreadHandle`nin `owners`ıYLA AYNI ilke, `runtime/async_rt/
        /// thread_bridge.zig`, ama SABİT "2" DEĞİL) — derleyicinin YENİ
        /// enjekte ettiği `retainIfAliasing`/`genSpawnExpr` çağrıları (bkz.
        /// `compiler/codegen_qbe/ownership.zig`/`async_thread.zig`) HER
        /// kopyada artırır; `nox_async_destroy_task` HER `destroy()`de
        /// azaltır — SIFIRA İNDİĞİNDE (SON sahip) v1.29.11'in `state`-
        /// protokolü DEVREYE girer (AYNEN KORUNDU, DEĞİŞMEDİ).
        refcount: std.atomic.Value(u32) = .init(1),

        /// Faz SC.1 (bkz. plan dosyası "spawn/await sınırında istisna
        /// yayılımı düzeltmesi"): `entryTrampoline`nin, sarmalanan `async
        /// def` gövdesi YAKALANMAMIŞ bir istisna BIRAKTIYSA (bkz. `Fiber.
        /// pending_exception`) BURAYA taşıdığı, TEK-sahiplikli (move
        /// semantiği, retain/release YOK) bir istisna nesnesi işaretçisi.
        /// `nox_async_await` TARAFINDAN EN FAZLA BİR KEZ tüketilir — AYNI,
        /// tamamlanmış bir `Task`ı TEKRAR `await` etmek istisnayı BİR DAHA
        /// FIRLATMAZ (v1 BİLİNÇLİ sınırı — ARC'ın tek-sahiplikli referans
        /// modeliyle TUTARLI, AYNI nesneyi İKİ KEZ `raise` etmek GÜVENSİZ
        /// olurdu).
        exc_obj: ?*anyopaque = null,
        exc_line: i64 = 0,

        /// Faz SC.2 (bkz. plan dosyası "Task[T].cancel() + CancelledError"):
        /// `nox_task_cancel` (bkz. `bridge.zig`) TARAFINDAN AYARLANIR —
        /// Task'ın KENDİ hayat döngüsü (refcount/state) İLE TAMAMEN
        /// BAĞIMSIZ, HER ZAMAN GÜVENLE yazılabilir/okunabilir bir bayrak
        /// (Task struct'ı canlı olduğu SÜRECE — `t.fiber`e HİÇ DOKUNMAZ).
        cancel_requested: std.atomic.Value(bool) = .init(false),
        /// v2.2.63: iptal-uyandırma durumu (bkz. `fiber_mod.CancelWait`); `Task.cancel()` askıdaki bir kanal alımını / görev beklemesini bununla bozar.
        park: fiber_mod.CancelPark = .{},

        /// **v1.29.11 — GERÇEK, DIŞARIDAN bulunup DOĞRULANMIŞ bir hata
        /// İçİn eklendi.** ESKİDEN `detached: bool` (Faz S.1) `state`in
        /// AYNI atomik protokolünün DIŞINDA, DÜZ, senkronize-OLMAYAN AYRI
        /// bir alandı — `nox_async_destroy_task` (BAŞKA bir OS iş
        /// parçacığında, `WorkerPool` GERÇEK `std.Thread.spawn`
        /// kullandığından) onu YAZARKEN, `entryTrampoline` (BAŞKA bir OS
        /// iş parçacığında) OKUYORDU — happens-before garantisi YOKTU. DAHA
        /// da ÖNEMLİSİ: `entryTrampoline`nin ESKİ `detached` dalı `self`i
        /// `state`e/waiter'a HİÇ BAKMADAN serbest bırakıyordu — eğer bir
        /// BAŞKA fiber (`Task[T]` bir `spawn`e argüman olarak
        /// GEÇİLEBİLDİĞİNDEN, `checker.zig`nin `isSpawnParamSafeType`i BUNU
        /// HER İKİ backend'de de İZİN VERİYOR) ZATEN `await_()` İLE kendini
        /// waiter olarak KAYDETMİŞKEN sahip `destroy()` çağırırsa, ESKİ kod
        /// waiter'ı UYANDIRMADAN `self`i serbest BIRAKIRDI — waiter'ın
        /// fiber'ı SONSUZA KADAR askıda kalırdı (Faz MN.8'in ÇÖZDÜĞÜ
        /// sınıftan bir kayıp-uyandırma, GERİ GELMİŞ). Çözüm: `detached`i
        /// AYRI bir alan OLARAK DEĞİL, `state`in KENDİSİNİN ÜÇÜNCÜ bir
        /// değeri olarak KODLAMAK — `nox_async_destroy_task`, `state`i
        /// `PENDING`den `DETACHED`ye CAS İLE geçirmeyi DENER; CAS SADECE
        /// HİÇBİR GERÇEK waiter HENÜZ KAYITLI DEĞİLKEN başarılı olur, bu
        /// YÜZDEN ZATEN KAYITLI bir waiter ASLA çiğnenemez/sallandırılamaz
        /// (bkz. `nox_async_destroy_task`nin KENDİ belge notu, `bridge.
        /// zig`). `PENDING`/`COMPLETED` İLE AYNI gerekçeyle (Fiber/Waiter
        /// işaretçileri HER ZAMAN >=8-bayt hizalı tahsis edildiğinden)
        /// GERÇEK bir waiter pointer'IYLA ASLA ÇAKIŞMAZ.
        pub const DETACHED: usize = 2;

        fn entryTrampoline(arg_erased: *anyopaque) void {
            const self: *Self = @ptrCast(@alignCast(arg_erased));
            self.result = self.func(self.arg);
            // Faz SC.1: `self.func` (`spec.target_fn`i saran, codegen'in
            // ürettiği C-ABI sarmalayıcı) sıradan bir fonksiyon olarak
            // `emitExceptionCheck`e TABİDİR — YAKALANMAMIŞ bir `raise`
            // sarmalayıcıyı ERKEN, VARSAYILAN bir değerle döndürür VE
            // `self.fiber.pending_exception`i AYNEN BIRAKIR (bkz. `compiler/
            // codegen_qbe/async_thread.zig`nin `genSpawnWrapper`ı — BURADA
            // hiçbir değişikliğe GEREK YOK). `entryTrampoline` KENDİSİ BU
            // fiber'ın (`self.fiber`) trambolini OLARAK çalıştığından
            // (`bridge.currentFiber()` ŞU AN `self.fiber`e çözülür) BU
            // istisnayı DOĞRUDAN alan erişimiyle (rt'ye GEREK DUYMADAN)
            // yakalayıp `Task`in KENDİ, kalıcı `exc_obj`/`exc_line`
            // alanlarına TAŞIRIZ (move semantiği) — `nox_async_await`
            // (bkz. `bridge.zig`) bunu await eden tarafın bağlamına
            // YENİDEN fırlatır.
            if (self.fiber.pending_exception) |exc| {
                self.exc_obj = exc;
                self.exc_line = self.fiber.pending_exception_line;
                self.fiber.pending_exception = null;
                self.fiber.pending_exception_line = 0;
            }
            // TEK bir atomik `swap` — `DETACHED`in belge notundaki ESKİ
            // "önce `detached`i OKU, SONRA AYRICA `state`i swap et" İKİ-
            // ADIMLI (senkronize-olmayan) desenin YERİNE geçer. `old`nin
            // ÜÇ olası değeri:
            // - `PENDING`: HİÇBİR bekleyen/detach isteği YOK — `self`,
            //   sahibin `nox_async_destroy_task`ı state==COMPLETED bulup
            //   serbest bırakana kadar YAŞAMAYA devam eder (normal await
            //   akışı, DEĞİŞMEDİ).
            // - `DETACHED`: `nox_async_destroy_task` görev tamamlanmadan
            //   ÖNCE çağrıldı VE HİÇBİR GERÇEK waiter HENÜZ KAYITLI
            //   DEĞİLKEN `state`i BAŞARIYLA `DETACHED`ye CAS ETTİ — artık
            //   HİÇBİR bekleyen OLAMAZ (CAS'ın KENDİSİ BUNU GARANTİ eder,
            //   bkz. `nox_async_destroy_task`), bu yüzden `self`i BURADA,
            //   GÜVENLE (fiber KENDİ yazımını BİTİRMİŞKEN) serbest bırakmak
            //   doğru "ertelenmiş temizlik" noktasıdır.
            // - BAŞKA HERHANGİ bir değer: GERÇEK bir `*Waiter` işaretçisi
            //   — uyandır, `self`e DOKUNMA (waiter'ın `await_()`ı `self.
            //   result`ı OKUYANA kadar CANLI kalmalı).
            const old = self.state.swap(COMPLETED, .acq_rel);
            switch (old) {
                PENDING => {},
                DETACHED => self.scheduler.allocator.destroy(self),
                else => {
                    const w: *Waiter = @ptrFromInt(old);
                    w.scheduler.markReady(w.fiber);
                },
            }
        }

        pub fn await_(self: *Self) T {
            // Hızlı yol: görev ZATEN tamamlanmışsa scheduler'a HİÇ DOKUNMA —
            // `await_` bir fiber BAĞLAMI OLMADAN (ör. üst-düzey test kodu,
            // `scheduler.run()` DIŞINDA) ZATEN tamamlanmış bir görevi
            // beklemek İçİn ÇAĞRILABİLİR — bu ESKİ (`if (!self.completed)`)
            // davranışla BİREBİR AYNIDIR.
            if (self.state.load(.acquire) == COMPLETED) {
                return self.result;
            }
            // ÇAĞIRANIN KENDİ, GERÇEKTEN ÇALIŞAN worker'ının scheduler'ı —
            // `self.scheduler` (görev OLUŞTURULDUĞUNDA sabitlenen) DEĞİL
            // (bkz. `Waiter`in belge notu, BURADA NEDEN). `waiter` BU
            // fiber'ın KENDİ yığınında yaşar — fiber askıdayken yığını
            // CANLI kalır (Channel'ın `RecvSlot`/`SendSlot`ıyla AYNI ilke).
            const sched = currentScheduler().?;
            var waiter = Waiter{ .fiber = sched.current.?, .scheduler = sched };
            if (self.state.cmpxchgStrong(PENDING, @intFromPtr(&waiter), .acq_rel, .acquire) == null) {
                sched.suspendCurrent();
            }
            return self.result;
        }

        const AwaitUnpark = struct {
            target: *Self,
            waiter: *Waiter,

            /// Hedef görevin bekleyen alanından BU bekleyiciyi (hâlâ oradaysa) geri alır: `state` hâlâ bekleyicinin işaretçisiyse `PENDING`e döndürür.
            fn run(ctx: *anyopaque, woken: *std.atomic.Value(bool)) bool {
                const u: *AwaitUnpark = @ptrCast(@alignCast(ctx));
                const w = u.waiter;
                const fiber = w.fiber;
                const sched = w.scheduler;
                if (u.target.state.cmpxchgStrong(@intFromPtr(w), PENDING, .acq_rel, .acquire) != null) return false; // hedef zaten tamamlandı (uyandırma yolda)
                woken.store(true, .release);
                sched.markReady(fiber);
                return true;
            }
        };

        /// `await_`in iptal-uyandırılabilir sürümü (`nox_async_await`): bekleyen fiber'ın görevi `cancel()` edilirse bekleyiş bozulur ve `park.woken` işaretlenir (dönen değer sıfırdır;
        /// çağıran — derleyicinin `await` sonrası denetimi — `CancelledError` fırlatır). Task'a ait olmayan fiber'larda `await_` ile aynıdır.
        pub fn awaitCancellable(self: *Self) T {
            if (self.state.load(.acquire) == COMPLETED) return self.result;
            const sched = currentScheduler().?;
            const me = sched.current.?;
            var waiter = Waiter{ .fiber = me, .scheduler = sched };
            if (self.state.cmpxchgStrong(PENDING, @intFromPtr(&waiter), .acq_rel, .acquire) != null) return self.result;
            var unpark = AwaitUnpark{ .target = self, .waiter = &waiter };
            var cw = fiber_mod.CancelWait{ .ctx = &unpark, .unpark = AwaitUnpark.run };
            me.cancelWaitBegin(&cw);
            me.cancelWaitRecheck(&cw);
            sched.suspendCurrent();
            me.cancelWaitEnd(&cw);
            if (me.park) |park| {
                if (park.woken.load(.acquire)) return std.mem.zeroes(T);
            }
            return self.result;
        }
    };
}

/// `func(arg)`i HEMEN bir yeşil iş parçacığında BAŞLATIR (bloklamaz),
/// sonucu daha sonra `Task(T).await_()` ile alınabilecek bir tutamaç
/// döner (Go'nun `go f()`si + kanal yerine doğrudan Task).
pub fn spawn(scheduler: *Scheduler, comptime T: type, func: *const fn (TaskArg) callconv(.c) T, arg: TaskArg) !*Task(T) {
    const task = try scheduler.allocator.create(Task(T));
    task.* = .{ .scheduler = scheduler, .func = func, .arg = arg };
    const stack = try scheduler.acquireStack();
    task.fiber = Fiber.createWithStack(scheduler.allocator, Task(T).entryTrampoline, task, stack) catch |e| {
        scheduler.releaseStack(stack);
        return e;
    };
    // Faz SC.2: fiber'ın KENDİ, GÜVENLİ (bkz. `cancel_flag`in belge notu)
    // geri-işaretçisi — `t.cancel()`in KENDİSİ BUNA HİÇ DOKUNMAZ (SADECE
    // `task.cancel_requested`i yazar), SADECE bu fiber'ın KENDİ kodu
    // (`genAwaitExpr`nin iptal-kontrolü) OKUR.
    task.fiber.cancel_flag = &task.cancel_requested;
    task.fiber.park = &task.park;
    // Faz MN.4/5: havuzluysa YEREL `live_count` YERİNE (bkz. `run()`nin
    // tamamlanma dalındaki AYNI "KRİTİK" not) SADECE PAYLAŞILAN `pool_
    // live_count` artırılır — bir fiber BAŞKA bir worker TARAFINDAN
    // ÇALINIP TAMAMLANABİLECEĞİNDEN, YEREL `live_count` HİÇBİR ZAMAN
    // doğru şekilde AZALTILAMAZ (kim spawn etti İLE kim bitirdi FARKLI
    // olabilir) — bu YÜZDEN havuzlu modda BAŞTAN HİÇ artırılmaz.
    if (scheduler.pool_live_count) |plc| {
        _ = plc.fetchAdd(1, .monotonic);
    } else {
        scheduler.live_count += 1;
    }
    // Faz MN.4: havuzluysa (bkz. `scheduler.pool_live_count`) YENİ fiber
    // `markReady` YERİNE KENDİ deque'ine PUSH edilir — "spawn-anında çal,
    // İLK-çalıştırmadan SONRA sabitlen" modeli (bkz. proje planı, tasarım
    // #1) — böylece `bridge.zig`nin `nox_async_spawn`ı (BU fonksiyona
    // DELEGE eder) AYRICA bir değişiklik GEREKTİRMEZ. Deque DOLUYSA (ÇOK
    // nadir, 256 kapasiteli) `markReady`e GERİ DÜŞÜLÜR — davranışsal
    // olarak GÜVENLİ, SADECE çalınamaz hale gelir, YEREL çalışmaya devam
    // eder.
    if (scheduler.ownDeque()) |d| {
        d.pushBottom(task.fiber) catch scheduler.markReady(task.fiber);
        // Faz MN.8, Bulgu B: YENİ bir görev (BAŞKA bir worker TARAFINDAN
        // çalınabilir hale GELDİ) — `markReady`nin `is_foreign` dalının
        // AKSİNE, BU spawn HER ZAMAN YEREL (çağıran KENDİ deque'ine
        // ekliyor) OLDUĞUNDAN `markReady` BUNU işaretlemez — BURADA AYRICA
        // işaretlenmesi GEREKİR (bkz. `poolWideDeadlockCheck`nin epoch-
        // doğrulaması).
        if (scheduler.pool_activity_epoch) |epoch| _ = epoch.fetchAdd(1, .release);
    } else {
        scheduler.markReady(task.fiber);
    }
    return task;
}

/// Faz [YENİ] (bkz. plan dosyası "pool_bridge'in çapraz-worker entry-
/// çalınması yarışını düzeltme"): `spawn()`nin (yukarısı) BİREBİR AYNI
/// kopyası — TEK fark, YENİ fiber'ın YERLEŞTİRİLDİĞİ yer. `spawn()`
/// KASITLI olarak "spawn-anında çal, İLK-çalıştırmadan SONRA sabitlen"
/// modelini uygular (KENDİ deque'ine `pushBottom`, bu YÜZDEN BAŞKA bir
/// worker `tryStealFromSiblings`İYLE bunu HEMEN çalabilir) — SIRADAN
/// `spawn`/`Task[T]` İçİn bu DOĞRU/istenen bir yük-dengeleme davranışıdır.
/// AMA `nox_pool_serve`nin (bkz. `pool_bridge.zig`) "HER worker KENDİ
/// accept-döngüsünü ÇALIŞTIRIR" GARANTİSİ BUNUNLA ÇELİŞİR: worker i'nin
/// entry görevi (`poolServeWorkerMain`/`poolServeDriverThreadMain`de
/// spawn edilir) `spawn()`la KULLANILIRSA, worker i'nin KENDİ `run()`u
/// BAŞLAMADAN ÖNCE (ör. `WorkerPool.spawnWorkers`in SIRALI, ZAMAN ALAN
/// thread-oluşturma döngüsü SÜRERKEN, ZATEN BAŞLAMIŞ BAŞKA bir worker
/// KENDİ entry'sini HIZLI bitirip boşa çıktığında) BAŞKA bir worker
/// TARAFINDAN ÇALINABİLİR — worker i'nin `entry_ran`/`pool_live_count`
/// muhasebesi BOZULUR (GERÇEK bir CI koşusuyla, `nox_pool_serve`nin
/// "TÜM slotlar (0 DAHİL) KENDİ entry'sini ÇALIŞTIRIR" testinde
/// TEKRARLANABİLİR şekilde bulundu).
///
/// **Çözüm**: YENİ fiber `ownDeque().pushBottom()` (ÇALINABİLİR) YERİNE
/// KOŞULSUZ `scheduler.markReady(task.fiber)` (self.ready — SADECE `run()`
/// döngüsünün KENDİSİ TARAFINDAN, YEREL olarak pop edilir; `tryStealFrom
/// Siblings` SADECE kardeş DEQUE'LERİNE bakar, `self.ready`ye ASLA
/// DOKUNMAZ, bkz. `tryStealFromSiblings`in gövdesi) İLE yerleştirilir —
/// bu YÜZDEN `run()`nin döngü BAŞINDAKİ `self.ready` kontrolü (bkz.
/// `run()`nin İLK satırları) BU fiber'ı HER ZAMAN, HERHANGİ bir kardeş
/// çalmadan ÖNCE, YEREL olarak bulur. `spawn()`nin KENDİ `Task(T)`/
/// refcount/cancel_flag/`pool_live_count` muhasebesi BİREBİR KORUNUR —
/// SADECE yerleştirme mekanizması değişir, dönen `Task(T)` tutamacı
/// `await_()`/`destroy_task` İLE TAMAMEN NORMAL şekilde kullanılabilir.
pub fn spawnPinned(scheduler: *Scheduler, comptime T: type, func: *const fn (TaskArg) callconv(.c) T, arg: TaskArg) !*Task(T) {
    return spawnPinnedSized(scheduler, T, func, arg, fiber_mod.STACK_SIZE);
}

/// `spawnPinned` + özel yığın boyutu (derin yığın isteyen iş için; bkz. `acquireStackSized`).
pub fn spawnPinnedSized(scheduler: *Scheduler, comptime T: type, func: *const fn (TaskArg) callconv(.c) T, arg: TaskArg, stack_size: usize) !*Task(T) {
    const task = try scheduler.allocator.create(Task(T));
    task.* = .{ .scheduler = scheduler, .func = func, .arg = arg };
    const stack = try scheduler.acquireStackSized(stack_size);
    task.fiber = Fiber.createWithStack(scheduler.allocator, Task(T).entryTrampoline, task, stack) catch |e| {
        scheduler.releaseStack(stack);
        return e;
    };
    task.fiber.cancel_flag = &task.cancel_requested;
    task.fiber.park = &task.park;
    if (scheduler.pool_live_count) |plc| {
        _ = plc.fetchAdd(1, .monotonic);
    } else {
        scheduler.live_count += 1;
    }
    // `spawn()`nin AKSİNE: HER ZAMAN `markReady` — deque'e HİÇ DOKUNULMAZ,
    // bu YÜZDEN `tryStealFromSiblings` BU fiber'ı ASLA GÖREMEZ. `markReady`
    // KENDİSİ `is_foreign == false` (AYNI iş parçacığından KENDİ zamanlayıcına
    // çağrıldığından) İKEN epoch'u ARTIRMAZ — `spawn()`nin deque-push dalının
    // AYNI `poolWideDeadlockCheck`-doğruluğu gerekçesiyle BURADA da elle
    // artırılır (bu çağrı NORMALDE `run()` BAŞLAMADAN ÖNCE yapılsa da,
    // fonksiyonun KENDİSİNİ GELECEKTEKİ BAŞKA çağrı sitelerine de GÜVENLİ
    // kılmak İçİn).
    if (scheduler.pool_activity_epoch) |epoch| _ = epoch.fetchAdd(1, .release);
    scheduler.markReady(task.fiber);
    return task;
}

/// Faz MN.9.3: `nox.http.serve_multicore`nin havuz-tabanlı `nox_pool_serve`
/// lowering'inin (bkz. `pool_bridge.zig`nin `broadcastRunOnEachWorker`ı)
/// çekirdek ilkeli — `spawn()`nin AKSİNE (TEK-üretici, SADECE ÇAĞIRANIN
/// KENDİ deque'ine `pushBottom`; `target != scheduler.ownDeque()`nin sahibi
/// İSE VERİ YARIŞIDIR), BU fonksiyon `target` ÇAĞIRANDAN FARKLI (YABANCI)
/// bir worker'a AİT OLSA BİLE güvenlidir — `markReady` (`self.owner_tid`ye
/// KARŞI ÇAĞIRAN iş parçacığını kontrol eden, `Task(T).entryTrampoline`nin
/// çapraz-worker uyandırmasında ZATEN KANITLANMIŞ, kilit+wake-fd korumalı
/// ilkel) ÜZERİNDEN enjekte eder. `target.stack_pool`a (SENKRONİZE OLMAYAN,
/// SADECE sahibi tarafından dokunulan) HİÇ DOKUNULMAZ — yığın DOĞRUDAN
/// `target.allocator` (havuzlu bir `target` İçİn HER ZAMAN `page_allocator`,
/// bkz. `WorkerPool.create`) İLE tahsis edilir; `target` KENDİ `run()`u
/// İçİNDE (fiber bittiğinde) KENDİ havuzuna GERİ VERİR (bkz. `run()`nin
/// "fiber.finished" dalı — HANGİ iş parçacığının enjekte ETTİĞİNDEN
/// TAMAMEN BAĞIMSIZ çalışır, `pool_live_count`u SADECE PAYLAŞILAN,
/// atomik sayaç OLARAK görür).
pub fn spawnToForeignScheduler(target: *Scheduler, func: *const fn (TaskArg) callconv(.c) i64, arg: TaskArg) !void {
    const Payload = struct {
        func: *const fn (TaskArg) callconv(.c) i64,
        arg: TaskArg,
        allocator: std.mem.Allocator,

        fn trampoline(erased: *anyopaque) void {
            const self: *@This() = @ptrCast(@alignCast(erased));
            _ = self.func(self.arg);
            self.allocator.destroy(self);
        }
    };
    const payload = try target.allocator.create(Payload);
    payload.* = .{ .func = func, .arg = arg, .allocator = target.allocator };
    const fiber = Fiber.create(target.allocator, Payload.trampoline, payload) catch |e| {
        target.allocator.destroy(payload);
        return e;
    };
    // `spawn()`ın AYNI muhasebesi (bkz. onun belge notu) — BU fonksiyon
    // SADECE havuzlu bir `target` İçİn çağrılır (`broadcastRunOnEachWorker`
    // DIŞINDA HİÇ ÇAĞRILMAZ), bu YÜZDEN `pool_live_count` HER ZAMAN DOLU
    // VARSAYILIR (havuzsuz bir `target`e enjekte etmenin ANLAMI YOK —
    // "yabancı worker" kavramının KENDİSİ havuz GEREKTİRİR).
    if (target.pool_live_count) |plc| _ = plc.fetchAdd(1, .monotonic);
    target.markReady(fiber);
}

test "tek görev, await olmadan sonucu doğru hesaplar" {
    const Fn = struct {
        fn double(arg: *anyopaque) callconv(.c) i64 {
            const x: *i64 = @ptrCast(@alignCast(arg));
            return x.* * 2;
        }
    };

    var scheduler = try Scheduler.init(std.heap.page_allocator);
    defer scheduler.deinit();

    var input: i64 = 21;
    const task = try spawn(&scheduler, i64, Fn.double, &input);
    defer scheduler.allocator.destroy(task);

    try scheduler.run();

    try std.testing.expect(task.state.load(.acquire) == Task(i64).COMPLETED);
    try std.testing.expectEqual(@as(i64, 42), task.result);
}

test "v2.9.19: pollReady en çok max_tasks görev çalıştırır, beklemez; kalan iş sonraki çağrıda ya da run() ile biter" {
    const Fn = struct {
        fn inc(arg: *anyopaque) callconv(.c) i64 {
            const x: *i64 = @ptrCast(@alignCast(arg));
            x.* += 1;
            return x.*;
        }
    };
    var scheduler = try Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();
    var counter: i64 = 0;
    const t1 = try spawn(&scheduler, i64, Fn.inc, &counter);
    defer scheduler.allocator.destroy(t1);
    const t2 = try spawn(&scheduler, i64, Fn.inc, &counter);
    defer scheduler.allocator.destroy(t2);
    const t3 = try spawn(&scheduler, i64, Fn.inc, &counter);
    defer scheduler.allocator.destroy(t3);
    try std.testing.expectEqual(@as(usize, 2), scheduler.pollReady(2, 0));
    try std.testing.expectEqual(@as(i64, 2), counter);
    try std.testing.expectEqual(@as(usize, 1), scheduler.pollReady(10, 1_000_000));
    try std.testing.expectEqual(@as(i64, 3), counter);
    try std.testing.expectEqual(@as(usize, 0), scheduler.pollReady(10, 0));
    try scheduler.run();
}

test "v2.9.19: dış uyandırıcı yabancı iş parçacığının markReady'sinde çağrılır, sahibin kendi markReady'sinde çağrılmaz" {
    const W = struct {
        fn wake(ctx: ?*anyopaque) callconv(.c) void {
            const c: *std.atomic.Value(i64) = @ptrCast(@alignCast(ctx.?));
            _ = c.fetchAdd(1, .acq_rel);
        }
        fn foreign(s: *Scheduler, f: *Fiber) void {
            s.markReady(f);
        }
    };
    var scheduler = try Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();
    var wakes: std.atomic.Value(i64) = .init(0);
    scheduler.setWaker(&W.wake, &wakes);
    var dummy: Fiber = undefined;
    scheduler.markReady(&dummy);
    try std.testing.expectEqual(@as(i64, 0), wakes.load(.acquire));
    const th = try std.Thread.spawn(.{}, W.foreign, .{ &scheduler, &dummy });
    th.join();
    try std.testing.expectEqual(@as(i64, 1), wakes.load(.acquire));
    scheduler.setWaker(null, null);
    // Kuyruğa yalnız kayıt için konan sahte fiber'lar çalıştırılmadan çıkarılır.
    scheduler.ready_lock.lock();
    scheduler.ready.clearRetainingCapacity();
    scheduler.ready_lock.unlock();
}

test "perf P0.4: yığın toplu tahsis + işçiler arası aktarım havuzu yeniden kullanır, sızdırmaz" {
    const testing = std.testing;
    var shared = SharedStackPool.init(testing.allocator);
    defer shared.deinit();
    // İki "işçi": A edinir (spawn eden), B geri verir (görevi bitiren) — M:N'deki tipik göç.
    var a = try Scheduler.init(testing.allocator);
    defer a.deinit();
    var b = try Scheduler.init(testing.allocator);
    defer b.deinit();
    a.shared_stacks = &shared;
    b.shared_stacks = &shared;

    const N = 150;
    var held: [N]StackSlice = undefined;
    for (&held) |*s| {
        s.* = try a.acquireStack();
        try testing.expectEqual(fiber_mod.STACK_SIZE, s.len);
        // Yığının tepesine ve tabanına yazılabilir (koruma sayfası yalnız ALTTA).
        s.*[s.len - 1] = 0xAB;
        s.*[0] = 0xCD;
    }
    // Uyarlamalı toplu tahsis: 150 yığın 1+2+4+...+32+32+... ile karşılanır, batch tavana ulaşmış olmalı.
    try testing.expectEqual(MAX_FRESH_STACK_BATCH, a.fresh_stack_batch);
    // Tüm yığınlar farklı olmalı.
    for (held, 0..) |s, i| for (held[i + 1 ..]) |t| try testing.expect(s.ptr != t.ptr);

    for (held) |s| b.releaseStack(s);
    // B'nin yerel havuzu eşiğin altında kalır; fazlası paylaşılan havuza aktarıldı.
    try testing.expect(b.stack_pool.items.len < LOCAL_STACK_POOL_HIGH);
    const in_shared = shared.count();
    try testing.expect(in_shared > 0);
    try testing.expectEqual(@as(usize, N), b.stack_pool.items.len + in_shared);

    // A'nın yerel havuzu (toplu tahsis fazlaları) tükendikten sonra A taze mmap yerine paylaşılan havuzdan almalı.
    const a_local = a.stack_pool.items.len;
    var reused: usize = 0;
    var again: [N]StackSlice = undefined;
    var k: usize = 0;
    while (k < a_local + 1) : (k += 1) again[k] = try a.acquireStack();
    for (held) |s| {
        if (s.ptr == again[a_local].ptr) reused += 1;
    }
    try testing.expectEqual(@as(usize, 1), reused);
    try testing.expectEqual(in_shared - 1, shared.count() + a.stack_pool.items.len);
    for (again[0 .. a_local + 1]) |s| a.releaseStack(s);
}

test "büyük yığınlı fiber: standart yığına sığmayan derinlik çalışır; yığın büyük havuzdan yeniden kullanılır" {
    if (comptime is_freestanding or builtin.cpu.arch.isWasm()) return error.SkipZigTest;
    const Fn = struct {
        // ~400 KiB yığın kullanır (standart 192 KiB'ye sığmaz); derleyici diziyi atmasın diye sayfalara yazıp okur.
        fn deep(arg: *anyopaque) callconv(.c) i64 {
            const x: *i64 = @ptrCast(@alignCast(arg));
            var buf: [400 * 1024]u8 = undefined;
            var i: usize = 0;
            while (i < buf.len) : (i += 4096) buf[i] = @truncate(i);
            var sum: i64 = 0;
            i = 0;
            while (i < buf.len) : (i += 4096) sum += buf[i];
            std.mem.doNotOptimizeAway(&buf);
            return x.* + @as(i64, @intCast(@as(u64, @intCast(sum)) & 0)); // sum yalnızca etkisiz kalmasın diye hesaplanır
        }
    };
    var scheduler = try Scheduler.init(std.heap.page_allocator);
    defer scheduler.deinit();
    const big: usize = 1024 * 1024;

    var input: i64 = 7;
    const t1 = try spawnPinnedSized(&scheduler, i64, Fn.deep, &input, big);
    defer scheduler.allocator.destroy(t1);
    try scheduler.run();
    try std.testing.expectEqual(@as(i64, 7), t1.result);
    // Bitince büyük yığın büyük havuza döner (standart havuza değil).
    try std.testing.expectEqual(@as(usize, 1), scheduler.big_stack_pool.items.len);
    try std.testing.expectEqual(big, scheduler.big_stack_pool.items[0].len);

    // İkinci fiber aynı boyutta aynı yığını yeniden kullanır (yeni mmap yok).
    const first_ptr = scheduler.big_stack_pool.items[0].ptr;
    const t2 = try spawnPinnedSized(&scheduler, i64, Fn.deep, &input, big);
    defer scheduler.allocator.destroy(t2);
    try std.testing.expectEqual(@as(usize, 0), scheduler.big_stack_pool.items.len);
    try scheduler.run();
    try std.testing.expectEqual(first_ptr, scheduler.big_stack_pool.items[0].ptr);
}

test "bir görev başka bir görevi await eder (iç içe askıya alma)" {
    const Fn = struct {
        fn child(arg: *anyopaque) callconv(.c) i64 {
            const x: *i64 = @ptrCast(@alignCast(arg));
            return x.* * 2;
        }

        const ParentArg = struct {
            scheduler: *Scheduler,
            child_input: i64,
        };

        fn parent(arg: *anyopaque) callconv(.c) i64 {
            const p: *ParentArg = @ptrCast(@alignCast(arg));
            const child_task = spawn(p.scheduler, i64, child, &p.child_input) catch unreachable;
            defer p.scheduler.allocator.destroy(child_task);
            return child_task.await_() + 1;
        }
    };

    var scheduler = try Scheduler.init(std.heap.page_allocator);
    defer scheduler.deinit();
    // v1.29.1: `Task.await_()` artık `currentScheduler()`e dayanıyor (bkz.
    // `Waiter`in belge notu) — `bridge.zig`nin `nox_async_init`inin GERÇEK
    // programlarda ZATEN KOŞULSUZ yaptığı eşitlemeyi BURADA elle yapıyoruz.
    setCurrentScheduler(&scheduler);
    defer setCurrentScheduler(null);

    var parent_arg = Fn.ParentArg{ .scheduler = &scheduler, .child_input = 10 };
    const parent_task = try spawn(&scheduler, i64, Fn.parent, &parent_arg);
    defer scheduler.allocator.destroy(parent_task);

    try scheduler.run();

    try std.testing.expect(parent_task.state.load(.acquire) == Task(i64).COMPLETED);
    try std.testing.expectEqual(@as(i64, 21), parent_task.result);
}

test "dairesel await -> Deadlock hatası net şekilde fırlatılır (asılı KALMAZ)" {
    const Pair = struct {
        a: *Task(i64) = undefined,
        b: *Task(i64) = undefined,
    };
    const Fn = struct {
        fn waitForB(arg: *anyopaque) callconv(.c) i64 {
            const pair: *Pair = @ptrCast(@alignCast(arg));
            return pair.b.await_();
        }
        fn waitForA(arg: *anyopaque) callconv(.c) i64 {
            const pair: *Pair = @ptrCast(@alignCast(arg));
            return pair.a.await_();
        }
    };

    var scheduler = try Scheduler.init(std.heap.page_allocator);
    defer scheduler.deinit();
    // v1.29.1: bkz. yukarıdaki "iç içe askıya alma" testinin AYNI notu.
    setCurrentScheduler(&scheduler);
    defer setCurrentScheduler(null);

    var pair = Pair{};
    pair.a = try spawn(&scheduler, i64, Fn.waitForB, &pair);
    pair.b = try spawn(&scheduler, i64, Fn.waitForA, &pair);

    try std.testing.expectError(error.Deadlock, scheduler.run());

    // Deadlock tespit edildiğinde iki görev de KALICI olarak askıda kalır
    // (hiçbiri tamamlanmadı) — v0.1'de zamanlayıcının otomatik bir
    // "deadlock sonrası temizlik" mekanizması YOK (bkz. spec), bu yüzden
    // testte fiber'lar elle serbest bırakılır.
    pair.a.fiber.destroy();
    pair.b.fiber.destroy();
    scheduler.allocator.destroy(pair.a);
    scheduler.allocator.destroy(pair.b);
}

test "Faz S.1: tamamlanmadan (fire-and-forget) 'destroy' edilen görev sızmadan/UAF'siz kendi kendini temizler" {
    // `nox_async_destroy_task`in (bkz. `bridge.zig`) SİMÜLASYONU: görev
    // HENÜZ tamamlanmamışken "yok et" isteği gelir. Eski (Faz S.1 ÖNCESİ)
    // davranış struct'ı BURADA HEMEN serbest bırakırdı — fiber SONRADAN
    // `entryTrampoline`de `self.result`/`self.completed`e YAZARKEN serbest
    // bırakılmış belleğe yazan bir use-after-free olurdu. `DETACHED`
    // (bkz. onun belge notu, v1.29.11'de `detached: bool`den atomik
    // `state` sentinel'ine TAŞINDI) bunun yerine gerçek serbest bırakmayı
    // görev KENDİ KENDİNE tamamlanana kadar ERTELER.
    //
    // **`entryTrampoline` BİLEREK gerçek bir fiber/`scheduler.run()` ÜZERİNDEN
    // DEĞİL, DOĞRUDAN çağrılır:** `runtime/async_rt/fiber.zig`nin modül üstü
    // notu (bkz. `callEntryPadded`) bir fiber yığınının SAHTE önyükleme
    // çerçevesi İÇİNDEN `std.testing.allocator` (DebugAllocator) İLE bir
    // `alloc`/`free` yapmanın, ReleaseFast'ta çerçeve-işaretçisi tabanlı
    // yığın-izi yakalamasının GEÇERSİZ belleğe düşüp SIGSEGV vermesine yol
    // açtığını GERÇEKTEN kanıtlıyor (bu test İLK yazıldığında `scheduler.
    // run()` üzerinden GERÇEK bir fiber içinde çalıştırılmıştı — `-Doptimize=
    // ReleaseFast`ta TAM OLARAK bu şekilde çöktü). `entryTrampoline`in
    // `DETACHED` dalı fiber bağlamına ÖZGÜ bir şey YAPMADIĞINDAN (yalnızca
    // `self.func`/`self.scheduler.allocator`e erişir), test onu doğrudan
    // ÇAĞIRARAK AYNI mantığı fiber/yığın karmaşıklığı OLMADAN, güvenle
    // egzersiz eder — `std.testing.allocator` da BU YÜZDEN güvenle
    // kullanılabilir (test fonksiyonunun KENDİ, normal çağrı yığınında).
    const Fn = struct {
        fn triple(arg: *anyopaque) callconv(.c) i64 {
            const x: *i64 = @ptrCast(@alignCast(arg));
            return x.* * 3;
        }
    };

    var scheduler = try Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();

    const TaskI64 = Task(i64);
    const task = try scheduler.allocator.create(TaskI64);
    var input: i64 = 7;
    task.* = .{ .scheduler = &scheduler, .func = Fn.triple, .arg = &input };
    // Faz SC.1: `entryTrampoline` ARTIK `self.fiber.pending_exception`i
    // OKUYOR — `task.fiber` bu YÜZDEN GEÇERLİ (`.pending_exception` alanı
    // BAŞLATILMIŞ) bir işaretçi OLMALI, `undefined` DEĞİL (DİĞER alanlar
    // hiç DOKUNULMADIĞINDAN `undefined` KALABİLİR — `wireField`in AYNI
    // "sadece dokunulan alanı başlat" ilkesi).
    var task_fiber: Fiber = undefined;
    task_fiber.pending_exception = null;
    task.fiber = &task_fiber;

    try std.testing.expect(task.state.load(.acquire) == TaskI64.PENDING);
    // `nox_async_destroy_task`nin GERÇEK CAS mantığının SİMÜLASYONU —
    // `cmpxchgStrong` BAŞARILI OLDUĞUNDA `null` döner (Zig'in KENDİ
    // sözleşmesi, `await_()`nin satır 865'teki AYNI `== null` kontrolüyle
    // TUTARLI).
    try std.testing.expectEqual(@as(?usize, null), task.state.cmpxchgStrong(TaskI64.PENDING, TaskI64.DETACHED, .acq_rel, .acquire));

    TaskI64.entryTrampoline(task);
    // `task`e BURADA (serbest bırakıldıktan sonra) KASITLI olarak hiç
    // erişilmiyor — `entryTrampoline` görevi tamamlayıp KENDİSİ serbest
    // bıraktı (bkz. yukarıdaki not). Testin asıl iddiası, `std.testing.
    // allocator`ın fonksiyon SONUNDA OTOMATİK olarak doğruladığı şeydir:
    // struct ne SIZDI ne de ÇİFT serbest bırakıldı.
}

// **v1.29.11 — GERÇEK, DIŞARIDAN bulunup DOĞRULANMIŞ bir hata İçİn
// eklendi (yukarıdaki `DETACHED`in belge notuyla AYNI kök neden).** Eski
// `detached: bool` tasarımında, `Task[T]` bir `spawn`e argüman olarak
// GEÇİLİP başka bir fiber `await_()` İLE kendini waiter olarak KAYDETMİŞKEN
// sahip `destroy()` çağırırsa, `entryTrampoline`nin `detached` dalı
// `state`e/waiter'a HİÇ BAKMADAN `self`i serbest BIRAKIYORDU — waiter'ın
// fiber'ı SONSUZA KADAR askıda kalıyordu (kayıp uyandırma). Bu test AYNI
// senaryoyu (Faz S.1 testinin AYNI deterministik "gerçek fiber/`scheduler.
// run()` OLMADAN, `entryTrampoline`i DOĞRUDAN çağır" desenini İZLEYEREK,
// manuel bir `Waiter`+SAHTE bir `markReady` KAYDIYLA) kurup: (1) `destroy`
// eşdeğerinin (CAS) ZATEN KAYITLI waiter pointer'ını ASLA ÇİĞNEMEDİĞİNİ,
// (2) `entryTrampoline`nin görev tamamlandığında waiter'ı GERÇEKTEN
// uyandırdığını (ESKİ davranışta ASLA olmazdı) doğrular.
test "v1.29.11: destroy() ZATEN KAYITLI bir waiter'ı ASLA sallandırmaz — entryTrampoline waiter'ı GERÇEKTEN uyandırır" {
    const Fn = struct {
        fn triple(arg: *anyopaque) callconv(.c) i64 {
            const x: *i64 = @ptrCast(@alignCast(arg));
            return x.* * 3;
        }
    };

    var scheduler = try Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();

    const TaskI64 = Task(i64);
    const task = try scheduler.allocator.create(TaskI64);
    var input: i64 = 7;
    task.* = .{ .scheduler = &scheduler, .func = Fn.triple, .arg = &input };
    // Faz SC.1: bkz. yukarıdaki AYNI notun kopyası — `entryTrampoline`
    // `task.fiber.pending_exception`i okuyor.
    var task_fiber: Fiber = undefined;
    task_fiber.pending_exception = null;
    task.fiber = &task_fiber;

    // (1) BAŞKA bir fiber `await_()` çağırmış GİBİ manuel bir `Waiter`
    // KAYDEDİLİR — `await_()`nin KENDİ CAS'ının BİREBİR SİMÜLASYONU.
    // `fake_fiber`in İÇERİĞİ HİÇ OKUNMAZ (`Scheduler.markReady` YALNIZCA
    // işaretçiyi hazır kuyruğa EKLER, İÇERİĞİNİ DEREFERANS ETMEZ), bu
    // yüzden `undefined` bırakmak GÜVENLİDİR.
    var fake_fiber: Fiber = undefined;
    var waiter_scheduler = try Scheduler.init(std.testing.allocator);
    defer waiter_scheduler.deinit();
    var waiter = TaskI64.Waiter{ .fiber = &fake_fiber, .scheduler = &waiter_scheduler };
    try std.testing.expectEqual(@as(?usize, null), task.state.cmpxchgStrong(TaskI64.PENDING, @intFromPtr(&waiter), .acq_rel, .acquire));

    // (2) Sahip ŞİMDİ `destroy()` çağırır (`nox_async_destroy_task`nin
    // GERÇEK CAS mantığının SİMÜLASYONU) — CAS `PENDING` BEKLEDİĞİNDEN
    // (state ARTIK bir waiter pointer'ı) BAŞARISIZ OLMALI, waiter
    // ÇİĞNENMEMELİ.
    const cas_result = task.state.cmpxchgStrong(TaskI64.PENDING, TaskI64.DETACHED, .acq_rel, .acquire);
    try std.testing.expect(cas_result != null); // CAS BAŞARISIZ oldu.
    try std.testing.expectEqual(@intFromPtr(&waiter), task.state.load(.acquire)); // waiter HÂLÂ KAYITLI.

    // (3) Görev TAMAMLANIR — `entryTrampoline` waiter'ı GERÇEKTEN
    // uyandırmalı (ESKİ davranışta `detached` yanlışlıkla `true`
    // olduğundan bu ASLA gerçekleşmezdi) VE `task`i SERBEST BIRAKMAMALI
    // (waiter'ın `await_()`ı `self.result`ı OKUYANA kadar CANLI kalmalı).
    try std.testing.expectEqual(@as(usize, 0), waiter_scheduler.ready.items.len);
    TaskI64.entryTrampoline(task);
    // `markReady` GERÇEKTEN çağrıldı — waiter'ın fiber'ı `waiter_
    // scheduler`ın hazır kuyruğuna EKLENDİ (ESKİ davranışta bu SATIR
    // ASLA gerçekleşmezdi, waiter SONSUZA KADAR askıda kalırdı).
    try std.testing.expectEqual(@as(usize, 1), waiter_scheduler.ready.items.len);
    try std.testing.expectEqual(@as(*Fiber, &fake_fiber), waiter_scheduler.ready.items[0]);
    try std.testing.expectEqual(TaskI64.COMPLETED, task.state.load(.acquire));
    try std.testing.expectEqual(@as(i64, 21), task.result);
    // `entryTrampoline` `task`i SERBEST BIRAKMADI (waiter-uyandırma dalı
    // `self`e HİÇ DOKUNMAZ) — bu YÜZDEN burada elle serbest bırakmak
    // GÜVENLİDİR (double-free OLSAYDI `std.testing.allocator`
    // YAKALARDI).
    scheduler.allocator.destroy(task);
}

// **v1.29.12 — GERÇEK, canlı bir SIGSEGV reprodüksiyonuyla bulunan bir
// hata İçİn eklendi.** `Task[T]` bir `spawn`e argüman olarak GEÇİLİP
// sahip HENÜZ görev tamamlanmadan `destroy()` çağırdığında, v1.29.11'in
// (refcount OLMADAN) `state`i KOŞULSUZ `PENDING`den `DETACHED`ye CAS eden
// mantığı, DAHA SONRA GERÇEKTEN `await_()` çağıran (spawn edilen
// kapanışın KENDİSİ GİBİ) bir tüketicinin `state`i ARTIK `PENDING`
// BULAMAMASINA (CAS BAŞARISIZ, `suspendCurrent()` HİÇ ÇAĞRILMADAN
// `self.result`in HENÜZ YAZILMAMIŞ ÇÖP değerinin SESSİZCE dönmesine) yol
// AÇARDI — Channel'ın çökmesinden DAHA SİNSİ bir hata sınıfı (ÇÖKMEZ,
// SESSİZCE YANLIŞ VERİ döner). Bu test `refcount=2` (owner + spawn edilen
// kapanışın KENDİ referansı) durumunda: (1) owner'ın ERKEN `destroy()`u
// `state`e HİÇ DOKUNMADIĞINI (SADECE refcount azaltıldığını), (2) DAHA
// SONRA GERÇEK tüketicinin `await_()`ının `state`i HÂLÂ `PENDING` BULUP
// DOĞRU şekilde askıya ALINDIĞINI, (3) görev tamamlandığında DOĞRU
// sonucu ALDIĞINI kanıtlar.
test "v1.29.12: refcount=2 iken ERKEN destroy() state'e DOKUNMAZ — GERÇEK bir tüketici DAHA SONRA çöp veri YERİNE doğru sonucu alır" {
    const Fn = struct {
        fn triple(arg: *anyopaque) callconv(.c) i64 {
            const x: *i64 = @ptrCast(@alignCast(arg));
            return x.* * 3;
        }
    };

    var scheduler = try Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();

    const TaskI64 = Task(i64);
    const task = try scheduler.allocator.create(TaskI64);
    var input: i64 = 7;
    task.* = .{ .scheduler = &scheduler, .func = Fn.triple, .arg = &input };
    // Faz SC.1: bkz. yukarıdaki AYNI notun kopyası — `entryTrampoline`
    // `task.fiber.pending_exception`i okuyor.
    var task_fiber: Fiber = undefined;
    task_fiber.pending_exception = null;
    task.fiber = &task_fiber;
    // İKİ sahip VAR: owner (İLK, `refcount` `1`den BAŞLAR) + spawn edilen
    // kapanışın KENDİ retain edilmiş referansı (bkz. `compiler/codegen_qbe/
    // ownership.zig`nin `retainNonArcValue`i, `async_thread.zig`nin
    // `genSpawnExpr`inin ÇAĞIRDIĞI) — TOPLAM 2.
    _ = task.refcount.fetchAdd(1, .acq_rel);
    try std.testing.expectEqual(@as(u32, 2), task.refcount.load(.acquire));

    // (1) Sahip (owner) ERKEN `destroy()` çağırır (`nox_async_destroy_task`
    // nin GERÇEK mantığının BİREBİR SİMÜLASYONU: ÖNCE refcount azalt) —
    // BAŞKA bir sahip (spawn edilen kapanış) VAR OLDUĞUNDAN `state`e HİÇ
    // DOKUNULMAMALI.
    try std.testing.expectEqual(@as(u32, 2), task.refcount.fetchSub(1, .acq_rel));
    try std.testing.expectEqual(TaskI64.PENDING, task.state.load(.acquire));

    // (2) GERÇEK bir tüketici (spawn edilen kapanışın KENDİSİ) ŞİMDİ
    // `await_()` çağırır — `state` HÂLÂ `PENDING` OLDUĞUNDAN (refcount
    // SAYESİNDE ERKEN `DETACHED`ye GEÇMEDİĞİNDEN) CAS BAŞARILI olmalı VE
    // GERÇEKTEN askıya ALINMALI (v1.29.11 ÖNCESİ bu AŞAMADA `state` ZATEN
    // `DETACHED` OLACAĞINDAN CAS BAŞARISIZ olur, `suspendCurrent()` HİÇ
    // ÇAĞRILMADAN ÇÖP `self.result` SESSİZCE dönerdi).
    var fake_fiber: Fiber = undefined;
    var waiter_scheduler = try Scheduler.init(std.testing.allocator);
    defer waiter_scheduler.deinit();
    var waiter = TaskI64.Waiter{ .fiber = &fake_fiber, .scheduler = &waiter_scheduler };
    try std.testing.expectEqual(@as(?usize, null), task.state.cmpxchgStrong(TaskI64.PENDING, @intFromPtr(&waiter), .acq_rel, .acquire));

    // (3) Görev TAMAMLANIR — tüketici GERÇEKTEN uyandırılır, DOĞRU
    // sonucu alır.
    TaskI64.entryTrampoline(task);
    try std.testing.expectEqual(@as(usize, 1), waiter_scheduler.ready.items.len);
    try std.testing.expectEqual(TaskI64.COMPLETED, task.state.load(.acquire));
    try std.testing.expectEqual(@as(i64, 21), task.result);

    // (4) Tüketicinin KENDİ `destroy()`u (`nox_async_destroy_task`nin
    // GERÇEK mantığının BİREBİR SİMÜLASYONU) — refcount SON kez azaltılır
    // (1→0), `state` ZATEN `COMPLETED` OLDUĞUNDAN GERÇEK temizlik
    // tetiklenir.
    try std.testing.expectEqual(@as(u32, 1), task.refcount.fetchSub(1, .acq_rel));
    try std.testing.expect(task.state.cmpxchgStrong(TaskI64.PENDING, TaskI64.DETACHED, .acq_rel, .acquire) != null);
    scheduler.allocator.destroy(task);
}

// ---- Faz MN.6: STW bariyeri (sense-reversing barrier) testi ----
//
// `alloc/`den TAMAMEN BAĞIMSIZ (`async-rt-test`nin HIZLI çalıştırdığı
// standalone hedefin BİR PARÇASI) — GERÇEK bir `WorkerPool` KURULMAZ,
// `PoolLink`in TÜM alanları BURADA ELLE inşa edilir. Bariyerin KENDİSİNE
// ODAKLANIR (`Scheduler.stwParticipate`i doğrudan çağırır) — bu, "TEK bir
// paylaşılan bayrağın YENİDEN KULLANIMI" ABA-tipi hatasının (bkz. proje
// planı, "Faz MN.6" tasarım notu #1) DOĞRUDAN regresyon testidir: HATALI
// tasarımla BU test 50 round'un ÇOK ÖNCESİNDE bir straggler worker'ın
// SONSUZA KADAR bloke KALMASIYLA (dolayısıyla `t.join()`ün ASLA
// DÖNMEMESİYLE) ASILI KALIRDI.

test "Faz MN.6: STW bariyeri (sense-reversal) ART ARDA round'larda KİLİTLENMEDEN çalışır" {
    const N = 4;
    const ROUNDS = 50;

    const Shared = struct {
        stw_requested: std.atomic.Value(bool) = .init(false),
        stw_arrived: std.atomic.Value(usize) = .init(0),
        stw_sense: std.atomic.Value(bool) = .init(false),
        // Faz [YENİ]: bu test `stw_requested`i DOĞRUDAN (sürücüden) CAS'lar,
        // `tryPermanentExit`/kilit YOLUNU HİÇ egzersiz ETMEZ — `stw_round_n`
        // BU YÜZDEN SABİT N'e eşitlenip HİÇ değiştirilmez (`stwParticipate`nin
        // ARTIK `sibling_deques.len` YERİNE BUNU okuduğu değişiklikle
        // UYUMLU kalması İçİn).
        stw_lock: SpinLock = .{},
        active_workers: std.atomic.Value(usize) = .init(N),
        stw_round_n: std.atomic.Value(usize) = .init(N),
        collect_count: std.atomic.Value(usize) = .init(0),
        live_count: std.atomic.Value(usize) = .init(0),
        waiting_on_io: std.atomic.Value(usize) = .init(0),
        idle_workers: std.atomic.Value(usize) = .init(0),
        ready_total: std.atomic.Value(usize) = .init(0),
        activity_epoch: atomic_compat.Value(u64) = .init(0),
        deques: [N]Deque = @splat(.{}),
        deque_ptrs: [N]*Deque = undefined,
        wake_fds: [N]std.atomic.Value(i32) = @splat(.init(-1)),
        rounds_done: [N]std.atomic.Value(usize) = @splat(.init(0)),
    };

    const Fn = struct {
        fn fakeCollect(rt: ?*anyopaque) callconv(.c) void {
            const s: *Shared = @ptrCast(@alignCast(rt.?));
            _ = s.collect_count.fetchAdd(1, .monotonic);
        }

        fn workerBody(shared: *Shared, own_slot: usize) void {
            var sched = Scheduler.init(std.testing.allocator) catch @panic("the scheduler could not be started");
            defer sched.deinit();
            sched.attachToPool(.{
                .own_slot = own_slot,
                .sibling_deques = &shared.deque_ptrs,
                .live_count = &shared.live_count,
                .waiting_on_io = &shared.waiting_on_io,
                .idle_workers = &shared.idle_workers,
                .ready_total = &shared.ready_total,
                .activity_epoch = &shared.activity_epoch,
                .stw_requested = &shared.stw_requested,
                .stw_arrived = &shared.stw_arrived,
                .stw_sense = &shared.stw_sense,
                .stw_lock = &shared.stw_lock,
                .active_workers = &shared.active_workers,
                .stw_round_n = &shared.stw_round_n,
                .wake_fds = &shared.wake_fds,
                .collect_fn = &fakeCollect,
                .rt = shared,
            }) catch {};

            var r: usize = 0;
            while (r < ROUNDS) : (r += 1) {
                while (!shared.stw_requested.load(.acquire)) thread_spawn.yield();
                sched.stwParticipate();
                _ = shared.rounds_done[own_slot].fetchAdd(1, .monotonic);
            }
        }
    };

    var shared = Shared{};
    for (0..N) |i| shared.deque_ptrs[i] = &shared.deques[i];

    var threads: [N]std.Thread = undefined;
    for (&threads, 0..) |*t, i| {
        t.* = try std.Thread.spawn(.{}, Fn.workerBody, .{ &shared, i });
    }

    // Faz MN.6: ART ARDA `ROUNDS` round'u SÜRÜCÜLE — HER round'u BAŞLATMADAN
    // ÖNCE ÖNCEKİ round'un GERÇEKTEN TAMAMLANDIĞINI (`collect_count`
    // ARTTI) doğrula, bu YÜZDEN round'lar ASLA ÇAKIŞMAZ (sense-reversal
    // düzeltmesinin DOĞRU çalıştığının bağımsız bir kanıtı).
    var round: usize = 0;
    while (round < ROUNDS) : (round += 1) {
        // **GERÇEK, DENEYEREK BULUNAN hata**: `collect_fn` (`fakeCollect`)
        // `collect_count`u lider'in `arrived`/`stw_requested`i TEMİZLEMESİNDEN
        // ÖNCE artırır — bu YÜZDEN bu sürücü, "önceki round bitti" sinyalini
        // (`collect_count` arttı) lider HENÜZ `stw_requested`i `false`
        // YAPMADAN görebilir. TEK seferlik bir `cmpxchgStrong` (ÖNCEKİ
        // kod) bu dar pencerede BAŞARISIZ olup HİÇ TEKRAR DENEMEZSE, `true`
        // değeri KALICI olarak KAYBOLUR — lider (ÖNCEKİ round'dan) HEMEN
        // ARDINDAN `false` yazar VE HİÇ KİMSE bir daha `true` YAZMAZ,
        // TÜM worker'lar `stwParticipate`in dışındaki OUTER `while
        // (!stw_requested.load()) yield();` döngüsünde SONSUZA KADAR
        // döner (GERÇEKTEN, `zig build test`in TAM takımında, 494% CPU'lu
        // bir livelock OLARAK gözlemlendi). Düzeltme: `false`→`true`
        // GEÇİŞİNİ GERÇEKTEN BAŞARANA KADAR TEKRAR DENE — üretim kodundaki
        // (`nox_cycle_possible_root`) TEK-seferlik cmpxchg GÜVENLİDİR
        // ÇÜNKÜ o SÜREKLİ tekrar tekrar çağrılır (HER olası-kök olayında);
        // BU test sürücüsü İSE round başına TAM BİR KEZ çağrıldığından
        // KENDİ İçİNDE tekrar etmesi GEREKİR.
        while (shared.stw_requested.cmpxchgWeak(false, true, .acq_rel, .monotonic) != null) {
            thread_spawn.yield();
        }
        while (shared.collect_count.load(.acquire) <= round) thread_spawn.yield();
    }

    for (&threads) |t| t.join();

    try std.testing.expectEqual(@as(usize, ROUNDS), shared.collect_count.load(.monotonic));
    for (0..N) |i| {
        try std.testing.expectEqual(@as(usize, ROUNDS), shared.rounds_done[i].load(.monotonic));
    }
}

// ---- Yanlış-pozitif deadlock regresyonu: başka işçinin hazır listesindeki fiber ----
//
// Aşırı CPU açlığında bir işçi "boşta" sayılırken kendi `ready` listesindeki fiber'ı işleyemeden >20 ms zamanlayıcıdan düşebilir; diğer işçi "herkes boşta, deque'ler boş,
// epoch aynı" görüp deadlock ilan ederdi (yük altında wasm-threads `async_task_churn_long`ta 12/30 tekrar üretildi). `pool_ready_total` > 0 iken ilan EDİLMEMELİ.

test "poolWideDeadlockCheck: havuzdaki herhangi bir hazır listede fiber varken deadlock ilan etmez" {
    if (comptime is_freestanding) return error.SkipZigTest;
    // Windows'ta uyandırma borusu (`makeSelfPipe`) yok, `attachToPool` bağlanamaz: mantık platformdan bağımsızdır, Linux/macOS'ta koşar.
    if (comptime builtin.os.tag == .windows) return error.SkipZigTest;
    var stw_requested: std.atomic.Value(bool) = .init(false);
    var stw_arrived: std.atomic.Value(usize) = .init(0);
    var stw_sense: std.atomic.Value(bool) = .init(false);
    var stw_lock: SpinLock = .{};
    var active_workers: std.atomic.Value(usize) = .init(1);
    var stw_round_n: std.atomic.Value(usize) = .init(1);
    var live_count: std.atomic.Value(usize) = .init(1);
    var waiting_on_io: std.atomic.Value(usize) = .init(0);
    var idle_workers: std.atomic.Value(usize) = .init(0);
    var ready_total: std.atomic.Value(usize) = .init(0);
    var activity_epoch: atomic_compat.Value(u64) = .init(0);
    var deque: Deque = .{};
    var deque_ptrs = [_]*Deque{&deque};
    var wake_fds = [_]std.atomic.Value(i32){.init(-1)};

    const Fn = struct {
        fn collect(_: ?*anyopaque) callconv(.c) void {}
    };
    var sched = try Scheduler.init(std.testing.allocator);
    defer sched.deinit();
    try sched.attachToPool(.{
        .own_slot = 0,
        .sibling_deques = &deque_ptrs,
        .live_count = &live_count,
        .waiting_on_io = &waiting_on_io,
        .idle_workers = &idle_workers,
        .ready_total = &ready_total,
        .activity_epoch = &activity_epoch,
        .stw_requested = &stw_requested,
        .stw_arrived = &stw_arrived,
        .stw_sense = &stw_sense,
        .stw_lock = &stw_lock,
        .active_workers = &active_workers,
        .stw_round_n = &stw_round_n,
        .wake_fds = &wake_fds,
        .collect_fn = &Fn.collect,
        .rt = null,
    });

    // Başka bir işçinin hazır listesinde fiber var (sayaç 1): deadlock DEĞİL.
    ready_total.store(1, .release);
    try std.testing.expect(!sched.poolWideDeadlockCheck());
    // Pozitif kontrol: sayaç 0 iken aynı durum (tek işçi, canlı fiber, hazır iş yok) deadlock'tur.
    ready_total.store(0, .release);
    try std.testing.expect(sched.poolWideDeadlockCheck());
}
