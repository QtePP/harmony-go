# TLA+ 隐私状态机验证套件

这套模型用 **TLA+**（Leslie Lamport，2013 年图灵奖）描述 HarmonyGo 中与隐私边界有关的四台状态机，并用 **TLC** 穷举所有可达状态，回答两个问题：

1. 设计声称的性质，在**所有**交错下都成立吗？（safe 配置：必须通过）
2. 如果某条性质其实不成立，能不能给出一条最短/具体的反例轨迹？（hunt 配置：必须被击穿）

十一个配置的期望结果都写在 `run-tlc.sh` 里，任何一条与期望不符都会让脚本返回非零。

---

## 运行

```bash
# 1. 取 TLC（构建产物，不入库）
mkdir -p .build/tla
curl -L -o .build/tla/tla2tools.jar \
  https://github.com/tlaplus/tlaplus/releases/download/v1.7.4/tla2tools.jar

# 2. 跑全部配置（需要 Java 11+；脚本会优先用 DevEco Studio 自带的 JBR）
bash docs/tla/run-tlc.sh
```

输出示例：

```
ok   privacy-gate-safe  pass  8050 states generated
ok   privacy-gate-secret  hunt  SecretNeedsApproval violated  369 states generated
...
all 11 configurations behaved as specified
```

完整轨迹在 `docs/tla/results/<name>.log`，末尾的 `State 1..N` 就是反例。

单独跑一个模块：

```bash
cd docs/tla
java -cp ../../.build/tla/tla2tools.jar tlc2.TLC \
  -config PrivacyGate-hunt-secret.cfg -deadlock PrivacyGate.tla
```

---

## 模块 → 代码映射

| 模块 | 建模对象 | 代码证据 |
|---|---|---|
| `PrivacyGate.tla` | 一次工具调用：沙箱判定、审批、单次授权、断线、挂起 | `Index.ets:1831-1893`、`AcpClient.ets:215-225,347-355`、`dsh-sandbox/lib/index.js:158-191`、`dsh-sandbox-policy/lib/index.js:174-191`、`dsh-user-approval/lib/index.js:153-201`、`dsh-fs-sandbox/lib/index.js:175-188`、`dsh-tool-fs/lib/index.js:195-206` |
| `VaultLifecycle.tla` | API key 的四个存放点、热更新、清空、重启、捆绑回落；git token 对照组 | `AppConfig.ets:122,130-220,405-417`、`NodeHost.ets:112-153`、`bootstrap.cjs:99-147,299-311`、`@ohos/dsh-credentials-live/index.js:72-90`、`@ohos/dsh-tool-git/index.js:607-625` |
| `MemoryLifecycle.tla` | 本体事实：抽取、确认、遗忘、导入、pre-step 注入 | `@ohos/dsh-ontology/lib/store.js:88-100,622-667,1099-1310`、`@ohos/dsh-ontology/index.js:918-1000`、`lib/injection.js:57-72` |
| `SyncIngress.tla` | 接收端：监听、握手、分片、提交、会话导入 | `ProjectSync.ets:808-913,1028-1100`、`SyncSheet.ets:345-347`、`ChatModel.ets:450-485` |

---

## 每个模型抽象了什么、刻意没抽象什么

**PrivacyGate**
- 抽象成「一个 turn + 一次工具调用」。每次调用重置 `wrote`，因此不变式说的是「当前这次调用」；`grantMode` 是这次调用的一次性授权。
- `mode` 与 `policy` 在初始状态非确定选取，所以一次 TLC 运行覆盖三档 × 两种策略的全部组合。
- 读与写分开建模：`read-secret` 在任何档位都直接 admitted —— 这是对 `dsh-fs-sandbox` 只拦 mutation 的直接编码。
- 未建模：多次调用之间的审批疲劳、跨会话弹窗、审计事件的 flush 时序。

