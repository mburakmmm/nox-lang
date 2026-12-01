//! Sınıf/fonksiyon KAYDI (tip çözümleme, alan/parametre imzaları) VE
//! fonksiyon/metod/`main` gövde ÜRETİMİNİN giriş noktaları — bkz. plan
//! dosyası "QBE codegen backend'ini alt modüllere bölme". TEMEL/kayıt
//! aşaması: diğer HER şeyden (deyim/ifade codegen'i DAHİL) ÖNCE çalışır.

const std = @import("std");
const report_sink = @import("../report_sink.zig");
const reserved_symbols = @import("reserved_symbols.zig");
const ast = @import("../parser/ast.zig");
const types = @import("types.zig");
const shared_globals = @import("shared_globals.zig");
const abi = @import("abi.zig");
const codegen = @import("codegen.zig");
const inlining = @import("inlining.zig");

const Codegen = codegen.Codegen;
const QbeType = types.QbeType;
const TypeInfo = types.TypeInfo;
const DictInfo = types.DictInfo;
const ElemHeapInfo = types.ElemHeapInfo;
const FuncSigInfo = types.FuncSigInfo;
const LocalDecl = types.LocalDecl;
const NamedSlot = inlining.NamedSlot;
const RT_PARAM = types.RT_PARAM;
const TAG_SIZE = types.TAG_SIZE;
const FIELD_SLOT_SIZE = types.FIELD_SLOT_SIZE;
const CodegenError = abi.CodegenError;
const isHeapManaged = abi.isHeapManaged;
const collectReassignedNames = @import("optimizations.zig").collectReassignedNames;
const sanitizePathToSymbol = abi.sanitizePathToSymbol;
const forListIdxName = abi.forListIdxName;

pub fn newTemp(self: *Codegen) CodegenError![]const u8 {
    const n = self.temp_counter;
    self.temp_counter += 1;
    return std.fmt.allocPrint(self.allocator, "%t{d}", .{n});
}

pub fn newLabel(self: *Codegen, comptime prefix: []const u8) CodegenError![]const u8 {
    const n = self.label_counter;
    self.label_counter += 1;
    return std.fmt.allocPrint(self.allocator, "@{s}{d}", .{ prefix, n });
}

/// Faz P2.1 (bkz. proje belleği "generic sınıflar" planı): `checker.zig`nin
/// `mangleName`/`appendMangledType`i İLE AYNI adlandırma şemasını,
/// checker'ın ÇÖZÜLMÜŞ `Type`si YERİNE DOĞRUDAN `ast.TypeExpr` ÜZERİNDE
/// (codegen'in KENDİ, BAĞIMSIZ tip çözümleme geçişi bu noktada checker'ın
/// `Type`sine erişemez) yeniden üretir — `Box[int]` GİBİ bir tip
/// ifadesinin, checker'ın ZATEN monomorphize edip `self.classes`e
/// kaydettiği `Box__int` mangled adını BULABİLMESİ İçin. **Bu iki
/// fonksiyon SENKRON KALMALIDIR** — biri değişirse (ör. yeni bir mangled
/// isim BİÇİMİ) diğeri de GÜNCELLENMELİDİR.
/// Faz NN.2: `pkg.module.ClassName` — `.qualified`in segmentlerini
/// (`self.module_aliases` İLE ilk segmenti ikame ettikten SONRA) `_`
/// İLE birleştirip checker'ın `typeExprToType`indeki (VE `resolveType`in
/// `.qualified` dalındaki) AYNI mangled sınıf adını üretir. Hem `resolveType`
/// hem `appendMangledTypeExprName` (bir generic sınıf tip ARGÜMANI olarak
/// kullanıldığında, ör. `Box[pkg.module.Foo]`) TARAFINDAN paylaşılır —
/// checker'ın `appendMangledType`inin `.class` dalı ZATEN ÇÖZÜLMÜŞ (mangled)
/// isimle çalıştığından, İKİSİNİN de AYNI sonucu üretmesi GEREKİR.
fn mangledQualifiedClassName(self: *Codegen, raw_segments: []const []const u8) CodegenError![]const u8 {
    var segments: []const []const u8 = raw_segments;
    if (raw_segments.len > 0) {
        if (self.module_aliases.get(raw_segments[0])) |target| {
            const out = try self.allocator.alloc([]const u8, target.len + raw_segments.len - 1);
            @memcpy(out[0..target.len], target);
            @memcpy(out[target.len..], raw_segments[1..]);
            segments = out;
        }
    }
    var mangled: std.ArrayListUnmanaged(u8) = .empty;
    for (segments, 0..) |seg, i| {
        if (i != 0) try mangled.append(self.allocator, '_');
        try mangled.appendSlice(self.allocator, seg);
    }
    return mangled.toOwnedSlice(self.allocator);
}

/// C15d: noktalı jenerik ad (`m.Box`) → alias ikamesi + `_` mangling (checker'ın `qualifiedGenericBase`i ile AYNI); noktasız ad aynen döner.
fn qualifiedGenericBase(self: *Codegen, name: []const u8) CodegenError![]const u8 {
    if (std.mem.indexOfScalar(u8, name, '.') == null) return name;
    var segs: std.ArrayListUnmanaged([]const u8) = .empty;
    var it = std.mem.splitScalar(u8, name, '.');
    while (it.next()) |seg| try segs.append(self.allocator, seg);
    return mangledQualifiedClassName(self, segs.items);
}

fn mangleGenericClassName(self: *Codegen, base: []const u8, args: []const ast.TypeExpr) CodegenError![]const u8 {
    var buf: std.ArrayListUnmanaged(u8) = .empty;
    try buf.appendSlice(self.allocator, base);
    try buf.appendSlice(self.allocator, "__");
    for (args, 0..) |a, i| {
        if (i != 0) try buf.appendSlice(self.allocator, "_");
        try appendMangledTypeExprName(self, &buf, a);
    }
    return buf.toOwnedSlice(self.allocator);
}

fn appendMangledTypeExprName(self: *Codegen, buf: *std.ArrayListUnmanaged(u8), te: ast.TypeExpr) CodegenError!void {
    switch (te) {
        // İlkel adlar (`int`/`float`/`bool`/`str`/`None`/`ptr`) VE sınıf
        // adları — checker'ın `appendMangledType`inde AYNI ÇIPLAK isim
        // olarak (`Type.class`in taşıdığı isim, TAM OLARAK bir `.simple`
        // TypeExpr'in yazıldığı GİBİ) yazılır.
        //
        // Bulundu (bkz. proje belleği "generic sınıf + çapraz-modül tip
        // parametresi" hatası): checker'ın `appendMangledType`i `.class`
        // dalında ZATEN ÇÖZÜLMÜŞ bir `Type` üzerinde çalışır — `from X
        // import Y` İLE getirilen bir sınıf İçin bu HER ZAMAN mangled
        // (modül-önekli) isimdir (`resolveType`in KENDİ `.simple` dalındaki
        // AYNI `from_imports` geri-düşüşüyle TUTARLI, bkz. yukarısı). BU
        // fonksiyon İSE checker'ın `Type`sine HİÇ erişemediğinden (SAF
        // `ast.TypeExpr` üzerinde çalışır) `name` ÇIPLAK kalır (`Box[Buffer]`
        // GİBİ bir generic tip ARGÜMANI olarak kullanıldığında) — bu
        // GERİ-DÜŞÜŞ EKLENMEDEN checker'ın ürettiği `Box__nox_buffer_Buffer`
        // mangled adıyla ASLA eşleşmiyordu (`error.Unsupported`).
        .simple => |name| {
            if (self.from_imports.get(name)) |mangled| {
                try buf.appendSlice(self.allocator, mangled);
            } else {
                try buf.appendSlice(self.allocator, name);
            }
        },
        .generic => |g| {
            if (std.mem.eql(u8, g.name, "dict") and g.args.len == 2) {
                try buf.appendSlice(self.allocator, "dict_");
                try appendMangledTypeExprName(self, buf, g.args[0]);
                try buf.appendSlice(self.allocator, "_");
                try appendMangledTypeExprName(self, buf, g.args[1]);
                return;
            }
            // v1.157.0: `tuple[A, B]` — checker'ın `tuple__A_B` sınıf adıyla BİREBİR (tüm argümanlar).
            if (std.mem.eql(u8, g.name, "tuple") and g.args.len >= 1) {
                try buf.appendSlice(self.allocator, "tuple__");
                for (g.args, 0..) |ga, i| {
                    if (i != 0) try buf.appendSlice(self.allocator, "_");
                    try appendMangledTypeExprName(self, buf, ga);
                }
                return;
            }
            if (g.args.len == 0) return error.Unsupported;
            // İç içe KULLANICI jenerik sınıfı (`Box[Box[int]]`, `Option[Option[int]]`): checker iç türü `Box__int` sınıf adı olarak mangle eder, dış ad `Box__Box__int` olur.
            // Aday ad zaten kayıtlı bir örneklenmiş sınıfsa o kullanılır (yerleşik `list_int` biçimiyle çakışmaz).
            const base_name = if (self.from_imports.get(g.name)) |m| m else try qualifiedGenericBase(self, g.name);
            const cand = try mangleGenericClassName(self, base_name, g.args);
            if (self.classes.contains(cand)) {
                try buf.appendSlice(self.allocator, cand);
                return;
            }
            try buf.appendSlice(self.allocator, g.name);
            try buf.appendSlice(self.allocator, "_");
            try appendMangledTypeExprName(self, buf, g.args[0]);
        },
        // Checker'ın `unifyTypeExpr`/`instantiateGenericClass`ı ZATEN bir
        // generic tip argümanının func-tipi/Optional OLMASINI reddeder —
        // bu dal PRATİKTE tetiklenmez, yalnızca exhaustive switch
        // GEREKSİNİMİNİ karşılar.
        // v2.0.73: `__nox_FnBox[(int) -> int]` (yields boyunca yaşayan fonksiyon tipli yereller) — checker'ın `appendMangledType`inin `.func` dalıyla BİREBİR.
        .func_type => |f| {
            try buf.appendSlice(self.allocator, "func_");
            for (f.params) |p| {
                try appendMangledTypeExprName(self, buf, p);
                try buf.appendSlice(self.allocator, "_");
            }
            try appendMangledTypeExprName(self, buf, f.return_type.*);
        },
        .optional => return error.Unsupported,
        // Faz NN.2: `Box[pkg.module.Foo]` gibi bir generic tip ARGÜMANI —
        // checker'ın `appendMangledType`inin `.class` dalı ZATEN ÇÖZÜLMÜŞ
        // mangled isimle çalıştığından, BURADA da AYNI mangled ismi
        // (`mangledQualifiedClassName`) üretip yazıyoruz.
        .qualified => |segments| try buf.appendSlice(self.allocator, try mangledQualifiedClassName(self, segments)),
    }
}

/// R2-C.1/C.2 (v2.2.61): sınıf adından değer `TypeInfo`su. Düz enumlar (bkz. `ast.ClassDef.isFlatEnum`) ARC nesnesi değil tahsissiz `int`
/// etiketidir: `heap = .none`, sınıf adı taşımaz (metod çağrısı sınıfı checker'ın `__nox_flat` işaretçisinden alır).
pub fn classTypeInfo(self: *Codegen, name: []const u8) TypeInfo {
    if (self.flat_enums.contains(name)) return .{ .qtype = .l };
    return .{ .qtype = .l, .heap = .class, .class_name = name };
}

pub fn resolveType(self: *Codegen, te: ast.TypeExpr) CodegenError!TypeInfo {
    switch (te) {
        .simple => |name| {
            if (std.mem.eql(u8, name, "int")) return .{ .qtype = .l };
            if (std.mem.eql(u8, name, "float")) return .{ .qtype = .d };
            if (std.mem.eql(u8, name, "bool")) return .{ .qtype = .w };
            if (std.mem.eql(u8, name, "None")) return .{ .qtype = .none };
            if (std.mem.eql(u8, name, "str")) return .{ .qtype = .l, .heap = .str };
            // v2.2.77: `bytes` = `str` ile AYNI çalışma zamanı temsili (statik ayrım yalnızca checker'dadır).
            if (std.mem.eql(u8, name, "bytes")) return .{ .qtype = .l, .heap = .str };
            // `ptr` — Faz 20'nin ikinci artımı (bkz. nox-teknik-
            // spesifikasyon.md §3.20): ARC-İZLENMEYEN opak bir işaretçi
            // (`heap = .none`, `list`/`class` gibi ÖZEL bir dispatch
            // GEREKTİRMEZ — düz bir `l` değeridir, `int` gibi).
            if (std.mem.eql(u8, name, "ptr")) return .{ .qtype = .l, .heap = .none };
            // v2.0 madde 4 (bkz. nox-teknik-spesifikasyon.md §3.192):
            // sabit-genişlikli tamsayılar — `checker.zig`nin `typeExprToType`ı
            // İLE AYNI `std.meta.stringToEnum` deseni. `qtype`, kind'in
            // HESAPLAMA sınıfını taşır (`abi.fixedIntComputeClass`) —
            // DEPOLAMA genişliği AYRICA `fixed_int` alanından türetilir.
            if (std.meta.stringToEnum(types.FixedIntKind, name)) |kind| {
                return .{ .qtype = abi.fixedIntComputeClass(kind), .fixed_int = kind };
            }
            if (self.classes.contains(name)) return classTypeInfo(self, name);
            // Bulundu (bkz. proje belleği "from-import class type
            // annotations" görevi, `Codegen.from_imports`in belge notu İLE
            // AYNI gerekçe): `checker.zig`nin `typeExprToType`iyle AYNI
            // geri düşüş — `from X import Y` İLE bağlanan ÇIPLAK bir sınıf
            // adı.
            if (self.from_imports.get(name)) |mangled| {
                if (self.classes.contains(mangled)) return classTypeInfo(self, mangled);
            }
            // Değer tipi konumundaki bir protokol adı (`list[Shape]`, `x: Shape`): checker onu sentezlenen soyut taban sınıfa
            // (`Shape__Base`, bkz. `checker.ensureProtocolBase`) çözmüştür; sınıf kaydı ek sınıf olarak buradadır.
            const base_name = try std.fmt.allocPrint(self.allocator, "{s}__Base", .{name});
            if (self.classes.contains(base_name)) return classTypeInfo(self, base_name);
            return error.Unsupported;
        },
        .generic => |g| {
            // v2.0 madde 6: `ptr[T]` — çıplak `ptr`in (satır ~132, hiç
            // dokunulmayan) tipli karşılığı. `list[T]`nin AYNI `elem_qtype`/
            // `elem_heap_info`/`elem_is_str`/`elem_fixed_int` betimleyici
            // ailesini yeniden kullanır (bkz. plan dosyası §1) — AMA
            // `LIST_HEADER_SIZE`/append makinesi OLMADAN (`ptr[T]` başlıksız
            // DÜZ bir adrestir) VE `heap = .typed_ptr` İLE (ASLA ARC-
            // izlenmez — `isHeapManaged`e KESİNLİKLE eklenmedi).
            if (std.mem.eql(u8, g.name, "ptr")) {
                if (g.args.len != 1) return error.Unsupported;
                const elem = try self.resolveType(g.args[0]);
                var elem_heap_info: ?*const ElemHeapInfo = null;
                if (elem.heap == .class or elem.heap == .list or elem.heap == .str or elem.heap == .closure or elem.heap == .dict) {
                    const info = try self.allocator.create(ElemHeapInfo);
                    info.* = .{ .heap = elem.heap, .class_name = elem.class_name, .elem_qtype = elem.elem_qtype, .nested = elem.elem_heap_info, .elem_is_str = elem.elem_is_str, .func_sig = elem.func_sig, .dict_info = elem.dict_info };
                    elem_heap_info = info;
                } else if (elem.heap != .none) {
                    return error.Unsupported;
                }
                return .{
                    .qtype = .l,
                    .heap = .typed_ptr,
                    .elem_qtype = elem.qtype,
                    .elem_heap_info = elem_heap_info,
                    .elem_is_str = elem.heap == .str,
                    .elem_fixed_int = elem.fixed_int,
                };
            }
            if (std.mem.eql(u8, g.name, "dict")) {
                if (g.args.len != 2) return error.Unsupported;
                const key = try self.resolveType(g.args[0]);
                const value = try self.resolveType(g.args[1]);
                // v1 kapsamı (checker.zig'in `typeExprToType`indeki
                // `"dict"` dalıyla TUTARLI): K int/bool/str, V int/float/
                // bool/str/sınıf (Faz OO.4) — list/dict/Task/Channel
                // anahtar/değer checker'da ZATEN reddedilir, burası
                // savunmacıdır.
                if (key.heap != .none and key.heap != .str) return error.Unsupported;
                if (value.heap != .none and value.heap != .str and value.heap != .class and value.heap != .list and value.heap != .dict) return error.Unsupported;
                const dinfo = try abi.makeDictInfo(self.allocator, key, value);
                return .{ .qtype = .l, .heap = .dict, .dict_info = dinfo };
            }
            const is_list = std.mem.eql(u8, g.name, "list");
            const is_task = std.mem.eql(u8, g.name, "Task");
            const is_channel = std.mem.eql(u8, g.name, "Channel");
            const is_thread_handle = std.mem.eql(u8, g.name, "ThreadHandle");
            const is_thread_channel = std.mem.eql(u8, g.name, "ThreadChannel");
            const is_task_local = std.mem.eql(u8, g.name, "TaskLocal");
            if (!(is_list or is_task or is_channel or is_thread_handle or is_thread_channel or is_task_local)) {
                // Faz P2.1: kullanıcı-tanımlı bir generic sınıf tip ifadesi
                // (ör. bir alan/parametre `Box[int]` OLARAK bildirilmiş) —
                // checker'ın ZATEN monomorphize edip `self.classes`e
                // kaydettiği mangled adı (bkz. `mangleGenericClassName`in
                // belge notu) BURADA YENİDEN HESAPLAYIP arar. Bulunamazsa
                // (`g.name` gerçekten bilinmeyen bir isimse) `error.
                // Unsupported`a düşülür — checker BUNU ZATEN reddetmiş
                // olmalıydı, bu SAVUNMACI bir GÜVENLİK AĞIdır.
                const mangled = try mangleGenericClassName(self, g.name, g.args);
                if (self.classes.contains(mangled)) {
                    return classTypeInfo(self, mangled);
                }
                // Bulundu (bkz. proje belleği "4 yeni stdlib modülü" planı,
                // nox.collections): `.simple` dalı (satır ~109) `from_imports`
                // geri düşüşüne SAHİPTİ ama BU dal DEĞİLDİ — `from nox.
                // collections import Stack` İLE getirilen bir generic sınıf,
                // `g.name` HÂLÂ ÇIPLAK "Stack" OLDUĞUNDAN (module_loader'ın
                // `renameTypeExpr`i `.generic` kolunda YALNIZCA `g.args`ı
                // yeniden adlandırır, `g.name`i DEĞİL — bkz. onun belge notu)
                // `mangleGenericClassName(self, "Stack", ...)` checker'ın
                // GERÇEKTEN kaydettiği (modül-önekli TABAN isimden türeyen)
                // mangled adla HİÇ EŞLEŞMEZDİ. `from_imports` üzerinden
                // TABAN ismi çözüp mangling'i O isimle TEKRARLIYORUZ.
                if (self.from_imports.get(g.name)) |mangled_base| {
                    const mangled2 = try mangleGenericClassName(self, mangled_base, g.args);
                    if (self.classes.contains(mangled2)) {
                        return classTypeInfo(self, mangled2);
                    }
                }
                // C15d: `m.Box[int]` — noktalı jenerik ad alias ikamesi + `_` mangling ile çözülür.
                if (std.mem.indexOfScalar(u8, g.name, '.') != null) {
                    const mangled3 = try mangleGenericClassName(self, try qualifiedGenericBase(self, g.name), g.args);
                    if (self.classes.contains(mangled3)) {
                        return classTypeInfo(self, mangled3);
                    }
                }
                return error.Unsupported;
            }
            if (g.args.len != 1) return error.Unsupported;
            const elem = try self.resolveType(g.args[0]);
            var elem_heap_info: ?*const ElemHeapInfo = null;
            // `str` DAHİL — bkz. `ElemHeapInfo.nested`in belge notu:
            // stdlib fazı §B'den beri `str` de ARC-yönetimli, `list[str]`
            // elemanlarının özyinelemeli release'e girmesi İÇİN burada da
            // `elem_heap_info` doldurulmalı (`genListElemRelease`in
            // `info.nested`in `.str` özel durumuna bkz.).
            // Faz U.4.5: `.closure` EKLENDİ — üst-düzey fonksiyonların
            // birinci-sınıf DEĞER olarak kullanılabilmesiyle (bkz.
            // `checker.zig`nin `functions_used_as_value`i) `list[(T)->U]`
            // ARTIK GERÇEK bir kullanım senaryosu (bkz. `stdlib/nox/
            // router.nox`). DAHA ÖNCE bu dal `.closure`u ATLIYORDU —
            // `genListElemRelease`in listenin KENDİSİ DÜŞÜRÜLDÜĞÜNDE
            // eleman closure'larını HİÇ serbest BIRAKMAMASINA (GERÇEK bir
            // sızıntı) yol AÇARDI.
            // Bulundu (nyx framework — bkz. proje belleği "NOX_LIMITATIONS.md
            // incelemesi", C1): `.dict` EKLENDİ — `dict` (Faz FF.3'ten beri
            // `str`/`list`/`class` İLE AYNI TAM ARC modelinde, bkz. `HeapKind`in
            // belge notu) bir `list[T]`nin ELEMAN tipi OLARAK kullanıldığında
            // (`list[dict[str,str]]`) BU dal ÖNCEDEN `.dict`i ATLIYORDU —
            // `error.Unsupported`a düşüp "desteklenmeyen bir yapı" hatasıyla
            // ÇÖKÜYORDU (checker ZATEN kabul ettiğinden — `Type`, `list`nin
            // eleman tipinin `dict` OLMASINI hiç KISITLAMAZ — bu SADECE
            // codegen'in `ElemHeapInfo`sunda eksik bir dal, mimari bir sınır
            // DEĞİLDİ).
            if (elem.heap == .class or elem.heap == .list or elem.heap == .str or elem.heap == .closure or elem.heap == .dict) {
                const info = try self.allocator.create(ElemHeapInfo);
                info.* = .{ .heap = elem.heap, .class_name = elem.class_name, .elem_qtype = elem.elem_qtype, .nested = elem.elem_heap_info, .elem_is_str = elem.elem_is_str, .func_sig = elem.func_sig, .dict_info = elem.dict_info };
                elem_heap_info = info;
            } else if (elem.heap != .none) {
                return error.Unsupported;
            }
            // v2.0 madde 4 (Faz D): `list[u8]`/vb. — eleman SKALER (heap=
            // .none) AMA sabit-genişlikli bir kind taşıyorsa, BUNU `elem_
            // heap_info` ÜZERİNDEN DEĞİL (bkz. AŞAĞIDAKİ bulgu — `elem_
            // heap_info != null` KODUN PEK ÇOK yerinde "eleman HEAP-
            // yönetimli" ANLAMINA GELİYOR, GERÇEK bir bellek-bozulması/
            // release-adı çözümleme çökmesi riski ÇALIŞTIRILIP BULUNDU),
            // TAMAMEN AYRI bir TOP-LEVEL `elem_fixed_int` alanıyla taşırız
            // (bkz. `TypeInfo`/`Value`nin YENİ alanı) — `elem_heap_info`nin
            // KENDİSİ bu durumda `null` KALIR (mevcut TÜM release/retain
            // kod yollarının davranışı TAMAMEN DEĞİŞMEZ).
            const elem_fixed_int = elem.fixed_int;
            // `list[T]`nin KENDİSİ (heap=.list) ARC-yönetimlidir (refcount
            // başlığı, retain-on-alias). `Task[T]`/`Channel[T]`nin KENDİSİ
            // İSE DEĞİLDİR (heap=.task/.channel, `isHeapManaged`in DIŞINDA
            // — bkz. `HeapKind`in belge notu) — zamanlayıcı kendi ömrünü
            // kendi yönetir, kapsam-sonu temizliği DOĞRUDAN bir `nox_async_
            // destroy_task`/`nox_channel_destroy` çağrısıdır (predecrement
            // YOK, bkz. `releaseAllLocalsExcept`). `elem_qtype`/
            // `elem_heap_info`/`elem_is_str` PAYLOAD (T) tipini tam olarak
            // taşır — `await`/`Channel.recv`in doğru tipte bir SONUÇ değeri
            // üretebilmesi için (bkz. `genAwaitExpr`, `genChannelOp`).
            return .{
                .qtype = .l,
                .heap = if (is_list) .list else if (is_task) .task else if (is_channel) .channel else if (is_thread_handle) .thread_handle else if (is_thread_channel) .thread_channel else .task_local,
                // v1.142.19: `list[bool]` elemanları 1 bayt (`.b`); Task/Channel/... yükleri değişmez.
                .elem_qtype = if (is_list) abi.elemStorageQtype(elem.qtype, elem.fixed_int, elem.heap) else elem.qtype,
                .elem_heap_info = elem_heap_info,
                .elem_is_str = elem.heap == .str,
                .elem_fixed_int = elem_fixed_int,
            };
        },
        // Faz U.4.3: bir closure değeri, ARC pointer AÇISINDAN `class`
        // İLE AYNIdır (bkz. `HeapKind.closure`nin belge notu) — YALNIZCA
        // `class_name` (BURADA bilinçli olarak `null`, çünkü SALT bir
        // TİP İFADESİNDEN hangi SOMUT closure kastedildiği bilinemez)
        // gerçek bir SOMUT closure DEĞERİNİN (bir iç içe `def` deyiminin
        // KENDİSİ tarafından, bkz. `genNestedFuncDef`) `VarInfo`sinde
        // doldurulur. Faz U.4.4: STATİK imza (`func_sig`, bkz.
        // `FuncSigInfo`in belge notu) BURADA, tip ifadesinin KENDİSİNDEN
        // her zaman TAM olarak çözülür — dolaylı çağrının (`genCall`in
        // `.closure` dalı) argüman/dönüş tiplerini bilebilmesi İÇİN
        // yeterlidir, SOMUT closure'ın kimliği GEREKMEZ.
        .func_type => |ft| {
            const params = try self.allocator.alloc(TypeInfo, ft.params.len);
            for (ft.params, 0..) |pt, i| params[i] = try self.resolveType(pt);
            const ret = try self.resolveType(ft.return_type.*);
            const sig = try self.allocator.create(FuncSigInfo);
            sig.* = .{ .params = params, .ret = ret };
            return .{ .qtype = .l, .heap = .closure, .func_sig = sig };
        },
        // Faz FF.6 (bkz. nox-teknik-spesifikasyon.md §3.65): `T | None`.
        // TAM ARC-yönetimli heap tipler (`class`/`str`/`list`/`dict`/
        // `closure` — bkz. `isHeapManaged`) VE `ptr` İÇİN Optional'ın
        // çalışma zamanı temsili taban tiple TAMAMEN AYNIDIR (null
        // pointer = None, dolu pointer = Some(x)) — ARC release/eşitlik/
        // trace/gc-free KODUNUN HİÇBİRİ DEĞİŞMEZ (zaten null-güvenli,
        // bkz. `releaseValueIfSet`); retain'e de AYRICA bir null-güvenlik
        // eklendi (bkz. `emitInlineRetain`in belge notu). Bu yüzden
        // burada YALNIZCA taban tipin `TypeInfo`si AYNEN döndürülür —
        // codegen SEVİYESİNDE ayrı bir "Optional" temsili YOKTUR
        // (yalnızca checker'ın daraltma denetimi bu ayrımı bilir).
        // BİLİNÇLİ v1 DIŞI bırakılanlar: `Task`/`Channel`/`ThreadHandle`/
        // `ThreadChannel` (ARC-DIŞI, KENDİ ayrı yıkım mekanizmaları var —
        // bkz. `destroyNonArcValue`, null-güvenlikleri AYRICA
        // doğrulanmadı).
        .optional => |inner_te| {
            const inner = try self.resolveType(inner_te.*);
            const is_ptr = switch (inner_te.*) {
                .simple => |n| std.mem.eql(u8, n, "ptr"),
                else => false,
            };
            if (isHeapManaged(inner.heap) or is_ptr) return inner;
            // Faz FF.6.4: `int | None`/`float | None`/`bool | None` —
            // İLKELLERİN QBE'de "boş" temsil edecek yedek biti
            // OLMADIĞINDAN (bkz. spec §3.65), tek-alanlı, ARC-yönetimli
            // BASİT bir kutu (`HeapKind.boxed_scalar`) İÇİNE sarılır.
            // `elem_qtype` KUTUNUN İÇİNDEKİ GERÇEK skaler QBE tipini
            // taşır (`list[T]`in `elem_qtype`iyle AYNI deseni yeniden
            // kullanır) — kutunun KENDİSİ HER ZAMAN `.l` (pointer).
            if (inner.heap == .none and (inner.qtype == .l or inner.qtype == .d or inner.qtype == .w)) {
                return .{ .qtype = .l, .heap = .boxed_scalar, .elem_qtype = inner.qtype };
            }
            return error.Unsupported;
        },
        // Faz NN.2: `pkg.module.ClassName` — checker'ın `typeExprToType`
        // İLE AYNI alias-ikame + `_`-mangling mantığı (bkz. `Codegen.
        // module_aliases`in belge notu) — codegen KENDİ BAĞIMSIZ kopyasını
        // yapmak ZORUNDADIR çünkü checker `ast.TypeExpr.qualified`'ı YERİNDE
        // mangled forma YENİDEN YAZAMAZ (`from_imports`in AYNI kısıtı).
        // Checker BUNU ZATEN başarıyla çözmüş OLMALIDIR (aksi halde tip
        // denetimi BAŞARISIZ olurdu) — burası SAVUNMACI bir güvenlik ağıdır.
        .qualified => |raw_segments| {
            const mangled_name = try mangledQualifiedClassName(self, raw_segments);
            if (self.classes.contains(mangled_name)) {
                return classTypeInfo(self, mangled_name);
            }
            return error.Unsupported;
        },
    }
}

