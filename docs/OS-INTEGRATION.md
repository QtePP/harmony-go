# OS 级能力接入设计（HarmonyGo × 系统应用互联）

> 2026-11-28 朱要求：给 HarmonyGo 加鸿蒙生态的 OS 级功能，能和日程、笔记、短信等系统应用交互，
> 体现"OS 级 + 软件互联 + 人性化"。本文件是**设计**，实现按 §6 派给 session。
>
> 一句话定位：**HarmonyGo 不是"一个聊天 App"，是这台手机上 agent 层的那只手**——
> 系统里发生的事（分享/复制/日程/通知）能进来，agent 想做的事（建日程/发消息/开应用）能出去。

## 1. 权限现实（先查清楚，不设计幻觉）

从 SDK `PermissionDefinitions.json` 实测：

| 能力 | 权限 | grantMode | availableLevel | 第三方可用？ |
|---|---|---|---|---|
| 日历读写 | `READ/WRITE_CALENDAR` | user_grant | **normal** | ✅ 可（弹窗授权） |
| 剪贴板 | 无 | — | — | ✅ 可 |
| 通知 | 无（授权） | — | — | ✅ 已用 |
| 发短信 | `SEND_MESSAGES` | user_grant | **system_basic** | ❌ 不可直接发 |
| 读联系人 | `READ_CONTACTS` | user_grant | **system_basic** | ❌ 不可直接读 |
| 读通话记录 | `READ_CALL_LOG` | user_grant | system_basic | ❌ 不可 |

**结论**：短信/联系人这条**不硬闯权限**，改成 **Want 调起系统 UI + 预填**
（跳到系统短信/联系人页，用户点发送/选人）。这既合规，也更像"OS 级互联"而不是"绕过系统"。

## 2. 能力矩阵（按用户体验价值排序）

| # | 功能 | 系统入口 | 权限 | 体验 |
|---|---|---|---|---|
| **1** | **日程**：说"明天下午 3 点提醒我交 HAP"→ 直接写进系统日历 | `calendarManager.addEvent` | READ/WRITE_CALENDAR | 一句话变日程，和系统日历互通 |
| **2** | **剪贴板**：结果一键复制；复制文本进来直接处理 | `@ohos.pasteboard` | 无 | 任何 app 与 agent 之间零摩擦 |
| **3** | **分享接收**：任意 app「分享到 HarmonyGo」→ 直接进会话 | 已有 `ShareInbox` | 无 | 微信/浏览器/相册都能喂给它 |
| **4** | **Want 出口**：发短信（预填收件人+正文）、打开备忘录/微信/地图、拨号 | `startAbility(Want)` | 无 | 不越权，但用户少跳两次 |
| **5** | **通知**：后台跑完/等审批时提醒 | 已有 `Notify` | 无 | 已上线 |
| **6** | **服务卡片**：桌面 2×2 卡片显示「上一轮结果 / 正在跑 / 待确认」 | Form Kit | 无 | 不打开 App 就看到 agent 状态 |
| **7** | **意图框架**：对小艺说"用 HarmonyGo 帮我…"直接调起 | Insight Intent | 无 | OS 级第一入口，真正"OS 里的 agent" |
| **8** | **朗读**：结果读出来 | 已有 `ReadAloud` | 无 | 已上线 |

## 3. 架构：Node ↔ ArkTS 反向通道

现状（`NodeHost.ets:25`）：**Node 起 loopback JSON-RPC server，ArkTS 是 client**。
工具都活在 Node 侧，**要调系统 API 必须反向**（Node → ArkTS）。三条路：

| 方案 | 做法 | 评价 |
|---|---|---|
| A. 文件队列 | Node 写请求文件，ArkTS 轮询 | 简单但延迟高、易脏 |
| **B. 第二个 loopback server（选它）** | ArkTS `HostBridge.ets` 监听 `127.0.0.1:4518`，Node 侧工具 POST/JSON-RPC 调 | 干净、可测、可并发 |
| C. 复用现有 socket 协议 | 给 dsh SDK 加事件 | 要改 dsh 包，不划算 |

选 **B**：新增 `entry/src/main/ets/host/HostBridge.ets`，端口 4518（4517 已被 Python 服务占用·需现场确认），
只绑 `127.0.0.1`，只接受本进程 token（启动时随机生成，经 `NodeHost` 的 env 传给 Node 进程）。

## 4. Node 侧工具（新增 9 个，挂在 dsh payload 的 @ohos 插件里）

| 工具 | 入参 | 行为 | 风险 |
|---|---|---|---|
| `sys_calendar_add` | title, start, end, location?, notes?, remindMinutes? | 写系统日历 | 低（可删） |
| `sys_calendar_list` | from, to | 读未来事件 | 低（只读） |
| `sys_clipboard_write` | text | 写剪贴板 | 低 |
| `sys_clipboard_read` | — | 读剪贴板（**先弹确认**） | 中（隐私） |
| `sys_share_text` | text, title? | 调系统分享面板 | 低 |
| `sys_open_app` | bundleName/uri, 白名单 | 拉起系统/三方 app | 中（白名单） |
| `sys_sms_compose` | to?, body | **只调起短信 UI 预填**，不直接发 | 低 |
| `sys_want` | action, uri, params | 通用 Want（受限白名单） | 中 |
| `sys_notify` | title, body | 发通知 | 低 |

