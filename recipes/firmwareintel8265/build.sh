#!/bin/sh
# The pinned upstream files are fetched and checksum-verified by tools/repo.py.
set -eu

: "${SOURCE:?}"

test -s "$SOURCE/iwlwifi-8265-36.ucode"
test -s "$SOURCE/LICENCE.iwlwifi_firmware"
