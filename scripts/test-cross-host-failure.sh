#!/usr/bin/env bash
# Strict stock-host negative for the static build/image/hello artifact.
# The matching positive is the same binary's successful target boot performed
# by build-image/demo CI; an optional target log can bind the two checks here.
set -euo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${REPO_ROOT}"
HELLO="build/image/hello"
MARKER="hello from inside encrypted-linux"
TARGET_LOG=""
if [ "${1:-}" = "--target-log" ] && [ $# -eq 2 ]; then
    TARGET_LOG=$2
elif [ $# -ne 0 ]; then
    echo "usage: $0 [--target-log successful-target-boot.log]" >&2; exit 2
fi
test -f "$HELLO" || { echo "missing $HELLO; run scripts/build-image.sh first" >&2; exit 1; }
if [ -n "$TARGET_LOG" ]; then
    grep -aFq "$MARKER" "$TARGET_LOG" || {
        echo "positive control failed: same-binary target log lacks '$MARKER'" >&2; exit 1;
    }
fi

set +e
output="$(docker run --rm --platform linux/amd64 \
    -v "${REPO_ROOT}/build/image":/work:ro \
    ubuntu:24.04@sha256:541f4bc68ba6724c7bbf055e3f8e9fd1be134f690a5521a22e7904249ed82f09 \
    /work/hello 2>&1)"
rc=$?
set -e
printf 'stock-host exit=%d\n%s\n' "$rc" "$output"
if [ "$rc" -eq 0 ]; then
    echo "SECURITY REGRESSION: stock host exited 0 (regardless of output)" >&2
    exit 1
fi
if printf '%s' "$output" | grep -aFq "$MARKER"; then
    echo "SECURITY REGRESSION: stock host emitted the target success marker" >&2
    exit 1
fi
# The captured nonzero process status is direct refusal evidence even when a
# fatal signal produces no userspace text. Keep any diagnostic output for audit.
printf 'PASS stock host: nonzero exit (%d), success marker absent; same target binary positive required\n' "$rc"
