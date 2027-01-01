#!/bin/sh
set -eu

: "${SOURCE:?}"

test -s "$SOURCE/htc_9271.fw"
test -s "$SOURCE/LICENCE.atheros_firmware"
