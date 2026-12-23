#!/bin/sh
# Cross-build CMake 3.13.5 for Astia.
#
# The host clang targets x86_64-unknown-elf against the Astia sysroot that the
# build-time packages provide (libc, gcc for libstdc++, binutils).  The result
# is a fully static binary: libc and libstdc++ are linked in, so the package
# needs no runtime dependencies.
#
# CMake's bundled libuv normally uses the Linux syscall layer.  Astia has no
# epoll/inotify syscalls, so the recipe compiles libuv's portable poll backend
# instead and stubs the networking entry points CMake never calls.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

recipe_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
clang=${CLANG:-clang}
arch=${ASTIA_ARCH:-x86_64}
case "$arch" in
    x86_64)
        target=${ASTIA_TARGET:-x86_64-unknown-elf}
        arch_flags=-mno-red-zone
        builtins_glob=libclang_rt.builtins-x86_64.a
        link_flags=
        processor=x86_64
        base_flag=-Wl,-Ttext-segment=0x40000000
        ;;
    aarch64)
        target=${ASTIA_TARGET:-aarch64-unknown-elf}
        arch_flags="-mno-outline-atomics -mstrict-align"
        builtins_glob=libclang_rt.builtins-aarch64.a
        link_flags=-fuse-ld=lld
        processor=aarch64
        base_flag=-Wl,--image-base=0x50000000
        ;;
    armv7)
        target=${ASTIA_TARGET:-armv7-linux-gnueabihf}
        arch_flags="-march=armv7-a -marm -mfloat-abi=soft -ftls-model=initial-exec -U__linux__ -U__linux"
        builtins_glob=libclang_rt.builtins-arm.a
        link_flags=-fuse-ld=lld
        processor=armv7
        base_flag=-Wl,--image-base=0x00010000
        ;;
    i686)
        target=${ASTIA_TARGET:-i686-linux-gnu}
        arch_flags="-mstackrealign -ftls-model=initial-exec -U__linux__ -U__linux"
        builtins_glob=libclang_rt.builtins-i386.a
        link_flags=-fuse-ld=lld
        processor=i686
        base_flag=-Wl,--image-base=0x08048000
        ;;
    riscv64)
        # Astia riscv64 user space is the high canonical half of Sv39, so
        # the medany code model and an explicit image base are required.
        target=${ASTIA_TARGET:-riscv64-unknown-elf}
        arch_flags="-march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0 -ftls-model=initial-exec"
        builtins_glob=libclang_rt.builtins-riscv64.a
        link_flags="-fuse-ld=lld -Wl,--allow-shlib-undefined"
        processor=riscv64
        base_flag="-Wl,-no-pie -Wl,--image-base=0xFFFFFFC000000000"
        drop_libs="-ldl|-lrt|-lpthread|-lm"
        ;;
    *) echo "cmake: unknown ASTIA_ARCH '$arch'" >&2; exit 1 ;;
esac
# Libraries the wrapper drops: the Astia libc carries them, and the
# riscv64 libm stub is soft-float, which cannot join an lp64d link.
: "${drop_libs:=-ldl|-lrt|-lpthread}"
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}
build=$WORK/build
out=$WORK/out

log() { echo "cmake: $*"; }

sysroot=$PREFIX
resource_dir=$("$clang" --target="$target" -print-resource-dir)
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
[ -d "$gcc_include" ] || { echo "libstdc++ headers missing under $sysroot" >&2; exit 1; }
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
for path in "$libstdcxx" "$libgcc" "$crt0" "$libc"; do
    [ -f "$path" ] || { echo "runtime input missing: $path" >&2; exit 1; }
done

compat=$WORK/compat
rm -rf "$compat"
mkdir -p "$compat"
cp -R "$recipe_dir/compat/include" "$compat/include"
cp "$recipe_dir/compat/clang-builtins.h" "$compat/clang-builtins.h"
cp "$recipe_dir/compat/shim.c" "$compat/shim.c"

# ---------------------------------------------------------------------------
# CMake source patches: a poll-backed libuv and an Astia platform header.
# ---------------------------------------------------------------------------
python3 - "$SOURCE" "$recipe_dir" <<'PY'
import pathlib
import sys

source = pathlib.Path(sys.argv[1])
recipe = pathlib.Path(sys.argv[2])
cmlibuv = source / "Utilities/cmlibuv"

