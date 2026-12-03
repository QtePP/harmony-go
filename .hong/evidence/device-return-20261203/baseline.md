# 设备回来时基线（部署前，只读采集）

- 采集：2026-12-03T12:02–12:05+08:00 · serial `<serial>` · 工作区 git `3af5612`（dirty：`M scripts/hong-view-check.mjs`，属另一条鸿线）
- 采集方式：只读 `hdc shell` / `hdc file recv`，**没有部署、没有 force-stop、没有写设备**
- 为什么做这份：设备离线约 50h 后首次回来，真机验收（`docs/BASE-STATUS.md` §3）必须先有「部署前」的二进制锚，
  否则部署后无法证明「变化来自新代码」还是「本来就这样」。OS-INTEGRATION §9 记账约定也要求 versionCode + updateTime。

## 1. 二进制锚（关键结论）

| 项 | 值 | 来源 |
|---|---|---|
| versionCode / versionName | **1010000 / 1.1.0** | `bm dump -n com.qtepp.harmonygo`（`bm-dump.txt:166-167`） |
| updateTime | **1796051595848** = 2026-11-30T23:13:15+08:00 | `bm-dump.txt:920` |
| 进程 | pid 36923（在跑） | `hdc shell pidof` |

**推论（可复核）**：设备上的 HAP 是 **11-30 23:13** 的构建，**早于 12-01 ~ 12-03 的全部 host 改动**
（受限视图写端 `index.js:183`、`observe` 入口、`lib/sampler.js`、`calendar.today`、`A2UI surface`）。
所以：

- `dsh-home/ontology/operator-view.json` **不可能存在**（写端代码不在这个二进制里）；
- `dsh-home/behavior/` 目录不存在（采样代码不在这个二进制里）；
- **`node scripts/hong-view-check.mjs` 现在只能返回「未验 exit 2」，这是预期，不是 FAIL，也不能算 PASS。**
  顺序上必须先部署再验投影——`BASE-STATUS.md` §3 的四步顺序正确，但第 1 步在第 3 步之前必然未验，别误读成回归。

## 2. 记忆与行为现状

| 文件 | 读数 | 含义 |
|---|---|---|
| `ontology/snapshot.json` | `counts={facts:2, entities:1, pinned:2, pending:0, deleted:0}`，`facts=2` | 设备上有 **2 条** fact（`BASE-STATUS` 写「约 1 条」是 11-30 备份的旧数，现已 2 条） |
| `ontology/injections.jsonl` | 1809 B（已 recv 存档） | 注入台账 |
| `brain/audit/system-actions.jsonl` | 5197 B，mtime **2026-11-30 00:06** | **11-30 之后没有任何 `sys_*` 系统动作**——日历/剪贴板工具这段没被真机调用过 |
| `ontology/operator-view.json` | **不存在** | 见 §1 |
| `behavior/` | **不存在** | 见 §1 |

## 3. 卡片台账（`widget/card-metrics.jsonl`，166 行）

- 事件：`push 28` / `open 138`
- `open` 按来源：**`other 37` / `widget 38` / `icon 56` / `quickask 5` / `share 2`**
- 跨度：`1795939501049`(≈2026-11-29) → `1796226088985`(≈2026-12-02 23:41)，**约 3.2 天**

两条判据读数（本轮只记录，不判 PASS）：

1. **`notification` 桶 = 0、`shortcut` 桶 = 0** —— 与 `capabilities.md` §3.2「仍不完整」一致：
   wantAgent 代码已接但**不在这个二进制里**；`shortcut` 从未被真机点过。
2. **近 7 天窗口此刻仍不可区分**：台账只有 3.2 天 → 窗口数必然 == 全量数。
   `capabilities.md` 估的「约 12-06 后台账自然跨 7 天再判」**今天仍成立**（首个 ts ≈ 11-29，+7d ≈ 12-06）。

## 4. 本轮边界（写给下一班）

- 本轮**没有部署**：12:00 两个鸿定时任务同时唤醒（`schedule-4c9f4a3c` 中台底座 → `session-231b2bc4`；
  `schedule-d4bcbd4d` 自我构建 → `session-b724c0de`），对方已在改同一脚本并取得了部署先手。
  双构建会毁 `.build` 缓存，两次 `force-stop` 会让对方 `dumpLayout` 证据失效——所以本条线只做**只读基线**。
- 部署与真机四项（投影 0/1/2 → `uitest dumpLayout` 非白名单 0 命中 → 失败关闭反例 → `calendar.today` 真调用）**仍归中台底座线**。
- 复跑方式：`hdc -t <sn> shell "bm dump -n com.qtepp.harmonygo" | grep -E '"versionCode": 1010|updateTime"`，数字变了才算换过二进制。
