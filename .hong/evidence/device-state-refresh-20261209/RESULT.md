# 证据 · 2026-12-09 06:5x · `DEVICE-STATE.md` 只在启动写一次 → 采样/卡片跨日读旧数据（真因修复，离线 PASS，未部署）

> 线：鸿 · 中台底座（`schedule-4c9f4a3c`）· 设备 `<serial>`（在线、未锁屏、App pid 23816、屏幕 DIM）
> 采样时刻：2026-12-09 06:51–06:56 +08:00 · 结论：**离线 PASS，真机未验（等 11:55 监视器结束后部署）**

## 1. 现场（设备原文，不是推断）

- `DEVICE-STATE.md`（`hdc file recv` 原文见本目录 `DEVICE-STATE.md`）：
  - 设备 `ls -l`：`-rw-rw---- ... 260 2026-12-08 00:00 .../files/workspace/DEVICE-STATE.md`
  - 内容：`- 时间：2026-12-08 00:00`
  - 现在 12-09 06:5x → **快照已 30.9 小时没更新**；App pid=23816 自 12-08 00:00 起没重启（该文件只在 boot 写）。
- 观测流（`ontology/behavior/events.jsonl`，`hdc file recv` 171 行）：
  `calendar_day_count` **91 行全 0（91/91）**，其中 12-09 当天 **7 个小时桶**（00–06）都记着
  `ref=calendar:2026-12-09` —— 数据来自 12-08 的启动快照，**可证伪**。
  同刻 `last-sample（日历）` = `{"recorded":true,"reason":"recorded"}`（设备上跑的还是旧 `observe.js`，04:5x 的 `stale_source` 守卫尚未部署）。
- 采集健康（`node scripts/hong-device-status.mjs`，全文 `status-at-0655.txt`）：设备在线 / 未锁屏 / pid 23816 /
  最近 turn 1 分钟前 / 今天 7/7 桶；page-watch 监视器（pid 29988，23:55→11:55）在跑，
  自 01:50+08 `aa start` 恢复后无自然 PAGE_LEFT / STALL。

## 2. 改法（一个纯判据 + 一个调用点；未提交、未部署）

根因：`NodeHost.writeDeviceState()` 只在 boot（`NodeHost.ets:105` 唯一调用点）写一次，而 App 可以连续跑 30+ 小时。

| 文件 | 改动 |
|---|---|
| `entry/src/main/ets/common/DeviceStateRefresh.ets`（新） | 纯函数 `shouldRefreshDeviceState(stamp, now, maxAgeMinutes=30)` → `{refresh, reason}`；判据优先级：坏 stamp `no_stamp` / 未来 stamp `future_stamp` / **跨日必刷 `stale_day`** / 同日超 30 分钟 `stale_age` / 否则 `fresh`。不 import 任何 `@ohos`，host 侧可测。 |
| `entry/src/main/ets/host/NodeHost.ets` | `writeDeviceState` 成功写后记 `deviceStateStamp`；新增 public `refreshDeviceStateIfStale(context)`（互斥、失败静默）；文件头/尾与「鸿」AGENTS.md 文案同步。 |
| `entry/src/main/ets/entryability/EntryAbility.ets` | `collectSceneQuietly()` 第一行调用刷新——它已在 onCreate / onForeground / 5 分钟 interval 三处被调，**一个调用点覆盖三种触发**。 |
| `entry/src/main/ets/host/NodeHost.ets`（技能正文） | device-check / daily-brief 两个内置技能文案同步 + 版本 `'1'→'2'`（不 bump 既有安装拿不到新正文）。 |
| `entry/src/test/DeviceStateRefresh.test.ets`（新）+ `List.test.ets` | 7 条 host-side 用例：真机夹具（12-08→12-09）、20min 不刷、31min 刷、跨午夜、空/坏格式、未来 stamp、阈值常量。 |

## 3. 验证（可复跑）

