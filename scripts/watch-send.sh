#!/usr/bin/env bash
# watch-send.sh —— 「发送即验证」守候进程（2026-12-04 08:0x）
#
# 陈景翀 2026-12-04 00:5x：「自动决策 设定长期目标 帮我完成端到端自动化 方案闭环」
#
# 现状：端到端闭环只剩 4 项 UNVERIFIED（R8/R9/M1/M2），**全部卡在「在 HarmonyGo 里发一条消息」**。
# `quickAsk` 是 prefill-only（`Sending stays a user action`），脚本触发不了。
#
# 这个脚本补最后一段自动化：**常驻轮询 `diag/chain.jsonl`，一旦行数增加就自动跑全套验证并落结论。**
# 这样「人按一次发送」之后，不需要任何人记得跑命令。
#
# 用法：
#   bash scripts/watch-send.sh                  # 前台跑（默认最多 6 小时）
#   bash scripts/watch-send.sh --hours 2        # 自定义时长
#   bash scripts/watch-send.sh --detach         # 后台跑（nohup + PID 文件）
#   bash scripts/watch-send.sh --stop           # 停掉后台那个
#   bash scripts/watch-send.sh --once           # 只查一次就退出（用于手动）
#
# 边界：
#   - **只读设备**（读 chain.jsonl + 截图），不改任何东西。
#   - 轮询间隔 15 秒（chain 写入是即时的，不需要更快）。
#   - 结果写 `artifacts/watch-send/<时间戳>/`：verify.log / e2e.log / 结论.md
#   - 退出码：0 = 检测到发送且验证全绿；1 = 检测到发送但有红；2 = 超时没等到；3 = 设备离线

set -uo pipefail
cd "$(dirname "$0")/.." || exit 2

HDC="/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc"
# 序列号不进仓库：SHOT_DEV 优先，否则走 lib/hong-device 选「装了 HarmonyGo」的那台。
DEVICE="${SHOT_DEV:-}"
if [ -z "$DEVICE" ]; then
  DEVICE="$(node -e 'import("./scripts/lib/hong-device.mjs").then((m) => { const r = m.resolveDevice(); if (r && r.serial) process.stdout.write(r.serial) })' 2>/dev/null)"
fi
[ -n "$DEVICE" ] || { printf '[x] 没有在线设备：设置 SHOT_DEV=<serial>，或接上装着 HarmonyGo 的设备\n' >&2; exit 3; }
DOMAIN_BASE="/data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files"
# 2026-12-04 08:5x：`WATCH_CHAIN` 允许把链路指到另一个文件——
# **用于演练守候的检测路径，而不污染真链路**（往真 chain 里塞假 prompt-start 会让 R8 误红或假绿）。
CHAIN="${WATCH_CHAIN:-${DOMAIN_BASE}/dsh-home/diag/chain.jsonl}"
PIDFILE="/tmp/watch-send.pid"
HOURS=6
MODE="watch"

# 2026-12-04 08:2x 修：**原来用 `for arg in "$@"` + `shift` 解析 `--hours`，实测 `--hours 2` 出来还是 6**
# （for 循环已经绑定了 arg，shift 只改位置参数，取不到值）。
# 改成标准 `while [ $# -gt 0 ]` 逐位消费。
while [ $# -gt 0 ]; do
  case "$1" in
    --detach) MODE="detach"; shift ;;
    --stop)   MODE="stop"; shift ;;
    --once)   MODE="once"; shift ;;
    --hours)  shift; HOURS="${1:-6}"; shift ;;
    *)        shift ;;
  esac
done

# 2026-12-04 08:4x：**所有 hdc 调用必须带超时**。
# 设备睡着时 `hdc shell` 会一直挂着不返回 → 守候进程卡死，永远发现不了「发送」。
# macOS 上 `timeout` 来自 coreutils（本机已装；没有就退回裸调用 + 记一行警告）。
HDC_TIMEOUT_SEC=20
if command -v timeout >/dev/null 2>&1; then HDC_TO="timeout ${HDC_TIMEOUT_SEC}"
elif command -v gtimeout >/dev/null 2>&1; then HDC_TO="gtimeout ${HDC_TIMEOUT_SEC}"
else HDC_TO=""; fi
hdc_t() { if [ -n "$HDC_TO" ]; then $HDC_TO "$HDC" "$@"; else "$HDC" "$@"; fi; }

say()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
ok()   { printf '\033[1;32m  ✓\033[0m %s\n' "$*"; }
bad()  { printf '\033[1;31m  ✗\033[0m %s\n' "$*"; }
info() { printf '  · %s\n' "$*"; }

chain_lines() {
  hdc_t -t "$DEVICE" shell "wc -l $CHAIN 2>/dev/null" 2>/dev/null | tr -d ' \r' | grep -oE '^[0-9]+' | head -1
}

