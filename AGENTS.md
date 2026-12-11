# AGENTS.md — HarmonyGo 多智能体协作公约与统一语言

> 本文件是**统一语言与口径的唯一权威**：与 docs/、历史对话或 agent 记忆冲突时，以本文件与当前代码为准；
> 口径变更必须同一 commit 修订本文件。**2026-12-05 精简**：术语的完整实测细节移入
> `docs/GLOSSARY.md`、逐域现状移入 `docs/CURRENT-STATE.md`；本文件保留规则与索引，未丢口径。
> 最后对齐：2026-12-05。

## 1. 项目身份

**HarmonyGo 是 dsh 的鸿蒙外壳，dsh 是这个仓库唯一的大脑。**
（显示名 **HarmonyGo**，包名 `com.qtepp.harmonygo`；旧名 TA Harness / `com.qtepp.taharness` 只留在历史里。）

- 仓库 <https://github.com/QtePP/harmony-go>（MIT）；镜像 <https://atomgit.com/qtepp/harmony-go>（同步 `scripts/push-all.sh`）；站点 <https://qtepp.github.io/harmony-go/>（`main` 的 `/docs` 发布）
- 形态：原生 ArkUI 客户端 + **同进程内**的 dsh 运行时；不套壳浏览器、不投屏、不连电脑
- 形态覆盖：phone / tablet / **2in1**；840vp 断点切单/双栏
- 目标：API 26 / HarmonyOS 7.0.0，arm64-v8a，minAPI 26（装不上 6.x）
- 类比：VS Code 与其进程内扩展引擎；Electron 之于 Chromium+Node

## 2. 统一语言（紧凑索引，详情见 `docs/GLOSSARY.md`）

<a id="user-profile"></a>

