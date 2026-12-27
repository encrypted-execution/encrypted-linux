# DEMO-EVIDENCE.md

> **Historical, external-to-current-CI, and unreproduced archive.** These
> captured commands, numbers, and logs predate current raw-key HMAC
> alignment, dynamic-loader closure, syscall-suppression handling, and
> strict CI assertions. They were not rerun at that head and are not
> reproduction claims for it. Current source describes the required checks;
> a successful run attached to the same source revision is separately needed
> before claiming that those checks passed. Baseline run status is recorded
> in `../paper/README.md`; archived check counts or numeric examples cannot
> override failed or skipped current checks.
>
> Current interpretation corrections:
> - syscall generation requires 365 distinct sorted full-64-bit values and
>   raw 32-byte HMAC keys at both master and nested layers;
> - `nr == -1` suppression precedes lookup, with `open`/`openat`
>   seccomp/ptrace tests that require intended status and no denied file side
>   effect; classic seccomp exposes only the low 32 bits of the custom value;
> - loader identity is checked before every intended dynamic-object map,
>   direct-loader/`dlopen`/preload negatives have exact stamped positives,
>   unstamped preload failure is fatal, and the byte is readable metadata,
>   not authorization;
> - stock-host exit 0 fails even without a success marker, missing loader or
>   file evidence is invalid, and vanilla controls must actually execute the
>   same outsiders with expected output and exit 0;
> - register permutation, function/data symbol mangling, and the entry bridge
>   are separate demonstrations, not all active in the v2/v3 demo images.

Captured historical output from an older end-to-end demo: kernel + musl +
compiler experiments + bundled in-VM toolchain derived from a master seed,
with then-observed stock-host and different-seed failures. Treat everything
below as that archive unless a paragraph explicitly identifies a current
source-path correction.

PoC seed (deterministic, public, in `./seed`):
`7f3da98edf5ba694c25fd3405776c0414f3815d448cbca81cae75b9213006392`

## What's in the stack (defenses, each seed-derived)

1. **64-bit overkill syscall numbers** — HMAC-SHA256 derived, kernel
   binary-searches a sorted dispatch table.
2. **`CONFIG_RANDSTRUCT_FULL`** — Fisher-Yates struct-field
   randomization via the upstream GCC plugin. Same master seed,
   different HMAC label.
3. **musl libc** — uses overkill syscalls in both C macros and
   hand-patched x86_64 asm (movabsq for 64-bit immediates).
4. **GCC arg-register permutation** (Phase 1) — patched
   `gcc/config/i386/i386.cc` reads from a generated header.
5. **Symbol mangling** — `printf` becomes `printf__abi_<8hex>`; bash
   post-pass and GCC plugin agree on function and exported-variable names,
   not on byte-identical whole objects. Both reject known 32-bit-tag and
   full-destination collisions per object/translation unit.
6. **ELF entry bridge** — musl's `_start` patched to pass argc in the
   permuted arg0 register (the kernel→userspace handoff that's
   fixed by Linux ELF spec).
7. **In-VM toolchain** — Alpine's gcc binary loaded via our overkill
   musl as the system dynamic loader. Compiles new programs that also
   use overkill syscalls.

## Reproduce

```
make test-image                           # build encrypted-linux-test image
bash scripts/build-image.sh               # build kernel + musl + busybox + hello
bash scripts/rebuild-image-userland.sh    # patch musl hardcoded syscalls
bash scripts/assemble-initramfs.sh        # assemble rootfs.cpio.gz
gtimeout 60 qemu-system-x86_64 -m 4G \
    -kernel build/image/bzImage \
    -initrd build/image/rootfs.cpio.gz \
    -append "console=ttyS0 panic=5 el_demo=auto" \
    -nographic -no-reboot -accel tcg
```

## Step 1 — Permuted syscall numbers are baked into `hello`

