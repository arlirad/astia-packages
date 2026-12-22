#!/usr/bin/env python3
"""Adapt an upstream release build.sh to the armv7 port.

The upstream projects carry x86_64 and aarch64 arms only.  This adds an
armv7 arm modelled on the existing ones, turns the x86_64-only
-Ttext-segment linker flag into the --image-base spelling lld accepts, and
falls back to the arm-none-eabi libgcc for the compiler runtime.
"""
import re
import sys

path = sys.argv[1]
text = open(path).read()
inserted = False

if not re.search(r'^\s*armv7\)', text, re.M):
    match = re.search(r'^(\s*)\*\)', text, re.M)
    if match:
        indent = match.group(1)
        arm = f'''{indent}armv7)
{indent}    target=${{ASTIA_TARGET:-armv7-linux-gnueabihf}}
{indent}    arch_flags=${{ASTIA_ARCH_CFLAGS:--march=armv7-a -marm -mfloat-abi=soft}}
{indent}    builtins_glob=libclang_rt.builtins-arm.a
{indent}    builtins_name=libclang_rt.builtins-arm.a
{indent}    link_flags=-fuse-ld=lld
{indent}    static_link_flags=-fuse-ld=lld
{indent}    base_flag="-Wl,--image-base=${{ASTIA_IMAGE_BASE:-0x00010000}}"
{indent}    ;;
'''
        text = text[:match.start()] + arm + text[match.start():]
        inserted = True
    else:
        print(f'armv7-upstream: no default arm in {path}')

text = text.replace('-Wl,-Ttext-segment=', '-Wl,--image-base=')

if not inserted:
    # No case statement to extend: retarget the single-architecture script.
    text = text.replace('target=${ASTIA_TARGET:-x86_64-unknown-elf}',
                        'target=${ASTIA_TARGET:-armv7-linux-gnueabihf}')
    text = text.replace('libclang_rt.builtins-x86_64.a',
                        'libclang_rt.builtins-arm.a')
    text = text.replace('-mno-red-zone',
                        '-march=armv7-a -marm -mfloat-abi=soft')

# clang ships no arm builtins here; arm-none-eabi libgcc is the runtime.
fallback = '''if [ -z "$builtins" ] && [ "$arch" = armv7 ] &&
    command -v arm-none-eabi-gcc >/dev/null 2>&1; then
    builtins=$(arm-none-eabi-gcc -print-libgcc-file-name)
fi
'''
match = re.search(
    r'if \[ -z "\$builtins" \] && \[ "\$arch" = aarch64 \]; then\n(?:.*\n)*?fi\n',
    text)
if match:
    text = text[:match.end()] + fallback + text[match.end():]
elif 'builtins_glob' not in text:
    text = text.replace(
        'builtins=$resource_dir/lib/linux/libclang_rt.builtins-arm.a',
        'builtins=$(arm-none-eabi-gcc -print-libgcc-file-name)')

open(path, 'w').write(text)
