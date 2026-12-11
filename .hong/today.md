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
  2. `bash scripts/card-metrics.sh <serial>`（21:00:3x 真机在线时读数）→ 台账 136 / 打开 114（卡片 19）/ 推送 22 /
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

- **设备恢复**：23:12:27 平板 `<serial>` 在线（横屏 2560×1600，与 10:15 的竖屏不同）。
- **部署**：`bash scripts/deploy.sh <serial>` → `BUILD SUCCESSFUL` + `Smoke: PASS`；`OLD_PID=60480 → NEW_PID=60625`。
  页面诊断里 bridge `pid: 60625` + boot `updatedAt 15:13:34Z` = 这版 HAP（基线 `08fcee2` + 我 3 个源码文件）。
- **真机对账（本轮主验收，PASS）**：`设置 → 诊断` 页 8 行 vs `bash scripts/card-metrics.sh <serial>`，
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
- **前置失败（诚实）**：设备 `<serial>` 在线但停在**重启后的密码锁屏**（`uitest dumpLayout` 有 `ScreenLockRootComponent`，画面只有锁屏通知，`text:"重启后需要输入密码"`）。所以本轮**没有真机动作**、没有 deploy、没有 backup。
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
- **占屏/占用**：醒来 `hdc list targets` = `[Empty]`（平板 <serial> 不在线）→ 本轮**无真机动作**。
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

- 醒来：设备 `<serial>` 在线（约 20h 后回来），App 在前台（`上下文` 面板开着）。**没有重新构建/部署**（按定时指令的边界）。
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

## 2026-12-03 21:00–21:10（第 N 次醒来 · 设备在线 · 载荷又被旧 zip 刷回；给 deploy.sh 加闸）

- 醒来四步全读；定时提醒里的「让卡片能点开」仍是旧话（11-29 15:06 PASS），按 `next.md` 现行路线做。
- **占用先查**：另一条鸿线 `session-231b2bc4` 正在做 scene 采集（`SceneCollector`/`SceneAggregator`/`WidgetState`/`EntryAbility`/`Index`/`module.json5` 全是它的，20:44–20:57 还在写，21:00 仍有 bash job 在跑）→ 本轮**不碰代码线、不碰屏、不部署**，只做只读设备取证 + 一个不相干文件。
- **真机取证（只读）**：拉 `bridge.log` 看每次 boot 的 `[boot-report] tools(N)`——19:02 是 40、19:21 刷回 39、20:02 回 40、**20:21 又刷回 39**，之后 20:45/20:51/20:58 三次启动全是 39；设备上 `dsh-ontology/index.js` 38285 B、`runSampling` 0 命中（新版 45100 B / 2 命中）。
  → **20:21–21:02 这 41 分钟，屏上跑的所有验收都在旧运行时上**（21:02 另一条线重打 payload 后恢复到 40，我复核过：45100 B / runSampling=2 / calendar_today=3）。
- **做了 1 件事（单文件）**：`scripts/deploy.sh` 加**载荷新鲜度闸**——zip 里 `@ohos` 插件树必须与 `host/` 源码逐字节一致（装配是 cpSync 原样拷贝，只跳过 `.map/.ts/.cts/.mts/.pdb`），不一致就 `die`，报错直接给出「重打→部署→还原」的 `hong-deploy-test.sh` 路径；另加 `--check-payload` 只读自检与 `HONG_ALLOW_STALE_PAYLOAD=1` 逃生阀。
- **验了（可复跑，证据 `.hong/evidence/deploy-guard-20261203/`）**：RED = 当前仓库 zip（`sha256=b64cb278…` 仍是 11-28）→ `--check-payload` exit 1（84 个插件文件 / 异 4 / 缺 16）；GREEN = 用 `host/` 现打的 zip → exit 0；zip 不存在 / 无 `@ohos` → exit 1；逃生阀 → 只 warn 后继续；`bash -n` OK。
- **没做（诚实）**：没有真的部署（屏被另一条线占着）；没验证「hong-deploy-test.sh 重打成功 → 闸通过」这条组合路径（要真跑一次部署）；`docs/BASE-STATUS.md` 是发布目录，**没写**（本轮只写 `.hong/`）。
- **入库**：逐文件 `git commit -o scripts/deploy.sh`（不 `add -A`，另一条线的 4 个 M + 2 个 untracked 不动）。

