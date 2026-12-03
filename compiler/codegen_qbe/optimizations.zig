//! QBE codegen backend'inin optimizasyon kümesi — bkz. plan dosyası "QBE
//! codegen backend'ini alt modüllere bölme". Burada TOPLANANLAR: mod_cache
//! CSE (`Codegen.mod_cache`nin belge notu), bounds-check elision tespiti
//! (`for`/`while` ikisi İçin) VE `str_len_cache` döngü-değişmezi önbelleği.
//! `genMod`/`adjustModSign` DE burada — CSE'nin KENDİ ait olduğu yer.

const std = @import("std");
const ast = @import("../parser/ast.zig");
const types = @import("types.zig");
const abi = @import("abi.zig");
const codegen = @import("codegen.zig");

const Codegen = codegen.Codegen;
const QbeType = types.QbeType;
const Value = types.Value;
const ModCacheEntry = types.ModCacheEntry;
const LocalDecl = types.LocalDecl;
const CodegenError = abi.CodegenError;

/// Faz GG.5: bir isim BU gövde İÇİNDE YENİDEN atanıyorsa (doğrudan
/// `assign`/`var_decl` gölgelemesi/`for` döngü değişkeni/`except ... as
/// name`/`with ... as name` İLE) `strlen` önbelleğine ADAY OLAMAZ —
/// aksi halde önbelleklenen uzunluk BAYATLAR (`s = s2` SONRASI `s[i]`
/// hâlâ ESKİ `s`nin uzunluğunu kullanırdı). Bilinçli MUHAFAZAKÂR:
/// SADECE BU gövdedeki (iç içe döngüler DAHİL, ama bu gövdenin DIŞINDA
/// DEĞİL) atamalara bakar — `enterStrLenCacheScope`in HER döngü
/// GİRİŞİNDE bu taramayı TAZE çalıştırması, iç içe bir döngünün KENDİ
/// (dıştaki gövdede reddedilen bir ismi, o ad İÇ döngüde YENİDEN
/// atanmıyorsa) BAĞIMSIZ olarak önbelleklemesine olanak tanır.
pub fn collectReassignedNames(body: []const ast.Stmt, reassigned: *std.StringHashMapUnmanaged(void), allocator: std.mem.Allocator) CodegenError!void {
    for (body) |stmt| {
        switch (stmt.kind) {
            .assign => |a| if (a.target == .identifier) try reassigned.put(allocator, a.target.identifier, {}),
            .var_decl => |v| try reassigned.put(allocator, v.name, {}),
            .if_stmt => |s| {
                try collectReassignedNames(s.then_body, reassigned, allocator);
                for (s.elif_clauses) |ec| try collectReassignedNames(ec.body, reassigned, allocator);
                if (s.else_body) |eb| try collectReassignedNames(eb, reassigned, allocator);
            },
            .while_stmt => |s| try collectReassignedNames(s.body, reassigned, allocator),
            .for_stmt => |s| {
                try reassigned.put(allocator, s.var_name, {});
                try collectReassignedNames(s.body, reassigned, allocator);
            },
            .try_stmt => |s| {
                try collectReassignedNames(s.try_body, reassigned, allocator);
                for (s.except_clauses) |ec| {
                    if (ec.bind_name) |bn| try reassigned.put(allocator, bn, {});
                    try collectReassignedNames(ec.body, reassigned, allocator);
                }
                if (s.finally_body) |fb| try collectReassignedNames(fb, reassigned, allocator);
            },
            .lowlevel_stmt => |s| try collectReassignedNames(s.body, reassigned, allocator),
            .with_stmt => |s| {
                if (s.binding) |b| try reassigned.put(allocator, b, {});
                try collectReassignedNames(s.body, reassigned, allocator);
            },
            .expr_stmt, .return_stmt, .raise_stmt, .del_stmt, .func_def, .class_def, .protocol_def, .extern_def, .pass_stmt, .break_stmt, .continue_stmt, .import_stmt, .from_import_stmt, .type_alias, .defer_stmt => {},
        }
    }
}

/// Faz GG.5: gövdede (herhangi bir derinlikte) bir `func_def` (iç içe
/// closure) VARSA `true` döner — BU durumda `enterStrLenCacheScope`
/// TÜM önbellekleme fırsatını (closure'ın YAKALANAN bir ismi kapanış
/// SIRASINDA/SONRASINDA nasıl ele aldığı bu turun kapsamı DIŞINDA
/// AYRICA analiz EDİLMEDİĞİNDEN) BİLİNÇLİ VE MUHAFAZAKÂR biçimde
/// TAMAMEN atlar.
pub fn bodyHasNestedFuncDef(body: []const ast.Stmt) bool {
    for (body) |stmt| {
        switch (stmt.kind) {
            .func_def => return true,
            .if_stmt => |s| {
                if (bodyHasNestedFuncDef(s.then_body)) return true;
                for (s.elif_clauses) |ec| if (bodyHasNestedFuncDef(ec.body)) return true;
                if (s.else_body) |eb| if (bodyHasNestedFuncDef(eb)) return true;
            },
            .while_stmt => |s| if (bodyHasNestedFuncDef(s.body)) return true,
            .for_stmt => |s| if (bodyHasNestedFuncDef(s.body)) return true,
            .try_stmt => |s| {
                if (bodyHasNestedFuncDef(s.try_body)) return true;
                for (s.except_clauses) |ec| if (bodyHasNestedFuncDef(ec.body)) return true;
                if (s.finally_body) |fb| if (bodyHasNestedFuncDef(fb)) return true;
            },
            .lowlevel_stmt => |s| if (bodyHasNestedFuncDef(s.body)) return true,
            .with_stmt => |s| if (bodyHasNestedFuncDef(s.body)) return true,
            else => {},
        }
    }
    return false;
}

/// GG.12 (bkz. nox-teknik-spesifikasyon.md §3.66): `expr` içinde (HERHANGİ
/// bir derinlikte) `name` adlı bir tanımlayıcı GEÇİYOR mu? `nameUsedUnsafely`
/// İçin çekirdek — `ast.Expr`nin TÜM varyantlarını AÇIKÇA ele alır (sessiz
/// `else => false` YOK): eksik bırakılan bir dal burada YANLIŞ bir
/// "kullanılmıyor" sonucuna (ve dolayısıyla GÜVENSİZ bir eleme kararına)
/// yol açardı — `detectWhileBoundsElideCtx`nin AKSİNE (orada eksik kapsam
/// sadece fırsatı KAÇIRIR), bu YÜZDEN burada TAM kapsam ZORUNLUDUR.
pub fn exprMentionsName(expr: ast.Expr, name: []const u8) bool {
    return switch (expr) {
        .int_lit, .float_lit, .bool_lit, .string_lit, .bytes_lit, .none_lit => false,
        .identifier => |n| std.mem.eql(u8, n, name),
        .unary => |u| exprMentionsName(u.operand.*, name),
        .kwarg => |k| exprMentionsName(k.value.*, name),
        .ternary => |t| exprMentionsName(t.cond.*, name) or exprMentionsName(t.then_expr.*, name) or exprMentionsName(t.else_expr.*, name),
        .binary => |b| exprMentionsName(b.left.*, name) or exprMentionsName(b.right.*, name),
        .call => |c| callMentionsName(c, name),
        .attribute => |a| exprMentionsName(a.obj.*, name),
        .list_comp => |lc| blk: {
            if (exprMentionsName(lc.elem.*, name)) break :blk true;
            for (lc.clauses) |cl| {
                switch (cl) {
                    .for_clause => |fc| {
                        if (exprMentionsName(fc.iterable, name)) break :blk true;
                    },
                    .if_clause => |ce| {
                        if (exprMentionsName(ce, name)) break :blk true;
                    },
                }
            }
            break :blk false;
        },
        .dict_comp => |dc| blk: {
            if (exprMentionsName(dc.key.*, name)) break :blk true;
            if (exprMentionsName(dc.value.*, name)) break :blk true;
            for (dc.clauses) |cl| {
                switch (cl) {
                    .for_clause => |fc| {
                        if (exprMentionsName(fc.iterable, name)) break :blk true;
                    },
                    .if_clause => |ce| {
                        if (exprMentionsName(ce, name)) break :blk true;
                    },
                }
            }
            break :blk false;
        },
        .lambda => |lam| exprMentionsName(lam.body.*, name),
        .slice => |sl| exprMentionsName(sl.obj.*, name) or (if (sl.lo) |x| exprMentionsName(x.*, name) else false) or (if (sl.hi) |x| exprMentionsName(x.*, name) else false) or (if (sl.step) |x| exprMentionsName(x.*, name) else false),
        .index => |idx| exprMentionsName(idx.obj.*, name) or exprMentionsName(idx.index.*, name),
        .list_lit => |items| blk: {
            for (items) |it| if (exprMentionsName(it, name)) break :blk true;
            break :blk false;
        },
        .tuple_lit => |items| blk: {
            for (items) |it| if (exprMentionsName(it, name)) break :blk true;
            break :blk false;
        },
        .dict_lit => |pairs| blk: {
            for (pairs) |p| {
                if (exprMentionsName(p.key, name)) break :blk true;
                if (exprMentionsName(p.value, name)) break :blk true;
            }
            break :blk false;
        },
        .await_expr => |e| exprMentionsName(e.*, name),
        .spawn_expr => |e| exprMentionsName(e.*, name),
        .generic_construct => |gc| blk: {
            for (gc.args) |a| if (exprMentionsName(a, name)) break :blk true;
            break :blk false;
        },
    };
}

fn callMentionsName(c: ast.Call, name: []const u8) bool {
    if (exprMentionsName(c.callee.*, name)) return true;
    for (c.args) |a| if (exprMentionsName(a, name)) return true;
    return false;
}

/// GG.12: `body` içinde `name`in, DOĞRUDAN bir `for_stmt`nin ÜST-DÜZEY
/// iterable'ı (`for x in name:`) OLMAYAN HERHANGİ BİR kullanımı var mı?
/// `selfFieldSnapshotEligible`nin (e) adımı İçin — "TEK kullanım for
/// iterable'ı" garantisi BURADA doğrulanır. `ast.Stmt`nin TÜM varyantları
/// AÇIKÇA ele alınır (`exprMentionsName`İLE AYNI TAM-kapsam gerekçesi).
/// İç içe bir `func_def` (closure `name`i YAKALAYABİLİR — bilinmeyen
/// kapsam) HER ZAMAN "güvensiz" SAYILIR.
fn nameUsedUnsafely(body: []const ast.Stmt, name: []const u8) bool {
    for (body) |stmt| {
        switch (stmt.kind) {
            .var_decl => |v| if (exprMentionsName(v.value, name)) return true,
            .assign => |a| {
                if (exprMentionsName(a.target, name)) return true;
                if (exprMentionsName(a.value, name)) return true;
            },
            .expr_stmt => |e| if (exprMentionsName(e, name)) return true,
            .return_stmt => |maybe_e| {
                if (maybe_e) |e| if (exprMentionsName(e, name)) return true;
            },
            .raise_stmt => |e| if (exprMentionsName(e, name)) return true,
            .del_stmt => |e| if (exprMentionsName(e, name)) return true,
            .if_stmt => |f| {
                if (exprMentionsName(f.cond, name)) return true;
                if (nameUsedUnsafely(f.then_body, name)) return true;
                for (f.elif_clauses) |ec| {
                    if (exprMentionsName(ec.cond, name)) return true;
                    if (nameUsedUnsafely(ec.body, name)) return true;
                }
                if (f.else_body) |eb| if (nameUsedUnsafely(eb, name)) return true;
            },
            .while_stmt => |w| {
                if (exprMentionsName(w.cond, name)) return true;
                if (nameUsedUnsafely(w.body, name)) return true;
            },
            .for_stmt => |f| {
                const iterable_is_direct_match = f.iterable == .identifier and std.mem.eql(u8, f.iterable.identifier, name);
                if (!iterable_is_direct_match and exprMentionsName(f.iterable, name)) return true;
                if (nameUsedUnsafely(f.body, name)) return true;
            },
            .try_stmt => |t| {
                if (nameUsedUnsafely(t.try_body, name)) return true;
                for (t.except_clauses) |ec| if (nameUsedUnsafely(ec.body, name)) return true;
                if (t.finally_body) |fb| if (nameUsedUnsafely(fb, name)) return true;
            },
            .lowlevel_stmt => |ll| if (nameUsedUnsafely(ll.body, name)) return true,
            .with_stmt => |w| {
                if (exprMentionsName(w.ctx_expr, name)) return true;
                if (nameUsedUnsafely(w.body, name)) return true;
            },
            .func_def => return true,
            .defer_stmt => |d| if (callMentionsName(d.call, name)) return true,
            .pass_stmt, .break_stmt, .continue_stmt, .class_def, .protocol_def, .extern_def, .import_stmt, .from_import_stmt, .type_alias => {},
        }
    }
    return false;
}