| # | 命令 | 结果 |
|---|---|---|
| ① 红 | `bash scripts/test.sh local`（先把 helper 换成 stub = 当前「启动后不刷新」行为） | ✗ **5 个断言失败**：跨日 / 超阈值 / 跨午夜 / no_stamp / future_stamp 全红（`red-local.log`） |
| ② 绿 | 同上（真实现） | ✓ 全部通过（17.4% 行覆盖；`green-local.log`） |
| ③ 覆盖证明 | `entry/.test/.../coverageReport.json` 提取 | `DeviceStateRefresh.ets` **32/36 行 = 88.89%**、functions **2/2**、branches **14/18**；两个函数各执行 **7 次** = 7 条用例都跑了（`coverage-extract.txt`） |
| ④ arkts 门 | `bash scripts/test.sh arkts` | ✓ **97 个文件**无 error（含未跟踪的新 `.ets`；`arkts.log`） |
| ⑤ 底座基线 | `bash scripts/hong-base-check.sh` | ✓ **36 项全过**（`basecheck.log`） |

红证有牙齿：stub 就是线上行为，5 条失败断言打出的正是真机那种「12-08 的快照在 12-09 仍判新鲜」。

## 4. 真机判据（部署后才能打勾，现在只能写「未验」）

部署在 **11:55 监视器自然结束后**（12:50 槽），必须把本轮改动一并带上。

1. **部署后立刻**：`hdc file recv .../files/workspace/DEVICE-STATE.md` → `- 时间：` = 12-09；`ls -l` mtime = 重启时刻。
2. **刷新真的发生**（不重启也算）：部署后间隔 **>35 分钟**取两次 `ls -l` mtime / `- 时间：`，**mtime 必须前进**且 app pid 不变（排除「靠重启刷新」的假象）。
3. **跨午夜**（今晚 00:00 后 ≤35 分钟）：`- 时间：` 变 12-10；`ontology/behavior/events.jsonl` 里 12-10 首个桶 `ref=calendar:2026-12-10` 且不再是旧值。
   允许「午夜后第 1 个桶因 00:0x 采样早于首次 5 分钟刷新而 `stale_source`」，**不允许连续 2 个桶**。
4. **卡片同源**：卡片「今天 N 个」== 刷新后的 `- 今天的日程：` 行（04:5x 相邻发现：`WidgetState` 读同一文件）。
5. **技能版本**：设备 `<dsh-home>/skills/.skills-version` 里 `device-check=2`、`daily-brief=2`。

## 5. 部署批次（12:50 槽必须一起带，不要拆）

按 D-011「真机 PASS 后才 commit」，以下都还是工作区未提交改动，部署时整棵树一起构建：

- 12-08 23:35 auto-capture name 抽取修复（`lib/auto-capture.js` + test）
- 02:5x 留迟补洞（`lib/scene-backfill.js`(新) / `index.js` / test / `scripts/hong-behavior-gaps.mjs`(新) / `scripts/hong-base-check.sh`）
- 04:5x 日历 stale fail-closed（`lib/observe.js` / `observe.test.mjs` / `sampler.test.mjs`）
- **06:5x 本轮**：`NodeHost.ets` / `common/DeviceStateRefresh.ets`(新) / `test/DeviceStateRefresh.test.ets`(新) / `test/List.test.ets` / `EntryAbility.ets`

⚠️ `EntryAbility.ets` 另含**别人 12-04 的未提交 WIP**（1004 行 ArkTS，5 天未动）。本轮只加 2 行
（`import NodeHost` + 刷新调用），没动他们的行；部署本来就会一并带上，记录在案。

## 6. 边界

- 没 deploy、没写设备文件（只读 `hdc file recv` / `ls`）、没动 `dsh-payload.zip` / 发布 / 签名 / 支付、没写 `docs/`、没改定时任务。
- 本轮**没有**误跑 `assemble-payload`（02:5x / 04:5x 的事故形状没有重演）。
- 真机行为 = **未验**：本轮结论全部来自离线门 + 设备只读拉取；说「done」要等部署后按 §4 打勾。
