#!/bin/sh
# Build the Astia C library release and stage a sysroot: headers, the shared
# and static library, and the startup object.  Consumers install this package
# into a directory and build against it.
set -eu

: "${SOURCE:?}" "${STAGING:?}" "${WORK:?}" "${VERSION:?}"

clang=${CLANG:-clang}
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

sysroot=$WORK/sysroot

ASTIA_ARCH=${ASTIA_ARCH:-x86_64} ASTIA_CROSS_BUILD=$WORK/cross \
    ASTIA_SYSROOT=$sysroot CLANG="$clang" JOBS="$jobs" \
    sh "$SOURCE/build.sh"

