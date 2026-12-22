#!/bin/sh
# Cross-build GNU Bash for Astia against libc, readline and ncurses.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

source=$(CDPATH= cd -- "$SOURCE" && pwd)
build=$WORK/build
out=$build/out
sysroot=$PREFIX
clang=${CLANG:-clang}
arch=${ASTIA_ARCH:-x86_64}
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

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
    *) echo "bash: unknown ASTIA_ARCH '$arch'" >&2; exit 1 ;;
esac

log() { echo "bash: $*"; }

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

for stub in dl m rt tinfo terminfo curses termcap pthread util readline history; do
    ar rcs "$build/stubs/lib$stub.a"
done

cat >"$build/astia-cc" <<WRAP
#!/bin/sh
exec $clang --target=$target -ffreestanding -fno-builtin -fPIE \
-fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags \
-nostdinc -isystem "$resource_dir/include" -isystem "$sysroot/lib/include" \
-L"$sysroot/lib" -L"$build/stubs" "\$@"
WRAP
chmod +x "$build/astia-cc"

cat >"$build/config.site" <<'SITE'
# Astia supplies the freestanding libc/kernel ABI.  These answers keep the
# cross-build probes from selecting host-only implementations or failing on
# calls the kernel does not (yet) expose.
ac_cv_c_bigendian=no
ac_cv_func_lstat=yes
ac_cv_func_wait3=no
ac_cv_func_waitpid=yes
ac_cv_func_sigsuspend=yes
ac_cv_func_sigaction=yes
ac_cv_func_fork=yes
ac_cv_func_setpgid=yes
ac_cv_func_setsid=yes
ac_cv_func_kill=yes
ac_cv_func_strptime=yes
ac_cv_func_working_mktime=yes
bash_cv_job_control_missing=present
bash_cv_sys_named_pipes=present
bash_cv_unusable_rtsigs=no
bash_cv_func_sigsetjmp=present
bash_cv_printf_a_format=yes
# <sys/mman.h>'s PROT_*/MAP_* macros collide with the enums in
# <astia/api/syscalls.h>; bash only needs mman for anonymous temp files.
ac_cv_func_memfd_create=no
ac_cv_func_shm_open=no
ac_cv_func_shm_mkstemp=no
SITE

if [ "$arch" = i686 ] || [ "$arch" = armv7 ]; then
    sed -i 's/extern char \*getcwd (char \*, size_t);/extern char *getcwd (char *, unsigned long);/' \
        "$source/externs.h"
    sed -i 's/^getcwd (char \*buf, size_t size)/getcwd (char *buf, unsigned long size)/' \
        "$source/lib/sh/getcwd.c"
fi

# The prebuilt libc.so leaves the 128-bit long-double helpers to the
# program; riscv64 links need them allowed unresolved.
ld_extra=
if [ "$arch" = riscv64 ]; then
    ld_extra="-Wl,--allow-shlib-undefined"
fi

cd "$build"
CONFIG_SITE="$build/config.site" \
CC="$build/astia-cc" \
CC_FOR_BUILD="${CC_FOR_BUILD:-cc}" \
CFLAGS_FOR_BUILD="-O1 -std=gnu17" \
CFLAGS="-O2 -std=gnu17" \
LDFLAGS="-nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,$sysroot/lib $ld_extra" \
LIBS="$sysroot/lib/crt0.o $sysroot/lib/libc.so $builtins -lreadline -lncurses" \
    "$source/configure" \
        --host="$target" \
        --build=x86_64-pc-linux-gnu \
        --prefix=/ \
        --without-bash-malloc \
        --disable-nls \
        --with-installed-readline \
        --enable-job-control \
        >"$build/configure.log" 2>&1

# man2html is a host-only documentation helper whose link pulls the host
# startup files into our target LDFLAGS; only the shell is packaged.
make -j "$jobs" bash >"$build/make.log" 2>&1
mkdir -p "$out/bin"
cp bash "$out/bin/bash"

log "built $(du -h "$out/bin/bash" | cut -f1) bash"
