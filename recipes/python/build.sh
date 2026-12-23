#!/bin/sh
# Cross-build CPython for Astia x86_64.
#
# CPython's configure refuses a cross build without a matching build Python
# (--with-build-python), so this first builds a host 3.15 interpreter, then
# configures the freestanding interpreter against the Astia sysroot in
# $PREFIX.  Every stdlib extension module is static, so the payload is one
# ELF plus the standard library as a zip served by zipimport.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
build=$WORK/build
install=$WORK/install
host_prefix=$WORK/host-install
sysroot=$PREFIX
clang=${CLANG:-clang}
arch=${ASTIA_ARCH:-x86_64}
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

case "$arch" in
    x86_64)
        target=${ASTIA_TARGET:-x86_64-unknown-elf}
        arch_flags=-mno-red-zone
        builtins_glob=libclang_rt.builtins-x86_64.a
        ;;
    armv7)
        # The clang target stays Linux so lld selects the ARM emulation;
        # configure sees the Astia ELF host it knows how to cross-build.
        target=${ASTIA_TARGET:-armv7-linux-gnueabihf}
        config_host=armv7-unknown-elf
        image_base=0x00010000
        arch_flags="-march=armv7-a -marm -mfloat-abi=soft -ftls-model=initial-exec -U__linux__ -U__linux -DASTIA_HAS_TZ"
        builtins_glob=libclang_rt.builtins-arm.a
        ;;
    i686)
        # Like armv7: the clang target stays Linux for lld, while configure
        # must take the portable paths - the Astia sysroot has no Linux
        # kernel headers.
        target=${ASTIA_TARGET:-i686-linux-gnu}
        config_host=i686-unknown-elf
        image_base=0x40000000
        arch_flags="-mstackrealign -U__linux__ -U__linux"
        builtins_glob=libclang_rt.builtins-i386.a
        ;;
    riscv64)
        target=${ASTIA_TARGET:-riscv64-unknown-elf}
        arch_flags="-march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0 -ftls-model=initial-exec -DASTIA_HAS_TZ"
        builtins_glob=libclang_rt.builtins-riscv64.a
        link_flags="-fuse-ld=lld -Wl,--allow-shlib-undefined"
        ;;
    aarch64)
        # Same ELF cross host as x86_64; the user image base follows the
        # AArch64 port's user layout.
        target=${ASTIA_TARGET:-aarch64-unknown-elf}
        image_base=0x50000000
        arch_flags="-mno-outline-atomics -mstrict-align -ftls-model=initial-exec -fuse-ld=lld"
        builtins_glob=libclang_rt.builtins-aarch64.a
        ;;
    *) echo "python: only x86_64, aarch64, armv7, i686 and riscv64 are supported (got '$arch')" >&2; exit 1 ;;
esac
config_host=${config_host:-$target}
image_base=${image_base:-0x40000000}

# The libc package installs headers under lib/include; a raw sysroot (the
# pilot's) keeps them under include/.
if [ -d "$sysroot/lib/include" ]; then
    sysinclude=$sysroot/lib/include
else
    sysinclude=$sysroot/include
fi
crt0=$sysroot/lib/crt0.o

source=$(CDPATH= cd -- "$SOURCE" && pwd)
resource_dir=$("$clang" --target="$target" -print-resource-dir)
builtins=$(find "$resource_dir" -name "$builtins_glob" -print -quit)
if [ -z "$builtins" ] && [ "$arch" = riscv64 ] &&
    command -v riscv64-linux-gnu-gcc >/dev/null 2>&1; then
    builtins=$(riscv64-linux-gnu-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ] && [ "$arch" = armv7 ] &&
    command -v arm-none-eabi-gcc >/dev/null 2>&1; then
    builtins=$(arm-none-eabi-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ] && [ "$arch" = aarch64 ] &&
    command -v aarch64-linux-gnu-gcc >/dev/null 2>&1; then
    builtins=$(aarch64-linux-gnu-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ]; then
    echo "python: clang compiler builtins not found" >&2
    exit 1
fi

