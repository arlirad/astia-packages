#!/bin/sh
# The headers are the release's include/astia tree.  The kernel build normally
# generates astia/version.h from the release tag; ship the same header here so
# userspace packages get the OS version without installing libc's own metadata.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${VERSION:?}"

test -f "$SOURCE/include/astia/api/syscalls.h"

# The include/arch/<arch> overlay carries the target's ABI headers (the raw
# syscall trap, the signal context); merge it over the shared tree.
arch=${ASTIA_ARCH:-x86_64}
if [ -d "$SOURCE/include/arch/$arch/astia" ]; then
    mkdir -p "$WORK/arch/include"
    cp -R "$SOURCE/include/arch/$arch/astia" "$WORK/arch/include/"
fi

major=${VERSION%%.*}
rest=${VERSION#*.}
minor=${rest%%.*}
patch=${rest#*.}

mkdir -p "$WORK/version/include/astia"

cat >"$WORK/version/include/astia/version.h" <<EOF
#ifndef ASTIA_VERSION_H
#define ASTIA_VERSION_H
#define ASTIA_VERSION_MAJOR $major
#define ASTIA_VERSION_MINOR $minor
#define ASTIA_VERSION_PATCH $patch
#define ASTIA_VERSION_STRING "$VERSION"
#define ASTIA_VERSION_PACKAGE_STRING "$VERSION"
#define ASTIA_VERSION_SHA ""
#define ASTIA_VERSION_DIRTY 0
#define ASTIA_VERSION_RELEASE 1
#endif
EOF

cat >"$WORK/version/include/astia/version.hpp" <<'EOF'
#pragma once

#include <astia/version.h>
EOF
