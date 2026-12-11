# BASE-SIGNALS.md — 时空连续行为特征：端侧能观测什么、能落成什么、缺哪一步

> 2026-12-02T04:20+08:00 · 鸿 · 中台底座线（会话 `session-231b2bc4`）
> 设备 `hdc list targets` = `[Empty]`，**没有任何真机动作**；本文是设计稿 + 代码证据，不是实现。
> 起因：`.hong/next.md` 底座调研 §③.4「**时空连续行为特征 = 0**：ontology 只有文本写入器，
> 没有任何从日历/剪贴板/使用行为/位置写 fact 的代码」——陈景翀架构的上半句「端侧一份隐私数据 +
> 时空连续行为特征」还缺后半句。

---

## 0. 结论先说（这一节才是要拍板的）

1. **端侧已经能拿到四类信号**（日历 / 剪贴板 / 打开应用 / 触发器规则，§1 有 file:line），
   但 **ontology 现有 23 个谓词里没有一个能装「时空连续行为特征」**——`vocab.js` 的 23 个谓词全是
   **静态画像**（`name` / `language` / `city` / `relation` / … / `note`），没有 `routine`（作息）、
   `habit`（频次）、`schedule`（时段）、`location`（轨迹）这类槽位。
2. 所以「行为特征」不是写个观察器就行，先要定**放哪**：
   - **方案 A：扩谓词**（如 `routine` / `activity`）→ 进 fact 图，可注入、可检索；
     代价：改 `vocab.js` 会牵动 pinned 决策、prompt 注入、迁移、受限视图白名单、`describe` 输出。
   - **方案 B：另建事件流** `<dsh-home>/ontology/behavior/events.jsonl`（一次观测一行、只存派生值/封闭枚举）→
     **不进 fact 图、不进 prompt**；受限视图只消费**聚合特征**（如「近 7 天 9–11 点最常做的事」）。
     代价：多一个存储与查询面，但噪声不会污染画像。
3. **推荐 B 起步、A 等真数据**：行为是高频、易噪声的；先在事件流里量，哪类行为稳定出现再考虑升成谓词。
   **但这是数据模型的选择，必须陈景翀拍板**（§7 三条）。
4. **`observe` 入口已落地（2026-12-02 19:10，数据模型 B 已自决）**：ontology 工具新增 `action="observe"`，
   观测**只追加到事件流** `<dsh-home>/ontology/behavior/events.jsonl`、**不写 fact**（同 kind 同小时一条）。
   观测契约在 `lib/observe.js`（白名单 kind、有界值、必填 `ref`、恒 `proposed+system`），入口在 `index.js`。
   **未做**：把事件流聚合进受限视图（要不要上卡片，另算白名单变更）、真机验证。
5. **`scene_state` 第 5 个 kind（2026-12-04 22:0x，把「场景历史」接进底座）**：另一条线已把端侧快照写进
   `<dsh-home>/behavior/events.jsonl`（时空连续数据的来源），但那是文件、底座读不到「行为」。
   现在 `lib/scene-observe.js` 把**最新一条快照压成一个有界观测**：`scene_state` ∈
   `{still,walking,driving,unknown} × {on,off}` 共 8 个取值，`ref="scene:<快照 ts>"`；
   原始数值（加速度方差、亮度、坐标）**不出函数**。`sampleScene()` 每小时最多一条、失败静默、reason 可区分
   （`no_file` / `unreadable` / `unknown_shape` / `record_failed`），诊断落 `last-sample-scene.json`。
   观测事件流与场景历史**分两个文件**：`ontology/behavior/events.jsonl`（类型化观测）vs `behavior/events.jsonl`（原始快照）。
   **真机 ✅（2026-12-04 22:35）**：`ontology/behavior/events.jsonl` 出现第一行
   `{"kind":"scene_state","value":"still/on","ref":"scene:2026-12-04T14:35:15.765Z","source":"system","status":"proposed"}`；
   同刻 `last-sample-scene.json` = `recorded:true`。22:04 同一管线曾记 `no_file`——是我把路径写成
   `<workspace>/behavior`（应为 `<dsh-home>/behavior`），仪器如实报错、修完即通。

---

## 1. 端侧今天能观测到什么（代码证据）