| 术语 | 一句话口径 | 锚点 |
|---|---|---|
| **dsh** | 唯一大脑：npm `@deepseek-ai/dsh` **0.2.2-rc.5**（依赖 676 包）；会话/工具/插件/模型/持久化全来自它，本仓不含 AI 能力 | 载荷 node_modules |
| **dsh-go** | 对照产品（Flutter+主机引擎）：鸿蒙版 v1.4.0 发 125.3MB HAP、旁加载未上架；**不是本仓，别写「鸿蒙第一次/唯一」** | `docs/DSH-GO-OHOS.md` |
| **HarmonyGo / 外壳** | 本仓库自身：ArkUI 界面 + 宿主适配层；代码/资源/命令一律用新名 | 本仓库 |
| **Payload** | `dsh-payload.zip` ≈**100.9MB**，首启解包到沙箱（**333.8MB**；平板 573MiB/15.8s），随 HAP rawfile | `scripts/assemble-payload.mjs`、`host/.../Payload.ets` |
| **Bridge** | 127.0.0.1:4517 回环 TCP，newline JSON-RPC 2.0；**单客户端**，新连接顶掉旧连接 | `host/bootstrap.cjs`、`model/DshClient.ets` |
| **Host 层** | NAPI dlopen `libnode.so` + `node::Start`，把 Node 拉进鸿蒙进程 | `host/NodeHost.ets`、`@fellow99/node-bridge` |
| **SDK / ACP** | 两条程序接口：**SDK 5 方法**（出厂默认、降级路径）/ **ACP 9 方法**（首启引导推荐、进程内可跑、真机闭环）；出局的是「宿主 spawn dsh」不是 ACP | `host/bootstrap.cjs`、`docs/SPIKE-ACP.md` |
| **ohos profile** | 自定义 profile 模板：bundle 依赖闭包声明插件（漏声明=永不 mount）+ insert 纯 JS `tool-fs-search-js` 并禁 stock 搜索；bootstrap 按哈希戳幂等安装、`acp`→`ohos` 重映射 | `host/profile-ohos/profiles/ohos` |
| **Session / Project / Workspace** | 会话 id 客户端生成、服务端 `.zstd` 日志；项目=命名桶+独立 workspace；默认项目 `filesDir/workspace`，其它 `workspaces/<projectId>` | `ChatModel.ets`、`ProjectStore.ets` |
| **Plugin patch** | 平台补丁 `ohos.patch.yml` + 用户补丁 `user.patch.yml`（后者后传、覆盖同名行） | `host/patches/` |
| **jitless / fetch-shim** | 无 JIT ⇒ 无 WebAssembly ⇒ 内置 undici 失效 ⇒ 纯 JS fetch 垫片接管**全家族**（只换 fetch 会惰性物化 WASM undici 而崩） | `host/fetch-shim.cjs`、`host/undici-esm.mjs` |
| **link-fallback** | 沙箱禁 hardlink ⇒ `copyFile(COPYFILE_EXCL)` 降级 | `bootstrap.cjs` |
| **840vp 断点** | ≥840vp 会话栏+对话双栏；<840vp 单栏、rail 进 sheet | `pages/Index.ets` |
| **dsh-home** | 沙箱内运行时主目录（bridge.log / bridge-status.json / sessions / storages） | `NodeHost.ets` |
| **ptc-runtime-vm / run_code** | in-process PTC（worker_threads+vm）：**0.2.2 已删 `tools.mode`**（写它启动失败）；native 直出 **44** 工具（dsh 25 + git/html/office_*/sys_* 十二个/python_run/pybot_reply/ontology），ptc 则 wire 上只有 `run_code` | `@ohos/dsh-bundle-ohos`、`dsh-tools/lib/index.js` |
| **credentials-live** | 目录 fs.watch + 1.5s 轮询 `<dsh-home>/.api-key`，`credentials.set()/unset()` 热发布（env 启动即冻结，改 env 永远无效） | `@ohos/dsh-credentials-live` |
| **time-context** | dsh 自带的 durable 时间注入（默认 10 分钟一次），**不是工具**；acp app 不含 → ohos bundle 自插一行 | `@ohos/dsh-bundle-ohos/cordis.patch.yml` |
| **tool-git** | 一个工具 8 动作 `clone/snapshot/pull/log/diff/status/commit/push`；isomorphic-git 纯 JS 零 WASM；`maxPackMb` 50、**传输中途** abort；shallow 不能 pull；`HEAD~1/HEAD^` 不认；commit 只暂存 `repos/<slug>`；push 需 `<dsh-home>/.git-token`（不进 env） | `@ohos/dsh-tool-git` |
| **tool-user-profile** | **2026-11-24 起 disabled**；代码/测试保留，旧受管块用 `ontology.migrate_profile` 迁移 | `@ohos/dsh-tool-user-profile` |
| **tool-ontology** | `node:sqlite` 本体（entity/fact/meta + superseded/retired）；12 动作、23 受控谓词；`agent/pre-step` 只注入**谓词索引**（值按需 `search` 拉取；命中记账、不涨置信度，`lib/hits.js`）；面板读 snapshot、删除写 commands；跨设备 bundle 合并不传库文件 | `@ohos/dsh-ontology`、`docs/ONTOLOGY.md` |
| **findings-inject** | `agent/pre-step` 读 `<dsh-home>/memory/findings/_summary.md` 注入下一轮（无结论不注入、同内容去重、每次注入记 `injections.jsonl`）；写端是 ArkTS `FindingsLog` | `@ohos/dsh-findings-inject` |
| **tool-system / sys_\*** | 12 个系统工具：日历读写、剪贴板读写（读先审批）、短信预填、拉起 app、联系人选择器、文件/图库选择器、Download/Documents 单层只读；全部走 HostBridge（127.0.0.1:4518）+ 审计 jsonl | `@ohos/dsh-tool-system`、`docs/OS-INTEGRATION.md` §12 |
| **tool-html** | `html` 工具：28 组件 + 令牌/修饰符；动作 `components/create/fill/check/preset/chart`；样式内联、明暗两套、零外链 | `@ohos/dsh-tool-html`、`docs/HTML-COMPONENTS.md` |
| **tool-office** | `office_read` / `office_write_docx` / `office_write_xlsx`：纯 JS ZIP+OOXML（Node zlib，零原生/WASM），`--jitless` 40/40；旧格式/pptx 明确不可用 | `@ohos/dsh-tool-office`、`docs/OFFICE.md` |
| **tool-python** | Pyodide 3.13（numpy/pandas）在隐藏 WebView Worker，文件桥 `<dsh-home>/python/{req,res}`；**实验、默认关**；超时重启；后台冻结 | `@ohos/dsh-tool-python`、`docs/PYTHON.md` |
| **trigger-engine** | `sys_triggers` 五动作，规则 `brain/triggers.json` **默认全关**；事件源 clipboard（有规则才读）/calendar（60s）；读内容类要审批；每条 30min 冷却；审计 jsonl | `@ohos/dsh-trigger-engine`、`docs/OS-INTEGRATION.md` §10.2.1 |
| **boot-report** | 启动 5s 把工具名与 web search/fetch 就绪写 `bridge.log`；就绪按 provider 路由偏好判定 | `@ohos/dsh-boot-report` |

