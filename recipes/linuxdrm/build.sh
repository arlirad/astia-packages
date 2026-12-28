#!/bin/sh
# Build linuxdrm.km against the kernel-headers package in PREFIX.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

# The module build expects a kernel source tree with include/astia and the
# architecture overlay; kernel-headers installs the merged include tree under
# lib/include, so stage it as the tree's include directory.
kernel=$WORK/kernel
mkdir -p "$kernel/include"
cp -R "$PREFIX/lib/include/astia" "$kernel/include/astia"

out=$WORK/out
ASTIA_KERNEL_SOURCE_DIR="$kernel" LINUXDRM_BUILD="$out" \
    CXX="${CXX:-${CLANG:-clang++}}" \
    sh "$SOURCE/build.sh"

cp "$out/linuxdrm.km" "$WORK/linuxdrm.km"
