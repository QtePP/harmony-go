# BASE-STATUS.md — 鸿·中台底座：现在有什么、证据、还缺什么

> 2026-12-11T13:5x+08:00 · 状态页（不是新机制）· **交付入口见 [BASE-DELIVERY.md](BASE-DELIVERY.md)**（三段交付 + 三条命令 + 明确没做的）· 维护：鸿 · 中台底座线（定时槽 `schedule-4c9f4a3c`；本页 12-03 首建，12-09 三回：18:55 真机回写 / 20:55 信息量口径 / 21:55 `srcTime` 回写；12-10 四回：02:5x `srcTime` 已部署回写 / 08:5x §3.5 卡面验收仪器回写 / 13:5x §0/§1 计数刷新；12-11 一回：13:5x §0/§1 计数刷新（281 行 / 37 条 `srcTime`））
> **所有「有」都附可复跑的证据；离线绿 ≠ 真机验**——这一页把两者分开写，别把单测当验收。12-09 回写规则：每个 ✅ 都附真机取证文件或一条命令；没有证据的仍留 ❌/「未验」。
> 一条命令复核离线状态：`bash scripts/hong-base-check.sh`（当前 **36 项** / 约 5s，12-09 21:52 复核全绿）。

## 0. 一句话

陈景翀 2026-12-01 定的五层里，**受限视图、行为事件流、第一个业务工具、A2UI 生成侧**离线都有代码 + 单测。
**真机验收（最近复核 2026-12-11 13:5x）**：设备在线（`<serial>`，App pid 15776）——**受限视图（12-03 三档；12-09 21:52 复核 PASS）/ 行为流（12-04 起，现 281 行；行数 ≠ 信息量，值熵≈0 见 §1 该行；源时间戳 `srcTime` 已部署（12-10 00:5x），真机新行 `srcTime ≠ ts` 已验证）/ `calendar_today` 真调用（12-09 13:53）都已真机 PASS**；**A2UI 只有生成侧落盘 + 绑定可解析**（无渲染器/消费者/catalog）；**ontology 仍只有 2 条 fact**（13:52 投影 `memoryCount=2` / 13:57 snapshot `counts.facts=2` 复核）。
运营位呈现（FormKit 卡片）不在这条线（卡片线维护，卡片历史 5 件真机 PASS；本线投影已被卡片消费并真机验过）。**支付/钱包只设计不接（红线）。**

## 1. 分层状态

