# 当前状态快照（AGENTS.md §7 的详细版）

> 本文件是 `AGENTS.md` §7 的展开：逐域现状、未成项、签名口径与已知边界。
> 时间倒序的验收记录仍写 `docs/STATUS.md`；`AGENTS.md` §7 只留一行摘要与本文件链接。
> 由 2026-12-05 的 AGENTS.md 精简拆分而来（原文逐字保留），此后追加变更请同时更新两处关键词。

## 现状

**验收记录与踩坑日志搬到了 `docs/STATUS.md`**——那里按时间倒序逐条记「哪台设备、哪次构建、
验了什么、代价多大、犯了什么错」。本文件只管**口径**与**现在的结论**。新增验收记录写进
`docs/STATUS.md`，并在这里的摘要行补一句；两处同一 commit。

### 7.1 现在真机跑通的东西

| 域 | 状态 |
|---|---|
| 运行时 | 同进程 Node **v24.2.0** + dsh **0.2.2-rc.5** + `ohos` profile：**十四个自研插件**（含 `html`、`office`、`python`、`ontology`、`sys_*`、触发器引擎与 `findings-inject`），boot-report 实测 `tools(44)`（Python 关闭）/ **46**（开启） |
| 双 profile | SDK 5 方法（兼容路径）/ ACP 9 方法（首启引导推荐）；首启问一次，答案决定当次启动 |
| 对话体验 | 流式气泡 + 思考折叠 + 工具轨迹、插话队列、待办条 / 目标条、上下文小环、重新回答、完成摘要；**模型与思考深度在顶栏**（会话级设置，不占输入框）；输入行是 `[语音][输入框][上下文环][图片][发送]` —— 输入框里不再叠任何控件，长文本不会被按钮遮挡 |
| 记忆回执 | 新会话/硬约束变化时，回复下显示「本轮新带入 N 条记忆」；pinned 集合缩小时显示「本轮移除了硬约束」；点开显示谓词 / 值 / 来源 / 日期（读 `injections.jsonl`）。部分删除也发 removal notice（比较 fact id），2026-11-25/26 手机 CMM-AL10 截图验成 |
| 结论回流 | 每轮结束把结论写 `<dsh-home>/memory/findings/f-*.json` 并重算 `_summary.md`（ArkTS `FindingsLog`，形状对齐本机 `memory-flow.mjs`）；`@ohos/dsh-findings-inject` 在 `agent/pre-step` 把摘要注入下一轮（无结论不注入、同内容去重、每次记 `injections.jsonl`）；写端/读端 A/B 两档已验，C 档（真实对话自然触发）待验 |
| 跨应用读取 | **2026-12-11 P0**：文件选择器（`sys_file_pick`）/ 图库选择器（`sys_photo_pick`）/ Download·Documents 单层只读（`sys_userfile_list/read`）真机验成——用户选中的文件复制进 `<filesDir>/imports/`，再由 dsh `read`/`read_image` 读；系统权限弹窗 + 审计 jsonl；能读/读不到矩阵见 `docs/OS-INTEGRATION.md` §12 |
| 上下文洞察 | 点输入框右侧小环 → 原生面板（2026-11-26 v2）：占用 + **自动压缩阈值刻度**（`min(窗口×0.8, 窗口−预留输出−64k)`，1M 窗 / 预留 250k 时是 **727k（69%）**）、轮/步/工具/跨度、**最近 24 步趋势**（注入/压缩带点，可点选）、**六类组成**（系统/工具/用户/注入/助手/工具结果，按 `msg` 总量归一）、缓存命中、**事件**（注入 / 切模型 / 压缩 / 裁剪，只记生产者与 token 增减）、模型与工具耗时、最近 12 轮。`@ohos/dsh-context-ledger` 写 `<dsh-home>/context-ledger.jsonl` 的**三种行**（`v:1` 结算 / `k:"e"` 事件 / `k:"s"` 步），旧文件照常读。**每轮行可点开「每轮回执」**：用时/步数/工具/缓存 + 未缓存输入/输出/缓存读/写、本轮窗口柱、逐步 token 与工具 chip（点开展开参数/结果摘要），数据 = 账本（tokens/计时）+ 本机 `ChatMessage.trace`（工具名/参数/状态），**零新增账本行**；返回键 回执 → 面板 → 应用 三级。真机 CMM-AL10：v1（2026-11-23）会话累计 83.6k/1.0M、缓存 95%、force-stop 重进数据仍在、返回键关面板；v2 与回执见 `docs/STATUS.md` 2026-11-26 条 |
| 会话管理 | 列表 / 标题与内容搜索、置顶、归档、多选批量归档、未读标记、每轮用量账本、详情页、导出；**长按菜单三处统一**（会话 / 消息 / 文件行都是 `bindPopup` 自定义浮层，锚在被按元素上，危险项独立成区） |
| 文件与产物 | 预览（网页 / 图片 / 文本）、`@` 引用、图片存相册、分享卡、导出 Markdown；**长按文件 → 分享到其他应用**（系统 ShareKit，类型先查 UTD、查不到落静态表）；**HTML 产物可导出为整页长图 PNG 或单页 PDF 再分享**（`webPageSnapshot` + 整页绘制开关，真机验成）；**网页由 `html` 工具从内置 A2UI 组件库拼装**（components → create → fill → check，真机端到端验成；**项目默认主题存 `.dsh-html/presets.json`、图表可由 CSV/JSON 直接生成**）；**导出菜单多一项「导出长图（亮 + 暗）」**（强制 data-theme 各截一张整页长图，真机验成：1323×2451 两张，暗底 #14140f / 亮底 #f7f7f5）；**生成的网页不再自带「打印」按钮**（平台说明写进 seed 的 `AGENTS.md`，模型不再生成 `window.print()` 按钮；打印需求走预览页的导出）；**项目文件同步 + 会话同步**（manifest + 分片 + staging 原子落盘 + 配对码；TCP 经 `hdc fport` 与宿主机对端双向验成；**星闪（NearLink）双机端到端验成**：手机 → 平板 17B 文本 + 40000B 二进制完整落地，两端用例 4/4，见 `docs/PROJECT-SYNC.md` §4/§6 与 `docs/STATUS.md` 2026-11-23 条） |
| 本机 gate | 问候/身份/感谢/告别由 `LocalGate.ets` 精确匹配，`dispatchSend` 直接回本机消息并标 `本机规则`，不开 dsh session、不调用云端模型；任务型/带附件消息不拦截；LocalUnit 8 组（问候/身份/感谢/告别/帮助/时间日期/四则运算/不吞任务），真机验成（`1+1 = 2` + 本机规则标记） |
| Python（实验） | **spike**：内嵌 Pyodide 3.13 + numpy/pandas；`python_run` 可跑 pandas groupby、经 `files` 读工作区 CSV；Worker 超时重启；`pybot_reply` 按 thread 记忆；后台会冻结、无输出文件桥、无 CSP/禁网；**默认关闭**，Settings 开启后重启才挂载。详见 `docs/PYTHON.md` |
| Office | **生成/读取 `.docx` / `.xlsx`**（`office_write_docx` / `office_write_xlsx` / `office_read`，纯 JS ZIP+OOXML，零原生/零 WASM），**App 内原生只读预览**（解包 + ArkTS 解析 + ArkUI 渲染；docx 标题/段落/列表/表格/强调，xlsx 工作表/列字母/行号/数字右对齐/日期）；旧格式与 `.pptx` 明确不支持并引导分享到系统 Office/WPS；真机验收 2026-11-23（手机 CMM-AL10），详见 `docs/OFFICE.md` |
| 输入与外观 | 语音输入 / 朗读（**离线引擎真机验成**：识别引擎加载模型、朗读出声；`CreateEngineParams.online` 必须是 `1`=离线，写 `0` 会以 `1002200001` 失败）、六套主题色、外观三档、对话字号四档 |
| 沙箱与审批 | 四层沙箱 + 权限三档（只读 / 平衡 / 宽松），三档均真机闭环 |
| 隐私加固（2026-11-28） | **模型读围栏**（`host/read-fence.mjs` + 装配期注入 `dsh-tool-fs`，`DSH_READ_DENY` 覆盖 dsh-home/patches/缓存/共享图/`resources/`）；git push 不再回落 `.api-key`；清空密钥写 `key_cleared` 墓碑、空 key 时客户端拒发；审批 120s 无回答自动拒绝（A3/A4：弹窗显示工具名/关键参数、按会话 FIFO 排队）；同步接收端单会话闸门、未握手不写 staging、提交事务化、会话延迟到文件提交、配对码 8 位；**插件写入统一按会话档位判 read-only**（office/html/git），图片被拒不丢消息（留「未发送」痕迹），解绑目录撤销失败不再假装成功。**2026-11-28 平板 MLR-AL00 真机验证 A2/A1/K2/S1/S2/S5/S6 通过、S3/S4 无双机未验**（另发现 K7 失败页无设置入口），详见 `docs/STATUS.md` 2026-11-28 条与 `docs/PRIVACY-STATE-MACHINES.md` §14 |
| OS 入口（2026-11-28） | **桌面 2×2 服务卡片**（Form Kit：静态卡片 + `dsh-home/widget/state.json` 快照 + `formProvider.updateForm` 按状态推送，真机验成：内容可见、回合后刷新、长回合显示「正在跑」）；**意图框架 `HarmonyGoQuickAsk`** 已声明并进包（`insight_intent.json` 单数文件名 + module.json5 `ohos.insight.intent` + `QuickAskExecutor` → 输入框预填不自动发送），但本机无意图调试入口/白名单，真机触发 **BLOCKED**；等价 want 预填已用 `aa start --ps quickAskText` 验成。详见 `docs/OS-INTEGRATION.md` §9、`docs/STATUS.md` 2026-11-28 条 |
| 联网与仓库 | `web_search` 走服务端 Messages 搜索；`git` 纯 JS clone/snapshot/pull/log/diff/status/**commit**/**push**（父链自解析、`force` 重置、传输中途限流、跟随设备系统代理），真机端到端走过超时重试；`push` 的 token 在设置页填，写 `dsh-home/.git-token`（**不进 env**；0600 收紧未证实，见 STATUS） |
| 稳定性 | 断线重连 120s 退避实测夺回客户端槽位；崩溃即终态（`node::Start` 每进程一次） |
| 存储 | 设置 → 存储：安装包 / 应用数据（含缓存）/ 缓存 + 明细（payload、sessions、workspaces、cache）；2026-11-25 手机 CMM-AL10 最终版截图复核：安装包 390.3MB + 应用数据 1.72GB = **2.10GB**（2026-11-28 载荷剪枝后安装包与解包体积均下降，**尚未真机复测**，见 `docs/STATUS.md`）；解包成功后删除沙箱 `payload.zip`（**−229MB**，老副本在下次启动幂等清理）；「清理缓存」「重建载荷」入口就位 |
| 品牌 | 闪电标记的横杠是**平行四边形**（斜边与闪电肩线同角，`logo.svg` / `bolt.svg`）；四张位图图标由 `scripts/make-mark-icons.py` 从同一份几何生成，改标记必须重跑（2026-11-23 前它们一直是旧胶囊版，见 STATUS） |

