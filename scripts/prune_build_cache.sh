#!/bin/sh
# selfhost/.nox-build/cache budaması (build-noxc.sh sonunda otomatik). Önbellek içerik adreslidir (`.nox-build/cache/<anahtar>/`; anahtar =
# kaynak + bayraklar + derleyici + hedef): her derleyici/çalışma zamanı değişikliği YENİ girdiler üretir, eskiler bir daha okunmaz ama
# silinmezdi (girdi başına 130-380 MB). Eksik girdi bir sonraki derlemede yeniden üretilir, yani silmek güvenlidir.
# Politika: en yeni (değişiklik zamanına göre) NOX_CACHE_KEEP (varsayılan 8) girdi HER ZAMAN kalır; geri kalanlardan
# NOX_CACHE_MAX_AGE_DAYS (varsayılan 2) günden eski olanlar silinir. NOX_CACHE_PRUNE=0 budamayı kapatır.
set -eu
cd "$(dirname "$0")/.."
[ "${NOX_CACHE_PRUNE:-1}" = 0 ] && exit 0
C=selfhost/.nox-build/cache
[ -d "$C" ] || exit 0
KEEP=${NOX_CACHE_KEEP:-8}
AGE=${NOX_CACHE_MAX_AGE_DAYS:-2}
n=0
freed=0
# shellcheck disable=SC2012 # girdi adları onaltılık anahtarlardır (boşluk yok)
for e in $(ls -t "$C"); do
  n=$((n + 1))
  [ "$n" -le "$KEEP" ] && continue
  p="$C/$e"
  [ -d "$p" ] || continue
  if [ -n "$(find "$p" -maxdepth 0 -mtime +"$AGE" 2>/dev/null)" ]; then
    kb=$(du -sk "$p" | cut -f1)
    rm -rf "$p"
    freed=$((freed + kb))
  fi
done
if [ "$freed" -gt 0 ]; then
  echo "prune_build_cache: removed old cache entries ($((freed / 1024)) MiB freed; kept newest $KEEP)"
fi
