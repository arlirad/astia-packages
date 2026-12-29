#!/bin/sh
# Install the pinned Wayland protocol XML definitions for Mesa's WSI build.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${VERSION:?}"

out=$WORK/out
mkdir -p "$out/share/wayland-protocols" "$out/lib/pkgconfig"

for directory in stable staging unstable; do
    if [ -d "$SOURCE/$directory" ]; then
        cp -R "$SOURCE/$directory" "$out/share/wayland-protocols/"
    fi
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
echo "wayland-protocols: installed $VERSION"
