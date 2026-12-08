# selfhost/: noxc-nightly'nin Nox ile yazılmış bileşenleri

Plan ve takip listesi: `project/noxc-nightly-selfhost-plani-2026-11.md`. Bu dizin yalnızca **nightly** ikilisine girer (`zig build nightly`); normal `noxc` bu dizinden habersizdir.

## Nasıl çalışır

1. `zig build nightly`: kurulu `noxc` (stage0) `selfhost/lexer.nox` dosyasını `noxc build --selfhost-obj` ile **`main`siz** bir nesneye (`zig-out/nightly/selfhost.o`) derler. Bu bayrak gizlidir ve kullanıcıya açık değildir (kararı: plan §3.1, seçenek B).
2. Nesne, `noxrt.o` ve `compiler/main.zig` (nightly seçeneği açık) tek ikilide birleşir: `zig-out/bin/noxc-nightly`.
3. Zig tarafı: `compiler/selfhost_glue.zig`. `nox_runtime_init()` → `nox_lib_init(rt)` (dispatch tablosu + modül global'leri) → Nox işlevleri → `nox_lib_fini(rt)` → `nox_runtime_deinit(rt)`.

## Stil ve sözleşme

- Her üst düzey `def` dış bağlantılı bir C simgesidir; Nox işlevleri gizli ilk parametre olarak `rt` alır (`i64`). Simge çakışmasını önlemek için bu dizindeki dışa açık işlevler `sh_` önekiyle başlar (Aşama 1'de lexer girişi `nox_lex`).
- **Liste takma adı kuralı (D1.2):** büyüyen bir listeye (`append`) yerel bir takma adla değil her zaman sahibi olan alan/değişken üzerinden ekle (`st.out.append(x)`); `a = st.out; a.append(x)` büyümede bayatlar. Bayt okuma `lowlevel` içinde ayrı işlevde yapılır (sınıf kurma/`list[Sınıf]` orada yok). Bulgu defteri: `project/selfhost-dogfood-defteri-2026-11.md`.
- `ad := ifade` yalnızca sağ taraf tipi açıksa; aksi halde tam tip yazılır. Bu dizinde async/`spawn` yok (`--selfhost-obj` bunları reddeder).
- Veri sınırı düz sayı arabelleği (`ptr[u8]`, `lowlevel` içinde) ya da bayt tamponudur; Nox nesneleri Zig'e sızdırılmaz.
- Yeni dil özellikleri önce Zig derleyicisinde, farksal testle sonra buraya.

## Dosyalar

- `lexer.nox.in`: elle düzenlenen **kaynak** (Aşama 1, Nox lexer'ı). `lexer.nox`: `scripts/gen_selfhost_lexer.py` ile ÜRETİLEN dosya (token türü sayıları, anahtar sözcük işlevi, Unicode tabloları); elle düzenlenmez, `--check` ile güncelliği denetlenir (precheck + `zig build test`).
- `nox.json`: proje bildirimi. `tests/`: Aşama testleri için ayrılmış dizin (farksal testler `scripts/frontend_diff.py`de).

## Denemeler

`selfhost/spike/` Aşama 0'ın kanıt deneylerini içerir (0.1: Zig→Nox çağrısı).

## Aşama 2 (parser)

`parser.nox` ÜRETİLMİŞTİR: kaynak `parser.nox.in`, üretici `scripts/gen_selfhost_parser.py` (`--check` güncelliği doğrular). `ast_schema.nox` da üretilmiştir (`scripts/gen_selfhost_ast.py`). Doğrulama: `noxc-nightly parse-nox <dosya>` (Nox parser + Nox yazıcısı) ↔ `noxc ast --full`; `scripts/frontend_diff.py --component parser --stderr [--fuzz N]`; bütçe: `noxc-nightly parse-bench <dosya> [tekrar] --max-ratio=3 --max-mem=2` (ReleaseFast çalışma zamanıyla).

## Aşama 2.13 (biçimlendirici)

`formatter.nox` ÜRETİLMİŞTİR (`formatter.nox.in` + `scripts/gen_selfhost_parser.py`). `noxc-nightly fmt <dosya>` Nox hattını kullanır; doğrulama: `scripts/frontend_diff.py --component fmt` (`noxc fmt --stdout` ↔ `noxc-nightly fmt --stdout`); bütçe: `noxc-nightly fmt-bench <dosya> [tekrar] --max-ratio=3 --max-mem=2`. Modül-düzeyi global adları modüller arasında benzersiz olmalıdır (bkz. dogfood D2.3).

## Aşama 3 (tip denetleyici)

`types.nox` (3.1, ELLE yazılmış; üretilmiş değil): tip tablosu `TT` (düz sütunlar + hash-consing → `TypeId`), `SymbolId` intern havuzu, sınıf hiyerarşisi, `assignable`/`format`/`mangle`/`ty_validate`. Tasarım: `project/asama3-tasarim-kararlari-2026-11-24.md`. Doğrulama: `noxc-nightly types-diff [adet] [tohum]` (Zig `typecheck/types.zig` ↔ Nox; `zig build frontend-diff-test` ve `tests/cli/selfhost_contract_test.zig` içinde) ve bütçe: `noxc-nightly types-bench [k] [m] [tekrar] --max-ratio=1.3` (ReleaseFast nightly gerekir). Kurallar: tip = `TypeId` (tamsayı), asla Nox nesnesi/ağacı değil; sembol = `SymbolId`; `func` tipinden önce çocuklar kurulur; hash adımı 40 bit maskeli (taşmaya bağımlı değil).

`typecheck.nox` ÜRETİLMİŞTİR (3.2+; kaynak `typecheck.nox.in`, üretici `scripts/gen_selfhost_parser.py`, `--check` güncelliği doğrular): kapsam/sembol tabloları (`Scope`, `declare_var`, modül global tabloları), `stmts_assign_name`. Doğrulama: `noxc-nightly ck-diff scope [ops] [tohum]`, `ck-diff assign <dosya...>`, bütçe `ck-diff bench [kapsam] [ad] [işlem] [tekrar] --max-ratio=1.3` (ReleaseFast).

3.3 (kapsam-kapılı): `typecheck.nox` kapsam dışı yapıda `CkUnsupported` fırlatır (durum 2); kapsam-içi programlarda `noxc-nightly ck-diff check <dosya...>` GERÇEK `checker.check` ile sonuç/kod/ileti/satır/span/tüm tanılamaları karşılaştırır. Tohumlu program üreteci: `scripts/ck_gen.py --out DIR --count N --seed S` (kasıtlı hatalı programlar dahil).

`codegen.nox` ÜRETİLMİŞTİR (Aşama 4.0+; kaynak `codegen.nox.in`, aynı üretici): Nox kod üreteci (QBE + LLVM, tek `qbe*` dikişi). Nox denetleyicisinin süreç içi durumunu (`ck_current()`, `loaded_ast()`) okur; `noxc-nightly --codegen nox` ile seçilir, kapsam dışı modül bütünüyle Zig codegen'e düşer. Doğrulama: `noxc-nightly cg-diff ir|snap|explain [--per-fn] <dosya...>`, `sh scripts/cg_regress.sh [--quick]`; durum ve sıradaki dilim `project/selfhost-codegen-devir-notu.md`.


## Aşama 5 (sürücü: `noxc-nox`)

**Durum: bitti (v2.2.185–v2.2.204).** Kullanıcıya dönük özet: `docs/internals/architecture.md` (noxc-nox) ve `docs/internals/testing.md`.

`driver.nox` ELLE yazılmıştır (üretilmiş değil): `main`i Nox'ta olan bağımsız derleyici sürücüsü. `zig build nightly` onu stage0 `noxc build` ile (`--selfhost-obj` OLMADAN) `zig-out/bin/noxc-nox`a derler; Zig köprüsü kullanılmaz. `build_info.nox` aynı adımda üretilir ve git'e girmez (sürüm/commit/hedef/kip). Referans `compiler/main.zig`: her taşınan komut bayrakları, stdout/stderr ve çıkış koduyla birebir olmalıdır. Doğrulama: `python3 scripts/cli_diff.py [--only <komut>]` (korpus `tests/cli/cli_corpus.txt`, bilinçli farklar `@nox-only`), `python3 scripts/cli_mutants.py`, `NOXC_BIN=zig-out/bin/noxc-nox` ile `tests/cli`. Plan: `project/selfhost-asama5-plani-2026-12-04.md`, matris: `project/selfhost-asama5-matris-2026-12-04.md`.

Modül yükleyici (5.1a-1): `loader.nox` ÜRETİLMİŞTİR (`loader.nox.in` + `scripts/gen_selfhost_parser.py`); `project.nox` elle yazılmıştır. `ast_schema.nox` artık `cp_<Tür>` derin kopyalayıcılarını da içerir. `loader_dump.nox` yalnız parite aracıdır (K5, `noxc-nox`a girmez). Doğrulama: `python3 scripts/loader_diff.py --build`, `python3 scripts/loader_mutants.py`; paket fikstürleri `tests/loader/` (`home/` = önbellekli `NOX_HOME`).

`check` (5.1a-2): `compile.nox` (ortak ön yüz hattı), `syntax_report.nox` (ÜRETİLMİŞ; `syntax_report.nox.in`), `buildopts.nox`, `qbe_target.nox`, `clio.nox` elle yazılmıştır. Doğrulama: `python3 scripts/check_diff.py [--flags "..."]`, `python3 scripts/cli_mutants.py`.

build/run (5.1b/5.1c): `build.nox` elle yazılmıştır; `wasm_host_js.nox` ÜRETİLMİŞTİR (`compiler/wasm_host.mjs`, `gen_selfhost_parser.py`). Kod üreteci girişi `codegen.cg_emit_ast` (+ `cg_extern_froms`, `cg_scalar_local_names`). Doğrulama: `cli_diff.py`, `CG_E2E_DRIVER=nox CG_E2E_BACKEND=qbe|llvm python3 scripts/cg_e2e.py`, `NOXC_BIN=zig-out/bin/noxc-nox zig test -lc tests/cli/<ad>_test.zig`.

Araç komutları (5.1d-1): `tools.nox` elle yazılmıştır (`explain`/`fmt`/`init`/`test`); `test` çok dosya turu `clio.set_catch(True)` ile derleme hatasını `BuildAbort` olarak yakalar. `--dump/-v` dökümü `codegen.cg_dump_ast` (sahiplik raporu `ow_*`, kısa AST `ad_*`).

Host ABI (5.1d-2): `hostabi.nox` elle yazılmıştır — Zig `host_adapt.zig` (sınıf/async adaptör sentezi) + `public_api.zig` (`--export-*`/`--specialize`, `public-api`, `expand --json/--public-api/--host-abi`) portu; AST'den bağımsız özetler `hostast.nox` (`hostast.nox.in` + `gen_selfhost_parser.py`). Çok modüllü sıra Zig `StringHashMap` yinelemesini (`zig_map_order`, Wyhash tohum 0) birebir taklit eder; kod üretici hataları `!` önekiyle Zig iletisini taşır.

Paket komutları (5.2a): `pkg.nox` elle yazılmıştır — `search`/`add`/`delete`/`fetch`/`update`/`install`/`uninstall`/`list`/`refresh`/`cache prune` (Zig `main.zig` + `pkg/index.zig`/`install.zig`/`cache_prune.zig`); manifest ve `installed.json` yazımı `project.nox`, uzak ref çözümü `fetch.nox`. `install` derlemesi `clio.set_catch(True)` ile `BuildAbort`u yakalar (Zig `buildOne` hata döndürür).

Kayıt defteri ve imza (5.2b): `sign.nox` elle yazılmıştır — `login`/`logout`/`whoami`/`publish` (imzalı kanıt), `sign` alt komutları ve `sbom` (Zig `main.zig` + `pkg/credentials.zig`/`auth.zig`/`registry.zig`/`source_kind.zig`/`signing.zig`/`attest.zig`/`sbom.zig`). Ed25519 `nox.ed25519` (`public_key`/`sign`/`verify`/`public_key_valid`) üzerinden; gizli dosyalar 0600 (boş yaz → `nox.fs.set_mode(…, 0o600)` → içerik; v2.2.198 öncesi `chmod` süreci).

Yükseltme (5.3): `upgrade.nox` elle yazılmıştır — Zig `pkg/upgrade.zig` + `main.zig` `cmdUpgrade`: GitHub release listesinden en yüksek kararlı etiket, `--check`, Homebrew/AUR/snap/AppImage reddi, 3 denemeli indirme (`nox.http.stream`, 3xx elle izlenir, en çok 5), isteğe bağlı `.sha256`, `.upgrade-scratch/final`e çıkarma (`nox.gzip.decompress_binary` + `nox.tar`, `strip_components = 1`, çalıştırma biti `nox.tar.unpack_modes` → `nox.fs.set_mode`), önce `bin/<exe>` sonra kalan ağaç. Fikstürler `tests/cli/upgrade/` (`@fakereg` sahte GitHub).

CLI paritesi (5.5): `NOXC_BIN=zig-out/bin/noxc-nox zig build cli-test` (yalnız `tests/cli/*`) ve `python3 scripts/cli_diff.py` (ReleaseFast ikililer; `tests/cli/cli_corpus.txt`) kapılarıdır; bilinçli farklar `@nox-only` satırlarıdır.

Derleme betiği (5.6): `buildscript.nox` elle yazılmıştır (Zig karşılığı yok, K1). Proje kökündeki `build.nox`u kısıtlı profilde derleyip ayrı süreçte çalıştırır, sürüm-1 grafik metnini doğrular ve yürütür: `--plan`, `-D`, `--prefix`, `-j`, bağımlılık betiği onayı (`build.nox.lock`). API: `stdlib/nox/build.nox`. Fikstürler: `tests/cli/buildnox/`.

Perf + bellek (5.7): `python3 scripts/cli_perf.py` (ReleaseFast ikililer) `noxc-nox build`i `noxc build` ile karşılaştırır. Uçtan uca ve sürücü-tek (sahte araç zinciri) kiplerde süre/RSS ≤ 2× olmalı; ayrıca `NOX_RC_STATS` ile alloc == free denetlenir. Büyük tamponları metne çevirirken bayt başına `list[int]` kurmayın: `list[u8]` için `nox_u8list_to_str`, ham adres dilimi için `nox_str_from_addr` (selfhost içi extern'ler; `formatter.nox.in`, `loader.nox.in`).

Paket getirme (5.1a-3): `fetch.nox`, `progress.nox` elle yazılmıştır; `cli_diff` getirme fikstürleri `tests/cli/fetch/` (`@gitrepo=` deterministik yerel depo kurar).
