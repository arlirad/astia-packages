#!/bin/sh
# Build libcurl for Astia against the libc and mbedTLS packages.  Only the
# library is packaged here; the curl tool is its own package.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
clang=${CLANG:-clang}
target=${ASTIA_TARGET:-x86_64-unknown-elf}
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}
out=$WORK/result
build=$WORK/build

resource_dir=$($clang --target="$target" -print-resource-dir)
builtins=$resource_dir/lib/linux/libclang_rt.builtins-x86_64.a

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
    exec $clang --target=$target -D__linux__ -D_POSIX_C_SOURCE=200809L -ffreestanding -fno-builtin -fPIE -fno-stack-protector -fno-asynchronous-unwind-tables -mno-red-zone -nostdinc -isystem "$resource_dir/include" -isystem "$PREFIX/lib/include" -include "$root/errno-macros.h" "\$@" "$PREFIX/lib/crt0.o" "$builtins" "$PREFIX/lib/libc.so"
else
    exec $clang --target=$target -D__linux__ -D_POSIX_C_SOURCE=200809L -ffreestanding -fno-builtin -fPIE -fno-stack-protector -fno-asynchronous-unwind-tables -mno-red-zone -nostdinc -isystem "$resource_dir/include" -isystem "$PREFIX/lib/include" -include "$root/errno-macros.h" "\$@"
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
        LDFLAGS="-nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,$PREFIX/lib -L$PREFIX/lib"
)

make -C "$build/lib" -j "$jobs"

$clang --target="$target" -nostdlib -Wl,-shared -Wl,-soname,libcurl.so \
    -o "$out/libcurl.so" \
    -Wl,--whole-archive "$build/lib/.libs/libcurl.a" -Wl,--no-whole-archive \
    -Wl,-Bdynamic "$PREFIX/lib/libmbedtls.so" "$PREFIX/lib/libmbedx509.so" \
    "$PREFIX/lib/libmbedcrypto.so" "$builtins"

echo "libcurl: built $out/libcurl.so"
