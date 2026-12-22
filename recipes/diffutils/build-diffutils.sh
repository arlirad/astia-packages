#!/bin/sh
# Cross-build GNU diffutils for Astia.  This package relies on gnulib's own
# portability replacements (it ships a full set), so it is built without the
# shared compat prelude and shims: the only local patches are the two gnulib
# spots that reach into FILE internals (fseterr) and a missing include.
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
build=${BUILD:-${WORK:?}/build}
source=${SOURCE:?}
sysroot=${ASTIA_SYSROOT:?}
crt0=${ASTIA_CRT0:-$sysroot/lib/crt0.o}
clang=${CLANG:-clang}
arch=${ASTIA_ARCH:-x86_64}
extra_flags=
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
    i686)
        target=${ASTIA_TARGET:-i686-linux-gnu}
        arch_flags="-mstackrealign -U__linux__"
        builtins_glob=libclang_rt.builtins-i386.a
        link_flags=-fuse-ld=lld
        ;;
    armv7)
        target=${ASTIA_TARGET:-armv7-linux-gnueabihf}
        arch_flags="-march=armv7-a -marm -mfloat-abi=soft"
        builtins_glob=libgcc.a
        extra_flags="-U__linux__ -U__linux"
        link_flags=-fuse-ld=lld
        ;;
    riscv64)
        target=${ASTIA_TARGET:-riscv64-unknown-elf}
        arch_flags="-march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0"
        builtins_glob=libclang_rt.builtins-riscv64.a
        link_flags="-fuse-ld=lld -Wl,--allow-shlib-undefined"
        ;;
    *) echo "diffutils: unknown ASTIA_ARCH '$arch'" >&2; exit 1 ;;
esac

jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

source=$(CDPATH= cd -- "$source" && pwd)

if [ ! -x "$source/configure" ]; then
    echo "diffutils: the release tarball does not ship configure" >&2
    exit 1
fi
if [ ! -f "$crt0" ]; then
    echo "diffutils: Astia startup object missing: $crt0" >&2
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
if [ -z "$builtins" ] && [ "$arch" = armv7 ] && command -v arm-none-eabi-gcc >/dev/null 2>&1; then
    builtins=$(arm-none-eabi-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ]; then
    echo "diffutils: clang compiler builtins not found" >&2
    exit 1
fi

mkdir -p "$build/output"

. "$root/../common/gnulib.sh"
astia_patch_fseterr "$source"

# renameatu.c only pulls <string.h> under HAVE_RENAMEAT, but its fallback path
# uses strlen() too.
if [ -f "$source/lib/renameatu.c" ] &&
    ! grep -q '^#include <string.h>' "$source/lib/renameatu.c"; then
    sed -i '0,/#include <errno.h>/s//#include <errno.h>\n#include <string.h>/' \
        "$source/lib/renameatu.c"
fi

config_compat_dir=${TMPDIR:-/tmp}/astia-diffutils-config-$(printf '%s' "$build" |
    sha256sum | awk '{print $1}')
mkdir -p "$config_compat_dir"
ln -sfn "$sysroot" "$config_compat_dir/sysroot"
ln -sfn "$source" "$config_compat_dir/source"
ln -sfn "$crt0" "$config_compat_dir/crt0.o"
ln -sfn "$builtins" "$config_compat_dir/libclang_rt.builtins.a"
ln -sfn "$sysroot/lib/libastia_libc.a" "$config_compat_dir/libastia_libc.a"
ln -sfn "$sysroot/lib/libc.so" "$config_compat_dir/libc.so"
for stub in dl pthread rt util crypt resolv nsl m; do
    ar rcs "$config_compat_dir/lib$stub.a"
done

cat >"$build/astia-cc" <<EOF
#!/bin/sh
exec $clang $link_flags --target=$target $extra_flags -D_POSIX_C_SOURCE=200809L -D_GNU_SOURCE -ffreestanding -fno-builtin -fPIE -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags -nostdinc -isystem "$resource_dir/include" -isystem "$root/../common/overlay" -isystem "$sysroot/lib/include" -L"$sysroot/lib" "\$@"
EOF
chmod +x "$build/astia-cc"
compiler_launcher=${TMPDIR:-/tmp}/astia-diffutils-cc-$(printf '%s' "$build" |
    sha256sum | awk '{print $1}')
ln -sfn "$build/astia-cc" "$compiler_launcher"

cat >"$build/config.site" <<'EOF'
# Astia supplies the freestanding libc/kernel ABI.  The functions that are
# really missing are left to configure so gnulib supplies its replacements.
ac_cv_c_bigendian=no
ac_cv_sizeof_int=4
ac_cv_sizeof_long=8
ac_cv_sizeof_long_long=8
ac_cv_sizeof_short=2
ac_cv_sizeof_size_t=8
ac_cv_sizeof_off_t=8
ac_cv_sizeof_time_t=8
ac_cv_sizeof_voidp=8
ac_cv_func_fork=yes
gl_cv_func_strcasecmp_works=yes
EOF

if [ "${ASTIA_ARCH:-x86_64}" = i686 ]; then
    # The defaults above are the 64-bit host widths; a 32-bit target differs.
    cat >>"$build/config.site" <<'EOF'
ac_cv_sizeof_long=4
ac_cv_sizeof_size_t=4
ac_cv_sizeof_off_t=4
ac_cv_sizeof_voidp=4
gl_cv_func_gettimeofday_posix_signature=yes
gl_cv_sys_struct_timeval_tv_sec=yes
gl_cv_func_pthread_rwlock_init=yes
gl_cv_func_pthread_rwlock_good_waitqueue=yes
EOF
fi

cd "$build"
CONFIG_SITE="$build/config.site" \
    "$config_compat_dir/source/configure" \
    --host="$target" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --bindir=/usr/bin \
    --disable-nls \
    CC="$compiler_launcher" \
    CFLAGS='-O2' \
    LDFLAGS="-nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,$sysroot/lib -L$config_compat_dir" \
    LIBS="$config_compat_dir/crt0.o $config_compat_dir/libclang_rt.builtins.a $sysroot/lib/libc.so"

if [ "$arch" = armv7 ]; then
    # The gnulib test programs are not part of the Astia package and some do
    # not compile against the Astia headers (e.g. pthread_rwlockattr_setkind_np).
    make -C "$build/lib" -j "$jobs"
    make -C "$build/src" -j "$jobs"
else
    make -C "$build" -j "$jobs"
fi

for binary in src/diff src/cmp src/diff3 src/sdiff; do
    if [ ! -f "$build/$binary" ]; then
        echo "diffutils: expected build output missing: $build/$binary" >&2
        exit 1
    fi
done

if command -v readelf >/dev/null 2>&1; then
    readelf -d "$build/src/diff" | grep -q 'NEEDED.*libc\.so' || {
        echo "diffutils: diff is not linked against libc.so" >&2
        exit 1
    }
    readelf -l "$build/src/diff" | grep -q '/lib/ld.astia.so' || {
        echo "diffutils: diff does not carry /lib/ld.astia.so" >&2
        exit 1
    }
fi
