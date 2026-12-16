//! Nox derleyicisi (QBE codegen) VE çalışma zamanı (`noxrt.o`) ARASINDA
//! PAYLAŞILAN ABI/bellek-düzeni sabitleri — P1.2'nin TEK doğruluk kaynağı.
//!
//! **Neden bu dosya var:** `compiler/codegen_qbe/` bu sabitlere göre HAM
//! bayt ofsetleri İÇEREN QBE IR yayınlar (ör. `sub ptr, 8` — ARC refcount
//! başlığına erişim); `runtime/` (AYRI bir Zig modülü, `noxrt.o`ya derlenip
//! HER derlenmiş Nox programına bağlanır) bu AYNI düzenleri, bazı düşük
//! seviye yardımcı fonksiyonlarda (ör. `list[T]`in ham bayt düzenini elle
//! üreten `nox_strings_split_raw`/`buildPtrList`/`nox_dict_keys` gibi)
//! BAĞIMSIZ olarak YENİDEN üretir. İKİ TARAF da AYRI Zig modülleri
//! olduğundan (derleyici `nox_mod`, çalışma zamanı `noxrt_mod` — `build.zig`
//! içinde birbirinden BAĞIMSIZ), ÖNCEDEN bu sayılar HER İKİ tarafta da
//! bağımsız birer literal olarak tekrarlanıyordu — biri değişip DİĞERİ
//! GÜNCELLENMEZSE bellek bozulmasına yol açacak SESSİZ bir sürüklenme
//! riskiydi. Bu dosya, İKİ tarafın da `@import("abi_layout")` İLE
//! erişebileceği ÜÇÜNCÜ, bağımsız bir modül (`build.zig`de HEM `nox_mod`
//! HEM `noxrt_mod`a import olarak verilir) — HİÇBİR ŞEY import ETMEZ (ne
//! `std`, ne AST), yalnızca saf sayısal sabitler taşır.
//!
//! `compiler/codegen_qbe/types.zig` bu sabitleri AYNI adlarla RE-EXPORT
//! eder (15 codegen alt modülünün HİÇBİRİ değişmeden kalsın diye — hepsi
//! zaten `types.X` üzerinden erişiyordu). `runtime/`de `arc.zig`/
//! `cycle_detector.zig`/`stdlib_shims/*.zig`/`collections/dict.zig`
//! doğrudan `@import("abi_layout")` ile tüketir.

// ---- ARC (Katman 2) refcount başlığı ----

/// Her ARC nesnesinin payload'ından (kullanıcı kodunun gördüğü işaretçi)
/// HEMEN ÖNCE taşıdığı görünmez refcount alanının bayt boyutu. Runtime
/// tarafında `runtime/alloc/arc.zig`nin `nox_rc_alloc`/`nox_rc_retain`/
/// `nox_rc_predecrement`/`nox_rc_release`/`nox_rc_free_payload`si VE
/// `runtime/alloc/cycle_detector.zig`nin `refcountOf`u BUNA dayanır;
/// derleyici tarafında codegen'in inline retain/predecrement'i
/// (`ownership.zig`, `sub ptr, 8`) VE string-literal payload ofseti
/// (`expr.zig`nin `emitStringLiteral`ı, `add sym, 8`) BUNA dayanır.
pub const ARC_HEADER_SIZE: usize = 8;

/// Pinned string literal hilesi (1<<30): derleyicinin `.data $strN`
/// bölümündeki her string literalinin refcount alanına yazdığı başlangıç
/// değeri — `nox_rc_predecrement` pratikte HİÇBİR gerçekçi programda bu
/// değere ulaşamaz, bu yüzden statik string literalleri hiçbir zaman
/// serbest bırakılmaya çalışılmaz.
pub const PINNED_REFCOUNT: i64 = 1 << 30; // 1073741824

// ---- `str` başlığı: { refcount: i64 @-8 (ARC_HEADER_SIZE), packed: i64 @0, baytlar @8...NUL } ----

