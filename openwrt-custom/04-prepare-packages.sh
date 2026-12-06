#!/usr/bin/env bash
# Record pinned feeds, clone pinned plugins (Maofan + autocore), and apply openwrt-custom/files.
set -euo pipefail

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
. "$SCRIPT_DIR/dependencies.conf"

echo "=== [OpenWrt-Custom] 拉取定制插件并注入覆盖层 ==="

printf 'name\trepository\tcommit\n' > custom-dependencies.tsv
while IFS='|' read -r kind name url revision path; do
    [ "$kind" = feed ] || continue
    custom_record_dependency "$name"
done < <(custom_dependencies)

build_root=$(pwd -P)
maofan_packages=(luci-theme-maofan luci-app-maofan maofan-data maofan-stun)
for owned_path in pinned-sources/luci-theme-maofan "${maofan_packages[@]/#/package/custom/}"; do
    if [ "$(readlink -m -- "$owned_path")" != "$build_root/$owned_path" ]; then
        echo "ERROR: Refusing unexpected symlink path: $owned_path" >&2
        exit 1
    fi
done

mkdir -p package/custom pinned-sources

# 克隆 Maofan 主题与仪表盘套件，校验 4 个子包后再写入 package/custom
rm -rf -- "$build_root/pinned-sources/luci-theme-maofan"
custom_clone_dependency luci-theme-maofan
for pkg in "${maofan_packages[@]}"; do
    pkg_src="pinned-sources/luci-theme-maofan/packages/$pkg"
    [ -f "$pkg_src/Makefile" ] || {
        echo "ERROR: Missing Maofan package Makefile: $pkg_src/Makefile" >&2
        exit 1
    }
    if ! grep -Eq "^PKG_NAME[[:space:]]*:=[[:space:]]*${pkg}[[:space:]]*$" "$pkg_src/Makefile"; then
        echo "ERROR: Locked luci-theme-maofan must provide PKG_NAME:=$pkg." >&2
        exit 1
    fi
done
for pkg in "${maofan_packages[@]}"; do
    rm -rf -- "$build_root/package/custom/$pkg"
    mkdir -p "package/custom/$pkg"
    cp -a "pinned-sources/luci-theme-maofan/packages/$pkg/." "package/custom/$pkg/"
done
echo "✔ 已导入 Maofan 套件 (luci-theme-maofan, luci-app-maofan, maofan-data, maofan-stun)"

rm -rf package/custom/autocore package/custom/default-settings
custom_clone_dependency autocore

if [ -n "${GITHUB_WORKSPACE:-}" ] && [ -d "$GITHUB_WORKSPACE/openwrt-custom/files" ]; then
    mkdir -p files
    cp -rf "$GITHUB_WORKSPACE/openwrt-custom/files/." files/
    echo "✔ 已注入 openwrt-custom/files 优化配置与 emmc-install 工具"
fi
