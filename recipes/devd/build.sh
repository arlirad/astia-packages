#!/bin/sh
# Build devd against the libc and astiautils packages installed in PREFIX.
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

# The upstream build.sh only knows x86_64: it hardcodes -mno-red-zone and the
# x86_64 clang builtins.  Add the armv7 case (soft-float armv7-a, lld) and use
# arm-none-eabi libgcc because clang ships no arm builtins archive.  Patch the
# fetched tree instead of editing upstream.
python3 - "$SOURCE" <<'PY'
import sys

root = sys.argv[1]


def patch(old, new, count=1):
    path = root + "/build.sh"
    text = open(path).read()
    assert old in text, (old[:60], count)
    open(path, "w").write(text.replace(old, new, count))


patch("""target=${ASTIA_TARGET:-x86_64-unknown-elf}
out=${DEVD_BUILD:-$root/build}

resource_dir=$($clang --target="$target" -print-resource-dir)
builtins=$resource_dir/lib/linux/libclang_rt.builtins-x86_64.a
""",
      """arch=${ASTIA_ARCH:-x86_64}
case "$arch" in
    x86_64)
        default_target=x86_64-unknown-elf
        arch_flags=-mno-red-zone
        ;;
    armv7)
        default_target=armv7-linux-gnueabihf
        arch_flags="-march=armv7-a -marm -mfloat-abi=soft"
        ;;
    *)
        echo "devd: unknown ASTIA_ARCH '$arch'" >&2
        exit 1
        ;;
esac
target=${ASTIA_TARGET:-$default_target}
out=${DEVD_BUILD:-$root/build}

resource_dir=$($clang --target="$target" -print-resource-dir)
case "$arch" in
    x86_64)
        builtins=$resource_dir/lib/linux/libclang_rt.builtins-x86_64.a
        ;;
    armv7)
        builtins=$(arm-none-eabi-gcc -print-libgcc-file-name)
        ;;
esac
""")

# Both the compile and the link invocation carry the x86_64-only flag.
patch("-fno-asynchronous-unwind-tables -mno-red-zone",
      "-fno-asynchronous-unwind-tables $arch_flags", count=-1)
PY

ASTIA_SYSROOT=$sysroot ASTIA_CRT0=$PREFIX/lib/crt0.o DEVD_BUILD=$WORK/build \
ASTIA_ARCH="${ASTIA_ARCH:-x86_64}" CLANG="${CLANG:-clang}" \
    sh "$SOURCE/build.sh"
