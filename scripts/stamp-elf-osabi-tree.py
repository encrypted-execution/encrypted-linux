#!/usr/bin/env python3
"""
scripts/stamp-elf-osabi-tree.py — stamp every in-closure ELF object
under a root directory with this build's EI_OSABI byte.

Stamped:
  - ET_EXEC files (static / non-PIE executables)
  - every ET_DYN file: PIE executables, the musl loader, and shared
    libraries used via dependencies, LD_PRELOAD, or dlopen()
Left alone: ET_REL link inputs (.o and .a members) and non-ELF data.
The kernel checks main executables; musl's map_library checks every dynamic
object before mapping it. Symlinks are skipped (targets are visited directly).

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


def is_closure_elf(data: bytes) -> bool:
    if len(data) < 64 or data[:4] != b"\x7fELF" or data[4] != 2 or data[5] != 1:
        return False  # only ELF64 little-endian (x86_64)
    return struct.unpack_from("<H", data, 16)[0] in (ET_EXEC, ET_DYN)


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
            if is_closure_elf(head) and stamp(p, osabi):
                n += 1
    for p in also:
        real = p.resolve() if not p.is_symlink() else (root / os.readlink(p).lstrip("/"))
        if real.is_file() and stamp(real, osabi):
            n += 1
    print(f"  stamped {n} in-closure ELF objects under {root} with EI_OSABI 0x{osabi:02x}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
