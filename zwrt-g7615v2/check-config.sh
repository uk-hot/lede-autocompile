#!/bin/bash
# 用法: check-config.sh <最终 .config> <配置片段>...
# 核对配置片段中要求 =y 的选项在 make defconfig 之后仍然生效，且显式关闭的选项没有被重新选中。
# 包被上游改名、删除或依赖不满足时 defconfig 会静默丢弃，不校验会导致编出缺包固件。
# 同一选项在片段中多次出现时，与 Kconfig 一致以最后一次为准。
set -euo pipefail

final=$1
shift
[ -s "$final" ] && [ $# -gt 0 ] || { echo "用法: $0 <最终 .config> <配置片段>..." >&2; exit 2; }

# pick <y|n>: 列出片段中最终取该值的选项
pick() {
	local want=$1
	shift
	cat "$@" | tr -d '\r' | awk -v want="$want" '
	/^CONFIG_[^=]+=/ { k = $0; sub(/=.*/, "", k); v[k] = substr($0, length(k) + 2) }
	/^# CONFIG_[^ ]+ is not set/ { v[$2] = "n" }
	END { for (k in v) if (v[k] == want) print k }' | sort
}

wanted=$(pick y "$@")
[ -n "$wanted" ] || { echo "::error::配置片段中没有任何 =y 选项，请检查路径"; exit 2; }

enabled=$(sed -n 's/^\(CONFIG_[^=]*\)=[ym]$/\1/p' "$final" | sort)
missing=$(comm -23 <(echo "$wanted") <(sed -n 's/^\(CONFIG_[^=]*\)=y$/\1/p' "$final" | sort))
if [ -n "$missing" ]; then
	echo "::error::以下选项要求 =y，但 defconfig 后未生效（包不存在或依赖不满足）："
	echo "$missing"
	exit 1
fi

unwanted=$(pick n "$@")
forced=$(comm -12 <(echo "$unwanted") <(echo "$enabled"))
if [ -n "$forced" ]; then
	echo "::error::以下选项已显式关闭，但被其他包重新选中："
	echo "$forced"
	exit 1
fi
echo "配置核对通过：$(echo "$wanted" | wc -l) 项 =y 均已生效，$(echo "$unwanted" | grep -c . || true) 项关闭均已生效"
