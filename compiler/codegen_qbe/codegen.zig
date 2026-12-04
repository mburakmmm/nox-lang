//! Nox QBE IR codegen — AGENTS.md §7 adım 4.
//!
//! **Kapsam (bu geçiş):** değer tipleri (`int`/`float`/`bool`/`None`) + iki
//! heap tipi (`str`, `list[T]`, yalnızca `T` bir değer tipiyken) + sınıflar.
//!
//! **`str` neden hep tahsissiz:** v0.1 grameri hiçbir string ÜRETEN işlem
//! (birleştirme, biçimlendirme, okuma) içermiyor — tek kaynak string
//! LİTERALLERİdir. Her `str` değeri statik salt-okunur veriye (QBE `data`)
//! işaret eder; hiçbir zaman tahsis edilmez, hiçbir zaman serbest bırakılmaz.
//!
//! **`list[T]` ve sınıflar — ödünç alma (borrow) + referans sayımı:**
//! Her ikisi de `runtime/alloc/arc.zig`'in görünmez refcount başlığıyla
//! tahsis edilir (refcount 1 ile başlar). Kural seti:
//!   - Bir fonksiyona/metoda PARAMETRE olarak ya da bir çağrıya ARGÜMAN
//!     olarak ya da bir metod çağrısının ALICISI olarak geçmek yalnızca bir
//!     "ödünç"tür — refcount'u ETKİLEMEZ (çağrı senkron, çağrılan referansı
//!     kalıcı olarak saklamıyorsa hiçbir sayaç değişikliği gerekmez).
//!   - Bir değeri BAŞKA BİR İSME atamak (`y = x` / `y: T = x`, `x` zaten
//!     izlenen bir heap bağlamıysa) bir `nox_rc_retain` üretir — iki bağımsız
//!     "sahip" artık aynı nesneyi paylaşıyor.
//!   - Bir yerel değişkeni (parametre DEĞİL) `return` etmek özel bir işlem
//!     GEREKTİRMEZ: bu fonksiyonun kapsam-sonu temizliği zaten `return`'da
//!     atlanıyor (aşağıdaki bilinen sınırlamaya bakın), bu da net bir
//!     "taşıma" (sıfır maliyetli sahiplik devri) ile sonuçlanır.
//!   - Yerel (parametre olmayan) her heap bağlamı, kapsam sonunda (ya da
//!     yeniden atama/tanımlamada, önce) tam olarak bir `nox_rc_release` alır.
//!     Sıfıra inen refcount gerçek belleği serbest bırakır; inmeyen (başka
//!     bir yerde retain edilmiş) yalnızca sayacı azaltır.
//!   - Parametreler HİÇBİR ZAMAN release edilmez (ödünç alınmıştır); yeniden
//!     atanırlarsa bile (bilinçli, muhafazakâr bir sınırlama — bkz. aşağı).
//!
//! **Sınıflar:** Alanlar yalnızca `__init__` gövdesindeki `self.<ad> = <ifade>`
//! atamalarından çıkarılır ve yalnızca doğrudan bir parametre ya da bir
//! literal olabilirler (bkz. `inferFieldType`) — bu, checker'ın (Faz 2) tam
//! ifade tipi çıkarımını burada yeniden uygulamadan gerçekçi/yaygın deseni
//! (`self.x = x`) kapsayan bilinçli bir kapsam sınırlamasıdır. Alan tipleri
//! değer tipleri, `str` ya da (Faz 9'dan beri) BAŞKA BİR SINIF olabilir;
//! `list[T]` alanı henüz desteklenmiyor.
//!
//! **İç içe sınıf tipli alanlar ve özyinelemeli release (Faz 9):** bir sınıf
//! alanı başka bir sınıf tipinde olabilir (ör. `Car.engine: Engine`), AMA
//! yalnızca DAHA ÖNCE kaydedilmiş bir sınıfa referans verebilir —
//! `resolveType`/`registerClass`'ın tek geçişli, sıralı doğası (bir sınıf
//! kendi `__init__`'i işlenirken henüz `self.classes`'a eklenmemiştir) bunu
//! doğal olarak dayatır. Bu, ÖZ-REFERANSI (`class Node: self.next: Node`) ve
//! İLERİ-REFERANSLI karşılıklı döngüleri (`A`nın bir `B` alanı VE `B`nin bir
//! `A` alanı olması) derleme zamanında imkansız kılar — yani bu fazda hiçbir
//! referans DÖNGÜSÜ kurulamaz, bu yüzden Katman 3 (döngü çözücü) hâlâ
//! gerekmiyor. Her sınıf için üretilen `$ClassName_release` (bkz.
//! `genClassRelease`), refcount'u azaltıp (`nox_rc_predecrement`) sıfıra
//! düştüğünde ÖNCE sınıf tipli her alanı (varsa, null değilse) özyinelemeli
//! olarak serbest bırakır, SONRA belleği gerçekten serbest bırakır
//! (`nox_rc_free_payload`) — çalışma zamanının (`arc.zig`) aksine bu, derleme
//! zamanında bilinen alan düzenini kullanabilir. Bir alanın üzerine yeniden
//! yazmak (`self.attr = ...`) önce YENİ değeri (takma ad ise) retain eder,
//! SONRA eski değeri (varsa) serbest bırakır — sıra, eskiyle yeni AYNI nesne
//! olduğunda (`self.attr = self.attr`) bile doğru çalışır. Taze inşa edilen
//! bir örneğin alanları, `__init__` çalışmadan ÖNCE sıfırlanır (bkz.
//! `genConstruct`) — aksi halde ilk atamada "eskiyi serbest bırak" mantığı
//! çöp bir işaretçiyi release etmeye çalışırdı.
//!
//! **Ödünç alma artık her zaman zaman-uyumsuz DEĞİL — "geçici" (temporary)
//! değerler için istisna:** parametre geçişi hâlâ bir ödünçtür, ama bir
//! callee artık parametreyi (Faz 9'dan beri) bir ALANA ya da yeni bir yerele
//! atayarak KALICI hale getirebilir. Çağıranın bir ÇAĞRI/LİSTE-LİTERALİ
//! sonucunu (`.call`/`.list_lit` — TAZE, hiçbir bağımsız sahibi olmayan bir
//! değer, bkz. `isTemporaryExpr`) argüman/alıcı olarak geçirdiği durumlarda,
//! çağrı DÖNDÜKTEN SONRA bu değer serbest bırakılır (`releaseTemporaryArgs`/
//! `releaseIfTemporary`) — callee onu retain ettiyse (kalıcı kıldıysa) bu,
//! refcount'u doğru şekilde 1'e indirir; etmediyse zaten 1 olan refcount'u
//! 0'a indirip gerçekten serbest bırakır. AYNI mekanizma bir alan
//! okumasının/indekslemenin TABANI (`genFieldRead`/`genIndex`, ör.
//! `make_car(i).engine`) ve tamamen dolaylanmış bir deyim (`expr_stmt`) için
//! de geçerlidir. Simetrik olarak, `return`, KENDİ münhasır yerel
//! bağlamasını (parametre DEĞİL) döndürüyorsa hâlâ retain GEREKTİRMEZ (sıfır
//! maliyetli taşıma), ama bir PARAMETREYİ olduğu gibi (`return p`) ya da bir
//! ALAN OKUMASINI (`return self.attr`) döndürüyorsa retain GEREKİR (bkz.
//! `returnNeedsRetain`) — bu, "passthrough" fonksiyonları (ör.
//! `def identity(p): return p`, ya da bir alanı dışarı veren bir metod) bile
//! yukarıdaki çağıran-taraf telafi release'iyle birlikte güvenli kılar.
//!
//! **Erken `return` artık güvenli (Faz 7'de düzeltildi):** her `return`,
//! gerçek `ret`ten hemen önce dönen değerin KENDİ bağlaması HARİÇ tüm heap
//! tipli yerelleri serbest bırakır (`releaseAllLocalsExcept`) — böylece aynı
//! kapsamdaki başka bir heap yerel artık sızmaz. `finally` blokları da her
//! çıkış yolunda (normal tamamlanma, `return`, yakalanmamış istisna) satır
//! içi üretilerek çalıştırılır (`drainFinally`/`finally_stack`) — Python'daki
//! gibi, QBE'de paylaşılan bir "unwind" hedefi olmadan (İlke #3).
//!
//! **Hata yayılımı (`raise`/`try`/`except`/`finally`, AGENTS.md §9):** QBE
//! hiçbir zaman unwind tablosu üretmediği için, her kullanıcı fonksiyonu/
//! metodu/kurucu çağrısından hemen sonra derleyici örtük bir "bekleyen
//! istisna var mı?" kontrolü (`emitExceptionCheck`) üretir — Zig'in error
//! union'larına benzer bir örtük hata-döndürme zinciri. Sınıf örnekleri artık
//! (refcount başlığından sonra) çalışma zamanında bir tip etiketi taşır;
//! `except ClassName:` eşleşmesi bu etiketin doğrudan (tam/isim bazlı,
//! kalıtım olmadığı için hiyerarşik DEĞİL) karşılaştırılmasıyla yapılır.
//! `main`'den yakalanmamış bir istisna sessizce başarıyla bitmiş gibi
//! davranmaz — `nox_unhandled_exception` bir hata mesajı basıp sıfırdan
//! farklı bir kodla sonlanır.
//!
//! **Çalışma zamanı bağlamı (`rt`):** İlke #6 gereği, her Nox fonksiyonu
//! (main hariç) gizli bir ilk parametre olarak `%rt` alır ve bunu ihtiyaç
//! duyan her çağrıya açıkça taşır — bu bir "gizli global" değildir.
//!
//! **`lowlevel` bloğu (Katman 4, Faz 8, AGENTS.md §8):** İlke #2 gereği bu
//! yalnızca tahsis STRATEJİSİNİ değiştirir, tip sistemini DEĞİL — gövde
//! `checker.zig`'de tamamen normal kurallarla denetlenir. Blok girişinde
//! `nox_arena_create` çağrılır (sonucu `arena_stack`'e itilir); bu blok
//! içinde inşa edilen her `list[T]`/sınıf örneği (bkz. `currentArena`,
//! `genConstruct`/`genListLit`) ARC yerine bu arenadan (`nox_arena_alloc`)
//! tahsis edilir — hiçbir bireysel `nox_rc_retain`/`nox_rc_release` ASLA
//! çağrılmaz (arena belleğinde refcount başlığı yoktur; bir retain/release
//! bitişik belleği bozardı). Blok normal tamamlandığında arena TEK SEFERDE
//! yıkılır (`nox_arena_destroy`); her erken çıkışta (`return`, yakalanmamış
//! istisna) `drainArenas` aynı işi `drainFinally` ile aynı "her çıkışta satır
//! içi yıkım" desenini izleyerek yapar.
//!
//! **Kaçış engelleme — bilinçli olarak GENİŞ bir kural:** arena-lık
//! (`.arena`), bir fonksiyonun statik imzasının bir parçası DEĞİLDİR —
//! yalnızca belirli bir ÇAĞRI YERİNDEKİ belirli bir DEĞERİN özelliğidir ve
//! fonksiyon sınırını asla aşmaz (bir parametrenin `VarInfo.arena`'sı çağıran
//! ne geçirirse geçirsin her zaman `false`'dur). Bu yüzden ADAY olarak daha
//! dar bir kural ("yalnızca dönüş/`self.alan=` gibi GERÇEKTEN kaçıran
//! kullanımları engelle") YETERSİZDİR: bir arena değerini bir fonksiyona
//! argüman/alıcı olarak geçirmek güvenli GÖRÜNÜR (çağrı senkron, "ödünç"),
//! ama çağrılan gövde bu parametreyi `return`/bir alana atama yoluyla kaçırırsa
//! (arena-lığından HABERSİZ olarak, çünkü bu bilgi imzada yok) çağıran taraf
//! sonucu normal bir ARC değeriymiş gibi retain/release edip refcount başlığı
//! OLMAYAN belleği bozar. Ara-yordamsal (interprocedural) analiz olmadan bunu
//! ayırt edemeyiz; bu yüzden `checkNoLowlevelEscape` KASITLI olarak geniş bir
//! kural uygular: bir `lowlevel` bloğunun içinde lexical olarak bulunulduğu
//! SÜRECE (`in_lowlevel_depth > 0`) ya da değer zaten `.arena` işaretliyken,
//! heap tipli hiçbir değer bir çağrıya ARGÜMAN, bir metod çağrısının ALICISI
//! olamaz, `return` edilemez ya da başka bir isme takma ad olamaz. Bu, aksi
//! halde güvenli olan bazı desenleri (ör. arena bir nesnenin bir metodunu
//! çağırmak) da engeller — ama basit ve SAĞLAMDIR; v0.1 için doğru ödünleşim.
//!
//! **Kapsam:** `lowlevel` içinde tanımlanan adlar bloktan SONRA kapsam dışına
//! alınır (bkz. `checker.zig`, `.lowlevel_stmt` — önce/sonra anlık görüntü
//! farkıyla scope'tan çıkarılır), çünkü arena blok çıkışında yıkılır; aksi
//! halde bloktan sonraki bir kullanım kullanım-sonrası-serbest-bırakma olurdu.
//!
//! **Bilinen sınırlama (kabul edildi, çözülmedi):** yukarıdaki geniş kural,
//! bir arena değerinin BİZZAT KENDİSİNİN herhangi bir çağrı sınırını aşmasını
//! engeller — ama teorik olarak kalan tek risk, `lowlevel` DIŞINDA tanımlı
//! "passthrough" bir fonksiyonun (ör. `def identity(p: Point) -> Point: return
//! p`) `lowlevel` dışından ARC bir değerle çağrılıp normal davranmasıdır; bu
//! zaten güvenlidir çünkü `identity` kendi içinde `lowlevel`de değildir ve
//! aldığı değer zaten ARC'tır. Geniş kuralımız bu fonksiyonun bir ARENA
//! değeriyle çağrılmasını zaten YASAKLADIĞI için (argüman kontrolü) bu
//! senaryo pratikte oluşamaz — ara-yordamsal analiz gerektiren tek durum, bir
//! `lowlevel` bloğunun DIŞINDAN çağrılamayacağı için bu tasarımda ortaya
//! çıkmaz. Belgelenmiş, kasıtlı bir tasarım kararıdır.
//!
//! **Faz T.3 — DWARF/-g debug bilgisi emisyonu:** QBE 1.3 IL'i iki debug
//! yönergesi TANIR: `dbgfile "<yol>"` (modül seviyesinde, "şu andan itibaren
//! üretilen kod BU kaynak dosyaya ait" der — GEREKTİĞİNDE birden çok kez
//! kullanılabilir, HER `dbgfile` bir SONRAKİ fonksiyona kadar aktif kalır) ve
//! `dbgloc <satır>[, <sütun>]` (bir deyimden ÖNCE, "şu andan itibaren üretilen
//! makine kodu KAYNAKTA bu satıra karşılık gelir" der). Bunlar, hedef
//! assembler'ın (`as`/`clang`) `.file`/`.loc` sözde-yönergelerine BİREBİR
//! eşlenir — QBE'NİN KENDİSİ DWARF ÜRETMEZ, YALNIZCA assembler'a "üret" der
//! (assembler GERÇEK `.debug_line` bölümünü inşa eder). `generateModule`e
//! `debug_source_path: ?[]const u8` VERİLİRSE (`noxc build -g`, bkz.
//! `main.zig`) `gen.debug_info = true` olur VE `genStmts` (TÜM deyim
//! kodgen'inin TEK dağıtım noktası — T.1'in `checkStmt`iyle AYNI desen) HER
//! deyimden ÖNCE `dbgloc <stmt.line>` yayınlar.
//!
//! **Bilinçli v1 sınırlaması — TEK dosya, ÇOKLU-DOSYA YANLIŞ ATIF:** TEK BİR
//! `dbgfile` (kullanıcının ANA giriş dosyası) modülün BAŞINDA yayınlanır —
//! `module_loader.resolveImportsImpl`in TÜM stdlib'i + kullanıcı kodunu TEK
//! bir düz `ast.Module.body`de BİRLEŞTİRMESİ (bkz. Alt-Faz A) YÜZÜNDEN, `ast.
//! Stmt` HENÜZ HANGİ KAYNAK DOSYADAN geldiğini İZLEMİYOR (yalnızca `.line`,
//! bkz. Faz T.1) — bu YÜZDEN `nox.strings`/`nox.json` gibi stdlib
//! fonksiyonlarına ADIM ATILDIĞINDA (step into) debugger YANLIŞ dosyada
//! (kullanıcının dosyasında) YANLIŞ bir satır gösterebilir (DOĞRU satır
//! NUMARASI ama YANLIŞ DOSYA bağlamında). KULLANICININ KENDİ fonksiyonlarında
//! (arada stdlib'e girmeden) satır bilgisi HER ZAMAN DOĞRUDUR. TAM çok-dosya
//! doğruluğu, HER üst-düzey `func_def`/`class_def`in KENDİ kaynak dosyasını
//! izleyen bir `ast.Stmt.origin_file` alanı (T.1'in `.line` alanıyla AYNI
//! ölçekte bir genişleme) GEREKTİRİR — v1 kapsamı DIŞINDA BIRAKILDI (bkz.
//! nox-teknik-spesifikasyon.md §3.17).
//!
//! **Bilinçli v1 sınırlaması — macOS'ta bağlı (linked) ikili TAM DWARF
//! TAŞIMAZ:** Linux'ta (ELF) `.loc`/`.file` yönergeleriyle üretilen DWARF,
//! DOĞRUDAN bağlı (linked) çalıştırılabilir dosyaya GÖMÜLÜR (ek bir adım
//! GEREKMEZ, `gdb`/`objdump --dwarf=decodedline` DOĞRUDAN çalışır — GERÇEK
//! bir Linux/x86-64 Docker konteynerinde DOĞRULANDI, bkz. §3.17). macOS'ta
//! (Mach-O) İSE ara `.o` dosyası GERÇEK DWARF taşısa BİLE (dwarfdump ile
//! DOĞRULANABİLİR), Apple'ın `ld`si son çalıştırılabilir dosyaya DWARF'ı
//! KOPYALAMAZ — bunun yerine derleyicinin (`clang -g`) ayrıca ürettiği,
//! elle yazılmış assembly'de BULUNMAYAN STABS sembolleriyle (`N_OSO`/`N_FUN`)
//! kurulan bir "debug map" ÜZERİNDEN `dsymutil`in ayrı bir `.dSYM` paketi
//! inşa etmesine GÜVENİR. QBE'nin çıktısı bu STABS sembollerini İÇERMEDİĞİNDEN
//! `dsymutil` "no debug symbols in executable" der VE macOS'ta `lldb`
//! kaynak-satırı adımlama ÇALIŞMAZ (GERÇEKTEN denenip DOĞRULANDI). Bu, Mach-O'ya
//! ÖZGÜ, AYRI bir mühendislik sorunudur (R.2/R.3'ün "gerçek donanıkta
//! doğrulanan Linux, dürüstçe belgelenen macOS kısıtı" hassasiyetiyle AYNI
//! ruhla) — v1 kapsamı DIŞINDA BIRAKILDI.

const std = @import("std");
const ast = @import("../parser/ast.zig");
const report_sink = @import("../report_sink.zig");
const types = @import("types.zig");
const abi = @import("abi.zig");
const async_thread_mod = @import("async_thread.zig");
const optimizations = @import("optimizations.zig");
const http_intrinsics = @import("http_intrinsics.zig");
const inlining = @import("inlining.zig");
const local_escape = @import("local_escape.zig");
const closures = @import("closures.zig");
const ffi_callback = @import("ffi_callback.zig");
const host_abi_mod = @import("host_abi.zig");
const layout = @import("layout.zig");
const globals_mod = @import("globals.zig");
const shared_globals = @import("shared_globals.zig");
const dyn_share = @import("dyn_share.zig");
const ownership = @import("ownership.zig");
const exceptions = @import("exceptions.zig");
const calls = @import("calls.zig");
const expr_mod = @import("expr.zig");
const stmt_mod = @import("stmt.zig");
const mi_layout = @import("mi_layout.zig");
const registration = @import("registration.zig");
const decorators_mod = @import("decorators.zig");
const qbe_emit = @import("qbe_emit.zig");
const llvm_emit = @import("llvm_emit.zig");
const effect_graph = @import("../effect_graph.zig");

pub const CodegenError = abi.CodegenError;

const QbeType = types.QbeType;
const HeapKind = types.HeapKind;
const CLOSURE_HEADER_SIZE = types.CLOSURE_HEADER_SIZE;
const PINNED_REFCOUNT = types.PINNED_REFCOUNT;
const packStrHeader = types.packStrHeader;
const STR_ASCII_TRUE = types.STR_ASCII_TRUE;
const STR_ASCII_FALSE = types.STR_ASCII_FALSE;
const ElemHeapInfo = types.ElemHeapInfo;
const DictInfo = types.DictInfo;
const FuncSigInfo = types.FuncSigInfo;
const TypeInfo = types.TypeInfo;
const Value = types.Value;
const FuncSig = types.FuncSig;
const UsedRequestFields = types.UsedRequestFields;
const HttpServeWrapperSpec = types.HttpServeWrapperSpec;
const BoundMethodSpec = types.BoundMethodSpec;
const HttpServeWsWrapperSpec = types.HttpServeWsWrapperSpec;
const SpawnWrapperSpec = types.SpawnWrapperSpec;
const ThreadWrapperSpec = types.ThreadWrapperSpec;
const PoolRunWrapperSpec = types.PoolRunWrapperSpec;
const HttpServeMulticoreWorkerSpec = types.HttpServeMulticoreWorkerSpec;
const ClosureCaptureField = types.ClosureCaptureField;
const ClosureFuncSpec = types.ClosureFuncSpec;
const VarInfo = types.VarInfo;
const LocalDecl = types.LocalDecl;
const StringDatum = types.StringDatum;
const ModCacheEntry = types.ModCacheEntry;
const ClassField = types.ClassField;
const ClassIdEntry = types.ClassIdEntry;
const GlobalVar = types.GlobalVar;
const ClassInfo = types.ClassInfo;
const RT_PARAM = types.RT_PARAM;
const FIELD_SLOT_SIZE = types.FIELD_SLOT_SIZE;
const LIST_HEADER_SIZE = types.LIST_HEADER_SIZE;
const TAG_SIZE = types.TAG_SIZE;

const sanitizePathToSymbol = abi.sanitizePathToSymbol;
const qbeTypeName = abi.qbeTypeName;
const qbeSizeOf = abi.qbeSizeOf;
const valueFromElemDescriptor = abi.valueFromElemDescriptor;
const cmpMnemonic = abi.cmpMnemonic;
const escapeForQbeString = abi.escapeForQbeString;
const forListIdxName = abi.forListIdxName;
const isHeapManaged = abi.isHeapManaged;
const isTemporaryExpr = abi.isTemporaryExpr;
const containsName = abi.containsName;

const moduleUsesAsync = async_thread_mod.moduleUsesAsync;
const stmtUsesAsync = async_thread_mod.stmtUsesAsync;
const exprUsesAsync = async_thread_mod.exprUsesAsync;
const moduleUsesMulticorePool = async_thread_mod.moduleUsesMulticorePool;

const BoundsElideCtx = optimizations.BoundsElideCtx;
const HoistedRow = optimizations.HoistedRow;
const StrLenCacheScope = optimizations.StrLenCacheScope;
const collectReassignedNames = optimizations.collectReassignedNames;
const bodyHasNestedFuncDef = optimizations.bodyHasNestedFuncDef;
const modCacheKey = optimizations.modCacheKey;

const NamedSlot = inlining.NamedSlot;
const InlineSiteInfo = inlining.InlineSiteInfo;
const StackConstructSite = inlining.StackConstructSite;
const ArenaStackEntry = types.ArenaStackEntry;
const LoopCtx = types.LoopCtx;
const InlineReturnTarget = inlining.InlineReturnTarget;

/// Faz IR.0: `qbe_emit.zig`nin metin-emisyon katmanının PAYLAŞILAN veri
/// tipleri — diğer alt modüllerin `qbeCall`/`qbeAlloc` çağırırken
/// kullandığı yapılar (`Codegen`nin metot re-export'larıyla AYNI
/// zamanlamada, bu YÜZDEN BURADA, `pub const Codegen = struct {...}`
/// AÇILMADAN HEMEN ÖNCE).
pub const QbeArg = qbe_emit.QbeArg;

/// UR-002 (NoxPy, v2.2.78): `--host-abi` için dışa aktarılan işlevlerin C ABI tipi sınıfı (checker'ın çözdüğü tiplerden; `str` ve `bytes` aynı `HeapKind.str`tir ama `str` UTF-8 doğrulanır).
/// `value`: UR-011 — konteyner/Optional parametresi (`NoxHostValue`; sentezlenen adaptörde `int`). Senkron sarmalayıcıda `int` gibi geçer; asenkron başlatmada görev için çoğaltılır.
pub const HostKind = enum { int, float, bool, str, bytes, handle, value, none };
/// `name`: çağrılan Nox işlevi; `export_name`: dışa açık C sembolünün parçası (UR-008: konteyner imzalarında `name` sentezlenen adaptördür, `export_name` kullanıcı işlevinin adıdır).
/// `is_async`: UR-011 — `name` Nox'ta `Task[int]` dönen SENKRON başlatma işlevidir (`nox_host_astart_<ad>`); C tarafında `nox_host_async_start_<modül>_<ad>` üretilir.
/// `param_classes[i]`: `.handle` parametresi için kabul edilen sınıf adları (`"Counter|SubA"`: sınıf + torunları); boşsa tür denetimi yapılmaz. Yanlış sınıfın tutamacı `NOX_HOST_ERR_INVALID_HANDLE` olur.
pub const HostExport = struct { name: []const u8, params: []const HostKind, ret: HostKind, export_name: ?[]const u8 = null, is_async: bool = false, param_classes: []const []const u8 = &.{} };
/// `classes`: UR-009 — konteyner adaptörlerinde kullanılan sınıf adları; her biri için `nox_hv_obj_<Sınıf>`/`nox_hv_new_obj_<Sınıf>` (handle ↔ sınıf nesnesi) çalışma zamanı kısayolları üretilir.
pub const HostAbiOpts = struct { module_name: []const u8, exports: []const HostExport, classes: []const []const u8 = &.{} };
pub const QbeCallDst = qbe_emit.QbeCallDst;
pub const QbeAllocSize = qbe_emit.QbeAllocSize;

