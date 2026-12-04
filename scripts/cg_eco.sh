#!/bin/sh
# Aşama 4 ekosistem kapısı (v2.2.182): `nox-packages` deposundaki tüm `.nox` dosyalarında Nox kod üreteci = Zig kod üreteci (tam modül, iki backend).
# Kullanım: sh scripts/cg_eco.sh [nox-packages dizini]   (varsayılan: ../nox-packages; önkoşul: `zig build nightly`). Zig'in reddettiği dosyalar
# (kasıtlı sınır örnekleri) `zig_err` sayılır; kapı `diff=0 unsupported=0 nox_err=0`.
cd "$(dirname "$0")/.." || exit 1
ECO=${1:-../nox-packages}
[ -d "$ECO" ] || { echo "cg_eco: '$ECO' yok (atlandı) rc=0"; exit 0; }
L=$(mktemp)
find "$ECO" -name '*.nox' -not -path '*/.git/*' -not -path '*/node_modules/*' -not -path '*/zig-out/*' | sort > "$L"
rc=0
for bk in qbe llvm; do
  out=$(xargs ./zig-out/bin/noxc-nightly cg-diff ir --summary --backend "$bk" < "$L" 2>/dev/null | grep '^cg-diff:' | tail -n 1)
  echo "eco $bk: $out"
  case "$out" in
    *" diff=0 unsupported=0 nox_err=0 "*) ;;
    *) rc=1 ;;
  esac
done
rm -f "$L"
echo "cg_eco: rc=$rc"
exit $rc
