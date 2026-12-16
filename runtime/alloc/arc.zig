//! Nox Katman 2 (ARC) çalışma zamanı — AGENTS.md §8.
//!
//! Katman 1'in (`asap.zig`) üzerine ince bir referans sayacı katmanı ekler.
//! Her ARC nesnesi, gövdesinden (payload) hemen önce görünmez 8 baytlık bir
//! refcount alanı taşır; `nox_rc_alloc`'un döndürdüğü işaretçi her zaman
//! PAYLOAD'ın başlangıcıdır — çağıran QBE kodu refcount başlığının
//! varlığından tamamen habersizdir (aynı işaretçi hem Katman 1'in ASAP
//! kararı hem Katman 2'nin ARC kararı için tekdüze kullanılabilir: ASAP
//! durumunda nesne yalnızca bir kez `nox_rc_release` alır ve 1→0 olup hemen
//! serbest kalır; ARC durumunda takma ad/alan ataması gibi noktalarda ek
//! `nox_rc_retain` çağrıları sayaç 1'in üstüne çıkarır).
//!
//! İlke #6: allocator/bağlam (`rt`) burada da her zaman açık parametredir.
//!
//! **Sabit büyüklük-sınıflı serbest liste havuzu (performans fazı):**
//! `oop_arc_churn` benchmark'ının profillenmesi (bkz. nox-teknik-
//! spesifikasyon.md), örneklerin ~%45'inin `smp_allocator`ın kendi tahsis/
//! serbest bırakma overhead'inde (sistem çağrıları/kilitleme/bookkeeping)
//! geçtiğini gösterdi — Nox nesneleri (sınıf/liste) tipik olarak KÜÇÜKTÜR
//! (birkaç 8-baytlık alan) ve döngülerde SIK sIK inşa edilip yıkılır, bu da
//! genel amaçlı ayırıcıyı gereksiz yere zorlar. Çözüm: `nox_rc_alloc`/
//! `nox_rc_free_payload`, boyutu `POOL_NUM_CLASSES` sabit sınıftan birine
//! (16, 32, 64, ... bayt, ikiye katlanarak) denk düşen nesneler için genel
//! ayırıcıya HİÇ gitmeden kendi aralarında geri dönüştürülen basit bir
//! serbest liste (bkz. `asap.zig`'in `RuntimeState.pool_free_lists`i)
//! kullanır — serbest bırakılan bir blok gerçekten `free`lenmez, kendi
//! sınıfının listesine (bloğun İLK 8 baytına bir `next` işaretçisi yazarak —
//! minimum blok boyutu HER ZAMAN >=16 bayttır, bu güvenlidir) eklenir;
//! sonraki AYNI sınıftan bir tahsis bu listeden POPLANIR.
//!
//! **Yalnızca Release modlarında aktif** (`use_pool`) — Debug modunda HER
//! tahsis/serbest bırakma DOĞRUDAN `asap.nox_alloc`/`nox_free`e (ve dolayısıyla
//! `DebugAllocator`a) gider, DEĞİŞMEDEN; bu, dört gerçek ARC hatasının
//! yakalanmasını sağlayan güvenlik ağını (bkz. `asap.zig`'in modül üstü notu)
//! KORUR — havuzlama, bir bloğu "serbest" gösterip aslında canlı tutarak bu
//! tespiti ZAYIFLATIRDI (ör. bir kullanım-sonrası-serbest-bırakma hatası,
//! DebugAllocator'a hiç ULAŞMADAN havuzda sessizce veri bozulmasına dönüşürdü).
//!
//! **Bilinçli kabul edilen ödünleşim:** havuzlanan bloklar programın ÖMRÜ
//! BOYUNCA asla işletim sistemine geri verilmez (`nox_runtime_deinit` onları
//! GEZİP serbest BIRAKMAZ) — Release modunda sızıntı tespiti zaten YOK ve
//! `main` işlemi hemen ardından sonlandırdığından (bkz. `genMainAsync`/
//! `genMain`), bu güvenlidir (OS, işlem çıkışında tüm belleği geri alır).
//! Klasik havuz/thread-cache ayırıcılarla (tcmalloc/jemalloc) AYNI, iyi
//! bilinen ödünleşim — tepe bellek kullanımı biraz artabilir, ama v0.1
//! kapsamında kabul edilebilir.

const std = @import("std");
const builtin = @import("builtin");
const abi_ptr = @import("../abi_ptr.zig");
const atomic64 = @import("../async_rt/atomic64.zig");
const asap = @import("asap.zig");
const lowlevel = @import("lowlevel.zig");
const dispatch_registry = @import("dispatch_registry.zig");
const abi_layout = @import("abi_layout");

/// Faz F.0.7 (bkz. plan dosyası "Kritik düzeltme #3"in çözümü):
/// `enqueueAndMaybePump`in `std.heap.page_allocator` yedeğini gate'lemek
/// İçİn.
const is_freestanding = builtin.os.tag == .freestanding or builtin.os.tag == .other;

/// Faz P1.2: `../../shared/abi_layout.zig`den RE-EXPORT (derleyiciyle
/// PAYLAŞILAN TEK doğruluk kaynağı) — yerel alias adı KORUNUR ki bu
/// dosyanın ~6 kullanım sitesi değişmeden kalsın.
const HEADER_SIZE = abi_layout.ARC_HEADER_SIZE;
const use_pool = builtin.mode != .Debug;

/// `total_size` (HEADER_SIZE dahil) için bir havuz sınıfı İNDEKSİ döner —
/// sınıflar `16 << idx` bayt (16, 32, 64, ...); `POOL_NUM_CLASSES`i aşan
/// (varsayılan sınırla 16*2^9 = 8192 bayt üstü) boyutlar İÇİN `null` döner
/// (havuzlanmaz, doğrudan genel ayırıcıya gider — ör. çok büyük listeler).
fn poolClassIndex(total_size: usize) ?usize {
    // B1/I4: eski döngü (en çok POOL_NUM_CLASSES yineleme) yerine O(1): sınıf = ceil(log2(boyut)) - 4 (16 baytın altı sınıf 0). Eşdeğerlik birim testle doğrulanır.
    if (total_size == 0) return null;
    if (total_size <= 16) return 0;
    const idx: usize = @as(usize, @bitSizeOf(usize)) - @clz(total_size - 1) - 4;
    if (idx >= asap.POOL_NUM_CLASSES) return null;
    return idx;
}

fn poolClassSize(idx: usize) usize {
    return @as(usize, 16) << @intCast(idx);
}

/// Faz [YENİ] (bkz. plan dosyası "İki gerçek performans regresyonunu
/// düzeltme"): `nox_rc_alloc`/`nox_rc_free_payload`nin İKİSİ de kullanır.
/// **`noinline` OLARAK İŞARETLENMESİ BİLİNÇLİDİR VE LOAD-BEARING'DİR** —
/// İLK denemede BU basit bir üçlü ifade OLARAK (`if (cond) asap.
/// currentWorkerSlot() else 0`) YAZILDIĞINDA, `otool -tV` İLE derlenmiş
/// binary'nin GERÇEK assembly'si okunduğunda LLVM'in `currentWorkerSlot()`
/// (SAF/yan-etkisiz göründüğü İçİn) çağrısını dallanmadan ÖNCE KOŞULSUZ
/// yürütüp (`blr`, TLV thunk'ına) SONUCU bir `csel` İLE 0 İLE SEÇTİĞİ
/// (if-dönüştürme/dallanma-yerine-seçme optimizasyonu) GÖZLEMLENDİ — TAM
/// OLARAK önlemek istediğimiz pahalı TLV erişimini HÂLÂ HER ÇAĞRIDA
/// ÇALIŞTIRIYORDU, düzeltmeyi TAMAMEN etkisiz kılıyordu (`list_release_
/// overhead` ölçümünde SIFIR iyileşme İLE DOĞRULANDI). `noinline`, GERÇEK
/// bir çağrı SINIRI (opak, LLVM'in içini GÖREMEYECEĞİ) kurarak BUNU
/// ÖNLER — düzeltme SONRASI `csel` ORTADAN KALKTI, `blr` YALNIZCA
/// `pool_ever_active == true` dalında ÜRETİLDİ (TEKRAR `otool -tV` İLE
/// doğrulandı).
/// v1.142.17 (`nox_str_append`): `payload` baytlık bir `nox_rc_alloc` isteği havuz sınıfına sığar mı?
pub fn poolFits(payload: usize) bool {
    if (!use_pool) return false;
    return poolClassIndex(payload + HEADER_SIZE) != null;
}

/// Havuzlu bir tahsisin gerçekte kullanabileceği yük boyutu (sınıf boyutu − başlık); havuzsuzsa `payload`.
/// Aynı sınıfa düştüğü sürece serbest bırakma boyutu değişmediğinden yerinde büyütme güvenlidir.
pub fn poolSlotPayloadSize(payload: usize) usize {
    if (use_pool) {
        if (poolClassIndex(payload + HEADER_SIZE)) |idx| return poolClassSize(idx) - HEADER_SIZE;
    }
    return payload;
}

/// v2.9.7 (F4.4): küçük sınıflarda (16..128 bayt) boş havuz, genel ayırıcıdan tek blok yerine `SLAB_BYTES`lik bir dilimle doldurulur:
/// dilimin ilk bloğu dilim zinciri bağlantısıdır, ikincisi döndürülür, kalanlar serbest listeye eklenir (500 bin düğümlük bağlı liste
/// kurulumunda düğüm başına ~25 ns → ~5 ns). Bu sınıfların blokları yalnız dilimlerden gelir; `nox_rc_pool_drain` dilimleri toptan
/// bırakır, serbest liste düğümlerini tek tek bırakmaz.
pub const SLAB_BYTES: usize = 16 * 1024;
pub const SLAB_MAX_CLASS: usize = 3;

fn slabRefill(rt: ?*anyopaque, prow: *asap.PoolFreeListRow, idx: usize) ?*anyopaque {
    const csz = poolClassSize(idx);
    const raw = asap.nox_alloc(rt, SLAB_BYTES) orelse return null;
    const bytes: [*]u8 = @ptrCast(raw);
    const hdr: *asap.PoolNode = @ptrCast(@alignCast(raw));
    hdr.* = .{ .next = prow.slabs };
    prow.slabs = hdr;
    var head: ?*asap.PoolNode = prow.classes[idx];
    var off: usize = SLAB_BYTES - csz;
    while (off > csz) : (off -= csz) {
        const node: *asap.PoolNode = @ptrCast(@alignCast(bytes + off));
        node.* = .{ .next = head };
        head = node;
    }
    prow.classes[idx] = head;
    return @ptrCast(bytes + csz);
}