| 信号 | 来源（file:line） | 现在产出什么 | 能不能当「行为特征」原料 |
|---|---|---|---|
| 日历事件（读） | `@ohos/dsh-tool-system/index.js:304` `sys_calendar_list` | 事件数组；`NodeHost.ets:395` 把「今天 N 个，最近：标题」写进 `DEVICE-STATE.md` | ✅ 数量/时段可以；**标题不行**（R4，且已由 CardRedact 脱敏上卡） |
| 剪贴板（读） | `dsh-tool-system/index.js:355`（读前要审批，`:365` `requireApproval`） | 当前文本；快照只记录「有没有」 | ⚠️ 只能取**类型/长度/是否地址**这类派生；正文不可存 |
| 打开应用（白名单） | `dsh-tool-system/index.js:411` `sys_open_app`；白名单在 `HostBridge.ets:43` | 模型按需调用 | ❌ 现在是**模型主动调**，没有「用户自己打开了什么」的观测 |
| 触发器规则 | `@ohos/dsh-trigger-engine/index.js:341/:364` `sys_triggers` | 剪贴板 3s / 日历规则（真机 PASS，见 `capabilities.md`） | ✅ 事件驱动，**天然是「被动观测」的现成入口** |
| 设备快照 | `NodeHost.ets:395-400` → `DEVICE-STATE.md` | 时间 / 剪贴板存不存在 / 今日日程数 | ✅ 启动时采样一次的低成本来源 |

**关键缺口（不是权限，是结构）**：上面五个都是「模型按需调用的工具」，**没有一个是中台常驻的被动观察器**；
ontology 里也没有任何从这些信号写候选的代码（底座调研 §③.4 已核）。

---

## 2. 信号 → 现有谓词的映射（能落多少、多少落不下）

| 观测 | 能落的现有谓词 | 落不下的部分 | 判断 |
|---|---|---|---|
| 今天有/没有日程 | — | 数量、时段、忙闲 | 属「特征」不属「画像」 |
| 日程时段分布（周一到周五 9 点忙） | — | — | **无谓词可装** → A 或 B |
| 剪贴板里出现城市名 | `city`（弱证据，`proposed`） | 正文原文 | 单次不足以下结论，需 ≥3 次同值 |
| 剪贴板/回答语言 | `language`（弱） | — | 弱证据也要 `proposed` |
| 反复打开的 app | `likes`（很弱） | — | 频次阈值 + 至少 7 天，否则是噪声 |
| 联系人出现 | `relation`（带 qualifier） | 姓名 | **只在用户主动说时**才写；不主动从通讯录推 |
| 作息（几点睡/起） | — | — | **无谓词可装** → A 或 B |

**结论**：只有 `city` / `language` 这类**封闭值**能较安全地落进现有谓词，且都必须 `proposed` + 低置信度；
其余六项属「时空连续特征」，现有 vocab 装不下——这就是 §0 的拍板点。

---

## 3. 方案 B 的最小形状（推荐，离线可实现、可单测）

> **⚠️ 两份 `events.jsonl`，别读错（2026-12-04 06:5x 加，B3）**
>
> | 流 | 路径 | 写者 | 语义 |
> |---|---|---|---|
> | **观测流**（本文档讲的就是它） | `<dsh-home>/ontology/behavior/events.jsonl` | `@ohos/dsh-ontology`（`index.js:204`，`dataDir=join(harnessHome(),"ontology")` @`:553`） | 一行一个**观测值**（`kind`/`value`/`ref`），同 kind 同小时一条 |
> | **场景流**（本文档**不**讲它） | `<dsh-home>/behavior/events.jsonl` | `SceneCollector.ets:362` | 一行一次**场景快照**（设备/电池/网络/运动/时间/位置），5 分钟一条 |
>
> **误读的后果**：按旧文档去 `<dsh-home>/behavior/events.jsonl` 读「观测」，
> 读到的是**场景快照**——字段名对不上，解析出来是 `motion:unknown / hour:0` 这种假值。
> 真机实证（2026-12-04 01:47）：`behavior/events.jsonl` 71,429 B（场景流，5 分钟一条），
> `ontology/behavior/events.jsonl` 144 B（观测流，很少触发）。
>
> **判据**：**两份流不该合并**——语义不同（派生观测 vs 原始场景）；
> 但**必须各有一个唯一坐标，且坐标写进文档**。同名不同目录是最坏的一种：路径看起来对，内容全错。

存储：`<dsh-home>/ontology/behavior/events.jsonl`（append-only，一行一个观测）

```json
{"v":1,"kind":"calendar_day_count","value":0,"ref":"calendar:2026-12-10","source":"system","status":"proposed","ts":"2026-12-09T17:29:24.280Z","srcTime":"2026-12-09T16:59:00.000Z"}
```

> 上例 = 12-10 00:5x 部署后真机首行（`.hong/evidence/src-time-deploy-20261210/newrow.txt`）：`ts` = 记录时刻（01:29），
> `srcTime` = 源快照写出时刻（`DEVICE-STATE.md` 当时是 00:59 写的），相差 30m24s——旧形状只有 `ts`，事后分不清「刚采的 0」和「半小时前快照的 0」。

- `kind` **代码白名单**（不可由模型/数据扩展），首批只收能脱敏的：
  `calendar_day_count`（今日日程数）、`calendar_busy_hour`（忙时段，0–23）、
  `clipboard_kind`（`text|url|address|empty`，封闭枚举）、`device_unlock_hour`（解锁时段，0–23）。
