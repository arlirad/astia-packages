#!/usr/bin/env python3
"""Adapt an upstream release build.sh to the riscv64 port.

The upstream projects carry x86_64/aarch64 (and a few more) arms only.  This
adds a riscv64 arm modelled on the existing ones and falls back to the
riscv64 GNU toolchain's libgcc for the compiler runtime (clang ships no
riscv64 builtins here).  Static images are linked at the port's user image
base, the canonical high half of Sv39.
"""
import re
import sys

path = sys.argv[1]
text = open(path).read()
inserted = False

if not re.search(r'^\s*riscv64\)', text, re.M):
    match = re.search(r'^(\s*)\*\)', text, re.M)
    if match:
        indent = match.group(1)
        riscv = f'''{indent}riscv64)
{indent}    target=${{ASTIA_TARGET:-riscv64-unknown-elf}}
{indent}    arch_flags=${{ASTIA_ARCH_CFLAGS:--march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0}}
{indent}    builtins_glob=libclang_rt.builtins-riscv64.a
{indent}    builtins_name=libclang_rt.builtins-riscv64.a
{indent}    link_flags=-fuse-ld=lld
{indent}    static_link_flags=-fuse-ld=lld
{indent}    base_flag="-Wl,--image-base=${{ASTIA_IMAGE_BASE:-0xFFFFFFC000000000}}"
{indent}    ;;
'''
        text = text[:match.start()] + riscv + text[match.start():]
        inserted = True
    else:
        print(f'riscv64-upstream: no default arm in {path}')

# clang ships no riscv64 builtins here; the cross libgcc is the runtime.
fallback = '''if [ -z "$builtins" ] && [ "$arch" = riscv64 ] &&
    command -v riscv64-linux-gnu-gcc >/dev/null 2>&1; then
    builtins=$(riscv64-linux-gnu-gcc -print-libgcc-file-name)
fi
'''
match = re.search(
    r'if \[ -z "\$builtins" \] && \[ "\$arch" = aarch64 \]; then\n(?:.*\n)*?fi\n',
    text)
if match and 'arch" = riscv64' not in text:
    text = text[:match.end()] + fallback + text[match.end():]

# The prebuilt libc.so leaves the 128-bit long-double helpers to the
# program; every dynamic link needs them allowed unresolved.
text = text.replace('-Wl,-Bdynamic',
                    '-Wl,-Bdynamic -Wl,--allow-shlib-undefined')

if not inserted:
    # No case statement to extend: retarget the single-architecture script.
    text = text.replace('target=${ASTIA_TARGET:-x86_64-unknown-elf}',
                        'target=${ASTIA_TARGET:-riscv64-unknown-elf}')
    text = text.replace('libclang_rt.builtins-x86_64.a',
                        'libclang_rt.builtins-riscv64.a')
    text = text.replace('-mno-red-zone',
                        '-march=rv64gc_zicsr_zifencei_zicntr -mabi=lp64d -mcmodel=medany -msmall-data-limit=0')
    text = text.replace('-Wl,-Ttext-segment=0x40000000',
                        '-Wl,--image-base=0xFFFFFFC000000000')
    text = text.replace('-Wl,-Ttext-segment=',
                        '-Wl,--image-base=')
    text = re.sub(
        r'^builtins=\$resource_dir/lib/linux/libclang_rt\.builtins-riscv64\.a$',
        'builtins=$(riscv64-linux-gnu-gcc -print-libgcc-file-name)',
        text, flags=re.M)

open(path, 'w').write(text)
