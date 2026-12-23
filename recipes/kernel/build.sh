#!/bin/sh
# Build the Astia kernel image.  The repository carries the initrd decoders in
# vendor/, so nothing else is required.
set -eu

: "${SOURCE:?}" "${WORK:?}"

clang=${CLANG:-clang}
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}
build=$WORK/build

arch=${ASTIA_ARCH:-x86_64}
platform=virt
boot=virt
generic=
toolchain=
ldflags=
if [ "$arch" = aarch64 ]; then
    generic=-DASTIA_AARCH64_GENERIC=ON
    toolchain="-DCMAKE_TOOLCHAIN_FILE=$SOURCE/cmake/toolchain-aarch64-virt.cmake"
elif [ "$arch" = armv7 ]; then
    generic=-DASTIA_ARMV7_GENERIC=ON
    toolchain="-DCMAKE_TOOLCHAIN_FILE=$SOURCE/cmake/toolchain-armv7-virt.cmake"
    # The port links the bare-metal libgcc for the 64-bit integer helpers.
    # Its directory is not always picked up from the toolchain file here, so
    # hand it to the linker explicitly.
    if libgcc=$(arm-none-eabi-gcc -print-libgcc-file-name 2>/dev/null); then
        ldflags="-L$(dirname "$libgcc")"
    fi
elif [ "$arch" = riscv64 ]; then
    generic=-DASTIA_RISCV64_GENERIC=ON
    toolchain="-DCMAKE_TOOLCHAIN_FILE=$SOURCE/cmake/toolchain-riscv64-virt.cmake"
elif [ "$arch" = i686 ]; then
    platform=pc
    boot=pc
    generic=-DASTIA_I686_GENERIC=ON
    toolchain="-DCMAKE_TOOLCHAIN_FILE=$SOURCE/cmake/toolchain-i686-pc.cmake"
    # The port links the host multilib's 32-bit libgcc for the 64-bit
    # arithmetic helpers.  The toolchain normally adds that directory to the
    # linker flags, but this build sets CMAKE_EXE_LINKER_FLAGS itself, which
    # discards the toolchain's initial value - so hand it to the linker here.
    if libgcc=$(gcc -m32 -print-libgcc-file-name 2>/dev/null); then
        ldflags="-L$(dirname "$libgcc")"
    fi
elif [ "$arch" = ppc32 ]; then
    # The package architecture is ppc32; the kernel tree calls the port ppc.
    kernel_arch=ppc
    platform=e500
    boot=virt
    generic=-DASTIA_PPC_GENERIC=ON
    toolchain="-DCMAKE_TOOLCHAIN_FILE=$SOURCE/cmake/toolchain-ppc-e500.cmake"
    # The bare-metal runtime supplies the 64-bit integer helpers; the
    # toolchain does not add its directory to the linker search path.
    if libgcc=$(powerpc-elf-gcc -print-libgcc-file-name 2>/dev/null); then
        ldflags="-L$(dirname "$libgcc")"
    fi
fi

cmake -S "$SOURCE" -B "$build" -G Ninja \
    -DARCH="${kernel_arch:-$arch}" -DPLATFORM="$platform" -DBOOT="$boot" $generic $toolchain \
    -DASTIA_BUILD_TESTS=OFF \
    -DASTIA_BUILD_UKI=ON \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_C_COMPILER="$clang" \
    -DCMAKE_CXX_COMPILER="${CXX:-clang++}" \
    -DCMAKE_EXE_LINKER_FLAGS="-fuse-ld=lld $ldflags"

# On AArch64 the bring-up self-test image fails to link: arch_aarch64 exports
# ASTIA_AARCH64_GENERIC to everything that links it, but the bring-up image has
# no scheduler.  On ARMv7 and i686 the bring-up image links -lgcc without a
# search path for the bare-metal runtime directory.  Only the kernel image is
# packaged, so build just that target on those architectures.
if [ "$arch" = aarch64 ] || [ "$arch" = armv7 ] || [ "$arch" = i686 ] ||
    [ "$arch" = riscv64 ] || [ "$arch" = ppc32 ]; then
    cmake --build "$build" --target astiakrn --parallel "$jobs"
else
    cmake --build "$build" --parallel "$jobs"
fi

echo "kernel: built $build/src/astiakrn"