| 层（架构原话） | 代码在哪 | 离线证据（当前） | 真机 | 缺口 |
|---|---|---|---|---|
| 统一底座：一份隐私数据 | `ontology.db` + `auto-capture` 抽取 + `ontology` 工具写入 | 端侧 ontology 全包 **163** 条通过（官方门，12-09 21:5x 复核） | **✅ 2 条 fact（2026-12-09 21:52 备份复验 `v_live_fact`）**：`name\|陈景翀`（11-29）、`allergy\|花生`（12-02）；「约 1 条」是 11-30 旧备份的过期数 | **事实增长**：真瓶颈=真人输入（12-08 23:35 审计，不是抽取器） |
| 统一底座：时空连续行为特征 | `lib/observe.js`（契约）+ `lib/sampler.js`（采样决策）+ `lib/scene-observe.js`（场景快照→有界观测） | observe **27** / sampler **16** / scene-observe **6**（+ kind 白名单扩到**5**，`scene_state`） | **✅ 真机（2026-12-04 22:35 首行；2026-12-11 13:5x 复核仍在跑）**：观测流 **281 行**（`calendar_day_count` 146 桶 / `scene_state` 135 桶；13:5x 只读复核）、**同 kind 同小时重复 0**；**⚠️ 行数 ≠ 信息量（12-09 21:5x 审计复跑，见 [BASE-SIGNALS.md](BASE-SIGNALS.md) §5 第 6 条）**：`calendar_day_count` 106 条**全 0（值熵 0.000 bit）**、`scene_state` 94/95 `still/on`（0.084 bit）（12-09 审计快照；此后已见 2 条 `value=1`（12-10）、1 条 `walking`（12-05），非永久全 0）；**A 段 60 条无源时间戳不可自证**（另 244 行无 `srcTime`；37 行带 `srcTime`（12-09 21:26 起），可自证）、**12 条跨日假 0**（`ref=calendar:2026-12-09` 但值来自 12-08 00:00 的 stale 文件）、场景流 1946 行 98.8% still / 95.7% 前台 / `location` 1921/1921 占位（余 25 行为 12-03 旧格式无该字段） = **旧平板常开，不能外推为用户行为**；**跨日 ✅**（12-05 00:05/01:05 两拍 ref 切到 `calendar:2026-12-05`，12-07→12-08 再验）；**reason 区分「跳过/失败」**（20:35 跳过被记 record_failed → 已拆 record_skipped；12-05 21:34 真机见到 `record_skipped` 首样本）；**长稳：12-05 18:00→12-06 07:00 连续 14 小时桶两种 kind 全有、0 重复**；12-09 已上**留迟补洞**（`sceneBacklog`，`last-backlog.json` 健康 no-op，`hong-behavior-gaps` 缺口 0 桶）；**节拍依赖 turn，turn 依赖 App 页面在前台（12-07 04:00 动手证实：拉前台 23 秒恢复采样）**：07–12 点无 turn → 0 新行（App 活着、scene 写到 10:31、card push 每 ~2h）；类型化观测流 `ontology/behavior/events.jsonl` 两种 kind 自 12-04 就有（首行场景 = `{"value":"still/on","ref":"scene:2026-12-04T14:35:15.765Z"}`）；两个 `last-sample` 现均 `recorded:true`（13:21 拍；22:04 同管线曾是 `no_file`＝我路径写错，仪器如实报） | **源时间戳（`srcTime`）已部署 ✅（12-10 00:5x）**：真机新行 `ts ≠ srcTime`（01:32 首验差 30m24s、02:50 复核差 26m24s、13:5x 复核 37 行带 `srcTime`）；设备 281 行中 244 行仍无此字段；场景流同秒双写 183 次未去重（2026-12-09 审计）；聚合/派生未做；「上次采样说 recorded 但 events 没写」的诚实性 bug **修了两次**：第一次守卫只判 `ok`，漏掉 `{ok:true,recorded:false}` 的跳过；现由 `recordViaObserver` 硬判「ok 且 recorded」，8 条单测，已上设备；2026-12-04 08:02:38 首次见到 events 与 last-sample 一致。**场景历史已实测**（`node scripts/hong-scene-stats.mjs`，两次采样；提案见 [BEHAVIOR-STORE.md](BEHAVIOR-STORE.md)）：89 行/194 分钟、**同秒重复 26 条**、中位间隔 6 秒 ≪ 均值 2.2 分钟（爆发式写入）、约 659 行/天≈320 KB/天且**无上界**、`location` 64/89 无效（权限未授予） |
| 受限视图 | `lib/view.js`（`operatorView` / `operatorContract` / `verifyProjection`） | view **18** / view-store **5**；`hong-view-check` 三码（0/1/2）自测通过 | **✅ 三档（2026-12-03 23:00 真机）**：投影落盘 + `hong-view-check` **PASS**；`[ontology] ready facts=2`；卡面非白名单（`花生/过敏/allergy/王芳/relation/中文/简洁`）**全 0 命中**；**2026-12-09 18:52 / 2026-12-10 13:53 / 2026-12-11 13:52 三次复核**：投影 `{memoryCount:2, name:陈景翀}` + surface 两份同刻（差 0s），`hong-view-check` PASS/exit 0 | 失败关闭反例（删投影→卡片掉 0）仍未做——**提议见 [FAIL-CLOSED-PROBE.md](FAIL-CLOSED-PROBE.md)**（App 诊断页「模拟投影缺失」开关）；卡面验收已脚本化：`node scripts/hong-card-check.mjs --no-nav`（单页 OCR；未验 exit 2 ≠ 卡片没了） |
| 工具注册 | `dsh-tool-system` 注册 `calendar_today`（`index.js:337`），纯逻辑 `lib/calendar.js` | calendar **12**（含 bridge 映射：权限拒绝→第三态、其他错误 rethrow） | **✅ 真调用（2026-12-09 13:53，当前载荷）**：云端 `deepseek-official/deepseek-flash` 发 `tool/call calendar_today {}` → `{"count":0}`；界面「已完成·2 步」+ 回答 `0`；`context-ledger` `n:1` 对上；**12-04 11:21 / 12-08 18:00 也真调过**；`boot-report tools(40)`。**关权限反例 ❌ 未验**（`READ_CALENDAR` 当前 GRANTED；设备 shell 无撤销手段，需人在设置里关或 App 调试开关） | 关权限反例（`unreadable:true`） |
| A2UI（生成可直接渲染） | `lib/a2ui.js`（v1.0 信封 + `validateMessage`）；`lib/surface.js`（`surfaceFromView` 消费受限视图） | a2ui **11** / surface **9**（含 store→投影→surface 全链路 2 条）；**下发产物真机 ✅**：`ontology/surface.json` 586 B 落盘，`hong-view-check` 两份都 PASS；**一致性 ✅**：`hong-view-check` 比对两份 mtime（12:00 / 13:53 / 12-11 13:52 三次差 0s，>2s 判部分写入）；**可渲染性 ✅**：`hong-surface-render` 真机解析出 `Text#memoryCount { text=2 } / Text#name { text="陈景翀" }`（0 个解析不了的绑定） | **✅ 生成侧（12-03）** | **无渲染器、无消费者、无 catalog**——生成侧可解析 ≠ 卡片会渲染，「已接通」仍是假话 |
| 运营位（FormKit 卡片） | 不在这条线；卡片读 `operator-view.json`（`WidgetState.ets:267`，失败关闭不回落） | arkts 88 文件通过（编译级） | 卡片历史 5 件真机 PASS；**本线新读数已验**：2026-12-03 23:00 卡面三档 PASS（投影 `{memoryCount:2,name:陈景翀}` 被卡片消费、卡面「记住 2 件事」、非白名单 0 命中）；12-06 起 `hong-card-check --no-nav` 两次截图 OCR PASS（内容更新于 20:32→21:31 在走）；**12-04 起确认 `dumpLayout` 看不到卡片文字，卡面验收以 OCR 为准** | 失败关闭反例（删投影→卡片掉 0）未验（同受限视图行） |

