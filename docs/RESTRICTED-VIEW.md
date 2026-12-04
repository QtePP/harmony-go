# RESTRICTED-VIEW.md — 受限视图 v0：运营位能读画像的哪些字段

> 版本 v0（初稿）· 2026-12-01T12:10+08:00 · 会话 `session-231b2bc4`（鸿 · 中台底座线）
> 范围：**运营位 #1 = FormKit 2×2 状态卡**（桌面 / 负一屏）。
> 状态：**两端已接线**（写入端 `index.js writeSnapshot()` → `operator-view.json`；读取端 `WidgetState.ets` 读扁平 `memoryCount`，失败关闭）；
> 单测 19/19（`view.test.mjs` 14 + `view-store.test.mjs` 5）、官方门 `scripts/test.sh unit` = `dsh-ontology (76 通过)`（staging 同步后，2026-12-02 02:08）、`bash scripts/test.sh arkts` 通过；**真机未验**（`hdc list targets` = `[Empty]`）。
> §6 写清「已实现 / 缺口」。
> 本轮**没有真机动作**：2026-12-01T23:00 `hdc list targets` = `[Empty]`，未 deploy、未安装、未改设备。
> 权威：字段白名单以本文件为准；**与代码不一致时以代码为准**，并立刻把本文件改成代码的样子（§9）。

---

## 0. 为什么有这份文件

陈景翀 2026-12-01 09:49 定的中台架构里，画像只有**一份**，运营位靠「受限视图」读它，**不复制画像**：

```
端侧一份隐私数据 + 时空连续行为特征   ← 统一底座
    ↓ 受限视图（按场景裁剪，不复制画像）
工具注册 + A2UI
    ↓ 下发
运营位（FormKit 卡片 / 负一屏 / 桌面）—— 数据只有一份，呈现由各场景自定
```

现在的真实位置：**运营位这层做完了，底座这层是空的**。
- 卡片真机 PASS（第 1–5 件事）；它今天从 `snapshot.json` 里只读了 `counts.facts` 一个数字。
- 但那个文件里装着**全部活事实**（≤400 条）+ pinned + 待确认候选（`lib/render.js:131` 的 `buildSnapshot`）。
  卡片进程（FormExtensionAbility）能读到整个文件——「只用了计数」是**自觉**，不是**边界**。
- 这份文件把「自觉」变成「契约 + 可验证」。

**它解决的问题**：以后每加一个运营位，都不用重新论证「能读什么」，只查这张表。
**它不解决的问题**：工具注册、A2UI、代理执行（那是 C 线和后面的事）。

---

## 1. 四条不变量

| # | 不变量 | 为什么 |
|---|---|---|
| R1 | **一份画像**：事实只存在 `ontology.db` 一份；运营位读的是**投影**，不是副本 | 副本一多，「改了一处没改另一处」就开始了；撤销也就不可靠了 |
| R2 | **最小必要**：字段进运营位，必须能回答「卡片上没有它，这个场景就不成立」 | 说不出理由的字段不放；「以后可能有用」不是理由 |
| R3 | **proposed 不可读**：`status='proposed'` 的候选不是事实，任何运营位都读不到 | 候选是模型推断、用户没确认；`v_live_fact` 已排除（`lib/store.js:95-99`） |
| R4 | **桌面可见 = 最高敏感级**：卡片在桌面/负一屏，锁屏外也可见、旁人可见 → 只放派生值 | 桌面是「过路人也能看到」的界面；健康、关系人、工作信息永远不上桌面 |

> R4 是这份文件与「注入 prompt」最大的区别：pinned 事实进 prompt 是为了回答质量，
> 进卡片是为了**展示**。展示的观众不只是用户本人。

---

## 2. 运营位 #1 的槽位表（现状，代码为准）

| 槽位 | 现在放什么 | 数据来源 | 代码 |
|---|---|---|---|
| `statusLabel` | 空闲 / 在跑 / 等审批 | 运行状态（非画像） | `WidgetState.bindingData` |
| `summary` | 最近一条结果，脱敏后 ≤40 字 | 模型输出 | `WidgetState.sanitize`（`maskSecrets` + 截断） |
| `calendarLabel` | `今天 N 个，最近：…` / 空 / 第三态 | 系统日历 → `DEVICE-STATE.md` | `readTodayEventsLabel`（`WidgetState.ets:278`） |
| `memoryLabel` | `记住 N 件事` / `还没记住什么` | **ontology `counts.facts`** | `readMemoryCount`（`WidgetState.ets:245`） |
| `suggestText` | 「你可能想问」一句 | 日程 / 剪贴板存在性 / 记忆数 | `guessQuestion`（`WidgetState.ets:313`） |
| `updatedLabel` | `内容更新于 HH:mm` | 快照时间 | `bindingData` |
| `accent` | 绿 / 蓝 / 琥珀 | 运行状态 | `bindingData` |

