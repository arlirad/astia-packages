#!/bin/sh
# Build xxd (the standalone Vim hex dumper) for Astia.
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"
source=$SOURCE
sysroot=$PREFIX
crt0=${ASTIA_CRT0:-$sysroot/lib/crt0.o}
clang=${CLANG:-clang}
arch=${ASTIA_ARCH:-x86_64}
case "$arch" in
    x86_64)
        target=${ASTIA_TARGET:-x86_64-unknown-elf}
        arch_flags=-mno-red-zone
        builtins_glob=libclang_rt.builtins-x86_64.a
        link_flags=
        ;;
    aarch64)
        target=${ASTIA_TARGET:-aarch64-unknown-elf}
        arch_flags="-mno-outline-atomics -mstrict-align"
        builtins_glob=libclang_rt.builtins-aarch64.a
        link_flags=-fuse-ld=lld
        ;;
    *) echo "xxd: unknown ASTIA_ARCH '$arch'" >&2; exit 1 ;;
esac

build=${WORK:?}/build

if [ ! -f "$source/src/xxd/xxd.c" ]; then
    echo "xxd: source is missing src/xxd/xxd.c" >&2
    exit 1
fi

resource_dir=$("$clang" --target="$target" -print-resource-dir)
builtins=$(find "$resource_dir" -name "$builtins_glob" -print -quit 2>/dev/null || true)
if [ -z "$builtins" ] && [ "$arch" = aarch64 ]; then
    builtins=$(aarch64-linux-gnu-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ]; then
    echo "xxd: clang compiler builtins not found" >&2
    exit 1
fi

mkdir -p "$build"

"$clang" --target="$target" -D_POSIX_C_SOURCE=200809L -ffreestanding -fno-builtin \
    -fPIE -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags \
    -nostdinc -isystem "$resource_dir/include" -isystem "$root/../common/overlay" \
    -isystem "$sysroot/lib/include" -c "$source/src/xxd/xxd.c" -o "$build/xxd.o"
"$clang" $link_flags --target="$target" -nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start \
    -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,"$sysroot/lib" \
    -o "$build/xxd" "$crt0" "$build/xxd.o" "$builtins" \
    "$sysroot/lib/libc.so"

if command -v readelf >/dev/null 2>&1; then
    readelf -d "$build/xxd" | grep -q 'NEEDED.*libc\.so' || {
        echo "xxd: the binary is not linked against libc.so" >&2
        exit 1
    }
fi
