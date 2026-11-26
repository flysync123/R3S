#!/usr/bin/env bash
# Inject pinned third-party feeds for the OpenWrt Custom build.
set -euo pipefail

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
. "$SCRIPT_DIR/dependencies.conf"

echo "=== [OpenWrt-Custom] 配置扩展 Feeds 软件源 ==="

FEEDS_CONFIG=feeds.conf.default
if [ -f feeds.conf ]; then
    FEEDS_CONFIG=feeds.conf
fi
[ -f "$FEEDS_CONFIG" ] || { echo "ERROR: 未找到 OpenWrt feeds 配置。" >&2; exit 1; }

sed -i -E '/^src-[^[:space:]]+[[:space:]]+(passwall_packages|passwall|nikki|mosdns)[[:space:]]/d' "$FEEDS_CONFIG"
FEEDS_TEMP=$(mktemp "${FEEDS_CONFIG}.XXXXXX")
trap 'rm -f "$FEEDS_TEMP"' EXIT
while IFS='|' read -r kind name url revision path; do
    [ "$kind" = feed ] || continue
    printf 'src-git %s %s^%s\n' "$name" "$url" "$revision" >> "$FEEDS_TEMP"
done < <(custom_dependencies)
cat "$FEEDS_CONFIG" >> "$FEEDS_TEMP"
mv "$FEEDS_TEMP" "$FEEDS_CONFIG"

echo "✔ 已注入固定提交的 passwall_packages, mosdns 扩展源"