noinline fn poolSlotFor(state: *asap.RuntimeState) usize {
    if (state.pool_ever_active.load(.monotonic)) {
        @branchHint(.unlikely);
        return asap.currentWorkerSlot();
    }
    return 0;
}

/// `payload_size` baytlık bir nesne + görünmez 8 baytlık refcount başlığı
/// tahsis eder; refcount 1 ile başlar. Döndürülen işaretçi PAYLOAD'ın
/// başlangıcıdır. Başarısızlıkta `null` döner. Release modunda önce havuzdan
/// (bkz. modül üstü not) karşılamayı dener; havuz boşsa (ya da nesne
/// havuzlanamayacak kadar büyükse) genel ayırıcıdan TAM SINIF BÜYÜKLÜĞÜNDE
/// (istenenden fazla olabilir — bu blok daha sonra AYNI sınıfa geri
/// dönecektir) bir blok alır.
pub export fn nox_rc_alloc(rt: ?*anyopaque, payload_size: usize) ?*anyopaque {
    // Faz X.3 (bkz. `asap.RuntimeState.arc_owner_pool`nin belge notu):
    // Debug modunda BU rt'nin ARC işlemlerine dokunan iş parçacığının
    // HER ZAMAN AYNI olduğunu doğrular — ihlal EDİLİRSE burada, gerçek
    // bir data-race'e İLERLEMEDEN, KESİN bir panikle DURUR.
    if (rt) |r| std.debug.assert(asap.arcOwnerThreadOk(@ptrCast(@alignCast(r))));
    const total = payload_size + HEADER_SIZE;
    if (rt) |r| {
        const st: *asap.RuntimeState = @ptrCast(@alignCast(r));
        if (st.mem_stats_on) {
            _ = st.mem_allocs.fetchAdd(1, .monotonic);
            _ = st.mem_bytes.fetchAdd(payload_size, .monotonic);
        }
    }
    if (use_pool) {
        if (poolClassIndex(total)) |idx| {
            const state: *asap.RuntimeState = @ptrCast(@alignCast(rt orelse return null));
            // Faz MN.10: `pool_free_lists[slot]`, ÇAĞIRAN OS iş
            // parçacığının KENDİ satırıdır (bkz. `asap.currentWorkerSlot`
            // — 1-iş-parçacığı-1-slot değişmezi, `worker_pool.zig`nin
            // `setWorkerSlot` çağrı siteleriyle GARANTİ edilir) — SADECE
            // BU iş parçacığı BU satıra YAZAR, kilit GEREKMEZ (`globals_
            // blocks`İLE AYNI desen, bkz. `asap.zig`nin `pool_free_lists`
            // belge notu). Faz [YENİ] (bkz. plan dosyası "İki gerçek
            // performans regresyonunu düzeltme"): `asap.currentWorkerSlot()`
            // (threadlocal, macOS'ta pahalı bir TLV thunk çağrısı) HİÇ
            // `WorkerPool` YARATILMAMIŞ (`state.pool_ever_active == false`)
            // programlarda TAMAMEN ATLANIR — BÖYLE bir programda slot
            // ZATEN HER ZAMAN 0'dır (bkz. `pool_ever_active`nin belge notu).
            const slot = if (!state.pool_ever_active.load(.monotonic)) @as(usize, 0) else poolSlotFor(state); // B1/I4: havuzsuz programda `noinline` çağrı atlanır (`releaseStateForRt` ile aynı kısa yol)
            const prow = asap.poolFreeListsRow(state, slot);
            const row = &prow.classes;
            const popped = row[idx];
            if (popped) |node| row[idx] = node.next;
            const base: *anyopaque = if (popped) |node| @ptrCast(node) else if (idx <= SLAB_MAX_CLASS) (slabRefill(rt, prow, idx) orelse return null) else (asap.nox_alloc(rt, poolClassSize(idx)) orelse return null);
            const rc: *i64 = @ptrCast(@alignCast(base));
            rc.* = 1;
            const base_bytes: [*]u8 = @ptrCast(base);
            return base_bytes + HEADER_SIZE;
        }
    }
    const base = asap.nox_alloc(rt, total) orelse return null;
    const rc: *i64 = @ptrCast(@alignCast(base));
    rc.* = 1;
    const base_bytes: [*]u8 = @ptrCast(base);
    return base_bytes + HEADER_SIZE;
}

/// B1-1: satır içi retain/release sayacı (`id = heap_kind * 2 + (0 retain | 1 release)`). Yalnızca `NOX_RC_STATS=1` ile derlenen programlar çağırır; çalışma zamanında da `NOX_RC_STATS=1` yoksa hiçbir şey yapmaz.
pub export fn nox_rcstat(rt: ?*anyopaque, id: i64) void {
    const st: *asap.RuntimeState = @ptrCast(@alignCast(rt orelse return));
    if (!st.rcstat_on) return;
    st.rcstat[@as(usize, @intCast(id)) & 63] += 1;
}

/// `nox.mem.stats()` için: `which` 0 = tahsis sayısı, 1 = serbest bırakılan blok sayısı, 2 = tahsis edilen toplam yük baytı.
/// İLK çağrı sayımı BAŞLATIR (sayaçlar sıfırdan başlar) ve 0 döner; böylece ölçülecek koddan önce bir kez `stats()` çağrılır.
pub export fn nox_mem_stat(rt: ?*anyopaque, which: i64) i64 {
    const st: *asap.RuntimeState = @ptrCast(@alignCast(rt orelse return 0));
    if (!st.mem_stats_on) {
        st.mem_stats_on = true;
        asap.refreshFastAlloc(st);
        return 0;
    }
    const v: usize = switch (which) {
        0 => st.mem_allocs.load(.monotonic),
        1 => st.mem_frees.load(.monotonic),
        2 => st.mem_bytes.load(.monotonic),
        else => 0,
    };
    return @intCast(v);
}

test "nox_mem_stat: ilk çağrı sayımı başlatır; sonra tahsis/serbest bırakma sayılır" {
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    const before = nox_rc_alloc(rt, 16) orelse return error.AllocFailed; // sayım kapalı: sayılmaz
    try std.testing.expectEqual(@as(i64, 0), nox_mem_stat(rt, 0)); // sayımı başlatır
    const a = nox_rc_alloc(rt, 40) orelse return error.AllocFailed;
    const b = nox_rc_alloc(rt, 24) orelse return error.AllocFailed;
    try std.testing.expectEqual(@as(i64, 2), nox_mem_stat(rt, 0));
    try std.testing.expectEqual(@as(i64, 64), nox_mem_stat(rt, 2));
    nox_rc_free_payload(rt, a, 40);
    try std.testing.expectEqual(@as(i64, 1), nox_mem_stat(rt, 1));
    nox_rc_free_payload(rt, b, 24);
    nox_rc_free_payload(rt, before, 16); // sayım açıkken serbest bırakılan eski blok da sayılır
    try std.testing.expectEqual(@as(i64, 3), nox_mem_stat(rt, 1));
}

/// v2.0 madde 6 (bkz. plan dosyası §5, Model B): `ptr[T]`in heap-yönetimli
/// `T` İçİn `ptr_read`/`ptr_write`inin memcpy-tabanlı KOPYALAMA adımı —
/// düz, ARC-farkında OLMAYAN bir bayt kopyası (RETAIN sorumluluğu tamamen
/// ÇAĞIRAN TARAFTADIR — codegen KOPYALADIKTAN SONRA iç içe heap alanlarını
/// AYRICA retain eder, bkz. `calls.zig`nin `genTypedPtrReadClass`ı).
/// `dst`/`src` HİÇBİR ZAMAN ÇAKIŞMAZ (`dst` HER ZAMAN TAZE bir `nox_rc_
/// alloc` tahsisi, `src` KULLANICININ KENDİ, BAĞIMSIZ adresidir).
pub export fn nox_raw_memcpy(dst: ?*anyopaque, src: ?*anyopaque, len: usize) void {
    if (len == 0) return;
    const d: [*]u8 = @ptrCast(dst orelse return);
    const s: [*]const u8 = @ptrCast(src orelse return);
    @memcpy(d[0..len], s[0..len]);
}

/// v2.1.111 (TODO 5.3): QBE IL'de atomik komut yoktur; M:N çalışma zamanı açıkken QBE codegen'i ARC sayacı artırım/azaltımını bu çağrılara çevirir
/// (LLVM'in `atomicrmw add/sub acq_rel`inin AYNISI). İŞLEM-SONRASI değeri döner.
pub export fn nox_atomic_rc_add(addr: *i64, imm: i64) i64 {
    return atomic64.rmw(i64, .add, addr, imm) +% imm;
}

pub export fn nox_atomic_rc_sub(addr: *i64, imm: i64) i64 {
    return atomic64.rmw(i64, .sub, addr, imm) -% imm;
}

/// Refcount'u bir artırır (bir değer başka bir isme/alana atandığında).
/// Faz MN.1 (bkz. plan dosyası "LLVM-only atomic ARC"): bu fonksiyon
/// ZATEN gerçek bir çağrı (inline EDİLMİYOR — bkz. `codegen_qbe/
/// ownership.zig`nin `emitInlineRetain`si, HIZLI yol AYRI), bu YÜZDEN
/// KOŞULSUZ atomic yapmanın maliyeti SIFIR ek çağrı — SADECE ZATEN
/// yapılan bir çağrıda birkaç ekstra çevrim. `noxrt.o` TEK (bkz.
/// `main.zig`nin HEM QBE HEM LLVM yolunda AYNI `noxrt_path`yi bağlaması)
/// — build bayrağı YOK, `--release` OLMADAN da ATOMİK, davranış AYNI
/// (atomiklik non-atomic'in GÖZLEMLENEBİLİR bir DAVRANIŞ FARKI yaratmadığı
/// tek-iş-parçacıklı bir bağlamda hiçbir şeyi BOZMAZ).
pub export fn nox_rc_retain(ptr: ?*anyopaque) void {
    const p = ptr orelse return;
    if (comptime builtin.cpu.arch.isWasm()) {
        // wasm32: Zig 64-bit atomik RMW'yi derlemez; `atomic64` ya satır içi `i64.atomic.*` (iş parçacıklı kip) ya da düz erişim (tek iş parçacıklı) kullanır.
        _ = atomic64.rmw(i64, .add, refcountOf(p), 1);
        return;
    }
    const rc: *std.atomic.Value(i64) = @ptrCast(refcountOf(p));
    _ = rc.fetchAdd(1, .acq_rel);
}

