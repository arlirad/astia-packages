#!/bin/sh
# Cross-build yaml-cpp as an Astia shared library.  The library links against
# Astia's shared libstdc++ runtime; the Astia dynamic loader supplies
# __tls_get_addr and libgcc_s supplies the unwinder.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}" "${VERSION:?}"

root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
cc=${CLANG:-clang}
cxx=${CXX:-clang++}
arch=${ASTIA_ARCH:-x86_64}
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

case "$arch" in
    x86_64)
        target=${ASTIA_TARGET:-x86_64-unknown-elf}
        arch_flags=-mno-red-zone
        link_flags=-Wl,-shared
        ;;
    aarch64)
        target=${ASTIA_TARGET:-aarch64-unknown-elf}
        arch_flags="-mno-outline-atomics -mstrict-align"
        link_flags="-fuse-ld=lld -Wl,-shared"
        ;;
    armv7)
        target=${ASTIA_TARGET:-armv7-linux-gnueabihf}
        arch_flags="-march=armv7-a -marm -mfloat-abi=soft"
        link_flags="-fuse-ld=lld -shared"
        ;;
    i686)
        target=${ASTIA_TARGET:-i686-linux-gnu}
        arch_flags=-mstackrealign
        link_flags="-fuse-ld=lld -shared"
        ;;
    riscv64)
        target=${ASTIA_TARGET:-riscv64-unknown-elf}
        arch_flags="-march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0"
        link_flags="-fuse-ld=lld -Wl,-shared"
        ;;
    *)
        echo "yaml-cpp: unknown ASTIA_ARCH '$arch'" >&2
        exit 1
        ;;
esac

out=$WORK/out
objects=$WORK/objects
rm -rf "$out" "$objects"
mkdir -p "$out/lib/include" "$out/lib/cmake/yaml-cpp" "$out/lib/pkgconfig" "$objects"

sysroot=$PREFIX
resource_dir=$("$cc" --target="$target" -print-resource-dir 2>/dev/null)
if [ -z "$resource_dir" ] || [ ! -d "$resource_dir" ]; then
    echo "yaml-cpp: clang resource directory not found for $target" >&2
    exit 1
fi

gcc_version=$(find "$sysroot/lib/include/c++" -mindepth 1 -maxdepth 1 -type d -print 2>/dev/null |
    sed 's|.*/||' | sort -V | tail -1)
if [ -z "$gcc_version" ]; then
    echo "yaml-cpp: libstdc++ headers missing under $sysroot" >&2
    exit 1
fi

gcc_include=$sysroot/lib/include/c++/$gcc_version
[ -d "$gcc_include" ] || {
    echo "yaml-cpp: libstdc++ headers missing at $gcc_include" >&2
    exit 1
}

# The gcc package names its target include dir after the triple GCC was built
# for, which on armv7 and i686 differs from the clang target triple.
gcc_target=$target
case "$arch" in
    armv7|i686)
        gcc_target=$(find "$sysroot/lib/gcc" -mindepth 1 -maxdepth 1 -type d -print 2>/dev/null |
            sed 's|.*/||' | head -1)
        ;;
esac
[ -n "$gcc_target" ] && [ -d "$gcc_include/$gcc_target" ] || {
    echo "yaml-cpp: libstdc++ target headers missing under $gcc_include" >&2
    exit 1
}

libstdcxx=$sysroot/lib/libstdc++.so.6
libgcc_s=$sysroot/lib/libgcc_s.so.1
libc=$sysroot/lib/libc.so
for path in "$libstdcxx" "$libgcc_s" "$libc"; do
    [ -f "$path" ] || {
        echo "yaml-cpp: runtime library missing: $path" >&2
        exit 1
    }
done

# GCC's C++ headers expect the configure-time feature macros in an Astia
# freestanding build; these are the same defines used by the other C++ recipes.
cxx_defines="-D_GLIBCXX11_USE_C99_MATH=1 -D_GLIBCXX98_USE_C99_MATH=1"
cxx_defines="$cxx_defines -D_GLIBCXX_USE_C99_MATH_TR1=0"
cxx_defines="$cxx_defines -D_GLIBCXX11_USE_C99_STDIO=1 -D_GLIBCXX98_USE_C99_STDIO=1"
cxx_defines="$cxx_defines -D_GLIBCXX11_USE_C99_STDLIB=1 -D_GLIBCXX98_USE_C99_STDLIB=1"
cxx_defines="$cxx_defines -D_GLIBCXX11_USE_C99_WCHAR=1 -D_GLIBCXX98_USE_C99_WCHAR=1"

