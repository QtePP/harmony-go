# CAPABILITY-GAP-20261129 — 鸿（HarmonyGo）能力缺口审计

> 单号 `d-20261129234848-69b200` · 只读审计（未改代码、未改 `STATUS.md`、未 commit，本文件是唯一新增文件）
> 审计时间 2026-11-29 23:49–00:1x · 设备 `<serial>`（平板 MLR-AL00，HarmonyOS 7.0.0.111 / API 26，在线）
> 真值源：`docs/OS-INTEGRATION.md` §2 设计矩阵 + §9 验收台账 + §10.4 判定口径；`docs/STATUS.md` 是证据日志。
> `.hong/capabilities.md` 只作参考（它自己写明「不是真值，`docs/OS-INTEGRATION.md` 才是」）。

---

## 0. 先说真值漂移：矩阵数字对不上（比补齐任何一项都值钱）

派单说「约 9 PASS / 9 FAIL」。**真值源里没有「9 FAIL」这个数**。逐条：

**漂移 1｜§9 实际是 9 PASS / 4 FAIL / 1 PARTIAL，不是 9 / 9。**
`docs/OS-INTEGRATION.md:122-136` 共 14 行验收项：

```
$ sed -n '120,137p' docs/OS-INTEGRATION.md | grep -o '\*\*PASS\*\*\|\*\*FAIL[^|]*\*\*\|\*\*PARTIAL\*\*' | sort | uniq -c
      1 **FAIL（入口缺失，等价通道未接产品）**
      1 **FAIL（系统不列第三方服务）**
      1 **FAIL（部分：只调起，未预填）**
      1 **FAIL（部分：只调起，未验证选中回传）**
      1 **PARTIAL**
      9 **PASS**
```

同时**同一文件对 PASS 的自述也不一致**：§10.4:239 写「已 PASS 的**六项**」（只算用户可见的六件），
§9 表里有 **9 行 PASS**（多出 HostBridge / calendar.list / 审计日志三行基础设施）。两个数字都能解释，
但文档没有区分「行数」与「用户可见项数」，所以「9 PASS」这个口径本身是含混的。

**漂移 2｜「9 FAIL」来自 `.hong/capabilities.md`，而它自己就自相矛盾。**
`.hong/capabilities.md:21` 标题写「FAIL 的（**9 项**）」，表体只有 **5 行**（`:23-29`）；
其中「分布式数据对象」在 `OS-INTEGRATION.md` 全文 **0 命中**（`grep -c` = 0），不是 OS 能力矩阵项；
而它的「PASS 9 项」（`:7-19`）里又混进了「多端布局」——那是客户端形态，不是 OS 能力矩阵项。
派单里的 9/9 是从这份笔记继承的，**不是从真值源数出来的**。

**漂移 3｜§2 有 3 行写「已有」，但 §9 里一条验收记录都没有。**
§2:31 分享接收（已有 `ShareInbox`）、§2:33 通知（已有 `Notify`）、§2:36 朗读（已有 `ReadAloud`）。
`grep -c "ShareInbox\|分享进来\|分享接收" docs/STATUS.md` = **0**。其中分享接收最近一次实测（HEAD `46c28e9`
提交说明）自己写的是「全链路跑通，**需人工真分享一次做最终确认**」——按 §10.4「有条件的承兑视为拒绝」，
它现在是 **FAIL**，不是 PASS。**「已有代码」≠「PASS」**，这 3 行至少 1 行是假 PASS。

**漂移 4｜§2:33「通知已上线」与 STATUS 直接矛盾。**
`docs/STATUS.md:34-36`（2026-11-28）：后台时段进程被系统挂起、定时器不走，「**后台收通知这条链路在本机仍然不成立**」，
并与 `AGENTS.md` §7.2 的 `invalid creatorUserId: 100` 叠加。矩阵写「已上线」，证据写「不成立」。

**漂移 5｜同一文件内互相矛盾 ×2（都是「已修」没回写）。**
- §10.5:271 说桌面卡片「内容有 bug（**在修**）」，而 §9:135 已记 2026-11-29 摘要选句修正（截图对比齐全），
  代码也在（`entry/src/main/ets/pages/Index.ets:1091` `summaryLine()`）。
- §10.2:203 说 D 批「服务卡片 / 意图框架……**设计完成，待实现**」，而 §9:135 已记卡片 2026-11-28 真机 PASS。
→ §10.2 / §10.5 是过期结论，不能当现状读。

