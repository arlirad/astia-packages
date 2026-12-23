#!/bin/sh
# Cross-build file for Astia.  The release tarball carries configure; the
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
    *) echo "file: unknown ASTIA_ARCH '$arch'" >&2; exit 1 ;;
esac

jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

source=$(CDPATH= cd -- "$source" && pwd)

if [ ! -x "$source/configure" ]; then
    echo "file: the release tarball does not ship configure" >&2
    exit 1
fi
if [ ! -f "$crt0" ]; then
    echo "file: Astia startup object missing: $crt0" >&2
    exit 1
fi

resource_dir=$("$clang" $link_flags --target="$target" -print-resource-dir)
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
if [ -z "$builtins" ]; then
    echo "file: clang compiler builtins not found" >&2
    exit 1
fi

mkdir -p "$build/output"
compat=$root/../common/compat

$clang $link_flags --target="$target" -D_POSIX_C_SOURCE=200809L -ffreestanding -fno-builtin \
    -fPIE -ftls-model=initial-exec -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags \
    -nostdinc -isystem "$resource_dir/include" -isystem "$root/../common/overlay" \
    -isystem "$sysroot/lib/include" -isystem "$compat" \
    -c "$compat/regex.c" -o "$build/regex.o"

. "$root/../common/gnulib.sh"
astia_patch_fseterr "$source"

# The libc has no <getopt.h>, alloca.h or the BSD optreset flag yet; the
# compatibility headers live in the shared recipe directory.
compat=$root/../common/compat

config_compat_dir=${TMPDIR:-/tmp}/astia-file-config-$(printf '%s' "$build" |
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

"$clang" $link_flags --target="$target" -D_POSIX_C_SOURCE=200809L -ffreestanding -fno-builtin \
    -fPIE -ftls-model=initial-exec -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags \
    -nostdinc -isystem "$resource_dir/include" -isystem "$sysroot/lib/include" \
    -isystem "$compat" -c "$compat/shims.c" -o "$build/shims.o"

cat >"$build/astia-cc" <<EOF
#!/bin/sh
# The prelude declares the compat shims; skip it for -E runs so generated
# data files are not polluted by header content.
case " \$* " in
  *" -E "*) prelude="" ;;
  *) prelude="-include $compat/prelude.h -include $sysroot/lib/include/limits.h" ;;
esac
case " \$* " in
  *" -c "*|*" -E "*|*" -S "*) runtime="" ;;
  *" -shared "*) runtime="" ;;
  *) runtime="-nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,$sysroot/lib $build/regex.o $build/shims.o $config_compat_dir/crt0.o $config_compat_dir/libclang_rt.builtins.a $sysroot/lib/libc.so" ;;
esac
exec $clang $link_flags --target=$target -Wno-unused-command-line-argument -D_POSIX_C_SOURCE=200809L -ffreestanding -fno-builtin -fPIE -ftls-model=initial-exec -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags -nostdinc -isystem "$resource_dir/include" -isystem "$root/../common/overlay" -isystem "$sysroot/lib/include" -isystem "$compat" \$prelude \$runtime -Wl,--sysroot="$sysroot" -L"$sysroot/lib" "\$@"
EOF
chmod +x "$build/astia-cc"
compiler_launcher=${TMPDIR:-/tmp}/astia-file-cc-$(printf '%s' "$build" |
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
ac_cv_func___fpending=yes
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
ac_cv_func_usleep=yes
ac_cv_func_mbsinit=yes
ac_cv_func_mbrtowc=yes
gl_cv_func_mbrtoc32=yes
gl_cv_func_mbrtoc32_empty_input=yes
gl_cv_func_mbrtoc32_regular=yes
gl_cv_func_mbrtoc32_sanitycheck=yes
gl_cv_func_mbrtoc32_utf8_locale_works=yes
ac_cv_func_mbrtoc32=yes
ac_cv_func_c32rtomb=yes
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

if [ "$arch" = armv7 ] || [ "$arch" = i686 ]; then
    # 32-bit targets: long, size_t, off_t and pointers are 4 bytes.
    cat >>"$build/config.site" <<'EOF'
ac_cv_sizeof_long=4
ac_cv_sizeof_size_t=4
ac_cv_sizeof_off_t=4
ac_cv_sizeof_time_t=8
ac_cv_sizeof_voidp=4
# time_t is 64-bit while struct timeval.tv_sec is a 32-bit long on i686.
gl_cv_func_gettimeofday_posix_signature=yes
gl_cv_sys_struct_timeval_tv_sec=yes
gl_cv_func_pthread_rwlock_init=yes
gl_cv_func_pthread_rwlock_good_waitqueue=yes
EOF
fi

cd "$build"
PKG_CONFIG=false CONFIG_SITE="$build/config.site" \
    "$config_compat_dir/source/configure" \
    --host="$target" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --bindir=/usr/bin \
    --datadir=/share \
    --disable-shared \
    --disable-nls --disable-zlib --disable-bzlib --disable-xzlib \
    --disable-lzlib --disable-libseccomp --disable-zstdlib \
    ac_cv_header_zstd_h=no ac_cv_lib_zstd_ZSTD_compress=no \
     \
    CC="$compiler_launcher" \
    CFLAGS='-O2' \
    LDFLAGS="-nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,$sysroot/lib -L$config_compat_dir" \
    LIBS=""

make -C "$build" -j "$jobs"

# The magic database is compiled with the host's file(1); the cross binary
# cannot run here.
make -C "$build/magic" FILE_COMPILE="${FILE_COMPILE:-file}"

if [ ! -f "$build/magic/magic.mgc" ]; then
    echo "file: magic database was not built" >&2
    exit 1
fi

for binary in src/file; do
    if [ ! -f "$build/$binary" ]; then
        echo "file: expected build output missing: $build/$binary" >&2
        exit 1
    fi
done

if command -v readelf >/dev/null 2>&1; then
    readelf -d "$build/src/file" | grep -q 'NEEDED.*libc\.so' || {
        echo "file: the binary is not linked against libc.so" >&2
        exit 1
    }
    readelf -l "$build/src/file" | grep -q '/lib/ld.astia.so' || {
        echo "file: the binary does not carry /lib/ld.astia.so" >&2
        exit 1
    }
fi
