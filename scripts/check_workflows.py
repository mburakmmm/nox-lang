#!/usr/bin/env python3
"""`.github/workflows/*.yml` ve `.github/actions/*/action.yml` dosyalarının YAML olarak ayrıştığını doğrular (geçersiz dosya CI'da her push'ta 'workflow file issue' ile kırmızı koşu üretir)."""
import glob, os, sys
import yaml

root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
bad = 0
for p in sorted(glob.glob(os.path.join(root, ".github/workflows/*.yml")) + glob.glob(os.path.join(root, ".github/actions/*/action.yml"))):
    try:
        d = yaml.safe_load(open(p, encoding="utf-8"))
        need = "runs" if p.endswith("action.yml") else "jobs"
        if not isinstance(d, dict) or need not in d:
            raise ValueError(f"'{need}' anahtarı yok")
    except Exception as e:
        bad += 1
        print(f"{os.path.relpath(p, root)}: {e}", file=sys.stderr)
print("workflow YAML: " + ("HATA" if bad else "tamam"))
sys.exit(1 if bad else 0)
