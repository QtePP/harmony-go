#!/usr/bin/env bash
# hong-deploy-test.sh — 带「payload 重打 + 还原」的真机部署（给底座线真机验收用）
#
# 为什么需要它：设备上跑的是 11-28 19:14 的旧 `dsh-payload.zip`；要让受限视图 / observe / 采样 /
# calendar.today 在真机生效，必须重打这个 zip 再构建 HAP。但任务硬约束是「不动 dsh-payload.zip」。
# 这个脚本把「重打」限制在一次部署里，并在**退出时无条件还原**原 zip：
#   - 部署前：备份 zip + 记录 sha256
#   - 部署中：`assemble-payload --skip-install` 重打 → `deploy.sh <serial>`
#   - 退出时（成功/失败/Ctrl-C）：把原 zip 还原并复核 sha256
# 于是仓库里的发布产物在脚本结束后与部署前**逐字节一致**；设备上装的是新 payload（这是要验的东西）。
#
# 用法：
#   bash scripts/hong-deploy-test.sh 6MFGK26527000022
#   SKIP_RESTORE=1 bash scripts/hong-deploy-test.sh <serial>   # 调试用：保留新 zip（会违反原约束，慎用）
#
# 边界：不碰签名材料（deploy.sh 自己注入并还原 build-profile.json5）；不联网发布；只写 gitignored 构建产物。

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

SERIAL="${1:-}"
if [ -z "$SERIAL" ]; then
	printf '[x] 用法：bash scripts/hong-deploy-test.sh <serial>\n' >&2
	exit 1
fi

ZIP="entry/src/main/resources/rawfile/dsh-payload.zip"
BAK_DIR="$(mktemp -d)"
BAK="$BAK_DIR/dsh-payload.zip"
RESTORED=0

restore_zip() {
	if [ "$RESTORED" = "1" ]; then return; fi
	RESTORED=1
	if [ "${SKIP_RESTORE:-0}" = "1" ]; then
		printf '[!] SKIP_RESTORE=1：保留重打后的 zip（%s）\n' "$ZIP"
		return
	fi
	if [ -f "$BAK" ]; then
		cp -p "$BAK" "$ZIP"
		printf '[✓] 已还原部署前的 %s\n' "$ZIP"
		shasum -a 256 "$ZIP" | awk '{print "    sha256="$1}'
	fi
	rm -rf "$BAK_DIR"
}
trap 'restore_zip; exit $?' EXIT

if [ ! -f "$ZIP" ]; then
	printf '[x] 找不到 %s\n' "$ZIP" >&2
	exit 1
fi
cp -p "$ZIP" "$BAK"
printf '[i] 部署前 zip：%s bytes，sha256=%s\n' "$(stat -f %z "$ZIP")" "$(shasum -a 256 "$ZIP" | awk '{print $1}')"

printf '\n== 1/2 重打 payload（assemble-payload --skip-install） ==\n'
node scripts/assemble-payload.mjs --skip-install

printf '\n== 2/2 构建 + 安装（deploy.sh %s） ==\n' "$SERIAL"
bash scripts/deploy.sh "$SERIAL"

printf '\n[✓] 部署完成。退出时会还原部署前的 zip——仓库发布产物不变。\n'
printf '    设备上此时装的是「重打 payload」的 HAP；真机验收见 docs/BASE-STATUS.md §3。\n'
printf '\n[!] 还原后仓库里的 zip 是旧版——`scripts/deploy.sh` 的**载荷新鲜度闸**（2026-12-03 0739500）\n'
printf '    会拒绝这种旧 zip 并提示跑本脚本，所以不会再出现「别人一部署就把设备刷回旧版」。\n'
printf '    要在设备上验新代码：directly 跑本脚本；只想查：bash scripts/deploy.sh --check-payload。\n'
