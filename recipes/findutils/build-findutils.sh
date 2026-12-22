#!/bin/sh
# Cross-build findutils for Astia.  The release tarball carries configure; the
# compiler wrapper and config.site replace the host-run probes.
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
build=${BUILD:-${WORK:?}/build}
source=${SOURCE:?}
sysroot=${ASTIA_SYSROOT:?}
crt0=${ASTIA_CRT0:-$sysroot/lib/crt0.o}
clang=${CLANG:-clang}
arch=${ASTIA_ARCH:-x86_64}
case "$arch" in
    x86_64)
        target=${ASTIA_TARGET:-x86_64-unknown-elf}
        arch_flags=-mno-red-zone
        builtins_glob=libclang_rt.builtins-x86_64.a
        ;;
    aarch64)
        target=${ASTIA_TARGET:-aarch64-unknown-elf}
        arch_flags="-mno-outline-atomics -mstrict-align"
        builtins_glob=libclang_rt.builtins-aarch64.a
        ;;
    i686)
        target=${ASTIA_TARGET:-i686-linux-gnu}
        arch_flags="-mstackrealign"
        builtins_glob=libclang_rt.builtins-i386.a
        # The i686 libc exports no math functions yet.
        extra_math=$build/math32.o
        # gnulib compiles mbsstr() but its generated <string.h> is not on the
        # include path, so force the declaration in.
        extra_prelude="-include $root/../common/compat/mbsstr.h"
        ;;
    armv7)
        target=${ASTIA_TARGET:-armv7-linux-gnueabihf}
        arch_flags="-march=armv7-a -marm -mfloat-abi=soft"
        builtins_glob=libclang_rt.builtins-arm.a
        # The armv7 libc exports no math functions yet.
        extra_math=$build/math32.o
        # gnulib compiles mbsstr() but its generated <string.h> is not on the
        # include path, so force the declaration in.
        extra_prelude="-include $root/../common/compat/mbsstr.h"
        ;;
    riscv64)
        target=${ASTIA_TARGET:-riscv64-unknown-elf}
        arch_flags="-march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0"
        builtins_glob=libclang_rt.builtins-riscv64.a
        link_flags="-fuse-ld=lld -Wl,--allow-shlib-undefined"
        ;;
    *) echo "findutils: unknown ASTIA_ARCH '$arch'" >&2; exit 1 ;;
esac
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

source=$(CDPATH= cd -- "$source" && pwd)

if [ ! -x "$source/configure" ]; then
    echo "findutils: the release tarball does not ship configure" >&2
    exit 1
fi
if [ ! -f "$crt0" ]; then
    echo "findutils: Astia startup object missing: $crt0" >&2
    exit 1
fi

resource_dir=$("$clang" --target="$target" -print-resource-dir)
builtins=$(find "$resource_dir" -name "$builtins_glob" -print -quit)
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
if [ -z "$builtins" ]; then
    echo "findutils: clang compiler builtins not found" >&2
    exit 1
fi

mkdir -p "$build/output"

. "$root/../common/gnulib.sh"
astia_patch_fseterr "$source"

# The libc has no <getopt.h>, alloca.h or the BSD optreset flag yet; the
# compatibility headers live in the shared recipe directory.
compat=$root/../common/compat

config_compat_dir=${TMPDIR:-/tmp}/astia-findutils-config-$(printf '%s' "$build" |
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

"$clang" --target="$target" -D_POSIX_C_SOURCE=200809L -ffreestanding -fno-builtin \
    -fPIE -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags \
    -nostdinc -isystem "$resource_dir/include" -isystem "$root/../common/overlay" -isystem "$sysroot/lib/include" \
    -isystem "$compat" -c "$compat/shims.c" -o "$build/shims.o"

cat >"$build/astia-cc" <<EOF
#!/bin/sh
# The prelude declares the compat shims; skip it for -E runs so generated
# data files are not polluted by header content.
case " \$* " in
  *" -E "*) prelude="" ;;
  *) prelude="-include $compat/prelude.h -include $sysroot/lib/include/limits.h ${extra_prelude:-}" ;;
esac
exec $clang --target=$target -D_POSIX_C_SOURCE=200809L -ffreestanding -fno-builtin -fPIE -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags -nostdinc -isystem "$resource_dir/include" -isystem "$root/../common/overlay" -isystem "$sysroot/lib/include" -isystem "$compat" \$prelude -L"$sysroot/lib" "\$@"
EOF
chmod +x "$build/astia-cc"

if [ -n "${extra_math:-}" ]; then
    "$build/astia-cc" -c "$root/../common/compat/math32.c" -o "$extra_math"
fi

