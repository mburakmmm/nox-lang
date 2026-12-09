#!/usr/bin/env python3
"""WASM hedef testleri (Aşama 7.4d): `tests/golden/wasm_target_test.zig` (+ `wasm_helpers.zig`) yerine (tüm korpus: `scripts/wasm_corpus.py`, paralel, Node/wasmtime).
`noxc build --target wasm32-*` → `.wasm`, Node ile `compiler/wasm_host.mjs` (ya da bir sürücü `.mjs`) altında çalıştırılır; beklenen çıktı native
`.expected` ile aynıdır. `node`, çapraz derleme aracı ya da `wasm-opt` yoksa test atlanır (çıkış 77). Sürücüler (`tests/golden/wasm_*_driver.mjs`)
gerçek sunucu gerektirenlerde (PostgreSQL/MySQL/redis/openssl) araç yoksa kendileri "SKIP" ya da 77 bildirir."""
import os
import shutil
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import *  # noqa: E402,F401,F403

os.chdir(ROOT)  # sürücüler, codegen_cases ve wasm çalışma zamanı kökü depo köküne göreli

WASI, FS, WASI_ASY, FS_ASY, WASI_THR, FS_THR = ("wasm32-wasi", "wasm32-freestanding", "wasm32-wasi-asyncify",
                                                "wasm32-freestanding-asyncify", "wasm32-wasi-threads", "wasm32-freestanding-threads")
ALL6 = (WASI, FS, WASI_ASY, FS_ASY, WASI_THR, FS_THR)
HOST = "compiler/wasm_host.mjs"
CASES = "tests/golden/codegen_cases/"
_N = [0]


class Rejected(Exception):
    pass


def node():
    if not shutil.which("node"):
        raise Skip("node yok")
    return "node"


def tool_missing(err):
    return "not found: cross-compiling" in err or "needs 'wasm-opt'" in err


def build(target, source, d):
    """Derler; `.wasm` yolunu döndürür. Hedefte olmayan modül reddi `Rejected`, araç eksikliği `Skip`."""
    src = os.path.join(d, "prog.nox")
    with open(src, "w") as f:
        f.write(source)
    out = os.path.join(d, "prog.wasm")
    r = subprocess.run([CTX["noxc"], "build", "--target", target, src, "-o", out], capture_output=True, text=True)
    if r.returncode != 0:
        if tool_missing(r.stderr):
            raise Skip("wasm araç zinciri eksik")
        if "wasm32-wasi target" in r.stderr or "wasm32-freestanding target" in r.stderr:
            raise Rejected(r.stderr)
        raise AssertionError("[%s] wasm derlemesi başarısız:\n%s" % (target, r.stderr))
    return out


def fresh_dir():
    _N[0] += 1
    d = os.path.join(CTX["tmp"], "w%d" % _N[0])
    os.makedirs(d, exist_ok=True)
    return d


def build_run(target, source, runner=HOST, extra=(), runs=1, timeout=300):
    """Derler ve `runs` kez çalıştırır: (son çıkış kodu, tüm stdout'lar art arda, son stderr)."""
    node()
    wasm = build(target, source, fresh_dir())
    out, rc, err = "", 0, ""
    for _ in range(runs):
        r = subprocess.run([node(), "--no-warnings", runner, wasm, *extra], capture_output=True, text=True, timeout=timeout)
        out += r.stdout
        rc, err = r.returncode, r.stderr
        if rc != 0:
            break
    return rc, out, err


def read(path):
    with open(path) as f:
        return f.read()


def golden_src(name, source, expected, targets=(WASI, FS)):
    for t in targets:
        try:
            rc, out, err = build_run(t, source)
        except Rejected as e:
            raise AssertionError("%s [%s]: wasm hedefinde reddedildi: %s" % (name, t, e))
        assert rc == 0, "%s [%s]: wasm programı başarısız (%d):\n%s" % (name, t, rc, err)
        eq(out, expected, "%s [%s] stdout" % (name, t))


def golden(name, targets=(WASI, FS), case=None):
    base = CASES + (case or name)
    golden_src(name, read(base + ".nox"), read(base + ".expected"), targets)


def rejected(source, needle, targets=(WASI, FS)):
    for t in targets:
        try:
            build_run(t, source)
        except Rejected as e:
            has(str(e), needle, "ret iletisi")
            continue
        raise AssertionError("[%s] reddedilmesi beklenirken derlendi" % t)


@test("basics")
def _():
    golden("fibonacci")
    golden("float_repr_python")
    for n in ("comprehensions", "exception_str_message", "dunder_protocol"):
        golden(n)


