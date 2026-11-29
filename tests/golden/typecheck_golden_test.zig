//! Tip denetleyici golden testleri: `tests/golden/typecheck_cases/*.nox`
//! kaynaklarını denetleyip sonucu (`OK` ya da `ERROR <kod>: <mesaj>`)
//! `*.expected` ile karşılaştırır. AGENTS.md İlke #7.

const std = @import("std");
const nox = @import("nox");

/// Mesaj metni değiştiğinde `.expected` dosyalarını suite çıktısından yeniden üretmek için: uyuşmazlıkta eski/yeni içeriği
/// işaretli olarak stderr'e yazar (bkz. scripts/regen_expected.py). Test yine başarısız olur.
fn expectOutput(expected: []const u8, actual: []const u8) !void {
    if (!std.mem.eql(u8, expected, actual)) {
        std.debug.print("@@REGEN-BEGIN@@\n{s}@@REGEN-NEW@@\n{s}@@REGEN-END@@\n", .{ expected, actual });
    }
    try std.testing.expectEqualStrings(expected, actual);
}

/// v1.30.0: `expectGolden`in AYNISI, AMA `Checker.backend`i `.llvm`
/// olarak AYARLAR — `isSpawnParamSafeType`nin `list`/`dict`/`class`ı
/// spawn-parametresi olarak yalnızca `.llvm` (`--release`) altında
/// İZİN VERMESİ yüzünden (bkz. `checker.zig`nin `isSpawnParamSafeType`
/// belge notu), spawn-paylaşımlı mutasyon kontrolünün fixture'ları
/// (`err_spawn_shared_*`/`ok_spawn_shared_*`) BU backend'i GEREKTİRİR —
/// `.qbe`de (varsayılan `check()` yolu) bu tipler zaten `isSpawnParamSafeType`
/// TARAFINDAN `spawn`a argüman olarak REDDEDİLDİĞİNDEN, YENİ mutasyon
/// kontrolüne HİÇ ULAŞILMAZ. `llvm_golden_test.zig`nin `compileAndRunLlvm`ı
/// İLE AYNI `checker_state.backend = .llvm` deseni, AMA kodgen/`clang`
/// OLMADAN — SAF tip denetimi (`nox.checker.check`in KENDİ `.ok`/`.err`
/// seçim mantığının BİREBİR AYNISI, backend'i AYARLAYABİLMEK İçİn burada
/// yeniden üretilir).
fn expectGoldenLlvm(comptime source: []const u8, comptime expected: []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const tokens = try nox.lexer.tokenize(allocator, source);
    const module = try nox.parser.parseModule(allocator, tokens);

    var checker_state = nox.checker.Checker.init(allocator);
    checker_state.backend = .llvm;
    checker_state.strict_spawn_shared_mutation = true; // bu fixture'lar sıkı lint analizini sınar

    var aw: std.Io.Writer.Allocating = .init(allocator);
    defer aw.deinit();
    checker_state.checkModule(module) catch |e| {
        try aw.writer.print("ERROR {t}: {s}\n", .{ e, checker_state.diagnostic orelse "(mesaj yok)" });
        try expectOutput(expected, aw.written());
        return;
    };
    if (checker_state.diagnostics.items.len > 0) {
        const first = checker_state.diagnostics.items[0];
        try aw.writer.print("ERROR {t}: {s}\n", .{ first.code, first.message });
    } else {
        try aw.writer.writeAll("OK\n");
    }
    try expectOutput(expected, aw.written());
}

/// Faz F.2 (bkz. plan dosyası "capability sistemi"): `expectGoldenLlvm`nin
/// AYNI şekli, AMA `Checker.profile`i `.freestanding` OLARAK AYARLAR —
/// `checkFreestandingImportAllowed`nin (`collectImports`in `.freestanding`
/// dalı) egzersiz edilmesi İçİn.
fn expectGoldenFreestanding(comptime source: []const u8, comptime expected: []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const tokens = try nox.lexer.tokenize(allocator, source);
    const module = try nox.parser.parseModule(allocator, tokens);

    var checker_state = nox.checker.Checker.init(allocator);
    checker_state.profile = .freestanding;

    var aw: std.Io.Writer.Allocating = .init(allocator);
    defer aw.deinit();
    checker_state.checkModule(module) catch |e| {
        try aw.writer.print("ERROR {t}: {s}\n", .{ e, checker_state.diagnostic orelse "(mesaj yok)" });
        try expectOutput(expected, aw.written());
        return;
    };
    if (checker_state.diagnostics.items.len > 0) {
        const first = checker_state.diagnostics.items[0];
        try aw.writer.print("ERROR {t}: {s}\n", .{ first.code, first.message });
    } else {
        try aw.writer.writeAll("OK\n");
    }
    try expectOutput(expected, aw.written());
}

fn expectGolden(comptime source: []const u8, comptime expected: []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const tokens = try nox.lexer.tokenize(allocator, source);
    const module = try nox.parser.parseModule(allocator, tokens);

    var aw: std.Io.Writer.Allocating = .init(allocator);
    defer aw.deinit();
    switch (nox.checker.check(allocator, module)) {
        .ok => try aw.writer.writeAll("OK\n"),
        .err => |e| try aw.writer.print("ERROR {t}: {s}\n", .{ e.code, e.message }),
    }

    try expectOutput(expected, aw.written());
}

test "golden(typecheck): aritmetik ve kontrol akışı" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_arith_and_control_flow.nox"),
        @embedFile("typecheck_cases/ok_arith_and_control_flow.expected"),
    );
}

test "golden(typecheck): fonksiyon ve sınıf" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_function_and_class.nox"),
        @embedFile("typecheck_cases/ok_function_and_class.expected"),
    );
}

test "golden(typecheck): liste ve indeksleme" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_list_and_index.nox"),
        @embedFile("typecheck_cases/ok_list_and_index.expected"),
    );
}

test "golden(typecheck): v1.144.0 — break/continue döngü içinde geçerli" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_break_continue.nox"),
        @embedFile("typecheck_cases/ok_break_continue.expected"),
    );
}

test "golden(typecheck): v1.144.0 — döngü dışında break reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_break_outside_loop.nox"),
        @embedFile("typecheck_cases/err_break_outside_loop.expected"),
    );
}

test "golden(typecheck): v1.144.0 — iç içe def içinde (dış döngü yetmez) continue reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_continue_in_nested_def.nox"),
        @embedFile("typecheck_cases/err_continue_in_nested_def.expected"),
    );
}

test "golden(typecheck): v1.145.0 — in/not in list/dict/str üzerinde geçerli" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_in_operator.nox"),
        @embedFile("typecheck_cases/ok_in_operator.expected"),
    );
}

test "golden(typecheck): v1.145.0 — in sağ işleneni list/dict/str değilse reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_in_unsupported_rhs.nox"),
        @embedFile("typecheck_cases/err_in_unsupported_rhs.expected"),
    );
}

test "golden(typecheck): v1.145.0 — in sol işleneni liste eleman tipine uymuyorsa reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_in_list_elem_mismatch.nox"),
        @embedFile("typecheck_cases/err_in_list_elem_mismatch.expected"),
    );
}

test "golden(typecheck): v1.145.0 — in sol işleneni dict anahtar tipine uymuyorsa reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_in_dict_key_mismatch.nox"),
        @embedFile("typecheck_cases/err_in_dict_key_mismatch.expected"),
    );
}

test "golden(typecheck): v1.146.0 — üçlü ifade (aynı tipli dallar, iç içe, boş liste dalı)" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_ternary.nox"),
        @embedFile("typecheck_cases/ok_ternary.expected"),
    );
}

test "golden(typecheck): v1.146.0 — üçlü ifadenin dalları farklı tipteyse reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_ternary_branch_type_mismatch.nox"),
        @embedFile("typecheck_cases/err_ternary_branch_type_mismatch.expected"),
    );
}

test "golden(typecheck): v1.146.0 — üçlü ifadenin koşulu bool değilse reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_ternary_cond_not_bool.nox"),
        @embedFile("typecheck_cases/err_ternary_cond_not_bool.expected"),
    );
}

test "golden(typecheck): v1.147.0 — varsayılan değerli parametreler ve keyword argümanlar (fonksiyon/kurucu/metod)" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_default_keyword_args.nox"),
        @embedFile("typecheck_cases/ok_default_keyword_args.expected"),
    );
}

test "golden(typecheck): v1.147.0 — bilinmeyen keyword argüman adı reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_kwarg_unknown_name.nox"),
        @embedFile("typecheck_cases/err_kwarg_unknown_name.expected"),
    );
}

test "golden(typecheck): v1.147.0 — aynı parametrenin hem konumsal hem keyword verilmesi reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_kwarg_duplicate.nox"),
        @embedFile("typecheck_cases/err_kwarg_duplicate.expected"),
    );
}

test "golden(typecheck): v1.147.0 — varsayılanı olmayan eksik argüman reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_kwarg_missing_required.nox"),
        @embedFile("typecheck_cases/err_kwarg_missing_required.expected"),
    );
}

test "golden(typecheck): v1.147.0 — varsayılanlı parametreden sonra varsayılansız parametre reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_default_before_required.nox"),
        @embedFile("typecheck_cases/err_default_before_required.expected"),
    );
}

test "golden(typecheck): v1.147.0 — varsayılan değer sabit literal olmalı" {
    try expectGolden(
        @embedFile("typecheck_cases/err_default_not_literal.nox"),
        @embedFile("typecheck_cases/err_default_not_literal.expected"),
    );
}

test "golden(typecheck): v1.147.0 — varsayılan değerin tipi parametre tipine uymalı" {
    try expectGolden(
        @embedFile("typecheck_cases/err_default_type_mismatch.nox"),
        @embedFile("typecheck_cases/err_default_type_mismatch.expected"),
    );
}

test "golden(typecheck): v1.147.0 — keyword ile spawn'a geçirilen paylaşılan argüman da yarış denetiminden geçer" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/err_spawn_shared_via_keyword_arg.nox"),
        @embedFile("typecheck_cases/err_spawn_shared_via_keyword_arg.expected"),
    );
}

test "golden(typecheck): v1.148.0 — for: str/dict/liste ifadesi/range(a,b,s); sınıf↔sınıf yeniden bildirim serbest" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_for_iterables_and_class_redeclare.nox"),
        @embedFile("typecheck_cases/ok_for_iterables_and_class_redeclare.expected"),
    );
}

test "golden(typecheck): v1.148.0 — range adımı sabit sıfır olamaz" {
    try expectGolden(
        @embedFile("typecheck_cases/err_range_zero_step.nox"),
        @embedFile("typecheck_cases/err_range_zero_step.expected"),
    );
}

test "golden(typecheck): v1.148.0 — range en fazla 3 argüman alır" {
    try expectGolden(
        @embedFile("typecheck_cases/err_range_too_many_args.nox"),
        @embedFile("typecheck_cases/err_range_too_many_args.expected"),
    );
}

test "golden(typecheck): v1.148.0 — aynı kapsamda farklı tiple yeniden bildirim reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_redeclare_different_type.nox"),
        @embedFile("typecheck_cases/err_redeclare_different_type.expected"),
    );
}

test "golden(typecheck): v1.148.0 — döngü değişkeni başka eleman tipli ikinci for'da yeniden kullanılamaz" {
    try expectGolden(
        @embedFile("typecheck_cases/err_for_var_reused_with_other_type.nox"),
        @embedFile("typecheck_cases/err_for_var_reused_with_other_type.expected"),
    );
}

test "golden(typecheck): v1.149.0 — dict get/pop/setdefault/update/copy/clear/len/del geçerli" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_dict_api.nox"),
        @embedFile("typecheck_cases/ok_dict_api.expected"),
    );
}

test "golden(typecheck): v1.149.0 — dict.get anahtar tipi uyuşmazsa reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_dict_get_key_type.nox"),
        @embedFile("typecheck_cases/err_dict_get_key_type.expected"),
    );
}

test "golden(typecheck): v1.149.0 — dict.get varsayılan değer tipi uyuşmazsa reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_dict_get_default_type.nox"),
        @embedFile("typecheck_cases/err_dict_get_default_type.expected"),
    );
}

test "golden(typecheck): v1.149.0 — dict.update argümanı aynı dict tipinde olmalı" {
    try expectGolden(
        @embedFile("typecheck_cases/err_dict_update_type.nox"),
        @embedFile("typecheck_cases/err_dict_update_type.expected"),
    );
}

test "golden(typecheck): v1.149.0 — del d[k] anahtar tipi uyuşmazsa reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_del_key_type.nox"),
        @embedFile("typecheck_cases/err_del_key_type.expected"),
    );
}

test "golden(typecheck): v1.150.0 — del xs[i]: indeks int olmalı" {
    try expectGolden(
        @embedFile("typecheck_cases/err_del_list_index_type.nox"),
        @embedFile("typecheck_cases/err_del_list_index_type.expected"),
    );
}

test "golden(typecheck): v1.150.0 — del yalnızca list/dict hedefi alır" {
    try expectGolden(
        @embedFile("typecheck_cases/err_del_str_target.nox"),
        @embedFile("typecheck_cases/err_del_str_target.expected"),
    );
}

test "golden(typecheck): v1.150.0 — list.extend argümanı aynı list[T] tipinde olmalı" {
    try expectGolden(
        @embedFile("typecheck_cases/err_list_extend_type.nox"),
        @embedFile("typecheck_cases/err_list_extend_type.expected"),
    );
}

test "golden(typecheck): v1.150.0 — list.insert değeri eleman tipiyle uyuşmalı" {
    try expectGolden(
        @embedFile("typecheck_cases/err_list_insert_value_type.nox"),
        @embedFile("typecheck_cases/err_list_insert_value_type.expected"),
    );
}

test "golden(typecheck): v1.150.0 — list.insert alıcısı değişken/alan olmalı (büyüme geri yazması)" {
    try expectGolden(
        @embedFile("typecheck_cases/err_list_insert_non_identifier_receiver.nox"),
        @embedFile("typecheck_cases/err_list_insert_non_identifier_receiver.expected"),
    );
}

test "golden(typecheck): v1.150.0 — list.extend yalnızca ifade deyimidir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_list_extend_as_value.nox"),
        @embedFile("typecheck_cases/err_list_extend_as_value.expected"),
    );
}

test "golden(typecheck): v1.150.0 — list + list eleman tipleri aynı olmalı" {
    try expectGolden(
        @embedFile("typecheck_cases/err_list_add_elem_mismatch.nox"),
        @embedFile("typecheck_cases/err_list_add_elem_mismatch.expected"),
    );
}

test "golden(typecheck): v1.150.0 — list.remove argümanı eleman tipiyle uyuşmalı" {
    try expectGolden(
        @embedFile("typecheck_cases/err_list_remove_elem_type.nox"),
        @embedFile("typecheck_cases/err_list_remove_elem_type.expected"),
    );
}

test "golden(typecheck): v1.150.0 — list.pop indeksi int olmalı" {
    try expectGolden(
        @embedFile("typecheck_cases/err_list_pop_index_type.nox"),
        @embedFile("typecheck_cases/err_list_pop_index_type.expected"),
    );
}

