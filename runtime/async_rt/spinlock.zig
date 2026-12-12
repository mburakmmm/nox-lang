//! Faz MN.4/5.8: `SpinLock`in TEK doğruluk kaynağı (Faz P1.2'nin AYNI
//! ilkesi) — ÖNCEDEN `runtime/alloc/asap.zig`nin İÇİNDE tanımlıydı, BURAYA
//! taşındı: `scheduler.zig`nin (Faz MN.4/5.5, `Scheduler.ready_lock`)
//! `asap.SpinLock`ı KULLANABİLMESİ İçİn `../alloc/asap.zig`yi İTHAL ETMESİ
//! GEREKİYORDU — AMA `fiber.zig`/`scheduler.zig`/`channel.zig`/`io.zig`
//! BİLİNÇLİ olarak `runtime/alloc/`den (dolayısıyla `runtime/stdlib_shims`den)
//! BAĞIMSIZ kalacak şekilde tasarlanmıştır (bkz. `build.zig`nin `async-rt-
//! test` adımı — Windows CI'ın `windows-frontend` işinin ÇAĞIRDIĞI, `noxrt`in
//! TAMAMINI BEKLEMEDEN SADECE fiber/reaktör/zamanlayıcı katmanını doğrulayan
//! İZOLE hedef) — `scheduler.zig`nin `../alloc/asap.zig` İTHAL ETMESİ bu
//! standalone hedefi (VE `runtime/async_rt/scheduler.zig`yi KENDİ modül
//! KÖKÜ olarak kullanan `scheduler_test`/`channel_test`i) "import of file
//! outside module path" hatasıyla KIRDI (GERÇEKTEN denenip DOĞRULANDI).
//! `SpinLock`ın KENDİSİ zaten `runtime/alloc/`e/`stdlib_shims`e HİÇBİR
//! bağımlılığı OLMAYAN saf bir `std.atomic` sarmalayıcısı OLDUĞUNDAN,
//! `runtime/async_rt/` İÇİNE (scheduler.zig'in KENDİ dizinine, SIFIR
//! yeni sınır-aşımı İLE) taşınması doğru çözümdür — `asap.zig` BUNU
//! `../async_rt/spinlock.zig` ÜZERİNDEN İTHAL EDİP `pub const SpinLock`
//! olarak YENİDEN DIŞA AÇAR (mevcut `asap.SpinLock` kullanım siteleri —
//! `thread_channel.zig`, `RuntimeState`nin `*_lock` alanları — SIFIR
//! değişiklik GÖRÜR).

const std = @import("std");
const builtin = @import("builtin");

/// Faz F.0.7 (bkz. plan dosyası "Kritik düzeltme #3"in çözümü): `std.
/// Thread.yield()` freestanding'de (OS iş parçacığı KAVRAMI YOK) HİÇ
/// çağrılmamalıdır — freestanding'de HER ZAMAN TEK bir çekirdek/akış
/// olduğundan CAS döngüsü PRATİKTE HİÇ spin ETMEZ (İLK denemede BAŞARILI
/// olur), bu YÜZDEN `yield()` çağrısı ATLANDIĞINDA davranış DEĞİŞMEZ.
/// `+atomics` açık wasm (ADR-015) iş parçacıklı olduğundan yerel (freestanding olmayan) yolları kullanır; çıplak donanım/tek iş parçacıklı wasm "freestanding" kalır.
const is_freestanding = (builtin.os.tag == .freestanding or builtin.os.tag == .other) and !(builtin.cpu.arch.isWasm() and std.Target.wasm.featureSetHas(builtin.cpu.features, .atomics));

