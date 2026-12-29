#!/bin/sh
set -eu
MODULE_DIR=virtio-blk MODULE_TARGET=virtio_blk_module MODULE_FILE=virtio_blk.km \
    sh "$(dirname "$0")/../common/build-kernel-module.sh"
