# Faz F — performans turu (plan ve durum)

Kaynaklar (kullanıcı, 2026-12-11): çerçeve belgeleri Atlas `docs/nox-performance-findings.md`, Cipher / Feather / Prism / Rune `docs/nox-hizlandirma.md`, Nova `NOX_SPEEDUP.md`,
Vela `nox-hizlandirma.md`; ölçüm paketi `~/Documents/nox-perf-suite` (22 süit, 112 program; C/Go/Rust/Python karşılıkları) + bu fazda eklenecek mikro-problar.

**Hedef (kullanıcı, 2026-12-11):** dil olgun; küçük darboğazlar da ciddiye alınır, **Nox LLVM / en iyi derlenen dil (C, Go, Rust) oranı her vakada 1'e yaklaşsın.**
Kural: C/Go/Rust karşılığı olan her vakada oran > 1.10 ise bir iş maddesidir; C karşılığı olmayan stdlib vakalarında Python'dan yavaş olan her vaka iş maddesidir.
QBE ikincil hedeftir (QBE/LLVM şimdi 1.22): bir madde LLVM'de kapanınca QBE'deki aynı vaka da ölçülür, 2×'in üstündeyse ayrı madde açılır.

Sürümleme: parti başına bir patch (F-ön → 2.9.1, F0–F6 → 2.9.2–2.9.8, FD1–FD3 → 2.9.9–2.9.11), faz sonu F7 ile **2.10.0**. F1 iki patch'e bölündü (2.9.3 + F1 devamı 2.9.4); sonraki partiler birer patch kayar (F2 → 2.9.5 ...). F4 de iki patch'e bölündü (2.9.7 + F4 devamı 2.9.8); 2.9.9 bir düzeltme sürümü oldu (`nonlocal` hücre adı çakışması); F5 → 2.9.10 (sentetik yerel adlarıyla birlikte), F6 → 2.9.11, FD1 ikiye bölündü (2.9.12 + FD1.3 2.9.13), FD2 üçe bölündü: 2.9.14 (`array`), 2.9.15 (`@value`, temsil A), 2.9.16 (SIMD); FD3 → 2.9.17. Her parti: perf paketi önce/sonra (`nox_llvm`+`nox_qbe`, ≥7 tekrar, medyan) + `scripts/test-fast.sh` + precheck.
Parti akışı (kullanıcı, 2026-12-11): sürüm gönderildikten sonra CI BEKLENMEZ. Sonraki partide test-fast'ten ÖNCE bir önceki sürümün CI/Release
sonucu kontrol edilir; kırmızı varsa önce o düzeltilir, sonra test-fast → precheck → sürüm.
Gerileme kapısı: partinin dokunmadığı vakalarda %5'ten fazla yavaşlama kabul edilmez (gürültü şüphesinde 9 tekrar).

## Taban çizgisi (v2.9.0, 2026-12-11, Apple M4, 5 tekrar medyan; `nox-perf-suite/results/raw_results_2.9.0.json`)

- Nox LLVM / C geometrik ortalama **1.62** (61 vaka); en iyi derlenen dile göre 85 vakanın **53'ü > 1.10**.
- Nox LLVM / Python **0.18**; QBE / LLVM **1.22**; 2.2.204'e göre LLVM **0.88×** (232 vaka, %12 hızlanma).
- Derleme: `large_5000.nox` `check` 23 ms, `build` LLVM 1.45 s, QBE 3.46 s.

## Doğrulama: belge bulguları 2.9.0'da

