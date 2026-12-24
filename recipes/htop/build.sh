#!/bin/sh
# Cross-build htop for Astia.  The ncurses package is narrow-character and
# Astia has no libcap/libsensors/hwloc, so the optional backends stay off.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

common=$(CDPATH= cd -- "$(dirname -- "$0")/../common" && pwd)
. "$common/arch.sh"
root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
build=${WORK:?}/build
source=$SOURCE
sysroot=$PREFIX
crt0=${ASTIA_CRT0:-$sysroot/lib/crt0.o}
clang=${CLANG:-clang}
arch=${ASTIA_ARCH:-x86_64}
case "$arch" in
    x86_64)
        target=${ASTIA_TARGET:-x86_64-unknown-elf}
        arch_flags=-mno-red-zone
        builtins_glob=libclang_rt.builtins-x86_64.a
        extra_runtime=
        ;;
    aarch64)
        target=${ASTIA_TARGET:-aarch64-unknown-elf}
        arch_flags="-mno-outline-atomics -mstrict-align"
        builtins_glob=libclang_rt.builtins-aarch64.a
        # The AArch64 backend calls floorf for htop's float rounding; the
        # Astia libc only has the double-precision floor(), so link a shim.
        extra_runtime=$build/floorf.o
        ;;
    i686)
        target=${ASTIA_TARGET:-i686-linux-gnu}
        arch_flags="-mstackrealign"
        builtins_glob=libclang_rt.builtins-i386.a
        # The i686 libc exports no math functions yet.
        extra_runtime="$build/math32.o $build/syscall.o"
        # The libc has no <syscall.h> or <linux/capability.h>; htop's use of
        # them is satisfied by the local headers and the ENOSYS stub.
        extra_include="-isystem $root/compat-i686"
        ;;
    armv7)
        target=${ASTIA_TARGET:-armv7-linux-gnueabihf}
        arch_flags="-march=armv7-a -marm -mfloat-abi=soft"
        builtins_glob=libclang_rt.builtins-arm.a
        # The armv7 libc exports no math functions yet.
        extra_runtime="$build/math32.o $build/syscall.o"
        # The libc has no <syscall.h> or <linux/capability.h>; htop's use of
        # them is satisfied by the local headers and the ENOSYS stub.
        extra_include="-isystem $root/compat-i686"
        ;;
    riscv64)
        target=${ASTIA_TARGET:-riscv64-unknown-elf}
        arch_flags="-march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0 -Wl,--allow-shlib-undefined"
        builtins_glob=libclang_rt.builtins-riscv64.a
        link_flags="-fuse-ld=lld -Wl,--allow-shlib-undefined"
        # The backend calls floorf for htop's float rounding; the Astia libc
        # only has the double-precision floor(), so link a shim.
        extra_runtime=$build/floorf.o
        ;;
    ppc32)
        target=${ASTIA_TARGET:-powerpc-unknown-elf}
        link_target=powerpc-unknown-linux-gnu
        arch_flags="-m32 -mbig-endian -mno-altivec -mno-vsx -msoft-float -mabi=ibmlongdouble -U__linux__ -U__linux -Wl,--allow-shlib-undefined"
        builtins_glob=libclang_rt.builtins-powerpc.a
        link_flags="-fuse-ld=lld -Wl,--allow-shlib-undefined"
        # The backend calls floorf for htop's float rounding; the Astia libc
        # only has the double-precision floor(), so link a shim.
        extra_runtime=$build/math32.o
        pie_flags=-Wl,--no-pie
        softfp=$sysroot/lib/libsoftfp-ppc32.a
        ;;
    *) echo "htop: unknown ASTIA_ARCH '$arch'" >&2; exit 1 ;;
esac
link_target=${link_target:-$target}
softfp=${softfp:-}
pie_flags=${pie_flags:--Wl,-pie}
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

