#!/usr/bin/env bash
# Verify current Linux 6.6.30 randstruct evidence and, by default, run the
# strict protected/vanilla closure test against the corresponding full image.
set -euo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${REPO_ROOT}"
BOOT=1
if [ "${1:-}" = "--no-boot" ]; then BOOT=0; elif [ $# -ne 0 ]; then
    echo "usage: $0 [--no-boot]" >&2; exit 2
fi

E=build/overkill/randstruct
for f in build/generated/randstruct.seed \
         "$E/randstruct.seed" "$E/kernel.config" \
         "$E/randomize_layout_seed.h" \
         "$E/kernel-fork.first.o" "$E/kernel-fork.second.o" \
         "$E/asm-offsets.first.s" "$E/asm-offsets.second.s" \
         "$E/asm-offsets.first.h" "$E/asm-offsets.second.h"; do
    test -s "$f" || { echo "missing current randstruct artifact: $f" >&2; exit 1; }
done

python3 - "$E" <<'PY'
import hashlib
import re
import sys
from pathlib import Path
root = Path('build')
e = Path(sys.argv[1])
master_derived = (root/'generated/randstruct.seed').read_text(encoding='ascii')
installed = (e/'randstruct.seed').read_text(encoding='ascii')
assert master_derived == installed
assert re.fullmatch(r'[0-9a-f]{64}\n', installed)
config = (e/'kernel.config').read_text()
for required in ('CONFIG_GCC_PLUGINS=y', 'CONFIG_GCC_PLUGIN_RANDSTRUCT=y',
                 'CONFIG_RANDSTRUCT_FULL=y'):
    assert required in config.splitlines(), f'missing {required}'
assert 'CONFIG_RANDSTRUCT_NONE=y' not in config.splitlines()
header = (e/'randomize_layout_seed.h').read_text()
assert f'const char *randstruct_seed = "{installed.strip()}";' in header
first = (e/'kernel-fork.first.o').read_bytes()
second = (e/'kernel-fork.second.o').read_bytes()
assert first == second, 'same-seed kernel/fork.o rebuild differs'
assert first[:4] == b'\x7fELF', 'reproduction artifact is not an ELF object'
for extension in ('s', 'h'):
    first_offsets = (e/f'asm-offsets.first.{extension}').read_bytes()
    second_offsets = (e/f'asm-offsets.second.{extension}').read_bytes()
    assert first_offsets == second_offsets, f'same-seed asm-offsets.{extension} rebuild differs'
assert re.search(rb'^#define TASK_threadsp\s+\d+', first_offsets, re.M), 'TASK_threadsp missing from generated offsets'
print('RANDSTRUCT_EMBEDDED_SEED: PASS (scripts/basic input == randomize_layout_seed.h)')
print(f'RANDSTRUCT_CONFIG: PASS (FULL; kernel.config sha256={hashlib.sha256(config.encode()).hexdigest()})')
print(f'RANDSTRUCT_LAYOUT_REPRODUCIBLE: PASS (kernel/fork.o + x86 asm-offsets; fork sha256={hashlib.sha256(first).hexdigest()})')
PY

if [ "$BOOT" = 1 ]; then
    for f in build/overkill/bzImage build/overkill/rootfs-gcc.cpio.gz \
             build/overkill/sysroot/usr/bin/musl-gcc; do
        test -e "$f" || { echo "missing strict-closure input: $f" >&2; exit 1; }
    done
    bash scripts/test-closure.sh \
        --kernel build/overkill/bzImage \
        --initrd build/overkill/rootfs-gcc.cpio.gz \
        --sysroot build/overkill/sysroot \
        --stamp --in-vm-gcc \
        --marker "hello from encrypted-linux OVERKILL"
fi
