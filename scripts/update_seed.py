#!/usr/bin/env python3
"""Aşama 6.5 / 7.3 — bootstrap tohumunu yayımlanmış bir sürüme taşır: `scripts/seed.lock`u o sürümün arşiv SHA256'larıyla yeniden yazar.

Kullanım: python3 scripts/update_seed.py <etiket>      (ör. v2.2.216; `gh` oturumu gerekir, arşiv indirilmez)
Özetler GitHub'ın varlık özetinden (`digest`) alınır; dört arşiv (macos-arm64, linux-x64, linux-arm64, windows-x64) de bulunmalıdır.
Sürüm taslak/yayımlanmamışsa reddedilir: tohum yalnız herkese açık, kalıcı bir sürümden olur. Ardından `python3 scripts/bootstrap.py --seed release` ile doğrulayın.
"""
import json
import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ASSETS = ("linux-arm64", "linux-x64", "macos-arm64", "windows-x64")


def main(argv):
    if len(argv) != 1 or not argv[0].startswith("v"):
        print(__doc__, file=sys.stderr)
        return 2
    tag = argv[0]
    out = subprocess.run(["gh", "release", "view", tag, "--repo", "mburakmmm/nox-lang", "--json", "assets,isDraft,isPrerelease"],
                         capture_output=True, text=True)
    if out.returncode != 0:
        print(f"update_seed: {tag} bulunamadı: {out.stderr.strip()}", file=sys.stderr)
        return 1
    rel = json.loads(out.stdout)
    if rel["isDraft"] or rel["isPrerelease"]:
        print(f"update_seed: {tag} taslak ya da ön sürüm; tohum yayımlanmış kararlı bir sürüm olmalı", file=sys.stderr)
        return 1
    digests = {a["name"]: (a.get("digest") or "") for a in rel["assets"]}
    lines = []
    for asset in ASSETS:
        name = f"nox-lang-{tag}-{asset}.{'zip' if asset.startswith('windows') else 'tar.gz'}"
        d = digests.get(name, "")
        if not d.startswith("sha256:"):
            print(f"update_seed: {name} yok ya da özeti yok", file=sys.stderr)
            return 1
        lines.append(f"{name} {d[len('sha256:'):]}")
    path = os.path.join(ROOT, "scripts", "seed.lock")
    head = [l for l in open(path, encoding="utf-8").read().splitlines() if l.startswith("#")]
    with open(path, "w", encoding="utf-8") as fh:
        fh.write("\n".join(head + [f"version {tag}"] + lines) + "\n")
    print(f"seed.lock -> {tag} ({len(lines)} arşiv)")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
