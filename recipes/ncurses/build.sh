#!/bin/sh
# Build the Astia ncurses port as a shared library.
set -eu

ASTIA_SYSROOT=$PREFIX
ASTIA_CRT0=$PREFIX/lib/crt0.o

: "${SOURCE:?}" "${STAGING:?}" "${WORK:?}" "${VERSION:?}"
: "${ASTIA_ROOT:?}" "${ASTIA_SYSROOT:?}" "${ASTIA_CRT0:?}"

clang=${CLANG:-clang}
arch=${ASTIA_ARCH:-x86_64}
case "$arch" in
    x86_64)
        target=${ASTIA_TARGET:-x86_64-unknown-elf}
        arch_flags=-mno-red-zone
        builtins_glob=libclang_rt.builtins-x86_64.a
        link_flags=
        ;;
    aarch64)
        target=${ASTIA_TARGET:-aarch64-unknown-elf}
        arch_flags="-mno-outline-atomics -mstrict-align"
        builtins_glob=libclang_rt.builtins-aarch64.a
        link_flags=-fuse-ld=lld
        ;;
    *) echo "ncurses: unknown ASTIA_ARCH '$arch'" >&2; exit 1 ;;
esac
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

resource_dir=$($clang --target="$target" -print-resource-dir)
builtins=$(find "$resource_dir" -name "$builtins_glob" -print -quit 2>/dev/null || true)
if [ -z "$builtins" ] && [ "$arch" = aarch64 ]; then
    builtins=$(aarch64-linux-gnu-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ]; then
    echo "ncurses: compiler builtins not found" >&2
    exit 1
fi

cc=$WORK/astia-cc
cat >"$cc" <<WRAPPER
#!/bin/sh
exec $clang --target=$target -U__linux__ -ffreestanding -fno-builtin -fPIC \\
    -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags -nostdinc \\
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
$clang $link_flags --target="$target" -nostdlib -Wl,-shared -Wl,-soname,libncurses.so \
    -o "$STAGING/lib/libncurses.so" \
    -Wl,--whole-archive "$obj/lib/libncurses.a" -Wl,--no-whole-archive \
    -Wl,-Bdynamic "$ASTIA_SYSROOT/lib/libc.so" "$builtins"

mkdir -p "$STAGING/lib/include"
cp "$obj/include/curses.h" "$obj/include/ncurses.h" "$obj/include/unctrl.h" \
   "$obj/include/term.h" "$obj/include/term_entry.h" "$obj/include/ncurses_dll.h" \
   "$STAGING/lib/include/" 2>/dev/null || true
