#!/usr/bin/env bash
# Deduplicate conflicting upstream packages, clone pinned plugins, and apply openwrt-custom/files.
set -euo pipefail

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
. "$SCRIPT_DIR/dependencies.conf"

echo "=== [OpenWrt-Custom] 清理冲突包、拉取定制插件并注入覆盖层 ==="

printf 'name\trepository\tcommit\n' > custom-dependencies.tsv
while IFS='|' read -r kind name url revision path; do
    [ "$kind" = feed ] || continue
    custom_record_dependency "$name"
done < <(custom_dependencies)

build_root=$(pwd -P)
for owned_path in pinned-sources/localclash-luci package/custom/luci-app-localclash; do
    if [ "$(readlink -m -- "$owned_path")" != "$build_root/$owned_path" ]; then
        echo "ERROR: Refusing unexpected symlink path: $owned_path" >&2
        exit 1
    fi
done

# 移除官方源中与 passwall_packages / mosdns 重复声明的包定义
rm -rf feeds/luci/applications/luci-app-passwall 2>/dev/null || true
rm -rf feeds/luci/applications/luci-app-mosdns 2>/dev/null || true
rm -rf feeds/packages/net/sing-box 2>/dev/null || true
rm -rf feeds/packages/net/mosdns 2>/dev/null || true
rm -rf feeds/packages/net/v2ray-geodata 2>/dev/null || true
./scripts/feeds update -i packages luci

# 克隆独立社区插件至 package/custom 目录
mkdir -p package/custom pinned-sources

rm -rf package/custom/luci-theme-argon package/custom/luci-app-argon-config
custom_clone_dependency luci-theme-argon
custom_clone_dependency luci-app-argon-config

rm -rf package/custom/luci-app-homeproxy
custom_clone_dependency homeproxy

rm -rf -- "$build_root/pinned-sources/localclash-luci"
custom_clone_dependency localclash-luci
localclash_source=pinned-sources/localclash-luci/openwrt/luci-app-localclash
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
echo "✔ 已导入 localClash (luci-app-localclash)"

rm -rf package/custom/autocore package/custom/default-settings
custom_clone_dependency autocore

# 设置默认主题为 Argon（OpenWrt 25.12 将默认主题声明在 luci-light 中）
for luci_mk in feeds/luci/collections/luci/Makefile feeds/luci/collections/luci-light/Makefile; do
    if [ -f "$luci_mk" ]; then
        sed -i 's/luci-theme-bootstrap/luci-theme-argon/g' "$luci_mk" 2>/dev/null || true
    fi
done
echo "✔ 默认主题已配置为 Argon"

if [ -n "${GITHUB_WORKSPACE:-}" ] && [ -d "$GITHUB_WORKSPACE/openwrt-custom/files" ]; then
    mkdir -p files
    cp -rf "$GITHUB_WORKSPACE/openwrt-custom/files/." files/
    echo "✔ 已注入 openwrt-custom/files 优化配置与 emmc-install 工具"
fi