// ---- Sınıf kaydı (fonksiyon/main gövdeleri üretilmeden ÖNCE tamamlanmalı) ----

/// Faz 7 (tekli kalıtım): `class_defs`i TABAN sınıf ÖNCE, türetilen SONRA
/// olacak şekilde bir İŞ LİSTESİ (worklist) İLE kaydeder — `registerClass`ın
/// alan/metod DÜZLEŞTİRMESİ tabanın ZATEN TAM doldurulmuş `ClassInfo`suna
/// ihtiyaç duyar (checker.zig'in `registerClassesInOrder`ıyla AYNI
/// gerekçe/tasarım). Checker BU sıralamayı ZATEN doğruladığından (döngüsel
/// kalıtım/bilinmeyen taban DERLEME buraya HİÇ ULAŞAMAZ) burada SADECE
/// savunmacı bir `error.Unsupported` vardır.
/// Bulundu (Aether NOX_LIMITATIONS.md madde 13 — çapraz-modül sınıf
/// kalıtımı, bkz. `Codegen.resolved_bases`nin belge notu): `cd.base`
/// ÇIPLAK bir from-import ismi OLABİLİR — checker'ın ZATEN DOĞRU
/// çözümlediği adı (`resolved_bases`, `cd.name` anahtarlı) TERCİH eder,
/// YOKSA (taban YOK ya da harita bu sınıfı HİÇ İÇERMİYOR) `cd.base`e
/// GERİ DÜŞER.
fn resolveClassBase(resolved_bases: std.StringHashMapUnmanaged([]const u8), cd: ast.ClassDef) ?[]const u8 {
    return resolved_bases.get(cd.name) orelse cd.base;
}

pub fn registerClassesInOrder(self: *Codegen, class_defs: []const ast.ClassDef) CodegenError!void {
    var remaining: std.ArrayListUnmanaged(ast.ClassDef) = .empty;
    try remaining.appendSlice(self.allocator, class_defs);
    var processed: std.StringHashMapUnmanaged(void) = .{};
    while (remaining.items.len > 0) {
        var progress = false;
        var i: usize = 0;
        while (i < remaining.items.len) {
            const cd = remaining.items[i];
            const base_name = resolveClassBase(self.resolved_bases, cd);
            var ready = base_name == null or processed.contains(base_name.?);
            for (cd.mixins) |m| if (!processed.contains(m)) {
                ready = false;
            };
            if (ready) {
                try self.registerClass(cd);
                try processed.put(self.allocator, cd.name, {});
                _ = remaining.swapRemove(i);
                progress = true;
            } else {
                i += 1;
            }
        }
        if (!progress) return error.Unsupported;
    }
}

/// Faz 7: `class_defs`teki HER `cd.base`i (KENDİSİ VE hedefi) toplayan,
/// SAF/sıraya BAĞIMSIZ bir ön-tarama — bir sınıfın kalıtıma KATILIP
/// KATILMADIĞINI (`ClassInfo.has_vtable`), o sınıf HENÜZ (taban-önce
/// sırada) kaydedilmeden ÖNCE bilmek İçin gerekir (bir taban sınıfın
/// KENDİ nesne düzeni, HENÜZ KAYDEDİLMEMİŞ bir alt sınıfın var OLUP
/// OLMADIĞINA bağlı olduğundan — bkz. Faz 7 tasarım notu, "ileri bilgi
/// problemi").
pub fn computeInheritingClasses(allocator: std.mem.Allocator, class_defs: []const ast.ClassDef, resolved_bases: std.StringHashMapUnmanaged([]const u8)) !std.StringHashMapUnmanaged(void) {
    var set: std.StringHashMapUnmanaged(void) = .{};
    for (class_defs) |cd| {
        if (resolveClassBase(resolved_bases, cd)) |b| {
            try set.put(allocator, cd.name, {});
            try set.put(allocator, b, {});
        }
        // çoklu kalıtım: sınıf ve her mixin tabanı kalıtıma katılır (vptr + dinamik release/dispatch)
        for (cd.mixins) |m| {
            try set.put(allocator, cd.name, {});
            try set.put(allocator, m, {});
        }
    }
    return set;
}

/// `init` gövdesindeki `self.<ad> = ...` atamalarından henüz kayıtlı olmayan alanları `info`ya ekler (alan tipi: bildirimden ya da değerden çıkarım).
fn registerInitFields(self: *Codegen, cd: ast.ClassDef, init: ast.FuncDef, info: *types.ClassInfo, layout_cursor: *usize, field_base_offset: usize) CodegenError!void {
    for (init.body) |stmt| {
        if (stmt.kind != .assign) continue;
        const a = stmt.kind.assign;
        if (a.target != .attribute) continue;
        const attr = a.target.attribute;
        if (attr.obj.* != .identifier or !std.mem.eql(u8, attr.obj.identifier, "self")) continue;
        var exists = false;
        for (info.fields.items) |f| {
            if (std.mem.eql(u8, f.name, attr.attr)) {
                exists = true;
                break;
            }
        }
        if (exists) continue;
        // `self.x: T = v`: bildirilen tip değerden çıkarılana (boş literal, çağrı vb.) tercih edilir.
        const ftype = if (a.ann) |ann| try self.resolveType(ann) else try self.inferFieldType(cd.name, init.params[1..], a.value);
        const offset = if (miFieldOffset(self, cd.name, attr.attr, field_base_offset)) |o|
            o
        else if (info.layout_mode == .default)
            field_base_offset + (info.fields.items.len) * FIELD_SLOT_SIZE
        else
            abi.nextFieldOffset(layout_cursor, info.layout_mode, ftype);
        try info.fields.append(self.allocator, .{ .name = attr.attr, .info = ftype, .offset = offset });
    }
}

/// Çoklu kalıtım bileşenindeki bir sınıfın `name` alanının renklendirilmiş ofseti (bkz. `mi_layout.zig`); mixin içermeyen sınıflar için `null`.
fn miFieldOffset(self: *Codegen, class_name: []const u8, name: []const u8, field_base_offset: usize) ?usize {
    const comp = self.mi.comp_of.get(class_name) orelse return null;
    const slot = self.mi.fieldSlot(self.allocator, comp, name) orelse return null;
    return field_base_offset + slot * FIELD_SLOT_SIZE;
}

/// `registerClass`ın toplam boyutu: çoklu kalıtım sınıflarında alan ofsetleri seyrek olabilir (renklendirme), boyut en yüksek ofseti kapsar.
fn classTotalSize(info: *const types.ClassInfo, is_mi: bool, field_base_offset: usize, layout_cursor: usize) usize {
    if (is_mi) {
        var end: usize = field_base_offset;
        for (info.fields.items) |f| end = @max(end, f.offset + FIELD_SLOT_SIZE);
        return end;
    }
    return if (info.layout_mode == .default)
        field_base_offset + info.fields.items.len * FIELD_SLOT_SIZE
    else
        layout_cursor;
}

/// Çoklu kalıtım: sınıf, her mixin tabanının TÜM alanlarına sahip olmalıdır (mixin tipli kod bu alanları bu nesnede, mixin'in kendi ofsetlerinde okur/yazar).
/// Zaten varsa tipleri aynı olmalıdır (aksi halde mixin tipli kod yanlış tipte okurdu).
fn addMixinFields(self: *Codegen, cd: ast.ClassDef, info: *types.ClassInfo, field_base_offset: usize) CodegenError!void {
    for (cd.mixins) |mn| {
        const mi = self.classes.get(mn) orelse continue;
        for (mi.fields.items) |mf| {
            var found = false;
            for (info.fields.items) |f| {
                if (!std.mem.eql(u8, f.name, mf.name)) continue;
                found = true;
                if (f.offset != mf.offset or f.info.qtype != mf.info.qtype or f.info.heap != mf.info.heap) return error.Unsupported;
                break;
            }
            if (found) continue;
            try info.fields.append(self.allocator, .{ .name = mf.name, .info = mf.info, .offset = miFieldOffset(self, cd.name, mf.name, field_base_offset) orelse return error.Unsupported });
        }
    }
}

pub fn registerClass(self: *Codegen, cd: ast.ClassDef) CodegenError!void {
    var init_fd: ?ast.FuncDef = null;
    for (cd.methods) |m| {
        if (std.mem.eql(u8, m.name, "__init__")) init_fd = m;
    }

    var info: types.ClassInfo = .{};
    info.base = resolveClassBase(self.resolved_bases, cd);
    info.has_vtable = self.inheriting_classes.contains(cd.name);
    info.mixins = cd.mixins;
    const mi_comp: ?usize = self.mi.comp_of.get(cd.name);
    const is_mi = mi_comp != null;
    const field_base_offset = TAG_SIZE + (if (info.has_vtable) types.VTABLE_PTR_SIZE else 0);
    // v2.0 madde 5: `cd.decorators`i BAĞIMSIZ olarak yeniden ayrıştırır
    // (checker.zig'in `registerClassSignatures`ıyla AYNI mantık, arg
    // şekli/taban-tutarlılık DOĞRULAMASI checker'da ZATEN yapıldığından
    // BURADA GÜVENLE varsayılır — sadece SONUCU okur). Faz B: `layout_mode`
    // BURADA doldurulur AMA offset aritmetiği HENÜZ etkilenmez (Faz D) —
    // TÜM mevcut IR fixture'larının DEĞİŞMEDEN kalması BUNU KANITLAR.
    var saw_repr_c = false;
    var saw_packed = false;
    for (cd.decorators) |dec| {
        if (std.mem.eql(u8, dec.name, "repr")) saw_repr_c = true;
        if (std.mem.eql(u8, dec.name, "packed")) saw_packed = true;
    }
    info.layout_mode = if (saw_packed) .packed_ else if (saw_repr_c) .repr_c else .default;

    // Faz 7: taban sınıfın (bu noktada `registerClassesInOrder` sayesinde
    // ZATEN TAM kaydedilmiş) alanlarını/metodlarını KOPYALA — "en az
    // invaziv strateji" (checker.zig'in `registerClassSignatures`ıyla
    // AYNI gerekçe). Codegen'in checker'DAN FARKLI olarak İKİNCİ bir
    // "gövde denetiminden SONRA tamamlayıcı kopyalama" adımına İHTİYACI
    // YOKTUR — `inferFieldType` HER ZAMAN SADECE bu sınıfın KENDİ
    // `__init__` AST'sini tarar (başka bir sınıfın gövdesinin ÖNCE
    // işlenmiş OLMASINA hiç bağımlı DEĞİL), bu yüzden taban-önce KAYIT
    // sırası (checker'ın taban-önce GÖVDE DENETİM sırasından FARKLI
    // olarak) TEK BAŞINA yeterlidir.
    var base_info: ?types.ClassInfo = null;
    if (info.base) |base_name| {
        base_info = self.classes.get(base_name).?;
        for (base_info.?.fields.items) |f| try info.fields.append(self.allocator, f);
    }

    // v2.0 madde 5: `@repr("C")`/`@packed` İçin GERÇEK bayt offset'i bir
    // TAŞINAN "kürsör" İLE hesaplanır — taban sınıf VARSA `base_info.
    // total_size`ten (base'in KENDİ alanları ZATEN offsetleriyle
    // KOPYALANDI, kürsör SADECE bu sınıfın KENDİ YENİ alanları İçİn
    // İLERLER), YOKSA `field_base_offset`ten başlar. `default` mod İçİn
    // BU DEĞİŞKEN HİÇ KULLANILMAZ — eski `index * FIELD_SLOT_SIZE`
    // formülü AYNEN korunur (204 fixture'lık IR-birebir garantisi).
    var layout_cursor: usize = if (base_info) |bi| bi.total_size else field_base_offset;

    // Faz FF.5 (bkz. nox-teknik-spesifikasyon.md §3.64): AÇIKÇA
    // bildirilen alanlar, `__init__` gövdesi taranmadan ÖNCE (bildirim
    // SIRASIYLA) `info.fields`e eklenir — tipleri `resolveType` İLE
    // DOĞRUDAN çözülür (metod parametreleri/dönüşleri İçin ZATEN
    // kullanılan AYNI genel çözücü), `inferFieldType`nin dar
    // YETENEĞİNİ (yalnızca `self`/`__init__` parametresi/literal)
    // TAMAMEN ATLAR. Aşağıdaki `__init__`-tarama döngüsünün MEVCUT
    // "zaten var mı" kontrolü (`exists`), bu ÖNCEDEN eklenmiş alanları
    // OTOMATİK olarak ATLAR — `inferFieldType`e HİÇ uğramazlar.
    for (cd.fields) |fd| {
        const ft = try self.resolveType(fd.type_expr);
        const offset = if (miFieldOffset(self, cd.name, fd.name, field_base_offset)) |o|
            o
        else if (info.layout_mode == .default)
            field_base_offset + (info.fields.items.len) * FIELD_SLOT_SIZE
        else
            abi.nextFieldOffset(&layout_cursor, info.layout_mode, ft);
        try info.fields.append(self.allocator, .{ .name = fd.name, .info = ft, .offset = offset });
    }
    // Mixin başlatıcıları (`__nox_init_<Mixin>`, bkz. `mixin_flatten.zig`) da alan oluşturur: alanları `__init__`ten önce taranır.
    for (cd.methods) |mi| {
        if (!std.mem.startsWith(u8, mi.name, "__nox_init_")) continue;
        try registerInitFields(self, cd, mi, &info, &layout_cursor, field_base_offset);
    }
    if (is_mi and info.layout_mode != .default) return error.Unsupported;
    if (init_fd) |init| {
        try registerInitFields(self, cd, init, &info, &layout_cursor, field_base_offset);
        try addMixinFields(self, cd, &info, field_base_offset);
        info.total_size = classTotalSize(&info, is_mi, field_base_offset, layout_cursor);

        const iparams = try self.allocator.alloc(TypeInfo, init.params.len - 1);
        for (init.params[1..], 0..) |p, i| iparams[i] = try self.resolveType(p.type_expr);
        info.init_params = iparams;
        info.init_owner = cd.name;
        try computeSimpleInit(self, &info, init, iparams);
    } else if (base_info) |bi| {
        // Faz 7: bu sınıfın KENDİ `__init__`i yok — taban sınıfın
        // kurucusunu (parametreleri VE hangi sınıfın onu GERÇEKTEN
        // uyguladığını) OLDUĞU GİBİ MİRAS AL (Python-tarzı örtük kurucu
        // zincirleme — checker.zig'in `registerClassSignatures`ıyla AYNI
        // semantik).
        info.has_init = bi.has_init;
        info.init_params = bi.init_params;
        info.init_owner = bi.init_owner;
        try addMixinFields(self, cd, &info, field_base_offset);
        info.total_size = classTotalSize(&info, is_mi, field_base_offset, layout_cursor);
    } else {
        // `__init__`i olmayan (VE taban sınıfı da OLMAYAN) sınıf (bkz.
        // `ClassInfo.has_init`in belge notu): kurucu 0 argüman alır —
        // checker zaten bu durumda çağrı sitesinde 0 argüman şart koşar
        // (bkz. checker.zig, `checkCall`in `.identifier` dalı, `init_sig
        // orelse` varsayılanı). Faz FF.5: bildirilen alanlar (varsa) YİNE
        // de `info.fields`de KALIR (yukarıda eklendi) — ama checker BU
        // durumu (bildirilen bir alanın `__init__` OLMADIĞI İçin HİÇ
        // atanamaması) ZATEN `UnassignedField` İLE REDDETTİĞİNDEN (bkz.
        // `checkClassBody`), bu yol PRATİKTE codegen'e HİÇ ULAŞMAZ —
        // yalnızca savunmacı tutarlılık İçin `total_size` yine de
        // alanları HESABA katar.
        info.has_init = false;
        try addMixinFields(self, cd, &info, field_base_offset);
        info.total_size = classTotalSize(&info, is_mi, field_base_offset, layout_cursor);
    }
    info.class_id = self.next_class_id;
    self.next_class_id += 1;

    // Faz 7: taban sınıfın metodlarını (SAHİP/owner + vtable slotuyla
    // BİRLİKTE) KOPYALA — miras alınan, override EDİLMEMİŞ bir metod
    // İçin `owner`/`slot` DEĞİŞMEDEN kalır (`genMethodCall`in ÜRETTİĞİ
    // sembol/dispatch, TABANIN KENDİ gövdesine gider).
    var next_slot: usize = 0;
    if (base_info) |bi| {
        var mit = bi.methods.iterator();
        while (mit.next()) |e| try info.methods.put(self.allocator, e.key_ptr.*, e.value_ptr.*);
        next_slot = bi.next_vtable_slot;
    }
    for (cd.methods) |m| {
        if (std.mem.eql(u8, m.name, "__init__")) continue;
        const params = try self.allocator.alloc(TypeInfo, m.params.len - 1);
        for (m.params[1..], 0..) |p, i| params[i] = try self.resolveType(p.type_expr);
        const ret = try self.resolveType(m.return_type);
        var slot: usize = 0;
        if (mi_comp) |comp| {
            // çoklu kalıtım: slot, bileşen-geneli renklendirmedeki metod adına aittir (aynı ad her sınıfta aynı slot)
            slot = self.mi.methodSlot(self.allocator, comp, m.name) orelse return error.Unsupported;
        } else if (info.has_vtable) {
            if (info.methods.get(m.name)) |inherited| {
                slot = inherited.slot; // override: AYNI slot (checker ZATEN imzanın TAM eşleştiğini doğruladı)
            } else {
                slot = next_slot;
                next_slot += 1;
            }
        }
        try info.methods.put(self.allocator, m.name, .{ .sig = .{ .params = params, .ret = ret }, .owner = cd.name, .slot = slot });
    }
    info.next_vtable_slot = if (mi_comp) |comp| self.mi.method_count.items[comp] else next_slot;
    if (info.methods.get("__del__")) |dm| info.del_owner = dm.owner;

    try self.classes.put(self.allocator, cd.name, info);
}

