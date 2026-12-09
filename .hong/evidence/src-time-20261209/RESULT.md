# srcTime 本轮结果（2026-12-09 21:15 · 鸿 · 自我构建槽）

> 动机：19:5x 行为流审计 `RESULT.md`「下一步」第 1 条（**最小修复**）——观测行只有记录时刻 `ts`，
> 没有源快照时刻 → A 段 60 条「假 0」永远无法事后自证。本轮把它落进契约，**不改派生层、不新增量纲**。
> 边界：**未部署**（本轮不碰部署/设备写入，等部署窗口）；`docs/` 未改（本槽红 line，docs 待补见下）。

## 改了哪几处（源码 2 文件 + 测试 2 文件）

| 文件 | 改动 |
|---|---|
| `host/.../@ohos/dsh-ontology/lib/observe.js` | ① `normalizeObservation` 接受并**校验** `srcTime`（可解析 ISO，否则整条作废）；② `rejectionOf` 新增 `bad_src_time`；③ `stampedDay` → `stampedSource`，同时返回写端 stamp 的**日**与**时刻**；④ `parseDeviceStateCalendar` 的观测带 `srcTime`（有 `- 时间：HH:mm` 才写，**不硬编造**） |
| `host/.../@ohos/dsh-ontology/index.js` | ① `observeEvent` 的 raw 带 `srcTime`；② `runSampling` 的 record 回调**转发** `srcTime`（原来只转发 kind/value/ref/ts，会把 parser 刚解析出的源时刻丢掉） |
| `test/observe.test.mjs` | +3：srcTime 保留/非法拒绝；parser 带源时刻且 `ts`（记录）≠ `srcTime`（源） |
| `test/sampler.test.mjs` | +2：采样观测把源时刻带到 recorder；**同日但几小时前的快照**被记录且带 srcTime（B 段残余形态变成自描述） |

## 红 → 绿（可复跑）

```bash
cd host/profile-ohos/profiles/ohos/node_modules/@ohos/dsh-ontology
node --test test/observe.test.mjs test/sampler.test.mjs
```

- **红**（实现前，`red.txt`）：`✖ srcTime is preserved…` / `✖ parseDeviceStateCalendar carries…` /
  `✖ the sampled observation carries…` / `✖ a same-day but hours-old snapshot…`，exit 1。
- **绿**（实现后，`green.txt`）：`ℹ tests 43 / pass 43 / fail 0`。
- 全包：`package-all.txt` → `ℹ tests 163 / pass 163 / fail 0`。
- 官方门（staging 已同步）：`unit-gate.txt` → `dsh-ontology (163 通过)` / `全部通过（通过 15）`。
- 离线基线：`base-check.txt` → `底座离线验收：全部通过（36 项）`。

## 端到端模拟（`sim.mjs` → `sim-output.txt`）

用真实 `DEVICE-STATE.md` 形状跑完整链路（parser → index.js 字段转发 → `normalizeObservation`）：

```
同一天采样: {"v":1,"kind":"calendar_day_count","value":0,"ref":"calendar:2026-12-09","source":"system",
            "status":"proposed","ts":"2026-12-09T13:30:00.000Z","srcTime":"2026-12-09T11:23:00.000Z"}
跨午夜采样: {"reason":"stale_source"}
只有日期的 stamp: {…,"ts":"2026-12-09T13:30:00.000Z"}   ← 不硬编 srcTime
```

读法：`ts` = 本地 21:30 记录，`srcTime` = 源快照 19:23 写的 —— **同一行两个时刻，事后能算 stale 2h7m**。
跨午夜（12-10 00:05 采 12-09 19:23 的快照）仍 `stale_source` fail-closed —— 与 12-10 00:5x 槽要验的 §4③ 判据一致。

## 未做 / 未验（诚实）

1. **未部署**：设备上现有 199 行**仍是旧形状**（无 `srcTime`）；部署后**新行**才带。不许写成「srcTime 已生效」。
2. **docs 未改**（本槽红线）：`docs/BASE-SIGNALS.md` §3 事件形状示例、§5.3 reason 词表、
   `docs/BASE-STATUS.md` §1/§5 的计数同步，留给 docs 槽。
3. **场景流同秒双写未做**（`SceneCollector.ets` 属别人 WIP，另案）。
4. `stamp` 只有日期没有时分时不写 `srcTime`（不猜写端时刻）。
