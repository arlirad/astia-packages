#!/bin/sh
# Build the Astia kernel image.  The repository carries the initrd decoders in
# vendor/, so nothing else is required.
set -eu

: "${SOURCE:?}" "${WORK:?}"

clang=${CLANG:-clang}
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}
build=$WORK/build

arch=${ASTIA_ARCH:-x86_64}
generic=
toolchain=
if [ "$arch" = aarch64 ]; then
    generic=-DASTIA_AARCH64_GENERIC=ON
    toolchain="-DCMAKE_TOOLCHAIN_FILE=$SOURCE/cmake/toolchain-aarch64-virt.cmake"
fi

cmake -S "$SOURCE" -B "$build" -G Ninja \
    -DARCH="$arch" -DPLATFORM=virt -DBOOT=virt $generic $toolchain \
    -DASTIA_BUILD_TESTS=OFF \
    -DASTIA_BUILD_UKI=ON \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_C_COMPILER="$clang" \
    -DCMAKE_CXX_COMPILER="${CXX:-clang++}" \
    -DCMAKE_EXE_LINKER_FLAGS=-fuse-ld=lld

cmake --build "$build" --parallel "$jobs"

echo "kernel: built $build/src/astiakrn"
