# Selfhost Aşama 4 — kod üreteci devir notu (her dilim sürümünde güncellenir)

> Plan: `project/selfhost-asama4-plani-2026-11-29.md` (K1–K7 onaylı, 2026-11-30). Bu not bir sonraki oturumun "nereden devam" belgesidir.

## Durum

| Dilim | Sürüm | Durum |
|---|---|---|
| 4.0 Altyapı | v2.2.119 | ✔ `--codegen zig\|nox`, `cg-diff ir\|snap\|explain\|selftest` (`--per-fn`), `scripts/cg_regress.sh`, Nox iskeleti (`selfhost/codegen.nox.in`) |
| (ara) | v2.2.120 | Windows CI düzeltmesi, paralel `scripts/cg_mutate.py`, `-Dnightly-obj` |
| 4.1 Dikiş + metin | — | sıradaki |

## Mimari (4.0'da kurulan)

- **Nox tarafı:** `selfhost/codegen.nox.in` (şablon; `scripts/gen_selfhost_parser.py` → `selfhost/codegen.nox`; `selfhost/selfhost.nox` `import codegen`). Giriş `nox_cg_emit(mode, body_start, body_len, flags)`,
  metin `nox_cg_text(0 = IR | 1 = why)` + `nox_cg_out_buffer()`. Durum `Cg` (çıktı `list[u8]`, geçici/etiket sayaçları, `string_data`/`fmt_data` havuzu, LLVM declare listesi).
- **K1:** üreteç `ck_current()` (typecheck'in `CG`'si) + `loaded_ast()` (denetim SONRASI AST) okur; önkoşul aynı çalışma zamanında `selfhost_ck_bridge.analyzeNox` başarısı.
  Denetleyici yeniden yazımları (`ck.rw_*`) taşıyan düğüm 4.0'da kapsam dışıdır (`rw:expr`/`rw:stmt`) — Zig codegen bunları köprü meta'sı üzerinden görür; Nox tarafı
  her `rw_*` türünü kendi dilimi geldikçe doğrudan uygulamalı.
- **Zig tarafı:** `compiler/selfhost_cg_bridge.zig` (`emit(a, nrt, flat, .module|.per_fn, EmitOptions)`), `compiler/selfhost_cg_diff.zig` (IR ayrıştırma, `$strN`/`$fmt_litN`
  normalleştirme, `compareFns`/`compareModule`, `selftest`), `compiler/main.zig` (`--codegen`, build yolu, `cmdCgDiff`, ortak `writeExplainRecords`/`zigExplainText`).
- **Kipler:** 0 = modül (tam IR ya da durum 2 + tek why; build yolu modülü BÜTÜNÜYLE Zig'e düşürür ve not basar); 1 = işlev düzeyi (üretilebilen işlevler + why satırları).
  4.0'da kip 0 HER ZAMAN kapsam dışıdır (`item:module-synthetics`: dispatch tabloları vb. Nox'ta yok) — eksik IR asla üretime gitmez.
- **`EmitOptions` bayrakları** (`optFlags`): 1 `-g`, 2 kütüphane, 4 `lib_split`, 8 `--host-abi`, 16 LLVM üçlüsü — hepsi 4.0'da `opt:N` kapsam dışı.

## 4.0'da Nox'ta üretilenler (Zig ile işlev düzeyinde birebir, iki backend)

