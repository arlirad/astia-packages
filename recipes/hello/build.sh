#!/bin/sh
# Build the in-tree hello example against the libc package's sysroot.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

sysroot=$PREFIX
crt0=$sysroot/lib/crt0.o
clang=${CLANG:-clang}
arch=${ASTIA_ARCH:-x86_64}

case "$arch" in
    x86_64)
        target=${ASTIA_TARGET:-x86_64-unknown-elf}
        arch_flags=-mno-red-zone
        builtins_glob=libclang_rt.builtins-x86_64.a
        link_flags=
        ;;
    i686)
        target=${ASTIA_TARGET:-i686-linux-gnu}
        arch_flags=-mstackrealign
        builtins_glob=libclang_rt.builtins-i386.a
        link_flags=-fuse-ld=lld
        ;;
    riscv64)
        target=${ASTIA_TARGET:-riscv64-unknown-elf}
        arch_flags="-march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0"
        builtins_glob=libclang_rt.builtins-riscv64.a
        link_flags=-fuse-ld=lld
        ;;
    ppc32)
        # Link through the Linux triple so clang invokes ld.lld directly
        # instead of delegating to the host GCC; -U__linux__ keeps the
        # freestanding Astia headers on their non-Linux paths.
        target=${ASTIA_TARGET:-powerpc-linux-gnu}
        arch_flags="-m32 -mbig-endian -mno-altivec -mno-vsx -msoft-float -mabi=ibmlongdouble -U__linux__ -U__linux"
        builtins_glob=libclang_rt.builtins-powerpc.a
        link_flags=-fuse-ld=lld
        # The ppc32 crt0 is not position independent.
        pie_flags=-Wl,--no-pie
        # libc.so leaves the IBM double-double long double helpers to the
        # program; the ppc32 softfp archive (installed by libc) provides them.
        softfp=$sysroot/lib/libsoftfp-ppc32.a
        ;;
    *) echo "hello: unknown ASTIA_ARCH '$arch'" >&2; exit 1 ;;
esac
pie_flags=${pie_flags:--Wl,-pie}
softfp=${softfp:-}

[ -f "$crt0" ] || {
    echo "hello: Astia startup object missing: $crt0" >&2
    exit 1
}

resource_dir=$("$clang" --target="$target" -print-resource-dir)
builtins=$(find "$resource_dir" -name "$builtins_glob" -print -quit)
if [ -z "$builtins" ] && [ "$arch" = riscv64 ]; then
    builtins=$(riscv64-linux-gnu-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ] && [ "$arch" = ppc32 ]; then
    builtins=$(powerpc-elf-gcc -print-libgcc-file-name)
fi
[ -n "$builtins" ] || {
    echo "hello: clang compiler builtins not found" >&2
    exit 1
}

build=$WORK/build
rm -rf "$build"
mkdir -p "$build/bin"

flags="--target=$target -ffreestanding -fno-builtin -fPIE \
-fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags \
-nostdinc -isystem $resource_dir/include -isystem $sysroot/lib/include"

$clang $flags -c "$SOURCE/src/hello.c" -o "$build/hello.o"

$clang $link_flags $flags -nostdlib -nostartfiles -nodefaultlibs \
    -Wl,-Bdynamic $pie_flags -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so \
    -Wl,-rpath-link,"$sysroot/lib" -Wl,--allow-shlib-undefined \
    -o "$build/bin/hello" \
    "$crt0" "$build/hello.o" "$sysroot/lib/libc.so" "$softfp" "$builtins"

test -x "$build/bin/hello" || {
    echo "hello: expected binary missing" >&2
    exit 1
}
