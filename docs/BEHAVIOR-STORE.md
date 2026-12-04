# BEHAVIOR-STORE.md — 场景历史（端侧时空连续数据）的现状与四个待决项

> 2026-12-04T02:10+08:00 · 鸿 · 中台底座线（`session-231b2bc4`）
> 起因：陈景翀 2026-12-03 20:44「当前的情景场景还有端侧的用户的时空连续的数据是不是太少了 我们也没有存起来」。
> 现状：**已经在存了**（另一条线 `SceneCollector` 落 `<dsh-home>/behavior/events.jsonl`）。
> 本文件只做「量 + 提待决项」，不改别人代码；数字都能用一条命令复跑。

## 1. 怎么量

```bash
node scripts/hong-scene-stats.mjs                 # 从设备拉一份临时副本再量（自动取第一台）
node scripts/hong-scene-stats.mjs --file <path>   # 量本地文件
node scripts/hong-scene-stats.mjs --json          # 机器可读（含 serial）
node scripts/hong-scene-stats.mjs --selftest      # 离线断言（已在 hong-base-check 基线里）
```

## 2. 两次采样（同一台设备，间隔约 2 小时）

| 采样 | 设备时间 | 行数 | 跨度 | 区间中位 | 区间均值 | 最大间隔 | 同毫秒重复 | 同秒重复 | 单行 | 实测估算 |
|---|---|---|---|---|---|---|---|---|---|---|
| S1 | 12-04 00:04 | 89 | 194.4 min | 0.1 min | 2.2 min | 39.6 min | 0 | **26** | ~497 B | ~659 行/天 ≈ 320 KB/天 |
| S2 | 12-04 02:05 | 151 | 313.7 min | 0.55 min | 2.1 min | 39.6 min | 0 | **26** | ~504 B | ~693 行/天 ≈ 341 KB/天 |
| S4 | 12-04 21:00 | 271 | 1396.5 min（23.3h） | 0.9 min | 5.2 min | **130.1 min** | 0 | **26** | ~509 B | ~279 行/天 ≈ **139 KB/天** |
| S5 | 12-05 04:00 | 362 | 1870.4 min（31.2h） | 2.8 min | 5.2 min | 130.1 min | 0 | **26** | ~511 B | ~279 行/天 ≈ **139 KB/天** |

字段覆盖（S5）：`ts/device/battery/network/display/motion/time/app` 各 362 条全有；`location` 337 条，其中**337 条都是无效值（93%）**
（`lat=-999, lon=-999, accuracy=-1`）；motion `still 143 / walking 6 / unknown 2`；network `wifi 134 / available 17`；电量 99–100。

## 3. 四个待决项（按影响排序）

### 3.1 上界（无）——文件只增不减
按 S4 的**整日跨度**（23.3 小时、271 行）实测 ≈ **139 KB/天 ≈ 50 MB/年**（单行 509 B、约 279 行/天）；
早期 S1/S2 只覆盖当晚活跃段，所以估算偏高（320–341 KB/天）——**用跨度 ≥1 天的样本更可信**。现在没有滚动、没有裁剪、没有压缩。
**建议默认值**：按天滚动 `events-YYYYMMDD.jsonl`，保留 **14 天**（≈4.8 MB）或单文件上限 2 MB 先到先滚；旧的 gzip。
验收：脚本的「实测估算」与 `ls -l` 对得上，且 7 天后目录总量不再单调上升。

### 3.2 同秒双写（26 条，S1/S2 相同）
三处采样（S1/S2/S4）「同秒重复」都是 **26**——覆盖 23.3 小时都没新增 → 这 26 条集中在**早期启动段**（12-04 20:44 那次），不是持续双写；
典型形态 `12:44:54.164` 与 `12:44:54.173`（相差 9 ms，同一份场景写了两行）。
**建议**：启动期（onCreate/onWindowStageCreate）只采一次，或按 `(floor(ts/1000), payloadHash)` 去重。
验收：`--selftest` 已有同秒重复断言；真机上再采样后 `同秒重复` 应保持 26 不再涨。

### 3.3 触发点与节拍（描述与实际不符）
中位间隔 **0.9 分钟 ≪ 均值 5.2 分钟**，117 处「大于 2×中位」的大间隔，**最大 130.1 分钟**（整日跨度下才看见的夜间空闲段）——
这是**爆发式写入**，不是注释里写的「5 分钟一采」。爆发点推测是：启动、每次卡片 publish、切前台。
**建议**：把四个触发点写进代码注释与本文档（启动 / publish / 前台切换 / 定时兜底），
或统一成「固定 5 分钟 + 事件即时写并带 `trigger` 字段」——后者更利于下游聚合区分「用户动作」与「时间流逝」。
验收：`hong-scene-stats` 输出里 `trigger` 字段分布 + 中位/均值之比接近 1（固定节拍）或能解释爆发来源。

### 3.4 双流命名（容易读错）
现在有两份：
- `<dsh-home>/behavior/events.jsonl` —— 原始场景快照（**151 行**，`SceneCollector` 线）；
- `<dsh-home>/ontology/behavior/events.jsonl` —— 有类型契约的观测（**1 行** `calendar_day_count`，本线 `observe`）。
两份都叫 `events.jsonl`，跨线排查时极易读错（我自己 12-03 就查错过路径）。
**建议**：改名为 `scene-events.jsonl`（原始快照）与 `observations.jsonl`（类型化观测），或至少在两处文件首行加 `kind` 标记。
验收：全仓库 `grep -rn "behavior/events.jsonl"` 只剩一个写入者、其余引用都带限定名。

### 3.5 位置无效值（126/151）
权限已授予（日历/位置都在运行时申请过），但室内无定位时返回 `lat=-999, lon=-999, accuracy=-1`——
下游若把它当坐标会算出「在未知海域」。**建议**：显式写 `"location": null` 并附 `locationStatus: "unavailable"`。
验收：`--json` 的 `locationInvalid` 降为 0，对应值变成 null。

## 4. 与受限视图的关系

场景快照里含 `location`（即使无效）、`app.foreground`、电量等——这些**没有进受限视图白名单**，
所以卡片现在用的是另算的「场景摘要」（`widget/state.json` 的 `summaryKind:"scene"`），不是原始快照。
**边界**：若哪天要在卡片/负一屏展示位置或应用使用，必须先改 §3 白名单（R4 边界），不能直接把 scene 字段塞进运营位。

## 5. 复跑记录

- 2026-12-03T00:04 首测（S1）· `.hong/evidence/device-20261203/scene-stats-s1.txt`
- 2026-12-04T02:05 二测（S2）· 命令输出见 `.hong/evidence/device-20261203/scene-stats-s2.txt`
- 2026-12-04T21:00 四测（S4，整日跨度）· `.hong/evidence/device-20261204/scene-stats-s4.txt`（三测 S3 由另一条线在 12:33 做过，数字未抄录）
