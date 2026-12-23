#!/bin/sh
# Cross-build the package manager against the libc, libcurl and mbedTLS
# packages installed into the prefix.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

if [ "${ASTIA_ARCH:-x86_64}" = i686 ]; then
    python3 "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/../common/i686-upstream.py" \
        "$SOURCE/build.sh"
    # The i686 libc exports no math functions yet; sqlite's static archive
    # references fabs, so link the compat shim right after it.
    "${CLANG:-clang}" --target=i686-linux-gnu -mstackrealign -ffreestanding \
        -fno-builtin -fPIC \
        -c "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/../common/compat/math32.c" \
        -o "$WORK/math32.o"
    python3 - "$SOURCE" <<'PY'
import sys

path = sys.argv[1] + "/build.sh"
text = open(path).read()
old = '"$sysroot/lib/libsqlite3.a"'
assert old in text
open(path, "w").write(text.replace(old, old + ' "$WORK/math32.o"'))
PY
fi

if [ "${ASTIA_ARCH:-x86_64}" = armv7 ]; then
    python3 "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/../common/armv7-upstream.py" \
        "$SOURCE/build.sh"
fi

if [ "${ASTIA_ARCH:-x86_64}" = riscv64 ]; then
    python3 "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/../common/riscv64-upstream.py" \
        "$SOURCE/build.sh"
fi

if [ "${ASTIA_ARCH:-x86_64}" = ppc32 ]; then
    # The ppc32 libc exports no math functions yet; sqlite's static archive
    # references fabs, so link the compat shim right after it.
    ppc_resource=$("${CLANG:-clang}" --target=powerpc-linux-gnu \
        -print-resource-dir)
    "${CLANG:-clang}" --target=powerpc-linux-gnu \
        -m32 -mbig-endian -mno-altivec -mno-vsx -msoft-float \
        -mabi=ibmlongdouble -U__linux__ -U__linux -ffreestanding \
        -fno-builtin -fPIC -nostdinc -isystem "$ppc_resource/include" \
        -isystem "$PREFIX/lib/include" \
        -c "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/../common/compat/math32.c" \
        -o "$WORK/math32.o"
    llvm-ar rcs "$PREFIX/lib/libm32.a" "$WORK/math32.o"
    python3 "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/../common/ppc32-upstream.py" \
        "$SOURCE/build.sh"
fi

PKG_BUILD="$WORK/build" ASTIA_SYSROOT="$PREFIX" ASTIA_CRT0="$PREFIX/lib/crt0.o" \
ASTIA_ARCH="${ASTIA_ARCH:-x86_64}" JOBS="${JOBS:-4}" \
    sh "$SOURCE/build.sh"
