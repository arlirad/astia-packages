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
arch=${ASTIA_ARCH:-x86_64}
target_configure_flags=
target_code_flags=
case "$arch" in
    x86_64)
        target=${ASTIA_TARGET:-x86_64-unknown-elf}
        target_tool_prefix=
        image_base=0x40000000
        image_base_flag="-Wl,-Ttext-segment=$image_base"
        ;;
    aarch64)
        target=${ASTIA_TARGET:-aarch64-unknown-elf}
        target_tool_prefix=aarch64-linux-gnu-
        image_base=0x50000000
        image_base_flag="-Wl,-Ttext-segment=$image_base"
        ;;
    armv7)
        # Bare-metal ARM EABI: the Astia libc is the only C library.  The
        # host-runnable ARM binutils (arm-none-eabi) assemble and link for
        # the same armelf emulation the Astia binutils package uses;
        # aapcs-linux keeps 32-bit enums, matching the libc build.
        target=${ASTIA_TARGET:-armv7-unknown-eabi}
        target_tool_prefix=arm-none-eabi-
        image_base=0x00010000
        image_base_flag="-Wl,--image-base=$image_base"
        target_configure_flags="--with-arch=armv7-a --with-mode=arm --with-float=soft --with-abi=aapcs-linux"
        # Astia has static TLS only: no dynamic TLS resolver in libc.
        target_code_flags="-ftls-model=initial-exec"
        ;;
    i686)
        # 32-bit x86 ELF: the host x86 binutils assemble and link the same
        # i386 ELF machine as the Astia binutils package.  The bare i386 ELF
        # target has no assembler or linker spec of its own, so the source
        # patch below selects gas's 32-bit mode and the wrapper selects ld's
        # elf_i386 emulation.
        target=${ASTIA_TARGET:-i686-unknown-elf}
        target_tool_prefix=
        image_base=0x08048000
        image_base_flag="-Wl,-Ttext-segment=$image_base"
        # Astia has static TLS only: no dynamic TLS resolver in libc.
        target_code_flags="-ftls-model=initial-exec"
        ;;
    *) echo "gcc: unknown ASTIA_ARCH '$arch'" >&2; exit 1 ;;
esac
# The compiler version used for the installed paths; the package version
# may differ after a repack.
gcc_version=16.2.0
host_cc=${CC_FOR_BUILD:-cc}
host_cxx=${CXX_FOR_BUILD:-c++}
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}
build_triple=$($host_cc -dumpmachine)

as_tool=$(command -v "${target_tool_prefix}as")
ld_tool=$(command -v "${target_tool_prefix}ld")
ar_tool=$(command -v "${target_tool_prefix}ar")
ranlib_tool=$(command -v "${target_tool_prefix}ranlib")

# The host ld is multi-target but defaults to the elf_x86_64 emulation.  The
# bare i386 ELF target defines no LINK_SPEC, and i386elf.h is shared with
# x86_64-elf (which relies on that default), so the 32-bit emulation comes
# from a wrapper in the i686 build instead of a target header.
if [ "$arch" = i686 ]; then
    mkdir -p "$WORK/build-tools"
    ld_emulation=$WORK/build-tools/ld-i686
    printf '#!/bin/sh\nexec "%s" -m elf_i386 "$@"\n' "$ld_tool" > "$ld_emulation"
    chmod +x "$ld_emulation"
    ld_tool=$ld_emulation
fi

# Build-time target tools: on x86_64 the target is the same ELF machine as the
# build host, so the host binutils serve directly; on AArch64 the host
# aarch64-linux-gnu tools do.  GCC's target libraries invoke the tools by
# their target-prefixed names, so expose them under those names as well.
build_tools=$WORK/build-tools
mkdir -p "$build_tools" "$WORK/target-bin"
ln -sf "$as_tool" "$build_tools/as"
ln -sf "$ld_tool" "$build_tools/ld"
ln -sf "$ar_tool" "$build_tools/ar"
ln -sf "$ranlib_tool" "$build_tools/ranlib"
for tool in as ld ar ranlib nm strip objcopy objdump readelf; do
    tool_path=$(command -v "${target_tool_prefix}$tool" || true)
    if [ "$tool" = ld ]; then
        tool_path=$ld_tool
    fi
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
# libstdc++ refuses a bare-metal target in its generated configure.  The
# generic ELF/EABI files are exactly what these targets need, so accept them.
# ---------------------------------------------------------------------------
python3 - "$SOURCE/libstdc++-v3/configure" <<'PY'
import pathlib
import sys