**安全**：`sys_open_app` / `sys_want` 只允许白名单（系统日历、短信、联系人、备忘录、微信、DeepSeek、地图、设置）；
`sys_clipboard_read` 必须先 `ask_user` 确认；每个系统动作都写 `brain/audit/system-actions.jsonl`（谁、何时、什么）。

## 5. ArkTS 侧实现要点

```ts
// HostBridge.ets（示意）
import { calendarManager } from '@kit.CalendarKit'
import { pasteboard } from '@kit.BasicServicesKit'
import { common, Want } from '@kit.AbilityKit'

// 1. 每个方法一个 handler，统一 { id, method, params } → { ok, result | error }
// 2. 日历：getCalendarManager().getCalendar() → addEvent({ title, type, startTime, endTime, reminderTime })
// 3. 剪贴板：pasteboard.getSystemPasteboard().setData(pasteData) / getData()
// 4. Want：context.startAbility({ action, uri, parameters }) —— 短信用 ohos.want.action.sendToData + body 预填
// 5. 权限：首次调用 READ/WRITE_CALENDAR 前 requestPermissionsFromUser，拒绝就返回结构化错误（不重试）
```

模块配置：`module.json5` 加
`ohos.permission.READ_CALENDAR`、`ohos.permission.WRITE_CALENDAR`（都是 user_grant，装包不弹、用时弹）。

## 6. 分两批派工

**P0（这一批，可本机+真机验证）**
1. `HostBridge.ets`（loopback 4518 + token）与 `NodeHost` 传 token；
2. `sys_calendar_add` / `sys_calendar_list` / `sys_clipboard_write` / `sys_clipboard_read` / `sys_sms_compose` / `sys_open_app`；
3. 审计日志 + 白名单 + 剪贴板读取确认；
4. 真机验收：说一句话建日程 → 系统日历可见；复制一段 → agent 读到；`sys_sms_compose` 调起系统短信且正文预填。

**P1（下一批）**
- 服务卡片（Form Kit）：2×2 卡片，显示最近一条结果 / 正在跑的状态；
- 意图框架（Insight Intent）：注册 `ExecuteIntent`，小艺「用 HarmonyGo 帮我记一下…」→ 拉起并预填。

## 7. 验收标准（P0）

- [ ] `bash scripts/test.sh arkts` 通过；
- [ ] 真机：`sys_calendar_add("明天 15:00 交 HAP")` → 系统日历出现事件，标题/时间/提醒正确；
- [ ] 真机：`sys_clipboard_write` 后到别的 app 粘贴，内容一致；`sys_clipboard_read` 先弹确认；
- [ ] 真机：`sys_sms_compose` 打开系统短信，正文已填、不自动发送；
- [ ] 审计日志有每条系统动作；
- [ ] 拒绝权限时返回结构化错误而不是崩溃。

## 8. 不做（明确排除）

- 直接发短信 / 直接读联系人 / 读通话记录（system_basic，硬闯 = 上架被拒 + 越权）；
- 读备忘录数据库（无公开 API，只能 Want 打开或走分享）；
- 任何后台常驻监听剪贴板（耗电 + 隐私红线）。

## 9. 验收记录

> 2026-11-28 平板 MLR-AL00（HarmonyOS 7.0.0.111 / API 26）实测；HAP 1.1.0 + 本轮改动，
> `tools(39)`（Python 关，含 `sys_contact_pick` / `sys_triggers`）。证据：`dsh-home/brain/audit/system-actions.jsonl`（16 行）、系统日历 /
> 短信 / 设置截图、`bridge.log`。

