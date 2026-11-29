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
