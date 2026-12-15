#!/bin/sh
# Nox derleyicisini kurar (v2.7.0, 3.0 yol haritası faz C): çalışma zamanı + stdlib `zig build` ile zig-out'a, sonra
# tohum noxc (NOX_SEED_NOXC=<yol> ya da scripts/seed.lock) -> stage1 -> stage1 `selfhost/build.nox`u çalıştırır ->
# zig-out/bin/noxc-nox (= noxc) + noxlsp-nox (= noxlsp). Derleyicinin tek derleme tanımı selfhost/build.nox'tur; build.zig yalnız çalışma zamanıdır.
# Kullanım: sh scripts/build-noxc.sh [--optimize ReleaseFast|Debug] [--no-runtime] [-D<zig seçeneği>...]
#   derleme sonunda selfhost/.nox-build/cache budanır (scripts/prune_build_cache.sh)
#   varsayılan ReleaseFast; --no-runtime: zig build atlanır (çalışma zamanı zig-out'ta kurulu); -D...: çalışma zamanı zig build'ine (ör. -Dcpu=baseline)
set -eu
cd "$(dirname "$0")/.."
OPT=ReleaseFast
RT=1
ZARGS=""
while [ $# -gt 0 ]; do
  case "$1" in
    --optimize) OPT="$2"; shift 2 ;;
    --optimize=*) OPT="${1#--optimize=}"; shift ;;
    --no-runtime) RT=0; shift ;;
    -D*) ZARGS="$ZARGS $1"; shift ;;
    *) echo "build-noxc.sh: bilinmeyen argüman: $1 (--optimize ReleaseFast|Debug, --no-runtime, -D<zig seçeneği>)" >&2; exit 2 ;;
  esac
done
case "$OPT" in ReleaseFast|Debug) ;; *) echo "build-noxc.sh: --optimize ReleaseFast ya da Debug olmalı: $OPT" >&2; exit 2 ;; esac
PY=python3
command -v "$PY" >/dev/null 2>&1 || PY=python
if [ "$RT" = 1 ]; then
  # shellcheck disable=SC2086 # -D seçenekleri (ör. -Dcpu=baseline) ayrı argümanlar olarak geçer
  zig build -Doptimize="$OPT" $ZARGS
fi
"$PY" scripts/runtime_artifacts.py compiler --optimize "$OPT"
# eski, artık okunmayan derleme önbelleği girdilerini buda (NOX_CACHE_PRUNE=0 kapatır; tam temizlik: sh scripts/clean.sh)
sh scripts/prune_build_cache.sh || echo "build-noxc.sh: önbellek budaması başarısız (derleme etkilenmedi)" >&2
