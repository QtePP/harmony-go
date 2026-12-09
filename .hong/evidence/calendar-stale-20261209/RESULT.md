# 证据 · 2026-12-09 · `calendar_day_count` 把启动快照当成每小时当天真相

> 线：鸿 · 中台底座（`schedule-4c9f4a3c`）· 设备 `<serial>`（在线、未锁屏、App pid 23816、屏幕 DIM）
> 采样时刻：2026-12-09T04:52+08:00 · 结论：**离线 PASS，真机未验（未部署）**

## 1. 事实（设备原文，不是推断）

设备文件 `<files>/workspace/DEVICE-STATE.md`（`file recv` 原文见本目录 `DEVICE-STATE.md`）：

```
- 时间：2026-12-08 00:00
- 今天的日程：无
```

- 写入点只有一处：`NodeHost.ets:105` `await this.writeDeviceState(...)`（**App 启动时**），
  `writeDeviceState` 定义在 `:370`，文件头自己写「HarmonyGo 启动时写入，每次启动覆盖」。
- 观测流（`ontology/behavior/events.jsonl`，`file recv` → `obs-before-deploy.jsonl`）：
  **167 行**；`calendar_day_count` **89 行，值全 0（89/89）**；`scene_state` 78 行，77 行 `still/on`。
  其中 **5 行是 12-09 当天**（`ref=calendar:2026-12-09`），数据却来自 **12-08 启动的那份快照** —— 可证伪。
- 旧解析器 `parseDeviceStateCalendar` 只找 `- 今天的日程：` 行，**不读 `- 时间：` 行**，
  因此把「启动日的计数」记成了「采样当天的计数」。

## 2. 改法（一个函数，fail-closed）

`lib/observe.js`：先解析写入端自己的 `- 时间：YYYY-MM-DD HH:mm`，再决定能否归因到「今天」。

| 情形 | 旧行为 | 新行为 |
|---|---|---|
| 文件声明日是今天 | 记录 | 记录（不变） |
| 文件声明日 ≠ 本地今天（含跨午夜） | **记录成今天的值** | `reason:"stale_source"`，不写观测 |
| 没有 / 解析不了时间行 | 记录 | `reason:"no_stamp"`，不写观测 |
| `（未授权，读不到）` / 未知形状 | `unreadable` / `unknown_shape` | 不变 |

理由：与 `docs/BASE-SIGNALS.md` §5.3 已立的规矩一致——「读不到是它自己的 reason，永不记成 0」；
`DEVICE-STATE.md` 自己写明「这是启动那一刻的快照，不是实时状态」，采样器不能把快照当实时。
同源真因（写入端只在启动写）在本轮**不改 ArkTS**：改 `NodeHost` 会在部署时夹带别的线 1004 行未提交 WIP，
且需真机验；方案留 `.hong/next.md`。

## 3. 验证（可复跑）

| # | 命令 | 结果 |
|---|---|---|
| ① 红 | 旧 `observe.js` + 新测试：`node --test test/observe.test.mjs test/sampler.test.mjs` | `tests 39 / pass 35 / fail 4`（见 `tests-red.txt`，含「ref=calendar:2026-12-09 value:0」实际值） |
| ② 绿 | 同命令 | `tests 39 / pass 39 / fail 0`（`tests-green.txt`） |
| ③ 全包 | `node --test test/*.test.mjs` | **159/159** |
| ④ 官方门 | `bash scripts/test.sh unit`（先 `assemble-payload --skip-install --skip-pack` 同步 staging） | `dsh-ontology (159 通过)` / **全部通过（通过 15）** |
| ⑤ 基线 | `bash scripts/hong-base-check.sh` | **36 项全过** |
| ⑥ 设备真文件 A/B | `node .hong/evidence/calendar-stale-20261209/verify.mjs` | 旧版 → `value:0, ref:calendar:2026-12-09`；新版 → `stale_source`；`✓ PASS`（`verify-output.txt`） |

红证有牙齿：4 条新断言在旧实现下全红，且失败输出打出的正是真机上那种「12-08 快照记成 12-09 的 0」。

## 4. 真机判据（部署后才能打勾，现在只能写「未验」）

1. 部署（App 重启 → 文件刷新为当天）后当天：`last-sample.json` 仍 `recorded:true`，日历观测继续；
2. 跨过午夜后：`last-sample.json` 出现 `reason:"stale_source"`，且 `events.jsonl` **不再新增**
   「`ref=calendar:<今天>` 但文件 `- 时间：` 是前一天」的行；
3. 再手动 `aa force-stop` + `aa start`（刷新文件）→ 下一拍恢复 `recorded:true`。

## 5. 相邻发现（同根因，另一消费者 —— 交卡片线，不属本轮）

`WidgetState.ets:534-548 readTodayEventsLabel` / `:556+ readCalendarCount` 读**同一份** `DEVICE-STATE.md`，
同样不校验 `- 时间：`，所以卡片「今天 N 个」与建议引擎的日历数在 App 连续运行跨天后也吃启动快照。
修法同源（让 `NodeHost` 每轮/按阈值重写该文件的「时间/剪贴板/今天的日程」三行），修一处两个消费者都受益。
