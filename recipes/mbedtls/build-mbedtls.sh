#!/bin/sh
set -eu

# Cross-build Mbed TLS for Astia and install it into an Astia sysroot.
#
# The release tarball is pinned by version and SHA-256 so a build cannot
# silently pick up different crypto code; update both values together when
# refreshing it.  The download is cached, so repeated builds do not need the
# network.
#
# The library is configured for a freestanding target:
#   * no socket/timing helpers (the application owns the transport),
#   * no platform entropy; Astia's getentropy() drives MBEDTLS_ENTROPY_HARDWARE_ALT,
#   * a clock_gettime(CLOCK_MONOTONIC) millisecond clock for TLS 1.3 tickets.

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
version=${VERSION:?}
sha256=ec35b18a6c593cf98c3e30db8b98ff93e8940a8c4e690e66b41dfc011d678110
url=${ASTIA_MBEDTLS_URL:-https://github.com/Mbed-TLS/mbedtls/releases/download/mbedtls-$version/mbedtls-$version.tar.bz2}
build=${MBEDTLS_BUILD:-$root/build/user/mbedtls}
sysroot=${ASTIA_SYSROOT:-$build/sysroot}
install=${MBEDTLS_INSTALL:-$sysroot}
cache=${ASTIA_USERSPACE_CACHE:-$root/build/userspace/cache}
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
        ;;
    *) echo "mbedtls: unknown ASTIA_ARCH '$arch'" >&2; exit 1 ;;
esac
# The bare-metal riscv64 driver ignores a plain -shared (it treats it as a
# compile-only flag); pass it straight to lld there.
shared_flag=-shared
if [ "$arch" = riscv64 ]; then
    shared_flag=-Wl,-shared
fi
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}
tarball=$cache/mbedtls-$version.tar.bz2

for command in sha256sum tar make install mkdir rm cp mv awk; do
    command -v "$command" >/dev/null 2>&1 || {
        echo "mbedtls: required command not found: $command" >&2
        exit 1
    }
done

archive_tool=${AR:-$(command -v llvm-ar || command -v ar || true)}
if [ -z "$archive_tool" ]; then
    echo "mbedtls: neither llvm-ar nor ar was found" >&2
    exit 1
fi

if [ ! -d "$sysroot/lib/include" ]; then
    echo "mbedtls: Astia sysroot headers missing: $sysroot/lib/include" >&2
    exit 1
fi

verify() {
    printf '%s  %s\n' "$sha256" "$1" | sha256sum -c --status 2>/dev/null
}

fetch() {
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL --max-time 120 "$url" -o "$1"
    elif command -v wget >/dev/null 2>&1; then
        wget -q -T 120 -O "$1" "$url"
    else
        echo "mbedtls: curl or wget is required to fetch $url" >&2
        return 1
    fi
}

if [ ! -f "$tarball" ] || ! verify "$tarball"; then
    mkdir -p "$cache"
    temporary=$tarball.$$
    trap 'rm -f "$temporary"' EXIT INT TERM

    fetch "$temporary" || {
        echo "mbedtls: download failed: $url" >&2
        exit 1
    }
    verify "$temporary" || {
        echo "mbedtls: checksum mismatch for $url" >&2
        exit 1
    }
    mv -f "$temporary" "$tarball"
    trap - EXIT INT TERM
fi

build_key=$(
    {
        printf '%s %s %s %s\n' "$version" "$sha256" "$target" "$sysroot"
        sha256sum "$root/toolchain/build-mbedtls.sh"
        "$clang" --version
    } | sha256sum | awk '{print $1}'
)

libraries_installed() {
    for library in libmbedcrypto.a libmbedtls.a libmbedx509.a \
        libmbedcrypto.so libmbedtls.so libmbedx509.so; do
        [ -f "$install/lib/$library" ] || return 1
    done
    [ -d "$install/include/mbedtls" ]
}

if [ -f "$build/.astia-build-key" ] &&
    [ "$(cat "$build/.astia-build-key")" = "$build_key" ] &&
    [ -f "$build/source/library/libmbedtls.a" ] &&
    libraries_installed; then
    echo "mbedtls: up to date ($install)"
    exit 0
fi

rm -rf "$build/source"
mkdir -p "$build/source" "$install/include" "$install/lib"
tar -xjf "$tarball" -C "$build/source" --strip-components=1
source=$build/source

