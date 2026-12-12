//! Nox Katman 1 (ASAP) çalışma zamanı ayırıcısı — AGENTS.md §8.
//!
//! İlke #6 (Değişmez): "Global/gizli mutable state yasak. Runtime,
//! allocator'ları her zaman açıkça parametre olarak alır." Derlenmiş bir Nox
//! programı, `nox_runtime_init` ile başlangıçta oluşturulan opak bir bağlamı
//! (`rt`) her fonksiyon çağrısına AÇIKÇA taşır (bkz. compiler/codegen_qbe).
//! Bu bir "gizli global" değildir — QBE IR'da her çağrıda görünür bir
//! parametre olarak geçirilir; runtime'ın kendisi hiçbir statik/global
//! değişken tutmaz.
//!
//! v0.1 kapsamı: yalnızca Katman 1 (ASAP) — tahsis + doğrudan serbest bırakma.
//! Katman 2 (ARC retain/release) ve Katman 3 (döngü çözücü) sonraki bir fazda
//! eklenecektir (bkz. nox-teknik-spesifikasyon.md §3.5).
//!
//! **Backing allocator, build moduna göre KOŞULLU (bkz. Faz 16 — benchmark
//! suite'e Python karşılaştırması eklenirken bulundu):** Debug modunda
//! `std.heap.DebugAllocator` kullanılır (sızıntı tespiti + `zig build test`in
//! dayandığı güvenlik ağı — bkz. tests/golden, 4 gerçek hata bu sayede
//! yakalanmıştı). Ama `DebugAllocator`, `safety` bayrağından BAĞIMSIZ olarak,
//! yüksek hacimli tahsis/serbest-bırakma döngülerinde (ör. bir döngüde
//! tekrar tekrar `list[T]` inşa etmek) `mmap`/`munmap` ağırlıklı, TAMAMEN
//! yapay bir yavaşlığa yol açıyor — ölçüldü: 5 milyon liste tahsisi/serbest
//! bırakması DebugAllocator ile ~12s (çoğu system time), Zig'in üretim
//! kalitesindeki `std.heap.smp_allocator`ıyla ~0.1s. Bu, gerçek dil/codegen
//! performansını YANSITMAYAN, salt ayırıcı seçimine ait bir farktır. Bu
//! yüzden Release modlarında (`ReleaseFast`/`ReleaseSafe`/`ReleaseSmall`)
//! `smp_allocator`a geçilir — sızıntı tespiti o modlarda YAPILMAZ (hız
//! ölçümü/karşılaştırma içindir; doğruluk/sızıntı güvenliği Debug modundaki
//! `zig build test`in kendisiyle zaten sürekli doğrulanır).

const std = @import("std");
const atomic_compat = @import("../async_rt/atomic_compat.zig");
const slot_stat = @import("../async_rt/slot_stat.zig");
const thread_spawn = @import("../async_rt/thread_spawn.zig");
const builtin = @import("builtin");
/// GG.23 (bkz. plan dosyası "fiber-stack sertleştirmesi"): `nox_runtime_
/// deinit`in süreç-çapında ölçülen fiber-stack yüksek-su-işaretini
/// yazdırabilmesi İçİn — `cycle_detector.zig`nin `self_pipe.zig`yi AYNI
/// yönde (`runtime/alloc/`den `runtime/async_rt/`e) import ETMESİYLE AYNI
/// gerekçe, SORUNSUZ (`fiber.zig`nin KENDİSİ SIFIR-bağımlılıklı, `asap.
/// zig`ye/`alloc/`e HİÇ BAKMIYOR — TERSİ yön YASAK olurdu, BU DEĞİL).
const fiber_mod = @import("../async_rt/fiber.zig");
/// Faz F.0.3 (bkz. plan dosyası "Panik/tanı çıktısı enjeksiyonu"): sızıntı
/// raporunun (aşağıdaki `nox_runtime_deinit`) enjekte edilebilir bir "diag
/// sink" üzerinden yazdırılabilmesi İçİn — sıfır-bağımlılıklı bir yaprak
/// dosya, döngüsel bağımlılık riski YOK.
const diag_sink = @import("diag_sink");
const abi_layout = @import("abi_layout");

/// Faz F.0.7 (bkz. plan dosyası "Kritik düzeltme #3"in çözümü): `nox_
/// runtime_init`in (argümansız, hosted-özel giriş noktası) `std.heap.
/// page_allocator` bağımlılığını gate'lemek İçİn.
const is_freestanding = builtin.os.tag == .freestanding or builtin.os.tag == .other;

/// Faz F.0.7: freestanding'de Debug modunda BİLE `std.heap.DebugAllocator`
/// (İÇSEL olarak `page_size_max` GEREKTİREN bir `Config` varsayılanı
/// taşır, GERÇEK bir `zig build-obj -Doptimize=Debug` denemesiyle
/// KANITLANDI) KULLANILAMAZ — freestanding'in KENDİSİ zaten leak-checking
/// İçİn bir OS/mmap katmanına SAHİP DEĞİLDİR, bu YÜZDEN `debug_gpa`
/// (aşağıya bkz.) freestanding'de HER ZAMAN `void`e düşürülür (hosted
/// davranış — `is_freestanding` HER ZAMAN `false` OLDUĞUNDAN — SIFIR
/// etkilenir).
/// İş parçacıklı wasm32'de (ADR-015) `DebugAllocator` Zig 0.16'nın bozuk `Io.Threaded` futex yolunu çeker; orada kullanılmaz.
const use_debug_allocator = builtin.mode == .Debug and !is_freestanding and !(builtin.cpu.arch.isWasm() and !builtin.single_threaded);

/// Faz F.0.7 — KRİTİK bulgu: `std.heap.page_allocator`/`smp_allocator`
/// (İKİSİ de İÇSEL olarak `std.heap.pageSize()`e bağımlı) bir struct
/// ALANININ SADECE VARSAYILAN DEĞERİ olarak BİLE kullanılamaz — Zig,
/// `Allocator.VTable`nin fonksiyon-işaretçisi alanlarını (`.alloc`/
/// `.resize`/`.remap`/`.free`) doldururken HER BİRİNİN ADRESİNİ (dolayısıyla
/// TAM GÖVDESİNİ, sadece imzasını DEĞİL) semantik olarak analiz eder —
/// `RuntimeState` TİPİ (asap.zig'in HER YERİNDE, `@ptrCast` İLE) referans
/// alındığı ANDA `bootstrap_allocator`/`injected_allocator`nin VARSAYILAN
/// DEĞERİ de HESAPLANIR, bu da `PageAllocator.free`nin GÖVDESİNİ (`unmap`→
/// `pageSize()`→`page_size_max`, freestanding'de @compileError) ZORLAR —
/// GERÇEK bir `zig build-obj` denemesiyle KANITLANDI. Çözüm: freestanding'de
/// (host HER ZAMAN `nox_runtime_init_with_allocator`i KENDİ allocator'ıyla
/// çağıracağından, bkz. `nox_runtime_init`in belge notu) BU VARSAYILANLAR
/// ASLA GERÇEKTEN ÇAĞRILMAYACAK — SADECE derlenebilir, "asla çağrılmaması
/// GEREKEN" bir sahte vtable sağlanır.
fn freestandingUnreachableAlloc(ctx: *anyopaque, len: usize, alignment: std.mem.Alignment, ret_addr: usize) ?[*]u8 {
    _ = ctx;
    _ = len;
    _ = alignment;
    _ = ret_addr;
    @panic("freestanding: the default bootstrap/injected allocator must not be called (use nox_runtime_init_with_allocator)");
}
fn freestandingUnreachableResize(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) bool {
    _ = ctx;
    _ = memory;
    _ = alignment;
    _ = new_len;
    _ = ret_addr;
    return false;
}
fn freestandingUnreachableRemap(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) ?[*]u8 {
    _ = ctx;
    _ = memory;
    _ = alignment;
    _ = new_len;
    _ = ret_addr;
    return null;
}
fn freestandingUnreachableFree(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, ret_addr: usize) void {
    _ = ctx;
    _ = memory;
    _ = alignment;
    _ = ret_addr;
}
const freestanding_unreachable_vtable: std.mem.Allocator.VTable = .{
    .alloc = freestandingUnreachableAlloc,
    .resize = freestandingUnreachableResize,
    .remap = freestandingUnreachableRemap,
    .free = freestandingUnreachableFree,
};
const freestanding_unreachable_allocator: std.mem.Allocator = .{ .ptr = undefined, .vtable = &freestanding_unreachable_vtable };

/// Faz X.3 (bkz. docs/uretim-hazirlik-analizi.md — "ARC atomikliği/cross-
/// thread invariant'ını YA gerçek atomiklerle YA DA derleme-zamanı bir
/// assertion'la RESMİLEŞTİR"). `builtin.mode == .Debug`de AKTİF —
/// `use_debug_allocator`/`arc.zig`nin `use_pool`u İLE AYNI "Debug =
/// TAM güvenlik ağı, Release = TAM hız" ilkesi.
/// Faz F.0.7: `use_debug_allocator`nin AYNI gerekçesiyle freestanding'de
/// (Debug modunda BİLE) KAPALI — `arcOwnerThreadOk`nin `std.Thread.
/// getCurrentId()` çağrısı freestanding'de HİÇ ÇAĞRILAMAZ (GERÇEK bir
/// `zig build-obj -target aarch64-freestanding-none` denemesiyle
/// KANITLANDI), VE OS iş parçacığı KAVRAMI OLMAYAN freestanding'de bu
/// kontrolün ZATEN hiçbir ANLAMI YOK.
const debug_thread_check = builtin.mode == .Debug and !is_freestanding;

/// Faz S.3: `runtime/alloc/cycle_detector.zig`de TANIMLI/`export`lu —
/// `asap.zig`nin O dosyayı IMPORT ETMEDEN (döngüsel bağımlılık kurmadan)
/// çağırabilmesi İÇİN düz bir `extern fn` bildirimi (bkz. `cycle_gc`in
/// belge notu). Her ikisi de `runtime/lib.zig` aracılığıyla AYNI `noxrt`
/// nesnesine derlendiğinden, LİNKER bu referansı normal şekilde çözer.
extern fn nox_cycle_deinit(rt: ?*anyopaque) callconv(.c) void;
/// AYNI gerekçe — `nox_runtime_deinit`, PROGRAM SONUNDA HENÜZ tahsis-baskısı
/// eşiğini AŞMAMIŞ (bkz. `nox_cycle_possible_root`in belge notu) "olası
/// kök" durumundaki döngüleri KAÇIRMAMAK için `nox_cycle_deinit`DEN ÖNCE
/// SON bir kez `nox_cycle_collect` çağırır — aksi halde KÜÇÜK, kısa ömürlü
/// programlardaki (ör. testler) döngüler eşiğe HİÇ ULAŞMADAN sessizce
/// sızardı.
extern fn nox_cycle_collect(rt: ?*anyopaque) callconv(.c) void;
/// Faz F.0.2'nin KENDİ testi İçİn (bkz. aşağıdaki "enjekte edilen bir
/// allocator..." testi) — AYNI `extern fn` gerekçesi: `runtime/alloc/
/// lowlevel.zig` `asap.zig`yi import EDİYOR, TERSİ yön (asap.zig'in
/// lowlevel.zig'i import etmesi) döngüsel bağımlılık KURARDI.
extern fn nox_arena_create(rt: ?*anyopaque) callconv(.c) ?*anyopaque;
extern fn nox_arena_alloc(arena_ptr: ?*anyopaque, size: usize) callconv(.c) ?*anyopaque;
extern fn nox_arena_destroy(rt: ?*anyopaque, arena_ptr: ?*anyopaque) callconv(.c) void;
/// Faz F.0.2 (bkz. `lowlevel.zig`nin `nox_arena_pool_drain`inin belge notu):
/// `nox_runtime_deinit`in `debug_gpa.deinit()`DEN ÖNCE çağırdığı, Release
/// modunun arena-havuzunda KALAN (HİÇ yeniden kullanılmadan runtime'ın
/// KENDİSİ sona eren) `ArenaHandle`leri TOPLU serbest bırakan fonksiyon.
extern fn nox_arena_pool_drain(rt: ?*anyopaque) callconv(.c) void;
/// Release modunda havuzlanan serbest ARC bloklarını bırakır (bkz. `arc.zig`nin `nox_rc_pool_drain`i).
extern fn nox_rc_pool_drain(rt: ?*anyopaque) callconv(.c) void;

/// ARC nesneleri (bkz. `runtime/alloc/arc.zig`) için sabit büyüklük-sınıflı
/// serbest liste havuzunun sınıf sayısı — performans fazında (benchmark
/// darboğaz denetimi, `oop_arc_churn`in profillenmesiyle bulundu: örneklerin
/// ~%45'i `smp_allocator`ın kendi tahsis/serbest bırakma overhead'indeydi)
/// eklendi. Havuz yalnızca `arc.zig`'in kendi `use_pool` sabitiyle Release
/// modlarında AKTİFTİR — bu alanlar Debug modunda da (basitlik için KOŞULSUZ
/// tip) var olsa da hiç DOKUNULMAZ: her tahsis/serbest bırakma DOĞRUDAN
/// `DebugAllocator`a gider, tam güvenlik ağı (bkz. modül üstü not) KORUNUR.
pub const POOL_NUM_CLASSES = 10;
pub const PoolNode = struct { next: ?*PoolNode };

/// Faz MN.10: `RuntimeState.pool_free_lists`in TEK bir worker'a AİT
/// satırı — `align(std.atomic.cache_line)` (platform başına doğru sabit)
/// BİLİNÇLİ: `POOL_NUM_CLASSES * @sizeOf(?*PoolNode)` (80 bayt, 64-bit'te)
/// TEK bir 64 baytlık cache line'A SIĞMAZ — hizalama OLMADAN komşu
/// worker'ların satırları bir cache line PAYLAŞABİLİR, bu da (satırlar
/// arası HİÇBİR mantıksal veri yarışı OLMASA BİLE) yüksek-frekanslı eş
/// zamanlı erişimde (ör. JSON decode/encode, İSTEK BAŞINA ONLARCA KEZ
/// dokunulur) donanım seviyesinde MESI cache-line "ping-pong"a yol AÇAR.
pub const PoolFreeListRow = struct {
    classes: [POOL_NUM_CLASSES]?*PoolNode align(std.atomic.cache_line) = @splat(null),
    /// v2.9.7 (F4.4): bu satırın küçük sınıflar için ayırdığı dilimler (`arc.zig` `slabRefill`); `nox_rc_pool_drain` toptan bırakır.
    slabs: ?*PoolNode = null,
};

/// Faz MN.3b: bir `RuntimeState` havuzunun (bkz. proje planı "Worker
/// soyutlaması") destekleyebileceği ÜST worker sınırı — TEK kaynak,
/// `OwnerPool.MAX_MEMBERS` (Faz MN.1) VE `RuntimeState.globals_blocks`
/// (aşağıya bkz.) İKİSİ de BUNU kullanır (AYNI "bir havuzun üst sınırı"
/// kavramının İKİ AYRI sihirli sayıya SÜRÜKLENMESİNİ ÖNLER).
pub const MAX_POOL_WORKERS = 64;

/// Faz MN.1: `RuntimeState.arc_owner_pool`in DEPOLAMASI — bkz. onun belge
/// notu. `MAX_MEMBERS`, gelecekteki bir worker havuzunun ÜST sınırıdır
/// (dinamik ayırma GEREKTİRMEYECEK kadar KÜÇÜK/sabit); `capacity`,
/// `members`in KAÇ İNDEKSİNİN GEÇERLİ sayılacağını (`MAX_MEMBERS`e KADAR)
/// belirler — varsayılan 1, Faz X.3'ün ORİJİNAL "tek sahip" semantiğidir.
pub const OwnerPool = struct {
    pub const MAX_MEMBERS = MAX_POOL_WORKERS;
    members: [MAX_MEMBERS]thread_spawn.Id = undefined,
    count: usize = 0,
    capacity: usize = 1,
};

