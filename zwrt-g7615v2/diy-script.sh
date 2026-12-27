#!/bin/bash
# 在 ZWRT 源码根目录（zwrt/）内运行，接收配置仓库根目录作为 $1
set -euo pipefail

REPO_DIR="${1:-..}"
die() { echo "::error::diy-script: $*" >&2; exit 1; }

# ------------------------------------------------------------------
# 1. 应用本地补丁；电信版面板灯修复默认启用（ENABLE_LED_FIX=false 关闭）
#    灯位依据上游 issue #414 的电信版实测；各批次不一致，本机尚待核对
# ------------------------------------------------------------------
ENABLE_LED_FIX="${ENABLE_LED_FIX:-true}"

apply_patches() {
	local p
	for p in "$1"/*.patch; do
		[ -e "$p" ] || continue
		git apply "$p" || die "$(basename "$p") 无法应用到当前 fxfall/ZWRT@next，请调整补丁"
		echo "applied patch: $(basename "$p")"
	done
}

apply_patches "$REPO_DIR/patches/local"

if [ "$ENABLE_LED_FIX" = true ]; then
	led_dir="$REPO_DIR/optional/telecom-led"
	[ -d "$led_dir/overlay" ] || die "缺少 $led_dir/overlay"
	apply_patches "$led_dir/patches"

	dts="target/linux/zte/files/arch/arm64/boot/dts/zte/zx279133-zte-g7615v2.dts"
	grep -A3 'led_power: led-power' "$dts" | grep -q '<&gpio1 6 GPIO_ACTIVE_LOW>' \
		|| die "led_power GPIO 替换未生效"
	grep -A3 'led-internet' "$dts" | grep -q 'function = "internet"' \
		|| die "led-internet 改名未生效"
	grep -A3 'led-wlan' "$dts" | grep -q '<&gpio1 13 GPIO_ACTIVE_LOW>' \
		|| die "led-wlan GPIO 替换未生效"

	cp -a "$led_dir/overlay/." .
	base="target/linux/zte/zx279133/base-files"
	chmod 0755 "$base"/etc/init.d/zte-{pon,internet,wlan}-led \
		"$base"/usr/bin/zte-{pon,internet,wlan}-led \
		"$base/etc/uci-defaults/98-zte-status-led"
	echo "telecom G7615V2 LED fix enabled"
else
	echo "telecom G7615V2 LED fix disabled，使用上游灯位"
fi

# ------------------------------------------------------------------
# 2. 集成 Maofan 1.3.3 外观套件（移植自 notCoder001/zwrt-g7615v2）
# ------------------------------------------------------------------
[ -d "$REPO_DIR/packages/maofan" ] || die "缺少 $REPO_DIR/packages/maofan"
rm -rf package/maofan
cp -a "$REPO_DIR/packages/maofan" package/maofan
chmod 0755 package/maofan/luci-theme-maofan/root/etc/uci-defaults/* 2>/dev/null || true
echo "installed package/maofan (luci-theme-maofan, luci-app-maofan, maofan-data, maofan-stun)"

# ------------------------------------------------------------------
# 3. 覆盖 Maofan 默认主题脚本
# ------------------------------------------------------------------
if [ -d "$REPO_DIR/overlay" ]; then
	cp -a "$REPO_DIR/overlay/." .
	chmod 0755 target/linux/zte/zx279133/base-files/etc/uci-defaults/99-zx279133-theme
	echo "applied overlay (99-zx279133-theme)"
fi

# ------------------------------------------------------------------
# 4. 升级 Tailscale 至当前 feed Go 版本可编译的最新稳定版
#    参考 lede-autocompile/diy-script.sh，适配 ImmortalWrt 25.12 多版本 golang 结构
#    失败不中断编译，自动回退使用 feed 内置版本
# ------------------------------------------------------------------
pkg_older() {
	local cur
	cur=$(grep -m1 '^PKG_VERSION:=' "$1" 2>/dev/null | cut -d= -f2)
	[ -n "$cur" ] && [ "$cur" != "$2" ] && [ "$(printf '%s\n%s\n' "$cur" "$2" | sort -V | head -n1)" = "$cur" ]
}

ver_le() { [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -n1)" = "$2" ]; }

ts_mk="feeds/packages/net/tailscale/Makefile"
if [ -f "$ts_mk" ]; then
	# 从 tailscale/Makefile 解析其依赖的 golang 宿主机包（如 golang1.27/host）
	go_dep=$(sed -n 's/^PKG_BUILD_DEPENDS:=.*\b\(golang[0-9.]*\)\/host.*/\1/p' "$ts_mk" | head -n1)
	go_mk="feeds/packages/lang/golang/${go_dep:-golang}/Makefile"
	go_have=""
	if [ -f "$go_mk" ]; then
		go_have=$(awk -F ':=' '/^GO_VERSION_MAJOR_MINOR/{m=$2} /^GO_VERSION_PATCH/{p=$2} END{if (m) print m (p ? "." p : "")}' "$go_mk")
	fi
	ts_latest=$(curl -fsSI https://github.com/tailscale/tailscale/releases/latest 2>/dev/null \
		| grep -i '^location:' | sed 's#.*/tag/v##' | tr -d '\r' || true)

	if [ -n "$go_have" ] && [ -n "$ts_latest" ]; then
		echo "tailscale check: feed=$(grep -m1 '^PKG_VERSION:=' "$ts_mk" | cut -d= -f2) latest=${ts_latest} go=${go_have} (${go_dep:-golang})"
		ts_ver=""
		for v in $(git ls-remote --tags --refs https://github.com/tailscale/tailscale 'v1.*' 2>/dev/null \
			| sed 's#.*refs/tags/v##' | grep -E '^1\.[0-9]*[02468]\.[0-9]+$' | sort -Vr | head -n 15); do
			ver_le "$v" "$ts_latest" || continue
			go_need=$(curl -fsSL "https://raw.githubusercontent.com/tailscale/tailscale/v${v}/go.mod" 2>/dev/null \
				| awk '/^go /{print $2}' || true)
			[ -n "$go_need" ] || continue
			if ver_le "$go_need" "$go_have"; then
				ts_ver="$v"
				break
			fi
			echo "tailscale ${v} 需要 Go ${go_need}，当前 feed 仅有 Go ${go_have}，继续尝试更早稳定版"
		done
		if [ -n "$ts_ver" ] && pkg_older "$ts_mk" "$ts_ver"; then
			if ts_hash=$(set -o pipefail; curl -fsSL "https://codeload.github.com/tailscale/tailscale/tar.gz/v${ts_ver}" | sha256sum | cut -d ' ' -f1); then
				sed -i -e "s/^PKG_VERSION:=.*/PKG_VERSION:=${ts_ver}/" \
					-e "s/^PKG_RELEASE:=.*/PKG_RELEASE:=1/" \
					-e "s/^PKG_HASH:=.*/PKG_HASH:=${ts_hash}/" "$ts_mk"
				echo "tailscale bumped -> ${ts_ver} (sha256=${ts_hash})"
			else
				echo "tailscale ${ts_ver} tarball 哈希获取失败，保留 feed 版本"
			fi
		else
			echo "tailscale 无需升级（已是 Go ${go_have} 支持的最新稳定版）"
		fi
	else
		echo "跳过 tailscale 版本检查（go_have=${go_have:-empty}, ts_latest=${ts_latest:-empty}），保留 feed 版本"
	fi
fi