/// Refcount'u bir azaltır; sıfıra ya da altına düşerse tüm bloğu (başlık
/// dahil) serbest bırakır. `payload_size`, `nox_rc_alloc`'a verilenle
/// birebir aynı olmalıdır.
pub export fn nox_rc_release(rt: ?*anyopaque, ptr: ?*anyopaque, payload_size: usize) void {
    if (ptr == null) return;
    if (nox_rc_predecrement(ptr) != 0) nox_rc_free_payload(rt, ptr, payload_size);
}

/// Refcount'u bir azaltır ama belleği SERBEST BIRAKMAZ — yalnızca sıfıra ya
/// da altına düşüp düşmediğini bildirir (1: düştü, 0: hâlâ canlı). Sınıf
/// örnekleri için üretilen `$ClassName_release` (bkz. codegen_qbe/codegen.zig,
/// `genClassRelease`) bunu, iç içe (sınıf tipli) alanları belleği gerçekten
/// serbest bırakmadan ÖNCE özyinelemeli olarak serbest bırakabilmek için
/// `nox_rc_release`'den ayrıştırılmış olarak kullanır.
pub export fn nox_rc_predecrement(ptr: ?*anyopaque) i32 {
    const p = ptr orelse return 0;
    // `fetchSub` işlem-ÖNCESİ değeri döner (`old`); eski kodun `rc.* <= 0`
    // (post-decrement) karşılaştırması `old <= 1`e denk düşer.
    const old = if (comptime builtin.cpu.arch.isWasm()) blk: {
        break :blk atomic64.rmw(i64, .sub, refcountOf(p), 1);
    } else blk: {
        const rc: *std.atomic.Value(i64) = @ptrCast(refcountOf(p));
        break :blk rc.fetchSub(1, .acq_rel);
    };
    // v1.142.14: döngü çözücünün bayrakları (kök yuvası/renk/buffered) başlık
    // kelimesinin YÜKSEK 32 bitinde yaşar (bkz. `cycle_detector.zig` modül üstü
    // notu) — sıfır testi yalnızca refcount'u (düşük 32 bit) görmelidir.
    return if ((old & 0xFFFF_FFFF) <= 1) 1 else 0;
}

/// `nox_rc_predecrement` 1 döndürdükten SONRA belleği (başlık dahil) gerçekten
/// serbest bırakır. `payload_size`, `nox_rc_alloc`'a verilenle birebir aynı
/// olmalıdır. Release modunda (bkz. modül üstü not) "serbest bırakmak"
/// GENEL ayırıcıya gitmek DEĞİL, bloğu KENDİ büyüklük sınıfının serbest
/// listesine eklemektir — `total_size` `nox_rc_alloc`daki İLE AYNI sınıfa
/// deterministik olarak eşleneceğinden (aynı boyut her zaman aynı sınıf),
/// bu blok yalnızca AYNI sınıftan bir sonraki tahsiste güvenle geri
/// dönüştürülür. Faz MN.10: blok, ÇAĞIRAN (serbest bırakan) OS iş
/// parçacığının KENDİ `pool_free_lists` satırına GİDER — bu, nesneyi
/// TAHSİS EDEN iş parçacığıYLA AYNI OLMAK ZORUNDA DEĞİLDİR (bir fiber
/// work-stealing İLE göç ETMİŞ olabilir); bu GÜVENLİDİR (bkz. `nox_rc_
/// alloc`nin AYNI notu), sadece nesnenin geri dönüştürüleceği HAVUZ
/// satırını DEĞİŞTİRİR (bkz. `asap.zig`nin `pool_free_lists` belge notu,
/// "bilinçli kabul edilen ödünleşim").
/// Release modunda havuzlanan (bkz. `use_pool`) serbest ARC bloklarını genel ayırıcıya geri verir. `nox_runtime_deinit` çağırır:
/// havuz hiçbir zaman boşaltılmazsa, enjekte edilmiş bir ayırıcı (host ayırıcısı, `testing.allocator`) bu blokları çalışma zamanı
/// yok edildikten sonra bile "canlı" görür. Yalnızca serbest listelerdeki bloklar bırakılır; hâlâ canlı nesneler (uygulama hatası) etkilenmez.
pub export fn nox_rc_pool_drain(rt: ?*anyopaque) void {
    if (!use_pool) return;
    const state: *asap.RuntimeState = @ptrCast(@alignCast(rt orelse return));
    var slot: usize = 0;
    const slots: usize = if (state.pool_ext != null) asap.MAX_POOL_WORKERS else 1;
    while (slot < slots) : (slot += 1) {
        const row = asap.poolFreeListsRow(state, slot);
        var idx: usize = 0;
        while (idx < asap.POOL_NUM_CLASSES) : (idx += 1) {
            var cur = row.classes[idx];
            row.classes[idx] = null;
            if (idx <= SLAB_MAX_CLASS) continue; // dilim blokları: dilimler aşağıda toptan bırakılır
            while (cur) |node| {
                cur = node.next;
                asap.nox_free(rt, @ptrCast(node), poolClassSize(idx));
            }
        }
    }
    slot = 0;
    while (slot < slots) : (slot += 1) {
        const row = asap.poolFreeListsRow(state, slot);
        var sc = row.slabs;
        row.slabs = null;
        while (sc) |s| {
            sc = s.next;
            asap.nox_free(rt, @ptrCast(s), SLAB_BYTES);
        }
    }
}

pub export fn nox_rc_free_payload(rt: ?*anyopaque, ptr: ?*anyopaque, payload_size: usize) void {
    const p = ptr orelse return;
    // Faz X.3 — bkz. `nox_rc_alloc`nin AYNI notu.
    if (rt) |r| std.debug.assert(asap.arcOwnerThreadOk(@ptrCast(@alignCast(r))));
    const bytes: [*]u8 = @ptrCast(p);
    const base = bytes - HEADER_SIZE;
    const total = payload_size + HEADER_SIZE;
    if (rt) |r| {
        const st: *asap.RuntimeState = @ptrCast(@alignCast(r));
        if (st.mem_stats_on) _ = st.mem_frees.fetchAdd(1, .monotonic);
    }
    if (use_pool) {
        if (poolClassIndex(total)) |idx| {
            const state: *asap.RuntimeState = @ptrCast(@alignCast(rt orelse return));
            const node: *asap.PoolNode = @ptrCast(@alignCast(base));
            // Faz MN.10 — bkz. `nox_rc_alloc`nin AYNI notu. Faz [YENİ] —
            // bkz. `nox_rc_alloc`nin AYNI `pool_ever_active` kısa-yolu notu.
            const slot = if (!state.pool_ever_active.load(.monotonic)) @as(usize, 0) else poolSlotFor(state); // B1/I4: havuzsuz programda `noinline` çağrı atlanır (`releaseStateForRt` ile aynı kısa yol)
            const row = &asap.poolFreeListsRow(state, slot).classes;
            node.* = .{ .next = row[idx] };
            row[idx] = node;
            return;
        }
    }
    asap.nox_free(rt, base, total);
}

/// v3 madde 3 (ownership/ptr[T] red-team, bkz. nox-teknik-spesifikasyon.md
/// ilgili bölüm): `list[ClassType]`/`dict[K, ClassType]` alanları İÇEREN
/// bir sınıfın `$ClassName_gc_free`si (döngü çözücünün `collectWhite`'ı
/// TARAFINDAN çağrılır, bkz. `runtime/alloc/cycle_detector.zig`nin AYNI
/// fonksiyonun belge notu — "gc_free ASLA sınıf-tipli çocuklara
/// DOKUNMAMALI, onlar SADECE collectWhite'ın KENDİ özyinelemesiyle
/// İŞLENMELİDİR") İÇİN — `list[ClassType]` alanının KENDİSİNİ (liste
/// YAPISI) serbest bırakır, AMA İÇİNDEKİ HER elemanın refcount'una HİÇ
/// DOKUNMAZ. **DÜZELTME (GERÇEK, `runtime/alloc/cycle_detector.zig`nin
/// KENDİ birim testiyle BULUNAN bir hata):** `genClassGcFree`nin ÖNCEDEN
/// bu alanlar İçİn çağırdığı NORMAL `releaseValueIfSet` (→ `$List_
/// ClassName_release` → HER elemanı `nox_rc_release_enqueue_fixed`
/// ARACILIĞIYLA `$ClassName_release`e — DOLAYISIYLA `nox_cycle_possible_
/// root`a — GÖNDERİR) trial-deletion'ın ZATEN SIFIRA indirdiği bir
/// çocuğun refcount'unu TEKRAR azaltıp `nox_cycle_possible_root`u
/// TEKRAR tetikliyordu — bu, `collectWhite`in KENDİ worklist'İNDE HÂLÂ
/// BEKLEYEN o çocuğun rengini (`white`den `purple`ye) DEĞİŞTİRİP
/// KOLLECTWHITE'IN onu SESSİZCE ATLAMASINA (`if (meta.color != .white)
/// continue;`) yol AÇIYORDU — net etki: BÖYLE bir alan taşıyan HİÇBİR
/// A↔B döngüsü ASLA GERÇEKTEN toplanmıyordu (sonsuz sızıntı, gerçek bir
/// program çalıştırmasıyla `DebugAllocator`ın "leaked" raporuyla
/// KANITLANDI).
pub export fn nox_list_shallow_gc_free(rt: ?*anyopaque, ptr: ?*anyopaque) void {
    const p = ptr orelse return;
    if (nox_rc_predecrement(p) == 0) return; // BAŞKA bir sahibi VAR — dokunma.
    nox_list_free_payload(rt, p, 8);
}

/// v1.142.11 (dış inceleme: iç içe `list[list[Sınıf]]` alanları döngü
/// çözücüye GÖRÜNMÜYORDU): `depth` seviye iç içe bir `list[...[Sınıf]]`nin
/// yaprak sınıf işaretçilerini sayar/doldurur/sığ-serbest bırakır. Liste
/// düzeni her seviyede aynıdır (`{len@0, cap@8, işaretçi elemanlar@16...}`).
fn nestedListElem(bytes: [*]u8, i: usize) ?*anyopaque {
    const slot: *align(1) const abi_ptr.Slot = @ptrCast(abi_layout.listData(bytes) + i * 8);
    return abi_ptr.slotPtr(slot.*);
}

