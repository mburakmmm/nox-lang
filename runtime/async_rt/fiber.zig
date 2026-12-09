//! Nox async runtime — yığınlı (stackful) fiber ilkeli (bkz. nox-teknik-
//! spesifikasyon.md §3.21, "Eşzamanlılık modeli"). Go'nun goroutine'leri
//! gibi: her `Fiber` kendi SABİT boyutlu yığınını alır; bağlam değişimi
//! elle yazılmış montaj rutinleriyle yapılır (Zig'in kendisi 0.11'den beri
//! dilde async/await İÇERMEDİĞİNDEN) — aarch64 İÇİN `swap_aarch64.S`,
//! x86-64 İÇİN `swap_x86_64.S` (Faz R.2, bkz. o dosyanın belge notu),
//! riscv64 İÇİN `swap_riscv64.S` (v2.0.4, Linux LP64D).
//!
//! **Kapsam (aarch64 + x86-64 + riscv64):** bu katman TEK BAŞINA
//! "eşzamanlı çalıştırma" sağlamaz — yalnızca "iki bağlam arasında elle
//! geçiş" ilkelini sağlar. Zamanlanma (hangi fiber'ın ne zaman çalışacağı),
//! `Task`/`Channel` semantiği ve deadlock tespiti `scheduler.zig`dedir.
//!
//! **Faz R.2 mimari notu — `Context`in mimariye göre KÖKTEN FARKLI şekli:**
//! aarch64'te callee-saved (çağrı-korumalı) yazmaçlar (x19-x28, fp, lr,
//! d8-d15) `Context`in DÜZ alanlarında SAKLANIR (bkz. `swap_aarch64.S`).
//! riscv64'te s0–s11, ra, sp ve fs0–fs11 düz alanlardadır (`swap_riscv64.S`).
//! x86-64'te İSE SysV ABI'nin callee-saved yazmaçları (rbx, rbp, r12-r15)
//! GELENEKSEL OLARAK yığın üzerinden `push`/`pop` edilir (bkz. `swap_x86_64.
//! S`nin belge notu) — `Context` bu yüzden yalnızca TEK bir alan (`sp`)
//! taşır, kaydedilen yazmaçların KENDİSİ fiber'ın KENDİ yığınının İÇİNDE
//! yaşar. Bu, `Fiber.createWithStack`ın İLK (hiç resume edilmemiş) bağlamı
//! HAZIRLAMA şeklini de DOĞRUDAN etkiler (bkz. o fonksiyonun belge notu) —
//! aarch64'te alanlar DOĞRUDAN atanır, x86-64'te İSE fiber'ın KENDİ
//! yığınına `nox_swap_context`in BEKLEDİĞİ SAHTE bir "önceden push edilmiş"
//! çerçeve ELLE YAZILIR.

const std = @import("std");
const builtin = @import("builtin");
/// Faz F.0.3: `printStackHwmMaxForResearch`in tanı çıktısının enjekte
/// edilebilir olması İçİn — Named-module olarak import edilir (`io.zig`nin
/// AYNI belge notundaki gerekçe): bu dosya `noxrt_mod`dan BAĞIMSIZ olarak
/// da (`build.zig`nin `fiber_test_mod`u, kökü `runtime/async_rt/`) ayrı bir
/// standalone modül OLARAK derleniyor — relative bir `../errors/...` yolu
/// O bağlamda modül sınırını AŞARDI.
const diag_sink = @import("diag_sink");

comptime {
    if (builtin.cpu.arch != .aarch64 and builtin.cpu.arch != .x86_64 and builtin.cpu.arch != .riscv64 and !builtin.cpu.arch.isWasm()) {
        @compileError("runtime/async_rt is currently implemented only for aarch64/x86-64/riscv64 (see nox-teknik-spesifikasyon.md §3.21/Phase R.2 and §3.290)");
    }
}

/// Faz F.0.7 (bkz. plan dosyası "Kritik düzeltme #3"in çözümü): `allocGuardedStackPosix`/
/// `Windows`nin (mmap+mprotect / VirtualAlloc+VirtualProtect) freestanding
/// hedefte HİÇ TANIMLI OLMAYAN `std.posix`/`kernel32` çağrılarını KOŞULSUZ
/// çağırdığı, F.1'in KENDİ deneyiyle KANITLANMIŞ (`std.posix.mmap`in
/// freestanding'de HİÇ MEVCUT OLMADIĞI) gerçek bir derleme hatasıydı —
/// `allocGuardedStack`/`freeGuardedStack`nin dispatch zincirine bu bayrak
/// EKLENEREK, bu iki fonksiyonun gövdesi freestanding hedefte HİÇ semantik
/// analiz EDİLMEZ (`io_reactor.zig`nin `IoReactor` seçim deseniyle AYNI
/// "comptime-bilinen dal TAMAMEN elenir" ilkesi).
/// `+atomics` açık wasm (ADR-015) iş parçacıklı olduğundan yerel (freestanding olmayan) yolları kullanır; çıplak donanım/tek iş parçacıklı wasm "freestanding" kalır.
const is_freestanding = (builtin.os.tag == .freestanding or builtin.os.tag == .other) and !(builtin.cpu.arch.isWasm() and std.Target.wasm.featureSetHas(builtin.cpu.features, .atomics));
const is_wasm = builtin.cpu.arch.isWasm();
/// wasm32'de fiber değiştirme Binaryen Asyncify ile yapılır (bkz. `asyncify.zig`, ADR-014).
const task_local_entry = @import("task_local_entry.zig");
/// v2.3.0: büyüyebilen fiber yığınları + tanılanabilir taşma (yalnız masaüstü yürütülebilirleri; bkz. modül notu).
pub const stack_guard = @import("stack_guard.zig");
comptime {
    if (stack_guard.INITIAL != STACK_SIZE) @compileError("stack_guard.INITIAL, fiber.STACK_SIZE ile aynı olmalı");
}

/// Koruma kuruluysa yeni standart fiber yığınları büyüyebilen türdendir.
fn growableActive() bool {
    if (comptime !stack_guard.enabled_target or is_wasm or is_freestanding) return false;
    if (g_stack_provider.load(.monotonic) != null) return false;
    return stack_guard.isInstalled();
}

/// Standart (havuzlanan) fiber yığını mı: eski sabit `STACK_SIZE` ya da büyüyebilen `GROW_LEN`.
pub fn isStandardStack(stack: []align(STACK_ALIGN) u8) bool {
    if (stack.len == STACK_SIZE) return true;
    if (comptime !stack_guard.enabled_target) return false;
    return stack.len == stack_guard.GROW_LEN;
}

/// Yığının fiber'ın başlangıçta kullandığı (açık) tepe kısmı: büyüyebilende yalnız son `STACK_SIZE` bayt erişilebilir.
fn openTop(stack: []align(STACK_ALIGN) u8) []align(STACK_ALIGN) u8 {
    if (comptime stack_guard.enabled_target) {
        if (stack.len == stack_guard.GROW_LEN) return @alignCast(stack[stack.len - STACK_SIZE ..]);
    }
    return stack;
}
const asyncify = if (is_wasm) @import("asyncify.zig") else struct {};

pub const Context = switch (builtin.cpu.arch) {
    // `swap_aarch64.S`teki alan ofsetleriyle BİRE BİR eşleşmelidir — sıra
    // ya da alan eklemek/çıkarmak montaj dosyasını da güncellemeyi gerektirir.
    .aarch64 => extern struct {
        x19: usize = 0,
        x20: usize = 0,
        x21: usize = 0,
        x22: usize = 0,
        x23: usize = 0,
        x24: usize = 0,
        x25: usize = 0,
        x26: usize = 0,
        x27: usize = 0,
        x28: usize = 0,
        fp: usize = 0,
        lr: usize = 0,
        sp: usize = 0,
        d8: u64 = 0,
        d9: u64 = 0,
        d10: u64 = 0,
        d11: u64 = 0,
        d12: u64 = 0,
        d13: u64 = 0,
        d14: u64 = 0,
        d15: u64 = 0,
        /// v1.99.1 (bkz. CHANGELOG/nox-teknik-spesifikasyon.md §3.183):
        /// `http_serve_multicore`nin N=2 testinde Linux/aarch64 CI'de
        /// GERÇEK, tekrarlanabilir bir `*** stack smashing detected ***`
        /// çökmesi bulundu — `nox_thread_join` (thread_bridge.zig), QBE'nin
        /// ÜRETTİĞİ `main_body` içinden, GERÇEKTEN bir fiber askıya alınıp
        /// (çapraz-OS-iş-parçacığı tamamlanma pipe'ını bekleyerek) SONRA
        /// devam ettirildiğinde ETKİLENİYOR. Kök neden %100 KANITLANAMADI
        /// (yeniden-üretme oranı ortama göre DEĞİŞKEN, ağır izleme
        /// araçları — valgrind/`record full`/yazılım watchpoint'i —
        /// SESSİZCE MASKELİYOR) — AMA `x18` (AAPCS64'ün "platform
        /// yazmacı") `nox_swap_context`ta HİÇ kaydedilip geri
        /// YÜKLENMİYORDU, VE bunu EKLEMEK (aşağıdaki `swap_aarch64.S`
        /// değişikliğiyle BİRLİKTE) GÖZLEMLENEN çöküşü ORTADAN
        /// KALDIRDI (10/10 temiz koşu, ÖNCESİNDE aynı senaryoda GERÇEK
        /// çökmeler GÖZLEMLENMİŞTİ). BU, düşük-riskli/SIFIR-maliyetli bir
        /// savunma-derinliği EKLEMESİDİR (x18'i kaydetmek HİÇBİR ZAMAN
        /// YANLIŞ olamaz, sadece EKSİK bırakılması potansiyel olarak
        /// YANLIŞ olabilir) — KESİN mekanik kanıt (hangi kodun x18'e
        /// GÜVENDİĞİ) BULUNAMADI, bu YÜZDEN bu DÜZELTMENİN kendisi
        /// "ölç, varsayma" disiplinine göre KESİN bir kanıt DEĞİL,
        /// gözlemsel/deneysel bir DÜZELTMEDİR — sorun TEKRAR ortaya
        /// çıkarsa BU alan/yorum İLK bakılacak yerdir.
        x18: usize = 0,
    },
    // Bkz. `swap_x86_64.S`nin belge notu — callee-saved yazmaçlar yığında
    // yaşadığından tek alan yeterlidir.
    .x86_64 => extern struct {
        sp: usize = 0,
    },
    // `swap_riscv64.S` ofsetleriyle bire bir. s1, ilk açılışta `self`
    // işaretçisini trampoline'a taşır (aarch64'teki x19 ile aynı rol).
    .riscv64 => extern struct {
        s1: usize = 0,
        s2: usize = 0,
        s3: usize = 0,
        s4: usize = 0,
        s5: usize = 0,
        s6: usize = 0,
        s7: usize = 0,
        s8: usize = 0,
        s9: usize = 0,
        s10: usize = 0,
        s11: usize = 0,
        fp: usize = 0,
        ra: usize = 0,
        sp: usize = 0,
        fs0: u64 = 0,
        fs1: u64 = 0,
        fs2: u64 = 0,
        fs3: u64 = 0,
        fs4: u64 = 0,
        fs5: u64 = 0,
        fs6: u64 = 0,
        fs7: u64 = 0,
        fs8: u64 = 0,
        fs9: u64 = 0,
        fs10: u64 = 0,
        fs11: u64 = 0,
    },
    // wasm32: yığın değiştirme yoktur; `bridge_wasm.zig` fiber KULLANMAZ (bağlam yalnızca tür uyumu için).
    .wasm32, .wasm64 => asyncify.Context,
    else => @compileError("runtime/async_rt is currently implemented only for aarch64/x86-64/riscv64 (see nox-teknik-spesifikasyon.md §3.21/Phase R.2 and §3.290)"),
};

