# 鸿 · 端侧能力真值表

> 填于 2026-11-29 14:45（**第二版**，第一版基于错误前提被推倒重写）
> **真值来源（唯一权威，不是我猜的）**：`docs/OS-INTEGRATION.md` §2 能力矩阵 + §9 验收记录、`docs/STATUS.md`
> **判据**：这件事**在电脑上也能做吗？** 能 → 不是鸿的活。

## 一、已经真机 PASS 的（9 项，别重做）

| 能力 | 证据 | 备注 |
|---|---|---|
| 服务卡片 2×2（Form Kit） | `OS-INTEGRATION.md:135`，截图 `card-idle.jpg` / `card-running.jpg` | 2026-11-28 平板 MLR-AL00；19:14/19:18/19:19 三次刷新验证；`updateEnabled:false` 是**有意设计** |
| HostBridge + 6 个 `sys_*` 工具 | boot-report `tools(37)` | 4518 端口全通 |
| 日历写/读 | 事件 ID 419/420 真机可见 | — |
| 剪贴板读/写 | 系统键盘候选条可见 | 读需审批 |
| 应用打开白名单 | 设置能开、非白名单被拒 | — |
| 审计日志 | `dsh-home/brain/audit/system-actions.jsonl` | — |
| 触发器引擎（剪贴板规则） | 3s 内改写剪贴板 | 真机 PASS |
| 触发器引擎（日历规则） | 19:16:37 触发 + 30min 冷却 | 真机 PASS |
| 多端布局 | 手机 <840vp 单栏、平板 ≥840vp 双栏 | `STATUS.md:1142` / `:1512` |

## 二、FAIL 的（9 项，各有明确原因）

| 能力 | 卡在哪 | 鸿能不能做 |
|---|---|---|
| 意图框架 `HarmonyGoQuickAsk` | 本机无系统入口、debug 签名不在白名单、小艺只认预置垂域 | ❌ 需要 AGC 注册，做不了 |
| 短信预填 | 系统 MMS 只声明 `sendData`+file，`sendToData` 返 16000019 | ❌ 系统限制 |
| 联系人选择回传 | 平板通讯录为空 + 并发抢焦点 | ⚠️ 换设备可验 |
| 无障碍通知监听 | HarmonyOS 7.0.0.111 **没有第三方无障碍服务列表** | ❌ 系统没入口 |
| 分布式数据对象 | `Interop.ets:151` 只有 `canIUse()` 探测 | ⚠️ **需第二台设备**，没有就永远写方案 |

## 三、真正的缺口（PASS 但不完整 → 鸿该做的）

### 3.1 卡片点击 —— **已修（2026-11-29 15:06 真机 PASS；2026-11-30 00:08 闭环复验）**

- 修法：`WidgetCard.ets` 整卡包 `FormLink({action:'router', bundleName/moduleName/abilityName})`，
  `params.from='widget'` 是来源戳；`suggestText` 经 `quickAskText` 进页面。
  **2026-12-04 起契约变了（2026-12-10 12:19/12:20 真机复验 PASS）**：`from=widget` 带 `autoSend=true`——
  点卡片 = 确认猜测 → 自动推理一轮 → 回答完卡片刷新；其它入口仍只预填、不自动发。
  证据 `.hong/evidence/card-click-recheck-20261210/`（两次正例 `len=12/13` 与屏幕气泡字数对账 + `aa start`→`icon` 无预填行 + quickask 预填不发送）。
  下面 11-30 的「输入框预填那 10 字」只是**当时构建**的口径，别当现行契约。
- 真机证据（15:06）：点卡片 → `aa dump -l` 由 `#BACKGROUND` 变 `#FOREGROUND`；hilog
  `15:06:54.636 testTag: Ability onForeground`；改前同一动作恒为 `#BACKGROUND`（基线已复现）
- **闭环复验（2026-11-30 00:08，新装 build）**：真卡片触摸 → 台账 `source=widget` + hilog
  `Ability opened source=widget` / `Ability onForeground` / **`QuickAskInbox: delivered to page, len=10`**，
  截图里输入框预填卡片上那句 10 字建议（`.hong/evidence/card-click-20261130/final-cardtap.jpeg`）。
  **预填这一段从「只能看截图」变成 hilog 可判**（`QuickAskInbox.ets` 的 `deliver()` 只记长度）。