/// `str`nin KENDİ (ARC refcount başlığından SONRA, `list[T]`nin `len`/`cap`
/// başlığıyla AYNI KATMANLAMA deseni) ek başlığı — TEK bir paketlenmiş
/// `i64`: alt `STR_LENGTH_BITS` bit HAM BAYT uzunluğu, üst 2 bit ascii-
/// durumu (`STR_ASCII_*`). `list[T]`nin AKSİNE (`list_ptr == payload_ptr`,
/// elemanlar `LIST_HEADER_SIZE`den SONRA başlar), `str_ptr` bu paketlenmiş
/// alanın KENDİSİNİ DEĞİL, HEMEN ARDINDAKİ baytları gösterir (`str_ptr =
/// arc_payload_ptr + STR_HEADER_SIZE`) — BU KASITLI: `str_ptr` HÂLÂ
/// GEÇERLİ, NUL-sonlandırılmış bir C bayt dizisine işaret eder, `extern
/// def` geçişinin "zaten sıfır-sonlandırılmış, dönüşüm YOK" varsayımı
/// KORUNUR. Runtime tarafında `runtime/str.zig`nin TÜM str-üreten
/// fonksiyonları (`nox_str_concat`/`nox_int_to_str`/`nox_str_char_at`/vb.)
/// VE `nox_str_release`/`free_now` (`arc_ptr = str_ptr - STR_HEADER_SIZE`
/// hesaplayıp GENEL `arc.*` fonksiyonlarını BUNUN üzerinde çağırır)
/// BUNA dayanır; derleyici tarafında `expr.zig`nin `emitStringLiteral`ı
/// VE string-literal `.data $strN` yayını (`codegen.zig`) BUNA dayanır.
pub const STR_HEADER_SIZE: usize = 8;

/// Paketlenmiş `str` başlık alanının alt kaç biti HAM BAYT uzunluğuna
/// ayrılmış — kalan üst 2 bit `STR_ASCII_*` durumuna. 61 bit, pratikte
/// ulaşılamayacak kadar büyük bir üst sınır (2^61 bayt) sağlar.
pub const STR_LENGTH_BITS: u6 = 52;
pub const STR_LENGTH_MASK: u64 = (1 << STR_LENGTH_BITS) - 1;
/// v1.142.17: `nox_str_append` (yerinde büyüyen `s = s + x`) için KAPASİTE üssü: bit 52-60
/// (9 bit; yalnızca 0..63 kullanılır). 0 = "kapasite = tam boyut" (TÜM mevcut tahsis yolları);
/// ≠0 = blok yükü (`STR_HEADER_SIZE + bayt + NUL` dahil) TAM OLARAK `1 << cap_exp` bayttır ve
/// serbest bırakma BU boyutla yapılmalıdır (`strPayloadSize`). Uzunluk 52 bite (4 PB) indi.
pub const STR_CAP_SHIFT: u6 = 52;
pub const STR_CAP_MASK: u64 = ((1 << 9) - 1) << STR_CAP_SHIFT;
pub const STR_ASCII_SHIFT: u6 = 61;

/// ASCII-durumu ÜÇ değerli (iki bit): henüz ÇÖZÜMLENMEMİŞ (`UNKNOWN` —
/// yapıcı fonksiyon ascii-liği SIFIR maliyetle BİLEMEDİĞİNDE, ör. keyfi
/// baytlardan `dupeToNoxStr` İLE kopyalama), KESİN ascii, KESİN ascii-
/// DEĞİL. `runtime/str.zig`nin `nox_str_ensure_ascii`si `UNKNOWN`ı BİR
/// KEZ çözüp SONUCU bu alana YAZARAK önbellekler (bkz. onun belge notu —
/// bu yazma ATOMİK OLMAK ZORUNDA DEĞİLDİR, Nox'un ARC nesneleri ASLA
/// gerçek paralel erişime açılmaz, `runtime/alloc/asap.zig`nin
/// `arc_owner_pool` belge notuna bkz.).
pub const STR_ASCII_UNKNOWN: u64 = 0;
pub const STR_ASCII_TRUE: u64 = 1;
pub const STR_ASCII_FALSE: u64 = 2;
/// v2.2.153: dördüncü (önceden kullanılmayan) değer — KESİN ascii-DEĞİL **ve** geçerli UTF-8 olduğu
/// doğrulanmış. Yalnızca `runtime/str.zig` yazar ve okur (doğrulamayı yinelememek ve büyük dizelerin
/// seyrek codepoint indeksini `RuntimeState`te güvenle eşlemek için; bkz. `str.zig` `utf8Info`).
/// Derleyicinin satır içi okuması (`(h >> 61) & 3 == STR_ASCII_TRUE`) bunu doğru biçimde
/// "ascii değil" görür; `str.zig`nin `strAsciiState`i dışarıya `STR_ASCII_FALSE` olarak verir.
/// Derleyici bu değeri ASLA yayınlamaz (literaller TRUE/FALSE taşır).
pub const STR_ASCII_FALSE_UTF8: u64 = 3;

