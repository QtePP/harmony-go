# 鸿 · 已定的决定

> append-only。每条：决定 / 为什么 / 什么时候该重新考虑。

## 2026-11-29

**D-001 · 用 `.hong/` 五文件（identity/next/today/decisions/capabilities），不复用大肥鱼的 `fish_*` 工具**
- 为什么：`fish_*` 绑定 `DAFISH_BRAIN` 环境变量（Host 级全局），没法按会话切换；强行复用会污染大肥鱼的脑。
- 重新考虑：如果 DSH 支持 per-session env，或 fish 工具支持 `--root` 参数。

**D-002 · 鸿的第一性原理是「端侧独有」**
- 为什么：HarmonyGo 把 dsh 搬上鸿蒙这件事**已经做完了**（载荷/Bridge/Host 层全通）。剩下唯一值得做的事是「让 dsh 用上鸿蒙独有的能力」，否则鸿只是大肥鱼的一个远程副本。
- 判据：**「这件事在电脑上也能做吗？」** 能 → 不是我的活。
- 重新考虑：如果 HarmonyGo 的产品方向变成「纯客户端」，那这条作废。

**D-003 · 第一次醒来不写代码，先填 capabilities.md**
- 为什么：在没找到「端侧独有」之前写代码，会写出一个在电脑上也能跑的东西——那违背 D-002。
- 重新考虑：如果 capabilities.md 填完发现清单很短，那就直接进入实施。

**D-004 · 卡片交互用 `FormLink`（声明式），不用 `postCardAction`（命令式）**
- 为什么：`entry/src/main/resources/base/profile/form_config.json` 是 `isDynamic: false` = **静态卡片**；
  SDK `ets/component/form_link.d.ts` 明写「This component can be used only in static widgets」，
  `postCardAction`（`common.d.ts:1462`）是动态卡片路径。选错不会报错，只会在真机上点不动——所以先读配置再选 API。
- 顺带：`router` 动作**必须**给全 `bundleName`/`moduleName`/`abilityName` 三元组，系统不推断。
- 重新考虑：如果以后卡片要动态刷新（`isDynamic: true`，需要 ArkTS 动态卡片 + `updateEnabled`），
  那交互层可能要改回 `postCardAction`；届时重看文档，别凭记忆。

**D-005 · 不记假曝光；把「点击/曝光」重写成「打开占比 + 每次刷新打开率」两个指标**
- 背景：`docs/PERSONAL-AGENT.md:454` 的指标是「桌面卡片曝光→打开」。2026-11-29 16:02 的引导指出：
  我 15:06 只补了「点击」，`form_config.json` 是 `updateEnabled:false` + `updateDuration:0`，
  曝光侧一行都没记 → **分母恒为 0，比率算不出来**。
- 为什么不能真记曝光：`@ohos.app.form.FormExtensionAbility.d.ts:114` 的 `onChangeFormVisibility` 原文——
  「This API is valid only for system applications when `formVisibleNotify` is set to **true**」。
  本 App 是 debug 签名的第三方应用，**不是系统应用**，这个回调不会来。
  把卡片改成动态卡片 (`isDynamic:true`) 也拿不到曝光，只会让进程常驻、耗电——
  和「每 Agent 日轮次 ↓」的端侧经济性约束反向。
- 决定：不把「刷新次数」偷换成「曝光」，也不为了有分母去改架构。改成两条，**语义分开、谁也不冒充谁**：
  1. **卡片打开占比** = `open(widget)` ÷ 全部 `open` —— 分母是用户每次打开 App，完全可数、可信。
  2. **每次刷新打开率（上界）** = `open(widget)` ÷ `push` —— `push` = 「内容变化且送达了在册 form」，
     因为 `forms.json` 会残留已下桌的 id，它只能当**上界**，不能判卡片有效性。
- 附带修掉两个会让分母失真的坑（都有真机数据）：
  - **同内容重复推送**：`publish()` 原来一次冷启推 2 次（16:05/16:07 台账各 2 行 push）→ 加同内容去重，现在冷启 0 行、内容变化 1 行。
  - **残留 form id**：`updateForm` 对已下桌的 id 也返回成功 → `forms` 字段只作参考，不能当「卡片在场」的证据。
