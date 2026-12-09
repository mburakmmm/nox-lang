"""Test istemcisi için asgari HTTP/2 (h2c) + HPACK (Aşama 7.4c; Zig `http2` modülünün test-tarafı karşılığı).

Kodlayıcı dizinsiz değişmez alanlar üretir (Huffman yok). Çözücü statik tablo + dinamik tablo ekleme
biçimlerini ve tamsayı/dize kodlamasını işler; Huffman kodlu dizeler sunucu tarafından üretilmediği için desteklenmez.
"""
import select
import struct
import time

from common import connect

PREFACE = b"PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n"
DATA, HEADERS, PRIORITY, RST_STREAM, SETTINGS, PUSH_PROMISE, PING, GOAWAY, WINDOW_UPDATE, CONTINUATION = range(10)
END_STREAM = ACK = 0x1
END_HEADERS = 0x4
S_MAX_CONCURRENT_STREAMS = 3
S_ENABLE_CONNECT_PROTOCOL = 8
CANCEL = 8

STATIC = [
    (":authority", ""), (":method", "GET"), (":method", "POST"), (":path", "/"), (":path", "/index.html"),
    (":scheme", "http"), (":scheme", "https"), (":status", "200"), (":status", "204"), (":status", "206"),
    (":status", "304"), (":status", "400"), (":status", "404"), (":status", "500"), ("accept-charset", ""),
    ("accept-encoding", "gzip, deflate"), ("accept-language", ""), ("accept-ranges", ""), ("accept", ""),
    ("access-control-allow-origin", ""), ("age", ""), ("allow", ""), ("authorization", ""), ("cache-control", ""),
    ("content-disposition", ""), ("content-encoding", ""), ("content-language", ""), ("content-length", ""),
    ("content-location", ""), ("content-range", ""), ("content-type", ""), ("cookie", ""), ("date", ""),
    ("etag", ""), ("expect", ""), ("expires", ""), ("from", ""), ("host", ""), ("if-match", ""),
    ("if-modified-since", ""), ("if-none-match", ""), ("if-range", ""), ("if-unmodified-since", ""),
    ("last-modified", ""), ("link", ""), ("location", ""), ("max-forwards", ""), ("proxy-authenticate", ""),
    ("proxy-authorization", ""), ("range", ""), ("referer", ""), ("refresh", ""), ("retry-after", ""),
    ("server", ""), ("set-cookie", ""), ("strict-transport-security", ""), ("transfer-encoding", ""),
    ("user-agent", ""), ("vary", ""), ("via", ""), ("www-authenticate", ""),
]


def enc_int(first, prefix, v):
    mask = (1 << prefix) - 1
    if v < mask:
        return bytes([first | v])
    out = [first | mask]
    v -= mask
    while v >= 128:
        out.append((v & 0x7F) | 0x80)
        v >>= 7
    out.append(v)
    return bytes(out)


def enc_str(s):
    b = s.encode() if isinstance(s, str) else s
    return enc_int(0, 7, len(b)) + b


def encode_field(name, value):
    """Değişmez ad + değer, dizinsiz (RFC 7541 §6.2.2)."""
    return b"\x00" + enc_str(name) + enc_str(value)


def encode_block(fields):
    return b"".join(encode_field(n, v) for n, v in fields)


class Decoder:
    def __init__(self):
        self.dyn = []

    def _entry(self, i):
        if i <= len(STATIC):
            return STATIC[i - 1]
        return self.dyn[i - len(STATIC) - 1]

    @staticmethod
    def _int(b, i, prefix):
        mask = (1 << prefix) - 1
        v = b[i] & mask
        i += 1
        if v < mask:
            return v, i
        m = 0
        while True:
            c = b[i]
            i += 1
            v += (c & 0x7F) << m
            m += 7
            if not c & 0x80:
                return v, i

    def _str(self, b, i):
        huff = b[i] & 0x80
        n, i = self._int(b, i, 7)
        assert not huff, "Huffman kodlu dize beklenmiyordu"
        return b[i:i + n].decode(errors="replace"), i + n

    def decode(self, b):
        out, i = [], 0
        while i < len(b):
            c = b[i]
            if c & 0x80:
                idx, i = self._int(b, i, 7)
                out.append(self._entry(idx))
            elif c & 0x40 or (c & 0xF0) in (0x00, 0x10):
                prefix = 6 if c & 0x40 else 4
                idx, i = self._int(b, i, prefix)
                name = self._entry(idx)[0] if idx else None
                if name is None:
                    name, i = self._str(b, i)
                value, i = self._str(b, i)
                out.append((name, value))
                if c & 0x40:
                    self.dyn.insert(0, (name, value))
            elif c & 0x20:
                _sz, i = self._int(b, i, 5)
            else:
                raise AssertionError("bilinmeyen HPACK biçimi %#x" % c)
        return out


def frame(kind, flags, sid, payload=b""):
    return struct.pack(">I", len(payload))[1:] + bytes([kind, flags]) + struct.pack(">I", sid & 0x7FFFFFFF) + payload


