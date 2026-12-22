#!/bin/sh
# Build the Astia userspace dynamic linker against the libc package's sysroot.
# It is freestanding: it must not depend on the libc it loads, and only uses
# its headers for the ABI constants.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

clang=${CLANG:-clang}
arch=${ASTIA_DL_ARCH:-${ASTIA_ARCH:-x86_64}}
link_libs=
case "$arch" in
    x86_64)
        target=${ASTIA_TARGET:-x86_64-unknown-elf}
        arch_flags=-mno-red-zone
        link_flags=
        ;;
    aarch64)
        target=${ASTIA_TARGET:-aarch64-unknown-elf}
        arch_flags="-mno-outline-atomics -mstrict-align"
        link_flags=-fuse-ld=lld
        ;;
    sparc)
        target=${ASTIA_TARGET:-sparc-linux-gnu}
        arch_flags=-mhard-quad-float
        # lld has no SPARC backend; link with the GNU bfd linker.
        link_flags="-fuse-ld=$(command -v sparc-elf-ld)"
        ;;
    armv7)
        target=${ASTIA_TARGET:-armv7-linux-gnueabihf}
        arch_flags="-march=armv7-a -marm -mfloat-abi=soft"
        link_flags=-fuse-ld=lld
        # ARMv7-A has no integer divide in the baseline; the interpreter
        # cannot borrow the libc it loads, so link the helpers in.
        link_libs=$(arm-none-eabi-gcc -print-libgcc-file-name)
        ;;
    i686)
        target=i686-linux-gnu
        arch_flags=-mstackrealign
        link_flags=-fuse-ld=lld
        ;;
    mips)
        target=${ASTIA_TARGET:-mips-linux-gnu}
        arch_flags=-mabi=32
        # lld rejects the MIPS runtime objects; link with the GNU bfd linker.
        # This 32-bit BE toolchain only ships the elf32ebmip emulation.
        link_flags="-fuse-ld=$(command -v mips-elf-ld) -Wl,-m,elf32ebmip"
        ;;
    riscv64)
        target=${ASTIA_TARGET:-riscv64-unknown-elf}
        arch_flags="-march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0"
        builtins_glob=libclang_rt.builtins-riscv64.a
        link_flags="-fuse-ld=lld -Wl,--allow-shlib-undefined"
        ;;
    *)
        echo "ld: unknown ASTIA_DL_ARCH '$arch'" >&2
        exit 1
        ;;
esac
out=$WORK/build
resource_dir=$($clang --target="$target" -print-resource-dir)

if [ "$arch" = riscv64 ]; then
    # The release carries x86_64 and aarch64 back ends only; add the riscv64
    # entry stubs, relocation numbers and the C-side architecture branches.
    mkdir -p "$SOURCE/arch/riscv64"
    cat >"$SOURCE/arch/riscv64/start.S" <<'ASM'
/*
 * Interpreter entry.  SP still holds the kernel-built startup frame; keep it,
 * run the linker on the same 16-byte aligned stack, then restore it before
 * entering the payload so argc/argv/auxv are where its _start expects them.
 */
    .globl ld_start
    .hidden ld_main
ld_start:
    la   t0, ld_saved_stack
    sd   sp, 0(t0)
    mv   a0, sp
    call ld_main
    la   t0, ld_saved_stack
    ld   sp, 0(t0)
    jr   a0

    .section .bss
    .align 3
ld_saved_stack:
    .dword 0
ASM
    cat >"$SOURCE/arch/riscv64/resolve.S" <<'ASM'
/*
 * Lazy PLT entry.  Astia links its DSOs with -z now and the interpreter binds
 * every JUMP_SLOT eagerly, so this entry is never taken; it exists because the
 * shared C code publishes its address in GOT[2].  A hit is an interpreter bug
 * and traps instead of branching into unmapped memory.
 */
    .globl ld_lazy_resolve_entry
    .hidden ld_lazy_resolve_entry
    .type ld_lazy_resolve_entry, %function
ld_lazy_resolve_entry:
    ebreak
1:  j 1b
    .size ld_lazy_resolve_entry, .-ld_lazy_resolve_entry