/// DENEYSEL (bkz. plan dosyası "`noxc build --release` için deneysel bir
/// LLVM backend'i"): `Codegen.backend`in seçtiği metin-emisyon hedefi.
/// `.qbe` VARSAYILAN — TÜM mevcut davranış BUNUNLA DEĞİŞMEDEN kalır.
/// `.llvm`, HER `qbeX` metodunun `qbe_emit.zig` YERİNE `llvm_emit.zig`e
/// dallanmasını SAĞLAR (aşağıdaki dispatch sarmalayıcılarına bkz.).
///
/// Faz MN.9.4: `compiler/typecheck/types.zig`den yeniden İHRAÇ edilir
/// (TANIM ORADA — bkz. onun belge notu, `checker.zig`nin `Checker.
/// backend` alanının da AYNI enum'ı KULLANABİLMESİ İçİn, DÖNGÜSEL
/// bağımlılık YARATMADAN) — TÜM mevcut `self.backend == .llvm`/`.qbe`
/// KULLANIMLARI (BU dosyanın İçİNDE VE 15+ sibling dosyada) DEĞİŞMEDEN
/// çalışmaya devam eder (enum-literal karşılaştırması bir TİP TAKMA
/// ADI ÜZERİNDEN ŞEFFAFTIR).
pub const MemTag = enum { none, list_len, list_elem, list_data };

pub const Backend = @import("../typecheck/types.zig").Backend;

/// Faz F.2: `Backend`nin AYNI yeniden-ihraç deseni — `compiler/main.zig`nin
/// `codegen.Backend` KULLANDIĞI AYNI DOLAYLI yoldan `codegen.Profile`e
/// erişebilmesi İçİn (`checker.zig`nin `types` importu `pub` DEĞİL).
pub const Profile = @import("../typecheck/types.zig").Profile;

/// `Codegen.main_plan` öğesi: bir `$nox_init_globals` dilim deyimi YA DA `loose` listesinin ardışık bir alt dilimi.
pub const MainPlanItem = union(enum) {
    init_stmt: ast.Stmt,
    loose_run: struct { start: usize, end: usize },
};

/// Statik işlev-değeri kapanışının başlangıç sayacı (2^60): hiçbir gerçekçi retain/release dizisi sıfıra indiremez.
pub const FNVAL_STATIC_REFCOUNT: i64 = 1 << 60;

pub const InitConsume = struct { consumed: []const bool, keys: []const usize };