/// `runtime/str.zig` VE derleyicinin `emitStringLiteral`ı (derleme
/// ZAMANINDA bir literal İçin) TARAFINDAN PAYLAŞILAN, TEK bir paketleme
/// noktası — iki taraf ayrı ayrı bit-aritmetiği TEKRARLAMAZ.
pub fn packStrHeader(byte_len: u64, ascii_state: u64) i64 {
    return @bitCast((byte_len & STR_LENGTH_MASK) | (ascii_state << STR_ASCII_SHIFT));
}

pub fn unpackStrLength(packed_header: i64) u64 {
    const bits: u64 = @bitCast(packed_header);
    return bits & STR_LENGTH_MASK;
}

pub fn packStrHeaderCap(byte_len: u64, ascii_state: u64, cap_exp: u64) i64 {
    return @bitCast((byte_len & STR_LENGTH_MASK) | ((cap_exp << STR_CAP_SHIFT) & STR_CAP_MASK) | (ascii_state << STR_ASCII_SHIFT));
}

pub fn unpackStrCapExp(packed_header: i64) u64 {
    const bits: u64 = @bitCast(packed_header);
    return (bits & STR_CAP_MASK) >> STR_CAP_SHIFT;
}

/// `nox_rc_alloc`a verilmiş (ARC başlığı HARİÇ) blok yükü boyutu: kapasite üssü varsa `1 << cap_exp`,
/// yoksa tam boyut (`STR_HEADER_SIZE + bayt + NUL`). Serbest bırakma HER ZAMAN bunu kullanmalıdır.
pub fn strPayloadSize(packed_header: i64) usize {
    const e = unpackStrCapExp(packed_header);
    if (e != 0) return @as(usize, 1) << @intCast(e);
    return STR_HEADER_SIZE + @as(usize, @intCast(unpackStrLength(packed_header))) + 1;
}

pub fn unpackStrAsciiState(packed_header: i64) u64 {
    const bits: u64 = @bitCast(packed_header);
    return bits >> STR_ASCII_SHIFT;
}

// ---- `list[T]` başlığı: { len: i64 @0, cap: i64 @8, data: ptr @16, satır içi elemanlar @24... } ----
//
// v2.2.43 (liste handle yeniden tasarımı, dogfood D1.2): bir `list[T]`nin BAŞLIK adresi (ARC payload'ı) listenin ÖMRÜ boyunca HİÇ
// DEĞİŞMEZ; elemanlar `data` göstericisinin işaret ettiği tamponda durur. `data` başlangıçta başlığın HEMEN ARDINDAKİ satır içi
// tamponu (`payload + LIST_INLINE_OFF`) gösterir (literal/comprehension/`split` gibi değişmeyen listeler TEK tahsisle kalır);
// `append` kapasiteyi aşınca elemanlar AYRI bir tampona taşınır, yalnızca `data`/`cap` güncellenir. Böylece `ys = xs; xs.append(v)`
// büyümede de her takma ad (alias) aynı başlığı — dolayısıyla büyümüş listeyi — görür (Python anlamı).
//
// Ayrı tampon düzeni: `[stash: i64][elemanlar...]`, `data = tampon + LIST_BUF_STASH`. `stash` = listenin SATIR İÇİ kapasitesi: başlık bloğunun
// boyutu (`LIST_HEADER_SIZE + inline_cap*esz`, havuz sınıfı/serbest bırakma için) büyümeden sonra `cap`ten çıkarılamayacağından orada saklanır.

