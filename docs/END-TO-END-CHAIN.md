# END-TO-END-CHAIN.md — 鸿的端到端链路审计：谁决定、谁执行、中间缺什么

> 审计时刻 **2026-12-04 01:2x +08:00**（快照，不是结论）
> 审计者：链路子代理（只读代码 + 只写本文件；**没有连设备、没有部署、没有改源码**）
> 代码行号按写作时的工作区（`git status` 有 M，尚未提交）；证据文件名带采集时刻，**每个「真机已验证」都指得到产物**。
> 给出结论的口径：能指到产物/命令的写 ✅；只有代码和离线测试的写 🔶；连落点都没有的写 ❌。

---

## 0. 一句话

**七环不是一条链，是两条链在一次文件写里相遇**：

- 环 1→2→3（一句话 → 路由 → 执行）由**用户行为**触发，决定只发生在 `LocalGate` 一个二元门卫里，**它不产出可回放的 decision**，而且这一版固件上**没有任何一次真实发送的机器证据**；
- 环 4 和环 7（采集 → 聚合 → 快照 → 卡片）由**定时器**触发，`Index` 的发送路径**根本不调用采集**（`collectScene` 只在 `EntryAbility` 里被调，见 §2 环 4）；环 5-6 是空的（§2）；
- 两条链在 `dsh-home/widget/state.json` 的 `summary` 字段上**撞车**（两个写者，last-writer-wins，见 §4 B2）；
- 「结论回流 → 记忆合并」在鸿上**没有落点**（无 `findings/`、无 `memory/`、全仓 0 引用，见 §4 B4）。

---

## 1. 状态口径与证据口径（先看这节，否则会把「代码在」读成「跑过了」）

| 标记 | 含义 | 判据 |
|---|---|---|
| ✅ 真机已验证 | 有设备上跑出来的产物（截图/dump/state.json/报告），且我能指到文件 | 本条必须附产物路径 + 时刻 |
| 🔶 代码有 | 落点在代码里，但只经过静态检查/离线测试，或这一版固件上没有跑过 | 不许当作「能跑」 |
| ❌ 没有 | 全仓 grep / payload zip 都找不到落点 | 说明「根本不存在」 |

两条纪律（这次审计里真的用上了）：

1. **「0 条」有两种解释**。`diag/chain.jsonl` 为 0 条，既可能是「没发过消息」，也可能是「这一版固件还没有这个写入器」。本审计用设备 `updateTime`（`~/Downloads/harmony-acceptance/2026-12-03T17-17-10/bundle-dump.txt:948` = `1796317808360` = **2026-12-04 01:10:08+08**，晚于 `Index.ets` 的 01:09 修改时刻）排除了第二种解释 → 结论只能收窄成「**从 01:10:08 更新到 01:17:10 验收这 7 分钟内，没有任何一条消息走过 `dispatchSend`**」。更长的时段我没有证据，所以全篇只写「没有证据」，不写「从来没有」。
2. **同一个路径名不等于同一个文件**。`docs/BASE-SIGNALS.md` 说观测写 `<dsh-home>/behavior/events.jsonl`，代码实际写 `<dsh-home>/ontology/behavior/events.jsonl`（见 §4 B3）。差点把它写成「两个写者冲突」，查了 `dataDir` 才排除。

---

## 2. 七环表（一屏）

