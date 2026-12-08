# Kod üreteci darboğaz planı (2026-12-08)

Kaynak: `project/runtime-darbogaz-plani-2026-12-08.md` §3 ve `nox-perf-suite` (v2.2.204/206 ölçümleri). Runtime planı v2.2.206'da kapandı; bu plan kod üreteci tarafıdır ve tek toplu sürümde yayınlanır (kullanıcı kararı, 2026-12-08).

## 1. Karar: (b) yalnız Nox kod üreteci + dar parite gevşetmesi (kullanıcı, 2026-12-08)

- İyileştirmeler yalnız `selfhost/codegen.nox.in`e yazılır. Zig kod üreteci (`compiler/codegen_qbe/`) değişmez ve kahin olarak kalır (Aşama 6–7'ye kadar).
- **Parite kipi (bayrak biti 32):** Nox kod üretecinde bu plandaki her iyileştirme `cg.parity` yanlışken uygulanır. Parite kipinde çıktı Zig ile bayt-birebir kalır (eski kapı aynen).
  - `cg-diff` (dolayısıyla `cg_regress.sh`) her zaman parite kipindedir.
  - `build`/`run` (`noxc-nightly`, `noxc-nox`) `NOX_CG_PARITY=1` ortam değişkeniyle parite kipine geçer; `cli_diff.py`/`cli_mutants.py` bunu kurar (sürücü davranışı sha256 ile Zig'e karşı karşılaştırılmaya devam eder).
- **Davranış kapısı (iyileştirmeler açık):** `cg_e2e.py` (golden `codegen_cases` + `ownership_cases`, iki backend) çıkış kodu + stdout Zig derlemesiyle aynı olmalı; her iyileştirme için ayrıca hedefli golden program.
- Sonuç: Kurulu `noxc` (Zig) bu sürümde hızlanmaz; kazanç `noxc-nightly`/`noxc-nox` derlemelerindedir ve Aşama 6'da `noxc-nox` devraldığında kullanıcıya ulaşır. Ölçüm `noxc-nightly build` (varsayılan Nox kod üreteci) ile yapılır.

## 2. Maddeler

Ölçüm: perf süiti `noxc` yerine `noxc-nightly` ile (PATH'te `noxc` adlı bir sarmalayıcı); öncesi = parite kipi (`NOX_CG_PARITY=1`, Zig ile aynı IR).

| # | Madde | Vaka (v2.2.204, LLVM ms / C) | Durum |
|---|---|---|---|
| C1 | `x ** 0.5` → `sqrt` | `nbody_500k` 5,3× | **bitti:** LLVM 49,6 → 21,1, QBE 63,6 → 31,8 (C 17,2); golden `pow_half_sqrt` |
| C2 | `for ch in s`: tam liste tahsisi yerine dizin döngüsü | `str_iter_ascii_2m` 17,4×, `str_index_ascii_2m` 3,7× | **bitti:** ASCII dizede `nox_str_chars` listesi kurulmaz, bayt yürünür + `nox_ascii_chars` (aynı sabit işaretçiler); dize sahipli gizli yerelde canlı. 10k×2000: LLVM 40 → 10 ms, QBE 54 → 19 ms (C 4); golden `str_iter_ascii` (sızıntısız) |
| C3 | Çağrı sonrası `nox_exception_pending` harici çağrısı | `bytes_buffer_ops_2m` 5,4× (R8) | **ölçüldü, değişiklik yok:** Nox kod üreteci istisna denetimini zaten sıcak bloktan satır içi okur (harici çağrı yalnız fiber bayrağı açıkken). 20M işlem: LLVM 48 ms, QBE 124 ms, C 26 ms (süitteki 5,4× eski Zig kod üretecine ait). Kalan fark `Span.get`'in (gövdesinde `raise` var) satır içine alınmaması; `inlinehint` denemesi ölçülebilir kazanç vermedi. QBE'nin farkı satır içi alma yokluğu → kod üretecinde küçük yöntem satır içi alma geçişi ayrı iş olarak C8'e |
| C4 | `str +` birleştirme | `str_concat_plus_1m` 11,8× (R9) | **bitti:** `s = s + "lit"` (≤16 bayt ASCII değişmez) için `nox_str_append`in yerinde-ekleme dalı satır içi: ASCII + `cap_exp` != 0 (havuz dışı büyük blok) + tek sahip (acquire) + kapasite yetiyorsa bayt+NUL yazılır, başlık uzunluğu artar; diğerleri çağrı (wasm/freestanding/QBE M:N hariç). 10M ekleme: LLVM 43 → 14 ms, QBE 30 → 13 ms; golden `str_append_lit_inline` (sızıntısız) |
| C5 | `d[k]` okuması: `contains` + `get` çift çağrısı → tek çağrı | `arc_tax_dict_obj_lookup_5m` 8,9×, M:N paylaşılan sözlük (R3) | **bitti:** profil: ikinci yoklama zaten önbellekten isabet ediyordu, süre `nox_dict_contains` çağrısındaydı (~%80). `int` anahtarlı, paylaşılmayan, indeksi kurulmuş sözlükte indeks tablosu satır içi yoklanır (karma `emit_inline_int_hash`, isabette `last_idx` yazılır); diğerleri çağrı. Yeni ABI sabitleri `DICT_INDEX_SLOTS_OFF`/`DICT_INDEX_BUILT_OFF` (`dict.zig` comptime denetimli). 5M arama: LLVM 35 → 14 ms, QBE 44 → 27 ms (C dizi ~4); golden `dict_int_index_probe` (sızıntısız) |
| C6 | Tek iş parçacıklı programda atomik RC | `arc_tax_swap_storm_10m` 13,6× | **bitti (v2.2.208, kullanıcı kararı: derleme zamanı seçimi):** QBE'nin mevcut atomik-olmayan RC koşulu (async/spawn/Channel/`nox.thread`/`nox.http.serve`/havuz yok) LLVM'e uygulandı; ek olarak yalnız barındırılan, kütüphane olmayan, wasm olmayan hedefte. Tek değişiklik noktası `atomic_rc`; runtime RC yolları atomik kalır. 10M takas: LLVM 63–68 → 37 ms; golden `rc_single_thread` |
| C7 | Sınır denetimi / döngü sürümleme | `simd_saxpy_f64_1m` 3,5×, `simd_u8_buffer_xor_1m` 24,5× | **bitti (v2.2.208, kullanıcı kararı: döngü sürümleme):** `while i < B` (B değişmez/değişmeyen skaler/`len(X)`, gövde `i = i + 1` ile biter); gövdede yalnız skaler yereller + skaler elemanlı yerel listeler, saf dönüşüm yerleşikleri dışında çağrı, iç döngü/def/try/raise/return yok (kullanıcı kodu çalışamaz, uzunluk değişemez). Döngü öncesi `i >= 0` ve her `L[i]` için `B <= len(L)` → denetimsiz kopya, aksi halde bugünkü gövde. saxpy 20×1M: LLVM 12 → 6 ms (C 4), QBE 16 → 13 ms; doğrudan `list[u8]` XOR zaten C düzeyinde. `Buffer` yöntemleri üzerinden XOR değişmedi (gövdede yöntem çağrısı; küçük yöntem satır içi alma C8'de); golden `loop_version_bounds` |
| C8 | `lambda_higher_order_5m` 6,3×, `enum_payload_match_5m` 6,2×, `frequent_raise_catch_500k` 5,9× | | **lambda bitti (v2.2.209):** işlev içi yakalamasız kapanış (lambda/iç `def`/yakalamasız `defer`) her kurulumda `nox_rc_alloc` yerine modül düzeyi statik, sabitlenmiş blok (`<ad>__sclo`, `__fnval_static` düzeni) + dengeli retain; üst düzey lambdalar zaten `__fnval_static`ti. 5M: LLVM 20–40 → 7–8 ms, QBE 27–53 → 14 ms; golden `static_closure_nocapture`. **enum ve raise ölçüldü, değişiklik yok:** enum kurucu zaten satır içi serbest-liste tahsisi (5M: LLVM 9 ms ≈ 1,8 ns/yineleme, QBE 20 ms = satır içi alma yokluğu); raise/catch 500k 2 ms (süitteki oran eski Zig kod üretecine ait). **Açık (C8b):** QBE'de küçük yöntem satır içi alma geçişi (`Buffer`/`Span`); ayrı tasarım işi |
| C9 | LLVM < QBE anomalisi `inv_phase3_intersect_5k` (106,8 vs 46,5) | **ölçüldü, Nox kusuru değil:** clang -O2 iç döngüyü dalsız `csel/cinc` zincirine çeviriyor (sonraki yükleme önceki karşılaştırmaya bağlı → seri gecikme); aynı algoritmanın C sürümü de clang -O2 ile aynı hızda (92–114 ms vs Nox LLVM 98–135, QBE 46–80). Dallı kod bu veri deseninde tahminle kazanıyor | |

Sıra: altyapı (parite kipi) → C1 → C2 → C5 → C3 → C4 → C6 → C7 → C8/C9. Her madde: profil → Nox kod üretecinde iyileştirme (parite kipinde kapalı) → hedefli golden + `cg_e2e` iki backend → süit vakası öncesi/sonrası (C sütunu) → `cg_regress --quick` (parite) → sonraki madde. Dil davranışını değiştiren hiçbir dönüşüm yapılmaz (ör. `** 0.5` yalnız `float` tabanda ve negatif/NaN/-0 durumları `pow` ile aynı sonuç verdiği kanıtlanırsa).

## 3. Kapılar (sürüm öncesi)

- `cg_regress.sh` (parite, iki backend), `cg_e2e.py` (iki backend, iyileştirmeler açık), `cli_diff.py` (parite), test-fast, `benchmarks/gate.py --check`, precheck.
- Bellek: iyileştirilen yollar için sızıntı testi (NOXRC alloc == free).
