#!/bin/sh
# Build a native x86_64-unknown-elf GCC that runs on Astia.
#
# This is a bootstrap.  The build host first builds a Linux-hosted cross GCC
# (stage 1) against the Astia sysroot assembled from the libc package, then
# uses that cross compiler to build the Canadian-cross native compiler
# (stage 2), whose host and target are both Astia.  GMP, MPFR and MPC are
# built for Astia with the stage-1 compiler and linked statically into the
# host tools, so the installed compiler has no runtime dependencies of its
# own.
set -eu

: "${SOURCE:?}" "${STAGING:?}" "${WORK:?}" "${VERSION:?}"
: "${PREFIX:?}" "${ASTIA_CRT0:?}"

recipe_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
target=${ASTIA_TARGET:-x86_64-unknown-elf}
host_cc=${CC_FOR_BUILD:-cc}
host_cxx=${CXX_FOR_BUILD:-c++}
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}
build_triple=$($host_cc -dumpmachine)

as_tool=$(command -v as)
ld_tool=$(command -v ld)
ar_tool=$(command -v ar)
ranlib_tool=$(command -v ranlib)

# Build-time target tools: the target is x86_64 ELF like the build host, so the
# host binutils are the right assembler, linker and archiver.  GCC's target
# libraries invoke the tools by their target-prefixed names, so expose the
# host tools under those names as well.
build_tools=$WORK/build-tools
mkdir -p "$build_tools" "$WORK/target-bin"
ln -sf "$as_tool" "$build_tools/as"
ln -sf "$ld_tool" "$build_tools/ld"
ln -sf "$ar_tool" "$build_tools/ar"
ln -sf "$ranlib_tool" "$build_tools/ranlib"
for tool in as ld ar ranlib nm strip objcopy objdump readelf; do
    tool_path=$(command -v "$tool" || true)
    if [ -n "$tool_path" ]; then
        ln -sf "$tool_path" "$WORK/target-bin/$target-$tool"
    fi
done
PATH=$WORK/target-bin:$PATH
export PATH

log() { echo "gcc: $*"; }

# The compiler sub-configures cannot run a target program while cross-building.
ac_cv_c_bigendian=no
export ac_cv_c_bigendian
fetch() {
    url=$1
    out=$2
    if [ ! -f "$out" ]; then
        log "fetching $url"
        curl -fsSL --retry 3 --retry-delay 10 --max-time 900 -o "$out" "$url"
    fi
}

# ---------------------------------------------------------------------------
# Astia sysroot: headers, libraries and startup object from the build-time
# package root, which carries the libc, binutils and ld packages.
# ---------------------------------------------------------------------------
sysroot=$WORK/sysroot
rm -rf "$sysroot"
mkdir -p "$sysroot/lib/include"
cp -a "$PREFIX/lib/include/." "$sysroot/lib/include/"
cp -a "$PREFIX/lib/." "$sysroot/lib/"
if [ -f "$PREFIX/lib/crt0.o" ]; then
    cp "$PREFIX/lib/crt0.o" "$sysroot/lib/crt0.o"
else
    cp "$ASTIA_CRT0" "$sysroot/lib/crt0.o"
fi
[ -f "$sysroot/lib/libc.a" ] || cp "$sysroot/lib/libastia_libc.a" "$sysroot/lib/libc.a"
[ -f "$sysroot/lib/libm.a" ] || ar rcs "$sysroot/lib/libm.a"
[ -f "$sysroot/lib/libpthread.a" ] || ar rcs "$sysroot/lib/libpthread.a"
[ -f "$sysroot/lib/libg.a" ] || cp "$sysroot/lib/libm.a" "$sysroot/lib/libg.a"

# ---------------------------------------------------------------------------
# libstdc++ refuses an x86_64-unknown-elf target in its generated configure.
# The generic ELF files are exactly what this target needs, so accept it.
# ---------------------------------------------------------------------------
python3 - "$SOURCE/libstdc++-v3/configure" <<'PY'
import pathlib
import sys