test "golden(typecheck): v1.150.0 — list tam API tip denetimi geçer" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_list_api_all_methods.nox"),
        @embedFile("typecheck_cases/ok_list_api_all_methods.expected"),
    );
}

test "golden(typecheck): v1.151.0 — float() liste gibi sayısal olmayan kaynağı reddeder" {
    try expectGolden(
        @embedFile("typecheck_cases/err_float_of_list.nox"),
        @embedFile("typecheck_cases/err_float_of_list.expected"),
    );
}

test "golden(typecheck): v1.152.0 — append/insert/extend eleman alıcısı çağrı içeremez" {
    try expectGolden(
        @embedFile("typecheck_cases/err_grow_on_call_element_receiver.nox"),
        @embedFile("typecheck_cases/err_grow_on_call_element_receiver.expected"),
    );
}

test "golden(typecheck): v1.152.0 — dict[str, list[int]] değerine append tipi uyuşmalı" {
    try expectGolden(
        @embedFile("typecheck_cases/err_dict_list_value_append_type.nox"),
        @embedFile("typecheck_cases/err_dict_list_value_append_type.expected"),
    );
}

test "golden(typecheck): v1.152.0 — dict.update list-değerli sözlüklerde aynı tip ister" {
    try expectGolden(
        @embedFile("typecheck_cases/err_dict_update_list_value_type.nox"),
        @embedFile("typecheck_cases/err_dict_update_list_value_type.expected"),
    );
}

test "golden(typecheck): v1.152.0 — dict list değerleri, element büyütme ve float anahtar geçerli" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_dict_list_values_and_element_grow.nox"),
        @embedFile("typecheck_cases/ok_dict_list_values_and_element_grow.expected"),
    );
}

test "golden(typecheck): v1.153.0 — dilimleme yalnızca list/str" {
    try expectGolden(
        @embedFile("typecheck_cases/err_slice_non_sliceable.nox"),
        @embedFile("typecheck_cases/err_slice_non_sliceable.expected"),
    );
}

test "golden(typecheck): v1.153.0 — dilim sınırları int olmalı" {
    try expectGolden(
        @embedFile("typecheck_cases/err_slice_bound_type.nox"),
        @embedFile("typecheck_cases/err_slice_bound_type.expected"),
    );
}

test "golden(typecheck): v1.153.0 — sabit sıfır dilim adımı reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_slice_zero_step.nox"),
        @embedFile("typecheck_cases/err_slice_zero_step.expected"),
    );
}

test "golden(typecheck): v1.153.0 — dilim ataması desteklenmez" {
    try expectGolden(
        @embedFile("typecheck_cases/err_slice_assign.nox"),
        @embedFile("typecheck_cases/err_slice_assign.expected"),
    );
}

test "golden(typecheck): v1.153.0 — str < int reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_str_compare_with_int.nox"),
        @embedFile("typecheck_cases/err_str_compare_with_int.expected"),
    );
}

test "golden(typecheck): v1.153.0 — str * str reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_str_mul_str.nox"),
        @embedFile("typecheck_cases/err_str_mul_str.expected"),
    );
}

test "golden(typecheck): v1.153.0 — dilimleme, str karşılaştırma ve tekrar geçerli" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_slice_and_str_ops.nox"),
        @embedFile("typecheck_cases/ok_slice_and_str_ops.expected"),
    );
}

test "golden(typecheck): v1.154.0 — comprehension if koşulu bool olmalı" {
    try expectGolden(
        @embedFile("typecheck_cases/err_comp_if_not_bool.nox"),
        @embedFile("typecheck_cases/err_comp_if_not_bool.expected"),
    );
}

test "golden(typecheck): v1.154.0 — comprehension iterable olmayan ifadeyi reddeder" {
    try expectGolden(
        @embedFile("typecheck_cases/err_comp_not_iterable.nox"),
        @embedFile("typecheck_cases/err_comp_not_iterable.expected"),
    );
}

test "golden(typecheck): v1.154.0 — comprehension değişkeni dışarı sızmaz" {
    try expectGolden(
        @embedFile("typecheck_cases/err_comp_var_not_visible_after.nox"),
        @embedFile("typecheck_cases/err_comp_var_not_visible_after.expected"),
    );
}

test "golden(typecheck): v1.154.0 — comprehension elemanı değer üretmeli" {
    try expectGolden(
        @embedFile("typecheck_cases/err_comp_none_element.nox"),
        @embedFile("typecheck_cases/err_comp_none_element.expected"),
    );
}

test "golden(typecheck): v1.154.0 — dict comprehension anahtar tipi sınırlı" {
    try expectGolden(
        @embedFile("typecheck_cases/err_dict_comp_key_type.nox"),
        @embedFile("typecheck_cases/err_dict_comp_key_type.expected"),
    );
}

test "golden(typecheck): v1.154.0 — list/dict comprehension tip denetimi geçer" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_comprehensions.nox"),
        @embedFile("typecheck_cases/ok_comprehensions.expected"),
    );
}

test "golden(typecheck): v1.155.0 — lambda fonksiyon-tipli beklenti olmadan reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_lambda_no_expected_type.nox"),
        @embedFile("typecheck_cases/err_lambda_no_expected_type.expected"),
    );
}

test "golden(typecheck): v1.155.0 — lambda parametre sayısı beklenen tiple uyuşmalı" {
    try expectGolden(
        @embedFile("typecheck_cases/err_lambda_param_count.nox"),
        @embedFile("typecheck_cases/err_lambda_param_count.expected"),
    );
}

test "golden(typecheck): v1.155.0 — lambda gövde tipi beklenen dönüş tipiyle uyuşmalı" {
    try expectGolden(
        @embedFile("typecheck_cases/err_lambda_body_type.nox"),
        @embedFile("typecheck_cases/err_lambda_body_type.expected"),
    );
}

test "golden(typecheck): v1.155.0 — lambda comprehension içinde desteklenmez" {
    try expectGolden(
        @embedFile("typecheck_cases/err_lambda_in_comprehension.nox"),
        @embedFile("typecheck_cases/err_lambda_in_comprehension.expected"),
    );
}

test "golden(typecheck): v1.155.0 — modül düzeyi lambda blok-yerelini yakalayamaz" {
    try expectGolden(
        @embedFile("typecheck_cases/err_lambda_module_loop_capture.nox"),
        @embedFile("typecheck_cases/err_lambda_module_loop_capture.expected"),
    );
}

test "golden(typecheck): v1.155.0 — lambda tip denetimi geçer" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_lambdas.nox"),
        @embedFile("typecheck_cases/ok_lambdas.expected"),
    );
}

test "golden(typecheck): v1.156.0 — bilinmeyen str metodu" {
    try expectGolden(
        @embedFile("typecheck_cases/err_str_method_unknown.nox"),
        @embedFile("typecheck_cases/err_str_method_unknown.expected"),
    );
}

test "golden(typecheck): v1.156.0 — str metodu argüman sayısı" {
    try expectGolden(
        @embedFile("typecheck_cases/err_str_method_arg_count.nox"),
        @embedFile("typecheck_cases/err_str_method_arg_count.expected"),
    );
}

test "golden(typecheck): v1.156.0 — str metodu argüman tipi" {
    try expectGolden(
        @embedFile("typecheck_cases/err_str_method_arg_type.nox"),
        @embedFile("typecheck_cases/err_str_method_arg_type.expected"),
    );
}

test "golden(typecheck): v1.156.0 — print sep= str olmalı" {
    try expectGolden(
        @embedFile("typecheck_cases/err_print_sep_type.nox"),
        @embedFile("typecheck_cases/err_print_sep_type.expected"),
    );
}

test "golden(typecheck): v1.156.0 — print yalnızca sep=/end= kabul eder" {
    try expectGolden(
        @embedFile("typecheck_cases/err_print_bad_kwarg.nox"),
        @embedFile("typecheck_cases/err_print_bad_kwarg.expected"),
    );
}

test "golden(typecheck): v1.156.0 — çıkmayan koruma deyimi daraltma yapmaz" {
    try expectGolden(
        @embedFile("typecheck_cases/err_guard_without_exit.nox"),
        @embedFile("typecheck_cases/err_guard_without_exit.expected"),
    );
}

test "golden(typecheck): v1.156.0 — is None, koruma daraltma, str metodları, çok argümanlı print geçerli" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_is_none_guard_str_methods_print.nox"),
        @embedFile("typecheck_cases/ok_is_none_guard_str_methods_print.expected"),
    );
}

test "golden(typecheck): v1.157.0 — tuple açma hedef sayısı eleman sayısıyla eşleşmeli" {
    try expectGolden(
        @embedFile("typecheck_cases/err_tuple_unpack_arity.nox"),
        @embedFile("typecheck_cases/err_tuple_unpack_arity.expected"),
    );
}

test "golden(typecheck): v1.157.0 — tuple açma sağ tarafı tuple olmalı" {
    try expectGolden(
        @embedFile("typecheck_cases/err_tuple_unpack_non_tuple.nox"),
        @embedFile("typecheck_cases/err_tuple_unpack_non_tuple.expected"),
    );
}

test "golden(typecheck): v1.157.0 — tuple indeksi sabit olmalı" {
    try expectGolden(
        @embedFile("typecheck_cases/err_tuple_index_not_const.nox"),
        @embedFile("typecheck_cases/err_tuple_index_not_const.expected"),
    );
}

test "golden(typecheck): v1.157.0 — tuple indeksi aralık dışı reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_tuple_index_range.nox"),
        @embedFile("typecheck_cases/err_tuple_index_range.expected"),
    );
}

test "golden(typecheck): v1.157.0 — tuple eleman ataması yok (değişmez)" {
    try expectGolden(
        @embedFile("typecheck_cases/err_tuple_index_assign.nox"),
        @embedFile("typecheck_cases/err_tuple_index_assign.expected"),
    );
}

test "golden(typecheck): v1.157.0 — tuple üzerinde for çalışmaz" {
    try expectGolden(
        @embedFile("typecheck_cases/err_tuple_not_iterable.nox"),
        @embedFile("typecheck_cases/err_tuple_not_iterable.expected"),
    );
}

test "golden(typecheck): v1.157.0 — tuple eleman tipi uyuşmalı" {
    try expectGolden(
        @embedFile("typecheck_cases/err_tuple_element_type.nox"),
        @embedFile("typecheck_cases/err_tuple_element_type.expected"),
    );
}

test "golden(typecheck): v1.157.0 — tuple tip denetimi geçer" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_tuples.nox"),
        @embedFile("typecheck_cases/ok_tuples.expected"),
    );
}

test "golden(typecheck): v1.169.0 — spawn çağrısında yan etkili keyword argümanlar parametre sırasından farklıysa reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_kwarg_effect_order.nox"),
        @embedFile("typecheck_cases/err_kwarg_effect_order.expected"),
    );
}

test "golden(typecheck): v1.169.0 — tek yan etkili/saf keyword argümanların yeniden sıralanması serbest" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_kwarg_pure_reorder.nox"),
        @embedFile("typecheck_cases/ok_kwarg_pure_reorder.expected"),
    );
}

test "golden(typecheck): v2.0: with/try-finally icinde return tum yollari kapsar" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_return_inside_with_and_try_finally.nox"),
        @embedFile("typecheck_cases/ok_return_inside_with_and_try_finally.expected"),
    );
}

test "golden(post-spawn-caller-mutation): v1.149.0 — spawn'a paylaşılan dict'in clear() ile değiştirilmesi yakalanır" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/err_spawn_shared_dict_clear.nox"),
        @embedFile("typecheck_cases/err_spawn_shared_dict_clear.expected"),
    );
}

test "golden(typecheck): var_decl tip uyuşmazlığı" {
    try expectGolden(
        @embedFile("typecheck_cases/err_var_decl_mismatch.nox"),
        @embedFile("typecheck_cases/err_var_decl_mismatch.expected"),
    );
}

test "golden(typecheck): Faz T.1 — pozisyon takibi ÖNCEKİ deyimlerde TAKILI KALMAZ, hatalı SONRAKİ deyimin satırını raporlar" {
    try expectGolden(
        @embedFile("typecheck_cases/err_position_tracks_later_statement.nox"),
        @embedFile("typecheck_cases/err_position_tracks_later_statement.expected"),
    );
}

test "golden(typecheck): tanımsız değişken" {
    try expectGolden(
        @embedFile("typecheck_cases/err_undefined_variable.nox"),
        @embedFile("typecheck_cases/err_undefined_variable.expected"),
    );
}

test "golden(typecheck): argüman sayısı uyuşmazlığı" {
    try expectGolden(
        @embedFile("typecheck_cases/err_arg_count_mismatch.nox"),
        @embedFile("typecheck_cases/err_arg_count_mismatch.expected"),
    );
}

test "golden(typecheck): bool olmayan koşul" {
    try expectGolden(
        @embedFile("typecheck_cases/err_condition_not_bool.nox"),
        @embedFile("typecheck_cases/err_condition_not_bool.expected"),
    );
}

test "golden(typecheck): tanımsız sınıf alanı" {
    try expectGolden(
        @embedFile("typecheck_cases/err_undefined_attribute.nox"),
        @embedFile("typecheck_cases/err_undefined_attribute.expected"),
    );
}

test "golden(typecheck): range için geçersiz argüman" {
    try expectGolden(
        @embedFile("typecheck_cases/err_range_bad_arg.nox"),
        @embedFile("typecheck_cases/err_range_bad_arg.expected"),
    );
}

test "golden(typecheck): tüm yollarda return olmayan fonksiyon" {
    try expectGolden(
        @embedFile("typecheck_cases/err_missing_return.nox"),
        @embedFile("typecheck_cases/err_missing_return.expected"),
    );
}

test "golden(typecheck): raise/try/except/finally" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_raise_try_except.nox"),
        @embedFile("typecheck_cases/ok_raise_try_except.expected"),
    );
}

test "golden(typecheck): sınıf örneği olmayan bir şeyi raise etmek" {
    try expectGolden(
        @embedFile("typecheck_cases/err_raise_non_class.nox"),
        @embedFile("typecheck_cases/err_raise_non_class.expected"),
    );
}

test "golden(typecheck): lowlevel bloğu normal kurallarla denetlenir" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_lowlevel_block.nox"),
        @embedFile("typecheck_cases/ok_lowlevel_block.expected"),
    );
}

test "golden(typecheck): lowlevel içinde de tip uyuşmazlığı yakalanır" {
    try expectGolden(
        @embedFile("typecheck_cases/err_lowlevel_type_mismatch.nox"),
        @embedFile("typecheck_cases/err_lowlevel_type_mismatch.expected"),
    );
}

test "golden(typecheck): lowlevel içinde tanımlanan ad bloktan sonra kapsam dışı kalır" {
    try expectGolden(
        @embedFile("typecheck_cases/err_lowlevel_scope_leak.nox"),
        @embedFile("typecheck_cases/err_lowlevel_scope_leak.expected"),
    );
}

