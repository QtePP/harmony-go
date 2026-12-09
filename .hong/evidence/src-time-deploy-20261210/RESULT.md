# srcTime 部署窗口结果（2026-12-10 00:5x · 鸿 · 中台底座 00:50 槽）

> 槽 = `schedule-4c9f4a3c`（鸿·中台底座 00:50）。执行 23:50 交接：先判 **§4③②**（① 已由 23:50 槽判 PASS），
> PASS 后按 21:15 收口「下次 ①」进部署窗口：`hong-deploy-test.sh` → 新行 `srcTime≠ts` → 入库。
> 设备 `<serial>`（在线、未锁屏、屏幕 DIM、App 前台）。**本槽只做这一件**；未写 `docs/`（docs 槽待办，见 §5）。
> 原始输出：`prestate.txt`（00:52 判据）· `deploy.log`（部署全过程）· `postdeploy-immediate.txt`（01:00 即验）· `newrow.txt`（01:32 新行回读）。

## 1. §4③ 判据（本槽内 2/2 PASS）

| # | 判据 | 结果 |
|---|---|---|
| ① | 跨日刷新：`- 时间：` = 12-10、mtime = 00:03 | **PASS（23:50 槽已判）**；本槽 00:52 复核 `DEVICE-STATE.md` mtime 已走到 `00:33` → 刷新链活着 |
| ② | 首桶 `ref=calendar:2026-12-10` | **PASS**：`{"kind":"calendar_day_count","value":0,"ref":"calendar:2026-12-10","ts":"2026-12-09T16:19:39.899Z"}`（= 本地 00:19:39）；`last-sample` 日历 `bucket:"2026-12-10T0" recorded:true` |
| ③ | 不允许连续 2 桶 `stale_source` | **PASS**：全流 `stale_source` 计数 **0**（207 行） |

## 2. 部署（一条命令，`hong-deploy-test.sh`）

```bash
bash scripts/hong-deploy-test.sh <serial>
```

- **部署前**：载荷闸 `deploy.sh --check-payload` = EXIT 1，91 插件文件「异 4」= `lib/observe.js` / `index.js` / `test/observe.test.mjs` / `test/sampler.test.mjs`（`srcTime` 四件，应然）；仓库 zip sha256 `aa1686350…`。
- **装配**：`payload written: 97M`；`载荷新鲜：91 个插件文件与 host/ 源码逐字节一致`。
- **构建**：`BUILD SUCCESSFUL in 5 s 645 ms`（ArkTS 0 error，WARN 均为既有）。
- **安装启动**：`Smoke: PASS`；`进程已重启：OLD_PID=57526 → NEW_PID=58628`。
- **收尾**：还原部署前 zip，sha256 `aa1686350…` 与部署前逐字节一致；部署后再跑 `deploy.sh --check-payload` 回到 EXIT 1（设计如此，仓库发布产物不变）。
- **设备首启解包**：`payload.stamp` `101183674 → 101189230`（新 zip 字节数）；`profile template: installed ohos`（00:59:17）；`bridge: listening on 127.0.0.1:4517`。
- **设备插件文件已更新**：`observe.js` 13036 B（11 处 `srcTime`）、`index.js` 54234 B（3 处），mtime 00:59。

## 3. 部署后回读：新行 `srcTime ≠ ts`（**PASS**）

部署后首个新 turn = 01:29:24（App 前台 advice interval；`diag/chain.jsonl`：`advice-model:interval`），新增 2 行（207→209）：

```json
{"v":1,"kind":"calendar_day_count","value":0,"ref":"calendar:2026-12-10","source":"system","status":"proposed",
 "ts":"2026-12-09T17:29:24.280Z","srcTime":"2026-12-09T16:59:00.000Z"}
```

- `ts`（记录时刻）= 17:29:24Z；`srcTime`（源快照写出时刻）= 16:59:00Z → **差 30m24s，`srcTime ≠ ts` PASS**。
- 这条正是 `srcTime` 要治的形态：0 值来自 **00:59 写的 `DEVICE-STATE.md`**（该文件 30 分钟阈值才刷新，01:29 采样时 stamp 仍是 00:59）。
  旧形状只有 `ts`，事后无法区分「刚采的 0」与「30 分钟前快照的 0」；现在一行能自证。
- `last-sample`：日历/场景均 `bucket:"2026-12-10T1"`、`recorded:true`、`reason:"recorded"`。
- `stale_source` 计数仍 **0**（§4③③ 成立）；跨午夜首桶（§4③②）复核仍在。

## 4. 回归 / 基线（可复跑，全部在部署后跑）

| 项 | 命令 | 结果 |
|---|---|---|
| 单测（本轮两文件） | `node --test test/observe.test.mjs test/sampler.test.mjs` | **43/43** |
| 单测（全包） | `node --test test/*.test.mjs` | **163/163** |
| 官方门 | `bash scripts/test.sh unit` | **全部通过（15 套）**，dsh-ontology 163 |
| 底座基线 | `bash scripts/hong-base-check.sh` | **36/36** |
| 投影 | `node scripts/hong-view-check.mjs` | **PASS**（`{memoryCount:2,name:陈景翀}`；surface 同刻差 0s） |
| 载荷闸 | `bash scripts/deploy.sh --check-payload` | EXIT 1（zip 已还原，设计如此） |

## 5. 未验 / 未做（诚实）

1. **`docs/` 未回写「已部署」**：`docs/BASE-STATUS.md` 页头/§1/§5、`docs/BASE-SIGNALS.md` §5.3/§6 仍写「源码已实现、未部署」——
   本槽红线（docs 是发布目录，按槽分离），**docs 槽待办**：改为「已部署（12-10 00:5x）→ 真机新行 `srcTime≠ts` 已验证（209 行）」。
2. **跨午夜 `stale_source` 的「应然」未再触发**：因写端刷新链活着（§4③①），跨午夜采样读到的是当天快照，没有产生 `stale_source`——
   这是「没发生」不是「修好了」；该 fail-closed 分支的离线证据在 `src-time-20261209/sim-output.txt`（未刷新 → stale_source）。
3. 换真机 `<serial>` 仍是行为线前置（本轮设备是旧平板 `6MFGK...`）。
4. 场景同秒去重（`SceneCollector.ets` 别人 WIP）、自由文本旁路（`RESTRICTED-VIEW.md` §5.5）等其余缺口不变。

## 6. 边界

- 部署只走 `hong-deploy-test.sh`（重打 payload + 退出自还原 zip）；**没手动改** `dsh-payload.zip` / 签名材料 / 发布配置 / 支付。
- 没写 `docs/`；没碰别人 ArkTS WIP、`lib/render.js`、`lib/vocab.js`；没改定时任务。
- 页面监视器 `pid 18154` 22:56 起 120 分钟自然结束（00:56），窗口内 **0** 条 `PAGE_LEFT`/`STALL`、`topWindow=app` 全程——
  其最终日志已随本槽入库（`midnight-precheck-20261209/page-watch-run.log` 追加段，至 00:54）。
