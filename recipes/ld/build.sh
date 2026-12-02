#!/bin/sh
# Build the Astia userspace dynamic linker against the libc package's sysroot.
# It is freestanding: it must not depend on the libc it loads, and only uses
# its headers for the ABI constants.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

clang=${CLANG:-clang}
target=${ASTIA_TARGET:-x86_64-unknown-elf}
arch=${ASTIA_DL_ARCH:-x86_64}
out=$WORK/build
resource_dir=$($clang --target="$target" -print-resource-dir)

mkdir -p "$out/obj"

common="--target=$target -ffreestanding -fno-builtin -fPIC -fno-plt -fno-stack-protector -fno-asynchronous-unwind-tables -mno-red-zone -nostdinc -isystem $resource_dir/include -isystem $PREFIX/lib/include -I $SOURCE -I $SOURCE/arch/$arch"

for source in error.c ld.c aio_wait.c mode.c symcount.c; do
    $clang $common -Wall -Wextra -c "$SOURCE/$source" -o "$out/obj/${source%.c}.o"
done
for source in start.S resolve.S; do
    $clang $common -c "$SOURCE/arch/$arch/$source" -o "$out/obj/${source%.S}.o"
done

# The ELF target makes the driver imply -static; ask the linker for a shared
# object explicitly.
$clang --target="$target" -nostdlib -no-pie -Wl,-shared \
    -Wl,-soname,ld.astia.so -Wl,-e,ld_start -Wl,--hash-style=sysv \
    -Wl,-Bsymbolic -Wl,-z,now -o "$out/ld.astia.so" "$out"/obj/*.o

echo "ld: built $out/ld.astia.so"