# 2026-12-04 08:0x 修：**不能用「行数增长」判断「有人发了消息」**——
# `scene-collected` 每 5 分钟自动写一条，链路**自己会涨**，守候会误报。
# 真正的「发送」标志是 `prompt-start`（只在 `dispatchSend` 走模型时写）。
prompt_count() {
  hdc_t -t "$DEVICE" shell "grep -c '\"stage\":\"prompt-start\"' $CHAIN 2>/dev/null" 2>/dev/null | tr -d ' \r' | grep -oE '^[0-9]+' | head -1
}

device_online() { hdc_t list targets 2>/dev/null | grep -q "$DEVICE"; }

# ---------------------------------------------------------------- 停

if [ "$MODE" = "stop" ]; then
  if [ -f "$PIDFILE" ]; then
    local_pid=$(cat "$PIDFILE" 2>/dev/null)
    # 2026-12-04 08:4x：**杀之前必须确认这个 PID 还是我们自己的守候进程**。
    # 原来直接 `kill "$(cat $PIDFILE)"` —— PID 被系统复用后 kills 掉一个无关进程（真风险）。
    if [ -n "$local_pid" ] && kill -0 "$local_pid" 2>/dev/null \
       && ps -p "$local_pid" -o command= 2>/dev/null | grep -q 'watch-send.sh'; then
      kill "$local_pid" 2>/dev/null && ok "已停止守候进程 $local_pid" || bad "停止失败（PID $local_pid）"
    else
      info "PID 文件里的 $local_pid 不是守候进程（或已退出）——只清文件，不杀任何进程"
    fi
    rm -f "$PIDFILE"
  else
    info "没有在跑的守候进程"
  fi
  exit 0
fi

# ---------------------------------------------------------------- 后台

if [ "$MODE" = "detach" ]; then
  if [ -f "$PIDFILE" ]; then
    old_pid=$(cat "$PIDFILE" 2>/dev/null)
    if [ -n "$old_pid" ] && kill -0 "$old_pid" 2>/dev/null \
       && ps -p "$old_pid" -o command= 2>/dev/null | grep -q 'watch-send.sh'; then
      info "已有守候进程在跑（PID $old_pid），先 --stop 再启动"
      exit 0
    fi
    rm -f "$PIDFILE"   # 残留 PID 文件（进程已死或 PID 被复用）→ 清掉继续启动
  fi
  LOG="/tmp/watch-send.log"
  nohup bash "$0" --hours "$HOURS" > "$LOG" 2>&1 &
  echo $! > "$PIDFILE"
  ok "已后台启动（PID $(cat "$PIDFILE")）· 日志 $LOG"
  info "等最多 ${HOURS} 小时；你发一条消息后它会自动验完"
  exit 0
fi

# ---------------------------------------------------------------- 验证（一次）

