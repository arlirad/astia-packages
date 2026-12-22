#!/bin/sh
# Build git for Astia against the libc, zlib and expat sysroot.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
build=${WORK:?}/build
source=$SOURCE
sysroot=$PREFIX
crt0=${ASTIA_CRT0:-$sysroot/lib/crt0.o}
clang=${CLANG:-clang}
arch=${ASTIA_ARCH:-x86_64}
case "$arch" in
    x86_64)
        target=${ASTIA_TARGET:-x86_64-unknown-elf}
        arch_flags=-mno-red-zone
        builtins_glob=libclang_rt.builtins-x86_64.a
        cargo_target=
        ;;
    aarch64)
        target=${ASTIA_TARGET:-aarch64-unknown-elf}
        arch_flags="-mno-outline-atomics -mstrict-align"
        builtins_glob=libclang_rt.builtins-aarch64.a
        # The Rust components need an AArch64 target; the C side links the
        # staticlib into the Astia image.
        cargo_target=aarch64-unknown-linux-gnu
        ;;
    armv7)
        target=${ASTIA_TARGET:-armv7-linux-gnueabihf}
        arch_flags="-march=armv7-a -marm -mfloat-abi=soft -ftls-model=initial-exec -U__linux__ -U__linux"
        builtins_glob=libclang_rt.builtins-arm.a
        cargo_target=
        ;;
    i686)
        target=${ASTIA_TARGET:-i686-linux-gnu}
        # Astia is not Linux; the -linux triple only selects the ABI.  Keep
        # Linux-only code (sys/sendfile.h in the unit-test helpers) out.
        arch_flags="-mstackrealign -fuse-ld=lld -U__linux__ -U__linux"
        builtins_glob=libclang_rt.builtins-i386.a
        # The Rust components need a 32-bit x86 target; the C side links the
        # staticlib into the Astia image.
        cargo_target=i686-unknown-linux-gnu
        ;;
    riscv64)
        target=${ASTIA_TARGET:-riscv64-unknown-elf}
        arch_flags="-march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0"
        builtins_glob=libclang_rt.builtins-riscv64.a
        link_flags="-fuse-ld=lld -Wl,--allow-shlib-undefined"
        cargo_target=
        ;;
    *) echo "git: unknown ASTIA_ARCH '$arch'" >&2; exit 1 ;;
esac
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

source=$(CDPATH= cd -- "$source" && pwd)
resource_dir=$("$clang" --target="$target" -print-resource-dir)
builtins=$(find "$resource_dir" -name "$builtins_glob" -print -quit)
if [ -z "$builtins" ] && [ "$arch" = aarch64 ]; then
    builtins=$(aarch64-linux-gnu-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ] && [ "$arch" = riscv64 ] &&
    command -v riscv64-linux-gnu-gcc >/dev/null 2>&1; then
    builtins=$(riscv64-linux-gnu-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ] && [ "$arch" = armv7 ] &&
    command -v arm-none-eabi-gcc >/dev/null 2>&1; then
    builtins=$(arm-none-eabi-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ]; then
    echo "git: clang compiler builtins not found" >&2
    exit 1
fi

if [ ! -x "$source/configure" ]; then
    echo "git: the release tarball does not ship configure" >&2
    exit 1
fi

mkdir -p "$build"

# The build probes -ldl/-lm/-lrt/-lpthread; keep them inside the Astia
# sysroot instead of silently reaching host libraries (as the native
# x86_64 link does).
mkdir -p "$build/stubs"
for stub in dl m rt pthread util; do
    ar rcs "$build/stubs/lib$stub.a"
done

cat >"$build/astia-cc" <<WRAP
#!/bin/sh
case " \$* " in
  *" -c "*|*" -E "*|*" -S "*) runtime="" ;;
  *" -shared "*) runtime="-nostdlib -Wl,-shared -Wl,--sysroot=$sysroot" ;;
  *) runtime="-nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,$sysroot/lib -Wl,--allow-shlib-undefined -Wl,--sysroot=$sysroot $crt0 $builtins $sysroot/lib/libc.so" ;;
