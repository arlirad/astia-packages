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
if [ -f "$PREFIX/lib/libsoftfp-ppc32.a" ]; then
    ln -sfn "$PREFIX/lib/libsoftfp-ppc32.a" "$sysroot/lib/libsoftfp-ppc32.a"
fi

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


arch=${ASTIA_ARCH:-x86_64}
case "$arch" in
    riscv64)
        daemon_target=riscv64-unknown-elf
        daemon_flags="-march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0"
        daemon_image_base=0xFFFFFFC000000000
        daemon_builtins_name=libclang_rt.builtins-riscv64.a
        daemon_builtins_cc=riscv64-linux-gnu-gcc
        daemon_softfp=
        ;;
    ppc32)
        # Link through the Linux triple so clang invokes ld.lld directly
        # instead of delegating to the host GCC; -U__linux__ keeps the
        # freestanding Astia headers on their non-Linux paths.
        daemon_target=powerpc-linux-gnu
        daemon_flags="-m32 -mbig-endian -mno-altivec -mno-vsx -msoft-float -mabi=ibmlongdouble -U__linux__ -U__linux"
        daemon_image_base=0x20000000
        daemon_builtins_name=libclang_rt.builtins-powerpc.a
        daemon_builtins_cc=powerpc-elf-gcc
        # libc.a leaves the IBM double-double long double helpers to the
        # program; the ppc32 softfp archive (installed by libc) provides them.
        daemon_softfp=libsoftfp-ppc32.a
        ;;
    *)
        daemon_target=
        ;;
esac

if [ -n "$daemon_target" ]; then
    python3 - "$SOURCE" "$arch" "$daemon_target" "$daemon_flags" \
        "$daemon_image_base" "$daemon_builtins_name" "$daemon_builtins_cc" \
        "$daemon_softfp" <<'PY'
import sys

(root, arch, target, flags, image_base, builtins_name,
 builtins_cc, softfp) = sys.argv[1:9]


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
      f"""    {arch})
        target=${{ASTIA_TARGET:-{target}}}
        arch_flags=${{ASTIA_ARCH_CFLAGS:-{flags}}}
        image_base=${{ASTIA_IMAGE_BASE:-{image_base}}}
        base_flag="-Wl,--image-base=$image_base"
        static_link_flags=-fuse-ld=lld
        builtins_name={builtins_name}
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
      f"""if [ -z "$builtins" ] && [ "$arch" = aarch64 ]; then
    builtins=$(aarch64-linux-gnu-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ] && [ "$arch" = {arch} ]; then
    builtins=$({builtins_cc} -print-libgcc-file-name)
fi""")

if softfp:
    full = root + "/build.sh"
    text = open(full).read()
    old = '"$sysroot/lib/libastia_libc.a" "$builtins"'
    new = f'"$sysroot/lib/libastia_libc.a" "$sysroot/lib/{softfp}" "$builtins"'
    assert old in text, old
    text = text.replace(old, new)
    # daemonctl is a normal dynamic program, but the ppc32 startup object is
    # not position independent.
    old = '-Wl,-Bdynamic -Wl,-pie'
    assert old in text, old
    open(full, "w").write(text.replace(old, '-Wl,-Bdynamic -Wl,--no-pie'))
PY
fi

ASTIA_ARCH=${ASTIA_ARCH:-x86_64} ASTIA_SYSROOT=$sysroot \
    ASTIA_CRT0=$PREFIX/lib/crt0.o sh "$SOURCE/build.sh"