path = pathlib.Path(sys.argv[1])
text = path.read_text()
extra = ""
if "  *-*-elf*)\n" not in text:
    extra += ("  *-*-elf*)\n"
              "    # Bare-metal ELF uses the generic OS files.\n"
              "    ;;\n")
if "  *-*-eabi*)\n" not in text:
    extra += ("  *-*-eabi*)\n"
              "    # Bare-metal ARM EABI uses the generic OS files.\n"
              "    ;;\n")
if extra:
    anchor = "    ;;\n  *)\n    as_fn_error $? \"No support for this host/target combination.\" \"$LINENO\" 5\n"
    if anchor not in text:
        raise SystemExit("libstdc++ configure: target case anchor not found")
    insertion = ("    ;;\n" + extra +
                 "  *)\n    as_fn_error $? \"No support for this host/target combination.\" \"$LINENO\" 5\n")
    text = text.replace(anchor, insertion, 1)
path.write_text(text)
PY

# ---------------------------------------------------------------------------
# The generic ELF target still uses the legacy .ctors/.dtors tables, which
# Astia's runtime never walks.  Use .init_array/.fini_array instead: crtbegin
# then registers the executable's .eh_frame before main, which C++ exception
# unwinding needs.
# ---------------------------------------------------------------------------
python3 - "$SOURCE/gcc/config/elfos.h" <<'PY'
import pathlib
import sys

path = pathlib.Path(sys.argv[1])
text = path.read_text()
marker = '#define FINI_SECTION_ASM_OP\t"\\t.section\\t.fini"\n'
addition = marker + '''
/* Astia runs .init_array/.fini_array from its crt0.  */
#define HAVE_INITFINI_ARRAY_SUPPORT 1
#include "initfini-array.h"
'''
if 'HAVE_INITFINI_ARRAY_SUPPORT 1' not in text:
    if marker not in text:
        raise SystemExit("elfos.h: FINI_SECTION_ASM_OP marker not found")
    text = text.replace(marker, addition, 1)
    path.write_text(text)
PY

# ---------------------------------------------------------------------------
# aarch64.h advertises the local_cpu_detect spec whenever the compiler is
# built on an AArch64 host, but the driver that defines it is Linux-only and
# is not part of the AArch64 ELF build.  -march=native detection is
# meaningless on Astia, so keep the spec to Linux hosts.
# ---------------------------------------------------------------------------
if [ "$arch" = aarch64 ]; then
python3 - "$SOURCE/gcc/config/aarch64/aarch64.h" <<'PY'
import pathlib
import sys

path = pathlib.Path(sys.argv[1])
text = path.read_text()
old = ("#if defined(__aarch64__)\n"
       "extern const char *host_detect_local_cpu (int argc, const char **argv);\n"
       "#define HAVE_LOCAL_CPU_DETECT\n")
new = ("#if defined(__aarch64__) && defined(__linux__)\n"
       "extern const char *host_detect_local_cpu (int argc, const char **argv);\n"
       "#define HAVE_LOCAL_CPU_DETECT\n")
if old not in text:
    raise SystemExit("aarch64.h: local_cpu_detect guard not found")
path.write_text(text.replace(old, new, 1))
PY
fi

# ---------------------------------------------------------------------------
# The same for arm.h: -mcpu=native is advertised on any ARM host, but
# driver-arm.cc reads /proc/cpuinfo and is only linked into Linux-hosted
# compilers.  Astia has no /proc, so keep the spec to Linux hosts.
# ---------------------------------------------------------------------------
if [ "$arch" = armv7 ]; then
python3 - "$SOURCE/gcc/config/arm/arm.h" <<'PY'
import pathlib
import sys

