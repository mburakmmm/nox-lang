#!/bin/sh
# tests/cli/cases/mobile_target.clitest yardımcısı: ilk uygun iPhone simülatörünü açar ve verilen ikiliyi içinde çalıştırır.
# Çıkış kodu ikilinin çıkış kodudur; simülatör yoksa 77 (senaryo `skip-exit 77` ile atlar).
# Zaten açık bir iPhone simülatörü varsa o kullanılır (CI'da önceki adımlar birini açar); yoksa ilk uygun olan açılır
# (soğuk açılış dakikalar sürebilir — koşucunun 5 dk adım sınırını aşmasın diye açık olan tercih edilir).
udid=$(xcrun simctl list devices booted | sed -n 's/^ *iPhone[^(]*(\([0-9A-F-]\{32,\}\)).*/\1/p' | head -n 1)
[ -n "$udid" ] || udid=$(xcrun simctl list devices available | sed -n 's/^ *iPhone[^(]*(\([0-9A-F-]\{32,\}\)).*/\1/p' | head -n 1)
[ -n "$udid" ] || { echo "no iPhone simulator" >&2; exit 77; }
xcrun simctl bootstatus "$udid" -b >/dev/null 2>&1
exec xcrun simctl spawn "$udid" "$@"