## 2026-12-04 01:1x（卡片端到端自动化闭环）

- **新增**：`scripts/card-e2e.mjs`（六段闸：采集 schema/事件流 → 聚合一致性（从 events 重算文案）→ 快照形状 → push 回执 → 投影白名单 → 卡面 → 隐私 → 回流）、
  `scripts/card-loop.sh`（闸 + 归因 + 可自愈失败自动补救一次 + 台账 append）、`docs/CARD-E2E.md`；`scripts/test.sh` 加 `card` 档（`all` 里也跑）。
- **验（真机 MLR-AL00，01:07-01:12）**：`bash scripts/card-loop.sh` → arkts 88 文件 PASS；设备门 10 PASS / 0 FAIL / 1 UNVERIFIED（card-face），覆盖 91%，exit 0；
  `bash scripts/test.sh card` → PASS。台账 `.hong/evidence/card-e2e/ledger.jsonl`。
- **红证（会红才算闸）**：伪造 layout（摘要与 state 不符 + 带本体禁用值）→ `card-face` 与 `privacy-scan` 双 FAIL、exit 1；红证证据只落 /tmp，不落仓库。
- **发现（平台限制）**：卡片在**负一屏**；`uitest dumpLayout`（含 `-i`/`-b`）拿不到负一屏卡片文本（独立渲染窗口），dump 到的负一屏只有搜索/服务/卡片区标题。
  → 卡面腿机器证据要求「卡片在主页」；负一屏只能 `snapshot_display` 截图人工核（01:09 截图显示卡面五段文案正确：空闲 / 过去1小时… / 记住2件事 / 「你记得我什么？」 / 内容更新于 01:06）。
- **没做/边界**：没动设备桌面（只 Home/翻页/回位）；没改 ArkTS 业务代码；未 commit。

### 01:14 更正（上一条的「平台限制」判断错了）

- 上一条写「dumpLayout 拿不到负一屏卡片文本」——**错**。01:11 那次 `bash scripts/card-loop.sh` 里 `layout-negative1.json` **抓到了全部五段文案**，
  `card-face` PASS、覆盖 100%。前两次抓不到是**空窗期**（负一屏卡片节点偶发缺失，同一页 1s 后就有），不是平台限制。
- 已修：`card-e2e.mjs` 每页 dump 失败自动 1s 后**重试一次**；判据改为「两次都没有卡片节点」。
- 教训：把「偶发」写成「平台限制」会让闸永久少一腿——**至少两次采样、间隔 >10 分钟**再下定论（AGENTS 的采样纪律）。

### 01:18 再更正（1s 重试不够）

- 01:12 那次 `card-loop` 仍是 91%（card-face UNVERIFIED）；01:15 在同一块**肉眼可见**的负一屏上连续 6 次 `dumpLayout`（含 `-i`）**都没有表单节点**，
  而 01:11 那次有（`layout-negative1.json`，62 个 text，五段文案全在）。
- 结论：负一屏卡片是否进 dump 树是**偶发**，不是「平台不支持」也不是「重试就能好」。闸据此记 UNVERIFIED（不拿截图冒充机器证据）；
  要稳定机器验，**把卡片放到主页**（主页卡片可稳定 dump）。
- 台账里保留三条真实记录：91% / 100% / 91%，这就是这个闸当前的真实行为，不修数。

### 01:36 卡面腿稳定了：dump 失败自动退到截图 OCR

