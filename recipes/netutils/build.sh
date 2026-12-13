#!/bin/sh
# Build the Astia network utilities against the libc package's sysroot.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

sysroot=$PREFIX
crt0=$sysroot/lib/crt0.o

[ -f "$crt0" ] || {
    echo "netutils: Astia startup object missing: $crt0" >&2
    exit 1
}

ASTIA_SYSROOT=$sysroot ASTIA_CRT0=$crt0 ASTIA_TOOL_BUILD="$WORK/build" \
    sh "$SOURCE/build.sh"
