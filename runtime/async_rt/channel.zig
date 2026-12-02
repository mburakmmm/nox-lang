//! Nox async runtime — `Channel[T]` (bkz. nox-teknik-spesifikasyon.md
//! §3.21, aşama 3). `scheduler.zig`deki AYNI `suspendCurrent`/`markReady`
//! ilkellerini yeniden kullanır — deadlock tespiti zaten `Scheduler.run()`
//! içinde, Task/Channel'dan BAĞIMSIZ yaşıyor (bkz. scheduler.zig).
//!
//! `capacity == 0`: tamponsuz (rendezvous) — `send` ancak bekleyen bir
//! `recv` varsa (ya da biri gelene kadar bekleyerek) tamamlanır.
//! `capacity > 0`: `N` öğeye kadar tamponlu — tampon doluyken `send`
//! bloklar, boşken `recv` bloklar.
//!
//! **Faz MN.9.1 — `SpinLock` (BULUNAN, ÖNCEDEN VAR OLAN bir hata İçİN
//! düzeltme):** `buffer`/`send_waiters`/`recv_waiters` ESKİDEN DÜZ,
//! kilitsiz `ArrayListUnmanaged`di — M:1 modelinde GÜVENLİYDİ (bir OS iş
//! parçacığında AYNI ANDA TEK fiber çalışır), AMA Faz MN.4/5'in İş-çalma
//! M:N zamanlayıcısı ALTINDA GERÇEK bir veri yarışıydı: checker'ın
//! `isSpawnParamSafeType`si `Channel[T]`yi `spawn`e argüman OLARAK
//! ZATEN İZİN VERİYOR — bir ebeveyn fiber bir `Channel`i oluşturup bir
//! alt göreve GEÇİREBİLİR, o alt görev BAŞKA bir worker'a ÇALINABİLİR,
//! VE ebeveyn+çalınan-çocuk AYNI ANDA `.send()`/`.recv()` çağırırsa
//! `buffer`/bekleyen-listeleri KİLİTSİZ MUTASYONA UĞRARDI. `suspendCurrent`/
//! `markReady`nin KENDİSİ ZATEN çapraz-worker güvenliydi (MN.4/5/6) —
//! SADECE bu tampon/liste MUTASYONLARI korumasızdı. Kilit `ThreadChannel`
//! (`thread_channel.zig`) İLE AYNI desende: `suspendCurrent`/`markReady`
//! ÇAĞRILMADAN ÖNCE SERBEST BIRAKILIR (iki kilidi bir fiber-askıya-alma
//! noktası BOYUNCA TUTMAMAK İçİn). MN.3b'nin KENDİ ilkesiyle TUTARLI
//! olarak KOŞULSUZ eklendi (havuzlu/havuzsuz AYRIMI YOK — çekişmesiz
//! `SpinLock` UCUZDUR, TEK kod yolu HER ZAMAN doğrudur). `asap.SpinLock`
//! YERİNE DOĞRUDAN `spinlock.zig`den İTHAL EDİLİR (`asap.SpinLock` ZATEN
//! SADECE bunun yeniden-dışa-açımı, bkz. `asap.zig`nin KENDİ notu) —
//! `channel.zig`nin `scheduler.zig`/`fiber.zig` İLE PAYLAŞTIĞI, `runtime/
//! alloc/`den BAĞIMSIZ kalma sınırını (standalone `async-rt-test`/Windows
//! CI hedefi) KORUR.

const std = @import("std");
const fiber_mod = @import("fiber.zig");
const Fiber = fiber_mod.Fiber;
const scheduler_mod = @import("scheduler.zig");
const Scheduler = scheduler_mod.Scheduler;
const SpinLock = @import("spinlock.zig").SpinLock;

