# NanoPi R3S / R3S LTS 固件自动构建

本项目为 FriendlyElec NanoPi R3S / R3S LTS（`rockchip/armv8`）提供三条**完全独立、零复用**的 GitHub Actions 固件构建路线，默认根分区 `4096 MiB`，集成 **OpenWrt-nikki (`mihomo-meta`)**、**Maofan（默认主题/仪表盘）**、**Vantage 套件**、**LibreSpeed 测速**、**WireGuard / NATMap / ttyd / nlbwmon** 及常用网络与系统工具。

## 构建路线与目录结构

| 构建路线 | 源码 / 基准 | 路线目录 | GitHub Actions 工作流 | 特色与额外组件 |
| :--- | :--- | :--- | :--- | :--- |
| **ImmortalWrt ImageBuilder** | ImmortalWrt `25.12.2` 预编译包 | `immortalwrt-imagebuilder/` | `.github/workflows/build-immortalwrt-imagebuilder.yml` | 1~2 分钟快速组装；集成锁定 SHA256 的 Nikki / Vantage `.apk` 与 Maofan 套件 |
| **ImmortalWrt Source** | ImmortalWrt 源码（默认 `v25.12.2`） | `immortalwrt-source/` | `.github/workflows/build-immortalwrt-source.yml` | 全源码交叉编译，集成锁定提交的 Nikki / Vantage / Maofan，支持 `ccache` / `dl` 缓存 |
| **OpenWrt Custom** | 官方 OpenWrt 源码（默认 `v25.12.6`） | `openwrt-custom/` | `.github/workflows/build-openwrt-custom.yml` | 官方源码全量编译，集成 Nikki / Vantage / Maofan / LibreSpeed / NATMap / WireGuard / ttyd，并统一 OpenSSL TLS 后端 |

各路线目录均包含独立构建脚本（`NN-verb-noun.sh`、`dependencies.conf`）与独立的路由器根目录覆盖层 `files/`：

```text
.
├── .github/workflows/
│   ├── build-immortalwrt-imagebuilder.yml
│   ├── build-immortalwrt-source.yml
│   ├── build-openwrt-custom.yml
│   └── validate.yml
├── immortalwrt-imagebuilder/
│   ├── 01-prepare-imagebuilder.sh
│   ├── 02-build-image.sh
│   ├── 03-collect-release.sh
│   └── files/
├── immortalwrt-source/
│   ├── dependencies.conf
│   ├── 01-resolve-ref.sh ~ 06-collect-release.sh
│   └── files/
├── openwrt-custom/
│   ├── dependencies.conf
│   ├── 01-resolve-ref.sh ~ 07-collect-release.sh
│   └── files/
└── tests/
```

## 使用与验证

- **云端构建**：在 GitHub 仓库 **Actions** 页面选择对应工作流并从 `main` 手动触发（`workflow_dispatch`），构建产物可在 **Artifacts** 或 **Releases** 下载，并附带 `sha256sums.txt`、`build-info.txt` 与版本清单。
- **默认行为与刷机**：全新安装默认 LAN 管理地址为 `10.0.0.1`，**不设置公共默认密码**（保留上游/用户密码策略）；通过 `preinit` 状态识别防止升级或备份恢复时覆盖已有配置；内置 `emmc-install` 支持带设备/元数据/分区边界/回读校验的流式 eMMC 安装。
- **注意**：升级前请备份配置并核验固件 `sha256sums.txt`；R3S LTS 的 eMMC 启动及硬件功能仍需实机验证。
- **本地静态检查与回归测试**：
  ```bash
  python3 -m unittest discover -s tests -v
  ```
