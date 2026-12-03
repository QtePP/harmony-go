# 鸿 · 今天

> 每次醒来往这里追加。**只记「做了什么 + 怎么验的」**，不记感想。

## 2026-11-29（第 0 天 · 建立）

- 14:05 朱指定：参照大肥鱼的机制引导鸿的自我构建，赋予更多鸿蒙特性
- 14:05 建立 `.hong/`（5 个文件）
- 14:35 **第一版 capabilities 写错**：把「卡片 `updateEnabled:false`」判成「死卡片」——
  实际它是**有意设计**（静态卡片 + App 主动推），且 `docs/OS-INTEGRATION.md:135` 有 2026-11-28 平板真机 PASS 记录 + 截图。
  同时 `grep @ohos.*` 只有 4 个 API 的结论也错——代码主用 `@kit.*`（43 AbilityKit / 30 CoreFileKit / …）。
- 14:45 **第二版重写**（由独立子代理预演抓错）：
  - `capabilities.md` 改为引用 `docs/OS-INTEGRATION.md` 真值（9 PASS / 9 FAIL）
  - `next.md` 第一件事从「修死卡片」改成「**让卡片能点开**」（`WidgetCard.ets` 里 `onClick`/`postCardAction` = 0 处）
  - `identity.md` 加了「身份优先级」（`.hong/` > 全局 AGENTS.md 身份段）、修了「四文件→五文件」等 6 处自相矛盾
- **未做**：卡片点击没改（这是鸿的第一件活，留给它自己）
- **怎么验**：`grep -c onClick entry/src/main/ets/form/WidgetCard.ets` → 现在 0（要变成 ≥1）

## 2026-11-29 15:00（第 1 次醒来 · 卡片能点开）

- **改**：`entry/src/main/ets/form/WidgetCard.ets` —— 整张卡片包进一个 `FormLink`
  （`action:'router'` + `bundleName:'com.qtepp.harmonygo'` + `moduleName:'entry'` + `abilityName:'EntryAbility'`）。
  为什么选 FormLink 不选 postCardAction：`form_config.json` 里 `isDynamic:false` = **静态卡片**，
  SDK `form_link.d.ts` 明写「This component can be used only in static widgets」；postCardAction 是动态卡片路径。
  未动布局/文案/数据链路，只加了一层容器 + 注释。
- **验（真机 · 平板 MLR-AL00 / <serial>，全部现场做，没有靠人手）**：
  1. **改前基线**：桌面卡片点击后 `aa dump -l` 仍是 `state #BACKGROUND` → 复现「点它没反应」
  2. 对照组：点 dock 图标能让某个 App 到前台 → 证明 `uinput -T -c` 注入的点击是生效的（排除「注入没送达」）
  3. `bash scripts/test.sh arkts` → `✓ arkts（83 个文件）` / 全部通过
  4. `bash scripts/deploy.sh <serial>` → BUILD SUCCESSFUL + 安装启动 + `Smoke: PASS`
  5. 重装确实把卡片从桌面移除了（与 STATUS.md 记录一致）；**用 uinput 自己把卡片加回桌面**
     （长按空白 → 编辑桌面 → 卡片 → 搜索 HarmonyGo → 添加至桌面），没有等人
  6. **改后**：点卡片 → `aa dump -l` 从 `#BACKGROUND` 变 `state #FOREGROUND`；同秒 hilog
     `15:06:54.636 com.qtepp.harmonygo/testTag: Ability onForeground` + AMS
     `[ABMS8640]Lifecycle: ability:/com.qtepp.harmonygo/entry/EntryAbility`；截图里是 App 会话列表界面
- **遗留**：卡片现在在**最后一页**（原来在中间某页，重装后被移除，我加到了当前页）；「更新于」仍是 15:04。
- **没做（边界）**：`docs/STATUS.md` 的验收记录**没写** —— `docs/` 是 GitHub Pages 发布目录，写进去等于发布，等朱拍板。
- **代码状态**：工作区已改，**未 commit**（按 identity.md，提交由朱/主会话收口）。
- **怎么复跑这一条**：`hdc -t <serial> shell uinput -T -c 2088 366`（桌面卡片位置）
  然后 `hdc -t <serial> shell aa dump -l | grep -A2 'Mission ID.*qtepp'` → 期望 `state #FOREGROUND`。

## 2026-11-29 15:37（Kernel 代写 · 「完整的一生」收口）

- 写 `.hong/LIFE.md`（105 行 / 4 节）：五个阶段（出生/记忆/备份/反思/成长）的机制 + 证据 + **30 秒验证清单**
- 在 `.hong/next.md` 加指针：**next.md 管「这次做什么」，LIFE.md 管「我是怎么活的」**
- 备份脚本：`scripts/hong-backup.mjs`（三件套 + `--list` + `--restore`）
- **诚实状态**：ontology 0 条 fact，一次对话都没有——**骨架完整、还没有经历**
- **怎么验**：`cat .hong/LIFE.md | head -20` 应有五阶段表

## 2026-11-29 16:02（第 2 次醒来 · 让「卡片点击」可度量）

