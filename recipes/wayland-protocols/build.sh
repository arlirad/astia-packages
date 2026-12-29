#!/bin/sh
# Install the pinned Wayland protocol XML definitions for Mesa's WSI build.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${VERSION:?}"

out=$WORK/out
mkdir -p "$out/share/wayland-protocols/generated" \
    "$out/lib/include/wayland-protocols" "$out/lib/pkgconfig"

if ! command -v wayland-scanner >/dev/null 2>&1; then
    echo "wayland-protocols: wayland-scanner not found in PATH" >&2
    exit 1
fi

for directory in stable staging unstable; do
    if [ -d "$SOURCE/$directory" ]; then
        cp -R "$SOURCE/$directory" "$out/share/wayland-protocols/"
    fi
done

# Pre-generate client bindings for the stable protocols so Astia builds can
# consume them directly from the sysroot without running the scanner.
for xml in "$SOURCE"/stable/*/*.xml; do
    test -f "$xml" || continue
    stem=$(basename "$xml" .xml)
    wayland-scanner client-header "$xml" \
        "$out/lib/include/wayland-protocols/$stem-client-protocol.h"
    wayland-scanner private-code "$xml" \
        "$out/share/wayland-protocols/generated/$stem-protocol.c"
done

cat >"$out/lib/pkgconfig/wayland-protocols.pc" <<PC
prefix=/
datarootdir=\${prefix}/share
pkgdatadir=/share/wayland-protocols

Name: Wayland Protocols
Description: Wayland protocol files
Version: $VERSION
PC

test -f "$out/share/wayland-protocols/stable/presentation-time/presentation-time.xml"
test -f "$out/share/wayland-protocols/stable/linux-dmabuf/linux-dmabuf-v1.xml"
test -f "$out/lib/include/wayland-protocols/xdg-shell-client-protocol.h"
test -f "$out/share/wayland-protocols/generated/xdg-shell-protocol.c"
echo "wayland-protocols: installed $VERSION"
