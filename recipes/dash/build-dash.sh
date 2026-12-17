#!/bin/sh
# Cross-build dash for Astia.  The release tarball carries configure; the
# compiler wrapper and config.site replace the host-run probes.
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
build=${DASH_BUILD:-${WORK:?}/build}
source=${SOURCE:?}
sysroot=${ASTIA_SYSROOT:?}
crt0=${ASTIA_CRT0:-$sysroot/lib/crt0.o}
clang=${CLANG:-clang}
arch=${ASTIA_ARCH:-x86_64}
case "$arch" in
    x86_64)
        target=${ASTIA_TARGET:-x86_64-unknown-elf}
        arch_flags=-mno-red-zone
        builtins_name=libclang_rt.builtins-x86_64.a
        link_flags=
        ;;
    aarch64)
        target=${ASTIA_TARGET:-aarch64-unknown-elf}
        arch_flags="-mno-outline-atomics -mstrict-align"
        builtins_name=libclang_rt.builtins-aarch64.a
        link_flags=-fuse-ld=lld
        ;;
    sparc)
        target=${ASTIA_TARGET:-sparc-linux-gnu}
        # clang keeps 128-bit long double on SPARC while the sparc-elf libgcc
        # has no soft-quad helpers; use the hardware quad encoding.
        arch_flags=-mhard-quad-float
        builtins_name=libclang_rt.builtins-sparc.a
        # lld has no SPARC backend; link with the GNU bfd linker.
        link_flags="-fuse-ld=$(command -v sparc-elf-ld)"
        ;;
    *)
        echo "dash: unknown ASTIA_ARCH '$arch'" >&2
        exit 1
        ;;
esac
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

source=$(CDPATH= cd -- "$source" && pwd)

if [ ! -x "$source/configure" ]; then
    echo "dash: the release tarball does not ship configure" >&2
    exit 1
fi
if [ ! -f "$crt0" ]; then
    echo "dash: Astia startup object missing: $crt0" >&2
    exit 1
fi

resource_dir=$("$clang" --target="$target" -print-resource-dir)
builtins=$(find "$resource_dir" -name "$builtins_name" -print -quit 2>/dev/null || true)
if [ -z "$builtins" ] && [ "$arch" = aarch64 ]; then
    builtins=$(aarch64-linux-gnu-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ] && [ "$arch" = sparc ]; then
    builtins=$(sparc-elf-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ]; then
    echo "dash: clang compiler builtins not found" >&2
    exit 1
fi

mkdir -p "$build"

# The libc has getopt() but neither <getopt.h> nor the BSD optreset flag.
$clang --target="$target" -D_POSIX_C_SOURCE=200809L -ffreestanding -fno-builtin \
    -fno-pie -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags \
    -nostdinc -isystem "$resource_dir/include" -isystem "$root/../common/overlay" -isystem "$sysroot/lib/include" \
    -isystem "$root/compat" -c "$root/compat/optreset.c" \
    -o "$build/optreset.o"
$clang --target="$target" -D_POSIX_C_SOURCE=200809L -ffreestanding -fno-builtin \
    -fno-pie -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags \
    -nostdinc -isystem "$resource_dir/include" -isystem "$root/../common/overlay" -isystem "$sysroot/lib/include" \
    -isystem "$root/compat" -c "$root/compat/dash_compat.c" \
    -o "$build/dash_compat.o"
config_compat_dir=${TMPDIR:-/tmp}/astia-dash-config-$(printf '%s' "$build" |
    sha256sum | awk '{print $1}')
mkdir -p "$config_compat_dir"
ln -sfn "$sysroot" "$config_compat_dir/sysroot"
ln -sfn "$source" "$config_compat_dir/source"
ln -sfn "$crt0" "$config_compat_dir/crt0.o"
ln -sfn "$builtins" "$config_compat_dir/libclang_rt.builtins.a"
ln -sfn "$sysroot/lib/libastia_libc.a" "$config_compat_dir/libastia_libc.a"
ln -sfn "$sysroot/lib/libc.so" "$config_compat_dir/libc.so"

cat >"$build/astia-cc" <<EOF
#!/bin/sh
# The prelude declares the compat shims, but it must stay out of preprocessor
# only runs: the build preprocesses builtins.def.in into a data file and any
# header content there corrupts it.
case " \$* " in
  *" -E "*) prelude="" ;;
  *) prelude="-include $root/compat/prelude.h -include $config_compat_dir/sysroot/lib/include/limits.h" ;;
