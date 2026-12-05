#!/bin/sh
# Cross-build Lua for Astia.  The POSIX configuration avoids the readline
# and dlopen dependencies of the Linux target; its _setjmp/_longjmp calls are
# mapped to the plain setjmp/longjmp that Astia's libc provides.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

build=${WORK:?}/build
source=$SOURCE
sysroot=$PREFIX
crt0=${ASTIA_CRT0:-$sysroot/lib/crt0.o}
clang=${CLANG:-clang}
target=${ASTIA_TARGET:-x86_64-unknown-elf}
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

source=$(CDPATH= cd -- "$source" && pwd)
resource_dir=$("$clang" --target="$target" -print-resource-dir)
builtins=$(find "$resource_dir" -name "libclang_rt.builtins-x86_64.a" -print -quit)

mkdir -p "$build"
cat >"$build/astia-cc" <<WRAP
#!/bin/sh
case " \$* " in
  *" -c "*|*" -E "*|*" -S "*) runtime="" ;;
  *" -shared "*) runtime="-nostdlib -Wl,-shared -Wl,--sysroot=$sysroot" ;;
  *) runtime="-nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,$sysroot/lib -Wl,--sysroot=$sysroot $crt0 $builtins $sysroot/lib/libc.so" ;;
esac
exec $clang --target=$target -Wno-unused-command-line-argument -D_POSIX_C_SOURCE=200809L -D_GNU_SOURCE -ffreestanding -fno-builtin -fPIE -fno-stack-protector -fno-asynchronous-unwind-tables -mno-red-zone -nostdinc -isystem "$resource_dir/include" -isystem "$sysroot/lib/include" \$runtime -L"$sysroot/lib" "\$@"
WRAP
chmod +x "$build/astia-cc"


# LUA_USE_POSIX switches liolib to the unlocked stdio family, which Astia's
# libc does not provide.  Keep the POSIX target but use the plain getc path.
python3 - "$source" <<'PATCH'
import pathlib
import sys

source = pathlib.Path(sys.argv[1]) / "src/liolib.c"
text = source.read_text()
old = """#if defined(LUA_USE_POSIX)
#define l_getc(f)\t\tgetc_unlocked(f)
#define l_lockfile(f)\t\tflockfile(f)
#define l_unlockfile(f)\t\tfunlockfile(f)
#else
"""
new = """/* Astia's libc has no unlocked stdio. */
#if 0
#define l_getc(f)\t\tgetc_unlocked(f)
#define l_lockfile(f)\t\tflockfile(f)
#define l_unlockfile(f)\t\tfunlockfile(f)
#else
"""
assert old in text
source.write_text(text.replace(old, new, 1))
PATCH

# io.tmpfile() needs tmpfile(), which Astia's libc does not have yet.  The
# stub lets the link succeed and makes that one call report a normal error.
cat >"$build/tmpfile.c" <<'C'
#include <stdio.h>

FILE *tmpfile(void)
{
    return NULL;
}
C
"$build/astia-cc" -c "$build/tmpfile.c" -o "$build/tmpfile.o"

make -C "$source" posix CC="$build/astia-cc" AR="ar rcu" RANLIB=ranlib \
    MYCFLAGS="-D_setjmp=setjmp -D_longjmp=longjmp" SYSLIBS="$build/tmpfile.o" \
    -j "$jobs" >"$build/make.log" 2>&1

install -d "$build/out/bin" "$build/out/lib" "$build/out/include"
install -m 0755 "$source/src/lua" "$source/src/luac" "$build/out/bin/"
install -m 0644 "$source/src/liblua.a" "$build/out/lib/liblua.a"
install -m 0644 "$source/src/lua.h" "$source/src/lua.hpp" \
    "$source/src/luaconf.h" "$source/src/lualib.h" "$source/src/lauxlib.h" \
    "$build/out/include/"

if [ ! -x "$build/out/bin/lua" ]; then
    echo "lua: expected binary missing" >&2
    exit 1
fi
