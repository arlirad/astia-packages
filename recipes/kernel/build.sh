#!/bin/sh
# Build the Astia kernel image.  The repository carries the initrd decoders in
# vendor/, so nothing else is required.
set -eu

: "${SOURCE:?}" "${WORK:?}"

clang=${CLANG:-clang}
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}
build=$WORK/build

cmake -S "$SOURCE" -B "$build" -G Ninja \
    -DARCH=x86_64 -DPLATFORM=virt -DBOOT=virt \
    -DASTIA_BUILD_TESTS=OFF \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_C_COMPILER="$clang" \
    -DCMAKE_CXX_COMPILER="${CXX:-clang++}" \
    -DCMAKE_EXE_LINKER_FLAGS=-fuse-ld=lld

cmake --build "$build" --parallel "$jobs"

echo "kernel: built $build/src/astiakrn"
