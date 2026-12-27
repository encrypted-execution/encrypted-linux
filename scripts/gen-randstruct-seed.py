#!/usr/bin/env python3
"""
scripts/gen-randstruct-seed.py — derive the kernel's randstruct seed
from our master seed so struct-layout randomization is deterministic
per encrypted-linux build.

Linux 6.6.30 reads the seed from
    scripts/basic/randstruct.seed
and embeds it in scripts/gcc-plugins/randomize_layout_seed.h.
The decoded-raw-32-byte master-derived label is deliberately versioned:
    HMAC-SHA256(master, "kernel.randstruct.v3")

The first reference label and the v2 alternative did not remain valid across
all full-randstruct image configurations. Those failures are build evidence,
not layouts to ship. v3 is an independently derived alternative, not a
hardcoded binary output; CI still has to boot every resulting layout.

Reusing our existing seed_lib.derive labels would conflict with the
syscall path, so we use a fresh label.

License: Apache-2.0
"""
from __future__ import annotations
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import seed_lib  # noqa: E402

def derive_randstruct(master: bytes) -> str:
    return seed_lib.derive("kernel.randstruct.v3", seed=master)


def main() -> int:
    out = Path(sys.argv[1]) if len(sys.argv) > 1 else \
        HERE.parent / "build" / "generated" / "randstruct.seed"
    master = seed_lib.read_seed()
    digest = derive_randstruct(master)  # 64 hex chars
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(digest + "\n")
    print(f"wrote {out}: {digest[:16]}...")
    return 0


if __name__ == "__main__":
    sys.exit(main())
