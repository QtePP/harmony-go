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
