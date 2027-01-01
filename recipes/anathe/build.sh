#!/bin/sh
# Build anathe against the package sysroot (libc, gcc/libstdc++) as a
# shared-library-linked Astia executable.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

ASTIA_SYSROOT=$PREFIX ASTIA_ARCH=${ASTIA_ARCH:-x86_64} \
    ASTIA_BUILD_DIR="$WORK/build" \
    sh "$SOURCE/packaging/astia/build.sh"
