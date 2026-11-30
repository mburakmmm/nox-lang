"""`scripts/cg_mutate.py` mutant listesi ve kapı komutları. Her dilim kendi mutantlarını EKLER (eskiler kalır: geriye dönük güvence).

MUTANTS: (ad, selfhost/ içindeki ÜRETİLMİŞ dosya, eski, yeni) — `eski` dosyada tam bir kez geçmelidir.
GATES: `{BIN}` = mutant noxc-nightly; `*` içeren argümanlar depo köküne göre genişletilir.
"""

GATES = [
    ["{BIN}", "cg-diff", "ir", "--per-fn", "--summary", "--backend", "qbe", "tests/fixtures/cg_main/m_*.nox"],
    ["{BIN}", "cg-diff", "ir", "--per-fn", "--summary", "--backend", "llvm", "tests/fixtures/cg_main/m_*.nox"],
]

CG = "codegen.nox"

MUTANTS = [
    # 4.0 (v2.2.119): dikiş, veri bölümü, `$main`, print hızlı yolu.
    ("qbe-esc-tab", CG, 'w(cg, "\\\\t")', 'w(cg, "\\\\x")'),
    ("ll-esc-hex", CG, "wb(cg, ord(HEX[c >> 4]))", "wb(cg, ord(HEX[c & 15]))"),
    ("ascii-false-bits", CG, "STR_ASCII_FALSE_BITS: int = 4611686018427387904", "STR_ASCII_FALSE_BITS: int = 2305843009213693952"),
    ("int-fmt", CG, 'ft: list[str] = ["$fmt_int"]', 'ft: list[str] = ["$fmt_uint"]'),
    ("header-float", CG, 'fmt_line(cg, "fmt_float", "%g\\n")', 'fmt_line(cg, "fmt_float", "%f\\n")'),
    ("label-none", CG, 'new_label(cg, "print_none")', 'new_label(cg, "print_nil")'),
    ("ll-icmp", CG, '" = icmp ne i32 "', '" = icmp eq i32 "'),
    ("os-init-args", CG, '["%argc", "%argv"])', '["%argv", "%argc"])'),
    ("mn-branch", CG, "    if mn(cg):", "    if not mn(cg):"),
    ("ll-declare", CG, '") nounwind\\n")', '")\\n")'),
    ("ll-strdata", CG, 'w(cg, "\\\\00\\" }\\n")', 'w(cg, "\\\\00\\"}\\n")'),
    ("qbe-op2imm", CG, '" =" + qname(qt) + " " + mnemonic', '" =" + qname(qt) + "  " + mnemonic'),
]
