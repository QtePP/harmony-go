#!/usr/bin/env bash
# 2026-12-09 00:5x controlled probe ——「页面切后台 → 采样(turn)停」的受控测量 + PAGE_LEFT 活体正控
#
# 为什么要受控（而不是继续等自然样本）：
#   - 电源 dump 实测：`Current State: DIM` / `ScreenOffTime: Timeout=-1ms` / `Last Screen Off` ≈22.8h 前
#     → 屏幕不会自动睡，app 一直前台，自然 PAGE_LEFT 今晚大概率不会发生（监视器 29988 已 2h+ 0 事件）。
#   - 监视器从没抓到过 PAGE_LEFT / STALL 的活体正样本；「切后台→turn 停」只有间接证据（12-07 拉前台恢复采样）。
#
# 设计（事前写清预期，避免事后解释）：
#   1) 等一拍新的 advisory turn 落定（30min 节拍，约 01:00），记 baseline；
#   2) 立刻按 Home 把页面切走 → 期望 120s 内监视器日志出现 `PAGE_LEFT app->launcher`；
#   3) 后台等最多 40min：期望**没有**新 turn（lastTurn 单调涨到 ≥40min → 触发 `STALL`）；
#      若出现新 turn = 反证「后台不阻止 turn」，立刻恢复并记 CONTINUED；
#   4) `aa start` 恢复 → 期望 120s 内有新 turn / events 增加（resume）；
#      失败则 `aa force-stop` + `aa start` 再试（12-08 00:01 验过的配方）。
#
# 边界：只按 Home / aa start；不 deploy、不改配置、不写设备文件；结束时必须让 App 回到前台。
set -uo pipefail

HDC=/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc
SN="${HONG_SERIAL:-<serial>}"
DSH=/data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files/dsh-home
APP=com.qtepp.harmonygo
EVID="$(cd "$(dirname "$0")" && pwd)"
STAMP="$(date +%Y%m%dT%H%M%S)"
LOG="$EVID/probe-$STAMP.log"
ROOT="$(cd "$EVID/../../.." && pwd)"
WATCH="$ROOT/.hong/evidence/page-watch.tsv"
STATE=init