**两端接线坐标（可复核）**：写端 `index.js:183` `writeAtomic(join(dataDir,"operator-view.json"), operatorViewJson(...))`；
读端 `WidgetState.ets:267` 读同一路径的扁平 `memoryCount`/`name`。路径一致性由 Kernel `9d10585` 核正过：`dataDir = <dsh-home>/ontology`。

## 2. 离线「绿」能证明什么、不能证明什么

- **能证明**：契约在代码里不可配置（白名单/枚举/kind 表）；字段名与真实数据形状对齐（`view-store` 抓过一次「名字当 id」）；
  失败方向是关闭的（投影缺失 → 卡片 0，不回落全量快照）；协议消息能自校验；**接线真的写了**（6 条 grep）。
- **不能证明**：设备上文件真的落盘、权限拒绝真的走到第三态、卡片上真的没有非白名单字段、
  `calendar_today` 的 `callBridge` 真的通、采样真的每小时只跑一次。**这些只有真机日志能证明。**（12-03/12-09 已用真机日志关掉前四项；「每小时只跑一次」不是事实——实际是 turn 驱动，见上表）

> **路径纠错（2026-12-03 19:05）**：行为的两个目录不是一个东西——
> 我的采样/事件流在 `<dsh-home>/ontology/behavior/`（`dataDir=ontology`），
> 另一条线的 `SceneCollector` 写的是 `<dsh-home>/behavior/scene.json`。
> 12:10 那次「behavior 未生成」是**我查错路径**（少了一层 `ontology/`），不是采样没跑；已改。

## 3. 设备在线时的验收顺序（原「设备回来第一步」；12-03 起设备多次在线，2026-12-09 18:51 仍在线）

> **观测不推进时（2026-12-07 加，2026-12-08 升级配方）**：先 `aa start -a EntryAbility -b com.qtepp.harmonygo`，等 30–40 秒；
> 一次 aa start ≈ 一拍（advisory 前台专属，后台时 interval 不跑）。**若 40 秒后仍无新 turn**（页面已在前台、定时器已死），
> 再加一步：`aa force-stop com.qtepp.harmonygo` → `aa start …` —— 新进程的 `onPageShow` 才会重排定时器。
> `hong-device-status` 已内置停滞提示。