**漂移 6｜真值日志比代码落后 ≥9 小时，且 §9 的数字没有构建版本可对账。**
`docs/STATUS.md` 最新条目停在 **2026-11-29 10:38**；而 `git log` HEAD 是 **20:18**（技能市场/技能系统 5 个提交），
工作区还有 21:05 的 `source` 五桶改动（`.hong/today.md` 21:00–21:05 记了真机 PASS）与 15:06/16:10 的卡片点击/度量
——**这些都不在 STATUS、也不在 §9**。另：§9:122 写 `tools(37)` / 「6 个 `sys_*`」，
而当前载荷插件注册 **7 个** `sys_*`（`grep 'name: "sys_' dsh-tool-system/index.js` = 7）+ 触发器 `sys_triggers` = 8，
`AGENTS.md` §7 也写「八个 `sys_*` / `tools(39)`」。37/38/39 是不同构建快照，但 **§9 那行没标构建版本 → 无法对账**。

**结论**：这份矩阵现在**不能当账本用**——FAIL 数量被笔记夸大了（4 不是 9），PASS 数量含混（9 行 / 6 件），
「已有」行里有假 PASS，两个「在修/待实现」是过期结论，而最近的 9 小时成果根本没进账。
补能力之前，先把 §2/§9 的「口径 + 行数 + 构建版本」修干净，否则每轮审计都在数不同的数。

---

## 1. 矩阵实际长什么样（本次复算）

| 层 | 数字 | 来源（本次实测） |
|---|---|---|
| §2 设计矩阵 | 8 项 | `OS-INTEGRATION.md:29-36` |
| §9 验收行 | 14 行 = **9 PASS / 4 FAIL / 1 PARTIAL** | 见漂移 1 命令 |
| §10.4 用户可见 PASS | 6 件 | `OS-INTEGRATION.md:239` |
| §4 设计工具 | 9 个 | `OS-INTEGRATION.md:54-64` |
| 实际注册工具 | **7 个** `sys_*` + `sys_triggers` | `dsh-tool-system/index.js:468`（`sys_share_text` / `sys_want` / `sys_notify` 的模型面未实现） |

`§4 设计 9 工具 vs 实际 7 工具` 这 2 个差不是矩阵 FAIL（§2 没把它们列为能力项），但记在这里以免下次再对不上。

---

## 2. 逐项判定：每个 FAIL 的三件事

（「无人在环」= 一条设备命令 + 机器可判的输出行，不需要人手点 UI；§10.4 已明确「等价通道 PASS 不算 PASS」）

| 项（行号） | 无人在环可验？ | 判据（命令 → 期望输出行） | 工作量 | 结论 |
|---|---|---|---|---|
| `sms.compose` 短信预填（§9:126） | 验证可以，**但目标 app 没有预填入口** | `bm dump -n com.ohos.mms` 解析出只有两个 filter：`sendData`+`file` UTD、`viewData`+scheme `sms`/`smsto`；两个都跑过 → 只到会话列表。判据缺口=没有可打开的预填编辑器 | — | **不可判定**（不是排队等做） |
| `contact.pick` 联系人回传（§9:130） | ✅ 可（uitest 点选 + dumpLayout + audit） | 点选后 `dumpLayout` 出现 `已选择 1 位联系人：张三` 且回复含测试号码；audit 末行 `"tool":"sys_contact_pick"…"ok":true` | **M**（≤2h） | **现在做** |
| 无障碍通知监听（§9:131） | ❌ 不可（系统设置不列第三方无障碍服务） | 无命令能产出 PASS（用户没有可点的开关） | — | **不可判定**（缺系统入口） |
| 意图框架（§9:136） | ❌ 不可（本机无 InsightIntent 服务/无意图调试命令/debug 签名不在白名单） | 等价 want `--ps quickAskText` 已 PASS，但 §10.4 明确不算；产品入口无法产生 | — | **不可判定**（缺 AGC 注册 + 系统触发入口） |
| 权限拒绝不崩（§9:129 PARTIAL） | ✅ 可（Settings 撤权 + uitest 点「不允许」） | 撤日历权限后建日程 → 工具返回 `SYS_PERMISSION_DENIED`、`aa dump -l` 应用仍 FOREGROUND、重授权后同一指令成功 | **M**（≤2h） | **排队**（要改设备授权状态，会让同机其他验收失真） |
| 分享接收（§2:31「已有」→ 按 §10.4 实为 FAIL） | ❌ 需真分享面板（hdc 驱动不了，见 `46c28e9` 提交说明） | 从微信/浏览器分享文本 → `dumpLayout` 输入框预填该文本 | M–L | **排队** |
| 通知后台送达（§2:33「已上线」→ 实为 FAIL） | ❌ 平台/设备用户态问题 | 后台一轮结束 → 系统通知出现 → 点击回到会话 | — | **不可判定**（缺系统侧 `creatorUserId` 修复或单用户设备；第三方 API 无该字段） |

