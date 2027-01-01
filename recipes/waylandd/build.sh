#!/bin/sh
# Build waylandd as a static freestanding Astia executable against the libc package.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

ASTIA_SYSROOT=$PREFIX ASTIA_CRT0=$PREFIX/lib/crt0.o \
    ASTIA_ARCH=${ASTIA_ARCH:-x86_64} WAYLAND_BUILD="$WORK/build" \
    sh "$SOURCE/build.sh"