# The i686 libc has no <error.h> or error()/error_at_line().
error_shim=
if [ "$arch" = i686 ] || [ "$arch" = armv7 ]; then
    error_shim=$build/error.o
    "$build/astia-cc" -c "$compat/error.c" -o "$error_shim"
fi

compiler_launcher=${TMPDIR:-/tmp}/astia-findutils-cc-$(printf '%s' "$build" |
    sha256sum | awk '{print $1}')
ln -sfn "$build/astia-cc" "$compiler_launcher"

cat >"$build/config.site" <<'EOF'
# Astia supplies the freestanding libc/kernel ABI.  These answers replace
# configure's host-run probes with explicit cross-build results.
ac_cv_c_bigendian=no
ac_cv_sizeof_int=4
ac_cv_sizeof_long=8
ac_cv_sizeof_long_long=8
ac_cv_sizeof_short=2
ac_cv_sizeof_size_t=8
ac_cv_sizeof_off_t=8
ac_cv_sizeof_time_t=8
ac_cv_sizeof_voidp=8
ac_cv_func_fpurge=yes
ac_cv_func_freading=yes
ac_cv_func_fwriting=yes
ac_cv_func___freading=yes
ac_cv_func___fwriting=yes
ac_cv_func_fork=yes
ac_cv_func_vfork=yes
ac_cv_func_fchmod=yes
ac_cv_func_fchown=yes
ac_cv_func_gettimeofday=yes
ac_cv_func_lstat=yes
ac_cv_func_mkstemp=yes
ac_cv_func_setrlimit=yes
ac_cv_func_strsignal=yes
ac_cv_func_strtod=yes
ac_cv_func_wait3=yes
ac_cv_func_mempcpy=no
ac_cv_func_memrchr=no
ac_cv_func_stpcpy=yes
ac_cv_func_stpncpy=yes
ac_cv_func_strchrnul=yes
ac_cv_func_alloca_works=no
ac_cv_working_alloca_h=yes
ac_cv_header_alloca_h=no
ac_cv_header_shadow_h=no
ac_cv_header_utmpx_h=no
ac_cv_prog_CC=${CC:-cc}
EOF

if [ "$arch" = i686 ] || [ "$arch" = armv7 ]; then
    # 32-bit targets: long, size_t, off_t and pointers are 4 bytes.  The libc's
    # struct timeval.tv_sec is 32-bit long while time_t is 64-bit; accept the
    # ABI as it is instead of substituting an incompatible rpl_timeval.
    cat >>"$build/config.site" <<'EOF'
ac_cv_sizeof_long=4
ac_cv_sizeof_size_t=4
ac_cv_sizeof_off_t=4
ac_cv_sizeof_voidp=4
gl_cv_sys_struct_timeval_tv_sec=yes
EOF
fi

# The prebuilt libc.so leaves the 128-bit long-double helpers to the
# program; riscv64 links need them allowed unresolved.
ld_extra=
if [ "$arch" = riscv64 ]; then
    ld_extra="-Wl,--allow-shlib-undefined"
fi

cd "$build"
CONFIG_SITE="$build/config.site" \
    "$config_compat_dir/source/configure" \
    --host="$target" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --bindir=/usr/bin \
    --disable-nls \
    --without-selinux \
    CC="$compiler_launcher" \
    CFLAGS='-O2' \
    LDFLAGS="-nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,$sysroot/lib -L$config_compat_dir $ld_extra" \
    LIBS="$build/shims.o $config_compat_dir/crt0.o $config_compat_dir/libclang_rt.builtins.a -Wl,--no-as-needed $sysroot/lib/libc.so ${extra_math:-} ${error_shim:-}"

# "make all" also descends into gnulib-tests, which are not shipped.
if [ "$arch" = i686 ] || [ "$arch" = armv7 ]; then
    # The gnulib test programs are not part of the Astia package and some do
    # not compile against the Astia headers (e.g. pthread_rwlockattr_setkind_np).
    # Keep the real build order: gl generates the headers lib and find use.
    make -C "$build/gl/lib" -j "$jobs"
    make -C "$build/lib" -j "$jobs"
    make -C "$build/find" -j "$jobs"
    make -C "$build/xargs" -j "$jobs"
else
    make -C "$build" -j "$jobs"
fi

for binary in find/find xargs/xargs; do
    if [ ! -f "$build/$binary" ]; then
        echo "findutils: expected build output missing: $build/$binary" >&2
        exit 1
    fi
done

if command -v readelf >/dev/null 2>&1; then
    readelf -d "$build/find/find" | grep -q 'NEEDED.*libc\.so' || {
        echo "findutils: the binary is not linked against libc.so" >&2
        exit 1
    }
    readelf -l "$build/find/find" | grep -q '/lib/ld.astia.so' || {
        echo "findutils: the binary does not carry /lib/ld.astia.so" >&2
        exit 1
    }
fi
