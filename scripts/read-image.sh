#!/usr/bin/env bash
# 读图：本地 Vision OCR（不联网）。优先用预编译的 .build/ocr，否则 swift 现场跑。
# 用法：
#   bash scripts/read-image.sh <图片…>              # 每张图一段连续文字
#   bash scripts/read-image.sh --lines <图片…>      # 文件/页码/置信度/行序/文字
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
mode="text"
if [ "${1:-}" = "--lines" ]; then mode="lines"; shift; fi
[ $# -gt 0 ] || { echo "usage: bash scripts/read-image.sh [--lines] <image...>" >&2; exit 2; }
raw=$(mktemp)
trap 'rm -f "$raw"' EXIT
if [ -x .build/ocr ] && [ scripts/ocr.swift -ot .build/ocr ]; then
  ./.build/ocr "$@" > "$raw" || exit $?
else
  swift scripts/ocr.swift "$@" > "$raw" || exit $?
fi
if [ "$mode" = "lines" ]; then cat "$raw"; exit 0; fi
awk -F'\t' '{ if ($1 != last) { if (last != "") print ""; print "### " $1; last = $1; print $5 } else print $5 }' "$raw"
