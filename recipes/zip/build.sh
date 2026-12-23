#!/bin/sh
# Cross-build Info-ZIP zip for Astia against the libc package.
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
        ;;
    riscv64)
        target=${ASTIA_TARGET:-riscv64-unknown-elf}
        arch_flags="-march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0"
        builtins_glob=libclang_rt.builtins-riscv64.a
        link_flags="-fuse-ld=lld -Wl,--allow-shlib-undefined"
        ;;
    *) echo "zip: unknown ASTIA_ARCH '$arch'" >&2; exit 1 ;;
esac
clang=${CLANG:-clang}
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

[ -f "$source/unix/Makefile" ] || {
    echo "zip: unix/Makefile missing" >&2
    exit 1
}
[ -f "$crt0" ] || {
    echo "zip: Astia startup object missing: $crt0" >&2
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
    echo "zip: clang compiler builtins not found" >&2
    exit 1
}

build=$WORK/build
rm -rf "$build"
mkdir -p "$build"

# The Astia libc has no timezone global; zip uses it for DOS timestamps and
# the system zone is UTC, so a zero-valued definition is correct here.
cat >"$build/zip-prelude.h" <<'PRELUDE'
#include <time.h>
static time_t astia_timezone;
#define timezone astia_timezone
PRELUDE

cat >"$build/astia-cc" <<WRAP
#!/bin/sh
exec $clang --target=$target -D_POSIX_C_SOURCE=200809L -ffreestanding \
-fno-builtin -fPIE -fno-stack-protector -fno-asynchronous-unwind-tables \
$arch_flags -nostdinc -include "$build/zip-prelude.h" \
-isystem "$resource_dir/include" -isystem "$sysroot/lib/include" \
-L"$sysroot/lib" "\$@"
WRAP
chmod +x "$build/astia-cc"

cd "$source"
make -j"$jobs" -f unix/Makefile zip \
    CC="$build/astia-cc" LD="$build/astia-cc" \
    CFLAGS="-O2 -I. -DUNIX -DSYSV -DMODERN" \
    LFLAGS1="-nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start \
-Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,$sysroot/lib \
-Wl,--allow-shlib-undefined" \
    LFLAGS2="$crt0 $sysroot/lib/libc.so $builtins -Wl,--no-as-needed -s"

test -x "$source/zip" || {
    echo "zip: build did not produce zip" >&2
    exit 1
}
cp "$source/zip" "$WORK/zip"