test "golden(typecheck): Faz F.3 — 9 ptr_* builtin'i + detach tip olarak kabul edilir" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_lowlevel_manual_builtins.nox"),
        @embedFile("typecheck_cases/ok_lowlevel_manual_builtins.expected"),
    );
}

test "golden(typecheck): Faz F.3 — detach yalnızca çıplak bir isme uygulanabilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_detach_non_identifier.nox"),
        @embedFile("typecheck_cases/err_detach_non_identifier.expected"),
    );
}

test "golden(typecheck): Faz F.3 — beklenen-tipsiz bağlamda adopt reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_adopt_no_expected_type.nox"),
        @embedFile("typecheck_cases/err_adopt_no_expected_type.expected"),
    );
}

test "golden(typecheck): generic fonksiyon — birden çok somut tiple örnekleme" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_generic_function.nox"),
        @embedFile("typecheck_cases/ok_generic_function.expected"),
    );
}

test "golden(typecheck): generic tip parametresi çelişkili tiplere çözümlenirse hata" {
    try expectGolden(
        @embedFile("typecheck_cases/err_generic_conflicting_binding.nox"),
        @embedFile("typecheck_cases/err_generic_conflicting_binding.expected"),
    );
}

test "golden(typecheck): yalnızca dönüş tipinde kullanılan bir generic tip parametresi çıkarılamaz" {
    try expectGolden(
        @embedFile("typecheck_cases/err_generic_unresolved_param.nox"),
        @embedFile("typecheck_cases/err_generic_unresolved_param.expected"),
    );
}

// Faz P2.2: BAĞLAM (var_decl/atama/çağrı/return) YOKSA boş liste literalinin
// tipi HÂLÂ çıkarılamaz — `checkExprExpected`in "TEK choke point" ilkesi
// (bkz. onun belge notu): `print([])` gibi bir bağlamsız kullanım, ESKİDEN
// OLDUĞU GİBİ, AYNI hatayı üretmeye devam eder.
test "golden(typecheck): bağlam yoksa boş liste literalinin tipi HÂLÂ çıkarılamaz" {
    try expectGolden(
        @embedFile("typecheck_cases/err_empty_list_lit_no_context.nox"),
        @embedFile("typecheck_cases/err_empty_list_lit_no_context.expected"),
    );
}

test "golden(typecheck): generic sınıfın generic metodu kabul edilir (v2.0.38)" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_generic_method_on_generic_class.nox"),
        @embedFile("typecheck_cases/ok_generic_method_on_generic_class.expected"),
    );
}

test "golden(typecheck): protokol — iki farklı sınıfla yapısal eşleşme + monomorphization" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_protocol_dispatch.nox"),
        @embedFile("typecheck_cases/ok_protocol_dispatch.expected"),
    );
}

test "golden(typecheck): protokolü karşılamayan (eksik metod) sınıf reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_protocol_missing_method.nox"),
        @embedFile("typecheck_cases/err_protocol_missing_method.expected"),
    );
}

test "golden(typecheck): protokol imzasıyla uyuşmayan (dönüş tipi) metod reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_protocol_signature_mismatch.nox"),
        @embedFile("typecheck_cases/err_protocol_signature_mismatch.expected"),
    );
}

test "golden(typecheck): protokol metodu yalnızca 'pass' gövdesine sahip olabilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_protocol_method_bad_body.nox"),
        @embedFile("typecheck_cases/err_protocol_method_bad_body.expected"),
    );
}

test "golden(typecheck): extern def (C ABI FFI bildirimi) normal fonksiyon gibi çağrılabilir" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_extern_def.nox"),
        @embedFile("typecheck_cases/ok_extern_def.expected"),
    );
}

test "golden(typecheck): extern def, C ABI'de güvenli olmayan (list[T]) bir parametre reddeder" {
    try expectGolden(
        @embedFile("typecheck_cases/err_extern_unsafe_param.nox"),
        @embedFile("typecheck_cases/err_extern_unsafe_param.expected"),
    );
}

test "golden(typecheck): async def + spawn + await + Channel[T].send/recv" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_async_spawn_await_channel.nox"),
        @embedFile("typecheck_cases/ok_async_spawn_await_channel.expected"),
    );
}

test "golden(typecheck): 'await', 'async def' dışında reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_await_outside_async.nox"),
        @embedFile("typecheck_cases/err_await_outside_async.expected"),
    );
}

test "golden(typecheck): 'spawn', async olmayan bir fonksiyonu reddeder" {
    try expectGolden(
        @embedFile("typecheck_cases/err_spawn_non_async.nox"),
        @embedFile("typecheck_cases/err_spawn_non_async.expected"),
    );
}

test "golden(typecheck): bir 'async def' fonksiyonu doğrudan (spawn'sız) çağrılamaz" {
    try expectGolden(
        @embedFile("typecheck_cases/err_call_async_directly.nox"),
        @embedFile("typecheck_cases/err_call_async_directly.expected"),
    );
}

test "golden(typecheck): extern def — opak ptr tipi (Faz 20 ikinci artım)" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_extern_ptr.nox"),
        @embedFile("typecheck_cases/ok_extern_ptr.expected"),
    );
}

// Faz FFI.4 (bkz. plan dosyası "extern def'e retains(...): escape
// sözleşmesini kontrol edilebilir bir dil kontratı yapma"): `retains(...)`
// yan tümcesinin isimlerinin GERÇEK parametre adlarıyla eşleştiğinin
// checker TARAFINDAN doğrulandığının kanıtı.

test "golden(typecheck): extern def — retains(xs) GERÇEK bir parametreyi gösteriyor, OK" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_extern_retains_valid_param.nox"),
        @embedFile("typecheck_cases/ok_extern_retains_valid_param.expected"),
    );
}

test "golden(typecheck): extern def — retains(bilinmeyen) UnknownRetainedParam ile reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_extern_retains_unknown_param.nox"),
        @embedFile("typecheck_cases/err_extern_retains_unknown_param.expected"),
    );
}

// v2.0 madde 2.2 (bkz. nox-teknik-spesifikasyon.md §3.188): `@ffi.escape`/
// `@ffi.noescape` decorator'larının `retains(...)`la AYNI doğrulamadan
// geçtiğinin VE aralarındaki çelişkinin/tanınmayan decorator adlarının
// YAKALANDIĞININ kanıtı.

test "golden(typecheck): extern def — @ffi.escape(\"xs\") GERÇEK bir parametreyi gösteriyor, OK" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_extern_ffi_escape_decorator_valid.nox"),
        @embedFile("typecheck_cases/ok_extern_ffi_escape_decorator_valid.expected"),
    );
}

test "golden(typecheck): extern def — @ffi.escape + @ffi.noescape AYNI parametrede ConflictingEscapeAnnotation ile reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_extern_ffi_escape_noescape_conflict.nox"),
        @embedFile("typecheck_cases/err_extern_ffi_escape_noescape_conflict.expected"),
    );
}

test "golden(typecheck): extern def — tanınmayan @ffi.* decorator UnknownExternDecorator ile reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_extern_unknown_ffi_decorator.nox"),
        @embedFile("typecheck_cases/err_extern_unknown_ffi_decorator.expected"),
    );
}

// v2.0 madde 2.3 (bkz. nox-teknik-spesifikasyon.md §3.189): `@ffi.callback`
// doğrulamasının (hedef üst-düzey/senkron/imza-eşleşen OLMALI, context_param
// ZORUNLU, çağrı sitesinde context yuvası YAZILAMAZ, callback imzası
// SKALER OLMALI) HER kuralının test edilmesi.

test "golden(typecheck): @ffi.callback — geçerli kullanım, OK" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_extern_ffi_callback_valid.nox"),
        @embedFile("typecheck_cases/ok_extern_ffi_callback_valid.expected"),
    );
}

test "golden(typecheck): @ffi.errors — geçerli kullanımlar (ok=, ok_min=, null_is_error=, errno, message), OK" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_extern_ffi_errors_valid.nox"),
        @embedFile("typecheck_cases/ok_extern_ffi_errors_valid.expected"),
    );
}

test "golden(typecheck): @ffi.errors — raises= zorunlu" {
    try expectGolden(
        @embedFile("typecheck_cases/err_extern_ffi_errors_no_raises.nox"),
        @embedFile("typecheck_cases/err_extern_ffi_errors_no_raises.expected"),
    );
}

test "golden(typecheck): @ffi.errors — başarı ölçütü tam biri olmalı" {
    try expectGolden(
        @embedFile("typecheck_cases/err_extern_ffi_errors_two_kinds.nox"),
        @embedFile("typecheck_cases/err_extern_ffi_errors_two_kinds.expected"),
    );
}

test "golden(typecheck): @ffi.errors — dönüş tipi uygun olmalı" {
    try expectGolden(
        @embedFile("typecheck_cases/err_extern_ffi_errors_bad_return.nox"),
        @embedFile("typecheck_cases/err_extern_ffi_errors_bad_return.expected"),
    );
}

test "golden(typecheck): @ffi.errors — errno=True nox.ffi içe aktarmayı gerektirir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_extern_ffi_errors_errno_needs_import.nox"),
        @embedFile("typecheck_cases/err_extern_ffi_errors_errno_needs_import.expected"),
    );
}

test "golden(typecheck): @ffi.callback — ud_index imza dışında reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_extern_ffi_callback_ud_index_range.nox"),
        @embedFile("typecheck_cases/err_extern_ffi_callback_ud_index_range.expected"),
    );
}

test "golden(typecheck): @dataclass/@derive — bilinmeyen @derive adı reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_derive_unknown_name.nox"),
        @embedFile("typecheck_cases/err_derive_unknown_name.expected"),
    );
}

test "golden(typecheck): @dataclass/@derive — order sıralanamayan alanı reddeder" {
    try expectGolden(
        @embedFile("typecheck_cases/err_derive_order_unorderable.nox"),
        @embedFile("typecheck_cases/err_derive_order_unorderable.expected"),
    );
}

test "golden(typecheck): @dataclass/@derive — elle __init__ ile birleşmez" {
    try expectGolden(
        @embedFile("typecheck_cases/err_dataclass_explicit_init.nox"),
        @embedFile("typecheck_cases/err_dataclass_explicit_init.expected"),
    );
}

test "golden(typecheck): @dataclass/@derive — json import nox.json ister" {
    try expectGolden(
        @embedFile("typecheck_cases/err_derive_json_needs_import.nox"),
        @embedFile("typecheck_cases/err_derive_json_needs_import.expected"),
    );
}

test "golden(typecheck): @dataclass/@derive — copy @dataclass ister" {
    try expectGolden(
        @embedFile("typecheck_cases/err_derive_copy_needs_dataclass.nox"),
        @embedFile("typecheck_cases/err_derive_copy_needs_dataclass.expected"),
    );
}

test "golden(typecheck): @dataclass/@derive — geçerli kullanım, OK" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_dataclass_valid.nox"),
        @embedFile("typecheck_cases/ok_dataclass_valid.expected"),
    );
}

test "golden(typecheck): @ffi.callback — async hedef reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_extern_ffi_callback_async_target.nox"),
        @embedFile("typecheck_cases/err_extern_ffi_callback_async_target.expected"),
    );
}

test "golden(typecheck): @ffi.callback — imza uyuşmazlığı (parametre sayısı) reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_extern_ffi_callback_signature_mismatch.nox"),
        @embedFile("typecheck_cases/err_extern_ffi_callback_signature_mismatch.expected"),
    );
}

test "golden(typecheck): @ffi.callback — context_param eksikse reddedilir (v1 kısıtlaması)" {
    try expectGolden(
        @embedFile("typecheck_cases/err_extern_ffi_callback_missing_context_param.nox"),
        @embedFile("typecheck_cases/err_extern_ffi_callback_missing_context_param.expected"),
    );
}

test "golden(typecheck): @ffi.callback — context_param yuvası çağrı sitesinde yazılırsa ArgumentCountMismatch" {
    try expectGolden(
        @embedFile("typecheck_cases/err_extern_ffi_callback_context_param_written.nox"),
        @embedFile("typecheck_cases/err_extern_ffi_callback_context_param_written.expected"),
    );
}

test "golden(typecheck): @ffi.callback — skaler-olmayan (str) callback imzası reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_extern_ffi_callback_non_scalar_signature.nox"),
        @embedFile("typecheck_cases/err_extern_ffi_callback_non_scalar_signature.expected"),
    );
}

test "golden(typecheck): @ffi.callback — hedef yerel bir değişkeni gölgeliyorsa reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_extern_ffi_callback_shadowed_target.nox"),
        @embedFile("typecheck_cases/err_extern_ffi_callback_shadowed_target.expected"),
    );
}

test "golden(typecheck): @ffi.callback — çıplak tanımlayıcı olmayan (bağlı metod) hedef reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_extern_ffi_callback_non_identifier_target.nox"),
        @embedFile("typecheck_cases/err_extern_ffi_callback_non_identifier_target.expected"),
    );
}

test "golden(typecheck): __init__ içermeyen sınıf (alansız, yalnızca metod)" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_class_no_init.nox"),
        @embedFile("typecheck_cases/ok_class_no_init.expected"),
    );
}

test "golden(typecheck): 'obj.attr = değer' ataması self dışından, MEVCUT bir alana" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_attr_assign_external.nox"),
        @embedFile("typecheck_cases/ok_attr_assign_external.expected"),
    );
}

test "golden(typecheck): 'obj.attr = değer' self dışından YENİ bir alan tanımlayamaz" {
    try expectGolden(
        @embedFile("typecheck_cases/err_attr_assign_new_field_external.nox"),
        @embedFile("typecheck_cases/err_attr_assign_new_field_external.expected"),
    );
}

test "golden(typecheck): iki FARKLI sınıfı '==' ile karşılaştırmak reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_class_eq_type_mismatch.nox"),
        @embedFile("typecheck_cases/err_class_eq_type_mismatch.expected"),
    );
}

test "golden(typecheck): Faz T.2 — İKİ bağımsız fonksiyondaki hata TEK çalıştırmada BİRLİKTE raporlanır" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const source = @embedFile("typecheck_cases/err_multi_diagnostic_recovery.nox");
    const tokens = try nox.lexer.tokenize(allocator, source);
    const module = try nox.parser.parseModule(allocator, tokens);

    const outcome = nox.checker.check(allocator, module);
    const err = switch (outcome) {
        .ok => return error.TestUnexpectedResult,
        .err => |e| e,
    };
    // İKİ bağımsız fonksiyon (`f`/`g`), HER İKİSİ de kendi gövdesinde TEK bir
    // `TypeMismatch` üretiyor — kurtarma OLMASAYDI yalnızca İLKİ (satır 2)
    // raporlanırdı, `g`nin (satır 5) hatası HİÇ görülmezdi.
    try std.testing.expectEqual(@as(usize, 2), err.all.len);
    try std.testing.expect(std.mem.indexOf(u8, err.all[0].message, "line 2:") != null);
    try std.testing.expect(std.mem.indexOf(u8, err.all[1].message, "line 5:") != null);
}

