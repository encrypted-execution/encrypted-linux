#!/usr/bin/env python3
"""Fail closed unless every object mapped by musl carries this build's OSABI.

Pinned upstream: musl 1.2.5 ldso/dynlink.c. map_library() is the common
post-open/pre-mmap path for the initial application passed to a direct ldso
invocation, DT_NEEDED dependencies, LD_PRELOAD objects, and dlopen(). Checking
there closes all four paths without attempting to duplicate path semantics.
"""
from __future__ import annotations
import os
import re
import sys
from pathlib import Path

MUSL_SRC = Path(os.environ.get("MUSL_SRC", "/opt/musl"))
GENERATED = Path(os.environ.get("GENERATED", "/work/build/generated"))
OSABI_FILE = Path(os.environ.get("ELF_OSABI_FILE", GENERATED / "elf_osabi.txt"))
DYNLINK = MUSL_SRC / "ldso" / "dynlink.c"


def main() -> int:
    if not DYNLINK.is_file() or not OSABI_FILE.is_file():
        sys.exit(f"missing required input: {DYNLINK} or {OSABI_FILE}")
    try:
        osabi = int(OSABI_FILE.read_text(encoding="ascii").strip(), 10)
    except ValueError as exc:
        sys.exit(f"invalid OSABI evidence in {OSABI_FILE}: {exc}")
    if not 64 <= osabi <= 255:
        sys.exit(f"invalid encrypted-linux OSABI {osabi}; expected 64..255")

    src = DYNLINK.read_text()
    define = f"#define ENCRYPTED_LINUX_ELF_OSABI 0x{osabi:02x}\n"
    anchor = 'if (l<0) return 0;\n'
    gate = (
        "\t/* Identity evidence must be complete and match before ANY mapping.\n"
        "\t * Short reads and malformed objects also take musl's ENOEXEC path. */\n"
        f"\tif (l<sizeof *eh || eh->e_ident[EI_OSABI] != ENCRYPTED_LINUX_ELF_OSABI) {{\n"
        "\t\tstatic const char msg[] = \"encrypted-linux: EI_OSABI identity refusal (ENOEXEC)\\n\";\n"
        "\t\twrite(2, msg, sizeof msg-1);\n"
        "\t\tgoto noexec;\n"
        "\t}\n"
    )
    old_validation = "if (l<sizeof *eh || (eh->e_type != ET_DYN && eh->e_type != ET_EXEC))"
    preload_old = "\t\tload_library(s, 0);\n"
    preload_new = (
        "\t\t/* Startup preload identity failures must not be ignored. */\n"
        "\t\tif (!load_library(s, 0))\n"
        "\t\t\terror(\"Error loading shared library %s: %m (LD_PRELOAD)\", s);\n"
    )
    if src.count('#include "dynlink.h"\n') != 1 or src.count(anchor) != 1:
        sys.exit("musl 1.2.5 dynlink.c anchors are missing or ambiguous; refusing partial patch")
    if src.count(old_validation) != 1:
        sys.exit("musl map_library validation differs from pinned upstream")
    if "ENCRYPTED_LINUX_ELF_OSABI" in src:
        if src.count(define) != 1 or src.count(gate) != 1 or src.count(preload_new) != 1:
            sys.exit("existing loader closure patch is missing, partial, or for another build")
        print(f"  {DYNLINK}: loader closure/preload gates already installed for 0x{osabi:02x}")
        return 0

    if src.count(preload_old) != 1:
        sys.exit("musl load_preload anchor is missing or ambiguous; refusing partial patch")
    src = src.replace('#include "dynlink.h"\n', '#include "dynlink.h"\n\n' + define, 1)
    src = src.replace(anchor, anchor + gate, 1)
    src = src.replace(preload_old, preload_new, 1)
    DYNLINK.write_text(src)
    # Verify the exact resulting source: the identity check must precede both
    # FDPIC and ordinary ELF mmap sites in map_library, with no lost validation.
    patched = DYNLINK.read_text()
    function_start = patched.index("static void *map_library(int fd, struct dso *dso)")
    function = patched[function_start:]
    gate_pos = function.index("eh->e_ident[EI_OSABI]")
    first_mmap = function.index("mmap(", function.index("phsize ="))
    if not gate_pos < first_mmap or patched.count(define) != 1:
        sys.exit("loader closure patch verification failed")
    print(f"  {DYNLINK}: require EI_OSABI=0x{osabi:02x} before every ldso object mapping")
    return 0


if __name__ == "__main__":
    sys.exit(main())
