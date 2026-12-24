#!/bin/sh
# Build OpenSSL for Astia against the libc package's sysroot.  Only libcrypto
# and libssl are produced: the applications and the test suite need a larger
# libc surface and are out of scope for the first port.
set -eu

: "${SOURCE:?}" "${STAGING:?}" "${WORK:?}" "${VERSION:?}" "${PREFIX:?}"

common=$(CDPATH= cd -- "$(dirname -- "$0")/../common" && pwd)
. "$common/arch.sh"
clang=${CLANG:-clang}
arch=${ASTIA_ARCH:-x86_64}
case "$arch" in
    x86_64)
        target=${ASTIA_TARGET:-x86_64-unknown-elf}
        arch_flags=-mno-red-zone
        builtins_glob=libclang_rt.builtins-x86_64.a
        link_flags=
        openssl_target=linux-x86_64
        base_flag="-Wl,-no-pie -Wl,-Ttext-segment=0x40000000"
        ;;
    aarch64)
        target=${ASTIA_TARGET:-aarch64-unknown-elf}
        arch_flags="-mno-outline-atomics -mstrict-align"
        builtins_glob=libclang_rt.builtins-aarch64.a
        link_flags=-fuse-ld=lld
        openssl_target=linux-aarch64
        base_flag="-Wl,-no-pie -Wl,--image-base=0x50000000"
        ;;
    armv7)
        target=${ASTIA_TARGET:-armv7-linux-gnueabihf}
        arch_flags="-march=armv7-a -marm -mfloat-abi=soft"
        builtins_glob=libgcc.a
        link_flags=-fuse-ld=lld
        openssl_target=linux-armv4
        base_flag="-Wl,-no-pie"
        ;;
    i686)
        target=${ASTIA_TARGET:-i686-linux-gnu}
        arch_flags="-mstackrealign"
        builtins_glob=libclang_rt.builtins-i386.a
        link_flags=-fuse-ld=lld
        openssl_target=linux-x86
        base_flag="-Wl,-no-pie"
        ;;
    riscv64)
        target=${ASTIA_TARGET:-riscv64-unknown-elf}
        arch_flags="-march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0"
        builtins_glob=libclang_rt.builtins-riscv64.a
        link_flags="-fuse-ld=lld -Wl,--allow-shlib-undefined"
        openssl_target=linux64-riscv64
        base_flag="-Wl,-no-pie -Wl,--image-base=0xFFFFFFC000000000"
        ;;
    ppc32)
        target=${ASTIA_TARGET:-powerpc-unknown-elf}
        link_target=powerpc-unknown-linux-gnu
        arch_flags="-m32 -mbig-endian -mno-altivec -mno-vsx -msoft-float -mabi=ibmlongdouble -U__linux__ -U__linux"
        builtins_glob=libclang_rt.builtins-powerpc.a
        link_flags="-fuse-ld=lld -Wl,--allow-shlib-undefined"
        openssl_target=linux-ppc
        base_flag="-Wl,-no-pie -Wl,--image-base=0xFFFFFFC000000000"
        pie_flags=-Wl,--no-pie
        ;;
    *) echo "openssl: unknown ASTIA_ARCH '$arch'" >&2; exit 1 ;;
esac
link_target=${link_target:-$target}

jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