/// Faz MN.3b: `runtime/async_rt/thread_channel.zig`nin `ThreadChannel`ı
/// İçİn yazılmış CAS-tabanlı spin-kilidin BURAYA taşınmış TEK doğruluk
/// kaynağı hali (Faz P1.2'nin AYNI ilkesi) — `RuntimeState`nin senkronize
/// alanları (`arena_pool_lock`/`cycle_gc_lock`, aşağıya bkz. — Faz MN.10'DAN
/// İTİBAREN `pool_free_lists_lock` ARTIK YOK, bkz. `pool_free_lists`in
/// KENDİ belge notu) VE `ThreadChannel`nin KENDİSİ artık AYNI bu tipi
/// paylaşır. `std.Thread.Mutex` bu Zig sürümünde YOK
/// (`std.Io.Mutex`, kilit alma İçİn bir `Io` arayüzü İSTER — genel
/// amaçlı bir OS-iş-parçacığı kilidi DEĞİL).
///
/// Faz MN.4/5.8: GERÇEK tanım `runtime/async_rt/spinlock.zig`ye TAŞINDI
/// (bkz. onun belge notu — `scheduler.zig`nin BUNU `../alloc/asap.zig`
/// ÜZERİNDEN İTHAL ETMESİ, `fiber.zig`/`scheduler.zig`/`channel.zig`/
/// `io.zig`nin BİLİNÇLİ "runtime/alloc/den BAĞIMSIZ" sınırını KIRIYORDU)
/// — BURADA SADECE YENİDEN DIŞA AÇILIR, TÜM mevcut `asap.SpinLock`
/// kullanım siteleri (`thread_channel.zig`, aşağıdaki `*_lock` alanları)
/// SIFIR değişiklik GÖRÜR.
pub const SpinLock = @import("../async_rt/spinlock.zig").SpinLock;

pub const debug_gpa_config: std.heap.DebugAllocatorConfig = .{
    // Windows x64'te QBE backend'i SEH (.pdata/.xdata) yığın çözme tabloları
    // ÜRETMEZ — `stack_trace_frames > 0` (varsayılan 6) iken her tahsis/serbest
    // bırakmada `DebugAllocator`'ın çağırdığı `captureCurrentStackTrace`
    // (`RtlVirtualUnwind`), QBE yığın çerçevelerine ulaştığında yaprak fonksiyon
    // varsayıp gölge alandaki çöpü dönüş adresi okur ve `ntdll!RtlpUnwindPrologue`
    // içinde 0xC0000005 ile çöker (Faz QBE-Win). Çerçeve izleme 0 yapılarak
    // sızıntı/UAF/çift-serbest güvenlik denetimleri (.safety = true) TAMAMEN
    // KORUNURKEN Windows'ta yığın-yürütme çökmesi önlenir.
    .stack_trace_frames = if (builtin.os.tag == .windows) 0 else switch (builtin.mode) {
        .Debug => if (std.debug.sys_can_stack_trace) diag_sink.trace_frames else 0,
        else => 0,
    },
};

/// v2.1.81: derleyicinin satır içi okuduğu sabit yerleşimli "sıcak" çalışma zamanı durumu (bkz. `abi_layout.RT_HOT_SIZE`). `RuntimeState`in
/// `rt - RT_HOT_SIZE` adresindeki komşusudur; alan sırası `extern` olduğundan sabittir.
/// `pending_exception` / `pending_exception_line`: fiber DIŞINDA (senkron üst-düzey kod) çalışan `nox_raise`/`nox_exception_*` çağrılarının
/// deposu (fiber İÇİNDE `Fiber.pending_exception`; bkz. `runtime/errors/handle.zig` `pendingException`). `fiber_ever_active`: BU süreçte
/// `nox_async_init` en az bir kez çağrıldı mı (`bridge.currentFiber()` threadlocal okumasını async kullanmayan programlarda atlamak için;
/// program-sırası garantisiyle güvenli) — derleyicinin satır içi istisna denetimi de bunu okur.
pub const HotState = extern struct {
    pending_exception: ?*anyopaque = null,
    pending_exception_line: i64 = 0,
    fiber_ever_active: u8 = 0,
    _pad0: [7]u8 = @splat(0),
    /// `dict.zig` `hashSeed`inin ilklenmiş tohumunun aynası (0 = ilklenmedi); derleyici `int` karmasını satır içi hesaplamak için okur.
    hash_seed: u64 = 0,
    /// B1/I4: slot 0 havuz serbest-liste satırının adresi (derleyicinin satır içi sınıf tahsisi/serbest bırakması için) ve satır içi yolun AÇIK bayrağı (0 = kapalı: sıfırlanmış/eski çalışma zamanı nesneleri güvenli tarafta kalır). Bkz. `refreshFastAlloc`.
    pool_row0: ?*anyopaque = null,
    fast_alloc_on: u64 = 0,
    _pad: [16]u8 = @splat(0),
};

comptime {
    std.debug.assert(@sizeOf(HotState) == abi_layout.RT_HOT_SIZE);
    std.debug.assert(@offsetOf(HotState, "pending_exception") == 0);
    std.debug.assert(@offsetOf(HotState, "fiber_ever_active") == abi_layout.RT_HOT_PENDING_BACK - abi_layout.RT_HOT_FIBER_FLAG_BACK);
    // Faz 9.10: derleyicinin satır içi kullandığı HER alan ofseti, boyut ve hizalama derleme zamanında doğrulanır (sıcak blok `rt`nin hemen öncesindedir: `rt - RT_HOT_SIZE`).
    std.debug.assert(@offsetOf(HotState, "pending_exception_line") == abi_layout.RT_HOT_PENDING_BACK - abi_layout.RT_HOT_LINE_BACK);
    std.debug.assert(@offsetOf(HotState, "hash_seed") == abi_layout.RT_HOT_PENDING_BACK - abi_layout.RT_HOT_HASH_SEED_BACK);
    std.debug.assert(@offsetOf(HotState, "pool_row0") == abi_layout.RT_HOT_PENDING_BACK - abi_layout.RT_HOT_POOL_ROW_BACK);
    std.debug.assert(@offsetOf(HotState, "fast_alloc_on") == abi_layout.RT_HOT_PENDING_BACK - abi_layout.RT_HOT_FAST_OFF_BACK);
    std.debug.assert(abi_layout.POOL_NUM_CLASSES == POOL_NUM_CLASSES);
    std.debug.assert(abi_layout.RT_HOT_SIZE % @alignOf(HotState) == 0); // `rt - RT_HOT_SIZE` her hedefte (32/64 bit) HotState hizalamasını korur
    std.debug.assert(abi_layout.RT_HOT_PENDING_BACK == abi_layout.RT_HOT_SIZE); // blok başı = rt - RT_HOT_SIZE = bekleyen istisna işaretçisi
}