path = pathlib.Path(sys.argv[1])
text = path.read_text()
if "*-*-elf*)" not in text:
    anchor = "    ;;\n  *)\n    as_fn_error $? \"No support for this host/target combination.\" \"$LINENO\" 5\n"
    insertion = ("    ;;\n  *-*-elf*)\n"
                 "    # Bare-metal ELF uses the generic OS files.\n"
                 "    ;;\n  *)\n"
                 "    as_fn_error $? \"No support for this host/target combination.\" \"$LINENO\" 5\n")
    if anchor not in text:
        raise SystemExit("libstdc++ configure: target case anchor not found")
    text = text.replace(anchor, insertion, 1)

# libtool treats a bare-metal ELF target as having no dynamic linker, which
# switches libstdc++ to static-only.  Astia has a real interpreter and
# libc.so, so give the target the Linux shared-library conventions.
text = text.replace('test "$ld_shlibs" = no && can_build_shared=no',
                    'test "$ld_shlibs" = no && test "$host_os" != elf && '
                    'can_build_shared=no', 1)
anchor = "*)\n  dynamic_linker=no\n  ;;\nesac"
shared = ("elf*)\n"
          "  version_type=linux\n"
          "  need_lib_prefix=no\n"
          "  need_version=no\n"
          "  library_names_spec='${libname}${release}${shared_ext}$versuffix "
          "${libname}${release}${shared_ext}$major $libname${shared_ext}'\n"
          "  soname_spec='${libname}${release}${shared_ext}$major'\n"
          "  shlibpath_var=LD_LIBRARY_PATH\n"
          "  dynamic_linker=yes\n"
          "  ;;\n"
          "*)\n  dynamic_linker=no\n  ;;\nesac")
if anchor not in text:
    raise SystemExit("libstdc++ configure: libtool host_os anchor not found")
text = text.replace(anchor, shared, 1)
path.write_text(text)
PY

# ---------------------------------------------------------------------------
# libgcc treats a bare-metal ELF target as static-only.  Astia has a real
# dynamic linker, so add the shared libgcc fragments.  That builds
# libgcc_s.so.1 with the version script that exports _Unwind_*, which the C++
# runtime and executables share for unwinding.
# ---------------------------------------------------------------------------
python3 - "$SOURCE/libgcc/config.host" <<'PY'
import pathlib
import sys

path = pathlib.Path(sys.argv[1])
text = path.read_text()
old = ('x86_64-*-elf* | x86_64-*-rtems*)\n'
       '\ttmake_file="$tmake_file i386/t-crtstuff t-crtstuff-pic t-libgcc-pic"\n')
new = ('x86_64-*-elf* | x86_64-*-rtems*)\n'
       '\ttmake_file="$tmake_file i386/t-crtstuff t-crtstuff-pic t-libgcc-pic '
       't-slibgcc t-slibgcc-gld t-slibgcc-elf-ver"\n')
if old not in text:
    raise SystemExit("libgcc config.host: x86_64 elf case not found")
path.write_text(text.replace(old, new, 1))
PY

# ---------------------------------------------------------------------------
# Stage 1: Linux-hosted cross GCC with C, C++ and libstdc++.
# ---------------------------------------------------------------------------
s1=$WORK/stage1
s1_build=$WORK/stage1-build
mkdir -p "$s1_build"
cd "$s1_build"
if [ ! -f Makefile ]; then
log "configuring stage 1"
"$SOURCE/configure" \
    --target="$target" --prefix="$s1" \
    --with-sysroot="$sysroot" --with-build-sysroot="$sysroot" \
    --with-native-system-header-dir=/lib/include \
    --with-as="$as_tool" --with-ld="$ld_tool" \
    --enable-languages=c,c++ --enable-threads=posix \
    --disable-bootstrap --disable-multilib --disable-libssp \
    --disable-libquadmath --disable-libatomic --disable-libgomp \
    --disable-libvtv --disable-libsanitizer --disable-libstdcxx-pch \
    --without-zstd --disable-werror --enable-shared --disable-fixincludes
