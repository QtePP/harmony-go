# 卡片点击闭环复验 · 真机证据（2026-12-10 12:19–12:21）

> 本轮 = `schedule-d4bcbd4d`（鸿·自我构建 12:15）。prompt 仍写 11-29 旧指令「让卡片能点开」；
> 本轮**不重做**，只复验当前构建（上次闭环复验 2026-11-30 00:08；之后 `LaunchSource` 分类器 / `EntryAbility` / `QuickAskInbox` 都有改动）。
> **未部署**：设备上跑的是 12-10 00:5x 部署的构建，App `pid=15776`；只读 hdc + `/data/local/tmp` 仪器文件。
> 设备序列号按 `AGENTS.md` §8.5 写作 `<serial>`。

## 一句话结论

**负一屏卡片点击在当前构建上 PASS（两次正例 + 两条反例，字数 12/13 两次对账）；顺带纠正一处过期口径：
12-04 起 widget 点击 = 自动推理（`autoSend`），不再是「只预填、不自动发」。**

## 判据与读数

| 动作 | 台账 `card-metrics.jsonl` | hilog（同一次动作） | 屏幕（截图/OCR） |
|---|---|---|---|
| 点负一屏卡片 12:19:11 | `open source=widget` → +180ms `push running` → +6.0s `push idle` | `Ability opened source=widget` / `QuickAskInbox delivered len=12` / `Ability onForeground` | 出现 **12 字**用户气泡「先站起来走两分钟，喝口水」+ 助手回答 |
| 再点一次 12:20:45 | `open source=widget` → +178ms `push running` → +6.1s `push idle` | `Ability opened source=widget` / `delivered len=13` | 2 秒时已见 **13 字**用户气泡「趁现在没安排，起身走两分钟」+「正在执行…」 |
| 反例 `aa start` 12:19:30 | `open source=icon` | `Ability opened source=icon`，**无** `QuickAskInbox` 行 | 预填框空 |
| 反例 `aa start --ps quickAskText 测试预填` 12:20:12 | `open source=quickask` | `source=quickask` / `delivered len=4` | 输入框预填「测试预填」，**不发送**（发送键可点） |

**判据**：正例 = 同一次动作里 `source=widget` + `delivered len=N` + 台账 `open source=widget` + 随后 `push running→idle`；
且屏幕气泡字数 == N（12↔12、13↔13）。反例 = `aa start` 落 `icon` 且**无**预填行；`quickask` 只预填不发送。

## 契约变更（本轮发现；旧口径过期，不是回归）

12-04 起 `QuickAskInbox` 契约改了：**`from=widget` 带 `autoSend=true`**——点卡片 = 确认这个猜测 → 页面自动推理一轮 →
回答完 `WidgetState.publish` 刷新卡面（`QuickAskInbox.ets:11-14` 注释；陈景翀 2026-12-04 05:34「没有自动推理生成重新刷新」）。
所以 11-30 证据里「点开 → 只预填、不自动发」对 **widget 路径已不成立**；insight intent / 快捷方式 / `aa start` 仍只预填。
本轮两次点击都看到 `push running` + 屏幕用户气泡（不是停在预填框），与代码注释一致。
`.hong/capabilities.md` §3.1 的「只预填、不自动发」已在本轮就地更正（带日期与证据指针）。

## 复跑命令（约 60 秒；`Home` 必须用字面量，`keyEvent 3` 在本机不是 Home——12-10 04:5x 受控实验）

```bash
HDC=/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc
S=<serial>   # 按 `"$HDC" list targets` 取；本仓 §8.5 不写明文
P=/data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files/dsh-home/widget

# 0) 基线：回桌面（负一屏），取卡 frame 中心
"$HDC" -t $S shell "uitest uiInput keyEvent Home"; sleep 1
"$HDC" -t $S shell "uitest dumpLayout -p /data/local/tmp/l.json"
"$HDC" -t $S file recv /data/local/tmp/l.json /tmp/l.json
# grep CardsView_CardFrame_com.qtepp.harmonygo → bounds [251,1651][771,2171]（中心 511,1911）

# 1) 正例：清日志 → 点卡中心 → 抓两行 + 台账
"$HDC" -t $S shell "hilog -r"
"$HDC" -t $S shell "uinput -T -c 511 1911"; sleep 3
"$HDC" -t $S shell "timeout 4 hilog" | grep -E 'Ability opened source=|QuickAskInbox'
"$HDC" -t $S shell "tail -3 $P/card-metrics.jsonl"

# 2) 反例 A：回桌面再 aa start → 应落 icon 且无预填行
"$HDC" -t $S shell "uitest uiInput keyEvent Home"; sleep 1
"$HDC" -t $S shell "hilog -r"; "$HDC" -t $S shell "aa start -a EntryAbility -b com.qtepp.harmonygo"; sleep 3
"$HDC" -t $S shell "timeout 4 hilog" | grep -E 'Ability opened source=|QuickAskInbox'

# 3) 反例 B：等效 quickask 入口 → 应落 quickask + 预填不发送
"$HDC" -t $S shell "uitest uiInput keyEvent Home"; sleep 1
"$HDC" -t $S shell "hilog -r"
"$HDC" -t $S shell "aa start -a EntryAbility -b com.qtepp.harmonygo --ps quickAskText 测试预填"; sleep 3
"$HDC" -t $S shell "timeout 4 hilog" | grep -E 'Ability opened source=|QuickAskInbox'
```

## 原始输出

- `pre.txt`：点前台账尾部 + App 状态（`Mission #929`、`#BACKGROUND`）
- `click.txt` / `click2.txt`：两次正例的 hilog + 台账
- `negative-icon.txt` / `negative-quickask.txt`：两条反例
- `final-ledger.txt`：收尾台账 + App 回 `#BACKGROUND`
- `after-tap.jpeg` / `after-tap-2.jpeg` / `quickask-prefill.jpeg` / `home.jpeg`：屏幕证据
- `layout-extract.txt`：卡 frame 坐标（完整 dump 未入库，一条命令可重建）

## 边界 / 未验（诚实）

- 点的是**负一屏「卡片」区的卡**（frame `[251,1651][771,2171]`）；**桌面页那张卡仍未验**——`capabilities.md` §3.1 的边界不变。
- **未验**：卡面刷新后的新 `suggest` 与受限视图投影 `memoryCount` 同刻对账（本轮只验点击→推理→push 链路）。
- 未部署、未改代码、未 force-stop、未写设备用户数据；收尾 App 回后台（`#BACKGROUND`），屏幕 AWAKE→DIM。
- **副作用（如实记）**：两次点击各触发一轮前台 turn → 观测流 229→231 行、`last-sample` bucket 12 点 `recorded:true`；
  `quickask` 反例在输入框留下预填文本「测试预填」（未清，属测试残留；下次发送/重启即清）。
- 另：截图里可见 App 会话中两条更早的 `session/prompt timed out after 600000ms` / `prompt is already in flight` 错误气泡——
  那是**本轮之前**的测试轮次残留，本轮未复核其成因（不属点击链路）。
