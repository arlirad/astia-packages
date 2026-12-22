#!/bin/sh
# Build libffi (static) for Astia against the libc package's sysroot.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
build=${WORK:?}/build
source=$SOURCE
sysroot=$PREFIX
crt0=${ASTIA_CRT0:-$sysroot/lib/crt0.o}
clang=${CLANG:-clang}
arch=${ASTIA_ARCH:-x86_64}
# ac_cv_c_bigendian is a run test; seed it per target.
bigendian=no
link_flags=
exe_link_flags=-Wl,-pie
shared_link_flags=
case "$arch" in
    x86_64)
        target=${ASTIA_TARGET:-x86_64-unknown-elf}
        arch_flags=-mno-red-zone
        builtins_glob=libclang_rt.builtins-x86_64.a
        ;;
    aarch64)
        target=${ASTIA_TARGET:-aarch64-unknown-elf}
        arch_flags="-mno-outline-atomics -mstrict-align"
        builtins_glob=libclang_rt.builtins-aarch64.a
        link_flags=-fuse-ld=lld
        ;;
    armv7)
        target=${ASTIA_TARGET:-armv7-linux-gnueabihf}
        arch_flags="-march=armv7-a -marm -mfloat-abi=soft"
        builtins_glob=libclang_rt.builtins-arm.a
        link_flags=-fuse-ld=lld
        ;;
    i686)
        target=${ASTIA_TARGET:-i686-linux-gnu}
        arch_flags=-mstackrealign
        builtins_glob=libclang_rt.builtins-i386.a
        link_flags=-fuse-ld=lld
        ;;
    mips)
        target=${ASTIA_TARGET:-mips-linux-gnu}
        # Astia has no <sys/cachectl.h>; clang's __GNUC__ imitation is too
        # old for libffi to pick its clear_cache builtin on its own.
        arch_flags="-mabi=32 -DUSE__BUILTIN___CLEAR_CACHE=1"
        builtins_glob=libclang_rt.builtins-mips.a
        # lld links the configure tests, but not as a PIE: crt0's %hi/%lo
        # relocations against main are not PIE relative.  The shlib helpers
        # (__divdi3 and friends) come from the consumer's libgcc.
        link_flags=-fuse-ld=lld
        exe_link_flags="-Wl,--no-pie -Wl,--allow-shlib-undefined"
        shared_link_flags=-Wl,--allow-shlib-undefined
        bigendian=yes
        ;;
    mips64)
        target=${ASTIA_TARGET:-mips64-linux-gnuabi64}
        arch_flags="-mabi=64 -DUSE__BUILTIN___CLEAR_CACHE=1"
        builtins_glob=libclang_rt.builtins-mips64.a
        link_flags=-fuse-ld=lld
        exe_link_flags="-Wl,--no-pie -Wl,--allow-shlib-undefined"
        shared_link_flags=-Wl,--allow-shlib-undefined
        bigendian=yes
        ;;
    sparc)
        target=${ASTIA_TARGET:-sparc-linux-gnu}
        arch_flags=-mcpu=v8
        builtins_glob=libclang_rt.builtins-sparc.a
        # lld has no SPARC backend; link with the GNU bfd linker.
        sparc_ld=$(command -v sparc-elf-ld) ||
            { echo "libffi: sparc-elf-ld not found in PATH" >&2; exit 1; }
        link_flags="-fuse-ld=$sparc_ld"
        bigendian=yes
        ;;
    riscv64)
        target=${ASTIA_TARGET:-riscv64-unknown-elf}
        arch_flags="-march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0"
        builtins_glob=libclang_rt.builtins-riscv64.a
        link_flags="-fuse-ld=lld -Wl,--allow-shlib-undefined"
        exe_link_flags="-Wl,--allow-shlib-undefined"
        shared_link_flags=-Wl,--allow-shlib-undefined
        ;;
    *)
        echo "libffi: ASTIA_ARCH '$arch' is not supported" >&2
        exit 1
        ;;
esac
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

# The libc package installs headers under lib/include; a raw sysroot keeps
# them under include/.
if [ -d "$sysroot/lib/include" ]; then
    sysinclude=$sysroot/lib/include
else
    sysinclude=$sysroot/include
fi

