# F7.1 — Ayrı derleme ve artımlı önbellek: tasarım notu (2026-12-16)

Kullanıcı kararı (2026-12-16): F7.1 = 1 (ön yüz önbelleği) + 2 (paralel `noxc test`) + 3 (modül başına ayrı derleme); ölçüme göre
sıra 2 → 3 + 1. 2 (paralel `noxc test`) 2.9.23'te yapıldı. Bu not 3 + 1'in tasarımıdır; uygulamadan önce kullanıcıya sunulur
(AGENTS §16: derleme modeli mimari bir karardır).

## 1. Ölçüm (M-serisi, `NOX_PHASE_TIMES=1`, 3 tekrar medyan)

| Program | IR | Ön yüz (ayrıştırma + içe aktarma + tip denetimi + kod üretimi) | Toplam |
|---|---|---|---|
| boş program (`print`) | 174 KB | ~20 ms | 0,13 sn |
| `nox.json` + `nox.strings` + `nox.http` içe aktaran | 1,18 MB | ~12 ms | 0,31 sn |
| küçük test dosyası | 1,19 MB | 10 ms | 0,28 sn |
| derleyicinin kendisi (`selfhost/driver.nox`, LLVM) | 450 MB | 2,0 sn | 76 sn |
| derleyicinin kendisi (QBE) | 274 MB | 1,6 sn | 104 sn |

Sonuç: sürenin %96-98'i backend'de (clang -O2 ya da qbe + as) ve bağlamada. Küçük programlarda bu sürenin yarıdan fazlası her
derlemede yeniden üretilen stdlib kodu. Yalnız ön yüzü önbelleklemek en çok %3 kazandırır; kazanç, değişmeyen kodun nesne dosyasını
yeniden üretmemekte.

## 2. Bugünkü yapı (ayrı derlemeyi kısıtlayanlar)

- **Tek AST:** yükleyici (`loader.resolve`) `core.nox`u, içe aktarılan modülleri (önekle yeniden adlandırarak, ör. `nox_ffi_Callback`)
  ve kullanıcı gövdesini tek deyim listesinde birleştirir. Tip denetimi ve kod üretimi tüm programı bir kez görür.
- **İsteğe bağlı örnekler:** jenerik işlev/sınıf örnekleri (`inst_fds`/`inst_cds`), `_sr` (değer dönüşü) ve `_c` (tüketen klon)
  sürümleri yalnız bir çağrı sitesi istediğinde üretilir.
- **Program çapında analizler:** `call_analysis` (`must_not_raise`, özyineleme, satır içi açma uygunluğu), parametre kaçış özetleri,
  `@value` A temsili kararları, Nox'un kendi satır içi açıcısı modüller arası çalışır.
- **Program çapında numaralar:** sınıf kimlikleri, soğuk hata yardımcıları (`__nox_braise_<k>`, 2.9.19'da sırası kayan IR anlık
  görüntüleri), dize sabitleri ve vtable'lar tek modülde numaralanır.

## 3. Önerilen tasarım

### 3.1 Derleme birimi ve önbellek anahtarı

- Birim: bir Nox modülü (stdlib modülü, proje modülü, paket modülü). Ana dosya ve tek-dosya programları da bir birimdir.
- Birim çıktısı: nesne dosyası (`.o`) + **modül arayüz özeti** (`.noxsum`): dışa açık adlar ve tipleri, sınıf düzenleri, jenerik
  tanımların AST'si (örnekleme kullanan birimde yapılır), satır içi açılabilir küçük işlevlerin gövdesi, `must_not_raise`/kaçış/tüketim
  özetleri, `@value` sınıfları.
- Önbellek anahtarı: kaynak özeti + bağımlı olunan modüllerin **özet** özetleri + araç zinciri damgası + backend + hedef + bayraklar.
  Bir modülün gövdesi değişip özeti değişmezse bağımlıları yeniden derlenmez.
