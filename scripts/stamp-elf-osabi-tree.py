#!/usr/bin/env python3
"""
scripts/stamp-elf-osabi-tree.py — stamp every ELF *executable* under a
root directory with this build's EI_OSABI byte, so the kernel's exec
gate (fs/binfmt_elf.c, see apply-v3-kernel-patches.py) lets it run.

Stamped:
  - ET_EXEC files (static / non-PIE executables)
  - ET_DYN files that have a PT_INTERP segment (PIE executables)
  - any extra paths given with --also (e.g. the musl dynamic loader,
    which is ET_DYN without PT_INTERP but can be exec'd directly)
Left alone: relocatable objects (.o, .a members) and ordinary shared
libraries — the gate only checks the main executable, and leaving
link inputs untouched keeps binutils' view of them canonical.
Symlinks are skipped (their targets are visited directly).

Usage:
    python3 stamp-elf-osabi-tree.py <root> [--also <path-under-root> ...]

Reads the byte from build/generated/elf_osabi.txt.

License: Apache-2.0
"""
import os
import struct
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
OSABI_FILE = HERE.parent / "build" / "generated" / "elf_osabi.txt"
ET_EXEC, ET_DYN, PT_INTERP = 2, 3, 3


def is_executable_elf(data: bytes) -> bool:
    if len(data) < 64 or data[:4] != b"\x7fELF" or data[4] != 2 or data[5] != 1:
        return False  # only ELF64 little-endian (x86_64)
    e_type = struct.unpack_from("<H", data, 16)[0]
    if e_type == ET_EXEC:
        return True
    if e_type != ET_DYN:
        return False
    e_phoff = struct.unpack_from("<Q", data, 32)[0]
    e_phentsize, e_phnum = struct.unpack_from("<HH", data, 54)
    for i in range(e_phnum):
        off = e_phoff + i * e_phentsize
        if off + 4 > len(data):
            break
        if struct.unpack_from("<I", data, off)[0] == PT_INTERP:
            return True
    return False


def stamp(path: Path, osabi: int) -> bool:
    with open(path, "r+b") as f:
        f.seek(7)
        old = f.read(1)
        if old == bytes([osabi]):
            return False
        f.seek(7)
        f.write(bytes([osabi]))
    return True


def main() -> int:
    args = sys.argv[1:]
    if not args:
        print(__doc__, file=sys.stderr)
        return 2
    root = Path(args[0])
    also = []
    rest = args[1:]
    while rest:
        if rest[0] == "--also" and len(rest) > 1:
            also.append(root / rest[1].lstrip("/"))
            rest = rest[2:]
        else:
            print(f"unknown arg {rest[0]}", file=sys.stderr)
            return 2
    osabi = int(OSABI_FILE.read_text().strip())
    n = 0
    for dirpath, _dirs, files in os.walk(root):
        for name in files:
            p = Path(dirpath) / name
            if p.is_symlink() or not p.is_file():
                continue
            with open(p, "rb") as f:
                head = f.read(4096)
            if is_executable_elf(head) and stamp(p, osabi):
                n += 1
    for p in also:
        real = p.resolve() if not p.is_symlink() else (root / os.readlink(p).lstrip("/"))
        if real.is_file() and stamp(real, osabi):
            n += 1
    print(f"  stamped {n} ELF executables under {root} with EI_OSABI 0x{osabi:02x}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
