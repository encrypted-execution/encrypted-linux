# Paper: Encrypted Linux

*Encrypted Linux: Per-Build ABI Scrambling as a Binding-Denial
Mechanism* — Archishmat Gore, Encrypted Execution, December 2026.

Status: preprint packet ready; not yet uploaded to Zenodo.
The author publishes it himself; DOI to be added here once live.
License for the paper: CC BY 4.0 (author's established choice).
Companion preprints: Evasive Linux,
DOI 10.5281/zenodo.25402889; gadget entropy (EnVisen),
DOI 10.5281/zenodo.25428398.

Contents:
- `main.tex`, `refs.bib` — paper source (7 pp.)
- `experiments/` — December 2026 bind-failure matrix and
  overhead runs: artifact sources (`hello.c`, `shim.c`, `rop.c`,
  `scraper.c`, `bench.c`) and raw QEMU logs for the stock,
  overkill, and v3 targets rebuilt from this repository
  (Linux 6.6.30, musl 1.2.5, BusyBox 1.36.1, QEMU TCG).

Build: `pdflatex main.tex && biber main && pdflatex main.tex &&
pdflatex main.tex`.