### 2.1 英文口径（对外文案用，勿自创）

一句话：**HarmonyGo — a native shell for running DeepSeek Harness locally on HarmonyOS devices.**
展开：*No WebView, no screen mirroring, no tethering to a computer — the whole runtime lives inside the app process.*

- ❌ `native port of dsh` / `dsh rewritten for HarmonyOS`（未移植）
- ❌ `spawns a Node subprocess`（同进程）
- ❌ `offline`（要联网调模型；本意是 no tethering）
- ✅ 不套壳浏览器 = `not a WebView wrapper`；不投屏 = `no screen mirroring`

## 3. 架构口径（四层）

1. **依赖**：AI 能力 100% 来自 npm dsh；`assemble-payload.mjs` 装配为载荷随 HAP 分发。
2. **运行**：同进程内嵌，**不是子进程**；ACP 服务器进程内可跑（PassThrough 劫持 stdio + `runCli()`，零 spawn）。出厂默认 SDK，首启引导让用户选一次（落 `AppConfig.profilePrompted`，preferences 键 `profile` / `profile_prompted`），之后设置里切。
3. **集成点**：全在 `host/` 适配层（bootstrap / fetch-shim / undici 别名 / 装配期补丁 / `profile-ohos`），**不改 dsh 源码**。
4. **版本耦合**：协议契约是实测所得（2026-10-25），写死在 `DshClient.ets`；dsh 升级若改协议，此假设即失效。

## 4. 协议口径（以 `model/Protocol.ets` + `DshClient.ets` 为准）

两条 profile 并存，桥与 profile 无关（都是 stdio 上的换行 JSON-RPC）。

### 4.1 SDK（默认，5 请求 / 4 通知）

`initialize`（180s，**必须等到响应再发 prompt**，固定 cwd/provider/model）→ `session/prompt`（30s，入队回执）→ `session/resume`（30s，.zstd 恢复）→ `session/working-directory/set`（30s，目录须存在、持久化）→ `shutdown`（10s）。通知：`session.event` / `session.status` / `subagent.started` / `subagent.finished`。

- 事件信封 `{type, seq, time, data}`，**字段在 `data` 下**（读扁平 = 永远空列表）；空 `reasoning` 块必须跳过。
- 会话打开：`Index.ensureSessionOpen` 先 `resume`（"not found" 静默走新建）；非默认项目在首次 prompt 前先 `working-directory/set`。

<a id="protocol-acp"></a>
### 4.2 ACP（首启推荐，9 方法 + 流式 + 服务端审批）

`initialize`（可重复；`{protocolVersion:1, clientCapabilities}`）、`session/new`（服务端生成 id + `configOptions`）、`session/list`（只含已关闭/已持久化）、`session/resume`（活跃会话报 `already active`）、`session/close`、`session/prompt`（→`{stopReason}`）、`session/set_config_option`、`session/cancel`。服务端通知 `session/update`：`agent_message_chunk` / `agent_thought_chunk` / `tool_call` / `tool_call_update` / `usage_update`；服务端请求 **`session/request_permission`**（snake_case）。`session/prompt` 的 stopReason 为 `end_turn` / `cancelled`。profile 由 `DSH_PROFILE=sdk`（默认）/ `DSH_PROFILE=acp`（首启推荐）选择；`session/set_config_option` 的 configId 取 `model` / `reasoning_effort`。

