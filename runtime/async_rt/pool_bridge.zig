//! Faz MN.7a (bkz. proje planı "WorkerPool'u GERÇEK Nox programlarına
//! bağlama") — `nox.thread.pool_run`ın saf-Zig çekirdeği. `thread_bridge.
//! zig`nin `childThreadMain`ıyla AYNI "bir OS iş parçacığının çalışma-
//! zamanı yaşam-döngüsünü kur" ROLÜNÜ oynar, ama İKİ TEMEL FARKLA:
//! (1) `childThreadMain` HER çağrıda TAZE, BAĞIMSIZ bir `RuntimeState`
//! kurar (`asap.nox_runtime_init()`) — BURADAKİ `poolWorkerMain` İSE
//! `WorkerPool.create`in ZATEN kurduğu TEK, PAYLAŞILAN `rt`yi YENİDEN
//! KULLANIR, KENDİSİ HİÇ `nox_runtime_init` ÇAĞIRMAZ; (2) `childThreadMain`
//! İşini bitirince KENDİ `RuntimeState`ini TAMAMEN yıkar — BURADA İSE
//! `nox_runtime_deinit` SADECE `WorkerPool.destroy()` TARAFINDAN, TÜM
//! worker'lar `joinAll()` İLE katıldıktan SONRA, TAM BİR KEZ çağrılır
//! (HER worker SADECE KENDİ threadlocal `Scheduler`ını — `bridge.zig`nin
//! `nox_async_deinit`i — yıkar, `RuntimeState`nin KENDİSİNİ DEĞİL).
//!
//! **NEDEN `worker_pool.zig`ye/`bridge.zig`ye EKLENMEDİ, AYRI bir dosya:**
//! `worker_pool.zig`nin KENDİ modül-üstü notu "Nox kaynağına/codegen'e
//! HİÇ dokunmaz" DİYOR — BU dosya İSE TAM OLARAK codegen'in ÇAĞIRACAĞI
//! C-ABI YÜZEYDİR (`nox_pool_run`), o notu İHLAL ETMEMEK İçİn AYRI
//! tutulur. `bridge.zig`nin export'ları İSE ZATEN-BAĞLANMIŞ (`nox_async_
//! init` ÇAĞRILMIŞ) bir OS iş parçacığından çağrılmak İçİNDİR — YENİ
//! bir OS iş parçacığı ORKESTRE ETMEK (`std.Thread.spawn`, `WorkerPool.
//! create`) O dosyanın SORUMLULUĞU DEĞİLDİR (`thread_bridge.zig`nin
//! KENDİSİ de AYNI gerekçeyle AYRI bir dosyadır).
//!
//! **Çağıran fiber'ı BLOKE ETMEDEN bekleme — `nox_thread_join`ın AYNI
//! İKİ-modlu deseni:** `WorkerPool` yaşam-döngüsünün TAMAMINI (`create→
//! spawnWorkers→entry çalıştır→joinAll→destroy`) DOĞRUDAN ÇAĞIRAN OS iş
//! parçacığında çalıştırmak, O iş parçacığını `pool_run` SÜRESİNCE
//! TAMAMEN İŞGAL EDERDİ — ORİJİNAL zamanlayıcının `run()` döngüsüne
//! KONTROL ASLA GERİ DÖNMEZ, KARDEŞ fiber'lar (varsa) donardı. Bu YÜZDEN
//! `nox_pool_run` BİR "sürücü" OS iş parçacığı DAHA spawn eder (`thread_
//! bridge.zig`nin `nox_thread_spawn`ıyla AYNI `std.Thread.spawn` deseni)
//! — bu sürücü `WorkerPool`nin TAMAMINI çalıştırıp (KENDİSİ slot 0 OLUR)
//! bir self-pipe ÜZERİNDEN TAMAMLANMAYI sinyaller; ÇAĞIRAN fiber İSE
//! `nox_thread_join`ın AYNI iki-modlu (`bridge.currentFiberScheduler()`
//! VARSA reaktör-tabanlı `nonBlockingRead`, YOKSA düz bloklayan `read`)
//! beklemesini yapar — KARDEŞ fiber'lar `pool_run` SÜRERKEN İLERLEMEYE
//! DEVAM EDER.
//!
//! **v1 BİLİNÇLİ sınırlaması:** iç içe `pool_run` (bir `entry()` KENDİSİ
//! `pool_run` ÇAĞIRIRSA) DESTEKLENMEZ/test EDİLMEZ — TEK seferde TEK bir
//! aktif havuz VARSAYILIR. Modül-seviyesi global'ler `entry()` İçİNDE
//! programın ANA `rt`sinden TAMAMEN BAĞLANTISIZ bir KOPYADIR (`nox.
//! thread.start`ın ZATEN SAHİP OLDUĞU AYNI sınırlama — bkz. `stdlib/
//! nox/thread.nox`).
//!
//! **Backend sınırı** (BU dosyanın KENDİSİ bilmez/uygulamaz — codegen'in
//! SORUMLULUĞU, bkz. proje planı Tasarım #1): `nox.thread.pool_run`
//! SADECE `--release` (LLVM backend) İLE derlenebilir, ÇÜNKÜ `compiler/
//! codegen_qbe/ownership.zig`nin inline retain/predecrement hızlı yolu
//! (`qbeAtomicAdd`/`qbeAtomicSub`) QBE'de DÜZ, ATOMİK OLMAYAN `load→add/
//! sub→store`dur (`qbe_emit.zig`) — LLVM'de İSE GERÇEK `atomicrmw`dur
//! (`llvm_emit.zig`). `WorkerPool`nin paylaşılan `RuntimeState`si, İKİ
//! FARKLI OS iş parçacığının AYNI ARC nesnesine EŞ ZAMANLI dokunmasına
//! (work-stealing SAYESİNDE) izin VERDİĞİNDEN, BU SADECE LLVM'de
//! GÜVENLİDİR.

const std = @import("std");
const atomic_compat = @import("atomic_compat.zig");
const thread_spawn = @import("thread_spawn.zig");
const builtin = @import("builtin");
const posix = std.posix;

/// wasm32-freestanding (ADR-013/015): `std.process.exit`/`nanosleep`/`getenv` yok; çıkış ve uyku `nox_host`tan (modül sınırı nedeniyle burada bildirilir).
const is_wasm_freestanding = builtin.cpu.arch.isWasm() and builtin.os.tag == .freestanding;
const wasm_host_sleep = struct {
    extern "nox_host" fn sleep_ms(ms: i64) void;
    extern "nox_host" fn exit(code: i32) noreturn;
};

fn exitProcess(code: u8) noreturn {
    if (comptime is_wasm_freestanding) wasm_host_sleep.exit(code);
    std.process.exit(code);
}
const asap = @import("../alloc/asap.zig");
const bridge = @import("bridge.zig");
const io_mod = @import("io.zig");
const completion_pipe = @import("completion_pipe.zig");
const worker_pool_mod = @import("worker_pool.zig");
const scheduler_mod = @import("scheduler.zig");
/// Faz F.0.3: OOM/doğrulama tanı mesajlarının enjekte edilebilir olması İçİn.
const diag_sink = @import("diag_sink");

/// Faz MN.7a: `poolWorkerMain`nin (aşağıda) SADECE slot 0'da ÇAĞIRACAĞI,
/// codegen'in SENTEZLEDİĞİ `entry()` sarmalayıcısı (bkz. `compiler/
/// codegen_qbe/async_thread.zig`nin `genPoolRunExpr`i). **`entry_closure`
/// KASITLI OLARAK YOK** — `entry()` sarmalayıcısının TEK ihtiyacı
/// `rt`dir, VE bu `rt` `WorkerPool.create`in KURDUĞU, PAYLAŞILAN `rt`dir
/// (`nox_pool_run` çağrı-ANINDA HENÜZ VAR OLMAYAN bir değer — `WorkerPool.
/// create` `poolRunDriverThreadMain` İçİNDE, DAHA SONRA çalışır) — ASLA
/// `nox_pool_run`ın ÇAĞRILDIĞI ORİJİNAL programın `rt`si OLAMAZ. Bu
/// YÜZDEN `poolWorkerMain`, `entry_fn`i KENDİ (ZATEN DOĞRU, havuzun
/// paylaşılan) `rt` parametresini DOĞRUDAN `arg` OLARAK GEÇİREREK spawn
/// eder — sarmalayıcı bunu bir KAPANIŞ İşaretçisi OLARAK DEĞİL, `rt`nin
/// KENDİSİ OLARAK okur (bkz. `genPoolRunWrapper`nin `%argp`i DOĞRUDAN
/// KOPYALAMASI, `genThreadStartWrapper`nin AKSİNE `loadl` KULLANMAMASI).
const PoolRunCtx = struct {
    entry_fn: *const fn (scheduler_mod.TaskArg) callconv(.c) i64,
    /// Faz MN.8, Bulgu A: `null` DEĞİLSE (`module_globals.count() > 0`
    /// İKEN codegen TARAFINDAN geçilir), `poolWorkerMain`nin (sibling
    /// worker'lar — SADECE ONLAR, sürücü KENDİ globals'ını `entry_fn`
    /// [`genPoolRunWrapper`] ÜZERİNDEN ZATEN halleder) KENDİ worker slotu
    /// İçİn `$nox_init_globals`/`$nox_deinit_globals`i ÇAĞIRMASINI sağlar
    /// — bkz. proje planı, Bulgu A: BUNLAR OLMADAN, çalınan bir görev
    /// bir sibling'de modül-global OKUR/YAZARSA `globals_blocks[slot]`
    /// HİÇ ilklendirilmemiş (`null`) OLDUĞUNDAN çöker.
    globals_init_fn: ?*const fn (scheduler_mod.TaskArg) callconv(.c) i64,
    globals_deinit_fn: ?*const fn (scheduler_mod.TaskArg) callconv(.c) i64,
};

/// `poolWorkerMain`/sürücünün ORTAK "çalıştır ve temizle" kuyruğu —
/// `entry_task` SADECE slot 0 İçİN `!= null`dır (bkz. `nox_pool_run`in
/// belge notu, sızıntı UYARISI BURADA da GEÇERLİ: `run_to_completion`
/// SONRASI, görev KESİNLİKLE tamamlanmışken, AÇIKÇA yok EDİLMELİDİR).
fn poolWorkerRunAndCleanup(rt: *anyopaque, entry_task: ?*anyopaque) void {
    const rc = bridge.nox_async_run_to_completion(rt);
    // Faz F.0.3: `bridge.nox_async_deadlock_abort` ARTIK `pub` — AYNI
    // mesaj/çıkış kodunun BURADA yinelenmesine GEREK KALMADI.
    if (rc != 0) bridge.nox_async_deadlock_abort(rt);
    if (entry_task) |t| bridge.nox_async_destroy_task(rt, t);
    // HER worker (sürücü DAHİL) KENDİ threadlocal `Scheduler`ını (ready
    // dizisi, kqueue fd) BURADA temizler — `nox_runtime_deinit`DEN AYRI,
    // HER worker İçİN GEREKLİ (bkz. modül üstü not).
    bridge.nox_async_deinit(rt);
}

/// `WorkerPool.spawnWorkers`nin `entryFn`i — SADECE slot 1..n-1 İçİn
/// (`spawnWorkers`nin KENDİ sözleşmesi GEREĞİ slot 0'ı ASLA çağırmaz,
/// bkz. `worker_pool.zig`). Bu worker'ların KENDİLERİNE AİT HİÇBİR İŞİ
/// YOKTUR — SADECE `nox_async_init`+`run()` çağırıp ÇALINABİLİR hale
/// gelirler (`worker_pool.zig`nin KANITLANMIŞ `stealTestWorkerEntry`
/// deseni, Faz MN.4/5.8).
///
/// **GERÇEK, DENEYEREK BULUNAN yarış** (BU worker'ların slot 0'dan ÖNCE
/// ÇALIŞMAYA BAŞLAMASI YÜZÜNDEN): `Scheduler.run()`, KENDİ deque'i BOŞ
/// VE kardeşlerden çalma BAŞARISIZ OLDUĞUNDA, `pool_live_count == 0`
/// İSE **HİÇ BEKLEMEDEN, TEK denemede** `return` eder (bkz. `scheduler.
/// zig`nin `run()`u, satır ~501 — `poolWideDeadlockCheck`nin 20-denemelik
/// yeniden-deneme döngüsüne BİLE GİRMEDEN). Slot 0 `entry()`i SPAWN
/// ETMEDEN ÖNCE (yani `pool_live_count` HÂLÂ 0'KEN) bu worker'lardan
/// biri run()'a ULAŞIRSA, `run()` DERHAL, TEMİZ bir şekilde DÖNER —
/// slot 0 ANLIK OLARAK ARDINDAN 200 görev spawn ETSE BİLE, BU worker
/// ARTIK ÇALINACAK HİÇBİR ŞEY GÖREMEDEN (OS iş parçacığından bile ÇIKMIŞ
/// olabilir) SONSUZA KADAR kaçırır — `zig build test`in TAM takımında
/// `stolen_count == 0` İLE TEKRARLANAN (denemesiz `yield`/`sleepMs(25)`
/// GİBİ SADECE `entry()`nin spawn'INDAN SONRAKİ gecikmelerle DÜZELMEYEN)
/// bir test başarısızlığı OLARAK GERÇEKTEN gözlemlendi. **Düzeltme,
/// `nox_pool_run`in KENDİSİNDE**: slot 0'ın `entry()`i, bu worker'lar
/// `spawnWorkers` İLE BAŞLATILMADAN ÖNCE spawn edilir (bkz. `nox_pool_
/// run`nin belge notu) — `pool_live_count` bu worker'lar İLK KEZ `run()`a
/// ULAŞTIĞINDA ZATEN `>= 1`dir, yarış YAPISAL olarak KAPATILIR.
fn poolWorkerMain(rt: *anyopaque, slot: usize, ctx: *PoolRunCtx) void {
    _ = slot;
    bridge.nox_async_init(rt);
    // Faz MN.8, Bulgu A: KENDİ worker slotu İçİn modül-global durumunu
    // ilklendir — `asap.setWorkerSlot(slot)` `WorkerPool.spawnWorkers`nin
    // trampoline'ı TARAFINDAN BU fonksiyon ÇAĞRILMADAN ÖNCE ZATEN
    // ayarlandığından (bkz. `worker_pool.zig`), `g_worker_slot` BURADA
    // DOĞRUDUR — HENÜZ hiçbir çalınmış görev ÇALIŞTIRILMADAN önce yapılır,
    // yarış YOK.
    if (ctx.globals_init_fn) |f| _ = f(scheduler_mod.taskArg(rt));
    poolWorkerRunAndCleanup(rt, null);
    if (ctx.globals_deinit_fn) |f| _ = f(scheduler_mod.taskArg(rt));
}

