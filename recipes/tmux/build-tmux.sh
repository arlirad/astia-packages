#!/bin/sh
# Cross-build tmux for Astia.  The release tarball carries configure; the
# compiler wrapper and config.site replace the host-run probes, and the
# libevent/ncurses pkg-config variables point configure at the sysroot.
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
source=${SOURCE:?}
build=${WORK:?}/build
sysroot=${ASTIA_SYSROOT:?}
clang=${CLANG:-clang}
target=${ASTIA_TARGET:-x86_64-unknown-elf}
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

source=$(CDPATH= cd -- "$source" && pwd)

if [ ! -x "$source/configure" ]; then
    echo "tmux: the release tarball does not ship configure" >&2
    exit 1
fi

resource_dir=$("$clang" --target="$target" -print-resource-dir)
builtins=$(find "$resource_dir" -name "libclang_rt.builtins-x86_64.a" -print -quit)
if [ -z "$builtins" ]; then
    echo "tmux: clang compiler builtins not found" >&2
    exit 1
fi

crt0=${ASTIA_CRT0:-$sysroot/lib/crt0.o}
if [ ! -f "$crt0" ]; then
    echo "tmux: Astia startup object missing: $crt0" >&2
    exit 1
fi

mkdir -p "$build"

config_compat_dir=${TMPDIR:-/tmp}/astia-tmux-config-$(printf '%s' "$build" |
    sha256sum | awk '{print $1}')
mkdir -p "$config_compat_dir"
ln -sfn "$sysroot" "$config_compat_dir/sysroot"
ln -sfn "$source" "$config_compat_dir/source"
ln -sfn "$crt0" "$config_compat_dir/crt0.o"
ln -sfn "$builtins" "$config_compat_dir/libclang_rt.builtins.a"
ln -sfn "$sysroot/lib/libastia_libc.a" "$config_compat_dir/libastia_libc.a"
ln -sfn "$sysroot/lib/libc.so" "$config_compat_dir/libc.so"
# Configure probes a pile of optional host libraries; empty archives answer
# "not here" without reaching the host's /usr/lib.
for stub in dl pthread rt m util crypt resolv nsl socket gen utempter; do
    ar rcs "$config_compat_dir/lib$stub.a"
done

cat >"$build/astia-cc" <<EOF
#!/bin/sh
case " \$* " in
  *" -c "*|*" -E "*|*" -S "*) runtime="" ;;
  *" -shared "*) runtime="" ;;
  *) runtime="-nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,$sysroot/lib -Wl,--sysroot=$sysroot $crt0 $builtins $sysroot/lib/libc.so" ;;
esac
exec $clang --target=$target -Wno-unused-command-line-argument -D_POSIX_C_SOURCE=200809L -D_GNU_SOURCE -ffreestanding -fno-builtin -fPIE -fno-stack-protector -fno-asynchronous-unwind-tables -mno-red-zone -nostdinc -isystem "$resource_dir/include" -isystem "$root/compat" -isystem "$root/../common/overlay" -isystem "$config_compat_dir/sysroot/lib/include" -isystem "$sysroot/include" \$runtime -L"$sysroot/lib" -L"$config_compat_dir" "\$@"
EOF
chmod +x "$build/astia-cc"
launcher=${TMPDIR:-/tmp}/astia-tmux-cc-$(printf '%s' "$build" |
    sha256sum | awk '{print $1}')
ln -sfn "$build/astia-cc" "$launcher"

# The libc has no regex engine yet; the shared stub keeps regexy tmux
# features (search, #{m:}) compiling and non-matching rather than absent.
"$launcher" -O2 -c "$root/../common/compat/regex.c" -o "$build/regex.o"

cat >"$build/config.site" <<'EOF'
# Astia supplies the freestanding libc/kernel ABI.  These answers keep the
# cross-build probes away from host-only behaviour.
ac_cv_func_fork=yes
ac_cv_func_forkpty=yes
ac_cv_func_openpty=yes
ac_cv_func_setpgid=yes
ac_cv_func_setsid=yes
ac_cv_func_kill=yes
ac_cv_func_strptime=yes
ac_cv_func_strtonum=no
ac_cv_func_getpeereid=no
ac_cv_func_arc4random=yes
EOF

cd "$build"

# configure picks its platform code from --host, while the wrapper always
# compiles for the Astia target triple.  "elf" would select osdep-unknown,
# whose forkpty source does not exist; Linux is the closest real behaviour.
CONFIG_SITE="$build/config.site" \
    "$source/configure" \
    --host=x86_64-unknown-linux-gnu \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --disable-utempter \
    --disable-systemd \
    --disable-cgroups \
    CC="$launcher" \
    CFLAGS="-O2" \
    YACC=bison \
    LIBS="$build/regex.o" \
    LIBEVENT_CORE_CFLAGS="-I$sysroot/include" \
    LIBEVENT_CORE_LIBS="-L$sysroot/lib -levent_core" \
    LIBTINFO_CFLAGS="-I$sysroot/lib/include" \
    LIBTINFO_LIBS="-L$sysroot/lib -lncurses"

make -C "$build" -j "$jobs"

if [ ! -x "$build/tmux" ]; then
    echo "tmux: expected build output missing: $build/tmux" >&2
    exit 1
fi

file "$build/tmux"
if command -v readelf >/dev/null 2>&1; then
    readelf -d "$build/tmux" | grep -q 'NEEDED.*libc\.so' || {
        echo "tmux: the binary is not linked against libc.so" >&2
        exit 1
    }
    readelf -l "$build/tmux" | grep -q '/lib/ld.astia.so' || {
        echo "tmux: the binary does not carry /lib/ld.astia.so" >&2
        exit 1
    }
fi
