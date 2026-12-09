#!/usr/bin/env python3
"""Aşama 7.6 parite aracı: Zig `noxlsp` (başvuru, compiler/lsp_main.zig) ile Nox `noxlsp` (selfhost/noxlsp.nox) aynı stdio
oturumlarında bayt bayt karşılaştırılır.

Her oturum bir ileti listesidir; iletiler tek seferde yazılır, stdin kapatılır, stdout çerçevelerine bölünür. Çıktı iletileri,
stderr ve çıkış kodu karşılaştırılır. Yalnız Zig'in karma tablo sırasına bıraktığı sonuçlar sıralanarak karşılaştırılır:
`textDocument/completion` öğeleri ve çok dosyalı `references`/`rename` sonuçları (içerik aynı olmalı).

Kullanım: scripts/lsp_diff.py [--ref zig-out/bin/noxlsp] [--new zig-out/bin/noxlsp-nox] [--only <ad>] [-v]
Çıktı: `VERDICT: PASS|FAIL (N oturum, M ileti, K fark)`; FAIL'de çıkış 1.
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def frame(obj):
    body = obj if isinstance(obj, (bytes, bytearray)) else json.dumps(obj).encode()
    return b"Content-Length: %d\r\n\r\n" % len(body) + body


def split_frames(data):
    out = []
    i = 0
    while i < len(data):
        j = data.find(b"\r\n\r\n", i)
        if j < 0:
            out.append(("TRAILING", data[i:]))
            break
        hdr = data[i:j].decode(errors="replace")
        n = None
        for ln in hdr.split("\r\n"):
            if ln.lower().startswith("content-length:"):
                n = int(ln.split(":", 1)[1])
        if n is None:
            out.append(("BADHDR", data[i:]))
            break
        out.append(("MSG", data[j + 4:j + 4 + n]))
        i = j + 4 + n
    return out


def run(server, payload, env, timeout=120):
    t0 = time.time()
    p = subprocess.run([server], input=payload, capture_output=True, env=env, timeout=timeout)
    return p.stdout, p.stderr, p.returncode, time.time() - t0


def normalize(body, method):
    """Sırası belirsiz sonuçları kanonik biçime getirir (içerik korunur)."""
    try:
        msg = json.loads(body)
    except ValueError:
        return body
    res = msg.get("result")
    if method == "textDocument/completion" and isinstance(res, list):
        msg["result"] = sorted(res, key=lambda x: json.dumps(x, sort_keys=True))
    elif method == "textDocument/references" and isinstance(res, list):
        msg["result"] = sorted(res, key=lambda x: json.dumps(x, sort_keys=True))
    elif method == "textDocument/rename" and isinstance(res, dict) and isinstance(res.get("changes"), dict):
        ch = res["changes"]
        res["changes"] = {k: sorted(ch[k], key=lambda x: json.dumps(x, sort_keys=True)) for k in sorted(ch)}
    else:
        return body
    return json.dumps(msg, sort_keys=True).encode()


# ---------------------------------------------------------------- korpus

DOC_MAIN = '''from util import helper, Shape as Sh
import util
import nox.strings
import nox.strings as ns

class Point:
    x: int
    y: int

    def __init__(self, x: int, y: int) -> None:
        self.x = x
        self.y = y

    def dist(self, other: Point) -> float:
        dx: int = self.x - other.x
        return float(dx * dx)

def add(a: int, b: int = 2) -> int:
    total: int = a + b
    for i in range(3):
        total = total + i
    return total

async def fetch(url: str, retries: int) -> str:
    return url

def opt(v: int | None, f: (int, str) -> bool, d: dict[str, list[int]]) -> None:
    pass

def body(n: int) -> int:
    k := 5
    s := "x"
    q := add(n, 1)
    fl := 1.5
    bb := True
    try:
        n = n + 1
    except ValueError as e:
        print(e)
    finally:
        pass
    if n > 3:
        z: int = 1
    elif n > 2:
        z2: int = 2
    else:
        z3: int = 3
    while n > 0:
        n = n - 1
    lowlevel:
        w: int = 0
    return add(add(n, k), b=len(s)) + q

p = Point(1, 2)
r = add(1, 2)
h = helper(3)
u = util.helper(4)
v = util.Shape()
c = nox.strings.byte_len("x")
d = ns.byte_len("y")
sh = Sh()
print(p.dist(Point(3, 4)), r, h, u, c, d)
'''

DOC_UTIL = '''def helper(n: int) -> int:
    return n * 2

class Shape:
    def __init__(self) -> None:
        pass

    def area(self) -> int:
        return helper(1)

def unused(a: str, b: str) -> str:
    return a + b
'''

DOC_OTHER = '''from util import helper
import util as uu

def g() -> int:
    return helper(1) + uu.helper(2)
'''

DIAG_DOCS = {
    "clean": "x: int = 1\nprint(x)\n",
    "lex_char": "x: int = 1\ny = $\n",
    "lex_str": "s: str = \"abc\nprint(s)\n",
    "lex_indent": "def f() -> None:\n    x: int = 1\n  y: int = 2\n",
    "lex_tabs": "def f() -> None:\n\tpass\n",
    "parse_tok": "def f( -> None:\n    pass\n",
    "parse_num": "x: int = 0x\n",
    "parse_deep": "x: int = " + "(" * 400 + "1" + ")" * 400 + "\n",
    "parse_note": "nonlocal x\n",
    "type_one": "x: int = \"s\"\n",
    "type_many": "x: int = \"a\"\ny: str = 5\ndef f() -> int:\n    return \"q\"\nz: bool = 3\n",
    "type_fatal": "def f(a: int) -> int:\n    return a\ndef f(a: int) -> int:\n    return a\n",
    "type_undefined": "print(nope)\nq: int = nope2\n",
    "import_missing": "import nox.nosuchmodule\nx: int = 1\n",
    "import_local_missing": "import nosuch.mod\nx: int = 1\n",
    "fmt_ok": "x:int=1\ndef  f(a:int)->int:\n    return a\n",
    "utf8": "s: str = \"ğüş — 漢字 😀\"\nprint(s)\n",
    "infer": "a := 1\nb := 2.5\nc := \"s\"\nd := True\ne := a + 1\n",
    "empty": "",
    "class_err": "class A:\n    def m(self) -> int:\n        return \"x\"\n",
}


def word_positions(text, limit=None):
    """Her tanımlayıcı başlangıcı + bir sonraki karakter + satır sonu (0-tabanlı LSP konumları)."""
    out = []
    for ln, line in enumerate(text.split("\n")):
        prev = False
        for col, ch in enumerate(line):
            w = ch.isalnum() or ch == "_"
            if w and not prev:
                out.append((ln, col))
                if col + 1 < len(line):
                    out.append((ln, col + 1))
            if ch in "(,":
                out.append((ln, col + 1))
            prev = w
        out.append((ln, len(line)))
    if limit:
        out = out[:limit]
    return out


class Sess:
    def __init__(self, name):
        self.name = name
        self.msgs = []
        self.methods = {}
        self.nid = 0

    def req(self, method, params):
        self.nid += 1
        self.methods[self.nid] = method
        self.msgs.append(frame({"jsonrpc": "2.0", "id": self.nid, "method": method, "params": params}))

    def note(self, method, params):
        self.msgs.append(frame({"jsonrpc": "2.0", "method": method, "params": params}))

    def raw(self, b):
        self.msgs.append(b)


def nav_battery(s, uri, text, completion_lines=4):
    td = {"uri": uri}
    s.req("textDocument/documentSymbol", {"textDocument": td})
    s.req("textDocument/semanticTokens/full", {"textDocument": td})
    s.req("textDocument/inlayHint", {"textDocument": td, "range": {"start": {"line": 0, "character": 0}, "end": {"line": 999, "character": 0}}})
    s.req("textDocument/formatting", {"textDocument": td, "options": {"tabSize": 4, "insertSpaces": True}})
    lines = text.split("\n")
    for ln in range(0, len(lines), max(1, len(lines) // completion_lines)):
        s.req("textDocument/completion", {"textDocument": td, "position": {"line": ln, "character": 4}})
    for (ln, col) in word_positions(text):
        pos = {"textDocument": td, "position": {"line": ln, "character": col}}
        s.req("textDocument/hover", pos)
        s.req("textDocument/definition", pos)
        s.req("textDocument/signatureHelp", pos)
        s.req("textDocument/references", dict(pos, context={"includeDeclaration": True}))
        s.req("textDocument/rename", dict(pos, newName="renamed_x"))


def build_sessions(tmp):
    proj = os.path.join(tmp, "proj")
    os.makedirs(os.path.join(proj, "sub"), exist_ok=True)
    os.makedirs(os.path.join(proj, ".hidden"), exist_ok=True)
    with open(os.path.join(proj, "nox.json"), "w") as f:
        f.write('{"name": "proj", "version": "0.1.0"}\n')
    files = {"main.nox": DOC_MAIN, "util.nox": DOC_UTIL, "sub/other.nox": DOC_OTHER, ".hidden/h.nox": DOC_OTHER}
    for rel, txt in files.items():
        with open(os.path.join(proj, rel), "w") as f:
            f.write(txt)
    loose = os.path.join(tmp, "loose")
    os.makedirs(loose, exist_ok=True)

    def uri(p):
        return "file://" + p.replace("%", "%25").replace(" ", "%20")

    init = {"processId": None, "rootUri": uri(proj), "capabilities": {}}
    sessions = []

    # 1) proje: çapraz dosya gezinme, referans, yeniden adlandırma
    s = Sess("project_main")
    s.req("initialize", init)
    s.note("initialized", {})
    s.note("textDocument/didOpen", {"textDocument": {"uri": uri(os.path.join(proj, "main.nox")), "languageId": "nox", "version": 1, "text": DOC_MAIN}})
    nav_battery(s, uri(os.path.join(proj, "main.nox")), DOC_MAIN)
    s.req("shutdown", None)
    s.note("exit", None)
    sessions.append(s)

    s = Sess("project_util_open")
    s.req("initialize", init)
    for rel in ("util.nox", "sub/other.nox"):
        s.note("textDocument/didOpen", {"textDocument": {"uri": uri(os.path.join(proj, rel)), "languageId": "nox", "version": 1, "text": files[rel]}})
    nav_battery(s, uri(os.path.join(proj, "util.nox")), DOC_UTIL)
    nav_battery(s, uri(os.path.join(proj, "sub/other.nox")), DOC_OTHER)
    sessions.append(s)

    # 2) tanılama korpusu (proje içi ve proje dışı; didChange/didClose)
    for name, txt in DIAG_DOCS.items():
        for where in (proj, loose):
            s = Sess("diag_" + name + ("_proj" if where == proj else "_loose"))
            u = uri(os.path.join(where, name + ".nox"))
            s.req("initialize", {"rootUri": None} if where == loose else init)
            s.note("textDocument/didOpen", {"textDocument": {"uri": u, "languageId": "nox", "version": 1, "text": txt}})
            s.note("textDocument/didChange", {"textDocument": {"uri": u, "version": 2}, "contentChanges": [{"text": "x: int = 1\n"}, {"text": txt}]})
            s.req("textDocument/codeAction", {"textDocument": {"uri": u}, "range": {"start": {"line": 0, "character": 0}, "end": {"line": 0, "character": 0}},
                                              "context": {"diagnostics": [{"message": "syntax error: TAB indentation is not supported (use spaces only)"}]}})
            s.req("textDocument/codeAction", {"textDocument": {"uri": u}, "context": {"diagnostics": [{"code": "tabs", "message": "x"}]}})
            s.req("textDocument/codeAction", {"textDocument": {"uri": u}, "context": {"diagnostics": [{"code": "other", "message": "x"}]}})
            nav_battery(s, u, txt, completion_lines=2)
            s.note("textDocument/didClose", {"textDocument": {"uri": u}})
            s.req("textDocument/hover", {"textDocument": {"uri": u}, "position": {"line": 0, "character": 0}})
            sessions.append(s)

    # 3) protokol kenarları
    s = Sess("protocol_edges")
    u = uri(os.path.join(loose, "e.nox"))
    s.req("initialize", {})
    s.raw(frame({"jsonrpc": "2.0", "id": "str-id", "method": "shutdown"}))
    s.raw(frame({"jsonrpc": "2.0", "id": None, "method": "shutdown"}))
    s.raw(frame({"jsonrpc": "2.0", "id": 123456789012, "method": "textDocument/unknown"}))
    s.raw(frame({"jsonrpc": "2.0", "id": 7, "method": "textDocument/hover"}))
    s.raw(frame({"jsonrpc": "2.0", "method": "textDocument/hover", "params": {}}))
    s.raw(frame({"jsonrpc": "2.0", "method": "$/cancelRequest", "params": {"id": 1}}))
    s.raw(frame({"jsonrpc": "2.0", "id": 8, "method": 5}))
    s.raw(frame([1, 2, 3]))
    s.raw(frame(b'{"jsonrpc": "2.0", "id": 9, "method": "shutdown"'))
    s.raw(frame(b'{"jsonrpc": "2.0", "id": 10, "method": "shutdown", "id": 11}'))
    s.raw(frame(b'{"jsonrpc": "2.0", "id": 12, "method": shutdown}'))
    s.raw(frame(b'{"a":"\\u00zz"}'))
    s.raw(frame(b'{"a":"\\q"}'))
    s.raw(frame(b'  '))
    s.raw(b"Content-Type: application/vscode-jsonrpc; charset=utf-8\r\n" + frame({"jsonrpc": "2.0", "id": 13, "method": "shutdown"}))
    s.raw(b"Content-Length:   " + frame({"jsonrpc": "2.0", "id": 14, "method": "shutdown"})[len(b"Content-Length: "):])
    s.note("textDocument/didOpen", {"textDocument": {"uri": u, "text": "def f(a: int, b: str) -> int:\n    return a\nf(1, \"x\")\n"}})
    s.req("textDocument/hover", {"textDocument": {"uri": u}, "position": {"line": -1, "character": 0}})
    s.req("textDocument/hover", {"textDocument": {"uri": u}, "position": {"line": 0, "character": 1.5}})
    s.req("textDocument/hover", {"textDocument": {"uri": u}, "position": {"line": "0", "character": 4}})
    s.req("textDocument/hover", {"textDocument": {"uri": u}, "position": {"line": 99, "character": 99}})
    s.req("textDocument/rename", {"textDocument": {"uri": u}, "position": {"line": 0, "character": 4}, "newName": "9bad"})
    s.req("textDocument/rename", {"textDocument": {"uri": u}, "position": {"line": 0, "character": 4}, "newName": "ok_name"})
    s.req("textDocument/rename", {"textDocument": {"uri": u}, "position": {"line": 2, "character": 0}})
    s.req("textDocument/rename", {"textDocument": {"uri": u}, "position": {"line": 1, "character": 5}, "newName": "nn"})
    s.req("textDocument/signatureHelp", {"textDocument": {"uri": u}, "position": {"line": 2, "character": 5}})
    s.req("textDocument/completion", {"textDocument": {"uri": "file:///nope.nox"}, "position": {"line": 0, "character": 0}})
    s.req("textDocument/formatting", {"textDocument": {"uri": "untitled:1"}})
    s.note("textDocument/didOpen", {"textDocument": {"uri": "untitled:Untitled-1", "text": "x: int = \"q\"\n"}})
    s.note("textDocument/didOpen", {"textDocument": {"uri": u}})
    s.note("textDocument/didChange", {"textDocument": {"uri": u}, "contentChanges": []})
    s.req("shutdown", None)
    s.note("exit", None)
    s.req("shutdown", None)
    sessions.append(s)

    for nm, tail in (("frame_missing_len", b"Content-Type: x\r\n\r\n{}"), ("frame_bad_len", b"Content-Length: 1x\r\n\r\n{}"),
                     ("frame_eof_body", b"Content-Length: 100\r\n\r\n{}"), ("frame_eof_header", b"Content-Length: 2"),
                     ("frame_underscore", b"Content-Length: 1_0\r\n\r\n{\"a\":    1}"), ("frame_plus", b"Content-Length: +2\r\n\r\n{}"),
                     ("frame_neg", b"Content-Length: -2\r\n\r\n{}"), ("frame_lf_only", b"Content-Length: 2\n\n{}")):
        s = Sess(nm)
        s.req("initialize", {})
        s.raw(tail)
        sessions.append(s)
    return sessions


def main(argv):
    ref = os.path.join(ROOT, "zig-out/bin/noxlsp")
    new = os.path.join(ROOT, "zig-out/bin/noxlsp-nox")
    only = None
    verbose = False
    i = 0
    while i < len(argv):
        a = argv[i]
        if a == "--ref":
            ref = argv[i + 1]
            i += 1
        elif a == "--new":
            new = argv[i + 1]
            i += 1
        elif a == "--only":
            only = argv[i + 1]
            i += 1
        elif a == "-v":
            verbose = True
        else:
            print("bilinmeyen argüman: " + a)
            return 2
        i += 1
    tmp = tempfile.mkdtemp(prefix="lspdiff")
    env = dict(os.environ)
    env["NOX_HOME"] = os.path.join(tmp, "nox_home")
    diffs = 0
    nmsg = 0
    nsess = 0
    tref = tnew = 0.0
    try:
        for s in build_sessions(tmp):
            if only and only not in s.name:
                continue
            nsess += 1
            payload = b"".join(s.msgs)
            ro, re_, rc, dt1 = run(ref, payload, env)
            no, ne, nc, dt2 = run(new, payload, env)
            tref += dt1
            tnew += dt2
            rf = split_frames(ro)
            nf = split_frames(no)
            nmsg += len(rf)
            bad = []
            if rc != nc:
                bad.append("rc: ref=%d new=%d" % (rc, nc))
            if re_ != ne:
                bad.append("stderr:\n  ref=%r\n  new=%r" % (re_[:600], ne[:600]))
            if len(rf) != len(nf):
                bad.append("ileti sayısı: ref=%d new=%d" % (len(rf), len(nf)))
            for k in range(min(len(rf), len(nf))):
                (rk, rb), (nk, nb) = rf[k], nf[k]
                method = ""
                try:
                    mid = json.loads(rb).get("id")
                    method = s.methods.get(mid, "")
                except (ValueError, AttributeError):
                    pass
                if rk != nk or normalize(rb, method) != normalize(nb, method):
                    bad.append("ileti %d (%s):\n  ref=%s\n  new=%s" % (k, method, rb[:700], nb[:700]))
                    if not verbose and len(bad) > 4:
                        break
            if bad:
                diffs += 1
                print("DIFF " + s.name)
                for b in bad[: (len(bad) if verbose else 5)]:
                    print("  " + b)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    print("süre: ref %.2fs, new %.2fs" % (tref, tnew))
    print("VERDICT: %s (%d oturum, %d ileti, %d fark)" % ("PASS" if diffs == 0 else "FAIL", nsess, nmsg, diffs))
    return 0 if diffs == 0 else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