| 项 | 状态 | 证据 |
|---|---|---|
| HostBridge 起服务 + token | **PASS** | boot-report `tools(37)` 含 6 个 `sys_*`；六个工具全部经 4518 成功调用；token 不放 req 时未测（Node 侧始终携带） |
| `calendar.add` 写系统日历 | **PASS** | 事件 ID 420；11-29 15:00–16:00 在系统日历可见；另有 ID 419（首版回复断连但写入成功，属重复） |
| `calendar.list` 读事件 | **PASS** | 返回 419/420 两条并带标题/时间；审计 `ok:true, 36 ms` |
| `clipboard.write` / `.read` | **PASS** | 写入 19 字符；系统键盘候选条显示该文本；读取先弹审批、允许后返回当前文本（25 字符） |
| `sms.compose` 预填不发送 | **FAIL（部分：只调起，未预填）** | `bm dump -n com.ohos.mms` 只声明 `ohos.want.action.sendData` + `file` UTD；`ohos.want.action.sendToData` 返回 16000019；回退打开的是短信列表，收件人/正文未预填。工具摘要已改成如实描述 |
| `app.open` 白名单 | **PASS** | `com.huawei.hmos.settings` 打开设置（截图）；`com.huawei.settings` 被 `E_NOT_ALLOWED` 拒绝（审计） |
| 审计日志 | **PASS** | `dsh-home/brain/audit/system-actions.jsonl` 16 行，含 at/tool/method/params/ok/ms/error；剪贴板只记字符数 |
| 权限拒绝不崩 | **PARTIAL** | 日历权限弹窗出现并允许；拒绝路径未单独实测（同类审批拒绝已验证 `SYS_DENIED` 且应用存活） |
| `contact.pick` 联系人选择器（零权限） | **PASS**（2026-11-30 00:06；**构建源码内容 = `3c95763`**（= HEAD `46c28e9` + card 线 3 个 `entry/**` 未提交改动，构建时未入库），二进制锚 = HAP 1.1.0(1010000) + `updateTime` 2026-11-30 00:02:32；之后 HEAD → `3aa7d7c`（父 `3c95763`），**均未重装**——对账时 HEAD 与 `updateTime` 对不上是正常的） | **两份证据同时在场**：① `uitest dumpLayout` 里工具行展开原文 **`已选择 1 位联系人：张三`** + `{"picked":1,"contacts":[{"name":"张三","phone":"13800138000"}]}`（[tool-output.json](evidence/contact-pick-20261130-0006-tool-output.json)、[tool-output.jpg](evidence/contact-pick-20261130-0006-tool-output.jpg)），模型回复「张三的电话是 **13800138000**。这个号码是你在联系人里选的这一位」（[reply.jpg](evidence/contact-pick-20261130-0006-reply.jpg)）；② 审计第 28 行 `{"at":"2026-11-29T16:06:27.054Z","tool":"sys_contact_pick","method":"contact.pick","params":{},"ok":true,"ms":65839}`。picker 侧：`已选 (0/1)` → 点「张三」行 → **`已选 (1/1)`** → 完成（[picker-1of1.json](evidence/contact-pick-20261130-0006-picker-1of1.json)）；dsh 会话 durable 日志同一条 `tool/result` 带同样 JSON（[session-excerpt.jsonl](evidence/contact-pick-20261130-0006-session-excerpt.jsonl)，session `31554ab3…`）。**前置**：平板原本**没有用户联系人**（只有系统「华为消费者服务热线」），本轮用联系人 App 新建测试联系人「张三 / 13800138000」，验后已删除、设备还原；完整命令/复跑清单/坑见 [contact-pick-20261130-0006.log](evidence/contact-pick-20261130-0006.log)。旧 FAIL 的原因（通讯录无用户联系人 + 新建 UI 被并行验收抢焦点）已在同文件 §5 对照 |
| 无障碍通知监听 | **FAIL（系统不列第三方服务）** | 扩展已注册（`bm dump`：`NotifyAccessibility` / `type: accessibility` / 进程 `com.qtepp.harmonygo:accessibility`），`accessibility_config.json` 也补了 `accessibilityAbilityTypes`/超时字段并重装；但 HarmonyOS 7.0.0.111 的「设置 → 关怀和无障碍」**没有第三方无障碍服务列表**（底部只有听觉辅助/交互控制），设置搜索 `HarmonyGo` 只出现应用页——用户没有可点的开启入口，`dsh-home/notifications.jsonl` 未生成。证据：`s5/s6/s8/s12.jpeg`（设置各段）与 `s7.jpeg`（搜索） |
| 触发器引擎：剪贴板规则 | **PASS**（2026-11-28 真机） | 规则 `clip-hap`（clipboard 含 HAP → 写回 `已识别: {match}`）经审批卡创建并 `confirmedAt` 落盘；复制含 HAP 文本后引擎 3 s 内改写剪贴板，审计行 `{"tool":"trigger","rule":"clip-hap","match":"HAP","action":"clipboard_write","ok":true}`，`triggers-state.json` 记 `lastClipboard:"已识别: HAP"` |
| 触发器引擎：日历规则 | **PASS**（2026-11-28 真机） | 规则 `calendar-soon`（calendar 30 分钟内 → notify）启用后，用 `sys_calendar_add` 建 19:28–19:58「日历触发验收」；引擎 19:16:37 触发：审计 `{"tool":"trigger","rule":"calendar-soon","match":"日历触发验收","action":"notify","ok":true,"ms":3,"result":{"text":"日历触发验收 还有 11 分钟"}}`，`triggers-state.json` 记 `calendar-soon:1795864597181`；此后两轮轮询（≥2 min）**未重复触发**（同规则 30 分钟冷却生效）。通知卡片未观察到：触发时应用在前台，`Notify.needsYou` 按设计静默；后台时段进程被系统挂起、引擎不轮询（见 STATUS 同日条）。 |

