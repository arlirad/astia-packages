#!/bin/sh
# Cross-build the util-linux tools listed below for Astia.  libfdisk,
# libsmartcols and libblkid are linked statically into the binaries; ncursesw,
# libtinfo and libc stay shared.
#
# util-linux assumes a Linux libc.  The patches below only replace interfaces
# Astia still does not provide (the terminal's c_cc table is 11 entries, no
# ifconf/SIOCGIFCONF).  They are kept here, not in the ported project, so the
# recipe documents every deviation in one place.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}" "${STAGING:?}"

build=$WORK/build
sysroot=$PREFIX
clang=${CLANG:-clang}
arch=${ASTIA_ARCH:-x86_64}
case "$arch" in
    x86_64)
        target=${ASTIA_TARGET:-x86_64-unknown-elf}
        arch_flags=-mno-red-zone
        builtins_name=libclang_rt.builtins-x86_64.a
        link_flags=
        ;;
    aarch64)
        target=${ASTIA_TARGET:-aarch64-unknown-elf}
        arch_flags="-mno-outline-atomics -mstrict-align"
        builtins_name=libclang_rt.builtins-aarch64.a
        link_flags=-fuse-ld=lld
        ;;
    armv7)
        target=${ASTIA_TARGET:-armv7-linux-gnueabihf}
        # configure must see a non-Linux host: the clang target triple stays
        # Linux so lld picks the ARM emulation, but util-linux decides which
        # kernel interfaces to use from --host.
        config_host=armv7-unknown-elf
        # Astia is freestanding: hide the Linux C-library assumptions the
        # same way the non-Linux Astia triples do.
        arch_flags="-march=armv7-a -marm -mfloat-abi=soft -ftls-model=initial-exec -U__linux__ -U__linux"
        builtins_name=libclang_rt.builtins-arm.a
        link_flags=-fuse-ld=lld
        ;;
    i686)
        target=${ASTIA_TARGET:-i686-linux-gnu}
        # Like armv7: the clang triple stays Linux for lld, but configure
        # must take the portable (non-Linux) paths - the Astia sysroot has
        # no Linux kernel headers.
        config_host=i686-unknown-elf
        arch_flags="-mstackrealign -U__linux__ -U__linux"
        builtins_name=libclang_rt.builtins-i386.a
        link_flags=-fuse-ld=lld
        ;;
    riscv64)
        target=${ASTIA_TARGET:-riscv64-unknown-elf}
        arch_flags="-march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0 -ftls-model=initial-exec"
        builtins_name=libclang_rt.builtins-riscv64.a
        link_flags="-fuse-ld=lld -Wl,--allow-shlib-undefined"
        ;;
    *)
        echo "util-linux: unknown ASTIA_ARCH '$arch'" >&2
        exit 1
        ;;
esac
config_host=${config_host:-$target}
crt0=${ASTIA_CRT0:-$sysroot/lib/crt0.o}
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

mkdir -p "$build/compat/linux"
# util-linux includes <linux/version.h> when it thinks the kernel headers are
# there; the Astia sysroot carries none, so give it a minimal stub.
cat >"$build/compat/linux/version.h" <<'EOF'
#ifndef ASTIA_COMPAT_LINUX_VERSION_H
#define ASTIA_COMPAT_LINUX_VERSION_H
#define LINUX_VERSION_CODE 0
#endif
EOF

python3 - "$SOURCE" <<'PY'
import sys

root = sys.argv[1]


def patch(path, old, new):
    full = root + "/" + path
    text = open(full).read()
    assert old in text, (path, old[:60])
    open(full, "w").write(text.replace(old, new, 1))


# sys/syscall.h is absent; SYS_openat2 then stays undefined and the
# fallback path is used.
patch("lib/fileutils.c",
      "#include <sys/syscall.h>",
      "#if defined(__has_include)\n#if __has_include(<sys/syscall.h>)\n"
      "#include <sys/syscall.h>\n#endif\n#endif")

# column, flock and setsid have no --enable option, and
# --disable-all-programs forces every such program off; make the generated
# configure keep them.
patch("configure",
      """  if test \"x$ul_default_estate\" != x; then
  enable_column=$ul_default_estate
  build_column=yes
  if test \"x$ul_default_estate\" = xno; then
    build_column=no
  fi
else
""",
      """  if test \"x$ul_default_estate\" != x; then
  enable_column=yes
  build_column=yes
else
""")