pub fn Channel(comptime T: type) type {
    return struct {
        const Self = @This();

        /// Bir alıcının kendi yığınında BEKLEYEN, `send`in dolduracağı
        /// sonuç yuvası — fiber askıdayken yığını CANLI kaldığından
        /// (yığınlı fiber'ların temel avantajı) bu güvenle bir yerel
        /// değişken olarak tutulabilir, ısıya ayırma GEREKMEZ.
        ///
        /// **Faz MN.9.1: `scheduler` alanı — GERÇEK, DENEYEREK bulunan
        /// bir hata İçİn EKLENDİ.** İLK düzeltme (`markReady`i her
        /// zaman ÇAĞIRANIN KENDİ `currentScheduler()`ıyla çağırmak)
        /// YANLIŞTI — `markReady(self, fiber)`nin `self`i, `fiber`in
        /// PİNLİ OLDUĞU scheduler'ı hedeflemelidir, ÇAĞIRANINKİNİ DEĞİL
        /// (ÇALINAN bir üretici worker 2'de askıya alınırsa, worker 0'daki
        /// bir tüketicinin `markReady`i KENDİ (worker 0'ın) scheduler'ıyla
        /// çağırması fiber'ı YANLIŞ worker'ın hazır listesine eklerdi —
        /// fiber worker 2'nin run() döngüsüne ASLA ULAŞMAZ, SONSUZ
        /// kilitlenme — GERÇEKTEN ReleaseFast'ta çökme, ReleaseSafe'te
        /// 23+ dakikalık bir asılı kalma OLARAK gözlemlendi). Düzeltme:
        /// HER bekleyen yuva KENDİ `scheduler_mod.currentScheduler()`ını
        /// (askıya alma ANINDA) KAYDEDER — uyandıran taraf `slot.scheduler.
        /// markReady(slot.fiber)` çağırır, KENDİ scheduler'ı DEĞİL.
        const RecvSlot = struct {
            fiber: *Fiber,
            scheduler: *Scheduler,
            result: T = undefined,
        };
        const SendSlot = struct {
            fiber: *Fiber,
            scheduler: *Scheduler,
            value: T,
        };

        /// **Faz MN.9.1: SADECE `.allocator` İçİn kullanılır** (buffer/
        /// bekleyen-listesi tahsisleri) — bir havuzdaki TÜM worker'ların
        /// `Scheduler.allocator`ı ZATEN AYNI (`WorkerPool.create`, HER
        /// worker'ı `Scheduler.init(pool.allocator)` İLE kurar) olduğundan
        /// bu HER ZAMAN güvenlidir. `.current`/`suspendCurrent`/`markReady`
        /// İçİn KULLANILMAZ — bkz. `scheduler_mod.currentScheduler()`nin
        /// belge notu (BURADA NEDEN).
        scheduler: *Scheduler,
        /// v2.1.114: `scheduler.allocator`ın KOPYASI — kanal, onu OLUŞTURAN işçi iş parçacığından UZUN yaşayabilir (modül düzeyi kanal paylaşılan globals'ta, program sonunda başka
        /// iş parçacığında yıkılır); `scheduler` işaretçisi o işçinin iş parçacığı-yerel belleğine işaret eder ve işçi çıkınca GEÇERSİZ olur. Tahsis/serbest bırakma YALNIZCA bu alanı kullanır.
        allocator: std.mem.Allocator,
        capacity: usize,
        mutex: SpinLock = .{},
        /// Perf P0.4 (v2.2.152): üç kuyruk da FIFO halka tamponu (`std.Deque`) — ESKİDEN `ArrayListUnmanaged` + `orderedRemove(0)`ydı: her `recv`/`send` kuyruğun TAMAMINI
        /// kaydırıyordu (O(n)). Çok sayıda bloke gönderici/alıcıda (ör. 50k `spawn` edilip dolu kanala `send` eden görev) bu O(n²) memmove demekti ve spawn/join
        /// ölçümünün baskın maliyetiydi. Baştan çıkarma/sona ekleme artık O(1); FIFO sırası (adalet) aynen korunur.
        buffer: std.Deque(T) = .empty,
        send_waiters: std.Deque(*SendSlot) = .empty,
        recv_waiters: std.Deque(*RecvSlot) = .empty,
        /// **v1.29.12 — GERÇEK, DIŞARIDAN bulunup DOĞRULANMIŞ bir hata İçİn
        /// eklendi (canlı bir SIGSEGV reprodüksiyonuyla): bir `Channel[T]`
        /// bir sahipten `spawn` İLE BAŞKA bir fiber'a GEÇİLİP sahip HENÜZ
        /// çocuk fiber ÇALIŞMADAN dönerse, `nox_channel_destroy` KOŞULSUZ
        /// serbest bırakır; çocuk DAHA SONRA `.recv()`/`.send()` çağırdığında
        /// `self.mutex.lock()` SERBEST BIRAKILMIŞ belleğe erişip GERÇEK bir
        /// SIGSEGV verirdi (`Channel(i64).recv` → `SpinLock.lock` →
        /// `EXC_BAD_ACCESS`, `lldb` İLE DOĞRULANDI).** `runtime/async_rt/
        /// scheduler.zig`nin `Task(T).refcount`uYLA AYNI ilke — `1`den
        /// BAŞLAYAN GERÇEK bir sayaç, derleyicinin YENİ enjekte ettiği
        /// retain çağrıları HER kopyada artırır, `nox_channel_destroy` HER
        /// `destroy()`de azaltır, SIFIRA İNDİĞİNDE (SON sahip) GERÇEK
        /// `deinit`/serbest bırakma tetiklenir. Bir fiber'ın KENDİ payı
        /// YALNIZCA `.send()`/`.recv()`i TAMAMEN BİTİRDİKTEN SONRA (kapsam-
        /// sonu / `genSpawnWrapper`nin `target_fn` DÖNDÜKTEN SONRAKİ
        /// serbest bırakması) azaltıldığından, "refcount 0'a inerken BAŞKA
        /// biri hâlâ AKTİF `.send()`/`.recv()` İÇİNDE" senaryosu YAPISAL
        /// olarak İMKANSIZDIR — EK bir kilit GEREKMEZ.
        refcount: std.atomic.Value(u32) = .init(1),

        pub fn init(scheduler: *Scheduler, capacity: usize) Self {
            return .{ .scheduler = scheduler, .allocator = scheduler.allocator, .capacity = capacity };
        }

        pub fn deinit(self: *Self) void {
            self.buffer.deinit(self.allocator);
            self.send_waiters.deinit(self.allocator);
            self.recv_waiters.deinit(self.allocator);
        }

        /// Tampondan bir öğe boşaldıktan sonra, bekleyen (tampon DOLUYKEN
        /// bloklanmış) bir gönderici varsa değerini tampona taşır. **Çağıran
        /// `self.mutex`i TUTMALIDIR** — `markReady`i BURADA ÇAĞIRMAZ (kilit
        /// TUTULURKEN çapraz-worker uyandırma YAPILMAZ), bunun yerine
        /// uyandırılacak yuvayı (VARSA — `.fiber`+`.scheduler`, bkz.
        /// `RecvSlot`/`SendSlot`nin belge notu) döner — çağıran kilidi
        /// SERBEST BIRAKTIKTAN SONRA `slot.scheduler.markReady(slot.fiber)`
        /// çağırmalıdır (KENDİ scheduler'IYLA DEĞİL).
        fn wakeOneSenderLocked(self: *Self) ?*SendSlot {
            const slot = self.send_waiters.popFront() orelse return null;
            self.buffer.pushBack(self.allocator, slot.value) catch @panic("OOM: could not grow the channel buffer");
            return slot;
        }

        /// Bekleyen alıcı kuyruğunun ORTASINDAN bir yuvayı sırayı bozmadan çıkarır (yalnızca iptal yolu, bkz. `RecvUnpark`; nadir, O(n) kabul edilir).
        /// Yuva kuyrukta değilse (bir gönderici zaten aldıysa) `false`. Çağıran `self.mutex`i TUTMALIDIR.
        fn removeRecvWaiterLocked(self: *Self, target: *RecvSlot) bool {
            const q = &self.recv_waiters;
            var i: usize = 0;
            while (i < q.len) : (i += 1) {
                if (q.at(i) == target) break;
            } else return false;
            while (i + 1 < q.len) : (i += 1) q.atPtr(i).* = q.at(i + 1);
            _ = q.popBack();
            return true;
        }

        pub fn recv(self: *Self) T {
            // Faz MN.9.1: ÇAĞIRANIN KENDİ, GERÇEKTEN ÇALIŞAN worker'ının
            // scheduler'ı — `self.scheduler` DEĞİL (bkz. struct alanının
            // belge notu). `.current`/`suspendCurrent` İçİn (BU fiber'ın
            // KENDİSİ) DOĞRUDUR; `markReady` İçİn (BAŞKA bir fiber'ı
            // uyandırmak) İSE O fiber'ın KENDİ kayıtlı `.scheduler`ı
            // kullanılmalıdır (bkz. `wakeOneSenderLocked`nin notu).
            const sched = scheduler_mod.currentScheduler().?;
            self.mutex.lock();
            if (self.buffer.popFront()) |value| {
                const woken = self.wakeOneSenderLocked();
                self.mutex.unlock();
                if (woken) |s| s.scheduler.markReady(s.fiber);
                return value;
            }
            // Tamponsuz (rendezvous) kanalda tampon her zaman boştur —
            // doğrudan bekleyen bir göndericiden AL (el ele teslim).
            if (self.send_waiters.popFront()) |slot| {
                // Değer, göndericiyi uyandırmadan ÖNCE okunur: `slot` göndericinin yığınındadır; `markReady`den sonra gönderici hemen (başka bir işçide) çalışıp
                // `send`den dönebilir ve yuva yeniden kullanılır. Sonradan okumak başka bir mesajın değerini ya da çöpü verirdi (gerçek bir veri yarışı).
                const value = slot.value;
                self.mutex.unlock();
                slot.scheduler.markReady(slot.fiber);
                return value;
            }
            var slot = RecvSlot{ .fiber = sched.current.?, .scheduler = sched };
            self.recv_waiters.pushBack(self.allocator, &slot) catch @panic("OOM: could not grow the channel receiver queue");
            self.mutex.unlock();
            sched.suspendCurrent();
            return slot.result;
        }

        const RecvUnpark = struct {
            chan: *Self,
            slot: *RecvSlot,

            /// Bekleyen alıcıyı kanalın kuyruğundan (hâlâ oradaysa) çıkarıp sonucu sıfırlayarak uyandırır (iptal yolu, bkz. `recvCancellable`).
            fn run(ctx: *anyopaque, woken: *std.atomic.Value(bool)) bool {
                const u: *RecvUnpark = @ptrCast(@alignCast(ctx));
                const self = u.chan;
                self.mutex.lock();
                if (!self.removeRecvWaiterLocked(u.slot)) {
                    self.mutex.unlock(); // bir gönderici slotu zaten aldı: değer teslim edildi, uyandırma onun işi
                    return false;
                }
                const fiber = u.slot.fiber;
                const sched = u.slot.scheduler;
                u.slot.result = std.mem.zeroes(T);
                woken.store(true, .release);
                self.mutex.unlock();
                sched.markReady(fiber);
                return true;
            }
        };

        /// `recv`in iptal-uyandırılabilir sürümü (`nox_channel_recv_cancellable`, derleyicinin `await ch.recv()`i): alıcı fiber'ın görevi `cancel()` edilirse bekleyiş kuyruktan çıkarılır,
        /// sıfır değer döner ve `park.woken` işaretlenir; çağıran (derleyicinin `await` sonrası denetimi) `CancelledError` fırlatır. Görev dışı fiber'larda `recv` ile aynıdır.
        pub fn recvCancellable(self: *Self) T {
            const sched = scheduler_mod.currentScheduler().?;
            self.mutex.lock();
            if (self.buffer.popFront()) |value| {
                const woken = self.wakeOneSenderLocked();
                self.mutex.unlock();
                if (woken) |s| s.scheduler.markReady(s.fiber);
                return value;
            }
            if (self.send_waiters.popFront()) |slot| {
                const value = slot.value;
                self.mutex.unlock();
                slot.scheduler.markReady(slot.fiber);
                return value;
            }
            const me = sched.current.?;
            var slot = RecvSlot{ .fiber = me, .scheduler = sched };
            self.recv_waiters.pushBack(self.allocator, &slot) catch @panic("OOM: could not grow the channel receiver queue");
            var unpark = RecvUnpark{ .chan = self, .slot = &slot };
            var cw = fiber_mod.CancelWait{ .ctx = &unpark, .unpark = RecvUnpark.run };
            me.cancelWaitBegin(&cw); // kuyruk kilidi altında: iptal eden `unpark` kilidi bekler
            self.mutex.unlock();
            me.cancelWaitRecheck(&cw);
            sched.suspendCurrent();
            me.cancelWaitEnd(&cw);
            return slot.result;
        }

        pub fn send(self: *Self, value: T) void {
            const sched = scheduler_mod.currentScheduler().?;
            self.mutex.lock();
            // Bekleyen bir alıcı varsa DOĞRUDAN teslim et (tampon hiç
            // kullanılmaz — hem rendezvous hem tamponlu kanalda geçerli
            // hızlı yol).
            if (self.recv_waiters.popFront()) |slot| {
                slot.result = value;
                self.mutex.unlock();
                slot.scheduler.markReady(slot.fiber);
                return;
            }
            if (self.buffer.len < self.capacity) {
                self.buffer.pushBack(self.allocator, value) catch @panic("OOM: could not grow the channel buffer");
                self.mutex.unlock();
                return;
            }
            // Tampon dolu (ya da kapasite 0 ve bekleyen alıcı yok) —
            // gönderici olarak bloklanır.
            var slot = SendSlot{ .fiber = sched.current.?, .scheduler = sched, .value = value };
            self.send_waiters.pushBack(self.allocator, &slot) catch @panic("OOM: could not grow the channel sender queue");
            self.mutex.unlock();
            sched.suspendCurrent();
        }
    };
}

