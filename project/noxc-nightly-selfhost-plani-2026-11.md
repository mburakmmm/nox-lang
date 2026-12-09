# noxc-nightly / self-hosting: tam kapsamlı uygulama planı ve takip listesi

Kaynak karar: kullanıcı, 2026-11-18. Ayrıntılı gerekçe ve envanter: `project/bootstrap-plani-2026-11.md` (B3). Bu belge **uygulama planı + canlı takip listesidir**: bir iş bitince kutusu `[x]` olur ve sürümü yanına yazılır.

Durum işaretleri: `[ ]` açık · `[~]` sürüyor · `[x]` bitti (sürümle) · `[K]` kullanıcı kararı/eylemi gerekir · `[!]` engelli/risk.

> **DURUM: AKTİF (2026-11-18).** Dil yüzeyi donduruldu (v2.2.20–22, `project/dil-yuzeyi-acik-kalemler-2026-11-18.md`), GPT-6 sağlamlaştırma turu bitti (v2.2.25–27, `project/gpt6-sertlestirme-2026-11-18.md`). Aşama 0 sürüyor; yüzey değişikliği artık Nox portuna da yansıtılacak iş sayılır.

## 0. Verilen kararlar (yeniden tartışılmaz)

- **DEĞİŞMEZ KURAL (kullanıcı, 2026-11-18): TAM GEÇİŞ, KISMİ DEĞİL.** Her bileşen (lexer, parser/AST, checker, codegen, sürücü…) geçişe girdiğinde Zig karşılığının **tüm dil yüzeyini, tüm davranışını ve tüm çıktı alanlarını eksiksiz** karşılar; "şimdilik şu alt küme / şu hata yolu / şu alan sonra" yoktur. Geçiş parça parça (bileşen bileşen) ilerler, ama her parça kendi içinde tamdır. Her parça ayrıca: (1) **Nox dili kurallarına uygun** yazılır (zorunlu statik tipler, ownership sözdizimi yok, Nox'un kendi desenleri; Nox'ta olmayan bir şey için dil/runtime hilesi değil, açık bir dil kararı), (2) **performans bütçesi** içindedir (§10; aşıyorsa tamam sayılmaz), (3) **bellek uyumludur** (bütçe + sızıntı/çifte serbest bırakma testleri: Debug çalışma zamanında sızıntı denetimi yeşil), (4) farksal testle Zig ile aynı çıktıyı üretir (alan alan, hata konumu dahil). "Tamam" kutusu bunların hepsi sağlanmadan işaretlenmez; bilinen bir eksik varsa kutu `[~]` kalır ve eksik listelenir.
- **Performans maddeleri "kazancı küçük" diye kapatılmaz (kullanıcı, 2026-11-18):** gerçekçi yükle ölçülür, zararsızsa uygulanır ve kalıcı bırakılır, uygulanmadıysa açık kalır ve CI kapısıyla izlenir; "iş yok" ancak uygulanıp ölçüldükten sonra yazılır (bkz. dogfood defteri).
- **Dogfood kapanışı (kullanıcı önerisi, 2026-11-18):** her aşamanın sonunda `project/selfhost-dogfood-defteri-2026-11.md` ele alınır: aşama boyunca bulunan Nox/çalışma zamanı bulguları (Zig hatası → önce Zig'de düzelt; saf performans/bellek → ölçüyle düzelt; dil değişikliği → kullanıcıdan onay; tasarım gereği → belge/stil kuralı). Aşama ortasında düzeltme yapılmaz.
- Aynı depo (`nox-lang`), ayrı repo YOK. Nox kaynakları `selfhost/` altında; `zig build nightly` → `noxc-nightly` ikilisi.
- `noxc-nightly` = normal `noxc` + Nox ile yazılmış bileşenler (tek ikili). Her Nox bileşeni `--frontend nox|zig` benzeri bayrakla seçilir; **Zig bileşeni her zaman yedekte kalır** (Zig tohumu süresiz).
- Geçiş sırası: lexer → parser/AST → tip denetleyici → sahiplik + codegen → sürücü. Henüz Nox'a geçmemiş her şey Zig'den akar.
- Yeni dil özellikleri **önce Zig'de**, farksal testle sonra Nox'a (özellik dondurma yok).
- Nightly bir sürüm hattı değildir: semver "Latest"i değiştirmez, `noxc upgrade` yalnızca kararlı sürümü seçmeye devam eder; nightly günlük `nightly-YYYY-MM-DD` pre-release olarak çıkar. "Her commit bir sürümdür" politikası nightly için uygulanmaz.

## 1. İlkeler ve sınır kuralları

- [ ] **Eşdeğerlik kanıtı olmadan varsayılan olmaz.** Bir Nox bileşeni, aynı girdide Zig bileşeniyle bayt-bayt (ya da tanı metni birebir) eşdeğer çıktı verene kadar yalnızca `--frontend nox` ile seçilir.
- [ ] AGENTS §2 değişmez ilkeleri geçerli: ownership sözdizimi yok, unwind tablosu yok, global durum izin listesi (`project/global-state-allowlist.tsv`), her yeni özellik golden testli, her codegen değişikliği iki backend'de doğrulanır.
- [ ] Nox derleyici kodu "statik tipli, çıkarım yalnızca `:=` v1" kuralına uyar (`selfhost/` için stil rehberi: sağ taraf tipi açıksa `:=`).
- [ ] Hata mesajları ve konumlar Zig derleyiciyle **birebir** aynı kalır (golden'lar bunu kilitler).
- [ ] Performans bütçesi her aşamada ölçülür (bkz. §6); bütçeyi aşan bileşen varsayılan olmaz.
- [ ] İlerleme bu dosyada işaretlenir; her aşama kapanışında `CHANGELOG`ta bir giriş ve spesifikasyonda bir bölüm (AGENTS §7).

## 2. Mimari özeti

```
Nox kaynak (.nox)
   │
   ▼  [Aşama 1]  lexer      Zig  ──veya──  Nox (selfhost/lexer)      → Token dizisi (düz sayı arabelleği)
   ▼  [Aşama 2]  parser/AST Zig  ──veya──  Nox (selfhost/parser)     → AST (metin dökümü eşdeğer)
   ▼  [Aşama 3]  checker    Zig  ──veya──  Nox (selfhost/typecheck)  → tiplenmiş AST + tanılar
   ▼  [Aşama 4]  ownership+codegen  Zig ──veya── Nox                 → QBE / LLVM metni
   ▼  [Aşama 5]  sürücü / paket / CLI
   ▼
   qbe | clang  →  noxrt.o (Zig runtime, Nox'a TAŞINMAZ)
```

Bağlama (hibrit): `build.zig`, önce Zig'li `noxc`'yi (stage0) derler; stage0, `selfhost/*.nox`'u nesne dosyasına derler; nesne nightly ikilisine C ABI ile bağlanır. Veri sınırı düz sayı arabelleği (token) ya da bayt tamponu (AST dökümü/IR metni): kopyasız, ARC'siz.

## 3. Aşama 0 — Altyapı ve ön koşullar

Çıkış ölçütü: `zig build nightly` çalışır; Zig→Nox çağrısı kanıtlanmış; farksal test koşucusu ve CI hazır; derleyici-türü bir Nox iş yükü Python'dan hızlı ve çökmeden çalışıyor.

- [x] **0.1 Zig→Nox çağrı deneyi (v2.2.28):** Nox'ta tek bir işlev (`def count_ident_tokens(buf: ptr[u8], n: int) -> int`) nesne dosyasına derlenir, Zig'den C ABI ile çağrılır. Sonuç: yol A (statik bağlama) çalışıyor mu? Çalışmazsa ek bir "kütüphane olarak derle" kipi (`noxc build --lib`/`--emit-obj`) tasarlanır. `[K]` kütüphane kipi gerekirse AGENTS §16 gereği önce sorulur.
  **SONUÇ:** yol A çalışıyor (`selfhost/spike/01-zig-calls-nox/`, `run.sh` yeniden üretir): `.ll` → `clang -c` → `noxrt.o` ile Zig harness'a bağlanır; Nox işlevi `define i64 @ad(i64 %rt, ...)` dış bağlantılı; 1,9 MB tarama döngüsü Nox 0,67–0,79× Zig süresi. Kalan engel `main` simgesi ve hosted `--emit-obj` yokluğu → **0.3 için `[K]` kütüphane kipi sorusu aşağıda (§3.1)**.
- [x] **0.2 `selfhost/` iskeleti (v2.2.29):** `selfhost/nox.json`, `selfhost/lexer.nox`, `selfhost/tests/`, stil rehberi (`selfhost/README.md`).
- [x] **0.3 `zig build nightly` (v2.2.29):** stage0 → Nox nesnesi → bağlama → `zig-out/bin/noxc-nightly`. `zig build test` bu adımı kırmaz (nightly isteğe bağlı adım).
  **SONUÇ:** karar (B) uygulandı: gizli `noxc build --selfhost-obj` (`main` yerine `nox_lib_init`/`nox_lib_fini`, `lib_split` kodgen bayrağı; `async` üst düzey kod reddedilir); `compiler/selfhost_glue.zig` köprüsü yalnızca nightly seçeneğiyle analiz edilir; `noxc-nightly selfhost-info [dosya]` gizli komutu bağlı Nox bileşenini çalıştırır. Testler: `tests/cli/selfhost_obj_test.zig` (sınıf + global + sözlük, Zig harness). IR anlık görüntüleri değişmedi.
- [x] **0.4 `--frontend zig|nox` bayrağı (v2.2.30; bileşen bazında açma Aşama 1+):** `build/run/check/fmt` komutlarında; nightly'de varsayılan `zig`, bileşen eşdeğer olunca bileşen bazında açılır. Normal `noxc`te bayrak yok (ya da yalnızca `zig`).
- [x] **0.5 Tanı araçları (v2.2.30):** `noxc tokens <dosya>` (token dökümü, Nox/Zig ortak biçim), `noxc ast <dosya>` (mevcut `--dump` ile eşit), JSON çıktı seçeneği.
- [x] **0.6 Farksal test koşucusu (v2.2.30):** `scripts/frontend_diff.py` (+ `zig build frontend-diff-test`): tüm depo `.nox` dosyaları (git'in bildiği 1 257 dosya; ~9 800 sayısı gömülü/üretilmiş kaynakları da sayıyordu — Zig↔Zig koşusu Debug `noxc` ile 5 sn) üzerinde Zig ve Nox bileşenini çalıştırıp çıktıları karşılaştırır; fark = kırmızı; ilk farkı gösteren küçültücü (delta) çıktısı.
- [x] **0.7 Derleyici-türü kıyas seti (v2.2.31):** `benchmarks/compiler_bench/` (lexer, ağaç dönüşümü, dict[str,X] yoğun, str birleştirme); Zig ve Nox sütunu, hedef ≤ 3–5× Zig (parser/lexer için ≤ 3×).
  **SONUÇ:** `benchmarks/compiler_bench/` (`run.sh`): lex 2,7–3,0×, dict[str,int] 2,9×, ağaç dönüşümü 0,97×, str 1,3×: hepsi bütçe içinde, lexer sınırda (ayrıntı + iki dil bulgusu README'de).
- [x] **0.8 Derin özyineleme (v2.2.31):** fiber yığını sabit 192 KiB; derleyici görevleri için ayarlanabilir büyük yığın ya da açık-yığınlı yineleme; `NOX_STACK_PAINT` ile ölçüm; derin AST testi (100 bin düğüm).
  **SONUÇ:** fiber yığını bu yolda sınır değil (bileşenler senkron, yerel iş parçacığı yığınında çalışır). 8 MiB ana yığın iki çocuklu özyinelemede ~300 bin derinliğe yetiyor, 1 milyonda SIGSEGV; 256 MiB iş parçacığı 1 milyonu taşıyor → `selfhost_glue.runOnBigStack` (256 MiB). Parser/checker'a ayrı derinlik sınırı Aşama 2/3'te. Ayrıntı: `selfhost/spike/02-deep-recursion/README.md`, test `tests/cli/selfhost_obj_test.zig`.
- [x] **0.9 CI hattı (v2.2.32; `noxc upgrade --nightly` ayrı karar bekliyor):** `nightly.yml` (günlük + `workflow_dispatch`): nightly derle, farksal test, kıyas, artifact `nightly-YYYY-MM-DD`; Release/`noxc upgrade` etkilenmez; `noxc upgrade --nightly` (isteğe bağlı, kararla).
  **SONUÇ:** `.github/workflows/nightly.yml` (günlük 02:17 UTC + elle): Linux x86-64 ve macOS arm64'te `zig build -Doptimize=ReleaseFast` → `zig build nightly` → `selfhost-info` → `frontend-diff-test` → `compiler_bench`; çıktı yalnızca artifact (`noxc-nightly-<OS>-<tarih>`, 14 gün). **`nightly-YYYY-MM-DD` GitHub pre-release'i varsayılan KAPALI**: yalnız elle tetiklemede `publish: true` ile (`--prerelease --latest=false`; `noxc upgrade` etkilenmez). Nox bileşenleri gelince farksal adım `--zig-only`den `--component`e geçer. `noxc upgrade --nightly` yapılmadı `[K]`.
- [x] **0.10 Belgeler (v2.2.32):** AGENTS.md §0 işaretçisi, spesifikasyon bölümü (§3.4xx "noxc-nightly"), `docs/` iç belge sayfası, bu listenin güncelleme kuralı.
  **SONUÇ:** AGENTS.md §0 işaretçisi, spesifikasyon §3.473–3.475, `docs/internals/architecture.md` (noxc-nightly) + `docs/internals/testing.md` (tanı komutları, farksal koşucu), `selfhost/README.md`. Güncelleme kuralı: bir iş bitince bu dosyada kutu `[x]` + sürüm; aşama kapanışında CHANGELOG girişi + spesifikasyon bölümü (AGENTS §7).
- [x] **0.11 Eksik dil/çalışma zamanı özellikleri (Aşama 0 değerlendirmesi, v2.2.32):** jenerik `enum`, büyük `match` performansı, `dict[str, X]` hızı, `list[T]` ayırma/`str` birleştirme; bulgu listesi bu dosyaya eklenir `[K]`.
  **BULGULAR (ölçümlü):**
  1. **Enum varyantları öbek nesnesidir** (retain/release): süreç-içi ölçümle 68 varyantlı `match` yalnızca **2–4 ns/dağıtım** (ilk ölçümdeki "~20 ns" soğuk-başlangıç yükünden kaynaklanan hataydı, v2.2.37'de düzeltildi); performans sorunu yok. Token/AST türleri yine de düz `int` sabitleri + `kind` alanı olarak tutulur (düz-dizi AST kararı). Jenerik enum zaten var (v2.1.24).
  2. **`match` yalnızca enum varyantı kabul ediyordu** → v2.2.37'de skaler `match` eklendi (dogfood D1.5). `if/elif k == C` zincirleri süreç-içi ~1 ns/68 kol: `switch` indirgemesine gerek yok (ilk "~20 ns" ölçümü hataydı).
  3. **`dict[str, X]`**: Zig `StringHashMap`e 2,9× (bütçe içinde, düzeltme gerekmez).
  4. **`list[T]`/`str` birleştirme**: 1,3× (bütçe içinde). `list[int]` üçlü append tabanlı lexer 2,7×: önceden ayrılmış arabellek Aşama 1'de denenecek.
  5. **Dil kuralları (değişiklik yok):** `lowlevel` içinde sınıf kurma/`list[Sınıf].append` yok → bayt okuma ayrı işlevde; özellik üzerinde Optional daraltma yok → yerel değişkene al.

### 3.1 Karar (kullanıcı, 2026-11-18): temiz kütüphane kipi = (B) dahili `--selfhost-obj`

Deney `.ll` metnini elle işledi (`@main` yeniden adlandırma). `zig build nightly` için kalıcı çözüm gerekir; `noxc`de bugün `--emit-obj/--emit-static-lib` yalnızca mobil hedeflerde var. Seçenekler: **(A)** hosted hedefte `--emit-obj` açılır ve yeni bir `--lib-prefix <ön ek>` / modülde `main` simgesi atlanır ("kütüphane modülü": üst düzey kod çalıştırılmaz, `def`ler dışa aktarılır); **(B)** yalnızca `build.zig` için dahili bir `noxc selfhost-obj` alt komutu (kullanıcıya açılmaz); **(C)** `@export` dekoratörü + açık dışa aktarma listesi. Öneri: **(B)** ile başla (kullanıcı yüzeyi/AGENTS §16 riski yok), kanıtlanınca (A)'ya genelleştir.

## 4. Aşama 1 — Lexer (Nox)

Girdi: `compiler/lexer/{lexer,token,unicode_ident}.zig` (~1 400 satır, 68 token türü, girinti/dedent, f-string, kaçışlar, unicode tanımlayıcı). Çıkış ölçütü: tüm depo `.nox` dosyalarında Nox lexer çıktısı Zig lexer ile token-token aynı; hata konumu/mesaj golden'ları aynı; lexer iş yükü ≤ 3× Zig.

- [x] 1.1 Token türü tablosu tek kaynaktan (`selfhost/token_kinds.nox` ↔ `token.zig`) üretilir; sıra/anlam uyumu testle kilitlenir.
  **SONUÇ (v2.2.33):** token türü tablosu tek kaynaktan: `scripts/gen_selfhost_lexer.py` `token.zig` sırasından üretir, `--check` precheck + `zig build test`te kilitler.
- [x] 1.2 Çekirdek tarama: boşluk, yorum, satır sonu, `;`, girinti yığını, `indent/dedent/newline` kuralları (parantez derinliği dahil).
  **SONUÇ (v2.2.33):** çekirdek tarama (boşluk, yorum, CR/CRLF, `\` devamı, `;`, girinti yığını, parantez derinliği).
- [x] 1.3 Tanımlayıcı + anahtar sözcükler (+ unicode, `unicode_ident` tabloları).
  **SONUÇ (v2.2.33):** tanımlayıcı + anahtar sözcükler (üretilmiş `kw_lookup`) + Unicode (`UNI_START/UNI_CONT` ikili arama, `std.unicode` doğrulamasıyla aynı).
- [x] 1.4 Sayılar: int/float, `_` ayırıcı, hex/oct/bin, üs, taşma hataları.
  **SONUÇ (v2.2.33):** sayılar.
- [x] 1.5 Dizeler: tek/üç tırnak, kaçışlar, ham, bayt dizeleri, hata (kapanmamış dize).
  **SONUÇ (v2.2.33):** dizeler (tek/üç tırnak, ham `r""`, kapanmamış dize hataları).
- [x] 1.6 f-string ham belirteci (parser içi bölme Aşama 2'de).
  **SONUÇ (v2.2.33):** f-string ham belirteci.
- [x] 1.7 İşleçler ve `:=` kuralı (parantez dışında tek belirteç), `->`, `**=` vb.
  **SONUÇ (v2.2.33):** işleçler ve `:=` kuralı.
- [x] 1.8 Trivia (yorum/boş satır) kanalı — formatter için.
  **SONUÇ (v2.2.33):** trivia kanalı (`want_trivia`; CRLF boş satır çifte sayım huyu dahil birebir).
- [x] 1.9 C ABI sarmalayıcı: `nox_lex(src_ptr, len, out_buf)` + Zig tarafı `Token` yeniden kurma (kopyasız dilimler).
  **SONUÇ (v2.2.33):** C ABI (`nox_lex_run/buffer/trivia_*`, `selfhost_glue.Runtime.lex`/`lexWithTrivia`); `noxc-nightly --frontend nox tokens`.
- [x] 1.10 Farksal test: tüm depo + fuzz korpusu (`tests/fuzz`); hata yolları (bad.nox serisi) aynı tanı.
  **SONUÇ (v2.2.33):** farksal: 1 258 dosya + 4 mutasyon tohumu × 4 000 girdi (düz), `--trivia` ve `--json --trivia` (3 000 + 3 000 girdi); 0 fark; dört hata sınıfı da kapsandı.
- [x] 1.11 Perf: 1 MB sentetik kaynak, ≥ Zig'in 1/3 hızı; bellek ≤ 2×.
  **SONUÇ (v2.2.33):** perf: 0,72 MiB stdlib metni Zig 3,6 ms, Nox 7,6 ms (**2,12×**), Token dizisine dönüşüm dahil 8,1 ms (**2,26×**); ham arabellek 40 B/token (Zig 56 B/Token).
- [x] 1.12 `--frontend nox` ile lexer'ın nightly'de varsayılan yapılması `[K]` (kapanış raporu: fark sayısı 0, perf, bellek).
  **KARAR (kullanıcı, 2026-11-18) ve SONUÇ (v2.2.34):** nightly'nin amacı self-hosting olduğundan Nox lexer'ı `noxc-nightly`de VARSAYILANDIR (`--frontend zig` Zig lexer'ına döner). `lexer.hook` (Zig `lexer.zig`) tokenize/tokenizeWithTrivia/tokenizeCapturingSpan çağrılarının arkasına Nox lexer'ını takar; `nightlyMain` tüm derleyiciyi 256 MiB yığınlı iş parçacığında ve tek Nox çalışma zamanıyla koşturur. Tüm hat kanıtı: 997 fixture için `check` çıktısı ve 60 örnekte `build` `.ll` metni kararlı `noxc` ile BAYT-BAYT aynı; `frontend_diff.py --component check` 1 258 dosyada 0 fark. CI: `lex-bench --max-ratio=3.0`.
- [x] 1.13 Belge + CHANGELOG + spesifikasyon bölümü.
  **SONUÇ (v2.2.33):** belge + CHANGELOG [2.2.33] + spesifikasyon §3.476.

### 4.1 Aşama 1 tam-geçiş denetimi (v2.2.35)

Değişmez kurala (§0) göre Aşama 1 yeniden denetlendi: (1) **yüzey/çıktı alanları:** tüm token alanları, trivia, TÜM hata kodları ve hata span'ı (bayt/satır/sütun/bitiş) Zig ile aynı (`tokens` çıktısına bayt aralığı eklendi, farksal test kapsıyor); açık eksik **yok**. (2) **Nox kuralları:** statik tipli, ownership sözdizimsiz; `lowlevel` yalnızca bayt okumada; token türü sayıları şablonla (modül global'i değil) — gerekçesi spesifikasyon §3.476. (3) **Performans:** 2,2×/2,35× ≤ 3× (CI kapısı). (4) **Bellek:** 60 tur düz/trivia/hata yolu + yıkım, Debug çalışma zamanında sızıntı raporu boş (`tests/cli/selfhost_obj_test.zig`; testin sızıntıyı gerçekten yakaladığı bilerek sızdıran harness ile doğrulandı). Denetimde bulunan iki eksik (hata span'ında bayt konumları; sızıntı testi yokluğu) bu sürümde kapatıldı.

## 5. Aşama 2 — Parser ve AST (Nox)

Girdi: `parser.zig` (~3 000 satır) + `ast.zig` (~640) + `ast_dump.zig`. Çıkış ölçütü: `--dump` çıktısı depodaki tüm dosyalarda Zig ile özdeş (`tests/golden/cases/*.ast.expected` dahil); sözdizimi hata konum/mesajları aynı; desugarlar (tuple açma, `match`, `defer`, dekoratör, dict/list comprehension, f-string bölme, lambda) birebir.

- [x] 2.1 (v2.2.40; tasarım: `project/selfhost-ast-tasarimi-2026-11.md` — düz-dizi temsil, ölçümlü karar) AST sınıf hiyerarşisi tasarımı (`selfhost/ast.nox`): ifade/deyim birleşim tipleri (sınıf hiyerarşisi + `kind` alanı; jenerik enum gerekirse dil işi `[K]`).
- [x] 2.2 (v2.2.42) Token akışı okuyucusu (Aşama 1 çıktısı ya da yerel lexer), `peek/advance/expect`, hata kurtarma kuralları (Zig ile aynı).
- [x] 2.3 (v2.2.42) İfade ayrıştırma: öncelik tırmanışı, üçlü, lambda, comprehension, `await/spawn`, çağrı/indeks/öznitelik, anahtar kelimeli argüman.
- [x] 2.4 (v2.2.42) Deyimler: atama/artırılmış/`:=`, `if/while/for/try/with/match`, `def/class/protocol/enum`, `import`, `defer`, `global/nonlocal`.
- [x] 2.5 (v2.2.42) Tip ifadeleri: basit, jenerik, `T | None`, fonksiyon tipleri.
- [x] 2.6 (v2.2.42) Parser içi desugarlar (tuple açma `__nox_tup_*`, `match` konu geçicisi, sınıf sabitleri, `__infer`).
- [x] 2.7 (v2.2.42) f-string bölme + iç ifade ayrıştırma.
- [x] 2.8 (v2.2.42) Span/konum sistemi (`Span`, deyim başlangıç/bitiş) birebir.
- [x] 2.9 (v2.2.42) AST dökümü (`ast_dump` eşdeğeri; Nox yazıcısı `selfhost/ast_schema.nox`) + `noxc-nightly parse-nox` aracı (`noxc ast --full` ile bayt-bayt aynı).
- [x] 2.10 (v2.2.42) Hata iletileri ve `syntax_report`: konum + işaretçi gösterimi aynı.
- [x] 2.11 C ABI: AST'nin Zig tarafına geçişi — **karar noktası `[K]`:** (a) Nox'un AST'yi bayt tamponuna serileştirmesi + Zig'in okuması (parser sınırı), ya da (b) Aşama 3'e kadar yalnızca doğrulama aracı olarak kalması (Zig checker Zig AST'siyle çalışır). Önerilen: (b) ile başla, checker Nox'a geçerken (a).
  **KARAR (2026-11-18, kullanıcı "gerçek selfhost için hangisi" diye sordu; öneri + uygulama):** **(b)**. Self-hosting'in bitiş durumunda AST Zig'e hiç geçmez (Nox parser → Nox checker); (a) iki dilde 100+ düğüm türü için geçici serileştirme olurdu. Parser doğruluğu `noxc ast` dökümü farksal eşitliğiyle kanıtlanır; tek köprü checker sonrası tiplenmiş AST sınırında (3.14) kurulur.
- [x] 2.12 (v2.2.44) Farksal test: AST dökümü eşitliği (tüm depo + mutasyonlu girdiler + `tests/fixtures/parser_edge`/`fmt_edge`), sözdizimi hata korpusu (hata iletisi bayt-bayt), `noxc fmt` çıktı eşitliği (depo 1 325 dosya + 3 825 mutasyonlu girdi; `frontend_diff.py --component fmt`).
- [x] 2.13 (v2.2.44; kullanıcı kararı 2026-11-19: "hepsini Nox'ta yazalım" — AST çözücüsü yok, biçimlendirici Nox AST'si üzerinde yazıldı) İlk "Nox ile üretilen araç": `noxc-nightly fmt` = Nox lexer + Nox parser + Nox biçimlendirici (`selfhost/formatter.nox`, `compiler/fmt/formatter.zig`in birebir portu; `--frontend zig` ile Zig yolu). Bütçe (`fmt-bench`): süre 2,1× (≤3×), bellek 0,20× (≤2×); sızıntı testi yeşil.
- [x] 2.14 (v2.2.42) Perf ≤ 3× Zig (ölçülen 1,6–1,7× — `noxc-nightly parse-bench`, 0,96 MiB stdlib+selfhost, ReleaseFast); bellek ≤ 2× (0,31×: 16,1 MB canlı vs Zig arena 51,5 MB); sızıntı/çifte serbest bırakma testi (Debug çalışma zamanı, 30 tur + hata yolları); derin ifade: 10 bin iç içe `(` Zig ile aynı hata iletisi, 300 iç içe blok / 3 000 zincirli öznitelik+çağrı / 6 000 terimli toplam sorunsuz.
- [x] 2.15 (v2.2.42) Belge + CHANGELOG + spesifikasyon §3.479.

### 5.1 Aşama 2 ilerleme notu (v2.2.41)

Tamamlanan altyapı (tasarım: `project/selfhost-ast-tasarimi-2026-11.md`): **2.0** oracle `noxc ast --full`; **2.A** `scripts/gen_selfhost_ast.py` → `selfhost/ast_schema.nox` (59 tür: düz-dizi şeması, oluşturucular `mk_*`, Zig'le BİREBİR `d_*` yazıcıları; `--check` precheck + `zig build test`te); **2.B** Zig `ast.Module` → düz diziler yansıma kodlayıcısı (`compiler/parser/ast_flat.zig`) + `noxc-nightly ast-roundtrip`: Nox yazıcısının çıktısı depodaki 1 258 dosya + mutasyonlu girdilerde `ast --full` ile **bayt-bayt aynı** (`frontend_diff.py --component astdump`, `zig build frontend-diff-test`). Birleşik giriş `selfhost/selfhost.nox` (lexer + AST şeması, tek nesne). **Sırada:** parser çekirdeğinin (2.2–2.8, 2.10) Nox'a işlev-işlev taşınması — hepsi tamamlanmadan 2.x `[x]` yapılmaz.

## 6. Aşama 3 — Tip denetleyici (Nox)

Girdi: `compiler/typecheck/` (12 dosya, ~16 600 satır; `checker.zig` 12 640 satır tek başına) — en büyük ve en riskli aşama. Çıkış ölçütü: ~330 typecheck golden'ında aynı tanı (konum + metin); tüm doğru programlarda aynı tiplenmiş AST, aynı monomorphization listesi, aynı `infer_types`/`expr_rewrites` sonuçları.

Alt aşamalar (her biri ayrı kapanır, bir önceki bitmeden sonrakine geçilmez):

- [x] 3.1 Tip temsili (`types.zig` eşdeğeri), tip eşitliği/atanabilirlik, `typeText` — **v2.2.66.** `selfhost/types.nox`: düz sütun tablosu `TT` + `TypeId` + hash-consing (yapısal eşitlik = TypeId eşitliği; `types.eql` ⇔ `id==id`) + derleme-ömürlü `SymbolId` intern havuzu (R2-G.1/G.2, R2-J.1/J.3 kararları); 18 `Type` varyantı, `FixedIntKind` (bitWidth/isSigned/fitsValue/ad), `format` (= `typeText`), `appendMangled` (Zig tarafı tek doğruluk kaynağı olarak `types.zig`e taşındı; checker çağırır), `isNumeric`/`isBitwiseEligible`, sınıf hiyerarşisi (`creg/cbase/cmix`) + `isSubclassOf`, `assignable` (eql, float←int, taban-sınıf kovaryansı, `T|None` otomatik sarma), `ty_validate` invariantları (DAG sırası, havuz aralıkları, hash tablosunda tam-bir-kez). Kanıt: `noxc-nightly types-diff <adet> <tohum>` (rastgele tip ağaçları; format/mangle/yüklemler/eql⇔TypeId/assignable (referans = `Checker.assignable`)/FixedIntKind/yeniden-kurmada kimlik kararlılığı/invariant; mutasyon testiyle fark yakaladığı doğrulandı) + `types-bench` (ReleaseFast: yapısal Zig iş yüküne göre **0,72×** süre, 148 KB canlı vs 1,2 MB arena; sağlama toplamları EŞİT). **Kapsam sınırı (başka alt aşamalara bilerek devredildi):** `assignableOrCoerce`/`classSatisfiesProtocol` (protokol kutulama yeniden yazımı: 3.4/3.6), `typeToTypeExpr` (AST üretir: 3.6), `Backend`/`Profile` seçenekleri (sürücü/checker seçenekleri: 3.12/Aşama 5). `func` tipi kurarken önce çocuklar kurulur (tek `tmp` alanı; iç içe `begin` yok).
- [x] 3.2 Kapsam/sembol tabloları, `declareVar`, modül düzeyi global terfi — **v2.2.67 (tablolar) + v2.2.68 (`collectModuleGlobals`).** `selfhost/typecheck.nox.in`→`typecheck.nox`: `Map2` (tamsayı anahtarlı, ekleme sıralı, ölü işaretli açık adresleme; `dict[str,..]` yok), `Scope` (declare/lookupLocal/lookup + yakalama kaydı/existsInChain; düz tablolar), `declare_var` (aynı kapsamda farklı tiple yeniden bildirim reddi, sınıf↔sınıf ARC-dışı serbestliği; `cnonarc` sınıf sütunu), `module_globals`/`module_int_consts` + `collect_module_globals` (bildirilen tip + değişmez tamsayı sabiti + yeniden atananları düşürme, `stmts_assign_name`). Kanıt: `ck-diff scope` (GERÇEK `checker.Scope` + declareVar referansı, mutasyon testiyle doğrulandı), `ck-diff assign` (552 dosya, 31 135 ad), `ck-diff bench` (derin zincir 1,03×, sığ 0,42× Zig). **Not:** `collect_module_globals` bildirilen tipi `type_expr_to_type` ile çözer; o işlevin tam yüzeyi (tuple/jenerik/protokol/qualified/func/optional/list/dict/`ptr[T]`) 3.3–3.12'de ilgili tablolarla birlikte büyür ve her biri orada izlenir (3.3 satırına bakın).
- [x] 3.3 Temel ifadeler/deyimler: literal, aritmetik, karşılaştırma, atama, kontrol akışı, fonksiyon çağrıları — **v2.2.68..v2.2.108.** **Kapsam-kapılı yöntem:** Nox `check_module` kapsam dışı HER yapıda `CkUnsupported` fırlatır (durum 2); tüm temel ifadeler, deyimler, kontrol akışı, iç içe `import`/`from ... import` (`stmt_kind#15` → `0`, v2.2.108) ve `set()` beklenen-tip çıkarımı (v2.2.108) tamamlandı (`ck-diff checkm` 1101/1101 %100,0).
- [x] 3.10 yerleşik metotlar — **v2.2.74..v2.2.108:** list/dict/str/bytes/Task/Channel/set metotları, `str#prelude`, `check_call#prelude`, `set()` 0-arg çıkarımı (v2.2.108), `check_call#intrinsic`, ptr/lowlevel ailesi, işlev-tipli yerel çağrısı (`check_call#fnvalue`).
- [x] 3.13 spawn — **v2.2.84..v2.2.106:** `spawn f(...)`, `spawn mod.fn(...)` / `spawn obj.method(...)` (`__spawn_{cls}_{attr}`, v2.2.106), `SpawnSharedMutation` / `MutGraph` / `SpawnFlow` (v2.2.102), `hoist_nested_async` (v2.2.107).
- [x] 3.11 lowlevel/ptr/kurucular (`v2.2.82..v2.2.105`) — `lowlevel:`, `adopt(p)`, `defer`, `extern def` + `@ffi.*`/`@capability.requires` (v2.2.103).
- [x] 3.9 hata yönetimi deyimleri (`v2.2.81..v2.2.107`) — `raise`/`try`/`except`/`finally`/`with`/`del`, noktalı `except`, `async with`.
- [x] 3.8 async (`v2.2.73..v2.2.107`) — `async def`, `await`, `async for`, `async with`, `hoist_nested_async`.
- [x] 3.12-hazırlık (`v2.2.72..v2.2.108`): `ck-diff checkm` birleşik-modül köprüsü — `typecheck_cases` 347/347, `stdlib` 87/87, `codegen_cases` 667/667 (%100,0).
- [x] 3.4 Sınıflar (`v2.2.71..v2.2.105`) — basit sınıflar, tekli/çoklu kalıtım, `mixin_flatten_run`, `derive_run`, `@staticmethod`/`@classmethod`/`@property`, `class_attr_promote_run`, jenerik sınıflar, enum. (Yalnız `>=2` atanmamış alan Zig HashMap sırası nedeniyle kapsam dışı.)
- [x] 3.5 Optional daraltma (`if x is not None`, `and/or/not`, döngü), `Optional` kuralları — **v2.2.104 (spec §3.537)** (`guard_normalize_run`, `collect_narrows`/`apply_narrows`/`invalidate_narrow_*`, Optional `==`/`!=`, `check_binary#1/#2` → `0`).
- [x] 3.6 Jenerikler/protokoller: monomorphization, kısıtlar, `ast_clone` — **v2.2.96 dilim A** (`tuple[...]` sentezlenen sınıf + `mangle_name`, `tuple_lit` + beklenen-tip yayılımı, `t[k]`/`len(t)`, `ternary`, `list_comp`/`dict_comp` + `restore_comp_scope` + `comp_depth` lambda kapısı, `slice`; spec §3.529); **v2.2.97 dilim B** (Zig eşleniği AST klonlama/ikame `type_to_type_expr`/`subst_*` + jenerik sınıflar `class Box[T]:`/`Box[int]`/`Box[int](...)`/`from`+`mod.Box[int]`+`mod.Box[int](...)`/`class Sub(Base[int]):`; `ck_gen --generic-cls`, `tests/fixtures/ck_edge/generic_cls/`, `ck_mutants_generic_cls.py` 45/45 yakalandı, `class#generic` 26 → 0; spec §3.530); **v2.2.99 dilim C** (jenerik işlevler `def f[T](...):`/`f[int](...)`/`mod.f[int](...)`/`unify_type_expr`/lambda çıkarımı + jenerik metodlar `def m[T](self, ...):`/`obj.m(...)`/`obj.m[T](...)`/`self.m[T](...)`; `ck_gen --generic-fn`, `tests/fixtures/ck_edge/generic_fn/` 40 dosya, `ck_mutants_generic_fn.py` 45/45 yakalandı, `class#generic_method` 5 → 0, `register_func#2` 29 → 13; spec §3.532); **v2.2.100 dilim D** (`__nox_*` prelude jenerik tipleri + `try_desugar_prelude_call`/`short_circuit_any_all` + `protocol_def` monomorfik & heterojen kutulama `ensure_protocol_base`/`ensure_protocol_box`/`assignable_or_coerce`; `ck_gen --prelude-proto`, `tests/fixtures/ck_edge/prelude_proto/` 27 dosya, `ck_mutants_prelude_proto.py` 41/41 yakalandı, `type_expr_generic#prelude`/`check_call#prelude`/`toplevel#9` → 0; spec §3.533).
- [x] 3.7 Kapanışlar, iç içe `def`, `nonlocal` (`nonlocal_desugar`), lambda, `call_expand_apply` — **v2.2.94 dilim A** (spec §3.528) + **v2.2.106 Paket 2 (spec §3.539):** `nonlocal_desugar_run` (`nl_has_nonlocal` hızlı yolu + tam hücre dönüşümü), `stmt_kind#nested_features` → `0` (`allow_await`/`is_async` yayılımı), `spawn#attribute` → `0` (`resolve_spawn_attr_callee` / `__spawn_{cls}_{attr}` thunk), `lambda`/`defer` `grow_stmt_gate` temizliği; `ck_gen --nonlocal` (3000), `ck_edge/nonlocal` (24), `ck_mutants_nonlocal.py` (20/20 yakalandı).
- [x] 3.8 Jeneratörler/async (`generator_desugar`, `hoistNestedAsync`, `spawn` kuralları) — **v2.2.107 Paket 3 (spec §3.540):** `generator_desugar_run` / `GdPass` (`yield`/`yield from`/`Generator[Y, S]`/`try`/`with`), `__nox_cell_of`/`__nox_get`/`__nox_for_iter`, `check_lazy_for` cleanup `close()`, `async_for`/`check_async_with`, `hoist_nested_async` (`stmt_kind#nested_async` → `0`); `ck_gen --gen-async` (3000), `ck_edge/gen_async` (20), `ck_mutants_gen_async.py` (18/18 yakalandı); `ck-diff checkm` **347/347 (%100,0 kapsam, `unsupported=0`)**.
- [x] 3.9 Enum/`match`/`derive`/dekoratör işlemleri — **v2.2.104 (spec §3.537):** `enum`/`match` (`class#enum`, `check_stmt#3`, `matrix_exhaustive`, jenerik enum çıkarımı) ve `@staticmethod`/`@classmethod`/`@property`/`@x.setter`; **v2.2.105 (spec §3.538):** `@dataclass`, `@derive("order"|"copy"|"json")`, `@repr("C")`/`@packed` (`class#decorators` → `0`) ve metot dekoratörleri (`class#method_features` → `0`).
- [x] 3.10 Standart kütüphane çağrı kuralları: yerleşikler, str/list/dict/set metodları, `nox.*` yerleşik sihirli işlevler — **v2.2.101..v2.2.108** (`set()` 0-arg çıkarımı v2.2.108 ile tamamlandı).
  - **v2.2.101 (spec §3.534):** imza özellikleri (varsayılan parametreler, `*args`, `**kwargs`, `kw_only`/`pos_only`, `*`/`**` açılım, `spawn` kapsamı) + `Expr.bytes_lit`/`__nox_bytes_repr` + `ck_mutate.py` izole önbellek/çıkış kodu 3 (`23/23` mutant, `18` kip `ck_regress` + depo `files=1647 unsupported=353 accepted=483 rejected=811`).
  - **v2.2.102 (spec §3.535):** tam `bytes` (+ `str#prelude`), `spawn#shared_arg` (`SpawnSharedMutation` + `MutGraph` + `SpawnFlow` + `return_alias_effects`) ve üst-düzey fonksiyon dekoratörleri (`register_func#2`, `@capability.requires`, `__nox_reflect_*`) (`27/27` mutant, `19` kip `ck_regress` + depo `files=1667 unsupported=286 accepted=515 rejected=866` + `checkm` `files=347 unsupported=110 accepted=70 rejected=167`).
  - **v2.2.103 (spec §3.536):** `class#consts` (`class_attr_promote_run`, `receiver_class_name`), `extern#decorators` (`@ffi.escape`/`noescape`/`callback`/`errors`/`@capability.requires`) ve `check_call#intrinsic` (`nox.http.serve*` 12 varyant + `nox.thread.start`/`pool_run`) + `h3_server.zig` GOAWAY kapanış düzeltmesi (`27/27` mutant, `20` kip `ck_regress` + depo `files=1689 unsupported=212 accepted=535 rejected=942` + `checkm` `files=347 unsupported=76 accepted=76 rejected=195`).
  - **v2.2.104 (spec §3.537):** `toplevel#2` (`type_alias_run`), `check_stmt#2`/`#1` (`:=` + tuple açma + `divmod`), `check_binary#1`/`#2` (Optional daraltma + `guard_normalize` + dunder operatörler), `class#method_features` (`@staticmethod`/`@classmethod`/`@property`/`@x.setter`) ve `class#enum` + `match` (`matrix_exhaustive`, jenerik enum çıkarımı) (`28/28` mutant, `21` kip `ck_regress` + depo `files=1712 unsupported=123 accepted=576 rejected=1013` + `checkm` `files=347 unsupported=36 accepted=85 rejected=226`, %89,6 kapsam).
  - **v2.2.105 (spec §3.538):** Paket 1 — `mixin_flatten_run` (`class#bases`, `class#explicit_base_call`), `derive_run` (`class#decorators`), `class#method_features`, `index_call_fixup_run` + `bound_method_fixup_run` (`attr#bound_method`, `check_call#bind_method`), `elem_grow`/`list_extend`/`list_sort_kwargs`/`dict_items`, `lowlevel` + `adopt`, `try#dotted`, `enumerate`/`zip` kaynaşımı ve 7 dunder kapısı (`28/28` mutant, `22` kip `ck_regress` + depo `files=1746 unsupported=59 accepted=618 rejected=1069` + `checkm` `files=347 unsupported=14 accepted=89 rejected=244`, **%96,0 kapsam**).
  - **v2.2.106 (spec §3.539):** Paket 2 — `nonlocal_desugar_run`, `stmt_kind#nested_features`, `spawn#attribute` (`resolve_spawn_attr_callee`) ve `lambda`/`defer` `grow_stmt_gate` temizliği (`20/20` mutant, `23` kip `ck_regress` + depo `files=1776 unsupported=38 accepted=637 rejected=1101` + `checkm` `files=347 unsupported=11 accepted=89 rejected=247`, **%96,8 kapsam**).
  - **v2.2.107 (spec §3.540):** Paket 3 — `generator_desugar_run` / `GdPass`, `__nox_cell_of`/`__nox_get`/`__nox_for_iter`, `check_lazy_for` cleanup `close()`, `async_for`, `check_async_with`, `hoist_nested_async` (`18/18` mutant, `24` kip `ck_regress` + depo `files=1800 unsupported=3 accepted=650 rejected=1147` + `checkm` `files=347 unsupported=0 accepted=89 rejected=258`, **%100,0 kapsam**).
  - **v2.2.108 (spec §3.541):** Aşama 3 kapanış paketi (`3.14 [K]` hariç) — tembel `Map2`, `GdPass` `mk_Assign(..., {{NONE}})`, `check_nested_def` `cap_id`/`fn_path`, `set()` 0-arg çıkarımı ve iç içe `import`/`from ... import` (`6/6` mutant, `24` kip `ck_regress` + depo `files=1820 unsupported=2 accepted=655 rejected=1163`, `checkm` 1101/1101 %100,0).
- [x] 3.11 `index_call_fixup`, `bound_method_fixup`, `guard_normalize`, `class_attr_promote` geçişleri — **v2.2.103–v2.2.105** (`class_attr_promote_run`, `guard_normalize_run`, `index_call_fixup_run`, `bound_method_fixup_run` tamamlandı).
- [x] 3.7 Kapanış/iç içe def/lambda/defer: **v2.2.94 dilim A** (spec §3.528) + **v2.2.106 Paket 2** (spec §3.539) ile `nonlocal` ve `nested_features` tamamlandı; `nested_async` Aşama 3.8'de, `check_nested_def` `cap_id`/`fn_path` düzeltmesi v2.2.108'de tamamlandı.
- [x] 3.4b Tekli sınıf kalıtımı (`v2.2.88..v2.2.105`) — tekli/çoklu kalıtım, `super()`, `mixin_flatten_run`, `class_attr_promote_run`, dekoratör/jenerik sınıf tamamlandı.
- [x] 3.12 Modül yükleme/çözümleme (`module_loader`, `__all__`, from-import, paket yolu): **v2.2.83 dilim A**, **v2.2.87 dilim B** (spec §3.521), **v2.2.103** (`check_call#intrinsic`), **v2.2.108** (`stmt_kind#15` → `0`, AST import/reexport tamam), **v2.2.113 (spec §3.546):** `__all__` (`requirePublic` 8 nokta, `validateModuleExports`, `type_alias` kapıları; `tests/fixtures/ck_exports/`) ve `check_identifier#fromimport` (Zig paniği düzeltildi: işlev olmayan `from` adı değer olarak → `undefined variable`).
- [x] 3.13 Tanı biçimi (`v2.2.68..v2.2.108`): hata kodu + konum + span + "çıkarım notu" (`:=`), tüm farksal korpuslarda Zig ile özdeş.
- [x] 3.14 Tiplenmiş AST'nin Zig codegen'e verilmesi — **karar `[K]` (kullanıcı): geçici bellek-içi serileştirme köprüsü** (`ast_flat`/`ast_unflat` + `CG.meta`, `compiler/selfhost_ck_bridge.zig`). **v2.2.109 (spec §3.542):** `noxc-nightly --checker zig|nox` (varsayılan `zig`); `ck-diff ir` QBE + LLVM `661/661` bayt-bayt (`diff_ir=0 nox_err=0`), `build` tanı çıktısı `355/355` özdeş, `ck_regress` 24 kip + depo yeşil. **v2.2.110 (spec §3.543):** `--deny-capability` Nox'ta (286/286 matris); **v2.2.111 (spec §3.544):** freestanding/mobil/wasm/backend kuralları Nox'ta; `--checker nox` tüm hedeflerde (1114 dosya × 9 yapılandırma `checkm` fark 0, `ck_regress` hedef matrisi).**v2.2.114 (spec §3.547):** çok modüllü IR paritesi (`ck_multimod`, nox-packages 905 dosya iki backend `900/905`, kalan Zig-ret).
- [x] 3.15 Farksal (`v2.2.108`): `ck-diff checkm` üzerinde `typecheck_cases` (`347/347`), `stdlib` (`87/87`), `codegen_cases` (`667/667`) = **1101/1101 (%100,0, `unsupported=0`)**; `24` kip × `1500` + depo (`1820` dosya, `0` uyuşmazlık; yalnız `2` Zig referans tuhaflığı: `lambda#captures_order` ve `check_identifier#fromimport`).
- [x] 3.16 Perf ve bellek bütçesi (`v2.2.108`): tembel `Map2` sonrası `ReleaseFast` (`87` stdlib dosyası): `noxc check` `1.13s` / `14,4 MiB` RSS; `noxc-nightly ck-diff checkm` **`0.53s` / `35,7 MiB` RSS** (≤ 2× Zig hedefinin çok altında); `NOX_RC_STATS=1` (`5` stdlib): `alloc=64244 free=64244` (`0` sızıntı).
- [x] 3.17 Belge + CHANGELOG + spesifikasyon (`v2.2.108`, spec §3.541).

## 7. Aşama 4 — Sahiplik analizi ve kod üretimi (Nox)

> **Güncel tam plan: `project/selfhost-asama4-plani-2026-11-29.md` (K1–K7 onaylı 2026-11-30). Canlı durum: `project/selfhost-codegen-devir-notu.md`. [x] 4.0 altyapı (v2.2.119) … [x] 4.13 (v2.2.184): Aşama 4 TAMAM — aşağıdaki taslak maddeler o planda kapandı.** Aşağıdaki liste ilk taslaktır; dilimler ve ölçüler orada güncellendi (HPy kaldırıldı, 28 dosya / 31,5k satır, 664 IR anlık görüntüsü).

Girdi: `compiler/ownership/` (~900) + `compiler/codegen_qbe/` (28 dosya, ~31 800 satır). Çıkış ölçütü: 645+ IR anlık görüntüsünün hepsi **bayt-bayt aynı** (QBE) ve LLVM çıktısı fixture korpusunda davranış-eşdeğer; ASAP/ARC kararları (`explain`) aynı; sızıntı/çift-serbest testleri yeşil.

- [ ] 4.1 QBE/LLVM metin yazıcıları (`qbe_emit`, `llvm_emit`): çıktı biçimlendirici, geçici/etiket üretimi.
- [ ] 4.2 Tip düzeni (`layout`, `types`, `abi`, `mi_layout`): sınıf/liste/dict/str düzeni, vtable.
- [ ] 4.3 İfade/deyim codegen (`expr`, `stmt`, `calls`): çağrı kuralları, kısa devre, indeks, dilim.
- [ ] 4.4 Sahiplik: retain/release, ASAP/ARC kararları, `local_escape`, arena/yığın terfisi, hareket analizleri (`optimizations`, `ownership`).
- [ ] 4.5 İstisnalar/`finally`/`with`/`defer` (`exceptions`).
- [ ] 4.6 Kapanışlar, jeneratörler, async/thread (`closures`, `async_thread`).
- [ ] 4.7 Satır içi açma (`inlining`), tüketen sözleşme klonları, `ref_params`.
- [ ] 4.8 HTTP/FFI/HPy/decorator ara kodları (`http_intrinsics`, `ffi_callback`, `hpy_sigs`, `decorators`).
- [ ] 4.9 Modül global durumu (`shared_globals`, `globals`), `dyn_share`.
- [ ] 4.10 Hedefler: wasm/freestanding/mobil farkları, `wasm_abi_table`.
- [ ] 4.11 Farksal: IR anlık görüntüleri bayt-bayt, fixture korpusu iki backend, `explain` çıktıları, sızıntı testleri.
- [ ] 4.12 Perf: derleme süresi ≤ 2× Zig, bellek ≤ 2×.
- [ ] 4.13 Belge + CHANGELOG + spesifikasyon.

## 8. Aşama 5 — Sürücü ve araçlar (Nox)

Ayrıntılı plan (K1–K6 onaylı, 2026-12-04): `project/selfhost-asama5-plani-2026-12-04.md`; komut × bayrak matrisi: `project/selfhost-asama5-matris-2026-12-04.md`.

- [x] 5.0 Altyapı — **v2.2.185.** `zig-out/bin/noxc-nox` (bağımsız Nox sürücüsü; yardım/sürüm/global bayraklar birebir), `scripts/cli_diff.py` + `cli_mutants.py`, `NOXC_BIN`, `nox.os.write_stdout/write_stderr/executable_path`.
- [x] 5.1 `noxc check/build/run/test/fmt/explain/expand` sürücüsü Nox'ta (clang/qbe/zig çağrıları `nox.process`) — **v2.2.186–v2.2.193** (5.1a check, 5.1b/c build/run + hedefler, 5.1d araç komutları + Host ABI; `checkNoLowlevelEscape` v2.2.193).
- [x] 5.2 Paket sistemi: `nox.json`, kilit dosyası, `fetch/update/add/delete/publish/search/login/install` (mevcut CLI testleri aynı) — **v2.2.194** (5.2a), **v2.2.195** (5.2b `publish`/`login`/`logout`/`whoami` + `sign`/`sbom`).
- [x] 5.3 `noxc upgrade`/imza/SBOM/doğrulama — **v2.2.198** (`selfhost/upgrade.nox`; imza/SBOM 5.2b'de).
- [x] 5.4 LSP/bindgen — **kapsam dışı (K3 onaylı, 2026-12-04):** Zig'de kalır; taşınması Aşama 7.6'nın işi.
- [x] 5.5 CLI davranış testleri (yardım ekranı, hata mesajları, çıkış kodları) aynı — **v2.2.201** (`zig build cli-test` + `NOXC_BIN`, `cli_diff` 749 çağrı 0 fark).
- [x] 5.6 **`build.nox` programlanabilir derleme sistemi** — **v2.2.202** (`selfhost/buildscript.nox`, `nox.build`, K1–K5 belge önerileriyle; spec §3.629) (kullanıcı kararı 2026-11-30): `nox.json` kalıcı bildirimsel manifest olarak kalır, `build.nox` isteğe bağlı
  adım grafiği; betik kısıtlı yetenek profilinde çalışır, yan etkiler yalnız `nox.build` API'siyle bildirilir (`noxc build --plan`). Tam plan ve açık kararlar
  `[K1]–[K5]`: `project/build-nox-tasarimi-2026-11-30.md` (alt aşamalar 5.6.0–5.6.6).
- [x] 5.7 Perf + bellek kapanışı — **v2.2.203** (`scripts/cli_perf.py`: uçtan uca 0,98–1,03×; sürücü-tek selfhost 1,48× süre / 0,57× RSS; spec §3.630).
- [x] 5.8 Belge — **v2.2.204** (`docs/internals/architecture.md` + `testing.md` noxc-nox bölümleri, `selfhost/README.md`, spec §3.631).

**Aşama 5 bitti (v2.2.185–v2.2.204).** Sıradaki iş (kullanıcı kararı, 2026-12-08): runtime/stdlib darboğazları (`nox-perf-suite` yeniden ölçümü), ardından selfhost aşama aşama hız/RSS fazı (hedef Nox/Zig ≤ 1×) ve kod üreteci darboğazları, sonra Aşama 6–7.

## 9. Aşama 6 — Sabit nokta ve devralma

- [x] 6.1 (v2.2.214) `scripts/bootstrap.sh`: stage0 (Zig'li noxc) → stage1 (stage0 ile derlenmiş Nox noxc) → stage2 (stage1 ile) → stage3; **stage2 ≡ stage3 bayt-bayt**.
- [x] 6.2 (v2.2.214; CI `bootstrap-fixed-point`, ölçüm: LLVM 0,93×, QBE 0,90×) CI'da zorunlu sabit-nokta testi; ikili boyut ve derleme süresi bütçesi (Nox-noxc ≤ 2× Zig-noxc süresi).
- [x] 6.3 (v2.2.214; `scripts/selfhost_corpus.sh`: `zig build test` ikili grupları `-Dnoxc-bin`/`NOXC_BIN` ile stage3, `cg_e2e` iki backend 692/692) Nox-noxc'nin `zig build test` korpusunun tamamını geçmesi (iki backend).
- [x] 6.4 (v2.2.216) Üretim varsayılanına geçiş kararı `[K]` (Zig tohumu bootstrap-only kalır). Yayımlanan `noxc` = `scripts/bootstrap.py --backend llvm --seed release` stage3'ü (dört platform, `release.yml`; paketlenen ikiliyle duman testi). `noxlsp` Zig'de kalır.
  **Karar (kullanıcı, 2026-12-08):** önce Nox sürücüsünün Windows desteği, sonra üç platformda birlikte geçiş. 7.3 tohumu = önceki sürümün release `noxc` ikilisi (SHA256 sabitli indirme; Rust modeli), Zig tohumu arşiv yedeği.
  **Windows ön koşulu (v2.2.215):** `noxc-nox` Windows'ta yerel derlenir (`zig build noxc-nox`; `noxc-nightly` Windows'ta gerekmez) ve `cli_diff` Windows'ta Zig `noxc` ile eşittir (749 çağrı; 15 satır `pty`/`git` nedeniyle atlanır). Kapatılan boşluklar: Windows yol anlambilimi (`project.is_absolute/join/dirname/resolve_path_windows`, paket göreli yolu), `install`/`upgrade` `.exe` yerleşimi ve `PATH` ipucu, kullanıcı arayüzü dili (`GetUserDefaultUILanguage`), `extern def ... from "c"` (MinGW'de `-lc` yok), Windows `process.run` zaman aşımı (Zig std uygulamıyordu: izleyici iş parçacığı + `TerminateProcess`), kapalı loopback portunda `Timeout` yerine `ConnectionRefused` (yığın SYN'i ~2 sn yeniler; loopback deneme sınırı Windows'ta 4 sn), deterministik PE (`-Wl,--no-insert-timestamp`). Bilinçli kalan iki fark: Zig std Windows'ta `Unexpected`/`BadPathName` der, Nox doğru adı verir (`cli_diff` yalnız Windows'ta eşler; kullanıcı kararı 2026-12-08). `run --sandbox` Windows'ta iki sürücüde de açık hatayla reddedilir; AppContainer + Job Object ayrı tasarım işi (ADR-010).
- [x] 6.5 (v2.2.216) Yeniden-bootstrap rehberi (tohum güncelleme prosedürü) + yedek tohum ikilisi arşivi: `docs/internals/bootstrap.md`, `scripts/update_seed.py` (GitHub varlık özetlerinden `seed.lock`); arşiv = değişmeyen GitHub sürüm varlıkları + provenance imzası; yedek tohum = Zig `noxc` (`--seed zig`).
- [x] 6.6 (v2.2.217) `noxc`nin kendisinin `build.nox` (5.6) ile derlenmesi: `selfhost/build.nox` (`cd selfhost && noxc build` → `nox-out/bin/noxc`; modül `selfhost/buildcmd.nox`a taşındı); `build_info` `b.module` + `import_module` ile üretilir (`.nox-build/gen`, proje dosyalarından önce aranır); çalıştırıcı `host_target`/`abi_hash`/`package_version` verir; `Artifact.set_backend`. `bootstrap.py`: stage1 doğrudan, stage2/stage3 build.nox ile (temiz önbellek), sabit nokta macOS LLVM/QBE'de korunur. `zig build nightly` yedek yol olarak kalır.

## 9.5 Aşama 7 — Zig araç zincirinden bağımsızlık

Kaynak karar: kullanıcı, 2026-12-01. **Hedef:** Nox'u kurmak, kullanmak ve CI'ı (derleyici/stdlib/test işleri) koşmak için sistemde Zig gerekmez.
Çalışma zamanı (runtime) Zig kaynaklı kalabilir; hedef başına **önceden derlenmiş nesne** olarak dağıtılır (Go/Rust'ın önceden derlenmiş std modeli).
Runtime'ın Nox'a taşınması bu aşamanın önkoşulu DEĞİLDİR (7.7, ayrı onay).

**Bugünkü durum (2026-12-01 envanteri, 7.0'da tamamlanacak):**
- Runtime zaten hedef başına önceden derleniyor: `zig-out/lib/noxrt-<hedef>.o` (macOS arm64/x64, Linux x64/arm64/riscv64, Android, iOS + simülatör,
  freestanding, wasm32 varyantları), `noxclibs-<hedef>.a`, `compiler-rt-wasm32*.a`. Üretimleri `zig build` ile yapılıyor.
- Kullanıcı makinesinde Zig: LLVM yolunun C sürücüsü (`main.zig` `ccDriver`) — Unix'te `clang` önce, yoksa `zig cc`; Windows'ta `zig cc` önce
  (MinGW hedefi), `clang` yedek. Masaüstü çapraz derleme LLVM yolu `zig cc -target` (v2.0.177 kararı).
- Derleyici: Zig tohumu (`compiler/`); `noxc-nightly` Nox bileşenlerini Zig sürücü/köprüleriyle bağlıyor (Aşama 4–6 bunları devralıyor).
- Testler: `zig build test` (Zig birim testleri, golden/fixture/IR anlık görüntü koşucuları), `cg-diff`/`ck-diff` farksal araçları Zig'de.
- LSP/bindgen Zig'de (5.4).

- [x] 7.0 (v2.2.211, envanter + kabul ölçütü: `project/zig-bagimlilik-envanteri-2026-12-08.md`) Zig bağımlılık envanterinin tamamlanması (derleme / test / dağıtım / kullanıcı zamanı) ve "Zig'siz" kabul ölçütünün yazılması.
- [x] 7.1 (v2.2.211; imza yerine şimdilik SHA256 manifesti, kullanıcı kararı 2026-12-08) Runtime yapıtları sürüm sözleşmesi: hedef matrisi sürüm yayınına eklenir (SHA256 + imza); her nesneye `abi_layout` sürüm/hash damgası;
  `noxc` bağlamadan önce damgayı doğrular, uyumsuzsa açık hata (sessizce yanlış runtime bağlanmaz).
- [x] 7.2 (v2.2.212–213) `zig cc` kullanımının kaldırılması: Unix'te `clang`/`cc` tek resmi sürücü; çapraz derleme `clang -target` + sysroot ya da yalnız önceden
  derlenmiş runtime + hedef bağlayıcı. `[K]` Windows ve çapraz hedefler için resmi araç zinciri (ör. LLVM-MinGW). **Karar (2026-12-08):** Unix `clang`/`cc`, Windows LLVM-MinGW, çapraz `clang -target` (+ sysroot); çapraz/wasm/freestanding libc/CRT bağlama girdileri pakete gömülür. Alt adımlar: **7.2a (v2.2.212, tamam)** yerel derleme `zig cc`siz; **7.2b (v2.2.213, tamam)** sysroot yapıtları (`lib/sysroot`, `scripts/gen_sysroots.py`) + masaüstü çapraz `clang`+`lld`; **7.2c (v2.2.213, tamam)** wasm + freestanding.
- [x] 7.3 (v2.2.216; ilk tohum v2.2.209 — v2.2.210–215 CI kırmızısı yüzünden yayımlanmamıştı) Tohum değişimi (Aşama 6 sabit noktasından sonra): bootstrap tohumu = önceki sürümün Nox ile derlenmiş `noxc` ikilisi (Rust/Go modeli);
  Zig tohumu yalnız arşiv yedeği. `bootstrap-plani-2026-11.md` §8 karar 3'ü ("Zig tohumu süresiz") değiştirir — **kullanıcı onayladı (2026-12-08).**
  Sıra kararı (2026-12-08): önce Aşama 6.1–6.3, sonra 7.3; selfhost hız/RSS fazı sonraya.
- [x] 7.4 (v2.2.218–221) Test koşucularının Zig'den çıkarılması: golden/fixture/IR anlık görüntü koşucuları ve farksal araçlar Nox'a (ya da betiklere); runtime'a
  özgü Zig birim testleri runtime işinde kalır. **Karar (kullanıcı, 2026-12-09):** `runtime/` dışındaki Zig (derleyici, Zig `noxc`, koşucular)
  DONDURULUR; yeni dil özelliği/düzeltme yalnız Nox derleyicisinde yapılır ("önce Zig'de" kuralı kalkar), Zig `noxc` yalnız yedek tohumdur.
  Golden dosyaları veri olarak kalır, koşucu `noxc` ikilisine karşı çalışır. Geçiş yayın kapısı: `selfhost_corpus.sh` + `cli_diff` + `bootstrap.py` (llvm+qbe) + precheck.
  **Kararlar (kullanıcı, 2026-12-09):** koşucu bir **Nox programıdır** (`tests/runner/`, `noxc` ile derlenir); Zig dosyalarına gömülü test girdileri bir kez
  `.nox` + `.expected` veri dosyalarına çıkarılır, beklenen çıktı bugünkü (Zig ile parite kanıtlı) `noxc` ile kilitlenir, Zig test dosyaları silinir.
  Ölçek: `tests/golden` 11,2k, `tests/cli` 12,4k, `tests/compat` 8,3k, `tests/unit`+`fuzz`+`support` 2,1k satır Zig. Ön ölçüm: 352 typecheck golden'ı
  Nox `noxc check` (+`--backend llvm --strict-spawn-shared` / `--profile freestanding`) ile 352/352 birebir. Alt adımlar: 7.4a koşucu + golden grupları,
  7.4b `tests/cli`, 7.4c compat/unit/fuzz (runtime'a özgü Zig birim testleri runtime işinde kalır), 7.4d wasm/kernel/freestanding/target/bindgen grupları.
  - [x] 7.4a (v2.2.218) Nox koşucusu (`tests/runner/runner.nox`, `scripts/nox_test.sh`) + paketler `typecheck`/`fixtures`/`ast`/`ownership`/`fmt`; Nox `noxc tokens`/`ast`
    (`--full`/`--resolved`/`--schema`/`--ownership`); şema kaynağı `selfhost/ast_schema.txt`; ilgili Zig test dosyaları silindi.
  - [x] 7.4b-1 (v2.2.219) `llvm_golden` → `llvm`, `backend_conformance` → `conformance`, `codegen_golden` IR testleri → `ir_props` (`tests/golden/ir_checks/*.ircheck`),
    `codegen_ir_diff` → `ir` (anlık görüntüler yayımlanan Nox kod üretecine yeniden kilitlendi); koşucu `ir` kipi. CI: Windows `NOX_LLVM_BIN`, QBE sabit noktası `.file`.
  - [x] 7.4b-2 `tests/cli` (49 dosya, ~12,4k satır Zig koşum kodu; zaten `NOXC_BIN` ile Nox `noxc`yi sınar) → koşucuya CLI kipi + veri dosyaları.
    - [x] 7.4b-2a (v2.2.220) koşucu `cli` kipi (`tests/runner/clitest.nox` senaryo DSL'i, `tests/suites/cli.suite`); 29 dosya `tests/cli/cases/*.clitest`e taşındı.
    - [x] 7.4b-2b (v2.2.221) kalan 19 dosya (sunucu gerektirenler: install/publish/search/upgrade/add_delete/package_resolution/local_import/expand_json/lsp; ayrıca
      subcommand, profile, host_abi, mobile_target, binary_size, optional_narrowing_safety, plugin, embed_abi_corpus, selfhost_obj/contract) + `noxc_bin.zig`.
      16'sı `.clitest`e, `optional_narrowing_safety` typecheck golden'larına; `selfhost_obj/contract` + `noxc_bin.zig` Zig derleyicisiyle birlikte silinecek (kullanıcı kararı).
  - [x] 7.4c (v2.2.221) compat: HTTP sunucu/istemci/TLS/WS/çok çekirdek/havuz/router, `extern def` + `@ffi.callback` → `tests/compat/clients/*.py` + `compat.suite`;
    soak/torture → opt-in `stress.suite` (`@optin`). Port sırasında bulunan Nox kod üreteci boşluğu (tüm `nox.http.serve*` ailesi + takma ad) aynı turda kapandı.
    Kalan Zig: wasm yorumlayıcı köprüsü testleri + hpack/mysql_proto/wasm_parser fuzz (runtime'a özgü), `tests/unit` + lexer/parser fuzz (Zig'le birlikte silinir).
  - [x] 7.4d (v2.2.221) wasm/kernel/freestanding/target → `targets.suite` (`targets.py`, `freestanding.py`, `wasm.py`); wasm korpusu `scripts/wasm_corpus.py`;
    `codegen_golden_test` silindi (hostLinkArgv birim testi bindgen testine). bindgen golden testi bindgen'le birlikte 7.6'da taşınır.
- [x] 7.5 (v2.2.223) (**karar 2026-12-09:** runtime yapıtları GitHub release varlığı `runtime-<abi_hash>`, manifest+SHA256 ile sabitlenir) CI ayrımı: (i) derleyici/stdlib/test işleri Zig kurmaz, sabitlenmiş runtime yapıtlarını indirir; (ii) yalnız `runtime/` değişince çalışan
  "runtime build" işi Zig ile yapıtları üretir ve yayınlar. **Kabul:** yalnız derleyici/stdlib değiştiren bir PR'da hiçbir CI işinde Zig kurulmaz.
  **Yapıldı:** `scripts/runtime_artifacts.py` (key/pack/fetch/setup; içerik anahtarı = Zig sürümü + mod + CPU tabanı + runtime girdilerinin git blob'ları),
  `.github/actions/setup-nox` (paket yoksa Zig'e düşer), `.github/workflows/runtime.yml` (yol filtreli: Zig birim testleri + paket yayını, ön yüz paritesi);
  ci/fast-ci/stress(Nox işleri)/external-fixtures Zig kurmaz, mobile.yml PR'da yol filtreli. Ayrıntı: spec §3.647, docs/internals/testing.md "CI without Zig".
- [x] 7.6 (v2.2.223) (**karar 2026-12-09: Nox'a taşınır**, tam geçiş kuralıyla) LSP/bindgen: `selfhost/noxlsp.nox.in` (Zig lsp_main+lsp_nav tamamı; `scripts/lsp_diff.py` 51 oturum/10 866 ileti 0 fark,
  mutantlar yakalandı, ~12× hızlı, RSS düz) ve `selfhost/bindgen.nox` (`scripts/bindgen_diff.py` 102/102); bindgen golden testi compat paketine taşındı, Zig testi silindi.
- [~] 7.7 **İPTAL (kullanıcı kararı 2026-12-09, uzun süre için):** runtime'ın Nox'a taşınması (native-runtime readiness R4+) yapılmayacak. Runtime Zig'de kalır; Zig yalnız 7.5'in "runtime build" işinde (ve runtime'a özgü testlerde) kullanılır.

**Sıra:** 7.0 → 7.1 + 7.2 (Aşama 6'dan bağımsız, hemen başlayabilir) → Aşama 6 sabit nokta → 7.3 → 7.4 + 7.5 → 7.6 (7.7 iptal).

## 9.6 Aşama 8 — Gömülü araç zinciri (selfhost sonrası)

Kaynak karar: kullanıcı, 2026-12-08. **Hedef:** kullanıcı Nox dışında hiçbir şey kurmaz (`clang`/`lld`/`cc` yok); hız kaybı sıfır (LLVM `-O2` hattı
aynen korunur). Rust modeli (LLVM derleyiciyle birlikte, `rust-lld`). Aşama 6–7'den bağımsızdır; selfhost bittikten sonra yapılır. Sysroot (7.2b/c,
`lib/sysroot`) hazırdır. İstisnalar: iOS (Apple SDK dağıtılamaz → Xcode), Android (NDK), `build.nox` `c_source`/bindgen (gerçek C derleyicisi, isteğe bağlı `clang`).

**Kural (şimdiden geçerli):** sürücüye eklenen her harici araç çağrısı ortak yardımcılardan geçer — Zig `llvmTool`/`crossCompile`/`crossLink`, Nox
`llvm_tool`/`cross_compile`/`cross_link`. Yeni bir yerde doğrudan `"clang"`/`"ld"`/`"cc"` yazılmaz; Aşama 8'deki değişiklik tek noktada kalır.

- [ ] 8.0 Ölçüm: Clang'sız `nox-llvm` (LLVM opt + kod üretimi x86-64/AArch64/RISC-V/WebAssembly + MC + lld ELF/COFF/Mach-O/wasm + `llvm-ar`) açılmış/sıkıştırılmış
  boyut, ilk çalıştırma ve derleme süresi; `clang -O2` ile çıktı eşitliği (aynı LLVM sürümü). Hazır statik LLVM kaynağı seçimi (zig-bootstrap / LLVM sürümleri / kendi derlemesi).
- [ ] 8.1 `nox-llvm` tek ikili: küçük C++ sürücü (`.ll` → nesne `-O2`, `.s` → nesne, bağlama tarifleri, arşiv); 5 ana makine için CI derlemesi + önbellek.
- [ ] 8.2 Dağıtım `[K]`: ana pakete gömme ya da ilk kullanımda indirme (`noxc toolchain install`, SHA256 manifestli); `llvmTool` önce paketteki ikiliye bakar.
- [ ] 8.3 QBE yolu `cc`siz: `.s` → `nox-llvm` MC; yerel (çapraz olmayan) derleme de paketteki sysroot ile.
- [ ] 8.4 (Uzun vade, ayrı onay) QBE'ye yerel nesne üretici; Nox ile `nox-ld`/`nox-ar`; LLVM bağımlılığının QBE yolunda tamamen kalkması.

## 10. Performans/bellek bütçeleri (kapı ölçütleri)

| Bileşen | Süre (Zig'e göre) | Bellek | Ölçüm |
|---|---|---|---|
| Lexer | ≤ 3× | ≤ 2× | 1 MB kaynak |
| Parser | ≤ 3× | ≤ 2× | tüm stdlib |
| Tip denetleyici | ≤ 3× | ≤ 2× | tüm stdlib + örnekler |
| Codegen | ≤ 3× | ≤ 2× | fixture korpusu |
| Toplam derleme | ≤ 2× | ≤ 2× | `noxc build` büyük proje |

Bütçe aşılırsa: önce `NOX_RC_STATS`/`sample` ile bellek yönetimi payına bak (B1 bulgusu: sınıf-ağırlıklı iş yüklerinde süre ~%70 bellek yönetimi), arena/tahsis desenleri, sonra algoritma.

## 11. Riskler ve karşı önlemler

- [!] **Çift bakım:** her özellik iki bileşende → "önce Zig, sonra farksal testle Nox" kuralı + CI kırmızısı.
- [!] **Zig→Nox çağrı yolu belirsiz (0.1):** başarısızsa kütüphane kipi tasarımı (AGENTS §16 sorusu); yedek: ayrı süreç + JSON (yavaş ama çalışır).
- [!] **Derin özyineleme/yığın (0.8):** erken ölçülür; çözülmeden Aşama 2'ye geçilmez.
- [!] **Performans:** sınıf-ağırlıklı iş yükü; B1 çalışmaları 28 → 16 ms; her aşamada kıyas.
- [!] **Jenerik enum açık:** AST için sınıf hiyerarşisiyle başlanır; dil işi gerekirse `[K]`.
- [!] **Zaman çizelgesi belirsiz:** tek geliştirici 6–8 ay, AI destekli paralel çalışmayla 3–4 ay tahmini (B3 belgesi); her aşama kapısı yeniden tahmin getirir.
- [!] **Hata mesajı sapması:** golden'lar + farksal testler kilitler.

## 12. Sıralı ilk adımlar (başlangıç)

1. [x] 0.1 Zig→Nox çağrı deneyi (tek işlev, C ABI) — v2.2.28.
2. [x] 0.2 + 0.3 `selfhost/` iskeleti ve `zig build nightly` — v2.2.29.
3. [x] 0.5 + 0.6 `noxc tokens` ve farksal test koşucusu (lexer için) — v2.2.30.
4. [x] 0.7 + 0.8 derleyici kıyas seti ve yığın çözümü — v2.2.31.
5. [x] Aşama 1 (lexer) — v2.2.33–34; sıradaki: Aşama 2 (parser/AST).

## 13. İlerleme özeti (el ile güncellenir)

| Aşama | Madde | Bitti | Durum |
|---|---|---|---|
| 0 Altyapı | 11 | 11 | **bitti (v2.2.32)** — sıradaki Aşama 1 (lexer) |
| 1 Lexer | 13 | 13 | **bitti (v2.2.33–35; tam-geçiş kuralına göre denetlendi)** — sıradaki Aşama 2 (parser/AST) |
| 2 Parser/AST | 15 | 15 | **bitti (v2.2.42 parser, v2.2.44 biçimlendirici, v2.2.45 dogfood kapanışı)** — sıradaki Aşama 3 (tip denetleyici) |
| 3 Tip denetleyici | 17 | 17 | **bitti (v2.2.66–v2.2.113)** |
| 4 Sahiplik + codegen | 13 | 13 | **bitti (v2.2.119–v2.2.184; ayrıntı `project/selfhost-asama4-plani-2026-11-29.md`)** — 4.13 ile `noxc-nightly` varsayılanı Nox denetleyici + kod üreteci; sıradaki Aşama 5 (sürücü) |
| 5 Sürücü | 9 | 9 | **bitti (v2.2.185–v2.2.204; ayrıntı `project/selfhost-asama5-plani-2026-12-04.md`)** — sıradaki: runtime darboğazları + selfhost hız/RSS fazı, sonra Aşama 6 |
| 6 Sabit nokta | 6 | 6 | **bitti** — 6.1–6.6 (v2.2.214–217) |
| 7 Zig bağımsızlığı | 8 | 7 | **bitti** — 7.0–7.6 (v2.2.211–223); 7.7 kullanıcı kararıyla iptal (Zig `noxc` donmuş yedek tohum olarak kalır) |
| 8 Gömülü araç zinciri | — | — | selfhost SONRASI ayrı faz (§9.6), bu planın kapsamı dışında |

**Kapanış (v2.3.0, 2026-12-09):** selfhost/bootstrap tamamlandı. Yayımlanan `noxc`, `noxlsp` ve `noxc bindgen` Nox programlarıdır; `noxc` kendi `build.nox`uyla sabit noktada derlenir (stage2 = stage3), derleyici/stdlib CI'ı Zig'siz koşar, Windows'taki son kırmızı (1 MiB PE ana yığını) 8 MiB bağlayıcı yığınıyla kapandı. Zig `noxc` yalnızca donmuş yedek tohumdur; yeni dil/derleyici düzeltmeleri yalnız Nox derleyicisine (`selfhost/*.nox.in`) girer (ör. v2.3.0 blok derinliği sınırı, §3.648). Bu plan kapanmıştır; selfhost sonrası iş Aşama 8 ve normal yol haritası listeleriyle yürür.
