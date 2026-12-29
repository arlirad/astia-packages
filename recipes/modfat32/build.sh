#!/bin/sh
set -eu
MODULE_DIR=fat32 MODULE_TARGET=fat_module MODULE_FILE=fat.km \
    sh "$(dirname "$0")/../common/build-kernel-module.sh"
