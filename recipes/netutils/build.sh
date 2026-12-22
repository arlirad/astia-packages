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

if [ "${ASTIA_ARCH:-x86_64}" = i686 ]; then
    python3 "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/../common/i686-upstream.py" \
        "$SOURCE/build.sh"
fi

if [ "${ASTIA_ARCH:-x86_64}" = armv7 ]; then
    python3 "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/../common/armv7-upstream.py" \
        "$SOURCE/build.sh"
fi

if [ "${ASTIA_ARCH:-x86_64}" = riscv64 ]; then
    python3 "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/../common/riscv64-upstream.py" \
        "$SOURCE/build.sh"
fi

ASTIA_SYSROOT=$sysroot ASTIA_CRT0=$crt0 ASTIA_TOOL_BUILD="$WORK/build" \
    sh "$SOURCE/build.sh"
