#!/bin/sh
# Build GNU Make for Astia against the libc package's sysroot.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}" "${VERSION:?}"

root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)

SOURCE="$SOURCE" WORK="$WORK" VERSION="$VERSION" ASTIA_SYSROOT="$PREFIX" \
ASTIA_CRT0="$PREFIX/lib/crt0.o" ASTIA_ARCH="${ASTIA_ARCH:-x86_64}" CLANG="${CLANG:-clang}" JOBS="${JOBS:-4}" \
    sh "$root/build-make.sh"
