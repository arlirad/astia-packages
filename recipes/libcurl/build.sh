#!/bin/sh
# Build libcurl for Astia against the libc and mbedTLS packages.  Only the
# library is packaged here; the curl tool is its own package.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
clang=${CLANG:-clang}
arch=${ASTIA_ARCH:-x86_64}
case "$arch" in
    x86_64)
        target=${ASTIA_TARGET:-x86_64-unknown-elf}
        arch_flags=-mno-red-zone
        builtins_glob=libclang_rt.builtins-x86_64.a
        link_flags=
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
        arch_flags="-mstackrealign"
        builtins_glob=libclang_rt.builtins-i386.a
        link_flags=-fuse-ld=lld
        ;;
    riscv64)
        target=${ASTIA_TARGET:-riscv64-unknown-elf}
        arch_flags="-march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0"
        builtins_glob=libclang_rt.builtins-riscv64.a
        link_flags="-fuse-ld=lld -Wl,--allow-shlib-undefined"
        ;;
    ppc32)
        # Link through the Linux triple so clang invokes ld.lld directly
        # instead of delegating to the host GCC; -U__linux__ keeps the
        # freestanding Astia headers on their non-Linux paths.
        target=${ASTIA_TARGET:-powerpc-linux-gnu}
        arch_flags="-m32 -mbig-endian -mno-altivec -mno-vsx -msoft-float -mabi=ibmlongdouble -U__linux__ -U__linux"
        builtins_glob=libclang_rt.builtins-powerpc.a
        link_flags="-fuse-ld=lld -Wl,--allow-shlib-undefined"
        # The ppc32 startup object is not position independent.
        pie_flag=-Wl,--no-pie
        softfp=$PREFIX/lib/libsoftfp-ppc32.a
        ;;
    *) echo "libcurl: unknown ASTIA_ARCH '$arch'" >&2; exit 1 ;;
esac
pie_flag=${pie_flag:--Wl,-pie}
softfp=${softfp:-}
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}
out=$WORK/result
build=$WORK/build

resource_dir=$($clang --target="$target" -print-resource-dir)
builtins=$(find "$resource_dir" -name "$builtins_glob" -print -quit 2>/dev/null || true)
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
if [ -z "$builtins" ] && [ "$arch" = ppc32 ] &&
    command -v powerpc-elf-gcc >/dev/null 2>&1; then
    builtins=$(powerpc-elf-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ]; then
    echo "libcurl: compiler builtins not found" >&2
    exit 1
fi

# The shared library cannot carry the bare-metal libgcc: its objects are not
# position independent.  Resolve those helpers from the executable instead.
shared_builtins=$builtins
if [ "$arch" = ppc32 ]; then
    shared_builtins=
fi

mkdir -p "$out" "$build"

config_compat=$WORK/compat
mkdir -p "$config_compat"
ln -sfn "$PREFIX" "$config_compat/sysroot"

cc=$WORK/astia-cc
cat >"$cc" <<WRAPPER
#!/bin/sh
link=1
for argument in "\$@"; do
    case "\$argument" in
        -c|-E|-S|-M|-MM) link=0 ;;
    esac
done
if [ "\$link" -eq 1 ]; then
    exec $clang $link_flags --target=$target -D__linux__ -D_POSIX_C_SOURCE=200809L -ffreestanding -fno-builtin -fPIE -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags -nostdinc -isystem "$resource_dir/include" -isystem "$PREFIX/lib/include" -include "$root/errno-macros.h" "\$@" "$PREFIX/lib/crt0.o" "$builtins" "$PREFIX/lib/libc.so" "$softfp"
else
    exec $clang $link_flags --target=$target -D__linux__ -D_POSIX_C_SOURCE=200809L -ffreestanding -fno-builtin -fPIE -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags -nostdinc -isystem "$resource_dir/include" -isystem "$PREFIX/lib/include" -include "$root/errno-macros.h" "\$@"
fi
WRAPPER
chmod +x "$cc"

if [ ! -x "$SOURCE/configure" ]; then
    ( cd "$SOURCE" && ./buildconf >/dev/null )
fi

(
    cd "$build"
    CONFIG_SITE="$root/config.site" PKG_CONFIG=/bin/false \
    "$SOURCE/configure" \
        --host="$target" --build=x86_64-pc-linux-gnu \
        --disable-shared --enable-static \
        --disable-ldap --disable-ldaps --disable-rtsp --disable-dict \
        --disable-telnet --disable-tftp --disable-pop3 --disable-imap \
        --disable-smtp --disable-gopher --disable-mqtt --disable-manual \
        --disable-threaded-resolver --disable-ipv6 --disable-alt-svc \
        --disable-hsts --disable-aws-sigv4 \
        --with-mbedtls="$PREFIX" --without-libidn2 --without-brotli --without-zstd \
        --without-nghttp2 --without-libpsl \
        --with-ca-bundle=/etc/ssl/certs/ca-certificates.crt \
        CC="$cc" \
        CPPFLAGS="-I$PREFIX/lib/include" \
        CFLAGS='-O2 -fPIC -ftls-model=initial-exec -fvisibility=default' \
        LDFLAGS="-nostdlib -Wl,-Bdynamic $pie_flag -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,$PREFIX/lib -L$PREFIX/lib"
)

make -C "$build/lib" -j "$jobs"

# -shared must be a driver flag: on a Linux target triple the driver
# defaults to PIE, and -Wl,-shared does not suppress that.  The bare-metal
# riscv64 driver is the reverse: it ignores a plain -shared.
shared_flag=-shared
if [ "$arch" = riscv64 ]; then
    shared_flag=-Wl,-shared
fi
$clang $link_flags --target="$target" -nostdlib $shared_flag -Wl,-soname,libcurl.so \
    -o "$out/libcurl.so" \
    -Wl,--whole-archive "$build/lib/.libs/libcurl.a" -Wl,--no-whole-archive \
    -Wl,-Bdynamic "$PREFIX/lib/libmbedtls.so" "$PREFIX/lib/libmbedx509.so" \
    "$PREFIX/lib/libmbedcrypto.so" $shared_builtins

echo "libcurl: built $out/libcurl.so"
