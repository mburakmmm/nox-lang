"""`scripts/cg_mutate.py` mutant listesi ve kapı komutları. Her dilim kendi mutantlarını EKLER (eskiler kalır: geriye dönük güvence).

MUTANTS: (ad, selfhost/ içindeki ÜRETİLMİŞ dosya, eski, yeni) — `eski` dosyada tam bir kez geçmelidir.
GATES: `{BIN}` = mutant noxc-nightly; `*` içeren argümanlar depo köküne göre genişletilir.
"""

CLASS_EXPECT = ["--expect", "*_release", "--expect", "*_vtable", "--expect", "*_trace", "--expect", "*_gc_free", "--expect", "__nox_classname_*", "--expect", "nox_class_release_dispatch", "--expect", "nox_class_name_dispatch", "--expect", "nox_trace_dispatch", "--expect", "nox_gc_free_dispatch"]

GATES = [
    ["{BIN}", "cg-diff", "ir", "--per-fn", "--summary", "--backend", "qbe", "tests/fixtures/cg_main/m_*.nox"],
    ["{BIN}", "cg-diff", "ir", "--per-fn", "--summary", "--backend", "llvm", "tests/fixtures/cg_main/m_*.nox"],
    # 4.1: dikiş farksalı (QBE, QBE+M:N, LLVM).
    ["{BIN}", "cg-diff", "seam", "3000", "5"],
    # 4.2a: sınıf makinesi (`--expect`: kalıba uyan Zig öğelerinin hepsi Nox'ta üretilmeli; `cg_regress.sh` CLASS_EXPECT ile aynı).
    ["{BIN}", "cg-diff", "ir", "--per-fn", "--summary"] + CLASS_EXPECT + ["--backend", "qbe", "tests/fixtures/cg_main/*.nox", "tests/fixtures/cg_class/*.nox"],
    ["{BIN}", "cg-diff", "ir", "--per-fn", "--summary"] + CLASS_EXPECT + ["--backend", "llvm", "tests/fixtures/cg_main/*.nox", "tests/fixtures/cg_class/*.nox"],
    # 4.2c: eşitlik (async modüller hariç; `cg_regress.sh` `classeq` işiyle aynı).
    ["{BIN}", "cg-diff", "ir", "--per-fn", "--summary", "--expect", "*_eq", "--backend", "qbe", "tests/fixtures/cg_main/m_*.nox", "tests/fixtures/cg_class/k_[!a]*.nox"],
    ["{BIN}", "cg-diff", "ir", "--per-fn", "--summary", "--expect", "*_eq", "--backend", "llvm", "tests/fixtures/cg_main/m_*.nox", "tests/fixtures/cg_class/k_[!a]*.nox"],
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
    ("mn-branch", CG, "    if mn(cg):\n        call(cg, \"\", QT_NONE, \"$nox_println_str\"", "    if not mn(cg):\n        call(cg, \"\", QT_NONE, \"$nox_println_str\""),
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
    # 4.1b (ifade alt kümesi): aritmetik yolları, kısa devre phi, karşılaştırma, dönüşüm, print dağıtımı, kapsam kapısı.
    ("floordiv-pow2", CG, 'op2(cg, sh, QT_L, "sar", l.text, str(ctz(d)))', 'op2(cg, sh, QT_L, "shr", l.text, str(ctz(d)))'),
    ("mod-pow2", CG, 'op2(cg, m, QT_L, "and", l.text, str(d - 1))', 'op2(cg, m, QT_L, "and", l.text, str(d))'),
    ("mod-sign", CG, 'op2(cg, sg, QT_L, "sar", rc.text, "63")', 'op2(cg, sg, QT_L, "sar", rc.text, "62")'),
    ("adjust-lt", CG, '        lt = "cltd"', '        lt = "cled"'),
    ("logic-short", CG, '        short_v = "0"', '        short_v = "1"'),
    ("logic-pred", CG, "rhs_pred: str = cg.cur_label", "rhs_pred: str = rhs_l"),
    ("cmp-gt", CG, 'return "csgt" + sfx', 'return "csge" + sfx'),
    # ERTELENDİ (4.2): `convert` `w -> d` yolu yalnız sabit genişlikli tamsayılarla erişilebilir (checker bool aritmetiğini reddeder); 4.1b'de
    # erişilemez olduğundan şu mutant yakalanamaz — 4.2'de `u8`/`i32` fixture'ıyla geri ekle:
    # ("convert-w2d", CG, 'op1(cg, t, QT_L, "extsw", v.text)', 'op1(cg, t, QT_L, "extuw", v.text)'),
    ("float-print-release", CG, '"$nox_str_release", [QT_L, QT_L], ["%rt", s])', '"$nox_str_free", [QT_L, QT_L], ["%rt", s])'),
    ("not-xor", CG, 'op2imm(cg, t, QT_W, "xor", v.text, 1)', 'op2imm(cg, t, QT_W, "xor", v.text, 2)'),
    ("const-div-digits", CG, "if n == 0 or n > 18:", "if n == 0 or n > 1:"),
    ("floor-libm", CG, 'call_libm(cg, "floor", [dv])', 'call_libm(cg, "ceil", [dv])'),
    # 4.2a (v2.2.123): tip düzeni — sınıf kaydı, release yolu, vtable, dispatch, döngüsel sınıflar.
    ("pred-low32", CG, 'op2imm(cg, mk, QT_L, "and", rc2, LOW32_MASK)', 'op2imm(cg, mk, QT_L, "and", rc2, 65535)'),
    ("pred-str-off", CG, "off = ARC_HEADER_SIZE + STR_HEADER_SIZE", "off = ARC_HEADER_SIZE"),
    ("str-pinned-cmp", CG, 'op2imm(cg, ip, QT_W, "csgel", prc, STR_PINNED_THRESHOLD)', 'op2imm(cg, ip, QT_W, "csgtl", prc, STR_PINNED_THRESHOLD)'),
    ("class-id-start", CG, "self.next_class_id = 1", "self.next_class_id = 0"),
    ("order-swap-remove", CG, "rem[i] = rem[last]", "rem[i] = rem[i]"),
    ("vtable-fbo", CG, "fbo = TAG_SIZE + VTABLE_PTR_SIZE", "fbo = TAG_SIZE"),
    ("override-slot", CG, "slot = info.m_slot[j]", "slot = 0"),
    ("inherit-base", CG, "set_add(cg, cg.inherit, b)", "pass"),
    ("cyclic-mark", CG, "set_add(cg, cg.cyclic, cg.cis[r].name)", "found = False"),
    ("cycle-forget", CG, "    if tracks:", "    if registers_root:"),
    ("release-dynamic", CG, 'if ci >= 0 and cg.cis[ci].has_vtable:\n            call(cg, "", QT_NONE, "$nox_rc_release_enqueue_dynamic", [QT_L, QT_L], ["%rt", ptr])', 'if False:\n            call(cg, "", QT_NONE, "$nox_rc_release_enqueue_dynamic", [QT_L, QT_L], ["%rt", ptr])'),
    ("in-class-release", CG, "cg.in_class_release = True", "cg.in_class_release = False"),
    ("pool-idx", CG, "idx: int = bit_len(total - 1) - 4", "idx: int = bit_len(total - 1) - 3"),
    ("list-prim-name", CG, 'inner = "prim" + qt_type_name(h.elem_qt)', 'inner = "prim" + qname(h.elem_qt)'),
    ("bool-elem-storage", CG, "    if q == QT_W:\n        return QT_B", "    if q == QT_W:\n        return q"),
    ("dict-val-arc", CG, "return d.val_is_class or d.val_heap == HK_LIST or d.val_heap == HK_DICT", "return d.val_is_class"),
    ("boxed-free-size", CG, '["%rt", ptr, "8"]', '["%rt", ptr, "16"]'),
    ("del-fin-bit", CG, 'atomic_rc(cg, hdr, min_i64(), "add")', 'atomic_rc(cg, hdr, 2, "add")'),
    ("fik-u16-bytes", CG, "FIK_BYTES: list[int] = [1, 1, 2, 2, 4, 4, 8, 8, 8, 8]", "FIK_BYTES: list[int] = [1, 1, 4, 2, 4, 4, 8, 8, 8, 8]"),
    ("packed-align", CG, "if layout == LM_REPR_C:", "if layout != LM_DEFAULT:"),
    ("flat-enum-skip", CG, "if not set_has(cg, cg.flat, nm2):", "if True:"),
    ("classname-unknown", CG, 'emit_cstr_data(cg, "__nox_classname_unknown", "unknown class")', 'emit_cstr_data(cg, "__nox_classname_unknown", "unknown")'),
    ("mn-async", CG, "(module_uses(cg, body, 0) or module_uses(cg, body, 1))", "module_uses(cg, body, 1)"),
    ("del-owner", CG, "info.del_owner = info.m_owner[jd]", 'info.del_owner = ""'),
    ("base-fields", CG, "add_field(info, bci.f_name[k], bci.f_ti[k], bci.f_off[k])", "pass"),
    ("mangle-dot", CG, "dst.append(u8(46))", "dst.append(u8(95))"),
    ("utf8-decode", CG, "cp = (cp << 6) | (cg.ck.tt.sb[o + i] & 63)", "cp = (cp << 6) | (cg.ck.tt.sb[o + i] & 31)"),
    # 4.2b (v2.2.124): trace/gc_free + dispatch'leri, jenerik/nitelikli/from-import sınıf tip adları.
    ("trace-fast-size", CG, "str(TRACE_BUF_LEN_SIZE + len(cf) * TRACE_BUF_SLOT_SIZE)", "str(len(cf) * TRACE_BUF_SLOT_SIZE)"),
    ("trace-nested-class", CG, "if nested_class_list_depth(cg, t) >= 0:\n            nlf.append(k)", "if False:\n            nlf.append(k)"),
    ("trace-dict-len", CG, '"$nox_dict_len", [QT_L], [ptr])', '"$nox_dict_size", [QT_L], [ptr])'),
    ("trace-copy-slot", CG, 'op2imm(cg, wo2, QT_L, "add", wo, TRACE_BUF_LEN_SIZE)', 'op2imm(cg, wo2, QT_L, "add", wo, 0)'),
    ("trace-wi-inc", CG, 'op2imm(cg, wn, QT_L, "add", wi, 1)', 'op2imm(cg, wn, QT_L, "add", wi, 2)'),
    ("nested-depth", CG, "depth = depth + 1", "depth = depth + 2"),
    ("gcfree-class-skip", CG, "if t.heap == HK_CLASS:\n            continue", "if t.heap == HK_STR:\n            continue"),
    ("gcfree-dict-key", CG, "[b01(cg.dis[t.di].key_is_str)]", '["1"]'),
    ("gcfree-payload", CG, '["%rt", "%p", str(info.total_size)]', '["%rt", "%p", str(info.total_size + 8)]'),
    ("trace-dispatch-empty", CG, '"$nox_trace_buf_alloc", [QT_L, QT_L], ["%rt", "8"])', '"$nox_trace_buf_alloc", [QT_L, QT_L], ["%rt", "16"])'),
    ("gcfree-dispatch-label", CG, 'new_label(cg, "gc_free_case")', 'new_label(cg, "gcfree_case")'),
    ("mangle-generic-sep", CG, 'out: str = base + "__"', 'out: str = base + "_"'),
    ("qualified-join", CG, "        out = out + sym_str(cg, full[i])", '        out = out + sym_str(cg, full[i]) + "x"'),
    ("from-import-generic", CG, "fgb: str = from_import_of(cg, gn)", 'fgb: str = ""'),
    # 4.2c (v2.2.125): yapısal eşitlik (sınıf/list/dict kuyrukları), çoklu kalıtım düzeni, LLVM dolaylı çağrı.
    ("mi-color-first", CG, "c: int = 0\n        busy: bool = True", "c: int = 1\n        busy: bool = True"),
    ("mi-parent-mixin", CG, "ps.append(idx.vv[em])", "pass"),
    ("mi-total-size", CG, "if info.f_off[k] + FIELD_SLOT_SIZE > end:", "if info.f_off[k] > end:"),
    ("mixin-inherit", CG, "set_add(cg, cg.inherit, mxi[k])", "pass"),
    # EŞDEĞER (çıkarıldı): mixin hazır olma koşulu — denetleyici sınıfları kod üretecine zaten mixin önce sırasıyla verir; geç tanımlı mixin
    # (`k_mixin.nox` `Late`/`Tagged`) ile de çıktı değişmez: ("mixin-ready", CG, "                    ready = False", "                    ready = ready"),
    ("eq-user-sym", CG, '"$" + info.m_owner[j] + "___eq__"', '"$" + info.m_owner[j] + "__eq"'),
    ("eq-vtable-slot", CG, 'op2imm(cg, sa, QT_L, "add", vtp, info.m_slot[j] * 8)', 'op2imm(cg, sa, QT_L, "add", vtp, info.m_slot[j] * 16)'),
    ("eq-null-both", CG, 'op2(cg, both, QT_W, "and", a_null, b_null)', 'op2(cg, both, QT_W, "or", a_null, b_null)'),
    ("eq-boxed-float", CG, 'elif elem_qt == QT_D:\n            mnem = "ceqd"', 'elif elem_qt == QT_D:\n            mnem = "ceql"'),
    ("eq-str-call", CG, '"$nox_str_eq"', '"$nox_str_cmp"'),
    ("list-eq-stride", CG, 'op2imm(cg, off, QT_L, "mul", idx_cur, qt_size(elem_qt))', 'op2imm(cg, off, QT_L, "mul", idx_cur, 8)'),
    ("list-eq-phi", CG, 'phi(cg, idx_cur, QT_L, init_l, "0", back_l, idx_next)', 'phi(cg, idx_cur, QT_L, init_l, "1", back_l, idx_next)'),
    ("dict-eq-float", CG, 'vkind = "1"', 'vkind = "0"'),
    ("dict-mangle-float", CG, 'return "float"', 'return "int"'),
    ("narrow-u16", CG, 'if nm == "u16":\n            load_narrow(cg, dst, addr, "uh", False)', 'if nm == "u16":\n            load_narrow(cg, dst, addr, "sh", False)'),
    ("list-elem-bool", CG, 'if eq_t == QT_B:\n        load_narrow(cg, dst, addr, "ub", False)', 'if eq_t == QT_B:\n        load_narrow(cg, dst, addr, "sb", False)'),
    ("eq-dyn-risk", CG, "cg.eq_dyn_risk = module_uses(cg, body, 0) and not module_uses(cg, body, 1)", "cg.eq_dyn_risk = False"),
    ("indirect-callee", CG, '" = inttoptr i64 " + fn + " to ptr', '" = bitcast i64 " + fn + " to ptr'),
    ("classeq-mismatch", CG, 'label(cg, mismatch)\n    ret(cg, True, "0")', 'label(cg, mismatch)\n    ret(cg, True, "2")'),
    # 4.3a (v2.2.126): `$main` skaler yerelleri, kontrol akışı, `mod_cache`, `float` değişmezi, muhafazakâr modül globali denetimi.
    ("local-alloc4", CG, "alloc(cg, slot, 4, 4)", "alloc(cg, slot, 8, 8)"),
    ("local-last", CG, "    i: int = len(cg.lv_name) - 1", "    i: int = 0"),
    ("ident-load-qt", CG, "load(cg, t, cg.lv_qt[li], cg.lv_qt[li], cg.lv_slot[li])", "load(cg, t, QT_L, QT_L, cg.lv_slot[li])"),
    ("assign-store-qt", CG, "store(cg, cg.lv_qt[ti], av.text, cg.lv_slot[ti])", "store(cg, QT_L, av.text, cg.lv_slot[ti])"),
    ("float-trim", CG, 'while len(digits) > 1 and digits[len(digits) - 1] == "0":', "while False:"),
    ("float-exp-sign", CG, "                ex = 0 - ex", "                ex = ex"),
    ("mc-hit", CG, "        if hit >= 0:\n            return val_s(cg.mc_text[hit], cg.mc_qt[hit])", "        if hit >= 1000000:\n            return val_s(cg.mc_text[hit], cg.mc_qt[hit])"),
    ("mc-branch-restore", CG, "    mc_restore(cg, s0)", "    pass"),
    ("mc-loop-invalidate", CG, "    mc_invalidate_names(cg, names)\n    return mc_snapshot(cg)", "    return mc_snapshot(cg)"),
    ("for-step-neg", CG, 'op2(cg, cmp, QT_W, "csgtl", cur, limit.text)', 'op2(cg, cmp, QT_W, "csgel", cur, limit.text)'),
    ("for-start-zero", CG, "        store_imm_l(cg, 0, slot)", "        store_imm_l(cg, 1, slot)"),
    ("break-target", CG, "jmp(cg, cg.loop_brk[len(cg.loop_brk) - 1])", "jmp(cg, cg.loop_cont[len(cg.loop_cont) - 1])"),
    ("continue-step", CG, "cg.loop_cont.append(step_l)", "cg.loop_cont.append(cond_l)"),
    ("if-else-label", CG, '            following = new_label(cg, "if_else")', '            following = new_label(cg, "if_els")'),
    ("module-global-scan", CG, "stmt_uses(cg, st, 2):\n            return True", "False:\n            return True"),
]
