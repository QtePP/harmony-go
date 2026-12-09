# 证据 · 2026-12-09 18:5x · `docs/BASE-STATUS.md` 状态页回写（12-03→12-09 真机证据）

> 本槽 = `schedule-4c9f4a3c`（鸿·中台底座 18:50）。接 13:5x 收口的「下次 ②」：状态页自 12-03 后过期（多行仍写「设备 `[Empty]` / 未验」），
> 而 12-03 起已有真机证据。本轮**只回写状态，不改机制、不改代码、不 deploy**。

## 1. 做了什么（1 文件）

`docs/BASE-STATUS.md`（21 insertions / 16 deletions，见 `doc-diff.txt`）：

1. 页头 `2026-12-03T06:10` → `2026-12-09T18:55`，加回写规则（每个 ✅ 附取证/命令）；基线 21 项 → **36 项**。
2. §0 一句话：「四样都没有真机验证 · 设备 [Empty] 约 50h」→ **截至 12-09 18:52 的真机状态**（受限视图/行为流/工具真调用已 PASS；A2UI 仅生成侧；2 条 fact）。
3. §1 六行分层表逐行回写：
   - 画像：ontology 全包 129→**159**；设备 fact「约 1 条（旧备份）」→ **2 条**（`name|陈景翀`、`allergy|花生`，12-09 18:51 备份复验）；
   - 行为流：15 行/29h → **195 行 / 103+92 桶**（12-09 18:51），补留迟补洞（缺口 0 桶）、12-07→12-08 跨日再验；
   - 受限视图：补 **12-09 18:52 复核**（投影 `{memoryCount:2,name:陈景翀}`、surface 同刻差 0s、exit 0）；
   - 工具注册：「部分 ✅」→ **真调用 ✅ 12-09 13:53**（`tool/call calendar_today {}` → `{"count":0}`；12-04/12-08 也真调过）；关权限反例仍 ❌；
   - A2UI：修掉表格错位（真机列原为空 + 多一个 ❌ 格）→ **✅ 生成侧 / ❌ 渲染侧**（无渲染器/消费者/catalog）；
   - 运营位：补 **12-03 23:00 卡面三档 PASS**（非白名单 0 命中）+ 12-06 两次截图 OCR PASS；注明 dumpLayout 不可靠。
4. §2 追加「12-03/12-09 已用真机日志关掉前四项；『每小时只跑一次』不是事实（turn 驱动）」。
5. §3 标题「设备回来第一步」→「设备在线时的验收顺序（12-09 仍在线）」；旧 payload 段标为历史口径。
6. §4 提交索引补 `f1cb053 / ade1853 / c6b516b / 1d914ed / 6ab0af6`。
7. §5「全部真机验证 | 未做 | 设备」拆成 5 条具体未做项（失败关闭反例 / 关权限反例 / 跨午夜 §4③ / EntryAbility 2 行接线 / communication_style）。

**行锚点保持**：`docs/END-TO-END-CHAIN.md:174` 引用的 `BASE-STATUS.md:18`（行为行）与 `:35`（路径纠错）**行号未移位**（13 行以内全部原地替换，未增删行）。

## 2. 验了（命令 + 关键输出，本机可复跑）

| 命令 | 关键输出 | 落盘 |
|---|---|---|
| `node scripts/hong-device-status.mjs` | 设备 `<serial>`、未锁屏、App pid=**1276**、最近 turn 2 分钟前、观测流 **195 行**（calendar 103 桶 / scene 92 桶）、两个 last-sample 均 `recorded:true`（18:19 拍） | `device-status.txt` |
| `node scripts/hong-backup.mjs` | 备份 **5/5** → `.hong/backup/20261209-185138/` | 备份目录 |
| `sqlite3 …/ontology.db "select … from v_live_fact"` | **2 行**：`name|陈景翀`（11-29）、`allergy|花生`（12-02），status 均 asserted | `facts.txt` |
| `node scripts/hong-view-check.mjs` | 投影 `{ "memoryCount": 2, "name": "陈景翀" }`；两份产物 mtime 差 **0s**；**PASS / exit 0** | `view-check.txt` |
| `bash scripts/test.sh unit` | **全部通过（通过 15）**；`dsh-ontology (159 通过)`；exit 0 | `unit.txt` |
| `bash scripts/hong-base-check.sh` | **全部通过（36 项）**；exit 0 | `base-check.txt` |

## 3. 门禁（`AGENTS.md#gate` §8.8，docs/** 改动）

- `gate_open` → **`g20261209105238-imjd`**（4 义务：`unit` / `refs` / `oss` / `base`）
- 四次 `gate_prove` 全部 **exit 0**（台账 `.dsh-gate/ledger.jsonl` 4 行，stdout sha256 已记）
- `gate_verify(close:true)` → **PASS，closedAt 2026-12-09T10:54:05.677Z**
- 判据：`check-doc-refs: OK (23 section ids, 7 anchors, 97 markdown files)`；`开源卫生检查通过（562 文件）`。

## 4. 没做 / 未验（诚实）

- **本轮没有新的真机行为动作**：对设备只有只读（`hong-device-status` / `hong-backup` / `hong-view-check`），没有 deploy、没写设备文件、没重启 App。
- 页面里仍未打勾的项照旧未验，已写进 §5：**失败关闭反例**（App 调试开关）、**关权限反例**（需人在设置里关权限）、**§4③ 跨午夜**（12-10 00:5x 槽）、**EntryAbility 2 行接线入库**（等 WIP 主人）、**communication_style 补录**（等陈景翀）。
- 没有改 `docs/` 之外的文件；其他 docs 未动。

## 5. 边界

没 deploy、没写设备文件、没动 `dsh-payload.zip`/发布/签名/支付、没碰别人 ArkTS WIP、没改定时任务、没改 `brain/router/`；
除 `docs/BASE-STATUS.md` 外只新增本证据目录 + 追加 `.hong/next.md`。

## 6. 收尾三行

- **做了**：回写 `docs/BASE-STATUS.md`——把 12-03 后过期的「无设备/未验」逐行改成 12-09 真机证据（6 行分层表 + §0/§2/§3/§4/§5），表格错位一并修正；开 `gate_*` 4 义务全绿关门。
- **验了**：device-status（195 行 / recorded:true）/ backup 5/5 / `v_live_fact`=2 / view-check PASS exit 0 / unit 15 套（ontology 159）/ base 36 项 / gate `g20261209105238-imjd` closed PASS。
- **下次**：① 12-10 00:5x 槽按 `deploy-window-20261209/RESULT.md §4③` 验跨午夜；② 关权限反例/失败关闭反例仍等人在场或 App 调试开关；③ `EntryAbility.ets` 接线等 WIP 主人一起入库。
