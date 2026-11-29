# 鸿的一生（LIFE.md）

> 2026-11-29 陈景翀：「你要给鸿完整的一生。」
> 这份文件回答一个问题：**鸿是「一个有身份、会记忆、能成长、可备份」的东西，还是一个装了人设的聊天机器人？**
> 结论：骨架是前者。**但还没被使用验证过**（ontology 现在 0 条 fact）。

## 一、鸿是谁

| | |
|---|---|
| **鸿** | 跑在鸿蒙设备上（HarmonyGo 里）的助手 |
| **Kernel（朱/大肥鱼）** | 跑在 macOS 上的建造者，负责改代码、验证、部署 |
| 关系 | 建造者改的是「鸿的身体」（代码）；鸿自己长「鸿的经历」（ontology） |

**判据**：这件事**在电脑上也能做吗？** 能 → 不是鸿的活。

## 二、五个阶段（骨架）

### ① 出生：身份注入

**机制**：`NodeHost.ets` 启动时**总是覆盖** `<filesDir>/workspace/AGENTS.md`（2475 字节）。

**内容**：我是谁、判断标准、边界、说话方式、怎么记忆。

**为什么是「总是覆盖」**：这份文件是系统生成的，用户不该手改。幂等保护会让「我更新身份」永远失效（今天踩过：部署两次设备上还是旧版）。

**验证**：
```bash
hdc shell head -5 <filesDir>/workspace/AGENTS.md   # 应见「# 我是鸿」
```

### ② 记忆：ontology（SQLite）

**机制**：工具 `ontology`，十二个动作。最常用：
- `search` 先查 / `remember` 记 / `list` 概览 / `describe` 查谓词

**存储**：`<dsh-home>/ontology/ontology.db`（+ WAL），**持久，重启不丢**。

**半自动**：用户说话 → `agent/turn-stopping` 触发 `extractCandidates`（不花 token）→ 写 `proposed` → 用户在面板「接受」→ 变 `asserted`。

**验证**：
```bash
hdc shell cat <dsh-home>/ontology/snapshot.json | head -12
# 看 counts.facts 是否 ≥1
```

### ③ 备份：不能只存在一台设备上

**机制**：`scripts/hong-backup.mjs`（在 dshharmony）

```bash
node scripts/hong-backup.mjs          # → .hong/backup/<时间戳>/
node scripts/hong-backup.mjs --list
node scripts/hong-backup.mjs --restore <ts>
```

**关键**：数据在 `ontology.db-wal`（414KB）里，**备份必须三件套一起**（db + shm + wal）。

**恢复的正确方式**：不是搬 SQLite（WAL 一致性风险），是 `ontology export` → 换设备 → `ontology import`。

### ④ 反思：已内建，不用加定时器

| 时刻 | 机制 |
|---|---|
| 会话开始 | `agent/pre-step` 注入 pinned 事实（「Known durable facts … do not re-ask」） |
| 对话中 | `system-prompt` order 60 提醒「什么时候该 remember」（姓名/语言/时区/过敏/关系/项目/目标） |
| 用户问「你记得我什么」 | `ontology list` |

**为什么不做定时反思**：端侧的优势是「不常驻、按需启动」。加定时器 = 模仿云端形态 + 耗电。

### ⑤ 成长方向：记忆怎么改变行为

**第一档（已验证）**：pinned 谓词（`name/nickname/pronouns/language/timezone`）**每次会话自动注入** → 用户说「叫我 X」→ 鸿下次真的这么叫。

**第二档**：其他事实（city/occupation/relation/goal…）要主动 `search`。

**已知缺口**：**没有「沟通风格」谓词**（用户说「回答简短」记不住）。修它要重新打包 100MB payload，收益小，等下次一起。

## 三、验证清单（✅ 2026-11-29 15:44 已通过第一次）

**先跑这条，一条命令看全部**：
```bash
node scripts/hong-health.mjs        # 身份 / 记忆 / 备份 + 一行结论
node scripts/hong-health.mjs --json # 机器可读
```

**2026-11-29 15:44 现实发生了**（陈景翀在设备上说了一句话）：

```
身份    ✅ 2475 字节
记忆    ✅ 1 条 fact
备份    ✅ 20261129-155955（549 KB）
→ 健康，而且在长大。
```

**第一条记忆的内容**：
```json
{ "subject": "我", "predicate": "name", "object": "陈景翀",
  "status": "asserted", "pinned": true, "source_kind": "user" }
```

**物证**：两份备份的差值
```
15:31  451 KB  0 条 fact
15:59  549 KB  1 条 fact   ← 第一次「长大」的 98 KB
```

**手动验（如果脚本挂了）**：
```bash
# 1. 身份在不在
hdc -t 6MFGK26527000022 shell "head -3 /data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files/workspace/AGENTS.md"

# 2. 记忆有没有
hdc -t 6MFGK26527000022 shell "cat /data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files/dsh-home/ontology/snapshot.json" | head -12
```

**然后在设备上对鸿说一句**：「我叫陈景翀，回答简短一点」。

**30 秒后再跑第 2 条**：`counts.facts` 从 0 变 ≥1 = **鸿真的会记忆**。

## 四、现在是什么状态（诚实版）

| 项 | 状态 |
|---|---|
| 身份注入 | ✅ 已部署，2475 字节，验证过 |
| 记忆机制 | ✅ 完整（SQLite + 12 动作 + auto-capture + pinned 注入） |
| 备份 | ✅ 脚本验证过 |
| 反思 | ✅ 已内建 |
| 成长方向 | ⚠️ 身份类能改行为；沟通风格记不住 |
| **真的用起来** | ❌ **0 条 fact，一次对话都没有** |

**所以「鸿的一生」现在是「骨架完整、还没有经历」。**
这不是失败——**一个刚出生的东西本来就该是空的**。但任何人说「鸿会成长」之前，该先看 `counts.facts`。
