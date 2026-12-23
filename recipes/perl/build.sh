#!/bin/sh
# Cross-build Perl with perl-cross.  The overlay provides a configure that
# never runs target executables; the wrapper supplies Astia's sysroot.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}" "${VERSION:?}"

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
        perl_target=x86_64-unknown-linux-gnu
        arch_flags=-mno-red-zone
        builtins_glob=libclang_rt.builtins-x86_64.a
        ;;
    aarch64)
        target=${ASTIA_TARGET:-aarch64-unknown-elf}
        perl_target=aarch64-unknown-linux-gnu
        arch_flags="-mno-outline-atomics -mstrict-align"
        builtins_glob=libclang_rt.builtins-aarch64.a
        ;;
    armv7)
        target=${ASTIA_TARGET:-armv7-linux-gnueabihf}
        perl_target=armv7-linux-gnueabihf
        arch_flags="-march=armv7-a -marm -mfloat-abi=soft -ftls-model=initial-exec"
        builtins_glob=libclang_rt.builtins-arm.a
        ;;
    i686)
        target=${ASTIA_TARGET:-i686-linux-gnu}
        perl_target=i686-linux-gnu
        arch_flags="-mstackrealign -ftls-model=initial-exec"
        builtins_glob=libclang_rt.builtins-i386.a
        # The i686 libc exports no math functions yet.
        extra_math=$build/math32.o
        ;;
    riscv64)
        target=${ASTIA_TARGET:-riscv64-unknown-elf}
        perl_target=riscv64-linux-gnu
        arch_flags="-march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0 -ftls-model=initial-exec -Wl,--allow-shlib-undefined"
        builtins_glob=libclang_rt.builtins-riscv64.a
        link_flags="-fuse-ld=lld -Wl,--allow-shlib-undefined"
        ;;
    *) echo "perl: unknown ASTIA_ARCH '$arch'" >&2; exit 1 ;;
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
    echo "perl: clang compiler builtins not found" >&2
    exit 1
fi

# perl-cross overwrites the top-level Makefile and configure.
tar xzf "$root/perl-cross-1.6.5.tar.gz" -C "$source" --strip-components=1

mkdir -p "$build"
cat >"$build/astia-cc" <<WRAP
#!/bin/sh
case " \$* " in
  *" -c "*|*" -E "*|*" -S "*) runtime="" ;;
  *" -shared "*) runtime="-nostdlib -Wl,-shared -Wl,--sysroot=$sysroot" ;;
  *) runtime="-nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,$sysroot/lib -Wl,--sysroot=$sysroot $crt0 $builtins $sysroot/lib/libc.so" ;;
esac
exec $clang --target=$target -Wno-unused-command-line-argument -D_POSIX_C_SOURCE=200809L -D_GNU_SOURCE -ffreestanding -fno-builtin -fPIE -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags -nostdinc -isystem "$resource_dir/include" -isystem "$sysroot/lib/include" \$runtime -L"$sysroot/lib" "\$@"
WRAP
chmod +x "$build/astia-cc"

if [ -n "${extra_math:-}" ]; then
    "$build/astia-cc" -c "$root/../common/compat/math32.c" -o "$extra_math"
fi

if [ "$arch" = riscv64 ]; then
    # <astia/api/aio.h> names its opcodes OP_*, the same spellings as perl's
    # opcode enum; rename them in this build's sysroot copy (values and the
    # kernel ABI are unchanged, and only this ephemeral prefix sees it).
    sed -i 's/\bOP_/ASTIA_OP_/g' "$sysroot/lib/include/astia/api/aio.h"
fi

cd "$source"
CC="$build/astia-cc" HOSTCC=cc AR=ar RANLIB=ranlib STRIP=strip NM=nm \
    READELF=readelf OBJDUMP=objdump \
    ./configure --target=$perl_target \
    --build=x86_64-pc-linux-gnu --prefix=/ --no-dynaloader \
    >"$build/configure.log" 2>&1

# perl-cross leaves a few target answers at the host defaults; pin the ones
# the Astia libc makes unambiguous, and drop extensions that either duplicate
# core code or need libraries Astia does not have.
python3 - "$source/config.sh" "$sysroot/lib/include/astia/api" <<'PY'
import os, pathlib, re, sys

path = pathlib.Path(sys.argv[1])
sysinc = sys.argv[2]
text = path.read_text()
text = re.sub(r"^d_nanosleep=.*$", "", text, flags=re.M)
text += "\nd_nanosleep='define'\n"
text = re.sub(r"^netdb_name_type=.*$", "netdb_name_type='const char *'", text, flags=re.M)
text = re.sub(r"^drand01=.*$", "drand01='rand()'", text, flags=re.M)
text = re.sub(r"^usrinc='[^']*'", f"usrinc='{sysinc}'", text, flags=re.M)
if os.environ.get("ASTIA_ARCH") == "riscv64":
    # The libc has truncate()/ftruncate() and fork(); without those answers
    # perl builds my_chsize() (whose prototype is guarded by F_FREESP, never
    # defined here) and the no-fork spawn path that calls do_aspawn().
    for key in ("d_truncate", "d_ftruncate", "d_fork"):
        text = re.sub(rf"^{key}=.*$", "", text, flags=re.M)
        text += f"\n{key}='define'\n"