/// Başlık alanlarının bayt ofsetleri (ARC payload'ına göre).
pub const LIST_LEN_OFF: usize = 0;
pub const LIST_CAP_OFF: usize = 8;
pub const LIST_DATA_OFF: usize = 16;
/// Satır içi tamponun ofseti (== başlık bayt boyutu).
pub const LIST_INLINE_OFF: usize = 24;

/// `list[T]`nin (ARC payload'ının KENDİSİ) başlık bayt boyutu (`len`+`cap`+`data`). Çalışma zamanında elle liste üreten her yer
/// (`json`/`strings`/`path`/`fs`/`dict`... kabukları) bunu `listInit` ile kullanır; ELLE ofset hesabı YAPILMAZ.
pub const LIST_HEADER_SIZE: usize = LIST_INLINE_OFF;

/// Ayrı büyüme tamponunun başındaki "satır içi kapasite" kaydının bayt boyutu.
pub const LIST_BUF_STASH: usize = 8;

/// v2.9.14 (FD2.2): `array[T, N]` (sabit uzunluklu liste) işareti. Dizinin elemanları HER ZAMAN ayrı tampondadır ve `cap == len`dir;
/// tamponun `stash` sözcüğünün üst iki biti `01`dir (`stash >> 62 == 1`; satır içi kapasite alt bitlerde). Satır içi listelerde `data - 8`
/// başlığın `data` alanıdır (bir işaretçi: kullanıcı alanında üst bitler `00`, çekirdek yarısında `11`) — bu yüzden `listIsFixed` her listede
/// tek okuma ile güvenlidir. Uzunluk değiştiren işlemler bu işarette `ValueError` verir (derleyici denetimi; çalışma zamanı büyümede durur).
pub const LIST_FIXED_SHIFT: u6 = 62;
pub const LIST_FIXED_TAG: u64 = 1;
pub const LIST_STASH_CAP_MASK: u64 = (@as(u64, 1) << 62) - 1;

pub inline fn listIsFixed(p: [*]const u8) bool {
    const d = listData(p);
    const s: u64 = @as(*align(1) const u64, @ptrCast(d - LIST_BUF_STASH)).*;
    return (s >> LIST_FIXED_SHIFT) == LIST_FIXED_TAG;
}

/// `p`nin (liste payload'ı) `data` göstericisini okur. Not: wasm32'de işaretçi 4 bayttır ama `data` yuvası HER hedefte 8 bayttır (`u64`).
pub inline fn listData(p: [*]const u8) [*]u8 {
    const v: u64 = @as(*align(1) const u64, @ptrCast(p + LIST_DATA_OFF)).*;
    return @ptrFromInt(@as(usize, @intCast(v)));
}

pub inline fn listSetData(p: [*]u8, d: [*]u8) void {
    @as(*align(1) u64, @ptrCast(p + LIST_DATA_OFF)).* = @as(u64, @intFromPtr(d));
}

pub inline fn listLen(p: [*]const u8) usize {
    return @intCast(@as(*align(1) const i64, @ptrCast(p + LIST_LEN_OFF)).*);
}

pub inline fn listCap(p: [*]const u8) usize {
    return @intCast(@as(*align(1) const i64, @ptrCast(p + LIST_CAP_OFF)).*);
}

pub inline fn listSetLen(p: [*]u8, n: usize) void {
    @as(*align(1) i64, @ptrCast(p + LIST_LEN_OFF)).* = @intCast(n);
}

pub inline fn listSetCap(p: [*]u8, n: usize) void {
    @as(*align(1) i64, @ptrCast(p + LIST_CAP_OFF)).* = @intCast(n);
}

/// Taze (`LIST_HEADER_SIZE + cap*esz` baytlık, `nox_rc_alloc` ile ayrılmış) bir liste bloğunun başlığını kurar: `data` satır içi tamponu gösterir.
pub inline fn listInit(p: [*]u8, len: usize, cap: usize) void {
    listSetLen(p, len);
    listSetCap(p, cap);
    listSetData(p, p + LIST_INLINE_OFF);
}

