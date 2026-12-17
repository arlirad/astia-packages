#!/bin/sh
# Build dbusd against the libc and astiautils packages installed in PREFIX.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

# The upstream build.sh only knows the two 64-bit ports.  The i686 port needs
# its own case and the LLVM linker; patch the fetched release instead of
# editing it.
if [ "${ASTIA_ARCH:-x86_64}" = i686 ]; then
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
        echo "dbusd: unknown ASTIA_ARCH '$arch'" >&2
        exit 1
        ;;
esac""",
      """    i686)
        target=${ASTIA_TARGET:-i686-linux-gnu}
        arch_flags=-mstackrealign
        builtins_glob=libclang_rt.builtins-i386.a
        link_flags=-fuse-ld=lld
        ;;
    *)
        echo "dbusd: unknown ASTIA_ARCH '$arch'" >&2
        exit 1
        ;;
esac""")

patch("build.sh", 'case "$arch" in', 'link_flags=\ncase "$arch" in')

patch("build.sh", '"$clang" --target="$target" -nostdlib -Wl,-Bdynamic',
      '"$clang" --target="$target" $link_flags -nostdlib -Wl,-Bdynamic')
PY
fi

ASTIA_ARCH=${ASTIA_ARCH:-x86_64} ASTIA_SYSROOT=$PREFIX \
    ASTIA_CRT0=$PREFIX/lib/crt0.o sh "$SOURCE/build.sh"
