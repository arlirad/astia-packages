#!/bin/sh
# Cross-build htop for Astia.  The ncurses package is narrow-character and
# Astia has no libcap/libsensors/hwloc, so the optional backends stay off.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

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
# Point configure at the package's narrow ncurses instead of letting the
# host pkg-config pick its own libncursesw.
CC="$build/astia-cc" PKG_CONFIG=false \
    CURSES_CFLAGS="-I$sysroot/lib/include" CURSES_LIBS="-L$sysroot/lib -lncurses -ltinfo" \
    ./configure \
    --host="$target" --build=x86_64-pc-linux-gnu --prefix=/ \
    --disable-unicode --disable-affinity --disable-hwloc \
    --disable-capabilities --disable-sensors \
    >"$build/configure.log" 2>&1

make -j "$jobs" >"$build/make.log" 2>&1
make install DESTDIR="$build/out" >>"$build/install.log" 2>&1

if [ ! -x "$build/out/bin/htop" ]; then
    echo "htop: expected binary missing" >&2
    exit 1
fi