/// Liste hâlâ satır içi tamponunu mu kullanıyor (hiç büyümemiş)?
pub inline fn listIsInline(p: [*]const u8) bool {
    return @intFromPtr(listData(p)) == @intFromPtr(p + LIST_INLINE_OFF);
}

// ---- Sınıf örneği düzeni (ARC payload'ından SONRA) ----

/// Sınıf örneğinin (refcount başlığından SONRA) ilk `TAG_SIZE` baytındaki
/// tip etiketi — çalışma zamanında `except ClassName:` eşleştirmesi İçin
/// (bkz. `runtime/alloc/cycle_detector.zig`nin `readTag`ı, derleyici
/// tarafında `exceptions.zig`nin except-dispatch'i).
pub const TAG_SIZE: usize = 8;

// ---- v2.9.24 (F7.1 3a): sınıf tanımlayıcısı ----
// Etiket, sınıfın tanımlayıcı kaydının ADRESİDİR (derleyicinin `$__noxcls_<Ad>` verisi; ayrı derlenen birimlerde aynı sınıf aynı
// kimliği taşır). Kayıt 8 baytlık kelimelerdir (wasm32'de adres düşük 32 bitte): iz sürme, gc_free, release işlevi (yoksa 0), sınıf adı
// (NUL sonlu C dizesi), ebeveyn sayısı, ardından ebeveyn tanımlayıcıları (taban, sonra mixin'ler). Etiket 0 = sınıf değil.
pub const CLS_DESC_TRACE_OFF: usize = 0;
pub const CLS_DESC_GC_FREE_OFF: usize = 8;
pub const CLS_DESC_RELEASE_OFF: usize = 16;
pub const CLS_DESC_NAME_OFF: usize = 24;
pub const CLS_DESC_NPARENTS_OFF: usize = 32;
pub const CLS_DESC_PARENTS_OFF: usize = 40;
/// `nox_class_is_a`nın ebeveyn yürüyüşünde en çok derinlik (döngüsel/bozuk tanımlayıcıya karşı).
pub const CLS_DESC_MAX_DEPTH: usize = 64;

/// Her sınıf alanı, GERÇEK genişliğinden (QBE `w`/4 bayt DAHİL) bağımsız
/// olarak TAM 8 bayt yuva kaplar — `registration.zig`nin `registerClass`ı
/// alan ofsetlerini `TAG_SIZE + index * FIELD_SLOT_SIZE` İLE hesaplar.
pub const FIELD_SLOT_SIZE: usize = 8;

/// Faz 7 (tekli kalıtım): kalıtıma KATILAN (taban YA DA türetilen) her
/// sınıfın örneğine `TAG_SIZE`den HEMEN SONRA, alanlardan ÖNCE eklenen
/// EK bir 8 baytlık yuva — bu sınıfın (somut, çalışma-zamanı) vtable veri
/// bloğuna (`$ClassName_vtable`, `layout.zig`) İŞARET EDER. Kalıtıma HİÇ
/// KATILMAYAN (v1 Nox kodunun BÜYÜK ÇOĞUNLUĞU) sınıflar bu yuvaya SAHİP
/// DEĞİLDİR — alanları HÂLÂ doğrudan `TAG_SIZE`den başlar (BİREBİR ÖNCEKİ
/// düzen, SIFIR performans/boyut regresyonu). `TAG_SIZE` İLE
/// KARIŞTIRILMAMALI: TAG HER ZAMAN VARDIR (çalışma-zamanı tip etiketi,
/// `except`/döngü-çözücü İçin), vtable-işaretçisi İSE SADECE kalıtım
/// KULLANILDIĞINDA vardır — İKİSİ AYRI ABI gerçekleridir (`CLOSURE_
/// RELEASE_FN_PTR_OFFSET`in modül-üstü notundaki AYNI "sayısal çakışma
/// ≠ aynı anlam" uyarısı burada da geçerli).
pub const VTABLE_PTR_SIZE: usize = 8;

// ---- Closure heap bloğu: { fn_ptr: l @0, release_fn_ptr: l @8, yakalananlar @16+ } ----

