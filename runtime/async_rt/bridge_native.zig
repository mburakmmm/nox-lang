//! Nox async çalışma zamanı — C ABI köprüsü (bkz. nox-teknik-spesifikasyon.md
//! §3.21, aşama 4). `scheduler.zig`/`channel.zig`in comptime-generic
//! `Task(T)`/`Channel(T)`i QBE'nin ürettiği DÜZ, generic OLMAYAN makine
//! kodundan DOĞRUDAN çağrılamaz (QBE bir generic ÖRNEKLEYEMEZ) — bu yüzden
//! burada TEK, somut `T = i64` örneklemesi kullanılır. Nox'un TÜM değerleri
//! (int/float/bool/str işaretçisi/sınıf işaretçisi/liste işaretçisi) zaten
//! QBE'de 8 baytlık tekdüze bir gösterime sahip olduğundan (`l` ya da
//! bit-yeniden-yorumlanmış `w`/`d`), bu HİÇBİR bilgi kaybına yol açmaz —
//! gerçek tip dönüşümü (int/float/bool/str/sınıf/liste) codegen tarafında
//! (bkz. `codegen_qbe/codegen.zig`, `toPayload`/`fromPayload`) yapılır.
//!
//! **Her OS iş parçacığının KENDİ zamanlayıcısı — `threadlocal` durum
//! (Faz BB.1, bkz. nox-teknik-spesifikasyon.md §3.47):** Faz AA.1'in
//! araştırmasının (§3.46) tespit ettiği TEK gerçek "süreç geneli tek
//! zamanlayıcı" varsayımı BUYDU — `Scheduler.init`/`IoReactor.init`
//! ZATEN allocator-only/sıfır-argümanlı, tamamen örnek-tabanlıydı, TEK
//! engel bu `var`ın modül-seviyesi (süreç geneli) OLMASIYDI.
//! `threadlocal`a çevrilerek `nox.thread.spawn`in (Faz BB.2+)
//! paylaşımsız (shared-nothing) modeli MÜMKÜN oldu: her OS iş parçacığı
//! KENDİ `nox_async_init`ini ÇAĞIRIR, KENDİ bağımsız `Scheduler`/
//! `IoReactor`ünü (KENDİ kqueue/epoll fd'si) kurar — `rt` bağlamına
//! (İlke #6) BİLİNÇLİ olarak EKLENMEDİ (RuntimeState katmanı async'ten
//! BAĞIMSIZ kalmalı), YERİNE Zig'in KENDİ `threadlocal` ilkeli
//! desteği KULLANILDI — HİÇBİR ek senkronizasyon/kilit GEREKMEDİ.
//!
//! **Deadlock:** `nox_async_run_to_completion`, zamanlayıcı `error.Deadlock`
//! döndürürse süreci `nox_unhandled_exception` ile AYNI desende
//! (`runtime/errors/handle.zig`) sonlandırır — Nox'un TAM istisna
//! mekanizmasına (raise/try/except) entegre etmek bu fazın kapsamı DIŞI
//! bırakıldı (bkz. spec, "kalan" notu).

const std = @import("std");
const builtin = @import("builtin");
const asap = @import("../alloc/asap.zig");
const fiber_mod = @import("fiber.zig");
const scheduler_mod = @import("scheduler.zig");
const channel_mod = @import("channel.zig");
const worker_pool_mod = @import("worker_pool.zig");

/// Faz F.0.7 (bkz. plan dosyası "Kritik düzeltme #3"in çözümü): `nox_
/// async_init`in havuz-bağlama bloğu (aşağıda) `worker_pool_mod.WorkerPool`ı
/// (VE onun `std.Thread.spawn`ını) KOŞULSUZ referans alıyordu — BU,
/// `state.worker_pool` bir ÇALIŞMA-ZAMANI kontrolü OLDUĞUNDAN, fiber.zig'in
/// ORİJİNAL hatasıyla AYNI kök nedenle (Zig HER İKİ dalı da semantik analiz
/// eder), freestanding'de `worker_pool.zig`nin GERÇEK OS iş parçacığı
/// spawn'ını ZORLA çekerdi. F.2'nin capability allowlist'i `nox.thread.
/// pool_run`ı ZATEN reddettiğinden, bu blok freestanding'de HİÇ GEREKMEZ —
/// dışarıdan bir `if (comptime !is_freestanding)` İLE SARILIR (hosted'da
/// `is_freestanding` HER ZAMAN `false` OLDUĞUNDAN davranış SIFIR değişir).
/// `+atomics` açık wasm (ADR-015) iş parçacıklı olduğundan yerel (freestanding olmayan) yolları kullanır; çıplak donanım/tek iş parçacıklı wasm "freestanding" kalır.
const is_freestanding = (builtin.os.tag == .freestanding or builtin.os.tag == .other) and !(builtin.cpu.arch.isWasm() and std.Target.wasm.featureSetHas(builtin.cpu.features, .atomics));
/// Faz F.0.3: `nox_async_deadlock_abort`ın tanı mesajını enjekte
/// edilebilir hâle getirmek İçİn (bkz. onun belge notu).
const diag_sink = @import("diag_sink");
const wasm_host = @import("../wasm_host.zig");
/// Faz MN.6: `nox_async_init`in havuzlu dalının `PoolLink.collect_fn`e
/// GERÇEK `nox_cycle_collect`i BAĞLAYABİLMESİ İçİn — `scheduler.zig`nin
/// KENDİSİ BUNU YAPAMAZ (bkz. onun belge notu, "runtime/alloc/den
/// bağımsız kalma" sınırı), `bridge.zig` İSE SINIRSIZ bir bağlamdır.
const cycle_detector = @import("../alloc/cycle_detector.zig");

const TaskI64 = scheduler_mod.Task(i64);
const ChannelI64 = channel_mod.Channel(i64);

/// Faz SC.1: `runtime/errors/handle.zig`nin `nox_raise`ı — `handle.zig`
/// ZATEN `bridge.zig`yi import ETTİĞİNDEN (`bridge.currentFiber()` İçİn)
/// TERS yönde bir `@import` GERÇEK bir döngüsel bağımlılık OLURDU;
/// `worker_pool.zig`nin `nox_arena_create`/vb. İçİn ZATEN kullandığı AYNI
/// "export edilmiş C-ABI sembolünü `extern fn` OLARAK bildir" deseni
/// KULLANILIR (bağlayıcı SEMBOL adını çözer, HİÇBİR `@import` GEREKMEZ).
extern fn nox_raise(rt: ?*anyopaque, obj: ?*anyopaque, line: i64) callconv(.c) void;

