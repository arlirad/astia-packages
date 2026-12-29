#!/bin/sh
# Cross-build libdrm against the libc package's sysroot with Meson.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
arch=${ASTIA_ARCH:-x86_64}
clang=${CLANG:-clang}

if [ "$arch" != x86_64 ]; then
    echo "libdrm: only x86_64 is supported (got '$arch')" >&2
    exit 1
fi

target=x86_64-unknown-elf
arch_flags=-mno-red-zone
builtins_glob=libclang_rt.builtins-x86_64.a
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

resource_dir=$($clang --target="$target" -print-resource-dir)
builtins=$(find "$resource_dir" -name "$builtins_glob" -print -quit 2>/dev/null || true)
if [ -z "$builtins" ]; then
    echo "libdrm: clang compiler builtins not found" >&2
    exit 1
fi

for patch_file in "$root"/patches/*.patch; do
    echo "libdrm: applying $(basename "$patch_file")"
    (cd "$SOURCE" && patch -p1 --batch <"$patch_file")
done

mkdir -p "$WORK/bin" "$WORK/build"
wrapper=$WORK/bin/astia-cc
cat >"$wrapper" <<WRAP
#!/bin/sh
prefix=$PREFIX
resource=$resource_dir
builtins=$builtins
clang=$clang
link=1
for arg in "\$@"; do
    case "\$arg" in
        -c|-E|-S|-M|-MM) link=0 ;;
    esac
done
shared=0
for arg in "\$@"; do
    case "\$arg" in
        -shared|-Wl,-shared) shared=1 ;;
    esac
done
if [ "\$link" -eq 0 ]; then
    common="-ffreestanding -fno-builtin -fPIC -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags -nostdinc -isystem $root/include -isystem \$resource/include -isystem \$prefix/lib/include"
elif [ "\$shared" -eq 1 ]; then
    common="-nostdlib -Wl,-shared -Wl,-Bdynamic -Wl,--sysroot=\$prefix -L\$prefix/lib \$builtins"
else
    common="-nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,\$prefix/lib -Wl,--sysroot=\$prefix -L\$prefix/lib \$prefix/lib/crt0.o \$builtins \$prefix/lib/libc.so"
fi
exec \$clang --target=$target -D__linux__ -D__ASTIA__=1 -D_POSIX_C_SOURCE=200809L -D_GNU_SOURCE \$common "\$@"
WRAP
chmod +x "$wrapper"

cat >"$WORK/cross.txt" <<CROSS
[binaries]
c = '$wrapper'
ar = 'ar'
pkgconfig = 'pkg-config'
[properties]
needs_exe_wrapper = true
sys_root = '$PREFIX'
pkg_config_libdir = '$PREFIX/lib/pkgconfig'
[host_machine]
system = 'linux'
cpu_family = 'x86_64'
cpu = 'x86_64'
endian = 'little'
CROSS

PKG_CONFIG_LIBDIR="$PREFIX/lib/pkgconfig" PKG_CONFIG_SYSROOT_DIR="$PREFIX" \
meson setup "$WORK/build" "$SOURCE" \
    --cross-file "$WORK/cross.txt" \
    --wrap-mode=nodownload \
    --prefix=/ \
    --includedir=lib/include \
    --libdir=lib \
    --datadir=share \
    --sysconfdir=etc \
    -Db_lundef=false \
    -Dbuildtype=release \
    -Dtests=false \
    -Dintel=disabled \
    -Dradeon=disabled \
    -Damdgpu=disabled \
    -Dnouveau=disabled \
    -Dvmwgfx=disabled \
    -Domap=disabled \
    -Dexynos=disabled \
    -Dfreedreno=disabled \
    -Dtegra=disabled \
    -Dvc4=disabled \
    -Detnaviv=disabled \
    -Dcairo-tests=disabled \
    -Dman-pages=disabled \
    -Dvalgrind=disabled \
    -Dudev=false >"$WORK/setup.log" 2>&1 || {
        cat "$WORK/setup.log" >&2
        exit 1
    }

ninja -C "$WORK/build" -j "$jobs" >"$WORK/build.log" 2>&1 || {
    cat "$WORK/build.log" >&2
    exit 1
}
DESTDIR="$WORK/out" ninja -C "$WORK/build" install >"$WORK/install.log" 2>&1 || {
    cat "$WORK/install.log" >&2
    exit 1
}

test -f "$WORK/out/lib/libdrm.so.2"
test -f "$WORK/out/lib/include/libsync.h"
test -f "$WORK/out/lib/include/xf86drm.h"
test -f "$WORK/out/lib/pkgconfig/libdrm.pc"
readelf -d "$WORK/out/lib/libdrm.so.2" | grep -q 'SONAME.*libdrm\.so\.2'
echo "libdrm: built $WORK/out/lib/libdrm.so.2"
