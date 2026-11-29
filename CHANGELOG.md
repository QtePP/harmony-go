# 变更记录

本文件记录值得写下来的变更。格式参考 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.1.0/)，
版本号遵循 [语义化版本](https://semver.org/lang/zh-CN/)。

## [Unreleased]

### 系统集成

- **P1 OS 入口：桌面 2×2 服务卡片 + 意图框架声明（2026-11-28，平板 MLR-AL00）**。
  Form Kit：`form_config.json`（2×2 静态卡片，`updateEnabled:false`，不跑定时刷新）、`EntryFormAbility`
  （onAddForm 记 formId、onUpdateForm 重读快照）、`form/WidgetCard.ets`；数据源 `WidgetState`
  写 `dsh-home/widget/state.json`（状态 / 40 字脱敏摘要 / 时间），App 在回合开始结束、审批出现时
  用 `formProvider.updateForm` 推一次。真机验成：添加至桌面可见、摘要随回合更新、长回合显示「正在跑」。
  Insight Intent：`insight_intent.json` + module.json5 `ohos.insight.intent` + `QuickAskExecutor`
  （foreground）→ `QuickAskInbox` → 输入框预填（不自动发送）。**真机触发 BLOCKED**：本机无意图框架
  调试入口/白名单，小艺不接受自定义垂域；等价 want 预填链路已用 `aa start --ps quickAskText` 验成。
  证据与缺项见 `docs/OS-INTEGRATION.md` §9，截图 `docs/images/os/`。

### 功能

- **B 批：联系人选择器 + 无障碍通知监听（2026-11-28，部分真机验证）**。`HostBridge` 新增
  `contact.pick`（`contact.selectContacts()`，零权限系统选择器，只回姓名+首个电话，取消返回
  `picked:0` 不算错误），Node 侧新增 `sys_contact_pick`（七工具）。新增
  `NotifyAccessibility`（`AccessibilityExtensionAbility`，`type: accessibility`，独立进程
  `:accessibility`，`accessibility_config.json` 声明 `retrieve`）：筛 `notificationUpdate`，
  把 bundleName / contents / description 追加到 `dsh-home/notifications.jsonl`，**只落盘、不联网、
  不喂模型**，文件由沙箱默认 0600 保护；设置页新增「系统通知（无障碍）」入口与说明。
  **真机**：选择器调起 PASS（系统「选择联系人」弹出、安全访问提示、已选 0/1）；选中未验
  （平板通讯录为空，取消返回 0 人）；通知监听 **BLOCKED**——扩展与入口已就绪，但需用户在
  「设置 → 辅助功能 → HarmonyGo」手动开启，本轮未完成开启与通知捕获。详见
  `docs/OS-INTEGRATION.md` §9/§10 与 `docs/STATUS.md` 2026-11-28 条。

- **OS 级系统应用互联 P0（2026-11-28，平板真机）**：新增 `HostBridge.ets`（127.0.0.1:4518 反向
  loopback，token 鉴权，端口被占自动顺延）与 `@ohos/dsh-tool-system` 六个工具——
  `sys_calendar_add` / `sys_calendar_list` / `sys_clipboard_write` / `sys_clipboard_read`（先走审批）/
  `sys_sms_compose` / `sys_open_app`（白名单）；每个系统动作写
  `dsh-home/brain/audit/system-actions.jsonl`；`module.json5` 增加 READ/WRITE_CALENDAR。
  真机：`tools(37)`；日历写入/读取、剪贴板读写（审批卡）、打开设置 PASS；白名单外拒绝 PASS；
  短信只能调起应用不能预填（平台 MMS 未声明 `sendToData`/sms scheme，BLOCKED，工具摘要已如实描述）。
  验收与四个踩坑（TCP data 类型、剪贴板空值、app.open ability、danger-full-access 关闭审批）见
  `docs/OS-INTEGRATION.md` §9 与 `docs/STATUS.md` 2026-11-28 条。

- **触发器引擎 C 批（2026-11-28）**：新增 `@ohos/dsh-trigger-engine` 与 `sys_triggers` 工具
  （list/add/enable/disable/remove）。规则存 `<dsh-home>/brain/triggers.json`，默认全关；剪贴板源
  只在有已启用规则时每 3 s 读一次，日历源每 60 s 轮询；动作 `notify`/`clipboard_write`/`calendar_add`
  已实现，`open_session` 留桩。读内容类规则必须经审批写 `confirmedAt` 才生效，每条 30 分钟冷却，
  每次触发写 `brain/audit/system-actions.jsonl`。真机：剪贴板规则闭环 PASS（改写 + 审计），
  日历规则因设备被另一会话占用未验（BLOCKED）。代码随 `b91ff5e` 落地，本文档与样例补充见本 commit。

- **修复触发器日历规则的窗口查询（2026-11-28，真机验证）**：HostBridge 的
  `EventFilter.filterByTime` 只返回完全落在 `[from,to]` 内的事件，引擎用
  `to = now + window` 会漏掉所有「开始时间在窗口内、结束时间在窗口外」的事件（真机实测
  19:14–19:44 查询看不到 19:28–19:58 的会）。改为 `to = now + (window + 24h)`，只按开始时间判定。
  同时修复无 config 时 `Config()` 返回 undefined 导致 `setInterval` 1 ms 空转。
  真机复验：19:16:37 触发一次（审计 + state），随后两轮轮询无重复（30 分钟冷却）。

- **服务卡片摘要改取结论句（2026-11-29，真机验证）**：卡片原先截整条回答的前 40 字，会截到
  模型开场白（「先说清楚一件事…」）。新增 `Index.summaryLine()` 逐行挑选：剥 markdown、跳过短行/
  标题/开场白，优先含「结论/已完成/已修/PASS/结果」的行，否则取第一行有效文本；桌面卡片与通知
  正文共用。布局与 `WidgetState` 落盘格式未变。真机截图：
  `docs/images/os/card-fixed-2026-11-29.jpeg`（并排 `card-before-after-2026-11-29.jpeg`）。

### 构建与体积

- **载荷剪枝第二批：删 macOS/Windows 原生 prebuild（2026-11-28，真机验证）**。第一批按扩展名删了源码/类型/map，
  但 `@img/sharp-libvips-darwin-arm64`(17.4MB)、`@vscode/ripgrep-darwin-arm64`(4.3MB)、
  `@koromix/koffi-darwin-arm64`(1.2MB) 等 macOS/Windows 原生包仍在包里——OHOS 是 aarch64-linux，
  这些 require 一定走 platform 不匹配分支。新增 6 项到 `pruneForeignPlatformPackages()` 的删除列表；
  `@img/sharp-wasm32` **保留**（darwin 原生删掉后它是设备上唯一可能可用的图像路径）。
  实测：payload zip 117.5MB → 96MB，unsigned HAP 277MB → 254MB，设备解包树 596MB → 573MB；
  真机 Smoke PASS、`tools(33)` 齐全、模型回答正常。累计 payload 241MB → 96MB（−60%）。

### 修复

- **K7 失败页补「设置」入口，真机部署验证（2026-11-28）**。清空 API Key 后应用进 fail-closed 失败页，
  原界面只有「重试 / 诊断信息」，用户无法自助回到设置。现在失败态多一个主按钮：失败原因提到
  `API Key/凭据/密钥/未配置` 时显示「配置 API Key」，否则显示「设置」，点击直接打开设置面板。
  ArkTS 检查 76 文件通过；`scripts/deploy.sh` 已在平板 MLR-AL00（`6MFGK26527000022`）上完成
  构建→签名→安装→启动，Smoke PASS；失败页视觉验证要清 key 才能触发，按不动用户凭据原则未跑。

### 开源就绪

- **开源卫生门禁 + 就绪度评估（2026-11-28）**。新增 `scripts/check-oss-hygiene.mjs` 与
  `.github/workflows/hygiene.yml`：每次 push/PR 检查必需治理文件齐全、密钥/签名材料/构建产物不入库、
  疑似密钥形状、单文件 20MB 上限、入口文档相对链接可达——全部不需要 DevEco、设备或签名，
  `payload.yml` 只在 `host/**` 变更时触发，覆盖不到 README 烂链这类问题。补 `.github/DCO.txt`
  （DCO 1.1 全文，此前只在 `GOVERNANCE.md` 里引用外链）与 `.github/ISSUE_TEMPLATE/config.yml`
  （安全漏洞走私密 advisory、构建问题指向 `BUILD.md`、写插件指向 `PLUGIN-SDK.md`）。
  `docs/OPEN-SOURCE-READINESS.md` 记录进入生态的三条路径（自建 SIG / 挂靠 `sig_ai_model` /
  孵化仓 + 市场上架）各自的入口·材料·卡点·第一步，以及 20 项逐项打分（13 有 / 5 部分 / 2 缺）；
  结论：**社区没有 HarmonyGo 的 SIG**，文件层面基本就绪，缺的是共同体证据（维护者、外部贡献者、
  英文安装路径、SPDX 头、可复现构建）。

### 构建与体积

- **载荷剪枝：HAP 388→283MB，载荷 zip 241→118MB（2026-11-28，本机验证、未上设备）**。
  `scripts/assemble-payload.mjs` 新增 `stripNonRuntimeFiles()`：在装配期按扩展名删除 `.ts`/`.d.ts`/
  `.cts`/`.mts`/`.map`/`.pdb`（Node 只执行 `lib/*.js`；不按目录删，`debug` 等包的运行时 JS 在 `src/` 下）。
  `node_modules` 1.0GB→356.6MB（61,412 个源码/映射文件 + 443 个测试/文档目录 + 23 个测试文件），
  `dsh-payload.zip` 241MB→111.4MB，unsigned HAP 388MB→277MB。`.md` **保留**——`dsh-skill-*` 的
  `SKILL.md` 是 host 运行时读取的资产，第一版误删导致 `/skill` 为空，已修正并写进注释；测试/文档树
  同样跳过整个 `skills/` 子树。新增 `scripts/measure-payload.mjs`（统一 `mb`/`mib` 口径，量 zip /
  载荷树 / 本机 unzip 耗时 / 可选设备侧 `du -sk` 与文件数，输出 `.build/payload-measure.json`），
  设备复测步骤进 `docs/BUILD.md` §5.6。验证：`bash scripts/test.sh unit` 14 套全过、`arkts` 76 文件
  0 error、剪枝后全新 `DSH_HOME` 的 ACP `initialize` 冒烟通过、`devecocli build` 成功；设备侧体积与
  首启耗时尚待复测。

- **首装解包耗时真机验收（2026-11-28，平板 MLR-AL00）**：卸载重装 signed HAP 267.7 MB 后，
  点「用 ACP」→ `node.log` 首行 **15.76 s**，→ 运行时就绪 **22.7 s**；`files/payload` 573 MiB（块占用，
  32,294 条目）、`dsh-home` 1.7 MiB、`payload.zip` 已删、`tools(31)`（Python 关）。与上一轮相比
  载荷块占用 596→573 MiB、zip 111.4→100.9 MB、signed HAP 277→267.7 MB。同轮发现并修掉
  `measure-payload.mjs` 的符号链接重复计数（`stat`→`lstat`：32,323/358.5 MB → 32,278+16/333.8 MB），
  并确认解包测量对并发 hdc 调用极敏感（15.8 vs 33.5 / 81.0 s）。步骤与合格线见
  `docs/BUILD.md` §5.6，记录见 `docs/STATUS.md` 2026-11-28 条。

### 安全

- **隐私状态机第四批：会话档位收口、未发送消息留痕、解绑失败不再假装成功（2026-11-28，本机验证、未上设备）**。
  A8：`office_write_*` 改按会话解析档（`sandboxPolicy.resolve({session})`）判 read-only，不再读部署默认档，
  修掉「老会话 read-only + 新默认 workspace-write」时的跨档写入绕道。A7：`html` 的 create/fill/chart/preset
  与 `git` 的 clone/snapshot/pull/commit/push 加同一套会话档位闸门，read-only 下拒绝写工作区；
  `html check` 在 read-only 下只分析不写基线。E4：图片准入/格式被拒不再整条消息消失——新增
  `appendUnsent()` 把用户轮次与「未发送」系统行落盘。E5：传输断开若重连流程未接管，补一条
  「是否送达未知」并持久化。P2：`DirGrant.revoke` 返回成败，系统撤销失败时保留绑定并提示，
  不再吞错后宣称已解绑。插件套件 office 42 / html 43 / git 50、ArkTS 76 文件、LocalUnit 均通过；
  真机复验仍缺设备（见 `docs/PRIVACY-STATE-MACHINES.md` §14、`docs/STATUS.md` 2026-11-28 条）。

- **隐私状态机第三批：审批可见性与按会话分槽（2026-11-28，本机验证、未上设备）**。A3：APPROVAL 弹窗不再只写
  「工具请求」——把 `approval/request` 与紧邻的 `tool_call` update 按 `toolCallId` 关联，显示工具名和
  `command/file_path/path/url` 等关键参数（长命令截断 400 字）；关联不上时明确说明，不编造名字。
  A4：新增 `model/ApprovalQueue.ets`，审批按 sessionId FIFO 排队，B 的请求不再顶掉 A 的、导致 A 的 turn
  挂到 120s 看门狗。ArkTS 检查通过，队列排序/过期由 LocalUnit 覆盖。

- **隐私状态机首批修复（2026-11-28，本机验证、未上设备）**。按图灵奖得主 Lamport 的 TLA+ 思路先把
  隐私边界写成可执行模型（`docs/tla/`，11 个 TLC 配置：4 个 safe 必须通过、7 个 hunt 必须给出反例），
  再修其中 7 处：`read`/`read_image` 补模型可见读围栏（`host/read-fence.mjs`，装配期注入
  `dsh-tool-fs` 唯一公共入口，拒绝 dsh-home 凭据/会话日志/补丁/缓存/HAP `resources/`）；
  `git push` 不再把 `.api-key` 当 GitHub token；清空密钥写 `key_cleared` 墓碑、空 key 时客户端拒发；
  审批 120s 无人回答自动 `reject-once`；同步接收端单会话闸门；v2 会话延迟到文件提交后导入。
  **防回归**：TLA+ 套件接进 `bash scripts/test.sh tla` 与 CI 的 `tla-suite` 作业（11 配置全绿，约 7s）；
  读围栏单测 9/9 与 git 49/49 进 `unit`。扫描结论、未修项与原因见
  `docs/PRIVACY-STATE-MACHINES.md` §14，验收记录见 `docs/STATUS.md` 2026-11-28 条。
- **隐私状态机第二批（2026-11-28）**：S2 未握手不写 staging（`accepted` 闸门）、S4 提交事务化（预检 + 失败回滚）、
  S5 停止接收逐个关闭所有连接、S6 配对码 6→8 位；`bash scripts/test.sh arkts` 通过，双机回归仍待设备。

### 文档

- **可继承的 Kit 盘点 + just-bash 本机实测（2026-11-28，本机验证、未上设备）**。新文档
  [`docs/KIT-ADOPTION.md`](docs/KIT-ADOPTION.md)：① just-bash **3.6.1** 在 **Node 24.14.1
  `--jitless`** 下可用——`import` 116 ms、单命令 4–6 ms、85 个内置命令（含 `rg`）、RSS 80–97 MB；
  栅栏实测（`/etc/passwd`、`../`、越界 symlink 全部不可达，宿主文件未被改写）、`maxExecutionTimeMs`
  1500 → exit 124、Worker `terminate()` 1.2 s；**`sqlite3` 依赖 sql.js（WASM）必须从命令白名单剔除**，
  `python3`/`js-exec` 默认不可用；`gzip`/`tar` 可用，`bzip2`/`zstd` 不存在。② 继承要改什么：
  `ReadWriteFs` 的 root 必须 `realpath`（macOS `/tmp` 是 symlink）、只读档要用 `OverlayFs(readOnly)`、
  必须放 `worker_threads` 否则死循环卡桥；安装树 102 MB → 裁 `sql.js`/`typescript`/cpython vendor
  后估 ≈35 MB（压缩约 10 MB）。③ 两种接法（终态：替换 dsh `subprocess` provider；第一步：独立
  opt-in `bash` 工具）。④ 系统 Kit 矩阵：ScanKit（配对扫码/生成二维码）、PDFKit（PDF 预览）、
  BackgroundTasksKit（DATA_TRANSFER 连续任务，**10 分钟上限**）、AssetStore/HUKS/UserAuth（隐私债）、
  IntentsKit/AgentFrameworkKit/A2A（长期入口），AccessibilityKit 与 TinyEMU 明确不跟。
  `docs/DSH-GO-OHOS.md` §6 的「没有 bash」一行改为「已实测可行」并指向新文档。
- **dsh-go 已有鸿蒙版：修正排他口径（2026-11-27 核对）**。dsh-go 自 **v1.4.0（2026-11-25）** 起
  发 `dsh-go-1.4.0-ohos-unsigned.hap`（**125.3 MB**、未签名、旁加载、未上架；v1.4.1 的 release
  资产里没有 HAP），2026-11-06 起在 HBN-AL00 真机跑；架构是 Flutter（oh-flutter 3.47.9）+ Ark
  宿主 + **进程内 Node 24.22.1**（`--jitless`、一次启动），`bash` 走 just-bash、`rg` 走 re2js、
  `gh`/`python3` 走 TinyEMU 客体。因此「让鸿蒙**第一次**能原生承载现代 agent 运行时」不再成立：
  `README.md` / `docs/POSITIONING.md` / `docs/index.html` 改为「能」，`POSITIONING.md` §6 新增
  「与 dsh-go 的关系」一行；`docs/DSH-GO-PARITY-V2.md` 页眉标注基准仍是 v1.1.0、§12 修正覆盖平台；
  `AGENTS.md` §2 增加 `dsh-go` 词条。新增 [`docs/DSH-GO-OHOS.md`](docs/DSH-GO-OHOS.md)：
  证据、架构与虚拟进程/Linux 客体对照、我们落后的两条硬指标（**HAP 388 MB vs 125.3 MB**、
  **没有 `bash`**）与复核命令。护城河结论不变：端侧本体、设备间同步、原生 ArkUI 仍未被复制。

## [1.1.0] - 2026-11-26

### 变更

- **改名 HarmonyGo（2026-11-23）**：产品名 `TA Harness` → **HarmonyGo**（桌面图标名、启动页、对话页标题、
  通知文案、隐私政策、README/CONTRIBUTING 标题）；包名 `com.qtepp.taharness` → `com.qtepp.harmonygo`；
  仓库 `deepseek-harness-harmony` → `harmony-go`。
  **包名一改就是换 App**：新包不能覆盖升级旧包（沙箱数据不迁移，旧包里的会话/密钥/工作区都留在旧 App 里）；
  两者同时装着会抢 `127.0.0.1:4517`——桥是固定端口 + 单客户端，旧包在跑时新包会以 `EADDRINUSE` 起不来，
  所以先 force-stop 或卸载旧包。签名 Profile 绑 bundleName，换名后要重跑
  `devecocli signature generate --force`。构建产物的 `.app` 前缀来自本地工程目录名，
  `build-release.sh` 已改成 glob 取，不再写死。

### 新增

- **记忆回执补「本轮移除了硬约束」（2026-11-26 真机）**：`agent/pre-step` 原来只在 pinned
  全部删光时记 `removed`，删一条（如 `language`）而 `name`/`allergy` 还在时完全静默。现在比较
  上一次注入的 fact id 与当前 pinned，部分删除也发 removal notice 并注入剩余快照；回复下显示
  「本轮移除了硬约束」。真机 CMM-AL10：3 条基线 → 删 language → 本轮 chip → 下一轮答
  「语言偏好现在没有记录」；插件单测 53/53，截图 `docs/images/screens/21-memory-removal.jpg`。
- **每轮回执（2026-11-26 真机）**。上下文面板「最近 N 轮」整行可点，进入 `TurnDetailPanel`：
  用时 / 步数 / 工具调用 / 缓存命中，未缓存输入 / 输出 / 缓存读 / 缓存写，本轮窗口柱，
  逐步「入 / 出 / 缓存 % / 窗口」与工具 chip（名字 · 耗时 · ✓/✕，点开就地展开参数与结果摘要），
  以及只属于这一轮的注入 / 切模型 / 压缩事件。数据是**账本 + 本机 `ChatMessage.trace` 的时间连接**
  （步窗口 `[结束−耗时, 结束]`，窗外落最近步），**账本没有新增任何行、载荷未重打**；
  返回键三级：回执 → 面板 → 应用。旧轮无账本、轨迹被清、中断步都有各自的降级文案；
  低缓存的轮次会标「首步 N 未命中」，回执解释一次性前缀重建（构建更新/换模型/工具或系统提示变更）；
  会话命中率改显**稳态**（剔除首步重算），下面写「另 N 次首步重算（X 未命中）」，不再被一次更新拖低。
  新增 `model/TurnDetail.ets`（纯函数，LocalUnit 直测）与 `view/TurnDetailPanel.ets`。

- **上下文面板 v2 + 账本三种行（2026-11-26 真机）**。`@ohos/dsh-context-ledger` 在同一份
  `context-ledger.jsonl` 里写结算（`v:1`，新增 `u/au/tr/ij` 四类消息拆分与 `thr/rsv` 压缩预算）、
  事件（`v:2,k:"e"`：注入/切模型/压缩/裁剪 + 有符号 delta）、步（`v:2,k:"s"`：墙钟/工具耗时/调用数），
  旧文件照常读。面板从 4 张卡扩到 8 块：占用条上的**自动压缩阈值刻度**（`min(窗口×0.8, 窗口−预留−64k)`，
  本机 727k/69%、预留 256k）、轮/步/工具/跨度、**最近 24 步趋势**（注入/压缩带点、可点选）、
  **六类组成**（系统/工具/用户/注入/助手/工具结果，按 `msg` 总量归一）、缓存、**事件**、
  模型与工具耗时、最近 12 轮。对齐的是社区插件 dsh-context 的 Current Context / Trend / Events /
  Timing / Stats；**刻意不做**它的 Context Browser（逐段内容）、File Activity、Fleet、成本估算
  （要联网取价目表）——账本的原则仍是只记计数与生产者。插件单测 12/12、`test.sh unit` 13 套全绿、
  LocalUnit 通过、真机 CMM-AL10 截图验成。详见 `docs/CONTEXT-LEDGER.md`、`docs/STATUS.md` 2026-11-26 条。

- **记忆回执 + 存储面板 + 开源 P0（2026-11-25 真机 / 工程）**。
  D3：回复下显示「本轮新带入 N 条记忆」，点开显示谓词/值/来源/日期；插件在 `agent/pre-step`
  写 `<dsh-home>/ontology/injections.jsonl`，ACP 在 settle drain 后 attach（修了「ACP 无
  `assistant/message`」与「prompt 响应早于最后 chunk」两个根因）。D1/D2：解包成功后删除
  沙箱 `payload.zip`（−229MB），设置新增存储面板（2.10GB / 运行时 ≈1.43GB，真机截图复核）。
  开源 P0：`TRADEMARK.md`、`GOVERNANCE.md`、DCO/PR/RFC 模板、`CODEOWNERS`、
  `scripts/generate-sbom.mjs`（CycloneDX，642 个去重包）、`.github/workflows/release.yml`
  （payload + SBOM + SHA256；HAP 仍手工签名）、第三方声明更新到 dsh 0.2.2-rc.5。
  插件单测 50/50（ontology）并入 `bash scripts/test.sh unit`（13 套全绿）。

- **本体时间模型 v2（2026-11-24 真机）**：`fact` 增加 `valid_from` / `valid_to` / `recorded_at` /
  `superseded_at`，`remember` / `correct` 支持 `effective_at`（现实生效时间，缺省为当前时间）；
  单值谓词按 `valid_from` 比较——新的取代旧值并关闭旧区间，较早的写为历史不覆盖当前值；
  同步先比 `valid_from`、同级再比 `recorded_at`；schema 升到 v2，旧库重建（旧数据不保留，用户确认）；
  设置面板显示「生效时间」。单测 29/29，平板真机验成（2020 上海 vs 2024 北京 → 北京生效、上海留历史）。


- **项目主题预设 / 数据驱动图表 / 亮暗双导出（2026-11-23 真机）**。`html` 工具新增 `preset` 动作
  （`.dsh-html/presets.json` 存默认主题与命名预设，`create` 自动继承，`check` 报主题漂移）与 `chart` 动作
  （CSV/TSV/JSON → 柱/横条/堆叠/折线/热力/环形，坐标与百分比由工具计算）。预览页导出菜单新增
  「导出长图（亮 + 暗）」：强制 `data-theme` 各截一张整页长图，用于检查两套主题是否都成立。真机验收：
  preset-page.html 继承 `--accent:#0f766e`，折线坐标验算正确；亮/暗长图各一张、同尺寸 1323×2451、
  底色分别 `#f7f7f5` 与 `#14140f`。插件单测 41 条并入 `bash scripts/test.sh unit`。


- **`html` 组件库令牌化 + 9 个展示组件（2026-11-23 真机）**。组件不再把颜色/间距/字号/宽度写死：改成
  CSS 令牌（`--accent`、`--c1…--c5`、`--gap*`、`--radius*`、`--page-max`、`--fs-*` 等）+ 修饰符
  （`card.flat/tinted/accent`、`stat.hero`、`steps.compact`、`wrap.wide`、`body.density-*`…），
  `create` 支持 `tokens` 覆盖与 `theme/width/density` 快捷参数，观感随令牌整体变化。新增
  `chart-stack` / `chart-hbars` / `chart-line`（静态 SVG）/ `chart-heat` / `section-head` / `figure` /
  `gallery` / `avatars` / `plans`；`check` 增加「正文写死十六进制颜色」告警。单测 33 条并入
  `bash scripts/test.sh unit`；真机（手机）模型生成 22.6KB 暗色页面，堆叠柱/横向条/折线/热力格/方案卡
  均按 `--accent` 令牌渲染，0 外链、0 告警。


- **`html` 组件库扩到 19 个：图表、可排序表格与检查基线（2026-11-23）**。新增纯 CSS 的 `chart-bars`
  （柱状）与 `chart-donut`（`conic-gradient` 环形）；`table-sortable` 用页面内联脚本做表头排序 +
  `data-page-size` 分页，属于渐进增强（脚本禁用时表格仍完整显示，导出保留当前状态）；`check` 增加
  **基线对比**：把体积/组件/warn+error 写进 `.dsh-html/<page>.json`，再次检查时输出体积与组件增减，
  用来发现页面漂移。插件单测 27 条并入 `bash scripts/test.sh unit`（含用假 DOM 验证表头排序），组件清单见 `docs/HTML-COMPONENTS.md`。


- **`html` 工具：A2UI 组件库写页面（2026-11-23 真机）**。此前网页由模型用 `write` 从零拼，每次重复推理
  排版/配色/移动端，产品上表现为风格漂移、偶发 CDN 外链（离线打不开）与 `window.print()` 按钮（点不动）。
  新工具 `html` 提供四个动作：`components`（16 个组件 + 可复制片段）、`create`（单文件骨架：内联样式、
  明暗两套色、移动端优先、零外链）、`fill`（放进 `<main>` 内容插槽）、`check`（外链/缺 viewport/体积/
  打印按钮/未知 class）。真机验收：模型自己按工具提示生成 9.4KB 页面（stats + steps，0 外链），
  预览正常；插件单测 19 条并入 `bash scripts/test.sh unit`；组件清单见 `docs/HTML-COMPONENTS.md`。


- **HTML 产物导出为整页长图 PNG / 单页 PDF 并分享（2026-11-23 真机）**。Web 预览新增「导出」菜单：
  `enableWholeWebPageDrawing()` + `webPageSnapshot()` 拿整页位图，PNG 直接编码；PDF 不引库，把整页
  JPEG 以 `DCTDecode` 嵌进单页 PDF（页面按原比例，长文保持一页长文档），生成后直接拉起系统分享面板。
  真机验收：健康计划页导出 **1323×16000 / 945KB** 的 PNG 与 **992.25×12000pt / 968KB** 的 PDF，
  文件取回复核、PDF 渲染正常。


- **项目文件同步：整个工作区或用勾选的文件，从一台设备发到另一台（2026-11-23 真机双向验成）**。
  和「互联」的文本消息是两套东西：消息是一行 JSON，一个项目是带二进制文件的目录树。
  新协议在 `common/ProjectSync.ets`：`[u32 headerLen][header JSON][u32 dataLen][data]` 分帧，
  `hello(code/manifest) → accept → file → chunk(32KB) → fileEnd → done`；**一次只有一块在途**做背压。
  接收端**打开「接收」才监听**、显示 6 位配对码（发送端在 hello 里重复，错码直接 deny、零字节落盘），
  文件先写 `cacheDir/sync-incoming/`，全部到齐且大小核对通过后才逐个 rename 进工作区；
  **同名不覆盖**而是列在结果里；跳过 `.git`/`node_modules`/`.hvigor`/`.build`，单文件上限 64MB。
  界面在 设置 › 互联 ›「打开项目同步…」：选项目、全部/勾选、发送（填地址+码）或接收（显示码+地址）、进度。
  真机（手机 CMM-AL10，Mac 做对端、hdc 端口转发跨网段）：设备收 3 文件/200041 字节，
  取回 `random.bin` 的 MD5 与源文件一致；设备发 3 文件/195.4 KB，Mac 端逐文件校验 OK。
  协议与传输已解耦，星闪适配只差 transport；详见 `docs/PROJECT-SYNC.md`。
  **会话也能一起带**（同一轮里补的）：手动勾选会话 → 走独立的 `sessions` 帧（JSON，`raw` 是本地存储的
  原始转录）→ 接收端并入本地会话索引，标题带「（导入）」、同 id 跳过不覆盖、图片不随行。
  真机双向验：设备→Mac 收到 778 字节（3 条消息）；Mac→设备导入后会话列表出现、点开能看到完整对话。
  **传输层现在可换**（同一轮）：协议与传输解耦成 `SyncLink` + `SyncSession`，WiFi 与**星闪（NearLink）**
  是同一协议的两种链路——星闪面板提供「搜索附近设备 / 打开广告等待连接」，分片仍 32KB（端口 MTU 65535）。
  并补了设备内 loopback 回归（`bash scripts/test.sh device` 里 3 个用例）：正常传输查字节数、
  错配对码查「零落盘」。**星闪已双机跑通**：手机 ↔ 平板各跑一半设备端用例，
  17 字节文本 + 40000 字节二进制完整落地，两端 4/4 通过（见 `docs/PROJECT-SYNC.md` §6；
  过程中修掉四个真机坑：发送端建端口、等待 CONNECTED 事件、4KB 分片、接收端 ack 后才挂断）。
  随后修掉第五个（实测发整棵工作区时报 `operation failed`）：**控制帧也要分片**——157 个文件的
  manifest ≈7KB 一帧被星闪拒收，星闪改走 v2 分片 `blob`（TCP 保持 v1 不动），122 文件 + 40KB
  二进制双机 4/4 通过；UI 同时接了星闪日志文件（`cacheDir/nl-ui.log`）便于取证。
  再修第六个：**发送方 100% / 接收方 43% 的卡死**——发送端等 `ack` 超时后吞错断链，接收端还在等尾巴；
  现在星闪必须收到 ack（30s 超时报错）、接收端 30 秒无数据触发看门狗、写入加 4ms 节流；
  1.5MB + 122 文件复测两端 4/4（`RELIABLE` 模式在该设备上会拒 4KB 写，已回退 `BASIC`）。

- **产出的文件可以直接分享给别的 App（长按文件 / 预览页「分享」）**：模型写的文件以前只有两条出口——预览页把它
  当内容看、消息分享卡把它当截图看，想把 `weekly-training-plan.html` 发给微信得先打开再截图。现在
  **项目文件面板长按**任意文件弹 `分享到其他应用 / 打开 / 复制文件路径 / 删除`（目录则是 `展开·收起 / 复制目录路径`），
  **预览页右上角**多了「分享」。类型走 `uniformTypeDescriptor.getUniformDataTypeByFilenameExtension()` 查平台 UTD，
  查空或抛错才落静态表（png/jpeg/pdf/md/html/txt，其余 `general.file`）——类型报错面板会筛掉本该能收的 App
  （PNG 报成 `general.file` 就没有图库目标）。URI **必须**来自 `fileUri.getUriFromPath()`：手拼 `file://` 能构造成功，
  但 `show()` 会以 `IPC data is oversized` 拒绝。沙箱外的文件（用户授权的绑定目录）先复制进 `cacheDir` 再分享——
  那份授权属于本应用且会失效，直接递 URI 会变成「分享成功、对方打不开」。
  真机（手机 CMM-AL10，1320×2848）：面板显示正确的文件名、HTML 类型图标、大小，目标是
  华为分享 / WeLink / 微信 / QQ / QQ邮箱 / 备忘录 / 打印 / 另存为 / 复制 / 小艺帮记 / 添加至中转站。
  LocalUnit 47 → **55**（`FileShare` 8 条：扩展名解析、点号在目录名里、尾点、静态类型表、`nameOf`）。

- **设置页可以填 GitHub Token（`git push` 的凭据入口）**：`push` 早就实现了，但设备上没有 shell，token 无处可放。
  设置页新增 GitHub Token 字段（密码框），存 preferences 并**镜像到 `dsh-home/.git-token`**——`push` 唯一读的路径；
  **不进 env**（`node-bridge` 把子进程环境 dump 进 `node.log`），`bootstrap.cjs` 下次启动把它收到 **0600**
  （ArkTS 没有 chmod）。写入走临时文件 + rename，避免半截 token 被 `push` 读到。
  真机（手机 CMM-AL10）：填假 token → 保存 → `dsh-home/.git-token` 出现且内容一致；冷启后
  `bridge.log` 打出 `key: .git-token tightened to 0600 (was 644)`；清空后保存 → 文件被删除。

- **电脑端接收器可用了，并修掉两个「静默毁数据」的 bug**：`scripts/sync-peer.mjs` 原来只是测试对端，
  现在补成正式电脑端：**路径校验**（`..`、`.`、绝对路径、空段一律拒，与设备端 `resolveInside` 同规则）、
  **staging + 原子换入**、**不覆盖已有文件**（跳过并列出）、`watch` 子命令可预览清单、
  可被 `import` 而不产生副作用（测试可以驱动真实接收器）。
  **两个 bug 都是「报告成功但数据是错的」**，只有查 MD5 才会发现：
  ①`fileEnd` 里 `stream.end()` 是**异步**的，紧接着 `commit()` 就 `renameSync`——文件在被 flush 前
  就被搬走，**收到的每个文件都是 0 字节**（空文件 MD5 `d41d8cd9…`）；
  ②`currentRel`/`declared` 是**共享的处理函数状态**，在异步回调里读取，结果**三个文件全被记成最后一个的
  名字**，前面两个静默丢失。
  修法：`end()` 的回调里再校验磁盘大小、按文件捕获变量，`done` 帧等所有流关闭后才 `commit()`。
  **验证（本机回环，真实收发）**：3 个文件（含 200000 字节随机二进制）大小与 MD5 全部一致；
  错配对码 → `DENIED` 且**写入 0 个文件**；三条穿越路径（`../x`、`/etc/x`、`a/../../b`）→
  接收端 `REFUSED`、目标内外**都没有文件落地**。新增 `scripts/sync-peer.test.mjs` 8 条
  （分帧重组、坏帧不重同步、路径规则、真实接收器上的穿越防御），已并入 `scripts/test.sh unit`。

- **模型目录诊断进了「设置 → 诊断」，并直接显示在模型选择器下方**：`[boot-report] models:` 这行原来
  只在 `bridge.log` 里，用户没 shell 就看不到。现在 `NodeHost.bridgeReport()` 把它读出来，诊断页有
  `--- boot report ---` 段；同时设置页模型列表下方会以小号等宽字显示同一行，这样「列表是空的」
  旁边就有「为什么」。
  **真机验成（手机 CMM-AL10 / `com.qtepp.harmonygo`）**：诊断页读到的正是
  `[boot-report] models: deepseek-official=2, deepseek-account=0`——官方 provider 有 2 个模型、
  账号 provider 没有，这就是「为什么某些 provider 不出现在列表里」的答案。
  **同一轮修掉一个自己的 bug**：`bridge.log` 是**跨启动累积**的，我第一版按「最后 6 行」截取，
  结果诊断页里并排出现了两次启动的记录（03:41 与 03:46 各半套）。改为按 `tools(` 作为每轮起点
  切块、只取最后一块——旧失败才不会读成当前状态。

- **思考深度（reasoning effort）可选了**：`configOptions` 里一直有 `reasoning_effort`（`dsh-acp` 用
  `resolveModelInfo` 的 `defaultEffort` + `efforts` 生成，含「Provider default」一项），但客户端只
  读了 `model`，**这个通道被整个丢掉**——用户只能接受 provider 默认值。现在：`applyAcpConfig`
  一并接管 effort，输入框旁出现短标签按钮（`思考/低/中/高/最高`），点开是完整列表（带说明与「当前」），
  选中走 `session/set_config_option('reasoning_effort')`，**响应里的 configOptions 是权威列表**，
  照旧整份重建。模型不支持 reasoning 时后端不推这个选项 ⇒ 按钮**整个消失**（不留死控件）。
  协议词 `off/low/high` 不直接给人看（与 dsh-go 的 `effortLabel` 同因）。

- **逐 provider 的「为什么没模型」有答案了**：`dsh-acp` 的 per-provider `catch` **把错误对象扔了**
  （只留 `options: []`），随后 `groups.filter(group => group.options.length > 0)` 又把空组**整组删除**
  ——所以客户端收到的 `configOptions` 里，故障 provider **连空组都不存在**，不是「列出来但没模型」。
  纯客户端不可能知道原因。修法在运行时侧：`@ohos/dsh-boot-report` 新增 `describeProviders()`，在
  过滤器之前逐个 `llm.listModels(provider.id)`，输出
  `[boot-report] models: deepseek-official=0, deepseek-account=0` 或
  `id=failed(原因)`（单行、120 字符截断）。本地 runtime 实测已给出真实结论：**两个 provider 都是 0**。
  单测 20 → **25**（计数、保留原因、多行压平并截断、非 Error 拒绝、零 provider）。

- **模型不再硬编码：按 API Key 拉 `GET /models` 再选（并修掉一个不存在的默认 id）**。根因有两个：
  ①`AppConfig.MODEL` 写死 **`deepseek-v4-flash`**，而 dsh 的 provider 目录里只有 **`deepseek-flash`**
  （DeepSeek-V4.1-Flash，唯一 inputModalities 含 image 的）与 **`deepseek-v4-pro`**——SDK profile 的
  `initialize` 一直在送一个 provider 不认识的 id，设置页还把它显示成「当前模型」；
  ②设置页「模型」是**自由文本框**，没有校验、没有来源，谁也不知道账号实际能用什么。
  现在：新增 `common/ModelCatalog.ets`，用保存的 Key 请求 **`https://api.deepseek.com/models`**
  （与 dsh 自己 `new URL("/models", origin)` 同一端点），设置页显示「刷新列表」+ 真实清单（名称 /
  说明 / id / 「当前」），选中即写入；打开设置时若已有 Key 会自动拉一次；拉取失败**保留原有选择**
  （列表是用来帮人选的，不该变成新的锁死方式）。默认值改为 `deepseek-flash`，只在拉取成功前兜底。
  `modelsFromBody()` 是纯函数，4 条单测（名称回落 id、无 id 丢弃、重复去重、空/坏 body 返回空）。
  **边界**：列表来自账号，不是随包发布；ACP 的会话内选择器仍以 `configOptions` 为权威（两者一致）。
  **旧值会被改写**：`deepseek-v4-flash` 当过出厂默认，那段时间点过「保存」的设备 preferences 里都留着它；
  `AppConfig.load()` 现在用 `normalizeModelId()` 把它规范化并**回写一次**，所以老用户升级后第一次启动就换掉，
  `initialize` 不再送这个 id（`save()` 同样规范化，避免旧值被再写回去）。`normalizeModelId` 另有 2 条单测。
  真机实证（同一台手机）：临时构建把 preferences 写成 `deepseek-v4-flash`（模拟老用户）→ 装正式构建 →
  启动后 `dsh_settings` 变成 `deepseek-flash`；设置页选 `deepseek-v4-pro` → 保存 → preferences 变
  `deepseek-v4-pro`；再选回 flash → 保存 → 落盘为 `deepseek-flash`。

- **`push` 修两个真 bug（真 token 直连验成）**：①推**新分支**必须 `force: true`，工具此前没传，
  于是只能推远端已存在的分支；②`push` 一个「远端有、本地没有」的 ref，js-git 在联网前就抛
  `NotFoundError: Could not find <ref>`——读起来像网络故障，其实是本地没有该分支。现在先
  `listBranches` 预检，报 `GIT_NO_LOCAL_REF` 并列出本地分支名。真 token 直连验证：推探针分支
  → `ok:true`，GitHub API 侧确认分支存在，随后删除（`204`/`404`）。单测 47 → 49。

- **GitHub token 可在设置页填，`push` 能读到（真机验成）**：新增「GitHub Token（用于 git push）」输入框，
  存 preferences 并镜像到 `dsh-home/.git-token`。设备实证：输入 → 点「保存」→ `stat` 到
  `.git-token` 23 字节、内容与输入一致。`readToken()` 补 4 条单测（优先 `.git-token`、回落
  `.api-key`、空白文件继续找、都没有返回空）。**未验证**：真实 token 的 push 成功（手上是假 token）。
  **一处存疑必须写明**：`bootstrap.cjs` 打了 `git-token tightened to 0600 (was 644)`，但 `stat` 仍是
  **644**；同一段代码的 `.api-key` 是 600。`chmodSync` 可能对某些文件静默无效，故**不再宣称 0600**，
  记为待查（影响有限：沙箱按 uid 隔离）。
- **设置面板把「保存」挤出屏幕（真机发现）**：加了 token 字段后内容变长，`SheetSize.LARGE` 只给到
  约半屏，`保存` 落到面板下沿之外，且面板不滚动 ⇒ **按钮不可达**，不是「看不见」而已。改为
  `height: '92%'`。中间试过「滚动区 + 底部固定操作栏」，反而把滚动区压到约 190px，已回滚并在注释里
  写明，免得后人重犯。**UI 自动化三个坑**（详见 STATUS）：`ui layout` 默认只 dump 底层窗口（模态盖住
  时坐标全错，必须 `--all-windows`）；软键盘弹出时面板只有 1606 高且手势只改尺寸不滚动；只有
  `ui drag` 能可控滚动（`swipe` 滚不动、`dircfling` 会过头）。

- **`git` 的 `force` 与 `HEAD~1` 已真机验成（失败路径优先）**：`snapshot`（2.0 MB / 8.7s）→
  `clone` 一个不存在的仓库 `force=true`（传输失败）→ `status` 仍报 `clean (164 paths)`（快照没被动）→
  `clone force=true`（4.4 MB / 13.0s）→ `diff` 不传 `base`/`head` 得到 `4 paths changed in
  HEAD~1..HEAD`。设备 `repos/` 无 `.incoming` 残留、无 `.git/shallow`。

- **`git` 新增 `commit` 与 `push`（八个动作）**：此前只能读，模型改了 `repos/<slug>` 里的文件也存不进去。
  现在 `commit` 走 `statusMatrix` → `add`/`remove` → `commit`（删除要 `remove` 而不是 `add`，
  否则只提交索引里的旧状态）；`push` 走 `git.push` + `onAuth`/`onAuthFailure`。
  **两条安全口径**：①`commit` 只暂存**仓库内**路径，`guardPaths` 拒绝 `..`、绝对路径、`a/../../b`
  ——`write`/`edit` 能写到工作区任意地方，这是唯一栅栏；②token 只从 `<dsh-home>/.git-token`
  （或已有的 `.api-key`）读，**绝不进 env**——`node-bridge` 会把 env dump 进 `node.log`。
  无 token 时先报 `GIT_NO_TOKEN` 并说明该放哪个文件，而不是等 GitHub 回一个裸 403。
  实测（真实 clone + 真实 js-git，`--jitless`）：改文件 + 新增文件 → `commit` → 工作树 clean、
  日志 2 条；删文件 → `commit` → 同样 clean；三条越界路径全部 `GIT_BAD_PATH`；嵌套路径放行。
  单测 38 → **43**。

- **`git` 跟随设备的系统代理（不再假设能直连 GitHub）**：平板上确实能直连（`github.com` →
  `20.247.166.64`，92–182ms），但这不是保证——同一天就撞过两次超时。而 HarmonyOS 只把系统代理暴露
  给 ArkTS（`connection.getDefaultHttpProxy()`），Node 完全不知道它存在，`http.js` 也不认代理，于是
  「用户在设置里开了代理」对 `git` 毫无作用。现在：ArkTS 读系统代理 → `DSH_HTTPS_PROXY` 环境变量 →
  `proxyFromEnv()` → 自建 **`ProxyTunnelAgent`**（CONNECT 隧道 + 端到端 TLS）。**零依赖本机**：
  平板自己就能走代理，Mac 不进链路。实测（本地 CONNECT 代理，`--jitless`）：代理收到
  `CONNECT github.com:443` ×2、克隆成功 2.1MB；死代理与 407 都**立即报错而不是挂起**；
  直连（无代理）仍正常。`bridge.log` 新增一行 `git network: direct|proxy …`，演示时一眼可见。
  **三个踩过的坑**：①请求级 `createConnection` 会被 Node 静默忽略（钩子在 Agent 上），第一版
  「代理支持」因此**从未生效**，而直连恰好能通，测试于是「通过」了——假证据；②`createConnection`
  必须**同步**返回 socket，返回 Promise 会得到 `s.on is not a function`，异步建连只能放 `addRequest`；
  ③socket 尚未 attach 时 `request.destroy(error)` **不触发 error 事件**，请求永久挂起（三条代码就能复现），
  需先挂一个死 socket 再 destroy。`proxyFromEnv` 另有 5 条单测（含拒绝 socks、坏 URL 不抛）。

- **`force` 删了才克隆，一次超时就把唯一副本弄没了（真机发现，严重）**：第一版 `force` 是「先删、
  再 clone」。平板上一跑，GitHub 超时，仓库从 `repos/` 里**彻底消失**，随后的 `log`/`diff` 只能报
  「not cloned yet」。现改为**先克隆到同级临时目录 `.qtepp-<slug>.incoming`，成功后才删旧的再
  `rename`**：失败时旧副本原封不动。本地 `--jitless` 的对照实验（真实 GitHub + 一个不存在的仓库）：
  失败后旧副本仍在（1 commit），成功后换入全量历史（128 commits）且临时目录不残留。

- **`git` 工具：`diff` 在任何仓库上都失败（严重，已被上一轮的「修复」掩盖）**：
  `isomorphic-git` 的 `resolveRef` **不实现 ancestry 语法**——`HEAD~1`、`HEAD^` 在**128 个 commit
  的全量 clone** 上也抛 `NotFoundError`（本地 `--jitless` 实测）。上一轮把「`diff` 默认失败」误诊成
  depth-1 快照的问题，于是加了一条只认快照的守卫，还把「clone 全量历史」当成解决办法——两处都错。
  现在自己走父链（`resolveRev`），并逐步校验父提交确实在对象库里（shallow clone 的 commit 对象
  **记录**父 oid、但父不在库里）。实测：全量 clone 上 `HEAD` / `HEAD~1` / `HEAD~3` / `main` 全部可解析，
  `HEAD~1..HEAD` 给出 4 条真实改动路径；快照上立刻报 `GIT_NO_HISTORY` 并说明只有一个 commit。

- **`git` 工具加 `force`：设备上没有别的办法删仓库**：上一轮的文案让模型「删掉再重跑」，但工具表
  26 个里没有 `rm`、没有 `bash`、没有 shell——模型和用户都做不到。`clone`/`snapshot` 现在接受
  `force: true`，由建目录的人自己删。实测 snapshot（1 commit）→ `force` clone（**128 commits**）。

- **`git` 工具的三处拒绝文案（真机发现）**：设备上让模型自己调这个工具，它把三条错误**原样复述**给
  用户，于是文案的错变成我们对用户说错话。①`GIT_TOO_LARGE` 原来写「needs more than 50 MB」，模型
  读成「事先探测后拒绝」，对用户说「没有下载任何 pack 字节」——实测是真流式中途 abort（5MB 上限下
  在 6,299,474 字节断连，16.5s），现改为 `exceeded the N MB limit after X of transfer … aborted
  mid-stream and the partial tree was deleted`；②`pull` 让人「删了重 clone」而 `clone` 让人「用 pull」，
  对 depth-1 副本是死循环，现在两处各自说清该走哪条（刷新 snapshot / 要历史才 clone）；
  ③`diff` 默认 `HEAD~1` 在单 commit 副本上抛 `Could not find HEAD~1`，像仓库坏了，现在提前报
  `GIT_NO_HISTORY` 并指明显式传 `base`/`head`。三条文案抽成可测函数（`tooLargeMessage` /
  `existsMessage` / `shallowMessage`），单测 20 → 25。

- **验收日志独立成 `docs/STATUS.md`**：`AGENTS.md` §7 长出 37KB 的逐条验收记录后，整份文件
  超过了 agent 指令预算（65536 B），加载时尾部被截断——也就是说「Skill 路由」那一节读不到。
  把**证据日志**（哪台设备、哪次构建、验了什么、代价多大、踩了什么坑）原文搬到 `docs/STATUS.md`，
  §7 只留两张摘要表（现在跑通什么 / 卡在平台上的）+ 签名口径与已知边界等**规则**。
  `AGENTS.md` 66KB → 35KB，规则与历史各归其位；新增验收记录写 STATUS，摘要同步改 §7。

- **`git` 工具（纯 JS，真机闭环）**：`@ohos/dsh-tool-git` 用 isomorphic-git（pako 解析 packfile，
  **零 WASM**）把仓库经 HTTPS 落到 `repos/<slug>`，六个动作 `clone` / `snapshot` / `pull` / `log` /
  `diff` / `status`，之后交给 `glob` / `grep` / `read` 分析。工具表 25 → **26**。
  两条实测约束写进了代码：内存 ≈ 100MB + 11 × pack ⇒ `maxPackMb` 默认 50 且**中途 abort**；
  shallow 仓**不能 pull**（js-git 抛 `TypeError`）⇒ `snapshot` 标只读、`pull` 按名字拒绝。
  HTTP 客户端自己写（`node:https` 流式 + 字节计数），不用 `isomorphic-git/http/web`——后者经
  fetch 垫片会全量缓冲、且进度只报对象数。真机：`clone` 本仓库一次超时后重试成功。

- **`docs/API-AND-SEQUENCE.md`：接口清单 + 时序图**。此前**没有一份集中的 API 文档**，时序图只有
  `ARCHITECTURE.md` 里那段 ASCII 步骤（不可渲染）。本文补上：①能力域总览（9 个域，42 文件 / 15,447 行）；
  ②ACP 9 个方法与 SDK 5 个方法的签名表；③内部模块导出符号表（17 个模块）；④**6 张 mermaid 时序图**
  ——冷启动、一轮对话（含 `settlePersist` 的顺序理由）、审批、断线重连、LAN 直连、语音降级；
  ⑤文档缺口清单（含「`ARCHITECTURE.md` 的协议面已过时」这条）。

- **星闪与数据代理：从「说了没有」改成「真的试一次」**。设置 ›「互联」里多了两个按钮，
  点下去会真的调 API，把返回码原样打出来——因为 `canIUse` 回答的是「系统声明了这项能力」，
  和「这个应用能不能打开它」是两个问题，只有调一次才分得清。
  `probeNearLink()` 走 `@kit.NearLinkKit` 的 `dataTransfer.createPort/destroyPort`（不配对、不扫描）；
  `probeDataShare()` 走 `@kit.ArkData` 的 `dataShare.createDataProxyHandle()` 读自己的共享配置。
  两条都不写数据、不改设置。**`ACCESS_NEARLINK` 是 user_grant/normal**，所以这条通道对三方应用是开着的。

### 修复

- **生成的网页不再带「打印」按钮（2026-11-23 真机）**。模型生成的页面常常自带一个 `window.print()`
  打印按钮，嵌入式 Web 组件不会处理它，点了没反应；而预览页已经有「导出（整页长图 PNG / 单页 PDF）+ 分享」，
  这个入口本来就是多余的。处理：把「生成的网页不要自带打印按钮」写进 seed 的 `dsh-home/AGENTS.md`
  （模型每次会话都会读到），seed 逻辑同时改成幂等追加缺失条目；期间完整实现过的 `window.print` 桥接与
  `ohos.permission.PRINT` 一并撤掉，不留无用权限与死代码。

### 新增

- **用量统计**：每轮的「+N」token 增量现在累计成账本（`model/Usage.ets`，preferences 存
  `dsh_usage`，保留 60 天），设置页顶部显示「今天 +1.2k · 近 7 天 +8.4k」。
  账本**按天、跨会话**——手机上问「今天用了多少」从来不是问某一个会话。
  7 个单测覆盖：首次建行/同日累加、跨日排序、不改入参、delta≤0 只计轮次不计 token、
  只累加最近 N 行、日期补零、大数压缩。

- **载荷升级到 dsh 0.2.2-rc.3**（从 0.2.1-rc.4）。三处真机/本地踩到的坑，都写进了脚本与文档：
  1. **`tools.mode` 被官方删除**：0.2.2 的 schema 是 `z.never()`（"Mount a native or PTC tool
     executor instead"）。我们 bundle 里那行 `tools: {mode: native}` 直接让启动失败
     （`$.mode expected nullable but got native`）。已删掉，改由 base 默认的
     `tool-executor-native` 承担，`tool-executor-ptc` 保持禁用。
  2. **载荷从 225MB 涨到 353MB**：0.2.2 带进 LibreOffice 的 darwin-arm64（159MB）+ wasm（153MB）
     和 darwin 版 sherpa/sharp。这些在鸿蒙上永远跑不起来（原生预编译进不了签名域、jitless 无 WASM）。
     新增 `pruneForeignPlatformPackages()` 剪掉，**332MB → 载荷回到 240MB**。
  3. **剪枝差点剪断启动**：`dsh-subprocess-local` 会**静态 import** `@deepseek-ai/dsh-win32-process`，
     按名字剪掉后启动报「2 required plugins did not activate」。已把该包从剪枝名单移除，
     并在脚本注释里写死「只剪惰性加载/永不加载的包，改完必须跑启动冒烟」。
  验证：`--dump-config` 106 行、`tool-fs-search` 仍禁用 + `tool-fs-search-ohos` 仍挂载、
  本地起 runtime 读 boot-report 得到 **`tools(25)`**（含 `glob`/`grep` 纯 JS 实现，无 `bash`/`job_*`/`run_code`），
  启动冒烟**零警告**、插件单测 fs-search 38/38、ptc 22/22（含 `--jitless`）、credentials 8/8、
  ArkTS 40 文件 + LocalUnit 全绿、HAP 构建通过（352MB）。

- **核对官方 dsh 上游**（`39163dd3` = 0.2.2-rc.3，我们钉 0.2.1-rc.4）：**ACP 协议面未变**
  （9 方法 + `$/cancel_request`、5 种 `session/update`），客户端不需要改。官方 README 明确
  「只暴露标准 ACP v1 面」，并点名 cards/plans/titles/todos/terminal views 不在其中——
  这解释了为什么待办只能从 `tool_call` 反推。载荷比官方少 5 个工具包（agent-team/lsp/office/
  subagent-oar/worktree），但 schedule/jobs/terminal 其实都有，卡的是宿主服务。

- **重做 dsh-go 对齐矩阵（v1.1.0 基准）**：dsh-go 已从单工程长成 monorepo（`app/packages/runtime/sdk/services/market/site/tooling`，
  123 个页面、v1.1.0），旧矩阵过时。新文档 `docs/DSH-GO-PARITY-V2.md` 按九个域逐条对照，
  每条给 A/B/C 与证据，并列出 7 条硬边界。
- **勘误：语音输入不是不可做**。旧文写「SDK 不含 `@kit.CoreSpeechKit`」，实测
  `hms/ets/kits/@kit.CoreSpeechKit.d.ts` 存在，`speechRecognizer` + `textToSpeech` 编译通过；
  语音输入与朗读从 C 级改为 **A 级**。错因：只查了 `openharmony/ets/kits`，漏了 `hms/ets/kits`。

- **自动化任务（schedule）实测判定为不可行**：dsh 自带 `dsh-schedule` + `dsh-tool-schedule`，
  但插进 ohos profile 后 runtime 报 `pending (waiting for service: sessionController)`——它要的是
  `dsh-api-session-controller`（32 个 peer 依赖、含整套 HTTP API 网关）提供的服务。这不是写个
  插件能补的缺口，因此两行已回滚、载荷重打，parity 里该项从「B 级待做」改成「C 级不可行」。
  **这次是先本地起 runtime 看挂载结果，再决定装不装机**——省掉了一次 225MB 的无效装机。

- **本地单测覆盖纯函数模块**：`SecretMask`（遮挡/计数/不误伤 `sk-short` 这类词）、`Typography`
  （档位映射、半磅取整）、`TodoModel`（整表解析、未知状态丢弃、摘要与当前步）、`GoalModel`
  （create / pause / complete / edit、`get_goal` 不改状态）。这些模块的 bug 都是静默的——
  遮错一段、清单解析成空、目标忘了已暂停——所以放进装机前必跑的 LocalUnit。
  **写测试时抓到自己算错**：`scaled(12, 0.9)` 我先写了 10.5，实际 12×0.9=10.8 取半磅是 11。
- **单测补到轨迹分类与回撤路径**：`TimelineNode`（读/写/查/联网/子代理分类、`todo_write` 不算
  「改了你的文件」、未知状态标签留空）、`Rollback`（哪些工具算写、从 XML 式参数里取 `<path>`、
  相对路径按 cwd 解析、**拿不准的标记值宁可不快照**、读工具即便带 path 也不返回）。合计 27 个用例。

- **包名** `com.example.dshharmony` → `com.qtepp.taharness`（`com.example` 是保留域名，
  AGC 不收）。`vendor` 改为 `qtepp`。
- **发布构建脚本** `scripts/build-release.sh`：校验 profile 与 bundleName 一致 → 注入发布签名 →
  `--build-mode release` → `trap` 兜底还原。
- **文档**：README 补首次启动必做两步（填 Key、切 ACP 并重启）、单实例限制、发布签名不能
  `hdc` 直装等边界；新增 `CONTRIBUTING.md`、`SECURITY.md`、`CODE_OF_CONDUCT.md`、
  `THIRD-PARTY-NOTICES.md`、Issue 模板。

## [1.0.0] - 2026-10-31

首个版本：在鸿蒙设备上本地运行 DeepSeek Harness 的原生外壳。

### 包含

- 原生 ArkUI 客户端，覆盖手机 / 平板 / 2in1，840vp 断点切换单双栏
- 同进程内嵌 Node v24.2.0（NAPI `dlopen libnode.so` + `node::Start`），回环 TCP 桥
- 流式对话、工具轨迹（按功能分类、失败高亮）、产物面板与内嵌预览
- 回合回撤（并还原该轮写入的文件）、会话分支
- 项目隔离（每项目独立 workspace）、多模态图片输入
- API 密钥热更新、权限三档（沙箱与审批捆绑）
- 纯 JS 搜索套件（`glob`/`grep`，替代需要 spawn 的 stock 实现）
- 自定义 `ohos` profile：纯 JS 搜索、PTC 运行时、密钥热更新、时间上下文、能力自检

### 已知边界

- 无 token 级流式；无二进制工具面（`git`/`rg`/`bash`）
- `run_code` 仅支持 JavaScript，且当前默认未启用
- 设备端不做图片降采样，原尺寸上传由服务端投影
- 发布证书签名的 HAP 平台禁止 `hdc` 直装，只能经 AGC 分发

[Unreleased]: https://github.com/QtePP/harmony-go/compare/v1.0.0...HEAD
[1.0.0]: https://github.com/QtePP/harmony-go/releases/tag/v1.0.0