> 附：§2:36 朗读的 PASS 证据在 `AGENTS.md` §7（真机验成）而不在 §9——不是缺口，是记账位置错。

---

## 3. 现在做（2 项）

### 3.1 联系人选择回传闭环：§9:130 FAIL → PASS

**现状证据**
- FAIL 记录：`docs/OS-INTEGRATION.md:130`——选择器弹出了（`已选 (0/1)`、完成禁用），平板通讯录为空，
  取消返回 `picked:0`；审计 `{"tool":"sys_contact_pick","ok":true,"ms":23897}` **只证明调用完成，不代表选中**。
- 代码已就位，缺的只是验收：`entry/src/main/ets/host/HostBridge.ets:556-569`（`contact.selectContacts()` → name/phone）、
  `entry/src/main/ets/host/HostBridge.ets:339-340`（`contact.pick` 分发）、
  `host/profile-ohos/profiles/ohos/node_modules/@ohos/dsh-tool-system/index.js:437-466`（工具 + 摘要）。
- **为什么旧证据不算**：audit 写的是 `spec.summarize(input)`（`index.js:222-229`）＝`{}`，**不含 result**，
  所以判据必须落在「UI 里的工具摘要 / 回复文本」上，不能只看 `ok:true`。

**前置（一次）**：设备通讯录里要有一条测试联系人（名字「张三」+ 号码 `13800138000`，虚构号码）。
若没有：`com.ohos.contacts` 里用 `uitest uiInput` 新建（2026-11-28 记录该平板通讯录为空，`STATUS.md:114-117`）。

**判据命令**

```bash
HDC=/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc
# 1) 用已 PASS 的 quickAsk 预填通道发这句（不自动发送；它只负责触发消息，
#    被测的是 picker→回传，不是入口本身。要一步不绕：uiInput inputText 后点「发送」）
$HDC shell aa start -b com.qtepp.harmonygo -a EntryAbility --ps quickAskText "帮我看看张三的电话号码"
# 2) uitest dumpLayout 找「发送」按钮 → click；等系统选择器出现
$HDC shell uitest dumpLayout -p /data/local/tmp/pick.json
# 3) 在选择器里点「张三」→「完成」
$HDC shell uitest dumpLayout -p /data/local/tmp/pick.json   # 取 bounds 后 uiInput click
# 4) 取跑完的界面 + 审计末行
$HDC shell uitest dumpLayout -p /data/local/tmp/after.json
$HDC shell "tail -1 /data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files/dsh-home/brain/audit/system-actions.jsonl"
```

**期望输出（硬判据）**
- `after.json` 文本里出现 **`已选择 1 位联系人：张三`**（工具摘要，`index.js:462-463` 原文）**且**
  出现测试号码 **`13800138000`**（模型回复里会带）；
- audit 末行含 `"tool":"sys_contact_pick"` 与 `"ok":true`、`"method":"contact.pick"`。
- 判定：上面两条**同时成立**才算 PASS；只有 `ok:true` 而回复是「没有联系人/已取消」＝ FAIL（与旧记录同形）。

**工作量**：**M**（≤2h）。零代码改动，成本全在：造一条测试联系人、把选择器点击脚本化、把结果写回
`STATUS.md` + `§9:130`（按口径改成 PASS 并附 dump 证据）。