**本文件只管 `memoryLabel` / `suggestText` 与画像的交集**；`calendarLabel` 的日历标题属于另一个数据源，
不在本文件范围（但见 §6 末尾「相邻缺口」）。

---

## 3. 允许字段（v0 白名单：3 个谓词 + 1 个派生计数）

| 字段 | 读到的形态（不是原文） | 落在哪个槽位 | 为什么这个场景需要它 | 实现状态 |
|---|---|---|---|---|
| `counts.facts`（**派生计数，不是事实**） | 整数 | `memoryLabel` → `记住 N 件事` | 卡片要回答「鸿记得几件事」；计数不含任何内容，旁人看到也无信息 | **已实现**（2026-11-29 16:25 真机 PASS） |
| `self.name` | text ≤8 字 | `summary` 的空态 | 空态文案要称呼用户（「陈景翀，还没有结果」），否则新用户不知道这是谁的助手；这也是设备上**唯一一条真事实**（`fact_4d2263fcbb78`） | **已实现投影 + 卡片空态**（`CardRedact.cardEmptySummary` ← `WidgetState.readOperatorName`；离线单测 + 红证，**真机未验**） |
| `self.language` | 封闭枚举：`中文` / `English` | 全卡文案语言 | 用户偏好英文时卡片不该还是中文；卡片只有这一处能体现「它是我的」 | 已实现投影（`lib/view.js`；**卡片未接**） |
| `self.communication_style` | **不显示原文**，只映射成句式参数（`简洁` → 建议句 ≤12 字） | `suggestText` 的句式 | 「你可能想问」要像他会说的话，否则像系统播报 | 已实现投影（`lib/view.js`，只出 `简洁`/`详细`；**卡片未接**） |

**「pinned ≠ 可读」**：`vocab.js` 里 9 个 pinned 谓词只说明「必须注入模型 prompt」（`injection.js`），
不说明「运营位可以读」。本运营位只读其中 3 个，另外 6 个（`nickname` / `pronoun` / `timezone` /
`allergy` / `diet` / `avoids`）**明确不读**（见 §4）。

---

## 4. 明确不读（隐私边界：20 个谓词 = 23 − 3）

| 组 | 谓词 | 为什么不读 | 什么条件下才重议 |
|---|---|---|---|
| 健康 / 安全 | `allergy` `diet` `avoids` | 健康数据，桌面旁人可见；状态卡不需要它 | 只给「餐饮 / 购物」运营位，且用户在该场景**当场授权**；永不进桌面 |
| 第三人隐私 | `relation` `promised` | 家人 / 朋友 / 客户的姓名与承诺，没经过他们同意 | **任何情况都不上桌面**；只能进 App 内页面 |
| 工作 | `occupation` `employer` `works_on` `member_of` `deadline` | 雇佣关系与项目名是工作秘密 | 工作类运营位单独立项、单独评审 |
| 时间 / 地点 | `birthday` `city` `timezone` `met_on` | 定位类敏感；卡片时间用系统时钟，不需要 timezone 事实 | 天气 / 出行运营位另案（届时只读 `city`，不读 `met_on`） |
| 软偏好 | `likes` `dislikes` `goal` | 卡片没有推荐位，非必要 | 推荐类运营位另案 |
| 称呼类 | `nickname` `pronoun` | 非必要（`name` 已够）；`pronoun` 属性别敏感 | 无 |
| 自由文本 | `note` | 不可控：可能含任何东西，无法逐条保证脱敏 | **永不**上桌面；只进 App 内搜索 / 注入 |

**默认拒绝**：以后新增谓词（`vocab.js` 加一条）默认不读，要读必须改本文件 §3。

---

## 5. 形态约束：读到了也只能这样用

1. **只给派生值**：计数、布尔、封闭枚举；不给长句原文。
2. **长度上限**：`name` ≤8 字；`language` 只取封闭枚举；`communication_style` 只取布尔式参数，永不显示原文。
3. **不展开实体**：entity 类谓词（`relation` / `works_on` / `member_of`）不读；读到的 text 不拼 URL / 路径。
4. **时间只给时钟或相对量**（`内容更新于 12:03`），不给生日、行程原文。
5. **统一脱敏**：所有来自模型侧、进入卡片的文本必须过 `maskSecrets` + `sanitize`（已实现，`WidgetState.ets:178`）。
6. **读画像不触发推送**：卡片只在状态变化 / 内容变化时推，不因「读到画像」增加曝光次数。