/// GG.12: `body` içinde `self.<field_name>`e (doğrudan `self.<alan> =
/// ...` biçiminde) bir YENİDEN ATAMA var mı? `selfFieldSnapshotEligible`nin
/// (c) adımı İçin. İç içe bir `func_def` (closure `self`i YAKALAYIP alanı
/// değiştirebilir) HER ZAMAN "yeniden atanmış" SAYILIR (güvenli taraf).
fn fieldReassignedInBody(body: []const ast.Stmt, field_name: []const u8) bool {
    for (body) |stmt| {
        switch (stmt.kind) {
            .assign => |a| {
                if (a.target == .attribute) {
                    const t = a.target.attribute;
                    if (t.obj.* == .identifier and std.mem.eql(u8, t.obj.identifier, "self") and std.mem.eql(u8, t.attr, field_name)) return true;
                }
            },
            .if_stmt => |f| {
                if (fieldReassignedInBody(f.then_body, field_name)) return true;
                for (f.elif_clauses) |ec| if (fieldReassignedInBody(ec.body, field_name)) return true;
                if (f.else_body) |eb| if (fieldReassignedInBody(eb, field_name)) return true;
            },
            .while_stmt => |w| if (fieldReassignedInBody(w.body, field_name)) return true,
            .for_stmt => |f| if (fieldReassignedInBody(f.body, field_name)) return true,
            .try_stmt => |t| {
                if (fieldReassignedInBody(t.try_body, field_name)) return true;
                for (t.except_clauses) |ec| if (fieldReassignedInBody(ec.body, field_name)) return true;
                if (t.finally_body) |fb| if (fieldReassignedInBody(fb, field_name)) return true;
            },
            .lowlevel_stmt => |ll| if (fieldReassignedInBody(ll.body, field_name)) return true,
            .with_stmt => |w| if (fieldReassignedInBody(w.body, field_name)) return true,
            .func_def => return true,
            else => {},
        }
    }
    return false;
}

/// GG.12: `v.name`in KENDİ bildirim satırından SONRA GERÇEKTEN yeniden
/// atanıp/gölgelenmediğini kontrol eder. `collectReassignedNames`in
/// KENDİSİ KULLANILAMAZ — o fonksiyon HER `var_decl`i (BİR ismin İLK/TEK
/// bildirimi DAHİL) "yeniden atama" SAYAR (GG.5'teki KULLANIM deseninde
/// zararsızdır, çünkü ORADA izlenen isim HER ZAMAN bir PARAMETRE, gövde
/// İÇİNDE ASLA bildirilmez) — BURADA İSE `name` TAM OLARAK gövdede
/// bildirilen isim OLDUĞUNDAN `collectReassignedNames` HER ZAMAN `true`
/// dönerdi (yanlış-pozitif, optimizasyonun HİÇ tetiklenmemesine yol açar).
/// Bu YÜZDEN SADECE gerçek bir yeniden-atama/gölgeleme (`.assign`/for
/// döngü değişkeni/`except ... as`/`with ... as`) arar, `var_decl`in
/// KENDİSİNİ SAYMAZ (`varDeclCountForName`in `!= 1` kontrolü ZATEN aynı
/// isimle İKİNCİ bir `var_decl`i ayrıca ELİYOR).
fn nameReassignedAfterDecl(body: []const ast.Stmt, name: []const u8) bool {
    for (body) |stmt| {
        switch (stmt.kind) {
            .assign => |a| if (a.target == .identifier and std.mem.eql(u8, a.target.identifier, name)) return true,
            .for_stmt => |f| {
                if (std.mem.eql(u8, f.var_name, name)) return true;
                if (nameReassignedAfterDecl(f.body, name)) return true;
            },
            .if_stmt => |f| {
                if (nameReassignedAfterDecl(f.then_body, name)) return true;
                for (f.elif_clauses) |ec| if (nameReassignedAfterDecl(ec.body, name)) return true;
                if (f.else_body) |eb| if (nameReassignedAfterDecl(eb, name)) return true;
            },
            .while_stmt => |w| if (nameReassignedAfterDecl(w.body, name)) return true,
            .try_stmt => |t| {
                if (nameReassignedAfterDecl(t.try_body, name)) return true;
                for (t.except_clauses) |ec| {
                    if (ec.bind_name) |bn| if (std.mem.eql(u8, bn, name)) return true;
                    if (nameReassignedAfterDecl(ec.body, name)) return true;
                }
                if (t.finally_body) |fb| if (nameReassignedAfterDecl(fb, name)) return true;
            },
            .lowlevel_stmt => |ll| if (nameReassignedAfterDecl(ll.body, name)) return true,
            .with_stmt => |w| {
                if (w.binding) |b| if (std.mem.eql(u8, b, name)) return true;
                if (nameReassignedAfterDecl(w.body, name)) return true;
            },
            .func_def => return true,
            else => {},
        }
    }
    return false;
}

/// GG.12: `body` (TAM gövde) içinde `name` adlı bir `var_decl`in KAÇ KEZ
/// geçtiğini sayar — `selfFieldSnapshotEligible`nin AYNI adın (ör. iki
/// farklı `if`/`else` dalında) BELİRSİZ/çelişkili biçimde İKİ KEZ
/// bildirilmesi durumunda GÜVENLİ tarafta kalması İçin (tek bir `VarInfo`
/// girdisi HER İKİ bildirime de karşılık geldiğinden — bkz. `self.vars`in
/// "son yazan kazanır" HashMap semantiği).
fn varDeclCountForName(body: []const ast.Stmt, name: []const u8) usize {
    var count: usize = 0;
    for (body) |stmt| {
        switch (stmt.kind) {
            .var_decl => |v| if (std.mem.eql(u8, v.name, name)) {
                count += 1;
            },
            .if_stmt => |f| {
                count += varDeclCountForName(f.then_body, name);
                for (f.elif_clauses) |ec| count += varDeclCountForName(ec.body, name);
                if (f.else_body) |eb| count += varDeclCountForName(eb, name);
            },
            .while_stmt => |w| count += varDeclCountForName(w.body, name),
            .for_stmt => |f| count += varDeclCountForName(f.body, name),
            .try_stmt => |t| {
                count += varDeclCountForName(t.try_body, name);
                for (t.except_clauses) |ec| count += varDeclCountForName(ec.body, name);
                if (t.finally_body) |fb| count += varDeclCountForName(fb, name);
            },
            .lowlevel_stmt => |ll| count += varDeclCountForName(ll.body, name),
            .with_stmt => |w| count += varDeclCountForName(w.body, name),
            else => {},
        }
    }
    return count;
}

/// GG.12 (bkz. nox-teknik-spesifikasyon.md §3.66): `Box.sum()`daki
/// `local_items: list[int] = self.items` gibi bir `var_decl`in — `self`in
/// bir alanının salt-okunur, TEK-kullanım (bir `for` döngüsünün iterable'ı)
/// bir kopyası olduğu, dolayısıyla retain/release'inin TAMAMEN GEREKSİZ
/// olduğu — kanıtlanıp KANITLANAMADIĞINI belirler. TÜM koşullar
/// sağlanmazsa (belirsizlikte) `false` döner (mevcut davranış KORUNUR) —
/// `detectWhileBoundsElideCtx`in "dar, yerel, deyim-başına, belirsizlikte
/// null'a düş" deseniyle AYNI disiplin.
pub fn selfFieldSnapshotEligible(self: *Codegen, v: ast.VarDecl, locals: []const LocalDecl, body: []const ast.Stmt) CodegenError!bool {
    // `self` (Codegen) burada KULLANILMIYOR — diğer `optimizations.zig`
    // yardımcılarıyla (ör. `detectWhileBoundsElideCtx`) AYNI çağrı
    // imzasını KORUMAK İçin bilinçli olarak TUTULDU (`markBorrowedFieldLocals`
    // KENDİSİ bir `Codegen` metodu OLDUĞUNDAN `self.selfFieldSnapshotEligible(...)`
    // ŞEKLİNDE ÇAĞRILIR).
    _ = self;
    // (a) v.value TAM OLARAK `self.<alan>` biçiminde olmalı.
    if (v.value != .attribute) return false;
    const attr = v.value.attribute;
    if (attr.obj.* != .identifier or !std.mem.eql(u8, attr.obj.identifier, "self")) return false;

    // (b) `self` bilinen, parametre-olan bir sınıf örneği olmalı.
    // `Codegen.findLocal`in DÖNDÜRDÜĞÜ `TypeInfo` `is_param`ı taşımaz —
    // burada `LocalDecl`in KENDİSİ gerekir, bu YÜZDEN listenin en SONUNDAN
    // (gölgeleme İçin AYNI "en son eşleşen kazanır" kuralı) elle aranır.
    const self_decl: LocalDecl = blk: {
        var i = locals.len;
        while (i > 0) {
            i -= 1;
            if (std.mem.eql(u8, locals[i].name, "self")) break :blk locals[i];
        }
        return false;
    };
    if (self_decl.info.heap != .class or !self_decl.is_param) return false;

    // `v.name` gövdede BİRDEN FAZLA `var_decl` İLE bildirilmişse (ör. bir
    // `if`/`else`nin İKİ dalında AYRI AYRI), TEK bir `VarInfo` girdisi HER
    // İKİSİNE de karşılık geleceğinden (bkz. `varDeclCountForName`nin
    // belge notu) BELİRSİZLİK var — GÜVENLİ tarafta kal.
    if (varDeclCountForName(body, v.name) != 1) return false;

    // (c) alan BU metodun gövdesinde HİÇ yeniden atanmıyor.
    if (fieldReassignedInBody(body, attr.attr)) return false;

    // (d) `v.name` normal bir yeniden-atamayla GÖLGELENMİYOR/değişmiyor
    // (bkz. `nameReassignedAfterDecl`nin belge notu — `collectReassigned
    // Names` BURADA KULLANILAMAZ, KENDİ `var_decl` bildirimini de "yeniden
    // atama" SAYARDI).
    if (nameReassignedAfterDecl(body, v.name)) return false;

    // (e) `v.name`in TEK kullanımı bir `for` döngüsünün iterable'ı olmalı
    // — başka HERHANGİ bir kullanım (return/çağrı argümanı/bir alana-
    // listeye-dict'e yazma/iç içe `def` tarafından yakalanma) `false`a düşer.
    if (nameUsedUnsafely(body, v.name)) return false;

    return true;
}

/// GG.12: `full_body` (metodun TAM gövdesi, HER derinlikte SABİT — sadece
/// `selfFieldSnapshotEligible`nin (c)/(e) adımları İçin taşınır) İçindeki
/// HERHANGİ bir derinlikteki `var_decl`leri BULUP uygun olanları `locals`
/// İÇİNDEKİ karşılık gelen `LocalDecl.borrowed_field`i İŞARETLER. AYRI,
/// İKİNCİ bir geçiş olarak tasarlandı — `collectLocals`in KENDİ imzasına
/// DOKUNMAZ (patlama yarıçapı SADECE `genMethod`e, `self`i OLAN TEK codegen
/// yoluna, daralır).
pub fn markBorrowedFieldLocals(self: *Codegen, locals: *std.ArrayListUnmanaged(LocalDecl), body: []const ast.Stmt, full_body: []const ast.Stmt) CodegenError!void {
    for (body) |stmt| {
        switch (stmt.kind) {
            .var_decl => |v| {
                if (try selfFieldSnapshotEligible(self, v, locals.items, full_body)) {
                    for (locals.items) |*l| {
                        if (std.mem.eql(u8, l.name, v.name)) {
                            l.borrowed_field = true;
                            break;
                        }
                    }
                }
            },
            .if_stmt => |f| {
                try markBorrowedFieldLocals(self, locals, f.then_body, full_body);
                for (f.elif_clauses) |ec| try markBorrowedFieldLocals(self, locals, ec.body, full_body);
                if (f.else_body) |eb| try markBorrowedFieldLocals(self, locals, eb, full_body);
            },
            .while_stmt => |w| try markBorrowedFieldLocals(self, locals, w.body, full_body),
            .for_stmt => |f| try markBorrowedFieldLocals(self, locals, f.body, full_body),
            .try_stmt => |t| {
                try markBorrowedFieldLocals(self, locals, t.try_body, full_body);
                for (t.except_clauses) |ec| try markBorrowedFieldLocals(self, locals, ec.body, full_body);
                if (t.finally_body) |fb| try markBorrowedFieldLocals(self, locals, fb, full_body);
            },
            .lowlevel_stmt => |ll| try markBorrowedFieldLocals(self, locals, ll.body, full_body),
            .with_stmt => |w| try markBorrowedFieldLocals(self, locals, w.body, full_body),
            else => {},
        }
    }
}

