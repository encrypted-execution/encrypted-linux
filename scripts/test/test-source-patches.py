#!/usr/bin/env python3
"""Focused negative/structural tests for source rewrites (no network/build)."""
from __future__ import annotations
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
SCRIPTS = ROOT / "scripts"

def run(script: str, env: dict[str, str], expect: int = 0) -> subprocess.CompletedProcess:
    proc = subprocess.run([sys.executable, str(SCRIPTS/script)], env={**os.environ, **env},
                          text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    if proc.returncode != expect:
        raise AssertionError(f"{script}: rc={proc.returncode}, wanted {expect}\n{proc.stdout}")
    return proc

def test_loader(tmp: Path) -> None:
    src = tmp / "musl"
    target = src / "ldso/dynlink.c"
    target.parent.mkdir(parents=True)
    target.write_text('''#define _GNU_SOURCE
#include <elf.h>
#include "dynlink.h"

static void *map_library(int fd, struct dso *dso)
{
	Ehdr buf[(896+sizeof(Ehdr))/sizeof(Ehdr)];
	Ehdr *eh;
	ssize_t l = read(fd, buf, sizeof buf);
	eh = buf;
	if (l<0) return 0;
	if (l<sizeof *eh || (eh->e_type != ET_DYN && eh->e_type != ET_EXEC))
		goto noexec;
	phsize = eh->e_phentsize * eh->e_phnum;
	map = mmap((void *)addr_min, map_len, prot, MAP_PRIVATE, fd, off_start);
noexec:
	errno = ENOEXEC;
}
static void load_preload(char *s)
{
	for (char *z=s; *z; s=z) {
		load_library(s, 0);
	}
}
''')
    generated = tmp / "generated"
    generated.mkdir()
    (generated / "elf_osabi.txt").write_text("80\n")
    env = {"MUSL_SRC": str(src), "GENERATED": str(generated)}
    run("patch-musl-loader-closure.py", env)
    patched = target.read_text()
    assert patched.count("ENCRYPTED_LINUX_ELF_OSABI 0x50") == 1
    assert patched.index("eh->e_ident[EI_OSABI]") < patched.index("mmap(")
    assert "goto noexec" in patched
    assert 'if (!load_library(s, 0))' in patched
    assert '(LD_PRELOAD)' in patched
    run("patch-musl-loader-closure.py", env)  # exact idempotence
    (generated / "elf_osabi.txt").write_text("81\n")
    run("patch-musl-loader-closure.py", env, expect=1)  # stale seed must fail
    target.write_text(patched.replace("\tif (l<0) return 0;\n", ""))
    (generated / "elf_osabi.txt").write_text("80\n")
    # Existing gate with a removed upstream read check must not be accepted as complete.
    run("patch-musl-loader-closure.py", env, expect=1)
    print("PASS loader closure patch: pre-mmap gate, idempotence, stale/partial refusal")

def test_kernel(tmp: Path) -> None:
    kernel = tmp / "kernel"
    common = kernel / "arch/x86/entry/common.c"
    common.parent.mkdir(parents=True)
    common.write_text('''#include <linux/entry-common.h>
#include <asm/syscall.h>

static __always_inline bool do_syscall_x64(struct pt_regs *regs, int nr)
{
	unsigned int unr = nr;
	if (likely(unr < NR_syscalls)) {
		regs->ax = x64_sys_call(regs, unr);
		return true;
	}
	return false;
}

__visible noinstr void do_syscall_64(struct pt_regs *regs, int nr)
{
	nr = syscall_enter_from_user_mode(regs, nr);
	if (!do_syscall_x64(regs, nr) && nr != -1)
		regs->ax = __x64_sys_ni_syscall(regs);
}
''')
    generated = tmp / "lookup.h"
    generated.write_text("static inline int el_syscall_lookup(u64 nr) { return -1; }\n")
    env = {"KERNEL_SRC": str(kernel), "LOOKUP_HEADER_SRC": str(generated)}
    run("apply-kernel-overkill.py", env)
    patched = common.read_text()
    body = patched[patched.index("do_syscall_x64"):patched.index("__visible noinstr")]
    assert "nr == -1" in body
    assert body.index("nr == -1") < body.index("el_syscall_lookup") < body.index("x64_sys_call")
    assert "syscall_enter_from_user_mode_work" not in body, "must not double-enter tracing/seccomp"
    assert "nr != -1" in patched, "outer upstream suppression result must remain"
    assert "array_index_nospec" not in body
    print("PASS overkill dispatch: nr==-1 suppression precedes lookup; outer fallback preserved")

def test_musl_required_counts(tmp: Path) -> None:
    src = tmp / "musl"
    header = src / "arch/x86_64/bits/syscall.h.in"
    header.parent.mkdir(parents=True)
    header.write_text("#define __NR_read 0\n")
    numbers = tmp / "unistd.h"
    numbers.write_text("#define __NR_read 0x0000000000000001ULL\n")
    run("patch-musl-overkill.py", {"MUSL_SRC": str(src), "UNISTD_SEEDED": str(numbers)}, expect=1)
    # No header row may be skipped just because the generated table omitted it.
    header.write_text("#define __NR_missing_mapping 1234\n")
    run("patch-musl-overkill.py", {"MUSL_SRC": str(src), "UNISTD_SEEDED": str(numbers)}, expect=1)
    print("PASS musl overkill upgrade: missing mappings/required rewrite counts fail")

def test_randstruct_input_order() -> None:
    for name in ("build-overkill-image.sh", "build-v3-image.sh"):
        text = (SCRIPTS / name).read_text()
        clean = text.index("make mrproper")
        prep = text.index("make prepare", clean)
        install = text.index("cp /work/build/generated/randstruct.seed scripts/basic/randstruct.seed", prep)
        build = text.index("make -j$(nproc) bzImage", install)
        verify = text.index("cmp /work/build/generated/randstruct.seed scripts/basic/randstruct.seed", build)
        header_reset = text.index("rm -f scripts/gcc-plugins/randomize_layout_seed.h", install)
        offsets_reset = text.index("arch/x86/kernel/asm-offsets.s", header_reset)
        exported_offsets_reset = text.index("include/generated/asm-offsets.h", offsets_reset)
        assert clean < prep < install < header_reset < offsets_reset < exported_offsets_reset < build < verify, name
        for needed in ("CONFIG_NET=y", "CONFIG_SECCOMP=y", "CONFIG_SECCOMP_FILTER=y"):
            assert needed in text, f'{name}: missing filter-mode prerequisite {needed}'
        assert 'for symbol in NET SECCOMP SECCOMP_FILTER; do' in text, name
        assert 'required effective kernel config missing' in text, name
        print(f"PASS {name}: forced seed generation precedes deterministic install; build output is verified")
        print(f"PASS {name}: effective config must retain NET and seccomp filter support")
        if name == 'build-overkill-image.sh':
            assert text.count('make -j$(nproc) prepare >/dev/null') == 1, 'x86 offsets need an explicit root prepare rebuild'
            for extension in ('s', 'h'):
                comparison = f'cmp "$RAND_EVIDENCE/asm-offsets.first.{extension}" "$RAND_EVIDENCE/asm-offsets.second.{extension}"'
                assert comparison in text, f'missing same-seed asm-offsets.{extension} comparison'
            print('PASS overkill: early-assembly offsets are regenerated and compared byte-for-byte')


def main() -> None:
    with tempfile.TemporaryDirectory() as raw:
        tmp = Path(raw)
        test_loader(tmp / "loader")
        test_kernel(tmp / "kernel")
        test_musl_required_counts(tmp / "musl")
    test_randstruct_input_order()
    assembly = (SCRIPTS / 'assemble-overkill-gcc-initramfs.sh').read_text()
    alpine = assembly.index('cp -a /work/build/alpine-toolchain/usr/include/')
    kernel = assembly.index('cp -a /work/build/overkill/sysroot/usr/include/linux')
    musl = assembly.index('cp /work/build/overkill/sysroot/usr/include/bits/syscall.h')
    assert alpine < kernel < musl, 'scrambled musl bits/syscall.h must be last overlay'
    print('PASS in-VM headers: Alpine first, overkill UAPI next, scrambled musl bits last')
    closure = (SCRIPTS / 'test-closure.sh').read_text()
    assert 'regs.orig_rax == (unsigned long long)__NR_open)' in closure
    for syscall in ('__NR_openat', '__NR_open'):
        bpf = f'BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, (unsigned int){syscall}, 0, 1)'
        assert bpf in closure, f'seccomp must use the native 32-bit value for {syscall}'
    print('PASS suppression fixtures: musl open and openat; seccomp low-32-bit ABI')
    print("PASS all focused source-patch tests")

if __name__ == "__main__":
    main()
