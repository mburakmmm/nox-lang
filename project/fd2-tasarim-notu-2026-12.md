# FD2 tasarım notu — değer tipleri, diziler, SIMD (2026-12-15)

Kullanıcı kararları (2026-12-15):
1. `@value` sınıflar **değişmez**: alanlar yalnız `__init__` içinde `self.f = ...` ile atanır; başka her yerde alan ataması tip hatası.
   Kopya ile paylaşım gözlenemez → derleyici temsili serbestçe seçer (İlke #1: sahiplik sözdizimi yok).
2. Sabit boyutlu dizi tipi **`array[T, N]`**; anlamı **referans, sabit uzunluk** (`b = a` paylaşır; büyüme yok, `len` sabit).
3. SIMD: **yerleşik değer tipleri** `f64x2 f64x4 f32x4 f32x8 i64x2 i64x4 i32x4 i32x8 u8x16 u8x32` + `nox.simd` modülü.
4. Kapsam: `@value`/SIMD değerleri **her tip konumunda** (yerel, parametre, dönüş, alan, `list`/`dict`/`set` öğesi, `Optional`,
   tuple, jenerik `T`, protokol, kapanış yakalama) çalışır.
5. Sürüm (ikinci güncelleme): **2.9.14** = `array`; **2.9.15** = `@value` (temsil A); **2.9.16** = SIMD (aynı kutusuz değer altyapısı üzerine).
6. `array[T, N]` bir `list[T]` yerine (parametre, atama, yerleşikler) AYNI nesne olarak geçer; liste adı üzerinden uzunluk değiştiren işlemler
   çalışma zamanında `ValueError` (ters yön `list → array` tip hatası).

## 1. `@value` sınıflar

### Dil kuralları
- `@value` yalnız sınıfa; taban sınıf ve mixin yok, `@value` sınıftan türetme yok (değer tipinde dinamik gönderim yok).
- Alan tipleri: `int`, `float`, `bool`, sabit genişlikli tamsayılar, `str`, başka bir `@value` sınıf, SIMD tipi.
  (Değişken içerikli tipler — `list`, `dict`, sınıf — değişmezliği delip kopya/paylaşım farkını gözlenebilir yaptığı için reddedilir.)
- Metotlar serbest; `self` salt okunur. `__init__` dışında `self.f = ...` ve dışarıdan `v.f = ...` tip hatası.
- Otomatik: alan alan `==`/`!=`, `__hash__` (dict anahtarı/set öğesi olabilsin), `__repr__`/`str()` (`Vec2(x=1.0, y=2.0)`), `@derive("order")` kullanılabilir.
  Kullanıcı kendi `__eq__`/`__hash__`/`__repr__`ını yazarsa o kazanır.
- `is` işleci `@value` üzerinde tip hatası (kimlik yok).
- Döngüsel başvuru imkânsız (alanlar değişmez ve yalnız değer tipleri) → döngü çözücü taramaz.

### Temsil — seçenek A (karma kutusuz), bkz. §4

## 2. `array[T, N]`
- `N` derleme zamanı sabit pozitif int (literal ya da FD1.2 sabit-katlanabilir modül adı). `T` her tip.
- Kurulum: `array[T, N](doldurma)` ve beklenen tip bağlamında N uzunluklu liste literali (uzunluk uyuşmazlığı tip hatası).
- Temsil: `list[T]` çalışma zamanı nesnesi; elemanlar ayrı tamponda, `cap == len`, tamponun `stash` sözcüğünde sabit işareti
  (`stash >> 62 == 1`, `abi_layout.listIsFixed`). Uzunluk değiştiren işlemler (`append/extend/insert/pop/remove/clear/del`)
  dizi tipinde tip hatası; `list[T]` olarak görüldüğünde codegen işlemin başında (append'te yalnız büyüme yavaş yolunda) işareti
  denetler → `ValueError`. Paylaşılan global liste hücresi (`nox_slist_*`) aynı denetimi kilit altında yapar (dönüş kodu 2).
  Dizi üreten noktalar (`array[T, N](x)`, dizi bağlamındaki literal, `a.copy()`) `__nox_list_fix` → `nox_list_fix` ile işaretlenir.
- Kazanç: `len(a)` sabite katlanır; sabit indeks `0 <= i < N` ise sınır denetimi kalkar; `for i in range(len(a))` içinde `a[i]` denetimsiz.
- Dilim `a[i:j]`, `a + b`, `a * k`, `sorted(a)` → `list[T]`. Eşitlik ve yazdırma listeyle aynı. Jenerik örnek adı `array<N>_T`.
- Uygulandı: 2.9.14 (`tests/golden/codegen_cases/array_fixed_fd2`, `array_as_list_fd2`, `ir_checks/array_fixed_fd2`, `typecheck_cases/err_array_*`).

## 3. SIMD tipleri
- Değişmez değer tipleri (`@value` ile aynı temsil kararı). Şerit tipi/sayısı tipte sabit.
- İşleçler şerit başına: `+ - * /` (float), `+ - * & | ^ << >>` (tamsayı, kaydırma skaler sayıyla), karşılaştırma → aynı genişlikte maske
  tipi yerine `iNNxM` (tümü-bir/sıfır şerit), tekli `-`.
- `T.splat(x)`, `T(a, b, c, d)` kurucu, `v[i]` şerit okuma (sabit i), `nox.simd`: `load_<t>(xs: list[e] | Buffer, i)`, `store(v, xs, i)`,
  `sum/min/max(v)` indirgeme, `select(mask, a, b)`, `min/max(a, b)` şerit başına, `sqrt(v)` (float), `abs`.
- LLVM: `<M x T>` vektör tipleri ve işlemleri; QBE: şerit başına skaler açılım (aynı sonuç).
- Sınır: yükleme/saklamada `i + M <= len` denetimi (bir kez).

## 4. Temsil seçenekleri (`@value` ve SIMD) — KARAR: A (kullanıcı, 2026-12-15)
**A — Karma (kutusuz yerel + kutulu heap):** değer, yükünün (alan baytları) başına bir işaretçidir. Yerel/parametre/dönüş konumunda
yük yığın yuvasında (kutusuz, ARC yok); dönüş `sret` (çağıran yuva verir). Heap konumuna yazmada (alan, kap öğesi, `Optional`,
jenerik/protokol yuvası, kapanış) yük heap kutusuna kopyalanır; heap konumundan okumada yerel yuvaya kopyalanır. Değişmezlik
sayesinde kopyalar gözlenemez. **Kazanç:** sıcak aritmetikte (`a + b` dönen `Vec2`) tahsis sıfır; SIMD gerçekten yazmaçta.
**Maliyet:** codegen'de her yükleme/saklama/çağrı/dönüş noktasında yeni bir değer sınıfı; iki backend; çok büyük ve riskli bir patch.

**A — uygulama durumu (v2.9.15):** skaler alanlı `@value` için yerel yuva + yuvaya kopya atama + `_sr` sürümleri + kaçmayan parametreye
giden kurucu geçicisi yığında. Kaçan yerel ve `str` alanlı değer kutulu kalır (anlam aynı). Güvenlik GG.15 kaçış analizinin `le_vci` kipine
dayanır (yuvaların ARC başlığı yok; retain/release onlara hiç ulaşmaz). Kalan: LLVM işaretçi tipli yuva adresleme (SROA), hash, heap
konumunda kopya, `str` alanları. Ayrıntı: spesifikasyon §3.674.

**B — Kutulu + optimizasyon (aşamalı):** `@value` normal ARC nesnesi gibi temsil edilir (her yerde hemen çalışır); kazanç değişmezlikten:
döngü çözücü taramaz, kaçmayan örnek yığında (mevcut yol, değişmezlik sayesinde parametreye geçince de korunur), küçük metotlar
genişletici ile açılır, alan okumaları değişmez yük (`!invariant.load`) olarak CSE'lenir. SIMD ise yalnız yerel/parametre/dönüşte
kutusuz (LLVM vektör SSA / QBE yuva), heap konumunda kutulu. Tam kutusuz `@value` (A) sonraki sürüme.
