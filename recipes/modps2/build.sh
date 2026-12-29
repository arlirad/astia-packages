#!/bin/sh
set -eu
MODULE_DIR=ps2 MODULE_TARGET=ps2_module MODULE_FILE=ps2.km \
    sh "$(dirname "$0")/../common/build-kernel-module.sh"