run_verify() {
  local stamp; stamp=$(date '+%Y%m%d-%H%M%S')
  local out="artifacts/watch-send/$stamp"
  mkdir -p "$out"
  say "检测到链路增长，开始验证 → $out"
  local vrc=0 e2rc=0
  node scripts/real-device-verify.mjs > "$out/verify.log" 2>&1 || vrc=$?
  node scripts/e2e-acceptance.mjs > "$out/e2e.log" 2>&1 || e2rc=$?

  # 2026-12-04 08:1x：**产出一份可直接贴进 docs/END-TO-END-CHAIN-FIXES.md 的证据块**。
  # 判据：发一条消息之后，证据块应该能原样贴进去，不需要人工整理。
  local prompts_now; prompts_now=$(prompt_count); prompts_now=${prompts_now:-0}
  local chain_tail; chain_tail=$(hdc_t -t "$DEVICE" shell "tail -n 24 $CHAIN 2>/dev/null" 2>/dev/null | tr -d '\r')
  local findings_dir="${WATCH_FINDINGS:-${DOMAIN_BASE}/dsh-home/memory/findings}"
  local findings_ls; findings_ls=$(hdc_t -t "$DEVICE" shell "ls -1 $findings_dir 2>/dev/null" 2>/dev/null | tr -d '\r')
  local n_findings; n_findings=$(printf '%s\n' "$findings_ls" | grep -cE '^f-.*\.json$' || true)
  local has_summary; if printf '%s\n' "$findings_ls" | grep -qx '_summary.md'; then has_summary='在'; else has_summary='不在'; fi

  {
    echo "### 一次真实发送的证据（${stamp}，自动采集）"
    echo ""
    # 2026-12-04 08:3x：**prompt-start 为 0 时，这份证据不是「一次发送」的证据**。
    # 之前用 `--once` 手工跑会留下 prompt-start=0 的产物，看起来和真发送的证据一模一样，
    # 已经误导过一次（我按「0 次」判删，但清理条件写成了 grep 失败即删 = fail-open on delete）。
    if [ "${prompts_now}" -eq 0 ]; then
      echo "> ⚠️ **这不是一次真实发送的证据**：\`prompt-start\` 仍是 0。"
      echo "> 这份产物来自手工 \`--once\` 或设备未响应，**不能**当作 R8/R9 的验收依据。"
      echo ""
    fi
    # 2026-12-04 08:2x 修：内层 `"` 没转义，被 bash 当成字符串边界吃掉 →
    # 证据块里印出来是 `grep -c 'stage:prompt-start'`（命令跑不通）。这里用 \" 转义。
    echo "**触发**：\`prompt-start\` 现在共 **${prompts_now}** 次（\`grep -c '\"stage\":\"prompt-start\"' diag/chain.jsonl\`）"
    echo ""
    echo "**这一轮的链路**（\`hdc shell tail -n 24 diag/chain.jsonl\`）："
    echo ""
    echo '```json'
    printf '%s\n' "$chain_tail"
    echo '```'
    echo ""
    echo "**结论回流（R9）**：\`f-*.json\` **${n_findings}** 个 · \`_summary.md\` **${has_summary}**"
    echo ""
    echo "**real-device-verify（exit=${vrc}）**："
    echo ""
    echo '```'
    grep -E '✓ 真机渲染验证通过|✗|链路（|\(还没有记录' "$out/verify.log" | head -10
    echo '```'
    echo ""
    echo "**e2e-acceptance（exit=${e2rc}）**："
    echo ""
    echo '```'
    grep -E 'R7|R8|R9|P7|coverage|退出码' "$out/e2e.log" | tail -12
    echo '```'
  } > "$out/结论.md"

  grep -E 'PASS|FAIL|UNVERIFIED|coverage|退出码' "$out/e2e.log" | sed 's/^/  /' | tail -35
  if [ "$vrc" -eq 0 ] && [ "$e2rc" -eq 0 ]; then
    ok "验证全绿（real-device=$vrc, e2e=${e2rc}）→ 结论写 $out/结论.md"
    return 0
  fi
  bad "验证有未通过（real-device=$vrc, e2e=${e2rc}）→ 看 $out/结论.md"
  return 1
}

if [ "$MODE" = "once" ]; then
  run_verify
  exit $?
fi

# ---------------------------------------------------------------- 轮询

say "1/2 设备检查"
if ! device_online; then
  bad "设备 $DEVICE 不在线"
  exit 3
fi
ok "设备在线：$DEVICE"

BASE_LINES=$(chain_lines); BASE_LINES=${BASE_LINES:-0}
BASE_PROMPTS=$(prompt_count); BASE_PROMPTS=${BASE_PROMPTS:-0}
info "起始链路：${BASE_LINES} 条，其中 prompt-start ${BASE_PROMPTS} 次"
info "现在请在手机上打开 HarmonyGo 发一条消息（任何一句都行）"
info "（注：场景采集每 5 分钟自己会涨一条 scene-collected，那个不算「发送」）"

say "2/2 守候（每 15 秒查一次，最多 ${HOURS} 小时）"
DEADLINE=$(( $(date +%s) + HOURS * 3600 ))
TICK=0
while [ "$(date +%s)" -lt "$DEADLINE" ]; do
  sleep 15
  TICK=$((TICK + 1))
  if ! device_online; then
    info "设备掉线（第 ${TICK} 拍），继续等"
    continue
  fi
  NOW=$(chain_lines); NOW=${NOW:-0}
  PROMPTS=$(prompt_count); PROMPTS=${PROMPTS:-0}
  # **只认 prompt-start 增长**——那是「发送」的唯一标志
  if [ "$PROMPTS" -gt "$BASE_PROMPTS" ]; then
    ok "检测到 prompt-start：${BASE_PROMPTS} → ${PROMPTS} 次（等了约 $((TICK * 15)) 秒）"
    run_verify
    exit $?
  fi
  # 2026-12-04 08:2x：心跳改成**每 4 拍（1 分钟）**写一行——
  # 原来 20 拍（5 分钟）才说一句话，人看不出「它还活着没」。
  if [ $((TICK % 4)) -eq 0 ]; then
    info "[$(date '+%H:%M:%S')] 已等 $((TICK * 15 / 60)) 分钟 · 链路 ${NOW} 条 · prompt-start 仍 ${PROMPTS} 次"
  fi
done

bad "等满 ${HOURS} 小时没有新链路记录"
info "可能原因：①没发消息 ②发了但走本机规则只写 route（那个也会让行数涨）"
exit 2
