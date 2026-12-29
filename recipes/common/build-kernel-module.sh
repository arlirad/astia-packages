#!/bin/sh
set -eu

: "${SOURCE:?}" "${WORK:?}" "${MODULE_DIR:?}" "${MODULE_TARGET:?}" "${MODULE_FILE:?}"

arch=${ASTIA_ARCH:-x86_64}
build=$WORK/build
clang=${CLANG:-clang}
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

cmake -S "$SOURCE" -B "$build" -G Ninja \
    -DARCH="$arch" \
    -DPLATFORM=virt \
    -DBOOT=virt \
    -DASTIA_BUILD_TESTS=OFF \
    -DASTIA_BUILD_UKI=OFF \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_C_COMPILER="$clang" \
    -DCMAKE_CXX_COMPILER="${CXX:-clang++}" \
    -DCMAKE_EXE_LINKER_FLAGS="-fuse-ld=lld"

cmake --build "$build" --target "$MODULE_TARGET" --parallel "$jobs"

test -f "$build/modules/$MODULE_DIR/$MODULE_FILE"
