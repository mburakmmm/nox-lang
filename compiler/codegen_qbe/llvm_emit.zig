//! DENEYSEL (bkz. plan dosyası "`noxc build --release` için deneysel bir
//! LLVM backend'i"): `qbe_emit.zig` İLE AYNI metot isimleriyle, ama `.ll`
//! (LLVM IR metni) sözdizimli gövdelerle yazılan İKİNCİ bir metin-emisyon
//! hedefi. `codegen.zig`nin `qbeX` dispatch sarmalayıcıları (bkz. onların
//! belge notu), `Codegen.backend == .llvm` İKEN her çağrıyı BURAYA yönlendirir.
//!
//! **Faz LLVM.2 (kontrol akışı/başlıklar/tipler) + Faz LLVM.3 (aritmetik/
//! bellek/çağrılar) — İKİSİ de bu dosyada TAMAMLANDI:** TÜM 20 metot artık
//! GERÇEK `.ll` metni üretir (`qbeRaw`/`qbeRawAll` kaçış kapısı HARİÇ —
//! Faz LLVM.4'ün 2 sınırlı düzeltmesi BUNLARI ortadan kaldıracak).
//!
//! **Mnemonic çeviri (Faz LLVM.3):** `qbeOp1`/`qbeOp2`/`qbeOp2Imm`nin
//! `mnemonic` parametresi ÇAĞIRAN tarafın QBE-SÖZDİZİMLİ metnidir
//! (`"add"`/`"csltl"`/`"dtosi"` vb.) — BURADA `arithOpFor`/`cmpSpecFor`
//! TARAFINDAN LLVM opcode'una ÇEVRİLİR. QBE'nin `div`/`rem`i (int/float
//! AYRIMSIZ, dst `ty`sinden ÇIKARILIR) LLVM'de `sdiv`/`fdiv` VE `srem`/
//! `frem`e AYRILIR; QBE'nin karşılaştırma aileleri (`ceqd`/`ceqw`/`ceql`
//! vb. — operand tipi mnemonic SUFFIX'İNDEN gelir, dst HER ZAMAN `w`)
//! `icmp`/`fcmp` + `zext i1 to i32`e (LLVM `br`/karşılaştırma sonucu HER
//! ZAMAN `i1`dir, bu kod tabanı İSE boole'ları `w`/i32 OLARAK taşır).
//!
//! **`qbeCall`nin `declare`-takibi (Faz LLVM.3, KRİTİK bir DENEYSEL
//! bulgu):** `clang`e karşı EMPİRİK olarak doğrulandı — bir sembol İçin
//! HEM `declare` HEM `define` bulunması (SIRA/TEKRAR FARK ETMEKSİZİN)
//! `"invalid redefinition of function"` hatası VERİR; AMA bir `call`in
//! KENDİ `define`İNDEN (dosyanın HERHANGİ bir YERİNDE) ÖNCE gelmesi
//! `declare` OLMADAN da GEÇERLİDİR (LLVM'in metin ayrıştırıcısı sırasız
//! çözer). Bu YÜZDEN `qbeCall`, `self.functions`de (BU modülün KENDİSİNİN
//! `define` edeceği Nox fonksiyonları) KAYITLI OLMAYAN direkt-sembol
//! çağrıları İçin isim başına EN FAZLA BİR `declare` üretir —
//! `Codegen.llvm_pending_declares`e BİRİKTİRİLİR (bir `declare`, bir
//! fonksiyon GÖVDESİNİN İÇİNE YAZILAMAZ — bkz. o alanın belge notu),
//! Faz LLVM.4'te `generateModule`nin SONUNDA flush edilir. **Bilinçli
//! sınırlama:** closure/wrapper/metod sembolleri `self.functions`de
//! KAYITLI DEĞİL (yalnızca üst-düzey `def`ler) — bunlara yapılan çağrılar
//! (Kapsam DIŞI özellikler, bkz. plan dosyası) yanlışlıkla declare
//! edilip GERÇEK bir `clang` sözdizimi hatasına yol AÇABİLİR; bu, planın
//! KENDİSİNİN kabul ettiği "linker/derleme hatasıyla başarısız olma"
//! sınırının İÇİNDE.
//!
//! **Tip eşlemesi (bilinçli, KESİN):** `l`→`i64`, `w`→`i32`, `d`→`double`,
//! `none`→`void`. `l` İçin `ptr` KULLANILMAZ — bu kod tabanında TÜM
//! işaretçiler ZATEN `i64` olarak taşınıyor (bkz. `qbe_emit.zig`nin `l`
//! kullanım deseni), bu YÜZDEN bellek erişim noktalarında (Faz LLVM.3)
//! `inttoptr`/`ptrtoint` sınır dönüşümleri gerekecek — BURADA (Faz LLVM.2)
//! SADECE `qbeAlloc`nin `alloca`sı bu sınırı geçiyor.
//!
//! **Etiket/sembol sigil dönüşümü:** QBE etiketleri HER ZAMAN `@` İLE
//! (`newLabel`, bkz. registration.zig), sembol adları `$` İLE başlar
//! (ör. `"${s}"`, bkz. `genFunction`). LLVM'de bloklar TANIMLANIRKEN
//! sigilsiz (`etiket:`), REFERANS edilirken `%etiket`; global semboller
//! HER YERDE `@sembol`. `llLabelRef`/`llGlobalRef` bu ÖN-EKİ SIYIRIR,
//! çağıran ASLA kendi metnini elle DÜZENLEMEZ.
//!
//! **Kendi kendini onaran `qbeLabel` (bulgu #4'ün düzeltmesi):**
//! `registration.zig`nin `end_label` siteleri, fonksiyon gövdesi
//! SONRASINDA garanti-öncesi-terminatörü OLMAYAN bir etiket üretiyor
//! (QBE'de LEGAL implicit fallthrough — LLVM'de İLLEGAL, HER blok bir
//! terminatörle BİTMELİDİR). `Codegen.llvm_block_open` bunu İZLER:
//! `qbeFuncHeaderEnd`/`qbeLabel` `true`YA ayarlar, HERHANGİ bir terminatör
//! (`qbeJmp`/`qbeJnz`/`qbeRet`) `false`A döner; `qbeLabel` `true` İKEN
//! YENİ etiketten HEMEN ÖNCE örtük bir `br label` EKLER.

const std = @import("std");
const types = @import("types.zig");
const abi = @import("abi.zig");
const codegen = @import("codegen.zig");
const qbe_emit = @import("qbe_emit.zig");

const Codegen = codegen.Codegen;
const QbeType = types.QbeType;
const CodegenError = abi.CodegenError;
const QbeArg = qbe_emit.QbeArg;
const QbeCallDst = qbe_emit.QbeCallDst;
const QbeAllocSize = qbe_emit.QbeAllocSize;
const wasm_abi = @import("wasm_abi_table.zig");

fn llvmTypeName(ty: QbeType) []const u8 {
    return switch (ty) {
        .l => "i64",
        .w => "i32",
        .b, .sb => "i8",
        .h, .sh => "i16",
        .d => "double",
        .none => "void",
    };
}

/// `"@fn_end3"` → `"fn_end3"` — blok ETİKETİ referanslarının (`br`/`phi`)
/// LLVM'de `%` ile, TANIMLARININ (bkz. `qbeLabel`) sigilsiz olması İçin.
fn llLabelRef(label: []const u8) []const u8 {
    return if (label.len > 0 and label[0] == '@') label[1..] else label;
}

/// `"$sum_list"` → `"sum_list"` — GLOBAL sembol adlarının LLVM'de HER
/// zaman `@` ön-ekiyle yazılması İçin (bkz. `qbeFuncHeaderStart`).
fn llGlobalRef(text: []const u8) []const u8 {
    return if (text.len > 0 and text[0] == '$') text[1..] else text;
}

/// `bytes`i (SONUNA otomatik bir null-terminator EKLENMİŞ — QBE'nin
/// `b "...", b 0` deseniyle AYNI) LLVM'in `c"..."` DİZİ SABİTİ sözdizimine
/// çevirir — `codegen.zig`nin `generateModule`ı (Faz LLVM.4, bulgu #3)
/// TARAFINDAN, sabit biçim-dizesi ön-bloğu İçin DIŞARIDAN çağrılır (seam'in
/// GERİ KALANININ AKSİNE bu `pub fn` `Codegen`e DEĞİL, DOĞRUDAN metne
/// çalışır — çağrı sitesi HENÜZ bir `Codegen` örneği KURMADAN ÖNCEKİ bir
/// hazırlık adımıdır).
/// `bytes`i (SONA `\00` EKLENMEDEN) LLVM `c"..."` escape kurallarına
/// çevirir — `llvmCStringConstant`/`llvmStrHeaderConstant` PAYLAŞIR.
fn llvmEscapeBytes(allocator: std.mem.Allocator, bytes: []const u8) !std.ArrayListUnmanaged(u8) {
    var escaped: std.ArrayListUnmanaged(u8) = .empty;
    for (bytes) |b| {
        if (b == '\\' or b == '"' or b < 0x20 or b > 0x7E) {
            var buf: [4]u8 = undefined;
            const hex = std.fmt.bufPrint(&buf, "\\{X:0>2}", .{b}) catch unreachable;
            try escaped.appendSlice(allocator, hex);
        } else {
            try escaped.append(allocator, b);
        }
    }
    return escaped;
}

pub fn llvmCStringConstant(allocator: std.mem.Allocator, name: []const u8, bytes: []const u8) ![]const u8 {
    var escaped = try llvmEscapeBytes(allocator, bytes);
    try escaped.appendSlice(allocator, "\\00");
    return std.fmt.allocPrint(allocator, "@{s} = private unnamed_addr global [{d} x i8] c\"{s}\"\n", .{ name, bytes.len + 1, escaped.items });
}

/// `str` literallerinin ARC-pinned başlığını (bkz. `abi_layout.zig`nin
/// `packStrHeader`i) TAŞIYAN LLVM struct sabiti — QBE'nin `data $sym = {
/// l PINNED_REFCOUNT, l packed_header, b "...", b 0 }`sinin karşılığı.
/// `{ i64, i64, [N x i8] }` düzeni BİLİNÇLİ: `i64`ler ARADA/SONRASINDA
/// dolgu (padding) GEREKTİRMEZ (8-bayt hizalı alanlar + 1-bayt hizalı
/// dizi), bu YÜZDEN `expr.zig`nin `emitStringLiteral`ının `qbeOp2Imm(addr,
/// .l, "add", sym, ARC_HEADER_SIZE+STR_HEADER_SIZE)` İLE (bkz. `renderOperand`,
/// `$sym` → `ptrtoint (ptr @sym to i64)`) hesapladığı `sym+16` ADRES
/// ARİTMETİĞİ, QBE'DEKİYLE BAYT-BİREBİR AYNI byte-offset'lere İSABET EDER.
pub fn llvmStrHeaderConstant(allocator: std.mem.Allocator, name: []const u8, pinned_refcount: i64, packed_header: i64, bytes: []const u8) ![]const u8 {
    var escaped = try llvmEscapeBytes(allocator, bytes);
    try escaped.appendSlice(allocator, "\\00");
    return std.fmt.allocPrint(
        allocator,
        "@{s} = private unnamed_addr global {{ i64, i64, [{d} x i8] }} {{ i64 {d}, i64 {d}, [{d} x i8] c\"{s}\" }}\n",
        .{ name, bytes.len + 1, pinned_refcount, packed_header, bytes.len + 1, escaped.items },
    );
}