```
$ objdump -d build/image/hello | \
    awk '/syscall$/{print prev; print} {prev=$0}' | \
    grep -E "mov[lq]?\s+\\\$0x[0-9a-f]+, %[er]?ax"

  4017e8: b8 d7 03 00 00    movl  $0x3d7, %eax    # 983 = exit_group (permuted from 231)
  40185e: b8 49 01 00 00    movl  $0x149, %eax    # 329 = arch_prctl (permuted from 158)
```

Two of the seven hardcoded-in-asm syscalls musl uses. Both have been
rewritten via `scripts/patch-musl-syscalls.py` to use the seed-permuted
numbers from `build/generated/asm/unistd_seeded.h`. Stock Linux has no
syscall 983, and 329 maps to `pkey_alloc`, not `arch_prctl`.

## Step 2 — Inside the encrypted-linux VM: hello runs successfully

```
$ gtimeout 60 qemu-system-x86_64 -m 4G \
    -kernel build/image/bzImage \
    -initrd build/image/rootfs.cpio.gz \
    -append "console=ttyS0 panic=5 el_demo=auto" \
    -nographic -no-reboot -accel tcg

...
Run /init as init process

=============================================================
  encrypted-linux PoC v0
  PERMUTED syscall numbers in kernel + musl
=============================================================

[el_demo=auto] auto-running /bin/hello...
hello from inside encrypted-linux!
[el_demo=auto] /bin/hello exited with rc=0
[el_demo=auto] /bin/hello details:
  Size: 16712     Blocks: 40         IO Block: 4096   regular file
Modify: 2026-05-11 23:00:27.146542913 +0000
[el_demo=auto] running 'uname -r' as a 2nd syscall test:
Linux (none) 6.6.30 #1 Mon May 11 22:09:37 UTC 2026 x86_64 GNU/Linux
[el_demo=auto] PASS - VM reached userspace and ran hello
[el_demo=auto] halting
reboot: System halted
```

Both kernel and userspace use the permuted syscall_64.tbl, so they
agree. `hello` calls `write(1, ...)` via musl's syscall stub. The
stub issues syscall **639** (permuted `write`). The kernel's
permuted dispatch table at slot 639 → `sys_write`. The write
succeeds, the string is printed, hello returns 0.

## Step 3 — Outside the VM (stock ubuntu:24.04): hello segfaults

```
$ docker run --rm --platform linux/amd64 \
    -v $PWD/build/image:/w:ro ubuntu:24.04 \
    sh -c 'echo running...; /w/hello; echo exit=$?'

running...
Segmentation fault
exit=139
```

Exit 139 = 128 + SIGSEGV. Stock Linux has no syscall 983 (or 329 in
the asm-hardcoded path), so the binary either fails -ENOSYS deep in
musl's init or gets back garbage that musl interprets as fatal. Either
way: **the binary does not run on a stock host.**

On Apple Silicon with Docker Desktop using Rosetta translation, the
failure mode varies — Rosetta sometimes prints
`rosetta error: Unimplemented syscall number 418` (our permuted
`set_tid_address`) and exits 133, sometimes silently hangs or
segfaults. All of these are correct: the binary is not portable to
non-encrypted-linux systems.

## Step 4 — Cross-VM (two seeds) failure mode

A SECOND encrypted-linux image was built with a different master
seed (`scripts/build-second-seed.sh`). Different seed → different
permuted syscall numbers in kernel + musl. Same source code, same
build pipeline, mutually incompatible binaries.

### 4a — Seed-B's own hello on seed-B's kernel (works)

```
$ gtimeout 30 qemu-system-x86_64 -m 4G \
    -kernel build/image-seedB/bzImage \
    -initrd build/image-seedB/rootfs.cpio.gz \
    -append "console=ttyS0 panic=2 rdinit=/bin/hello" \
    -nographic -no-reboot -accel tcg

Run /bin/hello as init process
hello from inside encrypted-linux (seed B)!
Kernel panic - not syncing: Attempted to kill init! exitcode=0x00000000
```

(The kernel panic at the end is normal — `/bin/hello` ran as PID 1
and exited cleanly with rc=0; the kernel doesn't allow init to exit
under any circumstances, so it panics with exitcode 0x00000000.)

### 4b — Seed-A's hello on seed-B's kernel (fails)

