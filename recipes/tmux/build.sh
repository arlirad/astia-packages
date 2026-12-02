#!/bin/sh
# Build tmux for Astia against the libc, libevent and ncurses sysroot.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}" "${VERSION:?}"

root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)

SOURCE="$SOURCE" WORK="$WORK" ASTIA_SYSROOT="$PREFIX" VERSION="$VERSION" \
CLANG="${CLANG:-clang}" JOBS="${JOBS:-4}" \
    sh "$root/build-tmux.sh"
