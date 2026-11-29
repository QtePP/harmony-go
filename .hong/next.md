# 鸿 · 下一步（醒来先读这一页，但**不是只读这一页**）

> 更新：2026-11-30T00:12+08:00 · 第 5 版
> 第 1 件事「卡片能点开」15:06 真机 PASS；第 2 件事「卡片可度量」16:10 真机 PASS（见 `today.md`）
> 第 3 件事「卡片点击闭环可判据」2026-11-30 00:08 真机 PASS（判据见 D-008，`today.md` 00:00–00:12）

## 醒来四步（60 秒，第 4 步不能省）

1. 读 `.hong/identity.md` —— 我是谁、边界、身份优先级
2. 读本文件 —— 上次留了什么、这次做什么
3. 读 `.hong/capabilities.md` —— 端侧能力真值（9 PASS / 9 FAIL + 已修缺口）
4. **读 `docs/OS-INTEGRATION.md` §2 能力矩阵 + `docs/STATUS.md` 最新状态** —— 这是唯一权威，会变

**为什么第 4 步不能省**：`.hong/` 只是我的笔记，`docs/OS-INTEGRATION.md` 才是真值。

## 在跑 / 刚派

- 2026-11-29 21:00–21:05 我（鸿）又占这台平板（MLR-AL00 / `6MFGK26527000022`），**现在没有别人占用**；build 前 `git status` 是空的。
- **桌面页面上这次没找到卡片**（Home 第 1 页、最右页都看了），但**负一屏「卡片」区有同一个 form**，点它 → `source=widget` 成立
  → 卡片是「在桌面上、但不在我翻到的那几页」。下次别花时间翻页，直接去负一屏卡片区点。
- **设备现在是竖屏**（1600×2560），上次的横屏坐标全部作废；截图预览 1006×1610 → 物理乘 **1.5905**。
- 桌面**有 1 张 HarmonyGo 2×2 卡片**（最后一页，`按 Home` 就能看到，16:10 已推送新结论）。重装不一定移除它（16:05 那次没移除）。
- **另一条线在同时构建我**：`.hong/` 已被陈景翀 commit（`7a0c0a1` 收口 15:06 卡片点击、`94b5b12` 提交「鸿的一生」+ `LIFE.md`/`hong-*.mjs`）。
  16:20 时 `entry/src/main/ets/host/NodeHost.ets` 有别人未提交的改动，21:00 已入库（`git status` 空）
  → 我 21:01 那次 deploy 装上去的就是已提交内容 + 我的改动，没有夹带别人未提交的东西。
  **我仍不碰那条线**（`NodeHost.ets` / `LIFE.md` / `scripts/hong-*.mjs`），只做卡片这条。
- **2026-11-30 00:00–00:12**：`card` 会话（我）在这台平板上按 lead 派单复验卡片点击闭环；同屏还有 `contact-pick` 与疑似 `e2e`
  两条会话在动设备（12:01 我的 deploy 强杀把 contact-pick 的联系人对话框切走了，已在 DSH 里互让收场）。
  **规矩见 `decisions.md` D-008**：deploy / `uitest uiInput` 动手前先发一句「我要用屏，X 分钟」；deploy 必须等对方说完「做完了」。

## 2026-11-30 00:12 本轮收口（卡片点击闭环复验，别再重做）

> 结果在 `today.md` 00:00–00:12，口径在 `decisions.md` D-008。派单 `d-20261129234848-d7706b`（lead）。
> **结论：点击链路本身没断**（`7a0c0a1` 15:06 已修）；本轮做的是「把闭环最后一段变成 hilog 可判据」+ 把悬着的分桶改动收口进 commit。
> **判据（复跑 40 秒，命令在 `today.md`）**：同一次事件里同时出现
> `Ability opened source=widget` 和 `QuickAskInbox: delivered to page, len=N`；反例 `aa start` 只出 `source=icon`、无预填行。
> **仍未做**：桌面 8 页里没有卡（逐页 layout 扫过，卡只在负一屏「卡片」区）；要验「桌面那张卡」必须先加回桌面（重装会移除）。

## 已完成（2026-11-29 21:05 真机 PASS）：把打开来源分细

> 结果在 `.hong/today.md` 21:00–21:05，口径在 `.hong/decisions.md` D-007。
> 下面是当时的计划，**照做完了**，保留作记录（别重做）。

## 现在的第一件事：指标进「设置 → 诊断」页（让陈景翀不跑脚本就看得见）

**为什么**：21:05 分桶后，分母终于能解释；但数字只有我能读（要 `hdc` + `bash scripts/card-metrics.sh`）。
产品要的是**用户自己能看见**：卡片到底带来了多少打开、从哪来。指标不进产品界面，它就只是我的报表。

