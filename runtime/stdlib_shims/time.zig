//! `nox.time` Zig kabuğu — stdlib fazı §K (bkz. nox-teknik-spesifikasyon.md).
//!
//! İkisi de ARC/`rt` GEREKTİRMEZ (salt `int` alıp/döndürür) — `with_rt`
//! İŞARETİ TAŞIMAZLAR, `nox.math`nin `sqrt`/`pow` gibi ARC-dışı extern
//! def'leriyle AYNI kategori.
//!
//! **Bilinçli v1 sınırlaması (bkz. `stdlib/nox/time.nox`nin belge notu):**
//! `sleep_ms` bir fiber İÇİNDEYKEN bile GERÇEKTEN BLOKE OLUR — D.0'ın kqueue
//! reaktörü YALNIZCA soket G/Ç'si İÇİN, bir ZAMANLAYICI olayı İÇİN DEĞİL.
//!
//! **İSİM ÇAKIŞMASI notu (Alt-Faz J'nin dersi):** `now_ms`/`sleep_ms` adlı
//! KISA Nox sarmalayıcıları `nox_time_now_ms`/`nox_time_sleep_ms`e mangle
//! OLDUĞUNDAN, extern def'lerin KENDİSİ `_raw` SONEKİYLE (`nox_time_now_ms_raw`/
//! `nox_time_sleep_ms_raw`) tanımlanır — `nox.os`nin AYNI çakışmayı çözdüğü
//! deseni.

const std = @import("std");
const wasm_host = @import("../wasm_host.zig");
const builtin = @import("builtin");

/// v4 Faz B devamı (bkz. nox-teknik-spesifikasyon.md §3.2xx): `nox.time`
/// ARTIK `lib_freestanding.zig`e de KABLOLANIYOR (SAF takvim aritmetiği
/// — `to_epoch_ms_raw`/`year_raw`/`month_raw`/vb. — freestanding'de de
/// KULLANILABİLİR OLSUN diye), AMA `now_ms_raw`/`monotonic_ms_raw`/
/// `sleep_ms_raw`nin KENDİSİ `std.c.clock_gettime`/`nanosleep`e bağlıdır
/// (libc, freestanding'de YOK). `str.zig`/`arc.zig`nin AYNI `is_
/// freestanding` deseni — bu üç fonksiyonun gövdesi `std.c.*`ye HİÇ
/// ERİŞMEDEN SIFIR döner (`diag_sink.zig`nin `defaultStderrSink`iyle AYNI
/// gerekçe: Zig yalnızca ALINAN `if` dalını analiz eder, bu YÜZDEN
/// `std.c.clock_gettime`nin freestanding'de DERLENEMEZ OLMASI sorun
/// DEĞİLDİR). BU ASLA GERÇEKTEN ÇAĞRILMAZ — Nox tarafı `nox.time.now_ms`/
/// `sleep_ms`/`instant_now`yu `@capability.requires("clock")` İLE
/// sembol-seviyesinde işaretler (`stdlib/nox/time.nox`nin belge notu),
/// freestanding profili BUNU asla GRANT ETMEZ — SADECE Nox'un "HER
/// üst-düzey fonksiyon KOŞULSUZ derlenir" kuralı YÜZÜNDEN, linker'ın BU
/// sembolleri ÇÖZEBİLMESİ GEREKİR (çağrılmasalar bile).
const is_freestanding = builtin.os.tag == .freestanding or builtin.os.tag == .other;
/// v2.9.0 (E4.4, Studio NOX-003): `wasm32-freestanding --asyncify` (iş parçacıksız) — `sleep_ms` host zamanlayıcısıyla (`CAP_TIMER`, istek türü 16) programı host'a askıya alır.
/// Tarayıcının ana iş parçacığı bloklayamadığından (`Atomics.wait` yok) eski `nox_host.sleep_ms` uykusu orada hiç beklemiyordu; artık JS olay döngüsü uyku boyunca çalışır,
/// fiber içindeyse yalnız çağıran fiber bekler. Host bu biti vermezse (eski host) eski bloklayan uykuya düşülür.
const wasm_time_opts = if (builtin.cpu.arch.isWasm()) @import("wasm_options") else struct {
    pub const asyncify = false;
    pub const threads = false;
};
const wasm_host_timer = builtin.cpu.arch.isWasm() and builtin.os.tag == .freestanding and wasm_time_opts.asyncify and !wasm_time_opts.threads;
const timer_fetch = if (wasm_host_timer) @import("http_fetch.zig") else struct {};

