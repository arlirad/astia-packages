#!/bin/sh
set -eu
MODULE_DIR=tcp MODULE_TARGET=tcp_module MODULE_FILE=tcp.km \
    sh "$(dirname "$0")/../common/build-kernel-module.sh"