pub const Codegen = struct {
    pub const isFuncInlineEligible = inlining.isFuncInlineEligible;
    pub const computeInlinableFunctions = inlining.computeInlinableFunctions;
    pub const computeParamEscapes = inlining.computeParamEscapes;
    pub const registerInlineSite = inlining.registerInlineSite;
    pub const collectInlineSitesStmts = inlining.collectInlineSitesStmts;
    pub const collectInlineSitesStmt = inlining.collectInlineSitesStmt;
    pub const collectInlineSitesExpr = inlining.collectInlineSitesExpr;
    pub const prepareInlineSites = inlining.prepareInlineSites;
    /// GG.17: bkz. `local_escape.zig`nin modül belge notu.
    pub const registerLocalStackSlots = local_escape.registerLocalStackSlots;
    pub const genInlinedCall = inlining.genInlinedCall;
    pub const scanStackConstructSites = inlining.scanStackConstructSites;
    pub const tryRegisterCrossCallStackSlots = inlining.tryRegisterCrossCallStackSlots;

    pub const buildClosureValue = closures.buildClosureValue;
    pub const genNestedFuncDef = closures.genNestedFuncDef;
    pub const genDeferStmt = closures.genDeferStmt;
    pub const setupDeferListIfNeeded = closures.setupDeferListIfNeeded;
    pub const drainDeferIfSet = closures.drainDeferIfSet;
    pub const genClosureFunc = closures.genClosureFunc;
    pub const genBoundMethodTrampoline = closures.genBoundMethodTrampoline;
    pub const genClosureRelease = closures.genClosureRelease;
    pub const genFunctionValueTrampoline = closures.genFunctionValueTrampoline;
    pub const genFfiCallbackTrampoline = ffi_callback.genFfiCallbackTrampoline;
    pub const genHostAbi = host_abi_mod.genHostAbi;
    pub const genClosureCallbackTrampoline = ffi_callback.genClosureCallbackTrampoline;

    /// `nox.ffi.Callback[F]` (sınıf adı `nox_ffi_Callback__...`, alanları `fn` + `box`) bu modülde somutlaştırılmış mı?
    pub fn usesFfiCallbackHandles(self: *Codegen) bool {
        var it = self.classes.iterator();
        while (it.next()) |e| {
            if (!std.mem.startsWith(u8, e.key_ptr.*, "nox_ffi_Callback__")) continue;
            var has_fn = false;
            var has_box = false;
            for (e.value_ptr.fields.items) |f| {
                if (std.mem.eql(u8, f.name, "fn")) has_fn = true;
                if (std.mem.eql(u8, f.name, "box")) has_box = true;
            }
            if (has_fn and has_box) return true;
        }
        return false;
    }

    pub const genClassVtable = layout.genClassVtable;
    pub const genClassRelease = layout.genClassRelease;
    pub const genFlatEnumMethods = layout.genFlatEnumMethods;
    pub const computeCyclicClasses = layout.computeCyclicClasses;
    pub const genClassTrace = layout.genClassTrace;
    pub const emitTraceCopyLoop = layout.emitTraceCopyLoop;
    pub const genClassGcFree = layout.genClassGcFree;
    pub const genClassReleaseDispatch = layout.genClassReleaseDispatch;
    pub const genClassNameDispatch = layout.genClassNameDispatch;
    pub const genTraceDispatch = layout.genTraceDispatch;
    pub const genNoxInitGlobals = globals_mod.genNoxInitGlobals;
    pub const genNoxDeinitGlobals = globals_mod.genNoxDeinitGlobals;
    pub const genNoxGlobalsAlloc = globals_mod.genNoxGlobalsAlloc;
    pub const genGlobalInitStmtInMain = globals_mod.genGlobalInitStmtInMain;
    pub const genMainStmts = globals_mod.genMainStmts;
    pub const genDecoratorMetadata = decorators_mod.genDecoratorMetadata;
    pub const genReflectMetadata = decorators_mod.genReflectMetadata;
    pub const genGcFreeDispatch = layout.genGcFreeDispatch;
    pub const genClassEq = layout.genClassEq;
    pub const genDictEq = layout.genDictEq;
    pub const anyClassHasUserEq = layout.anyClassHasUserEq;
    pub const eqFnNameForDict = layout.eqFnNameForDict;
    pub const dictEqMangle = layout.dictEqMangle;
    pub const emitNonNullEq = layout.emitNonNullEq;
    pub const genNullSafeEq = layout.genNullSafeEq;
    pub const genEqCompareOrJump = layout.genEqCompareOrJump;
    pub const genClassEqInline = layout.genClassEqInline;
    pub const eqMangleFor = layout.eqMangleFor;
    pub const eqFnNameForList = layout.eqFnNameForList;
    pub const genListEq = layout.genListEq;

    pub const releaseAllLocals = ownership.releaseAllLocals;
    pub const releaseAllLocalsExcept = ownership.releaseAllLocalsExcept;
    pub const releaseOneLocalIfManaged = ownership.releaseOneLocalIfManaged;
    pub const releaseNamedLocalsExcept = ownership.releaseNamedLocalsExcept;
    pub const emitListFree = ownership.emitListFree;
    pub const releaseFnNameFor = ownership.releaseFnNameFor;
    pub const genListElemRelease = ownership.genListElemRelease;
    pub const releaseValueIfSet = ownership.releaseValueIfSet;
    pub const releaseSlotIfSet = ownership.releaseSlotIfSet;
    pub const destroyNonArcValue = ownership.destroyNonArcValue;
    pub const destroyNonArcSlotIfSet = ownership.destroyNonArcSlotIfSet;
    pub const isSpawnRefcountedType = ownership.isSpawnRefcountedType;
    pub const retainNonArcValue = ownership.retainNonArcValue;
    pub const releaseNonArcIfTemporary = ownership.releaseNonArcIfTemporary;
    pub const emitDefaultReturn = ownership.emitDefaultReturn;
    pub const checkNoLowlevelEscape = ownership.checkNoLowlevelEscape;
    pub const emitInlineRetain = ownership.emitInlineRetain;
    pub const emitInlinePredecrement = ownership.emitInlinePredecrement;
    pub const emitClassAlloc = ownership.emitClassAlloc;
    pub const emitClassFreePayload = ownership.emitClassFreePayload;
    pub const retainIfAliasing = ownership.retainIfAliasing;
    pub const returnNeedsRetain = ownership.returnNeedsRetain;
    pub const returnsUnboxedScalar = ownership.returnsUnboxedScalar;

    pub const genRaise = exceptions.genRaise;
    pub const drainFinally = exceptions.drainFinally;
    pub const drainFinallyDownTo = exceptions.drainFinallyDownTo;
    pub const drainArenasDownTo = exceptions.drainArenasDownTo;
    pub const drainArenas = exceptions.drainArenas;
    /// GG.18: bkz. `exceptions.zig`nin `drainFunctionArena`sının belge notu.
    pub const drainFunctionArena = exceptions.drainFunctionArena;
    pub const runDetachedFinally = exceptions.runDetachedFinally;
    pub const genTry = exceptions.genTry;
    pub const genWith = exceptions.genWith;
    pub const buildMethodCallExpr = exceptions.buildMethodCallExpr;
    pub const declareVarType = exceptions.declareVarType;
    pub const collectRaiseInfoStmts = exceptions.collectRaiseInfoStmts;
    pub const collectRaiseInfoStmt = exceptions.collectRaiseInfoStmt;
    pub const collectRaiseInfoExpr = exceptions.collectRaiseInfoExpr;
    pub const buildParamVarTypes = exceptions.buildParamVarTypes;
    pub const buildParamListElemTypes = exceptions.buildParamListElemTypes;
    pub const buildFuncSafetyInfoMap = exceptions.buildFuncSafetyInfoMap;
    pub const computeMustNotRaise = exceptions.computeMustNotRaise;
    pub const isPureBuiltinMethod = exceptions.isPureBuiltinMethod;
    pub const dfsMarkRecursive = exceptions.dfsMarkRecursive;
    pub const markRecursiveFuncs = exceptions.markRecursiveFuncs;

    pub const genCall = calls.genCall;
    pub const genStrFromValue = calls.genStrFromValue;
    pub const genParseOrRaise = calls.genParseOrRaise;
    pub const releaseTemporaryArgs = calls.releaseTemporaryArgs;
    pub const genExternCallEmit = calls.genExternCallEmit;
    pub const releaseIfTemporary = calls.releaseIfTemporary;
    pub const currentArena = calls.currentArena;
    pub const genConstruct = calls.genConstruct;
    pub const genConstructFromValues = calls.genConstructFromValues;
    pub const genMethodCall = calls.genMethodCall;
    pub const genSuperMethodCall = calls.genSuperMethodCall;
    pub const genIndirectCallThroughClosurePtr = calls.genIndirectCallThroughClosurePtr;
    pub const genDictMethod = calls.genDictMethod;
    pub const genListAppend = calls.genListAppend;
    pub const genListSort = calls.genListSort;
    pub const genListPop = calls.genListPop;
    pub const genListDelete = calls.genListDelete;
    pub const genSlice = calls.genSlice;
    pub const genListComp = calls.genListComp;
    pub const genDictComp = calls.genDictComp;
    pub const emitDictInstallValueRelease = calls.emitDictInstallValueRelease;
    pub const listEszLit = calls.listEszLit;
    pub const listKindLit = calls.listKindLit;
    pub const freshListValue = calls.freshListValue;
    pub const genGenericConstruct = calls.genGenericConstruct;
    pub const typedPtrStride = calls.typedPtrStride;
    pub const genTypedPtrLoad = calls.genTypedPtrLoad;
    pub const genTypedPtrStore = calls.genTypedPtrStore;
    pub const genPtrClassCopyRead = calls.genPtrClassCopyRead;
    pub const genPtrClassCopyWrite = calls.genPtrClassCopyWrite;
    pub const genTypedPtrLoadVolatile = calls.genTypedPtrLoadVolatile;
    pub const genTypedPtrStoreVolatile = calls.genTypedPtrStoreVolatile;

    pub const genExprForTarget = expr_mod.genExprForTarget;
    pub const boxScalar = expr_mod.boxScalar;
    pub const convert = expr_mod.convert;
    pub const toPayload = expr_mod.toPayload;
    pub const fromPayload = expr_mod.fromPayload;
    pub const emitStringLiteral = expr_mod.emitStringLiteral;
    pub const internPinnedStringConst = expr_mod.internPinnedStringConst;
    pub const genExpr = expr_mod.genExpr;
    pub const genFieldRead = expr_mod.genFieldRead;
    pub const genFieldReadFromValue = expr_mod.genFieldReadFromValue;
    pub const boundsElideApplies = expr_mod.boundsElideApplies;
    pub const genIndex = expr_mod.genIndex;
    pub const buildFunctionValueForIdentifier = expr_mod.buildFunctionValueForIdentifier;
    pub const genStrIndex = expr_mod.genStrIndex;
    pub const genListLit = expr_mod.genListLit;
    pub const genDictLit = expr_mod.genDictLit;
    pub const genUnary = expr_mod.genUnary;
    pub const emitBin = expr_mod.emitBin;
    pub const emitCheckedFixedBin = expr_mod.emitCheckedFixedBin;
    pub const emitCheckedFixedBinNarrow = expr_mod.emitCheckedFixedBinNarrow;
    pub const emitCheckedFixedBin32 = expr_mod.emitCheckedFixedBin32;
    pub const emitCheckedFixedBin64 = expr_mod.emitCheckedFixedBin64;
    pub const emitMul64OverflowCheck = expr_mod.emitMul64OverflowCheck;
    pub const emitOverflowTrapIfNonzero = expr_mod.emitOverflowTrapIfNonzero;
    pub const genNarrowingCast = expr_mod.genNarrowingCast;
    pub const narrowLoad = expr_mod.narrowLoad;
    pub const narrowStore = expr_mod.narrowStore;
    pub const narrowLoadVolatile = expr_mod.narrowLoadVolatile;
    pub const narrowStoreVolatile = expr_mod.narrowStoreVolatile;
    pub const emitCmp = expr_mod.emitCmp;
    pub const callLibm1 = expr_mod.callLibm1;
    pub const callLibm2 = expr_mod.callLibm2;
    pub const genStrCompare = expr_mod.genStrCompare;
    pub const genStrEqLiteral = expr_mod.genStrEqLiteral;
    pub const genBinary = expr_mod.genBinary;
    pub const genTernary = expr_mod.genTernary;
    pub const genTernaryBranch = expr_mod.genTernaryBranch;
    pub const genTernaryBranchForTarget = expr_mod.genTernaryBranchForTarget;
    pub const genIn = expr_mod.genIn;
    pub const emitListFind = expr_mod.emitListFind;
    pub const emitListCount = expr_mod.emitListCount;
    pub const genCheckedShift = expr_mod.genCheckedShift;
    pub const genFloorDiv = expr_mod.genFloorDiv;
    pub const genPow = expr_mod.genPow;
    pub const genPrint = expr_mod.genPrint;
    pub const genPrintFragment = expr_mod.genPrintFragment;
    pub const genReprString = expr_mod.genReprString;

    /// Değerlendirme sırası: `pending_eval_order` doluysa onu (TÜKETEREK), değilse `0..n` kimlik sırasını döner. Argüman değerlendirmesine
    /// BAŞLAMADAN ÖNCE çağrılmalıdır (iç içe çağrılar kendi permütasyonlarını kurar).
    pub fn takeEvalOrder(self: *Codegen, n: usize) CodegenError![]const usize {
        const out = try self.allocator.alloc(usize, n);
        if (self.pending_eval_order) |o| {
            self.pending_eval_order = null;
            if (o.len == n) {
                for (o, 0..) |v, i| out[i] = v;
                return out;
            }
        }
        for (out, 0..) |*slot, i| slot.* = i;
        return out;
    }

    fn fmtSymbolText(self: *Codegen, sym: []const u8) ?[]const u8 {
        const table = [_]struct { s: []const u8, t: []const u8 }{
            .{ .s = "$fmt_int", .t = "%lld\n" },
            .{ .s = "$fmt_str", .t = "%s\n" },
            .{ .s = "$fmt_bool_true", .t = "True\n" },
            .{ .s = "$fmt_bool_false", .t = "False\n" },
            .{ .s = "$fmt_newline", .t = "\n" },
            .{ .s = "$fmt_int_frag", .t = "%lld" },
            .{ .s = "$fmt_str_frag", .t = "'%s'" },
            .{ .s = "$fmt_bool_true_frag", .t = "True" },
            .{ .s = "$fmt_bool_false_frag", .t = "False" },
            .{ .s = "$fmt_lbracket", .t = "[" },
            .{ .s = "$fmt_rbracket", .t = "]" },
            .{ .s = "$fmt_rparen", .t = ")" },
            .{ .s = "$fmt_comma_sp", .t = ", " },
            .{ .s = "$fmt_uint", .t = "%llu\n" },
            .{ .s = "$fmt_uint_frag", .t = "%llu" },
        };
        for (table) |e| if (std.mem.eql(u8, e.s, sym)) return e.t;
        for (self.fmt_data.items) |fd| if (std.mem.eql(u8, fd.symbol, sym)) return fd.raw;
        return null;
    }

    fn sinkAppendStr(self: *Codegen, piece_text: []const u8) CodegenError!void {
        const acc = try self.newTemp();
        try self.qbeLoadL(acc, self.print_acc.?);
        const nacc = try self.newTemp();
        try self.qbeCall(.{ .name = nacc, .ty = .l }, "$nox_str_append", &.{ .{ .ty = .l, .text = RT_PARAM }, .{ .ty = .l, .text = acc }, .{ .ty = .l, .text = piece_text } });
        try self.qbeStoreL(nacc, self.print_acc.?);
    }

    /// `print_acc` etkinken `$printf(fmt, args...)` çağrısını ARC `str` birikimine EKLEMEYE çevirir (`%lld`/`%llu`/`%s` tek direktifli kalıplar).
    pub fn sinkPrintf(self: *Codegen, fmt_sym: []const u8, variadic: []const QbeArg) CodegenError!void {
        const text = self.fmtSymbolText(fmt_sym) orelse return error.Unsupported;
        const pct = std.mem.indexOfScalar(u8, text, '%');
        if (pct == null) {
            if (text.len == 0) return;
            const lit = try self.emitStringLiteral(text);
            return self.sinkAppendStr(lit.text);
        }
        const p = pct.?;
        if (p > 0) {
            const lit = try self.emitStringLiteral(text[0..p]);
            try self.sinkAppendStr(lit.text);
        }
        var rest = text[p + 1 ..];
        if (variadic.len != 1) return error.Unsupported;
        if (std.mem.startsWith(u8, rest, "lld")) {
            const t = try self.newTemp();
            try self.qbeCall(.{ .name = t, .ty = .l }, "$nox_int_to_str", &.{ .{ .ty = .l, .text = RT_PARAM }, .{ .ty = .l, .text = variadic[0].text } });
            try self.sinkAppendStr(t);
            try self.qbeCall(null, "$nox_str_release", &.{ .{ .ty = .l, .text = RT_PARAM }, .{ .ty = .l, .text = t } });
            rest = rest[3..];
        } else if (std.mem.startsWith(u8, rest, "llu")) {
            const t = try self.newTemp();
            try self.qbeCall(.{ .name = t, .ty = .l }, "$nox_uint_to_str", &.{ .{ .ty = .l, .text = RT_PARAM }, .{ .ty = .l, .text = variadic[0].text } });
            try self.sinkAppendStr(t);
            try self.qbeCall(null, "$nox_str_release", &.{ .{ .ty = .l, .text = RT_PARAM }, .{ .ty = .l, .text = t } });
            rest = rest[3..];
        } else if (std.mem.startsWith(u8, rest, "s")) {
            try self.sinkAppendStr(variadic[0].text);
            rest = rest[1..];
        } else return error.Unsupported;
        if (rest.len > 0) {
            const lit = try self.emitStringLiteral(rest);
            try self.sinkAppendStr(lit.text);
        }
    }
    pub const widenFixedIntForPrint = expr_mod.widenFixedIntForPrint;
    pub const internFmtString = expr_mod.internFmtString;
    pub const genPrintList = expr_mod.genPrintList;
    pub const genPrintClass = expr_mod.genPrintClass;

    pub const emitExceptionCheck = exceptions.emitExceptionCheck;
    pub const emitRaisePropagate = exceptions.emitRaisePropagate;
    pub const emitExceptionCheckExcept = exceptions.emitExceptionCheckExcept;
    pub const emitExceptionLineStore = exceptions.emitExceptionLineStore;

    pub const genStmts = stmt_mod.genStmts;
    pub const genLowLevel = stmt_mod.genLowLevel;
    pub const genAssign = stmt_mod.genAssign;
    pub const genListAssign = stmt_mod.genListAssign;
    pub const genDictAssign = stmt_mod.genDictAssign;
    pub const genDictGet = stmt_mod.genDictGet;
    pub const detectNarrowedBoxedName = stmt_mod.detectNarrowedBoxedName;
    pub const collectNarrowedBoxed = stmt_mod.collectNarrowedBoxed;
    pub const genIf = stmt_mod.genIf;
    pub const collectIndexStrBasesExpr = stmt_mod.collectIndexStrBasesExpr;
    pub const collectIndexStrBasesStmts = stmt_mod.collectIndexStrBasesStmts;
    pub const genWhile = stmt_mod.genWhile;
    pub const genDel = stmt_mod.genDel;
    pub const genLoopJump = stmt_mod.genLoopJump;
    pub const isRangeCall = stmt_mod.isRangeCall;
    pub const findLocal = stmt_mod.findLocal;
    pub const genFor = stmt_mod.genFor;
    pub const genForRange = stmt_mod.genForRange;
    pub const genForList = stmt_mod.genForList;

    pub const newTemp = registration.newTemp;
    pub const newLabel = registration.newLabel;
    pub const resolveType = registration.resolveType;
    pub const registerClass = registration.registerClass;
    pub const registerClassesInOrder = registration.registerClassesInOrder;
    pub const collectModuleGlobals = registration.collectModuleGlobals;
    pub const sharedGlobalsKind = registration.sharedGlobalsKind;
    pub const crossingSafe = registration.crossingSafe;
    pub const stmtRunsInGlobalInit = registration.stmtRunsInGlobalInit;
    pub const inferFieldType = registration.inferFieldType;
    pub const registerFunc = registration.registerFunc;
    pub const registerExternFunc = registration.registerExternFunc;
    pub const collectLocals = registration.collectLocals;
    pub const inferWithCtxClassName = registration.inferWithCtxClassName;
    pub const allocSlot = registration.allocSlot;
    pub const allocSlotEx = registration.allocSlotEx;
    pub const allocLocalSlots = registration.allocLocalSlots;
    pub const ownReassignedParams = registration.ownReassignedParams;
    pub const allocInlineSlot = registration.allocInlineSlot;
    pub const genFunction = registration.genFunction;
    pub const userFnName = registration.userFnName;
    pub const userFnSym = registration.userFnSym;
    pub const genMethod = registration.genMethod;
    pub const genMain = registration.genMain;
    pub const genMainAsync = registration.genMainAsync;

    pub const collectLoopInvariantStrBases = optimizations.collectLoopInvariantStrBases;
    pub const markBorrowedFieldLocals = optimizations.markBorrowedFieldLocals;
    pub const markBorrowedAliasLocals = optimizations.markBorrowedAliasLocals;
    pub const markMoveSites = optimizations.markMoveSites;
    pub const computeInitConsumed = optimizations.computeInitConsumed;
    pub const computeFuncConsumed = optimizations.computeFuncConsumed;
    pub const consumeCallArgs = calls.consumeCallArgs;
    pub const genFunctionConsuming = registration.genFunctionConsuming;
    pub const genMethodConsuming = registration.genMethodConsuming;
    pub const genConsumingInitClone = registration.genConsumingInitClone;
    pub const findCtorMoveSite = optimizations.findCtorMoveSite;
    pub const detectWhileBoundsElideCtx = optimizations.detectWhileBoundsElideCtx;
    pub const enterStrLenCacheScope = optimizations.enterStrLenCacheScope;
    pub const exitStrLenCacheScope = optimizations.exitStrLenCacheScope;
    pub const enterModCacheLoopScope = optimizations.enterModCacheLoopScope;
    pub const detectBoundsElideCtx = optimizations.detectBoundsElideCtx;
    pub const modCacheInvalidateSlot = optimizations.modCacheInvalidateSlot;
    pub const modCacheInvalidateName = optimizations.modCacheInvalidateName;
    pub const snapshotModCache = optimizations.snapshotModCache;
    pub const restoreModCache = optimizations.restoreModCache;
    pub const copyModCacheAlias = optimizations.copyModCacheAlias;
    pub const genMod = optimizations.genMod;
    pub const adjustModSign = optimizations.adjustModSign;

    pub const computeUsedFieldsFor = http_intrinsics.computeUsedFieldsFor;
    pub const genHttpServe = http_intrinsics.genHttpServe;
    pub const emitFdServeTail = http_intrinsics.emitFdServeTail;
    pub const emitListenServeTail = http_intrinsics.emitListenServeTail;
    pub const genHttpServeFd = http_intrinsics.genHttpServeFd;
    pub const genHttpServeMulticore = http_intrinsics.genHttpServeMulticore;
    pub const genHttpServeMulticoreWorker = http_intrinsics.genHttpServeMulticoreWorker;
    pub const genHttpServeWrapper = http_intrinsics.genHttpServeWrapper;
    pub const genHttpServeWsWrapper = http_intrinsics.genHttpServeWsWrapper;
    pub const emitServeAndClose = http_intrinsics.emitServeAndClose;
    pub const registerHttpHandlers = http_intrinsics.registerHttpHandlers;
    pub const genHttpServeGeneric = http_intrinsics.genHttpServeGeneric;
    pub const genHttpServeFdGeneric = http_intrinsics.genHttpServeFdGeneric;
    pub const genHttpServeMulticoreGeneric = http_intrinsics.genHttpServeMulticoreGeneric;

    pub const genSpawnExpr = async_thread_mod.genSpawnExpr;
    pub const genSpawnWrapper = async_thread_mod.genSpawnWrapper;
    pub const genThreadStartExpr = async_thread_mod.genThreadStartExpr;
    pub const genThreadStartWrapper = async_thread_mod.genThreadStartWrapper;
    pub const genPoolRunExpr = async_thread_mod.genPoolRunExpr;
    pub const genPoolRunWrapper = async_thread_mod.genPoolRunWrapper;
    pub const genPoolRunGlobalsInitWrapper = async_thread_mod.genPoolRunGlobalsInitWrapper;
    pub const genPoolRunGlobalsDeinitWrapper = async_thread_mod.genPoolRunGlobalsDeinitWrapper;
    pub const genThreadHandleJoin = async_thread_mod.genThreadHandleJoin;
    pub const genAwaitExpr = async_thread_mod.genAwaitExpr;
    pub const genChannelOp = async_thread_mod.genChannelOp;
    pub const genThreadChannelOp = async_thread_mod.genThreadChannelOp;

    // Faz IR.0: `qbe_emit.zig`nin metin-emisyon katmanı — bkz. onun
    // modül-üstü belge notu. Bu blok, 15 sibling dosyanın `self.out.
    // writer.print(...)`i doğrudan çağırması YERİNE geçireceği TEK
    // yüzey.
    //
    // Faz LLVM.1 (bkz. plan dosyası "`noxc build --release` için deneysel
    // bir LLVM backend'i"): BASİT `pub const qbeX = qbe_emit.qbeX;` takma
    // adları YERİNE, HER metot `self.backend`e göre `qbe_emit`/`llvm_emit`
    // arasında ÇALIŞMA-ZAMANI dallanan GERÇEK bir sarmalayıcı fonksiyon —
    // comptime-generic `Codegen(Backend)` YAKLAŞIMI BİLİNÇLİ REDDEDİLDİ
    // (15 sibling dosyanın `*Codegen` imzalarına dokunmayı GEREKTİRİRDİ).
    // `.qbe` dalı DAVRANIŞ olarak ESKİ takma-ad İLE BYTE-BİREBİR AYNI.
    pub fn qbeLabel(self: *Codegen, label: []const u8) CodegenError!void {
        // `self.current_label`i (bkz. onun belge notu) GÜNCELLER — TÜM
        // codegen'in TEK, merkezi etiket-emisyon noktası BURASI olduğundan
        // (148 çağrı sitesi), bu HERHANGİ bir alt-ifadenin (istisna kontrolü/
        // iç içe `and`/`or`/vb.) ürettiği YENİ bloğu OTOMATİK yakalar.
        self.current_label = label;
        return switch (self.backend) {
            .qbe => qbe_emit.qbeLabel(self, label),
            .llvm => llvm_emit.qbeLabel(self, label),
        };
    }
    pub fn qbeJmp(self: *Codegen, target: []const u8) CodegenError!void {
        return switch (self.backend) {
            .qbe => qbe_emit.qbeJmp(self, target),
            .llvm => llvm_emit.qbeJmp(self, target),
        };
    }
    pub fn qbeJnz(self: *Codegen, cond: []const u8, t: []const u8, f: []const u8) CodegenError!void {
        return switch (self.backend) {
            .qbe => qbe_emit.qbeJnz(self, cond, t, f),
            .llvm => llvm_emit.qbeJnz(self, cond, t, f),
        };
    }
    pub fn qbeJnzCold(self: *Codegen, cond: []const u8, t: []const u8, f: []const u8) CodegenError!void {
        return switch (self.backend) {
            .qbe => qbe_emit.qbeJnzCold(self, cond, t, f),
            .llvm => llvm_emit.qbeJnzCold(self, cond, t, f),
        };
    }
    pub fn qbeJnzL(self: *Codegen, cond: []const u8, t: []const u8, f: []const u8) CodegenError!void {
        return switch (self.backend) {
            .qbe => qbe_emit.qbeJnzL(self, cond, t, f),
            .llvm => llvm_emit.qbeJnzL(self, cond, t, f),
        };
    }
    pub fn qbePhi(self: *Codegen, dst: []const u8, ty: QbeType, l1: []const u8, v1: []const u8, l2: []const u8, v2: []const u8) CodegenError!void {
        return switch (self.backend) {
            .qbe => qbe_emit.qbePhi(self, dst, ty, l1, v1, l2, v2),
            .llvm => llvm_emit.qbePhi(self, dst, ty, l1, v1, l2, v2),
        };
    }
    pub fn qbeRet(self: *Codegen, value: ?[]const u8) CodegenError!void {
        return switch (self.backend) {
            .qbe => qbe_emit.qbeRet(self, value),
            .llvm => llvm_emit.qbeRet(self, value),
        };
    }
    pub fn qbeFuncEnd(self: *Codegen) CodegenError!void {
        return switch (self.backend) {
            .qbe => qbe_emit.qbeFuncEnd(self),
            .llvm => llvm_emit.qbeFuncEnd(self),
        };
    }
    pub fn qbeOp1(self: *Codegen, dst: []const u8, ty: QbeType, mnemonic: []const u8, a: []const u8) CodegenError!void {
        return switch (self.backend) {
            .qbe => qbe_emit.qbeOp1(self, dst, ty, mnemonic, a),
            .llvm => llvm_emit.qbeOp1(self, dst, ty, mnemonic, a),
        };
    }
    pub fn qbeOp2(self: *Codegen, dst: []const u8, ty: QbeType, mnemonic: []const u8, a: []const u8, b: []const u8) CodegenError!void {
        return switch (self.backend) {
            .qbe => qbe_emit.qbeOp2(self, dst, ty, mnemonic, a, b),
            .llvm => llvm_emit.qbeOp2(self, dst, ty, mnemonic, a, b),
        };
    }
    pub fn qbeOp2Imm(self: *Codegen, dst: []const u8, ty: QbeType, mnemonic: []const u8, a: []const u8, imm: i64) CodegenError!void {
        return switch (self.backend) {
            .qbe => qbe_emit.qbeOp2Imm(self, dst, ty, mnemonic, a, imm),
            .llvm => llvm_emit.qbeOp2Imm(self, dst, ty, mnemonic, a, imm),
        };
    }
    pub fn qbeLoad(self: *Codegen, dst: []const u8, dst_ty: QbeType, mem_ty: QbeType, addr: []const u8) CodegenError!void {
        return switch (self.backend) {
            .qbe => qbe_emit.qbeLoad(self, dst, dst_ty, mem_ty, addr),
            .llvm => llvm_emit.qbeLoad(self, dst, dst_ty, mem_ty, addr),
        };
    }
    pub fn qbeLoadL(self: *Codegen, dst: []const u8, addr: []const u8) CodegenError!void {
        return switch (self.backend) {
            .qbe => qbe_emit.qbeLoadL(self, dst, addr),
            .llvm => llvm_emit.qbeLoadL(self, dst, addr),
        };
    }
    pub fn qbeStore(self: *Codegen, ty: QbeType, value: []const u8, addr: []const u8) CodegenError!void {
        return switch (self.backend) {
            .qbe => qbe_emit.qbeStore(self, ty, value, addr),
            .llvm => llvm_emit.qbeStore(self, ty, value, addr),
        };
    }
    pub fn qbeStoreL(self: *Codegen, value: []const u8, addr: []const u8) CodegenError!void {
        return switch (self.backend) {
            .qbe => qbe_emit.qbeStoreL(self, value, addr),
            .llvm => llvm_emit.qbeStoreL(self, value, addr),
        };
    }
    pub fn qbeStoreImmL(self: *Codegen, imm: i64, addr: []const u8) CodegenError!void {
        return switch (self.backend) {
            .qbe => qbe_emit.qbeStoreImmL(self, imm, addr),
            .llvm => llvm_emit.qbeStoreImmL(self, imm, addr),
        };
    }
    /// wasm32 hedefi (`--target wasm32-wasi`): tek iş parçacıklı, işaretçiler 32-bit (bkz. `llvm_emit.isWasm`).
    pub fn isWasmTarget(self: *const Codegen) bool {
        return self.backend == .llvm and llvm_emit.isWasm(self);
    }

    /// wasm32 iş parçacıklı hedef (ADR-015): yerel M:N havuz çağrıları (`nox_pool_*`) burada da üretilir.
    pub fn isWasmThreads(self: *const Codegen) bool {
        return self.backend == .llvm and llvm_emit.isWasm(self) and llvm_emit.isWasmThreads(self);
    }

    /// M:N çalışma zamanı paylaşımı: LLVM'de her zaman, QBE'de `mn_qbe` iken (bkz. `mn_qbe`). `self.backend == .llvm` olan M:N kapılarının yerini alır.
    pub fn mn(self: *const Codegen) bool {
        return self.backend == .llvm or self.mn_qbe;
    }

    pub fn qbeAtomicAdd(self: *Codegen, addr: []const u8, imm: i64) CodegenError![]const u8 {
        return switch (self.backend) {
            .qbe => if (self.mn_qbe) qbe_emit.qbeAtomicAddCall(self, addr, imm, "add") else qbe_emit.qbeAtomicAdd(self, addr, imm),
            .llvm => llvm_emit.qbeAtomicAdd(self, addr, imm),
        };
    }
    pub fn qbeStoreAtomicL(self: *Codegen, value: []const u8, addr: []const u8) CodegenError!void {
        return switch (self.backend) {
            .qbe => qbe_emit.qbeStoreL(self, value, addr),
            .llvm => llvm_emit.qbeStoreAtomicL(self, value, addr),
        };
    }
    pub fn qbeLoadAtomicL(self: *Codegen, dst: []const u8, addr: []const u8) CodegenError!void {
        return switch (self.backend) {
            .qbe => qbe_emit.qbeLoadL(self, dst, addr),
            .llvm => llvm_emit.qbeLoadAtomicL(self, dst, addr),
        };
    }
    pub fn qbeAtomicSub(self: *Codegen, addr: []const u8, imm: i64) CodegenError![]const u8 {
        return switch (self.backend) {
            .qbe => if (self.mn_qbe) qbe_emit.qbeAtomicAddCall(self, addr, imm, "sub") else qbe_emit.qbeAtomicSub(self, addr, imm),
            .llvm => llvm_emit.qbeAtomicSub(self, addr, imm),
        };
    }
    pub fn qbeLoadUB(self: *Codegen, dst: []const u8, addr: []const u8) CodegenError!void {
        return switch (self.backend) {
            .qbe => qbe_emit.qbeLoadUB(self, dst, addr),
            .llvm => llvm_emit.qbeLoadUB(self, dst, addr),
        };
    }
    pub fn qbeStoreB(self: *Codegen, value: []const u8, addr: []const u8) CodegenError!void {
        return switch (self.backend) {
            .qbe => qbe_emit.qbeStoreB(self, value, addr),
            .llvm => llvm_emit.qbeStoreB(self, value, addr),
        };
    }
    pub fn qbeLoadSB(self: *Codegen, dst: []const u8, addr: []const u8) CodegenError!void {
        return switch (self.backend) {
            .qbe => qbe_emit.qbeLoadSB(self, dst, addr),
            .llvm => llvm_emit.qbeLoadSB(self, dst, addr),
        };
    }
    pub fn qbeLoadUH(self: *Codegen, dst: []const u8, addr: []const u8) CodegenError!void {
        return switch (self.backend) {
            .qbe => qbe_emit.qbeLoadUH(self, dst, addr),
            .llvm => llvm_emit.qbeLoadUH(self, dst, addr),
        };
    }
    pub fn qbeLoadSH(self: *Codegen, dst: []const u8, addr: []const u8) CodegenError!void {
        return switch (self.backend) {
            .qbe => qbe_emit.qbeLoadSH(self, dst, addr),
            .llvm => llvm_emit.qbeLoadSH(self, dst, addr),
        };
    }
    pub fn qbeStoreH(self: *Codegen, value: []const u8, addr: []const u8) CodegenError!void {
        return switch (self.backend) {
            .qbe => qbe_emit.qbeStoreH(self, value, addr),
            .llvm => llvm_emit.qbeStoreH(self, value, addr),
        };
    }
    pub fn qbeLoadUnaligned(self: *Codegen, dst: []const u8, dst_ty: QbeType, mem_ty: QbeType, addr: []const u8) CodegenError!void {
        return switch (self.backend) {
            .qbe => qbe_emit.qbeLoadUnaligned(self, dst, dst_ty, mem_ty, addr),
            .llvm => llvm_emit.qbeLoadUnaligned(self, dst, dst_ty, mem_ty, addr),
        };
    }
    pub fn qbeStoreUnaligned(self: *Codegen, ty: QbeType, value: []const u8, addr: []const u8) CodegenError!void {
        return switch (self.backend) {
            .qbe => qbe_emit.qbeStoreUnaligned(self, ty, value, addr),
            .llvm => llvm_emit.qbeStoreUnaligned(self, ty, value, addr),
        };
    }
    // v2.0 madde 7: `ptr_read_volatile`/`ptr_write_volatile`nin ilkelleri
    // — bkz. plan dosyası §3, `qbeLoadUnaligned`in AYNI dispatch şablonu.
    pub fn qbeLoadVolatile(self: *Codegen, dst: []const u8, dst_ty: QbeType, mem_ty: QbeType, addr: []const u8) CodegenError!void {
        return switch (self.backend) {
            .qbe => qbe_emit.qbeLoadVolatile(self, dst, dst_ty, mem_ty, addr),
            .llvm => llvm_emit.qbeLoadVolatile(self, dst, dst_ty, mem_ty, addr),
        };
    }
    pub fn qbeStoreVolatile(self: *Codegen, ty: QbeType, value: []const u8, addr: []const u8) CodegenError!void {
        return switch (self.backend) {
            .qbe => qbe_emit.qbeStoreVolatile(self, ty, value, addr),
            .llvm => llvm_emit.qbeStoreVolatile(self, ty, value, addr),
        };
    }
    pub fn qbeLoadUBVolatile(self: *Codegen, dst: []const u8, addr: []const u8) CodegenError!void {
        return switch (self.backend) {
            .qbe => qbe_emit.qbeLoadUBVolatile(self, dst, addr),
            .llvm => llvm_emit.qbeLoadUBVolatile(self, dst, addr),
        };
    }
    pub fn qbeLoadSBVolatile(self: *Codegen, dst: []const u8, addr: []const u8) CodegenError!void {
        return switch (self.backend) {
            .qbe => qbe_emit.qbeLoadSBVolatile(self, dst, addr),
            .llvm => llvm_emit.qbeLoadSBVolatile(self, dst, addr),
        };
    }
    pub fn qbeLoadUHVolatile(self: *Codegen, dst: []const u8, addr: []const u8) CodegenError!void {
        return switch (self.backend) {
            .qbe => qbe_emit.qbeLoadUHVolatile(self, dst, addr),
            .llvm => llvm_emit.qbeLoadUHVolatile(self, dst, addr),
        };
    }
    pub fn qbeLoadSHVolatile(self: *Codegen, dst: []const u8, addr: []const u8) CodegenError!void {
        return switch (self.backend) {
            .qbe => qbe_emit.qbeLoadSHVolatile(self, dst, addr),
            .llvm => llvm_emit.qbeLoadSHVolatile(self, dst, addr),
        };
    }
    pub fn qbeStoreBVolatile(self: *Codegen, value: []const u8, addr: []const u8) CodegenError!void {
        return switch (self.backend) {
            .qbe => qbe_emit.qbeStoreBVolatile(self, value, addr),
            .llvm => llvm_emit.qbeStoreBVolatile(self, value, addr),
        };
    }
    pub fn qbeStoreHVolatile(self: *Codegen, value: []const u8, addr: []const u8) CodegenError!void {
        return switch (self.backend) {
            .qbe => qbe_emit.qbeStoreHVolatile(self, value, addr),
            .llvm => llvm_emit.qbeStoreHVolatile(self, value, addr),
        };
    }
    // v2.0 madde 7: `memory_fence()`/`compiler_fence()` — bkz. plan
    // dosyası §2.
    pub fn qbeMemoryFence(self: *Codegen) CodegenError!void {
        return switch (self.backend) {
            .qbe => qbe_emit.qbeMemoryFence(self),
            .llvm => llvm_emit.qbeMemoryFence(self),
        };
    }
    pub fn qbeCompilerFence(self: *Codegen) CodegenError!void {
        return switch (self.backend) {
            .qbe => qbe_emit.qbeCompilerFence(self),
            .llvm => llvm_emit.qbeCompilerFence(self),
        };
    }
    pub fn qbeAlloc(self: *Codegen, dst: []const u8, size: QbeAllocSize, n: usize) CodegenError!void {
        return switch (self.backend) {
            .qbe => qbe_emit.qbeAlloc(self, dst, size, n),
            .llvm => llvm_emit.qbeAlloc(self, dst, size, n),
        };
    }
    pub fn qbeCall(self: *Codegen, dst: ?QbeCallDst, func_text: []const u8, args: []const QbeArg) CodegenError!void {
        if (self.print_acc != null and args.len >= 1 and std.mem.eql(u8, func_text, "$printf")) return self.sinkPrintf(args[0].text, &.{});
        // `str()`/f-string biriktiricisi açıkken sınıf metni stdout'a değil
        // birikime eklenir (`$printf("%s")`nin sinkPrintf yolu ile aynı).
        if (self.print_acc != null and args.len == 1 and std.mem.eql(u8, func_text, "$nox_print_str")) return self.sinkAppendStr(args[0].text);
        return switch (self.backend) {
            .qbe => qbe_emit.qbeCall(self, dst, func_text, args),
            .llvm => llvm_emit.qbeCall(self, dst, func_text, args),
        };
    }
    pub fn qbeCallVariadic(self: *Codegen, dst: ?QbeCallDst, func_text: []const u8, fixed: []const QbeArg, variadic: []const QbeArg) CodegenError!void {
        if (self.print_acc != null and fixed.len >= 1 and std.mem.eql(u8, func_text, "$printf")) return self.sinkPrintf(fixed[0].text, variadic);
        return switch (self.backend) {
            .qbe => qbe_emit.qbeCallVariadic(self, dst, func_text, fixed, variadic),
            .llvm => llvm_emit.qbeCallVariadic(self, dst, func_text, fixed, variadic),
        };
    }
    pub fn qbeFuncHeaderStart(self: *Codegen, ret_ty: ?QbeType, name_text: []const u8) CodegenError!void {
        return switch (self.backend) {
            .qbe => qbe_emit.qbeFuncHeaderStart(self, ret_ty, name_text),
            .llvm => llvm_emit.qbeFuncHeaderStart(self, ret_ty, name_text),
        };
    }
    pub fn qbeFuncParam(self: *Codegen, ty: QbeType, text: []const u8, first: bool) CodegenError!void {
        return switch (self.backend) {
            .qbe => qbe_emit.qbeFuncParam(self, ty, text, first),
            .llvm => llvm_emit.qbeFuncParam(self, ty, text, first),
        };
    }
    pub fn qbeFuncHeaderEnd(self: *Codegen) CodegenError!void {
        return switch (self.backend) {
            .qbe => qbe_emit.qbeFuncHeaderEnd(self),
            .llvm => llvm_emit.qbeFuncHeaderEnd(self),
        };
    }
    pub fn qbeRaw(self: *Codegen, comptime fmt: []const u8, args: anytype) CodegenError!void {
        return switch (self.backend) {
            .qbe => qbe_emit.qbeRaw(self, fmt, args),
            .llvm => llvm_emit.qbeRaw(self, fmt, args),
        };
    }
    /// v1.150.0: `coll[idx]`in (`idx`: `l` temp, sınır denetimi YOK) ÖDÜNÇ-okunan eleman `Value`si.
    pub fn loadListElemValueAt(self: *Codegen, coll: Value, idx: []const u8) CodegenError!Value {
        const byte_off = try self.newTemp();
        try optimizations.emitScaledByteOffset(self, byte_off, idx, qbeSizeOf(coll.elem_qtype));
        const data = try self.emitListData(coll.text);
        const addr = try self.newTemp();
        try self.qbeOp2(addr, .l, "add", data, byte_off);
        const raw = try self.newTemp();
        try self.loadListElem(raw, coll.elem_qtype, addr);
        return abi.valueFromElemDescriptor(raw, coll.elem_qtype, coll.elem_heap_info, coll.elem_is_str, coll.elem_fixed_int);
    }

    /// v2.2.43: taze bir liste bloğunun başlığını kurar: `len`, `cap` ve `data` (= satır içi tampon, `list + LIST_HEADER_SIZE`).
    pub fn emitListHeaderInit(self: *Codegen, list_text: []const u8, len: usize, cap: usize) CodegenError!void {
        try self.qbeStoreImmL(@intCast(len), list_text);
        const cap_addr = try self.newTemp();
        try self.qbeOp2Imm(cap_addr, .l, "add", list_text, @intCast(types.LIST_CAP_OFF));
        try self.qbeStoreImmL(@intCast(cap), cap_addr);
        const inline_addr = try self.newTemp();
        try self.qbeOp2Imm(inline_addr, .l, "add", list_text, @intCast(types.LIST_HEADER_SIZE));
        const data_addr = try self.newTemp();
        try self.qbeOp2Imm(data_addr, .l, "add", list_text, @intCast(types.LIST_DATA_OFF));
        try self.qbeStoreL(inline_addr, data_addr);
    }

    /// v2.2.43 (liste handle yeniden tasarımı): listenin eleman tamponu işaretçisini (`data@16`: satır içi tampon ya da büyümeden sonra ayrı tampon) yükler.
    /// Başlık adresi listenin ömrü boyunca değişmez; elemanlar HER ZAMAN bu işaretçi üzerinden adreslenir (`list + LIST_HEADER_SIZE` varsayımı yoktur).
    /// LLVM'de TBAA `list_data` etiketi: eleman/uzunluk erişimleriyle örtüşmez, döngü içinde yazmaça alınabilir.
    pub fn emitListData(self: *Codegen, list_text: []const u8) CodegenError![]const u8 {
        const addr = try self.newTemp();
        try self.qbeOp2Imm(addr, .l, "add", list_text, @intCast(types.LIST_DATA_OFF));
        const d = try self.newTemp();
        self.setMemTag(.list_data);
        try self.qbeLoadL(d, addr);
        self.setMemTag(.none);
        return d;
    }

    /// Sonraki tek `load`/`store`u TBAA etiketiyle işaretlemek için `mem_tag`i ayarlar; çağıran erişimden hemen sonra `clearMemTag` çağırır.
    pub fn setMemTag(self: *Codegen, tag: MemTag) void {
        self.mem_tag = tag;
    }

    /// Liste elemanı okuma: `.b` (bool) 1 bayt zero-extend (`loadub`), diğerleri tam genişlik.
    pub fn loadListElem(self: *Codegen, dst: []const u8, elem_qtype: QbeType, addr: []const u8) CodegenError!void {
        // v2.1.164: dar (1/2 baytlık) elemanlar da `list_elem` TBAA etiketi taşır; başlık (`list_len`) ile örtüşmediği için LLVM uzunluk yüklemesini
        // döngü dışına çıkarıp sınır denetimini sadeleştirebilir (`sieve`: 24 ms → ?).
        self.setMemTag(.list_elem);
        defer self.setMemTag(.none);
        return switch (elem_qtype) {
            .b => self.qbeLoadUB(dst, addr),
            .sb => self.qbeLoadSB(dst, addr),
            .h => self.qbeLoadUH(dst, addr),
            .sh => self.qbeLoadSH(dst, addr),
            else => self.qbeLoad(dst, elem_qtype, elem_qtype, addr),
        };
    }

    /// `begin` (bir `jnz ... err, ok` satırından HEMEN SONRAKİ yazma konumu) ile şimdiki konum
    /// arasındaki metni (hata bloğu: `err` etiketinden `jmp ok`a kadar) çıktıdan KESİP `cold_blocks`a
    /// taşır; `flushHoistedAllocs` (fonksiyon sonu) bunları son bloğun ARKASINA ekler. Böylece sıcak
    /// yolun hemen ardından `ok` bloğu gelir: sınır kontrolü `bcs err` (alınmayan) + düz akış olur, her
    /// erişimde atlanan hata bloğu için ek bir `b ok` dalı ve I-cache şişkinliği kalmaz.
    pub fn beginCold(self: *Codegen) usize {
        return self.out.writer.end;
    }

    pub fn stashCold(self: *Codegen, begin: usize) CodegenError!void {
        if (!self.alloc_hoist_active) return; // fonksiyon dışı: yerinde bırak
        const w = &self.out.writer;
        if (w.end <= begin) return;
        try self.cold_blocks.appendSlice(self.allocator, w.buffer[begin..w.end]);
        w.end = begin;
    }

    /// Fonksiyon sonunda biriken `alloc`/`alloca` satırlarını giriş bloğunun başına ekler.
    pub fn flushHoistedAllocs(self: *Codegen) CodegenError!void {
        defer {
            self.hoisted_allocs.clearRetainingCapacity();
            self.cold_blocks.clearRetainingCapacity();
            self.alloc_hoist_active = false;
        }
        // Soğuk bloklar son bloğun ARKASINA, kapanış `}`ten ÖNCE eklenir: `}\n` zaten yazıldı, bu yüzden
        // `}\n`i (2 bayt) geri alıp bloklardan SONRA yeniden yaz.
        if (self.cold_blocks.items.len > 0) {
            const w0 = &self.out.writer;
            w0.end -= 2;
            try w0.writeAll(self.cold_blocks.items);
            try w0.writeAll("}\n");
        }
        if (self.hoisted_allocs.items.len == 0) return;
        const w = &self.out.writer;
        const ins = self.alloc_insert_pos;
        const old_end = w.end;
        try w.writeAll(self.hoisted_allocs.items);
        std.mem.rotate(u8, w.buffer[ins..w.end], old_end - ins);
    }

    pub fn qbeRawAll(self: *Codegen, text: []const u8) CodegenError!void {
        return switch (self.backend) {
            .qbe => qbe_emit.qbeRawAll(self, text),
            .llvm => llvm_emit.qbeRawAll(self, text),
        };
    }

    /// Codegen iletilerinin yazıldığı yer (varsayılan stderr).
    diag_sink: report_sink.Sink = report_sink.stderr,
    allocator: std.mem.Allocator,
    out: std.Io.Writer.Allocating,
    /// DENEYSEL (bkz. plan dosyası "`noxc build --release` için deneysel
    /// bir LLVM backend'i"): yukarıdaki `qbeX` dispatch sarmalayıcılarının
    /// `qbe_emit.zig`/`llvm_emit.zig` arasında SEÇTİĞİ hedef. Varsayılan
    /// `.qbe` — `--release` VERİLMEDİĞİ SÜRECE davranış SIFIR değişir.
    backend: Backend = .qbe,
    /// Faz F.4 (bkz. plan dosyası "Gerçek bare-metal boot zinciri"): `Backend`
    /// İLE AYNI "varsayılanlı alan" deseni — `.hosted` VARSAYILAN, `--profile
    /// freestanding` VERİLMEDİĞİ SÜRECE davranış SIFIR değişir. SADECE
    /// `registration.zig`nin `runtimeInitSymbol`ı TARAFINDAN OKUNUR (HANGİ
    /// `$nox_runtime_init*` sembolünün ÇAĞRILACAĞINI seçmek İçİn).
    profile: Profile = .hosted,
    /// v2.1.111 (TODO 5.3): QBE'de çok çekirdekli M:N çalışma zamanı AÇIK mı? Program `spawn`/`async`/çok çekirdekli havuz kullanıyorsa ve hedef hosted ise
    /// ARC artırım/azaltımı atomik çalışma zamanı çağrısına çevrilir ve LLVM'in M:N yolları (havuz, geniş `spawn` argümanları, paylaşımlı kanallar) QBE'de de üretilir.
    mn_qbe: bool = false,
    /// v2.1.82 (TODO 3.5.3 tur 2): LLVM backend'inde SONRAKİ `load`/`store`a eklenecek TBAA etiketi (`.none` = etiketsiz = her şeyle çakışabilir).
    /// Yalnızca liste başlığı uzunluğu (`list_len`) ve liste elemanları (`list_elem`) okuma/yazmaları işaretlenir: bu iki bellek bölgesi asla örtüşmez,
    /// LLVM bu sayede eleman yazımı sonrası uzunluğu yeniden yüklemez / sınır denetimlerini birleştirir. Etiketsiz erişimler (ör. `append` başlık
    /// yazımı, çalışma zamanı çağrıları) her şeyle çakışmayı varsaydığından güvenlidir. Her kullanım `withMemTag` ile tek bir erişimi sarar.
    mem_tag: MemTag = .none,
    /// Mobil kütüphane çıktısı: `$main` yerine `$nox_embed_user_entry`.
    /// Çalışma zamanını başlatmaz; host `nox_app_start` ile verir.
    library_mode: bool = false,
    /// `library_mode` + ayrı init/fini girişleri (bkz. `generateModuleWithMetaSinkSplit`).
    lib_split: bool = false,
    /// UR-002: `--host-abi` (yalnız `lib_split` ile); `nox_host_export_*`/`nox_host_module_*` sarmalayıcılarını üretir.
    host_abi: ?HostAbiOpts = null,
    /// Doluysa LLVM modülünün ilk satırı `target triple` olur.
    llvm_triple: []const u8 = "",
    /// Faz LLVM.2: `llvm_emit.zig`nin kendi kendini onaran `qbeLabel`i
    /// İçin — `true` İKEN geçerli LLVM temel bloğunun HENÜZ bir terminatör
    /// (`br`/`ret`/`unreachable`) ALMADIĞINI işaretler (bkz. bulgu #4:
    /// `registration.zig`nin `end_label` siteleri, QBE'de LEGAL implicit
    /// fallthrough'a GÜVENİR — LLVM'de İLLEGAL, `qbeLabel` bu durumda
    /// örtük bir `br label` EKLER). `.qbe` backend'İ BU ALANI HİÇ OKUMAZ/
    /// YAZMAZ.
    llvm_block_open: bool = false,
    /// v1.142.18: `qbeAlloc` çıktısı giriş bloğuna TOPLANIR (bkz. `flushHoistedAllocs`). QBE'de giriş
    /// bloğu dışındaki `alloc` (ve LLVM'de giriş dışı `alloca`) HER çalıştırmada yığını büyütür
    /// ve fonksiyon dönene kadar geri vermez: döngü içinde `list.append` büyüme yolundaki geçici
    /// slotlar 3M iterasyonda ana yığını taşırıyor (SIGSEGV), 256 KiB fiber yığınında ~20K büyümede.
    /// v1.142.24: "soğuk" (hata) bloklarının çıktıdan kesilip fonksiyon sonuna eklenmesi (bkz. `stashCold`).
    cold_blocks: std.ArrayListUnmanaged(u8) = .empty,
    cold_depth: u32 = 0,
    alloc_insert_pos: usize = 0,
    hoisted_allocs: std.ArrayListUnmanaged(u8) = .empty,
    alloc_hoist_active: bool = false,
    /// Faz LLVM.3/5: `qbeCall`nin (bkz. `llvm_emit.zig`) `declare`-takibi —
    /// LLVM'de bir sembol İçin HEM `declare` HEM `define` bulunması
    /// GEÇERSİZDİR (deneyerek doğrulandı). Bulundu (Faz LLVM.5, `List_
    /// JsonValue_release` GİBİ TEMBEL-kaydedilen sentetik yardımcılarda
    /// GERÇEK bir hata): "bu sembol `self.functions`de (üst-düzey Nox
    /// `def`leri) KAYITLI MI" sorusu YETERSİZDİ — closure/liste-release/
    /// sarmalayıcı GİBİ sentetik fonksiyonlar `self.functions`DE HİÇ
    /// YOK ama YİNE DE `generateModule`nin SONUNDA (`list_release_queue`
    /// GİBİ "sonda tüket" kuyruklarından) TANIMLANACAKLAR — bu YÜZDEN
    /// karar `qbeCall` ZAMANINDA (henüz TÜM `define`ler BİLİNMEDEN)
    /// DEĞİL, `generateModule`nin SONUNDA (Faz LLVM.4/5, TÜM `qbeFuncHeader
    /// Start` çağrıları TAMAMLANDIKTAN SONRA) verilir — bu set İSİM
    /// BAŞINA EN FAZLA BİR `declare` ÜRETİLMESİNİ (tekrar önleme) izler,
    /// LOKAL-mi-DEĞİL-mi kararını VERMEZ (bkz. `llvm_defined_syms`).
    llvm_declared_externs: std.StringHashMapUnmanaged(void) = .empty,
    /// `qbeFuncHeaderStart`nin (bkz. onun belge notu) HER çağrısında
    /// EKLENEN, bu MODÜLÜN `define` EDECEĞİ TÜM sembol adlarının TAM
    /// kümesi — üst-düzey Nox `def`leri, metodlar, closure'lar, liste-
    /// release yardımcıları, sarmalayıcılar DAHİL HER ŞEY (`qbeFuncHeader
    /// Start`tan GEÇMEYEN TEK şey YOK). `generateModule`nin SONUNDAKİ
    /// flush (bkz. o alanın belge notu), bu kümede OLAN bir isim İçin
    /// biriktirilmiş HERHANGİ bir `declare`yi YAZMAZ (declare+define
    /// çakışmasını KESİN olarak önler — TÜM `qbeFuncHeaderStart`lar bu
    /// noktada ZATEN çalışmış OLDUĞUNDAN küme TAMAMDIR).
    llvm_defined_syms: std.StringHashMapUnmanaged(void) = .empty,
    /// `declare` bir MODÜL-seviyesi yapıdır — bir fonksiyon GÖVDESİNİN
    /// (`define ... { ... }`) İÇİNE YAZILAMAZ. `qbeCall` bir gövde
    /// üretimi SIRASINDA çağrıldığından, üretilen `declare` satırları
    /// (İSİM + METİN çifti OLARAK) BURADA biriktirilir; `generateModule`
    /// (Faz LLVM.4/5) TÜM fonksiyon gövdeleri yazıldıktan SONRA, `llvm_
    /// defined_syms`e göre FİLTRELEYEREK `gen.out`a FLUSH eder.
    llvm_pending_declares: std.ArrayListUnmanaged(struct { name: []const u8, line: []const u8 }) = .empty,
    /// Faz LLVM.8: `qbeAlloc`nin (bkz. llvm_emit.zig) mem2reg-dostu alloca
    /// şeması — bir slotun "genel" dst adını (ör. "%t5", TÜM sibling
    /// dosyaların kullandığı AYNI metin) o alloca'nın GERÇEK `ptr`-tipli
    /// LLVM SSA register'ına eşler. `dst` ARTIK bir LLVM SSA değeri OLARAK
    /// TANIMLANMAZ — SADECE bu map'te bir anahtar olarak var olur; adres
    /// asla bir DEĞER olarak KULLANILMADIĞI SÜRECE (yaygın durum: sıradan
    /// yerel değişkenler) alloca mem2reg TARAFINDAN register'a terfi
    /// edilebilir kalır. `qbeFuncHeaderStart` HER fonksiyon-benzeri codegen
    /// girişinde temizler (bkz. onun belge notu).
    llvm_alloca_ptrs: std.StringHashMapUnmanaged([]const u8) = .empty,
    /// Faz T.3: `generateModule`e bir `debug_source_path` VERİLDİYSE `true` —
    /// `genStmts` (TÜM deyim kodgen'inin TEK dağıtım noktası, bkz. `checkStmt`
    /// İLE AYNI T.1 deseni) HER deyimden ÖNCE bir `dbgloc <satır>` (QBE IL,
    /// `.loc <dosya> <satır>` derleyici direktifine düşer — bkz. modül üstü
    /// not) yayınlar. `false` İKEN sıfır ek maliyet/çıktı (v1'de OPT-IN,
    /// `-g` bayrağı OLMADAN varsayılan çıktı DEĞİŞMEZ).
    debug_info: bool = false,
    /// Faz OO.3 (bkz. nox-teknik-spesifikasyon.md §3.84): `genStmts`nin
    /// TEK dağıtım noktasında HER deyimden ÖNCE `stmt.line`a güncellenir
    /// (`debug_info`nin AKSİNE HER ZAMAN AÇIK — `dbgloc` yalnızca debug-
    /// build tanılaması İçİnken, BU `call $nox_raise(...)`in İKİNCİ
    /// argümanı İçİn KOŞULSUZ gereklidir). Derinlemesine iç içe ifade
    /// codegen'i (`genParseOrRaise`/`genIndex`/`genStrIndex`/`genRaise`
    /// GİBİ, KENDİ `line` parametresi TAŞIMAYAN yardımcılar) BUNU okuyarak
    /// hangi KAYNAK satırında olduklarını bilir — HER çağrı zincirine AYRI
    /// bir `line` parametresi EKLEMEK YERİNE (invaziv bir imza değişikliği)
    /// `dbgloc`in AYNI "TEK dağıtım noktasında GÜNCELLE" deseni.
    current_raise_line: i64 = 0,
    functions: std.StringHashMapUnmanaged(FuncSig) = .empty,
    /// Faz HH.4 (bkz. nox-teknik-spesifikasyon.md §3.68): `functions`
    /// (İMZA-YALNIZCA) İLE AYNI anda, AYNI isimlerle doldurulur — ama TAM
    /// `ast.FuncDef`i (gövdesi DAHİL) saklar. `genHttpServe`nin `handle`
    /// fonksiyonunun GÖVDESİNİ (hangi `HttpRequest` alanlarının GERÇEKTEN
    /// okunduğunu tespit etmek İçin) bulabilmesi İÇİN eklendi — `self.
    /// inlinable_funcs`in (yalnızca GG.2'nin inline UYGUN BULDUĞU bir ALT
    /// KÜME) AKSİNE, BURADA TÜM serbest fonksiyonlar saklanır.
    func_defs: std.StringHashMapUnmanaged(ast.FuncDef) = .empty,
    /// GG.20 (bkz. plan dosyası "ASAP güçlendirmesi — Tur 4"): `computeParamEscapes`
    /// (inlining.zig) TARAFINDAN, HERHANGİ bir gövde codegen'İNDEN ÖNCE
    /// BİR KEZ doldurulan `(fonksiyon_adı, parametre_indeksi)` çiftlerinin —
    /// bir SERBEST fonksiyonun O parametresinin, KENDİ gövdesinde DOĞRUDAN
    /// YA DA (YENİ) BAŞKA bir serbest fonksiyona argüman olarak geçip
    /// ONUN karşılık gelen parametresinin (transitif olarak) KAÇMASI
    /// YOLUYLA — KAÇTIĞI KANITLANMIŞ kümesi. `exprHasUnsafeParamUse`
    /// (inlining.zig, GG.16) VE `local_escape.zig`nin escape-kontrol
    /// fonksiyonları (GG.17/18/19) BUNU KULLANARAK "argüman-olarak-geçiş
    /// HER ZAMAN kaçış" katı kuralını İLK KEZ gevşetir.
    escaping_params: effect_graph.NodeSet = .{},
    /// Tek atamayla bilinen bir gövdeye bağlanan func yerelinin adı → o
    /// gövdenin `escaping_params` anahtarı. `rebuildUniqueFuncTargets`
    /// her fonksiyon gövdesi için yeniden kurar. Birden fazla yazım,
    /// parametre veya gövdesi olmayan hedef buraya girmez.
    unique_func_targets: std.StringHashMapUnmanaged([]const u8) = .empty,
    /// `computeParamEscapes`in taradığı gövdeler → parametre sayısı.
    /// Kümede olmayan bir anahtar "kaçmıyor" sayılmaz; yokluk kanıt değildir.
    scanned_param_funcs: std.StringHashMapUnmanaged(u32) = .empty,
    /// `rebuildUniqueFuncTargets`in parametre adlarını modül fonksiyonu
    /// sanmaması için, o an taranan gövdenin parametreleri.
    current_fn_params: []const ast.Param = &.{},
    /// `extern def` bildirimleri — AYRI bir tablo (normal `functions`dan
    /// bağımsız): çağrı sitesi kodgen'i temelde farklıdır (bkz. `genCall`) —
    /// extern fonksiyonlar Nox'un `rt` bağlamını (İlke #6'nın gerektirdiği
    /// açık parametre) ALMAZ ve Nox'un istisna mekanizmasına katılmaz
    /// (bkz. nox-teknik-spesifikasyon.md §3.20).
    extern_functions: std.StringHashMapUnmanaged(FuncSig) = .empty,
    classes: std.StringHashMapUnmanaged(ClassInfo) = .empty,
    /// v2.2.128 (kullanıcı kararı, 2026-11-30): EKLENME sıralı harita — `releaseAllLocals` kapsam sonu bırakma sırası bildirim sırasıdır (önceden hash
    /// yuva sırasıydı: tanımsız, önceki işlevlerin kapasite geçmişine bağlı; Nox kod üreteci bu sırayı üretemiyordu). Yeniden bildirilen ad ilk
    /// konumunda kalır (değer güncellenir); silme `orderedRemove` (sıra korunur).
    vars: std.StringArrayHashMapUnmanaged(VarInfo) = .empty,
    /// Bulundu (bkz. proje belleği "modül-seviyesi global durum" planı):
    /// üst-düzey `var_decl`ların adı → (tip, opak globals-bloğundaki
    /// ofset) eşlemesi — `registration.zig`nin `collectModuleGlobals`ı
    /// TARAFINDAN doldurulur, `expr.zig`/`stmt.zig`nin `.identifier`
    /// okuma/yazma dallarının `self.vars` ISKALADIĞINDA düştüğü YEDEK
    /// tablo.
    /// v2.2.162 (kullanıcı kararı 2026-12-02): bildirim (ilk `var_decl`) sırasıyla — `$nox_deinit_globals` ve `sharedGlobalsKind` gezinmesi
    /// belirlenimci; selfhost Nox kod üreteci aynı sırayı üretir. Önceden `StringHashMap` gezinme sırasıydı (anlam aynı, bırakma sırası değişti).
    module_globals: std.StringArrayHashMapUnmanaged(GlobalVar) = .empty,
    /// `nox_alloc(rt, module_globals_size)` İLE ayrılacak opak bloğun
    /// TOPLAM baytı — `module_globals`teki HER girdi `idx *
    /// FIELD_SLOT_SIZE` ofsetinde (`TAG_SIZE` YOK, bkz. `GlobalVar`nin
    /// belge notu).
    module_globals_size: usize = 0,
    /// Faz 9.0: modül globals'ı TÜM işçiler arasında tek ortak blokta paylaşılıyor (bkz. `registration.sharedGlobalsKind`).
    shared_block_mode: bool = false,
    globals_pinned: bool = false,
    /// Faz 9.0 dilim 3: ad üzerinden yönlendirilen paylaşılan `list[T]` globalleri (yuvada hücre) ve `dict[K, str]` globalleri (sahipli okuma).
    routed_lists: std.StringHashMapUnmanaged(void) = .empty,
    routed_dict_str: std.StringHashMapUnmanaged(void) = .empty,
    /// Faz 9.0 dilim 6: yeniden atanan paylaşılan `str` globalleri (yuvada tek elemanlı hücre; okuma/atama kilit altında).
    routed_strs: std.StringHashMapUnmanaged(void) = .empty,
    /// Faz 9.0 dilim 7: paylaşılan sözlük alanlı sınıf örnekleri (başlangıçta alanları `Dict.shared` olarak işaretlenir) ve bu yüzden TÜM `str`/sınıf değerli sözlük okumalarının SAHİPLİ olduğu kip.
    shared_class_globals: std.StringHashMapUnmanaged(void) = .empty,
    owned_dict_reads: bool = false,
    /// Faz 9.0 F3b: yığın elemanlı (`str`/sınıf/…) liste eleman erişimleri liste bloğu kilidi altında SAHİPLİ yapılır (bkz. `dyn_share.listHeapElems`).
    list_locks: bool = false,
    /// Faz 9.0 F4: iş parçacığı sınırını geçen sınıf/liste/sözlük değerleri (spawn argümanı, kanal öğesi, görev sonucu) geçilmeden ÖNCE yayımlanır.
    dyn_crossing: bool = false,
    /// Faz 9.0 F5: paylaşılan alanlarda/öğelerde closure var — yakalanan yığın değerler closure oluşturulurken yayımlanır ve TÜM sınıflar bariyerli olur.
    dyn_closures: bool = false,
    /// Faz 9.0 F5: yuva bariyerli (sahipli okuma / yayımlayıp kilitli yazma) global `list`/`dict`/sınıf adları ve ortak yuva kilidinin globals bloğundaki ofseti (0 = kilit yok).
    dyn_slot_globals: std.StringHashMapUnmanaged(void) = .empty,
    gslot_lock_offset: usize = 0,
    /// Faz 9.0 F3b: açık liste-değiştirme kilit bağlamı (soğuk hata yolları raise öncesi kilitleri bırakır).
    cold_unlock: ?dyn_share.MutCtx = null,
    /// Faz 9.0 F2: DİNAMİK paylaşım bariyerleri üretilen sınıflar (bkz. `dyn_share.zig`) ve başlangıçta yayımlanacak global örnekler.
    dyn_classes: std.StringHashMapUnmanaged(void) = .empty,
    dyn_publish_globals: std.StringHashMapUnmanaged(void) = .empty,
    /// Faz 9.0: `shared_block_mode` içinde başlangıçta paylaşılan olarak işaretlenecek `dict` globalleri (bkz. `registration.isSharedSafeDict`).
    shared_dict_globals: std.StringHashMapUnmanaged(void) = .empty,
    /// Son terfi etmiş `var_decl`ın `module.body` indeksi (dahil). Bu
    /// indekse KADAR (dahil) olan, terfi etmiş bir globale yazan üst düzey
    /// atamalar/metod çağrıları `$nox_init_globals`e girer; SONRAKİLER
    /// `$main`de, kaynak sırasındaki yerinde kalır. Ayrıntı:
    /// `registration.zig` `collectModuleGlobals`.
    module_global_init_last: usize = 0,
    /// `main` deyimlerinin KAYNAK SIRASI planı (yalnızca modül-global varsa dolu): gevşek deyim koşuları (`loose` listesinin alt dilimleri) ile
    /// `$nox_init_globals` dilimine ait deyimler serpiştirilir; böylece dilim deyimleri aradaki `print`/`try`ten ÖNCE değil, yerinde çalışır.
    main_plan: []const MainPlanItem = &.{},
    /// Faz FF.6.4 (bkz. nox-teknik-spesifikasyon.md §3.65): `genIf`/`genWhile`nin
    /// `checker.zig`'in `FnCtx.narrowed`iyle AYNI DAR örüntüyü (yalnızca
    /// `if x != None:`/`if x == None:`) MEKANİK olarak YANSITAN örtüsü —
    /// kutulanmış bir Optional-ilkel (`HeapKind.boxed_scalar`) İÇİN,
    /// checker'ın statik tipi `T`ye DARALTTIĞI bir gövde İÇİNDE, `genExpr`in
    /// `.identifier` dalı BURADA ADI OLAN bir değişkeni kutunun KENDİSİ
    /// (pointer) YERİNE İÇİNDEKİ ham skaleri (unboxed) DÖNDÜRMELİDİR — HEAP
    /// tiplerin AKSİNE (temsil AYNI, hiçbir codegen değişikliği GEREKMEDİ)
    /// kutulanmış bir skalerin temsili `T`den TAMAMEN FARKLIDIR (pointer vs.
    /// ham değer), bu yüzden codegen'in KENDİSİNİN de "şu an neredeyiz"i
    /// bilmesi GEREKİR.
    narrowed_unbox: std.StringHashMapUnmanaged(void) = .empty,
    /// v2.2.117 (Pulse NOX-TYPE-002): üst düzey koruma `if`lerinden sonra daraltılan modül değişkenleri (checker ile aynı sözdizimsel karar,
    /// `guard_normalize.topLevelGuards`); `genStmts` `in_main` iken koruma deyiminden sonra kutulu olanları `narrowed_unbox`a kalıcı ekler.
    top_guards: @import("../typecheck/guard_normalize.zig").TopGuards = .empty,
    /// Faz GG.5 (manuel LICM — bkz. nox-teknik-spesifikasyon.md §3.66):
    /// `str`-tipli, bir döngü gövdesi İÇİNDE HİÇ yeniden atanmayan bir
    /// isim `s[i]` İLE indekslendiğinde, `genStrIndex`in sınır kontrolü
    /// İçin GEREKTİRDİĞİ `strlen(s)` HER erişimde YENİDEN çağrılmak
    /// YERİNE döngüye girmeden HEMEN ÖNCE BİR KEZ hesaplanıp burada
    /// (isim → önceden hesaplanmış QBE temp'i) SAKLANIR. `genWhile`/
    /// `genForRange`/`genForList` `enterStrLenCacheScope`/
    /// `exitStrLenCacheScope` ÇİFTİYLE bu haritayı KENDİ gövdeleri
    /// SÜRESİNCE doldurup TEMİZLER (iç içe döngüler, dış döngünün
    /// ÖNCEDEN eklediği bir GİRİŞİ TEKRAR eklemez/silmez — bkz.
    /// `enterStrLenCacheScope`in belge notu).
    str_len_cache: std.StringHashMapUnmanaged([]const u8) = .empty,
    /// Bulundu (bkz. proje belleği "UTF-8 farkındalığı" görevi): `s[i]`
    /// ARTIK codepoint-tabanlı (`nox_str_char_at`, `Utf8View` İLE O(i)
    /// yürür) — GERÇEK ölçümle bir benchmark'ın (`str_index_loop_licm.nox`,
    /// tamamen ASCII, sıralı erişim) ~30 saniyeye çıktığı görüldü (ÖNCEDEN
    /// O(1) bayt erişimiydi). `str_len_cache`İLE AYNI YAŞAM DÖNGÜSÜ
    /// (`enterStrLenCacheScope`/`exitStrLenCacheScope`, AYNI `added_names`)
    /// — döngüye girmeden HEMEN ÖNCE, döngü-değişmez bir `str` tabanının
    /// TAMAMEN ASCII olup OLMADIĞI BİR KEZ hesaplanır (isim → 0/1'lik QBE
    /// temp'i). `genStrIndex`, bu önbellek DOLUYSA (yani `str_len_cache`
    /// GİBİ hoisted bir döngü bağlamındaysa) çalışma-zamanı bir dal İLE:
    /// ASCII İSE ESKİ O(1) HAM bayt erişimini İNLINE eder (perf regresyonu
    /// YOK), DEĞİLSE doğru ama YAVAŞ `nox_str_char_at`e düşer.
    str_ascii_cache: std.StringHashMapUnmanaged([]const u8) = .empty,
    /// Faz GG.9 (kanıtlanabilir sınır-içi erişimlerde bounds-check elemesi
    /// — bkz. nox-teknik-spesifikasyon.md §3.66): `for i in range(len(xs)):
    /// ... xs[i] ...` deseninde `i`nin `[0, len(xs))` ARALIĞINDA olduğu
    /// döngünün KENDİ `range(len(xs))` sınırından ZATEN KANITLANMIŞTIR —
    /// `genIndex`/`genStrIndex`nin AYRICA ürettiği sınır kontrolü (karşılaştırma
    /// + `IndexError` dalı) GEREKSİZDİR. `genForRange`, TAM OLARAK bu deseni
    /// (`f.iterable == range(len(<isim>))`, `<isim>` VE döngü değişkeninin
    /// gövde İÇİNDE HİÇ yeniden atanmadığı, hiçbir iç içe closure OLMADIĞI —
    /// `str_len_cache`in AYNI güvenlik disipliniyle) TESPİT EDİLDİĞİNDE bu
    /// alanı doldurup döngü BİTTİĞİNDE ESKİ değere geri YÜKLER (iç içe
    /// döngüler, tıpkı `str_len_cache` gibi, DOĞRU şekilde gölgelenir/
    /// geri yüklenir). Hem `list[T]` (`genIndex`) hem `str` (`genStrIndex`)
    /// indekslemesi TARAFINDAN kontrol edilir — heap türünden BAĞIMSIZ TEK
    /// bir bağlam yeterlidir (`obj.heap` ZATEN o dalda BİLİNİYOR).
    bounds_elide_ctx: ?BoundsElideCtx = null,
    /// v2.0.3: `i = 0; while i < n: ... i = i + 1` indeksinin gövde içinde
    /// negatif olamayacağı kanıtı (`normalizeNegativeIndex` sar/and/add
    /// dizisini atlar). İç içe döngüler yığıta itilir.
    nonneg_names: [8][]const u8 = undefined,
    nonneg_len: u32 = 0,
    /// v2.0.3: döngüye girmeden bir kez yüklenen `list[list[T]]` satır
    /// işaretçileri (`a[i]`, `i` ve `a` gövdede yeniden atanmıyorsa).
    /// İç döngü `a[i][k]`yi bu değere indirger.
    hoisted_rows: [8]HoistedRow = undefined,
    hoisted_len: u32 = 0,
    /// Darboğaz analizi bulgu #3 (bkz. benchmarks/RESULTS.md, 2026-07-22):
    /// `<isim> % <tam-sayı-sabiti>` biçimindeki SAF alt-ifadelerin ORTAK-alt-
    /// ifade eliminasyonu (CSE) önbelleği — anahtar `"<slot>#<bölen>"`
    /// (İSİM DEĞİL, `VarInfo.slot` — bkz. AŞAĞIDAKİ "neden slot" notu),
    /// değer o hesaplamanın SONUCUNU tutan QBE geçici (temp) adı + qtype.
    ///
    /// **Neden isim değil slot?** `genInlinedCall`, callee'nin parametre/
    /// yerellerini `self.vars`ta AYNI isimle (ör. `pick(i: int)`nin `i`si,
    /// `string_passing.nox`daki ÇAĞRI sitesinin KENDİ `i`siyle TESADÜFEN
    /// AYNI isim) ama FARKLI bir slotla GÖLGELER (bkz. onun 2. adımı). İsimle
    /// anahtarlamak, callee İÇİNDEKİ "i" İLE caller'ın "i"sini YANLIŞLIKLA
    /// AYNI önbellek girdisine eşler (İKİSİ FARKLI DEĞİŞKENLERDİR) — bu YÜZDEN
    /// HER zaman `self.vars.get(name).?.slot` üzerinden anahtarlanır, bu
    /// GÖLGELEME sırasında OTOMATİK olarak DOĞRU (çakışmasız) ayrışır.
    ///
    /// **Dominance/SSA-uygunluk DİSİPLİNİ (bkz. AGENTS.md İlke #7 — HER
    /// optimizasyon KANITLANABİLİR güvenli OLMALI):** bir slot İçin BURADA
    /// tutulan bir QBE temp'i, YALNIZCA onu ÜRETEN talimatın, BU değerin
    /// OKUNDUĞU HER çalışma-zamanı yolunda GERÇEKTEN çalıştığı KANITLANABİLİRSE
    /// (dominance) güvenlidir. Bu DOSYADAKİ 4 dokunma noktası bunu SAĞLAR:
    /// (1) `genBinary`nin `.mod` dalı: SADECE POPÜLE eder/okur, hiçbir
    ///     dal-atlama YAPMAZ (aynı düz-akış içinde, sıradaki deyimler
    ///     KOŞULSUZ aynı talimatın ARDINDAN çalışır — bkz. modül üstü not,
    ///     "genStmts TEK özyinelemeli dağıtım noktası").
    /// (2) `genStmts`in `.assign`/`.var_decl` dalları: hedef isme YENİDEN
    ///     atama, o SLOT İçin ÖNCEKİ TÜM önbellek girdilerini GEÇERSİZ KILAR
    ///     (bkz. `modCacheInvalidateName`).
    /// (3) `genIf`: HER dalın (then/elif/else) gövdesi İşlenmeden ÖNCE
    ///     önbellek ANLIK GÖRÜNTÜSÜ (snapshot) alınır, gövde BİTTİKTEN SONRA
    ///     o GÖRÜNTÜYE GERİ YÜKLENİR — bir dalın KENDİ İÇİNDE hesapladığı
    ///     (veya geçersiz kıldığı) HİÇBİR ŞEY kardeş dallara/if SONRASINA
    ///     SIZMAZ (o dal ÇALIŞMAMIŞ OLABİLİR). Buna KARŞILIK `f.cond`/
    ///     `ec.cond`nin KENDİSİ ANLIK GÖRÜNTÜLENMEZ — bir if/elif zincirinde
    ///     HER koşul, ONA erişilen HER yolda KOŞULSUZ değerlendirilir (bir
    ///     SONRAKİ elif'e/else'e ULAŞMAK için ÖNCEKİ TÜM koşulların
    ///     değerlendirilmiş OLMASI GEREKİR) — bu YÜZDEN koşul-değerlendirmesi
    ///     if/elif zincirinin TAMAMI BOYUNCA GÜVENLE KALICIDIR (`pick`nin
    ///     `if i%3==0` VE `if i%3==1`nin İKİSİ de ÜST DÜZEY, bu YÜZDEN İKİNCİ
    ///     kontrol BİRİNCİNİN ÖNBELLEĞİNİ YENİDEN KULLANIR).
    /// (4) `genWhile`/`genForRange`/`genForList`: gövde İşlenmeden ÖNCE HEM
    ///     anlık görüntü alınır HEM DE gövde İÇİNDE (`collectReassignedNames`
    ///     ile) yeniden atanan HER isim (VE `for` döngülerinin KENDİ döngü
    ///     değişkeni — bu, `.assign` AST düğümünü BAYPAS EDEN DOĞRUDAN QBE
    ///     yayını İLE artırıldığından AYRICA) ÖNCEDEN geçersiz KILINIR — bir
    ///     döngüden ÖNCEKİ bayat bir değerin, gövdenin KENDİ yeniden-atamadan
    ///     ÖNCEKİ İLK kullanımında YANLIŞLIKLA yeniden kullanılıp SONRAKİ
    ///     yinelemelerde de (AYNI talimat TEKRAR çalıştığından) BAYAT KALMASINI
    ///     ÖNLER; gövde BİTTİĞİNDE (döngü SIFIR KEZ de çalışmış OLABİLECEĞİNDEN)
    ///     anlık görüntüye GERİ YÜKLENİR.
    /// (5) `genInlinedCall`: parametre slotlarına ARGÜMAN YAZILDIKTAN HEMEN
    ///     SONRA (bu yazma da BİR `.assign` AST düğümünü BAYPAS EDER) o
    ///     slotların önbellek girdileri GEÇERSİZ KILINIR — hem YİNELENEN
    ///     çağrılarda (ör. bir döngü İÇİNDE) BAYAT bir argüman değerinin
    ///     YENİDEN kullanılmasını, hem de callee'nin KENDİ üst-düzey
    ///     kodunun ÜRETTİĞİ (dominance-GÜVENLİ) bir girdinin, splice
    ///     BİTİMİNDEN SONRA `self.vars` ESKİ (caller'ın) eşlemesine geri
    ///     DÖNMESİNE RAĞMEN önbellekte KALMASI ZARARSIZDIR (slot ANAHTARI
    ///     SAYESİNDE caller'ın KENDİ, FARKLI slotlu değişkeniyle ASLA
    ///     ÇAKIŞMAZ) — bu, `compute`nin `pick(i)`nin İÇİNDE hesaplanan
    ///     `i%3`i, splice SONRASI KENDİ `if i%3==0` kontrolünde YENİDEN
    ///     KULLANMASINI SAĞLAYAN TAM OLARAK BUDUR (üç KEZ hesaplanan
    ///     `i%3`, BİR KEZE İNER).
    mod_cache: std.StringHashMapUnmanaged(ModCacheEntry) = .empty,
    temp_counter: usize = 0,
    label_counter: usize = 0,
    /// (bkz. `qbeLabel`in belge notu): en son `self.qbeLabel(...)` çağrısına
    /// geçirilen etiket — bir alt-ifadenin (ör. `genExpr(b.right.*)`)
    /// KENDİSİ ek dallanma/etiket üretebileceğinden (iç içe bir `and`/`or`,
    /// bir istisna kontrolü, vb.), o alt-ifadeyi ÜRETMEYE BAŞLARKEN
    /// yazılan etiketin, ÜRETİM BİTTİĞİNDE HÂLÂ "şu anki blok" OLDUĞU asla
    /// VARSAYILAMAZ — bir `phi`nin GERÇEK önceli DAİMA bu alanın, o alt-
    /// ifade üretildikten HEMEN SONRAKİ değeridir.
    current_label: []const u8 = "",
    string_counter: usize = 0,
    string_data: std.ArrayListUnmanaged(StringDatum) = .empty,
    /// v2.1.76 (TODO 3.5.3 #2): yakalamasız üst-düzey işlev değerleri için statik (pinned) kapanış verisi — `<ad>__fnval_static` sembolleri (tekrarsız).
    fnval_static: std.StringArrayHashMapUnmanaged(void) = .empty,
    next_class_id: usize = 1,
    /// Faz 7 (tekli kalıtım): `registration.computeInheritingClasses`
    /// tarafından, HERHANGİ bir sınıf kaydedilmeden ÖNCE BİR KEZ doldurulur
    /// — bkz. onun belge notu ("ileri bilgi problemi"nin çözümü).
    inheriting_classes: std.StringHashMapUnmanaged(void) = .empty,
    /// R2-C.1/C.2: düz enum (payload'sız varyantlar) sınıf adları — değerleri tahsissiz `int` etiketidir (bkz. `registration.classTypeInfo`).
    flat_enums: std.StringHashMapUnmanaged(void) = .empty,
    /// Çoklu kalıtım bileşenlerinin alan/vtable renklendirmesi (bkz. `mi_layout.zig`); mixin yoksa boş.
    mi: mi_layout.MiInfo = .{},
    /// v1.142.0 (bkz. nox-teknik-spesifikasyon.md §3.240): referans
    /// döngüsüne KATILABİLEN (tip-düzeyi graf üzerinde kendisine dönen bir
    /// yol OLAN) sınıfların adları — `layout.computeCyclicClasses`
    /// tarafından, TÜM sınıflar kaydedildikten SONRA BİR KEZ doldurulur.
    /// `genClassRelease` `nox_cycle_possible_root`u YALNIZCA bu kümedeki
    /// sınıflar İçin yayınlar.
    cyclic_classes: std.StringHashMapUnmanaged(void) = .empty,
    /// B1/I2 (2.3): `genClassRelease` gövdesinde (alan release'leri) `true`: orada sınıf release'leri derinlik-korumalı `nox_rc_release_enqueue_fixed` üzerinden gider (uzun zincirlerde yığın taşmasını önler, GG.24).
    /// Kullanıcı kodundaki kapsam çıkışı/alan üzerine yazma release'leri `false` iken `$Sınıf_release`i DOĞRUDAN çağırır (derinlik her zaman 0'dan başlar; ara çağrı ve derinlik muhasebesi atlanır).
    in_class_release: bool = false,
    /// Faz 7: `genMethod` TARAFINDAN, o metodun AİT olduğu sınıfın adıyla
    /// set edilir — `super()`in (bkz. `calls.zig`nin `genSuperMethodCall`ı)
    /// taban sınıfı bulması İçin.
    current_self_class: ?[]const u8 = null,
    /// `list[T]`nin elemanları heap-yönetimliyken (sınıf/iç içe liste) gereken
    /// `$List_<mangled>_release` fonksiyonlarının TEMBEL kaydı — `string_data`
    /// gibi kodgen sırasında keşfedilir, `generateModule`nin sonunda TÜKETİLİR
    /// (işlenirken YENİ iç içe ihtiyaçlar keşfedilebileceğinden bir kuyruk).
    list_release_seen: std.StringHashMapUnmanaged(void) = .empty,
    list_release_queue: std.ArrayListUnmanaged(struct { name: []const u8, info: ElemHeapInfo }) = .empty,
    /// list[T] için derin yapısal eşitlik (bkz. görev "list/class için derin
    /// yapısal eşitlik") — `$List_<mangled>_eq(rt, a, b) w` fonksiyonlarının
    /// TEMBEL kaydı. `list_release_queue` ile AYNI desen (kuyruk + görülenler
    /// kümesi), ama AYRI bir mangling şeması kullanır (`eqMangleFor`):
    /// release yalnızca heap-yönetimli (sınıf/iç içe liste) elemanları önemser
    /// (str/int/float/bool AYNI "prim" kovasına düşer, release'leri hiç
    /// gerekmediğinden), eşitlik ise HER eleman türü için FARKLI bir
    /// karşılaştırma operasyonu (str→strcmp, int/float/bool→ceq*) gerektirir —
    /// bu yüzden `str` ile `int` burada AYRI mangled adlara sahiptir.
    list_eq_seen: std.StringHashMapUnmanaged(void) = .empty,
    list_eq_queue: std.ArrayListUnmanaged(struct { name: []const u8, elem_qtype: QbeType, elem_heap_info: ?*const ElemHeapInfo, elem_is_str: bool }) = .empty,
    /// v2.1.111: `dict[K, V] == dict[K, V]` için `$Dict_<mangled>_eq` fonksiyonlarının TEMBEL kaydı (`list_eq_*` deseni).
    dict_eq_seen: std.StringHashMapUnmanaged(void) = .empty,
    dict_eq_queue: std.ArrayListUnmanaged(struct { name: []const u8, info: *const DictInfo }) = .empty,
    /// `print(list[T]/sınıf)` görüntülemesinin (bkz. `internFmtString`) sınıf/
    /// alan adı gibi derleme-zamanı sabit metinlerden ürettiği `printf` format
    /// dizesi sembolleri — `string_data`den FARKLI olarak pinned-refcount
    /// başlığı TAŞIMAZLAR (asla bir Nox `str` DEĞERİ olarak dolaşmazlar).
    fmt_counter: usize = 0,
    fmt_data: std.ArrayListUnmanaged(StringDatum) = .empty,
    /// v1.167.0: `print` ailesi (`genPrintFragment` & kardeşleri) `$printf` yerine bu yığın yuvasındaki ARC `str` birikimine EKLEME yapar —
    /// `str(list)` / `repr(x)` / f-string `{xs}` için AYNI yapısal yazdırıcı yeniden kullanılır (bkz. `genReprString`).
    print_acc: ?[]const u8 = null,
    /// v1.169.0: bir sonraki argüman-değerlendirme noktasının tüketeceği kaynak-sırası permütasyonu (bkz. `ast.Call.eval_order`, `takeEvalOrder`).
    pending_eval_order: ?[]const u8 = null,
    /// Faz 21 aşama 4: her `spawn <çağrı>` çağrı sitesi için üretilecek
    /// `$spawn_wrap_N(l %argp) l` sarmalayıcılarının TEMBEL kaydı —
    /// `list_release_queue` ile AYNI desen, `generateModule`nin sonunda
    /// tüketilir (bkz. `genSpawnWrapper`).
    spawn_wrapper_counter: usize = 0,
    spawn_wrappers: std.ArrayListUnmanaged(SpawnWrapperSpec) = .empty,
    /// stdlib fazı §D.1.6 — `spawn_wrapper_counter`/`spawn_wrappers` İLE
    /// AYNI desen, `nox.http.serve` çağrı siteleri İÇİN.
    http_serve_wrapper_counter: usize = 0,
    http_serve_wrappers: std.ArrayListUnmanaged(HttpServeWrapperSpec) = .empty,
    /// Faz B.5 + C.3: `nox.reflect`in imza/constructor metadata yerleşiklerinden
    /// BİRİ çağrıldıysa `true` — `decorators.zig`nin ilgili tabloları/
    /// erişimcileri YALNIZCA o zaman üretilir.
    uses_reflect_meta: bool = false,
    /// Faz "sunucu-tarafı WebSocket Upgrade": `http_serve_wrapper_counter`/
    /// `http_serve_wrappers` İLE AYNI desen, `nox.http.serve_ws*` çağrı
    /// sitelerinin `ws_handle`i İçİn (bkz. `HttpServeWsWrapperSpec`in
    /// belge notu).
    http_serve_ws_wrapper_counter: usize = 0,
    http_serve_ws_wrappers: std.ArrayListUnmanaged(HttpServeWsWrapperSpec) = .empty,
    /// Faz BB.4 — `spawn_wrapper_counter`/`spawn_wrappers` İLE AYNI desen,
    /// `nox.thread.start` çağrı siteleri İÇİN (bkz. `ThreadWrapperSpec`in
    /// belge notu).
    thread_wrapper_counter: usize = 0,
    thread_wrappers: std.ArrayListUnmanaged(ThreadWrapperSpec) = .empty,
    /// Faz MN.7a — `thread_wrapper_counter`/`thread_wrappers` İLE AYNI
    /// desen, `nox.thread.pool_run` çağrı siteleri İçİN (bkz.
    /// `PoolRunWrapperSpec`in belge notu).
    pool_run_wrapper_counter: usize = 0,
    pool_run_wrappers: std.ArrayListUnmanaged(PoolRunWrapperSpec) = .empty,
    /// Faz DD.1 — `thread_wrapper_counter`/`thread_wrappers` İLE AYNI
    /// desen, `nox.http.serve_multicore` çağrı siteleri İÇİN (bkz.
    /// `HttpServeMulticoreWorkerSpec`in belge notu).
    http_serve_multicore_worker_counter: usize = 0,
    http_serve_multicore_workers: std.ArrayListUnmanaged(HttpServeMulticoreWorkerSpec) = .empty,
    /// Faz U.4.3: checker'ın hesapladığı closure yakalama (capture) listeleri
    /// — anahtar `"<dış_yol>.<iç_isim>"` (bkz. `checker.zig`nin `ClosureInfo`si,
    /// `Checker.closure_infos`), DEĞER yalnızca yakalanan İSİMLER (tipleri
    /// codegen KENDİSİ, dış fonksiyonun O ANKİ `self.vars`ından türetir —
    /// bkz. `genNestedFuncDef`in belge notu, checker<->codegen ARASINDA
    /// bir `Type`↔`TypeInfo` dönüştürücüsüne gerek KALMAZ).
    closure_infos: std.StringHashMapUnmanaged([]const []const u8) = .empty,
    /// `defer CALL` — checker'ın (`checkDeferStmt`) ÜRETTİĞİ sentetik closure
    /// adı, anahtar `@intFromPtr(d.call.callee)` (bkz. `ast.DeferStmt`nin
    /// belge notu — `Checker.defer_synthetic_names` İLE AYNI TİP/anahtar,
    /// DOĞRUDAN `main.zig` TARAFINDAN kopyalanmadan aktarılır).
    defer_synthetic_names: std.AutoHashMapUnmanaged(usize, []const u8) = .{},
    /// Bulundu (bkz. proje belleği "from-import class type annotations"
    /// görevi): `checker.zig`nin `Checker.from_imports`iyle AYNI TİP/anahtar
    /// (`from X import Y` İLE bağlanan ÇIPLAK yerel isim → mangled sembol
    /// adı) — DOĞRUDAN `main.zig` TARAFINDAN kopyalanmadan aktarılır
    /// (`closure_infos`/`defer_synthetic_names` İLE AYNI desen). Checker
    /// TİP ifadelerini (`ast.TypeExpr.simple`) kendi çözümlemesi İçin
    /// `from_imports`e BAKARAK çözer AMA AST düğümünü (`.simple = "Widget"`)
    /// YERİNDE MANGLED isme (`"helper_Widget"`) YENİDEN YAZMAZ (`ast.Call.
    /// callee: *Expr`nin AKSİNE, `ast.Param.type_expr`/`ast.VarDecl.
    /// type_expr` DÜZ DEĞER alanlarıdır — DeferStmt'in belge notundaki AYNI
    /// "değer olarak akar, in-place güncelleme codegen'e GÖRÜNMEZ" kısıtı) —
    /// bu YÜZDEN codegen'in KENDİ (bağımsız) `resolveType`i de AYNI haritaya
    /// İHTİYAÇ DUYAR (`registration.zig`nin `resolveType`inin `.simple`
    /// dalına bkz.).
    from_imports: std.StringHashMapUnmanaged([]const u8) = .{},
    /// Bulundu (Aether NOX_LIMITATIONS.md madde 13 — çapraz-modül sınıf
    /// kalıtımı): `ast.ClassDef.base` DA (`from_imports`in belge notundaki
    /// AYNI "değer olarak akar, in-place güncelleme codegen'e GÖRÜNMEZ"
    /// kısıtına TABİ) `from X import Base` İLE bağlanan ÇIPLAK bir isim
    /// OLABİLİR — checker.zig'in `registerClassSignatures`i (ZATEN
    /// `self.from_imports` geri-düşüşüyle) HER sınıf İçİn DOĞRU çözülmüş
    /// taban adını HESAPLAR (`Checker.classes[cd.name].base`), bu harita
    /// (`class_name → resolved_base_name`, SADECE taban sınıfı OLANLAR
    /// İçİn) `main.zig` TARAFINDAN DOĞRUDAN o haritadan türetilip aktarılır
    /// — codegen KENDİ (potansiyel olarak CHECKER'ınkinden SAPAN, §3.216'nın
    /// AYNI tuzağı) bir çözümleme YENİDEN UYGULAMAZ, SADECE OKUR
    /// (`registration.zig`nin `resolveClassBase`ına bkz.).
    resolved_bases: std.StringHashMapUnmanaged([]const u8) = .{},
    /// Faz NN.2 (bkz. proje belleği "nyx v2 limitasyon listesi doğrulaması"):
    /// `checker.zig`nin `Checker.module_aliases`iyle AYNI TİP/anahtar (bir
    /// modül takma adı → hedef modülün TAM segment dizisi, ör. `import
    /// nox.http as h` sonrası `"h"` → `["nox","http"]`) — `from_imports`
    /// İLE AYNI DESEN, `main.zig` TARAFINDAN DOĞRUDAN aktarılır. `resolveType`in
    /// `.qualified` dalı, checker'ın `typeExprToType`indeki AYNI alias-ikame
    /// + mangling mantığını (`substituteAlias`/`tryResolveQualifiedCall`)
    /// tekrarlamak İçin BUNA İHTİYAÇ duyar — `ast.TypeExpr.qualified`
    /// (`Param.type_expr`/`VarDecl.type_expr` GİBİ düz değer alanlarında
    /// saklanır) checker TARAFINDAN YERİNDE mangled forma YENİDEN
    /// YAZILMADIĞINDAN (`from_imports`in belge notundaki AYNI kısıt).
    module_aliases: std.StringHashMapUnmanaged([]const []const u8) = .{},
    /// Şu an derlenen fonksiyonun `defer`-yığını POINTER'ını TUTAN QBE geçici
    /// değişkenin adı (`fnBodyHasDefer` `true` DÖNDÜĞÜNDE ayarlanır, aksi
    /// halde `null`) — `current_ret_qtype` İLE AYNI "fonksiyon-başına durum"
    /// deseni (bkz. `genDeferStmt`/TÜM 5 çıkış noktası).
    current_defer_list: ?[]const u8 = null,
    /// Şu an derlenen fonksiyonun/metodun/iç içe `def`in "yolu" — checker'ın
    /// `FnCtx.path`i İLE BİREBİR AYNI FORMÜLLE hesaplanır (üst-düzey: kendi
    /// adı; metod: `"Sınıf.metod"`; iç içe: `"<dış_yol>.<iç_isim>"`) —
    /// `closure_infos`i DOĞRU anahtarla aramak İÇİN checker İLE TUTARLI
    /// olmalıdır.
    current_path: []const u8 = "",
    /// `SpawnWrapperSpec`/`HttpServeWrapperSpec` İLE AYNI "TEMBEL kayıt,
    /// sonda tüket" deseni — bir iç içe `def`in gövdesi, DIŞ fonksiyonun
    /// KENDİ derlemesi SIRASINDA DEĞİL, `generateModule`nin SONUNDA (bkz.
    /// onun ilgili `while` döngüsü) AYRI bir QBE fonksiyonu olarak derlenir.
    closure_funcs: std.ArrayListUnmanaged(ClosureFuncSpec) = .empty,
    /// Faz C.1b: bağlı-metod trampoline kayıtları (bkz. `BoundMethodSpec`).
    bound_method_specs: std.ArrayListUnmanaged(BoundMethodSpec) = .empty,
    bound_method_seen: std.StringHashMapUnmanaged(void) = .empty,
    /// Serbest fonksiyon adlarının (ve `"ClassName___init__"` biçimindeki
    /// kurucu sembollerinin) kümesi — YALNIZCA (transitif olarak) ASLA bir
    /// istisna FIRLATAMAYACAKLARI KANITLANMIŞ olanlar (bkz.
    /// `computeMustNotRaise`in belge notu, performans fazı: `nox_exception_
    /// pending` çağrıları `fib`-tarzı özyinelemeli kodda örneklerin ~%49'unu
    /// oluşturuyordu). `genCall`/`genConstruct` bu kümedeki bir çağrı
    /// SONRASI `emitExceptionCheck`i ATLAR. Metod çağrıları (`obj.method()`)
    /// BU KÜMEYE HİÇ GİRMEZ (bkz. `computeMustNotRaise`in "muhafazakâr"
    /// notu) — her zaman kontrol edilirler, bu yüzden bu alan yalnızca
    /// serbest fonksiyon/kurucu sembolleri içerir.
    must_not_raise: std.StringHashMapUnmanaged(void) = .empty,
    /// v2.0: `print` için o an açılmakta olan sınıf adları (kendine gönderme yapan sınıflarda — ör. `JsonValue` — sonsuz
    /// satır içi özyinelemeyi keser; bkz. `genPrintClass`).
    print_class_stack: std.ArrayListUnmanaged([]const u8) = .empty,
    /// v1.142.15: yığın NESNELERİNİ (alan/eleman/dict ataması, mutasyonlu metod, bilinmeyen/
    /// IO çağrıları) HİÇ DEĞİŞTİRMEDİĞİ KANITLANAN (geçişli) fonksiyon/metod sembolleri —
    /// bkz. `markBorrowedAliasLocals`.
    heap_readonly: std.StringHashMapUnmanaged(void) = .empty,
    /// B1/I6: taşıma noktaları (kaynak metindeki tanımlayıcı olayının `@intFromPtr(name.ptr)` anahtarı). `move_sites`: taze-bağlı yerellerin kalıcı kümesi; `active_param_moves`: yalnızca bir inline
    /// ayrıştırma (splice) süresince, taze geçici argümanla beslenen parametreler için etkin. Bkz. `optimizations.zig` blok notu.
    move_sites: std.AutoHashMapUnmanaged(usize, void) = .empty,
    active_param_moves: std.AutoHashMapUnmanaged(usize, void) = .empty,
    /// B1/I6 (devam): basit olmayan ama istisna fırlatmaz (`init_is_safe`) `__init__`lerde, gövdede üst düzey bir `self.f = p`/`xs.append(p)`/... ile SON kullanımda tüketilen heap parametreleri.
    /// `consumed[k]`: k. `__init__` parametresi tüketilir; `keys`: tüketim noktalarının tanımlayıcı anahtarları. Kurucu çağrısı bu sınıf için `___init___c` (tüketen) klonunu çağırır: taze argüman devredilir,
    /// takma ad argüman çağıranda retain edilir; klonda tüketim noktaları retain yapmaz. Normal `___init__` sembolü (super().__init__ ve diğer çağıranlar) ödünç sözleşmesiyle aynen kalır.
    init_consumed: std.StringHashMapUnmanaged(InitConsume) = .empty,
    consuming_clone: bool = false,
    /// Tüketen klonun (`___init___c`) en az bir çağrı sitesi üretilen sınıflar / klonu zaten üretilenler (klon sonda, yalnızca gerekirse üretilir).
    init_clone_needed: std.StringHashMapUnmanaged(void) = .empty,
    init_clone_emitted: std.StringHashMapUnmanaged(void) = .empty,
    /// B1/I6 (genel işlevler/metodlar): `func_consumed[anahtar]` — anahtar serbest işlevde adı, metodda `Sahip_metod`. Tüketen klon (`<sembol>_c`) tüketilen parametreleri SAHİPLİ yerel gibi ele alır (çıkışlarda kalan değer bırakılır).
    func_consumed: std.StringHashMapUnmanaged(InitConsume) = .empty,
    func_clone_needed: std.StringHashMapUnmanaged(void) = .empty,
    func_clone_emitted: std.StringHashMapUnmanaged(void) = .empty,
    /// Faz GG.2 (bkz. nox-teknik-spesifikasyon.md §3.67): "inline edilebilir"
    /// KANITLANMIŞ serbest fonksiyonların (isim → AST gövdesi) haritası —
    /// `computeInlinableFunctions` tarafından doldurulur, `prepareInlineSites`
    /// tarafından OKUNUR (bir çağrı sitesinin `.identifier`i BU haritada
    /// VARSA, o site inline-adayı olarak KAYDEDİLİR).
    inlinable_funcs: std.StringHashMapUnmanaged(ast.FuncDef) = .empty,
    /// Faz GG.2: (transitif olarak) KENDİ KENDİSİNİ çağıran serbest
    /// fonksiyon/metod sembollerinin kümesi — `markRecursiveFuncs`
    /// tarafından doldurulur, `computeInlinableFunctions` bu kümedeki
    /// HİÇBİR fonksiyonu inline-edilebilir SAYMAZ (bkz. onun belge notu,
    /// "kendi içine inline etmenin dejenere durumu").
    recursive_funcs: std.StringHashMapUnmanaged(void) = .empty,
    /// Faz GG.2: BİR çağrı sitesinin (`ast.Call.callee` POINTER'ı,
    /// `@intFromPtr` İLE anahtarlanır — parser arena'sından HER site İçin
    /// BENZERSİZ) inline edileceğine dair `prepareInlineSites`in ÖNCEDEN
    /// verdiği KARARI VE bu splice İçin ÖN-TAHSİS EDİLMİŞ slotları taşır.
    /// `genCall`'ın `.identifier` dalı BU haritaya BAKARAK normal `call`
    /// yerine `genInlinedCall`e DÜŞER.
    inline_sites: std.AutoHashMapUnmanaged(usize, InlineSiteInfo) = .empty,
    /// GG.15 (bkz. nox-teknik-spesifikasyon.md §3.66): `inline_sites`
    /// İLE AYNI zamanlamada (`collectInlineSitesStmts`nin `.lowlevel_stmt`
    /// dalından) doldurulur — BİR `lowlevel:` bloğu İÇİNDEKİ sabit-boyutlu
    /// bir inşanın (sınıf kurucusu YA DA basit-literal `list_lit`) AST
    /// düğümü POINTER kimliği (sınıf İçin `@intFromPtr(c.callee)`, liste
    /// İçin `@intFromPtr(elems.ptr)`) → fonksiyon-girişinde ÖNCEDEN
    /// ayrılmış YIĞIN slotu eşlemesi. `genConstructFromValues`/`genListLit`
    /// BUNU görüp `nox_arena_alloc` ÇAĞRISI YERİNE bu slotu KULLANIR.
    stack_construct_sites: std.AutoHashMapUnmanaged(usize, StackConstructSite) = .empty,
    /// GG.15: `@intFromPtr(ll.body.ptr)` (BİR `lowlevel:` örneğinin
    /// BENZERSİZ kimliği) → o örnekteki TÜM inşaların (ll.body`de bulunan
    /// EN AZ BİR tane VARSA) yığın slotuna dönüştürülüp DÖNÜŞTÜRÜLMEDİĞİ.
    /// `true` İSE `genLowLevel` `nox_arena_create`/`destroy` çiftini
    /// TAMAMEN ATLAR.
    lowlevel_arena_elidable: std.AutoHashMapUnmanaged(usize, bool) = .empty,
    /// R2-A (v2.2.55): `scanStackConstructSites` taraması sırasında geçici bayrak — gövdede arenayı tüketebilecek HİÇBİR yapı yoksa (sınıf kurucusu, liste/tuple literali, kullanıcı çağrısı …)
    /// `true` kalır ve `genLowLevel` arena çiftini atlar (ör. `at()` gibi yalnızca `ptr_read` yapan bloklar; önceden bayt başına `nox_arena_create/destroy` çağrılıyordu).
    scan_plain: bool = true,
    /// GG.15: `genConstruct`ın (AST düğümü İLE `genConstructFromValues`
    /// ARASINDAKİ TEK köprü) `stack_construct_sites`de BULDUĞU bir slotu
    /// GEÇİCİ olarak taşır — `genConstructFromValues` BUNU TÜKETİP
    /// (`null`a sıfırlayıp) KULLANIR. `genListLit` BUNA İHTİYAÇ DUYMAZ
    /// (`elems.ptr`i DOĞRUDAN kendisi sorgular).
    pending_stack_slot: ?[]const u8 = null,
    /// GG.19 (bkz. plan dosyası "ASAP güçlendirmesi — Tur 3"): `pending_
    /// stack_slot`in arena KARDEŞİ — `genCall`in `.identifier` dalı
    /// `arena_local_construct_sites`de BU inşa sitesi İçin bir tutamak
    /// BULURSA GEÇİCİ olarak İŞARETLER, `genConstructFromValues` TÜKETİP
    /// (`null`a sıfırlayıp) `nox_arena_alloc`ı BU tutamakla ÇAĞIRIR —
    /// `currentArena()` (`lowlevel:` kapsamı) İLE KARIŞTIRILMAZ.
    pending_arena_handle: ?[]const u8 = null,
    /// GG.16 (bkz. nox-teknik-spesifikasyon.md §3.66): `tryRegisterCrossCallStackSlots`
    /// TARAFINDAN, BAŞARIYLA bir yığın slotuna dönüştürülen HER inşanın
    /// KENDİ (ARGÜMAN sitesindeki, ör. `make_data()`nin) `@intFromPtr(c.callee)`
    /// kimliğine → o SPESİFİK çağrı sitesi İçin ayrılmış slotu EŞLER.
    ///
    /// **KRİTİK — neden `stack_construct_sites` (elems.ptr) DEĞİL:** bu
    /// tablo BİLİNÇLİ olarak ARGÜMAN ÇAĞRI SİTESİNİN (`make_data()`nin BU
    /// ÖZEL kullanımının) kimliğiyle anahtarlanır, `list_lit` AST düğümüyle
    /// DEĞİL — çünkü aynı `return [10, 20]` gövdesi (`make_pair` GİBİ)
    /// PROGRAMDA BİRDEN ÇOK, FARKLI güvenlik gereksinimli çağrı sitesinden
    /// (ör. `total(make_pair())` — kaçmaz, GÜVENLİ — VE `stored: list[int]
    /// = make_pair()` — kalıcı bir isme bağlanır, GÜVENSİZ) çağrılabilir.
    /// `elems.ptr` İLE anahtarlamak (İLK denemede yapıldığı gibi) BU İKİ
    /// SİTEYİ karıştırıp `stored`e de yanlışlıkla bir yığın-slot işaretçisi
    /// yazdırırdı (GERÇEKTEN gözlemlendi — `inline_same_function_both_
    /// paths.nox` çöktü, break→red→fix ritüeliyle bulunup düzeltildi).
    /// `genInlinedCall`, BU tabloyu `c.callee` (splice edilen ÇAĞRININ
    /// KENDİSİ) İLE sorgulayıp SADECE tanınan O ÖZEL siteyi işlerken
    /// `self.pending_stack_slot`i ayarlar — `genListLit` BUNU (varsa)
    /// `elems.ptr`den ÖNCE tüketir, bu YÜZDEN dönüşüm doğal olarak
    /// ÇAĞRI-SİTESİNE ÖZGÜ kalır. `genInlinedCall`nin sonuç-yükleme adımı
    /// (adım 7) de AYNI tabloyu görüp DÖNDÜRDÜĞÜ `Value`ye `is_stack_slot=
    /// true` İŞARETLER (aksi halde bu bayrak, inline-sonuç YÜKLEME/geri-dönüş
    /// TURUNDA KAYBOLURDU — GG.14'ün `is_pinned`de ÖNCEDEN gözlemlediği
    /// AYNI boşluk).
    stack_slot_call_sites: std.AutoHashMapUnmanaged(usize, []const u8) = .empty,
    /// GG.17 (bkz. `local_escape.zig`): `registerLocalStackSlots`in BU
    /// fonksiyon-girişi taramasında "kaçmıyor" KANITLADIĞI üst-düzey
    /// `var_decl` isimlerinin kümesi — `allocSlotEx` BUNU okuyup `VarInfo.
    /// is_stack_local`i AYARLAR. `inline_sites`/`stack_construct_sites`
    /// İLE AYNI zamanlamada, HER fonksiyon-girişinde `registerLocalStackSlots`
    /// TARAFINDAN TEMİZLENİR (isimler fonksiyonlar arasında ÇAKIŞABİLİR,
    /// AST-POINTER-anahtarlı `stack_construct_sites`in AKSİNE).
    stack_local_names: std.StringHashMapUnmanaged(void) = .empty,
    /// GG.18 (bkz. `local_escape.zig`): bu fonksiyonun TEK, PAYLAŞILAN
    /// arena-tutamağı — SADECE ≥1 `.growable_arena` yereli VARSA
    /// `registerLocalStackSlots` TARAFINDAN (İLK KEZ ihtiyaç duyulduğunda)
    /// yaratılır. `arena_stack`/`currentArena()`DAN TAMAMEN BAĞIMSIZDIR
    /// (o ikisi SADECE `lowlevel:` bloklarına AİTTİR — bkz. bu alanın
    /// KENDİ mekanizmasının `lowlevel:`e HİÇ dokunmadığının belge notu,
    /// `local_escape.zig`). HER fonksiyon-girişinde (`stack_local_names`
    /// İLE AYNI 5 çağrı sitesi) `null`a SIFIRLANIR, HER çıkış yolunda
    /// (`drainFunctionArena`, `exceptions.zig`) yıkılır.
    function_arena: ?[]const u8 = null,
    /// GG.18: isim → o ismin BAĞLI OLDUĞU arena-tutamağı METNİ (`allocSlotEx`
    /// BUNU `VarInfo.growable_arena`e AKTARIR). `stack_local_names`
    /// İLE AYNI zamanlamada TEMİZLENİR.
    growable_arena_names: std.StringHashMapUnmanaged([]const u8) = .empty,
    /// GG.18: `stack_construct_sites`in Tur-2 KARDEŞİ — AST-düğümü
    /// (`@intFromPtr(elems.ptr)`) → arena-tutamağı METNİ. GG.17 hotfix'i
    /// SAYESİNDE bu düğümlerin AİT OLDUĞU fonksiyonlar ARTIK ASLA GG.2
    /// TARAFINDAN başka bir yere SPLICE edilemeyeceğinden (bkz. `funcs_
    /// with_local_construct_sites`), `stack_construct_sites`in YAŞADIĞI
    /// çapraz-fonksiyon çakışması BURADA YAPISAL olarak İMKANSIZDIR —
    /// bu YÜZDEN (GG.15/16 GİBİ) HİÇ TEMİZLENMEZ.
    arena_local_construct_sites: std.AutoHashMapUnmanaged(usize, []const u8) = .empty,
    /// GG.19 (bkz. plan dosyası "ASAP güçlendirmesi — Tur 3"): bir
    /// fonksiyonun (VE İçİNE splice edilen HER GG.2-inline callee'nin,
    /// bkz. `inlining.zig`nin `registerInlineSite`ı) o ana kadar stack'e
    /// SÖZ VERDİĞİ TOPLAM bayt sayısı — `classifyVarDecl`nin (`local_
    /// escape.zig`) `MAX_PROMOTED_FRAME_SIZE` kontrolü İçİn. `stack_local_
    /// names` İLE AYNI zamanlamada (HER fonksiyon-girişinde,
    /// `registerLocalStackSlots` İçİNDE) sıfırlanır.
    promoted_stack_total: usize = 0,
    /// Faz GG.2: `genInlinedCall` bir splice ÜRETİRKEN AYARLANIR (splice
    /// SONRASI eski değerine GERİ YÜKLENİR) — `genStmts`in `.return_stmt`
    /// dalı bu DOLUYSA gerçek bir `ret` YERİNE sonuç slotuna YAZIP `jmp`
    /// eder (bkz. `InlineReturnTarget`in belge notu).
    inline_return_target: ?InlineReturnTarget = null,
    /// İşlenmekte olan fonksiyon/metodun dönüş tipi — bir çağrıdan sonra
    /// bekleyen bir istisna varsa ve yakalayan bir `try` yoksa, bu tipte
    /// varsayılan bir değerle erken çıkmak için gerekli (bkz. `emitExceptionCheck`).
    current_ret_qtype: QbeType = .none,
    /// Faz FF.6 (bkz. nox-teknik-spesifikasyon.md §3.65): `current_ret_qtype`in
    /// TAM `TypeInfo` hâli — `return None` gibi bağlam-duyarlı `.none_lit`
    /// üretiminde (bkz. `genExprForTarget`) hedefin `heap`/`class_name`/vb.
    /// bilgisine ihtiyaç var, salt QBE skaler tipi YETMEZ.
    current_ret_info: TypeInfo = .{ .qtype = .none },
    /// İçinde bulunulan en yakın `try` bloğunun sevk (dispatch) etiketi;
    /// `null` ise (try dışındaysak) bir istisna doğrudan fonksiyon dışına
    /// yayılır (bkz. `emitExceptionCheck`).
    current_catch_label: ?[]const u8 = null,
    /// `main`'in kendi gövdesini üretirken `true` — yakalanmamış bir istisna
    /// `main`'den sızarsa (bkz. `emitExceptionCheck`) bu, sessizce `ret 0`
    /// yerine `nox_unhandled_exception` çağrısıyla programı sıfırdan farklı
    /// bir kodla sonlandırmak gerektiğini bildirir (bkz. bilinen sınırlama:
    /// diğer fonksiyonlardan sızan istisnalar normal şekilde çağırana yayılır).
    in_main: bool = false,
    /// `$nox_init_globals` gövdesini üretirken `true`. Bu fonksiyon `void` döner ve çağıranları
    /// (`$main`, worker giriş noktaları) dönüşte bekleyen istisnayı KONTROL ETMEZ; bir ilklendiricide
    /// yükselen istisna eskiden sessizce `ret` olup yarım ilklendirilmiş (NULL) globallerle devam
    /// ediyor ve ilk okumada SIGSEGV veriyordu. Bu bayrak açıkken yayılım yolu
    /// `nox_unhandled_exception`a gider (`emitPropagateBody`) — `main`den sızan istisnayla aynı rapor.
    in_global_init: bool = false,
    /// İçinde bulunulan `try`lerin `finally` gövdelerinin yığını (en dıştan en
    /// içe). Python gibi, `finally` `try`/`except` içindeki bir `return`'de
    /// bile ÇALIŞMALIDIR — QBE'de paylaşılan bir "unwind" hedefi olmadığından
    /// (İlke #3), bu `return_stmt` tarafından `drainFinally` ile gerçek
    /// `ret`ten hemen önce satır içi (inline) üretilerek sağlanır.
    finally_stack: std.ArrayListUnmanaged([]const ast.Stmt) = .empty,
    /// İçinde bulunulan `lowlevel` bloklarının arena işaretçileri yığını (en
    /// dıştan en içe) — Katman 4 (AGENTS.md §8). Her `return`/yakalanmamış
    /// istisna, `finally` gibi, bu arenaları da (`drainArenas`) gerçek
    /// çıkıştan önce toplu olarak yıkmalıdır. GG.15: `.elided=true` İSE bu
    /// girdi İçin `nox_arena_create` HİÇ ÇAĞRILMAMIŞTIR (TÜM inşalar yığın
    /// slotlarına dönüştürüldü) — `.handle` GEÇERSİZ bir yer tutucudur,
    /// `drainArenas`/`genLowLevel` BUNUN İçin `nox_arena_destroy` ÇAĞIRMAZ.
    arena_stack: std.ArrayListUnmanaged(ArenaStackEntry) = .empty,
    /// v1.144.0: içinde bulunulan döngülerin (en dıştan en içe) `break`/`continue` hedefleri. Yerel
    /// değişkenler döngü yinelemesi başına serbest bırakılmadığından (slotlar yeniden kullanılır, eski değer
    /// yeniden bildirimde ya da fonksiyon sonunda bırakılır) `break`/`continue` yalnızca `finally_stack` ve
    /// `arena_stack` girdilerini (döngü giriş derinliğinin üstündekileri) boşaltıp etikete atlar.
    loop_stack: std.ArrayListUnmanaged(LoopCtx) = .empty,
    /// `> 0`: şu an bir `lowlevel` bloğunun (doğrudan ya da iç içe) içindeyiz.
    /// Basitlik ve güvenlik için, bu blok içindeyken heap tipli (`list`/sınıf)
    /// hiçbir değer bir çağrıya argüman/alıcı olamaz, döndürülemez, başka bir
    /// isme takma ad olamaz ya da bir liste literaline eklenemez — arena mı
    /// ARC mı olduğuna bakılmaksızın (bkz. nox-teknik-spesifikasyon.md §3.8).
    in_lowlevel_depth: usize = 0,
};

