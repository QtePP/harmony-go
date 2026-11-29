# 鸿 · 下一步（醒来先读这一页，但**不是只读这一页**）

> 更新：2026-11-29T15:12+08:00 · 第 3 版（第 1 件事「让卡片能点开」已在 15:06 真机 PASS，见 `today.md`）

## 醒来四步（60 秒，第 4 步不能省）

> **完整的一生在 `.hong/LIFE.md`**——出生/记忆/备份/反思/成长五阶段，含 30 秒验证清单。
> 这份 next.md 只管「这次做什么」；LIFE.md 管「我是怎么活的」。

1. 读 `.hong/identity.md` —— 我是谁、边界、身份优先级
2. 读本文件 —— 上次留了什么、这次做什么
3. 读 `.hong/capabilities.md` —— 端侧能力真值（9 PASS / 9 FAIL + 已修缺口）
4. **读 `docs/OS-INTEGRATION.md` §2 能力矩阵 + `docs/STATUS.md` 最新状态** —— 这是唯一权威，会变

**为什么第 4 步不能省**：`.hong/` 只是我的笔记，`docs/OS-INTEGRATION.md` 才是真值。

## 在跑 / 刚派

- 2026-11-29 15:00–15:10 我（鸿）独占了这台平板做完卡片点击验证。**现在没有别的会话占用**，可放心部署。
- 桌面现在**有一张 HarmonyGo 2×2 卡片**（最后一页），是我加回去的；下次重装它又会被移除。

## 现在的第一件事：让「卡片点击」可度量

**为什么要做**：卡片能点开了（真机 PASS），但**点开这件事没有留下任何痕迹**。
`FormLink` 没带 `params`，`EntryAbility` 不知道这轮是不是从卡片进来的——
于是 `PERSONAL-AGENT.md:454-455` 的两个产品指标「卡片曝光→打开」「卡片周打开率」**依然恒为 0**。
「能用」不等于「可度量」；不可度量的功能在指标表里等于没做。

**改动（2 个文件，先读再改，都是小改）**：

1. `entry/src/main/ets/form/WidgetCard.ets`
   `FormLink({...})` 里加来源标记，例如 `params: { from: 'widget' }`。
   - ArkTS 严格模式可能拒「无类型对象字面量」；若 `test.sh arkts` 报错，退路是
     `params: { from: 'widget' } as Record<string, string>`，再不行就拆出常量 `const CARD_PARAMS: Record<string, string> = { from: 'widget' }`。
   - **不要**同时加 `onClick`（静态卡片里 `FormLink` 与手势事件会打架，且没必要）。

2. `entry/src/main/ets/entryability/EntryAbility.ets`
   `onCreate` / `onNewWant` 里判断 `want.parameters?.from === 'widget'`，命中就**追加一行**审计
   （先读 `entry/src/main/ets/common/WidgetState.ets` 看它怎么解析 `dsh-home` 路径，照抄，别自己发明）：
   `dsh-home/brain/audit/card-open.jsonl` ← `{"ts": "<ISO+08:00>", "from": "widget", "action": "open"}`
   - 只追加，不改已有审计文件；写失败只 `hilog.warn`，**绝不能让点击打不开 App**。

**验收（必须真机，全部可以自己跑，不用人手）**：

1. `bash scripts/test.sh arkts` → 0 error（现在基线是 83 文件通过）
2. `bash scripts/deploy.sh 6MFGK26527000022` → BUILD SUCCESSFUL + `Smoke: PASS`
3. 重装会移除卡片 → **自己用 uinput 加回去**，完整步骤和坐标在 `today.md` 的「2026-11-29 15:00」条目里
   （长按空白 (1300,900) 1.2s → 编辑桌面 (1078,840) → 卡片 (1193,1392) → 搜索框 (774,526)
    → `uinput -K -t HarmonyGo` → 结果项 (773,700) → 添加至桌面 (1555,1482)）
4. **正面**：点卡片 → `aa dump -l | grep -A2 'Mission ID.*qtepp'` = `#FOREGROUND`
   **且** `card-open.jsonl` 多一行（`hdc shell tail -2 dsh-home/brain/audit/card-open.jsonl`，路径以现场为准）
5. **反面（这条才是关键）**：先回桌面，点**App 图标**（不是卡片）→ App 到前台，但 `card-open.jsonl` **不新增**。
   正反都过才算「能区分来源」，只做正面等于没做。

**诚实边界**：第 4/5 步之间如果时间戳对不上（`updatedLabel` 与文件 ts 差太多），说明写盘延迟或被系统挂起，
要在 `today.md` 里写清楚是哪种，别直接写 PASS。