| Bulgu (kaynak) | 2.9.0 | Durum |
|---|---|---|
| Unicode `len(s)` O(N) (Rune 1) | 20k "é", 50k `len`: 808 ms (ASCII 19 µs) | açık |
| `self.f = self.f + s` O(N²) (Rune 2) | 20k ekleme 57 ms; yerelde 57 µs | açık |
| `regex` her çağrıda derleme (Rune 3) | 9 µs/çağrı, `compile` API yok | açık |
| Payload'suz enum 16 B ARC (Prism 4, Rune 4) | `explain`: `Dir, 16 bytes`, ARC | açık |
| Arena yalnız skaler listeler (Rune 5, Feather 3) | `explain` gerekçesi aynı | açık |
| `explain` skaler yereli ARC gösteriyor (Cipher 5.3) | `n: int`, `i: int` ARC listeleniyor | açık (rapor hatası) |
| `str_from_list` argümanı kaçıyor sayılıyor (Cipher 5) | `out` ARC | açık |
| Boş `{}` alanları erken tahsis (Cipher 6) | 2 boş dict alanlı nesne 200k: 2.6 ms; alansız 0.26 ms | açık |
| `Buffer(n)` append döngüsü, `fill`/`copy_from` döngü (Prism 1) | `buffer.nox:80-113` aynı; 4 MB 1.4 ms | açık |
| `mathx.floor/sqrt` dış çağrı (Prism 3) | `mathx.nox:41-48` extern; 5M `floor` 5.9 ms | açık |
| `zlib`/`gzip` `list[int]` (Nova 1) | API yalnız `list[int]` + `*_str` | açık |
| `bytes → str` köprüsü yok (Nova 2) | `str_from_bytes` yok | açık |
| `Pool` `connect_ip`/`ca_file` dışlıyor (Nova 3) | `http_client.zig:1018` aynı | açık |
| `aead_*_bytes` hex ara katmanı (Cipher 1) | `nox_crypto_aead_buf_raw` ile doğrudan | **kapalı** |
| `hmac_sha384/512`, ham bayt HMAC (Cipher 1) | yok | açık |
| `byte_slice`, `decode_url_strict`, `load_acquire/store_release` (Cipher 2-4) | yok | açık |
| `dict.copy`/`setdefault`/`get` (Nova 4, Atlas 2) | yerleşik var | **kapalı** (hız maddesi F2'de) |
| `list.with_capacity`/`filled` (Atlas 5, Prism 6) | yok | açık |
| `zstd.zig` yığın tamponu (Atlas 7) | heap'te | **kapalı** |
| `http.stream` `connect_ip`/`ca_file` (Nova 6) | v2.8.2 | **kapalı** |
| Nullable işlev tipi (Feather 8.2) | v2.8.1 | **kapalı** |
| Jenerik sınıfın facade'dan yeniden dışa aktarımı (Feather 8.1) | `unknown generic type: Model` | açık |
| Jenerik generator'da optional daraltma (Feather 8.3) | `is not None` ve `!= None` ikisi de `OptionalNotNarrowed` | açık |
| Varsayılan parametre olarak modül sabiti (Vela 7.3) | "only a constant literal" | açık (karar) |
| `noxc test` artımlı/paralel değil (Atlas 1, Rune 6, Vela 7) | dosya başına tüm-program önbelleği, sıralı | açık |
| Windows VEH debug istisnası (Vela 4) | VEH yalnız `STACK_OVERFLOW`, diğerleri `CONTINUE_SEARCH` | Windows'ta yeniden üretilecek |
| Gerileme 2.2.204 → 2.9.0 (bu faz) | 9 tekrarla doğrulandı | açık |

## F-ön — QBE doğruluğu (2.9.1) ✅

- [x] QBE 1.3 `phicopyref` hatası (`l` phi → `w` jnz argümanı; amd64'te sessiz yanlış koşul): kök neden, yama (`scripts/patch_qbe.py`), tüm QBE derlemeleri tek yoldan, `noxc` yamasız QBE'yi reddeder. Spesifikasyon §3.660.
- [ ] QBE arm64 uzun koşullu dal: ~1 MB'ı aşan fonksiyonda `b.cond` menzil dışı (assembler hatası, sessiz değil). F7'de ya QBE yaması (ters koşul + `b`) ya da codegen'de fonksiyon boyutu sınırı.

## F0 — gerilemeler ve doğruluk (2.9.2) ✅

Yöntem: 2.2.204 yayın arşivi (sha256 doğrulandı) ile güncel derleyici aynı makinede, iç içe sıralı ≥7 koşu, medyan
(`benchmarks/faz_f/compare.py`). Taban JSON'larındaki tek koşuluk farkların çoğu ölçüm gürültüsüydü.

- [x] F0.1 `enum_flat_match_10m` 5.6 → 7.7-8.8 ms: IR ve makine kodu komut komut aynıydı; döngü başlığı 64 baytlık sınırı aşıyordu
  (bağlama yerleşimi). Nox IR'ini derleyen her `clang` çağrısı `-falign-loops=32` alır → 5.5 ms (2.2.204 ile eşit). `03_abstractions`
  geometrik ortalaması %1.7 iyileşti, gerileyen vaka yok.
- [x] F0.2 `chan_fanout_fanin_200k`: gerileme YOK (15 koşu medyanı 6.39 → 5.36 ms, %16 daha hızlı); taban ölçümündeki 7.4-8.1 ms gürültü.
- [x] F0.3 `mn_shared_*`: kod üretiminde gerileme YOK. Tek iş parçacıklı eşi (`benchmarks/faz_f/dict_ro.nox`) 2.2.204'e göre global dict
  2.1×, yerel dict 2.7× hızlı. M:N `w1` farkları P/E çekirdek yerleşimi (aynı ikili w1'de %33 yavaş, w2'de %35 hızlı ölçüldü);
  `dict_iter_keys_500k` 1.04 → 1.01 ms. Kalan iş (F2/F5): `d[k]` iki arama yapıyor (`contains` + `get`), M:N ölçümü çekirdek
  yerleşimine duyarlı.
- [x] F0.4 `noxc explain`: skaler değer tipli yereller `allocation: none (scalar value)`; derleyici geçicileri (`__match_N`,
  `__enum_v`, `__nox_*`) listelenmez.
- [x] F0.5 Jenerik sınıf/işlevin facade'dan yeniden dışa aktarımı (`from facade import Model`, `facade.Model[int](...)`, takma adlar);
  jeneratörde (jenerik olsun olmasın) `x is not None` / `x != None` daraltması dal gövdesine ve `and`in sağ işlenenine ulaşır.
  Sorun jenerik değil, jeneratör hücre dönüşümüydü.
- [x] F0.6 `benchmarks/faz_f/compare.py` (iki noxc + C eşi, iç içe koşu, medyan, checksum denetimi) + problar.
- [x] Ek: `scripts/patch_qbe.py` Windows (cp1252) konsolunda Türkçe iletiyle çöküyordu → v2.9.1 CI/Release Windows QBE adımı düştü.

## F1 — dizeler (2.9.3 + 2.9.4) ✅

Vakalar: `str_iter_utf8_500k` 5.06, `str_iter_ascii_2m` 4.33, `str_index_ascii_2m` 3.65, `str_concat_plus_1m` 5.14, `str_small_arc_pass_5m` 1.57, `str_ops_large_text` 1.74, `bytes_buffer_ops_2m` 4.03; `macro_log_aggregator` 4.77 ve `macro_inverted_index` 5.48'in dize payı.
Problar: `benchmarks/faz_f/strings/` (C/Go/Rust eşleri). 2.9.3 sonrası Nox / en iyi: iter_ascii 1.26, iter_utf8 0.50, index_ascii 1.30 (Go'ya; C sabit bölen 2.48),
concat_plus 1.84, ops_large_text 1.00, small_arc_pass 1.50, bytes_buffer 3.00.

- [x] F1.1 `len(s)` O(1) (2.9.4): büyük dize dizin önbelleği, ABI değişmez (kullanıcı kararı B; 40 KB dizede 50 bin `len` 816 → 0.7 ms).
- [x] F1.2 Alan üzerinde ekleme: `o.f = o.f + ...` alanın referansı `nox_str_append`e devredilir (200k ekleme 1645 → 2 ms).
- [x] F1.3 `for ch in s`: ASCII bayt yolu + UTF-8 ileri imleç, `ch == "x"` tamsayı karşılaştırması, `ch` ölü ise karakter listesi yok. `s[i]`: negatif olmama kanıtıyla normalleştirme elenir.
- [x] F1.4 `s = s + "lit"` döngüde başlık/kapasite gölgesi (0.55 ms; kalan fark: her eklemede kapasite denetimi + NUL yazımı). `a + b + c` zinciri zaten `concat_n` (literal içeren).
- [x] F1.5 Kısa dize ARC trafiği (2.9.4): değişmeze bağlı, yeniden bağlanmayan yerel sabitlenir (`str_small_arc_pass` 1.50 → 1.01).
  Yapılan: `raise Yerleşik("sabit")` soğuk yardımcıya + C8b satır içi açmada kabul (`Span.get` açılıyor; 3.5 → 3.0 ms). Kalan (F4'e): iç içe açma (`Span.get` → `Buffer.get`), `buf.len()` bölen kanıtı; `concat_plus` 1.81 (ekleme başına kapasite denetimi + NUL).
- [x] F1.6 (2.9.4) `nox.strings.byte_slice`, `index_of_byte`, `index_of_any_byte`, `has_ctl`, `is_ascii_token` (`memchr`/SIMD; 1.95 MB satır sayımı 5.9 → 0.4 ms).
  Yapılan: `fastIndexOf` ilk+son bayt SIMD süzgeci (`replace` 5 → 0.9 ms), `upper`/`lower` ASCII işareti.

## F2 — koleksiyonlar (2.9.5) ✅

Vakalar: `dict_int_hot_cache_2m` 2.29, `dict_int_random_2m` 1.55, `dict_int_miss_heavy_2m` 1.41, `list_append_int_5m` 1.81, `list_index_rw_10m` 1.54, `list_sort_int_500k` 1.33, `arc_tax_dict_obj_lookup_5m` 3.83; Python'dan yavaş: `set_union_inter_50k_x5` 2.46×Py, `list_pop0_20k` ≈ Py.
Kapanış (Nox / en iyi derlenen): hot_cache 1.38, random 1.28, miss_heavy 1.52, tombstone 1.17, dict_str 1.07, list_append 1.72, list_index_rw 1.23, sort_int 1.34; set_union_inter 1.3×Py, dict_comprehension 0.74×Py. Ayrıntı: spesifikasyon §3.664.

- [x] F2.1 `if k in d: ... d[k] ... else: d[k] = v` tek aramaya kaynaşır (`dict_entry_find` + `nox_dict_insert_absent`); tek başına `d[k]` tek arama. `lang_perf` `dict_int_1.5M` 14.1 → 11.1 ms (oran 3.3, taban 4.26).
- [x] F2.2 Dict kavraması `range` sayısına göre ön boyutlanır (`nox_dict_reserve`; 16.6 → 10.8 ms). "Boş `{}` tembel tahsis" gereksiz çıktı: boş `Dict` tampon tahsis etmiyor.
- [ ] F2.3 → F4'e: `append` döngü kodu C ile aynı; fark ilk dokunma sayfa hataları ve büyümede kopya. macOS `vm_copy` denendi (C'de 3.0 → 1.7 ms) ama paket yerel listeyi arenada büyütüyor, kazanç ölçülmedi, geri alındı.
- [ ] F2.4 → F3.1 ile: `list_index_rw` döngüsünde veri göstericisi her yinelemede yeniden yükleniyor (`inttoptr` + depo); sıralama MSD radix (tahsissiz), Rust `sort_unstable` 1.34×.
- [x] F2.5 `Set.union`/`intersection` toplu yol (11.2 → 5.6 ms). `list.swap_remove`/`retain`, `Deque` → F4.

## F3 — sayısal kod üretimi (2.9.6) ✅

Vakalar: `simd_u8_buffer_xor_1m` 6.82, `matmul_2d_128` 2.40, `nbody_500k` 2.25, `simd_saxpy_f64_1m` 1.63, `sieve_4m` 1.53, `simd_dot_f64_1m` 1.36, `quicksort_500k` 1.28, `loop_signed_mod_div` 1.26, `matmul_1d_128` 1.22, `simd_vec_add_f64_1m` 1.17.

Kapanış (Nox / en iyi derlenen): `simd_u8_buffer_xor_1m` 0.99, `simd_saxpy_f64_1m` 0.99, `simd_dot_f64_1m` 1.01, `simd_vec_add_f64_1m` 0.92, `loop_signed_mod_div` 1.09, `fib_rec_35` 1.14, `quicksort_500k` 1.18, `matmul_1d_128` 1.19 (C'ye 0.97; Rust 0.92), `sieve_4m` 1.46, `nbody_500k` 1.64, `matmul_2d_128` 2.15. Ayrıntı: spesifikasyon §3.665.

- [x] F3.1 Döngü sürümleme genişledi: erişimci metot (`b.get(i)`/`b.set(i, v)`, gövdesi tek `self.F[p]`), satır listesi (`a[i][k]`, değişmeyen satır `a[r][k]`), döngüde değişmeyen indeks (`L[r]`), yığın/arena yerel listeleri. Ön denetim döngü öncesi tek kez; tutmazsa yavaş kopya.
- [x] F3.3 Vektörleştirme engelleri: liste eleman adresi `getelementptr` (LLVM `add`+`inttoptr`ta bellek bağımlılığını çözemiyordu), sınıf alanı okumalarına ayrı TBAA etiketi (`nox.obj.field`; i8 eleman yazımı alan yüklemesini her yinelemede yeniden yükletiyordu). `simd_u8_buffer_xor_1m` 6.69 → 0.99.
- [x] F3.5 (kısmi) Tabanlı `%` sonucu için `llvm.assume(r <u bölen)`: ardından gelen `if r < 0` denetimi silinir (`loop_signed_mod_div` 1.31 → 1.09). `popcount/ctz/clz` → F7.
- [x] İşlev başları 16 bayta hizalı (`align 16`; arm64 varsayılanı 4): `fib_rec_35` 1.24 → 1.14.
- [x] F3.4 `sqrt` zaten `fsqrt`e iniyor (LLVM libm tanıması); başka intrinsik gerekmedi.
- [ ] F3.2 → F4.8: `sieve_4m` adımlı iç döngü (`sj += si`) sürümlenmiyor, negatif indeks düzeltmesi kalıyor; fark çoğunlukla bellek.
- [ ] F3.6 → tasarım notu: `matmul_2d_128` yapısal — Nox satırı ayrı başlığa işaretçi (satır başına ek bağımlı yükleme), Rust `Vec<Vec>`'te başlık dış tamponda gömülü, C düz dizi. Döngü kodu Rust ile aynı biçimde. `nbody_500k`: Rust sabit boyutlu dizileri açıyor; Nox'ta depo/yükleme takma adı kalıyor.

## F4 — ARC, sahiplik ve soyutlamalar (2.9.7 birinci kısım, 2.9.8 devamı; kalanlar F4.x olarak açık)

Vakalar: `arc_tax_swap_storm_10m` 8.83, `arc_tax_tree_walk_10m` 5.69, `enum_payload_match_5m` 5.25, `closure_nonlocal_3m` 4.46, `linked_list_churn` 3.84, `lambda_higher_order_5m` 2.87, `arc_escape_list_churn` 2.81, `enum_guard_match_3m` 2.43, `alloc_frag_mixed_10r` 2.20, `arc_tax_param_chain_10m` 2.15 (QBE 4.99), `heap_alloc_100k` 1.64, `inherit_megamorphic_5m` 1.61, `lowlevel_arena_100k` 1.58, `protocol_hetero_fatptr_5m` 1.58, `arc_tax_drop_cascade_200k` 1.51, `arc_alias_pass_5m` 1.50, `asap_local_obj_churn` 1.42.

- [ ] F4.1 Payload'suz enum → kutusuz tamsayı etiketi (heap/ARC yok, `match` atlama tablosu); payload'lı enum'da etiket alanı satır içi. 2.9.8: `match` konusu geçicisi ödünç (`enum_payload_match` 5.50 → 4.11, `enum_guard_match` 2.32 → 1.57). Kalan: kaçmayan payload'lı enum yereli yığına (kurucu satır içi + üçlü ifade kaçış analizi + `explain` çıktısı), payload'lı enum'un payload'suz varyantı için statik nesne.
- [x] F4.2 (2.9.7, kısmi) Saf döngü bölgesinde ödünç yereller (alan zinciri, yerel liste/sözlük okuması; `tree_walk` 6.77 → 0.96, `dict_obj_lookup` 4.03 → 3.15), `x = Kurucu(..., x)` taşıması, `t = L[a]; L[a] = L[b]; L[b] = t` takası (`swap_storm` 8.53 → 4.24; kalan: yeni `t` retain + eski `t` release, C'de sayaç yok). Kalan: salt okunan parametrede çağıran sahipliği (`param_chain` 2.01 — p5'te RC yok, fark çağrı/satır içi açma), `a, b = b, a`.
- [ ] F4.3 Kaçış analizini genişletme: `str`/sınıf elemanlı kaçmayan listeler ve küçük kaçmayan nesneler arena/yığına; argümanını saklamayan dış işlevler (`str_from_list`, `"".join`, `nox.crypto.*`) kaçış saymaz.
- [x] F4.4 (2.9.7, kısmi) 16–128 baytlık ARC sınıflarına 16 KiB dilim (`linked_list_churn` 3.66 → 0.87, `drop_cascade` 1.64 → 0.48). Kalan: `heap_alloc_100k` 1.72, `lowlevel_arena_100k` 1.39, `asap_local_obj_churn` 1.45, `arc_alias_pass` 1.41.
- [ ] F4.5 Kapanış ve lambda: `nonlocal` hücresi, sabit hedefli kapanış çağrısında doğrudan çağrı/satır içi; heterojen protokol ve çok biçimli çağrıda vtable yükünün döngü dışına alınması. 2.9.8: `nonlocal` hücre erişiminde sınır denetimi yok, yakalamasız lambda/iç `def` yereli retain/release'siz (`lambda_higher_order` 2.69 → 2.11). Kalan: `closure_nonlocal` 4.16 (dolaylı çağrı + istisna denetimi + hücrenin iki düzeyli yüklemesi; Rust tamamen satır içi açıyor), büyük işlevde `apply_fn` satır içi açılmıyor, `inherit_megamorphic` 1.68, `protocol_hetero_fatptr` 1.63.
- [ ] F4.6 Değişmeyen modül sabitleri ve boş koleksiyonlar için ölümsüz (immortal) referans sayacı.
- [ ] F4.7 F1'den devreden dize payı: iç içe satır içi açma (`Span.get` → `Buffer.get`, `bytes_buffer` 2.77), `s = s + "lit"` ekleme başına kapasite denetimi + NUL yazımı (`concat_plus` 1.81).
- [ ] F4.8 F2'den devreden koleksiyon payı: `append` büyümesinde sayfa hataları (arena + yığın, `list_append_int` 1.72), sıralama (`list_sort_int` 1.34), dict 2 düzeyli arama (`miss_heavy` 1.52), `list.swap_remove`/`retain`, `Deque` sıcak yolu.

## F5 — eşzamanlılık ve hata yolu (2.9.10)

Vakalar: `fiber_spawn_join_50k` 12.36 (Go), `frequent_raise_catch_500k` 6.52, `ffi_callback_10m` 2.43, `mn_atomic_inc_w2/w4/w8` 2.11/1.63/1.38, `deep_raise_propagate_200k` 1.91, `chan_fanout_fanin_200k` 1.52.

- [~] F5.1 Fiber oluşturma/birleştirme (2.9.10): boşta işçi park etmeden önce kısa dönme aşaması. `fiber_spawn_join_50k` 9.48 → ~10.9
  (ölçüm gürültüsü içinde değişmedi): kıyasta 49k fiber dolu kanalda aynı anda engelli, her biri ayrı yığın sayfası tutuyor; ilk dokunuş
  sayfa hataları (~40–58 ms / 50k) ve yığın başına `mprotect` (~17–28 ms) baskın, ilk turdan sonra aynı iş ~20 ms. Go karşılığı
  engellenmiyor (dizi + WaitGroup). Kapatmak için küçük/büyüyen yığın (mimari karar, sorulacak).
- [x] F5.2 `raise`/`except` (2.9.10): satır içi bekleyen istisna yazımı/alımı, tam eşleşmede statik bırakma, miras `__init__` hata
  vermezliği. `frequent_raise_catch_500k` 7.68 → 5.73, `deep_raise_propagate_200k` 2.09 → 1.69. Kalan: istisna nesnesi tahsisi (yerel
  yakalanan istisnada eleme işlevler arası kaçış analizi ister).
- [x] F5.3 Kanal çekişmesi (2.9.10): `SpinLock.lock` üstel geri çekilme; `chan_fanout_fanin_200k` 1.52 → 0.65. `mn_atomic_inc_w10` zaten
  0.88; w2/w4/w8 süitte yok.
- [x] F5.4 FFI geri çağrı trampolini (2.9.10): `must_not_raise` hedefte denetim yok; `ffi_callback_10m` 2.33 → 1.01.

## F6 — stdlib (2.9.11)

Python'dan yavaş: `fs_stream_32mb` 2.66×Py, `crypto_sha512_4mb_x10` 2.55×Py, `sqlite_point_query_20k` 1.77×Py, `bigint_factorial_3000` 1.75×Py, `unicode_norm_nfd_50k` 1.66×Py, `sqlite_bulk_insert_50k` 1.57×Py, `regex_words_findall` 1.54×Py, `zlib_crc32_4mb_x10` 1.53×Py, `gzip_decompress_4mb` 1.42×Py, `base64_encode_4mb` 1.17×Py, `sqlite_range_query_50k` 1.14×Py, `template_blocks/render` 1.13/1.03×Py, `crypto_sha256` 1.08×Py, `regex_replace_digits` 1.07×Py, `bigint_mul_add` 1.06×Py; Rust'a göre `macro_inverted_index_20k` 5.48, `macro_log_aggregator_100k` 4.77, `macro_dijkstra_20k` 2.31.

- [~] F6.1 `findall`/`replace` tek derlemeyle **yapıldı** (2.9.11; + ön süzgeç sıfır genişlikli iddialardan geçer): `regex_words_findall` 1.52 → 0.37, `regex_digits_findall` 0.91 → 0.61, `regex_replace_digits` 1.06 → 0.51. **Açık:** `nox.regex.compile` — derlenmiş programın yıkıcılı opak tutamaçla yaşaması gerekir; modül içi LRU önbelleği gizli global durum olurdu (AGENTS §2.6), tasarım kararı bekliyor.
- [~] F6.2 `gzip.decompress` doğrudan `str` tamponuna **yapıldı** (2.9.11): `gzip_decompress_4mb` 1.47 → 1.02. **Açık:** `bytes` API'leri, `nox.bytes.str_from_bytes`, `Buffer(n)` `calloc`/`fill`/`copy_from`, `Span` doğrudan erişim (yeni API'ler; ölçülen bir Python farkı yok).
- [~] F6.3 SHA-256/384/512 (Darwin CommonCrypto), CRC-32 (libdeflate PMULL/PCLMUL), base64 kodlama vektörel **yapıldı** (2.9.11): `crypto_sha512` 2.53 → 0.98, `crypto_sha256` 1.14 → 1.00, `zlib_crc32` 1.54 → 0.54, `base64_encode` 1.20 → 0.94. Linux/x86'da SHA std yolunda kalır (std aarch64 SHA2 / x86 SHA-NI kullanır; SHA-512 yazılım). **Açık:** `hmac_sha384/512`, ham bayt HMAC, `base64.decode_url_strict`.
- [~] F6.4 bağlantı başına hazırlanmış ifade önbelleği (reset + clear_bindings) ve paylaşılan sütun adları **yapıldı** (2.9.11): `sqlite_bulk_insert` 1.53 → 0.69, `sqlite_point_query` 1.70 → 0.87, `sqlite_range_query` 1.14 → 0.99. **Açık:** satırda tipli doğrudan erişim, `query_one`.
- [x] F6.5 (2.9.11) `bigint` onluk yazı 10^19 tabanlı: `bigint_factorial_3000` 1.71 → 0.62; Unicode NFD/NFC: 1.61 → 0.90 / 1.01 → 0.80; şablon motoru: `template_render` 1.06 → 0.75, `template_blocks` 1.20 → 0.94. `fs_stream_32mb` F6 başında zaten 0.53 (önceki sürümlerde düzelmiş; değişiklik gerekmedi). `bigint_mul_add_50k` 1.05-1.08 (sınırda, açık).
- [~] F6.6 `query_encode` tek birleştirme ve `JsonWriter.write_raw_json` **yapıldı** (2.9.11). **Açık:** `Pool` anahtarına `connect_ip`/`ca_file` (bugün bu istekler bilerek havuzu atlıyor — doğru ama yavaş; TLS güven ayarını havuz anahtarına almak güvenlik incelemesi ister), istemci TLS'inde IP SAN (vendor `tls_client`), `URL.query` tembel sözlüğü (alan tipi değişir, kırıcı). `macro_*` farkı (Rust'a göre `inverted_index` 5.1, `log_aggregator` 4.4 [C'ye], `dijkstra` 2.0) stdlib değil kod üretimi: iki listeli birleştirme döngüsünde sınır denetimi, satır başına `split` listesi/dizeleri — F7 öncesi codegen işi olarak ayrıca ele alınmalı.

## F7 — araç zinciri (2.10.0, faz kapanışı)

- [~] F7.1 Modül başına artımlı önbellek (tip özeti + nesne dosyası); `noxc test` ortak modülleri bir kez derler ve testleri paralel koşar. Kullanıcı kararı (2026-12-16): 1 + 2 + 3, ölçüme göre sıra 2 → 3 + 1 (süre %96-98 backend'de; §3.682). **2.9.23:** paralel `noxc test` (`-j`), `NOX_PHASE_TIMES`. Ayrı derleme tasarım notu `project/f71-ayri-derleme-tasarim-notu-2026-12.md` (kullanıcı onayı 2026-12-16). **2.9.24:** 3a — sınıf kimliği = tanımlayıcı adresi, `except` zinciri, modül sınırları (§3.683). **2.9.25:** 3b — birim kapsamlı kod üretimi, `NOX_SPLIT_BUILD` doğrulama kipi (kullanıcı kararı: arayüz özeti formatı yerine sadeleştirme; §3.684). **2.9.26:** 3c — kütüphane birimi önbelleği (IR özeti anahtar), ayrı derleme varsayılan; küçük programlar 0,30 → 0,075 sn, çalışma zamanı nötr (§3.685). **Sıradaki:** 3d — proje modülleri birim başına.
- [x] F7.2 `noxc bench` + `nox.bench`: ısınma, çoklu koşu medyanı, ns/op, tahsis sayısı. **2.9.22** (§3.681; Go `testing.B` modeli, ayarlar `NOX_BENCH_*` ortam değişkenleriyle).
- [ ] F7.3 `--release`: çalışma zamanının sıcak yollarının (liste/dict/dize erişimi) IR'a satır içi verilmesi ya da LTO; derleme süresi (QBE 2.4× LLVM) ve soğuk başlatma.
- [ ] F7.4 Faz kapanışı: tam perf paketi, çerçevelere bildirim listesi, `benchmarks/RESULTS.md`.

## Dil ve çalışma zamanı eklemeleri (kullanıcı kararı, 2026-12-11: hepsi bu fazda)

Her yeni özellik AGENTS §7 sırasıyla (gramer → tip denetimi → sahiplik etkisi → İKİ backend → golden → spesifikasyon) ve tohum kuralıyla; derleyicinin kendisi bunları ancak yayımlandıktan sonra kullanır.

### FD1 — küçük dil eklemeleri (2.9.12 birinci kısım; FD1.3 → FD1 devamı 2.9.13)
Kullanıcı kararları (2026-12-14): (1.1) tip-çok-biçimli içseller — `wrapping_add/sub/mul(a: T, b: T) -> T`, `popcount/ctz/clz(x: T) -> int`, `rotl/rotr(x: T, n: int) -> T`, T = `int` ya da sabit genişlikli tamsayı, genişlik tipten (`ctz(0)` = genişlik); mevcut `rotl_u8..` bunlara yönlenir; `>>>` işaretli tiplerde kendi genişliğinde mantıksal kaydırma. (1.2) yalnız sabit-katlanabilir modül adı (başlatıcısı sabit literal / yalnız bu tür adlardan sabit ifade, hiç yeniden atanmayan), derleme zamanında katlanır. (1.3) `defer` İŞLEV kapsamında kalır (anlam değişmez, LIFO), `defer <deyim>` her deyimi alır; döngü dışındaki defer'ler finally gibi statik açılır (kapanış/heap yok), döngü içindekiler çalışma zamanı yığınında kalır. (1.4) `@inline`/`@noinline` ortak AST genişleticisine bağlanır (iki backend), LLVM'de ek olarak `alwaysinline`/`noinline`; genişletilemeyen durum sessizce normal çağrı.
Ayrıca 2.9.12: gecelik perf kapıları koşucuya göre ayarlandı (`benchmarks/lang_perf/baseline-ci-macos.json`, `gc_pause_gate.py --repeat/--max-*`; kullanıcı kararı).
- [x] FD1.1 (2.9.12) `nox.bits`: `wrapping_add/sub/mul`, `popcount`, `ctz`, `clz`, `rotl/rotr` (LLVM intrinsikleri; QBE'de satır içi) ve mantıksal sağa kaydırma operatörü `>>>` (`>>>=` dahil).
- [x] FD1.2 (2.9.12) Varsayılan parametrede modül düzeyi sabit (`def f(n: int = LIMIT)`): değerlendirme zamanı ve izin verilen ifade sınıfı spesifikasyonda tanımlanır.
- [x] FD1.3 (2.9.13; v2.9.13'te yapıldı — statik açılım tip denetleyicide `try/finally`ye, döngü içinde `defer` olan işlevin TÜMÜ çalışma zamanı yığınında; ek kullanıcı kararı 2026-12-14: `defer f(args)` Go anlamında kalır — f ve argümanlar defer anında; çağrı olmayan deyim çıkışta, o anki değerlerle) `defer <deyim>`: kapsam çıkışında ters sırayla; `finally`/`with` ile aynı kapsam-çıkışı mekanizması (AGENTS §9), unwind yok.
- [x] FD1.4 (2.9.12) `@inline` / `@noinline` ipucu (LLVM `alwaysinline`/`noinline`; QBE'de satır içi genişletme ya da yok sayma, belgelenir).

### FD2 — değer tipleri ve diziler (2.9.14–2.9.16)
Kullanıcı kararları (2026-12-15), ayrıntı `project/fd2-tasarim-notu-2026-12.md`: `@value` değişmez; `array[T, N]` referans + sabit uzunluk; SIMD yerleşik tipler + `nox.simd`; `@value`/SIMD her tip konumunda; temsil A (karma: yerel/parametre/dönüşte kutusuz yük işaretçisi + `sret`, heap konumunda kutuya kopya). Bölme (kullanıcı, 2026-12-15; A temsilinin kutusuz değer altyapısı codegen'de sıfırdan kurulacağı için yeniden bölündü): 2.9.14 = FD2.2 `array`; 2.9.15 = FD2.1 `@value` (A); 2.9.16 = FD2.3 SIMD (aynı altyapı); FD3 → 2.9.17. `array[T, N]` `list[T]` yerine aynı nesne olarak geçer, uzunluğu çalışma zamanında korunur (kullanıcı, 2026-12-15). **2.9.15 durumu:** `@value` dil kuralları + A temsili (değer yuvalı yereller, yuvaya kopya atama, `_sr` dönüş sürümleri, kaçmayan parametreye kurucu geçicisi yığında); sıcak `acc = acc + p` döngüsünde tahsis/RC 2+2 → 0, LLVM'de 0.74 → 0.68 sn/200M. **Açık iş (FD2 sonrası):** LLVM emitöründe yığın yuvaları için işaretçi tipli adresleme (yuva adresinin `ptrtoint` ile kaçmaması → SROA terfisi; düz `float` yerelleri aynı döngüde 0.12 sn), `@value` sözlük anahtarı/küme öğesi (hash), heap konumuna yazmada kutuya kopya (kaçan yerelin de yığında kalması), `str` alanlı değerin A temsili.
- [ ] FD2.1 `@value` sınıflar: kopyalanan, heap'e çıkmayan küçük yapılar (yalnız skaler/`@value` alanlar ilk sürümde; sahiplik sözdizimi yok, İlke #1). Tasarım notu önce.
- [x] FD2.2 Sabit boyutlu dizi `array[T, N]` (2.9.14): `len` sabite katlanır, aralıktaki sabit indekste sınır denetimi yok, uzunluk değiştiren işlemler tip hatası; `list[T]` olarak geçince çalışma zamanında `ValueError`.
- [x] FD2.3 SIMD vektör tipleri: **2.9.16** `f32` skaler tipi (ön koşul); **2.9.17** float vektörleri `f64x2 f64x4 f32x4 f32x8` (derleyici-içi tip; LLVM `<N x T>`, QBE şerit açılımı; maskeler, `simd.` import'suz; `dot` 3.1x; spesifikasyon §3.676); **2.9.18** tamsayı vektörleri `i64x2 i64x4 i32x4 i32x8 u8x16 u8x32` (sarmalı, `& | ^ ~ << >> >>>`; bayt sayma 8x; §3.677). FD2.3 tamam. FD3 → 2.9.19 (tamam). Açık: SIMD/`f32` kap öğesi, sınıf alanı, `Optional`.

### FD3 — FFI ve zamanlayıcı (2.9.19)
Kullanıcı kararları (2026-12-15): üçü tek sürümde; `@repr(C)` değer + işaretçi (geri kopya), iç içe struct + `array[T, N]` alanları; `BytesView` iki yön; dış uyandırıcı C işlev işaretçisi.
- [x] FD3.1 `@repr(C)` sınıf `extern def`te değerle (AArch64/x86-64 SysV C ABI sınıflandırması LLVM'de, QBE'de `:c_T` toplu tip) ve `ptr[C]` ile (geçici C kopyası + geri kopya) geçer, değerle döner (taze nesne ağacı). İlke #4: C yalnız C düzenli kopyayı görür. **2.9.19**, §3.678.
- [x] FD3.2 Sıfır-kopya `BytesView` (Nox → C: `bytes`/`str`/`list[u8]`/`array[u8, N]` iki argüman; C → Nox: struct dönüşü ve `@ffi.callback` parametresi; salt okunur; kaçış derleme hatası). **2.9.19**.
- [x] FD3.3 `nox.tasks.poll_ready_until(max_tasks, budget_us)`, `set_waker(fn, ctx)`/`clear_waker()` (fiber içinden çağrıda yoklama penceresi). **2.9.19**. FD3 tamam; sıradaki: F7 öncesi `@value` SROA sürümü (LLVM yığın yuvası işaretçi adreslemesi) ve F7 → 2.10.0. **2.9.20:** `array` literali `nox_array_new` ile doğrudan, `BytesView` kapanış geri çağrısı, iki bellek düzeltmesi, Windows x64 değerle struct (§3.679). wasm32'de değerle struct kapsam dışı (yerel kütüphane bağlanamaz). **2.9.21:** `@value` SROA (LLVM yığın yuvası işaretçi adreslemesi; 0,87 → 0,12 sn, §3.680). Sıradaki: F7 → 2.10.0.

### Dize temsili (kullanıcı kararı)
- F1.1 başlık alanı yerine mevcut büyük dize dizin önbelleğiyle yapıldı (kullanıcı kararı B, ABI değişmez); kısa dize optimizasyonu (SSO) YOK.

### Hâlâ açık (sorulacak)
- Yerel-yığın FFI / iş parçacığına sabitlenmiş yürütücü (Vela 1): ayrı bir FFI 2.0 tasarımı gerektirir; FD3 bittikten sonra kapsamı sorulur.
