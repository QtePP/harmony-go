# 工具注册层真机复核：`calendar_today` 真调用 · **PASS**（2026-12-09 13:53）

> 设备 `<serial>`；本轮**不改代码、不部署**（`aa start` 预填 → 一次 `uitest uiInput click` → 只读 `hdc file recv` + 截图）。
> 目的：把 `docs/BASE-STATUS.md` §1 里「工具注册：真调用一次、关权限反例」中**前一半**用真机证据关上。

## 一句话结论

云端模型（`deepseek-official/deepseek-flash`）在真机上**真实调用了** `calendar_today`（不是「本机规则」兜底），
返回 `{"count":0}`（不含任何标题；第三态 `unreadable` 未触发），界面最终显示 `0`。
→ **「真调用一次」= 真机 PASS（当前部署载荷，2026-12-09 13:53）**。**「关权限反例」仍未验**（原因见 §5，不许算进 PASS）。

## 时间线（设备本地时间 +08:00，ts 毫秒）

| 时刻 | 事实 | 证据 |
|---|---|---|
| 13:53:28 | 预填：`aa start … --ps quickAskText "请调用 calendar_today 工具查今天有几个日程，不要用上下文快照，只回答数字"`（prefill-only，未发送） | `01-prefill.txt`、`02-layout-prefill.json`（输入框 bounds `[138,2339][1230,2466]`） |
| 13:53:40 | 点「发送」：`uitest uiInput click 1505 2402`（按钮 bounds `[1448,2350][1563,2455]`） | `03-click-send.txt` |
| 13:53:42 | turn 9 开始（session `c2bee278…`） | `05-turn9-events.jsonl` |
| 13:53:42.383 | 云端 `request/header`：`tools=9277`，工具表里 `calendar_today` 在第 1 个 | `04-session.v4.jsonl.zstd` |
| 13:53:43.253 | 模型发出工具调用：`{"name":"calendar_today","arguments":"{}"}` | `05-turn9-events.jsonl`（`tool/call`） |
| 13:53:43.347 | 运行时返回：`2026-12-09 没有日程` / `{"count":0}`，`isError:false` | 同上（`tool/result`） |
| 13:53:44.576 | 最终回答：`0`（界面「已完成 · 2 步」） | `05-turn9-events.jsonl`、`09-chat-answer-clean.jpeg` |
| 13:53:44.588 | turn 9 结束（completed） | 同上 |
| 13:53:44 | context-ledger：turn 9 step 1 `"tool":84,"n":1`（=本步 1 次工具调用），step 2 `n:0` | `10-ledger-turn9.txt` |

## 证据链（四个独立来源互相印证，不靠自述）

1. **界面**：`09-chat-answer-clean.jpeg`——那条消息下面「已完成 · 2 步」，回答 `0`（截图取自执行后 10 秒，无通知横幅遮挡）。
2. **运行时自己的会话日志**：`04-session.v4.jsonl.zstd`（177,460 B，`zstd -d` 可还原）→ `05-turn9-events.jsonl` 是其中 turn 9 的 11 条事件原文。
3. **另一套账**：`10-ledger-turn9.txt`（`context-ledger.jsonl` 的 turn 9 行）——`n:1`，与 ② 的 1 次 `tool/call` 对得上。
4. **结构断言**：`06-assertions.txt`（`zstd -d` 后对 `05` 跑）——A1 工具名、A2 返回键集合 ⊆ `{count,busyHour,unreadable}`、A3 无 `title`、A4 `count` 为整数 0、A5 最终文本。

## 关键原文（可逐字复核）

```
{"type":"tool/call","seq":183,"time":1796795623263,"data":{"turn":9,"step":1,"callId":"call_00_L7KMJjGr9MnJMSeU94Ff4669","name":"calendar_today","arguments":"{}"}}
{"type":"tool/result","seq":184,"time":1796795623347,"data":{"turn":9,"step":1,"message":{"role":"tool","toolCallId":"call_00_L7KMJjGr9MnJMSeU94Ff4669","content":[{"type":"text","text":"2026-12-09 没有日程\n{\"count\":0}"}],"isError":false}}}
{"v":2,"k":"s","t":1796795623352,"s":"c2bee278-4978-47ee-acf6-ecd66c9c6d85","turn":9,"step":1,"ms":1254,"tool":84,"n":1}
```

## 4. 一个更正：这条 gap 在状态页上过期了（别把本轮的复验当「首次」）

历史会话 `c2bee278-4978-47ee-acf6-ecd66c9c6d85` 里 `calendar_today` **真调用早就发生过**：

