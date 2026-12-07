#!/bin/sh
# Cross-build tree for Astia against the libc package.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

source=$(CDPATH= cd -- "$SOURCE" && pwd)
build=$WORK/build
out=$build/out
sysroot=$PREFIX
clang=${CLANG:-clang}
target=${ASTIA_TARGET:-x86_64-unknown-elf}

log() { echo "tree: $*"; }

resource_dir=$("$clang" --target="$target" -print-resource-dir)
builtins=$(find "$resource_dir" -name "libclang_rt.builtins-x86_64.a" -print -quit)
[ -n "$builtins" ] || { echo "clang builtins archive missing" >&2; exit 1; }

rm -rf "$build"
mkdir -p "$build/out/bin"

cat >"$build/astia-cc" <<WRAP
#!/bin/sh
exec $clang --target=$target -ffreestanding -fno-builtin -fPIE \
-fno-stack-protector -fno-asynchronous-unwind-tables -mno-red-zone \
-nostdinc -isystem "$resource_dir/include" -isystem "$sysroot/lib/include" \
-L"$sysroot/lib" "\$@"
WRAP
chmod +x "$build/astia-cc"

mkdir -p "$build/obj"
for file in "$source"/*.c; do
    object=$build/obj/$(basename "$file" .c).o
    "$build/astia-cc" -O2 -D_LARGEFILE64_SOURCE -I"$source" -c "$file" -o "$object"
done

"$build/astia-cc" -O2 -nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start \
    -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,"$sysroot/lib" \
    -o "$out/bin/tree" "$build/obj"/*.o \
    "$sysroot/lib/crt0.o" "$sysroot/lib/libc.so" "$builtins"

test -x "$out/bin/tree" || { echo "tree binary missing" >&2; exit 1; }
log "built $(du -h "$out/bin/tree" | cut -f1) tree"
