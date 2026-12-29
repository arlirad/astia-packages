#!/bin/sh
# Cross-build the Khronos Vulkan loader against the Astia sysroot.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
arch=${ASTIA_ARCH:-x86_64}
clang=${CLANG:-clang}

if [ "$arch" != x86_64 ]; then
    echo "vulkan-loader: only x86_64 is supported (got '$arch')" >&2
    exit 1
fi

target=x86_64-unknown-elf
arch_flags=-mno-red-zone
builtins_glob=libclang_rt.builtins-x86_64.a
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

resource_dir=$($clang --target="$target" -print-resource-dir)
builtins=$(find "$resource_dir" -name "$builtins_glob" -print -quit 2>/dev/null || true)
if [ -z "$builtins" ]; then
    echo "vulkan-loader: clang compiler builtins not found" >&2
    exit 1
fi

# Astia libc lacks link.h/dladdr and requires C11 headers.
for patch_file in "$root"/patches/*.patch; do
    echo "vulkan-loader: applying $(basename "$patch_file")"
    (cd "$SOURCE" && patch -p1 --batch <"$patch_file")
done

mkdir -p "$WORK/bin" "$WORK/build" "$WORK/install"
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
    common="-ffreestanding -fno-builtin -fPIC -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags -nostdinc -isystem \$resource/include -isystem \$prefix/lib/include"
elif [ "\$shared" -eq 1 ]; then
    common="-nostdlib -Wl,-shared -Wl,-Bdynamic -Wl,--sysroot=\$prefix -L\$prefix/lib \$builtins"
else
    common="-nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,\$prefix/lib -Wl,--sysroot=\$prefix -L\$prefix/lib \$prefix/lib/crt0.o \$builtins \$prefix/lib/libc.so"
fi
exec \$clang --target=$target -D__linux__ -D_POSIX_C_SOURCE=200809L -D_GNU_SOURCE \$common "\$@"
WRAP
chmod +x "$wrapper"

cat >"$WORK/toolchain.cmake" <<TOOLCHAIN
set(CMAKE_SYSTEM_NAME Linux)
set(CMAKE_SYSTEM_PROCESSOR x86_64)
set(CMAKE_C_COMPILER "$wrapper")
set(CMAKE_AR ar)
set(CMAKE_RANLIB ranlib)
set(CMAKE_FIND_ROOT_PATH "$PREFIX")
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)
set(CMAKE_TRY_COMPILE_TARGET_TYPE EXECUTABLE)
set(CMAKE_C_FLAGS_INIT "-Wno-unused-command-line-argument")
TOOLCHAIN

PKG_CONFIG_LIBDIR="$PREFIX/lib/pkgconfig" PKG_CONFIG_SYSROOT_DIR="$PREFIX" \
cmake -S "$SOURCE" -B "$WORK/build" -G Ninja \
    -DCMAKE_TOOLCHAIN_FILE="$WORK/toolchain.cmake" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX="$WORK/install" \
    -DCMAKE_INSTALL_LIBDIR=lib \
    -DCMAKE_INSTALL_INCLUDEDIR=lib/include \
    -DCMAKE_INSTALL_DATADIR=share \
    -DCMAKE_INSTALL_SYSCONFDIR=etc \
    -DCMAKE_PREFIX_PATH="$PREFIX" \
    -DSYSCONFDIR=/etc \
    -DFALLBACK_CONFIG_DIRS=/etc/xdg \
    -DFALLBACK_DATA_DIRS=/share:/usr/share \
    -DBUILD_TESTS=OFF \
    -DBUILD_WSI_XCB_SUPPORT=OFF \
    -DBUILD_WSI_XLIB_SUPPORT=OFF \
    -DBUILD_WSI_XLIB_XRANDR_SUPPORT=OFF \
    -DBUILD_WSI_WAYLAND_SUPPORT=ON \
    -DBUILD_WSI_DIRECTFB_SUPPORT=OFF \
    -DBUILD_WERROR=OFF \
    -DUSE_GAS=OFF >"$WORK/config.log" 2>&1 || {
        cat "$WORK/config.log" >&2
        exit 1
    }

cmake --build "$WORK/build" --parallel "$jobs" >"$WORK/build.log" 2>&1 || {
    cat "$WORK/build.log" >&2
    exit 1
}
cmake --install "$WORK/build" >"$WORK/install.log" 2>&1 || {
    cat "$WORK/install.log" >&2
    exit 1
}

lib=$WORK/install/lib/libvulkan.so.1.4.363
test -f "$lib"
readelf -d "$lib" | grep -q 'SONAME.*libvulkan\.so\.1'

out=$WORK/out
mkdir -p "$out/lib/pkgconfig"
cp "$lib" "$out/lib/libvulkan.so.1"
cp "$lib" "$out/lib/libvulkan.so"
cp "$WORK/install/lib/pkgconfig/vulkan.pc" "$out/lib/pkgconfig/vulkan.pc"
sed -i \
    -e 's|^prefix=.*|prefix=/|' \
    -e 's|^includedir=.*|includedir=${prefix}/lib/include|' \
    -e 's|^libdir=.*|libdir=${prefix}/lib|' \
    "$out/lib/pkgconfig/vulkan.pc"

test -f "$out/lib/pkgconfig/vulkan.pc"
echo "vulkan-loader: built $out/lib/libvulkan.so.1"
