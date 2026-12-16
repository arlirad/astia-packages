#!/bin/sh
# Build zsh for Astia against the libc and ncurses packages' sysroot.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}" "${VERSION:?}"

root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)

SOURCE="$SOURCE" WORK="$WORK" ASTIA_SYSROOT="$PREFIX" VERSION="$VERSION" \
ASTIA_ARCH="${ASTIA_ARCH:-x86_64}" \
CLANG="${CLANG:-clang}" JOBS="${JOBS:-4}" \
    sh "$root/build-zsh.sh"
