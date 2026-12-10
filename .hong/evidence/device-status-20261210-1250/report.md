# 设备巡检 2026-12-10 12:50 槽（schedule-4c9f4a3c · 鸿·中台底座）

> 本槽 = 12:50。执行 08:50 交接「下次 ①」：同口径巡检（`hong-device-status` + 两采 interval 节拍 + `hong-view-check`）。
> prompt 的 A/B/C 仍是 12-01 旧状态（A 受限视图 v0 已 12-03 三档真机 PASS、C 已收口、B 真瓶颈=真人输入）→ **不重做**，以 `.hong/next.md` 尾部交接为准。
> 设备 `<serial>`（MLR-AL00 / API 26）。命令里的序列号按 AGENTS.md §8.5 替换为 `<serial>`，脚本自动选设备，可复跑。

## 结论（一句话）

**5 分钟 scene interval 在本槽开工前已停写 31 分 25 秒**——根因不是进程/采样器坏，而是 12:15 自我构建槽收尾把 App 留在 `#BACKGROUND`（页面级定时器前台专属）。
按 12-08 配方用 **`aa start` 还原前台（未 force-stop，pid 不变 15776）**，下一拍即写入 12:52:10.585，随后 **Δ299.901s / 300.005s 连续两拍 = interval 已复活**；投影 / A2UI surface / 底座离线门 36 项全 PASS。

## 巡检（12:51:19，恢复前）

- 设备在线未锁屏：`锁屏：否（0） · App：在跑 pid=15776 · 屏幕：DIM`
- **App 在后台**：`aa dump -l` 全部 `#BACKGROUND`、`#FOREGROUND` 计数 **0**；`uitest dumpLayout` 根窗口第一个 bundleName = **`com.ohos.sceneboard`**（桌面）；
  HarmonyGo mission `state #BACKGROUND`。
- 观测流（30 分钟采样器，node 侧）：**231 行** = calendar_day_count 121 条/121 桶 + scene_state 110 条/110 桶；
  last-sample 两个都 `{"bucket":"2026-12-10T12","recorded":true}`（12:19:12 由 12:15 槽点卡触发）；今日小时覆盖 0–12。
- srcTime **12** 条 / `stale_source` **0**；卡片 `forms=2`、最后 push 30 分钟前；最近一轮 turn 30 分钟前。

## 发现的异常（唯一一件）

**`<dsh-home>/behavior/events.jsonl` 的 5 分钟节拍停写 31 分 25 秒**（12:20:45.681 → 12:52:10.585），文件 mtime 停在 12:20。

- 停写前最后 3 个**规则拍**：12:11:24.309 → 12:16:24.306（Δ**299.997s**，正常）；随后 4 行是 12:15 槽两次点卡触发的事件行（12:19:11.598 / 12:19:30.924 / 12:20:12.327 / 12:20:45.681）。
- **根因 = 前台依赖，不是崩溃**：同一时刻 `pidof` 仍是 **15776**（进程活着），且屏幕前后都是 **DIM**（恢复前后同屏态）；
  唯一变化是 App 从 `#BACKGROUND` → 前台。12:15 槽收口自述「收尾 App 回 `#BACKGROUND`、屏幕 AWAKE→DIM」（`.hong/next.md` 12:2x 段），
  与停写时刻（12:20:45 = 它最后一次点卡之后）吻合。
- **判别对照**：屏幕 DIM 不是停止条件（06:50/08:50 槽都是 DIM 下 interval 活着）；后台才是。

## 处理（最小干预，一次）

1. 12:52:08 `hdc shell "aa start -a EntryAbility -b com.qtepp.harmonygo"` → `start ability successfully.`
2. 8 秒后：根窗口 = **`com.qtepp.harmonygo`**、pid **15776 不变**（不是重启）、`#FOREGROUND` 计数 2；
   events 立即写入 **`2026-12-10T04:52:10.585Z`**（前台触发拍）。
3. App 侧连带恢复：最近 turn / 最后 push 均变为 11 分钟前（12:52 那轮）。

## 验了（可复跑，证据都在本目录）

| 项 | 命令 | 输出 |
|---|---|---|
| 设备/锁屏/App/观测流 | `node scripts/hong-device-status.mjs --hours`（12:51:19 与 13:03:49 两次） | `status-s1.txt` / `status-s2.txt`：231 行不变、turn 30 分→11 分、screen DIM |
| 前台/后台判定 | `hdc shell 'aa dump -l'` + `uitest dumpLayout` 根 bundleName | `restore-foreground.txt` / `post-restore-probe.txt`：sceneboard → com.qtepp.harmonygo；#FOREGROUND 0 → 2 |
| interval 复活（两采） | `hdc shell "tail -n 4 <dsh-home>/behavior/events.jsonl"`（12:58:05 / 13:03:35） | `interval-watch.txt`：`04:57:10.486` → `05:02:10.491`；**Δ299.901s / 300.005s** |
| 受限视图投影 | `node scripts/hong-view-check.mjs`（恢复前后各一次） | `view-check.txt` / `view-check-s2.txt`：**PASS**（投影 `{memoryCount:2,name:陈景翀}` + A2UI surface，mtime 差 0s） |
| 快照计数（只读，不搬事实值） | `hdc file recv snapshot.json` 后 node 只打印计数 | `snapshot`：`counts.facts=2 pinned=2 pending=0`；与投影 `memoryCount=2` 一致 |
| 底座离线回归 | `bash scripts/hong-base-check.sh` | `base-check.txt`：**36/36 全通过** |
| 观测流注入完整性 | `grep -c srcTime / stale_source` | `post-restore-probe.txt`：**12 / 0** |

## 未验（诚实，不硬凑）

1. **hour 13 观测行**：node 采样器按 :26 落拍（实测 02:26:31 / 03:26:31），13:26 才到点；本槽 13:04 收口，**未到点，不判 FAIL**。
2. **「后台时 30 分钟观测采样器是否也停」未做判别**：本槽一发现就还原了前台，没有留下「后台 + 跨 :26」的对照窗。
   如果要做，应单独设计（保持后台 40 分钟，看 hour 13 行是否出现）——**不要为了取证把设备长期留在后台**。
3. 卡面 OCR / 7 条路径本轮没做（巡检槽不动屏；本轮唯一屏操作是 `aa start` 还原前台）。
4. 外部条件不变：失败关闭反例（App 调试开关）、关权限反例（人在设置里关）、换真机 `<serial>`（USB Offline）。

## 边界

- 没部署、没改代码、没写 `docs/`（发布目录）、没动 `dsh-payload.zip`/签名/发布/支付、没碰别人 ArkTS WIP、没改定时任务。
- 没 force-stop、没翻页；设备侧只读 + `aa start` 还原前台（12-08 配方，08:50 交接授权「异常再按 12-08 配方」）。
- 唯一写入设备的是 `uitest dumpLayout` 的 `/data/local/tmp/*.json` 探针文件（系统既有用法）。
- 共享文件 `.hong/next.md` 只追加；证据里的序列号按 §8.5 已替换为 `<serial>`（新证据不新增泄漏）。

## 跨槽建议（写进 next.md）

做屏操作/点卡的槽（如 12:15 自我构建槽）**收尾应 `aa start` 还原 App 前台**——否则 5 分钟 interval 会静默停到下个底座槽，
而下一个底座槽会把「interval 停」当成异常去 force-stop（多一次无谓重启）。本槽已按最小干预处理：只还原，不重启。
