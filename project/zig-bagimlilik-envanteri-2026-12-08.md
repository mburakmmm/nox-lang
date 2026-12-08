# Aşama 7.0 — Zig bağımlılık envanteri ve "Zig'siz" kabul ölçütü (2026-12-08, v2.2.211)

Kaynak plan: `project/noxc-nightly-selfhost-plani-2026-11.md` §9.5. Kararlar (kullanıcı, 2026-12-08): 7.1 imza = şimdilik SHA256 manifesti;
7.2 resmi araç zinciri = Unix'te `clang`/`cc`, Windows'ta LLVM-MinGW, çapraz derlemede `clang -target` (+ gerekiyorsa sysroot).

## 1. Kullanıcı zamanı (kurulu `noxc` / `noxc-nox` çalışırken)

Zig sürücüsü `compiler/main.zig` ile Nox sürücüsü `selfhost/build.nox` + `selfhost/buildopts.nox` + `selfhost/buildscript.nox` birebir aynı yolları izler.

| Yol | Bugün | 7.2 hedefi |
|---|---|---|
| C sürücüsü seçimi (`ccDriver` / `cc_driver`) | **v2.2.212 (7.2a) tamam:** Unix `clang`, yoksa QBE + `cc`; Windows MinGW `clang`, yoksa QBE + MinGW `cc` | — |
| Yerel LLVM exe (`.ll` + runtime) | **v2.2.212 tamam:** yalnız `clang` | — |
| Masaüstü `--target` LLVM (`resolveRelease`, `zig cc -target <üçlü>`) | **v2.2.213 (7.2b) tamam:** `clang -c -target` + paketteki tarifle `lld` (`lib/sysroot`); macOS ana makinede macOS hedefi sistem `clang` | — |
| QBE yolu çapraz hedef (`cc_argv`) | **v2.2.213 tamam:** `.s` → `clang -c -target` + tarifle `lld` | — |
| Freestanding bağlama | **v2.2.213 (7.2c) tamam:** `clang -c -target <arch>-unknown-none-elf` + `ld.lld` tarifi | — |
| WASM (wasi-libc) | **v2.2.213 (7.2c) tamam:** `clang -c -target wasm32-*` + paketteki wasi-libc/compiler-rt ile `wasm-ld` | — |
| `--emit static_lib` arşivi | **tamam:** `ar` / `libtool` / `llvm-ar` | — |
| Mobil (iOS: `xcrun clang`, Android: NDK `clang`) | Zig yok | değişmez |
| Runtime nesneleri | `lib/noxrt-<hedef>.o` önceden derlenmiş (Zig'de üretilir) | değişmez; v2.2.211'den beri ABI damgalı + manifestli (7.1) |
| `build.nox` (`buildscript.nox`) araç üçlüsü | **v2.2.213 tamam:** `clang -target` (+ `NOX_C_SYSROOT`) | — |

## 2. Derleme zamanı (depo geliştiricisi)

- `zig build` (derleyici `noxc`, `noxlsp`, tüm `noxrt-*.o`, `noxclibs-*.a`, `compiler-rt-wasm32*.a`) ve `zig build nightly` (`noxc-nightly`, `noxc-nox`).
- `noxc-nox` stage0 `noxc` (Zig) ile derlenir; Aşama 6 sabit noktası + 7.3 tohum değişimiyle önceki sürümün `noxc-nox` ikilisine geçer.
- Runtime üretimi Zig'de kalır (7.7 ayrı onay).

## 3. Test zamanı

- `zig build test`: Zig birim testleri + golden/fixture/IR anlık görüntü koşucuları (`tests/golden/*.zig`) → 7.4'te Nox/betik koşucularına.
- `cg-diff`/`ck-diff`/`frontend_diff` farksal araçları Zig derleyicisini referans alır; Aşama 6 sonrası referans `noxc-nox` olur.
- `scripts/` altında Zig çağıran 35 betik (çoğu `zig build …` ön koşulu: `test-fast.sh`, `precheck.sh`, `cg_regress.sh`, `cli_diff.py`, `selfhost_fixpoint.sh` …).

## 4. CI

`ci.yml` (45 Zig satırı), `stress.yml` (19), `mobile.yml` (14), `release.yml` (12), `fast-ci.yml` (7), `external-fixtures.yml` (3), `nightly.yml` (3),
`mobile-nightly.yml` (2). Hepsi Zig'i `ziglang.org/download/0.16.0` üzerinden doğrudan kurar. 7.5: derleyici/stdlib işleri sabitlenmiş runtime yapıtlarını
(`noxrt-manifest.txt` ile doğrulanan) indirir; yalnız `runtime/` değişince ayrı "runtime build" işi Zig kurar.

## 5. Dağıtım

Yayın paketi (`release.yml`): `bin/noxc`, `bin/noxlsp` (Zig derlemesi), `bin/qbe`, `lib/noxrt*.o`, `lib/noxclibs.a`, `lib/compiler-rt-wasm32*.a`,
`lib/nox/` (stdlib), `include/`. v2.2.211: `lib/noxrt-manifest.txt` (SHA256 + ABI özeti). Paket kullanıcıdan Zig istemez; yalnız §1'deki `zig cc` yolları ister.

## 6. "Zig'siz" kabul ölçütü

1. **Kullanıcı:** Zig kurulu olmayan, yalnız `clang` (Windows'ta LLVM-MinGW) olan makinede yayın paketiyle `noxc build/run/test` yerel hedefte, `--target`
   masaüstü çapraz hedeflerde (sysroot gerektirenler için belgelenmiş sysroot ile), `wasm32-wasi`/`wasm32-freestanding` ve `--profile freestanding`
   hedeflerinde çalışır; hiçbir kod yolu `zig` çalıştırmaz (`PATH`ten `zig` kaldırılmış CI işiyle doğrulanır).
2. **Runtime sözleşmesi:** her bağlama, runtime nesnesinin `NOXRT-ABI` damgası derleyicininkiyle aynı olmadıkça reddedilir (7.1, tamam).
3. **CI:** yalnız derleyici/stdlib değiştiren bir PR'da hiçbir işte Zig kurulmaz (7.5).
4. **Tohum:** derleyici bootstrap'ı önceki sürümün `noxc-nox` ikilisiyle yapılır; Zig tohumu yalnız arşiv yedeği (7.3, Aşama 6 sonrası).
5. **Kapsam dışı:** runtime'ın kendisinin üretimi (Zig'de kalır, 7.7 ayrı onay), LSP/bindgen (7.6 kararı).
