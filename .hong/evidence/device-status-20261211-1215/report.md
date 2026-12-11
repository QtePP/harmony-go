# 12:15 槽 · 停摆复现监视（只读）· 2026-12-11 12:15–12:18

> 本槽 = `schedule-d4bcbd4d`「鸿 · 自我构建（:15 错峰，12/21 点）」。
> **prompt 仍是 2026-12-01 前的旧状态**（让卡片能点开 / A 受限视图 v0）——按 `.hong/capabilities.md` §3.1 该能力 11-29 15:06 已真机 PASS、12-10 12:19 契约变更后复验 PASS，
> 按 `.hong/next.md` 尾部交接执行：本槽只做 **12-08 ~ 12-11 巡检线的「停摆复现监视」**（08:50 槽交接「下次」ⓓ），
> **不替 12:50 槽（`schedule-4c9f4a3c`）做完整巡检与预登记终判**。
> 设备旧平板（MLR-AL00 / API 26，序列号按 `AGENTS.md` §8.5 不入库，证据内已替换为 `<serial>`）。
> **本轮零屏操作、零部署、零代码改动；只读 hdc。**

## 判据（先写再看数）

1. 场景流末 80 行窗口内，**>320s 的拍间隔只允许 1 个** = 已知停摆 `2026-12-11T00:01:25.449Z → 00:51:46.224Z`（3020.775s）；出现第 2 个 = 新停摆。
2. 08:50 基准（`00:56:46.133Z`，本地 08:56:46.133）之后行数 = `floor(span/300)` 正常拍 + 1 背景行（逐行闭合，不丢不重）。
3. 背景行（`app.foreground=false`）间隔 ≈130min（±5s）；背景行后的复原拍跨拍 ≈300s（背景行不打断节拍）。

## 命令与输出（可复跑）

```bash
HDC=/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc; SN=<serial>
node scripts/hong-device-status.mjs                                        # status.txt
"$HDC" -t "$SN" shell date                                                  # device-date.txt
"$HDC" -t "$SN" shell "pidof com.qtepp.harmonygo"                           # pid.txt
"$HDC" -t "$SN" shell "aa dump -l"                                          # aa-dump-l-mission929.txt
"$HDC" -t "$SN" shell "wc -l .../dsh-home/behavior/events.jsonl .../ontology/behavior/events.jsonl"  # stream-linecounts.txt
"$HDC" -t "$SN" shell "tail -80 .../dsh-home/behavior/events.jsonl" > scene-tail-80.jsonl
node analyze.mjs | tee analysis.txt                                         # exit 0
```

关键读数（`status.txt` @12:17:22 / `device-date.txt` @12:15:57）：

- **设备在线、未锁屏、屏幕 DIM**；App 在跑 **pid=15776**（与 08:50 还原后同一 pid，未重启）。
- `aa dump -l`：**Mission #929 `com.qtepp.harmonygo:entry:EntryAbility` = `#FOREGROUND`**（AbilityRecord #16202）；全设备 `#FOREGROUND` 计数 **2**。
- **场景流 1925 行 @12:17:22**（快照 `tail -80` 取于 12:16:0x，当时 1924 行 → 12:16:46 又落一拍，**活着**）；末条 `2026-12-11T04:11:46.209Z`（本地 12:11:46.209）。
- **观测流 277 行**（calendar 144/144、scene 133/133）；last-sample 两桶 = `2026-12-11T11` `recorded:true`；下一个 T12 点在 **12:21:46**，未到点（不是停写）。
- 卡片注册 2 个（`1253384991` / `105636407`），最后 push 1 分钟前。

## 判读（`analysis.txt`，三条全过，exit 0）

- **① PASS**：窗口 80 行（`2026-12-10T21:06:25.369Z → 2026-12-11T04:11:46.209Z`）79 个拍间隔，`max=3020.775s / min=36.003s`，
  **>320s 只有 1 个 = 已知停摆 3020.775s**；**08:51:46.224 还原后 3h20m 无新停摆**。
- **② PASS**：基准后 **40 行**（40 = 39 正常拍 + 1 背景行）· 跨度 **195.001min** · `floor(195.001×60/300)=39` → 逐行闭合，不丢不重。
- **③ PASS**：背景行 3 个，间隔 **7798.227s / 7800.094s**（≈130min，偏差 −1.773s / **+0.094s**）；复原拍 `+36.003 / +58.527 / +58.500s`，三处跨拍 **299.996 / 299.909 / 300.003s** 未被打破。
  - 即 08:50 段预登记的「11:05:47.606±5s 弹跳窗」**已按预测落盘**（实测本地 **11:05:47.700**，+0.094s；bg 行 81→82；跨拍 300.003s；恢复 58.500s）——
    **终判仍归 12:50 槽**（本槽只提供观察，不改它的预登记结论）。

### 顺带一条新证据（不改变结论，但缩小根因范围）

130min 弹跳**不随 `app.durationMs` 走**：三次背景行前的 `durationMs` 分别是 **560.0min / 0.0027min / 130.0min**（见 `scene-tail-80.jsonl` 各 bg 行前一行），
三者无共同值；而 130min 间隔在**跨 50 分钟停摆 + 一次 `aa start` 还原后仍成立** → 计时锚在系统/墙钟，与本进程前台时长无因果。
这与 08:50 段「跨冻结不丢窗」的结论一致，**根因仍未明**（仍需系统日志或专门复现窗）。

## 未验（诚实）

- **12:50 槽的完整巡检**（`hong-view-check` / `hong-base-check` / turn 四拍 / 预登记 ⓑⓒ 终判 / interval 尾差）**本轮没做**——不重复、不抢它的对账基准（仍为 1884 行 @ `00:56:46.133Z`）。
- **卡面 OCR / 7 条路径**未做（巡检槽不动屏，本轮零屏操作）。
- **停摆根因**未明：本轮只证「08:51 还原后 3h20m 未复现」，没抓到 08:01 那次的转因（无过渡行、hilog 无生命周期行，见 08:50 段）。
- 失败关闭 / 关权限反例、换新机（`<serial-new>` USB Offline）仍等外部条件。

## 边界

只读 hdc；未部署、未改代码/文档、未 force-stop、未翻页、未写设备文件；未动 `dsh-payload.zip` / 签名 / 发布 / 支付；未碰别人 ArkTS WIP；未改定时任务。

## 本目录文件

`report.md`（本文件）· `analyze.mjs` + `analysis.txt`（离线复算，exit 0）· `scene-tail-80.jsonl`（场景流末 80 行原样）·
`status.txt` / `device-date.txt` / `pid.txt` / `aa-dump-l-mission929.txt` / `stream-linecounts.txt`（只读读数，序列号已替换为 `<serial>`）
