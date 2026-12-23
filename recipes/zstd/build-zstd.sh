#!/bin/sh
# Cross-build zstd.  The project has no configure: its Makefile probes the
# compiler for pthread/zlib/lzma/lz4 support, which the wrapper answers.
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
source=${SOURCE:?}
sysroot=${ASTIA_SYSROOT:?}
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
    i686)
        target=${ASTIA_TARGET:-i686-linux-gnu}
        arch_flags="-mstackrealign"
        builtins_glob=libclang_rt.builtins-i386.a
        link_flags=-fuse-ld=lld
        # The i686 libc has no qsort_r(); use zstd's portable qsort() path.
        extra_cflags=-DZDICT_QSORT=0
        ;;
    armv7)
        target=${ASTIA_TARGET:-armv7-linux-gnueabihf}
        arch_flags="-march=armv7-a -marm -mfloat-abi=soft"
        builtins_glob=libclang_rt.builtins-arm.a
        link_flags=-fuse-ld=lld
        # The armv7 libc has no qsort_r(); use zstd's portable qsort() path.
        extra_cflags=-DZDICT_QSORT=0
        ;;
    riscv64)
        target=${ASTIA_TARGET:-riscv64-unknown-elf}
        arch_flags="-march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0"
        builtins_glob=libclang_rt.builtins-riscv64.a
        link_flags="-fuse-ld=lld -Wl,--allow-shlib-undefined"
        ;;
    *) echo "zstd: unknown ASTIA_ARCH '$arch'" >&2; exit 1 ;;
esac

jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}
build=${WORK:?}/build

source=$(CDPATH= cd -- "$source" && pwd)

if [ ! -f "$source/programs/Makefile" ]; then
    echo "zstd: programs/Makefile missing" >&2
    exit 1
fi
if [ ! -f "$crt0" ]; then
    echo "zstd: Astia startup object missing: $crt0" >&2
    exit 1
fi

resource_dir=$("$clang" --target="$target" -print-resource-dir)
builtins=$(find "$resource_dir" -name "$builtins_glob" -print -quit 2>/dev/null || true)
if [ -z "$builtins" ] && [ "$arch" = aarch64 ]; then
    builtins=$(aarch64-linux-gnu-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ] && [ "$arch" = riscv64 ] &&
    command -v riscv64-linux-gnu-gcc >/dev/null 2>&1; then
    builtins=$(riscv64-linux-gnu-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ] && [ "$arch" = armv7 ] &&
    command -v arm-none-eabi-gcc >/dev/null 2>&1; then
    builtins=$(arm-none-eabi-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ]; then
    echo "zstd: clang compiler builtins not found" >&2
    exit 1
fi

mkdir -p "$build"
compat=$root/../common/compat
overlay=$root/../common/overlay

sed -e "s|@CLANG@|$clang|g" \
    -e "s|@TARGET@|$target|g" \
    -e "s|@RESOURCE@|$resource_dir/include|g" \
    -e "s|@OVERLAY@|$overlay|g" \
    -e "s|@SYSROOT@|$sysroot|g" \
    -e "s|@BUILD@|$build|g" \
    -e "s|@CRT0@|$crt0|g" \
    -e "s|@BUILTINS@|$builtins|g" \
    -e "s|@ARCH_FLAGS@|$arch_flags|g" \
    "$root/astia-cc.in" >"$build/astia-cc"
chmod +x "$build/astia-cc"
launcher=${TMPDIR:-/tmp}/astia-zstd-cc-$(printf '%s' "$build" | sha256sum | awk '{print $1}')
ln -sfn "$build/astia-cc" "$launcher"

"$clang" $link_flags --target="$target" -D_POSIX_C_SOURCE=200809L -ffreestanding -fno-builtin \
    -fPIE -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags \
    -nostdinc -isystem "$resource_dir/include" -isystem "$overlay" \
    -isystem "$sysroot/lib/include" -isystem "$compat" \
    -c "$compat/shims.c" -o "$build/shims.o"

make -C "$source/programs" -j "$jobs" zstd \
    CC="$launcher" \
    CFLAGS="-O2 ${extra_cflags:-}" \
    LDFLAGS="$link_flags -Wl,-rpath-link,$sysroot/lib" \
    HAVE_PTHREAD=0 HAVE_ZLIB=0 HAVE_LZMA=0 HAVE_LZ4=0

if [ ! -f "$source/programs/zstd" ]; then
    echo "zstd: expected build output missing" >&2
    exit 1
fi

if command -v readelf >/dev/null 2>&1; then
    readelf -d "$source/programs/zstd" | grep -q 'NEEDED.*libc\.so' || {
        echo "zstd: the binary is not linked against libc.so" >&2
        exit 1
    }
    readelf -l "$source/programs/zstd" | grep -q '/lib/ld.astia.so' || {
        echo "zstd: the binary does not carry /lib/ld.astia.so" >&2
        exit 1
    }
fi
