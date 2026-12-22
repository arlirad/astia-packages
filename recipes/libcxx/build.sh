#!/bin/sh
# Build the Astia libc++ package: install the headers with the Astia
# configuration site and compile the supported source subset into
# libc++.a.
#
# The subset is libc++'s core source list minus the pieces Astia does not
# have yet:
#   - threads, localization, filesystem, random device: disabled in the
#     Astia __config_site (their sources are conditional upstream).
#     Localization also covers ios/iostream/regex/strstream, so <iostream>
#     is unsupported in this package.
#   - charconv: needs LLVM libc's floating-point support
#   - new: astialibc owns the replaceable allocation functions
#   - exception: astialibc owns std::terminate; exception_ptr waits for a
#     libc++abi/unwinder port
set -eu

: "${SOURCE:?}" "${STAGING:?}" "${WORK:?}" "${VERSION:?}" "${PREFIX:?}"

recipe_dir=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd -P)
arch=${ASTIA_ARCH:-x86_64}
clangxx=${CLANGXX:-clang++}
ar=${AR:-ar}

case "$arch" in
x86_64)
    target=x86_64-unknown-elf
    arch_flags=-mno-red-zone
    ;;
aarch64)
    target=aarch64-unknown-elf
    arch_flags=-mno-outline-atomics
    ;;
armv7)
    target=armv7-linux-gnueabihf
    arch_flags="-march=armv7-a -marm -mfloat-abi=soft"
    ;;
i686)
    target=i686-linux-gnu
    arch_flags=-mstackrealign
    ;;
*)
    echo "libcxx: unknown ASTIA_ARCH '$arch'" >&2
    exit 1
    ;;
esac

resource=$("$clangxx" --target="$target" -print-resource-dir)

# The generated headers libc++'s CMake normally produces.
config=$WORK/config
mkdir -p "$config"
cp "$recipe_dir/__config_site" "$config/__config_site"
cp "$SOURCE/libcxx/vendor/llvm/default_assertion_handler.in" \
    "$config/__assertion_handler"

destination=$STAGING/lib/include/c++/v1
mkdir -p "$destination"
cp -R "$SOURCE/libcxx/include/." "$destination/"

rm -f "$destination/__config_site" "$destination/module.modulemap.in"
cp "$config/__config_site" "$destination/__config_site"
cp "$config/__assertion_handler" "$destination/__assertion_handler"

sources="
algorithm
any
bind
call_once
chrono
error_category
expected
functional
hash
memory
memory_resource
new_handler
new_helpers
optional
print
random_shuffle
ryu/d2fixed
ryu/d2s
ryu/f2s
stdexcept
string
system_error
typeinfo
valarray
variant
vector
verbose_abort
"

flags="-D_LIBCPP_BUILDING_LIBRARY
-ffreestanding -fno-builtin -fno-pic -fno-pie -fno-stack-protector
-fno-asynchronous-unwind-tables $arch_flags
-std=c++23 -fno-exceptions -fno-rtti -fno-threadsafe-statics -O2
-nostdinc -isystem $config
-I $SOURCE/libcxx/include -I $SOURCE/libcxx/src
-isystem $PREFIX/lib/include -isystem $resource/include"

objects=$WORK/objects
mkdir -p "$objects"

for name in $sources; do
    object=$objects/$(echo "$name" | tr / -).o

    # shellcheck disable=SC2086 # the flag list is intentionally split
    "$clangxx" --target="$target" $flags \
        -c "$SOURCE/libcxx/src/$name.cpp" -o "$object"
done

# shellcheck disable=SC2086
"$clangxx" --target="$target" $flags \
    -c "$recipe_dir/astia_new.cpp" -o "$objects/astia_new.o"

mkdir -p "$STAGING/lib"
"$ar" rcs "$STAGING/lib/libc++.a" "$objects"/*.o

mkdir -p "$STAGING/lib/pkgconfig"
cat >"$STAGING/lib/pkgconfig/libcxx.pc" <<EOF
prefix=/
exec_prefix=\${prefix}
libdir=\${prefix}/lib
includedir=\${prefix}/lib/include

Name: libcxx
Description: LLVM C++ standard library for Astia
Version: $VERSION
Libs: -L\${libdir} -lc++
Cflags: -isystem \${includedir}/c++/v1
EOF
