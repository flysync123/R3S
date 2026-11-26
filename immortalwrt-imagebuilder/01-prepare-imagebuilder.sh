#!/usr/bin/env bash
# Download and verify ImmortalWrt ImageBuilder, official buildinfo, and pinned localClash APK.
set -euo pipefail

: "${VERSION:?}"
: "${TARGET:?}"
: "${SUBTARGET:?}"
: "${GITHUB_ENV:?}"

IB_BASE="https://downloads.immortalwrt.org/releases/$VERSION/targets/$TARGET/$SUBTARGET"
IB_ARCHIVE="immortalwrt-imagebuilder-$VERSION-$TARGET-$SUBTARGET.Linux-x86_64.tar.zst"
IB_URL="$IB_BASE/$IB_ARCHIVE"

wget -q "$IB_URL" -O "$IB_ARCHIVE"
wget -q "$IB_BASE/sha256sums" -O imagebuilder-official-sha256sums
awk -v filename="$IB_ARCHIVE" '$2 == filename || $2 == "*" filename {print; found++} END {if (found != 1) exit 1}' \
    imagebuilder-official-sha256sums > imagebuilder.sha256
sha256sum --check --strict imagebuilder.sha256

tar -I zstd -xf "$IB_ARCHIVE"
mv "${IB_ARCHIVE%.tar.zst}" ib

# 注入锁定版本的 localClash APK，并清理预置索引以便打包时重建 packages.adb
mkdir -p ib/packages
LOCALCLASH_APK="luci-app-localclash-0.100-r1.apk"
LOCALCLASH_APK_URL="https://github.com/qoli/localclash-luci/releases/download/v0.100/$LOCALCLASH_APK"
LOCALCLASH_APK_SHA256="b0056b9ca955eab217cca7adb9cbdddc9ac53efa796e760f640a2987ab024010"
wget -q "$LOCALCLASH_APK_URL" -O "ib/packages/$LOCALCLASH_APK"
printf '%s  %s\n' "$LOCALCLASH_APK_SHA256" "ib/packages/$LOCALCLASH_APK" | sha256sum --check --strict
rm -f ib/packages/packages.adb

# ImageBuilder 不会重新生成官方构建记录；另存并校验其基准信息。
mkdir -p imagebuilder-buildinfo
for metadata in config.buildinfo feeds.buildinfo version.buildinfo; do
    wget -q "$IB_BASE/$metadata" -O "imagebuilder-buildinfo/$metadata"
    awk -v filename="$metadata" '$2 == filename || $2 == "*" filename {print; found++} END {if (found != 1) exit 1}' \
        imagebuilder-official-sha256sums >> imagebuilder-buildinfo/sha256sums
done
(cd imagebuilder-buildinfo && sha256sum --check --strict sha256sums)

echo "IB_URL=$IB_URL" >> "$GITHUB_ENV"
