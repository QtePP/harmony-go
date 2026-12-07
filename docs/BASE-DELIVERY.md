# BASE-DELIVERY.md — 鸿·中台底座：交付了什么、验到哪、明确没做什么

> 2026-12-06T19:05+08:00 · 鸿 · 中台底座线（`session-231b2bc4`）
> 这一页是**入口**，不是新机制：陈景翀 2026-12-01 的架构里「统一底座 + 受限视图 + 工具注册/A2UI」三段，
> 现在**都有代码、有单测、有真机证据**。细节在链接的页面里，这里只说「交付了什么」和「没做什么」。

## 1. 三段交付（都有真机证据）

| 架构段 | 交付物 | 真机证据 |
|---|---|---|
| 统一底座（一份画像） | `ontology.db`（facts）+ 投影写入端 `ontology/operator-view.json` | `facts=2`（`name=陈景翀`、`allergy=花生`）；投影 `{memoryCount:2, name:陈景翀}`；`hong-view-check` PASS |
| 统一底座（时空连续行为） | 场景快照 → 有界观测 `scene_state`（5 个 kind 之一）+ `behavior/events.jsonl` | 观测 **113 行**（`calendar_day_count` 62/62 桶、`scene_state` 51/51 桶、**0 重复**）；跨日换日两次实测正确（12-06→07、12-07→08）；reason 词表含 `record_skipped`/`record_failed`。**注意**：采样率取决于 App 是否在前台（今天 12-08 凌晨覆盖 2/24），不是 24h 连续 |
| 受限视图 | `lib/view.js operatorView()`（白名单在代码、不可配置）+ `verifyProjection()` | 卡面（OCR）`花生/过敏/allergy/王芳/relation/中文/简洁` **全 0 命中**；19:01 卡面 PASS |
| 工具注册 | `boot-report tools(40)` 含 `calendar_today`（只出 count/busyHour/unreadable，永不返标题） | 云轮次成功（`context-ledger` 有 `p=deepseek-official/m=deepseek-flash/ctx=12038/tools=9250`，无 `Invalid tools[0].name`） |
| A2UI（下发侧） | `ontology/surface.json`（`createSurface`，dataModel 只装白名单）+ 参考渲染器 | 结构 PASS（`validateMessage`）+ 可渲染 PASS（`@path` 解出 `Text#memoryCount=2 / Text#name=陈景翀`）+ 两份 mtime 同刻（差 0s） |

## 2. 三条常用命令（底座这条线的「开机自检」）

```bash
bash scripts/hong-base-check.sh              # 离线基线：29 项，全绿（含各仪器自测与红证）
node scripts/hong-device-status.mjs          # 设备：在线/锁屏/App/最近 turn/观测桶/last-sample/卡片 push
node scripts/hong-view-check.mjs             # 投影 + A2UI 下发：结构 + 一致性 + 出口码（0=PASS/2=未验）
```

## 3. 明确没做的（别把下面当已完成）

| 项 | 现状 | 归属 |
|---|---|---|
| A2UI **渲染器/消费者** | 只有参考渲染器（脚本解 `@path`），**没有任何运营位在消费** | 需先定「谁来渲染」（卡片仍走 ArkTS，不走 A2UI） |
| 失败关闭**真机反例** | 只有代码 + 单测证据；删投影→卡片掉 0 在设备上做不了 | 等卡片线做 `FAIL-CLOSED-PROBE.md` 的「模拟投影缺失」开关 |
| 卡面 UI 验收 | **已真机连续两次 PASS（2026-12-06 21:0x / 22:0x，内容更新于时间在走）**：`hong-card-check --no-nav` 截当前屏 OCR 到「记住2件事 / 内容更新于 20:32 / 过去1小时：一直待着，」，非白名单 0 命中 | — |
| 代理执行（绑卡/支付） | **只设计不接**（红线） | — |

## 4. 边界（这条线一直守的）

- **不动** `dsh-payload.zip`：部署用 `hong-deploy-test.sh`（重打 → deploy → 退出还原，sha256 前后一致）；
  `deploy.sh` 有载荷新鲜度闸，旧 zip 会被拒绝。
- 端侧内存→卡片**不脱敏**（陈景翀 18:13 原话）；出设备/进公开仓库才脱敏。
- 只测别人代码、不改别人 ArkTS/WIP；不编 fact；不动别人的 gate 与 `brain/router/`。

## 5. 想继续推进时先看

1. `docs/BASE-STATUS.md` —— 分层现状 + 验收姿势 + 设备操作约束（多设备/锁屏/force-stop 都踩过）。
2. `docs/BASE-SIGNALS.md` —— 观测契约、去重、reason 词表、节拍驱动源（advisory 每 30 分钟）。
3. `docs/RESTRICTED-VIEW.md` —— 白名单与 R4 边界；`docs/TOOL-REG-AND-A2UI.md` —— 工具与 A2UI 两段。