common="--target=$target -D__astia__ -DNO_STDC_ALIGNED_ALLOC -fno-builtin -fPIC"
common="$common -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags"
common="$common -nostdinc -nostdinc++"
common="$common -isystem $resource_dir/include"
common="$common -isystem $gcc_include -isystem $gcc_include/$gcc_target"
common="$common -isystem $sysroot/lib/include"
common="$common $cxx_defines"

echo "yaml-cpp: compiling $(find "$SOURCE/src" -name '*.cpp' | wc -l) source(s) for $arch"
find "$SOURCE/src" -name '*.cpp' -print | sort | while IFS= read -r source; do
    relative=${source#"$SOURCE"/}
    object=$objects/$(printf '%s' "$relative" | tr '/' '_').o
    # shellcheck disable=SC2086 # the flag list is intentionally split
    "$cxx" $common -std=c++17 -O2 -I"$SOURCE/include" -I"$SOURCE/src" \
        -c "$source" -o "$object"
done

# shellcheck disable=SC2086 # the flag list is intentionally split
"$cc" --target="$target" ${arch_flags} -fPIC -ffreestanding -fno-builtin \
    -nostdinc -c "$root/dso_handle.c" -o "$objects/dso_handle.o"

mkdir -p "$out/lib"
# shellcheck disable=SC2086 # the flag list is intentionally split
"$cxx" --target="$target" -nostdlib \
    -Wl,-soname,libyaml-cpp.so.0.9 -Wl,-Bdynamic -Wl,--allow-shlib-undefined \
    $link_flags -Wl,-rpath-link,"$sysroot/lib" -Wl,--sysroot="$sysroot" \
    -L"$sysroot/lib" -o "$out/lib/libyaml-cpp.so.0.9.0" \
    "$objects"/*.o "$libstdcxx" "$libgcc_s" "$libc"

cp "$out/lib/libyaml-cpp.so.0.9.0" "$out/lib/libyaml-cpp.so.0.9"
cp "$out/lib/libyaml-cpp.so.0.9.0" "$out/lib/libyaml-cpp.so"

cp -R "$SOURCE/include/yaml-cpp" "$out/lib/include/"

cat >"$out/lib/pkgconfig/yaml-cpp.pc" <<PC
prefix=/
exec_prefix=\${prefix}
libdir=\${prefix}/lib
includedir=\${prefix}/lib/include

Name: yaml-cpp
Description: YAML parser and emitter for C++
Version: $VERSION
Libs: -L\${libdir} -lyaml-cpp
Cflags: -I\${includedir}
PC

cat >"$out/lib/cmake/yaml-cpp/yaml-cpp-config.cmake" <<CMAKE
get_filename_component(_yaml_cpp_prefix "\${CMAKE_CURRENT_LIST_DIR}/../../.." ABSOLUTE)

if(NOT TARGET yaml-cpp::yaml-cpp)
    add_library(yaml-cpp::yaml-cpp SHARED IMPORTED)
    set_target_properties(yaml-cpp::yaml-cpp PROPERTIES
        IMPORTED_LOCATION "\${_yaml_cpp_prefix}/lib/libyaml-cpp.so.0.9"
        IMPORTED_SONAME "libyaml-cpp.so.0.9"
        INTERFACE_INCLUDE_DIRECTORIES "\${_yaml_cpp_prefix}/lib/include")
endif()

set(yaml-cpp_FOUND TRUE)
set(yaml-cpp_LIBRARIES yaml-cpp::yaml-cpp)
set(yaml-cpp_INCLUDE_DIRS "\${_yaml_cpp_prefix}/lib/include")
unset(_yaml_cpp_prefix)
CMAKE

cat >"$out/lib/cmake/yaml-cpp/yaml-cpp-config-version.cmake" <<CMAKE
set(PACKAGE_VERSION "$VERSION")

if(PACKAGE_VERSION VERSION_LESS PACKAGE_FIND_VERSION)
    set(PACKAGE_VERSION_COMPATIBLE FALSE)
else()
    set(PACKAGE_VERSION_COMPATIBLE TRUE)
    if(PACKAGE_FIND_VERSION STREQUAL PACKAGE_VERSION)
        set(PACKAGE_VERSION_EXACT TRUE)
    endif()
endif()
CMAKE

test -f "$out/lib/libyaml-cpp.so.0.9.0"
readelf -d "$out/lib/libyaml-cpp.so.0.9.0" | grep -q 'SONAME.*libyaml-cpp\.so\.0\.9'
readelf -d "$out/lib/libyaml-cpp.so.0.9.0" | grep -q 'NEEDED.*libstdc++\.so\.6'
echo "yaml-cpp: built $out/lib/libyaml-cpp.so.0.9.0"
