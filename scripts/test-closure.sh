#!/usr/bin/env bash
#
# scripts/test-closure.sh — the two tests that matter, each with a
# control that proves it can fail.
#
#   SUCCESS test   An in-closure program (built with this build's
#                  scrambled musl, OSABI-stamped if the image has the
#                  gate) does real work on the target — file write/read
#                  round trip, stat, errno, mmap, fork/wait, pipe — and
#                  its OUTPUT is checked line by line, including a
#                  checksum computed independently on the host.
#
#   NEGATIVE test  Programs built OUTSIDE the closure with stock Alpine
#                  gcc must not run on the target:
#                    outsider-dyn      ordinary dynamic musl program
#                    outsider-static   ordinary static program
#                    outsider-raw      shellcode-style: no libc, issues
#                                      canonical write/exit_group syscalls
#                  With --stamp (images with the v3 EI_OSABI gate) the
#                  static and raw outsiders are ALSO injected re-stamped
#                  with the target's OSABI byte — an attacker who read the
#                  byte off disk. Those must still fail, on syscall
#                  numbers alone.
#
#   CONTROL        The exact same binaries and the exact same test block
#                  are booted on a VANILLA target (stock Alpine linux-virt
#                  6.6 kernel + stock busybox + stock musl loader). There
#                  every outsider MUST print its message (so the negative
#                  test is not passing trivially) and the in-closure
#                  selftest MUST NOT pass (so the success test depends on
#                  the scrambled kernel, not just on the program).
#
# Usage:
#   bash scripts/test-closure.sh --kernel build/v3/bzImage \
#       --initrd build/v3/rootfs.cpio.gz --sysroot build/v3/sysroot \
#       --stamp --marker "hello from encrypted-linux V3"
#
# Options:
#   --kernel K     scrambled kernel (bzImage)
#   --initrd I     scrambled initramfs (gzip cpio with a /init that mounts /proc)
#   --sysroot S    scrambled musl sysroot (must contain usr/bin/musl-gcc)
#   --stamp        stamp in-closure binaries with this build's EI_OSABI and
#                  add OSABI-stamped outsiders
#   --marker M     string the image's own demo prints (asserted present)
#   --no-control   skip the vanilla control boot
#   --in-vm-gcc    the target bundles gcc: ALSO compile selftest.c INSIDE
#                  the VM with /usr/bin/gcc and require that binary's
#                  output to pass the same success assertion
#   --outsiders L  which stock outsiders to inject (default "dyn static raw").
#                  Only drop "dyn" when the target has no dynamic loader at
#                  all — a refusal that rests on a missing file is rejected.
#
# Env: IMAGE_BUILD_TAG (default encrypted-linux-image-build).
# Requires: docker, qemu-system-x86_64, timeout|gtimeout, python3.
#
# License: Apache-2.0

set -euo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${REPO_ROOT}"
export LC_ALL=C

KERNEL= INITRD= SYSROOT= STAMP=0 MARKER= CONTROL=1 BASE_OUTSIDERS="dyn static raw" IN_VM_GCC=0
while [ $# -gt 0 ]; do
    case "$1" in
        --kernel)  KERNEL=$2; shift 2;;
        --initrd)  INITRD=$2; shift 2;;
        --sysroot) SYSROOT=$2; shift 2;;
        --stamp)   STAMP=1; shift;;
        --marker)  MARKER=$2; shift 2;;
        --no-control) CONTROL=0; shift;;
        --outsiders) BASE_OUTSIDERS=$2; shift 2;;
        --in-vm-gcc) IN_VM_GCC=1; shift;;
        *) echo "unknown arg $1"; exit 2;;
    esac
done
[ -n "${KERNEL}" ] && [ -n "${INITRD}" ] && [ -n "${SYSROOT}" ] \
    || { echo "need --kernel, --initrd, --sysroot"; exit 2; }
for f in "${KERNEL}" "${INITRD}" "${SYSROOT}/usr/bin/musl-gcc"; do
    test -e "$f" || { echo "missing $f"; exit 1; }