fn hostTimerSleep(ms: i64) bool {
    if (comptime !wasm_host_timer) return false;
    if (!timer_fetch.timerAvailable()) return false;
    const req = timer_fetch.submit(.{ .kind = .sleep, .timeout_ms = if (ms < 1) 1 else ms }, false) orelse return false;
    const resp = timer_fetch.waitFor(req) orelse return true;
    timer_fetch.responseFree(resp);
    return true;
}

/// Ember NL-002: fiber içindeki `sleep_ms` zamanlayıcı iş parçacığını BLOKE ETMEZ — yalnız çağıran fiber askıya alınır, diğer fiber'lar
/// ilerler (`fiber_net.sleepCooperative`, hiç yazılmayan bir boru + reaktör zaman aşımı). Fiber dışında (ya da freestanding/wasm/Windows'ta)
/// eski iş parçacığı uykusu kalır. `fiber_net` ağ yığınını çeker; freestanding ve wasm derlemeleri ona bağlanmaz.
const fiber_net = if (is_freestanding or builtin.cpu.arch.isWasm()) struct {
    fn sleepCooperative(_: u32) bool {
        return false;
    }
} else @import("fiber_net.zig");

/// Faz LL.4 (bkz. nox-teknik-spesifikasyon.md §3.71): bu Zig sürümünde
/// `std.c.clockid_t` Windows İçin `void`dir (`.windows` dalı HİÇ
/// case'lenmemiş, `else => void`) — `clock_gettime`/`nanosleep` BU YÜZDEN
/// (imzaları BU tipe bağlı olduğundan) Windows'ta KULLANILAMAZ. Yerine:
/// duvar-saati İçin `GetSystemTimePreciseAsFileTime` (`fs.zig`nin AYNI
/// FILETIME→Unix çevirisini kullanır), monotonik saat İçin
/// `QueryPerformanceCounter`/`Frequency` (`io_reactor.zig`nin
/// `WindowsReactor.monotonicMs`iYLE AYNI desen), uyku İçin `Sleep` (Win32
/// kernel32, milisaniye çözünürlüklü — `nanosleep`in nanosaniye
/// çözünürlüğünden daha KABA, ama `nox.time.sleep_ms`in KENDİ arayüzü
/// zaten milisaniye TABANLI olduğundan KAYIP YOK).
const WinTime = if (builtin.os.tag == .windows) struct {
    extern "kernel32" fn GetSystemTimePreciseAsFileTime(t: *std.os.windows.FILETIME) callconv(.c) void;
    extern "kernel32" fn QueryPerformanceCounter(count: *i64) callconv(.c) i32;
    extern "kernel32" fn QueryPerformanceFrequency(freq: *i64) callconv(.c) i32;
    extern "kernel32" fn Sleep(ms: u32) callconv(.c) void;

    fn nowMs() i64 {
        var ft: std.os.windows.FILETIME = undefined;
        GetSystemTimePreciseAsFileTime(&ft);
        const ticks: u64 = (@as(u64, ft.dwHighDateTime) << 32) | ft.dwLowDateTime;
        const unix_100ns: i64 = @as(i64, @intCast(ticks)) - 116444736000000000;
        return @divFloor(unix_100ns, 10_000);
    }

    fn nowNs() i64 {
        var ft: std.os.windows.FILETIME = undefined;
        GetSystemTimePreciseAsFileTime(&ft);
        const ticks: u64 = (@as(u64, ft.dwHighDateTime) << 32) | ft.dwLowDateTime;
        const unix_100ns: i64 = @as(i64, @intCast(ticks)) - 116444736000000000;
        return unix_100ns * 100;
    }

    fn monotonicNs() i64 {
        if (freq == 0) _ = QueryPerformanceFrequency(&freq);
        var counter: i64 = 0;
        _ = QueryPerformanceCounter(&counter);
        // `counter * 1e9` taşabileceğinden tam saniye ve kalan ayrı çevrilir.
        const secs = @divTrunc(counter, freq);
        const rem = @mod(counter, freq);
        return secs * 1_000_000_000 + @divTrunc(rem * 1_000_000_000, freq);
    }

    var freq: i64 = 0;
    fn monotonicMs() i64 {
        if (freq == 0) _ = QueryPerformanceFrequency(&freq);
        var counter: i64 = 0;
        _ = QueryPerformanceCounter(&counter);
        return @divTrunc(counter * 1000, freq);
    }
} else struct {};

