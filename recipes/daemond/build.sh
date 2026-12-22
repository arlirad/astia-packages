#!/bin/sh
# Build the daemond release against the libc package's sysroot.  The package
# root is staged from the recipe's install patterns.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

# The libc package keeps headers under lib/include; compose the sysroot the
# component build expects without copying anything.
sysroot=$WORK/sysroot
mkdir -p "$sysroot/lib"
ln -sfn "$PREFIX/lib/include" "$sysroot/include"
ln -sfn "$PREFIX/lib/libc.so" "$sysroot/lib/libc.so"
ln -sfn "$PREFIX/lib/libastia_libc.a" "$sysroot/lib/libastia_libc.a"
ln -sfn "$PREFIX/lib/libastiautils.so.1" "$sysroot/lib/libastiautils.so"

# The upstream build.sh knows the two 64-bit ports; SPARC needs its own case
# and the GNU bfd linker (lld has no SPARC backend).  Patch the fetched
# release instead of editing it.
if [ "${ASTIA_ARCH:-x86_64}" = sparc ]; then
    sparc_ld=$(command -v sparc-elf-ld) ||
        { echo "daemond: sparc-elf-ld not found in PATH" >&2; exit 1; }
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
        echo "daemond: unknown ASTIA_ARCH '$arch'" >&2
        exit 1
        ;;
esac""",
      """    sparc)
        target=${ASTIA_TARGET:-sparc-linux-gnu}
        arch_flags=${ASTIA_ARCH_CFLAGS:--mhard-quad-float}
        image_base=${ASTIA_IMAGE_BASE:-0x40000000}
        base_flag="-Wl,-Ttext-segment=$image_base"
        static_link_flags="-fuse-ld=SYS_LD"
        builtins_name=libclang_rt.builtins-sparc.a
        ;;
    *)
        echo "daemond: unknown ASTIA_ARCH '$arch'" >&2
        exit 1
        ;;
esac""".replace("SYS_LD", ld))

patch("build.sh", '-fuse-ld=lld -nostdlib -Wl,-Bdynamic',
      '$static_link_flags -nostdlib -Wl,-Bdynamic')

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
        echo "daemond: unknown ASTIA_ARCH '$arch'" >&2
        exit 1
        ;;
esac""",
      """    armv7)
        target=${ASTIA_TARGET:-armv7-linux-gnueabihf}
        arch_flags=${ASTIA_ARCH_CFLAGS:--march=armv7-a -marm -mfloat-abi=soft}
        image_base=${ASTIA_IMAGE_BASE:-0x00010000}
        base_flag="-Wl,--image-base=$image_base"
        static_link_flags=-fuse-ld=lld
        builtins_name=libclang_rt.builtins-arm.a
        ;;
    *)
        echo "daemond: unknown ASTIA_ARCH '$arch'" >&2
        exit 1
        ;;
esac""")

patch("build.sh", '-fuse-ld=lld -nostdlib -Wl,-Bdynamic',
      '$static_link_flags -nostdlib -Wl,-Bdynamic')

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
PY
fi

if [ "${ASTIA_ARCH:-x86_64}" = i686 ]; then
    python3 "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/../common/i686-upstream.py" \
        "$SOURCE/build.sh"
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
        echo "daemond: unknown ASTIA_ARCH '$arch'" >&2
        exit 1
        ;;
esac""",
      """    riscv64)
        target=${ASTIA_TARGET:-riscv64-unknown-elf}
        arch_flags=${ASTIA_ARCH_CFLAGS:--march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0}
        image_base=${ASTIA_IMAGE_BASE:-0xFFFFFFC000000000}
        base_flag="-Wl,--image-base=$image_base"
        static_link_flags=-fuse-ld=lld
        builtins_name=libclang_rt.builtins-riscv64.a
        ;;
    *)
        echo "daemond: unknown ASTIA_ARCH '$arch'" >&2
        exit 1
        ;;
esac""")

patch("build.sh", '-fuse-ld=lld -nostdlib -Wl,-Bdynamic',
      '$static_link_flags -nostdlib -Wl,-Bdynamic')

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
PY
fi

ASTIA_ARCH=${ASTIA_ARCH:-x86_64} ASTIA_SYSROOT=$sysroot \
    ASTIA_CRT0=$PREFIX/lib/crt0.o sh "$SOURCE/build.sh"