const spawn = scheduler_mod.spawn;

test "tamponsuz (rendezvous) kanal: gönderen alıcıyı bekler, veri doğru taşınır" {
    const ChanI64 = Channel(i64);
    var scheduler = try Scheduler.init(std.heap.page_allocator);
    defer scheduler.deinit();
    // Faz MN.9.1: `Channel.send`/`recv` artık `scheduler_mod.currentScheduler()`e
    // dayanıyor (bkz. onun belge notu) — `bridge.zig`nin `nox_async_init`i
    // BUNU GERÇEK programlarda OTOMATİK ayarlar, standalone testler KENDİLERİ
    // ayarlamalıdır.
    scheduler_mod.setCurrentScheduler(&scheduler);
    defer scheduler_mod.setCurrentScheduler(null);
    var chan = ChanI64.init(&scheduler, 0);
    defer chan.deinit();

    const Fn = struct {
        fn sender(arg: *anyopaque) callconv(.c) void {
            const ch: *ChanI64 = @ptrCast(@alignCast(arg));
            ch.send(42);
        }
        var received: i64 = 0;
        fn receiver(arg: *anyopaque) callconv(.c) void {
            const ch: *ChanI64 = @ptrCast(@alignCast(arg));
            received = ch.recv();
        }
    };

    const sender_task = try spawn(&scheduler, void, Fn.sender, &chan);
    defer scheduler.allocator.destroy(sender_task);
    const receiver_task = try spawn(&scheduler, void, Fn.receiver, &chan);
    defer scheduler.allocator.destroy(receiver_task);

    try scheduler.run();

    try std.testing.expectEqual(@as(i64, 42), Fn.received);
}

