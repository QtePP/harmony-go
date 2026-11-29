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
