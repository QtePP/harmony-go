# 日程读取三态修复（`cal-three-state` · 2026-11-30）

- 单号：`d-20261130004843-e97741`
- 设备：HUAWEI MatePad Mini 悦读版（`MLR-AL00`，tablet，API 26 / HarmonyOS 7.0.0.111）；**序列号不落仓库**，下文一律写 `<serial>`
- 改动：`entry/src/main/ets/host/NodeHost.ets`（+ 本文件）；未 commit（按要求，留给主线统一提交）
- 时间窗：2026-11-30 00:50–01:12（系统时间）

## 0. 结论（先给判读）

三态已实现并真机验过：**有日程**→`N 个，最近：…`；**无日程**→`无`；**无权限/读失败/状态查不到**→`（未授权，读不到）`。

**但有一条与派单假设不同的事实，必须先说清**：这台设备上 `READ_CALENDAR` **本来就是授予着的**（`bm dump` 实测 `0`=granted），
派单里「权限未授予 → getEvents 返回空 → 写成无」的**触发条件不成立**。实测到的真机制是另一条：
**应用能读到的日历只有 1 个（默认日历），系统日历里 WeLink 账户的 4 条当天日程根本不在可读范围** →
`getEvents` 返回 0 条（不抛异常）→ 旧代码写「无」。

所以：

