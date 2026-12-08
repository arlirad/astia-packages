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
        ASTIA_ARCH_CFLAGS=${ASTIA_ARCH_CFLAGS:--mno-outline-atomics}
        ASTIA_BUILTINS_GLOB=libclang_rt.builtins-aarch64.a
        ASTIA_IMAGE_BASE=${ASTIA_IMAGE_BASE:-0x50000000}
        ;;
    *)
        echo "arch: unknown ASTIA_ARCH '$ASTIA_ARCH'" >&2
        exit 1
        ;;
esac

ASTIA_BUILD_TRIPLE=${ASTIA_BUILD_TRIPLE:-x86_64-pc-linux-gnu}

# The compiler runtime: prefer clang's per-target archive; fall back to the
# cross GCC libgcc (the host may not ship the aarch64 compiler-rt).
astia_builtins_archive() {
    resource=$1

    found=$(find "$resource" -name "$ASTIA_BUILTINS_GLOB" -print -quit 2>/dev/null || true)

    if [ -z "$found" ] && [ "$ASTIA_ARCH" = aarch64 ]; then
        found=$(aarch64-linux-gnu-gcc -print-libgcc-file-name 2>/dev/null || true)
    fi

    printf '%s\n' "$found"
}
