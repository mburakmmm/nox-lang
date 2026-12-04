# Selfhost Aşama 4 — kod üreteci devir notu (her dilim sürümünde güncellenir)

> Plan: `project/selfhost-asama4-plani-2026-11-29.md` (K1–K7 onaylı, 2026-11-30). Bu not bir sonraki oturumun "nereden devam" belgesidir.

## Durum

| Dilim | Sürüm | Durum |
|---|---|---|
| 4.0 Altyapı | v2.2.119 | ✔ `--codegen zig\|nox`, `cg-diff ir\|snap\|explain\|selftest` (`--per-fn`), `scripts/cg_regress.sh`, Nox iskeleti (`selfhost/codegen.nox.in`) |
| (ara) | v2.2.120 | Windows CI düzeltmesi, paralel `scripts/cg_mutate.py`, `-Dnightly-obj` |
| 4.1a Dikiş | v2.2.121 | ✔ `qbe_emit`+`llvm_emit` dikişinin tamamı (wasm imza tablosu yolu hariç → 4.10) Nox'ta; `cg-diff seam` (Zig `Codegen.qbe*` ↔ Nox; QBE, QBE+M:N, LLVM) bayt-bayt; 22/22 mutant |
| 4.1b Skaler ifadeler | v2.2.122 | ✔ `print(<ifade>)` genel dağıtımı (str/int/bool/float/None) + int/bool/str değişmezleri, tekli `-`/`not`/`~`, ikili `+ - * /`, sabit pozitif bölenli `// %`, float `// % **`, karşılaştırmalar, bitsel `& | ^`, kısa devre `and`/`or` (phi); `m_*` 11 dosya iki backend birebir; 33/33 mutant (`convert-w2d` 4.2ye ertelendi: yol yalnız sabit genişlikle erişilebilir) |
| 4.2a Tip düzeni + release | v2.2.123 | ✔ `resolveType`, sınıf kaydı (`class_id` = Zig `swapRemove` sırası), alan düzeni (varsayılan/`@repr("C")`/`@packed`), kalıtım/vtable yuvaları, döngüsel sınıflar; `$X_release` (+`__del__`), `$X_vtable`, release/ad dispatch, `$List_*_release` kuyruğu, `mangleNonAsciiSymbols`; `cg_class/` 8 + `cg_main` iki backend birebir, `missing=0`; geniş korpus 761 dosya fark yok; 60/60 mutant |
| 4.2b Döngü çözücü + jenerik tipler | v2.2.124 | ✔ `$X_trace` (hızlı yol + list/dict/iç içe liste iki geçişli), `$X_gc_free`, trace/gc_free dispatch'leri; jenerik (`Box[int]`, iç içe, from-import, noktalı) ve nitelikli sınıf tipleri; `cg_class/` 9 + `cg_main` iki backend birebir; geniş korpus fark yok (Nox işlevleri 34 222); 74/74 mutant |
| 4.2c Eşitlik + çoklu kalıtım | v2.2.125 | ✔ `$X_eq` (kullanıcı `__eq__` doğrudan/vtable, alan alana + dar yükleme), `List_*_eq`/`Dict_*_eq` kuyrukları, `mi_layout` renklendirmesi + mixin alanları/boyutu/yuvaları, LLVM dolaylı çağrı; `cg_class/` 11 + `cg_main` iki backend birebir; geniş korpus fark yok (Nox işlevleri 44 452, LLVM = QBE); 92/92 mutant. 4.2 TAMAM |
| 4.3a Skaler yereller + kontrol akışı | v2.2.126 | ✔ `$main` skaler yerelleri (`collectLocals`/`allocSlot`), atama, okuma, `float` değişmezi, `if`/`while`/`for range`/`break`/`continue`, `mod_cache`; muhafazakâr modül globali denetimi; `m_locals`/`m_control`/`m_float_lit` iki backend birebir; 107/107 mutant |
| 4.3b str ifadeleri | v2.2.127 | ✔ `+`/f-string/`str(x)`/`==`/`!=` (değişmez hızlı yolu)/sıralama/`str * n`, geçici bırakma (`is_pinned`), `print` geçici bırakma; `m_strings` iki backend birebir; 121/121 mutant |
| 4.4b-1 str yerelleri | v2.2.128 | ✔ Zig `vars` eklenme sıralı (bırakma sırası = bildirim sırası; 356 IR anlık görüntüsü yeniden üretildi); `$main` str yerelleri: yuva sıfırlama, retain/eski değer bırakma, `nox_str_append`, `str(<yerel>)` retain, kapsam sonu bırakma; `m_str_locals` iki backend birebir; 134/134 mutant |
| 4.4a-1 çağrı analizleri | v2.2.129 | ✔ Zig `buildFuncSafetyInfoMap` eklenme sıralı (özyineleme DFS'i başlangıç sırasına duyarlı); Nox `collectRaiseInfo*`/`must_not_raise`/`heap_readonly`/`markRecursiveFuncs`/`isFuncInlineEligible`; yeni `cg-diff analysis` (sembol başına `ad du dm mnr ro rec inl \| çağrılanlar`; Nox kip 2); `cg_call/a_safety` + depo korpusu 1216 modül birebir; 40/40 yeni mutant (2 eşdeğer kaldırıldı) |
| 4.4a-2 `$main` çağrıları | v2.2.130 | ✔ kullanıcı işlevi + extern çağrısı (skaler/`str`), `userFnName` (`@link_name`, `nox_user_`; liste `{{RESERVED_SYMBOLS}}` ile `reserved_symbols.zig`den), `emitPendingQuery`/`emitExceptionCheck` (`must_not_raise` ile atlama), geçici argüman/sonuç bırakma; Zig LLVM `printf` bildirimi her zaman değişken argümanlı; `m_calls` iki backend birebir; 15/15 mutant |
| 4.4a-3 GG.2 satır içi açma | v2.2.131 | ✔ `prepareInlineSites`/`registerInlineSite`/`genInlinedCall` + satır içi `return` (blok kesme `blk_ret`), GG.14 sabitlenmiş dize parametresi, `copyModCacheAlias`; yerel tablosuna `lv_param`/`lv_pin`; `m_inline` + `m_func` iki backend birebir; 20/20 mutant |
| 4.4b-2a kurucu + sınıf yerelleri | v2.2.132 | ✔ `genConstruct` (havuz tahsisi, basit `__init__`, `__init__` çağrısı + başarısız örnek bırakma), `init_params`/`computeSimpleInit`, sınıf yerelleri (`lv_cls`), `genFieldRead`; Zig'in terfi edebileceği yereller `local:stack-promote`; `m_ctor` iki backend birebir, `u_stack_promote`; 29/29 mutant. Tuzak: Zig `genConstructFromValues` ARC yolunda bir geçici harcar |
| 4.4b-2b metod çağrıları | v2.2.133 | ✔ `genMethodCall` sınıf alıcısı: doğrudan (`must_not_raise`) / vtable dolaylı; `m_methods` iki backend birebir; 8/8 mutant (meth-owner eşdeğer: kalıtımdaki her sınıf vtable'lı) |
| 4.4b-2c liste değişmez + yerelleri | v2.2.134 | ✔ `genListLit`/`genEmptyListLit`/`emitListHeaderInit`, liste yerelleri (`lv_ti` tam TypeInfo), `len(list)`, dar `store`; `m_lists` iki backend birebir, `u_list_promote`; 15/15 mutant (list-cap eşdeğer) |
| 4.4c-1 parametre kaçış analizi | v2.2.135 | ✔ GG.20 `escaping_params` (tohum/kenar, iç içe def, tek hedefli işlev yereli, final metod, extern retains) + `cg-diff analysis` `pe` satırları; `cg_call/b_escape` + depo 1224 birebir; 13/13 mutant |
| 4.4c-2 yerel tahsis kararları | v2.2.136 | ✔ `classifyVarDecl`/`localNeverEscapes(Growable)`/`explainVarDecl`, Nox `cg-diff explain` (kip 3, `<file>` etiketi); ownership + cg fixture'ları 54/54; 17/17 mutant (3 eşdeğer). AÇIK: `@derive` sentetiği satır numaraları (denetleyici; 4 dosya explain'de farklı) |
| 4.4c-3 `$main` yığın/arena + derive satırları | v2.2.137 | ✔ `register_local_stack_slots` (yığın `alloc8`, işlev arenası), site tüketimi (liste/kurucu/boş liste), arena/yığın yerelleri bırakılmaz, `drain_function_arena`; denetleyici `@derive` sentez metni satır sayacı (`drv_ln`); `ck-diff ir -g`; `m_promote` iki backend birebir, explain tüm depo 1226/1226; 20/20 mutant |
| AÇIK (denetleyici) | — | `@derive("json")` iç içe liste/sözlük-liste alanı Nox sentetiği Zig codegen'de derlenmiyor; `ck-diff ir -g` 33 dosyada satır farkı (lambda indirgemesi, jeneratör açılımı, `-g` FFI geri-çağrı trampolin sırası) |
| 4.4b-2d-1 liste indeks + `append` | v2.2.138 | ✔ `gen_index` (döngü dışı; `IndexError` soğuk yolu `construct_from_values(args=-1)` + `exc_line_store` + `nox_raise` + `emit_propagate_body`), `gen_list_append` (ARC/arena büyüme, OOM), `cg.raise_line`, `Val.ga`; `m_list_index` iki backend birebir; 15/15 mutant. Tuzak: fikstür modül adları prelude işlev gövdelerinde geçen adlarla (`xs`, `ys`, `k`, `t`, `vals`, `neg`, `s`, `it`, `first`, `flags`…) çakışırsa `$main` `main:module-global` ile düşer — `--why` ile bak |
| 4.4b-2d-2 döngü içi indeks + alan/dar `append` | v2.2.139 | ✔ `cg.sib`/`sib_i` (kardeş deyimler; `$main` = `loose`), `detect_for_bounds`/`detect_while_bounds` (`be_list`/`be_idx`), `counted_nonneg_index` (`cg.nonneg`), `plan_invariant_rows` (satır = iç `Index` düğümü; `hr_*`), `gen_index` -> `emit_list_index_check` + `finish_list_index`, alan alıcılı `append`, `convert` `elem_value_qt`, liste alanı okuma; binary'deki eski `expr:index` koruması kaldırıldı (Zig'in tek indeks birleşimi str ASCII önbelleği); `m_list_loop` iki backend birebir; 18/18 mutant (+3 bayat çapa onarıldı) |
| 4.4b-2d-3a sözlük | v2.2.140 | ✔ `Val.di`, `gen_dict_lit` (`vh` değer hedefi), `gen_empty_dict_lit`, `emit_dict_install_value_release`, `to_payload`/`from_payload`, `dict_probe`/`dict_contains`/`dict_get_inline` (`dict_inline` portu; wasm doğrudan çağrı), `gen_dict_get` (`KeyError` soğuk OLMAYAN dal; Zig `qbeJnz`), `dict_value_value`, `len(d)`, sözlük yerelleri/argüman/dönüş (`call_val_heap`); `m_dict` iki backend birebir; 17/17 mutant. Tuzak: yeni yardımcıda `jmp(cg, done)\n    label(cg, done)` yazmak eski `inl-done-jmp` çapasını 3 eşleşmeye çıkardı — etiket değişkenine farklı ad ver |
| 4.4b-2d-3b str `len`/indeks | v2.2.141 | ✔ `emit_str_len`, `gen_str_index` (`cop`/`ch` birleşik karşılaştırma), `normalize_neg_index` (liste ile ortak), `Val.fresh` (`always_fresh`: `retain_if_aliasing` atlar, `release_if_temporary` bırakır, tüketme denetimleri sayar), `enter_str_cache`/`exit_str_cache` (`sl_name`/`sl_len`/`sl_asc`; aday taraması `stmts_use(k = 3)`), `try_str_index_eq_char`; `m_str_index` iki backend birebir. Tuzak: Zig önbellek adaylarını HASH sırasıyla gezer — Nox birden çok yeni adayda `strcache:multi` ile düşer (kesin port ileride hash sırası gerektirir); yeni satır eski çapanın ÜST dizgesi olabilir (8 boşluklu `op2(cg, oob, …)` 4 boşluklu çapayı içerir) — değişken adını değiştir |
| 4.4b-2d-3c tüketen klonlar | v2.2.142 | ✔ `compute_consumed` (`prepare_calls`ta çağrı analizinden sonra; `init_consumed_for`/`func_consumed_for`/`class_consumed_for`), `param_move_site` (`MV` taşıma öğeleri; `ctx` sayaçla), `ctor_move_key`/`store_move_key`/`stmt_move_key`, `name_reassigned`, `body_has_early_exit`, `has_nested_fd` (birebir; `bodies_have_nested_def` try/with/lowlevel için muhafazakâr), `consume_args` + `release_temporary_args_except`, `Val.sa`; `m_consume` iki backend birebir. Bulgu (Zig, önceden var): parametreye `s = s + "…"` (yerinde str ekleme) yapan işlev çağrısı iki backend'de sızdırıyor — fikstürde `s = "z"` kullanıldı |
| 4.4b-2d-3d str metodları | v2.2.144 | ✔ `gen_str_method` (`gen_method_call`ta alıcı str ise ilk dal), `emit_cold_error` (`emitColdListError`; liste metodları da kullanacak), `STR_*` tabloları; `m_str_methods` iki backend birebir |
| 4.4b-2d-3e `d[k] = v` + `in` | v2.2.145 | ✔ `gen_index_assign` (`gen_stmt` assign `.index` dalı; liste tabanı `assign:list-index`), `gen_dict_assign`, `dict_set_scalar`, `gen_in`, `emit_value_eq` (str + skaler), `emit_list_find`; `m_dict_set_in` iki backend birebir |
| 4.4b-2d-3f `xs[i] = v` + liste metodları | v2.2.146 | ✔ `gen_list_assign`, `gen_list_method` (`gen_list_pop`/`gen_list_pop_at`/`gen_list_clear`/`gen_list_search`/`emit_list_count`), `gen_list_append_e` (ifade alan çekirdek; `insert`), `load_elem_at`, `list_elem_rel_ti`, `release_list_elem`, `list_kind_lit`; `elem_ti` artık `di` taşır; `m_list_ops` iki backend birebir |
| 4.4 turu: sözlük metodları + `del` + eşitlik + genel `print` | v2.2.147 | ✔ `gen_dict_method`/`gen_dict_get_like` (`box_scalar`, `gen_branch_for_target`, `emit_key_error` — `gen_dict_get` de bunu kullanır), `gen_del` (+ `list_remove_at_checked`, `pop(i)` de kullanır), `emit_value_eq` sınıf/liste dalı, `gen_print_general`/`gen_print_fragment`; `m_dict_methods`, `m_print_general` iki backend birebir. Korpus (`tests/golden/codegen_cases`) kalan `$main` nedenleri: `main:module-global` 314 (4.6), `main:async` 98 (4.7), `main:stmt-13` 46 (`try`, 4.5), `inline:heap-kind` 39, `for:non-range` 8 (`genForList`: `collectLocals` sırası + `unifyLoopVarLocals` gerekir) |
| 4.4 kalanlar turu: `for x in xs` + yapısal `print` | v2.2.148 | ✔ `collect_for_list_locals` (`lv_loop` yeni yerel alanı — `register_inline_site` ve `gen_main` de değiştirir/sıfırlar), `unify_loop_var_locals`, `alloc_local_slots` sıfırlaması `!lv_param`, `gen_for_list` (`hoist`), `gen_print_guarded`/`gen_print_line_raw`/`gen_print_frag_raw`/`gen_print_list`/`gen_print_dict`/`gen_print_class` (`cg.pcs`); `m_for_list`, `m_print_struct` iki backend birebir. Tuzak: yeni `lv_*` alanı eklerken tabloyu takas eden HER yeri (`register_inline_site`, `gen_main`, `lv_push`/`lv_add`/`lv_truncate`) güncelle |
| 4.4 son parça: yığın tipli satır içi açma | v2.2.149 | ✔ `IS` tam tipler (`p_ti`/`l_ti`/`r_ti`) + GG.19 inşa siteleri (`cs_*`), `cg.promo` ortak bütçe, `extern_ty` (extern skaler/str korunur), `find_ctor_move_site` yerel kipi + `mark_move_sites` (`cg.mv_sites`) + `cg.apm`, `retain_if_aliasing` taşıma dalı, `return_needs_retain` taze girdisi (`cg.rn_fresh`), `release_named_locals_except` yığın/arena atlaması; `m_inline_heap` birebir; 39 korpus dosyasında fark 0. Kalan: GG.16 (`stmtsSafeForParam`), kutulu/kapanış satır içi tipleri |
| 4.5 istisnalar | v2.2.150 | ✔ `gen_raise`, `gen_try` (`cg.catch_l`, `cg.fin`, `run_detached_finally`), `drain_finally`/`drain_finally_down_to` (`cg.loop_fin`), `emit_propagate_body` dispatch dalı, `collect_try_locals`, `except_class` (`from_import_of`); `bodies_have_nested_def` artık kesin (`has_nested_fd`); `m_try`, `m_try_uncaught` birebir. Kapsam dışı: `except:hierarchy` (Zig `descendant_class_ids` sırasız `StringHashMap` sırası — Zig tarafında sıralanırsa açılabilir, kullanıcı kararı), `with`, çıplak `raise` |
| `except Base:` zinciri | v2.2.151 | ✔ Zig `descendant_class_ids` sıralı (kullanıcı kararı; 37 snapshot yalnız `ceql` sırası), Nox `gen_try` zinciri + `sort_ints`; `m_except_hier` birebir |
| 4.6a modül globalleri + `obj.alan = v` | v2.2.159 | ✔ `collect_module_globals` (`free_top` = `idn_*` eksi `bnd_*`, `fre_*` serbest adlar, `promote_refs` geçişli, `extend_over_routers`, `ensure_ready` → `global:init-order`), `stmt_runs_in_global_init`, `cg.mp_*` (`main_plan`), `gen_global_read`/`gen_global_assign`/`gen_global_init_stmt`, `return_needs_retain` global dalı, `gen_attr_assign` + `narrow_store`; `cg.defined` += globals sentetikleri. Kapsam dışı: `global:boxed`, `call:global` |
| 4.7a eşzamansız `$main` | v2.2.160 | ✔ `gen_main_async` (`$main_body` + `$main` sürücüsü), `gen_spawn` (`cg.spawn_n`/`spawn_ok` — `spawn_before_main`, `expr_uses` k = 4), `gen_await`, `gen_channel_op`, `gen_generic_construct` (yalnız `Channel`), `emit_raise_cancelled`/`emit_cancel_woken_check`, `elem_val`; `is_spawn_rc`/`is_non_arc_handle`/`retain_non_arc`/`release_non_arc_if_temporary`/`destroy_non_arc_slot`; `check_async_crossing`/`cross_dyn`; `cg.conc` artık yalnız gerçekten paylaşım varken (plan_main'de sıfırlanır), `eq_dyn_risk` `gen_classes`ta erken globals toplamasıyla (`cg.mg_done`, `reset_module_globals`) daraltılır. Kapsam dışı: `async:globals`, `async:dyn-crossing`, `spawn:counter` |
| 4.7b async + globaller | v2.2.161 | ✔ `async_globals_kind` (`assigns_name`/`func_binds_name`/`stmts_bind_name`; `cg.agk` 0 none / 1 shared), `gen_main_stmts` (`gen_main` ile ortak), `gen_pool_globals_wrapper`, `$main` `nox_pool_main_init(3)`/ginit sembolleri, `cg.spawn_seen` (`idn_expr` sayar) ile `spawn_n` başlangıcı; `gen_classes`ta `eq_dyn_risk` globals varken de daraltılır. Kapsam dışı: `async:global-str-routed`, `async:global-slot`, `async:global-heap` |
| 4.6b globals sentetikleri | v2.2.162 | ✔ Zig `module_globals` → `StringArrayHashMap` (kullanıcı kararı); deinit TERS bildirim sırası (`mn_dyn_handle_fields` `__del__` bağımlılığı); 19 snapshot yalnız sıra. Nox `gen_nox_init_globals`/`gen_nox_globals_alloc`/`gen_nox_deinit_globals` (`gen_globals_items`: her biri kendi anlık görüntüsüyle, `cg_module`da `$main`den sonra), `reset_fn_state`, `gen_gis` (blok parametreli dilim deyimi), `cg.in_gi` (`emit_propagate_body` `void` dalı), `default_ret` (`func_header_start` artık QBE'de de `ret_qt` yazar), `cg.agk_ok` kapısı (`globals:async-share`) |
| 4.6c üst düzey işlev gövdeleri | v2.2.163 | ✔ `gen_function`/`gen_functions` (`$main`den sonra, işlev başına anlık görüntü), `gen_fn_return`, `release_all_locals_except`, `register_local_stack_slots_ps` (`cur_ps` + `class_params`), `cg.in_fn`/`fn_rti`/`prop_exc`, `reset_fn_state` artık yığın/arena siteleri + döngü/sınır/önbellek yığınlarını da sıfırlar (yarıda kalan işlevin durumu sızıyordu). Kapsam dışı: `fn:async`, `fn:decorated`, `fn:nested-def`, `fn:defer`, `fn:borrowed-alias`, işlev içi `spawn` |
| 4.6d metod gövdeleri | v2.2.164 | ✔ `gen_fn_body(fd, cls)` (işlev + metod; `self` sınıf tipli ilk parametre, `<Sınıf>_<metod>`), `gen_functions` önce sınıf metodlarını üretir (düz enumlar hariç), `has_self_field_decl` GG.12 kapısı (`method:borrowed-field`). `cg_regress` `--expect` kalıpları düzeltildi (ortası yıldız desteklenmez) |
| 4.6e tüketen klonlar | v2.2.165 | ✔ `gen_fn_body(..., clone)` (`_c`, `cg.apm` taşıma siteleri `param_move_site`ten, tüketilen parametre sahipli), `gen_clones`/`gen_method_clones`/`try_clone` (gereken klon = `cg.defined`te `_c`), `cg.in_clone` (klonda `__init__` klonu seçilmez) |
| tur A | v2.2.166 | ✔ alan okuma (dict/görev/kanal), `gen_int_float`/`gen_parse_or_raise`, `extern_ty` (list/dict/sınıf; dönüş `val_of_ti`), dekoratör kısıtı kalktı, `cg.lv_bf` + `mark_borrowed_field`/`self_field_eligible`/`mark_borrowed_alias`/`alias_eligible` (`name_unsafe`, `field_reassigned`, `name_reassigned_after`, `vd_count`, `name_returned_bare`, `sub_bodies`); yerel atama + `try_str_append` Zig koşullarıyla hizalı |
| tur B | v2.2.167 | ✔ Zig `closure_infos.captures` ada göre sıralı (26 snapshot yalnız sıra); Nox `CS` kuyruğu (`cg.clo_q`/`clo_done`), `build_closure_value` (yakalamalar ada göre sıralanır), `gen_nested_def`, `gen_defer` + `setup_defer`/`drain_defer` (`cg.defer_dl`), `gen_closure_func`/`gen_closure_release`/`gen_closures`, `gen_closure_call`, `inl_call` (defer gövdesi), `cg.cur_path`; `collect_local_stmt` iç içe `def`/`defer`; kapanış tipli yerel/dönüş; `async def` kısıtı kalktı; `lambda_body_rewritten` kapsam dışı kapısı |
| tur C | v2.2.168 | ✔ `gen_slice`; `None` karşılaştırması; kutulu Optional: `cg.nu` (`narrowed_unbox`), `detect_nb`/`collect_nb`/`nu_push`/`nu_pop`/`gen_narrowed_stmts` (if/elif/else/while/and-or/üçlü), `returns_unboxed_scalar`, `gen_expr_target_list` kutulama; sabit genişlik: `FIK_SIGNED`, `widen_fixed`, `emit_checked_fixed_bin` (+`emit_mul64_check`), `emit_overflow_trap`, `gen_narrowing_cast`, `gen_checked_shift`, `cmp_mnemonic_s`, `emit_zero_divisor_check`; `compute_spawn_bases` (`stmt_uses` k=5 sayım + `sp_bad`), `gen_ternary`/`tern_branch`, liste `+`/`*`, `gen_fn_value` (+`fnval_static` verisi), `gen_super_call`, `__nox_str_chars`/`__nox_flat`; `pool_str` UTF-8; LLVM `$main` declare'leri `[mdl_lo, mdl_hi)` (işlevler önce) |
| tur D | v2.2.169 | ✔ `classify_shared` (`shared_globals_kind`, `crossing_safe`, `cross_root`/`cross_func`, `dyn_safe_class`/`dyn_safe_type`, `make_all_classes_dyn`, `dyn_slot_global`, `share_safe_class`, `assigns_attr_oi`, `list_elem_shape`, `init_is_fresh`, `is_routed_list`/`is_routed_str_dict`/`is_shared_safe_dict`, `RWk` yürüyücüsü + `rw_param_ro` not defteri) -> `cg.sg_*`; `sg_dyn` (liste kilidi / kapanış / yuva / dinamik sınıf / yayımlama kökü) kapsam dışı; `gen_slist_*`/`gen_sstr_*` + `routed_list_gi`/`routed_dict_gi`, `gen_dict_get_owned`, `emit_publish_value`/`emit_publish_crossing`/`emit_publish_dict_value`, `gen_mark_shared`, sahipli `gen_print_dict`, `$X_eq` `nox_obj_lock_pair`; `agk` 2 = `pinned` |
| tur E | v2.2.170 | ✔ dinamik bariyerler: `is_dyn_class`/`is_barrier_field`, `emit_shared_flag`/`emit_cond_call1`, `emit_owned_field_load`/`emit_barrier_field_store` (alan okuma/yazma, `@packed` hizasız), `gen_publish_functions` (ad sıralı; Zig de sıralı — 10 snapshot yalnız sıra), `gen_slot_read`/`gen_slot_store` + `emit_gslot_*` (yuva kilidi), init yayımlama (`sg_dpub`), kapanış yakalama yayımlama, liste blok kilitleri (`list_heap_elems`, `load_list_len` atomik, `finish_list_index_locked`, `for` yeniden doğrulama, `append` tutan/yuva kilidi + `emit_publish_elem_if_shared`, `snapshot_read`/`release_snap`: `in`/`==`/dilim/birleştirme/tekrar/yazdırma, `_eq_raw` sarmalayıcı); `sg_ok` sonrası `cg.conc = False`, `async:dyn-barrier` kapısı kalktı; `gen_construct_args` (generic sınıf kurucusu), işlev tipli alan çağrısı |
| tur F | v2.2.171 | ✔ kavramalar (`CST`, `gen_comp_clauses`/`gen_comp_for`/`gen_comp_leaf`, `comp_bind` — yerel girdisi geçici değiştirilir/eklenir), `gen_nox_hash`/`emit_inline_int_hash`, `gen_bind_method` + `gen_bound_trampolines` (`bm_cls`/`bm_m`), `gen_user_call_args` (`f[int](x)`), `gen_task_local_new`/`gen_task_local_op` (+ `call_val_heap`/yerel TaskLocal), `MC`/`enter_mut`/`exit_mut`/`abort_mut`/`finish_mut` (`cg.cu_on` soğuk hata yolu), `gen_list_assign`/`gen_del` kilitli, `Val.fs` + indeks çağrılanı |
| tur G | v2.2.172 | ✔ `gen_reflect_templates` (`reflect_template_ok`: dekoratör yok + `REFLECT_META_NAMES` anılmıyor; `rf_header`/`rf_arg_slot`/`rf_kind`/`gen_reflect_field_getter`/`gen_reflect_arg_typed`, `emit_empty_data_words`), `gen_fnval_trampolines` (`ck.fn_used_val`, `sym_str`), `stmt_rewritten` artık `rw_stmt`i saymaz (`apply_call_expansions_run` AST'ye uygular), kilitli `sort`/`pop()` |
| tur H | v2.2.173 | ✔ `emit_decorator_tables` (`ck.dec_*`), `intern_pinned_const`, `emit_data_words` (QBE/LLVM), handler zinciri (`gen_fn_value`), `gen_reflect_meta` (`reflect_uses_meta`: `REFLECT_META_NAMES` modülde anılıyorsa; `gen_meta_word_getter`/`gen_meta_pair_getter`); denetleyicide `fimp_name` ile handler biçimi; `cg-diff` veri tanımlarında `$strN` normalleştirmesi |
| tur I | v2.2.174 | ✔ `gen_spawn_wrappers` (`cg.spw_*`, `Snap.spw`; büyük numara önce), `inline_ty` kapanış, `gen_list_lit_hint` (kapanış/sözlük elemanı, `[None]` üreteç hücresi, iç içe boş — `literal_has_empty_exact`, `ti_of_eh`), `gen_reflect_builtin` (`REFLECT_FIXED_*`/`REFLECT_META_STR`), çağrı olmayan ifade deyimi, `@ffi.callback`: `ext_cb_info`, çağrı sitesi (`rel_e`), `gen_cb_trampolines` (`ck.cb_targets`), `gen_clo_trampolines` (`uses_ffi_cb_handles`, ad sıralı), `emit_default_return`; `ffi_box`; derin eşitlik `gen_binary` (`class_eq_inline_ok`/`gen_class_eq_inline`/`any_user_eq`); `sizeof`/`alignof`/`offsetof` (`resolve_simple_name`); alan okuması türden bağımsız |
| tur J | v2.2.175 | ✔ `lowlevel` (`ar_hs`/`ar_el`, `scan_stack_sites`, `LL_ARENA`, `drain_arenas*`, `gen_ptr_builtin`, `detach`/`adopt`), `with` (`gen_try_core` + `gen_with_exit`), iç içe kapanış (`CS.rank`/`seq`, Zig LIFO sırası), düz enum metodları (`__nox_flat`), görev/kanal/iş parçacığı metodları, `gen_spawn_call` (`nox.thread.start`), `gen_pool_run`/`gen_pool_wrappers`, `gen_http_serve`/`gen_http_serve_wrappers`/`gen_http_multicore`/`gen_http_mc_workers`, kilitli liste metodları (`enter_mut`/`finish_mut`), `call_eval_order`, GG.16 `try_cross_call_stack_slots`, `call_ret_val`, `print_acc` (`sink_*`), `Val.ss` (= Zig `is_stack_slot`); denetleyici lambda `rw_stmt` |
| 4.11a/b | v2.2.176 | ✔ kip 0 kapısı (`note_items`) kaldırıldı; `set_sec`/`SEC_*` bölüm anahtarları + `ch_off`/`ch_key`/`ch_sn`/`ch_fn` parça kayıtları, `reorder_items` (kararlı sıralama), `renumber_syms` (parça üretim aralığıyla `$strN`/`$fmt_litN`), `reg_key`/`reg_min` + `stable_perm`/`sort_queues` (liste/eşitlik/bağlı metod kuyrukları, `fnv`, LLVM `decl_key`), `map_live_sorted` (fnval/cb trampolinleri ada göre; Zig `generateModuleWithMetaSinkSplit` girişinde de sıralı), kapanış kuyruğu tekilleştirilmez; `scripts/cg_e2e.py` uçtan uca kapı |
| 4.9a | v2.2.177 | ✔ `cg.lib_mode`/`lib_split`/`habi` (köprü bayrakları 2/4/8), `gen_main` kütüphane başlıkları + `$nox_lib_fini` + `gen_embed_bind`, `gen_lib_async_entry`, lib `$main`de QBE `ret_qt = QT_W` (Zig `current_ret_qtype`), `emit_propagate_body` `$main` dalı `default_ret`; `gen_thread_start_os`/`gen_thread_wrappers` (`thw_*`, `th_*`/`thb_*` sayaç tabanları, kapanışta `th_ok=False`), M:N dışı `gen_http_multicore`; cg-diff `--lib`/`--lib-split`/`--host-abi`; `scripts/selfhost_fixpoint.sh` (stage-2 == stage-1) |
| 4.9b | v2.2.178 | ✔ `HX` + `gen_host_abi` (`gen_host_module_entry`, `gen_host_export`, `gen_host_async_export`, `gen_host_class_stubs`, `host_guard_outer/body_header`, `host_ctx_check`), `collect_host_exports` (`host_sig` = `ck.fmap/fps/fpar/fret`, `host_kind_of` tip etiketleri, `host_param_classes` sıralı torunlar, `host_containerish`, `host_export_name`), `hck`/`host_checked_int`, `emit_trap_call` `--host-abi`de `emit_propagate_body`; köprü `nox_cg_set_input` (`G_IN`: modül adı + kullanıcı deyim sayısı), `EmitOptions.host_user_stmts` |
| 4.10a | v2.2.179 | ✔ `cg.dbg`/`dbg_path`, `parse_cg_input` (`H`/`G` satırları), `qbe_escape_str`, `stmt_dbgloc` (5 deyim döngüsü), `for` hoist / `defer` / `with` çıkışı sentetik `dbgloc`; denetleyici: lambda `pending` satırı 0, üreteç `pk_if` `g.line` |
| 4.10b | v2.2.180 | ✔ `cg.triple` (`T` giriş satırı), LLVM `target triple` ilk satır, `cfg:mobile` kapısı kaldırıldı; cg-diff `--target` |
| 4.10c | v2.2.181 | ✔ `is_wasm`/`is_wasm_threads` (LLVM + üçlü), `WASM_ABI_NAMES/SIGS` (şablon, `gen_selfhost_parser.wasm_abi_literals`), `wasm_entry` (ikili arama), `wasm_arg_text`/`wasm_call_line`, `call`/`call_variadic`/`ll_ensure_declared`/`ll_operand` uyarlaması, `wasm_word_struct`/`wasm_word_line` (vtable/veri/fnval), atomik geri dönüş, `emit_pending_query`/karma/ayırma/bırakma/globals/`$main` havuzu kapıları, freestanding `runtimeInitSymbol`; cg-diff `--freestanding` |
| eko | v2.2.182 | ✔ `emit_propagate_body` (işlev dalı): `prop_exc` boşaltma sırasında geçici temizlenir; `gen_functions` sonu üretim sırası kuyruklar → pool → klonlar → mc işçileri; `scripts/cg_eco.sh` |
| 4.12 | v2.2.183 | ✔ Zig üretim sırası (`gen_class_items`/`gen_class_methods`, `gen_functions_tail`, `$main` işlevlerden sonra + `reset_fn_state`), `mdl_*` kaldırıldı; `decl_index`/`decl_add`/`decl_touch`, `def_has`, `alloca_m`/`alloca_nt`/`tmp_num`, `sym_of`/`sym_txt`, `reserved_has`, `module_uses` önbelleği, `begin_cold`/`stash_cold` arabellek değişimi (`COLD_SWAP`), `mangle_non_ascii` sembol tablosu kısa yolu; `cg-diff ir --time` |
| 4.13 | v2.2.184 | ✔ `noxc-nightly` varsayılan `--codegen nox` (`g_codegen_explicit`; açık bayrak yoksa kod üreteci denetleyiciyi izler, `--checker zig` → Zig), `selfhost-info` etkin denetleyici/kod üreteci — **Aşama 4 tamam** |
| sıradaki | — | Aşama 5 (sürücü Nox'ta), Aşama 6 (sabit nokta/bootstrap), ardından Zig ön yüzünün emekliye ayrılması (kullanıcı, ayrı karar) |
| 4.3c | — | sıradaki: indeks/dilim (`genIndex`, `genStrIndex`, sınır elemesi, satır taşıma), `in`, Optional daraltma (`narrowed_unbox`, `top_guards`), `T | None` eşitliği (`genOptionalEq`/`genNullSafeEq`), sınıf `==` siteleri (`genClassEqInline`) |

## Mimari (4.0'da kurulan)

- **Nox tarafı:** `selfhost/codegen.nox.in` (şablon; `scripts/gen_selfhost_parser.py` → `selfhost/codegen.nox`; `selfhost/selfhost.nox` `import codegen`). Giriş `nox_cg_emit(mode, body_start, body_len, flags)`,
  metin `nox_cg_text(0 = IR | 1 = why)` + `nox_cg_out_buffer()`. Durum `Cg` (çıktı `list[u8]`, geçici/etiket sayaçları, `string_data`/`fmt_data` havuzu, LLVM declare listesi).
- **K1:** üreteç `ck_current()` (typecheck'in `CG`'si) + `loaded_ast()` (denetim SONRASI AST) okur; önkoşul aynı çalışma zamanında `selfhost_ck_bridge.analyzeNox` başarısı.
  Denetleyici yeniden yazımları (`ck.rw_*`) taşıyan düğüm 4.0'da kapsam dışıdır (`rw:expr`/`rw:stmt`) — Zig codegen bunları köprü meta'sı üzerinden görür; Nox tarafı
  her `rw_*` türünü kendi dilimi geldikçe doğrudan uygulamalı.
- **Zig tarafı:** `compiler/selfhost_cg_bridge.zig` (`emit(a, nrt, flat, .module|.per_fn, EmitOptions)`), `compiler/selfhost_cg_diff.zig` (IR ayrıştırma, `$strN`/`$fmt_litN`
  normalleştirme, `compareFns`/`compareModule`, `selftest`), `compiler/main.zig` (`--codegen`, build yolu, `cmdCgDiff`, ortak `writeExplainRecords`/`zigExplainText`).
- **Kipler:** 0 = modül (tam IR ya da durum 2 + tek why; build yolu modülü BÜTÜNÜYLE Zig'e düşürür ve not basar); 1 = işlev düzeyi (üretilebilen işlevler + why satırları).
  4.0'da kip 0 HER ZAMAN kapsam dışıdır (`item:module-synthetics`: dispatch tabloları vb. Nox'ta yok) — eksik IR asla üretime gitmez.
- **`EmitOptions` bayrakları** (`optFlags`): 1 `-g`, 2 kütüphane, 4 `lib_split`, 8 `--host-abi`, 16 LLVM üçlüsü — hepsi 4.0'da `opt:N` kapsam dışı.

## 4.0'da Nox'ta üretilenler (Zig ile işlev düzeyinde birebir, iki backend)

- Sabit biçim başlığı (17 `$fmt_*`, LLVM'de `@nox_ascii_chars`), veri bölümü (`string_data` pinned başlık + `fmt_data`), LLVM kuyruğu (declare flush + `!0..!7`).
- Dikiş alt kümesi: `func_header_start/param/end`, `label`, `jmp`, `jnz`, `ret`, `func_end`, `op2imm` (ceq/cne w/l, add/sub), `call`, `call_variadic`, `ll_ensure_declared`,
  `ll_operand` (`$sym` → `ptrtoint`, `d_` ondalık). Wasm çağrı uyarlaması, dolaylı çağrı, alloca/hoist yolu YOK (4.1/4.10).
- `$main` eşzamanlı yolu (`genMain`): çalışma zamanı kurulum/söküm, dispatch kaydı, gevşek `expr_stmt` deyimleri; `print(<str|int değişmezi>)` hızlı yolu (str: boş-işaretçi korumalı,
  QBE `nox_print_str`+newline / M:N'de `nox_println_str`).
- `moduleUsesAsync` / `moduleUsesMulticorePool` TAM portu (`expr_uses`/`stmt_uses`, k = 0/1; `mn_qbe` hesabı Zig'in aynısı).

## Araçlar

- `noxc-nightly cg-diff ir [--backend qbe|llvm] [--per-fn] [--summary|--list] [--why] [--dump-dir D] [--limit N] <dosya...>` — referans: Zig checker + Zig codegen.
- `cg-diff snap --per-fn <fixture...>` — referans: `tests/golden/ir_snapshots/<dizin>/<ad>.ssa` (`codegen_ir_diff_test.zig` ile aynı yükleyici, QBE).
- `cg-diff explain <dosya...>` — referans `noxc explain` metni; Nox tarafı 4.4'e dek `unsupported` (`explain:ownership-4.4`).
- `sh scripts/cg_regress.sh [--quick]` — tüm işler paralel; kapı `diff=0 nox_err=0` (+ `--per-fn`: `fn_diff=0 fn_extra=0 header_diff=0 decl_diff=0`); `main m <bk>`: her `m_*.nox`
  için `$main` üretilip eşleşmeli, `main u <bk>`: `u_*.nox` kapsam dışı kalmalı. `CG_STRICT=1` `unsupported>0`ı da hata yapar (4.11'den sonra varsayılan).
- Fixture: `tests/fixtures/cg_main/` (`m_*` = 4.0 kapısı, `u_*` = kapsam dışı kalması gerekenler), `tests/fixtures/cg_class/` (4.2 sınıf kapısı).
- 4.2: `cg-diff --per-fn` adlandırılmış `data` tanımlarını da karşılaştırır (`data_diff`; `$strN`/`$fmt_litN` hariç). `--expect <kalıp>` (tam ad, `*sonek`, `önek*`;
  tekrarlanabilir): kalıba uyan Zig işlev/verisi Nox'ta yoksa `missing`. `cg_regress.sh`: `main m` = `--expect main` + `missing=0`, `main u` = `missing`=dosya sayısı,
  `class <bk>` = `CLASS_EXPECT` kalıpları + `missing=0` (her dilim kalıp ekler). `cg_mutate.py`: mutant yalnız TÜM özet satırları tabanla birebir aynıysa
  "kaçtı" (üretilen işlev sayısındaki düşüş de yakalanır); kalıp argümanları glob'lanmaz (yalnız `tests/` yolları).
- Mutasyon turu: `python3 scripts/cg_mutate.py [--jobs N] [--only a,b] [--opt -O0] [--slow-link] [--keep]`; mutantlar + kapılar `scripts/cg_mutants.py`
  (her dilim EKLER, eskiler kalır). Depoya dokunmaz; taban önce yeşil olmalı. v2.2.123 hızlandırması (ölçüm: 60 mutant ~19 dk -> 4,5 dk (267 sn)):
  eski yolda mutant başına `zig build nightly -Dnightly-obj` 13 sn sürüyordu ve 12 sn'si `compiler/main.zig`in (tüm Zig derleyicisi) YENİDEN derlenmesiydi
  (nesne derleme adımının girdisi -> önbellek ıskası); üstüne SIRALIYDI (grafik depo içine ortak `.o` yazar). Şimdi taban bir kez `zig build` ile bağlanır,
  `--verbose-link` satırından `noxc-nightly_zcu.o` + `noxrt-nightly.o` kopyalanır, her mutant `zig cc -o … mutant.o zcu.o noxrt.o` ile ~0.3 sn'de, PARALEL
  bağlanır. Mutant nesneleri `NOX_CLANG_EXTRA=-O0` ile derlenir (`clang -O2` 26 sn'lik nesne süresinin 22.6 sn'siydi; -O0 6.6 sn; kapı sonucu ve süresi
  aynı). Kapı komutlarının hepsi ~3 sn. `--slow-link` eski yol (hızlı bağlama kurulamazsa, ör. Zig bağlama satırı biçimi değişirse).

## Tuzaklar / dersler

- En küçük program ~4100 satır IR (prelude Exception hiyerarşisi + dispatch + `List_str_release`); `noxc build` yükleyicisi her modüle ~85 prelude/stdlib işlevi + 20 `extern def`
  ekler — "modülde işlev var" kapsam dışı sayılırsa hiçbir şey üretilemez; Zig'in yaptığı gibi yalnız async/havuz taraması yapılmalı.
- Aynı `extern def` birleşik selfhost modülünde iki kez bildirilemez (`DuplicateDefinition`): `nox_u8list_extend_from_str` formatter'dan içe aktarılır.
- `Exception` alt sınıfı kurucusu ileti ister: `CgUnsupported(why)`.
- LLVM'de `printf` ilk çağrı sitesinin imzasıyla bir kez declare edilir (`declare void @printf(i64)`; sonraki variadic çağrılar yeniden declare etmez) — Zig'in aynısı, korunmalı.
- Her `print(str)` kendi `"None"` `$fmt_litN`ını üretir (interning yok) — sayı modül geneli olduğundan işlev düzeyinde içerik normalleştirmesi şart.

## 4.1a'da kurulanlar (v2.2.121)

- Nox dikişi tam: `op1`/`op2`/`op2imm` (LLVM `cmpSpecFor` 26 girdi + `arithOpFor`), `load`/`store` (+`_l`, `_imm_l`, atomik `_atomic_l`, dar `load_narrow`/`store_narrow`,
  hizasız/volatile `load_special`/`store_special`), `atomic_rc` (QBE load/op/store ya da M:N `$nox_atomic_rc_*`, LLVM `atomicrmw acq_rel`), `alloc` (taşıma),
  `phi`, `jnz_cold`/`jnz_l`, fence'ler, TBAA eki (`mem_tag`), LLVM alloca kaydı (`ll_operand`'da talep üzerine `ptrtoint`, `ll_addr` = `resolveAddrPtr`).
- Taşıma/soğuk blok: Zig `flushHoistedAllocs` döndürmesinin yerine işlev gövdesi ayrı arabelleğe yazılır (`func_header_end` → `fn_saved`), `func_end` taşınanlar + gövdeyi ekler.
  `begin_cold`/`stash_cold` gövde arabelleğine göreli konum kullanır (Zig mutlak; aynı metin).
- Wasm dalları (`isWasm`: düz atomik, imza uyarlaması) `seam:wasm-*` kapsam dışı — 4.10.
- `cg-diff seam [işlem] [tohum]`: aynı LCG/seçim sırası iki tarafta (`selfhost_cg_diff.seamZig` ↔ `nox_cg_seam`); kapsam dışı işlemler `<UNSUP>` (hata paritesi).
  Üreteç değişirse İKİ tarafı birlikte değiştir.

## 4.1b'de kurulanlar (v2.2.122) ve bilinçli olarak sonraya kalanlar

- Nox `Val` (metin, qtype, yığın türü, sabit genişlik) + `gen_expr`/`gen_unary`/`gen_binary`/`convert`/`emit_bin`/`cmp_mnemonic`/`gen_floor_div`/`gen_mod`
  (+ `adjustModSign`)/float `pow`/`gen_print`; `cur_label` (`current_label`, phi öncelleri).
- Kapsam dışı (why): `expr:zerodiv-check`, `expr:int-pow-check`, `expr:shift-check` (istisna nesnesi kurar → 4.5), `expr:str-chain`/`expr:heap-binop`
  (str birleştirme/karşılaştırma, f-string → 4.3/4.4), `expr:none-cmp`, `expr:in`, `expr:index`, `float` değişmezi (Zig `d_{d}` = üssüz en kısa ondalık;
  Nox `str(float)` Python repr'dir — `e` içermeyen ve `.0` sonu kırpılan biçim eşleşir, ama bitlerden float elde etme + üs durumları 4.3'te taşınmalı).
- Planın 4.1 "codegen.zig çekirdeği" maddeleri ihtiyaç anına kaydırıldı: `mod_cache` yerel değişken ister (4.3), `mangleNonAsciiSymbols` yalnız kip 0 çıktısında (4.6),
  sayaç sıfırlama noktaları her işlev üreticisiyle birlikte gelir.
- `cg_mutate.py` kapısı artık `m_*` dosyalarının HER birinde `$main` üretilmesini de şart koşar (Nox'u kapsam dışına düşüren mutant yakalanır).

## 4.2a'da kurulanlar (v2.2.123)

- Tip temsili: `TI` (`TypeInfo`), `EH` (`ElemHeapInfo`, `nested` = `Cg.ehs` indeksi), `DI` (`DictInfo`), `FS` (`FuncSigInfo`), `CI` (`ClassInfo` alt kümesi);
  `HK_*` (`HeapKind`), depolama tipleri `QT_B/SB/H/SH`, `FIK_NAMES/BYTES` (`FixedIntKind`). Sınıf tablosu `cis` + `ci_map` (Map2, anahtar SymbolId).
- Girdiler: `resolved_bases` = `ck.cls_base`, jenerik şablon adları = `ck.gcls`, `extra_classes` = `ck.inst_cds`, `from_imports` = `ck.fimp`.
- Sıra: kayıt + release/vtable `$main`den önce, release/ad dispatch sınıflardan sonra, `List_*_release` kuyruğu `$main`den sonra sondan tüketilir (Zig'in aynısı).
- Öğe düzeyi geri alma: `Snap`/`restore`/`run_item` (kip 1'de kapsam dışı öğe silinir, why yazılır, sembolü LLVM declare hesabında tanımlı sayılır).
- `mn_qbe` artık modül başında (`async or multicore`) belirlenir: sınıf release'leri de M:N atomik çağrılarını kullanır.
- Ertelenen (why): `type:generic-class` (`Box[int]` alan tipi), `type:qualified`, `class:mixin`, LLVM `seam:indirect-call` (kapanış alanı release'i; LLVM'de
  geniş korpusta 45 işlev), `trace`/`gc_free`/`eq` ve dispatch'leri (4.2b/c). Metod imzaları, `init_params`, `simple_init` kurucu/metod dilimiyle (4.3/4.4).

## Tuzaklar (4.2a)

- `{{NONE}}` yalnız `opt(str)`/`opt(slice)` içindir; `opt(node)` alanlarında (ör. `Assign.ann`) "yok" = `-1`. Yanlış karşılaştırma `a.n[-1]` okur (son eleman!).
- `typecheck.sym_to_str`/`sym_lit` bayt = karakter varsayar; ASCII dışı adlar çift kodlanır. Codegen `sym_str`/`str_sym` (UTF-8 çözme/kodlama) kullanır.
- LLVM `declare`: Nox'un çağırdığı ama Zig'in TANIMLADIĞI sembol (henüz üretilmeyen `__del__` metodu, geri alınan öğe) `defined`e önceden eklenmeli.
- LLVM `printf` declare imzası ilk çağrı sitesinden: Nox'un üretmediği bir metot gövdesinde `print` varsa `$main`in imzası farklı çıkar (metot gövdeleri
  4.4'e dek fixture'larda `print` kullanmamalı).
- zsh'ta `E="--expect a --expect b"; cmd $E` tek argüman geçer; kapı komutlarını `bash` dizisiyle ya da betik üzerinden çalıştır.

## 4.2c'da kurulanlar (v2.2.125) ve bilinçli olarak sonraya kalanlar

- `user_eq` (CI): `__eq__(self, other: <Sınıf>) -> bool` imzası yalnız `__eq__` için çözülür (`user_eq_sig`), tabandan miras alınır; düz sınıfta `$Sahip___eq__`
  doğrudan çağrılır (LLVM declare hesabında önceden tanımlı sayılır), kalıtımlıda vtable yuvasından dolaylı çağrı.
- Eşitlik kuyrukları `$main`den sonra, `List_*_release` kuyruğundan sonra; Zig gibi önce ÇEK sonra ÜRET (üretim kuyruğa yeni öğe ekleyebilir).
- `eq_dyn_risk`: async ve havuzsuz modülde eşitlik öğeleri kapsam dışı (`eq:dyn-share`; geniş korpusta 1545 öğe) — Zig'in paylaşımlı kilit kümelerini
  belirleyen analiz (`sharedGlobalsKind`/`crossingSafe`/`makeAllClassesDyn`) 4.6/4.7'de taşınınca kalkar. `classeq` kapısı bu yüzden `k_async` ve `u_*`
  dosyalarını içermez (`k_[!a]*`).
- `genNullSafeEq`/`genClassEqInline`/`anyClassHasUserEq` `==` ifade sitelerine aittir (4.3).
- LLVM dikişi: dolaylı çağrı `inttoptr` (callee temp argüman `ptrtoint`lerinden önce); `call_variadic`in dolaylı dalı Zig'de de kullanılmadığı için `why` kalır.

## 4.3a'da kurulanlar (v2.2.126) ve bulgular

- Üst düzey `var_decl` YALNIZ bir işlev/metod gövdesinden (ya da terfi etmiş bir globalin ilk değerinden, geçişli) serbest ad olarak okunursa modül globalidir
  (`registration.collectModuleGlobals`); aksi halde sıradan `$main` yerelidir. Nox muhafazakâr üst küme kullanır: bir işlev/metod gövdesi adı ANIYORSA
  (`expr_uses` k = 2, UTF-8 bayt karşılaştırması) `$main` kapsam dışı (`main:module-global`). Kesin port 4.6. Fixture adları prelude yerelleriyle
  çakışmayacak biçimde seçilir (`qq_*`, `zz_*`).
- `genMain` sırası: `collectLocals` (başlıktan önce) -> başlık + çalışma zamanı kurulumu + dispatch kaydı -> `allocLocalSlots` (`w` `alloc4 4`, diğer `alloc8 8`;
  skaler yuva sıfırlanmaz) -> deyimler -> `releaseAllLocals` (skalerde boş). Yeniden bildirilen adın SONUNCU kaydı geçerlidir (`vars.put`).
- `mod_cache`: anahtar `slot#bölen`; isabet varsa işlenenler hiç üretilmez. `if` öncesi tüm dallarda yeniden atanan adlar geçersiz, her dal anlık görüntü
  içinde; döngüde önce gövdede yeniden atananlar geçersiz, SONRA anlık görüntü (sıra kritik). `for` değişkeni ayrıca geçersiz kılınır.
- `float` değişmezi: AST IEEE bitlerini tutar (`parser.float_bits`); Nox `str(float)` (en kısa gidiş-dönüş, üslü olabilir) -> Zig `{d}` (üssüz).
- Dikkat (4.4): `releaseAllLocals` Zig'de `vars` HASH sırasıyla gezer — yığın yerellerinin bırakılma sırası hash sırasına bağlı; port edilirken aynı sıra üretilmeli.
- Kapsam dışı (why): `local:heap`, `local:fixed-int`, `for:non-range`, `for:dyn-step`, `expr:ident-nonlocal`, `assign:target`, `main:module-global`.

## 4.3b bulguları (v2.2.127)

- `Value.is_pinned` gerekliydi: `str(<değişmez>)` aynı (sabitlenmiş) değeri döndürür; `releaseIfTemporary` ifade geçici olsa da pinned değeri ATLAR (Nox `Val.pinned`).
- `print` (tek argüman) `genPrint`ten sonra argümana `releaseIfTemporary` uygular.
- `genBinary` sırası: f-string zinciri -> `mod_cache` -> and/or -> `None` karşılaştırması -> `in` -> işlenenler -> `opt_eq` -> str eşitlik (sağdaki değişmez önce
  denenir) -> sınıf/liste/sözlük eşitlik -> str `+` -> str sıralama -> `str * n` -> liste birleştirme ...

## Sıradaki (4.3c) başlangıç notu

- İndeks/dilim ve `in` liste/str/dict değerleri ister: str yerelleri 4.4'e bağlı olduğundan kapı değişmezler/ifadeler üzerinden kurulmalı ya da 4.4b
  (yığın yerelleri retain/release) önce alınmalı — sıra kararı dilim başında.
- `==` siteleri: `genNullSafeEq`, `genOptionalEq`, `genClassEqInline` (`anyClassHasUserEq` istisna denetimi 4.5'e bağlı).
