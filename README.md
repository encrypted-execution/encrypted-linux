# encrypted-linux

[![CI](https://github.com/encrypted-execution/encrypted-linux/actions/workflows/ci.yml/badge.svg)](https://github.com/encrypted-execution/encrypted-linux/actions/workflows/ci.yml)
[![Overkill build](https://github.com/encrypted-execution/encrypted-linux/actions/workflows/overkill.yml/badge.svg)](https://github.com/encrypted-execution/encrypted-linux/actions/workflows/overkill.yml)
[![License: Apache-2.0](https://img.shields.io/badge/License-Apache_2.0-blue.svg)](LICENSE)

A bootable x86_64 Linux where the kernel's syscall numbers, struct
layouts and ELF exec gate are derived per-build from a single master
seed, and the v3 image additionally derives errno values and the
`/proc` schema. On both bootable images (v3 and the v2 in-VM-gcc
image), programs built outside the closure are refused by the kernel
before they run. Counting kernel syscall dispatch and the musl stubs
separately, v3 has six active mechanisms and v2 four; the
argument-register, symbol-mangling and ELF-entry-bridge work below is
unit-demo only and is not shipped in either image.

Instantiation of the [Encrypted Execution](https://www.encrypted-execution.com)
thesis (Gore 2025) at the `<compiler-codegen-backend, ISA>` layer — the
extreme case the paper itself names (whitepaper p. 10, item 4).

## Start here: the v3 image (strongest, CI-verified)

v3 layers every defense that is wired into a bootable image (six
active mechanisms): 64-bit seed-derived kernel syscall numbers, the
matching musl syscall stubs, `CONFIG_RANDSTRUCT_FULL`, errno
permutation, `/proc/[pid]/status` field renames, and a per-build
`EI_OSABI` gate in `binfmt_elf` that rejects any ELF not stamped by
this build. v3 has no dynamic loader; the loader identity check
described below is v2-only. Needs Docker and `qemu-system-x86_64`
(on macOS use `gtimeout` from coreutils in place of `timeout`):

```
$ docker build -t encrypted-linux-image-build -f docker/Dockerfile.image-build .
$ bash scripts/build-v3-image.sh             # ~11 min on an M-series Mac; ~15 min amd64
$ timeout 120 qemu-system-x86_64 -m 4G \
      -kernel build/v3/bzImage \
      -initrd build/v3/rootfs.cpio.gz \
      -append "console=ttyS0 panic=5 loglevel=3 el_demo=auto" \
      -nographic -no-reboot -accel tcg
```

Sample boot output:

```
[v3] /bin/hello (stamped OSABI):
hello from encrypted-linux V3 (overkill + errno + OSABI + /proc)!
errno after open(/nonexistent): 88
  (canonical ENOENT=2; if you see something else, errno is permuted)
  -> exit 0

[v3] /bin/hello-stock-osabi (canonical OSABI=0):
/bin/hello-stock-osabi: line 1: ELF: not found            # kernel ENOEXEC
  -> exit 2

[v3] /proc/self/status (renamed fields):
Raths246:    1312 kB                                       # was VmPeak
Jubjub098:   1312 kB                                       # was VmSize
Zibble023:    516 kB                                       # was VmRSS
```

Then prove it yourself. `scripts/test-closure.sh` runs two tests, each
with a control that shows it can fail:

- **Success test** — an in-closure selftest built with this build's
  scrambled musl does a file write/read round trip, `stat`, `errno`,
  `mmap`, `fork`/`wait` and a pipe; every output line is checked, plus a
  checksum computed independently on the host.
- **Negative test** — programs built with **stock** Alpine gcc (dynamic,
  static, and a libc-free raw-syscall "shellcode" payload) must not run.
  On v3 the static and raw payloads are also re-stamped with the
  target's OSABI byte, as an attacker who read it off disk would; they
  must still fail on syscall numbers alone.
  A refusal that rests on a missing file (no loader, exit 127) is
  counted as a failure, not a pass.
- **Control** — the same binaries and test block on a **vanilla** Alpine
  6.6 kernel: every outsider must print `OUTSIDER RAN` and exit 0, and
  the *same* negative and success assertions are re-run on that log and
  must both FAIL — proof that neither test passes trivially.

```
$ bash scripts/test-closure.sh --kernel build/v3/bzImage \
      --initrd build/v3/rootfs.cpio.gz --sysroot build/v3/sysroot \
      --stamp --marker "hello from encrypted-linux V3"
== booting SCRAMBLED target build/v3/bzImage
[closure] selftest:
selftest file-roundtrip: ok
selftest stat-size: ok
selftest errno-ENOENT: ok
selftest mmap: ok
selftest fork-wait: ok
selftest pipe: ok
selftest fnv1a=fabcf9c3
SELFTEST PASS 8/8
  -> selftest exit 0
[closure] outsider-dyn:
timeout: can't execute '/bin/outsider-dyn': Exec format error
[closure] outsider-static:
timeout: can't execute '/bin/outsider-static': Exec format error
[closure] outsider-raw:
timeout: can't execute '/bin/outsider-raw': Exec format error
[closure] outsider-static-stamped:
Segmentation fault
[closure] outsider-raw-stamped:
Terminated                                  # ENOSYS forever, killed at 10 s
== target: success test PASS
== target: negative test PASS (outsider-dyn outsider-static outsider-raw outsider-static-stamped outsider-raw-stamped refused)
== booting VANILLA control (stock kernel, stock busybox + musl loader, same binaries, same block)
[closure] selftest:
Segmentation fault
== control: outsider-dyn printed 'OUTSIDER RAN: dyn' and exited 0
== control: outsider-static printed 'OUTSIDER RAN: static' and exited 0
== control: outsider-raw printed 'OUTSIDER RAN: raw' and exited 0
== control: outsider-static-stamped printed 'OUTSIDER RAN: static' and exited 0
== control: outsider-raw-stamped printed 'OUTSIDER RAN: raw' and exited 0
== control: negative test correctly FAILS on the unprotected boot
== control: success test correctly FAILS on the unprotected boot
RESULT: PASS
```

CI (`v3-image` job, on every push and PR) runs exactly this, after
asserting the image's own demo: the stamped hello runs, the unstamped
stock hello is refused, ENOENT is not 2, and the `/proc` field names are
renamed. The `overkill-image` job runs the same closure tests against
the v2 in-VM-gcc image (below).

## The v2 "overkill + in-VM gcc" image

The v2 image boots with Alpine's gcc bundled so you can compile inside
the VM, using the scrambled musl as the system dynamic loader. It has
the same per-build `EI_OSABI` identity as v3. Main executables are checked by
the kernel, **and every object handed to musl's `map_library()` is checked
before mapping**. That closes direct `ld-musl ... APP`, `DT_NEEDED`, `dlopen`,
and `LD_PRELOAD` paths. Rejected preloads are fatal (upstream musl otherwise
continues to main). Every intended in-closure `ET_EXEC` and `ET_DYN` object
(executables, PIEs, loader, shared libraries) is stamped by
`scripts/stamp-elf-osabi-tree.py`; the in-VM `ld` wrapper stamps executable and
`-shared` outputs. Stock applications and stock libraries dropped onto the
system are refused, while matching all-stamped equivalents work.

```
bash scripts/test-closure.sh --kernel build/overkill/bzImage \
    --initrd build/overkill/rootfs-gcc.cpio.gz --sysroot build/overkill/sysroot \
    --stamp --in-vm-gcc --marker "hello from encrypted-linux OVERKILL"
```

The current assertions require `SELFTEST PASS 8/8`, independent vanilla
counterfactuals, direct/static/raw failures, and intended `ENOEXEC` failures for
unstamped direct-loader, `dlopen`, and preload cases. Their byte-identical
stamped equivalents must run. The seccomp test requires `EACCES` and the ptrace
test requires syscall suppression; both additionally prove the denied file was
not created and that an allowed control open did create its file. These are CI
requirements, not a pasted claim of a local run for every revision.

Caveat specific to this image: because the in-VM toolchain is stock
Alpine gcc whose output is made runnable by the stamp, a stock
*dynamic* musl binary that an attacker re-stamps with the (readable)
OSABI byte is indistinguishable from an in-VM-compiled one and will run.
Static and raw-syscall payloads still fail on syscall numbers even when
re-stamped. v3 ships no dynamic loader, so it has no such path.

Build steps are under [Quick build](#quick-build-v2--in-vm-gcc). Boot:

```
timeout 180 qemu-system-x86_64 -m 4G \
    -kernel build/overkill/bzImage \
    -initrd build/overkill/rootfs-gcc.cpio.gz \
    -append "console=ttyS0 panic=5 loglevel=3 el_demo=auto" \
    -nographic -no-reboot -accel tcg
```

Unit-level demos (seed derivation, syscall renumbering, symbol
mangling post-pass and GCC plugin — 31 checks, a few minutes via Docker):

```
$ make test
```

## The full scrambling stack

Every defense layer is seed-derived from a single `./seed` file via
distinct HMAC-SHA256 labels. The **In image** column says where each
layer is actually applied today (verified by `objdump` of the shipped
`hello`: canonical `mov %rsp,%rdi` entry, no `__abi_` symbols):

| Layer | What it does | Seed label | Cardinality / mechanism | In image |
|---|---|---|---|---|
| **Kernel syscall dispatch** | Every syscall number is a 64-bit HMAC-derived value. Kernel binary-searches a sorted table to translate to canonical idx, then dispatches via `sys_call_table[]`. | `syscall.numbers` | **2⁶⁴** (1 in ~5×10¹⁶ chance per brute-force attempt) | v2, v3 |
| **Kernel struct layouts** | `CONFIG_RANDSTRUCT_FULL` — Fisher-Yates per struct via the upstream GCC plugin. Different field offsets per build. | `kernel.randstruct.v3` | 256-bit seed, per-struct shuffle; every layout also boot-tested | v2, v3 |
| **musl libc syscall numbers** | `bits/syscall.h.in` rewritten with 64-bit `__NR_*ULL` values; 7 hand-patched x86_64 asm files use `movabsq` for 64-bit immediates. | (uses kernel `syscall.numbers`) | 363 stub defines verified against the kernel's 365-entry table (two newer kernel names absent from musl 1.2.5's header) | v2, v3 |
| **GCC argument-register ABI** | `gcc/config/i386/i386.cc` patched to externalize `x86_64_int_parameter_registers[6]` to a seed-permuted header. First arg moves from `%rdi` to whatever the seed says. | `user.abi` + `x86_64.arg_regs` | 6! = 720 permutations | unit demo only (`make demo-gcc`) |
| **Symbol mangling** | External C functions and variables get `__abi_<8hex>` via GCC plugin OR objcopy post-pass. Stock callers cannot resolve scrambled definitions. | `user.abi` (per symbol) | 32-bit tag; duplicate tags/full destinations rejected per input | unit demo only (`make demo-mangle`, `demo-plugin`) |
| **ELF entry bridge** | musl's `_start` patched: `mov %rsp, %r<X>` where X is the seed's arg0 register. Bridges kernel→userspace canonical handoff to the scrambling-GCC's permuted C ABI. | (uses `user.abi`) | matches GCC | not in shipped images |
| **Errno permutation** (v3) | UAPI `asm-generic/errno{,-base}.h` and musl's `bits/errno.h` replaced with a Fisher-Yates permutation of POSIX errno values. POSIX guarantees names, not numbers. | `kernel.errno` | 131! permutations (`>10²²¹`): 133 names but 131 distinct values (`EWOULDBLOCK`=`EAGAIN`, `EDEADLOCK`=`EDEADLK`; 41 and 58 unassigned) | v3 |
| **ELF EI_OSABI gates** | Per-build byte in every in-closure ELF. `binfmt_elf` checks main executables (v2 and v3); in v2 only, musl also checks every dynamic object before mapping, including direct-loader, preload, and `dlopen` paths. v3 has no dynamic loader. | `elf.osabi` | 192 values; readable identity marker, not a signature | v2, v3 (loader check v2 only) |
| **/proc/[pid]/status field rename** (v3) | `fs/proc/task_mmu.c` literals replaced with per-field HMAC-derived names. Fingerprinting/privesc tooling that scrapes canonical `/proc` names breaks. | `kernel.proc_schema` | per-field seed-derived | v3 |

### What each defends against

- **Overkill syscalls** — attacker can't issue meaningful syscalls without the seed-derived numbers. 2⁶⁴ search space is cryptographically infeasible.
- **Randstruct** — attacker with a kernel write-where can't set `cred->uid = 0` because they don't know `uid`'s offset inside `struct cred`.
- **Symbol mangling** (unit demo only, not in the shipped images) — in that demo an attacker can't `LD_PRELOAD` a malicious `libc.so` with a `printf` override; the host binary doesn't reference `printf`, it references `printf__abi_<hex>`.
- **Register-ABI permutation** (unit demo only, not in the shipped images) — in a coherently compiled permuted closure, even if an attacker constructs a ROP chain inside the scrambled libc, the gadgets' calling convention would be wrong; `pop %rdi; ret` would no longer load arg0. The shipped v2/v3 images use the canonical calling convention.
- **Errno permutation** (v3) — exploit payloads that branch on errno values (e.g., `if (errno == EACCES) try_other_path()`) take the wrong branch; libc error-string tables look like garbage; CVE PoC scripts that grep for `ENOSYS` or `EPERM` in dmesg miss everything.
- **ELF EI_OSABI gates** (v2 + v3) — unstamped main executables fail at `exec` on both images; on v2, unstamped dynamic objects also fail in musl even when invoked through an already-stamped main program or direct loader, so stock-distro tools and shared payloads cannot bypass identity merely by avoiding `execve`. v3 has no dynamic loader and no such path.
- **/proc field rename** (v3) — process/memory-info-scraping tooling (privesc enumerators like `linpeas`, observability agents, fingerprinting scripts) sees an unknown schema and either errors out or reports zero/blank fields.

### What it doesn't defend against (honest framing)

- Not a confidentiality boundary. The seed is recoverable from any scrambled binary on disk by disassembling a few function prologues.
- Not a defense against logic bugs, data-only attacks, or compromise of the build farm.
- The `EI_OSABI` gate is one byte (192 possible values) and is readable from byte 7 of any binary on the target; it stops untargeted/stock binaries, not an attacker who can read the filesystem and re-stamp. Its strength is that a stamped outsider still has to get syscall numbers, errno values and struct layouts right.
- Not for cross-binary diversity — see [docs/IN-VM-GCC-PATH.md](docs/IN-VM-GCC-PATH.md) discussion of moving-target vs unique-target.

See [plan/03-risks-and-honest-limitations.md](plan/03-risks-and-honest-limitations.md) for the full threat model.

## Cross-host failure matrix

The same `hello` binary built inside the VM:

| Target | Result |
|---|---|
| **Native overkill VM** (same seed) | works — `hello from encrypted-linux ...` |
| **Stock ubuntu:24.04** | segfaults, exit 139 |
| **Different-seed overkill VM** | #GP fault, kernel panic exitcode 0x0b |
| **Old 10-bit-slot VM** | #GP fault — different scheme entirely |

Repository [`docs/DEMO-EVIDENCE.md`](docs/DEMO-EVIDENCE.md) has captured terminal output for each.

## Quick build (v2 + in-VM gcc)

Clean amd64 Linux host, ~30 min (for the stronger v3 image see
[Start here](#start-here-the-v3-image-strongest-ci-verified)).

```bash
git clone https://github.com/encrypted-execution/encrypted-linux
cd encrypted-linux

# Unit-level tests: post-pass mangling, GCC plugin, seed-lib determinism.
make test                                       # 31 checks, a few min

# Overkill syscalls + randstruct kernel/musl + bundled Alpine gcc image.
docker build -t encrypted-linux-image-build -f docker/Dockerfile.image-build .
bash scripts/build-overkill-image.sh            # ~15 min
bash scripts/build-overkill-musl-shared.sh      # ~2 min
bash scripts/extract-alpine-toolchain.sh        # ~2 min
bash scripts/assemble-overkill-gcc-initramfs.sh # ~1 min

# Boot and watch the auto-demo (boot, hello, in-VM compile, in-VM run).
timeout 180 qemu-system-x86_64 -m 4G \
    -kernel build/overkill/bzImage \
    -initrd build/overkill/rootfs-gcc.cpio.gz \
    -append "console=ttyS0 panic=5 loglevel=3 el_demo=auto" \
    -nographic -no-reboot -accel tcg

# Success + negative tests with a vanilla control (see above):
bash scripts/test-closure.sh --kernel build/overkill/bzImage \
    --initrd build/overkill/rootfs-gcc.cpio.gz --sysroot build/overkill/sysroot \
    --stamp --in-vm-gcc --marker "hello from encrypted-linux OVERKILL"
```

The target is x86_64 only. On arm64 hosts (M-series Macs) the builds run
under Docker's amd64 emulation and the VM boots under QEMU TCG; on a
14-core M-series Mac the v2 chain above took ~15 min and
`build-v3-image.sh` ~11 min. Use `gtimeout` (coreutils) for `timeout`.

## Part of a family

encrypted-linux is the ISA/ABI layer of a family of Encrypted Execution
implementations that apply one idea at different layers: change the
form that code must take, per deployment, so code written for the
canonical form does not run.

- [encrypted-execution/php](https://github.com/encrypted-execution/php#why-php-a-reference-implementation)
  is the reference implementation at the language level. PHP was chosen
  because the Zend engine is a near-textbook lex/yacc interpreter (re2c
  scanner, bison grammar), which makes every layer of the technique easy
  to show: lexical dialects, grammar/syntax changes, entry-point honey
  traps, per-container dialects and transformation of trusted code.
  Those layers map onto this repository's: syscall numbers and calling
  conventions (the vocabulary), the ELF `EI_OSABI` exec gate (the entry
  point), per-build seeds (the per-instance dialect), and the scrambled
  toolchain (the transformation of trusted code).
- This repository applies it at build time to the kernel/userspace ABI
  and the toolchain.
- [evasive-linux](https://github.com/encrypted-execution/evasive-linux)
  applies it to kernel code layout at runtime (continuous
  re-randomisation via livepatch, with honey traps).

Future work takes it to JavaScript: a Chrome fork in which every
website or JavaScript container runs its own scrambled dialect, aimed
at digital-sovereignty and embassy deployments and at closed-loop
systems such as point-of-sale terminals, banks, airline reservation
systems and ATMs.

## Repository layout

```
encrypted-linux/
├── README.md                    (this file)
├── STATE.md                     (live status)
├── LICENSE                      (Apache-2.0)
├── SEED.md                      (how the seed flows)
├── seed                         (master scrambling key, public)
├── plan/                        (5 plan documents — design, phases, risks, PoC, parallel tracks)
├── research/                    (7 dossiers — paper, scrambler, randstruct, GCC, distro, threat, Polyverse)
├── patches/                     (GCC plugin source + the v0 backend patch)
├── scripts/                     (build orchestrators, seed-derivation, kernel patchers, demo scripts)
├── docker/                      (build environment Dockerfiles)
├── docs/                        (DEMO-EVIDENCE, IN-VM-GCC-PATH, asciinema cast)
└── .github/workflows/           (CI: unit tests + full overkill build + boot smoke)
```

## Documentation entry points

**Why does this exist?**
1. [research/01-encrypted-execution-thesis.md](research/01-encrypted-execution-thesis.md) — the paper, summarized
2. [research/07-polyverse-polymorphic-linux.md](research/07-polyverse-polymorphic-linux.md) — what Polyverse shipped, what encrypted-linux extends (the calling-convention boundary they explicitly avoided)
3. [research/06-dynamic-linking-and-threat-model.md](research/06-dynamic-linking-and-threat-model.md) — honest threat model

**How does the stack work?**
1. [plan/00-design-principles.md](plan/00-design-principles.md) — 11 load-bearing decisions
2. [plan/03-risks-and-honest-limitations.md](plan/03-risks-and-honest-limitations.md) — what this is NOT
3. [docs/DEMO-EVIDENCE.md](docs/DEMO-EVIDENCE.md) — captured terminal output proving each defense

**How is it built?**
1. [plan/04-smallest-proof-of-concept.md](plan/04-smallest-proof-of-concept.md) — the smallest credible demo
2. [plan/05-parallel-tracks.md](plan/05-parallel-tracks.md) — dependency graph
3. [plan/01-phase1-userland-scrambling.md](plan/01-phase1-userland-scrambling.md) and [plan/02-phase2-kernel-scrambling.md](plan/02-phase2-kernel-scrambling.md) — milestones
4. [research/04-gcc-calling-convention-internals.md](research/04-gcc-calling-convention-internals.md) — what to touch in GCC

## Make targets

```
make help                                     # list targets
make test                                     # full unit demo (Tracks A + B)
make demo-mangle                              # post-compile mangler (Track A bash)
make demo-plugin                              # compile-time GCC plugin (Track A)
make demo-unistd                              # syscall renumbering + determinism (Track B)
make demo-gcc                                 # GCC arg-register permutation (Phase 1)
make test-image                               # rebuild the test Docker image
```

## License & patents

Apache-2.0. See `LICENSE`.

Patent posture:
- USPTO 10,733,303 (Polymorphic Code Translation Systems and Methods, Gore et al.) is publicly pledged to the public domain by the author.
- Polyverse's binary-scrambling patents (US 10,127,160 and US 2019/0371209) are covered by the Open Invention Network's Linux-system non-aggression cross-license. See [research/07 §9](research/07-polyverse-polymorphic-linux.md).
