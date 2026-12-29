#!/bin/sh
# The pinned upstream files are fetched and checksum-verified by tools/repo.py.
set -eu

: "${SOURCE:?}"

test -s "$SOURCE/rtl8192cufw.bin"
test -s "$SOURCE/LICENCE.rtlwifi_firmware.txt"
