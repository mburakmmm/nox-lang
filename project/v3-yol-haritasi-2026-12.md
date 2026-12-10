# Nox 3.0 yol haritası (2026-12-10)

Başlangıç: v2.4.0 (derleyici yalnız Nox'ta, çalışma zamanı Zig). Bitiş: v3.0.0. Bitenler `[x]` + sürüm ile işaretlenir.

## Çalışma kuralları (kullanıcı, 2026-12-10)

1. **Sürümleme:** bir fazın içindeki her basamak (iş paketi) bitince **patch** artışı (2.5.1, 2.5.2 …); bir faz bitince **minör** artış
   (faz A → 2.5.0, faz B → 2.6.0 …). Tüm fazlar bitince **3.0.0**. Her artış = commit + tag + GitHub Release (`VERSIONING.md` §4).
2. **Nox-first:** derleyici/araç işi yalnız `selfhost/`te; çalışma zamanı Zig'de kalır (`AGENTS.md` §0). `CLAUDE.md` araç disiplini
   (graphify → dar `Read`, `rtk`, `qrun.sh`, iş başına tek tam test-fast, commit öncesi graf yenileme) her fazda uygulanır.
3. **Belge bekleyen fazlar:** planlama aşamasında kullanıcıdan belge istenir; belge gelmeden o fazın planı yazılmaz.
4. Faz başında: kapsam + basamak listesi bu belgeye yazılır ve kullanıcıya onaylatılır; mimari kararlar sorulur (`AGENTS.md` §16).

## Sıralama gerekçesi

Önce doğruluk ve güvenlik (yanlış davranan şeyler), sonra her fazın üzerinde yürüdüğü altyapı (derleme, CLI), sonra kullanıcıdan
gelen gereksinimler (çerçeveler → performans), sonra büyük çalışma zamanı/dil işleri, en son görünür yüz (siteler, playground).

| Faz | Sürüm | Konu (kullanıcı maddesi) | Belge |
|---|---|---|---|
| A | 2.5.0 | Açıklar ve acil düzeltmeler (0 + 4'ün `publish --help` hatası) | — |
| B | 2.6.0 | Yükleyicinin sessiz varsayılanları (1) | — |
| C | 2.7.0 | `build.nox` ile derleyici yapısı (6) | — |
| D | 2.8.0 | `noxc` CLI modernizasyonu + `noxc publish` kolaylığı (4, 5) | — |
| E | 2.9.0 | Çerçeve limitasyonları ve istekleri (2) | bekleniyor |
| F | 2.10.0 | Performans turu: perf suite + çerçeve bulguları (3) | bekleniyor |
| G | 2.11.0 | Eşzamanlı (concurrent) Bacon–Rajan döngü toplayıcı (7) | bekleniyor |
| H | 2.12.0 | Script modu + REPL (12) | — |
| I | 2.13.0 | LSP + ajan/yapay zekâ yardımcıları, AST yardımcısı, belge sayfası (10) | tartışma |
| J | 2.14.0 | noxpy upstream gereksinimi (9) | bekleniyor |
| K | 2.15.0 | Freestanding tamamlama, lowlevel 2.0, runtimeless Nox (8) | bekleniyor |
| L | 2.16.0 | Sitelerin modernizasyonu + playground'un dönüşü (11 + 0) | — |
| — | 3.0.0 | Kapanış: belgeler, `VERSIONING.md` 3.0 politikası, geçiş notu | — |

## Faz A — Açıklar ve acil düzeltmeler

- [ ] A1 **`noxc publish --help` yayın yapıyor** (yardım yerine): güvenlik/veri hatası, ilk iş. Tüm alt komutlarda `--help`in yan etkisiz olduğu CLI testi.
- [ ] A2 Limitasyon F7: `import m; m.SABIT` niteleyicili modül sabiti, `facade.helper()` yeniden-dışa-aktarım çağrısı.
- [ ] A3 Limitasyon F7: `nox.sqlite` `bind_text` NUL'da kesiyor (bayt uzunluğuyla bağla).
- [ ] A4 Limitasyon F7: `await ch.send` / `ThreadChannel` / `ThreadHandle.join` iptalle uyandırılmıyor.
- [ ] A5 `ptr` / `ptr[T]` sınıf alanı codegen desteği (native-runtime denetimi C08/P03).
- [ ] A6 TSan yanlış pozitifi (deadlock denetimi penceresi; önceki iki deneme süreyi patlattı — yeni yaklaşım).
- [ ] A7 `scripts/gen_wasm_abi.py --check` sapması (elle hariç tutulan `nox_host_*`): üretici ile tabloyu uzlaştır, precheck'e ekle.
- [ ] A8 Derleyici hijyeni: `typecheck.nox.in` / `types.nox`taki ölü "Zig ↔ Nox test köprüsü" (`nox_ck_*`, `nox_ty_*`), `NOX_CG_PARITY` kipi, eski "noxc-nightly Aşama" başlık yorumları.
- Not: playground → faz L; mobil hedefler (silinen `NOX_MOBILE_ROADMAP.md`) 3.0 kapsamı dışında, 3.x'te ayrı karar.

## Faz B — Yükleyicinin sessiz varsayılanları

Zig yükleyicisi içe aktarılan modüllerin AST'sini yeniden kurarken bazı alanları sessizce varsayılana düşürüyordu (ör. yeniden adlandırılan
deyimin span'i sıfır); Nox yükleyicisi IR bayt-uyumu için aynısını taşıdı (`selfhost/loader.nox.in` başlık notu). Zig artık yok:
- [ ] B1 Düşürülen alanların envanteri (`loader.nox.in` yeniden kurma yolları; hangi alan, hangi tanıya/IR'a etkisi).
- [ ] B2 Alanları koru (span, konum, öznitelikler); etkilenen tanıların doğru satırı göstermesi için golden + IR anlık görüntüsü güncellemesi.

## Faz C — Derleyici `build.nox` ile

`selfhost/build.nox` stage2/3'te zaten kullanılıyor; günlük yol hâlâ `zig build noxc-nox` → `runtime_artifacts.py`.
- [ ] C1 Hedef: `build.zig` yalnız çalışma zamanı; derleyici, `noxlsp`, `bindgen` ve `nox-test` `selfhost/build.nox` hedefleri (`build.zig.zon`'a denk sürüm/bağımlılık bilgisi `nox.json`da).
- [ ] C2 Tohum → stage1 → derleyici akışı `build.nox`tan; `test-fast.sh`, CI `setup-nox`, release aynı yolu kullanır.
- [ ] C3 `nox.build` API'sinde eksik çıkanlar (çok hedef, kurulum adımı, üretilmiş dosya `gen_selfhost_*` adımları) — gerekiyorsa stdlib'e.

## Faz D — CLI modernizasyonu + publish

- [ ] D1 Tutarlı yardım/hata biçimi, alt komut yardımları, `--json` çıktılar, renk/TTY algısı, öneriler ("did you mean").
- [ ] D2 `nox.json`da yayın alanları (depo, ref/etiket kuralı, açıklama, lisans…) → `noxc publish` tek başına yeter (oturum açıksa); eksik alan için yönlendiren hata.
- [ ] D3 `noxc publish --dry-run` ve özet ekranı.

## Faz E — Çerçeve limitasyonları (belge bekleniyor)
## Faz F — Performans turu (belge bekleniyor; `benchmarks/` perf suite tekrarlı ölçüm + darboğaz listesi)
## Faz G — Concurrent Bacon–Rajan döngü toplayıcı (belge bekleniyor)

## Faz H — Script modu + REPL

- [ ] H1 Script modu (`noxc run` tek dosya hızlı yol / shebang, önbellek).
- [ ] H2 REPL: statik tipli artımlı oturum (önceki tanımların korunması, ifade sonucunu yazdırma). Tasarım kararı: yorumlayıcı mı artımlı AOT mı — sorulacak.

## Faz I — LSP + ajan yardımcıları (tartışma)

Seçenekler: `noxc ast --json` / sorgu API'si (sembol, tip, çağıran), LSP'de hover/rename/inlay hints, ajanlar için tek sayfa dil
özeti (`llms.txt` genişletme), makine-okur tanı kodları ve düzeltme önerileri. Kapsam faz başında konuşulacak.

## Faz J — noxpy upstream gereksinimi (belge bekleniyor)
## Faz K — Freestanding tamamlama / lowlevel 2.0 / runtimeless Nox (belge bekleniyor)

## Faz L — Siteler + playground

- [ ] L1 noxlang.com ve çerçeve sitelerinin modernizasyonu.
- [ ] L2 Playground'un dönüşü: Nox derleyicisinin tarayıcı (wasm) yapısı; `docs/tools/browser-compiler.md` yeniden yazımı.
