#!/bin/sh
# Aşama 4.9a (v2.2.177) kendi kendini derleme sabit noktası: `noxc-nightly build --codegen nox --selfhost-obj` ile Nox kod üretecinin
# ürettiği `selfhost.o`, `zig build nightly`nin (Zig kod üreteciyle) ürettiği `zig-out/nightly/selfhost.o` ile bayt-birebir aynı olmalı
# (stage-2 == stage-1). Önkoşul: `zig build nightly`. Kullanım: sh scripts/selfhost_fixpoint.sh [çıktı_dizini]
cd "$(dirname "$0")/.." || exit 1
D=${1:-${TMPDIR:-/tmp}/nox_fixpoint}
rm -rf "$D" && mkdir -p "$D" || exit 1
if ! ./zig-out/bin/noxc-nightly build --codegen nox --selfhost-obj -o "$D/selfhost.o" selfhost/selfhost.nox 2>"$D/err"; then
  cat "$D/err"; echo "fixpoint: derleme başarısız rc=1"; exit 1
fi
if grep -q "falling back to the Zig code generator" "$D/err"; then
  cat "$D/err"; echo "fixpoint: Nox kod üreteci Zig'e düştü rc=1"; exit 1
fi
if cmp -s "$D/selfhost.o" zig-out/nightly/selfhost.o; then
  echo "fixpoint: selfhost.o stage-2 == stage-1 ($(wc -c < "$D/selfhost.o" | tr -d ' ') bayt) rc=0"
else
  echo "fixpoint: selfhost.o FARKLI rc=1"; exit 1
fi