/// Bulundu, GERÇEK bir regresyon (bkz. proje belleği "modül-seviyesi
/// global durum" planı): İLK uygulama HER üst-düzey `var_decl`yi
/// KOŞULSUZ bir "global" sayıp `$main`in SIRADAN yerellerinden (bkz.
/// `codegen.zig`nin `loose` inşası) ÇIKARIYORDU — bu, SADECE üst-düzey
/// kodun KENDİSİ İçinde kullanılan (HİÇBİR fonksiyondan REFERANS
/// ALINMAYAN) sıradan bir betik değişkenini de (ör. `xs: list[int] =
/// [...]` + `for v in xs: ...`, HİÇ fonksiyon İÇERMEYEN onlarca MEVCUT
/// golden test) `self.vars`den ÇIKARDI — `genForList`/`genListAppend`
/// GİBİ ALICIYI `self.vars.get(isim)` İLE DOĞRUDAN (genExpr'in genel
/// düşüşünden BAĞIMSIZ) arayan ÖZEL-DURUM kod yolları BU YÜZDEN
/// `error.Unsupported`a düşüyordu (23 AYRI, TAMAMEN ilgisiz golden test
/// GERÇEKTEN kırıldı — tekrar-üretilip DOĞRULANDI). **Düzeltme:** bir
/// `var_decl`, YALNIZCA adı HİÇ OLMAZSA bir fonksiyon/metod gövdesinin
/// İÇİNDEN (nerede olursa olsun, iç içe `def`ler DAHİL) REFERANS
/// ALINIYORSA "global" sayılır — SAF üst-düzey betik değişkenleri
/// (fonksiyonlardan HİÇ erişilmeyenler) `$main`in SIRADAN bir yereli
/// olarak KALMAYA devam eder, DAVRANIŞLARI HİÇ DEĞİŞMEZ.
///
/// `registerClass`in AYNI alan-ofseti formülü (`idx * FIELD_SLOT_SIZE`),
/// ama `TAG_SIZE` YOK (opak globals bloğu bir ARC başlığı TAŞIMAZ —
/// `nox_alloc` İLE ayrılan DÜZ bellek). TÜM sınıflar KAYDEDİLDİKTEN
/// SONRA çağrılmalıdır (`generateModule`, sınıf kayıt döngülerinden
/// HEMEN SONRA) — bir global'in tipi `list[Foo]`/`Foo` OLABİLİR,
/// `resolveType`in `self.classes`e İHTİYACI VAR.
/// Bir ifadenin kökündeki çıplak isim: `cfg`, `cfg.secret_key`, `xs[i]`,
/// `xs[:]`. Çağrı/literal gibi bir kökte `null`.
fn exprRootIdent(expr: ast.Expr) ?[]const u8 {
    return switch (expr) {
        .identifier => |n| n,
        .attribute => |a| exprRootIdent(a.obj.*),
        .index => |i| exprRootIdent(i.obj.*),
        .slice => |s| exprRootIdent(s.obj.*),
        else => null,
    };
}

/// `nox.router.Router`ın codegen'deki mangled sınıf adı (bkz. `from nox.router import Router`).
const ROUTER_CLASS = "nox_router_Router";

/// v2.0.122: `r.get("/x", h)` gibi, alıcısı bir `Router` modül değişkeni olan DOĞRUDAN metod çağrısı (rota/ara katman kaydı). Başka sınıfların metodları (`app.run()`, `db.seed()`)
/// BİLİNÇLİ olarak dışarıda: onları her işçide yeniden çalıştırmak çift yan etki ya da engelleme demek olurdu.
fn exprIsRouterRegistration(expr: ast.Expr, router_vars: *const std.StringHashMapUnmanaged(void)) ?[]const u8 {
    if (expr != .call) return null;
    const callee = expr.call.callee.*;
    switch (callee) {
        .attribute => |attr| {
            if (attr.obj.* != .identifier) return null;
            const name = attr.obj.*.identifier;
            return if (router_vars.contains(name)) name else null;
        },
        else => return null,
    }
}

/// Son terfi `var_decl`ın (`last`) HEMEN ardından gelen bitişik rota-kaydı çağrılarını (arada yalnızca `def`/`class`/import/`pass` olabilir) kapsayacak biçimde sınırı uzatır.
/// Neden: LLVM'de bağlantılar farklı işçilerde çalışır ve her işçi modül durumunun kendi kopyasını görür; `router: Router = Router()` + `router.get(...)` kalıbında kayıtlar
/// yalnızca `$main`de kalırsa diğer işçilerin yönlendiricisi boş olur (eşzamanlı yükte ~%50 404). Uzatma kaynak sırasını bozmaz: aradaki hiçbir çalışma zamanı deyimi atlanmaz.
fn extendOverRouterRegistrations(module: ast.Module, last: usize, router_vars: *const std.StringHashMapUnmanaged(void), promoted: *const std.StringHashMapUnmanaged(void)) usize {
    var end = last;
    var i = last + 1;
    while (i < module.body.len) : (i += 1) {
        switch (module.body[i].kind) {
            .func_def, .class_def, .import_stmt, .from_import_stmt, .type_alias, .pass_stmt => continue,
            .expr_stmt => |e| {
                const root = exprIsRouterRegistration(e, router_vars) orelse break;
                if (!promoted.contains(root)) break;
                end = i;
            },
            else => break,
        }
    }
    return end;
}

/// `xs.append(...)` / `cfg.touch()`: alıcının kökü TERFİ ETMİŞ bir modül
/// değişkeni olan bir metod çağrısı. `print(x)` ve `boot(cfg)` DEĞİLDİR
/// (kök bir fonksiyon adıdır) — onlar `$main`de kalır.
fn exprIsPromotedMethodCall(expr: ast.Expr, is_promoted: *const std.StringHashMapUnmanaged(void)) bool {
    if (expr != .call) return false;
    const callee = expr.call.callee.*;
    switch (callee) {
        .attribute => |attr| {
            const root = exprRootIdent(attr.obj.*) orelse return false;
            return is_promoted.contains(root);
        },
        else => return false,
    }
}

/// `bound` (lambda parametresi / comprehension döngü değişkeni) DIŞINDAKİ
/// çıplak isimler. İlklendiricinin OKUDUĞU modül değişkenini, aynı adlı
/// bir döngü değişkeniyle karıştırmamak için bağlanan adlar düşülür.
fn collectFreeNamesExpr(a: std.mem.Allocator, expr: ast.Expr, bound: *const std.StringHashMapUnmanaged(void), out: *std.StringHashMapUnmanaged(void)) CodegenError!void {
    switch (expr) {
        .int_lit, .float_lit, .bool_lit, .string_lit, .bytes_lit, .none_lit => {},
        .identifier => |name| if (!bound.contains(name)) try out.put(a, name, {}),
        .unary => |u| try collectFreeNamesExpr(a, u.operand.*, bound, out),
        .kwarg => |k| try collectFreeNamesExpr(a, k.value.*, bound, out),
        .ternary => |t| {
            try collectFreeNamesExpr(a, t.cond.*, bound, out);
            try collectFreeNamesExpr(a, t.then_expr.*, bound, out);
            try collectFreeNamesExpr(a, t.else_expr.*, bound, out);
        },
        .binary => |b| {
            try collectFreeNamesExpr(a, b.left.*, bound, out);
            try collectFreeNamesExpr(a, b.right.*, bound, out);
        },
        .call => |c| {
            try collectFreeNamesExpr(a, c.callee.*, bound, out);
            for (c.args) |arg| try collectFreeNamesExpr(a, arg, bound, out);
        },
        .attribute => |attr| try collectFreeNamesExpr(a, attr.obj.*, bound, out),
        .slice => |sl| {
            try collectFreeNamesExpr(a, sl.obj.*, bound, out);
            if (sl.lo) |x| try collectFreeNamesExpr(a, x.*, bound, out);
            if (sl.hi) |x| try collectFreeNamesExpr(a, x.*, bound, out);
            if (sl.step) |x| try collectFreeNamesExpr(a, x.*, bound, out);
        },
        .index => |idx| {
            try collectFreeNamesExpr(a, idx.obj.*, bound, out);
            try collectFreeNamesExpr(a, idx.index.*, bound, out);
        },
        .list_lit => |elems| for (elems) |el| try collectFreeNamesExpr(a, el, bound, out),
        .tuple_lit => |elems| for (elems) |el| try collectFreeNamesExpr(a, el, bound, out),
        .dict_lit => |pairs| for (pairs) |p| {
            try collectFreeNamesExpr(a, p.key, bound, out);
            try collectFreeNamesExpr(a, p.value, bound, out);
        },
        .await_expr => |operand| try collectFreeNamesExpr(a, operand.*, bound, out),
        .spawn_expr => |operand| try collectFreeNamesExpr(a, operand.*, bound, out),
        .generic_construct => |g| for (g.args) |arg| try collectFreeNamesExpr(a, arg, bound, out),
        .lambda => |lam| {
            var inner: std.StringHashMapUnmanaged(void) = .empty;
            defer inner.deinit(a);
            var it = bound.iterator();
            while (it.next()) |e| try inner.put(a, e.key_ptr.*, {});
            for (lam.params) |p| try inner.put(a, p, {});
            try collectFreeNamesExpr(a, lam.body.*, &inner, out);
        },
        .list_comp => |lc| try collectFreeNamesComp(a, lc.elem, null, lc.clauses, bound, out),
        .dict_comp => |dc| try collectFreeNamesComp(a, dc.key, dc.value, dc.clauses, bound, out),
    }
}

fn collectFreeNamesComp(a: std.mem.Allocator, elem: *ast.Expr, value: ?*ast.Expr, clauses: []const ast.CompClause, bound: *const std.StringHashMapUnmanaged(void), out: *std.StringHashMapUnmanaged(void)) CodegenError!void {
    var inner: std.StringHashMapUnmanaged(void) = .empty;
    defer inner.deinit(a);
    var it = bound.iterator();
    while (it.next()) |e| try inner.put(a, e.key_ptr.*, {});
    for (clauses) |cl| switch (cl) {
        .for_clause => |fc| {
            try collectFreeNamesExpr(a, fc.iterable, &inner, out);
            try inner.put(a, fc.var_name, {});
        },
        .if_clause => |ce| try collectFreeNamesExpr(a, ce, &inner, out),
    };
    try collectFreeNamesExpr(a, elem.*, &inner, out);
    if (value) |v| try collectFreeNamesExpr(a, v.*, &inner, out);
}

fn promoteReferencedVars(a: std.mem.Allocator, refs: *const std.StringHashMapUnmanaged(void), var_index: *const std.StringHashMapUnmanaged(usize), promoted: *std.StringHashMapUnmanaged(void)) CodegenError!bool {
    var changed = false;
    var it = refs.keyIterator();
    while (it.next()) |k| {
        if (!var_index.contains(k.*)) continue;
        if (promoted.contains(k.*)) continue;
        try promoted.put(a, k.*, {});
        changed = true;
    }
    return changed;
}

fn ensureGlobalsReady(sink: report_sink.Sink, a: std.mem.Allocator, expr: ast.Expr, reader: []const u8, ready: *const std.StringHashMapUnmanaged(void), var_index: *const std.StringHashMapUnmanaged(usize), promoted: *const std.StringHashMapUnmanaged(void)) CodegenError!void {
    var refs: std.StringHashMapUnmanaged(void) = .empty;
    defer refs.deinit(a);
    var bound: std.StringHashMapUnmanaged(void) = .empty;
    defer bound.deinit(a);
    try collectFreeNamesExpr(a, expr, &bound, &refs);
    var it = refs.keyIterator();
    while (it.next()) |k| {
        if (!var_index.contains(k.*)) continue;
        if (!promoted.contains(k.*)) continue;
        if (ready.contains(k.*)) continue;
        sink.print("codegen: while preparing '{s}', the module variable '{s}', which has not been declared yet, is read; module variables seen by a function are initialised in declaration order\n", .{ reader, k.* });
        return error.GlobalInitOrder;
    }
}

/// `name` adlı bir değişkene modülde HERHANGİ bir yerde (iç içe bloklar, fonksiyon/metot gövdeleri dahil; yerel gölgelemeler de sayılır: muhafazakâr) yeniden atama var mı?
fn assignsName(stmts: []const ast.Stmt, name: []const u8) bool {
    for (stmts) |st| {
        switch (st.kind) {
            .assign => |a| switch (a.target) {
                .identifier => |n| if (std.mem.eql(u8, n, name)) return true,
                else => {},
            },
            .if_stmt => |i| {
                if (assignsName(i.then_body, name)) return true;
                for (i.elif_clauses) |e| if (assignsName(e.body, name)) return true;
                if (i.else_body) |eb| if (assignsName(eb, name)) return true;
            },
            .while_stmt => |w| if (assignsName(w.body, name)) return true,
            .for_stmt => |f| {
                if (std.mem.eql(u8, f.var_name, name) or assignsName(f.body, name)) return true;
            },
            .try_stmt => |t| {
                if (assignsName(t.try_body, name)) return true;
                for (t.except_clauses) |c| {
                    if (c.bind_name) |bn| if (std.mem.eql(u8, bn, name)) return true;
                    if (assignsName(c.body, name)) return true;
                }
                if (t.finally_body) |fb| if (assignsName(fb, name)) return true;
            },
            .with_stmt => |w| {
                if (w.binding) |b| if (std.mem.eql(u8, b, name)) return true;
                if (assignsName(w.body, name)) return true;
            },
            .lowlevel_stmt => |l| if (assignsName(l.body, name)) return true,
            // Faz 9.0: işlev `name`i YEREL bağlıyorsa (parametre/`var_decl`/döngü değişkeni...) içindeki atamalar yereldir; kitaplık işlevlerindeki sık adlar (`ch`, `s`, `i`) global'i sabitlemesin.
            .func_def => |fd| if (!shared_globals.funcBindsName(fd, name) and assignsName(fd.body, name)) return true,
            .class_def => |cd| for (cd.methods) |m| if (!shared_globals.funcBindsName(m, name) and assignsName(m.body, name)) return true,
            else => {},
        }
    }
    return false;
}

/// v2.1.117/v2.1.120: modül globals'ının işçilerle paylaşım biçimi (Faz 9.0). Her işçi bugün modül globals'ının KENDİ kopyasını taşır (`serve_multicore` fabrika modeli); sabit kalan skaler/`str` globaller
/// kopyalar arasında özdeştir (`none`). Değişken durum için:
/// - `scalar_shared`: yalnız yeniden atanan skaler (int/float/bool) globaller var → tek ORTAK blok güvenlidir (hizalı 8 baytlık okuma/yazma; bileşik işlemler atomik değildir, bellek-güvenlidir: karar A);
/// - `pinned`: liste/sözlük/sınıf/kanal/görev/closure ya da yeniden atanan `str` gibi paylaşılan yığın durumu → program TEK işçide çalışır (kalıcı çözüm dilimleri 9.0.x ile bu durumu daraltır).
pub const SharedGlobalsKind = enum { none, shared_block, pinned };

/// Paylaşılan tek blokta güvenle yaşayabilen `dict[K, V]` global'i mi? Değerler skaler olmalı (str/sınıf/liste değerleri ödünç okunur ve eş zamanlı değiştirilince bırakılmış belleğe
/// işaret edebilir); sözlük işaretçisi hiç yeniden atanmamalı (eski sözlüğün bırakılması yarışırdı). Anahtar `int`/`float`/`bool`/`str` olabilir. Sözlüğün KENDİ işlemleri çalışma zamanında
/// `Dict.lock` ile korunur (`nox_dict_make_shared`, `runtime/collections/dict.zig`); takma ad (alias) ya da işlev argümanı olarak dolaşması güvenlidir.
fn isSharedSafeDict(g: types.GlobalVar, module: ast.Module) bool {
    if (g.info.heap != .dict) return false;
    const di = g.info.dict_info orelse return false;
    if (di.value_is_str or di.value_is_class or di.value_heap != .none) return false;
    return !assignsName(module.body, g.name);
}

/// `name` adlı bir ALANA (`x.name = ...`, herhangi bir alıcıya) bir `__init__` gövdesi DIŞINDA atama var mı? (muhafazakâr: alıcı tipine bakılmaz.) `in_init`: şu an bir `__init__`in içindeyiz.
fn assignsAttrOutsideInit(stmts: []const ast.Stmt, name: []const u8, in_init: bool) bool {
    for (stmts) |st| {
        switch (st.kind) {
            .assign => |a| switch (a.target) {
                .attribute => |at| if (!in_init and std.mem.eql(u8, at.attr, name)) return true,
                else => {},
            },
            .if_stmt => |i| {
                if (assignsAttrOutsideInit(i.then_body, name, in_init)) return true;
                for (i.elif_clauses) |e| if (assignsAttrOutsideInit(e.body, name, in_init)) return true;
                if (i.else_body) |eb| if (assignsAttrOutsideInit(eb, name, in_init)) return true;
            },
            .while_stmt => |w| if (assignsAttrOutsideInit(w.body, name, in_init)) return true,
            .for_stmt => |f| if (assignsAttrOutsideInit(f.body, name, in_init)) return true,
            .try_stmt => |t| {
                if (assignsAttrOutsideInit(t.try_body, name, in_init)) return true;
                for (t.except_clauses) |c| if (assignsAttrOutsideInit(c.body, name, in_init)) return true;
                if (t.finally_body) |fb| if (assignsAttrOutsideInit(fb, name, in_init)) return true;
            },
            .with_stmt => |w| if (assignsAttrOutsideInit(w.body, name, in_init)) return true,
            .lowlevel_stmt => |l| if (assignsAttrOutsideInit(l.body, name, in_init)) return true,
            .func_def => |fd| if (assignsAttrOutsideInit(fd.body, name, in_init)) return true,
            .class_def => |cd| for (cd.methods) |m| {
                if (assignsAttrOutsideInit(m.body, name, std.mem.eql(u8, m.name, "__init__"))) return true;
            },
            else => {},
        }
    }
    return false;
}

/// Paylaşılan tek blokta güvenle yaşayabilen sınıf örneği global'i mi? Sınıf kalıtıma katılmaz (alt sınıf örneği ek yığın alanı taşıyamaz), `__del__` yoktur, tüm alanlar skaler ya da `str`dir; `str`
/// alanlar `__init__` dışında HİÇ atanmaz (işaretçi değişimi ARC'de yarışırdı); skaler alanlar değişebilir (hizalı 8 baytlık okuma/yazma bellek-güvenlidir; bileşik güncellemeler atomik değildir, karar A).
/// Örnek işaretçisi yeniden bağlanmaz. Örnek işçiler arasında tek ortak nesnedir; metod çağrıları ve takma adlar güvenlidir.
fn isSharedSafeClassInstance(self: *Codegen, g: types.GlobalVar, module: ast.Module) bool {
    if (g.info.heap != .class) return false;
    if (assignsName(module.body, g.name)) return false;
    const cn = g.info.class_name orelse return false;
    // GLOBAL örnek, `dict` alanlı (ve iç içe paylaşım-güvenli sınıf alanlı) olabilir: sözlük alanları başlangıçta paylaşılan olarak işaretlenir (`globals.zig` `genMarkSharedInstance`).
    return isShareSafeClassDepth(self, cn, module, true, 0);
}

/// Bir sınıf örneği işçiler arasında paylaşılabilir mi (bkz. `isSharedSafeClassInstance` koşulları; global'e bağlı olmayan kısım)?
fn isShareSafeClass(self: *Codegen, cn: []const u8, module: ast.Module) bool {
    return isShareSafeClassDepth(self, cn, module, false, 0);
}

/// `allow_containers`: GLOBAL örnek için `dict` alanları ve iç içe sınıf alanları da kabul edilir (alan işaretçileri `__init__` dışında yeniden atanmaz; sözlük alanları başlangıçta `Dict.shared` olarak işaretlenir). Kapsayıcı
/// ELEMANI olan sınıflar (`list[Sınıf]`, `dict[K, Sınıf]`) kapsayıcı alanı taşıyamaz: eleman örnekleri işaretlenmez. `str`/sınıf değerli sözlük alanları programı "sahipli sözlük okuması" kipine alır (`owned_dict_reads`).
fn isShareSafeClassDepth(self: *Codegen, cn: []const u8, module: ast.Module, allow_containers: bool, depth: u8) bool {
    if (depth > 4) return false;
    const info = self.classes.getPtr(cn) orelse return false;
    if (info.has_vtable or info.del_owner != null) return false;
    for (info.fields.items) |f| {
        switch (f.info.heap) {
            .none => {},
            .str => if (assignsAttrOutsideInit(module.body, f.name, false)) return false,
            .dict => {
                if (!allow_containers) return false;
                if (assignsAttrOutsideInit(module.body, f.name, false)) return false;
                const di = f.info.dict_info orelse return false;
                if (di.value_heap != .none) return false;
                if (di.value_is_class) {
                    const vc = di.value_class_name orelse return false;
                    if (!isShareSafeClassDepth(self, vc, module, false, depth + 1)) return false;
                }
                if (di.value_is_str or di.value_is_class) self.owned_dict_reads = true;
            },
            .class => {
                if (!allow_containers) return false;
                if (assignsAttrOutsideInit(module.body, f.name, false)) return false;
                const fc = f.info.class_name orelse return false;
                if (!isShareSafeClassDepth(self, fc, module, true, depth + 1)) return false;
            },
            else => return false,
        }
    }
    return true;
}

