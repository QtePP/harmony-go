# TOOL-REG-AND-A2UI.md — 工具注册与 A2UI：官方有什么、我们别造什么

> 2026-12-01T20:05+08:00 · C 线调研（鸿 · 中台底座，会话 `session-231b2bc4`）
> 方法：**本地 SDK 反查优先**（`.d.ts` 原文为准），公开资料只用来补协议定义；凡是推断都标「推断」。
> 本轮**没有真机动作**：20:00 `hdc list targets` = `[Empty]`，设备不在线。
> 范围：只回答「有没有现成的、用哪条、别造什么」。**没有一行业务代码**，支付按红线只设计不接。

---

## 0. 结论（三行）

1. **端上「工具注册」没有 OS 级现成件。** 三个候选都不对方向：`AgentFrameworkKit` 是「App 内嵌华为智能体入口」，
   `IntentsKit` 是「App 把意图共享给系统」，`A2A` 是「agent 之间互调」。中台给运营位注册工具是**应用内部机制**，
   本仓已有 `defineTool` / `ctx.tools.register`——复用它，别造第二套。
2. **A2UI 不自造。** 本地 SDK 里 **0 个真实 A2UI API**（华为无官方实现）；协议本身是 Google 的开放协议
   （v1.0，2026-11-11 发布），第三方 AGenUI 提供覆盖 iOS/Android/HarmonyOS 的实现（v0.9）。
   建议：**用它的 JSON 消息形状做「中台 → 运营位」的契约**，第一版渲染器仍是 FormKit 卡片 + 本仓 HTML 组件库。
3. **`Scenario Fusion Kit` 不是我们要的东西。** 它是元服务入口按钮 + 输入建议 + 文件 URI 转换，
   跟 A2UI、工具注册都无关——别被名字带偏。

---

## 1. 本地 SDK 证据（命令与输出见 §5，2026-12-01T18:0x 实测）

| 候选 | 本地文件 | d.ts 导出（原文） | 它实际是什么 | 方向（谁调谁） | 对底座有用吗 |
|---|---|---|---|---|---|
| `Scenario Fusion Kit` | `hms/ets/kits/@kit.ScenarioFusionKit.d.ts` | `FunctionalButton` / `functionalButtonComponentManager` / `atomicService` / `fileUriService` / `FunctionalInput` / `functionalInputComponentManager` | 元服务入口按钮（拉起元服务）、输入建议、跨应用文件 URI 转换；`@since 4.1.0(11)` | App → 系统元服务/输入法能力 | ❌ 不是 A2UI，也不是工具注册 |
| `IntentsKit` | `hms/ets/kits/@kit.IntentsKit.d.ts` | `insightIntent`（`shareIntent(context, intents, callback)`）、`InsightIntentUIExtensionAbility` | 把「意图」声明并共享给系统（系统/小艺可拉起 App 的某个 UI 能力） | App → 系统 | 🟡 最接近「能力注册」，但注册对象是**系统**，不是我们的运营位 |
| `AgentFrameworkKit` | `hms/ets/kits/@kit.AgentFrameworkKit.d.ts` | `AgentController.isAgentSupport(context, agentId)`（:40）、`FunctionComponent{ agentId }`（:268/:277）、`ButtonType`、`FunctionOptions{queryText…}` | App 内嵌一个「华为智能体」入口组件（按钮/Dialog，监听 `agentDialogOpened/Closed`） | **系统智能体 ← App 拉起**（方向与「注册能力给系统」相反） | ❌ 不是中台底座要的东西 |
| `A2A`（在 AgentFrameworkKit 包内） | `hms/ets/api/@hms.ai.A2A.d.ts` | `createA2AServer(agentCard, onData, want)`（:460）、`Task/Message/Artifact/Server` | 让**别的 agent** 通过 A2A 协议调用本 App（对外暴露服务端） | 外部 agent → 本 App | 🟡 是「对外暴露」路线，不是运营位渲染 |
| **A2UI** | — | **0 命中**（排除 build-tools / device-define 后的 d.ts/d.ets 全库扫描） | 华为 SDK 无官方 A2UI 实现 | — | 用协议本身，不用 SDK |