test "tamponlu kanal: kapasiteye kadar bloklamaz, dolunca gönderen bekler" {
    const ChanI64 = Channel(i64);
    var scheduler = try Scheduler.init(std.heap.page_allocator);
    defer scheduler.deinit();
    // Faz MN.9.1: `Channel.send`/`recv` artık `scheduler_mod.currentScheduler()`e
    // dayanıyor (bkz. onun belge notu) — `bridge.zig`nin `nox_async_init`i
    // BUNU GERÇEK programlarda OTOMATİK ayarlar, standalone testler KENDİLERİ
    // ayarlamalıdır.
    scheduler_mod.setCurrentScheduler(&scheduler);
    defer scheduler_mod.setCurrentScheduler(null);
    var chan = ChanI64.init(&scheduler, 2);
    defer chan.deinit();

    const Fn = struct {
        fn sender(arg: *anyopaque) callconv(.c) void {
            const ch: *ChanI64 = @ptrCast(@alignCast(arg));
            ch.send(1);
            ch.send(2);
            // Tampon (kapasite 2) burada DOLU — alıcı bir öğe alana kadar bloklanır.
            ch.send(3);
        }
        var log: std.ArrayListUnmanaged(i64) = .empty;
        fn receiver(arg: *anyopaque) callconv(.c) void {
            const ch: *ChanI64 = @ptrCast(@alignCast(arg));
            log.append(std.heap.page_allocator, ch.recv()) catch unreachable;
            log.append(std.heap.page_allocator, ch.recv()) catch unreachable;
            log.append(std.heap.page_allocator, ch.recv()) catch unreachable;
        }
    };
    defer Fn.log.deinit(std.heap.page_allocator);

    const sender_task = try spawn(&scheduler, void, Fn.sender, &chan);
    defer scheduler.allocator.destroy(sender_task);
    const receiver_task = try spawn(&scheduler, void, Fn.receiver, &chan);
    defer scheduler.allocator.destroy(receiver_task);

    try scheduler.run();

    try std.testing.expectEqualSlices(i64, &.{ 1, 2, 3 }, Fn.log.items);
}

