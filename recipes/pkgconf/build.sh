#!/bin/sh
# Cross-build pkgconf for Astia.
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

mkdir -p "$build"
cat >"$build/astia-cc" <<WRAP
#!/bin/sh
case " \$* " in
  *" -c "*|*" -E "*|*" -S "*) runtime="" ;;
  *" -shared "*) runtime="-nostdlib -Wl,-shared -Wl,--sysroot=$sysroot" ;;
  *) runtime="-nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,$sysroot/lib -Wl,--sysroot=$sysroot $crt0 $builtins $sysroot/lib/libc.so" ;;
esac
exec $clang --target=$target -Wno-unused-command-line-argument -D_POSIX_C_SOURCE=200809L -D_GNU_SOURCE -ffreestanding -fno-builtin -fPIE -fno-stack-protector -fno-asynchronous-unwind-tables -mno-red-zone -nostdinc -isystem "$resource_dir/include" -isystem "$sysroot/lib/include" \$runtime -L"$sysroot/lib" "\$@"
WRAP
chmod +x "$build/astia-cc"

cd "$source"
CC="$build/astia-cc" ./configure \
    --host="$target" --build=x86_64-pc-linux-gnu --prefix=/ \
    --disable-shared --disable-nls \
    --with-system-libdir=/lib --with-system-includedir=/lib/include \
    --with-pkg-config-dir=/lib/pkgconfig:/share/pkgconfig \
    >"$build/configure.log" 2>&1

# The test programs link against libc functions Astia does not have yet
# (tmpfile), so build only the tool and stage the files it installs.
make -j "$jobs" pkgconf >"$build/make.log" 2>&1

install -d "$build/out/bin" "$build/out/share/aclocal" "$build/out/lib" \
    "$build/out/include"
install -m 0755 "$source/pkgconf" "$build/out/bin/pkgconf"
install -m 0644 "$source/pkg.m4" "$build/out/share/aclocal/pkg.m4"
install -m 0644 "$source/.libs/libpkgconf.a" "$build/out/lib/libpkgconf.a"
install -d "$build/out/include/pkgconf"
install -m 0644 "$source"/libpkgconf/*.h "$build/out/include/pkgconf/"

if [ ! -x "$build/out/bin/pkgconf" ]; then
    echo "pkgconf: expected binary missing" >&2
    exit 1
fi