path = pathlib.Path(sys.argv[1])
text = path.read_text()
old = ("/* -mcpu=native handling only makes sense with compiler running on\n"
       "   an ARM chip.  */\n"
       "#if defined(__arm__)\n"
       "extern const char *host_detect_local_cpu (int argc, const char **argv);\n"
       "#define HAVE_LOCAL_CPU_DETECT\n")
new = ("/* -mcpu=native handling only makes sense with compiler running on\n"
       "   an ARM chip.  The driver behind it is Linux-only, so keep the\n"
       "   spec to Linux hosts.  */\n"
       "#if defined(__arm__) && defined(__linux__)\n"
       "extern const char *host_detect_local_cpu (int argc, const char **argv);\n"
       "#define HAVE_LOCAL_CPU_DETECT\n")
if old not in text:
    if "#if defined(__arm__) && defined(__linux__)" in text:
        raise SystemExit(0)
    raise SystemExit("arm.h: local_cpu_detect guard not found")
path.write_text(text.replace(old, new, 1))
PY
fi

# ---------------------------------------------------------------------------
# The bare i386 ELF target has no assembler spec, so on an x86-64 build host
# gas defaults to 64-bit mode, where even the i686 function prologue
# (pushl %ebp) does not assemble.  It also inherits GCC's LP64 defaults for
# size_t and ptrdiff_t, while the Astia libc (clang i686-linux-gnu) uses the
# i686 SysV ABI: size_t is unsigned int and ptrdiff_t is int.  The mismatch
# gives the C++ runtime operator new(unsigned long), which no i686 caller
# uses.  ASM_SPEC, SIZE_TYPE and PTRDIFF_TYPE are redefined by x86-64.h, so
# this stays harmless for the x86_64-elf target that shares the header;
# LINK_SPEC is not (the ld wrapper above covers the i686 link emulation).
# ---------------------------------------------------------------------------
if [ "$arch" = i686 ]; then
python3 - "$SOURCE/gcc/config/i386/i386elf.h" <<'PY'
import pathlib
import sys

path = pathlib.Path(sys.argv[1])
text = path.read_text()
marker = '#define ENDFILE_SPEC "crtend.o%s"\n'
addition = ('#define ASM_SPEC "--32"\n'
            '\n'
            '/* The i686 SysV ABI, matching the Astia libc.  */\n'
            '#define SIZE_TYPE "unsigned int"\n'
            '#define PTRDIFF_TYPE "int"\n'
            '\n' + marker)
if '#define ASM_SPEC "--32"' not in text:
    if marker not in text:
        raise SystemExit("i386elf.h: ENDFILE_SPEC marker not found")
    text = text.replace(marker, addition, 1)
    path.write_text(text)
PY
fi

# ---------------------------------------------------------------------------
# libgcc treats a bare-metal ELF target as static-only.  Astia has a real
# dynamic linker, so add the shared libgcc fragments: libgcc_s.so.1 with the
# version script that exports _Unwind_*, shared by the C++ runtime and every
# executable, so both see one unwinder and one FDE registry.
# ---------------------------------------------------------------------------
python3 - "$SOURCE/libgcc/config.host" "$arch" <<'PY'
import pathlib
import sys

path = pathlib.Path(sys.argv[1])
arch = sys.argv[2]
text = path.read_text()
if arch == "aarch64":
    old = ('aarch64*-*-elf | aarch64*-*-rtems*)\n'
           '\textra_parts="$extra_parts crtbegin.o crtend.o crti.o crtn.o"\n'
           '\textra_parts="$extra_parts crtfastmath.o"\n'
           '\ttmake_file="${tmake_file} ${cpu_type}/t-aarch64"\n'
           '\ttmake_file="${tmake_file} ${cpu_type}/t-lse t-slibgcc-libgcc"\n')
    new = ('aarch64*-*-elf | aarch64*-*-rtems*)\n'
           '\textra_parts="$extra_parts crtbegin.o crtend.o crti.o crtn.o"\n'
           '\textra_parts="$extra_parts crtbeginS.o crtendS.o"\n'
           '\textra_parts="$extra_parts crtfastmath.o"\n'
           '\ttmake_file="${tmake_file} ${cpu_type}/t-aarch64"\n'
           '\ttmake_file="${tmake_file} ${cpu_type}/t-lse '
           't-slibgcc t-slibgcc-gld t-slibgcc-elf-ver"\n')