patch("configure",
      """  if test \"x$ul_default_estate\" != x; then
  enable_flock=$ul_default_estate
  build_flock=yes
  if test \"x$ul_default_estate\" = xno; then
    build_flock=no
  fi
else
""",
      """  if test \"x$ul_default_estate\" != x; then
  enable_flock=check
  build_flock=yes
else
""")

patch("configure",
      """  if test \"x$ul_default_estate\" != x; then
  enable_setsid=$ul_default_estate
  build_setsid=yes
  if test \"x$ul_default_estate\" = xno; then
    build_setsid=no
  fi
else
""",
      """  if test \"x$ul_default_estate\" != x; then
  enable_setsid=yes
  build_setsid=yes
else
""")

# sys/time.h has no BSD timeval macros; flock and monotonic.c use them.
patch("include/c.h",
      "#endif /* UTIL_LINUX_C_H */\n",
      "#ifndef timersub\n"
      "#define timersub(a, b, result) \\\n"
      "    do { \\\n"
      "        (result)->tv_sec = (a)->tv_sec - (b)->tv_sec; \\\n"
      "        (result)->tv_usec = (a)->tv_usec - (b)->tv_usec; \\\n"
      "        if ((result)->tv_usec < 0) { \\\n"
      "            --(result)->tv_sec; \\\n"
      "            (result)->tv_usec += 1000000; \\\n"
      "        } \\\n"
      "    } while (0)\n"
      "#endif\n"
      "#ifndef TIMESPEC_TO_TIMEVAL\n"
      "#define TIMESPEC_TO_TIMEVAL(tv, ts) \\\n"
      "    do { \\\n"
      "        (tv)->tv_sec = (ts)->tv_sec; \\\n"
      "        (tv)->tv_usec = (ts)->tv_nsec / 1000; \\\n"
      "    } while (0)\n"
      "#endif\n"
      "\n"
      "#endif /* UTIL_LINUX_C_H */\n")

# sysexits.h is absent; flock only needs the EX_* exit codes.
patch("sys-utils/flock.c",
      "#include <sysexits.h>\n",
      "#if defined(__has_include)\n#if __has_include(<sysexits.h>)\n"
      "#include <sysexits.h>\n#endif\n#endif\n"
      "#ifndef EX_OK\n"
      "#define EX_OK 0\n"
      "#define EX_USAGE 64\n"
      "#define EX_DATAERR 65\n"
      "#define EX_NOINPUT 66\n"
      "#define EX_UNAVAILABLE 69\n"
      "#define EX_SOFTWARE 70\n"
      "#define EX_OSERR 71\n"
      "#define EX_CANTCREAT 73\n"
      "#endif\n")

# flock(2) is a stub in Astia libc (there is no kernel lock provider for
# it), but fcntl record locks are implemented; make the tool use those by
# default instead of the OFD variant the kernel does not know.
patch("sys-utils/flock.c",
      "int cmd = (block & LOCK_NB) ? F_OFD_SETLK : F_OFD_SETLKW;",
      "int cmd = (block & LOCK_NB) ? F_SETLK : F_SETLKW;")

patch("sys-utils/flock.c",
      "int api = API_FLOCK;",
      "int api = API_FCNTL_OFD;")

# fallocate is gated on the Linux platform name, but what it needs
# (fallocate/posix_fallocate) is in the Astia libc.
patch("configure",
      """    yes:*)
      as_fn_error $? \"fallocate selected for non-linux system\" \"$LINENO\" 5;;""",
      """    yes:*)
      build_fallocate=yes ;;""")

# ifconf/SIOCGIFCONF are absent; libuuid falls back to a random node id.
patch("libuuid/src/gen_uuid.c",
      "static int get_node_id(unsigned char *node_id)\n{\n#ifdef HAVE_NET_IF_H\n",
      "static int get_node_id(unsigned char *node_id)\n{\n"
      "#if defined(HAVE_NET_IF_H) && !defined(ASTIA_NO_IFCONF)\n")

# The libc has no <sys/vfs.h>; <sys/statfs.h> declares the same interface.
patch("lib/pidfd-utils.c", "#include <sys/vfs.h>", "#include <sys/statfs.h>")

# The armv7 target triple names Linux, but Astia ships its own kernel
# headers, not <linux/version.h>: build the portable paths like the other
# Astia architectures.
patch("configure",
      """case $linux_os:$have_linux_version_h in #(
  yes:no) :
    as_fn_error $? "kernel headers required on Linux" "$LINENO" 5
 ;; #(""",
      """case $linux_os:$have_linux_version_h in #(
  yes:no) :
    : ;; #(""")