/// Üst düzey `name: T = <başlatıcı>` bildiriminin başlatıcısı TAZE (sahibi tek) bir değer mi? (`list_lit`/çağrı/liste üretimi; başka bir değişkenin takma adı DEĞİL.)
fn initIsFresh(module: ast.Module, name: []const u8) bool {
    for (module.body) |st| {
        if (st.kind != .var_decl) continue;
        const v = st.kind.var_decl;
        if (!std.mem.eql(u8, v.name, name)) continue;
        return switch (v.value) {
            .list_lit, .list_comp, .call => true,
            else => false,
        };
    }
    return false;
}

/// Paylaşılan `list[T]` global'i olabilir mi? Eleman skaler/`str`, yeniden atama yok, başlatıcı taze, tüm kullanımlar izinli biçimlerde (bkz. `shared_globals.zig`).
fn isRoutedList(self: *Codegen, g: types.GlobalVar, module: ast.Module, extra_functions: []const ast.FuncDef) bool {
    if (g.info.heap != .list) return false;
    const shape = shared_globals.listElemShape(g.info) orelse return false;
    if (shape.kind == 2 and !isShareSafeClass(self, g.info.elem_heap_info.?.class_name.?, module)) return false;
    if (assignsName(module.body, g.name) or !initIsFresh(module, g.name)) return false;
    return shared_globals.usesAreRouted(self.allocator, module.body, extra_functions, g.name, .list);
}

/// Paylaşılan `dict[K, str]` global'i olabilir mi? Değer `str`, yeniden bağlama yok, tüm kullanımlar izinli biçimlerde.
fn isRoutedStrDict(self: *Codegen, g: types.GlobalVar, module: ast.Module, extra_functions: []const ast.FuncDef) bool {
    if (g.info.heap != .dict) return false;
    const di = g.info.dict_info orelse return false;
    if (di.value_heap != .none) return false;
    if (di.value_is_str == di.value_is_class) return false; // tam olarak biri: `str` ya da sınıf
    if (di.value_is_class and !(di.value_class_name != null and isShareSafeClass(self, di.value_class_name.?, module))) return false;
    if (assignsName(module.body, g.name)) return false;
    return shared_globals.usesAreRouted(self.allocator, module.body, extra_functions, g.name, .dict_str);
}

/// Sınıfın kaynak tanımı dekoratör taşıyor mu (yansıma/türetme üreteçleri alanları ham okur: bariyer kapsamı dışı)?
fn classHasDecorators(module: ast.Module, cn: []const u8) bool {
    for (module.body) |st| {
        if (st.kind != .class_def) continue;
        const cd = st.kind.class_def;
        if (std.mem.eql(u8, cd.name, cn)) return cd.decorators.len > 0;
    }
    return false;
}

/// Sınıf bu adlı metodu tanımlıyor mu (kullanıcı kodu kilit altında çalışmasın diye eleman sınıflarında `__eq__`/`__repr__`/`__str__` yasak)?
fn classDefinesMethod(module: ast.Module, cn: []const u8, method: []const u8) bool {
    for (module.body) |st| {
        if (st.kind != .class_def) continue;
        const cd = st.kind.class_def;
        if (!std.mem.eql(u8, cd.name, cn)) continue;
        for (cd.methods) |m| if (std.mem.eql(u8, m.name, method)) return true;
    }
    return false;
}

/// Faz 9.0 F2: DİNAMİK paylaşıma uygun sınıf mı (bariyer üretilebilir)? Kalıtımsız, `__del__`siz, dekoratörsüz; alanlar skaler, `str`, skaler/`str` değerli `dict` ya da (özyinelemeli) dinamik-uygun sınıf.
/// Uygunsa sınıf ve alt sınıfları `out`a eklenir.
fn dynSafeClass(self: *Codegen, cn: []const u8, module: ast.Module, out: *std.StringHashMapUnmanaged(void), depth: u8) CodegenError!bool {
    if (depth > 16) return false;
    if (out.contains(cn)) return true;
    const info = self.classes.getPtr(cn) orelse return false;
    try out.put(self.allocator, cn, {});
    for (info.fields.items) |f| {
        // Faz 9.0 F5: kanal/görev tutamaçları iş parçacığı güvenlidir; yalnız `__init__` dışında yeniden atanmıyorsa (yuva değişmez) alan olarak taşınabilir.
        if (f.info.heap == .task_local) continue; // görev-yerel tutamaç: değer görev-yerel depoda kalır

        if (!try dynSafeType(self, f.info, module, out, depth)) return false;
    }
    // Faz 9.0 F5: kalıtım/mixin bileşeninin TÜM üyeleri birlikte bariyerlidir (taban/mixin tipli değişken alt sınıf örneğini gösterebilir; yayımlama çalışma-zamanı etiketiyle dağıtılır).
    if (info.has_vtable or info.base != null or info.mixins.len > 0) {
        var names: std.ArrayListUnmanaged([]const u8) = .empty;
        defer names.deinit(self.allocator);
        try names.append(self.allocator, cn);
        var qi: usize = 0;
        while (qi < names.items.len) : (qi += 1) {
            const cur = names.items[qi];
            var cit = self.classes.iterator();
            while (cit.next()) |e| {
                const other = e.key_ptr.*;
                var related = false;
                if (self.classes.get(cur)) |ci| {
                    if (ci.base) |b| if (std.mem.eql(u8, b, other)) {
                        related = true;
                    };
                    for (ci.mixins) |m| if (std.mem.eql(u8, m, other)) {
                        related = true;
                    };
                }
                if (e.value_ptr.base) |b| if (std.mem.eql(u8, b, cur)) {
                    related = true;
                };
                for (e.value_ptr.mixins) |m| if (std.mem.eql(u8, m, cur)) {
                    related = true;
                };
                if (!related) continue;
                var seen = false;
                for (names.items) |nm| if (std.mem.eql(u8, nm, other)) {
                    seen = true;
                };
                if (!seen) try names.append(self.allocator, other);
            }
        }
        for (names.items) |k| {
            if (!try dynSafeClass(self, k, module, out, depth)) return false;
        }
    }
    return true;
}

/// Faz 9.0 F4: bir TİPİN iş parçacığı sınırını (alan / spawn argümanı / kanal öğesi / görev sonucu) güvenle geçebilmesi için bariyerli-paylaşıma uygun olup olmadığı.
/// Uygunsa sınıflar `out`a eklenir; `list_locks`/`owned_dict_reads` kipleri gerektiği gibi açılır.
fn dynSafeType(self: *Codegen, info: types.TypeInfo, module: ast.Module, out: *std.StringHashMapUnmanaged(void), depth: u8) CodegenError!bool {
    switch (info.heap) {
        .none, .str, .boxed_scalar, .typed_ptr, .thread_handle, .thread_channel, .channel, .task, .task_local => return true,
        // Closure değişmezdir (yakalananlar oluşturulurken geçişli yayımlanır): alan/öğe olarak bariyerli, yakalamalar için tüm sınıflar bariyerli yapılır.
        .closure => {
            self.dyn_closures = true;
            return true;
        },
        .dict => {
            const di = info.dict_info orelse return false;
            if (di.value_is_str) self.owned_dict_reads = true;
            if (di.value_is_class) {
                // sınıf değerli sözlük: değerler yayımlanır, okumalar sahiplidir
                const vc = di.value_class_name orelse return false;
                self.owned_dict_reads = true;
                return try dynSafeClass(self, vc, module, out, depth + 1);
            }
            if (di.value_heap != .none) {
                const vt = di.value_ti orelse return false;
                if (depth > 4) return false;
                self.owned_dict_reads = true;
                if (vt.heap == .list or vt.heap == .dict) return try dynSafeType(self, vt.*, module, out, depth + 1);
                return false;
            }
            return true;
        },
        .class => {
            const fc = info.class_name orelse return false;
            return try dynSafeClass(self, fc, module, out, depth + 1);
        },
        // Skaler elemanlı liste (F3a): blok yayımlanınca `SHARED` olur (büyüme kopyalama yoluna düşer), alan yuvası bariyerlidir.
        .list => {
            const sh = shared_globals.listElemShape(info) orelse {
                // F3c: iç içe skaler liste (`list[list[int|float|bool]]`) ve skaler değerli sözlük elemanları (`list[dict[K, skaler|str]]`).
                const ehi = info.elem_heap_info orelse return false;
                if (ehi.heap == .closure) {
                    self.dyn_closures = true;
                } else if (ehi.heap == .list) {
                    // İç liste: kendi tipi (skaler/`str`/sınıf/iç içe) özyinelemeli doğrulanır.
                    var inner: types.TypeInfo = .{ .qtype = .l, .heap = .list, .elem_qtype = ehi.elem_qtype, .elem_heap_info = ehi.nested, .elem_is_str = ehi.elem_is_str };
                    if (ehi.elem_qtype == .none) inner.elem_qtype = .l;
                    if (depth > 4) return false;
                    if (!try dynSafeType(self, inner, module, out, depth + 1)) return false;
                } else if (ehi.heap == .dict) {
                    var inner: types.TypeInfo = .{ .qtype = .l, .heap = .dict, .dict_info = ehi.dict_info };
                    if (depth > 4) return false;
                    if (!try dynSafeType(self, inner, module, out, depth + 1)) return false;
                    _ = &inner;
                } else return false;
                self.list_locks = true;
                return true;
            };
            if (sh.kind == 1) {
                self.list_locks = true;
            } else if (sh.kind == 2) {
                const ec = info.elem_heap_info.?.class_name.?;

                if (!try dynSafeClass(self, ec, module, out, depth + 1)) return false;
                self.list_locks = true;
            }
            return true;
        },
    }
}

/// Faz 9.0 F5: closure yakalamalarının sınıfları önceden bilinemez — closure paylaşılıyorsa programın TÜM sınıfları bariyerli olur (liste kilitleri ve sahipli sözlük okumaları da açılır).
pub fn makeAllClassesDyn(self: *Codegen, module: ast.Module) CodegenError!bool {
    var set: std.StringHashMapUnmanaged(void) = .empty;
    defer set.deinit(self.allocator);
    var it = self.classes.keyIterator();
    while (it.next()) |k| {
        if (!try dynSafeClass(self, k.*, module, &set, 0)) return false;
    }
    var sit = set.keyIterator();
    while (sit.next()) |k| try self.dyn_classes.put(self.allocator, k.*, {});
    self.list_locks = true;
    self.owned_dict_reads = true;
    return true;
}

/// Faz 9.0 F4: iş parçacığı sınırını geçen tipler (async işlev parametre/dönüşleri, global ve sınıf alanlarındaki kanal/görev öğe tipleri) bariyerli paylaşıma uygun mu?
/// Uygunsa ilgili sınıflar `dyn_classes`a eklenir (yayımlama noktaları `dyn_crossing` ile etkinleşir); değilse `false` (çağıran tek işçiye sabitler).
pub fn crossingSafe(self: *Codegen, module: ast.Module, extra_functions: []const ast.FuncDef) CodegenError!bool {
    var set: std.StringHashMapUnmanaged(void) = .empty;
    defer set.deinit(self.allocator);
    var any = false;
    for (module.body) |st| {
        if (st.kind != .func_def) continue;
        const fd = st.kind.func_def;
        if (!fd.is_async) continue;
        if (!try crossFunc(self, fd, module, &set, &any)) return false;
    }
    for (extra_functions) |fd| {
        if (!fd.is_async) continue;
        if (!try crossFunc(self, fd, module, &set, &any)) return false;
    }
    var git = self.module_globals.valueIterator();
    while (git.next()) |g| {
        // Global sınıf/liste/sözlük değerleri `sharedGlobalsKind`da sınıflanır; burada yalnız kanal/görev tutamaçlarının öğe tipleri sınırı geçer.
        if (g.info.heap != .channel and g.info.heap != .task and g.info.heap != .thread_channel) continue;
        if (!try crossRoot(self, g.info, module, &set, &any, 0)) return false;
    }
    var cit = self.classes.valueIterator();
    while (cit.next()) |ci| {
        for (ci.fields.items) |f| {
            if (f.info.heap != .channel and f.info.heap != .task) continue;
            if (!try crossRoot(self, f.info, module, &set, &any, 0)) return false;
        }
    }
    var sit = set.keyIterator();
    while (sit.next()) |k| try self.dyn_classes.put(self.allocator, k.*, {});
    self.dyn_crossing = self.dyn_crossing or any;
    return true;
}

fn crossFunc(self: *Codegen, fd: ast.FuncDef, module: ast.Module, set: *std.StringHashMapUnmanaged(void), any: *bool) CodegenError!bool {
    for (fd.params) |p| {
        const pt = self.resolveType(p.type_expr) catch continue;
        if (!try crossRoot(self, pt, module, set, any, 0)) return false;
    }
    const rt = self.resolveType(fd.return_type) catch return true;
    return try crossRoot(self, rt, module, set, any, 0);
}

fn crossRoot(self: *Codegen, ti: types.TypeInfo, module: ast.Module, set: *std.StringHashMapUnmanaged(void), any: *bool, depth: u8) CodegenError!bool {
    if (depth > 4) return false;
    switch (ti.heap) {
        .task_local => return true, // değer görev-yerel depoda kalır, iş parçacığı sınırını geçmez
        .channel, .task, .thread_channel => {
            const et = abi.typeInfoOfValue(abi.valueFromElemDescriptor("0", ti.elem_qtype, ti.elem_heap_info, ti.elem_is_str, ti.elem_fixed_int));
            if (et.heap == .none or et.heap == .str) return true;
            return try crossRoot(self, et, module, set, any, depth + 1);
        },
        .class, .list, .dict => {
            any.* = true;
            const ok = try dynSafeType(self, ti, module, set, 0);
            return ok;
        },
        else => return true,
    }
}

/// Faz 9.0 F5: yuva bariyerli global (sahipli okuma + yayımlayıp kilitli yazma): tip bariyerli paylaşıma uygunsa kaydeder.
fn dynSlotGlobal(self: *Codegen, g: *const types.GlobalVar, module: ast.Module) CodegenError!bool {
    const handle = g.info.heap == .channel or g.info.heap == .task or g.info.heap == .thread_channel or g.info.heap == .thread_handle or g.info.heap == .task_local;
    if (g.info.heap != .list and g.info.heap != .dict and g.info.heap != .class and g.info.heap != .closure and g.info.heap != .boxed_scalar and !handle) return false;
    var set: std.StringHashMapUnmanaged(void) = .empty;
    defer set.deinit(self.allocator);
    if (handle) {
        // Tutamaç globali: öğe tipi sınırı geçer (`crossRoot`); yuva kilitli okunur/yazılır.
        var any = false;
        if (!try crossRoot(self, g.info, module, &set, &any, 0)) return false;
        if (any) self.dyn_crossing = true;
    } else if (!try dynSafeType(self, g.info, module, &set, 0)) return false;
    var sit = set.keyIterator();
    while (sit.next()) |k| try self.dyn_classes.put(self.allocator, k.*, {});
    try self.dyn_slot_globals.put(self.allocator, g.name, {});
    try self.dyn_publish_globals.put(self.allocator, g.name, {});
    return true;
}

/// Faz 9.0: sınıflandırır VE paylaşılan-güvenli sözlük globallerini `shared_dict_globals`a yazar (`genGlobalInitStmt` bunları başlangıçta paylaşılan olarak işaretler).
/// Kanal/görev globalleri (zaten iş parçacığı güvenli tutamaçlar; hiç yeniden atanmamışsa) ve skaler/`str`-alanlı sınıf örnekleri de paylaşılan tek blokta yaşar.
pub fn sharedGlobalsKind(self: *Codegen, module: ast.Module, extra_functions: []const ast.FuncDef) CodegenError!SharedGlobalsKind {
    var kind: SharedGlobalsKind = .none;
    var it = self.module_globals.valueIterator();
    while (it.next()) |g| {
        switch (g.info.heap) {
            .none => {
                if (assignsName(module.body, g.name)) kind = .shared_block;
            },
            .str => if (assignsName(module.body, g.name)) {
                // Yeniden atanan `str`: yuvada tek elemanlı hücre; her okuma/atama kilit altındadır (str değişmez olduğundan başka kısıt yok).
                try self.routed_strs.put(self.allocator, g.name, {});
                kind = .shared_block;
            },
            .dict => {
                if (isSharedSafeDict(g.*, module)) {
                    kind = .shared_block;
                } else if (isRoutedStrDict(self, g.*, module, extra_functions)) {
                    try self.routed_dict_str.put(self.allocator, g.name, {});
                    self.owned_dict_reads = true;
                    kind = .shared_block;
                } else if (try dynSlotGlobal(self, g, module)) {
                    kind = .shared_block;
                } else return .pinned;
            },
            .list => {
                if (!isRoutedList(self, g.*, module, extra_functions)) {
                    if (!try dynSlotGlobal(self, g, module)) return .pinned;
                    kind = .shared_block;
                    continue;
                }
                try self.routed_lists.put(self.allocator, g.name, {});
                kind = .shared_block;
            },
            // Kanal/görev/görev-yerel tutamaçları iş parçacığı güvenlidir (görev-yerel değer her fiber'ın KENDİ deposundadır); yeniden atanmıyorsa tek ortak blokta yaşayabilir.
            .channel, .task, .task_local, .thread_channel, .thread_handle => {
                if (assignsName(module.body, g.name)) {
                    if (!try dynSlotGlobal(self, g, module)) return .pinned;
                }
                kind = .shared_block;
            },
            .class => {
                if (isSharedSafeClassInstance(self, g.*, module)) {
                    try self.shared_class_globals.put(self.allocator, g.name, {});
                    kind = .shared_block;
                } else if (g.info.class_name != null and !assignsName(module.body, g.name)) {
                    // Faz 9.0 F2: kilitsiz ölçütleri sağlamayan ama dinamik-uygun sınıf örneği: bariyerli paylaşım (yayımlama + sahipli okuma / kilitli yazma).
                    var set: std.StringHashMapUnmanaged(void) = .empty;
                    defer set.deinit(self.allocator);
                    if (!try dynSafeClass(self, g.info.class_name.?, module, &set, 0)) return .pinned;
                    var sit = set.keyIterator();
                    while (sit.next()) |k| try self.dyn_classes.put(self.allocator, k.*, {});
                    try self.dyn_publish_globals.put(self.allocator, g.name, {});
                    kind = .shared_block;
                } else if (g.info.class_name != null and try dynSlotGlobal(self, g, module)) {
                    kind = .shared_block;
                } else return .pinned;
            },
            // Closure ve kutulanmış (Optional) skaler değişmez ARC nesneleridir: yeniden atanmıyorsa yuva sabittir, atanıyorsa yuva bariyeri (sahipli okuma, kilitli yazma).
            .closure => {
                self.dyn_closures = true;
                if (assignsName(module.body, g.name)) {
                    if (!try dynSlotGlobal(self, g, module)) return .pinned;
                }
                kind = .shared_block;
            },
            .boxed_scalar => {
                if (assignsName(module.body, g.name)) {
                    if (!try dynSlotGlobal(self, g, module)) return .pinned;
                }
                kind = .shared_block;
            },
            // Ham tipli işaretçi değeri (`ptr[T]`): skaler gibi paylaşılan blokta yaşar (içeriğin eşzamanlama sorumluluğu kullanıcıdadır — `extern`/`lowlevel` güven sınırı).
            .typed_ptr => {
                kind = .shared_block;
            },
        }
    }
    if (self.dyn_slot_globals.count() > 0) {
        // Ortak yuva kilidi: globals bloğunun sonunda ayrılmış 16 bayt.
        self.gslot_lock_offset = self.module_globals_size;
        self.module_globals_size += 16;
    }
    if (kind == .shared_block) {
        var it2 = self.module_globals.valueIterator();
        while (it2.next()) |g| {
            if (g.info.heap == .dict) try self.shared_dict_globals.put(self.allocator, g.name, {});
        }
    }
    return kind;
}

