#!/bin/sh
# Cross-build the package manager against the libc, libcurl and mbedTLS
# packages installed into the prefix.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

PKG_BUILD="$WORK/build" ASTIA_SYSROOT="$PREFIX" ASTIA_CRT0="$PREFIX/lib/crt0.o" \
ASTIA_ARCH="${ASTIA_ARCH:-x86_64}" JOBS="${JOBS:-4}" \
    sh "$SOURCE/build.sh"
