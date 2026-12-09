# 06:50 槽 · 设备巡检（只读）— App 在 04:5x 双 force-stop 后自行恢复，interval/采样器都在走

采样：主机 `2026-12-10 06:51:17 CST`／设备 `Thu Dec 10 06:51:18 CST 2026`（二采 06:56，为判 interval 落盘必须两采）。
设备：`<serial>` · MLR-AL00 · OpenHarmony-7.0.0.111 / API 26。**本轮只读 hdc，未部署、未 force-stop、未翻页、未写设备文件。**

## 断言（全部可复跑，输出见 `status.txt` / `device.txt`）

| # | 断言 | 证据 |
|---|---|---|
| A1 | 设备在线、未锁屏、App 在跑 | `锁屏：否（0） · App：在跑 pid=15776 · 屏幕：DIM`（04:5x 两次 force-stop + aa start 后 pid 从 58628 → 15776，属预期） |
| A2 | 5 分钟 interval 活着，节拍未漂 | `behavior/events.jsonl` 尾 4 行 ts `22:36:24.232Z / 22:41:24.224Z / 22:46:24.226Z / 22:51:24.227Z` → Δ = **299.992 / 300.002 / 300.001 s**，mtime `06:46`→`06:51`（06:51:17 首采时未落、06:51:5x 二采落盘） |
| A3 | App 前台计时连续，无人肉重启 | `durationMs` `6000191 → 6300186 → 6600186 → 6900189`，每拍 **+300000±3 ms**；起点 ≈ `04:56:24` = 04:5x 重启时刻，至 06:51 连续 **115 分钟** 不间断 |
| A4 | 30 分钟采样器活着且与桶数一致 | 观测流 **219 行**（04:5x 记录 215，**+4** = 04:56/05:26/05:56/06:26 四个桶）；`calendar_day_count 115 + scene_state 104 = 219`；两 `last-sample` 均 `{"bucket":"2026-12-10T6","recorded":true}`；尾 40 行 `stale_source` = **0** |
| A5 | 受限视图投影未受重启影响 | `operator-view.json` = `{"memoryCount":2,"name":"陈景翀"}`；`node scripts/hong-view-check.mjs` → **PASS**（投影 + A2UI surface 双 PASS，mtime 差 **0s**），exit 0 |
| A6 | 卡片注册与推送正常 | `widget/card-metrics.jsonl` 末行 `{"event":"push","status":"idle","forms":2}`（最后 push 5 分钟前）；`forms.json` 两张卡注册 |
| A7 | turn 节拍正常 | 最近一轮 turn **25 分钟前**（30 分钟节拍内） |
| A8 | 环境稳定（行为流值不变的另一面） | battery 78 charging / motion `still` variance 0 / network wifi / location `-999`（无权限，未取）；屏幕 DIM——**值熵≈0 的已知现状，不是本轮回归** |

## 未验（诚实）

- **`snapshot.json` `updatedAt` 仍是 `2026-12-09T20:56:30Z`（= 本地 04:56，重启时写）**：投影/snapshot mtime 同为 04:56。
  按 `index.js` 写入门槛（`if (changed)` / `added > 0`），facts 未变时不重写是预期；但**「事实变化时投影会重写」本轮没验**（不能靠读代码代替真机行），且这与「卡片内容更新于」的显示口径是否一致，属卡片线/产品口径，不归本槽。
- 卡面 OCR 本轮**没做**（本槽只巡检，不翻页不动屏；卡面文字属 `--no-nav` 验收，上一槽 04:5x 已 PASS 同类检查）。
- 跨午夜 `stale_source`「应然」分支仍未真机触发（写端健康 = 没发生，不是修好）。

## 边界

没部署、没改代码、没写 `docs/`（发布目录）、没写设备文件（只读 hdc）、没做屏操作、没动 `dsh-payload.zip`/签名/发布/支付、没碰别人 ArkTS WIP（`Index.ets`/`EntryAbility.ets`/`render.js`/`vocab.js` 等未动）、没改定时任务。

## 文件

- `status.txt` — `node scripts/hong-device-status.mjs` 原样输出（exit 0）
- `device.txt` — 两采原始输出：设备时间、events.jsonl（ls/wc/tail-3→tail-4）、last-sample、operator-view/snapshot、view-check、card-metrics 末行、stale_source 计数
