#!/bin/sh
# Build the curl tool for Astia.  libcurl and mbedTLS are linked statically, so
# the image needs nothing beyond libc to run it.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
clang=${CLANG:-clang}
target=${ASTIA_TARGET:-x86_64-unknown-elf}
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}
build=$WORK/build

resource_dir=$($clang --target="$target" -print-resource-dir)
builtins=$resource_dir/lib/linux/libclang_rt.builtins-x86_64.a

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
    exec $clang --target=$target -D__linux__ -D_POSIX_C_SOURCE=200809L -ffreestanding -fno-builtin -fPIE -fno-stack-protector -fno-asynchronous-unwind-tables -mno-red-zone -nostdinc -isystem "$resource_dir/include" -isystem "$PREFIX/lib/include" -include "$root/errno-macros.h" "\$@" "$PREFIX/lib/crt0.o" "$builtins" "$PREFIX/lib/libc.so"
else
    exec $clang --target=$target -D__linux__ -D_POSIX_C_SOURCE=200809L -ffreestanding -fno-builtin -fPIE -fno-stack-protector -fno-asynchronous-unwind-tables -mno-red-zone -nostdinc -isystem "$resource_dir/include" -isystem "$PREFIX/lib/include" -include "$root/errno-macros.h" "\$@"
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