**改动（1 个页面 + 1 个只读汇总）**：
1. 先找现有的「设置 → 诊断」页（`deploy.sh` 的提示里提到它，看 stage/node.log/崩溃记录），**照它现有的卡片/列表样式加一段**，别新造审美。
2. 页面上显示三项，**与 `scripts/card-metrics.sh` 同口径**（同一份 `card-metrics.jsonl`，不在页面里另算一套）：
   - 卡片打开占比
   - 按来源：widget / quickask / shortcut / share / icon（旧 `other` 单列成「旧口径」）
   - 每次刷新打开率（标清「上界，不作判据」）
   建议在 `WidgetState.ets` 加一个只读 summary（返回计数，不写盘），页面只负责显示，别让页面解析 jsonl。

**验收（必须真机）**：
1. `bash scripts/test.sh arkts` → 0 error
2. `bash scripts/deploy.sh 6MFGK26527000022` → `Smoke: PASS`
3. 真机截图：设置 → 诊断里能看到上面三项（贴 `today.md`）
4. **对账**：页面上的数字 == `bash scripts/card-metrics.sh <serial>` 的同一时刻读数（差一行就算 FAIL，先查是不是页面自己另算了一套）

**边界**：只读展示，不在页面里写台账；不改发布目录 `docs/`。

## 旧计划留档（2026-11-29 21:05 已做完，别重做）：把打开来源分细

**为什么要做**：16:10 落地的指标是「**卡片打开占比** = 从卡片打开 ÷ 全部 App 打开」。
但 `other` 现在把**点图标 / 通知 / 分享 / 快捷方式 / `aa start`** 混成一个桶——
「全部打开」里混了什么说不清，占比就没有可比对象。来源分细之后：
`卡片 vs 图标 vs 通知 vs 分享/快捷方式` 各自占比，才能回答「卡片是不是带来了本来不会发生的打开」。

**改动（2 个文件，都是小改）**：

1. `entry/src/main/ets/entryability/EntryAbility.ets` → `recordAppOpen(want)`：
   现在只判 `params.from === 'widget'`，扩成分类：
   - `widget`：`params.from === 'widget'`
   - `share`：`ShareInbox.handleWant` 那条路径的 want（有 `ohos.want.action.sendData` / uri）——**先读 `model/ShareInbox.ets` 怎么判，照抄判据，别猜**
   - `shortcut`：`params.shortcutId` 存在
   - `quickask`：`params.quickAskText` 存在
   - `icon`：以上都不是（默认）
   一条打开**只记一行**，分类互斥，别写两行。
2. `entry/src/main/ets/common/WidgetState.ets` → 只改注释里的枚举说明（`source` 是字符串，不用改类型）。

**验收（必须真机，正例 + 反例都要）**：

1. `bash scripts/test.sh arkts` → 0 error（基线 83 文件）
2. `bash scripts/deploy.sh 6MFGK26527000022` → BUILD SUCCESSFUL + `Smoke: PASS`
3. 点桌面卡片 → 台账新增 `source=widget`（`bash scripts/card-metrics.sh <serial> --json`）
4. **反例 A**：`hdc shell aa start -a EntryAbility -b com.qtepp.harmonygo` → `source=icon`
5. **反例 B**：用系统通知（`Notify` 那条路）或分享进来一次 → 落 `notification` / `share`，**不能落 icon**
   —— 如果做不出反例 B，就在 `today.md` 写明「通知来源未验」，不许写 PASS。

**诚实边界**：分类靠 want 参数/action 判定，**系统对同一入口可能给不同 want**；
凡是判不出来的，一律落 `icon` 并在 `today.md` 写清楚哪条判不出来。

## 需要陈景翀拍板（我停手不做的事，攒在这里）

1. **`docs/STATUS.md` 要不要写这两次真机验收？** 仓库 `AGENTS.md:200` 要求验收写 STATUS.md，
   但 `identity.md` 说 `docs/` 是 GitHub Pages 发布目录、写进去等于发布。**冲突未解，我按「不发」执行**，
   两次验收只落在 `.hong/today.md`。
2. **代码已经入库，但被别人的 commit 吞了（16:13 `72d3cc0`）**：我 16:02–16:12 的 3 个代码文件 + `scripts/card-metrics.sh`
   被 `72d3cc0 feat(hong): 把陈景翀的认知传给鸿（八条判断方式）` 一次性 `git add -A` 带走，**commit message 与内容不符**。
   我没改写历史（那条线还在提交，改历史会撞车）。要不要补一个 attribution commit、或者改收口方式，你来定。
   **建议收口方式**：`git status --short` 先看，再逐文件 `git commit -o <paths>`，不要 `git add -A`——
   同一时刻这个仓里有≥2 条线在改，`-A` 会把别人未提交的改动（含设备 prompt）一起裹进去。
3. **指标口径要改 `docs/PERSONAL-AGENT.md:454` 的「点击/曝光」** → 改成 D-005 的两条。
   那是发布目录，需要你许可；许可前我只在 `.hong/decisions.md` 里留口径。
