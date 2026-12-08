# Selfhost Aşama 5: Sürücü ve araçlar Nox'ta (plan, 2026-12-04)

Üst plan: `project/noxc-nightly-selfhost-plani-2026-11.md` §8. Önceki aşama: Aşama 4 TAMAM (v2.2.184). Sıra (kullanıcı, 2026-12-04): **5 → 6 → 7**.
Değişmez kural: tam geçiş. Taşınan her komut, Zig karşılığının tüm bayraklarını, çıktılarını, hata iletilerini ve çıkış kodlarını eksiksiz karşılar. Kısmi geçiş yapılmaz, Zig'e geçici dayanak da bırakılmaz.

## 0. Hedef ve ürün

- **Çıktı:** `noxc-nox`. `main`i Nox'ta yazılmış, bağımsız bir derleyici ikilisi. Stage0 (`noxc`, Zig) onu **normal `noxc build`** ile derler (`--selfhost-obj` kullanılmaz), ardından önceden derlenmiş `noxrt.o` ile bağlanır. Aşama 6'da bu ikili stage1 olur.
- **Hat tamamen Nox'ta:** dosya okuma → modül yükleme → Nox parser → Nox denetleyici → Nox kod üreteci → `.ssa`/`.ll` → `qbe`/`clang`/`cc` (`nox.process`) → bağlama. Zig köprüsü (`selfhost_glue.zig`, `selfhost_ck_bridge.zig`, düz AST serileştirmesi) bu yolda **kullanılmaz**.
- **Referans:** `noxc` (Zig) ve `noxc-nightly`. Bunlar parite kapısının karşı tarafı olarak kalır. Zig ön yüzü Aşama 6'dan sonra emekliye ayrılabilir (ayrı karar).

## 1. Envanter (Zig, taşınacak yüzey)

| Bileşen | Zig dosyası | Satır | Not |
|---|---|---|---|
| CLI ayrıştırma + komutlar | `compiler/main.zig` | 7184 | nightly/selfhost geliştirme komutları hariç ~5.5k |
| Modül yükleme | `compiler/module_loader.zig` | 1128 | import çözümleme, paket yolu, `__all__` |
| Proje / manifest | `compiler/project.zig` | 388 | `nox.json` |
| Paket sistemi | `compiler/pkg/*.zig` (15 dosya) | 3417 | fetch/index/registry/auth/credentials/install/run_cache/cache_prune/progress/source_kind |
| İmza/SBOM/yükseltme | `pkg/signing`, `attest`, `sbom`, `upgrade` | ~1250 | `pkg/*` içinde |
| Yardımcılar | `public_api` 662, `host_adapt` 731, `qbe_target` 267, `syntax_report` 177, `frontend` 146, `wasm_compiler` 195, `wasm_link` 108, `sandbox` 115, `effect_graph` 74, `report_sink` 39 | ~2.5k | |
| **Toplam** | | **~15k** | tahmin ~17–19k Nox satırı |

Komutlar (`cmd*`): build, run, test, check, fmt, explain, expand, public-api, version/help, init, fetch, update, add, delete, install, uninstall, list, refresh, cache, search, publish, login, logout, whoami, upgrade, sbom, sign (+ keygen/trust/revoke/verify/lock/register alt komutları).
**Kapsam dışı:** `lsp_main`/`lsp_nav` (2.4k) ve `bindgen` (2.4k), öneri K3. Selfhost geliştirme komutları (`tokens`, `ast*`, `parse-nox`, `*-diff`, `*-bench`, `selfhost-*`) da kapsam dışı, öneri K5.

## 2. Kararlar `[K]`

**Karar (kullanıcı, 2026-12-04): K1–K6'nın tümü önerildiği gibi onaylandı.** Bağımsız `noxc-nox`; köprüsüz hat; LSP/bindgen Zig'de (7.6); `build.nox` 5.1–5.5 sonrası ayrı tur; geliştirme komutları kapsam dışı (7.4); `NOXC_BIN` eklenir (varsayılan `zig-out/bin/noxc`).

