#!/bin/sh
set -eu
MODULE_DIR=usb MODULE_TARGET=usb_module MODULE_FILE=usb.km \
    sh "$(dirname "$0")/../common/build-kernel-module.sh"
