#!/bin/sh
# Build dbusd against the libc and astiautils packages installed in PREFIX.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

ASTIA_ARCH=${ASTIA_ARCH:-x86_64} ASTIA_SYSROOT=$PREFIX \
    ASTIA_CRT0=$PREFIX/lib/crt0.o sh "$SOURCE/build.sh"