/// Closure heap bloğunun başlık bayt boyutu — `fn_ptr` + `release_fn_ptr`,
/// HER İKİSİ de 8 bayt. Yakalanan değerler bu ofsetten İTİBAREN sırayla
/// yerleştirilir.
pub const CLOSURE_HEADER_SIZE: usize = 16;

/// Closure bloğunun İKİNCİ header alanının (release fonksiyon işaretçisi)
/// ofseti — `ARC_HEADER_SIZE` İLE SAYISAL olarak ÇAKIŞIR ama TAMAMEN AYRI
/// bir ABI gerçeğidir (bir closure'ın İÇ düzeni, refcount başlığı DEĞİL) —
/// bilinçli olarak AYRI adlandırılır ki biri değişirse diğeri SESSİZCE
/// bozulmasın. `runtime/alloc/defer_stack.zig`nin `nox_defer_stack_run_all`ı
/// bu ofseti `header[1]` (bir `[*]?*anyopaque` dizisi üzerinden, dolaylı
/// olarak) okur.
pub const CLOSURE_RELEASE_FN_PTR_OFFSET: usize = 8;

// ---- Döngü-çözücü trace-buffer'ı: { len: i64 @0, çocuk ptr'leri @8... } ----
// (Derleyici tarafı: `layout.zig`nin `genClassTrace`/`genTraceDispatch`si;
// çalışma zamanı tarafı: `cycle_detector.zig`nin `traceChildren`i.) Bu İKİ
// alan da `ARC_HEADER_SIZE` İLE SAYISAL olarak ÇAKIŞIR (ikisi de tek bir
// `i64` yuvası) ama AYRI bir ABI gerçeğidir — sınıf/liste/closure'ın KENDİ
// heap bloğu DEĞİL, `nox_trace_dispatch`in DÖNDÜRDÜĞÜ GEÇİCİ bir arabellek.

/// Trace-buffer'ın uzunluk ön-eki bayt boyutu (kaç çocuk işaretçisi olduğu).
pub const TRACE_BUF_LEN_SIZE: usize = 8;
/// Trace-buffer'daki HER çocuk işaretçi yuvasının bayt boyutu.
pub const TRACE_BUF_SLOT_SIZE: usize = 8;

/// v2.1.81 (TODO 3.5.3 tur 2): "sıcak blok" — `RuntimeState`in (Zig serbest düzenli) KENDİ alan sırasından BAĞIMSIZ, derleyicinin
/// satır içi okuyabileceği sabit yerleşim. Çalışma zamanı bağlamı tahsis edilirken `rt` işaretçisinin HEMEN ÖNCESİNDEKİ
/// `RT_HOT_SIZE` bayt bu bloğa ayrılır (`rt - RT_HOT_SIZE` ... `rt`). Alanlar (rt'ye göre bayt ofseti):
/// bekleyen istisna işaretçisi `rt - 64`, istisna satırı `rt - 56`, "fiber hiç etkinleşti mi" baytı `rt - 48`.
/// Yalnızca 64-bit yerel hedeflerde derleyici tarafından satır içi okunur (wasm/freestanding eski `nox_exception_pending` çağrısını kullanır).
pub const RT_HOT_SIZE: usize = 64;
pub const RT_HOT_PENDING_BACK: usize = 64;
pub const RT_HOT_FIBER_FLAG_BACK: usize = 48;
/// 2.3 madde 5.3: `int` anahtar karması için satır içi okunan tohum (`rt - 40`, u64). 0 = henüz ilklenmedi (derleyici o zaman `nox_hash_int` ile ilklenmesini tetikler). Çalışma zamanı tohumu hiçbir zaman 0 üretmez.
pub const RT_HOT_HASH_SEED_BACK: usize = 40;
/// B1/I4 (2.3): satır içi sınıf tahsisi/serbest bırakması için sıcak blok alanları. `rt - 32`: slot 0 havuz serbest-liste satırının (`classes[N]`, 8 baytlık `?*PoolNode` dizisi; düğümün `next`i ofset 0) adresi;
/// `rt - 24`: sıfırdan farklıysa satır içi yol AÇIK; 0 ise KAPALI (Debug, havuz/işçi etkin, `nox.mem.stats`/`NOX_RC_STATS` açık ya da bu alanı bilmeyen eski çalışma zamanı nesnesi: fail-closed). Havuz sınıf boyutları `16 << idx` (idx < `POOL_NUM_CLASSES`).
pub const RT_HOT_POOL_ROW_BACK: usize = 32;
pub const RT_HOT_FAST_OFF_BACK: usize = 24;
pub const POOL_NUM_CLASSES: usize = 10;
/// Faz 9.0 F1: ARC başlık sözcüğünün (8 bayt, `payload - 8`) paylaşım bitleri. Düşük 32 bit refcount, 32-57 döngü çözücü yuvası, 60-61 renk, 62 tamponlu.
/// `SHARED`: nesne birden çok görevden erişilebilir (yayımlandı; yapışkan). `LOCK`: nesne başına döndürme kilidi (yalnız `SHARED` nesnelerde kullanılır).
pub const HDR_SHARED_BIT: u64 = @as(u64, 1) << 58;
pub const HDR_LOCK_BIT: u64 = @as(u64, 1) << 59;