- 陈景翀 01:2x：「HarmonyGo 卡片已经在主页了」——但实测 `uitest dumpLayout` 在主页/负一屏都**偶发**不含表单节点（主页 5 页扫不到「过去」，负一屏 01:11 有、01:15 连续 6 次没有）。
- **改**：`scripts/card-e2e.mjs` 加第二证据源——dump 扫描失败时自动 `snapshot_display` 截图 + 本地 Vision OCR（`scripts/ocr.swift` + `scripts/read-image.sh`，不联网），判据归一化（去空白）后与 dump 同一套断言；`--no-ocr` 可关。
- **验（01:36）**：`bash scripts/test.sh card` → **覆盖 100%（PASS 11 / FAIL 0 / UNVERIFIED 0），card（PASS）**，card-face 明细标「来源=截图 OCR」。
- 证据：`~/Downloads/harmony-card-e2e/2026-12-03T17-35-56/`。

### 05:35–05:40 卡片点击 → 自动推理 → 卡面刷新（陈景翀「当前没有自动推理生成重新刷新呀」）

- **根因**：卡片点击后 `QuickAskInbox` 只把猜测句预填进输入框（契约写死「never auto-send」）；用户看到的是「点了卡片，什么也没发生」，卡面也不刷新。
- **改**（3 文件）：
  - `model/QuickAskInbox.ets`：`push(text, autoSend)`，listener 收 `(text, autoSend)`；
  - `entryability/EntryAbility.ets`：卡片 want（`from=widget`）→ `autoSend=true`；其它入口仍只预填；
  - `pages/Index.ets`：listener 收到 autoSend → 挂起 `pendingCardAsk`，**init 尾部 hostReady 后**自动 `send()`（冷启动不会抢跑）。
- **部署**：`bash scripts/hong-deploy-test.sh <serial>`（payload 闸拒绝旧 zip；脚本重打→部署→还原 zip）。OLD_PID=4745 → NEW_PID=4878。
- **验（真机，等价卡片点击的 want）**：
  ```
  aa start -a EntryAbility -b com.qtepp.harmonygo --ps from widget --ps quickAskText '你记得我什么？'
  ```
  - `Ability opened source=widget`（05:37:32.713）
  - `QuickAskInbox: delivered to page, len=7`
  - `card-metrics`: push running（05:37:32.880）→ push idle（05:37:34.842）→ **一轮真的跑了**
  - `state.json`: `{"summary":"你好！我这儿记着的只有两条（都是你亲口说的）：","summaryKind":"answer","summaryAt":1796333854833}`
  - 卡面（`card-e2e --home --pages 5`）**dumpLayout 来源 PASS**：卡面 15 段文本与快照一致 → 卡面已刷新。
- **闸的误报修掉**：`push-chain` 原来用「±2s 内第一条 push」，短回合先命中 running 那条 → 误判 status 不一致；改成**取最近的一条**。
- **遗留**：`aggregate-consistency` 对 answer 摘要记 UNVERIFIED（不是场景形状，§5.5 自由文本契约仍未拍板）；重装后 `forms=2` 仍在、卡没丢。

### 05:40–05:45 卡片建议按「当前实时状态」自动生成并刷新（陈景翀「展现用户当前实时状态下的建议」）

- **之前**：建议是固定规则链（有日程→安排/有剪贴板→看剪贴板/有记忆→你记得我什么），状态不参与，永远停在「你记得我什么？」。
- **新增** `common/CardAdvisor.ets`：纯函数 `advise(AdviceInput)`，优先级=等确认>在跑>快没电>深夜>早间日程>通勤>日程>剪贴板>记忆>兜底；≤24 字。
- **接线**：`WidgetState.publish` 每次（状态变化 / 前台 5 分钟 / 后台 workScheduler 2 小时）调 `adviseNow()` 重算 → 存进快照 `suggest` → **去重里含 suggest**，变了就推送；`bindingData` 优先渲染 `snapshot.suggest`。
- **单测**（`entry/src/test/CardAdvisor.test.ets`，host-side）：13 条断言覆盖 10 种状态 + 长度预算 + 「同一记忆数不同时段给不同建议」；**红证**：故意写错期望值 → hvigor 报 `ERROR: Error in 等确认 > 一切…`（1 条），改回后 0 失败。
- **真机验（05:43，MLR-AL00）**：
  - `state.json` → `"suggest":"夜深了，要定明早的闹钟吗？"`（设备 05:43，夜里规则）
  - 卡面 dumpLayout → `「夜深了，要定明早的闹钟吗？」`（card-e2e card-face PASS）
  - **随状态变**：触发一轮模型调用，轮内轮询到 `running | 上一轮还在跑，点我看结果`，回合结束回到 `idle | 夜深了…`；summary 同时换成模型答案。