- Yer: `$NOX_HOME/cache/units/` (stdlib birimleri tüm projeler arasında paylaşılır), proje birimleri proje önbelleğinde.

### 3.2 Modüller arası kurallar

- **Jenerikler:** örnek, kullanan birimde üretilir ve birime **yerel** (LLVM `internal`, QBE dışa açık olmayan) kalır; iki birim aynı
  örneği üretirse çakışma olmaz (kod tekrarı kabul; LLVM'de ileride `linkonce_odr`).
- **Satır içi açma:** özetteki küçük gövdeler (bugünkü `inline_eligible` eşiği) kullanan birimde açılabilir; daha büyükleri normal
  çağrı. LLVM'de `--release` (F7.3) LTO ile modüller arası satır içi açma geri gelir.
- **`_sr`/`_c` sürümleri:** dışa açık `@value` dönüşlü işlevlerin `_sr` sürümü tanımlayan birimde her zaman üretilir; `_c` (tüketen
  klon) yalnız birim içinde, modüller arası çağrıda olağan sürüm.
- **Kaçış ve hata özetleri:** özetten okunur; özet yoksa muhafazakâr (kaçar, hata verebilir) — AGENTS §8 "kanıtlanamıyorsa ARC".
- **Numaralar:** sınıf kimliği, hata yardımcıları, dize sabitleri ve vtable'lar birim önekli adlara geçer (ör. `$<modül>.cls.<Ad>`);
  sınıf kimliği bağlama zamanı simgesi olur. İki backend'de IR'ı değiştirir: IR anlık görüntüleri bilinçli olarak güncellenir.
- **Çalışma zamanı ABI'si değişmez;** İlkeler #1-#7 etkilenmez (sahiplik kullanıcıya görünmez, unwind yok, C'ye nesne sızmaz).

### 3.3 Varsayılan kip

- `noxc run`, `noxc test`, `noxc bench` ve `noxc build`: ayrı derleme varsayılan.
- `noxc build --release` (F7.3) ve `--whole-program`: bugünkü tek-modül yolu (en iyi kod; sürüm yapıları için).
- Ayrı derleme ile tek-modül yolunun çıktısı davranışça aynı olmalıdır: fixture korpusu iki kipte de koşar.

## 4. Aşamalar (her biri bir patch sürümü, faz kapanışı 2.10.0)

1. **3a — numaraların birime taşınması** (2.9.24): sınıf kimliği, hata yardımcıları, dize sabitleri, vtable birim önekli adlara.
   Davranış değişmez, IR değişir (anlık görüntüler güncellenir).
2. **3b — modül arayüz özeti** (`.noxsum`) üretimi ve okunması; bu aşamada henüz tüketen yok (özet testleri).
3. **3c — stdlib birimlerinin önceden derlenmesi:** kullanıcı programı stdlib'i özetten bilir, stdlib nesneleri önbellekten bağlanır.
   Beklenen: küçük programlar 0,3 → ~0,15 sn.
4. **3d — proje modülleri birim başına:** değişen modül ve özeti değişen modüllerin bağımlıları yeniden derlenir.
5. **1 — ön yüz önbelleği:** özetler tip denetiminde de kullanılır; değişmeyen modül yeniden ayrıştırılmaz/denetlenmez.
6. Ardından F7.3 (`--release`, LTO) ve F7.4 (faz kapanışı, 2.10.0).

Her aşamada: iki backend, fixture korpusu ayrı derleme ve tek-modül kiplerinde, Debug çalışma zamanında sızıntı denetimi, perf paketi
önce/sonra.

## 5. Riskler