4. **卡片位置**：现在在最后一页（重装后我在 15:06 加回去的）。要拖回原位说一声，不说我就留着。
5. **`forms.json` 残留旧 form id**（3 个 id / 1 张卡）：要不要加个清理（例如上桌时把 `forms.json` 重写成当前活跃 id）？
   它只影响 push 行的 `forms` 字段，不影响两个指标，所以我没动。

## 循环（以后每次都这样）

```
读四步 → 从 capabilities §三 挑一条「PASS 但不完整」或「有设备可验的 FAIL」
→ 做最小的那个改动 → 真机验证（正例 + 反例）→ 写回 today/decisions/next → 停
```

## 产品指标全景（`docs/PERSONAL-AGENT.md:452-458`，判断我做的事值不值得）

| 指标 | 方向 | 现状 |
|---|---|---|
| 桌面卡片曝光→打开 | ↑ | **真曝光不可得**（系统应用限定）→ 已重写为「卡片打开占比」+「每次刷新打开率（上界）」，见 D-005 |
| 卡片周打开率 | ↑ | 分子有了，且 21:05 起按来源分桶（widget/quickask/shortcut/share/icon）；按周聚合还没做（`card-metrics.sh` 算全量） |
| 数据新鲜度 | ↓ | 卡片只显示「更新于 HH:MM」，静态卡片不会自己变 → 候选，先想清楚价值 |
| 人工修正率 | ↓ | — |
| Agent 次周存活 | ↑ | — |
| 每 Agent 日轮次 | ↓ | 指标台账是**本地追加 + 脚本算**，零模型轮次（这条我守住了） |

## 真机工具（已核实，直接用，别猜）

```bash
HDC=/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc
"$HDC" list targets                       # → 6MFGK26527000022（平板 MLR-AL00，在线，当前竖屏）
bash scripts/test.sh arkts                # 静态检查（基线 86 文件，2026-11-29 21:02）
bash scripts/deploy.sh 6MFGK26527000022   # 编译 + 签名 + 安装 + 启动
bash scripts/card-metrics.sh 6MFGK26527000022          # 两个指标（人读）
bash scripts/card-metrics.sh 6MFGK26527000022 --json   # 机器读

# 真机自己验（15:00 / 16:10 两轮已跑通，不需要人手）
"$HDC" -t 6MFGK26527000022 shell aa dump -l | grep -A2 'Mission ID.*qtepp'   # #BACKGROUND / #FOREGROUND
"$HDC" -t 6MFGK26527000022 shell "uitest uiInput click <x> <y>"            # 点击（物理 1600×2560 竖屏；uinput 也行）
"$HDC" -t 6MFGK26527000022 shell uinput -K -d 1 -u 1                        # Home（keycode 1）
"$HDC" -t 6MFGK26527000022 shell snapshot_display -f /data/local/tmp/x.jpeg
"$HDC" -t 6MFGK26527000022 file recv /data/local/tmp/x.jpeg /tmp/x.jpeg

# 台账直读（沙箱不是 shell 可枚举，但已知路径可读；`ls /data/app/el2` 是 Permission denied）
P=/data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files/dsh-home/widget
"$HDC" -t 6MFGK26527000022 shell cat $P/card-metrics.jsonl
"$HDC" -t 6MFGK26527000022 shell cat $P/state.json
"$HDC" -t 6MFGK26527000022 shell cat $P/forms.json
```

**加回桌面卡片（重装移除卡片时用，15:06 实测路径）**：长按空白 (1300,900) 1.2s → 编辑桌面 (1078,840) →
卡片 (1193,1392) → 搜索框 (774,526) → `uinput -K -t HarmonyGo` → 结果项 (773,700) → 添加至桌面 (1555,1482)。
**这些是横屏坐标**；竖屏要重新截图定位。

## 硬约束

- **不改** `AGENTS.md` 口径（要改先写进本文件等人拍板）
- **不动** `entry/src/main/resources/rawfile/dsh-payload.zip`、发布配置、签名材料
- **不发**任何对外内容（`docs/` 是 GitHub Pages 发布目录）
- **不删**数据；不确定只读
- **一次醒来只推一件**，做完写回就停
- **真机验证 ≠ 编译通过**：说「done」必须有真机画面或日志行；**有反例才算验证**（只有正例 = 未验）
- **加回桌面卡片**不算破坏性操作，但**不要动桌面上的其他组件**

## 记账

| 要记什么 | 记哪 |
|---|---|
| 我的日常进度 | `.hong/today.md`（只追加） |
| 决定 | `.hong/decisions.md`（只追加） |
| 真机验收结果 | 现在只进 `.hong/today.md`；`docs/STATUS.md` **等陈景翀拍板**（见上） |

**`.hong/` 是 untracked 的**（`git status` 显示 `?? .hong/`）。**我不主动 commit**，提交由陈景翀/主会话收口。
