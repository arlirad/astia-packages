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

ASTIA_ARCH=${ASTIA_ARCH:-x86_64} ASTIA_CROSS_BUILD=$WORK/cross \
    ASTIA_SYSROOT=$sysroot ASTIA_LIBC_SHARED_BUILTINS="$shared_builtins" \
    CLANG="$clang" JOBS="$jobs" \
    sh "$SOURCE/build.sh"