---

## 5.5 自由文本旁路（2026-12-03 18:20 真机发现 · v1 提案，未实施）

**事实**：运营位 #1 的 7 个槽位里，`summary` 是**模型输出的自由文本**（≤40 字、经 `maskSecrets` + `sanitize`），
它不是 ontology 字段，**不在 §3 白名单内，也从来不受本文件约束**。

**真机证据（2026-12-03 13:03，设备 `6MFGK26527000022`）**：

```text
# 设备 dsh-home/widget/state.json（卡片渲染来源）
{"status":"idle","summary":"记住了：你对花生过敏，我在页面里也标上了。","updatedAt":...,"memoryCount":2}
```

设备上有 `allergy=花生` 这条真实 fact（pinned，§4 明确「永不进桌面」），投影也确实没带它——
**但模型把说过的话写进 summary，summary 上了卡片**，健康事实从旁路到了桌面。
代码位置：`entry/src/main/ets/common/WidgetState.ets:394-396`
（`summary = snapshot.summary === PLACEHOLDER ? cardEmptySummary(...) : snapshot.summary`，之后直接进 bindingData）。

**为什么受限视图挡不住**：卡片进程按设计**不认识** allergy 的值（白名单里没有），所以它无法「按值脱敏」。

**候选（按推荐序）**：

| 方案 | 做法 | 代价 | 判断 |
|---|---|---|---|
| **A（推荐）** | 卡片不再渲染自由文本：bindingData 不传 `summary`（或卡片隐藏该行），摘要只在 App 内 | 桌面上少一行「最近结果」——产品变化，需陈景翀拍板 | 不复制画像、不依赖新通道、一处改动 |
| B | summary 过「事实值黑名单」再上卡 | 要把 allergy 等敏感值复制给卡片进程 | **不推荐**：违反 R1「不复制画像」，且白名单外扩 |
| C | 摘要改由中台（node 侧）生成并脱敏 | 摘要来自对话输出，node 侧拿不到；要新通道 | 大改，后议 |

**2026-12-03 23:00 现状**：卡片 `summary` 已改成**场景摘要**（`过去 1 小时：一直待着，电量最低 100%…`），不再是模型原话，
真机布局里 `花生` 0 命中——这条泄漏**暂时被产品改动绕开了**；但契约仍应写死「运营位不得渲染自由模型文本」，否则接回模型输出就复发。

**验收（若选 A）**：① `hdc shell cat .../widget/state.json` 里 `summary` 字段消失或为空；
② 卡面 **截图 OCR** 里 grep 真实敏感值（如「花生」）**0 命中**——命令 `node scripts/hong-card-check.mjs --no-nav`
（**不要用 `uitest dumpLayout`：它看不到 FormKit 卡片里的文字**，2026-12-04 18:0x 真机同刻对照过）；
③ 历史 5 件卡片 PASS 的其余槽位不回退。

> 本提案只写契约与证据；**卡片代码由卡片线改**，且「桌面少一行摘要」是产品取舍，等陈景翀点头。

## 6. 执行点：把边界放在代码里，不放在自觉里

### 已实现（物理边界，不是约定）

- 卡片进程**没有** ontology 客户端：`entry/src/main/ets/form/` 里 0 处代码读 ontology
  （唯一命中是一句注释提到 `dsh-home/widget/state.json`）。
- 事实读取**只有一处**：`WidgetState.readMemoryCount()` 读 `dsh-home/ontology/snapshot.json`，
  只取 `counts.facts`（`WidgetState.ets:245-261`）。
- 卡片本体 `WidgetCard.ets` 只消费 binding data 的 7 个字符串槽位，不碰任何文件。
- **投影函数已实现（2026-12-01 21:05）**：`lib/view.js` 的 `operatorView(operatorId, source)` 只产出
  `memoryCount` + §3 三个谓词；白名单写在代码里（`OPERATORS['formkit.card']`，冻结、不可配置）；
  proposed / retired / superseded 一律丢弃；`name` 截到 8 字、`language` 只认 `中文`/`English`、
  `communication_style` 只出 `简洁`/`详细`。单测 12 条，其中一条把 23 个谓词全喂进去，断言输出**只有白名单键**。