fn nestedListLen(bytes: [*]u8) usize {
    const len_ptr: *align(1) const i64 = @ptrCast(bytes);
    return @intCast(@max(len_ptr.*, 0));
}

pub export fn nox_list_nested_count(ptr: ?*anyopaque, depth: i64) i64 {
    const p = ptr orelse return 0;
    const bytes: [*]u8 = @ptrCast(p);
    const n = nestedListLen(bytes);
    if (depth <= 1) return @intCast(n);
    var total: i64 = 0;
    var i: usize = 0;
    while (i < n) : (i += 1) total += nox_list_nested_count(nestedListElem(bytes, i), depth - 1);
    return total;
}

/// Yaprakları `buf`ın (8 baytlık uzunluk başlığı + 8 baytlık yuvalar)
/// `start_idx`inci yuvasından itibaren yazar, YENİ yazma indeksini döner.
pub export fn nox_list_nested_fill(ptr: ?*anyopaque, depth: i64, buf: ?*anyopaque, start_idx: i64) i64 {
    const p = ptr orelse return start_idx;
    const out: [*]u8 = @ptrCast(buf orelse return start_idx);
    const bytes: [*]u8 = @ptrCast(p);
    const n = nestedListLen(bytes);
    var idx = start_idx;
    var i: usize = 0;
    while (i < n) : (i += 1) {
        const e = nestedListElem(bytes, i);
        if (depth <= 1) {
            const slot: *align(1) abi_ptr.Slot = @ptrCast(out + abi_layout.TRACE_BUF_LEN_SIZE + @as(usize, @intCast(idx)) * abi_layout.TRACE_BUF_SLOT_SIZE);
            slot.* = abi_ptr.slot(e);
            idx += 1;
        } else {
            idx = nox_list_nested_fill(e, depth - 1, buf, idx);
        }
    }
    return idx;
}

/// `nox_list_shallow_gc_free`in iç içe karşılığı: iç listelerin KENDİ
/// bloklarını da serbest bırakır, yaprak sınıf örneklerine DOKUNMAZ.
pub export fn nox_list_nested_shallow_gc_free(rt: ?*anyopaque, ptr: ?*anyopaque, depth: i64) void {
    const p = ptr orelse return;
    if (depth <= 1) return nox_list_shallow_gc_free(rt, p);
    if (nox_rc_predecrement(p) == 0) return; // BAŞKA bir sahibi VAR — dokunma.
    const bytes: [*]u8 = @ptrCast(p);
    const n = nestedListLen(bytes);
    var i: usize = 0;
    while (i < n) : (i += 1) nox_list_nested_shallow_gc_free(rt, nestedListElem(bytes, i), depth - 1);
    nox_list_free_payload(rt, p, 8);
}

fn refcountOf(ptr: *anyopaque) *i64 {
    const bytes: [*]u8 = @ptrCast(ptr);
    const base = bytes - HEADER_SIZE;
    return @ptrCast(@alignCast(base));
}

/// v2.2.43 (liste handle yeniden tasarımı): `list[T]` başlığı (ARC payload'ı) ASLA taşınmaz; büyüme yalnızca elemanların durduğu TAMPONU
/// yeniden boyutlandırır ve başlıktaki `data`/`cap` alanlarını günceller. Böylece listeye başka bir adla (`ys = xs`) bakan her takma ad
/// büyümeyi görür. `len == cap` iken `append` tarafından çağrılır; YENİ `data` göstericisini döner (bellek yoksa null, başlığa dokunulmaz).
/// Ayrı tampon düzeni `[stash][elemanlar]` (bkz. `abi_layout` notu): `stash` = listenin satır içi kapasitesi (başlık bloğunun serbest bırakma boyutu).
pub fn listNextCap(cap: usize) usize {
    return if (cap < 4) 4 else if (cap >= 32768) cap * 4 else cap * 2;
}

/// Listenin SATIR İÇİ kapasitesi (başlık bloğunun `LIST_HEADER_SIZE + inline_cap*esz` boyutu için): hiç büyümemişse `cap`, büyümüşse tampon başlığındaki kayıt.
pub fn listInlineCap(b: [*]u8) usize {
    if (abi_layout.listIsInline(b)) return abi_layout.listCap(b);
    const d = abi_layout.listData(b);
    return @intCast(@as(*align(1) const u64, @ptrCast(d - abi_layout.LIST_BUF_STASH)).* & abi_layout.LIST_STASH_CAP_MASK);
}

pub export fn nox_list_grow(rt: ?*anyopaque, list: ?*anyopaque, esz_i: usize) ?*anyopaque {
    const b: [*]u8 = @ptrCast(list orelse return null);
    return nox_list_reserve_cap(rt, b, listNextCap(abi_layout.listCap(b)), esz_i);
}

/// R2-F (v2.2.55): `list[int]`e, `base` adresindeki `n` baytı (her biri işaretsiz, 8 baytlık eleman olarak genişletilerek) TEK çağrıda ekler. Biçimlendirici/AST yazıcısının kaynak metin
/// aralığını (`out.append(at(src, k))` bayt başına döngüsü yerine) toplu kopyalaması içindir; büyüme politikası `append` ile aynıdır (`listNextCap`), bellek yetersizliğinde durur.
pub export fn nox_u8list_extend_from_bytes(rt: ?*anyopaque, list: ?*anyopaque, base: i64, n: i64) void {
    if (n <= 0) return;
    const b: [*]u8 = @ptrCast(list orelse return);
    const len = abi_layout.listLen(b);
    const need = len + @as(usize, @intCast(n));
    var data = abi_layout.listData(b);
    if (need > abi_layout.listCap(b)) {
        var cap = abi_layout.listCap(b);
        while (cap < need) cap = listNextCap(cap);
        data = @ptrCast(nox_list_reserve_cap(rt, b, cap, 1) orelse @panic("OOM: list extend"));
    }
    const src: [*]const u8 = @ptrFromInt(@as(usize, @intCast(base)));
    @memcpy((data + len)[0..@intCast(n)], src[0..@intCast(n)]);
    abi_layout.listSetLen(b, need);
}

/// R2-E.2 (v2.2.58): `list[int]`e 5 değeri tek çağrıda ekler (sözcük/trivia kaydı `emit` — beş ayrı `append`in beş kapasite denetimi/başlık yazımı yerine bir tane).
pub export fn nox_list_append5(rt: ?*anyopaque, list: ?*anyopaque, v0: i64, v1: i64, v2: i64, v3: i64, v4: i64) void {
    const b: [*]u8 = @ptrCast(list orelse return);
    const len = abi_layout.listLen(b);
    var data = abi_layout.listData(b);
    if (len + 5 > abi_layout.listCap(b)) {
        var cap = abi_layout.listCap(b);
        while (cap < len + 5) cap = listNextCap(cap);
        data = @ptrCast(nox_list_reserve_cap(rt, b, cap, 8) orelse @panic("OOM: list append5"));
    }
    const dst: [*]align(1) i64 = @ptrCast(data + len * 8);
    dst[0] = v0;
    dst[1] = v1;
    dst[2] = v2;
    dst[3] = v3;
    dst[4] = v4;
    abi_layout.listSetLen(b, len + 5);
}

/// Kapasiteyi (en az) `new_cap` elemana çıkarır (küçültmez); YENİ `data` göstericisini döner, bellek yoksa null (başlığa dokunulmaz).
pub fn nox_list_reserve_cap(rt: ?*anyopaque, b: [*]u8, new_cap: usize, esz: usize) ?*anyopaque {
    const cap = abi_layout.listCap(b);
    if (new_cap <= cap) return abi_layout.listData(b);
    // `array[T, N]` asla büyümez: derleyici uzunluk değiştiren her işlemi önceden `ValueError` ile durdurur; buraya ulaşılırsa bir derleyici hatasıdır.
    if (abi_layout.listIsFixed(b)) @panic("internal error: an 'array' (fixed-size list) was asked to grow");
    const len = abi_layout.listLen(b);
    const STASH = abi_layout.LIST_BUF_STASH;
    if (abi_layout.listIsInline(b)) {
        const nbuf: [*]u8 = @ptrCast(nox_rc_alloc(rt, STASH + new_cap * esz) orelse return null);
        @as(*align(1) i64, @ptrCast(nbuf)).* = @intCast(cap);
        const nd = nbuf + STASH;
        if (len > 0) @memcpy(nd[0 .. len * esz], abi_layout.listData(b)[0 .. len * esz]);
        abi_layout.listSetData(b, nd);
        abi_layout.listSetCap(b, new_cap);
        return nd;
    }
    const old_buf = abi_layout.listData(b) - STASH;
    const nbuf: [*]u8 = @ptrCast(nox_list_realloc(rt, old_buf, STASH + cap * esz, STASH + new_cap * esz) orelse return null);
    const nd = nbuf + STASH;
    abi_layout.listSetData(b, nd);
    abi_layout.listSetCap(b, new_cap);
    return nd;
}

/// Arena listesi (`local_escape.zig`nin kanıtladığı, kaçmayan skaler listeler) için `nox_list_grow`nin ikizi: yeni tampon arenadan alınır, eski tampon
/// "çöp" olarak arena yıkılana kadar yaşar (arenalar nesne başına serbest bırakmayı desteklemez).
pub export fn nox_arena_list_grow(arena_ptr: ?*anyopaque, list: ?*anyopaque, esz: usize) ?*anyopaque {
    const b: [*]u8 = @ptrCast(list orelse return null);
    const cap = abi_layout.listCap(b);
    const len = abi_layout.listLen(b);
    const new_cap = listNextCap(cap);
    const STASH = abi_layout.LIST_BUF_STASH;
    const inline_cap = listInlineCap(b);
    const nbuf: [*]u8 = @ptrCast(lowlevel.nox_arena_alloc(arena_ptr, STASH + new_cap * esz) orelse return null);
    @as(*align(1) i64, @ptrCast(nbuf)).* = @intCast(inline_cap);
    const nd = nbuf + STASH;
    if (len > 0) @memcpy(nd[0 .. len * esz], abi_layout.listData(b)[0 .. len * esz]);
    abi_layout.listSetData(b, nd);
    abi_layout.listSetCap(b, new_cap);
    return nd;
}

