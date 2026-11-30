"""`scripts/cg_mutate.py` mutant listesi ve kapı komutları. Her dilim kendi mutantlarını EKLER (eskiler kalır: geriye dönük güvence).

MUTANTS: (ad, selfhost/ içindeki ÜRETİLMİŞ dosya, eski, yeni) — `eski` dosyada tam bir kez geçmelidir.
GATES: `{BIN}` = mutant noxc-nightly; `*` içeren argümanlar depo köküne göre genişletilir.
"""

GATES = [
    ["{BIN}", "cg-diff", "ir", "--per-fn", "--summary", "--backend", "qbe", "tests/fixtures/cg_main/m_*.nox"],
    ["{BIN}", "cg-diff", "ir", "--per-fn", "--summary", "--backend", "llvm", "tests/fixtures/cg_main/m_*.nox"],
    # 4.1: dikiş farksalı (QBE, QBE+M:N, LLVM).
    ["{BIN}", "cg-diff", "seam", "3000", "5"],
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
    # `jnz` (düz `\n` sonlu, i32) bloğu tekildir; `jnz_cold` `!prof` ile, `jnz_l` i64 ile ayrılır.
    ("ll-icmp", CG, '" = icmp ne i32 " + cond + ", 0\\n")\n    w(cg, "    br i1 " + cmp + ", label %" + ll_label(t) + ", label %" + ll_label(f) + "\\n")', '" = icmp eq i32 " + cond + ", 0\\n")\n    w(cg, "    br i1 " + cmp + ", label %" + ll_label(t) + ", label %" + ll_label(f) + "\\n")'),
    ("os-init-args", CG, '["%argc", "%argv"])', '["%argv", "%argc"])'),
    ("mn-branch", CG, "    if mn(cg):", "    if not mn(cg):"),
    ("ll-declare", CG, '") nounwind\\n")', '")\\n")'),
    ("ll-strdata", CG, 'w(cg, "\\\\00\\" }\\n")', 'w(cg, "\\\\00\\"}\\n")'),
    ("qbe-op2imm", CG, '" " + mnemonic + " " + a + ", " + str(imm)', '"  " + mnemonic + " " + a + ", " + str(imm)'),
    # 4.1 (dikiş): bellek/taşıma/soğuk blok/atomik/phi/dönüşüm/karşılaştırma tablosu.
    ("ll-tbaa-elem", CG, '", !tbaa !2"', '", !tbaa !1"'),
    ("hoist-order", CG, "    u8_extend(cg.out, cg.hoisted)\n    u8_extend(cg.out, body)", "    u8_extend(cg.out, body)\n    u8_extend(cg.out, cg.hoisted)"),
    ("cold-drop", CG, "u8_extend(cg.out, cg.cold)", "pass"),
    ("ll-alloca-align", CG, '" x i8], align " + str(size)', '" x i8], align " + str(n)'),
    ("qbe-atomic-call", CG, '"$nox_atomic_rc_" + op', '"$nox_atomic_rc" + op'),
    ("ll-cmp-uge", CG, '"ugt", "uge"]', '"ugt", "ugt"]'),
    ("ll-phi", CG, '" ], [ "', '" ],[ "'),
    ("ll-load-atomic", CG, 'load atomic i64, ptr " + p + " monotonic', 'load atomic i64, ptr " + p + " acquire'),
    ("ll-alloca-operand", CG, '" = ptrtoint ptr " + p + " to i64\\n"', '" = inttoptr ptr " + p + " to i64\\n"'),
    ("op1-cast", CG, '" = bitcast i64 "', '" = bitcast i32 "'),
]