| 服务卡片 2×2（Form Kit） | **PASS**（2026-11-28 平板 MLR-AL00） | 搜索「HarmonyGo」→「卡片」→ 添加至桌面：卡片显示状态灯 + 40 字摘要 + 更新时间（[card-idle.jpg](images/os/card-idle.jpg)）。三个回合验证刷新：19:14 / 19:18 / 19:19 摘要随回合结束更新；19:20 一个长回合切到「● 正在跑」蓝色状态（[card-running.jpg](images/os/card-running.jpg)），19:23 回合结束回到「空闲」并换新摘要。卡片 `updateEnabled:false`、`updateDuration:0`，只有 App 状态变化推 `formProvider.updateForm`，无定时刷新。**2026-11-29 摘要选句修正**：卡片不再截整条回答的前 40 字（会截到「先说清楚一件事…」开场白），改为 `Index.summaryLine()` 逐行挑选——剥 markdown、跳 <8 字与纯标题、跳「先说清楚/首先/让我/好的/我来/下面/以下是」开头，优先取含「结论/已完成/已修/PASS/结果」的行，都没有才取第一行有效文本；通知正文同源。对比：[修前](images/os/card-misleading-2026-11-29.jpeg) / [修后](images/os/card-fixed-2026-11-29.jpeg) / [并排](images/os/card-before-after-2026-11-29.jpeg) |
| 后台通知两条路径（`turnFinished` / `turnFailed`）→ 点通知可归因 | **PASS**（成功路径 2026-12-04 21:02 真机；失败路径 2026-12-03 18:10 真机） | 成功路径：前台发一句 → 见 `widget/state.json` `status=running` 立刻 Home → 21:02:14 云端一步（`deepseek-official/deepseek-flash`，`out=292`、`n=0`）→ 21:02:17 turn/end 时 App 在后台 → 通知中心「回答已完成」+ 正文（截图 JPEG + `uitest dumpLayout` + OCR 回读三件同刻；`.hong/evidence/device-20261204/turnfinished/`）→ 21:02:47 点通知 → `card-metrics.jsonl` `{"event":"open","source":"notification"}`（604 行里第 2 条）+ hilog `Ability opened source=notification`。失败路径见 12-03 18:10（同一桶）。锚：HEAD `fe580ac`（被测 `Notify.ets` 无未提交改动；工作区另有 `entry/**` 未提交改动，非本轮部署）、HAP `versionName 1.1.0`、`firstInstallTime 1795413350059`（该机型 `bm dump` 无 `updateTime` 字段）。**未验**：锁屏可见性、长回答的通知正文长度。**附带发现（待拍板）**：通知正文 = 模型答案原文（仅 `maskSecrets` 遮凭据样式），本轮正文含「对花生过敏」→ 与受限视图 §5.5 同一类自由文本旁路，通知中心/锁屏尚未纳入白名单 |
| 意图框架 `HarmonyGoQuickAsk` | **FAIL（入口缺失，等价通道未接产品）** | 声明已进包并可见：`bm dump -n com.qtepp.harmonygo` 含 metadata `ohos.insight.intent` → `$profile:insight_intent`，`insight_intent.json` 绑定 EntryAbility（foreground），执行器实现 `onExecuteInUIAbilityForegroundMode` 并把文本推进 `QuickAskInbox`。**但本机没有可调起该意图的系统入口**：`hidumper -ls` / `samgr_dump` 无 InsightIntent 服务，`/system/bin` 无意图调试命令，debug 签名直装不在意图框架调试白名单（forum 实测同类报 `1000101101`），小艺只认预置垂域意图、不接受自定义 `HarmonyGoDomain`。**同一条预填链路已用等价 want 验证 PASS**：`aa start ... --ps quickAskText 帮我记一下明天下午三点开会` → App 被拉起、输入框预填该句、未自动发送（[quickask-prefill.jpg](images/os/quickask-prefill.jpg)）。缺：意图框架调试白名单/AGC 注册 + 一个能触发自定义意图的系统入口（或改用预置垂域意图） |

> **§9 记账约定（2026-11-30 加）：** 每条真机验收行都要带「git short SHA（+是否有未提交改动）/ HAP `versionCode` / `updateTime`」。
> `git rev-parse --short HEAD` 单独不够——设备上跑的常常是「HEAD + 工作区未提交改动」的构建；
> HAP 的 `versionCode` + `updateTime`（`bm dump -n <bundle>` 取）才是同一二进制的锚。
> `contact.pick`（§9:130）是首条按此格式补记的行。

**验收中修掉的真问题**（都写进了代码注释）：

1. **TCP 回复类型**：`TCPSocketConnection.send` 的 `data` 只收 `string | ArrayBuffer`；传 `Uint8Array`
   运行时报 401 “Parameter error”，Node 侧表现为「connection closed before a response」。首版日历写入
   因此「事件成功但回复丢失」，重试产生了重复事件 419/420。
2. **剪贴板空值**：`getPrimaryText()` 类型是 `string`，实际在无文本记录时返回 `undefined`，
   直接 `.length` 抛错；已按空剪贴板处理。