elif arch == "armv7":
    # The EABI target builds the ARM unwinder but no shared libgcc.  Add the
    # ELF shared fragments *before* arm/t-bpabi: t-slibgcc-elf-ver assigns
    # SHLIB_MAPFILES while t-bpabi appends the ARM unwinder symbols to it.
    # Also build the PIC crt pieces the C++ runtime links with.
    if "t-slibgcc-elf-ver arm/t-bpabi" not in text:
        old = ('\t  tmake_file="${tmake_file} arm/t-bpabi arm/t-sync t-crtfm"\n'
               '\t  extra_parts="crtbegin.o crtend.o crti.o crtn.o"\n')
        new = ('\t  tmake_file="${tmake_file} t-slibgcc t-slibgcc-gld '
               't-slibgcc-elf-ver arm/t-bpabi arm/t-sync t-crtfm t-crtstuff-pic"\n'
               '\t  extra_parts="crtbegin.o crtend.o crti.o crtn.o crtbeginS.o crtendS.o"\n')
        if old not in text:
            raise SystemExit("libgcc config.host: armv7 eabi case not found")
        path.write_text(text.replace(old, new, 1))
elif arch == "i686":
    # The i386 ELF target builds libgcc but no shared libgcc.  Add the ELF
    # shared fragments and the PIC crt pieces the C++ runtime links with.
    old = ('i[34567]86-*-elf*)\n'
           '\ttmake_file="$tmake_file i386/t-crtstuff t-crtstuff-pic t-libgcc-pic"\n')
    new = ('i[34567]86-*-elf*)\n'
           '\ttmake_file="$tmake_file i386/t-crtstuff t-crtstuff-pic t-libgcc-pic '
           't-slibgcc t-slibgcc-gld t-slibgcc-elf-ver"\n'
           '\textra_parts="crtbegin.o crtend.o crtbeginS.o crtendS.o"\n')
    if old not in text:
        raise SystemExit("libgcc config.host: i686 elf case not found")
    path.write_text(text.replace(old, new, 1))
else:
    old = ('x86_64-*-elf* | x86_64-*-rtems*)\n'
           '\ttmake_file="$tmake_file i386/t-crtstuff t-crtstuff-pic t-libgcc-pic"\n')
    new = ('x86_64-*-elf* | x86_64-*-rtems*)\n'
           '\ttmake_file="$tmake_file i386/t-crtstuff t-crtstuff-pic t-libgcc-pic '
           't-slibgcc t-slibgcc-gld t-slibgcc-elf-ver"\n'
           '\textra_parts="crtbegin.o crtend.o crtbeginS.o crtendS.o"\n')
    if old not in text:
        raise SystemExit(f"libgcc config.host: {arch} elf case not found")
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
    --without-zstd --disable-werror --enable-shared --disable-fixincludes \
    $target_configure_flags
fi

log "building stage 1"
make -j"$jobs" all-gcc
make -j"$jobs" all-target-libgcc CFLAGS_FOR_TARGET="-fPIC"

# libstdc++'s libtool refuses to link a shared library for this target.  Keep
# its build static (the archive is enough) and link the DSO ourselves below
# with crtbeginS/crtendS and the shared unwinder.
make -j"$jobs" configure-target-libstdc++-v3
stage1_libtool=$s1_build/$target/libstdc++-v3/libtool
sed -i 's/^build_libtool_libs=yes/build_libtool_libs=no/' "$stage1_libtool"
if ! grep -q '^build_libtool_libs=no' "$stage1_libtool"; then
    echo "gcc: could not force the static libstdc++ build" >&2
    exit 1
fi
make -j"$jobs" all-target-libstdc++-v3 CFLAGS_FOR_TARGET="-fPIC" \
    CXXFLAGS_FOR_TARGET="-fPIC $target_code_flags"
make install-gcc install-target-libgcc install-target-libstdc++-v3