uv_unix = cmlibuv / "include/uv-unix.h"
text = uv_unix.read_text()
anchor = '''#ifdef CMAKE_BOOTSTRAP
# include "uv-posix.h"
#elif defined(__linux__)'''
patch = '''#if defined(__astia__)
# include "uv-posix.h"
#elif defined(CMAKE_BOOTSTRAP)
# include "uv-posix.h"
#elif defined(__linux__)'''
if anchor in text:
    text = text.replace(anchor, patch, 1)
elif '#if defined(__astia__)' not in text:
    raise SystemExit("uv-unix.h anchor not found")
uv_unix.write_text(text)

cmake_lists = cmlibuv / "CMakeLists.txt"
text = cmake_lists.read_text()
if "ASTIA_PORT" not in text:
    anchor = 'if(CMAKE_SYSTEM_NAME STREQUAL "Linux")\n  list(APPEND uv_libraries dl rt)'
    if anchor not in text:
        raise SystemExit("cmlibuv/CMakeLists.txt anchor not found")
    branch = '''if(ASTIA_PORT)
  # The generic UNIX list pulls in the networking, resolver, dynamic loader
  # and tty entry points; Astia only needs the poll-driven loop, files,
  # pipes, processes and threads.
  list(REMOVE_ITEM uv_sources
    src/unix/dl.c
    src/unix/getaddrinfo.c
    src/unix/getnameinfo.c
    src/unix/tcp.c
    src/unix/tty.c
    src/unix/udp.c
    )
  list(APPEND uv_headers
    include/uv-posix.h
    )
  list(APPEND uv_sources
    src/unix/astia.c
    src/unix/async.c
    src/unix/core.c
    src/unix/fs.c
    src/unix/loop.c
    src/unix/loop-watcher.c
    src/unix/no-fsevents.c
    src/unix/no-proctitle.c
    src/unix/pipe.c
    src/unix/poll.c
    src/unix/posix-hrtime.c
    src/unix/posix-poll.c
    src/unix/process.c
    src/unix/signal.c
    src/unix/stream.c
    src/unix/thread.c
    src/unix/timer.c
    )
elseif(CMAKE_SYSTEM_NAME STREQUAL "Linux")
  list(APPEND uv_libraries dl rt)'''
    text = text.replace(anchor, branch, 1)
cmake_lists.write_text(text)

# The bundled curl probes the socket call signatures against fixed lists of
# candidate types.  Astia declares recv/send with an unsigned long length,
# which is not in the list (size_t is unsigned int on 32-bit targets), so the
# probe never finds a match and leaves the RECV_/SEND_TYPE macros undefined.
other_tests = source / "Utilities/cmcurl/CMake/OtherTests.cmake"
text = other_tests.read_text()
for kind in ("recv", "send"):
    old = f'foreach({kind}_arg3 "int" "size_t" "socklen_t" "unsigned int")'
    new = (f'foreach({kind}_arg3 "int" "size_t" "socklen_t" '
           f'"unsigned int" "unsigned long")')
    if old in text:
        text = text.replace(old, new, 1)
other_tests.write_text(text)

(cmlibuv / "src/unix/astia.c").write_text((recipe / "libuv/astia.c").read_text())
print("cmake: libuv patched")
PY

# ---------------------------------------------------------------------------
# Compiler wrappers
# ---------------------------------------------------------------------------
common_includes="-isystem $compat/include -isystem $resource_dir/include"
c_includes="-isystem $sysroot/lib/include"
cxx_includes="-isystem $gcc_include -isystem $gcc_include/$gcc_target -isystem $sysroot/lib/include"
cxx_defines="-D_GLIBCXX11_USE_C99_MATH=1 -D_GLIBCXX98_USE_C99_MATH=1 -D_GLIBCXX_USE_C99_MATH_TR1=0"
cxx_defines="$cxx_defines -D_GLIBCXX11_USE_C99_STDIO=1 -D_GLIBCXX98_USE_C99_STDIO=1"
cxx_defines="$cxx_defines -D_GLIBCXX11_USE_C99_STDLIB=1 -D_GLIBCXX98_USE_C99_STDLIB=1"
cxx_defines="$cxx_defines -D_GLIBCXX11_USE_C99_WCHAR=1 -D_GLIBCXX98_USE_C99_WCHAR=1"
link_runtime="-nostdlib++ -nostdlib -static -Wl,-no-pie -Wl,-e,_start $base_flag $link_flags"
link_group="-Wl,--start-group $crt0 $compat/shim.a $libstdcxx $libgcc $libc -Wl,--end-group"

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
        ${drop_libs}) ;;
        *) args+=("\$argument") ;;
    esac
