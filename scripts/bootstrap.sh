#!/bin/sh
# Aşama 6.1 — selfhost sabit noktası: stage0 (Zig noxc) → stage1 → stage2 → stage3; stage2 ≡ stage3 bayt-bayt (ikili + .ll).
#
# Kullanım: sh scripts/bootstrap.sh [--backend llvm|qbe] [--budget X] [--keep]
#   Önce `zig build` (zig-out/bin/noxc + zig-out/lib). Çıktılar zig-out/bootstrap/<backend>/stage{1,2,3}/bin/noxc.
#   --budget X: stage1'in driver.nox derleme süresi / stage0'ınki > X ise başarısız (plan 6.2, varsayılan 2).
#
# Her aşama AYNI çıktı yoluna (w/bin/noxc) derlenir, sonra kendi dizinine kopyalanır: Mach-O bağlayıcısı nesne yolunu (debug map) ve
# ad-hoc imza kimliğini (dosya adı) ikiliye gömer; farklı yol/ad sabit noktayı yapay olarak bozardı. Kaynak: selfhost/driver.nox.
set -eu

ROOT=$(cd "$(dirname "$0")/.." && pwd)
BACKEND=llvm
BUDGET=2
KEEP=0
while [ $# -gt 0 ]; do
  case "$1" in
    --backend) BACKEND=$2; shift 2 ;;
    --budget) BUDGET=$2; shift 2 ;;
    --keep) KEEP=1; shift ;;
    *) echo "bootstrap: bilinmeyen argüman: $1" >&2; exit 2 ;;
  esac
done

STAGE0="$ROOT/zig-out/bin/noxc"
LIB="$ROOT/zig-out/lib"
[ -x "$STAGE0" ] || { echo "bootstrap: $STAGE0 yok; önce: zig build" >&2; exit 2; }
[ -d "$LIB" ] || { echo "bootstrap: $LIB yok; önce: zig build" >&2; exit 2; }

OUT="$ROOT/zig-out/bootstrap/$BACKEND"
rm -rf "$OUT"
mkdir -p "$OUT/w/bin"
ln -s "$LIB" "$OUT/w/lib"
W="$OUT/w/bin/noxc"

now() { perl -MTime::HiRes=time -e 'printf "%.3f\n", time'; }

# build <derleyici> <aşama>: derleyici driver.nox'u w/bin/noxc'ye derler, sonuç <aşama>/bin/noxc'ye kopyalanır; süreyi yazdırır.
build() {
  cc=$1; st=$2
  t0=$(now)
  if ! (cd "$ROOT" && "$cc" build --backend "$BACKEND" -o "$W" selfhost/driver.nox >"$OUT/$st.log" 2>&1); then
    echo "bootstrap: $st derlemesi başarısız ($cc):" >&2
    cat "$OUT/$st.log" >&2
    exit 1
  fi
  t1=$(now)
  mkdir -p "$OUT/$st/bin"
  ln -s "$LIB" "$OUT/$st/lib"
  cp "$W" "$OUT/$st/bin/noxc"
  [ -f "$OUT/w/bin/noxc.ll" ] && cp "$OUT/w/bin/noxc.ll" "$OUT/$st/bin/noxc.ll"
  [ -f "$OUT/w/bin/noxc.ssa" ] && cp "$OUT/w/bin/noxc.ssa" "$OUT/$st/bin/noxc.ssa"
  perl -e "printf \"%.3f\n\", $t1 - $t0"
}

T1=$(build "$STAGE0" stage1)
echo "stage1 (stage0=Zig noxc ile): ${T1} sn"
T2=$(build "$OUT/stage1/bin/noxc" stage2)
echo "stage2 (stage1 ile): ${T2} sn"
T3=$(build "$OUT/stage2/bin/noxc" stage3)
echo "stage3 (stage2 ile): ${T3} sn"

fail=0
for ext in "" .ll .ssa; do
  a="$OUT/stage2/bin/noxc$ext"; b="$OUT/stage3/bin/noxc$ext"
  [ -f "$a" ] || continue
  if cmp -s "$a" "$b"; then echo "sabit nokta: noxc$ext stage2 ≡ stage3"; else echo "SABİT NOKTA BOZUK: noxc$ext stage2 ≠ stage3" >&2; fail=1; fi
done
sz=$(wc -c <"$OUT/stage3/bin/noxc" | tr -d ' ')
echo "ikili boyutu: $sz bayt"
ratio=$(perl -e "printf \"%.2f\n\", $T2 / $T1")
echo "derleme süresi oranı (Nox noxc / Zig noxc, driver.nox): ${ratio}× (bütçe ≤ ${BUDGET}×)"
if perl -e "exit(($T2 / $T1) > $BUDGET ? 0 : 1)"; then echo "BÜTÇE AŞILDI" >&2; fail=1; fi
[ "$KEEP" = 1 ] || rm -rf "$OUT/w"
if [ $fail = 0 ]; then echo "VERDICT: PASS ($BACKEND)"; else echo "VERDICT: FAIL ($BACKEND)"; fi
exit $fail
