#!/bin/sh
set -eu
MODULE_DIR=udp MODULE_TARGET=udp_module MODULE_FILE=udp.km \
    sh "$(dirname "$0")/../common/build-kernel-module.sh"
