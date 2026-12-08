# Runtime/stdlib darboğaz planı (2026-12-08)

Kaynak: repo dışındaki `nox-perf-suite` (22 süit, 233 vaka; Apple M4). Ölçüm v2.2.204 ReleaseFast `zig-out/bin/noxc` ile, Nox LLVM/QBE + C (`clang -O3`); ham veri `nox-perf-suite/results/raw_results_2.2.204.json`. Karşılaştırma tabanı `raw_results_2.2.174.json` ve `BOTTLENECK_REPORT_2.2.174.md`.

Sıra (kullanıcı kararı, 2026-12-08):
1. Bu plan: runtime/stdlib darboğazları. Selfhost'tan bağımsızdır, tek uygulaması Zig runtime'dadır.
2. Selfhost aşama aşama hız/RSS fazı (lexer, parser, biçimlendirici, tip denetleyici, kod üreteci; hedef Nox/Zig ≤ 1×) ve kod üreteci darboğazları (aşağıda §3).
3. Aşama 6–7.

## 1. Genel durum (2.2.174 → 2.2.204)

| Ölçüt | 2.2.174 | 2.2.204 |
|---|---:|---:|
| Nox LLVM / C (geo) | 1,92× | 1,89× |
| Nox QBE / C (geo) | 2,44× | 2,38× |
| Nox LLVM hız değişimi (geo, 232 vaka) | — | 1,009× |

Aradaki sürümler selfhost işiydi; runtime maddeleri yerinde duruyor.

## 2. Runtime/stdlib maddeleri (bu planın kapsamı)

Her madde: ölç (süit vakası + kök neden profili) → düzelt (Zig runtime/stdlib) → birim/golden test → süit vakasını tekrar koş → `benchmarks/gate.py --check` → test-fast → sürüm. Bir madde dil davranışını veya ABI'yi değiştiriyorsa önce sorulur (AGENTS §16).