3. **`app.open` 只给 bundleName 不够**：设置页报 16000019，需要 abilityName；白名单补了
   calendar/mms/contacts/settings 四个主 Ability，仍保留 home action 回退。
4. **权限档位会关闭审批**：`danger-full-access` 的审批策略是 `never`，`sys_clipboard_read` 会被
   确定性地拒绝（2 ms，`SYS_DENIED`）——这不是 bug，是预设语义；验收时切到「平衡」才看到审批卡。

## 10. 权限判定（2026-11-28 追加：朱要求"加权限 + 读系统通知 + 提高自动化"）

从 `PermissionDefinitions.json` 逐条实测，结论是**分三种情况，不能一刀切**：

| 目标 | 权限 | availableLevel | grantMode | ACL 可行？ | 判定 |
|---|---|---|---|---|---|
| 发短信 | `SEND_MESSAGES` | system_basic | user_grant | 需华为签发的 profile 带 `acls.allowed-acls`，个人账号基本批不下来 | ❌ 不走 ACL |
| 读联系人 | `READ_CONTACTS` | system_basic | user_grant | 同上 | ❌ 不走 ACL |
| 读系统通知 | `NOTIFICATION_CONTROLLER` | **system_core** | system_grant | **绝对不可**（system_core 不开放） | ❌ |

**但三条都有合规的等价路径，且体验不比权限差：**

| 目标 | 合规路径 | 代价 | 体验 |
|---|---|---|---|
| 读联系人 | `contact.selectContacts()` —— 系统联系人选择器，**零权限** | 用户点一下选人 | 用户知道选了谁，比静默读取更安全 |
| 发短信 | Want 调起系统短信页 + 预填正文（P0 已做） | 用户点发送 | 发送权始终在用户手里 |
| **读系统通知** | **无障碍服务**（`AccessibilityExtensionAbility` + `EventType: 'notificationUpdate'`，API 26 起支持） | 用户在「设置 → 辅助功能」里手动开启 | 可读 `bundleName` / `contents[]` / `description`，**这是第三方唯一合法路径** |

调用前先试一次 ACL（`devecocli signature generate` 看 profile 是否带回 `allowed-acls`），
**批不下来就按上表走**，不硬闯、不伪造系统签名。

### 10.0 ACL 实测（2026-11-28，只读检查）

- 检查对象：`~/key_taharness/taharnessDebug.p7b`、`~/key_taharness/taharnessRelease.p7b`、以及
  `build-profile.signing.json5` 当前指向的 `~/.ohos/config/default_dshharmony_*.p7b`。
- 方法：`strings <profile>.p7b | grep 'allowed-acls'`（只读；**没有**重新申请账号权限、没有改签名材料）。
- 结果：三份 profile 的 `acls.allowed-acls` 都只有 `["ohos.permission.FILE_ACCESS_PERSIST"]`；
  **没有** `ohos.permission.SEND_MESSAGES`，也**没有** `ohos.permission.READ_CONTACTS`。
- **判定：ACL 不可用。** 按 §10 的等价路径执行：联系人走 `contact.selectContacts()`（零权限）、
  短信走 Want 预填（P0）、通知走无障碍服务（用户手动开启）。不硬闯、不伪造系统签名。

### 10.1 自动化引擎（提高自动化程度的核心）

通知/剪贴板/日历这些事件源一旦接入，就可以从"你问它答"变成"它看着你做事"：

```
事件源                         规则（本地）                      动作
────────────────────────────  ───────────────────────────────  ────────────────────────
通知（无障碍 notificationUpdate） { app:"短信", contains:"验证码" } → 提取 6 位码 → 写剪贴板 + 通知
剪贴板变化                       { type:"text", matches:… }        → 交给 agent 处理（新会话）
日历事件临近（每 15 分钟轮询）    { within:30min }                  → 通知 + 生成准备清单
分享进入（已有 ShareInbox）       { mime:"text/plain" }             → 直接进会话
```

规则存 `brain/triggers.json`（payload 侧），每条规则默认**关闭**，由用户在设置里逐条开启；
每次触发写 `brain/audit/system-actions.jsonl`；涉及读取内容（剪贴板/通知正文）的规则**必须先有用户授权**。
### 10.2 自动化引擎（实现分批）

| 批次 | 内容 | 状态 |
|---|---|---|
| A | HostBridge + 日历/剪贴板/短信预填/打开应用 | ✅ 已提交 `ec759b1`，真机 PASS（短信预填 BLOCKED） |
| B | 联系选择器 + 无障碍通知监听 | ✅ 代码在 `b91ff5e`；**选择器调起 PASS、选中未验**（平板无联系人，取消返回 0 人）；**通知监听 BLOCKED**（扩展已注册，未在系统设置开启，未捕获事件） |
| C | 触发器引擎（事件 → 规则 → 动作） | 已实现 `b91ff5e`（剪贴板真机 PASS；日历真机待验） |
| D | 服务卡片 / 意图框架（小艺入口） | 设计完成，待实现 |

