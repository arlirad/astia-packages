#!/bin/sh
# Cross-build Ninja for Astia.
#
# The build is a straight C++ compile of Ninja's POSIX sources against the
# libc and libstdc++ packages: no configure step, no host tools beyond the
# compiler driver and ar.  pselect() and getloadavg() are the two POSIX
# calls the released libc does not carry yet; the compat shim supplies
# them.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

recipe_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
cxx=${CXX:-clang++}
cc=${CC:-clang}
arch=${ASTIA_ARCH:-x86_64}
case "$arch" in
    x86_64)
        target=${ASTIA_TARGET:-x86_64-unknown-elf}
        arch_flags=-mno-red-zone
        builtins_glob=libclang_rt.builtins-x86_64.a
        link_flags=
        base_flag=-Wl,-Ttext-segment=0x40000000
        ;;
    aarch64)
        target=${ASTIA_TARGET:-aarch64-unknown-elf}
        arch_flags="-mno-outline-atomics -mstrict-align"
        builtins_glob=libclang_rt.builtins-aarch64.a
        link_flags=-fuse-ld=lld
        base_flag=-Wl,--image-base=0x50000000
        ;;
    armv7)
        target=${ASTIA_TARGET:-armv7-linux-gnueabihf}
        arch_flags="-march=armv7-a -marm -mfloat-abi=soft -ftls-model=initial-exec -U__linux__"
        builtins_glob=libclang_rt.builtins-arm.a
        link_flags=-fuse-ld=lld
        base_flag=-Wl,--image-base=0x00010000
        ;;
    i686)
        target=${ASTIA_TARGET:-i686-linux-gnu}
        arch_flags="-mstackrealign -ftls-model=initial-exec -U__linux__"
        builtins_glob=libclang_rt.builtins-i386.a
        link_flags=-fuse-ld=lld
        base_flag=-Wl,--image-base=0x08048000
        ;;
    riscv64)
        # Astia riscv64 user space is the high canonical half of Sv39, so
        # the medany code model and an explicit image base are required.
        target=${ASTIA_TARGET:-riscv64-unknown-elf}
        arch_flags="-march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0 -ftls-model=initial-exec"
        builtins_glob=libclang_rt.builtins-riscv64.a
        link_flags="-fuse-ld=lld -Wl,--allow-shlib-undefined"
        base_flag="-Wl,-no-pie -Wl,--image-base=0xFFFFFFC000000000"
        ;;
    *) echo "ninja: unknown ASTIA_ARCH '$arch'" >&2; exit 1 ;;
esac
out=$WORK/out
objects=$WORK/obj
compat=$WORK/compat

log() { echo "ninja: $*"; }

sysroot=$PREFIX
resource_dir=$("$cc" --target="$target" -print-resource-dir)
builtins=$(find "$resource_dir" -name "$builtins_glob" -print -quit)
if [ -z "$builtins" ] && [ "$arch" = aarch64 ]; then
    builtins=$(aarch64-linux-gnu-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ] && [ "$arch" = armv7 ] &&
    command -v arm-none-eabi-gcc >/dev/null 2>&1; then
    builtins=$(arm-none-eabi-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ] && [ "$arch" = riscv64 ] &&
    command -v riscv64-linux-gnu-gcc >/dev/null 2>&1; then
    builtins=$(riscv64-linux-gnu-gcc -print-libgcc-file-name)
fi
[ -n "$builtins" ] || { echo "clang builtins archive missing" >&2; exit 1; }

gcc_version=$(find "$sysroot/lib/include/c++" -mindepth 1 -maxdepth 1 -type d -print 2>/dev/null |
    sed 's|.*/||' | sort -V | tail -1)
gcc_include=$sysroot/lib/include/c++/$gcc_version
# The gcc package names its target tree after the triple GCC was built for,
# which on armv7 and i686 is not the clang triple used for the rest of the port.
gcc_target=$target
case "$arch" in
    armv7|i686)
        gcc_target=$(find "$sysroot/lib/gcc" -mindepth 1 -maxdepth 1 -type d -print 2>/dev/null |
            sed 's|.*/||' | head -1)
        ;;
