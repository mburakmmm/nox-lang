# ADR-015 WASM'da gerçek paralellik: `--threads`

Durum: kabul (kullanıcı kararı: "wasi-threads tarzı gerçek M:N; host tarafını kendi API'mizle yazalım"). `noxc build --target wasm32-wasi --threads`, yerel M:N çalışma zamanını (iş çalan havuz + fiber'lar) WASM'a taşır.

## Karar

- Hedef adı `wasm32-wasi-threads` (`--threads`, `--asyncify`i içerir): çalışma zamanı `noxrt-wasm32-wasi-threads.o` (`+atomics +bulk_memory`, `-fno-single-threaded`), bağlama `-mcpu=generic+atomics+bulk_memory -Wl,--shared-memory,--import-memory,--max-memory=1 GiB,--export=wasi_thread_start` + `wasm-opt --asyncify`. `wasm32-wasi` ve `wasm32-freestanding` (`wasm32-freestanding-threads`): freestanding'de başlatma `nox_host.thread_spawn(arg) -> tid` içe aktarımı ve `nox_host_thread_start(tid, arg)` dışa aktarımıdır (ADR-013); işçi sayısı varsayılan sabittir (ortam değişkeni yok).
- **Host sözleşmesi** (WASI-threads ABI'si; wasmtime 50 `-Sthreads`ı kaldırdığından host'u Nox sağlar): modül paylaşımlı `env.memory` içe aktarır ve `wasi::thread-spawn(arg) -> tid` ister; host her çağrıda yeni bir iş parçacığında aynı belleğe bağlı yeni bir örnek kurar ve `wasi_thread_start(tid, arg)`ı çağırır. `runtime/wasm_host/wasm_host.mjs` bunu Node Worker'larıyla uygular (gözetmen iş parçacığı + `BroadcastChannel` ile `proc_exit`; ana wasm iş parçacığı da bir Worker'dır, böylece atomik beklemedeki bir iş parçacığı çıkışı engellemez). Başka bir host (Nexus Engine) aynı iki parçayı sağlar.
- **Kendi iş parçacığı uygulamamız** (`async_rt/thread_spawn.zig`): Zig 0.16'nın `WasiThreadImpl`i kullanılmaz. Gölge yığın işaretçisini ayrılan yığın bölgesinin ALT ucuna kurar (yığın aşağı büyüdüğünden yalnızca 64 KiB kullanılabilir, ötesi komşu bloğu ezer) ve `std.Io.Threaded` futex'ine dayanır (Zig tip hatası). Burada blok (TLS + 1 MiB yığın) sıfırlanır (`__wasm_init_tls` yalnızca `.tdata`yı kopyalar), giriş `callconv(.naked)` yazılır — YENİ örneğin `__stack_pointer`ı tüm iş parçacıkları için aynı statik tepedir, sıradan bir Debug önsözü bu ortak bölgede çerçeve açıp `arg`ı eş zamanlı başlayan iş parçacıklarının birbirinin üstüne yazmasına yol açıyordu — ve iş parçacığı kendi Asyncify sürücüsü altında çalışır.
- **64-bit atomikler**: Zig 0.16 wasm32'de `@atomicRmw(u64, ...)`i derlemez; ARC başlığı (64-bit) ve zamanlayıcı sayaçları `async_rt/atomic64.zig` aracılığıyla satır içi `i64.atomic.*` ile erişilir (tek iş parçacıklı wasm'de düz erişim). Üretilen Nox kodunda ARC `atomicrmw` olarak kalır (LLVM `+atomics` ile `i64.atomic.rmw.*` üretir).
- **Ayırıcı**: `wasm_mt_alloc.zig` — `memory.grow` üstünde boyut sınıflı serbest listeler + `memory.atomic.wait32/notify` tabanlı tek kilit (Zig'in `WasmAllocator`ı çok iş parçacıklıda derlenmez); kök dosyadaki `os.heap.page_allocator` geçersiz kılmasıyla tüm çalışma zamanına yönlendirilir. Panic işleyicisi minimal (`wasm_panic.zig`; varsayılan `Io.Threaded`e dayanır).
- Asyncify durumu iş parçacığı başınadır (`threadlocal`); bir fiber work-stealing ile başka bir işçide sarılabilir (arabellek + gölge yığın paylaşımlı bellektedir). `printf` kilit altında tek `fd_write` ile yazar (`wasm_threads_libc.zig`; wasi-libc stdio'su iş parçacığı güvenli değildir). İşçi sayısı `NOX_POOL_WORKERS` (varsayılan: `$main` havuzu için küçük sabit, `serve_multicore`/`pool_run` için 4; wasm'de CPU sayısı sorgulanamaz).
- Tanılama: `NOX_WASM_NAMES=1` işlev adlarını çıktıda tutar (wasm yığın izleri adlı olur).

## Sonuç

Korpus (`wasm-corpus-test`) yerel `--release` M:N denylist'iyle (zamanlayıcıya bağlı 4 fixture + libm farkı) 0 FARK. 4 eşit görevle (4 işçi) tek iş parçacıklı Asyncify'a göre ~2,7x hızlanma ölçüldü (`benchmarks/wasm/RESULTS.md`: 3,01 sn -> 1,10 sn). Bedeli: tek işçide atomik ARC/paylaşımlı bellek yüzünden bazı yükler yavaşlar (`collatz` 0,89 -> 1,39 sn) ve boş görevlerde fazla işçi çekişme yaratır (`async_task_churn` 1 işçide 0,31 sn, 4 işçide 0,68 sn).

## Sınırlar

- Tarayıcıda `SharedArrayBuffer` için COOP/COEP başlıkları gerekir. `wasm_host.mjs`'in `runNoxThreads`ı `wasm32-freestanding-threads` için tarayıcı host'u sağlar (Chromium'da doğrulandı). Tasarım dersi: ana wasm iş parçacığı bir Worker'dır ve tüm iş parçacığı Worker'larını SAYFA oluşturur; iç içe Worker'larda çocuğun betik yüklemesi ebeveynin olay döngüsüne bağlıdır ve ebeveyn `atomic.wait`te bloke olunca çocuk hiç başlamaz (ilk deneme böyle kilitlendi).
- `detach` edilen iş parçacıkları bir hurda listesinde tutulur; iş parçacığının SON bellek yazısı (`exited`, naked giriş kuyruğu) görüldükten sonra sonraki `spawn`/`detach`te blokları geri verilir. Liste bağlıdır ve sınırsızdır (v2.0.82'ye kadar 64 kayıtlık sabit diziydi ve fazlası sızıyordu); 200 iş parçacığını art arda başlatıp birleştiren `thread_spawn_stress` fixture'ı her iki threads hedefinde koşar.
- Dosya tanıtıcıları WASI örneği başınadır (Node'da): bir iş parçacığında açılan dosya diğerinde görünmez.
- Tamamlanma sinyali (`pool_run` dış yolu) pipe yerine futex bayrağıdır (`completion_pipe.zig`); işçileri uyandıran self-pipe wasm'de yoktur, boşta işçiler kısa beklemelerle yoklar.

Geri alma: `wasm32-wasi-threads` kaydını ve `wasm-rt`teki beşinci çalışma zamanı nesnesini silmek.