/// v2.9.14 (FD2.2): listeyi `array[T, N]` yapar (yerinde; başlık adresi aynı kalır): elemanlar tam `len` kapasiteli ayrı bir tampona taşınır
/// (`cap == len`, böylece her büyüme girişimi yavaş yola düşer) ve `stash`e sabit işareti yazılır. Zaten sabitse dokunmaz. Bellek yoksa durur.
pub export fn nox_list_fix(rt: ?*anyopaque, list: ?*anyopaque, esz: usize) void {
    const b: [*]u8 = @ptrCast(list orelse return);
    if (abi_layout.listIsFixed(b)) return;
    const STASH = abi_layout.LIST_BUF_STASH;
    const len = abi_layout.listLen(b);
    const inline_cap = listInlineCap(b);
    const nbuf: [*]u8 = @ptrCast(nox_rc_alloc(rt, STASH + len * esz) orelse @panic("OOM: array"));
    @as(*align(1) u64, @ptrCast(nbuf)).* = (abi_layout.LIST_FIXED_TAG << abi_layout.LIST_FIXED_SHIFT) | @as(u64, @intCast(inline_cap));
    const nd = nbuf + STASH;
    if (len > 0) @memcpy(nd[0 .. len * esz], abi_layout.listData(b)[0 .. len * esz]);
    if (!abi_layout.listIsInline(b)) nox_rc_free_payload(rt, abi_layout.listData(b) - STASH, STASH + abi_layout.listCap(b) * esz);
    abi_layout.listSetData(b, nd);
    abi_layout.listSetCap(b, len);
}

/// v2.9.19: doğrudan `array[T, N]` — `n` elemanlık sıfırlanmış sabit tampon tek tahsiste kurulur (`nox_list_new` + `nox_list_fix`in taşıma
/// kopyası olmadan; satır içi kapasite 0). Biçim `nox_list_fix`in ürettiğiyle aynıdır (stash'te sabit işareti, `cap == len`). Bellek yoksa durur.
pub export fn nox_array_new(rt: ?*anyopaque, n: usize, esz: usize) ?*anyopaque {
    const b: [*]u8 = @ptrCast(nox_list_new(rt, 0, esz) orelse @panic("OOM: array"));
    const STASH = abi_layout.LIST_BUF_STASH;
    const nbuf: [*]u8 = @ptrCast(nox_rc_alloc(rt, STASH + n * esz) orelse @panic("OOM: array"));
    @as(*align(1) u64, @ptrCast(nbuf)).* = (abi_layout.LIST_FIXED_TAG << abi_layout.LIST_FIXED_SHIFT);
    const nd = nbuf + STASH;
    if (n > 0) @memset(nd[0 .. n * esz], 0);
    abi_layout.listSetData(b, nd);
    abi_layout.listSetCap(b, n);
    abi_layout.listSetLen(b, n);
    return b;
}

/// v2.9.24 (F7.1 3a): `except Sınıf:` eşleşmesinin yavaş yolu (hızlı yol, derleyicinin ürettiği tam eşitlik karşılaştırmasıdır):
/// `tag` (nesnenin sınıf tanımlayıcısının adresi) `target`in kendisi ya da taban/mixin zinciri boyunca bir alt sınıfı mı. Tanımlayıcı
/// düzeni `abi_layout.CLS_DESC_*`; yürüyüş `CLS_DESC_MAX_DEPTH` ile sınırlıdır. 1 = evet, 0 = hayır (etiket 0 = sınıf değil).
pub export fn nox_class_is_a(tag: i64, target: i64) i32 {
    return if (classIsA(@bitCast(tag), @bitCast(target), 0)) 1 else 0;
}

fn classDescWord(desc: u64, off: usize) u64 {
    const base: usize = @truncate(desc);
    return @as(*align(1) const u64, @ptrFromInt(base + off)).*;
}

fn classIsA(tag: u64, target: u64, depth: usize) bool {
    if (tag == target) return true;
    // 0 = sınıf değil; negatif = çalışma zamanının tuzak nesnesi (`errors/handle.zig` `TRAP_TAG_*`, ör. `--host-abi` taşması) — adres değil.
    if (@as(i64, @bitCast(tag)) <= 0 or depth >= abi_layout.CLS_DESC_MAX_DEPTH) return false;
    const n: usize = @truncate(classDescWord(tag, abi_layout.CLS_DESC_NPARENTS_OFF));
    var i: usize = 0;
    while (i < n) : (i += 1) {
        const parent = classDescWord(tag, abi_layout.CLS_DESC_PARENTS_OFF + i * 8);
        if (classIsA(parent, target, depth + 1)) return true;
    }
    return false;
}

test "nox_class_is_a: kendisi, taban zinciri, mixin; ilgisiz sınıf ve etiket 0 hayır" {
    // Tanımlayıcılar: [trace, gc_free, release, ad, ebeveyn sayısı, ebeveynler...]. Ad kelimeleri farklı: içeriği aynı `const` diziler
    // derleyicide tek adrese birleşebilir (sınıf kimliği adres olduğundan derleyici tanımlayıcıları `unnamed_addr`sız yazar).
    const a = [_]u64{ 0, 0, 0, 1, 0 };
    const m = [_]u64{ 0, 0, 0, 2, 0 };
    const b = [_]u64{ 0, 0, 0, 3, 1, @intFromPtr(&a) };
    const c = [_]u64{ 0, 0, 0, 4, 2, @intFromPtr(&b), @intFromPtr(&m) };
    const z = [_]u64{ 0, 0, 0, 5, 0 };
    const ia: i64 = @intCast(@intFromPtr(&a));
    const ib: i64 = @intCast(@intFromPtr(&b));
    const ic: i64 = @intCast(@intFromPtr(&c));
    const im: i64 = @intCast(@intFromPtr(&m));
    const iz: i64 = @intCast(@intFromPtr(&z));
    try std.testing.expectEqual(@as(i32, 1), nox_class_is_a(ic, ic));
    try std.testing.expectEqual(@as(i32, 1), nox_class_is_a(ic, ib));
    try std.testing.expectEqual(@as(i32, 1), nox_class_is_a(ic, ia));
    try std.testing.expectEqual(@as(i32, 1), nox_class_is_a(ic, im));
    try std.testing.expectEqual(@as(i32, 0), nox_class_is_a(ib, ic));
    try std.testing.expectEqual(@as(i32, 0), nox_class_is_a(ia, im));
    try std.testing.expectEqual(@as(i32, 0), nox_class_is_a(iz, ia));
    try std.testing.expectEqual(@as(i32, 0), nox_class_is_a(0, ia));
    try std.testing.expectEqual(@as(i32, 0), nox_class_is_a(-0x4f56_4552, ia));
}

test "nox_array_new: sabit, sıfırlı, nox_list_free_payload ile sızıntısız serbest kalır" {
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    const l = nox_array_new(rt, 5, 8).?;
    const b: [*]u8 = @ptrCast(l);
    try std.testing.expect(abi_layout.listIsFixed(b));
    try std.testing.expectEqual(@as(usize, 5), abi_layout.listLen(b));
    try std.testing.expectEqual(@as(usize, 5), abi_layout.listCap(b));
    const d: [*]const u64 = @ptrCast(@alignCast(abi_layout.listData(b)));
    for (0..5) |i| try std.testing.expectEqual(@as(u64, 0), d[i]);
    nox_list_free_payload(rt, l, 8);
}

/// `nox_list_fix`in sorgusu (paylaşılan global hücreleri ve testler için).
pub export fn nox_list_is_fixed(list: ?*anyopaque) i32 {
    const b: [*]const u8 = @ptrCast(list orelse return 0);
    return @intFromBool(abi_layout.listIsFixed(b));
}

/// Liste bloğunu (başlık + varsa ayrı tampon) serbest bırakır; refcount'a ve ELEMANLARA DOKUNMAZ (çağıran zaten sıfıra düşürmüş/elemanları bırakmıştır).
/// Başlık bloğunun boyutu `LIST_HEADER_SIZE + satır_içi_kapasite*esz`dir (havuz sınıfı/DebugAllocator boyut denetimi buna göre).
pub export fn nox_list_free_payload(rt: ?*anyopaque, list: ?*anyopaque, esz: usize) void {
    const b: [*]u8 = @ptrCast(list orelse return);
    const STASH = abi_layout.LIST_BUF_STASH;
    var inline_cap: usize = undefined;
    if (abi_layout.listIsInline(b)) {
        inline_cap = abi_layout.listCap(b);
    } else {
        const buf = abi_layout.listData(b) - STASH;
        inline_cap = @intCast(@as(*align(1) const u64, @ptrCast(buf)).* & abi_layout.LIST_STASH_CAP_MASK);
        nox_rc_free_payload(rt, buf, STASH + abi_layout.listCap(b) * esz);
    }
    nox_rc_free_payload(rt, b, abi_layout.LIST_HEADER_SIZE + inline_cap * esz);
}

/// `nox_rc_release`nin liste karşılığı (ELEMANLARA dokunmaz; elemanları bırakmak çağıranın işidir): sayaç sıfıra düşerse başlık bloğu + ayrı tampon serbest kalır.
pub fn nox_list_release_raw(rt: ?*anyopaque, list: ?*anyopaque, esz: usize) void {
    if (list == null) return;
    if (nox_rc_predecrement(list) != 0) nox_list_free_payload(rt, list, esz);
}

/// Taze bir liste bloğu: `len`/`cap` kurulur, `data` satır içi tamponu gösterir. `n` elemanlık satır içi alan ayrılır (`cap == n`).
pub export fn nox_list_new(rt: ?*anyopaque, n: usize, esz: usize) ?*anyopaque {
    const raw = nox_rc_alloc(rt, abi_layout.LIST_HEADER_SIZE + n * esz) orelse return null;
    abi_layout.listInit(@ptrCast(raw), n, n);
    return raw;
}