> **第 0 步（2026-12-05 加）**：先跑 `node scripts/hong-device-status.mjs` —— 一条命令给出
> 设备是否在线/锁屏、App 是否在跑、最近 turn 多久前、今天观测了几个小时桶、两个 `last-sample` 的 reason、
> 卡片注册与最后推送。**别再用五六条手工命令拼状态**（2026-12-05 我就把「锁屏没人用」读成过「App 停了」）。

> **前置（2026-12-03 13:05 补，历史；12-09 现状：设备跑的是 12-2x 部署的当前载荷）**：当时设备上跑的还是 11-28 19:14 的旧 payload（`dsh-payload.zip`）。
> 12-01 以来这条线在两个包里改了 **17 个文件**、新增 6 个（`view/observe/sampler/a2ui/surface/a2ui-render`），
> 不重打 payload 就**无法**验任何新代码。任务硬约束写着「不动 dsh-payload.zip」——
> 现成的安全做法：`bash scripts/hong-deploy-test.sh <serial>`：部署前备份 zip + 记录 sha256，
> 部署后**无条件还原**原 zip（脚本退出时复核），仓库发布产物逐字节不变。
> 另外：hdc shell 是 uid 2000、无 su，**写不进 App 沙箱**（已验证 `touch` 被 Permission denied）——
> 所以「把 lib 文件 push 进设备」这条路不存在，只有重打 zip 一条路。
> **2026-12-03 20:00 实测踩过的回退陷阱（21:33 已由另一条线加闸兜底）**：`hong-deploy-test.sh` 退出会把 zip 还原成旧版，
> 于是任何人再跑 `scripts/deploy.sh` 会把设备刷回旧 payload（19:21、20:21 各发生一次：tools 40→39、`calendar_today` 消失、
> `runSampling` 0 命中）。**`deploy.sh` 现在有载荷新鲜度闸**（commit `0739500`）：把 zip 解出来与 `host/` 源码逐字节比，
> 旧载荷直接拒绝装配并提示跑本脚本；自查 `bash scripts/deploy.sh --check-payload`（当前 exit 1 = 仓库 zip 是旧的，符合预期）。

```bash
cd /Users/apple/dshharmony
# 1) 投影：0 才算对（1=违反白名单；2=未验/文件没落盘）
node scripts/hong-view-check.mjs
# 2) 拉 db 复核 fact 数 + 证据
node scripts/hong-backup.mjs   # 多设备时自动选装了 App 的那台（2026-12-06 修）
# 3) staging 同步 → arkts 门 → 部署
node scripts/assemble-payload.mjs --skip-install --skip-pack && bash scripts/test.sh arkts
bash scripts/deploy.sh <serial>
# 4) 卡面：截图 OCR 判「找到且非白名单 0 命中」（dumpLayout 看不到卡片文字，别再用它）
node scripts/hong-card-check.mjs --no-nav      # PASS=0 / 有泄漏=1 / 未找到=2
```
然后必须验的三个「第三态」：① 删掉 `operator-view.json` → 卡片「记住」掉 0（失败关闭）；
② 关日历权限 → `calendar.today` 返回 `unreadable:true` 而**不是** `count:0`；
③ 看 `behavior/last-sample.json` 的 `reason` 能区分「采样没跑」（`no_file`）与「跑了没数据」（`recorded:true`）。

- **runbook 要按原文回放，别假设它还能跑**（2026-12-06 02:0x 抓到真 bug）：`node scripts/hong-backup.mjs`
  第一次回放 **备份 0/5**（`summary.md ENOENT`）——它还在按「`hdc list targets` 第一台」选设备，
  取到没装 App 的 HOP-AL10 新手机，5 个文件全 recv 失败。修成 `resolveDevice()` 后重放 **5/5**，
  备份 db 里 `v_live_fact = allergy|花生 / name|陈景翀` 与设备一致。证据 `.hong/evidence/device-20261206-runbook-replay.txt`。

## 3.4 设备操作约束（2026-12-05 实测，别把它当故障）

- **锁屏时无法远程拉起 App**：`hhdc shell "aa start -a EntryAbility -b com.qtepp.harmonygo"` 报
  `Error Code:10106102 … The device screen is locked during the application launch, unlock screen failed`
  （开发者模式下也不自动解锁）。所以「锁屏 + App 未跑」时采样/推送停止是**预期**，只能等用户解锁。