resource_dir=$($clang --target="$target" -print-resource-dir)
builtins=$(astia_builtins_archive "$resource_dir") || {
    echo "openssl: compiler runtime archive missing" >&2
    exit 1
}
pic_builtins=$builtins
integer_builtins=
if [ "$arch" = ppc32 ] && [ -f "$PREFIX/lib/libsoftfp-ppc32.a" ]; then
    pic_builtins=$PREFIX/lib/libsoftfp-ppc32.a
    integer_builtins=$WORK/libgcc-integer-ppc32.a
    integer_dir=$WORK/libgcc-integer-ppc32
    rm -rf "$integer_dir" "$integer_builtins"
    mkdir -p "$integer_dir"
    for member in _divdi3.o _moddi3.o _udivdi3.o _umoddi3.o; do
        if ! ar t "$builtins" | grep -Fxq "$member"; then
            echo "openssl: PPC libgcc is missing $member" >&2
            exit 1
        fi
        ar p "$builtins" "$member" >"$integer_dir/$member"
    done
    ar rcs "$integer_builtins" "$integer_dir"/*.o
fi
if [ -z "$builtins" ] && [ "$arch" = aarch64 ]; then
    builtins=$(aarch64-linux-gnu-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ] && [ "$arch" = riscv64 ] &&
    command -v riscv64-linux-gnu-gcc >/dev/null 2>&1; then
    builtins=$(riscv64-linux-gnu-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ] && [ "$arch" = armv7 ] && command -v arm-none-eabi-gcc >/dev/null 2>&1; then
    builtins=$(arm-none-eabi-gcc -print-libgcc-file-name)
fi

if [ -z "$builtins" ]; then
    echo "openssl: clang compiler builtins not found below $resource_dir" >&2
    exit 1
fi

# The compiler wrapper keeps OpenSSL's build system unchanged:
#  - compile steps see the Astia headers only;
#  - executable link steps (Configure's probes) get the static libc;
#  - shared link steps hand -shared to ld and leave libc undefined, so the
#    loader resolves it from the process that loads libcrypto/libssl, the same
#    way the other Astia ports do.
# Static TLS matches the rest of the userspace ABI and avoids __tls_get_addr.
cc=$WORK/astia-cc
cat >"$cc" <<EOF
#!/bin/sh
base="-L$WORK/stubs -U__linux__ -U__linux -ffreestanding -fno-builtin -fno-stack-protector -fno-asynchronous-unwind-tables -ftls-model=initial-exec $arch_flags -nostdinc -isystem $resource_dir/include -isystem $PREFIX/lib/include"
pre=""
libs=""
target_flag="--target=$target"
case " \$* " in
  *" -c "*|*" -E "*|*" -S "*) ;;
  *" -shared "*)
    target_flag="--target=$link_target"
    # clang's bare-metal driver drops -shared and defaults to static archives.
    pre="-Wl,-Bdynamic -Wl,--as-needed"
    libs="-Wl,-shared $pic_builtins $integer_builtins" ;;
  *) target_flag="--target=$link_target"
     libs="$PREFIX/lib/crt0.o $PREFIX/lib/libastia_libc.a $builtins $base_flag" ;;
esac
exec $clang $link_flags \$target_flag \$base -nostdlib \$pre "\$@" \$libs
EOF
chmod +x "$cc"

archive_tool=$(command -v llvm-ar || command -v ar)

# OpenSSL's link line asks for -ldl; the Astia libc has no separate libdl.
mkdir -p "$WORK/stubs"
"$archive_tool" rcs "$WORK/stubs/libdl.a"
# The host's -latomic must not leak into the ARM link.
"$archive_tool" rcs "$WORK/stubs/libatomic.a"
ranlib_tool=$(command -v llvm-ranlib || command -v ranlib)
nm_tool=$(command -v llvm-nm || command -v nm)

# Astia's <sys/socket.h> forward-declares struct iovec instead of defining it;
# bss_dgram reaches it through struct msghdr, so pull in <sys/uio.h> the way
# glibc's socket header does.
sed -i '0,/#include <stdio.h>/s//#include <stdio.h>\n#include <sys\/uio.h>/' \
    "$SOURCE/crypto/bio/bss_dgram.c"

(
    cd "$SOURCE"
    CC="$cc" AR="$archive_tool" RANLIB="$ranlib_tool" NM="$nm_tool" \
        perl ./Configure \
        $openssl_target shared \
        no-async no-comp no-docs no-dso no-engine no-legacy no-quic \
        no-secure-memory no-ssl3 no-weak-ssl-ciphers \
        --prefix=/usr --openssldir=/etc/ssl --libdir=lib
)

make -C "$SOURCE" -j "$jobs" build_generated libcrypto.so libssl.so

mkdir -p "$STAGING/lib" "$STAGING/lib/include/openssl"

# The loader resolves DT_NEEDED names literally, and the package format has no
# symlinks: ship the versioned soname and a second copy under the linker name.
for library in libcrypto libssl; do
    install -m 0644 "$SOURCE/$library.so.3" "$STAGING/lib/$library.so.3"
    install -m 0644 "$SOURCE/$library.so.3" "$STAGING/lib/$library.so"
done

cp "$SOURCE/include/openssl/"*.h "$STAGING/lib/include/openssl/"

# Shared objects must depend on each other only; libc stays undefined and is
# resolved from the loading process by the Astia loader.
if readelf -d "$STAGING/lib/libcrypto.so.3" | grep -q 'NEEDED'; then
    echo "openssl: libcrypto must not link another shared object" >&2
    exit 1
fi
if ! readelf -d "$STAGING/lib/libssl.so.3" | grep -q 'NEEDED.*libcrypto\.so\.3'; then
    echo "openssl: libssl is not linked against libcrypto.so.3" >&2
    exit 1
fi
if readelf -d "$STAGING/lib/libssl.so.3" | grep 'NEEDED' |
    grep -qv 'libcrypto\.so\.3'; then
    echo "openssl: libssl links an unexpected shared object" >&2
    exit 1
fi