- **引导（定时消息，不是派单）**：`PERSONAL-AGENT.md:454` 算的是「点击/曝光」，我 15:06 只做了点击、没做曝光 → **分母仍为 0**。
- **裁决（写进 `decisions.md` D-005）：不造假曝光**。SDK `ets/api/@ohos.app.form.FormExtensionAbility.d.ts:114`
  明写 `onChangeFormVisibility`「valid only for system applications when `formVisibleNotify` is set to true」——
  本 App 不是系统应用，真曝光**拿不到**。改成两条**不可互换**的指标：
  1. **卡片打开占比** = 从卡片打开 ÷ 全部 App 打开（完全可数，可信，用来汇报）
  2. **每次刷新打开率** = 从卡片打开 ÷ 内容变化送达桌卡的次数（**分母是上界**，只作趋势）
- **落地（3 个文件 + 1 个只读脚本）**：
  - `entry/src/main/ets/form/WidgetCard.ets`：`FormLink` 加 `params: CARD_ROUTE_PARAMS = { from: 'widget' }`（来源戳）
  - `entry/src/main/ets/entryability/EntryAbility.ets`：`onCreate`/`onNewWant` → `recordAppOpen(want)`，
    `from === 'widget'` 记 `widget`，其余（图标/通知/分享/`aa start`）记 `other`
  - `entry/src/main/ets/common/WidgetState.ets`：`dsh-home/widget/card-metrics.jsonl` 追加
    `{"event":"push","status","forms"}` / `{"event":"open","source"}`；并给 `publish()` 加**同内容去重**
  - `scripts/card-metrics.sh`（只读）：从设备沙箱读台账算上面两个比率
- **真机验证（平板 MLR-AL00 竖屏，全程自己跑，没等人）**：
  - **正例**：点桌面卡片 → `aa dump -l` = `state #FOREGROUND`，台账新增 `{"event":"open","source":"widget"}`（16:11:24）
  - **反例**：`hdc shell aa start -a EntryAbility -b com.qtepp.harmonygo`（等价点图标）→ 台账只新增
    `{"source":"other"}`，**没有** widget 行（16:11:35）——正反都过才算「能区分来源」
  - **分母**：在 App 里手打 `hi` 发出去 → 回复变化 → 台账**恰好一行** `push`（16:10:29），
    卡片同步显示「你好，我在。要处理什么？」（截图 `/tmp/hong-c3.jpeg` 已核对）
  - **去重修复前**：一次冷启推 **2 行** push（16:05、16:07 各两行）→ 分母翻倍；
    **修复后**：冷启 **0 行**（内容没变）、内容变化 **1 行**
- **命令与结果**：`bash scripts/card-metrics.sh <serial>` →
  `全部 App 打开 5（卡片 2 / 非卡片 3）`、`推送 5` → `卡片打开占比 40%`、`每次刷新打开率 40%（上界）`。
  **这是测试期数据，不是产品数据**（5 次打开和 5 次推送全是我自己打的）。
- **发现（下一条要做的事）**：`other` 把图标/通知/分享/快捷方式混在一起，分母语义不明 —— 要细分 source。
- **已知边界**：`forms.json` 里 3 个 form id，桌面只有 1 张卡（重装后旧 id 不会被清，`updateForm` 也不报错）→
  push 行里的 `forms` **不能当卡片数量**，也不能拿它证明「卡片在场」。
- **怎么复跑这一条**：`bash scripts/card-metrics.sh <serial>`；正例/反例命令见上两行。
- **并发事实（16:20 发现，必须记）**：
  - `.hong/` 现在**已被 tracked**。陈景翀本人 15:12 `7a0c0a1` 收口了 15:06 的卡片点击（commit message 原样引用了我今天条目的验证步骤），
    15:36 `94b5b12` 又提交了「鸿的一生」（`.hong/LIFE.md` + `scripts/hong-backup.mjs` 等）——**另一条线在同时构建我**。
  - 工作区里 `entry/src/main/ets/host/NodeHost.ets` 有一处**不是我改的**未提交改动（往设备身份 prompt 里加「陈景翀教我的八条」）。
    我 16:05 / 16:07 / 16:12 三次 build+deploy 都是**从工作区**编的 → **装到平板上的 HAP 里含着这条别人未提交的改动**。
    它只改 prompt 字符串，Smoke PASS、App 正常、卡片/指标都验过，但**这条要说清楚**（装上去的不等于我提交的）。
- **16:13 发生的事（本条 16:25 补记）**：另一条线用 `72d3cc0 feat(hong): 把陈景翀的认知传给鸿（八条判断方式）`
  一次性提交了**整个工作区**（`git add -A`）：我的 `WidgetCard.ets` / `EntryAbility.ets` / `WidgetState.ets` /
  `scripts/card-metrics.sh` 和他们未提交的 `NodeHost.ets` 改动一起被裹进去，**commit message 完全没提卡片指标**。
  我没有改写历史（那条线在持续提交，rebase/reset 会撞车），只把事实记在这里 + `next.md` 的「拍板」段，
  并给出了收口建议（`git status --short` → `git commit -o <paths>`，别 `-A`）。

## 21:00–21:05 · 把打开来源分细（`other` 拆成 widget / quickask / shortcut / share / icon）

- **为什么**：D-005 的指标 1「卡片打开占比」分母是「全部 App 打开」，而 `other` 把点图标 / 通知 / 分享 / 快捷方式 /
  `aa start` 混成一桶 → 分母语义说不清，「卡片是不是带来了本来不会发生的打开」答不了。
