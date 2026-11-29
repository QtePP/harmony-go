# 卡片视觉证据（负一屏 · 2026-11-30 00:46）

## 一、`19b141d`（卡片显示「记住 N 件事」）：**PASS**

**四项逐字对齐**（同一次 dump，`dump-with-card.json` 为机读原文，非截图转述）：

| 卡片上的文字（dump 原文） | `widget/state.json` | 对齐 |
|---|---|---|
| `空闲` | `"status":"idle"` | ✓ |
| `张三的电话是 13800138000。这个号码是你在联系人里选的这一位。需要我…` | `"summary"` 同文 | ✓ 逐字 |
| `记住 1 件事` | `"memoryCount":1` | ✓ 数字 |
| `内容更新于 00:06` | `"updatedAt":1795968388544`（= 00:06:28） | ✓ 到分钟 |

复跑（一条命令，从当前负一屏取）：
```bash
HDC=/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc
"$HDC" -t <serial> shell "uitest dumpLayout -p /data/local/tmp/d.json >/dev/null 2>&1; grep -oE '\"text\":\"[^\"]{2,40}\"' /data/local/tmp/d.json"
"$HDC" -t <serial> shell "cat <app>/files/dsh-home/widget/state.json"
```
**取证边界**：截图 `card-negative-one.jpeg` 抓的是同一屏但滚动位置不同（那一次 dump 没落在卡片上）。
所以**证据是 `dump-with-card.json`，不是截图**——按 `docs/ACCEPTANCE-GATES.md §5`，机读布局 > 截图。

## 二、`88ef4b9`（卡片显示「今天 N 个日程」）：**从 UNVERIFIED 改判为「上游数据恒空」——发现真缺口**

### 事实
- 负一屏今天**有 2 个日程**：`金融云晨会 上午09:20–09:40`、`场景化状态机方案讨论 14:10–15:10`（dump 第 54–57 行）
- 但 `workspace/DEVICE-STATE.md`（注意：不是 `dsh-home/workspace/`，是 `files/workspace/`）写的是：

```
- 时间：2026-11-30 00:15
- 剪贴板：张三
- 今天的日程：无
```

### 代码侧根因（file:line）
- 写快照：`entry/src/main/ets/host/NodeHost.ets:378-403`
  - `todayEvents < 0` → 写「（读不到，可能没给日历权限）」
  - `todayEvents === 0` → 写「**无**」
  - 读日程：`manager.getCalendar()` → `EventFilter.filterByTime(dayStart, dayEnd)` → `calendar.getEvents(filter)`
- **这条路径没有先调 `ensureCalendar()`**：`grep -n ensureCalendar` 只有 `HostBridge.ets:363/399`（工具路径 `calendar.add` / `calendar.list`）调用它，`NodeHost.ets` 一次都没有
- → 权限未授予时 `getEvents` 返回**空数组**（不抛异常），于是 `todayEvents = 0` → **「无权限」被静默写成「今天没有日程」**

### 为什么这不是「UNVERIFIED」而是缺口
`WidgetCard.ets:85` 的显示逻辑是 `if (this.calendarLabel.length > 0)` ——「没有就整行不显示」是**正确设计**。
所以卡片不显示日程行**是符合设计的**；真正的问题是**上游数据源恒为「无」**，导致这个功能永远不会显示。
**失败看起来像正常**：卡片看起来「今天没安排」，实际是「读不到」。

### 判据（已写进 `docs/ACCEPTANCE-GATES.md`）
> 任何「读不到」都不许渲染成「没有」。`DEVICE-STATE.md` 的日程字段必须三态：`无` / `N 个` / `（未授权，读不到）`，
> 且第三态必须能被卡片和会话区分出来。**判据命令**：删掉权限后重跑，`DEVICE-STATE.md` 必须出现「未授权」而不是「无」。

## 三、取证路径的坑（记下来，别再踩）
- `DEVICE-STATE.md` 在 `files/workspace/`，**不在** `files/dsh-home/workspace/`（我第一次找错了，返回 No such file）
- `uitest dumpLayout` 每次覆盖，**跨 shell 调用会丢**——dump 与解析必须在**同一条 shell 命令**里做
- 负一屏靠 `uinput -T -m 200 1000 2100 1000 400` 右侧滑进入；进去后**滚动位置会变**，截图与 dump 未必同刻同区
