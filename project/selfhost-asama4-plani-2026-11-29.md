# Selfhost Aşama 4 — Sahiplik analizi + kod üretimi Nox'ta (tam plan, 2026-11-29)

> Durum: **K1–K6 kullanıcı tarafından ONAYLANDI (2026-11-30, önerilerin hepsi "evet")**; dilim 4.0 başladı. Aşama 3 bitti (v2.2.113: Nox denetleyicisi hiçbir yapıda Zig'e düşmüyor; v2.2.109–117: tiplenmiş AST köprüsü,
> `--checker nox`, çok modüllü IR paritesi, ekosistem 902/905). Aşama 4 öncesi açık iş YOK.
> Değişmez kural (kullanıcı, 2026-11-18): Nox'a geçen bileşen Zig karşılığının TÜM yüzeyini/davranışını/çıktısını eksiksiz karşılar, Nox dil kurallarına uyar,
> perf bütçesi içinde ve sızıntı testli olmadan "tamam" sayılmaz. Zig bileşeni her zaman yedekte kalır; normal `noxc` etkilenmez.

## 0. Hedef ve çıkış ölçütü

`noxc-nightly --codegen nox` ile: Nox denetleyicisinin tiplenmiş AST'si (köprüsüz, süreç içi) → **Nox ownership analizi + Nox codegen** → QBE `.ssa` / LLVM `.ll`
metni → mevcut araç zinciri (qbe/clang). Çıkış ölçütü (hepsi birlikte):

