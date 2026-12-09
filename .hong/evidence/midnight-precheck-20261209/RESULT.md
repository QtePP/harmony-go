# 证据 · 2026-12-09 22:50 槽 · §4③ 跨午夜判据前置复核（部署版字节离线时序模拟 + 夜间监视）

> 槽：`schedule-4c9f4a3c`（鸿·中台底座 22:50）· 设备 `<serial>`（MLR-AL00 · API26 · 在线/未锁屏/DIM · pid 1276）
> 采样时刻：2026-12-09 22:53–23:00 +08:00
> 目的：**在 12-10 00:5x 跨午夜验收之前**，把「§4③ 判据会怎么判」用设备上正在跑的字节先证明一遍，
> 并把唯一只能靠时间证明的部分（跨日刷新有没有发生）交给监视器抓证据。**本槽不部署、不写设备文件、不改代码。**

## 1. §4③ 判据拆成两半

`.hong/evidence/deploy-window-20261209/RESULT.md §4③`：
> 00:00 后 ≤35 分钟 `- 时间：`=12-10，首个桶 `ref=calendar:2026-12-10`；不允许连续 2 桶 `stale_source`。

| 半边 | 由谁产生 | 现在能不能离线证 |
|---|---|---|
| ① `- 时间：` = 12-10 | `EntryAbility.collectSceneQuietly`（5 分钟 interval）→ `NodeHost.refreshDeviceStateIfStale` → `common/DeviceStateRefresh.ets` 纯判据（跨日 `stale_day` 立即刷） | **部分**：判据有 host 侧单测（`entry/src/test/DeviceStateRefresh.test.ets` 7 例含「跨午夜必刷」）；同一天的刷新链今晚实测到 22:23→22:53。**跨日这一跳只能今晚 00:03 那拍验。** |
| ② 首个桶 `ref=calendar:2026-12-10` | turn（`runSampling`）→ `lib/sampler.js sampleDeviceState` → `lib/observe.js parseDeviceStateCalendar` | **能**：这两个文件是纯函数 + 注入边，我把设备上的字节拉下来离线跑（§3）。 |

## 2. 部署版字节同一性（先证明「我模拟的就是设备在跑的」）

设备路径：`/data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files/dsh-home/profiles/ohos/node_modules/@ohos/dsh-ontology/`
设备侧 `hdc shell sha256sum` 与本地 `file recv` 副本逐字节一致（全表 `SHA256.txt`，摘要）：

| 文件 | sha256（设备=本地） |
|---|---|
| `lib/observe.js` | `e1cedfa7718e455be94c34bf20d04797dc572d1c5460094ee4633ddd06446bc5` |
| `lib/sampler.js` | `8fac8865a0dcc982f0d8c8098e2a5ff46b70b16d2e696fe10058e133b37db7eb` |
| `lib/scene-observe.js` | `d376c1ad8ff1eb75ccec108f8248ad894f11e7fb6ff6e8c96440aa2837ac7946` |
| `index.js` | `451bb0f4cf20de28b98028514435c85b722e1d9c749d58027af092c410fca6cd` |

> 与仓库工作区的差异是**应然**：工作区 `lib/observe.js` 已带 21:15 的 `srcTime` 改动（未部署），
> 设备上仍是 12-19 部署版。`sampler.js` 两边同 sha（那处没改）。

## 3. 离线时序模拟（`sim.mjs`，import 的就是 §2 的 deployed/ 副本）

命令：`cd .hong/evidence/midnight-precheck-20261209 && node sim.mjs`
原始输出 `sim-output.txt`，**7/7 断言通过，exit 0**。

| 场景 | 输入 | 结果 |
|---|---|---|
| A 今晚 22:49 | now=12-09 22:49:39，源快照 22:23 | `recorded` → `ref=calendar:2026-12-09`（与设备 22:19 那行同形） |
| B 今晚 23:19 | now=12-09 23:19:39，源快照 22:53 | `recorded` → `ref=calendar:2026-12-09` |
| **C 跨午夜·刷新成功** | now=**12-10 00:19:39**，源快照 **12-10 00:03** | `recorded` → **`ref=calendar:2026-12-10`**、`value=0` ✅ §4③ 判据②会 PASS |
| **D 跨午夜·刷新未发生** | now=12-10 00:19:39，源快照 12-09 23:53 | `recorded:false, reason:"stale_source"`（fail-closed，不产生观测） |
| E 同小时第二拍 | now=12-10 00:49:39，lastBucket=2026-12-10T0 | `same_hour` 跳过（「首个桶」唯一） |

> 注意 C 的观测**没有 `srcTime`**——部署版契约还没有它；`srcTime ≠ ts` 要等部署后才验（交接 §6）。

## 4. 设备就绪快照（22:55:43，`hong-device-status`，`device-status.txt`）

```
锁屏：否 · App：在跑 pid=1276 · 屏幕：DIM
观测流：203 行 · calendar 107条/107桶 · scene 96条/96桶
last-sample（日历/场景）：bucket=2026-12-9T22 recorded:true（22:19:39）
```

**5 分钟 interval 仍活**（原始场景流 `scene-raw.jsonl`，1463 行，`cadence-analysis.txt` / `tick-phase.txt`）：
- **当前连续段 = 21.06 小时**（起点 12-09 01:50:34+08，即 12-08 17:50Z 恢复后未再断）；
- 近 3 小时 38 拍，间隔分布 `300s×33 / 110s×2 / 190s×2`；
- 相位：`:x3:57` / `:x8:57`（最近 12 拍全在整 5 分钟 +3:57 秒，只有一拍 25:47 是 `aa start` 型附加拍）。