- **卡面验收脚本会 `aa force-stop` App**：跑完若设备已锁屏，可能拉不起来——验收前先看 `hong-device-status`，
  别在锁屏时跑 `--force-stop` 路径（`--no-nav` 同样会 force-stop）。
- **锁屏时别硬试 `aa start`**：会稳定报 `10106102`（见上）；`hong-device-status` 会先打印「锁屏：是」，
  此时只记录、等解锁——解锁后一次 `aa start` 即可补一拍（2026-12-07 多次验证）。
- **一条命令看状态**：`node scripts/hong-device-status.mjs`（在线/锁屏/**屏幕状态 DIM-AWAKE-SLEEP**/App pid/最近 turn/观测桶/last-sample/卡片 push；
  屏幕状态是 2026-12-08 06:1x 加的协变量：判断「采样为什么停/为什么连续」时先看它是否与停止时刻对齐；
  加 `--hours` 看**今日小时覆盖**「已覆盖 7/24 → [4,6,7,8,9,12,13]」，2026-12-07 加），
  已并入 `bash scripts/hong-base-check.sh` 的「3c. 设备快照（只报告，不计入通过项）」。
- **多台设备同时连着时，选「装了 HarmonyGo 的那台」**（2026-12-05 18:0x 实测）：`hdc list targets` 同时列出
  一台 HOP-AL10 新手机（**没装** App）和旧平板 MLR-AL00（装着 App）；
  各脚本原来取「第一台」→ `hong-device-status` 报「无 forms.json / 观测流 0 行 / App 未在跑」，
  看上去像数据全丢，其实是看错机器。现在统一走 `scripts/lib/hong-device.mjs` 的 `resolveDevice()`
  （`HONG_DEVICE`/`HONG_SERIAL` 显式指定优先 → 否则选装了 App 的第一台 → 都没有才退回第一台并标 `hasApp:false`）。
- **卡面「找不到」的第一真因是屏幕状态**（5aa304e，另一条线定位）：设备 SLEEP/锁屏时 launcher **不渲染**卡片，
  FormMgr 里两张卡都是 `INVISIBLE/RECYCLED`、`hasFormVisible=0`。所以卡面验收要**先唤醒**（`--wake`，验完自动熄屏）。
- **但 `INVISIBLE` 不能当「卡片没了」的证据**（2026-12-05 19:05 复核）：`hidumper -s FormMgr -a -r` 里
  **所有 App 的 form**（WeLink / atomicservice / himovie …）都是 `formVisibility [ INVISIBLE ]`——
  这是「当前页未渲染」的常态。能读到的只有 `formLocation`（我们的两张卡 = DESKTOP 与 NEGATIVE_SCREEN）。
  所以「7 条路径 + AWAKE 仍找不到」只能判**未验**，可能在他第 5 页以后/文件夹里，别盲翻。

### 3.4.1 设备选择残留（2026-12-06 04:0x 审计）

已改走 `scripts/lib/hong-device.mjs`：`hong-device-status / hong-card-check / hong-view-check / hong-scene-stats / hong-backup`。
**仍是「取第一台」的脚本（不是本线文件，只记不代改）**：

| 文件:行 | 现状 | 建议 |
|---|---|---|
| `scripts/acceptance.mjs:517` | `opt('--serial') ?? devices[0]` | `resolveDevice()?.serial` |
| `scripts/measure-payload.mjs:173` | `targets.split(/
?
/)[0]` | 同上 |
| `scripts/scene-replay.mjs:26` | **写死** `DEFAULT_DEVICE = '<serial>'` | 删写死，用 `resolveDevice()` |
| `scripts/scene-replay.mjs:44` | `targets.includes(device)` 子串匹配 | 精确集合包含 |

影响：多设备时（新手机没装 App + 旧平板装着）会选到空机器——`hong-backup` 就这样「备份 0/5」过（2026-12-06 02:0x，已修）。

## 3.5 卡面验收的正确姿势（2026-12-04 18:3x 真机纠正；12-10 仪器两处修复）