- **写入端已接线（2026-12-01 22:05）**：`index.js writeSnapshot()` 在写 `snapshot.json` 之后，
  写 `<dsh-home>/ontology/operator-view.json`（`dataDir = join(harnessHome(),"ontology")`，`index.js:412`），
  内容是 `operatorViewJson('formkit.card', { facts, counts: overview.counts })`；
  序列化函数放 `lib/view.js` 是为了让写端形状能被离线单测锁住（14 条）。

### 缺口（v0 剩余，等接线 / 等设备）

- `snapshot.json` 是全量画像：`facts`（≤400）/ `pinned` / `pending` / `deleted`（`lib/render.js:131`）。
  卡片进程**有能力**读全部——今天「只读计数」靠自觉。
- **v0 执行点**：运营位只读投影 `<dsh-home>/ontology/operator-view.json`，只含 §3 白名单字段
  （`memoryCount` + 可选 `name` / `language` / `communicationStyle`），**不再读 `snapshot.json`**。
  默认拒绝：白名单在代码里（像 `vocab.js` 一样不可配置）。
  > 路径口径：`dsh-home/ontology/operator-view.json`（与 `snapshot.json` 同目录），**不是** `dsh-home/widget/`——
  > Kernel `9d10585` 已核正过这个错。
- **读取端已接线（2026-12-01 23:05）**：`WidgetState.readMemoryCount()`（`:245-264`）现在读
  `dsh-home/ontology/operator-view.json` 的**扁平** `parsed.memoryCount`（不是 `counts.facts`），
  失败关闭：文件缺失/形状不对/解析失败 → **0，不回落到 `snapshot.json`**（回落等于把边界重新打开一次）。
  `grep -c "operator-view" WidgetState.ets` = 2（注释 + 路径），`bash scripts/test.sh arkts` 通过（87 个文件）。
  日程隐私线先收了口（`3cebccf`），本文件没有和它撞车。
- **端到端离线单测补上（2026-12-02 00:10）**：`test/view-store.test.mjs` 用**真实 store**（`:memory:`）→
  `overview()/liveFacts()` → `operatorViewJson()` → `JSON.parse`，喂的是 `publicFact` 的真实形状。
  **它抓到一个真 bug**：`publicFact.subject` 是实体**名字**（"我"），id 在 `subject_id`（"self"）；
  旧实现按 `fact.subject === "self"` 过滤，真数据下三个白名单字段会**静默为空**（`memoryCount` 仍对，
  因为计数走 `counts.facts`）——「绿但空」。已改为 `isSelf()`（有 `subject_id` 用 id，没有则接受 `self`/`我`）。

### 下游消费者（记录以免各写一套）

- 投影的下游是 **A2UI 生成侧**：`lib/surface.js surfaceFromView(operatorId, view)`——先过本文件的
  `verifyProjection()` 再产 `createSurface`，`dataModel` 只装白名单值、组件只做 `@path` 绑定
  （见 `docs/TOOL-REG-AND-A2UI.md` §3.2）。渲染器与 catalog 仍未做。

### 相邻缺口（不在本文件范围，记录以免漏）

- `calendarLabel` 会把日程标题带上桌面（`NodeHost.ets:395` → `今天 N 个，最近：<标题>`）。
  日历不是 ontology，但同样受 R4 约束，应另立一版「日历运营位受限视图」。
- 卡片页头注释说隐私契约「keep in sync with docs/OS-INTEGRATION.md §9」——§9 现在已改成「验收记录」，
  这条引用**已经过期**。本文件接管该契约的权威位置。

---

## 7. 怎么验证（现在能跑的，本轮已跑）

### 7.1 白名单穷尽性：§3 的允许 + §4 的拒绝 == `vocab.js` 的 23 个谓词

```bash
cd /Users/apple/dshharmony
node --input-type=module -e '
import { PREDICATE_NAMES } from "./host/profile-ohos/profiles/ohos/node_modules/@ohos/dsh-ontology/lib/vocab.js";
const allow = ["name", "language", "communication_style"];
const deny = ["nickname", "pronoun", "timezone", "birthday", "city", "occupation", "employer", "allergy", "diet", "avoids", "likes", "dislikes", "relation", "works_on", "member_of", "goal", "deadline", "met_on", "promised", "note"];
const missing = PREDICATE_NAMES.filter((n) => !allow.includes(n) && !deny.includes(n));
const extra = [...allow, ...deny].filter((n) => !PREDICATE_NAMES.includes(n));
const dup = [...allow, ...deny].filter((n, i, a) => a.indexOf(n) !== i);
console.log(JSON.stringify({ total: PREDICATE_NAMES.length, allow: allow.length, deny: deny.length, missing, extra, dup, ok: missing.length === 0 && extra.length === 0 && dup.length === 0 && allow.length + deny.length === PREDICATE_NAMES.length }, null, 1));
'
```