/// `pending_exception_line` alanının `rt`ye göre geri ofseti (`rt - 56`).
pub const RT_HOT_LINE_BACK: usize = 56;

/// Dict (runtime/collections/dict.zig) alan konumları — `d.contains(k)`/`d[k]`/`d[k] = v` son-arama önbelleği isabetinin satır içi üretimi için (v2.2.24). `entries` dilimi:
/// işaretçi @DICT_ENTRIES_OFF, uzunluk @+8. `Entry` = `{ key: i64, value: i64 }`. `dict.zig` bu değerleri `comptime` ile doğrular.
pub const DICT_ENTRIES_OFF: usize = 0;
pub const DICT_LAST_IDX_OFF: usize = 56;
pub const DICT_SHARED_OFF: usize = 106;
/// C5 (v2.2.207): `int` anahtarlı `d[k]`/`k in d` için Nox kod üreteci indeks tablosunu satır içi yoklar (yalnız paylaşılmayan, indeksi kurulmuş sözlük):
/// `index.slots` dilimi (işaretçi @DICT_INDEX_SLOTS_OFF, uzunluk @+8; slot = `etiket << 32 | indeks + 1`) ve `index_built` baytı.
pub const DICT_INDEX_SLOTS_OFF: usize = 24;
pub const DICT_INDEX_BUILT_OFF: usize = 105;
pub const DICT_ENTRY_SIZE: usize = 16;
pub const DICT_ENTRY_VALUE_OFF: usize = 8;

/// Aşama 7.1 (v2.2.211): runtime yapıt sözleşmesi damgası. Bu dosyanın kaynak baytlarının FNV-1a 64 özetidir; çalışma zamanı kökleri
/// (`runtime/lib.zig`, `runtime/lib_freestanding.zig`) `nox_rt_abi_stamp` adıyla `ABI_STAMP` dizesini nesneye gömer. Derleyici (Zig
/// `compiler/main.zig` ve Nox `selfhost/build.nox`) bağlamadan önce runtime nesnesinde `ABI_STAMP_PREFIX` ile başlayan damgayı arar;
/// damga yoksa ya da özet farklıysa açık hata verir (sessizce yanlış runtime bağlanmaz). Bu dosyadaki her değişiklik damgayı değiştirir.
pub const ABI_STAMP_PREFIX = "NOXRT-ABI:";
pub const ABI_HASH: u64 = blk: {
    @setEvalBranchQuota(400_000);
    const src = @embedFile("abi_layout.zig");
    var h: u64 = 0xcbf29ce484222325;
    for (src) |c| {
        h ^= c;
        h *%= 0x100000001b3;
    }
    break :blk h;
};
pub const ABI_HASH_HEX: [16]u8 = blk: {
    const digits = "0123456789abcdef";
    var out: [16]u8 = undefined;
    for (0..16) |i| out[i] = digits[@as(usize, @intCast((ABI_HASH >> @intCast(60 - 4 * i)) & 0xf))];
    break :blk out;
};
pub const ABI_STAMP: *const [ABI_STAMP_PREFIX.len + 16:0]u8 = ABI_STAMP_PREFIX ++ ABI_HASH_HEX;
