#!/bin/sh
# Build the sysutils release against the libc package's sysroot.  The package
# root is staged from the recipe's install patterns.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

arch=${ASTIA_ARCH:-x86_64}
stub=$PREFIX/usr/lib/astia/kernel/uki-stub.efi

# The UKI stub is an x86_64 EFI application; other architectures build the
# tools without one.
if [ "$arch" = x86_64 ]; then
    if [ ! -f "$stub" ]; then
        echo "sysutils: kernel package lacks the UKI stub: $stub" >&2
        exit 1
    fi
else
    stub=
fi

ASTIA_ARCH=$arch ASTIA_SYSROOT=$PREFIX \
    ASTIA_CRT0=$PREFIX/lib/crt0.o ASTIA_UKI_STUB=$stub \
    sh "$SOURCE/build.sh"