pub const RuntimeState = struct {
    /// Sıcak blok: `rt - RT_HOT_SIZE` (bkz. `HotState`).
    pub inline fn hot(self: *RuntimeState) *HotState {
        return @ptrFromInt(@intFromPtr(self) - abi_layout.RT_HOT_SIZE);
    }

    debug_gpa: if (use_debug_allocator) std.heap.DebugAllocator(debug_gpa_config) else void,
    /// Faz F.0.2 (bkz. plan dosyası "Allocator enjeksiyonu") — `RuntimeState`in
    /// KENDİ bootstrap tahsisinde (`backing.create(RuntimeState)`) KULLANILAN
    /// allocator — `nox_runtime_deinit`in SON `destroy(state)` çağrısı BUNU
    /// KULLANIR. VARSAYILAN (`nox_runtime_init()`nin argümansız çağrısı)
    /// KOŞULSUZ `page_allocator`dır (Debug/Release FARK ETMEKSİZİN) — bu,
    /// F.0.2-ÖNCESİ davranışla BİREBİR AYNI VE KRİTİK bir geriye-dönük-
    /// uyumluluk gereksinimi: BAZI çağıranlar (ör. `cycle_detector.zig`nin
    /// `deinitRuntimeExpectNoLeak`ı, `async_rt/bridge.zig`nin İÇ testleri)
    /// `nox_runtime_deinit`i HİÇ ÇAĞIRMADAN `std.heap.page_allocator.
    /// destroy(state)`ı DOĞRUDAN çağırıyor — BU turda break→red→fix
    /// İLE GERÇEKTEN BULUNAN bir tuzak: `injected_allocator`YLA (aşağıya
    /// bkz. — Release modunda `smp_allocator`) AYNI alanı PAYLAŞTIRMAK
    /// (yani argümansız çağrıda BİLE bootstrap'ı `smp_allocator`a
    /// KAYDIRMAK) bu ÇAĞIRANLARIN manuel `page_allocator.destroy`sini
    /// GERÇEK bir allocator-uyumsuzluğuna (SEGV) DÖNÜŞTÜRÜRDÜ. `nox_
    /// runtime_init_with_allocator`in KENDİ çağıranı İSE (`nox_runtime_
    /// deinit`i DOĞRU şekilde ÇAĞIRDIĞI SÜRECE) `backing`i BOTH alana
    /// EŞİT olarak AYARLATABİLİR (GERÇEK, birleşik enjeksiyon).
    bootstrap_allocator: std.mem.Allocator = if (is_freestanding) freestanding_unreachable_allocator else std.heap.page_allocator,
    /// Faz F.0.2: Release modunda `.allocator()`'ın DÖNDÜRDÜĞÜ değer —
    /// Debug modunda KULLANILMAZ (orada `.allocator()` HÂLÂ `debug_gpa.
    /// allocator()`ı döner, leak-checking KORUNUR — AMA `debug_gpa.
    /// backing_allocator` da `nox_runtime_init_with_allocator` ÇAĞRILDIYSA
    /// enjekte edilen değere ayarlanır, enjekte edilen bir allocator Debug
    /// modunda bile "arkada" çalışmaya devam eder). VARSAYILAN (`nox_
    /// runtime_init()`nin argümansız çağrısı) BUGÜNKÜ davranışı BİREBİR
    /// KORUR: Debug'da `page_allocator` (KULLANILMAZ AMA `debug_gpa`nın
    /// KENDİ `.init` varsayılanıyla TUTARLI), Release'de `smp_allocator`
    /// (`nox_alloc`/dict/arena/vb.nin KULLANDIĞI, ~120x hız kazanımı
    /// SAĞLAYAN değer — bkz. modül üstü not).
    injected_allocator: std.mem.Allocator = if (is_freestanding) freestanding_unreachable_allocator else if (use_debug_allocator) std.heap.page_allocator else if (builtin.cpu.arch.isWasm()) std.heap.page_allocator else std.heap.smp_allocator,
    /// UR-008: bu çalışma zamanını sahiplenen `NoxHostContext` (`runtime/host.zig`; null = host bağlamı yok). `--host-abi` adaptörlerinin `nox_hv_*` ilkelleri `with_rt` ile gelen `rt`den bağlamı buradan bulur
    /// (iş parçacığı-yerel/global durum yok; her bağlamın KENDİ `RuntimeState`i vardır).
    host_ctx: ?*anyopaque = null,
    /// Faz MN.10 (bkz. profillenmiş kanıt — Aether'in HTTP+JSON `wrk`
    /// ölçümü, "8 worker 1 worker'dan YAVAŞ" ters ölçekleme): TEK
    /// paylaşılan diziden (Faz MN.3b'nin ORİJİNAL şekli, `pool_free_
    /// lists_lock: SpinLock` İLE korunan `[POOL_NUM_CLASSES]?*PoolNode`)
    /// worker-slotlu bir diziye genişletildi — `globals_blocks`İLE
    /// (aşağıya bkz.) BİREBİR AYNI desen/gerekçe: HER worker KENDİ
    /// satırına `asap.currentWorkerSlot()` İLE erişir, kilit YOK (`nox_
    /// rc_free_payload` HER ZAMAN o ANDA referansı BIRAKAN fiber'ı
    /// ÇALIŞTIRAN OS iş parçacığında çalışır — nesneyi TAHSİS EDEN iş
    /// parçacığı OLMAK ZORUNDA DEĞİL [work-stealing İLE göç edebilir],
    /// AMA bu SORUN DEĞİL: o ANDA `currentWorkerSlot()` O ANKİ iş
    /// parçacığının KENDİ slotunu doğru tanımlar, SADECE O iş parçacığı
    /// O slotun satırına DOKUNUR — hiçbir slot İKİ FARKLI iş parçacığı
    /// TARAFINDAN AYNI ANDA mutasyona UĞRAMAZ).
    ///
    /// **BU, MN.3b'nin "her zaman aktif, TEK kilitli kod yolu" ilkesinden
    /// SAPMA DEĞİL, PROFİLLENMİŞ kanıtla YÖNLENDİRİLEN, DAR kapsamlı bir
    /// istisnadır** — MN.3b'nin O ZAMANKİ varsayımı ("çekişmesiz bir
    /// `cmpxchgWeak` ÇOK UCUZDUR") GERÇEK, profillenmiş bir yük HENÜZ
    /// YOKKEN makuldü; ŞİMDİ (`nox.json.decode`/`encode` GİBİ tahsis-
    /// yoğun bir HTTP handler'ın 8 paylaşılan worker'DA 1 worker'DAN
    /// DAHA YAVAŞ olduğu ÖLÇÜLDÜ — kilit çekişmeli HİÇ de ucuz DEĞİLDİ)
    /// kanıt VAR, bu YÜZDEN SADECE BU alanda `globals_blocks`nin ZATEN
    /// kanıtlanmış worker-slotlu deseni tekrar KULLANILDI. **Kabul
    /// edilen v1 ödünleşimi:** bir fiber worker A'da tahsis edip work-
    /// stealing İLE worker B'ye GÖÇTÜKTEN SONRA serbest bırakırsa,
    /// serbest bırakılan blok worker B'nin YEREL listesine GİDER —
    /// worker'lar arası bellek DAĞILIMI zamanla DENGESİZ OLABİLİR
    /// (SIZINTI DEĞİL, sadece yeniden-kullanım YERELLİĞİ optimal
    /// OLMAYABİLİR); GERÇEK çapraz-worker yeniden-dengeleme (tcmalloc-
    /// tarzı merkezi taşma havuzu) BİLİNÇLİ olarak ERTELENDİ ("ölçülmeden
    /// mimari EKLEME" ilkesiyle TUTARLI — HTTP/JSON İçİn bu risk SIFIRDIR,
    /// bkz. AŞAĞIDAKİ not). `arena_pool_lock`/`cycle_gc_lock` (AŞAĞIDA)
    /// AYRI kaynakları koruyan AYRI kilitlerdir, HİÇBİR profillenmiş
    /// kanıt bunları İŞARET ETMİYOR, DOKUNULMADI.
    ///
    /// HTTP/JSON İçİn (bu değişikliği TETİKLEYEN yük) göç riski SIFIRDIR:
    /// `checker.zig`nin `validateHttpHandler`ı `handle`in `async def`
    /// OLAMAYACAĞINI ZORUNLU kılar — bağlantı handler'ı SENKRONDUR,
    /// HİÇBİR `await` NOKTASI TAŞIMAZ, bu YÜZDEN BİR isteğin TAMAMI
    /// (JSON decode+encode DAHİL) HER ZAMAN AYNI worker'da çalışır.
    ///
    /// Faz [YENİ] (bkz. plan dosyası "RuntimeState'in 80x büyümesini
    /// düzeltme"): eskiden `[MAX_POOL_WORKERS]PoolFreeListRow` (64×128
    /// bayt = 8192 bayt, `RuntimeState`nin toplam boyutunun ~%85'i —
    /// HAVUZSUZ, tek-worker'lı bir programda BİLE gömülüydü). Slot 0
    /// (HAVUZLU/HAVUZSUZ FARK ETMEKSİZİN HER ZAMAN kullanılan) ARTIK
    /// BURADA, inline; slot 1..MAX_POOL_WORKERS-1 SADECE bir `WorkerPool`
    /// GERÇEKTEN kurulduğunda tahsis edilen `pool_ext`e taşındı (bkz.
    /// `poolFreeListsRow`).
    pool_free_lists_slot0: PoolFreeListRow = .{},
    /// GG.24 (bkz. plan dosyası "genClassRelease'in özyineleme derinliği
    /// sertleştirmesi"): `arc.zig`nin derinlik-eşiği release worklist'i —
    /// `pool_free_lists_slot0` İLE AYNI gerekçeyle BURADA (RuntimeState'in
    /// KENDİSİNDE, `poolSlotFor`nin AYNI slot-BAŞINA hiç-kilit-gerekmeyen
    /// deseniyle) — Zig `threadlocal var` OLARAK tanımlanan İLK sürüm,
    /// `oop_arc_churn` benchmark'ında GERÇEK bir ~2x YAVAŞLAMA gösterdi
    /// (`otool -tV` İLE doğrulandı: macOS'un TLV thunk'ı, `rs = releaseState()`
    /// İLE "TEK KEZ" alınmış bir POINTER olsa BİLE, HER `rs.field` erişiminde
    /// AYRI bir thunk-çağrısı ÜRETİYORDU — Zig/LLVM BUNU CSE ETMİYOR).
    /// `RuntimeState`nin (ZATEN `rt` PARAMETRESİ olarak elde bulunan) bir
    /// ALANI olarak taşımak SIFIR TLV maliyeti getirir (SIRADAN bir bellek
    /// yükü).
    release_state_slot0: ReleaseState = .{},
    /// Dil stabilizasyonu fazı §M.7: `lowlevel` arena TUTAMAÇLARININ (bkz.
    /// `runtime/alloc/lowlevel.zig`, `ArenaHandle`) LIFO serbest liste BAŞI
    /// — `pool_free_lists`in AYNI Release-only prensibi (`lowlevel.zig`nin
    /// KENDİ `use_pool`u), ama TEK bir boyut sınıfı YETERLİ olduğundan
    /// (`ArenaHandle` HER ZAMAN AYNI boyutta) `pool_free_lists`in çok-
    /// sınıflı dizisi YERİNE tek bir OPAK işaretçi — `lowlevel.zig`
    /// `ArenaHandle`nin KENDİSİNE `next: ?*ArenaHandle` alanı ekleyip BU
    /// alanı `@ptrCast` ile güçlü tipe çevirir (asap.zig↔lowlevel.zig
    /// arasında DAİRESEL import GEREKMEZ, tıpkı `PoolNode`nin arc.zig
    /// tarafından KULLANILMASI gibi).
    arena_pool: ?*anyopaque = null,
    /// Faz MN.3b: `arena_pool`un push/pop'unu (bkz. `lowlevel.zig`nin
    /// `nox_arena_create`/`nox_arena_destroy`ı) korur — `pool_free_lists_
    /// lock`la AYNI "her zaman aktif" gerekçesi.
    arena_pool_lock: SpinLock = .{},
    /// v2.1.60: büyük (>= `LARGE_CACHE_MIN`) bloklar için TAM-EŞİT-boyutlu küçük önbellek (yalnızca Release, bkz. `use_large_cache`). `mmap`/`munmap` + sayfa hatası maliyetini (1 MB'lık dize
    /// birleştirmesi başına ~0.2 ms) ortadan kaldırır. Boyut eşleşmesi TAM olduğundan ayırıcı sözleşmesi (`free` ile `alloc` boyutu aynı) korunur.
    large_cache_lock: SpinLock = .{},
    large_cache_ptr: [LARGE_CACHE_SLOTS]?[*]u8 = @splat(null),
    large_cache_len: [LARGE_CACHE_SLOTS]usize = @splat(0),
    large_cache_next: usize = 0,
    /// P1.4 (GPT-6, v2.2.26): bayt farkında döngü-toplama baskısı. `gc_large_bytes`: canlı büyük blokların (>= `LARGE_CACHE_MIN`) net bayt sayısı — YALNIZCA büyük tahsis/serbest bırakma
    /// yavaş yollarında güncellenir (küçük nesne tahsisine/retain/release'e/üretilen koda hiçbir komut eklemez). `gc_pressure_at`: net bayt bu düzeye ulaşınca `gc_pressure` kalkar;
    /// `possible_root` bayrağı zaten kilit altında okuduğu eşik kontrolüne ekler, toplama sonrası `cycle_detector.rearmPressure` bayrağı indirip düzeyi yeniden kurar (verimsizse üstel geri çekilme).
    gc_large_bytes: std.atomic.Value(usize) = .init(0),
    gc_pressure_at: std.atomic.Value(usize) = .init(GC_PRESSURE_BASE),
    gc_pressure: std.atomic.Value(bool) = .init(false),
    /// Faz S.3 (Katman 3, döngü çözücü) — `runtime/alloc/cycle_detector.zig`nin
    /// KENDİ `CycleGc` durumuna opak bir işaretçi (tembel/lazy oluşturulur,
    /// bkz. onun `getGc`si). `arena_pool` İLE AYNI gerekçeyle opak: `asap.zig`
    /// `cycle_detector.zig`yi IMPORT ETMEDEN (döngüsel bağımlılık kurmadan)
    /// bu alanı taşıyabilir — gerçek serbest bırakma `nox_cycle_deinit`e
    /// (aşağıdaki `extern fn` bildirimi, DÜZ bağlama — bkz. `runtime/lib.zig`nin
    /// İKİSİNİ de AYNI `noxrt` nesnesine derlediği) DELEGE edilir.
    cycle_gc: ?*anyopaque = null,
    /// Faz MN.3b: `cycle_gc`ye dokunan TÜM fonksiyonları (`getGc`/`nox_
    /// cycle_possible_root`/`nox_cycle_forget`/`nox_cycle_collect`/`nox_
    /// cycle_deinit`) SERİLEŞTİRİR — AMA **SADECE `CycleGc`nin KENDİ
    /// defter tutma yapılarını (`gc.meta`/`gc.roots`) korur, TAM bir
    /// çözüm DEĞİLDİR.** `nox_cycle_collect`in GERÇEK mark/scan geçişi
    /// (bkz. `cycle_detector.zig`nin `markGray`/`scanBlack`ı) taranan
    /// nesnelerin refcount'unu PLAIN (ATOMİK OLMAYAN) `-=`/`+=` İLE
    /// okur/yazar — bu kilidin KAPSAMI DIŞINDA kalan BAŞKA bir worker'ın
    /// AYNI nesneyi O ANDA ATOMİK `nox_rc_retain`/`nox_rc_predecrement`
    /// İLE dokunmasıyla YARIŞABİLİR. **BU, UYGULAMA SIRASINDA (`runtime/
    /// async_rt/worker_pool.zig`nin eşzamanlı stres testinde) GERÇEKTEN
    /// DENENİP SIGBUS İLE ÇÖKTÜĞÜ DOĞRULANDI** — bu YÜZDEN `worker_pool.
    /// zig`nin KENDİ testi `nox_cycle_collect`i eş zamanlı ÇAĞIRMAZ
    /// (SADECE TÜM worker'lar `join` edildikten SONRA, TEK iş parçacıklı
    /// bağlamda). GERÇEK güvenlik SADECE Faz MN.6'nın (TÜM worker'lar
    /// fiber-yield noktalarında DURDURULDUKTAN SONRA collect çalışır)
    /// kooperatif "dünyayı-durdur" bariyeriyle mümkündür — bu alan ONA
    /// kadar SADECE `CycleGc`nin defter tutmasını (collector-VS-collector
    /// çekişmesini) korumaya YARAR, collector-VS-eşzamanlı-ARC-mutasyonu
    /// riskini ORTADAN KALDIRMAZ.
    cycle_gc_lock: SpinLock = .{},
    /// Faz X.3, Faz MN.1'de HAVUZ-farkındalıklı hale GENİŞLETİLDİ: bu
    /// `rt`nin ARC (Katman 2, bkz. `runtime/alloc/arc.zig`) işlemlerine
    /// dokunmasına İZİN VERİLEN OS iş parçacıklarının KÜÇÜK bir kümesi
    /// (varsayılan KAPASİTE 1 — Faz X.3'ün ORİJİNAL "tek sahip" semantiğiyle
    /// BİREBİR aynı, aşağıdaki `arcOwnerThreadOk` testleri BUNU KANITLAR).
    /// `nox_rc_alloc`/`nox_rc_free_payload` (aşağıdaki `arcOwnerThreadOk`ya
    /// bkz.) HER çağrıda BUNU doğrular. **Nox'un çalışma zamanı ARC
    /// refcount'u (`arc.zig`nin `i64` başlığı) Faz MN.1'DEN İTİBAREN
    /// KOŞULSUZ atomiktir**, `arena_pool`/`cycle_gc` Faz MN.3b'DEN
    /// İTİBAREN KİLİTLERLE korunur (bkz. yukarıdaki `*_lock` alanları —
    /// `pool_free_lists` Faz MN.10'DAN İTİBAREN worker-slotlu, KİLİTSİZ
    /// bir dizi, bkz. onun KENDİ belge notu) — kapasite BİR worker havuzu
    /// (bkz. `runtime/async_rt/worker_pool.zig`) KURULDUĞUNDA `setArcOwnerPoolCapacity`
    /// İLE havuz büyüklüğüne YÜKSELTİLİR, HER worker BİRİNCİ ARC
    /// dokunuşunda KENDİLİĞİNDEN KAYITLI bir üye OLUR.
    arc_owner_pool: if (debug_thread_check) OwnerPool else void =
        if (debug_thread_check) .{} else {},
    /// Aura L4 — `nox.mem.stats()`: ARC bellek sayaçları. `mem_stats_on` kapalıyken (varsayılan) `nox_rc_alloc`/`nox_rc_free_payload`
    /// sıcak yolunda yalnızca bu tek bool okunur; ilk `stats()` çağrısı sayımı başlatır. Sayaçlar atomiktir (M:N işçileri aynı
    /// `RuntimeState`i paylaşır); yalnızca ölçüm sırasında ödenir. Sayılan: mantıksal ARC blokları (`str`/`list`/`dict`/sınıf), havuzdan
    /// yeniden kullanılanlar dahil; ASAP ile yığına/arenaya terfi eden nesneler heap'e hiç girmediğinden sayılmaz.
    mem_stats_on: bool = false,
    /// B1-1 (2.3, `project/b1-arc-asap-analizi-2026-11-17.md`): `NOX_RC_STATS=1` ile ÇALIŞTIRILAN ve `NOX_RC_STATS=1` ile DERLENMİŞ program, satır içi retain/release sayısını heap türüne göre tutar (`nox_rcstat`)
    /// ve çıkışta stderr'e döker. Tanılama aracıdır: kapalıyken (varsayılan) hiçbir maliyet/davranış farkı yoktur. Sayaçlar en-iyi-çaba (atomik değil).
    rcstat_on: bool = false,
    rcstat: [64]u64 = @splat(0),
    /// E0 (bkz. `project/bacon-rajan-e-tasarimi-2026-11-18.md`): `NOX_RC_STATS=1` ile döngü toplama duraklama istatistiği (yalnız `rcstat_on`): [0]=toplama sayısı, [1]=toplam ns, [2]=en uzun ns, [3]=ziyaret edilen düğüm toplamı, [4]=serbest bırakılan toplamı, [5]=paralel yürütülen toplama sayısı, [8+i]=süre < 2^i µs kovası (i=0..23; son kova taşmayı da alır).
    gcstat: [32]u64 = @splat(0),
    mem_allocs: std.atomic.Value(usize) = .init(0),
    mem_frees: std.atomic.Value(usize) = .init(0),
    mem_bytes: std.atomic.Value(usize) = .init(0),
    /// Faz MN.4/5.8: `arcOwnerThreadOk`nin KENDİ "üye mi, DEĞİLSE kaydet"
    /// mantığını korur — **GERÇEK, ÖNCEDEN VAR OLAN bir eşzamanlılık
    /// hatası** (bu görev SIRASINDA, `WorkerPool`nin GERÇEK 4-iş-parçacıklı
    /// stres testinde AMPİRİK olarak yakalandı VE `git stash` İLE
    /// düzeltmeler OLMADAN, TAMAMEN İLİŞKİSİZ bir Zig sürümünde BİLE
    /// TEKRARLANDIĞI doğrulandı — bkz. proje belleği): `arcOwnerThreadOk`
    /// `pool.members[pool.count] = current; pool.count += 1;` yazımını
    /// HİÇBİR kilit OLMADAN yapıyordu — İKİ (VEYA DAHA FAZLA) worker AYNI
    /// ANDA İLK KEZ kayıt OLMAYA çalıştığında (TAM OLARAK bir worker
    /// havuzunun BAŞLANGICINDA olan şey) bu bir veri yarışıydı — kayıp bir
    /// güncelleme `pool.count`u YANLIŞ bırakabilir, DAHA SONRA GERÇEKTEN
    /// KAYITLI bir worker'ın `arcOwnerThreadOk`sinin YANLIŞLIKLA `false`
    /// dönüp `nox_rc_free_payload`nin `std.debug.assert`ini ÇÖKERTMESİNE
    /// yol açabilirdi (GERÇEKTEN GÖZLEMLENDİ). SADECE `debug_thread_check`
    /// AKTİFKEN VAR (Release'de HİÇBİR maliyet — `arc_owner_pool`nun
    /// KENDİSİYLE AYNI koşullu tip deseni).
    arc_owner_pool_lock: if (debug_thread_check) SpinLock else void =
        if (debug_thread_check) .{} else {},
    /// Bulundu (bkz. proje belleği "modül-seviyesi global durum" planı):
    /// derleyicinin ürettiği `$nox_init_globals`in `nox_alloc` İLE ayırıp
    /// `nox_globals_set` İLE buraya yazdığı, programa özgü DÜZ bellek
    /// bloğu — üst-düzey (script top-level) `var_decl`ların DEPOLANDIĞI
    /// yer. `arena_pool`/`cycle_gc` İLE AYNI gerekçeyle OPAK: bu dosya
    /// (runtime) HANGİ Nox programının HANGİ global'leri bildirdiğini
    /// HİÇBİR ZAMAN bilmez/yorumlamaz — bayt-düzeni TAMAMEN derleyicinin
    /// (compiler/codegen_qbe/globals.zig) sahip olduğu bir SÖZLEŞMEDİR,
    /// tıpkı bir sınıf örneğinin alan düzeni gibi.
    ///
    /// **Faz MN.3b: TEKİL alandan `MAX_POOL_WORKERS` uzunluklu bir
    /// DİZİYE genişletildi** — bir worker havuzunda (bkz. `worker_pool.
    /// zig`) N OS iş parçacığı ARTIK TEK bir `RuntimeState`yi
    /// PAYLAŞTIĞINDAN, `globals_block` TEKİL bir alan OLARAK KALSAYDI
    /// TÜM worker'lar YANLIŞLIKLA AYNI globals bloğunu (SON `nox_init_
    /// globals` çağrısı KAZANIR) PAYLAŞIRDI — Nox'ta HENÜZ HİÇBİR
    /// senkronizasyon ilkeli (mutex/atomic) KULLANICI KODUNA AÇIK
    /// OLMADIĞINDAN, BU genuinely-shared mutable global'ları
    /// KORUYAMAYACAKLARI bir veri-yarışı silahı OLURDU — BİLİNÇLİ olarak
    /// REDDEDİLDİ. Bunun yerine HER worker KENDİ `g_worker_slot`una
    /// (aşağıya bkz.) göre dizinin KENDİ HÜCRESİNE erişir — `nox_globals_
    /// get`/`nox_globals_set`in ABI'si (`compiler/codegen_qbe/globals.zig`
    /// tarafından üretilen `$nox_init_globals`/`$nox_deinit_globals`)
    /// DEĞİŞMEZ, SIFIR codegen etkisi. Paylaşımsız (tek-iş-parçacıklı,
    /// BUGÜNKÜ) kullanım HER ZAMAN slot 0'ı kullanır — davranış BİREBİR
    /// aynı kalır.
    ///
    /// Faz [YENİ] (bkz. plan dosyası "RuntimeState'in 80x büyümesini
    /// düzeltme"): `pool_free_lists_slot0`İLE AYNI gerekçe — slot 0
    /// BURADA inline, slot 1..MAX_POOL_WORKERS-1 `pool_ext`e taşındı.
    globals_block_slot0: ?*anyopaque = null,
    /// Faz MN.4/5: BU `rt`nin BİR `worker_pool.WorkerPool`e AİT olup
    /// OLMADIĞINI (VE öyleyse HANGİSİNE) İŞARET EDER — `arena_pool`/
    /// `cycle_gc` İLE AYNI OPAK-işaretçi gerekçesiyle (`asap.zig`,
    /// `worker_pool.zig`yi IMPORT ETMEDEN döngüsel bağımlılık kurmadan
    /// bu alanı taşıyabilir). `null` İSE (BUGÜNKÜ, tek-iş-parçacıklı/
    /// paylaşımsız kullanım) DAVRANIŞ TAMAMEN BİREBİR AYNI kalır — BU
    /// alana bakan HER kod yolu (`nox_cycle_possible_root`nun oto-eşik
    /// kapısı, `nox_async_spawn`nin deque-yönlendirmesi) `null` dalında
    /// BUGÜNKÜ, DEĞİŞMEMİŞ mantığı izler. `WorkerPool.create` BUNU
    /// kendine işaret edecek şekilde AYARLAR.
    worker_pool: ?*anyopaque = null,
    /// AYNI gerekçe — `alloc/arc.zig`nin `nox_rc_alloc`/`nox_rc_free_payload`ı
    /// `asap.currentWorkerSlot()` (AYNI TLV maliyeti) çağırmak yerine, HİÇ
    /// bir `WorkerPool` YARATILMAMIŞ programlarda DOĞRUDAN slot 0 kullanır.
    /// `worker_pool.zig`nin `WorkerPool.create()`ında işaretlenir (`nox_
    /// async_init`in İÇİNDE DEĞİL — `nox_async_init` `main`in BAŞINDA,
    /// HAVUZ henüz YOKKEN çalışır; `pool_run`/`serve_multicore` havuzu
    /// SONRADAN, program çalışırken yaratır). Doğruluk kanıtı: `setWorkerSlot`
    /// YALNIZCA `create()`nin KENDİSİ (çağıran iş parçacığını slot 0'a
    /// bağlar) VE `spawnWorkers`in trambolini (slot 1..n) TARAFINDAN
    /// çağrılır — HER İKİSİ de bu bayrağın `create()`ta işaretlendiği
    /// NOKTADAN KRONOLOJİK olarak SONRA çalışır; YENİ `std.Thread.spawn`
    /// edilen worker'lar `spawn()`DAN ÖNCEKİ HER ŞEYİ (Zig/C11 iş parçacığı
    /// modelinin garantisi) GÖRÜR.
    pool_ever_active: std.atomic.Value(bool) = .init(false),
    /// Faz 9.0 (v2.1.120): `$main` havuzu "paylaşılan tek globals bloğu" kipinde kurulduysa (`nox_pool_main_init(3)`) TÜM işçiler slot 0'ın bloğunu görür
    /// (`nox_globals_get/set`): derleyici, paylaşılan DEĞİŞKEN modül durumunun yalnız bu kipin güvenli olduğu biçimlerde kullanıldığını kanıtlamıştır.
    /// Havuz kurulurken (işçiler başlamadan ÖNCE) bir kez yazılır; sonra salt okunurdur.
    globals_shared: bool = false,
    /// Faz 9.0: `$main` havuzunun işçi sayısı (`nox_pool_main_init`); tek işçide paylaşılan koleksiyonlar kilit almaz. Havuz yoksa 1.
    main_pool_workers: usize = 1,
    /// Faz MN.9.2: `$main`in (`--release` altında) OTOMATİK kurduğu
    /// havuzun `PoolRunCtx`si (`pool_bridge.zig`, `nox_pool_main_spawn_
    /// workers` TARAFINDAN AYARLANIR) — `nox_pool_main_join_and_destroy`
    /// `pool.destroy()`DAN (`state`in KENDİSİNİ FREE EDER) ÖNCE BUNU
    /// serbest bırakabilmek İçİn saklar. `worker_pool`/`arena_pool` İLE
    /// AYNI opak-işaretçi gerekçesi.
    main_pool_ctx: ?*anyopaque = null,
    /// Faz MN.4/5: `dict.zig`nin (ESKİDEN `threadlocal var g_hash_seed`/
    /// `g_hash_seed_init` OLAN) hash-flood-direnç tohumu — BURAYA
    /// TAŞINDI ÇÜNKÜ artık GERÇEK fiber göçü (work-stealing) AÇIK: bir
    /// `Dict`, HANGİ worker'a taşınırsa taşınsın AYNI `rt`ye (VE
    /// dolayısıyla AYNI tohuma) bağlı KALDIĞINDAN, insert/lookup ARASINDA
    /// FARKLI worker'ların FARKLI tohumlar kullanması (eskiden `Fiber`e
    /// TAŞINSAYDI OLACAK hata — bkz. `fiber.zig`nin Faz MN.2 notu, "dict
    /// hash-tohumu BİLİNÇLİ olarak Fiber'e taşınmadı") İMKANSIZ hale
    /// gelir — TEK bir `rt` İçİNDE TÜM worker'lar AYNI tohumu PAYLAŞIR.
    dict_hash_seed: u64 = 0,
    dict_hash_seed_init: bool = false,
    /// Faz [YENİ] (bkz. plan dosyası "RuntimeState'in 80x büyümesini
    /// düzeltme"): eskiden BURADA doğrudan taşınan 9 havuz-özgü alan
    /// (`pool_live_count`, `pool_waiting_on_io`, `pool_idle_workers`,
    /// `pool_activity_epoch`, `pool_stw_requested`, `pool_stw_arrived`,
    /// `pool_stw_sense`, `pool_wake_fds`, `pool_scheduler_ptrs` —
    /// TAMAMI `PoolExtension`e taşındı, bkz. onun belge notu) `@sizeOf
    /// (RuntimeState)`nin v1.26.6'dan bugüne 120 bayttan 9600 bayta (80x)
    /// büyümesinin geri kalanını (`pool_free_lists_slot0`nun ZATEN
    /// kapattığı ~%85 DIŞINDAKİ ~%15'i) oluşturuyordu — HİÇBİRİ
    /// `state.worker_pool == null` (havuzsuz, EZİCİ ÇOĞUNLUKTAKİ
    /// kullanım) İKEN DOKUNULMUYORDU (HER kullanım sitesi ZATEN `worker_
    /// pool != null` dalıyla KOŞULLANDIRILMIŞTI), bu YÜZDEN `pool_ext`e
    /// taşımak SIFIR davranış değişikliği + `RuntimeState`nin çekirdeğini
    /// küçültme kazancı sağlıyor. `null` = HİÇ `WorkerPool.create()`
    /// çağrılmadı; `WorkerPool.create()` TARAFINDAN `pool_ever_active`YLA
    /// AYNI ANDA tahsis edilip atanır — bu YÜZDEN `state.pool_ever_active
    /// == true` (VEYA `state.worker_pool != null`) OLAN HER kod yolunda
    /// `pool_ext.?` GÜVENLE zorla açılabilir (AYNI program-sırası kanıtı,
    /// bkz. `pool_ever_active`nin belge notu).
    pool_ext: ?*PoolExtension = null,

    /// Mobil gömme. Masaüstünde `false`. Kökler, ana uygulama çalışma zamanında host'un ödünç verdiği
    /// UTF-8 dizelerdir (`nox_app_destroy` onları serbest bırakmaz); bir ÇOCUK çalışma zamanında
    /// (`nox.thread.start`, havuz) ise `embed_roots_owned == true` ve kökler `bootstrap_allocator`
    /// ile ayrılmış, `nox_runtime_deinit`in serbest bıraktığı KOPYALARDIR.
    embed_active: bool = false,
    embed_roots: [4]?[*:0]const u8 = .{ null, null, null, null },
    embed_roots_owned: bool = false,
    /// Faz 9.4: `nox.ffi.Callback` kutularının kayıt defteri (`stdlib_shims/ffi_cb.zig`; tembel) ve çıkışta onu boşaltan kanca. Kapatılan kutular kapanış-sonrası çağrıları yakalamak için bellekte kalır, çıkışta bırakılır.
    cb_boxes: ?*anyopaque = null,
    cb_deinit_hook: ?*const fn (?*anyopaque) callconv(.c) void = null,
    /// v2.2.153: büyük ASCII-olmayan `str`lerin seyrek codepoint→bayt indeksi önbelleği (`str.zig` `StrIndexCache`; tembel,
    /// `state.allocator()` ile). `nox_runtime_deinit` `str_index_deinit` ile boşaltır. Yalnızca havuz hiç kurulmamışken kullanılır.
    str_index_cache: ?*anyopaque = null,
    str_index_deinit: ?*const fn (?*anyopaque) void = null,

    /// UR-015 (v2.2.117): `--host-abi` bağlamında (`runtime/host.zig`) ayırıcı başarısızlığında çağrılır; o iş parçacığının bariyeri varsa geri dönmez
    /// (bariyere atlar), yoksa döner ve çağıran eski yoldan devam eder. Bağımsız programlarda null (sarmalayıcı vtable kullanılmaz, maliyet yok).
    oom_hook: ?*const fn (?*anyopaque) callconv(.c) void = null,

    pub fn allocator(self: *RuntimeState) std.mem.Allocator {
        if (self.oom_hook != null) return .{ .ptr = self, .vtable = &oom_guard_vtable };
        return self.baseAllocator();
    }

    pub fn baseAllocator(self: *RuntimeState) std.mem.Allocator {
        if (use_debug_allocator) return self.debug_gpa.allocator();
        return self.injected_allocator;
    }
};