esac
exec $clang $link_flags --target=$target -D_POSIX_C_SOURCE=200809L -ffreestanding -fno-builtin -fPIE -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags -nostdinc -isystem "$resource_dir/include" -isystem "$config_compat_dir/sysroot/lib/include" -isystem "$root/compat" \$prelude -L"$sysroot/lib" "\$@"
EOF
chmod +x "$build/astia-cc"
compiler_launcher=${TMPDIR:-/tmp}/astia-dash-cc-$(printf '%s' "$build" |
    sha256sum | awk '{print $1}')
ln -sfn "$build/astia-cc" "$compiler_launcher"

cat >"$build/config.site" <<'EOF'
# Astia supplies the freestanding libc/kernel ABI.  These answers replace
# configure's host-run probes with explicit cross-build results.
ac_cv_c_bigendian=no
ac_cv_func_fork=yes
ac_cv_func_vfork=no
ac_cv_func_sigaction=yes
ac_cv_func_sigprocmask=yes
ac_cv_func_sigsetmask=no
ac_cv_func_isalpha=yes
ac_cv_func_isdigit=yes
ac_cv_func_getpwnam=yes
ac_cv_func_getrlimit=yes
ac_cv_func_strtod=yes
ac_cv_func_stpcpy=yes
ac_cv_func_strsignal=yes
ac_cv_func_wait3=yes
ac_cv_func_strtoll=yes
ac_cv_func_strtoull=yes
ac_cv_func_killpg=yes
ac_cv_func_mempcpy=no
ac_cv_func_getcwd=yes
ac_cv_header_alloca_h=no
ac_cv_header_stdint_h=yes
ac_cv_header_sys_time_h=yes
ac_cv_type_uid_t=yes
EOF

# config.site is shared by the ports: override the hardcoded little-endian
# answer for the big-endian targets.
if [ "$arch" = sparc ]; then
    echo ac_cv_c_bigendian=yes >>"$build/config.site"
    # The SPARC libc exposes mempcpy; the shared answer above says no.
    echo ac_cv_func_mempcpy=yes >>"$build/config.site"
fi

cd "$build"
# SPARC has no libgcc_s or libatomic: a dynamic link cannot satisfy the
# helpers libc.so references, so link a static image the way init does.
if [ "$arch" = sparc ]; then
    dash_ldflags="$link_flags -nostdlib -static -Wl,-e,_start \
-Wl,-Ttext-segment=${ASTIA_IMAGE_BASE:-0x40000000}"
    dash_libs="$build/optreset.o $build/dash_compat.o $config_compat_dir/crt0.o $sysroot/lib/libastia_libc.a $config_compat_dir/libclang_rt.builtins.a"
else
    dash_ldflags="$link_flags -nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,$sysroot/lib"
    dash_libs="$build/optreset.o $build/dash_compat.o $config_compat_dir/crt0.o $config_compat_dir/libclang_rt.builtins.a $sysroot/lib/libc.so"
fi
CONFIG_SITE="$build/config.site" \
    "$config_compat_dir/source/configure" \
    --host="$target" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --bindir=/usr/bin \
    CC="$compiler_launcher" \
    CFLAGS='-O2' \
    LDFLAGS="$dash_ldflags" \
    LIBS="$dash_libs"

make -C "$build" -j "$jobs"

if [ ! -f "$build/src/dash" ]; then
    echo "dash: expected build output missing: $build/src/dash" >&2
    exit 1
fi

if command -v readelf >/dev/null 2>&1; then
    if [ "$arch" = sparc ]; then
        # The static bring-up image has no interpreter and no NEEDED entries.
        readelf -h "$build/src/dash" | grep -q 'Class:.*ELF32' || {
            echo "dash: the binary is not ELF32" >&2
            exit 1
        }
        readelf -h "$build/src/dash" | grep -q 'Machine:.*Sparc' || {
            echo "dash: the binary is not a SPARC executable" >&2
            exit 1
        }
        readelf -d "$build/src/dash" 2>/dev/null | grep -q 'NEEDED' && {
            echo "dash: the sparc bring-up image must be static" >&2
            exit 1
        }
    else
    readelf -d "$build/src/dash" | grep -q 'NEEDED.*libc\.so' || {
        echo "dash: the binary is not linked against libc.so" >&2
        exit 1
    }
    readelf -l "$build/src/dash" | grep -q '/lib/ld.astia.so' || {
        echo "dash: the binary does not carry /lib/ld.astia.so as its interpreter"
        exit 1
    }
    fi
fi