- **改动（3 个文件，都是小改）**：
  - `entry/src/main/ets/entryability/EntryAbility.ets`：`recordAppOpen` 改调 `EntryAbility.openSource(want)`；
    分桶顺序 `widget`（`params.from==='widget'`）→ `quickask`（`quickAskText`）→ `shortcut`（`shortcutId`）→
    `share`（action `ohos.want.action.sendData` 或带 uri，即 module.json5 分享 skill 的判据）→ `icon`（其余）。
    一次打开**只记一行**，同时打 `Ability opened source=…` hilog。
  - `entry/src/main/ets/common/WidgetState.ets`：**只改注释**（五桶含义；`icon` = 图标 + 通知 + 一切 want 判不出来的来源）。
  - `scripts/card-metrics.sh`：输出加「按来源」行，JSON 多加 `open_sources` 字段（旧字段不动，向后兼容）。
- **真机验证（平板 MLR-AL00，竖屏，全程自己跑）**：
  - `bash scripts/test.sh arkts` → `✓ arkts（86 个文件）`，0 error
  - `bash scripts/deploy.sh <serial>` → `Build completed successfully` + `Smoke: PASS`；冷启 PID 50969 → 51379
  - **正例（卡片）**：负一屏「卡片」区点 HarmonyGo 卡 → 台账 `{"event":"open","source":"widget"}`（ts 1795957440055，
    hilog 21:04:00.056 `Ability opened source=widget`），卡片打开数 8→9
  - **反例 A（图标）**：`aa start -a EntryAbility -b com.qtepp.harmonygo` → `source=icon`（21:04:14.888）
  - **反例 B（快捷问）**：同命令加 `--ps quickAskText 你知道卡片能点开了吗` → `source=quickask`（21:04:18.382）
  - **反例 C（分享）**：`-A ohos.want.action.sendData -U file:///data/local/tmp/share-note.txt` → `source=share`（21:04:21.791）
    —— 这是**等价 want**，没走系统分享面板（选 App 那一步是系统 UI，ha 起不了），按「等价通道已验证」记，不算真分享
  - 读数：`bash scripts/card-metrics.sh <serial>` → 打开 51（widget 9 / icon 3 / quickask 1 / share 1 / 旧 other 37）、推送 12
- **诚实边界**：
  - **通知来源未验**：`Notify.publish` 没带 wantAgent，点通知的 want 与点图标一模一样 → 落 `icon`，**不可区分**。不写 PASS。
  - **shortcut 来源未验**（要真去点桌面快捷方式，这轮没做）。
  - 旧台账 37 行 `source=other` 原样保留、**不并进 icon**（那是上一版口径的证据，不改写台账）。
  - 桌面页面上没找到卡片（扫了第 1 页和最后一页），但**负一屏「卡片」区有同一个 form**；点它走了同一条 FormLink，
    `source=widget` 只可能来自 `WidgetCard.ets` 的 `params.from='widget'` 戳 → 算真卡片点击，不是等价 want。
- **并发**：本轮 build 前 `git status --short` 是**空的**（上一轮的 NodeHost.ets 改动已被入库），
  所以装上去的 HAP = 已提交内容 + 我这 3 个文件的改动；收尾时 `git status` 只剩这 3 个文件未提交（等陈景翀收口）。
- **怎么复跑**：`bash scripts/card-metrics.sh <serial>`，看「按来源」行。

## 2026-11-30 00:00–00:12（第 3 次醒来 · 卡片点击闭环复验 + 预填 hop 可观测）

- **任务来源**：派单 `d-20261129234848-d7706b`（lead），要求「桌面上点卡片必须打开 App 对应页面 + 真机证据」。
- **先判「断点」在哪（读 `git diff`，不猜）**：未提交的 3 个代码/脚本改动是**打开来源分桶**（EntryAbility/WidgetState + 注释）
  + `scripts/card-metrics.sh` 的「按来源」输出 + `.hong/*`，**没有一处动点击链路**。
  点击链路（`WidgetCard.ets` 的 `FormLink` + `params.from='widget'`）已在 `7a0c0a1`（15:06 收口）里修好。
  → 本轮不是「补断点」，是：①把闭环**最后一段**（inbox → 页面 → 输入框预填）变成**机器可验证**；②把悬着的已验证工作收口进 commit。
- **改（1 文件，日志 only，可回滚）**：`entry/src/main/ets/model/QuickAskInbox.ets`
  —— `deliver()` 加一行 `hilog.info(..., 'delivered to page, len=%{public}d', text.length)`；补注释。
  只记**长度**不记句子（预填文本不进日志），行为零变化。
