# Shared architecture mapping for recipe build scripts.
#
# ASTIA_ARCH selects the userspace target (x86_64 by default).  Recipes use
# ASTIA_TARGET for the compiler triple, ASTIA_ARCH_CFLAGS for target-only
# flags, and ASTIA_BUILTINS for the compiler runtime archive.  The *host* is
# always the machine running the bot, hence ASTIA_BUILD_TRIPLE.

ASTIA_ARCH=${ASTIA_ARCH:-x86_64}

case "$ASTIA_ARCH" in
    x86_64)
        ASTIA_TARGET=${ASTIA_TARGET:-x86_64-unknown-elf}
        ASTIA_ARCH_CFLAGS=${ASTIA_ARCH_CFLAGS:--mno-red-zone}
        ASTIA_BUILTINS_GLOB=libclang_rt.builtins-x86_64.a
        ASTIA_IMAGE_BASE=${ASTIA_IMAGE_BASE:-0x40000000}
        ;;
    aarch64)
        ASTIA_TARGET=${ASTIA_TARGET:-aarch64-unknown-elf}
        ASTIA_ARCH_CFLAGS=${ASTIA_ARCH_CFLAGS:--mno-outline-atomics -mstrict-align}
        ASTIA_BUILTINS_GLOB=libclang_rt.builtins-aarch64.a
        ASTIA_IMAGE_BASE=${ASTIA_IMAGE_BASE:-0x50000000}
        ;;
    armv7)
        ASTIA_TARGET=${ASTIA_TARGET:-armv7-linux-gnueabihf}
        ASTIA_ARCH_CFLAGS=${ASTIA_ARCH_CFLAGS:--march=armv7-a -marm -mfloat-abi=soft -U__linux__ -U__linux}
        ASTIA_BUILTINS_GLOB=libclang_rt.builtins-arm.a
        ;;
    i686)
        ASTIA_TARGET=${ASTIA_TARGET:-i686-unknown-elf}
        ASTIA_ARCH_CFLAGS=${ASTIA_ARCH_CFLAGS:--mstackrealign -U__linux__}
        ASTIA_BUILTINS_GLOB=libclang_rt.builtins-i386.a
        ;;
    mips)
        ASTIA_TARGET=${ASTIA_TARGET:-mips-linux-gnu}
        ASTIA_ARCH_CFLAGS=${ASTIA_ARCH_CFLAGS:--mabi=32}
        ASTIA_BUILTINS_GLOB=libclang_rt.builtins-mips.a
        ;;
    sparc)
        ASTIA_TARGET=${ASTIA_TARGET:-sparc-linux-gnu}
        ASTIA_ARCH_CFLAGS=${ASTIA_ARCH_CFLAGS:--mcpu=v8}
        ASTIA_BUILTINS_GLOB=libclang_rt.builtins-sparc.a
        ;;
    riscv64)
        ASTIA_TARGET=${ASTIA_TARGET:-riscv64-unknown-elf}
        ASTIA_ARCH_CFLAGS=${ASTIA_ARCH_CFLAGS:--march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0}
        ASTIA_BUILTINS_GLOB=libclang_rt.builtins-riscv64.a
        ;;
    ppc32)
        ASTIA_TARGET=${ASTIA_TARGET:-powerpc-unknown-elf}
        ASTIA_ARCH_CFLAGS=${ASTIA_ARCH_CFLAGS:--m32 -mbig-endian}
        ASTIA_BUILTINS_GLOB=libclang_rt.builtins-powerpc.a
        ;;
    *)
        echo "arch: unknown ASTIA_ARCH '$ASTIA_ARCH'" >&2
        exit 1
        ;;
esac

ASTIA_BUILD_TRIPLE=${ASTIA_BUILD_TRIPLE:-x86_64-pc-linux-gnu}

# The compiler runtime: prefer clang's per-target archive; fall back to the
# matching cross GCC libgcc when clang has no compiler-rt for the target.
astia_builtins_archive() {
    resource=$1
    found=

    found=$(find "$resource" -name "$ASTIA_BUILTINS_GLOB" -print -quit 2>/dev/null || true)

    if [ -z "$found" ]; then
        gcc=
        case "$ASTIA_ARCH" in
            aarch64)
                command -v aarch64-linux-gnu-gcc >/dev/null 2>&1 &&
                    gcc=$(command -v aarch64-linux-gnu-gcc)
                ;;
            armv7)
                command -v arm-none-eabi-gcc >/dev/null 2>&1 &&
                    gcc=$(command -v arm-none-eabi-gcc)
                ;;
            riscv64)
                command -v riscv64-linux-gnu-gcc >/dev/null 2>&1 &&
                    gcc=$(command -v riscv64-linux-gnu-gcc)
                ;;
            i686)
                for candidate in i686-elf-gcc i386-elf-gcc; do
                    if command -v "$candidate" >/dev/null 2>&1; then
                        gcc=$(command -v "$candidate")
                        break
                    fi
                done
                ;;
            ppc32)
                if command -v powerpc-elf-gcc >/dev/null 2>&1; then
                    gcc=$(command -v powerpc-elf-gcc)
                elif [ -x /mnt/tymkserver/gfp/astia/cross/powerpc-elf/install/bin/powerpc-elf-gcc ]; then
                    gcc=/mnt/tymkserver/gfp/astia/cross/powerpc-elf/install/bin/powerpc-elf-gcc
                fi
                ;;
        esac
        if [ -n "$gcc" ]; then
            found=$("$gcc" -print-libgcc-file-name 2>/dev/null || true)
        fi
    fi

    if [ -n "$found" ] && [ -f "$found" ]; then
        printf '%s\n' "$found"
        return 0
    fi

    echo "arch: compiler runtime missing: $ASTIA_BUILTINS_GLOB and configured GCC fallback for $ASTIA_ARCH" >&2
    return 1
}
