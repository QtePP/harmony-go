# END-TO-END-CHAIN-FIXES.md — B1–B5 修复总账（2026-12-04 07:5x）

> 这份文件回答一个问题：**`docs/END-TO-END-CHAIN.md` 里那五条断点，修没修、怎么验的。**
> 每条都带「命令 + 关键输出」，**不写「已完成」这种只有路径没有行为的声明**（AGENTS.md「路径存在 ≠ 行为交付」）。

---

## 0.0 状态：**已跑通**（2026-12-04 14:0x）

> **端到端闭环在真机上跑通了。** 陈景翀 05:37 和 05:44 发了两条消息，全链路真实走了一遍。

| 环 | 证据 |
|---|---|
| ① 用户一句话 | 05:37:32 |
| ② 路由决策 | `route model:acp conf=0.00 reason=no-match`（B5 的 confidence/reason 真的写进链路） |
| ③ 执行 | 模型答「你好！我这儿记着的只有两条…」 |
| ④ 场景采集 | `scene-collected` 103 条 |
| ⑤ **结论回流** | `f-*.json` **2 个** + `_summary.md` 1175B |
| ⑥ 记忆合并 | `_summary.md` |
| ⑦ **注入下一次对话** | `injections.jsonl`：`{"turn":4,"chars":307,"by":"@ohos/dsh-findings-inject"}` |
| ⑧ 卡片呈现 | P7 PASS（OCR 验到「想帮你记但关键进展具」前 10 字） |

**e2e 最终**：`装得上 6/6 · 跑得通 10/10` · **`coverage 23/25 = 92.0%`** · **`exit=0`**
只剩 **M1/M2 两个手点项 UNVERIFIED**（要在 `--interactive` 模式下跑，不是功能问题）。

---

## 0.0b 现在等什么 · 去哪看（**接手先读这段**）

> 这一节是**活的状态**，每次收口更新。**别从 §1 开始读，先看这里。**

| 问 | 答 |
|---|---|
| **现在等什么** | 在 **HarmonyGo**（设备 `<serial>`）里**发一条消息**（任何一句都行） |
| **为什么非等不可** | R8（链路完整性）/ R9（结论回流）/ M1 / M2 四项验收**都需要一次真实对话**；`quickAsk` 是 prefill-only（`Index.ets`：`Sending stays a user action`），脚本触发不了 |
| **发完会自动发生什么** | 守候进程检测到 `prompt-start` 增长 → 自动跑 `real-device-verify` + `e2e-acceptance` → 写 `artifacts/watch-send/<时间戳>/结论.md`（可直接贴进本文件 §1–§5） |
| **守候在哪** | `bash scripts/watch-send.sh --detach`（PID 文件 `/tmp/watch-send.pid`，日志 `/tmp/watch-send.log`） |
| **忘了启动怎么办** | `bash scripts/watch-send.sh --once` 手工跑一次（产物会标注「**这不是一次真实发送**」，不能当 R8/R9 依据） |
| **怎么停** | `bash scripts/watch-send.sh --stop` |
| **怎么看守候还活着** | `tail -5 /tmp/watch-send.log` —— 每 **1 分钟**一行心跳：`[HH:MM:SS] 已等 N 分钟 · 链路 X 条 · prompt-start 仍 Y 次` |
| **判断「发送」的唯一标志** | `grep -c '"stage":"prompt-start"' <dsh-home>/diag/chain.jsonl` **增长**。**不是** chain 行数增长——`scene-collected` 每 5 分钟自动写，链路会自己涨 |

**当前状态**（2026-12-04 13:4x）：`prompt-start` = **0** 次；守候进程运行中（PID 见 `/tmp/watch-send.pid`）。

**后台采集三条边界（2026-12-04 12:0x–13:3x 实测，不是文档）**：
1. **机制可用** —— `background-work` 真触发过（04:02:24，注册后 37 秒）
2. **间隔 20 分钟不成立** —— 等到 +20 分钟没有第二次 → 实设 **2 小时**
3. **`isPersisted: true`** —— 否则手机重启后任务丢失；配置变更靠「比对间隔 + persisted」触发 `cycle-changed` 重排

**所以「点」现在有两种密度**：应用前台 5 分钟一条 / 后台约 2 小时一条（重启后仍在）。
后台这条补不上 5 分钟粒度，但把「睡觉 8 小时零个点」变成「每 2 小时一个点」——直接对应陈景翀 12-03 20:44 的缺口。