**验收结果（2026-11-30 00:06，PASS）**：两条判据同时成立——工具行展开原文
`已选择 1 位联系人：张三` + `{"picked":1,"contacts":[{"name":"张三","phone":"13800138000"}]}`，
且审计新第 28 行 `{"at":"2026-11-29T16:06:27.054Z","tool":"sys_contact_pick","method":"contact.pick","params":{},"ok":true,"ms":65839}`；
模型回复「张三的电话是 **13800138000**…这个号码是你在联系人里选的这一位」。picker 侧 `已选 (0/1)` → 点「张三」→ `已选 (1/1)` → 完成，
全程 `uitest uiInput` 驱动（**uitest 支持点击**，不需要人手点）。零代码改动，`§9:130` 已改 PASS 并标构建版本
（git `46c28e9`+dirty / HAP 1.1.0(1010000) / `updateTime` 2026-11-30 00:02:32）。
证据：`docs/evidence/contact-pick-20261130-0006.log`（+ 同前缀 dump json / 截图 / 会话日志摘录）。
**本项跑完的两个修正事实**：① 平板「通讯录为空」准确说是**没有用户联系人**（系统预置「华为消费者服务热线 / 950800」一直在，picker 里能看到）；
② picker 页脚（`已选` / `完成`）会盖住列表最后一行——dump 有 bounds 但点击落空，必须先把列表上滑。
**计数随之变化**：§9 从 **9 / 4 / 1**（9 PASS / 4 FAIL / 1 PARTIAL）变为 **10 / 3 / 1**（10 PASS / 3 FAIL / 1 PARTIAL）——§0 漂移 1 与 §1 表里的 9 PASS / 4 FAIL / 1 PARTIAL 是审计当时快照，保留不动；只有本行代表「现在」。

---

### 3.2 卡片指标进「设置 → 诊断」：让用户不跑脚本就看见

**现状证据**
- 卡片本身是 PASS（`OS-INTEGRATION.md:135`：摘要/状态/刷新三件事），但**指标只有命令行可见**：
  `scripts/card-metrics.sh:1-20` 需要 hdc + python3 才能读 `dsh-home/widget/card-metrics.jsonl`。
- 诊断页今天的内容：`entry/src/main/ets/pages/Index.ets:3010-3044`（phase / detail / server / profile / git network /
  crash / boot report / local gate / bridge / node log 十段），**没有任何卡片指标**；
  `grep -c "card-metrics" entry/src/main/ets/view/SettingsSheet.ets entry/src/main/ets/pages/Index.ets` → **0 / 0**。
- 台账口径已写好但只读 API 未暴露：`entry/src/main/ets/common/WidgetState.ets:32-65`（两种比率，不可互换）、
  `:106` `metricsPath()` 是 private、`:412/:427` 只有 `recordPush`/`recordOpen` 写侧。
- 这就是 `.hong/capabilities.md:55-57` 的「已选为下一件」，也是 `.hong/next.md`「现在的第一件事」。

**判据命令**

```bash
HDC=/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc
# 1) 命令行真值（同一时刻）
bash scripts/card-metrics.sh <serial> --json
# 2) 打开 设置 → 诊断 后 dump（点「设置」→「诊断」用 uitest）
$HDC shell uitest dumpLayout -p /data/local/tmp/diag.json
python3 - <<'PY'   # 读 dump 里的 Text 节点，抓三项
import json,sys
raw=open('/tmp/diag.json').read(); d=json.loads(raw[raw.find('{'):])
def walk(n,out):
    a=(n.get('attributes') or {}); t=(a.get('text') or '').strip()
    if t and ('卡片' in t or '刷新' in t or '按来源' in t): out.append(t)
    for c in (n.get('children') or []): walk(c,out)
out=[]; walk(d,out); print('\n'.join(out))
PY
```

**期望输出（硬判据）**
1. 脚本 JSON：`{"rows":N,"opens":..,"opens_from_widget":..,"open_sources":{..},"pushes":..,"card_open_share":"X%","open_rate_per_refresh_upper_bound":"Y%"}`；
2. 诊断页文本含三行：`卡片打开占比 X%`、`按来源 widget=a / quickask=b / shortcut=c / share=d / icon=e`、
   `每次刷新打开率 Y%（上界）`；
3. **对账**：页面 `X%`/`Y%`/各桶计数与步骤 1 的 JSON **完全一致**（差 1 即 FAIL——说明页面自己另算了一套）。
   脚本字段名以 `scripts/card-metrics.sh:85-95` 为准，别在页面里新造口径。

**工作量**：**S**（≤30min 代码）。`WidgetState` 加一个只读 `metricsSummary()`（返回计数，不写盘），
`Index.refreshDiagnostics()` 追加 3 行，`SettingsSheet` 复用现有 `Text(this.diagnostics)` 渲染，不新造面板。
验证另算：`bash scripts/test.sh arkts` + 一次 `deploy.sh` + 截图/ dump 对账。

