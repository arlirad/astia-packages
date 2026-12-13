#!/bin/sh
# Build libdbus for Astia from the upstream source tree.
#
# No upstream source is patched: config/ holds the Astia config.h and
# dbus-arch-deps.h that upstream's build system would generate by probing.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

root=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
sysroot=$PREFIX
clang=${CLANG:-clang}
arch=${ASTIA_ARCH:-x86_64}

case "$arch" in
    x86_64)
        target=x86_64-unknown-elf
        arch_flags=-mno-red-zone
        ;;
    aarch64)
        target=aarch64-unknown-elf
        arch_flags="-mno-outline-atomics -mstrict-align"
        ;;
    *)
        echo "libdbus: unknown ASTIA_ARCH '$arch'" >&2
        exit 1
        ;;
esac

out=$WORK/build

mkdir -p "$out/obj" "$out/lib"

resource_dir=$($clang --target="$target" -print-resource-dir)

objects=
while IFS= read -r source; do
    [ -n "$source" ] || continue

    name=$(basename "$source" .c)

    $clang --target="$target" -ffreestanding -fno-builtin -O2 -fPIC \
        -ftls-model=initial-exec $arch_flags \
        -fno-stack-protector -fno-asynchronous-unwind-tables \
        -nostdinc -isystem "$resource_dir/include" \
        -isystem "$sysroot/lib/include" -isystem "$sysroot/include" \
        -I "$SOURCE" -I "$SOURCE/dbus" -I "$root/config" \
        -DDBUS_COMPILATION=1 \
        -c "$SOURCE/$source" -o "$out/obj/$name.o"

    objects="$objects $out/obj/$name.o"
done <"$root/sources.txt"

# shellcheck disable=SC2086
$clang --target="$target" -nostdlib -fuse-ld=lld \
    -Wl,-shared -Wl,-Bdynamic -Wl,-soname,libdbus-1.so.3 -Wl,--no-undefined \
    -o "$out/lib/libdbus-1.so.3" $objects "$sysroot/lib/libc.so"
