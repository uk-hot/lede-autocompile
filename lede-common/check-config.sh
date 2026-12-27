#!/bin/bash
# 用法: check-config.sh <最终 .config> <配置片段>...
# 核对片段里要求的 =y 在 make defconfig 之后是否仍然生效。包被上游删除、改名或依赖
# 不满足时 defconfig 会静默丢弃，不检查就会编出缺包的固件。
# 同一选项在片段中多次出现时，与 Kconfig 一致以最后一次为准。
final=$1
shift
[ -s "$final" ] && [ $# -gt 0 ] || { echo "用法: $0 <最终 .config> <配置片段>..." >&2; exit 2; }

wanted=$(cat "$@" | tr -d '\r' | awk '
	/^CONFIG_[^=]+=/ { k = $0; sub(/=.*/, "", k); v[k] = substr($0, length(k) + 2) }
	/^# CONFIG_[^ ]+ is not set/ { v[$2] = "n" }
	END { for (k in v) if (v[k] == "y") print k }' | sort)
[ -n "$wanted" ] || { echo "::error::配置片段中没有任何 =y 选项，请检查路径"; exit 2; }

missing=$(comm -23 <(echo "$wanted") <(sed -n 's/^\(CONFIG_[^=]*\)=y$/\1/p' "$final" | sort))
if [ -n "$missing" ]; then
	echo "::error::以下选项要求 =y，但 defconfig 后未生效（包不存在或依赖不满足）："
	echo "$missing"
	exit 1
fi
echo "配置核对通过：$(echo "$wanted" | wc -l) 项均已生效"