/// Faz 9.0 F6: ThreadSanitizer fiber açıklamaları (yalnız `-Dsanitize-thread` derlemesinde): yığın değiştiren her geçiş TSan'a bildirilir, aksi halde gölge yığın bozulur.
const tsan = if (builtin.sanitize_thread) struct {
    extern fn __tsan_create_fiber(flags: c_uint) ?*anyopaque;
    extern fn __tsan_destroy_fiber(fiber: ?*anyopaque) void;
    extern fn __tsan_switch_to_fiber(fiber: ?*anyopaque, flags: c_uint) void;
    extern fn __tsan_get_current_fiber() ?*anyopaque;
} else struct {};

const nox_swap_context = if (is_wasm) asyncify.swap else struct {
    extern fn nox_swap_context(old: *Context, new: *Context) void;
}.nox_swap_context;

// GG.25 (bkz. plan dosyası "STACK_SIZE küçültmesi"): GG.23/GG.24'ün DÖRT
// sentetik en-kötü-durum senaryosu + GERÇEK-dünya (Aether v0.6.5/Nyx
// v0.17.0, `NOX_STACK_PAINT`İLE) TEMİZ bir ReleaseFast derlemesiyle
// YENİDEN ölçüldü: regex (400 karakter literal) 1.312 B, JSON (30 seviye
// iç-içe) 17.760 B (EN YÜKSEK sentetik senaryo), sınıf-zinciri release'i
// (`MAX_DIRECT_RELEASE_DEPTH=50`İLE, HERHANGİ bir zincir uzunluğunda SABİT)
// 5.936 B, Aether 4.928 B, Nyx 13.952 B — HEPSİ ÖNCE 128 KiB'e küçültülmüştü.
//
// **GG.25.1 (SONRADAN, AYNI oturumda düzeltme) — 128 KiB'İN GÖZDEN KAÇAN
// riski**: yukarıdaki DÖRT senaryonun HEPSİ çalışma-zamanının KENDİ İÇ
// özyinelemesiydi — HİÇBİRİ SIRADAN bir KULLANICI Nox fonksiyonunun
// GERÇEK özyinelemesini (`def f(n): ... return f(n-1)` gibi) ÖLÇMEDİ.
// Harici bir incelemenin işaret ettiği BU boşluk SONRADAN test edildi:
// KUYRUK-özyinelemeli desenler LLVM TARAFINDAN SESSİZCE döngüye
// çevrildiğinden (yığın büyümesi SIFIR görünür, YANILTICI), AMA GERÇEK
// (kuyruk-OLMAYAN, heap-tahsisi İÇEREN — LLVM'in döngüye ÇEVİREMEYECEĞİ)
// bir özyineleme SEVİYE-BAŞINA ~48-80 B (fonksiyon karmaşıklığına göre)
// GERÇEK yığın tüketiyor — 128 KiB'de bu SADECE ~1.600-2.700 seviye
// (Python'un varsayılan 1.000 özyineleme sınırının ~1.6-2.7 katı, AMA
// DAR bir pay) güvenli DEMEKTİ. **192 KiB'e YÜKSELTİLDİ** — orta-
// karmaşıklıkta bir fonksiyon İçİn ~2.400 seviye (Python'un ~%140 FAZLASI,
// DAHA RAHAT bir pay) sağlarken, 256 KiB'e göre YİNE DE adres-alanında
// ~%25 kazanım BIRAKIR. Yukarıdaki DÖRT senaryonun HEPSİ 192 KiB'İN de
// ÇOK RAHAT altında kalmaya DEVAM eder (EN YÜKSEK/JSON: hedefin SADECE
// ~%9'u).
pub const STACK_SIZE: usize = 192 * 1024;
pub const STACK_ALIGN: usize = 16;

/// Faz MN.8, Bulgu C — GÜVENLİK AĞI: fiber yığınları ARTIK düz `std.mem.
/// Allocator.alignedAlloc` YERİNE `mmap`+`mprotect` (POSIX) / `VirtualAlloc`+
/// `VirtualProtect` (Windows) İLE, KULLANILABİLİR `STACK_SIZE` bölgesinin
/// HEMEN ALTINDA (yığın AŞAĞI doğru büyüdüğünden) 1 sayfalık ERİŞİLEMEZ bir
/// "koruma sayfası" (guard page) İLE tahsis edilir. Bir yığın taşması ARTIK
/// SESSİZCE bitişik belleği bozmak YERİNE BELİRLİ bir SIGSEGV/erişim-ihlaline
/// dönüşür — GERÇEK bir güvenlik/doğruluk kazancı, `STACK_SIZE`in KENDİSİ
/// BU FAZDA DEĞİŞMEZ (256 KiB olarak KALIR; küçültme AYRI, ÖLÇÜME-DAYALI
/// bir gelecek fazdır). `Scheduler.acquireStack`/`releaseStack`nin havuz
/// mantığı (`stack_pool`) DEĞİŞMEZ — bir yığın HAVUZDAN GERİ KAZANILDIĞINDA
/// koruma sayfası ZATEN YERİNDE KALIR (yeniden mmap/mprotect GEREKMEZ,
/// SADECE `acquireStack`nin havuz-BOŞ dalı VE `releaseStack`/`deinit`nin
/// KENDİSİ, `Scheduler`'in KENDİ `allocator`i YERİNE bu fonksiyonları
/// çağıracak şekilde güncellenir).
fn guardPageSize() usize {
    return std.heap.pageSize();
}

/// Faz F.0.4 (bkz. plan dosyası "Fiber yığın kaynağı enjeksiyonu"):
/// `allocGuardedStack`/`freeGuardedStack`in (aşağıda) KOŞULSUZ mmap/
/// VirtualAlloc bağımlılığını enjekte edilebilir yapan arayüz —
/// `std.mem.Allocator`nin AYNI ptr+vtable ŞEKLİ (repo'daki TEK
/// kanıtlanmış enjekte-edilebilir-arayüz emsali, YENİ bir desen İCAT
/// EDİLMEDİ). `alloc`, TAM OLARAK `STACK_SIZE` bayt, `STACK_ALIGN`a
/// hizalı bir dilim DÖNMELİDİR (`createWithStack`in yığın-tepesi
/// aritmetiği BUNU VARSAYAR) — guard-page/taşma-koruma semantiği
/// TAMAMEN sağlayıcının KENDİ SORUMLULUĞUDUR (bkz. plan dosyasının
/// "Kapsam Dışı" bölümü).
pub const StackProviderVTable = struct {
    alloc: *const fn (ctx: ?*anyopaque) ?[]align(STACK_ALIGN) u8,
    free: *const fn (ctx: ?*anyopaque, stack: []align(STACK_ALIGN) u8) void,
};

pub const StackProvider = struct {
    ctx: ?*anyopaque = null,
    vtable: *const StackProviderVTable,
};

/// Faz F.0.1'in `dispatch_registry.zig`sıyla AYNI "program-genelinde,
/// TEK, atomik, `.monotonic`" deseni — kayıt HER ZAMAN programın EN
/// BAŞINDA (herhangi bir fiber/Scheduler yaratılmadan ÖNCE, host'un KENDİ
/// bootstrap kodu TARAFINDAN) yapılır, bu YÜZDEN `.monotonic` YETERLİDİR
/// (`pool_ever_active`/`fiber_ever_active`nin AYNI "program-sırası +
/// happens-before" gerekçesi, bkz. `asap.zig`). Sağlayıcının KENDİSİ
/// (`*const StackProvider`) çağıranın KENDİ, PROGRAM-ÖMÜRLÜ statik/global
/// depolamasında YAŞAMALIDIR (`dispatch_registry`nin fonksiyon-işaretçisi
/// kaydıyla AYNI "host sahiplenir" varsayımı).
var g_stack_provider: std.atomic.Value(?*const StackProvider) = .init(null);

