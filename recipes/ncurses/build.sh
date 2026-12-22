#!/bin/sh
# Build ncurses for Astia: wide-character library, separate terminfo library,
# the terminal database and the standard tools.
set -eu

ASTIA_SYSROOT=$PREFIX
ASTIA_CRT0=$PREFIX/lib/crt0.o

: "${SOURCE:?}" "${STAGING:?}" "${WORK:?}" "${VERSION:?}"
: "${ASTIA_ROOT:?}" "${ASTIA_SYSROOT:?}" "${ASTIA_CRT0:?}"

clang=${CLANG:-clang}
arch=${ASTIA_ARCH:-x86_64}
# Linker flag for the configure test links (the wrapper below needs it).
cc_ld_flags=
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
    sparc)
        target=${ASTIA_TARGET:-sparc-linux-gnu}
        # clang keeps 128-bit long double on SPARC while the sparc-elf libgcc
        # has no soft-quad helpers; use the hardware quad encoding.
        arch_flags=-mhard-quad-float
        builtins_glob=libclang_rt.builtins-sparc.a
        # lld has no SPARC backend; link with the GNU bfd linker.
        link_flags="-fuse-ld=$(command -v sparc-elf-ld)"
        cc_ld_flags=$link_flags
        ;;
    armv7)
        target=armv7-linux-gnueabihf
        arch_flags="-march=armv7-a -marm -mfloat-abi=soft"
        builtins_glob=libclang_rt.builtins-arm.a
        link_flags=-fuse-ld=lld
        cc_ld_flags=$link_flags
        ;;
    i686)
        target=i686-linux-gnu
        arch_flags=-mstackrealign
        builtins_glob=libclang_rt.builtins-i386.a
        link_flags=-fuse-ld=lld
        cc_ld_flags=$link_flags
        ;;
    riscv64)
        target=${ASTIA_TARGET:-riscv64-unknown-elf}
        arch_flags="-march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0"
        builtins_glob=libclang_rt.builtins-riscv64.a
        link_flags="-fuse-ld=lld -Wl,--allow-shlib-undefined"
        cc_ld_flags=$link_flags
        ;;
    *) echo "ncurses: unknown ASTIA_ARCH '$arch'" >&2; exit 1 ;;
esac
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

resource_dir=$($clang --target="$target" -print-resource-dir)
builtins=$(find "$resource_dir" -name "$builtins_glob" -print -quit 2>/dev/null || true)
if [ -z "$builtins" ] && [ "$arch" = aarch64 ]; then
    builtins=$(aarch64-linux-gnu-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ] && [ "$arch" = riscv64 ] &&
    command -v riscv64-linux-gnu-gcc >/dev/null 2>&1; then
    builtins=$(riscv64-linux-gnu-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ] && [ "$arch" = sparc ]; then
    builtins=$(sparc-elf-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ] && [ "$arch" = armv7 ]; then
    builtins=$(arm-none-eabi-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ]; then
    echo "ncurses: compiler builtins not found" >&2
    exit 1
fi

cc=$WORK/astia-cc
cat >"$cc" <<WRAPPER
#!/bin/sh
exec $clang --target=$target -U__linux__ -ffreestanding -fno-builtin -fPIC \\
    -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags $cc_ld_flags -nostdinc \\
    -isystem "$resource_dir/include" -isystem "$ASTIA_SYSROOT/lib/include" "\$@"
WRAPPER
chmod +x "$cc"

obj=$WORK/build
mkdir -p "$obj"

# install strips the programs; the host strip cannot read AArch64 objects.
strip_opt=
if [ "$arch" = aarch64 ]; then
    strip_opt="--with-strip-program=aarch64-linux-gnu-strip"
fi
if [ "$arch" = sparc ]; then
    strip_opt="--with-strip-program=sparc-elf-strip"
fi
if [ "$arch" = armv7 ]; then
    strip_opt="--with-strip-program=arm-none-eabi-strip"
fi
if [ "$arch" = riscv64 ]; then
    strip_opt="--with-strip-program=riscv64-linux-gnu-strip"
fi

tic_path=$(command -v tic)
infocmp_path=$(command -v infocmp)

# Wide-character curses stores cells as cchar_t structs, which cannot be
# compared with !=; the scroll-hints code does so anyway.  Use the helper the
# rest of the file already uses.
sed -i 's/pline->text\[j\] != nline->text\[j\]/!CharEq(pline->text[j], nline->text[j])/; s/pline->text\[k\] != nline->text\[k\]/!CharEq(pline->text[k], nline->text[k])/' \
    "$SOURCE/ncurses/base/lib_pad.c"

(
    cd "$obj"
    TIC="$tic_path" INFOCMP="$infocmp_path" "$SOURCE/configure" \
        --host="$target" --build=x86_64-pc-linux-gnu --prefix=/lib \
        --libdir=/lib --includedir=/lib/include --bindir=/bin \
        --without-shared --with-normal --without-debug --without-ada \
        --without-cxx --without-cxx-binding --without-tests --without-manpages \
        --enable-widec --with-termlib --enable-pc-files --enable-overwrite \
        --with-pkg-config-libdir=/lib/pkgconfig \
        --with-terminfo-dirs=/lib/terminfo \
        --with-fallbacks=vt220,xterm,xterm-256color,screen,screen-256color,tmux-256color,linux,ansi,dumb \
        --without-dlsym --without-gpm \
        --disable-home-terminfo --disable-root-environ \
        --disable-ext-colors \
        --with-tic-path="$tic_path" --with-infocmp-path="$infocmp_path" \
        $strip_opt \
        CC="$cc" CFLAGS='-O2 -fPIC -ftls-model=initial-exec' \
        LDFLAGS="-nostdlib -static -Wl,-no-pie" \
        LIBS="$ASTIA_CRT0 $ASTIA_SYSROOT/lib/libastia_libc.a $builtins"
)