- **`uitest dumpLayout` 看不到 FormKit 卡片里的文字**：18:0x 同一刻，截图 OCR 明确有
  「记住2件事 / 内容更新于 18:01 /「你记得我什么？」」，而 dumpLayout 的文本节点只有 13 个（全是桌面图标）。
  所以「dumpLayout grep 非白名单字段」对卡片**不可靠**；卡面验收以 **截图 + OCR** 为准。
- **OCR 标记必须容忍形变**（2026-12-04 19:0x 又踩一次）：OCR 会把 `记住 2 件事` 读成 `记住2件事`、把冒号读成全角
  `内容更新于：19:00`；标记不宽容就会「明明读到了却判没找到」。现用 `/记住\s*\d+\s*件?事?/`、`/更新于\s*[：:]?…/`。
- **验收不该改变用户设备状态**（2026-12-05 20:1x 改）：`--no-nav` 现在**只在 App 窗口真在前台时**才 force-stop；
  App 不在前台就跳过；若我们杀过且它原本在跑，收尾自动 `aa start` 还回去（真机验过 pid 3920→4245）；
  App 本来没跑时不会替你打开。
- 命令：`node scripts/hong-card-check.mjs --no-nav` —— **什么都不动**：不 force-stop、不按 Home、不翻页，只截当前屏
  （2026-12-06 21:0x 修正：之前 `--no-nav` 也会先 force-stop + Home，**把用户停着的那一屏翻走**，于是永远「找不到」；
  同刻另一条线的 `real-device-verify` PASS 反证了卡片一直在渲染）。
  真机 **两次连续 PASS**（证据 `.hong/evidence/device-20261206-card-pass-{21,22}.txt`）：
  21:0x → 「记住2件事 / 内容更新于 20:32 / 过去1小时：一直待着，」；22:0x（DIM）→「记住2件事 /「你记得我什么？」/ 内容更新于 21:31」；
  两次都 **PASS 非白名单 0 命中**（exit 0）。**内容更新于时间在走**（20:32 → 21:31），说明卡片在实时更新、不是静态残留。
  App 窗口在前台时脚本会提示「OCR 可能混入 App 内容」——**并且直接判「未验」（2026-12-07 20:0x 修）**：
  之前 OCR 兜底分支没传 `appForeground`，把 App 聊天内容（「你记得我什么？hi」里的 花生/过敏）当成卡面泄漏，
  报了个**假 FAIL exit 1**。现在 `screenUsable()` 判定污染即「未验 exit 2」，不再判泄漏（selftest 29→31）。
  找不到再用 `node scripts/hong-card-check.mjs --force-stop`（7 条路径 + 每条失败后 OCR 重试）。
  判定：**找到且非白名单 0 命中 = PASS；找不到 = 未验 exit 2**（注册表 forms=2 说明卡片还注册着）。
- **仪器两处修复（2026-12-10 04:5x 真机；`--force-stop` 7 条路径首次 PASS）**：修的是**验收仪器**，不是卡片——
  ① `Home` 必须用**字面量** `uitest uiInput keyEvent Home`：受控实验证明 `keyEvent 3` 在本机**不是 Home**
  （App 前台按 3 仍停在 App、只把屏 DIM→AWAKE；按 Home 才回 `com.ohos.sceneboard`、再 `aa start` 还原且 pid 不变），
  旧写法让 Home 路径等于**没按键**；② 「App 是否在前台」探针改成**只看根窗口第一个 bundleName**：
  旧口径 `grep -c 'com.qtepp.harmonygo'` 会命中桌面卡片节点 id `CardsView_CardFrame_com.qtepp.harmonygo_<uuid>`，
  卡片只要在可见页，桌面就被误判成「App 在前台」→ `report()` 一律 contaminated → 7 条路径即使找到卡片也永远
  「未验 exit 2」（force-stop 之后还沿用了杀之前的值）。修后真机 `--force-stop` **exit 0 PASS**
  （非白名单 0 命中；卡面「记住 2件事 / 内容更新于 04:54」），`--selftest` **36 项**（+5 回归：Home 字面量 /
  无 `keyEvent 3` / swipe 计数 / 两条前台探针）；证据 `.hong/evidence/keyevent-home-20261210/`。
  **未执行的分支**：7 条路径的翻页分支——卡片在首页，path「原地」即命中，Home/负一屏分支本轮没跑。
