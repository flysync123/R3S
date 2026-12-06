#!/usr/bin/env bash
# Generate ImmortalWrt Source .config, expand dependencies, and verify requested items.
set -euo pipefail

TARGET=${TARGET:-rockchip}
SUBTARGET=${SUBTARGET:-armv8}
PROFILE=${PROFILE:-friendlyarm_nanopi-r3s}
ROOTFS_PARTSIZE=${ROOTFS_PARTSIZE:-4096}

for value in "$TARGET" "$SUBTARGET" "$PROFILE"; do
    [[ "$value" =~ ^[a-zA-Z0-9_-]+$ ]] || { echo "ERROR: 非法目标配置: $value" >&2; exit 1; }
done
[[ "$ROOTFS_PARTSIZE" =~ ^[1-9][0-9]*$ ]] && [ "$ROOTFS_PARTSIZE" -ge 128 ] || {
    echo "ERROR: ROOTFS_PARTSIZE 必须是至少 128 MiB 的整数。" >&2
    exit 1
}

cat > .config <<EOF
CONFIG_TARGET_${TARGET}=y
CONFIG_TARGET_${TARGET}_${SUBTARGET}=y
CONFIG_TARGET_${TARGET}_${SUBTARGET}_DEVICE_${PROFILE}=y
CONFIG_TARGET_ROOTFS_PARTSIZE=${ROOTFS_PARTSIZE}
CONFIG_DEVEL=y
CONFIG_USE_MOLD=y
CONFIG_CCACHE=y
CONFIG_PACKAGE_luci=y
CONFIG_PACKAGE_luci-i18n-base-zh-cn=y
CONFIG_LUCI_LANG_zh_Hans=y
CONFIG_PACKAGE_luci-theme-bootstrap=y
CONFIG_PACKAGE_luci-theme-maofan=y
CONFIG_PACKAGE_luci-app-maofan=y
CONFIG_PACKAGE_maofan-data=y
CONFIG_PACKAGE_maofan-stun=y
CONFIG_PACKAGE_luci-theme-vantage=y
CONFIG_PACKAGE_luci-app-vantage=y
CONFIG_PACKAGE_luci-app-vantage-aps=y
CONFIG_PACKAGE_luci-app-vantage-traffic=y
CONFIG_PACKAGE_luci-i18n-vantage-theme-zh-cn=y
CONFIG_PACKAGE_luci-i18n-vantage-zh-cn=y
CONFIG_PACKAGE_luci-i18n-vantage-aps-zh-cn=y
CONFIG_PACKAGE_luci-i18n-vantage-traffic-zh-cn=y
CONFIG_PACKAGE_dnsmasq=n
CONFIG_PACKAGE_dnsmasq-full=y
CONFIG_PACKAGE_nikki=y
CONFIG_PACKAGE_luci-app-nikki=y
CONFIG_PACKAGE_luci-i18n-nikki-zh-cn=y
CONFIG_PACKAGE_mihomo-meta=y
CONFIG_PACKAGE_ucode-mod-digest=y
CONFIG_PACKAGE_yq=y
CONFIG_PACKAGE_luci-app-natmap=y
CONFIG_PACKAGE_luci-i18n-natmap-zh-cn=y
CONFIG_PACKAGE_luci-proto-wireguard=y
CONFIG_PACKAGE_kmod-wireguard=y
CONFIG_PACKAGE_luci-app-librespeed=y
CONFIG_PACKAGE_librespeed-cli=y
CONFIG_PACKAGE_librespeed-go=y
CONFIG_PACKAGE_luci-app-ttyd=y
CONFIG_PACKAGE_luci-i18n-ttyd-zh-cn=y
CONFIG_PACKAGE_ttyd=y
CONFIG_PACKAGE_zram-swap=y
CONFIG_PACKAGE_kmod-tcp-bbr=y
CONFIG_PACKAGE_kmod-r8169=y
CONFIG_PACKAGE_r8169-firmware=y
CONFIG_PACKAGE_kmod-gpio-button-hotplug=y
CONFIG_PACKAGE_kmod-nft-offload=y
CONFIG_PACKAGE_kmod-nft-tproxy=y
CONFIG_PACKAGE_kmod-nft-socket=y
CONFIG_PACKAGE_kmod-tun=y
CONFIG_PACKAGE_kmod-inet-diag=y
CONFIG_PACKAGE_coremark=y
CONFIG_PACKAGE_luci-app-cpufreq=y
CONFIG_PACKAGE_luci-i18n-cpufreq-zh-cn=y
CONFIG_PACKAGE_luci-app-nlbwmon=y
CONFIG_PACKAGE_luci-i18n-nlbwmon-zh-cn=y
CONFIG_PACKAGE_htop=y
CONFIG_PACKAGE_curl=y
CONFIG_PACKAGE_fdisk=y
CONFIG_PACKAGE_e2fsprogs=y
CONFIG_PACKAGE_partx-utils=y
CONFIG_PACKAGE_zstd=y
CONFIG_PACKAGE_fwtool=y
CONFIG_PACKAGE_jsonfilter=y
CONFIG_PACKAGE_autocore=y
CONFIG_PACKAGE_default-settings-chn=y
CONFIG_PACKAGE_luci-app-openclash=n
CONFIG_PACKAGE_docker=n
CONFIG_PACKAGE_dockerd=n
CONFIG_PACKAGE_irqbalance=n
EOF

cp .config .config.requested
make defconfig

missing=0
while IFS= read -r option; do
    case "$option" in
        CONFIG_*=y|CONFIG_TARGET_ROOTFS_PARTSIZE=*)
            if ! grep -Fqx -- "$option" .config; then
                printf 'Required configuration was dropped or changed: %s\n' "$option" >&2
                missing=1
            fi
            ;;
        CONFIG_*=n)
            enabled="${option%=n}=y"
            if grep -Fqx -- "$enabled" .config; then
                printf 'Excluded configuration was unexpectedly enabled: %s\n' "$enabled" >&2
                missing=1
            fi
            ;;
    esac
done < .config.requested
exit "$missing"
