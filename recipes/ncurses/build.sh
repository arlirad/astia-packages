#!/bin/sh
# Build the Astia ncurses port as a shared library.
set -eu

ASTIA_SYSROOT=$PREFIX
ASTIA_CRT0=$PREFIX/lib/crt0.o

: "${SOURCE:?}" "${STAGING:?}" "${WORK:?}" "${VERSION:?}"
: "${ASTIA_ROOT:?}" "${ASTIA_SYSROOT:?}" "${ASTIA_CRT0:?}"

clang=${CLANG:-clang}
target=${ASTIA_TARGET:-x86_64-unknown-elf}
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

resource_dir=$($clang --target="$target" -print-resource-dir)
builtins=$resource_dir/lib/linux/libclang_rt.builtins-x86_64.a

cc=$WORK/astia-cc
cat >"$cc" <<WRAPPER
#!/bin/sh
exec $clang --target=$target -U__linux__ -ffreestanding -fno-builtin -fPIC \\
    -fno-stack-protector -fno-asynchronous-unwind-tables -mno-red-zone -nostdinc \\
    -isystem "$resource_dir/include" -isystem "$ASTIA_SYSROOT/lib/include" "\$@"
WRAPPER
chmod +x "$cc"

obj=$WORK/build
mkdir -p "$obj"

tic_path=$(command -v tic)
infocmp_path=$(command -v infocmp)

# No terminfo database is shipped: the shells export TERM=xterm (and
# xterm-16color), the pty smoke uses vt220, and tmux wants screen and
# screen-256color, so compile those in too.
(
    cd "$obj"
    TIC="$tic_path" INFOCMP="$infocmp_path" "$SOURCE/configure" \
        --host="$target" --build=x86_64-pc-linux-gnu --prefix=/lib \
        --libdir=/lib --includedir=/lib/include \
        --without-shared --with-normal --without-debug --without-ada \
        --without-cxx --without-cxx-binding --without-progs --without-tests \
        --without-manpages --disable-db-install --disable-database \
        --with-fallbacks=vt220,xterm,xterm-16color,screen,screen-256color,tmux-256color --without-dlsym --without-gpm \
        --disable-home-terminfo --disable-root-environ --disable-widec \
        --disable-ext-colors --enable-termcap \
        CC="$cc" CFLAGS='-O2 -fPIC -ftls-model=initial-exec' \
        LDFLAGS="-nostdlib -static -Wl,-no-pie" \
        LIBS="$ASTIA_CRT0 $ASTIA_SYSROOT/lib/libastia_libc.a $builtins"
)

make -C "$obj" -j "$jobs"

mkdir -p "$STAGING/lib"
$clang --target="$target" -nostdlib -Wl,-shared -Wl,-soname,libncurses.so \
    -o "$STAGING/lib/libncurses.so" \
    -Wl,--whole-archive "$obj/lib/libncurses.a" -Wl,--no-whole-archive \
    -Wl,-Bdynamic "$ASTIA_SYSROOT/lib/libc.so" "$builtins"

mkdir -p "$STAGING/lib/include"
cp "$obj/include/curses.h" "$obj/include/ncurses.h" "$obj/include/unctrl.h" \
   "$obj/include/term.h" "$obj/include/term_entry.h" "$obj/include/ncurses_dll.h" \
   "$STAGING/lib/include/" 2>/dev/null || true