source=$(CDPATH= cd -- "$source" && pwd)
resource_dir=$("$clang" --target="$target" -print-resource-dir)
builtins=$(find "$resource_dir" -name "$builtins_glob" -print -quit 2>/dev/null || true)
if [ -z "$builtins" ] && [ "$arch" = riscv64 ] &&
    command -v riscv64-linux-gnu-gcc >/dev/null 2>&1; then
    builtins=$(riscv64-linux-gnu-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ]; then
    # Clang only ships x86 builtins; borrow another compiler's runtime for
    # the targets that have one.
    case "$arch" in
        aarch64)
            if command -v aarch64-linux-gnu-gcc >/dev/null 2>&1; then
                builtins=$(aarch64-linux-gnu-gcc -print-libgcc-file-name)
            fi
            ;;
        armv7)
            if command -v arm-none-eabi-gcc >/dev/null 2>&1; then
                builtins=$(arm-none-eabi-gcc -print-libgcc-file-name)
            fi
            ;;
    esac
fi
if [ "$arch" = sparc ] && [ -n "${ASTIA_SPARC_SOFTFP_ARCHIVE:-}" ]; then
    # clang's SPARC codegen calls the soft-quad helpers for 128-bit long
    # double; the libc sysroot does not carry them.
    builtins="${builtins:+$builtins }$ASTIA_SPARC_SOFTFP_ARCHIVE"
fi
if [ -z "$builtins" ] && [ "$arch" != mips ] && [ "$arch" != mips64 ] \
    && [ "$arch" != sparc ]; then
    echo "libffi: compiler builtins not found for $arch" >&2
    exit 1
fi

# Astia's heap is not executable; libffi's bare-metal fallback assumes it is.
for patch_file in "$root"/patches/*.patch; do
    [ -e "$patch_file" ] || break
    echo "libffi: applying $(basename "$patch_file")"
    (cd "$source" && patch -p1 --batch <"$patch_file")
done

mkdir -p "$build"

cat >"$build/astia-cc" <<WRAP
#!/bin/sh
case " \$* " in
  *" -c "*|*" -E "*|*" -S "*) runtime="" ;;
  *" -shared "*) runtime="-nostdlib -Wl,-shared $shared_link_flags -Wl,--sysroot=$sysroot" ;;
  *) runtime="-nostdlib -Wl,-Bdynamic $exe_link_flags -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,$sysroot/lib -Wl,--sysroot=$sysroot $crt0 $builtins $sysroot/lib/libc.so" ;;
esac
exec $clang $link_flags --target=$target -Wno-unused-command-line-argument -D_POSIX_C_SOURCE=200809L -ffreestanding -fno-builtin -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags -nostdinc -isystem "$resource_dir/include" -isystem "$root/../common/overlay" -isystem "$sysinclude" \$runtime -L"$sysroot/lib" "\$@"
WRAP
chmod +x "$build/astia-cc"
launcher=${TMPDIR:-/tmp}/astia-libffi-cc-$(printf '%s' "$build" | sha256sum | awk '{print $1}')
ln -sfn "$build/astia-cc" "$launcher"

cd "$build"
# The endianness probe is a run test, which a cross build cannot execute.
ac_cv_c_bigendian=$bigendian \
CC="$launcher" CFLAGS="-O2 -fno-pic -fno-pie" \
    "$source/configure" \
    --host="$target" \
    --build=x86_64-pc-linux-gnu \
    --prefix="$build/out" \
    --disable-shared \
    --disable-docs \
    --disable-exec-static-tramp

# configure's link tests need crt0/libc, but libtool refuses to build
# libffi.la from those non-libtool objects; the library itself does not link.
sed -i 's|^LDFLAGS = .*|LDFLAGS =|; s|^LIBS = .*|LIBS =|' "$build/Makefile"

make -C "$build" -j "$jobs"
make -C "$build" install

# The pc file records the throwaway build prefix; describe the installed
# layout instead (the package root is /, headers live under lib/include).
sed -i 's|^prefix=.*|prefix=/|; s|^includedir=.*|includedir=${prefix}/lib/include|' \
    "$build/out/lib/pkgconfig/libffi.pc"

if [ ! -f "$build/out/lib/libffi.a" ]; then
    echo "libffi: expected library missing" >&2
    exit 1
fi