/// Bulundu (bkz. proje belleği "v4 pre20 stdlib roadmap"): `threadlocal
/// var` freestanding'de GERÇEK bir #GP çökmesine yol AÇIYORDU — `boot.S`
/// HİÇBİR ZAMAN TLS kurmaz (`FS_BASE` MSR'ı initialize EDİLMEZ), bu
/// YÜZDEN `%fs:offset`-bağıl erişim anlamsız bir adrese çözümleniyordu
/// (GERÇEK bir QEMU/GDB oturumuyla, TAM OLARAK BU atamada — `nox_async_
/// init`in AŞAĞIDAKİ `g_scheduler = Scheduler.init(...)` satırı —
/// KANITLANDI). Çözüm: freestanding (HER ZAMAN tek-çekirdekli, GERÇEK
/// OS iş parçacığı ASLA YOK) İçİn düz bir `var`a düşülür — hosted'da
/// (`is_freestanding == false`, comptime'da ELENİR) `threadlocal`
/// davranışı (bkz. AŞAĞIDAKİ "g_scheduler threadlocal" testi) BİREBİR
/// DEĞİŞMEDEN kalır. Depolama artık `GSchedulerSlot.value` ÜZERİNDEN
/// erişilir (TÜM aşağıdaki kullanım siteleri bu YENİ adı kullanır).
const GSchedulerSlot = if (is_freestanding) struct {
    var value: ?scheduler_mod.Scheduler = null;
} else struct {
    threadlocal var value: ?scheduler_mod.Scheduler = null;
};

/// Stdlib fazı §D.1.3 (bkz. nox-teknik-spesifikasyon.md) — `nox.http`in
/// Zig kabuğu (giden istekler İÇİN arka plan iş parçacığı + tamamlanma
/// pipe'ı beklerken) GERÇEKTEN bir fiber İÇİNDE mi çalıştığımızı bilmek
/// zorundadır: `Scheduler.suspendForIo`, `self.current.?` UNWRAP ettiğinden
/// (bkz. onun belge notu, "ÇAĞIRAN fiber" varsayımı), fiber DIŞINDA (ör.
/// `async` HİÇ KULLANMAYAN senkron bir üst-düzey Nox betiği, ki BU DURUMDA
/// `g_scheduler` HİÇ İLKLENMEMİŞTİR — bkz. `nox_async_init`in belge notu,
/// "yalnızca modül gerçekten async KULLANIYORSA" çağrılır) çağrılması
/// GÜVENSİZDİR. Bu fonksiyon yalnızca GÜVENLE `suspendForIo` çağrılabilecek
/// durumda (zamanlayıcı VAR VE şu an bir fiber ÇALIŞIYOR) `*Scheduler`
/// döner; aksi halde `null` — çağıran taraf `null` durumunda sıradan
/// (bloklayan) bir bekleyişe düşer (senkron kod için tamamen GÜVENLİDİR,
/// çünkü zaten korunacak BAŞKA bir fiber YOKTUR).
pub fn currentFiberScheduler() ?*scheduler_mod.Scheduler {
    if (GSchedulerSlot.value) |*s| {
        if (s.current != null) return s;
    }
    return null;
}

/// Faz OO.2 (bkz. nox-teknik-spesifikasyon.md §3.83, `TaskLocal[T]`):
/// `currentFiberScheduler`in AYNI "sadece GERÇEKTEN bir fiber çalışıyorsa"
/// koruması, ama doğrudan `*Fiber`i döner — `runtime/async_rt/task_local.
/// zig`nin `nox_tasklocal_get/set/clear`i BUNU kullanır. Bir fiber DIŞINDA
/// (senkron üst-düzey kod) çağrılırsa `null` döner — çağıran taraf BUNU
/// "hiçbir değer YOK" olarak ele almalıdır (`suspendForIo`nun AKSİNE
/// burada panik ATILMAZ, ÇÜNKÜ TaskLocal fiber DIŞINDA da SÖZDİZİMSEL
/// olarak ÇAĞRILABİLİR bir metod çağrısıdır — checker BUNU kısıtlamaz).
/// Çalışan görevin `TaskLocal` haritası (fiber dışında `null`).
pub fn currentTaskLocals() ?*@import("task_local_entry.zig").Map {
    const f = currentFiber() orelse return null;
    return &f.task_locals;
}

/// Zamanlayıcı başlatılmış mı (`nox_async_init` çağrıldı mı)? Fiber dışından (ana akıştan) zamanlayıcıyı sürmek isteyen host köprüleri (`http_server_wasm.zig`) kullanır.
pub fn schedulerReady() bool {
    return GSchedulerSlot.value != null;
}

/// UR-011: çağıran iş parçacığının zamanlayıcısı (host görev işçisi `nox_async_init`ten SONRA kancayı bağlamak için); `null` = başlatılmamış.
pub fn hostScheduler() ?*scheduler_mod.Scheduler {
    if (GSchedulerSlot.value) |*s| return s;
    return null;
}

pub fn currentFiber() ?*fiber_mod.Fiber {
    if (GSchedulerSlot.value) |*s| return s.current;
    return null;
}

fn allocatorFromRt(rt: ?*anyopaque) std.mem.Allocator {
    const state: *asap.RuntimeState = @ptrCast(@alignCast(rt.?));
    return state.allocator();
}

