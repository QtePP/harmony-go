# 桌面卡点击闭环 · 真机证据（2026-12-10 21:17–21:22）

> 本槽 = `schedule-d4bcbd4d`（鸿·自我构建 21:15）。prompt 的「让卡片能点开」仍是 11-29 旧指令
> （`capabilities.md` §3.1 已 PASS、12-10 12:19 已复验）→ **本轮不重做、不改成 postCardAction**。
> 12:15 只验了**负一屏**卡；本轮补 §3.1 最后一条边界：**桌面页那张卡**。
> 设备 `<serial>`（MLR-AL00 / API 26，§8.5 不写明文）、未锁屏、App `pid=15776`；**未部署**（设备跑 12-10 00:5x 构建）。
> 只读 hdc + 桌面/卡片交互；没改代码/测试/`docs/`/定时任务，没动 `dsh-payload.zip`/签名/发布/支付。

## 一句话结论

**桌面卡本来就在**（桌面**第 2 页**，form `105636407`；此前「桌面 8 页无卡」是过期/错误口径）——
本轮在它上面拿到**首次带来源/台账的完整闭环证据 PASS**（11-29 15:06 只验过 `#BACKGROUND→#FOREGROUND`，没有 `source=widget`/`len`）：
点卡 → `source=widget` + `delivered len=13` + 屏幕 13 字气泡 + 台账 `open`→`push running`→`push idle`；**反例** = 同屏卡外空白点击，无 opened 行、无 open 行、仍 `#BACKGROUND`。
顺带：我在卡片中心误加了一张重复卡（form `2100859927`），当场移除，`forms.json` 已回到 2 个（证据见下）。

## 关键事实（按发生顺序）

1. **21:17 进入**：`forms.json` = `["1253384991","105636407"]`（与 20:50 槽「forms=2」一致）
   → 负一屏卡（`1253384991`）+ 桌面卡（`105636407`）；桌面卡在 **page 2**（grid `WorkSpace_1`，bounds `[183,421][801,904]`）。
   → **纠正两处旧口径**：11-30「桌面 8 页里没有卡」、12-15「桌面页那张卡仍未验」——都不是当前事实。
2. **21:18 误加重复卡**：长按桌面空白 → 编辑桌面 → 卡片 → 搜索 `HarmonyGo` → 添加至桌面；
   `forms.json` 变 3 个（多 `2100859927`），page 2 出现两张同款卡（`after-add.jpeg`）。
3. **21:19 移除重复卡**：长按右侧新卡 → 菜单「移除」→ 确认框「是否移除 HarmonyGo 卡片」→ 移除；
   `forms.json` 回 `["1253384991","105636407"]`，page 2 只剩 `105636407`（`after-remove2.jpeg`）。**设备恢复原态。**
4. **21:19:51 点桌面卡中心 `(490,630)`**（点击前 `state #BACKGROUND`）→ 判据表全过（见下）。
5. **21:21 反例**：同屏、卡外空白 `(800,1500)` → 无 `Ability opened`、无 `QuickAskInbox`、台账无新 open、仍 `#BACKGROUND`。
6. **21:22 收尾**：`aa start` 把 App 拉回前台（5 分钟 interval 只在跑前台，不能让 21:50 槽看到停写）→
   `state #FOREGROUND`、根窗口 `bundleName=com.qtepp.harmonygo`、台账多一行 `open source=icon`（预期副作用）、`forms.json` 仍 2 个。

## 判据表（桌面卡正例 vs 同屏反例）

| 动作 | hilog（同一次动作） | 台账 `card-metrics.jsonl` | 屏幕 / 状态 |
|---|---|---|---|
| **正例** 21:19:51 点桌面卡 `(490,630)` | `Ability opened source=widget`（21:19:51.268）<br>`QuickAskInbox: delivered to page, len=13`（…282）<br>`Ability onForeground`（…291） | `open source=widget`（1796908791267）→ **+184ms** `push running`（…451）→ **+4.4s** `push idle`（…887） | 用户气泡「起身走两分钟，顺势伸展肩颈」= **13 字**（与 len=13 对账，`deskcard-after.jpeg`）；`state #FOREGROUND` |
| **反例** 21:21:2x 点卡外空白 `(800,1500)` | **无** `Ability opened source=`、**无** `QuickAskInbox` | 末行仍是 21:20:05.735 的 `push idle`，**无新 open 行** | 仍 `#BACKGROUND`（`counterexample-same-page.jpeg`） |

**判据**：正例 = 同一次动作里 `source=widget` + `delivered len=N` + 台账 `open source=widget` + 随后 `push running→idle`
+ 屏幕气泡字数 == N（13↔13）。反例 = 同一屏、同一注入方式、卡外空白 → 三个信号全无。