C 的边界：规则存 payload 侧 `brain/triggers.json`，每条默认关闭；只做「用户开过的规则」；
每次触发写 `brain/audit/system-actions.jsonl`；通知正文只落本地，接模型前必须先有用户授权开关。

#### 10.2.1 C 批实现（`@ohos/dsh-trigger-engine`，2026-11-28）

- 规则文件：`<dsh-home>/brain/triggers.json`（首次运行自动写入两条**默认关闭**的示例）；
  仓库样例 `host/triggers.sample.json`。规则 = `{id, enabled, createdAt, confirmedAt?, cooldownMinutes,
  when:{source, match}, then:{action, params}}`，写入走 tmp+rename，状态另存 `triggers-state.json`。
- 事件源：`clipboard`（**只在存在已启用剪贴板规则时**每 3 s 经 HostBridge 读一次；无规则不读）、
  `calendar`（每 60 s 读一次 `calendar.list`；设计写的是 15 分钟，实装改为 60 s：一次调用 36 ms，
  且 30 分钟窗口的规则才可能被观测到）。**查询窗口要向后多留一天**：HostBridge 的
  `EventFilter.filterByTime` 只返回**完全落在 [from,to] 内**的事件（真机实测：19:14–19:44 的查询
  看不见 19:28–19:58 的事件，事件尾超出 to 就被裁掉），而规则只关心事件**开始**时间，所以
  `to = now + (window + 24h)`，再由 `matchCalendar` 判定；`notification`/`share` 只接受 schema，**未订阅**（B 批的无障碍
  通道回来后再接）。
- 动作：`notify`（HostBridge → `Notify.needsYou`，前台自动静默）、`clipboard_write`、`calendar_add`；
  `open_session` 留桩并返回 `skipped`（0.2.2-rc.5 没有暴露给插件的会话 API）。
- 定时器：dsh 给无 config 的插件传 `{}`，直接 `Config()` 会得到 `undefined` 轮询间隔
  （`Math.min(undefined, …)` = NaN → `setInterval` 1 ms，真机表现为空转），现改为字段级默认值兜底。
- 安全：默认全关；读内容类规则（clipboard/notification/share）即使手改 JSON 也必须 `confirmedAt`
  才能生效；`sys_triggers` 的 add/enable 会弹审批（真机截图见 §9）；每条规则默认 30 分钟冷却；
  每次触发写审计（含 rule id、匹配片段、动作结果）。

## 10.4 验收判定口径（2026-11-29 按朱的决策纪律收紧）

> **有条件的承兑视为拒绝**：任何"部分通过"都记为 **FAIL**，不写"PASS / BLOCKED"这种混合结论。

| 原写法 | 现判定 | 为什么 |
|---|---|---|
| 调起 PASS / 预填 BLOCKED（短信） | **FAIL** | 用户要的是"发一条预填好的短信"，不是"看到一个短信列表" |
| 调起 PASS / 选中未验（联系人，2026-11-28） | **FAIL**（已补齐：2026-11-30 改判 **PASS**，见 §9:130） | 用户要的是"拿到那个人的电话"，不是"看到选择器弹出来" |
| 等价 want 通道 PASS（意图） | **FAIL** | 通道能跑不等于用户能触发；产品入口不存在就是没做成 |
| 扩展已注册（无障碍） | **FAIL** | 注册不等于可用，用户没有开关就永远收不到通知 |

**只有整条链路走通才写 PASS。** 已 PASS 的七项（日历读写 / 剪贴板双向 / 打开白名单应用 / **联系人选择回传** / 剪贴板触发器 / 日历触发器 / 服务卡片 2×2）是端到端验过的。

## 11. 安全审查（HostBridge，2026-11-28 代码复核）

反向通道是本项目风险最高的新增面（Node 工具能驱动系统 API），逐条核过：

| 项 | 结论 | 证据 |
|---|---|---|
| 监听地址 | **仅 `127.0.0.1`**，不对外 | `HostBridge.ets:37 const HOST = '127.0.0.1'` |
| 认证 | 每请求校验 token；token 是**每进程随机 UUID**（`util.generateRandomUUID`），经环境变量 `DSH_HOST_BRIDGE_TOKEN` 交给 Node，不落盘、不进日志 | `HostBridge.ets:222,283`；`dsh-tool-system/index.js:65` |
| 端口冲突 | 4518 被占则自动换端口，并把实际端口回传 Node；拿不到就结构化报错不阻塞 | `HostBridge.ets:228-232` |
| 应用调起 | 10 个白名单 bundle + 每个 app 的已验证入口 ability；非白名单 `E_NOT_ALLOWED` | `HostBridge.ets:43-53,508` |
| URI 调起 | scheme 白名单，非白名单 `E_NOT_ALLOWED` | `HostBridge.ets:532-540` |
| 剪贴板读取 | 工具层先走审批（`sys_clipboard_read` 在 dsh 侧确认），允许后才读 | A 批验收表 |
| 审计 | 每个系统动作 append 到 `dsh-home/brain/audit/system-actions.jsonl`（时间/方法/参数摘要/结果/耗时） | 16 行实测 |
| 失败策略 | 系统 API 抛错（权限拒/无日历账户/目标 app 缺失）一律结构化错误，不崩、不静默 | `HostBridge.ets` 每个 handler |
| 无障碍通知 | 只落本地 `notifications.jsonl`（0600），**不喂模型**；需用户手动在系统设置开启 | `NotifyAccessibility.ets` 头注释 |