/// Modülün TEK zamanlayıcısını başlatır — codegen, `main`in başında (yalnızca
/// modül gerçekten async bir yapı KULLANIYORSA) bir kez çağırır. `pub` —
/// stdlib fazı §D.1.3: `nox.http`in Zig kabuğunun birim testleri (bkz.
/// `stdlib_shims/http_client.zig`) gerçek eşzamanlılığı kanıtlamak için
/// KENDİ fiber senaryolarını kurar, bu yüzden bunu DOĞRUDAN Zig seviyesinde
/// çağırabilmelidir (`str.zig`/`dict.zig`nin AYNI gerekçeyle ZATEN yaptığı
/// `pub` düzeltmesiyle TUTARLI).
pub export fn nox_async_init(rt: ?*anyopaque) void {
    // D.0 (bkz. nox-teknik-spesifikasyon.md §3.29): `Scheduler.init` artık
    // reaktörün `kqueue()`sini açtığından fallible — bu, `nox_rc_alloc`ın
    // `null` dönmesi kadar SON DERECE nadir bir kaynak tükenmesi senaryosudur
    // (bkz. `markReady`in AYNI gerekçeyle kullandığı `@panic`).
    GSchedulerSlot.value = scheduler_mod.Scheduler.init(allocatorFromRt(rt)) catch @panic("the async scheduler could not be started (kqueue)");
    // Faz MN.9.1: `scheduler.zig`nin standalone `currentScheduler()`ıyla
    // eşitlenir — bkz. onun belge notu (`Channel[T]`nin çapraz-worker
    // düzeltmesi BUNA dayanır).
    scheduler_mod.setCurrentScheduler(&GSchedulerSlot.value.?);

    // Faz MN.4/5: `rt`nin `RuntimeState.worker_pool`u SET İSE (bkz.
    // `worker_pool.zig`nin `WorkerPool.create`ı) bu OS iş parçacığı bir
    // havuzun parçasıdır — `g_scheduler`ı `asap.currentWorkerSlot()` İLE
    // belirlenen KENDİ slotuna BAĞLAR. `worker_pool == null` İKEN
    // (BUGÜNKÜ, paylaşımsız kullanım) BU BLOK HİÇ ÇALIŞMAZ, davranış
    // BİREBİR AYNI kalır. Faz MN.4/5.8: `scheduler.zig`nin `attachToPool`ı
    // ARTIK `worker_pool.Worker`nin TAM TİPİNİ ALMAZ (bkz. onun belge
    // notu, "runtime/alloc/den bağımsız kalma" sınırı) — SADECE İLKEL
    // (`WorkerPool`den ÇIKARILAN) değerlerle çağrılır; BU çıkarma İŞİ
    // BURADA (HEM `scheduler_mod` HEM `worker_pool_mod`u SERBESTÇE
    // ithal edebilen `bridge.zig`de) yapılır.
    const state: *asap.RuntimeState = @ptrCast(@alignCast(rt.?));
    // Faz [YENİ] (bkz. plan dosyası "İki gerçek performans regresyonunu
    // düzeltme"): `asap.RuntimeState.fiber_ever_active`nin belge notu —
    // BU çağrının KENDİSİ, BU iş parçacığının bir fiber'ı hiç çalıştırıp
    // çalıştırmayacağının (`g_scheduler` threadlocal'ının doldurulduğu)
    // TEK noktasıdır, bu YÜZDEN KOŞULSUZ işaretlenir.
    @atomicStore(u8, &state.hot().fiber_ever_active, 1, .monotonic);
    if (comptime !is_freestanding) {
        if (state.worker_pool) |wp_ptr| {
            const pool: *worker_pool_mod.WorkerPool = @ptrCast(@alignCast(wp_ptr));
            const slot = asap.currentWorkerSlot();
            GSchedulerSlot.value.?.attachToPool(.{
                .own_slot = slot,
                .sibling_deques = pool.deque_list,
                .live_count = pool.pool_live_count,
                .waiting_on_io = pool.pool_waiting_on_io,
                .idle_workers = pool.pool_idle_workers,
                .ready_total = pool.pool_ready_total,
                .activity_epoch = pool.pool_activity_epoch,
                .stw_requested = pool.pool_stw_requested,
                .stw_arrived = pool.pool_stw_arrived,
                .stw_sense = pool.pool_stw_sense,
                .stw_lock = pool.pool_stw_lock,
                .active_workers = pool.pool_active_workers,
                .stw_round_n = pool.pool_stw_round_n,
                .started_workers = pool.pool_started_workers,
                .my_stat = &pool.pool_slot_stats[slot],
                .shared_stacks = &pool.shared_stacks,
                .wake_fds = pool.wake_fds,
                .collect_fn = &cycle_detector.nox_cycle_collect,
                .rt = rt,
            }) catch {};
            // Faz MN.9.3: `pool_bridge.zig`nin `broadcastRunOnEachWorker`ının
            // (bkz. `nox_pool_serve`) BU worker'ı `scheduler.spawnToForeignScheduler`
            // İLE HEDEFLEYEBİLMESİ İçİn KENDİ `*Scheduler`ını (`attachToPool`
            // BAŞARILI OLDUKTAN SONRA, ARTIK GÜVENLE ÇALINABİLİR/uyandırılabilir
            // OLDUĞUNDA) yayınlar.
            state.pool_ext.?.pool_scheduler_ptrs[slot].store(&GSchedulerSlot.value.?, .release);
        }
    }
}

/// `Scheduler`in KENDİ iç durumunu (hazır kuyruğu) serbest bırakır — codegen,
/// `nox_runtime_deinit`den HEMEN ÖNCE `main`in sonunda bir kez çağırır.
/// **Bulunan gerçek hata:** bu çağrı UNUTULURSA, `Scheduler.ready`nin
/// (`ArrayListUnmanaged`) arka plan dizisi HER async programda sızar
/// (DebugAllocator tarafından yakalanır) — yalnızca bu köprünün KENDİ
/// testlerinde elle çağrılıyordu, gerçek derlenmiş programların yolunda
/// EKSİKTİ.
pub export fn nox_async_deinit(rt: ?*anyopaque) void {
    _ = rt;
    if (GSchedulerSlot.value) |*s| s.deinit();
    GSchedulerSlot.value = null;
    scheduler_mod.setCurrentScheduler(null);
}