1. `tests/golden/ir_snapshots/` (664 `.ssa`) **bayt-bayt aynı** (QBE).
2. Fixture korpusu (`tests/golden/fixture_corpus.zig`) iki backend'de davranış-aynı; LLVM `.ll` de Zig codegen'iyle **bayt-bayt** aynı (`cg-diff ir --backend llvm`).
3. `ck_regress` kipleri + depo + `ck_close`/`ck_multimod`/`ck_exports`/`ck_target` + nox-packages ekosistem taraması: Nox codegen IR'ı = Zig codegen IR'ı.
4. ASAP/ARC kararları (`noxc explain`) aynı; sızıntı/çift-serbest testleri (DebugAllocator `.safety`) yeşil; `--host-abi` C ana makinesi testleri ALL OK.
5. Perf: derleme süresi ≤ 2× Zig codegen, bellek ≤ 2× (ölçüm `-Dtrace-frames=0`/`nightly-trace-frames=0` ve ReleaseFast ile; Debug iz önbelleği tuzağı için bkz. hafıza).
6. Hedefler: freestanding/mobil/wasm/Windows çapraz derleme farkları dahil (`ck-diff`in `--profile/--mobile/--wasm/--target` matrisi codegen'e genişletilir).

## 1. Girdi envanteri (2026-11-29 ölçümü)

| Bileşen | Satır | Not |
|---|---|---|
| `compiler/codegen_qbe/` (28 dosya) | 31 482 | en büyükler: `calls` 3380, `expr` 2937, `registration` 2900, `codegen` 2604, `inlining` 1806, `optimizations` 1763, `layout` 1651, `http_intrinsics` 1453, `stmt` 1381, `exceptions` 1269, `async_thread` 1249, `llvm_emit` 1174, `ownership` 1087 |
| `compiler/ownership/analysis.zig` | 905 | ASAP/ARC karar raporu (`explain`) |
| `compiler/frontend.zig` | 144 | analyze/emit giriş noktası (CLI + wasm ön yüzü) |
| `compiler/selfhost_ck_bridge.zig` + `ast_flat/unflat` | 792 | Aşama 3.14 köprüsü — Aşama 4 sonunda emekli edilebilir (K5) |
| `compiler/host_adapt.zig` + `public_api.zig` | 1393 | kaynak sentezi (codegen öncesi) — Aşama 4 kapsamında DEĞİL (ön uç), Aşama 5 adayı |
| Nox tarafı mevcut | `selfhost/typecheck.nox.in` 18 106, `parser` 3691, `ast_schema` 2806, `types.nox` 741 | `CG.meta` = checker'ın codegen'e verdiği metadata (rw_expr/rw_coerce/rw_call_args, class_ctors, instantiations…) |

## 2. Mimari kararlar (kullanıcı onayı gerekir — AGENTS §16)

- **K1 — Girdi:** Nox codegen Nox denetleyicisinin süreç içi tiplenmiş AST'sini + checker durumunu (`Ck`) doğrudan okur; köprü (flat AST → Zig) KULLANILMAZ.
  *Öneri: evet* (selfhost'un bitiş durumu; meta serileştirmesi çift iş olurdu). Farksal referans: aynı programın Zig hattı (Zig checker + Zig codegen) çıktısı —
  checker paritesi Aşama 3'te kanıtlandığı için fark yalnızca codegen'den gelir.
- **K2 — Backend sırası:** önce `qbe*` dikişi (seam) Nox'a taşınır, TÜM codegen dikiş üzerinden yazılır → QBE ve LLVM aynı anda gelir. *Öneri: evet*
  (Zig'deki yapı da böyle; iki backend'i ayrı taşımak 2× iş). Golden `.ssa` QBE'dir; LLVM bayt-paritesi `cg-diff ir --backend llvm` ile.
- **K3 — Kademeli geçiş:** Aşama 3'teki gibi `--codegen zig|nox` (varsayılan `zig`); Nox codegen kapsamadığı yapıda **modül bütünüyle** Zig codegen'e düşer
  (açık not + `cg-diff` `unsupported=N` sayacı, `why` etiketi). İşlev başına karışık üretim YOK (sembol/etiket sayaçları ve global durum tek kaynaktan olmalı).
  *Öneri: evet.*
- **K4 — Ownership analizi:** `ownership/analysis.zig` (+ codegen içindeki `ownership.zig`, `local_escape.zig`, `optimizations.zig` kararları) codegen ile AYNI
  dilimde taşınır; `explain` çıktısı ayrı farksal kapıdır. *Öneri: 4.4 diliminde, ama `explain` parite aracı 4.0'da kurulur.*
- **K5 — Köprünün akıbeti:** Aşama 4 bitince `--checker nox` köprüsü (`selfhost_ck_bridge`, `ast_flat/unflat`) emekli mi, yedek mi? *Öneri: `--codegen nox`
  varsayılan olana dek yedek kalsın, sonra kaldırılsın (ayrı karar).*
- **K6 — Kapsam dışı:** yok (tam geçiş kuralı). `host_adapt`/`public_api` (kaynak sentezi) ön uçtur → Aşama 5'e (driver/CLI) bırakılır. *Öneri: evet.*
- **K7 — İşlev düzeyi ölçüm (kullanıcı onayı 2026-11-30, 4.0 keşfinde eklendi):** en küçük program bile (`print("hi")`) ~4100 satır IR'dır ve bunun ~3600 satırı
  prelude sınıf kodudur (Exception hiyerarşisinin `__init__/__str__/release/eq/trace/gc_free`'si, dispatch tabloları, `List_str_release`). Modül düzeyi bayt-aynılık
  bu yüzden sınıf düzeni + deyim + çağrı + kayıt dilimleri (≈4.6) bitmeden ölçülemez. Karar: üretim K3 gibi kalır (modül bütünüyle düşer, karışık çıktı yok);
  ölçüm ayrıca `cg-diff ir|snap --per-fn` ile İŞLEV DÜZEYİNDE yapılır — Nox'un ürettiği her işlev Zig'deki aynı adlı işlevle karşılaştırılır, modül geneli
  sayaçlı dize sembolleri (`$strN`/`$fmt_litN`) tanımlarının içeriğine normalleştirilir (geçici/etiket sayaçları zaten işlev başına sıfırlanır); sabit biçim
  başlığı ve LLVM `declare` satırları ayrıca karşılaştırılır. Dilim kapıları işlev düzeyinde (`fn_diff=0`), modül bayt-paritesi ≈4.6'dan itibaren kapıdır.

## 3. Araçlar (4.0'da, kod taşımadan ÖNCE)

- `noxc-nightly cg-diff ir [--backend qbe|llvm] [--summary|--list|--dump-dir D] [hedef bayrakları] <dosya...>`: aynı program için Zig hattı IR'ı ile
  `--checker nox --codegen nox` IR'ını bayt-bayt karşılaştırır; `unsupported/why` sayaçları (Aşama 3 `ck-diff` ile aynı sözleşme ve çıktı biçimi).
- `cg-diff explain`: ASAP/ARC karar raporu paritesi.
- `cg-diff snap`: `tests/golden/ir_snapshots/**/*.ssa` ile doğrudan karşılaştırma (Zig'i çalıştırmadan, hızlı).
- `scripts/cg_regress.sh` (`ck_regress.sh` kopyası: paralel, `--quick`, `unsupported>0` = hata yalnız kapanış diliminden sonra) + ekosistem taraması
  betiği (`ECO_SKIP` desteği; ağır paket atlas sona).
- Mutasyon yöntemi (Aşama 3'teki gibi): her dilim sonunda 8–12 elle mutant; yakalanmayan = fixture eksik.

## 4. Dilimler (sıra bağımlılığa göre; her dilim = bir sürüm, `cg-diff` 0 fark + regress + test-fast + precheck)

| Dilim | İçerik (Zig kaynağı) | Kabaca satır | Çıkış kapısı |
|---|---|---|---|
| **[x] 4.0** Altyapı (v2.2.119) | `--codegen` bayrağı, `cg-diff` araçları, Nox codegen iskeleti (boş modül → Zig ile aynı başlık/veri bölümleri), düşüş/`why` mekanizması | — | (K7) sabit biçim başlığı + boş/`print` programlarının `$main`'i işlev düzeyinde aynı, iki backend |
| **4.1** Dikiş + metin (**[x] 4.1a dikiş v2.2.121**; **[x] 4.1b skaler ifadeler v2.2.122** — `mod_cache` 4.3'e, `mangleNonAsciiSymbols` 4.6'ya kaydırıldı) | `qbe_emit` (395), `llvm_emit` (1174), `codegen.zig` çekirdeği (temp/etiket sayaçları, `mod_cache`, sabit dizgeler, `internFmtString`) | ~2.5k | skaler aritmetik/print fixture'ları iki backend |
| **4.2** Tip düzeni (**[x] 4.2a düzen + release/vtable/dispatch v2.2.123**; **[x] 4.2b trace/gc_free + jenerik/nitelikli sınıf tipi v2.2.124**; **[x] 4.2c eq + MI v2.2.125** — 4.2 tamam) | `types` (622), `abi` (362), `layout` (1651), `mi_layout` (242), `reserved_symbols` (131) | ~3k | sınıf/list/dict/str düzeni, vtable, MI düzeni golden'ları |
| **4.3** Deyim/ifade (**[x] 4.3a skaler yereller + kontrol akışı v2.2.126**; **[x] 4.3b str/f-string/`==` v2.2.127**; 4.3c indeks/dilim/`in`/daraltma) | `stmt` (1381), `expr` (2937), `dict_inline` (125); Optional daraltma/unbox (`narrowed_unbox`, `top_guards`) | ~4.4k | kontrol akışı, kısa devre, indeks/dilim, f-string korpusu |
| **4.4** Çağrılar + sahiplik (**[x] 4.4b-1 str yerelleri + Zig `vars` eklenme sırası v2.2.128; [x] 4.4a-1 çağrı analizleri + `cg-diff analysis` v2.2.129; [x] 4.4a-2 `$main` işlev/extern çağrıları + istisna denetimi v2.2.130; [x] 4.4a-3 GG.2 satır içi açma v2.2.131; [x] 4.4b-2a kurucu + sınıf yerelleri + alan okuma v2.2.132; [x] 4.4b-2b metod çağrıları v2.2.133; [x] 4.4b-2c liste değişmez + yerelleri v2.2.134; [x] 4.4c-1 parametre kaçış analizi v2.2.135; [x] 4.4c-2 yerel tahsis kararları + explain v2.2.136; [x] 4.4c-3 `$main` yığın/arena terfisi + derive satır paritesi v2.2.137; [x] 4.4b-2d-1 liste indeks okuma + `append` v2.2.138; [x] 4.4b-2d-2 döngü içi indeks (eleme/kanıt/satır taşıma) + alan/dar `append` v2.2.139; [x] 4.4b-2d-3a sözlük değişmez/yerelleri + `d[k]` + `len(d)` v2.2.140; [x] 4.4b-2d-3b str `len`/`s[i]`/döngü str önbelleği/`s[i] == "c"` v2.2.141; [x] 4.4b-2d-3c tüketen klonlar (`func_consumed`/`init_consumed`) v2.2.142; [x] 4.4b-2d-3d str metodları v2.2.144; [x] 4.4b-2d-3e `d[k] = v` + `in` v2.2.145; [x] 4.4b-2d-3f `xs[i] = v` + liste metodları v2.2.146; [x] tur: sözlük metodları + `del` + sınıf/liste eşitliği + genel `print` v2.2.147; [x] tur: `for x in xs` + yapısal `print` v2.2.148; [x] yığın tipli satır içi açma v2.2.149 (GG.16 hariç)**) | `calls` (3380), `ownership.zig` (1087), `local_escape` (801), `optimizations` (1763), `ownership/analysis.zig` (905) | ~7.9k | ASAP/ARC `explain` paritesi + sızıntı/çift-serbest testleri; en riskli dilim — kendi içinde 4.4a (çağrı kuralları) / 4.4b (retain/release) / 4.4c (escape + arena/yığın terfisi) / 4.4d (optimizasyonlar) |
| **4.5** İstisna/temizlik (**[x] `$main` `raise` + `try/except/finally` v2.2.150; [x] alt sınıflı `except` v2.2.151; açık: `with`, `defer`, işlev gövdeleri**) | `exceptions` (1269): error-union zinciri, `finally`/`with`/`defer`, ASAP kapsam çıkışı paylaşımı (İlke #3: unwind yok) | ~1.3k | başarı+hata+finally golden'ları |
| **4.6** Kayıt/modül (**[x] 4.6a `$main` modül globalleri + `obj.alan = v` v2.2.159; [x] 4.6b globals sentetikleri + Zig `module_globals` bildirim sırası v2.2.162; [x] 4.6c üst düzey işlev gövdeleri v2.2.163; [x] 4.6d metod gövdeleri v2.2.164; [x] 4.6e tüketen klonlar v2.2.165; [x] tur A (alan türleri, `int`/`float`, `extern` yığın argümanları, dekoratörler, GG.12/takma ad ödünç yerelleri) v2.2.166; [x] tur B (async def, kapanışlar/lambdalar, `defer`) v2.2.167; [x] tur C (dilimler, kutulu Optional daraltma, sabit genişlikli tamsayılar, işlev içi `spawn`, üçlü ifade, işlev değeri, `super()`) v2.2.168; [x] tur D (paylaşılan globals sınıflandırıcısı, yönlendirilmiş liste/`str`/sözlük, sahipli sözlük okuma, sınır geçişi yayımlama, `pinned`/`shared_block`) v2.2.169; [x] tur E (dinamik paylaşım bariyerleri `dyn_share`, generic sınıf kurucusu, işlev tipli alan çağrısı) v2.2.170; [x] tur F (kavramalar, `__nox_hash`/`__nox_bind_method`, generic işlev çağrısı, TaskLocal, kilitli `xs[i] = v`/`del`) v2.2.171; [x] tur G (yansıma şablonu, `__fnval` trampolinleri, `rw_stmt`, kilitli `sort`/`pop()`) v2.2.172; [x] tur H (dekoratörlü yansıma + `nox.reflect` meta tabloları) v2.2.173; [x] tur I (`spawn_wrap_*`, kapanış satır içi açma/listeleri, `[None]` hücresi, `__nox_reflect_*` yerleşikleri, `@ffi.callback` + `__cbtramp`/`__clotramp`, derin eşitlik, `sizeof`) v2.2.174; [x] tur J (`lowlevel`, `with`, iş parçacıkları, `pool_run`/http sarmalayıcıları, kilitli liste metodları, değerlendirme sırası — korpus eksik 0, `unsupported` 0) v2.2.175**; açık: kitaplık/`--selfhost-obj` girişleri) | `registration` (2900): işlev/sınıf/metot kaydı, `genMain`/`genMainAsync`, dispatch tablosu; `globals` (214), `shared_globals` (630), `dyn_share` (600) | ~4.3k | çok modüllü (`ck_multimod`), M:N paylaşılan globals golden'ları |
| **4.7** Kapanış/async (**[x] 4.7a eşzamansız `$main` + `spawn`/`await`/`Channel` v2.2.160; [x] 4.7b async + skaler/`str`/tutamaç globalleri v2.2.161**; açık: yönlendirilmiş/paylaşılan yığın globalleri, dinamik sınır geçişi, `ThreadChannel`/`join`/`TaskLocal`, kapanışlar, jeneratörler) | `closures` (509), `async_thread` (1249): fiber/spawn/Channel/thread, jeneratör durum makineleri | ~1.8k | async/spawn/thread korpusu (iki backend) |
| **4.8** Satır içi açma | `inlining` (1806), tüketen sözleşme klonları, `ref_params` | ~1.8k | inline golden'ları + perf karşılaştırması |
| **4.9** Ara kodlar (**[x] 4.9a kütüphane kipleri (`library_mode`/`lib_split`), M:N dışı `thread.start`/`serve_multicore`, kendi kendini derleme sabit noktası v2.2.177**; [x] 4.9b `--host-abi` (`host_abi.zig` + `collectHostExports` Nox'ta) v2.2.178 — 4.9 TAMAM) | `http_intrinsics` (1453), `decorators` (636), `ffi_callback` (186), `host_abi` (562; UR-015 bariyerli sarmalayıcılar dahil) | ~2.8k | http/router/FFI/host-abi C testleri ALL OK |
| **4.10** Hedefler (**[x] 4.10a `-g` v2.2.179; [x] 4.10b çapraz hedef üçlüsü (masaüstü + mobil) v2.2.180; [x] 4.10c wasm + freestanding v2.2.181** — 4.10 TAMAM) | `wasm_abi_table` (813), freestanding/mobil/wasm/Windows dalları (dosyalara dağılmış) | ~0.8k+ | `cg-diff` hedef matrisi (`ck_target` + golden), Windows çapraz bağlama |
| **4.11** Kapanış (**[x] 4.11a üretim kipi `--codegen nox` düşüşsüz + [x] 4.11b tam modül bayt paritesi (öğe sırası, sabit numaraları, declare sırası) v2.2.176** — korpus 1270/1270 modül, 675 golden program uçtan uca aynı; [x] ekosistem korpusu `nox-packages` 1020/1020 iki backend v2.2.182 (`scripts/cg_eco.sh`); hedef kapıları 4.10'da kapandı — 4.11 TAMAM) | tüm `unsupported` kapıları kaldırılır; tam korpus + ekosistem iki backend 0 fark; mutasyon turu | — | `cg_regress` `unsupported=0` |
| **4.12** Perf (**[x] v2.2.183**: kod üretimi QBE 1.74×, LLVM 1.90×, selfhost 1.67×; RSS eşit) | derleme süresi/bellek ölçümü (ReleaseFast), sıcak yol iyileştirmeleri | — | ≤ 2× Zig |
| **4.13** Belge (**[x] v2.2.184**: `noxc-nightly` varsayılan `--codegen nox`, kullanıcı kararı 2026-12-04 — **Aşama 4 TAMAM**) | spec bölümleri, CHANGELOG, devir notu, `--codegen nox` varsayılan yapma kararı (ayrı kullanıcı kararı) | — | — |

Toplam taşınacak: ~32.4k Zig satırı → tahmini ~40–45k Nox satırı (Aşama 3 oranı: checker ~17k Zig → 18.1k Nox).

## 5. Riskler ve önlemler

- **Bayt-paritesi kırılganlığı** (sayaç/hash sırası): Aşama 3'te görülen `StringHashMap` yineleme sırası ve kapasite bağımlılıkları (`self.vars`, `clearRetainingCapacity`)
  codegen'de de var. Önlem: Zig tarafında sıraya bağlı yerler önce DETERMİNİSTİK yapılır (ekleme sıralı harita) — her biri Zig'de ayrı küçük düzeltme +
  golden snapshot güncellemesi YOK (çıktı aynı kalmalı; değişirse snapshot'lar bilinçli yenilenir, kullanıcıya bildirilir).
- **Sahiplik kararları** (4.4): yanlış "güvenli" ASAP kararı = use-after-free. Önlem: `explain` paritesi + DebugAllocator `.safety` + sızıntı testleri her dilimde.
- **Nox dilinin kendi sınırları**: codegen'in ihtiyaç duyduğu bir dil özelliği eksikse önce Zig'de eklenir (ayrı sürüm), sonra kullanılır (plan ilkesi).
- **Süre/bellek**: Nox derleyicisi Debug runtime'da yavaş ölçülür; perf kararları yalnız ReleaseFast ölçümüyle.
- **Bağlam taşması**: her dilim kendi oturumunda; devir notu (`project/selfhost-typecheck-devir-notu-2026-11-26.md` benzeri `project/selfhost-codegen-devir-notu.md`) her sürümde güncellenir.

## 6. Her dilimin iş akışı (değişmez)

1. graphify ile Zig dosyasının yapısı (`graphify explain/query`), dar `Read`.
2. Nox'a taşı (`selfhost/codegen*.nox.in` + `scripts/gen_selfhost_*.py`; üretilen `.nox` elle düzenlenmez).
3. `cg-diff` ile hedef fixture'larda 0 fark; mutasyon turu.
4. `sh scripts/cg_regress.sh --quick` → yayın öncesi tam; `sh scripts/test-fast.sh` 1 kez (VERDICT/`error: '` = 0); `PYTHON=/tmp/dv/bin/python sh scripts/precheck.sh`.
5. CHANGELOG + spec + plan kutusu `[x]` + devir notu; `build.zig.zon` patch bump; `sh scripts/graphify_refresh.sh --wait`; açık yollarla commit + tag + push (kalıcı yetki).
