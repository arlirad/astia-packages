#!/bin/sh
# The headers are the release's include/astia tree; nothing to build.
set -eu

: "${SOURCE:?}"

test -f "$SOURCE/include/astia/api/syscalls.h"