export fn nox_time_now_ms_raw() callconv(.c) i64 {
    if (comptime wasm_host.is_freestanding_wasm) return wasm_host.clock_ms(0);
    if (comptime is_freestanding) return 0;
    if (builtin.os.tag == .windows) return WinTime.nowMs();
    var ts: std.c.timespec = undefined;
    _ = std.c.clock_gettime(.REALTIME, &ts);
    return @as(i64, ts.sec) * std.time.ms_per_s + @divTrunc(@as(i64, ts.nsec), std.time.ns_per_ms);
}

/// Pulse CLOCK-001: nanosaniye çözünürlüklü duvar saati (Unix epoch'tan ns; i64 2262'ye kadar yeter). wasm'da host yalnızca milisaniye verir (ms * 10^6).
export fn nox_time_now_ns_raw() callconv(.c) i64 {
    if (comptime wasm_host.is_freestanding_wasm) return wasm_host.clock_ms(0) * 1_000_000;
    if (comptime is_freestanding) return 0;
    if (builtin.os.tag == .windows) return WinTime.nowNs();
    var ts: std.c.timespec = undefined;
    _ = std.c.clock_gettime(.REALTIME, &ts);
    return @as(i64, ts.sec) * 1_000_000_000 + @as(i64, ts.nsec);
}

/// Nanosaniye çözünürlüklü MONOTON saat (yalnızca farklar anlamlıdır). wasm'da milisaniye çözünürlüklüdür.
export fn nox_time_monotonic_ns_raw() callconv(.c) i64 {
    if (comptime wasm_host.is_freestanding_wasm) return wasm_host.clock_ms(1) * 1_000_000;
    if (comptime is_freestanding) return 0;
    if (builtin.os.tag == .windows) return WinTime.monotonicNs();
    var ts: std.c.timespec = undefined;
    _ = std.c.clock_gettime(.MONOTONIC, &ts);
    return @as(i64, ts.sec) * 1_000_000_000 + @as(i64, ts.nsec);
}

/// Faz III.7 (bkz. nox-teknik-spesifikasyon.md §3.69) — `nox_time_now_ms_
/// raw`in AYNI deseni, YALNIZCA `.REALTIME` YERİNE `.MONOTONIC` (sistem
/// saati GERİYE/İLERİYE ayarlansa BİLE ASLA geri sıçramaz — `Instant.
/// elapsed_ms`in DOĞRULUĞU İÇİN ZORUNLU, `now_ms`nin duvar-saati AKSİNE).
export fn nox_time_monotonic_ms_raw() callconv(.c) i64 {
    if (comptime wasm_host.is_freestanding_wasm) return wasm_host.clock_ms(1);
    if (comptime is_freestanding) return 0;
    if (builtin.os.tag == .windows) return WinTime.monotonicMs();
    var ts: std.c.timespec = undefined;
    _ = std.c.clock_gettime(.MONOTONIC, &ts);
    return @as(i64, ts.sec) * std.time.ms_per_s + @divTrunc(@as(i64, ts.nsec), std.time.ns_per_ms);
}

/// Cihaz uykusunu (suspend) DAHİL SAYAN monoton saat (`nox.time.boot_ms`). Linux/Android'de `CLOCK_BOOTTIME`; Darwin'de `CLOCK_MONOTONIC` zaten `mach_continuous_time`dır
/// (uykuyu sayar). `nox_time_monotonic_ms_raw` ise Linux/Android'de uykuyu SAYMAZ (`CLOCK_MONOTONIC`), Darwin'de sayar: bu işlev platformlar arası tutarlı "uyku dahil" saattir.
export fn nox_time_boot_ms_raw() callconv(.c) i64 {
    if (comptime wasm_host.is_freestanding_wasm) return wasm_host.clock_ms(1);
    if (comptime is_freestanding) return 0;
    if (builtin.os.tag == .windows) return WinTime.monotonicMs();
    var ts: std.c.timespec = undefined;
    const clock: std.c.CLOCK = if (comptime builtin.os.tag == .linux) .BOOTTIME else .MONOTONIC;
    _ = std.c.clock_gettime(clock, &ts);
    return @as(i64, ts.sec) * std.time.ms_per_s + @divTrunc(@as(i64, ts.nsec), std.time.ns_per_ms);
}

