#!/usr/bin/env python3
"""Bir LSP sunucusunu stdio üzerinden betikle sürer (Aşama 7.4b-2b, tests/cli/lsp_test.zig yerine).

Kullanım: lsp_session.py <betik> <sunucu> [arg...]
Betik satırları (`#` yorum, boş satır atlanır):
  send <json>     iletiyi Content-Length çerçevesiyle gönderir; istekse ("id" var) ya da
                  textDocument/didOpen|didChange bildirimiyse bir yanıt iletisi okur (son yanıt).
  has <metin>     son yanıtta metin geçer.     not <metin>   geçmez.
  exit <n>        stdin kapatılır, süreç beklenir ve çıkış kodu <n> olmalıdır.
Bütün denetimler geçerse "OK" basar; ilk başarısızlıkta yanıtı basıp 1 ile çıkar. 45 sn zaman aşımı.
"""
import json
import subprocess
import sys
import threading


def main():
    script = open(sys.argv[1]).read().splitlines()
    p = subprocess.Popen(sys.argv[2:], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    timer = threading.Timer(45.0, p.kill)
    timer.start()

    def read_msg():
        length = None
        while True:
            line = p.stdout.readline()
            if not line:
                raise EOFError("sunucu çıktısı bitti")
            line = line.strip()
            if not line:
                break
            if line.lower().startswith(b"content-length:"):
                length = int(line.split(b":", 1)[1])
        return p.stdout.read(length).decode()

    last = ""
    try:
        for n, raw in enumerate(script, 1):
            line = raw.strip()
            if not line or line.startswith("#"):
                continue
            cmd, _, arg = line.partition(" ")
            if cmd == "send":
                body = arg.encode()
                p.stdin.write(b"Content-Length: %d\r\n\r\n" % len(body) + body)
                p.stdin.flush()
                msg = json.loads(arg)
                if "id" in msg or msg.get("method") in ("textDocument/didOpen", "textDocument/didChange"):
                    last = read_msg()
            elif cmd == "has" or cmd == "not":
                if (arg in last) != (cmd == "has"):
                    print("satır %d: %s %s\nyanıt: %s" % (n, cmd, arg, last))
                    return 1
            elif cmd == "exit":
                p.stdin.close()
                rc = p.wait()
                if rc != int(arg):
                    print("satır %d: çıkış %d, beklenen %s" % (n, rc, arg))
                    return 1
            else:
                print("satır %d: bilinmeyen komut %s" % (n, cmd))
                return 1
    finally:
        timer.cancel()
        if p.poll() is None:
            p.kill()
    print("OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
