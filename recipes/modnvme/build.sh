#!/bin/sh
set -eu
MODULE_DIR=nvme MODULE_TARGET=nvme_module MODULE_FILE=nvme.km \
    sh "$(dirname "$0")/../common/build-kernel-module.sh"
