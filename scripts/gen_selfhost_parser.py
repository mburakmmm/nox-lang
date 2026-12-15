#!/usr/bin/env python3
"""noxc-nightly Aşama 2.C/3/4: `selfhost/{parser,formatter,typecheck,codegen}.nox.in` şablonlarından `selfhost/{parser,formatter,typecheck,codegen}.nox` üretir.

Tek kaynaktan türetilenler (elle çoğaltılmaz; ast.zig/token.zig değişince `--check` kırılır):
  {{K:ad}}          `selfhost/schema/token.zig` `TokenKind` sayısı
  {{T:Birlesim.v}}  birleşim (union) varyant etiketi (ör. `{{T:Expr.binary}}`, `{{T:StmtKind.if_stmt}}`)
  {{O:Yapi.alan}}   yapı düğümünde alanın sözcük ofseti (ör. `{{O:Binary.left}}`)
  {{E:Enum.v}}      enum sıra sayısı (ör. `{{E:BinaryOp.add}}`)
  {{SZ:Yapi}}       yapı düğümünün sözcük sayısı (kopyalama için)
  {{FROM_AST}}      şablonda kullanılan `mk_*`/`Ast`/yazıcı adlarının `from ast_schema import ...` satırı
  {{NONE}}          `opt(str)`/`opt(slice)` "yok" işareti
  {{RESERVED_SYMBOLS}} `selfhost/schema/reserved_symbols.zig` ad listesi (`list[str]` değişmezi)
  {{WASM_ABI_NAMES}}/{{WASM_ABI_SIGS}} `wasm_abi_table.zig` + libc imzaları (ada göre sıralı `list[str]` değişmezleri)

Kullanım: scripts/gen_selfhost_parser.py          (selfhost/parser.nox'u yazar)
          scripts/gen_selfhost_parser.py --check  (güncel değilse çıkış 1; precheck/CI)
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gen_selfhost_ast as ga  # noqa: E402
import gen_selfhost_lexer as gl  # noqa: E402

ROOT = ga.ROOT
TEMPLATES = [
    (os.path.join(ROOT, "selfhost/parser.nox.in"), os.path.join(ROOT, "selfhost/parser.nox")),
    (os.path.join(ROOT, "selfhost/formatter.nox.in"), os.path.join(ROOT, "selfhost/formatter.nox")),
    (os.path.join(ROOT, "selfhost/typecheck.nox.in"), os.path.join(ROOT, "selfhost/typecheck.nox")),
    # Aşama 4: Nox kod üreteci (compiler/codegen_qbe/* portu).
    (os.path.join(ROOT, "selfhost/codegen.nox.in"), os.path.join(ROOT, "selfhost/codegen.nox")),
    # Aşama 5.1a: Nox modül yükleyici (compiler/module_loader.zig portu, noxc-nox).
    (os.path.join(ROOT, "selfhost/loader.nox.in"), os.path.join(ROOT, "selfhost/loader.nox")),
    # Aşama 5.1a-2: sözdizimi tanısı (compiler/syntax_report.zig portu).
    (os.path.join(ROOT, "selfhost/syntax_report.nox.in"), os.path.join(ROOT, "selfhost/syntax_report.nox")),
    # Aşama 5.1d-2: --host-abi/--export-*/expand/public-api için düz AST erişimi (host_adapt.zig/public_api.zig karşılığı hostabi.nox).
    (os.path.join(ROOT, "selfhost/hostast.nox.in"), os.path.join(ROOT, "selfhost/hostast.nox")),
    # Aşama 7.6: Nox `noxlsp` (compiler/lsp_main.zig + lsp_nav.zig portu; ayrı giriş dosyası → bin/noxlsp).
    (os.path.join(ROOT, "selfhost/noxlsp.nox.in"), os.path.join(ROOT, "selfhost/noxlsp.nox")),
]

HEADER = """# ÜRETİLMİŞ DOSYA: elle DÜZENLEMEYİN. Kaynak: selfhost/parser.nox.in (+ selfhost/schema/token.zig, compiler/parser/ast.zig şeması).
# Yeniden üretmek için: scripts/gen_selfhost_parser.py   (güncel mi: --check)
"""


def build_tables(types):
    gen = ga.Gen(types)
    tags = {}
    offs = {}
    enums = {}
    sizes = {}
    for name, ty in types.items():
        if ty["kind"] == "enum":
            for i, n in enumerate(ty["names"]):
                enums[f"{name}.{n}"] = i
        elif ty["kind"] == "union":
            for i, (vname, _, _) in enumerate(ty["fields"]):
                tags[f"{name}.{vname}"] = i
        elif ty["kind"] == "struct" and name != "Module":
            off = 0
            for fname, ftype, _ in ty["fields"]:
                t = ga.parse_type(ftype)
                if t[0] == "skip":
                    continue
                offs[f"{name}.{fname}"] = off
                off += gen.size(t)
            sizes[name] = off
    return tags, offs, enums, sizes


def reserved_symbols_literal():
    """`{{RESERVED_SYMBOLS}}`: `selfhost/schema/reserved_symbols.zig` `names` dizisi (kullanıcı işlevi `nox_user_` öneki), Nox `list[str]` değişmezi olarak."""
    src = open(os.path.join(ROOT, "selfhost/schema/reserved_symbols.zig"), encoding="utf-8").read()
    m = re.search(r"pub const names = \[_\]\[\]const u8\{(.*?)\n\};", src, re.S)
    if not m:
        raise SystemExit("gen_selfhost_parser: reserved_symbols.zig `names` bulunamadı")
    body = re.sub(r"//[^\n]*", "", m.group(1))
    names = re.findall(r'"([^"\\]*)"', body)
    return "[" + ", ".join('"' + n + '"' for n in names) + "]"


def wasm_abi_literals():
    """`{{WASM_ABI_NAMES}}` / `{{WASM_ABI_SIGS}}`: `selfhost/schema/wasm_abi_table.zig` (üretici `gen_wasm_abi.py`) + `llvm_emit.zig` `libc_abi`
    (printf/strcmp), ada göre sıralı iki `list[str]` değişmezi; imza = parametre sınıfları + ":" + dönüş sınıfı (Nox ikili arama)."""
    src = open(os.path.join(ROOT, "selfhost/schema/wasm_abi_table.zig"), encoding="utf-8").read()
    ents = re.findall(r'\.\{ "([A-Za-z0-9_]+)", Entry\{ \.params = "([A-Za-z]*)", \.ret = \'(.)\' \} \}', src)
    if len(ents) < 100:
        raise SystemExit("gen_selfhost_parser: wasm_abi_table.zig girdileri bulunamadı")
    tab = {n: p + ":" + r for n, p, r in ents}
    tab.setdefault("printf", "P:W")
    tab.setdefault("strcmp", "PP:W")
    ks = sorted(tab, key=lambda k: k.encode())
    return ("[" + ", ".join('"' + k + '"' for k in ks) + "]", "[" + ", ".join('"' + tab[k] + '"' for k in ks) + "]")


def generate(template):
    types = ga.load_schema()
    tags, offs, enums, sizes = build_tables(types)
    kinds = gl.token_kinds()
    tpl = open(template, encoding="utf-8").read()

    def sub(table, label):
        def f(m):
            key = m.group(1)
            if key not in table:
                raise SystemExit(f"gen_selfhost_parser: bilinmeyen {label} {key!r}")
            return str(table[key])
        return f

    out = re.sub(r"\{\{K:([a-z_]+)\}\}", sub(kinds, "token türü"), tpl)
    out = re.sub(r"\{\{T:([A-Za-z_.]+)\}\}", sub(tags, "birleşim varyantı"), out)
    out = re.sub(r"\{\{O:([A-Za-z_.]+)\}\}", sub(offs, "alan ofseti"), out)
    out = re.sub(r"\{\{SZ:([A-Za-z_.]+)\}\}", sub(sizes, "yapı boyutu"), out)
    out = re.sub(r"\{\{E:([A-Za-z_.]+)\}\}", sub(enums, "enum değeri"), out)
    out = out.replace("{{NONE}}", str(ga.NONE))
    if "{{TOKEN_NAMES}}" in out:
        # Aşama 5.1a-2: `TokenKind` adları bildirim sırasıyla (`@tagName` karşılığı; `syntax_report.kindName` varsayılanı).
        out = out.replace("{{TOKEN_NAMES}}", "[" + ", ".join('"' + n + '"' for n in sorted(kinds, key=lambda k: kinds[k])) + "]")
    if "{{RESERVED_SYMBOLS}}" in out:
        out = out.replace("{{RESERVED_SYMBOLS}}", reserved_symbols_literal())
    if "{{WASM_ABI_NAMES}}" in out:
        wn, ws = wasm_abi_literals()
        out = out.replace("{{WASM_ABI_NAMES}}", wn).replace("{{WASM_ABI_SIGS}}", ws)
    names = sorted(set(re.findall(r"\b((?:mk|cp)_[A-Za-z_]+)\b", out)))
    names += ["Ast", "dump_module", "put", "at"]
    out = out.replace("{{FROM_AST}}", "from ast_schema import " + ", ".join(sorted(set(names))))
    left = re.search(r"\{\{(K|T|O|E|SZ|FROM_AST|NONE)\b", out)
    if left:
        raise SystemExit("gen_selfhost_parser: çözülmemiş yer tutucu kaldı: " + out[left.start():][:40])
    if os.path.basename(template) in STRIP_COMMENT_TEMPLATES:
        out = compact_indent(strip_comment_lines(out))
    return HEADER + out


# v2.9.3: derleyici (ve tohum) kaynak dosyasını en çok 1 MiB okur (`loader.read_source`, `FileTooBig`). Büyük şablonlarda
# yalnız-yorum satırları üretilen dosyada boş satıra çevrilir: satır numaraları şablonla aynı kalır, yorumların kaynağı `.nox.in`dir.
# v2.9.19: aynı şablonlarda girinti de sıkıştırılır (4 boşluk -> 1; şablonda tüm girintiler 4'ün katıdır, çok satırlı dize yoktur;
# tohum dahil derleyici tutarlı her girinti genişliğini kabul eder). Satır numaraları yine değişmez.
SOURCE_LIMIT = 1048576
STRIP_COMMENT_TEMPLATES = {"codegen.nox.in"}


def compact_indent(text):
    out = []
    for ln in text.split("\n"):
        n = len(ln) - len(ln.lstrip(" "))
        if n % 4:
            raise SystemExit("gen_selfhost_parser: girinti 4'ün katı değil: " + ln[:60])
        out.append(" " * (n // 4) + ln[n:])
    return "\n".join(out)


def strip_comment_lines(text):
    return "\n".join("" if ln.lstrip().startswith("#") else ln for ln in text.split("\n"))


def nox_str_literal(s):
    out = []
    for ch in s:
        if ch == "\\":
            out.append("\\\\")
        elif ch == '"':
            out.append('\\"')
        elif ch == "\n":
            out.append("\\n")
        elif ch == "\r":
            out.append("\\r")
        elif ch == "\t":
            out.append("\\t")
        else:
            out.append(ch)
    return '"' + "".join(out) + '"'


def generate_wasm_host_js():
    # Aşama 5.1c: Zig `@embedFile("wasm_host.mjs")` karşılığı (noxc-nox `run --target wasm32-*` Node sürücüsünü yazar).
    src = open(os.path.join(ROOT, "runtime/wasm_host/wasm_host.mjs"), encoding="utf-8").read()
    lines = [
        "# ÜRETİLMİŞ DOSYA: elle DÜZENLEMEYİN. Kaynak: runtime/wasm_host/wasm_host.mjs (scripts/gen_selfhost_parser.py).",
        "# noxc-nox `run --target wasm32-*`: Zig `WASM_HOST_JS` (`@embedFile`) karşılığı.",
        "",
        "",
        "def text() -> str:",
        "    parts: list[str] = []",
    ]
    # Satır başına bir parça: tek dev literal yerine ayrıştırıcı/IR dostu.
    for ln in src.splitlines(keepends=True):
        lines.append("    parts.append(" + nox_str_literal(ln) + ")")
    lines.append('    return "".join(parts)')
    return "\n".join(lines) + "\n"


EXTRA_OUTPUTS = [(generate_wasm_host_js, os.path.join(ROOT, "selfhost/wasm_host_js.nox"))]


def main():
    rc = 0
    jobs = [((lambda t=t: generate(t)), t, o) for t, o in TEMPLATES] + [(f, "", o) for f, o in EXTRA_OUTPUTS]
    for gen, template, output in jobs:
        text = gen()
        rel = os.path.relpath(output, ROOT)
        if len(text.encode("utf-8")) > SOURCE_LIMIT:
            print(f"{rel}: {len(text.encode('utf-8'))} bayt > {SOURCE_LIMIT} (derleyicinin kaynak dosyası sınırı); şablonu bölün", file=sys.stderr)
            rc = 1
        if "--check" in sys.argv:
            cur = open(output, encoding="utf-8").read() if os.path.exists(output) else ""
            if cur != text:
                print(f"{rel} güncel değil: scripts/gen_selfhost_parser.py çalıştırın", file=sys.stderr)
                rc = 1
            else:
                print(f"{rel} güncel")
            continue
        open(output, "w", encoding="utf-8").write(text)
        print(f"yazıldı: {rel} ({len(text.splitlines())} satır)")
    return rc


if __name__ == "__main__":
    sys.exit(main())
