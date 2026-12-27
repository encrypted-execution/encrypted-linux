#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
#
# scripts/seed-lib.py
#
# Read the encrypted-linux master seed and derive sub-seeds via
# HMAC-SHA256(seed, label). Pure Python 3 stdlib, no third-party deps.
#
# ============================================================
#   FROZEN SALT STRINGS -- DO NOT CHANGE
# ------------------------------------------------------------
#   "user.abi"
#   "kernel.abi"
#   "syscall.numbers"
#
#   Changing these salts breaks every downstream build forever.
#   They are also referenced verbatim in plan/05-parallel-tracks.md
#   ("Notes on shared seed material"), in SEED.md, and in the bash
#   companion scripts/seed-lib.sh (Engineer A's track).
# ============================================================
#
# Cross-compatibility with scripts/seed-lib.sh and the GCC code:
#   The 64-character seed file encodes a 32-byte key. EVERY HMAC key in
#   every implementation is the raw decoded byte string, including a
#   derived 64-hex sub-seed used as the key for a later HMAC. The hex
#   text is never itself used as HMAC key material.
#
# Resolution of the seed file:
#   1. ${ENCRYPTED_LINUX_SEED_FILE} if set.
#   2. ./seed at the repo root (this file's parent directory's parent).

import hmac
import hashlib
import os
import sys
from pathlib import Path

# Known labels. Anything outside this set is rejected to prevent
# typos silently producing a bogus sub-seed in downstream tooling.
KNOWN_LABELS = frozenset({
    "user.abi", "kernel.abi", "syscall.numbers", "kernel.randstruct",
    "kernel.randstruct.v2", "kernel.randstruct.v3", "kernel.errno",
    "kernel.proc_schema", "elf.osabi",
})


def _repo_root() -> Path:
    """Return the repo root: parent of the scripts/ directory holding this file."""
    return Path(__file__).resolve().parent.parent


def seed_path() -> Path:
    """
    Resolve the seed file path.

    Precedence:
      1. ${ENCRYPTED_LINUX_SEED_FILE}
      2. <repo>/seed
    """
    env = os.environ.get("ENCRYPTED_LINUX_SEED_FILE")
    if env:
        return Path(env)
    return _repo_root() / "seed"


def read_seed() -> bytes:
    """
    Read the seed file, validate its 64 hexadecimal characters, and
    return the decoded 32 bytes used directly as HMAC key material.
    """
    p = seed_path()
    raw = p.read_text(encoding="ascii").strip()
    if len(raw) != 64:
        raise ValueError(
            f"seed file {p}: expected 64 hex chars, got {len(raw)}"
        )
    try:
        return bytes.fromhex(raw)
    except ValueError as e:
        raise ValueError(f"seed file {p}: not valid hex: {e}") from e


def decode_key_hex(value: str) -> bytes:
    """Decode exactly 64 hexadecimal characters into a 32-byte HMAC key."""
    text = value.strip()
    if len(text) != 64:
        raise ValueError(f"HMAC key must be 64 hex chars, got {len(text)}")
    try:
        key = bytes.fromhex(text)
    except ValueError as e:
        raise ValueError(f"HMAC key is not valid hex: {e}") from e
    if len(key) != 32:
        raise ValueError("HMAC key must decode to exactly 32 bytes")
    return key


def hmac_hex(key: bytes, message: str | bytes) -> str:
    """HMAC-SHA256 of an ASCII label or bytes with an already-decoded key."""
    if len(key) != 32:
        raise ValueError(f"HMAC key must be 32 raw bytes, got {len(key)}")
    data = message.encode("ascii") if isinstance(message, str) else message
    return hmac.new(key, data, hashlib.sha256).hexdigest()


def derive(label: str, seed: bytes | None = None) -> str:
    """
    Derive the sub-seed for the given label.

    HMAC-SHA256(seed, label) -> 64-char hex string.

    The seed defaults to read_seed(); callers may pass an explicit
    seed (useful for tests).
    """
    if label not in KNOWN_LABELS:
        raise ValueError(
            f"unknown seed label {label!r}; "
            f"expected one of {sorted(KNOWN_LABELS)}"
        )
    if seed is None:
        seed = read_seed()
    return hmac_hex(seed, label)


def _selftest() -> None:
    """Known-answer vectors for the decoded PoC seed documented in SEED.md."""
    seed = decode_key_hex(
        "7f3da98edf5ba694c25fd3405776c0414f3815d448cbca81cae75b9213006392")
    expected = {
        "user.abi": "8b02c239d524581a864f074c7f141e10d9763056dc4cc3de8a6239cb22fe4d96",
        "kernel.abi": "b434e7f30b33057fc559d25d13a13f1620935b3b22bba28617d901bd27216553",
        "syscall.numbers": "7c509911e21d267fb27eb7158d56f8e94d780f79cf0d9876e23e12cb41a3f4b3",
        "kernel.randstruct.v3": "45ddd177df156bb124f4af8c37222784f833ccc644c8d2195c6da538b4f279f2",
        "kernel.errno": "79cc15c842c07a15d19916fa9a5d3faec6e038a2341f4149cf79b84ff40de419",
        "kernel.proc_schema": "4d5ee069ad299dcbe12063e40b2731fd8cfd5a59b23763a30c91db3b0614b60e",
        "elf.osabi": "d0a90e5e9619e4df9db7a412f4299d2a10e3a1b002c2e46d4174418e98c7aee6",
    }
    for label, want in expected.items():
        got = derive(label, seed=seed)
        if got != want:
            raise AssertionError(
                f"seed-lib self-test FAILED for {label}\n"
                f"  expected: {want}\n  got:      {got}")


def _usage() -> int:
    sys.stderr.write(
        "usage: seed-lib.py derive <label>\n"
        "       seed-lib.py selftest\n"
        f"  labels: {', '.join(sorted(KNOWN_LABELS))}\n"
    )
    return 2


def main(argv: list[str]) -> int:
    if len(argv) < 2:
        return _usage()
    cmd = argv[1]
    if cmd == "derive":
        if len(argv) != 3:
            return _usage()
        try:
            sys.stdout.write(derive(argv[2]) + "\n")
        except ValueError as e:
            sys.stderr.write(f"error: {e}\n")
            return 1
        return 0
    if cmd == "selftest":
        _selftest()
        sys.stdout.write("seed-lib selftest: PASS\n")
        return 0
    return _usage()


# Always run the self-test on import, so any downstream module that
# `from seed_lib import derive` gets a guaranteed-good library or a
# loud failure. Cost: one HMAC. The label check + vector match are
# the only invariants that have to hold.
_selftest()


if __name__ == "__main__":
    sys.exit(main(sys.argv))
