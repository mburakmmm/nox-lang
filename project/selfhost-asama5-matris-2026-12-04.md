# Selfhost Aşama 5.0: komut × bayrak matrisi ve stdlib eksik listesi (2026-12-04)

Ana plan: `project/selfhost-asama5-plani-2026-12-04.md` (K1–K6 onaylı). Kaynak: `compiler/main.zig` (v2.2.184), mekanik çıkarım. Her `cmd*` fonksiyonunun `main.zig` içindeki geçişli yardımcılarında `std.mem.eql/startsWith(u8, _, "-…")` ile karşılaştırılan literaller sayıldı. Bayrak ayrıştırma `main.zig` dışında yok; yalnız `sandbox.zig` bwrap argümanı üretir.

## 1. Global ön-geçiş (`realMain` L341–500)

Alt komut ayrıştırıcıları bu bayrakları görmez, listeden çıkarılırlar.

| Bayrak | Biçim | Not / `noxc-nox` kararı |
|---|---|---|
| `--deny-capability` | `X` / `=X`; env `NOX_DENY_CAPABILITY` | Birebir taşınır (5.1a). |
| `--vfs-dir` | `X` / `=X` | Birebir (5.1c, wasm32-freestanding run). |
| `--frontend`, `--checker`, `--codegen` | `zig\|nox` / `=…` | Nightly seçicileri. **Karar (kullanıcı onayı, 2026-12-04):** `noxc-nox` `nox` değerini kabul eder (no-op), `zig` için normal `noxc`'nin `nox` hatasının aynası olan bir ileti verir, çıkış 1. Normal `noxc` ile `cli_diff` bu bayraklarda bilinçli fark olarak listelenir. |
| `version`/`--version`/`-V`, `help`/`--help`/`-h`, argümansız → help | | 5.0 (`printHelp` L172, `cmdVersion` L3744 `--build-info`). |
| helpable alt komutlarda ilk argüman `--help`/`-h` → help | publish add delete install uninstall login sign refresh cache search sbom | 5.0 |

Ortam (bir kez okunur): `NOX_HOME`, `HOME`, `NOX_RESOURCE_DIR`, `NOX_ALLOW_INSECURE_TRANSPORT`, `NOX_RUN_CACHE_MAX_MB`, `NOX_UPGRADE_API_BASE`, `NOX_UPGRADE_DOWNLOAD_BASE`, `NOX_INDEX_URL`, `NOX_PUBLISH_API_BASE`, `NOX_SANITIZE_THREAD`, `NO_COLOR`, `TERM`, TR yerel ayar tespiti (`detectTurkishLocale`), stderr ANSI/tty tespiti (renk + canlı ilerleme).

## 2. Komut matrisi

Çıkış kodu: aksi belirtilmedikçe hata = 1, `run`/`test` çocuk sürecin kodunu aktarır (sinyalle biterse 1).

