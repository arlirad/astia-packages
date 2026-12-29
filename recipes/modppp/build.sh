#!/bin/sh
set -eu
MODULE_DIR=ppp MODULE_TARGET=ppp_module MODULE_FILE=ppp.km \
    sh "$(dirname "$0")/../common/build-kernel-module.sh"