- **边界/取舍**：这是端侧**规则推理**（零模型调用、零 token、不引入自由文本）；LLM 生成的建议（每 N 分钟一次模型调用）需要隐藏 ACP 会话 + 成本，未做。

### 06:01 时间跨点：建议真的随「当前状态」变了（同一设备、同一版 APK）

- 05:43（hour=5）：`state.suggest="夜深了，要定明早的闹钟吗？"` → 卡面 dump 到「夜深了，要定明早的闹钟吗？」
- **06:01（hour=6，跨过夜间规则边界）**：`state.suggest="你记得我什么？"`（无日程/剪贴板空/记忆 2 条 → 落到第 ⑨ 条规则）
  - `scene.ts=2026-12-03T22:01:45Z`（06:01:45）、06:01 那次前台采集触发 publish，**建议自动重算并写入**
- 卡面 OCR（06:05，负一屏）：`HarmonyGo / 空闲 / 想帮你记，但「关键进展」具体是什么我手上没有—今… / 记住 2件事 / 内容更新于 06:01 / 「你记得我什么？」`
  → **摘要=06:01 的模型答案、建议=06:01 的状态建议，卡面确实刷新了**。
- 闸的已知不稳定：`card-face` 的 dumpLayout 扫描这次没命中负一屏卡片（OCR 兜底也只抓到前两屏就结束），但人工 `snapshot_display + read-image.sh` 一次就命中。
  下一步：把 OCR 扫描的翻页等待/顺序修稳（当前 5 次右滑 + 1.5s 仍有空窗），或在 dump 失败时直接「负一屏截图 OCR」而不做多页扫描。

### 06:26–06:45 每 N 分钟调模型写建议（陈景翀：「每 N 分钟调一次模型来写建议」）

- **架构**：隐藏 ACP 会话（`sessionNew` → 一句 prompt → 收 `agent_message_chunk` → `sessionClose`），
  **不进聊天**：`queueAcpUpdate` 里按 `adviceSessionId` 拦截，文本只进 `adviceBuffer`；60s 硬超时；同一时刻只跑一个。
  - 首条：页面就绪后 12s（若最近一条模型建议 < 半周期则不排——实测原来每次回前台都会重生成，1 分钟 2 次）。
  - 周期：`MODEL_ADVICE_INTERVAL_MS`（**生产 30 分钟**；临时改 2 分钟做真机验证后已改回）。
- **Prompt 只带派生量**：时间/运动/电量/充电/网络/日程条数/剪贴板有无/记忆条数；明确「不要引号、不要解释、不要调用工具、<18 字」。
- **仲裁**（`CardAdvisor.chooseAdvice` 纯函数 + 单测）：running/approval 永远用规则句；模型句未过期（TTL=35 分钟）优先；过期回规则。
- **清洗**：`cleanModelAdvice` 去引号、只留第一句、限 24 字；`publishModelSuggest` 同句不重复推送。
- **真机验（MLR-AL00）**：
  - 周期（2 分钟测试档）：06:35「喝杯温水，做三分钟拉伸」→ 06:36:35「趁早上没人打扰，先写下今天三件要事」→ 06:38:36「早起喝杯水，做五分钟拉伸」，
    `advice-model-run` 计数 1→2→3，每次都推送（`push forms=2`）。
  - 改回 30 分钟并重装后：状态保留 `suggestKind=model`，`advice-model-run` 25 秒内不增加（去重生效，没重复烧模型）。
  - 卡面 OCR（06:44）：`HarmonyGo / 空闲 / … / 记住2件事 / 内容更新于06:40 / 「喝杯温水，写下今天三件事」`。