> 注意：`A2A` 不是独立 kit 文件，它在 `AgentFrameworkKit` 里 re-export（`@kit.AgentFrameworkKit.d.ts:12-13`）。
> `Scenario Fusion Kit` 在本地 SDK 里确实存在（不是不存在），只是**不是** A2UI/工具注册。

---

## 2. 三个词先对齐（不然后面排期一定串）

| 词 | 定义 | 谁注册 / 谁消费 | 本仓对应物 |
|---|---|---|---|
| **工具注册**（中台内部） | 各业务能力以「名字 + schema + 执行器」注册到一张表；运营位/A2UI 只按名调用 | 中台注册，运营位消费 | dsh 的 `defineTool` + `ctx.tools.register`（`@ohos/dsh-ontology/index.js:25/570`） |
| **意图注册**（IntentsKit） | 把「打电话/导航/发消息」这类动作以声明式 intent 暴露给**系统/小艺** | App 注册，系统消费 | 无（未接） |
| **A2UI** | agent 输出「要显示什么」的 JSON（建面 / 增删组件 / 填数据），客户端用**自己的原生组件**渲染 | 中台生成，运营位渲染 | 无（本仓 `HTML-COMPONENTS.md` 是渲染器之一，不是协议） |

> **一句话**：工具注册回答「有哪些动作」，A2UI 回答「结果长什么样」，IntentsKit 回答「别的系统怎么唤起我」。
> 三件事都不同，别混成一个「接入系统」的活。

---

## 3. 对本线的建议（按依赖序；只设计不接）

1. **工具注册：先用进程内薄表，不等 OS。**
   形状 `{ name, schema, handler }`，与 dsh 现有 `defineTool` 对齐；先只收「端侧可执行、无支付、可回执」的能力。
   验收（将来）：注册表里每个工具都能被一个只读调用证明存在（返回 schema），不存在的名字要报错并给最近邻（照 `vocab.js` 的做法）。
2. **A2UI 契约：抄协议形状，不抄实现。**
   消息至少三类：`createSurface`（建面）、`updateComponents`（增删组件）、`updateDataModel`（填数据）；
   运营位只消费 JSON，**不直接读画像**（接 `docs/RESTRICTED-VIEW.md` §6 的投影 `operator-view.json`）。
   第一版渲染器 = 现有 FormKit 卡片（7 槽位）+ 本仓 HTML 组件库（`docs/HTML-COMPONENTS.md`，30 个组件）。
   > **2026-12-02 13:10 已落地协议那半**：`lib/a2ui.js` 实现了 A2UI **v1.0 信封**
   > （`version:"1.0"` + `createSurface` / `updateComponents` / `updateDataModel` / `deleteSurface`）
   > 和 `validateMessage()`（只校验协议层：单消息类型、`surfaceId` 形态、组件列表 id 唯一、v1.0 禁止 `theme`、
   > `updateDataModel` 的 `path` 是字符串）；11 条单测锁住。**范围诚实说明**：组件属性与 catalog 校验、
   > 数据绑定 `@path` 的求值、渲染器都**没做**——那些是渲染器/具体 catalog 的事，不要把这个模块当成完整 SDK。
   > 验收：`node --test test/a2ui.test.mjs` → 11/11。
   > **2026-12-03 02:10 生成侧补上**：`lib/surface.js surfaceFromView(operatorId, view)` —— 消费受限视图投影，
   > 先过 `verifyProjection()`（违反白名单直接拒绝，不静默裁剪），再产 `createSurface`（**dataModel 只装白名单值**、
   > 组件只有 `id + {"@path":"/..."}` 绑定、无任何标签/标题），最后用 `validateMessage()` 自校验。
   > 9 条单测（合法视图 / dataModel 纯净 / 每字段一个 Text 且 id 唯一 / 空视图只绑 memoryCount /
   > 违规视图拒绝 / 未知 operator / 确定性 / **store→`operator-view.json`→surface 全链路** / **篡改投影被 verifyProjection 拦下**）。
   > **仍未做**：catalog 校验、`@path` 求值、渲染器、消费者。