/// GERÇEK bir freestanding host (VEYA bir test, sahte bir sağlayıcıyla
/// davranışı doğrulamak İçİn) TARAFINDAN çağrılır. `pub fn` (export
/// DEĞİL — HENÜZ codegen'DEN ÇAĞRILMIYOR, F.0.2/F.0.3'ün KENDİ
/// registrasyon fonksiyonlarıyla AYNI gerekçe).
pub fn nox_register_stack_provider(provider: ?*const StackProvider) void {
    g_stack_provider.store(provider, .monotonic);
}

const WinVirtual = if (builtin.os.tag == .windows) struct {
    extern "kernel32" fn VirtualAlloc(lpAddress: ?*anyopaque, dwSize: usize, flAllocationType: u32, flProtect: u32) callconv(.c) ?*anyopaque;
    extern "kernel32" fn VirtualProtect(lpAddress: *anyopaque, dwSize: usize, flNewProtect: u32, lpflOldProtect: *u32) callconv(.c) i32;
    extern "kernel32" fn VirtualFree(lpAddress: *anyopaque, dwSize: usize, dwFreeType: u32) callconv(.c) i32;
} else struct {};

const WIN_MEM_COMMIT: u32 = 0x1000;
const WIN_MEM_RESERVE: u32 = 0x2000;
const WIN_MEM_RELEASE: u32 = 0x8000;
const WIN_PAGE_READWRITE: u32 = 0x04;
const WIN_PAGE_NOACCESS: u32 = 0x01;

fn allocGuardedStackWindows(size: usize) ![]align(STACK_ALIGN) u8 {
    const page = guardPageSize();
    const total = page + size;
    const base = WinVirtual.VirtualAlloc(null, total, WIN_MEM_COMMIT | WIN_MEM_RESERVE, WIN_PAGE_READWRITE) orelse return error.VirtualAllocFailed;
    var old_protect: u32 = 0;
    if (WinVirtual.VirtualProtect(base, page, WIN_PAGE_NOACCESS, &old_protect) == 0) {
        _ = WinVirtual.VirtualFree(base, 0, WIN_MEM_RELEASE);
        return error.VirtualProtectFailed;
    }
    const usable_addr = @intFromPtr(base) + page;
    const usable_ptr: [*]align(STACK_ALIGN) u8 = @ptrFromInt(usable_addr);
    return usable_ptr[0..size];
}

fn freeGuardedStackWindows(stack: []align(STACK_ALIGN) u8) void {
    const page = guardPageSize();
    const base_addr = @intFromPtr(stack.ptr) - page;
    const base: *anyopaque = @ptrFromInt(base_addr);
    _ = WinVirtual.VirtualFree(base, 0, WIN_MEM_RELEASE);
}

fn allocGuardedStackPosix(size: usize) ![]align(STACK_ALIGN) u8 {
    const page = guardPageSize();
    const total = page + size;
    const region = try std.posix.mmap(
        null,
        total,
        .{ .READ = true, .WRITE = true },
        .{ .TYPE = .PRIVATE, .ANONYMOUS = true },
        -1,
        0,
    );
    errdefer std.posix.munmap(region);
    // Koruma sayfası — KULLANILABİLİR bölgenin ALTINDA (stack AŞAĞI büyür).
    if (std.c.mprotect(@ptrCast(region.ptr), page, .{}) != 0) {
        return error.MprotectFailed;
    }
    const usable_addr = @intFromPtr(region.ptr) + page;
    const usable_ptr: [*]align(STACK_ALIGN) u8 = @ptrFromInt(usable_addr);
    return usable_ptr[0..size];
}

fn freeGuardedStackPosix(stack: []align(STACK_ALIGN) u8) void {
    const page = guardPageSize();
    const base_addr = @intFromPtr(stack.ptr) - page;
    const base_ptr: [*]align(std.heap.page_size_min) u8 = @ptrFromInt(base_addr);
    std.posix.munmap(base_ptr[0 .. page + stack.len]);
}

/// Standart olmayan boyutlu (genellikle daha BÜYÜK) koruma-sayfalı yığın: derin yığın isteyen iş (ör. `std.http` + TLS ~128-192 KiB, bkz. spec §3.321.5) için. Yalnızca POSIX/Windows'ta
/// (mmap/VirtualAlloc); enjekte edilmiş sağlayıcıda, wasm'de ve freestanding'de standart boyut dışı yığın YOKTUR (`error.StackAllocFailed`; çağıran standart yola düşer).
pub fn allocGuardedStackSized(size: usize) ![]align(STACK_ALIGN) u8 {
    if (size == STACK_SIZE) return allocGuardedStack();
    if (g_stack_provider.load(.monotonic) != null or is_wasm or is_freestanding) return error.StackAllocFailed;
    if (builtin.os.tag == .windows) return allocGuardedStackWindows(size);
    return allocGuardedStackPosix(size);
}

pub fn allocGuardedStack() ![]align(STACK_ALIGN) u8 {
    if (g_stack_provider.load(.monotonic)) |p| {
        return p.vtable.alloc(p.ctx) orelse error.StackAllocFailed;
    }
    // v2.3.0: büyüyebilen yığın; ayrılamazsa (adres alanı/commit sınırı) eski sabit 192 KiB yığına düşülür.
    if (growableActive()) {
        if (stack_guard.allocGrowable(STACK_ALIGN)) |s| return s else |_| {}
    }
    if (comptime is_wasm) {
        // wasm32: mmap/koruma sayfası yok; gölge yığın bellekten ayrılır (taşma koruması Asyncify arabelleği boyutundan bağımsızdır).
        return std.heap.page_allocator.alignedAlloc(u8, .fromByteUnits(STACK_ALIGN), STACK_SIZE) catch error.StackAllocFailed;
    } else if (comptime is_freestanding) {
        return error.StackAllocFailed;
    } else if (builtin.os.tag == .windows) {
        return allocGuardedStackWindows(STACK_SIZE);
    } else {
        return allocGuardedStackPosix(STACK_SIZE);
    }
}

/// Perf P0.4 (v2.2.152): `out.len` adet standart (`STACK_SIZE`) koruma-sayfalı yığını TOPLU tahsis eder, doldurulan sayıyı (≥ 1) döner.
/// POSIX'te TEK `mmap` bölgesi `[koruma|yığın][koruma|yığın]...` düzeninde bölünür ve yalnız her koruma sayfası `mprotect` edilir — yığın başına
/// `mmap`+`mprotect` (2 sistem çağrısı) yerine ~1. Düzen `allocGuardedStackPosix`in tekli düzeniyle AYNIdır (koruma sayfası her yığının HEMEN
/// ALTINDA), bu yüzden `freeGuardedStack`ın tekli `munmap`ı (POSIX bir eşlemenin alt aralığını kaldırmaya izin verir) ve taşma koruması
/// (`guard_overflow_repro.zig`) değişmez. Enjekte sağlayıcı, wasm, freestanding, Windows (`VirtualFree(MEM_RELEASE)` yalnız tahsis tabanını
/// serbest bırakabilir) ya da sayfa-katı olmayan `STACK_SIZE`ta tekli `allocGuardedStack`e düşülür. Ortada `mprotect` başarısız olursa
/// kalan bölge geri verilir ve o ana kadar kurulanlar döner.
pub fn allocGuardedStackBatch(out: [][]align(STACK_ALIGN) u8) !usize {
    std.debug.assert(out.len >= 1);
    if (growableActive()) {
        if (stack_guard.allocGrowableBatch(STACK_ALIGN, out)) |n| return n else |_| {}
    }
    if (comptime (is_wasm or is_freestanding or builtin.os.tag == .windows)) {
        out[0] = try allocGuardedStack();
        return 1;
    }
    const page = guardPageSize();
    if (out.len == 1 or g_stack_provider.load(.monotonic) != null or STACK_SIZE % page != 0) {
        out[0] = try allocGuardedStack();
        return 1;
    }
    const stride = page + STACK_SIZE;
    const region = try std.posix.mmap(
        null,
        stride * out.len,
        .{ .READ = true, .WRITE = true },
        .{ .TYPE = .PRIVATE, .ANONYMOUS = true },
        -1,
        0,
    );
    for (out, 0..) |*slot, i| {
        const base: [*]align(std.heap.page_size_min) u8 = @alignCast(region.ptr + i * stride);
        if (std.c.mprotect(@ptrCast(base), page, .{}) != 0) {
            std.posix.munmap(@alignCast(region[i * stride ..]));
            if (i == 0) return error.MprotectFailed;
            return i;
        }
        const usable: [*]align(STACK_ALIGN) u8 = @alignCast(base + page);
        slot.* = usable[0..STACK_SIZE];
    }
    return out.len;
}

pub fn freeGuardedStack(stack: []align(STACK_ALIGN) u8) void {
    if (g_stack_provider.load(.monotonic)) |p| {
        p.vtable.free(p.ctx, stack);
        return;
    }
    if (comptime stack_guard.enabled_target) {
        if (stack.len == stack_guard.GROW_LEN) {
            stack_guard.freeGrowable(@intFromPtr(stack.ptr));
            return;
        }
    }
    if (comptime is_wasm) {
        std.heap.page_allocator.free(stack);
    } else if (comptime is_freestanding) {
        return;
    } else if (builtin.os.tag == .windows) {
        freeGuardedStackWindows(stack);
    } else {
        freeGuardedStackPosix(stack);
    }
}

