#!/bin/sh
# Cross-build SQLite for Astia.  The autoconf tarball builds the library and
# the shell; line editing is off because Astia has no readline.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

build=${WORK:?}/build
source=$SOURCE
sysroot=$PREFIX
crt0=${ASTIA_CRT0:-$sysroot/lib/crt0.o}
clang=${CLANG:-clang}
arch=${ASTIA_ARCH:-x86_64}
extra_lib=
case "$arch" in
    x86_64)
        target=${ASTIA_TARGET:-x86_64-unknown-elf}
        arch_flags=-mno-red-zone
        builtins_name=libclang_rt.builtins-x86_64.a
        link_flags=
        ;;
    aarch64)
        target=${ASTIA_TARGET:-aarch64-unknown-elf}
        arch_flags="-mno-outline-atomics -mstrict-align"
        builtins_name=libclang_rt.builtins-aarch64.a
        link_flags=-fuse-ld=lld
        ;;
    armv7)
        target=${ASTIA_TARGET:-armv7-linux-gnueabihf}
        arch_flags="-march=armv7-a -marm -mfloat-abi=soft -DHAVE_MREMAP=0 -ftls-model=initial-exec"
        builtins_name=libgcc.a
        link_flags=-fuse-ld=lld
        # Astia's mman.h does not declare mremap; the 8-byte TLS slot needs
        # initial-exec because libc has no __tls_get_addr.
        ac_cv_func_mremap=no
        export ac_cv_func_mremap
        ;;
    i686)
        target=${ASTIA_TARGET:-i686-linux-gnu}
        arch_flags="-mstackrealign -DHAVE_MREMAP=0 -ftls-model=initial-exec"
        builtins_name=libclang_rt.builtins-i386.a
        link_flags=-fuse-ld=lld
        # Astia's mman.h does not declare mremap; the 8-byte TLS slot needs
        # initial-exec because libc has no __tls_get_addr.
        ac_cv_func_mremap=no
        export ac_cv_func_mremap
        # The i686 libc port exports no math functions yet (only the empty
        # libm alias); link the small compat archive built below.
        extra_lib=$build/stubs/libm32.a
        ;;
    riscv64)
        target=${ASTIA_TARGET:-riscv64-unknown-elf}
        arch_flags="-march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0 -DHAVE_MREMAP=0 -ftls-model=initial-exec"
        builtins_name=libgcc.a
        # The prebuilt libc.so leaves the 128-bit long-double helpers to the
        # program; allow them unresolved instead of failing every link.
        link_flags="-fuse-ld=lld -Wl,--allow-shlib-undefined"
        # Astia's mman.h does not declare mremap; the TLS slot needs
        # initial-exec because libc has no __tls_get_addr.
        ac_cv_func_mremap=no
        export ac_cv_func_mremap
        ;;
    ppc32)
        # Link through the Linux triple so clang invokes ld.lld directly
        # instead of delegating to the host GCC; -U__linux__ keeps the
        # freestanding Astia headers on their non-Linux paths.
        target=${ASTIA_TARGET:-powerpc-linux-gnu}
        arch_flags="-m32 -mbig-endian -mno-altivec -mno-vsx -msoft-float -mabi=ibmlongdouble -U__linux__ -U__linux -DHAVE_MREMAP=0 -ftls-model=initial-exec"
        builtins_name=libgcc.a
        # The prebuilt libc.so leaves its long-double and 64-bit atomic
        # helpers to the program; allow them unresolved instead of failing
        # every link.
        link_flags="-fuse-ld=lld -Wl,--allow-shlib-undefined"
        # The ppc32 crt0 is not position independent.
        pie_flag=-Wl,--no-pie
        # Astia's mman.h does not declare mremap; the TLS slot needs
        # initial-exec because libc has no __tls_get_addr.
        ac_cv_func_mremap=no
        export ac_cv_func_mremap
        # The ppc32 libc exports no math functions yet (only the empty libm
        # alias), so link the compat archive built below, plus the IBM
        # double-double helpers libc.so leaves to the program.
        extra_lib="$build/stubs/libm32.a $sysroot/lib/libsoftfp-ppc32.a"
        ;;
    *) echo "sqlite: unknown ASTIA_ARCH '$arch'" >&2; exit 1 ;;
esac
pie_flag=${pie_flag:--Wl,-pie}
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

source=$(CDPATH= cd -- "$source" && pwd)
resource_dir=$("$clang" --target="$target" -print-resource-dir)
builtins=$(find "$resource_dir" -name "$builtins_name" -print -quit 2>/dev/null || true)
if [ -z "$builtins" ] && [ "$arch" = aarch64 ]; then
    builtins=$(aarch64-linux-gnu-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ] && [ "$arch" = armv7 ] && command -v arm-none-eabi-gcc >/dev/null 2>&1; then
    builtins=$(arm-none-eabi-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ] && [ "$arch" = riscv64 ]; then
    builtins=$(riscv64-linux-gnu-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ] && [ "$arch" = ppc32 ] &&
    command -v powerpc-elf-gcc >/dev/null 2>&1; then
    builtins=$(powerpc-elf-gcc -print-libgcc-file-name)
fi

mkdir -p "$build" "$build/stubs"
if [ "$arch" = i686 ] || [ "$arch" = ppc32 ]; then
    # Minimal math for the symbols the libc does not export yet.
    cat >"$build/math32.c" <<'C'
double fabs(double x)
{
    union { double d; unsigned long long u; } v = { x };
    v.u &= ~(1ULL << 63);
    return v.d;
}
double trunc(double x)
{
    if (x > -9223372036854775808.0 && x < 9223372036854775808.0)
        return (double)(long long)x;
    return x;
}
double floor(double x) { double t = trunc(x); return t > x ? t - 1.0 : t; }
double ceil(double x) { double t = trunc(x); return t < x ? t + 1.0 : t; }
C
    "$clang" --target="$target" $arch_flags -ffreestanding -fno-builtin -fPIC \
        -nostdinc -isystem "$resource_dir/include" -c "$build/math32.c" \
        -o "$build/math32.o"
    ar rcs "$build/stubs/libm32.a" "$build/math32.o"
fi
cat >"$build/astia-cc" <<WRAP
#!/bin/sh
case " \$* " in
  *" -c "*|*" -E "*|*" -S "*) runtime="" ;;
  *" -shared "*) runtime="-nostdlib -Wl,-shared -Wl,--sysroot=$sysroot" ;;
  *) runtime="-nostdlib -Wl,-Bdynamic $pie_flag -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,$sysroot/lib -Wl,--sysroot=$sysroot $crt0 $builtins $sysroot/lib/libc.so $sysroot/lib/libm.so" ;;
esac
exec $clang $link_flags --target=$target -Wno-unused-command-line-argument -D_POSIX_C_SOURCE=200809L -D_GNU_SOURCE -ffreestanding -fno-builtin -fPIE -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags -nostdinc -isystem "$resource_dir/include" -isystem "$sysroot/lib/include" \$runtime -L"$sysroot/lib" "\$@" $extra_lib
WRAP
chmod +x "$build/astia-cc"

cd "$source"
CC="$build/astia-cc" ./configure \
    --host="$target" --build=x86_64-pc-linux-gnu --prefix=/ \
    --enable-shared --disable-readline --disable-math \
    >"$build/configure.log" 2>&1

make -j "$jobs" >"$build/make.log" 2>&1
make install DESTDIR="$build/out" >>"$build/install.log" 2>&1

if [ ! -x "$build/out/bin/sqlite3" ]; then
    echo "sqlite: expected binary missing" >&2
    exit 1
fi