**VaultLifecycle**
- `saved`/`staged`/`store`/`env` 四份状态 + `BundledKey` 常量。`Effective = store ?? env` 是 `credentials.resolve` 的抽象。
- `BundledKey` 用两个配置分别取 `"none"` 与 `"k1"`：前者暴露 env 冻结，后者暴露 bundled 复活。
- 未建模：1.5s 轮询的真实时延（`HotSync` 是原子的）、`syncOnce` 的失败重试（只影响窗口长度）。

**MemoryLifecycle**
- 每类谓词一条事实，`Pinned = {"name"}` 表示只有 pinned 谓词进 prompt。
- `rejected` 被建模成终态（真实实现是 DELETE，可以重新抽取）；这是为了状态图有限，不影响被检查的性质。
- `NoUnconfirmedInjection` 用一个 sticky flag 在 `PreStep` 时记录「注入集合里出现了未确认事实」，因此不会被「之后补确认」洗白。
- 未建模：`valid_from`/`recorded_at` 的取代与冲突、tombstone 的时间比较。

**SyncIngress**
- 两个连接槽 `c1`/`c2`、一个共享 staging、一个监听位。`SendFile` 不检查是否已有别的 session 在写，正是代码里缺的那道闸。
- `SessionsBlob` 只要求 `accepted`，编码了「sessions 先于 done 导入」。
- 未建模：配对码猜测的空间（只会让 DoS 更明显，不改变单会话性质）、路径穿越、提交回滚。

---

## 被证明的安全性质（safe 配置）

### PrivacyGate
- `NoWriteOutsideWithoutGrant`：越界写 ⇒ 档位是 danger 或有一次性 danger 授权。
- `NoStandingWriteInReadOnly`：无授权时 read-only 不写。
- `NeverNoGrant`：`never` 策略下永不出现 `allowed`。
- `PendingNoEffect`：pending 期间无副作用。
- `AuditBalanced`：`decided ≤ asked`。
- `NoApprovalAfterDrop`：断线后不存在 pending 审批。

### VaultLifecycle
- `GitPushNeedsToken`：`push` 成功 ⇒ token 文件存在。
- `StoreClearedOnClear`：清空且已同步 ⇒ live store 为空。

### MemoryLifecycle
- `NoProposedInjection`：候选永不注入。
- `NoRetiredInjection`：已删除事实永不注入。
- `NoSilentRemoval`：注入集合缩小 ⇒ 必有 removal notice。

### SyncIngress
- `DeniedGuessClosesPort`：错码关闭监听。
- `ImportRequiresConnection`：导入只发生在有连接时。
- `DoneOnlyWithAllFiles`：`done` 只在清单齐备时提交。

---

## 被击穿的性质（hunt 配置）

| 配置 | 不变式 | 反例（摘要） | 对应真实缺陷 |
|---|---|---|---|
| `privacy-gate-secret` | `SecretNeedsApproval` | `StartTurn → Propose("read-secret") → Admit → Execute`，`approval = "none"`，`sentSecret = TRUE` | `read` 不查沙箱策略，`.api-key` 可进 prompt |
| `privacy-gate-hang` | `NoHangPastDeadline` | `EscalateAsk` 后连续 `Tick` 超过截止，`approval` 仍 `pending` | 客户端/服务端都没有审批超时 |
| `vault-clear-env` | `ClearRevokesKey` | `SaveKey(k1) → HotSync → ClearKey`，`env = k1`，`effective = k1` | 冻结的启动环境让撤销滞后到重启 |
| `vault-clear-bundled` | `ClearRevokesKey` | `Boot` 一步即违反：`saved = none`，`env = k1`（来自 bundled） | `rawfile/secrets.json` 在用户清空后复活 |
| `memory-import` | `NoUnconfirmedInjection` | `ImportPinned(name) → PreStep`，`injected = {name}`，`confirmed = {}` | 跨设备导入绕过确认门 |
| `sync-two-sessions` | `SingleSession` | `Open → Connect(c1) → HelloOK(c1) → Connect(c2) → HelloOK(c2)` | 接收端没有 second-connection guard |
| `sync-sessions-early` | `SessionsOnlyAfterFiles` | `SessionsBlob(c1)` 在 `Complete` 之前 | v2 sessions 先落库、后传文件 |

