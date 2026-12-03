#!/usr/bin/env bash
#
# capture-baseline.sh — 采集 visual-diff 的基线 / 当前截图
#
# 由来（2026-12-01 20:05）：test.sh visual 已经接好（visual-diff.py + 自检 + 接进 all），
# 但**一道真实基线都没有**——设备断开，`hdc list targets` 是空的。
# 于是它永远 skip，而「skip 不是通过」。这个脚本把「怎么攒基线」变成一条命令，
# **并且设备不在时给出离线预案，而不是假装成功**。
#
# 用法：
#   bash scripts/capture-baseline.sh baseline           # 采集一批基线（人认过之后才算基线）
#   bash scripts/capture-baseline.sh current            # 采集当前截图（用于和基线比）
#   bash scripts/capture-baseline.sh baseline --allow-empty   # 允许空跑（调试用）
#   bash scripts/capture-baseline.sh import <图片> <界面名>  # 离线攒：导入本地截图当基线
#   bash scripts/capture-baseline.sh list               # 看现有基线/当前截图
#
# 退出码：
#   0 = 采集完成
#   3 = 无设备连接（SKIP，不假装成功）
#   2 = 用法错
#
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

MODE="${1:-}"
ALLOW_EMPTY=0
[ "${2:-}" = "--allow-empty" ] && ALLOW_EMPTY=1

BASE_DIR=".build/visual-baseline"
CUR_DIR=".build/visual-current"

# 与 test.sh 的 detect_device 同源：优先环境变量，其次 hdc list targets 的第一台
detect_device() {
  if [ -n "${HARMONY_DEVICE:-}" ]; then echo "$HARMONY_DEVICE"; return 0; fi
  local hdc
  hdc="$(command -v hdc 2>/dev/null || echo "/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc")"
  [ -x "$hdc" ] || return 1
  local sn
  # 2026-12-01 20:10 修：原来只 grep -v '^\[Empty\]$'，但 hdc 输出可能带 \r 或空格，
  # 结果 [Empty] 被当成设备序列号传下去，后面 hdc 命令全失败而脚本继续报成功（假绿）。
  # 改成正向匹配：只认「看起来像序列号」的行（字母数字，长度 ≥8，不含方括号）。
  sn="$("$hdc" list targets 2>/dev/null | tr -d '\r' | awk '{gsub(/^[[:space:]]+|[[:space:]]+$/,""); if ($0 ~ /^[A-Za-z0-9]{8,}$/) {print; exit}}')"
  [ -n "$sn" ] || return 1
  echo "$sn"
}