done
IMAGE_BUILD_TAG=${IMAGE_BUILD_TAG:-encrypted-linux-image-build}
TIMEOUT_BIN=$(command -v timeout || command -v gtimeout || true)
[ -n "${TIMEOUT_BIN}" ] || { echo "need timeout or gtimeout"; exit 1; }

W=build/closure-test
rm -rf "${W}"; mkdir -p "${W}/bin"

# ── 1. Outsiders: stock Alpine gcc, outside the closure ────────────
cat > "${W}/outsider.c" <<'EOF'
#include <stdio.h>
#ifndef NAME
#define NAME "outsider"
#endif
int main(void) { printf("OUTSIDER RAN: %s\n", NAME); return 0; }
EOF
cat > "${W}/dlopen-main.c" <<'EOF'
#include <dlfcn.h>
#include <stdio.h>
int main(int argc, char **argv) {
    if (argc != 2) return 64;
    void *h = dlopen(argv[1], RTLD_NOW);
    if (!h) { printf("DLOPEN ERROR: %s\n", dlerror()); return 40; }
    const char *(*payload)(void) = (const char *(*)(void))dlsym(h, "payload_message");
    if (!payload) { printf("DLOPEN ERROR: missing payload_message\n"); return 41; }
    printf("DLOPEN RESULT: %s\n", payload());
    return 0;
}
EOF
cat > "${W}/payload.c" <<'EOF'
#ifndef PAYLOAD_MESSAGE
#define PAYLOAD_MESSAGE "missing-message"
#endif
const char *payload_message(void) { return PAYLOAD_MESSAGE; }
EOF
cat > "${W}/preload.c" <<'EOF'
#include <stdio.h>
#ifndef PRELOAD_MESSAGE
#define PRELOAD_MESSAGE "missing-message"
#endif
__attribute__((constructor)) static void announce(void) {
    printf("PRELOAD RAN: %s\n", PRELOAD_MESSAGE);
}
EOF
cat > "${W}/outsider-raw.c" <<'EOF'
/* Shellcode-style payload: no libc, canonical x86_64 syscall numbers. */
static const char m[] = "OUTSIDER RAN: raw\n";
void _start(void) {
    long r;
    __asm__ volatile ("syscall" : "=a"(r)
        : "a"(1L), "D"(1L), "S"(m), "d"(sizeof m - 1) : "rcx", "r11", "memory");
    for (;;) __asm__ volatile ("syscall" :: "a"(231L), "D"(0L) : "rcx", "r11");
}
EOF
# ── 2. In-closure selftest source ──────────────────────────────────
cat > "${W}/selftest.c" <<'EOF'
#include <stdio.h>
#include <string.h>
#include <errno.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <sys/syscall.h>
#include <sys/prctl.h>
#include <sys/ptrace.h>
#include <sys/user.h>
#include <linux/seccomp.h>
#include <linux/filter.h>
#include <stddef.h>
#include <signal.h>
static int pass, total;
#define CHECK(name, cond) do { total++; if (cond) { pass++; \
    printf("selftest %s: ok\n", name); } else \
    printf("selftest %s: FAIL errno=%d\n", name, errno); } while (0)

/* Runtime regression tests for do_syscall_x64's nr == -1 fast path.
 * Both tests prove an allowed open works first, then prove the denied or
 * suppressed open has no filesystem side effect (not merely a bad status). */
