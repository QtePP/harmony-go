# srcTime「已部署」docs 回写结果（2026-12-10 02:5x · 鸿·中台底座 02:50 槽）

> 槽 = `schedule-4c9f4a3c`（鸿·中台底座 02:50）。执行 00:50 收口「下次 ①」：两页 docs 把「源码已实现、未部署」
> 改成「已部署（12-10 00:5x）→ 真机新行 `srcTime ≠ ts` 已验证」。设备 `<serial>` 在线（pid 58628）。
> **本槽只做这一件**；只读 hdc，**不部署、不改代码、不写设备文件**。

## 1. 真机复核（02:50，只读；原始输出 `live-read-0250.txt`）

- 观测流 **211 行**（21:51 为 201；00:50 部署后 207→209；01:29 / 02:29 各 +2）= `calendar_day_count` **111** + `scene_state` **100**。
- 带 `srcTime` 的行 **2 条**（部署后新增）：
  - `ts 2026-12-09T17:29:24.280Z` vs `srcTime 2026-12-09T16:59:00.000Z` → 差 **30m24s**（00:5x 已验）
  - `ts 2026-12-09T18:29:24.082Z` vs `srcTime 2026-12-09T18:03:00.000Z` → 差 **26m24s**（本槽复核）
- 两个 `last-sample` 均 `bucket:"2026-12-10T2"` `recorded:true` `reason:"recorded"`；全流 `stale_source` = **0**。
- 设备未锁屏、App 前台、pid **58628**（部署时重启后的 pid，未再变）。

## 2. docs 改动（两页，逐行）

- `docs/BASE-STATUS.md`：
  - 页头 → `2026-12-10T02:5x`，维护行补「12-10 02:5x `srcTime` 已部署回写」；
  - §0 → 「真机验收（最近复核 2026-12-10 02:50）」、pid 58628、211 行、`srcTime` 已部署；
  - §1 行为流行 → 211 行（111/100）、旧 209 行无 `srcTime` + 新 2 行可自证、last-sample 02:29 拍；
  - §1 缺口列 → 「已部署 ✅」+ 01:32 30m24s / 02:50 26m24s；
  - §5 → `srcTime` 行改「已收口」（含 `stale_source` 应然未触发的诚实句）、§4③ 行改「已验 3/3 PASS」。
- `docs/BASE-SIGNALS.md`：
  - §3 示例 JSON 换成 12-10 00:5x 部署后真机首行 + 一句「两个时间戳差 30m24s」的注；
  - §5.3 「未部署」→「已部署（12-10 00:5x）+ 真机新行」；
  - §6 回读口径 ④ → ✅（并写明跨午夜 `stale_source` 应然未再触发）；
  - §8 变更历史倒序补本槽一条（含门禁 id）。
- 过期标记核对：`未部署` 只剩 §8 历史条目 1 处（21:15 条目，历史不改写）。

## 3. 回归 / 门禁（可复跑，输出 `checks.txt`）

| 项 | 命令 | 结果 |
|---|---|---|
| 底座离线基线 | `bash scripts/hong-base-check.sh` | **全通过（36 项）** |
| dsh-ontology 单测 | `node --test test/*.test.mjs`（在 dsh-ontology 目录） | **163/163 pass**（observe 27 / sampler 16） |
| 官方门 | `bash scripts/test.sh unit` | **全部通过（15 套）** |
| 文档引用 | `node scripts/check-doc-refs.mjs` | OK（23 section ids / 7 anchors / 108 files） |
| OSS 卫生 | `node scripts/check-oss-hygiene.mjs` | 632 文件 ✓ |
| 门禁 | `gate g20261209185249-d13k` | **7/7 PASS**（unit / tests / refs / oss / base / docs-claim / live-evidence；close `2026-12-09T18:53:38Z` = 本地 02:53:38） |

## 4. 未验 / 未做（诚实）

1. **跨午夜 `stale_source` 的「应然」分支仍未再真机触发**：写端刷新链健康（00:33 还在刷），跨午夜采样读到的是当天快照——
   **没发生 ≠ 修好**；该 fail-closed 分支的离线证据在 `.hong/evidence/src-time-20261209/sim-output.txt`。
2. **旧 209 行无 `srcTime`**：历史行不可自证，不改写（§6 ③ 的应然）。
3. 其余缺口不变：换真机 `<serial>` 是行为线前置；场景同秒去重等 `SceneCollector.ets` WIP 主人；
   `EntryAbility.ets` 2 行接线等 WIP 主人。

## 5. 边界

- 没改代码、没部署、没写设备文件（只读 hdc）、没做屏操作；没碰 `dsh-payload.zip` / 签名 / 发布 / 支付；
  没碰别人 ArkTS WIP（`render.js` / `vocab.js` / `EntryAbility.ets` 等）、没改定时任务。
- 本槽只改 docs 两页 + 本证据目录 + `.hong/next.md` 追加。

## 6. 下次（交接）

1. docs 线**已无 `srcTime` 待办**。
2. 行为线前置：**换真机 `<serial>`** 后重验采样链与新行 `srcTime`。
3. 若还要证 `stale_source` 应然分支：等写端停摆 >35 分钟的窗口，或做「模拟旧 stamp」的离线重放（别为验而停写端）。
