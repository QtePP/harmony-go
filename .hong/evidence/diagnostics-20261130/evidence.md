# 证据：卡片指标进「设置 → 诊断」页（2026-11-30 10:00–10:15）

> 源码锚：工作区 `086e555` + 2 个未提交文件（`WidgetState.ets` / `Index.ets`，等收口）
> 二进制锚：HAP 1.1.0 `updateTime 1796004366727` ⇔ 2026-11-30T10:06:06+08:00（deploy 那一刻）
> 设备：平板 MLR-AL00 / `<serial>`（序列号已清零）· 竖屏 1600×2560

## 改了什么

| 文件 | 改动 | 边界 |
|---|---|---|
| `entry/src/main/ets/common/WidgetState.ets` | +`metricsSummary()`（只读解析 `card-metrics.jsonl`，不写盘）+ `metricsLines()`（与 `scripts/card-metrics.sh` 逐行同文案）+ `percentLabel()` | 纯新增，未动 `recordOpen/recordPush/publish` |
| `entry/src/main/ets/pages/Index.ets` | `refreshDiagnostics()` 里加 `--- card metrics ---` 段（6 行，调 `WidgetState.metricsLines`） | 页面只负责显示，不解析 jsonl、不另算一套 |

## 验收命令与输出

### 1. 静态检查 0 error
```
$ bash scripts/test.sh arkts
✓ arkts（86 个文件）  全部通过
```

### 2. 部署
```
$ bash scripts/deploy.sh <serial>
BUILD SUCCESSFUL → Smoke: PASS → 进程已重启：OLD_PID=45314 → NEW_PID=45493
```

### 3. 正例：页面三项（`panel.jpeg`）
设置（右上 ⚙）→ 滚到底 → 诊断，面板原文：
```
--- card metrics ---
台账行数 135
  全部 App 打开          113   其中从卡片 19，非卡片 94
  按来源： icon 50 / other 37 / widget 19 / quickask 5 / share 2
  内容变化送达桌卡次数   22   ← 分母是上界：真曝光拿不到
  1) 卡片打开占比           17%   （可信，用这个汇报）
  2) 每次刷新打开率         86%   （只作趋势参考，别拿它判卡片有效性）
```

### 4. 对账：同刻 CLI 逐行相等（这不是两个账本）
```
$ bash scripts/card-metrics.sh <serial>
台账行数 135
  全部 App 打开          113   其中从卡片 19，非卡片 94
  按来源： icon 50 / other 37 / widget 19 / quickask 5 / share 2
  内容变化送达桌卡次数    22   ← 分母是**上界**：真曝光拿不到
  1) 卡片打开占比           17%
  2) 每次刷新打开率         86%
```
差异只有 shell 里的 `**` markdown 与列宽空格；数字逐项相同。

### 5. 反例（动态响应，排除「页面读常量」）
再制造**一次** `aa start`（等价点图标，落 `icon` 桶），重开诊断：
- 页面：`台账行数 136 / 全部 114 / 从卡片 19 / icon 51 / 推送 22`（`panel-after-open.jpeg`）
- CLI 同刻：`136 / 114 / icon 51 / 22` → **两边同为 +1，且只 +1**
- 若是硬编码/缓存，页面不会跟着台账变；它跟着变了。

## 诚实边界

- 面板只在**点「诊断」时**刷新（`toggle` 时会 `refreshDiagnostics()`），不是实时；看的时候是那一刻的台账。
- 数字是**测试期数据**（113 次打开里绝大多数是我自己按的），不是产品数据；不要拿它对外。
- 旧台账 37 行 `source=other` 仍单列，未并进 `icon`（D-007 口径：不改写台账）。
- 通知点击仍不可区分（`Notify.publish` 无 wantAgent → 落 `icon`）；`shortcut` 桶仍未被真机点过。

## 复跑（约 2 分钟）

```bash
HDC=/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc; S=<serial>
bash scripts/test.sh arkts                          # 期望 86 文件 0 error
bash scripts/deploy.sh $S                           # 期望 BUILD SUCCESSFUL + Smoke: PASS
"$HDC" -t $S shell "uinput -T -c 1521 163"          # 右上⚙
sleep 2
# 滚到「保存 / 诊断」（拖拽起点必须落在 sheet 内 y≈1800，起点在 2200 不会滚）
"$HDC" -t $S shell "uitest uiInput fling 800 1800 800 800 3000 40"
"$HDC" -t $S shell "uitest uiInput click 1067 1869" # 诊断
bash scripts/card-metrics.sh $S                     # 与页面数字逐行比
```

> 坑：`uinput -M -g` 与从 y=2200 起的 `uitest swipe` 都没能滚动这个 sheet；
> 起作用的是 fling 800→800（配合 swipe 1000 速度 + dircFling）。三个一起发即可稳定滚到按钮。
