#!/bin/sh
# Aşama 7.4: Nox test koşucusu (`tests/runner/runner.nox`) — `tests/suites/*.suite` paketlerini verilen `noxc` ile koşar.
# Kullanım: sh scripts/nox_test.sh [koşucu argümanları...]   (ör. --suite typecheck -j 8 --fast)
#   NOXC: sınanan derleyici (varsayılan zig-out/bin/noxc-nox; yayın kapısında bootstrap stage3). NOX_RESOURCE_DIR yoksa zig-out.
# Windows (kabuksuz): noxc build -o nox-test.exe tests/runner/runner.nox && nox-test.exe --noxc <noxc.exe>
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
NOXC=${NOXC:-$ROOT/zig-out/bin/noxc-nox}
case "$NOXC" in /*) ;; *) NOXC="$ROOT/$NOXC" ;; esac
export NOX_RESOURCE_DIR="${NOX_RESOURCE_DIR:-$ROOT/zig-out}"
mkdir -p "$ROOT/zig-out/bin"
"$NOXC" build -o "$ROOT/zig-out/bin/nox-test" tests/runner/runner.nox >/dev/null
exec "$ROOT/zig-out/bin/nox-test" --noxc "$NOXC" "$@"
