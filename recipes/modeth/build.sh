#!/bin/sh
set -eu
MODULE_DIR=eth MODULE_TARGET=eth_module MODULE_FILE=eth.km \
    sh "$(dirname "$0")/../common/build-kernel-module.sh"
