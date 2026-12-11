# Faz E — çerçeve limitasyonları (plan ve durum)

Kaynak belgeler (kullanıcı, 2026-12-10): Nyx `docs/NOX_ISTEK.md` + `docs/NOX_LIMITATIONS.md`, Aether `docs/NOX_GAPS.md` + `docs/NOX_LIMITATIONS.md`, nox-packages `chronos`, `ember`, `nova`, `prism`, `pulse`, `rune` limitasyon belgeleri, nox-studio `limitations.md`.

Kapsam kararı (kullanıcı, 2026-12-10): **hepsi, mimari dahil** — fabrika genişletmesi, havuz boyutu API'si, 413 özel yanıtı, tarayıcı WASM `@export`.

Sürümleme: faz büyük olduğu için alt partiler halinde ilerler; her parti tek test-fast + precheck ile **patch** (2.8.x) olarak yayımlanır, son parti **2.9.0** (faz sonu = minör).

Doğrulama: her madde 2026-12-10'da `noxc 2.8.0` ile yeniden üretildi (prob dosyaları scratchpad'de). "Kapandı" = bugün geçiyor; "Tasarım" = D grubu (`limitasyon-ajan-rehberi.md`), kod değişmez, belge notu.

## Zaten kapalı (2.8.0'da geçiyor — iş yok, çerçevelere bildirilecek)

| Madde | Kanıt |
|---|---|
| Prism: çağrı/imzada sondaki virgül | `f(1, 2,)` çalışır |
| Prism: `_ = expr` | çalışır |
| Prism: zincirleme `G.empty().inc().inc()` | `2` |
| Prism / Pulse: `nox.test.assert_false` | var |
| Prism: `__all__` içinde sabit | kabul ediliyor (yeniden dışa aktarım v2.6.0) |
| Pulse STR-003 `strings.join` NUL | `byte_len` 4 doğru |
| Aether 3.2 `noxc check` çıkış kodu | tip hatasında 1 |
| Aether 3.4 özyineleme codegen | 1000 derinlik geçer (fiber yığını sınırı FIBER-001 tasarım) |

## Tasarım (D grubu, değişmez)

`is` yalnız `None` (TYPE-007), `str` içinde `\x80`-`\xFF` kaçışı (UTF-8; `bytes`/`b"..."` kullanılır), fonksiyon içinde `import`, liste ataması kopya, worker başına modül durumu, TaskLocal miras yok / skaler yok, kooperatif iptal (NXL-006: zorla kesme yok), `serve()` işleyici bariyeri değil (HTTP-005), `nox.fs` yol sınırlamaz (§9.5), sınıf/metot dekoratörü işleyici değil (E5 kararı 2026-11-10 — yeniden açılması ayrıca sorulur).

## E1 — Dil (derleyici, `selfhost/`)

- [x] E1.1 NXL-011 / Nova 18: `while True:` gövdesi döndüren fonksiyonda `MissingReturn` (koşulu `True` olan ve `break` içermeyen döngü sonlanmaz sayılır).
- [x] E1.2 NXL-012: `StopCheck | None` takma adı `None` korumasından sonra çağrılamıyor; satır içi `(() -> bool) | None` ayrıştırılamıyor.
- [x] E1.3 NXL-013: `release` metot adı ayrılmış (`Slot_release` üretilen fonksiyonla çakışma) — üretilen adı ayrılmış ad alanına taşı.
- [x] E1.4 NXL-015: `__all__` protocol adını kabul etmiyor.
- [x] E1.5 TYPE-006 / NXL-005: varsayılanı `None` olan `Protocol | None` parametresi atlanınca "type parameter could not be inferred" (aynı modülde de).
- [x] E1.6 NX-009 + NXL-014: `spawn` paketlemesi `Protocol | None` ve çağrılabilir (`() -> T`) parametreleri reddediyor (hosted).
- [x] E1.7 TYPE-005: üçlü ifadede optional dallar.
- [x] E1.8 TYPE-008: enum varyantı parametre varsayılanı (`mode: Mode = Mode.Identity`).
- [x] E1.9 TYPE-009: `if x is None: x = <değer>` sonrası daraltma.
- [x] E1.10 TYPE-010: `case A | B:` veya-desenleri.
- [x] E1.11 ASYNC-002 / Prism: `await obj.async_metot()` / `await async_fn()` doğrudan (örtük `spawn`).
- [x] E1.12 Aether 3.1: `api.build` modül fonksiyonunu değer olarak geçirmek `UndefinedVariable` (import kullanılmamış sayılıyor).
- [x] E1.13 Modül kimliği: paket kendi içinde `import api` ve `import probe.api` birlikte → `DuplicateDefinition` (aynı dosya iki kez yükleniyor).
- [x] E1.14 Nova 13: FFI argümanında geçici heap ifadesi (`f(x.to_dict())`) SIGSEGV — v2.8.1'de yeniden üretilemedi (iki backend, alan alıcısı + modül işlevi dahil); gerileme golden'ı `conformance_ffi_temp_heap_arg`.

