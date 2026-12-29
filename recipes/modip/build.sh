#!/bin/sh
set -eu
MODULE_DIR=ip MODULE_TARGET=ip_module MODULE_FILE=ip.km \
    sh "$(dirname "$0")/../common/build-kernel-module.sh"