PY

if [ "$arch" = i686 ]; then
    # time_t is 64-bit on i686 while struct timeval keeps the kernel ABI's
    # 32-bit long tv_sec; copy the field instead of passing its address.
    python3 - "$SOURCE" <<'PY'
import sys

root = sys.argv[1]
path = root + "/lib/timeutils.c"
text = open(path).read()
old = "localtime_r(&now->tv_sec, &tmnow);"
new = ("{\n"
       "\t\ttime_t now_sec = now->tv_sec;\n"
       "\t\tlocaltime_r(&now_sec, &tmnow);\n"
       "\t}")
assert old in text, (path, old)
open(path, "w").write(text.replace(old, new, 1))
PY
fi

cat >"$build/astia-cc" <<WRAP
#!/bin/sh
prefix=$sysroot
target=$target
clang=$clang
resource_dir=\$("\$clang" --target="\$target" -print-resource-dir)
builtins=\$(find "\$resource_dir" -name "$builtins_name" -print -quit)
if [ -z "\$builtins" ] && [ "$arch" = aarch64 ]; then
    builtins=\$(aarch64-linux-gnu-gcc -print-libgcc-file-name)
fi
if [ -z "\$builtins" ] && [ "$arch" = riscv64 ] &&
    command -v riscv64-linux-gnu-gcc >/dev/null 2>&1; then
    builtins=\$(riscv64-linux-gnu-gcc -print-libgcc-file-name)
fi
if [ -z "\$builtins" ] && [ "$arch" = armv7 ] &&
    command -v arm-none-eabi-gcc >/dev/null 2>&1; then
    builtins=\$(arm-none-eabi-gcc -print-libgcc-file-name)
fi
case " \$* " in
  *" -c "*|*" -E "*|*" -S "*) runtime="" ;;
  *" -shared "*) runtime="-nostdlib -Wl,-shared -Wl,--sysroot=\$prefix" ;;
  *) runtime="-nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,\$prefix/lib -Wl,--sysroot=\$prefix $crt0 \$builtins \$prefix/lib/libc.so" ;;
esac
exec "\$clang" --target="\$target" -Wno-unused-command-line-argument -D_GNU_SOURCE -D_POSIX_C_SOURCE=200809L -D_DEFAULT_SOURCE -ffreestanding -fno-builtin -fPIC -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags $link_flags -I"$build/compat" -nostdinc -isystem "\$resource_dir/include" -isystem "\$prefix/lib/include" \$runtime -L"\$prefix/lib" "\$@"
WRAP
chmod +x "$build/astia-cc"

cd "$build"
if [ "$arch" = i686 ]; then
    # The Linux probe wants <linux/version.h>, which the Astia sysroot does
    # not carry; the port does not use the kernel's version macros.
    export ac_cv_header_linux_version_h=yes
fi
CC="$build/astia-cc" PKG_CONFIG=false \
    NCURSES_CFLAGS="-I$sysroot/lib/include" \
    NCURSES_LIBS="-L$sysroot/lib -lncurses -ltinfo" \
    NCURSESW_CFLAGS="-I$sysroot/lib/include" \
    NCURSESW_LIBS="-L$sysroot/lib -lncursesw -ltinfo" \
    "$SOURCE/configure" \
    --host="$config_host" --build=x86_64-pc-linux-gnu --prefix=/usr \
    --disable-shared --enable-static --disable-nls --without-python \
    --disable-all-programs --enable-libuuid --enable-libfdisk \
    --enable-libsmartcols --enable-libblkid --enable-fdisks \
    --enable-hexdump --enable-whereis --enable-wipefs --enable-fallocate \
    >configure.log 2>&1

# The compat flags go to make, not configure: autoconf's "undeclared
# builtins" probe misreads a freestanding CFLAGS as a broken compiler.
make -j "$jobs" cfdisk hexdump column whereis flock setsid wipefs fallocate \
    CFLAGS="-O2 -g -include sys/time.h -DASTIA_NO_IFCONF -DO_DIRECT=0x4000" >make.log 2>&1

mkdir -p "$STAGING/bin"
for program in cfdisk hexdump column whereis flock setsid wipefs fallocate; do
    if [ ! -x "$build/$program" ]; then
        echo "$program: expected binary missing" >&2
        exit 1
    fi
    install -m 0755 "$build/$program" "$STAGING/bin/$program"
done
