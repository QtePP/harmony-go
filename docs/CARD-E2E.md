# CARD-E2E.md — 桌面 FormKit 卡片的端到端闭环（v0）

> 2026-12-04 · 配套脚本 `scripts/card-e2e.mjs`（闸）+ `scripts/card-loop.sh`（闭环入口）
> 关系：`scripts/e2e-acceptance.mjs` 回答「装得上 / 跑得通 / 能感知（存在性）」；
> 本文件回答「**卡面那句话是不是真的**」——采集→聚合→快照→推送→卡面→隐私→回流，逐段可重算。

## 0. 一句话

卡片的端到端不是「有个 state.json」——是**卡面每个字都能由原始证据重算出来，且没有禁用值从旁路上桌面**。
六段里任何一段 FAIL，退出码 1；证据不足不许算绿。

## 1. 闭环的六段（每一段都对应一个代码位置）

| # | 段 | 验什么 | 判据（机器怎么判） | 失败归因 |
|---|---|---|---|---|
| 1 | 采集 | `behavior/scene.json` 的 9 块 schema；`events.jsonl` 最近 20 行 schema 稳定、无同秒重复 | 字段类型/取值域；`ts` 可解析；`location` 允许 -999（未授权是**可解释状态**，不是失败） | `SceneCollector.ets` |
| 2 | 聚合 | `state.summary` 与窗口内原始事件**逐项对得上** | 从 `events.jsonl` 重算：主运动/占比（60% 阈值）、在家/在外、可能睡了/在路上、Wi-Fi/流量/离线、电量最低、周末、最长连续分钟、**顺序**（2×2 只显示前两行）、≤52 字 | `SceneAggregator.ets` |
| 3 | 快照 | `widget/state.json` 形状 | `status ∈ {idle,running,approval}`、summary 非空且 ≤52、updatedAt 是时间戳、memoryCount 非负整数 | `WidgetState.publish` |
| 4 | 推送 | 内容真的推出去了 | `card-metrics.jsonl` 里有 `event=push` 且 `|ts - state.updatedAt| ≤ 2s`，`push.status === state.status`；`forms.json` 为空 → UNVERIFIED（没放卡） | `WidgetState.refresh` |
| 5 | 投影+隐私 | `operator-view.json` 只有白名单键；summary/卡面无禁用谓词值 | `verifyProjection()`（单一来源 `lib/view.js`）+ `counts.facts` 对账；用 `vocab.js` 全谓词减去白名单得到禁用集，扫 summary 与卡面文本（**只比内存，证据只落「谓词×命中数」+掩码样本**） | `lib/view.js` / `RESTRICTED-VIEW.md` §3/§4 |
| 6 | 卡面+回流 | 卡面文本与快照/规则一致；用户从卡片点回来过 | `uitest dumpLayout` 抓桌面页（`--home` + `--pages N` 自动翻页），比对状态词/摘要前缀/记忆行/猜测行/日程行；`card-metrics` 有 `open source=widget` | `WidgetCard.ets` / `FormLink` |

**为什么第 2 段要重算而不是信 state.json**：state.json 是「写端自己说的」。
只有从 `events.jsonl` 重新算一遍，才能证明「卡面那句话不是某个环节随手写死的」。
聚合规则在 `.ets` 里没法被 node import，所以这里**不复制生成逻辑，只写断言**：每个文案 token 都必须被窗口证据支持。

## 2. 一条命令

```bash
# 闸（会红；无设备 SKIP，exit 2）
node scripts/card-e2e.mjs
node scripts/card-e2e.mjs --home --pages 3      # 自动回桌面并翻 3 页找卡片（dump 失败自动退到截图 OCR）
node scripts/card-e2e.mjs --layout /tmp/layout.json   # 用手上的 dumpLayout 验卡面
node scripts/card-e2e.mjs --out /tmp/evidence --min-coverage 80

# 闭环（闸 + 归因 + 可自愈补救一次 + 记账）
bash scripts/card-loop.sh
bash scripts/card-loop.sh --pages 4 --min-coverage 80

# 仓库总门里也有这一档
bash scripts/test.sh card
```

退出码：`0` 绿 / `1` 有 FAIL / `2` 无设备 / `3` 无 FAIL 但覆盖率 < 阈值（UNVERIFIED 太多，不许算绿）。

## 3. 「会红」的证据（红证）

闸必须能红，否则等于没有闸。本轮的负例（造一份**卡面与快照不符、且带禁用值**的 layout）：