**未覆盖（如实记录）**：HostBridge 没有防「同机其它进程暴力猜 token」的限速（理论上 UUID 不可猜，但缺限速）；
端口回环服务在设备被 root 后不设防。二者都超出"正常用户态"威胁模型，记在这里不装作没有。

## 10.5 用「实质重于形式」重写能力账本（2026-11-29）

形式上是 39 个工具、8 项能力；实质上是「用户一句话，手机能替她做成的**几件事**」：

| 实质能力（用户视角） | 形式支撑 | 实质判定 |
|---|---|---|
| 「明天下午三点提醒我交 HAP」→ 日历里真的有 | `sys_calendar_add` + 系统日历 | ✅ 成立 |
| 「把这段复制走」/「看看我复制了什么」→ 剪贴板双向 | `sys_clipboard_*` | ✅ 成立（读取有审批） |
| 「打开设置/微信」→ 应用被拉起 | `sys_open_app` + 白名单 | ✅ 成立 |
| 「复制带 HAP 的东西自动改写」→ 规则触发 | trigger engine + 剪贴板 | ✅ 成立 |
| 「日历 30 分钟内有会就提醒我」→ 触发一次不轰炸 | trigger engine + 日历 | ✅ 成立 |
| 「不用打开 App 就知道它在干嘛」→ 桌面卡片 | Form Kit 2×2 | ⚠️ 形式成立、内容有 bug（在修） |
| 「帮我发条短信」 | `sys_sms_compose` | ❌ 只能打开短信列表，不能预填 |
| 「看看 XXX 的电话」 | `sys_contact_pick` | ❌ 选择器能开，拿不回电话（未验） |
| 「对小艺说一句就调起」 | Insight Intent | ❌ 系统不开放，产品入口不存在 |
| 「收到通知自动帮我处理」 | 无障碍 | ❌ 系统不列第三方无障碍服务 |

**结论**：真正能用的 6 件事，全是"用户一句话 → 系统里真的发生了一件事"；
剩下 4 件卡在**系统不给权限/不给入口**，不是实现能力问题。这 6 件就是产品的实质。

## 12. 跨应用读取 P0（2026-12-11）：能读的读深，读不到的不装作能读

> 陈景翀 2026-12-11：「跨系统跨应用读取信息」。
> 本地 SDK 事实来源：`/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/lib/PermissionDefinitions.json`（API 26）；
> 真机证据：`.hong/evidence/read-p0-20261211/`（审计台账原文 + 选择器布局 + 截图）。

### 12.1 一句话

三方应用能「跨系统跨应用读」的，只有**用户在场**的那几条：系统日历、剪贴板（前台）、联系人选择器、
文件/图库**选择器**、Download / Documents **公共目录**、分享入口、DataShare（发布方允许时）。
通知 / 短信 / 通话 / 联系人全库 / 相册全库 / 使用统计 / 屏幕内容**读不到**——权限级别锁死，不是实现问题。

### 12.2 能读 / 读不到（本地 SDK 实测的权限级别）

| 目标 | 权限 / 路径 | availableLevel | 结论 |
|---|---|---|---|
| 系统日历 | `READ/WRITE_CALENDAR` | normal | ✅ `sys_calendar_list/add`（已有） |
| 剪贴板（前台） | 无（读取时系统提示） | — | ✅ `sys_clipboard_*`（读取先审批） |
| 联系人 | `contact.selectContacts()` | 零权限（picker） | ✅ `sys_contact_pick`（用户选谁给谁；本次补全 phones/emails） |
| 文件（用户选） | `DocumentViewPicker` | 零权限（临时授权） | ✅ **新** `sys_file_pick` |
| 图片（用户选） | `photoAccessHelper.PhotoViewPicker` | 零权限（临时授权） | ✅ **新** `sys_photo_pick` |
| Download 目录 | `READ_WRITE_DOWNLOAD_DIRECTORY` | user_grant / **normal** | ✅ **新** `sys_userfile_list/read`（系统弹窗 + 单层只读） |
| Documents 目录 | `READ_WRITE_DOCUMENTS_DIRECTORY` | user_grant / normal | ✅ 同一 handler，`scope:"documents"`（设备 Documents 为空，未真机验） |
| 分享入口 | `ShareInbox` | 零权限 | ✅（已有，任意 app → 本应用） |
| 其他 app 主动共享的数据 | `dataShare` proxy + allowList | 无 | ✅（已有，发布方允许才可读） |
| 健康数据 | `READ_HEALTH_DATA` | user_grant / **normal** | ⛔ **本批不做**：Health Service Kit 需要华为账号、运动健康服务申请与 AGC `Client ID`（`devecocli docs` 实测文档要求），不是纯端侧能力 |
| 系统通知内容 | `NOTIFICATION_CONTROLLER` | system_grant / **system_core** | ❌ 绝对不可；无障碍旁路在本机 ROM 上也无法开启（§9/§10 已验 FAIL） |
| 短信 / 通话记录 / 联系人全库 | `RECEIVE_SMS` / `READ_CALL_LOG` / `READ_CONTACTS` | user_grant / **system_basic** | ❌ 三方拿不到（ACL 也不走） |
| 相册全库 | `READ_IMAGEVIDEO` | user_grant / **system_basic** | ❌ 只能 picker 逐张选 |
| 使用统计 / 屏幕内容 | 无公开 API / `CAPTURE_SCREEN` system_core | — | ❌ |

