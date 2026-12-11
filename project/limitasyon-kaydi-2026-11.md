# Çerçeve limitasyon kaydı (2026-11-10)

Kaynaklar: aether, nyx, aura, nova, rune, pulse, ember depolarındaki `NOX_LIMITATIONS` belgeleri.
Her madde `v2.1.1` derlemesinde yeniden üretildi ya da bayat çıktı. Durum: `[ ]` açık, `[x]` kapandı (sürümle), `[~]` karar bekliyor, `[-]` bayat/tasarım gereği.

## A. Net hatalar (karar gerektirmez; sırayla düzeltilir)

- [x] **A1 pulse FMT-001** `noxc fmt` `class Box[T]` içindeki `[T]`yi siliyor (yeniden üretildi). — **KAPANDI v2.1.2**
- [x] **A2 pulse FMT-002** `noxc fmt` `"\x00"` kaçışını gerçek NUL baytına çeviriyor (yeniden üretildi). — **KAPANDI v2.1.2**
- [x] **A3 pulse FMT-003** `noxc fmt` `1.0e300` için `NoSpaceLeft` veriyor (yeniden üretildi). — **KAPANDI v2.1.2**
- [x] **A4 pulse FLOAT-001** NaN `!=` LLVM'de `False`, QBE'de `True` (yeniden üretildi; IEEE: `True`). — **KAPANDI v2.1.2**
- [x] **A5 pulse PARSER-001** `-9223372036854775808` doğrudan yazılamıyor (yeniden üretildi). — **KAPANDI v2.1.2**
- [x] **A6 aura L1** İçinde `dict[str, Node]` olan döngü çıkışta askıda kalıyor (yeniden üretildi, 10 sn'de bitmedi). — **KAPANDI v2.1.2**
- [x] **A7 aura L2** `dict`/`set`/`OrderedDict` silme O(n) (aura ölçümü: 10k→20k katı ~5). — **KAPANDI v2.1.3**
- [x] **A8 nyx 2.8** `query_decode` `+` karakterini boşluk yapmıyor (yeniden üretildi: `a+b c`). — **KAPANDI v2.1.2**
- [x] **A9 pulse HTTP-003** GET'te gövde sessizce yok sayılıyor (yeniden üretim bekliyor). — **KAPANDI v2.1.2**
- [x] **A10 nova 8** HEAD yanıtı + keep-alive gövde okuma kilitlenmesi (bekliyor). — **KAPANDI v2.1.2**
- [x] **A11 pulse TASKLOCAL-001** TaskLocal değerleri fiber yok edilirken serbest bırakılmıyor (bekliyor). — **KAPANDI v2.1.2**
- [x] **A12 pulse PROVENANCE-001** `noxc --version` kaynak commit'ini göstermiyor. — **KAPANDI v2.1.2**
- [x] **A13 aura L7** modül düzeyi `str` atamasında çıkışta çökme — **KAPANDI v2.1.30**: kök neden Aura'ya özgü değildi; `return _global` (modül globalini olduğu gibi döndürmek) retain etmiyordu, çağıran sonucu bırakınca `nox_deinit_globals` çift serbest bırakıyordu. Aura'nın `_root: str` hâlini geri alan bir kopyada `files` self-check'i artık geçer.
- [x] **A15 (v2.1.16)** Bir `async def`in okuduğu modül-düzeyi `Channel[T]`/`Task[T]` çıkışta yıkılmıyordu — **KAPANDI v2.1.16**: `nox_deinit_globals` artık `isSpawnRefcountedType` globalleri de bırakır ve async epilog'unda `nox_async_deinit`ten ÖNCE çağrılır (önceden sıra tersti: zamanlayıcı kapatılmış olduğundan `Channel.deinit` çöküyordu).
- [x] **A16 (v2.1.15)** `print(await t)` hesaplanmış str/sınıf/list sızdırıyordu — **KAPANDI v2.1.15**.
- [x] **A17 (v2.1.17)** Global'e dokunan üst-düzey atama/metod çağrıları aradaki ifadelerden önce çalışıyordu (kaynak sırası bozuktu) — **KAPANDI v2.1.17**.
- [x] **A18 (enum işinde bulundu, enum'dan bağımsız)** `for t in xs:` döngü değişkeninin adı sonradan `t: Sınıf = ...` ile yeniden bildirilince listenin elemanı erken serbest kalıyordu — **KAPANDI v2.1.23** (`unifyLoopVarLocals`, `genForList` retain/release).
- [x] **A14 aura L5** `docs/language/memory.md` `__del__ yok` diyor, `__del__` var (belge). — **KAPANDI v2.1.4**

## B. Dil/derleyici özellikleri (küçük, tasarımı belli)

- [x] **B1 aura L3** `class Sub(Base[int])` somut jenerik taban (yeniden üretildi: sözdizimi hatası). — **KAPANDI v2.1.5**
- [x] **B2 nova 9** `spawn obj.method()` ve içe aktarılan `async def` (metot hâlâ reddediliyor; içe aktarma yeniden üretilecek). — **KAPANDI v2.1.5**
- [x] **B3 aura L4** bellek ayırma sayacı (`nox.mem.stats()`). — **KAPANDI v2.1.5**

## C. Karar gerektirenler (AGENTS.md §16: mimariyi etkiler, sorulmadan yapılmaz)

- [x] **C1 ember NL-002/003** fiber'ı bloklamayan uyku (`sleep_ms` fiber içinde kooperatif) ve zaman aşımı/ilk biten (`Task.wait`, `wait_any`) — **KAPANDI v2.1.6** (Channel için zaman aşımı **v2.1.34**'te geldi: `ch.wait(ms) -> bool`).
- [x] **C2 ember NL-005** `TaskGroup[T]` (`nox.tasks`) — **KAPANDI v2.1.10**; çıplak `list[Task[T]]` hâlâ yazılamaz (codegen `Unsupported`), grup tutamak sınıfı kullanır. Ayrıca `Task` alanlı sınıfların yığına terfisi ve `spawn` geçici argümanı sızıntıları düzeltildi.
- [x] **C3 ember NL-004** CPU-bound görevi sonlandırma — **KAPANDI v2.1.19**: kooperatif `nox.tasks.checkpoint()`/`is_cancelled()` + `ThreadHandle.cancel()` (kullanıcı kararı: işbirlikçi, önleyici değil).
- [x] **C4 ember NL-008** sinyal abonelik API'si (`nox.signal`) — **KAPANDI v2.1.6**.
- [x] **C5 ember NL-006/007/013** Postgres: SQLSTATE/`kind`, `statement_timeout`, `Transaction`, `Pool` **KAPANDI v2.1.8**; fiber-uyumlu (bloklamayan) libpq G/Ç, `set_query_timeout`, `cancel()` (`PQcancel`) **KAPANDI v2.1.17**.
- [x] **C6 ember NL-001** `nox.redis` (RESP2, AUTH/ACL, TLS, Streams, betik/NOSCRIPT, reconnect) — **KAPANDI v2.1.9**; TLS başarılı el sıkışması **v2.1.39'da doğrulandı** (özel CA `ca_file` ile gerçek TLS `redis-server`; public-CA sertifikalı yönetilen servis hâlâ denenmedi).
- [x] **C7 ember NL-009** JSON tam sayı hassasiyeti (2^53 üstü) — `as_int`, `number_text`, `dump` tam metni korur — **KAPANDI v2.1.7**.
- [x] **C8 rune** `nox.terminal` (raw mod, boyut, poll, ham yazma, echo, yetenek tespiti) — **KAPANDI v2.1.7**; Windows'ta terminal denetimi yok (`TerminalError`).
- [x] **C9 aether/nyx/ember** `serve_multicore` işleyici FABRİKASI (worker başına kurulum) + `AtomicRef` — **KAPANDI v2.1.20** (kullanıcı kararı: fabrika, ortak bellek değil). IPv6 çok çekirdekli dinleme **KAPANDI v2.1.32** (`configure(ip_family=...)`); `list`/`dict` paylaşımı kapsam dışı (belgelenmiş worker-başına-kopya modeli).
- [x] **C10 nyx 2.3** şablonda döngü/koşul — `render_blocks` (`for`/`if`/`else`, `loop.*`) — **KAPANDI v2.1.7**; `render` değişmedi.
- [x] **C11 nyx 2.4** `nox.jwt.verify` `exp/nbf/iat` kontrolü — `verify_claims`/`verify_now` eklendi (v2.1.7); `verify` davranışı değişmedi.
- [x] **C12 pulse** protobuf (**KAPANDI v2.1.18**: `nox.protobuf` tel formatı), gRPC (**KAPANDI v2.1.33**: `nox.grpc` istemcisi (+ sunucu `nox.grpc_server` v2.1.41; üst veri/süre/trailer/gzip yanıtı v2.1.44); h2c + TLS/ALPN `connect_tls` v2.1.35; çift yönlü araya girme, mTLS ve sıkıştırma açık), UDP (**KAPANDI v2.1.15**: `nox.udp`), Buffer→str köprüsü ve gzip→bytes (**KAPANDI v2.1.13**: `nox.bytes.str_from_list/to_str/...`); mikro/nano-saniye saat (**KAPANDI v2.1.13**: `now_ns`, `monotonic_ns`).
- [x] **C13 ember NL-010/011/014** UUIDv7 (**KAPANDI v2.1.7**: `uuid7`, `uuid7_at`, `uuid7_timestamp_ms`), property-test (**KAPANDI v2.1.12**: `nox.property`), zaman dilimi (**KAPANDI v2.1.14**: `nox.timezone`).
- [x] **C14 aether 5** Üst-düzey fonksiyon dekoratörleriyle işleyici kaydı (`router_from_decorators`/`decorator_handler`) zaten vardı ve conformance testli; sınıf/metod dekoratörlerinin işleyici olması kullanıcı kararıyla (2026-11-10) KAPSAM DIŞI.
- [x] **C15 pulse TYPE-001** tagged union / enum — **KAPANDI v2.1.21** (`enum` + `match/case`, konumsal+anahtar sözcüklü bağlama, kapsamlılık denetimi). Alt maddeler: **C15a** jenerik enum — **KAPANDI v2.1.24**; **C15d** nitelikli jenerik tür açıklaması (`m.Option[int]`, `m.Box[int]`) — **KAPANDI v2.1.28**, **C15b** iç içe/literal desen ve `case ... if` koruması — **KAPANDI v2.1.25**, **C15c** editör grameri (tree-sitter `grammar.js`, VS Code tmLanguage) `enum`/`match`/`case` anahtar sözcükleri — **KAPANDI v2.1.27**.

## D. Bayat ya da tasarım gereği (iş yok)

- [-] aether 4 / nyx 2.6 liste ataması kopya: tasarım (değer semantiği); belge notu yeterli.
- [-] aura L6 `isinstance`/`weakref` yok: tasarım kararı.
- [-] nova 1-7, nyx bölüm 1/5: kapanmış.
- [-] pulse QBE-001/002, MODULE-001, FIBER-001, FS-001, HTTP-001/002, JSON-001, STR-001, CLOCK-001, TASKLOCAL-002/003: belgelenmiş tasarım sınırları.

## F. Çerçeve doğrulaması (Prism/Ember/Pulse/Chronos, 2026-11-24, v2.2.63)

Tam tablo: `project/framework-limitasyon-dogrulama-2026-11-24.md`. Özet:

- [x] **F1 Prism** `__all__` sabit + cephe yeniden dışa aktarım; sondaki virgül; `_ = ifade`; akıcı `Sinif.fabrika().yontem()`; `nox.test.assert_false`; `nox.zlib` (zlib/ham deflate/crc32/adler32) — **KAPANDI v2.2.63**.
- [x] **F2 Ember NX-006** TLS IP SAN (`rediss://127.0.0.1`) — **KAPANDI v2.2.63** (`tls_client.zig` `verifyHostNameOrIp`).
- [x] **F3 Pulse** NOX-TYPE-003 (`match` kol-kapsamlı bağlama), NOX-ASYNC-001 (`Task.cancel()` askıdaki recv/await'i uyandırır), NOX-CODEGEN-003 (`with self.alan`) — **KAPANDI v2.2.63**.
- [x] **F4 Chronos NXL-009** SQLite NUL okuma — **KAPANDI v2.2.63** (yazma yönü `bind_text` NUL'da keser: açık).
- [-] **F5 BAYAT** (yeniden üretilemedi/zaten kapalı): Chronos NXL-002/003/004/005/007/008/010, Prism NXL-003/005, Pulse FMT/CODEGEN-001/002/QBE-002; TEKRARLANAMADI: NXL-001.
- [-] **F6 TASARIM GEREĞİ**: Pulse NOX-TYPE-002 (yalnız modül-düzeyi global; belge notu), NOX-HTTP-005 (`max_connections` erken dönüş; belge netleştirildi), Prism `\x80` kaçışı / `int(float)` / taşma sarma / işlev içi `import` / `list[Task[T]]`.
- [ ] **F7 Açık (ayrı karar)**: `import m; m.SABIT` niteleyicili modül sabiti okuma ve `facade.helper()` niteleyicili yeniden-dışa-aktarım çağrısı; `nox.sqlite` `bind_text` NUL'da keser; `await ch.send`/`ThreadChannel`/`ThreadHandle.join` iptalle uyandırılmaz.


## G. Faz E — çerçeve limitasyonları (2026-12-10, 11 belge)

Tam liste ve durum: `project/faz-e-limitasyon-plani-2026-12.md`.

- [x] **G1 (v2.8.1) dil:** `while True` dönüşü (MissingReturn), optional çağrılabilir daraltması + `(() -> T) | None` tipi, ayrılmış metot adları (`release`/`trace`…), `__all__` içinde protokol, atlanan `Protocol | None` varsayılanı, `spawn` çağrılabilir/optional parametreler, optional dallı üçlü ifade, enum varyantı varsayılanı, `if x is None: x = …` daraltması, `case A | B:`, `await f()`/`await obj.m()` (örtük `spawn`), `mod.f` işlev değeri, projenin kendi modülünün tek kimliği (`import api` + `import <proje>.api`), nitelikli protokol tipi `api.Hook`. Nova 13 (FFI geçici argüman SIGSEGV) yeniden üretilemedi — gerileme golden'ı eklendi.
- [x] **G2 (v2.8.1) stdlib:** protobuf packed sabit genişlik (yaz/oku), `nox.signal.sigwinch()`, Windows `create_dir_all` `\`, `nox.reflect` kaynak adları (ek API; mevcut mangled biçim korunur).
- [x] **G3 (v2.8.2) stdlib/çalışma zamanı/araç:** artımlı `Sha256` + `sha256_file`, `fs.truncate`, canlı alt süreç `nox.process.launch` (Nyx `spawn` adı anahtar sözcükle çakışır), tek işçili sunucuda `ip_family`, `http.stream` `connect_ip`/`ca_file` + yinelenen başlıklar, `tasks.with_timeout`, `noxc publish` varsayılan ref (etiket/uzak HEAD), yol bağımlılığı `"path"`, Linux `qbe` taban ISA. Yan bulgular: jenerik işlevde `Task[T]` parametresi çıkarılmıyordu; `f(spawn g())` kapanış paketlemesinde görev sızıyordu; `noxc build -o` olmayan dizinde `AccessDenied` (Release iş akışını v2.2.209'dan beri kırıyordu) — üçü de düzeltildi.
- [x] **G3b (v2.8.3) CI:** v2.8.1'den beri `ci.yml` kırmızıydı, Release kapısı bu yüzden düşüyordu. (1) Linux x86-64 QBE sabit noktası: `loader.load_recursive` tek işlevde ~92 bin satır QBE IR'e büyümüştü; 2.8.1'in eklediği birkaç satır amd64 QBE çıktısında tek parçalı yerel içe aktarmaları (`import clio`) kaybettiriyordu. Aynı IR arm64'te ve LLVM'de doğru. Rosetta altında `--target macos-x64` ile yeniden üretildi; içe aktarma hedef çözümü ayrı işleve (`resolve_import_target`) taşındı, amd64 stage2≡stage3 doğrulandı. **Açık:** QBE amd64 arka ucundaki kök hata (büyük işlevde kayıt ayırma) bulunmadı; çok büyük tek işlevler aynı riski taşır. **v2.8.5:** aynı hata sınıfı Windows'ta da görüldü: zig yokken tohum stage1'i QBE amd64_win ile derliyor, stage1 `driver.nox`'ta `DuplicateDefinition` veriyordu (kod değişmeden commit'e göre geçip düşebiliyordu). CI'da derleyici ikilileri Windows'ta artık LLVM ile derleniyor (`scripts/runtime_artifacts.py`). (2) `nox.atomic` wasm-threads'te atomik değildi (`PlainCell`): 32-bit döndürme kilitli hücre. (3) runtime.yml release varlığı yüklemesi HTTP 404 yarışı: yeniden deneme.
- [x] **G4 (v2.9.0) mimari + araç:** `serve_multicore*` fabrikası başka modülden ve `str` yapılandırmalı (`configure(handler_config=)`), `nox.tasks.set_pool_workers`/`pool_workers` (multicore program havuzu 1 işçiyle başlar), özel 413 (`too_large_body`/`too_large_content_type`), `nox.atomic.Event` (bayrak + kuşak yayını, yoklamalı bekleme), HTTP/3 `peer_addr` (OpenSSL ≥ 4.0) ve worker başına UDP dinleyicisi (`SO_REUSEPORT`; macOS hepsini tek worker'a verir), Windows konsolu (raw/echo/TTY/poll), WASM `--reactor` (`@export`, `loadNoxReactor`) ve `--asyncify` `sleep_ms` host zamanlayıcısı, LSP `positionEncoding`. Yan bulgu: `serve_tls`/`serve_multicore_tls` geçici `str` sertifika yolunu çağrıdan önce bırakıyordu (tohumda da) — düzeltildi.