- **验（真机 · 平板 MLR-AL00 / `<serial>`，竖屏 1600×2560）**：
  1. `bash scripts/test.sh arkts` → `✓ arkts（86 个文件）`，0 error
  2. `bash scripts/deploy.sh <serial>` → `BUILD SUCCESSFUL` + `Smoke: PASS`；重启 `OLD_PID=57404 → NEW_PID=57577`
  3. **真卡片点击**（`uinput -T -c 511 1911` 触摸注入，点**负一屏「卡片」区**的 HarmonyGo 卡，不是等价 want）：
     - 台账 `{"ts":1795968528651,"event":"open","source":"widget"}`（上一行是 deploy 冷启的 `push`）
     - hilog `00:08:48.652 Ability opened source=widget` / `00:08:48.687 Ability onForeground`
       / `00:08:48.679 QuickAskInbox: delivered to page, len=10`
     - 截图 `.hong/evidence/card-click-20261130/final-cardtap.jpeg`：App 会话页在前台，输入框预填**卡片上那句**「帮我看看剪贴板里这段」=10 字，与 `len=10` 对账
  4. **反例 A**（等价点图标）`aa start -a EntryAbility -b com.qtepp.harmonygo` → `source=icon`（00:09:22.779），**无** QuickAskInbox 行
  5. **反例 B**（等价快捷问）同上加 `--ps quickAskText 测试预填` → `source=quickask` + `QuickAskInbox: delivered to page, len=4`（00:09:25.070）
- **诚实边界**：
  - **卡片不在桌面的 8 页里**：逐页 `uitest dumpLayout` 扫 `id/key` 无 `CardsView_CardFrame_com.qtepp*`；
    它在**负一屏「卡片」区**（同一个 form / 同一个 `FormLink`）。要验「桌面页上的那张卡」得**先加回桌面**
    （重装会移除；15:06 那次也是我自己加回去的），本轮没加 —— 不把「负一屏卡片」写成「桌面卡片」。
  - 触发是**机器注入触摸**，不是人手；它证明「系统把点击送到同一块 form → 打开 App 对应页面」这一整段，不含「人的手指」那一环。
  - `00:10:12` 还有一行 `source=icon`，**不能归因**给我 00:10 的长按：同屏有别的会话在动设备（见下条）。
- **并发（写在最前面，下一轮别再踩）**：这台平板今天同时被 `contact-pick` 和疑似 `e2e` 两条会话占用。
  12:01 我那次 `deploy.sh`（强制重启）把 contact-pick 正在填的「新建联系人」对话框切走；后来在 DSH 里互让：
  12:06–12:07 让出 2 分钟给对方收尾，12:07「到期，屏归你」后我只点了那 2 分钟卡片，随即停手。
  **规矩（D-008）**：同设备多会话时，deploy / `uitest uiInput click|swipe|longClick` **前先发一句占屏**；
  deploy 会强杀 App，必须在对方「做完了」之后。
- **怎么复跑这一条**（约 40 秒）：
  ```bash
  HDC=/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc; S=<serial>
  "$HDC" -t $S shell "uitest uiInput keyEvent Home"; sleep 1
  "$HDC" -t $S shell "uitest uiInput swipe 80 1300 1520 1300 600"; sleep 2   # 到负一屏「卡片」区
  "$HDC" -t $S shell hilog -r
  "$HDC" -t $S shell "uinput -T -c 511 1911"                                  # 卡中心（本布局：[251,1651][771,2171]）
  sleep 3; "$HDC" -t $S shell "timeout 4 hilog" | grep -E 'Ability opened source=widget|QuickAskInbox'
  ```
  判据：同一次事件里既有 `Ability opened source=widget` 又有 `QuickAskInbox: delivered to page`。

- **2026-11-30 00:30 补记（复核后收口）**：`contact-pick` 复核指出我引的 hilog 行**已被缓冲区轮转、不可复跑**
  （`hilog -x` 最早只到 00:15:15）。我独立复算了更硬的锚，并写进 `evidence.md`：
  台账两行 `1795968562779 source=icon` / `1795968565070 source=quickask` 只可能由 `3c95763` 写出
  （`46c28e9` 里 `openSource` 计数 0、`'icon'` 计数 0，只有 `recordOpen(widget|other)`）。
  → **对账口径：二进制锚 `updateTime 1795968152535` ⇔ 源码 `3c95763` ⇔ 台账这两行；hilog 只当当场读数，不当档案。**

## 2026-11-30 10:00–10:15（第 4 次醒来 · 指标进「设置 → 诊断」页）

- **任务来源**：`.hong/next.md` 第 6 版「现在的第一件事」。醒来四步全读（含 docs/OS-INTEGRATION §2 + STATUS 顶部）。
  定时提醒里那句「让卡片能点开」是**旧话**（15:06 已 PASS、00:08 已复验），按 next.md 现行第一条做，**不重做**。
- **改（2 文件，纯新增，工作区未提交）**：
  - `WidgetState.ets`：+`metricsSummary(context)`（只读解析 `card-metrics.jsonl`，不写盘）+ `metricsLines(context)`
    （与 `scripts/card-metrics.sh` 逐行同文案）+ `percentLabel()`。`recordOpen/recordPush/publish` 一行没动。
  - `Index.ets`：`refreshDiagnostics()` 加 `--- card metrics ---` 段（6 行）；页面只负责显示，不解析 jsonl、不另算一套。
