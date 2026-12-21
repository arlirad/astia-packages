#!/usr/bin/env python3
"""Adapt an upstream release build.sh to the i686 port.

The upstream projects carry x86_64 and aarch64 arms only.  This adds an i686
arm modelled on the existing ones and turns the x86_64-only -Ttext-segment
linker flag into the --image-base spelling lld accepts.
"""
import re
import sys

path = sys.argv[1]
text = open(path).read()
inserted = False

if not re.search(r'^\s*i686\)', text, re.M):
    match = re.search(r'^(\s*)\*\)', text, re.M)
    if match:
        indent = match.group(1)
        arm = f'''{indent}i686)
{indent}    target=${{ASTIA_TARGET:-i686-linux-gnu}}
{indent}    arch_flags=${{ASTIA_ARCH_CFLAGS:--mstackrealign}}
{indent}    builtins_glob=libclang_rt.builtins-i386.a
{indent}    builtins_name=libclang_rt.builtins-i386.a
{indent}    link_flags=-fuse-ld=lld
{indent}    static_link_flags=-fuse-ld=lld
{indent}    base_flag="-Wl,--image-base=${{ASTIA_IMAGE_BASE:-0x40000000}}"
{indent}    ;;
'''
        text = text[:match.start()] + arm + text[match.start():]
        inserted = True
    else:
        print(f'i686-upstream: no default arm in {path}')

text = text.replace('-Wl,-Ttext-segment=', '-Wl,--image-base=')

if not inserted:
    # No case statement to extend: retarget the single-architecture script.
    text = text.replace('target=${ASTIA_TARGET:-x86_64-unknown-elf}',
                        'target=${ASTIA_TARGET:-i686-linux-gnu}')
    text = text.replace('libclang_rt.builtins-x86_64.a',
                        'libclang_rt.builtins-i386.a')
    text = text.replace('-mno-red-zone', '-mstackrealign')

open(path, 'w').write(text)