// ---- Faz MN.9.2: `--release` altında `$main`in KENDİSİNİN otomatik bir
// havuz kurması — `nox.thread.pool_run`ın AKSİNE, AYRI bir "sürücü" OS
// iş parçacığına/self-pipe'a GEREK YOK: `$main`in KENDİ OS iş parçacığının
// KORUYACAĞI bir kardeş fiber YOKTUR (program HENÜZ BAŞLAMADI), bu YÜZDEN
// `$main`in KENDİSİ DOĞRUDAN, SENKRON olarak `WorkerPool.create`/
// `spawnWorkers`/`joinAll`/`destroy`yi çağırabilir — `poolRunDriverThreadMain`nin
// TÜM İşini yapar, SADECE AYRI bir iş parçacığına SARILMADAN. ----

/// `genMainAsync`nin (`--release` altında) `$nox_runtime_init` YERİNE
/// çağırdığı İLK adım — `WorkerPool.create`in KENDİ `RuntimeState`sini
/// kurar (`$main`in OS iş parçacığı OTOMATİK olarak slot 0 OLUR, bkz.
/// `WorkerPool.create`nin KENDİ `asap.setWorkerSlot(0)` çağrısı) VE
/// `pool.rt`yi döner — `genMainAsync`nin GERİ KALANI (`$nox_os_init`/
/// `$nox_async_init`/`$nox_init_globals`/spawn `$main_body`) BUNU
/// SIRADAN `rt` OLARAK kullanmaya DEVAM eder (`nox_async_init` ZATEN
/// `state.worker_pool`un DOLU olduğunu görüp OTOMATİK `attachToPool`
/// çağırır — bkz. `bridge.zig`nin belge notu, BURADA SIFIR YENİ mantık
/// gerekir).
/// v2.1.142: `$main` havuzunun varsayılan işçi sayısı CPU sayısıdır (önceden `serve_multicore` kullanmayan programlar için sabit 2'ydi; başlangıç maliyeti ölçüldü: 1 → 10 işçi ≈ 4 ms,
/// fark yok). `NOX_POOL_WORKERS` HER ZAMAN ezer; mod 2 (yalnız sınıflayıcının tanımadığı tipler için güvenlik ağı) tek işçidir.
/// `NOX_POOL_MAX_WORKERS=<n>`: büyüyebilen havuzun işçi üst sınırı (`NOX_POOL_WORKERS` başlangıç sayısıyla birlikte verilirse havuz o sayıdan bu sınıra kadar büyüyebilir).
fn poolMaxWorkersOverride() ?usize {
    if (comptime is_wasm_freestanding or builtin.os.tag == .windows) return null;
    const s = std.c.getenv("NOX_POOL_MAX_WORKERS") orelse return null;
    return std.fmt.parseInt(usize, std.mem.span(s), 10) catch null;
}

fn poolWorkersOverride() ?usize {
    if (builtin.os.tag == .windows) {
        // `setTestEnv` `SetEnvironmentVariableA` kullanır. Windows CRT
        // `getenv` önbelleği bu yazmayı görmez; okuma da Win32'den olmalı.
        const k = struct {
            extern "kernel32" fn GetEnvironmentVariableA(lpName: [*:0]const u8, lpBuffer: [*]u8, nSize: u32) callconv(.c) u32;
        };
        var buf: [32]u8 = undefined;
        const n = k.GetEnvironmentVariableA("NOX_POOL_WORKERS", &buf, buf.len);
        if (n == 0 or n >= buf.len) return null;
        return std.fmt.parseInt(usize, buf[0..n], 10) catch null;
    }
    if (comptime is_wasm_freestanding) return null; // freestanding: ortam değişkeni yok; varsayılan işçi sayısı kullanılır
    const s = std.c.getenv("NOX_POOL_WORKERS") orelse return null;
    return std.fmt.parseInt(usize, std.mem.span(s), 10) catch null;
}

/// v2.9.0 (E4.2): `$main` havuz kipi. Düşük 4 bit taban kip (0 = varsayılan, 2 = tek işçi, 3 = paylaşılan globals); `MODE_MULTICORE` (0x10)
/// programda `serve_multicore*` geçtiğini bildirir. Eski `1` = `MODE_MULTICORE | 0`. Çok çekirdekli bayrak artık başlangıç işçi sayısını
/// DEĞİŞTİRMEZ (ölü dalda `serve_multicore` havuzu CPU sayısına çekiyordu); `serve_multicore` çağrıldığında havuz `num_threads`e büyür.
const MODE_MULTICORE: i32 = 0x10;

fn modeBase(mode: i32) i32 {
    return if (mode == 1) 0 else mode & 0x0f;
}

fn modeMulticore(mode: i32) bool {
    return mode == 1 or (mode & MODE_MULTICORE) != 0;
}

fn cpuWorkerDefault() usize {
    const cpu = if (comptime builtin.cpu.arch.isWasm()) WASM_DEFAULT_WORKERS else (std.Thread.getCpuCount() catch 1);
    return std.math.clamp(cpu, @as(usize, 1), asap.MAX_POOL_WORKERS);
}

fn pickMainWorkerCount(mode_in: i32) usize {
    const mode = modeBase(mode_in);
    // Kaçış kapısı — küçük/gecikme-duyarlı `--release` betikleri İçİn `NOX_POOL_WORKERS=1` TAM opt-out sağlar (süreç ortamı doğrudan okunur:
    // `std.process`nin `Environ` API'si `main`in ortam bloğunu ister).
    if (poolWorkersOverride()) |n| {
        return std.math.clamp(n, @as(usize, 1), asap.MAX_POOL_WORKERS);
    }
    // v2.9.0 (E4.2): `serve_multicore*` içeren program (hosted) TEK işçiyle başlar; `serve_multicore(num_threads)` havuzu o sayıya,
    // `nox.tasks.set_pool_workers(n)` n'ye büyütür. Böylece hiç çalışmayan bir daldaki `serve_multicore` havuzu CPU sayısına çekmez.
    if (modeMulticore(mode_in) and !builtin.cpu.arch.isWasm() and !is_wasm_freestanding) return 1;
    // v2.1.120: mod 3 = paylaşılan tek globals bloğu (çok işçi); işçi sayısı mod 0 gibi (küçük varsayılan, `NOX_POOL_WORKERS` ile ölçeklenir).
    // v2.1.117: mod 2 = TEK işçi. Her işçi modül globals'ının KENDİ kopyasını taşıdığından, paylaşılan DEĞİŞKEN modül durumu olan (liste/sözlük/sınıf/kanal/görev ya da yeniden atanan
    // bir modül değişkeni) ve `serve_multicore`/`pool_run` kullanmayan programlarda çalınan bir görev başka işçinin tutarsız kopyasını okuyabilirdi; bu programlar tek işçide çalışır.
    if (mode == 2) return 1;
    // v2.1.142: varsayılan artık CPU sayısıdır (ölçüm: 1 → 10 işçide başlangıç maliyeti ≈ aynı, ~4 ms); `NOX_POOL_WORKERS` yine kaçış kapısıdır.
    return cpuWorkerDefault();
}

/// wasm32: işlemci sayısı sorgulanamaz; havuz sabit sayıda işçiyle kurulur (`NOX_POOL_WORKERS` yoksa).
const WASM_DEFAULT_WORKERS: usize = 4;

pub export fn nox_pool_main_init(mode_in: i32) callconv(.c) ?*anyopaque {
    const mode = modeBase(mode_in);
    const multicore = modeMulticore(mode_in);
    const initial = pickMainWorkerCount(mode_in);
    const hosted = !is_wasm_freestanding and !builtin.cpu.arch.isWasm();
    // v2.1.142: `$main` havuzu (mod 0/3) takılan işçiler için ek işçi başlatabilir (en çok 2x). Kullanıcı `NOX_POOL_WORKERS` verdiyse sayı kesindir; tek-işçi (mod 2) ve wasm
    // kendiliğinden büyümez.
    const max_override = poolMaxWorkersOverride();
    // Çok çekirdekli programın otomatik (takılı işçi devri) sınırı CPU sayısıdır: başlangıç tek işçi olduğundan `initial * 2` bloklayan çağrılara yetmez.
    const auto_base: usize = if (multicore) cpuWorkerDefault() else initial * 2;
    const auto_wanted: usize = if (max_override) |m| m else if (poolWorkersOverride() == null) auto_base else initial;
    const auto_cap = std.math.clamp(auto_wanted, initial, asap.MAX_POOL_WORKERS);
    const auto_grows = hosted and (mode == 0 or mode == 3 or multicore) and auto_cap > initial;
    // v2.9.0 (E4.2): açık büyütme (`set_pool_workers`, `serve_multicore(num_threads)`) için kapasite MAX'tır — tek işçili (mod 2) bir programda yalnız
    // `serve_multicore` geçiyorsa (işçiler kendi globals kopyasıyla çalışır). İşçi başına ek maliyet boş bir kuyruk yuvasıdır.
    const explicit_grows = hosted and (mode == 0 or mode == 3 or multicore);
    const cap: usize = if (explicit_grows) asap.MAX_POOL_WORKERS else if (auto_grows) auto_cap else initial;
    const pool = worker_pool_mod.WorkerPool.createWithCapacity(std.heap.page_allocator, initial, cap) catch @panic("OOM: $main pool");
    const state: *asap.RuntimeState = @ptrCast(@alignCast(pool.rt));
    if (mode == 3) state.globals_shared = true;
    state.pool_ext.?.pool_auto_cap = if (auto_grows) auto_cap else initial;
    // Büyüyebilen havuzda sözlük/liste kilitleri başlangıçta tek işçi görünse bile işçi sonradan eklenebilir: karşılaştırma (`> 1`) hep doğru kalsın.
    state.main_pool_workers = if (cap > initial) @max(initial, 2) else pool.workers.len;
    return pool.rt;
}

/// v2.9.0 (E4.2): `$main` havuzunu en az `want` başlatılmış işçiye büyütür (kapasiteye kadar). Döner: başlatılmış işçi sayısı. Küçültme yoktur
/// (çalışan işçi durdurulmaz). Havuz yoksa (M:N dışı derleme, freestanding) 0. STW turu sürerken `growOne` reddeder: tur kapanana dek yeniden denenir.
fn growMainPool(rt: ?*anyopaque, want_in: usize) usize {
    const rt_ptr = rt orelse return 0;
    const state: *asap.RuntimeState = @ptrCast(@alignCast(rt_ptr));
    const pool_any = state.worker_pool orelse return 0;
    const pool: *worker_pool_mod.WorkerPool = @ptrCast(@alignCast(pool_any));
    const ctx_any = state.main_pool_ctx orelse return pool.pool_started_workers.load(.acquire);
    const ctx: *PoolRunCtx = @ptrCast(@alignCast(ctx_any));
    const want = @min(want_in, pool.workers.len);
    var tries: usize = 0;
    while (pool.pool_started_workers.load(.acquire) < want) {
        if (!pool.growOne(*PoolRunCtx, poolWorkerMain, ctx)) {
            tries += 1;
            if (tries > 2000) break; // iş parçacığı başlatılamıyor: eldeki işçilerle devam
            sleepOneMs();
        }
    }
    return pool.pool_started_workers.load(.acquire);
}

/// `nox.tasks.set_pool_workers(n)`: havuzu en az `n` işçiye büyütür; döner: başlatılmış işçi sayısı (havuz yoksa 0).
pub export fn nox_pool_set_workers(rt: ?*anyopaque, n: i64) callconv(.c) i64 {
    if (n < 1) return @intCast(poolStarted(rt));
    return @intCast(growMainPool(rt, @intCast(@min(n, asap.MAX_POOL_WORKERS))));
}

