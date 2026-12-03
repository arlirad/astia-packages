#!/bin/sh
# Cross-build autoconf for Astia.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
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

cd "$source"
CC="$build/astia-cc" PERL=/bin/perl M4=/bin/m4 \
    ./configure --host="$target" --build=x86_64-pc-linux-gnu --prefix=/ \
    >"$build/configure.log" 2>&1

make -j "$jobs" >"$build/make.log" 2>&1
make install DESTDIR="$build/out" >>"$build/install.log" 2>&1

# Astia does not support shebang execution: a failed exec of a script
# leaves the calling shell crashed.  Install each Perl script behind a tiny
# ELF launcher so running autoconf normally never goes through execve on a
# non-ELF file.
mkdir -p "$build/out/share/autoconf/scripts"
cat >"$build/launcher.c" <<'EOF'
#include <unistd.h>

int main(int argc, char** argv) {
    char* args[64];
    int   i;

    args[0] = "/bin/perl";
    args[1] = REAL_SCRIPT;

    for (i = 1; i < argc && i < 62; ++i)
        args[i + 1] = argv[i];

    args[i + 1] = 0;
    execv("/bin/perl", args);

    return 127;
}
EOF

for script in "$build/out/bin"/*; do
    [ -f "$script" ] || continue
    name=${script##*/}
    case $(head -c 2 "$script" 2>/dev/null) in
    '#!')
        mv "$script" "$build/out/share/autoconf/scripts/$name"
        "$build/astia-cc" -O2 -DREAL_SCRIPT="\"/share/autoconf/scripts/$name\"" \
            -o "$script" "$build/launcher.c"
        chmod 0755 "$script"
        ;;
    esac
done

# grep's stdin lseek handling rejects a pipe here, so trust m4 after the
# launcher has already made the scripts runnable.
python3 - "$build/out/share/autoconf/scripts/autom4te" <<'PATCH'
import pathlib, sys

path = pathlib.Path(sys.argv[1])
text = path.read_text()
old = 'if system "$m4 --help </dev/null 2>&1 | grep reload-state >/dev/null";'
if old not in text:
    raise SystemExit("autom4te m4 check not found")
path.write_text(text.replace(old, 'if 0;'))
PATCH

if [ ! -x "$build/out/bin/autoconf" ]; then
    echo "autoconf: expected binary missing" >&2
    exit 1
fi
