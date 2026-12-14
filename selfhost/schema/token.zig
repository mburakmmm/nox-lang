//! Nox token tanımları.

pub const TokenKind = enum {
    // literals
    int_lit,
    float_lit,
    string_lit,
    /// Bulundu (bkz. proje belleği "f-string + augmented atama" görevi):
    /// `f"..."`/`F'...'` — HAM metin (öneki/tırnakları/kaçışları/`{...}`
    /// interpolasyonlarını OLDUĞU GİBİ İÇEREN tek bir token, parser'ın
    /// KENDİ durum makinesiyle segment'lere bölünüp `str()`+`+` zincirine
    /// desugar edilir (bkz. plan dosyası — YENİ bir AST türü GEREKMEZ).
    fstring_lit,
    identifier,

    // keywords
    kw_def,
    kw_class,
    kw_if,
    kw_elif,
    kw_else,
    kw_while,
    kw_for,
    kw_in,
    kw_return,
    kw_pass,
    kw_break,
    kw_continue,
    kw_del,
    kw_and,
    kw_or,
    kw_not,
    kw_true,
    kw_false,
    kw_none,
    kw_raise,
    kw_try,
    kw_except,
    kw_finally,
    kw_as,
    kw_lowlevel,
    kw_protocol,
    kw_extern,
    kw_from,
    kw_async,
    kw_await,
    kw_spawn,
    kw_import,
    kw_with_rt,
    /// Faz FFI.4 (bkz. nox-teknik-spesifikasyon.md §3.150): `extern def`in
    /// OPSİYONEL `retains(param1, param2, ...)` yan tümcesi — `with_rt`İLE
    /// AYNI konumda (`from "lib"`DEN SONRA, `newline`DEN ÖNCE) tanınır.
    kw_retains,
    kw_with,
    kw_defer,
    kw_lambda,
    kw_is,

    // punctuation
    colon,
    /// `:=` — tip yazmadan yerel bildirimi (O1, v2.2.20); yalnızca parantez dışında üretilir.
    colon_assign,
    /// `;` deyim ayırıcı (dil yüzeyi 1, v2.2.21).
    semicolon,
    /// `...` (Ellipsis) — yalnızca gövde yer tutucusu (dil yüzeyi 1, v2.2.21).
    ellipsis,
    comma,
    dot,
    l_paren,
    r_paren,
    l_bracket,
    r_bracket,
    l_brace,
    r_brace,
    arrow, // ->
    /// Faz FF.6 (bkz. nox-teknik-spesifikasyon.md §3.65): `T | None`
    /// (Optional) tip ifadesinin ayracı. **v3 madde 2 (bitwise operatörler,
    /// bkz. nox-teknik-spesifikasyon.md ilgili bölüm) İLE ARTIK bu iddia
    /// GÜNCEL DEĞİL** — `|` ARTIK değer ifadelerinde de (bitwise-or)
    /// kullanılıyor; iki kullanım `parseTypeExpr` (tip konumu) İLE değer-
    /// ifade zincirinin (`parseBitOr`) AYRI giriş noktaları OLDUĞUNDAN
    /// sözdizimsel olarak ASLA karışmaz — token'ın KENDİSİ tek/paylaşımlı.
    pipe, // |
    amp, // &
    caret, // ^
    tilde, // ~
    lt_lt, // <<
    gt_gt, // >>
    /// v2.9.12 (FD1.1): mantıksal (işaretsiz) sağa kaydırma `>>>`.
    gt_gt_gt, // >>>
    /// Faz 1 (bkz. nox-teknik-spesifikasyon.md decorator bölümü): `@isim`
    /// decorator satırının başlatıcısı. Dilde BAŞKA HİÇBİR yerde
    /// kullanılmadığından SIFIR çakışma riski taşır.
    at_sign, // @

    // operators
    plus,
    minus,
    star,
    slash,
    slash_slash, // //
    percent,
    star_star, // **
    eq_eq,
    not_eq,
    lt,
    lt_eq,
    gt,
    gt_eq,
    assign, // =

    // Bulundu (bkz. proje belleği "f-string + augmented atama" görevi):
    // augmented atama (`+=` vb.) — parser'da `target = target OP value`e
    // desugar edilir (checker/codegen'de SIFIR yeni kod, bkz. plan
    // dosyası). `**=`/`//=` İKİ karakterlik temel operatörün (`**`/`//`)
    // ÜZERİNE bir ÜÇÜNCÜ `=` karakteri gerektirir.
    plus_eq, // +=
    minus_eq, // -=
    star_eq, // *=
    slash_eq, // /=
    slash_slash_eq, // //=
    percent_eq, // %=
    star_star_eq, // **=
    amp_eq, // &=
    pipe_eq, // |=
    caret_eq, // ^=
    lt_lt_eq, // <<=
    gt_gt_eq, // >>=
    gt_gt_gt_eq, // >>>=

    // structure
    newline,
    indent,
    dedent,
    eof,
};

