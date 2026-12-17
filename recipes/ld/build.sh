#!/bin/sh
# Build the Astia userspace dynamic linker against the libc package's sysroot.
# It is freestanding: it must not depend on the libc it loads, and only uses
# its headers for the ABI constants.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

clang=${CLANG:-clang}
arch=${ASTIA_DL_ARCH:-${ASTIA_ARCH:-x86_64}}
link_libs=
case "$arch" in
    x86_64)
        target=${ASTIA_TARGET:-x86_64-unknown-elf}
        arch_flags=-mno-red-zone
        link_flags=
        ;;
    aarch64)
        target=${ASTIA_TARGET:-aarch64-unknown-elf}
        arch_flags="-mno-outline-atomics -mstrict-align"
        link_flags=-fuse-ld=lld
        ;;
    sparc)
        target=${ASTIA_TARGET:-sparc-linux-gnu}
        arch_flags=-mhard-quad-float
        # lld has no SPARC backend; link with the GNU bfd linker.
        link_flags="-fuse-ld=$(command -v sparc-elf-ld)"
        ;;
    armv7)
        target=${ASTIA_TARGET:-armv7-linux-gnueabihf}
        arch_flags="-march=armv7-a -marm -mfloat-abi=soft"
        link_flags=-fuse-ld=lld
        # ARMv7-A has no integer divide in the baseline; the interpreter
        # cannot borrow the libc it loads, so link the helpers in.
        link_libs=$(arm-none-eabi-gcc -print-libgcc-file-name)
        ;;
    i686)
        target=i686-linux-gnu
        arch_flags=-mstackrealign
        link_flags=-fuse-ld=lld
        ;;
    mips)
        target=${ASTIA_TARGET:-mips-linux-gnu}
        arch_flags=-mabi=32
        # lld rejects the MIPS runtime objects; link with the GNU bfd linker.
        # This 32-bit BE toolchain only ships the elf32ebmip emulation.
        link_flags="-fuse-ld=$(command -v mips-elf-ld) -Wl,-m,elf32ebmip"
        ;;
    *)
        echo "ld: unknown ASTIA_DL_ARCH '$arch'" >&2
        exit 1
        ;;
esac
out=$WORK/build
resource_dir=$($clang --target="$target" -print-resource-dir)

mkdir -p "$out/obj"

common="--target=$target -ffreestanding -fno-builtin -fPIC -fno-plt -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags -nostdinc -isystem $resource_dir/include -isystem $PREFIX/lib/include -I $SOURCE -I $SOURCE/arch/$arch"

for source in error.c ld.c aio_wait.c mode.c symcount.c; do
    $clang $common -Wall -Wextra -c "$SOURCE/$source" -o "$out/obj/${source%.c}.o"
done
for source in start.S resolve.S; do
    $clang $common -c "$SOURCE/arch/$arch/$source" -o "$out/obj/${source%.S}.o"
done

# The ELF target makes the driver imply -static; ask the linker for a shared
# object explicitly.
$clang --target="$target" $link_flags -nostdlib -no-pie -Wl,-shared \
    -Wl,-soname,ld.astia.so -Wl,-e,ld_start -Wl,--hash-style=sysv \
    -Wl,-Bsymbolic -Wl,-z,now -o "$out/ld.astia.so" "$out"/obj/*.o $link_libs

echo "ld: built $out/ld.astia.so"