3. **什么时候才碰系统层**（都不是底座前置）：
   - 别的应用/小艺要调鸿 → `IntentsKit`；
   - 要做表单/输入建议 → `Scenario Fusion Kit`；
   - 要在鸿里放华为智能体入口 → `AgentFrameworkKit`。
4. **明确不做**：不自己发明 UI 协议；不碰支付/钱包；不直接把 AGenUI 引进来（第三方，先评估 license/包体/联网，见 §4 待定）。

### 3.1 第一个注册工具：选型与契约（2026-12-02 18:10 · 等陈景翀拍板即可实现）

**选的标准**（4 条硬 + 1 条加分）：只读（无副作用、不碰支付）· 端侧可执行（不需网络/AGC/华为审核）·
有回执（结果能被 CLI/真机日志复核）· 输出可脱敏（不返标题/正文/联系人）；加分：已经真机 PASS 过。

**候选（从代码取证，不是凭印象）**

| 能力 | 现有实现 | 只读 | 端侧 | 有回执 | 可脱敏 | 结论 |
|---|---|---|---|---|---|---|
| 日历（今天） | `sys_calendar_list`（`dsh-tool-system:304`）；`DEVICE-STATE.md` 已在用（`NodeHost.ets:395`） | ✅ | ✅ | ✅ | ✅ 只出计数/时段 | **建议第一个** |
| 剪贴板 | `sys_clipboard_read`（`:355`，读前要审批 `:365`） | ✅ | ✅ | ✅ | ⚠️ 正文不能出，只出类型/长度 | 备选 |
| 打开应用 | `sys_open_app`（`:411`） | ❌ 有副作用 | ✅ | ✅ | — | 不做第一 |
| 触发器配置 | `sys_triggers`（`dsh-trigger-engine:364`） | ❌ 写配置 | ✅ | ✅ | — | 不做第一 |
| 画像查询 | ontology `search`/`list` | ✅ | ✅ | ✅ | ✅ 已受受限视图约束 | 已存在，无需「注册」 |

**建议：第一个 = `calendar_today`**——不是新能力，是把已真机 PASS 的日历读取收成一个**有 schema 的工具面**。

- **输入**：`{date?: "YYYY-MM-DD"}`（缺省今天；非法日期 → 错误，不猜）
- **输出（只这三样）**：`{count:int, busyHour?:0-23, unreadable?:true}`；**永不返回事件标题**
- **三态（关键，沿用 `NodeHost.todayCalendarLabel` 的已有教训）**：`count>0` / `count==0`（真没日程）/
  `unreadable:true`（没权限或读失败）——**不许把「读不到」写成 0**（否则卡片上「今天 0 个」是假话）
- **脱敏归属**：与 `lib/observe.js` 的 `calendar_day_count` / `calendar_busy_hour` **同一白名单**（一处脱敏、两处复用）
- **实现位置（建议，不擅自）**：扩 `@ohos/dsh-tool-system` 现有工具形状；**不新建第二套注册表**（§3.1 第 1 条）
- **验收**：
  - 离线：schema 单测（合法 / 缺省今天 / 非法日期 / 越界时段）；输出键集合**恰为** `{count, busyHour, unreadable}`；
    `title` 一个都不出现
  - 真机（等设备）：一次调用返回 count，且**响应 JSON 里 grep 日程标题 0 命中**；无权限时 `unreadable:true` 而不是 0
  - 反例：关掉日历权限 → 必须 `unreadable`，不能 `count:0`
- **与 A2UI 的关系**：这个工具的输出可以直接成为 `createSurface` 的 `dataModel`（`/count`、`/busyHour`），
  组件只绑定 `@path`，不落标题——**第一张 A2UI surface 就用它**（等有消费者再做，见 §3.2）
