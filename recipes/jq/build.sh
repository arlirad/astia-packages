#!/bin/sh
# Cross-build jq for Astia against the libc package's sysroot.  The release
# tarball ships configure and the bundled oniguruma, so no maintainer tools are
# needed; oniguruma is built statically with jq.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
build=${WORK:?}/build
source=${SOURCE:?}
sysroot=${PREFIX:?}
crt0=${sysroot}/lib/crt0.o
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
        # The i686 libc exports no math functions yet.
        extra_math=$build/math32.o
        ;;
    riscv64)
        target=${ASTIA_TARGET:-riscv64-unknown-elf}
        arch_flags="-march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0"
        builtins_glob=libclang_rt.builtins-riscv64.a
        link_flags="-fuse-ld=lld -Wl,--allow-shlib-undefined"
        ;;
    *) echo "jq: unknown ASTIA_ARCH '$arch'" >&2; exit 1 ;;
esac

clang=${CLANG:-clang}
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

source=$(CDPATH= cd -- "$source" && pwd)

if [ ! -x "$source/configure" ]; then
    echo "jq: the release tarball does not ship configure" >&2
    exit 1
fi
if [ ! -f "$crt0" ]; then
    echo "jq: Astia startup object missing: $crt0" >&2
    exit 1
fi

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
[ -n "$builtins" ] || {
    echo "jq: clang compiler builtins not found" >&2
    exit 1
}

rm -rf "$build"
mkdir -p "$build"

cat >"$build/astia-cc" <<EOF
#!/bin/sh
exec $clang $link_flags --target=$target -D_POSIX_C_SOURCE=200809L -ffreestanding -fno-builtin \
-fPIE -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags \
-nostdinc -isystem "$resource_dir/include" -isystem "$sysroot/lib/include" \
-L"$sysroot/lib" "\$@"
EOF
chmod +x "$build/astia-cc"

if [ -n "${extra_math:-}" ]; then
    "$build/astia-cc" -c "$root/../common/compat/math32.c" -o "$extra_math"
fi

cat >"$build/config.site" <<'EOF'
ac_cv_c_bigendian=no
ac_cv_sizeof_int=4
ac_cv_sizeof_long=8
ac_cv_sizeof_long_long=8
ac_cv_sizeof_short=2
ac_cv_sizeof_size_t=8
ac_cv_sizeof_off_t=8
ac_cv_sizeof_time_t=8
ac_cv_sizeof_voidp=8
EOF

if [ "$arch" = armv7 ] || [ "$arch" = i686 ]; then
    # 32-bit targets: long, size_t, off_t and pointers are 4 bytes.
    cat >>"$build/config.site" <<'EOF'
ac_cv_sizeof_long=4
ac_cv_sizeof_size_t=4
ac_cv_sizeof_off_t=4
ac_cv_sizeof_time_t=8
ac_cv_sizeof_voidp=4
EOF
fi

cd "$build"
CC=$build/astia-cc
CFLAGS=-O2
LDFLAGS="-nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,$sysroot/lib -L$sysroot/lib"
LIBS="$crt0 $builtins -Wl,--no-as-needed $sysroot/lib/libc.so ${extra_math:-}"
export CC CFLAGS LDFLAGS LIBS

CONFIG_SITE="$build/config.site" \
    "$source/configure" \
    --host="$target" --build=x86_64-pc-linux-gnu \
    --prefix=/usr --disable-docs --disable-decnum \
    --disable-shared --enable-static \
    --with-oniguruma=builtin \
    CC="$CC" CFLAGS="$CFLAGS" LDFLAGS="$LDFLAGS" LIBS="$LIBS"

# libtool rejects the Astia startup object in a library link, and the
# oniguruma sub-configure inherits the runtime LIBS only for its own probes.
# Keep the libraries static and give the startup objects to the jq program.
oniguruma=$build/vendor/oniguruma
[ -d "$oniguruma" ] || oniguruma=$build/modules/oniguruma
if [ -f "$oniguruma/libtool" ]; then
    sed -i 's/^build_libtool_libs=yes/build_libtool_libs=no/' "$oniguruma/libtool"
fi
for makefile in "$oniguruma/Makefile" "$oniguruma/src/Makefile"; do
    [ -f "$makefile" ] || continue
    sed -i 's|^LIBS = .*|LIBS = |' "$makefile"
done
sed -i 's|^LIBS = .*|LIBS = |' Makefile
sed -i "s|^jq_LDADD = .*|jq_LDADD = libjq.la -lm $crt0 $builtins -Wl,--no-as-needed $sysroot/lib/libc.so ${extra_math:-}|" Makefile

make -j"$jobs"

test -x "$build/jq" || {
    echo "jq: build did not produce $build/jq" >&2
    exit 1
}
