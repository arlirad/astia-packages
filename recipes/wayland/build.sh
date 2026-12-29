#!/bin/sh
# Build the Wayland client library for Astia.  The server library and EGL
# helpers are not needed by the Vulkan WSI path.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
arch=${ASTIA_ARCH:-x86_64}
clang=${CLANG:-clang}

if [ "$arch" != x86_64 ]; then
    echo "wayland: only x86_64 is supported (got '$arch')" >&2
    exit 1
fi

if ! command -v wayland-scanner >/dev/null 2>&1; then
    echo "wayland: wayland-scanner not found in PATH" >&2
    exit 1
fi

target=x86_64-unknown-elf
arch_flags=-mno-red-zone
resource=$($clang --target="$target" -print-resource-dir)
builtins=$(find "$resource" -name libclang_rt.builtins-x86_64.a -print -quit 2>/dev/null || true)
if [ -z "$builtins" ]; then
    echo "wayland: clang compiler builtins not found" >&2
    exit 1
fi

for patch_file in "$root"/patches/*.patch; do
    echo "wayland: applying $(basename "$patch_file")"
    (cd "$SOURCE" && patch -p1 --batch <"$patch_file")
done

cat >"$SOURCE/config.h" <<'CONFIG'
#define HAVE_SYS_PRCTL_H 1
#define HAVE_POSIX_FALLOCATE 1
#define HAVE_PRCTL 1
#define HAVE_STRNDUP 1
#define HAVE_BROKEN_MSG_CMSG_CLOEXEC 0
#define HAVE_XUCRED_CR_PID 0
#define HAVE_LIBXML 0
CONFIG

gen=$WORK/gen
obj=$WORK/obj
out=$WORK/out
mkdir -p "$gen" "$obj" "$out/bin" "$out/lib/include" "$out/lib/pkgconfig" "$out/share/wayland"

wayland-scanner client-header "$SOURCE/protocol/wayland.xml" \
    "$gen/wayland-client-protocol.h"
wayland-scanner public-code "$SOURCE/protocol/wayland.xml" "$gen/wayland-protocol.c"
sed \
    -e 's/@WAYLAND_VERSION_MAJOR@/1/' \
    -e 's/@WAYLAND_VERSION_MINOR@/26/' \
    -e 's/@WAYLAND_VERSION_MICRO@/0/' \
    -e 's/@WAYLAND_VERSION@/1.26.0/' \
    "$SOURCE/src/wayland-version.h.in" >"$gen/wayland-version.h"

cc_cflags="-ffreestanding -fno-builtin -fPIC -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags -nostdinc -isystem $PREFIX/lib/include -isystem $resource/include -I$SOURCE/src -I$gen -include $root/compat/wayland_compat.h"

for source in \
    "$SOURCE/src/wayland-util.c" \
    "$SOURCE/src/wayland-os.c" \
    "$SOURCE/src/connection.c" \
    "$SOURCE/src/wayland-client.c" \
    "$gen/wayland-protocol.c" \
    "$root/compat/wayland_compat.c"; do
    object=$obj/$(basename "$source" .c).o
    $clang --target="$target" -D__linux__ -D__ASTIA__=1 -D_POSIX_C_SOURCE=200809L \
        $cc_cflags -c "$source" -o "$object"
done

$clang --target="$target" -c "$root/compat/closure_call.S" \
    -o "$obj/closure_call.o"

$clang --target="$target" -nostdlib -Wl,-shared \
    -Wl,-soname,libwayland-client.so.0 -Wl,-Bdynamic \
    -Wl,--sysroot="$PREFIX" -L"$PREFIX/lib" \
    -o "$out/lib/libwayland-client.so.0" "$obj"/*.o "$builtins"

cp "$out/lib/libwayland-client.so.0" "$out/lib/libwayland-client.so"

# wayland-scanner is a target utility for generating protocol bindings.  The
# scanner links expat statically so the wayland package has no runtime expat
# dependency.
scanner_cflags="$cc_cflags -D_GNU_SOURCE -include $SOURCE/config.h"
$clang --target="$target" -D__linux__ -D__ASTIA__=1 -D_POSIX_C_SOURCE=200809L \
    $scanner_cflags -c "$SOURCE/src/scanner.c" -o "$obj/scanner.o"
$clang --target="$target" -D__linux__ -D__ASTIA__=1 -D_POSIX_C_SOURCE=200809L \
    $scanner_cflags -c "$SOURCE/src/wayland-util.c" -o "$obj/scanner-util.o"
$clang --target="$target" -nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start \
    -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,"$PREFIX/lib" \
    -Wl,--sysroot="$PREFIX" -L"$PREFIX/lib" \
    -o "$out/bin/wayland-scanner" "$PREFIX/lib/crt0.o" "$builtins" \
    "$obj/scanner.o" "$obj/scanner-util.o" "$PREFIX/lib/libexpat.a" \
    "$PREFIX/lib/libc.so"

for header in wayland-client.h wayland-client-core.h wayland-util.h; do
    cp "$SOURCE/src/$header" "$out/lib/include/$header"
done

cp "$gen/wayland-client-protocol.h" "$gen/wayland-version.h" "$out/lib/include/"
cp "$SOURCE/protocol/wayland.xml" "$out/share/wayland/wayland.xml"

cat >"$out/lib/pkgconfig/wayland-scanner.pc" <<PC
prefix=/
bindir=\${prefix}/bin
datarootdir=\${prefix}/share
pkgdatadir=\${datarootdir}/wayland
wayland_scanner=\${bindir}/wayland-scanner

Name: Wayland Scanner
Description: Wayland scanner
Version: 1.26.0
PC

cat >"$out/lib/pkgconfig/wayland-client.pc" <<PC
prefix=/
includedir=\${prefix}/lib/include
libdir=\${prefix}/lib

Name: Wayland Client
Description: Wayland client side library
Version: 1.26.0
Libs: -L\${libdir} -lwayland-client
Cflags: -I\${includedir}
PC

test -f "$out/lib/libwayland-client.so.0"
readelf -d "$out/lib/libwayland-client.so.0" | grep -q 'SONAME.*libwayland-client\.so\.0'
test -x "$out/bin/wayland-scanner"
readelf -l "$out/bin/wayland-scanner" | grep -q '/lib/ld.astia.so'
echo "wayland: built libwayland-client and wayland-scanner"
