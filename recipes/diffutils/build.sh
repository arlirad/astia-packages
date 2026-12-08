#!/bin/sh
# Build diffutils for Astia against the libc package's sysroot.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)

SOURCE="$SOURCE" WORK="$WORK" ASTIA_SYSROOT="$PREFIX" \
ASTIA_CRT0="$PREFIX/lib/crt0.o" ASTIA_ARCH="${ASTIA_ARCH:-x86_64}" CLANG="${CLANG:-clang}" JOBS="${JOBS:-4}" \
    sh "$root/build-diffutils.sh"
