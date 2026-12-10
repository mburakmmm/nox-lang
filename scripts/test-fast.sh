#!/bin/bash
# v2.1.86: yerel hızlı test koşusu.
#  - v2.4.0: `zig build test` yalnız çalışma zamanı Zig birim testleridir ve Debug kalır (DebugAllocator: sızıntı / çift serbest / kullanım
#    sonrası denetimi; -Dtrace-frames=0 yalnız sızıntı raporundaki yığın izini kapatır). Nox derleyicisi ve test paketleri ReleaseFast çalışma
#    zamanıyla koşar (Debug çalışma zamanına bağlı derleyici sıradan bir dosyayı ~100 sn'de denetliyordu): `zig build noxc-nox -Doptimize=ReleaseFast`
#    zig-out/lib'e ReleaseFast çalışma zamanını kurar ve tohum -> stage1 -> noxc-nox derler.
#  - NOX_TEST_FAST=1: `!slow` işaretli ağır fikstürler (tests/suites/fixtures.suite) atlanır.
cd "$(dirname "$0")/.." || exit 1
rm -f zig-out/bin/noxc-nox zig-out/bin/noxc-nox.exe
zig build test -Dtrace-frames=0 "$@"
zrc=$?
zig build noxc-nox -Doptimize=ReleaseFast && sh scripts/rt_stamp_e2e.sh && NOX_TEST_FAST=1 sh scripts/nox_test.sh
nrc=$?
echo "test-fast: zig build test çıkış=$zrc, nox (rt_stamp_e2e + nox_test) çıkış=$nrc"
[ $zrc -eq 0 ] && [ $nrc -eq 0 ]
