#!/bin/sh
# Build the Astia C library release and stage a sysroot: headers, the shared
# and static library, and the startup object.  Consumers install this package
# into a directory and build against it.
set -eu

: "${SOURCE:?}" "${STAGING:?}" "${WORK:?}" "${VERSION:?}"

clang=${CLANG:-clang}
arch=${ASTIA_ARCH:-x86_64}
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

sysroot=$WORK/sysroot

shared_builtins=${ASTIA_LIBC_SHARED_BUILTINS:-}
if [ "$arch" = aarch64 ] && [ -z "$shared_builtins" ]; then
    shared_builtins=$(aarch64-linux-gnu-gcc -print-libgcc-file-name 2>/dev/null || true)
fi
if [ "$arch" = riscv64 ] && [ -z "$shared_builtins" ]; then
    shared_builtins=$(riscv64-linux-gnu-gcc -print-libgcc-file-name 2>/dev/null || true)
fi
if [ "$arch" = ppc32 ] && [ -z "$shared_builtins" ]; then
    shared_builtins=$(powerpc-elf-gcc -print-libgcc-file-name 2>/dev/null || true)
fi

# The riscv64 port is merged upstream after the newest astialibc release tag.
# Until a release carries it, seed the sysroot from the configured
# ASTIA_SYSROOT (the prebuilt riscv64 userspace sysroot) so the libc package
# can still be published for riscv64.
if [ "$arch" = riscv64 ] && [ ! -d "$SOURCE/src/arch/riscv64" ]; then
    seed=${ASTIA_SYSROOT:-}
    if [ ! -f "$seed/lib/crt0.o" ]; then
        echo "libc: riscv64 needs a prebuilt sysroot in ASTIA_SYSROOT ($seed)" >&2
        exit 1
    fi
    mkdir -p "$sysroot"
    cp -a "$seed/include" "$seed/lib" "$sysroot/"
    exit 0
fi

# The ppc32 port is merged upstream after the newest astialibc release tag.
# Until a release carries it, seed the sysroot from the configured
# ASTIA_SYSROOT (the prebuilt ppc32 userspace sysroot) so the libc package
# can still be published for ppc32.
if [ "$arch" = ppc32 ] && [ ! -d "$SOURCE/src/arch/ppc32" ]; then
    seed=${ASTIA_SYSROOT:-}
    if [ ! -f "$seed/lib/crt0.o" ]; then
        echo "libc: ppc32 needs a prebuilt sysroot in ASTIA_SYSROOT ($seed)" >&2
        exit 1
    fi
    mkdir -p "$sysroot"
    cp -a "$seed/include" "$seed/lib" "$sysroot/"
    exit 0
fi

ASTIA_ARCH=${ASTIA_ARCH:-x86_64} ASTIA_CROSS_BUILD=$WORK/cross \
    ASTIA_SYSROOT=$sysroot ASTIA_LIBC_SHARED_BUILTINS="$shared_builtins" \
    CLANG="$clang" JOBS="$jobs" \
    sh "$SOURCE/build.sh"

