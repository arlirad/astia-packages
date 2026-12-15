#!/bin/sh
# Build the coreutils release against the libc package's sysroot.  The package
# root is staged from the recipe's install patterns.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

# The libc package keeps headers under lib/include; compose the sysroot the
# component build expects without copying anything.
sysroot=$WORK/sysroot
mkdir -p "$sysroot/lib"
ln -sfn "$PREFIX/lib/include" "$sysroot/include"
ln -sfn "$PREFIX/lib/libc.so" "$sysroot/lib/libc.so"
ln -sfn "$PREFIX/lib/libastia_libc.a" "$sysroot/lib/libastia_libc.a"
ln -sfn "$PREFIX/lib/libastiautils.so.1" "$sysroot/lib/libastiautils.so"
# login links the PAM shim when the authd package provides it.
if [ -f "$PREFIX/lib/libpam.so" ]; then
    ln -sfn "$PREFIX/lib/libpam.so" "$sysroot/lib/libpam.so"
fi

ASTIA_ARCH=${ASTIA_ARCH:-x86_64} ASTIA_SYSROOT=$sysroot \
    ASTIA_CRT0=$PREFIX/lib/crt0.o sh "$SOURCE/build.sh"