fn wasmWordStruct(allocator: std.mem.Allocator, name: []const u8, n_i32: usize, items: []const u8) ![]const u8 {
    var tys: std.ArrayListUnmanaged(u8) = .empty;
    for (0..n_i32) |i| {
        if (i != 0) try tys.appendSlice(allocator, ", ");
        try tys.appendSlice(allocator, "i32");
    }
    return std.fmt.allocPrint(allocator, "@{s} = private unnamed_addr constant <{{ {s} }}> <{{ {s} }}>, align 8\n", .{ name, tys.items, items });
}

/// `syms`i (sembol adları, `$`/`@` ÖN-EKİ OLMADAN) fonksiyon-işaretçisi-
/// olarak-`i64` DİZİSİNE çeviren bir LLVM GLOBAL sabiti üretir — `layout.
/// zig`nin `genClassVtable`ı (bkz. onun belge notu, Faz 7 vtable) İçin,
/// QBE'nin `data $name = { l $sym1, l $sym2, ... }`inin LLVM karşılığı.
/// `layout.zig` (`codegen.zig`nin `generateModule`ı GİBİ) BU fonksiyonu
/// DOĞRUDAN çağırır — sınıf-makinesi HER programda (core.nox'un KOŞULSUZ
/// birleşimi YÜZÜNDEN) tetiklendiğinden, `qbeX` seam'İNİN "İSİMLİ metot"
/// deseninin DIŞINDA, `generateModule`nin direkt-yazıcı ÖRNEĞİYLE TUTARLI
/// bir "hazırlık yardımcısı" olarak sunulur.
pub fn llvmPtrArrayConstant(allocator: std.mem.Allocator, name: []const u8, syms: []const []const u8, wasm: bool) ![]const u8 {
    if (wasm) {
        // wasm32: `ptrtoint ... to i64` statik ilklendiricide desteklenmez (R_WASM_*_I64 yalnızca wasm64); her kelime `{ i32 adres, i32 0 }` çifti.
        var packed_items: std.ArrayListUnmanaged(u8) = .empty;
        for (syms, 0..) |sym, i| {
            if (i != 0) try packed_items.appendSlice(allocator, ", ");
            const entry = if (sym.len == 0) try allocator.dupe(u8, "i32 0, i32 0") else try std.fmt.allocPrint(allocator, "i32 ptrtoint (ptr @{s} to i32), i32 0", .{sym});
            try packed_items.appendSlice(allocator, entry);
        }
        return wasmWordStruct(allocator, name, syms.len * 2, packed_items.items);
    }
    var items: std.ArrayListUnmanaged(u8) = .empty;
    for (syms, 0..) |sym, i| {
        if (i != 0) try items.appendSlice(allocator, ", ");
        // boş sembol = boş vtable slotu (çoklu kalıtımın renklendirilmiş slotları)
        const entry = if (sym.len == 0) try allocator.dupe(u8, "i64 0") else try std.fmt.allocPrint(allocator, "i64 ptrtoint (ptr @{s} to i64)", .{sym});
        try items.appendSlice(allocator, entry);
    }
    return std.fmt.allocPrint(allocator, "@{s} = private unnamed_addr constant [{d} x i64] [{s}]\n", .{ name, syms.len, items.items });
}

/// `words` (ondalık tamsayı ya da `$sym` / `$sym+N` sembol ifadesi) →
/// `[N x i64]` GLOBAL sabiti — QBE'nin `data $name = { l w1, l w2, ... }`inin
/// LLVM karşılığı (`decorators.zig` metadata tabloları). Boş liste tek bir
/// `0` kelimesi yazar.
pub fn llvmWordArrayConstant(allocator: std.mem.Allocator, name: []const u8, words: []const []const u8, wasm: bool) ![]const u8 {
    if (wasm) {
        var packed_items: std.ArrayListUnmanaged(u8) = .empty;
        if (words.len == 0) try packed_items.appendSlice(allocator, "i32 0, i32 0");
        for (words, 0..) |w, i| {
            if (i != 0) try packed_items.appendSlice(allocator, ", ");
            if (w.len > 0 and w[0] == '$') {
                const body = w[1..];
                const entry = if (std.mem.indexOfScalar(u8, body, '+')) |plus|
                    try std.fmt.allocPrint(allocator, "i32 ptrtoint (ptr getelementptr (i8, ptr @{s}, i32 {s}) to i32), i32 0", .{ body[0..plus], body[plus + 1 ..] })
                else
                    try std.fmt.allocPrint(allocator, "i32 ptrtoint (ptr @{s} to i32), i32 0", .{body});
                try packed_items.appendSlice(allocator, entry);
            } else {
                // 64-bit sabit: düşük/yüksek 32-bit (little-endian)
                const v = std.fmt.parseInt(i64, w, 0) catch std.debug.panic("llvmWordArrayConstant: tamsayı olmayan sözcük '{s}'", .{w});
                const u: u64 = @bitCast(v);
                const entry = try std.fmt.allocPrint(allocator, "i32 {d}, i32 {d}", .{ @as(i32, @bitCast(@as(u32, @truncate(u)))), @as(i32, @bitCast(@as(u32, @truncate(u >> 32)))) });
                try packed_items.appendSlice(allocator, entry);
            }
        }
        return wasmWordStruct(allocator, name, (if (words.len == 0) 1 else words.len) * 2, packed_items.items);
    }
    var items: std.ArrayListUnmanaged(u8) = .empty;
    if (words.len == 0) {
        try items.appendSlice(allocator, "i64 0");
    }
    for (words, 0..) |w, i| {
        if (i != 0) try items.appendSlice(allocator, ", ");
        if (w.len > 0 and w[0] == '$') {
            const body = w[1..];
            if (std.mem.indexOfScalar(u8, body, '+')) |plus| {
                const entry = try std.fmt.allocPrint(allocator, "i64 add (i64 ptrtoint (ptr @{s} to i64), i64 {s})", .{ body[0..plus], body[plus + 1 ..] });
                try items.appendSlice(allocator, entry);
            } else {
                const entry = try std.fmt.allocPrint(allocator, "i64 ptrtoint (ptr @{s} to i64)", .{body});
                try items.appendSlice(allocator, entry);
            }
        } else {
            const entry = try std.fmt.allocPrint(allocator, "i64 {s}", .{w});
            try items.appendSlice(allocator, entry);
        }
    }
    const n: usize = if (words.len == 0) 1 else words.len;
    return std.fmt.allocPrint(allocator, "@{s} = private unnamed_addr constant [{d} x i64] [{s}]\n", .{ name, n, items.items });
}

pub fn qbeLabel(self: *Codegen, label: []const u8) CodegenError!void {
    if (self.llvm_block_open) {
        try self.out.writer.print("    br label %{s}\n", .{llLabelRef(label)});
    }
    try self.out.writer.print("{s}:\n", .{llLabelRef(label)});
    self.llvm_block_open = true;
}

pub fn qbeJmp(self: *Codegen, target: []const u8) CodegenError!void {
    try self.out.writer.print("    br label %{s}\n", .{llLabelRef(target)});
    self.llvm_block_open = false;
}

/// `cond` BU kod tabanında HER ZAMAN bir `w` (i32) boole değeri (0/1) —
/// LLVM'in `br`ı İSE bir `i1` GEREKTİRİR, bu YÜZDEN önce `icmp ne` İLE
/// daraltılır.
pub fn qbeJnz(self: *Codegen, cond: []const u8, t: []const u8, f: []const u8) CodegenError!void {
    const cmp_reg = try self.newTemp();
    try self.out.writer.print("    {s} = icmp ne i32 {s}, 0\n", .{ cmp_reg, cond });
    try self.out.writer.print("    br i1 {s}, label %{s}, label %{s}\n", .{ cmp_reg, llLabelRef(t), llLabelRef(f) });
    self.llvm_block_open = false;
}

/// `qbeJnz`in "t dalı nadiren alınır" varyantı: sınır-kontrolü hata yolları. `!prof` dal
/// ağırlığı (modül sonundaki `!0`, bkz. `codegen.zig`) LLVM'in blok yerleşimine hata bloğunu
/// sıcak döngüden uzaklaştırmasını ve register ayırıcıya sıcak yolu önceliklendirmesini söyler.
pub fn qbeJnzCold(self: *Codegen, cond: []const u8, t: []const u8, f: []const u8) CodegenError!void {
    const cmp_reg = try self.newTemp();
    try self.out.writer.print("    {s} = icmp ne i32 {s}, 0\n", .{ cmp_reg, cond });
    try self.out.writer.print("    br i1 {s}, label %{s}, label %{s}, !prof !0\n", .{ cmp_reg, llLabelRef(t), llLabelRef(f) });
    self.llvm_block_open = false;
}

/// `qbeJnz`nin `l`-tipli (i64) koşul VARYANTI — bkz. `qbe_emit.zig`nin
/// AYNI adının belge notu (`nox_str_is_ascii`nin GERÇEK `i64` dönüşü,
/// `Codegen.str_ascii_cache`nin TEK üreticisi).
pub fn qbeJnzL(self: *Codegen, cond: []const u8, t: []const u8, f: []const u8) CodegenError!void {
    const cmp_reg = try self.newTemp();
    try self.out.writer.print("    {s} = icmp ne i64 {s}, 0\n", .{ cmp_reg, cond });
    try self.out.writer.print("    br i1 {s}, label %{s}, label %{s}\n", .{ cmp_reg, llLabelRef(t), llLabelRef(f) });
    self.llvm_block_open = false;
}

/// `v1`/`v2` — `genClassNameDispatch` GİBİ siteler BURAYA bir `$sembol`
/// metni (bkz. modül üstü not, `renderOperand`) GEÇİREBİLİR — bu YÜZDEN
/// HER ikisi de `renderOperand`DAN geçirilir (sıradan register/literal
/// operandlar İçin NO-OP, `$sembol` İçin `ptrtoint` sabit-ifadesi).
pub fn qbePhi(self: *Codegen, dst: []const u8, ty: QbeType, l1: []const u8, v1: []const u8, l2: []const u8, v2: []const u8) CodegenError!void {
    const rv1 = try renderOperand(self, v1);
    const rv2 = try renderOperand(self, v2);
    try self.out.writer.print("    {s} = phi {s} [ {s}, %{s} ], [ {s}, %{s} ]\n", .{ dst, llvmTypeName(ty), rv1, llLabelRef(l1), rv2, llLabelRef(l2) });
}

