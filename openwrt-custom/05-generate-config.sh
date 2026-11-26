#!/usr/bin/env bash
# Generate OpenWrt Custom .config, expand dependencies, and verify requested items.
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

echo "=== [OpenWrt-Custom] 生成 NanoPi R3S .config 配置文件 ==="

cat > .config <<EOF
# 1. 目标平台与芯片架构 (Rockchip RK3566 / ARMv8 / NanoPi R3S)
CONFIG_TARGET_${TARGET}=y
CONFIG_TARGET_${TARGET}_${SUBTARGET}=y
CONFIG_TARGET_${TARGET}_${SUBTARGET}_DEVICE_${PROFILE}=y
CONFIG_TARGET_ROOTFS_PARTSIZE=${ROOTFS_PARTSIZE}

# 2. 编译优化
CONFIG_DEVEL=y
CONFIG_USE_MOLD=y
CONFIG_CCACHE=y

# 3. Web UI 与 Argon 中文界面
CONFIG_PACKAGE_luci=y
CONFIG_PACKAGE_luci-theme-argon=y
CONFIG_PACKAGE_luci-app-argon-config=y
CONFIG_PACKAGE_luci-i18n-base-zh-cn=y
CONFIG_PACKAGE_luci-i18n-argon-config-zh-cn=y
CONFIG_LUCI_LANG_zh_Hans=y
CONFIG_PACKAGE_autocore-arm=y

# 4. 代理分流、DNS 与网络工具
CONFIG_PACKAGE_dnsmasq=n
CONFIG_PACKAGE_dnsmasq-full=y
CONFIG_PACKAGE_luci-app-homeproxy=y
CONFIG_PACKAGE_luci-i18n-homeproxy-zh-cn=y
CONFIG_PACKAGE_sing-box=y
CONFIG_PACKAGE_luci-app-localclash=y
CONFIG_PACKAGE_luci-app-mosdns=y
CONFIG_PACKAGE_luci-i18n-mosdns-zh-cn=y
CONFIG_PACKAGE_mosdns=y
CONFIG_PACKAGE_v2ray-geoip=y
CONFIG_PACKAGE_v2ray-geosite=y
CONFIG_PACKAGE_geo2txt=y
CONFIG_PACKAGE_ucode-mod-digest=y
CONFIG_PACKAGE_yq=y
CONFIG_PACKAGE_luci-app-natmap=y
CONFIG_PACKAGE_luci-i18n-natmap-zh-cn=y
CONFIG_PACKAGE_luci-proto-wireguard=y
CONFIG_PACKAGE_kmod-wireguard=y

# 5. 1GB 内存抗 OOM 与内核加速驱动
CONFIG_PACKAGE_zram-swap=y
CONFIG_PACKAGE_kmod-tcp-bbr=y
CONFIG_PACKAGE_kmod-nft-offload=y
CONFIG_PACKAGE_kmod-nft-tproxy=y
CONFIG_PACKAGE_kmod-nft-socket=y
CONFIG_PACKAGE_kmod-tun=y
CONFIG_PACKAGE_kmod-dummy=y
CONFIG_PACKAGE_kmod-inet-diag=y
CONFIG_PACKAGE_kmod-r8169=y
CONFIG_PACKAGE_r8169-firmware=y
CONFIG_PACKAGE_kmod-gpio-button-hotplug=y
CONFIG_PACKAGE_coremark=y

# 6. 流量统计与 Web 终端
CONFIG_PACKAGE_luci-app-nlbwmon=y
CONFIG_PACKAGE_luci-i18n-nlbwmon-zh-cn=y
CONFIG_PACKAGE_nlbwmon=y
CONFIG_PACKAGE_luci-app-ttyd=y
CONFIG_PACKAGE_luci-i18n-ttyd-zh-cn=y
CONFIG_PACKAGE_ttyd=y

# 7. SSL 证书（统一 OpenSSL 后端）、终端与分区工具
CONFIG_PACKAGE_ca-bundle=y
CONFIG_PACKAGE_ca-certificates=y
CONFIG_PACKAGE_apk-mbedtls=n
CONFIG_PACKAGE_apk-openssl=y
CONFIG_PACKAGE_libustream-mbedtls=n
CONFIG_PACKAGE_libustream-openssl=y
CONFIG_PACKAGE_openssl-util=y
CONFIG_PACKAGE_htop=y
CONFIG_PACKAGE_curl=y
CONFIG_LIBCURL_MBEDTLS=n
CONFIG_LIBCURL_OPENSSL=y
CONFIG_PACKAGE_fdisk=y
CONFIG_PACKAGE_e2fsprogs=y
CONFIG_PACKAGE_partx-utils=y
CONFIG_PACKAGE_zstd=y
CONFIG_PACKAGE_fwtool=y
CONFIG_PACKAGE_jsonfilter=y

# 8. 显式排除内存大户
CONFIG_PACKAGE_luci-app-openclash=n
CONFIG_PACKAGE_irqbalance=n
CONFIG_PACKAGE_docker=n
CONFIG_PACKAGE_dockerd=n
EOF

cp .config .config.requested
make defconfig RECURSIVE_DEP_IS_ERROR=1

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
[ "$missing" -eq 0 ] || exit 1

echo "✔ [OpenWrt-Custom] .config 生成并校验完成"
