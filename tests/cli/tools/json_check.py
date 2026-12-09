#!/usr/bin/env python3
"""CLI senaryoları için JSON yapı denetimi (Aşama 7.4b-2b).

Kullanım: json_check.py <dosya.json> <denetim>...
Denetim biçimleri:
  YOL==DEĞER   YOL'daki değer DEĞER'e eşit (DEĞER JSON olarak çözülür; çözülemezse dizge)
  YOL!=DEĞER   eşit değil
  YOL~=METİN   YOL'daki dizge METİN'i içerir
  !YOL         YOL çözülemez (alan/öğe yok)
YOL: noktalı parçalar; `3` dizi indisi, `#` uzunluk, `[a=x,b=y]` bu alanları taşıyan ilk nesne.
Örnek: exports.#==2   exports.0.name==add   symbols.[module=lib,name=label].compatibility==exportable
Tüm denetimler geçerse "OK" basar ve 0 ile çıkar; aksi halde her başarısızlığı basar, 1 ile çıkar.
"""
import json
import sys

MISSING = object()


def split_path(p):
    parts, cur, depth = [], "", 0
    for ch in p:
        if ch == "[":
            depth += 1
        elif ch == "]":
            depth -= 1
        if ch == "." and depth == 0:
            parts.append(cur)
            cur = ""
        else:
            cur += ch
    parts.append(cur)
    return [x for x in parts if x != ""]


def resolve(doc, path):
    v = doc
    for seg in split_path(path):
        if seg == "#":
            if not isinstance(v, (list, dict, str)):
                return MISSING
            v = len(v)
        elif seg.startswith("[") and seg.endswith("]"):
            conds = [c.split("=", 1) for c in seg[1:-1].split(",")]
            if not isinstance(v, list):
                return MISSING
            v = next((o for o in v if isinstance(o, dict) and all(str(o.get(k)) == val for k, val in conds)), MISSING)
            if v is MISSING:
                return MISSING
        elif isinstance(v, list) and seg.lstrip("-").isdigit():
            i = int(seg)
            if i >= len(v):
                return MISSING
            v = v[i]
        elif isinstance(v, dict) and seg in v:
            v = v[seg]
        else:
            return MISSING
    return v


def parse_val(s):
    try:
        return json.loads(s)
    except ValueError:
        return s


def main():
    doc = json.load(open(sys.argv[1]))
    fails = []
    for chk in sys.argv[2:]:
        if chk.startswith("!"):
            if resolve(doc, chk[1:]) is not MISSING:
                fails.append("%s: present" % chk)
            continue
        for op in ("==", "!=", "~="):
            if op in chk:
                path, want = chk.split(op, 1)
                break
        else:
            fails.append("%s: bad check" % chk)
            continue
        got = resolve(doc, path)
        if got is MISSING:
            fails.append("%s: path missing" % chk)
        elif op == "==" and got != parse_val(want):
            fails.append("%s: got %r" % (chk, got))
        elif op == "!=" and got == parse_val(want):
            fails.append("%s: got %r" % (chk, got))
        elif op == "~=" and (not isinstance(got, str) or want not in got):
            fails.append("%s: got %r" % (chk, got))
    if fails:
        print("\n".join(fails))
        return 1
    print("OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