// Gerçek span sistemi (bkz. plan dosyası "Gerçek span sistemi +
// yapılandırılmış tanılamalar") — Aşama 6 kabul kriteri: `checkArgs`nin
// argüman-uyuşmazlığı tanılamasının `span`ı, TÜM deyimi (`result: int =
// foo(1, "yanlış")`) DEĞİL, SPESİFİK yanlış argümanı (`"yanlış"`)
// İŞARET ETMELİ. `.message`/`.code` (mevcut 70+ fixture'ın DAYANDIĞI
// alanlar) DEĞİŞMEDİĞİNİ de AYRICA doğrular.
test "golden(typecheck): darboğaz #P0.3 — argüman tip uyuşmazlığı span'ı TÜM deyim DEĞİL SPESİFİK argümanı işaret eder" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const source =
        \\def foo(a: int, b: int) -> int:
        \\    return a + b
        \\
        \\result: int = foo(1, "yanlis")
        \\
    ;
    const tokens = try nox.lexer.tokenize(allocator, source);
    const module = try nox.parser.parseModule(allocator, tokens);

    const outcome = nox.checker.check(allocator, module);
    const err = switch (outcome) {
        .ok => return error.TestUnexpectedResult,
        .err => |e| e,
    };
    try std.testing.expectEqual(nox.checker.TypeError.TypeMismatch, err.code);
    try std.testing.expect(std.mem.indexOf(u8, err.message, "line 4:") != null);

    // Deyimin KENDİSİ 4. satırda BAŞLAR, ama "yanlis" (argüman) SÜTUN
    // 22'de başlar (`result: int = foo(1, "yanlis")`de `"` konumu) —
    // span'ın deyim BAŞLANGICINDAN (sütun 1) FARKLI, DAHA DAR olması
    // GEREKİR.
    try std.testing.expect(!err.all[0].span.isNone());
    try std.testing.expectEqual(@as(u32, 4), err.all[0].span.start_line);
    try std.testing.expect(err.all[0].span.start_col > 1);
    try std.testing.expectEqual(@as(u32, 22), err.all[0].span.start_col);
}

test "golden(typecheck): Faz U.1 — 'list.append()' alıcısı çıplak bir isim OLMALI (çağrı sonucu üzerinde çağrılamaz)" {
    try expectGolden(
        @embedFile("typecheck_cases/err_list_append_non_identifier_receiver.nox"),
        @embedFile("typecheck_cases/err_list_append_non_identifier_receiver.expected"),
    );
}

test "golden(typecheck): Faz U.3 — 'from X import Y' — Y kaynak modülde YOKSA açık hata" {
    try expectGolden(
        @embedFile("typecheck_cases/err_from_import_unknown_member.nox"),
        @embedFile("typecheck_cases/err_from_import_unknown_member.expected"),
    );
}

test "golden(typecheck): C15d — modul onekli jenerik tip (nomodule.Box[int]) bilinmeyen modulde acik hata" {
    try expectGolden(
        @embedFile("typecheck_cases/err_qualified_generic_unknown_module.nox"),
        @embedFile("typecheck_cases/err_qualified_generic_unknown_module.expected"),
    );
}

test "golden(typecheck): Faz U.4.1 — (int, int) -> int fonksiyon tipi imzada kabul edilir" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_func_type_signature.nox"),
        @embedFile("typecheck_cases/ok_func_type_signature.expected"),
    );
}

test "golden(typecheck): Faz U.4.4 — func tipi bir parametrenin DOLAYLI çağrısı kabul edilir" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_func_type_param_indirect_call.nox"),
        @embedFile("typecheck_cases/ok_func_type_param_indirect_call.expected"),
    );
}

test "golden(typecheck): Faz U.4.2 — iç içe def dış değişkeni yakalar (capture), kendisi çağrılmadan kabul edilir" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_nested_def_capture.nox"),
        @embedFile("typecheck_cases/ok_nested_def_capture.expected"),
    );
}

test "golden(typecheck): Faz U.4.2 — iç içe def'in gövdesindeki tanımsız serbest değişken açık hata verir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_nested_def_undefined_capture.nox"),
        @embedFile("typecheck_cases/err_nested_def_undefined_capture.expected"),
    );
}

test "golden(typecheck): Faz U.4.2 — yakalanan (capture) bir değişkene ATAMA reddedilir (yalnızca okunabilir)" {
    try expectGolden(
        @embedFile("typecheck_cases/err_nested_def_assign_to_capture.nox"),
        @embedFile("typecheck_cases/err_nested_def_assign_to_capture.expected"),
    );
}

test "golden(typecheck): Faz U.4.2 — generic iç içe def reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_nested_def_generic.nox"),
        @embedFile("typecheck_cases/err_nested_def_generic.expected"),
    );
}

test "golden(typecheck): v2.2.3 — iç içe async def doğrudan çağrılamaz (spawn ile başlatılır)" {
    try expectGolden(
        @embedFile("typecheck_cases/err_nested_async_call_directly.nox"),
        @embedFile("typecheck_cases/err_nested_async_call_directly.expected"),
    );
}

test "golden(typecheck): v2.2.3 — iç içe async def yalnızca değişmez değerleri yakalar (list yakalamak reddedilir)" {
    try expectGolden(
        @embedFile("typecheck_cases/err_nested_async_captures_list.nox"),
        @embedFile("typecheck_cases/err_nested_async_captures_list.expected"),
    );
}

test "golden(typecheck): Faz U.5 — 'with EXPR as NAME:' __enter__/__exit__ çifti olan bir sınıfla kabul edilir" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_with_basic.nox"),
        @embedFile("typecheck_cases/ok_with_basic.expected"),
    );
}

test "golden(typecheck): Faz U.5 — '__enter__' metodu OLMAYAN bir sınıfla 'with' reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_with_missing_enter.nox"),
        @embedFile("typecheck_cases/err_with_missing_enter.expected"),
    );
}

test "golden(typecheck): Faz U.5 — '__exit__' metodu OLMAYAN bir sınıfla 'with' reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_with_missing_exit.nox"),
        @embedFile("typecheck_cases/err_with_missing_exit.expected"),
    );
}

test "golden(typecheck): Faz U.5 — sınıf örneği OLMAYAN bir ifadeyle 'with' reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_with_not_a_class.nox"),
        @embedFile("typecheck_cases/err_with_not_a_class.expected"),
    );
}

test "golden(typecheck): Faz BB.3 — nox.thread.start + ThreadHandle[T].join() kabul edilir" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_thread_start_join.nox"),
        @embedFile("typecheck_cases/ok_thread_start_join.expected"),
    );
}

test "golden(typecheck): Faz BB.3 — nox.thread.start yanlış argüman sayısını reddeder" {
    try expectGolden(
        @embedFile("typecheck_cases/err_thread_start_arg_count.nox"),
        @embedFile("typecheck_cases/err_thread_start_arg_count.expected"),
    );
}

test "golden(typecheck): Faz BB.3 — nox.thread.start'ın 'entry'i çıplak bir tanımlayıcı OLMALI" {
    try expectGolden(
        @embedFile("typecheck_cases/err_thread_start_entry_not_identifier.nox"),
        @embedFile("typecheck_cases/err_thread_start_entry_not_identifier.expected"),
    );
}

test "golden(typecheck): Faz BB.3 — nox.thread.start'ın 'entry'i 'async def' OLMALI" {
    try expectGolden(
        @embedFile("typecheck_cases/err_thread_start_entry_not_async.nox"),
        @embedFile("typecheck_cases/err_thread_start_entry_not_async.expected"),
    );
}

test "golden(typecheck): Faz BB.3 — nox.thread.start'ın 'entry'i tam olarak bir parametre almalı" {
    try expectGolden(
        @embedFile("typecheck_cases/err_thread_start_param_count.nox"),
        @embedFile("typecheck_cases/err_thread_start_param_count.expected"),
    );
}

test "golden(typecheck): Faz BB.3 — nox.thread.start güvenli olmayan (list[int]) bir parametre tipini reddeder" {
    try expectGolden(
        @embedFile("typecheck_cases/err_thread_start_unsafe_type.nox"),
        @embedFile("typecheck_cases/err_thread_start_unsafe_type.expected"),
    );
}

// v2.1.111 (TODO 5.3): `nox.thread.start`in `list[int]` donusu ARTIK varsayilan
// (hosted, .qbe) `noxc check`te de kabul edilir — QBE de M:N paylasimli calisma
// zamanina (atomik ARC + havuz) sahip. Eski Faz MN.9.4 testinin tersine cevrilmis hali.
test "golden(typecheck): v2.1.111 — nox.thread.start list[int] hosted .qbe varsayilaninda da kabul edilir" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_thread_start_list_hosted.nox"),
        @embedFile("typecheck_cases/ok_thread_start_list_hosted.expected"),
    );
}

test "golden(typecheck): Faz BB.3 — nox.thread.start tanımsız 'entry' fonksiyonunu reddeder" {
    try expectGolden(
        @embedFile("typecheck_cases/err_thread_start_undefined_entry.nox"),
        @embedFile("typecheck_cases/err_thread_start_undefined_entry.expected"),
    );
}

test "golden(typecheck): Faz FF.4 — çıplak self, sınıf metotlarında açık self ile AYNI şekilde tip-denetiminden geçer" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_bare_self_method.nox"),
        @embedFile("typecheck_cases/ok_bare_self_method.expected"),
    );
}

test "golden(typecheck): Faz FF.4 — çıplak self, protokol metot imzalarında da GEÇERLİ (dispatch çalışır)" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_bare_self_protocol.nox"),
        @embedFile("typecheck_cases/ok_bare_self_protocol.expected"),
    );
}

// Faz FF.4: çıplak self EKLENİRKEN kapatılan bir boşluk — bu davranışı
// (AÇIKÇA YANLIŞ bir `self: X` tipinin reddedildiğini) test eden HİÇBİR
// mevcut fixture YOKTU.
test "golden(typecheck): Faz FF.4 — AÇIKÇA yanlış self tipi (sınıf) HÂLÂ reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_class_self_wrong_type.nox"),
        @embedFile("typecheck_cases/err_class_self_wrong_type.expected"),
    );
}

test "golden(typecheck): Faz FF.4 — AÇIKÇA yanlış self tipi (protokol) HÂLÂ reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_protocol_self_wrong_type.nox"),
        @embedFile("typecheck_cases/err_protocol_self_wrong_type.expected"),
    );
}

test "golden(typecheck): Faz FF.5 — açıkça bildirilen sınıf alanları, __init__de TAM atanınca GEÇERLİ" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_class_declared_fields.nox"),
        @embedFile("typecheck_cases/ok_class_declared_fields.expected"),
    );
}

test "golden(typecheck): Faz FF.5 — bildirilen VE çıkarılan alanlar AYNI sınıfta BİRLİKTE çalışır" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_class_declared_and_inferred_mixed.nox"),
        @embedFile("typecheck_cases/ok_class_declared_and_inferred_mixed.expected"),
    );
}

test "golden(typecheck): Faz FF.5 — bildirilen bir alan __init__de HİÇ atanmazsa reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_class_declared_field_unassigned.nox"),
        @embedFile("typecheck_cases/err_class_declared_field_unassigned.expected"),
    );
}

test "golden(typecheck): Faz FF.5 — bildirilen alanı OLAN ama __init__i OLMAYAN sınıf reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_class_declared_field_no_init.nox"),
        @embedFile("typecheck_cases/err_class_declared_field_no_init.expected"),
    );
}

test "golden(typecheck): Faz FF.5 — bildirilen tip İLE __init__deki atama ÇATIŞIRSA reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_class_declared_field_type_conflict.nox"),
        @embedFile("typecheck_cases/err_class_declared_field_type_conflict.expected"),
    );
}

test "golden(typecheck): Faz FF.5 — AYNI alan İKİ kez bildirilirse reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_class_duplicate_field_decl.nox"),
        @embedFile("typecheck_cases/err_class_duplicate_field_decl.expected"),
    );
}

test "golden(typecheck): Faz FF.6 — öz-referanslı Node.next: Node | None + while-narrowing traversal" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_optional_heap_field.nox"),
        @embedFile("typecheck_cases/ok_optional_heap_field.expected"),
    );
}

test "golden(typecheck): Faz FF.6 — int | None (auto-wrap atama + if-narrowing)" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_optional_primitive.nox"),
        @embedFile("typecheck_cases/ok_optional_primitive.expected"),
    );
}

test "golden(typecheck): Faz FF.6 — daraltılmamış Optional'a alan erişimi OptionalNotNarrowed İLE reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_optional_unnarrowed_access.nox"),
        @embedFile("typecheck_cases/err_optional_unnarrowed_access.expected"),
    );
}

test "golden(typecheck): and/or sağ operandındaki daraltma ifade dışına sızmaz" {
    try expectGolden(
        @embedFile("typecheck_cases/err_optional_narrowing_does_not_leak_past_and.nox"),
        @embedFile("typecheck_cases/err_optional_narrowing_does_not_leak_past_and.expected"),
    );
}

test "golden(typecheck): protokol değer tipi: list[P]/değişken somut sınıfla doldurulur" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_protocol_value_types.nox"),
        @embedFile("typecheck_cases/ok_protocol_value_types.expected"),
    );
}

test "golden(typecheck): protokolü karşılamayan sınıf list[P] elemanı olamaz" {
    try expectGolden(
        @embedFile("typecheck_cases/err_protocol_value_class_does_not_satisfy.nox"),
        @embedFile("typecheck_cases/err_protocol_value_class_does_not_satisfy.expected"),
    );
}

test "golden(typecheck): imzası başka protokol içeren protokol değer tipi olamaz" {
    try expectGolden(
        @embedFile("typecheck_cases/err_protocol_value_self_referential_signature.nox"),
        @embedFile("typecheck_cases/err_protocol_value_self_referential_signature.expected"),
    );
}

test "golden(typecheck): açıklamalı alan ataması değer tipi uyuşmazlığı reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_annotated_field_mismatch.nox"),
        @embedFile("typecheck_cases/err_annotated_field_mismatch.expected"),
    );
}

test "golden(typecheck): açıklamalı yeni alan __init__ dışında tanımlanamaz" {
    try expectGolden(
        @embedFile("typecheck_cases/err_annotated_field_outside_init.nox"),
        @embedFile("typecheck_cases/err_annotated_field_outside_init.expected"),
    );
}

test "golden(typecheck): sınıf sabiti sabit literal olmalı" {
    try expectGolden(
        @embedFile("typecheck_cases/err_class_const_not_literal.nox"),
        @embedFile("typecheck_cases/err_class_const_not_literal.expected"),
    );
}

test "golden(typecheck): sınıf sabiti tip uyuşmazlığı reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_class_const_type_mismatch.nox"),
        @embedFile("typecheck_cases/err_class_const_type_mismatch.expected"),
    );
}

test "golden(typecheck): sınıf sabiti iki kez bildirilemez" {
    try expectGolden(
        @embedFile("typecheck_cases/err_class_const_duplicate.nox"),
        @embedFile("typecheck_cases/err_class_const_duplicate.expected"),
    );
}

