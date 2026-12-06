#!/usr/bin/env bash
# Inject pinned nikki/vantage feeds, import Maofan packages, and copy immortalwrt-source/files overlay.
set -euo pipefail

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
. "$SCRIPT_DIR/dependencies.conf"

# 1. 注入固定提交的 nikki / vantage feeds
FEEDS_CONFIG=feeds.conf.default
if [ -f feeds.conf ]; then
    FEEDS_CONFIG=feeds.conf
fi
if [ -f "$FEEDS_CONFIG" ]; then
    sed -i -E '/^src-[^[:space:]]+[[:space:]]+(nikki|vantage)[[:space:]]/d' "$FEEDS_CONFIG"
    FEEDS_TEMP=$(mktemp "${FEEDS_CONFIG}.XXXXXX")
    trap 'rm -f "$FEEDS_TEMP"' EXIT
    while IFS='|' read -r kind name url revision path; do
        [ "$kind" = feed ] || continue
        printf 'src-git %s %s^%s\n' "$name" "$url" "$revision" >> "$FEEDS_TEMP"
    done < <(immortalwrt_source_dependencies)
    cat "$FEEDS_CONFIG" >> "$FEEDS_TEMP"
    mv "$FEEDS_TEMP" "$FEEDS_CONFIG"
    echo "✔ 已注入固定提交的 nikki, vantage 扩展源"
fi

# 2. 导入 Maofan 主题与仪表盘套件
build_root=$(pwd -P)
maofan_packages=(luci-theme-maofan luci-app-maofan maofan-data maofan-stun)
for owned_path in pinned-sources/luci-theme-maofan "${maofan_packages[@]/#/package/custom/}"; do
    if [ "$(readlink -m -- "$owned_path")" != "$build_root/$owned_path" ]; then
        echo "ERROR: Refusing unexpected symlink path: $owned_path" >&2
        exit 1
    fi
done

entry=$(immortalwrt_source_find_dependency luci-theme-maofan)
IFS='|' read -r _kind _name url revision path <<< "$entry"

mkdir -p pinned-sources package/custom
rm -rf -- "$build_root/$path"
git clone --depth 1 --no-checkout "$url" "$path"
git -C "$path" fetch --depth 1 origin "$revision"
git -C "$path" -c advice.detachedHead=false checkout --detach "$revision"
actual=$(git -C "$path" rev-parse HEAD)
if [ "$actual" != "$revision" ]; then
    echo "ERROR: luci-theme-maofan expected $revision, found $actual." >&2
    exit 1
fi

for pkg in "${maofan_packages[@]}"; do
    pkg_src="$path/packages/$pkg"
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
    cp -a "$path/packages/$pkg/." "package/custom/$pkg/"
done
echo "✔ 已导入 Maofan 套件 (luci-theme-maofan, luci-app-maofan, maofan-data, maofan-stun)"

if [ -n "${GITHUB_WORKSPACE:-}" ] && [ -d "$GITHUB_WORKSPACE/immortalwrt-source/files" ]; then
    mkdir -p files
    cp -rf "$GITHUB_WORKSPACE/immortalwrt-source/files/." files/
    echo "✔ 已注入 immortalwrt-source/files 优化配置与 emmc-install 工具"
fi
