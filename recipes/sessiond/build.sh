#!/bin/sh
# Build sessiond against the libc package installed in PREFIX.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

if [ "${ASTIA_ARCH:-x86_64}" = armv7 ]; then
    python3 "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/../common/armv7-upstream.py" \
        "$SOURCE/build.sh"
fi

if [ "${ASTIA_ARCH:-x86_64}" = riscv64 ]; then
    python3 "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/../common/riscv64-upstream.py" \
        "$SOURCE/build.sh"
fi

ASTIA_ARCH=${ASTIA_ARCH:-x86_64} ASTIA_SYSROOT=$PREFIX \
    ASTIA_CRT0=$PREFIX/lib/crt0.o sh "$SOURCE/build.sh"