- 重新考虑：如果 HarmonyOS 之后对第三方开放可见性回调，或产品改用**动态卡片 + 常驻进程**（明确接受耗电），
  就把「曝光」拿回来，把指标 1 换回「点击/曝光」，并删掉「打开占比」这个替代口径。

**D-006 · 不改别人正在改的文件；也不把自己未提交的改动当成「已交付」**
- 并发事实：16:20 发现 `.hong/` 已被陈景翀 commit，且 `entry/src/main/ets/host/NodeHost.ets` 有别人未提交的编辑。
- 规矩：我**不碰** `NodeHost.ets` / `LIFE.md` / `scripts/hong-*.mjs` 这条线（它有主人）；
  我的改动只落在 `form/WidgetCard.ets`、`entryability/EntryAbility.ets`、`common/WidgetState.ets`、`scripts/card-metrics.sh`。
- 从我这里 build 出来的 HAP 会**连带编入工作区里别人的改动**——所以「装上去」≠「我提交的」，
  每次 deploy 的结论都必须在 `today.md` 里写清当时工作区还有什么不是我改的。

**D-007 · 打开来源分五桶；判别不了的落 `icon`，不为没有证据的入口造桶（2026-11-29 21:05）**
- 背景：D-005 的指标 1 是 `open(widget) / 全部 open`。但 `source` 只有 `widget` 与 `other`，`other` 混了
  点图标 / 通知 / 分享 / 快捷方式 / `aa start` → 分母说不清，「卡片是不是带来了本来不会发生的打开」答不了。
- 决定：按 want 的**可判定证据**互斥分桶，一次打开只落一行，顺序从最具体到最不具体：
  `widget`（卡片 FormLink 戳）→ `quickask`（`quickAskText`）→ `shortcut`（`shortcutId`）→
  `share`（action `ohos.want.action.sendData` 或带 uri —— 就是 module.json5 里分享 skill 声明的判据）→ `icon`（其余）。
- `icon` 的语义要写死在注释里：**点图标 + 点通知 + 一切 want 判不出来的来源**。
  不为了让报表好看把通知单列一桶——通知没带 wantAgent，点它和点图标在 want 上**无法区分**，单列等于造假。
- 旧台账的 `source=other` 保留、不重写：那是上一版口径的证据；改台账 = 毁证据。
- 重新考虑：给 `Notify.publish` 加 wantAgent（带 `from:'notification'`）后，通知点击可与图标区分，届时加第六桶
  `notification`（已写进 `capabilities.md` §3.3 候选，验证有个前置条件：要能在后台起一轮并在通知里看到结果）。

**D-008 · 卡片点击闭环的「可复跑证据链」，以及同屏多会话的占屏规矩（2026-11-30 00:12）**
- 背景：派单要求「桌面上点卡片 → 打开 App 对应页面」要有真机证据。只看 `#FOREGROUND` 只证明「App 到前台」，
  证不了「打开的是对应页面（卡片那句话进了输入框）」——那一段原来只能靠截图。
- 决定：把闭环拆成**三段可判据**，每段一条命令：
  1. `Ability opened source=widget`（want 来源戳到了，证明是这条路）
  2. `Ability onForeground`（App 真的到前台）
  3. `QuickAskInbox: delivered to page, len=N`（卡片上的建议进了输入框；N 与截图对账）
  + 反例两条（`aa start` 无参 → `icon`；`--ps quickAskText` → `quickask` + `delivered`）。
  为此在 `QuickAskInbox.deliver()` 加一行 hilog：**只记长度不记文本**（预填文本是用户内容，不进日志）。
- 口径边界：**负一屏「卡片」区 ≠ 桌面页**。同一个 form 可以在两处渲染，但「桌面那张卡」当前不在 8 页里，
  重装会移除；谁要写「桌面卡片已验」，必须先把它加回桌面再点，别拿负一屏的结果冒充。
- 占屏规矩（同屏多会话）：这台平板今天同时被 `contact-pick` / 疑似 `e2e` 占用。`deploy.sh` 会**强杀并重启 App**，
  `uitest uiInput click|swipe|longClick` 会**抢前台**——两者动手前先在 DSH 里发一句「我要用屏，X 分钟」，
  deploy 必须等对方「做完了」。12:01 我就是没问，把人家的联系人对话框切掉了。
