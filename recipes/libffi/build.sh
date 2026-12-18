#!/bin/sh
# Build libffi (static) for Astia against the libc package's sysroot.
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
    *)
        # libffi needs a configure.host/ABI port per architecture; only
        # x86_64 has been piloted against Astia so far.
        echo "libffi: ASTIA_ARCH '$arch' is not supported yet (x86_64 only)" >&2
        exit 1
        ;;
esac
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

# The libc package installs headers under lib/include; a raw sysroot keeps
# them under include/.
if [ -d "$sysroot/lib/include" ]; then
    sysinclude=$sysroot/lib/include
else
    sysinclude=$sysroot/include
fi

source=$(CDPATH= cd -- "$source" && pwd)
resource_dir=$("$clang" --target="$target" -print-resource-dir)
builtins=$(find "$resource_dir" -name "$builtins_glob" -print -quit 2>/dev/null || true)
if [ -z "$builtins" ]; then
    echo "libffi: clang compiler builtins not found" >&2
    exit 1
fi

# Astia's heap is not executable; libffi's bare-metal fallback assumes it is.
for patch_file in "$root"/patches/*.patch; do
    [ -e "$patch_file" ] || break
    echo "libffi: applying $(basename "$patch_file")"
    (cd "$source" && patch -p1 --batch <"$patch_file")
done

mkdir -p "$build"

cat >"$build/astia-cc" <<WRAP
#!/bin/sh
case " \$* " in
  *" -c "*|*" -E "*|*" -S "*) runtime="" ;;
  *" -shared "*) runtime="-nostdlib -Wl,-shared -Wl,--sysroot=$sysroot" ;;
  *) runtime="-nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,$sysroot/lib -Wl,--sysroot=$sysroot $crt0 $builtins $sysroot/lib/libc.so" ;;
esac
exec $clang $link_flags --target=$target -Wno-unused-command-line-argument -D_POSIX_C_SOURCE=200809L -ffreestanding -fno-builtin -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags -nostdinc -isystem "$resource_dir/include" -isystem "$root/../common/overlay" -isystem "$sysinclude" \$runtime -L"$sysroot/lib" "\$@"
WRAP
chmod +x "$build/astia-cc"
launcher=${TMPDIR:-/tmp}/astia-libffi-cc-$(printf '%s' "$build" | sha256sum | awk '{print $1}')
ln -sfn "$build/astia-cc" "$launcher"

cd "$build"
# The endianness probe is a run test, which a cross build cannot execute.
ac_cv_c_bigendian=no \
CC="$launcher" CFLAGS="-O2 -fno-pic -fno-pie" \
    "$source/configure" \
    --host="$target" \
    --build=x86_64-pc-linux-gnu \
    --prefix="$build/out" \
    --disable-shared \
    --disable-docs

# configure's link tests need crt0/libc, but libtool refuses to build
# libffi.la from those non-libtool objects; the library itself does not link.
sed -i 's|^LDFLAGS = .*|LDFLAGS =|; s|^LIBS = .*|LIBS =|' "$build/Makefile"

make -C "$build" -j "$jobs"
make -C "$build" install

# The pc file records the throwaway build prefix; describe the installed
# layout instead (the package root is /, headers live under lib/include).
sed -i 's|^prefix=.*|prefix=/|; s|^includedir=.*|includedir=${prefix}/lib/include|' \
    "$build/out/lib/pkgconfig/libffi.pc"

if [ ! -f "$build/out/lib/libffi.a" ]; then
    echo "libffi: expected library missing" >&2
    exit 1
fi