fi

# libtool's host_os case does not recognise a bare-metal ELF target, so it
# leaves the SONAME and library name patterns empty even with --enable-shared
# and a working dynamic linker.  The target has a real interpreter and
# libc.so, so fill in the Linux conventions in the generated script.  The
# target library is configured during make, not by the top-level configure.
stage1_libtool=$s1_build/$target/libstdc++-v3/libtool
fix_libtool_names() {
    test -f "$stage1_libtool" || return 0
    sed -i \
        -e 's|^version_type=.*|version_type=linux|' \
        -e 's|^need_lib_prefix=.*|need_lib_prefix=no|' \
        -e 's|^need_version=.*|need_version=no|' \
        -e 's|^soname_spec=.*|soname_spec='"'"'${libname}${release}${shared_ext}$major'"'"'|' \
        -e 's|^library_names_spec=.*|library_names_spec='"'"'${libname}${release}${shared_ext}$versuffix ${libname}${release}${shared_ext}$major $libname${shared_ext}'"'"'|' \
        -e 's|^shlibpath_var=.*|shlibpath_var=LD_LIBRARY_PATH|' \
        "$stage1_libtool"
    if ! grep -q "^soname_spec='\${libname}" "$stage1_libtool"; then
        echo "gcc: libtool SONAME pattern was not applied" >&2
        exit 1
    fi
}

log "building stage 1"
make -j"$jobs" all-gcc
make -j"$jobs" all-target-libgcc CFLAGS_FOR_TARGET="-fPIC"
make -j"$jobs" configure-target-libstdc++-v3
fix_libtool_names

# The bare-metal libtool configuration drops the compiler's dependency
# libraries, so the shared C++ runtime would link with undefined libc and
# unwinder symbols.  Link them explicitly.
libstdcxx_src_makefile=$s1_build/$target/libstdc++-v3/src/Makefile
libgcc_link=$(find "$s1_build" -name 'libgcc_s.so.1' -print -quit)
if [ -z "$libgcc_link" ]; then
    libgcc_link=$(find "$s1_build" -name 'libgcc.a' -print -quit)
fi
if [ -z "$libgcc_link" ]; then
    echo "gcc: no libgcc to link into the C++ runtime" >&2
    exit 1
fi
if ! grep -q '^libstdc___la_LIBADD = ' "$libstdcxx_src_makefile"; then
    echo "gcc: libstdc++ LIBADD variable not found" >&2
    exit 1
fi
sed -i "s|^libstdc___la_LIBADD = |libstdc___la_LIBADD = $libgcc_link -lc |" \
    "$libstdcxx_src_makefile"
grep '^libstdc___la_LIBADD' "$libstdcxx_src_makefile" | head -1

make -j"$jobs" all-target-libstdc++-v3 CFLAGS_FOR_TARGET="-fPIC" CXXFLAGS_FOR_TARGET="-fPIC" \
    2>&1 | tee "${TMPDIR:-/tmp}/gcc-libstdcxx-link.log"
make install-gcc install-target-libgcc install-target-libstdc++-v3

s1_gcc=$s1/bin/$target-gcc
s1_gxx=$s1/bin/$target-g++
PATH=$s1/bin:$PATH
export PATH

# A target link must work before the expensive native bootstrap starts.
cat >"$WORK/probe.c" <<'PROBE'
int main(void) { return 0; }
PROBE
if ! "$s1_gcc" -c "$WORK/probe.c" -o "$WORK/probe.o"; then
    echo "gcc: stage-1 compiler cannot assemble a target object" >&2
    exit 1
fi
if ! "$s1_gcc" -o "$WORK/probe" "$WORK/probe.o"; then
    echo "gcc: stage-1 compiler cannot link a target program" >&2
    exit 1
fi