**实测契约（勿凭直觉改）**

- 审批选项固定 `allow-once`/`reject-once`，应答 `{outcome:{outcome:'selected', optionId:'allow-once'}}`；答错/空 = 工具 `failed`（fail-closed）。
- **方法名全 snake_case**：`session/setConfigOption`、`session/set_model`、`session/set_mode` 均 `Method not found`；`session/cancel` 是**通知**（带 id 发也是 `Method not found`）。
- `set_config_option` 的 `value` 对 `model` 是**JSON 数组字符串**（`'["deepseek-official","deepseek-v4-pro"]'`），传错静默不改。
- **选项集会收缩**：切走后旧模型消失，切回报 `-32602 unknown model option`（=选项不可用，不是传输错误）；响应里的 `configOptions` 是**新权威**，不得缓存旧列表。
- 帧必须带 `"jsonrpc":"2.0"`，缺失直接 `-32600`（`id:null`，data 回显原帧）。
- **断线重连**：重连后 `initialize` 幂等，**直接对旧 sessionId 发 prompt**，不要 resume。断线时在跑的那一轮：服务端继续跑、update 投给新连接，但原 prompt 响应**永久丢失**且 update 无 turn/message id ⇒ 客户端无从判断结束；重连走**重置语义**（`initialize` → `session/close` 掐孤儿轮 → `session/resume` → 标记已中断）。
- **权限三档**：`DSH_PERMISSION_MODE` = `read-only` / `workspace-write`（默认）/ `danger-full-access`，审批策略 `danger-full-access ? 'never' : 'ask'`（会话创建即写 `permission/preset`、`sandbox/mode`、`approval/policy`；read-only 下裸写先被沙箱拒，带 `sandbox_permissions`+`justification` 重试才触发审批）；档位随会话创建固化，切档需重启且只影响新会话。
- **完全不答审批 → turn 无限挂起**（实测 10+ 分钟无决定）；**跑动中不能发第二条 prompt**（`a prompt is already in flight`，`packages/acp/acp/src/session.ts`）⇒ ACP 无 steering，插话只能排队或 `cancel`。
- 该 profile **`bash` 根本没注册**（平台补丁 `disabled: true`）——模型拿到的是 `unknown tool "bash"`，不是「执行失败」；家目录路径（如 `~/.git-token`）在沙箱外，`glob`/`read` 报越界。

## 5. 平台硬约束（六条）

| 约束 | 对策 |
|---|---|
| 禁 fork/exec | 同进程 Node；无 `git`/`rg` 等二进制工具面 |
| `node::Start` 每进程一次 | 崩溃即终态，UI 明示重启 |
| jitless ⇒ 无 WebAssembly | `fetch-shim.cjs` + undici ESM 别名 |
| 原生 `.node` 不可用 | 装配 `--ignore-scripts`，koffi 等不进载荷 |
| 禁 hardlink | `installLinkFallback`（copyFile EXCL） |
| 零受限 ACL | 默认 `--jitless`，无 JIT 权限也能跑 |

## 6. 环境与版本口径（易混点）

- **设备内嵌 Node = v24.2.0**（`bridge-status.json`）；**本机 PATH node = v25.9.0**；**DevEco 自带 = v24.14.1**（`…/tools/node/bin/node`，跑与设备同大版本验证时用）。三个数字并存不是笔误。
- dsh **0.2.2-rc.5**（钉在 `assemble-payload.mjs` 的 `PINNED_DSH_VERSION`，不解析 `latest`）；载荷 zip ≈100.9MB；HAP signed ≈267.7MB / unsigned 266.5MB（2026-11-28 构建）；桥端口 4517。
- `hdc` 不在 PATH：`/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc`。
- 设备按**型号+形态**识别：平板 MLR-AL00（tablet，≥840vp 双栏）/ 手机 CMM-AL10（phone，单栏）。**单栏只在手机验过、双栏只在平板验过**；`wm size` 在平板不可用。
- 序列号不进仓库（§8.5）；设备路径两视角同目录：hdc `/data/app/el2/100/base/<bundle>/haps/entry/files/…` ⇄ App `/data/storage/el2/base/haps/entry/files/…`（`context.filesDir`）。设备形态用 `param get const.product.devicetype` 确认。
- 载荷剪枝（2026-11-28，剪前 241MB）：剔除外国平台包、源码/`.d.ts`/`.map`/`.pdb`、测试/文档树、darwin/win 预编译。
- `oh-package.json5` 的 `description` 是另一套同义表述（`native ArkUI client with an in-process Node runtime`）。

