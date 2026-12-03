# 通知桶真机验收 · 2026-12-03 18:10 · 结论 PASS

> 设备 `6MFGK26527000022`；**没有重新构建、没有重新部署**（只做 `aa start` / 截图 / `uitest` / 读台账）。
> 现行二进制含 `c0ac749`（12-02 21:06 的通知桶提交）。

## 一句话

点系统通知进 App → 台账新行 `{"event":"open","source":"notification"}`、hilog `Ability opened source=notification`
→ `classifyLaunchSource` 的 `notification` 桶在**真机**成立（不只是单测）。这是台账 171 行里的**第一条** `notification`。

## 原始件

| 文件 | 是什么 |
|---|---|
| `card-metrics.jsonl` | 整份台账（182 行）。末行 = 通知点击那一次 |
| `hilog-tap.txt` | 点通知后两行：`Ability opened source=notification` + `Ability onNewWant` |
| `29-shade2.jpeg` | 通知中心里那条「本轮出错」通知（点之前） |
| `30-layout-shade2.json` | 通知中心的 UI 树（含通知全文，用来定位点击坐标与取原文） |
| `31-aftertap.jpeg` | 点完通知后的屏幕：App 在前台（会话页），并带出轮次失败原文 |
| `boot-report-tools.txt` | App 启动时的工具清单（40 个；第 1 个 `calendar.today`）——见「附带发现」 |
| `06-newchat.jpeg` | 新会话页面（证明测试是在新会话里做的，不是陈景翀的旧会话） |

> 过程中还有 28 个中间件（面板/输入/坐标定位/失败页截图与布局 dump，共 ~4MB），**已删**：它们不是结论证据，复现步骤见下；需要时按「步骤」重跑即可再生成。

## 步骤（可复跑）

1. 新会话发一句 `hi`（会话 `c2bee278-4978-47ee-acf6-ecd66c9c6d85`）；**在前台等台账出现
   `{"event":"push","status":"running"}` 那一拍**立刻按 Home（`uinput -K -d 1 -u 1`）。
   → 轮次在后台失败 → 系统通知「本轮出错」出现（`29-shade2.jpeg`）。
2. 下拉通知中心，点那条通知（物理坐标 `600 2360`）。
3. 回读三件：
   - `tail -1 card-metrics.jsonl` → `{"ts":1796292627858,"event":"open","source":"notification"}`；
   - `hilog -x | grep 'Ability opened source'` → `12-03 18:10:27.860 ... Ability opened source=notification`；
   - 截图：App 到前台（`31-aftertap.jpeg`）。

## 同轮对照（negative controls）

- `aa start -a EntryAbility -b com.qtepp.harmonygo` 三次 → 台账都落 `source=icon`
  （ts `1796292466950` / `1796292480720` / `1796292555202`）→ **没有把 icon 吞掉**。
- 旧桶未变：17:39 两行 `source=widget` 仍在台账里。
- 一次打开只落一行，无重复。

## 真机顺序记录（下次别再踩）

- 第 1 次：发送后 1.5s 才按 Home → 轮次 0.9s 就失败，失败时 App **还在前台** → 通知按设计不弹
  （`Notify.publish` 先看前台）。不是 bug，是时序。
- 第 2/3 次：发送后 0.5s 就按 Home → 页面空白、轮次根本没起来（App 在后台时这次提交被吞）。
  中途 `aa force-stop` + `aa start` 一次才把页面恢复（**不是部署**）。
- 可行做法 = 本轮第 4 次：前台发送 → 轮询台账等 `status=running` → 立刻 Home。
  实测该轮次从 started 到 failed 只有 0.9–1.3s，所以必须等 running 那一拍再按 Home。

## 附带发现（阻塞产品功能 · 本轮不修，超出边界）

- 设备上**云端轮次全部失败**：
  `发送失败：session/prompt: Internal error: turn failed: Invalid 'tools[0].name': string does not match pattern.
  Expected a string that matches the pattern '^[a-zA-Z0-9_-]+$'. (request_id: b24398d9-4573-431c-ac56-f9988461274b)`
  —— 原文见 `31-aftertap.jpeg` / `30-layout-shade2.json`。本地「本机规则」兜底回了一句「你好，我在。要处理什么？」，
  所以看起来像能聊，**其实一轮云端也没跑成**。
- 现行 boot 清单第 1 个工具是 `calendar.today`（`boot-report-tools.txt`），**名字带点**；模型 API 的命名规则
  `^[a-zA-Z0-9_-]+$` 不允许点 → **高度可疑就是它**（`tools[0]` = 清单第 1 个）。
- 旁证：`context-ledger.jsonl` 里最后一次多步轮次是 **12-02 上午**（会话 `fbe8d1ef` turn 3）；
  12-02 18:20 注册 `calendar.today` 之后到今天，轮次全是 `step 1 / ms≈600 / n=0`。
- **我这轮不修**（不重建、不部署、不扩范围）。修法建议：工具名去掉点（`calendar_today`），或注册时保留显示名、请求时映射；
  属代码 + 重新部署，等下一班排期。

## 未验（诚实边界）

- **图标点击负例没直接做**（没去桌面点图标；用 `aa start` 代替，同为 `icon` 桶）。
- **成功轮次的 `turnFinished` 通知路径没验**：云端故障下造不出成功轮次，本轮通知来自 `turnFailed`。
  两条路径都走 `Notify.publish`，但「成功轮次也会弹」这件事本身仍未被真机证实。
- 设备上留了一个测试会话 `c2bee278`（新会话，两条 `hi` 消息 + 本机规则回复），**没删**。