/// `self.current_ret_qtype` (HER fonksiyon-girişinde ayarlanır, bkz.
/// `registration.zig`) — bulgu #5: YENİ durum GEREKMEDEN dönüş tipini
/// verir. `value` — `genClassNameDispatch` GİBİ siteler (bkz. modül üstü
/// not) BURAYA bir `$sembol` metni GEÇİREBİLİR, bu YÜZDEN `renderOperand`
/// DAN geçirilir.
pub fn qbeRet(self: *Codegen, value: ?[]const u8) CodegenError!void {
    if (value) |v| {
        const rendered = try renderOperand(self, v);
        try self.out.writer.print("    ret {s} {s}\n", .{ llvmTypeName(self.current_ret_qtype), rendered });
    } else {
        try self.out.writer.writeAll("    ret void\n");
    }
    self.llvm_block_open = false;
}

/// Normalde (bkz. `emitDefaultReturn`) `qbeFuncEnd`den ÖNCE HER ZAMAN bir
/// terminatör (`qbeRet`) çağrılmış olur — `llvm_block_open` HÂLÂ `true`YSA
/// (beklenmeyen bir çağıran) `unreachable` İLE savunmacı bir şekilde kapatılır.
pub fn qbeFuncEnd(self: *Codegen) CodegenError!void {
    if (self.llvm_block_open) {
        try self.out.writer.writeAll("    unreachable\n");
        self.llvm_block_open = false;
    }
    try self.out.writer.writeAll("}\n");
    try self.flushHoistedAllocs();
}

const CmpSpec = struct { float: bool, pred: []const u8, operand_ty: []const u8 };

/// QBE'nin karşılaştırma mnemonic ailesi (`cmpMnemonic`, bkz. abi.zig) —
/// operand tipi mnemonic SUFFIX'İNDEN (`d`/`w`/`l`) gelir, dst HER ZAMAN
/// `w` (bu fonksiyonun `ty` parametresi bu YÜZDEN GÖRMEZDEN gelinir).
fn cmpSpecFor(mnemonic: []const u8) ?CmpSpec {
    const table = [_]struct { []const u8, CmpSpec }{
        .{ "ceqd", .{ .float = true, .pred = "oeq", .operand_ty = "double" } },
        // Pulse NOX-FLOAT-001: `!=` IEEE'de NaN için DOĞRUdur (QBE `cned` ile aynı):
        // sıralı `one` yerine sırasız-ya-da-eşit-değil `une`.
        .{ "cned", .{ .float = true, .pred = "une", .operand_ty = "double" } },
        .{ "cltd", .{ .float = true, .pred = "olt", .operand_ty = "double" } },
        .{ "cled", .{ .float = true, .pred = "ole", .operand_ty = "double" } },
        .{ "cgtd", .{ .float = true, .pred = "ogt", .operand_ty = "double" } },
        .{ "cged", .{ .float = true, .pred = "oge", .operand_ty = "double" } },
        .{ "ceqw", .{ .float = false, .pred = "eq", .operand_ty = "i32" } },
        .{ "cnew", .{ .float = false, .pred = "ne", .operand_ty = "i32" } },
        .{ "ceql", .{ .float = false, .pred = "eq", .operand_ty = "i64" } },
        .{ "cnel", .{ .float = false, .pred = "ne", .operand_ty = "i64" } },
        .{ "csltl", .{ .float = false, .pred = "slt", .operand_ty = "i64" } },
        .{ "cslel", .{ .float = false, .pred = "sle", .operand_ty = "i64" } },
        .{ "csgtl", .{ .float = false, .pred = "sgt", .operand_ty = "i64" } },
        .{ "csgel", .{ .float = false, .pred = "sge", .operand_ty = "i64" } },
        // v3 sertleştirme yol haritası, madde 9 (bkz. nox-teknik-
        // spesifikasyon.md ilgili bölüm) — "derleyici fuzzing" TARAFINDAN
        // bulunan GERÇEK bir eksiklik: v2.0 madde 4'ün (sabit-genişlikli
        // tamsayılar, v1.80.0 civarı) `abi.zig`nin `cmpMnemonic`i, `bool`un
        // (`.w` genişlik, öncesinde SIRALAMA karşılaştırması İMKANSIZDI —
        // checker BUNU reddederdi) İLK KEZ ULAŞILABİLİR kıldığı `.w`-
        // genişlikli SIRALAMA ailesini (`csltw`/`cslew`/`csgtw`/`csgew`)
        // VE (HER İKİ genişlikte) TÜM işaretsiz aileyi (`cult*`/`cule*`/
        // `cugt*`/`cuge*`) ÜRETİYORDU, AMA BU TABLO hiçbirini eşlemiyordu
        // — `noxc build --release` u8/i8/u16/i16/u32/i32 SIRALAMA
        // karşılaştırması VEYA HERHANGİ bir işaretsiz (`u8`/`u16`/`u32`/
        // `u64`/`usize`) karşılaştırma İçEREN HERHANGİ bir programı
        // `error.Unsupported` İLE reddediyordu.
        .{ "csltw", .{ .float = false, .pred = "slt", .operand_ty = "i32" } },
        .{ "cslew", .{ .float = false, .pred = "sle", .operand_ty = "i32" } },
        .{ "csgtw", .{ .float = false, .pred = "sgt", .operand_ty = "i32" } },
        .{ "csgew", .{ .float = false, .pred = "sge", .operand_ty = "i32" } },
        .{ "cultw", .{ .float = false, .pred = "ult", .operand_ty = "i32" } },
        .{ "culew", .{ .float = false, .pred = "ule", .operand_ty = "i32" } },
        .{ "cugtw", .{ .float = false, .pred = "ugt", .operand_ty = "i32" } },
        .{ "cugew", .{ .float = false, .pred = "uge", .operand_ty = "i32" } },
        .{ "cultl", .{ .float = false, .pred = "ult", .operand_ty = "i64" } },
        .{ "culel", .{ .float = false, .pred = "ule", .operand_ty = "i64" } },
        .{ "cugtl", .{ .float = false, .pred = "ugt", .operand_ty = "i64" } },
        .{ "cugel", .{ .float = false, .pred = "uge", .operand_ty = "i64" } },
    };
    for (table) |entry| {
        if (std.mem.eql(u8, entry[0], mnemonic)) return entry[1];
    }
    return null;
}

/// `add`/`sub`/`mul`/`div`/`rem`/`or`/`and`/`xor` — `div`/`rem` `ty`ye
/// göre imzalı-tamsayı/float ARASINDA AYRILIR (QBE bu ayrımı YAPMAZ, dst
/// tipinden ÇIKARIR; LLVM'de `sdiv`/`fdiv` AYRI opcode'lardır).
fn arithOpFor(mnemonic: []const u8, ty: QbeType) ?[]const u8 {
    const is_float = ty == .d;
    if (std.mem.eql(u8, mnemonic, "add")) return if (is_float) "fadd" else "add";
    if (std.mem.eql(u8, mnemonic, "sub")) return if (is_float) "fsub" else "sub";
    if (std.mem.eql(u8, mnemonic, "mul")) return if (is_float) "fmul" else "mul";
    if (std.mem.eql(u8, mnemonic, "div")) return if (is_float) "fdiv" else "sdiv";
    if (std.mem.eql(u8, mnemonic, "rem")) return if (is_float) "frem" else "srem";
    // v1.169.0: işaretsiz 64-bit `*` taşma denetimi (`emitMul64OverflowCheck`) `udiv` kullanır (önceden yalnızca QBE'de çalışıyordu).
    if (std.mem.eql(u8, mnemonic, "udiv")) return "udiv";
    if (std.mem.eql(u8, mnemonic, "urem")) return "urem";
    if (std.mem.eql(u8, mnemonic, "or")) return "or";
    if (std.mem.eql(u8, mnemonic, "and")) return "and";
    if (std.mem.eql(u8, mnemonic, "xor")) return "xor";
    // v3 sertleştirme yol haritası, madde 9 (bkz. nox-teknik-spesifikasyon.md
    // ilgili bölüm) — "derleyici fuzzing" TARAFINDAN bulunan GERÇEK bir
    // eksiklik: bitwise `<<`/`>>` (v3 madde 2, v1.109.0) `genCheckedShift`in
    // (expr.zig) ürettiği "shl"/"sar"/"shr" mnemoniklerini QBE tarafında
    // KULLANIYORDU, AMA bu ÜÇÜ BURADA HİÇ eşlenmemişti — `noxc build
    // --release` bitwise kaydırma İÇEREN HERHANGİ bir programı `error.
    // Unsupported` İLE reddediyordu (`&`/`|`/`^`/`~` zaten "and"/"or"/
    // "xor" ÜZERİNDEN ÇALIŞIYORDU, sadece kaydırma EKSİKTİ). QBE "shl"
    // MANTIKSAL sol kaydırmadır (işaretliliğe BAKMAZ) → LLVM `shl`; "sar"
    // ARİTMETİK sağ kaydırmadır (işaret-genişletmeli) → LLVM `ashr`;
    // "shr" MANTIKSAL sağ kaydırmadır (sıfır-genişletmeli) → LLVM `lshr`.
    // Kaydırma miktarı operandı (`b`) çağıran TARAFTA (`genCheckedShift`in
    // `try self.convert(r0, l0.qtype)`si) ZATEN `ty` İLE AYNI genişliğe
    // getirildiğinden, LLVM'in "her iki operand da AYNI tamsayı tipinde
    // olmalı" kısıtı BURADA otomatik SAĞLANIR.
    if (std.mem.eql(u8, mnemonic, "shl")) return "shl";
    if (std.mem.eql(u8, mnemonic, "sar")) return "ashr";
    if (std.mem.eql(u8, mnemonic, "shr")) return "lshr";
    return null;
}