- turn 5（2026-12-04 11:21，daily-brief 技能链）：先 `skill` → 两次 `glob` 找不到 DEVICE-STATE.md → `calendar_today {"date":"2026-12-04"}` → 返回 `{"count":0}`；同轮还有 `sys_clipboard_read` 被拒的样本（`Error: the user did not allow this action (rejected)`）。
- turn 8（2026-12-08 18:00）：`sys_calendar_list` → `calendar_today {"date":"2026-12-09"}` → `{"count":0}`。

→ `docs/BASE-STATUS.md` 的「真调用一次」**从 12-04 起就该打勾**，只是没人回写状态页（该页最后更新 12-03）。
本轮给的是**当前载荷**（12-09 12:18 部署后）的复验：`calendar_today` 仍在工具表、仍能真调、仍只出白名单字段。**这不是首次验证，是复核。**

## 5. 未验（诚实，不许写成 done）

- **关权限反例（`unreadable:true`）未做**：`ohos.permission.READ_CALENDAR` 当前是 GRANTED——
  `DEVICE-STATE.md` 写「今天的日程：无」，而 `NodeHost.todayCalendarLabel` 的第三态文案是「（未授权，读不到）」，
  说明权限已授予且今天 0 个日程。设备 shell 无法撤销权限：`/system/bin/acm` 不可执行（`inaccessible or not found`）、
  `bm dump` 只读不授权。可行路径只有两条：**设置 UI 手动关（需人在场）**，或 **App 加调试开关**（与 `docs/FAIL-CLOSED-PROBE.md` 同一类改动）。
- 本轮**没有**验「日历标题不上卡面」的 ui 侧（那是 `hong-card-check` 的事，且今天无日程、无标题可泄）；本轮验的是**工具返回 JSON 结构**。
- 没有验锁屏/后台调用（不需要；`sys_*` 工具不依赖于卡片进程）。

## 6. 复跑（可复现，不用人手）

```bash
HDC=/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc
D=<serial>; F=/data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files
# 1) 预填（prefill-only，不自动发）
"$HDC" -t $D shell 'aa start -a EntryAbility -b com.qtepp.harmonygo --ps quickAskText "请调用 calendar_today 工具查今天有几个日程，不要用上下文快照，只回答数字"'
# 2) 布局里找「发送」按钮 bounds → 点中心（本轮中心 1505,2402）
"$HDC" -t $D shell "uitest dumpLayout -p /data/local/tmp/send.json"
"$HDC" -t $D shell "uitest uiInput click 1505 2402"
# 3) 取会话日志（本轮会话 c2bee278…，文件后缀 .zstd）
"$HDC" -t $D file recv "$F/dsh-home/sessions/<project-dir>/c2bee278-4978-47ee-acf6-ecd66c9c6d85/session.v4.jsonl.zstd" ./s.zstd
zstd -d -f ./s.zstd -o ./s.jsonl && grep '"name":"calendar_today"' ./s.jsonl | tail -3
# 4) 两套账对
"$HDC" -t $D shell "grep '\"turn\":9' $F/dsh-home/context-ledger.jsonl"   # 期望某行 n:1
```

## 7. 边界（本轮没做什么）

- **没改代码**（工作区 130 个未提交文件都不是本轮产生的）、**没 deploy**、**没写设备文件**（只读 + UI 两次动作：预填/点击）；
- 没动 `dsh-payload.zip` / 发布 / 签名 / 支付；**没写 `docs/`**；没改定时任务；没碰别人 ArkTS WIP；
- 测试消息落在 **12-03 起的测试会话** `c2bee278`（那条「你记得我什么？ hi」），**陈景翀自己的会话 `b48e6645` 未碰**；会话记录没删（要清再清）；
- 触发了一轮真实云端调用（用户自己的 API/额度，1 轮 2 步），与前几轮同形；
- 证据目录里 `02-layout-prefill.json` 顶部两条「发送失败：Invalid 'tools[0].name'」是 **12-03 的历史界面消息**（12-03 19:05 已修 `calendar.today→calendar_today`），不是本轮产生的；
- 原 `09-chat-answer.jpeg`（第一张截图）顶部带一条**无关的私人通知横幅**，已从证据删除、未提交；提交的是 `09-chat-answer-clean.jpeg`（重拍、无横幅）。

## 8. 同刻旁证（不是本轮的验收对象）

```
$ node scripts/hong-view-check.mjs
PASS  operator-view.json（投影 { "memoryCount": 2, "name": "陈景翀" }）
PASS  surface.json（A2UI surface）
mtime 两份产物同刻（差 0s） → EXIT=0

$ bash scripts/hong-base-check.sh
底座离线验收：全部通过（36 项）
```