- **不存原文**：日程标题、剪贴板文本、联系人姓名一律不进（与 `RESTRICTED-VIEW.md` R4 一致）。
- 去重/冷却：同 `kind` 同小时最多一条；无变化不写（避免把「采样次数」当成「行为」）。
- **两个时间戳（2026-12-09 21:15 加）**：`ts` = **何时记的**；`srcTime` = **源快照何时写出的**（可选）。
  `DEVICE-STATE.md` 是启动快照，同一份快照被每小时重放时 `ts` 会新、`srcTime` 不变——只有后者能事后回答
  「这条 0 是刚采的还是几小时前的旧值」。**缺 `srcTime` = 旧行（12-08 前）不可自证**；stamp 没有时间部分时只给日、不硬编时刻。
- 受限视图：只暴露**聚合派生**（如 `busyHourCount`），且加字段要改 `RESTRICTED-VIEW.md` §3 白名单（需拍板）。
- 不进 prompt：行为事件不是画像，不注入（避免把噪声喂给模型）。

## 4. 方案 A（扩谓词）的代价清单（若选 A）

- 改 `lib/vocab.js`：每个新谓词要 `about` / `synonyms` / `examples` / `kind` / `cardinality` / `pinned`，并加单测；
- 连带：`injection.js` 的 pinned 选择、`index.js` 的 pre-step 注入、`render.js` 的 summary、`migrate_profile` 映射、
  `RESTRICTED-VIEW.md` 白名单（默认拒绝）、`describe` 输出与文档 `docs/ONTOLOGY.md` 谓词表；
- 建议：一次最多加 2 个（如 `routine`、`activity`），先 dry-run 观察一周再定 `pinned`。

## 5. 两条路都缺的代码（实现清单，不是设计）

1. **观测契约——已实现（2026-12-02 06:10）**：`lib/observe.js` 的 `normalizeObservation()`
   把「一次端侧观测」收敛成固定形状 `{v:1, kind, value, ref, source:"system", status:"proposed"}`；
   `kind` 白名单冻结在代码里（4 个：`calendar_day_count` / `calendar_busy_hour` / `clipboard_kind` / `device_unlock_hour`），
   `value` 只接受有界整数或封闭枚举，**`ref` 缺失即作废**（没证据坐标不算观测），多余字段一律丢弃
   （传 `title`/`body`/`contact` 也不会留在输出里）。`rejectionOf()` 给出丢弃原因码（日志/面板用）。
   **2026-12-09 21:15 加 `srcTime`**：可选字段，一旦传入必须是合法 ISO（`Date.parse` 不过 → 整条作废，
   `rejectionOf` 返回 `bad_src_time`）；`normalizeObservation` 只保留它、不改写。它是「源快照写出的时刻」，
   与 `ts`（记录时刻）分开——有了它，新行能事后自证来源；没有它的旧行（A 段 60 条）就永远只能标「不可自证」。
   **存储与 fact 映射仍未实现**——那一步等 §7 的 A/B 拍板。
2. **`observe` 入口——已实现（2026-12-02 19:10）**：ontology 工具新增 `action="observe"`，
   参数 `kind` / `value` / `ref`（证据坐标）/ 可选 `ts`；经 `lib/observe.js` 的 `normalizeObservation` 校验后
   **追加**到 `<dsh-home>/ontology/behavior/events.jsonl`（一行一观测，0600）。
   **它不写 fact**——行为留在事件流里（数据模型 B，已自决）；**同 kind 同本地小时最多一条**（`shouldRecord`）；
   非法观测返回原因码（`unknown_kind` / `value_not_in_enum` / `missing_ref` / …），不猜。
   > 修正了本节早先的写法：「内部走 `propose`」是 A 路线的做法；B 路线下观测**不进 fact 图**，只进事件流。
