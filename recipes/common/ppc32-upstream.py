#!/usr/bin/env python3
"""Adapt an upstream release build.sh to the ppc32 port.

The upstream projects carry x86_64/aarch64 arms only.  This adds a ppc32 arm
for the big-endian e500v2 userspace (soft-float, SysV ABI) and falls back to
the powerpc-elf GNU toolchain's libgcc for the compiler runtime (clang ships
no powerpc builtins here).  The ppc32 startup object is not position
independent, so executables link non-PIE.
"""
import re
import sys

path = sys.argv[1]
text = open(path).read()
inserted = False

if not re.search(r'^\s*ppc32\)', text, re.M):
    match = re.search(r'^(\s*)\*\)', text, re.M)
    if match:
        indent = match.group(1)
        ppc32 = f'''{indent}ppc32)
{indent}    target=${{ASTIA_TARGET:-powerpc-linux-gnu}}
{indent}    arch_flags=${{ASTIA_ARCH_CFLAGS:--m32 -mbig-endian -mno-altivec -mno-vsx -msoft-float -mabi=ibmlongdouble -U__linux__ -U__linux}}
{indent}    builtins_glob=libclang_rt.builtins-powerpc.a
{indent}    builtins_name=libclang_rt.builtins-powerpc.a
{indent}    link_flags=-fuse-ld=lld
{indent}    static_link_flags=-fuse-ld=lld
{indent}    base_flag="-Wl,--image-base=${{ASTIA_IMAGE_BASE:-0x20000000}}"
{indent}    ;;
'''
        text = text[:match.start()] + ppc32 + text[match.start():]
        inserted = True
    else:
        print(f'ppc32-upstream: no default arm in {path}')

# clang ships no powerpc builtins here; the cross libgcc is the runtime.
fallback = '''if [ -z "$builtins" ] && [ "$arch" = ppc32 ] &&
    command -v powerpc-elf-gcc >/dev/null 2>&1; then
    builtins=$(powerpc-elf-gcc -print-libgcc-file-name)
fi
'''
match = re.search(
    r'if \[ -z "\$builtins" \] && \[ "\$arch" = aarch64 \]; then\n(?:.*\n)*?fi\n',
    text)
if match and 'arch" = ppc32' not in text:
    text = text[:match.end()] + fallback + text[match.end():]

# The ppc32 startup object is not position independent.
text = text.replace('-Wl,-Bdynamic -Wl,-pie', '-Wl,-Bdynamic -Wl,--no-pie')

# libc.so leaves its long-double and 64-bit atomic helpers to the program;
# allow them unresolved instead of failing every dynamic link.
text = text.replace('-Wl,-Bdynamic', '-Wl,-Bdynamic -Wl,--allow-shlib-undefined')

# The IBM double-double helpers come from the libc-installed archive; the
# compat shim covers the math functions libc does not export yet.
text = text.replace('"$sysroot/lib/libmbedcrypto.so" "$builtins"',
                    '"$sysroot/lib/libmbedcrypto.so" "$builtins" '
                    '"$sysroot/lib/libsoftfp-ppc32.a"')
# Only the link input, not the existence check above it.
text = text.replace('"$crt0" $objects "$sysroot/lib/libsqlite3.a"',
                    '"$crt0" $objects "$sysroot/lib/libsqlite3.a" '
                    '"$sysroot/lib/libm32.a"')

if not inserted:
    # No case statement to extend: retarget the single-architecture script.
    text = text.replace('target=${ASTIA_TARGET:-x86_64-unknown-elf}',
                        'target=${ASTIA_TARGET:-powerpc-linux-gnu}')
    text = text.replace('libclang_rt.builtins-x86_64.a',
                        'libclang_rt.builtins-powerpc.a')
    text = text.replace('-mno-red-zone',
                        '-m32 -mbig-endian -mno-altivec -mno-vsx -msoft-float -mabi=ibmlongdouble -U__linux__ -U__linux')
    text = re.sub(
        r'^builtins=\$resource_dir/lib/linux/libclang_rt\.builtins-powerpc\.a$',
        'builtins=$(powerpc-elf-gcc -print-libgcc-file-name)',
        text, flags=re.M)

open(path, 'w').write(text)
