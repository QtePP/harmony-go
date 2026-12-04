# 成功轮次 `turnFinished` 通知路径 · 真机验收 · 2026-12-04 21:02 · **PASS**

> 设备 `6MFGK26527000022`；**本轮不构建、不部署、不改代码**（`aa start` / `uitest uiInput` / 读台账 / 截图 OCR）。
> 待验的东西来自 `.hong/capabilities.md` §3.3 的「小缺口：只验了 `turnFailed`，成功轮次的 `turnFinished` 未验
> ——云端故障下造不出成功轮次」。12-04 08:02 云端轮次已恢复，所以这条现在能验。

## 一句话

前台发一句 → 看到 `status=running` 立刻 Home → 回合在**后台**成功结束 → 通知中心出现「回答已完成」+ 答案正文
→ 点通知 → `card-metrics.jsonl` 落 `{"event":"open","source":"notification"}`、hilog `Ability opened source=notification`。
**`turnFinished` 成功路径真机成立**，`notification` 桶对成功/失败两条路径都成立。

## 时间线（设备本地时间 +08:00，ts 毫秒）

| 时刻 | 事实 | 证据 |
|---|---|---|
| 21:02:11.554 | 一轮 turn 开始（`session d06c6bb2…`，注入 6 段） | `05-metrics-ledger-hilog.txt` |
| 21:02:14.380 | 云端一步：`p=deepseek-official / m=deepseek-flash / out=292 / n=0`（**真调用云端**，不是本机规则兜底） | ledger `{"v":1,…}` |
| 21:02:14.704 | `push running`（卡片进「正在跑」） | card-metrics |
| 21:02:15.5 | 按 Home（`uinput -K -d 1 -u 1`）→ App 后台 | — |
| 21:02:17.310 | `push idle`（= turn/end；App 在后台 → `Notify.turnFinished` 发布） | card-metrics |
| 21:02:44 | 下拉通知中心：**「回答已完成」+ 答案正文** | `02-shade-turnfinished.jpeg`、`03-shade-layout.json`、`04-notification-row.txt` |
| 21:02:47.932 | 点那条通知 | — |
| 21:02:47.932 | `{"ts":1796389367932,"event":"open","source":"notification"}` | card-metrics（604 行里第 2 条 `notification`） |
| 21:02:47.933 | `I A00000/com.qtepp.harmonygo/testTag: Ability opened source=notification` | hilog |

通知原文（layout 节点 `[168,1647][1432,1848]`）：
`回答已完成, 刚刚, 你好！我这边只记着你叫陈景翀、对花生过敏这两条，需要我记住别的，说一声就行。`
截图 OCR 回读到同样两行（`read-image.sh`，见下）——**不是只信 dumpLayout**。

## 复跑步骤（可复现，不用人手）

```bash
HDC=/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc
D=6MFGK26527000022; F=/data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files
# 1) 预填（quickAsk 是 prefill-only，不会自动发）
"$HDC" -t $D shell 'aa start -a EntryAbility -b com.qtepp.harmonygo --ps quickAskText "你好，用一句话回答我"'
# 2) 布局里找 Button '发送' 的 bounds → 点它（本轮 [1448,2362][1563,2467]，中心 1505 2414）
"$HDC" -t $D shell "uitest uiInput click 1505 2414"
# 3) 轮询到 running 立刻 Home（窗口很短，本轮 running→idle 只有 2.6 s）
"$HDC" -t $D shell "cat $F/dsh-home/widget/state.json"   # 直到 "status":"running"
"$HDC" -t $D shell "uinput -K -d 1 -u 1"
# 4) 等 state.json 回 idle → 下拉通知中心 → dumpLayout 找「回答已完成」
"$HDC" -t $D shell "uitest uiInput swipe 800 20 800 1600 400"
"$HDC" -t $D shell "uitest dumpLayout -p /data/local/tmp/shade.json"
# 5) 点通知（本轮坐标 800 1747）→ 台账必须多一行 source=notification
"$HDC" -t $D shell "uitest uiInput click 800 1747"
"$HDC" -t $D shell "tail -1 $F/dsh-home/widget/card-metrics.jsonl"
```
截图：`snapshot_display -f /data/local/tmp/x.jpeg -t jpeg`（**不带 `-t jpeg` 会报 `filename invalid`**，本轮踩过）。

## 文件

| 文件 | 是什么 |
|---|---|
| `02-shade-turnfinished.jpeg` | 通知中心截图（1600×2560，截于点通知前） |
| `03-shade-layout.json` | 通知中心 `uitest dumpLayout` 全量 |
| `04-notification-row.txt` | 从 layout 抽出的那条通知（含 bounds） |
| `05-metrics-ledger-hilog.txt` | card-metrics 尾 6 行 + 我方 turn 的 ledger 行 + hilog 行 + HAP 锚 |
| `01-home.png` → **未生成** | 第一次 `snapshot_display` 没写 `-t jpeg` 失败，保留说明不冒充 |

## 边界 / 未验

1. **锁屏可见性未验**：只看了下拉通知中心；锁屏是否显示同一正文（以及是否需要「锁屏隐藏敏感内容」）没测。
2. **长回答的通知正文长度未测**：`Notify.turnFinished(latestAnswerLine())` 未见显式截断。
3. **HAP 锚不完整**：`versionName 1.1.0`、`firstInstallTime 1795413350059`；本机型 `bm dump` **没有 `updateTime` 字段**。
   HEAD = `fe580ac`；工作区另有 `entry/**` 未提交改动（别的线在动），**部署时点不属本轮**。
   本次被测的 `Notify.ets` 路径无未提交改动（`git status -- entry/src/main/ets/common/Notify.ets` 为空）。
4. **测试消息落点**：屏幕上是 12-03 留的测试会话（两条 `hi` + 本机规则回复），本轮那句发进去的那轮是 `session d06c6bb2…`；
   **陈景翀自己的会话没碰**，测试会话记录也没删（要清再清）。

## 附带发现（不改代码，写给人拍板）

**通知正文 = 模型答案原文，只过 `maskSecrets`（`SecretMask.ets:47` 只遮「像凭据」的串），本轮正文含「对花生过敏」。**
桌面卡片那边已经用「场景摘要」绕开了 `summary` 旁路（12-03 23:00 起），但**通知这条旁路没被 `RESTRICTED-VIEW.md` §5.5 覆盖**——
通知中心/锁屏是旁人可见面，敏感事实随模型答案直接上屏。这与 §5.5 是同一类问题（自由文本旁路），
建议并入 §5.5 的方案 A（运营位不渲染自由文本）/ 或通知侧只显示「回答已完成」不带正文，二选一等人拍板。
