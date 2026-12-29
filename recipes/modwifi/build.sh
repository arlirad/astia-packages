#!/bin/sh
set -eu
MODULE_DIR=wifi MODULE_TARGET=wifi_module MODULE_FILE=wifi.km \
    sh "$(dirname "$0")/../common/build-kernel-module.sh"