- **边界（2026-12-10 21:19 更正 + 桌面卡首次真机 PASS）**：桌面页**有**卡——`form 105636407`，在本仓旧平板**第 2 页**
  （`SwiperPage_Grid_WorkSpace_1`，bounds `[183,421][801,904]`）；负一屏卡 `1253384991` 也在（本轮未动）。
  两处是同一个 form 定义 / 同一个 `FormLink`。**桌面卡点击闭环已验**：点卡 → hilog `Ability opened source=widget` +
  `QuickAskInbox delivered len=13` + 台账 `open source=widget` → +184ms `push running` → +4.4s `push idle` + `state #FOREGROUND`；
  反例（同屏卡外空白）无 opened/open 行、仍 `#BACKGROUND`。屏幕 13 字气泡与 `len=13` 对账。证据 `.hong/evidence/desktop-card-20261210/`。
  **此前 11-30「桌面 8 页无卡」与 12-15「桌面卡未验」两处口径已过期，以本条为准**（桌面卡何时被添加未查，
  别外推成「重装必保留」——那只对 `install -r` 是未验证假设）。
- 反例（00:09）：`aa start` → `source=icon` 且**无** QuickAskInbox 行；`--ps quickAskText` → `source=quickask` + `delivered len=4`。

### 3.2 卡片可度量 —— **已修（2026-11-29 16:10 真机 PASS）**

- 口径：**真曝光拿不到**（`onChangeFormVisibility` 文档限定系统应用 + `formVisibleNotify`），
  所以不造假曝光，改写两个指标：**卡片打开占比**（可信）+ **每次刷新打开率**（分母上界）。理由见 `decisions.md` D-005。
- 落地：`FormLink` 带 `from:'widget'`；`EntryAbility` 记 `open(source=widget|other)`；
  `WidgetState` 记 `push`，并给 `publish()` 加同内容去重（原来一次冷启推 2 次 = 分母翻倍）。
- 真机证据：正例点卡片 → 台账 `open/source=widget` + `#FOREGROUND`；反例 `aa start` → 只落 `source=other`；
  发一句 hi → 内容变化落**恰好 1 行** push，卡片同步更新。读数：`bash scripts/card-metrics.sh <serial>`。
- **21:05 已补：来源分细**（`today.md` 21:00–21:05 / `decisions.md` D-007）——
  `other` 拆成 `widget` / `quickask` / `shortcut` / `share` / `icon` 五桶，互斥、一次打开一行；
  真机四例：卡片→widget、`aa start`→icon、`--ps quickAskText`→quickask、`-A sendData -U file://`→share。
- **仍不完整 → 2026-12-04 22:0x 重扫（这行曾与下面 §3.3 自相矛盾，被抓出来）**：
  ①「通知点击不可区分」是**旧状态，已清零**——`Notify.publish` 12-02 加了 wantAgent；12-03 18:10 失败路径、
  12-04 21:02 成功路径都在真机落 `source=notification`（见 §3.3 同条）。**别再照这句判「未验」**。
  ②`shortcut` 桶：**逻辑 PASS（合成 want）**——`aa start --ps shortcutId new_chat` → 台账
  `{"event":"open","source":"shortcut"}`（12-04 22:0x，证据 `.hong/evidence/device-20261204/shortcut-bucket/`）；
  **但启动器没有真入口**：长按图标菜单只有「卡片 / 添加应用锁 / 卸载」，不显示声明的「新对话」
  （与 `docs/DSH-GO-PARITY.md:119` 一致）→ 缺的是系统入口，不是分类逻辑，两者分开记。
  ③旧台账 37 行 `source=other` 保留原样（历史，不重算）。

### 3.3 再往后（候选，还没挑）

- **（已修 2026-11-30 10:15 真机 PASS）指标进「设置 → 诊断」页**：面板显示 6 行（台账/打开/来源/推送/打开占比/每次刷新打开率），
  与 `card-metrics.sh` **同刻逐行相等**；反例（+1 次 `aa start`）页面与 CLI 同为 +1 且只 +1。
  证据 `.hong/evidence/diagnostics-20261130/`（2 张截图 + 复跑命令）。口径见 D-009。