/// `module`'ü QBE IL metnine çevirir. Girdinin Faz 2 tip denetiminden geçmiş
/// olması önkoşuldur. Desteklenmeyen bir yapı bulunursa (bkz. modül üstü
/// belge notu) `error.Unsupported` döner.
/// `extra_functions`: Faz 10'un checker tarafından üretilen somut
/// (monomorphize edilmiş) generic fonksiyon örneklemeleri (generics
/// kullanılmıyorsa `&.{}`) — sıradan, generic olmayan fonksiyonlar gibi
/// derlenir (bkz. modül üstü not).
/// `generic_template_names`: `module.body`de kalan (asla doğrudan
/// derlenmeyen) generic fonksiyon ŞABLONLARININ adları — `checker.Checker`in
/// `generic_functions` haritasının anahtarları. Bunun ayrıca gerekmesinin
/// nedeni: bir fonksiyon yalnızca bir PROTOKOL parametresi (Faz 11) yoluyla
/// örtük olarak generic olabilir — bu durumda ORİJİNAL AST düğümünün
/// `type_params` alanı BOŞ kalır (kullanıcı hiç `[T]` yazmadı), bu yüzden
/// yalnızca `type_params.len > 0` kontrolü YETERSİZDİR.
/// `debug_source_path`: Faz T.3, `null` DIŞINDA VERİLİRSE (bkz. modül üstü
/// not) `dbgfile`/`dbgloc` yönergeleri yayınlanır — `null` İKEN çıktı
/// ÖNCEKİYLE BİREBİR AYNI kalır (opt-in, sıfır davranış değişikliği).
/// HH.3 (bkz. plan dosyası "`noxc explain`"): `module_loader.resolveImports`
/// (bkz. onun belge notu) `core.nox` + `import`lanan TÜM stdlib dosyalarını
/// KULLANICININ KENDİ `module.body`sinin ÖNÜNE EKLER (`combined[0..extra.len]`
/// = kütüphane, `combined[extra.len..]` = kullanıcı) — bu YÜZDEN `explain_opts`
/// KULLANICININ KENDİ dosyasının BAŞLADIĞI İNDEKSİ (`user_stmt_start`)
/// TAŞIR, `main.zig`nin `cmdExplain`ı BUNU `module.body.len - user_module.
/// body.len` OLARAK hesaplar (`user_module`, `resolveImportsForBuild`
/// ÇAĞRILMADAN ÖNCEKİ, HAM/birleştirilmemiş ayrıştırma sonucu) — BUNUN
/// OLMADAN `noxc explain`, core.nox/stdlib İçİndeki değişkenleri KULLANICININ
/// KENDİ dosyasına AİTMİŞ GİBİ (YANLIŞ satır numarasıyla) raporlardı.
pub const ExplainOptions = struct {
    sink: *std.ArrayListUnmanaged(local_escape.ExplainRecord),
    user_stmt_start: usize,
    /// Selfhost 4.4a (`cg-diff analysis`): doluysa explain kayıtları yerine çağrı analizi dökümü yazılır (`writeCallAnalysis`).
    analysis: ?*std.ArrayListUnmanaged(u8) = null,
};

