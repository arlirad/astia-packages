#!/bin/sh
# Cross-build rsync for Astia against the libc and zlib packages.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

source=$(CDPATH= cd -- "$SOURCE" && pwd)
build=$WORK/build
out=$build/out
sysroot=$PREFIX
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
        arch_flags="-mstackrealign -U__linux__"
        builtins_glob=libclang_rt.builtins-i386.a
        ;;
    armv7)
        target=${ASTIA_TARGET:-armv7-linux-gnueabihf}
        arch_flags="-march=armv7-a -marm -mfloat-abi=soft -U__linux__ -U__linux"
        builtins_glob=libclang_rt.builtins-arm.a
        ;;
    riscv64)
        target=${ASTIA_TARGET:-riscv64-unknown-elf}
        arch_flags="-march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0"
        builtins_glob=libclang_rt.builtins-riscv64.a
        link_flags="-fuse-ld=lld -Wl,--allow-shlib-undefined"
        ;;
    *) echo "rsync: unknown ASTIA_ARCH '$arch'" >&2; exit 1 ;;
esac
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

log() { echo "rsync: $*"; }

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
[ -n "$builtins" ] || { echo "clang builtins archive missing" >&2; exit 1; }

rm -rf "$build"
mkdir -p "$build/stubs"
cp -R "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)/compat/include" "$build/compat-include"
cp "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)/compat/shim.c" "$build/shim.c"

for stub in dl m rt tinfo ncurses crypto ssl zstd lz4 acl attr pthread util; do
    ar rcs "$build/stubs/lib$stub.a"
done

cat >"$build/astia-cc" <<WRAP
#!/bin/sh
exec $clang --target=$target -ffreestanding -fno-builtin -fPIE \
-fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags \
-nostdinc -isystem "$build/compat-include" -isystem "$resource_dir/include" \
-isystem "$sysroot/lib/include" -L"$sysroot/lib" -L"$build/stubs" "\$@"
WRAP
chmod +x "$build/astia-cc"

"$build/astia-cc" -O2 -c "$build/shim.c" -o "$build/shim.o"
llvm-ar rcs "$build/shim.a" "$build/shim.o"

cat >"$build/config.site" <<SITE
ac_cv_c_bigendian=no
ac_cv_func_lstat=yes
ac_cv_func_waitpid=yes
ac_cv_func_fork=yes
ac_cv_func_setpgid=yes
ac_cv_func_setsid=yes
ac_cv_func_kill=yes
ac_cv_func_strptime=yes
ac_cv_func_utimensat=yes
ac_cv_func_lutimes=no
ac_cv_func_mknod=yes
rsync_cv_can_chmod=yes
rsync_cv_can_chown=yes
rsync_cv_can_setgroups=yes
SITE

cd "$build"
CONFIG_SITE="$build/config.site" \
CC="$build/astia-cc" \
CFLAGS="-O2 -std=gnu17" \
LDFLAGS="-nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,$sysroot/lib -Wl,--allow-shlib-undefined" \
LIBS="$sysroot/lib/crt0.o $build/shim.a $sysroot/lib/libc.so $builtins -lz" \
    "$source/configure" \
        --host="$target" \
        --build=x86_64-pc-linux-gnu \
        --prefix=/ \
        --disable-openssl \
        --disable-xxhash \
        --disable-zstd \
        --disable-lz4 \
        --disable-idn \
        --disable-md2man \
        --disable-acl-support \
        --disable-xattr-support \
        --with-included-popt \
        >"$build/configure.log" 2>&1

make -j "$jobs" >"$build/make.log" 2>&1
make install DESTDIR="$out" >"$build/install.log" 2>&1

test -x "$out/bin/rsync" || { echo "rsync binary missing" >&2; exit 1; }
log "built $(du -h "$out/bin/rsync" | cut -f1) rsync"