| Komut | Zig | Kendi bayrakları | Ek ortam | Dilim |
|---|---|---|---|---|
| `build` / tekil dosya (legacy) | `cmdBuild` L3330 | `--dump`/`-v`, `-o`, `-g`, `--backend`, `--release`, `--profile`, `--target`, `--threads`, `--asyncify`, `--emit-asm/-obj/-shared-lib/-static-lib`, `--export-modules/-public/-select`, `--strict-export`, `--strict-spawn-shared`, `--host-abi`, `--module-name`, `--specialize`, `--selfhost-obj` (geliştirme, K5) | `ANDROID_NDK_HOME/ROOT`, `NOX_CLANG_EXTRA`, `NOX_FRAME_POINTERS`, `NOX_WASM_NAMES` | 5.1b/5.1c |
| `run` | `cmdRun` L3374 | build kümesi + `--sandbox`, `--allow-net`, `--allow-process[=]`, `--allow-read=`, `--allow-write=`, `--allow-serve`, `--net-allow=` | build + `TMPDIR` | 5.1b/5.1c |
| `test` | `cmdTest` L3601 | build kümesi | build | 5.1d |
| `check` | `cmdCheck` L4403 | build kümesinin derleme-öncesi alt kümesi (`--target`, `--profile`, `--host-abi`, export bayrakları…) | | 5.1a |
| `explain` | `cmdExplain` L5557 | check ile aynı küme | | 5.1d |
| `expand` | `cmdExpand` L5398 | `--json`, `--module`, `--modules`, `--package`, `--public-api`, export bayrakları, `--host-abi`, `--module-name`, `--specialize`, `--strict-export` | | 5.1d |
| `public-api` (expand üzerinden) | `cmdPublicApi` L5230 | — | | 5.1d |
| `fmt` | `cmdFmt` L3767 | `--stdout` | | 5.1d |
| `init` | `cmdInit` L4345 | — | | 5.1d |
| `version` | `cmdVersion` L3744 | `--build-info` | | 5.0 |
| `fetch` / `update` | L4251 / L4293 | — | | 5.2 |
| `add` | L2207 | `--ref` | | 5.2 |
| `delete` | L2295 | — | | 5.2 |
| `install` | L2597 | `--ref`, `--force` (+ derleme hattı) | build + `PATH` | 5.2 |
| `uninstall` / `list` | L2976 / L3002 | — | | 5.2 |
| `refresh` | L2846 | `--force` (+ derleme hattı) | build + `PATH` | 5.2 |
| `cache` | L2927 | `--all`, `--dry-run` | | 5.2 |
| `search` | L2154 | — | | 5.2 |
| `publish` | L2342 | `--description`, `--key`, `--no-attest`, `--ref`, `--source`, `--tags` (çıkış 2 de var) | | 5.2/5.3 |
| `login` / `logout` / `whoami` | L2484 / L2545 / L2569 | `--no-browser` | `NOX_NO_BROWSER` | 5.2 |
| `upgrade` | L2066 | `--check` (çıkış 0/1 anlamlı) | | 5.3 |
| `sbom` | L6868 | `-o` | | 5.3 |
| `sign` keygen/lock/register/check/trust/revoke/verify | L6895 | `--key`, `--label`, `--require` | | 5.3 |

**Kapsam dışı:** `bindgen`, LSP (K3). `tokens`, `ast`, `ast-roundtrip`, `ast-unflat-test`, `parse-nox`, `parse-bench`, `fmt-bench`, `lex-bench`, `types-diff`, `types-bench`, `ck-diff`, `cg-diff`, `selfhost-info`, `selfhost-contract` (K5). Not: `tokens`/`ast` normal `noxc`'de de açık. `noxc-nox` bunları tanımadığı için legacy yoluna düşer (dosya adı sanılır). `cli_diff` korpusunda bilinçli fark olarak işaretlenir.

Ayrıntılı bayrak değer/hata iletileri her dilimin başında o komutun Zig kodundan çıkarılır. Bu tablo kapsam envanteridir.

## 3. Zig std yüzeyi → Nox stdlib eksikleri

