#!/bin/sh
# Cross-build Info-ZIP unzip for Astia against the libc package.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

source=$(CDPATH= cd -- "$SOURCE" && pwd)
sysroot=${PREFIX:?}
crt0=$sysroot/lib/crt0.o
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
    armv7)
        target=${ASTIA_TARGET:-armv7-linux-gnueabihf}
        arch_flags="-march=armv7-a -marm -mfloat-abi=soft"
        builtins_glob=libclang_rt.builtins-arm.a
        link_flags=-fuse-ld=lld
        ;;
    i686)
        target=${ASTIA_TARGET:-i686-linux-gnu}
        arch_flags="-mstackrealign"
        builtins_glob=libclang_rt.builtins-i386.a
        link_flags=-fuse-ld=lld
        ;;
    riscv64)
        target=${ASTIA_TARGET:-riscv64-unknown-elf}
        arch_flags="-march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0"
        builtins_glob=libclang_rt.builtins-riscv64.a
        link_flags="-fuse-ld=lld -Wl,--allow-shlib-undefined"
        ;;
    *) echo "unzip: unknown ASTIA_ARCH '$arch'" >&2; exit 1 ;;
esac

clang=${CLANG:-clang}
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

[ -x "$source/unix/Makefile" ] || [ -f "$source/unix/Makefile" ] || {
    echo "unzip: unix/Makefile missing" >&2
    exit 1
}
[ -f "$crt0" ] || {
    echo "unzip: Astia startup object missing: $crt0" >&2
    exit 1
}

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
[ -n "$builtins" ] || {
    echo "unzip: clang compiler builtins not found" >&2
    exit 1
}

build=$WORK/build
rm -rf "$build"
mkdir -p "$build"

# The Astia libc has no timezone global; Info-ZIP only uses it to adjust
# DOS timestamps, and the system zone is UTC, so provide a zero-valued one.
cat >"$build/unzip-prelude.h" <<'PRELUDE'
#include <time.h>
#include <utime.h>
static time_t astia_timezone;
#define timezone astia_timezone
#define utime(path, buf) utime(path, (const struct utimbuf *)(buf))
PRELUDE

cat >"$build/astia-cc" <<WRAP
#!/bin/sh
exec $clang $link_flags --target=$target -D_POSIX_C_SOURCE=200809L -ffreestanding \
-fno-builtin -fPIE -fno-stack-protector -fno-asynchronous-unwind-tables \
$arch_flags -nostdinc -include "$build/unzip-prelude.h" \
-isystem "$resource_dir/include" -isystem "$sysroot/lib/include" \
-L"$sysroot/lib" "\$@"
WRAP
chmod +x "$build/astia-cc"

cd "$source"
make -j"$jobs" -f unix/Makefile unzip \
    CC="$build/astia-cc" LD="$build/astia-cc" \
    CFLAGS="-O2 -DSYSV -DMODERN -DNO_LCHMOD" \
    LFLAGS1="-nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start \
-Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,$sysroot/lib" \
    LF2="$crt0 $sysroot/lib/libc.so $builtins -Wl,--no-as-needed -s"

test -x "$source/unzip" || {
    echo "unzip: build did not produce unzip" >&2
    exit 1
}
cp "$source/unzip" "$WORK/unzip"
