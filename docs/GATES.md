# 交付门禁（Delivery gates）· 口径与配方

> 2026-12-04 起，本仓库的「做完了」以**台账里的 exit code 与 sha256** 为准，不以对话里的自我描述为准。
> 工具来自 desktop profile 的 `@local/dsh-gate`（源码 `/Users/apple/大肥鱼/dsh-gate`，公开仓 <https://github.com/QtePP/dsh-gate>），口径由 `AGENTS.md` §8.8 约束。

## 1. 什么时候必须开

| 任务类型 | 是否必须 | 说明 |
|---|---|---|
| 改 `entry/**`（`.ets` / 资源） | **必须** | 至少 `arkts`；改 UI 加 `local` |
| 改 `host/**`（载荷插件 / 垫片 / 补丁） | **必须** | `unit`（CI 上同一条） |
| 改 `scripts/**`、`assemble-payload.mjs` | **必须** | `unit`；改了依赖链再加一次装配 |
| 改 `AGENTS.md` / `docs/**` 口径 | **必须** | `unit` + 文档卫生（见配方） |
| 只读问答、调研、读文件、对比分析 | 不必 | 没有交付物就没有可证的断言 |
| 真机验收 | 分开开 | 无设备时**不要**开真机义务，汇报里写 BLOCKED |

一条原则：**开单时就要知道怎么证明**。事后补一个弱证明，等于没开。

## 2. 四步

```text
gate_open   title + obligations[]        # 冻结义务与证法
gate_prove  gate, obligation             # 插件自己执行，写台账
gate_verify gate                         # 复核（不跑命令、不改状态）
gate_verify gate, close: true            # 复核并通过才关门（失败返回 blocker，门保持开）
```

工具只有 5 个（`gate_status evidence:true` 可翻台账；`gate_retire` 是生命周期例外，见 §7）；提醒只报事实，不指挥流程。

示例（改 `host/` 后收尾）：

```jsonc
gate_open {
  title: "host/sync-peer 分片重试修复",
  obligations: [
    { id: "unit",     statement: "载荷插件套件全绿", expect: { mode: "command", argv: ["bash","scripts/test.sh","unit"], expectExit: 0 } },
    { id: "changelog", statement: "CHANGELOG 有这一条", expect: { mode: "file", path: "CHANGELOG.md" } }
  ]
}
```

## 3. 配方表（`argv` 直接抄进 `gate_open`）

