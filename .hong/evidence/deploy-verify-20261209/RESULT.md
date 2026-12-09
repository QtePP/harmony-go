# 证据 · 2026-12-09 12:50 槽 · 部署后 §4 ② 复核 PASS + 批次入库

> 线：鸿 · 中台底座（定时任务 `schedule-4c9f4a3c` 12:50 槽）
> 设备：`<serial>`（在线、未锁屏、App pid=1276、屏幕 DIM）
> 与前序的关系：12:15–12:21 部署窗口（`schedule-d4bcbd4d` 槽）完成部署并判 §4 ①⑤ PASS；本槽按 12:2x 收口「下次 ② 先别部署，只验 §4 ②」执行。

## 1. §4 ② 判据（不重启也刷新）

| 项 | 判据 | 实测 | 判定 |
|---|---|---|---|
| mtime 前进 | 部署后 >35 分钟的一拍，`DEVICE-STATE.md` mtime > 12:48 | **12:19 → 12:53**（`ls -l`；文件内 `- 时间：2026-12-09 12:53`） | **PASS** |
| pid 不变 | 仍是部署后 pid=1276（证明不是重启触发的写） | `pidof com.qtepp.harmonygo` = **1276**（12:51 / 12:53 两次采样一致） | **PASS** |
| 触发路径 | 是 5 分钟 interval 拍里的刷新，不是人工/重启 | `hilog -x` 12:53:57.093 `场景已采集（interval）`（同一 pid 1276） | **PASS** |

原始输出：`section4-2.txt`（含 12:51 基线 / 12:53 复采样全文 / hilog / ps 三份）。
刷新语义依据：`common/DeviceStateRefresh.ets` 同日内 >30 分钟 → `stale_age`；App 12:19 重启写 → 12:53:57 interval 拍（34 分钟）触发重写，文件内 `- 时间：` 同步前进。

## 2. 入库前的离线门（本槽实跑）

| 门 | 命令 | 结果 |
|---|---|---|
| 官方单测（先 `assemble-payload --skip-install --skip-pack` 同步 staging） | `bash scripts/test.sh unit` | **全部通过（15 套）**；`dsh-ontology (159 通过)` |
| 底座离线基线 | `bash scripts/hong-base-check.sh` | **36 项全过** |

日志：`unit.log` / `basecheck.log`。

## 3. 入库批次（按 06:5x/08:5x/12:2x 收口的清单）

- 新增：`lib/scene-backfill.js`、`test/scene-backfill.test.mjs`、`scripts/hong-behavior-gaps.mjs`、`DeviceStateRefresh.ets`、`test/DeviceStateRefresh.test.ets`
- 修改：`index.js`（补洞接线）、`lib/observe.js`（日历 stale fail-closed）、`test/observe.test.mjs`、`test/sampler.test.mjs`、`NodeHost.ets`（refresh 方法 + 文案 + 技能版本）、`List.test.ets`（**只 stage DeviceStateRefresh 两行，CardAdvisor 属别人 WIP 未入 index**）、`scripts/hong-base-check.sh`（+补洞/缺口自检）
- 证据：`scene-backfill-20261209/`、`calendar-stale-20261209/`、`device-state-refresh-20261209/`、`deploy-precheck-20261209/`、`deploy-window-20261209/`、本目录

## 4. 未入库（诚实，不许写成 done）

- **`entryability/EntryAbility.ets` 的 2 行接线未入库**：该文件 193 行改动里 ~191 行是别人 12-04 的场景采集 WIP（`collectSceneQuietly`/workScheduler/权限），我们的刷新调用嵌在 `collectSceneQuietly` 内，无法从 WIP 中单独分离成可应用 hunk；按 12:2x 指令「别把别人 12-04 的 WIP 一起 add」→ **留工作区，等 WIP 主人入库时一起带**。
  设备上跑的是完整版（含接线）；committed 树里 `DeviceStateRefresh.ets`+`NodeHost.refreshDeviceStateIfStale` 存在但没有调用点——这是**已知半截**，`grep -rn refreshDeviceStateIfStale` 可复核。

## 5. 仍挂起

- §4 ③ 跨午夜：12-10 00:5x 槽（判据见 `deploy-window-20261209/RESULT.md` §4 ③）。
- §4 ④ 卡片同源：等卡片线（`hong-card-check.mjs:281` keyEvent bug 同属卡片线）。
- 留迟补洞的真漏洞回填 / auto-capture 真机行为：等真数据（真人输入 / 后台跨小时桶）。
