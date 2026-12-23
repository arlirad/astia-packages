#!/bin/sh
# Build sessiond against the libc package installed in PREFIX.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

if [ "${ASTIA_ARCH:-x86_64}" = armv7 ]; then
    python3 "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/../common/armv7-upstream.py" \
        "$SOURCE/build.sh"
fi

if [ "${ASTIA_ARCH:-x86_64}" = riscv64 ]; then
    python3 "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/../common/riscv64-upstream.py" \
        "$SOURCE/build.sh"
fi

# i686: the 0.1.0 release predates the port's i686 case (it is on sessiond
# HEAD); backport the same target/flags here.
if [ "${ASTIA_ARCH:-x86_64}" = i686 ]; then
    python3 - "$SOURCE" <<'PATCH'
import sys

path = sys.argv[1] + "/build.sh"
text = open(path).read()

old = """    *)
        echo "sessiond: unknown ASTIA_ARCH '$arch'" >&2
        exit 1
        ;;
esac"""
new = """    i686)
        target=${ASTIA_TARGET:-i686-linux-gnu}
        arch_flags=-mstackrealign
        builtins_glob=libclang_rt.builtins-i386.a
        ;;
    *)
        echo "sessiond: unknown ASTIA_ARCH '$arch'" >&2
        exit 1
        ;;
esac"""
assert old in text
open(path, "w").write(text.replace(old, new, 1))
PATCH
fi

ASTIA_ARCH=${ASTIA_ARCH:-x86_64} ASTIA_SYSROOT=$PREFIX \
    ASTIA_CRT0=$PREFIX/lib/crt0.o sh "$SOURCE/build.sh"
