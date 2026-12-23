# Paper: Encrypted Linux

*Encrypted Linux: Per-Build ABI Scrambling as a Binding-Denial
Mechanism* — Archishmat Gore, Encrypted Execution, December 2026.

Status: Published Dec 19, 2026 on Zenodo,
DOI [10.5281/zenodo.25435266](https://doi.org/10.5281/zenodo.25435266)
(v1; v2 planned with bare-metal A/B benchmarks).
License for the paper: CC BY 4.0.
Companion preprints: Evasive Linux,
DOI 10.5281/zenodo.25402888; gadget entropy (EnVisen),
DOI 10.5281/zenodo.25428398.

Contents:
- `main.tex`, `refs.bib` — paper source (12 pp.)
- `experiments/` — December 2026 bind-failure matrix and
  overhead runs: artifact sources (`hello.c`, `shim.c`, `rop.c`,
  `scraper.c`, `bench.c`) and raw QEMU logs for the stock,
  overkill, and v3 targets rebuilt from this repository
  (Linux 6.6.30, musl 1.2.5, BusyBox 1.36.1, QEMU TCG).

Build: `pdflatex main.tex && biber main && pdflatex main.tex &&
pdflatex main.tex`.