source=$(CDPATH= cd -- "$source" && pwd)
resource_dir=$("$clang" --target="$target" -print-resource-dir)
builtins=$(astia_builtins_archive "$resource_dir") || {
    echo "htop: compiler runtime archive missing" >&2
    exit 1
}
if [ -z "$builtins" ] && [ "$arch" = aarch64 ]; then
    builtins=$(aarch64-linux-gnu-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ] && [ "$arch" = riscv64 ] &&
    command -v riscv64-linux-gnu-gcc >/dev/null 2>&1; then
    builtins=$(riscv64-linux-gnu-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ] && [ "$arch" = armv7 ] &&
    command -v arm-none-eabi-gcc >/dev/null 2>&1; then
    builtins=$(arm-none-eabi-gcc -print-libgcc-file-name)
fi

mkdir -p "$build"
cat >"$build/astia-cc" <<WRAP
#!/bin/sh
case " \$* " in
  *" -c "*|*" -E "*|*" -S "*) target_flag="--target=$target"; runtime="" ;;
  *" -shared "*) target_flag="--target=$link_target"; runtime="-nostdlib -Wl,-shared -Wl,--sysroot=$sysroot" ;;
  *) target_flag="--target=$link_target"; runtime="-nostdlib -Wl,-Bdynamic -Wl,-pie $pie_flags -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,$sysroot/lib -Wl,--sysroot=$sysroot $crt0 $builtins $extra_runtime $sysroot/lib/libc.so $softfp" ;;
esac
exec $clang \$target_flag -Wno-unused-command-line-argument -D_POSIX_C_SOURCE=200809L -D_GNU_SOURCE -ffreestanding -fPIE -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags -nostdinc -isystem "$resource_dir/include" -isystem "$sysroot/lib/include" ${extra_include:-} \$runtime -L"$sysroot/lib" "\$@"
WRAP
chmod +x "$build/astia-cc"

if [ "$arch" = aarch64 ] || [ "$arch" = riscv64 ]; then
    cat >"$build/floorf.c" <<'SHIM'
double floor(double);
float floorf(float value) { return (float) floor((double) value); }
SHIM
    "$build/astia-cc" -c "$build/floorf.c" -o "$build/floorf.o"
fi

if [ "$arch" = ppc32 ]; then
    "$build/astia-cc" -c "$root/../common/compat/math32.c" -o "$build/math32.o"
fi

if [ "$arch" = i686 ] || [ "$arch" = armv7 ]; then
    "$build/astia-cc" -c "$root/../common/compat/math32.c" -o "$build/math32.o"
    "$build/astia-cc" -c "$root/compat-i686/syscall.c" -o "$build/syscall.o"
    # ffsl() is not in the i686 libc; long is 32 bits there, so ffs() is the
    # same operation.
    sed -i 's/ffsl(hugePageSize)/ffs((int)hugePageSize)/' "$source/linux/LinuxMachine.c"
fi

cd "$source"
if [ "$arch" = riscv64 ]; then
    # Astia's headers require C11, but htop's header probes pin -std=c99.
    sed -i 's/-std=c99/-std=gnu11/g' configure
fi
# Point configure at the package's narrow ncurses instead of letting the
# host pkg-config pick its own libncursesw.
CC="$build/astia-cc" PKG_CONFIG=false \
    CURSES_CFLAGS="-I$sysroot/lib/include" CURSES_LIBS="-L$sysroot/lib -lncurses -ltinfo" \
    ./configure \
    --host="$target" --build=x86_64-pc-linux-gnu --prefix=/ \
    --disable-unicode --disable-affinity --disable-hwloc \
    --disable-capabilities --disable-sensors \
    >"$build/configure.log" 2>&1

make -j "$jobs" >"$build/make.log" 2>&1
make install DESTDIR="$build/out" >>"$build/install.log" 2>&1

if [ ! -x "$build/out/bin/htop" ]; then
    echo "htop: expected binary missing" >&2
    exit 1
fi
