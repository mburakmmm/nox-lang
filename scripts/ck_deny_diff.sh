#!/bin/sh
# Aşama 3.14 (v2.2.110): `noxc-nightly build --checker zig` ile `--checker nox` çıktısını (stderr + çıkış kodu) `--deny-capability` matrisinde karşılaştırır.
# Kullanım: sh scripts/ck_deny_diff.sh [noxc-nightly yolu]   (önkoşul: `zig build nightly`). Çıkış 0 = tüm hücreler özdeş.
# Elle mutasyon sınaması (v2.2.110): deny biti kaydırma, metot/`super()` kapısını silme, hosted `arch_x86_64` izni, ileti değişikliği → yakalandı.
# Eşdeğer mutant (belgeli): `nox.web`/`nox.transfer` tablo sırasını ters çevirmek gözlemlenemez — bu modüller bağımlılıklarını (`nox.log`/`nox.http`/`nox.fs`)
# içe aktarır ve onlar kullanıcının `import`undan ÖNCE denetlenir; iki yetenek de reddedilince ilk hata her zaman bağımlılıktan gelir.
set -u
NOXC="${1:-./zig-out/bin/noxc-nightly}"
OUT="${TMPDIR:-/tmp}/ck_deny_out.$$"
trap 'rm -f "$OUT"' EXIT
cells=0
diffs=0
# Boş değer = bayrak yok. Bilinmeyen ad, boşluklu liste, takma adlar ve sıra (net,fs / fs,net) dahil.
for deny in "" fs filesystem network "net,fs" "fs,net" clock "clock,net" "net,clock" random entropy "process,network" "network,process" arch_x86_64 libc_math dynamic threads shm "fs , clock" "," bogus "fs,bogus"; do
  for f in tests/fixtures/ck_deny/*.nox; do
    cells=$((cells + 1))
    if [ -n "$deny" ]; then
      z=$("$NOXC" --checker zig --deny-capability "$deny" build "$f" -o "$OUT" 2>&1; echo "rc=$?")
      x=$("$NOXC" --checker nox --deny-capability "$deny" build "$f" -o "$OUT" 2>&1; echo "rc=$?")
    else
      z=$("$NOXC" --checker zig build "$f" -o "$OUT" 2>&1; echo "rc=$?")
      x=$("$NOXC" --checker nox build "$f" -o "$OUT" 2>&1; echo "rc=$?")
    fi
    if [ "$z" != "$x" ]; then
      diffs=$((diffs + 1))
      printf 'DIFF deny=[%s] %s\n  zig: %s\n  nox: %s\n' "$deny" "$f" "$z" "$x"
    fi
  done
done
echo "ck-deny-diff: cells=$cells diff=$diffs"
[ "$diffs" -eq 0 ]
