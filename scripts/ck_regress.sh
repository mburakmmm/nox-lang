#!/bin/sh
# noxc-nightly tip denetleyicisi farksal regresyonu: her `ck_gen.py` kipi + depo dosyaları + deny matrisi + hedef matrisi, Zig ile karşılaştırılır.
# Kullanım: sh scripts/ck_regress.sh [--quick] [çıktı_dizini] [program_sayısı]   (önkoşul: `zig build nightly`)
#   --quick: kip başına 200 program (geliştirme döngüsü); varsayılan 1500 (yayın öncesi). JOBS=N paralellik (varsayılan: çekirdek sayısı).
# v2.2.112: işler bağımsızdır ve `xargs -P` ile paralel koşar; sonuçlar sabit sırayla toplanır (kapsam aynı, yalnız duvar saati kısalır).
# Çıkış kodu: herhangi bir farkta 1. Çıktı dizini geçici olmalıdır (macOS yeniden başlatması /tmp'yi siler).
cd "$(dirname "$0")/.." || exit 1
BIN=./zig-out/bin/noxc-nightly

# İç kip: tek işi koşturur ($JOBDIR/<no>.label + <no>.cmd) → $RES/<no>.txt (1. satır etiket, 2. satır çıkış kodu, kalanı çıktı).
if [ "${1:-}" = "--job" ]; then
  no="$2"
  label=$(cat "$JOBDIR/$no.label")
  out=$(sh "$JOBDIR/$no.cmd" 2>&1)
  st=$?
  printf '%s\n%s\n%s\n' "$label" "$st" "$out" > "$RES/$no.txt"
  exit 0
fi

N=1500
if [ "${1:-}" = "--quick" ]; then N=200; shift; fi
OUT=${1:-${TMPDIR:-/tmp}/ck_regress}
N=${2:-$N}
JOBS=${JOBS:-$(sysctl -n hw.ncpu 2>/dev/null || nproc 2>/dev/null || echo 4)}
RES="$OUT/res"
JOBDIR="$OUT/jobs"
rm -rf "$RES" "$JOBDIR"
mkdir -p "$RES" "$JOBDIR" || exit 1
export RES JOBDIR
rc=0
t0=$(date +%s)

check_out() {
  label="$1"
  st="$2"
  out="$3"
  first=$(printf '%s\n' "$out" | head -n 1)
  echo "$label: $first"
  if [ "$st" -ne 0 ]; then
    rc=1
    printf '%s\n' "$out" | sed -n '2,6p'
    return
  fi
  bad=$(printf '%s\n' "$out" | grep -v '^ck-diff: OK' | grep -vE '^ck-diff: ir backend=[a-z]+ total=[0-9]+ matched=[0-9]+ diff_ir=0 nox_err=0 ' || true)
  # v2.2.113: Nox denetleyicisi hiçbir yapıda Zig'e düşmez; `unsupported>0` artık regresyondur.
  if printf '%s\n' "$out" | grep -qE 'unsupported=[1-9]'; then
    rc=1
    echo "  unsupported>0 (Nox denetleyicisi bir yapıda Zig'e düştü)"
  fi
  if [ -z "$first" ] || [ -n "$bad" ]; then
    rc=1
    printf '%s\n' "$bad" | head -n 5
  fi
}

# İş: $JOBDIR/<no>.label (etiket) + <no>.cmd (kabuk komutu). `LONG` işler kuyruğun başına alınır.
jobno=0
LONG=""
add_job() {
  jobno=$((jobno + 1))
  no=$(printf '%03d' "$jobno")
  printf '%s\n' "$1" > "$JOBDIR/$no.label"
  printf '%s\n' "$2" > "$JOBDIR/$no.cmd"
  case "$1" in deny|repo) LONG="$LONG $no" ;; esac
}

seed=200
for mode in "" --async --methods --builtins --recv --try --construct --ptr --extern --spawn --import --inherit --closure --tuple --generic-cls --generic-fn --prelude-proto --sig --bytes-spawn-dec --consts-ffi-intr --enum-bin-alias --cls-mi-ops --nonlocal --gen-async; do
  seed=$((seed + 1))
  name=$(printf '%s' "$mode" | tr -d '-')
  [ -z "$name" ] && name=base
  dir="$OUT/$name"
  add_job "$name" "rm -rf '$dir' && python3 scripts/ck_gen.py --out '$dir' --count $N --seed $seed $mode >/dev/null && $BIN ck-diff check '$dir'/*.nox"
