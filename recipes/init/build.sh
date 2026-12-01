#!/bin/sh
# Build the init release against the libc package's sysroot.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

ASTIA_SYSROOT=$PREFIX ASTIA_CRT0=$PREFIX/lib/crt0.o sh "$SOURCE/build.sh"