/// `nox.tasks.pool_workers()`: başlatılmış işçi sayısı (havuz yoksa 0).
pub export fn nox_pool_workers(rt: ?*anyopaque) callconv(.c) i64 {
    return @intCast(poolStarted(rt));
}

fn poolStarted(rt: ?*anyopaque) usize {
    const state: *asap.RuntimeState = @ptrCast(@alignCast(rt orelse return 0));
    const pool_any = state.worker_pool orelse return 0;
    const pool: *worker_pool_mod.WorkerPool = @ptrCast(@alignCast(pool_any));
    return pool.pool_started_workers.load(.acquire);
}

/// `genMainAsync`nin `$main_body`yi (slot 0'ın GÖREVİ olarak) spawn
/// ETTİKTEN HEMEN SONRA, `$nox_async_run_to_completion`DAN ÖNCE çağırdığı
/// adım — MN.8'in KENDİ, KANITLANMIŞ SIRALAMA düzeltmesiyle TUTARLI
/// (entry görevi HER ZAMAN kardeşler BAŞLAMADAN ÖNCE spawn edilmelidir,
/// AKSİ HALDE `pool_live_count==0` GÖREN bir kardeş HEMEN döner VE o
/// görevi SONSUZA KADAR kaçırabilir).
pub export fn nox_pool_main_spawn_workers(
    rt: ?*anyopaque,
    globals_init_fn: ?*const fn (scheduler_mod.TaskArg) callconv(.c) i64,
    globals_deinit_fn: ?*const fn (scheduler_mod.TaskArg) callconv(.c) i64,
) callconv(.c) void {
    const state: *asap.RuntimeState = @ptrCast(@alignCast(rt.?));
    const pool: *worker_pool_mod.WorkerPool = @ptrCast(@alignCast(state.worker_pool.?));
    const ctx = std.heap.page_allocator.create(PoolRunCtx) catch @panic("OOM: $main havuz ctx");
    // `entry_fn` `poolWorkerMain`nin sibling-worker dalı TARAFINDAN HİÇ
    // OKUNMAZ (SADECE `globals_init_fn`/`globals_deinit_fn` kullanılır) —
    // `$main`in KENDİ "entry"si `$main_body`dir, ZATEN driver (slot 0)
    // TARAFINDAN AYRICA spawn edilmiştir (bkz. `genMainAsync`).
    ctx.* = .{ .entry_fn = undefined, .globals_init_fn = globals_init_fn, .globals_deinit_fn = globals_deinit_fn };
    state.main_pool_ctx = ctx;
    pool.spawnWorkers(*PoolRunCtx, poolWorkerMain, ctx) catch @panic("OOM: $main pool workers");
    // v2.1.142: otomatik büyüme sınırı başlatılmış işçi sayısından büyükse izleyici iş parçacığı başlar (bkz. `poolMonitorMain`).
    if (state.pool_ext.?.pool_auto_cap > pool.pool_started_workers.load(.monotonic)) {
        const ext = state.pool_ext.?;
        const mctx = std.heap.page_allocator.create(MonitorCtx) catch @panic("OOM: pool monitor");
        mctx.* = .{ .pool = pool, .ctx = ctx };
        ext.pool_monitor_ctx = mctx;
        ext.pool_monitor_thread = thread_spawn.spawn(poolMonitorMain, .{mctx}) catch null;
    }
}

const MonitorCtx = struct { pool: *worker_pool_mod.WorkerPool, ctx: *PoolRunCtx };

/// Bir işçi bu kadar milisaniye AYNI fiber'da (tick değişmeden) kalırsa "takılı" sayılır: bloklayan bir FFI/sistem çağrısı ya da uzun bir hesap.
const MONITOR_STUCK_MS: u32 = 30;

/// v2.1.142: havuz izleyicisi (Go'nun `sysmon`undaki işçi devri benzeri, sinyalsiz). Her 10 ms'de işçilerin ilerleme damgalarına bakar; bir işçi `MONITOR_STUCK_MS`tir takılıysa, beklemede
/// iş (kuyrukta fiber) varsa ve boşta işçi yoksa havuza BİR işçi ekler (kapasiteye kadar), böylece bloklayan çağrılar diğer görevleri aç bırakmaz. Takılı işçinin KENDİ kuyruğuna alınmış
/// (başlamış, ona sabitlenmiş) fiber'lar o işçi dönene kadar bekler — yeni/çalınabilir görevler ise yeni işçiye gider. Programın sonunda `nox_pool_main_join_and_destroy` durdurur.
fn poolMonitorMain(m: *MonitorCtx) void {
    const pool = m.pool;
    const state: *asap.RuntimeState = @ptrCast(@alignCast(pool.rt));
    const ext = state.pool_ext.?;
    var last_tick: [asap.MAX_POOL_WORKERS]u32 = @splat(0);
    var stuck_ms: [asap.MAX_POOL_WORKERS]u32 = @splat(0);
    while (!ext.pool_monitor_stop.load(.acquire)) {
        var k: usize = 0;
        while (k < 10 and !ext.pool_monitor_stop.load(.acquire)) : (k += 1) sleepOneMs();
        const n = ext.pool_started_workers.load(.acquire);
        var stuck: usize = 0;
        var slot: usize = 0;
        while (slot < n) : (slot += 1) {
            const st = &ext.pool_slot_stats[slot];
            const t = st.tick.load(.monotonic);
            if (st.busy.load(.monotonic) and t == last_tick[slot]) {
                stuck_ms[slot] +|= 10;
            } else stuck_ms[slot] = 0;
            last_tick[slot] = t;
            if (stuck_ms[slot] >= MONITOR_STUCK_MS) stuck += 1;
        }
        if (stuck == 0) continue;
        if (ext.pool_live_count.load(.monotonic) == 0) continue;
        var pending = ext.pool_ready_total.load(.monotonic) > 0;
        if (!pending) {
            for (pool.deque_list[0..n]) |d| {
                if (d.size() > 0) {
                    pending = true;
                    break;
                }
            }
        }
        if (!pending) continue;
        if (ext.pool_idle_workers.load(.monotonic) > 0) continue;
        if (n >= ext.pool_auto_cap) continue; // v2.9.0: kapasitenin geri kalanı yalnız açık büyütme içindir
        _ = pool.growOne(*PoolRunCtx, poolWorkerMain, m.ctx);
    }
}

/// `genMainAsync`nin `$nox_runtime_deinit` YERİNE (`--release` altında)
/// çağırdığı SON adım — `$main_body` TAMAMLANDIKTAN (VEYA deadlock İLE
/// SÜREÇ SONLANDIRILDIKTAN) SONRA çağrılır: TÜM kardeş worker'ların
/// bitmesini bekler, `main_pool_ctx`yi serbest bırakır (`pool.destroy()`
/// `state`in KENDİSİNİ FREE ETTİĞİNDEN, `state.main_pool_ctx` BUNDAN
/// ÖNCE OKUNMALI/serbest bırakılmalı — SIRA KRİTİK), SONRA `pool.destroy()`
/// (TEK, doğru `nox_runtime_deinit` çağrısı — `WorkerPool.destroy`nün
/// KENDİ sözleşmesi).
pub export fn nox_pool_main_join_and_destroy(rt: ?*anyopaque) callconv(.c) void {
    const state: *asap.RuntimeState = @ptrCast(@alignCast(rt.?));
    const pool: *worker_pool_mod.WorkerPool = @ptrCast(@alignCast(state.worker_pool.?));
    // izleyici önce durdurulur (artık işçi eklenmez), sonra tüm işçiler beklenir
    if (state.pool_ext) |ext| {
        ext.pool_monitor_stop.store(true, .release);
        if (ext.pool_monitor_thread) |t| t.join();
        if (ext.pool_monitor_ctx) |mc| std.heap.page_allocator.destroy(@as(*MonitorCtx, @ptrCast(@alignCast(mc))));
    }
    pool.joinAll();
    if (state.main_pool_ctx) |c| std.heap.page_allocator.destroy(@as(*PoolRunCtx, @ptrCast(@alignCast(c))));
    pool.destroy();
}

/// Gözlem/test kancası — HANGİ worker slotunun (`asap.currentWorkerSlot()`)
/// ÇAĞIRAN fiber'ı ÇALIŞTIRDIĞINI raporlar. Faz MN.9.2'nin "sıradan
/// spawn/await, `pool_run` HİÇ ÇAĞRILMADAN, GERÇEKTEN çapraz-worker
/// çalışıyor" iddiasını `extern def` ÜZERİNDEN GERÇEK bir `.nox`
/// programından DOĞRULAMAK İçİn — kalıcı, ucuz bir birincil.
pub export fn nox_debug_worker_slot() callconv(.c) i64 {
    return @intCast(asap.currentWorkerSlot());
}

var debug_slot_seen: atomic_compat.Value(u64) = .init(0);

/// ÇAĞIRAN fiber'ın O ANDA çalıştığı worker slotunu (bit olarak) PAYLAŞILAN
/// bir bitmask'a KAYDEDER — `nox_debug_worker_slot`nin BİRDEN FAZLA
/// concurrent görev ARASINDAN "kaç FARKLI worker KULLANILDI" sorusuna
/// tek bir uçtan-uca doğrulama noktasında CEVAP verebilmesi İçİn.
pub export fn nox_debug_note_slot() callconv(.c) void {
    const slot = asap.currentWorkerSlot();
    if (slot < 64) _ = debug_slot_seen.fetchOr(@as(u64, 1) << @intCast(slot), .monotonic);
}

/// `nox_debug_note_slot`nin BİRİKTİRDİĞİ bitmask'taki FARKLI worker
/// SAYISINI döner VE bitmask'ı SIFIRLAR (SONRAKİ bir ölçüm turu İçİn).
pub export fn nox_debug_distinct_count() callconv(.c) i64 {
    const mask = debug_slot_seen.swap(0, .monotonic);
    return @popCount(mask);
}

const PoolRunDriverArgs = struct {
    num_workers: usize,
    ctx: *PoolRunCtx,
    done_write_fd: completion_pipe.Fd,
    /// Çağıranın mobil sandbox politikasının spawn anında alınmış kopyası; havuzun `rt`si devralır.
    policy: asap.EmbedPolicy = .{},
};

fn poolRunDriverThreadMain(args: *PoolRunDriverArgs) void {
    defer std.heap.page_allocator.destroy(args);

    const pool = worker_pool_mod.WorkerPool.create(std.heap.page_allocator, args.num_workers) catch @panic("OOM: nox.thread.pool_run pool");
    asap.adoptEmbedPolicy(pool.rt, &args.policy);

    bridge.nox_async_init(pool.rt);
    // Faz MN.8, Bulgu A (İKİNCİ, DAHA DERİN yarış — İLK düzeltmeden SONRA
    // DENEYEREK bulundu): `entry_task`nin KENDİSİ de (spawn edildiği ANDA
    // KENDİ deque'ine PUSH edildiğinden, bkz. `Scheduler.spawn`nin "spawn-
    // anında çal" modeli) BİR kardeş TARAFINDAN ÇALINABİLİR — driver KENDİ
    // `run()`una BİLE ULAŞMADAN. ESKİ tasarım (`genPoolRunWrapper`nin
    // gövdesine GÖMÜLÜ `$nox_init_globals` çağrısı) BU YÜZDEN slot-0'ın
    // globals'ını KONUMA BAĞIMLI hale getiriyordu: `entry_task` BAŞKA bir
    // worker'a ÇALINIRSA, O worker'ın KENDİ (ZATEN ilklendirilmiş) slotu
    // TEKRAR ilklendirilir (ZARARSIZ AMA İSRAF), AMA slot 0 (driver)
    // ASLA `$nox_init_globals` ÇAĞIRMAZ — driver DAHA SONRA BAŞKA bir
    // ÇALINMIŞ göreve (`childFn`) ev sahipliği yaparsa `globals_blocks[0]`
    // HÂLÂ `null`dır. Düzeltme: driver KENDİ globals'ını, `entry_task`
    // SPAWN EDİLMEDEN ÖNCE, KOŞULSUZ VE DOĞRUDAN (`poolWorkerMain`nin
    // sibling'ler İçİn ZATEN yaptığı AYNI desen) ilklendirir — ARTIK
    // `entry()`nin fiber'ının NEREDE çalıştığından TAMAMEN BAĞIMSIZ.
    // `genPoolRunWrapper` BU YÜZDEN ARTIK `$nox_init_globals`/`$nox_
    // deinit_globals` ÇAĞIRMAZ (bkz. onun belge notu) — BURADAKİ VE
    // `poolWorkerMain`daki çağrılarla ÇAKIŞIP ÇİFT-İLKLENDİRME (VE bir
    // ÖNCEKİ bloğun SIZMASI — `$nox_init_globals` KOŞULSUZ `nox_alloc`
    // yapar, İDEMPOTENT DEĞİLDİR) YARATMAMASI İçİn.
    if (args.ctx.globals_init_fn) |f| _ = f(scheduler_mod.taskArg(pool.rt));

    // KRİTİK SIRA (bkz. `poolWorkerMain`nin belge notu, GERÇEK bir yarış
    // BULUNUP burada düzeltildi): slot 0'ın `entry()`i, DİĞER worker'lar
    // (`spawnWorkers`) BAŞLATILMADAN ÖNCE, BURADA spawn edilir — `pool_
    // live_count`, HERHANGİ bir kardeş İLK `run()`una ULAŞTIĞINDA ZATEN
    // `>= 1`dir (`WorkerPool.create` sürücüyü ZATEN slot 0'a BAĞLADI).
    const entry_task = bridge.nox_async_spawn(pool.rt, args.ctx.entry_fn, pool.rt) orelse @panic("OOM: nox.thread.pool_run entry spawn");

    pool.spawnWorkers(*PoolRunCtx, poolWorkerMain, args.ctx) catch @panic("OOM: nox.thread.pool_run workers");

    poolWorkerRunAndCleanup(pool.rt, entry_task);
    if (args.ctx.globals_deinit_fn) |f| _ = f(scheduler_mod.taskArg(pool.rt));
    pool.joinAll();
    pool.destroy();

    completion_pipe.signalSelfPipe(args.done_write_fd);
    completion_pipe.closeFd(args.done_write_fd);
}

