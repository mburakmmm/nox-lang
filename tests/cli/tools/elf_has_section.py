# tests/cli/cases/binary_size.clitest yardımcısı: 64-bit ELF'in verilen adlı bölümü varsa "yes", yoksa "no" basar.
# Kullanım: elf_has_section.py <dosya> <bölüm>
import struct
import sys

d = open(sys.argv[1], "rb").read()
name = sys.argv[2].encode()
found = False
if len(d) >= 64 and d[0:4] == b"\x7fELF":
    shoff = struct.unpack_from("<Q", d, 0x28)[0]
    shentsize, shnum, shstrndx = struct.unpack_from("<HHH", d, 0x3A)
    if shoff and shentsize >= 64 and shstrndx < shnum and shoff + shnum * shentsize <= len(d):
        str_off = struct.unpack_from("<Q", d, shoff + shstrndx * shentsize + 0x18)[0]
        for i in range(shnum):
            n = struct.unpack_from("<I", d, shoff + i * shentsize)[0]
            s = str_off + n
            if s < len(d) and d[s:d.index(b"\0", s)] == name:
                found = True
print("yes" if found else "no")
