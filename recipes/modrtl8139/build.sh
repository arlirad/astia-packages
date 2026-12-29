#!/bin/sh
set -eu
MODULE_DIR=rtl8139 MODULE_TARGET=rtl8139_module MODULE_FILE=rtl8139.km \
    sh "$(dirname "$0")/../common/build-kernel-module.sh"