Sürücü dosyalarında (main, module_loader, project, pkg/*, yardımcılar; lsp/bindgen hariç) sayılan kullanım.

| İhtiyaç (Zig) | Kullanan | Nox'ta durum | Eksik / iş | Dilim |
|---|---|---|---|---|
| `std.process.spawn` + `wait`, **stdio miras**, çıkış kodu (sinyal → 1) | `runAndWait`, `runWasi`, sandbox | `nox.process.Command.run()` yalnız çıktıyı yakalar | **EKSİK:** `Command.status()` (stdio miras, bekle, kod döndür; sinyal ayrımı) | 5.1b |
| `std.process.run` + `environ_map` (çocuğa özel ortam) | `fetch.zig` (git), auth | yalnız `os.set_var` ile ebeveyn ortamı | **EKSİK:** `Command.env(k,v)` / `env_clear()` (ebeveyni kirletmeden) | 5.2 |
| `std.process.run` çıktısında NUL bayt | qbe/clang/cc tanıları (metin) | NUL varsa `ProcessError` | Yeterli (araç çıktıları metin); doğrulanacak | — |
| `executablePathAlloc` / `executableDirPathAlloc` | `cmdVersion --build-info`, `resolveResourceDirs` | yok | **EKSİK:** `nox.os.executable_path()` | 5.0 |
| `currentPathAlloc`, `std.c.realpath`, `fs.path.*` | main, project | `os.current_dir`, `path.canonicalize/join/basename/dirname/extension/is_absolute` | `path.resolve` (`..` normalize, dosya sistemine dokunmadan) ve `stem`: **doğrulanacak/eksik** | 5.1a |
| `std.process.exit` (232 yer) | her yer | `os.exit` | Var | — |
| stderr/stdout ayrı yazma, tamponlu | main | `print` (stdout), `console.*`? | **Doğrulanacak:** ham stderr yazma (iletilerin bayt-birebir olması için) | 5.0 |
| `supportsAnsiEscapeCodes`/isatty (stderr) | renk, ilerleme | `terminal.is_tty` | stderr fd seçimi **doğrulanacak** | 5.0 |
| `readFileAlloc` (48), `writeFile` (51), `createDirPath` (26), `deleteTree` (9), `deleteFile`, `copyFile`, `rename`, `access`, `statFile` (mtime), `iterate`/`walk` | her yer | `fs.read_to_string/write_string/_atomic/create_dir_all/remove_dir_all/remove_file/copy/rename/exists/metadata/read_dir` | `walk` = `read_dir` ile yazılır. **İkili güvenlik doğrulanacak** (`.o`, tarball, ikili önbellek) | 5.1b |
| `setPermissions` / çalıştırılabilir bit | upgrade, install (kopyalanan ikili) | yok | **[x] v2.2.198:** `nox.fs.set_mode(path, mode)`; çalıştırma biti `nox.tar.unpack_modes`ten (metadata.mode gerekmedi) | 5.2/5.3 |
| `File.setTimestamps` | `run_cache` LRU işareti | yok | **EKSİK:** `fs.set_mtime(path, ms)` | 5.1b |
| `std.Thread.spawn` | `run_cache` arka plan budama | `nox.thread` | Var; eşdeğerlik doğrulanacak | 5.1b |
| `std.http.Client` (+ `Decompress`, özel başlık, method) | index, registry, upgrade, auth | `nox.http.request/get/post` | **Doğrulanacak:** ikili gövde (tarball), gzip/deflate açma, yönlendirme, vekil (`HTTPS_PROXY`), TLS doğrulaması Zig ile aynı mı | 5.2 |
| `std.Uri.parse` | index, registry, upgrade | `nox.url.parse` | Var; alan eşdeğerliği doğrulanacak | 5.2 |
| `std.json.parseFromSlice` / `Stringify` / `json.fmt` | project, pkg/* | `nox.json` | Var. **Çıktı biçimi bayt-birebir** (alan sırası, boşluk, kaçış) doğrulanacak | 5.1a |
| `crypto.hash.sha2` (sha256) | run_cache, signing, attest, upgrade | `crypto.sha256(str)` | Var. İkili veri (NUL) üzerinde **doğrulanacak** | 5.1b |
| `crypto.sign.Ed25519` keygen + sign + verify | signing, attest | `ed25519.verify`, `fingerprint` | **EKSİK:** `ed25519.keygen()` (tohumdan / rastgele), `ed25519.sign(sec, msg)` | 5.3 |
| `std.tar.extract`, `std.zip.extract`, `compress.flate.Decompress` | upgrade | `nox.tar.unpack`, `nox.zip.unpack`, `gzip.decompress_bytes`, `nox.zlib` | Bellek içi açma var. **Çalıştırılabilir bit / mod** taşınmıyor: `TarEntry`'de mod alanı **eksik** | 5.3 |
| `std.c.clock_gettime`, `Timestamp.now`, `time.ns_per_*` | süre ölçümü, ilerleme | `nox.time.now_ms/now_ns/monotonic_ns` | Var | — |
| `std.os.windows.GetLastError` | upgrade (Windows yeniden adlandırma) | yok | Windows'ta çalışan ikiliyi değiştirme yolu **doğrulanacak** | 5.3 |

**5.0'da Zig runtime'a eklenecekler (öncelik):** `os.executable_path`, ham stderr yazma (gerekirse), stderr isatty. **İlgili dilimden önce:** `Command.status()` (5.1b), `fs.set_mtime` (5.1b), `Command.env` (5.2), `fs.set_mode` + tar modu (5.2/5.3), `ed25519.keygen/sign` (5.3). Her ekleme: Zig shim + `.nox` sarmalayıcı + golden/birim test (AGENTS §7, §13).