**2026-12-01T12:03 实测输出**：`{"total":23,"allow":3,"deny":20,"missing":[],"extra":[],"dup":[],"ok":true}`
→ vocab 加谓词而没改本文件时，这条会变成 `missing: ["新谓词"]`、`ok:false`。**这就是本文件的自检闸**。

### 7.2 卡片进程不读画像原文（只读快照计数）

```bash
cd /Users/apple/dshharmony
grep -rn "ontology\|snapshot.json" entry/src/main/ets/form/ entry/src/main/ets/common/WidgetState.ets
```

**2026-12-01T12:03 实测**：`form/` 只有一句注释命中；`WidgetState.ets` 只有 `:247` 一处
`const path = ... dsh-home/ontology/snapshot.json`（`readMemoryCount`）。

### 7.3 proposed 不可读（R3 落在 SQL 视图里，不在调用方自觉）

```bash
cd /Users/apple/dshharmony
grep -n "status <> 'proposed'" host/profile-ohos/profiles/ohos/node_modules/@ohos/dsh-ontology/lib/store.js
```

**2026-12-01T12:03 实测**：`99:  AND f.status <> 'proposed';`（`v_live_fact`，`store.js:95-99`）。

> 说明：这三条证明的是**代码现状**，不是「白名单已生效」——§3 里 3 个谓词字段都还是提案，
> 缺口是 §6 的 `operator-view.json`。别把这三条读成 PASS。

### 7.4 投影函数的单测（2026-12-01 21:05 新增，离线可跑）

```bash
cd /Users/apple/dshharmony/host/profile-ohos/profiles/ohos/node_modules/@ohos/dsh-ontology
node --test test/view.test.mjs            # 14/14
node --test test/*.test.mjs               # 当时全包 71/71（00:10 扩到 76/76，见 §7.5）
```

**实测输出**：`ℹ tests 14 / ℹ pass 14 / ℹ fail 0`；全包 `ℹ tests 71 / ℹ pass 71 / ℹ fail 0`（Node v25.9.0）。
其中最关键的两条：① 把 `vocab.js` 的 **23 个谓词全部喂进** `operatorView`，断言输出键集合
**只有** `memoryCount` / `name`（本例 `language`/`communication_style` 因取值不在封闭枚举被丢弃）；
② 对 `operatorViewJson()` 的**实际字节**做断言，`"facts"` / `"pinned"` / `"pending"` / `"deleted"` / `"counts"` 一个都不出现在文件里。
注意：这是**单测**，不是真机——`WidgetState.ets` 还没改读投影，卡片行为不变（§8 未做）。

### 7.5 端到端：真实 store → 投影（2026-12-02 00:10 新增）

```bash
cd /Users/apple/dshharmony/host/profile-ohos/profiles/ohos/node_modules/@ohos/dsh-ontology
node --test test/view-store.test.mjs      # 5/5
node --test test/*.test.mjs               # 全包 76/76
```

**实测输出**：`ℹ tests 5 / ℹ pass 5 / ℹ fail 0`；全包 `ℹ tests 76 / ℹ pass 76 / ℹ fail 0`（Node v25.9.0）。
喂的是**真实 `publicFact` 形状**（`subject: "我"`、`subject_id: "self"`），不是手写对象：
- 三个白名单字段 + `memoryCount` 有值，`relation`/`note`/`allergy` 不出现；
- `propose` 出来的候选不进投影（`counts.pending` 仍计 2）；
- 单值谓词被取代后投影跟着新值；
- 别人（`subject: "妈妈"`）的事实**计入** `memoryCount` 但**不会**被当成 self 字段。

**红证据（证明这条测试有牙齿）**：把 `HEAD` 版 `view.js` 拿来跑同样的 store 数据，
旧实现产出 `{"memoryCount":2}`——`name`/`language` 静默丢失。详见提交说明。

### 7.6 官方门（payload staging）+ 接线路径一致性（2026-12-02 02:10 新增）

改 `host/` 后**必须**先把源码同步进 payload staging，否则官方门测的是旧代码（假绿）：

```bash
cd /Users/apple/dshharmony
node scripts/assemble-payload.mjs --skip-install --skip-pack   # 只 stage，不打包、不碰 zip
bash scripts/test.sh unit
```

