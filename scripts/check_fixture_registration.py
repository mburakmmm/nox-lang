#!/usr/bin/env python3
"""Golden fikstür kaydı: `tests/golden/{codegen_cases,typecheck_cases}/*.nox` (+ `.expected`) hiçbir test paketinde (`tests/suites/*.suite`,
Aşama 7.4 Nox koşucusu) ya da kalan Zig test dosyasında anılmıyorsa hiç çalışmaz. v2.1.195-196'da 11, 2.2 işlerinde 16 fixture böyle kayıtsız kaldı.
Bu denetim yeni kayıtsız fixture'ı yakalar; bilinçli istisnalar `BASELINE`dadır (gerekçesiyle)."""
import glob, os, re, sys

TESTS = os.path.join(os.path.dirname(__file__), "..", "tests")
ROOT = os.path.join(TESTS, "golden")
# Bilinçli istisnalar: koşucu bunları çalıştıramaz (gerekçe sağda).
BASELINE = {
}

mentioned = set()
for f in glob.glob(os.path.join(ROOT, "*.zig")) + glob.glob(os.path.join(TESTS, "suites", "*.suite")):
    with open(f, encoding="utf-8") as fh:
        mentioned.update(re.findall(r"((?:codegen|typecheck)_cases/[A-Za-z0-9_]+)\.nox", fh.read()))

missing = []
for d in ("codegen_cases", "typecheck_cases"):
    for nox in sorted(glob.glob(os.path.join(ROOT, d, "*.nox"))):
        name = d + "/" + os.path.basename(nox)[:-4]
        if not os.path.exists(nox[:-4] + ".expected"):
            continue
        if name not in mentioned and name not in BASELINE:
            missing.append(name)

if missing:
    print("KAYITSIZ fixture (hiçbir test paketinde anılmıyor, hiç çalışmaz):")
    for n in missing:
        print("  -", n)
    print("codegen_cases → tests/suites/fixtures.suite, typecheck_cases → tests/suites/typecheck.suite (ya da gerekçeyle BASELINE'a).")
    sys.exit(1)
print(f"fixture kaydı: temiz ({len(mentioned)} anılan, {len(BASELINE)} gerekçeli istisna)")