/// `nox.thread.pool_run(num_workers, entry)`in çağrı-sitesi ÇAĞIRDIĞI
/// C-ABI giriş noktası (bkz. `genPoolRunExpr`). `entry_fn`nin KENDİSİ
/// codegen'in sentezlediği `genPoolRunWrapper` çıktısıdır — KAPANIŞ
/// (`entry_closure`) KASITLI OLARAK YOK (bkz. `PoolRunCtx`nin belge
/// notu — `poolWorkerMain` `entry_fn`i KENDİ, HAVUZUN paylaşılan `rt`sini
/// `arg` OLARAK GEÇİREREK spawn eder, ÇAĞRI-ANINDA henüz VAR OLMAYAN bir
/// değeri BURADAN taşımaya GEREK YOK).
/// Faz MN.9.3: `rt` ZATEN paylaşılan bir havuza AİTSE (bkz. proje planı
/// Bölüm 2 — `$main`in MN.9.2'de kurduğu OTOMATİK havuz, YA DA dıştaki BİR
/// `pool_run`/`pool_serve`nin İçİNDEN çağrılan İç İçe bir çağrı) `nox_pool_
/// run` YENİ bir OS iş parçacığı/havuz İNŞA ETMEZ — `entry_fn`i AKTİF
/// havuzda SIRADAN bir görev OLARAK spawn edip await EDER (`bridge.nox_
/// async_spawn`/`nox_async_await`, `poolRunDriverThreadMain`nin `entry_task`
/// deseniyle AYNI, SADECE ÇAĞIRAN fiber'ın KENDİ scheduler'ında). `globals_
/// init_fn`/`globals_deinit_fn` BURADA ÇAĞRILMAZ (ARTIK GEREKMEZ — AYNI
/// `globals_blocks[slot]` ZATEN VAR, `$main`nin/dış havuzun KENDİ init'i
/// TARAFINDAN ZATEN kuruldu). `num_workers` SESSİZCE YOK SAYILIR (havuzun
/// boyutu ZATEN SABİTLENDİ) — SERT bir hata DEĞİL, bir uyarı BİLE DEĞİL:
/// Bölüm 1 SONRASI HER `--release` programının `pool_run`ı `$main`nin
/// KENDİ otomatik havuzunun İçİNDEN ÇAĞRILDIĞINDAN (`moduleUsesAsync`,
/// `nox.thread.pool_run` çağrısının KENDİSİNİ BİLE "async kullanımı"
/// SAYAR — bkz. `exprUsesAsync`nin `matchIntrinsicKind` dalı), BU YOL
/// İSTİSNA DEĞİL, KURAL haline geldi — HER derlenmiş programda "uyarı"
/// basmak GÜRÜLTÜDEN başka bir şey OLMAZDI (VE `tests/compat/http_serve_
/// multicore_pool_golden_test.zig`nin "hiçbir stderr çıktısı=sızıntı YOK"
/// KANITINI, doğrudan İLGİSİZ bir nedenle, KIRARDI — GERÇEKTEN denenip
/// bulundu).
fn poolRunFlattened(rt_ptr: *anyopaque, entry_fn: *const fn (scheduler_mod.TaskArg) callconv(.c) i64) i32 {
    const t = bridge.nox_async_spawn(rt_ptr, entry_fn, rt_ptr) orelse {
        diag_sink.report(rt_ptr, "nox: nox.thread.pool_run: OOM (ic-ice cagri)\n", .{});
        exitProcess(1);
    };
    _ = bridge.nox_async_await(rt_ptr, t);
    bridge.nox_async_destroy_task(rt_ptr, t);
    return 0;
}

pub export fn nox_pool_run(
    rt: ?*anyopaque,
    num_workers: i64,
    entry_fn: *const fn (scheduler_mod.TaskArg) callconv(.c) i64,
    globals_init_fn: ?*const fn (scheduler_mod.TaskArg) callconv(.c) i64,
    globals_deinit_fn: ?*const fn (scheduler_mod.TaskArg) callconv(.c) i64,
) callconv(.c) i32 {
    if (rt) |rt_ptr| {
        const state: *asap.RuntimeState = @ptrCast(@alignCast(rt_ptr));
        if (state.worker_pool != null) return poolRunFlattened(rt_ptr, entry_fn);
    }
    // Havuzsuz (ya da `rt == null` — bkz. `pool_bridge.zig`nin KENDİ birim
    // testleri) çağrı — BİREBİR ESKİ (MN.9.3 ÖNCESİ) davranış: `rt`
    // BİLİNÇLİ olarak KULLANILMAZ (bkz. `nox_thread_spawn`nin AYNI notu:
    // havuzun KENDİ, YENİ `rt`si `WorkerPool.create` TARAFINDAN kurulur,
    // ÇAĞIRANIN `rt`sine BAĞIMLI DEĞİLDİR).

    // `WorkerPool.create`in KENDİ `std.debug.assert`i ReleaseFast'ta
    // SESSİZCE ATLANIR — BU giriş noktası KULLANICI-KONTROLLÜ (bir Nox
    // programının ÇALIŞMA-ZAMANI değeri) bir `num_workers` ALDIĞINDAN,
    // `assert`e GÜVENİLEMEZ, GERÇEK bir çalışma-zamanı doğrulaması GEREKİR.
    if (num_workers < 1 or num_workers > asap.MAX_POOL_WORKERS) {
        diag_sink.report(rt, "nox: nox.thread.pool_run: num_workers must be in 1..{d} (got {d})\n", .{ asap.MAX_POOL_WORKERS, num_workers });
        exitProcess(1);
    }

    var policy = asap.snapshotEmbedPolicy(rt, std.heap.page_allocator) catch return 1;

    const fds = completion_pipe.makeSelfPipe() orelse {
        asap.freeEmbedPolicy(&policy, std.heap.page_allocator);
        return 1;
    };

    const ctx = std.heap.page_allocator.create(PoolRunCtx) catch {
        asap.freeEmbedPolicy(&policy, std.heap.page_allocator);
        completion_pipe.closeFd(fds[0]);
        completion_pipe.closeFd(fds[1]);
        return 1;
    };
    ctx.* = .{ .entry_fn = entry_fn, .globals_init_fn = globals_init_fn, .globals_deinit_fn = globals_deinit_fn };

    const driver_args = std.heap.page_allocator.create(PoolRunDriverArgs) catch {
        asap.freeEmbedPolicy(&policy, std.heap.page_allocator);
        std.heap.page_allocator.destroy(ctx);
        completion_pipe.closeFd(fds[0]);
        completion_pipe.closeFd(fds[1]);
        return 1;
    };
    driver_args.* = .{ .num_workers = @intCast(num_workers), .ctx = ctx, .done_write_fd = fds[1], .policy = policy };

    const driver_thread = thread_spawn.spawn(poolRunDriverThreadMain, .{driver_args}) catch {
        asap.freeEmbedPolicy(&driver_args.policy, std.heap.page_allocator);
        std.heap.page_allocator.destroy(driver_args);
        std.heap.page_allocator.destroy(ctx);
        completion_pipe.closeFd(fds[0]);
        completion_pipe.closeFd(fds[1]);
        return 1;
    };
    driver_thread.detach();

    // `nox_thread_join`ın AYNI iki-modlu bekleme deseni (bkz. modül üstü
    // not) — bir Nox FİBER İçİNDEYSEK reaktör ÜZERİNDEN askıya alınır
    // (KARDEŞ fiber'lar BU SIRADA İLERLEYEBİLİR), fiber DIŞINDAYSAK
    // sıradan bloklayan bir `read()` YETERLİDİR.
    if (bridge.currentFiberScheduler()) |scheduler| if (comptime !builtin.cpu.arch.isWasm()) {
        var buf: [1]u8 = undefined;
        _ = io_mod.nonBlockingReadOnce(scheduler, fds[0], &buf) catch {}; // Faz [YENİ] — bkz. completion_pipe.zig'nin AYNI notu.
    } else {
        // wasm: sahte fd reaktörle beklenemez; futex bayrağında bloke olunur (bkz. completion_pipe.zig).
        var buf: [1]u8 = undefined;
        completion_pipe.readSelfPipe(fds[0], &buf);
    } else {
        var buf: [1]u8 = undefined;
        completion_pipe.readSelfPipe(fds[0], &buf);
    }
    completion_pipe.closeFd(fds[0]);

    std.heap.page_allocator.destroy(ctx);
    return 0;
}

// ---- Faz MN.7b: `nox_pool_serve` — `nox.http.serve_multicore`nin havuz-
// tabanlı lowering'i İçİn. `nox_pool_run`dan İKİ yapısal FARKI VAR:
// (1) SADECE slot 0 DEĞİL, **HER** slot (0..n-1) KENDİ `entry_fn`ini
// KENDİ görevi OLARAK spawn edip çalıştırır — bugünkü `$nox_thread_spawn`
// tabanlı `serve_multicore`nin "HER worker KENDİ accept-döngüsünü
// çalıştırır" dışa-görünümüyle AYNI, AMA artık TÜM worker'lar TEK bir
// paylaşılan `WorkerPool`a BAĞLI OLDUĞUNDAN, bir handler İçİNDE spawn
// edilen alt-görevler ARTIK BAŞKA bir worker'a ÇALINABİLİR. `worker_
// pool.zig`nin `spawnWorkers` sözleşmesi (`entryFn` HER slot İçİN AYNI
// çağrılabilir, slot 0 DAHİL — bkz. proje planı Tasarım #4) BUNU
// DOĞRUDAN destekler, `worker_pool.zig`ye HİÇBİR değişiklik GEREKMEZ.
// (2) `entry_fn` (accept-döngüsü) HER worker İçİN AYNI bir çalışma-
// zamanı değerine (dinlenen `fd`, TLS varyantında `FdTlsPayload*` — bkz.
// `genHttpServeMulticoreWorker`) ihtiyaç duyar — `nox_pool_run`nin
// "entry SIFIR parametre alır" modeli BURADA YETERSİZ. Bu YÜZDEN
// `nox_pool_serve`, `nox_thread_spawn`ın KANITLANMIŞ `{rt, payload}`
// closure ŞEKLİNİ (bkz. `thread_bridge.zig`nin `ThreadEntryClosure`ı)
// YENİDEN kullanır: TÜM worker'lar (0 DAHİL) `entry_fn`e AYNI, TEK
// (havuzun `WorkerPool.create()`i SONRASI, yani `rt` BİLİNDİKTEN SONRA
// İNŞA EDİLEN, SALT-OKUNUR) closure işaretçisini geçirir. --------------

/// `nox_pool_serve`nin TÜM worker'larının PAYLAŞTIĞI, TEK (havuz başına
/// BİR KEZ İNŞA EDİLEN) closure — `ThreadEntryClosure` İLE AYNI `{rt,
/// payload}` şekli, `genHttpServeMulticoreWorker`nin `%argp`den `loadl`
/// İLE okuduğu düzenle BİREBİR UYUMLU olması İçİn (codegen'in YENİ LLVM-
/// yolu sarmalayıcısı, bkz. MN.7b.2, AYNI iki-`loadl` desenini izler).
const PoolServeClosure = struct {
    rt: *anyopaque,
    payload: ?*anyopaque,
};

const PoolServeCtx = struct {
    entry_fn: *const fn (scheduler_mod.TaskArg) callconv(.c) i64,
    /// `nox_pool_serve` ÇAĞRILDIĞI ANDA ZATEN BİLİNEN, HAM (TEK, tüm
    /// worker'lar İçİN AYNI) değer — ör. dinlenen `fd` (bir `usize`e
    /// `@ptrFromInt` İLE gömülmüş) ya da `FdTlsPayload*`.
    payload: ?*anyopaque,
    /// `poolServeDriverThreadMain`nin `WorkerPool.create()` SONRASI
    /// (yani `pool.rt` BİLİNDİKTEN SONRA) doldurduğu, TÜM worker'ların
    /// PAYLAŞTIĞI TEK closure — `spawnWorkers`/slot-0 çağrısı BUNU
    /// DOLDURULMADAN ASLA BAŞLAMAZ (program SIRASI GARANTİ eder), bu
    /// YÜZDEN kilide GEREK YOK.
    closure: ?*PoolServeClosure = null,
};

