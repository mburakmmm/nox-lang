# Fiber yığınları — küçük / büyüyebilen yığın tasarımı (R1b, 2026-12-08)

Durum: **yalnız tasarım; kod yok.** Kullanıcı kararı (2026-12-08): R1b bu sürümde tasarım belgesi olarak kalır; uygulama ayrı bir onayla, Aşama 6–7 sonrasında.
Kaynak: `project/runtime-darbogaz-plani-2026-12-08.md` R1/R1b.

## 1. Bugünkü durum (ölçüm ve kod)

- `runtime/async_rt/fiber.zig`: `STACK_SIZE = 192 KiB`, `STACK_ALIGN = 16`. Her yığın `mmap` ile ayrılır, altında 1 koruma sayfası (`mprotect`) vardır. Toplu ayırma (`allocGuardedStackBatch`) tek `mmap` bölgesini `[koruma|yığın]…` olarak böler.
- Bellek tembel işlenir: dokunulmayan sayfa RSS'e girmez. Bloke olan her fiber en az bir sayfaya dokunur (giriş çerçevesi + askıya alma yolu).
- `scheduler.zig`: işçi başına yığın havuzu (`LOCAL_STACK_POOL_HIGH = 64`) ve paylaşılan havuza aktarım. Biten fiberin yığını yeniden kullanılır; bloke fiber yığınını tutar.
- Ölçüm (R1, ReleaseFast, Apple Silicon, sayfa 16 KB): 50k bloke fiber → tepe RSS 849 MB ≈ fiber başına 17 KB (bir sayfa + defter). Go aynı yükte 2 KB başlangıç yığınıyla ≈ 100 MB.
- Taban: sayfa boyutu. Apple Silicon'da 16 KB, Linux x86-64'te 4 KB (aynı yük Linux'ta ≈ 4–5 KB/fiber). Yani fark çoğunlukla macOS/arm64'e özgü.

## 2. Kısıtlar (değişmez ilkeler)

- **C FFI**: `extern def` çağrıları C yığın varsayımlarıyla çalışır (derin çağrılar, `alloca`, sinyal işleyicileri). C çerçevesi küçük yığında koşamaz.
- **Yığın kopyalama (Go modeli) yapılamaz**: Nox kodu ve runtime, yığındaki adresleri çağrılara geçirir (ör. `ok: *i64` çıkış parametreleri, `alloca` tamponları); C tarafı da yığın adresi tutabilir. Taşınan yığın bu işaretçileri bozar.
- **Koruma sayfası** bugün taşmayı belirli bir SIGSEGV'ye çevirir (`guard_overflow_repro.zig`). Sayfa altı yığınlarda donanım koruması olmaz; yerine yazılım denetimi gerekir.
- İlke #3 (unwind yok) ve örtük hata zinciri etkilenmez; bu iş yalnız yığın yerleşimi ve prolog denetimiyle ilgili.

## 3. Seçenekler

### A. Sayfa altı paketli yığınlar + yazılımsal sınır denetimi + C için yığın değiştirme
- Nox fiberleri 4–8 KB'lık, bir sayfaya birden çok sığan yığınlarda başlar.
- Codegen her Nox işlevinin prologuna `sp - frame < limit` denetimi ekler (`limit` fiber başlığında/`rt`de). Aşımda yavaş yol iki şeyden birini yapar: (i) daha büyük yığına "segment" ekleyip devam eder (segmentli yığın; çerçeve yeni segmentte açılır, dönüşte geri gelinir) ya da (ii) belirli bir hata/abort verir.
- Her `extern def` ve derin runtime çağrısı işçinin büyük "sistem yığınına" geçerek çalışır (Go'nun `systemstack`/cgo modeli). Trampoline zaten var (§9); yığın değişimi oraya eklenir.
- Kazanç: 50k bloke fiber ≈ 50k × 4–8 KB = 200–400 MB (macOS); Linux'ta da düşer.
- Maliyet: iki backend'de prolog denetimi (QBE + LLVM; LLVM'de `"probe-stack"`/segmented-stack Darwin arm64'te yok, elle üretilir), her FFI çağrısına yığın değişimi (~birkaç ns), runtime'ın derin Zig yollarının (TLS, http, sqlite) sistem yığınına alınması. Golden/IR değişikliği büyük. Selfhost codegen'de de aynısı (parite kapısı).

### B. Değişken başlangıç boyutu (ipucu ile)
- Varsayılan yığın aynı kalır, derleyici kanıtlayabildiği küçük görevlerde (`async def` gövdesi derin çağrı yapmıyor, FFI yok) daha küçük boyut ister. Sayfa tabanı yüzünden macOS'ta kazanç yok (zaten tek sayfa dokunuluyor). **Önerilmez.**

### C. Bloke fiberin yığınını sıkıştırma (park sırasında kopyala-çıkar)
- Park eden fiberin kullanılan yığın dilimini (genellikle < 2 KB) ayrı tampona kopyalayıp sayfayı `madvise(DONTNEED)` ile bırakmak, uyanınca aynı adrese geri kopyalamak. Adresler değişmediği için işaretçiler bozulmaz.
- Kazanç: bloke fiber başına ≈ kullanılan bayt; RSS düşer ama sanal adres alanı aynı.
- Maliyet: her park/uyanmada kopya + `madvise` sistem çağrısı (µs mertebesi) → R1'in bloke desenini yavaşlatır. Yalnız "çok sayıda uzun süre bloke fiber" için eşikli (ör. park süresi/sayısı) uygulanabilir. Kod tamamen runtime içinde, codegen değişmez.

### D. Hiçbir şey yapma, belgeleyip sınır koy
- macOS'ta fiber başına ≈ 16 KB taban, Linux'ta ≈ 4 KB. 100k+ eşzamanlı bloke görev hedefleyen sunucular için Linux önerilir.

## 4. Öneri

1. Kısa vadede **D + C'nin ölçümü**: C yalnız runtime'ı değiştirir, eşikli açılırsa sıcak yola dokunmaz. Önce prototip ölçümü: 50k bloke fiber RSS, park/uyanma gecikmesi (R1 süiti), `madvise` maliyeti.
2. Uzun vadede **A**, ancak selfhost codegen tek kaynak olduktan sonra (Aşama 6–7): prolog denetimi ve FFI yığın değişimi tek codegen'de yazılır, parite yükü olmaz.

## 5. Açık sorular (uygulamadan önce kullanıcıya)

- K1: C'nin eşiği — kaç bloke fiberde ya da ne kadar park süresinden sonra sıkıştırma devreye girsin? Yoksa yalnız bir yapılandırma bayrağı mı?
- K2: A seçilirse yığın taşması davranışı: segment ekleyip devam (büyüyebilen) mi, belirli hata mı?
- K3: A'da sistem yığınına geçiş tüm `extern def`lerde mi, yoksa yalnız "derin" işaretli olanlarda mı?

**Kararlar (kullanıcı, 2026-12-08):** K1 — önce prototip ölçümü (50k bloke fiber RSS, R1 park/uyanma gecikmesi, `madvise` maliyeti), eşik ölçüme göre seçilir, varsayılan kapalı. K2 — segment ekleyip devam (büyüyebilen yığın). K3 — sistem yığınına geçiş TÜM `extern def`lerde. A, Aşama 6–7 sonrasına kalır (sıra: Aşama 7.0 → 7.1 + 7.2 önce).

## 6. Kabul ölçütleri (uygulama aşaması için)

- 50k bloke fiber: macOS tepe RSS ≤ 300 MB (C ile) / ≤ 150 MB (A ile); R1 bloke deseni kararlı medyanı ≤ bugünkü 18,9 ms + %10.
- `guard_overflow_repro` eşdeğeri: taşma belirli hatayla sonlanır, bitişik bellek bozulmaz.
- İki backend (LLVM, QBE) + selfhost codegen paritesi, golden testler, sızıntı testi.