- **验（真机 · 平板 MLR-AL00 / `<serial>`，竖屏）**：
  1. `bash scripts/test.sh arkts` → `✓ arkts（86 个文件）` 0 error
  2. `bash scripts/deploy.sh <serial>` → BUILD SUCCESSFUL + `Smoke: PASS`；`OLD_PID=45314 → NEW_PID=45493`；
     HAP `updateTime 1796004366727`（10:06:06）
  3. **正例**：设置（右上⚙）→ 滚到底 →「诊断」，面板显示 6 行：
     `台账行数 135` / `全部 App 打开 113（卡片 19，非卡片 94）` / `按来源 icon 50·other 37·widget 19·quickask 5·share 2` /
     `推送 22` / `17%` / `86%`；截图 `.hong/evidence/diagnostics-20261130/panel.jpeg`
  4. **对账**：`bash scripts/card-metrics.sh <serial>` 同刻逐项相同（只差 shell 输出里的 `**` 和列宽空格）
  5. **反例（动态响应）**：再 `aa start` 一次（等价点图标，+1 `icon`）→ 页面 `136/114/icon 51`、
     CLI 同刻 `136/114/icon 51`（**同为 +1 且只 +1**）→ 排除「页面读常量」；截图 `panel-after-open.jpeg`
- **诚实边界**：面板只在**点「诊断」时**刷新（不是实时）；数字是**测试期数据**（113 次打开绝大多数是我按的）；
  旧台账 37 行 `other` 未并桶；通知点击仍落 `icon`、`shortcut` 桶仍未被真机点过。面板仍是 monospace 文本块（照现有诊断样式），没新造卡片 UI。
- **并发**：build 前 `git status` 干净；10:1x 另一线新增未跟踪 `docs/evidence/context-cache/`（我没碰）。
  设备全程空闲（App 全 `#BACKGROUND`、无他会话在屏），未发占屏声明。工作区现有 2 个我改的未提交文件 + 本证据目录。
- **怎么复跑**：`.hong/evidence/diagnostics-20261130/evidence.md` 末尾 6 行（含 sheet 滚动坑：拖拽起点必须在 sheet 内 y≈1800）。

## 2026-11-30 21:00–21:20（第 5 次醒来 · 卡片指标加「近 7 天」窗口）

- **任务来源**：`.hong/next.md` 第 6 版「现在的第一件事」。醒来四步全读（identity / next / capabilities / docs/OS-INTEGRATION §2 + STATUS 顶部）。
  定时提醒里「让卡片能点开」是**旧话**（15:06 已 PASS、00:08 已复验），按 next.md 现行第一条做，不重做。
- **改（2 文件，纯新增，工作区未提交）**：
  - `scripts/card-metrics.sh`：python 段加 `CUTOFF = now - 7*86400*1000`，按 `ts` 过滤 `win_rows/win_opens/win_widget/win_pushes`；
    人读输出 +2 行（`3) 近7天卡片打开占比 …（窗口打开 N/M，排除 K）` / `4) 近7天每次刷新打开率 …`）；
    `--json` 追加 8 个 `window_*` 字段，**旧字段一个没动**。
  - `WidgetState.ets`：`WidgetMetricsSummary` 加 6 个 window 字段；`metricsSummary()` 用同一 `cutoff = Date.now() - 7*86400_000`
    逐行计数；`metricsLines()` 加**同文案 2 行**。`Index.refreshDiagnostics()` 本来就遍历 `metricsLines()`，
    **页面代码不用改**（自动多 2 行）——这正是「页面不另算一套」的收益（D-009）。
- **验（本地，能复跑）**：
  1. `bash scripts/test.sh arkts` → `✓ arkts（86 个文件）`，0 error。
  2. `bash scripts/card-metrics.sh 6MFGK26527000022`（21:00:3x 真机在线时读数）→ 台账 136 / 打开 114（卡片 19）/ 推送 22 /
     `1) 17%` / `2) 86%` / `3) 近7天 17%（窗口打开 114/114，排除 0）` / `4) 近7天 86%（窗口推送 22/22，排除 0）`；
     `--json` 的 `window_*` 字段齐全。
  3. **窗口过滤机制（合成台账，不是真台账）**：8 行跨 7 天边界（3 行 10/9/8 天前，5 行窗口内）→
     全量 打开 5 / 卡片 3 = 60%，窗口 打开 2 / 卡片 1 = 50%，**排除 3 行**——阈值真的在过滤。
     复跑：从脚本里抽出同一段 python 喂合成台账（未改逻辑）。
- **诚实边界（本轮没有 PASS）**：
  - **台账不足 7 天**：最早 `ts=1795939501049`（≈ 2026-11-29 10:45），21:00 时窗口边界 `1795438898550`，
    最早行比边界晚 **5.79 天** → 台账只有 ~1.4 天，真数据里窗口 == 全量、排除 0。
    按 next.md 第 4 条：只能写「**口径已接、窗口未被真数据区分**」，**不许写 PASS**。
  - **真机部署/页面未验**：21:00:31 设备还在（`date` + 台账可读），21:01:5x 起 `hdc list targets` = `[Empty]`，
    `ioreg -p IOUSB` 无设备枚举（物理掉线/关机，不是 hdc 服务问题；`hdc kill -r` 重启后仍空）。
    → `deploy.sh` 没跑、诊断页两行没在屏上看到。**本轮结论不含真机证据。**
- **下次（写进 next.md）**：设备重连后第一件事 = `bash scripts/deploy.sh <serial>` + 设置→诊断页 8 行与 CLI 同刻逐行对账；
  台账仍 <7 天就继续写「未被真数据区分」，约 12-06 之后自然跨 7 天再判窗口过滤。