/// `func(arg)`i hemen bir yeşil iş parçacığında başlatır, bir `Task`
/// tutamacı (opak işaretçi) döner. `func`, codegen'in HER `spawn` çağrı
/// sitesi için ürettiği, argümanları paketten çıkarıp gerçek `async def`
/// fonksiyonunu çağıran bir sarmalayıcıdır (bkz. codegen.zig, `genSpawnExpr`).
pub export fn nox_async_spawn(rt: ?*anyopaque, func: *const fn (scheduler_mod.TaskArg) callconv(.c) i64, arg: ?*anyopaque) ?*anyopaque {
    // Faz MN.4/5.7: `rt` BURADA KULLANILMIYOR — havuzlu/çalma-farkındalı
    // yönlendirme (yeni fiber'ı `markReady` YERİNE `Worker.deque`ye PUSH
    // etmek) `scheduler_mod.spawn`ın KENDİSİNDE, `scheduler.worker`
    // ÜZERİNDEN yapılıyor (bkz. onun belge notu) — `g_scheduler` `nox_
    // async_init`de ZATEN `attachToPool` İLE bağlandığından BURADA AYRICA
    // `rt`ye bakmaya GEREK YOK.
    _ = rt;
    const task = scheduler_mod.spawn(&GSchedulerSlot.value.?, i64, func, scheduler_mod.taskArg(arg.?)) catch @panic("OOM: spawn");
    return task;
}

/// Faz [YENİ] (bkz. plan dosyası "pool_bridge'in çapraz-worker entry-
/// çalınması yarışını düzeltme"): `nox_async_spawn`nin AYNI `g_scheduler`
/// erişimi, AMA `scheduler_mod.spawn` (ÇALINABİLİR) YERİNE `scheduler_mod.
/// spawnPinned` (bkz. onun belge notu) çağırır — SADECE `pool_bridge.zig`nin
/// `nox_pool_serve`si (HER worker'ın KENDİ accept-döngüsünü ÇALIŞTIRMASI
/// GEREKEN, YAPIS AL olarak ÇALINAMAMASI gereken görevler) TARAFINDAN
/// KULLANILIR — `pub fn` (export fn DEĞİL): codegen'in ÜRETTİĞİ HİÇBİR
/// çağrı sitesi BUNU çağırmaz, SADECE runtime'ın KENDİ İç kullanımı İçİndir.
pub fn spawnPinnedForCurrentThread(func: *const fn (scheduler_mod.TaskArg) callconv(.c) i64, arg: *anyopaque) ?*anyopaque {
    const task = scheduler_mod.spawnPinned(&GSchedulerSlot.value.?, i64, func, scheduler_mod.taskArg(arg)) catch @panic("OOM: spawnPinned");
    return task;
}

/// 2.3 madde 1.7: `$main_body` görevini ÇAĞIRAN iş parçacığının (slot 0) zamanlayıcısına SABİTLEYEN codegen girişi. `nox_async_spawn` ile spawn edilen `$main_body` (çalınabilir) havuzun başlayan bir
/// işçisi tarafından çalınabiliyordu; o durumda modül-global ilklendirme deyimleri (`$main_body` içinde kaynak sırasıyla çalışır) o işçinin globals bloğuna yazılır, slot 0'ın bloğu (yalnız tahsis
/// edilmişti) hiç ilklenmezdi ve sonradan slot 0'da çalışan bir fiber (ör. çalınan `run()`) modül-globali 0/ilklenmemiş (Debug'da 0xAA) okurdu (~%0,07, ağır CPU yarışında). Yalnızca `--release`
/// havuz yolunda kullanılır.
pub export fn nox_async_spawn_pinned(rt: ?*anyopaque, func: *const fn (scheduler_mod.TaskArg) callconv(.c) i64, arg: ?*anyopaque) ?*anyopaque {
    _ = rt;
    return spawnPinnedForCurrentThread(func, arg.?);
}

/// Bir `Task`ı bekler — tamamlanmışsa sonucu hemen, değilse çağıran fiber'ı
/// askıya alıp döner (bkz. `Task.await_`).
pub export fn nox_async_await(rt: ?*anyopaque, task: ?*anyopaque) i64 {
    const t: *TaskI64 = @ptrCast(@alignCast(task.?));
    const result = t.await_();
    // Faz SC.1: `t.exc_obj` (bkz. `scheduler.zig`nin `entryTrampoline`ı)
    // sarmalanan `async def` gövdesinde YAKALANMAMIŞ bir istisna VARSA
    // dolar — `t.await_()` (yukarıda) HÂLÂ SUSPEND/RESUME'DAN HEMEN SONRA
    // döndüğünden, ŞU AN çalışan fiber (`bridge.currentFiber()`) TAM
    // OLARAK `await`i ÇAĞIRANIN KENDİSİDİR — `nox_raise` bu YÜZDEN
    // istisnayı DOĞRU (çağıranın) bağlamına yazar; `compiler/codegen_qbe/
    // async_thread.zig`nin `genAwaitExpr`ı BU çağrının HEMEN ARDINDAN
    // `emitExceptionCheck()` çağırıp sıradan çağrılarla AYNI (try'a atla/
    // erken dön/`nox_unhandled_exception`) zincire BAĞLAR. En fazla BİR
    // KEZ tüketilir (`exc_obj = null`) — AYNI, tamamlanmış `Task`ı TEKRAR
    // `await` etmek istisnayı BİR DAHA fırlatmaz (bkz. `exc_obj`in
    // belge notu, `scheduler.zig`).
    if (t.exc_obj) |exc| {
        t.exc_obj = null;
        nox_raise(rt, exc, t.exc_line);
    }
    return result;
}