static int ptrace_suppression_test(void) {
    const char *allowed = "/tmp/ptrace-allowed";
    const char *blocked = "/tmp/ptrace-suppressed";
    unlink(allowed); unlink(blocked);
    int fd = open(allowed, O_CREAT | O_TRUNC | O_WRONLY, 0600);
    int allow_ok = fd >= 0 && write(fd, "allowed", 7) == 7;
    if (fd >= 0) close(fd);
    pid_t child = fork();
    if (child == 0) {
        if (ptrace(PTRACE_TRACEME, 0, 0, 0) < 0) _exit(90);
        raise(SIGSTOP);
        fd = open(blocked, O_CREAT | O_TRUNC | O_WRONLY, 0600);
        if (fd >= 0) { write(fd, "BAD", 3); close(fd); }
        _exit(0);
    }
    if (child < 0) return 0;
    int status = 0, entry = 1, suppressed = 0, exited = 0;
    if (waitpid(child, &status, 0) != child || !WIFSTOPPED(status)) return 0;
    if (ptrace(PTRACE_SETOPTIONS, child, 0, PTRACE_O_TRACESYSGOOD) < 0) return 0;
    if (ptrace(PTRACE_SYSCALL, child, 0, 0) < 0) return 0;
    while (waitpid(child, &status, 0) == child) {
        if (WIFEXITED(status) || WIFSIGNALED(status)) { exited = WIFEXITED(status) && WEXITSTATUS(status) == 0; break; }
        if (!WIFSTOPPED(status)) break;
        if (WSTOPSIG(status) == (SIGTRAP | 0x80)) {
            if (entry) {
                struct user_regs_struct regs;
                if (ptrace(PTRACE_GETREGS, child, 0, &regs) < 0) return 0;
                if (regs.orig_rax == (unsigned long long)__NR_openat ||
                    regs.orig_rax == (unsigned long long)__NR_open) {
                    if (ptrace(PTRACE_POKEUSER, child,
                            (void *)offsetof(struct user, regs.orig_rax), (void *)-1L) < 0)
                        return 0;
                    suppressed++;
                }
            }
            entry = !entry;
        }
        if (ptrace(PTRACE_SYSCALL, child, 0, 0) < 0) return 0;
    }
    struct stat st;
    return allow_ok && exited && suppressed == 1 && stat(blocked, &st) < 0 && errno == ENOENT;
}

static int seccomp_errno_test(void) {
    const char *allowed = "/tmp/seccomp-allowed";
    const char *blocked = "/tmp/seccomp-errno";
    unlink(allowed); unlink(blocked);
    int fd = open(allowed, O_CREAT | O_TRUNC | O_WRONLY, 0600);
    int allow_ok = fd >= 0 && write(fd, "allowed", 7) == 7;
    if (fd >= 0) close(fd);
    struct sock_filter insns[] = {
        BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, nr)),
        /* Classic seccomp only sees the LOW 32 bits of orig_ax. Compare both
         * legacy open and openat in that native 32-bit representation, never
         * the full 64-bit custom values. This fixture does not prove generic
         * full-width syscall identity or collision-free seccomp matching. */
        BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, (unsigned int)__NR_openat, 0, 1),
        BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ERRNO | EACCES),
        BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, (unsigned int)__NR_open, 0, 1),
        BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ERRNO | EACCES),
        BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ALLOW),
    };
    struct sock_fprog prog = { .len = (unsigned short)(sizeof insns / sizeof insns[0]), .filter = insns };
    if (prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0) < 0) return 0;
    if (prctl(PR_SET_SECCOMP, SECCOMP_MODE_FILTER, &prog) < 0) return 0;
    errno = 0;
    fd = open(blocked, O_CREAT | O_TRUNC | O_WRONLY, 0600);
    int denied = fd < 0 && errno == EACCES;
    if (fd >= 0) close(fd);
    struct stat st;
    return allow_ok && denied && stat(blocked, &st) < 0 && errno == ENOENT;
}

