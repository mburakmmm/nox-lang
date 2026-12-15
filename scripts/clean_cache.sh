#!/bin/sh
# Depo içi derleme önbelleklerini siler (kullanıcı isteği, 2026-12-15: her iş turu sonunda; klasör 33 GB'a çıkmıştı).
# Silinenler yeniden üretilir: selfhost/.nox-build/cache (derleyici derlemesinin nesne önbelleği) ve .zig-cache (çalışma zamanı
# zig build önbelleği; sonraki zig build daha uzun sürer). zig-out (kurulu derleyici/çalışma zamanı/tohum) ve graphify-out KORUNUR.
# Bir derleme ya da test sürerken (önbelleği kullanırken) çalışmaz: --force olmadan çıkış 3.
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
if [ "${1:-}" != "--force" ] && pgrep -f "test-fast.sh|nox_test.sh|build-noxc.sh|precheck.sh|zig build" >/dev/null 2>&1; then
    echo "clean_cache: bir derleme/test sürüyor, atlandı (zorlamak için --force)"
    exit 3
fi
before=$(du -sk "$ROOT" 2>/dev/null | cut -f1)
for d in "$ROOT/selfhost/.nox-build/cache" "$ROOT/.zig-cache"; do
    [ -d "$d" ] && rm -rf "$d"
done
after=$(du -sk "$ROOT" 2>/dev/null | cut -f1)
echo "clean_cache: $((before / 1024)) MB -> $((after / 1024)) MB"
