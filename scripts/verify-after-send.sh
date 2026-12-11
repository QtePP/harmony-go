#!/usr/bin/env bash
# verify-after-send.sh —— 你按一次发送，脚本自动把端到端证据全收齐（2026-12-04 04:5x）
#
# 为什么有它：
#   端到端闭环里只剩三件事需要「人按一下发送键」：
#     R8  链路完整性（`diag/chain.jsonl` 要有 prompt-start + 配对 done/failed）
#     M1  一轮真实对话（回复完整出现、无「发送失败」）
#     R7  prompt 失败（真失败要有记录，没失败要能证明「不是没用过」）
#   这三件事没法用脚本触发（`quickAsk` 是 prefill-only；UI 自动化在键盘上不稳）。
#   所以这个脚本做剩下的事：**轮询等链路记录出现 → 一旦出现，自动跑全套验证 → 报结论。**
#
# 用法：
#   bash scripts/verify-after-send.sh              # 等最多 300 秒
#   bash scripts/verify-after-send.sh 600          # 等最多 600 秒
#   bash scripts/verify-after-send.sh --check      # 不等，立刻查一次（用于已经发过的情形）
#
# 边界：
#   - 只读设备（读 chain.jsonl / 截图），不改任何东西。
#   - 超时没等到 → exit 2 并说清「没等到」，不假装通过。
#   - 有别的问题（无设备/渲染失败）→ 原样返回子命令的退出码。

set -uo pipefail
cd "$(dirname "$0")/.." || exit 2

HDC="/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc"
# 序列号不进仓库：SHOT_DEV 优先，否则走 lib/hong-device 选「装了 HarmonyGo」的那台。
DEVICE="${SHOT_DEV:-}"
if [ -z "$DEVICE" ]; then
  DEVICE="$(node -e 'import("./scripts/lib/hong-device.mjs").then((m) => { const r = m.resolveDevice(); if (r && r.serial) process.stdout.write(r.serial) })' 2>/dev/null)"
fi
[ -n "$DEVICE" ] || { printf '[x] 没有在线设备：设置 SHOT_DEV=<serial>，或接上装着 HarmonyGo 的设备\n' >&2; exit 2; }
CHAIN="/data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files/dsh-home/diag/chain.jsonl"

WAIT_SECONDS=300
CHECK_ONLY=0
for arg in "$@"; do
  case "$arg" in
    --check) CHECK_ONLY=1 ;;
    ''|*[!0-9]*) ;;
    *) WAIT_SECONDS="$arg" ;;
  esac
done

say()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
ok()   { printf '\033[1;32m  ✓\033[0m %s\n' "$*"; }
bad()  { printf '\033[1;31m  ✗\033[0m %s\n' "$*"; }
info() { printf '  · %s\n' "$*"; }

chain_lines() {
  "$HDC" -t "$DEVICE" shell "wc -l $CHAIN 2>/dev/null" 2>/dev/null | tr -d ' \r' | grep -oE '^[0-9]+' | head -1
}

say "1/4 设备检查"
if ! "$HDC" list targets 2>/dev/null | grep -q "$DEVICE"; then
  bad "设备 $DEVICE 不在线"
  exit 2
fi
ok "设备在线：$DEVICE"

BASE=$(chain_lines)
BASE=${BASE:-0}
info "当前链路记录：${BASE} 条"

if [ "$CHECK_ONLY" -eq 0 ]; then
  say "2/4 等待一次真实发送（最多 ${WAIT_SECONDS} 秒）"
  info "现在请在手机上：打开 HarmonyGo → 发一条消息（比如「今天有什么安排」）"
  waited=0
  while [ "$waited" -lt "$WAIT_SECONDS" ]; do
    sleep 5
    waited=$((waited + 5))
    NOW=$(chain_lines)
    NOW=${NOW:-0}
    if [ "$NOW" -gt "$BASE" ]; then
      ok "检测到新链路记录：${BASE} → ${NOW} 条（等了 ${waited}s）"
      break
    fi
    if [ $((waited % 30)) -eq 0 ]; then
      info "已等 ${waited}s / ${WAIT_SECONDS}s，链路记录仍是 ${NOW} 条"
    fi
  done
  if [ "$waited" -ge "$WAIT_SECONDS" ]; then
    bad "等了 ${WAIT_SECONDS} 秒没有新链路记录"
    info "可能原因：①没发消息 ②发了但走了「本机规则」（只写 route 不写 prompt-start）"
    info "先跑一次 --check 看当前链路内容"
    exit 2
  fi
else
  say "2/4 跳过等待（--check）"
fi

say "3/4 真机渲染 + 链路验证（real-device-verify）"
if node scripts/real-device-verify.mjs; then
  ok "real-device-verify 通过"
  VERIFY_EXIT=0
else
  VERIFY_EXIT=$?
  bad "real-device-verify 失败（exit=$VERIFY_EXIT）"
fi

say "4/4 端到端验收闸（e2e-acceptance）"
if node scripts/e2e-acceptance.mjs > /tmp/verify-after-send-e2e.log 2>&1; then
  E2E_EXIT=0
else
  E2E_EXIT=$?
fi
grep -E 'PASS|FAIL|UNVERIFIED|coverage|退出码' /tmp/verify-after-send-e2e.log | sed 's/^/  /' | tail -30
case "$E2E_EXIT" in
  0) ok "e2e-acceptance 通过" ;;
  1) bad "e2e-acceptance 有 FAIL（看上面）" ;;
  2) bad "e2e-acceptance 覆盖率不足（不许算绿）" ;;
  3) bad "e2e-acceptance 无设备（刚验过设备在线，这里不该发生）" ;;
  *) bad "e2e-acceptance 异常退出码 $E2E_EXIT" ;;
esac

echo ""
say "结论"
if [ "$VERIFY_EXIT" -eq 0 ] && [ "$E2E_EXIT" -eq 0 ]; then
  ok "端到端闭环三环全绿（渲染 / 链路 / 验收闸）"
  exit 0
fi
bad "有未通过项：real-device-verify=$VERIFY_EXIT, e2e-acceptance=$E2E_EXIT"
exit 1