// GG.23 (bkz. plan dosyası "fiber-stack sertleştirmesi", Madde 4): fiber
// yığınlarının GERÇEK yüksek-su-işaretini (high-water-mark) ölçen KALICI,
// SIFIR-varsayılan-maliyetli bir "stack-painting" aracı — `NOX_STRESS_
// ROUNDS`/`NOX_SOAK_SECONDS`nin AYNI "env-değişkeniyle KAPILI, VARSAYILAN
// SIFIR maliyet" deseni (bkz. `worker_pool.zig`nin `stressRoundsFromEnv`ı),
// `fiber_ever_active`/`pool_ever_active`nin AYNI "bir kez çözülüp atomik'e
// önbelleğe alınan bayrak" deseni (bkz. `asap.zig`). ARAŞTIRMA turunun
// GEÇİCİ/worktree'ye özel enstrümantasyonunun KALICI sürümü — bu turun
// KENDİSİ bir STACK_SIZE kararı ALDIĞINDAN VE gelecekte YENİ özyinelemeli
// runtime kodu eklenebileceğinden, bu KÜÇÜK aracı KALICI TUTMAK gelecekteki
// benzer araştırmaları SIFIRDAN İNŞA ETMEKTEN daha İYİdir.
//
// Teknik: `NOX_STACK_PAINT` AYARLIYSA, bir yığın havuzdan/tazeden
// EDİNİLDİĞİNDE (`Scheduler.acquireStack`) KULLANILABİLİR TÜM bölge
// imzalı bir 8-baytlık desenle (`0xDEADBEEFCAFEBABE`) BOYANIR; yığın
// GERİ VERİLDİĞİNDE (`Scheduler.releaseStack`) GUARD SAYFASINA en yakın
// (DÜŞÜK adresli, yığın AŞAĞI büyüdüğünden EN DERİN kullanım noktası)
// UÇTAN taranıp desenin İLK bozulduğu nokta bulunur — `STACK_SIZE - o
// nokta` GERÇEK yüksek-su-işaretidir. Süreç-çapında bir atomik MAX'a
// katkıda bulunur, `nox_runtime_deinit` (bkz. `asap.zig`) BUNU stderr'e
// `NOX_STACK_HWM_BYTES=<n>` OLARAK (kolay `grep`lenebilir TEK bir satır)
// yazar.
const STACK_PAINT_MAGIC: u64 = 0xDEADBEEFCAFEBABE;

var g_stack_paint_resolved = std.atomic.Value(bool).init(false);
var g_stack_paint_enabled = std.atomic.Value(bool).init(false);
var g_stack_hwm_max = std.atomic.Value(usize).init(0);

/// Süreç-genelinde BİR KEZ `NOX_STACK_PAINT` env-değişkenini okuyup
/// atomik bir bayrağa önbelleğe alır — AYARLANMAMIŞSA (varsayılan,
/// GERÇEK `noxc` derlemelerinin/testlerin EZİCİ ÇOĞUNLUĞU) `acquireStack`/
/// `releaseStack`in her çağrısında SADECE İKİ ATOMİK OKUMA maliyeti
/// (paint/measure gövdelerinin KENDİSİ HİÇ ÇALIŞMAZ). Birden fazla iş
/// parçacığının AYNI ANDA çözmesi ZARARSIZDIR (env-değişkeni SÜREÇ BOYUNCA
/// SABİTTİR, HER iş parçacığı AYNI değeri hesaplar — `cycle_detector.zig`nin
/// `resolveSymbol`ıyla AYNI "idempotent redundant-write" gerekçesi).
fn stackPaintEnabled() bool {
    // Faz F.0.7 (bkz. plan dosyası "Kritik düzeltme #3"in çözümü):
    // `std.c.getenv` freestanding'de libc bağımlılığı GEREKTİRİR
    // ("dependency on libc must be explicitly specified") — bu ARAŞTIRMA
    // aracı freestanding'de ANLAMSIZDIR (env değişkeni KAVRAMI YOK),
    // KOŞULSUZ `false` (kapalı) döner.
    if (comptime is_freestanding or (is_wasm and builtin.os.tag == .freestanding)) return false;
    if (!g_stack_paint_resolved.load(.monotonic)) {
        const enabled = std.c.getenv("NOX_STACK_PAINT") != null;
        g_stack_paint_enabled.store(enabled, .monotonic);
        g_stack_paint_resolved.store(true, .monotonic);
    }
    return g_stack_paint_enabled.load(.monotonic);
}

/// `stack`in KULLANILABİLİR TÜM bölgesini imzalı desenle boyar —
/// `Scheduler.acquireStack`nin HER dönüşünde (havuzdan geri kazanılan VE
/// taze tahsis edilen, İKİSİ de) çağrılır.
pub fn paintStackForResearch(full: []align(STACK_ALIGN) u8) void {
    if (!stackPaintEnabled()) return;
    const stack = openTop(full); // büyüyebilen yığının PROT_NONE alanına dokunma
    const n_words = stack.len / @sizeOf(u64);
    const words: [*]u64 = @ptrCast(@alignCast(stack.ptr));
    var i: usize = 0;
    while (i < n_words) : (i += 1) words[i] = STACK_PAINT_MAGIC;
}

/// `stack`i GUARD SAYFASINA en yakın (DÜŞÜK adresli) UÇTAN tarayıp
/// deseni bozan İLK 8-baytlık kelimeyi bulur — bu, BU fiber-kullanımının
/// yüksek-su-işaretidir. Süreç-çapında atomik MAX'a katkıda bulunur.
/// `Scheduler.releaseStack`nin HER çağrısında (yığın havuza/genel
/// ayırıcıya GERİ VERİLMEDEN HEMEN ÖNCE) çağrılır.
pub fn measureStackHwmForResearch(full: []align(STACK_ALIGN) u8) void {
    if (!stackPaintEnabled()) return;
    const stack = openTop(full);
    const n_words = stack.len / @sizeOf(u64);
    const words: [*]const u64 = @ptrCast(@alignCast(stack.ptr));
    var i: usize = 0;
    while (i < n_words) : (i += 1) {
        if (words[i] != STACK_PAINT_MAGIC) break;
    }
    const hwm = (n_words - i) * @sizeOf(u64);
    var cur = g_stack_hwm_max.load(.monotonic);
    while (hwm > cur) {
        cur = g_stack_hwm_max.cmpxchgWeak(cur, hwm, .monotonic, .monotonic) orelse break;
    }
}

/// Süreç-çapında ölçülen maksimumu stderr'e yazar — `nox_runtime_deinit`
/// (bkz. `asap.zig`) TARAFINDAN çağrılır. `NOX_STACK_PAINT` AYARLANMADIYSA
/// (varsayılan) HİÇBİR ŞEY YAZMAZ (SESSİZ, mevcut sızıntı-denetimi "boş
/// stderr" varsayımını BOZMAZ — bkz. `codegen_golden_test.zig`nin `expectGolden`ı).
pub fn printStackHwmMaxForResearch(rt: ?*anyopaque) void {
    if (!stackPaintEnabled()) return;
    diag_sink.report(rt, "NOX_STACK_HWM_BYTES={d}\n", .{g_stack_hwm_max.load(.monotonic)});
}

pub const FiberFn = *const fn (*anyopaque) void;

/// v2.2.63 (Pulse NOX-ASYNC-001, `Task.cancel()` uyandırması): bir fiber bir kanal alımında / bir görev beklemesinde askıya girerken bir `CancelWait` kaydı bırakır; `Task.cancel()`
/// bu kaydı ATOMİK olarak sahiplenip (`reg.swap(null)`) `unpark` ile bekleyişi kaldırır (kanal kuyruğundan / hedef görevin bekleyen alanından çıkarır) ve fiber'ı uyandırır.
/// Normal tamamlanma yolu (gönderici/görev bitişi) kaydı ELLEMEZ: fiber uyanınca kaydı geri almayı dener; bir iptal-sahiplenmesi sürüyorsa `done` bayrağını bekler (kaydın
/// bulunduğu yığın çerçevesi, iptal eden taraf işini bitirmeden çözülmesin diye).
pub const CancelWait = struct {
    ctx: *anyopaque,
    /// Bekleyişi kaldırmayı dener. Kaldırdıysa (`true`) `woken`ı `true` yapmış VE fiber'ı uyandırmış olmalıdır; bekleyiş zaten tüketildiyse (`false`) hiçbir şey yapmaz.
    unpark: *const fn (ctx: *anyopaque, woken: *std.atomic.Value(bool)) bool,
    done: std.atomic.Value(bool) = .init(false),
};

/// Bir Task'ın iptal-uyandırma durumu (Task struct'ının alanı: Task yaşadığı sürece geçerli, fiber'den bağımsız).
pub const CancelPark = struct {
    reg: std.atomic.Value(?*CancelWait) = .init(null),
    /// Son bekleyiş iptal nedeniyle bozuldu (alınan değer geçersiz): derleyicinin `await` sonrası denetimi bunu tüketir (`nox_task_take_cancel_woken`).
    woken: std.atomic.Value(bool) = .init(false),
};

