#!/bin/sh
# Build the init release against the libc package's sysroot.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

# The upstream build.sh knows the two 64-bit ports; the bring-up targets
# need their own case (image base, flags, lld).  Patch the fetched release
# instead of editing it.
arch=${ASTIA_ARCH:-x86_64}
case "$arch" in
    riscv64)
        init_target=riscv64-unknown-elf
        init_flags="-march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0"
        init_image_base=0xFFFFFFC000000000
        init_builtins_name=libclang_rt.builtins-riscv64.a
        init_builtins_cc=riscv64-linux-gnu-gcc
        init_softfp=
        ;;
    ppc32)
        # Link through the Linux triple so clang invokes ld.lld directly
        # instead of delegating to the host GCC; -U__linux__ keeps the
        # freestanding Astia headers on their non-Linux paths.
        init_target=powerpc-linux-gnu
        init_flags="-m32 -mbig-endian -mno-altivec -mno-vsx -msoft-float -mabi=ibmlongdouble -U__linux__ -U__linux"
        init_image_base=0x20000000
        init_builtins_name=libclang_rt.builtins-powerpc.a
        init_builtins_cc=powerpc-elf-gcc
        # libc.a leaves the IBM double-double long double helpers to the
        # program; the ppc32 softfp archive (installed by libc) provides them.
        init_softfp=libsoftfp-ppc32.a
        ;;
    *)
        init_target=
        ;;
esac

if [ -n "$init_target" ]; then
    python3 - "$SOURCE" "$arch" "$init_target" "$init_flags" \
        "$init_image_base" "$init_builtins_name" "$init_builtins_cc" \
        "$init_softfp" <<'PY'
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
        echo "init: unknown ASTIA_ARCH '$arch'" >&2
        exit 1
        ;;
esac""",
      f"""    {arch})
        target=${{ASTIA_TARGET:-{target}}}
        arch_flags=${{ASTIA_ARCH_CFLAGS:-{flags}}}
        base_flag="-Wl,--image-base=${{ASTIA_IMAGE_BASE:-{image_base}}}"
        builtins_name={builtins_name}
        ;;
    *)
        echo "init: unknown ASTIA_ARCH '$arch'" >&2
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

if softfp:
    full = root + "/build.sh"
    text = open(full).read()
    old = '"$sysroot/lib/libastia_libc.a" "$builtins"'
    new = f'"$sysroot/lib/libastia_libc.a" "$sysroot/lib/{softfp}" "$builtins"'
    assert old in text, old
    open(full, "w").write(text.replace(old, new))
PY
fi

ASTIA_ARCH=${ASTIA_ARCH:-x86_64} ASTIA_SYSROOT=$PREFIX \
    ASTIA_CRT0=$PREFIX/lib/crt0.o sh "$SOURCE/build.sh"
