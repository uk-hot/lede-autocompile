# OpenWrt 自动编译

基于 GitHub Actions 的 OpenWrt 固件自动编译项目，支持多设备。

## 支持设备

每个固件一个目录，配置互不影响。目录前缀表示源码：`lede-` 为 [coolsnowwolf/lede](https://github.com/coolsnowwolf/lede)，`zwrt-` 为 [fxfall/ZWRT](https://github.com/fxfall/ZWRT)。

| 设备 | 目录 | 工作流（`.github/workflows/`） | 说明 |
|------|------|--------|------|
| x86_64 | [`lede-x86_64/`](lede-x86_64) | `build-lede-x86_64.yml` | 软路由/虚拟机 |
| 京东云 RE-SP-01B | [`lede-re-sp-01b/`](lede-re-sp-01b) | `build-lede-re-sp-01b.yml` | MT7621 / 32MB Flash / 512MB RAM |
| 中兴 G7615V2（电信版） | [`zwrt-g7615v2/`](zwrt-g7615v2/README.md) | `build-zwrt-g7615v2.yml` | ZX279133 光猫，脚本与说明都在目录内 |

```text
├── lede-x86_64/       # target.config 机型 · drivers.config 网卡驱动 · pkg.config 插件
├── lede-re-sp-01b/    # target.config 机型 · pkg.config 插件
├── lede-common/       # 两个 LEDE 固件共用的 diy-script.sh；check-config.sh 目前仅 x86 使用
└── zwrt-g7615v2/      # 完全独立，不使用 lede-common
```

## LEDE 固件默认配置（x86_64 / 京东云）

- **源码**: [coolsnowwolf/lede](https://github.com/coolsnowwolf/lede)
- **默认 IP**: `192.168.123.1`
- **默认密码**: `password`

## 使用方法

1. Fork 本仓库
2. 进入 Actions 页面，选择对应设备的工作流
3. 点击 `Run workflow` 开始编译
4. 编译完成后在 Releases 页面下载固件

## 京东云 RE-SP-01B 说明

### 硬件规格
- SoC: MT7621AT (双核 880MHz)
- RAM: 512MB
- Flash: 32MB
- 内置 eMMC: 64GB
- USB: 2.0

### 刷机方法
1. 先刷入 Breed 引导程序
2. 固件文件选择 `*-sysupgrade.bin`
3. eMMC 存储需刷机后手动挂载

### 软件包配置
针对 32MB Flash 优化，默认启用：
- LuCI 管理界面
- Passwall
- UPnP
- 自动重启

## 自定义编译

- 增删插件：改对应目录里的 `pkg.config`（中兴为 `zwrt-g7615v2/configs/pkg.config`）。
- 修改 `lede-common/` 会同时影响 x86_64 和京东云。

## 致谢

- [coolsnowwolf/lede](https://github.com/coolsnowwolf/lede)
- [P3TERX/Actions-OpenWrt](https://github.com/P3TERX/Actions-OpenWrt)
- [fxfall/ZWRT](https://github.com/fxfall/ZWRT)
- [Openwrt-Passwall](https://github.com/Openwrt-Passwall)

## License

[MIT](LICENSE)
