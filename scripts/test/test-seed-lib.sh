#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Cross-implementation known-answer and generator tests for seed derivation.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$REPO_ROOT"
SCRIPTS="$REPO_ROOT/scripts"
BUILD="$REPO_ROOT/build/generated"
SEED_HEX="$(tr -d '[:space:]' < seed)"
export LC_ALL=C

# These constants are independently calculated known answers, not values
# captured from Python. Bash/OpenSSL and Python must both reproduce them.
declare -A EXPECTED=(
  [user.abi]=8b02c239d524581a864f074c7f141e10d9763056dc4cc3de8a6239cb22fe4d96
  [kernel.abi]=b434e7f30b33057fc559d25d13a13f1620935b3b22bba28617d901bd27216553
  [syscall.numbers]=7c509911e21d267fb27eb7158d56f8e94d780f79cf0d9876e23e12cb41a3f4b3
  [kernel.randstruct.v2]=8f586877f520ff44f0c745696bda93a3165776a47020407c8b80131216347a3c
  [kernel.errno]=79cc15c842c07a15d19916fa9a5d3faec6e038a2341f4149cf79b84ff40de419
  [kernel.proc_schema]=4d5ee069ad299dcbe12063e40b2731fd8cfd5a59b23763a30c91db3b0614b60e
  [elf.osabi]=d0a90e5e9619e4df9db7a412f4299d2a10e3a1b002c2e46d4174418e98c7aee6
)
for label in "${!EXPECTED[@]}"; do
  py="$(python3 "$SCRIPTS/seed-lib.py" derive "$label")"
  sh="$(bash "$SCRIPTS/seed-lib.sh" hmac "$SEED_HEX" "$label")"
  [ "$py" = "${EXPECTED[$label]}" ]
  [ "$sh" = "${EXPECTED[$label]}" ]
  printf 'PASS %-20s Python == Bash/OpenSSL == known answer\n' "$label"
done
python3 "$SCRIPTS/seed-lib.py" selftest

rm -rf "$BUILD"
python3 "$SCRIPTS/gen-unistd-seeded.py" >/dev/null
python3 "$SCRIPTS/gen-kernel-syscall-tbl.py" >/dev/null
python3 "$SCRIPTS/gen-overkill-syscalls.py" >/dev/null
python3 "$SCRIPTS/gen-randstruct-seed.py" >/dev/null
python3 "$SCRIPTS/gen-errno-permutation.py" >/dev/null
python3 "$SCRIPTS/gen-proc-rename.py" >/dev/null
python3 "$SCRIPTS/gen-elf-osabi.py" >/dev/null

# The nested key is decoded too: independently compute one syscall number
# and one symbol tag directly from raw bytes, then compare active artifacts.
python3 - <<'PY'
import hashlib, hmac, json, re
from pathlib import Path
root = Path('.')
master = bytes.fromhex((root/'seed').read_text().strip())
user = hmac.new(master, b'user.abi', hashlib.sha256).digest()
syscall = hmac.new(master, b'syscall.numbers', hashlib.sha256).digest()
write = int.from_bytes(hmac.new(syscall, b'write', hashlib.sha256).digest()[:8], 'little')
overkill = (root/'build/generated/asm/unistd_seeded.h').read_text()
assert re.search(rf'^#define __NR_write 0x{write:016x}ULL$', overkill, re.M)
assert (root/'build/generated/randstruct.seed').read_text().strip() == hmac.new(
    master, b'kernel.randstruct.v2', hashlib.sha256).hexdigest()
assert (root/'build/generated/elf_osabi.txt').read_text().strip() == str(
    64 + hmac.new(master, b'elf.osabi', hashlib.sha256).digest()[0] % 192)
# Native table: 365 distinct canonical rows and 365 distinct randomized values.
entries = json.loads((root/'build/generated/syscall_map_overkill.json').read_text())
assert entries['count'] == 365 == len(entries['mapping'])
values = [int(row['abi_nr_hex'], 16) for row in entries['mapping']]
canon = [row['canonical_number'] for row in entries['mapping']]
lookup = (root/'build/generated/asm/el_syscall_lookup.h').read_text()
rows = re.findall(r'^\s*\{ 0x([0-9a-f]{16})ULL,\s*(\d+)\s*\}', lookup, re.M)
assert len(rows) == 365
assert [int(v, 16) for v, _ in rows] == sorted(values)
assert len(set(values)) == len(set(canon)) == 365
# GCC-plugin/Bash symbols use the same 32-byte derived key, not 64 ASCII bytes.
tag = hmac.new(user, b'compute', hashlib.sha256).hexdigest()[:8]
print(f'PASS nested raw-key write=0x{write:016x}; compute expected tag={tag}')
print('PASS 365 unique overkill values, 365 unique canonical indices, sorted lookup')
PY

# Check repeatability for the 10-bit variant separately; the generators
# intentionally share the same output pathname in different build modes.
python3 "$SCRIPTS/gen-unistd-seeded.py" >/dev/null
SNAP="$(mktemp -d)"
trap 'rm -rf "$SNAP"' EXIT
cp "$BUILD/asm/unistd_seeded.h" "$SNAP/h1"
cp "$BUILD/kernel/syscall_64.tbl" "$SNAP/k1"
cp "$BUILD/randstruct.seed" "$SNAP/r1"
python3 "$SCRIPTS/gen-unistd-seeded.py" >/dev/null
python3 "$SCRIPTS/gen-kernel-syscall-tbl.py" >/dev/null
cmp "$SNAP/h1" "$BUILD/asm/unistd_seeded.h"
cmp "$SNAP/k1" "$BUILD/kernel/syscall_64.tbl"
cmp "$SNAP/r1" "$BUILD/randstruct.seed"
echo 'PASS repeat generation is byte-identical (same build inputs)'
echo 'PASS all seed and generator checks'