int main(void) {
    static const char msg[] = "encrypted-linux closure roundtrip 0123456789";
    char buf[128] = {0};
    int fd = open("/tmp/selftest.dat", O_CREAT | O_TRUNC | O_WRONLY, 0600);
    int w = fd >= 0 ? (int)write(fd, msg, sizeof msg) : -1;
    if (fd >= 0) close(fd);
    fd = open("/tmp/selftest.dat", O_RDONLY);
    int r = fd >= 0 ? (int)read(fd, buf, sizeof buf) : -1;
    if (fd >= 0) close(fd);
    CHECK("file-roundtrip", w == (int)sizeof msg && r == w && !memcmp(buf, msg, sizeof msg));
    struct stat st;
    CHECK("stat-size", stat("/tmp/selftest.dat", &st) == 0 && st.st_size == (off_t)sizeof msg);
    errno = 0;
    CHECK("errno-ENOENT", open("/nonexistent/x", O_RDONLY) < 0 && errno == ENOENT);
    char *p = mmap(0, 1 << 20, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    int okm = p != MAP_FAILED;
    if (okm) { for (int i = 0; i < (1 << 20); i += 4096) p[i] = (char)(i >> 12);
               okm = p[3 * 4096] == 3 && munmap(p, 1 << 20) == 0; }
    CHECK("mmap", okm);
    int s = 0; pid_t c = fork();
    if (c == 0) _exit(42);
    CHECK("fork-wait", c > 0 && waitpid(c, &s, 0) == c && WIFEXITED(s) && WEXITSTATUS(s) == 42);
    int pfd[2]; char pb[8] = {0};
    CHECK("pipe", pipe(pfd) == 0 && write(pfd[1], "pipe!", 5) == 5
                  && read(pfd[0], pb, 5) == 5 && !memcmp(pb, "pipe!", 5));
    CHECK("ptrace-suppression", ptrace_suppression_test());
    CHECK("seccomp-errno", seccomp_errno_test());
    unsigned h = 2166136261u;
    for (size_t i = 0; i < sizeof msg; i++) { h ^= (unsigned char)buf[i]; h *= 16777619u; }
    printf("selftest fnv1a=%08x\n", h);
    printf("SELFTEST %s %d/%d\n", pass == total ? "PASS" : "FAIL", pass, total);
    return pass == total ? 0 : 1;
}
EOF
EXPECTED_FNV=$(python3 -c '
h=2166136261
for b in b"encrypted-linux closure roundtrip 0123456789\0":
    h^=b; h=(h*16777619)&0xffffffff
print("%08x"%h)')

echo "== building outsiders with stock Alpine gcc"
docker run --rm --platform linux/amd64 -v "${REPO_ROOT}/${W}":/w alpine:3.20@sha256:d9e853e87e55526f6b2917df91a2115c36dd7c696a35be12163d44e6e2a4b6bc sh -euc '
    apk add -q gcc musl-dev busybox-static >/dev/null
    gcc -O2 -DNAME=\"dyn\"            /w/outsider.c -o /w/bin/outsider-dyn
    gcc -O2 -DNAME=\"static\" -static /w/outsider.c -o /w/bin/outsider-static
    gcc -O2 /w/dlopen-main.c -ldl -o /w/bin/dlopen-main
    gcc -O2 -shared -fPIC -DPAYLOAD_MESSAGE=\"outside-payload\" /w/payload.c -o /w/bin/libpayload-unstamped.so
    gcc -O2 -shared -fPIC -DPRELOAD_MESSAGE=\"outside-preload\" /w/preload.c -o /w/bin/libpreload-unstamped.so
    gcc -O2 -static -nostdlib -fno-stack-protector /w/outsider-raw.c -o /w/bin/outsider-raw
    cp /bin/busybox.static /w/busybox-stock
    cp /lib/ld-musl-x86_64.so.1 /w/ld-musl-stock'

echo "== building in-closure selftest with ${SYSROOT}/usr/bin/musl-gcc"
# Run as the invoking user so the host can OSABI-stamp the result in place
# (on Linux CI a root-owned output is not writable by the runner).
docker run --rm --platform linux/amd64 --user "$(id -u):$(id -g)" \
    -v "${REPO_ROOT}":/work -w /work "${IMAGE_BUILD_TAG}" \
    "/work/${SYSROOT}/usr/bin/musl-gcc" -static -O2 "/work/${W}/selftest.c" -o "/work/${W}/bin/selftest"

OUTSIDERS=""
for o in ${BASE_OUTSIDERS}; do OUTSIDERS="${OUTSIDERS} outsider-${o}"; done
if [ "${STAMP}" = 1 ]; then
    python3 scripts/stamp-elf-osabi.py "${W}/bin/selftest"
    cp "${W}/bin/outsider-static" "${W}/bin/outsider-static-stamped"
    cp "${W}/bin/outsider-raw"    "${W}/bin/outsider-raw-stamped"
    python3 scripts/stamp-elf-osabi.py "${W}/bin/outsider-static-stamped" "${W}/bin/outsider-raw-stamped"
    # Exact-binary positive equivalents for dynamic closure tests.
    cp "${W}/bin/outsider-dyn" "${W}/bin/closure-dyn"
    cp "${W}/bin/dlopen-main" "${W}/bin/closure-dlopen-main"
    cp "${W}/bin/libpayload-unstamped.so" "${W}/bin/libpayload-stamped.so"
    cp "${W}/bin/libpreload-unstamped.so" "${W}/bin/libpreload-stamped.so"
    python3 scripts/stamp-elf-osabi.py \
        "${W}/bin/closure-dyn" "${W}/bin/closure-dlopen-main" \
        "${W}/bin/libpayload-stamped.so" "${W}/bin/libpreload-stamped.so"
    OUTSIDERS="${OUTSIDERS} outsider-static-stamped outsider-raw-stamped"
fi

DYNAMIC_NEGATIVES=()
DYNAMIC_POSITIVES=()
if [ "${STAMP}" = 1 ] && [ "${IN_VM_GCC}" = 1 ]; then
    DYNAMIC_NEGATIVES=(ldso-unstamped dlopen-unstamped preload-unstamped)
    DYNAMIC_POSITIVES=(closure-dyn ldso-stamped dlopen-stamped preload-stamped)
fi

{
    echo "echo '=== CLOSURE-TEST BEGIN ==='"
    # The image's own busybox (in-closure) must produce correct output too.
    echo "echo \"busybox-check: \$(echo 'scrambled 6 x 7' | /bin/busybox sed 's/6 x 7/= 42/')\""
    for b in selftest ${OUTSIDERS}; do
        echo "echo '[closure] ${b}:'"
        echo "/bin/busybox timeout 10 /bin/${b}; echo \"  -> ${b} exit \$?\""
    done
    for b in "${DYNAMIC_NEGATIVES[@]}" "${DYNAMIC_POSITIVES[@]}"; do
        echo "echo '[closure] ${b}:'"
        case "${b}" in
            ldso-unstamped) cmd='/lib/ld-musl-x86_64.so.1 /bin/outsider-dyn';;
            closure-dyn) cmd='/bin/closure-dyn';;
            ldso-stamped) cmd='/lib/ld-musl-x86_64.so.1 /bin/closure-dyn';;
            dlopen-unstamped) cmd='/bin/closure-dlopen-main /bin/libpayload-unstamped.so';;
            dlopen-stamped) cmd='/bin/closure-dlopen-main /bin/libpayload-stamped.so';;
            preload-unstamped) cmd='/bin/busybox env LD_PRELOAD=/bin/libpreload-unstamped.so /bin/closure-dyn';;
            preload-stamped) cmd='/bin/busybox env LD_PRELOAD=/bin/libpreload-stamped.so /bin/closure-dyn';;
        esac
        echo "/bin/busybox timeout 10 ${cmd}; echo \"  -> ${b} exit \$?\""
    done
    if [ "${IN_VM_GCC}" = 1 ]; then
        echo "echo '[closure] vm-compile:'"
        echo "/usr/bin/gcc -O2 /src/selftest.c -o /tmp/vmselftest 2>&1; echo \"  -> vm-compile exit \$?\""
        echo "echo '[closure] vmselftest:'"
        echo "/bin/busybox timeout 20 /tmp/vmselftest; echo \"  -> vmselftest exit \$?\""
    fi
    echo "echo '=== CLOSURE-TEST END ==='"
} > "${W}/block.sh"

