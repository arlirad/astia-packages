#!/bin/sh
# Build the sysutils release against the libc package's sysroot.  The package
# root is staged from the recipe's install patterns.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

arch=${ASTIA_ARCH:-x86_64}
stub=$PREFIX/lib/astia/kernel/uki-stub.efi

# The UKI stub is an x86_64 EFI application; other architectures build the
# tools without one.
if [ "$arch" = x86_64 ]; then
    if [ ! -f "$stub" ]; then
        echo "sysutils: kernel package lacks the UKI stub: $stub" >&2
        exit 1
    fi
else
    stub=
fi

# The astiautils package installs the versioned library; the build links it
# by its unversioned name.
if [ -f "$PREFIX/lib/libastiautils.so.1" ] && [ ! -e "$PREFIX/lib/libastiautils.so" ]; then
    ln -s libastiautils.so.1 "$PREFIX/lib/libastiautils.so"
fi

# The upstream build.sh only knows the two 64-bit ports; 32-bit bring-up
# targets need their own case.  Document every deviation here instead of
# editing the fetched release.
case "$arch" in
    sparc)
        patch_target=sparc-linux-gnu
        # clang keeps 128-bit long double; the sparc-elf libgcc has no
        # soft-quad helpers, so select the hardware quad encoding.
        patch_flags=-mhard-quad-float
        patch_builtins_name=libclang_rt.builtins-sparc.a
        sparc_ld=$(command -v sparc-elf-ld) ||
            { echo "sysutils: sparc-elf-ld not found in PATH" >&2; exit 1; }
        patch_ld="-fuse-ld=$sparc_ld"
        patch_builtins_cc=sparc-elf-gcc
        ;;
    armv7)
        patch_target=armv7-linux-gnueabihf
        patch_flags="-march=armv7-a -marm -mfloat-abi=soft"
        patch_builtins_name=libclang_rt.builtins-arm.a
        patch_ld=-fuse-ld=lld
        patch_builtins_cc=arm-none-eabi-gcc
        ;;
    i686)
        patch_target=i686-linux-gnu
        patch_flags="-mstackrealign"
        patch_builtins_name=libclang_rt.builtins-i386.a
        patch_ld=-fuse-ld=lld
        patch_builtins_cc="gcc -m32"
        ;;
    riscv64)
        patch_target=riscv64-unknown-elf
        patch_flags="-march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0"
        patch_builtins_name=libclang_rt.builtins-riscv64.a
        patch_ld=-fuse-ld=lld
        patch_builtins_cc=riscv64-linux-gnu-gcc
        ;;
    ppc32)
        # Link through the Linux triple so clang invokes ld.lld directly
        # instead of delegating to the host GCC; -U__linux__ keeps the
        # freestanding Astia headers on their non-Linux paths.
        patch_target=powerpc-linux-gnu
        patch_flags="-m32 -mbig-endian -mno-altivec -mno-vsx -msoft-float -mabi=ibmlongdouble -U__linux__ -U__linux"
        patch_builtins_name=libclang_rt.builtins-powerpc.a
        patch_ld=-fuse-ld=lld
        patch_builtins_cc=powerpc-elf-gcc
        ;;
    *)
        patch_target=
        ;;
esac

if [ -n "$patch_target" ]; then
    python3 - "$SOURCE" "$arch" "$patch_target" "$patch_flags" \
        "$patch_builtins_name" "$patch_ld" "$patch_builtins_cc" <<'PY'
import sys

root, arch, target, flags, builtins_name, ld, builtins_cc = sys.argv[1:8]


def patch(path, old, new):
    full = root + "/" + path
    text = open(full).read()
    assert old in text, (path, old[:60])
    open(full, "w").write(text.replace(old, new, 1))


patch("build.sh",
      """    *)
        echo "sysutils: unknown ASTIA_ARCH '$arch'" >&2
        exit 1
        ;;
esac""",
      f"""    {arch})
        target=${{ASTIA_TARGET:-{target}}}
        arch_flags="{flags}"
        builtins_name={builtins_name}
        link_flags="{ld}"
        ;;
    *)
        echo "sysutils: unknown ASTIA_ARCH '$arch'" >&2
        exit 1
        ;;
esac""")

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

if arch == "ppc32":
    # The ppc32 startup object is not position independent, and libc.so
    # leaves its IBM double-double long-double helpers to the program.
    patch("build.sh", '-Wl,-Bdynamic -Wl,-pie',
          '-Wl,-Bdynamic -Wl,--no-pie')
    patch("build.sh",
          '"$sysroot/lib/libastiautils.so" "$sysroot/lib/libc.so" "$builtins"',
          '"$sysroot/lib/libastiautils.so" "$sysroot/lib/libc.so" '
          '"$sysroot/lib/libsoftfp-ppc32.a" "$builtins"')
PY
fi

ASTIA_ARCH=$arch ASTIA_SYSROOT=$PREFIX \
    ASTIA_CRT0=$PREFIX/lib/crt0.o ASTIA_UKI_STUB=$stub \
    sh "$SOURCE/build.sh"