**DEVICE-STATE 刷新链今晚实测**：mtime 22:23 → **22:53**（`- 时间：` 同步 22:23→22:53），
间隔恰 30 分钟 = `DEVICE_STATE_MAX_AGE_MINUTES` 阈值 + interval 拍，**不是 60 分钟异常**（21:23→21:53→22:23→22:53 同链）。

**turn 节拍**（`context-ledger-tail.txt`）：22:19:40 / 22:49:39 两轮，= 每 30 分钟一轮（卡片建议会话）。
→ 跨午夜后第一轮 turn 预测 **00:19:39**（在「00:00 后 ≤35 分钟」窗口内）。

## 5. 预登记：00:5x 槽应该看到什么（对不上就是 FAIL，不是「再等等」）

按 §4 的机制，12-10 00:5x 应看到（全部只读）：

1. `sed -n 3p .../workspace/DEVICE-STATE.md` → `- 时间：2026-12-10 00:0x`（x∈0–3；mtime 同刻）
2. `grep '"ts":"2026-12-09T16:' .../behavior/events.jsonl | grep calendar` → 首条
   `{"kind":"calendar_day_count","value":0,"ref":"calendar:2026-12-10","ts":"2026-12-09T16:19:39…"}`
   （本地 00:19:39 = UTC 16:19:39）
3. `last-sample.json` → `bucket:"2026-12-10T0"`、`recorded:true`（不是 `stale_source`）；`same_hour` 只会出现在 00:49 之后
4. 不允许连续 2 桶 `stale_source`（如果 00:19 那条是 stale_source，00:49 又 stale → FAIL，且说明刷新没发生）

**若 ① 出现但 ② 没有**（DEVICE-STATE 刷了、turn 没来）→ 别判「代码错」：先看监视器日志里 00:00–00:35 有没有 `PAGE_LEFT`/`STALL`（页面离开时 turn 不发）。
**若 ① 没出现**（`- 时间：` 仍是 12-09）→ 跨日刷新没发生，**判 FAIL 并把 stamp 原样写进 next.md**，不许把「App 活着」当 PASS。

## 6. 交接（给 23:50 / 00:50 槽）

**23:50 槽（`schedule-4c9f4a3c`）只做一件事：保证 interval 活着跨午夜。**
1. `tail -5 .hong/evidence/page-watch.tsv` 看 22:56 之后的行（本槽已启动监视器，见 §7）；
2. `hdc shell "ls -l …/dsh-home/behavior/events.jsonl"`：若 mtime 距今 **>12 分钟**，或监视器出现 `PAGE_LEFT`/`STALL` →
   按 12-08 00:05 的已验证配方恢复：`aa force-stop com.qtepp.harmonygo` → `aa start -b com.qtepp.harmonygo -a EntryAbility`，
   再等 6 分钟确认有新拍；**恢复后 00:03 的跨日刷新照样有效**（boot 会重写 23:5x 的 stamp，stale_day 仍触发）。
3. **不部署**；不做其它事；写一行结果进 next.md。

**00:50 槽（`schedule-4c9f4a3c`）先判 §4③（§5），PASS 之后再部署 `srcTime`**（按 21:15 收口的「下次 ①」）：
`bash scripts/hong-deploy-test.sh <serial>` → 回读新行 `srcTime` 存在且 `ts ≠ srcTime` → 再入库 `srcTime` 代码（逐文件 stage）。

## 7. 夜间监视器（已启动，只读）

命令：`nohup node scripts/hong-page-watch.mjs --minutes 120 --every 180 …`（pid 18154，22:56:03 起，至约 00:56）
日志：`.hong/evidence/page-watch.tsv`（共享文件，单实例闸 → 不会两个写者交错）。首行：
`2026-12-09T14:56:03.565Z screen=DIM top=app lastTurn=6min bucket=2026-12-9T22`

## 8. 基线（跑过，exit 0）

- `bash scripts/hong-base-check.sh` → **36/36 全过**（`base-check.txt`）
- `node scripts/hong-view-check.mjs` → **PASS**（投影 `{memoryCount:2,name:陈景翀}` + surface 同刻差 0s；`view-check.txt`）

## 9. 未验 / 边界

- **未验**：跨日刷新这一跳（只能 00:03 真机看）；turn 在 00:19 是否发生（只能等）；`srcTime` 部署后行为（等部署窗口）。
- **没做**：没部署、没改代码、没写设备文件（只读 hdc + 一次 `aa` 未执行）、没写 `docs/`、没动 `dsh-payload.zip`/签名/发布/支付、
  没碰别人 ArkTS WIP、没改定时任务。
- 监视器是**只读**的（dumpLayout / hidumper / cat），不 force-stop、不按 Home。

## 10. 文件清单

| 文件 | 内容 |
|---|---|
| `sim.mjs` / `sim-output.txt` | 部署字节离线时序模拟（7/7） |
| `deployed/` | 设备 recv 副本（sim.mjs import 的就是它） |
| `SHA256.txt` | 设备侧 vs 本地 sha256 对照 |
| `scene-raw.jsonl` | 22:54 拉的原始场景流（1463 行）——**754KB 不入库**，`bash repull.sh` 可重拉 |
| `repull.sh` | 重拉设备侧文件（只读 hdc） |
| `cadence-analysis.txt` / `tick-phase.txt` | 连续段/间隔/相位分析 |
| `device-status.txt` / `context-ledger-tail.txt` | 设备就绪快照 / turn 节拍 |
| `base-check.txt` / `view-check.txt` | 基线（36/36、PASS） |
| `page-watch.pid`（内容见 §7）/ `page-watch-run.log` | 监视器启动记录 |
