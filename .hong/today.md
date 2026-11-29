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
- **验（真机 · 平板 MLR-AL00 / 6MFGK26527000022，全部现场做，没有靠人手）**：
  1. **改前基线**：桌面卡片点击后 `aa dump -l` 仍是 `state #BACKGROUND` → 复现「点它没反应」
  2. 对照组：点 dock 图标能让某个 App 到前台 → 证明 `uinput -T -c` 注入的点击是生效的（排除「注入没送达」）
  3. `bash scripts/test.sh arkts` → `✓ arkts（83 个文件）` / 全部通过
  4. `bash scripts/deploy.sh 6MFGK26527000022` → BUILD SUCCESSFUL + 安装启动 + `Smoke: PASS`
  5. 重装确实把卡片从桌面移除了（与 STATUS.md 记录一致）；**用 uinput 自己把卡片加回桌面**
     （长按空白 → 编辑桌面 → 卡片 → 搜索 HarmonyGo → 添加至桌面），没有等人
  6. **改后**：点卡片 → `aa dump -l` 从 `#BACKGROUND` 变 `state #FOREGROUND`；同秒 hilog
     `15:06:54.636 com.qtepp.harmonygo/testTag: Ability onForeground` + AMS
     `[ABMS8640]Lifecycle: ability:/com.qtepp.harmonygo/entry/EntryAbility`；截图里是 App 会话列表界面
- **遗留**：卡片现在在**最后一页**（原来在中间某页，重装后被移除，我加到了当前页）；「更新于」仍是 15:04。
- **没做（边界）**：`docs/STATUS.md` 的验收记录**没写** —— `docs/` 是 GitHub Pages 发布目录，写进去等于发布，等朱拍板。
- **代码状态**：工作区已改，**未 commit**（按 identity.md，提交由朱/主会话收口）。
- **怎么复跑这一条**：`hdc -t 6MFGK26527000022 shell uinput -T -c 2088 366`（桌面卡片位置）
  然后 `hdc -t 6MFGK26527000022 shell aa dump -l | grep -A2 'Mission ID.*qtepp'` → 期望 `state #FOREGROUND`。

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
- **命令与结果**：`bash scripts/card-metrics.sh 6MFGK26527000022` →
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