@test("multiple_inheritance")
def _():
    golden("multiple_inheritance_mixins")
    golden("multiple_inheritance_subtyping")


@test("cycle_collector")
def _():
    golden("class_reference_cycle_collected")
    golden("cycle_nested_list_class_fields")


@test("generators")
def _():
    golden("generators_auto_close")
    golden("async_generators")


@test("stdlib_shims")
def _():
    golden("json_encode_roundtrip")
    golden("regex_engine")
    golden("gzip_roundtrip", case="gzip_compress_decompress_str_roundtrip")
    golden("crypto_sha256", case="crypto_sha256_known_vectors")
    golden("fs_read_write_roundtrip", (WASI,))


@test("unsupported_modules_rejected")
def _():
    rejected("import nox.sharedmem\nprint(1)\n", "cannot be used on the wasm32-wasi target")
    rejected("import nox.native\nprint(1)\n", "cannot be used on the wasm32-wasi target")
    rejected('print(wasm_call("a.wasm", "f", 1))\n', "cannot be used on the wasm32-wasi target")


@test("sqlite_memory")
def _():
    golden("sqlite_memory_roundtrip")


HTTP_CAPABILITY = '''import nox.http
import nox.router
from nox.http import HttpRequest, HttpResponse, HttpError, HttpCapabilityError
from nox.router import Router, Context

def hello(ctx: Context) -> HttpResponse:
    return HttpResponse(200, "hello " + ctx.param("name"), {"Content-Type": "text/plain"})

r: Router = Router()
r.get("/hi/:name", hello)
resp: HttpResponse = r.dispatch(HttpRequest("GET", "/hi/nox", "", {}))
print(resp.status, resp.body)

try:
    nox.http.get("http://example.com/", {})
    print("unexpected")
except HttpCapabilityError as e:
    print("capability:", e.message)

try:
    nox.http.post("http://example.com/", "x", {})
except HttpError:
    print("generic HttpError catch ok")

try:
    nox.http.request("DELETE", "http://example.com/x", "", {}, 1000)
except HttpCapabilityError as e:
    print("request:", e.message)
'''


@test("http_capability_6_targets")
def _():
    golden_src("http_capability", HTTP_CAPABILITY,
               "200 hello nox\ncapability: the 'network' capability is not available on this host: GET http://example.com/\n"
               "generic HttpError catch ok\nrequest: the 'network' capability is not available on this host: DELETE http://example.com/x\n", ALL6)


@test("serve_unavailable")
def _():
    golden_src("serve_unavailable", 'import nox.http\nfrom nox.http import HttpRequest, HttpResponse\n\ndef handle(req: HttpRequest) -> HttpResponse:\n'
               '    return HttpResponse(200, "x", {})\n\nnox.http.serve(8080, handle)\nprint("after serve")\n', "after serve\n")


@test("web_fixtures")
def _():
    golden("web_building_blocks")
    golden("router_basic", case="router_basic_routing_and_middleware")
    golden("router_query", case="router_query_string")
    golden("reflect_signature", case="reflect_signature_metadata")
    golden("response_stream_detached")
    golden("http_request_methods_errors")


@test("freestanding_host")
def _():
    for n in ("os_new_operations", "os_args_basic", "mathx_basic"):
        golden(n, (FS,))


@test("fs_vfs_and_sqlite_file")
def _():
    for t in ALL6:
        # Node'un WASI'si Windows'ta `fd_readdir` uygulamaz; WASI kiplerinde `read_dir` kullanan fikstürler orada çalışamaz.
        no_readdir = os.name == "nt" and t in (WASI, WASI_ASY, WASI_THR)
        for n in ("fs_tree_semantics", "fs_new_operations", "path_new_operations", "fs_dir_removal", "fs_streaming", "sqlite_file_roundtrip"):
            if no_readdir and n in ("fs_tree_semantics", "fs_new_operations", "fs_dir_removal"):
                continue
            golden(n, (t,))


@test("asyncify_fibers")
def _():
    for n in ("async_channel", "async_generators", "async_spawn_await", "task_local_basic", "thread_spawn_ordering",
              "closure_captures_channel_retained", "async_task_churn_long"):
        golden(n, (WASI_ASY, FS_ASY))


def flag_only_wasm(flag, needle):
    r = subprocess.run([CTX["noxc"], "build", flag, "--target", "linux-x64", "x.nox"], capture_output=True, text=True)
    assert r.returncode != 0, flag + " yerel hedefte reddedilmeliydi"
    has(r.stderr, needle, "stderr")


@test("asyncify_only_wasm")
def _():
    flag_only_wasm("--asyncify", "--asyncify only applies")


