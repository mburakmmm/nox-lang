# Nox 3.0 yol haritası (2026-12-10)

Başlangıç: v2.4.0 (derleyici yalnız Nox'ta, çalışma zamanı Zig). Bitiş: v3.0.0. Bitenler `[x]` + sürüm ile işaretlenir.

## Çalışma kuralları (kullanıcı, 2026-12-10)

1. **Sürümleme:** bir fazın içindeki her basamak (iş paketi) bitince **patch** artışı (2.5.1, 2.5.2 …); bir faz bitince **minör** artış
   (faz A → 2.5.0, faz B → 2.6.0 …). Tüm fazlar bitince **3.0.0**. Her artış = commit + tag + GitHub Release (`VERSIONING.md` §4).
   **Toplu çalışma (kullanıcı, 2026-12-10):** basamaklar tek tek yayımlanmaz; bir fazın basamakları (ya da büyük fazda birkaç basamaklık
   bir grup) birlikte yapılır, grup sonunda TEK test-fast + precheck + TEK yayın. Küçük fazlar doğrudan minörle kapanır. Riskli/uzun bir
   basamak grubu bekletiyorsa gruptan çıkarılıp sonraki gruba bırakılır.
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
| E | 2.9.0 | Çerçeve limitasyonları ve istekleri (2) | sürüyor (2.8.1 ✅, 2.8.2 ✅, 2.8.3 ✅, 2.8.4 ✅, 2.8.5 ✅) |
| F | 2.10.0 | Performans turu: perf suite + çerçeve bulguları (3) | bekleniyor |
| G | 2.11.0 | Eşzamanlı (concurrent) Bacon–Rajan döngü toplayıcı (7) | bekleniyor |
| H | 2.12.0 | Script modu + REPL (12) | — |
| I | 2.13.0 | LSP + ajan/yapay zekâ yardımcıları, AST yardımcısı, belge sayfası (10) | tartışma |
| J | 2.14.0 | noxpy upstream gereksinimi (9) | bekleniyor |
| K | 2.15.0 | Freestanding tamamlama, lowlevel 2.0, runtimeless Nox (8) | bekleniyor |
| L | 2.16.0 | Sitelerin modernizasyonu + playground'un dönüşü (11 + 0) | — |
| — | 3.0.0 | Kapanış: belgeler, `VERSIONING.md` 3.0 politikası, geçiş notu | — |

## Faz A — Açıklar ve acil düzeltmeler

- [x] A1 **`noxc publish --help` yayın yapıyor** (yardım yerine): güvenlik/veri hatası, ilk iş. Tüm alt komutlarda `--help`in yan etkisiz olduğu CLI testi. — **v2.5.0:** `--help`/`-h` argümanların herhangi bir yerinde (ve ad almayan komutlarda `help`) yalnız o komutun yardımını basar; `upgrade --help`, `init --help`, `logout --help`, `build/check/fmt --help` de düzeldi (`tests/cli/cases/subcommand_help.clitest`).
- [x] A2 Limitasyon F7: `import m; m.SABIT` niteleyicili modül değişkeni/sabiti — **v2.5.0** (denetleyicide `m_SABIT`e yerinde yeniden yazım; `tests/cli/cases/module_qualified_var.clitest`). `facade.helper()` / `facade.SABIT` (yeniden dışa aktarım) **B3'e taşındı**: birleşik AST `from` içe aktarımının hangi modüle ait olduğunu tutmuyor.
- [x] A3 Limitasyon F7: `nox.sqlite` `bind_text` NUL'da kesiyor — **v2.5.0** (str başlığından bayt uzunluğu; ABI değişmedi; `sqlite_bind_text_embedded_nul`).
- [→] A4 Limitasyon F7: `await ch.send` / `ThreadChannel` / `ThreadHandle.join` iptalle uyandırılmıyor — **G2'ye taşındı** (iptal edilen gönderimin değer sahipliği codegen'de yeni yol, wasm köprüsü, OS iş parçacığı beklemesi: toplu grubu bekletirdi).
- [x] A5 `ptr` / `ptr[T]` sınıf alanı — zaten çalışıyordu (iki backend); **v2.5.0** golden ile kilitlendi (`ptr_class_field`).
- [→] A6 TSan yanlış pozitifi (deadlock denetimi penceresi; önceki iki deneme süreyi patlattı) — **G3'e taşındı** (eşzamanlılık işiyle birlikte).
- [x] A7 `gen_wasm_abi.py --check` sapması — **v2.5.0**: tablo bayattı (derlenmiş kodun kullandığı 94 host sembolü eksikti); üretici çıktısı benimsendi, `--check` precheck'te.
- [x] A8 Derleyici hijyeni — **v2.5.0**: 89 çağrısız işlev (Zig↔Nox köprüsü + bağımlıları, ~1300 satır), `NOX_CG_PARITY` kipi ve eski başlık yorumları silindi.
- Not: playground → faz L; mobil hedefler (silinen `NOX_MOBILE_ROADMAP.md`) 3.0 kapsamı dışında, 3.x'te ayrı karar.