pub const Token = struct {
    kind: TokenKind,
    lexeme: []const u8,
    /// 1-tabanlı BAŞLANGIÇ satırı/sütunu.
    line: u32,
    col: u32,
    /// Gerçek span sistemi (bkz. plan dosyası "Gerçek span sistemi +
    /// yapılandırılmış tanılamalar") — SAF ekleme alanları: `line`/`col`nin
    /// (BAŞLANGIÇ) DAVRANIŞI/ANLAMI DEĞİŞMEZ. HİÇBİR token türü BİRDEN FAZLA
    /// satıra YAYILMADIĞINDAN (string/identifier/sayı literalleri TEK
    /// satırda taranır) `end_line`, PRATİKTE HER ZAMAN `line`e EŞİTTİR —
    /// yine de AÇIKÇA TUTULUR (gelecekte çok-satırlı bir token türü
    /// EKLENİRSE bu VARSAYIM tek bir yerde — `lexer.zig`nin token inşa
    /// noktaları — GÜNCELLENİR, `Span` TÜKETİCİLERİ ETKİLENMEZ).
    start_byte: usize = 0,
    end_byte: usize = 0,
    end_line: u32 = 0,
    end_col: u32 = 0,
};

/// Faz T.4a: normal token akışının ATTIĞI (bkz. `lexer.zig`nin `tokenize`i)
/// yorum/boş-satır bilgisini KORUYAN ayrı bir "trivia" akışı — gelecekteki
/// bir formatlayıcının (Faz T.4b) yorumları/boş satırları en yakın `ast.Stmt`
/// (bkz. `ast.Stmt.line`, Faz T.1) ile hizalayarak YENİDEN yerleştirebilmesi
/// İÇİNDİR. `lexer.tokenize` (ÇOĞU tüketici — parser/checker/codegen/testler)
/// BUNU HİÇ ÜRETMEZ (davranış/performans DEĞİŞMEZ); yalnızca YENİ
/// `lexer.tokenizeWithTrivia` doldurur.
pub const TriviaKind = enum { comment, blank_line };

pub const Trivia = struct {
    kind: TriviaKind,
    /// 1-tabanlı kaynak satırı (bkz. `Token.line`/`ast.Stmt.line` İLE AYNI ölçek).
    line: u32,
    /// yalnızca `.comment` İÇİN: `#` DAHİL, satır sonuna kadar ham metin
    /// (baştaki girinti/boşluk DAHİL DEĞİL — formatlayıcı girintiyi KENDİSİ
    /// yeniden hesaplar, bkz. modül üstü not).
    text: []const u8 = "",
    /// `.comment` İÇİN: `true` İSE bu yorumdan ÖNCE AYNI satırda kod
    /// VARDI ("trailing" — ör. `x = 1  # açıklama`); `false` İSE satır
    /// TAMAMEN yorumdan oluşuyordu ("standalone").
    trailing: bool = false,
};

const keyword_table = .{
    .{ "def", TokenKind.kw_def },
    .{ "class", TokenKind.kw_class },
    .{ "if", TokenKind.kw_if },
    .{ "elif", TokenKind.kw_elif },
    .{ "else", TokenKind.kw_else },
    .{ "while", TokenKind.kw_while },
    .{ "for", TokenKind.kw_for },
    .{ "in", TokenKind.kw_in },
    .{ "return", TokenKind.kw_return },
    .{ "pass", TokenKind.kw_pass },
    .{ "break", TokenKind.kw_break },
    .{ "continue", TokenKind.kw_continue },
    .{ "del", TokenKind.kw_del },
    .{ "and", TokenKind.kw_and },
    .{ "or", TokenKind.kw_or },
    .{ "not", TokenKind.kw_not },
    .{ "True", TokenKind.kw_true },
    .{ "False", TokenKind.kw_false },
    .{ "None", TokenKind.kw_none },
    .{ "raise", TokenKind.kw_raise },
    .{ "try", TokenKind.kw_try },
    .{ "except", TokenKind.kw_except },
    .{ "finally", TokenKind.kw_finally },
    .{ "as", TokenKind.kw_as },
    .{ "lowlevel", TokenKind.kw_lowlevel },
    .{ "protocol", TokenKind.kw_protocol },
    .{ "extern", TokenKind.kw_extern },
    .{ "from", TokenKind.kw_from },
    .{ "async", TokenKind.kw_async },
    .{ "await", TokenKind.kw_await },
    .{ "spawn", TokenKind.kw_spawn },
    .{ "import", TokenKind.kw_import },
    .{ "with_rt", TokenKind.kw_with_rt },
    .{ "retains", TokenKind.kw_retains },
    .{ "with", TokenKind.kw_with },
    .{ "defer", TokenKind.kw_defer },
    .{ "lambda", TokenKind.kw_lambda },
    .{ "is", TokenKind.kw_is },
};

/// Bir tanımlayıcı sözcüğün anahtar kelime olup olmadığını denetler.
pub fn lookupKeyword(word: []const u8) ?TokenKind {
    inline for (keyword_table) |entry| {
        if (@import("std").mem.eql(u8, word, entry[0])) return entry[1];
    }
    return null;
}

const std = @import("std");

test "lookupKeyword tanınan anahtar kelimeleri bulur" {
    try std.testing.expectEqual(TokenKind.kw_def, lookupKeyword("def").?);
    try std.testing.expectEqual(TokenKind.kw_none, lookupKeyword("None").?);
}

test "lookupKeyword anahtar kelime olmayan sözcükte null döner" {
    try std.testing.expectEqual(@as(?TokenKind, null), lookupKeyword("foo"));
}
