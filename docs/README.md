# docs/

User-facing and publication-support documentation. The repository root
`README.md`, `STATE.md`, and `SEED.md` are the entry points for current
build behavior and the exact seed contract; `.github/workflows/ci.yml`
is authoritative for required CI checks and its run attached to a source
revision is authoritative for their outcome.

## Current files

| File | Purpose | Evidence status |
|---|---|---|
| `reproduction-inputs.json` | Declared archive/base/action/input hashes and referrals to the scripts/Dockerfiles that verify or audit them | Current declarations; selected-artifact evidence only, not whole-image reproducibility |
| `DEMO-EVIDENCE.md` | Older terminal transcript and numeric examples, with corrections pointing to current verification paths | Historical, external to current CI, and not reproduced at the current head |
| `demo.cast` | Asciinema recording of the older PoC demo | Historical capture, not a current-CI result |
| `IN-VM-GCC-PATH.md` | Retained design history; final section describes the bundled Alpine GCC plus scrambled-musl approach | Historical narrative except for its explicitly current ending |
| `README.md` | This inventory and evidence-key | Current documentation |

The paper source and its publication/provenance notes are in
`../paper/main.tex` and `../paper/README.md`. Raw matrix, ROP, and TCG
microbenchmark artifacts are in `../paper/experiments/`; they are
external to the current CI run and unreproduced at the current revision.
Research dossiers under `../research/` are design history unless a dated
current addendum says otherwise, not substitutes for executable checks.

## Reading current claims

- **Current implementation/CI contract:** what the source patches and
  test assertions require. A passing check attached to the same source
  revision is needed to claim a successful current run.
- **Current unit demo:** register permutation and function/data symbol
  mangling are narrow demonstrations, not active v2/v3 image layers and
  not whole-system C/C++ ABI coverage.
- **Historical/external/unreproduced:** captured logs, matrices, exact
  exit codes, ROP outcomes, timings, sizes, and named generated values
  from older builds. They remain useful artifacts but do not establish
  current behavior.

The active `EI_OSABI` byte is a readable build marker, not a signature
or authorization mechanism. Dynamic musl checks it before every object
mapping, including direct-loader, `dlopen`, and fatal preload paths;
exact stamped dynamic positives and vanilla controls are therefore
essential to interpreting negatives. Static/raw outsiders must still
fail after re-stamping on the independently scrambled syscall ABI.

Build stages download and hash-check source archives and retain normal
APK/APT signature verification. The build is not network-hermetic. The
shipped VM selftests use local filesystem, seccomp/ptrace, and loader
behavior and require no network service, telemetry, or hidden runtime
download channel.

Previously proposed `using-encrypted-linux.md`, `threat-model.md`,
`security-claims.md`, and `architecture.svg` documents have not been
created; their earlier inventory rows should not be mistaken for links
to existing files.