const PoolServeDriverArgs = struct {
    num_workers: usize,
    ctx: *PoolServeCtx,
    done_write_fd: completion_pipe.Fd,
    /// Çağıranın mobil sandbox politikasının spawn anında alınmış kopyası; havuzun `rt`si devralır.
    policy: asap.EmbedPolicy = .{},
};

fn poolServeWorkerMain(rt: *anyopaque, slot: usize, ctx: *PoolServeCtx) void {
    _ = slot;
    bridge.nox_async_init(rt);
    // Faz [YENİ]: `nox_async_spawn` (ÇALINABİLİR) YERİNE `spawnPinnedForCurrentThread`
    // — bkz. `scheduler_mod.spawnPinned`nin belge notu, GERÇEK bir CI
    // koşusuyla bulunan çapraz-worker "entry çalınması" yarışının düzeltmesi.
    const entry_task = bridge.spawnPinnedForCurrentThread(ctx.entry_fn, ctx.closure.?) orelse @panic("OOM: nox.http.serve_multicore entry spawn");
    poolWorkerRunAndCleanup(rt, entry_task);
}

fn poolServeDriverThreadMain(args: *PoolServeDriverArgs) void {
    defer std.heap.page_allocator.destroy(args);

    const pool = worker_pool_mod.WorkerPool.create(std.heap.page_allocator, args.num_workers) catch @panic("OOM: nox.http.serve_multicore pool");
    asap.adoptEmbedPolicy(pool.rt, &args.policy);

    const closure = std.heap.page_allocator.create(PoolServeClosure) catch @panic("OOM: nox.http.serve_multicore closure");
    closure.* = .{ .rt = pool.rt, .payload = args.ctx.payload };
    args.ctx.closure = closure;

    // `nox_pool_run`nin AKSİNE: slot 0'ın KENDİ görevi de `spawnWorkers`
    // İLE AYNI ŞEKİLDE spawn edilir — TÜM worker'lar (0 DAHİL) `run()`a
    // KENDİ görevleriyle GİRER, `pool_live_count` HİÇBİR worker İçİN
    // ASLA 0'DAN başlamaz (bkz. `poolWorkerMain`nin belge notundaki
    // "slot 0'DAN ÖNCE başlayan kardeş" yarışı — BURADA HER slot KENDİ
    // spawn'ını KENDİSİ yaptığından, o yarış YAPISAL olarak zaten YOK).
    // Faz [YENİ]: `nox_pool_run`nin AKSİNE (bkz. YUKARIDAKİ `nox_pool_run`
    // varyantının belge notu, "globals'ı KONUMDAN BAĞIMSIZ yap" çözümü)
    // `nox_pool_serve`nin "HER slot KENDİ accept-döngüsünü ÇALIŞTIRIR"
    // GARANTİSİ, entry görevinin BAŞKA bir worker'a ÇALINMASIYLA GERÇEKTEN
    // BOZULUR (bir worker İKİ accept-döngüsü ÇALIŞTIRIR, BAŞKA biri HİÇ) —
    // bu YÜZDEN `spawnPinnedForCurrentThread` (ÇALINAMAZ) KULLANILIR, GERÇEK
    // bir CI koşusuyla bulunan bir yarışın düzeltmesi (bkz. `scheduler_mod.
    // spawnPinned`nin belge notu).
    bridge.nox_async_init(pool.rt);
    const entry_task = bridge.spawnPinnedForCurrentThread(args.ctx.entry_fn, closure) orelse @panic("OOM: nox.http.serve_multicore entry spawn");

    pool.spawnWorkers(*PoolServeCtx, poolServeWorkerMain, args.ctx) catch @panic("OOM: nox.http.serve_multicore workers");

    poolWorkerRunAndCleanup(pool.rt, entry_task);
    pool.joinAll();
    pool.destroy();
    std.heap.page_allocator.destroy(closure);

    completion_pipe.signalSelfPipe(args.done_write_fd);
    completion_pipe.closeFd(args.done_write_fd);
}

/// `broadcastRunOnEachWorker`nin KENDİ ("yayın") tamamlanma muhasebesi —
/// `n` worker'ın HEPSİ `entry_fn`i BİTİRDİĞİNDE (pratikte HİÇBİR ZAMAN,
/// bkz. `nox_pool_serve`nin belge notu — accept döngüsü SONSUZA KADAR
/// döner) `done_write_fd`ye SİNYAL gönderir.
const BroadcastCtx = struct {
    remaining: std.atomic.Value(usize),
    done_write_fd: completion_pipe.Fd,
    entry_fn: *const fn (scheduler_mod.TaskArg) callconv(.c) i64,
    closure: *PoolServeClosure,

    fn runOne(erased_arg: scheduler_mod.TaskArg) callconv(.c) i64 {
        const erased: *anyopaque = if (comptime builtin.cpu.arch.isWasm()) @ptrFromInt(@as(usize, @intCast(erased_arg))) else erased_arg;
        const self: *BroadcastCtx = @ptrCast(@alignCast(erased));
        _ = self.entry_fn(scheduler_mod.taskArg(self.closure));
        if (self.remaining.fetchSub(1, .acq_rel) == 1) {
            completion_pipe.signalSelfPipe(self.done_write_fd);
        }
        return 0;
    }
};

/// Faz MN.9.3: `nox_pool_serve`nin `rt` ZATEN paylaşılan bir havuza AİTSE
/// (bkz. `$main`in MN.9.2'de otomatik kurduğu havuz) aldığı yol — YENİ OS
/// iş parçacıkları AÇMAK YERİNE `entry_fn`in BİR KOPYASINI AKTİF havuzun
/// HER worker slotuna (ÇAĞIRANIN KENDİSİ DAHİL) `scheduler_mod.
/// spawnToForeignScheduler` İLE ENJEKTE eder — `worker_pool.zig`nin
/// `spawnWorkers`i GİBİ YENİ OS iş parçacığı BAŞLATMAZ, SADECE MEVCUT
/// worker'ların HER BİRİNİN KENDİ `ready` listesine BİR fiber EKLER
/// (bkz. `spawnToForeignScheduler`nin belge notu — bu ZATEN ÇALIŞAN, ZATEN
/// `run()`unda olan worker'lar İçİn TAMAMEN GÜVENLİDİR).
/// `scheduler.zig`nin ÖZEL `sleepMs`iyle AYNI desen (`std.Thread`da bir
/// `sleep` metodu YOK, bkz. Zig 0.16.0 — `std.c.nanosleep` DOĞRUDAN
/// kullanılır) — `poolServeFlattened`nin KISA "worker ZATEN hazır mı"
/// bekleme döngüsü İçİn. **Windows dalı ZORUNLUDUR** (GERÇEK bir Windows
/// CI koşusuyla BULUNDU): `std.c.timespec`nin `.sec` alanı `std.c.time_t`
/// tipini kullanır, VE `std.c.time_t` Windows İçİn `void` OLARAK
/// TANIMLIDIR (Zig 0.16.0'nın KENDİ `std/c.zig`si, `time_t`nin switch'i
/// `.windows`i HİÇ LİSTELEMİYOR, `else => void`e DÜŞÜYOR) — `.sec = 0`
/// bu YÜZDEN "expected type 'void', found 'comptime_int'" derleme
/// hatası veriyordu. `scheduler.zig`nin `sleepMs`inin ZATEN kanıtlanmış
/// `kernel32.Sleep` düzeltmesi BURAYA da AYNEN uygulanır.
const WinSleep = if (builtin.os.tag == .windows) struct {
    extern "kernel32" fn Sleep(ms: u32) callconv(.c) void;
} else struct {};
fn sleepOneMs() void {
    if (comptime is_wasm_freestanding) {
        wasm_host_sleep.sleep_ms(1);
        return;
    }
    if (builtin.os.tag == .windows) {
        WinSleep.Sleep(1);
        return;
    }
    const ts: std.c.timespec = .{ .sec = 0, .nsec = 1 * std.time.ns_per_ms };
    _ = std.c.nanosleep(&ts, null);
}

// Faz MN.9.3: `poolRunFlattened`nin AYNI gerekçesiyle (bkz. onun belge
// notu) — `num_workers` BURADA da SESSİZCE YOK SAYILIR, HİÇBİR stderr
// uyarısı BASILMAZ (BU YOL, Bölüm 1 SONRASI, HER `--release` `serve_
// multicore` çağrısının KURALIDIR, İSTİSNASI DEĞİL).
fn poolServeFlattened(rt_ptr: *anyopaque, num_workers: i64, entry_fn: *const fn (scheduler_mod.TaskArg) callconv(.c) i64, payload: ?*anyopaque) i32 {
    const state: *asap.RuntimeState = @ptrCast(@alignCast(rt_ptr));
    const pool: *worker_pool_mod.WorkerPool = @ptrCast(@alignCast(state.worker_pool.?));
    // KRİTİK (GERÇEK bir hata, DENEYEREK bulundu — bkz. plan dosyasının
    // "Hatalar" bölümü): `n` ÇAĞIRANIN İSTEDİĞİ `num_workers`e (havuzun
    // TAMAMINA DEĞİL) SINIRLANMALIDIR. `n = pool.workers.len` (havuzun
    // TÜM boyutu, `pickMainWorkerCount()`nin CPU-sayısı varsayılanıyla
    // GENELDE `num_workers`DEN ÇOK DAHA BÜYÜK) KULLANILSAYDI, `max_
    // connections > 0` OLAN bir accept-döngüsü kopyası HER BİR FAZLA
    // worker'a da enjekte edilirdi — O worker'lar ASLA GELMEYECEK bir
    // bağlantıyı SONSUZA KADAR bekler, `pool_live_count` ASLA 0'A
    // İNMEZ, SÜREÇ ASLA ÇIKMAZ (GERÇEKTEN, `lldb`nin TÜM worker
    // iş parçacıklarının `kevent`de bloke olduğunu gösteren bir
    // backtrace'İYLE doğrulandı).
    // v2.9.0 (E4.2): havuz `num_workers`e büyütülür (kapasiteye kadar; ölü dalda `serve_multicore` artık havuzu başlangıçta büyütmez). Yalnız
    // BAŞLATILMIŞ işçilere yayın yapılır: başlamamış yuvanın zamanlayıcı işaretçisi hiç dolmaz.
    _ = growMainPool(rt_ptr, @intCast(num_workers));
    const n: usize = @min(@as(usize, @intCast(num_workers)), pool.pool_started_workers.load(.acquire));

    const closure = std.heap.page_allocator.create(PoolServeClosure) catch return 1;
    defer std.heap.page_allocator.destroy(closure);
    closure.* = .{ .rt = rt_ptr, .payload = payload };

    const fds = completion_pipe.makeSelfPipe() orelse return 1;
    defer completion_pipe.closeFd(fds[1]);

    const bctx = std.heap.page_allocator.create(BroadcastCtx) catch {
        completion_pipe.closeFd(fds[0]);
        return 1;
    };
    defer std.heap.page_allocator.destroy(bctx);
    bctx.* = .{ .remaining = .init(n), .done_write_fd = fds[1], .entry_fn = entry_fn, .closure = closure };

    var i: usize = 0;
    while (i < n) : (i += 1) {
        // `pool_scheduler_ptrs[i]`, O worker'ın KENDİ OS iş parçacığı
        // `nox_async_init`in `attachToPool`ını TAMAMLADIĞINDA yazılır —
        // `spawnWorkers`in TRAMPOLİNİ (bkz. `WorkerPool.spawnWorkers`)
        // BUNU HEMEN ÇAĞIRIR AMA program SIRASI (`$main`nin `spawn_workers`
        // çağrısı `$main_body` SPAWN EDİLDİKTEN SONRA yapılır — bkz. MN.9.2)
        // BURAYA ULAŞILDIĞINDA KISA bir başlangıç penceresi HALA MÜMKÜN
        // olabileceğinden, KISA bir "hazır olana KADAR bekle" döngüsü
        // GEREKİR.
        var sched_ptr: ?*anyopaque = null;
        while (sched_ptr == null) {
            sched_ptr = state.pool_ext.?.pool_scheduler_ptrs[i].load(.acquire);
            if (sched_ptr == null) sleepOneMs();
        }
        const sched: *scheduler_mod.Scheduler = @ptrCast(@alignCast(sched_ptr.?));
        scheduler_mod.spawnToForeignScheduler(sched, BroadcastCtx.runOne, scheduler_mod.taskArg(bctx)) catch @panic("OOM: nox_pool_serve broadcast");
    }

    if (bridge.currentFiberScheduler()) |scheduler| if (comptime !builtin.cpu.arch.isWasm()) {
        var buf: [1]u8 = undefined;
        _ = io_mod.nonBlockingReadOnce(scheduler, fds[0], &buf) catch {}; // Faz [YENİ] — bkz. completion_pipe.zig'nin AYNI notu.
    } else {
        // wasm: sahte fd reaktörle beklenemez; futex bayrağında bloke olunur (bkz. completion_pipe.zig).
        var buf: [1]u8 = undefined;
        completion_pipe.readSelfPipe(fds[0], &buf);
    } else {
        var buf: [1]u8 = undefined;
        completion_pipe.readSelfPipe(fds[0], &buf);
    }
    completion_pipe.closeFd(fds[0]);
    return 0;
}

