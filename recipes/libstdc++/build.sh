#!/bin/sh
# The shared C++ runtime is a slice of the gcc package: the same .so files,
# without the compiler, so a C++ program does not have to install all of gcc.
set -eu

: "${STAGING:?}" "${WORK:?}" "${VERSION:?}"

url=${LIBCXX_GCC_PACKAGE:-https://raw.githubusercontent.com/arlirad/astia-packages/refs/heads/main/x86_64/gcc.${VERSION}.tar.gz}
archive=$WORK/gcc.pkg.tar.gz

curl -fsSL --retry 3 --retry-delay 10 --max-time 900 -o "$archive" "$url"

rm -rf "$WORK/gcc"
mkdir -p "$WORK/gcc" "$STAGING/lib"
tar xzf "$archive" -C "$WORK/gcc"

for file in libstdc++.so.6 libgcc_s.so.1; do
    test -f "$WORK/gcc/lib/$file" || {
        echo "libstdc++: $file missing from the gcc package" >&2
        exit 1
    }
    cp "$WORK/gcc/lib/$file" "$STAGING/lib/$file"
done
