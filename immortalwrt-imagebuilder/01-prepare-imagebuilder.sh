#!/usr/bin/env bash
# Download and verify ImmortalWrt ImageBuilder, official buildinfo, and pinned Nikki/Vantage/Maofan assets.
set -euo pipefail

: "${VERSION:?}"
: "${TARGET:?}"
: "${SUBTARGET:?}"
: "${GITHUB_ENV:?}"
: "${GITHUB_WORKSPACE:?}"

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

mkdir -p ib/packages

# 1. 注入锁定版本的 Nikki + Mihomo Meta APK 包
NIKKI_TAR="nikki_aarch64_generic-openwrt-25.12.tar.gz"
NIKKI_URL="https://github.com/nikkinikki-org/OpenWrt-nikki/releases/download/v1.27.0/$NIKKI_TAR"
NIKKI_SHA256="49085757e0ed11c1d380cd3e56a386295c6fd15addf6b677b467e89af2406362"
wget -q "$NIKKI_URL" -O "$NIKKI_TAR"
printf '%s  %s\n' "$NIKKI_SHA256" "$NIKKI_TAR" | sha256sum --check --strict
nikki_tmp=$(mktemp -d)
trap 'rm -rf "$nikki_tmp"' EXIT
tar -xzf "$NIKKI_TAR" -C "$nikki_tmp"
for pattern in 'nikki-*.apk' 'luci-app-nikki-*.apk' 'luci-i18n-nikki-zh-cn-*.apk' 'mihomo-meta-*.apk'; do
    matched=("$nikki_tmp"/$pattern)
    [ -f "${matched[0]}" ] || { echo "ERROR: Missing $pattern in $NIKKI_TAR" >&2; exit 1; }
    cp -a "${matched[@]}" ib/packages/
done

# 2. 注入锁定版本的 Vantage 套件 APK 包
VANTAGE_BASE="https://github.com/anothaDev/luci-theme-vantage/releases/download/v1.5.2"
while read -r expected_sha filename; do
    [ -n "$filename" ] || continue
    wget -q "$VANTAGE_BASE/$filename" -O "ib/packages/$filename"
    printf '%s  %s\n' "$expected_sha" "ib/packages/$filename" | sha256sum --check --strict
done <<'EOF'
13920bb86b6c0df0257d7eafe1c3def40fbfcfb49be5316b9d4e2f670aefb4cc luci-theme-vantage-1.5.2-r1.apk
7da35eae879d03ac2e1809831f726d035a68f40c68f3ab4f7111521b6389c5e9 luci-app-vantage-1.5.2-r1.apk
53fd744d30e4bc6987978017bf7761dcd8067a2865738d91688c90aef7263733 luci-app-vantage-aps-1.5.2-r1.apk
eff2171676337dc9450609bdf76fcf25cc2cc5946a64b806210581cbfe91f737 luci-app-vantage-traffic-1.5.2-r1.apk
1de940d9d972648ceda502180fed7d31dccaee5e8070fc0005ca2c4c485ebb23 luci-i18n-vantage-theme-zh-cn-1.5.2-r1.apk
10059c43d69c89ec0b6f42b4ccb864e3e4c7806e514d41e85109ed4e5d1fe799 luci-i18n-vantage-zh-cn-1.5.2-r1.apk
4b97d3d340b2b3151d42d403abe9b6abbb8af80c24e942bc6fec89e5febbb79a luci-i18n-vantage-aps-zh-cn-1.5.2-r1.apk
a8227fb0a922757c0f3a9b4df1c88d34b089e4a26b10ed88eb719be67d786bc7 luci-i18n-vantage-traffic-zh-cn-1.5.2-r1.apk
EOF

# 清理预置索引以便打包时重建 packages.adb
rm -f ib/packages/packages.adb

# 3. 准备叠加目录 ib-files，并注入锁定校验的 Maofan 主题/仪表盘与 arm64 STUN 探针
rm -rf ib-files
mkdir -p ib-files
if [ -d "$GITHUB_WORKSPACE/immortalwrt-imagebuilder/files" ]; then
    cp -a "$GITHUB_WORKSPACE/immortalwrt-imagebuilder/files/." ib-files/
fi

MAOFAN_BASE="https://github.com/huladabang/luci-theme-maofan/releases/download/v1.3.6"
maofan_tmp="$nikki_tmp/maofan"
mkdir -p "$maofan_tmp"
while read -r expected_sha filename; do
    [ -n "$filename" ] || continue
    wget -q "$MAOFAN_BASE/$filename" -O "$maofan_tmp/$filename"
    printf '%s  %s\n' "$expected_sha" "$maofan_tmp/$filename" | sha256sum --check --strict
    if tar -tzf "$maofan_tmp/$filename" ./data.tar.gz >/dev/null 2>&1; then
        tar -xzOf "$maofan_tmp/$filename" ./data.tar.gz | tar -xzf - -C ib-files
    else
        ar p "$maofan_tmp/$filename" data.tar.gz | tar -xzf - -C ib-files
    fi
done <<'EOF'
c6063ead656a35151df47ec7c272f158f8c9a1d27fd4d1ddc7e219c5b6c838e5 luci-theme-maofan_1.3.6-r1_all.ipk
a78a955ade40b12c0d467ce527cd746d9c59503623ff79eaa766dea6a4bf73a2 luci-app-maofan_1.3.6-r1_all.ipk
010d88a30b73f6dbc52a0f0ab46f42af6e3569407f574fd6b37b65224230db9f maofan-data_1.3.6-r1_all.ipk
EOF

MAOFAN_STUN_SHA256="e6497494610f0acac4e0a36a36ee91b84889eea4edff85dc61e28d0237bbca15"
mkdir -p ib-files/usr/libexec
wget -q "$MAOFAN_BASE/maofan-stun-linux-arm64" -O ib-files/usr/libexec/maofan-stun
printf '%s  %s\n' "$MAOFAN_STUN_SHA256" "ib-files/usr/libexec/maofan-stun" | sha256sum --check --strict
chmod 0755 ib-files/usr/libexec/maofan-stun

mkdir -p ib-files/etc/uci-defaults
cat > ib-files/etc/uci-defaults/31-maofan-enable <<'EOF'
#!/bin/sh
[ -x /etc/init.d/maofan-collector ] && /etc/init.d/maofan-collector enable >/dev/null 2>&1 || true
exit 0
EOF
chmod 0755 ib-files/etc/uci-defaults/31-maofan-enable

# ImageBuilder 不会重新生成官方构建记录；另存并校验其基准信息。
mkdir -p imagebuilder-buildinfo
for metadata in config.buildinfo feeds.buildinfo version.buildinfo; do
    wget -q "$IB_BASE/$metadata" -O "imagebuilder-buildinfo/$metadata"
    awk -v filename="$metadata" '$2 == filename || $2 == "*" filename {print; found++} END {if (found != 1) exit 1}' \
        imagebuilder-official-sha256sums >> imagebuilder-buildinfo/sha256sums
done
(cd imagebuilder-buildinfo && sha256sum --check --strict sha256sums)

echo "IB_URL=$IB_URL" >> "$GITHUB_ENV"