export fn nox_time_sleep_ms_raw(ms: i64) callconv(.c) void {
    if (comptime wasm_host.is_freestanding_wasm) {
        if (ms > 0 and !hostTimerSleep(ms)) wasm_host.sleep_ms(ms);
        return;
    }
    if (comptime is_freestanding) return;
    if (ms <= 0) {
        // `sleep_ms(0)`: fiber içinde ≈1 ms kooperatif uyku — diğer görevler ve zamanlayıcılar çalışır (CPU-bound döngülerde `nox.tasks.checkpoint()` ile birlikte). Hazır kuyruktaki bir
        // fiber reaktörü aç bıraktığından (reaktör yalnızca kuyruk boşken yoklanır) saf bir "yield" yetmez. Fiber dışında etkisiz.
        _ = fiber_net.sleepCooperative(1);
        return;
    }
    if (fiber_net.sleepCooperative(@intCast(@min(ms, std.math.maxInt(u32))))) return;
    if (builtin.os.tag == .windows) {
        WinTime.Sleep(@intCast(ms));
        return;
    }
    var ts: std.c.timespec = .{
        .sec = @intCast(@divTrunc(ms, std.time.ms_per_s)),
        .nsec = @intCast(@mod(ms, std.time.ms_per_s) * std.time.ns_per_ms),
    };
    // Bir sinyal (ör. SIGTERM'de graceful shutdown) uykuyu `EINTR` ile yarıda kesebilir: kalan süre tamamlanmadan dönmek `sleep_ms(1500)` çağıran bir handler'ı erken uyandırırdı.
    var rem: std.c.timespec = undefined;
    while (true) {
        const rc = std.c.nanosleep(&ts, &rem);
        if (rc == 0) break;
        if (std.posix.errno(rc) != .INTR) break;
        ts = rem;
    }
}

/// Stdlib fazı V.4 — `nox.time.DateTime`: bir epoch-ms değerini takvim
/// bileşenlerine (yıl/ay/gün/saat/dakika/saniye) AYIRIR. Zig'in KENDİ
/// `std.time.epoch`u (`nox.crypto`nun `std.crypto`yu KULLANMA kararıyla
/// AYNI ilke — sıfırdan takvim ARİTMETİĞİ YAZILMAZ) kullanılır. Her
/// bileşen AYRI bir `extern def`e (Nox'un `extern def`i TEK bir skaler
/// DÖNDÜREBİLDİĞİNDEN, struct/tuple YOK) karşılık gelir — HER çağrı AYNI
/// ayrıştırmayı yeniden YAPAR (v1 için BİLİNÇLİ basitleştirme, altı ayrı
/// alan İÇİN altı ayrı `extern def` çağrısı — bir "tek çağrıda TÜM alanları
/// hesapla" optimizasyonu YOK).
///
/// **v3 sertleştirme yol haritası, madde 10 (bkz. nox-teknik-
/// spesifikasyon.md ilgili bölüm, stdlib/API denetimi):** "yalnızca
/// AYRIŞTIRMA, ters yön YOK" v1 sınırlaması BURADA kapatıldı —
/// `days_from_civil`, Howard Hinnant'ın KAMU malı/savaş-test edilmiş
/// "civil-den-epoch-güne" algoritmasıdır (bkz. http://howardhinnant.
/// github.io/date_algorithms.html, `chrono`nun KENDİ referans uygulaması)
/// — `nox.crypto`/`nox.json`nin "sıfırdan YAZMA, savaş-test edilmiş bir
/// algoritma KULLAN" ilkesiyle AYNI, SADECE bu SEFER Zig'in `std.time.
/// epoch`unda HAZIR OLMADIĞINDAN (bkz. AŞAĞIDAKİ `breakdownSeconds`in
/// AYNI notu) doğrudan bu KAYNAKTAN taşındı, sıfırdan İCAT EDİLMEDİ.
fn daysFromCivil(y_in: i64, m: i64, d: i64) i64 {
    const y: i64 = if (m <= 2) y_in - 1 else y_in;
    const era: i64 = @divFloor(if (y >= 0) y else y - 399, 400);
    const yoe: i64 = y - era * 400; // [0, 399]
    const mp: i64 = if (m > 2) m - 3 else m + 9; // [0, 11]
    const doy: i64 = @divFloor(153 * mp + 2, 5) + d - 1; // [0, 365]
    const doe: i64 = yoe * 365 + @divFloor(yoe, 4) - @divFloor(yoe, 100) + doy; // [0, 146096]
    return era * 146097 + doe - 719468;
}