done
add_job "repo" "git ls-files '*.nox' | grep -v '^selfhost/' | xargs $BIN ck-diff check"
# v2.2.110: `--checker zig|nox` `--deny-capability` matrisi (gerçek `build` yolu; değer başına bir iş).
add_job "deny" "sh scripts/ck_deny_diff.sh $BIN"
# v2.2.113: `__all__` / dışa aktarım kuralları (yerel modüller `nox.json` ile; `lib*.nox` giriş değil, içe aktarılan modüldür).
add_job "exports checkm" "$BIN ck-diff checkm tests/fixtures/ck_exports/[oe]*.nox"
# v2.2.113: Aşama 3 kapanışı (Zig'e düşen son yapılar + statik metot/HashMap sırası) — tanı ve IR (iki backend).
add_job "close checkm" "$BIN ck-diff checkm tests/fixtures/ck_close/*.nox"
add_job "close ir qbe" "$BIN ck-diff ir --summary tests/fixtures/ck_close/*.nox 2>/dev/null"
add_job "close ir llvm" "$BIN ck-diff ir --backend llvm --summary tests/fixtures/ck_close/*.nox 2>/dev/null"
# v2.2.114: yerel modüllü programlarda köprü IR paritesi (önceden IR karşılaştırması yalnız tek dosyalı korpustaydı; `m.Box[int](...)` açığı burada görüldü).
add_job "multimod checkm" "$BIN ck-diff checkm tests/fixtures/ck_multimod/[me]_*.nox"
add_job "multimod ir qbe" "$BIN ck-diff ir --summary tests/fixtures/ck_multimod/[me]_*.nox tests/fixtures/ck_exports/[oe]*.nox 2>/dev/null"
add_job "multimod ir llvm" "$BIN ck-diff ir --backend llvm --summary tests/fixtures/ck_multimod/[me]_*.nox tests/fixtures/ck_exports/[oe]*.nox 2>/dev/null"
# v2.2.111: hedef yapılandırması matrisi (freestanding/mobil/wasm/backend). `check` korpusu hızlıdır;
# modül yükleyen `checkm` yalnız tests/fixtures/ck_target'ta (tam korpus checkm ~15 dk/yapılandırma: elle).
TGT_FILES=$(ls tests/golden/typecheck_cases/*.nox tests/golden/codegen_cases/*.nox tests/fixtures/ck_deny/*.nox tests/fixtures/ck_target/*.nox | tr '\n' ' ')
for cfg in "--profile freestanding" "--backend llvm --profile freestanding" "--mobile ios" "--mobile android" "--wasm" "--wasm-freestanding" "--backend llvm" "--backend llvm --mobile ios --deny net"; do
  add_job "target[$cfg] check" "$BIN ck-diff check $cfg $TGT_FILES"
  add_job "target[$cfg] checkm" "$BIN ck-diff checkm $cfg tests/fixtures/ck_target/*.nox"
done

# Uzun işler önce başlasın diye `deny` ve `repo` listenin başına alınır (sonuç sırası numarayla korunur).
{ for no in $LONG; do echo "$no"; done; ls "$JOBDIR" | sed -n 's/\.cmd$//p' | grep -vxF -e x $(for no in $LONG; do printf -- '-e %s ' "$no"; done); } |
  xargs -n 1 -P "$JOBS" sh scripts/ck_regress.sh --job

for f in "$RES"/*.txt; do
  label=$(sed -n 1p "$f")
  st=$(sed -n 2p "$f")
  out=$(sed '1,2d' "$f")
  if [ "$label" = "deny" ]; then
    if [ "$st" -eq 0 ]; then
      echo "deny: $(printf '%s\n' "$out" | tail -n 1)"
    else
      echo "deny: FARK"
      printf '%s\n' "$out" | head -n 12
      rc=1
    fi
  else
    check_out "$label" "$st" "$out"
  fi
done
got=$(ls "$RES" | wc -l | tr -d ' ')
if [ "$got" -ne "$jobno" ]; then
  echo "ck_regress: $jobno işten yalnız $got sonuç üretti"
  rc=1
fi
echo "ck_regress: N=$N jobs=$JOBS süre=$(( $(date +%s) - t0 )) sn rc=$rc"
exit $rc
