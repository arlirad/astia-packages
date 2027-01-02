#!/bin/sh
# Cross-build the upstream Vulkan Cube Wayland demo for Astia.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
arch=${ASTIA_ARCH:-x86_64}
clang=${CLANG:-clang}

if [ "$arch" != x86_64 ]; then
    echo "vkcube: only x86_64 is supported (got '$arch')" >&2
    exit 1
fi

target=x86_64-unknown-elf
arch_flags=-mno-red-zone
resource=$($clang --target="$target" -print-resource-dir)
builtins=$(find "$resource" -name libclang_rt.builtins-x86_64.a -print -quit 2>/dev/null || true)
if [ -z "$builtins" ]; then
    echo "vkcube: clang compiler builtins not found" >&2
    exit 1
fi

scanner=${WAYLAND_SCANNER:-wayland-scanner}
if ! command -v "$scanner" >/dev/null 2>&1; then
    echo "vkcube: wayland-scanner not found in PATH" >&2
    exit 1
fi

gen=$WORK/gen
obj=$WORK/obj
out=$WORK/out
mkdir -p "$gen" "$obj" "$out/bin"

"$scanner" private-code "$PREFIX/share/wayland/wayland.xml" \
    "$gen/wayland-client.c"
"$scanner" client-header \
    "$PREFIX/share/wayland-protocols/stable/xdg-shell/xdg-shell.xml" \
    "$gen/xdg-shell-client-header.h"
"$scanner" private-code \
    "$PREFIX/share/wayland-protocols/stable/xdg-shell/xdg-shell.xml" \
    "$gen/xdg-shell-code.c"
"$scanner" client-header \
    "$PREFIX/share/wayland-protocols/unstable/xdg-decoration/xdg-decoration-unstable-v1.xml" \
    "$gen/xdg-decoration-client-header.h"
"$scanner" private-code \
    "$PREFIX/share/wayland-protocols/unstable/xdg-decoration/xdg-decoration-unstable-v1.xml" \
    "$gen/xdg-decoration-code.c"

cflags="--target=$target -D__linux__ -D_POSIX_C_SOURCE=200809L \
    -DM_PI=3.14159265358979323846 -ffreestanding -fno-builtin -fPIE \
    -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags -nostdinc \
    -isystem $resource/include -isystem $PREFIX/lib/include \
    -I$root/compat -I$SOURCE/cube -I$gen"

for source in \
    "$SOURCE/cube/cube.c" \
    "$gen/wayland-client.c" \
    "$gen/xdg-shell-code.c" \
    "$gen/xdg-decoration-code.c"; do
    object=$obj/$(basename "$source" .c).o
    # shellcheck disable=SC2086
    $clang $cflags -DVK_USE_PLATFORM_WAYLAND_KHR -c "$source" -o "$object"
done

# shellcheck disable=SC2086
$clang --target=$target -nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start \
    -Wl,--dynamic-linker=/lib/ld.astia.so \
    -Wl,-rpath-link,"$PREFIX/lib" -Wl,--allow-shlib-undefined \
    -o "$out/bin/vkcube" \
    "$PREFIX/lib/crt0.o" "$builtins" "$obj"/*.o \
    "$PREFIX/lib/libvulkan.so" "$PREFIX/lib/libm.so" \
    "$PREFIX/lib/libpthread.so" "$PREFIX/lib/libc.so"

test -x "$out/bin/vkcube"
readelf -l "$out/bin/vkcube" | grep -q '/lib/ld.astia.so'
echo "vkcube: built $VERSION"
