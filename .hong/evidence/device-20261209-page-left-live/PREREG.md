# PREREG · 受控「页面切后台 → 采样(turn)停」+ PAGE_LEFT 活体正控

- 时间：2026-12-09T00:55+08:00（开跑前写；结果见同目录 `probe-*.log` 与 `RESULT.md`）
- 会话：`session-cedb3d34`（定时任务 `schedule-4c9f4a3c` · 鸿 · 中台底座）
- 设备：`<serial>`（在线、未锁屏、App pid=23816、屏幕 DIM）

## 1. 为什么做（而不是继续等自然样本）

1. **自然样本的前提不成立**：`power-dump-before.txt` 实测
   - `Current State: DIM`；`ScreenOffTime: Timeout=-1ms`（无屏熄超时 → 不会自动 SLEEP）；
   - `Last Screen Off: 500574673`，距 dump 时刻 `Time=582620405` ≈ **22.8h** —— 22.8h 内屏幕没熄过；
   - 屏幕不熄 → 页面不会被系统踢到后台 → 自然 `PAGE_LEFT` 今晚大概率不会发生。
2. **监视器（pid 29988，12h）至今 0 个 `PAGE_LEFT` / `STALL` / `BLIND` 事件**：仪器从没被活体正控过。
3. 「后台 → turn 停」目前只有间接证据（12-07 拉前台 23s 恢复采样；12-08 18:01 aa start RESUMED），
   缺的是**切走那一刻 + 之后是否真的不再产生 turn** 的受控观测。

## 2. 假设与预期签名（事前冻结）

| # | 假设 | 预期签名（判据） | 反证 |
|---|---|---|---|
| H1 | 页面切后台后，advisory interval 停 → 不再产生 turn | ① 监视器 120s 内记 `PAGE_LEFT app->launcher`；② 后台 40min 内 lastTurn 不更新，且跨 40min 时记 `STALL`（阈值 `--stall 40`）；③ `aa start` 后 120s 内出现新 turn | 后台期间出现新 turn（lastTurn 变大）→ H1 假 |
| H0 | 后台不阻止 turn | 后台期间照样出现新 turn | 40min 无新 turn → H0 假 |
| R1 | 恢复可靠 | `aa start` 后 120s 内 lastTurn 更新 / events 增加；否则 `aa force-stop`+`aa start` 配方再试 | 两次都无 turn → 记「恢复失败」，不写 PASS |

**预期外**：若页面切走后出现 lockscreen（`LockRootComponent`），说明 Home 唤醒了屏并进锁屏——
那 `PAGE_LEFT app->lockscreen` 成立，但恢复要用 `power-shell wakeup` 再 `aa start`；脚本按 launcher 预期写，
出现 lockscreen 时人工介入（见 RESULT.md 记录）。

## 3. 为什么「打断自然样本」可以接受

- 自然样本（如果真有）会在 `aa start` 恢复后继续；15–20 分钟的受控窗口只占 12h 监视窗口的一小段。
- 受控窗口在 `page-watch.tsv` 里会留下 `PAGE_LEFT`（+ 可能 `STALL`）——**RESULT.md 会写明这几行的时刻属于人工控制**，
  以免明早把人工事件当自然事件。
- 恢复可靠性已由 12-08 18:01（STOPPED 44min 后 aa start → RESUMED）预演过。

## 4. 边界

- 只做：`uitest uiInput keyEvent 3`（Home）、`aa start` / （必要时）`aa force-stop`。
- 不做：deploy、重打/动 `dsh-payload.zip`、改设备设置、改仓库代码、写设备文件。
- 结束时必须让 App 回到前台（脚本 EXIT trap 兜底）。

## 5. 复跑

```bash
cd /Users/apple/dshharmony/.hong/evidence/device-20261209-page-left-live
bash run-controlled-probe.sh   # 建议在 App 前台、设备空闲时跑；最长约 50 分钟
```
