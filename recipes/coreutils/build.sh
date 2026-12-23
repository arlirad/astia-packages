#!/bin/sh
# Build the coreutils release against the libc package's sysroot.  The package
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
# login links the PAM shim when the authd package provides it.
if [ -f "$PREFIX/lib/libpam.so" ]; then
    ln -sfn "$PREFIX/lib/libpam.so" "$sysroot/lib/libpam.so"
fi

# The upstream build.sh only knows the two 64-bit ports; 32-bit bring-up
# targets also need their own case, and factor.c needs a no-__int128 path.
# Document every deviation here instead of editing the fetched release.
arch=${ASTIA_ARCH:-x86_64}
case "$arch" in
    sparc)
        patch_target=sparc-linux-gnu
        # clang keeps 128-bit long double; the sparc-elf libgcc has no
        # soft-quad helpers, so select the hardware quad encoding.
        patch_flags=-mhard-quad-float
        patch_builtins_name=libclang_rt.builtins-sparc.a
        # lld has no SPARC backend; link through the GNU bfd linker.
        sparc_ld=$(command -v sparc-elf-ld) ||
            { echo "coreutils: sparc-elf-ld not found in PATH" >&2; exit 1; }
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
        patch_flags=-mstackrealign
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
        echo "coreutils: unknown ASTIA_ARCH '$arch'" >&2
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
        echo "coreutils: unknown ASTIA_ARCH '$arch'" >&2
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

# 32-bit targets have no __int128; widen the Montgomery products with 32-bit
# limbs.  The math is exact either way.
patch("src/factor.c",
      """typedef unsigned long long u64;
typedef unsigned __int128  u128;""",
      """typedef unsigned long long u64;
#if defined(__SIZEOF_INT128__)
typedef unsigned __int128  u128;
#else
/* No __int128 on 32-bit targets: widen 64x64 products with 32-bit limbs. */
static inline void mul_wide(u64 a, u64 b, u64* lo, u64* hi) {
    u64 a0 = a & 0xffffffffu, a1 = a >> 32;
    u64 b0 = b & 0xffffffffu, b1 = b >> 32;
    u64 p00 = a0 * b0, p01 = a0 * b1, p10 = a1 * b0, p11 = a1 * b1;
    u64 mid = (p00 >> 32) + (p01 & 0xffffffffu) + (p10 & 0xffffffffu);

    *lo = (mid << 32) | (p00 & 0xffffffffu);
    *hi = p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32);
}
#endif""")

patch("src/factor.c",
      """static u64 montgomery_multiply(const montgomery* context, u64 left, u64 right) {
    u128 product = (u128) left * right;

    u64 low    = (u64) product;
    u64 high   = (u64) (product >> 64);
    u64 factor = low * context->negative_inverse;

    u128 cross = (u128) factor * context->modulus;

    u64 cross_hi = (u64) (cross >> 64);
""",
      """static u64 montgomery_multiply(const montgomery* context, u64 left, u64 right) {
    u64 low, high, cross_hi;
#if defined(__SIZEOF_INT128__)
    u128 product = (u128) left * right;

    low  = (u64) product;
    high = (u64) (product >> 64);
#else
    mul_wide(left, right, &low, &high);
#endif
    u64 factor = low * context->negative_inverse;

#if defined(__SIZEOF_INT128__)
    u128 cross = (u128) factor * context->modulus;

    cross_hi = (u64) (cross >> 64);
#else
    u64 cross_lo;
    mul_wide(factor, context->modulus, &cross_lo, &cross_hi);
#endif
""")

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

ASTIA_ARCH=${ASTIA_ARCH:-x86_64} ASTIA_SYSROOT=$sysroot \
    ASTIA_CRT0=$PREFIX/lib/crt0.o sh "$SOURCE/build.sh"