/// `list_realloc`: `nox_list_grow`nin ayrı-tampon yolunun kullandığı GENEL blok yeniden boyutlandırma. Eski bloğun sahipliğini DEVRALIR (içerik + başlık sayacı
/// korunur, eski işaretçi geçersiz sayılır). Büyük bloklarda (libc yolu) `realloc` çekirdek sayfa yeniden eşlemesiyle kopyalamadan büyür; havuz sınıfı
/// aynıysa işaretçi aynen döner; diğer boyutlarda tahsis + kopya + eski bloğu bırakma. `old_payload`/`new_payload` bayt cinsinden YÜK boyutlarıdır (başlık hariç).
pub export fn nox_list_realloc(rt: ?*anyopaque, old_ptr: ?*anyopaque, old_payload: usize, new_payload: usize) ?*anyopaque {
    const old = old_ptr orelse return null;
    const old_total = old_payload + HEADER_SIZE;
    const new_total = new_payload + HEADER_SIZE;
    if (use_pool) {
        if (poolClassIndex(old_total)) |oi| {
            if (poolClassIndex(new_total)) |ni| {
                if (oi == ni) return old;
            }
        }
    }
    // R1-P1.7b (v2.2.50): macOS libmalloc büyük blokların `realloc` ile büyütülmesinde eski eşlemeleri tutar (60×8 MiB liste → 484 MiB tepe RSS; düz C ile de
    // yeniden üretildi) — `malloc+memcpy+free` 17,5 MiB ve daha hızlıdır. Bu yüzden macOS'ta libc `realloc` yolu KULLANILMAZ (aşağıdaki tahsis+kopya+bırakma yolu).
    if (comptime asap.use_libc_large and builtin.os.tag != .macos) {
        const pooled_old = use_pool and poolClassIndex(old_total) != null;
        if (!pooled_old and old_total >= asap.LIBC_LARGE_MIN and new_total >= asap.LIBC_LARGE_MIN) {
            const bytes: [*]u8 = @ptrCast(old);
            const base = bytes - HEADER_SIZE;
            const nb: [*]u8 = @ptrCast(std.c.realloc(base, new_total) orelse return null);
            if (rt) |r| asap.noteLargeResize(@ptrCast(@alignCast(r)), old_total, new_total); // P1.4: net büyük-blok baytı
            return nb + HEADER_SIZE;
        }
    }
    const new = nox_rc_alloc(rt, new_payload) orelse return null;
    const src: [*]const u8 = @ptrCast(old);
    const dst: [*]u8 = @ptrCast(new);
    @memcpy(dst[0..old_payload], src[0..old_payload]);
    nox_rc_free_payload(rt, old, old_payload);
    return new;
}

test "v2.1.87: nox_list_realloc içerik ve başlık sayacını korur (havuz aynı sınıf / havuz→büyük / büyük→daha büyük)" {
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    const hdr: usize = 16;
    var cap: usize = 4;
    var p: [*]u8 = @ptrCast(nox_rc_alloc(rt, hdr + cap * 8) orelse return error.AllocFailed);
    var k: usize = 0;
    while (k < cap) : (k += 1) @as(*align(1) i64, @ptrCast(p + hdr + k * 8)).* = @intCast(k * 7 + 1);
    // Sınıfı aşana kadar ve büyük boyuta (> 256 KiB) çıkana kadar büyüt; her adımda içerik + sayaç doğrulanır.
    while (cap < 100_000) {
        const ncap = cap * 2;
        const np: [*]u8 = @ptrCast(nox_list_realloc(rt, p, hdr + cap * 8, hdr + ncap * 8) orelse return error.AllocFailed);
        try std.testing.expectEqual(@as(i64, 1), refcountOf(np).*);
        k = 0;
        while (k < cap) : (k += 1) try std.testing.expectEqual(@as(i64, @intCast(k * 7 + 1)), @as(*align(1) i64, @ptrCast(np + hdr + k * 8)).*);
        k = cap;
        while (k < ncap) : (k += 1) @as(*align(1) i64, @ptrCast(np + hdr + k * 8)).* = @intCast(k * 7 + 1);
        p = np;
        cap = ncap;
    }
    nox_rc_free_payload(rt, p, hdr + cap * 8);
}

test "R1-P0.2: nox_list_reserve_cap bellek yetersizliğinde null döner ve listeye (len/cap/data/elemanlar) dokunmaz (satır içi + ayrı tampon)" {
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    const huge: usize = 1 << 50; // 8 PB eleman tamponu: hiçbir tahsisçi karşılayamaz, çarpım taşmaz
    for ([_]bool{ true, false }) |grow_first| {
        const list = nox_list_new(rt, 4, 8) orelse return error.AllocFailed;
        const b: [*]u8 = @ptrCast(list);
        var k: usize = 0;
        while (k < 4) : (k += 1) @as(*align(1) i64, @ptrCast(abi_layout.listData(b) + k * 8)).* = @intCast(k + 100);
        abi_layout.listSetLen(b, 4);
        if (grow_first) { // ayrı tampona geçmiş liste yolu
            _ = nox_list_reserve_cap(rt, b, 64, 8) orelse return error.AllocFailed;
        }
        const cap0 = abi_layout.listCap(b);
        const data0 = abi_layout.listData(b);
        try std.testing.expect(nox_list_reserve_cap(rt, b, huge, 8) == null);
        try std.testing.expectEqual(cap0, abi_layout.listCap(b));
        try std.testing.expectEqual(data0, abi_layout.listData(b));
        k = 0;
        while (k < 4) : (k += 1) try std.testing.expectEqual(@as(i64, @intCast(k + 100)), @as(*align(1) const i64, @ptrCast(abi_layout.listData(b) + k * 8)).*);
        try std.testing.expectEqual(@as(usize, 4), abi_layout.listLen(b));
        nox_list_free_payload(rt, b, 8);
    }
}

// GG.24 (bkz. plan dosyası "genClassRelease'in özyineleme derinliği
// sertleştirmesi"): derinlik-eşiği KARMA yaklaşımı — `compiler/codegen_qbe/
// layout.zig`nin `genClassRelease`i, bir sınıf-tipli alanı serbest
// bırakırken (alan KENDİSİ de sınıf-tipliyse) ÖNCEDEN DOĞRUDAN `call
// $FieldClass_release` üretiyordu — bir bağlı-liste/ağaç ZİNCİRİNİ serbest
// bırakırken HER halka İçİn GERÇEK bir QBE çağrısı/yığın çerçevesi
// tüketiyordu (GG.23'ün ARAŞTIRMASININ bulduğu, cycle_detector.zig'DEN
// TAMAMEN AYRI bir risk — bkz. plan dosyası). Aşağıdaki İKİ fonksiyon,
// `ownership.zig`/`exceptions.zig`nin ÜÇ çağrı sitesi TARAFINDAN, DOĞRUDAN
// `$ClassName_release`/`$nox_class_release_dispatch` çağrısının YERİNE
// çağrılır — `compiler/parser/parser.zig`nin `enterRecursion`/`exitRecursion`
// VE `compiler/typecheck/checker.zig`nin `enterExprRecursion`/
// `exitExprRecursion`iyle AYNI ilke: bir derinlik sayacı İLK `MAX_DIRECT_
// RELEASE_DEPTH` seviye İçİn BUGÜNKÜ GİBİ (SIFIR ek yük) DOĞRUDAN
// çağırmaya İZİN VERİR, SADECE bunu GERÇEKTEN aşan patolojik zincirlerde
// yığın-tabanlı (heap, pratikte SINIRSIZ) bir worklist'e düşer —
// `cycle_detector.zig`nin `markGray`/`scanBlack`İYLE AYNI iteratif-
// worklist deseni.
//
// **Bulundu, GERÇEK bir performans regresyonu (git worktree A/B, `oop_
// arc_churn` mikro-benchmarkıyla ÖLÇÜLDÜ — ~2x YAVAŞLAMA)**: durum
// (`depth`/`pump_active`/`worklist`/dlsym önbelleği) İLK sürümde Zig
// `threadlocal var`larla tutuluyordu — TEK bir struct'a/TEK bir
// threadlocal DEĞİŞKENE birleştirilse BİLE, `otool -tV` İLE derlenmiş
// ARM64 kodun DOĞRUDAN okunmasıyla KANITLANDI: macOS'un TLV (Thread-
// Local Variable) thunk'ı, `rs = releaseState()` İLE elde edilen bir
// POINTER olsa BİLE, `rs.depth`/`rs.pump_active` GİBİ HER AYRI ALAN
// erişiminde AYRI bir thunk-çağrısı ÜRETİYORDU (Zig/LLVM bunu TEK bir
// bloğun İÇİNDE BİLE CSE ETMİYOR) — `arc.zig`nin ZATEN VAR OLAN
// `poolSlotFor`nin AYNI, DAHA ÖNCE bulunmuş "TLV erişimi HOT path'te"
// dersiyle AYNI KÖK NEDEN. **Düzeltme**: durumu `asap.RuntimeState`nin
// KENDİSİNE (ZATEN `rt` PARAMETRESİ olarak elde bulunan, `pool_free_
// lists_slot0`/`poolFreeListsRow` İLE AYNI slot-BAŞINA hiç-kilit-
// gerekmeyen desen) TAŞIMAK — `asap.releaseStateFor(state, poolSlotFor(
// state))`, SIRADAN bir bellek erişimi (TLV YOK). Release cascade'i
// (`_release`/`_gc_free` fonksiyonları TAMAMEN mekanik/üretilmiş, Nox'ta
// kullanıcı-tanımlı yıkıcı/`__del__` YOK) ASLA bir `await`/fiber-yield
// NOKTASI İÇERMEDİĞİNDEN, bir OS iş parçacığının KENDİ slotuna SADECE O
// iş parçacığı yazdığından (bkz. `poolFreeListsRow`nin AYNI gerekçesi)
// kilit GEREKMEZ.
// GG.25 (bkz. plan dosyası "STACK_SIZE küçültmesi — MAX_DIRECT_RELEASE_
// DEPTH ayarı"): GG.24'ün İLK tahmini (200 seviye × ~32 B/seviye ≈ 6,4 KB)
// GERÇEK ölçümle DOĞRULANDI (`nox_rc_release_enqueue_fixed`/`_dynamic`
// SARMALAYICILARIYLA BİRLİKTE bile ~75 B/seviye — 200 seviyede tavan
// SADECE ~17.936 B, `NOX_STACK_PAINT`İLE TEMİZ bir ReleaseFast derlemesiyle
// ÖLÇÜLDÜ; ARADA BİR turda YANLIŞLIKLA Debug-modu `noxrt.o` İLE ÖLÇÜLÜP
// ~520 B/seviye/137.904 B GİBİ ÇOK ŞİŞİRİLMİŞ bir rakam elde EDİLMİŞTİ —
// o rakam GEÇERSİZDİ, YANLIŞ ölçüm metodolojisinden kaynaklanıyordu).
// BU sabit YİNE de 200'DEN 50'YE düşürüldü (200'ün KENDİSİ ZATEN GÜVENLİYDİ,
// AMA 50 EK bir güvenlik payı sağlıyor VE GERÇEK-dünya — Aether/Nyx —
// zincirleri PRATİKTE asla 50 seviyeye BİLE YAKLAŞMADIĞINDAN davranış/
// performans SIFIR etkilenir) — 128 KiB'e küçültülen `STACK_SIZE`nin
// (bkz. `fiber.zig`) ÇOK RAHAT altında kalan bir tavan (~5.936 B, ÖLÇÜLDÜ,
// hedefin SADECE ~%4.5'i) sağlar.
const MAX_DIRECT_RELEASE_DEPTH: usize = 50;