esac
libstdcxx=$sysroot/lib/gcc/$gcc_target/$gcc_version/libstdc++.a
libgcc=$sysroot/lib/gcc/$gcc_target/$gcc_version/libgcc.a
crt0=$sysroot/lib/crt0.o
libc=$sysroot/lib/libc.a
for path in "$gcc_include" "$libstdcxx" "$libgcc" "$crt0" "$libc"; do
    [ -e "$path" ] || { echo "runtime input missing: $path" >&2; exit 1; }
done

rm -rf "$compat" "$objects" "$out"
mkdir -p "$compat" "$objects" "$out/bin"
cp -R "$recipe_dir/compat/include" "$compat/include"
cp "$recipe_dir/compat/clang-builtins.h" "$compat/clang-builtins.h"
cp "$recipe_dir/compat/shim.c" "$compat/shim.c"

cxx_defines="-D_GLIBCXX11_USE_C99_MATH=1 -D_GLIBCXX98_USE_C99_MATH=1 -D_GLIBCXX_USE_C99_MATH_TR1=0"
cxx_defines="$cxx_defines -D_GLIBCXX11_USE_C99_STDIO=1 -D_GLIBCXX98_USE_C99_STDIO=1"
cxx_defines="$cxx_defines -D_GLIBCXX11_USE_C99_STDLIB=1 -D_GLIBCXX98_USE_C99_STDLIB=1"
cxx_defines="$cxx_defines -D_GLIBCXX11_USE_C99_WCHAR=1 -D_GLIBCXX98_USE_C99_WCHAR=1"

write_wrapper() {
    name=$1
    language=$2
    extra=$3
    cat >"$WORK/$name" <<WRAP
#!/bin/bash
args=()
for argument in "\$@"; do
    case "\$argument" in
        -I/usr/include*|-I/usr/local/include*|-isystem/usr/include*|-isystem/usr/local/include*) ;;
        -ldl|-lrt|-lpthread|-lm) ;;
        *) args+=("\$argument") ;;
    esac
done
common=(--target=$target -D__astia__ -Drestrict=__restrict -fno-builtin -fno-pic -fno-pie -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags -nostdinc -nostdinc++ -isystem $compat/include -isystem $resource_dir/include -isystem $gcc_include -isystem $gcc_include/$gcc_target -isystem $sysroot/lib/include $extra -include $compat/clang-builtins.h)
compile=0
for argument in "\$@"; do
    case "\$argument" in
        -c|-S|-E|-M|-MM) compile=1 ;;
    esac
done
if [ "\$compile" -eq 1 ]; then
    exec $language "\${common[@]}" "\${args[@]}" -Werror=implicit-function-declaration
fi
exec $language "\${common[@]}" -nostdlib++ -nostdlib -static -Wl,-no-pie -Wl,-e,_start $base_flag $link_flags "\${args[@]}" -Wl,--start-group $crt0 $compat/shim.a $libstdcxx $libgcc $libc -Wl,--end-group
WRAP
    chmod +x "$WORK/$name"
}

write_wrapper astia-cc "$cc" ""
write_wrapper astia-cxx "$cxx" ""

"$WORK/astia-cc" -O2 -c "$compat/shim.c" -o "$compat/shim.o"
# Fallbacks only: a real libc symbol must always win (lld rejects duplicates).
llvm-objcopy --weaken "$compat/shim.o"
llvm-ar rcs "$compat/shim.a" "$compat/shim.o"

sources="
build_log.cc
build.cc
clean.cc
clparser.cc
debug_flags.cc
depfile_parser.cc
deps_log.cc
disk_interface.cc
dyndep.cc
dyndep_parser.cc
edit_distance.cc
elide_middle.cc
eval_env.cc
graph.cc
graphviz.cc
jobserver.cc
jobserver-posix.cc
json.cc
lexer.cc
line_printer.cc
manifest_parser.cc
metrics.cc
missing_deps.cc
parser.cc
real_command_runner.cc
state.cc
status_printer.cc
string_piece_util.cc
subprocess-posix.cc
util.cc
version.cc
"

log "compiling"
for source in $sources ninja.cc; do
    object=$objects/${source%.cc}.o
    "$WORK/astia-cxx" -O2 -std=c++11 -Isrc -c "$SOURCE/src/$source" -o "$object"
done

log "linking"
"$WORK/astia-cxx" -O2 -Isrc -o "$out/bin/ninja" "$objects"/*.o
test -x "$out/bin/ninja" || { echo "ninja binary missing" >&2; exit 1; }
log "built $(du -h "$out/bin/ninja" | cut -f1) ninja"
