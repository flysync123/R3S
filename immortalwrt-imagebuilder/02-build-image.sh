#!/usr/bin/env bash
# Assemble ImmortalWrt ImageBuilder firmware with staged ib-files (or immortalwrt-imagebuilder/files) overlay.
set -euo pipefail

: "${GITHUB_WORKSPACE:?}"
: "${PROFILE:?}"
: "${PACKAGES:?}"
: "${ROOTFS_PARTSIZE:?}"

FILES_DIR="$GITHUB_WORKSPACE/immortalwrt-imagebuilder/files"
if [ -d "$GITHUB_WORKSPACE/ib-files" ]; then
    FILES_DIR="$GITHUB_WORKSPACE/ib-files"
fi

cd ib
make image PROFILE="$PROFILE" \
    PACKAGES="$PACKAGES" \
    ROOTFS_PARTSIZE="$ROOTFS_PARTSIZE" \
    FILES="$FILES_DIR"
