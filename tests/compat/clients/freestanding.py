#!/usr/bin/env python3
"""Freestanding/çıplak çekirdek testleri (Aşama 7.4d): `tests/golden/freestanding_link_test.zig`, `kernel_boot_x86_64_test.zig`,
`kernel_boot_qemu_test.zig` ve `freestanding_dogfood_test.zig` yerine. Çekirdek `noxc build --profile freestanding --emit-asm` ile
derlenir, `zig cc` (freestanding üçlüsü; `NOX_ZIG` ya da PATH) ile bağlanır ve QEMU'da önyüklenir; seri çıktıdaki işaretler sırayla aranır.
qbe/qemu/zig/objcopy yoksa ya da Windows'ta test atlanır (çıkış 77)."""
import os
import shutil
import struct
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import *  # noqa: E402,F401,F403

os.chdir(ROOT)  # çekirdek kaynakları, bağlayıcı betikleri ve runtime nesneleri depo köküne göreli


def tool(*names):
    for n in names:
        p = shutil.which(n)
        if p:
            return p
    raise Skip("araç yok: " + "/".join(names))


def zig():
    z = os.environ.get("NOX_ZIG")
    return z if z else tool("zig")


def need_posix():
    if os.name == "nt":
        raise Skip("Windows")


def run_ok(argv, what):
    r = subprocess.run(argv, capture_output=True, text=True)
    assert r.returncode == 0, "%s başarısız (%d):\n%s\n%s" % (what, r.returncode, r.stdout, r.stderr)
    return r


def build_kernel(arch, src):
    stem = os.path.join(CTX["tmp"], "kernel")
    run_ok([CTX["noxc"], "build", "--target", arch, "--profile", "freestanding", "--emit-asm", src, "-o", stem], "noxc build")
    return stem + ".s"


def x86_image(src):
    """x86_64 Multiboot çekirdeği: 64 bit bağla, QEMU `-kernel` için elf32-i386 kabına çevir."""
    need_posix()
    tool("qbe")
    tool("qemu-system-x86_64")
    objcopy = tool("x86_64-elf-objcopy", "objcopy")
    z = zig()
    asm = build_kernel("x86_64", src)
    elf64 = os.path.join(CTX["tmp"], "kernel64.elf")
    elf = os.path.join(CTX["tmp"], "kernel.elf")
    run_ok([z, "cc", "-target", "x86_64-freestanding-none", "-ffreestanding", "-nostdlib", "-static",
            "-Wl,-T,runtime/freestanding/x86_64/kernel.ld", "-Wl,-s", "-Wl,--build-id=none", "-Wl,-z,max-page-size=0x1000",
            "-o", elf64, "runtime/freestanding/x86_64/boot_x86_64.o", asm, "zig-out/lib/noxrt-freestanding-x86_64.o"], "zig cc (kernel link)")
    r = subprocess.run([objcopy, "-O", "elf32-i386", "-S", elf64, elf], capture_output=True, text=True)
    if r.returncode != 0 and ("invalid bfd target" in r.stderr or "unsupported bfd target" in r.stderr):
        raise Skip("objcopy elf32-i386 desteklemiyor")
    assert r.returncode == 0, "objcopy başarısız:\n" + r.stderr
    return elf


def qemu(argv, timeout):
    try:
        r = subprocess.run(argv, capture_output=True, text=True, errors="replace", timeout=timeout)
    except subprocess.TimeoutExpired as e:
        out = e.stdout.decode(errors="replace") if isinstance(e.stdout, bytes) else (e.stdout or "")
        raise AssertionError("QEMU zaman aşımı (%ds); çıktı:\n%s" % (timeout, out))
    return r.returncode, r.stdout, r.stderr


def boot_x86(elf):
    return qemu(["qemu-system-x86_64", "-machine", "q35", "-cpu", "qemu64", "-m", "128M", "-kernel", elf,
                 "-device", "isa-debug-exit,iobase=0xf4,iosize=0x04", "-serial", "stdio", "-display", "none",
                 "-monitor", "none", "-no-reboot"], 20)


def in_order(out, marks, err=""):
    pos = 0
    for m in marks:
        at = out.find(m, pos)
        assert at >= 0, "eksik/sırasız işaret %r\nQEMU stdout:\n%s\nQEMU stderr:\n%s" % (m, out, err)
        pos = at + len(m)
    lacks(out, "KERNEL_FAULT", "QEMU stdout")


@test("link_min2")
def _():
    """Faz F.1: QBE'nin x86_64 SysV çıktısı freestanding statik ELF olarak bağlanır."""
    q = tool("qbe")
    z = zig()
    ssa = os.path.join(CTX["tmp"], "min2.ssa")
    with open(ssa, "w") as f:
        f.write('data $msg = { b "AB", b 0 }\nfunction $helper(l %addr, w %val) {\n@start\n    storeb %val, %addr\n    ret\n}\n'
                'export function $_start() {\n@start\n    %p =l copy $msg\n    %v =w copy 67\n    call $helper(l %p, w %v)\n    ret\n}\n')
    asm = os.path.join(CTX["tmp"], "min2.s")
    out = os.path.join(CTX["tmp"], "min2_bin")
    run_ok([q, "-t", "amd64_sysv", "-o", asm, ssa], "qbe")
    run_ok([z, "cc", "-target", "x86_64-freestanding-none", "-ffreestanding", "-nostdlib", "-static", "-o", out, asm], "zig cc")
    with open(out, "rb") as f:
        b = f.read(64)
    eq(b[:4], b"\x7fELF", "ELF imzası")
    eq(struct.unpack_from("<H", b, 16)[0], 2, "e_type (ET_EXEC)")


