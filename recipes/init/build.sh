#!/bin/sh
# Build the init release against the libc package's sysroot.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

# The upstream build.sh knows the two 64-bit ports; riscv64 needs its own
# case (high-half Sv39 image base, lp64d flags, lld).  Patch the fetched
# release instead of editing it.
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
        echo "init: unknown ASTIA_ARCH '$arch'" >&2
        exit 1
        ;;
esac""",
      """    riscv64)
        target=${ASTIA_TARGET:-riscv64-unknown-elf}
        arch_flags=${ASTIA_ARCH_CFLAGS:--march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0}
        base_flag="-Wl,--image-base=${ASTIA_IMAGE_BASE:-0xFFFFFFC000000000}"
        builtins_name=libclang_rt.builtins-riscv64.a
        ;;
    *)
        echo "init: unknown ASTIA_ARCH '$arch'" >&2
        exit 1
        ;;
esac""")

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

ASTIA_ARCH=${ASTIA_ARCH:-x86_64} ASTIA_SYSROOT=$PREFIX \
    ASTIA_CRT0=$PREFIX/lib/crt0.o sh "$SOURCE/build.sh"