@test("threads")
def _():
    for n in ("async_channel", "async_generators", "atomic_shared_counter_across_threads", "thread_spawn_join_int", "thread_spawn_stress",
              "async_task_churn_long", "thread_channel_backpressure", "class_reference_cycle_collected", "fs_written_by_threads"):
        golden(n, (WASI_THR, FS_THR))


@test("threads_only_wasm")
def _():
    flag_only_wasm("--threads", "--threads only applies")


PERSIST = '''import nox.fs
import nox.sqlite
from nox.sqlite import Connection
from nox.db import Row

n: int = 0
if nox.fs.exists("/data/counter.txt"):
    n = int(nox.fs.read_to_string("/data/counter.txt"))
else:
    nox.fs.create_dir("/data")
n = n + 1
nox.fs.write_string("/data/counter.txt", str(n))
nox.fs.write_string("/tmp/scratch.txt", "gecici")
conn: Connection = nox.sqlite.open("/data/app.db")
conn.execute("CREATE TABLE IF NOT EXISTS runs (n INTEGER)")
conn.execute("INSERT INTO runs VALUES (" + str(n) + ")")
rows: list[Row] = conn.query("SELECT n FROM runs")
print("run", n, "rows", len(rows))
conn.close()
'''


@test("vfs_dir_persists")
def _():
    for t in (FS, FS_ASY, FS_THR):
        state = os.path.join(fresh_dir(), "state")
        rc, out, err = build_run(t, PERSIST, extra=("--vfs-dir=" + state,), runs=3)
        assert rc == 0, "persist [%s]: program başarısız:\n%s" % (t, err)
        eq(out, "run 1 rows 1\nrun 2 rows 2\nrun 3 rows 3\n", "persist [%s]" % t)
        eq(read(os.path.join(state, "data/counter.txt")), "3", "sayaç")
        assert os.path.getsize(os.path.join(state, "data/app.db")) > 0, "boş veritabanı"
        assert not os.path.exists(os.path.join(state, "tmp/scratch.txt")), "/tmp kaydedilmemeliydi"


@test("vfs_dir_symlink_escape")
def _():
    if os.name == "nt":
        raise Skip("Windows")
    d = fresh_dir()
    state, outside = os.path.join(d, "state"), os.path.join(d, "outside")
    os.makedirs(state)
    os.makedirs(outside)
    os.symlink(outside, os.path.join(state, "data"), target_is_directory=True)
    rc, _out, err = build_run(FS, PERSIST, extra=("--vfs-dir=" + state,))
    eq(rc, 0, "çıkış kodu (stderr: %s)" % err)
    eq(os.listdir(outside), [], "kök dışı dizin")


@test("vfs_dir_untouched")
def _():
    state = os.path.join(fresh_dir(), "state")
    os.makedirs(state)
    with open(os.path.join(state, "keep.txt"), "w") as f:
        f.write("korunmali")
    _rc, out, _err = build_run(FS, "print(1)\n", extra=("--vfs-dir=" + state,))
    eq(out, "1\n", "stdout")
    eq(read(os.path.join(state, "keep.txt")), "korunmali", "keep.txt")


def fetch_driver(source, mode, driver="tests/golden/wasm_fetch_driver.mjs", extra=None):
    rc, out, err = build_run(FS_ASY, source, runner=driver, extra=(mode,) if extra is None else extra)
    assert rc == 0, "sürücü başarısız (%d):\n%s\n%s" % (rc, err, out)
    return out


FETCH = '''import nox.http
from nox.http import HttpResponse, HttpError, HttpTimeoutError

def hdrs() -> dict[str, str]:
    h: dict[str, str] = {}
    h["X-Test"] = "nox"
    return h

async def slow_len(path: str) -> int:
    r: HttpResponse = nox.http.get("http://t.invalid" + path, hdrs())
    return len(r.body)

r: HttpResponse = nox.http.get("http://t.invalid/hello", hdrs())
print(r.status, r.body, r.headers["x-reply"])
p: HttpResponse = nox.http.post("http://t.invalid/echo", "payload", hdrs())
print(p.status, p.body)
m: HttpResponse = nox.http.get("http://t.invalid/missing", hdrs())
print(m.status)
try:
    c: HttpResponse = nox.http.get("http://t.invalid/refuse", hdrs())
    print("unreachable")
except HttpError:
    print("connect error")
try:
    t: HttpResponse = nox.http.request("GET", "http://t.invalid/timeout", "", hdrs(), 30)
    print("unreachable")
except HttpTimeoutError:
    print("timeout")
t1: Task[int] = spawn slow_len("/slow")
t2: Task[int] = spawn slow_len("/slow")
a: int = await t1
b: int = await t2
print("parallel", a, b)
'''


