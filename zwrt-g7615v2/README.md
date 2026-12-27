# ZWRT 定制固件编译仓 — ZTE ZXHN G7615V2（电信版）

基于 [`fxfall/ZWRT`](https://github.com/fxfall/ZWRT) `next` 分支（ImmortalWrt 25.12 + Linux 7.3 aarch64）的轻量 GitHub Actions 固件编译仓，融合：

- **`notCoder001/zwrt-g7615v2`**：Maofan 1.3.3 主题与看板（含中兴 PON 状态卡片、实时连接、流体渐变登录页、默认主题切换）+ 电信版 G7615V2 面板 LED 完整修复（DTS 电源/无线灯脚互换、`green:internet`、WPS 按键与灯 + `zte-pon-led` / `zte-internet-led` / `zte-wlan-led` 运行时三灯服务）。
- **`zlr1/zwrt-g7615v2`**：不 Fork 源码树的轻量工厂模式、ccache/dl 缓存与 Go 缓存防投毒策略。
- **`lede-autocompile`**：分层配置（`g7615v2.config` + `pkg.config`）、`check-config.sh` 核对启用与关闭项、Tailscale 自动跟进兼容当前 Go 版本的最新稳定版、带重试的源码下载、自动清理旧 Workflow Runs 与旧 Releases。

## 仓库结构

```text
zwrt-g7615v2/                          # 工作流在 .github/workflows/build-zwrt-g7615v2.yml
├── configs/
│   ├── g7615v2.config                 # 硬件平台、Maofan 外观与基础组件
│   └── pkg.config                     # 扩展插件清单（改插件只改这里）
├── packages/maofan/                   # Maofan 1.3.3 主题、看板、数据采集与 STUN 探测
├── overlay/                           # 覆盖到 base-files 的默认主题脚本
├── optional/telecom-led/              # 电信版面板灯 DTS 补丁与三灯服务（默认启用，可关闭）
├── diy-script.sh                      # Maofan/overlay 安装、灯位修复、Tailscale 自动升版
└── check-config.sh                    # make defconfig 后校验启用项与关闭项
```

## 默认内置功能与插件

| 类别 | 组件 |
| :--- | :--- |
| **硬件与底层** | `fxfall/ZWRT@next`（含 NPU 三层加速、NPU SQM、PON/BOSA 校准、MT7916 + WOE 卸载、RTL8221B 2.5G、上游已合入的 FTTR 1.244G / DBA / OMCI relock 与 `led-fttr`） |
| **外观** | `luci-theme-maofan` 1.3.3（默认）、`luci-app-maofan`、`maofan-data`、`maofan-stun`；Design 与 Bootstrap 留作备用主题 |
| **代理与组网** | PassWall（Xray + 离线 GeoData）、Tailscale（自动跟进最新稳定版）+ `luci-app-tailscale-community` |
| **IPTV 与路由服务** | 中兴原生 IPTV（`luci-app-zte-iptv`：桥接 / OMCProxy / MSD）、UPnP、WOL、DDNS（Cloudflare） |
| **统计与排障** | `luci-app-nlbwmon`、`conntrack`、`kmod-nft-connlimit`、`htop`、`iperf3` |
| **Mesh / FTTR** | ZMesh 全栈（`zmeshd-ir` / `zmeshd` / `zmesh-ctl` / `zmesh-agent` / `zmesh-backhaul` + LuCI） |
| **按需启用** | DiskMan（见 `configs/pkg.config` 第 7 节） |
| **不包含** | Prism、FlowProxy、Sing-box、Hysteria 独立内核、`igmpproxy`、`udpxy`、iStore、`luci-app-fwupdate` |

## 使用方式

1. 打开本仓库 **Actions** → `Build ZWRT G7615V2 Firmware` → **Run workflow**。
2. 编译完成后到 **Releases** 页下载 `*-squashfs-sysupgrade.bin`（直接从当前已装的 ZWRT 网页端 `系统 → 备份与升级` 上传刷入即可）以及 `*-initramfs.itb`（留作 TTL 救砖备份）。

## 日常增删插件

只需编辑 `configs/pkg.config` 并推送，再运行 Actions 即可：
- 新增插件：直接加 `CONFIG_PACKAGE_<包名>=y`（`check-config.sh` 会在编译前验证其确实生效，不会静默漏装）。
- 删除插件：删掉对应行或改为 `# CONFIG_PACKAGE_<包名> is not set`，并同步调整 `.github/workflows/build-zwrt-g7615v2.yml` 中的 `manifest` 终验列表。

## 面板灯修复（默认启用）

上游 DTS 用的是另一批次的灯位；`optional/telecom-led` 按 [上游 #414](https://github.com/fxfall/ZWRT/issues/414) 的电信版实测修正，**尚未在本机核对**。刷入后请检查：

- 电源灯常亮，无线灯随 Wi-Fi 流量闪烁；
- WPS 灯平时熄灭（个别机器接在 gpio0.5 而不是 gpio0.6）；
- 光纤接入灯在 PON 注册后常亮，宽带灯在 WAN 拨号成功后点亮。

如果电源灯和无线灯互换，运行 workflow 时取消勾选 `led_fix` 重新编译，即可退回上游灯位。

## Maofan 更新

看板的在线升级已移除：它会绕过 apk，用官方包覆盖本仓库的中兴适配。更新 Maofan 请修改 `packages/maofan` 后重新编译固件。

`packages/maofan` 源自 [huladabang/luci-theme-maofan](https://github.com/huladabang/luci-theme-maofan)（Apache-2.0，见目录内 `LICENSE` / `NOTICE`），含 notCoder001 的中兴适配及本仓库的改动。