| # | Madde | Vaka (2.2.204, ms) | Referans | Not |
|---|---|---|---|---|
| R1 | Fiber spawn/join | `fiber_spawn_join_50k` LLVM 68,7 | Go 5,13 (13,4×) | Yığın tahsisi/havuzu, zamanlayıcı kuyruğu. 2.2.174'te 2,2× iyileşmişti. |
| R2 | `fs_stream_32mb` | LLVM 45,8 / QBE 23,7 | QBE 2.2.137'de 10,4 idi; Python 39,6 | 2.2.174'te LLVM'de 4,85× regresyon; QBE de 14,9 → 23,7 kötüleşti. Önce kök neden (okuma parça boyutu / `str` birleştirme). |
| R3 | M:N paylaşılan salt-okunur erişim | `mn_shared_list_obj` w1 82,7 → w10 269,5; `mn_shared_dict_read` w1 213,8 → w10 311,8 | — | Okumada kilit + atomik ARC cache-line çekişmesi. Bellek modeline değebilir → tasarım önce sorulur. |
| R4 | Döngü-yetenekli nesne kayıt maliyeti | `arc_tax_cyclic_capable_obj_2m` 17,0 vs döngüsüz 5,5 (3,1×) | — | Döngü çözücü olası-kök kaydı. Katman 3 heuristiği (AGENTS §8). |
| R5 | `gc_real_cycle_live_10000_gc1` | LLVM 48,0 → 68,3, QBE 55,3 → 79,0 | 2.2.174 | Yeni fark; önce gürültü mü diye tekrar ölç, gerçekse kök neden. |
| R6 | `nox.crypto` AEAD bytes yolu | `crypto_aead_bytes_5k` 66,9 vs hex 33,0 | hex yolu | Buffer yolu hex'ten 2× yavaş: gereksiz kopya/dönüşüm. |
| R7 | `nox.bigint` `mul_add` | `bigint_mul_add_50k` 5,87 | Python 1,87 | Küçük-sayı hızlı yolu / yerinde toplama. |
| R8 | `bytes`/`Buffer` işlemleri | `bytes_buffer_ops_2m` LLVM 5,49 / QBE 9,95 | C 1,01 | Runtime çağrı maliyeti mi codegen mi, profil ayırır (codegen ise §3'e taşınır). |
| R9 | `str +` birleştirme | `str_concat_plus_1m` LLVM 3,53 | C 0,30 | Runtime `nox_str_concat` yolu; yerinde büyütme (tek sahip) runtime'da mı codegen'de mi, profil ayırır. Selfhost codegen'in de en sıcak noktası (`nox_str_concat_n`). |

**Kapandı (ölçümle, kod değişikliği yok):**
- **R2:** Süre dosya sisteminden geliyor. Ayrık ölçümde 32 MB yazma Nox 23–37 ms, C (`open`/`write` 64 KB) 19–40 ms; okuma Nox 2,2–5,3 ms, C 1,8–4,6 ms. Fark disk durumu kaynaklı (veri birimi %97 dolu); runtime regresyonu yok.
- **R5:** Gürültü. Süit 22 yeniden koşuldu: 47,2 ms (2.2.174: 48,0).
- **R1 (kısmen, v2.2.205):** Vaka biçimi Go'dan farklı: Nox'ta 49k fiber `send`de bloke olur, Go sürümü bloke olmaz. Aynı biçimler ölçüldü (50k görev, 20 tur, ReleaseFast):
  - Bloke olmadan `spawn` + `await`: Nox 4,7 ms, Go 5,1 ms (eşit).
  - Bloke eden desen (kanal kapasitesi 1024, alıcı sonda): Nox kararlı medyan 32 → 18,9 ms, Go 15,7 ms.
  - Düzeltme: `Scheduler.parked` ile `parkBegin`/`parkEnd`. Çapraz-işçi `markReady` artık yalnız hedef işçi boruda veya reaktörde bloke iken `write` yapıyor; önceden her çapraz uyandırmada bir sistem çağrısı vardı. Kayıp uyandırma `ready_lock` altında yeniden denetimle önleniyor; uyandırma sağlayıcısı (wasm) yolunda sinyal koşulsuz.
  - Süitin soğuk tek koşusunda 77 → 71 ms. Kalan fark ilk turdaki yığın sayfası maliyeti: Apple Silicon'da sayfa 16 KB, bloke olan her fiber en az bir sayfaya dokunuyor; 50k fiberde 849 MB tepe RSS.
  - **R1b `[K]` (kullanıcıya sorulacak):** Küçük ya da büyüyebilen fiber yığınları (Go 2 KB). Bellek modeli/ABI kararıdır; bu planda yapılmaz.

Öncelik (kalan): R9 → R6 → R7 → R4 → R8 → R3 (tasarım sorusu).

## 3. Kod üreteci maddeleri (selfhost hız fazına devredildi)

Aynı rapordan, bu planın DIŞINDA. Nox codegen varsayılan olduğu için (Aşama 4.13) IR paritesi kararı o fazın planında sorulacak: (a) Zig + Nox ikisinde birden, (b) yalnız Nox ve dar, belgelenmiş parite gevşetmesi.

- SIMD/sınır denetimi eleme: `simd_u8_buffer_xor_1m` 24,5×, `simd_saxpy_f64_1m` 3,5×.
- `for ch in s` tam liste tahsisi: `str_iter_ascii_2m` 17,4×; `str_index_ascii_2m` 3,7×.
- ARC retain/release (ödünç referans elemesi): `arc_tax_swap_storm_10m` 13,6×, `arc_tax_dict_obj_lookup_5m` 8,9×, `arc_tax_tree_walk_10m` 6,6×; ownership katman dağılımı (%85 ARC).
- `lambda_higher_order_5m` 6,3×, `enum_payload_match_5m` 6,2×, `frequent_raise_catch_500k` 5,9×.
- `** 0.5` → `pow` (`nbody_500k` 5,3×).
- LLVM < QBE anomalisi: `inv_phase3_intersect_5k` LLVM 106,8 vs QBE 46,5.
- `linked_list_churn` 3,8×, `macro_log_aggregator_100k` 4,7× (profil sonrası runtime/codegen ayrımı).

## 4. Kapılar

- Süit: ilgili vaka(lar) `python3 run_all.py --suite <nn> --langs nox_llvm,nox_qbe,c` (PATH'te ReleaseFast `zig-out/bin`), öncesi/sonrası tabloda.
- Repo: `benchmarks/gate.py --check`, test-fast, precheck; bellek değişikliğinde sızıntı + double-free + GPA safety (AGENTS §13).
- C sütunu her ölçümde (perf ölçütü C'dir).