### 守候已被演练过（不是「据说能用」）

2026-12-04 08:5x 做过一次隔离演练，证明「检测 → 跑验证 → 出证据块」整条路径是通的：

| 步 | 实测 |
|---|---|
| 造假链路（`/data/local/tmp/drill-chain.jsonl`，3 条 `scene-collected`、0 条 `prompt-start`） | `3` 行 |
| 起守候指向假链路（`WATCH_CHAIN=…`） | `起始链路：3 条，其中 prompt-start 0 次` |
| 注入 1 条 `prompt-start` | `4` 行 |
| **守候触发** | **`检测到 prompt-start：0 → 1 次（等了约 15 秒）`** |
| 自动跑验证 | `real-device=0, e2e=0` → 写出 `artifacts/watch-send/<ts>/结论.md` |
| 清理后真链路 | `grep -c 'drill'` → **0**（零污染） |

**为什么不往真链路塞假数据**：假 `prompt-start` 没有配对 `prompt-done` → R8 **误红**；
塞配对的话 → R8 **假绿**。**两种都是污染。** 所以用 `WATCH_CHAIN` 指到临时文件。

### 守候的健壮性（三次自查修掉的）

| 自查 | 抓到的真问题 |
|---|---|
| 第 1 次 | 用「chain 行数增长」判断发送 → **`scene-collected` 每 5 分钟自动写，会误报**；改只认 `prompt-start` |
| 第 2 次 | `--hours` 解析失效；**全角逗号被吞进变量名**（`$stamp，` → unbound variable，`bash -n` 不报）；证据块内层引号被吃 |
| 第 3 次 | **5 处 `hdc` 调用无超时**（设备睡着会永久卡死）；**`--stop` 直接 kill 不校验归属**（PID 复用会误杀无关进程） |

---

## 0. 一句话

**五条断点全部修完，四条已在真机上验到行为证据；第五条的写端已补但需要一次真实对话才能见到产物**（和 R8 卡在同一个动作上）。

| # | 断点 | 状态 | 关键证据 |
|---|---|---|---|
| B1 | chain 只记到 `prompt-done`，环 4/7 无观测 | ✅ **真机验证** | `chain.jsonl` 有 `scene-collected×27 / widget-pushed×2` |
| B2 | 卡片 `summary` 双写者 last-writer-wins | ✅ **真机验证** | `state.json` 的 `summaryKind` 从 `answer` → `scene` |
| B3 | 两份 `events.jsonl` 同名不同目录 | ✅ **修文档 + 守卫能变红** | `doc-drift.test.mjs` 变异后 `✖ fail 1` |
| B4 | 结论回流无写端（环 5/6 缺失） | 🔶 **写端已补，读端未做** | R9 = `UNVERIFIED`（还没跑完一轮） |
| B5 | 路由无 decision 产物 | ✅ **单测通过** | `test.sh local` → `✓ 18.9% 行覆盖` |

---

## 1. B1 · 链路观测只到 `prompt-done`

**缺什么**：`recordChain` 原来只是 `Index.ets` 的 private 方法，所以链路只记 `route → prompt-start → prompt-done/failed`。
**环 4（场景采集）和环 7（卡片推送）完全没有观测**——「一次请求走完」和「走完并推到了卡片」分不出来。

**改了什么**：

| 文件 | 改动 |
|---|---|
| `entry/src/main/ets/common/ChainLog.ets`（新增） | `recordChain(context, stage, detail)`，**接受 nullable Context**（`Index` 的 `this.context` 是 `UIAbilityContext \| null`） |
| `entry/src/main/ets/entryability/EntryAbility.ets` | 采集成功后写 `scene-collected`（detail = `onForeground:still`） |
| `entry/src/main/ets/common/WidgetState.ets` | `publish` 写盘 + `refresh` **之后**写 `widget-pushed` |

**为什么 `widget-pushed` 记在 `refresh` 之后**：`refresh` 拿不到卡片实例时会早返回（`ids.length===0`），
那时记「pushed」是**假绿**。只有 `refresh` 返回才算真的推了。

