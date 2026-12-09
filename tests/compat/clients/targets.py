#!/usr/bin/env python3
"""tests/golden/target_flag_test.zig yerine (Aşama 7.4d): `noxc build --target/--profile/--emit-asm` gerçek çağrılarla; üretilen
ikilinin mimarisi ham ELF/PE başlığından okunur (harici `file`/`readelf` gerekmez); geçersiz birleşimler açık hatayla reddedilir.
`NOX_REQUIRE_PATCHED_QBE=1` (CI): yamasız QBE ile `windows-x64` tam bağlama atlanmaz, başarısız sayılır."""
import os
import struct
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import *  # noqa: E402,F401,F403

EM_X86_64, EM_AARCH64, EM_RISCV = 62, 183, 243


def build(extra, out_name):
    src = os.path.join(CTX["tmp"], "t.nox")
    with open(src, "w") as f:
        f.write("print(1 + 2)\n")
    out = os.path.join(CTX["tmp"], out_name)
    r = subprocess.run([CTX["noxc"], "build", *extra, src, "-o", out], capture_output=True, text=True)
    return r, out


def built_path(out):
    if not os.path.exists(out) and os.path.exists(out + ".exe"):
        return out + ".exe"
    return out


def clang_lacks_target(err):
    # Windows CI'daki LLVM-MinGW clang'da RISC-V arka ucu yok (o clang'ın sınırı; tam LLVM `NOX_LLVM_BIN` ile verilirse çalışır).
    return "No available targets are compatible" in err or "Unknown command line argument '-riscv" in err


def ok(r, what):
    assert r.returncode == 0, "noxc build %s başarısız:\n%s" % (what, r.stderr)


def expect_elf(out, machine):
    with open(built_path(out), "rb") as f:
        hdr = f.read(64)
    eq(hdr[:4], b"\x7fELF", "ELF imzası")
    eq(struct.unpack_from("<H", hdr, 18)[0], machine, "e_machine")


def expect_pe_amd64(out):
    with open(built_path(out), "rb") as f:
        head = f.read(0x100)
    eq(head[:2], b"MZ", "DOS başlığı")
    lfanew = struct.unpack_from("<I", head, 0x3C)[0]
    assert lfanew + 6 <= len(head), "e_lfanew aralık dışı: %d" % lfanew
    eq(head[lfanew:lfanew + 4], b"PE\x00\x00", "PE imzası")
    eq(struct.unpack_from("<H", head, lfanew + 4)[0], 0x8664, "COFF makine (AMD64)")


def qbe_cross(target, out_name, machine, skip_missing_clang_target=False):
    r, out = build(["--backend", "qbe", "--target", target], out_name)
    if r.returncode != 0 and skip_missing_clang_target and clang_lacks_target(r.stderr):
        raise Skip("bu clang'da hedef yok: " + target)
    ok(r, "--target " + target)
    expect_elf(out, machine)


@test("linux_x64")
def _():
    qbe_cross("linux-x64", "out_linux_x64", EM_X86_64)


@test("linux_arm64")
def _():
    qbe_cross("linux-arm64", "out_linux_arm64", EM_AARCH64)


@test("linux_riscv64")
def _():
    qbe_cross("linux-riscv64", "out_linux_riscv64", EM_RISCV, True)


@test("freestanding_x86_64")
def _():
    r, out = build(["--target", "x86_64", "--profile", "freestanding"], "out_fs_x86_64")
    ok(r, "--target x86_64 --profile freestanding")
    expect_elf(out, EM_X86_64)


@test("freestanding_aarch64")
def _():
    r, out = build(["--target", "aarch64", "--profile", "freestanding"], "out_fs_aarch64")
    ok(r, "--target aarch64 --profile freestanding")
    expect_elf(out, EM_AARCH64)


@test("windows_emit_asm")
def _():
    r, out = build(["--target", "windows-x64", "--emit-asm"], "out_win")
    ok(r, "--target windows-x64 --emit-asm")
    assert os.path.getsize(out + ".s") > 0, "boş .s"


@test("windows_qbe_link")
def _():
    r, out = build(["--backend", "qbe", "--target", "windows-x64"], "out_win.exe")
    if r.returncode != 0 and "invalid operand for instruction" in r.stderr and os.environ.get("NOX_REQUIRE_PATCHED_QBE") != "1":
        raise Skip("yamasız stok qbe (scripts/build_qbe.sh ile yamalı qbe kurun)")
    ok(r, "--target windows-x64")
    expect_pe_amd64(out)


def llvm_cross(target, out_name):
    r, out = build(["--backend", "llvm", "--target", target], out_name)
    if r.returncode != 0 and ("not found: cross-compiling" in r.stderr or clang_lacks_target(r.stderr)):
        raise Skip("LLVM çapraz derleme aracı/hedefi yok: " + target)
    ok(r, "--backend llvm --target " + target)
    return out


@test("llvm_linux_targets")
def _():
    expect_elf(llvm_cross("linux-arm64", "out_arm64"), EM_AARCH64)
    expect_elf(llvm_cross("linux-x64", "out_x64"), EM_X86_64)
    expect_elf(llvm_cross("linux-riscv64", "out_riscv64"), EM_RISCV)


@test("llvm_windows")
def _():
    expect_pe_amd64(llvm_cross("windows-x64", "out_llvm_win.exe"))


@test("riscv64_freestanding_rejected")
def _():
    r, _out = build(["--target", "riscv64", "--profile", "freestanding"], "out_riscv64")
    assert r.returncode != 0, "riscv64 freestanding bağlama reddedilmeliydi"
    has(r.stderr, "riscv64", "stderr")


@test("riscv64_freestanding_emit_asm")
def _():
    r, out = build(["--target", "riscv64", "--profile", "freestanding", "--emit-asm"], "out_riscv64_asm")
    ok(r, "--target riscv64 --emit-asm")
    assert os.path.getsize(out + ".s") > 0, "boş .s"


@test("hosted_name_freestanding_profile_rejected")
def _():
    r, _out = build(["--target", "linux-x64", "--profile", "freestanding"], "out_bad1")
    assert r.returncode != 0, "uyuşmazlık reddedilmeliydi"


@test("freestanding_arch_hosted_rejected")
def _():
    r, _out = build(["--target", "x86_64"], "out_bad2")
    assert r.returncode != 0, "uyuşmazlık reddedilmeliydi"


@test("default_target")
def _():
    r, out = build([], "out_default")
    ok(r, "(varsayılan)")
    assert os.path.getsize(built_path(out)) > 0, "boş ikili"


if __name__ == "__main__":
    main()