/// Bir `Task` tutamacını yok eder (yalnızca `Task` struct'ının kendisini —
/// fiber'ı DEĞİL, o zaten `Scheduler.run()` tarafından bitince serbest
/// bırakılır). Codegen bunu HEM modülün üst düzey kodunu sarmalayan
/// `$main_body` görevi İÇİN (hiç `await`lenmediğinden, bkz. `genMain`) `main`in
/// sonunda, HEM de bir `Task`/`Channel`/`dict` tipli değişken yeniden
/// atandığında/kapsam dışına çıktığında ESKİ değer İÇİN çağırır (bkz. Faz S.1,
/// `codegen.zig`nin `destroyNonArcValue`si).
///
/// Görev HENÜZ tamamlanMAMIŞSA struct'ı HEMEN serbest bırakmak GÜVENSİZDİR
/// (bkz. `Task.DETACHED`in belge notu, `scheduler.zig`) — bu durumda `state`
/// atomik olarak `DETACHED`ye CAS edilir, GERÇEK serbest bırakma görev
/// kendi kendine tamamlanınca `entryTrampoline` tarafından yapılır. Bu,
/// "fire-and-forget" (hiç `await` edilmeden bırakılan) görevlerin de
/// sızmadan VE bellek güvenliği ihlal edilmeden temizlenmesini sağlar.
///
/// **v1.29.11 — GERÇEK, DIŞARIDAN bulunup DOĞRULANMIŞ bir hata İçİn
/// düzeltildi:** ESKİDEN (`detached: bool`) bu fonksiyon `state`in
/// COMPLETED OLMADIĞINI görünce KOŞULSUZ `detached = true` yazıyordu —
/// AMA "COMPLETED değil" HEM "hiç waiter yok" HEM "ZATEN GERÇEK bir waiter
/// KAYITLI" (`Task[T]` bir `spawn`e argüman olarak GEÇİLİP BAŞKA bir fiber
/// `await_()` çağırmışsa) anlamına GELEBİLİR — İKİNCİ durumda ESKİ kod
/// waiter'ı ÇİĞNEYİP `entryTrampoline`nin onu ASLA uyandırmamasına (kayıp
/// uyandırma, waiter'ın fiber'ı SONSUZA KADAR askıda) yol AÇIYORDU. Şimdi
/// TEK bir atomik CAS (`PENDING`→`DETACHED`) kullanılır: CAS SADECE HİÇBİR
/// GERÇEK waiter HENÜZ KAYITLI DEĞİLKEN başarılı olur — bu YÜZDEN ZATEN
/// KAYITLI bir waiter ASLA çiğnenemez.
/// **v1.29.12 — GERÇEK, canlı bir SIGSEGV reprodüksiyonuyla bulunan bir
/// hata İçİn eklendi**: `Task[T]` bir `spawn`e argüman olarak GEÇİLİP
/// BAŞKA bir fiber'ın KENDİ (yeni) referansını ALDIĞI durumu (bkz. `Task.
/// refcount`un belge notu, `scheduler.zig`) işaretler — derleyici bunu
/// (`compiler/codegen_qbe/ownership.zig`nin `retainIfAliasing`ı VE
/// `async_thread.zig`nin `genSpawnExpr`i) bir Task-tipli değer HER
/// KOPYALANDIĞINDA (değişkene atama, `spawn` kapanışına paketleme) çağırır.
pub export fn nox_task_retain(task: ?*anyopaque) void {
    const t: *TaskI64 = @ptrCast(@alignCast(task orelse return));
    _ = t.refcount.fetchAdd(1, .acq_rel);
}

/// Faz SC.2 (bkz. plan dosyası "Task[T].cancel() + CancelledError"):
/// `t.cancel()`in runtime karşılığı — SADECE bir bayrak YAZAR, `t.fiber`e
/// HİÇ DOKUNMAZ (Task'ın KENDİ ömrü BOYUNCA — refcount/state NE OLURSA
/// OLSUN — HER ZAMAN GÜVENLİ). Gerçek iptal (CancelledError fırlatma),
/// cancel edilen task'ın KENDİ kodu bir sonraki `await` yaptığında
/// (`genAwaitExpr`, bkz. `nox_task_check_cancelled`) devreye girer.
pub export fn nox_task_cancel(task: ?*anyopaque) void {
    const t: *TaskI64 = @ptrCast(@alignCast(task orelse return));
    t.cancel_requested.store(true, .seq_cst);
    // v2.2.63 (Pulse NOX-ASYNC-001): görev şu an bir kanal alımında / görev beklemesinde askıdaysa bekleyişi bozup uyandır. `park` Task struct'ının alanıdır (fiber'ın DEĞİL), bu yüzden
    // fiber çoktan bitmiş olsa bile erişim güvenlidir; kaydı sahiplenmek ATOMİKtir (`reg.swap(null)`), uyanan fiber `done`u bekler.
    const w = t.park.reg.swap(null, .seq_cst) orelse return;
    _ = w.unpark(w.ctx, &t.park.woken);
    w.done.store(true, .release);
}

/// ŞU AN çalışan fiber'ın son iptal-uyandırılabilir bekleyişi iptalle mi bozuldu? Bayrağı OKUR (tüketmez).
fn cancelWokenPeek() bool {
    const f = currentFiber() orelse return false;
    const park = f.park orelse return false;
    return park.woken.load(.acquire);
}

/// Derleyicinin `await` sonrası denetimi: son iptal-uyandırılabilir bekleyiş iptalle bozulduysa `1` döner ve bayrağı temizler (çağıran `CancelledError` fırlatır).
pub export fn nox_task_take_cancel_woken(rt: ?*anyopaque) i32 {
    _ = rt;
    const f = currentFiber() orelse return 0;
    const park = f.park orelse return 0;
    return if (park.woken.swap(false, .acq_rel)) 1 else 0;
}

/// `nox_async_await`in iptal-uyandırılabilir sürümü (yalnızca `await task` ifadesi kullanır): bekleyen görev iptal edilirse 0 döner ve `nox_task_take_cancel_woken` `1` verir.
pub export fn nox_async_await_cancellable(rt: ?*anyopaque, task: ?*anyopaque) i64 {
    const t: *TaskI64 = @ptrCast(@alignCast(task.?));
    const result = t.awaitCancellable();
    if (cancelWokenPeek()) return 0; // hedefin sonucu/istisnası tüketilmez
    if (t.exc_obj) |exc| {
        t.exc_obj = null;
        nox_raise(rt, exc, t.exc_line);
    }
    return result;
}

/// Görevin giriş fiber'ının iptal bayrağını `flag`a yönlendirir (`nox.thread.start`: çocuk iş parçacığının giriş görevi, `ThreadHandle.cancel()`in yazdığı bayrağı okur;
/// `nox.tasks.checkpoint()` bunu görür). Yalnızca spawn'dan hemen sonra, görev henüz çalışmadan çağrılır.
pub fn nox_task_set_cancel_flag(task: ?*anyopaque, flag: *std.atomic.Value(bool)) void {
    const t: *TaskI64 = @ptrCast(@alignCast(task orelse return));
    t.fiber.cancel_flag = flag;
}