pub const Fiber = struct {
    ctx: Context = .{},
    /// Bu fiber'ı `resume_` eden tarafın bağlamı — `yield`/bitişte buraya
    /// geri döneriz. Her `resume_` çağrısında güncellenir (bir fiber farklı
    /// zamanlarda farklı çağıranlar tarafından resume edilebilir — bkz.
    /// zamanlayıcı).
    return_ctx: ?*Context = null,
    stack: []align(STACK_ALIGN) u8,
    /// v2.3.0: büyüyebilen yığının durumu (yalnız `stack.len == stack_guard.GROW_LEN`) ve fiber'a girerken kaydedilen
    /// iş parçacığı durumu (`resume_` yazar, fiber'ın kendi `yield`i geri yükler — takas sonrası çağıran `self`e dokunmaz).
    sg_region: ?stack_guard.Region = null,
    sg_saved: stack_guard.Saved = .{},
    entry: FiberFn,
    arg: *anyopaque,
    finished: bool = false,
    /// wasm32: bu fiber'ın Asyncify sürücüsünden çağrılan kökü (`WasmRoot.run` -> `wasmTrampoline`).
    wasm_root: if (is_wasm) WasmRoot else void = if (is_wasm) .{ .base = .{ .run = &WasmRoot.runFiber } } else {},
    allocator: std.mem.Allocator,
    /// Faz MN.2: eskiden `RuntimeState.pending_exception`/`pending_
    /// exception_line`di (bkz. `runtime/errors/handle.zig`) — bir istisna
    /// `raise` EDİLDİĞİNDEN yakalanana/YENİDEN fırlatılana KADAR, ARADA
    /// hiçbir yield noktası GEÇMEDEN, SAF senkron QBE kontrol akışıyla
    /// (her çağrı sitesi `nox_exception_pending`i KONTROL EDER) yayılır
    /// — bu YÜZDEN Fiber'e taşımak GÜVENLİDİR (hash-tohumunun AKSİNE,
    /// bkz. `dict.zig`nin belge notu — burada AYNI OS iş parçacığında
    /// farklı iki fiber'ın AYNI bekleyen istisnayı GÖRMESİ gerekmez,
    /// ÇÜNKÜ bir istisna ASLA bir fiber'ın kendi çalışma penceresini
    /// AŞAN bir ömre sahip DEĞİLDİR). `RuntimeState`te BIRAKILMIŞ olması
    /// (`pending_exception`, önceki tasarım) MN.3b/MN.4'te (`RuntimeState`
    /// BİRDEN FAZLA worker OS iş parçacığı ARASINDA PAYLAŞILDIĞINDA) GERÇEK
    /// bir yarış durumu (İKİ worker'ın AYNI ANDA `raise` etmesi) OLURDU —
    /// bu YÜZDEN buraya taşınması ZORUNLUYDU (hash-tohumunun AKSİNE, bir
    /// "BİLİNÇLİ taşınmadı" durumu DEĞİL).
    pending_exception: ?*anyopaque = null,
    pending_exception_line: i64 = 0,
    /// Faz SC.2 (bkz. plan dosyası "Task[T].cancel() + CancelledError"):
    /// BU fiber (spawn edilmişse) KENDİ Task'ının `cancel_requested`
    /// bayrağına İŞARETÇİ — `scheduler.zig`nin `spawn`ı TARAFINDAN BİR
    /// KEZ ayarlanır. `null` = BU fiber bir Task'a AİT DEĞİL (main/
    /// senkron top-level kod). `Task` struct'ının KENDİSİ (fiber DEĞİL)
    /// BU alanın YAŞAM SÜRESİNİ GARANTİ eder: fiber ÇALIŞIRKEN
    /// (`entryTrampoline`nin `self.func(...)` dönene KADAR) Task ASLA
    /// serbest bırakılamaz (bkz. `nox_async_destroy_task`nin DETACHED/
    /// refcount protokolü) — bu YÜZDEN BU işaretçi fiber'ın KENDİ, TÜM
    /// çalışma ömrü BOYUNCA GÜVENLE geçerlidir.
    cancel_flag: ?*std.atomic.Value(bool) = null,
    /// v2.2.63 (Pulse NOX-ASYNC-001): bu fiber (spawn edilmişse) KENDİ Task'ının iptal-uyandırma kaydına işaretçi (`CancelPark`); `cancel_flag` ile aynı yaşam süresi garantisi.
    /// `null` = bu fiber bir Task'a ait değil ya da iptalle uyandırılamaz (`ThreadHandle` çocuğu).
    park: ?*CancelPark = null,
    /// `net_dial.zig`'in DNS+bağlanma son tarihi (monoton ns; 0 = yok) ve "son tarih aşıldı" bayrağı. Zamanlayıcı iş parçacığındaki fiber'lar askıya alınınca birbirinin
    /// iş parçacığı-yerel durumunu ezmesin diye bu durum fiber'ın KENDİSİNDE tutulur (iş parçacığı-yerel yedek yalnızca fiber olmayan çağıranlar içindir).
    net_deadline_ns: i64 = 0,
    net_timed_out: bool = false,
    /// `net_dial` için: bu fiber'ın sıradaki bağlanması bir HTTP CONNECT tüneli olarak vekil üzerinden yapılacaksa tünel açıklaması (opak; bkz. `net_dial.Tunnel`). Fiber-yerel çünkü fiber'lar aynı OS iş parçacığını paylaşır.
    net_tunnel: ?*const anyopaque = null,
    /// `net_dial` için: bu fiber'ın sıradaki bağlanması DNS çözülmeden sabit bir IP'ye yapılacaksa (SSRF/DNS-rebinding savunması) o IP'nin açıklaması (opak; bkz. `net_dial.Pin`).
    net_pin: ?*const anyopaque = null,
    /// Faz OO.2 (bkz. nox-teknik-spesifikasyon.md §3.83, `TaskLocal[T]`):
    /// bu fiber'a ÖZGÜ, `TaskLocal` tutamacı işaretçisiyle ANAHTARLANMIŞ
    /// depolama — `runtime/async_rt/task_local.zig`nin `nox_tasklocal_
    /// get/set/clear`i BU haritayı okur/yazar (`bridge.zig`nin `currentFiber()`
    /// erişimcisi ÜZERİNDEN). Fiber yok edilirken (`destroy`/
    /// `destroyKeepStack`) TAMAMEN boşaltılır — bkz. o fonksiyonların
    /// belge notu (leftover değerlerin `release_kind`e göre serbest
    /// bırakılması `task_local.zig`nin `drainTaskLocals`inde yapılır).
    task_locals: task_local_entry.Map = .empty,

    /// Faz MN.2 (bkz. proje planı "LLVM-only atomic ARC + M:N zamanlayıcı"):
    /// eskiden `threadlocal var` OLAN, ama GERÇEKTEN mutasyona uğrayan
    /// (idempotent önbellek DEĞİL) runtime-içi durum — `nox.random`
    /// (`prng`/`prng_seeded`), `nox.path`/`nox.fs`in "son işlem başarılı
    /// mıydı" bayrakları (`path_last_ok`/`fs_last_ok`), `nox.fs.size`/
    /// `mtime_ms`in ÖNBELLEĞİ (`fs_last_size`/`fs_last_mtime_ms`),
    /// `nox.io.read_line`in satır-arası tampon fazlası (`stdin_leftover`),
    /// VE `nox.json`nin "son ayrıştırma başarılı mıydı" bayrağı
    /// (`json_last_op_ok`). Bir `threadlocal`, work-stealing altında
    /// fiber TAŞINDIĞINDA (bkz. `bridge.currentFiber()`) YANLIŞ OS iş
    /// parçacığının belleğine sessizce çözülürdü — bu alanlar fiber'IN
    /// KENDİSİYLE TAŞINARAK bu tehlikeyi ORTADAN KALDIRIR. İlgili
    /// `runtime/stdlib_shims/*.zig`, fiber DIŞINDA (senkron üst-düzey
    /// kod, `bridge.currentFiber() == null`) ÇAĞRILDIĞINDA KENDİ dosya-
    /// yerel `threadlocal` YEDEĞİNE (BUGÜNKÜ davranışla BİREBİR aynı)
    /// DÜŞER — bkz. o dosyaların KENDİ "fallback" belge notları.
    ///
    /// **BİLİNÇLİ olarak BURAYA TAŞINMAYAN**: `dict.zig`nin hash-tohumu
    /// (`g_hash_seed`/`g_hash_seed_init`) — bkz. `dict.zig`nin KENDİ
    /// belge notu, "neden Fiber'e taşınmadı" (fiber-affine yapmak, AYNI
    /// dict'e AYNI OS iş parçacığında farklı iki fiber'ın dokunması
    /// durumunda insert/lookup arasında SESSİZ bir hash-tutarsızlığı
    /// hatası YARATIRDI — `RuntimeState`e taşınması GEREKİR, ki bu da
    /// `nox_dict_contains`ın ABI'sini değiştirmeyi gerektiren, MN.2'nin
    /// kapsamı DIŞINDA AYRI bir iş).
    prng: std.Random.DefaultPrng = std.Random.DefaultPrng.init(0),
    prng_seeded: bool = false,
    /// ThreadSanitizer: bu fiber'ın TSan tutamacı ve geri dönülecek (çağıran) tutamaç — yalnız `-Dsanitize-thread` derlemesinde kullanılır.
    tsan_fiber: ?*anyopaque = null,
    tsan_ret: ?*anyopaque = null,
    path_last_ok: bool = true,
    fs_last_ok: bool = true,
    fs_last_size: i64 = 0,
    fs_last_mtime_ms: i64 = 0,
    stdin_leftover: std.ArrayListUnmanaged(u8) = .empty,
    json_last_op_ok: bool = true,

    pub fn create(allocator: std.mem.Allocator, entry: FiberFn, arg: *anyopaque) !*Fiber {
        const stack = try allocGuardedStack();
        errdefer freeGuardedStack(stack);
        return createWithStack(allocator, entry, arg, stack);
    }

    /// `create` ile AYNI, ama yığını KENDİSİ tahsis etmez — ÖNCEDEN elde
    /// edilmiş (bkz. `scheduler.zig`, `Scheduler.acquireStack` — havuzdan
    /// geri dönüştürülmüş OLABİLİR) bir yığın alır. Performans fazında
    /// (benchmark darboğaz denetimi) bulundu: 256 KiB'lik yığın, HER
    /// `spawn`da tazeden tahsis edilip HER tamamlanmada serbest bırakılırsa,
    /// genel amaçlı ayırıcının (boyutu nedeniyle küçük-nesne hızlı yolunu
    /// atlayıp doğrudan işletim sistemine gitmesi YÜZÜNDEN) baskın bir
    /// darboğaz oluşturuyordu — bkz. `Scheduler`in modül üstü notu.
    pub fn createWithStack(allocator: std.mem.Allocator, entry: FiberFn, arg: *anyopaque, stack: []align(STACK_ALIGN) u8) !*Fiber {
        const self = try allocator.create(Fiber);
        self.* = .{
            .stack = stack,
            .entry = entry,
            .arg = arg,
            .allocator = allocator,
        };
        if (comptime builtin.sanitize_thread) self.tsan_fiber = tsan.__tsan_create_fiber(0);
        if (comptime stack_guard.enabled_target) {
            if (stack.len == stack_guard.GROW_LEN) self.sg_region = stack_guard.Region.fromStack(@intFromPtr(stack.ptr), stack.len);
        }
        // İlk yığın işaretçisi: yığının TEPESİ (aşağı doğru büyür), 16
        // baytlık hizalamaya (AAPCS64/SysV ABI'nin gerektirdiği) yuvarlanmış.
        const stack_top = @intFromPtr(self.stack.ptr) + self.stack.len;
        const stack_top_aligned = stack_top & ~@as(usize, STACK_ALIGN - 1);
        switch (builtin.cpu.arch) {
            .aarch64 => {
                self.ctx.sp = stack_top_aligned;
                self.ctx.lr = @intFromPtr(&trampoline);
                // `self` işaretçisini x19'a (çağrı-korumalı, bu yüzden ilk
                // `nox_swap_context` onu OLDUĞU GİBİ `trampoline`a taşır)
                // "kaçak" olarak yerleştiriyoruz — bkz. `trampoline`ın x19'u
                // okuması.
                self.ctx.x19 = @intFromPtr(self);
            },
            .x86_64 => {
                if (builtin.os.tag == .windows) {
                    // Faz LL.3 (bkz. nox-teknik-spesifikasyon.md §3.71):
                    // Win64 ABI'nin `swap_x86_64.S`nin Windows dalının
                    // BEKLEDİĞİ SAHTE çerçeve — 160 bayt xmm6-15 (SIFIRLANMIŞ,
                    // İLK açılışta ANLAMLI bir önceki değer YOK) + 8 GPR (r15,
                    // r14, r13, r12, rsi, rdi, rbx, rbp — BU SIRAYLA) + dönüş
                    // adresi (232 bayt). `self`i rbx'e ("kaçak" olarak — SysV
                    // dalıyla AYNI hile, `trampoline` platform-bağımsız OLARAK
                    // rbx okur) yerleştiriyoruz.
                    //
                    // **`- 240`, `- 232` DEĞİL (GERÇEK bir hata, GERÇEK Windows
                    // CI'de segfault OLARAK yakalandı):** SysV dalının KENDİ
                    // `frame_base = stack_top_aligned - 64`sı (56 baytlık
                    // çerçeve İçin bile) KASITLI 8 bayt FAZLA ayırır — `ret`
                    // SONRASI `trampoline`ın gördüğü `rsp`nin `stack_top_
                    // aligned - 8` (8-mod-16, NORMAL bir `call`/`ret` SONRASI
                    // BEKLENEN hizalama) OLMASI İçin. `- 232` kullanılsaydı
                    // `ret` SONRASI rsp TAM `stack_top_aligned` (16-hizalı,
                    // YANLIŞ) olurdu — `- 240` (232 + AYNI 8 baytlık boşluk)
                    // `ret` SONRASI rsp'yi `stack_top_aligned - 8`e getirir.
                    const frame_base = stack_top_aligned - 240;
                    const xmm_area: *[160]u8 = @ptrFromInt(frame_base);
                    @memset(xmm_area, 0);
                    const gpr: *[8]usize = @ptrFromInt(frame_base + 160);
                    gpr[0] = 0; // r15 (kullanılmıyor)
                    gpr[1] = 0; // r14 (kullanılmıyor)
                    gpr[2] = 0; // r13 (kullanılmıyor)
                    gpr[3] = 0; // r12 (kullanılmıyor)
                    gpr[4] = 0; // rsi (kullanılmıyor)
                    gpr[5] = 0; // rdi (kullanılmıyor)
                    gpr[6] = @intFromPtr(self); // rbx — "kaçak" self işaretçisi
                    gpr[7] = 0; // rbp (kullanılmıyor)
                    const ret_slot: *usize = @ptrFromInt(frame_base + 224);
                    ret_slot.* = @intFromPtr(&trampoline);
                    self.ctx.sp = frame_base;
                } else {
                    // Faz R.2: `swap_x86_64.S`nin SysV dalının `pop` dizisinin
                    // (r15, r14, r13, r12, rbx, rbp — BU SIRAYLA) ve ARDINDAN
                    // `ret`in BEKLEDİĞİ SAHTE çerçeveyi fiber'ın KENDİ yığınına
                    // ELLE yazıyoruz (bkz. o dosyanın belge notu, "sahte ilk
                    // çerçeve hizalaması"). `self`i rbx'e ("kaçak" olarak —
                    // çağrı-korumalı, `trampoline` OKUYACAK) yerleştiriyoruz.
                    const frame_base = stack_top_aligned - 64;
                    const frame: *[7]usize = @ptrFromInt(frame_base);
                    frame[0] = 0; // r15 (kullanılmıyor)
                    frame[1] = 0; // r14 (kullanılmıyor)
                    frame[2] = 0; // r13 (kullanılmıyor)
                    frame[3] = 0; // r12 (kullanılmıyor)
                    frame[4] = @intFromPtr(self); // rbx — "kaçak" self işaretçisi
                    frame[5] = 0; // rbp (kullanılmıyor)
                    frame[6] = @intFromPtr(&trampoline); // dönüş adresi (ret hedefi)
                    self.ctx.sp = frame_base;
                }
            },
            .riscv64 => {
                self.ctx.sp = stack_top_aligned;
                self.ctx.ra = @intFromPtr(&trampoline);
                self.ctx.s1 = @intFromPtr(self);
            },
            .wasm32 => {
                // Asyncify: ilk çalıştırmada sürücü kökü SARMADAN çağırır; gölge yığın bu fiber'ın yığınının tepesinden başlar.
                self.wasm_root.fiber = self;
                self.ctx.sp = stack_top_aligned;
                self.ctx.root = &self.wasm_root.base;
                self.ctx.fresh = true;
            },
            else => comptime unreachable,
        }
        return self;
    }

    pub fn destroy(self: *Fiber) void {
        if (comptime builtin.sanitize_thread) tsan.__tsan_destroy_fiber(self.tsan_fiber);
        if (comptime is_wasm) asyncify.discard(&self.ctx);
        self.task_locals.deinit(self.allocator);
        self.stdin_leftover.deinit(self.allocator);
        freeGuardedStack(self.stack);
        self.allocator.destroy(self);
    }

    /// `destroy` ile AYNI, ama yığını SERBEST BIRAKMAZ — çağırana (bkz.
    /// `Scheduler.releaseStack`) geri döner, böylece bir sonraki `spawn`
    /// tarafından yeniden kullanılabilir. Yalnızca `Fiber` struct'ının
    /// kendisi (küçük, sabit boyutlu) serbest bırakılır.
    ///
    /// `task_locals` fiber BİTERKEN `trampoline`de `task_local_entry.drain` ile boşaltılır; burada yalnızca
    /// haritanın Zig-içi ayırımı bırakılır (bitmeden yok edilen fiber'ın değerleri için bkz. `task_local_entry.zig`).
    pub fn destroyKeepStack(self: *Fiber) []align(STACK_ALIGN) u8 {
        if (comptime builtin.sanitize_thread) tsan.__tsan_destroy_fiber(self.tsan_fiber);
        if (comptime is_wasm) asyncify.discard(&self.ctx);
        self.task_locals.deinit(self.allocator);
        self.stdin_leftover.deinit(self.allocator);
        // v2.3.0: büyümüş yığının fazla sayfaları havuza girmeden geri verilir (büyümemişse sistem çağrısı yok).
        if (comptime stack_guard.enabled_target) {
            if (self.sg_region) |*r| stack_guard.shrinkIfGrown(r);
        }
        const stack = self.stack;
        self.allocator.destroy(self);
        return stack;
    }

    /// `caller_ctx`den bu fiber'a geçer; fiber `yield` edene ya da bitene
    /// kadar (yani `caller_ctx`e geri dönülene kadar) BLOKE eder — ama bu
    /// "bloke etmek" yalnızca ÇAĞIRANIN bakış açısındandır (OS iş parçacığı
    /// hiçbir zaman gerçekten uyumaz, yalnızca hangi mantıksal akışın
    /// çalıştığı değişir).
    pub fn resume_(self: *Fiber, caller_ctx: *Context) void {
        self.return_ctx = caller_ctx;
        if (comptime builtin.sanitize_thread) {
            self.tsan_ret = tsan.__tsan_get_current_fiber();
            tsan.__tsan_switch_to_fiber(self.tsan_fiber, 0);
        }
        if (comptime stack_guard.enabled_target) {
            if (self.sg_region) |*r| self.sg_saved = stack_guard.enterFiber(r);
        }
        nox_swap_context(caller_ctx, &self.ctx);
    }

    /// Fiber'ın KENDİSİ tarafından çağrılır: kontrolü `resume_` eden tarafa
    /// geri verir. `resume_` tekrar çağrılırsa, bu fonksiyon SANKİ normal
    /// bir fonksiyon çağrısından dönmüş gibi devam eder.
    pub fn yield(self: *Fiber) void {
        if (comptime builtin.sanitize_thread) tsan.__tsan_switch_to_fiber(self.tsan_ret, 0);
        if (comptime stack_guard.enabled_target) {
            if (self.sg_region) |*r| stack_guard.leaveFiber(r, self.sg_saved);
        }
        nox_swap_context(&self.ctx, self.return_ctx.?);
    }

    /// v2.2.63: iptal-uyandırılabilir bir bekleyişin KAYDI. Bekleyen kuyruk kilidi ALTINDA (bekleyiş kuyruğa eklendikten sonra, kilit bırakılmadan ÖNCE) çağrılır.
    /// `park == null` (Task'a ait olmayan fiber) ise hiçbir şey yapmaz.
    pub fn cancelWaitBegin(self: *Fiber, w: *CancelWait) void {
        const park = self.park orelse return;
        park.reg.store(w, .seq_cst);
    }

    /// Kuyruk kilidi bırakıldıktan sonra, askıya girmeden ÖNCE: iptal bu arada istenmişse (iptal eden `reg`i henüz sahiplenmediyse) bekleyişi kendimiz kaldırıp kendimizi
    /// uyandırırız (iptal bayrağı `Task.cancel()`de kayıt sahiplenilmeden ÖNCE yazıldığından iki taraftan en az biri diğerini görür: kayıp uyandırma yok).
    pub fn cancelWaitRecheck(self: *Fiber, w: *CancelWait) void {
        const park = self.park orelse return;
        const flag = self.cancel_flag orelse return;
        if (!flag.load(.seq_cst)) return;
        if (park.reg.swap(null, .seq_cst) == null) return; // iptal eden sahiplendi: o kaldırıp uyandıracak
        _ = w.unpark(w.ctx, &park.woken);
        w.done.store(true, .release);
    }

    /// Bekleyiş bittikten (uyandıktan) sonra: kaydı geri alır; bir iptal sahiplenmesi sürüyorsa bitmesini bekler (`w` bu çerçevede yaşar).
    pub fn cancelWaitEnd(self: *Fiber, w: *CancelWait) void {
        const park = self.park orelse return;
        if (park.reg.swap(null, .seq_cst) != null) return;
        while (!w.done.load(.acquire)) std.atomic.spinLoopHint();
    }
};