@test("kernel_x86_64")
def _():
    """Faz F.4: kernel_demo.nox gerçek bir x86_64 Multiboot çekirdeği olarak QEMU'da önyüklenir."""
    elf = x86_image("runtime/freestanding/x86_64/kernel_demo.nox")
    with open(elf, "rb") as f:
        b = f.read()
    eq(b[:4], b"\x7fELF", "ELF imzası")
    eq(b[4], 1, "ELFCLASS32")
    eq(struct.unpack_from("<H", b, 16)[0], 2, "e_type")
    eq(struct.unpack_from("<H", b, 18)[0], 3, "e_machine (EM_386 kabı)")
    entry = struct.unpack_from("<I", b, 24)[0]
    assert 0x100000 <= entry < 0x200000, "e_entry 1 MiB bölgesinde değil: %#x" % entry
    assert any(struct.unpack_from("<I", b, o)[0] == 0x1BADB002 for o in range(0, min(len(b), 8192) - 3, 4)), "Multiboot başlığı yok"
    assert len(b) < 4 * 1024 * 1024, "çekirdek imajı çok büyük"
    rc, out, err = boot_x86(elf)
    in_order(out, ["Hello Nox"], err)
    for m in ["IDT_BP_OK", "IDT_OK", "PAGE_ALLOC_OK", "HEAP_OK", "SHARED_POOL_OK", "STR_REPEAT_INDEX_OK", "BITWISE_OK",
              "ARCH_X86_64_OK", "ALL_CHECKPOINTS_OK"]:
        has(out, m, "QEMU stdout")
    eq(rc, 33, "QEMU çıkış kodu ((0x10<<1)|1)")


def boot_virt(arch):
    need_posix()
    tool("qbe")
    qm = tool("qemu-system-" + arch)
    z = zig()
    asm = build_kernel(arch, "runtime/freestanding/%s/kernel_demo.nox" % arch)
    elf = os.path.join(CTX["tmp"], "kernel.elf")
    run_ok([z, "cc", "-target", arch + "-freestanding-none", "-nostdlib", "-static", "-Wl,-T,runtime/freestanding/%s/kernel.ld" % arch,
            "-Wl,--build-id=none", "-Wl,-z,max-page-size=0x1000", "-o", elf, "runtime/freestanding/%s/boot_%s.o" % (arch, arch), asm,
            "zig-out/lib/noxrt-freestanding-%s.o" % arch], "zig cc (kernel link)")
    if arch == "aarch64":
        argv = [qm, "-machine", "virt", "-cpu", "cortex-a57", "-m", "128M", "-kernel", elf, "-nographic", "-semihosting",
                "-monitor", "none", "-serial", "stdio", "-no-reboot"]
    else:
        argv = [qm, "-machine", "virt", "-cpu", "rv64", "-m", "128M", "-bios", "none", "-kernel", elf, "-nographic",
                "-monitor", "none", "-serial", "stdio", "-no-reboot"]
    rc, out, err = qemu(argv, 30)
    in_order(out, ["Hello Nox", "HEAP_OK", "DICT_OK", "STR_OK", "CLASS_OK", "FLOAT_OK", "RECURSION_OK", "EXCEPT_OK",
                   "INT_PRINT 328350 100", "FLOAT_PRINT 3.0", "ALL_CHECKPOINTS_OK"], err)
    eq(rc, 0, "QEMU çıkış kodu")


@test("kernel_aarch64")
def _():
    boot_virt("aarch64")


@test("kernel_riscv64")
def _():
    boot_virt("riscv64")


@test("dogfood_corpus")
def _():
    """Faz C madde 2: korpus hosted ve QEMU'da aynı checkpoint dizisini basar."""
    corpus = "tests/golden/freestanding_dogfood_corpus.nox"
    need_posix()
    r = run_ok([CTX["noxc"], "run", corpus], "noxc run (hosted)")
    marks = [l for l in r.stdout.rstrip("\n").split("\n") if l]
    assert len(marks) >= 10, "hosted checkpoint sayısı az: %d" % len(marks)
    rc, out, err = boot_x86(x86_image(corpus))
    in_order(out, marks, err)
    eq(rc, 33, "QEMU çıkış kodu")


@test("uncaught_exit35")
def _():
    """İşlenmemiş istisna QEMU'da çıkış kodu 35 ile biter (isa-debug-exit 0x11)."""
    src = os.path.join(CTX["tmp"], "src.nox")
    with open(src, "w") as f:
        f.write('class Boom(Exception):\n    pass\n\nprint("BEFORE_FATAL")\nraise Boom("x")\nprint("NEVER")\n')
    rc, out, err = boot_x86(x86_image(src))
    in_order(out, ["BEFORE_FATAL", "uncaught exception: Boom"], err)
    eq(rc, 35, "QEMU çıkış kodu")


if __name__ == "__main__":
    main()
