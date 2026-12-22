#!/bin/sh
# Build pppctl against the libc and astiautils package sysroot.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
sysroot=$PREFIX
crt0=$sysroot/lib/crt0.o
arch=${ASTIA_ARCH:-x86_64}

[ -f "$crt0" ] || {
    echo "pppctl: Astia startup object missing: $crt0" >&2
    exit 1
}

if [ "$arch" = i686 ]; then
    python3 "$root/../common/i686-upstream.py" "$SOURCE/build.sh"
fi

if [ "$arch" = riscv64 ]; then
    python3 "$root/../common/riscv64-upstream.py" "$SOURCE/build.sh"
fi

ASTIA_SYSROOT=$sysroot ASTIA_CRT0=$crt0 ASTIA_TOOL_BUILD="$WORK/build" \
    sh "$SOURCE/build.sh"