# With --enable-shared the unwinder lives in libgcc_eh.a and libgcc.a has no
# _Unwind_*; fold it back in so static links and the stage-2 host tools work.
installed_gcc_dir=$s1/lib/gcc/$target/$gcc_version
if [ -f "$installed_gcc_dir/libgcc_eh.a" ]; then
    eh_dir=$WORK/libgcc-eh
    rm -rf "$eh_dir"
    mkdir -p "$eh_dir"
    (cd "$eh_dir" && ar x "$installed_gcc_dir/libgcc_eh.a")
    ar rs "$installed_gcc_dir/libgcc.a" "$eh_dir"/*.o
    ranlib "$installed_gcc_dir/libgcc.a"
fi

s1_gcc=$s1/bin/$target-gcc
s1_gxx=$s1/bin/$target-g++

# Export only the libstdc++ ABI.  The Astia linker's symbol table has a fixed
# budget, and an unversioned link exports every internal template; the ABI
# map keeps the dynamic symbol table at roughly half and stays plain.
cpp_include=$s1/$target/include/c++/$gcc_version
symbols_map=$WORK/libstdc++.map
grep -vE '^[[:space:]]*#(#| |$)' "$SOURCE/libstdc++-v3/config/abi/pre/gnu.ver" |
    cpp -P -I "$cpp_include/$target" -I "$cpp_include" \
        -include "$cpp_include/$target/bits/c++config.h" - > "$symbols_map"

libgcc_dir=$s1_build/$target/libgcc
crtbegin_s=$(find "$s1_build" -name 'crtbeginS.o' -print -quit)
crtend_s=$(find "$s1_build" -name 'crtendS.o' -print -quit)
for file in "$crtbegin_s" "$crtend_s"; do
    if [ ! -f "$file" ]; then
        echo "gcc: missing $file for the shared C++ runtime" >&2
        exit 1
    fi
done

# The libgcc driver adds the LTO plugin and a few flags that make the
# version script drop every exported symbol on this target, so link
# libgcc_s.so.1 directly from the same objects and map.
libgcc_shared=$WORK/libgcc_s.so.1
libgcc_objects=$(make -s -C "$libgcc_dir" \
    --eval='print-objs: ; @echo $(libgcc-s-objects)' print-objs |
    tr ' ' '\n' | awk '!seen[$0]++' | tr '\n' ' ')
[ -n "$libgcc_objects" ] || {
    echo "gcc: no shared libgcc objects" >&2
    exit 1
}
(cd "$libgcc_dir" && sh -c "\"$ld_tool\" -shared -soname libgcc_s.so.1 \
    -o \"$libgcc_shared\" \"$crtbegin_s\" --version-script=libgcc.map \
    $libgcc_objects libgcc.a -lc --sysroot=\"$sysroot\" \
    -L\"$sysroot/lib\" \"$crtend_s\"")
if ! nm -D "$libgcc_shared" | grep -q '_Unwind_RaiseException'; then
    echo "gcc: shared libgcc does not export the unwinder" >&2
    exit 1
fi

# install-target-libgcc installed the driver-built library, whose version
# script dropped the unwinder exports.  Replace it so the stage-2 host tools
# link against the working one.
cp "$libgcc_shared" "$s1/$target/lib/libgcc_s.so.1"
cp "$libgcc_shared" "$s1/$target/lib/libgcc_s.so"

shared_stdcpp=$WORK/libstdc++.so.6
shared_extra=
[ -f "$sysroot/lib/libm.so" ] && shared_extra="$sysroot/lib/libm.so"
"$ld_tool" -shared -soname libstdc++.so.6 -o "$shared_stdcpp" \
    "$crtbegin_s" \
    --whole-archive "$s1/$target/lib/libstdc++.a" --no-whole-archive \
    "$libgcc_shared" \
    "$sysroot/lib/libc.so" $shared_extra \
    --version-script="$symbols_map" \
    "$crtend_s"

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
    --with-gxx-include-dir=/lib/include/c++/$gcc_version \
    --with-build-time-tools="$build_tools" \
    --with-gmp="$deps" --with-mpfr="$deps" --with-mpc="$deps" --without-isl \
    --enable-languages=c,c++ --enable-threads=posix \
    --disable-bootstrap --disable-multilib --disable-libssp \
    --disable-libquadmath --disable-libatomic --disable-libgomp \
    --disable-libvtv --disable-libsanitizer --disable-libstdcxx-pch \
    --without-zstd --disable-werror --enable-shared --disable-fixincludes \
    $target_configure_flags
fi
log "building stage 2 host tools"
make -j"$jobs" all-gcc \
    LDFLAGS="-static -Wl,-Bstatic $image_base_flag -no-pie"
make install-gcc DESTDIR="$s2"

# ---------------------------------------------------------------------------
# Assemble the package payload.
# ---------------------------------------------------------------------------
log "staging"
rm -rf "$STAGING"
mkdir -p "$STAGING"
cp -RL "$s2/bin" "$STAGING/bin"
cp -RL "$s2/lib" "$STAGING/lib"
[ -d "$s2/libexec" ] && cp -RL "$s2/libexec" "$STAGING/libexec"
[ -d "$s2/include" ] && cp -RL "$s2/include" "$STAGING/lib/"

gcc_version_dir=$STAGING/lib/gcc/$target/$gcc_version
mkdir -p "$gcc_version_dir" "$STAGING/lib/include"

cp "$s1/lib/gcc/$target/$gcc_version/libgcc.a" "$gcc_version_dir/libgcc.a"
for extra in libgcc_eh.a libgcov.a; do
    if [ -f "$s1/lib/gcc/$target/$gcc_version/$extra" ]; then
        cp "$s1/lib/gcc/$target/$gcc_version/$extra" "$gcc_version_dir/$extra"
    fi
done

# The target libraries live beside the compiler instead of a top-level
# /x86_64-unknown-elf tree; the driver already searches this directory.
cp "$s1/$target/lib/libstdc++.a" "$gcc_version_dir/libstdc++.a"

# Link-time names only.  The runtime copies in /lib belong to the libstdc++
# package (this package depends on it), so installing gcc and libstdc++
# together never collides on the same files.
cp "$shared_stdcpp" "$gcc_version_dir/libstdc++.so"
cp "$libgcc_shared" "$gcc_version_dir/libgcc_s.so"

# The Astia ld rejects an archive whose BFD symbol table grows past roughly
# half a megabyte in this configuration.  Split libstdc++ into parts whose
# tables stay well below that and name the aggregate with a GROUP script.
python3 - "$gcc_version_dir/libstdc++.a" "$gcc_version_dir" "$target" <<'PYSPLIT'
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
elif [ -f "$s1/lib/gcc/$target/$gcc_version/crtbegin.o" ]; then
    cp "$s1/lib/gcc/$target/$gcc_version/crtbegin.o" "$gcc_version_dir/crtbegin.o"
    cp "$s1/lib/gcc/$target/$gcc_version/crtend.o" "$gcc_version_dir/crtend.o"
fi

# Astia defaults: position-independent executables with the Astia interpreter.
if [ -n "$target_code_flags" ]; then
    sed "s/^\(\*self_spec:.*\)$/\1 $target_code_flags/" \
        "$recipe_dir/specs" > "$gcc_version_dir/specs"
else
    cp "$recipe_dir/specs" "$gcc_version_dir/specs"
fi

# LTO is outside the supported package surface, and the LTO binaries and the
# duplicated driver names would push the payload over the repository's
# decompressed-stream limit.  The compiler and its C/C++ front ends stay.
rm -f "$STAGING/bin/lto-dump" "$STAGING/bin/c++" \
      "$STAGING/bin/$target-c++" "$STAGING/bin/$target-gcc-$gcc_version" \
      "$STAGING/libexec/gcc/$target/$gcc_version/lto1" \
      "$STAGING/libexec/gcc/$target/$gcc_version/lto-wrapper"
rm -rf "$STAGING/lib/gcc/$target/$gcc_version/plugin"

# The host tools are static and self-contained; stripping removes the symbol
# tables the compiler does not need at run time.
find "$STAGING/bin" "$STAGING/libexec" -type f -perm -u+x \
    -exec "${target_tool_prefix}strip" --strip-unneeded {} + 2>/dev/null || true

log "staged $(du -sh "$STAGING" | cut -f1)"