/// UR-015: ayırıcı başarısızlığını tek noktada yakalar (`nox_alloc`, liste/dict büyütme, Zig çalışma zamanı kodu — hepsi `RuntimeState.allocator()`dan geçer).
const oom_guard_vtable: std.mem.Allocator.VTable = .{ .alloc = oomGuardAlloc, .resize = oomGuardResize, .remap = oomGuardRemap, .free = oomGuardFree };

fn oomGuardAlloc(p: *anyopaque, len: usize, alignment: std.mem.Alignment, ret_addr: usize) ?[*]u8 {
    const st: *RuntimeState = @ptrCast(@alignCast(p));
    if (st.baseAllocator().rawAlloc(len, alignment, ret_addr)) |r| return r;
    if (st.oom_hook) |h| h(st);
    return null;
}

fn oomGuardResize(p: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) bool {
    const st: *RuntimeState = @ptrCast(@alignCast(p));
    return st.baseAllocator().rawResize(memory, alignment, new_len, ret_addr);
}

fn oomGuardRemap(p: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) ?[*]u8 {
    const st: *RuntimeState = @ptrCast(@alignCast(p));
    return st.baseAllocator().rawRemap(memory, alignment, new_len, ret_addr);
}

fn oomGuardFree(p: *anyopaque, memory: []u8, alignment: std.mem.Alignment, ret_addr: usize) void {
    const st: *RuntimeState = @ptrCast(@alignCast(p));
    st.baseAllocator().rawFree(memory, alignment, ret_addr);
}

/// Faz [YENİ] (bkz. plan dosyası "RuntimeState'in 80x büyümesini
/// düzeltme"): bir `WorkerPool` GERÇEKTEN kurulduğunda (`worker_pool.
/// zig`nin `WorkerPool.create()`ı) LAZY olarak tahsis edilen, worker-
/// slotlu TÜM durumu barındıran ikincil yapı — `RuntimeState`nin
/// çekirdeğini (HAVUZSUZ kullanımda BİLE tahsis edilen kısmı) küçük/
/// önbellek-dostu TUTMAK İçİn `arena_pool`/`cycle_gc` İLE AYNI "lazy,
/// opak tutamaç" desenini TAKİP EDER. Slot 0 BURADA YOKTUR — HER ZAMAN
/// `RuntimeState.pool_free_lists_slot0`/`globals_block_slot0` kullanılır
/// (havuzlu/havuzsuz FARK ETMEKSİZİN, `WorkerPool.create()`nin ÇAĞIRANI
/// HER ZAMAN slot 0'a bağlaması yüzünden) — bu dizilerin uzunluğu bu
/// YÜZDEN `MAX_POOL_WORKERS - 1` (slot 1..MAX_POOL_WORKERS-1, `[i]`
/// aslında slot `i+1`i temsil eder, bkz. `poolFreeListsRow`/
/// `globalsBlockSlot`).
pub const PendingSlot = struct { obj: ?*anyopaque = null, line: i64 = 0 };

