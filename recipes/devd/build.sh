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
# x86_64 clang builtins.  Add the other ports, using each one's target flags,
# and fall back to the cross GCC libgcc where clang ships no builtins archive
# (aarch64 and riscv64 here; armv7 uses arm-none-eabi).  Patch the fetched
# tree instead of editing upstream.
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
link_flags=
case "$arch" in
    x86_64)
        default_target=x86_64-unknown-elf
        arch_flags=-mno-red-zone
        ;;
    aarch64)
        default_target=aarch64-unknown-elf
        arch_flags="-mno-outline-atomics -mstrict-align"
        link_flags=-Wl,--allow-shlib-undefined
        ;;
    armv7)
        default_target=armv7-linux-gnueabihf
        arch_flags="-march=armv7-a -marm -mfloat-abi=soft"
        ;;
    i686)
        default_target=i686-linux-gnu
        arch_flags="-mstackrealign -U__linux__ -U__linux"
        ;;
    riscv64)
        default_target=riscv64-unknown-elf
        arch_flags="-march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0"
        link_flags=-Wl,--allow-shlib-undefined
        ;;
    *)
        echo "devd: unknown ASTIA_ARCH '$arch'" >&2
        exit 1
        ;;
esac
target=${ASTIA_TARGET:-$default_target}
out=${DEVD_BUILD:-$root/build}

resource_dir=$($clang --target="$target" -print-resource-dir)
builtins=
case "$arch" in
    x86_64)
        builtins=$resource_dir/lib/linux/libclang_rt.builtins-x86_64.a
        ;;
    armv7)
        builtins=$(arm-none-eabi-gcc -print-libgcc-file-name)
        ;;
    i686)
        builtins=$resource_dir/lib/linux/libclang_rt.builtins-i386.a
        ;;
esac
if [ -z "$builtins" ] && [ "$arch" = aarch64 ]; then
    builtins=$(aarch64-linux-gnu-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ] && [ "$arch" = riscv64 ]; then
    builtins=$(riscv64-linux-gnu-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ]; then
    echo "devd: compiler builtins not found for $arch" >&2
    exit 1
fi
""")

# Both the compile and the link invocation carry the x86_64-only flag.
patch("-fno-asynchronous-unwind-tables -mno-red-zone",
      "-fno-asynchronous-unwind-tables $arch_flags", count=-1)

# The prebuilt libc.so leaves the 128-bit long-double helpers to the program;
# on aarch64 and riscv64 the executable link allows them unresolved.
patch("-nostdlib -Wl,-Bdynamic", "-nostdlib $link_flags -Wl,-Bdynamic")
PY

ASTIA_SYSROOT=$sysroot ASTIA_CRT0=$PREFIX/lib/crt0.o DEVD_BUILD=$WORK/build \
ASTIA_ARCH="${ASTIA_ARCH:-x86_64}" CLANG="${CLANG:-clang}" \
    sh "$SOURCE/build.sh"