@test("fetch_client")
def _():
    eq(fetch_driver(FETCH, "allow"),
       "200 GET:/hello:- yes\n200 POST:/echo:payload\n404\nconnect error\ntimeout\nparallel 11 11\nexit 0\nmax concurrent 2\n"
       "fetch GET /hello x-test=nox body=-\nfetch GET /missing x-test=nox body=-\nfetch GET /refuse x-test=nox body=-\n"
       "fetch GET /slow x-test=nox body=-\nfetch GET /slow x-test=nox body=-\nfetch GET /timeout x-test=nox body=-\n"
       "fetch POST /echo x-test=nox body=payload\n", "fetch")


DNS = '''import nox.dns
from nox.dns import DnsError, DnsTimeoutError

doh: str = "https://doh.example/dns-query"
print(nox.dns.resolve("a.example", 0, doh))
print(nox.dns.resolve("v6.example", 0, doh))
print(nox.dns.resolve("both.example", 0, doh))
print(nox.dns.resolve("203.0.113.7", 0, doh))
print(nox.dns.resolve("localhost", 0, doh))
try:
    nox.dns.resolve("missing.example", 0, doh)
except DnsError as e:
    print("missing:", e.message)
try:
    nox.dns.resolve("bozuk.example", 0, doh)
except DnsError as e:
    print("garbled:", e.message)
try:
    nox.dns.resolve("a&type=TXT", 0, doh)
except DnsError as e:
    print("bad name:", e.message)
try:
    nox.dns.resolve("slow.example", 30, doh)
except DnsTimeoutError as e:
    print("timeout:", e.message)
try:
    nox.dns.resolve("a.example")
except DnsError as e:
    print("no doh:", e.message)
'''


@test("dns_doh")
def _():
    eq(fetch_driver(DNS, "allow"),
       "['192.0.2.7']\n['2001:db8::7']\n['192.0.2.9', '2001:db8::9']\n['203.0.113.7']\n['127.0.0.1', '::1']\n"
       "missing: could not resolve host: missing.example\ngarbled: could not resolve host: bozuk.example\n"
       "bad name: could not resolve host: a&type=TXT\ntimeout: dns lookup timed out: slow.example\n"
       "no doh: dns resolution is not supported on this target: a.example\nexit 0\nmax concurrent 1\n"
       + "fetch GET /dns-query x-test=- body=-\n" * 12, "dns")


SIGNAL = '''import nox.signal

term: int = nox.signal.sigterm()
print(nox.signal.install(term), nox.signal.install(nox.signal.sigusr1()))
print(nox.signal.pending(term), nox.signal.wait(term, 30))
print(nox.signal.send_self(term), nox.signal.wait(term, 1000))
print("waiting for the host")
print(nox.signal.wait(term, 5000), nox.signal.pending(term))
'''


@test("signal_host")
def _():
    eq(fetch_driver(SIGNAL, None, "tests/golden/wasm_signal_driver.mjs", ()),
       "True False\nFalse False\nTrue True\nwaiting for the host\nTrue False\nexit 0\ndeliver SIGINT -> 0\ndeliver SIGTERM -> 1\n", "signal")


@test("c_pthreads_wasi_sdk")
def _():
    sdk = os.environ.get("WASI_SDK_PATH")
    if not sdk:
        raise Skip("WASI_SDK_PATH yok")
    node()
    d = fresh_dir()
    out = os.path.join(d, "t.wasm")
    r = subprocess.run([os.path.join(sdk, "bin", "clang"), "--target=wasm32-wasip1-threads", "-pthread", "-O2", "tests/golden/wasm_c_pthreads.c",
                        "-o", out, "-Wl,--import-memory,--max-memory=268435456"], capture_output=True, text=True)
    assert r.returncode == 0, "wasi-sdk clang başarısız:\n" + r.stderr
    for _ in range(5):  # yarış yakalamak için birkaç tekrar
        r = subprocess.run([node(), "--no-warnings", HOST, out], capture_output=True, text=True, timeout=120)
        assert r.returncode == 0, "c pthread sürücüsü başarısız:\n%s\n%s" % (r.stderr, r.stdout)
        eq(r.stdout, "atomic=4000 locked=4000 joined=60\n", "stdout")