### 7.2 没成 / 卡在平台上的

- **系统通知不出卡片**：hilog 给的是 `invalid creatorUserId: 100`（当前用户 101），公开 API 没有
  这个字段可覆盖——设备的用户态问题。换单用户设备、并补 `notificationSlotType` 再验。
- **自动化任务（schedule）不可行**：缺宿主 `session-controller` 服务（32 个 peer 依赖，含整套
  HTTP 面），不是补个插件能补的。
- **ACP 无 steering**：跑动中不能插话，只能排队或 `cancel`（§4.2）。
- **端侧 OWL 推理不可行**：OWL 2 DL 要 Java（HermiT/ELK）或 WASM（Konclude），设备无 JVM、禁 fork、`--jitless` 无 WebAssembly；本体只导出 Turtle，不做推理。
- **本体无静态加密**：`node:sqlite` 没有 SQLCipher，只有应用沙箱 + 0600 文件；要加密只能改 ArkTS `relationalStore`（Node 侧要过桥）。
- **首次运行的 `.credentials.yaml` 是 644**：只能在 Node 起来后收紧，靠下一次启动修好。
  其余已知边界见本节末「已知边界」。

签名口径（开源卫生）：

- 仓库内 `build-profile.json5` 的 `signingConfigs` 为空；真实签名在本地
  `build-profile.signing.json5`（gitignored）。
