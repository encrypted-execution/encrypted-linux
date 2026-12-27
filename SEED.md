# The `seed` file

The repository's `seed` contains 64 hexadecimal characters encoding a 32-byte
master scrambling key. It is intentionally public PoC material, not a runtime
secret or a confidentiality boundary.

## One HMAC convention, including layered derivations

Every implementation uses the **raw 32 bytes decoded from the 64-character hex
string** as HMAC key material. This applies both to the master key and whenever
a derived 64-hex sub-seed keys another HMAC. The 64 ASCII hex characters are
never used as an HMAC key. Labels are ASCII bytes without a newline:

- `USER_ABI_SEED = HMAC-SHA256(master, "user.abi")`
- `KERNEL_ABI_SEED = HMAC-SHA256(master, "kernel.abi")`
- `SYSCALL_SEED = HMAC-SHA256(master, "syscall.numbers")`
- `RANDSTRUCT_SEED = HMAC-SHA256(master, "kernel.randstruct.v3")`
- `ERRNO_SEED = HMAC-SHA256(master, "kernel.errno")`
- `PROC_SEED = HMAC-SHA256(master, "kernel.proc_schema")`
- `OSABI_DIGEST = HMAC-SHA256(master, "elf.osabi")`

For example, the syscall layer decodes `SYSCALL_SEED` back to 32 bytes before
computing `HMAC-SHA256(SYSCALL_SEED, syscall_name)`. The symbol-mangling layer
similarly decodes `USER_ABI_SEED` before deriving a symbol tag. Python,
Bash/OpenSSL, and C++/libcrypto share this contract. `scripts/test/test-seed-lib.sh`
checks independent known answers for all seven labels above and nested raw-key
use; the exported `compute` symbol has tag `15e2ce22` under the PoC seed, and the
active `EI_OSABI` value is `0x50` (80).

## Current ELF identity invariant

There is **no active `.note.encrypted-linux` implementation** and no PT_NOTE
identity check. Historical plan/research references to such a note are design
history only.

The active build identity is `e_ident[EI_OSABI]` (byte 7):

1. `binfmt_elf` checks the main executable at `exec` time.
2. Patched musl 1.2.5 checks the byte in `ldso/dynlink.c:map_library()` after a
   complete ELF header read and before **every** file-backed object mapping.
   This covers direct `/lib/ld-musl-x86_64.so.1 APP` invocation, dependencies,
   `dlopen()`, and `LD_PRELOAD`. Short, unreadable, malformed, or mismatched
   evidence fails through the loader's `ENOEXEC` path and emits the gate-specific
   `encrypted-linux: EI_OSABI identity refusal (ENOEXEC)` diagnostic. Upstream musl
   normally ignores failed preloads; this patch makes `LD_PRELOAD` load failure
   fatal instead, so the main program cannot run after an identity refusal.
3. In-closure `ET_EXEC` and **all intended `ET_DYN` objects** (PIE programs,
   the loader, and shared libraries) are stamped. In-VM linker output is also
   stamped, including `-shared` output; relocatable links are not.

This is only an 8-bit, readable build marker. Re-stamping an outsider is
explicitly tested and is not prevented; the independently scrambled syscall
ABI remains necessary. It is not a signature, provenance chain, or secret.

## What reproducibility means here

The generators are deterministic functions of the seed and their explicit
inputs. That does **not** make the proposition "same seed + same source =
byte-identical complete images" automatically true. Complete builds also depend
on the pinned toolchain/base images, package contents, paths, compiler and
build environment. Current evidence is deliberately narrower:

- repeat generator runs produce byte-identical maps/headers for identical
  inputs;
- known-answer tests bind active derived values to the decoded-key convention;
- the overkill kernel build requires byte-identical `kernel/fork.o`,
  `arch/x86/kernel/asm-offsets.s`, and `include/generated/asm-offsets.h`
  outputs after same-seed rebuilds and preserves both versions plus the
  embedded `randomize_layout_seed.h` for independent comparison;
- `scripts/write-reproduction-manifest.py` records available artifact hashes;
  it does not summarize unbuilt artifacts or claim whole-image reproducibility.

With the public reference master, the initial `kernel.randstruct` label produced
an early-startup triple fault in the x86_64 kernel. The `kernel.randstruct.v2`
alternative booted the earlier image definitions, but did not boot both variants
after seccomp filter support was enabled. Those labels remain historical known
answers, not approved current build inputs. The active `kernel.randstruct.v3`
alternative boots both current variants under full randstruct, and every image
must pass its QEMU/closure runtime gate; deterministic input alone is not proof
that a given random layout is valid. One merged-main build also exposed stale
pre-seed x86 assembly offsets despite matching retained seed/config artifacts.
Both builders therefore invalidate `arch/x86/kernel/asm-offsets.s` and
`include/generated/asm-offsets.h` together with the embedded randstruct header
after `make prepare`, before the seeded parallel build.

Archived December 2026 experiment logs predate raw-key alignment and are not
represented as reproductions of this revision. Seed alone is insufficient to
reproduce their binaries or their historical numeric examples.

## PoC seed and deployment

`7f3da98edf5ba694c25fd3405776c0414f3815d448cbca81cae75b9213006392`

The documented derivation is `printf 'encrypted-linux PoC seed v0' | shasum -a 256`.
Leave it unchanged for the public known-answer vectors. A deployment that wants
per-target binding diversity should use a distinct private seed and rebuild a
coherent closure. An attacker with both the seed and all build inputs can derive
the same maps; the mechanism is binding denial, not encryption of source or data.