make -C "$obj" -j "$jobs"
make -C "$obj" install DESTDIR="$STAGING"

# The shared libraries are linked by hand: the ncurses build system only knows
# how to do that for the system names it recognizes, and this target is bare
# elf.  The wide library depends on the terminfo library.
$clang $link_flags --target="$target" -no-pie -nostdlib -Wl,-shared -Wl,-soname,libtinfo.so.6 \
    -o "$STAGING/lib/libtinfo.so.6" \
    -Wl,--whole-archive "$obj/lib/libtinfow.a" -Wl,--no-whole-archive \
    -Wl,-Bdynamic "$ASTIA_SYSROOT/lib/libc.so" "$builtins"
$clang $link_flags --target="$target" -no-pie -nostdlib -Wl,-shared -Wl,-soname,libncursesw.so.6 \
    -o "$STAGING/lib/libncursesw.so.6" \
    -Wl,--whole-archive "$obj/lib/libncursesw.a" -Wl,--no-whole-archive \
    -Wl,-Bdynamic "$STAGING/lib/libtinfo.so.6" \
    "$ASTIA_SYSROOT/lib/libc.so" "$builtins"

# Programs already built against the old narrow library (and new ones using
# plain -lncurses) are served by the wide library, which exports the narrow
# ABI as a superset.
# Package payloads cannot carry symlinks, so the link names are copies.
cp "$STAGING/lib/libtinfo.so.6" "$STAGING/lib/libtinfo.so"
cp "$STAGING/lib/libncursesw.so.6" "$STAGING/lib/libncursesw.so"
cp "$STAGING/lib/libncursesw.so.6" "$STAGING/lib/libncurses.so"

# The programs built during `make` are linked statically against ncurses and
# the static libc, which crashes on Astia.  Relink the ones we ship against
# the shared libraries instead, exactly like any other consumer.
relink() {
    program=$1
    shift
    $clang $link_flags --target="$target" -nostdlib -Wl,-Bdynamic -Wl,-pie \
        -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so \
        -Wl,-rpath-link,"$ASTIA_SYSROOT/lib" -o "$STAGING/bin/$program" "$@" \
        "$ASTIA_CRT0" "$builtins" \
        "$STAGING/lib/libncursesw.so.6" "$STAGING/lib/libtinfo.so.6" \
        "$ASTIA_SYSROOT/lib/libc.so"
}
objects=$obj/objects
relink tput "$objects"/tput.o "$objects"/clear_cmd.o "$objects"/reset_cmd.o \
    "$objects"/tparm_type.o "$objects"/transform.o "$objects"/tty_settings.o
relink infocmp "$objects"/infocmp.o "$objects"/dump_entry.o
relink tic "$objects"/tic.o "$objects"/dump_entry.o "$objects"/tparm_type.o \
    "$objects"/transform.o
relink toe "$objects"/toe.o

# termcap.h belongs to libc; clear belongs to coreutils; the remaining
# programs are aliases or developer helpers we do not ship.
rm -f "$STAGING/lib/include/termcap.h"
rm -f "$STAGING/bin/clear" "$STAGING/bin/reset" "$STAGING/bin/tabs" \
    "$STAGING/bin/tset" "$STAGING/bin/captoinfo" "$STAGING/bin/infotocap" \
    "$STAGING/bin/ncursesw6-config"

# The install tree carries a couple of symlinks (a terminfo search-path
# alias and the ncurses.h spelling of curses.h); payloads cannot, so drop the
# alias directory and materialize the header.
rm -rf "$STAGING/lib/lib"
for directory in "$STAGING/lib/include" "$STAGING/lib/include/ncursesw"; do
    if [ -L "$directory/ncurses.h" ]; then
        rm -f "$directory/ncurses.h"
        cp "$directory/curses.h" "$directory/ncurses.h"
    fi
done

# make install puts the database under the default share directory; the
# library searches /lib/terminfo.
if [ -d "$STAGING/lib/share/terminfo" ]; then
    mv "$STAGING/lib/share/terminfo" "$STAGING/lib/terminfo"
    rm -rf "$STAGING/lib/share"
fi

# The kernel's tmpfs node budget is small, so ship the database entries the
# system actually sees instead of the whole several-thousand-file tree.  The
# fallbacks compiled into the library cover the same terminals when an entry
# is missing.
keep=" xterm xterm-256color xterm-16color xterm-color screen screen-256color
screen.xterm-256color tmux tmux-256color linux vt100 vt220 ansi dumb rxvt
rxvt-unicode rxvt-unicode-256color cygwin putty putty-256color "
find "$STAGING/lib/terminfo" -type f | while read -r entry; do
    case "$keep" in
        *" $(basename "$entry") "*) ;;
        *) rm -f "$entry" ;;
    esac
done
find "$STAGING/lib/terminfo" -type d -empty -delete
