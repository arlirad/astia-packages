#!/bin/sh
# Build ppp.km against the kernel-headers package in PREFIX.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

kernel=$WORK/kernel
mkdir -p "$kernel/include"
cp -R "$PREFIX/lib/include/astia" "$kernel/include/astia"

out=$WORK/out
ASTIA_KERNEL_SOURCE_DIR="$kernel" PPP_BUILD="$out" \
    CXX="${CXX:-${CLANG:-clang++}}" LD="${LD:-ld.lld}" \
    sh "$SOURCE/build.sh"

cp "$out/ppp.km" "$WORK/ppp.km"
