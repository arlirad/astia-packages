#!/bin/sh
# Cross-build GNU tar for Astia.  This package relies on gnulib's own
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
target=${ASTIA_TARGET:-x86_64-unknown-elf}
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

source=$(CDPATH= cd -- "$source" && pwd)

if [ ! -x "$source/configure" ]; then
    echo "tar: the release tarball does not ship configure" >&2
    exit 1
fi
if [ ! -f "$crt0" ]; then
    echo "tar: Astia startup object missing: $crt0" >&2
    exit 1
fi

resource_dir=$("$clang" --target="$target" -print-resource-dir)
builtins=$(find "$resource_dir" -name "libclang_rt.builtins-x86_64.a" -print -quit)
if [ -z "$builtins" ]; then
    echo "tar: clang compiler builtins not found" >&2
    exit 1
fi

mkdir -p "$build/output"

# gnulib's fpending replacement cannot read Astia's opaque FILE; link the shim
# and tell configure the function exists.  The libc also has no glob/fnmatch,
# so the package carries the small implementations from the shared directory.
overlay=$root/../common/overlay
shim_cflags="--target=$target -D_POSIX_C_SOURCE=200809L -ffreestanding -fno-builtin -fPIE -fno-stack-protector -fno-asynchronous-unwind-tables -mno-red-zone -nostdinc -isystem $resource_dir/include -isystem $overlay -isystem $sysroot/include"
# shellcheck disable=SC2086
$clang $shim_cflags -c "$root/../common/compat/pending.c" -o "$build/pending.o"
# shellcheck disable=SC2086
$clang $shim_cflags -c "$root/../common/compat/glob.c" -o "$build/glob.o"
# shellcheck disable=SC2086
$clang $shim_cflags -c "$root/../common/compat/fnmatch.c" -o "$build/fnmatch.o"

. "$root/../common/gnulib.sh"
astia_patch_fseterr "$source"

# renameatu.c only pulls <string.h> under HAVE_RENAMEAT, but its fallback path
# uses strlen() too.
if [ -f "$source/lib/renameatu.c" ] &&
    ! grep -q '^#include <string.h>' "$source/lib/renameatu.c"; then
    sed -i '0,/#include <errno.h>/s//#include <errno.h>\n#include <string.h>/' \
        "$source/lib/renameatu.c"
fi

config_compat_dir=${TMPDIR:-/tmp}/astia-tar-config-$(printf '%s' "$build" |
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
exec $clang --target=$target -D_POSIX_C_SOURCE=200809L -D_GNU_SOURCE -Dstatic_assert=_Static_assert -ffreestanding -fno-builtin -fPIE -fno-stack-protector -fno-asynchronous-unwind-tables -mno-red-zone -nostdinc -isystem "$resource_dir/include" -isystem "$root/../common/overlay" -isystem "$sysroot/include" -L"$sysroot/lib" "\$@"
EOF
chmod +x "$build/astia-cc"
compiler_launcher=${TMPDIR:-/tmp}/astia-tar-cc-$(printf '%s' "$build" |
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
ac_cv_header_langinfo_h=no
ac_cv_func___fpending=yes
gl_cv_func_strcasecmp_works=yes
EOF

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
    CPPFLAGS="-I$build/gnu -I$build/lib" \
    LDFLAGS="-nostdlib -Wl,--allow-multiple-definition -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,$sysroot/lib -L$config_compat_dir" \
    LIBS="$build/pending.o $build/glob.o $build/fnmatch.o $config_compat_dir/crt0.o $config_compat_dir/libclang_rt.builtins.a $sysroot/lib/libc.so"

make -C "$build" -j "$jobs"

for binary in src/tar; do
    if [ ! -f "$build/$binary" ]; then
        echo "tar: expected build output missing: $build/$binary" >&2
        exit 1
    fi
done

if command -v readelf >/dev/null 2>&1; then
    readelf -d "$build/src/tar" | grep -q 'NEEDED.*libc\.so' || {
        echo "tar: diff is not linked against libc.so" >&2
        exit 1
    }
    readelf -l "$build/src/tar" | grep -q '/lib/ld.astia.so' || {
        echo "tar: diff does not carry /lib/ld.astia.so" >&2
        exit 1
    }
fi
