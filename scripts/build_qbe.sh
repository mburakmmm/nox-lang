#!/usr/bin/env bash
# Sabitlenmiş QBE 1.3'ü kaynaktan, Nox'un upstream düzeltmeleriyle (`scripts/patch_qbe.py`: amd64_win yığın parametresi, phicopyref sınıf
# denetimi) derler ve yamaları sınar. Kullanım: scripts/build_qbe.sh <hedef-dosya> [çalışma-dizini]
#
# Neden yamalı: yamaların gerekçesi `scripts/patch_qbe.py`de. QBE'yi derleyen her yer (bu betik, CI/Release Windows adımları, Dockerfile'lar) aynı yama
# tablosunu kullanır; yama satırı bulunmazsa (upstream değişmişse) betik SESSİZCE geçmez, hata verir. Kaynak arşivin sağlama toplamı sabittir.
#
# Not: `make` konağın varsayılan hedefini seçer (macOS arm64: arm64_apple, Linux x86-64: amd64_sysv); `noxc` `-t`yi her zaman açıkça geçtiğinden bu önemli değildir.
set -euo pipefail

dest="${1:?kullanım: build_qbe.sh <hedef-dosya> [çalışma-dizini]}"
work="${2:-$(mktemp -d)}"
version="1.3"
url="https://c9x.me/compile/release/qbe-${version}.tar.xz"
sha256="d587905d620dc5e1d2bfa7c2cc642b9b837aa89a3188c6e37b53d756cf66e320"

mkdir -p "$work"
archive="$work/qbe-${version}.tar.xz"
# Önce depodaki kopya (c9x.me kesintilerinde CI düşmesin); yoksa ağdan. Her iki durumda da aşağıdaki sağlama toplamı doğrulanır.
repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
local_copy="$repo/third_party/qbe/qbe-${version}.tar.xz"
if [ -f "$local_copy" ]; then cp "$local_copy" "$archive"; else curl -fsSL -o "$archive" "$url"; fi
if command -v sha256sum >/dev/null 2>&1; then actual="$(sha256sum "$archive" | awk '{print $1}')"; else actual="$(shasum -a 256 "$archive" | awk '{print $1}')"; fi
if [ "$actual" != "$sha256" ]; then
  echo "build_qbe: sağlama toplamı uyuşmuyor (beklenen $sha256, gelen $actual)" >&2
  exit 1
fi
tar xf "$archive" -C "$work"
src="$work/qbe-${version}"

python3 "$repo/scripts/patch_qbe.py" "$src"

jobs="$( (nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 2) | head -1)"
# v2.8.2 (Faz E3.4, Ember NX-010): Linux x86-64'te taban ISA (`-march=x86-64`) ile derlenir. Dağıtımın varsayılan derleyici bayrakları ikiliye daha yüksek bir
# x86 ISA düzeyi işareti koyabiliyor ve yayın arşivindeki `bin/qbe` eski/emüle amd64 CPU'larda "CPU ISA level is lower than required" ile açılmıyordu.
# Upstream Makefile'ın uyarı bayrakları korunur, `-g` yerine `-O2`.
qbe_cflags="-std=c99 -O2 -Wall -Wextra -Wpedantic"
if [ "$(uname -s)" = "Linux" ] && [ "$(uname -m)" = "x86_64" ]; then
  qbe_cflags="$qbe_cflags -march=x86-64 -mtune=generic"
fi
make -C "$src" -j"$jobs" CFLAGS="$qbe_cflags" >/dev/null
mkdir -p "$(dirname "$dest")"
cp "$src/qbe" "$dest"
chmod 755 "$dest"
python3 "$repo/scripts/patch_qbe.py" --selftest "$dest"
echo "build_qbe: yamalı QBE $version -> $dest"