say()  { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*" | tee -a "$LOG"; }
hdcx() { "$HDC" -t "$SN" "$@" 2>/dev/null | tr -d '\r'; }

last_turn() {
  hdcx shell "tail -80 $DSH/context-ledger.jsonl" \
    | grep -o '"t":[0-9]*' | cut -d: -f2 | sort -n | tail -1
}
ev_count() {
  hdcx shell "wc -l < $DSH/ontology/behavior/events.jsonl" | tr -dc '0-9'
}
last_sample() {
  hdcx shell "cat $DSH/ontology/behavior/last-sample.json" | head -c 200
}
top_window() {
  hdcx shell "rm -f /data/local/tmp/pw.json; uitest dumpLayout -p /data/local/tmp/pw.json >/dev/null 2>&1; grep -o '\"bundleName\":\"[^\"]*\"' /data/local/tmp/pw.json | head -1"
}
watch_events() { grep -cE 'PAGE_LEFT|STALL|BLIND' "$WATCH" 2>/dev/null || true; }
watch_tail()  { tail -2 "$WATCH" 2>/dev/null | tr '\n' ' | '; }

restore_app() {
  say "RESTORE: aa start $APP"
  hdcx shell "aa start -a EntryAbility -b $APP" | head -3
  STATE=restoring
}

cleanup() {
  if [ "$STATE" = "background" ] || [ "$STATE" = "restoring" ]; then
    say "TRAP: 退出前恢复 App（state=${STATE}）"
    hdcx shell "aa start -a EntryAbility -b $APP" >/dev/null 2>&1
  fi
}
trap cleanup EXIT

say "probe start: serial=$SN log=$LOG"
say "baseline: lastTurn=$(last_turn) events=$(ev_count) sample=$(last_sample) top=$(top_window) watch_events=$(watch_events)"

# ---- phase 1: 等一拍新 turn（最多 8 分钟）----
base_turn=$(last_turn)
say "phase1: 等新 turn（baseline=${base_turn}，最长 480s）"
turn_seen=""
for i in $(seq 1 48); do
  sleep 10
  t=$(last_turn)
  if [ -n "$t" ] && [ -n "$base_turn" ] && [ "$t" -gt "$base_turn" ] 2>/dev/null; then
    turn_seen="$t"
    say "phase1: 新 turn 落定 t=${t}（等了 $((i*10))s）"
    break
  fi
done
[ -n "$turn_seen" ] || say "phase1: 480s 内没有新 turn（沿用 baseline=${base_turn}）"
sleep 8
turn_before_bg=$(last_turn)
ev_before_bg=$(ev_count)
say "phase1 done: turn_before_bg=$turn_before_bg events_before_bg=$ev_before_bg"

# ---- phase 2: 按 Home 切后台 ----
STATE=background
say "phase2: 按 Home（uitest uiInput keyEvent 3）"
hdcx shell "uitest uiInput keyEvent 3" | head -2
left_at=""
for i in $(seq 1 9); do
  sleep 10
  top=$(top_window)
  say "  +${i}0s top=$top watch=$(watch_tail)"
  if ! echo "$top" | grep -q "bundleName\":\"$APP"; then left_at=$i; break; fi
done
if [ -z "$left_at" ]; then
  say "ABORT: 90s 内页面没切走（Home 未生效）；不恢复（App 仍在前台）"
  STATE=front; exit 2
fi
say "phase2: 页面已切走（${left_at}0s 内），后台计时开始"

# ---- phase 3: 后台等 40 分钟，看 turn 是否继续 ----
contradiction=""
for i in $(seq 1 40); do
  sleep 60
  t=$(last_turn); e=$(ev_count); s=$(last_sample)
  say "bg +${i}min: lastTurn=$t events=$e sample=$s watch_events=$(watch_events) watch=$(watch_tail)"
  if [ -n "$t" ] && [ -n "$turn_before_bg" ] && [ "$t" -gt "$turn_before_bg" ] 2>/dev/null; then
    contradiction="turn_continued"
    say "RESULT-ANTICIPATED-FALSE: 后台期间出现新 turn t=${t}（turns 不依赖前台）"
    break
  fi
done

# ---- phase 4: 恢复 ----
restore_app
resumed=""
for i in $(seq 1 8); do
  sleep 15
  t=$(last_turn); e=$(ev_count); top=$(top_window)
  say "resume +$((i*15))s: top=$top lastTurn=$t events=$e"
  if [ -n "$t" ] && [ -n "$turn_before_bg" ] && [ "$t" -gt "$turn_before_bg" ] 2>/dev/null; then resumed="turn:$t"; break; fi
  if [ -n "$e" ] && [ -n "$ev_before_bg" ] && [ "$e" -gt "$ev_before_bg" ] 2>/dev/null; then resumed="events:$e"; break; fi
done
if [ -z "$resumed" ]; then
  say "resume: 120s 内无新 turn/events → 走 force-stop + start 配方"
  hdcx shell "aa force-stop $APP" >/dev/null
  hdcx shell "aa start -a EntryAbility -b $APP" | head -2
  for i in $(seq 1 8); do
    sleep 15
    t=$(last_turn); e=$(ev_count)
    say "resume2 +$((i*15))s: lastTurn=$t events=$e"
    if [ -n "$t" ] && [ -n "$turn_before_bg" ] && [ "$t" -gt "$turn_before_bg" ] 2>/dev/null; then resumed="turn2:$t"; break; fi
    if [ -n "$e" ] && [ -n "$ev_before_bg" ] && [ "$e" -gt "$ev_before_bg" ] 2>/dev/null; then resumed="events2:$e"; break; fi
  done
fi
STATE=front

say "===== SUMMARY ====="
say "turn_before_bg=$turn_before_bg events_before_bg=$ev_before_bg"
say "instrument: PAGE_LEFT=$(awk '/PAGE_LEFT/{n++} END{print n+0}' "$WATCH" 2>/dev/null) STALL=$(awk '/STALL/{n++} END{print n+0}' "$WATCH" 2>/dev/null) BLIND=$(awk '/BLIND/{n++} END{print n+0}' "$WATCH" 2>/dev/null)"
say "background_contradiction=${contradiction:-none}"
say "resume=${resumed:-NO}"
say "final top=$(top_window) lastTurn=$(last_turn) events=$(ev_count) sample=$(last_sample)"
say "probe end"