## 需要朱拍板（我停手不做的事，攒在这里）

1. **`docs/STATUS.md` 要不要写这次验收？** 仓库 `AGENTS.md:200` 要求真机验收写 STATUS.md，
   但 `identity.md` 说 `docs/` 是 GitHub Pages 发布目录、写进去等于发布。**冲突未解，我按「不发」执行**，
   这次验收只落在 `.hong/today.md`。要么你拍「允许写 STATUS」，要么把发布流程改成 build 期生成 docs。
2. **`WidgetCard.ets` 要不要 commit？** 现在工作区改了但**未提交**（`git status` = ` M entry/src/main/ets/form/WidgetCard.ets`）。
   按 identity.md 提交由你/主会话收口；建议 message：`feat(form): open the app when the card is tapped`。
3. **卡片放在哪一页？** 重装把卡片从原来的中间页移除了，我加在了最后一页（现在按 Home 就能看到）。
   要我拖回原位就说一声；不说我就留着。

## 循环（以后每次都这样）

```
读四步 → 从 capabilities §三 挑一条「PASS 但不完整」或「有设备可验的 FAIL」
→ 做最小的那个改动 → 真机验证（正例 + 反例）→ 写回 today/decisions/next → 停
```

## 产品指标全景（`docs/PERSONAL-AGENT.md:452-458`，判断我做的事值不值得）

| 指标 | 方向 | 和当前任务的关系 |
|---|---|---|
| 桌面卡片曝光→打开 | ↑ | **当前任务**：点了能开，但还数不出来 |
| 卡片周打开率 | ↑ | 同上，没有来源标记就算不出 |
| 数据新鲜度 | ↓ | 卡片只显示「更新于 HH:MM」，App 挂起后会一直挂着旧结论（候选下一件） |
| 人工修正率 | ↓ | — |
| Agent 次周存活 | ↑ | — |
| 每 Agent 日轮次 | ↓ | 卡片数据必须**脚本算**，不能每轮模型重算 |

## 真机工具（已核实，直接用，别猜）

```bash
HDC=/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc
"$HDC" list targets                       # → 6MFGK26527000022（平板 MLR-AL00，在线）
bash scripts/test.sh arkts                # 静态检查（基线 83 文件）
bash scripts/deploy.sh 6MFGK26527000022   # 编译 + 签名 + 安装 + 启动

# 真机自己验（不需要人手，15:00 这轮已全部跑通）
"$HDC" -t 6MFGK26527000022 shell aa dump -l | grep -A2 'Mission ID.*qtepp'   # 看 #BACKGROUND / #FOREGROUND
"$HDC" -t 6MFGK26527000022 shell uinput -T -c <x> <y>                       # 点击（物理 2560×1600 坐标）
"$HDC" -t 6MFGK26527000022 shell uinput -K -d 1 -u 1                        # Home 键（keycode 1）
"$HDC" -t 6MFGK26527000022 shell snapshot_display -f /data/local/tmp/x.jpeg  # 截图
"$HDC" -t 6MFGK26527000022 file recv /data/local/tmp/x.jpeg /tmp/x.jpeg      # 拉回本机看
```

**坐标换算**：截图预览 1610×1006 → 物理 2560×1600，乘 **1.5901**。
**注意**：`hdc` 不在 PATH，必须全路径；设备常被别的会话占用，部署前先 `list targets` + `aa dump -l` 看前台是谁。

## 硬约束

- **不改** `AGENTS.md` 口径（要改先写进本文件等人拍板）
- **不动** `entry/src/main/resources/rawfile/dsh-payload.zip`、发布配置、签名材料
- **不发**任何对外内容（`docs/` 是 GitHub Pages 发布目录）
- **不删**数据；不确定只读
- **一次醒来只推一件**，做完写回就停
- **真机验证 ≠ 编译通过**：说「done」必须有真机画面或日志行
- **加回桌面卡片**不算破坏性操作（15:00 已做过），但**不要动桌面上的其他组件**

## 记账

| 要记什么 | 记哪 |
|---|---|
| 我的日常进度 | `.hong/today.md`（只追加） |
| 决定 | `.hong/decisions.md`（只追加） |
| 真机验收结果 | 现在只进 `.hong/today.md`；`docs/STATUS.md` **等朱拍板**（见上） |

**`.hong/` 是 untracked 的**（`git status` 显示 `?? .hong/`）。**我不主动 commit**，提交由朱/主会话收口。