The seed-B initramfs bundles seed-A's hello at `/bin/hello-seedA`
specifically to demo cross-VM incompatibility.

```
$ gtimeout 30 qemu-system-x86_64 -m 4G \
    -kernel build/image-seedB/bzImage \
    -initrd build/image-seedB/rootfs.cpio.gz \
    -append "console=ttyS0 panic=2 rdinit=/bin/hello-seedA" \
    -nographic -no-reboot -accel tcg

Run /bin/hello-seedA as init process
traps: hello-seedA[1] general protection fault ip:4017de sp:7fff... error:0
Kernel panic - not syncing: Attempted to kill init! exitcode=0x0000000b
```

`exitcode=0x0000000b` = 11 = SIGSEGV. The trap address `ip:4017de` is
the unreachable `hlt` instruction in musl's static_init_tls — musl
hit that path because an early syscall returned garbage (seed-B kernel
doesn't recognize seed-A's permuted numbers).

### Syscall mapping comparison

```
syscall      seed-A      seed-B
read         853         797
write        639         13
arch_prctl   329         140
exit_group   983         525
```

Two different cryptographic permutations of the same 365 canonical
syscalls. A binary from one is gibberish to the other.

## Step 5 — Phase 1 (symbol mangling) failure mode

Separate from the syscall failure: a dynamically-linked binary built
with the encrypted-linux toolchain references mangled symbol names
(`printf__abi_15e2ce22`) that don't exist in stock libc.

That demo lives in `scripts/scramble-mangle-test/test.sh` and
`test-plugin.sh`. Run via `make demo-mangle` and `make demo-plugin`.
Expected: 5 PASS for the post-pass mangling + 12 PASS for the GCC
plugin. Both paths produce the same mangled output by design.

## Step 6 — Randstruct (kernel struct-layout randomization)

`CONFIG_RANDSTRUCT_FULL=y` is enabled in the overkill kernel using
a seed derived from our master:

```
HMAC-SHA256(raw 32-byte ./seed key, "kernel.randstruct.v3") =
  45ddd177df156bb124f4af8c37222784f833ccc644c8d2195c6da538b4f279f2
```

The full 64-hex seed is installed at Linux 6.6.30's
`scripts/basic/randstruct.seed` **after cleaning, configuration, and
`make prepare`**. Preparation can generate its own random input, so installing
only after `make mrproper` was insufficient. The unversioned
`kernel.randstruct` seed produced an early-startup triple fault locally; v2
booted the earlier definitions but not both seccomp-capable variants. v3 is
used because both current full-randstruct images boot correctly. The builders
also invalidate x86 `asm-offsets.s` and its generated header after
`make prepare`, preventing stale pre-seed offsets in early assembly. Current
checks compare the retained input and embedded
`scripts/gcc-plugins/randomize_layout_seed.h`, require byte-identical
`kernel/fork.o` and x86 `asm-offsets.s`/header rebuilds, and rely on the
subsequent QEMU/closure gate. Current verification is:

```
bash scripts/verify-randstruct.sh --no-boot  # artifact evidence only
bash scripts/verify-randstruct.sh           # artifacts + strict protected/vanilla closure
```

Required positive markers are `RANDSTRUCT_EMBEDDED_SEED: PASS`,
`RANDSTRUCT_CONFIG: PASS`, and `RANDSTRUCT_LAYOUT_REPRODUCIBLE: PASS`. The script
fails on missing/current-mismatched artifacts rather than searching an optional
historical build log. Issuing those commands is not itself a claim of a local run.

## Step 7 — In-VM compile (NEW)

The overkill rootfs (`build/overkill/rootfs-gcc.cpio.gz`, 70 MB)
bundles Alpine's gcc + binutils + libgcc + libstdc++ + all transitive
.so deps. Our overkill musl is installed as the system dynamic
loader at `/lib/ld-musl-x86_64.so.1`. When gcc starts inside the VM,
the kernel maps the ELF, the loader runs (our musl), it resolves
gcc's libc symbols against our overkill libc.so, and every syscall
from gcc/cc1/as/ld uses our scrambled numbers.

