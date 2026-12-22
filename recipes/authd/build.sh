#!/bin/sh
# Build authd against the libc, libdbus and sqlite packages installed in PREFIX.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

# The upstream build.sh knows the two 64-bit ports.  Add the armv7 case
# (soft-float armv7-a, lld) and the arm-none-eabi libgcc fallback because
# clang ships no arm builtins archive.  Its PAM shim link also passes
# -Wl,-shared, which collides with the PIE default of a Linux triple, so hand
# the driver -shared instead.  Patch the fetched release, not upstream.
if [ "${ASTIA_ARCH:-x86_64}" = armv7 ]; then
    python3 - "$SOURCE" <<'PY'
import sys

root = sys.argv[1]


def patch(old, new):
    path = root + "/build.sh"
    text = open(path).read()
    assert old in text, old[:60]
    open(path, "w").write(text.replace(old, new, 1))


patch("""    aarch64)
        target=${ASTIA_TARGET:-aarch64-unknown-elf}
        arch_flags="-mno-outline-atomics -mstrict-align"
        builtins_glob=libclang_rt.builtins-aarch64.a
        ;;
""",
      """    aarch64)
        target=${ASTIA_TARGET:-aarch64-unknown-elf}
        arch_flags="-mno-outline-atomics -mstrict-align"
        builtins_glob=libclang_rt.builtins-aarch64.a
        ;;
    armv7)
        target=${ASTIA_TARGET:-armv7-linux-gnueabihf}
        arch_flags="-march=armv7-a -marm -mfloat-abi=soft"
        builtins_glob=libclang_rt.builtins-arm.a
        ;;
""")

patch("""if [ -z "$builtins" ] && [ "$arch" = aarch64 ]; then
    builtins=$(aarch64-linux-gnu-gcc -print-libgcc-file-name)
fi
""",
      """if [ -z "$builtins" ] && [ "$arch" = aarch64 ]; then
    builtins=$(aarch64-linux-gnu-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ] && [ "$arch" = armv7 ] &&
    command -v arm-none-eabi-gcc >/dev/null 2>&1; then
    builtins=$(arm-none-eabi-gcc -print-libgcc-file-name)
fi
""")

patch("-Wl,-shared", "-shared")
PY
fi


# The upstream build.sh only knows the two 64-bit ports; add the riscv64
# case (lp64d, lld) and the riscv64-linux-gnu libgcc fallback.  The prebuilt
# libc.so leaves the 128-bit long-double helpers to the program, so allow
# them unresolved on the executable link.
if [ "${ASTIA_ARCH:-x86_64}" = riscv64 ]; then
    python3 - "$SOURCE" <<'PATCH'
import sys

root = sys.argv[1]


def patch(path, old, new):
    full = root + "/" + path
    text = open(full).read()
    assert old in text, (path, old[:60])
    open(full, "w").write(text.replace(old, new, 1))


patch("build.sh",
      """    *)
        echo "authd: unknown ASTIA_ARCH '$arch'" >&2
        exit 1
        ;;
esac""",
      """    riscv64)
        target=${ASTIA_TARGET:-riscv64-unknown-elf}
        arch_flags="-march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0"
        builtins_glob=libclang_rt.builtins-riscv64.a
        ;;
    *)
        echo "authd: unknown ASTIA_ARCH '$arch'" >&2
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

patch("build.sh", '-Wl,-rpath-link,"$sysroot/lib" \\',
      '-Wl,-rpath-link,"$sysroot/lib" -Wl,--allow-shlib-undefined \\')
PATCH
fi

ASTIA_ARCH=${ASTIA_ARCH:-x86_64} ASTIA_SYSROOT=$PREFIX \
    ASTIA_CRT0=$PREFIX/lib/crt0.o sh "$SOURCE/build.sh"
