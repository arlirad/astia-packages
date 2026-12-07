#!/bin/sh
# Cross-build GNU Readline for Astia against the libc and ncurses packages.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
source=$(CDPATH= cd -- "$SOURCE" && pwd)
build=$WORK/build
out=$build/out
sysroot=$PREFIX
clang=${CLANG:-clang}
target=${ASTIA_TARGET:-x86_64-unknown-elf}
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

log() { echo "readline: $*"; }

resource_dir=$("$clang" --target="$target" -print-resource-dir)
builtins=$(find "$resource_dir" -name "libclang_rt.builtins-x86_64.a" -print -quit)
[ -n "$builtins" ] || { echo "clang builtins archive missing" >&2; exit 1; }

rm -rf "$build"
mkdir -p "$build/stubs"

# Configure probes -ldl/-lm/-lrt/-ltinfo/-lc.  Keep them inside the Astia
# sysroot; libncurses.so is real and provides the termcap entry points.
for stub in dl m rt tinfo terminfo curses termcap pthread; do
    ar rcs "$build/stubs/lib$stub.a"
done

cat >"$build/astia-cc" <<WRAP
#!/bin/sh
exec $clang --target=$target -ffreestanding -fno-builtin -fno-pic -fno-pie \
-fno-stack-protector -fno-asynchronous-unwind-tables -mno-red-zone \
-nostdinc -include signal.h -isystem "$resource_dir/include" -isystem "$sysroot/lib/include" \
-L"$sysroot/lib" -L"$build/stubs" "\$@"
WRAP
chmod +x "$build/astia-cc"

# Readline assumes VEOL exists on every termios system; Astia's c_cc array
# keeps the glibc indexes it implements and has no end-of-line slot.
python3 - "$source/rltty.c" <<'PATCH'
import pathlib
import sys

path = pathlib.Path(sys.argv[1])
text = path.read_text()
old = "  _rl_tty_chars.t_eol = tiop->c_cc[VEOL];"
new = "#ifdef VEOL\n" + old + "\n#endif"
if old in text:
    path.write_text(text.replace(old, new, 1))
PATCH

cd "$build"
CONFIG_SITE=/dev/null \
CC="$build/astia-cc" \
CFLAGS="-O2" \
LDFLAGS="-nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,$sysroot/lib" \
LIBS="$sysroot/lib/crt0.o $sysroot/lib/libc.so $builtins" \
    "$source/configure" \
        --host="$target" \
        --build=x86_64-pc-linux-gnu \
        --prefix=/ \
        --disable-shared \
        --enable-static \
        --with-curses \
        >"$build/configure.log" 2>&1

make -j "$jobs" >"$build/make.log" 2>&1
make install DESTDIR="$out" >"$build/install.log" 2>&1

test -f "$out/lib/libreadline.a" || { echo "libreadline.a missing" >&2; exit 1; }
log "built $(du -h "$out/lib/libreadline.a" | cut -f1) libreadline.a"
