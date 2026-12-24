#!/bin/sh
# Cross-build GNU binutils so that as/ld/ar and the ELF tools themselves run
# on Astia.  The upstream sources are used unmodified; the only Astia-specific
# part is the compiler driver below, which points the target compiler at the
# Astia sysroot and start files.
set -eu

# Build against the installed libc package root rather than an external
# sysroot; the package installs headers under lib/include.
common=$(CDPATH= cd -- "$(dirname -- "$0")/../common" && pwd)
. "$common/arch.sh"
root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
ASTIA_SYSROOT=$PREFIX
ASTIA_CRT0=$PREFIX/lib/crt0.o

: "${SOURCE:?}" "${STAGING:?}" "${WORK:?}" "${VERSION:?}"
: "${ASTIA_SYSROOT:?}" "${ASTIA_CRT0:?}"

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
        arch_flags="-march=armv7-a -marm -mfloat-abi=soft -ftls-model=initial-exec"
        # BFD has no armv7-*-elf configuration; build the ARM ELF targets.
        binutils_target=arm-unknown-elf
        binutils_targets=arm-elf
        builtins_glob=libclang_rt.builtins-arm.a
        ;;
    i686)
        target=${ASTIA_TARGET:-i686-unknown-elf}
        arch_flags="-mstackrealign -ftls-model=initial-exec"
        builtins_glob=libclang_rt.builtins-i386.a
        ;;
    riscv64)
        target=${ASTIA_TARGET:-riscv64-unknown-elf}
        arch_flags="-march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0 -ftls-model=initial-exec"
        builtins_glob=libclang_rt.builtins-riscv64.a
        link_flags="-fuse-ld=lld -Wl,--allow-shlib-undefined"
        ;;
    ppc32)
        target=${ASTIA_TARGET:-powerpc-unknown-elf}
        link_target=powerpc-unknown-linux-gnu
        arch_flags="-m32 -mbig-endian -mno-altivec -mno-vsx -msoft-float -mabi=ibmlongdouble -U__linux__ -U__linux -ftls-model=initial-exec"
        builtins_glob=libclang_rt.builtins-powerpc.a
        binutils_targets=powerpc-elf
        link_flags="-fuse-ld=lld -Wl,--allow-shlib-undefined"
        pie_flags=-Wl,--no-pie
        ;;
    *) echo "binutils: unknown ASTIA_ARCH '$arch'" >&2; exit 1 ;;
esac
link_target=${link_target:-$target}
pie_flags=${pie_flags:--Wl,-pie}

: "${binutils_target:=$target}"
: "${binutils_targets:=$arch-elf}"

clang=${CLANG:-clang}
host_cc=${CC_FOR_BUILD:-cc}
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

resource_dir=$($clang --target="$target" -print-resource-dir)
builtins=$(astia_builtins_archive "$resource_dir") || {
    echo "binutils: compiler runtime archive missing" >&2
    exit 1
}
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
    echo "binutils: clang builtins not found below $resource_dir" >&2
    exit 1
fi

if [ ! -f "$ASTIA_CRT0" ]; then
    echo "binutils: Astia startup object missing: $ASTIA_CRT0" >&2
    exit 1
fi

# A tiny cross driver: binutils' configure wants to compile and link, but the
# resulting programs must be Astia images.  Compile-only invocations pass
# through; link invocations get the Astia CRT, libc and builtins.  The loader
# exports dlopen/dlsym/dlerror/dlclose at run time (they live in ld.astia.so),
# so the linker is told to leave those references unresolved; ld only calls
# them when -plugin is actually used.
cc=$WORK/astia-cc
cat >"$cc" <<WRAPPER
#!/bin/sh
link=1
shared=0
reloc=0
input=0
for arg in "\$@"; do
    case "\$arg" in
        -c|-S|-E|-M|-MM|-fsyntax-only) link=0 ;;
        -shared) shared=1 ;;
        -r) reloc=1 ;;
        -*) ;;
        *) if [ -e "\$arg" ]; then input=1; fi ;;
    esac
done
# Version probes (-v, -V, -qversion) carry no input file; do not turn them
# into a link against the Astia startup object.
if [ "\$input" = 0 ]; then link=0; fi
driver_target=$target
if [ "\$link" = 1 ]; then driver_target=$link_target; fi
base="$clang --target=\$driver_target -U__linux__ -ffreestanding -fno-builtin \\
    -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags -fPIC \\
    -nostdinc -isystem $resource_dir/include -isystem $ASTIA_SYSROOT/lib/include"
if [ "\$link" = 0 ]; then exec \$base "\$@"; fi
if [ "\$reloc" = 1 ]; then exec \$base -nostdlib "\$@"; fi
if [ "\$shared" = 1 ]; then
    exec \$base -nostdlib -Wl,-Bdynamic -Wl,--allow-shlib-undefined \\
        -L"$ASTIA_SYSROOT/lib" "\$@" \\
        "$builtins" "$ASTIA_SYSROOT/lib/libc.so"
fi
# ld calls dlopen/dlsym/dlerror/dlclose only for -plugin; those symbols
# live in ld.astia.so at run time, so leave just that one link unresolved.
# Doing this for every link would make configure HAVE_* probes pass falsely.
unresolved=
for arg in "\$@"; do
    case "\$arg" in
        *ld-new*) unresolved="-Wl,--unresolved-symbols=ignore-all" ;;
    esac
done
exec \$base -nostdlib -Wl,-Bdynamic -Wl,--allow-shlib-undefined \\
    -Wl,-pie $pie_flags -Wl,-e,_start \\
    -Wl,--dynamic-linker=/lib/ld.astia.so \\
    -Wl,-rpath-link,"$ASTIA_SYSROOT/lib" -Wl,-z,noexecstack \\
    \$unresolved -L"$ASTIA_SYSROOT/lib" "\$@" \\
    "$ASTIA_CRT0" "$builtins" "$WORK/compat.o" "$WORK/math32.o" "$ASTIA_SYSROOT/lib/libc.so"