test "golden(typecheck): sınıf özniteliği alt sınıf üzerinden atanamaz" {
    try expectGolden(
        @embedFile("typecheck_cases/err_class_attr_assigned_via_subclass.nox"),
        @embedFile("typecheck_cases/err_class_attr_assigned_via_subclass.expected"),
    );
}

test "golden(typecheck): sınıf özniteliği örnek üzerinden atanamaz" {
    try expectGolden(
        @embedFile("typecheck_cases/err_class_attr_assigned_via_self.nox"),
        @embedFile("typecheck_cases/err_class_attr_assigned_via_self.expected"),
    );
}

test "golden(typecheck): sınıf özniteliğine yanlış tipte atama reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_class_attr_wrong_type.nox"),
        @embedFile("typecheck_cases/err_class_attr_wrong_type.expected"),
    );
}

test "golden(typecheck): sınıf sabiti olmayan ada Sınıf.ad ataması reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_class_attr_unknown_name.nox"),
        @embedFile("typecheck_cases/err_class_attr_unknown_name.expected"),
    );
}

test "golden(typecheck): *args eleman tipi uyuşmazlığı reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_variadic_element_type.nox"),
        @embedFile("typecheck_cases/err_variadic_element_type.expected"),
    );
}

test "golden(typecheck): *args parametresi anahtar kelimeyle verilemez" {
    try expectGolden(
        @embedFile("typecheck_cases/err_variadic_by_keyword.nox"),
        @embedFile("typecheck_cases/err_variadic_by_keyword.expected"),
    );
}

test "golden(typecheck): **kwargs değer tipi uyuşmazlığı reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_kwargs_value_type.nox"),
        @embedFile("typecheck_cases/err_kwargs_value_type.expected"),
    );
}

test "golden(typecheck): **kwargs yalnızca anahtar-kelime alır; fazladan konumsal reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_kwargs_extra_positional.nox"),
        @embedFile("typecheck_cases/err_kwargs_extra_positional.expected"),
    );
}

test "golden(typecheck): anahtar-sözcüğe-özel parametreye konumsal argüman verilemez" {
    try expectGolden(
        @embedFile("typecheck_cases/err_keyword_only_positional.nox"),
        @embedFile("typecheck_cases/err_keyword_only_positional.expected"),
    );
}

test "golden(typecheck): *liste açma yalnızca *args parametresine bağlanır" {
    try expectGolden(
        @embedFile("typecheck_cases/err_star_call_without_varargs.nox"),
        @embedFile("typecheck_cases/err_star_call_without_varargs.expected"),
    );
}

test "golden(typecheck): ayarlayıcısız @property atanamaz" {
    try expectGolden(
        @embedFile("typecheck_cases/err_property_read_only.nox"),
        @embedFile("typecheck_cases/err_property_read_only.expected"),
    );
}

test "golden(typecheck): @staticmethod self alamaz" {
    try expectGolden(
        @embedFile("typecheck_cases/err_staticmethod_self.nox"),
        @embedFile("typecheck_cases/err_staticmethod_self.expected"),
    );
}

test "golden(typecheck): @classmethod ilk parametre cls olmalı" {
    try expectGolden(
        @embedFile("typecheck_cases/err_classmethod_no_cls.nox"),
        @embedFile("typecheck_cases/err_classmethod_no_cls.expected"),
    );
}

test "golden(typecheck): nonlocal çevreleyen fonksiyonda bağlanmamış ad" {
    try expectGolden(
        @embedFile("typecheck_cases/err_nonlocal_no_binding.nox"),
        @embedFile("typecheck_cases/err_nonlocal_no_binding.expected"),
    );
}

test "golden(typecheck): nonlocal değişken for döngü değişkeni olamaz" {
    try expectGolden(
        @embedFile("typecheck_cases/err_nonlocal_for_var.nox"),
        @embedFile("typecheck_cases/err_nonlocal_for_var.expected"),
    );
}

test "golden(typecheck): yield içeren fonksiyon Iterator[T] ile işaretlenmeli" {
    try expectGolden(
        @embedFile("typecheck_cases/err_yield_without_iterator_annotation.nox"),
        @embedFile("typecheck_cases/err_yield_without_iterator_annotation.expected"),
    );
}

test "golden(typecheck): sözlük açma için **kwargs parametresi gerekir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_dstar_without_kwargs_param.nox"),
        @embedFile("typecheck_cases/err_dstar_without_kwargs_param.expected"),
    );
}

test "golden(typecheck): yalnızca-konumsal parametre anahtar kelimeyle verilemez" {
    try expectGolden(
        @embedFile("typecheck_cases/err_keyword_to_positional_only.nox"),
        @embedFile("typecheck_cases/err_keyword_to_positional_only.expected"),
    );
}

test "golden(typecheck): mixin metodunda super() reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_mixin_super.nox"),
        @embedFile("typecheck_cases/err_mixin_super.expected"),
    );
}

test "golden(typecheck): mixin'de olmayan metoda açık çağrı reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_mixin_unknown_method.nox"),
        @embedFile("typecheck_cases/err_mixin_unknown_method.expected"),
    );
}

test "golden(typecheck): bilinmeyen mixin tabanı reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_unknown_mixin_base.nox"),
        @embedFile("typecheck_cases/err_unknown_mixin_base.expected"),
    );
}

test "golden(typecheck): err_generator_optional_yield" {
    try expectGolden(
        @embedFile("typecheck_cases/err_generator_optional_yield.nox"),
        @embedFile("typecheck_cases/err_generator_optional_yield.expected"),
    );
}

test "golden(typecheck): err_async_for_in_sync_function" {
    try expectGolden(
        @embedFile("typecheck_cases/err_async_for_in_sync_function.nox"),
        @embedFile("typecheck_cases/err_async_for_in_sync_function.expected"),
    );
}

test "golden(typecheck): err_async_for_over_list" {
    try expectGolden(
        @embedFile("typecheck_cases/err_async_for_over_list.nox"),
        @embedFile("typecheck_cases/err_async_for_over_list.expected"),
    );
}

test "golden(typecheck): err_send_needs_generator_annotation" {
    try expectGolden(
        @embedFile("typecheck_cases/err_send_needs_generator_annotation.nox"),
        @embedFile("typecheck_cases/err_send_needs_generator_annotation.expected"),
    );
}

test "golden(typecheck): err_yield_finally_with_return" {
    try expectGolden(
        @embedFile("typecheck_cases/err_yield_finally_with_return.nox"),
        @embedFile("typecheck_cases/err_yield_finally_with_return.expected"),
    );
}

test "golden(typecheck): err_yield_finally_with_break" {
    try expectGolden(
        @embedFile("typecheck_cases/err_yield_finally_with_break.nox"),
        @embedFile("typecheck_cases/err_yield_finally_with_break.expected"),
    );
}

test "golden(typecheck): err_del_signature" {
    try expectGolden(
        @embedFile("typecheck_cases/err_del_signature.nox"),
        @embedFile("typecheck_cases/err_del_signature.expected"),
    );
}

test "golden(typecheck): err_mixin_method_signature" {
    try expectGolden(
        @embedFile("typecheck_cases/err_mixin_method_signature.nox"),
        @embedFile("typecheck_cases/err_mixin_method_signature.expected"),
    );
}

test "golden(typecheck): err_mixin_field_type" {
    try expectGolden(
        @embedFile("typecheck_cases/err_mixin_field_type.nox"),
        @embedFile("typecheck_cases/err_mixin_field_type.expected"),
    );
}

test "golden(typecheck): err_async_with_in_sync_function" {
    try expectGolden(
        @embedFile("typecheck_cases/err_async_with_in_sync_function.nox"),
        @embedFile("typecheck_cases/err_async_with_in_sync_function.expected"),
    );
}

test "golden(typecheck): jeneratör değer döndüremez" {
    try expectGolden(
        @embedFile("typecheck_cases/err_generator_return_value.nox"),
        @embedFile("typecheck_cases/err_generator_return_value.expected"),
    );
}

test "golden(typecheck): Faz FF.6 — Optional'a uyumsuz tip atanması reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_optional_type_mismatch.nox"),
        @embedFile("typecheck_cases/err_optional_type_mismatch.expected"),
    );
}

test "golden(typecheck): Faz GG.3 — 'defer' modül seviyesinde (fonksiyon/metod dışında) reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_defer_outside_function.nox"),
        @embedFile("typecheck_cases/err_defer_outside_function.expected"),
    );
}

test "golden(typecheck): Faz 7 (tekli kalıtım) — override taban sınıftaki imzayla eşleşmezse reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_class_override_signature_mismatch.nox"),
        @embedFile("typecheck_cases/err_class_override_signature_mismatch.expected"),
    );
}

test "golden(typecheck): Faz 7 — bilinmeyen bir taban sınıf adı reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_class_unknown_base.nox"),
        @embedFile("typecheck_cases/err_class_unknown_base.expected"),
    );
}

test "golden(typecheck): Faz 7 — generic sınıf + taban sınıf birlikte reddedilir (v1 kapsamı dışı)" {
    try expectGolden(
        @embedFile("typecheck_cases/err_class_generic_with_base.nox"),
        @embedFile("typecheck_cases/err_class_generic_with_base.expected"),
    );
}

test "golden(typecheck): Faz 7 — 'super()' bir metod gövdesi DIŞINDA reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_class_super_outside_method.nox"),
        @embedFile("typecheck_cases/err_class_super_outside_method.expected"),
    );
}

// Faz 1 decorator (bkz. plan dosyası "Decorator sözdizimi + metadata-tabanlı
// metaprogramming"): checker doğrulama testleri.

test "golden(decorator): argümansız + string-literal argümanlı decorator'lar üst-düzey fonksiyonlarda kabul edilir" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_decorator_basic.nox"),
        @embedFile("typecheck_cases/ok_decorator_basic.expected"),
    );
}

test "golden(decorator): literal-olmayan bir decorator argümanı reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_decorator_non_literal_arg.nox"),
        @embedFile("typecheck_cases/err_decorator_non_literal_arg.expected"),
    );
}

test "golden(decorator): string-listesi argümanında string-olmayan eleman reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_decorator_list_non_string_element.nox"),
        @embedFile("typecheck_cases/err_decorator_list_non_string_element.expected"),
    );
}

test "golden(list-append): geçici köklü alan zinciri (make().a.xs.append) reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_append_chained_field.nox"),
        @embedFile("typecheck_cases/err_append_chained_field.expected"),
    );
}

test "golden(index-call): generic sınıf adındaki yazım hatası eski net mesajı korur (değişken değilse yeniden yazılmaz)" {
    try expectGolden(
        @embedFile("typecheck_cases/err_generic_ctor_typo_keeps_message.nox"),
        @embedFile("typecheck_cases/err_generic_ctor_typo_keeps_message.expected"),
    );
}

test "golden(generic-method): iki tip parametreli generic metod reddedilir (v1 tek tip parametresi)" {
    try expectGolden(
        @embedFile("typecheck_cases/err_generic_method_two_type_params.nox"),
        @embedFile("typecheck_cases/err_generic_method_two_type_params.expected"),
    );
}

test "golden(generic-method): çıkarılamayan tip parametresi açık [Tip] ipucuyla reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_generic_method_uninferable.nox"),
        @embedFile("typecheck_cases/err_generic_method_uninferable.expected"),
    );
}

// v1.30.0 (bkz. plan dosyası "list[T]/dict[K,V]/class — spawn-paylaşımlı
// mutasyonun DERLEME-ZAMANINDA reddi"): bir `spawn` hedefi fonksiyonun
// `list`/`dict`/`class` tipli paylaşılan parametresinin kendi gövdesinde
// mutasyona uğratılması derleme zamanında reddedilir.

test "golden(spawn-shared-mutation): 'spawn' hedefinin list parametresine .append() reddedilir" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/err_spawn_shared_list_append.nox"),
        @embedFile("typecheck_cases/err_spawn_shared_list_append.expected"),
    );
}

test "golden(spawn-shared-mutation): 'spawn' hedefinin list parametresine index-atama (xs[i]=) reddedilir" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/err_spawn_shared_list_index_assign.nox"),
        @embedFile("typecheck_cases/err_spawn_shared_list_index_assign.expected"),
    );
}

test "golden(spawn-shared-mutation): 'spawn' hedefinin dict parametresine index-atama (d[k]=) reddedilir" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/err_spawn_shared_dict_mutation.nox"),
        @embedFile("typecheck_cases/err_spawn_shared_dict_mutation.expected"),
    );
}

test "golden(spawn-shared-mutation): 'spawn' hedefinin class parametresine alan-atama (obj.alan=) reddedilir" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/err_spawn_shared_class_mutation.nox"),
        @embedFile("typecheck_cases/err_spawn_shared_class_mutation.expected"),
    );
}

test "golden(spawn-shared-mutation): spawn-hedefi tespiti METİNSEL sıradan bağımsızdır (fonksiyon çağrıdan SONRA tanımlansa bile yakalanır)" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/err_spawn_target_defined_after_call.nox"),
        @embedFile("typecheck_cases/err_spawn_target_defined_after_call.expected"),
    );
}

test "golden(spawn-shared-mutation): 'spawn' hedefi OLMAYAN sıradan fonksiyonların kendi list/dict/class parametrelerini mutasyona uğratması ETKİLENMEZ (regresyon yok)" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/ok_spawn_shared_mutation_no_spawn_target.nox"),
        @embedFile("typecheck_cases/ok_spawn_shared_mutation_no_spawn_target.expected"),
    );
}

// v1.34.0 (bkz. plan dosyası "SpawnSharedMutation'ı iç içe (nested) alan
// erişimine genelleştirme"): `resolveExprSharedType`nin ARBİTRER derinlikte
// bir attribute zincirini (`b.xs`, `o.inner.xs`, ...) çözebildiğini
// kanıtlayan testler — ESKİDEN "v1 kapsamı DIŞINDA, bilinçli olarak
// yakalanmaz" diye test edilen `b.xs[0]=` deseni ARTIK YAKALANIR (bkz.
// `err_spawn_shared_nested_field_mutation`, YENİDEN ADLANDIRILDI/davranışı
// TERSİNE DÖNDÜ). Çağrı-grafiği tabanlı transitif analiz (bir helper
// fonksiyon ÇAĞRISI ÜZERİNDEN mutasyon) HÂLÂ kapsam DIŞI — AYRI bir test
// bunu KANITLAR.

test "golden(spawn-shared-mutation): TEK seviye iç içe alan (`b.xs[i]=`) ARTIK yakalanır (v1.34.0)" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/err_spawn_shared_nested_field_mutation.nox"),
        @embedFile("typecheck_cases/err_spawn_shared_nested_field_mutation.expected"),
    );
}

test "golden(spawn-shared-mutation): İKİ seviye iç içe sınıf zinciri (`o.inner.xs.append()`) de yakalanır — arbitrer derinlik" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/err_spawn_shared_deep_nested_field_mutation.nox"),
        @embedFile("typecheck_cases/err_spawn_shared_deep_nested_field_mutation.expected"),
    );
}