3. **被动触发——已接线（2026-12-02 20:25，自决：事件驱动 + 启动/每轮采样）**：
   `agent/pre-step` 里**每小时最多采样一次**：读 App 写的 `DEVICE-STATE.md` 日程行 →
   `parseDeviceStateCalendar()`（纯函数，标题只解析到丢弃为止；`无`→0、`（未授权/读不到）`→ 不给 `count`）→
   `observeEvent()` 写进事件流。小时桶与去重共用 `lib/observe.js hourBucket()`（**一处定义**）。
   采样失败**静默**（best-effort，不许让 turn 失败）。事件驱动（`sys_triggers`）仍保留为后续入口。
   **明确排除**：常驻监听剪贴板（`docs/OS-INTEGRATION.md:112`「任何后台常驻监听剪贴板（耗电 + 隐私红线）」）。
   > **2026-12-04 08:20 补（v14：判断工具本身出错）**：上一版守卫只判 `observeEvent.ok !== true`，而它**跳过时返回
   > `{ok:true, recorded:false}`** → `last-sample.json` 在 06:34 写 `recorded:true` 而 `events.jsonl` 最后一行是 06:28（同小时，其实没写）。
   > 现收进 `lib/sampler.js recordViaObserver(observation, observer)`：**`ok===true` 且 `recorded===true` 才算写成功**，否则抛错记
   > `record_failed`；8 条单测。部署后 08:02:38 那拍 events 真多一行、last-sample 也 `recorded:true` → 两者首次一致。
   > **2026-12-04 13:10 补（诚实性的两半，谁能验什么）**：①「写成功时 events 与 last-sample 一致」——
   > 真机可验（08:02:38、13:01:16 两例）；②「被跳过时写 record_failed」——真机**大概率不可观测**：
   > 需要「同小时已有事件行 + 进程重启 + 该小时内再来一次 pre-step」，而设备上触发 pre-step 的
   > advisory 会话间隔 >1 小时（13:00 重启触发了 13:01 一轮，13:03 再重启到 13:08 都没再触发）。
   > 所以这一半由离线组合测试负责（`test/sampler.test.mjs`：sampler + recordViaObserver + 跳过型 observer）。
   > **2026-12-03 04:20 补**：采样是 best-effort 静默的，「还没有事件」和「采样一直失败」看起来一样——
   > 每次 tick 把 `{bucket, recorded, reason}` 写到 `ontology/behavior/last-sample.json`（同小时节流时不写），
   > 于是 `reason:"no_file"` 能回答「App 根本没写 DEVICE-STATE.md」，而不是被误读成「今天没有日程」。
   > **2026-12-02 21:10 补**：采样决策逻辑抽到 `lib/sampler.js`（`sampleDeviceState({now,lastBucket,readDeviceState,record})`），
   > 六个分支有单测：计数落盘 / 同小时先跳过（连文件都不读）/ 无文件 / 读不到（不写成 0）/ 未知形状 / 记录抛错不外溢且不重复刷同小时。
   > 原来这段只在 `index.js` 里内联，**只有解析器被测过、决策逻辑没被测过**——抽出来的原因就是让它能离线验。
   > **2026-12-09 21:15 补（源时间戳 `srcTime`——让假 0 可事后识别）**：`parseDeviceStateCalendar` 现在同时回
   > **`srcTime`**（`DEVICE-STATE.md` 的 `- 时间：YYYY-MM-DD HH:mm` 解析成本地时刻再转 ISO）；`ts`=记录时刻、
   > `srcTime`=源快照写出时刻——同一份启动快照被每小时重放时，只有后者能证明「这个 0 是不是旧的」。
   > stamp 缺失/解析不了 → `no_stamp`（fail closed，不猜日期）；源日期 ≠ 本地今天 → `stale_source`（跨日假 0 的判据）。
   > `index.js` 的 record 回调会转发 `srcTime`（原来只转 4 字段，会把 parser 刚解析出的源时刻丢掉）。
   > 离线：`observe` 27 / `sampler` 16 / 全包 163，红→绿证据 `.hong/evidence/src-time-20261209/`。
   > **已部署（12-10 00:5x）**：真机新增行已带 `srcTime` 且 `ts ≠ srcTime`（01:32 首验 30m24s / 02:50 复核 26m24s；**13:5x 复核：现 281 行，37 行带 `srcTime`、244 行无**）——见 §8 与 `BASE-STATUS` §5。
