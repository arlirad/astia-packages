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
if [ -f "$PREFIX/lib/libastiautils.a" ]; then
    ln -sfn "$PREFIX/lib/libastiautils.a" "$sysroot/lib/libastiautils.a"
fi
# login links the PAM shim when the authd package provides it.
if [ -f "$PREFIX/lib/libpam.so" ]; then
    ln -sfn "$PREFIX/lib/libpam.so" "$sysroot/lib/libpam.so"
fi

# SPARC V8 is the first 32-bit port the upstream build.sh and factor.c meet:
# there is no __int128, no libgcc_s, and lld has no SPARC backend.  Document
# every deviation here, next to the build that needs it, instead of editing the
# fetched release.
if [ "${ASTIA_ARCH:-x86_64}" = sparc ]; then
    python3 - "$SOURCE" <<'PY'
import sys

root = sys.argv[1]


def patch(path, old, new, count=1):
    full = root + "/" + path
    text = open(full).read()
    assert old in text, (path, old[:60])
    open(full, "w").write(text.replace(old, new, count))


# The astiautils archive is preferred for the static link below; the shared
# library stays the default for the 64-bit ports.
patch("build.sh",
      'arch=${ASTIA_ARCH:-x86_64}\ncase "$arch" in',
      'arch=${ASTIA_ARCH:-x86_64}\n'
      'utils_lib=$sysroot/lib/libastiautils.so\n'
      'if [ -f "$sysroot/lib/libastiautils.a" ]; then\n'
      '    utils_lib=$sysroot/lib/libastiautils.a\n'
      'fi\n'
      'case "$arch" in')

patch("build.sh",
      """    *)
        echo "coreutils: unknown ASTIA_ARCH '$arch'" >&2
        exit 1
        ;;
esac""",
      """    sparc)
        target=${ASTIA_TARGET:-sparc-linux-gnu}
        # clang keeps 128-bit long double on SPARC while the sparc-elf libgcc
        # has no soft-quad helpers; use the hardware quad encoding.
        arch_flags=-mhard-quad-float
        builtins_name=libclang_rt.builtins-sparc.a
        # lld has no SPARC backend; link with the GNU bfd linker.
        link_flags="-fuse-ld=$(command -v sparc-elf-ld)"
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
      """if [ -z "$builtins" ] && [ "$arch" = aarch64 ]; then
    builtins=$(aarch64-linux-gnu-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ] && [ "$arch" = sparc ]; then
    builtins=$(sparc-elf-gcc -print-libgcc-file-name)
fi""")

# libc.so references libgcc helpers (__ashldi3, ...) that only the static
# libgcc defines, and it defines them hidden: a dynamic executable cannot
# import them and there is no libgcc_s on SPARC.  Link a static image the way
# init does, against the static libc and libgcc.
patch("build.sh",
      '"$sysroot/lib/libastiautils.so" "$sysroot/lib/libc.so"',
      '$utils_lib "$sysroot/lib/libc.so"', count=2)

patch("build.sh",
      """        compile_flags $link_flags -nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start \\
            -Wl,--allow-shlib-undefined \\
            -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,"$sysroot/lib" \\
            -o "$out/bin/$name" "$crt0" "$out/obj/$name.o" $extra \\
            $utils_lib "$sysroot/lib/libc.so" "$builtins\"""",
      """        if [ "$arch" = sparc ]; then
            compile_flags $link_flags -nostdlib -static -Wl,-e,_start \\
                -Wl,-Ttext-segment="${ASTIA_IMAGE_BASE:-0x40000000}" \\
                -o "$out/bin/$name" "$crt0" "$out/obj/$name.o" $extra \\
                $utils_lib "$sysroot/lib/libastia_libc.a" "$builtins"
        else
        compile_flags $link_flags -nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start \\
            -Wl,--allow-shlib-undefined \\
            -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,"$sysroot/lib" \\
            -o "$out/bin/$name" "$crt0" "$out/obj/$name.o" $extra \\
            $utils_lib "$sysroot/lib/libc.so" "$builtins"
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
PY
fi

ASTIA_ARCH=${ASTIA_ARCH:-x86_64} ASTIA_SYSROOT=$sysroot \
    ASTIA_CRT0=$PREFIX/lib/crt0.o sh "$SOURCE/build.sh"
