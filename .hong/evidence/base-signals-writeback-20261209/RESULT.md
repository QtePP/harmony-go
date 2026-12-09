# 行为流「信息量 ≠ 行数」——文档回写（2026-12-09 20:5x · 鸿·中台底座）

> 本槽 = `schedule-4c9f4a3c`（鸿·中台底座 20:50）。设备在线 `<serial>`（自报 MLR-AL00 旧平板）、未锁屏、App pid 1276、屏幕 DIM。
> 接 19:5x 收口的「下次 ①」：开 gate 回写 `docs/BASE-STATUS.md` 行为流行 + `docs/BASE-SIGNALS.md` 补「信息量 ≠ 行数」。
> **本轮不改代码、不部署、不写设备文件（只读 hdc）。**

## 一句话

状态页上「行为流 199 行 ✅」这句只证明**采样在发生**；20:50 复跑审计同 19:5x 结论：
**值熵 ≈ 0（calendar 0.000 bit / scene_state 0.085 bit），12 条 calendar 是跨日假 0，A 段 60 条无源时间戳不可自证，场景流 98.7% still 且 location 全占位** → 两页文档补上这个读法。

## 方法（可复跑）

```bash
cd /Users/apple/dshharmony
HDC=/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc
B=/data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files
cd .hong/evidence/base-signals-writeback-20261209
"$HDC" file recv $B/dsh-home/ontology/behavior/events.jsonl events.jsonl   # 199 行
"$HDC" file recv $B/dsh-home/behavior/events.jsonl scene-events.jsonl      # 1437 行
"$HDC" file recv $B/workspace/DEVICE-STATE.md DEVICE-STATE.md             # - 时间：2026-12-09 20:23
python3 analyze.py > analyze-output.txt                                   # exit 0
node ../../../scripts/hong-device-status.mjs > device-status.txt          # 199 行 / 两个 last-sample recorded:true
```

数据为本目录快照（**2026-12-09T20:50+08 拉取**），不是 21:00 之后的结论。

## 20:50 复跑结果（与 19:5x 同结论，数字随行数前移）

| 项 | 19:5x | 20:50（本目录） |
|---|---|---|
| 观测流行数 | 197 | **199** |
| `calendar_day_count` | 104 条全 0（0.000 bit） | **105 条全 0（-0.000 bit）** |
| `scene_state` | 93 条 92 still（0.086 bit） | **94 条 93 still + 1 walking（0.085 bit）** |
| calendar 可自证三段 | A 60 / B 36 / C 8 | **A 60 / B 36 / C 9** |
| 明确跨日假 0 | 12 条 | **12 条**（12-08T16:00Z→12-09T03:20Z，即本地 12-09 00:00–11:20） |
| 原始场景流 | 1424 行，still 1405（98.7%） | **1437 行，still 1418（98.7%）/ 前台 1373（95.5%）/ location 占位 1412** |
| 交叉验证（scene_state ref ↔ 原始快照） | 93/93 | **94/94 一致，0 不一致** |
| 场景流同秒双写 | 183 次 | **183 次（5min 应有 1729 / 实有 1437）** |

## 本轮交付（docs，走 §8.8 门禁）

- `docs/BASE-STATUS.md`：页头时间 18:55→20:55；§0「现 195 行」→「现 199 行；行数 ≠ 信息量」；§1 行为流行补**值熵/假 0/不可自证/场景流=设备形态**读法，缺口列补「源时间戳缺失 + 同秒双写未去重」；§5 未做表加一行（srcTime + 去重，等口径/等换真机）。
- `docs/BASE-SIGNALS.md`：§5 新增第 6 条「信息量 ≠ 行数」；§6 验收加「行为流验收不能只报行数」；§8 变更历史加一条。
- 门禁：`g20261209125103-y7gw`（unit / refs / oss / audit / docs-claim），证据 `.dsh-gate/`。

## 边界（没做什么）

- 没改代码（`srcTime` / 场景去重只写进报告，未实施）、没 deploy、没写设备文件、没改定时任务、没动 `dsh-payload.zip`/发布/签名/支付。
- 状态页其余行（受限视图/工具/fact/A2UI）本轮不动——它们 18:55 刚回写过，有各自证据。
- 没说「行为流 ✅ 有信息」：现在只能说「管线在跑、且量到的是采样发生」，行为画像要等 **源时间戳 + 换真机（新手机）**。

## 门禁结果

- `g20261209125103-y7gw` → **PASS（5/5）**，closedAt `2026-12-09T12:52:43Z`（= 20:52 +08）：
  `unit` exit 0 / `refs` exit 0 / `oss` exit 0 / `audit` exit 0 / `docs-claim` exit 0。
- **refs 第一次是红的，原因不在本轮 docs**：18:5x 证据 `.hong/evidence/base-status-writeback-20261209/RESULT.md:37` 把门禁定义写成了
  坏的 `#8.8` 锚点（应为 `AGENTS.md#gate`）。该文件是在 18:5x 门禁**证明之后**才写的，所以当时 refs 没扫到；
  本轮改成 `AGENTS.md#gate`（零语义改动）后 refs 绿。**教训：证据文件也要被 refs 扫到，写作顺序要在 prove 之前。**

## 快照说明

- `events.jsonl`（29 KB）入库；`scene-events.jsonl`（740 KB）**没入库**（同 19:5x 先例），复跑前按上文命令重拉即可。
- 本轮没有改设备文件：两个 `file recv` 都是只读。