pub const SpinLock = struct {
    state: std.atomic.Value(u8) = .init(0),

    /// v2.9.10 (F5.1): `lockBackoff` ile aynı (kısa üstel geri çekilme, ısrarlı çekişmede `yield`). Eskiden ilk çekişmede `sched_yield`
    /// yapıyordu; kanal ve zamanlayıcı hazır-kuyruğu kilitleri (µs altı kritik bölümler) çok işçili yükte her çekişmeyi bir sistem çağrısına çeviriyordu.
    pub fn lock(self: *SpinLock) void {
        self.lockBackoff();
    }

    /// Kısa kritik bölümler için (paylaşılan koleksiyonlar, Faz 9.0): önce okuma-ağırlıklı (test-and-test-and-set) kısa bir döngüde bekler,
    /// ancak ısrarla çekişme varsa CPU'yu bırakır. `lock`ın ilk çekişmede `sched_yield` yapması, çok işçili sıcak kilitte sistem çağrısı fırtınası yaratıyordu.
    pub fn lockBackoff(self: *SpinLock) void {
        var backoff: u32 = 4;
        var rounds: u32 = 0;
        while (self.state.cmpxchgWeak(0, 1, .acquire, .monotonic) != null) {
            // Üstel geri çekilme: çekişme sürdükçe kilit satırına bakma sıklığı azalır (satır sıçramasını sınırlar).
            var i: u32 = 0;
            while (i < backoff) : (i += 1) std.atomic.spinLoopHint();
            if (backoff < 1024) backoff *= 2;
            rounds += 1;
            if (rounds > 64) {
                if (comptime !is_freestanding) @import("thread_spawn.zig").yield();
                rounds = 32;
            }
        }
    }

    pub fn unlock(self: *SpinLock) void {
        self.state.store(0, .release);
    }
};

/// R3 (v2.2.206): okuma-ağırlıklı paylaşılan koleksiyonlar (paylaşılan modül düzeyi `dict`/`list` global'leri) için dağıtık okuyucu kilidi.
/// Her işçi yuvasının KENDİ önbellek satırında bir okuyucu sayacı vardır: okuyucular yalnız kendi satırlarına yazar, bu yüzden eşzamanlı okumalar
/// ne birbirini sıraya sokar ne de ortak bir satırı sıçratır (düz RW kilidinin tek okuyucu sayacı ölçümde dışlayıcı kilitten yavaştı, bkz. `dict.zig`).
/// Yazıcılar `writer` ile serileşir, `writing` bayrağını kurar ve görülen yuvaların sayaçları boşalana dek bekler.
/// Doğruluk (Dekker deseni, tümü `seq_cst`): okuyucu sayacını artırıp `writing`i okur; yazıcı `writing`i kurup sayaçları okur. Tek toplam sırada ikisinden
/// en az biri diğerinin yazmasını görür: ya okuyucu `writing`i görüp geri çekilir ya da yazıcı sayacı görüp bekler.
/// Aynı yuvayı paylaşan iş parçacıkları (havuz dışı iş parçacıkları yuva 0'dadır) sayaç olduğu için güvenlidir; yalnızca o satırda çekişirler.
/// Okuma bölümü içinde yazma kilidi istenmemelidir (kendi sayacını bekleyip kilitlenir); kritik bölümler kısa ve askıya alınmasızdır.
pub const ReadMostlyLock = struct {
    pub const SLOTS = 64;
    const Slot = struct {
        n: std.atomic.Value(u32) align(64) = .init(0),
        /// Bu yuvanın son arama ipucu (kullanıcı tanımlı anahtar/indeks; ör. `dict` son-arama önbelleği). Yalnız İPUCUDUR: kullanan her
        /// isabeti kendi verisine karşı tam doğrulamalıdır (aynı yuvayı paylaşan iş parçacıkları ya da yazıcılar onu bayatlatabilir).
        /// Anahtar `usize`a kırpılır (wasm32'de 64-bit atomik yok); kırpılmış anahtarın yanlış eşleşmesi kullanıcının tam doğrulamasında elenir.
        hint_key: std.atomic.Value(usize) = .init(0),
        hint_idx: std.atomic.Value(usize) = .init(std.math.maxInt(usize)),
    };

    inline fn hintKey(key: i64) usize {
        return @truncate(@as(u64, @bitCast(key)));
    }

    pub fn hint(self: *ReadMostlyLock, slot: usize, key: i64) ?usize {
        const s = &self.slots[slot % SLOTS];
        if (s.hint_key.load(.monotonic) != hintKey(key)) return null;
        const i = s.hint_idx.load(.monotonic);
        return if (i == std.math.maxInt(usize)) null else i;
    }

    pub fn setHint(self: *ReadMostlyLock, slot: usize, key: i64, idx: usize) void {
        const s = &self.slots[slot % SLOTS];
        s.hint_key.store(hintKey(key), .monotonic);
        s.hint_idx.store(idx, .monotonic);
    }

    writer: SpinLock = .{},
    writing: std.atomic.Value(u8) = .init(0),
    /// Okuyucuların kullandığı en yüksek yuva + 1 (yazıcı yalnız bu kadarını tarar).
    hi: std.atomic.Value(u32) = .init(0),
    slots: [SLOTS]Slot = @splat(.{}),

    pub fn lockRead(self: *ReadMostlyLock, slot_in: usize) void {
        const slot: u32 = @intCast(slot_in % SLOTS);
        if (self.hi.load(.monotonic) <= slot) _ = self.hi.fetchMax(slot + 1, .seq_cst);
        const c = &self.slots[slot].n;
        while (true) {
            _ = c.fetchAdd(1, .seq_cst);
            if (self.writing.load(.seq_cst) == 0) return;
            _ = c.fetchSub(1, .release);
            var backoff: u32 = 4;
            var rounds: u32 = 0;
            while (self.writing.load(.monotonic) != 0) {
                var i: u32 = 0;
                while (i < backoff) : (i += 1) std.atomic.spinLoopHint();
                if (backoff < 1024) backoff *= 2;
                rounds += 1;
                if (rounds > 64) {
                    if (comptime !is_freestanding) @import("thread_spawn.zig").yield();
                    rounds = 32;
                }
            }
        }
    }

    pub fn unlockRead(self: *ReadMostlyLock, slot_in: usize) void {
        _ = self.slots[slot_in % SLOTS].n.fetchSub(1, .release);
    }

    pub fn lockWrite(self: *ReadMostlyLock) void {
        self.writer.lockBackoff();
        self.writing.store(1, .seq_cst);
        const n = self.hi.load(.seq_cst);
        for (self.slots[0..n]) |*s| {
            var backoff: u32 = 4;
            while (s.n.load(.seq_cst) != 0) {
                var i: u32 = 0;
                while (i < backoff) : (i += 1) std.atomic.spinLoopHint();
                if (backoff < 1024) backoff *= 2 else if (comptime !is_freestanding) @import("thread_spawn.zig").yield();
            }
        }
    }

    pub fn unlockWrite(self: *ReadMostlyLock) void {
        self.writing.store(0, .release);
        self.writer.unlock();
    }
};

