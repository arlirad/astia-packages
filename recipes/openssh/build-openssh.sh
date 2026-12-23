#!/bin/sh
# Build OpenSSH for Astia against the libc package's sysroot.  The portable
# release tarball carries configure, so nothing is bootstrapped here; the
# compiler wrapper and config.site replace the host-run probes the same way
# the integration tree's cross build does.
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
source=${SOURCE:?}

source=$(CDPATH= cd -- "$source" && pwd)
build=${OPENSSH_BUILD:-${WORK:?}/build}
sysroot=${ASTIA_SYSROOT:-${PREFIX:?}}
crt0=${ASTIA_CRT0:-$sysroot/lib/crt0.o}
clang=${CLANG:-clang}
arch=${ASTIA_ARCH:-x86_64}
link_flags=
pam_flag=${PAM_FLAGS:---with-pam}
big_endian=no
case "$arch" in
    x86_64)
        target=${ASTIA_TARGET:-x86_64-unknown-elf}
        arch_flags=-mno-red-zone
        builtins_glob=libclang_rt.builtins-x86_64.a
        ;;
    i686)
        target=${ASTIA_TARGET:-i686-unknown-elf}
        # The kernel and userspace are built without SSE or a red zone; keep
        # the 32-bit API sizes and realign the stack for the SysV entry.
        arch_flags="-mno-red-zone -mstackrealign -mno-sse -DASTIA_API_32BIT -Wno-incompatible-function-pointer-types"
        builtins_glob=libclang_rt.builtins-i386.a
        # The i686 sysroot has no authd libpam yet; sshd falls back to the
        # passwd path.  Use --with-pam once it ships.
        pam_flag=--without-pam
        ;;
    aarch64)
        target=${ASTIA_TARGET:-aarch64-unknown-elf}
        arch_flags="-mno-outline-atomics -mstrict-align"
        builtins_glob=libclang_rt.builtins-aarch64.a
        # The host ld may not know AArch64; lld always does.
        link_flags=-fuse-ld=lld
        ;;
    riscv64)
        target=${ASTIA_TARGET:-riscv64-unknown-elf}
        arch_flags="-march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0"
        builtins_glob=libclang_rt.builtins-riscv64.a
        link_flags=-fuse-ld=lld
        # The Astia riscv64 sysroot has no libpam yet; sshd falls back to
        # the passwd path.  Use --with-pam once authd builds here.
        pam_flag=--without-pam
        ;;
    mips64)
        target=${ASTIA_TARGET:-mips64-linux-gnuabi64}
        arch_flags="-mabi=64"
        builtins_glob=libclang_rt.builtins-mips64.a
        link_flags=-fuse-ld=lld
        # N64 is big-endian.
        big_endian=yes
        ;;
    armv7)
        target=${ASTIA_TARGET:-armv7-linux-gnueabihf}
        # Astia's unistd.h spells read() with unsigned long, which clang
        # rejects when passed as an atomicio function pointer.
        arch_flags="-march=armv7-a -marm -mfloat-abi=soft -Wno-incompatible-function-pointer-types"
        builtins_glob=libgcc.a
        link_flags=-fuse-ld=lld
        # Astia has no utmp/utmpx headers.
        login_flags="--disable-utmp --disable-utmpx --disable-wtmp --disable-wtmpx --disable-btmp --disable-lastlog"
        ;;
    sparc)
        target=${ASTIA_TARGET:-sparc-linux-gnu}
        # The V8 sysroot keeps its headers at include/, not lib/include.
        # Astia's unistd.h spells read() with unsigned long.
        arch_flags="${ASTIA_HEADERS_INCLUDE:-} -I$PREFIX/include -I$PREFIX/include/arch/sparc -Wno-incompatible-function-pointer-types"
        builtins_glob=libgcc.a
        sparc_ld=${ASTIA_SPARC_LD:-$(command -v sparc-elf-ld || command -v sparc64-elf-ld || true)}
        if [ -z "$sparc_ld" ]; then
            echo "openssh: sparc-elf-ld not found; set ASTIA_SPARC_LD" >&2
            exit 1
        fi
        link_flags=-fuse-ld=$sparc_ld
        ;;
    *) echo "openssh: unknown ASTIA_ARCH '$arch'" >&2; exit 1 ;;
esac
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