## 复跑命令（约 60 秒；`Home` 必须用字面量；翻页前先 dump 确认落点）

```bash
HDC=/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc
S=<serial>   # 按 `"$HDC" list targets` 取；本仓 §8.5 不写明文
P=/data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files/dsh-home/widget

# 0) 回桌面；本轮 Home 落点不固定（21:17 落负一屏、21:21 落 page 4）→ 每次先 dump 确认
"$HDC" -t $S shell "uitest uiInput keyEvent Home"; sleep 1
# 翻页直到 dump 出现卡（本轮 page 2 = SwiperPage_Grid_WorkSpace_1）
"$HDC" -t $S shell "uitest uiInput swipe 80 1300 1520 1300 600"; sleep 1
"$HDC" -t $S shell "uitest dumpLayout -p /data/local/tmp/l.json"
"$HDC" -t $S file recv /data/local/tmp/l.json /tmp/l.json
# grep 'SwiperPage_FormItem_com.qtepp.harmonygo_105636407' → bounds [183,421][801,904]（中心 490,630）

# 1) 正例：清日志 → 点卡中心 → 抓 hilog + 台账
"$HDC" -t $S shell "hilog -r"
"$HDC" -t $S shell "uitest uiInput click 490 630"; sleep 3
"$HDC" -t $S shell "timeout 4 hilog" | grep -E 'Ability opened source=|QuickAskInbox'
"$HDC" -t $S shell "tail -4 $P/card-metrics.jsonl"
"$HDC" -t $S shell "aa dump -l" | grep -A6 'Mission ID.*qtepp'   # 期望 state #FOREGROUND

# 2) 反例：回卡页、点卡外空白 → 三个信号应全无
"$HDC" -t $S shell "uitest uiInput click 800 1500"; sleep 3
"$HDC" -t $S shell "timeout 4 hilog" | grep -E 'Ability opened source=|QuickAskInbox'   # 期望空

# 3) 收尾：aa start 还原前台（保 interval）
"$HDC" -t $S shell "aa start -a EntryAbility -b com.qtepp.harmonygo"
```

## 原始件

- `before.txt` / `after-state.txt` / `final-missions.txt` / `final.txt`：点击前后 `aa dump -l` 状态、台账尾、根窗口 bundle
- `click-hilog.txt` / `click-ledger.txt`：正例 hilog 与台账
- `counterexample.txt`：反例（同屏卡外空白）hilog 与台账
- `forms-final.txt`：收尾 `forms.json` + `state.json` 原文
- 截图：`desktop-before.jpeg`（21:17 负一屏）、`longpress-mode.jpeg`、`editmode.jpeg`、`card-center.jpeg`（卡片中心）、
  `after-add.jpeg`（两张重复卡）、`after-remove.jpeg`（移除确认框）、`after-remove2.jpeg`（恢复一张）、
  `deskcard-before.jpeg`、`deskcard-after.jpeg`（13 字气泡）、`counterexample-blank.jpeg`、`counterexample-same-page.jpeg`、`final-app.jpeg`、`final-app2.jpeg`

## 边界 / 未验（诚实）

- **未部署、未改源码/测试/`docs`/定时任务**；没动 `dsh-payload.zip`/签名/发布/支付；没碰别人 ArkTS WIP。
- 桌面卡在**第 2 页**（第 1 页是天气挂件 + 大文件夹），不是第 1 页；负一屏卡（`1253384991`）**本轮未动**。
- **未验**：① 卡面 OCR / 7 条路径（本槽只做点击链路）；② 失败关闭/关权限反例；③ 「事实变化时投影会重写」（facts 未变）；
  ④ **本轮点击触发的自动推理自己写了一条日历**（截图可见 21:20–21:25「起身走两分钟 + 伸展肩颈」，`state.json.summaryKind=answer`）——
  这是 12-04 起 `from=widget → autoSend` 的**产品设计行为**，不是本轮改的；但设备日历因此多了 1 条测试事件（未删，属测试残留）。
- **副作用（如实记）**：① 正例点击触发一轮前台 turn → 台账 `open source=widget` 1 行 + `push running/idle`；
  ② 收尾 `aa start` → 台账 `open source=icon` 1 行（预期）；③ 输入框仍有 12-15 的「测试预填」测试残留（未清）。
- **口径来历未核**：`105636407` 这张桌面卡**本轮之前就在**（20:50 槽 forms=2 佐证），但何时被添加、为何 11-30 的 8 页扫描没扫到，未查；
  旧口径「重装会移除卡片」可能只对**全新安装**成立，`install -r` 类部署会保留挂件——这个假设**未验证**，别当结论用。
