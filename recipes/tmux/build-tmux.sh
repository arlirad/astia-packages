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
arch=${ASTIA_ARCH:-x86_64}
extra_math=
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
    armv7)
        target=${ASTIA_TARGET:-armv7-linux-gnueabihf}
        arch_flags="-march=armv7-a -marm -mfloat-abi=soft"
        builtins_glob=libclang_rt.builtins-arm.a
        ;;
    i686)
        target=${ASTIA_TARGET:-i686-linux-gnu}
        arch_flags="-mstackrealign"
        builtins_glob=libclang_rt.builtins-i386.a
        # The i686 libc exports no math functions yet.
        extra_math=$build/math32.o
        ;;
    riscv64)
        target=${ASTIA_TARGET:-riscv64-unknown-elf}
        arch_flags="-march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0 -Wl,--allow-shlib-undefined"
        builtins_glob=libclang_rt.builtins-riscv64.a
        link_flags="-fuse-ld=lld -Wl,--allow-shlib-undefined"
        ;;
    *) echo "tmux: unknown ASTIA_ARCH '$arch'" >&2; exit 1 ;;
esac
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

source=$(CDPATH= cd -- "$source" && pwd)

if [ ! -x "$source/configure" ]; then
    echo "tmux: the release tarball does not ship configure" >&2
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
exec $clang --target=$target -Wno-unused-command-line-argument -D_POSIX_C_SOURCE=200809L -D_GNU_SOURCE -ffreestanding -fno-builtin -fPIE -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags -nostdinc -isystem "$resource_dir/include" -isystem "$root/compat" -isystem "$root/../common/overlay" -isystem "$config_compat_dir/sysroot/lib/include" -isystem "$sysroot/include" \$runtime -L"$sysroot/lib" -L"$config_compat_dir" "\$@" $extra_math
EOF
chmod +x "$build/astia-cc"

if [ -n "$extra_math" ]; then
    "$clang" --target="$target" $arch_flags -ffreestanding -fno-builtin -fPIC -c "$root/../common/compat/math32.c" -o "$extra_math"
fi
launcher=${TMPDIR:-/tmp}/astia-tmux-cc-$(printf '%s' "$build" |
    sha256sum | awk '{print $1}')
ln -sfn "$build/astia-cc" "$launcher"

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
    --host="$target" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --disable-utempter \
    --disable-systemd \
    --disable-cgroups \
    CC="$launcher" \
    CFLAGS="-O2" \
    YACC=bison \
    LIBEVENT_CORE_CFLAGS="-I$sysroot/include" \
    LIBEVENT_CORE_LIBS="-L$sysroot/lib -levent_core" \
    LIBTINFO_CFLAGS="-I$sysroot/lib/include" \
    LIBTINFO_LIBS="-L$sysroot/lib -ltinfo"

if [ "$arch" = riscv64 ]; then
    # Astia's headers require C11; the release pins -std=gnu99.
    sed -i 's/-std=gnu99/-std=gnu11/g' "$build/Makefile"
fi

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