pub fn qbeOp1(self: *Codegen, dst: []const u8, ty: QbeType, mnemonic: []const u8, a_raw: []const u8) CodegenError!void {
    const a = try renderOperand(self, a_raw);
    if (std.mem.eql(u8, mnemonic, "copy")) {
        if (ty == .d) {
            try self.out.writer.print("    {s} = fadd double {s}, 0.0\n", .{ dst, a });
        } else if (ty == .w) {
            // `w` hedefli `copy` BU projede YALNIZCA `l` (i64) kaynaktan
            // DARALTMA İçİn kullanılır (bkz. `expr.zig`nin `fromPayload`si
            // + `decorators.zig`nin `genReflectDecoratorIsHandler`i — İKİSİ
            // de QBE'nin "l->w copy = düşük 32 bit" idyomunu kullanır).
            // QBE'nin KENDİSİ İçİn bu GEÇERLİ (temps statik tipsiz), AMA
            // LLVM `add i32 <i64-değer>, 0` KABUL ETMEZ (operand tipi TAM
            // eşleşmeli) — doğru LLVM karşılığı AÇIK bir `trunc`tur.
            try self.out.writer.print("    {s} = trunc i64 {s} to i32\n", .{ dst, a });
        } else {
            try self.out.writer.print("    {s} = add {s} {s}, 0\n", .{ dst, llvmTypeName(ty), a });
        }
        return;
    }
    if (std.mem.eql(u8, mnemonic, "neg")) {
        if (ty == .d) {
            try self.out.writer.print("    {s} = fneg double {s}\n", .{ dst, a });
        } else {
            try self.out.writer.print("    {s} = sub {s} 0, {s}\n", .{ dst, llvmTypeName(ty), a });
        }
        return;
    }
    if (std.mem.eql(u8, mnemonic, "extuw")) {
        try self.out.writer.print("    {s} = zext i32 {s} to i64\n", .{ dst, a });
        return;
    }
    // v2.0 madde 4: `extsw` — `extuw`nin İMZALI karşılığı (kaynak ZATEN
    // TAM 32-bit, `extuw` GİBİ ayrı bir `trunc` GEREKMEZ) — `u32`/`i32`
    // sabit-genişlikli kind'lerin `.l`ye YÜKSELTİLMESİ İçİn (bkz. `expr.
    // zig`nin `widenFixedIntForPrint`/`emitCheckedFixedBin32`si).
    if (std.mem.eql(u8, mnemonic, "extsw")) {
        try self.out.writer.print("    {s} = sext i32 {s} to i64\n", .{ dst, a });
        return;
    }
    // v2.0 madde 4: `extub`/`extsb`/`extuh`/`extsh` — u8/i8/u16/i16'nın
    // taşma-kontrolü/sarma round-trip'i (bkz. `expr.zig`nin
    // `emitCheckedFixedBinNarrow`si) İçİn. QBE'nin AKSİNE (kaynak ZATEN
    // `w`-genişlikli bir SSA değeri, sadece düşük 8/16 bit ANLAMLI),
    // LLVM'in tip sistemi TAM eşleşme İSTEDİĞİNDEN ÖNCE `trunc`, SONRA
    // `zext`/`sext` gerekir — `ty` hedefin `w`(32) mi `l`(64) mi
    // OLDUĞUNU belirler.
    if (std.mem.eql(u8, mnemonic, "extub") or std.mem.eql(u8, mnemonic, "extsb") or std.mem.eql(u8, mnemonic, "extuh") or std.mem.eql(u8, mnemonic, "extsh")) {
        const narrow_bits: u8 = if (std.mem.eql(u8, mnemonic, "extub") or std.mem.eql(u8, mnemonic, "extsb")) 8 else 16;
        const is_signed = std.mem.eql(u8, mnemonic, "extsb") or std.mem.eql(u8, mnemonic, "extsh");
        const truncated = try self.newTemp();
        try self.out.writer.print("    {s} = trunc i32 {s} to i{d}\n", .{ truncated, a, narrow_bits });
        const dst_bits: u16 = if (ty == .l) 64 else 32;
        const ext_op: []const u8 = if (is_signed) "sext" else "zext";
        try self.out.writer.print("    {s} = {s} i{d} {s} to i{d}\n", .{ dst, ext_op, narrow_bits, truncated, dst_bits });
        return;
    }
    if (std.mem.eql(u8, mnemonic, "sltof")) {
        try self.out.writer.print("    {s} = sitofp i64 {s} to double\n", .{ dst, a });
        return;
    }
    if (std.mem.eql(u8, mnemonic, "ultof")) {
        try self.out.writer.print("    {s} = uitofp i64 {s} to double\n", .{ dst, a });
        return;
    }
    if (std.mem.eql(u8, mnemonic, "uwtof")) {
        try self.out.writer.print("    {s} = uitofp i32 {s} to double\n", .{ dst, a });
        return;
    }
    if (std.mem.eql(u8, mnemonic, "dtosi")) {
        try self.out.writer.print("    {s} = fptosi double {s} to i64\n", .{ dst, a });
        return;
    }
    if (std.mem.eql(u8, mnemonic, "cast")) {
        // `.d` hedef ⇒ kaynak i64 (fromPayload); aksi halde kaynak double
        // (toPayload) — bkz. expr.zig'in `toPayload`/`fromPayload`ı.
        if (ty == .d) {
            try self.out.writer.print("    {s} = bitcast i64 {s} to double\n", .{ dst, a });
        } else {
            try self.out.writer.print("    {s} = bitcast double {s} to i64\n", .{ dst, a });
        }
        return;
    }
    return error.Unsupported;
}

pub fn qbeOp2(self: *Codegen, dst: []const u8, ty: QbeType, mnemonic: []const u8, a_raw: []const u8, b_raw: []const u8) CodegenError!void {
    const a = try renderOperand(self, a_raw);
    const b = try renderOperand(self, b_raw);
    if (cmpSpecFor(mnemonic)) |spec| {
        const i1_reg = try self.newTemp();
        const cmp_kind: []const u8 = if (spec.float) "fcmp" else "icmp";
        try self.out.writer.print("    {s} = {s} {s} {s} {s}, {s}\n", .{ i1_reg, cmp_kind, spec.pred, spec.operand_ty, a, b });
        try self.out.writer.print("    {s} = zext i1 {s} to i32\n", .{ dst, i1_reg });
        return;
    }
    const op = arithOpFor(mnemonic, ty) orelse return error.Unsupported;
    try self.out.writer.print("    {s} = {s} {s} {s}, {s}\n", .{ dst, op, llvmTypeName(ty), a, b });
}

pub fn qbeOp2Imm(self: *Codegen, dst: []const u8, ty: QbeType, mnemonic: []const u8, a_raw: []const u8, imm: i64) CodegenError!void {
    const a = try renderOperand(self, a_raw);
    if (cmpSpecFor(mnemonic)) |spec| {
        const i1_reg = try self.newTemp();
        const cmp_kind: []const u8 = if (spec.float) "fcmp" else "icmp";
        try self.out.writer.print("    {s} = {s} {s} {s} {s}, {d}\n", .{ i1_reg, cmp_kind, spec.pred, spec.operand_ty, a, imm });
        try self.out.writer.print("    {s} = zext i1 {s} to i32\n", .{ dst, i1_reg });
        return;
    }
    const op = arithOpFor(mnemonic, ty) orelse return error.Unsupported;
    try self.out.writer.print("    {s} = {s} {s} {s}, {d}\n", .{ dst, op, llvmTypeName(ty), a, imm });
}

/// Faz LLVM.8 (bkz. `qbeAlloc`nin belge notu): `addr` KAYITLI bir
/// alloca-ptr (yani `qbeAlloc`nin DOĞRUDAN dst'i) İSE o `ptr`-tipli SSA
/// register'ı SIFIR ek instruction İLE DOĞRUDAN döner — bu, `alloca`nın
/// mem2reg TARAFINDAN terfi edilebilir KALMASININ tek koşuludur (SADECE
/// load/store kullanımı). KAYITLI DEĞİLSE (`addr` bir heap-tahsis
/// çağrısının/aritmetiğin sonucu YA DA `renderOperand` YOLUYLA
/// materyalize edilmiş bir Desen-B adresi), eski davranışa (`inttoptr`)
/// düşer.
fn resolveAddrPtr(self: *Codegen, addr: []const u8) CodegenError![]const u8 {
    if (self.llvm_alloca_ptrs.get(addr)) |ptr_reg| return ptr_reg;
    const ptr_reg = try self.newTemp();
    try self.out.writer.print("    {s} = inttoptr i64 {s} to ptr\n", .{ ptr_reg, addr });
    return ptr_reg;
}

/// Faz MN.1 (bkz. plan dosyası "LLVM-only atomic ARC"): `addr`deki `i64`
/// ARC refcount alanını GERÇEKTEN atomik olarak `imm` KADAR artırır,
/// İŞLEM-SONRASI (NEW) değeri döner — `qbe_emit.zig`nin AYNI-isimli
/// (ama atomik OLMAYAN, `--release` bayrağı OLMADAN QBE'nin ürettiği
/// binary'ler DEĞİŞMESİN diye) metoduyla AYNI dönüş SÖZLEŞMESİNİ
/// paylaşır — `ownership.zig`nin ÇAĞIRAN kodu (`emitInlineRetain`/
/// `emitInlinePredecrement`) İKİ backend arasında TAMAMEN AYNI kalır,
/// hangi backend'in AKTİF olduğunu HİÇ bilmesi GEREKMEZ (bkz. `qbeJnzL`
/// öncedeni, Faz LLVM.7).
///
/// Sıralama (memory ordering) KARARI: `acq_rel` (HEM `retain` HEM
/// `predecrement` İçin, tekdüze). Araştırmanın önerdiği DAHA UCUZ şema
/// (relaxed retain / release predecrement / SADECE sıfıra-düşme
/// dalında koşullu acquire fence) BİLİNÇLİ olarak BURADA UYGULANMADI —
/// bu şema, `should_free`i KONTROL EDİP `nox_rc_free_payload`/
/// `$ClassName_release`i ÇAĞIRAN (`ownership.zig`nin DIŞINDA, onlarca
/// site) HER `emitInlinePredecrement` ÇAĞRI SİTESİNE bir fence
/// eklenmesini GEREKTİRİRDİ — geniş bir alan yayılımı, İNCE bir
/// sıralama hatası riskiyle. `acq_rel` DAHA UCUZ olmasa DA KESİN doğru
/// VE TEK bir yerde (bu iki metot) UYGULANIYOR — M:N ardışık düzeni
/// UÇTAN UCA kanıtlandıktan SONRA, gelecekte DAR bir perf-optimizasyonu
/// olarak GÖZDEN GEÇİRİLEBİLİR (bkz. plan dosyası).
pub fn qbeAtomicAdd(self: *Codegen, addr: []const u8, imm: i64) CodegenError![]const u8 {
    const ptr_reg = try resolveAddrPtr(self, addr);
    const old = try self.newTemp();
    if (isWasm(self) and !isWasmThreads(self)) {
        // wasm32-wasi tek iş parçacıklıdır (atomics/threads yok): düz yükle-topla-sakla (bkz. runtime/alloc/arc.zig'in wasm kolu).
        try self.out.writer.print("    {s} = load i64, ptr {s}, align 8\n", .{ old, ptr_reg });
        const sum = try self.newTemp();
        try self.out.writer.print("    {s} = add i64 {s}, {d}\n", .{ sum, old, imm });
        try self.out.writer.print("    store i64 {s}, ptr {s}, align 8\n", .{ sum, ptr_reg });
        return sum;
    }
    try self.out.writer.print("    {s} = atomicrmw add ptr {s}, i64 {d} acq_rel\n", .{ old, ptr_reg, imm });
    const new = try self.newTemp();
    try self.out.writer.print("    {s} = add i64 {s}, {d}\n", .{ new, old, imm });
    return new;
}