pub const PoolExtension = struct {
    pool_free_lists: [MAX_POOL_WORKERS - 1]PoolFreeListRow = @splat(.{}),
    /// GPT-6 P0.1: fiber DIŞINDA (işçinin yerel bağlamında, ör. `serve_multicore` fabrika çağrısı) çalışan işçi slotlarının bekleyen-istisna deposu. Paylaşılan `HotState.pending_exception`
    /// tek bir değer olduğundan iki işçi aynı anda `raise`/`except` yapınca birbirinin istisnasını alıyordu (başlangıçta nadir SIGSEGV). `[i]` slot `i+1`i temsil eder (slot 0 `HotState`i kullanır).
    pending_exceptions: [MAX_POOL_WORKERS - 1]PendingSlot = @splat(.{}),
    globals_blocks: [MAX_POOL_WORKERS - 1]?*anyopaque = @splat(null),
    /// GG.24: `release_state_slot0` İLE AYNI gerekçe — slot 1..MAX_POOL_
    /// WORKERS-1 İçİn (bkz. `releaseStateFor`).
    release_states: [MAX_POOL_WORKERS - 1]ReleaseState = @splat(.{}),
    /// Faz MN.5: havuz-çapında YAKLAŞIK deadlock tespiti İçİn (bkz.
    /// proje planı, "Go'nun checkdead()'inin BASİTLEŞTİRİLMİŞ hali") —
    /// HER worker'ın `spawn`/fiber-bitişi KENDİ YEREL `Scheduler.
    /// live_count`uYLA BİRLİKTE BUNU da atomik olarak GÜNCELLER.
    pool_live_count: std.atomic.Value(usize) = .init(0),
    /// Faz MN.5: AYNI gerekçe — HER worker'ın KENDİ YEREL `waiting_on_io`
    /// sayacıYLA BİRLİKTE günceller.
    pool_waiting_on_io: std.atomic.Value(usize) = .init(0),
    /// Faz MN.5: `runtime/async_rt/scheduler.zig`nin `poolWideDeadlockCheck`i
    /// İçİn — KAÇ worker'ın ŞU AN "boşta" (KENDİ deque'i+hazır kuyruğu BOŞ,
    /// kardeşlerden çalma BAŞARISIZ) OLDUĞUNU sayar. `pool_live_count > 0`
    /// OLMASI TEK BAŞINA deadlock'a İŞARET ETMEZ (BAŞKA bir worker HÂLÂ
    /// MEŞGUL olabilir — bu TAMAMEN NORMAL, dengesiz bir iş yükü) — deadlock
    /// SADECE `pool_idle_workers == (havuzdaki TOPLAM worker sayısı)`
    /// İKEN (yani TÜM worker'lar AYNI ANDA boştaysa) ANLAMLIDIR.
    pool_idle_workers: std.atomic.Value(usize) = .init(0),
    /// Havuzdaki TÜM `Scheduler.ready` listelerindeki fiber sayısı (en az: gerçek sayıdan AZ olmaz). `poolWideDeadlockCheck` bir işçinin yerel hazır listesini yalnızca KENDİ
    /// işçisi görebilir; aşırı CPU açlığında o işçi "boşta" sayılırken hazır listesinde bekleyen fiber'ı işleyemeden >20 ms zamanlayıcıdan düşebilir ve başka işçi yanlış-pozitif
    /// deadlock ilan ederdi (yük altında wasm-threads `async_task_churn_long`ta ~%30 tekrar üretildi). Bu sayaç > 0 ise deadlock ilan EDİLMEZ.
    pool_ready_total: std.atomic.Value(usize) = .init(0),
    /// Faz MN.8, Bulgu B: `poolWideDeadlockCheck`nin (bkz. scheduler.zig)
    /// YAKLAŞIK sezgiselinin KÖK NEDEN düzeltmesi — MN.7a/7b doğrulamasında
    /// TEKRAR TEKRAR GERÇEKTEN gözlemlenen ("toplu spawn + sıralı await"
    /// deseni, GERÇEK bir fan-out/fan-in kullanımı, YAPAY bir stres deseni
    /// DEĞİL) YANLIŞ pozitif deadlock tespitini HEDEFLER. `markReady`nin
    /// `is_foreign` dalında VE `Scheduler.spawn`ın deque-push dalında
    /// `fetchAdd(1, .release)` EDİLİR (BİLİNÇLİ olarak DAR TUTULDU — HTTP
    /// bağlantı-kabul döngüsü GİBİ AŞIRI SIK AMA HER ZAMAN YEREL `markReady`
    /// çağıran yollar BUNA HİÇ dokunmaz). `poolWideDeadlockCheck`, deadlock
    /// İLAN ETMEDEN ÖNCE, GÖZLEM PENCERESİNİN BAŞINDA VE SONUNDA okunan
    /// İKİ değerin EŞİT OLDUĞUNU (yani HİÇBİR ÜRETİM olayının o pencerede
    /// GERÇEKLEŞMEDİĞİNİ) `.acquire` sıralı okumalarla KANITLAR — sadece
    /// "son anlık görüntü boş GÖRÜNDÜ" DEĞİL.
    pool_activity_epoch: atomic_compat.Value(u64) = .init(0),
    /// Faz MN.6: `runtime/async_rt/scheduler.zig`nin `stwParticipate`sinin
    /// kullandığı "sense-reversing barrier" — kooperatif dünyayı-durdur
    /// (STW) round'unun giriş kapısı. `runtime/alloc/cycle_detector.zig`nin
    /// `nox_cycle_possible_root`ü eşiği AŞTIĞINDA `cmpxchgStrong(false,
    /// true, ...)` İLE BUNU ayarlar (yalnızca YARIŞI KAZANAN çağrı YENİ
    /// bir round BAŞLATIR) — GERÇEK collect, TÜM worker'lar `pool_stw_
    /// arrived`e ULAŞTIĞINDA (bkz. aşağısı) round'un LİDERİ TARAFINDAN
    /// çalıştırılır, BURADAN döner (BLOKE ETMEZ).
    pool_stw_requested: std.atomic.Value(bool) = .init(false),
    /// Faz MN.6: bu round'a KATILAN (kendi safe point'inde `stwParticipate`e
    /// GİRMİŞ) worker sayısı — `n_workers`e ULAŞTIĞINDA SON gelen worker
    /// "lider" olur.
    pool_stw_arrived: std.atomic.Value(usize) = .init(0),
    /// Faz MN.6: "sense-reversal" — HER round TAMAMLANDIĞINDA lider
    /// TARAFINDAN o round'un `Scheduler.stw_local_sense`iNE eşitlenir;
    /// straggler worker'lar KENDİ `stw_local_sense`leriyle EŞLEŞENE KADAR
    /// bekler. Bariyerin (TEK bir `bool` bayrağın YENİDEN KULLANILMASI
    /// olsaydı OLUŞACAK) ABA-tipi yeniden-kullanım hatasına KARŞI GEREKLİ
    /// (bkz. proje planı, "Faz MN.6" tasarım notu #1).
    pool_stw_sense: std.atomic.Value(bool) = .init(false),
    /// Faz MN.6: HER worker'ın ÇAPRAZ-worker uyandırma self-pipe'ının
    /// YAZMA ucu (bkz. `runtime/async_rt/self_pipe.zig`) — `-1` = BU
    /// slot HENÜZ yayınlanmadı/Windows'ta desteklenmiyor (bkz. `self_pipe.
    /// zig`nin modül üstü notu). `cycle_detector.zig`, YENİ bir STW
    /// round'u BAŞLATTIĞINDA TÜM DOLU (>= 0) slotlara `signalWakeFd`
    /// göndererek `self.reactor.poll()`de bloke olmuş worker'ları DERHAL
    /// uyandırır — AKSİ HALDE (`io_reactor.zig`nin `poll()`ü NULL/-1
    /// zaman aşımıyla SONSUZA KADAR bloklar) bir worker `stw_requested`i
    /// ASLA FARK ETMEZDİ. BURADA HÂLÂ TAM `[MAX_POOL_WORKERS]` uzunlukta
    /// (slot 0 DAHİL) — `worker_pool.zig`nin `wake_fds` dilimi TÜM
    /// worker'ları (0 DAHİL) kapsaması GEREKTİĞİNDEN, `pool_free_lists`/
    /// `globals_blocks`nin AKSİNE off-by-one KAYDIRMASI YAPILMAZ.
    pool_wake_fds: [MAX_POOL_WORKERS]std.atomic.Value(i32) = @splat(.init(-1)),
    /// v2.1.142: BAŞLATILMIŞ işçi sayısı (0..MAX). Sabit havuzlarda `WorkerPool.create`in `n_workers`ına eşittir ve hiç değişmez; büyüyebilen havuzda (`$main` havuzu) izleyici takılı işçiler
    /// için ek işçi başlatınca artar. Çalma halkası ve deadlock tespiti `sibling_deques.len` yerine BUNU kullanır.
    pool_started_workers: std.atomic.Value(usize) = .init(0),
    /// v2.1.142: işçi başına ilerleme damgaları (bkz. `slot_stat.zig`) ve izleyicinin durdurma bayrağı.
    pool_slot_stats: [MAX_POOL_WORKERS]slot_stat.SlotStat = @splat(.{}),
    pool_monitor_stop: std.atomic.Value(bool) = .init(false),
    /// v2.9.0 (E4.2): izleyicinin (takılı işçi devri) büyütebileceği en çok işçi sayısı. Kapasite (`workers.len`) bundan büyük olabilir:
    /// aradaki pay yalnız AÇIK istekle (`nox.tasks.set_pool_workers`, `serve_multicore(num_threads)`) başlatılır.
    pool_auto_cap: usize = 0,
    pool_monitor_thread: ?thread_spawn.Thread = null,
    pool_monitor_ctx: ?*anyopaque = null,
    /// Faz [YENİ] (bkz. plan dosyası "STW bariyeri kilitlenmesi düzeltmesi"
    /// — GERÇEK bir gdb backtrace'İYLE bulunan, önceden var olan bir yarış):
    /// `nox_cycle_possible_root`ün (cycle_detector.zig) `pool_stw_requested`i
    /// AYARLAMASI İLE bir worker'ın `run()`dan KALICI olarak ÇIKMASI (bkz.
    /// `pool_active_workers`in belge notu) ARTIK BU kilit ALTINDA
    /// SERİLEŞTİRİLİYOR — `pool_stw_requested`/`pool_live_count` BAĞIMSIZ
    /// atomikler OLDUĞUNDAN, aralarında memory-ordering'in ÇÖZEMEYECEĞİ
    /// GERÇEK bir wall-clock TOCTOU yarışı VARDI: bir worker `pool_live_
    /// count==0` GÖRÜP `pool_stw_requested==false` gördüğü TAM ANDA, BAŞKA
    /// bir worker'ın eşiği AŞIP `pool_stw_requested`i O SIRADA true YAPMASI
    /// mümkündü — İKİSİ de BAĞIMSIZ/ilişkisiz atomikler olduğundan, HİÇBİR
    /// memory-ordering annotasyonu bunu ÖNLEYEMEZ (gerçekten EŞ ZAMANLI,
    /// sıralanmamış İKİ olay). Bu kilit, İKİ tarafı da (round-talep +
    /// kalıcı-çıkış) KARŞILIKLI-DIŞLAR.
    pool_stw_lock: SpinLock = .{},
    /// Faz [YENİ]: bariyerin "KAÇ katılımcı bekleniyor" sayısı — ARTIK
    /// SABİT `sibling_deques.len` DEĞİL (bir worker `run()`dan KALICI
    /// olarak çıktığında ASLA azalmayan bu statik sayı, TAM OLARAK
    /// yukarıdaki bug'ın KÖK NEDENİYDİ) — `WorkerPool.create()`da
    /// `n_workers`e İLKLENİR, `pool_stw_lock` ALTINDA HER worker'ın
    /// KALICI çıkışında BİR AZALTILIR (`scheduler.zig`nin `tryPermanentExit`i).
    pool_active_workers: std.atomic.Value(usize) = .init(0),
    /// Faz [YENİ]: bir STW round'u TALEP EDİLDİĞİNDE (`pool_stw_lock`
    /// ALTINDA) `pool_active_workers`in O ANKİ değeri BURAYA KOPYALANIR —
    /// `stwParticipate`nin "SON gelen kim" kontrolü ARTIK BUNU kullanır
    /// (`sibling_deques.len` YERİNE) — kilit SAYESİNDE bu round AKTİFKEN
    /// `pool_active_workers` DEĞİŞEMEYECEĞİNDEN, round'un beklediği sayı
    /// TUTARLI kalır.
    pool_stw_round_n: std.atomic.Value(usize) = .init(0),
    /// Faz MN.9.3: HER worker slotunun KENDİ `*Scheduler`ı (`bridge.zig`nin
    /// `nox_async_init`i, havuzlu dalında, `attachToPool` SONRASI, KENDİ
    /// `g_worker_slot`una YAZAR) — `runtime/async_rt/pool_bridge.zig`nin
    /// `broadcastRunOnEachWorker`ının (bkz. `nox_pool_serve`) TÜM worker'lara
    /// (SADECE ÇAĞIRANA DEĞİL) `scheduler.spawnToForeignScheduler` İLE
    /// ULAŞABİLMESİ İçİn — `null` = O slot HENÜZ `nox_async_init`
    /// ÇAĞIRMADI (`spawnWorkers`nin TRAMPOLİNİ İLE `attachToPool` ARASINDAKİ
    /// KISA pencerede TEORİK olarak mümkün, `broadcastRunOnEachWorker`
    /// BUNU KISA bir "hazır olana KADAR bekle" DÖNGÜSÜYLE ele alır). AYNI
    /// gerekçeyle `pool_wake_fds` GİBİ TAM `[MAX_POOL_WORKERS]` uzunlukta
    /// (slot 0 DAHİL) — `pool_bridge.zig`nin `broadcastRunOnEachWorker`ı
    /// slot 0'ı DA (`i` DOĞRUDAN slot indeksidir) İNDEKSLER.
    pool_scheduler_ptrs: [MAX_POOL_WORKERS]std.atomic.Value(?*anyopaque) = @splat(.init(null)),
};

/// Faz [YENİ]: `nox_rc_alloc`/`nox_rc_free_payload`nin (`arc.zig`)
/// `pool_free_lists`e erişimi İçİn TEK doğruluk kaynağı — slot 0 İçİn
/// `RuntimeState`nin KENDİ inline alanını, slot >= 1 İçİn `pool_ext`i
/// (ÇAĞIRAN, `slot >= 1` İSE `pool_ext`nin non-null OLDUĞUNU ZATEN
/// `pool_ever_active`/`worker_pool != null` üzerinden GARANTİ etmelidir —
/// bkz. `pool_ext`nin belge notu) döner.
pub fn poolFreeListsRow(state: *RuntimeState, slot: usize) *PoolFreeListRow {
    if (slot == 0) return &state.pool_free_lists_slot0;
    return &state.pool_ext.?.pool_free_lists[slot - 1];
}

/// AYNI desen — `nox_globals_get`/`nox_globals_set` İçİn.
pub fn globalsBlockSlot(state: *RuntimeState, slot: usize) *?*anyopaque {
    if (slot == 0) return &state.globals_block_slot0;
    return &state.pool_ext.?.globals_blocks[slot - 1];
}

/// GG.24: AYNI desen — `arc.zig`nin `nox_rc_release_enqueue_fixed`/
/// `_dynamic`si İçİn. `slot`, `arc.zig`nin ZATEN VAR OLAN `poolSlotFor`ı
/// İLE hesaplanır (`pool_free_lists`nin AYNI slot-numaralandırması).
pub fn releaseStateFor(state: *RuntimeState, slot: usize) *ReleaseState {
    if (slot == 0) return &state.release_state_slot0;
    return &state.pool_ext.?.release_states[slot - 1];
}

/// GG.24 (bkz. plan dosyası "genClassRelease'in özyineleme derinliği
/// sertleştirmesi", `arc.zig`nin `nox_rc_release_enqueue_fixed`/`_dynamic`
/// belge notu): bir sınıf-tipli alanı serbest bırakırken, alan KENDİSİ de
/// sınıf-tipliyse `$FieldClass_release`e GERÇEK bir QBE çağrısı ÜRETİLİR
/// — bir bağlı-liste/ağaç ZİNCİRİNİ serbest bırakırken HER halka İçİn
/// yığın çerçevesi TÜKETİR. `MAX_DIRECT_RELEASE_DEPTH`in ALTINDA (İLK
/// yaklaşım, threadlocal `var`larla) BUGÜNKÜ GİBİ DOĞRUDAN çağrılır,
/// eşik AŞILDIĞINDA `worklist`e düşülür.
pub const ReleaseWorklistItem = struct { tag: i64, ptr: *anyopaque };
pub const ReleaseState = struct {
    depth: usize = 0,
    pump_active: bool = false,
    worklist: std.ArrayListUnmanaged(ReleaseWorklistItem) = .empty,
};

/// Faz MN.3b: bu OS iş parçacığının BİR worker havuzu İÇİNDEKİ konumu
/// (`RuntimeState.globals_blocks`e bkz.) — varsayılan 0, tek-iş-parçacıklı
/// (paylaşımsız) kullanım İçİn HER ZAMAN doğru olan değer. Bir havuz
/// worker'ı `worker_pool.zig`nin `WorkerPool.spawnWorkers`ı TARAFINDAN
/// başlatılırken BUNU KENDİ slotuna AYARLAR (`bridge.zig`nin `g_scheduler`ı
/// İLE AYNI `threadlocal` deseni).
threadlocal var g_worker_slot: usize = 0;