/// Sınıf örneğinin (refcount başlığından SONRA) İLK `TAG_SIZE` baytındaki
/// çalışma-zamanı sınıf etiketi — `cycle_detector.zig`nin `readTag`ıyla
/// AYNI, KÜÇÜK bir bağımsız kopya (`arc.zig` `cycle_detector.zig`yi
/// import EDEMEZ — TERS yönde ZATEN bir bağımlılık var: `cycle_detector.
/// zig` `arc.zig`yi import ediyor, döngüsel olurdu).
fn releaseWorklistReadTag(p: *anyopaque) i64 {
    const tag_ptr: *const i64 = @ptrCast(@alignCast(p));
    return tag_ptr.*;
}

/// `$nox_class_release_dispatch(rt, tag, p)`e (bkz. `layout.zig`nin
/// `genClassReleaseDispatch`ı) dağıtır — Faz F.0.1'DEN İTİBAREN `dlsym`
/// YERİNE `dispatch_registry`nin (bkz. onun modül üstü notu) statik,
/// program-başlangıcında BİR KEZ kaydedilen tablosu KULLANILIR.
fn dispatchClassRelease(rt: ?*anyopaque, tag: i64, p: *anyopaque) void {
    const f = dispatch_registry.classReleaseFn() orelse return;
    f(abi_ptr.arg(rt), tag, abi_ptr.arg(p));
}

/// `rt`den (`RuntimeState`) BU OS iş parçacığının KENDİ release-durumunu
/// (`asap.ReleaseState`) döner — `arc.zig`nin ZATEN VAR OLAN `poolSlotFor`ı
/// İLE AYNI slot (`pool_free_lists` İLE PAYLAŞILAN numaralandırma).
/// `rt == null` OLAN (İZOLE Zig birim testleri, GERÇEK Nox programlarında
/// ASLA olmaz) NADİR durumda `null` döner — çağıran BUNU "SADECE doğrudan
/// çağır, derinlik/worklist İZLEME YOK" OLARAK yorumlar (bu durumda
/// GERÇEK bir RuntimeState/slot YOK, izlenecek bir ŞEY de yok).
fn releaseStateForRt(rt: ?*anyopaque) ?*asap.ReleaseState {
    const state: *asap.RuntimeState = @ptrCast(@alignCast(rt orelse return null));
    // `poolSlotFor(state)`i KOŞULSUZ ÇAĞIRMAK YERİNE — bir `oop_arc_churn`
    // A/B ölçümü, `poolSlotFor`nin `noinline` çağrı MALİYETİNİN (COMMON,
    // havuzsuz durumda BİLE ÖDENEN prologue/epilogue+dal) HÂLÂ ÖLÇÜLEBİLİR
    // olduğunu gösterdi — `pool_ever_active`nin KENDİSİ (`state`nin SIRADAN
    // bir alanı, TLV DEĞİL) BURADA DOĞRUDAN kontrol edilip HAVUZSUZ (BÜYÜK
    // ÇOĞUNLUK) durumda `poolSlotFor`e HİÇ GİRİLMEZ. GÜVENLİ: `poolSlotFor`nin
    // KENDİ `noinline`+`@branchHint(.unlikely)` bariyeri SADECE "havuz VARSA"
    // dalında (aşağıda) korunuyor — `poolSlotFor`nin ÖNLEDİĞİ if-dönüştürme
    // hatası (bkz. onun belge notu) SADECE "KÜÇÜK/inline-EDİLEBİLİR bir
    // threadlocal erişimini KOŞULLU sarmalamak" durumunda oluşur; BURADAKİ
    // koşul (`pool_ever_active`) TLV DEĞİL, VE `poolSlotFor`nin KENDİSİ
    // (`.unlikely` dalda) HÂLÂ GERÇEK bir çağrı SINIRI olarak KALIYOR.
    if (!state.pool_ever_active.load(.monotonic)) {
        return &state.release_state_slot0;
    }
    return asap.releaseStateFor(state, poolSlotFor(state));
}

/// `MAX_DIRECT_RELEASE_DEPTH`i AŞAN (VEYA worklist ZATEN drenajda olan,
/// İÇ İÇE bir çağrı) durumlarda düşülen yol — `ptr`i (tag'İYLE birlikte)
/// worklist'e EKLER; bir pompa ZATEN AKTİF DEĞİLSE ("dıştan" İLK çağrı)
/// worklist BOŞALANA kadar POP+dispatch eder (`cycle_detector.zig`nin
/// `markGray`/`scanBlack`İYLE AYNI heap-tabanlı worklist deseni — TOPLAM
/// en kötü-durum yığın derinliği ARTIK zincir uzunluğundan BAĞIMSIZ,
/// SADECE `MAX_DIRECT_RELEASE_DEPTH` + BU pompanın KENDİ SABİT birkaç
/// çerçevesiyle sınırlıdır).
fn enqueueAndMaybePump(rt: ?*anyopaque, tag: i64, ptr: *anyopaque, rs: *asap.ReleaseState) void {
    // Faz F.0.7 (bkz. plan dosyası "Kritik düzeltme #3"in çözümü):
    // `std.heap.page_allocator` freestanding'de DERLENEMEZ. **DİKKAT —
    // break→red→fix İLE GERÇEKTEN bulunan bir tuzak**: BURADA hosted
    // tarafı `state.allocator()`e (Debug modda GERÇEK, sızıntı-tespit
    // eden `debug_gpa`) geçirmek `rs.worklist`in (BİLEREK, çağrılar
    // ARASI YENİDEN KULLANILAN, ASLA tek-tek serbest bırakılmayan bir
    // havuzlanmış tampon) `nox_runtime_deinit`de GERÇEK bir "sızıntı"
    // OLARAK RAPORLANMASINA yol açtı (`codegen_golden_test`in GG.24
    // fixture'larıyla KANITLANDI) — bu YÜZDEN hosted DAVRANIŞ (`page_
    // allocator`, İZLENMEYEN) BİREBİR KORUNUR, SADECE freestanding
    // (page_allocator'ın HİÇ DERLENEMEDİĞİ, `rt` HER ZAMAN mevcut olan
    // tek yol) `state.allocator()`e geçer.
    const worklist_allocator: std.mem.Allocator = if (comptime is_freestanding)
        (if (rt) |r| (@as(*asap.RuntimeState, @ptrCast(@alignCast(r)))).allocator() else unreachable)
    else
        std.heap.page_allocator;
    rs.worklist.append(worklist_allocator, .{ .tag = tag, .ptr = ptr }) catch {
        // OOM: BEST-EFFORT — doğrudan dispatch et (astronomik derecede
        // NADİR bir yedek yol, whatever kalan yığın riskini KABUL eder).
        dispatchClassRelease(rt, tag, ptr);
        return;
    };
    if (rs.pump_active) return; // DIŞ bir pompa BUNU er geç işleyecek.
    rs.pump_active = true;
    defer rs.pump_active = false;
    while (rs.worklist.pop()) |item| dispatchClassRelease(rt, item.tag, item.ptr);
}

/// Sabit (non-polymorphic, `has_vtable == false`) sınıflar İçİn — `release_fn`,
/// GERÇEK `$ClassName_release` sembolünün ADRESİDİR (codegen, sembol
/// ADINI bir `l`-tipi ARGÜMAN olarak GEÇİRİR — `closures.zig`nin
/// `qbeStoreL(mangled_release_sym, ...)` İLE AYNI, ZATEN kanıtlanmış
/// "QBE sembol-adı = geçerli `l` değeri" mekaniği). İLK `MAX_DIRECT_
/// RELEASE_DEPTH` seviye İçİn (worklist pompası ZATEN aktif DEĞİLSE)
/// BUGÜNKÜ GİBİ DOĞRUDAN çağırır (SIFIR ek yük) — SADECE eşik AŞILDIĞINDA
/// (VEYA worklist ZATEN drenajdaysa) `enqueueAndMaybePump`e düşer.
pub export fn nox_rc_release_enqueue_fixed(rt: ?*anyopaque, ptr: ?*anyopaque, release_fn: ?*const fn (abi_ptr.Arg, abi_ptr.Arg) callconv(.c) void) void {
    const p = ptr orelse return;
    const f = release_fn orelse return;
    const rs = releaseStateForRt(rt) orelse {
        f(abi_ptr.arg(rt), abi_ptr.arg(p)); // rt=null (izole test) — izleme YOK, doğrudan çağır.
        return;
    };
    if (!rs.pump_active and rs.depth < MAX_DIRECT_RELEASE_DEPTH) {
        rs.depth += 1;
        defer rs.depth -= 1;
        f(abi_ptr.arg(rt), abi_ptr.arg(p));
        return;
    }
    enqueueAndMaybePump(rt, releaseWorklistReadTag(p), p, rs);
}

/// Polimorfik (`has_vtable`) sınıflar VE çalışma-zamanı sınıfı derleme
/// zamanında BİLİNMEYEN durumlar (bare `except:`) İçİn — HER ZAMAN tag-
/// dispatch (BUGÜNKÜ `$nox_class_release_dispatch` çağrısıyla AYNI),
/// `nox_rc_release_enqueue_fixed`İLE AYNI derinlik-eşiği mantığı.
pub export fn nox_rc_release_enqueue_dynamic(rt: ?*anyopaque, ptr: ?*anyopaque) void {
    const p = ptr orelse return;
    const tag = releaseWorklistReadTag(p);
    const rs = releaseStateForRt(rt) orelse {
        // rt=null (izole test) — izleme YOK, doğrudan tek seferlik dispatch.
        dispatchClassRelease(rt, tag, p);
        return;
    };
    if (!rs.pump_active and rs.depth < MAX_DIRECT_RELEASE_DEPTH) {
        rs.depth += 1;
        defer rs.depth -= 1;
        dispatchClassRelease(rt, tag, p);
        return;
    }
    enqueueAndMaybePump(rt, tag, p, rs);
}

