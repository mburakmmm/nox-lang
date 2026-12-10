# selfhost/: Nox derleyicisi (Nox ile yazılmış)

v2.4.0'dan beri derleyicinin, dil sunucusunun (`noxlsp`) ve `bindgen`in TEK kaynağı bu dizindir; Zig derleyicisi kaldırıldı
(yedeği depo dışında, `git archive v2.3.0`). Çalışma zamanı (`runtime/`) Zig'de kalır.

## Derleme

- Günlük: `sh scripts/build-noxc.sh` (v2.7.0) — çalışma zamanını + stdlib'i `zig build` ile `zig-out`a kurar, sonra `scripts/runtime_artifacts.py compiler`:
  tohum `noxc` (`scripts/seed.lock`'taki yayımlanmış sürüm ya da `NOX_SEED_NOXC=<yol>`) `driver.nox`u stage1'e derler, stage1 bu dizindeki
  `build.nox`u çalıştırır → `zig-out/bin/noxc-nox` (= `noxc`) + `noxlsp-nox` (= `noxlsp`). `--no-runtime` zig build'i atlar.
- Sabit nokta (CI ve yayın): `python3 scripts/bootstrap.py --backend llvm|qbe --seed release` — stage2 ≡ stage3 bayt-birebir.
  Ayrıntı: `docs/internals/bootstrap.md`.
- Derleyicinin TEK derleme tanımı: `build.nox` (`cd selfhost && noxc build` → `nox-out/bin/noxc` + `noxlsp`), sürüm `nox.json`dan; `build.zig` yalnız çalışma zamanıdır.

## Üretilmiş dosyalar (elle DÜZENLEMEYİN)

`lexer.nox`, `parser.nox`, `formatter.nox`, `typecheck.nox`, `codegen.nox`, `loader.nox`, `syntax_report.nox`, `hostast.nox`, `noxlsp.nox`, `wasm_host_js.nox`,
`ast_schema.nox` üretilmiştir. Kaynakları `*.nox.in` şablonları ve `ast_schema.txt`; üreticiler `scripts/gen_selfhost_lexer.py`,
`scripts/gen_selfhost_parser.py`, `scripts/gen_selfhost_ast.py` (`--check` güncelliği doğrular, precheck'te koşar). Şablonların okuduğu
tablolar `schema/` altındadır: token türleri (`token.zig`), Unicode tanımlayıcı tabloları (`unicode_ident.zig`), ayrılmış C simgeleri
(`reserved_symbols.zig`) ve WASM ABI tablosu (`wasm_abi_table.zig`). Bunlar yalnızca VERİdir (Zig sözdizimiyle yazılmış); derlenmez.
`build_info.nox` derleme adımının yazdığı, git'e girmeyen dosyadır.

Elle yazılanlar: `driver.nox` (komut satırı), `compile.nox` (ortak ön yüz hattı), `types.nox` (tip tablosu), `buildcmd.nox`/`buildopts.nox`
(build/run), `tools.nox` (`explain`/`fmt`/`init`/`test`), `hostabi.nox` (host ABI), `pkg.nox`/`fetch.nox`/`progress.nox`
(paketler), `sign.nox` (kayıt defteri, imza, SBOM), `upgrade.nox`, `buildscript.nox` (proje `build.nox`), `project.nox`, `clio.nox`,
`qbe_target.nox`, `bindgen.nox`.

## Kurallar

- Yeni dil özelliği doğrudan burada yapılır; golden test + İKİ backend (LLVM, QBE) şarttır (`AGENTS.md` §7).
- Tohum kuralı: `selfhost/` ve stdlib, `scripts/seed.lock`taki sürümle derlenebilmelidir. Yeni bir özelliği burada KULLANMAK için önce
  özelliği yayımla, tohumu ilerlet (`scripts/update_seed.py`), sonra kullan.
- **Liste takma adı kuralı:** büyüyen bir listeye (`append`) yerel bir takma adla değil her zaman sahibi olan alan/değişken üzerinden ekle
  (`st.out.append(x)`); `a = st.out; a.append(x)` büyümede bayatlayabilir.
- `ad := ifade` yalnızca sağ taraf tipi açıksa; aksi halde tam tip yazılır.
- Gizli `--selfhost-obj` bayrağı (main'siz nesne) yalnız `scripts/runtime_leaf_audit.py` içindir.
