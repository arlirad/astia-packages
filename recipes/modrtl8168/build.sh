#!/bin/sh
set -eu
MODULE_DIR=rtl8168 MODULE_TARGET=rtl8168_module MODULE_FILE=rtl8168.km \
    sh "$(dirname "$0")/../common/build-kernel-module.sh"