- 三态修复**必要**（撤销权限时旧代码确实分不开，第三态现在能写出来了）；
- 但「今天有 4 条真实日程却写无」这个用户可见的错**没有因此消失**——那是权限模型边界，不是本单能改的：
  普通 `READ_CALENDAR` 只覆盖「本应用创建的日历 + 系统默认日历」，读账户日历要 `READ_WHOLE_CALENDAR`
  （system_basic / user_grant / ACL 使能 / 需 AGC 受限权限白名单）。本机权限设置页对该应用只给
  「仅此应用日程 / 禁止」两个选项，选择器 dump 原文只有 `仅此应用日程` 与 `禁止`，没有「全部日程」
  ——平台层面已经确认。参考：[Calendar Kit 两种日历权限的区别](https://developer.huawei.com/consumer/cn/forum/topic/0201151787505350377)、
  [READ_WHOLE_CALENDAR（system_basic / user_grant / ACL 使能）](https://github.com/cangjielanguage/CangjieCorpus/blob/3573e3daf45a4b1ea904fce3ef34401b8c320729/ohos/zh-cn/application-dev/security/AccessToken/cj-permissions-for-system-apps-user.md)。
- 因此派单验收里「有日程场景（当前 2 个 WeLink 日程）必须写 2 个」**在当前权限声明下不可达**。
  本单改用「应用自建日程」验证 `N 个` 这一态（代码路径与真实日程完全相同），并补齐了撤销权限的第三态。
  要读账户日程，下一刀是另一张单：`module.json5` 加 `READ_WHOLE_CALENDAR` + ACL + AGC 审核（超出本单边界）。

## 1. 根因取证（命令 + 输出，全部实跑）

### 1.1 权限其实是授予着的（推翻「没给权限」假设）

```
$ hdc -t <serial> shell "bm dump -n com.qtepp.harmonygo" | grep -A10 reqPermissionStates
"reqPermissionStates": [ -1, 0, 0, 0, -1, 0, 0 ]
"reqPermissions": [ ACCESS_NEARLINK, FILE_ACCESS_PERSIST, GET_NETWORK_INFO, INTERNET,
                    MICROPHONE, READ_CALENDAR, WRITE_CALENDAR ]
```

第 6 项（0 基 `[5]`）`READ_CALENDAR` = `0` = `GRANTED`（-1 才是 denied；ACCESS_NEARLINK/MICROPHONE 的 -1 是另外两个权限）。
补充交叉验证：经反向桥直接调工具的 `calendar.list`，返回 `ok:true`（若未授权，`ensureCalendar` 会先
`requestPermissionsFromUser` 并抛 `E_PERMISSION_DENIED`）。→ **启动快照写「无」时，读权限是有的。**

### 1.2 有权限，但应用能读到的日历只有 1 个、当天 0 条

取证脚手架：设备反向桥 `127.0.0.1:4518`（token 取 `files/node.log` 本次启动的
`[node_bridge] env DSH_HOST_BRIDGE_TOKEN=…`，`hdc fport tcp:14518 tcp:4518` 转发；App 需在前台）：

```
$ node /tmp/hb.mjs calendar.list '{"from":<今天0点ms>,"to":<明天0点ms>}' <token>
{"ok":true,"result":{"events":[],"count":0}}          ← 今天（应用可读范围）0 条

$ node /tmp/hb.mjs calendar.list '{"from":<11-25>,"to":<12-02>}' <token>
{"ok":true,"result":{"events":[
  {"id":419,"title":"交 HAP",...},{"id":420,"title":"交 HAP",...},
  {"id":421,"title":"日历触发验收",...}],"count":3}}   ← 一周里能读到 3 条，全是应用自建（11-28/29）

$ hdc -t <serial> shell "cat /data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files/workspace/DEVICE-STATE.md"
- 今天的日程：无                                   ← 旧版启动快照（00:15）
```

同一时刻系统日历里今天有 **4 条**日程（系统日历 App 的 `uitest dumpLayout` 原文）：

```
"text":"上午09:20, 上午09:40, 金融云晨会, WeLink, 线上会议"
"text":"下午02:10, 下午03:10, 场景化状态机方案讨论, WeLink, 线上会议, 冲突"
"text":"下午03:00, 下午04:00, 研发提效 - AI端到端, WeLink, 线上会议, 冲突"
"text":"傍晚05:00, 傍晚05:30, 终端云服务服务生态与支付BU内购工程机宣讲, WeLink, ..."
```

新版启动时的 hilog（`NodeHost` tag）把两件事同时钉住：

```
11-30 01:12:09.633 I A00000/com.qtepp.harmonygo/NodeHost: device-state calendar: granted events=0
11-30 01:12:09.656 I A00000/com.qtepp.harmonygo/NodeHost: device-state calendar: readable calendars=1
```

→ **权限有、可读日历 1 个、当天 0 条**；系统日历的 4 条在 WeLink 账户里，普通 `READ_CALENDAR` 读不到。

### 1.3 旧代码为什么把它写成「无」

`NodeHost.ets:378-403`（改前）：只有 `getEvents` **抛异常**才 `todayEvents = -1` 写「读不到」；
返回空数组则 `todayEvents = 0` → 写「无」。

- 「没授权时 `getEvents` 返回空数组而不抛异常」是上游已测结论，**本单没有重测**（新代码在未授权时
  直接返回，不再调 `getEvents`，所以也没有复现窗口）。
- 本单复测到的是**同等后果的另一条路径**：有授权、但可读范围为空（0 条）→ 旧代码同样写「无」
  （见 §1.1/§1.2 的 bm dump + calendar.list + 系统日历对照 + 旧快照原文）。

结论：**「可读范围为空」与「真的没日程」在旧代码里是同一个值 `0`，被渲染成同一个词「无」。**

## 2. 改动（只动 `NodeHost.ets`）

新增私有方法 `todayCalendarLabel()`（`NodeHost.ets`，`writeDeviceState` 调用）：

1. `abilityAccessCtrl.createAtManager().getSelfPermissionStatus('ohos.permission.READ_CALENDAR')`
   先查授予状态（不弹权限框——启动快照是尽力而为的采集，不能在冷启时打断用户）；
   非 `GRANTED`、或查状态本身抛错（分不清）→ 直接返回 `（未授权，读不到）`，**不猜「无」**。
2. 授予后才 `getCalendar()` → `EventFilter.filterByTime(今天)` → `getEvents`：
   - 0 条 → `无`；
   - N 条 → `N 个，最近：<标题>（H:MM）`（按 `startTime` 取最早一条，时间不补零，`9:20` 样式）；
   - 读取抛错（无日历账户/数据服务异常）→ 同样归第三态 `（未授权，读不到）`，细节进 hilog。
3. 诊断日志（永久，便于下次复算）：`granted events=N`、`readable calendars=N`、
   `permission not granted -> unreadable`、`read failed -> unreadable`。

未选 (a)（启动时 `ensureCalendarLike()` 弹权限框）的原因：冷启弹权限框会打断首次启动，
且第三态本来就要求「未授权」可表达；工具路径（`HostBridge.ets:346`）的权限流程保持原样未动。

## 3. 验证（每一态都是：操作 → 落盘原文 → 证据）

### 3.1 静态检查 + 部署

```
$ bash scripts/test.sh arkts
  ✓ arkts（86 个文件）                          ← 全部通过（通过 1）

$ bash scripts/deploy.sh <serial>
  ==> 构建 HAP… → BUILD SUCCESSFUL → Installing artifacts… → start ability successfully. Smoke: PASS
  进程已重启：OLD_PID=15629 → NEW_PID=15910
```

### 3.2 三态实测

**① 有日程**：经反向桥 `calendar.add` 往应用默认日历加 2 条测试事件（返回 `id:428 / id:429`，标题带「（可删）」），
重启 App 后：

```
- 时间：2026-11-30 01:01
- 今天的日程：2 个，最近：三态验收 A（可删）（10:00）
```

卡片侧（负一屏 `uitest dumpLayout` 原文，`WidgetCard.ets:85` 的 `calendarLabel` 非空分支）：

```
"text":"HarmonyGo"
"text":"空闲"
"text":"1+1 = 2"
"text":"今天 2 个，最近：三态验收 A（可删）（10:00）"    ← 新增的日程行
"text":"记住 1 件事"
"text":"「今天剩下的安排是什么？」"                       ← guessQuestion 也随日程出现
"text":"内容更新于 01:04"
```

注：卡片推送受 `WidgetState.publish` 去重（status/summary/memoryCount 不变就不 push），
所以验证时先发一条本机规则消息（`1+1`→`1+1 = 2`）触发一次发布；这属于既有行为，未改。

**② 无日程**：删掉 428/429（系统日历 App 里删除，已确认日历页不再出现「三态验收」），重启 App：

```
- 时间：2026-11-30 01:11
- 今天的日程：无
```

**③ 无权限**（设置页可安全撤销，已恢复）：
设置 → 应用和元服务 → 应用 → HarmonyGo → 日历访问权限 → 「读取」→「禁止」
（页面原文：`读取, 禁止`；`bm dump` 同步变为 `reqPermissionStates[5] = -1`）。重启 App：

```
- 时间：2026-11-30 01:07
- 今天的日程：（未授权，读不到）
```

```
11-30 01:07:49.301 I A00000/com.qtepp.harmonygo/NodeHost: device-state calendar: permission not granted -> unreadable
```

恢复：同一页「读取」→「仅此应用日程」→ `bm dump` 回到 `0`，重启 App：

```
- 时间：2026-11-30 01:09
- 今天的日程：2 个，最近：三态验收 A（可删）（10:00）      ← 恢复后与撤销前一致
```

（此时测试事件还在；随后清理，清理后 01:11 快照回到「无」，见 ②。）

### 3.3 现场清理

- 测试事件 428/429 已删除：系统日历当天 dump 只剩 WeLink 的 4 条，无「三态验收」；
- 权限已恢复为 `仅此应用日程`（`reqPermissionStates` 第 6 项 `0`）；
- 负一屏卡片已重新发布：dump 中「今天 2 个…」消失，只剩 `2+2 = 4 / 记住 1 件事 / 内容更新于 01:11`；
- 最终落盘快照是「无」（01:11 / 01:12 两次启动一致）。

## 4. 没做 / 没验（诚实清单）

1. **账户日历读不到**：WeLink 等账户日程需要 `READ_WHOLE_CALENDAR`（system_basic、user_grant、ACL 使能，
   需 AGC 受限权限审核后写白名单；本机权限设置页只提供「仅此应用日程 / 禁止」，选择器 dump 原文只有这两项）。
   超出本单边界（本单只许动 `NodeHost.ets` + 本文件），未改 `module.json5`，未申请权限。
   **下一刀**若要做：`module.json5` 声明 + ACL profile + AGC 受限权限 → 验证同一 `calendar.list` 能读到 WeLink 事件。
2. **第三态下卡片的渲染**：`WidgetState.readTodayEventsLabel` 只过滤 `body === '无'` 与
   `body.startsWith('（读不到')`；新第三态文本是 `（未授权，读不到）`，按代码推断卡片会显示
   `今天 （未授权，读不到）`（而不是像旧文案那样整行隐藏）。本单按派单要求的固定文案写，
   **未运行时验证**（需要再撤一次权限 + 触发卡片发布）；若要「不可读时整行隐藏」，需在
   `WidgetState.ets:248-252` 的过滤里补一条——那是卡片显示逻辑，本单边界外，留给主线决定。
3. 未 commit、未改 `scripts/test.sh`、未改 `WidgetCard.ets`/`WidgetState.ets`。

## 5. 复算命令（下一个人怎么验）

```bash
HDC=/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc
S=<serial>
# 三态落盘
"$HDC" -t "$S" shell "cat /data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files/workspace/DEVICE-STATE.md"
# 启动那一刻的判定过程（hilog 缓冲区会滚，重启后立刻抓）
"$HDC" -t "$S" shell "hilog -x" | grep "device-state calendar"
# 权限授予状态（第 6 项 READ_CALENDAR：0=授予，-1=禁止）
"$HDC" -t "$S" shell "bm dump -n com.qtepp.harmonygo" | grep -A10 reqPermissionStates
# 系统日历里今天到底有什么（对照 WeLink 账户不可读）
"$HDC" -t "$S" shell "aa start -b com.huawei.hmos.calendar -a MainAbility"
"$HDC" -t "$S" shell "uitest dumpLayout -p /data/local/tmp/c.json >/dev/null 2>&1; grep -oE '\"text\":\"(上午|下午)[^\"]{2,40}\"' /data/local/tmp/c.json"
```