- **K1 Ürün şekli:** bağımsız `noxc-nox` (öneri), yoksa Zig `main` + Nox komut katmanı.
- **K2 Köprüsüz hat:** Nox parser'ın AST'si denetleyiciye ve kod üretecine doğrudan, bellek içinde verilir. Düz AST serileştirmesi bu yolda kalkar (öneri: evet). Nightly köprüsü parite aracı olarak kalır.
- **K3 LSP/bindgen:** Zig'de kalır. Kararı Aşama 7.6'ya ertelenir (öneri: evet).
- **K4 `build.nox` (5.6, ayrı tasarım K1–K5):** Aşama 5'in sonunda mı yapılsın, yoksa Aşama 6'dan sonra mı (6.6 ona bağlı)? Öneri: 5.1–5.5 bitince ayrı tur. Bu sıra Aşama 6'yı bekletmez.
- **K5 Geliştirme komutları** (`cg-diff`/`ck-diff`/bench): `noxc-nox`a girmez, Aşama 7.4'te yeniden ele alınır.
- **K6 CLI test koşucusu:** `tests/cli/*.zig` (48 dosya) `zig-out/bin/noxc` yolunu sabit kullanıyor. `NOXC_BIN` ortam değişkeniyle ikili seçilebilsin mi (öneri: evet; varsayılan değişmez)?

## 3. Dilimler

Her dilim tek bir sürüm olarak çıkar (tur akışı: ölç → port → parite → fikstür/mutant → regress → test-fast → belge → yayın).

- **5.0 Altyapı:** [x] v2.2.185 (cli_diff 58 çağrı 0 fark, mutant 24/24; stdlib: `nox.os.write_stdout/write_stderr/executable_path`)
  - `selfhost/driver.nox.in` iskeleti (`main`, argüman ayrıştırma, `version`/`help` birebir).
  - `zig build nightly` ek olarak `zig-out/bin/noxc-nox` üretir.
  - **`scripts/cli_diff.py`:** komut korpusu (`tests/cli/cli_corpus.txt`), `noxc` ↔ `noxc-nox` karşılaştırması: stdout, stderr, çıkış kodu, üretilen dosyaların hash'i.
  - K6 ortam değişkeni.
  - Komut × bayrak matrisi belgesi (bu plana ek): `project/selfhost-asama5-matris-2026-12-04.md` (stdlib eksik listesiyle birlikte).