/// `DateTime`nin altı bileşenini (yıl/ay/gün/saat/dakika/saniye — `nox.
/// time.now()`nin ÜRETTİĞİ AYNI şekil) epoch-ms'e ÇEVİRİR — `daysFromCivil`
/// artı gün-İçİ saat/dakika/saniyenin milisaniyeye çevrilmesi. `breakdown
/// Seconds`nin AYNI "yalnızca 1970 VE SONRASI" sınırlamasıyla TUTARLI
/// (negatif epoch-ms üretilebilir AMA `nox.time`nin GERİ KALANI BUNU
/// zaten DESTEKLEMEZ).
export fn nox_time_to_epoch_ms_raw(year: i64, month: i64, day: i64, hour: i64, minute: i64, second: i64) callconv(.c) i64 {
    const days = daysFromCivil(year, month, day);
    return days * std.time.ms_per_day + hour * std.time.ms_per_hour + minute * std.time.ms_per_min + second * std.time.ms_per_s;
}

/// **Bilinçli v1 sınırlaması (KISMEN kapatıldı — bkz. `nox_time_to_epoch_
/// ms_raw`):** Zig'in KENDİ `std.time.epoch`u ters yönü (bileşenler ->
/// epoch-ms) SAĞLAMADIĞINDAN bu yön ÖNCEDEN v1 kapsamı DIŞINDA
/// bırakılmıştı — `daysFromCivil` (Hinnant'ın algoritması) İLE
/// KAPATILDI. Yalnızca 1970 VE SONRASI (negatif OLMAYAN epoch-ms)
/// desteklenir — `std.time.epoch.EpochSeconds`in KENDİSİ `u64` alır.
fn breakdownSeconds(ms: i64) std.time.epoch.EpochSeconds {
    const secs: u64 = @intCast(@divFloor(ms, std.time.ms_per_s));
    return .{ .secs = secs };
}

/// Hinnant'ın `civil_from_days` algoritması (O(1)); `std.time.epoch.calculateYearDay` 1970'ten yılları tek tek sayar (2024 için ~55 yineleme, `DateTime` kurulumunda 3 kez). `days`: 1970-01-01'den beri gün (>= 0).
const Civil = struct { y: i64, m: i64, d: i64 };
fn civilFromDays(days: i64) Civil {
    const z = days + 719468;
    const era = @divFloor(z, 146097);
    const doe = z - era * 146097; // [0, 146096]
    const yoe = @divFloor(doe - @divFloor(doe, 1460) + @divFloor(doe, 36524) - @divFloor(doe, 146096), 365); // [0, 399]
    const doy = doe - (365 * yoe + @divFloor(yoe, 4) - @divFloor(yoe, 100)); // [0, 365]
    const mp = @divFloor(5 * doy + 2, 153); // [0, 11]
    const m = if (mp < 10) mp + 3 else mp - 9;
    return .{ .y = yoe + era * 400 + @intFromBool(m <= 2), .m = m, .d = doy - @divFloor(153 * mp + 2, 5) + 1 };
}

fn civilOf(ms: i64) Civil {
    return civilFromDays(@intCast(breakdownSeconds(ms).getEpochDay().day));
}

export fn nox_time_year_raw(ms: i64) callconv(.c) i64 {
    return civilOf(ms).y;
}

export fn nox_time_month_raw(ms: i64) callconv(.c) i64 {
    return civilOf(ms).m;
}

export fn nox_time_day_raw(ms: i64) callconv(.c) i64 {
    // 1-TABANLI gün numarası (Python'un `datetime.day`siyle tutarlı).
    return civilOf(ms).d;
}

export fn nox_time_hour_raw(ms: i64) callconv(.c) i64 {
    return breakdownSeconds(ms).getDaySeconds().getHoursIntoDay();
}

export fn nox_time_minute_raw(ms: i64) callconv(.c) i64 {
    return breakdownSeconds(ms).getDaySeconds().getMinutesIntoHour();
}

