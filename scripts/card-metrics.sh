#!/usr/bin/env bash
#
# 卡片指标：把设备上的 `card-metrics.jsonl` 读出来，算两个**不可互换**的比率。
#
# 用法：
#   bash scripts/card-metrics.sh                    # 自动选第一台设备
#   bash scripts/card-metrics.sh <serial>
#   bash scripts/card-metrics.sh <serial> --json    # 机器可读
#
# 为什么要两个比率（口径写在 entry/src/main/ets/common/WidgetState.ets 顶部）：
#   1. 卡片打开占比   = 从卡片打开 / 全部 App 打开        —— 完全可数，可信
#   2. 每次刷新打开率 = 从卡片打开 / 内容变化送达桌卡的次数 —— **分母是上界**
#      （真曝光拿不到：onChangeFormVisibility 文档限定系统应用 + formVisibleNotify）
#
# 数据来自真机沙箱目录，只读，不写设备。

set -uo pipefail

HDC=${HDC:-/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc}
BUNDLE=com.qtepp.harmonygo
DEVICE="${1:-}"
MODE="${2:-}"

if [ ! -x "$HDC" ]; then
  echo "找不到 hdc：$HDC（用 HDC=/path/to/hdc 覆盖）" >&2
  exit 1
fi

if [ -z "$DEVICE" ]; then
  DEVICE=$("$HDC" list targets 2>/dev/null | head -1 | tr -d '[:space:]')
  [ -n "$DEVICE" ] || { echo "没有在线设备（hdc list targets 为空）" >&2; exit 1; }
fi

# `ls /data/app/el2` 对 shell 是 Permission denied（不能枚举用户目录），但已知具体路径可读，
# 所以按常见 user id 逐个探测，别指望 glob。
DIR=""
for UID_DIR in 100 0 1 10 101 102; do
  CAND="/data/app/el2/$UID_DIR/base/$BUNDLE/haps/entry/files/dsh-home/widget"
  if "$HDC" -t "$DEVICE" shell "[ -d $CAND ] && echo yes" 2>/dev/null | grep -q yes; then
    DIR="$CAND"
    break
  fi
done
[ -n "$DIR" ] || { echo "设备上没找到 dsh-home/widget（App 装过吗？沙箱目录不是 shell 可读？）" >&2; exit 1; }

LEDGER="$DIR/card-metrics.jsonl"
if ! "$HDC" -t "$DEVICE" shell "[ -f $LEDGER ] && echo yes" 2>/dev/null | grep -q yes; then
  echo "还没有指标台账：$LEDGER" >&2
  echo "（卡片加过桌面、且 App 推过一次新内容之后才会有第一行）" >&2
  exit 1
fi

"$HDC" -t "$DEVICE" shell cat "$LEDGER" 2>/dev/null | tr -d '\r' | python3 -c '
import json, sys

MODE = sys.argv[1] if len(sys.argv) > 1 else ""
rows = []
for line in sys.stdin:
    line = line.strip()
    if not line:
        continue
    try:
        rows.append(json.loads(line))
    except ValueError:
        pass  # 半行（正在追加）不算

opens = [r for r in rows if r.get("event") == "open"]
widget = [r for r in opens if r.get("source") == "widget"]
pushes = [r for r in rows if r.get("event") == "push"]

# 来源分桶（2026-11-29 起）：widget / quickask / shortcut / share / icon。
# 旧台账里的 `other` 保留为它自己的桶，不并进 icon——那是不同口径的证据。
sources = {}
for r in opens:
    src = r.get("source") or "unknown"
    sources[src] = sources.get(src, 0) + 1
ordered = {k: sources[k] for k in sorted(sources, key=lambda s: (-sources[s], s))}

def pct(num, den):
    return "n/a" if den == 0 else f"{num / den:.0%}"

share = pct(len(widget), len(opens))
per_refresh = pct(len(widget), len(pushes))

payload = {
    "rows": len(rows),
    "opens": len(opens),
    "opens_from_widget": len(widget),
    "opens_other": len(opens) - len(widget),
    "open_sources": ordered,
    "pushes": len(pushes),
    "card_open_share": share,
    "open_rate_per_refresh_upper_bound": per_refresh,
}
if MODE == "--json":
    print(json.dumps(payload, ensure_ascii=False))
else:
    print(f"台账行数 {len(rows)}")
    print(f"  全部 App 打开          {len(opens):>3}   其中从卡片 {len(widget)}，非卡片 {len(opens) - len(widget)}")
    print("  按来源： " + " / ".join(f"{k} {v}" for k, v in ordered.items()))
    print(f"  内容变化送达桌卡次数   {len(pushes):>3}   ← 分母是**上界**：真曝光拿不到")
    print(f"\n  1) 卡片打开占比        {share:>6}   （可信，用这个汇报）")
    print(f"  2) 每次刷新打开率      {per_refresh:>6}   （只作趋势参考，别拿它判卡片有效性）")
' "$MODE"
