# tests/loader — Nox modül yükleyici parite fikstürleri (selfhost Aşama 5.1a)

`scripts/loader_diff.py` her `.nox` dosyasını `noxc ast --full --resolved` (Zig) ve `zig-out/nightly/loader_dump` (Nox) ile birleştirip karşılaştırır.
`home/` bir `NOX_HOME`dur: `app/nox.lock`taki kilitli SHA'lar burada önbellekte durduğu için getirme (git) gerekmez.
- `app/`: proje içi modüller (`helpers`, `utils.strings`, `src/` düzeni), projenin kendi adıyla içe aktarma, `__all__`, `from M import VAR` takma değişkenleri, gölgeleme.
- `home/.../dep`: bağımlılık; paket-göreli çıplak içe aktarma (`import errors` → `__nox_pkg_dep__errors`), bağımlılık içi `from` yeniden adlandırması, noktalı taban/tip.
- `home/.../foo`: takma adı (`foo`) ile `nox.json` adı (`foolib`) farklı bağımlılık (kanonik ad).
- `missing/`: bilinmeyen içe aktarma (`UnknownImportAlias`).
