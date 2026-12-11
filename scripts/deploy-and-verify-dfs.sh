#!/usr/bin/env bash
# deploy-and-verify-dfs.sh —— 登录恢复后，一条命令完成「部署 + 验证 DFS 改造」（2026-12-04 12:4x）
#
# 背景：陈景翀 11:28 的架构方向（决策树当 DFS 入口 / 不提前注入 / 命中才注入 / 可信叶剪枝）
# 已在鸿侧 `@ohos/dsh-ontology` 实现完，但**部署被签名登录卡住**：
#   `devecocli auth status` → `Not logged in`
# 登录恢复后跑这一条，不用分几步。
#
# 它做四件事：
#   ① 查登录（没登录就停，并给出该敲什么命令）
#   ② 部署（`hong-deploy-test.sh`，会自动重打 payload + 重启进程）
#   ③ 验 DFS 改造的**静态痕迹**：hits.js 在不在、index.js 三处改动在不在、台账是否不再声称注入事实
#   ④ 跑 e2e（含 R11 本体命中台账检查）并给结论
#
# 用法：
#   bash scripts/deploy-and-verify-dfs.sh          # 完整跑
#   bash scripts/deploy-and-verify-dfs.sh --check  # 只查登录 + 静态痕迹，不部署
#
# 边界：只部署 + 只读设备，不改任何数据。

set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

HDC="/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc"
# 序列号不进仓库：SHOT_DEV 优先，否则走 lib/hong-device 选「装了 HarmonyGo」的那台。
DEVICE="${SHOT_DEV:-}"
if [ -z "$DEVICE" ]; then
  DEVICE="$(node -e 'import("./scripts/lib/hong-device.mjs").then((m) => { const r = m.resolveDevice(); if (r && r.serial) process.stdout.write(r.serial) })' 2>/dev/null)"
fi
[ -n "$DEVICE" ] || { printf '[x] 没有在线设备：设置 SHOT_DEV=<serial>，或接上装着 HarmonyGo 的设备\n' >&2; exit 2; }
B="/data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files/dsh-home"
CLI="$(cat .deveco-cli-path 2>/dev/null || echo devecocli)"
PLUGIN="host/profile-ohos/profiles/ohos/node_modules/@ohos/dsh-ontology"
CHECK_ONLY=0
for a in "$@"; do [ "$a" = "--check" ] && CHECK_ONLY=1; done

say()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
ok()   { printf '\033[1;32m  ✓\033[0m %s\n' "$*"; }
bad()  { printf '\033[1;31m  ✗\033[0m %s\n' "$*"; }
info() { printf '  · %s\n' "$*"; }

# ---------------------------------------------------------------- ① 登录

say "1/4 签名登录"
AUTH="$("$CLI" auth status 2>&1 | head -3)"
if echo "$AUTH" | grep -qi 'not logged in'; then
  bad "没登录——签名需要有效华为账号，部署过不去"
  info "你要跑一次：$CLI login（或 $CLI auth login）"
  info "登录后重跑本脚本即可，我会接着把 ②③④ 跑完"
  exit 2
fi
ok "已登录"

if [ "$CHECK_ONLY" -eq 1 ]; then
  info "--check：跳过部署，只查静态痕迹"
fi

# ---------------------------------------------------------------- ② 部署

if [ "$CHECK_ONLY" -eq 0 ]; then
  say "2/4 部署（重打 payload + 安装 + 重启进程，约 2-3 分钟）"
  if bash scripts/hong-deploy-test.sh "$DEVICE" 2>&1 | grep -E 'Smoke|进程已重启|部署完成|Error Message|FAIL'; then
    ok "部署完成"
  else
    bad "部署失败（看上面输出）"
    exit 1
  fi
  info "等 payload 解包（90 秒）…"
  sleep 90
else
  say "2/4 跳过部署（--check）"
fi

# ---------------------------------------------------------------- ③ 静态痕迹

say "3/4 DFS 改造的静态痕迹（代码 + 设备上的插件）"

# 本地代码
[ -f "$PLUGIN/lib/hits.js" ] && ok "hits.js 在位" || bad "hits.js 缺失"
grep -q 'recordHits(dataDir' "$PLUGIN/index.js" 2>/dev/null && ok "search 已接命中记账" || bad "search 没接命中记账"
grep -q '不再注入事实内容' "$PLUGIN/index.js" 2>/dev/null && ok "pre-step 已改成只给索引" || bad "pre-step 还是老注入"
grep -q 'logInjection(agent?.session?.header?.id, turn, step, \[\], removed' "$PLUGIN/index.js" 2>/dev/null \
  && ok "台账已改成记 []（不谎称注入事实）" || bad "台账还在声称注入事实"
# 命中不涨置信度（判据对齐大肥鱼侧 decision-tree.mjs）
grep -q 'const effective = Math.min(CONFIDENCE_CAP, b)' "$PLUGIN/lib/hits.js" 2>/dev/null \
  && ok "置信度不因命中而涨（读过 ≠ 成立）" || bad "置信度仍随命中涨——判据要改"

# 设备上的插件（部署后才有）
if "$HDC" list targets 2>/dev/null | grep -q "$DEVICE"; then
  PAYLOAD="/data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files/payload/profile-ohos/profiles/ohos/node_modules/@ohos/dsh-ontology"
  if "$HDC" -t "$DEVICE" shell "test -f $PAYLOAD/lib/hits.js && echo yes" 2>/dev/null | grep -q yes; then
    ok "设备上的插件已有 hits.js"
  else
    bad "设备上的插件没有 hits.js（部署没生效？）"
  fi
  HITS_LINES="$("$HDC" -t "$DEVICE" shell "wc -l $B/ontology/hits.jsonl 2>/dev/null" 2>/dev/null | tr -d ' \r' | grep -oE '^[0-9]+' | head -1)"
  info "设备 ontology/hits.jsonl：${HITS_LINES:-不存在} 行（部署后你 search 一次就会有）"
else
  info "设备 $DEVICE 不在线，跳过设备侧检查"
fi

[ "$CHECK_ONLY" -eq 1 ] && { say "--check 结束"; exit 0; }

# ---------------------------------------------------------------- ④ e2e

say "4/4 端到端验收闸（含 R11 本体命中台账，约 3-6 分钟）"
E2E_LOG="/tmp/dfs-deploy-e2e.log"
node scripts/e2e-acceptance.mjs > "$E2E_LOG" 2>&1
E2E_EXIT=$?
grep -E 'R8|R9|R10|R11|P7|coverage|退出码' "$E2E_LOG" | sed 's/^/  /' | tail -8

echo ""
say "结论"
case "$E2E_EXIT" in
  0) ok "e2e PASS——DFS 改造部署完成，没有 FAIL"
     info "下一步：在 HarmonyGo 里问一件本体记过的事（比如「我叫什么」），"
     info "然后跑：hdc shell cat $B/ontology/hits.jsonl —— 应该有记录了"
     ;;
  1) bad "e2e 有 FAIL（看上面 R/P 行）" ;;
  2) bad "e2e 覆盖率不足" ;;
  *) bad "e2e 异常退出码 $E2E_EXIT" ;;
esac
exit "$E2E_EXIT"