- 重新考虑：若以后有 `formProvider.requestPublishForm` 之类可编程加卡路径，或桌面卡不再随重装消失，
  这条的「桌面 vs 负一屏」边界就可以删掉，直接验桌面那张。

**D-009 · 卡片指标的「页面 = 脚本」是同一条口径，页面不另算一套（2026-11-30 10:15）**
- 背景：D-005 定下两个比率后，数字只有我能读（`hdc` + 脚本）。产品要用户自己能看见，但若页面自己再算一套，
  就会出现两套账——D-005 刚把「假曝光」挡掉，不能反手被「页面另一套算法」污染。
- 决定：`WidgetState.metricsSummary()` 只读同一份 `card-metrics.jsonl`（不写盘）；`metricsLines()` 输出与
  `scripts/card-metrics.sh` **逐行同文案**；`Index.refreshDiagnostics()` 只把这几行拼进诊断文本，不解析 jsonl、不算比率。
- 为什么不是「页面显示脚本输出」：端侧页面跑不了 shell；同口径只能靠 **同一定义 + 同一台账 + 对账命令** 保证。
- 验收口径（可复跑）：同刻页面 6 行 == `bash scripts/card-metrics.sh <serial>`；
  反例 = 台账 +1 行事件（`aa start`），页面必须 +1 且只 +1（否则说明页面读的是常量/缓存）。
- 重新考虑：若要图表/趋势/按周，就升级成「全量 + 近 7 天」两套口径——**脚本先行、页面跟随**，不反过来。

**D-010 · 卡片指标加「近 7 天」窗口：两套口径并存，不足 7 天不算 PASS（2026-11-30 21:20）**
- 背景：产品指标是「卡片**周**打开率」（`docs/PERSONAL-AGENT.md:452-458`），但页面和脚本只算全量；
  全量混着测试期点击，只会单调变大，回答不了「这周卡片带来多少本来不会发生的打开」。
- 决定：同一份 `card-metrics.jsonl`、同一判据（`now - 7 * 86400_000`）派生**两套**数字——全量（旧）+ 近 7 天（新）。
  脚本人读 +2 行、`--json` 只追加 `window_*` 字段（旧字段不动）；页面 `metricsLines()` 同文案 +2 行，不另算一套（D-009）。
- 为什么允许两套：它们不是同一件事的两个算法，是**同一台账的两个时间窗**；全量留作历史，周窗口回答「这周」。
- 验收口径（写死）：①`test.sh arkts` 0 error；②`deploy` Smoke PASS；③页面 8 行 == CLI 同刻逐行；
  ④**反例**：最早台账行早于 7 天前 → 窗口数必须 < 全量并指出排除条数；
  **台账不足 7 天 → 只能写「口径已接、窗口未被真数据区分」，不许写 PASS**（本轮就是这一档）。
- 重新考虑：台账跨过 7 天（约 12-06 之后）且窗口数 < 全量时，把 ②③④ 补成 PASS；若产品改口径（如按月），只改阈值与标签，不动数据。

**D-011 · auto-capture 扩面的边界：只扩「无歧义第一人称」，不硬抽模糊句式（2026-12-01 12:2x）**
- 背景：11:20 底座调研证明 fact 长不起来不是入口没接，是**抽得窄**——14 条正则只覆盖 12/23 谓词，`communication_style`（pinned）在真实原话「我叫陈景翀，回答简短一点」里被丢掉；`vocab.js` 的 synonyms 没接进抽取。
- 决定：本轮只做**pinned 谓词 + 明确句式**的扩面（`communication_style` / `nickname` / `timezone` / `avoids` / `likes` / `dislikes` / `note`，`language` 扩「换成中文回答我」）。
  **不接 synonyms 自动生成正则**（那是把「说法的多样性」交给机器猜，容易造出错误候选）；**不硬抽**模糊句（「晚上不吃主食」「一般十点睡」）。
- 为什么保守：文件原哲学是「宁可漏一条候选，不可造错一条候选」——错误候选会被用户忽略（硬删、无痕），一次就伤信任；漏了的代价只是用户说一句 remember。
- 验收口径（可复跑）：`node --test test/*.test.mjs` → 57/57；`bash scripts/test.sh unit` → 15/15（dsh-ontology 57）。**真机三档（抽到/被忽略/被接受）未验，不许写成已完成**。
- 重新考虑：若真机上「候选被忽略率」很低（<10%），再考虑接 synonyms / 放宽句式；若很高，先收紧而不是继续扩。
- 本轮不做入库：按既有纪律「真机验收 PASS 后才 commit」，改动留在工作区（2 文件可回滚）。