**实测输出（2026-12-02T02:08）**：`assemble-payload` 0.7s 完成（`--skip-pack, no zip`）；
`scripts/test.sh unit` → `dsh-ontology (76 通过)`，`全部通过（通过 15）`。
staging 里能查到新文件：`grep -c isSelf .build/payload/.../lib/view.js` = 2。

**接线路径一致性（读数三查：两边是不是同一个文件）**：

| 端 | 证据 | 结论 |
|---|---|---|
| 写端 | `index.js:417` `dataDir = join(harnessHome(), "ontology")`；`harnessHome()`（`:81-85`）= `process.env.DSH_HOME` | 落盘目录 = `$DSH_HOME/ontology` |
| DSH_HOME 谁定 | `NodeHost.ets:181` `DSH_HOME: dshHome`；`:106` `const dshHome = \`${context.filesDir}/dsh-home\`` | `DSH_HOME` = `<filesDir>/dsh-home` |
| 读端 | `WidgetState.ets:260` `\`${context.filesDir}/dsh-home/ontology/operator-view.json\`` | **与写端同一路径** ✅ |

**同类错审计（「名字当 id 用」还有没有）**：`lib/*.js` 里的 `"self"` 字面量只出现在
`auto-capture.js`（候选形状，写入时再由 store 解析成实体）、`metrics.js`（当作 `search` 的输入，
`search` 内部走 `findEntity` 解析）、`store.js`（`resolveEntity` 的 kind）、`vocab.js`（实体 kind）、
`view.js`（`isSelf`）。**没有第二处把 `publicFact.subject`（名字「我」）当 id 比较**。

### 7.7 投影自检脚本：`scripts/hong-view-check.mjs`（2026-12-02 08:50 新增，12:05 改为单一来源）

把 §3 白名单变成机器判据，**设备回来时一条命令就能判 PASS/FAIL/未验**。
**判据只有一个来源**：脚本 `import { verifyProjection } from ".../lib/view.js"`——
白名单、枚举、长度上限、`reason code` 全在 `lib/view.js`，脚本只负责「读文件 + 打印判定 + 退出码」。
（上一版脚本自己抄了一份规则：`communicationStyle` 与 `communication_style` 一个 camel 一个 snake，
PASS 用例当场被判成 `unexpected_key`——两套口径的冲突比没有口径更糟。）

```bash
cd /Users/apple/dshharmony
node scripts/hong-view-check.mjs               # 自动找设备 → hdc file recv → 校验
node scripts/hong-view-check.mjs --file <path> # 离线校验本地文件（测脚本本身用）
```

**退出码**：`0` = PASS；`1` = FAIL（打印 `forbidden_key:*` / `unexpected_key:*` /
`memoryCount_not_non_negative_int` / `name_too_long` / `language_not_closed` / `communicationStyle_not_closed`）；
`2` = 未验（无设备 / 设备上没有该文件 / 文件不存在）——**未验不是 PASS**。

**离线自测（2026-12-02 08:50 实测 7 个分支）**：

| fixture | 期望 | 实测 |
|---|---|---|
| `{"memoryCount":3,"name":"陈景翀","language":"中文","communicationStyle":"简洁"}` | PASS | `PASS`，exit 0 |
| 含 `facts` / `pinned` 的泄漏文件 | FAIL | `forbidden_key:facts, forbidden_key:pinned`，exit 1 |
| 老快照形状 `{"counts":{"facts":1}}` | FAIL | `forbidden_key:counts, memoryCount_not_non_negative_int`，exit 1 |
| `{"memoryCount":"3"}` | FAIL | `memoryCount_not_non_negative_int`，exit 1 |
| `name` 10 字 | FAIL | `name_too_long`，exit 1 |
| 含 `note` 字段 | FAIL | `unexpected_key:note`，exit 1 |
| 文件不存在 / 无设备 | 未验 | `未验 …`，exit 2 |

> 注意：**这个脚本的「设备分支」本轮没跑过**（设备 `[Empty]`）——它只在 `--file` 分支被验证过；
> 设备分支第一次跑时必须看输出里有没有 `设备：<SN>` 和 `投影：…`，否则就是「未验」。

---

## 8. 真机验收（2026-12-03 13:03 首次真机；三档缺一不可）

