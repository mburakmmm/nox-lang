#!/bin/sh
# Aşama 6.3 — Nox ile derlenmiş `noxc`nin (bootstrap stage3) test korpusunu geçmesi.
#
# Kullanım: sh scripts/selfhost_corpus.sh [--noxc <yol>] [--skip-test]
#   Varsayılan ikili zig-out/bootstrap/llvm/stage3/bin/noxc (yoksa `scripts/bootstrap.sh --backend llvm` çalıştırılır).
#   1) `zig build test` — ikili üzerinden çalışan gruplar bu `noxc` ile: `tests/cli` (`NOXC_BIN`), kernel/dogfood/target_flag/wasm/frontend
#      (`-Dnoxc-bin`). Süreç içi Zig derleyici testleri aynen koşar (Zig tohumunun kendi doğruluğu).
#   2) `cg_e2e` iki backend (LLVM, QBE): codegen_cases + ownership_cases fikstürleri Zig `noxc` ile aynı çıkış kodu + stdout.
set -eu

ROOT=$(cd "$(dirname "$0")/.." && pwd)
NOXC="$ROOT/zig-out/bootstrap/llvm/stage3/bin/noxc"
SKIP_TEST=0
while [ $# -gt 0 ]; do
  case "$1" in
    --noxc) NOXC=$2; shift 2 ;;
    --skip-test) SKIP_TEST=1; shift ;;
    *) echo "selfhost_corpus: bilinmeyen argüman: $1" >&2; exit 2 ;;
  esac
done
cd "$ROOT"
if [ ! -x "$NOXC" ]; then
  sh scripts/bootstrap.sh --backend llvm
fi
echo "selfhost_corpus: noxc = $NOXC"

fail=0
if [ "$SKIP_TEST" = 0 ]; then
  if NOXC_BIN="$NOXC" zig build test -Dtrace-frames=0 "-Dnoxc-bin=$NOXC" --summary none; then
    echo "zig build test: PASS"
  else
    echo "zig build test: FAIL" >&2; fail=1
  fi
fi
for be in llvm qbe; do
  if CG_E2E_DRIVER=nox CG_E2E_NOXC="$NOXC" CG_E2E_BACKEND=$be python3 scripts/cg_e2e.py; then :; else fail=1; fi
done
if [ $fail = 0 ]; then echo "VERDICT: PASS"; else echo "VERDICT: FAIL"; fi
exit $fail
