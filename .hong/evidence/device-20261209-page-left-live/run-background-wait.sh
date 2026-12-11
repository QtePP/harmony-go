#!/usr/bin/env bash
# 2026-12-09 01:0x 受控实验第二段：页面已在后台，等「本该发生的下一拍 turn」是否发生 + 恢复
#
# 前置（已发生）：01:02:33 用 `uitest uiInput keyEvent Home`（字面量 Home，**不是** keyEvent 3）
#   把页面切到桌面 com.ohos.sceneboard；切之前最后一拍 turn t=1796749224472（01:00:24+08）。
# 预期：若「页面后台 → interval 停」成立，01:30:24 那拍 turn 不会出现；01:40:24 后监视器记 STALL。
#      若出现新 turn → 反证成立（turns 不依赖前台），立刻恢复。
set -uo pipefail

HDC=/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc
SN="${HONG_SERIAL:-<serial>}"
DSH=/data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files/dsh-home
APP=com.qtepp.harmonygo
EVID="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$EVID/../../.." && pwd)"
WATCH="$ROOT/.hong/evidence/page-watch.tsv"
STAMP="$(date +%Y%m%dT%H%M%S)"
LOG="$EVID/wait-$STAMP.log"
STATE=background

say()  { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*" | tee -a "$LOG"; }
hdcx() { "$HDC" -t "$SN" "$@" 2>/dev/null | tr -d '\r'; }
last_turn() { hdcx shell "tail -80 $DSH/context-ledger.jsonl" | grep -o '"t":[0-9]*' | cut -d: -f2 | sort -n | tail -1; }
ev_count()  { hdcx shell "wc -l < $DSH/ontology/behavior/events.jsonl" | tr -dc '0-9'; }
top_window(){ hdcx shell "rm -f /data/local/tmp/pw.json; uitest dumpLayout -p /data/local/tmp/pw.json >/dev/null 2>&1; grep -o '\"bundleName\":\"[^\"]*\"' /data/local/tmp/pw.json | head -1"; }
monitor_events() { awk '/PAGE_LEFT/{p++} /STALL/{s++} /BLIND/{b++} END{printf "PAGE_LEFT=%d STALL=%d BLIND=%d", p+0, s+0, b+0}' "$WATCH"; }

restore() {
  say "RESTORE: aa start $APP"
  hdcx shell "aa start -a EntryAbility -b $APP" | head -3
  STATE=restoring
}
cleanup() {
  if [ "$STATE" = "background" ] || [ "$STATE" = "restoring" ]; then
    say "TRAP: 退出前恢复 App"
    hdcx shell "aa start -a EntryAbility -b $APP" >/dev/null 2>&1
  fi
}
trap cleanup EXIT

base_turn=$(last_turn); base_events=$(ev_count)
say "start: base_turn=$base_turn base_events=$base_events top=$(top_window) monitor=$(monitor_events)"

contradiction=""
for i in $(seq 1 46); do
  sleep 60
  t=$(last_turn); e=$(ev_count); top=$(top_window)
  say "bg +${i}min: top=${top} lastTurn=${t} events=${e} monitor=$(monitor_events)"
  if [ -n "$t" ] && [ -n "$base_turn" ] && [ "$t" -gt "$base_turn" ] 2>/dev/null; then
    contradiction="turn_continued_at_${t}"
    say "H1-FALSE: 后台期间出现新 turn t=${t} → turns 不依赖页面在前台"
    break
  fi
done

restore
resumed=""
for i in $(seq 1 8); do
  sleep 15
  t=$(last_turn); e=$(ev_count); top=$(top_window)
  say "resume +$((i*15))s: top=${top} lastTurn=${t} events=${e}"
  if [ -n "$t" ] && [ -n "$base_turn" ] && [ "$t" -gt "$base_turn" ] 2>/dev/null; then resumed="turn:$t"; break; fi
  if [ -n "$e" ] && [ -n "$base_events" ] && [ "$e" -gt "$base_events" ] 2>/dev/null; then resumed="events:$e"; break; fi
done
if [ -z "$resumed" ]; then
  say "resume: 120s 内无新 turn/events → force-stop + start 配方"
  hdcx shell "aa force-stop $APP" >/dev/null
  hdcx shell "aa start -a EntryAbility -b $APP" | head -2
  for i in $(seq 1 8); do
    sleep 15
    t=$(last_turn); e=$(ev_count)
    say "resume2 +$((i*15))s: lastTurn=${t} events=${e}"
    if [ -n "$t" ] && [ -n "$base_turn" ] && [ "$t" -gt "$base_turn" ] 2>/dev/null; then resumed="turn2:$t"; break; fi
    if [ -n "$e" ] && [ -n "$base_events" ] && [ "$e" -gt "$base_events" ] 2>/dev/null; then resumed="events2:$e"; break; fi
  done
fi
STATE=front
say "===== SUMMARY ====="
say "base_turn=$base_turn base_events=$base_events"
say "background_contradiction=${contradiction:-none}"
say "resume=${resumed:-NO}"
say "monitor=$(monitor_events)"
say "final top=$(top_window) lastTurn=$(last_turn) events=$(ev_count)"
say "wait end"
