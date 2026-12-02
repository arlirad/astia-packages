#!/bin/sh
# Cross-build nano for Astia using the port script from the astia checkout.
set -eu

ASTIA_SYSROOT=$PREFIX
ASTIA_CRT0=$PREFIX/lib/crt0.o

: "${SOURCE:?}" "${STAGING:?}" "${WORK:?}" "${VERSION:?}"
: "${ASTIA_ROOT:?}" "${ASTIA_SYSROOT:?}" "${ASTIA_CRT0:?}" "${PREFIX:?}"

# nano 9.3 bundles a gnulib whose fseterr.c has no branch for this stdio;
# enable its portable fallback (the one gnulib keeps disabled by default).
sed -i 's/^#elif 0 *\/\* unknown  \*\/$/#elif 1/' "$SOURCE/lib/fseterr.c"
sed -i '0,/#include <errno.h>/s//#include <errno.h>\n#include <stdlib.h>\n#include <unistd.h>/' \
    "$SOURCE/lib/fseterr.c"

NANO_SOURCE="$SOURCE" \
NANO_BUILD="$WORK/nano-build" \
ASTIA_SYSROOT="$ASTIA_SYSROOT" \
ASTIA_CRT0="$ASTIA_CRT0" \
CLANG="${CLANG:-clang}" \
NANO_NCURSES_PREFIX="$PREFIX" \
    sh "$ASTIA_ROOT/toolchain/build-nano.sh"

mkdir -p "$STAGING/bin"
install -m 0755 "$WORK/nano-build/output/nano" "$STAGING/bin/nano"
