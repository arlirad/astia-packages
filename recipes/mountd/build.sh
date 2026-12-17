#!/bin/sh
# Build mountd against the libc package's sysroot.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

# The upstream build.sh knows the two 64-bit ports; SPARC needs its own case
# and the GNU bfd linker (lld has no SPARC backend).  Patch the fetched
# release instead of editing it.
if [ "${ASTIA_ARCH:-x86_64}" = sparc ]; then
    sparc_ld=$(command -v sparc-elf-ld) ||
        { echo "mountd: sparc-elf-ld not found in PATH" >&2; exit 1; }
    python3 - "$SOURCE" "$sparc_ld" <<'PY'
import sys

root, ld = sys.argv[1:3]


def patch(path, old, new):
    full = root + "/" + path
    text = open(full).read()
    assert old in text, (path, old[:60])
    open(full, "w").write(text.replace(old, new, 1))


patch("build.sh",
      """    *)
        echo "mountd: unknown ASTIA_ARCH '$arch'" >&2
        exit 1
        ;;
esac""",
      """    sparc)
        target=${ASTIA_TARGET:-sparc-linux-gnu}
        arch_flags=${ASTIA_ARCH_CFLAGS:--mhard-quad-float}
        base_flag="-Wl,-Ttext-segment=${ASTIA_IMAGE_BASE:-0x40000000}"
        builtins_name=libclang_rt.builtins-sparc.a
        link_flags="-fuse-ld=SYS_LD"
        ;;
    *)
        echo "mountd: unknown ASTIA_ARCH '$arch'" >&2
        exit 1
        ;;
esac""".replace("SYS_LD", ld))

patch("build.sh", 'case "$arch" in', 'link_flags=\ncase "$arch" in')

patch("build.sh",
      """if [ -z "$builtins" ] && [ "$arch" = aarch64 ]; then
    builtins=$(aarch64-linux-gnu-gcc -print-libgcc-file-name)
fi""",
      """if [ -z "$builtins" ] && [ "$arch" = aarch64 ]; then
    builtins=$(aarch64-linux-gnu-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ] && [ "$arch" = sparc ]; then
    builtins=$(sparc-elf-gcc -print-libgcc-file-name)
fi""")

patch("build.sh", '-nostdinc $includes -fuse-ld=lld \\',
      '-nostdinc $includes $link_flags \\')
PY
fi

ASTIA_ARCH=${ASTIA_ARCH:-x86_64} ASTIA_SYSROOT=$PREFIX \
    ASTIA_CRT0=$PREFIX/lib/crt0.o sh "$SOURCE/build.sh"
