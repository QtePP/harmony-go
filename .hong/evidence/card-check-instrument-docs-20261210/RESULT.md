# 08:50 槽收口 · BASE-STATUS §3.5 回写（卡面验收仪器 12-10 两处修复）+ 设备巡检 · 门禁 `g20261210005230-38fs` PASS（7/7）

> 本槽 = `schedule-4c9f4a3c`（鸿·中台底座 08:50）。执行 06:50 交接「下次 ② = 唯一未做的文档待办」：把 12-10 04:5x
> 卡面验收仪器两处修复回写进 `docs/BASE-STATUS.md` §3.5。设备在线 `<serial>`，未锁屏、屏幕 DIM。
> **本轮只读 hdc：未部署、未改代码、未 force-stop、未翻页、未写设备文件。**

## 0. 交付（一件）

`docs/BASE-STATUS.md`：
- §3.5 标题加「12-10 仪器两处修复」；新增一条「仪器两处修复（2026-12-10 04:5x 真机；`--force-stop` 7 条路径首次 PASS）」——
  ① `Home` 必须用字面量 `uitest uiInput keyEvent Home`（`keyEvent 3` 在本机不是 Home，旧写法 = 没按键）；
  ② 「App 是否在前台」探针只看根窗口第一个 bundleName（旧口径 `grep -c 'com.qtepp.harmonygo'` 会命中桌面卡片
  节点 id `CardsView_CardFrame_com.qtepp.harmonygo_<uuid>`，卡片可见时桌面必被误判 → 7 路径永远「未验 exit 2」）；
  修后真机 PASS、`--selftest` 36 项；**未执行分支**：7 条路径的翻页分支（卡片在首页，path「原地」即命中）。
- 页头（第 3 行）加「12-10 08:5x §3.5 卡面验收仪器回写」时间线。
- 门禁：**`g20261210005230-38fs` PASS 7/7**（closed 2026-12-10T00:53:15Z = 本地 08:53:15），
  义务 = unit / refs / oss / base / card-selftest(36) / docs-claim / evidence(file, 04:5x PASS 原文)。

## 1. 巡检（前置只读；A 断言）

| # | 断言 | 证据 |
|---|---|---|
| A1 | 设备在线、未锁屏、App 在跑 | `锁屏：否（0） · App：在跑 pid=15776 · 屏幕：DIM`（`device-status.txt`，08:52:11） |
| A2 | **5 分钟 interval 活着（两采判定）** | 一采 08:51 mtime/1593 行、尾 `ts=00:51:24.260Z`；二采 08:56:40 → **1594 行**、尾 `ts=00:56:24.260Z`，δ=**300.000s**（`sample2.txt`、`device-state-tail3.jsonl`） |
| A3 | App 前台计时连续（未重启） | 尾三行 `durationMs 13800220 → 14100223 → 14400221`，增量 **+300003 / +299998 ms**（起点≈04:56，连续 ~4h） |
| A4 | 30 分钟采样器/观测流稳定（本小时桶已落） | `ontology/behavior/events.jsonl` **223 行**（calendar 117 + scene 106）；两 `last-sample` 均 `{"bucket":"2026-12-10T8","recorded":true}`；尾 40 行 `stale_source`=0 |
| A5 | 受限视图重启/运行后仍白名单 | 投影 `{"memoryCount":2,"name":"陈景翀"}`；`hong-view-check` **PASS**（投影 + A2UI surface，mtime 差 0s，exit 0） |
| A6 | 卡片注册与推送正常 | `hong-device-status`：卡片注册 `["1253384991","105636407"]`、最后 push 4 分钟前、最近 turn 26 分钟前 |

> **口径钉清（06:50 槽 A2 的歧义）**：「5 分钟 interval」是 `<dsh-home>/behavior/events.jsonl`（设备状态流，821 KB / 1594 行级），
> 不是 `<dsh-home>/ontology/behavior/events.jsonl`（观测流，223 行、小时级）。两个同名文件，两个管线。

## 2. 静态证据（文档断言与代码一致）

- `script-evidence.txt`：`keyEvent Home` 字面量（`scripts/hong-card-check.mjs:304`）、
  `isAppForegroundLayout` 只看根窗口 bundleName（`:571-580`，第 459 行注释写明「桌面卡片 frame id 会误判」）、
  旧口径 grep 已从脚本消失（**0** 命中）；`selftest` 36 项 exit 0（`selftest.txt`）。
- 04:5x 原始取证（历史，未改写）：`../keyevent-home-20261210/`（`keyevent-test.txt` 受控实验 / `old-probe-on-desktop.txt`
  旧探针在桌面取值 = **1** / `card-check-after-fix-3.txt` 修后 PASS 原文）。

## 3. 未验（诚实）

- 7 条路径的**翻页分支**本轮仍未执行（卡片在首页，path「原地」即命中）——已写进 §3.5「未执行的分支」。
- 失败关闭反例（删投影→卡片掉 0）仍做不了：`hdc file send` 写 App 沙箱被拒（04:53 实测 permission denied），
  等 App 调试开关（`docs/FAIL-CLOSED-PROBE.md`）；关权限反例需人在设置里关。
- `BASE-STATUS` §0/§1 的行数口径仍是 **02:50 快照**（211 行 / 2 条 `srcTime`）——08:50 实测已 **223 行 / 4 条**
  （00:26 那拍新增 2 条带 `srcTime`）。本轮只做 §3.5，未动状态页计数（不是过期撒谎：§0 标的是「最近复核 02:50」）；
  需要刷新时另走一次状态页回写，别和 §3.5 混成一笔。

## 4. 边界

没部署、没改代码、没写设备文件（只读 hdc）、没 force-stop/翻页（故无 MANUAL-CONTROL-WINDOW 行）、
没动 `dsh-payload.zip`/签名/发布/支付、没碰别人 ArkTS WIP（`Index.ets`/`EntryAbility.ets`/`WidgetState.ets`/
`render.js`/`vocab.js`）、没改定时任务；共享文件（`.hong/next.md`）只追加。

## 5. 文件

- `device-status.txt` — `node scripts/hong-device-status.mjs` 原样（08:52:11，exit 0）
- `sample2.txt` — 二采（08:56:40）设备时间 / 设备状态流 ls/wc/tail-3 / 观测流 wc/tail-2
- `device-state-tail3.jsonl` — 设备状态流尾 3 行原文（算 δ 与 durationMs 用）
- `selftest.txt` / `view-check.txt` — `hong-card-check --selftest` 36 项 / `hong-view-check` 双 PASS
- `script-evidence.txt` — 两处修复的静态 grep + `git show eaf47ac --stat`
- `pre-edit.txt` — 编辑前 §3.5 原文与 `git log -3`（「改前先看卡片线是否已改」：HEAD 仍是 `eaf47ac`）
