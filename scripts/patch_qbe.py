#!/usr/bin/env python3
"""Sabitlenmiş QBE 1.3 kaynağına Nox'un upstream düzeltmelerini uygular ve yamalı ikiliyi sınar.

Kullanım:
  python3 scripts/patch_qbe.py <qbe-kaynak-dizini>            # yamaları uygula (derlemeden önce)
  python3 scripts/patch_qbe.py --selftest <qbe-ikilisi>         # derlenmiş qbe'nin yamaları taşıdığını doğrula

QBE'yi derleyen HER yer (scripts/build_qbe.sh, CI/Release Windows adımları, Dockerfile'lar) bu betiği kullanır; yama tablosu tek
yerdedir. Bir iğne kaynakta tam bir kez geçmezse (upstream değişmişse) betik SESSİZCE geçmez, hata verir.

Yamalar:
  1. amd64_win yığın parametresi sınıfı (v2.0.174): `lower_func_parameters` yığından gelen bir parametreyi her zaman `Kl` ile
     kopyalıyordu; `f64` parametrede `movsd %r10, ...` gibi geçersiz bir komut çıkıyordu.
  2. phicopyref sınıf denetimi (v2.9.1): `copy.c` `phicopyref`, iki argümanlı `phi(0, 1)`i baskın `jnz`nin 0/1 değerli argümanıyla
     değiştiriyordu, ama phi `l` (64 bit) ve jnz argümanı `w` (32 bit) olduğunda da. QBE'de `w` bir değerin üst 32 biti tanımsızdır:
     amd64'te değer 4 baytlık yığın yuvasına taşınıp `cmpq` ile 8 bayt okunduğunda komşu yuvadaki çöp karışıyor ve koşul yanlış
     çıkıyordu (v2.8.1–v2.8.2 Linux x86-64 QBE derleyicisinde `import clio` kayboluyordu). Upstream'de hâlâ açık (2026-11).
"""
import os
import subprocess
import sys
import tempfile

PATCHES = [
    (
        "amd64/winabi.c",
        "emit(Ocopy, Kl, instr->to, SLOT(-slot_offset), R);",
        "emit(Ocopy, instr->cls, instr->to, SLOT(-slot_offset), R);",
    ),
    (
        "copy.c",
        "\tif (p->narg != 2\n\t|| d->jmp.type != Jjnz\n",
        "\tif (p->narg != 2\n\t|| p->cls != Kw /* nox: a w jnz arg cannot stand for an l phi */\n\t|| d->jmp.type != Jjnz\n",
    ),
]

# phicopyref sınaması: `l` sınıflı phi(1, 0) `w` sınıflı `%c` ile değiştirilmemeli (`ceql %p` kalmalı, `ceql %c` olmamalı).
SELFTEST_SSA = """export function w $nox_qbe_selftest_phicopy(w %a) {
@start
\t%c =w ceqw %a, 7
\tjnz %c, @yes, @no
@yes
\tjmp @join
@no
\tjmp @join
@join
\t%p =l phi @yes 1, @no 0
\t%r =w ceql %p, 0
\tret %r
}
"""


def apply(src):
    for rel, needle, repl in PATCHES:
        path = os.path.join(src, rel)
        with open(path, encoding="utf-8", newline="") as f:
            s = f.read()
        if s.count(repl) == 1 and s.count(needle) == 0:
            continue  # zaten yamalı
        n = s.count(needle)
        if n != 1:
            sys.exit("patch_qbe: expected line occurs %d times in %s (must be 1; upstream may have changed): %r" % (n, rel, needle))
        with open(path, "w", encoding="utf-8", newline="") as f:
            f.write(s.replace(needle, repl))
    print("patch_qbe: %d patches applied: %s" % (len(PATCHES), src))


def selftest(qbe):
    with tempfile.TemporaryDirectory() as td:
        p = os.path.join(td, "selftest.ssa")
        with open(p, "w", encoding="utf-8", newline="\n") as f:
            f.write(SELFTEST_SSA)
        r = subprocess.run([qbe, "-d", "C", p], stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
    if r.returncode != 0:
        sys.exit("patch_qbe --selftest: qbe failed (exit %d): %s" % (r.returncode, r.stderr[-400:]))
    lines = [ln.strip() for ln in r.stderr.splitlines() if "ceql" in ln]
    if not lines or any("ceql %c" in ln for ln in lines) or not all("ceql %p" in ln for ln in lines):
        sys.exit("patch_qbe --selftest: qbe looks unpatched for phicopyref (an l phi was replaced by a w value): %s" % lines)
    print("patch_qbe --selftest: ok (%s)" % qbe)


def main(argv):
    # v2.9.2: Windows CI konsolu cp1252'dir; kodlanamayan karakter (Türkçe docstring) betiği yama SONRASI çökertiyordu.
    # İletiler ASCII'dir; yine de ileti basmak hiçbir zaman çıkış kodunu değiştirmemeli.
    for stream in (sys.stdout, sys.stderr):
        if hasattr(stream, "reconfigure"):
            stream.reconfigure(errors="backslashreplace")
    if len(argv) == 3 and argv[1] == "--selftest":
        selftest(argv[2])
    elif len(argv) == 2 and not argv[1].startswith("-"):
        apply(argv[1])
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv)