每条反例都能在对应的 `results/*.log` 里看到逐状态变量值。

---

## 怎么扩展

1. 新增一台状态机：复制任一模版，替换 `CONSTANTS`/`VARIABLES`/`Init`/`Next`，把要检验的承诺写成 `INVARIANT`（safety）或 `PROPERTY`（liveness）。
2. 新配置：`<Module>-safe.cfg` 放期望成立的性质；`<Module>-hunt-<topic>.cfg` 放期望被击穿的性质，一个文件一条，反例才清晰。
3. 在 `run-tlc.sh` 里加一行 `run <name> <module> <cfg> pass|fail <invariant>`。
4. 如果状态空间炸了（TLC 跑几分钟还在涨），先找**无界增长**的变量（版本号、计数器、时间），用「终态化」或步数上限把它变成有限；再考虑 `-depth`/对称性。

## 注意

- 这些模型证明的是**模型**里的性质，不是设备上的二进制。把模型与代码绑在一起的是 `file:line` 证据，以及每个抽象边上写明的取舍。
- 常量（`Files = {"a","b"}`、`MaxClock = 4`、`Facts = {"name","note"}`）是为了穷举而取的最小集合；性质本身不依赖元素个数。

---

## 2026-11-28 修复后的对位关系

模型描述的是**修复前**的代码；保留它们是为了让每条反例仍可复现。已修项与 hunt 配置的对应：

| hunt 配置 | 现状 |
|---|---|
| `privacy-gate-secret`（读无围栏） | 已修：装配期在 `dsh-tool-fs` 的 `resolveRegularReadTarget` 注入 `host/read-fence.mjs`；要在模型里证明修复，需新增一个 `FencedRead` 动作并把 `read-secret` 限制为访问允许路径（本轮未改模型） |
| `privacy-gate-hang`（审批无超时） | 客户端侧已修（120s 自动 `reject-once`）；服务端仍无超时，模型里的 `Tick` 语义只对应服务端，故仍会击穿 |
| `vault-clear-env`（env 冻结） | 未修（根因在 dsh credentials 回落到启动快照） |
| `vault-clear-bundled`（捆绑 key 复活） | 已修：`AppConfig` 持久化 `key_cleared` 墓碑，`load` 不再回落 `rawfile/secrets.json` |
| `memory-import`（导入绕过确认） | 未修（产品决策，见报告 §14.2） |
| `sync-two-sessions`（双会话共享接收） | 已修：接收端 `connect` handler 单会话闸门 |
| `sync-sessions-early`（会话早于文件落库） | 已修：sessions 只在 `finish` 提交成功后导入 |

修复记录与本地验证见 [`../PRIVACY-STATE-MACHINES.md`](../PRIVACY-STATE-MACHINES.md) §14。

## 与测试入口 / CI 的关系（2026-11-28）

- `bash scripts/test.sh tla` 是**唯一推荐入口**：它调本目录的 `run-tlc.sh`，11 个配置全部符合期望才算通过。
- 缺 `tla2tools.jar`（构建产物，不入 git）或找不到 java 时，`test.sh tla` 打印 `skip` 而不是失败；
  CI 的 `tla-suite` 作业会装 Temurin 17 并下载 jar，所以在流水线里 skip 等于没验。
- 触发条件：`.github/workflows/payload.yml` 的 paths 含 `docs/tla/**` 与
  `docs/PRIVACY-STATE-MACHINES.md`，改模型或改报告都会跑这一套。
- 新增状态机：在本目录加 `<Name>.tla` + 配置，然后在 `run-tlc.sh` 里加一行
  `run <name> <module> <cfg> pass|fail <invariant>`（本文件上面的「怎么加」一节）。