ASM
    cat >"$SOURCE/arch/riscv64/reloc.h" <<'HDR'
#pragma once

/* RISC-V 64-bit dynamic relocation types used by the interpreter. */
enum {
    LD_R_NONE      = 0,          /* R_RISCV_NONE */
    LD_R_ABS       = 2,          /* R_RISCV_64 (GOT entries use it too) */
    LD_R_RELATIVE  = 3,          /* R_RISCV_RELATIVE */
    LD_R_COPY      = 4,          /* R_RISCV_COPY */
    LD_R_JUMP_SLOT = 5,          /* R_RISCV_JUMP_SLOT */
    LD_R_DTPMOD64  = 7,          /* R_RISCV_TLS_DTPMOD64 */
    LD_R_DTPOFF64  = 9,          /* R_RISCV_TLS_DTPREL64 */
    LD_R_TPOFF64   = 10,         /* R_RISCV_TLS_TPREL64 */
    LD_R_IRELATIVE = 58,         /* R_RISCV_IRELATIVE */
    /* RISC-V has no GLOB_DAT or 32-bit TPOFF forms; these values never match
     * a real relocation and keep the shared switch complete. */
    LD_R_GLOB_DAT  = 0x7ffffffeu,
    LD_R_TPOFF32   = 0x7fffffffu,
};
HDR
    python3 - "$SOURCE/ld.c" <<'PY'
import sys

path = sys.argv[1]
text = open(path).read()


def patch(old, new):
    global text
    assert old in text, old[:60]
    text = text.replace(old, new, 1)


# The generic branches are x86 assembly; riscv64 takes the portable loops
# and its own thread-pointer read.
patch('#if defined(__aarch64__)\n    unsigned char*       out = (unsigned char*) dest;',
      '#if defined(__aarch64__) || defined(__riscv)\n    unsigned char*       out = (unsigned char*) dest;')
patch('#if defined(__aarch64__)\n    unsigned char* out = (unsigned char*) dest;',
      '#if defined(__aarch64__) || defined(__riscv)\n    unsigned char* out = (unsigned char*) dest;')
patch('#if defined(__aarch64__)\n        __asm__ volatile("yield");',
      '#if defined(__aarch64__)\n        __asm__ volatile("yield");\n#elif defined(__riscv)\n        __asm__ volatile("nop");')
patch('#if defined(__aarch64__)\n    __asm__ volatile("mrs %0, tpidr_el0" : "=r"(tp) : : "memory");',
      '#if defined(__aarch64__)\n    __asm__ volatile("mrs %0, tpidr_el0" : "=r"(tp) : : "memory");\n'
      '#elif defined(__riscv)\n    __asm__ volatile("mv %0, tp" : "=r"(tp) : : "memory");')
patch('#if defined(__aarch64__)\n        /* No AArch64 lazy PLT stub yet: resolve every JUMP_SLOT eagerly.',
      '#if defined(__aarch64__) || defined(__riscv)\n        /* No lazy PLT stub yet: resolve every JUMP_SLOT eagerly.')
open(path, 'w').write(text)
PY
fi

mkdir -p "$out/obj"

common="--target=$target -ffreestanding -fno-builtin -fPIC -fno-plt -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags -nostdinc -isystem $resource_dir/include -isystem $PREFIX/lib/include -I $SOURCE -I $SOURCE/arch/$arch"

for source in error.c ld.c aio_wait.c mode.c symcount.c; do
    $clang $common -Wall -Wextra -c "$SOURCE/$source" -o "$out/obj/${source%.c}.o"
done
for source in start.S resolve.S; do
    $clang $common -c "$SOURCE/arch/$arch/$source" -o "$out/obj/${source%.S}.o"
done

# The ELF target makes the driver imply -static; ask the linker for a shared
# object explicitly.
$clang --target="$target" $link_flags -nostdlib -no-pie -Wl,-shared \
    -Wl,-soname,ld.astia.so -Wl,-e,ld_start -Wl,--hash-style=sysv \
    -Wl,-Bsymbolic -Wl,-z,now -o "$out/ld.astia.so" "$out"/obj/*.o $link_libs

echo "ld: built $out/ld.astia.so"
