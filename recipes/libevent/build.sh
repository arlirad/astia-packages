#!/bin/sh
# Build libevent for Astia against the libc package's sysroot.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
build=${WORK:?}/build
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
    *) echo "libevent: unknown ASTIA_ARCH '$arch'" >&2; exit 1 ;;
esac

jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

source=$(CDPATH= cd -- "$source" && pwd)
resource_dir=$("$clang" --target="$target" -print-resource-dir)
builtins=$(find "$resource_dir" -name "$builtins_glob" -print -quit 2>/dev/null || true)
if [ -z "$builtins" ] && [ "$arch" = aarch64 ]; then
    builtins=$(aarch64-linux-gnu-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ] && [ "$arch" = riscv64 ] &&
    command -v riscv64-linux-gnu-gcc >/dev/null 2>&1; then
    builtins=$(riscv64-linux-gnu-gcc -print-libgcc-file-name)
fi

mkdir -p "$build"

cat >"$build/astia-cc" <<WRAP
#!/bin/sh
case " \$* " in
  *" -c "*|*" -E "*|*" -S "*) runtime="" ;;
  *" -shared "*) runtime="" ;;
  *) runtime="-nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,$sysroot/lib $crt0 $builtins $sysroot/lib/libc.so" ;;
esac
exec $clang $link_flags --target=$target -Wno-unused-command-line-argument -D_POSIX_C_SOURCE=200809L -ffreestanding -fno-builtin -fPIE -ftls-model=initial-exec -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags -nostdinc -isystem $resource_dir/include -isystem "$root/../common/overlay" -isystem $sysroot/lib/include \$runtime -L"$sysroot/lib" "\$@"
WRAP
chmod +x "$build/astia-cc"
launcher=${TMPDIR:-/tmp}/astia-libevent-cc-$(printf '%s' "$build" | sha256sum | awk '{print $1}')
ln -sfn "$build/astia-cc" "$launcher"

cd "$build"
CC="$launcher" CFLAGS="-O2" \
    "$source/configure" \
    --host="$target" --build=x86_64-pc-linux-gnu --prefix=/usr \
    --disable-shared --disable-openssl --disable-thread-support \
    --disable-samples --disable-tests --disable-libevent-regress

make -C "$build" -j "$jobs"

mkdir -p "$build/out/lib" "$build/out/include"
cp "$build"/.libs/libevent*.a "$build/out/lib/"
cp -a "$build/include/event2" "$build/out/include/"
cp -a "$source/include/event2/"*.h "$build/out/include/event2/" 2>/dev/null || true
# libevent 2.x still installs its 1.4 compatibility headers; tmux and other
# portables include <event.h> rather than <event2/event.h>.
for header in event.h evdns.h evhttp.h evrpc.h evutil.h; do
    cp "$source/include/$header" "$build/out/include/" 2>/dev/null || true
done
