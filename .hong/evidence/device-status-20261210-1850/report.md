# 设备巡检 2026-12-10 18:50 槽（schedule-4c9f4a3c · 鸿·中台底座）

> 本槽 = 18:50（13:50 之后的下一槽；rrule 的 14/15/16/17 点无槽，故 13:5x → 18:5x 间隔 5 小时）。
> 执行 13:5x 交接「下次 ① 同口径巡检」；prompt 的 A/B/C 仍是 12-01 旧状态（A 受限视图 v0 已 12-03 三档真机 PASS、C 已收口、B 真瓶颈=真人输入）→ **不重做**，以 `.hong/next.md` 尾部交接为准。
> 设备旧平板（MLR-AL00 / API 26，序列号按 `AGENTS.md` §8.5 写作 `<serial>`）。**本轮只读 hdc：未部署、未改代码、未 force-stop、未翻页、未写设备文件。**

## 结论（一句话）

**全绿，无干预**：App `#FOREGROUND` pid **15776**、5 分钟 interval **两采新拍**（18:52:10 / 18:57:10，Δ**300.000s** / Δ**300.000s**）、观测采样尾桶 `2026-12-10T18 recorded:true`、`stale_source` **0**、受限视图投影 + A2UI surface **PASS×2**、底座离线 **36/36**；与 13:5x 交接的计数增量逐项对得上（见 §3）。

## 1. 巡检（18:50–18:58，两次状态采样）

| 项 | 读数 |
|---|---|
| 设备/锁屏/App | 在线、`锁屏：否（0）`、`App：在跑 pid=15776`、`屏幕：DIM`（18:50:46 / 18:57:57 两次一致） |
| 前台判定 | `aa dump -l`：`com.qtepp.harmonygo` = `state #FOREGROUND` / `app state #FOREGROUND`；`pidof`=15776（18:58:26） |
| 最近 turn | 18:50 读 = 29 分钟前（≈18:21）；18:57 读 = 6 分钟前（≈18:52）→ 30 分钟节拍正常，期间有新一轮 turn |
| 卡片 | `forms=2`、最后 push 1 分钟前；`widget/state.json`：`status:"idle"`、`memoryCount:2`、`summaryKind:"scene"`，`summaryAt` 随每拍重写（18:52:10.504 / 18:57:10.501） |

## 2. 5 分钟 interval（两采，判据 = 两采之间必须落新拍）

| 采样 | 时刻 | 行数 | 尾拍 | mtime |
|---|---|---|---|---|
| A | 18:50:58 | 1715 | `18:47:10.473` | 18:47 |
| C | 18:52:22 | **1716** | **`18:52:10.474`** | 18:52 |
| E | 18:57:49 | **1717** | **`18:57:10.474`** | 18:57 |

- Δ：`47:10.473→52:10.474` = **300.001s**；`52:10.474→57:10.474` = **300.000s**（早前规则拍 `32:10.457→37:10.474→42:10.476→47:10.473` = 300.017 / 300.002 / 299.997s）。
- 佐证「前台在计时」：`app.durationMs` `21300066→21600067→21900064`，每拍 **+300000±3ms**，且 `app.foreground:true` 每行恒成立。
- **首采的坑（防误判）**：18:50:58 首采时上一拍 18:47:10 已过 3m48s、下一拍 18:52:10 未到——**单采会像「停写」**；18:52:22 采到新拍才判活。与 12:50 槽「判 interval 必须两采」口径一致。

## 3. 观测流 / 投影 / 离线门（与 13:5x 交接对照）

| 指标 | 13:53 交接 | 18:57 实测 | 增量解释 |
|---|---|---|---|
| 观测流总行 | 233 | **243** | +10 = 5 小时桶 × 2 行（calendar + scene）✓ |
| calendar_day_count | 122 条/122 桶 | **127 条/127 桶** | +5 桶（T14–T18）✓ |
| scene_state | 111 条/111 桶 | **116 条/116 桶** | +5 桶 ✓ |
| `srcTime` 条数 | 13 | **18** | +5 = 每小时 1 条 ✓ |
| `stale_source` | 0 | **0** | 无 |
| 尾桶 / last-sample | T13 `recorded:true` | **T18 `recorded:true`**（两 last-sample ts 18:22:10.571/572Z） | 采样器按小时桶写（代码 `lib/sampler.js`: 「at most one sample per local hour / same_hour」），尾 6 行两两成对 = 每小时 1 拍、每拍 2 行——**不是掉到 30 分钟以下，也不是异常** |

- 受限视图：`node scripts/hong-view-check.mjs` → 投影 `{"memoryCount":2,"name":"陈景翀"}` + `surface.json`（A2UI）**PASS×2**、两份产物 mtime 差 **0s**（18:50:52 / 18:57:59 两次）。
- 底座离线门：`bash scripts/hong-base-check.sh` → **36/36 全通过**（18:51 后台跑完）。
- 观测采样触发点（代码核对）：`index.js` 的 `agent/pre-step` 里调 `runSampling()`，`lib/sampler.js` 用小时桶去重 → 与实测「每小时 :22 一拍」一致。

## 4. 未验（诚实，不硬凑）

1. **卡面 OCR / 7 条路径**本轮没做：巡检槽不动屏（本轮零屏操作）；卡面归卡片线/专门槽。
2. **失败关闭反例**（App 调试开关）、**关权限反例**（人在设置里关）、**换真机 `<serial-new>`**（USB Offline）——外部条件不变，仍等。
3. **「事实变化时投影会重写」**未在本轮触发（facts 未变；投影 mtime = 快照 mtime 属预期），判断属卡片线。
4. **仓库序列号卫生**：剩余 tracked 文件仍需陈景翀拍板（清历史 = 改写已推送历史/force push，红线）；本轮新证据已按 `<serial>` 脱敏。

## 5. 边界

- 没部署、没改代码、没写 `docs/`、没 force-stop、没翻页、没写设备文件（只读 hdc + `aa dump`/`tail`/`wc` 探针）。
- 没动 `dsh-payload.zip`/签名/发布/支付，没碰别人 ArkTS WIP，没改定时任务；共享文件 `.hong/next.md` 只追加。
- 证据目录里的真机序列号已替换为 `<serial>`（本目录 `status-1.txt`/`status-2.txt`/`view-check*.txt`）。

## 6. 收尾三行

- **做了**：18:50 同口径只读巡检（`hong-device-status` 两采 + interval 两采 + `hong-view-check` ×2 + `hong-base-check`）——全绿，无干预。
- **验了**：`status-1/2.txt`（243 行 / T18 recorded:true / pid 15776 / 未锁屏）、`interval-sampleC/E.txt`（Δ300.001 / 300.000s，1715→1716→1717）、`obs-summary.txt`（243 = 127+116、srcTime 18、stale 0）、`view-check*.txt`（PASS×2）、`base-check`（36/36）、`foreground.txt`（#FOREGROUND）。
- **下次**：**19:50 槽同口径巡检**（前沿：App 是否仍前台 + 两采 interval）；docs 计数刷新触发线仍是「数字落后 >1 天」；序列号卫生等陈景翀拍板。
