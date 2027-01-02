#!/bin/sh
# Cross-build Mesa's Vulkan virtio-gpu Venus ICD for Astia with Meson.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
arch=${ASTIA_ARCH:-x86_64}
clang=${CLANG:-clang}
clangxx=${CLANGXX:-clang++}

if [ "$arch" != x86_64 ]; then
    echo "mesa: only x86_64 is supported (got '$arch')" >&2
    exit 1
fi

target=x86_64-unknown-elf
arch_flags=-mno-red-zone
builtins_glob=libclang_rt.builtins-x86_64.a
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

resource_dir=$($clang --target="$target" -print-resource-dir)
builtins=$(find "$resource_dir" -name "$builtins_glob" -print -quit 2>/dev/null || true)
if [ -z "$builtins" ]; then
    echo "mesa: clang compiler builtins not found" >&2
    exit 1
fi

# Astia has no linux uapi headers; keep the few shims libdrm needs available
# during Mesa's configure probes as well as on the sysroot.
for patch_file in "$root"/patches/*.patch; do
    echo "mesa: applying $(basename "$patch_file")"
    (cd "$SOURCE" && patch -p1 --batch <"$patch_file")
done

# Venus protocol 1.1.3 is Mesa's build-time dependency.  Fetch it into the
# subproject directory (no git checkout: patch the banner away instead).
vp=$SOURCE/subprojects/venus-protocol-1.1.3
if [ ! -d "$vp" ]; then
    mkdir -p "$SOURCE/subprojects"
    curl -fsSL --retry 3 --retry-delay 5 --max-time 300 \
        -o "$WORK/venus-protocol.tar.gz" \
        "https://gitlab.freedesktop.org/virgl/venus-protocol/-/archive/v1.1.3/venus-protocol-v1.1.3.tar.gz"
    echo "c5a362ca28e0a35042db1baeadaf9183500b216841e49d72714b80bae50b4445  $WORK/venus-protocol.tar.gz" |
        sha256sum -c -
    mkdir -p "$vp"
    tar -xzf "$WORK/venus-protocol.tar.gz" -C "$vp" --strip-components=1
    python3 - "$vp/meson.build" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
old = """vn_template_banner = vcs_tag(
  command: ['git', 'rev-parse', '--short=8', 'HEAD'],
  input: 'templates/banner.in',
  output: 'banner',
)"""
new = """vn_template_banner = custom_target(
  'banner',
  input: 'templates/banner.in',
  output: 'banner',
  command: ['sh', '-c', 'sed "s/@VCS_TAG@/v1.1.3/g" "$1" > "$2"', 'sh', '@INPUT@', '@OUTPUT@'],
)"""
assert old in s
open(p, 'w').write(s.replace(old, new, 1))
PY
fi

# Mako drives venus-protocol's header generator.  Prefer the host's module;
# fall back to the pinned pure-Python sdists when it is not installed.
pydeps=''
if ! python3 -c 'import mako' >/dev/null 2>&1; then
    pydeps=$WORK/pydeps
    mkdir -p "$pydeps/mako" "$pydeps/markupsafe"
    curl -fsSL --retry 3 --retry-delay 5 --max-time 300 \
        -o "$WORK/mako.tar.gz" \
        "https://files.pythonhosted.org/packages/5a/09/e07c4b5579a79f4b16f8d4f29f6c54514ac787c4ad506b8c4f28a0e6b0bf/mako-1.4.3.tar.gz"
    echo "cd6537fe88d5fec315c55c2f8529bc4ce7a9a352ad7db3eeaa6a66e2dd4ec37a  $WORK/mako.tar.gz" |
        sha256sum -c -
    tar -xzf "$WORK/mako.tar.gz" -C "$pydeps/mako" --strip-components=1
    curl -fsSL --retry 3 --retry-delay 5 --max-time 300 \
        -o "$WORK/markupsafe.tar.gz" \
        "https://files.pythonhosted.org/packages/38/9b/e422a865e1d5d57d0e509b4e0bf1c1a70a7f6382c29a5aa428df994c8bc8/markupsafe-3.0.4.tar.gz"
    echo "2e9ad7dd851bf45fab9f75cbff4cb493fee9979e8d8c7c9c3ee119022518edd6  $WORK/markupsafe.tar.gz" |
        sha256sum -c -
    tar -xzf "$WORK/markupsafe.tar.gz" -C "$pydeps/markupsafe" --strip-components=1
    pydeps="$pydeps/mako:$pydeps/markupsafe/src"
fi

# The header generator runs from ninja as well as meson setup, so keep the
# fallback modules visible to every Python child process.
if [ -n "$pydeps" ]; then
    PYTHONPATH=$pydeps
    export PYTHONPATH
fi

compat=$WORK/compat
mkdir -p "$compat/include/sys" "$WORK/bin" "$WORK/build"
cp "$root/astia_mesa_compat.h" "$compat/astia_mesa_compat.h"
cp "$root/compat/sys/syscall.h" "$compat/include/sys/syscall.h"
cp "$root/astia_compat.c" "$SOURCE/src/util/astia_compat.c"

cat >"$WORK/bin/astia-cc" <<WRAP
#!/bin/sh
prefix=$PREFIX
compat=$compat
resource=$resource_dir
builtins=$builtins
clang=$clang
# Meson 1.13 can emit an empty -Wl,-rpath, token when a shared library has
# no rpath. GNU ld would then consume the next static archive as its path
# and leave the archive out of the link.
remaining=\$#
i=0
while [ "\$i" -lt "\$remaining" ]; do
    arg=\$1
    shift
    case "\$arg" in
        -Wl,-rpath,) ;;
        *) set -- "\$@" "\$arg" ;;
    esac
    i=\$((i + 1))
done
link=1
for arg in "\$@"; do
    case "\$arg" in
        -c|-E|-S|-M|-MM) link=0 ;;
    esac
done
shared=0
for arg in "\$@"; do
    case "\$arg" in
        -shared|-Wl,-shared) shared=1 ;;
    esac
done
if [ "\$link" -eq 0 ]; then
    common="-ffreestanding -fno-builtin -fPIC -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags -nostdinc -isystem \$compat/include -include \$compat/astia_mesa_compat.h -isystem \$resource/include -isystem \$prefix/lib/include"
elif [ "\$shared" -eq 1 ]; then
    common="-nostdlib -Wl,-shared -Wl,-Bdynamic -Wl,--sysroot=\$prefix -L\$prefix/lib -Wl,--allow-shlib-undefined \$builtins"
else
    common="-nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,\$prefix/lib -Wl,--sysroot=\$prefix -L\$prefix/lib -Wl,--allow-shlib-undefined \$prefix/lib/crt0.o \$builtins \$prefix/lib/libc.so"
fi
exec \$clang --target=$target -D__linux__ -D__ASTIA__=1 -D_POSIX_C_SOURCE=200809L -D_GNU_SOURCE \$common "\$@"
WRAP
chmod +x "$WORK/bin/astia-cc"

cat >"$WORK/bin/astia-cxx" <<WRAP
#!/bin/sh
prefix=$PREFIX
compat=$compat
resource=$resource_dir
builtins=$builtins
clang=$clangxx
remaining=\$#
i=0
while [ "\$i" -lt "\$remaining" ]; do
    arg=\$1
    shift
    case "\$arg" in
        -Wl,-rpath,) ;;
        *) set -- "\$@" "\$arg" ;;
    esac
    i=\$((i + 1))
done
link=1
for arg in "\$@"; do
    case "\$arg" in
        -c|-E|-S|-M|-MM) link=0 ;;
    esac
done
shared=0
for arg in "\$@"; do
    case "\$arg" in
        -shared|-Wl,-shared) shared=1 ;;
    esac
done
if [ "\$link" -eq 0 ]; then
    common="-ffreestanding -fno-builtin -fPIC -fno-stack-protector -fno-asynchronous-unwind-tables $arch_flags -fno-exceptions -fno-rtti -nostdinc -isystem \$compat/include -include \$compat/astia_mesa_compat.h -isystem \$resource/include -isystem \$prefix/lib/include"
elif [ "\$shared" -eq 1 ]; then
    common="-nostdlib -Wl,-shared -Wl,-Bdynamic -Wl,--sysroot=\$prefix -L\$prefix/lib -Wl,--allow-shlib-undefined \$builtins"
else
    common="-nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,\$prefix/lib -Wl,--sysroot=\$prefix -L\$prefix/lib -Wl,--allow-shlib-undefined \$prefix/lib/crt0.o \$builtins \$prefix/lib/libc.so"
fi
exec \$clang --target=$target -D__linux__ -D__ASTIA__=1 -D_POSIX_C_SOURCE=200809L -D_GNU_SOURCE \$common "\$@"
WRAP
chmod +x "$WORK/bin/astia-cxx"
# Assembly units (.S) must not see the C compatibility prelude.
for name in astia-cc astia-cxx; do
    python3 - "$WORK/bin/$name" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
old = 'for arg in "$@"; do\n'
new = '''for arg in "$@"; do
    case "$arg" in
        *.S|*.s)
            exec ''' + ('$clang' if p.endswith('astia-cc') else '$clang') + ''' --target=''' + 'x86_64-unknown-elf' + ''' -D__linux__ -D__ASTIA__=1 -mno-red-zone "$@"
            ;;
    esac
done
''' + old
# only insert before the first loop; the shell variable name is $clang
s = s.replace(old, new, 1)
open(p, 'w').write(s)
PY
done

cat >"$WORK/cross.txt" <<CROSS
[binaries]
c = '$WORK/bin/astia-cc'
cpp = '$WORK/bin/astia-cxx'
ar = 'ar'
pkgconfig = 'pkg-config'
[properties]
needs_exe_wrapper = true
sys_root = '$PREFIX'
pkg_config_libdir = '$PREFIX/lib/pkgconfig'
[host_machine]
system = 'linux'
cpu_family = 'x86_64'
cpu = 'x86_64'
endian = 'little'
CROSS

wayland_scanner=$(command -v wayland-scanner 2>/dev/null || true)
if [ -z "$wayland_scanner" ]; then
    echo "mesa: wayland-scanner not found in PATH" >&2
    exit 1
fi
wayland_version=$(PKG_CONFIG_LIBDIR="$PREFIX/lib/pkgconfig" \
    PKG_CONFIG_SYSROOT_DIR="$PREFIX" pkg-config --modversion wayland-client)
scanner_version=$("$wayland_scanner" --version 2>&1 | awk '{ print $NF }')
if [ "$scanner_version" != "$wayland_version" ]; then
    echo "mesa: wayland-scanner $scanner_version does not match wayland-client $wayland_version" >&2
    exit 1
fi
mkdir -p "$PREFIX/bin"
cat >"$PREFIX/bin/wayland-scanner" <<WRAP
#!/bin/sh
exec $wayland_scanner "\$@"
WRAP
chmod +x "$PREFIX/bin/wayland-scanner"
cat >"$PREFIX/lib/pkgconfig/wayland-scanner.pc" <<PC
prefix=/
bindir=\${prefix}/bin
datarootdir=\${prefix}/share
pkgdatadir=\${datarootdir}/wayland
wayland_scanner=\${bindir}/wayland-scanner

Name: Wayland Scanner
Description: Wayland scanner
Version: $wayland_version
PC

PKG_CONFIG_LIBDIR="$PREFIX/lib/pkgconfig" \
PKG_CONFIG_SYSROOT_DIR="$PREFIX" \
meson setup "$WORK/build" "$SOURCE" \
    --cross-file "$WORK/cross.txt" \
    --wrap-mode=nodownload \
    --prefix=/ \
    --includedir=lib/include \
    --libdir=lib \
    --datadir=share \
    --sysconfdir=etc \
    -Db_lundef=false \
    -Dbuildtype=release \
    -Dplatforms=wayland \
    -Dgallium-drivers= \
    -Dvulkan-drivers=virtio \
    -Dopengl=false \
    -Dgles1=false \
    -Dgles2=false \
    -Dglx=disabled \
    -Degl=disabled \
    -Dgbm=disabled \
    -Dglvnd=disabled \
    -Dtools= \
    -Dvulkan-layers= \
    -Dzlib=disabled \
    -Dexpat=disabled \
    -Dxmlconfig=disabled \
    -Dshader-cache=disabled \
    -Ddisplay-info=disabled \
    -Dllvm=disabled \
    -Dlibunwind=disabled \
    -Dvalgrind=disabled \
    -Dlmsensors=disabled \
    -Dbuild-tests=false \
    -Dvulkan-beta=false >"$WORK/setup.log" 2>&1 || {
        cat "$WORK/setup.log" >&2
        exit 1
    }

ninja -C "$WORK/build" -j "$jobs" >"$WORK/build.log" 2>&1 || {
    cat "$WORK/build.log" >&2
    exit 1
}
DESTDIR="$WORK/out" ninja -C "$WORK/build" install >"$WORK/install.log" 2>&1 || {
    cat "$WORK/install.log" >&2
    exit 1
}

lib=$WORK/out/lib/libvulkan_virtio.so
json=$WORK/out/share/vulkan/icd.d/virtio_icd.x86_64.json
test -f "$lib"
test -f "$json"
readelf -d "$lib" | grep -q 'SONAME.*libvulkan_virtio\.so'
readelf -d "$lib" | grep -q 'NEEDED.*libdrm\.so\.2'
readelf -d "$lib" | grep -q 'NEEDED.*libwayland-client\.so\.0'
echo "mesa: built $lib"
