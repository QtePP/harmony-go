# HarmonyGo 验收闸地图（三道闸的职责边界与判读）

> 2026-11-30 00:27 立。起因：`truth-sync` 的下一刀建议「把新鲜度闸接进 `e2e-acceptance.mjs` 的绿判定」——
> **我不接**，理由见 §3。这份文件把三道闸的边界写死，避免下一个人再想把它们串成一个。

## 1. 三道闸（各管一件事，各自红各自修）

| 闸 | 命令 | 验什么 | 退出码 | 失败时该看哪 |
|---|---|---|---|---|
| **产品** | `node scripts/e2e-acceptance.mjs` | 这台设备上的产品对不对：装得上 / 跑得通 / 能感知 | 0 绿 ｜ 1 有 FAIL ｜ 2 覆盖不足 ｜ 3 无设备 | `report.md` 里那条 FAIL 的「判据」列 |
| **记录** | `node scripts/status-freshness.mjs` | 验收记录有没有跟上代码：STATUS 最新时间 vs git HEAD | 0 新鲜 ｜ 1 过期 ｜ 2 无法判定 | 补 `docs/STATUS.md`，**不是**补时间戳 |
| **代码** | `bash scripts/test.sh arkts` / `unit` / `local` | 静态检查、单测、覆盖率 | 0 / 非 0 | 编译或测试的第一条 ERROR |

**统一入口**：`bash scripts/test.sh all` = `unit → tla → arkts → local → ohosTest → e2e`（闸在最后）。
`ohosTest` 若装了新 build，e2e 的 `ensureReady` 会等 pid + bridge-status，慢几秒是正常的。

## 2. 基线（合入门，不是闸）

| 指标 | 基线值 | 为什么它是合入门 |
|---|---|---|
| `arkts` | **86/86 文件**（`find entry/src -name '*.ets' \| wc -l` = 86，全量非抽样） | 少了就是文件被删/没被检查到 |
| `payload` zip | **100,954,484 B**（解包树 333,965,756 B / 32,292 files） | 字节漂移必须先读 `.build/payload-measure.json` 的 `topDirs` 定位哪棵树胖了，再判断是否误伤 |
| `hygiene` | PASS（371 个受版本控制文件） | — |

**解包墙钟（9003→10742ms，+19%）不作判据**——字节完全一致而耗时波动，是机器状态不是代码状态。

## 3. 为什么不把「记录闸」接进「产品闸」（推翻一个看起来合理的建议）

`truth-sync` 建议：e2e 转绿前先检查 STATUS 新鲜度。听起来对，实际是**把两个不同类别的失败揉进一个红灯**：

- e2e 红 → 人应该去查**产品/设备/构建**
- 新鲜度红 → 人应该去**补记录**
- 一旦串起来：文档落后会让产品验收变红，**人跑去看产品，找不到原因**（因为产品是对的），最后多半去改文档了事——而真正的产品问题反而被这个假红掩盖。

**判据：一个闸只能有一个失败原因类别。** 红灯必须能指向唯一行动；混两类就是「红灯没有指向」，比没有红灯更糟。
**正确形态**：两条独立 job 并列跑，各自红各自修。CI 里加一行 `node scripts/status-freshness.mjs` 即可，不需要 e2e 知道它的存在。

## 4. 三件必须人工的待办（带判据，不需要问任何人）

| # | 事 | 3 步 | 判据（机器可判） |
|---|---|---|---|
| 1 | **技能市场真分享一次**（`46c28e9` 唯一缺口） | 手机分享一个 SKILL.md 给鸿 → 看设备 `.import.log` → 看技能目录 | `.import.log` 出现 `installed/kept/unchanged` 三态；`dsh-home/skills` 出现 `weekly-report` |
| 2 | **桌面页那张卡**（负一屏已验，桌面未验） | 桌面长按空白 → 卡片 → 搜 HarmonyGo → 选 2×2 添加 → 回桌面点它 | hilog **同时**出现 `Ability opened source=widget` 与 `QuickAskInbox: delivered to page`；`widget/card-metrics.jsonl` 新增一行 `source=widget` |
| 3 | **两张卡片的视觉证据**（`88ef4b9`/`19b141d`） | 触发一次卡片发布 → `uitest dumpLayout` → 截图 | `state.json` 字段与卡片上文字逐字一致（日程数 / 记忆数），截图与 dump 同刻 |

**缺证据时不许写成 PASS**——4 个 UNVERIFIED 就是这么留的（`docs/STATUS.md` 补账块）。补的时候把新证据追加一行，不要改历史行。

## 5. 证据锚的等级（同一件事有多个证据源时选哪个）

```
落盘台账 / git log -S / 文件 sha256   ← 不会滚，首选
截图                                  ← 会被覆盖、可裁剪，次选（须与 dump 同刻）
hilog / 临时日志                      ← 会轮转，只当「当场读数」，不当档案
```

实例：判「设备上跑的是哪份源码」，用 `updateTime 1795968152535 ⇔ 源码 3c95763 ⇔ 台账 source 桶`，
而不是 hilog 里那行 `delivered to page`（缓冲区已滚掉，`hilog -x` 7951 行里命中 0）。

## 6. 别在文档里写「现在 HEAD = xxx」

这条链一晚上从 `46c28e9` 前移到 `3adbc92`，任何写死的「现在」几分钟后就是假警报源。
**判「有没有重装」只看 `updateTime`，不看 HEAD。**