test "perf P0.4: çok sayıda bloke gönderici FIFO sırasıyla teslim edilir (halka tamponu sarması dahil)" {
    const ChanI64 = Channel(i64);
    // `page_allocator` (diğer fiber testleri gibi): kanal kuyrukları FIBER yığınında büyür; `std.testing.allocator` her tahsiste yığın izi
    // alır ve ReleaseFast'te DWARF çözücüsü fiber yığınında SEGV verir (CI v2.2.157–161 kırmızısı; Debug çerçeve işaretçisiyle geçer).
    var scheduler = try Scheduler.init(std.heap.page_allocator);
    defer scheduler.deinit();
    scheduler_mod.setCurrentScheduler(&scheduler);
    defer scheduler_mod.setCurrentScheduler(null);
    var chan = ChanI64.init(&scheduler, 3);
    defer chan.deinit();

    const N = 200;
    const Fn = struct {
        var vals: [N]i64 = undefined;
        var got: [N]i64 = undefined;
        // Göndericilerin `send`e GİRİŞ sırası (tek iş parçacığı: gerçek sıra) — FIFO, alınan sıranın bununla AYNI olmasını gerektirir.
        var sent: [N]i64 = undefined;
        var n_sent: usize = 0;
        var ch: *ChanI64 = undefined;
        fn sender(arg: *anyopaque) callconv(.c) void {
            const v: *i64 = @ptrCast(@alignCast(arg));
            sent[n_sent] = v.*;
            n_sent += 1;
            ch.send(v.*);
        }
        fn receiver(_: *anyopaque) callconv(.c) void {
            for (&got) |*g| g.* = ch.recvCancellable();
        }
    };
    Fn.ch = &chan;
    var tasks: [N + 1]*scheduler_mod.Task(void) = undefined;
    for (0..N) |i| {
        Fn.vals[i] = @intCast(i);
        tasks[i] = try spawn(&scheduler, void, Fn.sender, &Fn.vals[i]);
    }
    tasks[N] = try spawn(&scheduler, void, Fn.receiver, &chan);
    defer for (tasks) |t| scheduler.allocator.destroy(t);

    try scheduler.run();
    try std.testing.expectEqual(@as(usize, N), Fn.n_sent);
    // Kapasite (3) dolduktan sonra 197 gönderici bloke olur: kuyruk sarmalı büyür/sarar; sıra korunmalı.
    try std.testing.expectEqualSlices(i64, &Fn.sent, &Fn.got);
}