> 为什么不把它放「排队」：它是这次审计里**唯一同时满足「S + 无人在环 + 用户可感知」**的项。
> 但它不闭合任何 §9 FAIL 行（属「PASS 但不完整」），所以放在 FAIL 收口项之后。

---

## 4. 排队（可做，今天不做）

| 项 | 判据 | 工作量 | 为什么排 |
|---|---|---|---|
| 权限拒绝不崩（§9:129 PARTIAL → PASS） | 设置里撤日历权限 → 建日程 → 权限弹窗点「不允许」→ 工具返回 `SYS_PERMISSION_DENIED`、`aa dump -l` 仍 FOREGROUND、重授权后恢复 | M | 改设备授权状态会让同机其他验收失真；排在联系人之后 |
| 分享接收真入口（§2:31） | 真从微信/浏览器分享 → `dumpLayout` 输入框预填 | M–L | 系统分享面板 hdc 驱动不了（`46c28e9` 自述）；要么人手一次，要么把面板脚本化 |
| 通知点击单列第六桶（`.hong/capabilities.md:50`） | `Notify.publish` 加 wantAgent → 点通知 → 台账 `source=notification` | M | 前置不成立（后台通知链本机不成立，`STATUS.md:34-36`） |
| shortcut 桶真机点过（`.hong/capabilities.md:51`） | 长按图标 → 点「新会话」快捷方式 → 台账 `source=shortcut` | S | 需真长按图标（uinput longClick，坐标随桌面布局漂），价值仅分母更干净 |

## 5. 不可判定（缺什么才能判）

| 项 | 缺什么 | 这次实测证据 |
|---|---|---|
| 短信预填（§9:126） | MMS 声明一条预填 filter，或系统提供公开的预填充 API | `bm dump -n com.ohos.mms` 解析：MainAbility 只有 `sendData`+`file` UTD（share）与 `viewData`+scheme `sms`/`smsto`。实测 `aa start -A ohos.want.action.viewData -U "smsto:10000000000"` → `start ability successfully.`，但 `uitest dumpLayout` 是**会话列表**（`信息`/运营商/银行短信共 52 个文本节点），加 `--ps body 你好测试` 仍是列表。**没有编辑器可判**，所以不是「排队」而是「平台没有这个入口」 |
| 无障碍通知监听（§9:131） | 系统开放第三方无障碍服务列表 | HarmonyOS 7.0.0.111 设置里没有该列表（§9:131 已拍图） |
| 意图框架（§9:136） | AGC 意图注册/调试白名单 + 一个系统触发入口 | `hidumper -ls`/`samgr_dump` 无 InsightIntent 服务；debug 直装不在白名单；等价 want 按 §10.4 不算 |
| 通知后台送达（§2:33） | 系统侧 `creatorUserId` 修复或单用户设备 | `AGENTS.md` §7.2：`invalid creatorUserId: 100`（当前用户 101），公开 API 无该字段 |
| 分布式数据对象（`.hong/capabilities.md:29`） | 第二台设备 | `Interop.ets:151` 只有 `canIUse()` 探测；且它不在 `OS-INTEGRATION.md` 矩阵里（不是「9 FAIL」的任何一项） |

---

## 6. 这次审计的边界（没做什么）

- **没有改任何代码**；没有改 `STATUS.md` / `OS-INTEGRATION.md`（本文件是唯一新增文件）；没有 commit。
- 设备上只做了**只读/可逆**操作：`bm dump` 解析、`uitest dumpLayout`、`aa start` 两次打开短信（已 `keyEvent Home` 退出）。
- 短信那一项的实测**改变了我对矩阵的判断**（「FAIL 部分」应改成「不可判定」），这是本次最实质的结论之一：
  矩阵把「平台没入口」写成「做了一半」，会让人反复去做一件做不成的事。
- 未复跑 `bash scripts/test.sh` / `deploy.sh`（构建与部署属于改动侧，不在只读审计范围）。
- 工作区当前有未提交改动（`.hong/*`、`WidgetState.ets`、`EntryAbility.ets`、`card-metrics.sh`）与一个未跟踪的
  `scripts/e2e-acceptance.mjs`——它们是并行会话的产物，本次未触碰，但说明**现状比 `docs/` 新**（见漂移 6）。