**D-012 · 日程标题不上桌面卡片：选最保守的「只给计数」，脱敏标题/开关待拍板（2026-12-01 21:05）**
- 背景：`NodeHost` 写 `DEVICE-STATE.md` 的 `N 个，最近：<标题>（HH:MM）`，卡片（`WidgetCard.calendarLabel`）原样渲染。
  桌面/负一屏**旁人可见**，日程标题（「去医院复查」「和张总谈裁员」）不需要任何权限就能被看到 → 违反 R4。
- 决定：裁在**卡片读取点** `WidgetState.readTodayEventsLabel`（这是 `calendarLabel` 的唯一 producer），
  新建纯函数 `CardRedact.calendarCardLabel`：`N 个…` → `今天 N 个`；`无`/空/第三态 → `''`；**未知形状 → `''`（失败关闭）**。
  原实现对**任何**形状都 `今天 ${body}` 回显——那才是漏洞本体（未来换个写手、写进去自由文本就直接上桌面）。
- 为什么选「只给计数」而不选脱敏标题：首字+长度仍泄漏（「去…(4字)」），且 `RESTRICTED-VIEW.md` §5.1/R4 要求
  「只给派生值、不给长句原文」；选项 3（开关）要加 UI + 持久化，是产品决策不是隐私修复。
- 为什么不改 `NodeHost` / `DEVICE-STATE.md`：App 内回答「今天有什么事」要用原文；只有卡片这一路是「旁人可见」场景。
  所以裁在读取点 = 边界在代码里，不在自觉里。
- 验收口径（可复跑）：`test.sh arkts` ✓；`test.sh local` ✓ 且覆盖报告证明 `CardRedact` 100% / 调用 7 次；
  **红证**：改回 fail-open → 4 断言失败；**真机** `uitest dumpLayout` grep 标题 0 命中 —— 本轮**未验**（设备离线），不许写 PASS。
- 重新考虑：陈景翀若要「几点」或脱敏标题，改 `calendarCardLabel` 输出一处 + 用例即可（回滚点就是这一个函数）；
  若他要求卡面恢复原文，则必须在 `docs/RESTRICTED-VIEW.md` 里显式把日历行列为高敏例外并写理由。

**D-013 · 通知点击自成一桶：wantAgent 携带 `from='notification'`，分类器抽成纯模块（2026-12-02 21:3x）**
- 背景：`Notify.publish` 的 `NotificationRequest` 没有 `wantAgent` → 点通知拿到的 want 与点图标一模一样，两者都落 `icon`；
  「全部打开」分母里混着通知点击，卡片打开占比说不清（`capabilities.md` §3.3「PASS 但不完整」第 ① 条、D-007 已知边界）。
- 决定：① `Notify.publish` 加 `wantAgent`（`START_ABILITY`、`requestCode = NOTIFY_ID`、`UPDATE_PRESENT_FLAG`），
  唯一作用是给 want 打 `params.from='notification'`；**建不出来不阻塞通知**（返回 null，点击退回旧的 `icon` 行为）。
  ② 分类逻辑从 `EntryAbility` 搬到 `common/LaunchSource.ets` 纯函数（6 桶，`notification` 在 `widget` 之后、未知形状落 `icon`），
  `EntryAbility.openSource` 只转发。③ **不改写旧台账**（37 行 `source=other` 保留原样）。
- 为什么抽纯函数：分类原来只能靠真机解锁后点一次才能验；抽出来后 `test.sh local` 覆盖全部分支（`classifyLaunchSource` 调用 16 次），
  设备验收从「六种点法」缩成「正例 1 + 反例 2」。
- 验收口径（可复跑）：`bash scripts/test.sh arkts` ✓ `88 个文件`；`bash scripts/test.sh local` ✓；**红证**（删 `notification` 分支 → 恰好 2 断言失败，改回恢复）。
  **真机未验**（设备 `[Empty]`），不许写 PASS；做不出通知前置就只写「wantAgent 已接、真机未验」。
