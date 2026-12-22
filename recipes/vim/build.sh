#!/bin/sh
# Cross-build Vim for Astia against the libc and ncurses packages.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}" "${STAGING:?}"

root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
sysroot=$PREFIX
clang=${CLANG:-clang}
arch=${ASTIA_ARCH:-x86_64}
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}
crt0=${ASTIA_CRT0:-$sysroot/lib/crt0.o}
build=$WORK/build
src=$build/src

case "$arch" in
    x86_64)
        target=${ASTIA_TARGET:-x86_64-unknown-elf}
        arch_flags=-mno-red-zone
        builtins_glob=libclang_rt.builtins-x86_64.a
        link_flags=
        strip_tool=strip
        ;;
    aarch64)
        target=${ASTIA_TARGET:-aarch64-unknown-elf}
        arch_flags="-mno-outline-atomics -mstrict-align"
        builtins_glob=libclang_rt.builtins-aarch64.a
        link_flags=-fuse-ld=lld
        strip_tool=aarch64-linux-gnu-strip
        ;;
    armv7)
        target=${ASTIA_TARGET:-armv7-linux-gnueabihf}
        arch_flags="-march=armv7-a -marm -mfloat-abi=soft -ftls-model=initial-exec"
        builtins_glob=libclang_rt.builtins-arm.a
        link_flags=-fuse-ld=lld
        strip_tool=aarch64-linux-gnu-strip
        ;;
    i686)
        target=${ASTIA_TARGET:-i686-linux-gnu}
        arch_flags="-mstackrealign"
        builtins_glob=libclang_rt.builtins-i386.a
        link_flags=-fuse-ld=lld
        strip_tool=strip
        # The i686 libc exports no math functions yet.
        extra_math=$build/math32.o
        ;;
    riscv64)
        target=${ASTIA_TARGET:-riscv64-unknown-elf}
        arch_flags="-march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0 -ftls-model=initial-exec -Wl,--allow-shlib-undefined"
        builtins_glob=libclang_rt.builtins-riscv64.a
        link_flags="-fuse-ld=lld -Wl,--allow-shlib-undefined"
        strip_tool=riscv64-linux-gnu-strip
        ;;
    *) echo "vim: unknown ASTIA_ARCH '$arch'" >&2; exit 1 ;;
esac

log() { echo "vim: $*"; }

rm -rf "$build"
mkdir -p "$build"
cp -a "$SOURCE"/. "$src"

# setjmp()/sigsetjmp() are macros in Astia's <setjmp.h>: osdef's extern
# declarations would expand them into nonsense.
sed -i 's/^extern int[[:space:]]*setjmp(jmp_buf);$/\/\* setjmp is a macro on Astia. \*\//' \
    "$src/src/osdef1.h.in"

# <sys/socket.h> pulls <astia/api/aio.h>, whose OP_NOP enumerator collides
# with vim's OP_NOP macro; hide the macro around the include.
python3 - "$src/src/channel.c" <<'PY'
import sys

path = sys.argv[1]
text = open(path).read()
old = "#else\n# include <netdb.h>"
new = """#else
# ifdef OP_NOP
#  undef OP_NOP
#  define VIM_RESTORE_OP_NOP
# endif
# include <netdb.h>"""
assert old in text, old
text = text.replace(old, new, 1)
old = "# define fd_close(sd) close(sd)\n#endif"
new = """# define fd_close(sd) close(sd)
#endif
#ifdef VIM_RESTORE_OP_NOP
# undef VIM_RESTORE_OP_NOP
# define OP_NOP 0
#endif"""
assert old in text, old
open(path, "w").write(text.replace(old, new, 1))
PY

resource_dir=$("$clang" --target="$target" -print-resource-dir)
builtins=$(find "$resource_dir" -name "$builtins_glob" -print -quit 2>/dev/null || true)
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
    echo "vim: clang compiler builtins not found" >&2
    exit 1
fi

cat >"$build/astia-cc" <<WRAP
#!/bin/sh
case " \$* " in
  *" -c "*|*" -E "*|*" -S "*) runtime="" ;;
  *" -shared "*) runtime="-nostdlib -Wl,-shared -Wl,--sysroot=$sysroot" ;;
  *) runtime="-nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,$sysroot/lib -Wl,--sysroot=$sysroot $crt0 $builtins $sysroot/lib/libc.so" ;;
esac
exec $clang --target=$target $link_flags -Wno-unused-command-line-argument -D_GNU_SOURCE -D_POSIX_C_SOURCE=200809L -D_DEFAULT_SOURCE -ffreestanding -fno-builtin -fPIC -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags -nostdinc -isystem "$resource_dir/include" -isystem "$sysroot/lib/include" \$runtime -L"$sysroot/lib" "\$@"
WRAP
chmod +x "$build/astia-cc"

if [ -n "${extra_math:-}" ]; then
    "$build/astia-cc" -c "$root/../common/compat/math32.c" -o "$extra_math"
fi

log configuring
cd "$src"
./configure \
    --host="$target" --build=x86_64-pc-linux-gnu --prefix=/ \
    --disable-gui --without-x --disable-netbeans \
    --disable-xsmp --disable-xsmp-interact \
    --disable-nls --disable-gpm --disable-acl --disable-selinux \
    --disable-smack --disable-libsodium --disable-canberra \
    --with-tlib=ncursesw \
    CC="$build/astia-cc" LIBS="-ltinfo ${extra_math:-}" \
    ac_cv_func_sigsetjmp=no ac_cv_func_siglongjmp=no \
    >"$build/configure.log" 2>&1

log building
make -j "$jobs" >"$build/make.log" 2>&1

log installing
make install DESTDIR="$STAGING" STRIP="$strip_tool" >"$build/install.log" 2>&1

# Payloads cannot carry symlinks (vi, ex, view, vimdiff, ...).
find "$STAGING" -type l -delete

if [ -f "$STAGING/bin/vim" ] && command -v "$strip_tool" >/dev/null 2>&1; then
    "$strip_tool" "$STAGING/bin/vim" || true
fi

test -x "$STAGING/bin/vim" || {
    echo "vim: expected binary missing" >&2
    exit 1
}

log "built $(du -h "$STAGING/bin/vim" | cut -f1) vim"
