#!/bin/sh
# Cross-build GNU nano for Astia against the libc and ncurses packages.
set -eu

if [ "${ASTIA_ARCH:-x86_64}" = i686 ]; then
    # time_t is 64-bit while struct timeval.tv_sec is a 32-bit long on i686;
    # the system call is still usable, so do not compile gnulib's replacements.
    export gl_cv_func_gettimeofday_posix_signature=yes
    export gl_cv_sys_struct_timeval_tv_sec=yes
    export gl_cv_func_pthread_rwlock_init=yes
    export gl_cv_func_pthread_rwlock_good_waitqueue=yes
fi

: "${SOURCE:?}" "${STAGING:?}" "${WORK:?}" "${PREFIX:?}"

build=$WORK/nano-build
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
    armv7)
        target=${ASTIA_TARGET:-armv7-linux-gnueabihf}
        arch_flags="-march=armv7-a -marm -mfloat-abi=soft"
        builtins_glob=libclang_rt.builtins-arm.a
        ;;
    i686)
        target=${ASTIA_TARGET:-i686-linux-gnu}
        arch_flags="-mstackrealign"
        builtins_glob=libclang_rt.builtins-i386.a
        ;;
    riscv64)
        target=${ASTIA_TARGET:-riscv64-unknown-elf}
        arch_flags="-march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0 -Wl,--allow-shlib-undefined"
        builtins_glob=libclang_rt.builtins-riscv64.a
        link_flags="-fuse-ld=lld -Wl,--allow-shlib-undefined"
        ;;
    *) echo "nano: unknown ASTIA_ARCH '$arch'" >&2; exit 1 ;;
esac
crt0=${ASTIA_CRT0:-$sysroot/lib/crt0.o}
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

log() { echo "nano: $*"; }

# The release tarball's gnulib has no branch for this stdio; enable its
# portable fallback (the one gnulib keeps disabled by default).
sed -i 's/^#elif 0 *\/\* unknown  \*\/$/#elif 1/' "$SOURCE/lib/fseterr.c"
sed -i '0,/#include <errno.h>/s//#include <errno.h>\n#include <stdlib.h>\n#include <unistd.h>/' \
    "$SOURCE/lib/fseterr.c"

# Astia glue for the bundled gnulib: assert.h for glob.c, a getprogname()
# declaration for error.c, and time() instead of clock() in tempname.c.
grep -q '#include <assert.h>' "$SOURCE/lib/glob.c" ||
    sed -i '0,/#include <glob.h>/s//#include <glob.h>\n#include <assert.h>/' \
        "$SOURCE/lib/glob.c"
grep -q 'const char \*getprogname (void);' "$SOURCE/lib/error.c" ||
    sed -i 's/^# define program_name getprogname ()$/# define program_name getprogname ()\nconst char *getprogname (void);/' \
        "$SOURCE/lib/error.c"
grep -q '#include <time.h>' "$SOURCE/lib/tempname.c" ||
    sed -i '0,/#include <string.h>/s//#include <string.h>\n#include <time.h>/' \
        "$SOURCE/lib/tempname.c"
sed -i 's/mix_random_values (v, clock ())/mix_random_values (v, time (NULL))/' \
    "$SOURCE/lib/tempname.c"

rm -rf "$build"
mkdir -p "$build/stubs"

# Configure probes -ldl/-lm/-lrt/-ltinfo/-lc; keep them inside the sysroot.
for stub in dl m rt tinfo terminfo curses termcap pthread; do
    ar rcs "$build/stubs/lib$stub.a"
done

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

cat >"$build/astia-cc" <<WRAP
#!/bin/sh
case " \$* " in
  *" -c "*|*" -E "*|*" -S "*) runtime="" ;;
  *" -shared "*) runtime="-nostdlib -Wl,-shared -Wl,--sysroot=$sysroot" ;;
  *) runtime="-nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,$sysroot/lib -Wl,--sysroot=$sysroot $crt0 $builtins $sysroot/lib/libc.so" ;;
esac
exec $clang --target=$target -U__linux__ -Wno-unused-command-line-argument -ffreestanding -fno-builtin -fPIE -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags -nostdinc -isystem "$resource_dir/include" -isystem "$sysroot/lib/include" \$runtime -L"$sysroot/lib" -L"$build/stubs" "\$@"
WRAP
chmod +x "$build/astia-cc"

cat >"$build/config.site" <<'CONFIG'
ac_cv_header_iconv_h=no
ac_cv_header_libintl_h=no
ac_cv_header_magic_h=no
ac_cv_header_zlib_h=no
ac_cv_func_iconv=no
ac_cv_func_dlopen=no
ac_cv_func_mbsinit=yes
ac_cv_func_clock=yes
gl_cv_func_stat_file_slash=yes
CONFIG

log configuring

cd "$build"

CONFIG_SITE="$build/config.site" PKG_CONFIG=/bin/false NCURSESW_CONFIG=no \
    "$SOURCE/configure" \
        --host="$target" --build=x86_64-pc-linux-gnu \
        --disable-nls --disable-utf8 --disable-color --disable-mouse \
        --disable-browser --disable-multibuffer --disable-libmagic --enable-tiny \
        CC="$build/astia-cc" \
        CPPFLAGS="-DGNULIB_defined_blksize_t=1 -DGNULIB_defined_blkcnt_t=1" \
        CFLAGS="-O2" \
        LIBS="-lncurses -ltinfo" \
        >"$build/configure.log" 2>&1

log building

# Release tarballs ship Makefile.am newer than Makefile.in; without the
# autotools the generated files must not be regenerated.
make -C "$build" -j "$jobs" AUTOMAKE=true AUTOCONF=true AUTOHEADER=true \
    ACLOCAL=true >"$build/make.log" 2>&1

mkdir -p "$build/output" "$STAGING/bin"
cp "$build/src/nano" "$build/output/nano"
install -m 0755 "$build/output/nano" "$STAGING/bin/nano"

log "built $(du -h "$STAGING/bin/nano" | cut -f1) nano"