| # | 环 | 落点（file:line） | 状态 | 真机证据（时刻） | 谁做 |
|---|---|---|---|---|---|
| 1 | 用户一句话 | `entry/src/main/ets/pages/Index.ets:1231`（`send`）→ `:1457`（`dispatchSend`）；渲染 `entry/src/main/ets/view/ChatView.ets:3303`；系统入口 `entry/src/main/ets/insight/QuickAskExecutor.ets:31-45` 只 prefill（`Index.ets:386-389`、`entry/src/main/ets/entryability/EntryAbility.ets:131-140`） | 🔶 | 这一版固件（01:10 更新）到 01:17 为止 `diag/chain.jsonl` **0 条**、M1 UNVERIFIED（`~/Downloads/harmony-acceptance/2026-12-03T17-17-10/result.json`） | 用户；系统入口只给草稿，不发 |
| 2 | 路由决策 | `entry/src/main/ets/common/LocalGate.ets:270-312`（`matchLocalIntent`：白名单精确匹配 + 算术解析 `:119-229`）；调用点 `Index.ets:1461-1477`（命中即回）/ `:1482-1487`（无 key 拦截）/ `:1491`（走模型） | 🔶 | 有 ArkTS 单测 `entry/src/test/LocalGate.test.ets`（84 行，覆盖问候/身份/致谢/告别/语气词/不命中/时间/日期/算术），由 `scripts/test.sh:244-261` 的 `suite_local` 用 `hvigorw test` 跑（**坑**：hvigor 断言失败仍 exit 0，必须 grep `ERROR: Error in`）；12-02 21:05 覆盖率报告：行 89.51 % / 函数 100 %（`entry/.test/default/outputs/test/reports/coverageReport.json`）——**本次未复跑**（复跑要连设备）。真机这一版无发送记录 | `LocalGate`（纯函数，无置信度） |
| 3 | 执行 | local：`Index.ets:1470-1474`（append + `publishWidget` + `recordChain`）；model：`:1493-1496` → `sendAcp`（`:1628`）→ `host.acp.sessionPromptBlocks`（`:1682`），或 `:1511` `ensureSessionOpen`（`:976-1018`）→ `host.client.prompt`（`:1517`） | 🔶 | 同上：无一次真实 prompt（`chain.jsonl` 0 条）；`context-ledger` 最后一条真实云轮次停在 12-02 上午（`.hong/next.md:329`） | `Index` 自己；**同一函数里两个执行通道由 `host.isAcp()` 选**（`:1493`） |
| 4 | 场景采集 | `entry/src/main/ets/common/SceneCollector.ets:328`（`collectScene`）；调度 `EntryAbility.ets:41`（onCreate）/ `:221`（onForeground）/ `:223-227`（**5 分钟 setInterval**）；落盘 `SceneCollector.ets:348`（scene.json）、`:361`（events.jsonl）、`:366-408`（append，含同秒去重 `:393`） | ✅ | 三次快照 115/119/**120 行**（`.hong/evidence/card-e2e/20261204-011244/events.jsonl`，01:12 采集）；`scene-schema`/`scene-history`/`scene-freshness` 三项 PASS（同目录 `report.md`） | 定时器；**与环 1-3 无关**（`grep collectScene` 只命中 `EntryAbility`） |
| 5 | 结论回流 | 「结论」只去三处：聊天落盘 `Index.ets:725`、卡片一行 `:1694`、链路耗时 `:1519`。**无 findings/memory 写端** | ❌ | 鸿全仓 `grep findings` = 0；设备 `dsh-home` 列表无 `memory/`、无 `findings/`（`.hong/evidence/device-return-20261203/ls-dsh-home.txt`，12-03 12:02）；payload zip（38282 文件）里 `intent-router` / `memory-flow` / `lib/dag` **0 命中** | 没人做 |
| 6 | 记忆合并 | 无 `returnFindings`/`mergeFindings` 对应物。最接近的是 ontology 把 facts **派生**成三个读模型：`host/profile-ohos/profiles/ohos/node_modules/@ohos/dsh-ontology/index.js:171-186`（snapshot.json / operator-view.json / summary.md） | ❌ | 方向相反的另一条腿存在且真机有记录：`agent/pre-step` 注入（`index.js:1111+`）→ `ontology/injections.jsonl`（`.hong/evidence/device-return-20261203/injections.jsonl` 5 行） | ontology 插件（只做「记忆→prompt」） |
| 7 | 卡片呈现 | 写：`EntryAbility.ets:92`（场景摘要）/ `Index.ets:1127-1132`（答案行）→ `entry/src/main/ets/common/WidgetState.ets:231-282`（sanitize `:208-222`、52 字 `:131`、内容去重 `:271-276`、原子写 `:277`、推送 `:506-525`/`:515`）；读/渲染：`entry/src/main/ets/form/EntryFormAbility.ets:27-38`、`entry/src/main/ets/form/WidgetCard.ets:75`（`Text(this.summary)`）+ `:50-57`（`FormLink`）；点击回流：`entry/src/main/ets/common/LaunchSource.ets:34-35` → `EntryAbility.ets:172-180` → `WidgetState.ets:551-553` | ✅ | ① `dumpLayout` 抓到全部五段文案（`.hong/evidence/card-e2e/20261204-011154/layout-negative1.json`；台账该次 coverage **100 %**，`.hong/evidence/card-e2e/ledger.jsonl:2`，01:12:19）；② 截图 OCR：`artifacts/real-device/card-activity.jpeg`（00:45）+ 本次审计亲跑 OCR（见 §5）；③ `P7 PASS`（acceptance 01:17）；④ 卡片点开 43 次（`result.json` P3） | `EntryAbility`（场景）+ `Index`（答案）都写；`WidgetState` 是唯一落盘者 |

**读法**：环 4 和环 7 是闭环的（✅ 有产物）；环 1-3 是代码路径（🔶 无真机发送证据）；环 5-6 没有落点（❌）。**一半的链路没有「决定→执行→后果」的回执**。

---

## 3. 五个直答（这一节回答「谁做了决定、谁执行、中间缺什么」）

### Q1：`LocalGate` 决定「走本地规则」后，谁把回复显示出来？

**没有独立的执行器——`dispatchSend` 自己就是执行器**。命中本地意图后，它在一个 `if` 里把四件事做完：

| 步 | 落点 | 做什么 |
|---|---|---|
| 1 | `Index.ets:1470` | `append(USER)` 把原话放进消息列表 |
| 2 | `Index.ets:1471` | `append(ASSISTANT, local.reply, '本机规则')` ← **回复在这里被「执行」** |
| 3 | `Index.ets:1473` | `publishWidget('idle', local.reply)` 写卡片 |
| 4 | `Index.ets:1474` | `recordChain('route', 'local:<intent>')` 写下链路**唯一**一行 |

渲染落点：`ChatView.ets:3303`（`ForEach(this.messages)` → `MessageItem`），「本机规则 · 未调用云端模型」徽标在 `ChatView.ets:2181-2183`。
链路落点：`Index.ets:1060-1086`（`recordChain` → `dsh-home/diag/chain.jsonl`）。
**注意两点**：
- 本地回复**不写 `prompt-start`**，所以 `verify-after-send.sh:78` 专门提醒「发了但走了本机规则」会等不到链路增长；
- 同一份 `local.reply` 被写进卡片（`:1473`），而 `cardSummary()` 又**排除**「本机规则」回复（`Index.ets:1169-1171`，注释写明这是修复「重启后问候覆盖场景摘要」）——**同一个字段两套规则**，见 B2。

### Q2：`LocalGate` 决定「走模型」后，链路怎么走？

```
dispatchSend (Index.ets:1457)
 ├─ :1482-1487  AppConfig.apiKey 为空 → 只 append SYSTEM 提示，return（连 session 都不开）
 ├─ :1491       recordChain('route', 'model:acp' | 'model:sdk')     ← 决定日志（字符串，不是对象）
 ├─ :1492       publishWidget('running')
 ├─ :1493-1496  host.isAcp() ?
 │                ├─ true  → sendAcp (:1628)
 │                │          ├─ :1671 ensureAcpSession() → acp.sessionNew/sessionResume (:1549/:1579)
 │                │          └─ :1682 host.acp.sessionPromptBlocks(sessionId, blocks)
 │                └─ false → :1511 ensureSessionOpen (:976-1018)
 │                           ├─ client.resume(id)
 │                           └─ 非默认项目时 client.setWorkingDirectory (:1008)
 │                          :1517 host.client.prompt(currentId, text)
 └─ 回复到达：handleEvent (:591) → assistant/message (:601) → append (:619)
              → ChatView ForEach (:3303) → 结算 :1694 publishWidget('idle', cardSummary())
```

要点：
- **通道选择不归路由管**。`LocalGate` 只说「这条不该由我回」，`isAcp()`（`:1493`）再说「用 ACP 还是 SDK」，`apiKey`（`:1482`）还能第三次否决。三个决定分散在三处，没有一个统一的 `decision` 对象。
- 模型回合一结束只有「耗时」一条回执（`:1519` `prompt-done`），**不含本轮产出了什么结论**；结论只留在聊天记录、卡片一行、通知里（`:1699`）。

### Q3：`intent-router` 的 `dispatch`/`create` 决定，鸿上是完全不存在还是有一半？

**完全不存在，连「一半」都谈不上。** 证据三层：

1. **代码层**：鸿全仓（`entry/src/main/`、`host/profile-ohos/…/@ohos`、`scripts/`、`docs/`）搜 `intent-router` / `routeIntent` / `createWorkspaceFor` / `returnFindings` / `mergeFindings` / `memory-flow` / `lib/dag` → **0 命中**（`grep` exit 1）；
2. **分发层**：`entry/src/main/resources/rawfile/dsh-payload.zip`（38282 个文件）里 `intent-router|memory-flow|lib/dag` → **0 命中**（`unzip -l | grep -ic` = 0，exit 1）；
3. **能力层**：本机库的 `routeIntent`（`/Users/apple/大肥鱼/scripts/lib/intent-router.mjs:161-218`）返回四态 `handle|dispatch|create|blocked` + `confidence` + `reason`（阈值 `:33-34` 0.8/0.35，三信号加权 `:169`）；鸿的 `matchLocalIntent`（`LocalGate.ets:270-312`）只返回 `{intent, reply}` 或 `null`——**没有置信度、没有候选、没有 reason、没有 dispatch/create 概念**。

**唯一沾边的东西**：`LocalGateCache` 记了「哪些话反复落到模型」（`entry/src/main/ets/common/LocalGateCache.ets:75-114` 记 hits/misses，`:118-121` `candidates()` 按重复次数排序），这是做「置信度/该不该加规则」的**原料**；但没有任何消费者把它变成决定——它只出现在诊断页文本里（`Index.ets:3139`）。

另外：`LocalGateContext` 存了 `model`（`LocalGate.ets:21`）但**没有任何一行读它**（`grep context.model` = 0）——「路由会考虑模型」不成立。

### Q4：`returnFindings` / `mergeFindings` 在鸿上有没有对应物？

**没有。** 逐条对：

| 库侧能力 | 鸿上的对应物 | 结论 |
|---|---|---|
| `returnFindings`（子区结论 → 父区，`/Users/apple/大肥鱼/scripts/lib/memory-flow.mjs:193-236`，落 `<root>/memory/findings/f-*.json` `:206-224`） | 无。全仓 `grep findings` = 0；设备 `dsh-home` 列表（`.hong/evidence/device-return-20261203/ls-dsh-home.txt`，12-03 12:02）只有 `attachments/ brain/ ontology/ profiles/ sessions/ skills/ storages/ tmp/ widget/`，**没有 `memory/`、没有 `findings/`** | ❌ |
| `mergeFindings`（多源结论 → `_summary.md`，`:267-312`，`memoryDir` 在 `/Users/apple/大肥鱼/scripts/lib/workspace-ontology.mjs:118-122`） | 无「多源结论合并」。最接近的是 ontology 的 `writeSnapshot()`（`@ohos/dsh-ontology/index.js:171-186`）：把**同一份 facts** 派生成 `snapshot.json` / `operator-view.json` / `summary.md` —— 三种读模型，不是合并 | ❌ |
| `inheritSeed`（父区种子 → 子区） | **方向相反**但确有：`agent/pre-step` 注入 pinned facts（`index.js:1111+`），台账 `ontology/injections.jsonl`（真机 5 行，`.hong/evidence/device-return-20261203/injections.jsonl`） | ✅（但是「记忆→prompt」，不是「结论→记忆」） |
| 用户话 → 候选事实 | `agent/turn-stopping` 的 auto-capture（`index.js:1085-1110`，抽 `name`/`allergy`/`city` 等 14 条正则），写 `status=proposed` | ✅（但抽的是**用户原话**，不是执行结论） |

一句话：**鸿有「把记忆灌进 prompt」的入口，没有「把结论写回记忆」的出口**。所以 `returnFindings`/`mergeFindings` 这两环不是「没接好」，是**根本没有写端**。

### Q5：卡片数据源 `state.json` 的 `summary` 是谁算的？和 `SceneAggregator.ets` 是什么关系？

**两个写者 + 一个纯函数 + 一个唯一落盘者**，关系是「调度者 → 算法 → 写者」：

```
EntryAbility.collectSceneQuietly (:69-98)          Index.publishWidget (:1127-1132 / 调用点 :474 :482 :1694 :1736)
   ├─ collectScene (:70) → writeScene (:72)           └─ cardSummary() = latestAnswerLine() (:1154-1175)
   ├─ readRecentEvents (:78)                              =「最新助手回复里挑一行」（排除「本机规则」:1169-1171）
   └─ bestWindowSummary(recent) (:80)  ← SceneAggregator.summarizeScene (:111-274)
          └─ oneLine = windowed.text (:82) 或 sceneSummary(scene) (:76)
                └─ WidgetState.publish(context,'idle',oneLine) (:92)
                                   │
                                   ▼
                       WidgetState.publish (:231-282)  ← 唯一写 state.json 的地方（:277 writeAtomic）
                       sanitize 52 字 (:208-222/:131)、内容相同就跳过 (:271-276)
                                   ▼
                       state.json {status, summary, updatedAt, memoryCount} (:77-83)
                                   ▼
              WidgetState.read (:166-201)：summary 空时用 SceneCollector.sceneSummary 单点兜底 (:185-192)
                                   ▼
              bindingData (:419-447) → formProvider.updateForm (:515) → WidgetCard Text (:75)
```

- `SceneAggregator.ets` 是**纯函数库**：`summarizeScene`（`:111-274`，主场景计数 `:142-160`、文案 60% 阈值 `:92`、电最低 `:164`、在家/在外 `:181-190`、可能睡了/在路上 `:194-204`、文案拼装顺序 `:228-255`）和 `bestWindowSummary`（`:281-292`，60/180/720 分钟三档）。**它不写盘、不碰 state.json**。
- `EntryAbility` 是**调度者**：什么时候采、拿窗口摘要覆盖单点摘要（`:80-83`）、什么时候 publish（`:92`）。
- `Index` 是**第二个写者**：每次状态变化（`:474` 首帧、`:482` onStatus、`:1694` 回合结束、`:1736` 收尾）用「最新答案的一行」写同一字段。
- `WidgetState` 是**唯一落盘者**，负责截断/脱敏/去重/原子写。去重只在「内容完全相同」时生效（`:271-276`），**不区分来源**——所以谁最后调用谁决定卡片显示什么。

这也是 B2 的根：**同一个字段（`summary`）有两个语义（答案行 / 场景摘要），系统没有所有者**。实测证据：`state.json` 里 `summary` 是场景摘要（`.hong/evidence/card-e2e/20261204-011244/state.json`），而 `Index` 在回合结束时会把答案行写进去（`:1694`）。

---

## 4. 断点清单（按工作量从小到大；下一个接手的人从 B1 开始看）

> 每条 = **缺什么 / 证据 / 补法 / 工作量 / 验收判据**。工作量：小 ≈ 一小时内 + 不需要真机；中 ≈ 半天到一天 + 要一次部署复验；大 ≈ 跨模块设计。

### B1（小）链路观测只到 `prompt-done`——环 4-7 没有 chain 记录

- **缺什么**：`recordChain` 只存在于 `Index`（`Index.ets:1060-1086`），调用点只有 `:1474` `:1491` `:1515` `:1519` `:1523`。`EntryAbility` 的采集、`WidgetState` 的推送、`EntryFormAbility` 的刷新**都不写 chain**；卡片只有 `card-metrics.jsonl`（`WidgetState.ets:536-553`）。所以「卡片那句话是谁算的、什么时候推的」只能从两个台账交叉猜。
- **证据**：`grep -rln "recordChain\|chain.jsonl" entry/src/main/ets/` → 只有 `Index.ets`；卡片侧的产物只有 `state.json` + `card-metrics.jsonl`（`.hong/evidence/card-e2e/20261204-011244/`），而 card-e2e 这个闸**本身不拉 `diag/chain.jsonl`**——所以卡片链路的观测只存在于两个互不知道对方语义的台账里。
- **补法**：把 `recordChain` 抽到 `entry/src/main/ets/common/ChainLog.ets`（路径 `dsh-home/diag/chain.jsonl` 不变），然后在 ① `EntryAbility.collectSceneQuietly` 的 `WidgetState.publish` 之前写 `scene-collected`（`EntryAbility.ets:91-92` 附近）② `WidgetState.publish` 去重通过、`writeAtomic` 之前写 `widget-pushed`（`WidgetState.ets:277` 附近）。每行仍 400 字符上限。
- **工作量**：小（1 个新文件 + 3 处调用；不动业务逻辑）。
- **验收判据**：一次采集后 `hdc shell cat .../dsh-home/diag/chain.jsonl` 能按顺序看到 `route → prompt-start → prompt-done → scene-collected → widget-pushed`；`e2e-acceptance.mjs` 的 R8 可加「七环中出现几环」子判据（现在 `:886-940` 只判 prompt 配对）。

### B2（小）卡片 `summary` 双写者，last-writer-wins；同一字段两套规则

- **缺什么**：单一写者 + 来源优先级。`Index.ets:1473`（本地门卫回复）、`:1694`/`:1736`（答案行）、`:474`/`:482`（首帧/状态变化）与 `EntryAbility.ets:92`（场景摘要）写**同一个字段**；`WidgetState.publish` 只在内容完全相同时跳过（`:271-276`），不区分来源。并且规则不一致：`Index.ets:1169-1171` 明确排除「本机规则」回复，`:1473` 却显式把它写进卡片。
- **证据**：`state.json` 当前是场景摘要（`.hong/evidence/card-e2e/20261204-011244/state.json`）；`WidgetState.ets:268-276` 的注释记录过「日志说生成 / state 说没变 / 卡片说旧」的三方不符。
- **补法**：给快照加 `summaryKind: 'answer' | 'scene' | 'gate'` + `summaryAt`（`WidgetState.ets:77-83`），`publish` 增加 kind 参数并规定「answer 优先、5 分钟内的 answer 不被 scene 覆盖」；`bindingData`（`:419-447`）按 status 选显示内容。卡面布局不动。
- **工作量**：小-中（1 个文件 + 4 个调用点；要一次覆盖安装复验）。
- **验收判据**：发一条消息后等一次 5 分钟采集，两次 `hdc shell cat .../widget/state.json` 的 `summary` 仍是答案行；再等 10 分钟才允许变成场景摘要（或按设计不变）。

### B3（小）行为事件流的坐标在文档里分叉（两份数据同名不同目录）

- **缺什么**：一份「行为事件流」的**唯一坐标**。`docs/BASE-SIGNALS.md:66` 和 `:97` 写存储是 `<dsh-home>/behavior/events.jsonl`；代码实际写 `<dsh-home>/ontology/behavior/events.jsonl`（`@ohos/dsh-ontology/index.js:200-202` 的 `behaviorPath()`，`dataDir = join(harnessHome(),"ontology")` 在 `:553`）。而 `<dsh-home>/behavior/events.jsonl` 真实身份是 **SceneCollector 的场景快照流**（`SceneCollector.ets:361`），schema 完全不同（9 块 SceneSnapshot vs `{v,kind,value,ref,source,ts}`）。
- **证据**：真机取证文件自己写明了这件事：`.hong/evidence/device-20261203/behavior-verified.txt:5-10`（「正确的 behavior 路径是 `<dsh-home>/ontology/behavior/`（不是 `dsh-home/behavior/`）」+ 一行真实观测）；`docs/BASE-STATUS.md:18` 和 `:35` 引用的是正确路径（`:35` 甚至专门写了 `dataDir=ontology`），**但 `BASE-SIGNALS.md` 没同步**。
- **后果**：任何按 `BASE-SIGNALS.md` 写的读取器都会把「场景快照」当「观测」读（反之亦然）——`readRecentEvents`（`SceneCollector.ets:410-454`）会把观测行解析成 `motion:unknown / hour:0 / online:false`，窗口摘要可能凭空出现「离线」「周末」「可能睡了」。**当前证据里 0 条观测行**（三份 `events.jsonl` 的 `grep -c '"kind"'` 都是 0），所以这是**潜在**污染，不是已发生。
- **补法**：改 `BASE-SIGNALS.md` §3/§4 的两处路径，并在两处代码路径的注释里互指（SceneCollector 注释写「本文件是场景流，观测流在 ontology/behavior/」）。不建议合并两个文件——语义不同。
- **工作量**：小（只改文档两行 + 两条注释）。
- **验收判据**：`grep -rn "behavior/events.jsonl" docs/` 里不再有「观测写 behavior/」的表述；两份流各自有读取器注释。

### B4（中）执行结论没有回流通道（`findings/` 不存在，`memory/` 不存在）

- **缺什么**：一轮结束后「这一轮得出了什么结论」的写端。现在结论只到 `Index.ets:725`（聊天落盘）、`:1694`（卡片一行）、`:1519`（耗时）。`returnFindings`/`mergeFindings`（`/Users/apple/大肥鱼/scripts/lib/memory-flow.mjs:193-236/267-312`）在鸿上 0 引用、payload 0 命中；device `dsh-home` 无 `memory/`、无 `findings/`（`.hong/evidence/device-return-20261203/ls-dsh-home.txt`）。auto-capture（`index.js:1085-1110`）抽的是**用户原话**，不是执行结论。
- **后果**：同一件事问第二次时，第一次的结论只能靠模型重算；卡片/记忆/对话三条线各存一份，没有一份是「结论账」。
- **补法**：①在 `Index.ets:1693` 结算点写 `dsh-home/memory/findings/f-<ts>-<session>.json`，形状对齐 `memory-flow.mjs:211-220`：`{at, childId: sessionId, summary: latestAnswerLine(), refs: []}`；②新增一个合并步骤（App 启动时或 `agent/pre-step` 里）读 `findings/f-*.json` → 写 `memory/findings/_summary.md`（对齐 `:286-311`）；③由 ontology 以一条用户消息注入（仿 `index.js:1111` 的 injection 写法），并在 `injections.jsonl` 记一行。
- **工作量**：中（ArkTS 写端 ~60 行 + 合并逻辑 + 注入接线；需要一次真机部署验证）。
- **验收判据**：一次真实对话后 `hdc shell ls .../dsh-home/memory/findings/` 至少一个 `f-*.json`；重启应用后再对话，`_summary.md` 含上一轮结论且 `injections.jsonl` 多一行；`e2e-acceptance` 加一项「findings 可读」。

### B5（中）路由没有「决定的产物」：无 confidence / reason（有单测，但测的是命中、不是决策）

- **缺什么**：可回放的 decision。`matchLocalIntent` 返回 `{intent, reply}|null`（`LocalGate.ets:25-33/270-312`）；`dispatchSend` 只写两行字符串日志（`Index.ets:1474` `route:local:<intent>` / `:1491` `route:model:acp|sdk`）。**测试是有的**（`entry/src/test/LocalGate.test.ets`，`scripts/test.sh:244-261` 的 `suite_local` 跑），但它断言的是「这句话命中哪个 intent / 哪些不该命中」——**没有断言 confidence / reason / 是否该走本地**，所以「判断的可回放性」不在任何测试覆盖范围内。`LocalGateContext.model` 存了不读（`LocalGate.ets:21`）。库侧 `routeIntent` 的四态 + 三信号加权（`intent-router.mjs:161-218`）在鸿上完全不存在。
- **后果**：判断不可比较、不可调参、不可回放——改一个白名单词，测试能红（这点它是好的），但「这条为什么走模型」永远回答不出来；也没有「置信度」这个量可供后续调阈值。这是「判断的杠杆」在端侧断掉的地方。
- **补法**：①`LocalGate` 返回 `decision` 结构 `{handled: boolean, intent: string, confidence: number, reason: string}`，`confidence` 先用 `LocalGateCache` 的 hit/miss 频次估（原料已在 `LocalGateCache.ets:75-135`）；②`recordChain('route', JSON.stringify(decision))`（400 字符够）；③把 `LocalGateCache.candidates()` 接进设置→诊断的「可加规则」列表（现在 `Index.ets:3139` 只打 summary）；④在**现有** `LocalGate.test.ets` 上追加对 `decision` 结构的断言（不用新开测试框架）。
- **工作量**：中（改返回结构 + 调用点 + 诊断页 + 加断言；离线可验，但真机要看一次 route 行）。
- **验收判据**：`chain.jsonl` 的 `route` 行能 `JSON.parse` 出 `{intent, confidence, reason}`；`LocalGate.test.ets` 里 `node`/`hvigorw` 断言 ≥6 类 intent 的 `decision.confidence` 落在预期区间，且改坏一个白名单词必须红（注意 `scripts/test.sh:256-260` 的坑：hvigor 断言失败仍 exit 0，要靠 grep `ERROR: Error in`）。

> **建议顺序**：B1（先让断点可见）→ B2（用户能感知到「答案没被覆盖」）→ B4（补能力）→ B5（补判断质量）→ B3（顺手改文档）。
> **不要先做的**：把 `intent-router` 整个搬上端侧。它依赖 `homedir()/.dsh` 工作区结构（`intent-router.mjs:241`、`dag.mjs:37`），鸿的沙箱里没有这套目录；先按 B5 在 ArkTS 里做一个「判定 + 置信度」的最小版，等有真机发送样本再谈搬库。

---

## 5. 证据附录（每条都写了采样时刻；这里是快照，不是结论）

| 用途 | 路径 | 时刻（+08） | 我做了什么 |
|---|---|---|---|
| 场景采集 ✅ | `.hong/evidence/card-e2e/20261204-011244/events.jsonl` | 01:12 | 读 120 行；统计 schema：95 行带 `location`、25 行不带，其余 8 块一致 |
| state.json ✅ | 同目录 `state.json` | 01:12 | 读原文：`{"status":"idle","summary":"过去 1 小时：一直待着，在家，可能睡了，Wi-Fi，电量 99%→充电，最长连续 15 分钟","updatedAt":1796317618870,"memoryCount":2}` |
| 聚合一致性 ✅ | 同目录 `result.json` / `report.md` | 01:12 | `aggregate-consistency` PASS：可由窗口内 24 个样本重算（运动 still 88%、电量最低 99%、时长 15 分钟） |
| 卡面（dumpLayout）✅ | `.hong/evidence/card-e2e/20261204-011154/layout-negative1.json` | 01:12 | `grep -o '"text":"[^"]*"'` 抽到五段：`空闲` / `过去 1 小时：一直待着，在家，可能睡了，Wi-Fi，电量 99%→充电，最长连续 15 分钟` / `记住 2 件事` / `内容更新于 01:06` / `「你记得我什么？」` |
| 卡面（OCR）✅ | `artifacts/real-device/card-activity.jpeg` | 00:45 | 本次审计亲跑 `bash /Users/apple/大肥鱼/scripts/read-image.sh <绝对路径>` → exit 0，OCR 文本含「过去1小时：一直待着，在家，可能睡了，Wi-Fi」 |
| 卡片闭环闸 ✅ | `.hong/evidence/card-e2e/ledger.jsonl` | 01:07 / 01:12 / 01:14 | 三条：91 % / **100 %** / 91 %，exit 0；100 % 那次 `unverified: []` |
| 23 项验收闸（真机跑过，发送腿 UNVERIFIED） | `~/Downloads/harmony-acceptance/2026-12-03T17-17-10/result.json` + `report.md` | 01:17 | coverage **20/23 = 87 %**，exit 0；`P7 PASS`（OCR 语义块命中）、`R8 UNVERIFIED`（`链路记录 0 条`）、`M1/M2 UNVERIFIED`；`bundle-dump.txt:948` updateTime → **01:10:08**（排出「老固件没有写入器」这一解释） |
| 设备 dsh-home 结构 | `.hong/evidence/device-return-20261203/ls-dsh-home.txt` | 12-03 12:02 | 列出 9 个目录 + 若干文件：无 `memory/`、无 `findings/`；`ontology/` 有 `injections.jsonl`/`snapshot.json`/`summary.md` |
| 观测流坐标真机证据 | `.hong/evidence/device-20261203/behavior-verified.txt` | 12-03 19:03 | 「正确的 behavior 路径是 `<dsh-home>/ontology/behavior/`」+ 一行真实观测 |
| 注入台账 | `.hong/evidence/device-return-20261203/injections.jsonl` | 12-03 12:02 | 5 行；每行 `{v,t,s,turn,n,removed,f[]}`，`n=1` |
| 库侧测试（本次现跑） | `/Users/apple/大肥鱼/scripts/test/*.test.mjs` | 01:3x | `node --test scripts/test/*.test.mjs` → **tests 140 / pass 140 / fail 0**，exit 0（`.hong/next.md:5873` 记的 **134/134** 是 02:14 那次的口径，之后又加了用例——**数字会漂，以现跑为准**） |
| 端侧单测（既有产物，本次未复跑） | `entry/src/test/LocalGate.test.ets`（84 行）+ `entry/.test/default/outputs/test/reports/coverageReport.json` | 报告生成于 12-02 21:05 | 覆盖率报告里 `LocalGate.ets` 行 **89.51 %**（145/162）、函数 **100 %**（19/19）、分支 **79.55 %**（70/88）；测试断言覆盖问候/身份/致谢/告别/语气词/不命中/时间/日期/算术。**复跑要 `hvigorw test`（依赖设备），按本单边界没跑** |
| 库侧端到端（离线）| `/Users/apple/大肥鱼/scripts/test/e2e-pipeline.test.mjs:124-202` | 01:3x | 断言终点是「卡片能显示的 summary」；但它是**本机 JS 复刻**，与鸿 ArkTS 的一致性靠 `rule-drift.test.mjs` 守（`:1-30`）——**离线绿 ≠ 真机绿** |

**本次审计的边界（诚实）**：没有连设备、没有跑 `hdc`、没有部署、没有改任何源码或 `.hong/`；也没有复跑 `scripts/test.sh local`（`hvigorw test` 依赖设备/模拟器）。所有真机证据都来自上面这些**已经存在**的目录，唯一由我现场产生的是对 `card-activity.jpeg` 的 OCR 输出和本机 `node --test` 的 140/140。**「没复跑」不等于「通过」**——端侧单测的状态以上面那份 12-02 21:05 的报告为准。

---

## 6. 我读过的文件（行数）

| 文件 | 行数 | 读法 |
|---|---|---|
| `entry/src/main/ets/pages/Index.ets` | 4011 | 节选精读：`:455-495`、`:575-640`、`:960-1199`、`:1231-1260`、`:1420-1729`、`:2270-2310`、`:3500-3640`；其余用 grep 定位 |
| `entry/src/main/ets/common/WidgetState.ets` | 702 | **全文** |
| `entry/src/main/ets/common/SceneCollector.ets` | 521 | 节选：`:1-60`、`:340-470`；导出表用 grep |
| `entry/src/main/ets/view/ChatView.ets` | 3663 | 节选：`:2176-2190`、`:3298-3312` |
| `entry/src/main/ets/common/LocalGate.ets` | 312 | **全文** |
| `entry/src/main/ets/common/SceneAggregator.ets` | 292 | **全文** |
| `entry/src/main/ets/entryability/EntryAbility.ets` | 242 | **全文** |
| `entry/src/main/ets/common/LocalGateCache.ets` | 169 | 节选：`:1-40`、`:75-135` |
| `entry/src/main/ets/form/WidgetCard.ets` | 123 | **全文** |
| `entry/src/main/ets/model/MemoryInjection.ets` | 127 | **全文** |
| `entry/src/main/ets/model/QuickAskInbox.ets` | 76 | 节选：`:1-50` |
| `entry/src/main/ets/insight/QuickAskExecutor.ets` | 75 | 节选：`:1-80`（全文） |
| `entry/src/main/ets/form/EntryFormAbility.ets` | 67 | **全文** |
| `entry/src/main/ets/common/LaunchSource.ets` | 64 | grep 关键行 |
| `entry/src/test/LocalGate.test.ets` | 84 | **全文**（断言清单） |
| `scripts/test.sh` | 575 | 节选：`suite_local:244-261`（hvigor 陷阱）、`suite_unit:126-197`、`suite_arkts:226-243`、target 分发 `:528-545` |
| `host/profile-ohos/profiles/ohos/node_modules/@ohos/dsh-ontology/index.js` | 1171 | 节选：`:160-200`、`:190-340`、`:548-556`、`:1070-1160`；hook 名用 grep |
| `…/@ohos/dsh-ontology/lib/injection.js` | 72 | **全文** |
| `…/@ohos/dsh-ontology/lib/sampler.js` | 71 | **全文** |
| `…/@ohos/dsh-ontology/lib/auto-capture.js` | 142 | 节选：`:1-90` |
| `scripts/e2e-acceptance.mjs` | 1424 | 节选：`:1-80`、`:857-968`、`:1100-1175`；23 项 id/段用 grep |
| `scripts/real-device-verify.mjs` | 281 | **全文** |
| `scripts/verify-after-send.sh` | 117 | **全文** |
| `scripts/card-e2e.mjs` | 928 | grep（`aggregate-consistency` 判据 `:86`）+ 报告反推 |
| `docs/CARD-E2E.md` | 114 | **全文** |
| `docs/BASE-SIGNALS.md` | 158 | 节选：`:60-100` |
| `docs/BASE-STATUS.md` | 85 | 节选：`:1-30` |
| `host/README.md` | — | 节选前 50 行 |
| `/Users/apple/大肥鱼/scripts/lib/intent-router.mjs` | 264 | 节选：`:150-218`；导出表用 grep |
| `/Users/apple/大肥鱼/scripts/lib/memory-flow.mjs` | 312 | 节选：`:1-120`、`:188-312` |
| `/Users/apple/大肥鱼/scripts/lib/dag.mjs` | 425 | 节选：`:1-60`、`:145-205` |
| `/Users/apple/大肥鱼/scripts/lib/workspace-ontology.mjs` | 156 | 节选：`workspaceRoot` / `memoryDir` / `ensureWorkspace` |
| `/Users/apple/大肥鱼/scripts/test/e2e-pipeline.test.mjs` | 243 | 节选：`:1-70` + 断言段 grep |
| `/Users/apple/大肥鱼/scripts/test/rule-drift.test.mjs` | 92 | 节选：`:1-40` |
| 证据文件 | — | `.hong/evidence/card-e2e/{ledger,20261204-011244,20261204-011154}`、`.hong/evidence/device-return-20261203/{ls-dsh-home.txt,injections.jsonl}`、`.hong/evidence/device-20261203/behavior-verified.txt`、`~/Downloads/harmony-acceptance/2026-12-03T17-17-10/{result.json,report.md,bundle-dump.txt}`、`artifacts/real-device/*.jpeg` |

---

结论：七环里只有「定时采集 → 聚合 → 快照 → 卡片」这条腿是真机闭环（✅），「一句话 → 路由 → 执行」有代码但决定只剩一行字符串、且这一版固件上没有一次真实发送的证据（🔶），「结论回流 → 记忆合并」在鸿上根本没有写端（❌）——下一步先补观测（B1）和卡片单写者（B2），再补结论回流（B4）。
