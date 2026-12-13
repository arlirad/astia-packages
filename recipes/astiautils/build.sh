#!/bin/sh
# Build libastiautils against the libc package's sysroot.  The package root
# is staged from the recipe's install patterns.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

sysroot=$WORK/sysroot
mkdir -p "$sysroot/lib"
ln -sfn "$PREFIX/lib/include" "$sysroot/include"
ln -sfn "$PREFIX/lib/libc.so" "$sysroot/lib/libc.so"

ASTIA_ARCH=${ASTIA_ARCH:-x86_64} ASTIA_SYSROOT=$sysroot sh "$SOURCE/build.sh"