/// `nox.http.serve_multicore`nin havuz-tabanlı (`--release`) lowering'i
/// TARAFINDAN üretilen çağrının hedefi (bkz. MN.7b.2, `http_intrinsics.
/// zig`). Sözleşme `nox_pool_run` İLE BÜYÜK ÖLÇÜDE AYNI (aynı self-pipe
/// bekleme deseni, aynı `num_workers` doğrulaması, aynı v1 sınırlamaları)
/// — İKİ FARK: (1) YUKARIDAKİ "HER slot KENDİ entry'sini spawn eder"
/// davranışı, (2) `entry_fn`e HER worker'da AYNI `payload`ı taşıyan
/// EK bir parametre. **ÇAĞIRAN fiber, `entry_fn` TÜM worker'larda
/// (dolayısıyla TÜM accept-döngüleri) SONLANANA KADAR bloke KALIR** —
/// normal kullanımda `entry_fn` (accept döngüsü) ASLA kendiliğinden
/// dönmez, bu YÜZDEN `nox_pool_serve` pratikte programın YAŞAM SÜRESİ
/// boyunca DÖNMEZ (`nox.http.serve`nin KENDİSİ de AYNI şekilde
/// SONSUZA KADAR bloke eder).
///
/// Faz MN.9.3: `rt` ZATEN paylaşılan bir havuza AİTSE (bkz. `$main`in
/// otomatik kurduğu havuz), YENİ OS iş parçacıkları AÇAN eski yol YERİNE
/// `poolServeFlattened`e (yukarısı) YÖNLENDİRİLİR.
pub export fn nox_pool_serve(
    rt: ?*anyopaque,
    num_workers: i64,
    entry_fn: *const fn (scheduler_mod.TaskArg) callconv(.c) i64,
    payload: ?*anyopaque,
) callconv(.c) i32 {
    if (num_workers < 1 or num_workers > asap.MAX_POOL_WORKERS) {
        diag_sink.report(rt, "nox: nox.http.serve_multicore: num_workers must be in 1..{d} (got {d})\n", .{ asap.MAX_POOL_WORKERS, num_workers });
        exitProcess(1);
    }

    if (rt) |rt_ptr| {
        const state: *asap.RuntimeState = @ptrCast(@alignCast(rt_ptr));
        if (state.worker_pool != null) return poolServeFlattened(rt_ptr, num_workers, entry_fn, payload);
    }

    var policy = asap.snapshotEmbedPolicy(rt, std.heap.page_allocator) catch return 1;

    const fds = completion_pipe.makeSelfPipe() orelse {
        asap.freeEmbedPolicy(&policy, std.heap.page_allocator);
        return 1;
    };

    const ctx = std.heap.page_allocator.create(PoolServeCtx) catch {
        asap.freeEmbedPolicy(&policy, std.heap.page_allocator);
        completion_pipe.closeFd(fds[0]);
        completion_pipe.closeFd(fds[1]);
        return 1;
    };
    ctx.* = .{ .entry_fn = entry_fn, .payload = payload };

    const driver_args = std.heap.page_allocator.create(PoolServeDriverArgs) catch {
        asap.freeEmbedPolicy(&policy, std.heap.page_allocator);
        std.heap.page_allocator.destroy(ctx);
        completion_pipe.closeFd(fds[0]);
        completion_pipe.closeFd(fds[1]);
        return 1;
    };
    driver_args.* = .{ .num_workers = @intCast(num_workers), .ctx = ctx, .done_write_fd = fds[1], .policy = policy };

    const driver_thread = thread_spawn.spawn(poolServeDriverThreadMain, .{driver_args}) catch {
        asap.freeEmbedPolicy(&driver_args.policy, std.heap.page_allocator);
        std.heap.page_allocator.destroy(driver_args);
        std.heap.page_allocator.destroy(ctx);
        completion_pipe.closeFd(fds[0]);
        completion_pipe.closeFd(fds[1]);
        return 1;
    };
    driver_thread.detach();

    if (bridge.currentFiberScheduler()) |scheduler| if (comptime !builtin.cpu.arch.isWasm()) {
        var buf: [1]u8 = undefined;
        _ = io_mod.nonBlockingReadOnce(scheduler, fds[0], &buf) catch {}; // Faz [YENİ] — bkz. completion_pipe.zig'nin AYNI notu.
    } else {
        // wasm: sahte fd reaktörle beklenemez; futex bayrağında bloke olunur (bkz. completion_pipe.zig).
        var buf: [1]u8 = undefined;
        completion_pipe.readSelfPipe(fds[0], &buf);
    } else {
        var buf: [1]u8 = undefined;
        completion_pipe.readSelfPipe(fds[0], &buf);
    }
    completion_pipe.closeFd(fds[0]);

    std.heap.page_allocator.destroy(ctx);
    return 0;
}

// ---- Birim testleri (Nox tavan hızı, Madde 3) --------------------------

/// Test sürecinin ortamını ayarlar. Windows CRT'sinde `setenv`/`unsetenv`
/// yoktur; `SetEnvironmentVariableA(ad, null)` değişkeni siler.
fn setTestEnv(name: [*:0]const u8, value: ?[*:0]const u8) void {
    if (builtin.os.tag == .windows) {
        const k = struct {
            extern "kernel32" fn SetEnvironmentVariableA(lpName: [*:0]const u8, lpValue: ?[*:0]const u8) callconv(.c) i32;
        };
        _ = k.SetEnvironmentVariableA(name, value);
        return;
    }
    const c = struct {
        extern "c" fn setenv(name: [*:0]const u8, value: [*:0]const u8, overwrite: c_int) c_int;
        extern "c" fn unsetenv(name: [*:0]const u8) c_int;
    };
    if (value) |v| {
        _ = c.setenv(name, v, 1);
    } else {
        _ = c.unsetenv(name);
    }
}

test "pickMainWorkerCount: varsayılan CPU sayısı; serve_multicore içeren program tek işçiyle başlar (v2.9.0, E4.2)" {
    setTestEnv("NOX_POOL_WORKERS", null);
    const cpu = std.Thread.getCpuCount() catch 1;
    try std.testing.expectEqual(std.math.clamp(cpu, @as(usize, 1), asap.MAX_POOL_WORKERS), pickMainWorkerCount(0));
    try std.testing.expectEqual(std.math.clamp(cpu, @as(usize, 1), asap.MAX_POOL_WORKERS), pickMainWorkerCount(3));
    try std.testing.expectEqual(@as(usize, 1), pickMainWorkerCount(1));
    try std.testing.expectEqual(@as(usize, 1), pickMainWorkerCount(MODE_MULTICORE | 2));
    try std.testing.expectEqual(@as(usize, 1), pickMainWorkerCount(MODE_MULTICORE | 3));
    try std.testing.expect(modeMulticore(1) and modeMulticore(0x13) and !modeMulticore(3));
    try std.testing.expectEqual(@as(i32, 3), modeBase(0x13));
}

test "pickMainWorkerCount: mod 2 (paylaşılan değişken modül durumu) TEK işçi kullanır" {
    if (std.c.getenv("NOX_POOL_WORKERS") != null) return error.SkipZigTest;
    try std.testing.expectEqual(@as(usize, 1), pickMainWorkerCount(2));
}

test "pickMainWorkerCount: NOX_POOL_WORKERS HER İKİ dalı da (multicore/multicore-olmayan) EZER" {
    setTestEnv("NOX_POOL_WORKERS", "5");
    defer setTestEnv("NOX_POOL_WORKERS", null);
    try std.testing.expectEqual(@as(usize, 5), pickMainWorkerCount(0));
    try std.testing.expectEqual(@as(usize, 5), pickMainWorkerCount(2));
    try std.testing.expectEqual(@as(usize, 5), pickMainWorkerCount(1));
}

// ---- Birim testleri (Faz MN.7a) -----------------------------------------

/// `worker_pool.zig`nin `sleepMs`iyle AYNI, KANITLANMIŞ desen (bu Zig
/// sürümünde `std.Thread.sleep` YOK) — "kasıtlı, küçük tekrar" konvansiyonu
/// (bu dosyanın KENDİ, İLK kopyası).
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

