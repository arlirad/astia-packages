#!/bin/sh
# Build netctl against the libc package's sysroot.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

if [ "${ASTIA_ARCH:-x86_64}" = i686 ]; then
    python3 "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/../common/i686-upstream.py" \
        "$SOURCE/build.sh"
fi

ASTIA_SYSROOT=$PREFIX ASTIA_CRT0=$PREFIX/lib/crt0.o sh "$SOURCE/build.sh"