pub fn collectModuleGlobals(self: *Codegen, module: ast.Module, extra_functions: []const ast.FuncDef) CodegenError!void {
    var used_in_functions: std.StringHashMapUnmanaged(void) = .empty;
    defer used_in_functions.deinit(self.allocator);
    for (module.body) |stmt| {
        switch (stmt.kind) {
            .func_def => |fd| try collectFreeNamesForTopLevelFunc(self.allocator, fd.params, fd.body, &used_in_functions),
            .class_def => |cd| for (cd.methods) |m| try collectFreeNamesForTopLevelFunc(self.allocator, m.params, m.body, &used_in_functions),
            else => {},
        }
    }

    // v1.155.0: yükseltilmiş lambda'lar (ve generic örneklemeler) `extra_functions`ta yaşar — onların modül değişkenlerine başvurusu da terfi sayılır.
    for (extra_functions) |fd| try collectFreeNamesForTopLevelFunc(self.allocator, fd.params, fd.body, &used_in_functions);

    // Bulundu (Nyx `application = nyx.app.boot(cfg, setup)`, fonksiyon
    // yalnızca `application`ı okuyor): terfi, YALNIZCA fonksiyon
    // gövdesinden okunan ada uygulanıyordu. `application`ın İLK DEĞERİ
    // `$nox_init_globals` içinde değerlendirilirken `cfg` ne yerel ne
    // globaldi — isim bir fonksiyon değerine düşüyor (çakışan bir ad
    // VARSA sessizce YANLIŞ bir işaretçi, YOKSA `error.Unsupported`) ve
    // `boot` boş `cfg` ile çöküyordu (QBE: `nox_init_globals` →
    // `nyx_app_boot`; LLVM: işleyici globali okurken). İsim farkı
    // (`cfg` derlenir, `cfgx` "desteklenmeyen yapı") bu düşüşün
    // sonucudur: ad bir fonksiyona çözülürse derleme "başarılı" olur ve
    // çalışma zamanı çöker. Düzeltme: terfi GEÇİŞLİDİR. Bir terfi etmiş
    // değişkenin ilk değeri, ona yapılan ve SON terfi `var_decl`dan
    // ÖNCEKİ üst düzey atama / metod çağrısı, okuduğu modül
    // değişkenlerini de terfi ettirir. Böylece `cfgx` ile `cfg` aynı
    // yolu izler.
    var var_index: std.StringHashMapUnmanaged(usize) = .empty;
    defer var_index.deinit(self.allocator);
    var decl_i: usize = 0;
    for (module.body) |stmt| {
        if (stmt.kind != .var_decl) continue;
        try var_index.put(self.allocator, stmt.kind.var_decl.name, decl_i);
        decl_i += 1;
    }

    var router_vars: std.StringHashMapUnmanaged(void) = .empty;
    defer router_vars.deinit(self.allocator);
    for (module.body) |stmt| {
        if (stmt.kind != .var_decl) continue;
        const v = stmt.kind.var_decl;
        const info = self.resolveType(v.type_expr) catch continue;
        if (info.class_name) |cn| {
            if (std.mem.eql(u8, cn, ROUTER_CLASS)) try router_vars.put(self.allocator, v.name, {});
        }
    }

    // Yalnızca SON terfi bildirimine KADAR olan dilim taranır. Ondan
    // SONRAKİ `g = h` ataması `h`'yi terfi ETMEZ: o atama `$main`de kalır
    // ve `h` sıradan bir yerel olabilir. Aksi halde geç bir atama, araya
    // girmiş `print` gibi deyimlerin ÖNÜNE alınırdı.
    var changed = true;
    while (changed) {
        changed = false;
        var last_now: ?usize = null;
        for (module.body, 0..) |stmt, i| {
            if (stmt.kind == .var_decl and used_in_functions.contains(stmt.kind.var_decl.name)) last_now = i;
        }
        const last = extendOverRouterRegistrations(module, last_now orelse break, &router_vars, &used_in_functions);
        for (module.body, 0..) |stmt, i| {
            if (i > last) break;
            switch (stmt.kind) {
                .var_decl => |v| {
                    if (!used_in_functions.contains(v.name)) continue;
                    var refs: std.StringHashMapUnmanaged(void) = .empty;
                    defer refs.deinit(self.allocator);
                    var bound: std.StringHashMapUnmanaged(void) = .empty;
                    defer bound.deinit(self.allocator);
                    try collectFreeNamesExpr(self.allocator, v.value, &bound, &refs);
                    if (try promoteReferencedVars(self.allocator, &refs, &var_index, &used_in_functions)) changed = true;
                },
                .assign => |asg| {
                    const root = exprRootIdent(asg.target) orelse continue;
                    if (!var_index.contains(root) or !used_in_functions.contains(root)) continue;
                    var refs: std.StringHashMapUnmanaged(void) = .empty;
                    defer refs.deinit(self.allocator);
                    var bound: std.StringHashMapUnmanaged(void) = .empty;
                    defer bound.deinit(self.allocator);
                    try collectFreeNamesExpr(self.allocator, asg.target, &bound, &refs);
                    try collectFreeNamesExpr(self.allocator, asg.value, &bound, &refs);
                    if (try promoteReferencedVars(self.allocator, &refs, &var_index, &used_in_functions)) changed = true;
                },
                .expr_stmt => |e| {
                    if (!exprIsPromotedMethodCall(e, &used_in_functions)) continue;
                    var refs: std.StringHashMapUnmanaged(void) = .empty;
                    defer refs.deinit(self.allocator);
                    var bound: std.StringHashMapUnmanaged(void) = .empty;
                    defer bound.deinit(self.allocator);
                    try collectFreeNamesExpr(self.allocator, e, &bound, &refs);
                    if (try promoteReferencedVars(self.allocator, &refs, &var_index, &used_in_functions)) changed = true;
                },
                else => {},
            }
        }
    }

    var last_promoted: ?usize = null;
    for (module.body, 0..) |stmt, i| {
        if (stmt.kind == .var_decl and used_in_functions.contains(stmt.kind.var_decl.name)) last_promoted = i;
    }
    if (last_promoted) |lp| last_promoted = extendOverRouterRegistrations(module, lp, &router_vars, &used_in_functions);
    self.module_global_init_last = last_promoted orelse 0;

    // Son terfi bildirimine KADAR (dahil) olan ilklendirme diliminde, bir
    // terfi etmiş değişken kendisinden SONRA bildirilen bir değişkeni
    // okuyorsa bu tanımsızdır (eski yol çöküyordu). Atamalar bu
    // bildirimden SONRAYSA `$main`de kalır; kaynak sırası bozulmaz.
    if (last_promoted) |last| {
        var ready: std.StringHashMapUnmanaged(void) = .empty;
        defer ready.deinit(self.allocator);
        for (module.body, 0..) |stmt, i| {
            if (i > last) break;
            switch (stmt.kind) {
                .var_decl => |v| {
                    if (!used_in_functions.contains(v.name)) continue;
                    try ensureGlobalsReady(self.diag_sink, self.allocator, v.value, v.name, &ready, &var_index, &used_in_functions);
                    try ready.put(self.allocator, v.name, {});
                },
                .assign => |asg| {
                    const root = exprRootIdent(asg.target) orelse continue;
                    if (!used_in_functions.contains(root)) continue;
                    try ensureGlobalsReady(self.diag_sink, self.allocator, asg.target, root, &ready, &var_index, &used_in_functions);
                    try ensureGlobalsReady(self.diag_sink, self.allocator, asg.value, root, &ready, &var_index, &used_in_functions);
                },
                .expr_stmt => |e| {
                    if (!exprIsPromotedMethodCall(e, &used_in_functions)) continue;
                    const callee = e.call.callee.*;
                    const root = switch (callee) {
                        .attribute => |attr| exprRootIdent(attr.obj.*) orelse continue,
                        else => continue,
                    };
                    try ensureGlobalsReady(self.diag_sink, self.allocator, e, root, &ready, &var_index, &used_in_functions);
                },
                else => {},
            }
        }
    }

    var idx: usize = 0;
    for (module.body) |stmt| {
        if (stmt.kind != .var_decl) continue;
        const v = stmt.kind.var_decl;
        if (!used_in_functions.contains(v.name)) continue;
        const info = try self.resolveType(v.type_expr);
        try self.module_globals.put(self.allocator, v.name, .{
            .name = v.name,
            .info = info,
            .offset = idx * FIELD_SLOT_SIZE,
        });
        idx += 1;
    }
    self.module_globals_size = idx * FIELD_SLOT_SIZE;
}

/// Bu üst düzey deyim `$nox_init_globals` içinde (bildirim sırasıyla,
/// son terfi `var_decl`a kadar) çalışır mı? Ayrıntı: `collectModuleGlobals`.
pub fn stmtRunsInGlobalInit(self: *const Codegen, stmt: ast.Stmt, index: usize) bool {
    if (index > self.module_global_init_last) return false;
    switch (stmt.kind) {
        .var_decl => |v| return self.module_globals.contains(v.name),
        .assign => |a| {
            const root = exprRootIdent(a.target) orelse return false;
            return self.module_globals.contains(root);
        },
        .expr_stmt => |e| return exprIsPromotedMethodCallOnGlobals(e, self),
        else => return false,
    }
}

fn exprIsPromotedMethodCallOnGlobals(expr: ast.Expr, self: *const Codegen) bool {
    if (expr != .call) return false;
    const callee = expr.call.callee.*;
    switch (callee) {
        .attribute => |attr| {
            const root = exprRootIdent(attr.obj.*) orelse return false;
            return self.module_globals.contains(root);
        },
        else => return false,
    }
}

/// Bir üst-düzey `func_def`/metod gövdesindeki (İÇ İÇE `def`ler DAHİL,
/// hepsi TEK bir düz ağaç olarak) HANGİ isimlerin GERÇEKTEN "serbest"
/// (yani KENDİ parametresi/yerel bildirimi OLMAYAN, dolayısıyla bir
/// modül-global'e DÜŞEBİLECEK) olduğunu hesaplar. **Bulundu:** ilk
/// uygulama SADECE kullanılan isimleri (`collectIdentifierNamesStmts`)
/// topluyordu, KENDİ parametresi/yerelini HİÇ ÇIKARMADAN — bu YÜZDEN
/// otomatik-enjekte edilen builtin sarmalayıcıları (ör. `sum(xs: list[int])`,
/// `compiler/codegen_qbe/registration.zig`nin builtin-genişletme fazında
/// eklenen fonksiyonlar) KENDİ `xs` PARAMETRESİNİ, kullanıcının TAMAMEN
/// İLGİSİZ üst-düzey `xs` değişkeniyle SADECE İSİM ÇAKIŞMASI yüzünden
/// bir "global kullanımı" SANIYORDU — 22 AYRI golden test'i KIRDI (hiçbir
/// fonksiyonu OLMAYAN programlar DAHİL, çünkü her programa OTOMATİK
/// enjekte edilen builtin fonksiyonlar zaten module.body'DE mevcuttur).
/// **Düzeltme:** `bound` kümesi (parametreler + `var_decl`/for-döngüsü/
/// except-as/with-as bağlamaları, İÇ İÇE `def`ler DAHİL tek bir düz
/// kümede biriktirilir) `used` kümesinden ÇIKARILIR — yalnızca GERÇEKTEN
/// dışarıdan (modül-seviyesinden) gelmesi gereken isimler `out`a girer.
fn collectFreeNamesForTopLevelFunc(a: std.mem.Allocator, params: []const ast.Param, body: []const ast.Stmt, out: *std.StringHashMapUnmanaged(void)) CodegenError!void {
    var bound: std.StringHashMapUnmanaged(void) = .empty;
    defer bound.deinit(a);
    for (params) |p| try bound.put(a, p.name, {});
    try collectBoundNamesStmts(a, body, &bound);

    var used: std.StringHashMapUnmanaged(void) = .empty;
    defer used.deinit(a);
    try collectIdentifierNamesStmts(a, body, &used);

    var it = used.keyIterator();
    while (it.next()) |k| {
        if (!bound.contains(k.*)) try out.put(a, k.*, {});
    }
}

/// `collectIdentifierNamesStmts`nin "İKİZİ" — KULLANILAN isimler YERİNE
/// BAĞLANAN (bir parametre, `var_decl`, for-döngüsü değişkeni, except-as/
/// with-as bağlaması ya da İÇ İÇE bir `def`in KENDİ adı/parametreleri
/// OLARAK tanımlanan) isimleri toplar — İÇ İÇE `def`/sınıf gövdelerine
/// de İNER (kapsayan fonksiyonun TÜM ağacı TEK düz bir "bağlı isimler"
/// kümesi sayılır, closure'ların dış yerelleri YAKALAMASIYLA TUTARLI).
fn collectBoundNamesStmts(a: std.mem.Allocator, stmts: []const ast.Stmt, out: *std.StringHashMapUnmanaged(void)) CodegenError!void {
    for (stmts) |stmt| {
        switch (stmt.kind) {
            .var_decl => |v| try out.put(a, v.name, {}),
            .for_stmt => |f| {
                try out.put(a, f.var_name, {});
                try collectBoundNamesStmts(a, f.body, out);
            },
            .if_stmt => |f| {
                try collectBoundNamesStmts(a, f.then_body, out);
                for (f.elif_clauses) |ec| try collectBoundNamesStmts(a, ec.body, out);
                if (f.else_body) |eb| try collectBoundNamesStmts(a, eb, out);
            },
            .while_stmt => |w| try collectBoundNamesStmts(a, w.body, out),
            .func_def => |fd| {
                try out.put(a, fd.name, {});
                for (fd.params) |p| try out.put(a, p.name, {});
                try collectBoundNamesStmts(a, fd.body, out);
            },
            .class_def => |cd| for (cd.methods) |m| {
                for (m.params) |p| try out.put(a, p.name, {});
                try collectBoundNamesStmts(a, m.body, out);
            },
            .try_stmt => |t| {
                try collectBoundNamesStmts(a, t.try_body, out);
                for (t.except_clauses) |ec| {
                    if (ec.bind_name) |n| try out.put(a, n, {});
                    try collectBoundNamesStmts(a, ec.body, out);
                }
                if (t.finally_body) |fb| try collectBoundNamesStmts(a, fb, out);
            },
            .lowlevel_stmt => |ll| try collectBoundNamesStmts(a, ll.body, out),
            .with_stmt => |w| {
                if (w.binding) |n| try out.put(a, n, {});
                try collectBoundNamesStmts(a, w.body, out);
            },
            else => {},
        }
    }
}

/// `async_thread.zig`nin `stmtUsesAsync`/`exprUsesAsync`ıyla AYNI
/// KAPSAMLI (TÜM `StmtKind`/`Expr` varyantlarını gezen, iç içe `func_def`/
/// `class_def` gövdelerine de İNEN) gezinme İSKELETİ — yalnızca "async
/// kullanımı VAR MI" bool'u YERİNE, karşılaşılan HER çıplak `.identifier`
/// ismini (HEM okuma HEM `.assign` hedefi konumunda — `ast.Assign.target`
/// KENDİSİ bir `Expr` olduğundan, `.identifier` varyantı İKİSİNİ de
/// KAPSAR) `out`a ekler.
pub fn collectIdentifierNamesStmts(a: std.mem.Allocator, stmts: []const ast.Stmt, out: *std.StringHashMapUnmanaged(void)) CodegenError!void {
    for (stmts) |stmt| {
        switch (stmt.kind) {
            .expr_stmt => |e| try collectIdentifierNamesExpr(a, e, out),
            .var_decl => |v| try collectIdentifierNamesExpr(a, v.value, out),
            .assign => |asg| {
                try collectIdentifierNamesExpr(a, asg.target, out);
                try collectIdentifierNamesExpr(a, asg.value, out);
            },
            .if_stmt => |f| {
                try collectIdentifierNamesExpr(a, f.cond, out);
                try collectIdentifierNamesStmts(a, f.then_body, out);
                for (f.elif_clauses) |ec| {
                    try collectIdentifierNamesExpr(a, ec.cond, out);
                    try collectIdentifierNamesStmts(a, ec.body, out);
                }
                if (f.else_body) |eb| try collectIdentifierNamesStmts(a, eb, out);
            },
            .while_stmt => |w| {
                try collectIdentifierNamesExpr(a, w.cond, out);
                try collectIdentifierNamesStmts(a, w.body, out);
            },
            .for_stmt => |f| {
                try collectIdentifierNamesExpr(a, f.iterable, out);
                try collectIdentifierNamesStmts(a, f.body, out);
            },
            .func_def => |fd| try collectIdentifierNamesStmts(a, fd.body, out),
            .class_def => |cd| for (cd.methods) |m| try collectIdentifierNamesStmts(a, m.body, out),
            .protocol_def, .extern_def, .pass_stmt, .break_stmt, .continue_stmt, .import_stmt, .from_import_stmt, .type_alias => {},
            .return_stmt => |r| if (r) |e| try collectIdentifierNamesExpr(a, e, out),
            .raise_stmt => |e| try collectIdentifierNamesExpr(a, e, out),
            .del_stmt => |e| try collectIdentifierNamesExpr(a, e, out),
            .try_stmt => |t| {
                try collectIdentifierNamesStmts(a, t.try_body, out);
                for (t.except_clauses) |ec| try collectIdentifierNamesStmts(a, ec.body, out);
                if (t.finally_body) |fb| try collectIdentifierNamesStmts(a, fb, out);
            },
            .lowlevel_stmt => |ll| try collectIdentifierNamesStmts(a, ll.body, out),
            .with_stmt => |w| {
                try collectIdentifierNamesExpr(a, w.ctx_expr, out);
                try collectIdentifierNamesStmts(a, w.body, out);
            },
            .defer_stmt => |d| try collectIdentifierNamesExpr(a, ast.Expr{ .call = d.call }, out),
        }
    }
}

pub fn collectIdentifierNamesExpr(a: std.mem.Allocator, expr: ast.Expr, out: *std.StringHashMapUnmanaged(void)) CodegenError!void {
    switch (expr) {
        .int_lit, .float_lit, .bool_lit, .string_lit, .bytes_lit, .none_lit => {},
        .identifier => |name| try out.put(a, name, {}),
        .unary => |u| try collectIdentifierNamesExpr(a, u.operand.*, out),
        .kwarg => |k| try collectIdentifierNamesExpr(a, k.value.*, out),
        .ternary => |t| {
            try collectIdentifierNamesExpr(a, t.cond.*, out);
            try collectIdentifierNamesExpr(a, t.then_expr.*, out);
            try collectIdentifierNamesExpr(a, t.else_expr.*, out);
        },
        .binary => |b| {
            try collectIdentifierNamesExpr(a, b.left.*, out);
            try collectIdentifierNamesExpr(a, b.right.*, out);
        },
        .call => |c| {
            try collectIdentifierNamesExpr(a, c.callee.*, out);
            for (c.args) |arg| try collectIdentifierNamesExpr(a, arg, out);
        },
        .attribute => |attr| try collectIdentifierNamesExpr(a, attr.obj.*, out),
        .list_comp => |lc| {
            try collectIdentifierNamesExpr(a, lc.elem.*, out);
            for (lc.clauses) |cl| switch (cl) {
                .for_clause => |fc| try collectIdentifierNamesExpr(a, fc.iterable, out),
                .if_clause => |ce| try collectIdentifierNamesExpr(a, ce, out),
            };
        },
        .dict_comp => |dc| {
            try collectIdentifierNamesExpr(a, dc.key.*, out);
            try collectIdentifierNamesExpr(a, dc.value.*, out);
            for (dc.clauses) |cl| switch (cl) {
                .for_clause => |fc| try collectIdentifierNamesExpr(a, fc.iterable, out),
                .if_clause => |ce| try collectIdentifierNamesExpr(a, ce, out),
            };
        },
        .lambda => |lam| {
            try collectIdentifierNamesExpr(a, lam.body.*, out);
        },
        .slice => |sl| {
            try collectIdentifierNamesExpr(a, sl.obj.*, out);
            if (sl.lo) |x| try collectIdentifierNamesExpr(a, x.*, out);
            if (sl.hi) |x| try collectIdentifierNamesExpr(a, x.*, out);
            if (sl.step) |x| try collectIdentifierNamesExpr(a, x.*, out);
        },
        .index => |idx| {
            try collectIdentifierNamesExpr(a, idx.obj.*, out);
            try collectIdentifierNamesExpr(a, idx.index.*, out);
        },
        .list_lit => |elems| for (elems) |el| try collectIdentifierNamesExpr(a, el, out),
        .tuple_lit => |elems| for (elems) |el| try collectIdentifierNamesExpr(a, el, out),
        .dict_lit => |pairs| for (pairs) |p| {
            try collectIdentifierNamesExpr(a, p.key, out);
            try collectIdentifierNamesExpr(a, p.value, out);
        },
        .await_expr => |operand| try collectIdentifierNamesExpr(a, operand.*, out),
        .spawn_expr => |operand| try collectIdentifierNamesExpr(a, operand.*, out),
        .generic_construct => |g| for (g.args) |arg| try collectIdentifierNamesExpr(a, arg, out),
    }
}

/// Bir sınıf alanının tipini yalnızca gerçekçi/yaygın örüntülerden çıkarır:
/// doğrudan bir `__init__` parametresi, `self` (bkz. aşağı), ya da bir
/// literal. Daha karmaşık ifadeler (checker'ın tam tip çıkarımını burada
/// yeniden uygulamamak için) bilinçli olarak desteklenmiyor.
/// v1.142.15: `__init__` gövdesi YALNIZCA `self.alan = parametre` (her parametre en fazla bir kez,
/// alan tipi parametre tipiyle aynı) ve `self.alan = <int/float/bool/None literal>` atamalarından
/// (ve `pass`ten) oluşuyorsa `info.simple_init`i doldurur. Varsayılan düzen şart (paketli/C
/// düzenlerde alan genişlikleri farklı depolanır).
fn computeSimpleInit(self: *Codegen, info: *types.ClassInfo, init: ast.FuncDef, iparams: []const TypeInfo) CodegenError!void {
    if (info.layout_mode != .default) return;
    var stores: std.ArrayListUnmanaged(types.SimpleInitStore) = .empty;
    const used = try self.allocator.alloc(bool, iparams.len);
    @memset(used, false);
    for (init.body) |stmt| {
        switch (stmt.kind) {
            .pass_stmt, .break_stmt, .continue_stmt => {},
            .assign => |a| {
                if (a.target != .attribute) return;
                const t = a.target.attribute;
                if (t.obj.* != .identifier or !std.mem.eql(u8, t.obj.identifier, "self")) return;
                var field: ?types.ClassField = null;
                for (info.fields.items) |f| {
                    if (std.mem.eql(u8, f.name, t.attr)) field = f;
                }
                const f = field orelse return;
                switch (a.value) {
                    .identifier => |pname| {
                        var pi: ?usize = null;
                        for (init.params[1..], 0..) |p, i| {
                            if (std.mem.eql(u8, p.name, pname)) pi = i;
                        }
                        const idx = pi orelse return;
                        if (used[idx]) return;
                        const pt = iparams[idx];
                        if (pt.qtype != f.info.qtype or pt.heap != f.info.heap or pt.fixed_int != f.info.fixed_int) return;
                        const same_class = (pt.class_name == null and f.info.class_name == null) or
                            (pt.class_name != null and f.info.class_name != null and std.mem.eql(u8, pt.class_name.?, f.info.class_name.?));
                        if (!same_class) return;
                        // Basit tutmak için yalnızca skaler ve düz heap tipler (liste/dict eleman/değer
                        // bilgisi taşıyan alanlar normal çağrı yoluna kalır).
                        if (pt.elem_heap_info != null or pt.dict_info != null or pt.func_sig != null) return;
                        used[idx] = true;
                        try stores.append(self.allocator, .{ .field = t.attr, .param_index = idx });
                    },
                    .int_lit, .bool_lit, .none_lit => {
                        if (f.info.heap != .none and a.value != .none_lit) return;
                        if (f.info.qtype == .d or f.info.fixed_int != null) return;
                        try stores.append(self.allocator, .{ .field = t.attr, .literal = a.value });
                    },
                    else => return,
                }
            },
            else => return,
        }
    }
    info.simple_init = try stores.toOwnedSlice(self.allocator);
    info.simple_init_ok = true;
}

pub fn inferFieldType(self: *Codegen, class_name: []const u8, init_params: []const ast.Param, expr: ast.Expr) CodegenError!TypeInfo {
    switch (expr) {
        .identifier => |name| {
            // Faz S.3: `self.next = self` — bir nesnenin KENDİ türünden
            // bir alana KENDİSİNE atanması (öz-referans). `generateModule`nin
            // TÜM sınıf adlarını (alanları çözülmeden ÖNCE) boş bir yer
            // tutucuyla `self.classes`a ÖNCEDEN eklemesi SAYESİNDE
            // (stdlib fazı §L'nin `list[JsonValue]` düzeltmesi, bkz. onun
            // belge notu) `class_name`in KENDİSİ bu noktada ZATEN
            // kayıtlıdır — bu, GERÇEK bir A↔B referans döngüsü kurmanın
            // bootstrap adımıdır (bkz. Faz S.3, `runtime/alloc/
            // cycle_detector.zig`): bir nesne `__init__` İÇİNDE KENDİSİNE
            // (geçerli, KISMİ ama tahsis edilmiş bir `self` işaretçisine)
            // işaret ederek başlar (1-döngülük bir öz-döngü), SONRADAN
            // `a.next = b; b.next = a;` gibi bir yeniden atamayla GERÇEK
            // bir A↔B döngüsüne dönüştürülebilir — `None`/opsiyonel tipler
            // OLMADAN kullanılabilecek EN BASİT bootstrap deseni.
            if (std.mem.eql(u8, name, "self")) {
                return classTypeInfo(self, class_name);
            }
            for (init_params) |p| {
                if (std.mem.eql(u8, p.name, name)) {
                    // `list[T]` alanlar (bkz. görev "Sınıf alanı list[T]
                    // tipinde olabilsin") — `resolveType` zaten TAM
                    // `elem_qtype`/`elem_heap_info`/`elem_is_str`
                    // betimleyicisini üretir; `genClassRelease` bunu
                    // `releaseValueIfSet` üzerinden özyinelemeli release
                    // için kullanır (bkz. `genClassRelease`in belge
                    // notu). Sınıf tipli alanlar (öz-referans DAHİL —
                    // bkz. yukarıdaki `self` dalı VE stdlib fazı §L'nin
                    // `list[JsonValue]` düzeltmesi) `resolveType`'ın
                    // `self.classes.contains` kontrolü SAYESİNDE artık
                    // ileri-referanslı sınıflara da (aynı modüldeki HER
                    // sınıf ÖNCEDEN yer tutucuyla kaydedildiğinden)
                    // referans verebilir.
                    return try self.resolveType(p.type_expr);
                }
            }
            return error.Unsupported;
        },
        .int_lit => return .{ .qtype = .l },
        .float_lit => return .{ .qtype = .d },
        .bool_lit => return .{ .qtype = .w },
        .string_lit => return .{ .qtype = .l, .heap = .str },
        else => return error.Unsupported,
    }
}