// GG.20 (bkz. plan dosyası "ASAP güçlendirmesi — Tur 4"): `computeMutatesGraph`
// artık BİR yardımcı fonksiyon ÇAĞRISI üzerinden mutasyonu da (worklist/
// ters-grafik yayılımıyla, ARBİTRER derinlikte) yakalıyor — YUKARIDAKİ
// eski "hâlâ kapsam dışı" testinin SENARYOSU AYNI kaldı, AMA davranışı
// TERSİNE DÖNDÜ (dosya YENİDEN ADLANDIRILDI: err_spawn_shared_transitive_
// mutation_now_caught). Metod çağrıları/dolaylı çağrılar HÂLÂ kapsam
// DIŞI (bkz. plan).
test "golden(spawn-shared-mutation): BİR yardımcı fonksiyon çağrısı üzerinden mutasyon ARTIK yakalanır (v1.44.0, GG.20)" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/err_spawn_shared_transitive_mutation_now_caught.nox"),
        @embedFile("typecheck_cases/err_spawn_shared_transitive_mutation_now_caught.expected"),
    );
}

test "golden(spawn-shared-mutation): İKİ SEVİYELİ yardımcı fonksiyon zinciri üzerinden mutasyon da yakalanır (transitif kanıt)" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/err_spawn_shared_two_level_transitive_mutation.nox"),
        @embedFile("typecheck_cases/err_spawn_shared_two_level_transitive_mutation.expected"),
    );
}

test "golden(spawn-shared-mutation): SALT-OKUNUR bir yardımcı (len() ÇAĞIRAN) hâlâ yakalanmaz — regresyon-yok kanıtı" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/ok_spawn_shared_read_only_helper_not_caught.nox"),
        @embedFile("typecheck_cases/ok_spawn_shared_read_only_helper_not_caught.expected"),
    );
}

// GG.21 (bkz. plan dosyası "ASAP güçlendirmesi — Tur 5"): salt-okunur,
// override EDİLMEYEN (final) bir METOD üzerinden argüman-yönlendirme
// ARTIK yakalanmıyor (v1.44.0'da HER metod çağrısı koşulsuz kaçış/mutasyon
// sayılırdı).
test "golden(spawn-shared-mutation): final (override-suz) bir metoda argüman olarak geçen paylaşılan parametre yakalanmaz" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/ok_spawn_shared_final_method_read_only_not_caught.nox"),
        @embedFile("typecheck_cases/ok_spawn_shared_final_method_read_only_not_caught.expected"),
    );
}

test "golden(spawn-shared-mutation): final bir metodun KENDİSİ mutasyona uğratıyorsa HÂLÂ yakalanır" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/err_spawn_shared_final_method_mutation_caught.nox"),
        @embedFile("typecheck_cases/err_spawn_shared_final_method_mutation_caught.expected"),
    );
}

// KIRMIZI-TAKIM (KRİTİK): `Helper.peek` KENDİSİ salt-okunur AMA `SubHelper`
// ONU override EDİP mutasyona uğratıyor — `peek` bu YÜZDEN final DEĞİL,
// muhafazakâr kalınmalı. `forward(h, xs): h.peek(xs)`nin KENDİSİ bu
// YÜZDEN (metod polimorfik OLDUĞUNDAN) `computeMutatesGraph`nin "çözülemeyen
// çağrı" tohum-yoluna düşer — `worker`nin `forward`u ÇAĞIRMASI ÜZERİNDEN
// BU tohum transitif olarak yayılıp YİNE DE yakalanır.
test "golden(spawn-shared-mutation): KIRMIZI-TAKIM — override edilen bir metot üzerinden yönlendirme muhafazakâr kalır (final YANLIŞ kanıtlanmaz)" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/err_spawn_shared_overridden_method_stays_conservative.nox"),
        @embedFile("typecheck_cases/err_spawn_shared_overridden_method_stays_conservative.expected"),
    );
}

// HH.2 (bkz. plan dosyası "post-spawn çağıran-tarafı mutasyon
// denetleyicisini CFG-farkındalı yapma"): `checkNoPostSpawnCallerMutation`
// ARTIK `if`/`elif`/`else` VE `while`/`for` gövdelerine ÖZYİNELER —
// harici bir incelemenin işaret ettiği, ÖNCEDEN yakalanmayan TAM örnek.
test "golden(post-spawn-caller-mutation): spawn'dan SONRA bir if gövdesi İÇİNDEKİ mutasyon ARTIK yakalanır" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/err_spawn_shared_mutation_inside_if.nox"),
        @embedFile("typecheck_cases/err_spawn_shared_mutation_inside_if.expected"),
    );
}

test "golden(post-spawn-caller-mutation): if gövdesi SADECE okuyorsa regresyon yok" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/ok_spawn_shared_mutation_if_read_only.nox"),
        @embedFile("typecheck_cases/ok_spawn_shared_mutation_if_read_only.expected"),
    );
}

// "İki-geçiş" yaklaşımı: mutasyon döngü gövdesinin BAŞINDA, spawn AYNI
// gövdenin SONUNDA — TEK geçiş bu geri-kenarı KAÇIRIRDI.
test "golden(post-spawn-caller-mutation): döngü geri-kenarındaki mutasyon (gövde başı, spawn gövde sonu) yakalanır" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/err_spawn_shared_mutation_loop_back_edge.nox"),
        @embedFile("typecheck_cases/err_spawn_shared_mutation_loop_back_edge.expected"),
    );
}

test "golden(post-spawn-caller-mutation): elif dalındaki mutasyon da yakalanır" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/err_spawn_shared_mutation_in_elif.nox"),
        @embedFile("typecheck_cases/err_spawn_shared_mutation_in_elif.expected"),
    );
}

// Tasarımın BİLİNÇLİ, kabul edilen aşırı-muhafazakârlığı — bkz. fixture'ın
// KENDİ belge notu.
test "golden(post-spawn-caller-mutation): if İÇİNDE spawn edilen bir paylaşım, if KAPANDIKTAN SONRA da uçuşta sayılır (bilinçli aşırı-muhafazakârlık)" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/err_spawn_shared_mutation_after_if_conservative.nox"),
        @embedFile("typecheck_cases/err_spawn_shared_mutation_after_if_conservative.expected"),
    );
}

// HH.5 (bkz. plan dosyası "v1.51'in [HH.2] post-spawn checker'ında
// fork/merge soundness düzeltmesi"): harici bir incelemenin BULDUĞU,
// v1.51.0/v1.53.0'da SESSİZCE derlenen GERÇEK bir false-negative — bir
// daldaki `await`, TEK, paylaşılan bir durum YÜZÜNDEN KARDEŞ dalın
// mutasyon kontrolünü YANLIŞLIKLA "temizliyordu". Branch-başına klon +
// çıkışta union-birleştirme BUNU ARTIK YAKALAR.
test "golden(post-spawn-caller-mutation): HH.5 — bir daldaki await, kardeş dalın mutasyonunu GİZLEYEMEZ (branch-leak false-negative düzeltmesi)" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/err_spawn_shared_mutation_branch_leak.nox"),
        @embedFile("typecheck_cases/err_spawn_shared_mutation_branch_leak.expected"),
    );
}

test "golden(post-spawn-caller-mutation): HH.5 — TERS yönde de (mutasyon then, await else) yakalanır" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/err_spawn_shared_mutation_branch_leak_reverse.nox"),
        @embedFile("typecheck_cases/err_spawn_shared_mutation_branch_leak_reverse.expected"),
    );
}

test "golden(post-spawn-caller-mutation): HH.5 — hiçbir dalda mutasyon yoksa regresyon yok" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/ok_spawn_shared_mutation_branch_no_leak.nox"),
        @embedFile("typecheck_cases/ok_spawn_shared_mutation_branch_no_leak.expected"),
    );
}

// HH.6 (bkz. plan dosyası "post-spawn checker'ına çoklu-sahip [multi-
// owner] kaynak takibi"): harici bir incelemenin BULDUĞU, v1.54.0'da
// (HH.5) SESSİZCE derlenen GERÇEK bir false-negative — bir kaynağı İKİ
// AYRI spawn PAYLAŞTIĞINDA, BİRİNİN await edilmesi kaynağı TAMAMEN
// "temiz" saymamalı (DİĞER spawn HÂLÂ ÇALIŞIYOR olabilir).
test "golden(post-spawn-caller-mutation): HH.6 — iki task aynı kaynağı paylaşıyor, birini await etmek diğerinin sahipliğini SİLMEZ" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/err_spawn_shared_multi_owner_await_one_mutate.nox"),
        @embedFile("typecheck_cases/err_spawn_shared_multi_owner_await_one_mutate.expected"),
    );
}

test "golden(post-spawn-caller-mutation): HH.6 — her iki task da await edildikten sonra mutasyon güvenlidir" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/ok_spawn_shared_multi_owner_await_both_mutate.nox"),
        @embedFile("typecheck_cases/ok_spawn_shared_multi_owner_await_both_mutate.expected"),
    );
}

test "golden(post-spawn-caller-mutation): HH.6 — fire-and-forget + isimli task aynı kaynağı paylaşırsa isimli task await edilse de HÂLÂ reddedilir" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/err_spawn_shared_fire_and_forget_plus_named_task.nox"),
        @embedFile("typecheck_cases/err_spawn_shared_fire_and_forget_plus_named_task.expected"),
    );
}

// HH.7 (bkz. plan dosyası "post-spawn checker'ına döngü-tekrarlı spawn-
// site kilitlemesi"): harici bir incelemenin BULDUĞU, v1.55.0'da (HH.6)
// SESSİZCE derlenen GERÇEK bir false-negative — döngü GÖVDESİ HER
// iterasyonda AYNI (STATİK) AST-düğümünden spawn ediyor, döngü SONRASI
// TEK bir await SADECE SON iterasyonun task'ını joinliyor.
test "golden(post-spawn-caller-mutation): HH.7 — döngü içinde tekrarlanan spawn-site, döngü sonrası tek bir await ile TEMİZLENEMEZ" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/err_spawn_shared_loop_repeated_site_await_after.nox"),
        @embedFile("typecheck_cases/err_spawn_shared_loop_repeated_site_await_after.expected"),
    );
}

test "golden(post-spawn-caller-mutation): HH.7 — her iterasyon KENDİ task'ını döngü İÇİNDE join ederse regresyon yok" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/ok_spawn_shared_loop_repeated_site_await_inside_iteration.nox"),
        @embedFile("typecheck_cases/ok_spawn_shared_loop_repeated_site_await_inside_iteration.expected"),
    );
}

test "golden(post-spawn-caller-mutation): HH.7 — döngü içinde koşullu await hâlâ yakalanır" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/err_spawn_shared_loop_conditional_await.nox"),
        @embedFile("typecheck_cases/err_spawn_shared_loop_conditional_await.expected"),
    );
}

test "golden(post-spawn-caller-mutation): HH.7 — for döngüsü varyantı da yakalanır" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/err_spawn_shared_for_loop_repeated_site.nox"),
        @embedFile("typecheck_cases/err_spawn_shared_for_loop_repeated_site.expected"),
    );
}

// HH.8 (bkz. plan dosyası "post-spawn checker'ına takma-ad [alias]
// farkındalığı"): harici bir incelemenin BULDUĞU, v1.56.0'da (HH.7)
// SESSİZCE derlenen GERÇEK bir false-negative — checker paylaşılan
// kaynağı DEĞİŞKEN İSMİYLE takip ediyordu, `ys = xs` (GERÇEK aliasing)
// SONRASI `ys` ÜZERİNDEN yapılan bir mutasyon `xs`i spawn'a paylaşan
// checker'ı ATLATABİLİYORDU.
test "golden(post-spawn-caller-mutation): HH.8 — alias (ys=xs) ÜZERİNDEN mutasyon YAKALANIR" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/err_spawn_shared_alias_mutation.nox"),
        @embedFile("typecheck_cases/err_spawn_shared_alias_mutation.expected"),
    );
}

test "golden(post-spawn-caller-mutation): HH.8 — TERS yönde de (spawn alias ile, mutasyon kaynak isimle) yakalanır" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/err_spawn_shared_alias_mutation_reverse.nox"),
        @embedFile("typecheck_cases/err_spawn_shared_alias_mutation_reverse.expected"),
    );
}

test "golden(post-spawn-caller-mutation): HH.8 — sınıf örneği alias'ı ÜZERİNDEN attribute-atama yakalanır" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/err_spawn_shared_alias_class_attribute_mutation.nox"),
        @embedFile("typecheck_cases/err_spawn_shared_alias_class_attribute_mutation.expected"),
    );
}

test "golden(post-spawn-caller-mutation): HH.8 — bağımsız (alias OLMAYAN) iki liste yanlışlıkla reddedilmez" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/ok_spawn_shared_no_alias_independent_lists.nox"),
        @embedFile("typecheck_cases/ok_spawn_shared_no_alias_independent_lists.expected"),
    );
}

// HH.9 (bkz. plan dosyası "post-spawn checker'ının alias-takibindeki 2
// boşluk"): harici bir incelemenin BULDUĞU İKİ boşluk — (1) düz yeniden-
// atama (`ys = xs`, `.var_decl` DEĞİL) alias olarak izlenmiyordu, (2)
// BOŞ liste/dict literalleri kaynak-kimliği ÇAKIŞABİLİYORDU (BENİM KENDİ
// HH.8 hatam — YENİ bir false-positive).
test "golden(post-spawn-caller-mutation): HH.9 — düz yeniden-atama (ys = xs) İLE alias mutasyonu YAKALANIR" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/err_spawn_shared_alias_reassignment.nox"),
        @embedFile("typecheck_cases/err_spawn_shared_alias_reassignment.expected"),
    );
}

test "golden(post-spawn-caller-mutation): HH.9 — bağımsız BOŞ listeler yanlışlıkla reddedilmez (kaynak-kimliği çakışması DÜZELTİLDİ)" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/ok_spawn_shared_independent_empty_lists.nox"),
        @embedFile("typecheck_cases/ok_spawn_shared_independent_empty_lists.expected"),
    );
}

test "golden(post-spawn-caller-mutation): HH.9 — bağımsız BOŞ dict'ler yanlışlıkla reddedilmez" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/ok_spawn_shared_independent_empty_dicts.nox"),
        @embedFile("typecheck_cases/ok_spawn_shared_independent_empty_dicts.expected"),
    );
}

test "golden(post-spawn-caller-mutation): HH.9 — alias SONRASI YENİ bir kaynağa yeniden-atama artık BAĞIMSIZDIR" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/ok_spawn_shared_reassign_alias_then_fresh.nox"),
        @embedFile("typecheck_cases/ok_spawn_shared_reassign_alias_then_fresh.expected"),
    );
}