4. **去重与冷却**：同 kind 同小时一条；无变化不写。
   **真机 ✅（2026-12-05 00:00 复核）**：设备 `ontology/behavior/events.jsonl` 15 行跨约 29 小时——
   `calendar_day_count` 13 条落在 13 个不同小时桶、`scene_state` 2 条落在 2 个不同小时桶，**同 kind 同小时重复 0**；
   两个 `last-sample*.json` 都指向最后一个新桶（`recorded:true`），与 events 最后一行（23:05:45）一致。
   证据 `.hong/evidence/device-20261204/observation-dedupe-verified.txt`。
   **跨日 ✅（2026-12-05 02:00）**：本地 00:05:45 与 01:05:45 两拍，`ref` 已从 `calendar:2026-12-04` 切到
   `calendar:2026-12-05`（换日正确）；`scene_state` 也各一行（共 4 条）；00/01 桶不重复；
   两个 `last-sample*.json` 均指向 `2026-12-5T1`、`recorded:true`。
   证据 `.hong/evidence/device-20261204/cross-day-rollover.txt`。
   **reason 词表（2026-12-05 20:35 真机后补；2026-12-09 21:15 扩）**：`recorded` / `same_hour`（进程内节流）/
   `record_skipped`（观察器按「同 kind 同小时」去重跳过——**不是失败**）/ `record_failed`（观察器拒绝或抛错）/
   `no_file` / `no_line`（有文件但缺 `- 今天的日程：` 行）/ `no_stamp`（缺或解析不了 `- 时间：`，fail closed 不猜日）/
   `stale_source`（源日期 ≠ 本地今天——**跨日假 0 的判据**，12-09 04:5x fail-closed 加）/ `unreadable` /
   `unknown_shape` / `bad_time`。
   观测本身的拒绝码（不进 `last-sample`，由 `rejectionOf` 返回）：`unknown_kind` / `missing_ref` / `ref_too_long` /
   `value_not_int` / `value_out_of_range` / `value_not_in_enum` / `bad_ts` / `bad_src_time`（12-09 21:15 加）。
   **现场**：20:35 那拍原来记 `record_failed`，但 events 里 hour 20 已有 20:03 的行、之后没新增 → 其实是「跳过」；
   现在拆成 `record_skipped`，两个采样器都按 `error.recordSkipped` 区分。
   **同时更正**：我 12-04 说「`record_failed` 真机自然样本大概率不可观测」——**20:35 就出现了**，只是当时标签把跳过当失败；
   「不可观测」的推断作废（v14：别从两三次尝试推出「观察不到」）。
   **长稳 ✅（2026-12-06 08:05 复核）**：全量 57 行——`calendar_day_count` 34 行/34 桶/0 重复（跨度 12-03 18:04 → 12-06 07:02），
   `scene_state` 23 行/23 桶/0 重复（12-04 22:35 → 12-06 07:02）；**连续段 12-05 18:00 → 12-06 07:00 的 14 个小时桶两种 kind 全有、缺 0**。
   证据 `.hong/evidence/device-20261206-long-run.txt`。
   **`record_skipped` 真机 ✅（2026-12-05 21:34:43）**：hour 21 首行在 21:02 已写，21:34 同小时第二拍被去重跳过——
   两个 `last-sample` 都写 `{"bucket":"2026-12-5T21","recorded":false,"reason":"record_skipped"}`，
   而 `events` 行数不变（24/24 + 13/13 桶、0 重复）。证据 `.hong/evidence/device-20261205-record-skipped-verified.txt`。
   **跨夜连续（2026-12-05 06:00）但「不依赖用户活动」这条被 12:00 复测证伪**：
   06:00 时看到 02:00–05:00 四个小时桶两种 kind 都有行（27 行、0 重复），推断「有小时级触发」；
   12:00 复测：`context-ledger` 最后一轮停在 **06:00:49**，之后 07–12 点**没有任何 turn**，观测流 06:00 后 **0 新行**；
   但 App 活着（pid 42527）、`behavior/events.jsonl`+`scene.json` 仍写到 **10:31**、`card-metrics` 仍 push
   （06:00/06:11/08:21/10:31，约 2h 一次，来自 background-work）。12:00 屏幕**锁屏**。
   → **正确说法**：观测的小时节拍由 **advisory 会话的 turn** 驱动，而 turn 依赖前台/交互条件；
   **前台依赖已用「动手」证实（2026-12-07 04:00，正面实验）**：advisory 停了 7h28m（20:32→04:00），
   执行 `aa start -a EntryAbility -b com.qtepp.harmonygo` 把 App 拉前台后 **23 秒内**出现新 turn（04:00:23），
   同一分钟观测补写两种 kind：`calendar_day_count`（**ref=`calendar:2026-12-07`**，跨日换日正确）+ `scene_state`，
   两个 `last-sample` 都是 `bucket="2026-12-7T4", recorded:true`。⇒ **停了不是坏，是 Index 页面在后台**
   （`Index.ets:398 onPageShow→scheduleAdvice`；`:415 onPageHide→clearAdviceTimers`）。
   证据 `.hong/evidence/device-20261207-foreground-resume.txt`。
   **「一次 aa start = 一拍」**（04:00 / 06:00 各验一次）：页面在后台时 interval **不跑**，`onPageShow` 是唯一可靠触发点；
   实测 aa start 后 23–35 秒内产生 turn 并写一行观测（bucket 4、bucket 6 各一条，无重复）。
   工具化：`hong-device-status` 在 `last-sample` 超过 2 小时没推进时会直接打印「可 aa start 拉前台——一次约带来一拍」。
   证据 `.hong/evidence/device-20261207-aa-start-one-tick.txt`。
   **拉前台后 interval 会继续**（2026-12-07 08:0x 复核）：06:00 `aa start` 后，interval 在 07:00:50 / 07:30:50 / 08:00:51 连续三次，
   观测桶随之推进到 7、8（events 89→91，50/50 + 39/39，last-sample `2026-12-7T8` recorded）。
   **但 04:00 那次只来了一拍、04:32 无 interval**——差别可能在屏幕熄/页面又被切后台，本轮未直接测，**不当结论**。
   证据 `.hong/evidence/device-20261207-interval-resumes.txt`。
   **DIM 不是停止条件（2026-12-08 06:04 / 08:00 两次采样否定）**：屏幕 `DIM` 期间 interval 仍在跑——
   06:04 覆盖 6/24、08:00 覆盖 8/24（`[0..7]` 连续 8 小时、无人碰设备，我只跑了只读状态命令）。
   所以「屏幕 DIM → interval 停」不成立；停止条件仍未知（SLEEP / `onPageHide` / 别的动作都还没排除）。
   判别日志（每轮 append）`.hong/evidence/interval-run-log.tsv`；说明 `.hong/evidence/device-20261208-dime-not-stop.txt`。
   **连续 13 小时实测（2026-12-08 13:00，逐轮在 `interval-run-log.tsv` 记录）**：00:01 `force-stop+start` 后 interval 连续 13 拍，覆盖 `[0..12]`，
   全程屏幕 `DIM`、期间只跑只读状态命令（无 Home/无 force-stop）→ 支持「页面在前台、无人干预时能跑很久」，
   **不**支持「新进程更持久」。证据 `.hong/evidence/device-20261208-12h-run.txt`。
   **第一个自然停止样本（2026-12-08 17:16）**：连续 **17 拍**后停（last-sample `bucket T17`=17:16，17:46 那拍没来），
   停止时屏幕 DIM、未锁屏、进程在，且 13:00 后我未做任何操作——**「我碰它」和「DIM」都已被否定**。
   18:01 `aa start` 恢复（新 turn + bucket 18）。真因仍未定（余下候选：系统切后台 / 定时器被回收 / advice 失败累积）。
   证据 `.hong/evidence/device-20261208-natural-stop.txt`。
   **更正（12-08 10:0x，被指出）**：我在诊断里把「系统切后台」列为**未验证候选**，可恢复段自己写了
   「18:01 `aa start` 时页面不在前台」——`aa start` 能立刻产生新 turn 就是 `onPageShow` 触发的证据，
   即**17:16 后页面确实已不在前台**，与 12-07 的「后台挂起 setInterval」同一形状。**这条候选其实已被自己的括注证实**。
   缺的是**那一刻的时序**：新增 `scripts/hong-page-watch.mjs`（每 N 秒记 屏幕/顶层窗口/最近 turn/last bucket，
   顶层从 app 变非 app 打 `PAGE_LEFT`，turn 停超阈值打 `STALL`；只读），日志 `.hong/evidence/page-watch.tsv`。
   **驱动源已定位（2026-12-06 18:0x）**：卡片建议会话**每 30 分钟一个**（13:02/13:32/…/17:32 逐半点创建，
   首个注入是「你是桌面卡片助手…」），每次一个 turn → 每半小时一次 pre-step → 按「同 kind 同小时一条」正好每小时一条。
   证据 `.hong/evidence/device-20261206-facts-and-cadence.txt`；
   background 的 scene 采集与卡片推送**不需要 turn**。证据 `.hong/evidence/device-20261205-{morning-audit,sampling-not-hourly}.txt`。
