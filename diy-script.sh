#!/bin/bash

# 关键步骤失败时终止编译，避免发布残缺固件；tailscale 等版本升级失败仍可沿用 feed 版本，不走这里
die() { echo "::error::diy-script: $*"; exit 1; }

# clone_retry <仓库> <目录>: 最多尝试 3 次
clone_retry() {
	local i
	for i in 1 2 3; do
		git clone --depth=1 "$1" "$2" && return 0
		rm -rf "$2"
		[ "$i" -lt 3 ] && sleep 10
	done
	die "克隆 $1 失败"
}

# 科学上网插件
clone_retry https://github.com/Openwrt-Passwall/openwrt-passwall-packages package/openwrt-passwall
clone_retry https://github.com/Openwrt-Passwall/openwrt-passwall package/luci-app-passwall

# 移除 lede luci feed 自带的过期 luci-app-passwall (26.4.6)
# 它没有 Iptables/Nftables_Transparent_Proxy 子菜单，且会和上游 26.5.3 抢 Kconfig
# 名字空间，导致 select 链不触发，iptables-mod-socket/iprange 不会被装入固件
rm -rf feeds/luci/applications/luci-app-passwall package/feeds/luci/luci-app-passwall

# 移除 lede packages feed 中与 passwall-packages 同名的旧包 (如 xray-core 26.6.1)
# feed 版本会覆盖 passwall-packages 版本，而新版 passwall 生成的 Xray 配置
# 要求 version.min >= 26.7.11，旧 xray 校验失败直接不启动
for pkg in package/openwrt-passwall/*/; do
	name=$(basename "$pkg")
	find feeds/packages -mindepth 2 -maxdepth 2 -type d -name "$name" -exec rm -rf {} +
	rm -rf "package/feeds/packages/$name"
done

# pkg_older <Makefile> <版本>: Makefile 中的版本低于给定版本时返回真
pkg_older() {
	local cur=$(grep -m1 '^PKG_VERSION:=' "$1" 2>/dev/null | cut -d= -f2)
	[ -n "$cur" ] && [ "$cur" != "$2" ] && [ "$(printf '%s\n%s\n' "$cur" "$2" | sort -V | head -n1)" = "$cur" ]
}

# pkg_bump <Makefile> <版本> <哈希>: 仅当现有版本更旧时改写版本和哈希，避免 lede 跟进后被降级
pkg_bump() {
	pkg_older "$1" "$2" || return 0
	sed -i -e "s/^PKG_VERSION:=.*/PKG_VERSION:=$2/" \
		-e "s/^PKG_RELEASE:=.*/PKG_RELEASE:=1/" \
		-e "s/^PKG_HASH:=.*/PKG_HASH:=$3/" "$1"
	echo "$(basename "$(dirname "$1")") -> $2"
}

