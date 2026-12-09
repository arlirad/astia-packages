#!/bin/sh
# Build ncurses for Astia: wide-character library, separate terminfo
# library, the terminal database and the standard tools.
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

(
    cd "$obj"
    TIC="$tic_path" INFOCMP="$infocmp_path" "$SOURCE/configure" \
        --host="$target" --build=x86_64-pc-linux-gnu --prefix=/lib \
        --libdir=/lib --includedir=/lib/include --bindir=/bin \
        --with-shared --without-debug --without-ada \
        --without-cxx --without-cxx-binding --without-tests \
        --enable-widec --with-termlib --enable-pc-files \
        --with-pkg-config-libdir=/lib/pkgconfig \
        --with-terminfo-dirs=/lib/terminfo \
        --with-fallbacks=vt220,xterm,xterm-256color,screen,screen-256color,tmux-256color,linux,ansi,dumb \
        --without-dlsym --without-gpm \
        --disable-home-terminfo --disable-root-environ \
        --with-tic-path="$tic_path" --with-infocmp-path="$infocmp_path" \
        CC="$cc" CFLAGS='-O2 -fPIC -ftls-model=initial-exec' \
        LDFLAGS="-nostdlib $link_flags -Wl,-rpath-link,$ASTIA_SYSROOT/lib" \
        LIBS="$ASTIA_CRT0 $ASTIA_SYSROOT/lib/libc.so $builtins -Wl,--no-as-needed"
)

make -C "$obj" -j "$jobs"
make -C "$obj" install DESTDIR="$STAGING"

# Programs already built against the old narrow library (and new ones using
# plain -lncurses) are served by the wide library, which exports the narrow
# ABI as a superset.
ln -sf libncursesw.so.6 "$STAGING/lib/libncurses.so"
ln -sf libtinfo.so.6 "$STAGING/lib/libtinfo.so"
