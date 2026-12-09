# srcTime docs 回写 · 2026-12-09 21:5x（定时槽 `schedule-4c9f4a3c` · 鸿·中台底座）

> 本拍**只写 docs + 真机只读复核**：不改代码、不部署、不写设备文件。依据 = 21:15 槽的 `srcTime` 离线实现
> （`.hong/evidence/src-time-20261209/`，源码在工作区、**未入库未部署**）。设备 `<serial>`、未锁屏、App pid 1276。

## 1. 做了什么（docs 只回写）

- `docs/BASE-SIGNALS.md`：§3 事件形状补 `status` + `srcTime` 与「两个时间戳（`ts` vs `srcTime`）」；
  §5.1 补 `srcTime` 契约（非法 ISO → `bad_src_time`）；§5.3 补 `parseDeviceStateCalendar` 回 `srcTime` + `no_stamp`/`stale_source`；
  §5.4 reason 词表扩 4 个（`no_line`/`no_stamp`/`stale_source`/`bad_src_time`）；§6 更新离线计数 + 补 `srcTime` 验收四条；§8 变更历史 2 条。
- `docs/BASE-STATUS.md`：§0/§1 数字回写（observe **27** / sampler **16** / 全包 **163**；观测流 **201 行**；fact 21:52 复验 = 2）；
  §5 把「srcTime 未做」改成「**源码已实现、未部署**」，场景同秒去重拆成独立行。

## 2. 验了（全部可复跑，21:5x 同刻）

| 检查 | 命令 | 结果 |
|---|---|---|
| 设备状态 | `node scripts/hong-device-status.mjs` | 201 行（calendar 106/106 桶、scene 95/95 桶）；21:51:27；`last-sample` 均 `recorded:true`（T21） |
| 受限视图 | `node scripts/hong-view-check.mjs` | **PASS**：投影 `{memoryCount:2,name:陈景翀}`，surface 同刻差 0s |
| 备份/fact | `node scripts/hong-backup.mjs` | 5/5（21:52:18）→ `v_live_fact` **2 条**（name 陈景翀 / allergy 花生） |
| 行为流审计 | `cd .hong/evidence/src-time-docs-20261209 && python3 analyze.py` | calendar 106 条**全 0**（0.000 bit）；scene 94/95 still/on（0.084 bit）；A60/B36/C10；**12 条跨日假 0**；场景流 1449 行 / 同秒 183 |
| 契约单测 | `node --test test/observe.test.mjs test/sampler.test.mjs`（ontology 包内） | **43/43**（observe 27 / sampler 16） |
| 全包单测 | `node --test test/*.test.mjs` | **163/163** |
| 官方门 | `bash scripts/test.sh unit` | 15 套全绿（`dsh-ontology 163 通过`） |
| 基线 | `bash scripts/hong-base-check.sh` | **36/36** |
| 文档引用 | `node scripts/check-doc-refs.mjs` | OK（23 ids / 7 anchors / 102 files） |
| 开源卫生 | `node scripts/check-oss-hygiene.mjs` | 通过（580 个受版本控制文件） |

原始输出：`device-status.txt` / `view-check.txt` / `backup.txt` / `facts.txt` / `analyze-output.txt` / `full-tests.txt` / `unit.txt` / `base-check.txt` / `refs.txt` / `oss.txt`；
设备快照 `events.jsonl`（201 行）+ `scene-events.jsonl`（1449 行）+ `DEVICE-STATE.md`（设备内 `- 时间：2026-12-09 21:23`，在「最长约 35 分钟前」设计边界内）。

## 3. 未做 / 边界（诚实）

- **未部署**：设备现 201 行仍是旧形状（**无 `srcTime`**）；部署后新行才带，且必须回读 `srcTime ≠ ts`。
- **未改代码**：不碰 `observe/sampler/scene-observe` 源码（21:15 已改、6h 单写者规则）、别人 ArkTS WIP、`dsh-payload.zip`/签名/发布/支付、定时任务。
- 场景流同秒双写（183 次 <60s）**仍未去重**（`SceneCollector.ets` 是别人 WIP）。
- 21:51 的 `DEVICE-STATE.md` 写于 21:23（29 分钟前，符合「最长约 35 分钟前」刷新边界，不是异常）。

- 门禁：`g20261209135403-4j4t`（7 义务）PASS，2026-12-09T13:54:33Z 关闭。