/// `cg-diff analysis` referansı: `buildFuncSafetyInfoMap` sırasıyla (eklenme sırası) sembol başına bir satır —
/// `ad du dm mnr ro rec inl | callee,...` (bayraklar 0/1). Nox `nox_cg_emit` kip 2 aynı metni üretir.
fn writeCallAnalysis(gen: *Codegen, module: ast.Module, extra_functions: []const ast.FuncDef, extra_classes: []const ast.ClassDef, out: *std.ArrayListUnmanaged(u8)) CodegenError!void {
    const a = gen.allocator;
    var info_map = try gen.buildFuncSafetyInfoMap(module, extra_functions, extra_classes);
    var it = info_map.iterator();
    while (it.next()) |e| {
        const n = e.key_ptr.*;
        const v = e.value_ptr.*;
        const line = try std.fmt.allocPrint(a, "{s} {d} {d} {d} {d} {d} {d} |", .{ n, @intFromBool(v.direct_unsafe), @intFromBool(v.direct_mutates), @intFromBool(gen.must_not_raise.contains(n)), @intFromBool(gen.heap_readonly.contains(n)), @intFromBool(gen.recursive_funcs.contains(n)), @intFromBool(gen.inlinable_funcs.contains(n)) });
        try out.appendSlice(a, line);
        for (v.callees.items, 0..) |c, i| {
            try out.append(a, if (i == 0) ' ' else ',');
            try out.appendSlice(a, c);
        }
        try out.append(a, '\n');
    }
    // 4.4c-1: GG.20 `escaping_params` — `computeParamEscapes`in tarama sırasıyla modül düzeyi işlev/metod başına `pe <ad> <bit…>` (parametre
    // başına 1 = kaçar). İç içe `def` anahtarları (`nested@<adres>`) adrese bağlı olduğundan yazılmaz; yayılım üzerinden sonuçlara yansırlar.
    const W = struct {
        fn line(g: *Codegen, buf: *std.ArrayListUnmanaged(u8), name: []const u8, nparams: usize) CodegenError!void {
            try buf.appendSlice(g.allocator, "pe ");
            try buf.appendSlice(g.allocator, name);
            try buf.append(g.allocator, ' ');
            for (0..nparams) |i| try buf.append(g.allocator, if (g.escaping_params.contains(.{ .func = name, .index = @intCast(i) })) '1' else '0');
            try buf.append(g.allocator, '\n');
        }
    };
    for (module.body) |stmt| {
        if (stmt.kind == .func_def) try W.line(gen, out, stmt.kind.func_def.name, stmt.kind.func_def.params.len);
        if (stmt.kind == .class_def) {
            for (stmt.kind.class_def.methods) |m| try W.line(gen, out, try std.fmt.allocPrint(a, "{s}_{s}", .{ stmt.kind.class_def.name, m.name }), m.params.len);
        }
    }
    for (extra_functions) |fd| try W.line(gen, out, fd.name, fd.params.len);
    for (extra_classes) |cd| {
        for (cd.methods) |m| try W.line(gen, out, try std.fmt.allocPrint(a, "{s}_{s}", .{ cd.name, m.name }), m.params.len);
    }
}