@test("fetch_denied")
def _():
    src = ('import nox.http\nfrom nox.http import HttpResponse, HttpCapabilityError\n\nh: dict[str, str] = {}\ntry:\n'
           '    r: HttpResponse = nox.http.get("http://t.invalid/hello", h)\n    print("unreachable")\nexcept HttpCapabilityError:\n    print("capability")\n')
    eq(fetch_driver(src, "deny"), "capability\nexit 0\nmax concurrent 0\n", "deny")


STREAM = '''import nox.http
from nox.http import HttpStream, HttpError, HttpTimeoutError

def hdrs() -> dict[str, str]:
    h: dict[str, str] = {}
    h["X-Test"] = "nox"
    return h

with nox.http.stream("GET", "http://t.invalid/chunks", hdrs()) as s:
    print(s.status, s.headers["x-reply"])
    total: int = 0
    while True:
        chunk: str = s.read_chunk(3)
        if len(chunk) == 0:
            break
        total = total + len(chunk)
        print(chunk)
    print("total", total)

up: HttpStream = nox.http.stream_upload("POST", "http://t.invalid/echo", hdrs(), 9)
up.write("abc")
up.write("defghi")
up.finish()
print(up.status, up.read_chunk(100))
up.close()

try:
    with nox.http.stream("GET", "http://t.invalid/stall", hdrs(), "", 40) as st:
        print(st.read_chunk(100))
        print(st.read_chunk(100))
        print("unreachable")
except HttpTimeoutError:
    print("idle timeout")

try:
    with nox.http.stream("GET", "http://t.invalid/refuse", hdrs()) as bad:
        print("unreachable")
except HttpError:
    print("stream connect error")
'''


@test("stream_client")
def _():
    eq(fetch_driver(STREAM, "allow"),
       "200 streamed\naaa\na\nbbb\nbbb\ncc\ntotal 12\n200 POST:/echo:abcdefghi\nfirst\nidle timeout\nstream connect error\nexit 0\n"
       "max concurrent 1\nfetch GET /chunks x-test=nox body=-\nfetch GET /refuse x-test=nox body=-\nfetch GET /stall x-test=nox body=-\n"
       "fetch POST /echo x-test=nox body=abcdefghi\n", "stream")


@test("transfer_vfs")
def _():
    src = ('import nox.http\nimport nox.transfer\nimport nox.fs\nfrom nox.http import HttpResponse\n\nh: dict[str, str] = {}\n'
           'n: int = nox.transfer.download_to_file("http://t.invalid/chunks", "/tmp/dl.bin", h)\nprint(n, nox.fs.read_to_string("/tmp/dl.bin"))\n'
           'nox.fs.write_string("/tmp/up.bin", "payload-xyz")\nr: HttpResponse = nox.transfer.upload_file("POST", "http://t.invalid/echo", "/tmp/up.bin", h)\n'
           'print(r.status, r.body)\n')
    eq(fetch_driver(src, "allow"), "200 aaaabbbbbbcc\n200 POST:/echo:payload-xyz\nexit 0\nmax concurrent 1\nfetch GET /chunks x-test=- body=-\n"
       "fetch POST /echo x-test=- body=payload-xyz\n", "transfer")


def driver(script, *args, missing=("not found: cross-compiling", "wasm-opt"), timeout=600):
    """Kendi derleyip çalıştıran sürücü: (stdout). "SKIP" çıktısı, 77 ya da eksik araç iletisi atlamadır."""
    node()
    r = subprocess.run([node(), "--no-warnings", script, *args], capture_output=True, text=True, timeout=timeout)
    if r.stdout.strip() == "SKIP" or r.returncode == 77:
        raise Skip(os.path.basename(script) + ": gereken sunucu/araç yok")
    if r.returncode != 0 and any(m in r.stderr for m in missing):
        raise Skip(os.path.basename(script) + ": araç eksik")
    assert r.returncode == 0, "%s başarısız (%d):\n%s\n%s" % (script, r.returncode, r.stderr, r.stdout)
    return r.stdout


def threads_net(mode):
    return driver("tests/golden/wasm_threads_net_driver.mjs", CTX["noxc"], "tests/golden/wasm_threads_net_program.nox.in", HOST, mode)


@test("threads_net")
def _():
    eq(threads_net("allow"),
       "200 GET:/main: yes\n200 POST:/echo:payload\nthreads 7 8\ntimeout\nconnect error\nexit 0\nserver GET /a x-test=nox body=-\n"
       "server GET /bb x-test=nox body=-\nserver GET /main x-test=nox body=-\nserver GET /slow x-test=nox body=-\n"
       "server POST /echo x-test=nox body=payload\n", "threads net")


@test("threads_net_denied")
def _():
    eq(threads_net("deny"), "capability\nexit 0\n", "threads net deny")


