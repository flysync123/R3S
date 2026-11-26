#!/usr/bin/env bash
# Import pinned localClash plugin and copy immortalwrt-source/files overlay into openwrt tree.
set -euo pipefail

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
. "$SCRIPT_DIR/dependencies.conf"

build_root=$(pwd -P)
for owned_path in pinned-sources/localclash-luci package/custom/luci-app-localclash; do
    if [ "$(readlink -m -- "$owned_path")" != "$build_root/$owned_path" ]; then
        echo "ERROR: Refusing unexpected symlink path: $owned_path" >&2
        exit 1
    fi
done

entry=$(immortalwrt_source_find_dependency localclash-luci)
IFS='|' read -r _name url revision path <<< "$entry"

mkdir -p pinned-sources package/custom
rm -rf -- "$build_root/$path"
git clone --depth 1 --no-checkout "$url" "$path"
git -C "$path" fetch --depth 1 origin "$revision"
git -C "$path" -c advice.detachedHead=false checkout --detach "$revision"
actual=$(git -C "$path" rev-parse HEAD)
if [ "$actual" != "$revision" ]; then
    echo "ERROR: localclash-luci expected $revision, found $actual." >&2
    exit 1
fi

localclash_source="$path/openwrt/luci-app-localclash"
for required in Makefile root/etc/config/localclash root/usr/libexec/rpcd/localclash; do
    [ -f "$localclash_source/$required" ] || {
        echo "ERROR: Missing localclash package file: $localclash_source/$required" >&2
        exit 1
    }
done
if ! grep -Eq '^PKG_NAME[[:space:]]*:=[[:space:]]*luci-app-localclash[[:space:]]*$' "$localclash_source/Makefile"; then
    echo "ERROR: Locked localclash-luci must provide PKG_NAME:=luci-app-localclash." >&2
    exit 1
fi

rm -rf -- "$build_root/package/custom/luci-app-localclash"
mkdir -p package/custom/luci-app-localclash
cp -a "$localclash_source/." package/custom/luci-app-localclash/
echo "✔ 已导入 localClash (luci-app-localclash) 至 package/custom/luci-app-localclash"

if [ -n "${GITHUB_WORKSPACE:-}" ] && [ -d "$GITHUB_WORKSPACE/immortalwrt-source/files" ]; then
    mkdir -p files
    cp -rf "$GITHUB_WORKSPACE/immortalwrt-source/files/." files/
    echo "✔ 已注入 immortalwrt-source/files 优化配置与 emmc-install 工具"
fi