/// `qbeAtomicAdd`nin AYNISI, `atomicrmw sub` İLE.
pub fn qbeAtomicSub(self: *Codegen, addr: []const u8, imm: i64) CodegenError![]const u8 {
    const ptr_reg = try resolveAddrPtr(self, addr);
    const old = try self.newTemp();
    if (isWasm(self) and !isWasmThreads(self)) {
        try self.out.writer.print("    {s} = load i64, ptr {s}, align 8\n", .{ old, ptr_reg });
        const diff = try self.newTemp();
        try self.out.writer.print("    {s} = sub i64 {s}, {d}\n", .{ diff, old, imm });
        try self.out.writer.print("    store i64 {s}, ptr {s}, align 8\n", .{ diff, ptr_reg });
        return diff;
    }
    try self.out.writer.print("    {s} = atomicrmw sub ptr {s}, i64 {d} acq_rel\n", .{ old, ptr_reg, imm });
    const new = try self.newTemp();
    try self.out.writer.print("    {s} = sub i64 {s}, {d}\n", .{ new, old, imm });
    return new;
}

/// `dst_ty != mem_ty` bu kod tabanında HİÇ GÖZLEMLENMEDİ (20/20 çağrı
/// sitesi eşleşiyor, bkz. plan doğrulaması) — GÖZLEMLENMEYEN bu durum
/// GÜVENLİ bir şekilde `error.Unsupported` ile REDDEDİLİR.
pub fn qbeLoad(self: *Codegen, dst: []const u8, dst_ty: QbeType, mem_ty: QbeType, addr: []const u8) CodegenError!void {
    if (dst_ty != mem_ty) return error.Unsupported;
    const ptr_reg = try resolveAddrPtr(self, addr);
    try self.out.writer.print("    {s} = load {s}, ptr {s}{s}\n", .{ dst, llvmTypeName(dst_ty), ptr_reg, tbaaSuffix(self) });
}

/// `Codegen.mem_tag`a göre `, !tbaa !N` eki (etiketsiz ise boş).
fn tbaaSuffix(self: *const Codegen) []const u8 {
    return switch (self.mem_tag) {
        .none => "",
        .list_len => ", !tbaa !1",
        .list_elem => ", !tbaa !2",
        .list_data => ", !tbaa !6",
    };
}

pub fn qbeLoadL(self: *Codegen, dst: []const u8, addr: []const u8) CodegenError!void {
    try qbeLoad(self, dst, .l, .l, addr);
}

/// Faz 9.0 F6: başlık sözcüğünün (SHARED/LOCK bitleri) ATOMİK gevşek (monotonic) yüklemesi — başka işçilerin atomik refcount/bayrak işlemleriyle yarışmaz ve derleyici yüklemeyi bayta daraltamaz (wasm tek iş parçacığında düz).
pub fn qbeLoadAtomicL(self: *Codegen, dst: []const u8, addr: []const u8) CodegenError!void {
    if (isWasm(self) and !isWasmThreads(self)) return qbeLoadL(self, dst, addr);
    const ptr_reg = try resolveAddrPtr(self, addr);
    try self.out.writer.print("    {s} = load atomic i64, ptr {s} monotonic, align 8\n", .{ dst, ptr_reg });
}

pub fn qbeStore(self: *Codegen, ty: QbeType, value_raw: []const u8, addr: []const u8) CodegenError!void {
    if (ty == .b or ty == .sb) return qbeStoreB(self, value_raw, addr);
    if (ty == .h or ty == .sh) return qbeStoreH(self, value_raw, addr);
    const value = try renderOperand(self, value_raw);
    const ptr_reg = try resolveAddrPtr(self, addr);
    try self.out.writer.print("    store {s} {s}, ptr {s}{s}\n", .{ llvmTypeName(ty), value, ptr_reg, tbaaSuffix(self) });
}

pub fn qbeStoreL(self: *Codegen, value: []const u8, addr: []const u8) CodegenError!void {
    try qbeStore(self, .l, value, addr);
}

/// Faz 9.0 F6: `qbeLoadAtomicL`in yazma ikizi (gevşek atomik; wasm tek iş parçacığında düz).
pub fn qbeStoreAtomicL(self: *Codegen, value: []const u8, addr: []const u8) CodegenError!void {
    if (isWasm(self) and !isWasmThreads(self)) return qbeStoreL(self, value, addr);
    const v = try renderOperand(self, value);
    const ptr_reg = try resolveAddrPtr(self, addr);
    try self.out.writer.print("    store atomic i64 {s}, ptr {s} monotonic, align 8\n", .{ v, ptr_reg });
}

pub fn qbeStoreImmL(self: *Codegen, imm: i64, addr: []const u8) CodegenError!void {
    const text = try std.fmt.allocPrint(self.allocator, "{d}", .{imm});
    try qbeStore(self, .l, text, addr);
}

/// QBE'nin `loadub`u (`w`ye SIFIR-genişleten TEK-bayt yükleme) — `genStrIndex`nin
/// ASCII-hızlı-yolu İçin (bkz. `qbe_emit.zig`nin AYNI eklentisinin belge
/// notu).
pub fn qbeLoadUB(self: *Codegen, dst: []const u8, addr: []const u8) CodegenError!void {
    const ptr_reg = try resolveAddrPtr(self, addr);
    const byte_reg = try self.newTemp();
    try self.out.writer.print("    {s} = load i8, ptr {s}{s}\n", .{ byte_reg, ptr_reg, tbaaSuffix(self) });
    try self.out.writer.print("    {s} = zext i8 {s} to i32\n", .{ dst, byte_reg });
}

/// QBE'nin `storeb`i (TEK bayt saklama, imzalı/imzasız FARK ETMEZ) —
/// `value_raw` HER ZAMAN `w`/i32-taşınan bir değer (register YA DA `0`
/// GİBİ bir literal) OLDUĞUNDAN önce `i8`e KIRPILIR (`trunc` bir sabit
/// İçin de GEÇERLİDİR).
pub fn qbeStoreB(self: *Codegen, value_raw: []const u8, addr: []const u8) CodegenError!void {
    const value = try renderOperand(self, value_raw);
    const ptr_reg = try resolveAddrPtr(self, addr);
    const byte_reg = try self.newTemp();
    try self.out.writer.print("    {s} = trunc i32 {s} to i8\n", .{ byte_reg, value });
    try self.out.writer.print("    store i8 {s}, ptr {s}{s}\n", .{ byte_reg, ptr_reg, tbaaSuffix(self) });
}

/// v2.0 madde 5: `qbeLoadUB`nin İMZALI karşılığı (`i8` alan okuma,
/// `@repr("C")`/`@packed` sınıf alanları İçin).
pub fn qbeLoadSB(self: *Codegen, dst: []const u8, addr: []const u8) CodegenError!void {
    const ptr_reg = try resolveAddrPtr(self, addr);
    const byte_reg = try self.newTemp();
    try self.out.writer.print("    {s} = load i8, ptr {s}{s}\n", .{ byte_reg, ptr_reg, tbaaSuffix(self) });
    try self.out.writer.print("    {s} = sext i8 {s} to i32\n", .{ dst, byte_reg });
}

/// v2.0 madde 5: `u16` alan okuma.
pub fn qbeLoadUH(self: *Codegen, dst: []const u8, addr: []const u8) CodegenError!void {
    const ptr_reg = try resolveAddrPtr(self, addr);
    const half_reg = try self.newTemp();
    try self.out.writer.print("    {s} = load i16, ptr {s}{s}\n", .{ half_reg, ptr_reg, tbaaSuffix(self) });
    try self.out.writer.print("    {s} = zext i16 {s} to i32\n", .{ dst, half_reg });
}

/// v2.0 madde 5: `i16` alan okuma.
pub fn qbeLoadSH(self: *Codegen, dst: []const u8, addr: []const u8) CodegenError!void {
    const ptr_reg = try resolveAddrPtr(self, addr);
    const half_reg = try self.newTemp();
    try self.out.writer.print("    {s} = load i16, ptr {s}{s}\n", .{ half_reg, ptr_reg, tbaaSuffix(self) });
    try self.out.writer.print("    {s} = sext i16 {s} to i32\n", .{ dst, half_reg });
}

/// v2.0 madde 5: `u16`/`i16` alan yazma (`qbeStoreB`nin yarım-kelime
/// karşılığı).
pub fn qbeStoreH(self: *Codegen, value_raw: []const u8, addr: []const u8) CodegenError!void {
    const value = try renderOperand(self, value_raw);
    const ptr_reg = try resolveAddrPtr(self, addr);
    const half_reg = try self.newTemp();
    try self.out.writer.print("    {s} = trunc i32 {s} to i16\n", .{ half_reg, value });
    try self.out.writer.print("    store i16 {s}, ptr {s}{s}\n", .{ half_reg, ptr_reg, tbaaSuffix(self) });
}

/// v2.0 madde 5: `@packed` bir sınıfın GENİŞ (u32/u64/int/float/pointer)
/// bir alanı, ÖNCESİNDE dar bir alan varsa hizasız bir adreste OLABİLİR.
/// LLVM'in optimize edicisi `load`/`store`in VARSAYILAN (tipin doğal)
/// hizalamasını GÜVENLE varsayabilir — bu YÜZDEN (QBE'nin AKSİNE, bkz.
/// `qbe_emit.zig`nin AYNI-isimli fonksiyonunun belge notu) BURADA
/// AÇIKÇA `align 1` GEREKİR, aksi halde GERÇEK bir yanlış-derleme
/// (miscompile) riski VAR (hizasız erişimin varsayılan hizalamayla
/// UB sayılması).
pub fn qbeLoadUnaligned(self: *Codegen, dst: []const u8, dst_ty: QbeType, mem_ty: QbeType, addr: []const u8) CodegenError!void {
    if (dst_ty != mem_ty) return error.Unsupported;
    const ptr_reg = try resolveAddrPtr(self, addr);
    try self.out.writer.print("    {s} = load {s}, ptr {s}, align 1\n", .{ dst, llvmTypeName(dst_ty), ptr_reg });
}

pub fn qbeStoreUnaligned(self: *Codegen, ty: QbeType, value_raw: []const u8, addr: []const u8) CodegenError!void {
    const value = try renderOperand(self, value_raw);
    const ptr_reg = try resolveAddrPtr(self, addr);
    try self.out.writer.print("    store {s} {s}, ptr {s}, align 1\n", .{ llvmTypeName(ty), value, ptr_reg });
}

