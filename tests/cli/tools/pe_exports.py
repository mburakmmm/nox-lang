# tests/cli/cases/host_abi.clitest yardımcısı (UR-013): Windows DLL'inin dışa aktarım tablosu ve `.def` dosyası yalnızca
# `nox_host_*` adları içerir (en az 10 ad). Kullanım: pe_exports.py <dll> <def>; "OK" basar ya da ilk sorunu yazıp 1 ile çıkar.
import struct
import sys


def u16(b, o):
    return struct.unpack_from("<H", b, o)[0]


def u32(b, o):
    return struct.unpack_from("<I", b, o)[0]


def export_names(b):
    pe = u32(b, 0x3C)
    nsec = u16(b, pe + 6)
    optsz = u16(b, pe + 20)
    opt = pe + 24
    dd = opt + (112 if u16(b, opt) == 0x20B else 96)
    exp_rva = u32(b, dd)
    sec_off = opt + optsz

    def off(rva):
        for i in range(nsec):
            e = sec_off + i * 40
            vs, va, rs, ro = u32(b, e + 8), u32(b, e + 12), u32(b, e + 16), u32(b, e + 20)
            if va <= rva < va + max(vs, rs):
                return rva - va + ro
        return 0

    ed = off(exp_rva)
    n = u32(b, ed + 24)
    names_off = off(u32(b, ed + 32))
    out = []
    for k in range(n):
        o = off(u32(b, names_off + k * 4))
        out.append(b[o:b.index(b"\0", o)].decode())
    return out


def main():
    dll, deffile = sys.argv[1], sys.argv[2]
    lines = [l.strip() for l in open(deffile).read().split("\n")[1:] if l.strip()]
    for l in lines:
        if not l.startswith("nox_host_"):
            print("def: " + l)
            return 1
    names = export_names(open(dll, "rb").read())
    if len(names) < 10:
        print("only %d exports" % len(names))
        return 1
    for n in names:
        if not n.startswith("nox_host_"):
            print("export: " + n)
            return 1
    print("OK")
    return 0


sys.exit(main())