- `scripts/deploy.sh` 自动处理：检出备份或 `devecocli signature generate` → 构建 → 结束时
  还原无签名版本（trap 兜底；新生成的材料自动存回备份）。
- 调试 Profile 用带 ACL 的试用版 `~/key_taharness/taharnessDebug.p7b`（本地
  `build-profile.signing.json5` 指向它，2026-10-31 起）：老自动签名 Profile 的 `acls`
  为空，而 module.json5 自 03a252d 起声明 `FILE_ACCESS_PERSIST`，空 ACL 的包装不上；
  试用 Profile 与老 .p12 同证书（指纹一致，hvigor 签名链不变）、含该 ACL、绑手机/平板 UDID。
  **2026-11-16 更新**：这条老坑在当前 CLI 上**已不成立**——新手机（SGT-AL10）不在旧 profile 的
  3 个 UDID 里，装机报 `code:9568423 device is unauthorized`；跑 `devecocli signature generate --force`
  后自动生成的新 profile **含 4 个 UDID 且带 `FILE_ACCESS_PERSIST` ACL**（CLI 自己打印
  「You are applying for restricted ACL permissions: FILE_ACCESS_PERSIST」），装上了。
  **所以换新设备时不必再手工找 AGC 加 UDID，先跑这条命令。**
  注意它会把签名内联写进受版本控制的 `build-profile.json5`——装完必须 `git checkout build-profile.json5`。
