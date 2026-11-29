#!/bin/sh
# Aşama 3.14 (v2.2.110): `noxc-nightly build --checker zig` ile `--checker nox` çıktısını (stderr + çıkış kodu) `--deny-capability` matrisinde karşılaştırır.
# Kullanım: sh scripts/ck_deny_diff.sh [noxc-nightly yolu]   (önkoşul: `zig build nightly`). Çıkış 0 = tüm hücreler özdeş.
# v2.2.112: deny değerleri `xargs -P` ile paralel koşar (JOBS=N; varsayılan çekirdek sayısı); hücre kümesi aynı.
# Elle mutasyon sınaması (v2.2.110): deny biti kaydırma, metot/`super()` kapısını silme, hosted `arch_x86_64` izni, ileti değişikliği → yakalandı.
# Eşdeğer mutant (belgeli): `nox.web`/`nox.transfer` tablo sırasını ters çevirmek gözlemlenemez — bu modüller bağımlılıklarını (`nox.log`/`nox.http`/`nox.fs`)
# içe aktarır ve onlar kullanıcının `import`undan ÖNCE denetlenir; iki yetenek de reddedilince ilk hata her zaman bağımlılıktan gelir.
set -u
cd "$(dirname "$0")/.." || exit 1

# İç kip: tek deny değeri (`-` = bayrak yok) için tüm fixture'lar; satır başına `CELL ok|diff` ve fark ayrıntısı.
if [ "${1:-}" = "--one" ]; then
  NOXC="$2"
  deny="$3"
  OUT="${TMPDIR:-/tmp}/ck_deny_out.$$"
  trap 'rm -f "$OUT"' EXIT
  for f in tests/fixtures/ck_deny/*.nox; do
    if [ "$deny" != "-" ]; then
      z=$("$NOXC" --checker zig --deny-capability "$deny" build "$f" -o "$OUT" 2>&1; echo "rc=$?")
      x=$("$NOXC" --checker nox --deny-capability "$deny" build "$f" -o "$OUT" 2>&1; echo "rc=$?")
    else
      z=$("$NOXC" --checker zig build "$f" -o "$OUT" 2>&1; echo "rc=$?")
      x=$("$NOXC" --checker nox build "$f" -o "$OUT" 2>&1; echo "rc=$?")
    fi
    if [ "$z" = "$x" ]; then
      echo "CELL ok"
    else
      echo "CELL diff"
      printf 'DIFF deny=[%s] %s\n  zig: %s\n  nox: %s\n' "$deny" "$f" "$z" "$x"
    fi
  done
  exit 0
fi

NOXC="${1:-./zig-out/bin/noxc-nightly}"
JOBS=${JOBS:-$(sysctl -n hw.ncpu 2>/dev/null || nproc 2>/dev/null || echo 4)}
LOG="${TMPDIR:-/tmp}/ck_deny_log.$$"
trap 'rm -f "$LOG"' EXIT
nfix=$(ls tests/fixtures/ck_deny/*.nox | wc -l | tr -d ' ')
# `-` = bayrak yok. Bilinmeyen ad, boşluklu liste, takma adlar ve sıra (net,fs / fs,net) dahil.
printf '%s\n' - fs filesystem network "net,fs" "fs,net" clock "clock,net" "net,clock" random entropy "process,network" "network,process" arch_x86_64 libc_math dynamic threads shm "fs , clock" "," bogus "fs,bogus" |
  tr '\n' '\0' | xargs -0 -n 1 -P "$JOBS" sh scripts/ck_deny_diff.sh --one "$NOXC" > "$LOG"
cells=$(grep -c '^CELL ' "$LOG")
diffs=$(grep -c '^CELL diff' "$LOG")
grep -v '^CELL ' "$LOG"
want=$((22 * nfix))
echo "ck-deny-diff: cells=$cells diff=$diffs"
[ "$diffs" -eq 0 ] && [ "$cells" -eq "$want" ]