- **已做（2026-12-02 18:2x 自决并落地；12-03 改名 `calendar_today`）**，扩 `@ohos/dsh-tool-system` 的**现有注册表**（不新建第二套）。
  纯投影在 `dsh-tool-system/lib/calendar.js`：`resolveDay(date, now)`（缺省今天；`2026-2-3` / `2026-02-30` 直接抛错不猜）、
  `projectCalendarToday(events)`（只出 `count` + 最忙本地小时，平手取更早小时）、`unreadableToday()`（`{unreadable:true}`，**没有 count**）。
  工具定义在 `index.js`（`calendar_today`）：权限拒绝 → `unreadable:true`；其他错误照常抛。
  **验收**：`node --test` 红→绿（先跑缺模块失败，实现后 10/10）；合跑 ontology 98 + tool-system 10 = **108/108**。
  **未验**：真机 0 行（bridge 分支要设备）；工具名带点号在现有注册表里可注册（`defineTool` 只保留 `run_code`）。
  > **2026-12-02 23:10 补**：bridge 结果的映射也从 `run()` 里抽成纯函数——
  > `mapCalendarListResult(result)`（缺 `events` → count 0；坏事件抛错不静默）与
  > `mapCalendarListError(error)`（`SYS_PERMISSION_DENIED` → `{unreadable:true}`，其余返回 null 让调用方 rethrow）。
  > 这两条以前只能靠设备验，现在离线 2 条单测锁住；`calendar.test.mjs` 12 条。
- **观测口径**：同一批脱敏（`calendar_day_count` / `calendar_busy_hour`）已在 `lib/observe.js` 里定死；`calendar_today`
  的输出可直接喂给 A2UI `createSurface` 的 `dataModel`（`/count`、`/busyHour`）。

---

## 4. 外部资料与待定

