#!/bin/sh
# Build the coreutils release against the libc package's sysroot.  The package
# root is staged from the recipe's install patterns.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

ASTIA_SYSROOT=$PREFIX ASTIA_CRT0=$PREFIX/lib/crt0.o sh "$SOURCE/build.sh"