5. **受限视图派生**：若要把行为特征送上卡片，改白名单（§3），同样走 `RESTRICTED-VIEW.md` §9 的变更流程。
6. **信息量 ≠ 行数——行为流现在测的是「采样发生了」，不是「用户做了什么」（2026-12-09 审计，只读）**：
   `events.jsonl` 行数、同 kind 同小时 0 重复只证明**节拍**；看值分布：`calendar_day_count` **105 条全 0（值熵 0.000 bit）**、
   `scene_state` 94 条里 93 条 `still/on`（**0.085 bit**）→ **在它上面派生「作息/习惯」只会得到「每天静止亮屏」的假画像**。
   还有三段可追溯性问题：**A 段 60 条（12-08 前）没有源时间戳，永远无法自证**；B 段 36 条采的是 `DEVICE-STATE.md`
   12-08 00:00 的 stale 值（该文件当时 stale 30.9h）；**12 条 calendar 是明确跨日假 0**（12-09 00:00–11:20 的观测
   `ref=calendar:2026-12-09`，值来自 12-08 00:00 的文件）；12-09 04:5x fail-closed + 12:18 部署后 C 段 9 条才第一次可自证。
   原始场景流同理（1437 行）：`device.model` 1437/1437 = `MLR-AL00`（测试旧平板常开在 App 页面）、`motion.state` still 1418（98.7%）、
   `app.foreground` true 1373（95.5%）、`location` **1412/1412 全是占位 `(-999,-999)`** → **管线能验，行为画像不能从这台机器外推**。
   **缺的最小代码（只写进报告，未实施）**：① `observe` 加**源时间戳**（`srcTime`，让假 0 / 跨日错值可事后识别）；
   ② 场景流**同秒双写去重**（1437 行 / 144.1h 跨度，**183 次间隔 <60s**，含 0.007–0.009s 真重复；按 5min 应有 1729）。
   证据 `.hong/evidence/behavior-derive-20261209/RESULT.md` + `.hong/evidence/base-signals-writeback-20261209/`（20:50 复跑同结论）。

## 6. 验收（怎么算「做了」，缺一档不算）

