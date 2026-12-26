#!/usr/bin/env python3
"""Hash existing reproduction evidence; never invent or skip requested files.

This records a source revision and selected artifacts under one build
environment. It is not a claim that a seed alone reproduces complete images.
"""
from __future__ import annotations
import argparse
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parent.parent

def sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open('rb') as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b''):
            h.update(chunk)
    return h.hexdigest()

def main() -> int:
    p = argparse.ArgumentParser()
    p.add_argument('--output', required=True, type=Path)
    p.add_argument('--artifact', action='append', default=[], type=Path,
                   help='required artifact (repeatable; relative to repo root)')
    args = p.parse_args()
    if not args.artifact:
        p.error('at least one --artifact is required; no empty success manifest')
    head = subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=ROOT, text=True).strip()
    dirty = bool(subprocess.check_output(['git', 'status', '--porcelain'], cwd=ROOT, text=True).strip())
    artifacts = []
    for path in args.artifact:
        full = path if path.is_absolute() else ROOT / path
        if not full.is_file():
            p.error(f'required artifact is missing/not a file: {path}')
        if full.stat().st_size == 0:
            p.error(f'required artifact is empty: {path}')
        artifacts.append({'path': str(path), 'bytes': full.stat().st_size, 'sha256': sha256(full)})
    manifest = {
        'schema': 1,
        'scope': 'Selected artifacts in one build environment; not whole-image cross-environment reproducibility.',
        'source_head': head,
        'source_tree_had_uncommitted_changes': dirty,
        'generated_at_utc': datetime.now(timezone.utc).isoformat(),
        'seed_file_sha256': sha256(ROOT / 'seed'),
        'hmac_key_convention': 'raw 32-byte decoded hex for master and every layered sub-seed',
        'artifacts': artifacts,
    }
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(manifest, indent=2, sort_keys=True) + '\n')
    print(f'wrote {args.output} with {len(artifacts)} required artifact hashes')
    return 0

if __name__ == '__main__':
    sys.exit(main())
