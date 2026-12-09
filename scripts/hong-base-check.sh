#!/usr/bin/env bash
# hong-base-check.sh — 底座「离线验收」一条命令（2026-12-03）
#
# 为什么有它：底座这条线的离线证据散在四五个命令里（arkts 门、两个包的单测、
# 投影自检脚本、接线 grep），每班都要重跑一遍、还容易漏一条。这里把它们串成一条，
# 输出 PASS/FAIL 汇总并给出退出码。**它不替代 `scripts/test.sh`**（那是仓库总门），
# 只回答一个问题：底座这条线「离线」还是绿的吗？
#
# 用法：bash scripts/hong-base-check.sh
# 退出码：0 = 全绿；1 = 有失败项（逐项打印）
# 边界：只读仓库 + 临时目录；不联网、不碰设备、不写仓库文件。
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT" || exit 1

ONTO="host/profile-ohos/profiles/ohos/node_modules/@ohos/dsh-ontology"
TOOLS="host/profile-ohos/profiles/ohos/node_modules/@ohos/dsh-tool-system"

pass=0
fail=0

ok() { pass=$((pass + 1)); printf '  \033[32m✓\033[0m %s\n' "$1"; }
no() { fail=$((fail + 1)); printf '  \033[31m✗\033[0m %s\n' "$1"; }

section() { printf '\n== %s ==\n' "$1"; }

section "1. 关键文件语法（node --check）"
for file in "$ONTO/index.js" "$ONTO/lib/view.js" "$ONTO/lib/observe.js" "$ONTO/lib/sampler.js" "$ONTO/lib/scene-observe.js" "$ONTO/lib/scene-backfill.js" "$ONTO/lib/a2ui.js" "$ONTO/lib/surface.js" \
	"$TOOLS/index.js" "$TOOLS/lib/calendar.js" "scripts/hong-view-check.mjs" "scripts/hong-behavior-gaps.mjs"; do
	if node --check "$file" 2>/dev/null; then ok "$file"; else no "$file (syntax)"; fi
done

section "2. ArkTS 静态检查（仓库总门的一部分）"
if bash scripts/test.sh arkts >/tmp/hong-base-arkts.log 2>&1; then
	ok "scripts/test.sh arkts（$(grep -o 'arkts（[0-9]* 个文件）' /tmp/hong-base-arkts.log | tail -1)）"
else
	no "scripts/test.sh arkts（log: /tmp/hong-base-arkts.log）"
fi