def drop(key, unwanted):
    global text
    match = re.search(rf"^{key}='([^']*)'", text, re.M)
    if match is None:
        return
    words = [word for word in match.group(1).split() if word not in unwanted]
    text = text[:match.start(1)] + " ".join(words) + text[match.end(1):]

unwanted = {"re", "Compress/Raw/Bzip2", "Compress/Raw/Zlib"}
drop("static_ext", unwanted)
drop("extensions", unwanted)
path.write_text(text)
PY

if [ "$arch" = riscv64 ]; then
    # perl-cross cannot run its probes for the target, so every answer not in
    # the Linux hints stays undef.  Pin the functions the Astia libc really
    # exports (checked against libc.so); missing ones keep perl's fallbacks.
    # Merge by key: config.sh may already carry an undef for the same answer.
    python3 - "$source/config.sh" "$root/riscv64-config.txt" <<'PY'
import sys

path, pins = sys.argv[1], sys.argv[2]
pin = {}
for line in open(pins):
    key, _, value = line.strip().partition('=')
    pin[key] = value
out = []
seen = set()
for line in open(path).read().splitlines():
    key = line.split('=', 1)[0]
    if key in pin:
        if key not in seen:
            out.append(f"{key}={pin[key]}")
            seen.add(key)
    else:
        out.append(line)
for key, value in pin.items():
    if key not in seen:
        out.append(f"{key}={value}")
open(path, 'w').write('\n'.join(out) + '\n')
PY
fi

CC="$build/astia-cc" HOSTCC=cc AR=ar RANLIB=ranlib STRIP=strip NM=nm \
    READELF=readelf OBJDUMP=objdump \
    ./configure --regenerate >>"$build/configure.log" 2>&1

# The generated extension list is embedded in Makefile.config; keep it in
# step with config.sh before the first build.
python3 - "$source/Makefile.config" <<'PY'
import os, pathlib, re, sys

path = pathlib.Path(sys.argv[1])
text = path.read_text()
for token in (" ext/re", " cpan/Compress-Raw-Bzip2", " cpan/Compress-Raw-Zlib"):
    text = text.replace(token, "")
if os.environ.get("ASTIA_ARCH") == "i686":
    text = re.sub(r"^LIBS = (.*)$",
                  lambda match: f"LIBS = {match.group(1)} {os.environ['WORK']}/build/math32.o",
                  text, count=1, flags=re.M)
path.write_text(text)
PY

if [ "$arch" = riscv64 ]; then
    # Errno_pm.PL scans the errno header with the host "gcc -E -M", which finds
    # /usr/include/errno.h instead of the Astia one; use the target compiler.
    python3 - "$source/ext/Errno/Errno_pm.PL" <<'PY'
import os
import sys

path = sys.argv[1]
text = open(path).read()
old = "| gcc -E -M -"
if old in text:
    os.chmod(path, 0o644)
    open(path, "w").write(text.replace(old, "| $Config{cc} -E -M -", 1))
PY
fi

make -j "$jobs" >"$build/make.log" 2>&1 || {
    # Some extensions (Time::HiRes) regenerate their Makefile mid-build and
    # ask for the make command to be rerun.
    make -j "$jobs" >>"$build/make.log" 2>&1
}

# installperl scans lib/, while extensions keep their .pm/.pod in their own
# directories until pm_to_blib runs.  The stamps can survive configure, so
# force each static extension to regenerate its copies.
for extension in $(sed -n 's/^fullpath_static_ext = //p' "$source/Makefile.config"); do
    rm -f "$source/$extension/pm_to_blib"
    make -C "$source/$extension" pm_to_blib >>"$build/make.log" 2>&1 || true
done

make install DESTDIR="$build/out" >>"$build/install.log" 2>&1

# The constant-generating modules scan the host's headers during a native
# build; Astia forwards errno.h/socket headers through its API directory, so
# seed the standard Linux values from the host module and drop the arch guard.
for module in Errno.pm Socket.pm Fcntl.pm; do
    host_module=$(perl -MConfig -e "print \"\$Config{archlibexp}/$module\"")
    target_module=$(find "$build/out/lib/perl5" -name "$module" -print -quit)

    if [ -f "$host_module" ] && [ -n "$target_module" ]; then
        chmod u+w "$target_module"
        cp -f "$host_module" "$target_module"
        python3 - "$target_module" <<'INNER'
import pathlib, sys

path = pathlib.Path(sys.argv[1])
lines = path.read_text().splitlines(keepends=True)
kept = [
    line for line in lines
    if "Config{'archname'}" not in line
    and "does not match executable architecture" not in line
]
path.write_text("".join(kept))
INNER
    fi
done

if [ ! -x "$build/out/bin/perl" ]; then
    echo "perl: expected binary missing" >&2
    exit 1
fi
for module in POSIX.pm Cwd.pm; do
    if ! find "$build/out/lib/perl5" -name "$module" -print -quit | grep -q .; then
        echo "perl: expected module missing: $module" >&2
        exit 1
    fi
done