test "slabRefill: dilimin ikinci bloğu döner, kalanlar serbest listeye, dilim zincire bağlanır" {
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    var row: asap.PoolFreeListRow = .{};
    const first = slabRefill(rt, &row, 1) orelse return error.AllocFailed;
    const slab: [*]u8 = @ptrCast(row.slabs orelse return error.NoSlab);
    try std.testing.expectEqual(@intFromPtr(slab) + 32, @intFromPtr(first));
    var n: usize = 0;
    var cur = row.classes[1];
    while (cur) |node| : (cur = node.next) {
        const a = @intFromPtr(node);
        try std.testing.expect(a >= @intFromPtr(slab) + 64 and a + 32 <= @intFromPtr(slab) + SLAB_BYTES);
        n += 1;
    }
    try std.testing.expectEqual(SLAB_BYTES / 32 - 2, n);
    asap.nox_free(rt, @ptrCast(slab), SLAB_BYTES);
}

test "poolClassIndex: O(1) hesap eski döngüyle her boyutta aynı sonucu verir" {
    var size: usize = 0;
    while (size <= 20000) : (size += 1) {
        var want: ?usize = null;
        if (size != 0) {
            var class_size: usize = 16;
            var idx: usize = 0;
            while (idx < asap.POOL_NUM_CLASSES) : (idx += 1) {
                if (size <= class_size) {
                    want = idx;
                    break;
                }
                class_size *= 2;
            }
        }
        try std.testing.expectEqual(want, poolClassIndex(size));
    }
}

test "nox_rcstat: yalnızca rcstat_on iken sayar, kimlik 64'e sarılır" {
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    const st: *asap.RuntimeState = @ptrCast(@alignCast(rt));
    nox_rcstat(rt, 3); // kapalı: sayılmaz
    try std.testing.expectEqual(@as(u64, 0), st.rcstat[3]);
    st.rcstat_on = true;
    nox_rcstat(rt, 3);
    nox_rcstat(rt, 3);
    nox_rcstat(rt, 3 + 64); // 64'e sarılır
    try std.testing.expectEqual(@as(u64, 3), st.rcstat[3]);
    st.rcstat_on = false; // deinit dökümü bu testte basmasın
}

test "rc_alloc 1 ile başlar, retain artırır, release azaltır ve sıfırda serbest bırakır" {
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    const ptr = nox_rc_alloc(rt, 16) orelse return error.AllocFailed;
    const bytes: [*]u8 = @ptrCast(ptr);
    bytes[0] = 7;

    nox_rc_retain(ptr); // refcount: 2
    nox_rc_release(rt, ptr, 16); // refcount: 1 — hâlâ canlı
    try std.testing.expectEqual(@as(u8, 7), bytes[0]);
    nox_rc_release(rt, ptr, 16); // refcount: 0 — serbest bırakıldı
}

test "nox_rc_retain/release(null) güvenli bir hiçbir şey yapmama işlemidir" {
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    nox_rc_retain(null);
    nox_rc_release(rt, null, 0);
}

test "havuz: aynı boyut sınıfında serbest bırakılan blok yeniden kullanılır (yalnızca Release)" {
    // Debug modunda havuz KASITLI OLARAK devre dışıdır (bkz. modül üstü not
    // — DebugAllocator'ın tam güvenlik ağını korumak için); bu test o zaman
    // bir iddia yapmadan geçer, yalnızca Release modlarında (`zig build test
    // -Doptimize=ReleaseFast`) GERÇEK havuz geri dönüşümünü doğrular.
    if (!use_pool) return;

    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    const p1 = nox_rc_alloc(rt, 8) orelse return error.AllocFailed;
    nox_rc_free_payload(rt, p1, 8);
    const p2 = nox_rc_alloc(rt, 8) orelse return error.AllocFailed;
    try std.testing.expectEqual(p1, p2);
    nox_rc_free_payload(rt, p2, 8);
}

test "havuz: çok büyük bir tahsis (havuz sınırının üstünde) hâlâ doğru çalışır" {
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);

    const big_size: usize = 1 << 20; // 1 MiB — POOL_NUM_CLASSES sınırının çok üstünde
    const ptr = nox_rc_alloc(rt, big_size) orelse return error.AllocFailed;
    const bytes: [*]u8 = @ptrCast(ptr);
    bytes[0] = 99;
    try std.testing.expectEqual(@as(u8, 99), bytes[0]);
    nox_rc_free_payload(rt, ptr, big_size);
}

test "nox_atomic_rc_add/sub işlem-sonrası değeri döner" {
    var v: i64 = 5;
    try std.testing.expectEqual(@as(i64, 6), nox_atomic_rc_add(&v, 1));
    try std.testing.expectEqual(@as(i64, 4), nox_atomic_rc_sub(&v, 2));
    try std.testing.expectEqual(@as(i64, 4), v);
}

test "R1-P1.1 (v2.2.51): satır içi → ayrı tampon (stash) büyümesi içeriği korur ve blok boyutları DebugAllocator denetimiyle serbest bırakılır" {
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt); // sızıntı/boyut uyuşmazlığı burada yakalanır
    const esz: usize = 8;
    const b: [*]u8 = @ptrCast(nox_list_new(rt, 2, esz) orelse return error.AllocFailed);
    var d = abi_layout.listData(b);
    @as(*align(1) i64, @ptrCast(d)).* = 11;
    @as(*align(1) i64, @ptrCast(d + 8)).* = 22;
    var len: usize = 2;
    // satır içi (cap 2) → ayrı tampon → havuz sınıfları → büyük (> 256 KiB) bloklar
    while (abi_layout.listCap(b) < 70_000) {
        const nd = nox_list_reserve_cap(rt, b, listNextCap(abi_layout.listCap(b)), esz) orelse return error.AllocFailed;
        d = @ptrCast(nd);
        try std.testing.expectEqual(@as(usize, 2), listInlineCap(b)); // stash: satır içi kapasite sabit kalır (serbest bırakma boyutu)
        try std.testing.expectEqual(@as(i64, 11), @as(*align(1) i64, @ptrCast(d)).*);
        try std.testing.expectEqual(@as(i64, 22), @as(*align(1) i64, @ptrCast(d + 8)).*);
        while (len < abi_layout.listCap(b)) : (len += 1) @as(*align(1) i64, @ptrCast(d + len * 8)).* = @intCast(len * 3);
        abi_layout.listSetLen(b, len);
    }
    var k: usize = 2;
    while (k < len) : (k += 1) try std.testing.expectEqual(@as(i64, @intCast(k * 3)), @as(*align(1) i64, @ptrCast(d + k * 8)).*);
    nox_list_free_payload(rt, b, esz);
}

test "v2.9.14 (FD2.2): nox_list_fix satır içi ve büyümüş listeyi tam kapasiteli sabit tampona taşır; serbest bırakma boyutları doğru" {
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    const esz: usize = 8;
    // satır içi, cap == len
    const a: [*]u8 = @ptrCast(nox_list_new(rt, 3, esz) orelse return error.AllocFailed);
    var k: usize = 0;
    while (k < 3) : (k += 1) @as(*align(1) i64, @ptrCast(abi_layout.listData(a) + k * 8)).* = @intCast(k + 7);
    try std.testing.expectEqual(@as(i32, 0), nox_list_is_fixed(a));
    nox_list_fix(rt, a, esz);
    try std.testing.expectEqual(@as(i32, 1), nox_list_is_fixed(a));
    try std.testing.expect(!abi_layout.listIsInline(a));
    try std.testing.expectEqual(@as(usize, 3), abi_layout.listCap(a));
    try std.testing.expectEqual(@as(usize, 3), listInlineCap(a));
    k = 0;
    while (k < 3) : (k += 1) try std.testing.expectEqual(@as(i64, @intCast(k + 7)), @as(*align(1) i64, @ptrCast(abi_layout.listData(a) + k * 8)).*);
    nox_list_fix(rt, a, esz); // ikinci çağrı etkisiz
    try std.testing.expectEqual(@as(usize, 3), abi_layout.listCap(a));
    nox_list_free_payload(rt, a, esz);
    // büyümüş (ayrı tampon, cap > len)
    const b: [*]u8 = @ptrCast(nox_list_new(rt, 1, esz) orelse return error.AllocFailed);
    _ = nox_list_reserve_cap(rt, b, 16, esz) orelse return error.AllocFailed;
    abi_layout.listSetLen(b, 5);
    nox_list_fix(rt, b, esz);
    try std.testing.expectEqual(@as(i32, 1), nox_list_is_fixed(b));
    try std.testing.expectEqual(@as(usize, 5), abi_layout.listCap(b));
    try std.testing.expectEqual(@as(usize, 1), listInlineCap(b));
    nox_list_free_payload(rt, b, esz);
}

test "R2-F (v2.2.55): nox_list_extend_from_bytes baytları genişleterek ekler, büyür ve mevcut elemanları korur" {
    const rt = asap.nox_runtime_init() orelse return error.InitFailed;
    defer asap.nox_runtime_deinit(rt);
    const b: [*]u8 = @ptrCast(nox_list_new(rt, 0, 1) orelse return error.AllocFailed);
    var big: [5000]u8 = undefined;
    for (&big, 0..) |*c, i| c.* = @intCast(i % 251);
    nox_u8list_extend_from_bytes(rt, b, @intCast(@intFromPtr(&big)), 3);
    nox_u8list_extend_from_bytes(rt, b, @intCast(@intFromPtr(&big) + 3), 0); // n = 0: değişmez
    nox_u8list_extend_from_bytes(rt, b, @intCast(@intFromPtr(&big) + 3), 4997); // büyütme (4 → 8 → … )
    try std.testing.expectEqual(@as(usize, 5000), abi_layout.listLen(b));
    const d = abi_layout.listData(b);
    for (big, 0..) |c, i| try std.testing.expectEqual(c, d[i]);
    nox_list_free_payload(rt, b, 1);
}