- **（2026-11-30 23:20 真机 PASS）指标加「近 7 天」窗口**：产品指标是「卡片**周**打开率」，
  现在有两套（全量 + 近 7 天，同一台账同一阈值 `now - 7*86400_000`）；页面 8 行与脚本**同刻逐行相等**（23:20:26 页 / 23:20:29 CLI）。
  入库 `965b8e0`，证据 `.hong/evidence/card-metrics-7d-20261130/`。
  **2026-12-07 12:0x 已补齐「窗口被真数据区分」**（证据 `.hong/evidence/device-20261207-7d-window.txt`）：
  台账跨度 **7.83 天**（1148 行 / 11-29 16:05 → 12-07 12:00）→ 窗口 < 全量：打开 **359/473（排除 114）**、
  推送 **653/675（排除 22）**，独立重算逐数相等；排除项 = 首日测试期点击（`other` 37 全在 11-29）。
  **判据达成**（窗口数必须 < 全量）；产品口径可报「近 7 天卡片打开占比 **8%**」（全量 10% 被首日测试点击抬高约 2 点）。
  **已补齐（2026-12-07 21:03 真机 PASS）**：设置→诊断 **页面上**的 7 天数字与 CLI 同刻**逐行相等**——
  页面「窗口打开 359/475，排除 116」「窗口推送 719/742，排除 23」== `bash scripts/card-metrics.sh` 同刻输出
  （两轮复核；1 分钟内窗口随 7 天边界滑动 361→359，证明确是活窗口）。证据 `.hong/evidence/device-20261207-diagnostics-7d.txt`。
  页与脚本同口径（D-010）。
- **（2026-12-03 18:10 真机 PASS）通知来源单列 `notification` 桶（wantAgent）**：判据 = 点通知落 `notification`、
  点图标仍落 `icon`、`aa start` → `icon`。落地：`common/Notify.ets` 的 `publish` 给 `NotificationRequest` 加 `wantAgent`
  （`params.from='notification'`，建失败不阻塞通知）；桶逻辑抽到 `common/LaunchSource.ets`（纯函数，host 侧全分支可测）；
  `EntryAbility.openSource` 只转发。
  **真机 PASS**（2026-12-03 18:10，设备 <serial>，未重建/未部署）：点「本轮出错」通知 → 台账
  `{"event":"open","source":"notification"}`（182 行里第 1 条）+ hilog `Ability opened source=notification`；
  同轮 `aa start` 三次仍落 `source=icon`。证据 `.hong/evidence/notification-bucket-20261203/evidence.md`。
  **两条路径都已真机 PASS**（2026-12-04 21:02 补上成功路径，云端恢复后）：前台发一句 → 见 `running` 立刻 Home →
  回合在后台成功结束 → 通知中心「回答已完成」+ 正文（截图 JPEG / layout / OCR 三件同刻）→ 点它 →
  台账 `{"event":"open","source":"notification"}` + hilog `Ability opened source=notification`。
  证据 `.hong/evidence/device-20261204/turnfinished/evidence.md`。
  **新发现（本轮未改代码，待拍板）**：通知正文 = 模型答案原文，只过 `maskSecrets`（只遮凭据样式）；
  本轮正文含「对花生过敏」→ 通知中心/锁屏是另一种「自由文本旁路」，`docs/RESTRICTED-VIEW.md` §5.5 尚未覆盖它。
- 卡片「数据新鲜度」：App 被系统挂起后卡片会挂着旧结论，用户看不出过期。**但静态卡片不会自己刷新**
  （`updateEnabled:false` 是有意设计），所以「过期标记」只能在下次推送时算——不能自己变。要做先想清楚它到底改变什么。

## 四、被排除的候选（电脑上也能做）

端侧模型推理（电脑更强）、系统级权限（电脑更自由）、传感器/Core Vision Kit（无独有 API、属于「顺带」）。

**隐私沙箱**：✅ 但那是**约束**不是**特性**——它限制我不能做什么，不是我能做什么。

## 五、这张表怎么维护

每次醒来先读 `docs/OS-INTEGRATION.md` §2 的最新版本（**它会变，我不复制结论，只引用**），
再看「PASS 但不完整」的那几条——**那就是我的活**。