# Astia is ELF, which CPython's configure does not know as a cross host.
patch_files=$(ls "$root"/patches/*.patch 2>/dev/null || true)
if [ "$arch" = i686 ]; then
    patch_files="$patch_files $(ls "$root"/patches/i686/*.patch 2>/dev/null || true)"
fi
for patch_file in $patch_files; do
    echo "python: applying $(basename "$patch_file")"
    (cd "$source" && patch -p1 --batch <"$patch_file")
done

# ---- host interpreter (--with-build-python needs a matching version) ----
mkdir -p "$WORK/host-build"
(
    cd "$WORK/host-build"
    "$source/configure" --without-ensurepip --disable-test-modules \
        --prefix="$host_prefix" >"$WORK/host-configure.log" 2>&1
    make -j "$jobs" >"$WORK/host-make.log" 2>&1
    make install >"$WORK/host-install.log" 2>&1
)

# ---- cross interpreter ----
clang_flags="$arch_flags -ffreestanding -fno-builtin -fno-stack-protector \
-fno-asynchronous-unwind-tables -nostdinc -isystem $resource_dir/include \
-isystem $sysinclude -L$build/stubs -L$sysroot/lib"

mkdir -p "$build/stubs"
for stub in dl m rt util pthread; do
    ar rcs "$build/stubs/lib$stub.a"
done
"$clang" --target="$target" $clang_flags -O2 -fno-pic -fno-pie \
    -include "$root/patches/astia_compat.h" \
    -c "$root/patches/astia_compat.c" -o "$build/astia_compat.o"

extra_libs=
if [ "$arch" = i686 ]; then
    # The i686 libc exports no math functions yet.
    "$clang" --target="$target" $clang_flags -O2 -fno-pic -fno-pie \
        -c "$root/../common/compat/math32.c" -o "$build/math32.o"
    "$clang" --target="$target" $clang_flags -O2 -fno-pic -fno-pie \
        -c "$root/patches/math_i686.c" -o "$build/math_i686.o"
    extra_libs="$build/math32.o $build/math_i686.o"
fi

cd "$build"
CONFIG_SITE="$root/config.site" MODULE_BUILDTYPE=static \
PKG_CONFIG_LIBDIR="$sysroot/lib/pkgconfig:$sysroot/share/pkgconfig" \
PKG_CONFIG_SYSROOT_DIR="$sysroot" \
CC="$clang --target=$target $clang_flags" \
CFLAGS="-O2 -fno-pic -fno-pie -include $root/patches/astia_compat.h" \
LDFLAGS="-nostdlib -nostartfiles -nodefaultlibs -static -Wl,-no-pie -Wl,-e,_start -Wl,--image-base=$image_base $crt0" \
LIBS="$build/astia_compat.o $extra_libs $sysroot/lib/libastia_libc.a $builtins" \
"$source/configure" \
    --build=x86_64-pc-linux-gnu --host="$config_host" \
    --without-ensurepip --disable-test-modules \
    --with-build-python="$host_prefix/bin/python3" \
    --prefix=/ >"$WORK/configure.log" 2>&1

# Build all stdlib extension modules into libpython (single static ELF).
sed 's/^\*shared\*$/*static*/' Modules/Setup.stdlib >Modules/Setup.local
make -j "$jobs" >"$WORK/make.log" 2>&1
make install DESTDIR="$install" >"$WORK/install.log" 2>&1

# Standard library as an uncompressed zip: importlib's readdir over a large
# directory on the initrd filesystem hung, while zipimport reads entries.
"$host_prefix/bin/python3" - "$install/lib/python3.15" "$WORK/python315.zip" <<'PY'
import os
import sys
import zipfile

src, dst = sys.argv[1], sys.argv[2]
skip = {"test", "idlelib", "tkinter", "turtledemo", "ensurepip", "lib2to3"}
with zipfile.ZipFile(dst, "w", compression=zipfile.ZIP_STORED, allowZip64=True) as z:
    for base, dirs, files in os.walk(src):
        rel = os.path.relpath(base, src)
        parts = [] if rel == "." else rel.split(os.sep)
        dirs[:] = [d for d in dirs if not (len(parts) == 0 and d in skip)]
        for f in files:
            full = os.path.join(base, f)
            z.write(full, os.path.relpath(full, src))
PY

if [ ! -x "$install/bin/python3.15" ]; then
    echo "python: interpreter was not installed" >&2
    exit 1
fi
if [ ! -s "$WORK/python315.zip" ]; then
    echo "python: stdlib zip was not created" >&2
    exit 1
fi
