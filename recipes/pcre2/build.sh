#!/bin/sh
# Cross-build PCRE2 for Astia against the libc package.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

source=$(CDPATH= cd -- "$SOURCE" && pwd)
build=$WORK/build
out=$build/out
sysroot=$PREFIX
clang=${CLANG:-clang}
target=${ASTIA_TARGET:-x86_64-unknown-elf}
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

log() { echo "pcre2: $*"; }

resource_dir=$("$clang" --target="$target" -print-resource-dir)
builtins=$(find "$resource_dir" -name "libclang_rt.builtins-x86_64.a" -print -quit)
[ -n "$builtins" ] || { echo "clang builtins archive missing" >&2; exit 1; }

rm -rf "$build"
mkdir -p "$build/stubs"

for stub in dl rt pthread util; do
    ar rcs "$build/stubs/lib$stub.a"
done

cat >"$build/astia-cc" <<WRAP
#!/bin/sh
link=1
shared=0
for argument in "\$@"; do
    case "\$argument" in
        -c|-E|-S|-M|-MM) link=0 ;;
        -shared|-r) shared=1 ;;
    esac
done
common="--target=$target -ffreestanding -fno-builtin -fPIE -fno-stack-protector -fno-asynchronous-unwind-tables -mno-red-zone -nostdinc -isystem $resource_dir/include -isystem $sysroot/lib/include -L$sysroot/lib -L$build/stubs"
if [ "\$link" -eq 0 ]; then
    exec $clang \$common "\$@"
fi
if [ "\$shared" -eq 1 ]; then
    exec $clang \$common -nostdlib "\$@"
fi
exec $clang \$common -nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,$sysroot/lib "\$@" $sysroot/lib/crt0.o $sysroot/lib/libc.so $builtins
WRAP
chmod +x "$build/astia-cc"

cd "$build"
CONFIG_SITE=/dev/null \
CC="$build/astia-cc" \
CFLAGS="-O2" \
LDFLAGS="-nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,$sysroot/lib" \
LIBS="" \
    "$source/configure" \
        --host="$target" \
        --build=x86_64-pc-linux-gnu \
        --prefix=/ \
        --disable-shared \
        --enable-static \
        --enable-pcre2-8 \
        --disable-pcre2-16 \
        --disable-pcre2-32 \
        --disable-jit \
        --disable-pcre2grep-callout \
        --disable-pcre2grep-jit \
        >"$build/configure.log" 2>&1

make -j "$jobs" >"$build/make.log" 2>&1
make install DESTDIR="$out" >"$build/install.log" 2>&1

test -f "$out/lib/libpcre2-8.a" || { echo "libpcre2-8.a missing" >&2; exit 1; }
log "built $(du -h "$out/lib/libpcre2-8.a" | cut -f1) libpcre2-8.a"