## 7. 当前状态（摘要，逐域详情见 `docs/CURRENT-STATE.md` 与 `docs/STATUS.md`）

<a id="status-working"></a>
### 7.1 现在跑通

- 运行时：同进程 Node 24.2.0 + dsh 0.2.2-rc.5 + ohos profile；**十四个自研插件**；boot-report `tools(44)`（Python 关）/ 46（开）。
- 对话/会话/文件：流式+思考折叠+工具轨迹、插话队列、待办/目标条、上下文小环与原生面板（含每轮回执）、长按菜单三处统一、文件预览/分享/导出、HTML A2UI 产物、项目与会话同步（TCP + 星闪双机验成）。
- 端侧能力：记忆回执、本体（SQLite v3，真机闭环）、结论回流（`findings-inject` 注入下一轮）、**跨应用读取**（文件/图库选择器、Download/Documents 单层只读、日历、联系人 picker、剪贴板；均按需授权）、Office docx/xlsx（真机验成）、Python（Pyodide spike，默认关）、本机窄意图 gate、语音输入/朗读（离线引擎验成）。
- 安全/OS：四层沙箱 + 权限三档（均真机闭环）、隐私加固（读围栏/审批超时/凭据/同步闸门，2026-11-28 真机 A2/A1/K2/S1/S2/S5/S6 过）、桌面 2×2 服务卡片；意图框架进包但真机触发 **BLOCKED**。

<a id="status-blocked"></a>
### 7.2 没成 / 卡在平台上

- 系统通知卡片（`invalid creatorUserId`）、宿主 schedule（缺 session-controller）、ACP 无 steering、端侧 OWL 推理、本体无静态加密、`.credentials.yaml` 首启 644。
- 签名/发布口径、已知边界原文见 `docs/CURRENT-STATE.md`；真机验收记录写 `docs/STATUS.md`。

## 8. Agent 工作流约定

### 8.1 顺序

改 `.ets` → `devecocli check arkts [files...]`（需 CLI ≥1.3.10，一次传全部改动；旧版退 `check lint`）→ `devecocli build` → `devecocli run --skip-build --device <serial>`。构建成功前任务不算完成。

### 8.2 载荷迭代

仅 `host/` 或依赖变化：`node scripts/assemble-payload.mjs`（`--skip-install` 复用 staging）→ 再 build。

### 8.3 部署

`bash scripts/deploy.sh [serial]`（查设备→登录→签名缺失时生成→构建→装+启动，结束还原签名口径）。CLI 优先级：`DEVECO_CLI` > 仓库内 `.deveco-cli-path` > PATH；**本机多份 devecocli，PATH 会漂**，需要时钉死一份。

<a id="verify"></a>
### 8.4 验证