/// `explain_opts != null` İKEN, satır 1420'nin (`computeInlinableFunctions`)
/// HEMEN SONRASINDA, HERHANGİ bir emisyon BAŞLAMADAN ÖNCE çağırılan
/// TOPLAYICI — `registerLocalStackSlots`nin (local_escape.zig) KENDİ
/// gövde-tarama deseninin AYNISI (üst-düzey `var_decl`ler), AMA GERÇEK
/// `alloc8`/`nox_arena_create` YERİNE `local_escape.explainVarDecl`nin
/// SALT-OKUNUR raporunu SINK'e EKLER.
fn collectExplainForBody(gen: *Codegen, allocator: std.mem.Allocator, sink: *std.ArrayListUnmanaged(local_escape.ExplainRecord), body: []const ast.Stmt, params: []const ast.Param, running_total: *usize) CodegenError!void {
    const saved_params = gen.current_fn_params;
    gen.current_fn_params = params;
    defer gen.current_fn_params = saved_params;
    const class_params = try inlining.collectClassParams(gen, allocator, params);
    for (body, 0..) |stmt, i| {
        if (stmt.kind != .var_decl) continue;
        const record = try local_escape.explainVarDecl(gen, allocator, body, i, stmt.kind.var_decl, running_total, class_params);
        try sink.append(allocator, record);
    }
}

