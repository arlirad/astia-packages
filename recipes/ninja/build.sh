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
target=${ASTIA_TARGET:-x86_64-unknown-elf}
out=$WORK/out
objects=$WORK/obj
compat=$WORK/compat

log() { echo "ninja: $*"; }

sysroot=$PREFIX
resource_dir=$("$cc" --target="$target" -print-resource-dir)
builtins=$(find "$resource_dir" -name "libclang_rt.builtins-x86_64.a" -print -quit)
[ -n "$builtins" ] || { echo "clang builtins archive missing" >&2; exit 1; }

gcc_version=$(find "$sysroot/lib/include/c++" -mindepth 1 -maxdepth 1 -type d -print 2>/dev/null |
    sed 's|.*/||' | sort -V | tail -1)
gcc_include=$sysroot/lib/include/c++/$gcc_version
libstdcxx=$sysroot/lib/gcc/$target/$gcc_version/libstdc++.a
libgcc=$sysroot/lib/gcc/$target/$gcc_version/libgcc.a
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
common=(--target=$target -D__astia__ -Drestrict=__restrict -fno-builtin -fno-pic -fno-pie -fno-stack-protector -fno-asynchronous-unwind-tables -mno-red-zone -nostdinc -nostdinc++ -isystem $compat/include -isystem $resource_dir/include -isystem $gcc_include -isystem $gcc_include/$target -isystem $sysroot/lib/include $extra -include $compat/clang-builtins.h)
compile=0
for argument in "\$@"; do
    case "\$argument" in
        -c|-S|-E|-M|-MM) compile=1 ;;
    esac
done
if [ "\$compile" -eq 1 ]; then
    exec $language "\${common[@]}" "\${args[@]}" -Werror=implicit-function-declaration
fi
exec $language "\${common[@]}" -nostdlib++ -nostdlib -static -Wl,-no-pie -Wl,-e,_start -Wl,-Ttext-segment=0x40000000 "\${args[@]}" -Wl,--start-group $crt0 $compat/shim.a $libstdcxx $libgcc $libc -Wl,--end-group
WRAP
    chmod +x "$WORK/$name"
}

write_wrapper astia-cc "$cc" ""
write_wrapper astia-cxx "$cxx" ""

"$WORK/astia-cc" -O2 -c "$compat/shim.c" -o "$compat/shim.o"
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