WS = '''import nox.websocket
from nox.websocket import WebSocketClient, WebSocketError

c: WebSocketClient = nox.websocket.connect("ws://t.invalid:9000/echo")
c.send_text("hello")
print(c.recv())
c.send_text("again")
print(c.recv())
print(c.is_open())
c.close()

d: WebSocketClient = nox.websocket.connect("ws://t.invalid/close-after-2")
print(d.recv())
print(d.recv())
print(len(d.recv()))
print(d.is_open())
d.close()

try:
    e: WebSocketClient = nox.websocket.connect("ws://t.invalid/refuse")
    print("unreachable")
except WebSocketError:
    print("ws connect error")
'''


@test("websocket_client")
def _():
    eq(fetch_driver(WS, "allow"),
       "echo:hello\necho:again\nTrue\na\nb\n0\nFalse\nws connect error\nexit 0\nmax concurrent 0\nws open ws://t.invalid:9000/echo\n"
       "ws send hello\nws send again\nws close\nws open ws://t.invalid:80/close-after-2\nws open ws://t.invalid:80/refuse\n", "websocket")


@test("websocket_denied")
def _():
    src = ('import nox.websocket\nfrom nox.websocket import WebSocketClient, WebSocketError\n\ntry:\n'
           '    c: WebSocketClient = nox.websocket.connect("ws://t.invalid/echo")\n    print("unreachable")\nexcept WebSocketError as e:\n'
           '    print("denied" if "network" in e.message else e.message)\n')
    eq(fetch_driver(src, "deny"), "denied\nexit 0\nmax concurrent 0\n", "ws deny")


def tcp(mode):
    return driver("tests/golden/wasm_tcp_driver.mjs", CTX["noxc"], "tests/golden/wasm_tcp_program.nox.in", HOST, mode,
                  missing=("openssl", "not found: cross-compiling", "wasm-opt"))


@test("tls_smtp")
def _():
    eq(tcp("allow"),
       "9\nHELLO TLS\nBYE\n0\nmail sent\nexit 0\nserver tls recv hello tls\nserver tls recv bye\nserver smtp EHLO nox.test\n"
       "server smtp STARTTLS\nserver smtp tls EHLO nox.test\nserver smtp tls MAIL FROM:<me@example.com>\nserver smtp tls RCPT TO:<a@example.com>\n"
       "server smtp tls RCPT TO:<b@example.com>\nserver smtp tls DATA\nserver smtp data From: me@example.com\n"
       "server smtp data To: a@example.com, b@example.com\nserver smtp data Subject: Merhaba\nserver smtp data \nserver smtp data line one\n"
       "server smtp data ..dotted line\nserver smtp data last\nserver smtp tls QUIT\n", "tcp")


@test("tls_denied")
def _():
    eq(tcp("deny"), "tls error: tcp\nexit 0\n", "tcp deny")


def postgres(resource_dir):
    out = driver("tests/golden/wasm_pg_driver.mjs", CTX["noxc"], "tests/golden/wasm_pg_program.nox.in", HOST, resource_dir)
    eq(out, read("tests/golden/wasm_pg_program.expected") + "exit 0\n", "postgres")


@test("postgres")
def _():
    postgres("")


@test("postgres_releasefast_rt")
def _():
    """v2.0.171 regresyonu: ReleaseFast WASM çalışma zamanı (`zig build wasm-rt-fast` → zig-out/wasm-rt-fast) ile aynı oturum."""
    if not os.path.isdir("zig-out/wasm-rt-fast/lib"):
        raise Skip("zig-out/wasm-rt-fast yok (zig build wasm-rt-fast)")
    postgres("zig-out/wasm-rt-fast")


@test("host_policy")
def _():
    eq(driver("tests/golden/wasm_policy_driver.mjs", HOST), "policy ok\n", "policy")


@test("mysql")
def _():
    out = driver("tests/golden/wasm_mysql_driver.mjs", CTX["noxc"], "tests/golden/wasm_mysql_program.nox.in", HOST)
    eq(out, read("tests/golden/wasm_mysql_program.expected") + "exit 0\n", "mysql")


