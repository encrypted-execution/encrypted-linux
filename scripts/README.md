# scripts/

Current build and verification helpers. The small `gen-*.py` programs are local
and deterministic; **the build as a whole is not a no-network hermetic build**.
Docker stages download pinned source archives and signed distro packages during
CI/host builds. The shipped musl VM images themselves contain no networking
configuration or network demo dependency. Runtime selftests operate on local
filesystem, tracing, seccomp, and dynamic-loader behavior.

## Entry points by area

| Area | Current scripts |
|---|---|
| Seed derivation | `seed-lib.sh`, `seed-lib.py` / `seed_lib.py`; `gen-overkill-syscalls.py`, `gen-unistd-seeded.py`, `gen-kernel-syscall-tbl.py`, `gen-randstruct-seed.py`, `gen-errno-permutation.py`, `gen-proc-rename.py`, `gen-elf-osabi.py`, `gen-gcc-arg-perm.py` |
| Source integration | `apply-kernel-overkill.py`, `apply-v3-kernel-patches.py`, `patch-musl-overkill.py`, `patch-musl-loader-closure.py`, `patch-musl-syscalls.py`, `patch-musl-crt-arch.py`, `patch-musl-errno.py`, `stamp-elf-osabi.py`, `stamp-elf-osabi-tree.py` |
| Image/toolchain builds | `build-image.sh`, `build-overkill-image.sh`, `build-overkill-musl-shared.sh`, `build-v3-image.sh`, `build-scramble-gcc.sh`, `build-static-musl-gcc.sh`, `build-static-musl-binutils.sh`, `extract-alpine-toolchain.sh`, `assemble-*.sh`, `rebuild-*.sh` |
| Runtime verification | `test-closure.sh`, `test-cross-host-failure.sh`, `verify-randstruct.sh`, `run-*-demo.sh` |
| Mangling | `scramble-mangle.sh` and `scramble-mangle-test/{test.sh,test-plugin.sh}` |
| Unit/fast checks | `test/test-seed-lib.sh`, `test/test-source-patches.py` |
| Reproduction evidence | `write-reproduction-manifest.py`, `verify-randstruct.sh --no-boot` |

This is descriptive inventory, not a claim that every historical build script
is on the active CI path. `.github/workflows/ci.yml` is authoritative for the
required per-PR path; `.github/workflows/overkill.yml` additionally runs the
weekly/manual full toolchain path. `Makefile` lists the supported local targets.

## Tests and guarantees

- `test/test-seed-lib.sh` verifies Python vs Bash/OpenSSL known answers,
  nested raw 32-byte HMAC keys, deterministic generator repeats, and all 365
  distinct sorted overkill mappings. The GCC-plugin tests independently consume
  the same derivation in C++ and check matching function **and variable** names.
- `test/test-source-patches.py` checks fail-closed/partial-source handling and
  the syscall-suppression structure without claiming a boot.
- `test-closure.sh` is the strict QEMU integration test. It requires an
  eight-check protected selftest, direct/static/raw outsider rejection,
  direct-loader/`dlopen`/preload rejection for the dynamic image, exact stamped
  positive equivalents, and execution of the negative binaries on a vanilla
  control. Seccomp and ptrace tests require nonzero/correct semantics plus the
  absence of denied filesystem side effects.
- `verify-randstruct.sh` checks current `scripts/basic/randstruct.seed`
  provenance, the embedded `randomize_layout_seed.h`, effective config, and
  byte-identical `kernel/fork.o` plus x86 `asm-offsets.s`/generated header
  rebuilds. By default it then invokes strict closure; `--no-boot` verifies
  only the saved build evidence.

There is no `verify-determinism.sh` and no claim of automatic whole-image
reproducibility across environments. CI performs targeted regeneration and
same-seed object/offset checks, not `diff -r` across two networked distributions.
A `.note.encrypted-linux` generator/checker likewise does not exist: the active
ELF identity mechanism is `EI_OSABI` at both `binfmt_elf` and musl's object
mapping path.

## Seed contract and target scope

`seed` is exactly 64 hex characters. All HMAC keys, including layered
sub-seeds, are raw 32-byte decoded values; active labels are documented in
`../SEED.md`. Scripts run on the build/CI host. Generated headers, tables,
permutations, and stamps are embedded in artifacts. The target does not read
this repository's seed at runtime.