/// wasm32: sürücünün (`asyncify.nox_asyncify_run_main`) bir fiber için çağırdığı kök. Sarma sırasında aynı kök yeniden çağrılır; çağrı zinciri Asyncify ile kurulur.
const WasmRoot = if (is_wasm) struct {
    base: asyncify.Root,
    fiber: ?*Fiber = null,

    fn runFiber(base: *asyncify.Root) void {
        const self: *WasmRoot = @fieldParentPtr("base", base);
        wasmTrampoline(self.fiber.?);
    }
} else struct {};

/// `trampoline`in wasm karşılığı: entry'yi çalıştırır, bitince çağırana (zamanlayıcıya) bir daha dönmemek üzere geçer.
noinline fn wasmTrampoline(self: *Fiber) void {
    callEntryPadded(self);
    self.finished = true;
    self.yield();
    unreachable;
}

/// Bir fiber İLK KEZ resume edildiğinde atlanan nokta. aarch64'te x19,
/// x86-64'te rbx `Fiber.create`/`createWithStack` tarafından yerleştirilen
/// `self` işaretçisini taşır (bkz. yukarısı — callee-saved bir yazmaç,
/// "kaçak" taşıma İÇİN seçildi). riscv64'te bu yazmaç s1'dir (x9).
fn trampoline() callconv(.c) noreturn {
    const self_addr = switch (builtin.cpu.arch) {
        .aarch64 => asm volatile (""
            : [ret] "={x19}" (-> usize),
        ),
        .x86_64 => asm volatile (""
            : [ret] "={rbx}" (-> usize),
        ),
        .riscv64 => asm volatile (""
            : [ret] "={x9}" (-> usize),
        ),
        else => comptime unreachable,
    };
    const self: *Fiber = @ptrFromInt(self_addr);
    callEntryPadded(self);
    self.finished = true;
    // Kalıcı olarak çağırana dön — bu fiber bir daha ASLA resume edilmez
    // (bkz. zamanlayıcının `finished` denetimi).
    self.yield();
    unreachable;
}