@test("process_provider")
def _():
    src = ('import nox.process\nfrom nox.process import Command, Output, ProcessError\n\na: list[str] = ["one", "two words", "three"]\n'
           'o: Output = Command("echo-tool").arg_list(a).set_cwd("/work").set_timeout(500).run()\nprint(o.status, o.stdout, o.stderr, o.success())\n'
           'f: Output = Command("fails").run()\nprint(f.status, f.stdout, f.stderr, f.success())\ntry:\n    m: Output = Command("missing").run()\n'
           '    print("unreachable")\nexcept ProcessError:\n    print("process error")\ntry:\n    t: Output = Command("slow").set_timeout(10).run()\n'
           '    print("unreachable")\nexcept ProcessError:\n    print("timeout error")\n')
    eq(fetch_driver(src, "allow"),
       "0 one,two words,three warn True\n3 partial boom False\nprocess error\ntimeout error\nexit 0\nmax concurrent 0\n"
       "proc echo-tool [one|two words|three] cwd=/work timeout=500\nproc fails [] cwd=- timeout=0\nproc missing [] cwd=- timeout=0\n"
       "proc slow [] cwd=- timeout=10\n", "process")


@test("process_denied")
def _():
    src = ('import nox.process\nfrom nox.process import Command, Output, ProcessError\n\ntry:\n    o: Output = Command("echo-tool").run()\n'
           '    print("unreachable")\nexcept ProcessError:\n    print("denied")\n')
    eq(fetch_driver(src, "deny"), "denied\nexit 0\nmax concurrent 0\n", "process deny")


@test("process_real_child")
def _():
    src = ('import nox.process\nfrom nox.process import Command, Output\n\n'
           'o: Output = Command("node").arg("-e").arg("console.log(process.argv[1] + \'!\'); console.error(\'err\'); process.exit(7)")'
           '.arg("a b; echo injected").run()\nprint(o.status, o.stdout, o.stderr)\n')
    _rc, out, _err = build_run(FS_ASY, src, extra=("--allow-process",))
    eq(out, "7 a b; echo injected!\n err\n\n", "stdout")


@test("process_env")
def _():
    src = ('import nox.process\nfrom nox.process import Command, Output\n\n'
           'o: Output = Command("node").arg("-e").arg("console.log(process.env.NOX_WASM_ENV + \'/\' + (process.env.PATH ? \'path\' : \'nopath\'))")'
           '.env("NOX_WASM_ENV", "child").run()\nprint(o.status, o.stdout)\n')
    _rc, out, _err = build_run(FS_ASY, src, extra=("--allow-process",))
    eq(out, "0 child/path\n\n", "stdout")


SERVE = '''import nox.http
from nox.http import HttpRequest, HttpResponse

def handle(req: HttpRequest) -> HttpResponse:
    h: dict[str, str] = {}
    h["Content-Type"] = "text/plain"
    h["X-Echo-Method"] = req.method
    h["Set-Cookie"] = "a=1\\nb=2"
    if req.target == "/echo":
        return HttpResponse(200, req.method + " " + req.target + " body=" + req.body + " ua=" + req.headers["user-agent"], h)
    if req.target == "/proxy":
        none: dict[str, str] = {}
        up: HttpResponse = nox.http.get("http://upstream.invalid/data", none)
        return HttpResponse(200, "via proxy: " + up.body, h)
    return HttpResponse(404, "nope", h)

print("starting")
nox.http.serve(0, handle)
print("stopped")
'''


@test("http_serve_host")
def _():
    eq(fetch_driver(SERVE, None, "tests/golden/wasm_serve_driver.mjs", ()),
       'starting\nstopped\necho 200 POST /echo body=hello ua=tester POST ["a=1","b=2"]\nmissing 404 nope\nproxy 200 via proxy: UPSTREAM-DATA\n'
       "parallel POST /echo body=p1 ua=u | POST /echo body=p2 ua=u | POST /echo body=p3 ua=u | POST /echo body=p4 ua=u\nexit 0\n"
       "upstream http://upstream.invalid/data\n", "serve")


@test("grpc_tls")
def _():
    out = driver("tests/golden/wasm_grpc_tls_driver.mjs", CTX["noxc"], "tests/golden/wasm_grpc_tls_program.nox.in", HOST,
                 missing=("openssl", "wasm-opt"))
    eq(out, "connected\nclosed\nexit 0\nserver alpn=h2 client=nox-client\n", "grpc tls")


def redis_expected():
    return "".join(read("tests/golden/%s.expected" % n) + "exit 0\n" for n in ("redis_program", "redis_timeout_program", "redis_tls_program"))


def redis(*extra):
    return driver("tests/golden/wasm_redis_driver.mjs", CTX["noxc"], "tests/golden/redis_program.nox.in", "tests/golden/redis_tls_program.nox.in",
                  HOST, *extra, missing=("openssl", "wasm-opt"))


@test("redis")
def _():
    eq(redis(), redis_expected(), "redis")