- **单测**（host-side）：prompt 不含「过敏/花生」等本体值；清洗去引号/截断；仲裁四条（running、approval、未过期、过期）。
- **成本/边界**：每周期一次短模型调用（prompt ~60 字 + 输出 <24 字）；仅页面在前台时跑；`§5.5` 自由文本契约仍未拍板（建议句是模型自由文本，已过 `maskSecrets`+限长）。

## 2026-12-04 12:0x 本轮收口：场景历史 S3（白天档）+ 提案采纳状态（只读，无屏操作）

- **占用先查**：11:21–12:01 另一条线在动设备与 `host/`（`dsh-ontology/index.js` 11:32、`lib/hits.js` 11:31、build 11:35；12:00 跑 `hong-card-check --force-stop` + `uitest uiInput swipe`）→ **本轮不碰屏、不 deploy、不碰 `host/`**，只做只读量测。设备在线；HAP 未变（`updateTime` 08:01、boot 12:01:09 `tools(40)`）。
- **做了什么（1 件）**：`node scripts/hong-scene-stats.mjs` 第三次采样（S3，**白天档**）+ 读 `SceneCollector.ets` 判 `BEHAVIOR-STORE.md` §3 提案采纳状态。证据 `.hong/evidence/device-20261204/scene-stats-s3.txt`（命令与两次输出都落盘）。
- **S3 数字（12:02:51，可复跑）**：245 行 / 跨度 916.9 min / 中位 **0.8 min**、均值 3.8 min、最大 **130.1 min** / 同毫秒 0、**同秒 26**（与 S1/S2 完全相同）/ 大间隔 106 / 单行 508 B / 约 **385 行/天 ≈191 KB/天**（无上界）/ location 无效 **220/245**（89.8%）/ motion still 235、walking 8、unknown 2。
  两次连续采样 244→245（45 秒内 +1 行）＝有活跃写者，数字是「边测边涨」的，不是定值。
- **S3 的判别点（回答 02:10 那句「白天 vs 夜间」）**：按本地小时，夜间 22–06 点 159 行、白天 06–22 点 86 行；三个空窗 62.4 / 80.1 / **130.1 min**，最大空窗在本地 **08:21→10:31**。
- **提案采纳状态（对照 `docs/BEHAVIOR-STORE.md` §3，代码为准）**：
  ① **上界：未采纳**——`SceneCollector.ets:365` 明写「不截断（先积累，后续要做滑动窗口再说）」，245 行/124 KB 无上限；
  ② **同秒双写：已采纳**——`SceneCollector.ets:382`（12-03 22:1x）加「同一秒不重复写」；26 条重复**全部 ≤ 12-03 21:28:43**（最晚一条），S3 无新增 → 26 条是**历史遗留**，不是持续双写（S1/S2/S3 三次都是 26，可作为定论）；
  ③ **触发点/节拍：未采纳**——同一段注释仍写「场景快照，5 分钟一条」，实测中位 0.8 min（事件触发为主），注释与行为不符；
  ④ **双流命名：文档已写、名字未改**——`SceneCollector.ets:360-362` 已明确警告「两个文件同名不同目录」；本轮直读印证：场景流 `behavior/events.jsonl` 124 KB/245 行 vs 观测流 `ontology/behavior/events.jsonl` 720 B/5 行（同 basename 不同目录，读错会解析出假值）；
  ⑤ **location：未采纳**——仍 `lat=-999`，220/245 无效（权限已授予，室内无定位）。
- **新发现（给中台底座方向，比「采样间隔」更重）**：三个 62–130 min 空窗不是「没人用」，而是 **App 进程不在（被 force-stop / 系统挂起）时事件流直接停写**。所以现状的「时空连续行为特征」**不连续**——要当底座用，先定「后台进程存活策略 / 缺失段显式 `null` 标记」，这是数据可用性问题，不是采样密度问题。
- **附带核验（只读）**：`ontology/behavior/last-sample.json` = `{"ts":"2026-12-04T03:21:15.063Z","bucket":"2026-12-4T11","recorded":true,"reason":"recorded"}`，与观测流最后一行 `ts=…03:21:15.061Z` 一致（08:20 那轮的诚实性修复在「写成功」这一侧成立）；`operator-view.json` = `{memoryCount:2,name:"陈景翀"}`；本体仍 2 条 fact（name / allergy=花生）。
- **未验/边界**：只测不改；S3 只代表 12-04 白天这一段；`record_failed`（跳过时说真话）仍未在设备上自然出现（要「同小时已采样 + 一次 pre-step」，本轮没造）；0 屏操作、0 部署、0 代码改动。