### 12.3 新工具（Node 侧 `@ohos/dsh-tool-system`，ArkTS 侧 `HostBridge`）

| 工具 | 入参 | 行为 | 隐私闸 |
|---|---|---|---|
| `sys_file_pick` | `suffixes?`、`max?` | 系统文件选择器 → 用户选中 → 复制进 `<filesDir>/imports/<批次>/`，返回 `{name,path,size,ext}` | 选择器本身=用户在场；每次写审计 |
| `sys_photo_pick` | `max?` | 系统图库选择器 → 同上（图片原样复制，交给 `read_image`） | 同上 |
| `sys_userfile_list` | `scope?`(download/documents)、`limit?`、`suffix?` | 列公共目录**单层**元数据（名称/大小/修改时间），新→旧，≤50 条 | ①系统目录权限弹窗（首次）②`approval` 档位为 `ask` 时每次弹审批卡 ③审计 |
| `sys_userfile_read` | `scope?`、`name`（单层文件名） | 读一个文件：文本 → 内联预览（≤64KB，截断显式标注）；二进制 → 复制进 imports 返回路径 | 同 list；`name` 拒绝 `/`、`\`、`..`、控制字符 |

实现要点：
- **导入目录**：`<filesDir>/imports/<YYYYMMDD-HHmmss>-<kind>-<rand>/`；dsh 的 `read`/`read_image` 可读
  （不在 `DSH_READ_DENY` 里），批次超过 **7 天**在下一次导入时清掉。
- **只读、单层**：`userfile_read` 不走子目录；`name` 非法直接 `E_BAD_PARAMS`。
- **授权生效慢半拍**：首次授予目录权限后同一秒的 list 会 `Operation not permitted`（实测），
  `HostBridge` 对 list/stat/copy 做 **3 × 250ms 有界重试**。
- **档位即审批策略**：`DSH_PERMISSION_MODE=danger-full-access` 时 dsh 的审批策略是 `never`
  （`approval.request` 立刻 `rejected`，实测 ms=2）——该档位读工具不再走审批 seam，
  由系统权限弹窗/选择器作为用户在场证明；`workspace-write` / `read-only` 仍每次弹卡。
  json 里带 `approval:"skipped(danger-full-access)"` 便于审计区分。
- 每个动作仍走统一审计：`dsh-home/brain/audit/system-actions.jsonl`（时间/工具/参数摘要/结果/耗时）。

### 12.4 验收（真机，2026-12-11）

| 工具 | 结果 | 关键证据 |
|---|---|---|
| `sys_userfile_list` | **PASS**（Download 3 项，含 51 B 测试文本） | 审计 `ok:true`；系统弹窗授权 hilog `GRANT result:1` |
| `sys_userfile_read` | **PASS**（51 B 原文回读） | 审计 `ok:true, ms=11`；聊天里代码块原文 |
| `sys_file_pick` | **PASS**（选择器 40.6 s → 导入 51 B） | 审计 `ok:true, ms=40596`；`imports/...-file-*` |
| `sys_photo_pick` | **PASS**（图库选择器 19.1 s → 导入 jpg） | 审计 `ok:true, ms=19121`；`imports/...-photo-*` |

设备：MLR-AL00 / API 26 / `tools(44)`（新工具在列）。完整命令、布局与未验边界见
`.hong/evidence/read-p0-20261211/notes.md`。

### 12.5 不做 / 下一步

- **不做**：后台常驻监听剪贴板/通知/相册变化（耗电 + 隐私红线）；全库扫描（权限不允许且产品不需要）；
  `READ_*` system_basic 权限的 ACL 硬闯（上架被拒 + 越权）。
- **常驻采集单独立项**（陈景翀 2026-12-11 拍板）：先按需读稳，常驻另写隐私状态机再开。
- **健康数据**：若要接，先完成 Health Service Kit 的华为侧申请 + AGC Client ID，再按「用户授权 → 读
  步数/睡眠」实现；不在本轮。
- 已读面的下一批候选：Documents 真机验、HEIC 转码、`sys_userfile_list` 子目录（当前故意只开一层）、
  联系人 picker 全字段真机回归。