@test("redis_bridge")
def _():
    eq(redis("bridge"), redis_expected() + "bridge disallowed host: 403\nbridge wrong token: 403\nbridge missing port: 400\nbridge allowed: 101\n",
       "redis bridge")


# ---- tarayıcı derleyici ön yüzü (`noxc-frontend.wasm`, eski wasm_frontend_test.zig): yerel `noxc build` ile bayt-birebir aynı LLVM IR ----
FE_WASM = "zig-out/lib/noxc-frontend.wasm"
FE_DRIVER = "tests/golden/wasm_frontend_driver.mjs"
FE_FIXTURES = ("async_spawn_await", "sqlite_memory_roundtrip", "fs_tree_semantics", "json_encode_roundtrip", "regex_engine", "async_channel")


def fe(*args):
    node()
    if not os.path.exists(FE_WASM):
        raise Skip(FE_WASM + " yok")
    return subprocess.run([node(), "--no-warnings", FE_DRIVER, FE_WASM, *args], capture_output=True, text=True, timeout=300)


def parity_env():
    # Nox ile derlenmiş `noxc` IR'ı Zig ön yüzüyle yalnız parite kipinde bayt-birebir (cli_diff ile aynı sözleşme); Zig `noxc` bunu yok sayar.
    e = dict(os.environ)
    e["NOX_CG_PARITY"] = "1"
    return e


@test("frontend_ir_parity")
def _():
    d = fresh_dir()
    srcs = [("hello", "print(\"hi\")\n")] + [(n, read(CASES + n + ".nox")) for n in FE_FIXTURES]
    for t in ALL6:
        for name, source in srcs:
            src = os.path.join(d, name + ".nox")
            with open(src, "w") as f:
                f.write(source)
            wasm = os.path.join(d, name + ".out.wasm")
            r = subprocess.run([CTX["noxc"], "build", "--target", t, src, "-o", wasm], capture_output=True, text=True, env=parity_env())
            # LLVM araçları/wasm-opt yoksa bağlama başarısız olur ama .ll yazılmıştır; başka hata gerçek hatadır.
            if r.returncode != 0 and not any(m in r.stderr for m in ("wasm-ld failed", "not found: cross-compiling", "wasm-opt")):
                raise AssertionError("%s [%s]: yerel derleme başarısız:\n%s" % (name, t, r.stderr))
            native_ir = read(os.path.join(d, name + ".out.ll"))
            f = fe(src, t)
            assert f.returncode == 0, "%s [%s]: ön yüz başarısız:\n%s" % (name, t, f.stderr)
            assert f.stdout == native_ir, "%s [%s]: IR farklı (yerel %d bayt, ön yüz %d bayt)" % (name, t, len(native_ir), len(f.stdout))


@test("frontend_diagnostics")
def _():
    d = fresh_dir()
    cases = [("print(1 2)\n", "", "syntax error: unexpected '2' (expected ')')"),
             ('x: int = "a"\n', "", "type error (TypeMismatch)"),
             ('import nox.fs\nnox.fs.write_string("/tmp/a", "x")\n', "fs", "the capability 'filesystem' is denied"),
             ("import nox.sharedmem\nprint(1)\n", "", "cannot be used on the wasm32"),
             ("import nox.nonexistent\nprint(1)\n", "", "import error")]
    for i, (source, deny, needle) in enumerate(cases):
        src = os.path.join(d, "err%d.nox" % i)
        with open(src, "w") as f:
            f.write(source)
        r = fe(src, "wasm32-freestanding", deny)
        eq(r.returncode, 1, "ön yüz çıkış kodu (%s)" % needle)
        has(r.stderr, needle, "tanı")


@test("frontend_option_injection")
def _():
    eq(fe("unused.nox", "wasm32-freestanding", "fs", "--bad-label").stdout, "rejected\n", "stdout")


@test("frontend_link_plan")
def _():
    src = os.path.join(fresh_dir(), "plan.nox")
    with open(src, "w") as f:
        f.write(read(CASES + "sqlite_memory_roundtrip.nox"))
    r = fe(src, "wasm32-freestanding-threads", "", "--plan")
    eq(r.returncode, 0, "ön yüz çıkış kodu (%s)" % r.stderr)
    for needle in ('"runtime":"noxrt-wasm32-freestanding-threads"', '"compilerRt":"compiler-rt-wasm32-threads.a"', '"sqlite":true',
                   '"threadsFeatures":true', "-Wl,--shared-memory", "-Wl,--export=nox_vfs_host_snapshot", "-Wl,--export=nox_host_thread_start"):
        has(r.stdout, needle, "bağlama planı")


if __name__ == "__main__":
    main()
