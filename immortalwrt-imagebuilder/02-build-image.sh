#!/usr/bin/env bash
# Assemble ImmortalWrt ImageBuilder firmware with immortalwrt-imagebuilder/files overlay.
set -euo pipefail

: "${GITHUB_WORKSPACE:?}"
: "${PROFILE:?}"
: "${PACKAGES:?}"
: "${ROOTFS_PARTSIZE:?}"

cd ib
make image PROFILE="$PROFILE" \
    PACKAGES="$PACKAGES" \
    ROOTFS_PARTSIZE="$ROOTFS_PARTSIZE" \
    FILES="$GITHUB_WORKSPACE/immortalwrt-imagebuilder/files"
