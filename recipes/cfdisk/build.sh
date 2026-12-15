#!/bin/sh
# Cross-build cfdisk (util-linux) for Astia.  libfdisk and libsmartcols are
# linked statically into the binary; ncursesw, libtinfo and libc stay shared.
#
# util-linux assumes a Linux libc.  The patches below only replace interfaces
# Astia still does not provide (the terminal's c_cc table is 11 entries, no
# ifconf/SIOCGIFCONF).  They are kept here, not in the ported project, so the
# recipe documents every deviation in one place.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}" "${STAGING:?}"

build=$WORK/build
sysroot=$PREFIX
clang=${CLANG:-clang}
target=${ASTIA_TARGET:-x86_64-unknown-elf}
crt0=${ASTIA_CRT0:-$sysroot/lib/crt0.o}
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

mkdir -p "$build"

python3 - "$SOURCE" <<'PY'
import sys

root = sys.argv[1]


def patch(path, old, new):
    full = root + "/" + path
    text = open(full).read()
    assert old in text, (path, old[:60])
    open(full, "w").write(text.replace(old, new, 1))


# Astia's termios c_cc has the 11 POSIX indexes; skip the Linux extras.
patch("include/ttyutils.h",
      """\ttp->c_cc[VEOL]     = _POSIX_VDISABLE;
\ttp->c_cc[VREPRINT] = CREPRINT;
\ttp->c_cc[VDISCARD] = CDISCARD;
\ttp->c_cc[VWERASE]  = CWERASE;
\ttp->c_cc[VLNEXT]   = CLNEXT;
\ttp->c_cc[VEOL2]    = _POSIX_VDISABLE;
""",
      """#ifdef VEOL
\ttp->c_cc[VEOL]     = _POSIX_VDISABLE;
#endif
#ifdef VREPRINT
\ttp->c_cc[VREPRINT] = CREPRINT;
#endif
#ifdef VDISCARD
\ttp->c_cc[VDISCARD] = CDISCARD;
#endif
#ifdef VWERASE
\ttp->c_cc[VWERASE]  = CWERASE;
#endif
#ifdef VLNEXT
\ttp->c_cc[VLNEXT]   = CLNEXT;
#endif
#ifdef VEOL2
\ttp->c_cc[VEOL2]    = _POSIX_VDISABLE;
#endif
""")

# sys/syscall.h is absent; SYS_openat2 then stays undefined and the
# fallback path is used.
patch("lib/fileutils.c",
      "#include <sys/syscall.h>",
      "#if defined(__has_include)\n#if __has_include(<sys/syscall.h>)\n"
      "#include <sys/syscall.h>\n#endif\n#endif")

# ifconf/SIOCGIFCONF are absent; libuuid falls back to a random node id.
patch("libuuid/src/gen_uuid.c",
      "static int get_node_id(unsigned char *node_id)\n{\n#ifdef HAVE_NET_IF_H\n",
      "static int get_node_id(unsigned char *node_id)\n{\n"
      "#if defined(HAVE_NET_IF_H) && !defined(ASTIA_NO_IFCONF)\n")
PY

cat >"$build/astia-cc" <<WRAP
#!/bin/sh
prefix=$sysroot
target=$target
clang=$clang
resource_dir=\$("\$clang" --target="\$target" -print-resource-dir)
builtins=\$(find "\$resource_dir" -name "libclang_rt.builtins-x86_64.a" -print -quit)
case " \$* " in
  *" -c "*|*" -E "*|*" -S "*) runtime="" ;;
  *" -shared "*) runtime="-nostdlib -Wl,-shared -Wl,--sysroot=\$prefix" ;;
  *) runtime="-nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,\$prefix/lib -Wl,--sysroot=\$prefix $crt0 \$builtins \$prefix/lib/libc.so" ;;
esac
exec "\$clang" --target="\$target" -Wno-unused-command-line-argument -D_GNU_SOURCE -D_POSIX_C_SOURCE=200809L -D_DEFAULT_SOURCE -ffreestanding -fno-builtin -fPIC -fno-stack-protector -fno-asynchronous-unwind-tables -mno-red-zone -nostdinc -isystem "\$resource_dir/include" -isystem "\$prefix/lib/include" \$runtime -L"\$prefix/lib" "\$@"
WRAP
chmod +x "$build/astia-cc"

cd "$build"
CC="$build/astia-cc" PKG_CONFIG=false \
    NCURSES_CFLAGS="-I$sysroot/lib/include" \
    NCURSES_LIBS="-L$sysroot/lib -lncurses -ltinfo" \
    NCURSESW_CFLAGS="-I$sysroot/lib/include" \
    NCURSESW_LIBS="-L$sysroot/lib -lncursesw -ltinfo" \
    "$SOURCE/configure" \
    --host="$target" --build=x86_64-pc-linux-gnu --prefix=/usr \
    --disable-shared --enable-static --disable-nls --without-python \
    --disable-all-programs --enable-libuuid --enable-libfdisk \
    --enable-libsmartcols --enable-fdisks \
    >configure.log 2>&1

# The compat flags go to make, not configure: autoconf's "undeclared
# builtins" probe misreads a freestanding CFLAGS as a broken compiler.
make -j "$jobs" cfdisk \
    CFLAGS="-O2 -g -include sys/time.h -DASTIA_NO_IFCONF" >make.log 2>&1

if [ ! -x "$build/cfdisk" ]; then
    echo "cfdisk: expected binary missing" >&2
    exit 1
fi

mkdir -p "$STAGING/bin"
install -m 0755 "$build/cfdisk" "$STAGING/bin/cfdisk"
