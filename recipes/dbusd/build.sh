#!/bin/sh
# Build dbusd against the libc and astiautils packages installed in PREFIX.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

# The upstream build.sh only knows the two 64-bit ports.  The 32-bit ports
# need their own case and sometimes a different linker; patch the fetched
# release instead of editing it.
arch=${ASTIA_ARCH:-x86_64}
case "$arch" in
    i686)
        patch_target=i686-linux-gnu
        patch_flags=-mstackrealign
        patch_builtins_glob=libclang_rt.builtins-i386.a
        patch_ld=-fuse-ld=lld
        patch_builtins_cc="gcc -m32"
        ;;
    sparc)
        patch_target=sparc-linux-gnu
        patch_flags=-mhard-quad-float
        patch_builtins_glob=libclang_rt.builtins-sparc.a
        patch_builtins_cc=sparc-elf-gcc
        sparc_ld=$(command -v sparc-elf-ld) ||
            { echo "dbusd: sparc-elf-ld not found in PATH" >&2; exit 1; }
        patch_ld="-fuse-ld=$sparc_ld"
        ;;
    armv7)
        patch_target=armv7-linux-gnueabihf
        patch_flags="-march=armv7-a -marm -mfloat-abi=soft"
        patch_builtins_glob=libclang_rt.builtins-arm.a
        patch_ld=-fuse-ld=lld
        patch_builtins_cc=arm-none-eabi-gcc
        ;;
    riscv64)
        patch_target=riscv64-unknown-elf
        patch_flags="-march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0"
        patch_builtins_glob=libclang_rt.builtins-riscv64.a
        patch_ld="-fuse-ld=lld -Wl,--allow-shlib-undefined"
        patch_builtins_cc=riscv64-linux-gnu-gcc
        ;;
    ppc32)
        # Link through the Linux triple so clang invokes ld.lld directly
        # instead of delegating to the host GCC; -U__linux__ keeps the
        # freestanding Astia headers on their non-Linux paths.
        patch_target=powerpc-linux-gnu
        patch_flags="-m32 -mbig-endian -mno-altivec -mno-vsx -msoft-float -mabi=ibmlongdouble -U__linux__ -U__linux"
        patch_builtins_glob=libclang_rt.builtins-powerpc.a
        patch_ld="-fuse-ld=lld -Wl,--allow-shlib-undefined"
        patch_builtins_cc=powerpc-elf-gcc
        ;;
    *)
        patch_target=
        ;;
esac

if [ -n "$patch_target" ]; then
    python3 - "$SOURCE" "$arch" "$patch_target" "$patch_flags" \
        "$patch_builtins_glob" "$patch_ld" "$patch_builtins_cc" <<'PY'
import sys

root, arch, target, flags, builtins_glob, ld, builtins_cc = sys.argv[1:8]


def patch(path, old, new):
    full = root + "/" + path
    text = open(full).read()
    assert old in text, (path, old[:60])
    open(full, "w").write(text.replace(old, new, 1))


patch("build.sh",
      """    *)
        echo "dbusd: unknown ASTIA_ARCH '$arch'" >&2
        exit 1
        ;;
esac""",
      f"""    {arch})
        target=${{ASTIA_TARGET:-{target}}}
        arch_flags="{flags}"
        builtins_glob={builtins_glob}
        link_flags="{ld}"
        ;;
    *)
        echo "dbusd: unknown ASTIA_ARCH '$arch'" >&2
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

patch("build.sh", 'case "$arch" in', 'link_flags=\ncase "$arch" in')

patch("build.sh", '"$clang" --target="$target" -nostdlib -Wl,-Bdynamic',
      '"$clang" --target="$target" $link_flags -nostdlib -Wl,-Bdynamic')

if arch == "ppc32":
    # The ppc32 startup object is not position independent, and libc.so
    # leaves its IBM double-double long-double helpers to the program.
    patch("build.sh", '-Wl,-Bdynamic -Wl,-pie',
          '-Wl,-Bdynamic -Wl,--no-pie')
    patch("build.sh", '"$sysroot/lib/libc.so" "$builtins"',
          '"$sysroot/lib/libc.so" "$sysroot/lib/libsoftfp-ppc32.a" "$builtins"')
PY
fi

ASTIA_ARCH=${ASTIA_ARCH:-x86_64} ASTIA_SYSROOT=$PREFIX \
    ASTIA_CRT0=$PREFIX/lib/crt0.o sh "$SOURCE/build.sh"