pub fn setWorkerSlot(slot: usize) void {
    std.debug.assert(slot < MAX_POOL_WORKERS);
    g_worker_slot = slot;
}

pub fn currentWorkerSlot() usize {
    return g_worker_slot;
}

/// Faz X.3, Faz MN.1'de havuz-farkındalıklı hale GENİŞLETİLDİ:
/// `state.arc_owner_pool`u (bkz. onun belge notu) doğrular/kaydeder.
/// **Yalnızca `debug_thread_check` AKTİFKEN GERÇEK bir kontrol yapar** —
/// Release modlarında HER ZAMAN `true` döner (hiçbir maliyet EKLEMEZ,
/// `std.Thread.getCurrentId()` bile ÇAĞRILMAZ). Çağıran iş parçacığı
/// ZATEN KAYITLI bir üyeyse `true` döner; DEĞİLSE VE havuz KAPASİTESİNİN
/// ALTINDAYSA (varsayılan kapasite 1) YENİ üye olarak KAYDEDİP `true`
/// döner; kapasite DOLUYSA `false` döner (İHLAL YAKALANDI). Kapasite 1
/// kaldığı sürece bu, Faz X.3'ün ORİJİNAL "tek sahip" davranışıyla
/// BİREBİR aynıdır. `pub fn` OLARAK (export DEĞİL) dışa açılır ki bu
/// FONKSİYONUN KENDİSİ (bir `std.debug.assert`e SARILMADAN) DOĞRUDAN
/// test edilebilsin — bkz. aşağıdaki "gerçek bir iş parçacığı ihlali
/// YAKALANIR" testi.
pub fn arcOwnerThreadOk(state: *RuntimeState) bool {
    if (!debug_thread_check) return true;
    const current = thread_spawn.currentId();
    // Faz MN.4/5.8: `arc_owner_pool_lock` — bkz. onun belge notu, GERÇEK
    // bir kayıp-güncelleme yarışının düzeltmesi.
    state.arc_owner_pool_lock.lock();
    defer state.arc_owner_pool_lock.unlock();
    const pool = &state.arc_owner_pool;
    var i: usize = 0;
    while (i < pool.count) : (i += 1) {
        if (pool.members[i] == current) return true;
    }
    if (pool.count >= pool.capacity) return false;
    pool.members[pool.count] = current;
    pool.count += 1;
    return true;
}

/// v2.2.78 (NoxPy `nox_host.h`, UR-004): ARC sahipliğini ÇAĞIRAN iş parçacığına devreder (Debug sahip-iş-parçacığı denetimi için). Bir `NoxHostContext` kilit altında
/// (`nox_host_enter`) farklı OS iş parçacıklarınca SIRAYLA kullanılabildiğinden, her girişte havuz yalnızca bu iş parçacığını içerecek şekilde sıfırlanır. Release'de no-op.
pub fn handOverArcOwner(state: *RuntimeState) void {
    if (!debug_thread_check) return;
    const current = thread_spawn.currentId();
    state.arc_owner_pool_lock.lock();
    defer state.arc_owner_pool_lock.unlock();
    state.arc_owner_pool.members[0] = current;
    state.arc_owner_pool.count = 1;
}

/// Faz MN.1: gelecekteki bir worker havuzunun (bkz. proje planı "Faz
/// MN.3b") `arc_owner_pool` KAPASİTESİNİ YÜKSELTMESİ İçİn — henüz HİÇBİR
/// çağrı sitesi YOK (MN.3b'nin KENDİ Worker soyutlaması BUNU çağıracak),
/// ama tip/API ŞİMDİDEN burada, MN.1 kapsamında hazırlanıyor. Release
/// modlarında hiçbir etkisi YOK (`debug_thread_check` KAPALIYKEN no-op).
pub fn setArcOwnerPoolCapacity(state: *RuntimeState, capacity: usize) void {
    if (!debug_thread_check) return;
    std.debug.assert(capacity <= OwnerPool.MAX_MEMBERS);
    state.arc_owner_pool.capacity = capacity;
}

/// Mobil sandbox politikasının, ebeveyn çalışma zamanından BAĞIMSIZ bir anlık görüntüsü (bkz. `snapshotEmbedPolicy`).
/// Kök dizeleri `allocator` ile ayrılmış KOPYALARDIR; sahiplik `adoptEmbedPolicy` ile çocuğa geçer ya da
/// `freeEmbedPolicy` ile bırakılır. `active == false` ise (masaüstü) hiçbir şey ayrılmaz.
pub const EmbedPolicy = struct {
    active: bool = false,
    roots: [4]?[:0]u8 = .{ null, null, null, null },
};

/// `parent`in sandbox politikasını (`embed_active` + kökler) kopyalar. Çağıran, `parent` HENÜZ yaşıyorken
/// (örn. `nox_thread_spawn` içinde, çocuk başlamadan önce) çağırmalıdır; sonuç ebeveynden bağımsızdır.
pub fn snapshotEmbedPolicy(parent: ?*anyopaque, allocator: std.mem.Allocator) error{OutOfMemory}!EmbedPolicy {
    const p: *RuntimeState = @ptrCast(@alignCast(parent orelse return .{}));
    if (!p.embed_active) return .{};
    var out: EmbedPolicy = .{ .active = true };
    errdefer freeEmbedPolicy(&out, allocator);
    for (p.embed_roots, 0..) |root, i| {
        const r = root orelse continue;
        out.roots[i] = try allocator.dupeZ(u8, std.mem.span(r));
    }
    return out;
}

pub fn freeEmbedPolicy(policy: *EmbedPolicy, allocator: std.mem.Allocator) void {
    for (&policy.roots) |*slot| {
        if (slot.*) |r| allocator.free(r);
        slot.* = null;
    }
    policy.active = false;
}

/// Anlık görüntüyü çocuğa devreder (sahiplik çocuğa geçer; `nox_runtime_deinit` serbest bırakır).
/// Çocuğun `bootstrap_allocator`ı, anlık görüntüyü ayıran allocator ile AYNI olmalıdır.
pub fn adoptEmbedPolicy(child: ?*anyopaque, policy: *EmbedPolicy) void {
    const c: *RuntimeState = @ptrCast(@alignCast(child orelse return));
    if (!policy.active) return;
    c.embed_active = true;
    c.embed_roots_owned = true;
    for (policy.roots, 0..) |root, i| c.embed_roots[i] = if (root) |r| r.ptr else null;
    policy.* = .{};
}

/// Çocuk çalışma zamanı: yeni bir `RuntimeState` kurar ve `parent`in sandbox politikasını devralır.
/// Masaüstünde (`parent` gömme dışı) `nox_runtime_init` ile birebir aynıdır.
pub fn nox_runtime_init_child(parent: ?*anyopaque) ?*anyopaque {
    const rt = nox_runtime_init() orelse return null;
    const state: *RuntimeState = @ptrCast(@alignCast(rt));
    var policy = snapshotEmbedPolicy(parent, state.bootstrap_allocator) catch {
        nox_runtime_deinit(rt);
        return null;
    };
    adoptEmbedPolicy(rt, &policy);
    return rt;
}

// Tahsis: [STATE_PREFIX bayt: sondaki RT_HOT_SIZE'ı sıcak blok] [RuntimeState]. `rt` = taban + STATE_PREFIX. Hizalama RuntimeState'in kendisininkinden
// (x86-64'te 64, aarch64'te 128) küçülmez; en az sıcak blok kadardır.
const STATE_PREFIX: usize = @max(abi_layout.RT_HOT_SIZE, @alignOf(RuntimeState));
const state_alloc_align = std.mem.Alignment.fromByteUnits(STATE_PREFIX);
const state_alloc_len: usize = STATE_PREFIX + @sizeOf(RuntimeState);

/// `RuntimeState`i sıcak bloğuyla birlikte tahsis eder (başarısızlıkta `null`). Yok etmek için `destroyState` (aynı allocator).
pub fn createState(backing: std.mem.Allocator, init: RuntimeState) ?*RuntimeState {
    const raw = backing.alignedAlloc(u8, state_alloc_align, state_alloc_len) catch return null;
    const state: *RuntimeState = @ptrCast(@alignCast(raw.ptr + STATE_PREFIX));
    state.hot().* = .{};
    state.* = init;
    if (comptime !is_freestanding and !builtin.cpu.arch.isWasm()) {
        if (std.c.getenv("NOX_RC_STATS") != null) {
            state.rcstat_on = true;
            state.mem_stats_on = true;
        }
    }
    state.hot().pool_row0 = &state.pool_free_lists_slot0.classes;
    refreshFastAlloc(state);
    return state;
}

/// B1/I4: derleyicinin satır içi sınıf tahsisi/serbest bırakması yalnızca Release'te, havuz/işçi etkin DEĞİLKEN (tek iş parçacıklı serbest listeler), bellek sayaçları kapalıyken açıktır; durum değişince çağrılır.
pub fn refreshFastAlloc(state: *RuntimeState) void {
    const off: bool = builtin.mode == .Debug or is_freestanding or builtin.cpu.arch.isWasm() or state.pool_ever_active.load(.monotonic) or state.mem_stats_on or state.rcstat_on;
    state.hot().fast_alloc_on = @intFromBool(!off);
}

pub fn destroyState(backing: std.mem.Allocator, state: *RuntimeState) void {
    const base: [*]align(STATE_PREFIX) u8 = @ptrFromInt(@intFromPtr(state) - STATE_PREFIX);
    const whole: []align(STATE_PREFIX) u8 = base[0..state_alloc_len];
    backing.free(whole);
}

/// F (bkz. `project/bacon-rajan-e-tasarimi-2026-11-18.md`): paralel döngü toplamanın yardımcı iş parçacıkları, `trace` arabelleği için
/// KENDİ (hafif) `RuntimeState`lerini kullanır: üretilen `$Sınıf_trace` `rt`yi yalnızca `nox_trace_buf_alloc`a iletir, böylece her işçi
/// kendi tek-arabellekli `gc.scratch`ini (kilitsiz) kullanır. Yalnız hosted, wasm-dışı hedefler; diğerlerinde `null`.
pub fn createAuxState() ?*RuntimeState {
    if (comptime is_freestanding or builtin.cpu.arch.isWasm()) return null;
    return createState(std.heap.page_allocator, .{ .debug_gpa = if (use_debug_allocator) .init else {} });
}

/// `createAuxState`in karşılığı; çağıran önce `nox_cycle_deinit(state)` ile `trace` arabelleğini bırakmış olmalıdır.
pub fn destroyAuxState(state: *RuntimeState) void {
    if (use_debug_allocator) _ = state.debug_gpa.deinit();
    destroyState(state.bootstrap_allocator, state);
}

/// Faz F.0.2: GERÇEK allocator enjeksiyonu İçİn YENİ, AYRI bir giriş
/// noktası — `backing`i HEM `RuntimeState`in KENDİ bootstrap tahsisi
/// (`bootstrap_allocator`) HEM `debug_gpa`nın backing'i (Debug) HEM
/// `injected_allocator` (Release'de `.allocator()`nin döndüreceği değer)
/// OLARAK KULLANIR — GERÇEK, BİRLEŞİK bir enjeksiyon: TEK bir allocator
/// HEM struct'ın KENDİSİNİ HEM TÜM SONRAKİ `nox_alloc`/dict/arena/vb.
/// trafiğini karşılar. `pub fn` (export DEĞİL) — HENÜZ HİÇBİR codegen
/// çağrı sitesi (QBE/LLVM) BUNU DOĞRUDAN çağırmıyor (freestanding'in KENDİ
/// codegen entegrasyonu AYRI/gelecekteki bir faz), bu YÜZDEN `std.mem.
/// Allocator`nin C-ABI sınırını GEÇMESİ gerekmiyor — SAF bir Zig-seviyesi
/// API. **ÇAĞIRAN, `nox_runtime_deinit`i ÇAĞIRMAKLA (VE state'i MANUEL
/// yok ETMEMEKLE) YÜKÜMLÜDÜR** — `nox_runtime_init`in argümansız
/// çağrısının AKSİNE (bkz. onun belge notu), BURADA bootstrap VE
/// injected_allocator AYNI (potansiyel olarak `page_allocator`DAN FARKLI)
/// değere ayarlandığından, `state`i BAŞKA bir allocator'la (ör. elle
/// `std.heap.page_allocator.destroy(state)`) yok etmek GERÇEK bir
/// uyumsuzluğa yol açar.
pub fn nox_runtime_init_with_allocator(backing: std.mem.Allocator) ?*anyopaque {
    const state = createState(backing, .{
        .debug_gpa = if (use_debug_allocator) .{ .backing_allocator = backing } else {},
        .bootstrap_allocator = backing,
        .injected_allocator = backing,
    }) orelse return null;
    return @ptrCast(state);
}

/// Yeni bir çalışma zamanı bağlamı oluşturur. Başarısızlıkta `null` döner.
/// Faz F.0.2: argümansız çağrı BİLİNÇLİ olarak `nox_runtime_init_with_
/// allocator`e YÖNLENDİRİLMEZ — `bootstrap_allocator`/`injected_allocator`
/// alanlarının KENDİ VARSAYILAN DEĞERLERİNE (bkz. `RuntimeState`nin alan
/// tanımları) bırakılır, BÖYLECE F.0.2-ÖNCESİ davranış (bootstrap HER ZAMAN
/// `page_allocator`, `.allocator()` Debug'da `debug_gpa`/Release'de
/// `smp_allocator`) BİREBİR KORUNUR (bkz. `bootstrap_allocator`nın belge
/// notu — BU turda break→red→fix İLE GERÇEKTEN bulunan bir uyumluluk
/// tuzağının düzeltmesi).
pub export fn nox_runtime_init() ?*anyopaque {
    // Faz F.0.7 (bkz. plan dosyası "Kritik düzeltme #3"in çözümü):
    // `std.heap.page_allocator` freestanding'de GERÇEK bir mmap/syscall
    // gerektirdiğinden DERLENEMEZ — bu argümansız giriş noktası ZATEN
    // SADECE hosted kullanım İçİndir (bkz. yukarıdaki belge notu); GERÇEK
    // bir freestanding host HER ZAMAN `nox_runtime_init_with_allocator`i
    // (KENDİ allocator'ıyla) çağırmalıdır — BU YÜZDEN freestanding'de
    // KOŞULSUZ `null` döner (asla GERÇEKTEN çağrılmaması BEKLENİR).
    // wasm32-freestanding (ADR-013): `memory.grow` tabanlı `wasm_allocator` ÇALIŞIR (çıplak donanım değil); çekirdek-ayırıcı enjeksiyonu yoluyla kurulur.
    if (comptime is_freestanding and builtin.cpu.arch.isWasm()) return nox_runtime_init_with_allocator(std.heap.page_allocator);
    if (comptime is_freestanding) return null;
    // Windows CRT `printf("\n")` metin kipinde `\r\n` yazar. Nox satır sonu
    // her platformda `\n` dir; stdout/stderr ikili kipe alınır.
    if (comptime builtin.os.tag == .windows) {
        const crt = struct {
            extern "c" fn _setmode(fd: c_int, mode: c_int) c_int;
            extern "c" fn fflush(stream: ?*anyopaque) c_int;
        };
        const o_binary: c_int = 0x8000;
        _ = crt._setmode(1, o_binary);
        _ = crt._setmode(2, o_binary);
        _ = crt.fflush(null);
    }
    const state = createState(std.heap.page_allocator, .{ .debug_gpa = if (use_debug_allocator) .init else {} }) orelse return null;
    return @ptrCast(state);
}