/// `t.is_done()`: görev bitti mi (başarıyla ya da istisnayla)? Bloke etmez, tüketmez: sonucu/istisnayı `await` yine alır.
pub export fn nox_task_is_done(task: ?*anyopaque) i32 {
    const t: *TaskI64 = @ptrCast(@alignCast(task orelse return 0));
    return if (t.state.load(.acquire) == TaskI64.COMPLETED) 1 else 0;
}

/// ŞU AN çalışan fiber'ın (`bridge.currentFiber()`) KENDİ Task'ı iptal
/// istendi Mİ — `genAwaitExpr`nin, KENDİ `await`ini gerçekleştirmeden
/// ÖNCE çağırdığı kontrol. Fiber YOKSA (main/senkron kod) VEYA `cancel_flag`
/// atanmamışsa `0` döner — iptal EDİLEMEZ bir bağlamda SESSİZCE devam eder.
pub export fn nox_task_check_cancelled(rt: ?*anyopaque) i32 {
    _ = rt;
    const f = currentFiber() orelse return 0;
    const flag = f.cancel_flag orelse return 0;
    return if (flag.load(.acquire)) 1 else 0;
}

pub export fn nox_async_destroy_task(rt: ?*anyopaque, task: ?*anyopaque) void {
    // `nox_tasklocal_destroy`/`nox_threadchannel_destroy`/`nox_thread_destroy`
    // İLE AYNI `orelse return` null-koruması — codegen'in `.var_decl` dalı
    // (bkz. `stmt.zig`) ARTIK bir slotun İLK yazımında (henüz `null` İKEN)
    // BİLE "üzerine yazmadan ÖNCE eskiyi yok et" çağrısı yapıyor.
    const t: *TaskI64 = @ptrCast(@alignCast(task orelse return));
    // v1.29.12: REFCOUNT ÖNCE — `t.refcount`un belge notuna bkz. `1`den
    // FAZLA sahip VARSA (`spawn`e de geçilmiş bir Task) SADECE azalt,
    // AŞAĞIDAKİ (v1.29.11'in AYNEN KORUNAN) `state`-protokolü SADECE SON
    // sahip (`fetchSub`ın döndürdüğü ESKİ değer `1` İKEN, yani BU çağrı
    // sayacı SIFIRA indirdiğinde) çalışır.
    if (t.refcount.fetchSub(1, .acq_rel) != 1) return;
    if (t.state.cmpxchgStrong(TaskI64.PENDING, TaskI64.DETACHED, .acq_rel, .acquire) == null) {
        // CAS BAŞARILI: HİÇBİR GERÇEK waiter HENÜZ KAYITLI DEĞİLDİ —
        // `entryTrampoline` görevi tamamladığında `self`i serbest bırakacak.
        return;
    }
    if (t.state.load(.acquire) == TaskI64.COMPLETED) {
        allocatorFromRt(rt).destroy(t);
        return;
    }
    // ELSE: GERÇEK bir waiter ZATEN KAYITLI (`await_()` başka bir fiber
    // tarafından ÇAĞRILMIŞ) — `entryTrampoline`nin normal uyandırma yolunu
    // (state'e/`t`e HİÇ DOKUNMADAN) BOZMAMAK İçİn BURADA BİLİNÇLİ olarak
    // HİÇBİR ŞEY YAPILMAZ. Bu, `Task[T]`nin TAM ARC-yönetimli OLMAMASININ
    // (ayrı, DAHA BÜYÜK bir görev — kapsamı DIŞINDA) DOĞRUDAN bir sonucu
    // olan, GERÇEKTEN belirsiz bir sahiplik çakışması (sahip `destroy()`
    // çağırırken BAŞKA bir fiber ZATEN await ediyor) — BURADA waiter'ı
    // ASLA sallandırma/bozma tercih edilir; bunun yerine bu NADİR/zaten-
    // sorunlu kullanım deseninde `t`nin serbest bırakılması ATLANIR (dar
    // bir sızıntı, askıya-düşmeden/UAF'den KESİNLİKLE daha İYİ bir tercih).
}

/// Zamanlayıcıyı hazır kuyruk boşalana kadar çalıştırır — codegen, `main`in
/// SONUNDA (yalnızca async kullanan modüllerde) bir kez çağırır. `0`: normal
/// tamamlandı. `1`: `error.Deadlock` (bkz. `nox_async_deadlock_abort`).
pub export fn nox_async_run_to_completion(rt: ?*anyopaque) i32 {
    _ = rt;
    GSchedulerSlot.value.?.run() catch |e| switch (e) {
        error.Deadlock => return 1,
    };
    return 0;
}

/// v2.9.19 (FD3.3): `nox.tasks.poll_ready_until(max_tasks, budget_us)`: hazır görevlerden en çok `max_tasks` tanesini ya da `budget_us`
/// mikrosaniye dolana kadar çalıştırır (`budget_us <= 0`: süre sınırı yok), çalıştırılan sayıyı döner, hiç beklemez. Zamanlayıcı yoksa
/// (programda async/spawn yok) 0. Görev içinden (async programda `main` dahil) çağrılınca çağıran görev sırayı bırakır.
pub export fn nox_sched_poll_ready(rt: ?*anyopaque, max_tasks: i64, budget_us: i64) i64 {
    _ = rt;
    const s = if (GSchedulerSlot.value) |*v| v else return 0;
    if (max_tasks <= 0) return 0;
    const budget_ns: u64 = if (budget_us > 0) @as(u64, @intCast(budget_us)) *% std.time.ns_per_us else 0;
    // Async programda `main` gövdesi de bir görevdir: çağıran fiber sırayı bırakır (yoklama penceresi); fiber dışı çağrı doğrudan çalıştırır.
    if (s.current != null) return @intCast(s.pollReadyFromFiber(@intCast(max_tasks), budget_ns));
    return @intCast(s.pollReady(@intCast(max_tasks), budget_ns));
}