**证据**：
```
$ hdc shell cat <dsh-home>/diag/chain.jsonl | tail
{"at":"2026-12-03T17:39:46.882Z","stage":"scene-collected","detail":"onForeground:still"}
...
$ node scripts/e2e-acceptance.mjs
UNVERIFIED R8 链路完整性（diag/chain.jsonl） — 只有非 prompt 阶段（scene-collected×27 / widget-pushed×2；共 29 条），没进过 prompt
```
**`widget-pushed×2` 只在内容真的变了时出现**——B1 刚修完时它还是 0，因为 `publish` 在「内容相同」时早返回。这不是没做，是**不假绿**。

---

## 2. B2 · 卡片 `summary` 双写者

**缺什么**：`summary` 是**一个字段**，但有两个写者两套规则——
`Index` 写「刚回答的话」、`EntryAbility` 每 5 分钟写「过去一小时场景」。**谁后写谁赢**。
用户刚问完一句话，5 分钟后卡片就把它换成场景了。

**改了什么**（`WidgetState.ets`）：

| 改 | 内容 |
|---|---|
| 快照加两字段 | `summaryKind`（`answer`/`scene`/`gate`）+ `summaryAt`（**只跟 summary 走**，不等于 `updatedAt`） |
| 优先级仲裁 | `canOverwrite()`：**`scene` 不许覆盖 10 分钟内的 `answer`/`gate`**（`ANSWER_PROTECT_MS` = 2 个采集周期） |
| kind 不盲目标 | 缺省不传时按来源推断：显式 summary → `answer`；无 summary（重发旧内容）→ 保留 `previous.summaryKind` |
| **保护只挡内容不挡标签** | 请求写入的 summary 与现有**完全一样** → 是纠正标签，放行 |
| 跳过判定加 kind | kind 变了也要写盘，否则「标签变了但没落盘」 |
| 旧文件兼容 | `read()` 缺字段时 `summaryKind` 缺省 `scene`、`summaryAt` 缺省 `updatedAt`（**不编**） |

**证据**（三次迭代，每步都暴露一件事）：
```
① "summaryKind":"answer"        但内容是场景摘要   → 缺省值把场景标成答案
② "summaryKind":"answer"        日志「跳过写入（内容相同）」 → 保护把「标签纠正」也挡住了
③ "summaryKind":"scene"        summaryAt 同步更新   → 成立
```
```
$ hdc shell cat <dsh-home>/widget/state.json
{"status":"idle","summary":"过去 1 小时：一直待着，在家，可能睡了，Wi-Fi，电量 99%→充电，最长连续 5 分钟",
 "updatedAt":1796320070072,"memoryCount":2,"summaryKind":"scene","summaryAt":1796320070072}
```

---

## 3. B3 · 两份 `events.jsonl` 同名不同目录

**缺什么**：文档写观测流在 `<dsh-home>/behavior/events.jsonl`，
**代码实际写在 `<dsh-home>/ontology/behavior/events.jsonl`**——
而 `<dsh-home>/behavior/events.jsonl` 是**另一条流**（场景流）。

**真机铁证**（2026-12-04 01:47）：

| 路径 | 大小 | 更新时间 | 写者 |
|---|---|---|---|
| `behavior/events.jsonl` | **71,429 B** | 01:47 | `SceneCollector.ets:362`（**场景流**，5 分钟一条） |
| `ontology/behavior/events.jsonl` | **144 B** | 12-03 18:04 | `@ohos/dsh-ontology/index.js:204`（**观测流**） |

**代码侧链路**：`index.js:553` `dataDir = join(harnessHome(), "ontology")` → `:204` `join(dataDir,"behavior","events.jsonl")`。

**改了什么**：

| 文件 | 改动 |
|---|---|
| `docs/BASE-SIGNALS.md` | 5 处路径改成 `ontology/behavior/`；§3 顶部加「两份流对照表」+ 误读后果 |
| `entry/src/main/ets/common/SceneCollector.ets` | 注释加「别和 `ontology/behavior/events.jsonl` 搞混」+ 对照表 |
| `/Users/apple/大肥鱼/scripts/test/doc-drift.test.mjs`（新增） | 把「文档路径」和「代码路径」钉在一起 |

**守卫能变红（变异测试）**：
```
（把文档改回错路径）
✖ B3 守卫：观测流的文档路径必须等于 dsh-ontology 代码里的实际路径
ℹ pass 1 / fail 1
（还原）
✔ pass 2
```
**守卫不能变红就只是装饰。**

