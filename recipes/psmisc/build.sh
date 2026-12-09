#!/bin/sh
# Cross-build psmisc for Astia against the libc and ncurses packages.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

source=$(CDPATH= cd -- "$SOURCE" && pwd)
sysroot=${PREFIX:?}
crt0=$sysroot/lib/crt0.o
target=${ASTIA_TARGET:-x86_64-unknown-elf}
clang=${CLANG:-clang}
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

[ -x "$source/configure" ] || {
    echo "psmisc: configure missing" >&2
    exit 1
}
[ -f "$crt0" ] || {
    echo "psmisc: Astia startup object missing: $crt0" >&2
    exit 1
}
[ -f "$sysroot/lib/libncurses.so" ] || {
    echo "psmisc: ncurses is missing from the sysroot" >&2
    exit 1
}

resource_dir=$("$clang" --target="$target" -print-resource-dir)
builtins=$(find "$resource_dir" -name "libclang_rt.builtins-x86_64.a" -print -quit)
[ -n "$builtins" ] || {
    echo "psmisc: clang compiler builtins not found" >&2
    exit 1
}

build=$WORK/build
rm -rf "$build"
mkdir -p "$build"

cat >"$build/astia-cc" <<WRAP
#!/bin/sh
exec $clang --target=$target -D_POSIX_C_SOURCE=200809L -ffreestanding \
-fno-builtin -fPIE -fno-stack-protector -fno-asynchronous-unwind-tables \
-mno-red-zone -nostdinc -include "$build/psmisc-prelude.h" -isystem "$resource_dir/include" \
-isystem "$build/shim" -isystem "$sysroot/lib/include" -L"$sysroot/lib" "\$@"
WRAP
chmod +x "$build/astia-cc"

# The Astia libc has no <sys/syscall.h>.  killall only uses it for the
# pidfd path (guarded by __NR_pidfd_send_signal) and fuser only for statx,
# which is disabled below, so an empty shim keeps both on their fallbacks.
mkdir -p "$build/shim/sys"
cat >"$build/shim/sys/syscall.h" <<'SHIM'
#pragma once
SHIM

# The Astia libc has no getline() and no AT_STATX_* constants yet.  getline()
# is only used by killall's /proc parser, and the statx flags are unused when
# statx support is disabled, so provide local fallbacks instead of patching
# the upstream sources.
cat >"$build/psmisc-prelude.h" <<'PRELUDE'
#include <stdio.h>
#include <stdlib.h>
#include <limits.h>
#include <netinet/in.h>
#include <sys/types.h>

#ifndef AT_NO_AUTOMOUNT
#define AT_NO_AUTOMOUNT 0x800
#endif
#ifndef AT_STATX_DONT_SYNC
#define AT_STATX_DONT_SYNC 0x4000
#endif
#ifndef SYMLINK_MAX
#define SYMLINK_MAX PATH_MAX
#endif
static const struct in6_addr astia_in6addr_any = IN6ADDR_ANY_INIT;
#define in6addr_any astia_in6addr_any

static ssize_t astia_getline(char **lineptr, size_t *n, FILE *stream) {
    size_t length = 0;
    int character = EOF;

    if (*lineptr == NULL || *n == 0) {
        *n = 128;
        *lineptr = malloc(*n);
        if (*lineptr == NULL)
            return -1;
    }
    while ((character = fgetc(stream)) != EOF) {
        if (length + 1 >= *n) {
            size_t capacity = *n * 2;
            char *grown = realloc(*lineptr, capacity);
            if (grown == NULL)
                return -1;
            *lineptr = grown;
            *n = capacity;
        }
        (*lineptr)[length++] = (char) character;
        if (character == '\n')
            break;
    }
    if (length == 0 && character == EOF)
        return -1;
    (*lineptr)[length] = '\0';
    return (ssize_t) length;
}
#define getline astia_getline
PRELUDE

cat >"$build/config.site" <<'SITE'
ac_cv_func_malloc_0_nonnull=yes
ac_cv_func_realloc_0_nonnull=yes
ac_cv_have_decl_SYS_statx=no
# Pin the termcap check to the Astia ncurses: the host tinfo would otherwise
# be found by the default library search path and drag in the host libc.
ac_cv_lib_tinfo_tgetent=no
ac_cv_lib_ncurses_tgetent=yes
ac_cv_lib_termcap_tgetent=no
SITE

# pstree expects the glibc __progname global.  Astia has no such symbol and
# the only use is the pstree.x11 name check, so give it a local default.
sed -i 's/^extern const char \*__progname;$/static const char *__progname = "pstree";/' \
    "$source/src/pstree.c"

cd "$build"
CC=$build/astia-cc
CFLAGS=-O2
LDFLAGS="-nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,$sysroot/lib"
LIBS="$crt0 $builtins -Wl,--no-as-needed $sysroot/lib/libc.so"
export CC CFLAGS LDFLAGS LIBS

CONFIG_SITE="$build/config.site" \
    "$source/configure" \
    --host="$target" --build=x86_64-pc-linux-gnu --prefix=/usr \
    --disable-nls --disable-selinux --disable-apparmor \
    --disable-statx --disable-harden-flags \
    CC="$CC" CFLAGS="$CFLAGS" LDFLAGS="$LDFLAGS" LIBS="$LIBS"

make -j"$jobs" src/killall src/pstree src/fuser src/prtstat src/pslog

for program in killall pstree fuser prtstat pslog; do
    test -x "$build/src/$program" || {
        echo "psmisc: build did not produce src/$program" >&2
        exit 1
    }
done