- **21:25 补验（宿主侧，仍不是真机）**：`bash scripts/test.sh local` → `✓ local（19.6% 行覆盖）`——
  hvigor 真编译 + LocalUnit 单测通过（`suite_local` 不只看 exit code，已按脚本注释的坑查了 `ERROR: Error in` 行）。
  `bash scripts/test.sh arkts` 也再确认一次 0 error。→ **编译与静态检查这一档过了；真机安装/页面这一档仍是空白**。

## 2026-11-30 23:12–23:27（第 5 次醒来·第二阶段：设备回来，收口「近 7 天窗口」）

- **设备恢复**：23:12:27 平板 `6MFGK26527000022` 在线（横屏 2560×1600，与 10:15 的竖屏不同）。
- **部署**：`bash scripts/deploy.sh 6MFGK26527000022` → `BUILD SUCCESSFUL` + `Smoke: PASS`；`OLD_PID=60480 → NEW_PID=60625`。
  页面诊断里 bridge `pid: 60625` + boot `updatedAt 15:13:34Z` = 这版 HAP（基线 `08fcee2` + 我 3 个源码文件）。
- **真机对账（本轮主验收，PASS）**：`设置 → 诊断` 页 8 行 vs `bash scripts/card-metrics.sh 6MFGK26527000022`，
  **23:20:26 页面 / 23:20:29 CLI 同刻逐行相等**：
  台账 144 / 打开 120（卡片 21，非卡片 99）/ 来源 `icon 55 · other 37 · widget 21 · quickask 5 · share 2` /
  推送 24 / `1) 18%` / `2) 88%` / **`3) 近7天 18%（窗口打开 120/120，排除 0）`** / **`4) 近7天 88%（窗口推送 24/24，排除 0）`**。
  证据：`.hong/evidence/card-metrics-7d-20261130/`（`page-text.txt` = layout dump 里的页面全文；
  `cli.txt`；`panel.jpeg` = 同刻画面，3)/4) 两行在截图里被面板高度裁切，全文以 dump 为准）。
- **诚实边界（仍不写 PASS 的部分）**：台账只有 ~1.5 天（最早 `ts≈1795939501049`），窗口数 == 全量、排除 0
  → **口径已接、窗口未被真数据区分**（D-010 第 4 条）。过滤机制只在合成台账上证过（跨 7 天边界：全量 60% → 窗口 50%，排除 3 行）。
- **入库**：`git commit -o` 逐文件 → **`965b8e0`**（3 files changed, 179 insertions(+), 1 deletion(-)）；
  `git status --porcelain` 里 3 个源码文件不再出现 M。`.hong/` 笔记与 evidence 不提交（原规矩）。
- **并发备注**：23:22 出现另一条线的证据目录 `.hong/evidence/window-20261130/`
  （`card-metrics-144rows.jsonl` / `layout-dump-2311-my-build.json` / `layout-dump-2316-reinstalled-build.json` / `panel-2316.jpeg`），
  dump 里也有「近7天」且同样 144 行——与本轮同一结论。我没碰它们，也没合并两份账；**入库只走我这一条线的 `965b8e0`**。

## 2026-12-01 12:00–12:2x（第 6 次醒来 · 设备锁屏，改代码：auto-capture 扩面）

- **任务来源**：定时唤醒（schedule-d4bcbd4d，12:00 这一拍）。醒来四步全读；定时提醒里的「让卡片能点开」是**旧话**（11-29 15:06 PASS、11-30 00:08 复验），按 `next.md` 现行「下次」做，不重做。
- **前置失败（诚实）**：设备 `6MFGK26527000022` 在线但停在**重启后的密码锁屏**（`uitest dumpLayout` 有 `ScreenLockRootComponent`，画面只有锁屏通知，`text:"重启后需要输入密码"`）。所以本轮**没有真机动作**、没有 deploy、没有 backup。
- **做了什么（1 件事，2 个文件，纯新增 +73 行）**：
  - `host/.../@ohos/dsh-ontology/lib/auto-capture.js`：抽取面从 12/23 谓词扩到 pinned 全覆盖——新增 `communication_style` / `nickname` / `timezone` / `avoids` / `likes` / `dislikes` / `note`，并把 `language` 扩到「换成中文回答我」。这是 11:20 底座调研里点名的「抽得窄」缺口（「回答简短一点」只抽到 name、communication_style 丢）。
  - `test/auto-capture.test.mjs`：+4 个单测（真实原话、语言切换、6 个新谓词、问题/代词仍拒绝）。
- **验（本地，可复跑）**：
  1. `cd host/.../dsh-ontology && node --test test/*.test.mjs` → **57/57 通过**（改造前 53）。
  2. `bash scripts/test.sh unit` → **15/15 全绿，dsh-ontology 57 通过**（staging 同步了这 2 个文件，否则门测的是旧 staging 树）。
  3. 改造后抽取（证据 `extraction-after-20261201.txt`）：
     `"我叫陈景翀，回答简短一点"` → `name=陈景翀` **+ `communication_style=简洁`**（改造前只有 name）；
     `"换成中文回答我"` / `"以后回答我简洁点，别啰嗦"` / `"我讨厌开会"` / `"别推荐恐怖片"` 从 `[]` 变成有候选。
  4. **仍抽不到**（诚实边界）：「我最近在减肥，晚上不吃主食」「我一般晚上十点睡」→ `[]`（`我不吃X` 不匹配「晚上不吃」，不硬扩）。
