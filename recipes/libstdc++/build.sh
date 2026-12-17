#!/bin/sh
# The shared C++ runtime is a slice of the gcc package: the same .so files,
# without the compiler, so a C++ program does not have to install all of gcc.
set -eu

: "${STAGING:?}" "${WORK:?}" "${VERSION:?}"

url=${LIBCXX_GCC_PACKAGE:-https://raw.githubusercontent.com/arlirad/astia-packages/refs/heads/main/${ASTIA_ARCH:-x86_64}/gcc.${VERSION}.tar.gz}
archive=$WORK/gcc.pkg.tar.gz

curl -fsSL --retry 3 --retry-delay 10 --max-time 900 -o "$archive" "$url"

rm -rf "$WORK/gcc"
mkdir -p "$WORK/gcc" "$STAGING/lib"
tar xzf "$archive" -C "$WORK/gcc"

# Older gcc packages carry the runtime under lib/, newer ones only keep the
# link names in the target library directory.
for pair in "libstdc++.so.6:libstdc++.so" "libgcc_s.so.1:libgcc_s.so"; do
    destination=${pair%%:*}
    link=${pair#*:}
    if [ -f "$WORK/gcc/lib/$destination" ]; then
        cp "$WORK/gcc/lib/$destination" "$STAGING/lib/$destination"
        continue
    fi
    source=$(find "$WORK/gcc" -name "$link" -print -quit)
    if [ -n "$source" ]; then
        cp "$source" "$STAGING/lib/$destination"
    else
        echo "libstdc++: $destination missing from the gcc package" >&2
        exit 1
    fi
done
