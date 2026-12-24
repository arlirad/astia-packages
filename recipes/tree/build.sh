#!/bin/sh
# Cross-build tree for Astia against the libc package.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

common=$(CDPATH= cd -- "$(dirname -- "$0")/../common" && pwd)
. "$common/arch.sh"
root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
source=$(CDPATH= cd -- "$SOURCE" && pwd)
sysroot=${PREFIX:?}
crt0=$sysroot/lib/crt0.o
arch=${ASTIA_ARCH:-x86_64}
case "$arch" in
    x86_64)
        target=${ASTIA_TARGET:-x86_64-unknown-elf}
        arch_flags=-mno-red-zone
        builtins_glob=libclang_rt.builtins-x86_64.a
        ;;
    aarch64)
        target=${ASTIA_TARGET:-aarch64-unknown-elf}
        arch_flags="-mno-outline-atomics -mstrict-align"
        builtins_glob=libclang_rt.builtins-aarch64.a
        ;;
    i686)
        target=${ASTIA_TARGET:-i686-linux-gnu}
        arch_flags="-mstackrealign -U__linux__"
        builtins_glob=libclang_rt.builtins-i386.a
        ;;
    armv7)
        target=${ASTIA_TARGET:-armv7-linux-gnueabihf}
        # The libc has no <sys/xattr.h>; -U__linux__ keeps tree's portable path.
        arch_flags="-march=armv7-a -marm -mfloat-abi=soft -U__linux__ -U__linux"
        builtins_glob=libclang_rt.builtins-arm.a
        builtins_name=libclang_rt.builtins-arm.a
        link_flags=-fuse-ld=lld
        ;;
    riscv64)
        target=${ASTIA_TARGET:-riscv64-unknown-elf}
        arch_flags="-march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0"
        builtins_glob=libclang_rt.builtins-riscv64.a
        link_flags="-fuse-ld=lld -Wl,--allow-shlib-undefined"
        ;;
    ppc32)
        target=${ASTIA_TARGET:-powerpc-unknown-elf}
        link_target=powerpc-unknown-linux-gnu
        arch_flags="-m32 -mbig-endian -mno-altivec -mno-vsx -msoft-float -mabi=ibmlongdouble -U__linux__ -U__linux"
        builtins_glob=libclang_rt.builtins-powerpc.a
        link_flags="-fuse-ld=lld -Wl,--allow-shlib-undefined"
        pie_flags=-Wl,--no-pie
        softfp=$sysroot/lib/libsoftfp-ppc32.a
        ;;
    *) echo "tree: unknown ASTIA_ARCH '$arch'" >&2; exit 1 ;;
esac
link_target=${link_target:-$target}
link_flags=${link_flags:-}
softfp=${softfp:-}
pie_flags=${pie_flags:--Wl,-pie}
clang=${CLANG:-clang}
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

[ -f "$source/Makefile" ] || {
    echo "tree: Makefile missing" >&2
    exit 1
}
[ -f "$crt0" ] || {
    echo "tree: Astia startup object missing: $crt0" >&2
    exit 1
}

resource_dir=$("$clang" --target="$target" -print-resource-dir)
builtins=$(astia_builtins_archive "$resource_dir") || {
    echo "tree: compiler runtime archive missing" >&2
    exit 1
}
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
[ -n "$builtins" ] || {
    echo "tree: clang compiler builtins not found" >&2
    exit 1
}

build=$WORK/build
rm -rf "$build"
mkdir -p "$build"

cat >"$build/astia-cc" <<WRAP
#!/bin/sh
case " \$* " in
  *" -c "*|*" -E "*|*" -S "*) target=$target ;;
  *) target=$link_target ;;
esac
exec $clang --target=\$target -D_POSIX_C_SOURCE=200809L -ffreestanding \
-fno-builtin -fPIE -fno-stack-protector -fno-asynchronous-unwind-tables \
$arch_flags -nostdinc -isystem "$resource_dir/include" \
-isystem "$sysroot/lib/include" -L"$sysroot/lib" "\$@"
WRAP
chmod +x "$build/astia-cc"

cd "$source"
# The link rule puts LDFLAGS before the objects; move them after so the
# startup object and libc resolve the objects' references.
sed -i 's|^	\$(CC) \$(LDFLAGS) -o \$(TREE_DEST) \$(OBJS)$|	$(CC) -o $(TREE_DEST) $(OBJS) $(LDFLAGS)|' Makefile

# The prebuilt libc.so leaves the 128-bit long-double helpers to the
# program; riscv64 links need them allowed unresolved.
ld_extra=
if [ "$arch" = riscv64 ]; then
    ld_extra=-Wl,--allow-shlib-undefined
fi

make -j"$jobs" tree CC="$build/astia-cc" \
    CFLAGS="-O2" \
    LDFLAGS="-nostdlib -Wl,-Bdynamic -Wl,-pie $pie_flags -Wl,-e,_start \
-Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,$sysroot/lib \
$crt0 $sysroot/lib/libc.so $softfp $builtins $link_flags $ld_extra -Wl,--no-as-needed -s"

test -x "$source/tree" || {
    echo "tree: build did not produce tree" >&2
    exit 1
}
cp "$source/tree" "$WORK/tree"
