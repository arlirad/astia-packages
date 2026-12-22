#!/bin/sh
# Cross-build pv (pipe viewer) for Astia against the libc package.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
source=$(CDPATH= cd -- "$SOURCE" && pwd)
sysroot=${PREFIX:?}
crt0=$sysroot/lib/crt0.o
arch=${ASTIA_ARCH:-x86_64}
case "$arch" in
    x86_64)
        target=${ASTIA_TARGET:-x86_64-unknown-elf}
        arch_flags=-mno-red-zone
        builtins_glob=libclang_rt.builtins-x86_64.a
        ;;
    aarch64)
        target=${ASTIA_TARGET:-aarch64-unknown-elf}
        arch_flags="-mno-outline-atomics -mstrict-align"
        builtins_glob=libclang_rt.builtins-aarch64.a
        ;;
    armv7)
        target=${ASTIA_TARGET:-armv7-linux-gnueabihf}
        arch_flags="-march=armv7-a -marm -mfloat-abi=soft"
        builtins_glob=libclang_rt.builtins-arm.a
        ;;
    i686)
        target=${ASTIA_TARGET:-i686-linux-gnu}
        arch_flags="-mstackrealign"
        builtins_glob=libclang_rt.builtins-i386.a
        # The i686 libc exports no math functions yet.
        extra_math=$WORK/build/math32.o
        ;;
    riscv64)
        target=${ASTIA_TARGET:-riscv64-unknown-elf}
        arch_flags="-march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0"
        builtins_glob=libclang_rt.builtins-riscv64.a
        link_flags="-fuse-ld=lld -Wl,--allow-shlib-undefined"
        ;;
    *) echo "pv: unknown ASTIA_ARCH '$arch'" >&2; exit 1 ;;
esac
clang=${CLANG:-clang}
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

[ -x "$source/configure" ] || {
    echo "pv: configure missing" >&2
    exit 1
}
[ -f "$crt0" ] || {
    echo "pv: Astia startup object missing: $crt0" >&2
    exit 1
}

resource_dir=$("$clang" --target="$target" -print-resource-dir)
builtins=$(find "$resource_dir" -name "$builtins_glob" -print -quit)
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
    echo "pv: clang compiler builtins not found" >&2
    exit 1
}

build=$WORK/build
rm -rf "$build"
mkdir -p "$build"

# The Astia libc has no getline() yet, and no nextafterl(); pv only uses the
# latter to compare a rate limit against the smallest positive long double.
cat >"$build/pv-prelude.h" <<'PRELUDE'
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/types.h>

static ssize_t astia_getline(char **lineptr, size_t *n, FILE *stream) {
    size_t length = 0;
    int character = EOF;

    if (*lineptr == NULL || *n == 0) {
        *n = 128;
        *lineptr = malloc(*n);
        if (*lineptr == NULL)
            return -1;
    }
    while ((character = fgetc(stream)) != EOF) {
        if (length + 1 >= *n) {
            size_t capacity = *n * 2;
            char *grown = realloc(*lineptr, capacity);
            if (grown == NULL)
                return -1;
            *lineptr = grown;
            *n = capacity;
        }
        (*lineptr)[length++] = (char) character;
        if (character == '\n')
            break;
    }
    if (length == 0 && character == EOF)
        return -1;
    (*lineptr)[length] = '\0';
    return (ssize_t) length;
}
#define getline astia_getline
static long double astia_nextafterl(long double from, long double to) {
    return (long double) nextafter((double) from, (double) to);
}
#define nextafterl astia_nextafterl
PRELUDE

cat >"$build/astia-cc" <<WRAP
#!/bin/sh
exec $clang --target=$target -D_POSIX_C_SOURCE=200809L -ffreestanding \
-fno-builtin -fPIE -fno-stack-protector -fno-asynchronous-unwind-tables \
$arch_flags -nostdinc -include "$build/pv-prelude.h" \
-isystem "$resource_dir/include" -isystem "$sysroot/lib/include" \
-L"$sysroot/lib" "\$@"
WRAP
chmod +x "$build/astia-cc"

if [ -n "${extra_math:-}" ]; then
    "$build/astia-cc" -c "$root/../common/compat/math32.c" -o "$extra_math"
fi

cat >"$build/config.site" <<'SITE'
ac_cv_func_malloc_0_nonnull=yes
ac_cv_func_realloc_0_nonnull=yes
SITE

cd "$build"
CC=$build/astia-cc
CFLAGS=-O2
LDFLAGS="-nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,$sysroot/lib -Wl,--allow-shlib-undefined"
LIBS="$crt0 $builtins -Wl,--no-as-needed $sysroot/lib/libc.so ${extra_math:-}"
export CC CFLAGS LDFLAGS LIBS

CONFIG_SITE="$build/config.site" \
    "$source/configure" \
    --host="$target" --build=x86_64-pc-linux-gnu --prefix=/usr \
    --disable-nls \
    CC="$CC" CFLAGS="$CFLAGS" LDFLAGS="$LDFLAGS" LIBS="$LIBS"

make -j"$jobs"

test -f "$build/pv" || {
    echo "pv: build did not produce pv" >&2
    exit 1
}
