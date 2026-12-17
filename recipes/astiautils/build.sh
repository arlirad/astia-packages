#!/bin/sh
# Build libastiautils against the libc package's sysroot.  The package root
# is staged from the recipe's install patterns.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

sysroot=$WORK/sysroot
mkdir -p "$sysroot/lib"
ln -sfn "$PREFIX/lib/include" "$sysroot/include"
ln -sfn "$PREFIX/lib/libc.so" "$sysroot/lib/libc.so"

# SPARC needs its own case: 32-bit target, big-endian, and lld has no SPARC
# backend, so the link goes through the GNU bfd linker.
if [ "${ASTIA_ARCH:-x86_64}" = sparc ]; then
    python3 - "$SOURCE" <<'PY'
import sys

root = sys.argv[1]


def patch(path, old, new):
    full = root + "/" + path
    text = open(full).read()
    assert old in text, (path, old[:60])
    open(full, "w").write(text.replace(old, new, 1))


patch("build.sh",
      """    *)
        echo "astiautils: unknown ASTIA_ARCH '$arch'" >&2
        exit 1
        ;;
esac""",
      """    sparc)
        target=${ASTIA_TARGET:-sparc-linux-gnu}
        # clang keeps 128-bit long double; the sparc-elf libgcc has no
        # soft-quad helpers, so select the hardware quad encoding.
        arch_flags=-mhard-quad-float
        link_flags="-fuse-ld=$(command -v sparc-elf-ld)"
        ;;
    *)
        echo "astiautils: unknown ASTIA_ARCH '$arch'" >&2
        exit 1
        ;;
esac""")

patch("build.sh",
      'case "$arch" in',
      'link_flags=\ncase "$arch" in')

patch("build.sh",
      '$clang --target=$target -fPIC $arch_flags -nostdlib',
      '$clang --target=$target -fPIC $arch_flags $link_flags -nostdlib')
PY
fi

ASTIA_ARCH=${ASTIA_ARCH:-x86_64} ASTIA_SYSROOT=$sysroot sh "$SOURCE/build.sh"
