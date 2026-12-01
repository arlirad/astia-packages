#!/bin/sh
# Build Mbed TLS for Astia against the libc package's sysroot.  The helper is
# the integration tree's recipe, vendored here; it takes the release archive
# the bot already downloaded.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}" "${VERSION:?}"

root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
archive=$(ls "$WORK"/*.tar.bz2 2>/dev/null | head -1)

test -n "$archive"

VERSION="$VERSION" ASTIA_MBEDTLS_URL="file://$archive" \
ASTIA_SYSROOT="$PREFIX" MBEDTLS_BUILD="$WORK/build" MBEDTLS_INSTALL="$PREFIX" \
CLANG="${CLANG:-clang}" JOBS="${JOBS:-4}" \
    sh "$root/build-mbedtls.sh"
