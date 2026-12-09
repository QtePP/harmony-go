#!/bin/bash
# 2026-12-10 04:5x 受控实验：uitest uiInput keyEvent 3 vs keyEvent Home 谁是 Home
# 目的：给 hong-card-check.mjs:281 的修复带证据（keyEvent 3 非 Home，只唤醒屏幕）
set -u
HDC=/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc
SN=<serial>
probe() {
  "$HDC" -t "$SN" shell "uitest dumpLayout -p /data/local/tmp/kx.json >/dev/null 2>&1; grep -o '\"bundleName\":\"[^\"]*\"' /data/local/tmp/kx.json | head -1" 2>&1 | head -1
  "$HDC" -t "$SN" shell "hidumper -s PowerManagerService -a -s" 2>/dev/null | grep "Current State" | head -1
}
echo "=== T0 基线（App 在前台，先前 aa start 过）==="; probe
echo "=== T1 uitest uiInput keyEvent 3 ==="
"$HDC" -t "$SN" shell "uitest uiInput keyEvent 3" 2>&1 | head -1
sleep 2; probe
echo "=== T2 uitest uiInput keyEvent Home（字面量）==="
"$HDC" -t "$SN" shell "uitest uiInput keyEvent Home" 2>&1 | head -1
sleep 2; probe
echo "=== T3 还原：aa start 拉回 App ==="
"$HDC" -t "$SN" shell "aa start -a EntryAbility -b com.qtepp.harmonygo" 2>&1 | head -1
sleep 3; probe
echo "=== T4 pid ==="; "$HDC" -t "$SN" shell "pidof com.qtepp.harmonygo" 2>&1 | head -1