// HH.10 (bkz. plan dosyası "post-spawn checker'ına dönüş-alias etkileri"):
// bir fonksiyonun dönüş değerinin KENDİ parametrelerinden hangileriyle
// alias OLABİLECEĞİNİN analizi — `identity(xs): return xs` GİBİ bir
// fonksiyonun dönüş değerinin ARTIK KENDİ parametresiyle alias
// SAYILDIĞININ kanıtı (HH.8/HH.9'un KENDİ "Kapsam DIŞI" bölümünde
// BİLİNÇLİ olarak ERTELENMİŞTİ).
test "golden(post-spawn-caller-mutation): HH.10 — identity(xs) dönüşü xs İLE alias, mutasyon YAKALANIR" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/err_spawn_shared_return_alias_identity.nox"),
        @embedFile("typecheck_cases/err_spawn_shared_return_alias_identity.expected"),
    );
}

test "golden(post-spawn-caller-mutation): HH.10 — choose(a,b,flag) İKİ parametrenin UNION'ı, HER İKİSİ de yakalanır" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/err_spawn_shared_return_alias_choose_union.nox"),
        @embedFile("typecheck_cases/err_spawn_shared_return_alias_choose_union.expected"),
    );
}

test "golden(post-spawn-caller-mutation): HH.10 — make() fresh döner, mutasyon GÜVENLİDİR (regresyon-yok)" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/ok_spawn_shared_return_alias_fresh.nox"),
        @embedFile("typecheck_cases/ok_spawn_shared_return_alias_fresh.expected"),
    );
}

// HH.11 (bkz. plan dosyası "return-alias etkilerinin TRANSİTİF/fixpoint
// çözümlenmesi"): HH.10'un KENDİ, BİLİNÇLİ v1 sınırı (transitif çağrı
// çözümlemesi YOK) burada bir Gauss-Seidel fixpoint'e genişletiliyor —
// `wrapper(xs): return helper(xs)` GİBİ zincirler ARTIK unknown YERİNE
// TRANSİTİF olarak `.alias_params` OLARAK çözülüyor.

test "golden(post-spawn-caller-mutation): HH.11 — transitif çağrı (wrapper->helper) ARTIK ÇÖZÜLÜR, mutasyon YAKALANIR" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/err_spawn_shared_return_alias_transitive_two_level.nox"),
        @embedFile("typecheck_cases/err_spawn_shared_return_alias_transitive_two_level.expected"),
    );
}

test "golden(post-spawn-caller-mutation): HH.11 — 3 seviyeli zincir (c,b,a METİNSEL sırayla TANIMLANIR), mutasyon YAKALANIR" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/err_spawn_shared_return_alias_chain3_forward.nox"),
        @embedFile("typecheck_cases/err_spawn_shared_return_alias_chain3_forward.expected"),
    );
}

test "golden(post-spawn-caller-mutation): HH.11 — 3 seviyeli zincir (a,b,c TERS METİNSEL sırayla), fixpoint SIRADAN BAĞIMSIZ, mutasyon YAKALANIR" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/err_spawn_shared_return_alias_chain3_reverse.nox"),
        @embedFile("typecheck_cases/err_spawn_shared_return_alias_chain3_reverse.expected"),
    );
}

test "golden(post-spawn-caller-mutation): HH.11 — karşılıklı özyineleme unknown'da KİLİTLENİR, YENİ false-positive YOK (regresyon-yok)" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/ok_spawn_shared_return_alias_mutual_recursion.nox"),
        @embedFile("typecheck_cases/ok_spawn_shared_return_alias_mutual_recursion.expected"),
    );
}

test "golden(post-spawn-caller-mutation): HH.11 — öz-özyineleme unknown'da KİLİTLENİR, sonsuz döngü YOK (regresyon-yok)" {
    try expectGoldenLlvm(
        @embedFile("typecheck_cases/ok_spawn_shared_return_alias_self_recursion.nox"),
        @embedFile("typecheck_cases/ok_spawn_shared_return_alias_self_recursion.expected"),
    );
}

// v1.30.1 (bkz. plan dosyası "Checker'a ifade-derinliği koruması"):
// `checkExpr`/`checkBinary`nin GERÇEK bir yığın-taşması SIGABRT'ına yol
// açan (`tests/fuzz/lexer_parser_checker_fuzz.zig`nin 2000-derin
// `1+1+1+...` regresyon testi) sınırsız özyinelemesi artık `MAX_EXPR_DEPTH`
// (500) ile derleme-zamanında TEMİZ bir `TooDeeplyNested` hatasına dönüşür.

test "golden(expr-depth): MAX_EXPR_DEPTH'i aşan bir ifade TooDeeplyNested ile temiz reddedilir (çökmez)" {
    try expectGolden(
        @embedFile("typecheck_cases/err_expr_too_deeply_nested.nox"),
        @embedFile("typecheck_cases/err_expr_too_deeply_nested.expected"),
    );
}

test "golden(expr-depth): MAX_EXPR_DEPTH'in ALTINDA, gerçekçi derecede derin bir ifade ETKİLENMEDEN derlenir (regresyon yok)" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_expr_nested_within_depth_limit.nox"),
        @embedFile("typecheck_cases/ok_expr_nested_within_depth_limit.expected"),
    );
}

// Faz F.2 (bkz. plan dosyası "capability sistemi"): `.freestanding`
// profilinde stdlib import allowlist'i. Transitif yakalama (`nox.router`
// gibi allowlist'te OLMAYAN modüllerin KENDİ, allowlist'te de OLMAYAN
// bağımlılıklarının OTOMATİK yakalanması) BU dosyanın (TEK dosya, HİÇ
// stdlib birleştirmesi YAPMAYAN) kapsamı DIŞINDA — `tests/cli/profile_
// test.zig`nin GERÇEK `noxc` alt süreciyle (module_loader'ın GERÇEK
// birleştirmesinden GEÇEREK) doğruladığı bir senaryo.

test "golden(freestanding-profile): 14 izin verilen stdlib modülü SORUNSUZ import edilir" {
    try expectGoldenFreestanding(
        @embedFile("typecheck_cases/ok_freestanding_allowed_imports.nox"),
        @embedFile("typecheck_cases/ok_freestanding_allowed_imports.expected"),
    );
}

test "golden(freestanding-profile): nox.http dogrudan reddedilir" {
    try expectGoldenFreestanding(
        @embedFile("typecheck_cases/err_freestanding_http_forbidden.nox"),
        @embedFile("typecheck_cases/err_freestanding_http_forbidden.expected"),
    );
}

test "golden(freestanding-profile): nox.thread dogrudan reddedilir" {
    try expectGoldenFreestanding(
        @embedFile("typecheck_cases/err_freestanding_thread_forbidden.nox"),
        @embedFile("typecheck_cases/err_freestanding_thread_forbidden.expected"),
    );
}

test "golden(freestanding-profile): nox.fs dogrudan reddedilir" {
    try expectGoldenFreestanding(
        @embedFile("typecheck_cases/err_freestanding_fs_forbidden.nox"),
        @embedFile("typecheck_cases/err_freestanding_fs_forbidden.expected"),
    );
}

// v4 Faz B devamı (bkz. nox-teknik-spesifikasyon.md §3.2xx): `nox.time`
// ARTIK MODÜL-seviyesinde capability-SİZ (SADECE `now_ms`/`sleep_ms`/
// `now`/`instant_now` sembol-seviyesinde `clock` gerektirir) olduğundan
// `import nox.time` ARTIK freestanding'de SERBESTTİR (ÖNCEDEN KOŞULSUZ
// reddediliyordu).
test "golden(freestanding-profile): nox.time serbesttir (ARTIK MODÜL-seviyesinde capability-siz)" {
    try expectGoldenFreestanding(
        @embedFile("typecheck_cases/ok_freestanding_time_allowed.nox"),
        @embedFile("typecheck_cases/ok_freestanding_time_allowed.expected"),
    );
}

// v4 (Faz A madde 1, bkz. nox-teknik-spesifikasyon.md §3.2xx): capability
// modeline geçişten SONRA `nox.random`ın MODÜL-seviyesi capability kümesi
// BOŞTUR (`random.nox`nin KENDİ `extern def`leri OS-bağımsızdır) — bu
// YÜZDEN TEK BAŞINA "OK" DÖNER. v4 Faz B madde 1 SONRASI semver
// düzeltmesi (bkz. nox-teknik-spesifikasyon.md ilgili bölüm): `random.
// nox` ARTIK `nox.math` (capability-gated, GERİ DÖNDÜRÜLDÜ) DEĞİL BİLİNÇLİ
// olarak capability-siz `nox.mathx`i import eder — BU YÜZDEN GERÇEK
// uçtan-uca (module_loader'ın birleştirmesinden GEÇEN) davranış de
// AYNI şekilde capability-sizdir, bkz. `tests/cli/profile_test.zig`nin
// "nox.random ARTIK capability-serbesttir" testi.
test "golden(freestanding-profile): nox.random TEK BASINA (transitif merge OLMADAN) capability-sizdir" {
    try expectGoldenFreestanding(
        @embedFile("typecheck_cases/ok_freestanding_random_allowed_standalone.nox"),
        @embedFile("typecheck_cases/ok_freestanding_random_allowed_standalone.expected"),
    );
}

// v4 Faz B madde 1 SONRASI semver düzeltmesi (bkz. nox-teknik-
// spesifikasyon.md ilgili bölüm): v1.119.0 `libc_math` capability'sini
// KALDIRMIŞTI, AMA bu `nox.math`nin çıplak-çağrı davranışını KIRDIĞINDAN
// (VERSIONING.md ihlali) ESKİ (pre-1.119.0) haline GERİ DÖNDÜRÜLDÜ —
// `libc_math` GERİ GETİRİLDİ, `nox.math` YİNE "libm bağımlılığı"
// GEREKÇESİYLE freestanding'de TAMAMEN REDDEDİLİR.
test "golden(freestanding-profile): nox.math dogrudan reddedilir (libm bagimliligi)" {
    try expectGoldenFreestanding(
        @embedFile("typecheck_cases/err_freestanding_math_forbidden.nox"),
        @embedFile("typecheck_cases/err_freestanding_math_forbidden.expected"),
    );
}

// Libc-bağımsız/nitelikli-SADECE davranış KALICI olarak `nox.mathx`e
// TAŞINDI (bkz. `stdlib/nox/mathx.nox`nin KENDİ belge notu) — bu modül
// HİÇBİR capability GEREKTİRMEZ, freestanding'de de SERBESTTİR.
test "golden(freestanding-profile): nox.mathx serbesttir (libc-bağımsız)" {
    try expectGoldenFreestanding(
        @embedFile("typecheck_cases/ok_freestanding_mathx_allowed.nox"),
        @embedFile("typecheck_cases/ok_freestanding_mathx_allowed.expected"),
    );
}

test "golden(freestanding-profile): varsayilan profil (.hosted) nox.http'yi HALA serbestce kabul eder (regresyon-yok)" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_freestanding_hosted_default_regression.nox"),
        @embedFile("typecheck_cases/ok_freestanding_hosted_default_regression.expected"),
    );
}

// v3 sertleştirme yol haritası, madde 5 (bkz. nox-teknik-spesifikasyon.md
// ilgili bölüm): `nox.arch.x86_64` — YENİ, SİMETRİK "hosted-forbidden"
// mekanizması (`checkHostedImportAllowed`). `.freestanding`de İZİN
// VERİLİR (yukarıdaki allowlist testleriyle AYNI aile), AMA `.hosted`de
// (varsayılan profil) AÇIKÇA REDDEDİLİR — bu TERS yön, hiçbir ÖNCEKİ
// `FREESTANDING_ALLOWED_MODULES` girdisinde YOKTU (hepsi TEK yönlü:
// SADECE freestanding'de kısıtlı, hosted'de HER ZAMAN serbest).

test "golden(freestanding-profile): nox.arch.x86_64 freestanding'de kabul edilir" {
    try expectGoldenFreestanding(
        @embedFile("typecheck_cases/ok_freestanding_arch_x86_64_allowed.nox"),
        @embedFile("typecheck_cases/ok_freestanding_arch_x86_64_allowed.expected"),
    );
}

test "golden(hosted-profile): nox.arch.x86_64 varsayilan (.hosted) profilde reddedilir (ring-0 GKH riski)" {
    try expectGolden(
        @embedFile("typecheck_cases/err_hosted_arch_forbidden.nox"),
        @embedFile("typecheck_cases/err_hosted_arch_forbidden.expected"),
    );
}

test "golden(typecheck): v2.0 madde 4 — sabit-genişlikli tamsayı int ile örtük karışamaz" {
    try expectGolden(
        @embedFile("typecheck_cases/err_fixed_int_mix_with_int.nox"),
        @embedFile("typecheck_cases/err_fixed_int_mix_with_int.expected"),
    );
}

test "golden(typecheck): v2.0 madde 4 — unary '-' işaretsiz bir sabit-genişlikli tipe uygulanamaz" {
    try expectGolden(
        @embedFile("typecheck_cases/err_fixed_int_unary_minus_unsigned.nox"),
        @embedFile("typecheck_cases/err_fixed_int_unary_minus_unsigned.expected"),
    );
}

test "golden(typecheck): v2.0 madde 4 — çıplak literal hedef kind'ın aralığına derleme-zamanında sığmalı" {
    try expectGolden(
        @embedFile("typecheck_cases/err_fixed_int_literal_out_of_range.nox"),
        @embedFile("typecheck_cases/err_fixed_int_literal_out_of_range.expected"),
    );
}

test "golden(typecheck): v2.0 madde 5 — @repr yalnızca \"C\" argümanını kabul eder" {
    try expectGolden(
        @embedFile("typecheck_cases/err_repr_bad_arg.nox"),
        @embedFile("typecheck_cases/err_repr_bad_arg.expected"),
    );
}

test "golden(typecheck): v2.0 madde 5 — alt sınıf, taban sınıfın @repr/@packed durumunu eşleştirmelidir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_repr_base_layout_mismatch.nox"),
        @embedFile("typecheck_cases/err_repr_base_layout_mismatch.expected"),
    );
}

test "golden(typecheck): v2.0 madde 6 — ptr[T] yalnızca bir 'lowlevel:' bloğu içinde kurulabilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_typed_ptr_outside_lowlevel.nox"),
        @embedFile("typecheck_cases/err_typed_ptr_outside_lowlevel.expected"),
    );
}

test "golden(typecheck): v2.0 madde 6 — ptr_write'ın değeri p'nin T'siyle aynı tipte olmalıdır" {
    try expectGolden(
        @embedFile("typecheck_cases/err_typed_ptr_write_wrong_type.nox"),
        @embedFile("typecheck_cases/err_typed_ptr_write_wrong_type.expected"),
    );
}

test "golden(typecheck): v2.0 madde 7 — ptr_read_volatile yalnızca bir 'lowlevel:' bloğu içinde kullanılabilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_volatile_outside_lowlevel.nox"),
        @embedFile("typecheck_cases/err_volatile_outside_lowlevel.expected"),
    );
}

test "golden(typecheck): v2.0 madde 7 — memory_fence yalnızca bir 'lowlevel:' bloğu içinde kullanılabilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_fence_outside_lowlevel.nox"),
        @embedFile("typecheck_cases/err_fence_outside_lowlevel.expected"),
    );
}