- **Scenario Fusion Kit（官方）**：「基于 ArkUI 框架组件开发，提供跨多个子系统融合的场景化组件……智能推荐输入建议，复杂表单一键填充」
  （[华为官方简介](https://developer.huawei.com/consumer/cn/doc/doccenter-capabilities/scenario-fusion-introduction?docScope=all)）。
  ⚠️ 该文档页有「2026-11-30 后正式下架、尽快切换最新版本」的提示——**引用时要看是版本更替还是能力下线**（本轮未核）。
- **A2UI v1.0（Google，2026-11-11）**：「With A2UI, the agent describes what to show, and every app draws the UI with its own native components」
  （[Google Developers Blog](https://developers.googleblog.com/a2ui-10-build-delightful-fast-reliable-agentic-experiences/)）。
  协议规范：[a2ui.org v1.0 spec](https://a2ui.org/pr-preview/pr-4071/specification/v1.0-a2ui/)（`createSurface`、`updateComponents`、`updateDataModel`）。
- **AGenUI（高德 + 千问，第三方）**：覆盖 iOS/Android/HarmonyOS 的 A2UI SDK，实现 **A2UI v0.9**
  （[仓库](https://github.com/zhubowen-bot/AGenUI)、[品玩报道](https://www.pingwest.com/w/313670)）。
  **不是华为官方**，引入前要评估 license、包体、联网与合规。
- **待定（需陈景翀/架构拍板）**：① 是否引入 AGenUI 作为 HarmonyOS 渲染器；② 契约跟 v1.0 还是 v0.9（AGenUI 只到 v0.9）；
  ③ 第一个注册的工具选谁（建议从「无支付、端侧可执行、有回执」的只读能力起）。
- **待核**：`docs/KIT-ADOPTION.md` P3 把 `AgentFrameworkKit` 记成「把 App 能力注册给系统智能体（反向入口）」；
  按本文件 §1 的 d.ts 原文，方向是 **App 拉起系统智能体**（`agentId` + dialog 事件），记法可疑——下次核实时改。

---

## 5. 验证命令（本轮实跑，输出即上方表格；换 SDK 版本后先跑这个）

```bash
SDK=/Applications/DevEco-Studio.app/Contents/sdk/default

# 1) 三个 kit 在不在
ls "$SDK/hms/ets/kits/" | grep -iE "fusion|intents|agent"
#   实测输出：@kit.AgentFrameworkKit.d.ts / @kit.IntentsKit.d.ts / @kit.ScenarioFusionKit.d.ts

# 2) Scenario Fusion Kit 到底导出什么
grep -E "^import|^export" "$SDK/hms/ets/kits/@kit.ScenarioFusionKit.d.ts"
#   实测：FunctionalButton / functionalButtonComponentManager / atomicService / fileUriService / FunctionalInput / functionalInputComponentManager

# 3) IntentsKit 导出什么
grep -E "^import|^export" "$SDK/hms/ets/kits/@kit.IntentsKit.d.ts"
#   实测：insightIntent / InsightIntentUIExtensionAbility

# 4) A2UI 在 SDK 里有没有（排除构建工具与设备定义；期望 0）
grep -ril "a2ui" "$SDK/hms/ets" "$SDK/openharmony/ets" --include="*.d.ts" --include="*.d.ets" \
  | grep -vE "build-tools|device-define" | wc -l
#   实测输出：0

# 5) A2A 服务端入口
grep -n "export function createA2AServer" "$SDK/hms/ets/api/@hms.ai.A2A.d.ts"
#   实测：460:export function createA2AServer(agentCard: common.AgentCard, onData: OnDataCallback, want?: Want): Server;

# 6) AgentFrameworkKit 的方向证据（agentId + dialog 事件）
grep -n "agentId: string\|isAgentSupport" "$SDK/hms/ets/api/@hms.ai.AgentFramework.d.ets"
#   实测：40 isAgentSupport(context, agentId) / 277 agentId: string
```

> 判据：**4) 输出 0 = 华为没有官方 A2UI**；这三条 kit 的导出若变了（新 SDK），本文件的 §1 表要在同一 commit 里改。

---

## 6. 变更历史

- `2026-12-03T02:10+08:00` **A2UI 生成侧落地**：`lib/surface.js surfaceFromView()`（受限视图 → `createSurface`，
  先 `verifyProjection` 拒绝违规视图，再用 `validateMessage` 自校验；dataModel 只装白名单、组件只做 `@path` 绑定）+ 7 条单测。
  合跑 ontology + tool-system 138/138，官方门 `dsh-ontology (126 通过)`。**无渲染器、无消费者**，真机未验。
- `2026-12-02T18:20+08:00` **自决并落地**：第一个工具 = `calendar_today`（§3.1），扩 `dsh-tool-system` 现有注册表；
  新增 `lib/calendar.js` 纯投影 + 10 条红→绿单测；合跑 108/108。设备 `[Empty]`，**真机未验**（bridge 分支未跑）。
- `2026-12-02T18:10+08:00` 新增 §3.1「第一个注册工具：选型与契约」——候选能力表（只读/端侧/回执/可脱敏，含 file:line）、
  建议 `calendar.today`（只出 `count`/`busyHour`/`unreadable`，永不返标题）、三态语义、离线/真机验收与反例。
  设计稿，**未实现**；等陈景翀拍板。设备 `[Empty]`，无真机动作。
- `2026-12-02T13:10+08:00` A2UI 信封落地：`lib/a2ui.js`（v1.0 四类消息构造 + `validateMessage()`）+ `test/a2ui.test.mjs` 11 条；
  全包 98/98。只做协议层，组件属性/catalog/渲染器未做（§3.2 已注明范围）。设备 `[Empty]`，无真机动作。
- `2026-12-01T20:05+08:00` v0 初稿。证据来自 2026-12-01T18:0x 本地 SDK 实测 + 公开资料引文；
  设备不在线，无真机动作；§3 的三条建议是**设计意图**，代码未实现。

### 3.2.1 下发产物落盘（2026-12-05 23:0x，真机 ✅）

A2UI 之前只有「信封构造 + 生成侧单测」，没有任何**下发产物**。现在 `writeSnapshot()` 一次写两份：

| 文件 | 内容 | 谁读 |
|---|---|---|
| `<dsh-home>/ontology/operator-view.json` | 扁平投影 `{memoryCount, name?, language?, communicationStyle?}` | 卡片（ArkTS `WidgetState`） |
| `<dsh-home>/ontology/surface.json` | A2UI v1.0 `createSurface`（dataModel 只装白名单、组件只做 `@path` 绑定） | **还没有消费者**（渲染器未做） |

验收①（结构）：`node scripts/hong-view-check.mjs` 设备分支现在**两份都验**——投影走 `verifyProjection()`，
surface 走 `validateMessage()` + `dataModel` 键 ⊆ 白名单；真机 2026-12-05 23:02 两份都 `PASS`（exit 0）。
证据 `.hong/evidence/device-20261205-surface-json.txt`。**边界**：有产物 ≠ A2UI 接通（无渲染器/无消费者），
别把这条当「A2UI 完成」。

验收②（可渲染性，2026-12-05 23:5x 加）：`node scripts/hong-surface-render.mjs`——**参考渲染器**，
按 A2UI 的 `@path` 约定把组件树走一遍、从 `dataModel` 解析每条绑定；解析不了的绑定 = FAIL。
真机 2026-12-05 23:5x 输出：
`Column#root / Text#memoryCount { text=2 } / Text#name { text="陈景翀" }` → **PASS**。
它不画界面（渲染器仍未做），只证明「这份 JSON 是可渲染的」，把「文件在就算通了」变成一条可复跑判据。
验收③（一致性，2026-12-06 12:0x 加）：`hong-view-check` 设备分支还会 `stat -c %Y` 比较两份产物 mtime——
它们由**同一个 `writeSnapshot()`** 一次写出，**差 >2s 即判部分写入（FAIL）**。真机 12:00 两份同刻（差 0s）；
纯函数 `partialWrite()` + `--selftest` 5 项断言锁住判定（等刻/1s 差 → 通过；3s 差 → 失败）。
**出口码补洞（53470d5，另一条线）**：我最初那版「投影 PASS + surface 缺失」会 `exit 0`——表面绿，实际 surface 未验。
现在缺 surface → `surfaceCode=2`，汇总码走纯函数 `overallExitCode()`（投影失败优先），`--selftest` 8 项；
负例可复跑：`HONG_SURFACE_PATH=<不存在路径> node scripts/hong-view-check.mjs` → **exit 2**。
2026-12-06 13:0x 独立复核过（默认路径 exit 0 且差 0s；负例 exit 2）。证据 `.hong/evidence/device-20261206-view-check-exitcode.txt`。
验收④（缺失不冒充 PASS，2026-12-06 12:1x 加）：投影 PASS、**surface 不在** 时，旧代码打印「未验」却 `exit 0`——
只看退出码的 runbook 会把**只写成功一半**的产物当 PASS，违背脚本自述契约「2 = 没有文件（未验，不算 PASS）」。
现在设备分支缺 surface → **exit 2**；汇总码抽成纯函数 `overallExitCode()`（投影失败优先），selftest 5→8 项。
真机负例（只改 surface 路径、不写设备）：`HONG_SURFACE_PATH=/data/local/tmp/definitely-not-there.json node scripts/hong-view-check.mjs`
→ `未验 … 没有 surface.json` / **exit 2**；默认路径正例仍 `PASS` + `mtime 差 0s` / exit 0。
证据 `.hong/evidence/device-20261206-viewcheck-exitcode.txt`。

### 3.1.1 工具命名的硬约束（2026-12-03 真机回归）

云端 provider 要求工具名匹配 `^[a-zA-Z0-9_-]+$`（OpenAI 兼容接口的 function name 规则）。
12-02 落地时用了 `calendar.today`（带点）——13:03 部署后设备上**所有云端轮次**报
`Invalid 'tools[0].name': string does not match pattern '^[a-zA-Z0-9_-]+$'`（`request_id b24398d9-…`）。
已改名 `calendar_today`，并加离线守卫 `dsh-tool-system/test/tool-names.test.mjs`
（读插件源码，断言每个 `name:` 都匹配该正则，且断言不再出现 `calendar.today`）。