- **Çalışma zamanı performansı:** modüller arası satır içi açma ve `_c` tüketen klonların azalması sıcak döngülerde yavaşlatabilir
  (ör. stdlib'in küçük yardımcıları). Önlem: özetteki küçük gövdelerin açılması; ölçüm; `--release` tek-modül/LTO yolu.
- **Kod tekrarı:** jenerik örnekler birimlerde tekrarlanır (ikili boyutu artar).
- **Aşama 3a'nın kapsamı:** program çapında numaraların hepsi bulunmalıdır; eksik kalan bir numara bağlamada çakışma ya da yanlış
  sınıf eşleşmesi verir. Önlem: ilk iş envanter + bağlama zamanı denetimi (aynı simge iki birimde tanımlıysa hata).
- **Tohum kuralı:** derleyicinin kendisi bu özellikleri kullanmaz (derleyici kodu değişmez, yalnız derleme modeli).

## 6. Kararlar (2026-12-16)

- Kullanıcı: varsayılan kip öneri gibi (`run`/`test`/`bench`/`build` ayrı derleme, `build --release` tek-modül), jenerik örnek
  tekrarı kabul, sıra 3a (2.9.24) → … → 2.10.0.
- 3a envanteri: numaralı yardımcılar (`$strN`, `$fmt_litN`, `__nox_braise_N`) iki backend'de de birime YEREL (QBE `export`siz,
  LLVM `private`/`internal`) — bağlamada çakışmaz, önek gerekmez. Program çapında tutarlı olması gerekenler: sınıf kimlikleri,
  `except`/`isinstance` eşleşmesi (bugün derleme zamanı alt sınıf kimlik listesi — ayrı derlemede stdlib içindeki `except ValueError`
  kullanıcının alt sınıfını bilemez), tüm sınıfları gören dağıtım işlevleri, yansıma tablosu, `$main` (modül globallerinin ilk değer
  sırası).
- Kullanıcı kararı (2026-12-16): **sınıf kimliği = sınıf tanımlayıcı kaydının adresi** (`$__noxcls_<Ad>`; ebeveyn işaretçisi, ad,
  iz sürme/bırakma/serbest bırakma işlev işaretçileri). Dağıtım kayıttaki işaretçiden; `except`/`isinstance` önce tam sınıf, sonra
  çalışma zamanında ebeveyn zinciri (AGENTS §9 "isinstance-zinciri"). Nesne başlığı etiketinin anlamı değişir (iç ABI; çalışma zamanı
  etiketi yorumlamaz, kullanıcıya görünmez).

- **3a yapıldı (2.9.24, spesifikasyon §3.683).** 3c/3d'de özetle kısıtlanacak, bugün tüm programı gören kararlar: `method_is_final`,
  yayınlama dağıtımı (bilinen alt tiplerle eşitlik), `except`te "alt sınıf yok" hızlı yolu. Çalışma zamanının tuzak nesneleri negatif
  etiket taşır (`TRAP_TAG_*`); etiket <= 0 sınıf sayılmaz.

- **Sadeleştirme (kullanıcı kararı, 2026-12-16):** ön yüz tüm programı görmeye devam eder (payı %2-3); 3b = birim kapsamlı kod üretimi
  (`E` birim seçimi), `.noxsum` yalnız arayüz özeti hash'i (3c'de önbellek geçersizleme). **3b yapıldı (2.9.25, §3.684):**
  `NOX_SPLIT_BUILD=1` ile korpus iki birimli derlemede geçer.

- **3c yapıldı (2.9.26, §3.685):** önbellek anahtarı kütüphane biriminin IR metni (arayüz özeti hash'i gerekmedi); ayrı derleme
  varsayılan, `--release` tüm-program; küçük programlar 0,30 → 0,075 sn, çalışma zamanı nötr.

## 7. Kullanıcıya sorulanlar (yanıtlandı, §6)

1. Varsayılan kip: `run`/`test`/`bench`/`build` için ayrı derleme, `build --release` için tek-modül (öneri) mi; yoksa ayrı derleme
   yalnız `--incremental` ile mi açılsın?
2. Jenerik örneklerin birimlerde tekrarı (ikili boyutu) kabul mü?
3. Aşama sırası ve sürümleme (3a 2.9.24 ... faz kapanışı 2.10.0) uygun mu?