/// `anc`, `cls`nin (taban zinciri VE mixin tabanlarıyla, transitif) atası mı? (`anc != cls`.)
fn isAncestorOf(gen: *const Codegen, anc: []const u8, cls: []const u8, depth: usize) bool {
    if (depth > 64) return false;
    const ci = gen.classes.get(cls) orelse return false;
    if (ci.base) |b| {
        if (std.mem.eql(u8, b, anc) or isAncestorOf(gen, anc, b, depth + 1)) return true;
    }
    for (ci.mixins) |m| {
        if (std.mem.eql(u8, m, anc) or isAncestorOf(gen, anc, m, depth + 1)) return true;
    }
    return false;
}

pub fn generateModule(allocator: std.mem.Allocator, module: ast.Module, extra_functions: []const ast.FuncDef, generic_template_names: []const []const u8, extra_classes: []const ast.ClassDef, generic_class_template_names: []const []const u8, debug_source_path: ?[]const u8, closure_infos: std.StringHashMapUnmanaged([]const []const u8), defer_synthetic_names: std.AutoHashMapUnmanaged(usize, []const u8), from_imports: std.StringHashMapUnmanaged([]const u8), functions_used_as_value: []const []const u8, module_aliases: std.StringHashMapUnmanaged([]const []const u8), decorated_functions: []const decorators_mod.DecoratedFuncInfo, backend: Backend, profile: Profile, explain_opts: ?ExplainOptions, callback_targets: []const []const u8, resolved_bases: std.StringHashMapUnmanaged([]const u8)) CodegenError![]u8 {
    return generateModuleWithMeta(allocator, module, extra_functions, generic_template_names, extra_classes, generic_class_template_names, debug_source_path, closure_infos, defer_synthetic_names, from_imports, functions_used_as_value, module_aliases, decorated_functions, backend, profile, explain_opts, callback_targets, resolved_bases, &.{}, false, "");
}

pub fn generateModuleWithMeta(allocator: std.mem.Allocator, module: ast.Module, extra_functions: []const ast.FuncDef, generic_template_names: []const []const u8, extra_classes: []const ast.ClassDef, generic_class_template_names: []const []const u8, debug_source_path: ?[]const u8, closure_infos: std.StringHashMapUnmanaged([]const []const u8), defer_synthetic_names: std.AutoHashMapUnmanaged(usize, []const u8), from_imports: std.StringHashMapUnmanaged([]const u8), functions_used_as_value: []const []const u8, module_aliases: std.StringHashMapUnmanaged([]const []const u8), decorated_functions: []const decorators_mod.DecoratedFuncInfo, backend: Backend, profile: Profile, explain_opts: ?ExplainOptions, callback_targets: []const []const u8, resolved_bases: std.StringHashMapUnmanaged([]const u8), class_ctors: []const decorators_mod.ClassCtorInfo, library_mode: bool, llvm_triple: []const u8) CodegenError![]u8 {
    return generateModuleWithMetaSink(allocator, module, extra_functions, generic_template_names, extra_classes, generic_class_template_names, debug_source_path, closure_infos, defer_synthetic_names, from_imports, functions_used_as_value, module_aliases, decorated_functions, backend, profile, explain_opts, callback_targets, resolved_bases, class_ctors, library_mode, llvm_triple, report_sink.stderr);
}

/// `generateModuleWithMeta` ile aynı; codegen iletileri (desteklenmeyen yapı vb.) `diag_sink`e yazılır (tarayıcıdaki WASM derleyici için stderr yoktur, spec §3.353).
pub fn generateModuleWithMetaSink(allocator: std.mem.Allocator, module: ast.Module, extra_functions: []const ast.FuncDef, generic_template_names: []const []const u8, extra_classes: []const ast.ClassDef, generic_class_template_names: []const []const u8, debug_source_path: ?[]const u8, closure_infos: std.StringHashMapUnmanaged([]const []const u8), defer_synthetic_names: std.AutoHashMapUnmanaged(usize, []const u8), from_imports: std.StringHashMapUnmanaged([]const u8), functions_used_as_value: []const []const u8, module_aliases: std.StringHashMapUnmanaged([]const []const u8), decorated_functions: []const decorators_mod.DecoratedFuncInfo, backend: Backend, profile: Profile, explain_opts: ?ExplainOptions, callback_targets: []const []const u8, resolved_bases: std.StringHashMapUnmanaged([]const u8), class_ctors: []const decorators_mod.ClassCtorInfo, library_mode: bool, llvm_triple: []const u8, diag_sink: report_sink.Sink) CodegenError![]u8 {
    return generateModuleWithMetaSinkSplit(allocator, module, extra_functions, generic_template_names, extra_classes, generic_class_template_names, debug_source_path, closure_infos, defer_synthetic_names, from_imports, functions_used_as_value, module_aliases, decorated_functions, backend, profile, explain_opts, callback_targets, resolved_bases, class_ctors, library_mode, llvm_triple, diag_sink, false, null);
}

