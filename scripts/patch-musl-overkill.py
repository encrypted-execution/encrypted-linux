#!/usr/bin/env python3
"""
scripts/patch-musl-overkill.py — patch musl source to use 64-bit
overkill syscall numbers.

Rewrites:
  arch/x86_64/bits/syscall.h.in       — __NR_* macros use ULL hex
  src/thread/x86_64/__set_thread_area.s — movabsq $..., %rax
  src/thread/x86_64/__unmapself.s
  src/process/x86_64/vfork.s
  src/signal/x86_64/restore.s
  src/thread/x86_64/clone.s

For the 32-bit `mov $N, %eax` instructions, we replace with
`movabsq $0x<64hex>, %rax` to fit our 64-bit values.

License: Apache-2.0
"""
import os
import re
import sys
from pathlib import Path

MUSL_SRC = Path(os.environ.get("MUSL_SRC", "/opt/musl"))
UNISTD_SEEDED = Path(os.environ.get(
    "UNISTD_SEEDED",
    "/work/build/generated/asm/unistd_seeded.h"))


def parse_overkill_values(unistd_h: Path) -> dict[str, int]:
    """Read unistd_seeded.h (overkill format), return {name: u64}."""
    mapping = {}
    pat = re.compile(r'#define\s+__NR_(\w+)\s+(0x[0-9a-fA-F]+)ULL')
    with open(unistd_h) as f:
        for line in f:
            m = pat.match(line)
            if m:
                mapping[m.group(1)] = int(m.group(2), 16)
    return mapping


def patch_syscall_h_in(path: Path, perm: dict[str, int]) -> int:
    """Rewrite __NR_* defines in bits/syscall.h.in to use ULL hex."""
    src = path.read_text()
    out = []
    n = 0
    for line in src.splitlines():
        m = re.match(r'(#define\s+__NR_)(\w+)(\s+)(\d+|0x[0-9a-fA-F]+ULL)(.*)', line)
        if not m:
            out.append(line)
            continue
        name = m.group(2)
        if name not in perm:
            raise ValueError(f"{path}: required __NR_{name} has no generated 64-bit mapping")
        expected = f"0x{perm[name]:016x}ULL"
        if m.group(4).startswith("0x") and m.group(4) != expected:
            raise ValueError(f"{path}: __NR_{name} has a stale/conflicting value {m.group(4)}")
        out.append(f"{m.group(1)}{name}{m.group(3)}{expected}{m.group(5)}")
        n += 1
    path.write_text("\n".join(out) + "\n")
    return n


# Asm file hardcodes. Each line: (file, canonical_name, canonical_number).
# We replace `movl? $<canonical>, %eax/al/rax` with `movabsq $<64hex>, %rax`.
HARDCODED = [
    ("src/thread/x86_64/__set_thread_area.s", "arch_prctl", 158),
    ("src/thread/x86_64/__unmapself.s",       "munmap",      11),
    ("src/thread/x86_64/__unmapself.s",       "exit",        60),
    ("src/process/x86_64/vfork.s",            "vfork",       58),
    ("src/signal/x86_64/restore.s",           "rt_sigreturn", 15),
    ("src/thread/x86_64/clone.s",             "clone",       56),
    ("src/thread/x86_64/clone.s",             "exit",        60),
]


def patch_asm(path: Path, canonical_num: int, new_u64: int) -> bool:
    """Replace `mov<sz> $<canonical>, %<rax-family>` with
    `movabsq $0x<64hex>, %rax`. Handles movl/movq/mov + %eax/%al/%rax."""
    src = path.read_text()
    # Match: optional movl/movq/mov, then $N, then %eax / %al / %rax.
    # Anchor on the literal canonical number to scope it.
    pat = re.compile(
        rf'\bmov[lq]?\s+\${canonical_num}\b\s*,\s*%(?:eax|al|rax)\b',
    )
    new_inst = f'movabsq $0x{new_u64:016x}, %rax'
    new_src, count = pat.subn(new_inst, src, count=1)
    if count == 0:
        # Try the .al variant used in clone.s ("xor %eax,%eax; mov $56,%al").
        # In that pattern we have to also clear the high bits properly; rewrite
        # the surrounding two-instruction sequence.
        pat2 = re.compile(
            rf'\bxor\s+%eax\s*,\s*%eax\s*\n\s*mov\s+\${canonical_num}\b\s*,\s*%al',
        )
        new_src, count = pat2.subn(new_inst, src, count=1)
    if count == 0:
        # Exact idempotent reapplication is allowed; an unrecognised or
        # partially transformed instruction is not.
        if new_inst in src:
            return True
        return False
    path.write_text(new_src)
    return True


def main() -> int:
    if not MUSL_SRC.is_dir():
        sys.exit(f"missing {MUSL_SRC}")
    if not UNISTD_SEEDED.is_file():
        sys.exit(f"missing {UNISTD_SEEDED} — run gen-overkill-syscalls.py first")

    perm = parse_overkill_values(UNISTD_SEEDED)
    print(f"Loaded {len(perm)} overkill (64-bit) syscall numbers")

    # Rewrite syscall.h.in.
    sh = MUSL_SRC / "arch/x86_64/bits/syscall.h.in"
    # musl 1.2.5 has 363 native defines. The generated Linux 6.6 table has
    # two newer names absent from this pinned musl header; every header row
    # itself is nevertheless required to have a mapping and an exact value.
    try:
        n = patch_syscall_h_in(sh, perm)
    except ValueError as exc:
        sys.exit(f"FATAL: {exc}")
    if n != 363:
        sys.exit(f"FATAL: {sh}: required exactly 363 rewritten/verified defines, got {n}")
    print(f"  {sh}: {n} __NR_* rewritten/verified as ULL hex")

    # All seven hardcoded asm sites are mandatory. No SKIP/FAIL-and-success:
    # a partial musl upgrade must stop the image build.
    for rel, name, canon in HARDCODED:
        if name not in perm:
            sys.exit(f"FATAL {rel}: required {name} not in generated map")
        path = MUSL_SRC / rel
        if not path.is_file():
            sys.exit(f"FATAL {rel}: required assembly site missing")
        try:
            ok = patch_asm(path, canon, perm[name])
        except OSError as exc:
            sys.exit(f"FATAL {rel}: {exc}")
        if not ok:
            sys.exit(f"FATAL {rel}: could not rewrite/verify {name} (canonical {canon})")
        print(f"  {rel}: {name} (canonical {canon}) -> 0x{perm[name]:016x}  [OK]")

    return 0


if __name__ == "__main__":
    sys.exit(main())