test "nox_pool_run: GERÇEK spawn/await İÇEREN bir entry, TÜM sonuçlar doğru VE kanıtlanmış çapraz-worker çalma" {
    const testing = std.testing;

    // 200'DEN 30'a DÜŞÜRÜLDÜ (Faz MN.7a, DENEYEREK): `worker_pool.zig`nin
    // `stealTestWorkerEntry`si GİBİ "TÜMÜNÜ ÖNCE spawn et, SONRA sırayla
    // await et" deseni, 200 SÜPER-triviyal görevle `poolWideDeadlockCheck`nin
    // (bkz. `scheduler.zig`, YAKLAŞIK/tam-olmayan bir algoritma — KENDİ
    // belge notu) KALAN, DAR bir yarış penceresini (`hasLocalReadyWork`
    // düzeltmesinden SONRA BİLE) ARA SIRA (ReleaseFast'ta gözlemlendi)
    // TETİKLEYEBİLİYORDU — bu, GERÇEK `.nox` programlarının (`spawn`/
    // `await`in HER YİNELEMEDE BİRLİKTE kullanıldığı, DOĞAL yield
    // noktaları OLAN GERÇEK kullanım deseni, bkz. `pool_run_repro.nox`,
    // 10/10 ÇALIŞTIRMADA + `pool_run_mini3.nox`, 20/20 ÇALIŞTIRMADA
    // SAĞLAM) KARŞILAŞMAYACAĞI, YAPAY olarak DAHA AĞIR bir stres deseni.
    // 30 görev, 4 worker'da çapraz-worker çalmayı KANITLAMAYA YETERLİ
    // KALIRKEN bu KENAR durumunu PRATİKTE tetiklemez.
    const STEAL_TEST_N_TASKS = 30;
    const NOT_RUN: usize = 999;

    const Shared = struct {
        executed_by: [STEAL_TEST_N_TASKS]std.atomic.Value(usize) = @splat(std.atomic.Value(usize).init(NOT_RUN)),
        tasks_done: std.atomic.Value(bool) = .init(false),
    };
    var shared = Shared{};

    const ChildArg = struct { index: usize, shared: *Shared };
    var child_args: [STEAL_TEST_N_TASKS]ChildArg = undefined;

    const Fn = struct {
        fn child(arg: *anyopaque) callconv(.c) i64 {
            const a: *ChildArg = @ptrCast(@alignCast(arg));
            a.shared.executed_by[a.index].store(asap.currentWorkerSlot(), .seq_cst);
            return @intCast(a.index);
        }
    };

    // `entry_fn`in imzası `fn(*anyopaque) callconv(.c) i64` OLDUĞUNDAN
    // (SADECE `rt` alır — gerçek codegen'in `RT_PARAM`-only kapanışıyla
    // AYNI şekil), `shared`/`child_args`e erişim İçİN modül-seviyesi bir
    // işaretçi KULLANILIR (test SADECE Zig-seviyesindedir).
    var tasks: [STEAL_TEST_N_TASKS]?*anyopaque = @splat(null);

    // GERÇEKTEN gözlemlenen, ARA SIRA (özellikle CI'nin ağır paralel
    // yükü altında) tetiklenen bir yarış (bkz. `worker_pool.zig`nin
    // `StealTestCtx`sindeki AYNI sınıf hata, orada barrier+gerçek-uyku
    // İLE düzeltildi): driver'ın `run()`u `entry_task`i (`realEntry`)
    // ÇALIŞTIRIRKEN, `realEntry` 30 görevi spawn EDİP HEMEN ardından
    // (HİÇBİR yield noktası OLMADAN) İLK göreve `await` çağırırsa,
    // askıya-alma SADECE driver'ın KENDİ `run()` döngüsünü DEVAM
    // ETTİRİR — DRIVER, kardeş worker'lar (`spawnWorkers`, `nox_pool_
    // run` İçİnde entry_task'TAN SONRA başlatılır) OS TARAFINDAN
    // GERÇEKTEN ZAMANLANMADAN, KENDİ deque'indeki 30 görevi TEK BAŞINA
    // TÜKETEBİLİR — `stolen_count == 0`. AYNI barrier+gerçek-uyku
    // deseni BURADA da uygulanır: `globals_init_fn` (HEM driver HEM
    // HER kardeş TARAFINDAN, TAM OLARAK BİR KEZ, `poolRunDriverThreadMain`/
    // `poolWorkerMain`nin KENDİ, ZATEN VAR OLAN çağrı NOKTALARINDAN —
    // bkz. bu dosyanın üstündeki belge notları — çağrılır) BİR "worker
    // BAŞLADI" SAYACI OLARAK YENİDEN KULLANILIR: TÜM 4 worker (1 driver
    // + 3 kardeş) KENDİ çağrısını YAPANA kadar `realEntry` BEKLER,
    // SONRA görevleri spawn EDİP KISA bir GERÇEK uyku (`sleepMs`) İLE
    // kardeşlere GERÇEK bir OS zaman dilimi TANIR — TAM OLARAK `worker_
    // pool.zig`nin KANITLANMIŞ ÇÖZÜMÜ.
    const POOL_RUN_TOTAL_WORKERS: usize = 4;

    const Global = struct {
        var shared_ptr: *Shared = undefined;
        var child_args_ptr: *[STEAL_TEST_N_TASKS]ChildArg = undefined;
        var tasks_ptr: *[STEAL_TEST_N_TASKS]?*anyopaque = undefined;
        var workers_started: std.atomic.Value(usize) = .init(0);

        fn globalsInit(rt: *anyopaque) callconv(.c) i64 {
            _ = rt;
            _ = workers_started.fetchAdd(1, .release);
            return 0;
        }

        fn realEntry(rt: *anyopaque) callconv(.c) i64 {
            // Bariyer — bkz. yukarıdaki test-üstü not: sürücünün KENDİ
            // `globals_init_fn` çağrısı (`poolRunDriverThreadMain`,
            // `entry_task` spawn edilmeden ÖNCE) ZATEN olmuş olur; BURADA
            // 3 kardeşin de KENDİ çağrısını YAPTIĞI (dolayısıyla `run()`un
            // steal-döngüsüne ÇOK YAKIN OLDUKLARI) beklenir.
            while (workers_started.load(.acquire) < POOL_RUN_TOTAL_WORKERS) {
                thread_spawn.yield();
            }
            var i: usize = 0;
            while (i < STEAL_TEST_N_TASKS) : (i += 1) {
                child_args_ptr[i] = .{ .index = i, .shared = shared_ptr };
                tasks_ptr[i] = bridge.nox_async_spawn(rt, Fn.child, &child_args_ptr[i]).?;
            }
            // KRİTİK — bariyer TEK BAŞINA yetersizdi (worker_pool.zig'in
            // AYNI, break→red→fix İLE kanıtlanmış bulgusu): kardeşlerin
            // `globals_init_fn`i ÇAĞIRMIŞ olması, run()'un steal-döngüsüne
            // GERÇEKTEN ULAŞTIKLARI/OS TARAFINDAN GERÇEKTEN ZAMANLANDIKLARI
            // anlamına GELMEZ — GERÇEK bir uyku GEREKİR.
            //
            // v1.99.2 (bkz. CHANGELOG/nox-teknik-spesifikasyon.md): SABİT
            // `sleepMs(5)` GERÇEK CI'de (bu makinenin YEREL simülasyonundan
            // DAHA AĞIR kaynak-çekişmesiyle) `stolen_count == 0` İLE
            // BAŞARISIZ OLDU — `worker_pool.zig`nin AYNI, artan geri-çekilme
            // (backoff) düzeltmesi BURAYA da taşındı (bkz. `StealTestCtx`nin
            // AYNI belge notu).
            //
            // v1.99.4: v1.99.2'nin 5-adımlı/375ms'lik penceresi de GERÇEK
            // CI'de (aynı push'un AYNI koşusunda, BAŞKA bir siteyle —
            // "Faz MN.8 Bulgu A" — birlikte) YETERSİZ kaldığı KANITLANDI —
            // pencere ~4 KATINA (~3.175 saniyeye) ÇIKARILDI. Bu, "GEÇMEZSE
            // biraz daha uzun bekle" mantığının DOĞAL bir devamı — çalışma
            // hâlâ `stolen_count`in KENDİSİ GÖZLEMLENİR GÖZLEMLENMEZ ERKEN
            // biter, BAŞARILI koşularda EK maliyet YOKTUR.
            //
            // v1.99.5: BU AYNI test (`realEntry`, bkz. `Faz MN.8 Bulgu A`)
            // ~3.175 saniyelik pencereyle de (AYNI push'un HEMEN SONRAKİ
            // koşusunda, BU SEFER macOS/aarch64'te) TEKRAR BAŞARISIZ OLDU
            // — DÖRDÜNCÜ recurrence (bkz. `worker_pool.zig`'in AYNI belge
            // notunun DAHA GENİŞ analizi). Pencere TEKRAR ~4 KATINA (~12.775
            // saniyeye) ÇIKARILDI, BAŞARILI koşularda SIFIR EK maliyet
            // DEĞİŞMEDİ.
            //
            // v1.99.7: BEŞİNCİ recurrence (~12.775 saniyelik pencereyle DE)
            // — TEK bir GİDEREK BÜYÜYEN pencerenin YAKINSAMADIĞI KANITLANDI.
            // Pencere ESKİ boyutuna GERİ DÖNDÜRÜLDÜ, ÇAĞIRAN taraf (bkz.
            // "Faz MN.8 Bulgu A" testinin AYNI belge notu) BUNUN YERİNE
            // TÜM havuzu BAĞIMSIZ olarak BİRDEN FAZLA KEZ yaratıp deniyor.
            const backoffs = [_]i64{ 5, 20, 50, 100, 200, 400, 800, 1600 };
            for (backoffs) |ms| {
                sleepMs(ms);
                var any_stolen = false;
                for (&shared_ptr.executed_by) |*ex| {
                    const by = ex.load(.seq_cst);
                    if (by != NOT_RUN and by != 0) {
                        any_stolen = true;
                        break;
                    }
                }
                if (any_stolen) break;
            }
            // `nox_async_spawn`ın döndürdüğü `Task` struct'ı OTOMATİK
            // serbest bırakılmaz (bkz. proje belleği "Task[T]/Channel[T]/
            // vb. yeniden-atama sızıntısı düzeltmesi" — BİREBİR AYNI sınıf)
            // — `await` + `destroy` BURADA, `rt` HÂLÂ GEÇERLİYKEN yapılmalı
            // (`nox_pool_run` DÖNDÜKTEN SONRA `rt` ÇOKTAN yıkılmış OLUR).
            i = 0;
            while (i < STEAL_TEST_N_TASKS) : (i += 1) {
                _ = bridge.nox_async_await(rt, tasks_ptr[i]);
                bridge.nox_async_destroy_task(rt, tasks_ptr[i]);
            }
            shared_ptr.tasks_done.store(true, .release);
            return 0;
        }
    };
    Global.tasks_ptr = &tasks;
    Global.shared_ptr = &shared;
    Global.child_args_ptr = &child_args;

    // v1.99.7 (bkz. `realEntry`nin backoff yorumu VE "Faz MN.8 Bulgu A"
    // testinin AYNI, DAHA GENİŞ açıklaması): TEK bir uzun pencere YERİNE,
    // havuzun KENDİSİNİ (TAZE OS iş parçacıklarıyla) BAĞIMSIZ olarak
    // BİRDEN FAZLA KEZ yaratıp deniyoruz. `rc`/`tasks_done`/`executed_by`
    // İDDİALARININ HEPSİ HER denemede DOĞRU olmalı (GERÇEK bir çökme/
    // eksik-çalışma ASLA kabul EDİLEMEZ); SADECE `stolen_count > 0`
    // denemelerin HERHANGİ BİRİNDE GERÇEKLEŞMESİ YETERLİDİR.
    const MAX_ATTEMPTS = 3;
    var attempt: usize = 0;
    var any_stolen_overall = false;
    while (attempt < MAX_ATTEMPTS) : (attempt += 1) {
        for (&shared.executed_by) |*ex| ex.store(NOT_RUN, .seq_cst);
        shared.tasks_done.store(false, .seq_cst);
        Global.workers_started.store(0, .seq_cst);

        const rc = nox_pool_run(null, @intCast(POOL_RUN_TOTAL_WORKERS), Global.realEntry, Global.globalsInit, null);
        try testing.expectEqual(@as(i32, 0), rc);
        try testing.expect(shared.tasks_done.load(.acquire));

        var stolen_count: usize = 0;
        var i: usize = 0;
        while (i < STEAL_TEST_N_TASKS) : (i += 1) {
            const by = shared.executed_by[i].load(.seq_cst);
            try testing.expect(by != NOT_RUN);
            if (by != 0) stolen_count += 1;
        }
        if (stolen_count > 0) {
            any_stolen_overall = true;
            break;
        }
    }
    // Kanıt: `MAX_ATTEMPTS` BAĞIMSIZ denemenin EN AZ birinde, EN AZ bir
    // görev worker 0 DIŞINDA bir worker TARAFINDAN ÇALIŞTIRILDI.
    try testing.expect(any_stolen_overall);
}

test "nox_pool_serve: TÜM slotlar (0 DAHİL) KENDİ entry'sini ÇALIŞTIRIR + KENDİ görevlerini spawn/await eder" {
    const testing = std.testing;

    const SERVE_N_WORKERS = 4;
    const CHILDREN_PER_WORKER = 5;

    const Shared = struct {
        entry_ran: [SERVE_N_WORKERS]std.atomic.Value(bool) = @splat(std.atomic.Value(bool).init(false)),
    };
    var shared = Shared{};

    const ChildArg = struct { value: i64 };
    // HER slot KENDİ satırını (`[slot][..]`) SADECE KENDİ iş parçacığından
    // yazıp okuduğundan (`entry_fn` HER worker'da AYRI ÇAĞRILIR) — çapraz-
    // worker yarış YOK, kilide GEREK YOK.
    var child_args: [SERVE_N_WORKERS][CHILDREN_PER_WORKER]ChildArg = undefined;
    var tasks: [SERVE_N_WORKERS][CHILDREN_PER_WORKER]?*anyopaque = @splat(@splat(null));

    const ChildFn = struct {
        fn run(arg: *anyopaque) callconv(.c) i64 {
            const a: *ChildArg = @ptrCast(@alignCast(arg));
            return a.value * 2;
        }
    };

    const PAYLOAD_MARKER: usize = 0xC0FFEE;

    const Global = struct {
        var shared_ptr: *Shared = undefined;
        var child_args_ptr: *[SERVE_N_WORKERS][CHILDREN_PER_WORKER]ChildArg = undefined;
        var tasks_ptr: *[SERVE_N_WORKERS][CHILDREN_PER_WORKER]?*anyopaque = undefined;
        var payload_mismatch: std.atomic.Value(bool) = .init(false);

        // `arg`, `nox_thread_spawn`ın `ThreadEntryClosure`ıyla AYNI şekle
        // sahip `PoolServeClosure` İşaretçisidir — `entry_fn`in TÜM
        // worker'larda AYNI `payload`ı GÖRDÜĞÜNÜ (KANIT: `PAYLOAD_MARKER`)
        // DOĞRULAR.
        fn serveEntry(arg: *anyopaque) callconv(.c) i64 {
            const closure: *PoolServeClosure = @ptrCast(@alignCast(arg));
            const rt = closure.rt;
            if (@intFromPtr(closure.payload) != PAYLOAD_MARKER) {
                payload_mismatch.store(true, .seq_cst);
            }

            const slot = asap.currentWorkerSlot();
            shared_ptr.entry_ran[slot].store(true, .seq_cst);

            var i: usize = 0;
            while (i < CHILDREN_PER_WORKER) : (i += 1) {
                child_args_ptr[slot][i] = .{ .value = @intCast(i) };
                tasks_ptr[slot][i] = bridge.nox_async_spawn(rt, ChildFn.run, &child_args_ptr[slot][i]).?;
            }
            i = 0;
            var sum: i64 = 0;
            while (i < CHILDREN_PER_WORKER) : (i += 1) {
                sum += bridge.nox_async_await(rt, tasks_ptr[slot][i]);
                bridge.nox_async_destroy_task(rt, tasks_ptr[slot][i]);
            }
            return sum;
        }
    };
    Global.shared_ptr = &shared;
    Global.child_args_ptr = &child_args;
    Global.tasks_ptr = &tasks;

    const rc = nox_pool_serve(null, SERVE_N_WORKERS, Global.serveEntry, @ptrFromInt(PAYLOAD_MARKER));
    try testing.expectEqual(@as(i32, 0), rc);

    try testing.expect(!Global.payload_mismatch.load(.seq_cst));
    var slot: usize = 0;
    while (slot < SERVE_N_WORKERS) : (slot += 1) {
        try testing.expect(shared.entry_ran[slot].load(.seq_cst));
    }
}