> **2026-12-03 13:03 真机结果（设备 `6MFGK26527000022`，重打 payload 后部署）**：
> - A 离线：§7 全过（已过）。
> - **投影落盘 ✅**：设备上 `<dsh-home>/ontology/operator-view.json` = `{ "memoryCount": 2, "name": "陈景翀" }`；
>   `hong-view-check` 设备分支首次真跑 → `PASS` / exit 0；设备两条真 fact（`name` + `allergy=花生`）里**只有 name 出现**。
> - **B 活着 ✅（部分）**：`[ontology] ready version=4 facts=2 pinned=2`；`boot-report tools(40)` 含 `calendar_today`（13:03 时叫 `calendar.today`，后因 provider 命名规则改名）；
  **行为采样真机 ✅（18:04）**：`<dsh-home>/ontology/behavior/events.jsonl` = `{"kind":"calendar_day_count","value":0,"ref":"calendar:2026-12-03",...}`，
  `last-sample.json` = `{"bucket":"2026-12-3T18","recorded":true,"reason":"recorded"}`。
> - **C 行为 ✅（2026-12-03 23:00 真机；2026-12-04 19:01 用 OCR 脚本复验）**：陈景翀 20:43 自己把卡片加到了桌面；
>   `花生`/`过敏`/`allergy`/`王芳`/`relation`/`中文`/`简洁` **全部 0 命中**；卡片文字 =「空闲 / 过去 1 小时：一直待着，
>   电量最低 100%，Wi-Fi，本应用 35 分钟 / 记住 2 件事 /「你记得我什么？」/ 内容更新于 22:55」。
>   证据 `.hong/evidence/device-20261203/card-acceptance.txt`。
>   **方法更正（2026-12-04 18:0x）**：`uitest dumpLayout` 看不到 FormKit 卡片文字；现在卡面验收以
>   `node scripts/hong-card-check.mjs --no-nav`（force-stop + Home + 不翻页 + 截图 OCR）为准，
>   19:01 真机 `PASS`（「记住2件事 / 内容更新于：19:00」，0 泄漏）。**三档齐。**
> - **当时的新发现（23:00 已部分自动缓解）**：`widget/state.json` 的 `summary` 曾是「记住了：你对花生过敏，我在页面里也标上了。」
>   ——卡片会渲染 `summary`（模型输出、≤40 字、过 `maskSecrets`），**它不经过受限视图**，于是健康事实从旁路上了桌面。
>   受限视图 v0 只管 ontology 字段，管不到「模型说的那句话」；**提案见 §5.5**。



- **A 离线**：§7.1 / 7.2 / 7.3 全过（现在已过）。
- **B 活着**：解锁后 `node scripts/hong-backup.mjs` 拉 db → 确认 `facts` 里有 §3 白名单字段
  （今天预期只有 `self.name` 一条；§3 的 `language` / `communication_style` 等真事实出现前，卡片行为不变）。
- **C 行为**（读取端已接线，等设备）：先跑 `node scripts/hong-view-check.mjs`（§7.7，`0` 才算投影对了），
  再对卡片：桌面卡片 `memoryLabel` 的数字 == 同刻 `dsh-home/ontology/operator-view.json`
  的 `memoryCount`（不是 `snapshot.json` 的 `counts.facts`——读取端必须已经从旧路径切走），
  且 `operator-view.json` 里不含 `facts`/`pinned`/`pending`；差 1 = FAIL。
- **C2 空态称呼（2026-12-02 接线）**：把 `dsh-home/widget/state.json` 的 `summary` 暂置空（或新装未跑过一轮）→
  卡片空态应为「`<name>`，还没有结果」（如「陈景翀，还没有结果」）；**反例**：删掉 name fact（面板删除 / 清空投影）→
  卡片回落到「还没有结果，打开 HarmonyGo 问一句」，且**不得**从 `snapshot.json` 读回名字。
  反例：`operator-view.json` 里 `memoryCount` 改成 999 → 卡片数字跟着变（证明卡片真的读它）；改回。
  （读端未接线时这条不成立，只能标「未验」。）
  反例：候选 `proposed` 不进计数（在 设置→它知道什么 里忽略一条候选，卡片数字不变；`v_live_fact` 已排除 proposed）。
- **前置**：设备锁屏时只能写「未验」，不许 PASS（本文件状态即如此）。

---

## 9. 变更流程

- **加字段**：改本文件 §3（写场景理由）→ 陈景翀确认（边界由他划）→ 改代码白名单 → 跑 §7 + §8。
- **删字段**：直接删，同步代码。
- **文档与代码冲突**：以代码为准，**同一 commit 里改本文件**；不允许两套说法。
- **谁改**：本线（鸿 · 中台底座）维护；其它会话要改先看 `.hong/next.md` 的「在跑 / 刚派」段。

---

## 10. 变更历史

