#!/usr/bin/env python3
"""Static pin audits; Docker/CI supplies the corresponding byte verification."""
import json
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[2]
manifest = json.loads((ROOT/'docs/reproduction-inputs.json').read_text())
texts = {str(p.relative_to(ROOT)): p.read_text() for p in ROOT.glob('docker/Dockerfile*')}
texts['scripts/build-static-musl-binutils.sh'] = (ROOT/'scripts/build-static-musl-binutils.sh').read_text()
for filename, sha in {
    'linux-6.6.30.tar.xz': manifest['source_archives']['linux-6.6.30.tar.xz']['sha256'],
    'musl-1.2.5.tar.gz': manifest['source_archives']['musl-1.2.5.tar.gz']['sha256'],
    'busybox-1.36.1.tar.bz2': manifest['source_archives']['busybox-1.36.1.tar.bz2']['sha256'],
    'gcc-14.2.0.tar.xz': manifest['source_archives']['gcc-14.2.0.tar.xz']['sha256'],
}.items():
    assert any(sha in text for text in texts.values()), f'missing archive pin {filename}'
assert manifest['source_archives']['binutils-2.42.tar.xz']['sha256'] in texts['scripts/build-static-musl-binutils.sh']
for path, text in texts.items():
    for line in text.splitlines():
        if line.startswith('FROM '):
            assert '@sha256:' in line, f'unpinned base {path}: {line}'
        stripped = line.lstrip()
        assert not (stripped.startswith('RUN ') and 'download_prerequisites' in stripped), path

for path in ROOT.glob('.github/workflows/*.yml'):
    for line in path.read_text().splitlines():
        if 'uses:' not in line:
            continue
        assert re.search(r'uses:\s+\S+@[0-9a-f]{40}\s+#\s+v\d+\.', line), f'unpinned action {path}: {line}'
    assert re.search(r'^permissions:\s*\n\s+contents:\s+read\s*$', path.read_text(), re.M), path
for path in ROOT.glob('scripts/*.sh'):
    text = path.read_text()
    for ref in re.findall(r'(?:ubuntu:24\.04|alpine:3\.20)(?!@sha256:)', text):
        raise AssertionError(f'unpinned runtime base reference in {path}: {ref}')
print('PASS source pins, registry digests, action full-SHA refs, contents:read')