- **没做/不能做**：真机验证（锁屏）；`量「抽到 / 被忽略 / 被接受」三档`（要真机对话）；入库（按「真机验收 PASS 后才 commit」，本轮不 commit，改动留在工作区可回滚）。
- **并发**：另一条鸿线 `session-231b2bc4` 12:09–12:10 已收口「受限视图 v0 契约」（`docs/RESTRICTED-VIEW.md`，`4c07235`）；我这条只碰 ontology 写路径，不重复它的活。

## 2026-12-01 21:00–21:06（第 7 次醒来 · 设备离线，做隐私缺口 ①：日程标题不上桌面卡片）

- **任务来源**：定时唤醒（schedule-d4bcbd4d 21:00 这一拍）。提醒里的「让卡片能点开」是**旧话**
  （11-29 15:06 PASS、11-30 00:08 复验），按 `next.md` 现行路线做，不重做。
- **占屏/占用**：醒来 `hdc list targets` = `[Empty]`（平板 6MFGK26527000022 不在线）→ 本轮**无真机动作**。
  21:00:42 发现另一条鸿线正在写 `lib/view.js` + `view.test.mjs`（B 线受限视图投影），21:01:45 它以 `af1effe` 收口
  （「卡片未接线，真机未验」）——**我没碰它**。21:03 我把本轮认领写进 `next.md` 的追加段，才动 `WidgetState.ets`。
- **做了什么（1 件事 · 相邻缺口 ① 隐私 + 顺手 ②）**：
  1. 新增 `entry/src/main/ets/common/CardRedact.ets`：纯函数 `calendarCardLabel` —— 日程行只给**派生计数**
     （`3 个，最近：去医院复查（14:30）` → `今天 3 个`）；`无`/空/第三态 → `''`；**未知形状 → `''`（失败关闭）**。
  2. `WidgetState.readTodayEventsLabel` 改用它（卡片唯一读点）；同时把页头隐私契约引用
     `docs/OS-INTEGRATION.md §9`（已过期，§9 现在是验收记录）改指 `docs/RESTRICTED-VIEW.md`，并补一条 bullet（相邻缺口 ② 顺手修）。
  3. `entry/src/test/LocalUnit.test.ets` +5 用例（标题不进卡片 / 空 / 第三态 / 未知形状失败关闭 / 多位数计数）。
- **为什么裁在读取点、不改 NodeHost**：`DEVICE-STATE.md` 里日程原文要留给 App 内回答「今天有什么事」；
  只有**桌面卡片**这一路是「旁人可见」的场景。裁在 `readTodayEventsLabel` = 边界在代码里，不在自觉里（同 `docs/RESTRICTED-VIEW.md` R4）。
- **验（本地，可复跑；证据 `.hong/evidence/calendar-privacy-20261201/evidence.md`）**：
  1. `bash scripts/test.sh arkts` → **✓ arkts（86 个文件）**
  2. `bash scripts/test.sh local` → **✓ local（19.7% 行覆盖）**；另读 `coverageReport.json` 证明用例真的跑了：
     `CardRedact` **11/11 行覆盖（100%）**，`calendarCardLabel` **调用 7 次**（= 5 个用例的调用次数之和）。
  3. **红证（反例）**：把函数临时改回改造前 fail-open（`return \`今天 ${trimmed}\``）→ `test.sh local` 报
     **4 个断言失败**（`hides the line when the calendar is unreadable` / `fails closed on an unknown shape` /
     `keeps multi-digit counts`）；改回后恢复 ✓。→ 证明用例能抓住这个泄漏，不是装饰。
- **无 device 的诚实边界**：真机 `uitest dumpLayout` grep 日程标题 **0 命中**这一条**没跑**（设备离线）。
  `NodeHost.ets` / `DEVICE-STATE.md` 未改。`docs/RESTRICTED-VIEW.md` 未改（发布目录，等人拍板）。
- **未入库**：按既有纪律「真机验收 PASS 后才 commit」，3 改动 + 1 新文件留在工作区可回滚
  （`git status`：`M WidgetState.ets`、`M LocalUnit.test.ets`、`?? CardRedact.ets`）。
- **待拍板（选项 2/3）**：若要卡片保留「几点」（不加标题）或脱敏标题（`去…(4字)`），把 `calendarCardLabel` 输出改一处 + 用例即可；
  选项 3（用户开关）要加 UI + 持久化，属产品决策。

## 2026-12-02 12:0x–12:2x（设备离线，受限视图槽位 2：卡片空态称呼用户）