/// v1.142.15: `body` içinde bir `return <name>` (çıplak tanımlayıcı) var mı — bu durumda yerelin
/// sahipliği çağırana devredilir (borrowed bir yerel için retain gerekir), bu yüzden elenir.
fn nameReturnedBare(body: []const ast.Stmt, name: []const u8) bool {
    for (body) |stmt| {
        switch (stmt.kind) {
            .return_stmt => |maybe_e| if (maybe_e) |e| {
                if (e == .identifier and std.mem.eql(u8, e.identifier, name)) return true;
            },
            .if_stmt => |f| {
                if (nameReturnedBare(f.then_body, name)) return true;
                for (f.elif_clauses) |ec| if (nameReturnedBare(ec.body, name)) return true;
                if (f.else_body) |eb| if (nameReturnedBare(eb, name)) return true;
            },
            .while_stmt => |w| if (nameReturnedBare(w.body, name)) return true,
            .for_stmt => |f| if (nameReturnedBare(f.body, name)) return true,
            .try_stmt => |t| {
                if (nameReturnedBare(t.try_body, name)) return true;
                for (t.except_clauses) |ec| if (nameReturnedBare(ec.body, name)) return true;
                if (t.finally_body) |fb| if (nameReturnedBare(fb, name)) return true;
            },
            .lowlevel_stmt => |ll| if (nameReturnedBare(ll.body, name)) return true,
            .with_stmt => |w| if (nameReturnedBare(w.body, name)) return true,
            else => {},
        }
    }
    return false;
}

/// v1.142.15 (ikili ağaç benchmark'ı: `l: Node | None = node.left` yerel alias'larının
/// retain/release çiftleri her düğümü "olası döngü kökü" yapıyordu): fonksiyon yığını
/// HİÇ DEĞİŞTİRMİYORSA (`heap_readonly`: alan/eleman ataması, mutasyonlu metod, bilinmeyen/IO
/// çağrısı yok; çağrılan her şey de öyle), bir PARAMETREYE dayalı `x = P.f1.f2…` alan-zinciri
/// kopyası parametrenin sahibi (çağıran) tarafından fonksiyon boyunca CANLI tutulur —
/// retain/release GEREKSİZdir. Koşullar: P yeniden atanmaz; `x` tek bildirim, yeniden atanmaz,
/// çıplak `return x` yok; iç içe `def` yok. (Alan okuması HER ZAMAN alias'tır — taze değer
/// üretmez, bu yüzden release'i atlamak sızıntı yapmaz.)
pub fn markBorrowedAliasLocals(self: *Codegen, locals: *std.ArrayListUnmanaged(LocalDecl), full_body: []const ast.Stmt, func_sym: []const u8) CodegenError!void {
    if (!self.heap_readonly.contains(func_sym)) return;
    if (bodyHasNestedFuncDef(full_body)) return;
    var reassigned: std.StringHashMapUnmanaged(void) = .empty;
    defer reassigned.deinit(self.allocator);
    try collectReassignedNames(full_body, &reassigned, self.allocator);
    try markAliasStmts(locals, full_body, full_body, &reassigned);
}

fn markAliasStmts(locals: *std.ArrayListUnmanaged(LocalDecl), body: []const ast.Stmt, full_body: []const ast.Stmt, reassigned: *const std.StringHashMapUnmanaged(void)) CodegenError!void {
    for (body) |stmt| {
        switch (stmt.kind) {
            .var_decl => |v| {
                if (aliasBorrowEligible(v, locals.items, full_body, reassigned)) {
                    var i = locals.items.len;
                    while (i > 0) {
                        i -= 1;
                        if (std.mem.eql(u8, locals.items[i].name, v.name)) {
                            locals.items[i].borrowed_field = true;
                            break;
                        }
                    }
                }
            },
            .if_stmt => |f| {
                try markAliasStmts(locals, f.then_body, full_body, reassigned);
                for (f.elif_clauses) |ec| try markAliasStmts(locals, ec.body, full_body, reassigned);
                if (f.else_body) |eb| try markAliasStmts(locals, eb, full_body, reassigned);
            },
            .while_stmt => |w| try markAliasStmts(locals, w.body, full_body, reassigned),
            .for_stmt => |f| try markAliasStmts(locals, f.body, full_body, reassigned),
            .try_stmt => |t| {
                try markAliasStmts(locals, t.try_body, full_body, reassigned);
                for (t.except_clauses) |ec| try markAliasStmts(locals, ec.body, full_body, reassigned);
                if (t.finally_body) |fb| try markAliasStmts(locals, fb, full_body, reassigned);
            },
            .lowlevel_stmt, .with_stmt => {}, // arena/with kapsamları: dokunma
            else => {},
        }
    }
}

fn aliasBorrowEligible(v: ast.VarDecl, locals: []const LocalDecl, full_body: []const ast.Stmt, reassigned: *const std.StringHashMapUnmanaged(void)) bool {
    // Değer: parametreye dayalı en az bir alan hop'u.
    if (v.value != .attribute) return false;
    var root: ast.Expr = v.value;
    while (root == .attribute) root = root.attribute.obj.*;
    if (root != .identifier) return false;
    const root_name = root.identifier;
    if (reassigned.contains(root_name)) return false;
    var root_ok = false;
    var i = locals.len;
    while (i > 0) {
        i -= 1;
        if (std.mem.eql(u8, locals[i].name, root_name)) {
            root_ok = locals[i].is_param and locals[i].info.heap == .class and !locals[i].arena;
            break;
        }
    }
    if (!root_ok) return false;

    // Yerel: heap-yönetimli, tek bildirim, yeniden atanmıyor, çıplak return edilmiyor.
    var decl_ok = false;
    i = locals.len;
    while (i > 0) {
        i -= 1;
        if (std.mem.eql(u8, locals[i].name, v.name)) {
            decl_ok = !locals[i].is_param and !locals[i].arena and abi.isHeapManaged(locals[i].info.heap);
            break;
        }
    }
    if (!decl_ok) return false;
    if (varDeclCountForName(full_body, v.name) != 1) return false;
    if (nameReassignedAfterDecl(full_body, v.name)) return false;
    if (nameReturnedBare(full_body, v.name)) return false;
    return true;
}

// ---------------------------------------------------------------------------------------------------------------------------------------------
// B1/I6 (2.3, `project/b1-arc-asap-analizi-2026-11-17.md`): "SON KULLANIMDA SAHİPLİK TAŞIMA" (move). Taze bir değere (çağrı/kurucu/literal sonucu) bağlı yerel `x`, ya da bir inline-edilen çağrıda
// taze bir geçici argümanla beslenen parametre, `x`in SON kullanımı basit-`__init__`li (yalnızca `self.alan = parametre` atamaları) bir sınıf kurucusunun argümanıysa, kurucu alana yazarken retain
// yapmak ve sonra `x`i kapsam sonunda/çağrıdan sonra release etmek yerine sahiplik alana TAŞINIR (retain/release çifti ve her çiftin döngü-toplayıcı olası-kök kaydı yok olur). Taşıma noktasında
// `x`in yuvası SIFIRLANIR: kapsam sonu/yeniden-bildirim release'leri boş işaretçiyi atlar, dolayısıyla koşullu/yinelenen yollar dinamik olarak güvenlidir. Analiz yalnızca "bu ad, bu noktadan SONRA
// hiçbir yoldan okunmaz" garantisini verir (ön-sıra son anma + aynı döngü/try/with bağlamı + iç içe def yok).
const MoveItem = struct { stmt: ?ast.Stmt = null, mentions: bool = false, ctx: usize = 0, decl: bool = false };

fn moveItemsFromBody(body: []const ast.Stmt, name: []const u8, ctx: usize, items: *std.ArrayListUnmanaged(MoveItem), a: std.mem.Allocator) std.mem.Allocator.Error!void {
    for (body) |stmt| {
        switch (stmt.kind) {
            .var_decl => |v| try items.append(a, .{ .stmt = stmt, .mentions = exprMentionsName(v.value, name), .ctx = ctx, .decl = std.mem.eql(u8, v.name, name) }),
            .assign => |as| try items.append(a, .{ .stmt = stmt, .mentions = exprMentionsName(as.target, name) or exprMentionsName(as.value, name), .ctx = ctx }),
            .expr_stmt => |e| try items.append(a, .{ .stmt = stmt, .mentions = exprMentionsName(e, name), .ctx = ctx }),
            .return_stmt => |me| try items.append(a, .{ .stmt = stmt, .mentions = if (me) |e| exprMentionsName(e, name) else false, .ctx = ctx }),
            .raise_stmt => |e| try items.append(a, .{ .mentions = exprMentionsName(e, name), .ctx = ctx }),
            .del_stmt => |e| try items.append(a, .{ .mentions = exprMentionsName(e, name), .ctx = ctx }),
            .defer_stmt => |d| try items.append(a, .{ .mentions = callMentionsName(d.call, name), .ctx = ctx }),
            .if_stmt => |f| {
                try items.append(a, .{ .mentions = exprMentionsName(f.cond, name), .ctx = ctx });
                try moveItemsFromBody(f.then_body, name, ctx, items, a);
                for (f.elif_clauses) |ec| {
                    try items.append(a, .{ .mentions = exprMentionsName(ec.cond, name), .ctx = ctx });
                    try moveItemsFromBody(ec.body, name, ctx, items, a);
                }
                if (f.else_body) |eb| try moveItemsFromBody(eb, name, ctx, items, a);
            },
            .while_stmt => |w| {
                const lc = @intFromPtr(w.body.ptr) | 1;
                try items.append(a, .{ .mentions = exprMentionsName(w.cond, name), .ctx = lc });
                try moveItemsFromBody(w.body, name, lc, items, a);
            },
            .for_stmt => |f| {
                try items.append(a, .{ .mentions = exprMentionsName(f.iterable, name), .ctx = ctx });
                try moveItemsFromBody(f.body, name, @intFromPtr(f.body.ptr) | 1, items, a);
            },
            .try_stmt => |t| {
                const tc = @intFromPtr(t.try_body.ptr) | 1;
                try moveItemsFromBody(t.try_body, name, tc, items, a);
                for (t.except_clauses) |ec| try moveItemsFromBody(ec.body, name, tc, items, a);
                if (t.finally_body) |fb| try moveItemsFromBody(fb, name, tc, items, a);
            },
            .lowlevel_stmt => |ll| try moveItemsFromBody(ll.body, name, @intFromPtr(ll.body.ptr) | 1, items, a),
            .with_stmt => |w| {
                try items.append(a, .{ .mentions = exprMentionsName(w.ctx_expr, name), .ctx = ctx });
                try moveItemsFromBody(w.body, name, @intFromPtr(w.body.ptr) | 1, items, a);
            },
            else => {},
        }
    }
}

/// `expr` basit-`__init__`li bir sınıf kurucu çağrısıysa ve `name` bu çağrının BİR argümanı olarak (kimlik olarak, tam bir kez, başka hiçbir argümanda anılmadan) geçiyorsa, o argüman
/// ifadesinin tanımlayıcı işaretçisini (`@intFromPtr(name.ptr)`: kaynak metindeki tekil olay) döndürür. İlgili parametre `__init__`te TAM BİR kez saklanmalıdır (çift saklama ⇒ çift sahiplik gerekir).
fn ctorMoveKey(self: *Codegen, expr: ast.Expr, name: []const u8) ?usize {
    if (expr != .call) return null;
    const c = expr.call;
    if (c.callee.* != .identifier) return null;
    const cname = c.callee.identifier;
    const cinfo = self.classes.get(cname) orelse return null;
    if (!(cinfo.has_init and cinfo.simple_init_ok)) return null;
    const owner = cinfo.init_owner orelse return null;
    if (!std.mem.eql(u8, owner, cname)) return null;
    if (cinfo.init_params.len != c.args.len) return null;
    var found: ?usize = null;
    for (c.args, 0..) |arg, k| {
        if (arg == .identifier and std.mem.eql(u8, arg.identifier, name)) {
            if (found != null) return null;
            found = k;
        } else if (exprMentionsName(arg, name)) return null;
    }
    const k = found orelse return null;
    var stores: usize = 0;
    for (cinfo.simple_init) |st| {
        if (st.param_index) |pi| if (pi == k) {
            stores += 1;
        };
    }
    if (stores != 1) return null;
    return @intFromPtr(c.args[k].identifier.ptr);
}