- 采样样本的造法：重启 App → 常有一轮 advisory turn → pre-step 触发采样；
  `last-sample.reason` 与 `events.jsonl` 新增行必须一致（见 `docs/BASE-SIGNALS.md` §5.3）。

- **投影/快照/摘要同刻写入（2026-12-05 08:05 核验）**：设备上三文件 mtime 完全一致（都 06:00）、无 `.tmp` 残留、
  `node.log` 无 `snapshot failed` → `writeSnapshot()` 一次写三件且都成功（不是「快照新、投影旧」）。
  **读 mtime 别用截断输出**：我用 `ls -l | cut -c1-60` 把 06:00 读成 04:02，差点报假 bug（v14）。

## 4. 这条线的提交索引（倒序，12-01 起）

`f1cb053` 工具层真机复核（`calendar_today` 真调用）· `ade1853` 部署后 §4② PASS + 底座批次入库 · `c6b516b` 部署窗口执行 · `1d914ed` 屏幕状态协变量补记 · `6ab0af6` 跨日 12-07→12-08 再验 ·
`2780bf2` 采样静默可查文档补正 · `0cbe4d0` last-sample.json · `8b8ce75` A2UI 生成侧 ·
`81189cb` 离线验收一条命令 · `d1cea14` bridge 映射可测 · `8b4a13b` 判定规则单一来源 ·
`4c18a67` 采样决策可测 · `fdeeea6` 采样接线 · `90bf696` observe 入口 · `8ee6335` calendar.today ·
`f60ce53` A2UI 信封 · `6ea8369` 投影自检脚本 · `4abc5e4` 观测契约 · `570b9f2` 白名单单一来源（含卡片槽位 2 `8679c07`）

## 5. 未做 / 等谁

| 事项 | 状态 | 等谁 |
|---|---|---|
| 渲染器 + 第一版 catalog | 未做 | 先定「谁来渲染」（FormKit 卡片仍走 ArkTS，不走 A2UI） |
| 行为事件 → 受限视图派生 | 未做 | 白名单变更是**边界**（R4），先提案再实施 |
| 行为流**源时间戳（`srcTime`）** | **✅ 已部署（12-10 00:5x）→ 真机新行 `srcTime ≠ ts` 已验**（01:32 首验证 30m24s / 02:50 复核 26m24s；13:5x 复核 **37 行带 `srcTime` / 244 行无**、`stale_source` 0；证据 `.hong/evidence/src-time-deploy-20261210/`、`.hong/evidence/base-status-count-refresh-20261210/`、`.hong/evidence/device-status-20261211-1350/`） | 已收口；跨午夜 `stale_source`「应然」分支仍未再真机触发（写端健康 = 没发生，不是修好；离线证据 `src-time-20261209/sim-output.txt`） |
| 场景流**同秒双写去重** | 未做（`SceneCollector.ets` 是别人 WIP，183 次 <60s 仍在） | WIP 主人；换真机（新手机 `<serial>`）是行为线前置 |
| **自由文本旁路（summary）** | 真机已证实：健康事实经 `summary` 上桌面（`RESTRICTED-VIEW.md` §5.5） | 方案 A 推荐；产品取舍 + 卡片线实施，等陈景翀 |
| 失败关闭反例（删投影→卡片掉 0） | 未做 | App 侧「模拟投影缺失」调试开关（[FAIL-CLOSED-PROBE.md](FAIL-CLOSED-PROBE.md)） |
| 关权限反例（`calendar_today` → `unreadable:true`） | 未做 | 人在设置里关一次日历权限，或 App 调试开关 |
| 部署后跨午夜刷新判据（§4③） | **✅ 已验（12-10 00:5x，3/3 PASS）**：`- 时间：`=12-10 00:03 / 首桶 `ref=calendar:2026-12-10` / 全流 `stale_source`=0（证据 `.hong/evidence/src-time-deploy-20261210/RESULT.md` §1） | —（已收口） |
| `EntryAbility.ets` 2 行刷新接线入库 | 半截（设备已跑完整版） | WIP 主人入库时一起带（12:50 收口已记） |
| `communication_style=简洁` 补录 | 未做 | 陈景翀一句话 |

> 本页不是承诺清单：只写「有证据的」和「明确没有的」。新增一条之前，先问它能不能被一条命令复核。