- **离线（观测契约已过，2026-12-02 06:10；2026-12-09 21:5x 复核）**：
  ```bash
  cd /Users/apple/dshharmony/host/profile-ohos/profiles/ohos/node_modules/@ohos/dsh-ontology
  node --test test/observe.test.mjs      # 27/27
  node --test test/*.test.mjs            # 全包 163/163
  ```
  断言：`status:"proposed"` + `source:"system"`；`kind` 不在白名单 → null；`value` 越界/非整数/非枚举 → null；
  `ref` 缺失或 >120 字 → null；传入的 `title`/`body`/`contact` **不出现在输出**（一个 `JSON.stringify` 就能验）。
  后续（存储映射）仍要求：**测试的 shape 必须等于生产的 shape**（教训：`view-store.test.mjs` 抓到过「名字当 id」）。
- **`srcTime` 口径（2026-12-09 21:15 加，离线可判）**：① 行内 `srcTime` 一旦出现必须是合法 ISO（非法 → 整条作废，`bad_src_time`）；
  ② 同一份启动快照被每小时重放 → `ts` 新、`srcTime` 相同（`test/sampler.test.mjs`「same-day but hours-old snapshot is recorded WITH its srcTime」）；
  ③ 没有 `srcTime` 的旧行（A 段 60 条）**永远不可自证**，不许当证据；④ 部署后必须回读：新行 `srcTime ≠ ts`（**✅ 12-10 01:32 首验 / 02:50 复核**），跨午夜仍 `stale_source`（**未再真机触发**：写端刷新链健康 = 没发生，不是修好；离线应然证据 `.hong/evidence/src-time-20261209/sim-output.txt`）。
- **真机（等设备）**：`ontology action=list` 的 `pending` 增加且 `source_kind=system`；
  `设置→它知道什么` 能看到、能逐条接受/忽略；**任何情况下都不自动 confirmed**。
- **反例**：同一观测重复 3 次 → 只有 1 条候选；`ontology/behavior/events.jsonl` 与候选里**日程标题 / 剪贴板正文 / 联系人姓名 0 命中**。
- **行为流验收口径（2026-12-09 加，因为「195 行 ✅」只验了节拍）**：验收行为流**不能只报行数**，必须同时报
  ① **值熵**（同一 kind 的值分布；当前 `calendar_day_count` = 0.000 bit）；② **每行可自证性**（有无源时间戳 / 派生自哪个文件时刻）；
  ③ **场景流是不是设备形态**（型号 / 前台比例 / 占位字段比例）。复跑：`cd .hong/evidence/base-signals-writeback-20261209 && python3 analyze.py`。

## 7. 待陈景翀拍板（3 条，边界由他划）

1. **行为特征放 A（扩 vocab 进 fact 图）还是 B（独立事件流，不进 prompt）？** 我建议 B 起步。
2. **被动触发用哪条**：现有触发器（事件驱动）还是 App 启动/回前台采样一次？不允许常驻监听。
3. **第一个观测 kind 选谁？** 建议 `calendar_day_count`：只出计数、已脱敏、数据现成、可立刻验证「候选能长出来」。

## 8. 变更历史

- `2026-12-11T13:5x+08:00` **docs 计数刷新（13:50 槽）**：§5.3 状态更新为「现 281 行，37 行带 `srcTime`、244 行无」；
  `docs/BASE-STATUS.md` 页头/§0/§1/§5 同步（13:5x 真机只读复核：观测流 **281 行** / calendar **146** 桶 / scene **135** 桶 / `srcTime` **37**、`stale_source` 0；
  场景流 **1946 行** 98.8% still / 95.7% 前台 / `location` 1921/1921 占位；两个 `last-sample` 13:21 拍 `recorded:true`；投影/A2UI `PASS×2` mtime 差 0s；`hong-base-check` 36/36）。
  值熵行加了「12-09 审计快照」限定（此后已见 2 条 `value=1`、1 条 `walking`，非永久全 0）。
  **只回写文档 + 真机只读复核，没改代码、没部署**；证据 `.hong/evidence/device-status-20261211-1350/`；门禁 `g20261211055855-by2l`（6 义务：refs / oss / base / unit / docs-claim / live-evidence）。

- `2026-12-10T02:5x+08:00` **`srcTime` docs 回写「已部署」**：§3 示例换成 12-10 00:5x 部署后真机首行、§5.3 状态更新为「已部署（12-10 00:5x；真机新行 `srcTime≠ts` 30m24s / 26m24s）」、§6 回读口径 ④ 标 ✅（并写明 `stale_source` 应然未再触发）；
  `docs/BASE-STATUS.md` 页头/§0/§1/§5 同步（02:50 真机 211 行 / calendar 111 / scene 100 / pid 58628）。
  **只回写文档 + 真机只读复核，没改代码、没部署**；证据 `.hong/evidence/src-time-deploy-docs-20261210/`；门禁 `g20261209185249-d13k` PASS。