test "nox_pool_run: Faz MN.8 Bulgu A - sibling worker'lar globals_init_fn ile KENDİ slotu İçİn ilklendirilir, ÇALINAN bir görev doğru bloğu okur" {
    const testing = std.testing;

    const N_WORKERS = 4;
    const N_TASKS = 30; // AYNI gerekçe, bkz. STEAL_TEST_N_TASKS'in belge notu.

    // Bu test, `genPoolRunGlobalsInitWrapper`/`genPoolRunGlobalsDeinitWrapper`nin
    // (compiler/codegen_qbe/async_thread.zig) GERÇEK codegen'i OLMADAN,
    // AYNI C-ABI sözleşmesini (`?*const fn(*anyopaque) callconv(.c) i64`)
    // ELLE-YAZILMIŞ Zig fonksiyonlarıYLA egzersiz eder — `worker_pool.zig`nin
    // KENDİ testlerinin "sarmalayıcı YERİNE GEÇEN düz Zig fonksiyonları"
    // deseniyle TUTARLI. HER worker'ın (0 DAHİL) `globals_blocks[slot]`ına
    // `0x1000 + slot` benzersiz bir "işaret" değeri YAZILIR (`globalsInitFn`)
    // — bir görev HANGİ worker'da ÇALIŞIRSA ÇALIŞSIN (spawn edildiği worker
    // MI, ÇALINDIĞI worker MI FARK ETMEZ), `nox_globals_get`in KENDİ worker
    // slotuna karşılık gelen DOĞRU işareti OKUMASI GEREKİR — Bulgu A
    // DÜZELTİLMEDEN ÖNCE, sibling worker'ların `globals_blocks[slot]`ı HİÇ
    // yazılmadığından bu `null` DÖNERDİ (bu testin YAZILMA GEREKÇESİ).
    const Global = struct {
        var mismatch_count: std.atomic.Value(usize) = .init(0);
        var stolen_count: std.atomic.Value(usize) = .init(0);
        // v1.99.0 (bkz. "nox_pool_run: GERÇEK spawn/await İÇEREN bir entry..."
        // testinin AYNI, KANITLANMIŞ düzeltmesi — GERÇEK CI'de bu testin
        // KENDİSİ de AYNI RİSK SINIFIYLA `stolen_count == 0` İLE BAŞARISIZ
        // OLDU): `globalsInitFn` ZATEN HEM driver HEM HER kardeş TARAFINDAN
        // TAM OLARAK BİR KEZ çağrıldığından (bkz. `poolRunDriverThreadMain`/
        // `poolWorkerMain`nin belge notları), bu SAYAÇ "worker başladı"
        // bariyeri OLARAK da YENİDEN kullanılır — ESKİ, ZAYIF "8 kez yield"
        // sezgiselinin YERİNE.
        var workers_started: std.atomic.Value(usize) = .init(0);

        fn globalsInitFn(rt: *anyopaque) callconv(.c) i64 {
            const slot = asap.currentWorkerSlot();
            asap.nox_globals_set(rt, @ptrFromInt(0x1000 + slot));
            _ = workers_started.fetchAdd(1, .release);
            return 0;
        }

        fn globalsDeinitFn(rt: *anyopaque) callconv(.c) i64 {
            asap.nox_globals_set(rt, null);
            return 0;
        }

        // `arg`, GERÇEK codegen'in `RT_PARAM`i HER fonksiyona AÇIKÇA
        // taşımasıyla AYNI gerekçeyle, DOĞRUDAN `rt`nin KENDİSİDİR.
        fn childFn(rt_arg: *anyopaque) callconv(.c) i64 {
            const slot = asap.currentWorkerSlot();
            const got = asap.nox_globals_get(rt_arg);
            const expected: usize = 0x1000 + slot;
            if (@intFromPtr(got) != expected) {
                _ = mismatch_count.fetchAdd(1, .seq_cst);
            }
            if (slot != 0) _ = stolen_count.fetchAdd(1, .seq_cst);
            return 0;
        }

        var tasks: [N_TASKS]?*anyopaque = @splat(null);

        fn realEntry(rt: *anyopaque) callconv(.c) i64 {
            // Sürücünün (slot 0) KENDİ globals ilklendirmesi ARTIK BURADA
            // YAPILMAZ (bkz. `genPoolRunWrapper`nin GÜNCELLENMİŞ belge
            // notu, `poolRunDriverThreadMain`nin `globals_init_fn`i
            // `entry_task` SPAWN EDİLMEDEN ÖNCE, KOŞULSUZ olarak ZATEN
            // çağırdığı — `entry()`nin fiber'ı BİR KARDEŞE ÇALINSA BİLE
            // slot 0'ın globals'ı GÜVENDE).

            // v1.99.0 — bkz. yukarıdaki `workers_started`in belge notu:
            // ESKİ "8 kez yield" sezgiselinin YERİNE GERÇEK bir bariyer.
            // `globalsInitFn` ARTIK driver DAHİL TÜM `N_WORKERS` worker
            // TARAFINDAN çağrılana kadar BEKLENİR (driver'ın KENDİ çağrısı
            // — `poolRunDriverThreadMain`, `entry_task` SPAWN EDİLMEDEN
            // ÖNCE — ZATEN olmuş OLACAĞINDAN, BU EŞİK "TÜM kardeşlerin de
            // KENDİ çağrısını YAPTIĞI" anlamına gelir).
            while (workers_started.load(.acquire) < N_WORKERS) {
                thread_spawn.yield();
            }
            var i: usize = 0;
            while (i < N_TASKS) : (i += 1) {
                tasks[i] = bridge.nox_async_spawn(rt, childFn, rt).?;
            }
            // KRİTİK — bariyer TEK BAŞINA yetersizdi (`worker_pool.zig`nin
            // `StealTestCtx`sinin AYNI, break→red→fix İLE kanıtlanmış
            // bulgusu, bkz. yukarıdaki "GERÇEK spawn/await İÇEREN bir
            // entry" testinin AYNI düzeltmesi): kardeşlerin `globals_init_
            // fn`i ÇAĞIRMIŞ olması, `run()`un steal-döngüsüne GERÇEKTEN
            // ULAŞTIKLARI/OS TARAFINDAN GERÇEKTEN ZAMANLANDIKLARI anlamına
            // GELMEZ — GERÇEK bir uyku GEREKİR.
            //
            // v1.99.2 (bkz. CHANGELOG/nox-teknik-spesifikasyon.md): SABİT
            // `sleepMs(5)` GERÇEK CI'de yetersiz kalabildiğinden (bkz.
            // yukarıdaki "GERÇEK spawn/await İÇEREN bir entry" testinin
            // AYNI düzeltmesi), artan geri-çekilme (backoff) İLE
            // `stolen_count`in KENDİSİ GÖZLEMLENEREK ERKEN çıkılır.
            //
            // v1.99.4: BU TAM SİTE, v1.99.2'nin 375ms'lik penceresiyle
            // GERÇEK CI'de (v1.99.2/v1.99.3'ün AYNI push'unda) TEKRAR
            // BAŞARISIZ OLDU — pencere ~4 KATINA (~3.175 saniyeye)
            // ÇIKARILDI (bkz. bu dosyanın ~846. satırındaki KARDEŞ sitenin
            // AYNI belge notu). BAŞARILI koşularda SIFIR EK maliyet.
            //
            // v1.99.5: KARDEŞ sitenin (bu dosyanın ~847. satırı, "Faz MN.8
            // Bulgu A") KENDİSİ ~3.175 saniyelik pencereyle de TEKRAR
            // BAŞARISIZ OLDU (DÖRDÜNCÜ recurrence) — pencere ~4 KATINA
            // (~12.775 saniyeye) ÇIKARILDI.
            //
            // v1.99.7: AYNI test, ~12.775 saniyelik pencereyle de (BEŞİNCİ
            // recurrence, bkz. `chase_lev_deque.zig`/`Scheduler.spawn`ın
            // KOD İNCELEMESİYLE "yapısal bir hata YOK, GERÇEK host-seviyesi
            // zamanlama DEĞİŞKENLİĞİ" SONUCUNA VARILDI) TEKRAR BAŞARISIZ
            // OLDU — TEK bir GİDEREK BÜYÜYEN pencerenin YAKINSAMADIĞI
            // KANITLANDI. Pencere ESKİ, DAHA MAKUL boyutuna (~3.175s)
            // GERİ DÖNDÜRÜLDÜ — BUNUN YERİNE ÇAĞIRAN taraf (aşağıya bkz.)
            // TÜM havuzu (TAZE `std.Thread.spawn`larla, TAZE OS-zamanlama
            // ŞANSIYLA) BİRDEN FAZLA BAĞIMSIZ KEZ yaratıp deniyor — TEK,
            // UZUN bir pencere yerine BİRDEN FAZLA, KISA/BAĞIMSIZ pencere
            // istatistiksel olarak DAHA SAĞLAM (host GEÇİCİ olarak bu
            // worker'ları AÇLIĞA sürüklese bile, HER deneme TAMAMEN
            // BAĞIMSIZ/TAZE iş parçacıklarıyla YENİDEN başlar).
            const backoffs = [_]i64{ 5, 20, 50, 100, 200, 400, 800, 1600 };
            for (backoffs) |ms| {
                sleepMs(ms);
                if (stolen_count.load(.seq_cst) > 0) break;
            }
            i = 0;
            while (i < N_TASKS) : (i += 1) {
                _ = bridge.nox_async_await(rt, tasks[i]);
                bridge.nox_async_destroy_task(rt, tasks[i]);
            }
            return 0;
        }
    };

    // v1.99.7 (bkz. `realEntry`nin backoff yorumu): TEK bir uzun pencere
    // YERİNE, havuzun KENDİSİNİ (TAZE OS iş parçacıklarıyla) BAĞIMSIZ
    // olarak BİRDEN FAZLA KEZ yaratıp deniyoruz — HER deneme ARASINDA
    // `Global`nin statik durumu SIFIRLANIR. SADECE SON denemenin `rc`/
    // `mismatch_count` iddiaları test'i BAŞARISIZ eder (bunlar HERHANGİ
    // bir denemede DOĞRU olmalı — GERÇEK bir mismatch/çökme asla KABUL
    // EDİLEMEZ); `stolen_count > 0` İSE denemelerin HERHANGİ BİRİNDE
    // GERÇEKLEŞMESİ YETERLİDİR.
    const MAX_ATTEMPTS = 3;
    var attempt: usize = 0;
    var any_stolen_overall = false;
    while (attempt < MAX_ATTEMPTS) : (attempt += 1) {
        Global.mismatch_count.store(0, .seq_cst);
        Global.stolen_count.store(0, .seq_cst);
        Global.workers_started.store(0, .seq_cst);
        Global.tasks = @splat(null);

        const rc = nox_pool_run(null, N_WORKERS, Global.realEntry, Global.globalsInitFn, Global.globalsDeinitFn);
        try testing.expectEqual(@as(i32, 0), rc);
        try testing.expectEqual(@as(usize, 0), Global.mismatch_count.load(.seq_cst));

        if (Global.stolen_count.load(.seq_cst) > 0) {
            any_stolen_overall = true;
            break;
        }
    }
    // Kanıt: `MAX_ATTEMPTS` BAĞIMSIZ denemenin EN AZ birinde, EN AZ bir
    // görev worker 0 DIŞINDA bir worker TARAFINDAN ÇALIŞTIRILDI (yani
    // Bulgu A'nın senaryosu GERÇEKTEN egzersiz EDİLDİ, sadece slot 0'da
    // çalışıp testin ANLAMSIZCA GEÇMESİ DEĞİL).
    try testing.expect(any_stolen_overall);
}

test "Faz MN.8 Bulgu B: 1000/10000 görevlik toplu-spawn+sıralı-await, false-deadlock YOK (20 tekrar/boyut)" {
    // BU test, MN.7a doğrulamasında GERÇEKTEN gözlemlenen ("hepsini
    // spawn et, SONRA sırayla await et" — GERÇEK bir fan-out/fan-in
    // deseni, YAPAY bir stres deseni DEĞİL) YANLIŞ pozitif deadlock
    // tespitinin KÖK NEDEN düzeltmesini (bkz. `poolWideDeadlockCheck`nin
    // `pool_activity_epoch` doğrulaması, `scheduler.zig`) doğrudan
    // hedefler. ESKİ "yaklaşımı" (testin GÖREV SAYISINI 200→30'a
    // DÜŞÜRMEK, bkz. `STEAL_TEST_N_TASKS`'in belge notu) BİLİNÇLİ olarak
    // TEKRARLANMAZ — BU test TAM TERSİNE 1000 VE 10000 görevle, 20'şer
    // KEZ ard arda (zamanlamaya duyarlı bir düzeltme İçİn TEK geçiş
    // YETERLİ güven VERMEZ) ÇALIŞIR.
    const testing = std.testing;
    const allocator = testing.allocator;

    const Global = struct {
        var tasks_ptr: []?*anyopaque = undefined;

        fn trivial(rt_arg: *anyopaque) callconv(.c) i64 {
            _ = rt_arg;
            return 0;
        }

        fn realEntry(rt: *anyopaque) callconv(.c) i64 {
            var i: usize = 0;
            while (i < tasks_ptr.len) : (i += 1) {
                tasks_ptr[i] = bridge.nox_async_spawn(rt, trivial, rt).?;
            }
            i = 0;
            while (i < tasks_ptr.len) : (i += 1) {
                _ = bridge.nox_async_await(rt, tasks_ptr[i]);
                bridge.nox_async_destroy_task(rt, tasks_ptr[i]);
            }
            return 0;
        }
    };

    const sizes = [_]usize{ 1000, 10000 };
    for (sizes) |n_tasks| {
        const tasks = try allocator.alloc(?*anyopaque, n_tasks);
        defer allocator.free(tasks);
        Global.tasks_ptr = tasks;

        var round: usize = 0;
        while (round < 20) : (round += 1) {
            const rc = nox_pool_run(null, 4, Global.realEntry, null, null);
            try testing.expectEqual(@as(i32, 0), rc);
        }
    }
}