# ---------------------------------------------------------------------------
# GMP, MPFR and MPC for Astia.  These are host libraries for cc1/cc1plus.
# ---------------------------------------------------------------------------
deps=$WORK/deps
mkdir -p "$deps" "$WORK/deps-src"

fetch https://ftp.gnu.org/gnu/gmp/gmp-6.3.0.tar.xz "$WORK/deps-src/gmp.tar.xz"
fetch https://ftp.gnu.org/gnu/mpfr/mpfr-4.2.1.tar.xz "$WORK/deps-src/mpfr.tar.xz"
fetch https://ftp.gnu.org/gnu/mpc/mpc-1.3.1.tar.gz "$WORK/deps-src/mpc.tar.gz"
for name in gmp mpfr mpc; do
    mkdir -p "$WORK/deps-src/$name"
    tar xf "$WORK/deps-src/$name.tar."* -C "$WORK/deps-src/$name" --strip-components=1
done

dep_cflags="-O2 -std=gnu99 -include stdio.h -D_GMP_H_HAVE_FILE=1"
log "building GMP for $target"
mkdir -p "$WORK/gmp-build"
cd "$WORK/gmp-build"
"$WORK/deps-src/gmp/configure" \
    --build="$build_triple" --host="$target" --prefix="$deps" \
    --disable-shared --enable-static --disable-assembly \
    CC="$s1_gcc" AR="$ar_tool" RANLIB="$ranlib_tool" CFLAGS="$dep_cflags"
make -j"$jobs"
make install

log "building MPFR for $target"
mkdir -p "$WORK/mpfr-build"
cd "$WORK/mpfr-build"
"$WORK/deps-src/mpfr/configure" \
    --build="$build_triple" --host="$target" --prefix="$deps" \
    --with-gmp="$deps" --disable-shared --enable-static \
    CC="$s1_gcc" AR="$ar_tool" RANLIB="$ranlib_tool" CFLAGS="$dep_cflags"
make -j"$jobs"
make install

log "building MPC for $target"
mkdir -p "$WORK/mpc-build"
cd "$WORK/mpc-build"
"$WORK/deps-src/mpc/configure" \
    --build="$build_triple" --host="$target" --prefix="$deps" \
    --with-gmp="$deps" --with-mpfr="$deps" --disable-shared --enable-static \
    CC="$s1_gcc" AR="$ar_tool" RANLIB="$ranlib_tool" CFLAGS="$dep_cflags"
make -j"$jobs"
make install

# GMP's installed header guards FILE behind _GMP_H_HAVE_FILE; the configure
# workaround above sets it, and consumers must see the same definition.
python3 - "$deps/include/gmp.h" <<'PY'
import pathlib
import sys

path = pathlib.Path(sys.argv[1])
text = path.read_text()
marker = "#ifndef __GMP_H__\n"
if marker not in text:
    raise SystemExit("gmp.h: __GMP_H__ guard missing")
if "#include <stdio.h>" not in text:
    text = text.replace(marker, marker + "\n#include <stdio.h>\n", 1)
if "#ifndef _GMP_H_HAVE_FILE" not in text:
    text = text.replace("#include <stdio.h>\n",
                        "#include <stdio.h>\n\n"
                        "#ifndef _GMP_H_HAVE_FILE\n"
                        "#define _GMP_H_HAVE_FILE 1\n"
                        "#endif\n", 1)
path.write_text(text)
PY