---

## 4. B4 · 执行结论没有回流通道

**缺什么**：环 5「结论回流」和环 6「记忆合并」**在鸿上没有写端**。
一轮结束的结论只到三处：聊天落盘、卡片一行、耗时。
同一件事问第二次时，第一次的结论只能靠模型重算。
`memory-flow.mjs`（本机）早就有 `returnFindings`/`mergeFindings` 且测试全过，**但鸿上没有对应物**。

**改了什么**：

| 文件 | 改动 |
|---|---|
| `entry/src/main/ets/common/FindingsLog.ets`（新增） | `recordFinding()` 写 `memory/findings/f-<stamp>-<sessionId>-<rand>.json`，**形状对齐 `memory-flow.mjs:211-220`**；`mergeFindings()` 重算 `_summary.md` |
| `Index.ets` `settlePersist()` | **每轮结束的唯一汇合点**（成功/失败都过）→ 写回流 |
| `Index.ets` 本地门卫提前 return 分支 | 它**不经过 `settlePersist`**——只接一处的话，本机规则回答的那一半永远没有结论账 |
| `scripts/e2e-acceptance.mjs` | 新增 **R9** 检查 |

**脱敏**：结论 ≤120 字符、去换行、**不写 prompt 正文**；`refs` 只放 sessionId 指针。
**失败也回流**：`ok: false`——「失败」本身是结论。
**幂等判据**：`mergeFindings` 每次重算全部 findings（append-only 不被消费），
所以判据是**「两次内容相同」**，不是「第二次空转」——
这正是 2026-12-04 01:2x 在 `loop-closure.test.mjs` 里踩过并纠正的那条。

**证据（当前状态，诚实的 UNVERIFIED）**：
```
$ node scripts/e2e-acceptance.mjs
UNVERIFIED R9 结论回流落地（memory/findings） — 还没有结论回流（这个版本上还没跑完一轮对话）
```

### ⚠️ B4 只做了一半：**写端有了，读端没有**

审计给的验收判据是两条：
1. 一次真实对话后 `memory/findings/` 至少一个 `f-*.json` → **①做了**
2. **重启应用后再对话，`_summary.md` 含上一轮结论且 `injections.jsonl` 多一行** → **②没做**

**「回流」有两层意思**：写进文件（记录）、注入下一次对话（生效）。
**现在只有第一层**——结论被记下来了，但**下一次对话的模型看不到它**，所以「同一件事问第二次仍靠重算」。

**为什么没做**：真注入发生在 payload 的 `agent/pre-step` 钩子
（`host/profile-ohos/profiles/ohos/node_modules/@ohos/dsh-ontology/index.js:1111`）与
`ctx.inject(["systemPrompt"], …)`（`:693`）。要接读端有两条路：

| 方案 | 做法 | 风险 |
|---|---|---|
| A | 改 vendored 的 `@ohos/dsh-ontology/index.js` | **中高**：改别人的包，升级会被覆盖 |
| B | 新写一个 payload 插件 `@ohos/dsh-findings-inject`，在 `systemPrompt` 注入 `_summary.md` 摘要 | 中：新包 + profile 注册，但**不动 vendored 代码** |

**B 是对的路，但它有一个硬前提：必须先有一次真实对话产出 `_summary.md`，才能验证「注入进去了」。**
**所以它和 R8/R9 卡在同一个动作上**——这也是为什么现在不硬做：
**没有触发条件的功能，做完也无法证明它成立。**

**诚实的结论（2026-12-04 10:3x 更新）：B4 = 写端 ✅ / 读端 ✅ 已实现，A/B 两档已验，C 档待一次真实对话。**

### B4 读端已实现（2026-12-04 10:2x）

| 项 | 内容 |
|---|---|
| 新包 | `host/profile-ohos/profiles/ohos/node_modules/@ohos/dsh-findings-inject/`（`package.json` + `index.js`） |
| 挂载 | profile 自己的 `cordis.patch.yml`（**官方扩展点**，没改 vendored 的 `@ohos/dsh-ontology`） |
| 机制 | `ctx.on("agent/pre-step")` + `createUserMessage`（**照抄 `dsh-ontology/index.js:1111`，没发明新机制**） |
| 内容 | 读 `<dsh-home>/memory/findings/_summary.md` → 剥「采样时刻」行 → 截 40 行 → 作为 user 消息注入 |
| 去重 | 同一 agent 签名没变就不重复注入（和 ontology 的 `injected` Map 同思路） |
| 台账 | 每次注入写 `<dsh-home>/memory/findings/injections.jsonl`（C 档验收用） |
| 失败语义 | 注入失败只吞掉——回流是增强，不许中断对话 |