# Carry local source fixes as patches, never as edits inside the tarball.
for patch_file in "$root"/patches/*.patch; do
    [ -e "$patch_file" ] || continue
    patch -p1 -d "$source" <"$patch_file"
done

targets=${OPENSSH_TARGETS:-"ssh scp sftp sshd sshd-session ssh-keygen sftp-server"}

if [ ! -x "$source/configure" ]; then
    echo "openssh: the release tarball does not ship configure" >&2
    exit 1
fi

resource_dir=$("$clang" --target="$target" -print-resource-dir)
builtins=$(find "$resource_dir" -name "$builtins_glob" -print -quit)
if [ -z "$builtins" ]; then
    # A libc sysroot can ship the compiler builtins it references.
    builtins=$(find "$sysroot/lib" -name "$builtins_glob" -print -quit 2>/dev/null || true)
fi
if [ -z "$builtins" ] && [ "$arch" = aarch64 ]; then
    builtins=$(aarch64-linux-gnu-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ] && [ "$arch" = sparc ] && command -v sparc-elf-gcc >/dev/null 2>&1; then
    builtins=$(sparc-elf-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ] && [ "$arch" = riscv64 ] &&
    command -v riscv64-linux-gnu-gcc >/dev/null 2>&1; then
    builtins=$(riscv64-linux-gnu-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ] && [ "$arch" = armv7 ] && command -v arm-none-eabi-gcc >/dev/null 2>&1; then
    builtins=$(arm-none-eabi-gcc -print-libgcc-file-name)
fi
if [ -z "$builtins" ]; then
    echo "openssh: clang compiler builtins not found below $resource_dir" >&2
    exit 1
fi

mkdir -p "$build/output"

config_compat_dir=${TMPDIR:-/tmp}/astia-openssh-config-$(printf '%s' "$build" |
    sha256sum | awk '{print $1}')
mkdir -p "$config_compat_dir"
ln -sfn "$sysroot" "$config_compat_dir/sysroot"
ln -sfn "$source" "$config_compat_dir/source"
ln -sfn "$crt0" "$config_compat_dir/crt0.o"
ln -sfn "$builtins" "$config_compat_dir/libclang_rt.builtins.a"
ln -sfn "$sysroot/lib/libastia_libc.a" "$config_compat_dir/libastia_libc.a"
ln -sfn "$sysroot/lib/libc.so" "$config_compat_dir/libc.so"
for stub in crypt util resolv nsl dl pthread md; do
    ar rcs "$config_compat_dir/lib$stub.a"
done

cat > "$build/astia-cc" <<EOF
#!/bin/sh
exec $clang --target=$target -ffreestanding -fno-builtin -fPIE \\
-fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags $link_flags -nostdinc \\
-isystem "$resource_dir/include" -isystem "$config_compat_dir/sysroot/lib/include" "\$@"
EOF
chmod +x "$build/astia-cc"
compiler_launcher=${TMPDIR:-/tmp}/astia-openssh-cc-$(printf '%s' "$build" |
    sha256sum | awk '{print $1}')
ln -sfn "$build/astia-cc" "$compiler_launcher"

cat > "$build/config.site" <<'EOF'
# Astia supplies the freestanding libc/kernel ABI.  These answers replace
# configure's host-run probes with explicit cross-build results.
ac_cv_c_bigendian=no
ac_cv_func_arc4random=yes
ac_cv_func_arc4random_buf=yes
ac_cv_func_arc4random_uniform=yes
ac_cv_func_clock_gettime=yes
ac_cv_func_endgrent=yes
ac_cv_func_fchmod=yes
ac_cv_func_fchown=yes
ac_cv_func_fork=yes
ac_cv_func_futimes=yes
ac_cv_func_getaddrinfo=yes
ac_cv_func_getentropy=yes
ac_cv_func_getgrnam_r=yes
ac_cv_func_getgroups=yes
ac_cv_func_getnameinfo=yes
ac_cv_func_getpeereid=no
ac_cv_func_getpwnam_r=yes
ac_cv_func_getrlimit=yes
ac_cv_func_getspnam=no
ac_cv_func_gettimeofday=yes
ac_cv_func_gai_strerror=yes
ac_cv_func_initgroups=yes
ac_cv_func_inet_ntop=yes
ac_cv_func_inet_pton=yes
ac_cv_func_lchown=yes
ac_cv_func_mblen=yes
ac_cv_func_mkdtemp=yes
ac_cv_func_openlog=yes
ac_cv_func_readpassphrase=no
ac_cv_func_realpath=yes
ac_cv_func_setgroups=yes
ac_cv_func_setproctitle=no
ac_cv_func_setresgid=yes
ac_cv_func_setresuid=yes
ac_cv_func_setrlimit=yes
ac_cv_func_SHA256Update=no
ac_cv_func_SHA384Update=no
ac_cv_func_SHA512Update=no
ac_cv_func_sigaction=yes
ac_cv_func_snprintf=yes
ac_cv_func_strsep=yes
ac_cv_func_strtoll=yes
ac_cv_func_strtoull=yes
ac_cv_func_syslog=yes
ac_cv_func_truncate=yes
ac_cv_func_utimes=yes
ac_cv_func_vsnprintf=yes
ac_cv_header_shadow_h=no
ac_cv_header_utmpx_h=no
ac_cv_header_zlib_h=no
ac_cv_lib_crypt_crypt=no
ac_cv_lib_util_openpty=no
EOF

cd "$build"
# config.site is written above; the heredoc is literal, so the
# endianness answer for the target is patched in afterwards.
sed -i "s/^ac_cv_c_bigendian=.*/ac_cv_c_bigendian=$big_endian/" "$build/config.site"
CONFIG_SITE="$build/config.site" \
    "$config_compat_dir/source/configure" \
    --host="$target" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/ \
    --bindir=/bin \
    --sbindir=/sbin \
    --libexecdir=/libexec \
    --sysconfdir=/etc/ssh \
    --with-privsep-user=sshd \
    --with-privsep-path=/var/empty \
    --without-openssl \
    --without-zlib \
    $pam_flag \
    --without-shadow \
    ${login_flags:-} \
    --without-selinux \
    --without-audit \
    --without-libedit \
    --without-kerberos5 \
    --without-rpath \
    --disable-utmp \
    --disable-utmpx \
    --disable-wtmp \
    --disable-wtmpx \
    --disable-lastlog \
    --disable-libutil \
    --disable-pututline \
    --disable-pututxline \
    --disable-pkcs11 \
    --disable-security-key \
    --disable-etc-default-login \
    --disable-strip \
    CC="$compiler_launcher" \
    CFLAGS='-O2 -ftls-model=initial-exec' \
    LDFLAGS="-nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,$sysroot/lib -L$sysroot/lib -L$config_compat_dir -Wl,--allow-shlib-undefined" \
    LIBS="$config_compat_dir/crt0.o $config_compat_dir/libclang_rt.builtins.a $sysroot/lib/libc.so"