/// v2.0 madde 7 (bkz. plan dosyası §3): `ptr_read_volatile`/`ptr_write_
/// volatile`nin LLVM-tarafı ilkelleri — `qbeLoadUnaligned`/
/// `qbeStoreUnaligned`in AYNISI (`align 1`, ÇÜNKÜ `ptr[T]`nin ÇALIŞMA-
/// zamanı adresi HİÇBİR ZAMAN statik hizalı KANITLANAMAZ), AMA EK olarak
/// `volatile` niteleyicisi taşır — LLVM'in optimize edicisi, `volatile`
/// OLMAYAN bir yüklemeyi/saklamayı (KULLANILMIYORSA/art arda AYNI adrese
/// yazılıyorsa) ÖZGÜRCE ELER/BİRLEŞTİRİR; `volatile` BUNU KOŞULSUZ
/// ENGELLER (bkz. `qbe_emit.zig`nin AYNI-isimli fonksiyonlarının belge
/// notu — QBE'de BÖYLE bir risk YOK, orası düz bir passthrough).
pub fn qbeLoadVolatile(self: *Codegen, dst: []const u8, dst_ty: QbeType, mem_ty: QbeType, addr: []const u8) CodegenError!void {
    if (dst_ty != mem_ty) return error.Unsupported;
    const ptr_reg = try resolveAddrPtr(self, addr);
    try self.out.writer.print("    {s} = load volatile {s}, ptr {s}, align 1\n", .{ dst, llvmTypeName(dst_ty), ptr_reg });
}

pub fn qbeStoreVolatile(self: *Codegen, ty: QbeType, value_raw: []const u8, addr: []const u8) CodegenError!void {
    const value = try renderOperand(self, value_raw);
    const ptr_reg = try resolveAddrPtr(self, addr);
    try self.out.writer.print("    store volatile {s} {s}, ptr {s}, align 1\n", .{ llvmTypeName(ty), value, ptr_reg });
}

pub fn qbeLoadUBVolatile(self: *Codegen, dst: []const u8, addr: []const u8) CodegenError!void {
    const ptr_reg = try resolveAddrPtr(self, addr);
    const byte_reg = try self.newTemp();
    try self.out.writer.print("    {s} = load volatile i8, ptr {s}\n", .{ byte_reg, ptr_reg });
    try self.out.writer.print("    {s} = zext i8 {s} to i32\n", .{ dst, byte_reg });
}

pub fn qbeLoadSBVolatile(self: *Codegen, dst: []const u8, addr: []const u8) CodegenError!void {
    const ptr_reg = try resolveAddrPtr(self, addr);
    const byte_reg = try self.newTemp();
    try self.out.writer.print("    {s} = load volatile i8, ptr {s}\n", .{ byte_reg, ptr_reg });
    try self.out.writer.print("    {s} = sext i8 {s} to i32\n", .{ dst, byte_reg });
}

pub fn qbeLoadUHVolatile(self: *Codegen, dst: []const u8, addr: []const u8) CodegenError!void {
    const ptr_reg = try resolveAddrPtr(self, addr);
    const half_reg = try self.newTemp();
    try self.out.writer.print("    {s} = load volatile i16, ptr {s}\n", .{ half_reg, ptr_reg });
    try self.out.writer.print("    {s} = zext i16 {s} to i32\n", .{ dst, half_reg });
}

pub fn qbeLoadSHVolatile(self: *Codegen, dst: []const u8, addr: []const u8) CodegenError!void {
    const ptr_reg = try resolveAddrPtr(self, addr);
    const half_reg = try self.newTemp();
    try self.out.writer.print("    {s} = load volatile i16, ptr {s}\n", .{ half_reg, ptr_reg });
    try self.out.writer.print("    {s} = sext i16 {s} to i32\n", .{ dst, half_reg });
}

pub fn qbeStoreBVolatile(self: *Codegen, value_raw: []const u8, addr: []const u8) CodegenError!void {
    const value = try renderOperand(self, value_raw);
    const ptr_reg = try resolveAddrPtr(self, addr);
    const byte_reg = try self.newTemp();
    try self.out.writer.print("    {s} = trunc i32 {s} to i8\n", .{ byte_reg, value });
    try self.out.writer.print("    store volatile i8 {s}, ptr {s}\n", .{ byte_reg, ptr_reg });
}

pub fn qbeStoreHVolatile(self: *Codegen, value_raw: []const u8, addr: []const u8) CodegenError!void {
    const value = try renderOperand(self, value_raw);
    const ptr_reg = try resolveAddrPtr(self, addr);
    const half_reg = try self.newTemp();
    try self.out.writer.print("    {s} = trunc i32 {s} to i16\n", .{ half_reg, value });
    try self.out.writer.print("    store volatile i16 {s}, ptr {s}\n", .{ half_reg, ptr_reg });
}

/// v2.0 madde 7 (bkz. plan dosyası §2): `memory_fence()` — LLVM'in KENDİ
/// `fence seq_cst`i (kapsam BELİRTİLMEMİŞ, TÜM iş parçacıkları): LLVM'in
/// backend'i BUNU hedefin GERÇEK donanım bariyerine (`mfence`/`dmb ish`/
/// `fence rw,rw`) ÇEVİRİR — bu YÜZDEN bir runtime ÇAĞRISI GEREKMEZ (QBE'nin
/// AKSİNE, bkz. `qbe_emit.zig`nin AYNI-isimli fonksiyonunun belge notu).
pub fn qbeMemoryFence(self: *Codegen) CodegenError!void {
    try self.out.writer.writeAll("    fence seq_cst\n");
}

/// v2.0 madde 7: `compiler_fence()` — Rust'ın `compiler_fence`/C11'in
/// `atomic_signal_fence`nin AYNI LLVM IR karşılığı: `syncscope("singlethread")`
/// optimize ediciyi BU noktanın ÖTESİNDE bellek erişimini yeniden-
/// sıralamaktan ALIKOYAR, AMA donanım bariyeri ÜRETMEZ (TEK iş parçacığı
/// kapsamı — `memory_fence`in AKSİNE).
pub fn qbeCompilerFence(self: *Codegen) CodegenError!void {
    try self.out.writer.writeAll("    fence syncscope(\"singlethread\") seq_cst\n");
}

/// QBE'nin `%dst =l alloc{4/8} {n}`i — dönüş HER ZAMAN bir `l` (i64)
/// "işaretçi-olarak-tamsayı" değeridir (bkz. modül üstü not). Faz LLVM.8
/// (bkz. plan dosyası "LLVM.8: qbeAlloc'nin mem2reg'i engelleyen ptrtoint
/// deseni"): `dst`, ARTIK bir LLVM SSA değeri OLARAK TANIMLANMAZ — `alloca`
/// SONUCU (`ptr_reg`) SADECE `self.llvm_alloca_ptrs`e (dst → ptr_reg)
/// KAYDEDİLİR. `qbeLoad`/`qbeStore`/vb. (`resolveAddrPtr` ÜZERİNDEN) bu
/// kaydı BULDUĞUNDA `ptr_reg`i SIFIR ek instruction İLE DOĞRUDAN kullanır;
/// `renderOperand` İSE `dst`nin bir DEĞER olarak (çağrı argümanı/başka bir
/// slota yazılan değer/aritmetik operandı) kaçtığı NADİR durumda TALEP
/// ÜZERİNE bir `ptrtoint` YAYAR. Bu, `alloca`nın SONUCUNUN (adresi bir
/// DEĞER olarak HİÇ kullanılmayan — Nox'taki EZİCİ ÇOĞUNLUK — sıradan
/// yerel değişkenler İçin) SADECE load/store'da kullanılmasını KORUYARAK
/// LLVM'in `mem2reg`/SROA geçişinin GERÇEKTEN register'a terfi
/// ettirebilmesini SAĞLAR (eskiden HER `alloca` `ptrtoint` İLE "kaçtığı"
/// İçin BU HİÇ mümkün DEĞİLDİ — bkz. plan dosyasının kök-neden analizi).
pub fn qbeAlloc(self: *Codegen, dst: []const u8, size: QbeAllocSize, n: usize) CodegenError!void {
    const ptr_reg = try self.newTemp();
    if (self.alloc_hoist_active) {
        const line = try std.fmt.allocPrint(self.allocator, "    {s} = alloca [{d} x i8], align {d}\n", .{ ptr_reg, n, @intFromEnum(size) });
        try self.hoisted_allocs.appendSlice(self.allocator, line);
    } else {
        try self.out.writer.print("    {s} = alloca [{d} x i8], align {d}\n", .{ ptr_reg, n, @intFromEnum(size) });
    }
    try self.llvm_alloca_ptrs.put(self.allocator, dst, ptr_reg);
}