# ---------------------------------------------------------------------------
# Stage 2: native compiler, host = target = Astia.
# ---------------------------------------------------------------------------
s2=$WORK/stage2
s2_build=$WORK/stage2-build
mkdir -p "$s2_build"
cd "$s2_build"
if [ ! -f Makefile ]; then
log "configuring stage 2"
CC="$s1_gcc" CXX="$s1_gxx" \
CC_FOR_BUILD="$host_cc" CXX_FOR_BUILD="$host_cxx" \
"$SOURCE/configure" \
    --build="$build_triple" --host="$target" --target="$target" \
    --prefix=/ --with-build-sysroot="$sysroot" \
    --with-native-system-header-dir=/lib/include \
    --with-gxx-include-dir=/lib/include/c++/$VERSION \
    --with-build-time-tools="$build_tools" \
    --with-gmp="$deps" --with-mpfr="$deps" --with-mpc="$deps" --without-isl \
    --enable-languages=c,c++ --enable-threads=posix \
    --disable-bootstrap --disable-multilib --disable-libssp \
    --disable-libquadmath --disable-libatomic --disable-libgomp \
    --disable-libvtv --disable-libsanitizer --disable-libstdcxx-pch \
    --without-zstd --disable-werror --enable-shared --disable-fixincludes
fi
log "building stage 2 host tools"
make -j"$jobs" all-gcc \
    LDFLAGS="-static -Wl,-Bstatic -Wl,-Ttext-segment=0x40000000 -no-pie"
make install-gcc DESTDIR="$s2"

# ---------------------------------------------------------------------------
# Assemble the package payload.
# ---------------------------------------------------------------------------
log "staging"
rm -rf "$STAGING"
mkdir -p "$STAGING"
cp -RL "$s2/bin" "$STAGING/bin"
cp -RL "$s2/lib" "$STAGING/lib"
cp -RL "$s2/libexec" "$STAGING/libexec"
[ -d "$s2/include" ] && cp -RL "$s2/include" "$STAGING/lib/"
[ -d "$s2/share" ] && cp -RL "$s2/share" "$STAGING/share"

gcc_version_dir=$STAGING/lib/gcc/$target/$VERSION
mkdir -p "$gcc_version_dir" "$STAGING/$target/lib" "$STAGING/lib/include"

cp "$s1/lib/gcc/$target/$VERSION/libgcc.a" "$gcc_version_dir/libgcc.a"
for extra in libgcc_eh.a libgcov.a; do
    if [ -f "$s1/lib/gcc/$target/$VERSION/$extra" ]; then
        cp "$s1/lib/gcc/$target/$VERSION/$extra" "$gcc_version_dir/$extra"
    fi
done
cp "$s1/$target/lib/libstdc++.a" "$STAGING/$target/lib/libstdc++.a"

# Shared C++ runtime.  The driver links -lstdc++ dynamically when the DSO is
# present; the interpreter resolves the SONAME from /lib at run time.
shared_stdcpp=$(find "$s1/$target/lib" -maxdepth 1 -name 'libstdc++.so.6.*' -print -quit)
if [ -z "$shared_stdcpp" ]; then
    echo "gcc: shared libstdc++ was not built" >&2
    exit 1
fi
cp -L "$shared_stdcpp" "$STAGING/lib/libstdc++.so.6"
cp -L "$s1/$target/lib/libstdc++.so" "$STAGING/$target/lib/libstdc++.so"

shared_libgcc=$(find "$s1" -name 'libgcc_s.so.1' -print -quit)
if [ -n "$shared_libgcc" ]; then
    cp -L "$shared_libgcc" "$STAGING/lib/libgcc_s.so.1"
    cp -L "$(dirname "$shared_libgcc")/libgcc_s.so" "$STAGING/$target/lib/libgcc_s.so"
fi

# The Astia ld rejects an archive whose BFD symbol table grows past roughly
# half a megabyte in this configuration.  Split libstdc++ into parts whose
# tables stay well below that and name the aggregate with a GROUP script.
python3 - "$STAGING/$target/lib/libstdc++.a" "$STAGING/$target/lib" "$target" <<'PYSPLIT'
import pathlib
import subprocess
import sys

archive = pathlib.Path(sys.argv[1])
directory = pathlib.Path(sys.argv[2])
target = sys.argv[3]
work = directory / ".libstdc++-split"
work.mkdir(exist_ok=True)
members = subprocess.run(["ar", "t", str(archive)], check=True, text=True,
                         stdout=subprocess.PIPE).stdout.split()