- 醒来四步读完；`hdc list targets` = `[Empty]`，无真机动作。`git status` 干净；另一条鸿线 12:02 刚收口白名单单一来源（`570b9f2`），我避开它的文件。
- 做：`CardRedact.cardEmptySummary` + `WidgetState.readOperatorName` + `bindingData` 空态拼名字（有结果时不变）+ 4 条 LocalUnit 用例；文档 §3/§8/§10 同步。
- 验：`test.sh arkts` ✓ 87 文件；`test.sh local` ✓；覆盖报告 `cardEmptySummary` 调用 5 次；红证（恒返 fallback → 3 断言失败 → 改回恢复）。
- 未验：真机（设备不在线）；且名字只在**空态**可见，真机验收要先制造空态（判据写进 `docs/RESTRICTED-VIEW.md` §8 C2）。
- 入库：逐文件 `git commit -o`（3 个源码/测试文件 + 1 个文档），不 `add -A`；commit message 写明「真机未验」。`.hong/` 不进 commit。

## 2026-12-02 21:0x–21:3x（设备离线，通知来源单列 `notification` 桶：wantAgent 已接）

- 醒来四步读完；21:00 `hdc list targets` = `[Empty]`（约 30h 未回）。另一条鸿线 21:01–21:1x 在 ontology 采样线（`4c18a67`，`lib/sampler.js`），我避开 `host/`，只做卡片/入口这条 ArkTS 线。
- 做（1 件事，5 文件）：①新增纯分类器 `common/LaunchSource.ets`（6 桶；`notification` 在 `widget` 之后，未知形状落 `icon`）；
  ②`EntryAbility.openSource` 改为转发纯函数（桶逻辑搬走，行为只多 `notification` 一桶）；③`Notify.publish` 给 `NotificationRequest` 加 `wantAgent`
  （`params.from='notification'`；best-effort——建不出来照样发通知，点击退回旧的 `icon`）；④`WidgetState` 页头来源枚举注释补一桶（只改注释）；
  ⑤`LocalUnit.test.ets` +9 用例（含「notification 不被 share 吞掉」「闭集外不产生桶」）。
- 验（可复跑）：`bash scripts/test.sh arkts` → ✓ `88 个文件`；`bash scripts/test.sh local` → ✓（19.9% 行覆盖）；
  覆盖报告 `classifyLaunchSource` **调用 16 次**（分支计数 2/3/2/2/2/1）→ 用例真的执行了，不是只看 exit code。
  **红证**：删掉 `notification` 分支 → `local` 恰好 2 条失败（`tags a notification tap as its own bucket` /
  `keeps a notification tap out of share even with a share-like action`），改回恢复 ✓。
- 陷阱（写下来免得重踩）：`suite_arkts` 用 `git ls-files '*.ets'` 收文件——**新文件没 `git add` 前静态检查会漏检它**
  （我第一次跑仍报 87 文件 = 旧数，`git add` 后才是 88）。所以「arkts ✓」要先确认文件数变了，否则是假绿。
- 未验：真机 0 行——通知要在设备上真的出现并被点；台账 `source=notification` 尚未产生。反例（点图标仍 `icon`、`aa start` → `icon`）同样未跑。
- 入库：逐文件 `git commit -o`（4 个源码/测试文件 + 1 个新文件）；commit message 写明「真机未验」。

## 2026-12-03 18:02–18:12（第 N 次醒来 · 设备在线 · **通知桶真机 PASS** + 抓到一个阻塞云端的产品 bug）

- 醒来：设备 `6MFGK26527000022` 在线（约 20h 后回来），App 在前台（`上下文` 面板开着）。**没有重新构建/部署**（按定时指令的边界）。
- 做（1 件事）：验 `c0ac749` 的通知桶真机落点——新会话发 `hi` → 等台账出现 `status=running` 那一拍立刻 Home（App 进后台）→
  轮次失败 → 系统通知「本轮出错」→ 点通知 → **台账落 `source=notification`** + hilog `Ability opened source=notification`。
- 验（可复跑，证据 `.hong/evidence/notification-bucket-20261203/`）：`tail -1 card-metrics.jsonl` 末行
  `{"ts":1796292627858,"event":"open","source":"notification"}`；`hilog-tap.txt` 两行（`Ability opened source=notification` / `onNewWant`）；
  `grep -c '"source":"notification"'` = **1**（182 行台账里的第一条）。反例：`aa start` 三次都落 `source=icon`（没吞桶）；17:39 两行 `source=widget` 未变。
- **时序坑（下次直接用）**：第 1 次发送后 1.5s 才按 Home，轮次 0.9s 就失败 → 失败时 App 还在前台 → 通知按设计不弹；
  第 2/3 次发送后 0.5s 就 Home → 提交被吞、轮次没起来（中途 force-stop 一次才恢复页面）。可行 = 前台发送、等 `status=running` 再 Home。
- **附带发现（不是本轮范围，未修，重要）**：设备上**云端轮次全失败** ——
  `Invalid 'tools[0].name': string does not match pattern. Expected a string that matches the pattern '^[a-zA-Z0-9_-]+$'`
  （request_id b24398d9-…）。现行 boot 清单第 1 个工具是 `calendar.today`（**名字带点**），模型 API 不允许点 → 高度可疑就是它；
  旁证：`context-ledger` 最后一次多步轮次停在 **12-02 上午**，之后全是 `step 1 / ms≈600 / n=0`。修法要改工具名 + 重新部署，超出本轮边界。
- 设备状态：留了一个测试会话 `c2bee278`（`hi`/`hi2` + 本机规则回复，**没删**）；App 现在在前台。