| 改动面 | obligation id | argv | expectExit |
|---|---|---|---|
| `host/**`、`scripts/**`、`AGENTS.md`、`docs/**` | `unit` | `["bash","scripts/test.sh","unit"]` | 0 |
| `entry/**` 的 `.ets` | `arkts` | `["bash","scripts/test.sh","arkts"]` | 0 |
| UI 改动（`entry/src/main/ets/view/**` 等） | `local` | `["bash","scripts/test.sh","local"]` | 0 |
| 隐私状态机 / `docs/tla/**` | `tla` | `["bash","scripts/test.sh","tla"]` | 0 |
| 载荷依赖 / 装配脚本 | `assemble` | `["node","scripts/assemble-payload.mjs","--skip-install"]` | 0 |
| 开源卫生（新增/改动入口文档、LICENSE、链接） | `oss` | `["node","scripts/check-oss-hygiene.mjs"]` | 0 |
| 文档引用（改 AGENTS.md / docs/** 的标题或编号时） | `refs` | `["node","scripts/check-doc-refs.mjs"]` | 0 |
| 交付产物（HAP / 载荷 zip） | `artifact` | — | `{"mode":"file","path":"build/outputs/default/...hap"}` |

追加说明：

- `unit` 实测 **≈9 秒**（15 个插件套件 + `--jitless` 复跑），适合每次收尾都跑；CI 的 `payload.yml` 跑的是同一条。
- `refs` 闸把「引用还能解析」变成机器判据：`AGENTS.md §N.M` 必须对应真实小节 id（含 `- **8.4 …**` 这类显式编号），`AGENTS.md#` + 锚点名的引用必须命中 `<a id=…>`，`docs/*.md` 路径必须存在；跨仓路径在脚本 `FOREIGN_DOC_PATHS` 里显式列出。**跨文件引用优先用锚点形式：`AGENTS.md#` + 锚点名**（如 `AGENTS.md#gate`），比 `§8.8` 稳定，插条不会错位。
- `arkts` 配方自 2026-12-04 起自动包含**未跟踪**的 `.ets`（`git ls-files` + `git ls-files --others --exclude-standard`）：只查已跟踪文件会静默漏掉新文件，而新文件最容易藏 error（当天 7 个新 `.ets` 就是这么漏的，`bash scripts/test.sh arkts` 输出里的文件数会从 88 变成 95）。
- `arkts` / `local` 需要本机 DevEco 工具链与 `devecocli`（`.deveco-cli-path` 钉死那份），耗时分钟级；门禁命令超时默认 180 秒，超时会在台账里记 `timedOut: true`，**不计通过**。
- `bash scripts/test.sh device` 无设备时 **exit 3**。不要把它写成 `expectExit: 3` 来「通过」——那是在证明「设备确实不在」，不是验收。真机验收要么接设备跑 0，要么不开这条义务。
- `hvigorw test` 断言失败仍 exit 0（脚本里已绕过）；`local` 配方已封装该坑，别绕过 `test.sh` 手拼 hvigor 命令。

## 4. 证据落在哪

- `<仓库>/.dsh-gate/ledger.jsonl` — 每次证明一条：时间、命令 argv、exit code、stdout/stderr sha256、耗时、工作区指纹、会话 id、weak 标记。
- `<仓库>/.dsh-gate/gates/<id>.json` — 门禁定义与关闭结果（`status` / `verdict` / `closedAt`）。
- **整个 `.dsh-gate/` 已 gitignore**：它是本机工作区证据，不进版本库、不跨机器共享。

指纹口径（本仓库是 git 仓库）：`git HEAD + git status --porcelain` 的哈希。所以——

- 构建产物（`.build/`、`build/`）被 gitignore，**跑构建不会让证据过期**；
- 改了任何被跟踪文件（含未提交的新文件）就会过期，旧证据立即 `STALE_EVIDENCE`；
- 想让证据「新鲜」，重跑 `gate_prove` 即可（追加新记录，判定取最新非 weak 一条）。

## 5. 判据与失败处理

| blocker | 含义 | 怎么办 |
|---|---|---|
| `MISSING_EVIDENCE` | 没证明 | `gate_prove` |
| `COMMAND_FAILED` | 退出码≠声明值 | 修代码，重新 prove |
| `STALE_EVIDENCE` | 证明之后工作区变了 | 重新 prove |
| `FILE_MISSING` / `FILE_CHANGED` | 文件没了或哈希变了 | 重新 prove（或修正产物） |
| `WEAK_ONLY` | 只有自述 | 换成命令/文件证明 |
| `EVIDENCE_BEFORE_OPEN` | 证据早于开单 | 重新 prove |

**不允许的行为**：把失败的门禁改口径重开以「通过」；用 `attest` 充数；`close:true` 关门之后继续改产出还宣称已验（关后证据不再复核，产出变了就**重开**一个门禁）。

**可以的行为**：口径确实错了 → 关掉旧 gate 记录失败原因，**新开**一个并写明为什么换证法；修好后重复 prove（台账保留全过程）。

## 6. 已知边界

- 挡「不小心」，不挡「有意」：能改 `ledger.jsonl` 的人能伪造证据。这与 AgentMaison 自己承认的边界一致。
- 台账是本机本工作区的；换机器/换克隆要重新 prove。
- 插件提醒只在**该工作区有未关闭门禁**时注入，无门禁不占 token。
- 插件默认超时 180 秒、单流 64 KiB；超过时按超时/截断记账，不静默放大。

## 7. 退休（v1.2.0）

写错证法的门禁不会自己消失：`attest` 义务永远无法满足，门禁会一直开着并每步提醒。处理方式只有一种——**明确退休**：

```text
gate_retire(gate, reason, supersededBy?)
```

- **退休不是 PASS**：它把门禁移出开放集、停止提醒，台账追加一条 `action:"retire"` 生命周期记录；
- `reason` 必填；被新门禁取代时写 `supersededBy`，形成「旧门禁 → 新门禁」的可追溯链；
- 只有 `open` 的门禁能退休（`closed` 不能退）；
- `attest` 义务在 `gate_open` 时已被**直接拒绝**——自述永远不可能满足门禁，属类别错误。要记一句声明，写在 `gate_prove` 的 note 里。

判据：**同一判据如果已经用 command/file 在另一扇门禁里验过，旧那扇就该退休并在 reason 里指向它**，不要两扇都留着。
