# `build.nox` — programlanabilir derleme sistemi (Aşama 5 planı, 2026-11-30)

> Durum: **UYGULANDI v2.2.202** (2026-12-08; bkz. §7). İlk durum: plan (kullanıcı kararı 2026-11-30: Aşama 5'te yapılacak; önce planlanıp selfhost planına eklendi). Mimari kararlar `[K]` ile işaretli
> ve uygulamaya geçmeden önce kullanıcı onayı ister (AGENTS §16). Aşama 4 (codegen) bu işten etkilenmez.
> Bağlantılar: `project/noxc-nightly-selfhost-plani-2026-11.md` §8 (5.6) ve §9 (6.6); güven sınırı AGENTS §9.5; paket sistemi Faz O.

## 0. Özet karar

İki katman, ikisi de **kalıcı** (Zig `build.zig.zon` + `build.zig`, Rust `Cargo.toml` + `build.rs` ile aynı ayrım):

| Katman | Dosya | Biçim | Kim okur | Kod çalıştırır mı |
|---|---|---|---|---|
| Manifest (kimlik + bağımlılık) | `nox.json` (+ `nox.lock`) | bildirimsel JSON | çözümleyici, kayıt defteri, `publish`, LSP, güvenlik taraması, SBOM | **hayır** |
| Derleme grafiği (isteğe bağlı) | `build.nox` | Nox programı (`def build(b: Build) -> None`) | `noxc build` çalıştırıcısı | evet — **kısıtlı yetenek profilinde** |

`build.nox` YOKSA bugünkü davranış AYNEN sürer (`nox.json` `entry`/`bin` + varsayılan adımlar). Basit proje build betiği yazmaz.

## 1. Gerekçe

- C/WASM entegrasyonu (`extern def`, `noxc bindgen` shim'leri, `third_party` kaynakları) derleme zamanında C derlemesi, kod üretimi, çoklu hedef ve
  özel test matrisi ister; bunlar bugün betiklere/CLI bayraklarına dağılmış durumda.
- Manifest kod çalıştırmadan okunabilir kalmalı: bağımlılık çözümü, kilit, yayın doğrulaması ve tedarik zinciri taraması bir programı yürütmeye bağlı olamaz.
- Selfhost: çalıştırıcı (adım grafiği, önbellek, paralellik) ve `nox.build` API'si YENİ bir bileşendir — "önce Zig, sonra Nox" kuralı mevcut bileşenlerin
  taşınması içindir; bu bileşen doğrudan Nox'ta yazılır (Aşama 5'in sürücüsüyle birlikte). `[K1]`

## 2. Güven modeli (en önemli tasarım noktası)

`build.nox` derleme anında çalışan native koddur (AGENTS §9.5'in en tehlikeli hali: bağımlılık eklemek = onun betiğini kendi makinende çalıştırmak).
Hedef, Zig/Cargo/npm'den daha iyi bir model:

1. `build.nox` (ve bağımlılıklarınınki) **`--deny-capability filesystem,network,process,shared_memory,dynamic_code`** ile derlenir (mevcut yetenek denetimi
   altyapısı, spec §3.346). Betik doğrudan dosya yazamaz, süreç başlatamaz, ağa çıkamaz. `[K2]`
2. Tüm yan etkiler `nox.build` API'si üzerinden **bildirilir**, yürütülmez: betik bir adım grafiği (DAG) üretir; çalıştırıcı (güvenilir, `noxc`nin parçası)
   grafiği yürütür. Böylece bir bağımlılığın build adımları **çalıştırılmadan önce** listelenebilir/denetlenebilir: `noxc build --plan` (grafik dökümü).
3. Adım türleri kapalı bir kümedir: `exe`, `lib`, `obj`, `c_source` (yalnız `cc`/`zig cc` ile, bayraklar beyaz listede), `run` (yalnız grafikteki bir
   artefaktı ya da `nox.json`da `build.tools[]` ile beyan edilmiş bir aracı), `codegen` (Nox ile yazılmış, aynı kısıtlı profilde çalışan üreteç),
   `install`, `test`. Rastgele kabuk komutu YOK. `[K3]`
4. Bağımlılıkların `build.nox`'u yalnız kendi paket dizinini okuyabilir ve yalnız kendi önbellek alt dizinine yazar (çalıştırıcı uygular).
5. İlk sürüm: bağımlılık betiği çalıştırmak için kullanıcı onayı (`nox.lock`ta betik hash'i; değişince yeniden onay) `[K4]`.

## 3. API taslağı (`stdlib/nox/build.nox`, ad ve alanlar taslak)

```python
from nox.build import Build, Target, Optimize

def build(b: Build) -> None:
    target: Target = b.standard_target()          # -Dtarget=..., varsayılan host
    opt: Optimize = b.standard_optimize()         # -Doptimize=debug|release
    shim = b.c_source("native/mylib_shim.c", flags=["-O2"])
    app = b.exe("app", root="src/main.nox", target=target, optimize=opt)
    app.link(shim)
    app.link_system("sqlite3")
    b.install(app)
    t = b.test("tests/all.nox")
    b.step("test", "testleri çalıştır").depends_on(t)
    with_json: bool = b.option_bool("json", "JSON desteği", False)   # -Djson=true
    if with_json:
        app.define("NOX_WITH_JSON", "1")
```

- `Build` opak tutamaçtır; adım nesneleri grafiğin düğüm kimlikleridir (Nox nesnesinin iç düzeni dışarı sızmaz — İlke #4).
- Tip sistemi tam zorunlu (İlke #2); yansıma/dinamik kayıt yok (AGENTS §5).
- Seçenekler `-D<ad>=<değer>` ile verilir; bilinmeyen seçenek hata.

## 4. Çalıştırıcı

1. `nox.json` okunur (manifest, kilit); `build.nox` varsa betik **kendi önbelleğinde** kısıtlı profille derlenir (hash: betik + `nox.build` sürümü + noxc sürümü).
2. Betik çalışır → grafiği bir sıralanabilir metin biçiminde döndürür (çalıştırıcı ile betik arasında ayrı süreç; çökme/sonsuz döngü zaman aşımıyla kesilir).
3. Grafik doğrulanır (döngü, bilinmeyen araç, izin dışı yol), sonra paralel yürütülür; adım çıktıları içerik-adresli önbellekte (girdi hash'i → çıktı).
4. Determinizm: aynı girdi → aynı grafik → aynı artefakt (yeniden üretilebilir derleme; SBOM ve imza adımlarıyla — 5.3 — uyumlu).

## 5. Alt aşamalar (Aşama 5.6; her biri ayrı sürüm)

| Alt aşama | İçerik | Kapı |
|---|---|---|
| 5.6.0 | Bu belgenin `[K]` kararları + grafik metin biçimi + `noxc build --plan` sözleşmesi | kullanıcı onayı |
| 5.6.1 | `nox.build` API (exe/lib/obj/install/step/option) + çalıştırıcı (sıralı) + `build.nox` yokken davranış birebir aynı | mevcut CLI testleri yeşil; örnek proje |
| 5.6.2 | Kısıtlı profil (`--deny-capability` + yol denetimi) + `--plan` dökümü | kaçış denemesi testleri (dosya/ağ/süreç) reddedilir |
| 5.6.3 | `c_source` + `link_system` + bindgen shim adımı; `examples/` C entegrasyonlu proje | iki backend, macOS/Linux/Windows |
| 5.6.4 | İçerik-adresli önbellek + paralel yürütme + zaman aşımı | ikinci derleme ~0 iş; ölçüm |
| 5.6.5 | Bağımlılık betikleri: hash kilidi + onay + yalıtım | tedarik zinciri senaryo testleri |
| 5.6.6 | Belgeler (spec, docs, `noxc init` şablonu) | — |

Aşama 6 bağlantısı (6.6): `noxc`nin kendisinin `build.nox` ile derlenmesi selfhost'un bitiş ölçütlerinden biridir; o güne dek derleyici `build.zig` ile kalır.

## 6. Açık kararlar

- `[K1]` Çalıştırıcı doğrudan Nox'ta mı (öneri: evet — yeni bileşen) yoksa önce Zig'de mi?
- `[K2]` Kısıtlı profilin tam yetenek listesi; `clock`/`entropy` izinli mi (öneri: `clock` izinli, `entropy` yasak — determinizm).
- `[K3]` `run` adımında beyan edilmiş harici araçlar (`build.tools[]`) kabul mü, yoksa yalnız grafik içi artefakt mı (öneri: beyanlı araçlar, kilitli hash ile).
- `[K4]` Bağımlılık betiği onayı varsayılan mı, yoksa `--allow-build-scripts` mı (öneri: ilk sürümde açık onay).
- `[K5]` Grafik değişim biçimi (öneri: satır tabanlı, sürümlü metin; JSON'a ek bağımlılık yok).

## 7. Uygulama (v2.2.202, 2026-12-08)

Kullanıcı (2026-12-08): "5.5 işini bitirip yayınladıktan sonra 5.6'yı da tamamla". Kullanıcı başında olmadığı için `[K1]–[K5]` bu belgenin önerileriyle uygulandı:
K1 Nox'ta; K2 `clock` izinli, `entropy` yasak; K3 beyanlı araçlar (`nox.json` `build.tools.<ad>.{path,sha256}`); K4 açık onay; K5 satır tabanlı sürüm-1 metin.
Belgeden sapmalar (gerekçeli):
- (1) Onaylar `nox.lock` yerine ayrı `build.nox.lock` dosyasında. `nox.lock` her `fetch`/`update`te `Lockfile`den yeniden yazılır ve ek alan düşerdi; ayrıca biçimi Zig ile paylaşılıyor.
- (2) `--deny-capability` kullanıcı `extern def`ini kapsamadığı için ek statik denetim var: içe aktarma beyaz listesi `nox.build`/`nox.json`/`nox.strings`; `extern`/`lowlevel`/`wasm_call`/ham işaretçi yerleşikleri yasak.
- (3) Bağımlılık betikleri yalnız `c_source` + `provide`/`provide_system` bildirebilir; sağlananlar tüketen projenin `exe`lerine bağlanır.
- (4) `link`/`link_system` ilk sürümde yalnız `exe`de.
- (5) Paralellik C derlemelerinde (`-j`, `nox.process` `Command.start`/`Child.wait`). Nox derlemeleri sıralıdır, çünkü derleyici durumu süreç içindedir.
- (6) Adım çıktılarının içerik-adresli önbelleği proje kaynaklarının tamamını anahtara katar (bugünkü `noxc run` önbelleğiyle aynı ilke).

Uygulama ayrıntıları spec §3.629'dadır.