## 2026-12-04 21:02 成功轮次 `turnFinished` 通知路径真机 PASS

- **来源**：`.hong/capabilities.md` §3.3「小缺口：只验了 turnFailed」。08:02 云端恢复后能验；不构建、不部署、不改代码。
- **做法**：预填（`--ps quickAskText`，prefill-only）→ `uitest uiInput click` 点「发送」→ 轮询 `widget/state.json` 到 `running` 立刻 Home → 后台回合成功结束 → 下拉通知中心 → 点通知。
- **证据**（`.hong/evidence/device-20261204/turnfinished/`）：21:02:14 云端一步 `deepseek-official/deepseek-flash, out=292, n=0`；21:02:17 `push idle`（后台 turn/end）；通知中心「回答已完成」+正文（JPEG + dumpLayout + OCR 三件同刻）；21:02:47 点击 → `{"event":"open","source":"notification"}` + hilog `Ability opened source=notification`。
- **附带发现**：通知正文 = 模型答案原文（`maskSecrets` 只遮凭据样式），本轮含「对花生过敏」→ 通知中心/锁屏是另一种自由文本旁路，`RESTRICTED-VIEW.md` §5.5 未覆盖；已写进 docs/OS-INTEGRATION.md §9 待拍板。
- **踩坑**：`snapshot_display` 不带 `-t jpeg` 报 `filename invalid`。

## 2026-12-05 12:0x 本轮收口：卡面「找不到」的真因是**设备锁屏**——不是卡片被移走（探测器已加屏幕/锁屏闸）

- **真机证据**（`.hong/evidence/device-20261205-cardwake/evidence.md`，命令可复跑）：
  - `PowerManagerService` → `Current State: SLEEP`（OverrideTimeout=10000ms）；
  - `hidumper -s FormMgr -a -r` → **两张 HarmonyGo 卡都还绑着**：`105636407=DESKTOP`、`1253384991=NEGATIVE_SCREEN`，
    熄屏时都是 `INVISIBLE/RECYCLED`；`-v com.qtepp.harmonygo_100_0` → `hasFormVisible [0]`；
  - `power-shell wakeup` 后 `uitest dumpLayout` 根节点是 **`LockRootComponent`/`LockWidgetView`**，
    同刻截图 OCR 读到锁屏（「现在时间 12:04 / 12/05 星期六 / 下班倒计时」）→ **唤醒只到锁屏，桌面没加载**。
    之前几轮「7 条路径 + OCR 都没找到」扫的就是这一屏。
  - 锁屏时 App 也拉不起来：`aa start` → `Error Code:10106102 The device screen is locked …`（系统行为，解锁后正常）。
- **做了**（单文件 `scripts/hong-card-check.mjs`，29 项 selftest，164+/4-）：
  ① 新增 `parsePowerState`（熄屏判断，含 `OverrideTimeout`）与 `parseFormLocations`（卡片落位 DESKTOP/NEGATIVE_SCREEN）；
  ② 熄屏时**不再盲翻**：无 `--wake` 直接报「熄屏，launcher 不渲染卡片」；有 `--wake` 则唤醒→验→**还原超时并重新熄屏**
     （本机 override=10s，不拉长会验到一半就睡）；
  ③ 认出锁屏立即停（dump 的 `LockRootComponent` 或 OCR「现在时间…」）→ 报「需要陈景翀解锁」，不再白扫 7 页；
  ④ 修自己踩的坑：`hidumper -a -r` 的 `RunningFormInfo` 表头**只出现一次**，按表头切块只会解析出第 1 张卡；
     改成按 `FormId [` 切，selftest 用「单表头 + 双 block」锁死（29 项里的 2 项）。