本地三段（装机前全绿再部署），一条命令全跑 `bash scripts/test.sh`；子集 `unit` / `arkts` / `local` / `device` / `ui "<计划>"` / `tla` / `card` / `ohosTest`。**同一个 `unit` 也在 CI 跑**（`.github/workflows/payload.yml`，`host/**`/`scripts/**` 变更触发）：`assemble-payload.mjs --skip-pack` 装钉死 dsh 后跑插件套件 + `--dump-config` 行 id 校验（`config.mode: native`，`tool-bash`/`tool-pwsh`/`tool-jobs`/`tool-fs-search`/`ptc-runtime` 为 `disabled: true`）；不需要 DevEco/设备/签名。脚本内部各段原始命令见 `scripts/test.sh` 自身。**两个坑**：(1) `hvigorw test` 断言失败**仍 exit 0**，失败只体现在日志 `ERROR: Error in <用例>`；(2) 恢复 `build-profile.json5` **只能用 `git checkout`**（文件备份会把已注入密码写回）。插件单测必须在载荷树内跑（插件 `index.js` 依赖 `@deepseek-ai/schemastery` 等包，仓库源目录直跑会 `ERR_MODULE_NOT_FOUND`）；启动冒烟应得到 `agentInfo.name = deepseek-harness-acp`（管道喂帧，`spawn` 发帧偶发零帧）。**文档闸**：`node scripts/check-oss-hygiene.mjs`（密钥/产物/大小/链接）+ `node scripts/check-doc-refs.mjs`（`AGENTS.md §N` 引用与 `docs/*.md` 路径必须可解析）。钉 CLI：`echo /path/to/devecocli > .deveco-cli-path`。

<a id="redlines"></a>
### 8.5 安全红线

`secrets.json`、签名材料、设备序列号不进公开仓库；公开文档不出现密钥；发现泄漏立即提醒轮换。

### 8.6 口径同步

改协议/架构/流程，必须同一 commit 更新本文件与相关 docs/。**跨文件引用优先写 `AGENTS.md#<anchor>`**（如 `AGENTS.md#gate`），比 `§8.8` 稳定：插条不会错位。

### 8.7 Token 预算

**无上限**；详细探索、多轮验证、完整取证优先于省 Token。

<a id="gate"></a>
### 8.8 交付门禁（2026-12-04 起，强制）

改 `entry/**` / `host/**` / `scripts/**` / `AGENTS.md` / `docs/**` 的任务，收尾前必须开 `gate_*` 门禁并 `gate_verify(close:true)` 拿到 PASS（工具 = desktop profile 的 `@local/dsh-gate`，源码 `/Users/apple/大肥鱼/dsh-gate`，公开仓 <https://github.com/QtePP/dsh-gate>）。配方（改什么跑哪条 argv）、判据与失败处理见 `docs/GATES.md`。工具面 `gate_open` / `gate_prove` / `gate_verify` / `gate_retire` / `gate_status`；台账落工作区 `.dsh-gate/`（gitignored），插件命名 `@ohos/dsh-*`（随载荷）与自研 `@local/*`（桌面）分开。**「做完了」以台账里的 exit code 与 sha256 为准，自述与过期证据不通过**；设备闸在开单时明知无设备就不要开真机义务，汇报里写 BLOCKED。

## 9. 文档地图

> 按主题分组；每个文件一行职责。未列出的临时/一次性记录不进本表。