test "ReadMostlyLock: okuyucular eşzamanlı, yazıcı dışlayıcı (sayaç tutarlılığı)" {
    if (comptime is_freestanding or builtin.single_threaded) return error.SkipZigTest;
    const Ctx = struct {
        lock: ReadMostlyLock = .{},
        a: u64 = 0,
        b: u64 = 0,
        bad: std.atomic.Value(u32) = .init(0),
        fn run(self: *@This(), slot: usize) void {
            var i: usize = 0;
            while (i < 20000) : (i += 1) {
                if (i % 8 == 0) {
                    self.lock.lockWrite();
                    self.a += 1;
                    self.b += 1;
                    self.lock.unlockWrite();
                } else {
                    self.lock.lockRead(slot);
                    if (@as(*volatile u64, &self.a).* != @as(*volatile u64, &self.b).*) _ = self.bad.fetchAdd(1, .monotonic);
                    self.lock.unlockRead(slot);
                }
            }
        }
    };
    var ctx: Ctx = .{};
    var ts: [4]std.Thread = undefined;
    for (&ts, 0..) |*t, k| t.* = try std.Thread.spawn(.{}, Ctx.run, .{ &ctx, k + 1 });
    for (ts) |t| t.join();
    try std.testing.expectEqual(@as(u32, 0), ctx.bad.load(.monotonic));
    try std.testing.expectEqual(@as(u64, 4 * 2500), ctx.a);
    try std.testing.expectEqual(@as(u64, ctx.a), ctx.b);
}