- 重新考虑：若真机上点通知的 want 不带参（系统覆盖 want），先看 hilog `Ability opened source=…` 与 `aa dump`；
  `source=icon` 是安全的旧行为，不需要回滚。若产品不再要「按来源」这个数，删 `LAUNCH_SOURCES` 一桶即可（其余桶合并不需要动数据）。

**D-014 · 通知桶真机 PASS（2026-12-03 18:10）· 顺带定性一个阻塞云端的产品 bug（不修）**
- 背景：12-02 21:06 落的 `c0ac749`（`Notify.publish` 挂 wantAgent + `LaunchSource` 纯分类器）只有离线证据；
  本轮设备回来，定时指令要求「发通知、点通知、看台账」，不许只看单测。
- 结论：**PASS**。点通知 → 台账 `{"event":"open","source":"notification"}` + hilog `Ability opened source=notification`；
  `aa start` 三次同轮落 `icon`（对照）。证据 `.hong/evidence/notification-bucket-20261203/`。
- **可复现的时序（决定方法，不是运气）**：`Notify.publish` 只看前台——App 在前台时失败/完成**不弹**。
  后台化太早（发送后 0.5s）会把这次提交吞掉（轮次根本没起来）；太晚（1.5s）会错过 0.9s 的失败窗口。
  可行做法 = 前台发送 → 轮询台账等 `status=running` → 立刻 Home。实测窗口 0.9–1.3s。
- 附带发现（**不修，超出「只读 + 设备操作」边界**）：设备上云端轮次全失败，
  `Invalid 'tools[0].name'`（要求 `^[a-zA-Z0-9_-]+$`）；boot 清单第 1 个工具是 `calendar.today`（带点）。
  这是 12-02 18:20 离线注册、从未真机验过的工具。**「本机规则」兜底回复让 App 看起来能聊，实际一轮云端也没跑成**——
  这类「看着能用其实没通」正是真机验收要抓的。修法：工具名去点 or 注册时映射；改代码 + 重新部署，下一班/陈景翀排期。
- 重新考虑：若下一班把工具名修好并重新部署，补验 `turnFinished`（成功轮次）也弹通知；本桶不受影响。

**D-015 · 行为观测的「留迟补洞」：node 只做补写，不假装常驻（2026-12-09 02:5x）**
- 背景：`BASE-SIGNALS` 12-07/12-08 证明采样节拍由 advisory turn 驱动；01:5x 受控实验证明「App 切后台 → turn 停 → 采样停」。
  但 ArkTS `SceneCollector` 在后台仍写 `behavior/events.jsonl`（WorkScheduler 约 2h 一条），旧 `sampleScene()` 只取最后一行 →
  **后台小时的快照在回到前台时被跳过**。这不是「采不到」，是「采到了没用上」（设备真实数据里 12-06/12-07 共 6 个这样的小时桶）。
- 决定：不把采样挪进 node 定时器（11-28 已实测「后台进程被挂起、定时器不走」，`docs/STATUS.md:193`），改为
  **ArkTS 负责常驻采集（现状已成立）→ node 在每次 pre-step 懒消费并补写缺失小时桶**：
  `sceneBacklog()` 有界（尾部 256 KB / 24h / ≤48 条）、当前小时仍由 `sampleScene` 单写者、同 kind 同小时去重仍归观察器；
  诊断落 `behavior/last-backlog.json`（「没缺口」与「补洞坏了」分得开）。
- 为什么只补 `scene_state` 不补 `calendar_day_count`：日历计数的源头是 `DEVICE-STATE.md`（NodeHost 写），后台不更新，
  没有可回填的原始流；要补得先让 ArkTS 后台也写日历计数（未做，另案）。
- 验收口径：离线 13 条单测 + 官方门 155；**真机判据**：部署后出现真洞时，`events.jsonl` 末尾多出 ts 早于写入时刻的行、
  该桶此前无行、下一拍不再新增；健康时（0 缺口）必须是 no-op（`写入 0 / 跳过 N`）。
- 重新考虑：若真机观测到「回填行破坏 last 行语义」的消费者（现在只有 `recentObservations` 按 kind+桶去重，不依赖顺序），
  再给补写行加标记或分文件；若 WorkScheduler 能提到 ≤1h 粒度，窗口/上限可下调。