pub fn registerFunc(self: *Codegen, fd: ast.FuncDef) CodegenError!void {
    const params = try self.allocator.alloc(TypeInfo, fd.params.len);
    for (fd.params, 0..) |p, i| params[i] = try self.resolveType(p.type_expr);
    const ret = try self.resolveType(fd.return_type);
    try self.functions.put(self.allocator, fd.name, .{ .params = params, .ret = ret });
    try self.func_defs.put(self.allocator, fd.name, fd);
}

pub fn registerExternFunc(self: *Codegen, ed: ast.ExternDef) CodegenError!void {
    const params = try self.allocator.alloc(TypeInfo, ed.params.len);
    for (ed.params, 0..) |p, i| params[i] = try self.resolveType(p.type_expr);
    const ret = try self.resolveType(ed.return_type);
    // Faz FFI.4: `ed.retains` (isim listesi, checker TARAFINDAN ZATEN
    // doğrulanmış — bkz. `checker.zig`nin `registerExternFunc`ı) `ed.params`a
    // KARŞI çözülüp İNDEKS-hizalı bir `[]bool`e ÇEVRİLİR.
    //
    // v2.0 madde 2.2 (bkz. nox-teknik-spesifikasyon.md §3.188):
    // `@ffi.escape("ad")` decorator'ı `retains(ad)`ın BİREBİR eşdeğeridir —
    // checker'ın `registerExternFunc`ı İKİSİNİ ZATEN doğruladığından
    // (gerçek parametre + `@ffi.noescape`yle çelişki YOK), burada SADECE
    // isim kümesi BİRLEŞTİRİLİR, YENİDEN doğrulama GEREKMEZ.
    const retains = try self.allocator.alloc(bool, ed.params.len);
    @memset(retains, false);
    for (ed.retains) |rname| {
        for (ed.params, 0..) |p, i| {
            if (std.mem.eql(u8, p.name, rname)) {
                retains[i] = true;
                break;
            }
        }
    }
    for (ed.decorators) |dec| {
        if (!std.mem.eql(u8, dec.name, "ffi.escape")) continue;
        for (dec.args) |a| {
            if (a != .string_lit) continue;
            for (ed.params, 0..) |p, i| {
                if (std.mem.eql(u8, p.name, a.string_lit)) {
                    retains[i] = true;
                    break;
                }
            }
        }
    }
    // v2.0 madde 2.3 (bkz. nox-teknik-spesifikasyon.md §3.189): `@ffi.callback
    // ("param", "context_param")` — checker'ın `registerExternCallback`ı
    // ZATEN TAM doğrulamıştır (isimler GERÇEK parametrelere karşılık gelir,
    // tipler eşleşir) — burada SADECE isim→indeks çözümlemesi yapılır.
    var callback_info: ?types.CallbackInfo = null;
    for (ed.decorators) |dec| {
        if (!std.mem.eql(u8, dec.name, "ffi.callback")) continue;
        if (dec.args.len < 2 or dec.args[0] != .string_lit or dec.args[1] != .string_lit) continue;
        var ud_kw: ?usize = null;
        for (dec.args[2..]) |extra| {
            if (extra == .kwarg and std.mem.eql(u8, extra.kwarg.name, "ud_index") and extra.kwarg.value.* == .int_lit) ud_kw = @intCast(extra.kwarg.value.int_lit);
        }
        var param_idx: ?usize = null;
        var context_idx: ?usize = null;
        for (ed.params, 0..) |p, i| {
            if (std.mem.eql(u8, p.name, dec.args[0].string_lit)) param_idx = i;
            if (std.mem.eql(u8, p.name, dec.args[1].string_lit)) context_idx = i;
        }
        if (param_idx) |pi| if (context_idx) |ci| {
            const fsig_n: usize = if (params[pi].func_sig) |fs| fs.params.len else 1;
            callback_info = .{ .param_idx = pi, .context_idx = ci, .ud_pos = ud_kw orelse (fsig_n - 1) };
        };
    }
    try self.extern_functions.put(self.allocator, ed.name, .{ .params = params, .ret = ret, .needs_rt = ed.needs_rt, .retains = retains, .callback = callback_info });
}

pub fn collectLocals(self: *Codegen, locals: *std.ArrayListUnmanaged(LocalDecl), stmts: []const ast.Stmt, in_lowlevel: bool) CodegenError!void {
    for (stmts) |stmt| {
        switch (stmt.kind) {
            .var_decl => |v| {
                const info = try self.resolveType(v.type_expr);
                // Faz F.3 (bkz. plan dosyası "Dil uzantısı: 'lowlevel:'in
                // 'manuel katman'a genişletilmesi"): `y: T = adopt(p)`
                // KOŞULSUZ olarak NORMAL ARC-yönetimli bir yerel OLMAK
                // ZORUNDADIR — `p`nin işaret ettiği bellek `nox_rc_alloc`
                // İLE (KENDİ, GERÇEK bir refcount başlığıyla) tahsis
                // edilmiş olabilir, `lowlevel:`in KENDİ "İçİndeki HER
                // var_decl arena'ya AİTTİR" varsayılan kuralı (`in_lowlevel`,
                // ÜSTTEKİ satır) BURADA YANLIŞ olurdu — `y` HİÇBİR ZAMAN
                // bireysel release EDİLMEZ, `p`nin işaret ettiği nesne
                // SONSUZA KADAR sızardı.
                const is_adopt = v.value == .call and v.value.call.callee.* == .identifier and std.mem.eql(u8, v.value.call.callee.identifier, "adopt");
                try locals.append(self.allocator, .{ .name = v.name, .info = info, .arena = in_lowlevel and !is_adopt });
            },
            .for_stmt => |f| {
                if (Codegen.isRangeCall(f.iterable)) {
                    try locals.append(self.allocator, .{ .name = f.var_name, .info = .{ .qtype = .l } });
                } else if (f.hoist != null or f.iterable == .identifier) {
                    // v1.148.0: `hoist` varsa iterable ifadesi gizli bir yerele alınır (bkz. `ast.ForHoist`) — o yerelin
                    // tipi `type_expr`den; yoksa adlandırılmış liste yereli.
                    const src: TypeInfo = if (f.hoist) |h| blk: {
                        const hinfo = try self.resolveType(h.type_expr);
                        try locals.append(self.allocator, .{ .name = h.name, .info = hinfo });
                        break :blk hinfo;
                    } else Codegen.findLocal(locals.items, f.iterable.identifier) orelse return error.Unsupported;
                    if (src.heap != .list) return error.Unsupported;
                    // Döngü değişkeni listenin İÇİNDEKİ bir elemana ÖDÜNÇ
                    // ALINMIŞ bir referanstır (listenin kendisi hâlâ
                    // sahibidir) — heap-yönetimli elemanlarda (Faz 21
                    // ön-koşulu) bunu `is_param = true` ile işaretlemek
                    // (teknik olarak parametre olmasa da) kapsam-sonu
                    // otomatik release'i ATLATIR; aksi halde listenin
                    // KENDİ sahipliğini bozan bir çifte-serbest-bırakma
                    // riski doğardı. `.class`/iç-içe `.list` DIŞINDA
                    // (int/float/bool/str) bu zaten etkisizdir.
                    var loop_var_info: TypeInfo = .{ .qtype = abi.elemValueQtype(src.elem_qtype), .fixed_int = src.elem_fixed_int };
                    if (src.elem_heap_info) |ehi| {
                        loop_var_info.heap = ehi.heap;
                        loop_var_info.class_name = ehi.class_name;
                        loop_var_info.elem_qtype = ehi.elem_qtype;
                        loop_var_info.elem_heap_info = ehi.nested;
                        // v2.0: `list[(T) -> U]` üzerinde `for f in fs:` — döngü değişkeni, çağrılabilmesi için işlev imzasını taşımalı.
                        loop_var_info.func_sig = ehi.func_sig;
                    } else if (src.elem_is_str) {
                        loop_var_info.heap = .str;
                    }
                    try locals.append(self.allocator, .{ .name = f.var_name, .info = loop_var_info, .is_param = true, .loop_var = true });
                    // `genForList`nin dahili döngü indeksi için gizli bir
                    // yerel — FONKSİYON GİRİŞİNDE (`allocSlot` ile) BİR
                    // KEZ tahsis edilmesi gerekir. Aksi halde (bu `for`
                    // başka bir döngünün içine gömülüyse) `genForList`nin
                    // kendi `alloc8`'i her dış yinelemede yığını küçültüp
                    // asla geri almaz — bkz. `adjustModSign`deki AYNI
                    // yığın taşması hatası ve oradaki belge notu.
                    try locals.append(self.allocator, .{ .name = try forListIdxName(self.allocator, f.var_name), .info = .{ .qtype = .l } });
                } else {
                    return error.Unsupported;
                }
                try self.collectLocals(locals, f.body, in_lowlevel);
            },
            .if_stmt => |f| {
                try self.collectLocals(locals, f.then_body, in_lowlevel);
                for (f.elif_clauses) |ec| try self.collectLocals(locals, ec.body, in_lowlevel);
                if (f.else_body) |eb| try self.collectLocals(locals, eb, in_lowlevel);
            },
            .while_stmt => |w| try self.collectLocals(locals, w.body, in_lowlevel),
            .try_stmt => |t| {
                try self.collectLocals(locals, t.try_body, in_lowlevel);
                for (t.except_clauses) |ec| {
                    // Bulundu (nyx framework — bkz. proje belleği
                    // "NOX_LIMITATIONS.md incelemesi", P5): ÇIPLAK
                    // `except:` (`ec.class_name == null`) — HİÇBİR sınıf
                    // çözümlemesi/YEREL EKLENMEZ (parser `bind_name`i de
                    // HER ZAMAN `null` bırakır), yalnızca gövde işlenir.
                    if (ec.class_name) |cn| {
                        // Bulundu (bkz. proje belleği "from-import class type
                        // annotations" görevi, `exceptions.zig`nin `genTry`
                        // dallıyla AYNI KÖK neden — bu ÜÇÜNCÜ bağımsız kod
                        // yolu, `genTry`den ÖNCE, `genMain`in `collectLocals`
                        // ÇAĞRISINDAN çalışır): `from nox.sqlite import
                        // SqliteError` GİBİ bir from-import edilmiş istisna
                        // sınıfı BURADA da AYNI `from_imports` geri düşüşüne
                        // İHTİYAÇ duyar.
                        const class_name = if (self.classes.contains(cn))
                            cn
                        else if (self.from_imports.get(cn)) |mangled| blk: {
                            if (!self.classes.contains(mangled)) return error.Unsupported;
                            break :blk mangled;
                        } else return error.Unsupported;
                        if (ec.bind_name) |bn| {
                            try locals.append(self.allocator, .{
                                .name = bn,
                                .info = .{ .qtype = .l, .heap = .class, .class_name = class_name },
                                .arena = in_lowlevel,
                            });
                        }
                    }
                    try self.collectLocals(locals, ec.body, in_lowlevel);
                }
                if (t.finally_body) |fb| try self.collectLocals(locals, fb, in_lowlevel);
            },
            .lowlevel_stmt => |ll| try self.collectLocals(locals, ll.body, true),
            // Faz U.4.3: bir iç içe `def`in BAĞLADIĞI isim (`fd.name`)
            // BAŞKA bir yerel gibi ÖNCEDEN (fonksiyon girişinde) bir
            // slota sahip OLMALIDIR — `genNestedFuncDef` (bkz. `genStmts`in
            // `.func_def` dalı) BU slotu construction ANINDA doldurur.
            // `class_name` BURADA (mangled sembol adı) ÖNCEDEN
            // hesaplanır — checker İLE AYNI FORMÜL (`self.current_path`
            // + "." + `fd.name`), `genNestedFuncDef`in construction
            // ANINDA BAĞIMSIZ olarak YENİDEN hesapladığı DEĞERLE
            // TUTARLI kalması İÇİN (bkz. `sanitizePathToSymbol`).
            .func_def => |fd| {
                const path = try std.fmt.allocPrint(self.allocator, "{s}.{s}", .{ self.current_path, fd.name });
                const mangled = try sanitizePathToSymbol(self.allocator, path);
                // Statik imza: iç içe `def`in KENDİ adıyla DOĞRUDAN çağrılması (`inc(1)`) dolaylı-çağrı yolundan geçer ve `func_sig` ister.
                const sig_params = try self.allocator.alloc(TypeInfo, fd.params.len);
                for (fd.params, 0..) |prm, pi| sig_params[pi] = try self.resolveType(prm.type_expr);
                const nested_sig = try self.allocator.create(FuncSigInfo);
                nested_sig.* = .{ .params = sig_params, .ret = try self.resolveType(fd.return_type) };
                try locals.append(self.allocator, .{ .name = fd.name, .info = .{ .qtype = .l, .heap = .closure, .class_name = mangled, .func_sig = nested_sig } });
            },
            // Faz U.5: `with EXPR as NAME:` — İKİ gizli/örtük yerel
            // GEREKİR: (1) `EXPR`in değerini TUTAN, fonksiyon-genelinde
            // bir gizli yerel (`__with_ctx_L<satır>` — bkz. `genWith`in
            // belge notu, AYNI formül) ve (2) `binding` VERİLDİYSE onun
            // KENDİ slotu. `EXPR`in SINIFI (bkz. `inferWithCtxClassName`)
            // codegen'in (checker'ın AKSİNE tam tip çıkarımı OLMAYAN)
            // KISITLI desenlerinden (`ClassAdı(...)` kurucu çağrısı YA
            // DA ZATEN bilinen bir yerel) çıkarılır — `for x in xs:`nin
            // AYNI kısıtıyla TUTARLI (bkz. yukarıdaki `.for_stmt` dalı).
            .with_stmt => |w| {
                const class_name = try self.inferWithCtxClassName(w.ctx_expr, locals.items);
                try locals.append(self.allocator, .{
                    .name = try std.fmt.allocPrint(self.allocator, "__with_ctx_L{d}_{d}", .{ stmt.line, w.uid }),
                    .info = .{ .qtype = .l, .heap = .class, .class_name = class_name },
                    .arena = in_lowlevel,
                });
                if (w.binding) |bn| {
                    const cinfo = self.classes.get(class_name).?;
                    const enter_sig = cinfo.methods.get("__enter__") orelse return error.Unsupported;
                    try locals.append(self.allocator, .{ .name = bn, .info = enter_sig.sig.ret, .arena = in_lowlevel });
                }
                try self.collectLocals(locals, w.body, in_lowlevel);
            },
            .class_def, .protocol_def, .extern_def => return error.Unsupported,
            else => {},
        }
    }
}

/// Faz U.5: `collectLocals`in `.with_stmt` dalı İÇİN — `ctx_expr`in
/// SINIFINI, checker'ın TAM tip çıkarımı OLMADAN, YALNIZCA iki gerçekçi
/// desenden çıkarır: doğrudan bir `ClassAdı(...)` kurucu çağrısı (ör.
/// `with FileHandle("x.txt") as f:`) ya da ZATEN bilinen (önceden
/// `locals`e eklenmiş) bir sınıf tipli yerelin adı (ör. `with existing_
/// resource:`) ya da sınıf döndüren bir serbest fonksiyon çağrısı
/// (`with open_read(path) as f:`, v2.0.69) ya da sınıf tipli bir yerelin metod çağrısı (`with conn.transaction() as tx:`). Başka HİÇBİR ifade şekli (alan okuması,
/// indeksleme...) v1 kapsamında DESTEKLENMEZ — `inferFieldType`in AYNI
/// bilinçli dar kapsamıyla TUTARLI.
pub fn inferWithCtxClassName(self: *Codegen, ctx_expr: ast.Expr, locals: []const LocalDecl) CodegenError![]const u8 {
    switch (ctx_expr) {
        .call => |c| {
            // `with obj.metod(...) as x:` — alıcı sınıf tipli bilinen bir yerel ise metodun dönüş sınıfı (ör. `with conn.transaction() as tx:`).
            if (c.callee.* == .attribute) {
                const at = c.callee.attribute;
                if (at.obj.* != .identifier) return error.Unsupported;
                const recv = Codegen.findLocal(locals, at.obj.identifier) orelse return error.Unsupported;
                if (recv.heap != .class) return error.Unsupported;
                const recv_class = self.classes.get(recv.class_name orelse return error.Unsupported) orelse return error.Unsupported;
                const msig = recv_class.methods.get(at.attr) orelse return error.Unsupported;
                if (msig.sig.ret.heap != .class) return error.Unsupported;
                return msig.sig.ret.class_name orelse return error.Unsupported;
            }
            if (c.callee.* != .identifier) return error.Unsupported;
            const name = c.callee.identifier;
            if (self.classes.contains(name)) return name;
            // v2.0.69: `with open_read(path) as f:` — sınıf döndüren serbest bir fonksiyon (Python'un `with open(...)` idiomu).
            // Dönüş tipi statik imzadan okunur; sınıf dışı dönüş desteklenmez.
            if (self.functions.get(name)) |sig| {
                if (sig.ret.heap == .class) return sig.ret.class_name orelse return error.Unsupported;
            }
            return error.Unsupported;
        },
        .identifier => |name| {
            const info = Codegen.findLocal(locals, name) orelse return error.Unsupported;
            if (info.heap != .class) return error.Unsupported;
            return info.class_name orelse return error.Unsupported;
        },
        // v2.2.63 (Pulse NOX-CODEGEN-003): `with self.guard as held:` / `with a.b.c:` — sınıf tipli bir ALAN YOLU; kök yukarıdaki desenlerden biri
        // (`self`, bilinen sınıf yereli, kurucu/fonksiyon çağrısı), her halka sınıf tipli bir alandır.
        .attribute => |at| {
            const owner = try inferWithCtxClassName(self, at.obj.*, locals);
            const owner_info = self.classes.get(owner) orelse return error.Unsupported;
            for (owner_info.fields.items) |f| {
                if (!std.mem.eql(u8, f.name, at.attr)) continue;
                if (f.info.heap != .class) return error.Unsupported;
                return f.info.class_name orelse return error.Unsupported;
            }
            return error.Unsupported;
        },
        else => return error.Unsupported,
    }
}

/// Bir `for x in xs:` döngü değişkeni ÖDÜNÇ alınmış (`is_param`) bir yuvadır; ama aynı ad sonradan bir `var_decl` ile yeniden bildirilirse (ya da önce bildirilip sonra döngü
/// değişkeni olursa) yerel listesinde iki kayıt olur ve `vars.put` sonuncuyu kazandırırdı: döngü ödünç aldığı elemanı retain etmeden yazarken `var_decl` yuvayı sahipli sanıp eski değeri
/// bırakıyor → listenin elemanı erken serbest kalıyordu (A18). Çakışan döngü değişkenleri SAHİPLİ yapılır (`is_param = false`); `genForList` bu durumda eskiyi bırakıp yeni elemanı retain eder.
pub fn unifyLoopVarLocals(locals: []LocalDecl) void {
    for (locals, 0..) |*l, i| {
        if (!l.loop_var) continue;
        for (locals, 0..) |other, j| {
            if (i == j or !std.mem.eql(u8, other.name, l.name)) continue;
            if (!other.loop_var) {
                l.is_param = false;
                break;
            }
        }
    }
}

pub fn allocLocalSlots(self: *Codegen, locals: []LocalDecl) CodegenError!void {
    unifyLoopVarLocals(locals);
    for (locals) |l| {
        try self.allocSlotEx(l.name, l.info, l.is_param, l.arena, l.borrowed_field);
    }
}

pub fn allocSlot(self: *Codegen, name: []const u8, info: TypeInfo, is_param: bool, arena: bool) CodegenError!void {
    try self.allocSlotEx(name, info, is_param, arena, false);
}

/// GG.12: `allocSlot`in AYNISI, YALNIZCA `borrowed_field`i (`VarInfo`ye
/// AKTARILMASI GEREKEN TEK ekstra bayrak) de kabul eder — mevcut
/// `allocSlot` çağıranlarının (self'i OLMAYAN fonksiyonlar/inline-splice
/// siteleri DAHİL, HİÇBİRİ bu bayrağı KULLANMIYOR) imzasını DEĞİŞTİRMEDEN.
pub fn allocSlotEx(self: *Codegen, name: []const u8, info: TypeInfo, is_param: bool, arena: bool, borrowed_field: bool) CodegenError!void {
    // GG.18: `registerLocalStackSlots`in (local_escape.zig) BU isim İçin
    // ÖNCEDEN verdiği kanıt — bkz. `VarInfo.growable_arena`nın belge notu.
    // Non-null İSE `.arena` DA `true` OLUR (release-atlama MEVCUT
    // `entry.arena` mantığı KULLANSIN DİYE — `releaseOneLocalIfManaged`e
    // HİÇBİR YENİ DEĞİŞİKLİK GEREKMEZ).
    const growable_arena = self.growable_arena_names.get(name);
    const effective_arena = arena or (growable_arena != null);
    const slot = try self.newTemp();
    const size: usize = if (info.qtype == .w) 4 else 8;
    try self.qbeAlloc(slot, if (info.qtype == .w) .four else .eight, size);
    // **GERÇEK, DENEYEREK BULUNAN sızıntının kök nedeninin BİR KISMI**
    // (bkz. `stmt.zig`nin `.var_decl` dalındaki YENİ `destroyNonArcSlotIfSet`
    // çağrısının belge notu): `Task[T]`/`Channel[T]`/`ThreadHandle[T]`/
    // `ThreadChannel[T]`/`TaskLocal[T]` `isHeapManaged`in DIŞINDA
    // OLDUĞUNDAN, ÖNCEDEN yalnızca ARC-yönetimli türler sıfırla
    // dolduruluyordu — bu türlerin slotu YIĞINDAN gelen ÇÖP baytlarla
    // BAŞLIYORDU. `.var_decl`nin "üzerine yazmadan ÖNCE eskiyi yok et"
    // mantığı (döngü İçİNDE TEKRAR TEKRAR çalıştığında) İLK çalışmada BU
    // ÇÖPÜ geçerli bir işaretçi SANIP `nox_async_destroy_task`e geçirip
    // "incorrect alignment" panikleriyle ÇÖKÜYORDU (GERÇEKTEN denenip
    // gözlemlendi). Düzeltme: BU BEŞ tür de (ARC-yönetimli türlerle AYNI
    // gerekçeyle) slot GİRİŞTE sıfırlanmalı — `destroyNonArcValue`nin
    // KARŞILIK gelen `nox_*_destroy` fonksiyonlarının HEPSİ (bkz. bridge.zig)
    // ARTIK `orelse return` İLE null-güvenli olduğundan, sıfır bir
    // "henüz atanmadı" duyargası olarak GÜVENLE İŞLENİR.
    if ((isHeapManaged(info.heap) or info.heap == .task or info.heap == .channel or info.heap == .thread_handle or info.heap == .thread_channel or info.heap == .task_local) and !is_param) {
        try self.qbeStoreL("0", slot);
    }
    try self.vars.put(self.allocator, name, .{
        .slot = slot,
        .qtype = info.qtype,
        .heap = info.heap,
        .elem_qtype = info.elem_qtype,
        .class_name = info.class_name,
        .elem_heap_info = info.elem_heap_info,
        .elem_is_str = info.elem_is_str,
        .dict_info = info.dict_info,
        .func_sig = info.func_sig,
        .fixed_int = info.fixed_int,
        .elem_fixed_int = info.elem_fixed_int,
        .is_param = is_param,
        .arena = effective_arena,
        .borrowed_field = borrowed_field,
        // GG.17: `registerLocalStackSlots`in (local_escape.zig) BU isim İçin
        // ÖNCEDEN (`prepareInlineSites`in YANINDA, AYNI fonksiyon-girişi
        // ön-taramasında) verdiği kanıt — bkz. `VarInfo.is_stack_local`in
        // belge notu.
        .is_stack_local = self.stack_local_names.contains(name),
        .growable_arena = growable_arena,
    });
}