- `2026-12-02T22:10+08:00` 判定规则**单一来源**：校验规则从 `scripts/hong-view-check.mjs` 搬进 `lib/view.js`
  的 `verifyProjection(operatorId, parsed)`（reason code 由字段 key 派生，`communicationStyle_not_closed` 取代 `style_not_closed`），
  脚本只剩「读文件 + 打印判定 + 退出码」；新增 3 条单测（valid / 全 reason / 未知 operator），脚本 5 个 fixture 行为逐字不变。
  view 单测 18 条，官方门 `dsh-ontology (119 通过)`，合跑 129/129。
- `2026-12-02T12:2x+08:00` 槽位 2 接线：`CardRedact.cardEmptySummary(name, fallback)`（折叠空白、≤8 字、空则回落默认文案）
  + `WidgetState.readOperatorName()`（只读投影 `<dsh-home>/ontology/operator-view.json` 的扁平 `name`，失败关闭不回落）；
  `WidgetState.bindingData` 只在 `summary === PLACEHOLDER` 时拼名字，有真实结果时不动。
  离线验：`test.sh arkts` ✓ 87 文件 / `test.sh local` ✓，覆盖报告 `cardEmptySummary` 调用 5 次；
  **红证**：函数恒返回 fallback → 3 个断言失败，改回恢复。**真机未验**（设备 `[Empty]`）；验收判据见 §8 C2。
- `2026-12-02T12:05+08:00` 白名单**单一来源**：`lib/view.js` 把 `OPERATORS` 改成字段规格（`{predicate, key, shape, max|values}`），
  新增导出 `operatorContract(operatorId)`；`operatorView()` 改为按字段规格循环（不再手写三段），
  自检脚本 import 契约推导判据。**本轮踩到并修掉一次两套口径**：脚本里抄的 `communicationStyle` 与事实谓词 `communication_style`
  不同名，合法投影被判 `unexpected_key`。单测 87/87（view 15 条）。
- `2026-12-02T08:50+08:00` 投影自检脚本：新增 `scripts/hong-view-check.mjs`（§7.7）——把 §3 白名单变成机器判据，
  `0`=PASS / `1`=FAIL（带原因）/ `2`=未验；离线 7 个分支实测通过（含泄漏文件、老快照形状、超长 name）。
  **设备分支未跑**（`[Empty]`），第一次真机跑时必须看到 `设备：<SN>` + `投影：…`。
- `2026-12-02T02:10+08:00` 离线验收复核：新增 §7.6（官方门 + staging 同步 + 写/读路径一致性 + 同类「名字当 id」审计）。
  `assemble-payload --skip-install --skip-pack` → `scripts/test.sh unit` = `dsh-ontology (76 通过)` / `全部通过（通过 15）`。
  真机仍 0 行（设备 `[Empty]`）。
- `2026-12-02T00:10+08:00` 端到端离线单测：新增 `test/view-store.test.mjs`（5 条，真实 store → `operatorViewJson`）；
  **抓到并修掉一个真 bug**——`publicFact.subject` 是实体名「我」而非 "self"，旧过滤会让三个白名单字段静默为空
  （`{"memoryCount":2}` vs 期望带 name/language）。修法：`isSelf()` 优先用 `subject_id`。全包 76/76。
- `2026-12-01T23:05+08:00` 读取端接线：`WidgetState.readMemoryCount()` 改读 `operator-view.json` 的扁平 `memoryCount`，
  失败关闭不回落；`bash scripts/test.sh arkts` 通过（87 个文件）。**真机 0 行**，部署后才算验。
- `2026-12-01T22:05+08:00` 写入端接线：`index.js writeSnapshot()` 写 `<dsh-home>/ontology/operator-view.json`；
  新增 `lib/view.js operatorViewJson()`（序列化形状被单测锁住，14 条）；§6 路径更正为 `dsh-home/ontology/`
  （Kernel `9d10585` 核正）、§7.4 / §8 同步。读取端未动（日程隐私线正在改 `WidgetState.ets`）。
- `2026-12-01T21:05+08:00` 投影函数落地：新增 `lib/view.js`（`operatorView()`，白名单在代码里）+ `test/view.test.mjs`（12 条）；
  §3/§6/§7.4 同步更新。真机 0 行（`hdc list targets` = `[Empty]`），卡片仍未改读投影。
- `2026-12-01T12:10+08:00` v0 初稿。依据：`vocab.js` 23 谓词 / `lib/render.js:131 buildSnapshot` /
  `lib/store.js:95-99 v_live_fact` / `WidgetState.ets:245-261` / `WidgetCard.ets` 7 槽位。
  设备锁屏，未做真机动作；§3 中 `name` / `language` / `communication_style` 为实现提案。
