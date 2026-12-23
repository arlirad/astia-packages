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

# ppc32: big-endian e500v2 soft-float.  The executable links libc.so, which
# leaves its long-double and atomic helpers to the program, so allow them
# unresolved and add the ppc32 softfp archive.  The startup object is not
# position independent and the PAM shim must not combine -shared with the
# Linux triple's PIE default.
if [ "${ASTIA_ARCH:-x86_64}" = ppc32 ]; then
    # The ppc32 libc exports no math functions yet; sqlite's static archive
    # references fabs, so link the small compat shim right after it.
    ppc_resource=$("${CLANG:-clang}" --target=powerpc-linux-gnu \
        -print-resource-dir)
    "${CLANG:-clang}" --target=powerpc-linux-gnu \
        -m32 -mbig-endian -mno-altivec -mno-vsx -msoft-float \
        -mabi=ibmlongdouble -U__linux__ -U__linux -ffreestanding \
        -fno-builtin -fPIC -nostdinc -isystem "$ppc_resource/include" \
        -isystem "$PREFIX/lib/include" \
        -c "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/../common/compat/math32.c" \
        -o "$WORK/math32.o"
    llvm-ar rcs "$WORK/libm32.a" "$WORK/math32.o"
    python3 - "$SOURCE" "$WORK/libm32.a" <<'PATCH'
import sys

root = sys.argv[1]
math32 = sys.argv[2]


def patch(old, new, every=False):
    path = root + "/build.sh"
    text = open(path).read()
    assert old in text, old[:60]
    open(path, "w").write(text.replace(old, new) if every
                         else text.replace(old, new, 1))


patch("""    *)
        echo "authd: unknown ASTIA_ARCH '$arch'" >&2
        exit 1
        ;;
esac""",
      """    ppc32)
        target=${ASTIA_TARGET:-powerpc-linux-gnu}
        arch_flags="-m32 -mbig-endian -mno-altivec -mno-vsx -msoft-float -mabi=ibmlongdouble -U__linux__ -U__linux"
        builtins_glob=libclang_rt.builtins-powerpc.a
        ;;
    *)
        echo "authd: unknown ASTIA_ARCH '$arch'" >&2
        exit 1
        ;;
esac""")

patch("""if [ -z "$builtins" ] && [ "$arch" = aarch64 ]; then
    builtins=$(aarch64-linux-gnu-gcc -print-libgcc-file-name)
fi""",
      """if [ -z "$builtins" ] && [ "$arch" = aarch64 ]; then
    builtins=$(aarch64-linux-gnu-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ] && [ "$arch" = ppc32 ]; then
    builtins=$(powerpc-elf-gcc -print-libgcc-file-name)
fi""")

patch('-Wl,-rpath-link,"$sysroot/lib" \\',
      '-Wl,-rpath-link,"$sysroot/lib" -Wl,--allow-shlib-undefined \\')
patch('"$sysroot/lib/libsqlite3.a" "$sysroot/lib/libdbus-1.so.3"',
      f'"$sysroot/lib/libsqlite3.a" "{math32}" "$sysroot/lib/libdbus-1.so.3"')
patch('"$sysroot/lib/libc.so" "$builtins"',
      '"$sysroot/lib/libc.so" "$sysroot/lib/libsoftfp-ppc32.a" "$builtins"',
      every=True)
patch('-Wl,-pie', '-Wl,--no-pie')
patch('-Wl,-shared', '-shared')
PATCH
fi

# i686: 32-bit x86 userspace.  The upstream script has no 32-bit x86 case;
# add one with the kernel's i686 conventions (no SSE, no red zone, 32-bit API
# sizes) and keep the shared PAM shim out of the Linux triple's PIE default.
if [ "${ASTIA_ARCH:-x86_64}" = i686 ]; then
    python3 - "$SOURCE" <<'PATCH'
import sys

root = sys.argv[1]
path = root + "/build.sh"
text = open(path).read()

old = """    *)
        echo "authd: unknown ASTIA_ARCH '$arch'" >&2
        exit 1
        ;;
esac"""
new = """    i686)
        link_flags=
        shared_link_flags=-no-pie
        extra_libs=
        target=${ASTIA_TARGET:-i686-unknown-elf}
        arch_flags="-mno-red-zone -mstackrealign -mno-sse -DASTIA_API_32BIT -Wno-incompatible-function-pointer-types"
        builtins_glob=libclang_rt.builtins-i386.a
        ;;
    *)
        echo "authd: unknown ASTIA_ARCH '$arch'" >&2
        exit 1
        ;;
esac"""
assert old in text
open(path, "w").write(text.replace(old, new, 1))
PATCH
fi

ASTIA_ARCH=${ASTIA_ARCH:-x86_64} ASTIA_SYSROOT=$PREFIX \
    ASTIA_CRT0=$PREFIX/lib/crt0.o sh "$SOURCE/build.sh"