/// İKİ bağımsız ham-metin sızıntısını render eden GENEL operand
/// dönüştürücü — HER `qbeX` metodunun TEXT alan operandı (dst/addr
/// HARİÇ) bunu ÇAĞIRMALIDIR:
///
/// 1. **`$sym`** (bir DEĞER operandı OLARAK — çağrı HEDEFİ OLARAK DEĞİL,
///    bkz. `qbeCall`): ör. `printf`e bir `$fmt_int` biçim-dizesi
///    sembolünü ARGÜMAN olarak geçirmek — sembolün ADRESİNİ `i64`e (bu
///    kod tabanının HER YERDE kullandığı "işaretçi-olarak-tamsayı"
///    temsiline) çeviren bir LLVM SABİT-İFADESİ üretir. `clang`e karşı
///    EMPİRİK doğrulandı (`ptrtoint_check.ll`).
/// 2. **`d_N`** (Faz LLVM.5, GERÇEK bir bulgu — `t1.nox` GİBİ EN basit
///    bir programda BİLE `core.nox`nin `JsonValue`si [`n: float` alanı]
///    ÜZERİNDEN tetiklenir): `expr.zig`nin `.float_lit` kolu (bkz. onun
///    belge notu, bulgu #6) float literallerini `Value.text`e QBE'nin
///    KENDİ `d_{d}` sözdizimiyle DOĞRUDAN gömer — bu metin `qbeOp1`/
///    `qbeOp2`/`qbeStore` GİBİ metotlara da (SADECE `qbeCall`nin
///    argümanlarına DEĞİL) bir operand OLARAK ULAŞABİLİR. LLVM'in double
///    sabitleri BİR ondalık NOKTASI gerektirdiğinden (`0` GEÇERSİZ, `0.0`
///    GEÇERLİ) `d_` ÖN-EKİ SIYRILIP, nokta YOKSA `.0` eklenir. **Bilinçli,
///    DAR kapsam:** bu SADECE operand RENDER noktasındaki bir metin
///    dönüşümüdür — float literal TEMSİLİNİN KENDİSİ (`expr.zig`)
///    DEĞİŞMEDİ, bu YÜZDEN float'ların GENEL desteği (aritmetik/
///    fonksiyon-imzaları/vb.) HÂLÂ Kapsam DIŞI kalır (bkz. plan dosyası).
fn renderOperand(self: *Codegen, text: []const u8) CodegenError![]const u8 {
    // Faz LLVM.8 (bkz. `qbeAlloc`nin belge notu, "Desen B"): `text`
    // KAYITLI bir alloca-ptr İSE, adresi bir DEĞER olarak (çağrı argümanı/
    // başka bir slota yazılan değer/aritmetik operandı) KULLANMAK ÜZERE
    // TALEP ÜZERİNE materyalize eder — `$sym`nin AKSİNE (link-zamanı
    // SABİTİ) bir alloca'nın adresi ÇALIŞMA-ZAMANI değeridir, bu YÜZDEN
    // bir SABİT-İFADE DEĞİL, GERÇEK bir `ptrtoint` INSTRUCTION'I yayılır.
    if (self.llvm_alloca_ptrs.get(text)) |ptr_reg| {
        const iv = try self.newTemp();
        try self.out.writer.print("    {s} = ptrtoint ptr {s} to i64\n", .{ iv, ptr_reg });
        return iv;
    }
    if (text.len > 0 and text[0] == '$') {
        // wasm32: yalnızca ADRESİ alınan (hiç çağrılmayan) bir çalışma zamanı sembolü için `declare` yoktur; tablodaki imzasıyla bir kez bildirilir
        // (örn. `TaskLocal` bırakma geri-çağrısı sarmalayıcıları). Çağrılan semboller `ensureDeclared`da zaten bildirilir; aynı ad ikinci kez bildirilmez.
        const sym = text[1..];
        if (wasmEntry(self, sym)) |e| {
            if (!self.llvm_declared_externs.contains(sym) and !self.functions.contains(sym)) {
                var params_buf: std.ArrayListUnmanaged(u8) = .empty;
                for (e.params, 0..) |cls, i| {
                    if (i != 0) try params_buf.appendSlice(self.allocator, ", ");
                    try params_buf.appendSlice(self.allocator, wasmClassType(cls));
                }
                const decl_line = try std.fmt.allocPrint(self.allocator, "declare {s} @{s}({s}) nounwind\n", .{ wasmClassType(e.ret), sym, params_buf.items });
                try self.llvm_pending_declares.append(self.allocator, .{ .name = sym, .line = decl_line });
                try self.llvm_declared_externs.put(self.allocator, sym, {});
            }
        }
        return std.fmt.allocPrint(self.allocator, "ptrtoint (ptr @{s} to i64)", .{sym});
    }
    if (text.len > 2 and text[0] == 'd' and text[1] == '_') {
        const num = text[2..];
        if (std.mem.indexOfScalar(u8, num, '.') == null) {
            return std.fmt.allocPrint(self.allocator, "{s}.0", .{num});
        }
        return num;
    }
    return text;
}

/// wasm32 hedefi mi? (`--target wasm32-wasi`; üçlü `wasm32-` ile başlar.)
pub fn isWasm(self: *const Codegen) bool {
    return std.mem.startsWith(u8, self.llvm_triple, "wasm32");
}

/// `wasm32-wasi-threads` (ADR-015): paylaşımlı bellek + atomikler; ARC gerçek `atomicrmw`, M:N havuzu açık.
pub fn isWasmThreads(self: *const Codegen) bool {
    return std.mem.endsWith(u8, self.llvm_triple, "-threads");
}

/// `wasm32-freestanding` (üçlü `wasm32-unknown-unknown`): WASI/libc yok, host `nox_host` import'larıdır (ADR-013).
pub fn isWasmFreestanding(self: *const Codegen) bool {
    return std.mem.eql(u8, self.llvm_triple, "wasm32-unknown-unknown") or std.mem.eql(u8, self.llvm_triple, "wasm32-unknown-unknown-threads");
}

/// libc sembolleri (wasi-libc, 32-bit): Nox'un `calls.zig`/`print` kodunun doğrudan çağırdıkları. Runtime'ın `export fn` tablosunda yoktur.
const libc_abi = std.StaticStringMap(wasm_abi.Entry).initComptime(.{
    .{ "printf", wasm_abi.Entry{ .params = "P", .ret = 'W' } },
    .{ "strcmp", wasm_abi.Entry{ .params = "PP", .ret = 'W' } },
});

/// wasm32'de `$name` çağrısının GERÇEK (32-bit işaretçili) imzası; native hedeflerde ve tabloda olmayan sembollerde `null` (çağrı noktası tipleri aynen kullanılır).
fn wasmEntry(self: *const Codegen, name: []const u8) ?wasm_abi.Entry {
    if (!isWasm(self)) return null;
    return wasm_abi.table.get(name) orelse libc_abi.get(name);
}

fn wasmClassType(cls: u8) []const u8 {
    return switch (cls) {
        'P', 'U', 'W' => "i32",
        'L' => "i64",
        'D' => "double",
        'F' => "float",
        else => "void",
    };
}

/// Bir argümanı çağrılanın gerçek wasm32 sınıfına uyarlar: `i64 -> i32` kırpma (işaretçi/usize/32-bit), `i32 -> i64` işaretli genişletme.
/// Dönüş: `"<tip> <değer>"` metni. Ek komutlar çağrı satırından ÖNCE yazılır (bkz. `qbeCall`in Faz LLVM.8 notu).
fn wasmArgText(self: *Codegen, cls: u8, ty: QbeType, rendered: []const u8) CodegenError![]const u8 {
    const want = wasmClassType(cls);
    const have = llvmTypeName(ty);
    if (std.mem.eql(u8, want, have)) return std.fmt.allocPrint(self.allocator, "{s} {s}", .{ want, rendered });
    if (std.mem.eql(u8, want, "i32") and std.mem.eql(u8, have, "i64")) {
        const t = try self.newTemp();
        try self.out.writer.print("    {s} = trunc i64 {s} to i32\n", .{ t, rendered });
        return std.fmt.allocPrint(self.allocator, "i32 {s}", .{t});
    }
    if (std.mem.eql(u8, want, "i64") and std.mem.eql(u8, have, "i32")) {
        const t = try self.newTemp();
        try self.out.writer.print("    {s} = sext i32 {s} to i64\n", .{ t, rendered });
        return std.fmt.allocPrint(self.allocator, "i64 {s}", .{t});
    }
    return std.fmt.allocPrint(self.allocator, "{s} {s}", .{ have, rendered });
}

/// `self.functions`de (BU modülün KENDİSİNİN `define` edeceği üst-düzey
/// Nox fonksiyonları) KAYITLI OLMAYAN, HENÜZ declare EDİLMEMİŞ direkt-
/// sembol çağrıları İçin BİR `declare` üretip `llvm_pending_declares`e
/// biriktirir (bkz. modül üstü not, declare+define ÇAKIŞIR).
fn ensureDeclared(self: *Codegen, name: []const u8, ret_str: []const u8, fixed_args: []const QbeArg, variadic_site: bool) CodegenError!void {
    if (self.llvm_declared_externs.contains(name)) return;
    // v2.2.130: `printf` C'de her zaman değişken argümanlıdır — bildirim ilk çağrı yerinin (düz ya da değişken) biçimine bağlı kalmasın
    // (aynı modülde iki biçim de çağrılır; bildirim artık işlevlerin üretim sırasından bağımsız ve selfhost codegen'le aynıdır).
    const variadic = variadic_site or std.mem.eql(u8, name, "printf");
    var params_buf: std.ArrayListUnmanaged(u8) = .empty;
    const entry = wasmEntry(self, name);
    const use_entry = if (entry) |e| e.params.len == fixed_args.len else false;
    for (fixed_args, 0..) |arg, i| {
        if (i != 0) try params_buf.appendSlice(self.allocator, ", ");
        try params_buf.appendSlice(self.allocator, if (use_entry) wasmClassType(entry.?.params[i]) else llvmTypeName(arg.ty));
    }
    if (variadic) {
        if (fixed_args.len != 0) try params_buf.appendSlice(self.allocator, ", ");
        try params_buf.appendSlice(self.allocator, "...");
    }
    const real_ret = if (use_entry) wasmClassType(entry.?.ret) else ret_str;
    const decl_line = try std.fmt.allocPrint(self.allocator, "declare {s} @{s}({s}) nounwind\n", .{ real_ret, name, params_buf.items });
    try self.llvm_pending_declares.append(self.allocator, .{ .name = name, .line = decl_line });
    try self.llvm_declared_externs.put(self.allocator, name, {});
}

/// `func_text` bir `$sembol` İSE (direkt çağrı) `"@sembol"` metnini
/// döner; AKSİ HALDE (dolaylı çağrı — `func_text` bir `i64`-taşınan
/// fonksiyon işaretçisi) `inttoptr` İLE `ptr`a çevirip o geçici kaydı
/// döner. `clang`e karşı EMPİRİK doğrulandı (`loadstore_indirect_check.
/// ll`): LLVM 21'in opak-işaretçi modu dolaylı çağrı sitesinde AYRI bir
/// fonksiyon-tipi GEREKTİRMİYOR.
fn resolveCallee(self: *Codegen, func_text: []const u8) CodegenError![]const u8 {
    if (func_text.len > 0 and func_text[0] == '$') {
        return std.fmt.allocPrint(self.allocator, "@{s}", .{func_text[1..]});
    }
    const ptr_reg = try self.newTemp();
    try self.out.writer.print("    {s} = inttoptr i64 {s} to ptr\n", .{ ptr_reg, func_text });
    return ptr_reg;
}

/// Çağrı sonucunu (`entry.ret` sınıfında gerçek wasm32 tipi) Nox'un `dst.ty`sine geri genişletir. `dst` yoksa sonuç atılır.
fn wasmCallLine(self: *Codegen, dst: ?QbeCallDst, entry: wasm_abi.Entry, callee_text: []const u8, args_text: []const u8, fixed_types: ?[]const u8) CodegenError!void {
    const real_ret = wasmClassType(entry.ret);
    const sig = if (fixed_types) |ft| try std.fmt.allocPrint(self.allocator, "{s} ({s}, ...) ", .{ real_ret, ft }) else try std.fmt.allocPrint(self.allocator, "{s} ", .{real_ret});
    if (dst == null or std.mem.eql(u8, real_ret, "void")) {
        if (std.mem.eql(u8, real_ret, "void")) {
            try self.out.writer.print("    call {s}{s}({s})\n", .{ sig, callee_text, args_text });
        } else {
            const t = try self.newTemp();
            try self.out.writer.print("    {s} = call {s}{s}({s})\n", .{ t, sig, callee_text, args_text });
        }
        return;
    }
    const d = dst.?;
    const want = llvmTypeName(d.ty);
    if (std.mem.eql(u8, want, real_ret)) {
        try self.out.writer.print("    {s} = call {s}{s}({s})\n", .{ d.name, sig, callee_text, args_text });
        return;
    }
    const raw = try self.newTemp();
    try self.out.writer.print("    {s} = call {s}{s}({s})\n", .{ raw, sig, callee_text, args_text });
    if (std.mem.eql(u8, real_ret, "i32") and std.mem.eql(u8, want, "i64")) {
        try self.out.writer.print("    {s} = zext i32 {s} to i64\n", .{ d.name, raw });
    } else if (std.mem.eql(u8, real_ret, "i64") and std.mem.eql(u8, want, "i32")) {
        try self.out.writer.print("    {s} = trunc i64 {s} to i32\n", .{ d.name, raw });
    } else {
        return error.Unsupported;
    }
}