esac
exec $clang --target=$target -Wno-unused-command-line-argument -D_POSIX_C_SOURCE=200809L -D_GNU_SOURCE -ffreestanding -fno-builtin -fPIE -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags -nostdinc -isystem "$resource_dir/include" -isystem "$root/../common/overlay" -isystem "$sysroot/lib/include" \$runtime -L"$sysroot/lib" -L"$build/stubs" "\$@"
WRAP
chmod +x "$build/astia-cc"
launcher=${TMPDIR:-/tmp}/astia-git-cc-$(printf '%s' "$build" | sha256sum | awk '{print $1}')
ln -sfn "$build/astia-cc" "$launcher"

cat >"$build/config.site" <<'EOF'
ac_cv_func_fork=yes
ac_cv_func_lstat=yes
ac_cv_func_setitimer=yes
ac_cv_func_sigaction=yes
ac_cv_func_fork_works=yes
ac_cv_fread_reads_directories=no
ac_cv_snprintf_returns_bogus=no
ac_cv_c_regex_with_reg_startend=no
ac_cv_sane_mode_bits=yes
EOF

# git has no out-of-tree build: configure and make run in the source tree.
cd "$source"
CONFIG_SITE="$build/config.site" \
    "$source/configure" \
    --host="$target" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/ \
    --without-iconv \
    --with-curl="$sysroot/lib" \
    --without-openssl \
    --without-tcltk \
    --without-python \
    --with-expat="$sysroot" \
    CC="$launcher"

cargo_arg=
if [ -n "$cargo_target" ]; then
    cargo_arg="CARGO_BUILD_TARGET=$cargo_target"
fi

make -C "$source" -j "$jobs" $cargo_arg \
    NO_PERL=YesPlease \
    NO_PYTHON=YesPlease \
    NO_TCLTK=YesPlease \
    NO_GETTEXT=YesPlease \
    NO_RUST=YesPlease \
    NO_INSTALL_HARDLINKS=YesPlease \
    FSMONITOR_DAEMON_BACKEND= \
    FSMONITOR_OS_SETTINGS=

make -C "$source" install $cargo_arg \
    DESTDIR="$build/out" \
    NO_PERL=YesPlease \
    NO_PYTHON=YesPlease \
    NO_TCLTK=YesPlease \
    NO_GETTEXT=YesPlease \
    NO_RUST=YesPlease \
    NO_INSTALL_HARDLINKS=YesPlease \
    FSMONITOR_DAEMON_BACKEND= \
    FSMONITOR_OS_SETTINGS=

# make install writes one copy of the multi-call binary per builtin.  The
# binary dispatches every builtin from argv, so only the dashed helpers that
# cannot go through it, plus the shell setup scripts, need their own copy.
keep_libexec="git git-upload-pack git-receive-pack git-upload-archive
    git-http-backend git-daemon git-shell git-sh-setup git-sh-i18n
    git-submodule git-instaweb git-merge-one-file git-request-pull
    git-remote-http git-remote-https"
for file in "$build/out/libexec/git-core"/*; do
    [ -f "$file" ] || continue
    base=${file##*/}
    case " $(printf '%s' "$keep_libexec" | tr '\n' ' ') " in
        *" $base "*) ;;
        *) rm -f "$file" ;;
    esac
done
for file in "$build/out/bin"/*; do
    [ -f "$file" ] || continue
    base=${file##*/}
    [ "$base" = git ] || rm -f "$file"
done

# The http helper's aliases are symlinks when hard links are disabled; the
# package payload cannot carry links, so materialize every one as a copy.
for directory in "$build/out/bin" "$build/out/libexec/git-core"; do
    for link in "$directory"/*; do
        [ -L "$link" ] || continue
        target=$(readlink "$link")
        rm -f "$link"
        cp "$directory/$target" "$link"
    done
done

# Keep code rather than debug sections in what remains.  The host binutils
# strip does not know ARM, so the armv7 payload is stripped with llvm-strip.
strip_tool=strip
[ "$arch" = armv7 ] && strip_tool=llvm-strip
find "$build/out/bin" "$build/out/libexec" -type f 2>/dev/null |
    while IFS= read -r file; do
        if readelf -h "$file" >/dev/null 2>&1; then
            "$strip_tool" --strip-unneeded "$file" 2>/dev/null || true
        fi
    done

if [ ! -x "$build/out/bin/git" ]; then
    echo "git: expected binary missing" >&2
    exit 1
fi