/// `trampoline`in kendisi fiber yığınının SAHTE önyükleme çerçevesinin
/// HEMEN üzerindedir (bkz. modül üstü not, "sahte önyükleme çerçevesi...
/// GERÇEK bir çağrı zincirini TEMSİL ETMEZ"). `std.heap.DebugAllocator`in
/// (varsayılan `stack_trace_frames = 6`) yığın-izi yakalaması, `self.entry`
/// (KULLANICI kodu) İÇİNDEN (ya da entry'nin doğrudan çağırdığı SIĞ bir
/// fonksiyondan) yapılan bir `alloc`/`free`de bu sahte çerçevenin ÖTESİNE
/// geçmeye çalışırsa GEÇERSİZ BELLEĞE düşer (`SIGSEGV`) — bu, `runtime/
/// stdlib_shims/http_client.zig`/`http_server.zig`de GERÇEKTEN yaşanan,
/// nox-teknik-spesifikasyon.md §3.31'in "İKİNCİ, DAHA DERİN keşif"inde
/// belgelenen bir hata. Bu KATMANLI (kasıtlı `never_inline`) sarmalayıcı
/// zinciri, `self.entry`in `trampoline`den HER ZAMAN birkaç GERÇEK çerçeve
/// UZAKTA başlamasını (yığın-izi yakalayıcının ihtiyaç duyduğu GERÇEK
/// derinliği bulabilmesi İÇİN) GARANTİ eder — TÜM fiber tabanlı kod (Task
/// sarmalı, bare fiber, ileride yazılacak HERHANGİ bir async_rt kullanıcısı)
/// İÇİN merkezi, tek seferlik bir çözüm (her çağrı sitesine AYRI AYRI
/// "derinlik dolgusu" eklemek YERİNE).
fn callEntryPadded(self: *Fiber) void {
    @call(.never_inline, callEntryPad7, .{self});
}
fn callEntryPad7(self: *Fiber) void {
    @call(.never_inline, callEntryPad6, .{self});
}
fn callEntryPad6(self: *Fiber) void {
    @call(.never_inline, callEntryPad5, .{self});
}
fn callEntryPad5(self: *Fiber) void {
    @call(.never_inline, callEntryPad4, .{self});
}
fn callEntryPad4(self: *Fiber) void {
    @call(.never_inline, callEntryPad3, .{self});
}
fn callEntryPad3(self: *Fiber) void {
    @call(.never_inline, callEntryPad2, .{self});
}
fn callEntryPad2(self: *Fiber) void {
    @call(.never_inline, callEntryPad1, .{self});
}
fn callEntryPad1(self: *Fiber) void {
    self.entry(self.arg);
    // Pulse NOX-TASKLOCAL-001: `clear()` edilmemiş TaskLocal değerleri fiber BİTERKEN (normal dönüş, istisna ve iptal
    // yollarının hepsi `entry`den buraya döner) girdilerin kendi bırakma işleviyle serbest bırakılır. BURADA, `trampoline`in
    // sahte önyükleme çerçevesinde DEĞİL: `DebugAllocator`ın yığın-izi yakalaması `free` içinde sahte çerçeveyi yürürse çöker
    // (bkz. yukarıdaki dolgu zinciri notu) — bu yüzden bırakma, `entry` ile aynı gerçek çerçeve derinliğinde çalışır.
    task_local_entry.drain(&self.task_locals, self.allocator);
}

test "iki fiber arasında birden çok kez geçiş, x19 kaçağı doğru çalışır" {
    // Not: fiber yığınındaki ilk (bootstrap) çerçevenin fp/lr'si gerçek bir
    // çağrı zincirini TEMSİL ETMEZ (bkz. `Fiber.create`) — `std.testing.
    // allocator` (DebugAllocator) her `alloc`de sızıntı-izleme için çerçeve
    // işaretçisi zincirini yürüyerek yığın izi ÇIKARIR; bu, fiber'ın sahte
    // önyükleme çerçevesinin ÖTESİNE geçmeye çalışıp geçersiz belleğe
    // düşer (segfault). Bu yalnızca bu izleme özelliğinin bir yan etkisi —
    // bağlam değişiminin kendisiyle İLGİSİZ — bu yüzden fiber GÖVDESİ
    // içindeki günlüğe izlemesiz bir ayırıcı (`page_allocator`) kullanılır.
    const Harness = struct {
        var log: std.ArrayListUnmanaged(u8) = .empty;
        var main_ctx: Context = .{};

        fn entry(arg: *anyopaque) void {
            const fiber: *Fiber = @ptrCast(@alignCast(arg));
            log.append(std.heap.page_allocator, 'A') catch unreachable;
            fiber.yield();
            log.append(std.heap.page_allocator, 'B') catch unreachable;
            fiber.yield();
            log.append(std.heap.page_allocator, 'C') catch unreachable;
        }
    };
    defer Harness.log.deinit(std.heap.page_allocator);

    const fiber = try Fiber.create(std.testing.allocator, Harness.entry, undefined);
    fiber.arg = fiber; // entry kendi Fiber'ını arg olarak alır (basit bir kendine-referans)
    defer fiber.destroy();

    try std.testing.expect(!fiber.finished);
    fiber.resume_(&Harness.main_ctx);
    try std.testing.expect(!fiber.finished);
    fiber.resume_(&Harness.main_ctx);
    try std.testing.expect(!fiber.finished);
    fiber.resume_(&Harness.main_ctx);
    try std.testing.expect(fiber.finished);

    try std.testing.expectEqualStrings("ABC", Harness.log.items);
}