- Sabit biçim başlığı (17 `$fmt_*`, LLVM'de `@nox_ascii_chars`), veri bölümü (`string_data` pinned başlık + `fmt_data`), LLVM kuyruğu (declare flush + `!0..!7`).
- Dikiş alt kümesi: `func_header_start/param/end`, `label`, `jmp`, `jnz`, `ret`, `func_end`, `op2imm` (ceq/cne w/l, add/sub), `call`, `call_variadic`, `ll_ensure_declared`,
  `ll_operand` (`$sym` → `ptrtoint`, `d_` ondalık). Wasm çağrı uyarlaması, dolaylı çağrı, alloca/hoist yolu YOK (4.1/4.10).
- `$main` eşzamanlı yolu (`genMain`): çalışma zamanı kurulum/söküm, dispatch kaydı, gevşek `expr_stmt` deyimleri; `print(<str|int değişmezi>)` hızlı yolu (str: boş-işaretçi korumalı,
  QBE `nox_print_str`+newline / M:N'de `nox_println_str`).
- `moduleUsesAsync` / `moduleUsesMulticorePool` TAM portu (`expr_uses`/`stmt_uses`, k = 0/1; `mn_qbe` hesabı Zig'in aynısı).

## Araçlar

- `noxc-nightly cg-diff ir [--backend qbe|llvm] [--per-fn] [--summary|--list] [--why] [--dump-dir D] [--limit N] <dosya...>` — referans: Zig checker + Zig codegen.
- `cg-diff snap --per-fn <fixture...>` — referans: `tests/golden/ir_snapshots/<dizin>/<ad>.ssa` (`codegen_ir_diff_test.zig` ile aynı yükleyici, QBE).
- `cg-diff explain <dosya...>` — referans `noxc explain` metni; Nox tarafı 4.4'e dek `unsupported` (`explain:ownership-4.4`).
- `sh scripts/cg_regress.sh [--quick]` — tüm işler paralel; kapı `diff=0 nox_err=0` (+ `--per-fn`: `fn_diff=0 fn_extra=0 header_diff=0 decl_diff=0`); `main m <bk>`: her `m_*.nox`
  için `$main` üretilip eşleşmeli, `main u <bk>`: `u_*.nox` kapsam dışı kalmalı. `CG_STRICT=1` `unsupported>0`ı da hata yapar (4.11'den sonra varsayılan).
- Fixture: `tests/fixtures/cg_main/` (`m_*` = 4.0 kapısı, `u_*` = kapsam dışı kalması gerekenler).
- Mutasyon turu (v2.2.120): `python3 scripts/cg_mutate.py [--jobs N] [--only a,b]`; mutantlar + kapılar `scripts/cg_mutants.py` (her dilim EKLER, eskiler kalır).
  Depoya dokunmaz; taban önce yeşil olmalı. Süre: nesne derleme paralel (~25 sn/nesne), bağlama SIRALI (~13 sn/mutant; `zig build nightly -Dnightly-obj`
  grafiği depo içine ortak `runtime/async_rt/*.o` yazdığı için paralel bağlama yarışır — hızlandırma adayı: o adımı önbellekli/çıktı-bildirimli yapmak).
  Not: düz `zig build nightly` kaynak değişmese de ~50 sn (stage0 sistem komutu her seferinde koşar) — ayrı iyileştirme adayı.

## Tuzaklar / dersler

- En küçük program ~4100 satır IR (prelude Exception hiyerarşisi + dispatch + `List_str_release`); `noxc build` yükleyicisi her modüle ~85 prelude/stdlib işlevi + 20 `extern def`
  ekler — "modülde işlev var" kapsam dışı sayılırsa hiçbir şey üretilemez; Zig'in yaptığı gibi yalnız async/havuz taraması yapılmalı.
- Aynı `extern def` birleşik selfhost modülünde iki kez bildirilemez (`DuplicateDefinition`): `nox_u8list_extend_from_str` formatter'dan içe aktarılır.
- `Exception` alt sınıfı kurucusu ileti ister: `CgUnsupported(why)`.
- LLVM'de `printf` ilk çağrı sitesinin imzasıyla bir kez declare edilir (`declare void @printf(i64)`; sonraki variadic çağrılar yeniden declare etmez) — Zig'in aynısı, korunmalı.
- Her `print(str)` kendi `"None"` `$fmt_litN`ını üretir (interning yok) — sayı modül geneli olduğundan işlev düzeyinde içerik normalleştirmesi şart.

## Sıradaki dilim (4.1) başlangıç listesi

1. `qbe_emit.zig` (395) + `llvm_emit.zig` (1174) dikişinin KALANI: load/store/alloc + alloca hoist (`alloc_insert_pos`, `flushHoistedAllocs`, `llvm_alloca_ptrs`), atomik ARC
   (`qbeAtomicAdd*`), `qbeJnzCold/L`, `qbePhi`, tüm aritmetik/karşılaştırma tablosu (`cmpSpecFor`, `arithOpFor`), dönüşümler, wasm imza tablosu yolu (4.10'a bırakılabilir — karar yaz).
2. `codegen.zig` çekirdeği: `mod_cache`, `internFmtString`/`emitStringLiteral` tam kullanım, `mangleNonAsciiSymbols` (kip 0 çıktısının son adımı!), sayaç sıfırlama noktaları.
3. Kapı: skaler aritmetik/print fixture'ları (yerel değişkenli `$main`) işlev düzeyinde iki backend; mutasyon turu.