/// Kurucu dışı tüketim noktaları: `xs.append(name)` (alıcıda `name` anılmıyor) ve `hedef = name` (hedef alan/eleman/dict anahtarı ataması; hedefte `name` anılmıyor). İkisi de değeri retain edip saklar;
/// taşıma bu retain'i ve çağıranın sonraki release'ini ortadan kaldırır (kancası `retainIfAliasing`, kullanılmayan yollar için zararsızdır: anahtar hiç eşleşmezse taşıma olmaz).
fn storeMoveKey(stmt: ast.Stmt, name: []const u8) ?usize {
    switch (stmt.kind) {
        .expr_stmt => |e| {
            if (e != .call) return null;
            const c = e.call;
            if (c.callee.* != .attribute) return null;
            const att = c.callee.attribute;
            if (!std.mem.eql(u8, att.attr, "append") or c.args.len != 1) return null;
            if (c.args[0] != .identifier or !std.mem.eql(u8, c.args[0].identifier, name)) return null;
            if (exprMentionsName(att.obj.*, name)) return null;
            return @intFromPtr(c.args[0].identifier.ptr);
        },
        .assign => |as| {
            if (as.target != .attribute and as.target != .index) return null;
            if (as.value != .identifier or !std.mem.eql(u8, as.value.identifier, name)) return null;
            if (exprMentionsName(as.target, name)) return null;
            return @intFromPtr(as.value.identifier.ptr);
        },
        else => return null,
    }
}

fn stmtMoveKey(self: *Codegen, stmt: ast.Stmt, name: []const u8) ?usize {
    const ctor_key = switch (stmt.kind) {
        .return_stmt => |me| if (me) |e| ctorMoveKey(self, e, name) else null,
        .var_decl => |v| ctorMoveKey(self, v.value, name),
        .assign => |as| if (exprMentionsName(as.target, name)) null else ctorMoveKey(self, as.value, name),
        .expr_stmt => |e| ctorMoveKey(self, e, name),
        else => null,
    };
    if (ctor_key) |k| return k;
    return storeMoveKey(stmt, name);
}