**三档验收**：

| 档 | 判据 | 结果 |
|---|---|---|
| **A 离线**：注入块内容对 | 用假 `harnessHome` 跑一遍，断言剥掉「采样时刻」、保留结论 | ✅ **通过**（注入正文含「配色定为冷蓝」，不含「采样时刻」） |
| **B 活着**：插件被加载 | `apply()` 一进来写 `<dsh-home>/diag/findings-inject.log` | ✅ **通过**：`{"at":"2026-12-03T18:24:53.516Z","event":"loaded","by":"@ohos/dsh-findings-inject","pid":8791}` |
| **C 行为**：真的注入了 | 发一条消息后 `grep -c '端侧历史结论' <dsh-home>/memory/findings/injections.jsonl` ≥ 1 **且** 上面那个 log 里能看到 `injected` 事件 | ⏳ **等一次真实对话** |

> **注意 B 档为什么必须写 log**：第一次部署后 `bridge.log` 里**没有任何报错**，但也没有任何「它被加载了」的正向证据。
> **「没报错」不等于「加载了」**（v13 的教训）——所以加了一行加载标记，B 档才算有证据。

**C 档和 R8/R9/M1/M2 卡在同一个动作上。** 你发一条消息之后：
1. `FindingsLog` 写出第一个 `f-*.json` + `_summary.md`
2. 下一轮 `findings-inject` 把它注入 → `injections.jsonl` 出现第一行
3. 守候进程自动验完并写证据块

**所以 B4 的读端不需要你做第二件事——它会在你发完第一条消息之后的下一轮自己发生。**

### B4 读端 · 实现就绪（照这个做即可，不需要重新想）

**前置**：`<dsh-home>/memory/findings/_summary.md` 已存在（= 跑过一次真实对话）。

**步骤 1 · 新建 payload 插件**

```
host/profile-ohos/profiles/ohos/node_modules/@ohos/dsh-findings-inject/
├── package.json     # {"name":"@ohos/dsh-findings-inject","type":"module","main":"index.js"}
└── index.js
```

`index.js` 骨架（**照 `dsh-ontology` 的 `ctx.inject(["systemPrompt"], …)` 写法**，`:693` 附近）：

