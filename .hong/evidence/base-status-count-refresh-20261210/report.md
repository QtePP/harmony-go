# 底座状态页计数刷新 2026-12-10 13:50 槽（schedule-4c9f4a3c · 鸿·中台底座）

> 本槽 = 13:50。上一个 12:50 槽刚做过同口径巡检并收口（`145f256`，13:04），**本轮不重做巡检**；
> 做的是 08:50/12:50 两次交接里唯一「只差一个人动手」的队列项：`docs/BASE-STATUS.md` 的状态数字还停在 **02:50 快照**
> （211 行 / 2 条 `srcTime`），实测已是 **233 行 / 13 条**。
> prompt 的 A/B/C 是 12-01 旧状态（受限视图 v0 已 12-03 三档真机 PASS、A2UI 生成侧已落盘、C 已收口）→ **不重做**，以 `.hong/next.md` 尾部交接为准。
> 设备 `<serial>`（MLR-AL00 / API 26，未锁屏、App `#FOREGROUND` pid 15776、屏幕 DIM）。**本槽只读 hdc，无屏操作、无部署、无 force-stop。**

## 做了（一件）

`docs/BASE-STATUS.md` §0/§1/§5 + 页头时间线 → **13:5x 实测计数**（02:50 的 211 行/2 条 `srcTime` 全部替换为 233 行/13 条）；
`docs/BASE-SIGNALS.md` §5.3 同口径（现 233 行，13 行带 `srcTime`、220 行无）。
同一文件里 3 处真机序列号按 `AGENTS.md` §8.5 改为描述性写法（`<serial>` / 「HOP-AL10 新手机」「旧平板 MLR-AL00」），
**不批量改历史证据**（gate 冻结 sha256 不动）；仓库级剩余泄漏仍待专门一刀（见下方「下次」）。

改了哪些数（旧 → 新，全部 13:5x 实测）：

| 指标 | 02:50 页上 | 13:5x 实测 |
|---|---|---|
| 观测流 `ontology/behavior/events.jsonl` | 211 行 | **233 行**（233 桶，重复 0） |
| `calendar_day_count` | 111 条/111 桶 | **122 条/122 桶** |
| `scene_state` | 100 条/100 桶 | **111 条/111 桶** |
| `srcTime` 行 | 2 条（旧 209 行无） | **13 条**（220 行无） |
| `stale_source` | 0 | **0** |
| 场景原始流 `behavior/events.jsonl` | 1449 行 | **1654 行** |
| 场景流 still / 前台 / location 占位 | 98.7% / 95.6% / 1424/1424 | **98.7% / 95.6% / 1654/1654** |
| 两个 `last-sample` | 02:29 拍 recorded:true | **13:22 拍 recorded:true** |
| App pid | 58628 | **15776**（04:5x 卡面仪器 force-stop 后新进程） |
| 投影 / A2UI surface | 12-09 18:52 复核 | **13:53 复核 PASS，mtime 差 0s** |

## 验了（可复跑，原始输出都在本目录）

| 项 | 命令 | 输出 |
|---|---|---|
| 设备/观测流/卡片 | `node scripts/hong-device-status.mjs` | `233 行 · calendar 122/122 · scene 111/111`；两 last-sample `bucket=2026-12-10T13 recorded:true`（`live-read-1353.txt`） |
| 观测流逐行 | `hdc file recv …/ontology/behavior/events.jsonl` + node 统计 | 233 行 / 233 桶；`srcTime` 13 / `stale_source` 0（`ontology-events-1353.jsonl`） |
| 场景流 | `hdc file recv …/behavior/events.jsonl` + node 统计 | 1654 行；still 98.7% / foreground 95.6% / location 1654 占位；**末两拍 Δ299.994s**（`scene-metrics-1353*.txt`） |
| 投影 + A2UI | `node scripts/hong-view-check.mjs` | `PASS ×2`，`{memoryCount:2,name:陈景翀}`，mtime 差 0s |
| 快照计数 | `hdc file recv …/ontology/snapshot.json` + 只打印计数 | `counts.facts=2 pinned=2 pending=0`（值未搬） |
| 离线基线 | `bash scripts/hong-base-check.sh` | **36/36 全通过** |
| 前台/进程 | `hdc shell aa dump -l` / `pidof` | `#FOREGROUND` / pid 15776 |

## 未验（诚实）

1. **卡面 OCR** 没做（巡检/写页槽不动屏；卡面验收要唤醒+截图，按 12-10 04:5x 仪器 PASS 口径继续交给卡片线/专门槽）。
2. **失败关闭反例、关权限反例**：外部条件不变（App 调试开关 / 人在设置里关）。
3. 「后台时 30 分钟采样器是否也停」仍未做判别（12:50 槽已记，别为取证把设备长期留后台）。

## 边界

- 没部署、没改代码/测试、没 force-stop、没翻页、没写设备用户数据（只 `hdc file recv` 只读 + `dumpLayout`/`aa dump` 探针）；
- 没动 `dsh-payload.zip`/签名/发布/支付、没碰别人 ArkTS WIP、没改定时任务；
- 共享文件 `.hong/next.md` 只追加；逐文件 stage，不用 `git add -A`。

## 下次（写进 .hong/next.md）

① **14:50 槽**：同口径巡检（`hong-device-status` + 场景流末两拍 Δ≈300s + `hong-view-check`），异常再按 12-08 配方；
② **docs §3.5 已收口；§0/§1 计数本轮已刷新** —— 文档线暂无待办（下次刷新按「发现数字落后 >1 天」触发，不必每槽刷）；
③ **仓库序列号卫生（剩余）**：`git grep -l <real-serial>` 仍命中 **68 个 tracked 文件**（本轮已把 `docs/BASE-STATUS.md` 改成 `<serial>`）；
   真值已在 `origin/main` 树（16 文件）与 44 个未推送 commit 里 → **清历史要改写已推送历史/force push = 红线，须陈景翀拍板**；
   要做的前置是开专门一刀（先核 `.dsh-gate` 的 3 条 file 义务，再决定重开还是留例外），别在巡检槽里 sed 批量改；
④ 外部条件不变：换真机 `<serial>`（USB Offline）、失败关闭反例、关权限反例 —— **都别硬凑**。
