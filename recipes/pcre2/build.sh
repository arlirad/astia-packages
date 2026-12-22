#!/bin/sh
# Cross-build PCRE2 for Astia against the libc package.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

source=$(CDPATH= cd -- "$SOURCE" && pwd)
build=$WORK/build
out=$build/out
sysroot=$PREFIX
clang=${CLANG:-clang}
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
    *) echo "pcre2: unknown ASTIA_ARCH '$arch'" >&2; exit 1 ;;
esac
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

log() { echo "pcre2: $*"; }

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
[ -n "$builtins" ] || { echo "clang builtins archive missing" >&2; exit 1; }

rm -rf "$build"
mkdir -p "$build/stubs"

for stub in dl rt pthread util; do
    ar rcs "$build/stubs/lib$stub.a"
done

cat >"$build/astia-cc" <<WRAP
#!/bin/sh
link=1
shared=0
for argument in "\$@"; do
    case "\$argument" in
        -c|-E|-S|-M|-MM) link=0 ;;
        -shared|-r) shared=1 ;;
    esac
done
common="--target=$target -ffreestanding -fno-builtin -fPIE -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags -nostdinc -isystem $resource_dir/include -isystem $sysroot/lib/include -L$sysroot/lib -L$build/stubs"
if [ "\$link" -eq 0 ]; then
    exec $clang \$common "\$@"
fi
if [ "\$shared" -eq 1 ]; then
    exec $clang \$common -nostdlib "\$@"
fi
exec $clang \$common -nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,$sysroot/lib "\$@" $sysroot/lib/crt0.o $sysroot/lib/libc.so $builtins
WRAP
chmod +x "$build/astia-cc"

cd "$build"
CONFIG_SITE=/dev/null \
CC="$build/astia-cc" \
CFLAGS="-O2" \
LDFLAGS="-nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,$sysroot/lib -Wl,--allow-shlib-undefined" \
LIBS="" \
    "$source/configure" \
        --host="$target" \
        --build=x86_64-pc-linux-gnu \
        --prefix=/ \
        --disable-shared \
        --enable-static \
        --enable-pcre2-8 \
        --disable-pcre2-16 \
        --disable-pcre2-32 \
        --disable-jit \
        --disable-pcre2grep-callout \
        --disable-pcre2grep-jit \
        >"$build/configure.log" 2>&1

make -j "$jobs" >"$build/make.log" 2>&1
make install DESTDIR="$out" >"$build/install.log" 2>&1

test -f "$out/lib/libpcre2-8.a" || { echo "libpcre2-8.a missing" >&2; exit 1; }
log "built $(du -h "$out/lib/libpcre2-8.a" | cut -f1) libpcre2-8.a"