done
common=(--target=$target -D__astia__ -DNO_STDC_ALIGNED_ALLOC -fno-builtin -fno-pic -fno-pie -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags -nostdinc $common_includes $extra -include $compat/clang-builtins.h)
compile=0
for argument in "\$@"; do
    case "\$argument" in
        -c|-S|-E|-M|-MM) compile=1 ;;
    esac
done
if [ "\$compile" -eq 1 ]; then
    exec $language "\${common[@]}" "\${args[@]}" -Werror=implicit-function-declaration
fi
exec $language "\${common[@]}" $link_runtime "\${args[@]}" $link_group
WRAP
    chmod +x "$WORK/$name"
}

write_wrapper astia-cc "$clang" "$c_includes"
write_wrapper astia-cxx "${CXX:-clang++}" "-nostdinc++ $cxx_defines $cxx_includes"

# The shim always goes through the C++ wrapper: the group also carries the C++
# runtime archives, which is exactly what the libuv/CMake link needs anyway.
"$WORK/astia-cc" -O2 -c "$compat/shim.c" -o "$compat/shim.o"
# The shim is a set of fallbacks for libc functions that may now exist: keep
# every definition weak so a real libc symbol always wins (lld rejects the
# duplicate otherwise).
llvm-objcopy --weaken "$compat/shim.o"
llvm-ar rcs "$compat/shim.a" "$compat/shim.o"

cat >"$WORK/toolchain.cmake" <<TOOLCHAIN
set(CMAKE_SYSTEM_NAME Linux)
set(CMAKE_SYSTEM_PROCESSOR $processor)
set(CMAKE_C_COMPILER "$WORK/astia-cc")
set(CMAKE_CXX_COMPILER "$WORK/astia-cxx")
set(CMAKE_C_COMPILER_WORKS 1)
set(CMAKE_CXX_COMPILER_WORKS 1)
set(CMAKE_CROSSCOMPILING 1)
set(CMAKE_DL_LIBS "")
TOOLCHAIN

# ---------------------------------------------------------------------------
# Configure, build and stage
# ---------------------------------------------------------------------------
rm -rf "$build" "$out"
mkdir -p "$build"

log "configuring"
cmake -S "$SOURCE" -B "$build" -G "Unix Makefiles" \
    -DCMAKE_TOOLCHAIN_FILE="$WORK/toolchain.cmake" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
    -DCMAKE_INSTALL_PREFIX=/ \
    -DCMAKE_DATA_DIR=lib/cmake-3.13 \
    -DCMAKE_DOC_DIR=doc/cmake-3.13 \
    -DBUILD_TESTING=OFF \
    -DBUILD_CursesDialog=OFF \
    -DCMAKE_USE_OPENSSL=OFF \
    -DASTIA_PORT=ON \
    -DKWSYS_LFS_WORKS=0 \
    -DKWSYS_LFS_WORKS__TRYRUN_OUTPUT= \
    -DHAVE_POLL_FINE_EXITCODE=0 \
    -DHAVE_POLL_FINE_EXITCODE__TRYRUN_OUTPUT_STDOUT= \
    -DHAVE_POLL_FINE_EXITCODE__TRYRUN_OUTPUT_STDERR= \
    >"$WORK/configure.log" 2>&1

log "building"
cmake --build "$build" --parallel "$jobs" >"$WORK/build.log" 2>&1

log "installing"
DESTDIR="$out" cmake --build "$build" --target install >"$WORK/install.log" 2>&1

test -x "$out/bin/cmake" || { echo "cmake binary missing" >&2; exit 1; }
test -f "$out/lib/cmake-3.13/Modules/CMakeGenericSystem.cmake" || {
    echo "CMake modules missing" >&2
    exit 1
}
log "built $(du -h "$out/bin/cmake" | cut -f1) cmake"