- **5.1a check:**
  - Nox modül yükleyici (`module_loader` tam yüzeyi: göreli/paket/stdlib yolu, `__all__`, yeniden dışa aktarma, döngü tanısı).
  - `project.zig` (`nox.json`).
  - `noxc check` tüm bayraklarıyla (`--deny-capability`, hedef kuralları).
  - Tanı çıktısı birebir: korpus 355+ tanı, `ck_deny_diff` matrisi `noxc-nox` ile.
  - **Ölçüm (2026-12-04) ve alt dilimler.** Zig hattı: dosya → Zig parser → `module_loader` birleştirmesi (core.nox koşulsuz + içe aktarılan modüllerin üst düzey adları `seg_..._ad` ile yeniden adlandırılıp kullanıcı gövdesinden ÖNCE eklenir; paket takma adı kanonikleştirme, paket-göreli içe aktarma `__nox_pkg_P__m`, `__all__` → exports, `from M import VAR` takma değişkenleri, kapsam-farkındalı gölgeleme `shadowedMap`) → `ast_flat.encodeModule` → Nox denetleyici. Nox `Ast` tek kaynak tamponuna bağlı (`src`), bu yüzden köprüsüz hatta her içe aktarılan dosya ayrı ayrıştırılır, yerinde yeniden adlandırılır ve kullanıcı `Ast`ine **şemadan üretilmiş derin kopya** ile taşınır (dizeler `sb`ye; Zig gibi yalnız kullanıcı modülünün ifade span'leri tutulur).
    - **5.1a-1:** [x] v2.2.186 (loader_diff 1900+ dosya 0 fark + paket fikstürleri `tests/loader`; mutant turu). `gen_selfhost_ast.py` → `c_<Tür>` derin kopyalayıcı (Ast → Ast); `selfhost/loader.nox` (çözümleme sırası, rename, `__all__`, takma değişkenler, paket kuralları; `module_loader.zig` tam yüzeyi). Kapı: `noxc ast --full --resolved <dosya>` (Zig birleşik modül dökümü) ↔ Nox birleşik `Ast` dökümü bayt-birebir (`scripts/loader_diff.py`: golden korpus + stdlib + proje/paket fikstürleri) + mutantlar.
    - **5.1a-2:** [x] v2.2.187 `noxc-nox check` (check_diff 1990 dosya × 11 bayrak kümesi 0 fark; `nox.process` PATH düzeltmesi). **5.1a-3** [x] v2.2.188: getirme dalı (fetch/progress/nox.lock), `Command.env`; `check` tamam. (`project.nox` 5.1a-1'de geldi: manifest/kilit/kök/önbellek yolu) `syntax_report` Nox'a (içe aktarılan ve kullanıcı dosyasında sözdizimi tanısı), `resolveImportsForBuild`in getirme dalı (fetch/git, nox.lock yazımı) ve (`nox.json`, kaynak dizinleri, kilit/alias kökleri) Nox'a; `noxc-nox check` tüm bayraklarıyla (denetleyici `2 = kapsam dışı` dönerse açık hata, Zig'e düşüş yok). Kapı: `cli_diff --only check`, tanı korpusu, `ck_deny_diff` matrisi `noxc-nox` ile.
    - Risk: yığın derinliği (noxc-nightly 256 MiB yığında koşuyor); düğüm numarası sırası Zig kodlamasından farklı olabilir (5.1b IR paritesinde ölçülür).
- **5.1b build/run (hosted):** [x] v2.2.189 (5.1c ile tek parti; `--dump/-v` ve `--host-abi`/`--export-*` 5.1d partisine kaldı, o zamana dek açık hata)
  - `.ssa`/`.ll` yazma, `qbe`/`clang`/`cc` çağrısı, `noxrt.o` bağlama.
  - `--backend`, `-o`, `--emit-*`, `--release`, run önbelleği (`pkg/run_cache`), `run` + `runAndWait` (çıkış kodu/sinyal aktarımı).
  - Kapı: `cg_e2e.py` 675 golden program iki backend'de `noxc-nox` ile.
- **5.1c Hedefler:** [x] v2.2.189 (`--host-abi`/`host_adapt` hariç → 5.1d). `qt-android-mask` yeniden değerlendirildi: KALICI eşdeğer (maskeyi ayıran tüketici yok).
  - `--target` (masaüstü/mobil/wasm/freestanding), `--lib`/`--lib-split`/`--host-abi`, `-g`, sandbox (`sandbox.zig`), `wasm_link`/`wasm_compiler`, `host_adapt`, `qbe_target`.
  - Kapı: `mobile_target_test`, `freestanding_build_test`, `host_abi_test`, `desktop_lib_emit_test`, `wasm*` testleri `NOXC_BIN=noxc-nox` ile.
- **5.1d Araç komutları:** 5.1d-1 [x] v2.2.190 (`explain`/`fmt`/`init`/`test` + `--dump/-v`); 5.1d-2 [x] v2.2.192 (`--host-abi`/`--export-*`/`--specialize`/`--strict-export`/`--module-name`, `public-api`, `expand`; `selfhost/hostabi.nox` + `hostast.nox`). `checkNoLowlevelEscape` portu [x] v2.2.193 (spec §3.624).
  - `test` (`pkg/test_runner`), `fmt` (zaten Nox biçimlendiricisi), `explain`, `expand`, `public-api`, `init`.
  - Kapı: ilgili `tests/cli/*_test.zig`.
- **5.2 Paket sistemi:** 5.2a [x] v2.2.194 (`search`/`add`/`delete`/`fetch`/`update`/`install`/`uninstall`/`list`/`refresh`/`cache`; `selfhost/pkg.nox`, spec §3.625; `pj-lock-empty` geri eklendi). 5.2b [x] v2.2.195 (`publish`/`login`/`logout`/`whoami` + `sign`/`sbom`; `selfhost/sign.nox`, spec §3.626; `nox.ed25519.public_key`/`sign`/`public_key_valid`). 5.3 [x] v2.2.198 (`upgrade`; `selfhost/upgrade.nox`, spec §3.627; `nox.tar.unpack_modes`, `nox.gzip.decompress_binary`, `nox.http.stream_error_name`, `nox.fs.set_mode`; `sign`/`sbom`/`attest` 5.2b'de bitti). 5.5 [x] v2.2.201 (CLI davranış paritesi; `zig build cli-test` + `NOXC_BIN`, `cli_diff` 5.5 bölümü, spec §3.628). 5.6 [x] v2.2.202 (`build.nox`: `selfhost/buildscript.nox` + `nox.build`, kısıtlı profil, önbellek, paralel C, bağımlılık betiği onayı; spec §3.629). 5.7 [x] v2.2.203 (perf + bellek kapanışı; `scripts/cli_perf.py`, spec §3.630). 5.8 [x] v2.2.204 (belge). **Aşama 5 bitti.**
  - `fetch/update/add/delete/install/uninstall/list/refresh/cache/search/publish/login/logout/whoami`, kilit dosyası, kimlik bilgileri, ilerleme göstergesi.
  - Kapı: `install_test`, `noxpkg_auth_smoke.py`, yerel kayıt sunucusuna karşı uçtan uca.
- **5.3 Yükseltme/imza/SBOM:**
  - `upgrade` ve `sign` (keygen/trust/revoke/verify), `sbom`, `attest`.
  - ed25519/sha256 için `nox.crypto`/`nox.ed25519` kullanılır. İmza çıktısı Zig'le bayt-birebir olmalı.
- **5.5 CLI davranış paritesi [x] v2.2.201:**
  - `tests/cli/*` (48 dosya, LSP/bindgen hariç) `NOXC_BIN=noxc-nox` ile yeşil.
  - `cli_diff.py` tam korpus 0 fark.
  - Yardım ekranları, hata iletileri ve çıkış kodları birebir.
- **5.7 Perf + bellek kapanışı [x] v2.2.203** (`python3 scripts/cli_perf.py`: uçtan uca 0,98–1,03×; sürücü-tek selfhost 1,48× süre / 0,57× RSS; IR/kaynak dilimi bayt başına `list[int]` dönüşümü kaldırıldı):
  - `noxc-nox build` uçtan uca süre ≤ 2× `noxc` (ReleaseFast; C/qbe süresi dahil). RSS ≤ 2×.
  - `NOX_RC_STATS=1` ile sızıntı yok.
- **5.8 Belge [x] v2.2.204:** spec §3.631, CHANGELOG, `selfhost/README.md`, `docs/internals/architecture.md` + `testing.md` (noxc-nox), nightly planında §8 [x]. **Aşama 5 bitti.**
- **5.6 `build.nox` [x] v2.2.202:** K1–K5 belge önerileriyle (kullanıcı gözetimsiz tamamlanmasını istedi); ayrıntı `project/build-nox-tasarimi-2026-11-30.md` §7.

## 4. Kapılar (her dilimde)

- `python3 scripts/cli_diff.py [--only <komut>]`: 0 fark (stdout/stderr/çıkış/dosya hash).
- Var olan kapılar korunur: `cg_regress`, `ck_regress`, `ck_deny_diff`, `selfhost_fixpoint.sh`, `cg_eco.sh`, `cg_e2e.py`, test-fast, precheck.
- Yeni Nox kodu: fikstür + mutant (`scripts/cg_mutants.py` modeli; sürücü için `cli_mutants`) ve sızıntı sayacı.

## 5. Riskler

- **Süreç/IO yüzeyi:** `nox.process`/`nox.fs`/`nox.os`ta Zig'in kullandığı bir çağrı eksikse (sinyal aktarımı, ortam, `exec`, kalıcı dosya izinleri), stdlib önce Zig'de genişletilir, sonra kullanılır. Eksikler 5.0'da listelenir.
- **Ağ:** paket komutları `nox.http`/`nox.tls` ister. TLS ve vekil sunucu davranışı Zig `std.http` ile aynı olmalı.
- **Bellek:** sürücü tek seferlik çalışır. Arena kullanımı serbesttir, yine de sızıntı sayacı sıfır olmalıdır.
- **Derleme süresi:** `noxc-nox`un kendisi ~65k satır Nox. Stage0 ile derleme süresi ölçülür (Aşama 6 bütçesi).