test "birden çok bağımsız fiber, ara katmanlı (interleaved) resume" {
    const Harness = struct {
        var log: std.ArrayListUnmanaged(u8) = .empty;
        var main_ctx: Context = .{};

        fn makeEntry(comptime tag: u8) FiberFn {
            return struct {
                fn f(arg: *anyopaque) void {
                    const fiber: *Fiber = @ptrCast(@alignCast(arg));
                    log.append(std.heap.page_allocator, tag) catch unreachable;
                    fiber.yield();
                    log.append(std.heap.page_allocator, tag + 1) catch unreachable;
                }
            }.f;
        }
    };
    defer Harness.log.deinit(std.heap.page_allocator);

    const f1 = try Fiber.create(std.testing.allocator, Harness.makeEntry('1'), undefined);
    f1.arg = f1;
    defer f1.destroy();
    const f2 = try Fiber.create(std.testing.allocator, Harness.makeEntry('7'), undefined);
    f2.arg = f2;
    defer f2.destroy();

    f1.resume_(&Harness.main_ctx); // basar '1', yield
    f2.resume_(&Harness.main_ctx); // basar '7', yield
    f1.resume_(&Harness.main_ctx); // basar '2', biter
    f2.resume_(&Harness.main_ctx); // basar '8', biter

    try std.testing.expectEqualStrings("1728", Harness.log.items);
    try std.testing.expect(f1.finished);
    try std.testing.expect(f2.finished);
}

test "Faz MN.8, Bulgu C: yığın taşması guard page İLE BELİRLİ bir çökmeye dönüşür (sessizce bozulma DEĞİL)" {
    // BU test KENDİ süreci İçİNDE bir yığın taşması ÜRETEMEZ (test binary'sinin
    // TAMAMINI çökertirdi) — bunun yerine `guard_overflow_repro.zig`yi AYRI
    // bir süreç OLARAK derleyip ÇALIŞTIRIR VE o sürecin TEMİZ (çıkış kodu 0)
    // BİTMEDİĞİNİ (guard page'e GERÇEKTEN ÇARPTIĞINI) doğrular.
    if (builtin.os.tag == .windows) return error.SkipZigTest; // TODO: Windows repro ayrı ele alınacak
    const allocator = std.testing.allocator;
    const io = std.testing.io;

    const swap_o_path = switch (builtin.cpu.arch) {
        .aarch64 => "runtime/async_rt/swap_aarch64.o",
        .x86_64 => "runtime/async_rt/swap_x86_64.o",
        else => return error.SkipZigTest,
    };
    // v1.35.0 (bkz. plan dosyası "Bilinen iki test flake'ini kalıcı olarak
    // düzeltme"): BU test (`fiber.zig`nin KENDİSİ transitively import
    // edildiğinden) `scheduler_test`/`channel_test`/`io_test`/`noxrt_test`de
    // de AYRI AYRI çalışır — `zig build test` bu ikilileri PARALEL
    // çalıştırdığından, SABİT bir `/tmp` yolu (`"/tmp/nox_guard_overflow_
    // repro_bin"`) BİRDEN FAZLA sürecin AYNI ANDA AYNI dosyaya `zig build-exe`
    // ÇIKTISI yazıp AYNI dosyayı ÇALIŞTIRMAYA çalışmasına (GERÇEK bir TOCTOU
    // yarışı — `processSpawnPosix`nin ARALIKLI başarısızlıklarının KÖK
    // NEDENİ, GERÇEKTEN GÖZLEMLENDİ) yol AÇIYORDU. `tests/cli/install_test.
    // zig`/`tests/compat/http_serve_golden_test.zig`nin ZATEN kurulu
    // `std.testing.tmpDir` konvansiyonuna GEÇİLDİ — HER çalıştırma KENDİ
    // İZOLE dizinini alır, çakışma YAPISAL olarak İMKANSIZ hale gelir.
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var path_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const dir_len = try tmp.dir.realPath(io, &path_buf);
    const dir_path = path_buf[0..dir_len];
    const bin_path = try std.fmt.allocPrint(allocator, "{s}/nox_guard_overflow_repro_bin", .{dir_path});
    defer allocator.free(bin_path);
    const femit_arg = try std.fmt.allocPrint(allocator, "-femit-bin={s}", .{bin_path});
    defer allocator.free(femit_arg);

    {
        // Faz F.0.3: `fiber.zig` ARTIK `@import("diag_sink")` (named-module,
        // bkz. onun belge notu) KULLANDIĞINDAN, BU ad-hoc `zig build-exe`
        // çağrısına da (`build.zig`nin `fiber_test_mod`uyla AYNI gerekçe)
        // `--dep diag_sink`/`-Mdiag_sink=...` eklenmesi GEREKİR — AKSİ
        // HALDE "diag_sink" isimli bir modül BULUNAMAZ hatası verirdi.
        const build_result = try std.process.run(allocator, io, .{
            .argv = &.{ "zig", "build-exe", "--dep", "diag_sink", "-Mmain=runtime/async_rt/guard_overflow_repro.zig", "-Mdiag_sink=runtime/errors/diag_sink.zig", swap_o_path, "-lc", femit_arg },
        });
        defer allocator.free(build_result.stdout);
        defer allocator.free(build_result.stderr);
        if (build_result.term != .exited or build_result.term.exited != 0) {
            std.debug.print("guard_overflow_repro derlenemedi: {s}\n", .{build_result.stderr});
            return error.ReproBuildFailed;
        }
    }

    const run_result = try std.process.run(allocator, io, .{ .argv = &.{bin_path} });
    defer allocator.free(run_result.stdout);
    defer allocator.free(run_result.stderr);
    // Temiz (0) çıkış BEKLENMEZ — guard page GERÇEKTEN ÇARPILDIYSA süreç
    // anormal SONLANIR (sinyal/panik-abort). `.exited` DAHİ olsa sıfır
    // DEĞİLSE (panik-çıkışı) KABUL edilir.
    switch (run_result.term) {
        .exited => |code| try std.testing.expect(code != 0),
        .signal, .stopped, .unknown => {},
    }
}

test "Faz F.0.4: kayıtlı bir sahte stack provider, allocGuardedStack/freeGuardedStack'in GERÇEK hedefi olur" {
    // `std.testing.allocator.alignedAlloc`/`.free` üzerine İNCE bir
    // sarmalayıcı — GERÇEK bir guard-page OLMADAN AMA GERÇEKTEN kullanılabilir
    // bir yığın döner, HER `alloc`/`free` çağrısında BİR sayaç ARTIRAN
    // threadlocal `usize` değişkenleriyle.
    const FakeProvider = struct {
        var alloc_count: usize = 0;
        var free_count: usize = 0;

        fn alloc(ctx: ?*anyopaque) ?[]align(STACK_ALIGN) u8 {
            _ = ctx;
            alloc_count += 1;
            const mem = std.testing.allocator.alignedAlloc(u8, .fromByteUnits(STACK_ALIGN), STACK_SIZE) catch return null;
            return mem;
        }

        fn free(ctx: ?*anyopaque, stack: []align(STACK_ALIGN) u8) void {
            _ = ctx;
            free_count += 1;
            std.testing.allocator.free(stack);
        }
    };
    const vtable: StackProviderVTable = .{ .alloc = FakeProvider.alloc, .free = FakeProvider.free };
    const provider: StackProvider = .{ .ctx = null, .vtable = &vtable };

    FakeProvider.alloc_count = 0;
    FakeProvider.free_count = 0;
    nox_register_stack_provider(&provider);
    defer nox_register_stack_provider(null);

    const Harness = struct {
        var side_effect: usize = 0;
        var main_ctx: Context = .{};

        fn entry(arg: *anyopaque) void {
            const fiber: *Fiber = @ptrCast(@alignCast(arg));
            side_effect = 42;
            fiber.yield();
        }
    };
    Harness.side_effect = 0;

    const fiber = try Fiber.create(std.testing.allocator, Harness.entry, undefined);
    fiber.arg = fiber;
    fiber.resume_(&Harness.main_ctx);
    try std.testing.expect(!fiber.finished);
    try std.testing.expectEqual(@as(usize, 42), Harness.side_effect);
    fiber.resume_(&Harness.main_ctx);
    try std.testing.expect(fiber.finished);
    fiber.destroy();

    try std.testing.expectEqual(@as(usize, 1), FakeProvider.alloc_count);
    try std.testing.expectEqual(@as(usize, 1), FakeProvider.free_count);
}

test "Faz F.0.4 — kırmızı-takım: kayıt YAPILMAZSA sahte sağlayıcı HİÇ ÇAĞRILMAZ (VARSAYILAN mmap yolu kullanılır)" {
    const FakeProvider = struct {
        var alloc_count: usize = 0;
        var free_count: usize = 0;

        fn alloc(ctx: ?*anyopaque) ?[]align(STACK_ALIGN) u8 {
            _ = ctx;
            alloc_count += 1;
            const mem = std.testing.allocator.alignedAlloc(u8, .fromByteUnits(STACK_ALIGN), STACK_SIZE) catch return null;
            return mem;
        }

        fn free(ctx: ?*anyopaque, stack: []align(STACK_ALIGN) u8) void {
            _ = ctx;
            free_count += 1;
            std.testing.allocator.free(stack);
        }
    };
    FakeProvider.alloc_count = 0;
    FakeProvider.free_count = 0;
    // BİLİNÇLİ olarak `nox_register_stack_provider` HİÇ ÇAĞRILMAZ — bu,
    // `g_stack_provider`in VARSAYILAN `null` durumunda (VE (VARSA) BAŞKA
    // bir testin `defer` İLE geri aldığı durumda) `allocGuardedStack`/
    // `freeGuardedStack`in HÂLÂ MEVCUT mmap+mprotect yoluna DÜŞTÜĞÜNÜN
    // kanıtıdır (kaydın GERÇEKTEN load-bearing olduğunu, SESSİZCE no-op
    // OLMADIĞINI kanıtlayan üstteki testle BİRLİKTE).
    const stack = try allocGuardedStack();
    freeGuardedStack(stack);
    try std.testing.expectEqual(@as(usize, 0), FakeProvider.alloc_count);
    try std.testing.expectEqual(@as(usize, 0), FakeProvider.free_count);
}