/// `body` içinde `name`in tek taşıma noktasını arar (bkz. blok notu). `is_param`: ad bir parametredir (bildirimi yok; taşıma noktası fonksiyon üst bağlamında olmalı). Bulunamazsa `null`.
pub fn findCtorMoveSite(self: *Codegen, body: []const ast.Stmt, name: []const u8, is_param: bool) ?usize {
    if (bodyHasNestedFuncDef(body)) return null;
    var arena = std.heap.ArenaAllocator.init(self.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var items: std.ArrayListUnmanaged(MoveItem) = .empty;
    moveItemsFromBody(body, name, 0, &items, a) catch return null;
    var last: ?usize = null;
    var decl: ?usize = null;
    for (items.items, 0..) |it, i| {
        if (it.mentions) last = i;
        if (it.decl) {
            if (decl != null) return null; // birden çok bildirim
            decl = i;
        }
    }
    const l = last orelse return null;
    const item = items.items[l];
    const stmt = item.stmt orelse return null;
    if (is_param) {
        if (item.ctx != 0 or decl != null) return null;
    } else {
        const d = decl orelse return null;
        if (d >= l) return null;
        if (items.items[d].ctx != item.ctx) return null;
        // bildirim çıplak (kendi değerinde `name`i anmayan) taze bir ifadeyle yapılmalı
        const dstmt = items.items[d].stmt orelse return null;
        if (dstmt.kind != .var_decl) return null;
        const dv = dstmt.kind.var_decl;
        if (!abi.isTemporaryExpr(dv.value) or exprMentionsName(dv.value, name)) return null;
    }
    if (nameReassignedAfterDecl(body, name)) return null;
    return stmtMoveKey(self, stmt, name);
}

fn bodyHasEarlyExitOrGuard(body: []const ast.Stmt) bool {
    for (body) |stmt| {
        switch (stmt.kind) {
            .return_stmt, .raise_stmt, .try_stmt, .with_stmt, .defer_stmt, .lowlevel_stmt, .func_def => return true,
            .if_stmt => |f| {
                if (bodyHasEarlyExitOrGuard(f.then_body)) return true;
                for (f.elif_clauses) |ec| if (bodyHasEarlyExitOrGuard(ec.body)) return true;
                if (f.else_body) |eb| if (bodyHasEarlyExitOrGuard(eb)) return true;
            },
            .while_stmt => |w| if (bodyHasEarlyExitOrGuard(w.body)) return true,
            .for_stmt => |f| if (bodyHasEarlyExitOrGuard(f.body)) return true,
            else => {},
        }
    }
    return false;
}

/// B1/I6 (devam): istisna fırlatmayan (`init_is_safe`), erken çıkışsız, basit olmayan bir `__init__`in hangi heap parametrelerini ÜST DÜZEY bir deyimde son kullanımda tükettiğini hesaplar
/// (bkz. `Codegen.init_consumed`). Tüketilen parametre her zaman (koşulsuz) tüketilir: çıkışa giden başka yol yoktur, bu yüzden tüketen klonda param release'i gerekmez.
pub fn computeInitConsumed(self: *Codegen, cd: ast.ClassDef) CodegenError!void {
    var init_fd: ?ast.FuncDef = null;
    for (cd.methods) |m| {
        if (std.mem.eql(u8, m.name, "__init__")) init_fd = m;
    }
    const m = init_fd orelse return;
    const cinfo = self.classes.get(cd.name) orelse return;
    if (!cinfo.has_init or cinfo.simple_init_ok or !cinfo.init_is_safe) return;
    const owner = cinfo.init_owner orelse return;
    if (!std.mem.eql(u8, owner, cd.name)) return;
    if (m.params.len < 1 or cinfo.init_params.len != m.params.len - 1) return;
    if (bodyHasEarlyExitOrGuard(m.body)) return;
    const n = m.params.len - 1;
    const consumed = try self.allocator.alloc(bool, n);
    @memset(consumed, false);
    var keys: std.ArrayListUnmanaged(usize) = .empty;
    for (0..n) |k| {
        const p = m.params[1 + k];
        const info = cinfo.init_params[k];
        if (!abi.isHeapManaged(info.heap) or info.heap == .boxed_scalar) continue;
        const key = findCtorMoveSite(self, m.body, p.name, true) orelse continue;
        var top_level = false;
        for (m.body) |st| {
            if (stmtMoveKey(self, st, p.name)) |k2| {
                if (k2 == key) top_level = true;
            }
        }
        if (!top_level) continue;
        consumed[k] = true;
        try keys.append(self.allocator, key);
    }
    if (keys.items.len == 0) return;
    try self.init_consumed.put(self.allocator, cd.name, .{ .consumed = consumed, .keys = try keys.toOwnedSlice(self.allocator) });
}

/// B1/I6 (genel işlevler/metodlar): serbest işlevlerin ve (kalıtıma katılmayan sınıfların, `__init__` dışı) metodlarının hangi heap parametrelerini SON kullanımda tükettiğini hesaplar (`Codegen.func_consumed`).
/// `__init__` için `computeInitConsumed` ayrıdır. Klon, tüketilen parametreleri sahipli yerel gibi ele aldığından erken çıkış/istisna kısıtı yoktur (tüketilmeyen yollarda çıkışta bırakılır).
fn consumedForParams(self: *Codegen, body: []const ast.Stmt, params: []const ast.Param, infos: []const types.TypeInfo, key: []const u8) CodegenError!void {
    if (params.len != infos.len) return;
    if (bodyHasNestedFuncDef(body)) return;
    const consumed = try self.allocator.alloc(bool, params.len);
    @memset(consumed, false);
    var keys: std.ArrayListUnmanaged(usize) = .empty;
    for (params, 0..) |p, k| {
        const info = infos[k];
        if (!abi.isHeapManaged(info.heap) or info.heap == .boxed_scalar) continue;
        const site = findCtorMoveSite(self, body, p.name, true) orelse continue;
        consumed[k] = true;
        try keys.append(self.allocator, site);
    }
    if (keys.items.len == 0) return;
    try self.func_consumed.put(self.allocator, key, .{ .consumed = consumed, .keys = try keys.toOwnedSlice(self.allocator) });
}

pub fn computeFuncConsumed(self: *Codegen, module: ast.Module, extra_functions: []const ast.FuncDef, extra_classes: []const ast.ClassDef) CodegenError!void {
    for (module.body) |stmt| {
        switch (stmt.kind) {
            .func_def => |fd| try funcConsumedFor(self, fd),
            .class_def => |cd| try classConsumedFor(self, cd),
            else => {},
        }
    }
    for (extra_functions) |fd| try funcConsumedFor(self, fd);
    for (extra_classes) |cd| try classConsumedFor(self, cd);
}

fn funcConsumedFor(self: *Codegen, fd: ast.FuncDef) CodegenError!void {
    if (fd.is_async) return;
    const sig = self.functions.get(fd.name) orelse return;
    try consumedForParams(self, fd.body, fd.params, sig.params, fd.name);
}

fn classConsumedFor(self: *Codegen, cd: ast.ClassDef) CodegenError!void {
    if (cd.type_params.len != 0) return;
    const cinfo = self.classes.get(cd.name) orelse return;
    if (cinfo.has_vtable) return;
    for (cd.methods) |m| {
        if (m.is_async or std.mem.eql(u8, m.name, "__init__") or m.params.len < 1) continue;
        const minfo = cinfo.methods.get(m.name) orelse continue;
        if (!std.mem.eql(u8, minfo.owner, cd.name)) continue;
        const key = try std.fmt.allocPrint(self.allocator, "{s}_{s}", .{ cd.name, m.name });
        try consumedForParams(self, m.body, m.params[1..], minfo.sig.params, key);
    }
}

/// Bir fonksiyon/metod gövdesindeki taze-bağlı yerellerin taşıma noktalarını `self.move_sites`e yazar (idempotent).
pub fn markMoveSites(self: *Codegen, full_body: []const ast.Stmt) CodegenError!void {
    try markMoveSitesIn(self, full_body, full_body);
}

fn markMoveSitesIn(self: *Codegen, body: []const ast.Stmt, full_body: []const ast.Stmt) CodegenError!void {
    for (body) |stmt| {
        switch (stmt.kind) {
            .var_decl => |v| {
                if (findCtorMoveSite(self, full_body, v.name, false)) |key| try self.move_sites.put(self.allocator, key, {});
            },
            .if_stmt => |f| {
                try markMoveSitesIn(self, f.then_body, full_body);
                for (f.elif_clauses) |ec| try markMoveSitesIn(self, ec.body, full_body);
                if (f.else_body) |eb| try markMoveSitesIn(self, eb, full_body);
            },
            .while_stmt => |w| try markMoveSitesIn(self, w.body, full_body),
            .for_stmt => |f| try markMoveSitesIn(self, f.body, full_body),
            .try_stmt => |t| {
                try markMoveSitesIn(self, t.try_body, full_body);
                for (t.except_clauses) |ec| try markMoveSitesIn(self, ec.body, full_body);
                if (t.finally_body) |fb| try markMoveSitesIn(self, fb, full_body);
            },
            .with_stmt => |w| try markMoveSitesIn(self, w.body, full_body),
            else => {},
        }
    }
}

/// `loop_var`: `for x in ...` döngüsünün değişkeni — her yinelemede yeniden atandığı için ASLA döngü-değişmez DEĞİLDİR.
pub fn collectLoopInvariantStrBases(self: *Codegen, body: []const ast.Stmt, loop_var: ?[]const u8) CodegenError!std.StringHashMapUnmanaged(void) {
    var result: std.StringHashMapUnmanaged(void) = .empty;
    if (bodyHasNestedFuncDef(body)) return result;
    var candidates: std.StringHashMapUnmanaged(void) = .empty;
    try self.collectIndexStrBasesStmts(body, &candidates);
    var reassigned: std.StringHashMapUnmanaged(void) = .empty;
    try collectReassignedNames(body, &reassigned, self.allocator);
    var it = candidates.keyIterator();
    while (it.next()) |k| {
        if (loop_var) |lv| if (std.mem.eql(u8, lv, k.*)) continue;
        if (!reassigned.contains(k.*)) try result.put(self.allocator, k.*, {});
    }
    return result;
}

pub const StrLenCacheScope = struct {
    added_names: []const []const u8,
};

/// Faz GG.9: bkz. `bounds_elide_ctx`in belge notu.
pub const BoundsElideCtx = struct { list_name: []const u8, idx_var: []const u8 };

/// v2.0.3: döngü girişinde bir kez yüklenen satır (`base[index]`).
pub const HoistedRow = struct { base: []const u8, index: []const u8, value: Value };

pub const RowKey = struct { base: []const u8, index: []const u8 };

/// Bounds-check elemesi (`bounds_elide_ctx`) ÖNCEDEN yalnızca `for i in
/// range(len(xs)): ... xs[i] ...` idiomunu (bkz. `detectBoundsElideCtx`)
/// tanıyordu — elle yazılmış eşdeğer bir `while` deseni (`benchmarks/
/// compare/lowlevel_arena.nox`nin `while j < 8: ... nums[j] ...` gibi)
/// hiç faydalanamıyordu (bkz. `benchmarks/RESULTS.md`nin darboğaz
/// analizi, 2026-07-22). Bu, AYNI güvenlik ÇITASINI (idx HER ZAMAN
/// `[0, üst_sınır)` ARALIĞINDA, KANITLANABİLİR biçimde) `while` için
/// GENELLEŞTİRİR — for-range'in KENDİ yapısal garantilerinin (0'dan
/// başlar, TAM 1 artar, ASLA atlanmaz) YERİNE burada SÖZDİZİMSEL
/// desen eşleştirmeyle DOĞRULANMASI gerekir:
///
/// 1. `w`den HEMEN ÖNCEKİ (AYNI gövde listesinde) deyim TAM OLARAK
///    `IDX: int = 0` (bir `var_decl`, `int_lit(0)` değeriyle) OLMALIDIR.
/// 2. `w.cond` TAM OLARAK `IDX < ÜST_SINIR` biçiminde olmalıdır.
/// 3. `ÜST_SINIR` YA `len(LIST_NAME)` (HER ZAMAN güvenli — çalışma
///    zamanında TAZE okunur) YA DA LIST_NAME'in EN SON (bu deyimden
///    ÖNCE, AYNI gövdede) bir `list_lit` İLE kurulduğu VE o literalin
///    eleman SAYISINA TAM OLARAK eşit bir `int_lit` olmalıdır (bkz.
///    `lastListLiteralLenBefore`) — LIST_NAME, `w.body` İÇİNDE `[IDX]`
///    İLE indekslenen TEK adaydır (bkz. `findListIndexedByVar`).
/// 4. `w.body`nin SON deyimi TAM OLARAK `IDX = IDX + 1` olmalı VE
///    `IDX` bunun DIŞINDA gövde İÇİNDE HİÇ yeniden atanmamalıdır —
///    for-range'in "TAM 1 artar, asla atlanmaz" garantisinin elle
///    yazılmış KARŞILIĞI.
/// 5. `LIST_NAME` `w.body` İÇİNDE yeniden atanmamalı (`collectReassigned
///    Names`, `detectBoundsElideCtx` İLE AYNI disiplin), İÇ İÇE bir
///    `func_def` (closure) OLMAMALIDIR (`bodyHasNestedFuncDef`).
///
/// HERHANGİ bir adım BAŞARISIZ olursa `null` döner (GÜVENLİ, MUHAFAZAKÂR
/// geri düşüş — sınır kontrolü NORMAL şekilde üretilir, bkz. `detectBounds
/// ElideCtx`in AYNI ilkesi). Nox'ta `break`/`continue` OLMADIĞINDAN
/// (gövde HER ZAMAN baştan sona TAM çalışır) bu desen eşleştirme,
/// for-range'in kendi garantileriyle AYNI güvenlik düzeyini sağlar.
pub fn detectWhileBoundsElideCtx(self: *Codegen, stmts: []const ast.Stmt, i: usize, w: ast.WhileStmt) CodegenError!?BoundsElideCtx {
    if (w.cond != .binary) return null;
    const cond_b = w.cond.binary;
    if (cond_b.op != .lt) return null;
    if (cond_b.left.* != .identifier) return null;
    const idx_var = cond_b.left.identifier;

    // `idx_var`in `w`den ÖNCE 0'a eşitlendiğini doğrula — bkz. adım 1.
    // AYRI bir statement (ör. `inner: int = 0`) `idx_var`in kendi
    // bildirimi İLE `while` ARASINA GİREBİLİR (`lowlevel_arena.nox`nin
    // GERÇEK deseni TAM OLARAK budur) — bu yüzden "HEMEN ÖNCEKİ deyim"
    // YERİNE, `idx_var`e DOKUNAN EN SON deyim GERİYE doğru taranır.
    const idx_init = lastAssignedIntLiteral(stmts, i, idx_var) orelse return null;
    if (idx_init != 0) return null;

    const list_name: []const u8 = blk: {
        if (cond_b.right.* == .call) {
            const c = cond_b.right.call;
            if (c.callee.* != .identifier or !std.mem.eql(u8, c.callee.identifier, "len")) return null;
            if (c.args.len != 1 or c.args[0] != .identifier) return null;
            const name = c.args[0].identifier;
            const vi = self.vars.get(name) orelse return null;
            if (vi.heap != .list and vi.heap != .str) return null;
            break :blk name;
        }
        if (cond_b.right.* == .int_lit) {
            const upper = cond_b.right.int_lit;
            const name = findListIndexedByVar(w.body, idx_var) orelse return null;
            const vi = self.vars.get(name) orelse return null;
            if (vi.heap != .list) return null;
            const known_len = lastListLiteralLenBefore(stmts, i, name) orelse return null;
            if (@as(i64, @intCast(known_len)) != upper) return null;
            break :blk name;
        }
        return null;
    };

    if (!whileBodyEndsWithIncrement(w.body, idx_var)) return null;
    if (bodyHasNestedFuncDef(w.body)) return null;
    var reassigned: std.StringHashMapUnmanaged(void) = .empty;
    try collectReassignedNames(w.body, &reassigned, self.allocator);
    if (reassigned.contains(list_name)) return null;
    // `idx_var`in SON deyim (artırma) DIŞINDA yeniden atanmadığını
    // doğrula — `collectReassignedNames`in TÜM gövdeyi (SON deyim
    // DAHİL) taraması normal koşulda `idx_var`ı HER ZAMAN bulur (artırma
    // deyiminin kendisi bir atamadır), bu yüzden gövdenin SON deyimi
    // HARİÇ TUTULARAK ayrıca taranır.
    var reassigned_excl_last: std.StringHashMapUnmanaged(void) = .empty;
    try collectReassignedNames(w.body[0 .. w.body.len - 1], &reassigned_excl_last, self.allocator);
    if (reassigned_excl_last.contains(idx_var)) return null;

    return .{ .list_name = list_name, .idx_var = idx_var };
}

/// `body` İçinde `LIST[idx_var]` biçiminde (LIST bir `list[T]` yereli)
/// indekslenen TEK bir adı arar — bkz. `detectWhileBoundsElideCtx`nin
/// belge notu, adım 3. Yalnızca en yaygın deyim/ifade biçimlerini
/// GEZER (`func_def`/`try`/`with`/`lowlevel` İÇİNE İNMEZ) — eksik
/// kapsam yalnızca eleme fırsatını KAÇIRIR (GÜVENLİ, asla YANLIŞ bir
/// eleme ÜRETMEZ).
fn findListIndexedByVar(body: []const ast.Stmt, idx_var: []const u8) ?[]const u8 {
    for (body) |stmt| {
        const found = switch (stmt.kind) {
            .expr_stmt => |e| findListIndexedByVarExpr(e, idx_var),
            .var_decl => |v| findListIndexedByVarExpr(v.value, idx_var),
            .assign => |a| findListIndexedByVarExpr(a.target, idx_var) orelse findListIndexedByVarExpr(a.value, idx_var),
            .if_stmt => |f| blk: {
                if (findListIndexedByVarExpr(f.cond, idx_var)) |n| break :blk n;
                if (findListIndexedByVar(f.then_body, idx_var)) |n| break :blk n;
                for (f.elif_clauses) |ec| {
                    if (findListIndexedByVarExpr(ec.cond, idx_var)) |n| break :blk n;
                    if (findListIndexedByVar(ec.body, idx_var)) |n| break :blk n;
                }
                break :blk if (f.else_body) |eb| findListIndexedByVar(eb, idx_var) else null;
            },
            .while_stmt => |ws| blk: {
                if (findListIndexedByVarExpr(ws.cond, idx_var)) |n| break :blk n;
                break :blk findListIndexedByVar(ws.body, idx_var);
            },
            .for_stmt => |f| blk: {
                if (findListIndexedByVarExpr(f.iterable, idx_var)) |n| break :blk n;
                break :blk findListIndexedByVar(f.body, idx_var);
            },
            .return_stmt => |r| if (r) |e| findListIndexedByVarExpr(e, idx_var) else null,
            .raise_stmt => |e| findListIndexedByVarExpr(e, idx_var),
            else => null,
        };
        if (found) |n| return n;
    }
    return null;
}

fn findListIndexedByVarExpr(e: ast.Expr, idx_var: []const u8) ?[]const u8 {
    switch (e) {
        // comprehension'lara İNİLMEZ (yalnızca eleme fırsatı kaçar, güvenli).
        .list_comp, .dict_comp => return null,
        .lambda => return null,
        .slice => |sl| {
            if (findListIndexedByVarExpr(sl.obj.*, idx_var)) |n| return n;
            if (sl.lo) |x| if (findListIndexedByVarExpr(x.*, idx_var)) |n| return n;
            if (sl.hi) |x| if (findListIndexedByVarExpr(x.*, idx_var)) |n| return n;
            if (sl.step) |x| return findListIndexedByVarExpr(x.*, idx_var);
            return null;
        },
        .index => |idx| {
            if (idx.obj.* == .identifier and idx.index.* == .identifier and std.mem.eql(u8, idx.index.identifier, idx_var)) {
                return idx.obj.identifier;
            }
            if (findListIndexedByVarExpr(idx.obj.*, idx_var)) |n| return n;
            return findListIndexedByVarExpr(idx.index.*, idx_var);
        },
        .unary => |u| return findListIndexedByVarExpr(u.operand.*, idx_var),
        .kwarg => |k| return findListIndexedByVarExpr(k.value.*, idx_var),
        .ternary => |t| {
            if (findListIndexedByVarExpr(t.cond.*, idx_var)) |n| return n;
            if (findListIndexedByVarExpr(t.then_expr.*, idx_var)) |n| return n;
            return findListIndexedByVarExpr(t.else_expr.*, idx_var);
        },
        .binary => |b| {
            if (findListIndexedByVarExpr(b.left.*, idx_var)) |n| return n;
            return findListIndexedByVarExpr(b.right.*, idx_var);
        },
        .call => |c| {
            if (findListIndexedByVarExpr(c.callee.*, idx_var)) |n| return n;
            for (c.args) |a| {
                if (findListIndexedByVarExpr(a, idx_var)) |n| return n;
            }
            return null;
        },
        .attribute => |a| return findListIndexedByVarExpr(a.obj.*, idx_var),
        .list_lit => |items| {
            for (items) |it| {
                if (findListIndexedByVarExpr(it, idx_var)) |n| return n;
            }
            return null;
        },
        .tuple_lit => |items| {
            for (items) |it| {
                if (findListIndexedByVarExpr(it, idx_var)) |n| return n;
            }
            return null;
        },
        .dict_lit => |pairs| {
            for (pairs) |p| {
                if (findListIndexedByVarExpr(p.key, idx_var)) |n| return n;
                if (findListIndexedByVarExpr(p.value, idx_var)) |n| return n;
            }
            return null;
        },
        .await_expr => |inner| return findListIndexedByVarExpr(inner.*, idx_var),
        .spawn_expr => |inner| return findListIndexedByVarExpr(inner.*, idx_var),
        .generic_construct => |g| {
            for (g.args) |a| {
                if (findListIndexedByVarExpr(a, idx_var)) |n| return n;
            }
            return null;
        },
        .int_lit, .float_lit, .bool_lit, .string_lit, .bytes_lit, .none_lit, .identifier => return null,
    }
}

/// `stmts[0..upto]`i GERİYE doğru tarayıp `list_name`e AİT EN SON
/// `var_decl`/`assign`i bulur; DEĞERİ bir `list_lit` İSE eleman SAYISINI
/// döner, DEĞİLSE (ör. bir fonksiyon çağrısından atanmışsa) `null`
/// (STATİK olarak BİLİNEMEZ — güvenli geri düşüş).
fn lastListLiteralLenBefore(stmts: []const ast.Stmt, upto: usize, list_name: []const u8) ?usize {
    var i = upto;
    while (i > 0) {
        i -= 1;
        switch (stmts[i].kind) {
            .var_decl => |v| if (std.mem.eql(u8, v.name, list_name)) {
                return if (v.value == .list_lit) v.value.list_lit.len else null;
            },
            .assign => |a| if (a.target == .identifier and std.mem.eql(u8, a.target.identifier, list_name)) {
                return if (a.value == .list_lit) a.value.list_lit.len else null;
            },
            else => {},
        }
    }
    return null;
}

/// `lastListLiteralLenBefore` İLE AYNI geriye-tarama deseni, ama `int`
/// bir yerelin EN SON bilinen sabit değerini arar (`detectWhileBounds
/// ElideCtx`nin adım 1'i — `idx_var`in 0'a eşitlendiğini doğrulamak
/// İçin). Değer bir `int_lit` DEĞİLSE (ör. bir ifadeden hesaplanmışsa)
/// `null` (STATİK olarak BİLİNEMEZ).
fn lastAssignedIntLiteral(stmts: []const ast.Stmt, upto: usize, name: []const u8) ?i64 {
    var i = upto;
    while (i > 0) {
        i -= 1;
        switch (stmts[i].kind) {
            .var_decl => |v| if (std.mem.eql(u8, v.name, name)) {
                return if (v.value == .int_lit) v.value.int_lit else null;
            },
            .assign => |a| if (a.target == .identifier and std.mem.eql(u8, a.target.identifier, name)) {
                return if (a.value == .int_lit) a.value.int_lit else null;
            },
            else => {},
        }
    }
    return null;
}

/// `body`nin SON deyiminin TAM OLARAK `idx_var = idx_var + 1` olup
/// OLMADIĞINI doğrular — bkz. `detectWhileBoundsElideCtx`nin belge
/// notu, adım 4.
fn whileBodyEndsWithIncrement(body: []const ast.Stmt, idx_var: []const u8) bool {
    if (body.len == 0) return false;
    const last = body[body.len - 1];
    if (last.kind != .assign) return false;
    const a = last.kind.assign;
    if (a.target != .identifier or !std.mem.eql(u8, a.target.identifier, idx_var)) return false;
    if (a.value != .binary) return false;
    const b = a.value.binary;
    if (b.op != .add) return false;
    if (b.left.* != .identifier or !std.mem.eql(u8, b.left.identifier, idx_var)) return false;
    if (b.right.* != .int_lit or b.right.int_lit != 1) return false;
    return true;
}

/// v2.0.3: `idx = 0; while idx < üst: ... idx = idx + 1`. `int` sarar ama
/// koşul `idx < üst` (ikisi de i64) olduğu sürece gövdedeki `idx` taşmadan
/// negatif olamaz. Kanıt yoksa `null` — negatif indeks düzeltmesi durur.
pub fn countedNonNegIndex(self: *Codegen, stmts: []const ast.Stmt, i: usize, w: ast.WhileStmt) ?[]const u8 {
    if (w.cond != .binary) return null;
    const cond_b = w.cond.binary;
    if (cond_b.op != .lt or cond_b.left.* != .identifier) return null;
    const idx_var = cond_b.left.identifier;
    const init = lastAssignedIntLiteral(stmts, i, idx_var) orelse return null;
    if (init != 0) return null;
    if (!whileBodyEndsWithIncrement(w.body, idx_var)) return null;
    if (bodyHasNestedFuncDef(w.body)) return null;
    var reassigned_excl_last: std.StringHashMapUnmanaged(void) = .empty;
    defer reassigned_excl_last.deinit(self.allocator);
    collectReassignedNames(w.body[0 .. w.body.len - 1], &reassigned_excl_last, self.allocator) catch return null;
    if (reassigned_excl_last.contains(idx_var)) return null;
    return idx_var;
}

pub fn indexIsNonNegative(self: *const Codegen, name: []const u8) bool {
    var i: u32 = 0;
    while (i < self.nonneg_len) : (i += 1) {
        if (std.mem.eql(u8, self.nonneg_names[i], name)) return true;
    }
    return false;
}

/// Eleman bayt ölçeği 2'nin kuvvetiyse `shl` (QBE `mul`ı kaydırmaya
/// indirmez; M4'te çarpma gecikmesi kaydırmadan uzundur).
pub fn emitScaledByteOffset(self: *Codegen, dst: []const u8, index_text: []const u8, elem_size: usize) CodegenError!void {
    if (elem_size != 0 and std.math.isPowerOfTwo(elem_size)) {
        const shift: i64 = @intCast(@ctz(elem_size));
        if (shift == 0) {
            try self.qbeOp2Imm(dst, .l, "add", index_text, 0);
        } else {
            try self.qbeOp2Imm(dst, .l, "shl", index_text, shift);
        }
        return;
    }
    try self.qbeOp2Imm(dst, .l, "mul", index_text, @intCast(elem_size));
}

pub fn lookupHoistedRow(self: *const Codegen, base: []const u8, index: []const u8) ?Value {
    var i: u32 = self.hoisted_len;
    while (i > 0) {
        i -= 1;
        const row = self.hoisted_rows[i];
        if (std.mem.eql(u8, row.base, base) and std.mem.eql(u8, row.index, index)) return row.value;
    }
    return null;
}

fn stmtBlocksRowHoist(stmt: ast.Stmt) bool {
    switch (stmt.kind) {
        .expr_stmt => |e| return exprBlocksRowHoist(e),
        .var_decl => |v| return exprBlocksRowHoist(v.value),
        .assign => |a| {
            if (a.target != .identifier) return true;
            return exprBlocksRowHoist(a.value);
        },
        .if_stmt => |f| {
            if (exprBlocksRowHoist(f.cond)) return true;
            if (bodyBlocksRowHoist(f.then_body)) return true;
            for (f.elif_clauses) |ec| {
                if (exprBlocksRowHoist(ec.cond) or bodyBlocksRowHoist(ec.body)) return true;
            }
            if (f.else_body) |eb| if (bodyBlocksRowHoist(eb)) return true;
            return false;
        },
        .while_stmt => |w| return exprBlocksRowHoist(w.cond) or bodyBlocksRowHoist(w.body),
        .for_stmt => |f| return exprBlocksRowHoist(f.iterable) or bodyBlocksRowHoist(f.body),
        .raise_stmt => |e| return exprBlocksRowHoist(e),
        .return_stmt => |e| return if (e) |ret| exprBlocksRowHoist(ret) else false,
        .del_stmt => return true,
        .try_stmt => |t| {
            if (bodyBlocksRowHoist(t.try_body)) return true;
            for (t.except_clauses) |ec| if (bodyBlocksRowHoist(ec.body)) return true;
            if (t.finally_body) |fb| if (bodyBlocksRowHoist(fb)) return true;
            return false;
        },
        .lowlevel_stmt => |ll| return bodyBlocksRowHoist(ll.body),
        .func_def, .with_stmt, .defer_stmt, .class_def, .protocol_def, .extern_def, .import_stmt, .from_import_stmt, .type_alias => return true,
        .pass_stmt, .break_stmt, .continue_stmt => return false,
    }
}

pub fn bodyBlocksRowHoist(body: []const ast.Stmt) bool {
    for (body) |stmt| if (stmtBlocksRowHoist(stmt)) return true;
    return false;
}

pub fn exprBlocksRowHoist(e: ast.Expr) bool {
    switch (e) {
        .call, .spawn_expr, .await_expr, .lambda, .list_comp, .dict_comp => return true,
        .unary => |u| return exprBlocksRowHoist(u.operand.*),
        .binary => |b| return exprBlocksRowHoist(b.left.*) or exprBlocksRowHoist(b.right.*),
        .attribute => |a| return exprBlocksRowHoist(a.obj.*),
        .index => |idx| return exprBlocksRowHoist(idx.obj.*) or exprBlocksRowHoist(idx.index.*),
        .ternary => |t| return exprBlocksRowHoist(t.cond.*) or exprBlocksRowHoist(t.then_expr.*) or exprBlocksRowHoist(t.else_expr.*),
        .slice => |s| {
            if (exprBlocksRowHoist(s.obj.*)) return true;
            if (s.lo) |st| if (exprBlocksRowHoist(st.*)) return true;
            if (s.hi) |en| if (exprBlocksRowHoist(en.*)) return true;
            if (s.step) |st| if (exprBlocksRowHoist(st.*)) return true;
            return false;
        },
        .list_lit, .tuple_lit => |elems| {
            for (elems) |el| if (exprBlocksRowHoist(el)) return true;
            return false;
        },
        .dict_lit => |pairs| {
            for (pairs) |p| if (exprBlocksRowHoist(p.key) or exprBlocksRowHoist(p.value)) return true;
            return false;
        },
        .generic_construct => |g| {
            for (g.args) |arg| if (exprBlocksRowHoist(arg)) return true;
            return false;
        },
        .kwarg => |k| return exprBlocksRowHoist(k.value.*),
        else => return false,
    }
}

const RowWalk = struct {
    reassigned: *const std.StringHashMapUnmanaged(void),
    rows: *[8]RowKey,
    n: *usize,
    /// Bu noktadan önce hata üretebilecek bir ifade görüldü. Sonraki satır
    /// yüklemesi döngü girişine taşınırsa o hatadan önce çalışır.
    blocked: bool = false,
};

fn noteRow(w: *RowWalk, base: []const u8, iv: []const u8) void {
    if (w.blocked) return;
    if (w.reassigned.contains(base) or w.reassigned.contains(iv)) return;
    if (w.n.* >= w.rows.len) return;
    for (w.rows[0..w.n.*]) |row| {
        if (std.mem.eql(u8, row.base, base) and std.mem.eql(u8, row.index, iv)) return;
    }
    w.rows[w.n.*] = .{ .base = base, .index = iv };
    w.n.* += 1;
}

fn opCanThrow(op: ast.BinaryOp) bool {
    return switch (op) {
        .div, .floordiv, .mod, .pow, .shl, .shr => true,
        else => false,
    };
}

/// Değerlendirme sırasında yürür. `base[idx][k]` satırı, kendinden önce hata
/// üretebilecek bir ifade yoksa not edilir. Eleman indeksi gövdede kalır;
/// o erişim de hata üretebildiği için aynı ifadeden sonraki satırlar taşınmaz.
/// `and`/`or` sağ tarafı her zaman çalışmaz.
fn walkExpr(w: *RowWalk, e: ast.Expr) void {
    if (w.blocked) return;
    switch (e) {
        .index => |idx| {
            if (idx.obj.* == .index) {
                const inner = idx.obj.*.index;
                if (inner.obj.* == .identifier and inner.index.* == .identifier) {
                    walkExpr(w, inner.obj.*);
                    walkExpr(w, inner.index.*);
                    noteRow(w, inner.obj.*.identifier, inner.index.*.identifier);
                    walkExpr(w, idx.index.*);
                    w.blocked = true;
                    return;
                }
            }
            walkExpr(w, idx.obj.*);
            walkExpr(w, idx.index.*);
            w.blocked = true;
        },
        .binary => |b| {
            if (b.op == .and_ or b.op == .or_) {
                walkExpr(w, b.left.*);
                w.blocked = true;
                return;
            }
            walkExpr(w, b.left.*);
            walkExpr(w, b.right.*);
            if (opCanThrow(b.op)) w.blocked = true;
        },
        .unary => |u| walkExpr(w, u.operand.*),
        .attribute => |at| {
            walkExpr(w, at.obj.*);
            w.blocked = true;
        },
        .ternary => |t| {
            walkExpr(w, t.cond.*);
            w.blocked = true;
        },
        .slice => |s| {
            walkExpr(w, s.obj.*);
            if (s.lo) |lo| walkExpr(w, lo.*);
            if (s.hi) |hi| walkExpr(w, hi.*);
            if (s.step) |step| walkExpr(w, step.*);
            w.blocked = true;
        },
        .list_lit, .tuple_lit => |elems| {
            for (elems) |el| walkExpr(w, el);
        },
        .dict_lit => |pairs| {
            for (pairs) |p| {
                walkExpr(w, p.key);
                walkExpr(w, p.value);
            }
        },
        .generic_construct => |g| {
            for (g.args) |arg| walkExpr(w, arg);
        },
        .kwarg => |k| walkExpr(w, k.value.*),
        .call, .spawn_expr, .await_expr, .lambda, .list_comp, .dict_comp => w.blocked = true,
        else => {},
    }
}

fn exprCanThrow(e: ast.Expr) bool {
    switch (e) {
        .call, .spawn_expr, .await_expr, .lambda, .list_comp, .dict_comp, .attribute, .slice, .index => return true,
        .unary => |u| return exprCanThrow(u.operand.*),
        .binary => |b| return opCanThrow(b.op) or exprCanThrow(b.left.*) or exprCanThrow(b.right.*),
        .ternary => |t| return exprCanThrow(t.cond.*) or exprCanThrow(t.then_expr.*) or exprCanThrow(t.else_expr.*),
        .list_lit, .tuple_lit => |elems| {
            for (elems) |el| if (exprCanThrow(el)) return true;
            return false;
        },
        .dict_lit => |pairs| {
            for (pairs) |p| if (exprCanThrow(p.key) or exprCanThrow(p.value)) return true;
            return false;
        },
        .generic_construct => |g| {
            for (g.args) |arg| if (exprCanThrow(arg)) return true;
            return false;
        },
        .kwarg => |k| return exprCanThrow(k.value.*),
        else => return false,
    }
}

fn bodyCanThrow(body: []const ast.Stmt) bool {
    for (body) |stmt| if (stmtCanThrow(stmt)) return true;
    return false;
}

fn stmtCanThrow(stmt: ast.Stmt) bool {
    switch (stmt.kind) {
        .expr_stmt => |e| return exprCanThrow(e),
        .var_decl => |v| return exprCanThrow(v.value),
        .assign => |a| return exprCanThrow(a.target) or exprCanThrow(a.value),
        .raise_stmt, .del_stmt => return true,
        .return_stmt => |e| return if (e) |ret| exprCanThrow(ret) else false,
        .if_stmt => |f| {
            if (exprCanThrow(f.cond) or bodyCanThrow(f.then_body)) return true;
            for (f.elif_clauses) |ec| if (exprCanThrow(ec.cond) or bodyCanThrow(ec.body)) return true;
            if (f.else_body) |eb| if (bodyCanThrow(eb)) return true;
            return false;
        },
        .while_stmt => |wh| return exprCanThrow(wh.cond) or bodyCanThrow(wh.body),
        .for_stmt => |f| return exprCanThrow(f.iterable) or bodyCanThrow(f.body),
        .try_stmt => |t| {
            if (bodyCanThrow(t.try_body)) return true;
            for (t.except_clauses) |ec| if (bodyCanThrow(ec.body)) return true;
            if (t.finally_body) |fb| if (bodyCanThrow(fb)) return true;
            return false;
        },
        .lowlevel_stmt => |ll| return bodyCanThrow(ll.body),
        .with_stmt => |wi| return exprCanThrow(wi.ctx_expr) or bodyCanThrow(wi.body),
        .defer_stmt, .func_def, .class_def, .protocol_def, .extern_def => return true,
        else => return false,
    }
}

fn walkStmt(w: *RowWalk, stmt: ast.Stmt) void {
    if (w.blocked) return;
    switch (stmt.kind) {
        .expr_stmt => |e| walkExpr(w, e),
        .var_decl => |v| walkExpr(w, v.value),
        .assign => |a| {
            if (a.target == .identifier) {
                walkExpr(w, a.value);
            } else {
                walkExpr(w, a.target);
                walkExpr(w, a.value);
            }
        },
        else => if (stmtCanThrow(stmt)) {
            w.blocked = true;
        },
    }
}

fn rowIsListOfLists(self: *const Codegen, base: []const u8) bool {
    const vi = self.vars.get(base) orelse return false;
    if (vi.heap != .list) return false;
    const elem = vi.elem_heap_info orelse return false;
    return elem.heap == .list;
}

/// Bu döngünün kalan gövdesini atlayabilen bir deyim. İç içe döngünün
/// `break`/`continue`u dış döngüyü atlamaz; `return` ve `raise` her yerde atlar.
fn stmtExitsThisLoop(stmt: ast.Stmt) bool {
    switch (stmt.kind) {
        .break_stmt, .continue_stmt, .return_stmt, .raise_stmt => return true,
        .if_stmt => |f| {
            if (bodyExitsThisLoop(f.then_body)) return true;
            for (f.elif_clauses) |ec| if (bodyExitsThisLoop(ec.body)) return true;
            if (f.else_body) |eb| if (bodyExitsThisLoop(eb)) return true;
            return false;
        },
        .while_stmt => |w| return bodyContainsReturnOrRaise(w.body),
        .for_stmt => |f| return bodyContainsReturnOrRaise(f.body),
        .try_stmt => |t| {
            if (bodyExitsThisLoop(t.try_body)) return true;
            for (t.except_clauses) |ec| if (bodyExitsThisLoop(ec.body)) return true;
            if (t.finally_body) |fb| if (bodyExitsThisLoop(fb)) return true;
            return false;
        },
        .lowlevel_stmt => |ll| return bodyExitsThisLoop(ll.body),
        else => return false,
    }
}

fn bodyExitsThisLoop(body: []const ast.Stmt) bool {
    for (body) |stmt| if (stmtExitsThisLoop(stmt)) return true;
    return false;
}

fn stmtContainsReturnOrRaise(stmt: ast.Stmt) bool {
    switch (stmt.kind) {
        .return_stmt, .raise_stmt => return true,
        .if_stmt => |f| {
            if (bodyContainsReturnOrRaise(f.then_body)) return true;
            for (f.elif_clauses) |ec| if (bodyContainsReturnOrRaise(ec.body)) return true;
            if (f.else_body) |eb| if (bodyContainsReturnOrRaise(eb)) return true;
            return false;
        },
        .while_stmt => |w| return bodyContainsReturnOrRaise(w.body),
        .for_stmt => |f| return bodyContainsReturnOrRaise(f.body),
        .try_stmt => |t| {
            if (bodyContainsReturnOrRaise(t.try_body)) return true;
            for (t.except_clauses) |ec| if (bodyContainsReturnOrRaise(ec.body)) return true;
            if (t.finally_body) |fb| if (bodyContainsReturnOrRaise(fb)) return true;
            return false;
        },
        .lowlevel_stmt => |ll| return bodyContainsReturnOrRaise(ll.body),
        else => return false,
    }
}

fn bodyContainsReturnOrRaise(body: []const ast.Stmt) bool {
    for (body) |stmt| if (stmtContainsReturnOrRaise(stmt)) return true;
    return false;
}

/// Koşulsuz `base[idx][k]` satırları. Yalnızca gövdenin düz satır önekinde
/// not edilir: erken `break`/`continue`/`return`/`raise`tan SONRAKİ erişim
/// taşınmaz. Satırdan önce hata üretebilecek bir ifade (bölme, indeks,
/// nitelik, `and`/`or` sağ tarafı, iç `if`/döngü) varsa sonraki satır da
/// taşınmaz — taşınan yükleme o hatadan önce çalışırdı. Döngü hiç dönmezse
/// yükleme yapılmaz (çağıran, koşul tutunca bir kez üretir).
pub fn planInvariantRows(self: *Codegen, body: []const ast.Stmt, out: *[8]RowKey) CodegenError!usize {
    var reassigned: std.StringHashMapUnmanaged(void) = .empty;
    defer reassigned.deinit(self.allocator);
    try collectReassignedNames(body, &reassigned, self.allocator);
    var found: [8]RowKey = undefined;
    var n: usize = 0;
    var walk = RowWalk{ .reassigned = &reassigned, .rows = &found, .n = &n };
    for (body) |stmt| {
        if (walk.blocked) break;
        walkStmt(&walk, stmt);
        if (stmtExitsThisLoop(stmt)) break;
    }
    var kept: usize = 0;
    for (found[0..n]) |row| {
        if (kept >= out.len) break;
        if (lookupHoistedRow(self, row.base, row.index) != null) continue;
        if (!rowIsListOfLists(self, row.base)) continue;
        out[kept] = row;
        kept += 1;
    }
    return kept;
}

pub fn emitPlannedRowHoists(self: *Codegen, rows: []const RowKey) CodegenError!void {
    for (rows) |row| {
        if (self.hoisted_len >= self.hoisted_rows.len) return;
        const obj_expr = try self.allocator.create(ast.Expr);
        obj_expr.* = .{ .identifier = row.base };
        const idx_expr = try self.allocator.create(ast.Expr);
        idx_expr.* = .{ .identifier = row.index };
        const loaded = try self.genIndex(.{ .obj = obj_expr, .index = idx_expr });
        self.hoisted_rows[self.hoisted_len] = .{ .base = row.base, .index = row.index, .value = loaded };
        self.hoisted_len += 1;
    }
}

/// Faz GG.5: döngüye girmeden HEMEN ÖNCE (döngü gövdesi ÜRETİLMEDEN
/// ÖNCE) çağrılır — `collectLoopInvariantStrBases`in bulduğu HER isim
/// İçin `strlen`i TEK SEFERLİK ÖNCEDEN hesaplayıp `self.str_len_cache`e
/// KAYDEDER. Bir isim ZATEN (dıştaki bir döngüden) önbellekteyse
/// ATLANIR — iç içe döngüler dıştaki döngünün ÖNCEDEN hesapladığı
/// AYNI QBE temp'ini YENİDEN KULLANIR (QBE temp'leri fonksiyon
/// BOYUNCA GEÇERLİDİR — bkz. `emitInlineRetain`in AYNI önculü), İKİNCİ
/// bir `strlen` çağrısı ÜRETİLMEZ; bu YÜZDEN yalnızca BU çağrının
/// GERÇEKTEN eklediği isimler `added_names`e kaydedilir (`exitStrLen
/// CacheScope`in yalnızca KENDİ eklediklerini silmesi İÇİN — dıştaki
/// döngünün girişini YANLIŞLIKLA SİLMEMEK KRİTİKTİR).
pub fn enterStrLenCacheScope(self: *Codegen, body: []const ast.Stmt, loop_var: ?[]const u8) CodegenError!StrLenCacheScope {
    var invariants = try self.collectLoopInvariantStrBases(body, loop_var);
    defer invariants.deinit(self.allocator);
    var added: std.ArrayListUnmanaged([]const u8) = .empty;
    // Belirlenimci üretim (selfhost tur J): adaylar HashMap sırası yerine ada göre sıralı gezilir.
    var names: std.ArrayListUnmanaged([]const u8) = .empty;
    defer names.deinit(self.allocator);
    var it = invariants.keyIterator();
    while (it.next()) |k| try names.append(self.allocator, k.*);
    std.mem.sort([]const u8, names.items, {}, struct {
        fn lt(_: void, x: []const u8, y: []const u8) bool {
            return std.mem.lessThan(u8, x, y);
        }
    }.lt);
    for (names.items) |name| {
        if (self.str_len_cache.contains(name)) continue;
        const v = try self.genExpr(.{ .identifier = name });
        const len_t = try self.newTemp();
        // Bulundu (bkz. proje belleği "UTF-8 farkındalığı" görevi): ÖNCEDEN
        // `strlen` (bayt sayısı) çağırıyordu — `genStrIndex`in AYNI notuyla
        // TUTARLI OLMASI GEREKİYOR (`nox_str_char_count`, codepoint sayar).
        try self.qbeCall(.{ .name = len_t, .ty = .l }, "$nox_str_char_count", &.{.{ .ty = .l, .text = v.text }});
        try self.str_len_cache.put(self.allocator, name, len_t);
        // Bulundu (bkz. `Codegen.str_ascii_cache`nin belge notu, GERÇEK
        // ölçüm: `str_index_loop_licm.nox` ~30 saniyeye çıktı) — AYNI
        // döngü-değişmez `str` tabanının TAMAMEN ASCII olup OLMADIĞI DA
        // BURADA, BİR KEZ hesaplanır — `genStrIndex` çalışma-zamanında
        // buna göre O(1) HAM erişim İLE O(i) UTF-8 yürüyüşü ARASINDA
        // dallanır.
        const ascii_t = try self.newTemp();
        try self.qbeCall(.{ .name = ascii_t, .ty = .l }, "$nox_str_is_ascii", &.{.{ .ty = .l, .text = v.text }});
        try self.str_ascii_cache.put(self.allocator, name, ascii_t);
        try added.append(self.allocator, name);
    }
    return .{ .added_names = try added.toOwnedSlice(self.allocator) };
}

pub fn exitStrLenCacheScope(self: *Codegen, scope: StrLenCacheScope) void {
    for (scope.added_names) |name| {
        _ = self.str_len_cache.remove(name);
        _ = self.str_ascii_cache.remove(name);
    }
}

/// Bkz. `Codegen.mod_cache`nin belge notu, madde 4 — bir döngü gövdesi
/// İşlenmeden HEMEN ÖNCE çağrılır: ÖNCE gövde İÇİNDE (`collectReassigned
/// Names` İLE tespit edilen) yeniden atanan HER isim İçin önbellek
/// geçersiz KILINIR, SONRA (KRİTİK sıra — bkz. `genIf`nin AYNI
/// düzeltmesi) anlık GÖRÜNTÜ ANCAK BUNDAN SONRA alınır: döngü SONRASI
/// geri yüklenecek durum, yeniden ATANABİLECEK hiçbir isim İÇERMEMELİDİR
/// (döngü SIFIR KEZ çalışsa BİLE — geri yükleme HÂLÂ bu isimleri
/// geçersiz TUTMALIDIR, aksi halde döngü SONRASI kod bir yeniden-atamayı
/// KAÇIRMIŞ gibi bayat bir değeri YANLIŞLIKLA yeniden kullanırdı — TAM
/// OLARAK `genIf`nin düzeltmesiyle AYNI hata sınıfı). Bu AYRICA gövdenin
/// KENDİ İÇİNDEKİ, yeniden-atamadan ÖNCEKİ İLK kullanımın bayat bir ÖN-
/// döngü değerini YANLIŞLIKLA yeniden kullanmasını da ÖNLER (VE bu
/// YÜZDEN AYNI talimatın TEKRAR çalıştığı SONRAKİ yinelemelerde de bayat
/// KALMASINI). Döner: gövde BİTTİĞİNDE `restoreModCache`e geçirilecek
/// anlık görüntü.
pub fn enterModCacheLoopScope(self: *Codegen, body: []const ast.Stmt) CodegenError!std.StringHashMapUnmanaged(ModCacheEntry) {
    var reassigned: std.StringHashMapUnmanaged(void) = .empty;
    defer reassigned.deinit(self.allocator);
    try collectReassignedNames(body, &reassigned, self.allocator);
    var it = reassigned.keyIterator();
    while (it.next()) |k| try self.modCacheInvalidateName(k.*);
    return self.snapshotModCache();
}

/// Faz GG.9: `f`nin `for i in range(len(xs)): ...` TAM OLARAK bu desene
/// UYUYORSA (`xs` BASİT bir kimlik, `list`/`str`-tipli, VE `xs`/`i`
/// gövde İÇİNDE HİÇ yeniden atanmıyor, hiçbir iç içe closure YOK —
/// `str_len_cache`in AYNI `collectReassignedNames`/`bodyHasNestedFuncDef`
/// güvenlik disiplini) `(xs, i)` çiftini döner — AKSİ TAKDİRDE `null`
/// (GÜVENLİ, MUHAFAZAKÂR geri düşüş: sınır kontrolü NORMAL şekilde
/// üretilir).
pub fn detectBoundsElideCtx(self: *Codegen, f: ast.ForStmt) CodegenError!?BoundsElideCtx {
    if (!Codegen.isRangeCall(f.iterable)) return null;
    // `range(len(xs))` yalnızca TEK argümanlı biçimde sınır-kontrolü elemesi sağlar (başlangıç/adım 0/1 olmalı).
    if (f.iterable.call.args.len != 1) return null;
    const limit_expr = f.iterable.call.args[0];
    if (limit_expr != .call) return null;
    if (limit_expr.call.callee.* != .identifier) return null;
    if (!std.mem.eql(u8, limit_expr.call.callee.identifier, "len")) return null;
    if (limit_expr.call.args.len != 1) return null;
    const list_arg = limit_expr.call.args[0];
    if (list_arg != .identifier) return null;
    const list_name = list_arg.identifier;
    const vi = self.vars.get(list_name) orelse return null;
    if (vi.heap != .list and vi.heap != .str) return null;
    if (bodyHasNestedFuncDef(f.body)) return null;
    var reassigned: std.StringHashMapUnmanaged(void) = .empty;
    try collectReassignedNames(f.body, &reassigned, self.allocator);
    if (reassigned.contains(list_name)) return null;
    if (reassigned.contains(f.var_name)) return null;
    return .{ .list_name = list_name, .idx_var = f.var_name };
}

/// Bkz. `Codegen.mod_cache`nin belge notu — `slot#bölen` anahtarını
/// üretir (İSİM DEĞİL, slot: gölgeleme sırasında çakışmayı ÖNLEMEK
/// için).
pub fn modCacheKey(allocator: std.mem.Allocator, slot: []const u8, divisor: i64) ![]const u8 {
    return std.fmt.allocPrint(allocator, "{s}#{d}", .{ slot, divisor });
}

/// `slot` İçin önbelleklenmiş HERHANGİ bir böleni (divisor) geçersiz
/// kılar (o slotun DEĞERİ değişti/değişebilir — ör. yeniden atama,
/// bir inline çağrı sitesinin parametre yazması, ya da bir gölgeleme
/// sınırı).
pub fn modCacheInvalidateSlot(self: *Codegen, slot: []const u8) CodegenError!void {
    var to_remove: std.ArrayListUnmanaged([]const u8) = .empty;
    defer to_remove.deinit(self.allocator);
    var it = self.mod_cache.keyIterator();
    while (it.next()) |k| {
        if (std.mem.startsWith(u8, k.*, slot) and k.*.len > slot.len and k.*[slot.len] == '#') {
            try to_remove.append(self.allocator, k.*);
        }
    }
    for (to_remove.items) |k| _ = self.mod_cache.remove(k);
}

/// `name`nin BU ANDAKİ (`self.vars` üzerinden çözülen) slotu İçin
/// `modCacheInvalidateSlot`i çağırır. `name` şu an bilinmiyorsa
/// (`self.vars`ta YOKSA) sessizce hiçbir şey yapmaz — savunmacı.
pub fn modCacheInvalidateName(self: *Codegen, name: []const u8) CodegenError!void {
    const vi = self.vars.get(name) orelse return;
    try self.modCacheInvalidateSlot(vi.slot);
}

/// `genIf`/`genWhile`/`genForRange`/`genForList`nin dal/gövde İşlemeden
/// ÖNCE aldığı, İşlem BİTTİĞİNDE `restoreModCache` İLE geri yüklenen
/// anlık görüntü (bkz. `Codegen.mod_cache`nin belge notu, madde 3-4).
pub fn snapshotModCache(self: *Codegen) CodegenError!std.StringHashMapUnmanaged(ModCacheEntry) {
    return self.mod_cache.clone(self.allocator);
}

pub fn restoreModCache(self: *Codegen, snap: std.StringHashMapUnmanaged(ModCacheEntry)) void {
    self.mod_cache.deinit(self.allocator);
    self.mod_cache = snap;
}

/// Bkz. `genInlinedCall`in 4.5 adımı — `from_slot` İçin önbelleklenmiş
/// HER böleni, `to_slot` ALTINDA da (AYNI değerle) KOPYALAR. `from_slot`
/// İçin HİÇBİR girdi YOKSA (callee o parametreyi hiç `% <sabit>` İLE
/// kullanmadıysa) hiçbir şey EKLENMEZ.
pub fn copyModCacheAlias(self: *Codegen, from_slot: []const u8, to_slot: []const u8) CodegenError!void {
    const ToAdd = struct { key: []const u8, entry: ModCacheEntry };
    var to_add: std.ArrayListUnmanaged(ToAdd) = .empty;
    defer to_add.deinit(self.allocator);
    var it = self.mod_cache.iterator();
    while (it.next()) |kv| {
        const k = kv.key_ptr.*;
        if (std.mem.startsWith(u8, k, from_slot) and k.len > from_slot.len and k[from_slot.len] == '#') {
            const suffix = k[from_slot.len..];
            const new_key = try std.fmt.allocPrint(self.allocator, "{s}{s}", .{ to_slot, suffix });
            try to_add.append(self.allocator, .{ .key = new_key, .entry = kv.value_ptr.* });
        }
    }
    for (to_add.items) |item| try self.mod_cache.put(self.allocator, item.key, item.entry);
}

/// v1.142.5 (bkz. nox-teknik-spesifikasyon.md §3.244): bölen DERLEME-ZAMANI
/// POZİTİF tam-sayı sabitiyse değerini döner (`int_lit` Value'su `"{d}"` metni
/// taşır). `//`/`%` için sabit-bölen özel yollarını seçmek için.
pub fn constPositiveDivisor(r: Value) ?i64 {
    if (r.qtype != .l or r.fixed_int != null) return null;
    if (r.text.len == 0 or r.text.len > 18) return null;
    for (r.text) |c| if (c < '0' or c > '9') return null;
    const v = std.fmt.parseInt(i64, r.text, 10) catch return null;
    return if (v >= 1) v else null;
}

pub fn genMod(self: *Codegen, l: Value, r: Value, common: QbeType) CodegenError!Value {
    // Sabit pozitif bölen: Python'un `%`i pozitif bölenle sonucu [0, d)
    // aralığında verir.
    //  - 2'nin kuvveti: `x & (d-1)` (iki'nin tümleyeninde negatiflerde de doğru).
    //  - diğer: `rem = x rem d` (işaret x'inkini taşır), sonra negatifse `+ d`:
    //    `rem + (d & (rem >> 63))` — dallanmasız, 3 işlem (genel `adjustModSign`
    //    ~6 işlem + bölenin işaret karşılaştırması).
    if (common != .d) {
        if (constPositiveDivisor(r)) |d| {
            if (l.qtype == .l and l.fixed_int == null) {
                if (d == 1) return .{ .text = "0", .qtype = .l };
                if (std.math.isPowerOfTwo(@as(u64, @intCast(d)))) {
                    const masked = try self.newTemp();
                    try self.qbeOp2(masked, .l, "and", l.text, try std.fmt.allocPrint(self.allocator, "{d}", .{d - 1}));
                    return .{ .text = masked, .qtype = .l };
                }
                const rem_c = try self.emitBin("rem", l, r, .l);
                const sign = try self.newTemp();
                try self.qbeOp2(sign, .l, "sar", rem_c.text, "63");
                const add_back = try self.newTemp();
                try self.qbeOp2(add_back, .l, "and", sign, r.text);
                const result = try self.newTemp();
                try self.qbeOp2(result, .l, "add", rem_c.text, add_back);
                return .{ .text = result, .qtype = .l };
            }
        }
    }
    const rem = if (common == .d) try self.callLibm2("fmod", l, r) else try self.emitBin("rem", l, r, .l);
    return self.adjustModSign(rem, r, common);
}

/// Not (kritik): bu fonksiyon eskiden bir `alloc8` yığın yuvası + dallanma
/// (jnz/label) kullanıyordu. Bir `%`/`//` ifadesi bir DÖNGÜ gövdesi
/// içinde tekrar tekrar değerlendirildiğinde (ör. `while i < n: x = i % 3`),
/// QBE'nin `alloc8`'i FONKSİYON GİRİŞİNDE bir kez yapılacak bir tahsis
/// olarak varsayması nedeniyle, döngü içine gömülü her `alloc8` her
/// yinelemede yığın işaretçisini (`sub sp, sp, 16`) küçültüyor ve ASLA
/// geri almıyordu — bu da (deneyerek doğrulandı, bkz. benchmark suite
/// kalibrasyonu) yüz binlerce yinelemeden sonra sessiz bir yığın
/// taşmasına (stack overflow → segfault) yol açıyordu. Çözüm: dallanma/
/// bellek KULLANMADAN, `need_adjust`i (0 ya da 1) ortak tipe genişletip
/// bölene çarpıp kalana eklemek — SAF aritmetik, hiçbir döngü derinliğinde
/// yığın büyümesi olmaz (ayrıca dallanmasız olduğu için daha hızlıdır).
pub fn adjustModSign(self: *Codegen, rem: Value, divisor: Value, common: QbeType) CodegenError!Value {
    const zero_lit: []const u8 = if (common == .d) "d_0" else "0";
    const eq_ne_suffix: []const u8 = if (common == .d) "d" else "l";
    const lt_op: []const u8 = if (common == .d) "cltd" else "csltl";

    const rem_nonzero = try self.newTemp();
    const cne_mnemonic = try std.fmt.allocPrint(self.allocator, "cne{s}", .{eq_ne_suffix});
    try self.qbeOp2(rem_nonzero, .w, cne_mnemonic, rem.text, zero_lit);
    const rem_neg = try self.newTemp();
    try self.qbeOp2(rem_neg, .w, lt_op, rem.text, zero_lit);
    const div_neg = try self.newTemp();
    try self.qbeOp2(div_neg, .w, lt_op, divisor.text, zero_lit);
    const sign_diff = try self.newTemp();
    try self.qbeOp2(sign_diff, .w, "xor", rem_neg, div_neg);
    const need_adjust = try self.newTemp();
    try self.qbeOp2(need_adjust, .w, "and", rem_nonzero, sign_diff);

    const mask = try self.newTemp();
    if (common == .d) {
        try self.qbeOp1(mask, .d, "uwtof", need_adjust);
    } else {
        try self.qbeOp1(mask, .l, "extuw", need_adjust);
    }
    const amount = try self.newTemp();
    try self.qbeOp2(amount, common, "mul", mask, divisor.text);
    const result = try self.newTemp();
    try self.qbeOp2(result, common, "add", rem.text, amount);
    return .{ .text = result, .qtype = common };
}