WRAPPER
chmod +x "$cc"

# The tools are built against the current Astia libc, but a few POSIX helpers
# that binutils uses landed after the image this package may run on.  Provide
# weak fallbacks in the executable itself: a libc that already has them wins
# (the definitions are weak), and an older image still runs the tools.  This
# is recipe glue, not a binutils patch.
cat >"$WORK/compat.c" <<'COMPAT'
#include <stdarg.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/time.h>
#include <time.h>

struct rusage {
    struct timeval ru_utime;
    struct timeval ru_stime;
    long           ru_maxrss;
    long           ru_ixrss;
    long           ru_idrss;
    long           ru_isrss;
    long           ru_minflt;
    long           ru_majflt;
    long           ru_nswap;
    long           ru_inblock;
    long           ru_oublock;
    long           ru_msgsnd;
    long           ru_msgrcv;
    long           ru_nsignals;
    long           ru_nvcsw;
    long           ru_nivcsw;
};

#define COMPAT_RUSAGE_SELF 0
#define COMPAT_RUSAGE_CHILDREN (-1)
#define COMPAT_RUSAGE_THREAD 1

__attribute__((weak)) int vasprintf(char** strp, const char* format, va_list ap) {
    va_list measure;
    int needed;
    char* buffer;
    int written;

    if (strp == NULL) {
        return -1;
    }

    va_copy(measure, ap);
    needed = vsnprintf(NULL, 0, format, measure);
    va_end(measure);

    if (needed < 0) {
        return -1;
    }

    buffer = malloc((size_t) needed + 1);

    if (buffer == NULL) {
        return -1;
    }

    written = vsnprintf(buffer, (size_t) needed + 1, format, ap);

    if (written < 0) {
        free(buffer);
        return -1;
    }

    *strp = buffer;
    return written;
}

__attribute__((weak)) int asprintf(char** strp, const char* format, ...) {
    va_list ap;
    int result;

    va_start(ap, format);
    result = vasprintf(strp, format, ap);
    va_end(ap);

    return result;
}

__attribute__((weak)) int getrusage(int who, struct rusage* usage) {
    struct tms value;
    clock_t utime;
    clock_t stime;

    if (usage == NULL ||
        (who != COMPAT_RUSAGE_SELF && who != COMPAT_RUSAGE_CHILDREN &&
         who != COMPAT_RUSAGE_THREAD))
        return -1;

    if (times(&value) == (clock_t) -1)
        return -1;

    utime = who == COMPAT_RUSAGE_CHILDREN ? value.tms_cutime : value.tms_utime;
    stime = who == COMPAT_RUSAGE_CHILDREN ? value.tms_cstime : value.tms_stime;

    memset(usage, 0, sizeof *usage);

    usage->ru_utime.tv_sec  = (time_t) (utime / CLK_TCK);
    usage->ru_utime.tv_usec = (long) ((utime % CLK_TCK) * (1000000L / CLK_TCK));
    usage->ru_stime.tv_sec  = (time_t) (stime / CLK_TCK);
    usage->ru_stime.tv_usec = (long) ((stime % CLK_TCK) * (1000000L / CLK_TCK));

    return 0;
}
COMPAT

"$cc" -O2 -c "$WORK/compat.c" -o "$WORK/compat.o"
# The Astia libm is a stub; the compat implementations cover what bfd probes.
"$cc" -O2 -c "$common/compat/math32.c" -o "$WORK/math32.o"

obj=$WORK/build
mkdir -p "$obj"
cd "$obj"

CC="$cc" CC_FOR_BUILD="$host_cc" AR=ar RANLIB=ranlib NM=nm \
CFLAGS="-O2 -g0" \
"$SOURCE/configure" \
    --build="$($host_cc -dumpmachine)" \
    --host="$target" --target="$binutils_target" \
    --prefix=/ --libdir=/lib \
    --disable-nls --disable-werror \
    --disable-gdb --disable-sim --disable-gprofng --disable-gold \
    --disable-plugins --disable-libdecnumber --disable-readline --disable-libctf \
    --enable-targets=$binutils_targets \
    --without-zlib --without-zstd --without-debuginfod \
    --disable-shared --enable-deterministic-archives

make -j "$jobs" all-gas all-ld all-binutils

# ld derives its compiled-in script directory from scriptdir, which defaults
# to $(tooldir)/lib.  Rebuild the linker with an explicit override so the
# installed binary looks in /lib/ldscripts, matching the package layout.
make -C "$obj/ld" clean
make -C "$obj/ld" -j "$jobs" scriptdir=/lib

mkdir -p "$STAGING/bin" "$STAGING/lib/ldscripts"

install -m 0755 "$obj/gas/as-new" "$STAGING/bin/as"
install -m 0755 "$obj/ld/ld-new" "$STAGING/bin/ld"

for tool in ar ranlib objcopy objdump readelf size strings addr2line elfedit; do
    install -m 0755 "$obj/binutils/$tool" "$STAGING/bin/$tool"
done

install -m 0755 "$obj/binutils/nm-new" "$STAGING/bin/nm"
install -m 0755 "$obj/binutils/strip-new" "$STAGING/bin/strip"
install -m 0755 "$obj/binutils/cxxfilt" "$STAGING/bin/c++filt"

# ld's compiled-in script directory is /lib/ldscripts (--prefix=/ --libdir=/lib).
install -m 0644 "$obj"/ld/ldscripts/* "$STAGING/lib/ldscripts/"
rm -f "$STAGING/lib/ldscripts/stamp"