/// v2.9.19 (FD3.3): `nox.tasks.set_waker(fn, ctx)`: başka bir iş parçacığı bu zamanlayıcıya bir görev hazır ettiğinde C imzalı
/// `void fn(void* ctx)` çağrılır (herhangi bir iş parçacığından). `fn == null` kaydı kaldırır. Zamanlayıcı yoksa 0, kaydedildiyse 1.
pub export fn nox_sched_set_waker(rt: ?*anyopaque, wake: ?*anyopaque, ctx: ?*anyopaque) i32 {
    _ = rt;
    const s = if (GSchedulerSlot.value) |*v| v else return 0;
    s.setWaker(@ptrCast(@alignCast(wake)), ctx);
    return 1;
}

/// `nox_async_run_to_completion` `.deadlock` döndürdüğünde çağrılır —
/// `nox_unhandled_exception` (bkz. `runtime/errors/handle.zig`) ile AYNI
/// desen: net bir mesaj basıp sıfırdan farklı bir kodla sonlandırır (Nox'un
/// TAM istisna mekanizmasına entegrasyon bu fazın kapsamı DIŞI, bkz. spec).
pub export fn nox_async_deadlock_abort(rt: ?*anyopaque) noreturn {
    diag_sink.report(rt, "nox: deadlock detected — all tasks are blocked, none can make progress\n", .{});
    // Faz F.0.7 (bkz. plan dosyası "Kritik düzeltme #3"in çözümü):
    // `std.process.exit` freestanding'de HİÇ TANIMLI DEĞİL (syscall
    // KAVRAMI YOK) — `handle.zig`nin `HaltProvider`ıyla AYNI ilke,
    // BURADA sadece yerel `is_freestanding` bayrağıyla (döngüsel
    // bağımlılık kurmadan) uygulanır.
    if (comptime wasm_host.is_freestanding_wasm) wasm_host.exit(1);
    if (comptime is_freestanding) {
        while (true) {}
    }
    std.process.exit(1);
}

export fn nox_channel_new(rt: ?*anyopaque, capacity: i64) ?*anyopaque {
    const ch = allocatorFromRt(rt).create(ChannelI64) catch @panic("OOM: channel");
    ch.* = ChannelI64.init(&GSchedulerSlot.value.?, @intCast(capacity));
    return ch;
}

/// **v1.29.12** — `nox_task_retain`İLE AYNI ilke/gerekçe (bkz. onun belge
/// notu), `Channel[T]` İçİn.
export fn nox_channel_retain(ch: ?*anyopaque) void {
    const c: *ChannelI64 = @ptrCast(@alignCast(ch orelse return));
    _ = c.refcount.fetchAdd(1, .acq_rel);
}

/// Bir `Channel`i (iç tampon/bekleyen kuyrukları + kendisi) serbest bırakır —
/// codegen, `Channel[T]` tipli bir yerel değişkenin kapsam sonunda çağırır
/// (bkz. `HeapKind.channel`, `releaseAllLocalsExcept`).
///
/// **v1.29.12 — GERÇEK, canlı bir SIGSEGV reprodüksiyonuyla bulunan bir
/// hata İçİn düzeltildi**: ESKİDEN bu fonksiyon KOŞULSUZ serbest
/// bırakıyordu — `Channel[T]` bir sahipten `spawn` İLE BAŞKA bir fiber'a
/// GEÇİLİP sahip HENÜZ çocuk fiber ÇALIŞMADAN dönerse, çocuk DAHA SONRA
/// `.recv()`/`.send()` çağırdığında `self.mutex.lock()` SERBEST
/// BIRAKILMIŞ belleğe erişip GERÇEK bir SIGSEGV verirdi (`Channel(i64).
/// recv` → `SpinLock.lock` → `EXC_BAD_ACCESS`, `lldb` İLE DOĞRULANDI).
/// Şimdi `Channel.refcount`un belge notundaki (`channel.zig`) İLKEYLE:
/// SADECE SON sahip (`fetchSub`ın döndürdüğü ESKİ değer `1` İKEN) GERÇEKTEN
/// serbest bırakır.
export fn nox_channel_destroy(rt: ?*anyopaque, ch: ?*anyopaque) void {
    // `nox_tasklocal_destroy`/`nox_threadchannel_destroy`/`nox_thread_destroy`
    // İLE AYNI `orelse return` null-koruması — codegen'in `.var_decl` dalı
    // (bkz. `stmt.zig`) ARTIK bir slotun İLK yazımında (henüz `null` İKEN)
    // BİLE "üzerine yazmadan ÖNCE eskiyi yok et" çağrısı yapıyor.
    const c: *ChannelI64 = @ptrCast(@alignCast(ch orelse return));
    if (c.refcount.fetchSub(1, .acq_rel) != 1) return;
    c.deinit();
    allocatorFromRt(rt).destroy(c);
}

export fn nox_channel_send(rt: ?*anyopaque, ch: ?*anyopaque, value: i64) void {
    _ = rt;
    const c: *ChannelI64 = @ptrCast(@alignCast(ch.?));
    c.send(value);
}

/// `ch.wait(ms)` için yoklama: bir `recv` şu an BEKLEMEDEN dönebilir mi (tamponda değer ya da bekleyen gönderici var mı)? Tüketmez.
pub export fn nox_channel_ready(ch: ?*anyopaque) i32 {
    const c: *ChannelI64 = @ptrCast(@alignCast(ch orelse return 0));
    c.mutex.lock();
    defer c.mutex.unlock();
    return if (c.buffer.len > 0 or c.send_waiters.len > 0) 1 else 0;
}

export fn nox_channel_recv(rt: ?*anyopaque, ch: ?*anyopaque) i64 {
    _ = rt;
    const c: *ChannelI64 = @ptrCast(@alignCast(ch.?));
    return c.recv();
}

/// `nox_channel_recv`in iptal-uyandırılabilir sürümü (yalnızca `await ch.recv()` ifadesi kullanır): alıcı görev iptal edilirse 0 döner ve `nox_task_take_cancel_woken` `1` verir.
export fn nox_channel_recv_cancellable(rt: ?*anyopaque, ch: ?*anyopaque) i64 {
    _ = rt;
    const c: *ChannelI64 = @ptrCast(@alignCast(ch.?));
    return c.recvCancellable();
}