usage() { sed -n '2,25p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }

case "$MODE" in
  baseline) OUT_DIR="$BASE_DIR" ;;
  current)  OUT_DIR="$CUR_DIR" ;;
  import)
    # 2026-12-01 20:15 加：离线预案要**可执行**，不能只是一段文字。
    # 设备拿不到时，手动截图 → 一条命令导入 → 仍需人眼认。
    SRC="${2:-}"; NAME="${3:-}"
    [ -n "$SRC" ] && [ -n "$NAME" ] || { echo "用法：capture-baseline.sh import <图片> <界面名>" >&2; exit 2; }
    [ -f "$SRC" ] || { echo "✗ 找不到文件：$SRC" >&2; exit 2; }
    mkdir -p "$BASE_DIR"
    # 用 sips 校验它真的是图片（macOS 自带，零依赖）
    if ! sips -g pixelWidth "$SRC" >/dev/null 2>&1; then
      echo "✗ 不是可识别的图片：$SRC" >&2; exit 2
    fi
    DEST="$BASE_DIR/${NAME%.png}.png"
    if ! cp "$SRC" "$DEST"; then echo "✗ 导入失败：$SRC → $DEST" >&2; exit 3; fi
    [ -s "$DEST" ] || { echo "✗ 导入后文件为空：$DEST" >&2; exit 3; }
    echo "✓ 已导入基线：${DEST}（$(wc -c < "$DEST" | tr -d ' ') 字节）"
    echo
    echo "必做：打开这张图看一遍——它是不是你要的那个界面、有没有当场就是 bug。"
    echo "      基线错了，后面每次判决都会「正确地」给出错误答案。"
    exit 0 ;;
  list)
    echo "基线（${BASE_DIR}）："
    ls -l "$BASE_DIR"/*.png 2>/dev/null | awk '{print "  "$5" 字节  "$9}' || echo "  （空）"
    echo "当前（${CUR_DIR}）："
    ls -l "$CUR_DIR"/*.png 2>/dev/null | awk '{print "  "$5" 字节  "$9}' || echo "  （空）"
    exit 0 ;;
  *) usage ;;
esac

SN="$(detect_device)" || SN=""

if [ -z "$SN" ]; then
  if [ "$ALLOW_EMPTY" = "1" ]; then
    echo "SKIP：无设备连接（--allow-empty 允许空跑，但这不是成功）"
    exit 0
  fi
  cat <<'MSG'
SKIP：无设备连接（exit 3，不假装成功）

两种攒法：

  A. 真机（推荐，最可信）
     1. 手机开「开发者选项 → USB 调试」，连上后确认：
        hdc list targets          # 应看到序列号，不是 [Empty]
     2. bash scripts/capture-baseline.sh baseline
     3. **人眼认一遍** .build/visual-baseline/ 里的图——
        只能把人认过的图当基线，否则「第一次截图里的 bug」会被固化成「正确」。

  B. 离线（设备拿不到时）
     1. 手动截图（手机截图 / 已有设计稿 / 上次产物）
     2. 按界面命名放进 .build/visual-baseline/（如 card.png / settings.png）
     3. 同样要人眼认一遍

为什么必须人认：visual-diff 只回答「和基线比变了多少」，它**不回答「基线本身对不对」**。
基线错了，后面每次判决都会「正确地」给出错误答案。
MSG
  exit 3
fi

echo "设备：$SN"
mkdir -p "$OUT_DIR"
HDC="$(command -v hdc 2>/dev/null || echo "/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc")"

# 截当前屏。snapshot_display 写到设备临时目录再拉回来（hdc file recv 更稳）。
# 2026-12-03 14:2x 修：`snapshot_display -f xxx.png` 返回 `error: filename invalid!`——
# **它只接受 .jpeg 扩展名**，但错误时**退出码仍是 0**，于是 if ! 不触发，脚本继续拉一个不存在的文件。
SHOT_DEV="/data/local/tmp/visual-shot.jpeg"
# 2026-12-03 13:5x 修：macOS 的 `mktemp -t prefix` 会把 `prefix` 当字面量，
# 模板里的 `XXXXXX` 不被替换（实测得到 visual-shot-XXXXXX.d1syHlr6Ot），
# 于是后续 `cp` 找不到文件。改成显式模板 + TMPDIR。
# 再修：mktemp 创建的是 `visual-shot-XXXXXX` 本身，后面再拼 `.png` 就找不到了。
# 不要再加后缀——hdc snapshot_display 不要求扩展名也能写 jpeg。
TMP_LOCAL="$(mktemp "${TMPDIR:-/tmp}/visual-shot-XXXXXX")"
if ! "$HDC" -t "$SN" shell "snapshot_display -f $SHOT_DEV" >/dev/null 2>&1; then
  echo "✗ 截图失败：snapshot_display 不可用（设备可能锁屏 / API 不支持）" >&2
  echo "  替代：手动截图后放进 $OUT_DIR/" >&2
  exit 3
fi
# 2026-12-03 14:2x 修：**不信退出码，信文件**——snapshot_display 失败时退出码仍 0，
# 所以必须回读设备端文件大小。这是「假绿」链条的第二环。
SHOT_SIZE="$("$HDC" -t "$SN" shell "wc -c < $SHOT_DEV 2>/dev/null" 2>/dev/null | tr -d '\r\n ')"
if [ -z "$SHOT_SIZE" ] || [ "$SHOT_SIZE" -eq 0 ] 2>/dev/null; then
  echo "✗ 截图失败：设备端 $SHOT_DEV 不存在或为空（snapshot_display 退出码不可信）" >&2
  exit 3
fi
if ! "$HDC" -t "$SN" file recv "$SHOT_DEV" "$TMP_LOCAL" >/dev/null 2>&1; then
  echo "✗ 拉截图失败：hdc file recv $SHOT_DEV" >&2
  exit 3
fi
# 2026-12-03 14:2x 修：`hdc file recv` 拉不存在的文件也 exit 0——
# 所以第三环也要回读本地文件大小。
if [ ! -s "$TMP_LOCAL" ]; then
  echo "✗ 拉截图失败：本地 $TMP_LOCAL 为空（hdc file recv 退出码不可信）" >&2
  rm -f "$TMP_LOCAL"
  exit 3
fi

# 一张当前截图只能覆盖一个界面。所以按时间戳命名，人工重命名成界面名。
STAMP="$(date +%Y%m%d-%H%M%S)"
OUT="$OUT_DIR/screen-$STAMP.jpeg"
if ! cp "$TMP_LOCAL" "$OUT"; then
  # 2026-12-01 20:10 修：cp 失败原来是静默的，脚本继续打印「✓ 已保存」——
  # 这是假绿：文件根本没写成，却告诉人「有了」。
  echo "✗ 保存失败：$TMP_LOCAL → $OUT" >&2
  rm -f "$TMP_LOCAL"
  exit 3
fi
rm -f "$TMP_LOCAL"

# 3) 校验文件真的非空
if [ ! -s "$OUT" ]; then
  echo "✗ 保存后的文件是空的：$OUT" >&2
  exit 3
fi

echo "✓ 已保存：${OUT}（$(wc -c < "$OUT" | tr -d ' ') 字节）"
echo
echo "下一步（必须做）："
echo "  1. 打开这张图看一遍——它是不是你要的那个界面、有没有当场就是 bug"
echo "  2. 改名成界面名（如 card.png），否则下次比对时配不上对"
echo "  3. 跑 bash scripts/test.sh visual 看判决"
echo
echo "注意：baseline 和 current 里同名才算一对。只采集不认，等于没有基线。"