test "golden(typecheck): v2.0 madde 7 — ptr_write_volatile'ın değeri p'nin T'siyle aynı tipte olmalıdır" {
    try expectGolden(
        @embedFile("typecheck_cases/err_volatile_write_wrong_type.nox"),
        @embedFile("typecheck_cases/err_volatile_write_wrong_type.expected"),
    );
}

test "golden(typecheck): v2.0 madde 7 — memory_fence argüman almaz" {
    try expectGolden(
        @embedFile("typecheck_cases/err_fence_with_args.nox"),
        @embedFile("typecheck_cases/err_fence_with_args.expected"),
    );
}

test "golden(typecheck): err_enum_generic_non_exhaustive (v2.1.31: golden bağlandı)" {
    try expectGolden(
        @embedFile("typecheck_cases/err_enum_generic_non_exhaustive.nox"),
        @embedFile("typecheck_cases/err_enum_generic_non_exhaustive.expected"),
    );
}

test "golden(typecheck): err_enum_generic_unit_no_context (v2.1.31: golden bağlandı)" {
    try expectGolden(
        @embedFile("typecheck_cases/err_enum_generic_unit_no_context.nox"),
        @embedFile("typecheck_cases/err_enum_generic_unit_no_context.expected"),
    );
}

test "golden(typecheck): err_enum_generic_wrong_instance (v2.1.31: golden bağlandı)" {
    try expectGolden(
        @embedFile("typecheck_cases/err_enum_generic_wrong_instance.nox"),
        @embedFile("typecheck_cases/err_enum_generic_wrong_instance.expected"),
    );
}

test "golden(typecheck): err_enum_match_arity (v2.1.31: golden bağlandı)" {
    try expectGolden(
        @embedFile("typecheck_cases/err_enum_match_arity.nox"),
        @embedFile("typecheck_cases/err_enum_match_arity.expected"),
    );
}

test "golden(typecheck): err_enum_match_nested_not_exhaustive (v2.1.31: golden bağlandı)" {
    try expectGolden(
        @embedFile("typecheck_cases/err_enum_match_nested_not_exhaustive.nox"),
        @embedFile("typecheck_cases/err_enum_match_nested_not_exhaustive.expected"),
    );
}

test "golden(typecheck): err_enum_match_nested_wrong_enum (v2.1.31: golden bağlandı)" {
    try expectGolden(
        @embedFile("typecheck_cases/err_enum_match_nested_wrong_enum.nox"),
        @embedFile("typecheck_cases/err_enum_match_nested_wrong_enum.expected"),
    );
}

test "golden(typecheck): err_enum_match_non_exhaustive (v2.1.31: golden bağlandı)" {
    try expectGolden(
        @embedFile("typecheck_cases/err_enum_match_non_exhaustive.nox"),
        @embedFile("typecheck_cases/err_enum_match_non_exhaustive.expected"),
    );
}

test "golden(typecheck): err_enum_match_refutable_not_exhaustive (v2.1.31: golden bağlandı)" {
    try expectGolden(
        @embedFile("typecheck_cases/err_enum_match_refutable_not_exhaustive.nox"),
        @embedFile("typecheck_cases/err_enum_match_refutable_not_exhaustive.expected"),
    );
}

test "golden(typecheck): err_enum_match_unknown_variant (v2.1.31: golden bağlandı)" {
    try expectGolden(
        @embedFile("typecheck_cases/err_enum_match_unknown_variant.nox"),
        @embedFile("typecheck_cases/err_enum_match_unknown_variant.expected"),
    );
}

test "golden(typecheck): err_enum_match_wrong_enum (v2.1.31: golden bağlandı)" {
    try expectGolden(
        @embedFile("typecheck_cases/err_enum_match_wrong_enum.nox"),
        @embedFile("typecheck_cases/err_enum_match_wrong_enum.expected"),
    );
}

test "golden(typecheck): err_pool_run_entry_has_params (v2.1.31: golden bağlandı)" {
    try expectGolden(
        @embedFile("typecheck_cases/err_pool_run_entry_has_params.nox"),
        @embedFile("typecheck_cases/err_pool_run_entry_has_params.expected"),
    );
}

test "golden(typecheck): err_pool_run_entry_not_async (v2.1.31: golden bağlandı)" {
    try expectGolden(
        @embedFile("typecheck_cases/err_pool_run_entry_not_async.nox"),
        @embedFile("typecheck_cases/err_pool_run_entry_not_async.expected"),
    );
}

test "golden(typecheck): err_pool_run_num_workers_not_int (v2.1.31: golden bağlandı)" {
    try expectGolden(
        @embedFile("typecheck_cases/err_pool_run_num_workers_not_int.nox"),
        @embedFile("typecheck_cases/err_pool_run_num_workers_not_int.expected"),
    );
}

test "golden(typecheck): err_redeclare_task_field_class (v2.1.31: golden bağlandı)" {
    try expectGolden(
        @embedFile("typecheck_cases/err_redeclare_task_field_class.nox"),
        @embedFile("typecheck_cases/err_redeclare_task_field_class.expected"),
    );
}

test "golden(typecheck): ok_pool_run (v2.1.31: golden bağlandı)" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_pool_run.nox"),
        @embedFile("typecheck_cases/ok_pool_run.expected"),
    );
}

test "golden(typecheck): v2.1.38 — list[Task[T]] açık yönlendirici tip hatası" {
    try expectGolden(
        @embedFile("typecheck_cases/err_list_of_task.nox"),
        @embedFile("typecheck_cases/err_list_of_task.expected"),
    );
}

test "golden(typecheck): v2.1.62 — ptr_of lowlevel dışında reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_ptr_of_outside_lowlevel.nox"),
        @embedFile("typecheck_cases/err_ptr_of_outside_lowlevel.expected"),
    );
}

test "golden(typecheck): v2.1.62 — ptr_of geçici ifadeye uygulanamaz" {
    try expectGolden(
        @embedFile("typecheck_cases/err_ptr_of_temporary.nox"),
        @embedFile("typecheck_cases/err_ptr_of_temporary.expected"),
    );
}

test "golden(typecheck): v2.1.62 — ptr_of list[str] için reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_ptr_of_string_list.nox"),
        @embedFile("typecheck_cases/err_ptr_of_string_list.expected"),
    );
}

test "golden(typecheck): v2.1.62 — ptr_of liste olmayan değerde reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_ptr_of_not_a_list.nox"),
        @embedFile("typecheck_cases/err_ptr_of_not_a_list.expected"),
    );
}

test "golden(typecheck): v2.1.62 — ptr_of list[int] kabul edilir" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_ptr_of_list_int.nox"),
        @embedFile("typecheck_cases/ok_ptr_of_list_int.expected"),
    );
}

test "golden(typecheck): v2.1.141 — değişmez tamsayı sabiti hedef sabit-genişlikli tamsayıya SIĞMIYORSA hata" {
    try expectGolden(
        @embedFile("typecheck_cases/err_const_int_overflow_narrowing.nox"),
        @embedFile("typecheck_cases/err_const_int_overflow_narrowing.expected"),
    );
}

test "golden(typecheck): v2.1.141 — yeniden atanan tamsayı değişkeni sabit sayılmaz (örtük daraltma yok)" {
    try expectGolden(
        @embedFile("typecheck_cases/err_const_int_reassigned_not_const.nox"),
        @embedFile("typecheck_cases/err_const_int_reassigned_not_const.expected"),
    );
}

test "golden(typecheck): O1 (v2.2.20) — :=  ':=' modül düzeyinde yasak" {
    try expectGolden(
        @embedFile("typecheck_cases/err_infer_module_level.nox"),
        @embedFile("typecheck_cases/err_infer_module_level.expected"),
    );
}

test "golden(typecheck): O1 (v2.2.20) — :=  boş liste çıkarılamaz" {
    try expectGolden(
        @embedFile("typecheck_cases/err_infer_empty_list.nox"),
        @embedFile("typecheck_cases/err_infer_empty_list.expected"),
    );
}

test "golden(typecheck): O1 (v2.2.20) — :=  boş sözlük çıkarılamaz" {
    try expectGolden(
        @embedFile("typecheck_cases/err_infer_empty_dict.nox"),
        @embedFile("typecheck_cases/err_infer_empty_dict.expected"),
    );
}

test "golden(typecheck): O1 (v2.2.20) — :=  None'dan çıkarılamaz" {
    try expectGolden(
        @embedFile("typecheck_cases/err_infer_none.nox"),
        @embedFile("typecheck_cases/err_infer_none.expected"),
    );
}

test "golden(typecheck): O1 (v2.2.20) — :=  None döndüren çağrı atanamaz" {
    try expectGolden(
        @embedFile("typecheck_cases/err_infer_none_call.nox"),
        @embedFile("typecheck_cases/err_infer_none_call.expected"),
    );
}

test "golden(typecheck): O1 (v2.2.20) — :=  aynı ad farklı tiple yeniden bildirilemez" {
    try expectGolden(
        @embedFile("typecheck_cases/err_infer_redeclare_other_type.nox"),
        @embedFile("typecheck_cases/err_infer_redeclare_other_type.expected"),
    );
}

test "golden(typecheck): O1 (v2.2.20) — :=  atama tip hatası çıkarım satırını belirtir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_infer_assign_mismatch.nox"),
        @embedFile("typecheck_cases/err_infer_assign_mismatch.expected"),
    );
}

test "golden(typecheck): O1 (v2.2.20) — :=  nonlocal değişken açık tip ister" {
    try expectGolden(
        @embedFile("typecheck_cases/err_infer_nonlocal_needs_type.nox"),
        @embedFile("typecheck_cases/err_infer_nonlocal_needs_type.expected"),
    );
}

test "golden(typecheck): O1 (v2.2.20) — :=  çıkarımlı yerel bildirimler tip denetiminden geçer" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_infer_decl.nox"),
        @embedFile("typecheck_cases/ok_infer_decl.expected"),
    );
}

test "golden(typecheck): dil yüzeyi (v2.2.21) — `global x` modül düzeyi olmayan ad reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_global_unknown.nox"),
        @embedFile("typecheck_cases/err_global_unknown.expected"),
    );
}

test "golden(typecheck): dil yüzeyi (v2.2.21) — dil yüzeyi 1 kısayolları tip denetiminden geçer" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_lang_surface_1.nox"),
        @embedFile("typecheck_cases/ok_lang_surface_1.expected"),
    );
}

test "golden(typecheck): dil yüzeyi 2 (v2.2.22) — takma ad döngüsü reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_type_alias_cycle.nox"),
        @embedFile("typecheck_cases/err_type_alias_cycle.expected"),
    );
}

test "golden(typecheck): GPT-6 P2.1 — özyinelemeli takma ad (type A = list[A]) gerçek döngü olarak reddedilir" {
    try expectGolden(
        @embedFile("typecheck_cases/err_type_alias_self.nox"),
        @embedFile("typecheck_cases/err_type_alias_self.expected"),
    );
}

test "golden(typecheck): GPT-6 P2.1 — 40 halkalı DÖNGÜSÜZ takma ad zinciri meşrudur (eski 24 derinlik sınırı yanlış hata veriyordu)" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_type_alias_long_chain.nox"),
        @embedFile("typecheck_cases/ok_type_alias_long_chain.expected"),
    );
}

test "golden(typecheck): selfhost dogfood D1.6 — çağrı sonrası özellik daraltması düşer" {
    try expectGolden(
        @embedFile("typecheck_cases/err_optional_attr_bad_call.nox"),
        @embedFile("typecheck_cases/err_optional_attr_bad_call.expected"),
    );
}

test "golden(typecheck): selfhost dogfood D1.6 — özelliğe atama daraltmayı düşürür" {
    try expectGolden(
        @embedFile("typecheck_cases/err_optional_attr_bad_assign.nox"),
        @embedFile("typecheck_cases/err_optional_attr_bad_assign.expected"),
    );
}

test "golden(typecheck): selfhost dogfood D1.6 — skaler Optional özellik daraltılmaz (kutulu temsil)" {
    try expectGolden(
        @embedFile("typecheck_cases/err_optional_attr_bad_scalar.nox"),
        @embedFile("typecheck_cases/err_optional_attr_bad_scalar.expected"),
    );
}

test "golden(typecheck): dil yüzeyi 2 (v2.2.22) — aynı takma ad iki kez tanımlanamaz" {
    try expectGolden(
        @embedFile("typecheck_cases/err_type_alias_duplicate.nox"),
        @embedFile("typecheck_cases/err_type_alias_duplicate.expected"),
    );
}

test "golden(typecheck): dil yüzeyi 2 (v2.2.22) — takma adlar tip denetiminden geçer" {
    try expectGolden(
        @embedFile("typecheck_cases/ok_type_alias.nox"),
        @embedFile("typecheck_cases/ok_type_alias.expected"),
    );
}

test "golden(typecheck): v2.2.113 — 'from m import Sınıf' ardından 'Sınıf' değer olarak: yerel sınıf gibi 'undefined variable' (önceden panik)" {
    try expectGolden(
        @embedFile("typecheck_cases/err_from_import_class_as_value.nox"),
        @embedFile("typecheck_cases/err_from_import_class_as_value.expected"),
    );
}

test "golden(typecheck): v2.2.113 — 'from m import JenerikSınıf' değer olarak: 'undefined variable' (önceden panik)" {
    try expectGolden(
        @embedFile("typecheck_cases/err_from_import_generic_class_as_value.nox"),
        @embedFile("typecheck_cases/err_from_import_generic_class_as_value.expected"),
    );
}

test "golden(typecheck): v2.2.114 — elif daraltması yalnız önceki koşulların YANLIŞ tarafından gelir (if x is not None ... elif: x daraltılmaz)" {
    try expectGolden(
        @embedFile("typecheck_cases/err_elif_narrowing_no_leak.nox"),
        @embedFile("typecheck_cases/err_elif_narrowing_no_leak.expected"),
    );
}

test "golden(typecheck): v2.2.114 — async jenerik (protokol parametreli) işlev de yalnız spawn ile başlatılır" {
    try expectGolden(
        @embedFile("typecheck_cases/err_async_generic_direct_call.nox"),
        @embedFile("typecheck_cases/err_async_generic_direct_call.expected"),
    );
}

test "golden(typecheck): v2.2.117 — modül değişkenine yazan işlev varsa koruma sonrası daraltma yapılmaz (Pulse NOX-TYPE-002)" {
    try expectGolden(
        @embedFile("typecheck_cases/err_module_guard_writer_fn.nox"),
        @embedFile("typecheck_cases/err_module_guard_writer_fn.expected"),
    );
}

test "golden(typecheck): v2.2.117 — üst düzeyde yeniden atanan modül değişkeni koruma sonrası daraltılmaz (Pulse NOX-TYPE-002)" {
    try expectGolden(
        @embedFile("typecheck_cases/err_module_guard_reassigned.nox"),
        @embedFile("typecheck_cases/err_module_guard_reassigned.expected"),
    );
}