```
✗ card-face: 卡面摘要与 state.summary 不符（应含「过去 1 小时：一直待着…」）；猜测行「你能做什么？」≠ 按规则应为「你记得我什么？」
✗ privacy-scan: 禁用谓词值命中 1 处：allergy（掩码 花… 长度 2）在 卡面
退出码：1
```

红证用的 layout 只落 `/tmp`，**不进仓库**（证据目录里也不会出现原文）。

## 4. 证据与台账

`scripts/card-loop.sh` 每次运行建一个目录：

```
.hong/evidence/card-e2e/<YYYYmmdd-HHMMSS>/
  arkts.log        离线门
  gate.log         设备门原始输出
  report.md        人读（表格 + PASS/FAIL）
  diagnosis.md     失败项 + 下一手（没有 FAIL 时列 UNVERIFIED 及其原因）
  result.json      机器读（checks[].id/stage/status/detail/hint + coverage + exit）
  scene.json / events.jsonl / state.json / forms.json / operator-view.json /
  card-metrics.jsonl / DEVICE-STATE.md / layout-page*.json / layout.json
```

`.hong/evidence/card-e2e/ledger.jsonl`（append-only）一行一次：

```json
{"ts":"…","exit":0,"coverage":91,"failed":[],"unverified":["card-face"],
 "remediated":false,"arkts":"PASS","out":"20261204-010706"}
```

**台账是趋势判断的唯一依据**：单次 PASS 只说明「此刻」，连续 N 次的 coverage/exit 才说明「环路在不在」。

## 5. 自动补救（闭环的「环」在哪）

只有**可自愈**的失败才会动手（`card-loop.sh` 的 ③④ 段）：

| 失败项 | 自动动作 | 为什么算可自愈 |
|---|---|---|
| `scene-freshness` / `aggregate-consistency` / `push-chain` / `snapshot-shape` | `aa start` 拉前台 → 等 15s（onForeground 会采集+推送）→ 复跑一次 | 这三类是「上游没跑/跑晚了」，重放一次就能排除 |

**不可自愈**（不动手，只给下一手）：`privacy-scan`（契约问题，要人判断）、
`projection`（写端/白名单违约）、`scene-schema` / `scene-history`（代码回归，要改 `.ets` 重装）、
`card-face`（多半是卡片被重装移除，要人手重加）。

补救结果写进 ledger 的 `remediated`；**补救后仍红就 exit 1**，不会因为「重试过」而变绿。

## 6. 边界（诚实）

- 设备侧只读；唯一动作是 `--home`（按 Home 回桌面）与补救时的 `aa start`（不装包、不改配置、不点卡片）。
- 卡面（`dumpLayout`）是**尽力项**：应用在前台、或卡片不在桌面任何一页时记 `UNVERIFIED`，**不是 FAIL**，也不许算 PASS。
- **实测（2026-12-04）**：`uitest dumpLayout` 是否包含 FormKit 表单节点**是偶发的**——01:11 有、01:15 连续 6 次没有；
  而且主页/负一屏都会出现。所以 dump 只是**第一证据源**，不再是唯一判据。
- **第二证据源：截图 OCR**（2026-12-04 加）。dump 扫描失败时，gate 会自动 `snapshot_display` 截图并用**本地 Vision OCR**
  （`scripts/ocr.swift` + `scripts/read-image.sh`，不联网）读屏：屏幕上有什么就认什么——这正是「用户能感知」的证据。
  判据与 dump 完全相同，唯一差别是**文本归一化**（去掉所有空白再比，因为 OCR 会丢空格/拆行）；旁证 `SELFCON` 的 PASS 行会标「来源=截图 OCR」。
  关掉：`--no-ocr`。
- 隐私扫描只覆盖「本体禁用谓词的值」+ 通用泄漏形状（`sk-…` / `/data/` / `session-…` / `.jsonl`）；
  它挡不住「模型用没见过的说法描述敏感事实」——那靠契约（summary 只许场景摘要）而不是靠扫描。
- 读 `snapshot.json` 只为拿禁用值做内存比对；证据里只落掩码样本，不落原文。
- **不自动改代码**：闭环止于「定位 + 下一手」，改由人/上层决定。

## 7. 与其它文档的关系

- `docs/RESTRICTED-VIEW.md` — 白名单契约；本闸的第 5 段是它的机器版（`lib/view.js` 单一来源）。
- `docs/ACCEPTANCE-RUNBOOK.md` — 装得上/跑得通/能感知的总闸（`e2e-acceptance.mjs`）。
- `.hong/next.md` — 「加回桌面卡片」的坐标与步骤（重装会移除卡片，这是 card-face 最常见的 UNVERIFIED 原因）。
- `.hong/today.md` — 每次跑完的那一行（时间 + 命令 + exit + evidence 目录）。
