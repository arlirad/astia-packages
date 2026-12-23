#!/bin/sh
# Build the curl tool for Astia.  libcurl and mbedTLS are linked statically, so
# the image needs nothing beyond libc to run it.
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
    *) echo "curl: unknown ASTIA_ARCH '$arch'" >&2; exit 1 ;;
esac

jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}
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

mbedtls_static=$WORK/mbedtls-static
rm -rf "$mbedtls_static"
mkdir -p "$mbedtls_static/lib" "$mbedtls_static/include"
cp -R "$PREFIX/lib/include/mbedtls" "$mbedtls_static/include/mbedtls"
if [ -d "$PREFIX/lib/include/psa" ]; then
    cp -R "$PREFIX/lib/include/psa" "$mbedtls_static/include/psa"
fi
for library in libmbedtls.a libmbedx509.a libmbedcrypto.a; do
    cp "$PREFIX/lib/$library" "$mbedtls_static/lib/$library"
done

mkdir -p "$build"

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
    exec $clang $link_flags --target=$target -D__linux__ -D_POSIX_C_SOURCE=200809L -ffreestanding -fno-builtin -fPIE -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags -nostdinc -isystem "$resource_dir/include" -isystem "$PREFIX/lib/include" -include "$root/errno-macros.h" "\$@" "$PREFIX/lib/crt0.o" "$builtins" "$PREFIX/lib/libc.so"
else
    exec $clang $link_flags --target=$target -D__linux__ -D_POSIX_C_SOURCE=200809L -ffreestanding -fno-builtin -fPIE -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags -nostdinc -isystem "$resource_dir/include" -isystem "$PREFIX/lib/include" -include "$root/errno-macros.h" "\$@"
fi
WRAPPER
chmod +x "$cc"
cp "$root/errno-macros.h" "$WORK/errno-macros.h" 2>/dev/null || true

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
        --with-mbedtls="$mbedtls_static" --without-libidn2 --without-brotli \
        --without-zstd --without-nghttp2 --without-libpsl \
        --with-ca-bundle=/etc/ssl/certs/ca-certificates.crt \
        CC="$cc" \
        CPPFLAGS="-I$PREFIX/lib/include" \
        CFLAGS='-O2 -fPIC -ftls-model=initial-exec -fvisibility=default' \
        LDFLAGS="-nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,$PREFIX/lib -L$mbedtls_static/lib -L$PREFIX/lib"
)

make -C "$build/lib" -j "$jobs"
make -C "$build/src" -j "$jobs"

echo "curl: built $build/src/curl"
