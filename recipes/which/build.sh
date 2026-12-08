#!/bin/sh
# Cross-build GNU which for Astia against the libc package.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

source=$(CDPATH= cd -- "$SOURCE" && pwd)
sysroot=${PREFIX:?}
crt0=$sysroot/lib/crt0.o
target=${ASTIA_TARGET:-x86_64-unknown-elf}
clang=${CLANG:-clang}
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

[ -x "$source/configure" ] || {
    echo "which: configure missing" >&2
    exit 1
}
[ -f "$crt0" ] || {
    echo "which: Astia startup object missing: $crt0" >&2
    exit 1
}

resource_dir=$("$clang" --target="$target" -print-resource-dir)
builtins=$(find "$resource_dir" -name "libclang_rt.builtins-x86_64.a" -print -quit)
[ -n "$builtins" ] || {
    echo "which: clang compiler builtins not found" >&2
    exit 1
}

build=$WORK/build
rm -rf "$build"
mkdir -p "$build"

cat >"$build/astia-cc" <<WRAP
#!/bin/sh
exec $clang --target=$target -D_POSIX_C_SOURCE=200809L -ffreestanding \
-fno-builtin -fPIE -fno-stack-protector -fno-asynchronous-unwind-tables \
-mno-red-zone -nostdinc -isystem "$resource_dir/include" \
-isystem "$sysroot/lib/include" -L"$sysroot/lib" "\$@"
WRAP
chmod +x "$build/astia-cc"

cat >"$build/config.site" <<'SITE'
ac_cv_func_getcwd=yes
ac_cv_func_working_mktime=yes
SITE

cd "$build"
CC=$build/astia-cc
CFLAGS=-O2
LDFLAGS="-nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,$sysroot/lib"
LIBS="$crt0 $builtins -Wl,--no-as-needed $sysroot/lib/libc.so"
export CC CFLAGS LDFLAGS LIBS

CONFIG_SITE="$build/config.site" \
    "$source/configure" \
    --host="$target" --build=x86_64-pc-linux-gnu --prefix=/usr \
    --disable-iberty \
    CC="$CC" CFLAGS="$CFLAGS" LDFLAGS="$LDFLAGS" LIBS="$LIBS"

make -j"$jobs"

test -x "$build/which" || {
    echo "which: build did not produce which" >&2
    exit 1
}
cp "$build/which" "$WORK/which"