pub fn qbeCall(self: *Codegen, dst: ?QbeCallDst, func_text: []const u8, args: []const QbeArg) CodegenError!void {
    // wasm32'de variadic `printf` imzası `(i32, i32)`dir (ikinci parametre vararg arabelleği): değişken argümansız çağrılar da variadic imzayla yazılmalı.
    if (isWasm(self) and std.mem.eql(u8, func_text, "$printf")) return qbeCallVariadic(self, dst, func_text, args, &.{});
    if (func_text.len > 0 and func_text[0] == '$') {
        const ret_str = if (dst) |d| llvmTypeName(d.ty) else "void";
        try ensureDeclared(self, func_text[1..], ret_str, args, false);
    }
    const callee_text = try resolveCallee(self, func_text);

    // wasm32: çalışma zamanı sembollerinin gerçek 32-bit işaretçili imzasına uyarla.
    const entry: ?wasm_abi.Entry = if (func_text.len > 0 and func_text[0] == '$') wasmEntry(self, func_text[1..]) else null;
    const adapt = if (entry) |e| e.params.len == args.len else false;

    // Faz LLVM.8 (bkz. `qbeAlloc`nin belge notu): argümanlar `call ...(`
    // AÇILIŞ satırı YAZILMADAN ÖNCE render EDİLİR — `renderOperand`nin
    // Desen-B "talep üzerine materyalize" dalı (`self.out.writer`e AYRI
    // bir `ptrtoint` INSTRUCTION'I yazabilir) çağrı satırı ZATEN yarım
    // yazılmışKEN çalışırsa, o instruction'ın metni çağrı satırının
    // ORTASINA SIZAR (GEÇERSİZ LLVM IR — `lowlevel_arena` fixture'ında
    // GERÇEKTEN gözlemlenip DÜZELTİLDİ).
    var args_buf: std.ArrayListUnmanaged(u8) = .empty;
    for (args, 0..) |arg, i| {
        if (i != 0) try args_buf.appendSlice(self.allocator, ", ");
        const rendered = try renderOperand(self, arg.text);
        if (adapt) {
            try args_buf.appendSlice(self.allocator, try wasmArgText(self, entry.?.params[i], arg.ty, rendered));
        } else {
            try args_buf.appendSlice(self.allocator, llvmTypeName(arg.ty));
            try args_buf.append(self.allocator, ' ');
            try args_buf.appendSlice(self.allocator, rendered);
        }
    }

    if (adapt) return wasmCallLine(self, dst, entry.?, callee_text, args_buf.items, null);
    if (dst) |d| {
        try self.out.writer.print("    {s} = call {s} {s}({s})\n", .{ d.name, llvmTypeName(d.ty), callee_text, args_buf.items });
    } else {
        try self.out.writer.print("    call void {s}({s})\n", .{ callee_text, args_buf.items });
    }
}

/// `qbeCall`in variadic (`...`) versiyonu — `genPrint`/`genPrintFragment`nin
/// `printf`e yaptığı çağrılar İçin. LLVM'de variadic çağrılar `call`
/// SİTESİNDE TAM fonksiyon-tipini (`(sabit_tipler, ...)`) İSTER — `clang`e
/// karşı EMPİRİK doğrulandı (`ptrtoint_check.ll`).
pub fn qbeCallVariadic(self: *Codegen, dst: ?QbeCallDst, func_text: []const u8, fixed: []const QbeArg, variadic: []const QbeArg) CodegenError!void {
    const ret_str = if (dst) |d| llvmTypeName(d.ty) else "void";
    if (func_text.len > 0 and func_text[0] == '$') {
        try ensureDeclared(self, func_text[1..], ret_str, fixed, true);
    }
    const callee_text = try resolveCallee(self, func_text);
    const entry: ?wasm_abi.Entry = if (func_text.len > 0 and func_text[0] == '$') wasmEntry(self, func_text[1..]) else null;
    const adapt = if (entry) |e| e.params.len == fixed.len else false;

    var fixed_types_buf: std.ArrayListUnmanaged(u8) = .empty;
    for (fixed, 0..) |arg, i| {
        if (i != 0) try fixed_types_buf.appendSlice(self.allocator, ", ");
        try fixed_types_buf.appendSlice(self.allocator, if (adapt) wasmClassType(entry.?.params[i]) else llvmTypeName(arg.ty));
    }

    // Faz LLVM.8 (bkz. `qbeCall`nin AYNI belge notu): argümanlar `call
    // (...) ...(` AÇILIŞ satırı YAZILMADAN ÖNCE render EDİLİR.
    var args_buf: std.ArrayListUnmanaged(u8) = .empty;
    var first = true;
    for (fixed, 0..) |arg, i| {
        if (!first) try args_buf.appendSlice(self.allocator, ", ");
        first = false;
        const rendered = try renderOperand(self, arg.text);
        if (adapt) {
            try args_buf.appendSlice(self.allocator, try wasmArgText(self, entry.?.params[i], arg.ty, rendered));
        } else {
            try args_buf.appendSlice(self.allocator, llvmTypeName(arg.ty));
            try args_buf.append(self.allocator, ' ');
            try args_buf.appendSlice(self.allocator, rendered);
        }
    }
    for (variadic) |arg| {
        if (!first) try args_buf.appendSlice(self.allocator, ", ");
        first = false;
        const rendered = try renderOperand(self, arg.text);
        try args_buf.appendSlice(self.allocator, llvmTypeName(arg.ty));
        try args_buf.append(self.allocator, ' ');
        try args_buf.appendSlice(self.allocator, rendered);
    }

    if (adapt) return wasmCallLine(self, dst, entry.?, callee_text, args_buf.items, fixed_types_buf.items);
    if (dst) |d| {
        try self.out.writer.print("    {s} = call {s} ({s}, ...) {s}({s})\n", .{ d.name, ret_str, fixed_types_buf.items, callee_text, args_buf.items });
    } else {
        try self.out.writer.print("    call void ({s}, ...) {s}({s})\n", .{ fixed_types_buf.items, callee_text, args_buf.items });
    }
}

/// Bulundu (Faz LLVM.5, `t1.nox` GİBİ EN basit bir programda BİLE
/// tetiklenen GERÇEK bir hata): `current_ret_qtype`nin (bulgu #5, Faz
/// LLVM.2) "HER fonksiyon-girişinde ayarlanır" varsayımı YANLIŞTI —
/// `registration.zig`nin `genFunction`/`genMethod`/`genMain`ı BUNU
/// KENDİLERİ ayarlıyor, AMA `layout.zig`nin sentetik yardımcıları
/// (`genClassEq`/`genClassRelease`/`genClassTrace`/`genClassGcFree`/
/// dispatch fonksiyonları) HİÇ ayarlamıyor — QBE'nin `ret`i TİP
/// GEREKTİRMEDİĞİNDEN bu ONLARIN İçin ÖNEMSİZDİ. Sonuç: bu yardımcıların
/// `qbeRet`i eski/varsayılan `.none`u (`ret void 1` GİBİ GEÇERSİZ LLVM
/// üretiyordu) kullanıyordu. Düzeltme: `qbeFuncHeaderStart`nin KENDİSİ
/// `current_ret_qtype`i AYARLAR — TEK, kapsayıcı doğruluk kaynağı (ZATEN
/// doğru ayarlayan `genFunction` GİBİ çağıranlar İçin bu AYNI değerle
/// YİNELENEN, zararsız bir atama).
pub fn qbeFuncHeaderStart(self: *Codegen, ret_ty: ?QbeType, name_text: []const u8) CodegenError!void {
    // Faz LLVM.8: `self.llvm_alloca_ptrs`i (bkz. `qbeAlloc`nin belge notu)
    // temizle — `temp_counter` (29 AYRI sitede, 8 sibling dosyada dağınık
    // olarak sıfırlanıyor) İLE AYNI "her fonksiyon-benzeri codegen girişi"
    // noktasıdır (`qbeFuncHeaderStart` HER BİRİNDE TAM OLARAK BİR KEZ
    // çağrılıyor) — bu TEK satır TÜM harici sıfırlama sitelerini kapsar,
    // çapraz-fonksiyon `%tN` çakışmasını (bir SONRAKİ fonksiyonun %t5'inin
    // YANLIŞLIKLA ÖNCEKİ fonksiyonun alloca-ptr'ına eşlenmesi) önler.
    self.llvm_alloca_ptrs.clearRetainingCapacity();
    self.current_ret_qtype = ret_ty orelse .none;
    const name = llGlobalRef(name_text);
    // Bulundu (Faz LLVM.5): `self.llvm_defined_syms`e KAYIT — `qbeCall`nin
    // `declare`-takibinin (bkz. `Codegen.llvm_pending_declares`nin belge
    // notu) `generateModule`nin SONUNDAKİ flush'ının TEK doğruluk kaynağı.
    try self.llvm_defined_syms.put(self.allocator, name, {});
    const rt_name = if (ret_ty) |rt| llvmTypeName(rt) else "void";
    try self.out.writer.print("define {s} @{s}(", .{ rt_name, name });
}

pub fn qbeFuncParam(self: *Codegen, ty: QbeType, text: []const u8, first: bool) CodegenError!void {
    if (!first) try self.out.writer.writeAll(", ");
    try self.out.writer.print("{s} {s}", .{ llvmTypeName(ty), text });
}

/// QBE'nin `") {\n@start\n"`i — LLVM'de blok etiketleri sigilsiz TANIMLANIR
/// (bkz. modül üstü not), bu YÜZDEN `start:` (`%start` DEĞİL). Giriş bloğu
/// HENÜZ terminatör ALMADIĞINDAN `llvm_block_open = true`.
pub fn qbeFuncHeaderEnd(self: *Codegen) CodegenError!void {
    try self.out.writer.writeAll(") nounwind {\nstart:\n");
    self.llvm_block_open = true;
    self.alloc_insert_pos = self.out.writer.end;
    self.hoisted_allocs.clearRetainingCapacity();
    self.alloc_hoist_active = true;
}

pub fn qbeRaw(self: *Codegen, comptime fmt: []const u8, args: anytype) CodegenError!void {
    _ = self;
    _ = fmt;
    _ = args;
    return error.Unsupported;
}

pub fn qbeRawAll(self: *Codegen, text: []const u8) CodegenError!void {
    _ = self;
    _ = text;
    return error.Unsupported;
}