/// Çalışma zamanı bağlamını kapatır. Debug modunda `DebugAllocator` bir
/// sızıntı tespit ederse (AGENTS.md §13'ün "leak testi ... yeşil"
/// gereksinimi doğrultusunda) bunu stderr'e açıkça bildirir — programın
/// çıkış kodunu değiştirmez, ama golden testler bu çıktıyı gözlemleyebilir.
/// Release modlarında (bkz. modül üstü not) sızıntı tespiti yapılmaz.
/// `NOX_RC_STATS=1`: heap türüne göre satır içi retain/release sayıları + tahsis/serbest bırakma toplamları (stderr). Türler `HeapKind` sırasıdır (compiler/codegen_qbe/types.zig).
fn dumpRcStats(state: *RuntimeState) void {
    const kinds = [_][]const u8{ "none", "str", "list", "class", "task", "channel", "dict", "closure", "thread_handle", "thread_channel", "boxed_scalar", "task_local", "typed_ptr" };
    var retain_total: u64 = 0;
    var release_total: u64 = 0;
    std.debug.print("NOXRC kind retain release\n", .{});
    for (kinds, 0..) |k, i| {
        const r = state.rcstat[i * 2];
        const d = state.rcstat[i * 2 + 1];
        retain_total += r;
        release_total += d;
        if (r != 0 or d != 0) std.debug.print("NOXRC {s} {d} {d}\n", .{ k, r, d });
    }
    if (state.gcstat[0] != 0) {
        const g = state.gcstat;
        std.debug.print("NOXGC collections={d} total_us={d} max_us={d} visited={d} freed={d} parallel={d}\n", .{ g[0], g[1] / 1000, g[2] / 1000, g[3], g[4], g[5] });
        var i: usize = 0;
        while (i < 24) : (i += 1) {
            if (g[8 + i] != 0) std.debug.print("NOXGC bucket_lt_{d}us {d}\n", .{ @as(u64, 1) << @intCast(i), g[8 + i] });
        }
    }
    std.debug.print("NOXRC total retain={d} release={d} alloc={d} free={d} bytes={d}\n", .{ retain_total, release_total, state.mem_allocs.load(.monotonic), state.mem_frees.load(.monotonic), state.mem_bytes.load(.monotonic) });
}

pub export fn nox_runtime_deinit(rt: ?*anyopaque) void {
    const state: *RuntimeState = @ptrCast(@alignCast(rt orelse return));
    // Faz S.3: SON bir kez döngü topla (bkz. `nox_cycle_collect`in belge
    // notu, eşiğe ulaşmamış kısa ömürlü programlar İÇİN), SONRA döngü
    // çözücünün KENDİ yan tablosunu (bkz. `cycle_gc`in belge notu) yok et —
    // o da AYNI `state.allocator()`ı kullanır, `debug_gpa.deinit()`DEN
    // ÖNCE yapılmalı (aksi halde deinit SONRASI bir kullanım-sonrası-
    // serbest-bırakma yazımı olurdu).
    nox_cycle_collect(rt);
    nox_cycle_deinit(rt);
    if (comptime !is_freestanding and !builtin.cpu.arch.isWasm()) {
        if (state.rcstat_on) dumpRcStats(state);
    }
    if (state.cb_deinit_hook) |hook| hook(rt);
    if (state.str_index_deinit) |hook| hook(rt);
    if (comptime !is_freestanding) @import("../stdout_flush.zig").flushStdout();
    // Faz [YENİ] (bkz. plan dosyası "RuntimeState'in 80x büyümesini
    // düzeltme"): `pool_ext` (VARSA) `state.allocator()` İLE (`WorkerPool.
    // create()`ın KULLANDIĞI AYNI allocator — bkz. onun belge notu)
    // tahsis edilmişti; `debug_gpa.deinit()`DEN ÖNCE serbest bırakılmalı
    // (aksi halde Debug modunda deinit SONRASI bir kullanım olurdu).
    // Havuzlanmış serbest ARC blokları `pool_ext` satırlarında da durabilir: önce onları bırak, sonra uzantıyı yık.
    nox_rc_pool_drain(rt);
    largeCacheDrain(@ptrCast(@alignCast(rt orelse return)));
    if (state.pool_ext) |ext| state.allocator().destroy(ext);
    // Faz F.0.2: AYNI gerekçe — Release modunun arena-havuzunda KALAN
    // `ArenaHandle`ler de `debug_gpa.deinit()`DEN ÖNCE serbest bırakılmalı
    // (bkz. `nox_arena_pool_drain`in belge notu, `lowlevel.zig`).
    nox_arena_pool_drain(rt);
    // GG.23: `NOX_STACK_PAINT` AYARLANMADIYSA (varsayılan) HİÇBİR ŞEY
    // YAZMAZ — bkz. `fiber_mod.printStackHwmMaxForResearch`in belge notu.
    fiber_mod.printStackHwmMaxForResearch(rt);
    // Faz F.0.2: `bootstrap_allocator`ı `debug_gpa.deinit()`DEN ÖNCE YAKALA —
    // `debug_gpa` bu alandan TAMAMEN AYRI OLDUĞUNDAN `deinit()`in `state`in
    // KENDİ belleğine bir etkisi YOK, AMA netlik İçİn erken yakalama TERCİH
    // edildi. `state.bootstrap_allocator`nın KENDİSİ (`injected_allocator`
    // DEĞİL) KULLANILIR — `nox_runtime_init`in argümansız çağrısında BU
    // HER ZAMAN `page_allocator`dır (bkz. `bootstrap_allocator`nın belge
    // notu), `state`i BOOTSTRAP EDEN allocator'IN AYNISIYLA yok etmek İçİn.
    const bootstrap_allocator = state.bootstrap_allocator;
    if (state.embed_roots_owned) {
        for (&state.embed_roots) |*slot| {
            if (slot.*) |r| bootstrap_allocator.free(std.mem.span(r));
            slot.* = null;
        }
        state.embed_roots_owned = false;
    }
    if (use_debug_allocator) {
        if (state.debug_gpa.deinit() == .leak) {
            diag_sink.report(rt, "nox runtime: memory leak detected\n", .{});
        }
    }
    destroyState(bootstrap_allocator, state);
}

/// v2.0 madde 9'un `nox_allocator_install` ABI'si (bkz. `lib_freestanding.
/// zig`nin `kernel_vtable`ı) İLE bulunan GERÇEK bir hata: `.alloc(u8,
/// size)` `u8`nin DOĞAL hizalamasını (1 bayt) İSTER — bu, page_allocator/
/// smp_allocator/DebugAllocator GİBİ MEVCUT allocator'ların HEPSİNİN
/// (İÇ uygulama detayı OLARAK) fazlasıyla KARŞILADIĞI, AMA Zig'in
/// allocator SÖZLEŞMESİNİN ASLA GARANTİ ETMEDİĞİ bir varsayımdı — `nox_
/// rc_alloc`nin `rc: *i64` (8-baytlık ARC refcount başlığı, `align(1)`
/// OLARAK İŞARETLENMEMİŞ) BU 8-bayt hizalamayı ÖRTÜK olarak VARSAYIYORDU.
/// SIKI PAKETLEYEN (`alignment`i harfiyen alan) bir bump allocator
/// enjekte edildiğinde (`nox-kernel-demo` reposunun Faz 6'sında, GERÇEK
/// bir QEMU çalıştırmasıyla BULUNDU — `s[0]` sonrası `s[1]`in tahsisi
/// 8'e HİZALANMAMIŞ bir adres alıyordu, `@alignCast`in Debug-modu GÜVENLİK
/// kontrolü #UD İLE PANİKLİYORDU) bu varsayım BOZULUYORDU. Düzeltme:
/// hizalamayı AÇIKÇA `@alignOf(usize)`e (8 bayt — TÜM ARC/liste/sınıf
/// başlıklarının GERÇEK ihtiyacı) SABİTLE — bu, DİĞER TÜM allocator'lar
/// İçİn SIFIR davranış DEĞİŞİKLİĞİDİR (zaten EN AZ bu kadar hizalıyorlardı).
/// `pub` — `nox_alloc`ın `state.allocator()`e GEÇTİĞİ hizalamayı DIŞA
/// açar: `nox_alloc` ile ALLOCATE edilmiş bir belleği `state.allocator().
/// free(...)` ile DOĞRUDAN (bu dosyanın KENDİ `nox_free`si HARİCİNDE)
/// serbest bırakan HERHANGİ bir çağıran (ör. `cycle_detector.zig`nin
/// `ChildrenBuf.deinit`ı) AYNI hizalamayı KULLANMAK ZORUNDADIR — aksi
/// halde Zig'in allocator SÖZLEŞMESİ İHLAL edilir (`DebugAllocator`
/// hosted'da BUNU GERÇEKTEN yakalar: "Allocation alignment 8 does not
/// match free alignment 1").
pub const nox_alloc_alignment = std.mem.Alignment.fromByteUnits(@alignOf(usize));

/// `size` bayt tahsis eder. Başarısızlıkta `null` döner.
const LARGE_CACHE_MIN: usize = 64 * 1024;
/// P1.4: net büyük-blok baytı bu kadar BÜYÜDÜĞÜNDE (son toplamadan beri) döngü toplama baskısı kalkar.
pub const GC_PRESSURE_BASE: usize = 64 * 1024 * 1024;
/// wasm/çıplak çekirdekte kapalı (tek iş parçacıklı, bellek bütçesi başka yoldan yönetilir).
const gc_pressure_on = !is_freestanding and !builtin.cpu.arch.isWasm();

inline fn noteLargeAlloc(state: *RuntimeState, size: usize) void {
    if (comptime !gc_pressure_on) return;
    if (size < LARGE_CACHE_MIN) return;
    addLargeBytes(state, size);
}

inline fn noteLargeFree(state: *RuntimeState, size: usize) void {
    if (comptime !gc_pressure_on) return;
    if (size < LARGE_CACHE_MIN) return;
    _ = state.gc_large_bytes.fetchSub(size, .monotonic);
}

/// Eşik denetimi YAPMADAN net bayt sayacına ekler (çağıran muhasebeye giren baytları zaten hesaplamıştır).
inline fn addLargeBytes(state: *RuntimeState, n: usize) void {
    const net = state.gc_large_bytes.fetchAdd(n, .monotonic) +% n;
    if (net >= state.gc_pressure_at.load(.monotonic)) state.gc_pressure.store(true, .monotonic);
}

/// Bir bloğun net sayaca KATKISI: eşik altı bloklar sayılmaz (tahsis/serbest bırakma ile aynı kural).
inline fn accountedLarge(size: usize) usize {
    return if (size >= LARGE_CACHE_MIN) size else 0;
}

/// `nox_list_realloc`ın yerinde (libc `realloc`) büyütmesi/küçültmesi için net bayt farkı. R1-P1.4: fark değil, ESKİ ve YENİ boyutun muhasebe katkıları arasındaki fark kullanılır; aksi halde
/// eşik altı bir fark (ör. `nox_list_reserve` ile küçük büyüme) sayılmaz, sonraki serbest bırakma ise tam boyutu düşer → işaretsiz sayaç taşar ve bayt baskısı bayrağı sürekli yanar.
pub fn noteLargeResize(state: *RuntimeState, old_size: usize, new_size: usize) void {
    if (comptime !gc_pressure_on) return;
    const was = accountedLarge(old_size);
    const now = accountedLarge(new_size);
    if (now > was) addLargeBytes(state, now - was) else if (was > now) _ = state.gc_large_bytes.fetchSub(was - now, .monotonic);
}

test "R1-P1.4: noteLargeResize eşik altı farkları ve eşiği geçen boyut değişimlerini doğru muhasebeler" {
    if (comptime !gc_pressure_on) return error.SkipZigTest;
    const rt = nox_runtime_init() orelse return error.InitFailed;
    defer nox_runtime_deinit(rt);
    const state: *RuntimeState = @ptrCast(@alignCast(rt));
    const big: usize = 300 * 1024;
    noteLargeAlloc(state, big);
    try std.testing.expectEqual(big, state.gc_large_bytes.load(.monotonic));
    // eşik altı (64 KiB'tan küçük) büyüme: yine de sayılmalı (eski ve yeni boyut ikisi de eşik üstünde)
    noteLargeResize(state, big, big + 100);
    try std.testing.expectEqual(big + 100, state.gc_large_bytes.load(.monotonic));
    // eşik altına küçülme: yalnızca sayılan kısım düşer
    noteLargeResize(state, big + 100, 70 * 1024);
    try std.testing.expectEqual(@as(usize, 70 * 1024), state.gc_large_bytes.load(.monotonic));
    noteLargeResize(state, 70 * 1024, 10 * 1024);
    try std.testing.expectEqual(@as(usize, 0), state.gc_large_bytes.load(.monotonic));
    // eşik altından eşik üstüne büyüme: yalnızca yeni boyut eklenir
    noteLargeResize(state, 10 * 1024, big);
    try std.testing.expectEqual(big, state.gc_large_bytes.load(.monotonic));
    noteLargeFree(state, big);
    try std.testing.expectEqual(@as(usize, 0), state.gc_large_bytes.load(.monotonic));
}
const LARGE_CACHE_SLOTS = 8;
const LARGE_CACHE_MAX_BYTES: usize = 64 * 1024 * 1024;
const use_large_cache = builtin.mode != .Debug and !is_freestanding;

/// v2.1.87 (TODO 3.5.3): büyük (>= 256 KiB) bloklar yerel hedeflerde libc `malloc`/`realloc`/`free` ile tahsis edilir. Neden: `realloc` büyük bloklarda
/// çekirdek sayfa yeniden eşlemesi kullanır (macOS `vm_copy`, Linux `mremap`) — `list.append` büyütmesi veri kopyalamadan ve yeni sayfa hatası olmadan
/// yerinde büyür (`nox_list_realloc`). Zig `SmpAllocator` bu platformlarda yeniden eşleme sunmaz. Debug (DebugAllocator denetimi), wasm, çıplak çekirdek
/// ve Windows (CRT `realloc` kopyalar, kazanç yok) eski yolda kalır. Tahsis/serbest bırakma yönü HER ZAMAN `size`a göre seçilir (aynı `size` ile eşleşmek zorunlu).
pub const LIBC_LARGE_MIN: usize = 256 * 1024;
pub const use_libc_large = builtin.mode != .Debug and !is_freestanding and !builtin.cpu.arch.isWasm() and builtin.os.tag != .windows and builtin.link_libc;

fn rawFreeBlock(state: *RuntimeState, bytes: [*]u8, size: usize) void {
    if (comptime use_libc_large) {
        if (size >= LIBC_LARGE_MIN) {
            std.c.free(bytes);
            return;
        }
    }
    state.allocator().rawFree(bytes[0..size], nox_alloc_alignment, @returnAddress());
}

fn largeCacheTake(state: *RuntimeState, size: usize) ?[*]u8 {
    state.large_cache_lock.lock();
    defer state.large_cache_lock.unlock();
    for (&state.large_cache_ptr, &state.large_cache_len) |*p, *l| {
        if (p.* != null and l.* == size) {
            const out = p.*;
            p.* = null;
            l.* = 0;
            return out;
        }
    }
    return null;
}

