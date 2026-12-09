# scene-backfill-20261209 —— 留迟补洞的本轮证据（只读拉取，样本 2026-12-09 02:52 +08）

## 文件
- `scene-events.jsonl`：设备 `dsh-home/behavior/events.jsonl` 原样副本（623,826 B；ArkTS SceneCollector 写）
- `ontology-events.jsonl`：设备 `dsh-home/ontology/behavior/events.jsonl` 原样副本（24,462 B；底座观测流）
- `last-sample.json` / `last-sample-scene.json`：采样决策诊断（同刻）
- `gaps-now.txt`：当前时刻（2026-12-08T18:5xZ）跑 `node scripts/hong-behavior-gaps.mjs` 的输出 → 0 缺口，候选全被同桶跳过
- `gaps-replay-20261208T0405Z.txt`：回放到 2026-12-08 12:05+08 → 2 个真缺口，回填写入 2
- `gaps-replays.txt`：另两个回放时刻（2026-12-07 12:05+08 → 4；2026-12-08 08:05+08 → 3）
- `tail-read-real-file.json`：`readTailText()` 对真实 623 KB 文件的实测（读 261,944 B / 507 行、首尾行可解析、覆盖 2.35 天）

## 复跑
```bash
cd /Users/apple/dshharmony
node scripts/hong-behavior-gaps.mjs --dir .hong/evidence/scene-backfill-20261209          # 当前时刻（本地副本）
node scripts/hong-behavior-gaps.mjs --dir .hong/evidence/scene-backfill-20261209 --at 2026-12-08T04:05:00Z
node scripts/hong-behavior-gaps.mjs --selftest
node --test host/profile-ohos/profiles/ohos/node_modules/@ohos/dsh-ontology/test/scene-backfill.test.mjs
```

## 拉取方式（只读）
```bash
HDC=/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc
BASE=/data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files/dsh-home
"$HDC" -t <serial> file recv "$BASE/behavior/events.jsonl" scene-events.jsonl
"$HDC" -t <serial> file recv "$BASE/ontology/behavior/events.jsonl" ontology-events.jsonl
```

## 未验
真机行为（代码未部署）。判据见 `.hong/next.md` 2026-12-09 02:5x 收口「下次」段。
