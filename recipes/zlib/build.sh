#!/bin/sh
# Build zlib (static) for Astia against the libc package's sysroot.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
build=${WORK:?}/build
source=$SOURCE
sysroot=$PREFIX
crt0=${ASTIA_CRT0:-$sysroot/lib/crt0.o}
clang=${CLANG:-clang}
target=${ASTIA_TARGET:-x86_64-unknown-elf}
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

source=$(CDPATH= cd -- "$source" && pwd)
resource_dir=$("$clang" --target="$target" -print-resource-dir)
builtins=$(find "$resource_dir" -name "libclang_rt.builtins-x86_64.a" -print -quit)
if [ -z "$builtins" ]; then
    echo "zlib: clang compiler builtins not found" >&2
    exit 1
fi

mkdir -p "$build"

cat >"$build/astia-cc" <<WRAP
#!/bin/sh
case " \$* " in
  *" -c "*|*" -E "*|*" -S "*) runtime="" ;;
  *" -shared "*) runtime="-nostdlib -Wl,-shared -Wl,--sysroot=$sysroot" ;;
  *) runtime="-nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,$sysroot/lib -Wl,--sysroot=$sysroot $crt0 $builtins $sysroot/lib/libc.so" ;;
esac
exec $clang --target=$target -Wno-unused-command-line-argument -D_POSIX_C_SOURCE=200809L -ffreestanding -fno-builtin -fPIC -fno-stack-protector -fno-asynchronous-unwind-tables -mno-red-zone -nostdinc -isystem "$resource_dir/include" -isystem "$root/../common/overlay" -isystem "$sysroot/lib/include" \$runtime -L"$sysroot/lib" "\$@"
WRAP
chmod +x "$build/astia-cc"
launcher=${TMPDIR:-/tmp}/astia-zlib-cc-$(printf '%s' "$build" | sha256sum | awk '{print $1}')
ln -sfn "$build/astia-cc" "$launcher"

cd "$build"
CC="$launcher" CFLAGS="-O2" AR=ar RANLIB=ranlib \
    "$source/configure" --static --prefix="$build/out"

make -C "$build" -j "$jobs"
make -C "$build" install

if [ ! -f "$build/out/lib/libz.a" ]; then
    echo "zlib: expected library missing" >&2
    exit 1
fi