## E2 — Stdlib / çalışma zamanı (küçük)

- [x] E2.1 Nyx 1: `nox.crypto.Sha256` (`update`/`hex`) + `sha256_file(path)`.
- [x] E2.2 Nyx 2: `nox.fs.truncate(path, size)`.
- [x] E2.3 Nyx 3: `nox.process.spawn(cmd) -> Process` (`pid`, `kill`, `try_wait`, `read_stdout`, `read_stderr`; NUL güvenli; `set_timeout` geçerli). `run()` NUL'da hata vermesin mi — belge: `run()` geriye uyumlu kalır.
- [x] E2.4 Pulse PROTOBUF-002: `Writer.packed_fixed64`, `packed_doubles` (+ `packed_fixed32`/`packed_floats`).
- [x] E2.5 Aether 2.2: tek worker `listen`/`serve`/`serve_ws` `configure(ip_family)`'ye uysun (bugün yalnız multicore).
- [x] E2.6 Rune: `nox.signal.SIGWINCH` (POSIX; Windows'ta yok).
- [x] E2.7 Aether 3.3: `create_dir_all` Windows'ta `\` ayırıcısı.
- [x] E2.8 Aether 4.1: `class_init_param_type` mangled ad yerine kaynak adı (`nox.http.HttpRequest`) — paketler (noxen, feather) mangled biçime bağlı olduğundan geriye uyumlu EK API: `class_source_name`, `class_init_param_source_type`; `class_index` iki biçimi de kabul eder.
- [x] E2.9 Pulse HTTP-007 / Nova 14+22: `nox.http.stream` / `stream_upload` `connect_ip` + `ca_file`.
- [x] E2.10 Pulse HTTP-006: akışlı yanıtta yinelenen başlık adı (`\n` ile birleştir, tamponlu istemciyle simetrik).
- [x] E2.11 Aether 1.2: `nox.tasks.with_timeout` (kooperatif; `Task.wait(ms)` + `cancel` üstünde) + belge.

## E3 — Araçlar

- [x] E3.1 Aether 4.2: `noxc publish` varsayılan ref `main` yerine yayımlanan etiket `v{version}` (yoksa uzak HEAD).
- [x] E3.2 Aether 4.3: `nox.json` yol bağımlılığı (path) çalışma ağacını doğrudan kullansın (git ref önbelleği değil).
- [x] E3.3 Studio NOX-002: LSP `positionEncoding` pazarlığı (UTF-16 varsayılan, istemci sunarsa UTF-8) — 2.9.0; tanılama, gezinme, yeniden adlandırma ve anlamsal tokenlar çevrilir.
- [x] E3.4 Ember NX-010: Linux x64 paketindeki `qbe` amd64 emülasyonunda "CPU ISA level" — yayın derleme bayrağı.

## E4 — Mimari (kullanıcı onaylı)

- [x] E4.1 Aether 1.3: `serve_multicore*` fabrikası başka modülden (`app.make_handler`) ve isteğe bağlı `str` yapılandırma argümanlı (`(str) -> handler`).
- [x] E4.2 Aether 2.3: havuz boyutu API'si (`nox.tasks.set_pool_workers(n)`, ilk spawn/serve öncesi) + ölü dalda `serve_multicore` varsayılan havuzu büyütmesin.
- [x] E4.3 Aether 2.4: `configure` ile 413 özel gövde + Content-Type.
- [x] E4.4 Studio NOX-001/003: tarayıcı WASM `@export` (`--reactor`: `_initialize`, durum korunur, skaler + UTF-8 `str` ABI'si), `process` yetkisi gerektirmeyen uyanma (`--asyncify` `sleep_ms` host zamanlayıcısı). **Plandan sapma:** ayırıcı adları `nox_reactor_alloc`/`nox_reactor_free`/`nox_reactor_error` — `nox_alloc`/`nox_free` çalışma zamanının kendi iç ayırıcısıdır (`asap.zig`, `(rt, size)` imzası). JS yardımcısı `loadNoxReactor`.
- [x] E4.5 Aether 1.1: worker'lar arası hafif sinyal/yayın (atomik olay) — tasarım notu ile.
- [x] E4.6 Aether 2.1 / Pulse: HTTP/3 `peer_addr`; çoklu worker UDP.
- [x] E4.7 Rune / E10: Windows konsol raw mode / echo / TTY.

## Partiler

1. **2.8.1** — E1 (dil) + E2.4, E2.6, E2.7, E2.8. ✅ (2026-12-10)
2. **2.8.2** ✅ — E2.1–E2.3, E2.5, E2.9–E2.11, E3.1, E3.2, E3.4 (E2.3 adı `launch`: `spawn` anahtar sözcük). Ayrıca Release iş akışı onarıldı.
3. **2.8.3** ✅ — CI/Release onarımı (2.8.2 yayını Release kapısında düştü): amd64 QBE yanlış derlemesi (yükleyici), wasm-threads atomik sayaç, runtime yükleme yarışı.
4. **2.8.4** ✅ — Windows Release onarımı (stage3 `noxc.exe` kaynak kökü, duman testi yolu).
5. **2.8.5** ✅ — Windows CI araç zinciri onarımı (stage1 QBE amd64_win yanlış derlemesi → LLVM).
6. **2.9.0** ✅ (2026-12-11) — E4.1–E4.7 ve E3.3 tek partide (kullanıcı kararı: 2.8.6 ayrı yayımlanmadı); faz kapanışı. Notlar: HTTP/3 `peer_addr` OpenSSL ≥ 4.0 ister (3.5/3.6'da boş); multicore programlar havuzu 1 işçiyle başlatır; `serve_tls` geçici yol argümanı düzeltmesi (kod üreteci yolları erken bırakıyordu).

## Faz kapanışı — çerçevelere bildirim listesi (2.9.0)

Faz E kapandı. Her çerçeveye "artık `noxc ≥ <sürüm>` ile geçiyor" diye bildirilecek maddeler:

| Çerçeve | Kapanan (sürüm) |
|---|---|
| Nyx | `Sha256`/`sha256_file`, `fs.truncate`, `process.launch` (adı `spawn` değil: anahtar sözcük) — 2.8.2 |
| Aether | 1.1 `nox.atomic.Event`, 1.3 fabrika başka modülden + `configure(handler_config=)`, 2.1 HTTP/3 `peer_addr` (OpenSSL ≥ 4.0), 2.3 `set_pool_workers`, 2.4 özel 413 — 2.9.0; 1.2, 2.2, 3.1, 3.3, 4.1–4.3 — 2.8.1/2.8.2; 3.2, 3.4 zaten kapalıydı |
| nox-studio | NOX-001 `--reactor` + `@export`, NOX-003 `sleep_ms` host zamanlayıcısı, NOX-002 LSP `positionEncoding` — 2.9.0 |
| Pulse | HTTP-006/007, PROTOBUF-002 — 2.8.1/2.8.2; HTTP/3 `peer_addr` + worker başına UDP — 2.9.0 |
| Rune | `SIGWINCH` — 2.8.1; Windows konsolu (raw/echo/TTY) — 2.9.0 |
| Nova | 13 (yeniden üretilemedi, golden), 14/22, 18 — 2.8.1/2.8.2 |
| Prism | sondaki virgül, `_ =`, zincirleme, `assert_false`, `__all__` sabiti (zaten kapalı); `await` doğrudan — 2.8.1 |
| Ember | NX-009/010, NL-004 — 2.8.1/2.8.2 |
| Chronos | protokol/optional maddeleri (E1.4–E1.6) — 2.8.1 |
