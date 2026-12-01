# 卡片指标：近 7 天窗口 —— 真机对账（2026-11-30 23:13–23:20）

- 设备：平板 MLR-AL00 / `6MFGK26527000022`（横屏 2560×1600；23:12 恢复在线）
- 部署：`bash scripts/deploy.sh 6MFGK26527000022` → `BUILD SUCCESSFUL` + `Smoke: PASS`，
  `OLD_PID=60480 → NEW_PID=60625`；页面诊断里 bridge `pid: 60625`、boot `updatedAt 15:13:34Z` = **这版 HAP**。
  基线 commit `08fcee2` + 工作区 3 个未提交源码文件（本轮已入库 `965b8e0`）。

## 1. 页面（设置 → 诊断，横屏坐标）
```bash
HDC=/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc; S=6MFGK26527000022
"$HDC" -t $S shell "uinput -T -c 2477 161"        # 右上 ⚙ 打开设置
# 滚到「保存 / 诊断」（横屏：fling 起点必须在 sheet 内 x≈1270）
"$HDC" -t $S shell "uitest uiInput fling 1270 1450 1270 650 3000 40"   # ×N（本轮 5–6 次到「dsh 能力开关」，再 1 次）
"$HDC" -t $S shell "uitest dumpLayout -p /data/local/tmp/layout.json"  # 机读页面全文（比截图可靠）
```
页面 `--- card metrics ---` 段全文（`page-text.txt`，23:20:26 从 layout dump 提取）：
```
台账行数 144
  全部 App 打开          120   其中从卡片 21，非卡片 99
  按来源： icon 55 / other 37 / widget 21 / quickask 5 / share 2
  内容变化送达桌卡次数   24   ← 分母是上界：真曝光拿不到
  1) 卡片打开占比           18%
  2) 每次刷新打开率         88%
  3) 近7天卡片打开占比       18%   （窗口打开 120/120，排除 0）
  4) 近7天每次刷新打开率     88%   （窗口推送 24/24，排除 0）
```
截图 `panel.jpeg`（23:20 同刻画面；3)/4) 两行在截图里被面板高度裁切，全文以 layout dump 为准）。

## 2. 同刻 CLI（23:20:29，`cli.txt`）
```bash
bash scripts/card-metrics.sh 6MFGK26527000022
```
8 行逐项相等（差异只有 shell 输出里的 `**` markdown 与列宽空格）。

## 3. 判据与边界
- **PASS 的范围**：页面 8 行 == CLI 同刻逐行（含新增 `3) 近7天…` / `4) 近7天…` 两行）。
- **不是 PASS 的部分**：台账只有 ~1.5 天（最早 `ts≈1795939501049`），窗口数 == 全量、排除 0
  → **口径已接、窗口未被真数据区分**（D-010 第 4 条，不许写 PASS）。过滤机制只在合成台账上证过：
  跨 7 天边界的 8 行 → 全量 打开5/卡片3=60%，窗口 打开2/卡片1=50%，排除 3 行。
- **并发备注**：23:22 出现另一条线的证据目录 `.hong/evidence/window-20261130/`（含 144 行台账 dump、
  两份 layout dump），与本轮同一结论；本目录只记我这条线的读数，不合并两份账。