| 主题 | 文件 |
|---|---|
| 状态与索引 | `docs/STATUS.md` 真机验收与踩坑日志（时间倒序，§7 证据侧）· `docs/CURRENT-STATE.md` **§7 展开**（逐域现状/未成/签名/边界）· `docs/GLOSSARY.md` **§2 展开**（术语完整细节） |
| 架构与协议 | `docs/ARCHITECTURE.md` 架构权威（进程剖面/硬事实/垫片/双 profile/沙箱/约束）· `docs/API-AND-SEQUENCE.md` 接口清单+6 张时序图 · `docs/BOOT.md` 启动链路走读 · `docs/SPIKE-ACP.md` ACP spike 与断线重连（§11）· `docs/GAP-ANALYSIS.md` dsh 能力缺口 · `docs/BREAKTHROUGHS.md` 六件突破与代价 · `docs/FAIL-CLOSED-PROBE.md` 审批 fail-closed 探针 · `docs/TRUTH-SYNC.md` 真源同步 |
| 构建 / 门禁 / 质量 | `docs/BUILD.md` 构建签名装机排障 · `docs/GATES.md` 交付门禁口径与配方 · `docs/ACCEPTANCE-GATES.md` 验收门禁记录 · `docs/ACCEPTANCE-RUNBOOK.md` 验收跑法 · `docs/VISUAL-TEST.md` 视觉测试 · `docs/MISTAKES-20261204-NIGHT.md` 事故复盘 |
| 隐私与安全 | `docs/PRIVACY-STATE-MACHINES.md` 8 台状态机/31 隐藏点/§14 修复 · `docs/RESTRICTED-VIEW.md` 受限视图 · `docs/tla/` TLA+ 套件（4 模块 11 配置，`bash docs/tla/run-tlc.sh`；jar 在 `.build/tla/`） |
| 端侧能力 | `docs/ONTOLOGY.md` / `docs/ONTOLOGY-DFS.md` 本体 · `docs/OFFICE.md` 端侧 Office · `docs/PYTHON.md` Pyodide · `docs/HTML-COMPONENTS.md` A2UI 组件库 · `docs/CONTEXT-LEDGER.md` 上下文账本与面板 · `docs/LOCAL-GATE.md` 本机窄意图 gate · `docs/TOOL-REG-AND-A2UI.md` 工具注册与 A2UI · `docs/CARD-E2E.md` / `docs/CARD-AGENT.md` / `docs/CARD-AGENT-BRIEF.md` 卡片 · `docs/BEHAVIOR-STORE.md` · `docs/BASE-SIGNALS.md` / `docs/BASE-STATUS.md` |
| 互联与同步 | `docs/PROJECT-SYNC.md` 项目/会话同步线协议与取证 · `docs/INTEROP-APIS.md` 通信能力盘点 · `docs/INTEROP-PRODUCT.md` 互联产品面与红线 · `docs/OS-INTEGRATION.md` OS 级互联（Permissions/HostBridge/`sys_*`/触发器/卡片/意图） |
| 端到端与演示 | `docs/END-TO-END-CHAIN.md` / `docs/END-TO-END-CHAIN-FIXES.md` / `docs/END-TO-END-INDEX.md` 端到端链 · `docs/DEMO.md` / `docs/DEMO-E2E.md` 演示与手工验收 · `docs/NEEDS-ANALYSIS.md` 需求分析 |
| 对照与研究 | `docs/DSH-GO-OHOS.md` dsh-go 鸿蒙版事实核对 · `docs/DSH-GO-PARITY-V2.md`（现行）/ `docs/DSH-GO-PARITY.md`（历史）· `docs/KIT-ADOPTION.md` 可继承 Kit · `docs/OPENBITFUN-COMPARISON.md` · `docs/REFERENCE-dsh-harmonyos-pc.md` · `docs/CAPABILITY-GAP-20261129.md` |
| 规划与治理 | `docs/ROADMAP.md` · `docs/MOAT-PLAN.md` 护城河 · `docs/OPEN-SOURCE-STRATEGY.md` / `docs/OPEN-SOURCE-READINESS.md`（含 `sig_ai_model` 挂靠路径）· `docs/PLUGIN-MIGRATION.md` · `docs/PLUGIN-SDK.md` 插件 SDK · `docs/POSITIONING.md` · `docs/PERSONAL-AGENT.md`（§3–§6 方向已停） |
| 排版版 | `docs/index.html` / `docs/on-device-architecture.html` / `docs/breakthroughs.html`（GitHub Pages 站点） |
| 其它 | 垂域仓 <https://github.com/QtePP/Harmony-harness-game>（私有；`@ohos/dsh-sanguo` 等在本仓外，本仓不认识垂域概念）· `.workbuddy-ai/memory/`（本地会话记忆，gitignored） |

## 10. Skill 路由（UI 设计）

本仓库的 **UI 设计 / 界面改动**任务，动笔前必须先用 `skill` 工具加载两个精选 skill（**都加载，不问**）：

1. `swiftui-patterns` —— 当 **ArkUI 范式与状态管理参考**读（范式映射，不是让写 SwiftUI）；
2. `make-interfaces-feel-better` —— 间距 / 字级 / 阴影 / 动效 / 命中区等界面细节打磨。

其余任务的路由查全局 `dsh-skill-router`。