test "nox_async_spawn + nox_async_await, i64 payload uçtan uca" {
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    nox_async_init(rt);

    const Fn = struct {
        fn double(arg: *anyopaque) callconv(.c) i64 {
            const x: *i64 = @ptrCast(@alignCast(arg));
            return x.* * 2;
        }
    };
    var input: i64 = 21;
    const task = nox_async_spawn(rt, Fn.double, &input).?;
    try std.testing.expectEqual(@as(i32, 0), nox_async_run_to_completion(rt));
    try std.testing.expectEqual(@as(i64, 42), nox_async_await(rt, task));

    const t: *TaskI64 = @ptrCast(@alignCast(task));
    allocatorFromRt(rt).destroy(t);
    GSchedulerSlot.value.?.deinit();
    GSchedulerSlot.value = null;
}

test "v2.2.63: Task.cancel() askıdaki kanal alımını bozar ve nox_task_take_cancel_woken 1 verir; teslim edilmiş değer iptalden etkilenmez" {
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    nox_async_init(rt);

    const Ctx = struct {
        var chan: ?*anyopaque = null;
        var target: ?*anyopaque = null;
        var woken: i32 = -1;
        var got: i64 = -1;
        fn waiter(arg: *anyopaque) callconv(.c) i64 {
            _ = arg;
            got = nox_channel_recv_cancellable(null, chan);
            woken = nox_task_take_cancel_woken(null);
            return got;
        }
        fn canceller(arg: *anyopaque) callconv(.c) i64 {
            _ = arg;
            nox_task_cancel(target);
            return 0;
        }
        fn sender(arg: *anyopaque) callconv(.c) i64 {
            _ = arg;
            nox_channel_send(null, chan, 9);
            nox_task_cancel(target); // değer teslim edildikten sonra iptal: alım normal tamamlanır
            return 0;
        }
    };
    var dummy: i64 = 0;

    // 1) boş kanalda askıdaki alıcı iptal edilir
    Ctx.chan = nox_channel_new(rt, 0).?;
    Ctx.target = nox_async_spawn(rt, Ctx.waiter, &dummy).?;
    const c1 = nox_async_spawn(rt, Ctx.canceller, &dummy).?;
    try std.testing.expectEqual(@as(i32, 0), nox_async_run_to_completion(rt)); // deadlock yok
    try std.testing.expectEqual(@as(i32, 1), Ctx.woken);
    try std.testing.expectEqual(@as(i64, 0), Ctx.got);
    allocatorFromRt(rt).destroy(@as(*TaskI64, @ptrCast(@alignCast(Ctx.target.?))));
    allocatorFromRt(rt).destroy(@as(*TaskI64, @ptrCast(@alignCast(c1))));

    // 2) önce teslim, sonra iptal: değer korunur, bekleyiş bozulmaz
    Ctx.woken = -1;
    Ctx.got = -1;
    Ctx.target = nox_async_spawn(rt, Ctx.waiter, &dummy).?;
    const s2 = nox_async_spawn(rt, Ctx.sender, &dummy).?;
    try std.testing.expectEqual(@as(i32, 0), nox_async_run_to_completion(rt));
    try std.testing.expectEqual(@as(i32, 0), Ctx.woken);
    try std.testing.expectEqual(@as(i64, 9), Ctx.got);
    allocatorFromRt(rt).destroy(@as(*TaskI64, @ptrCast(@alignCast(Ctx.target.?))));
    allocatorFromRt(rt).destroy(@as(*TaskI64, @ptrCast(@alignCast(s2))));

    const c: *ChannelI64 = @ptrCast(@alignCast(Ctx.chan.?));
    c.deinit();
    allocatorFromRt(rt).destroy(c);
    GSchedulerSlot.value.?.deinit();
    GSchedulerSlot.value = null;
}

test "nox_channel_new/send/recv, i64 payload uçtan uca" {
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    nox_async_init(rt);

    const ch = nox_channel_new(rt, 1).?;
    nox_channel_send(rt, ch, 7);
    try std.testing.expectEqual(@as(i64, 7), nox_channel_recv(rt, ch));

    const c: *ChannelI64 = @ptrCast(@alignCast(ch));
    c.deinit();
    allocatorFromRt(rt).destroy(c);
    GSchedulerSlot.value.?.deinit();
    GSchedulerSlot.value = null;
}

// Faz BB.1: `g_scheduler`nin `threadlocal`a çevrilmesinin GERÇEKTEN iki
// bağımsız OS iş parçacığının KENDİ bağımsız zamanlayıcısını GÜVENLE
// çalıştırabildiğini kanıtlar — `asap.zig`nin `arcOwnerThreadOk` testinin
// AYNI deseni (GERÇEK `std.Thread.spawn`, simüle EDİLMEMİŞ). Her iş
// parçacığı KENDİ `RuntimeState`ini/`Scheduler`ini kurup FARKLI bir görev
// çalıştırır — sonuçların birbirini ETKİLEMEDİĞİ (çapraz-iş-parçacığı
// veri yarışı OLMADIĞI) doğrulanır.
test "g_scheduler threadlocal: iki gerçek OS iş parçacığı bağımsız çalışır" {
    const Worker = struct {
        fn run(multiplier: i64, out: *i64) void {
            const rt = asap.nox_runtime_init() orelse @panic("init failed");
            defer asap.nox_runtime_deinit(rt);
            nox_async_init(rt);
            defer nox_async_deinit(rt);

            const Fn = struct {
                fn mul(arg: *anyopaque) callconv(.c) i64 {
                    const m: *i64 = @ptrCast(@alignCast(arg));
                    return 10 * m.*;
                }
            };
            var m_copy: i64 = multiplier;
            const task = nox_async_spawn(rt, Fn.mul, &m_copy).?;
            _ = nox_async_run_to_completion(rt);
            out.* = nox_async_await(rt, task);
            const t: *TaskI64 = @ptrCast(@alignCast(task));
            allocatorFromRt(rt).destroy(t);
        }
    };

    var result_a: i64 = 0;
    var result_b: i64 = 0;
    const thread_a = try std.Thread.spawn(.{}, Worker.run, .{ 2, &result_a });
    const thread_b = try std.Thread.spawn(.{}, Worker.run, .{ 3, &result_b });
    thread_a.join();
    thread_b.join();

    try std.testing.expectEqual(@as(i64, 20), result_a);
    try std.testing.expectEqual(@as(i64, 30), result_b);
}
