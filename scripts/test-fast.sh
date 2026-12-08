#!/bin/bash
# v2.1.86: yerel hızlı test koşusu. Tam kanıt için (CI, yayın öncesi) `zig build test` + `sh scripts/nox_test.sh` kullanın.
#  - DebugAllocator yığın izi kapalı (-Dtrace-frames=0): Debug çalışma zamanında tahsis başına yığın çözme en büyük maliyetti;
#    güvenlik denetimleri (sızıntı / çift serbest / kullanım sonrası) AYNEN açık kalır, yalnızca sızıntı raporunda yığın izi yoktur.
#  - NOX_TEST_FAST=1: `!slow` işaretli ağır fikstürler (tests/suites/fixtures.suite) atlanır.
#  - Aşama 7.4: önce kalan Zig testleri (`zig build test`), sonra Nox koşucusu (`scripts/nox_test.sh`, `zig build noxc-nox` ikilisiyle).
cd "$(dirname "$0")/.." || exit 1
NOX_TEST_FAST=1 zig build test -Dtrace-frames=0 "$@"
zrc=$?
zig build noxc-nox -Dtrace-frames=0 && NOX_TEST_FAST=1 sh scripts/nox_test.sh
nrc=$?
echo "test-fast: zig build test çıkış=$zrc, nox_test çıkış=$nrc"
[ $zrc -eq 0 ] && [ $nrc -eq 0 ]