section "3. 两个包的单测（ontology + tool-system）"
if node --test "$ONTO"/test/*.test.mjs "$TOOLS"/test/*.test.mjs >/tmp/hong-base-tests.log 2>&1; then
	ok "$(grep -E '^ℹ (tests|pass|fail)' /tmp/hong-base-tests.log | tr '\n' ' ')"
else
	no "node --test（log: /tmp/hong-base-tests.log）"
fi

section "3b. 设备探测器自测（场景历史 / 卡面）"
if node scripts/hong-card-check.mjs --selftest >/dev/null 2>&1; then
	ok "hong-card-check --selftest（找到/缺失/泄漏/垃圾输入 + 屏幕状态描述）"
else
	no "hong-card-check --selftest"
fi
if node scripts/lib/hong-device.mjs --selftest >/dev/null 2>&1; then
	ok "hong-device --selftest（多设备时优先选装了 App 的那台）"
else
	no "hong-device --selftest"
fi
if node scripts/hong-surface-render.mjs --selftest >/dev/null 2>&1; then
	ok "hong-surface-render --selftest（@path 绑定解析/缺失/悬空 child）"
else
	no "hong-surface-render --selftest"
fi
if node scripts/hong-view-check.mjs --selftest >/dev/null 2>&1; then
	ok "hong-view-check --selftest（部分写入判定：两份产物 mtime 差 ≤2s）"
else
	no "hong-view-check --selftest"
fi
if node scripts/hong-page-watch.mjs --selftest >/dev/null 2>&1; then
	ok "hong-page-watch --selftest（顶层窗口/离开判定/最近 turn）"
else
	no "hong-page-watch --selftest"
fi
if node scripts/hong-scene-stats.mjs --selftest >/dev/null 2>&1; then
	ok "hong-scene-stats --selftest（同秒重复/大间隔/字段覆盖断言）"
else
	no "hong-scene-stats --selftest（log: node scripts/hong-scene-stats.mjs --selftest）"
fi
if node scripts/hong-behavior-gaps.mjs --selftest >/dev/null 2>&1; then
	ok "hong-behavior-gaps --selftest（缺口识别/当前小时排除/同桶去重）"
else
	no "hong-behavior-gaps --selftest（log: node scripts/hong-behavior-gaps.mjs --selftest）"
fi

section "3c. 设备快照（只报告，不计入通过项）"
node scripts/hong-device-status.mjs 2>/dev/null | while IFS= read -r line; do printf '  · %s\n' "$line"; done

section "4. 投影自检脚本：三码（PASS/FAIL/未验）"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
printf '%s' '{"memoryCount":3,"name":"陈景翀","language":"中文","communicationStyle":"简洁"}' >"$tmp/ok.json"
printf '%s' '{"memoryCount":1,"facts":[]}' >"$tmp/leak.json"
node scripts/hong-view-check.mjs --file "$tmp/ok.json" >/dev/null 2>&1
[ $? -eq 0 ] && ok "合法投影 → PASS (0)" || no "合法投影应为 0"
node scripts/hong-view-check.mjs --file "$tmp/leak.json" >/dev/null 2>&1
[ $? -eq 1 ] && ok "含 facts 的投影 → FAIL (1)" || no "含 facts 应返回 1"
node scripts/hong-view-check.mjs --file "$tmp/does-not-exist.json" >/dev/null 2>&1
[ $? -eq 2 ] && ok "文件不存在 → 未验 (2)" || no "缺文件应返回 2"

section "4b. A2UI 下发产物 surface.json 校验（2026-12-05 23:0x 加）"
mkdir -p "$tmp/a2ui"
printf '%s' '{"memoryCount":2,"name":"陈景翀"}' >"$tmp/a2ui/operator-view.json"
cat >"$tmp/a2ui/surface.json" <<'SURFACE'
{"version":"1.0","createSurface":{"surfaceId":"formkit.card","dataModel":{"memoryCount":2,"name":"陈景翀"},"components":[{"id":"root","component":"Column","children":["memoryCount","name"]},{"id":"memoryCount","component":"Text","text":{"@path":"/memoryCount"}},{"id":"name","component":"Text","text":{"@path":"/name"}}]}}
SURFACE
node scripts/hong-view-check.mjs --file "$tmp/a2ui/operator-view.json" >/dev/null 2>&1
[ $? -eq 0 ] && ok "合法 surface → PASS (0)" || no "合法 surface 应为 0"
node --input-type=module -e "
import { readFileSync, writeFileSync } from 'node:fs';
const path = process.argv[1];
const message = JSON.parse(readFileSync(path, 'utf8'));
message.createSurface.dataModel.counts = { facts: 9 };
writeFileSync(path, JSON.stringify(message));
" "$tmp/a2ui/surface.json"
node scripts/hong-view-check.mjs --file "$tmp/a2ui/operator-view.json" >/dev/null 2>&1
[ $? -eq 1 ] && ok "surface.dataModel 塞 counts → FAIL (1)" || no "坏 surface 应返回 1"

section "5. 接线 grep（写了 ≠ 接上了）"
check_grep() { # $1=file $2=pattern $3=label
	if grep -q "$2" "$1"; then ok "$3"; else no "$3（$1 无 $2）"; fi
}
check_grep "$ONTO/index.js" 'operator-view.json' "写入端：index.js 写投影"
check_grep "entry/src/main/ets/common/WidgetState.ets" 'operator-view.json' "读取端：卡片读投影"
check_grep "$ONTO/index.js" 'action === "observe"' "observe 动作已注册"
check_grep "$ONTO/index.js" 'runSampling()' "采样已接进 pre-step"
check_grep "$ONTO/index.js" 'last-sample.json' "采样结果落 last-sample.json（静默可查）"
check_grep "$ONTO/index.js" 'sceneBacklog(' "留迟补洞已接进采样（sceneBacklog）"
check_grep "$ONTO/index.js" 'last-backlog.json' "补洞结果落 last-backlog.json（静默可查）"
check_grep "$ONTO/index.js" 'surface.json' "A2UI 下发落 surface.json"
check_grep "$TOOLS/index.js" 'name: "calendar_today"' "首个工具 calendar_today 已注册（名字不能带点）"
check_grep "entry/src/main/ets/common/CardRedact.ets" 'calendarCardLabel' "日历标题不上卡片（CardRedact）"

printf '\n──────────────────────────────────────────\n'
if [ "$fail" -eq 0 ]; then
	printf '\033[32m底座离线验收：全部通过（%d 项）\033[0m\n' "$pass"
	exit 0
fi
printf '\033[31m底座离线验收：%d 项通过 / %d 项失败\033[0m\n' "$pass" "$fail"
exit 1