# 升级 tailscale 至 feed 自带 golang 能编译的最新稳定版
# lede packages feed 长期停在旧版 (1.84.2)，每次编译都不会自动更新
# 上游最新版的 go.mod 常要求比 feed 更新的 Go，此时不能退回 feed 的 1.84.2
# (会让已装新版的路由器降级 20 多个版本)，而是往前找 Go 要求满足的最新稳定版
# (tailscale 稳定版次版本号为偶数，且不超过 releases/latest)
ver_le() { [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -n1)" = "$2" ]; }
ts_mk=feeds/packages/net/tailscale/Makefile
ts_latest=$(curl -fsSI https://github.com/tailscale/tailscale/releases/latest | grep -i '^location:' | sed 's#.*/tag/v##' | tr -d '\r')
if [ -f "$ts_mk" ] && [ -n "$ts_latest" ]; then
	go_mk=feeds/packages/lang/golang/golang/Makefile
	go_have=$(awk -F ':=' '/^GO_VERSION_MAJOR_MINOR/{m=$2} /^GO_VERSION_PATCH/{p=$2} END{print m (p ? "." p : "")}' "$go_mk")
	ts_ver=
	for v in $(git ls-remote --tags --refs https://github.com/tailscale/tailscale 'v1.*' |
		sed 's#.*refs/tags/v##' | grep -E '^1\.[0-9]*[02468]\.[0-9]+$' | sort -Vr | head -n 15); do
		ver_le "$v" "$ts_latest" || continue
		go_need=$(curl -fsSL "https://raw.githubusercontent.com/tailscale/tailscale/v$v/go.mod" | awk '/^go /{print $2}')
		[ -n "$go_need" ] || continue
		if ver_le "$go_need" "$go_have"; then
			ts_ver=$v
			break
		fi
		echo "tailscale $v 需要 Go $go_need，feed 仅有 Go $go_have，尝试更早版本"
	done
	if [ -n "$ts_ver" ] &&
		ts_hash=$(set -o pipefail; curl -fsSL "https://codeload.github.com/tailscale/tailscale/tar.gz/v$ts_ver" | sha256sum | cut -d ' ' -f1); then
		pkg_bump "$ts_mk" "$ts_ver" "$ts_hash"
	else
		echo "未找到可用 Go $go_have 编译的 tailscale 新版，保留 feed 版本"
	fi
fi

# 升级落后于 OpenWrt 官方 feed 的包，版本取自官方已编译验证的 Makefile
# 官方再升级时，同步更新下面的 commit 以及 pkg_bump 的版本和哈希
OWRT_PKGS_COMMIT=3a0dd68784bed871312e685db753e21bc45a27f3

# iperf3/docker-compose 与官方只差版本相关内容，整目录替换为官方版本
# (iperf3 的 lede patch 已合入 3.22，保留会导致打补丁失败)
owrt_pkgs="net/iperf3 utils/docker-compose"
owrt_dir=$(mktemp -d)
if git -C "$owrt_dir" init -q &&
	git -C "$owrt_dir" remote add origin https://github.com/openwrt/packages &&
	git -C "$owrt_dir" sparse-checkout set $owrt_pkgs &&
	git -C "$owrt_dir" fetch -q --depth=1 --filter=blob:none origin "$OWRT_PKGS_COMMIT" &&
	git -C "$owrt_dir" checkout -q FETCH_HEAD; then
	for p in $owrt_pkgs; do
		new_ver=$(grep -m1 '^PKG_VERSION:=' "$owrt_dir/$p/Makefile" | cut -d= -f2)
		if pkg_older "feeds/packages/$p/Makefile" "$new_ver"; then
			rm -rf "feeds/packages/$p" && cp -r "$owrt_dir/$p" "feeds/packages/$p"
			echo "$(basename "$p") -> $new_ver"
		fi
	done
fi
rm -rf "$owrt_dir"

# htop/miniupnpd 只改版本和哈希，保留 lede 的编译选项 (htop 的 unicode、miniupnpd 的 iptables 分支)
pkg_bump feeds/packages/admin/htop/Makefile 3.5.3 edf25ee020a5263ffbef9eef5a8c14392bf74e78b3d5c8bc64d9343dd9a82605
pkg_bump feeds/packages/net/miniupnpd-iptables/Makefile 2.3.11 91994b127da735b2c97f19992e34420648c0e8c4ace8a4bcb0596e7685c48678

# luci-app-eqos 依赖里硬编码了 qualcommax 专属的 NSS 硬件 QoS 模块
# 本仓库的 x86_64 / ramips 均无 NSS，去掉以免选中时被强拉不可用的 kmod；
# 运行时 eqos 默认走 tc 软件限速，NSS 模式仅在 nss-ifb 存在时才会使用
eqos_mk=feeds/luci/applications/luci-app-eqos/Makefile
[ -f "$eqos_mk" ] && sed -i 's/ +kmod-qca-nss-drv-qdisc//; s/ +kmod-qca-nss-drv-igs//' "$eqos_mk"

# lede 的 include/netfilter.mk 漏了 NFT_CONNLIMIT 定义，kmod-nft-connlimit 编出来是空包，
# 内核里没有 nft_connlimit，fw4 下 `ct count` 报 No such file or directory（2026-11-26 实测）。
# 照上游 OpenWrt 补上（落在 net/netfilter/nft_connlimit.ko，并生成 KCONFIG_NFT_CONNLIMIT）
nf_mk=include/netfilter.mk
grep -q 'NFT_CONNLIMIT' "$nf_mk" || \
	sed -i '/nf_add,NFT_FIB,CONFIG_NFT_FIB,/i $(eval $(if $(NF_KMOD),$(call nf_add,NFT_CONNLIMIT,CONFIG_NFT_CONNLIMIT, $(P_XT)nft_connlimit),))' "$nf_mk"

# nft_connlimit 依赖 nf_conncount.ko。lede 把 nf_conncount 塞进了 IPT_CONNTRACK_EXTRA，
# 没定义 NF_CONNCOUNT，于是 kmod-nf-conncount 是空包，kmod-nft-connlimit 打包时报
# "missing dependencies ... nf_conncount.ko"（2026-11-27 实测）。照上游 OpenWrt：
# nf_conncount 单独归 NF_CONNCOUNT，kmod-ipt-conntrack-extra 改为依赖 kmod-nf-conncount
if ! grep -q 'nf_add,NF_CONNCOUNT,' "$nf_mk"; then
	sed -i '/nf_add,IPT_CONNTRACK_EXTRA,CONFIG_NETFILTER_CONNCOUNT,/d' "$nf_mk"
	sed -i '/nf_add,NFT_CONNLIMIT,CONFIG_NFT_CONNLIMIT,/i $(eval $(if $(NF_KMOD),$(call nf_add,NF_CONNCOUNT,CONFIG_NETFILTER_CONNCOUNT, $(P_XT)nf_conncount),))' "$nf_mk"
fi
nf_kmod_mk=package/kernel/linux/modules/netfilter.mk
grep -A2 '^define KernelPackage/ipt-conntrack-extra$' "$nf_kmod_mk" | grep -q 'kmod-nf-conncount' || \
	sed -i '/^define KernelPackage\/ipt-conntrack-extra$/,/^endef/ s/^\(  TITLE:=Extra connection tracking modules\)$/\1\n  DEPENDS:=+kmod-nf-conncount/' "$nf_kmod_mk"

# lede 改动上下文后 sed 会静默不匹配，这里确认三处都已生效
grep -q 'nf_add,NFT_CONNLIMIT,' "$nf_mk" || die "NFT_CONNLIMIT 未写入 $nf_mk"
grep -q 'nf_add,NF_CONNCOUNT,' "$nf_mk" || die "NF_CONNCOUNT 未写入 $nf_mk"
sed -n '/^define KernelPackage\/ipt-conntrack-extra$/,/^endef/p' "$nf_kmod_mk" | grep -q 'kmod-nf-conncount' ||
	die "kmod-ipt-conntrack-extra 未依赖 kmod-nf-conncount"

# 修改默认IP
sed -i 's/192.168.1.1/192.168.123.1/g' package/base-files/files/bin/config_generate

# 修改本地时间格式
sed -i 's/os.date()/os.date("%a %Y-%m-%d %H:%M:%S")/g' package/lean/autocore/files/*/index.htm

# 修改版本为编译日期
# date_version=$(date +"%y.%m.%d")
# orig_version=$(cat "package/lean/default-settings/files/zzz-default-settings" | grep DISTRIB_REVISION= | awk -F "'" '{print $2}')
# sed -i "s/${orig_version}/R${date_version} by emxiong/g" package/lean/default-settings/files/zzz-default-settings

# 修改 Makefile
find package/*/ -maxdepth 2 -path "*/Makefile" | xargs -i sed -i 's/..\/..\/luci.mk/$(TOPDIR)\/feeds\/luci\/luci.mk/g' {}
find package/*/ -maxdepth 2 -path "*/Makefile" | xargs -i sed -i 's/..\/..\/lang\/golang\/golang-package.mk/$(TOPDIR)\/feeds\/packages\/lang\/golang\/golang-package.mk/g' {}
find package/*/ -maxdepth 2 -path "*/Makefile" | xargs -i sed -i 's/PKG_SOURCE_URL:=@GHREPO/PKG_SOURCE_URL:=https:\/\/github.com/g' {}
find package/*/ -maxdepth 2 -path "*/Makefile" | xargs -i sed -i 's/PKG_SOURCE_URL:=@GHCODELOAD/PKG_SOURCE_URL:=https:\/\/codeload.github.com/g' {}

# ============================================
# 修复 jdcloud_re-sp-01b 缺少 uimage-lzma-loader 导致无法生成 sysupgrade.bin
# 参考: lenovo_newifi-d1 等同类 MT7621 设备均包含此模板
# ============================================
if [ -f target/linux/ramips/image/mt7621.mk ]; then
  sed -i '/define Device\/jdcloud_re-sp-01b/,/endef/{
    s/$(Device\/dsa-migration)/$(Device\/dsa-migration)\n  $(Device\/uimage-lzma-loader)/
  }' target/linux/ramips/image/mt7621.mk
fi