- 发布签名走 `scripts/build-release.sh`（三步，签名在 hvigor 之外）：`--build-mode release
  --assemble-type assembleApp` 一次构建出未签名 HAP 与 .app → DevEco SDK 的
  `hap-sign-tool sign-app` 以明文密码给 HAP 本地签名（签名链自检用，见下）→ `hap-sign-tool
  sign-app -inForm zip` 给 .app **容器整体**签名（= hvigor SignApp 任务的 CLI 等价），
  `verify-app` 对独立 HAP 与 .app 容器各校验一次。绕开 hvigor SignHap/SignApp 的原因：
  它们只收 DevEco 加密密码（≥32 字符 `000000...` 密文），明文报 `00303116`。材料八字段
  （含明文密码）在 `build-profile.release.json5`（gitignored）。
- **AGC 提交（含测试轨道）只收 App Pack（.app），文件选择器过滤 .hap；且校验的是 .app
  容器签名**——2026-10-31 实测：容器未签名的 .app 被测试轨道 991「非法软件包/未检测」
  拒收，与包内 HAP 是否签名无关。**包内 HAP 本来就该是未签名的**（hvigor PackageApp
  源码实证：所有 `getModuleTargetOutputFileName` 调用都传 signed=false；SignApp 只签
  容器；AGC 分发时再拆包重签——官方 FAQ「其中的HAP包没有签名」说的就是这个设计）。
  上传 `build/outputs/default/<工程目录名>-default-signed.app`（容器已签名；前缀取本地工程目录名，见 `scripts/build-release.sh` 的 glob）。
- **发布 Profile 签的 HAP 平台禁止 hdc 直装**（2026-10-31 真机实测：`code:9568322
  signature verification failed due to not trusted app source`；官方 FAQ「手动签名失败的
  常见问题」场景六——发布证书签名的应用不能通过 hdc 安装运行）。发布包只走 AGC 分发；
  真机装机一律走 `scripts/deploy.sh` 调试签名路径；独立签名 HAP 仅作签名链自检保留。
- 手动命令行构建的合并/还原配方见 `docs/BUILD.md`。

已知边界（诚实清单）：无 token 级流式；无二进制工具（`rg`/`bash` 仍无，`git` 已由纯 JS 插件替代）；密钥若随 rawfile 分发
仅适合自用/内测（优先级：设置页 > `secrets.json`）；**设备端不做图片降采样**——请求图按原尺寸上传
（`sharp` 桩只能直通），由服务端投影到视觉网格，仅影响上传体积，不影响模型看到的内容。

**密钥不得走 env**：`@fellow99/node-bridge` 在启动时把子进程环境 dump 进 `node.log`
（`[node_bridge] env DEEPSEEK_API_KEY=…`）。因此 `NodeHost` 把 key 写成 `dsh-home/.api-key`（0600），
通过 `DSH_KEY_FILE` 传路径，由 `bootstrap.cjs` 在桥打完日志之后赋给 `process.env.DEEPSEEK_API_KEY`。
新增任何敏感变量时沿用这个模式，别直接放进 `env`。