- `2026-12-09T21:55+08:00` **docs 回写（本拍）**：§3 事件形状补「两个时间戳（`ts` vs `srcTime`）」、§5.1/§5.3 补 `srcTime` 实现说明、
  §5.4 reason 词表扩 `no_line` / `no_stamp` / `stale_source` / `bad_src_time`、§6 补 `srcTime` 验收四条；
  `docs/BASE-STATUS.md` 同步（observe **27** / sampler **16** / 全包 **163**；21:51 真机观测流 **201 行**）。
  **只回写文档 + 真机只读复核，没改代码、没部署**；证据 `.hong/evidence/src-time-docs-20261209/`；
  门禁 `g20261209135403-4j4t` PASS（7 义务：unit / tests / refs / oss / base / audit / docs-claim）。
- `2026-12-09T21:15+08:00` **`observe` 源时间戳 `srcTime`（离线红→绿，未部署）**：`lib/observe.js` 保留/校验 `srcTime`
  （非法 → `bad_src_time`）、`parseDeviceStateCalendar` 回 `srcTime`（`stampedSource` 同时给日与写端时刻）、
  `index.js` 的 record 回调转发；`observe` **27** / `sampler` **16** / 全包 **163**。证据 `.hong/evidence/src-time-20261209/`。
- `2026-12-09T20:50+08:00` **信息量 ≠ 行数**：补 §5 第 6 条 + §6 验收口径（值熵 0.000/0.085 bit、A 段 60 条不可自证、
  12 条跨日假 0、场景流 98.7% still / location 1412/1412 占位、同秒双写 183 次）；`docs/BASE-STATUS.md` 行为流行同步更正。
  **只读审计 + 文档回写，没改代码、没部署**；证据 `.hong/evidence/base-signals-writeback-20261209/`（20:50 复跑 199 行，门禁 `g20261209125103-y7gw`）。
- `2026-12-03T04:20+08:00` **静默可查**：`lib/sampler.js` 新增 `sampleState(result, nowMs)`；`index.js` 每次非节流 tick 写
  `<dsh-home>/ontology/behavior/last-sample.json`（`{v,ts,bucket,recorded,reason}`）；sampler 单测 7 条。
  合跑 ontology + tool-system **139/139**，官方门 `dsh-ontology (127 通过)`。真机未验（要设备上真跑出一次 tick 才有文件）。
- `2026-12-02T21:10+08:00` **采样决策可测**：抽出 `lib/sampler.js`（`sampleDeviceState`，边依赖注入）+ `test/sampler.test.mjs` 6 条
  （同小时跳过时不读文件、无文件/读不到/未知形状/记录抛错各有 reason、坏时钟 bad_time）；
  `index.js` 只剩薄调用。合跑 ontology + tool-system **126/126**，官方门 `dsh-ontology (116 通过)`。真机未验（采样仍要设备上跑）。
- `2026-12-02T20:25+08:00` **采样接线**：`index.js agent/pre-step` 每小时最多一次读 `DEVICE-STATE.md` → `parseDeviceStateCalendar` → `observeEvent`；
  新增纯解析函数（5 条测试：计数/`无`/未授权/未知形状/缺行）+ `hourBucket` 导出（1 条测试）。
  observe 22 条；合跑 ontology + tool-system **120/120**。**真机未验**（采样要 App 先写 `DEVICE-STATE.md`）。
- `2026-12-02T19:10+08:00` **`observe` 入口落地**：ontology 工具新增 `action="observe"` → 追加
  `<dsh-home>/ontology/behavior/events.jsonl`（不写 fact）；`shouldRecord()` 实现「同 kind 同小时一条」；
  `coerceObservationValue()` 处理工具参数的字符串数字（只认 `^-?\d+$`，其余交给校验拒绝）。
  单测：observe 17 条；合跑 ontology + tool-system **115/115**。**真机未验**（要设备上真调一次 observe）。
- `2026-12-02T06:12+08:00` **观测契约落地**：新增 `lib/observe.js`（`normalizeObservation()` / `rejectionOf()`，
  `kind` 白名单 4 个、值只有有界整数/封闭枚举、`ref` 必填、恒 `proposed+system`）+ `test/observe.test.mjs`（10 条）；
  §5 第 1 条标记已实现，§6 补离线验收命令与输出（全包 86/86）。**存储与 fact 映射仍未实现**（等 §7 A/B 拍板）。
  设备 `[Empty]`，无真机动作。
- `2026-12-02T04:20+08:00` v0 初稿。依据：`vocab.js` 23 谓词、`dsh-tool-system/index.js` 工具行号、
  `dsh-trigger-engine/index.js:364`、`NodeHost.ets:395-400`、`docs/OS-INTEGRATION.md:112`、底座调研 §③.4。
  设备 `[Empty]`，无真机动作；§5 的 `observe` 入口与观察器**未实现**。