- **验了**：`node scripts/hong-card-check.mjs --selftest` → `✓ 29 项断言通过`；
  `--no-nav`（熄屏）→ `未验 屏幕熄屏…请加 --wake` exit 2；
  `--wake` → `屏幕：AWAKE` / `已唤醒 → AWAKE` → `未验 锁屏…` exit 2（第一步即停，不再 7 步）；
  `bash scripts/hong-base-check.sh` → **底座离线验收 23 项全绿**；收口时设备已还原（SLEEP、OverrideTimeout=10000）。
- **未验**：桌面/负一屏**卡片画面**（要解锁，凭据在陈景翀手里；仪器只走到锁屏这一层）；卡面 `memoryLabel` 同刻判别；失败关闭反例。
- **边界**：不尝试解锁、不动 `docs/`（发布目录）、不改别人的线；本轮只改一个脚本 + `.hong/` 与证据。

## 2026-12-06 21:00–21:03 独立复核（21:00 槽已被 session-231b2bc4 交付 de96c1f，不重复交付）

- **背景**：21:00 同一槽两条线醒来。`session-231b2bc4` 21:00:51 已交付 `de96c1f`（修好 `hong-card-check --no-nav` 语义 = 什么都不动；卡面真机 PASS）。
  按「同槽重复醒来先看 `git log` 再决定」的规矩，本轮不重复交付，改为**独立复核**。
- **复核（全部可复跑）**：
  ① `git show --stat de96c1f` → 4 文件（1 脚本 + 3 文档），没碰红线文件（zip / 签名 / AGENTS.md / 发布内容）；
  ② `bash scripts/hong-base-check.sh` → **29 项全绿**；
  ③ `node scripts/hong-card-check.mjs --no-nav` → `PASS 非白名单词表 0 命中` / exit 0；三条卡面文案与对方一致：
     `记住2件事 / 内容更新于 20:32 / 过去1小时：一直待着，`；
  ④ **目视原图**（不是转述 OCR）：`.hong/evidence/device-20261206-card-review-21.jpeg` —— 桌面第 2 页卡片可见，
     「记住 2 件事」== 投影 memoryCount=2，花生/过敏/allergy/王芳/relation 在画面 0 处；
  ⑤ **非侵入性反证**：跑前跑后 App pid 都是 **23897**（`pidof`）→ `--no-nav` 真的没 force-stop / 没重启 App。
- **顺带纠正一处口径**：脚本打印「App 窗口在前台，OCR 可能混入 App 内容」是**误报**（`aa dump -l` 全 `#BACKGROUND`），
  但这一行会让人以为 PASS 存疑——建议卡片线按 `aa dump` 的 `#FOREGROUND` 判，不用「App 在跑」猜。
- **结论**：`de96c1f` 自述成立；卡面线（投影 → 写入 → 卡片读 → 屏幕渲染 → OCR/目视）全链路真机 PASS，**独立复核通过**。
- **证据**：`.hong/evidence/device-20261206-card-review-21.txt`（命令 + 输出 + 目视记录）。

## 2026-12-07 12:05 本轮（第 7 次醒来，定时 self-build）

- 读到 08:05 的巡检口径：last-sample >2h 才 aa start；先读设备（93 行，停 3h 在 bucket 9）。
- 主产出：**卡片近 7 天窗口被真数据区分**（判据「窗口数必须 < 全量」达成）——
  台账跨度 7.83 天，打开 359/473（排除 114）、推送 653/675（排除 22），独立重算与脚本逐数相等；
  排除项 = 首日测试期点击。产品口径从「10%（含测试）」改为可报「近 7 天 8%」。
  证据 `.hong/evidence/device-20261207-7d-window.txt`；`.hong/capabilities.md` §3.3 已改。
- 顺手：`aa start` 后 40 秒观测 93→95 行、bucket `2026-12-7T12` recorded（第 3 次复现「一次 aa start ≈ 一拍」）。
- 未动：`docs/`（本轮唤醒明确说发布目录不写）、任何代码、别人文件。
- 未验：设置→诊断页面上的 7 天数字（需 UI 导航 + OCR 同刻对照）。