# The *-linux-* configure case defines USE_BTMP unconditionally, but Astia
# has no utmp headers: loginrec would pull an incomplete struct utmp.  Keep
# the Linux triple (the linker needs it) and drop the define.
if grep -q '^#define USE_BTMP 1' "$build/config.h"; then
    sed -i 's/^#define USE_BTMP 1/\/* #undef USE_BTMP *\//' "$build/config.h"
fi

# AArch64 clang -O2 miscompiles the ref10 ed25519 code: one fixed
# (message, signature, public key) vector verifies nondeterministically
# (49-96 of 100 runs fail), while -O1 and -O0 verify 100/100.  SHA-512
# (both openssh's sha2.c and mbedtls) and memcpy/memmove/memset were
# verified clean at -O2, and -fno-strict-aliasing does not help.  Keep
# that single object at -O1 until the upstream report is resolved.
if [ "$arch" = aarch64 ]; then
    printf '\ned25519.o: CFLAGS += -O1\n' >> "$build/Makefile"
fi

# shellcheck disable=SC2086
make -C "$build" -j "$jobs" $targets

# shellcheck disable=SC2086
for binary in $targets; do
    if [ ! -f "$build/$binary" ]; then
        echo "openssh: expected build output missing: $build/$binary" >&2
        exit 1
    fi
    cp "$build/$binary" "$build/output/$binary"
done

if command -v readelf >/dev/null 2>&1; then
    readelf -d "$build/output/ssh" | grep -q 'NEEDED.*libc\.so' || {
        echo "openssh: ssh is not linked against libc.so" >&2
        exit 1
    }
    readelf -l "$build/output/ssh" | grep -q '/lib/ld.astia.so' || {
        echo "openssh: ssh does not carry /lib/ld.astia.so as its interpreter" >&2
        exit 1
    }
fi
