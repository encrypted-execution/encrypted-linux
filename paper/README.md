# Paper: Encrypted Linux

*Encrypted Linux: Per-Build ABI Scrambling as a Binding-Denial
Mechanism* — Archishmat Gore (unaffiliated; ORCID
0009-0002-4098-4377), December 2026. Encrypted Execution is the
project name, not an affiliation.

## Publication status

Published v1: Dec 19, 2026 on Zenodo, DOI
[10.5281/zenodo.25435266](https://doi.org/10.5281/zenodo.25435266)
(concept DOI 10.5281/zenodo.25435265).
License for the paper: CC BY 4.0.

This working-tree revision is draft version 2.0, revised Dec 27, 2026,
prepared as a new version of v1 (IsNewVersionOf the v1 DOI above). It
is **not yet published on Zenodo and has no new DOI**; the author
publishes it himself. It updates the paper against implementation PR #14 and the follow-up
build-integrity PR #16, whose final head is
`e2923263f81471a33e95b69f3b2eab2f8ea39e06`, merged into `main` as
`5863800ca0ebf1941ce1b7e09a91bb3b9a74f914`. A subsequent publication would be
a new version of the existing Zenodo record, not a claim that this source
revision has already been deposited.

Companion preprints: Evasive Linux, DOI
[10.5281/zenodo.25402888](https://doi.org/10.5281/zenodo.25402888)
(concept DOI, latest version); gadget entropy (EnVisen), DOI
[10.5281/zenodo.25428398](https://doi.org/10.5281/zenodo.25428398).

## What this revision corrects

- Distinguishes mechanisms active in the v2/v3 demo images (four in
  v2, six in v3, counting kernel dispatch and musl stubs separately)
  from the separate register-permutation, symbol-mangling, and
  entry-bridge demonstrations, which are unit demos only and not
  shipped. The latter are not evidence of a completed whole-system
  ABI transformation. The dynamic-loader identity gate is scoped to
  v2; v3 has no dynamic loader.
- Corrects the errno count to 131 distinct values over 133 names
  (`EWOULDBLOCK`=`EAGAIN`, `EDEADLOCK`=`EDEADLK`; 41 and 58
  unassigned), so the permutation space is 131!, not 133!; discloses
  365 kernel syscall entries against musl 1.2.5's 363 stub defines;
  and corrects the historical TCG syscall-loop overhead range to
  20.2–52.3% (arithmetic on the stated medians).
- Marks the author unaffiliated (Encrypted Execution is the project,
  not an affiliation) and adds the draft-v2 version/DOI note.
- Documents exactly 365 distinct full-64-bit syscall values and sorted
  lookup, raw 32-byte HMAC keys and all active labels, and upstream
  `nr == -1` suppression before lookup. Seccomp/ptrace tests cover both
  musl `open` and `openat`, require the expected result and no denied
  filesystem side effect, and acknowledge classic seccomp's low-32-bit
  syscall-number view rather than claiming full-width collision-free filters.
- Describes the current v2 dynamic-loader invariant (v3 has no
  dynamic loader): complete-header and identity validation before
  every musl object map; direct-loader,
  dependency, `dlopen`, and fatal `LD_PRELOAD` paths; stamping of the
  intended `ET_EXEC`/`ET_DYN` closure and in-VM executable/shared
  outputs; and exact stamped dynamic positives alongside unstamped
  negatives and vanilla controls.
- Treats `EI_OSABI` only as a readable 192-value marker, not a
  signature, secret, or authorization mechanism. In particular, v2's
  stock-GCC compatibility path intentionally runs an exactly
  re-stamped dynamic musl program; static/raw outsiders still have to
  match the scrambled syscall ABI.
- Records exported-variable name parity and conservative duplicate
  32-bit-tag/full-destination collision checks in both manglers. The
  registry is per object/translation unit, not a global cross-link
  uniqueness proof.
- Corrects the randstruct sequence: clean/configure/`make prepare`,
  then install `scripts/basic/randstruct.seed` and invalidate its embedded
  header plus x86 `asm-offsets.s` and generated `asm-offsets.h`. The overkill
  build compares same-seed `kernel/fork.o` and both offset outputs. The active
  independently derived label is `kernel.randstruct.v3`; v2 did not boot both
  seccomp-capable variants, so deterministic input alone is not accepted as
  boot evidence. The merged-main stale-offset failure is documented rather
  than hidden by the earlier green PR run.
- Separates current CI test **requirements** from historical,
  external-to-current-CI and unreproduced cross-host, coverage-matrix,
  ROP, size, and timing observations. No new measurements were inferred
  from archived logs.
- States the remaining ABI limits explicitly: varargs, aggregate
  passing/return, floating-point/vector behavior, C++, handwritten or
  inline assembly, mixed-toolchain boundaries, broad package coverage,
  attack cost, and native overhead are not established.
- Explains that builds download pinned inputs over the network while
  VM selftests have no network configuration, service, telemetry
  channel, or hidden runtime-download dependency.

## Evidence provenance and baseline CI status

The authoritative current test path is `.github/workflows/ci.yml` plus
`scripts/test-closure.sh`, `scripts/test/test-seed-lib.sh`,
`scripts/test/test-source-patches.py`, and the mangling/GCC demo tests.
A test's presence is not substituted for a passing run attached to the
same revision.

Implementation PR #14's final run
[52050043686](https://github.com/encrypted-execution/encrypted-linux/actions/runs/52050043686)
(at the final head named above) passed all four required jobs: unit demos,
the GCC backend, overkill, and v3. The protected/vanilla closure checks
completed successfully in both image jobs; overkill also passed the
prebuilt and in-VM-compiled 8/8 selftests and dynamic-loader controls.
The subsequent merged-main run
[52052048470](https://github.com/encrypted-execution/encrypted-linux/actions/runs/52052048470)
failed at the overkill boot and exposed stale pre-seed `TASK_threadsp`
constants. Follow-up PR #16's run
[52061966388](https://github.com/encrypted-execution/encrypted-linux/actions/runs/52061966388),
at its final head, added explicit offset invalidation/reproducibility evidence
and again passed all four required jobs. Earlier runs remain development
history; the older archived logs neither repair nor replace them. This
documentation revision has its own attached checks. The repaired main run
[52063927742](https://github.com/encrypted-execution/encrypted-linux/actions/runs/52063927742)
also passed all four required jobs, including every overkill and v3 QEMU gate,
before this documentation update was allowed to merge.

Historical material is retained in two places:

- `experiments/` contains the December 2026 artifact sources
  (`hello.c`, `shim.c`, `rop.c`, `scraper.c`, `bench.c`) and raw
  `qemu-stock.log`, `qemu-overkill.log`, and `qemu-v3.log`. The
  cross-host matrix, five-artifact matrix, ROP observation, TCG
  medians, and size comparisons quoted in `main.tex` are summaries of
  these archived runs. They are **external to the current CI run and
  unreproduced at the current head**, not freshly measured results.
- `../docs/DEMO-EVIDENCE.md` and `../docs/demo.cast` are older terminal
  captures. Their old slot numbers, errno/procfs names, exact exit
  codes, loader behavior, and byte counts must not be treated as
  current known answers or current controls.

## Reproduction inputs and their limits

`../docs/reproduction-inputs.json` records source archive hashes,
vendored input hashes, registry index digests, and action commit SHAs.
Byte checks are implemented at the actual consumers:

- Linux, musl, and BusyBox: `../docker/Dockerfile.image-build`;
- GCC: `../docker/Dockerfile.gcc-build`,
  `../docker/Dockerfile.gcc-amd64`, and
  `../docker/Dockerfile.gcc-static-musl`;
- binutils: `../scripts/build-static-musl-binutils.sh`;
- static pin/consumer audits: `../scripts/test/test-supply-chain.py`.

The `wget` stages check downloaded archive bytes with `sha256sum -c`.
There is no unchecked `download_prerequisites` fallback, and APK/APT
package signature verification remains enabled. Use
`../scripts/write-reproduction-manifest.py` only on actual artifacts;
it refuses missing/empty requested files and records selected hashes,
the source head, and dirty-tree status. Repeat generators, the embedded
randstruct header, and same-seed `fork.o` are targeted evidence—not a
claim of complete-image byte reproducibility across environments.

## Contents and build

- `main.tex`, `refs.bib` — paper source and bibliography;
- `experiments/` — historical sources and raw logs described above.

No PDF or LaTeX build product is tracked in this directory. The source
build is:

```sh
pdflatex main.tex
biber main
pdflatex main.tex
pdflatex main.tex
```

Equivalently, `latexmk -pdf main.tex` can drive the sequence. Validation
for a revision should report unresolved references/citations and LaTeX
warnings separately from implementation CI outcomes.