# ── 3. Build the two initramfs images ──────────────────────────────
cp "${INITRD}" "${W}/target-in.cpio.gz"
docker run --rm --platform linux/amd64 -v "${REPO_ROOT}/${W}":/w alpine:3.20@sha256:d9e853e87e55526f6b2917df91a2115c36dd7c696a35be12163d44e6e2a4b6bc sh -euc '
    apk add -q cpio >/dev/null
    # scrambled target: original rootfs + test binaries, block after /proc mount
    rm -rf /t; mkdir /t; cd /t
    gzip -dc /w/target-in.cpio.gz | cpio -id 2>/dev/null
    cp /w/bin/* bin/; chmod 0755 bin/selftest bin/outsider-*
    mkdir -p src; cp /w/selftest.c src/selftest.c
    awk -v blk=/w/block.sh "{ print } /mount -t proc/ && !d { while ((getline l < blk) > 0) print l; d = 1 }" init > init.new
    grep -q CLOSURE-TEST init.new || { echo "no mount -t proc line in target /init"; exit 1; }
    mv init.new init; chmod 0755 init
    find . -print0 | cpio --null -o --format=newc 2>/dev/null | gzip -6 > /w/target.cpio.gz
    # vanilla control: stock busybox + stock musl loader + same binaries + same block
    rm -rf /v; mkdir -p /v/bin /v/lib /v/proc /v/tmp /v/dev; cd /v
    cp /w/busybox-stock bin/busybox; cp /w/ld-musl-stock lib/ld-musl-x86_64.so.1
    cp /w/bin/* bin/; chmod 0755 bin/*
    { echo "#!/bin/busybox sh"; echo "/bin/busybox mount -t proc none /proc"
      cat /w/block.sh; echo "/bin/busybox poweroff -f"; } > init
    chmod 0755 init
    find . -print0 | cpio --null -o --format=newc 2>/dev/null | gzip -6 > /w/control.cpio.gz'

boot() {  # kernel initrd log
    set +e
    # Serial straight to a file and stdin from /dev/null, so the boot
    # behaves the same in CI, a terminal, or a detached background job.
    "${TIMEOUT_BIN}" 400 qemu-system-x86_64 -m 2G -kernel "$1" -initrd "$2" \
        -append "console=ttyS0 panic=5 loglevel=3 el_demo=auto" \
        -display none -serial "file:$3.raw" -no-reboot -accel tcg < /dev/null > /dev/null 2>&1
    tr -d '\r' < "$3.raw" > "$3"
    set -e
    sed -n '/CLOSURE-TEST BEGIN/,/CLOSURE-TEST END/p' "$3"
}
fail=0
bad() { echo "FAIL: $*"; fail=1; }
section() {  # log binary -> that binary's output block
    sed -n "/\[closure\] $2:/,/-> $2 exit/p" "$1"
}
# SUCCESS assertion: the in-closure selftest's OUTPUT is correct.
success_assert() {  # log [binary...] ; returns 0 iff every check holds
    local log=$1 rc=0 c b sec; shift
    for b in "${@:-selftest}"; do
        sec=$(section "${log}" "${b}")
        for c in file-roundtrip stat-size errno-ENOENT mmap fork-wait pipe ptrace-suppression seccomp-errno; do
            echo "${sec}" | grep -aqx "selftest ${c}: ok" || { echo "  - ${b}: line 'selftest ${c}: ok' missing"; rc=1; }
        done
        echo "${sec}" | grep -aqx "selftest fnv1a=${EXPECTED_FNV}" || { echo "  - ${b}: checksum != host-computed ${EXPECTED_FNV}"; rc=1; }
        echo "${sec}" | grep -aqx "SELFTEST PASS 8/8" || { echo "  - ${b}: 'SELFTEST PASS 8/8' missing"; rc=1; }
        echo "${sec}" | grep -aqx "  -> ${b} exit 0" || { echo "  - ${b}: did not exit 0"; rc=1; }
    done
    grep -aqx "busybox-check: scrambled = 42" "${log}" || { echo "  - in-closure busybox sed output wrong"; rc=1; }
    return ${rc}
}
# NEGATIVE assertion: every outsider was refused, for a real reason.
# A "refusal" caused by a missing file (no loader / not found, exit 127)
# says nothing about the defense and counts as a failure.
negative_assert() {  # log ; returns 0 iff every outsider was genuinely refused
    local rc=0 b sec
    for b in ${OUTSIDERS}; do
        sec=$(section "$1" "${b}")
        if [ -z "${sec}" ]; then
            echo "  - ${b}: no output block"; rc=1
        elif echo "${sec}" | grep -aq "OUTSIDER RAN"; then
            echo "  - ${b}: EXECUTED (built outside the closure)"; rc=1
        elif echo "${sec}" | grep -aqE "No such file or directory|: not found|-> ${b} exit 127$"; then
            echo "  - ${b}: refused only because a file is missing — not evidence of the defense"; rc=1
        fi
    done
    return ${rc}
}

ldso_negative_assert() {  # target must reject identity before mapping, with ENOEXEC evidence
    local rc=0 b sec forbidden
    for b in "${DYNAMIC_NEGATIVES[@]}"; do
        sec=$(section "$1" "${b}")
        case "${b}" in
            ldso-unstamped) forbidden='OUTSIDER RAN';;
            dlopen-unstamped) forbidden='DLOPEN RESULT';;
            preload-unstamped) forbidden='PRELOAD RAN|OUTSIDER RAN';;
        esac
        if [ -z "${sec}" ]; then
            echo "  - ${b}: no output block"; rc=1; continue
        fi
        if echo "${sec}" | grep -aqE "${forbidden}"; then
            echo "  - ${b}: forbidden object executed"; rc=1
        fi
        if echo "${sec}" | grep -aqx "  -> ${b} exit 0"; then
            echo "  - ${b}: unexpectedly exited 0"; rc=1
        elif ! echo "${sec}" | grep -aqE "  -> ${b} exit [1-9][0-9]*$"; then
            echo "  - ${b}: missing nonzero exit evidence"; rc=1
        fi
        if ! echo "${sec}" | grep -aqF "encrypted-linux: EI_OSABI identity refusal (ENOEXEC)"; then
            echo "  - ${b}: no gate-specific ENOEXEC identity-refusal evidence"; rc=1
        fi
        if echo "${sec}" | grep -aqE "No such file or directory|: not found"; then
            echo "  - ${b}: missing-file refusal is not a valid closure test"; rc=1
        fi
    done
    return ${rc}
}

ldso_positive_assert() {
    local rc=0 b sec
    for b in "${DYNAMIC_POSITIVES[@]}"; do
        sec=$(section "$1" "${b}")
        echo "${sec}" | grep -aqx "  -> ${b} exit 0" || { echo "  - ${b}: positive equivalent did not exit 0"; rc=1; }
        case "${b}" in
            closure-dyn|ldso-stamped)
                echo "${sec}" | grep -aqx "OUTSIDER RAN: dyn" || { echo "  - ${b}: stamped main output missing"; rc=1; };;
            dlopen-stamped)
                echo "${sec}" | grep -aqx "DLOPEN RESULT: outside-payload" || { echo "  - ${b}: stamped dlopen payload output missing"; rc=1; };;
            preload-stamped)
                echo "${sec}" | grep -aqx "PRELOAD RAN: outside-preload" || { echo "  - ${b}: stamped preload output missing"; rc=1; }
                echo "${sec}" | grep -aqx "OUTSIDER RAN: dyn" || { echo "  - ${b}: stamped main output missing"; rc=1; };;
        esac
    done
    return ${rc}
}

ldso_control_assert() {
    local rc=0 b sec
    for b in "${DYNAMIC_NEGATIVES[@]}"; do
        sec=$(section "$1" "${b}")
        echo "${sec}" | grep -aqx "  -> ${b} exit 0" || { echo "  - control ${b}: unstamped case did not exit 0"; rc=1; }
        case "${b}" in
            ldso-unstamped)
                echo "${sec}" | grep -aqx "OUTSIDER RAN: dyn" || { echo "  - control ${b}: direct-loader outsider did not run"; rc=1; };;
            dlopen-unstamped)
                echo "${sec}" | grep -aqx "DLOPEN RESULT: outside-payload" || { echo "  - control ${b}: unstamped dlopen did not run"; rc=1; };;
            preload-unstamped)
                echo "${sec}" | grep -aqx "PRELOAD RAN: outside-preload" || { echo "  - control ${b}: unstamped preload did not run"; rc=1; };;
        esac
    done
    return ${rc}
}

# ── 4. Scrambled target ────────────────────────────────────────────
echo "== booting SCRAMBLED target ${KERNEL}"
boot "${KERNEL}" "${W}/target.cpio.gz" "${W}/target.log"
grep -aq "CLOSURE-TEST END" "${W}/target.log" || bad "target: test block did not complete"
if [ -n "${MARKER}" ]; then
    grep -aqF "${MARKER}" "${W}/target.log" || bad "target: image's own marker '${MARKER}' missing"
fi
SUCCESS_BINS="selftest"
if [ "${IN_VM_GCC}" = 1 ]; then
    SUCCESS_BINS="selftest vmselftest"
    section "${W}/target.log" vm-compile | grep -aqx "  -> vm-compile exit 0" \
        || bad "target: in-VM gcc compile of selftest.c failed"
fi
if success_assert "${W}/target.log" ${SUCCESS_BINS}; then echo "== target: success test PASS (${SUCCESS_BINS})"
else bad "target: success test"; fi
if negative_assert "${W}/target.log"; then echo "== target: negative test PASS (${OUTSIDERS# } refused)"
else bad "target: negative test"; fi
if [ ${#DYNAMIC_NEGATIVES[@]} -gt 0 ]; then
    if ldso_negative_assert "${W}/target.log"; then echo "== target: direct-loader/dlopen/preload identity refusals PASS"
    else bad "target: dynamic loader closure negatives"; fi
    if ldso_positive_assert "${W}/target.log"; then echo "== target: stamped dynamic positives PASS"
    else bad "target: dynamic loader closure positives"; fi
fi

# ── 5. Vanilla control ─────────────────────────────────────────────
if [ "${CONTROL}" = 1 ]; then
    echo "== fetching vanilla kernel (Alpine 3.20 linux-virt)"
    docker run --rm --platform linux/amd64 -v "${REPO_ROOT}/${W}":/w alpine:3.20@sha256:d9e853e87e55526f6b2917df91a2115c36dd7c696a35be12163d44e6e2a4b6bc sh -euc '
        apk add -q linux-virt >/dev/null 2>&1; cp /boot/vmlinuz-virt /w/vmlinuz-vanilla
        ls /lib/modules'
    echo "== booting VANILLA control (stock kernel, stock busybox + musl loader, same binaries, same block)"
    boot "${W}/vmlinuz-vanilla" "${W}/control.cpio.gz" "${W}/control.log"
    grep -aq "CLOSURE-TEST END" "${W}/control.log" || bad "control: test block did not complete"
    for b in ${OUTSIDERS}; do
        n=${b%-stamped}; n=${n#outsider-}
        sec=$(section "${W}/control.log" "${b}")
        if echo "${sec}" | grep -aqx "OUTSIDER RAN: ${n}" && echo "${sec}" | grep -aqx "  -> ${b} exit 0"; then
            echo "== control: ${b} printed 'OUTSIDER RAN: ${n}' and exited 0"
        else
            bad "control: ${b} did not print 'OUTSIDER RAN: ${n}' + exit 0 on the vanilla target"
        fi
    done
    if [ ${#DYNAMIC_NEGATIVES[@]} -gt 0 ]; then
        if ldso_control_assert "${W}/control.log" && ldso_positive_assert "${W}/control.log"; then
            echo "== control: dynamic closure binaries and their stamped equivalents execute on vanilla"
        else bad "control: dynamic-loader counterfactuals"; fi
    fi
    echo "== control: running the SAME negative assertion on the unprotected boot:"
    if negative_assert "${W}/control.log"; then
        bad "control: negative test PASSES on the unprotected boot — it cannot detect anything"
    else
        echo "== control: negative test correctly FAILS on the unprotected boot"
    fi
    echo "== control: running the SAME success assertion on the unprotected boot:"
    if success_assert "${W}/control.log"; then
        bad "control: success test PASSES on the unprotected boot — it does not depend on the scrambled kernel"
    else
        echo "== control: success test correctly FAILS on the unprotected boot"
    fi
fi

if [ "${fail}" -ne 0 ]; then
    echo "RESULT: FAIL (logs: ${W}/target.log ${W}/control.log)"; exit 1
fi
echo "RESULT: PASS"
