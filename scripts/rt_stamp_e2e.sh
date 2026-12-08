#!/bin/sh
# Aşama 7.1 (v2.2.211) uçtan uca: kurulu düzenin kopyasında (`<kök>/bin` + `<kök>/lib`) runtime `NOXRT-ABI` damgası doğruysa program bağlanır,
# özet bozulursa ya da damga silinirse `noxc build` (LLVM + QBE) açık hatayla (rc=1) durur. `zig-out/bin/noxc` her zaman; `noxc-nox`
# `selfhost/buildcmd.nox`tan yeniyse o da denenir. Önkoşul: `zig build`. Kullanım: sh scripts/rt_stamp_e2e.sh
cd "$(dirname "$0")/.." || exit 1
R=$(pwd)
D=$(mktemp -d "${TMPDIR:-/tmp}/nox_rtstamp.XXXXXX") || exit 1
trap 'rm -rf "$D"' EXIT
mkdir -p "$D/bin" "$D/lib"
drivers="noxc"
[ -x zig-out/bin/noxc-nox ] && [ zig-out/bin/noxc-nox -nt selfhost/buildcmd.nox ] && drivers="noxc noxc-nox"
for c in $drivers; do cp "zig-out/bin/$c" "$D/bin/"; done
for f in zig-out/lib/*; do [ "$(basename "$f")" = noxrt.o ] || ln -s "$R/$f" "$D/lib/"; done
cp zig-out/lib/noxrt.o "$D/lib/noxrt.o"
printf 'print(6 * 7)\n' >"$D/t.nox"
fail=0
expect() { # $1=beklenen rc (0/1) $2=ileti alt dizesi $3=sürücü $4=backend
  out=$(cd "$D" && "./bin/$3" build --backend "$4" -o t.bin t.nox 2>&1); rc=$?
  [ "$1" = 0 ] && [ $rc = 0 ] && out=$(cd "$D" && ./t.bin) && [ "$out" = 42 ] && return 0
  if [ "$1" = 1 ] && [ $rc = 1 ]; then case "$out" in *"$2"*) return 0 ;; esac; fi
  echo "rt_stamp_e2e: $3 --backend $4 beklenen rc=$1 '$2', alınan rc=$rc: $out"; fail=1
}
for c in $drivers; do for b in llvm qbe; do expect 0 "" "$c" "$b"; done; done
LC_ALL=C perl -pi -e 's/NOXRT-ABI:[0-9a-f]{16}/NOXRT-ABI:0000000000000000/g' "$D/lib/noxrt.o"
for c in $drivers; do for b in llvm qbe; do expect 1 "does not match this noxc" "$c" "$b"; done; done
LC_ALL=C perl -pi -e 's/NOXRT-ABI:/NOXRT-XXX:/g' "$D/lib/noxrt.o"
for c in $drivers; do for b in llvm qbe; do expect 1 "has no ABI stamp" "$c" "$b"; done; done
[ $fail = 0 ] && echo "rt_stamp_e2e: OK ($drivers)"
exit $fail
