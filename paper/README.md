# Paper: Encrypted Linux

*Encrypted Linux: Per-Build ABI Scrambling as a Binding-Denial
Mechanism* — Archishmat Gore, Encrypted Execution, December 2026.

Status: Published Dec 19, 2026 on Zenodo,
DOI [10.5281/zenodo.25435266](https://doi.org/10.5281/zenodo.25435266)
(v1; v2 planned with bare-metal A/B benchmarks).
License for the paper: CC BY 4.0.
Companion preprints: Evasive Linux,
DOI 10.5281/zenodo.25402888 (concept DOI, latest version);
gadget entropy (EnVisen), DOI 10.5281/zenodo.25428398.

Revision after v1 (not yet on Zenodo; needs a new version of
10.5281/zenodo.25435266): §"Beyond binary bindings: interpreted
layers" now describes the PHP reference implementation as it is on
`main` (PHP 8.5, per-container dialects by default, opt-in open-tag
scrambling with a honey trap) and Encrypted WordPress as on its
`main` (WordPress 7.2 on php8.5-apache, current CI claims), adds a paragraph on why PHP (a
near-textbook lex/yacc interpreter), how its layers map onto this
paper's, and future work on per-site JavaScript scrambling in a
Chrome fork; the Evasive Linux citation uses its concept DOI. The
compiled PDF grows from 11 to 12 pages.

Contents:
- `main.tex`, `refs.bib` — paper source (12 pp.)
- `experiments/` — archived December 2026 bind-failure matrix and
  overhead runs: artifact sources (`hello.c`, `shim.c`, `rop.c`,
  `scraper.c`, `bench.c`) and raw QEMU logs for the stock,
  overkill, and v3 targets rebuilt from this repository
  (Linux 6.6.30, musl 1.2.5, BusyBox 1.36.1, QEMU TCG). These logs are
  historical external-to-CI artifacts, not reproductions of revisions after
  raw-key HMAC alignment and loader/suppression fixes. Current tests and
  generated reproduction manifests are authoritative for current code; no
  result is inferred merely because a historical log has the same test name.

Build: `pdflatex main.tex && biber main && pdflatex main.tex &&
pdflatex main.tex`.
