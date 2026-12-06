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
NIKKI_URL="https://github.com/nikkinikki-org/OpenWrt-nikki/releases/download/v1.26.2/$NIKKI_TAR"
NIKKI_SHA256="b83536124b8823acc170cad2063ea7201a462c2e2f04e2235658d485d26bedfe"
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
VANTAGE_BASE="https://github.com/anothaDev/luci-theme-vantage/releases/download/v1.3.0"
while read -r expected_sha filename; do
    [ -n "$filename" ] || continue
    wget -q "$VANTAGE_BASE/$filename" -O "ib/packages/$filename"
    printf '%s  %s\n' "$expected_sha" "ib/packages/$filename" | sha256sum --check --strict
done <<'EOF'
1ae2d8ae0068a5e1285f6933477623cfd1a13898456fd46b2c5f57d7dd032733 luci-theme-vantage-1.3.0-r1.apk
fd186cec43cf0d943cee14acd7c05d0a9f51dc80308b7d06d76c1bb7eb97c951 luci-app-vantage-1.3.0-r1.apk
4426015d60b15e085e21bf5c2263f80e70d92fd225f170c7b738d477950d4e3b luci-app-vantage-aps-1.3.0-r1.apk
d4fb69c6e100cd94f5ece8cb579717fafbfcb99e21f7823492534593003e22a0 luci-app-vantage-traffic-1.3.0-r1.apk
3d9d30e2d135a8cb773e02ffa24a2d12444074ac231eb125b87558aca7e10b2c luci-i18n-vantage-theme-zh-cn-1.3.0-r1.apk
17f7d0252578f08cd752091588a503c139db8dd4d612cad9048120fb1ef6a6be luci-i18n-vantage-zh-cn-1.3.0-r1.apk
e78c879c15f14a9339d20d3bf2253aae4c1d0da1ec5f4255949a9b681ddc7632 luci-i18n-vantage-aps-zh-cn-1.3.0-r1.apk
8afe68dbea0b097c54f7096dd894461cb4d7e90ab02046c82f76f83efa8cc767 luci-i18n-vantage-traffic-zh-cn-1.3.0-r1.apk
EOF

# 清理预置索引以便打包时重建 packages.adb
rm -f ib/packages/packages.adb

# 3. 准备叠加目录 ib-files，并注入锁定校验的 Maofan 主题/仪表盘与 arm64 STUN 探针
rm -rf ib-files
mkdir -p ib-files
if [ -d "$GITHUB_WORKSPACE/immortalwrt-imagebuilder/files" ]; then
    cp -a "$GITHUB_WORKSPACE/immortalwrt-imagebuilder/files/." ib-files/
fi

MAOFAN_BASE="https://github.com/huladabang/luci-theme-maofan/releases/download/v1.1.0"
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
bd2e4e2fabc219f240cea13edc7bd4affed1104211f061ab1f8ccfa4f0a65a3f luci-theme-maofan_1.1.0-r1_all.ipk
deb1ca0ed72954df56b28ef981d3fcd02d14fbfed62888cf98728d8d823bdf92 luci-app-maofan_1.1.0-r1_all.ipk
a1022886feebe2526b8891469f2490290604c8167e45019b06e35a107080dfca maofan-data_1.1.0-r1_all.ipk
EOF

MAOFAN_STUN_SHA256="c99429dda98fff146ed11ab6023f045c865ec231b215c692a160f111f13c8480"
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