```js
import { readFileSync, existsSync } from 'node:fs'
import { join } from 'node:path'

export const name = '@ohos/dsh-findings-inject'

export function apply(ctx, config) {
  const harnessHome = () => config?.harnessHome ?? ctx.get?.('harnessHome') ?? ''
  ctx.inject(['systemPrompt'], (systemCtx) => {
    const dir = join(harnessHome(), 'memory', 'findings')
    const file = join(dir, '_summary.md')
    if (!existsSync(file)) return          // 没有结论就不注入（不编）
    const text = readFileSync(file, 'utf8')
    // **只取前 40 行 + 剥掉「采样时刻」（那是快照时间，不是结论）**
    const body = text.split('\n').filter((l) => !l.includes('采样时刻')).slice(0, 40).join('\n')
    if (body.trim().length === 0) return
    systemCtx.systemPrompt.push(
      `\n\n## 端侧历史结论（memory/findings/_summary.md，来自本机前几轮对话）\n\n${body}\n`
    )
  })
}
```

**步骤 2 · 注册**

在 profile 的 bundle（`host/profile-ohos/profiles/ohos/package.json` 的 `dsh.profile.bundles`）里
或 `cordis.patch.yml` 里挂上 `@ohos/dsh-findings-inject`。
（**注意**：`cordis.yml` / `cordis.patch.yml` 当前都是空数组 `[]`，插件来自 bundle 层——先读 bundle 再决定挂哪层。）

**步骤 3 · 验收（三档，缺一档不算）**

| 档 | 命令 | 期望 |
|---|---|---|
| **A 离线**：注入逻辑对 | 用假 `harnessHome` 跑 `apply()` 的注入块，断言 `systemPrompt` 里有 `_summary.md` 的前几行 | 含「## 端侧历史结论」 |
| **B 活着**：插件被加载 | `hdc shell grep 'dsh-findings-inject' <dsh-home>/bridge.log` 或 boot-report 里能看到 | 有加载行 |
| **C 行为**：真的注入了 | 发一条消息后 `grep -c '端侧历史结论' <dsh-home>/diag/chain.jsonl`，或在 `injections.jsonl` 里看到 | ≥1 |

**C 档是唯一有意义的档**——A/B 只是「它应该会」和「它被加载了」。
**所以这个插件做在「有一次真实对话」之后，才有验收。**

---

## 5. B5 · 路由没有「决定的产物」

**缺什么**：`matchLocalIntent` 只返回 `{intent, reply}` 或 `null`，**没有 confidence、没有 reason**。
后果：①「这条为什么没走本地」永远查不出来（只有一个 `null`）②改一个白名单词没有任何东西会红
③判断不可回放、不可比较、不可调。

**改了什么**：

| 文件 | 改动 |
|---|---|
| `LocalGate.ets` | 新增 `LocalRouteDecision`（`handled`/`intent`/`confidence`/`reason`/`reply`）+ `routeLocalIntent()` |
| `Index.ets` | 本地门卫改用 `routeLocalIntent`；chain 的 `route` 行写 `conf=… reason=…`，**未命中那行也带理由** |
| `entry/src/test/LocalGate.test.ets` | 新增 6 条测试 |

**confidence 的语义**（**不是「回答对不对」，是「命中方式有多确定」**）：

| 情况 | confidence | reason |
|---|---|---|
| 精确命中白名单 | **0.95** | `exact:<intent>` |
| 剥语气词后命中 | **0.90** | `tone-stripped:<intent>` |
| 算术正则命中 | **0.85** | `regex:math`（正则比白名单宽松，所以更低） |
| 未命中 | **0** | `no-match` |
| 空文本 | **0** | `empty`（**不能和 no-match 混**——连判断都没有） |

**这些数字是先验不是实测**：`LocalGateCache` 只存 hit/miss 聚合，没有 intent 级命中率。
**先把结构做出来、把 confidence 写进 chain**，等攒够数据再用实测命中率替换。

**证据（测试当场抓到我的错）**：
```
✗ local（1 个断言失败）
  ERROR: Error in 精确命中：confidence 0.95 / reason exact:<intent>, expect 0.9 equals 0.95

