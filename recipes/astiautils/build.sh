#!/bin/sh
# Build libastiautils against the libc package's sysroot.  The package root
# is staged from the recipe's install patterns.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

sysroot=$WORK/sysroot
mkdir -p "$sysroot/lib"
ln -sfn "$PREFIX/lib/include" "$sysroot/include"
ln -sfn "$PREFIX/lib/libc.so" "$sysroot/lib/libc.so"

# The upstream build.sh only knows the two 64-bit ports.  Bring-up targets
# need their own case and sometimes a different linker; patch the fetched
# release instead of editing it.
arch=${ASTIA_ARCH:-x86_64}
case "$arch" in
    sparc)
        patch_target=sparc-linux-gnu
        # clang keeps 128-bit long double; the sparc-elf libgcc has no
        # soft-quad helpers, so select the hardware quad encoding.
        patch_flags=-mhard-quad-float
        # lld has no SPARC backend; link through the GNU bfd linker.
        sparc_ld=$(command -v sparc-elf-ld) ||
            { echo "astiautils: sparc-elf-ld not found in PATH" >&2; exit 1; }
        patch_ld="-fuse-ld=$sparc_ld"
        ;;
    armv7)
        patch_target=armv7-linux-gnueabihf
        patch_flags="-march=armv7-a -marm -mfloat-abi=soft"
        # clang defaults to PIE and lld refuses -shared together with -pie.
        patch_ld="-fuse-ld=lld -no-pie"
        ;;
    i686)
        patch_target=i686-linux-gnu
        patch_flags=-mstackrealign
        # clang defaults to PIE and lld refuses -shared together with -pie.
        patch_ld="-fuse-ld=lld -no-pie"
        ;;
    riscv64)
        patch_target=riscv64-unknown-elf
        patch_flags="-march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0"
        # clang defaults to PIE and lld refuses -shared together with -pie.
        patch_ld="-fuse-ld=lld -no-pie"
        ;;
    ppc32)
        # Link through the Linux triple so clang invokes ld.lld directly
        # instead of delegating to the host GCC; -U__linux__ keeps the
        # freestanding Astia headers on their non-Linux paths.
        patch_target=powerpc-linux-gnu
        patch_flags="-m32 -mbig-endian -mno-altivec -mno-vsx -msoft-float -mabi=ibmlongdouble -U__linux__ -U__linux"
        patch_ld="-fuse-ld=lld -no-pie"
        ;;
    *)
        patch_target=
        ;;
esac

if [ -n "$patch_target" ]; then
    python3 - "$SOURCE" "$arch" "$patch_target" "$patch_flags" "$patch_ld" <<'PY'
import sys

root, arch, target, flags, ld = sys.argv[1:6]


def patch(path, old, new):
    full = root + "/" + path
    text = open(full).read()
    assert old in text, (path, old[:60])
    open(full, "w").write(text.replace(old, new, 1))


patch("build.sh",
      """    *)
        echo "astiautils: unknown ASTIA_ARCH '$arch'" >&2
        exit 1
        ;;
esac""",
      f"""    {arch})
        target=${{ASTIA_TARGET:-{target}}}
        arch_flags="{flags}"
        link_flags="{ld}"
        ;;
    *)
        echo "astiautils: unknown ASTIA_ARCH '$arch'" >&2
        exit 1
        ;;
esac""")

patch("build.sh",
      'case "$arch" in',
      'link_flags=\ncase "$arch" in')

patch("build.sh",
      '$clang --target=$target -fPIC $arch_flags -nostdlib',
      '$clang --target=$target -fPIC $arch_flags $link_flags -nostdlib')
PY
fi

ASTIA_ARCH=${ASTIA_ARCH:-x86_64} ASTIA_SYSROOT=$sysroot sh "$SOURCE/build.sh"