export fn nox_time_second_raw(ms: i64) callconv(.c) i64 {
    return breakdownSeconds(ms).getDaySeconds().getSecondsIntoMinute();
}

test "nox_time_now_ms_raw pozitif ve makul bir epoch değeri döner" {
    const now = nox_time_now_ms_raw();
    try std.testing.expect(now > 0);
}

test "v3 madde 10: nox_time_to_epoch_ms_raw bilinen sabit epoch degerleriyle esler" {
    // 1970-01-01 00:00:00 UTC == epoch 0 (Unix epoch'un KENDİ tanımı).
    try std.testing.expectEqual(@as(i64, 0), nox_time_to_epoch_ms_raw(1970, 1, 1, 0, 0, 0));
    // 2000-03-01 00:00:00 UTC == 951868800000 (harici olarak DOĞRULANMIŞ
    // bilinen bir sabit — 2000 bir artık yıl OLDUĞUNDAN, Şubat'ı GEÇEN
    // bir tarih artık-yıl HESABINI da EGZERSİZ eder).
    try std.testing.expectEqual(@as(i64, 951868800000), nox_time_to_epoch_ms_raw(2000, 3, 1, 0, 0, 0));
    // 2024-02-29 12:34:56 UTC (artık gün) == 1709210096000.
    try std.testing.expectEqual(@as(i64, 1709210096000), nox_time_to_epoch_ms_raw(2024, 2, 29, 12, 34, 56));
}

test "v3 madde 10: nox_time_to_epoch_ms_raw <-> breakdownSeconds round-trip (rastgele denenmiş, gerçek yıl araligi)" {
    // `now_ms`nin KENDİ ayrıştırdığı bileşenleri (`nox_time_year_raw`/vb.)
    // GERİYE epoch-ms'e çevirip AYNI değeri GERİ VERDİĞİNİ doğrular — bu,
    // `daysFromCivil`in `breakdownSeconds`in KULLANDIĞI `std.time.epoch`
    // İLE TUTARLI (birbirinin TAM TERSİ) olduğunun KANITIDIR.
    const now = nox_time_now_ms_raw();
    const yd = breakdownSeconds(now).getEpochDay().calculateYearDay();
    const md = yd.calculateMonthDay();
    const day_secs = breakdownSeconds(now).getDaySeconds();
    const back = nox_time_to_epoch_ms_raw(
        yd.year,
        md.month.numeric(),
        @as(i64, md.day_index) + 1,
        day_secs.getHoursIntoDay(),
        day_secs.getMinutesIntoHour(),
        day_secs.getSecondsIntoMinute(),
    );
    // Milisaniye-altı kısım `now_ms`te olabilir ama `breakdownSeconds`
    // SANİYE çözünürlüğüne YUVARLADIĞINDAN, en fazla 999 ms'lik bir fark
    // BEKLENİR (KESİN eşitlik DEĞİL).
    try std.testing.expect(@abs(now - back) < 1000);
}

test "nox_time_sleep_ms_raw en az istenen süre kadar bekler" {
    const before = nox_time_now_ms_raw();
    nox_time_sleep_ms_raw(20);
    const after = nox_time_now_ms_raw();
    try std.testing.expect(after - before >= 15);
}

test "Faz III.7: nox_time_monotonic_ms_raw pozitif, monoton artan bir değer döner" {
    const before = nox_time_monotonic_ms_raw();
    try std.testing.expect(before > 0);
    nox_time_sleep_ms_raw(20);
    const after = nox_time_monotonic_ms_raw();
    try std.testing.expect(after - before >= 15);
}

test "2.2 aşama 2: civilFromDays, std.time.epoch ile her gün için aynı (1970-2500) ve daysFromCivil'in tersi" {
    var day: u47 = 0;
    const last: u47 = 530 * 366;
    while (day <= last) : (day += 1) {
        const yd = (std.time.epoch.EpochDay{ .day = @intCast(day) }).calculateYearDay();
        const md = yd.calculateMonthDay();
        const c = civilFromDays(@intCast(day));
        try std.testing.expectEqual(@as(i64, yd.year), c.y);
        try std.testing.expectEqual(@as(i64, md.month.numeric()), c.m);
        try std.testing.expectEqual(@as(i64, md.day_index) + 1, c.d);
        try std.testing.expectEqual(@as(i64, day), daysFromCivil(c.y, c.m, c.d));
    }
}
