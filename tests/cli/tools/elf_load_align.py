# tests/cli/cases/mobile_target.clitest yardımcısı: 64-bit little-endian ELF'in PT_LOAD segmentlerinin en küçük hizası en az
# <min> ise "OK", değilse hizayı basar. Kullanım: elf_load_align.py <so> <min>
import struct
import sys

b = open(sys.argv[1], "rb").read(65536)
if len(b) < 64 or b[0:2] != b"\x7fE" or b[5] != 1:
    print("not a little-endian ELF")
    sys.exit(1)
phoff = struct.unpack_from("<Q", b, 32)[0]
phentsize, phnum = struct.unpack_from("<HH", b, 54)
aligns = []
for i in range(phnum):
    off = phoff + phentsize * i
    if struct.unpack_from("<I", b, off)[0] == 1:
        aligns.append(struct.unpack_from("<Q", b, off + 48)[0])
if not aligns:
    print("no PT_LOAD")
    sys.exit(1)
print("OK" if min(aligns) >= int(sys.argv[2]) else "align %d" % min(aligns))