test "perf P0.4: iptal yolu bekleyen alıcıyı kuyruğun ortasından sırayı bozmadan çıkarır" {
    const ChanI64 = Channel(i64);
    var scheduler = try Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();
    var chan = ChanI64.init(&scheduler, 0);
    defer chan.deinit();
    var slots: [5]ChanI64.RecvSlot = undefined;
    // Halka tamponunu sardırmak için önce birkaç öğe ekleyip baştan çıkar.
    for (0..3) |i| try chan.recv_waiters.pushBack(chan.allocator, &slots[i]);
    for (0..3) |_| _ = chan.recv_waiters.popFront();
    for (&slots) |*s| try chan.recv_waiters.pushBack(chan.allocator, s);
    try std.testing.expect(chan.removeRecvWaiterLocked(&slots[2]));
    try std.testing.expect(!chan.removeRecvWaiterLocked(&slots[2]));
    const want = [_]*ChanI64.RecvSlot{ &slots[0], &slots[1], &slots[3], &slots[4] };
    try std.testing.expectEqual(want.len, chan.recv_waiters.len);
    for (want, 0..) |w, i| try std.testing.expectEqual(w, chan.recv_waiters.at(i));
}

test "kanaldan asla gelmeyecek bir recv -> Deadlock hatası (asılı KALMAZ)" {
    const ChanI64 = Channel(i64);
    var scheduler = try Scheduler.init(std.heap.page_allocator);
    defer scheduler.deinit();
    // Faz MN.9.1: `Channel.send`/`recv` artık `scheduler_mod.currentScheduler()`e
    // dayanıyor (bkz. onun belge notu) — `bridge.zig`nin `nox_async_init`i
    // BUNU GERÇEK programlarda OTOMATİK ayarlar, standalone testler KENDİLERİ
    // ayarlamalıdır.
    scheduler_mod.setCurrentScheduler(&scheduler);
    defer scheduler_mod.setCurrentScheduler(null);
    var chan = ChanI64.init(&scheduler, 0);
    defer chan.deinit();

    const Fn = struct {
        fn receiver(arg: *anyopaque) callconv(.c) void {
            const ch: *ChanI64 = @ptrCast(@alignCast(arg));
            _ = ch.recv(); // hiçbir zaman gelmeyecek bir göndericiyi bekler
        }
    };

    const receiver_task = try spawn(&scheduler, void, Fn.receiver, &chan);

    try std.testing.expectError(error.Deadlock, scheduler.run());

    // Deadlock sonrası v0.1'de otomatik temizlik YOK (bkz. scheduler.zig
    // testindeki aynı not) — elle serbest bırakılır.
    receiver_task.fiber.destroy();
    scheduler.allocator.destroy(receiver_task);
}
