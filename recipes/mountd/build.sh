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

if [ "${ASTIA_ARCH:-x86_64}" = armv7 ]; then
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
        echo "mountd: unknown ASTIA_ARCH '$arch'" >&2
        exit 1
        ;;
esac""",
      """    armv7)
        target=${ASTIA_TARGET:-armv7-linux-gnueabihf}
        arch_flags=${ASTIA_ARCH_CFLAGS:--march=armv7-a -marm -mfloat-abi=soft}
        # lld does not accept -Ttext-segment.
        base_flag="-Wl,--image-base=${ASTIA_IMAGE_BASE:-0x00010000}"
        builtins_name=libclang_rt.builtins-arm.a
        link_flags=-fuse-ld=lld
        ;;
    *)
        echo "mountd: unknown ASTIA_ARCH '$arch'" >&2
        exit 1
        ;;
esac""")

patch("build.sh", 'case "$arch" in', 'link_flags=\ncase "$arch" in')

patch("build.sh",
      """if [ -z "$builtins" ] && [ "$arch" = aarch64 ]; then
    builtins=$(aarch64-linux-gnu-gcc -print-libgcc-file-name)
fi""",
      """if [ -z "$builtins" ] && [ "$arch" = aarch64 ]; then
    builtins=$(aarch64-linux-gnu-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ] && [ "$arch" = armv7 ]; then
    builtins=$(arm-none-eabi-gcc -print-libgcc-file-name)
fi""")

patch("build.sh", '-nostdinc $includes -fuse-ld=lld \\',
      '-nostdinc $includes $link_flags \\')
PY
fi

if [ "${ASTIA_ARCH:-x86_64}" = riscv64 ]; then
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
        echo "mountd: unknown ASTIA_ARCH '$arch'" >&2
        exit 1
        ;;
esac""",
      """    riscv64)
        target=${ASTIA_TARGET:-riscv64-unknown-elf}
        arch_flags=${ASTIA_ARCH_CFLAGS:--march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0}
        # lld does not accept -Ttext-segment.
        base_flag="-Wl,--image-base=${ASTIA_IMAGE_BASE:-0xFFFFFFC000000000}"
        builtins_name=libclang_rt.builtins-riscv64.a
        link_flags=-fuse-ld=lld
        ;;
    *)
        echo "mountd: unknown ASTIA_ARCH '$arch'" >&2
        exit 1
        ;;
esac""")

patch("build.sh", 'case "$arch" in', 'link_flags=\ncase "$arch" in')

patch("build.sh",
      """if [ -z "$builtins" ] && [ "$arch" = aarch64 ]; then
    builtins=$(aarch64-linux-gnu-gcc -print-libgcc-file-name)
fi""",
      """if [ -z "$builtins" ] && [ "$arch" = aarch64 ]; then
    builtins=$(aarch64-linux-gnu-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ] && [ "$arch" = riscv64 ]; then
    builtins=$(riscv64-linux-gnu-gcc -print-libgcc-file-name)
fi""")

patch("build.sh", '-nostdinc $includes -fuse-ld=lld \\',
      '-nostdinc $includes $link_flags \\')
PY
fi

if [ "${ASTIA_ARCH:-x86_64}" = i686 ]; then
    python3 "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/../common/i686-upstream.py" \
        "$SOURCE/build.sh"
fi

ASTIA_ARCH=${ASTIA_ARCH:-x86_64} ASTIA_SYSROOT=$PREFIX \
    ASTIA_CRT0=$PREFIX/lib/crt0.o sh "$SOURCE/build.sh"