class Resp:
    def __init__(self):
        self.status = 0
        self.body = b""
        self.headers = []
        self.ended = False
        self.rst = None


class Conn:
    def __init__(self, port):
        self.s = connect(port)
        self.dec = Decoder()
        self.goaway = None
        self.auto_window = True
        self.server_max_streams = 0
        self.server_connect_protocol = False
        self.ping_acks = 0
        self.buf = b""
        self.resps = {}

    def close(self):
        self.s.close()

    def send_raw(self, b):
        try:
            self.s.sendall(b)
        except OSError:
            pass

    def send_frame(self, kind, flags, sid, payload=b""):
        self.send_raw(frame(kind, flags, sid, payload))

    def _read_exact(self, n, timeout_ms):
        deadline = time.monotonic() + timeout_ms / 1000
        while len(self.buf) < n:
            left = deadline - time.monotonic()
            if left <= 0:
                return None
            r, _, _ = select.select([self.s], [], [], left)
            if not r:
                return None
            try:
                d = self.s.recv(65536)
            except OSError:
                return None
            if not d:
                return None
            self.buf += d
        out, self.buf = self.buf[:n], self.buf[n:]
        return out

    def read_frame(self, timeout_ms=5000):
        """(kind, flags, sid, payload) ya da zaman aşımı/EOF'ta None. Her bekleme ayrı bir zaman aşımıdır (Zig poll'u gibi)."""
        h = self._read_exact(9, timeout_ms)
        if h is None:
            return None
        length = int.from_bytes(h[:3], "big")
        p = self._read_exact(length, timeout_ms)
        if p is None:
            return None
        return h[3], h[4], int.from_bytes(h[5:9], "big") & 0x7FFFFFFF, p

    def frames(self, timeout_ms):
        while True:
            f = self.read_frame(timeout_ms)
            if f is None:
                return
            yield f

    def handshake(self):
        self.send_raw(PREFACE)
        self.send_frame(SETTINGS, 0, 0)
        while True:
            f = self.read_frame(5000)
            assert f is not None, "sunucu SETTINGS göndermedi"
            kind, flags, _sid, p = f
            if kind == SETTINGS and not flags & ACK:
                for off in range(0, len(p) - 5, 6):
                    k, v = struct.unpack(">HI", p[off:off + 6])
                    if k == S_MAX_CONCURRENT_STREAMS:
                        self.server_max_streams = v
                    if k == S_ENABLE_CONNECT_PROTOCOL:
                        self.server_connect_protocol = v == 1
                self.send_frame(SETTINGS, ACK, 0)
                return

    def request(self, sid, method, path, extra=(), body=None):
        blk = encode_block([(":method", method), (":scheme", "http"), (":path", path), (":authority", "localhost"), *extra])
        self.send_frame(HEADERS, END_HEADERS | (END_STREAM if body is None else 0), sid, blk)
        if body is not None:
            off = 0
            while off < len(body):
                take = min(len(body) - off, 16384)
                last = off + take == len(body)
                self.send_frame(DATA, END_STREAM if last else 0, sid, body[off:off + take])
                off += take

    def resp(self, sid):
        return self.resps.setdefault(sid, Resp())

    def absorb(self, f):
        """Çerçeveyi işler; akış bittiyse (END_STREAM/RST) akış kimliğini, değilse 0 döndürür."""
        kind, flags, sid, p = f
        if kind == SETTINGS:
            if not flags & ACK:
                self.send_frame(SETTINGS, ACK, 0)
        elif kind == PING:
            if flags & ACK:
                self.ping_acks += 1
            else:
                self.send_frame(PING, ACK, 0, p)
        elif kind == GOAWAY:
            self.goaway = int.from_bytes(p[4:8], "big")
        elif kind == HEADERS:
            r = self.resp(sid)
            for name, value in self.dec.decode(p):
                if name == ":status":
                    r.status = int(value)
                r.headers.append((name, value))
            if flags & END_STREAM:
                r.ended = True
                return sid
        elif kind == DATA:
            r = self.resp(sid)
            r.body += p
            if self.auto_window and p:
                inc = struct.pack(">I", len(p))
                self.send_frame(WINDOW_UPDATE, 0, 0, inc)
                self.send_frame(WINDOW_UPDATE, 0, sid, inc)
            if flags & END_STREAM:
                r.ended = True
                return sid
        elif kind == RST_STREAM:
            self.resp(sid).rst = int.from_bytes(p[:4], "big")
            return sid
        return 0

    def await_streams(self, sids, order=None, timeout_ms=5000):
        remaining = list(sids)
        while remaining:
            f = self.read_frame(timeout_ms)
            if f is None:
                return False
            done = self.absorb(f)
            if done and done in remaining:
                remaining.remove(done)
                if order is not None:
                    order.append(done)
        return True

    def get(self, sid, path):
        self.request(sid, "GET", path)
        assert self.await_streams([sid]), "yanıt gelmedi: %s" % path
        return self.resps[sid]