```
[step 2] compile /src/hello.c inside VM:
  $ gcc /src/hello.c -o /tmp/myhello
  compile OK

[step 3] run the in-VM-compiled binary:
compiled INSIDE the encrypted-linux VM!
  -> exit 0
```

The current wrapper also stamps dynamic `-shared` outputs and executables.
Every dependency it maps must carry the same OSABI; the binary's link mode can
be inspected from the build artifact rather than inferred from this old log.

## Summary

| Test | Native overkill VM | Stock ubuntu:24.04 | Different-seed VM |
|---|---|---|---|
| `/bin/hello` (static, scrambled musl, overkill syscalls) | **works** | **segfault, exit 139** | **#GP fault** |
| Dynamic binary referencing `printf__abi_<hex>` | resolves via scrambled libc | `undefined symbol: printf__abi_<hex>` | symbol mismatch |
| Compile new program inside VM with bundled gcc | **compiles + runs** | n/a | n/a |
| Resulting in-VM-compiled binary | works | (same syscall failure path) | (same) |
| Kernel struct layouts (randstruct full) | per-build randomized | (vmlinux info-leaks needed to reconstruct) | different |

All defenses together: scrambling at the kernel struct layer, at the
kernel syscall layer, at the libc layer (syscalls + ABI), at the
toolchain layer (symbol mangling + register permutation), and at the
entry-bridge between kernel-ABI and userspace-ABI. Every layer is
seed-derived from the same `./seed` file via distinct HMAC labels.

## Asciicast

A complete asciinema recording of the end-to-end demo is at
`docs/demo.cast`. Replay with:
```
asciinema play docs/demo.cast
```

## Overkill: 64-bit syscall cardinality

The default 10-bit slot scheme (1024 slots, 365 valid) has been
extended with a 64-bit overkill mode. The current derivation is
`little_endian_u64(HMAC-SHA256(SYSCALL_SEED, name)[:8])`, where
`SYSCALL_SEED = HMAC-SHA256(raw32(seed), "syscall.numbers")` is itself decoded
to raw 32 bytes. Current tests require 365 unique sorted values out of 2⁶⁴;
a uniformly random blind guess hits one with probability 365/2⁶⁴ (about
2 × 10⁻¹⁷). This is binding diversity, not syscall authentication: artifact
readers can recover the mapping.

### Mechanism

Kernel side: a patched `arch/x86/entry/common.c` does

```c
u64 abi_nr = regs->orig_ax;        // full 64-bit
int idx = el_syscall_lookup(nr);   // binary search O(log N)
if (idx >= 0) sys_call_table[idx](regs);
```

The current `el_syscall_lookup_table` is a sorted-by-`abi_nr` table of
`(u64, u16)` pairs generated per-build. The archived snippet omits the
current `nr == -1` early return, which must precede lookup so seccomp and
ptrace suppression do not dispatch or become an outer `ENOSYS` fallback.
No cryptographic authentication is implicit in possession of an HMAC-derived
public artifact value.

### Userspace evidence

```
$ objdump -d build/overkill/hello | grep -B1 syscall | head
  4017bf: movabsq $0x60eba2b82b18a275, %rax   # write
  4018a8: movabsq $0x19a2218628084941, %rax   # arch_prctl
  ...
```

Compare to the 10-bit slot version (`movl $0x3d7, %eax` for
exit_group=983).

### Cross-host / cross-scheme failure matrix

| Binary                       | Native overkill VM | Stock ubuntu | 10-bit-slot VM |
|------------------------------|--------------------|--------------|----------------|
| Overkill hello (64-bit)      | works              | segfault     | #GP fault      |
| 10-bit slot hello            | #GP fault          | segfault     | works          |

Two encrypted-linux schemes built from the same source code, same
build seed, just different syscall-number widths — and they're
mutually incompatible by design.

### Run the demo

```
bash scripts/run-overkill-demo.sh
```

### Build it

```
bash scripts/build-overkill-image.sh             # ~10 min
bash scripts/assemble-overkill-initramfs.sh
```
