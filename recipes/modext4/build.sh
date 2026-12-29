#!/bin/sh
set -eu
MODULE_DIR=ext4 MODULE_TARGET=ext4_module MODULE_FILE=ext4.km \
    sh "$(dirname "$0")/../common/build-kernel-module.sh"