for member in members:
    subprocess.run(["ar", "p", str(archive), member], check=True,
                   stdout=(work / member).open("wb"))

def symbol_bytes(member):
    out = subprocess.run(["nm", "--defined-only", "--extern-only", str(member)],
                         check=True, text=True, stdout=subprocess.PIPE).stdout
    names = [line.split()[-1] for line in out.splitlines() if len(line.split()) >= 3]
    return 4 * len(names) + sum(len(name) + 1 for name in names)

limit = 350000
parts = []
current = []
current_bytes = 0
for member in members:
    size = symbol_bytes(work / member)
    if current and current_bytes + size > limit:
        parts.append(current)
        current = []
        current_bytes = 0
    current.append(member)
    current_bytes += size
if current:
    parts.append(current)

part_names = []
for index, part in enumerate(parts, 1):
    name = f"libstdc++_{index}.a"
    subprocess.run(["ar", "rcs", str(directory / name)] +
                   [str(work / member) for member in part], check=True)
    part_names.append(name)

archive.write_text("GROUP ( " + " ".join(part_names) + " )\n")
for member in members:
    (work / member).unlink()
work.rmdir()
PYSPLIT
cp -RL "$s1/$target/include/c++" "$STAGING/lib/include/c++"

# PIC crt objects: the stock target build only emits crtbegin.o/crtend.o,
# which carry absolute relocations and cannot be linked into a PIE.
if [ -d "$s1_build/$target/libgcc" ]; then
    picflags="-O2 -g0 -DIN_GCC -DCROSS_DIRECTORY_STRUCTURE -fPIC \
        -finhibit-size-directive -fno-inline -fno-exceptions \
        -fno-zero-initialized-in-bss -fno-toplevel-reorder -fno-tree-vectorize \
        -fbuilding-libgcc -fno-stack-protector -fno-omit-frame-pointer \
        -fno-asynchronous-unwind-tables -Wa,--noexecstack \
        -I. -I../../gcc -I$SOURCE/libgcc -I$SOURCE/gcc -I$SOURCE/include"
    cd "$s1_build/$target/libgcc"
    "$s1_gcc" $picflags -c "$SOURCE/libgcc/crtstuff.c" -DCRT_BEGIN \
        -o "$gcc_version_dir/crtbegin.o"
    "$s1_gcc" $picflags -c "$SOURCE/libgcc/crtstuff.c" -DCRT_END \
        -o "$gcc_version_dir/crtend.o"
elif [ -f "$s1/lib/gcc/$target/$VERSION/crtbegin.o" ]; then
    cp "$s1/lib/gcc/$target/$VERSION/crtbegin.o" "$gcc_version_dir/crtbegin.o"
    cp "$s1/lib/gcc/$target/$VERSION/crtend.o" "$gcc_version_dir/crtend.o"
fi

# Astia defaults: position-independent executables with the Astia interpreter.
cp "$recipe_dir/specs" "$gcc_version_dir/specs"
cp "$recipe_dir/specs" "$STAGING/libexec/gcc/$target/$VERSION/specs"

# LTO is outside the supported package surface, and the LTO binaries and the
# duplicated driver names would push the payload over the repository's
# decompressed-stream limit.  The compiler and its C/C++ front ends stay.
rm -f "$STAGING/bin/lto-dump" "$STAGING/bin/c++" \
      "$STAGING/bin/$target-c++" "$STAGING/bin/$target-gcc-$VERSION" \
      "$STAGING/libexec/gcc/$target/$VERSION/lto1" \
      "$STAGING/libexec/gcc/$target/$VERSION/lto-wrapper"
rm -rf "$STAGING/lib/gcc/$target/$VERSION/plugin"

# The host tools are static and self-contained; stripping removes the symbol
# tables the compiler does not need at run time.
find "$STAGING/bin" "$STAGING/libexec" -type f -perm -u+x -exec strip --strip-unneeded {} + 2>/dev/null || true

log "staged $(du -sh "$STAGING" | cut -f1)"