/// `true`: blok önbelleğe alındı (çağıran SERBEST BIRAKMAMALI).
fn largeCachePut(state: *RuntimeState, bytes: [*]u8, size: usize) bool {
    if (size > LARGE_CACHE_MAX_BYTES / 2) return false;
    state.large_cache_lock.lock();
    defer state.large_cache_lock.unlock();
    var total: usize = size;
    for (state.large_cache_len) |l| total += l;
    // Toplam sınırı aşılıyorsa en eski yuvaları (halka sırası) gerçekten bırak.
    while (total > LARGE_CACHE_MAX_BYTES) {
        const i = state.large_cache_next % LARGE_CACHE_SLOTS;
        state.large_cache_next +%= 1;
        if (state.large_cache_ptr[i]) |old| {
            total -= state.large_cache_len[i];
            rawFreeBlock(state, old, state.large_cache_len[i]);
            state.large_cache_ptr[i] = null;
            state.large_cache_len[i] = 0;
        }
    }
    var slot: ?usize = null;
    for (state.large_cache_ptr, 0..) |p, i| {
        if (p == null) {
            slot = i;
            break;
        }
    }
    const i = slot orelse blk: {
        const j = state.large_cache_next % LARGE_CACHE_SLOTS;
        state.large_cache_next +%= 1;
        if (state.large_cache_ptr[j]) |old| rawFreeBlock(state, old, state.large_cache_len[j]);
        break :blk j;
    };
    state.large_cache_ptr[i] = bytes;
    state.large_cache_len[i] = size;
    return true;
}

/// `nox_runtime_deinit` çağırır: önbellekteki büyük blokları ayırıcıya geri verir.
pub fn largeCacheDrain(state: *RuntimeState) void {
    if (!use_large_cache) return;
    state.large_cache_lock.lock();
    defer state.large_cache_lock.unlock();
    for (&state.large_cache_ptr, &state.large_cache_len) |*p, *l| {
        if (p.*) |old| rawFreeBlock(state, old, l.*);
        p.* = null;
        l.* = 0;
    }
}

pub export fn nox_alloc(rt: ?*anyopaque, size: usize) ?*anyopaque {
    const state: *RuntimeState = @ptrCast(@alignCast(rt orelse return null));
    noteLargeAlloc(state, size);
    if (comptime use_large_cache) {
        if (size >= LARGE_CACHE_MIN) {
            if (largeCacheTake(state, size)) |p| return p;
        }
    }
    if (comptime use_libc_large) {
        if (size >= LIBC_LARGE_MIN) return std.c.malloc(size);
    }
    const mem = state.allocator().alignedAlloc(u8, nox_alloc_alignment, size) catch return null;
    return mem.ptr;
}

/// Daha önce `nox_alloc(rt, size)` ile tahsis edilmiş belleği serbest bırakır.
/// `size`, tahsis anındaki ile birebir aynı olmalıdır (Zig allocator sözleşmesi).
/// `nox_alloc`nin AYNI, AÇIK hizalamasıyla (`rawFree`, Zig'in allocator
/// sözleşmesinin GEREKTİRDİĞİ ÜZERE, tahsis ANINDAKİYLE AYNI hizalamayı
/// BEKLER).
pub export fn nox_free(rt: ?*anyopaque, ptr: ?*anyopaque, size: usize) void {
    const p = ptr orelse return;
    const state: *RuntimeState = @ptrCast(@alignCast(rt orelse return));
    const bytes: [*]u8 = @ptrCast(p);
    noteLargeFree(state, size);
    if (comptime use_large_cache) {
        if (size >= LARGE_CACHE_MIN and largeCachePut(state, bytes, size)) return;
    }
    rawFreeBlock(state, bytes, size);
}

// Faz F.0.2 (bkz. plan dosyası "Allocator enjeksiyonu"): `nox_runtime_
// init_with_allocator(std.testing.allocator)`'ı KULLANIR — `std.testing.
// allocator`nin KENDİSİ bir leak-dedektörü OLDUĞUNDAN (Zig'in KENDİ
// `debug_allocator.zig` test paketinin `backing_allocator = std.testing.
// allocator` deseniyle AYNI, BAĞIMSIZ doğrulanmış teknik), bu test GÜÇLÜ
// bir kanıt sağlar: `RuntimeState`in KENDİ bootstrap tahsisi + `debug_gpa`nın
// İÇ sayfa istekleri + arena chunk'ları HEPSİNİN `nox_runtime_deinit`
// SONRASI DOĞRU şekilde `backing`e GERİ DÖNDÜĞÜNÜN kanıtıdır — TEK BİR
// sızıntı BİLE bu testi (Zig'in KENDİ test-runner'ının `std.testing.
// allocator` İçİn OTOMATİK yaptığı sızıntı denetimi YÜZÜNDEN) KIRMIZI
// yapar.
test "enjekte edilen bir allocator ile başlatılan runtime, HER şeyi (bootstrap + nox_alloc/free + arena) o allocator'a geri döndürür" {
    const rt = nox_runtime_init_with_allocator(std.testing.allocator) orelse return error.InitFailed;
    defer nox_runtime_deinit(rt);

    // nox_alloc/nox_free — Katman 1 yolu.
    const p1 = nox_alloc(rt, 64) orelse return error.AllocFailed;
    const bytes1: [*]u8 = @ptrCast(p1);
    bytes1[0] = 7;
    try std.testing.expectEqual(@as(u8, 7), bytes1[0]);
    nox_free(rt, p1, 64);

    // Arena yolu (`lowlevel:`) — `state.allocator()`ı çocuk/backing allocator
    // OLARAK KULLANIR, enjekte edilen allocator'ı ŞEFFAF olarak devralması
    // GEREKİR (bkz. `lowlevel.zig`nin belge notu, F.0.2 planının Tasarım
    // madde 4'ü).
    const arena = nox_arena_create(rt) orelse return error.ArenaCreateFailed;
    const p2 = nox_arena_alloc(arena, 128) orelse return error.ArenaAllocFailed;
    const bytes2: [*]u8 = @ptrCast(p2);
    bytes2[0] = 9;
    try std.testing.expectEqual(@as(u8, 9), bytes2[0]);
    nox_arena_destroy(rt, arena);
}

/// Bulundu (bkz. proje belleği "modül-seviyesi global durum" planı):
/// `RuntimeState.globals_blocks`in erişimcileri — QBE codegen `RuntimeState`in
/// KENDİSİNE (Zig struct'ı, ABI garantisi YOK) DOĞRUDAN bayt-ofseti İLE
/// erişemez (`nox_alloc`/`nox_free`nin AYNI `@ptrCast(@alignCast(...))`
/// deseni HARİÇ HİÇBİR alanına doğrudan erişilmez) — bu YÜZDEN diğer
/// TÜM opak `RuntimeState` alanları (`arena_pool`/`cycle_gc`) GİBİ, BURADA
/// da iki küçük `extern fn` GEREKİR. Asıl bayt-ofseti aritmetiği (HANGİ
/// global HANGİ ofsette) TAMAMEN derleyicinin (compiler/codegen_qbe/
/// globals.zig) KENDİ SORUMLULUĞUDUR — bu fonksiyonlar yalnızca OPAK
/// işaretçiyi taşır, hiçbir yorum yapmaz. Faz MN.3b: `g_worker_slot`e
/// göre dizinin İLGİLİ hücresine erişir — ABI DEĞİŞMEDİ (bkz. `globals_
/// blocks`in KENDİ belge notu).
///
/// Faz [YENİ] (bkz. plan dosyası "RuntimeState'in 80x büyümesini
/// düzeltme"): eskiden `g_worker_slot`u (threadlocal) KOŞULSUZ okurdu —
/// HER modül-global okuma/yazma HİÇ havuz KULLANMAYAN (EZİCİ ÇOĞUNLUKTAKİ)
/// programlarda BİLE macOS'un pahalı TLV mekanizmasını ÖDÜYORDU (bkz.
/// `arc.zig`nin `poolSlotFor`sinin AYNI bulgusu — ÖNCEKİ turda BURAYA
/// UYGULANMAMIŞTI). `poolSlotForGlobals` AYNI `pool_ever_active` kısayolunu
/// (VE AYNI `noinline`+`@branchHint(.unlikely)` ihtiyatını — basit bir
/// üçlü ifadenin LLVM tarafından koşulsuz-çağır+`csel`e DÖNÜŞTÜRÜLDÜĞÜ
/// `otool -tV` İLE DAHA ÖNCE KANITLANMIŞTI) kullanır.
noinline fn poolSlotForGlobals(state: *RuntimeState) usize {
    if (state.pool_ever_active.load(.monotonic)) {
        @branchHint(.unlikely);
        if (state.globals_shared) return 0;
        return currentWorkerSlot();
    }
    return 0;
}

pub export fn nox_globals_get(rt: ?*anyopaque) ?*anyopaque {
    const state: *RuntimeState = @ptrCast(@alignCast(rt orelse return null));
    return globalsBlockSlot(state, poolSlotForGlobals(state)).*;
}

pub export fn nox_globals_set(rt: ?*anyopaque, block: ?*anyopaque) void {
    const state: *RuntimeState = @ptrCast(@alignCast(rt orelse return));
    globalsBlockSlot(state, poolSlotForGlobals(state)).* = block;
}

test "tahsis edilen bellek yazılabilir/okunabilir ve serbest bırakılabilir" {
    const rt = nox_runtime_init() orelse return error.InitFailed;
    defer nox_runtime_deinit(rt);

    const ptr = nox_alloc(rt, 16) orelse return error.AllocFailed;
    const bytes: [*]u8 = @ptrCast(ptr);
    bytes[0] = 42;
    try std.testing.expectEqual(@as(u8, 42), bytes[0]);
    nox_free(rt, ptr, 16);
}

test "nox_free(null) güvenli bir hiçbir şey yapmama işlemidir" {
    const rt = nox_runtime_init() orelse return error.InitFailed;
    defer nox_runtime_deinit(rt);
    nox_free(rt, null, 0);
}

// Faz F.0.3 (bkz. plan dosyası "Panik/tanı çıktısı enjeksiyonu"): `diag_sink`
// KENDİ modülünde `test` bloğu TAŞIYAMADIĞINDAN (bkz. onun belge notu —
// `abi_layout.zig`nin AYNI, sıfır-test konvansiyonu), GERÇEK doğrulama
// BURADA yapılır — ZATEN noxrt_mod'un PARÇASI olan (test-keşfi ÇALIŞAN)
// `asap.zig`de. **NOT**: `nox_runtime_deinit`in sızıntı raporunu (GERÇEK
// bir `nox_alloc`+free-etmeme İLE) TETİKLEYEREK test etmek DENENDİ AMA
// `DebugAllocator`nin KENDİ, BAĞIMSIZ leak-log mekanizması (`std.log.err`
// ÜZERİNDEN) Zig test-runner'ının "N errors were logged" SAYACINI
// TETİKLEYİP TÜM `zig build test` adımını BAŞARISIZ ediyor (test'in KENDİ
// `try std.testing.expect(...)` iddiaları GEÇSE BİLE) — bu YÜZDEN BURADA
// `diag_sink.report`in KENDİSİ DOĞRUDAN çağrılır (TÜM GERÇEK çağrı
// sitelerinin — `nox_unhandled_exception`/leak-print/`nox_async_deadlock_
// abort`/OOM mesajları — KULLANDIĞI AYNI, TEK fonksiyon) — sitelerin
// KENDİSİ (`nox_runtime_deinit`in `diag_sink.report(rt, ...)` çağrısı)
// AYRICA doğrudan kod okumasıyla doğrulanmıştır.
threadlocal var g_test_diag_buf: [256]u8 = undefined;
threadlocal var g_test_diag_len: usize = 0;

fn fakeDiagSinkForTest(rt: ?*anyopaque, bytes: [*]const u8, len: usize) callconv(.c) void {
    _ = rt;
    const n = @min(len, g_test_diag_buf.len);
    @memcpy(g_test_diag_buf[0..n], bytes[0..n]);
    g_test_diag_len = n;
}

test "Faz F.0.3: kayıtlı bir sahte diag sink, diag_sink.report'un GERÇEK hedefi olur" {
    g_test_diag_len = 0;
    diag_sink.nox_register_diag_sink(fakeDiagSinkForTest);
    defer diag_sink.nox_register_diag_sink(null); // test-yalıtımı — SONRAKİ testleri ETKİLEMESİN.

    diag_sink.report(null, "test tani mesaji {d}\n", .{7});

    try std.testing.expect(g_test_diag_len > 0);
    try std.testing.expect(std.mem.indexOf(u8, g_test_diag_buf[0..g_test_diag_len], "test tani mesaji 7") != null);
}

test "Faz F.0.3 — kırmızı-takım: kayıt YAPILMAZSA sahte sink BOŞ kalır (VARSAYILAN stderr'e gider)" {
    g_test_diag_len = 0;
    // BİLİNÇLİ olarak `nox_register_diag_sink` ÇAĞRILMAZ — kaydın GERÇEKTEN
    // load-bearing OLDUĞUNUN kanıtı (yukarıdaki testin AKSİNE) — mesaj
    // GERÇEK stderr'e gider (`defaultStderrSink`), sahte tampona DEĞİL.
    diag_sink.report(null, "bu mesaj varsayilan stderr'e gitmeli\n", .{});
    try std.testing.expectEqual(@as(usize, 0), g_test_diag_len);
}

test "arcOwnerThreadOk: aynı iş parçacığından tekrarlanan çağrılar hep true döner" {
    if (!debug_thread_check) return;
    var state: RuntimeState = .{ .debug_gpa = if (use_debug_allocator) .init else {} };
    defer if (use_debug_allocator) {
        _ = state.debug_gpa.deinit();
    };
    try std.testing.expect(arcOwnerThreadOk(&state));
    try std.testing.expect(arcOwnerThreadOk(&state));
    try std.testing.expect(arcOwnerThreadOk(&state));
}

test "arcOwnerThreadOk: Faz X.3 — gerçek bir farklı-iş-parçacığı ihlali YAKALANIR" {
    // Bu, X.3'ün TÜM amacının SOMUT kanıtıdır: `state.arc_owner_pool` ANA
    // iş parçacığında SABİTLENDİKTEN SONRA, GERÇEKTEN SPAWN edilmiş AYRI
    // bir OS iş parçacığından (`std.Thread.spawn` — sahte/simüle EDİLMEMİŞ)
    // AYNI `state`e yapılan bir çağrı `false` DÖNMELİDİR — `nox_rc_alloc`/
    // `nox_rc_free_payload`nin `std.debug.assert`i tam da BUNU YAKALAR.
    if (!debug_thread_check) return;
    var state: RuntimeState = .{ .debug_gpa = if (use_debug_allocator) .init else {} };
    defer if (use_debug_allocator) {
        _ = state.debug_gpa.deinit();
    };

    try std.testing.expect(arcOwnerThreadOk(&state)); // ana iş parçacığı SAHİP olur

    const Ctx = struct {
        state: *RuntimeState,
        result: bool = undefined,
        fn run(self: *@This()) void {
            self.result = arcOwnerThreadOk(self.state);
        }
    };
    var ctx = Ctx{ .state = &state };
    const t = try std.Thread.spawn(.{}, Ctx.run, .{&ctx});
    t.join();

    try std.testing.expect(!ctx.result); // FARKLI iş parçacığı — İHLAL doğru YAKALANDI
}

test "v2.1.60: büyük blok önbelleği — aynı boyutlu serbest bırak/ayır AYNI bloğu döndürür (Release); Debug'da kapalı" {
    if (!use_large_cache) return error.SkipZigTest;
    const rt = nox_runtime_init() orelse return error.InitFailed;
    defer nox_runtime_deinit(rt);
    const a = nox_alloc(rt, 1 << 20) orelse return error.AllocFailed;
    nox_free(rt, a, 1 << 20);
    const b = nox_alloc(rt, 1 << 20) orelse return error.AllocFailed;
    try std.testing.expectEqual(a, b);
    // Farklı boyut: önbellek eşleşmez, yeni blok.
    const c = nox_alloc(rt, (1 << 20) + 4096) orelse return error.AllocFailed;
    try std.testing.expect(c != b);
    nox_free(rt, b, 1 << 20);
    nox_free(rt, c, (1 << 20) + 4096);
}