# Freestanding configuration: drop helpers that assume a hosted POSIX socket
# environment, then add the Astia platform hooks.
awk '
    /^#define MBEDTLS_NET_C$/ { print "//#define MBEDTLS_NET_C"; next }
    /^#define MBEDTLS_TIMING_C$/ { print "//#define MBEDTLS_TIMING_C"; next }
    { print }
    END {
        print ""
        print "/* Astia: freestanding platform hooks in astia_platform.c. */"
        print "#define MBEDTLS_NO_PLATFORM_ENTROPY"
        print "#define MBEDTLS_ENTROPY_HARDWARE_ALT"
        print "#define MBEDTLS_PLATFORM_MS_TIME_ALT"
    }
' "$source/include/mbedtls/mbedtls_config.h" > "$build/mbedtls_config.h"
mv -f "$build/mbedtls_config.h" "$source/include/mbedtls/mbedtls_config.h"

resource_dir=$("$clang" --target="$target" -print-resource-dir)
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
    echo "mbedtls: compiler builtins not found" >&2
    exit 1
fi
cat > "$build/cc" <<EOF
#!/bin/sh
exec $clang $link_flags --target=$target -ffreestanding -fno-builtin -fno-stack-protector \\
    -fno-asynchronous-unwind-tables $arch_flags -nostdinc \\
    -isystem "$resource_dir/include" -isystem "$root/../common/overlay" -isystem "$sysroot/lib/include" "\$@"
EOF
chmod +x "$build/cc"

cat > "$build/astia_platform.c" <<'EOF'
/* Astia platform hooks for Mbed TLS (MBEDTLS_ENTROPY_HARDWARE_ALT and
 * MBEDTLS_PLATFORM_MS_TIME_ALT).  getentropy() is served by the kernel. */

#include <time.h>
#include <unistd.h>

#include "mbedtls/platform_time.h"

mbedtls_ms_time_t mbedtls_ms_time(void) {
    struct timespec now;

    if (clock_gettime(CLOCK_MONOTONIC, &now) != 0)
        return 0;

    return (mbedtls_ms_time_t) now.tv_sec * 1000 + now.tv_nsec / 1000000;
}

int mbedtls_hardware_poll(void* data, unsigned char* output, size_t len,
                          size_t* olen) {
    (void) data;

    if (getentropy(output, len) != 0) {
        *olen = 0;
        return -1;
    }

    *olen = len;
    return 0;
}
EOF

(
    cd "$source"
    make lib -j "$jobs" CC="$build/cc" AR="$archive_tool" CFLAGS='-O2 -fPIC -ftls-model=initial-exec'
)

"$build/cc" -O2 -fPIC -I"$source/include" -I"$source/library" \
    -c "$build/astia_platform.c" -o "$build/astia_platform.o"
"$archive_tool" rcs "$source/library/libmbedcrypto.a" "$build/astia_platform.o"

rm -rf "$install/include/mbedtls" "$install/include/psa"
cp -R "$source/include/mbedtls" "$install/include/mbedtls"
cp -R "$source/include/psa" "$install/include/psa"
for library in libmbedcrypto.a libmbedtls.a libmbedx509.a; do
    install -m 0644 "$source/library/$library" "$install/lib/$library"
done

# Shared objects for the image.  Astia's loader resolves a DT_NEEDED name as
# /lib/<name> (dl/ld.c), so libcurl is linked against these and the image
# ships all three.  Undefined libc and compiler-builtin symbols are
# intentional: the loader resolves them from the libc.so every executable
# already links, exactly like the static archives do at executable link time.
link_shared() {
    name=$1
    archive=$2
    shift 2

    # Dependencies are named by path, never with -l: the driver's default
    # search path contains the host's own libmbed*.a, and a host archive
    # without -fPIC would be picked instead of ours.
    # -shared must be a driver flag: on a Linux target triple the driver
    # defaults to PIE, and -Wl,-shared does not suppress that, so the linker
    # receives both -shared and -pie.
    "$build/cc" -O2 -fPIC -nostdlib $shared_flag -Wl,-soname,"$name" \
        -o "$build/$name" -Wl,--whole-archive "$archive" \
        -Wl,--no-whole-archive -Wl,-Bdynamic "$@" "$builtins"
}

link_shared libmbedcrypto.so "$source/library/libmbedcrypto.a"
link_shared libmbedx509.so "$source/library/libmbedx509.a" "$build/libmbedcrypto.so"
link_shared libmbedtls.so "$source/library/libmbedtls.a" \
    "$build/libmbedx509.so" "$build/libmbedcrypto.so"

for shared in libmbedcrypto.so libmbedx509.so libmbedtls.so; do
    install -m 0755 "$build/$shared" "$install/lib/$shared"
done

printf '%s\n' "$build_key" > "$build/.astia-build-key"
echo "mbedtls: installed $version into $install"
