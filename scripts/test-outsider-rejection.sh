#!/usr/bin/env bash
#
# scripts/test-outsider-rejection.sh — prove the headline claim:
#
#     "Programs built outside the closure cannot execute on the target."
#
# Builds two ordinary programs with STOCK Alpine gcc (i.e. outside the
# scrambled toolchain), injects them into an encrypted-linux initramfs,
# boots it in QEMU, and asserts that:
#
#   1. the in-closure marker string (e.g. the image's own /bin/hello)
#      DOES appear — the image boots and its own binaries run, and
#   2. neither outsider binary manages to print its message.
#
# The outsiders are:
#   outsider-static  static musl binary, canonical syscall numbers
#   outsider-dyn     dynamic musl binary, PT_INTERP=/lib/ld-musl-x86_64.so.1
#                    (on an image that ships the scrambled musl as the
#                    system loader, this binary picks up scrambled syscalls
#                    for free — only a per-build exec gate such as the v3
#                    EI_OSABI check stops it)
#
# Usage:
#   bash scripts/test-outsider-rejection.sh <bzImage> <initrd.cpio.gz> <in-closure-marker> [log]
#
# Example:
#   bash scripts/test-outsider-rejection.sh build/v3/bzImage \
#       build/v3/rootfs.cpio.gz "hello from encrypted-linux V3"
#
# Requires: docker (linux/amd64 emulation OK), qemu-system-x86_64,
# timeout or gtimeout.
#
# License: Apache-2.0

set -euo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${REPO_ROOT}"

KERNEL=${1:?usage: $0 <bzImage> <initrd.cpio.gz> <in-closure-marker> [log]}
INITRD=${2:?missing initrd}
MARKER=${3:?missing in-closure marker string}
LOG=${4:-build/outsider-test.log}

TIMEOUT_BIN=$(command -v timeout || command -v gtimeout || true)
[ -n "${TIMEOUT_BIN}" ] || { echo "need timeout or gtimeout"; exit 1; }
test -f "${KERNEL}" || { echo "missing ${KERNEL}"; exit 1; }
test -f "${INITRD}" || { echo "missing ${INITRD}"; exit 1; }

WORK=build/outsider-test
rm -rf "${WORK}"; mkdir -p "${WORK}"
cp "${INITRD}" "${WORK}/in.cpio.gz"

cat > "${WORK}/outsider.c" <<'EOF'
#include <stdio.h>
int main(void) {
    printf("OUTSIDER RAN: stock-gcc binary executed on the target\n");
    return 0;
}
EOF

# Insert the audit block right after init mounts /proc, so it runs
# before the image's own demo powers the VM off.
cat > "${WORK}/audit-block.sh" <<'EOF'
echo '=== OUTSIDER-TEST BEGIN ==='
echo '[outsider] /bin/outsider-dyn:'
/bin/busybox timeout 10 /bin/outsider-dyn; echo "  -> exit $?"
echo '[outsider] /bin/outsider-static:'
/bin/busybox timeout 10 /bin/outsider-static; echo "  -> exit $?"
echo '=== OUTSIDER-TEST END ==='
EOF

docker run --rm --platform linux/amd64 \
    -v "${REPO_ROOT}/${WORK}":/w alpine:3.20 sh -euc '
        apk add -q gcc musl-dev cpio >/dev/null
        gcc -O2         /w/outsider.c -o /w/outsider-dyn
        gcc -O2 -static /w/outsider.c -o /w/outsider-static
        rm -rf /r; mkdir /r; cd /r
        gzip -dc /w/in.cpio.gz | cpio -id 2>/dev/null
        cp /w/outsider-dyn /w/outsider-static bin/
        chmod 0755 bin/outsider-dyn bin/outsider-static
        awk -v blk=/w/audit-block.sh "
            { print }
            /mount -t proc/ && !done { while ((getline l < blk) > 0) print l; done = 1 }
        " init > init.new
        grep -q OUTSIDER-TEST init.new || { echo "could not find a mount -t proc line in /init"; exit 1; }
        mv init.new init; chmod 0755 init
        find . -print0 | cpio --null -o --format=newc 2>/dev/null | gzip -6 > /w/out.cpio.gz
    '

echo "Booting ${KERNEL} with outsider binaries injected (TCG, may take a few minutes)..."
mkdir -p "$(dirname "${LOG}")"
set +e
"${TIMEOUT_BIN}" 300 qemu-system-x86_64 -m 2G \
    -kernel "${KERNEL}" \
    -initrd "${WORK}/out.cpio.gz" \
    -append "console=ttyS0 panic=5 loglevel=3 el_demo=auto" \
    -nographic -no-reboot -accel tcg > "${LOG}" 2>&1
set -e
LC_ALL=C tr -d '\r' < "${LOG}" | LC_ALL=C sed -n '/OUTSIDER-TEST BEGIN/,/OUTSIDER-TEST END/p'

fail=0
if ! LC_ALL=C grep -aq "OUTSIDER-TEST END" "${LOG}"; then
    echo "FAIL: outsider test block never completed (boot failure?)"; fail=1
fi
if ! LC_ALL=C grep -aqF "${MARKER}" "${LOG}"; then
    echo "FAIL: in-closure marker '${MARKER}' missing — the image's own binary did not run"; fail=1
fi
if LC_ALL=C grep -aq "OUTSIDER RAN" "${LOG}"; then
    echo "FAIL: a binary built OUTSIDE the closure executed on the target:"
    LC_ALL=C grep -a -B1 "OUTSIDER RAN" "${LOG}"
    fail=1
fi
if [ "${fail}" -ne 0 ]; then
    echo "--- tail of ${LOG} ---"; LC_ALL=C tail -40 "${LOG}"
    exit 1
fi
echo "PASS: in-closure binary ran; both stock-gcc outsiders were refused."