/// Faz GG.2 (bkz. nox-teknik-spesifikasyon.md §3.67): `allocSlot`in AYNISI
/// (slotu QBE giriş bloğunda tahsis eder, heap-yönetimliyse sıfırla
/// doldurur) AMA `self.vars`a HİÇ YAZMAZ — YALNIZCA bir `NamedSlot`
/// döner. Bir inline-splice sitesinin ÖN-TAHSİS EDİLMİŞ slotları BURADAN
/// geçer, ÇÜNKÜ `self.vars`a KALICI olarak yazmak (normal `allocSlot`
/// gibi) caller'IN AYNI isimli KENDİ yerelini (varsa) KALICI olarak
/// EZERDİ — `genInlinedCall` bunun yerine BU slotu YALNIZCA splice
/// SÜRESİNCE `self.vars`a GEÇİCİ olarak GÖLGELER (bkz. onun belge notu).
pub fn allocInlineSlot(self: *Codegen, orig_name: []const u8, info: TypeInfo, is_param: bool) CodegenError!NamedSlot {
    const slot = try self.newTemp();
    const size: usize = if (info.qtype == .w) 4 else 8;
    try self.qbeAlloc(slot, if (info.qtype == .w) .four else .eight, size);
    // Bkz. `allocSlotEx`nin AYNI belge notu — TUTARLILIK İçİn burada da.
    if ((isHeapManaged(info.heap) or info.heap == .task or info.heap == .channel or info.heap == .thread_handle or info.heap == .thread_channel or info.heap == .task_local) and !is_param) {
        try self.qbeStoreL("0", slot);
    }
    return .{ .orig_name = orig_name, .slot = slot, .info = info };
}

/// Bir kullanıcı üst-düzey fonksiyonunun nesne dosyası sembol ADI (sigil'siz). Libc/libm/POSIX adlarıyla çakışan adlar `nox_user_` öneki alır (bkz. `reserved_symbols.zig`);
/// çağrı yerleri, işlev değerleri, spawn/thread hedefleri, dekoratörler ve FFI geri çağrıları tanımla AYNI adı kullanmak için bunu çağırır.
pub fn userFnName(self: *Codegen, name: []const u8) CodegenError![]const u8 {
    if (self.func_defs.get(name)) |fd| if (fd.link_name) |ln| return ln;
    return reserved_symbols.symbolName(self.allocator, name);
}

/// `userFnName` + sigil (`$`): QBE sembol metni.
pub fn userFnSym(self: *Codegen, name: []const u8) CodegenError![]const u8 {
    return std.fmt.allocPrint(self.allocator, "${s}", .{try self.userFnName(name)});
}

pub fn genFunction(self: *Codegen, fd: ast.FuncDef) CodegenError!void {
    self.vars.clearRetainingCapacity();
    self.narrowed_unbox.clearRetainingCapacity();
    self.temp_counter = 0;
    self.label_counter = 0;
    // Bkz. `Codegen.mod_cache`nin belge notu: slot ADLARI ("%t0", ...)
    // SADECE bir FONKSİYON içinde benzersizdir (`temp_counter` HER
    // fonksiyon BAŞLANGICINDA sıfırlanır, tıpkı BURADA olduğu gibi) —
    // BİR ÖNCEKİ fonksiyondan kalan bir önbellek girdisi, BU fonksiyonda
    // AYNI ADI TAŞIYAN TAMAMEN FARKLI bir slotla YANLIŞLIKLA eşleşebilir
    // (çapraz-fonksiyon çakışması). Bu YÜZDEN HER fonksiyon-benzeri
    // codegen girişinde (`temp_counter`/`label_counter` İLE AYNI
    // noktalarda) TAMAMEN BOŞALTILIR.
    self.mod_cache.deinit(self.allocator);
    self.mod_cache = .empty;
    self.current_path = fd.name;

    const ret_info = try self.resolveType(fd.return_type);
    self.current_ret_qtype = ret_info.qtype;
    self.current_ret_info = ret_info;
    self.current_catch_label = null;
    self.in_main = false;

    var locals: std.ArrayListUnmanaged(LocalDecl) = .empty;
    defer locals.deinit(self.allocator);
    for (fd.params) |p| {
        try locals.append(self.allocator, .{ .name = p.name, .info = try self.resolveType(p.type_expr), .is_param = true });
    }
    try self.collectLocals(&locals, fd.body, false);
    // v1.142.15: bkz. `markBorrowedAliasLocals`.
    try self.markBorrowedAliasLocals(&locals, fd.body, fd.name);
    try self.markMoveSites(fd.body);

    const fn_sym = if (self.consuming_clone) try std.fmt.allocPrint(self.allocator, "{s}_c", .{try self.userFnSym(fd.name)}) else try self.userFnSym(fd.name);
    try self.qbeFuncHeaderStart(if (ret_info.qtype == .none) null else ret_info.qtype, fn_sym);
    try self.qbeFuncParam(.l, RT_PARAM, true);
    for (fd.params) |p| {
        const info = try self.resolveType(p.type_expr);
        const param_text = try std.fmt.allocPrint(self.allocator, "%p_{s}", .{p.name});
        try self.qbeFuncParam(info.qtype, param_text, false);
    }
    try self.qbeFuncHeaderEnd();

    // GG.17: `allocSlotEx`nin (aşağıdaki `allocSlot` döngüsü İÇİNDE)
    // `VarInfo.is_stack_local`i DOĞRU okuyabilmesi İçİn `self.stack_local_
    // names` BU döngüden ÖNCE doldurulmuş OLMALIDIR — SIRA TERSİYSE
    // (`allocSlot` ÖNCE çalışırsa) bayrak HER ZAMAN `false` kalır VE
    // `releaseOneLocalIfManaged`/`.var_decl` kapsam-sonu release'i bir
    // STACK adresini `nox_rc_free_payload`e geçirip GERÇEK bir SIGBUS'a
    // yol açar (GERÇEKTEN denenip gözlemlendi, break→red→fix).
    try self.registerLocalStackSlots(fd.body, fd.params);
    try self.allocLocalSlots(locals.items);
    try self.prepareInlineSites(fd.body);
    for (fd.params) |p| {
        const info = self.vars.get(p.name).?;
        const param_text = try std.fmt.allocPrint(self.allocator, "%p_{s}", .{p.name});
        try self.qbeStore(info.qtype, param_text, info.slot);
    }
    if (self.consuming_clone) {
        // B1/I6: tüketen klonda tüketilen parametreler SAHİPLİ yerel gibi: kapsam çıkışlarında (taşınmadıysa) bırakılır.
        if (self.func_consumed.get(fd.name)) |fc| {
            for (fd.params, 0..) |p, k| {
                if (k < fc.consumed.len and fc.consumed[k]) if (self.vars.getPtr(p.name)) |vi| {
                    vi.is_param = false;
                };
            }
        }
    }
    try self.ownReassignedParams(fd.body, fd.params);
    try self.setupDeferListIfNeeded(fd.body);

    try self.genStmts(fd.body, ret_info.qtype);
    try self.drainDeferIfSet();
    // v3 sertleştirme yol haritası, madde 6 (bkz. nox-teknik-spesifikasyon.md
    // ilgili bölüm): "Concurrency Torture Suite 2" TARAFINDAN bulunan GERÇEK
    // bir arena sızıntısı — `stmt.zig`nin `.return_stmt`i (AÇIK dönüş) HER
    // ZAMAN `drainFunctionArena()`yı çağırıyordu, AMA fonksiyon gövdesi AÇIK
    // bir `return` OLMADAN SONA erdiğinde (örtük düşme-çıkışı, BURASI) bu
    // ÇAĞRI HİÇ YAPILMIYORDU — `self.function_arena` (GG.19'un "growable
    // arena" optimizasyonu, bkz. `local_escape.zig`) set edilmiş AMA HİÇBİR
    // ZAMAN yıkılmamış OLARAK kalıyordu (GERÇEK, `DebugAllocator` İLE
    // DOĞRULANMIŞ bir sızıntı — en ufak reprodüksiyon: `def f() -> None:
    // kinds: list[int] = []` gibi TEK BAŞINA KULLANILMAYAN bir liste,
    // `async`/thread/spawn GEREKMEDEN BİLE).
    try self.drainFunctionArena();
    try self.releaseAllLocals();

    const end_label = try self.newLabel("fn_end");
    try self.qbeLabel(end_label);
    try self.emitDefaultReturn(ret_info.qtype);
    try self.qbeFuncEnd();
}

/// v2.2.143: gövdede YENİDEN ATANAN (`p = ...`, `p += ...`) ARC-yönetimli bir parametre, girişte BİR KEZ retain edilip
/// SAHİPLİ yerele çevrilir (`is_param = false`). Ödünç parametre yuvasına yazılan taze değer (ör. `s = s + "!"`in
/// `nox_str_concat` sonucu) eskiden hiçbir çıkışta bırakılmıyordu (yuva `is_param` → kapsam sonu release'i atlanır) →
/// sızıntı. Retain sayesinde yeniden atama ESKİ değeri (çağıranın referansını değil, girişteki +1'i) güvenle bırakır,
/// kapsam çıkışları (düşme/`return`/istisna) güncel değeri bırakır; `nox_str_append` paylaşılan dizede kopyalar.
/// Parametre yuvaları yazıldıktan SONRA çağrılmalı; tüketen klonun zaten sahipli yaptığı
/// parametreler (`is_param == false`) atlanır.
pub fn ownReassignedParams(self: *Codegen, body: []const ast.Stmt, params: []const ast.Param) CodegenError!void {
    var reassigned: std.StringHashMapUnmanaged(void) = .empty;
    defer reassigned.deinit(self.allocator);
    try collectReassignedNames(body, &reassigned, self.allocator);
    for (params) |p| {
        if (!reassigned.contains(p.name)) continue;
        const vi = self.vars.getPtr(p.name) orelse continue;
        if (!vi.is_param or !isHeapManaged(vi.heap) or vi.arena or vi.borrowed_field or vi.is_stack_local or vi.manual) continue;
        const t = try self.newTemp();
        try self.qbeLoad(t, vi.qtype, vi.qtype, vi.slot);
        try self.emitInlineRetain(t, vi.heap);
        vi.is_param = false;
    }
}

pub fn genMethod(self: *Codegen, class_name: []const u8, m: ast.FuncDef) CodegenError!void {
    self.vars.clearRetainingCapacity();
    self.narrowed_unbox.clearRetainingCapacity();
    self.temp_counter = 0;
    self.label_counter = 0;
    // Bkz. `Codegen.mod_cache`nin belge notu: slot ADLARI ("%t0", ...)
    // SADECE bir FONKSİYON içinde benzersizdir (`temp_counter` HER
    // fonksiyon BAŞLANGICINDA sıfırlanır, tıpkı BURADA olduğu gibi) —
    // BİR ÖNCEKİ fonksiyondan kalan bir önbellek girdisi, BU fonksiyonda
    // AYNI ADI TAŞIYAN TAMAMEN FARKLI bir slotla YANLIŞLIKLA eşleşebilir
    // (çapraz-fonksiyon çakışması). Bu YÜZDEN HER fonksiyon-benzeri
    // codegen girişinde (`temp_counter`/`label_counter` İLE AYNI
    // noktalarda) TAMAMEN BOŞALTILIR.
    self.mod_cache.deinit(self.allocator);
    self.mod_cache = .empty;
    self.current_path = try std.fmt.allocPrint(self.allocator, "{s}.{s}", .{ class_name, m.name });
    // Faz 7 (tekli kalıtım): `super().metod(...)`/`super().__init__(...)`in
    // (bkz. `calls.zig`nin `genSuperMethodCall`ı) BU metodun HANGİ SINIFA
    // AİT olduğunu (taban sınıfı bulmak İçin) bilmesi gerekir.
    self.current_self_class = class_name;

    const ret_info = try self.resolveType(m.return_type);
    self.current_ret_qtype = ret_info.qtype;
    self.current_ret_info = ret_info;
    self.current_catch_label = null;
    self.in_main = false;

    var locals: std.ArrayListUnmanaged(LocalDecl) = .empty;
    defer locals.deinit(self.allocator);
    try locals.append(self.allocator, .{
        .name = "self",
        .info = classTypeInfo(self, class_name),
        .is_param = true,
    });
    for (m.params[1..]) |p| {
        try locals.append(self.allocator, .{ .name = p.name, .info = try self.resolveType(p.type_expr), .is_param = true });
    }
    try self.collectLocals(&locals, m.body, false);
    // GG.12 (bkz. nox-teknik-spesifikasyon.md §3.66): `self.<alan>`ın
    // salt-okunur, tek-kullanım kopyalarını (ör. `local_items: list[int]
    // = self.items`) `collectLocals`in KENDİSİNE dokunmadan AYRI bir
    // geçişle işaretle — `retainIfAliasing`/`releaseOneLocalIfManaged`
    // BU bayrağı görüp gereksiz retain/release trafiğini atlar.
    try self.markBorrowedFieldLocals(&locals, m.body, m.body);
    // v1.142.15: yığını değiştirmeyen metodlarda parametre-alanı alias'ları (bkz.
    // `markBorrowedAliasLocals`).
    {
        const alias_sym = try std.fmt.allocPrint(self.allocator, "{s}_{s}", .{ class_name, m.name });
        try self.markBorrowedAliasLocals(&locals, m.body, alias_sym);
        try self.markMoveSites(m.body);
    }

    const fn_name = try std.fmt.allocPrint(self.allocator, "{s}_{s}{s}", .{ class_name, m.name, if (self.consuming_clone) "_c" else "" });
    const fn_sym = try std.fmt.allocPrint(self.allocator, "${s}", .{fn_name});
    try self.qbeFuncHeaderStart(if (ret_info.qtype == .none) null else ret_info.qtype, fn_sym);
    try self.qbeFuncParam(.l, RT_PARAM, true);
    try self.qbeFuncParam(.l, "%p_self", false);
    for (m.params[1..]) |p| {
        const info = try self.resolveType(p.type_expr);
        const param_text = try std.fmt.allocPrint(self.allocator, "%p_{s}", .{p.name});
        try self.qbeFuncParam(info.qtype, param_text, false);
    }
    try self.qbeFuncHeaderEnd();

    try self.registerLocalStackSlots(m.body, m.params);
    try self.allocLocalSlots(locals.items);
    try self.prepareInlineSites(m.body);
    {
        const info = self.vars.get("self").?;
        try self.qbeStoreL("%p_self", info.slot);
    }
    for (m.params[1..]) |p| {
        const info = self.vars.get(p.name).?;
        const param_text = try std.fmt.allocPrint(self.allocator, "%p_{s}", .{p.name});
        try self.qbeStore(info.qtype, param_text, info.slot);
    }
    if (self.consuming_clone and !std.mem.eql(u8, m.name, "__init__")) {
        const mkey = try std.fmt.allocPrint(self.allocator, "{s}_{s}", .{ class_name, m.name });
        if (self.func_consumed.get(mkey)) |fc| {
            for (m.params[1..], 0..) |p, k| {
                if (k < fc.consumed.len and fc.consumed[k]) if (self.vars.getPtr(p.name)) |vi| {
                    vi.is_param = false;
                };
            }
        }
    }
    try self.ownReassignedParams(m.body, m.params[1..]);
    try self.setupDeferListIfNeeded(m.body);

    try self.genStmts(m.body, ret_info.qtype);
    try self.drainDeferIfSet();
    // bkz. `genFunction`nin AYNI, GERÇEK arena-sızıntısı düzeltmesinin notu
    // (v3 sertleştirme yol haritası madde 6) — metotlar İçİn AYNI örtük
    // düşme-çıkışı boşluğu.
    try self.drainFunctionArena();
    try self.releaseAllLocals();

    const end_label = try self.newLabel("fn_end");
    try self.qbeLabel(end_label);
    try self.emitDefaultReturn(ret_info.qtype);
    try self.qbeFuncEnd();
}

/// B1/I6 (genel): bkz. `Codegen.func_consumed`. Tüketen klon gövdesi (`<sembol>_c`).
pub fn genFunctionConsuming(self: *Codegen, fd: ast.FuncDef) CodegenError!void {
    const fc = self.func_consumed.get(fd.name) orelse return;
    for (fc.keys) |k| try self.active_param_moves.put(self.allocator, k, {});
    self.consuming_clone = true;
    defer {
        self.consuming_clone = false;
        for (fc.keys) |k| _ = self.active_param_moves.remove(k);
    }
    try genFunction(self, fd);
}

pub fn genMethodConsuming(self: *Codegen, class_name: []const u8, m: ast.FuncDef, key: []const u8) CodegenError!void {
    const fc = self.func_consumed.get(key) orelse return;
    for (fc.keys) |k| try self.active_param_moves.put(self.allocator, k, {});
    self.consuming_clone = true;
    defer {
        self.consuming_clone = false;
        for (fc.keys) |k| _ = self.active_param_moves.remove(k);
    }
    try genMethod(self, class_name, m);
}

/// B1/I6 (devam): bkz. `Codegen.init_consumed`. Uygun `__init__` için ikinci bir (`___init___c`) gövde üretir: tüketim noktaları retain yapmaz (argümanların +1'ini kurucu alana devralır).
pub fn genConsumingInitClone(self: *Codegen, cd: ast.ClassDef) CodegenError!void {
    const ic = self.init_consumed.get(cd.name) orelse return;
    for (cd.methods) |m| {
        if (!std.mem.eql(u8, m.name, "__init__")) continue;
        for (ic.keys) |k| try self.active_param_moves.put(self.allocator, k, {});
        self.consuming_clone = true;
        defer {
            self.consuming_clone = false;
            for (ic.keys) |k| _ = self.active_param_moves.remove(k);
        }
        try genMethod(self, cd.name, m);
    }
}

/// Faz F.0.1 (bkz. proje planı "Freestanding Nox — dlopen/dlsym-tabanlı
/// dispatch'i statik, 'push' modeli bir kayıt mekanizmasına çevirme"):
/// `genMain`/`genMainAsync`'ın `$nox_runtime_init`/`$nox_pool_main_init`
/// çağrısının HEMEN ARDINDAN, KOŞULSUZ, HER programda TEK SEFER çağrılır —
/// `runtime/alloc/dispatch_registry.zig`'in `nox_register_dispatch_table`ına
/// codegen'in KENDİ ürettiği (ÖNCEDEN `dlopen(null,...)+dlsym` İLE ÇALIŞMA
/// ZAMANINDA aranan) 5 dispatch sembolünün ADRESLERİNİ geçirir —
/// `nox_rc_release_enqueue_fixed`nin `$ClassName_release` sembol-adını
/// `l`-tipi bir ARGÜMAN olarak geçen AYNI, ZATEN kanıtlanmış mekanizma
/// (bkz. `compiler/codegen_qbe/ownership.zig:329,436,440`). `RT_PARAM`
/// GEREKMEZ — dispatch tablosu PROGRAM-seviyesi bir global, `RuntimeState`e
/// BAĞLI DEĞİL.
/// Faz F.4 (bkz. plan dosyası "Gerçek bare-metal boot zinciri"): `genMain`/
/// `genMainAsync`'ın HANGİ `$nox_runtime_init*` sembolünü ÇAĞIRACAĞINI seçer
/// — `self.profile == .freestanding` İKEN `runtime/lib_freestanding.zig`nin
/// `nox_runtime_init_freestanding`i (FixedBufferAllocator-destekli), AKSİ
/// HALDE (VARSAYILAN) MEVCUT `nox_runtime_init` (SIFIR davranış değişikliği).
fn runtimeInitSymbol(self: *const Codegen) []const u8 {
    return if (self.profile == .freestanding) "$nox_runtime_init_freestanding" else "$nox_runtime_init";
}

fn emitDispatchTableRegistration(self: *Codegen) CodegenError!void {
    try self.qbeCall(null, "$nox_register_dispatch_table", &.{
        .{ .ty = .l, .text = "$nox_trace_dispatch" },
        .{ .ty = .l, .text = "$nox_gc_free_dispatch" },
        .{ .ty = .l, .text = "$nox_class_release_dispatch" },
        .{ .ty = .l, .text = "$nox_class_name_dispatch" },
        .{ .ty = .l, .text = "$nox_json_make_json_value" },
    });
}