/// `lib_split`: `noxc build --selfhost-obj` (noxc-nightly, Aşama 0.3) — `library_mode` ile birlikte `main` yerine `$nox_lib_init(rt)` (dispatch kaydı + global ayırma/başlatma + üst düzey kod) ve `$nox_lib_fini(rt)` (`nox_deinit_globals`) üretir; böylece Zig çağıran işlevleri çağırmadan ÖNCE/SONRA init/fini'yi ayrı çalıştırabilir.
pub fn generateModuleWithMetaSinkSplit(allocator: std.mem.Allocator, module: ast.Module, extra_functions: []const ast.FuncDef, generic_template_names: []const []const u8, extra_classes: []const ast.ClassDef, generic_class_template_names: []const []const u8, debug_source_path: ?[]const u8, closure_infos: std.StringHashMapUnmanaged([]const []const u8), defer_synthetic_names: std.AutoHashMapUnmanaged(usize, []const u8), from_imports: std.StringHashMapUnmanaged([]const u8), functions_used_as_value: []const []const u8, module_aliases: std.StringHashMapUnmanaged([]const []const u8), decorated_functions: []const decorators_mod.DecoratedFuncInfo, backend: Backend, profile: Profile, explain_opts: ?ExplainOptions, callback_targets: []const []const u8, resolved_bases: std.StringHashMapUnmanaged([]const u8), class_ctors: []const decorators_mod.ClassCtorInfo, library_mode: bool, llvm_triple: []const u8, diag_sink: report_sink.Sink, lib_split: bool, host_abi: ?HostAbiOpts) CodegenError![]u8 {
    var gen: Codegen = .{ .diag_sink = diag_sink, .allocator = allocator, .out = .init(allocator), .closure_infos = closure_infos, .defer_synthetic_names = defer_synthetic_names, .from_imports = from_imports, .module_aliases = module_aliases, .backend = backend, .profile = profile, .resolved_bases = resolved_bases, .library_mode = library_mode, .lib_split = lib_split, .host_abi = host_abi, .llvm_triple = llvm_triple };
    // v2.1.111 (TODO 5.3): hosted QBE'de, `spawn`/async/çok çekirdekli havuz kullanan programlar LLVM ile aynı M:N paylaşımlı çalışma zamanını kullanır. v2.1.117: paylaşılan DEĞİŞKEN modül
    // durumu olan programlar iki backend'de de TEK işçide çalıştırılır (`genMain` `pin_single_worker`).
    gen.mn_qbe = gen.backend == .qbe and profile == .hosted and !library_mode and (moduleUsesAsync(module, extra_functions) or moduleUsesMulticorePool(module, extra_functions));
    if (gen.backend == .llvm and llvm_triple.len > 0) {
        try gen.out.writer.print("target triple = \"{s}\"\n", .{llvm_triple});
    }

    if (debug_source_path) |path| {
        gen.debug_info = true;
        const escaped = try escapeForQbeString(allocator, path);
        try gen.out.writer.print("dbgfile \"{s}\"\n", .{escaped});
    }

    // Faz LLVM.4 (bkz. plan dosyası "`noxc build --release` için deneysel
    // bir LLVM backend'i", bulgu #3): bu blok `qbe_emit`/`llvm_emit`
    // seam'İNİ ATLAYIP `gen.out.writer`e DOĞRUDAN yazıyor — `generateModule`
    // (bu dosya) 15 sibling dosyanın migrasyonuna HİÇ dahil değildi. `.qbe`
    // dalı ESKİ metinle BİREBİR AYNI (IR-diff İLE doğrulandı); `.llvm` dalı
    // `llvm_emit.llvmCStringConstant`İLE AYNI 15 sabiti `@name = ... c"..."`
    // GLOBAL sabitleri olarak üretir (bkz. onun belge notu).
    if (gen.backend == .qbe) {
        try gen.out.writer.writeAll(
            \\data $fmt_int = { b "%lld\n", b 0 }
            \\data $fmt_float = { b "%g\n", b 0 }
            \\data $fmt_str = { b "%s\n", b 0 }
            \\data $fmt_bool_true = { b "True\n", b 0 }
            \\data $fmt_bool_false = { b "False\n", b 0 }
            \\data $fmt_newline = { b "\n", b 0 }
            \\data $fmt_int_frag = { b "%lld", b 0 }
            \\data $fmt_float_frag = { b "%g", b 0 }
            \\data $fmt_str_frag = { b "'%s'", b 0 }
            \\data $fmt_bool_true_frag = { b "True", b 0 }
            \\data $fmt_bool_false_frag = { b "False", b 0 }
            \\data $fmt_lbracket = { b "[", b 0 }
            \\data $fmt_rbracket = { b "]", b 0 }
            \\data $fmt_rparen = { b ")", b 0 }
            \\data $fmt_comma_sp = { b ", ", b 0 }
            \\data $fmt_uint = { b "%llu\n", b 0 }
            \\data $fmt_uint_frag = { b "%llu", b 0 }
            \\
        );
    } else {
        const FmtStr = struct { name: []const u8, bytes: []const u8 };
        const fmt_strings = [_]FmtStr{
            .{ .name = "fmt_int", .bytes = "%lld\n" },
            .{ .name = "fmt_float", .bytes = "%g\n" },
            .{ .name = "fmt_str", .bytes = "%s\n" },
            .{ .name = "fmt_bool_true", .bytes = "True\n" },
            .{ .name = "fmt_bool_false", .bytes = "False\n" },
            .{ .name = "fmt_newline", .bytes = "\n" },
            .{ .name = "fmt_int_frag", .bytes = "%lld" },
            .{ .name = "fmt_float_frag", .bytes = "%g" },
            .{ .name = "fmt_str_frag", .bytes = "'%s'" },
            .{ .name = "fmt_bool_true_frag", .bytes = "True" },
            .{ .name = "fmt_bool_false_frag", .bytes = "False" },
            .{ .name = "fmt_lbracket", .bytes = "[" },
            .{ .name = "fmt_rbracket", .bytes = "]" },
            .{ .name = "fmt_rparen", .bytes = ")" },
            .{ .name = "fmt_comma_sp", .bytes = ", " },
            .{ .name = "fmt_uint", .bytes = "%llu\n" },
            .{ .name = "fmt_uint_frag", .bytes = "%llu" },
        };
        for (fmt_strings) |fs| {
            const line = try llvm_emit.llvmCStringConstant(allocator, fs.name, fs.bytes);
            try gen.out.writer.writeAll(line);
        }
        // v1.142.18: `runtime/str.zig`nin PINNED ASCII tablosu (`s[i]` tahsissiz sonuç adresi).
        try gen.out.writer.writeAll("@nox_ascii_chars = external global [3072 x i8]\n");
    }

    // Stdlib fazı §L: kendi kendine başvuran (self-referential) bir sınıf
    // alanı (`class JsonValue: arr: list[JsonValue]`) `resolveType`in
    // `.generic`→`list`→`.simple` yolunda `self.classes.contains(name)`e
    // BAKAR — ama `registerClass` (aşağıdaki asıl döngü) HER sınıfı
    // TAMAMEN işleyip (alan tiplerini ÇÖZÜP) EN SONUNDA `self.classes.put`
    // yapıyordu, bu yüzden bir sınıf KENDİ alan tipini çözerken KENDİ ADI
    // HENÜZ `self.classes`da YOKTU (`error.Unsupported`). checker.zig BUNU
    // ZATEN `collectClassNames`→`registerSignatures` İKİ GEÇİŞLİ deseniyle
    // çözmüştü (bkz. onun belge notu) — codegen'İN AYNI iki geçişten YOKSUN
    // olması, `nox.json`nin `JsonValue` sınıfı YAZILANA kadar HİÇ test
    // EDİLMEMİŞ bir kod yoluydu (bkz. plan dosyasının "doğrulanmamış
    // varsayım" notu). Düzeltme: TÜM sınıf adlarını (alanları ÇÖZÜLMEDEN
    // ÖNCE) BOŞ bir yer tutucuyla `self.classes`a ÖNCEDEN ekle —
    // `resolveType` yalnızca `.contains` sorar (haritanın DEĞERİNE hiç
    // bakmaz), asıl `registerClass` çağrısı SONRA gerçek `ClassInfo`yla
    // ÜZERİNE YAZAR.
    // Faz P2.1 (bkz. proje belleği "generic sınıflar" planı): `module.body`
    // İÇİNDEKİ generic sınıf ŞABLONLARI (func_def şablonlarıyla AYNI
    // gerekçe, hemen aşağıdaki döngü İLE TUTARLI) hiçbir zaman doğrudan
    // derlenmez — yalnızca checker'ın ürettiği somut örneklemeler
    // (`extra_classes`) derlenir.
    for (module.body) |stmt| {
        if (stmt.kind == .class_def and stmt.kind.class_def.type_params.len == 0 and !containsName(generic_class_template_names, stmt.kind.class_def.name)) {
            try gen.classes.put(gen.allocator, stmt.kind.class_def.name, .{});
        }
    }
    for (extra_classes) |cd| try gen.classes.put(gen.allocator, cd.name, .{});
    for (module.body) |stmt| {
        if (stmt.kind == .class_def and stmt.kind.class_def.type_params.len == 0 and !containsName(generic_class_template_names, stmt.kind.class_def.name) and stmt.kind.class_def.isFlatEnum()) {
            try gen.flat_enums.put(gen.allocator, stmt.kind.class_def.name, {});
        }
    }
    for (extra_classes) |cd| if (cd.isFlatEnum()) try gen.flat_enums.put(gen.allocator, cd.name, {});

    // Faz 7 (tekli kalıtım): TÜM (generic olmayan) sınıf tanımlarını TEK
    // bir listede topla — `inheriting_classes`in SAF/sıraya BAĞIMSIZ
    // ön-taraması (bkz. `computeInheritingClasses`in belge notu, "ileri
    // bilgi problemi") VE `registerClassesInOrder`ın taban-önce kaydı
    // (bkz. onun belge notu) İKİSİ de bu TAM listeye ihtiyaç duyar.
    var class_defs_to_register: std.ArrayListUnmanaged(ast.ClassDef) = .empty;
    for (module.body) |stmt| {
        if (stmt.kind == .class_def and stmt.kind.class_def.type_params.len == 0 and !containsName(generic_class_template_names, stmt.kind.class_def.name)) {
            try class_defs_to_register.append(gen.allocator, stmt.kind.class_def);
        }
    }
    for (extra_classes) |cd| try class_defs_to_register.append(gen.allocator, cd);
    gen.inheriting_classes = try registration.computeInheritingClasses(gen.allocator, class_defs_to_register.items, gen.resolved_bases);
    gen.mi = try mi_layout.compute(gen.allocator, class_defs_to_register.items, gen.resolved_bases);
    try gen.registerClassesInOrder(class_defs_to_register.items);
    try gen.computeCyclicClasses();

    // Faz 7: TÜM sınıflar kaydedildikten SONRA (KENDİ + TÜM atalarının
    // `class_id`si BİLİNDİĞİNDEN) HER sınıf İçin KENDİSİ + TÜM (transitif)
    // alt sınıflarının `class_id`lerini hesapla — `exceptions.zig`nin
    // `except Base:`in bir `Derived` örneğini de YAKALAMASI İçin gereken
    // hiyerarşik eşleşmesi (OR-zinciri, bkz. onun belge notu).
    {
        var it = gen.classes.iterator();
        while (it.next()) |entry| {
            var ids: std.ArrayListUnmanaged(usize) = .empty;
            try ids.append(gen.allocator, entry.value_ptr.class_id);
            var it2 = gen.classes.iterator();
            while (it2.next()) |e2| {
                if (std.mem.eql(u8, e2.key_ptr.*, entry.key_ptr.*)) continue;
                if (isAncestorOf(&gen, entry.key_ptr.*, e2.key_ptr.*, 0)) try ids.append(gen.allocator, e2.value_ptr.class_id);
            }
            // v2.2.151 (kullanıcı kararı 2026-12-01): alt sınıf kimlikleri `class_id`ye göre ARTAN sırada (kendisi hep başta). Önceki sıra
            // `classes` StringHashMap'inin gezinme sırasıydı — anlamı değiştirmez (OR-zinciri), ama `except Base:` IR'ını belirlenimci yapar ve
            // selfhost Nox kod üretecinin aynı zinciri birebir üretmesini sağlar.
            std.mem.sort(usize, ids.items[1..], {}, std.sort.asc(usize));
            entry.value_ptr.descendant_class_ids = try ids.toOwnedSlice(gen.allocator);
        }
    }

    // Bulundu (bkz. proje belleği "modül-seviyesi global durum" planı):
    // TÜM sınıflar KAYDEDİLDİKTEN HEMEN SONRA (bir global'in tipi
    // `list[Foo]`/`Foo` olabileceğinden `resolveType`in `self.classes`e
    // İHTİYACI VAR) VE herhangi bir fonksiyon gövdesi/`$main` üretilmeden
    // ÖNCE (`genExpr`/`genAssign`nin `.identifier` yedek dalları
    // `gen.module_globals`in DOLU olmasına güvenir).
    try gen.collectModuleGlobals(module, extra_functions);
    const wants_multicore_pool = moduleUsesMulticorePool(module, extra_functions);
    {
        // Faz 9.0: serve_multicore/pool_run işçi-başına-kopya (fabrika) modelini korur; aksi halde paylaşım biçimi sınıflanır (init kodu üretilmeden ÖNCE).
        // Eşzamansız (spawn/async) kullanmayan programlarda işçi paylaşımı yoktur: yönlendirme/işaretleme yapılmaz (sıradan liste/sözlük erişimi eskisi gibi satır içi kalır).
        var globals_kind: registration.SharedGlobalsKind = if (wants_multicore_pool or !moduleUsesAsync(module, extra_functions)) .none else try gen.sharedGlobalsKind(module, extra_functions);
        // Faz 9.0 F4: iş parçacığı sınırını geçen tipler de bariyerli paylaşıma uygun olmalı; değilse tek işçi (güvenli geri düşüş).
        if (globals_kind != .pinned and !wants_multicore_pool and gen.profile == .hosted and !gen.isWasmTarget() and moduleUsesAsync(module, extra_functions)) {
            if (!try gen.crossingSafe(module, extra_functions)) globals_kind = .pinned;
        }
        if (gen.dyn_closures and globals_kind != .pinned) {
            if (!try registration.makeAllClassesDyn(&gen, module)) globals_kind = .pinned else gen.dyn_crossing = true;
        }
        gen.globals_pinned = globals_kind == .pinned;
        gen.shared_block_mode = globals_kind == .shared_block;
        if (globals_kind == .pinned or (!gen.shared_block_mode and !gen.dyn_crossing)) {
            gen.owned_dict_reads = false;
            gen.list_locks = false;
            gen.dyn_crossing = false;
            gen.dyn_closures = false;
            gen.dyn_slot_globals.clearRetainingCapacity();
            gen.shared_class_globals.clearRetainingCapacity();
            gen.dyn_classes.clearRetainingCapacity();
            gen.dyn_publish_globals.clearRetainingCapacity();
        }
    }

    for (module.body) |stmt| {
        if (stmt.kind == .extern_def) try gen.registerExternFunc(stmt.kind.extern_def);
    }
    // Faz 10/11: `module.body`'deki generic fonksiyon ŞABLONLARI (açık
    // `[T]` VEYA protokol parametresi yoluyla örtük) hiçbir zaman doğrudan
    // derlenmez (tip parametreleri/protokol adları QBE'nin bilmediği
    // isimlerdir) — yalnızca checker'ın ürettiği somut örneklemeler
    // (`extra_functions`) derlenir.
    for (module.body) |stmt| {
        if (stmt.kind == .func_def and stmt.kind.func_def.type_params.len == 0 and !containsName(generic_template_names, stmt.kind.func_def.name)) {
            try gen.registerFunc(stmt.kind.func_def);
        }
    }
    for (extra_functions) |fd| try gen.registerFunc(fd);

    // Faz U.4.5 (bkz. `checker.zig`nin `functions_used_as_value`i VE
    // `genFunctionValueTrampoline`nin belge notu): `self.functions`in
    // TAMAMEN dolduğu (yukarıdaki `registerFunc` geçişleri) VE HERHANGİ
    // bir fonksiyon GÖVDESİ üretilmeden ÖNCEKİ TEK nokta — bu YÜZDEN
    // trampoline'lar BURADA üretilir (`.identifier` codegen'inin, bkz.
    // `expr.zig`, referans verdiği sembol HER ZAMAN ÖNCEDEN VAR olur).
    // 4.11b: çağıranlar listeyi hash sırasıyla kurar (belirlenimci değil) — trampolin sırası ada göre sabitlenir (Nox kod üreteci paritesi).
    const fnv_sorted = try allocator.dupe([]const u8, functions_used_as_value);
    defer allocator.free(fnv_sorted);
    std.mem.sort([]const u8, fnv_sorted, {}, nameLessThan);
    for (fnv_sorted) |name| try gen.genFunctionValueTrampoline(name);
    // v2.0 madde 2.3 (bkz. `ffi_callback.zig`nin modül üstü notu): AYNI
    // "HERHANGİ bir fonksiyon GÖVDESİ üretilmeden ÖNCEKİ TEK nokta" —
    // `@ffi.callback` hedeflerinin C-ABI trampoline'ları BURADA üretilir.
    const cbt_sorted = try allocator.dupe([]const u8, callback_targets);
    defer allocator.free(cbt_sorted);
    std.mem.sort([]const u8, cbt_sorted, {}, nameLessThan);
    for (cbt_sorted) |name| try gen.genFfiCallbackTrampoline(name);
    // UR-002: host C ABI sarmalayıcıları (aynı konum: tüm imzalar kayıtlı, gövde yok).
    if (gen.host_abi) |h| try gen.genHostAbi(h);
    // v2.1.101 (TODO 3.4 F2): `nox.ffi.Callback[F]` somutlaştırılmışsa (`nox_ffi_Callback__...` sınıfı, `fn` + `box` alanlı) her `@ffi.callback` extern def'i için
    // closure-trampoline'ı üretilir (ad sırasına göre: IR deterministik). `Callback` kullanmayan modüllerin IR'ı değişmez.
    if (gen.usesFfiCallbackHandles()) {
        var ext_names: std.ArrayListUnmanaged([]const u8) = .empty;
        var ext_it = gen.extern_functions.iterator();
        while (ext_it.next()) |e| {
            if (e.value_ptr.callback != null) try ext_names.append(gen.allocator, e.key_ptr.*);
        }
        std.mem.sort([]const u8, ext_names.items, {}, struct {
            fn lt(_: void, x: []const u8, y: []const u8) bool {
                return std.mem.lessThan(u8, x, y);
            }
        }.lt);
        for (ext_names.items) |name| try gen.genClosureCallbackTrampoline(name);
    }

    // Performans fazı: HANGİ serbest fonksiyon/kurucuların (transitif
    // olarak) ASLA istisna fırlatamayacağı kanıtlanabiliyorsa `genCall`/
    // `genConstruct`in çağrı-sonrası `emitExceptionCheck`i atlayabilmesi
    // için — bkz. `computeMustNotRaise`in belge notu. `self.classes`/
    // `self.functions` (yukarıdaki register* döngüleri) DOLU olmalı.
    try gen.computeMustNotRaise(module, extra_functions, extra_classes);

    // GG.20 (bkz. plan dosyası "ASAP güçlendirmesi — Tur 4"): `computeInlinableFunctions`DAN
    // ÖNCE (`isFuncInlineEligible`e bağımlılık YOK, AMA `exprHasUnsafeParamUse`/
    // `local_escape.zig`nin escape-kontrolleri `self.escaping_params`e
    // İHTİYAÇ DUYAR VE bunlar HERHANGİ bir gövde codegen'İNDEN ÖNCE
    // çağrılabilir) VE `self.func_defs` DOLU OLDUKTAN SONRA (yukarıdaki
    // `registerFunc` geçişleri).
    try gen.computeParamEscapes(module, extra_functions, extra_classes);

    // Faz GG.2 (bkz. nox-teknik-spesifikasyon.md §3.67): `computeMustNotRaise`DEN
    // SONRA (bağımlılık — bkz. `isFuncInlineEligible`) VE HERHANGİ bir gövde
    // codegen'İNDEN ÖNCE (`genMethod`/`genFunction`/`genMain`/`genMainAsync`
    // İçin AŞAĞIDAKİ döngüler `self.inlinable_funcs`e İHTİYAÇ DUYAR).
    try gen.computeInlinableFunctions(module, extra_functions, generic_template_names, extra_classes);

    // HH.3 (bkz. plan dosyası "`noxc explain`"): `explain_opts != null`
    // İSE, kurulum BURADA (self.classes/self.func_defs/self.escaping_params
    // TAMAMEN DOLU, AMA HİÇBİR gövde emisyonu HENÜZ BAŞLAMADI) TAMAMLANMIŞ
    // sayılır — HİÇBİR emisyon YAPMADAN ERKEN ÇIKILIR (bir `explain`
    // çağrısı BU YÜZDEN GERÇEK bir build'DEN DAHA UCUZDUR). `user_stmt_start`
    // İLE `module.body`nin BAŞINA BİRLEŞTİRİLEN core.nox/stdlib deyimleri
    // (bkz. `ExplainOptions`nin belge notu) ATLANIR.
    if (explain_opts) |opts| {
        if (opts.analysis) |buf| {
            try writeCallAnalysis(&gen, module, extra_functions, extra_classes, buf);
            return try allocator.dupe(u8, "");
        }
        const sink = opts.sink;
        var running_total: usize = 0;
        for (module.body[opts.user_stmt_start..]) |stmt| {
            if (stmt.kind == .func_def and stmt.kind.func_def.type_params.len == 0 and !containsName(generic_template_names, stmt.kind.func_def.name)) {
                running_total = 0;
                try collectExplainForBody(&gen, allocator, sink, stmt.kind.func_def.body, stmt.kind.func_def.params, &running_total);
            }
        }
        for (extra_functions) |fd| {
            running_total = 0;
            try collectExplainForBody(&gen, allocator, sink, fd.body, fd.params, &running_total);
        }
        for (module.body[opts.user_stmt_start..]) |stmt| {
            if (stmt.kind == .class_def and stmt.kind.class_def.type_params.len == 0 and !containsName(generic_class_template_names, stmt.kind.class_def.name)) {
                for (stmt.kind.class_def.methods) |m| {
                    running_total = 0;
                    try collectExplainForBody(&gen, allocator, sink, m.body, m.params, &running_total);
                }
            }
        }
        running_total = 0;
        try collectExplainForBody(&gen, allocator, sink, module.body[opts.user_stmt_start..], &.{}, &running_total);
        return try allocator.dupe(u8, "");
    }

    // Faz S.3: `$nox_trace_dispatch`/`$nox_gc_free_dispatch`in (bkz.
    // `genTraceDispatch`) hangi (`class_id`, isim) çiftlerine dal açacağını
    // bilmesi İÇİN — sınıf İÇEREN HER programda üretilir (bkz. onların
    // belge notu, `runtime/alloc/cycle_detector.zig`nin `dlsym` gerekçesiyle
    // TUTARLI: sınıfSIZ bir programda BU semboller HİÇ üretilmez).
    var class_ids: std.ArrayListUnmanaged(ClassIdEntry) = .empty;
    defer class_ids.deinit(allocator);
    for (module.body) |stmt| {
        if (stmt.kind == .class_def and stmt.kind.class_def.type_params.len == 0 and !containsName(generic_class_template_names, stmt.kind.class_def.name)) {
            const cd = stmt.kind.class_def;
            if (gen.flat_enums.contains(cd.name)) {
                try gen.genFlatEnumMethods(cd);
                continue;
            }
            for (cd.methods) |m| try gen.genMethod(cd.name, m);
            const cinfo = gen.classes.get(cd.name).?;
            try gen.genClassRelease(cd.name, cinfo);
            try gen.genClassEq(cd.name, cinfo);
            try gen.genClassTrace(cd.name, cinfo);
            try gen.genClassGcFree(cd.name, cinfo);
            try gen.genClassVtable(cd.name, cinfo);
            try class_ids.append(allocator, .{ .name = cd.name, .id = cinfo.class_id });
        }
    }
    for (extra_classes) |cd| {
        if (gen.flat_enums.contains(cd.name)) {
            try gen.genFlatEnumMethods(cd);
            continue;
        }
        for (cd.methods) |m| try gen.genMethod(cd.name, m);
        const cinfo = gen.classes.get(cd.name).?;
        try gen.genClassRelease(cd.name, cinfo);
        try gen.genClassEq(cd.name, cinfo);
        try gen.genClassTrace(cd.name, cinfo);
        try gen.genClassGcFree(cd.name, cinfo);
        try gen.genClassVtable(cd.name, cinfo);
        try class_ids.append(allocator, .{ .name = cd.name, .id = cinfo.class_id });
    }
    try dyn_share.genPublishFunctions(&gen);
    if (class_ids.items.len > 0) {
        try gen.genTraceDispatch(class_ids.items);
        try gen.genGcFreeDispatch(class_ids.items);
        try gen.genClassReleaseDispatch(class_ids.items);
        try gen.genClassNameDispatch(class_ids.items);
    }
    // Bulundu (bkz. proje belleği "modül-seviyesi global durum" planı):
    // `$nox_init_globals`/`$nox_deinit_globals`, SADECE modül GERÇEKTEN
    // üst-düzey `var_decl` İÇERİYORSA üretilir (sıfır-maliyetli yaygın
    // "global YOK" durumu) — HERHANGİ bir fonksiyon gövdesi ($main DAHİL)
    // üretilmeden ÖNCE (çağrı SİTELERİ, bkz. `registration.zig`nin
    // `genMain`ı VE `http_intrinsics.zig`/`async_thread.zig`nin worker
    // codegen'i, bu sembollere İSME göre başvurur — QBE tanım SIRASINDAN
    // BAĞIMSIZ çözer, ama TÜM üretim tek yerde toplanır).
    if (gen.module_globals.count() > 0) {
        try gen.genNoxInitGlobals(module);
        try gen.genNoxGlobalsAlloc();
        try gen.genNoxDeinitGlobals();
    }
    for (module.body) |stmt| {
        if (stmt.kind == .func_def and stmt.kind.func_def.type_params.len == 0 and !containsName(generic_template_names, stmt.kind.func_def.name)) {
            try gen.genFunction(stmt.kind.func_def);
        }
    }
    for (extra_functions) |fd| try gen.genFunction(fd);

    var loose: std.ArrayListUnmanaged(ast.Stmt) = .empty;
    defer loose.deinit(allocator);
    // `main_plan`: dilim deyimleri (`$nox_init_globals` worker'lar içindir) `main`de KAYNAK SIRASINDA yerinde çalışır; gevşek deyimler `loose`un ardışık alt dilimleridir.
    var plan: std.ArrayListUnmanaged(MainPlanItem) = .empty;
    defer plan.deinit(allocator);
    for (module.body, 0..) |stmt, i| {
        switch (stmt.kind) {
            .func_def, .class_def, .protocol_def, .extern_def, .import_stmt, .from_import_stmt, .type_alias => {},
            else => if (gen.stmtRunsInGlobalInit(stmt, i)) {
                try plan.append(allocator, .{ .init_stmt = stmt });
            } else {
                try loose.append(allocator, stmt);
                const at = loose.items.len - 1;
                if (plan.items.len > 0 and plan.items[plan.items.len - 1] == .loose_run and plan.items[plan.items.len - 1].loose_run.end == at) {
                    plan.items[plan.items.len - 1].loose_run.end = at + 1;
                } else {
                    try plan.append(allocator, .{ .loose_run = .{ .start = at, .end = at + 1 } });
                }
            },
        }
    }
    gen.main_plan = plan.items;
    // Faz 21 aşama 4: modül HERHANGİ bir async özelliği (async def/spawn/
    // await/Channel) kullanıyorsa `main`, üst düzey kodu bir fiber olarak
    // çalıştıran fiber-sarmalı bir kökle üretilir; kullanmıyorsa (büyük
    // çoğunluk) `genMain` DEĞİŞMEDEN, sıfır ek maliyetle çalışır.
    const use_async = moduleUsesAsync(module, extra_functions);
    // Performans (bkz. proje planı, "Nox tavan hızı" bölümü, Madde 3):
    // `--release` altında `$main`in otomatik havuzunun (`genMainAsync`,
    // `self.backend == .llvm`) CPU-sayısı YERİNE küçük bir sabite
    // düşüp düşmeyeceğine karar vermek İçİn — `genMain`nin (QBE yolu)
    // KENDİSİ BUNU HİÇ KULLANMAZ, SADECE `use_async == true` İKEN
    // `genMainAsync`e taşınır.
    const pin_single_worker = gen.globals_pinned;
    gen.top_guards = try @import("../typecheck/guard_normalize.zig").topLevelGuards(gen.allocator, module.body);
    try gen.genMain(loose.items, use_async, wants_multicore_pool, pin_single_worker);

    // `list[T]`nin elemanları heap-yönetimliyken (sınıf/iç içe liste) gereken
    // `$List_<...>_release` fonksiyonları — `string_data` gibi TEMBEL keşfedilir
    // (herhangi bir `resolveType`/`genListLit`/`releaseValueIfSet` çağrısı
    // sırasında). Bir kuyruk kullanılır çünkü BİR fonksiyonu üretmek (iç içe
    // liste durumunda) YENİ bir ihtiyacı keşfedebilir — `while` bunu geçişli
    // olarak TÜKETENE kadar döner.
    while (gen.list_release_queue.pop()) |item| {
        try gen.genListElemRelease(item.name, item.info);
    }

    // list[T] için derin yapısal eşitlik (bkz. görev "list/class için derin
    // yapısal eşitlik") — `list_release_queue` ile AYNI "sonda tüket" deseni
    // (bir `$List_..._eq`i üretmek İÇ İÇE bir liste durumunda YENİ bir
    // ihtiyacı keşfedebilir, bkz. `eqFnNameForList`/`eqMangleFor`).
    // v2.1.111: `dict_eq_queue` `list_eq_queue`yu (ve tersi) besleyebilir (`dict[str, list[dict[...]]]`) — İKİSİ de kuyruklar boşalana kadar birlikte tüketilir.
    while (gen.list_eq_queue.items.len > 0 or gen.dict_eq_queue.items.len > 0) {
        while (gen.list_eq_queue.pop()) |item| {
            try gen.genListEq(item.name, item.elem_qtype, item.elem_heap_info, item.elem_is_str);
        }
        while (gen.dict_eq_queue.pop()) |item| {
            try gen.genDictEq(item.name, item.info);
        }
    }

    // Faz U.4.3: her iç içe `def` deyimi için TEMBEL kaydedilen closure
    // gövdeleri (bkz. `ClosureFuncSpec`in belge notu) — AYNI "sonda tüket"
    // deseni; `while` KULLANILIR çünkü bir closure'ın GÖVDESİ BAŞKA bir
    // iç içe `def` İÇEREBİLİR (rastgele derinlik, bkz. `genClosureFunc`in
    // `self.current_path` güncellemesi).
    while (gen.closure_funcs.pop()) |spec| {
        try gen.genClosureFunc(spec);
    }

    // Faz C.1b: her (sınıf, metod) bağlı-değer çifti İçin TEK trampoline —
    // AYNI "sonda tüket" deseni (kayıtlar closure/fonksiyon gövdeleri
    // ÜRETİLİRKEN eklenir).
    while (gen.bound_method_specs.pop()) |spec| {
        try gen.genBoundMethodTrampoline(spec);
    }

    // Faz 21 aşama 4: her `spawn` çağrı sitesi için TEMBEL kaydedilen
    // sarmalayıcı fonksiyonlar (bkz. `SpawnWrapperSpec`in belge notu) —
    // AYNI "sonda tüket" deseni.
    while (gen.spawn_wrappers.pop()) |spec| {
        try gen.genSpawnWrapper(spec);
    }

    // stdlib fazı §D.1.6: her `nox.http.serve` çağrı sitesi için TEMBEL
    // kaydedilen sarmalayıcı fonksiyonlar (bkz. `HttpServeWrapperSpec`in
    // belge notu) — AYNI "sonda tüket" deseni.
    while (gen.http_serve_wrappers.pop()) |spec| {
        try gen.genHttpServeWrapper(spec);
    }

    // Faz "sunucu-tarafı WebSocket Upgrade": her `nox.http.serve_ws*`
    // çağrı sitesi için TEMBEL kaydedilen `ws_handle` sarmalayıcıları
    // (bkz. `HttpServeWsWrapperSpec`in belge notu) — AYNI "sonda tüket"
    // deseni.
    while (gen.http_serve_ws_wrappers.pop()) |spec| {
        try gen.genHttpServeWsWrapper(spec);
    }

    // Faz BB.4: her `nox.thread.start` çağrı sitesi için TEMBEL kaydedilen
    // sarmalayıcı fonksiyonlar (bkz. `ThreadWrapperSpec`in belge notu) —
    // AYNI "sonda tüket" deseni.
    while (gen.thread_wrappers.pop()) |spec| {
        try gen.genThreadStartWrapper(spec);
    }

    // Faz MN.7a: her `nox.thread.pool_run` çağrı sitesi için TEMBEL
    // kaydedilen sarmalayıcı fonksiyonlar (bkz. `PoolRunWrapperSpec`in
    // belge notu) — AYNI "sonda tüket" deseni.
    while (gen.pool_run_wrappers.pop()) |spec| {
        try gen.genPoolRunWrapper(spec);
        // Faz MN.8, Bulgu A: sibling worker'ların KENDİ slotu İçİn
        // modül-global ilklendirme/temizleme sarmalayıcıları — SADECE
        // spec'e KAYDEDİLDİLERSE (module_globals.count() > 0) ÜRETİLİR.
        if (spec.globals_init_wrapper_name) |n| try gen.genPoolRunGlobalsInitWrapper(n);
        if (spec.globals_deinit_wrapper_name) |n| try gen.genPoolRunGlobalsDeinitWrapper(n);
    }

    // B1/I6 (devam): tüketen `__init__` klonları — yalnızca bir kurucu çağrı sitesi onları seçtiyse (klon gövdeleri başka klonlara ihtiyaç duyabilir, sabit noktaya kadar).
    {
        var progressed = true;
        while (progressed) {
            progressed = false;
            for (module.body) |stmt| {
                if (stmt.kind == .class_def and stmt.kind.class_def.type_params.len == 0 and !containsName(generic_class_template_names, stmt.kind.class_def.name)) {
                    const cd = stmt.kind.class_def;
                    if (gen.init_clone_needed.contains(cd.name) and !gen.init_clone_emitted.contains(cd.name)) {
                        try gen.init_clone_emitted.put(allocator, cd.name, {});
                        try gen.genConsumingInitClone(cd);
                        progressed = true;
                    }
                }
            }
            for (extra_classes) |cd| {
                if (gen.init_clone_needed.contains(cd.name) and !gen.init_clone_emitted.contains(cd.name)) {
                    try gen.init_clone_emitted.put(allocator, cd.name, {});
                    try gen.genConsumingInitClone(cd);
                    progressed = true;
                }
            }
        }
    }

    // B1/I6 (genel işlevler/metodlar): tüketen klonlar (`<sembol>_c`) — yalnızca bir çağrı sitesi seçtiyse, sabit noktaya kadar.
    {
        var progressed = true;
        while (progressed) {
            progressed = false;
            for (module.body) |stmt| {
                if (stmt.kind == .func_def) {
                    const fd = stmt.kind.func_def;
                    if (gen.func_clone_needed.contains(fd.name) and !gen.func_clone_emitted.contains(fd.name)) {
                        try gen.func_clone_emitted.put(allocator, fd.name, {});
                        try gen.genFunctionConsuming(fd);
                        progressed = true;
                    }
                } else if (stmt.kind == .class_def and stmt.kind.class_def.type_params.len == 0 and !containsName(generic_class_template_names, stmt.kind.class_def.name)) {
                    const cd = stmt.kind.class_def;
                    for (cd.methods) |m| {
                        if (std.mem.eql(u8, m.name, "__init__")) continue;
                        const key = try std.fmt.allocPrint(allocator, "{s}_{s}", .{ cd.name, m.name });
                        if (gen.func_clone_needed.contains(key) and !gen.func_clone_emitted.contains(key)) {
                            try gen.func_clone_emitted.put(allocator, key, {});
                            try gen.genMethodConsuming(cd.name, m, key);
                            progressed = true;
                        }
                    }
                }
            }
            for (extra_functions) |fd| {
                if (gen.func_clone_needed.contains(fd.name) and !gen.func_clone_emitted.contains(fd.name)) {
                    try gen.func_clone_emitted.put(allocator, fd.name, {});
                    try gen.genFunctionConsuming(fd);
                    progressed = true;
                }
            }
            for (extra_classes) |cd| {
                for (cd.methods) |m| {
                    if (std.mem.eql(u8, m.name, "__init__")) continue;
                    const key = try std.fmt.allocPrint(allocator, "{s}_{s}", .{ cd.name, m.name });
                    if (gen.func_clone_needed.contains(key) and !gen.func_clone_emitted.contains(key)) {
                        try gen.func_clone_emitted.put(allocator, key, {});
                        try gen.genMethodConsuming(cd.name, m, key);
                        progressed = true;
                    }
                }
            }
        }
    }

    // Faz DD.1: her `nox.http.serve_multicore` çağrı sitesi için TEMBEL
    // kaydedilen worker fonksiyonları (bkz. `HttpServeMulticoreWorkerSpec`in
    // belge notu) — AYNI "sonda tüket" deseni.
    while (gen.http_serve_multicore_workers.pop()) |spec| {
        try gen.genHttpServeMulticoreWorker(spec);
    }

    // Faz 1 decorator (bkz. plan dosyası "Decorator sözdizimi + metadata-
    // tabanlı metaprogramming"): `$__nox_decorators` statik tablosu VE
    // `nox.reflect`in 6 SABİT-imzalı yerleşiği — KOŞULSUZ üretilir
    // (`decorated_functions` boş OLSA BİLE, `genNoxInitGlobals`nin AYNI
    // gerekçesi: bu semboller HERHANGİ bir programda `stdlib/nox/reflect.
    // nox` İTHAL EDİLİRSE referans EDİLİR). `gen.string_data`ya YENİ
    // girdiler EKLEDİĞİNDEN aşağıdaki `string_data` FLUSH döngüsünden
    // ÖNCE çalışmalıdır.
    //
    // Faz LLVM.4 (bulgu #2): `genDecoratorMetadata`nin KENDİSİ (`qbeRaw`
    // İLE `data $sym = {...}` array-literalleri üreten `decorators.zig`)
    // LLVM'e HİÇ taşınmadı — Decorator'lar Kapsam DIŞI (bkz. plan). Gerçek
    // decorator KULLANAN bir program `--release`de AÇIKÇA reddedilir;
    // decorator YOKSA (yaygın durum) SESSİZCE atlanır (`genNoxInitGlobals`
    // İLE AYNI "boşsa üretme" ilkesi).
    //
    // v1.142.9: tablolar artık backend-nötr (`emitDataWords`) — LLVM de
    // desteklenir (önceden `--release` + decorator `error.Unsupported`dı).
    try gen.genDecoratorMetadata(decorated_functions);
    // Faz B.5 + C.3: imza/constructor metadata tabloları — YALNIZCA
    // ilgili yerleşikler gerçekten çağrıldıysa (`uses_reflect_meta`).
    try gen.genReflectMetadata(decorated_functions, class_ctors);

    // Faz LLVM.7 (bkz. plan dosyası): `string_data`/`fmt_data` artık HER
    // İKİ backend'de de gerçek metin üretiyor — `.llvm` dalı `llvm_emit.
    // llvmStrHeaderConstant`/`llvmCStringConstant`i kullanır (bkz. onların
    // belge notu — ARC-pinned başlık bayt-düzeni QBE İLE BİREBİR AYNI).
    if (gen.backend == .qbe) {
        for (gen.string_data.items) |sd| {
            // `PINNED_REFCOUNT` (1<<30, bkz. `abi_layout.PINNED_REFCOUNT`nin
            // belge notu) — string literalinin görünmez ARC başlığı,
            // hiçbir gerçekçi retain/release dizisinin sıfıra indiremeyeceği
            // kadar büyük bir değerle başlar, bu yüzden `nox_rc_release` bu
            // statik belleği asla gerçekten serbest bırakmaya çalışmaz (bkz.
            // `.string_lit` kolu).
            const packed_header = packStrHeader(sd.byte_len, if (sd.is_ascii) STR_ASCII_TRUE else STR_ASCII_FALSE);
            try gen.out.writer.print("data {s} = {{ l {d}, l {d}, b \"{s}\", b 0 }}\n", .{ sd.symbol, PINNED_REFCOUNT, packed_header, sd.escaped });
        }

        // `print(list[T]/sınıf)` görüntülemesinin (bkz. `internFmtString`)
        // sınıf/alan adı fragmanları — `string_data`nın AKSİNE pinned-refcount
        // başlığı OLMADAN, düz birer `printf` format dizesi olarak yayılır.
        for (gen.fmt_data.items) |fd| {
            try gen.out.writer.print("data {s} = {{ b \"{s}\", b 0 }}\n", .{ fd.symbol, fd.escaped });
        }
        for (gen.fnval_static.keys()) |fname| {
            try gen.out.writer.print("data ${s}__fnval_static = {{ l {d}, l ${s}__fnval, l ${s}__fnval_release }}\n", .{ fname, FNVAL_STATIC_REFCOUNT, fname, fname });
        }
    } else {
        for (gen.string_data.items) |sd| {
            const packed_header = packStrHeader(sd.byte_len, if (sd.is_ascii) STR_ASCII_TRUE else STR_ASCII_FALSE);
            const name = if (sd.symbol.len > 0 and sd.symbol[0] == '$') sd.symbol[1..] else sd.symbol;
            const line = try llvm_emit.llvmStrHeaderConstant(allocator, name, PINNED_REFCOUNT, packed_header, sd.raw);
            try gen.out.writer.writeAll(line);
        }
        for (gen.fmt_data.items) |fd| {
            const name = if (fd.symbol.len > 0 and fd.symbol[0] == '$') fd.symbol[1..] else fd.symbol;
            const line = try llvm_emit.llvmCStringConstant(allocator, name, fd.raw);
            try gen.out.writer.writeAll(line);
        }
        for (gen.fnval_static.keys()) |fname| {
            const sym = try std.fmt.allocPrint(allocator, "{s}__fnval_static", .{fname});
            const tramp = try std.fmt.allocPrint(allocator, "${s}__fnval", .{fname});
            const rel = try std.fmt.allocPrint(allocator, "${s}__fnval_release", .{fname});
            const rc = try std.fmt.allocPrint(allocator, "{d}", .{FNVAL_STATIC_REFCOUNT});
            const line = try llvm_emit.llvmWordArrayConstant(allocator, sym, &.{ rc, tramp, rel }, gen.isWasmTarget());
            // sayaç atomik olarak değiştirilir: `constant` değil, yazılabilir `global` olmalı
            const mutable = try std.mem.replaceOwned(u8, allocator, line, " constant ", " global ");
            try gen.out.writer.writeAll(mutable);
        }
    }

    // Faz LLVM.4/5: `qbeCall`/`qbeCallVariadic`nin BİRİKTİRDİĞİ `declare`
    // satırları (bkz. `Codegen.llvm_pending_declares`nin belge notu) —
    // TÜM fonksiyon gövdeleri (`define ... { ... }`) yazıldıktan SONRA,
    // modülün SONUNA flush edilir. Bulundu (Faz LLVM.5): `gen.llvm_defined_
    // syms`de (BU noktada TAMAMEN dolu — bkz. onun belge notu) OLAN bir
    // isim İçin biriktirilmiş `declare` ATLANIR — o sembol ZATEN BURADAN
    // ÖNCE bir `define` ALMIŞTIR (declare+define ÇAKIŞMASINI KESİN olarak
    // önler, `List_JsonValue_release` GİBİ TEMBEL-kaydedilen sentetik
    // yardımcılarda GERÇEK bir hata bulunup düzeltildi).
    if (gen.backend == .llvm) {
        for (gen.llvm_pending_declares.items) |decl| {
            if (gen.llvm_defined_syms.contains(decl.name)) continue;
            try gen.out.writer.writeAll(decl.line);
        }
        // `qbeJnzCold`un `!prof !0` dal ağırlığı (true = hata yolu: 1, false = sıcak yol: 4000).
        try gen.out.writer.writeAll("!0 = !{!\"branch_weights\", i32 1, i32 4000}\n");
        // v2.1.82: TBAA — `!1` liste uzunluğu, `!2` liste elemanı erişim etiketi (bkz. `Codegen.mem_tag`).
        try gen.out.writer.writeAll("!1 = !{!3, !3, i64 0}\n!2 = !{!4, !4, i64 0}\n!3 = !{!\"nox.list.len\", !5}\n!4 = !{!\"nox.list.elem\", !5}\n!5 = !{!\"nox.root\"}\n!6 = !{!7, !7, i64 0}\n!7 = !{!\"nox.list.data\", !5}\n");
    }

    const ir_text = try gen.out.toOwnedSlice();
    return mangleNonAsciiSymbols(allocator, ir_text);
}

/// Unicode tanımlayıcılar (`größe`, `Öğrenci`) QBE/LLVM sembol adlarında geçerli değildir: tırnak DIŞINDAki her UTF-8 baytı `.xHH`
/// olarak kaçışlanır (tırnak içindeki dize verileri aynen kalır). Salt-ASCII çıktı bit-bit aynı kalır (kopya yok).
fn mangleNonAsciiSymbols(allocator: std.mem.Allocator, ir: []u8) CodegenError![]u8 {
    var any = false;
    for (ir) |c| if (c >= 0x80) {
        any = true;
        break;
    };
    if (!any) return ir;
    var out = std.ArrayList(u8).empty;
    var in_quote = false;
    var i: usize = 0;
    while (i < ir.len) : (i += 1) {
        const c = ir[i];
        if (in_quote) {
            try out.append(allocator, c);
            if (c == '\\' and i + 1 < ir.len) {
                i += 1;
                try out.append(allocator, ir[i]);
            } else if (c == '"') in_quote = false;
            continue;
        }
        if (c == '"') {
            in_quote = true;
            try out.append(allocator, c);
        } else if (c >= 0x80) {
            const hex = "0123456789abcdef";
            try out.appendSlice(allocator, &.{ '.', 'x', hex[c >> 4], hex[c & 15] });
        } else try out.append(allocator, c);
    }
    allocator.free(ir);
    return out.toOwnedSlice(allocator);
}

fn nameLessThan(_: void, x: []const u8, y: []const u8) bool {
    return std.mem.lessThan(u8, x, y);
}