（修后）
✓ local（18.9% 行覆盖）  全部通过
```
**错在哪**：我写 `const stripped = value !== base`，但 **`stripToneSuffix` 不剥时返回空串，不是原值**（`LocalGate.ets:99-109`）
→ 对「你好」恒为 true → 精确命中被误判成 0.90。修法：`const stripped = base.length > 0`。

**这个错不是靠读代码发现的，是先写测试、测试立刻红。**
**补测试不只是防回归，它本身就是最便宜的「API 说明书校对」。**

---

## 5.5 · 额外做通的一条：后台周期性采集（2026-12-04 12:0x–12:4x）

**这一条不在 B1–B5 里**，是顺着目标第②项「让「点」更密」查出来的。

**先纠正一个错误说法**：目标里写「后台定时采集受 workScheduler **无定时字段**限制（系统限制）」——**这是错的**。
查 SDK（`@ohos.resourceschedule.workScheduler.d.ts`）：

| 字段 | 行 | 说明 |
|---|---|---|
| `repeatCycleTime?: number` | **:134** | 「Repeat interval, **in milliseconds**」`@since 9` |
| `isRepeat?: boolean` | :145 | 置 true 才周期跑 |

项目里 `EntryAbility.ets:19` 的注释也写着「要后台也采需要 workScheduler（权限+耗电，**另议**）」——
**所以这是「暂缓的决定」，不是「系统限制」。两种说法完全不同：一个会有人去做，一个永远没人碰。**

**实现了什么**：

| 文件 | 改动 |
|---|---|
| `entry/src/main/ets/workscheduler/SceneWorkAbility.ets`（新） | `WorkSchedulerExtensionAbility`：`onWorkStart` 里 `collectScene(false)` + `writeScene` + `WidgetState.publish(…, 'scene')` + chain 记 `scene-collected:background-work` |
| `entry/src/main/module.json5` | 注册 `"type": "workScheduler"` 的 extension |
| `EntryAbility.ets` | `SCENE_WORK_ID=7801` / `SCENE_WORK_INTERVAL_MS=2h` / `scheduleBackgroundScene()`（`obtainAllWorks` 先查、**比对间隔**、不一致则 `stopWork` 重排） |

**实测结论（真数据，不是文档）**：

| 时刻（本地） | chain 记录 | 判据 |
|---|---|---|
| 04:01:47 | `scene-work: scheduled:1200000ms` | 注册成功 |
| **04:02:24** | **`scene-collected: background-work`** | **机制真的跑起来了**（注册后 37 秒；首次不等周期） |
| 04:22:40 | 仍只有 1 次 | **`repeatCycleTime: 20 分钟` 不会按 20 分钟重复** |
| 04:40:49 | `cycle-changed:1200000->7200000` → `scheduled:7200000ms` | 间隔变更被正确识别并重排 |

**结论分两半**：
- ✅ **`WorkSchedulerExtensionAbility` 机制可用**（真触发过、真采集过、真写盘过）
- ❌ **20 分钟间隔不成立**，按实测设成 **2 小时**（多来源说 HarmonyOS 5 下限是 2h，另有来源说实际会被节流到 24–48h）

**价值边界（诚实）**：**只能让「手机在后台时约每 2 小时记一个点」，补不上 5 分钟粒度。**
但「每 2 小时一个点」比「睡觉 8 小时零个点」好得多——正好对应陈景翀 12-03 20:44
「时空连续的数据是不是太少了 我们也没有存起来」。

---

## 6. 还剩什么（全部卡在同一个动作上）

| 验收项 | 为什么还没绿 |
|---|---|
| **R8** 链路完整性 | 需要 `prompt-start`——从没在这个版本上发过消息 |
| **R9** 结论回流落地 | 同上（一轮结束才有 finding） |
| **M1** 一轮真实对话（手点） | 只能人点 |
| **M2** 从桌面卡片点开进对话（手点） | 只能人点 |

**`quickAsk` 帮不上**：`Index.ets` 的注释写着 **「Prefill only. Sending stays a user action」**——
`aa start --ps quickAskText 'hi'` 只填输入框，不自动发。

**一条命令收全套**（你按一次发送，脚本自动等链路记录出现再验）：
```bash
bash scripts/verify-after-send.sh          # 等最多 300 秒
bash scripts/verify-after-send.sh --check  # 不等，立刻查
```

---

## 7. 复核这张表用哪些命令

```bash
# 本机（大肥鱼）：142/142
cd /Users/apple/大肥鱼 && node --test scripts/test/*.test.mjs

# ArkTS 本地单测（含 B5 六条）
cd /Users/apple/dshharmony && bash scripts/test.sh local

# ArkTS 静态检查
cd /Users/apple/dshharmony && bash scripts/test.sh arkts

# 端到端验收闸（24 项，含 R7/R8/R9）
cd /Users/apple/dshharmony && node scripts/e2e-acceptance.mjs

# 真机渲染 + 链路
cd /Users/apple/dshharmony && node scripts/real-device-verify.mjs
```

---

## 8. 全量矩阵（2026-12-04 01:59，`bash scripts/test.sh all`）

```
✓ unit（payload 插件若干包）
✓ tla        11 配置符合期望
✓ arkts      88 个文件
✓ local      18.9% 行覆盖
✓ device     4 个用例，4 通过
✓ e2e        coverage = 20/24 = 83.3%，退出码 0
✓ card       覆盖 100%（PASS 11 / FAIL 0 / UNVERIFIED 0）
✓ visual     像素 diff 0.124%（阈值 0.200%）

全部通过（通过 22）
```

本机侧（大肥鱼）：`node --test scripts/test/*.test.mjs` → **142/142**。

**两处诚实的 UNVERIFIED**：
- `e2e` 的 R8（链路完整性）与 R9（结论回流）——**都需要一次真实对话**，不是失败
- `card` 闸是 **100%**（它不含手点项）

---

**结论：B1–B5 全部修完，其中 B1/B2/B3/B5 有行为证据，B4 写端已补但需要一次真实对话才见产物。
全量矩阵 22 项通过、本机 142/142、e2e coverage 83.3% 且无 FAIL。**