pub fn genMain(self: *Codegen, stmts: []const ast.Stmt, use_async: bool, wants_multicore_pool: bool, pin_single_worker: bool) CodegenError!void {
    // UR-011: `--host-abi` modülleri `@export async def` içerebilir: görevler host işçisinin zamanlayıcısında (`runtime/host.zig`) çalışır, üst düzey kod yine `nox_lib_init` içinde SENKRON çalışır (orada `spawn`/`await` yok).
    if (use_async and !(self.lib_split and self.host_abi != null)) {
        if (self.lib_split) return error.Unsupported; // `--selfhost-obj` modülleri async/spawn kullanamaz (üst düzey kod fiber değil, `nox_lib_init` içinde senkron çalışır)
        return self.genMainAsync(stmts, wants_multicore_pool, pin_single_worker);
    }

    self.vars.clearRetainingCapacity();
    self.narrowed_unbox.clearRetainingCapacity();
    self.temp_counter = 0;
    self.label_counter = 0;
    // Bkz. `Codegen.mod_cache`nin belge notu: slot ADLARI ("%t0", ...)
    // SADECE bir FONKSİYON içinde benzersizdir (`temp_counter` HER
    // fonksiyon BAŞLANGICINDA sıfırlanır, tıpkı BURADA olduğu gibi) —
    // BİR ÖNCEKİ fonksiyondan kalan bir önbellek girdisi, BU fonksiyonda
    // AYNI ADI TAŞIYAN TAMAMEN FARKLI bir slotla YANLIŞLIKLA eşleşebilir
    // (çapraz-fonksiyon çakışması). Bu YÜZDEN HER fonksiyon-benzeri
    // codegen girişinde (`temp_counter`/`label_counter` İLE AYNI
    // noktalarda) TAMAMEN BOŞALTILIR.
    self.mod_cache.deinit(self.allocator);
    self.mod_cache = .empty;
    self.current_ret_qtype = .w;
    self.current_catch_label = null;
    // `defer`, modül seviyesinde ASLA geçerli DEĞİLDİR (checker'ın
    // `checkDeferStmt`i `ctx.expected_return == null`i REDDEDER) — ama
    // BAŞKA bir fonksiyonun derlemesinden KALAN bayat bir değeri
    // (`emitExceptionCheck`nin `in_main` dalı ONU KULLANIR) burada
    // AÇIKÇA sıfırlamak, `current_catch_label` İLE AYNI savunmacı
    // disiplindir.
    self.current_defer_list = null;
    self.in_main = true;

    var locals: std.ArrayListUnmanaged(LocalDecl) = .empty;
    defer locals.deinit(self.allocator);
    try self.collectLocals(&locals, stmts, false);

    // Stdlib fazı §J: `w %argc, l %argv` — C ABI'nin GERÇEK `main(int
    // argc, char **argv)` imzasıyla UYUMLU (bkz. `nox_os_init`in belge
    // notu, `runtime/stdlib_shims/os.zig`) — `nox.os` HİÇ import
    // edilmese BİLE KOŞULSUZ eklenir (basitlik: ikinci bir `$main`
    // kodgen yolu YOK, argv'yi HİÇ kullanmayan programlar İÇİN bu
    // parametreler yalnızca kullanılmadan geçilir, sıfıra yakın
    // maliyet).
    if (self.lib_split) {
        try self.qbeFuncHeaderStart(null, "$nox_lib_init");
        try self.qbeFuncParam(.l, RT_PARAM, true);
        try self.qbeFuncHeaderEnd();
    } else if (self.library_mode) {
        try self.qbeFuncHeaderStart(null, "$nox_embed_user_entry");
        try self.qbeFuncParam(.l, RT_PARAM, true);
        try self.qbeFuncHeaderEnd();
    } else {
        try self.qbeFuncHeaderStart(.w, "$main");
        try self.qbeFuncParam(.w, "%argc", true);
        try self.qbeFuncParam(.l, "%argv", false);
        try self.qbeFuncHeaderEnd();
        try self.qbeCall(.{ .name = RT_PARAM, .ty = .l }, runtimeInitSymbol(self), &.{});
        try self.qbeCall(null, "$nox_os_init", &.{ .{ .ty = .w, .text = "%argc" }, .{ .ty = .l, .text = "%argv" } });
    }
    try emitDispatchTableRegistration(self);
    // Bulundu (bkz. proje belleği "modül-seviyesi global durum" planı):
    // üst-düzey `var_decl`ların initializer'ları, KALAN gevşek deyimler
    // (`stmts`, artık modül-global `var_decl`ları HARİÇ tutar — bkz.
    // `codegen.zig`nin `loose` inşası) İŞLENMEDEN ÖNCE çalıştırılır.
    if (self.module_globals.count() > 0) {
        try self.qbeCall(null, "$nox_globals_alloc", &.{.{ .ty = .l, .text = RT_PARAM }});
    }
    // Not: `main`in kendi PARAMETRESİ yoktur, ama `collectLocals` artık
    // BAZI yerelleri (heap-yönetimli elemanlı bir `for`nin döngü
    // değişkeni — bkz. `collectLocals`) ödünç alınmış olarak `is_param =
    // true` ile işaretleyebiliyor; bu bilgiyi burada YOK SAYMAK
    // (eskiden olduğu gibi sabit `false`) kapsam-sonu otomatik release'i
    // yanlışlıkla tetikleyip listenin sahipliğini bozardı.
    try self.registerLocalStackSlots(stmts, &.{});
    try self.allocLocalSlots(locals.items);
    try self.prepareInlineSites(stmts);
    try self.genMainStmts(stmts, .w);
    // bkz. `genFunction`nin AYNI, GERÇEK arena-sızıntısı düzeltmesinin notu
    // (v3 sertleştirme yol haritası madde 6) — `main`in üst-düzey deyimleri
    // İçİn AYNI örtük düşme-çıkışı boşluğu (bu ARTIK `zig build test`teki
    // HER top-level, `async` OLMAYAN programı KAPSAR).
    try self.drainFunctionArena();
    try self.releaseAllLocals();
    // `lib_split`: globaller `nox_lib_init` ile ayrılır ve çağrılan işlevler boyunca yaşar; `$nox_lib_fini` bırakır.
    if (self.module_globals.count() > 0 and !self.lib_split) {
        try self.qbeCall(null, "$nox_deinit_globals", &.{.{ .ty = .l, .text = RT_PARAM }});
    }
    if (!self.library_mode) {
        try self.qbeCall(null, "$nox_runtime_deinit", &.{.{ .ty = .l, .text = RT_PARAM }});
    }
    const end_label = try self.newLabel("fn_end");
    try self.qbeLabel(end_label);
    if (self.library_mode) {
        try self.qbeRet(null);
    } else {
        try self.qbeRet("0");
    }
    try self.qbeFuncEnd();
    if (self.lib_split) {
        try self.qbeFuncHeaderStart(null, "$nox_lib_fini");
        try self.qbeFuncParam(.l, RT_PARAM, true);
        try self.qbeFuncHeaderEnd();
        if (self.module_globals.count() > 0) {
            try self.qbeCall(null, "$nox_deinit_globals", &.{.{ .ty = .l, .text = RT_PARAM }});
        }
        try self.qbeRet(null);
        try self.qbeFuncEnd();
    } else if (self.library_mode) {
        try self.qbeFuncHeaderStart(null, "$nox_embed_bind");
        try self.qbeFuncParam(.l, "%app", true);
        try self.qbeFuncHeaderEnd();
        try self.qbeCall(null, "$nox_app_set_entry", &.{
            .{ .ty = .l, .text = "%app" },
            .{ .ty = .l, .text = "$nox_embed_user_entry" },
        });
        try self.qbeRet(null);
        try self.qbeFuncEnd();
    }
}

/// `moduleUsesAsync` `true` döndüğünde `genMain` yerine kullanılır —
/// modülün üst düzey deyimleri (Nox'ta açık bir `def main()` sözleşmesi
/// YOK, bkz. `checkModule`nin `top_ctx.in_async = true` notu) bir fiber
/// GİRİŞİ olarak (`$main_body`) derlenir, `$main` (gerçek C ABI girişi)
/// yalnızca onu zamanlayıcıya spawn edip tamamlanmasını bekleyen İNCE
/// bir sürücüye dönüşür. Bu, async KULLANMAYAN programların (büyük
/// çoğunluk) `genMain`in DEĞİŞMEMİŞ, sıfır-ek-maliyetli yolundan
/// geçmeye devam etmesini sağlar (bkz. nox-teknik-spesifikasyon.md
/// §3.21, aşama 4).
pub fn genMainAsync(self: *Codegen, stmts: []const ast.Stmt, wants_multicore_pool: bool, pin_single_worker: bool) CodegenError!void {
    self.vars.clearRetainingCapacity();
    self.narrowed_unbox.clearRetainingCapacity();
    self.temp_counter = 0;
    self.label_counter = 0;
    // Bkz. `Codegen.mod_cache`nin belge notu: slot ADLARI ("%t0", ...)
    // SADECE bir FONKSİYON içinde benzersizdir (`temp_counter` HER
    // fonksiyon BAŞLANGICINDA sıfırlanır, tıpkı BURADA olduğu gibi) —
    // BİR ÖNCEKİ fonksiyondan kalan bir önbellek girdisi, BU fonksiyonda
    // AYNI ADI TAŞIYAN TAMAMEN FARKLI bir slotla YANLIŞLIKLA eşleşebilir
    // (çapraz-fonksiyon çakışması). Bu YÜZDEN HER fonksiyon-benzeri
    // codegen girişinde (`temp_counter`/`label_counter` İLE AYNI
    // noktalarda) TAMAMEN BOŞALTILIR.
    self.mod_cache.deinit(self.allocator);
    self.mod_cache = .empty;
    self.current_ret_qtype = .l;
    self.current_catch_label = null;
    self.current_defer_list = null;
    self.in_main = true;

    var locals: std.ArrayListUnmanaged(LocalDecl) = .empty;
    defer locals.deinit(self.allocator);
    try self.collectLocals(&locals, stmts, false);

    try self.qbeFuncHeaderStart(.l, "$main_body");
    try self.qbeFuncParam(.l, "%argp", true);
    try self.qbeFuncHeaderEnd();
    try self.qbeLoadL(RT_PARAM, "%argp");
    try self.registerLocalStackSlots(stmts, &.{});
    try self.allocLocalSlots(locals.items);
    try self.prepareInlineSites(stmts);
    try self.genMainStmts(stmts, .l);
    // bkz. `genFunction`nin AYNI, GERÇEK arena-sızıntısı düzeltmesinin notu
    // (v3 sertleştirme yol haritası madde 6) — `$main_body` İçİn (`async`
    // KULLANAN programların üst-düzey deyimleri, TAM DA "Concurrency
    // Torture Suite 2"nin REPRODÜKSİYONUNU tetikleyen yol) AYNI örtük
    // düşme-çıkışı boşluğu.
    try self.drainFunctionArena();
    try self.releaseAllLocals();
    try self.qbeCall(null, "$nox_free", &.{ .{ .ty = .l, .text = RT_PARAM }, .{ .ty = .l, .text = "%argp" }, .{ .ty = .l, .text = "8" } });
    const end_label = try self.newLabel("fn_end");
    try self.qbeLabel(end_label);
    try self.qbeRet("0");
    try self.qbeFuncEnd();

    if (self.library_mode) {
        self.temp_counter = 0;
        self.label_counter = 0;
        self.mod_cache.deinit(self.allocator);
        self.mod_cache = .empty;
        self.current_ret_qtype = .none;
        self.in_main = true;
        try self.qbeFuncHeaderStart(null, "$nox_embed_user_entry");
        try self.qbeFuncParam(.l, RT_PARAM, true);
        try self.qbeFuncHeaderEnd();
        try emitDispatchTableRegistration(self);
        try self.qbeCall(null, "$nox_async_init", &.{.{ .ty = .l, .text = RT_PARAM }});
        if (self.module_globals.count() > 0) {
            try self.qbeCall(null, "$nox_globals_alloc", &.{.{ .ty = .l, .text = RT_PARAM }});
        }
        const closure_t = try self.newTemp();
        try self.qbeCall(.{ .name = closure_t, .ty = .l }, "$nox_alloc", &.{ .{ .ty = .l, .text = RT_PARAM }, .{ .ty = .l, .text = "8" } });
        try self.qbeStoreL(RT_PARAM, closure_t);
        const task_t = try self.newTemp();
        try self.qbeCall(.{ .name = task_t, .ty = .l }, "$nox_async_spawn", &.{ .{ .ty = .l, .text = RT_PARAM }, .{ .ty = .l, .text = "$main_body" }, .{ .ty = .l, .text = closure_t } });
        const run_result_t = try self.newTemp();
        try self.qbeCall(.{ .name = run_result_t, .ty = .w }, "$nox_async_run_to_completion", &.{.{ .ty = .l, .text = RT_PARAM }});
        const deadlock_label = try self.newLabel("deadlock");
        const ok_label = try self.newLabel("no_deadlock");
        try self.qbeJnz(run_result_t, deadlock_label, ok_label);
        try self.qbeLabel(deadlock_label);
        try self.qbeCall(null, "$nox_async_deadlock_abort", &.{.{ .ty = .l, .text = RT_PARAM }});
        try self.qbeRet(null);
        try self.qbeLabel(ok_label);
        try self.qbeCall(null, "$nox_async_destroy_task", &.{ .{ .ty = .l, .text = RT_PARAM }, .{ .ty = .l, .text = task_t } });
        // Globaller zamanlayıcı CANLIYKEN bırakılır: `Channel.deinit`/Task yıkımı zamanlayıcının allocator'ına dokunur (önceden `nox_async_deinit` önce geliyordu → çıkışta çökme).
        if (self.module_globals.count() > 0) {
            try self.qbeCall(null, "$nox_deinit_globals", &.{.{ .ty = .l, .text = RT_PARAM }});
        }
        try self.qbeCall(null, "$nox_async_deinit", &.{.{ .ty = .l, .text = RT_PARAM }});
        try self.qbeRet(null);
        try self.qbeFuncEnd();
        try self.qbeFuncHeaderStart(null, "$nox_embed_bind");
        try self.qbeFuncParam(.l, "%app", true);
        try self.qbeFuncHeaderEnd();
        try self.qbeCall(null, "$nox_app_set_entry", &.{
            .{ .ty = .l, .text = "%app" },
            .{ .ty = .l, .text = "$nox_embed_user_entry" },
        });
        try self.qbeRet(null);
        try self.qbeFuncEnd();
        return;
    }

    // `$main` — gerçek C ABI girişi: çalışma zamanını/zamanlayıcıyı
    // başlatır, üst düzey kodu (`$main_body`) TEK bir görev olarak
    // spawn eder, tamamlanmasını (ya da bir kilitlenmeyi) bekler.
    self.temp_counter = 0;
    self.label_counter = 0;
    // Bkz. `Codegen.mod_cache`nin belge notu: slot ADLARI ("%t0", ...)
    // SADECE bir FONKSİYON içinde benzersizdir (`temp_counter` HER
    // fonksiyon BAŞLANGICINDA sıfırlanır, tıpkı BURADA olduğu gibi) —
    // BİR ÖNCEKİ fonksiyondan kalan bir önbellek girdisi, BU fonksiyonda
    // AYNI ADI TAŞIYAN TAMAMEN FARKLI bir slotla YANLIŞLIKLA eşleşebilir
    // (çapraz-fonksiyon çakışması). Bu YÜZDEN HER fonksiyon-benzeri
    // codegen girişinde (`temp_counter`/`label_counter` İLE AYNI
    // noktalarda) TAMAMEN BOŞALTILIR.
    self.mod_cache.deinit(self.allocator);
    self.mod_cache = .empty;
    // Bkz. `genMain`in AYNI notu — `w %argc, l %argv` KOŞULSUZ eklenir.
    try self.qbeFuncHeaderStart(.w, "$main");
    try self.qbeFuncParam(.w, "%argc", true);
    try self.qbeFuncParam(.l, "%argv", false);
    try self.qbeFuncHeaderEnd();
    // Faz MN.9.2: `--release` altında `$main`in KENDİSİ otomatik olarak
    // bir `WorkerPool` kurar — `nox_pool_main_init`, `$nox_runtime_init`in
    // YAPTIĞI HER ŞEYİ yapar (TEK, PAYLAŞILAN `RuntimeState`) + `$main`in
    // OS iş parçacığını slot 0'a BAĞLAR. `$nox_async_init`in ARTIK
    // DEĞİŞMESİ GEREKMEZ — `state.worker_pool` ZATEN DOLU olduğundan
    // OTOMATİK `attachToPool` çağırır (bkz. `bridge.zig`nin belge notu).
    // QBE dalı BİREBİR AYNI kalır (`self.backend == .qbe` İKEN ATOMİK
    // OLMAYAN inline ARC retain/release YÜZÜNDEN paylaşılan-havuz MN.9
    // ailesinin TAMAMI GÜVENSİZDİR — bkz. `pool_bridge.zig`nin backend
    // sınırı notu).
    if (self.mn() and (!self.isWasmTarget() or self.isWasmThreads())) {
        // Performans (bkz. proje planı, "Nox tavan hızı" bölümü, Madde 3):
        // `wants_multicore_pool` — modül `serve_multicore*`/`pool_run`
        // HİÇ ÇAĞIRMIYORSA (`moduleUsesMulticorePool`, `async_thread.zig`)
        // `pickMainWorkerCount` CPU-sayısı YERİNE küçük bir sabite düşer
        // (bkz. `pool_bridge.zig`nin belge notu, BURADA SADECE derleme-
        // zamanı sinyali `.w`-tipli 0/1 olarak TAŞINIR).
        const wmp_text: []const u8 = if (wants_multicore_pool) "1" else if (pin_single_worker) "2" else if (self.shared_block_mode) "3" else "0";
        try self.qbeCall(.{ .name = RT_PARAM, .ty = .l }, "$nox_pool_main_init", &.{.{ .ty = .w, .text = wmp_text }});
    } else {
        try self.qbeCall(.{ .name = RT_PARAM, .ty = .l }, runtimeInitSymbol(self), &.{});
    }
    try self.qbeCall(null, "$nox_os_init", &.{ .{ .ty = .w, .text = "%argc" }, .{ .ty = .l, .text = "%argv" } });
    try emitDispatchTableRegistration(self);
    try self.qbeCall(null, "$nox_async_init", &.{.{ .ty = .l, .text = RT_PARAM }});
    // Bulundu (bkz. proje belleği "modül-seviyesi global durum" planı):
    // `$main_body`nin GERÇEK üst-düzey deyimleri (bkz. `genStmts` çağrısı
    // YUKARIDA) çalıştırılmadan ÖNCE — `$main_body` BİR GÖREV olarak
    // spawn edilir, bu YÜZDEN init BURADA (spawn'DAN ÖNCE), `$main_body`nin
    // KENDİSİNDE DEĞİL. `--release` altında BU, driver'ın (slot 0'ın)
    // KENDİ globals'ıdır — MN.8'in `pool_run` düzeltmesiyle AYNI "doğrudan,
    // koşulsuz, run()'dan bağımsız" desen (entry_task'ın ÇALINABİLİRLİĞİNDEN
    // TAMAMEN BAĞIMSIZ, ÇÜNKÜ BURADA HİÇ bir fiber'ın GÖVDESİNE GÖMÜLÜ
    // DEĞİL — düz, sıralı `$main` kodu).
    if (self.module_globals.count() > 0) {
        try self.qbeCall(null, "$nox_globals_alloc", &.{.{ .ty = .l, .text = RT_PARAM }});
    }
    const closure_t = try self.newTemp();
    try self.qbeCall(.{ .name = closure_t, .ty = .l }, "$nox_alloc", &.{ .{ .ty = .l, .text = RT_PARAM }, .{ .ty = .l, .text = "8" } });
    try self.qbeStoreL(RT_PARAM, closure_t);
    const task_t = try self.newTemp();
    // 2.3 madde 1.7: havuz yolunda `$main_body` slot 0'a SABİTLENİR (çalınamaz): modül-global ilklendirme deyimleri main_body içinde çalışır ve slot 0'ın bloğuna yazmalıdır.
    const main_spawn_fn: []const u8 = if (self.mn() and (!self.isWasmTarget() or self.isWasmThreads())) "$nox_async_spawn_pinned" else "$nox_async_spawn";
    try self.qbeCall(.{ .name = task_t, .ty = .l }, main_spawn_fn, &.{ .{ .ty = .l, .text = RT_PARAM }, .{ .ty = .l, .text = "$main_body" }, .{ .ty = .l, .text = closure_t } });
    // Faz MN.9.2: kardeş worker'lar `$main_body` GÖREVİ spawn EDİLDİKTEN
    // HEMEN SONRA başlatılır — MN.8'in KENDİ, KANITLANMIŞ sıralama
    // düzeltmesiyle TUTARLI (entry görevi HER ZAMAN kardeşler BAŞLAMADAN
    // ÖNCE spawn EDİLMELİDİR, AKSİ HALDE `pool_live_count==0` GÖREN bir
    // kardeş HEMEN döner VE o görevi SONSUZA KADAR kaçırabilir).
    var main_ginit_name: ?[]const u8 = null;
    var main_gdeinit_name: ?[]const u8 = null;
    if (self.mn() and (!self.isWasmTarget() or self.isWasmThreads())) {
        var ginit_sym: []const u8 = "0";
        var gdeinit_sym: []const u8 = "0";
        // Paylaşılan tek blok kipinde (Faz 9.0) kardeş işçiler kendi globals kopyasını İLKLEMEZ/ATMAZ: hepsi slot 0'ın bloğunu görür.
        if (self.module_globals.count() > 0 and !self.shared_block_mode) {
            main_ginit_name = try std.fmt.allocPrint(self.allocator, "main_pool_ginit", .{});
            main_gdeinit_name = try std.fmt.allocPrint(self.allocator, "main_pool_gdeinit", .{});
            ginit_sym = try std.fmt.allocPrint(self.allocator, "${s}", .{main_ginit_name.?});
            gdeinit_sym = try std.fmt.allocPrint(self.allocator, "${s}", .{main_gdeinit_name.?});
        }
        try self.qbeCall(null, "$nox_pool_main_spawn_workers", &.{
            .{ .ty = .l, .text = RT_PARAM },
            .{ .ty = .l, .text = ginit_sym },
            .{ .ty = .l, .text = gdeinit_sym },
        });
    }
    const run_result_t = try self.newTemp();
    try self.qbeCall(.{ .name = run_result_t, .ty = .w }, "$nox_async_run_to_completion", &.{.{ .ty = .l, .text = RT_PARAM }});
    const deadlock_label = try self.newLabel("deadlock");
    const ok_label = try self.newLabel("no_deadlock");
    try self.qbeJnz(run_result_t, deadlock_label, ok_label);
    try self.qbeLabel(deadlock_label);
    try self.qbeCall(null, "$nox_async_deadlock_abort", &.{.{ .ty = .l, .text = RT_PARAM }});
    try self.qbeRet("0"); // erişilemez — savunmacı (bkz. `emitExceptionCheck`in AYNI deseni)
    try self.qbeLabel(ok_label);
    try self.qbeCall(null, "$nox_async_destroy_task", &.{ .{ .ty = .l, .text = RT_PARAM }, .{ .ty = .l, .text = task_t } });
    // Bkz. yukarıdaki not: globaller zamanlayıcı canlıyken bırakılır.
    if (self.module_globals.count() > 0) {
        try self.qbeCall(null, "$nox_deinit_globals", &.{.{ .ty = .l, .text = RT_PARAM }});
    }
    try self.qbeCall(null, "$nox_async_deinit", &.{.{ .ty = .l, .text = RT_PARAM }});
    if (self.mn() and (!self.isWasmTarget() or self.isWasmThreads())) {
        try self.qbeCall(null, "$nox_pool_main_join_and_destroy", &.{.{ .ty = .l, .text = RT_PARAM }});
    } else {
        try self.qbeCall(null, "$nox_runtime_deinit", &.{.{ .ty = .l, .text = RT_PARAM }});
    }
    try self.qbeRet("0");
    try self.qbeFuncEnd();

    // Faz MN.9.2: kardeş worker'ların KENDİ slotu İçİn modül-global
    // ilklendirme/temizleme sarmalayıcıları — `$main`nin KENDİ `qbeFuncEnd`ı
    // SONRASI (YENİ, BAĞIMSIZ fonksiyonlar), SADECE kaydedildilerse
    // (`module_globals.count() > 0`) üretilir — MN.8'in `pool_run_wrappers`
    // TÜKETİM DÖNGÜSÜNÜN (`codegen.zig`) AYNI desenini BURADA DOĞRUDAN
    // (TEMBEL bir kuyruk GEREKMEDEN, `genMainAsync` ZATEN TEK SEFERLİK VE
    // İYİ-TANIMLI bir noktada çağrıldığından) uygular.
    if (main_ginit_name) |n| try self.genPoolRunGlobalsInitWrapper(n);
    if (main_gdeinit_name) |n| try self.genPoolRunGlobalsDeinitWrapper(n);
}
