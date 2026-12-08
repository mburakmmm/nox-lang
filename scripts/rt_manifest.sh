#!/bin/sh
# Aşama 7.1 (v2.2.211): runtime yapıt sözleşmesi manifesti. Verilen `lib/` dizinindeki önceden derlenmiş runtime yapıtlarının
# (noxrt*.o, noxrt*.lib, swap_asm*.o, noxclibs*.a, compiler-rt-wasm32*.a) SHA256 özetlerini ve `noxrt*.o` içindeki `NOXRT-ABI:` damgasını
# `<lib>/noxrt-manifest.txt`e yazar. Biçim (satır başına): `<sha256>  <ad>  abi=<özet|->`. İmza yok (kullanıcı kararı 2026-12-08:
# şimdilik SHA256 manifesti). Kullanım: sh scripts/rt_manifest.sh <lib_dizini>   (--check: manifesti yeniden hesaplayıp karşılaştırır)
set -eu
check=0
if [ "${1:-}" = "--check" ]; then check=1; shift; fi
lib=${1:?kullanım: rt_manifest.sh [--check] <lib_dizini>}
cd "$lib"
if command -v sha256sum >/dev/null 2>&1; then sum() { sha256sum "$1" | cut -d' ' -f1; }; else sum() { shasum -a 256 "$1" | cut -d' ' -f1; }; fi
tmp=$(mktemp)
for f in noxrt*.o noxrt*.lib swap_asm*.o noxclibs*.a compiler-rt-wasm32*.a; do
  [ -f "$f" ] || continue
  abi=-
  case "$f" in
    noxrt*-sqlite3.o) ;;
    noxrt*.o) abi=$(LC_ALL=C grep -a -o 'NOXRT-ABI:[0-9a-f]\{16\}' "$f" | head -n 1 | cut -d: -f2); [ -n "$abi" ] || abi=- ;;
  esac
  printf '%s  %s  abi=%s\n' "$(sum "$f")" "$f" "$abi" >>"$tmp"
done
if [ "$check" = 1 ]; then
  if cmp -s "$tmp" noxrt-manifest.txt; then echo "rt_manifest: OK"; rm -f "$tmp"; exit 0; fi
  diff noxrt-manifest.txt "$tmp" || true; rm -f "$tmp"; echo "rt_manifest: UYUŞMAZLIK"; exit 1
fi
mv "$tmp" noxrt-manifest.txt
echo "rt_manifest: $(wc -l < noxrt-manifest.txt | tr -d ' ') yapıt -> $lib/noxrt-manifest.txt"