## Faz B — Yükleyicinin sessiz varsayılanları

Zig yükleyicisi içe aktarılan modüllerin AST'sini yeniden kurarken bazı alanları sessizce varsayılana düşürüyordu (ör. yeniden adlandırılan
deyimin span'i sıfır); Nox yükleyicisi IR bayt-uyumu için aynısını taşıdı (`selfhost/loader.nox.in` başlık notu). Zig artık yok:
- [x] B1 Envanter — **v2.6.0**: 18 yeniden kurma noktasında ~45 alan. Ayrıştırıcının koyduğu ve düşenler: `Binary`/`Call` bayrakları, `ListComp.is_genexpr`, `FuncDef.ret_omitted/link_name/globals/allow_await/line`, `FieldDecl.line`, `ClassDef.base_args/mixins`, `IfStmt.is_assert/is_else_tail`, `ExceptClause.synth_*`, `VarDecl.is_match_temp/infer_assign`, deyim span'i. Sonraki geçişlerin doldurdukları (`eval_order`, `result_type`, `hoist`, `uid`, `*_origin`, `resolved_class_name`) yükleme anında zaten varsayılan.
- [x] B2 Alanları koru — **v2.6.0**. Gerçek hata: aynı içe aktarılan modülde jenerik sınıf + `class Sub(Base[int])` "unknown base class" veriyordu (`base_args` düşüyordu). `global X` bildirimi de yeniden adlandırılır. Ayrıca `typecheck.nox.in`te tuple-açma yeniden yazımında `mk_VarDecl` argüman sırası kaymıştı (`class_attr`←`infer_assign`, `is_match_temp`←`class_attr`); düzeltildi. Test: `tests/cli/cases/loader_fidelity.clitest`.
- [x] B3 (A2'den) `facade.helper()` / `facade.SABIT` / takma adlı yeniden dışa aktarım — **v2.6.0**: yükleyici sentetik `from m import h as facade_h` üretir (`emit_reexports`), denetleyici `reexport_target` ile çözer.

## Faz C — Derleyici `build.nox` ile

**Tamamlandı — v2.7.0.** Giriş: `sh scripts/build-noxc.sh` (kullanıcı kararı 2026-12-10: `zig build noxc-nox` adımı kaldırıldı, ince sarmalayıcı da yok).
- [x] C1 `build.zig` yalnız çalışma zamanı (derleyici adımı, `build_info` üretimi ve `rt-stamp-e2e` adımı kalktı); `selfhost/build.nox` `noxc` + `noxlsp` hedefleri, sürüm `selfhost/nox.json`dan. `bindgen` `noxc`nin alt komutu; `nox-test` test koşucusu `nox_test.sh`in kendi derlemesinde kalır (ayrı ikili yayımlanmaz).
- [x] C2 Tohum → stage1 → stage1 `build.nox`u çalıştırır (`scripts/runtime_artifacts.py compiler`/`setup`); `test-fast.sh`, `setup-nox`, mobile/stress/nightly, `release.sh`, site Dockerfile'ı `build-noxc.sh` kullanır. Release iş akışı zaten bootstrap'te `build.nox` (stage2/3); `build_info`yu artık `bootstrap.py` üretir.
- [x] C3 `nox.build` API'sinde eksik çıkmadı (çok hedef = birden çok `exe` + `install`; `--prefix`). `gen_selfhost_*` şablon üretimi bilinçli olarak Python'da kalır (çıktılar git'te, precheck `--check` ile denetler; derleme anında çalışmaz).

## Faz D — CLI modernizasyonu + publish

- [x] D1 — **v2.8.0**: komut ve bayrak yazım hatalarına "did you mean" (`clio.suggest`, Levenshtein); `build/run/check/test/explain`te bilinmeyen bayrak her konumda açık hata (eskiden dosya adı sanılıyor ya da dosyadan sonra yok sayılıyordu); `version --json`; global `--color=auto|always|never` + `FORCE_COLOR`. Alt komut yardımları v2.5.0'da (A1). Kalan: tüm iletilerin ortak önek biçimi (`noxc <komut>: error: …`) geniş bir metin değişikliği — test iletilerini toplu etkiler, ayrı iş olarak bırakıldı.
- [x] D2 — **v2.8.0**: `nox.json` `version`, `repository`, `description`, `license`, `tags`, `publish.ref` (`{version}` şablonu); `noxc publish` argümansız yeter, komut satırı önceliklidir; eksik depo / `{version}`suz sürüm / oturum için yönlendiren hata. `license` kayıt sunucusunda henüz tutulmuyor (yalnız özet).
- [x] D3 — **v2.8.0**: `noxc publish --dry-run [--json]`: ağsız özet (stdout), eksikler listesi, hazır değilse çıkış 1.
- [x] D4 (kullanıcı isteği, 2026-12-10) — **v2.8.0**: gecelik `debug-runtime` işi (`nightly.yml`, ubuntu + macOS): ReleaseFast derleyici, program çalıştıran paketler (`conformance,llvm,fixtures`) Debug çalışma zamanına (`zig-out-debug`, DebugAllocator) bağlanır; `NOX_TEST_TIMEOUT_SCALE=6`. Yerelde 1369 durum ~16 dk, temiz.

## Faz E — Çerçeve limitasyonları (plan: `project/faz-e-limitasyon-plani-2026-12.md`; kapsam: hepsi, mimari dahil)

- [x] E-1 — **v2.8.1**: dil maddeleri E1.1–E1.14 + stdlib E2.4/E2.6/E2.7/E2.8.
- [x] E-2 — **v2.8.2**: E2.1–3, E2.5, E2.9–11, E3.1, E3.2, E3.4 + Release iş akışı onarımı.
- [x] E-2b — **v2.8.3**: CI/Release onarımı (amd64 QBE yükleyici, wasm-threads atomik, runtime yükleme yarışı).
- [x] E-2c — **v2.8.4**: Windows Release onarımı (stage3 `noxc.exe` kaynak kökü, duman testi yolu).
- [x] E-2d — **v2.8.5**: Windows CI araç zinciri onarımı (stage1 LLVM ile).
- [x] E-3 — **v2.9.0**: E4.1–E4.7 + E3.3 tek partide, faz kapanışı (2.8.6 ayrı yayımlanmadı).

## Faz F — Performans turu (plan: `project/faz-f-performans-plani-2026-12.md`; hedef Nox/C → 1, 7 çerçeve belgesi + `nox-perf-suite`)

- [x] F-ön — 2.9.1: QBE `phicopyref` yanlış derleme hatası (kök neden + yama + `noxc` denetimi).
- [x] F-0 — 2.9.2: gerilemeler + doğruluk (F0).
- [x] F-1 — 2.9.3 (dize yineleme, ekleme, `raise` yardımcısı, alt dize arama) + 2.9.4 (`len` O(1), sabitlenmiş dize yerelleri, `nox.strings` bayt tarama). F-2 — 2.9.5 (kaynaşık `if k in d`, dict kavraması ön boyutu, `Set` toplu işlemleri). F-3 — 2.9.6 (döngü sürümleme genişlemesi, GEP adresleme + alan TBAA ile vektörleştirme, tabanlı `%` aralık bilgisi, işlev hizalama). F-4 — 2.9.7 (döngü bölgesinde ödünç yereller, `x = Kurucu(..., x)` taşıması, liste takası, küçük nesne dilimleri) + F-4 devamı 2.9.8 (`match` konusu ödünç, `nonlocal` hücresi, yakalamasız kapanış yerelleri). 2.9.9 — düzeltme (`nonlocal` hücre adı çakışması). F-5 — 2.9.10 (satır içi `raise`/`except`, FFI geri çağrı denetimi, kilit geri çekilmesi, boşta işçi dönmesi + sentetik yerel adları `$`li). F-6 — 2.9.11 (stdlib). FD1–FD3 — 2.9.12–2.9.14: dil eklemeleri (`nox.bits`/`>>>`, modül sabiti varsayılan, `defer`, `@inline`, `@value`, `[T; N]`, SIMD tipleri, `@repr(C)`, `BytesView`, zamanlayıcı kancaları). F-7 — 2.10.0: araç zinciri + kapanış.
## Faz G — Concurrent Bacon–Rajan döngü toplayıcı (belge bekleniyor)
- [ ] G2 (A4'ten) `await ch.send` / `ThreadChannel` / `ThreadHandle.join` iptal uyandırması.
- [ ] G3 (A6'dan) TSan yanlış pozitifi (deadlock denetimi penceresi).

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
