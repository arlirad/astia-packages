#!/bin/sh
# Meson is pure Python: install its source tree and a small launcher that
# runs it with the Astia Python interpreter.
set -eu

: "${SOURCE:?}" "${WORK:?}"

test -f "$SOURCE/meson.py"
test -f "$SOURCE/mesonbuild/mesonmain.py"

PYTHONDONTWRITEBYTECODE=1 python3 -S "$SOURCE/meson.py" --version >/dev/null

# Build outputs are sourced directly from the release; prepare an empty work
# directory for repo.py's staging step.
mkdir -p "$WORK"
find "$SOURCE" -type d -name __pycache__ -prune -exec rm -rf {} +

echo "meson: staged $(PYTHONDONTWRITEBYTECODE=1 python3 -S "$SOURCE/meson.py" --version)"
