# HarmonyGo 隐藏隐私状态机全景 + TLA+ 验证套件

> 扫描对象：本仓库 `entry/src/main/ets/**`（ArkTS 外壳）与 `host/**`、`.build/payload/node_modules/@deepseek-ai/**`（内嵌 dsh 运行时，0.2.2-rc.5）。
> 方法：只读逆向。把「一段代码里可以停留的逻辑状态」逐处抽出来，用 `状态 × 事件 × 守卫 → 下一状态` 的形式写成迁移表，再挑出与隐私承诺相关的状态机交给 TLC 穷举。
> 本文是**人读的扫描结论**；机器可执行的模型在 [`docs/tla/`](tla/README.md)，每个反例都能用 `bash docs/tla/run-tlc.sh` 复现。
> 证据格式：`文件:行`。凡是没有代码证据的判断，都标了「未验证」。

---

## 0. 一句话结论

HarmonyGo 把「写」这一侧做成了状态机：沙箱三档、审批逐次、升级严格单调、审计成对。
但「读」没有状态机——`read` 工具对绝对路径不设围栏，`read-only` 档只拦写不拦读；
「撤销」没有状态机——API key 被清空后仍以启动期环境快照继续可用，捆绑密钥还会在下次启动复活；
「导入」没有状态机——对端同步包里的 pinned 事实直接以 `asserted` 落库，下一次 pre-step 就注入云端 prompt，没有本机确认这一步。

这三条是本次扫描最值钱的发现，它们都不是文档里写的那套设计，而是代码里真实可达的状态。

---

## 1. 状态机总览

| # | 状态机 | 起点 | 终点/边界 | 隐私含义 | TLA+ |
|---|---|---|---|---|---|
| M1 | 消息出境判定 | 用户点发送 | 本机回答 / 云端请求 / 丢弃或排队 | 哪些字节离开设备 | —（见 §2 的判定表） |
| M2 | 审批 × 沙箱 × 工具调用 | 模型发起工具调用 | 执行 / 被拒 / 挂起 / 断线丢弃 | 谁能改文件、批准的是哪一次 | `PrivacyGate.tla` |
| M3 | 权限档位生命周期 | 启动期 env | 会话建档固化 / 一次性升级 | 档位是否真的跟随用户意图 | `PrivacyGate.tla` |
| M4 | 凭据生命周期 | 设置页保存/清空 | hot sync / 下次启动 / 冻结 env | 撤销是否即时、密钥是否可被读 | `VaultLifecycle.tla` |
| M5 | 用户本体事实 | 自动抽取 / 导入 | proposed / asserted / retired | 哪些记忆进 prompt | `MemoryLifecycle.tla` |
| M6 | 同步接收 | 「开始接收」 | 提交 / 中止 / 导入 | 外部字节能否落盘、落到哪 | `SyncIngress.tla` |
| M7 | 分享 / 互联入口 | 系统分享 / 局域网 | 草稿 / 内存日志 | 外部内容会不会自动变成 prompt | —（§6） |
| M8 | 落盘与导出 | 每轮对话 / 导出 | preferences / Markdown / 分享卡 | 静态数据里有什么 | —（§7） |

M1 / M7 / M8 没有单独建模：它们的状态空间几乎都是线性的，用判定表 + 证据比 TLA+ 更清楚；真正需要穷举交错的是 M2–M6。

---

## 2. M1 消息出境判定机

「这条消息会不会离开设备」由四个互不相关的布尔量决定，代码里没有任何单一入口能回答它。

### 状态与守卫

| 当前 | 事件 | 守卫 | 下一状态 | 副作用 | 证据 |
|---|---|---|---|---|---|
| 草稿 | 点发送 | 无附件 且 `matchLocalIntent` 命中 | 本机回答 | 不建 session、不发 prompt、不产生 token；标 `本机规则` | `Index.ets:1196-1210`、`LocalGate.ets:270-311` |
| 草稿 | 点发送 | 有附件（图片也算） | 强制走 agent | 本机 gate 被跳过（注释明说「an image is not a greeting」） | `Index.ets:1195-1196` |
| 草稿 | 点发送 | 未命中 gate、ACP profile | 云端请求 | 打开/复用 session，`session/prompt` 带文本块 | `Index.ets:1218-1224`、`Index.ets:1326-1340` |
| 草稿 | 点发送 | 未命中 gate、SDK profile 且有附件 | 只发文字 + 提示 | 图片被静默丢弃：「SDK 通道暂不支持图片输入，本次仅发送文字」 | `Index.ets:1216-1220` |
| 云端请求 | 服务端 `initialize` 的回执 | 默认模型 `promptCapabilities.image=false` | 图片永远发不出去 | `imagePrompts` 在 `initialize` 冻结；会话内切到视觉模型**不会**重开 | `AcpClient.ets:67-75`、`AcpClient.ets:128-135` |
| 云端请求 | 桥未连接 / 启动未完成 | — | 丢弃或排队 | 发送前的 latch/队列；排队内容只在本机 | `Index.ets:1326`、`Index.ets:1180-1193` |

### 隐藏点

- **E1｜本机 gate 是白名单，不是隐私模式。** 只有「问候/身份/感谢/告别/帮助/时间日期/四则运算」七类精确匹配会被本机拦下；同样一句「今天几号」带一张图，就直接进云端。没有「本次不联网」这种用户可选的档位（`LocalGate.ets:35-53`、`Index.ets:1195-1196`）。
- **E2｜图片准入是一次性决定。** `initialize` 时默认模型不支持图片，则整个进程都不支持；用户后来把会话切到视觉模型，界面仍会走「不支持」分支（`AcpClient.ets:67-75`、`Index.ets:1326`）。
- **E3｜「本机回答」并不等于「这条消息没有被记录」。** 本机 gate 的命中/未命中会被写进 `local-gate-cache.json`（最多 200 条、原文截断 200 字符、全小写），这是隐私政策没列出的第四类本机数据；粘贴进聊天的 key 也会被写进去，且没有任何遮蔽（`LocalGateCache.ets:1-17,76-115`）。
- **E4｜图片被拒时整条消息消失。** ACP 的图片准入/格式校验在 append 之前 return，而同一轮的文本也在 blocks 里；draft 已被 UI 清空，于是图文一起丢，transcript 里连痕迹都没有（`Index.ets:1325-1339` 对比 `1353-1360`、`ChatView.ets:3523-3532`）。
- **E5｜传输层错误可能静默丢答复。** `sendAcp` 把 `isTransportDrop` 当「重连流程会解释」直接 catch return；若 drop 发生在 prompt 帧发出前，既无错误行也无「已中断」提示，用户消息留在屏幕上像已发送（`Index.ets:1403-1405`）。
- **E6｜本机回答不在云端上下文里。** gate 命中的轮次只写本地 transcript，不进 dsh session 日志；同会话继续追问时模型看不到那几轮，而 UI 上看不出差异（`Index.ets:1206-1208`）。

---

## 3. M2 审批 × 沙箱 × 工具调用机

这是整套系统里唯一有完整状态机的地方，也是文档写得最自信的地方。它由三套状态叠加：

- 沙箱模式：`read-only` / `workspace-write` / `danger-full-access`（`dsh-sandbox-policy:27-31`）
- 审批策略：`ask` / `never`（`dsh-user-approval:37`）
- 单次调用：`idle → sandboxed → (executing | denied → pending → executing/failed) → done/failed`

### 3.1 关键迁移

| 当前 | 事件 | 守卫 | 下一 | 副作用 | 证据 |
|---|---|---|---|---|---|
| 无调用 | `write/edit` 触达沙箱 | 路径在可写根内，或档位 danger | executed | 写盘，**不审计、不询问** | `dsh-fs-sandbox:175-188` |
| 无调用 | 同上 | 档位 read-only | denied | 返回 `FS_SANDBOX_DENIED` + 升级提示，不审计 | `dsh-fs-sandbox:179`、`dsh-sandbox:141-153` |
| denied | 模型重试，带 `sandbox_permissions` + 非空 `justification` | 目标严格更宽、有 approver/agent、策略 ask | pending | 写 `approval/asked`；工具调用阻塞；不执行 | `dsh-sandbox:168-191`、`dsh-user-approval:153-162` |
| pending | 用户点「允许」 | 应答帧到达 | executed | 写 `approval/decided=allowed-once`；**仅本次调用**用目标档位；不写 `sandbox/mode` | `dsh-acp:1112-1114`、`dsh-sandbox:183` |
| pending | 用户点「拒绝」/任何非 `allow-once` | — | failed | 审计 rejected；不执行 | `dsh-acp:1113-1114` |
| pending | 策略 never | — | failed | 直接 rejected，但**仍写 asked + decided 两行**；不问人 | `dsh-user-approval:197-201` |
| pending | 无 answerer（SDK profile、subagent、断线） | waterfall 回退 | failed | unavailable；不执行 | `dsh-user-approval:201` |
| pending | 用户始终不答 | **无超时** | pending（无限） | turn 不结束、prompt 槽被占、审计只有 asked | `Index.ets:1831-1843`、`dsh-acp:1111` |
| pending | 桥断开 | — | 服务端 unavailable / 客户端丢弃弹窗 | 客户端 `failAll` 只结算**出站**请求，审批帧无去处；只有重连后 `session/close` 才 abort 成 cancelled | `AcpClient.ets:347-355`、`Index.ets:1885-1893`、`Index.ets:1936-1958` |

### 3.2 隐藏点

- **A1｜「无人回答 = 无限挂起」，不是 fail-closed。** 客户端弹窗没有计时器，服务端 `conn.request(session/request_permission)` 没有超时；不点按钮，turn 永远不结束，同会话后续 prompt 被 `a prompt is already in flight` 拒绝。代码注释「unanswered dialogs fail closed」只在「没有 answerer」时成立，不在「有 answerer 但用户没答」时成立（`Index.ets:1831`、`AcpClient.ets:167-171`、`dsh-acp:738-740`）。
- **A2｜读不受栅栏约束，`read-only` 只拦写。** `dsh-fs-sandbox` 只在 mutation 上做 containment，读直接透传；`dsh-tool-fs` 的 `read` 只 `ctx.fs.resolve` + `stat`，不查策略。`HOME` 被注入为 `filesDir`，`~` 会展开，模型从工具结果的绝对 `<path>` 就能推出 `~/dsh-home/.api-key`。**这是本次扫描的最高危项**（`dsh-fs-sandbox:73-74`、`dsh-tool-fs:195-206`、`NodeHost.ets:142-153`、`AppConfig.ets:154-160`）。
- **A3｜审批弹窗是盲签。** 桥发给客户端的 `request_permission` 只有 `{sessionId, toolCall:{toolCallId}, options:[allow-once, reject-once]}`；工具名、路径、目标档位、模型 justification 全被剥掉，弹窗标题回落到「工具请求」。审计里却有完整的 `reason`（`dsh-acp:1098-1110`、`Index.ets:1834-1840`、`dsh-user-approval:157-162`）。
- **A4｜弹窗不区分会话。** `session/update` 按 sessionId 过滤，`onPermission` 不过滤，且只有一个槽位；turn 进行中切会话/切项目后，旧会话的升级审批会盖在当前 UI 上，点「允许」批准的是旧会话（`Index.ets:399-401`、`Index.ets:1684-1687`、`Index.ets:1832-1834`）。
- **A5｜应答是 fire-and-forget。** 先清 UI 再发送；`tcp === null` 直接 return，`send().catch(()=>{})` 吞错；客户端进入「已作答」而服务端仍 pending（`Index.ets:1845-1853`、`AcpClient.ets:215-225`）。
- **A6｜断线窗口的审计缺口。** `approval/asked` 在询问前写、`decided` 在决定后写；挂起/断线/force-stop 会留下 asked-only，而校验层不要求配对（`dsh-user-approval:153-169`、`dsh-session-format-v0-to-v1:35-36`）。
- **A7｜自研插件绕开沙箱栅栏。** `html`、`git`、`ontology`、`python` 用 `node:fs` 直写，不查 `sandboxMode`；`read-only` 档下仍能写工作区、写 `dsh-home/ontology.db`（持久画像）并注入未来会话（`dsh-tool-html/index.js:66-86`、`dsh-tool-git/index.js:423-460`、`dsh-ontology/lib/store.js:169`）。
- **A8｜office 用的是「部署默认档」而不是「会话解析档」。** 老会话以 read-only 建档、本次以 workspace-write 启动时，stock `write` 仍拒、`office_write_*` 却放行（`dsh-tool-office/lib/fsx.js:51-63`、`dsh-sandbox-policy:174-184`）。
- **A9｜策略 never 的审计噪声。** `sandbox_permissions` 参数在 danger/never 下仍被 advertise；模型照写就得到 `REJECTED`/`INVALID_ARGUMENT`，但审计里仍出现「asked」——没有人被问过（`dsh-user-approval:39-41,197-201`、`dsh-tool-fs:1920-1946`）。
- **A10｜升级只对本次调用、只允许变宽。** 同一 turn 下一次越界写要再问一次；用户容易审批疲劳；反过来永远无法在单次调用里变窄（`dsh-sandbox:97-109,158-191`）。

---

## 4. M3 权限档位生命周期机

档位不是「一个设置」，而是四份状态的叠加：启动期 env、会话建档时固化的三条日志、单次调用授权、以及插件各自读到的默认值。

```
       设置页选档
           │ saveRuntimeChoice (只写 preferences)
           ▼
      重启 App ──► NodeHost 注入 DSH_PERMISSION_MODE ──► sandbox-policy.defaultMode
                                                              │
             新会话 session/new ──► pinInitialPermission ──► 日志三条：
                                                              permission/preset
                                                              sandbox/mode
                                                              approval/policy
                                                              │
             老会话 resume/restore ──► 用日志里的旧档，永不跟随新默认
```

| 当前 | 事件 | 下一 | 副作用 | 证据 |
|---|---|---|---|---|
| 用户改档 | Settings 点确定 | 仅 preferences | 本次运行不生效；提示重启 | `AppConfig.ets:392-402`、`SettingsSheet.ets:701` |
| 重启 | NodeHost 启动 | env 固化 | 只影响此后新会话 | `NodeHost.ets:133-153`、`dsh-base/cordis.patch.yml:240-262` |
| 新会话 | `agent/created` 且三值全空 | 写入三条日志 | 会话终生保留该档 | `dsh-permission-presets:376-395` |
| 旧会话 | resume | 沿用旧档 | danger 老会话在收窄后仍全放行零审批 | 同上 |
| 升级 | allowed-once | 单次调用 | 不写 `sandbox/mode`；下次再问 | `dsh-sandbox:158-191` |

**隐藏点**
- **P1｜「我把权限收紧了」是错觉。** 收窄只影响新会话；旧会话永久保留建档时的档位，包括 `danger-full-access` + `never`；设置页自己也写着「档位在会话创建时固化，重启后仅新会话生效」（`dsh-permission-presets:376-395`、`SettingsSheet.ets:701`）。
- **P2｜DirGrant 把「一次选目录」变成永久可写边界。** 授权以 `READ|WRITE` 持久化、启动时重新 activate、目录成为项目会话 cwd 即可写根；解绑时 `revokePermission` 失败被吞掉（`DirGrant.ets:36-99`、`Index.ets:2800-2834`）。
- **P3｜会话 cwd 就是可写边界，而且可以 live 移动。** SDK profile 的 `session/working-directory/set` 会把已有会话的边界整体搬家并持久化；ACP profile 则拒绝 cwd 不一致的 resume（`DshClient.ets:122-129`、`Index.ets:913-925`、`dsh-sandbox-policy:186-191`、`dsh-acp:1184-1212`）。
- **P4｜默认档是 read-only 的 dsh 语义 ≠ 本应用的 read-only。** 本应用把「只读」当作隐私档宣传，但它只约束 stock 文件工具的写（见 A7/A8/A2）。

---

## 5. M4 凭据生命周期机

API key 同时存在于四个地方，`effective = store ?? env`，而 `env` 是启动期快照，永不热更新。

```
preferences(saved) ──┐
                     ├─► AppConfig.apiKey ──► <dsh-home>/.api-key ──► credentials-live 轮询
rawfile/secrets.json ┘         │                       │
   (bundled fallback)          │                       └─► credentials.set/unset ──► store
                               └─► NodeHost 启动写文件 ─► bootstrap 读 DSH_KEY_FILE
                                                          └─► process.env.DEEPSEEK_API_KEY（冻结）
effective = store ≠ ∅ ? store : env
```

| 当前 | 事件 | 下一 | 副作用 | 证据 |
|---|---|---|---|---|
| 无 key | 设置页保存 | staged 文件原子替换 + syncPending | ~1.5s 内 hot set；不重启 | `AppConfig.ets:130-145,190-220`、`dsh-credentials-live:72-90` |
| 有 key | 设置页清空 | staged 文件 unlink + store unset | **env 快照仍是旧 key** | `AppConfig.ets:169-186`、`dsh-credentials-live:22-25` |
| 清空后 | 下一次启动 | `saved` 空 → 回落 `secrets.json` | 捆绑 key 复活 | `AppConfig.ets:122`、`AppConfig.ets:405-417` |
| 任意 | `syncOnce` 失败 | `seen` 不前进，下个 tick 重试 | 最多 1.5s 的「界面已清、运行时仍用旧值」窗口 | `dsh-credentials-live:62-90` |
| git token | 清空 | 文件删除 | `push` 立即失败 `GIT_NO_TOKEN` | `AppConfig.ets:148-177`、`dsh-tool-git:607-625,716-721` |

**隐藏点**
- **K1｜清空 API key 不会撤销。** 运行时继续用冻结的 env 值直到进程重启；注释自己写了这一点（`dsh-credentials-live:22-25`）。TLC 反例：`Vault-hunt-env.cfg`。
- **K2｜捆绑 key 会在「用户已清空」后复活。** 只要 HAP 里带了 `rawfile/secrets.json`，`saved` 为空时 `load` 就回落到它，下次启动又把 staged 文件写回（`AppConfig.ets:122`）。TLC 反例：`Vault-hunt-bundled.cfg`。
- **K3｜git token 是正确做法的对照组。** 工具每次 push 都重新读文件，删文件即撤销；说明 API key 的问题不是「做不到」，而是走了 env 快照（`dsh-tool-git:607-625`）。
- **K4｜key 的可读面。** `.api-key` / `.git-token` 是 0600，但模型与文件同 uid；结合 A2，可读（`bootstrap.cjs:99-147`、`AppConfig.ets:148-177`）。
- **K5｜密钥不进 env 只解决「日志泄漏」，不解决「模型读」。** NodeHost 特意用 `DSH_KEY_FILE` 绕开 node-bridge 的 env dump，但没限制 read（`NodeHost.ets:112-128`、`bootstrap.cjs:299-311`）。
- **K6｜`.api-key` 还会被当成 GitHub token 发去 github.com。** `git push` 的 `readToken()` 候选列表是 `[.git-token, .api-key]`；没配 git token 时，用户的 DeepSeek key 会作为 Basic-auth 用户名发往 `github.com`，失败报 `GIT_AUTH_FAILED` 而不是 `GIT_NO_TOKEN`（`@ohos/dsh-tool-git/index.js:611-632,746-760`）。这是把模型供应商凭据送到第三方域名的真实可达状态。
- **K7｜清空后重启会直接启动失败。** `NodeHost.boot()` 在 `apiKey` 为空时直接抛「未配置 DeepSeek API Key」，运行时根本不起（`NodeHost.ets:71-73`）。结合 K1/K2：要么旧 key 继续用，要么应用起不来，没有「以无凭据启动、只做本机功能」这一档。
- **K8｜0600 可能被自己的 debug 定时器放宽（未验证）。** `chmodTree` 每 10s 把树内文件改 0644，只对 key 文件特判 0600；`.credentials.yaml`/`.git-token` 可能被放宽，进而触发 provider 的 `assertOwnerOnly` 让热更新整体失效到重启（`bootstrap.cjs:73-90,143-153`、`dsh-credentials-local:92-105`）。真机 STATUS 两条记录互相矛盾（644 vs 600），**未验证**。

---

## 6. M5 用户本体事实机

```
 absent ──AutoCapture──► proposed ──Confirm──► asserted ──Forget──► retired
   │                        │                    ▲
   │                        └──Reject──► rejected（真实实现是 DELETE）
   └────────ImportPinned───────────────► asserted（无本机确认）
```

`injected = { f : status[f] = asserted ∧ f ∈ pinned }`，在 `agent/pre-step` 计算；只有 `pinned` 谓词（姓名/语言/过敏/饮食/沟通风格）会进 prompt。

| 当前 | 事件 | 下一 | 隐私含义 | 证据 |
|---|---|---|---|---|
| absent | turn-stopping 自动抽取 | proposed | 不进 prompt、不进 search、不随 bundle 同步 | `dsh-ontology/index.js:918-941`、`store.js:88-100` |
| proposed | 面板「接受」 | asserted | 下一条 prompt 起注入 | `store.js:622-667` |
| asserted | 面板删除 | retired | 下一次 pre-step 发「removed」通知 | `index.js:948-1000`、`injection.js:57-72` |
| absent | 导入对端 bundle 的 pinned 事实 | **asserted（直接）** | 下一次 pre-step 立刻注入，无本机确认 | `store.js:1222`、`store.js:1099-1230` |
| asserted | 导入 tombstone | retired | 删除跨设备传播（本地更新值优先） | `store.js:1280-1310` |

**隐藏点**
- **O1｜跨设备导入绕过确认门。** `importBundle` 写 `status: "asserted"`、`pinned: spec.pinned`、`source_kind: import`，版本号自增触发注入；面板没有「逐条确认」。TLC 反例：`Memory-hunt-import.cfg`（`store.js:1222`）。
- **O2｜导入可以取代本地值。** 单值谓词按 `valid_from` 新者胜，导入的「过敏」可以覆盖本机写过的值；冲突只回报在 `counts.conflicts` 里（`store.js:1230-1280`）。
- **O3｜删除不会注入，但「删除后又被导入」会复活。** tombstone 只在 `retired_at` 不早于本地 `valid_from` 时生效；对端重新添加被视为更新（`store.js:1280-1310`）。
- **O4｜自动抽取是本地的，不调模型。** 这是正确的隐私设计：候选只写 `proposed`，不花 token、不出境（`index.js:918-941`、`lib/auto-capture.js`）。
- **O5｜`remember` 不走候选队列。** 工具动作 `remember` 直接写 `status='asserted'` + `pinned=spec.pinned`，`source_kind` 由模型自报；`propose` 只是提示词里的**约定**，没有任何强制。也就是说「先提议、用户确认」只覆盖自动抽取，不覆盖模型主动记忆（`store.js:429,563`、`index.js:586`）。
- **O6｜模型可以自写 bundle 再 import。** `import` 的路径守卫只要求落在 `$HOME`（filesDir）内，而 `write` 工具能写工作区；模型因此可以「写一个 bundle → import」把任意 pinned 事实写进长期记忆，来源记为 `bundle:<file>`（`index.js:479-502`、`store.js:1088-1315`）。
- **O7｜删除不等于不可读。** `search history:true` 仍返回 retired 行的 object；`snapshot.json` 的 `deleted` 保留最近 10 条已删值；`exportBundle` 的 tombstone 带已删事实并随项目同步出境；已注入的 durable 消息还留在该会话历史里，删除只是追加一条「不要再用旧值」的通知（`store.js:789-830,986-1010,930-950`、`index.js:948-1004`）。
- **O8｜本地删除可被对端重新导入复活。** import 的 duplicate 检查只查 live 事实，不查本地 retired/tombstone；对端仍是 live 的同一事实再次导入就会重新 asserted（`store.js:1246-1256`，注释自认「删掉的可能从另一台回来」）。

---

## 7. M6 同步接收机

接收端是一个「单人闸机」的设计，但代码里的闸机只挡「配对码错」，不挡「第二个人」和「没握手的人」。

### 接收端状态

```
IDLE ──Open──► LISTENING ──hello(code ok)──► HANDSHAKEN ──file/chunk──► RECEIVING
                   │                            │                          │
                   ├──hello(code bad)──► ABORTED（deny + 关监听）           │
                   ├──connect（第 2 个）──► 再开一个 SyncSession（共享 code/staging）
                   └──Stop/面板消失──► IDLE（只关最后一个 conn）             │
                                                                  done ──► COMMITTED
                                                                  任意错误 ──► ABORTED
```

| 当前 | 事件 | 守卫 | 下一 | 副作用 | 证据 |
|---|---|---|---|---|---|
| IDLE | 开始接收 | — | LISTENING | `listen(0.0.0.0:4519)`；6 位码 `Math.random()` | `ProjectSync.ets:1028-1050`、`ProjectSync.ets:369-373` |
| LISTENING | 新 TCP 连接 | **无**（不看已有 conn） | LISTENING + 新 session | 共享同一 code / staging；`this.conn` 被覆盖，旧连接不关 | `ProjectSync.ets:1051-1073` |
| LISTENING | hello 码错 | — | ABORTED | deny + `finish` + 关监听（每个窗口只有一次猜测） | `ProjectSync.ets:808-813` |
| LISTENING | `file` 帧 | **不要求先 hello** | RECEIVING | 在 staging 建文件写数据；可无限发帧重置 30s 看门狗 | `ProjectSync.ets:867-892`、`ProjectSync.ets:757-781` |
| HANDSHAKEN | sessions blob 拼齐 | — | 不变 | **立即** `importSessions` 写会话库（早于文件提交） | `ProjectSync.ets:845-848`、`SyncSheet.ets:345-347` |
| RECEIVING | `done` | 不校验 filesDone/bytes | COMMITTED | 逐文件 `rename`；同名跳过；**逐条提交、无回滚** | `ProjectSync.ets:910-913`、`ProjectSync.ets:973-1002` |
| 任意 | 提交循环抛错 | — | ABORTED（部分已提交） | 已 rename 的文件留在工作区，staging 被删 | `ProjectSync.ets:1003-1007` |

**隐藏点**
- **S1｜一个接收窗口可被多个会话共享。** 没有 second-connection guard；两个 session 共享同一 staging 目录与同一配对码，交错写。TLC 反例：`Sync-hunt-session.cfg`（`ProjectSync.ets:1051-1073`）。
- **S2｜未握手也能写 staging。** 只有 hello 校验配对码；`file/chunk` 不要求握手，任何局域网对端可无码写 `cacheDir/sync-incoming`、耗尽 cache（`ProjectSync.ets:867-892`）。文档「码不对一个字节都不写」只对 hello 路径成立。
- **S3｜会话先于文件落库。** v2 的 sessions blob 一到就导库；随后传输失败照样留下会话。TLC 反例：`Sync-hunt-sessions.cfg`（`ProjectSync.ets:845-848`）。
- **S4｜提交不是事务。** 逐文件 rename，异常时部分树留下、无法重试也不能回滚，反驳文档「中断/取消不会留下半个项目」（`ProjectSync.ets:973-1007`、`docs/PROJECT-SYNC.md:14-15`）。
- **S5｜停止接收只关最后一个连接。** `close()` 只关 `this.conn`；被覆盖的旧连接继续可写；退后台不关监听（`ProjectSync.ets:1078-1100`、`EntryAbility.ets:76-81`）。
- **S6｜配对码不是密码学随机，且明文上线。** `Math.random()` 20 bit、hello 里明文；同网段被动嗅探即可拿到（`ProjectSync.ets:369-373,560`）。码错即关监听让爆破不可行，但 DoS 可行。
- **S7｜路径穿越有字符串守卫，但没有 symlink 处理。** `resolveInside` 做前缀比较；工作区里若有符号链接，理论上可逃逸（是否可由模型创建链接**未验证**）。

---

## 8. M7 分享 / 互联入口，M8 落盘与导出

### 分享（系统 ShareKit → 应用）

`EMPTY → PENDING（listener 未注册：冷启动窗口）→ DELIVERED`。文本只进草稿，图片先复制到 `filesDir/shared` 再转码到 `picked`，**不会自动发送、不自动进对话**（`ShareInbox.ets:37-92`、`Index.ets:336-359`）。单槽 pending：注册前的第二次分享会覆盖第一次；同一次分享只取第一条文本、第一张图（`ShareInbox.ets:44-73`）。

### 互联（LAN 文本）

`0.0.0.0:4518` 无配对码、无认证；收到的文本只进面板内存 log（最多 30 条），不落盘、不进 ChatModel（`Interop.ets:213-222`、`InteropSheet.ets:42-44,279-293`）。「不自动进对话」是**因为没写这条路**，不是有守卫；产品红线只写在文档里（`docs/INTEROP-PRODUCT.md:72`）。

### 落盘与导出

| 数据 | 位置 | 加密 | 证据 |
|---|---|---|---|
| 会话 UI 缓存（最近 200 条） | `preferences: session.<id>` 明文 JSON | 无 | `ChatModel.ets:227,337` |
| 服务端会话日志 | `dsh-home/sessions/*.zstd` | 无（压缩非加密） | AGENTS §2 / `docs/ARCHITECTURE.md` |
| API key / git token | `dsh-home/.api-key` / `.git-token`，0600 | 无 | `bootstrap.cjs:99-147` |
| 用户本体 | `dsh-home/ontology/ontology.db` | 无（`node:sqlite` 无 SQLCipher） | `AGENTS.md#status-blocked` |
| 本机 gate 缓存 | `filesDir/local-gate-cache.json`，最多 200 条原文 | 无 | `LocalGateCache.ets:1-17` |
| 导出 Markdown | 工作区文件，可分享 | 无 | `Export.ets:27-60` |

**隐藏点**
- **D1｜密钥遮蔽只发生在渲染层。** `SecretMask` 在 `ChatView` 渲染时替换 `sk-…`/`ghp_…`/JWT 等，但存储、导出、复制仍是原文（`SecretMask.ets:15-65`、`ChatView.ets:1825-1829`）。
- **D2｜隐私政策列的本机数据少了三类。** 政策只列「会话 / 项目与设置 / API key」；实际还有 gate 缓存、`shared`/`picked` 图片、本体库（`docs/privacy.html` §2、`LocalGateCache.ets`、`ShareInbox.ets:104-123`、`dsh-ontology`）。
- **D3｜分享进入的图片在用户点发送前就被平台解码。** `transcodeToJpeg` 在落地时立即 `createImageSource`/`createPixelMap`，不可信图片进入解码器早于任何确认（`Index.ets:1549-1605`）。
- **D4｜同步导入的会话文本未经清洗。** `stripSessionImages` 只清图片，`text/note/toolOutput/trace.input/output/title` 原样入库，标题由发送方控制（`ChatModel.ets:158-173,450-485`）。

---

## 9. 隐藏点总表

风险分级：**S** = 机密出境/越权写入；**A** = 可用性/知情同意；**B** = 数据卫生/文档不符。

| ID | 级别 | 一句话 | 证据 | TLA+ |
|---|---|---|---|---|
| A2 | S | `read` 不设围栏，`read-only` 只拦写，`.api-key`/`.git-token` 可被模型读进 prompt | `dsh-fs-sandbox:73-74`、`dsh-tool-fs:195-206` | `privacy-gate-secret` |
| O1 | S | 对端 bundle 里的 pinned 事实无本机确认直接注入云端 prompt | `store.js:1222`、`index.js:948-1000` | `memory-import` |
| O5 | S | `remember` 直接写 asserted+pinned（`source_kind` 自报），不经候选队列 | `store.js:429,563`、`index.js:586` | 未建模 |
| O8 | A | 本地删除的事实可被对端再次导入复活（不查 tombstone） | `store.js:1246-1256` | 未建模 |
| O7 | B | 已删除值仍可经 `search history:true`、`snapshot.deleted`、tombstone 导出读出 | `store.js:789-830,986-1010` | 未建模 |
| K1/K2 | S | 清空 API key 不撤销（env 冻结），捆绑 key 下次启动复活 | `dsh-credentials-live:22-25`、`AppConfig.ets:122` | `vault-clear-env` / `vault-clear-bundled` |
| K6 | S | 没配 git token 时，DeepSeek key 被当作 GitHub token 发往 github.com | `@ohos/dsh-tool-git:611-632,746-760` | 未建模 |
| K7 | A | 清空 key 后重启：直接「未配置 API Key」启动失败，没有无凭据模式 | `NodeHost.ets:71-73` | 未建模 |
| A4 | S | 审批弹窗不区分会话，可批准另一个项目/会话的写入 | `Index.ets:1832-1834` | 未建模 |
| P2 | S | DirGrant 一次授权 = 永久可写边界，撤销 best-effort | `DirGrant.ets:71-99` | 未建模 |
| A7 | S | `html/git/ontology/python` 用 `node:fs` 直写，read-only 档下仍写 | `dsh-tool-html:66-86`、`dsh-tool-git:423-460` | 未建模 |
| S1 | S | 一个接收窗口可被多个会话共享（同 code、同 staging） | `ProjectSync.ets:1051-1073` | `sync-two-sessions` |
| S3 | A | 会话先于文件提交导入，失败仍留库 | `ProjectSync.ets:845-848` | `sync-sessions-early` |
| A1 | A | 不答审批 = turn 无限挂起，非 fail-closed | `Index.ets:1831-1843` | `privacy-gate-hang` |
| E4 | A | 图片准入/格式被拒时，同一轮的文本也一起消失且不进 transcript | `Index.ets:1325-1339` | 未建模 |
| E5 | A | 传输层 drop 可能静默丢答复，界面像已发送 | `Index.ets:1403-1405` | 未建模 |
| A3 | A | 审批弹窗盲签（无工具名/路径/档位/理由） | `dsh-acp:1098-1110` | 未建模 |
| A5 | A | 应答 fire-and-forget，发送失败被吞 | `AcpClient.ets:215-225` | 未建模 |
| A6 | A | 审计对可只写一半；asked ≠ 问过人类 | `dsh-user-approval:153-169` | 未建模 |
| A8 | A | office 读部署默认档，跨档绕过 | `dsh-tool-office/lib/fsx.js:51-63` | 未建模 |
| A9 | A | never 策略仍写 asked/decided；模型收到 REJECTED 循环 | `dsh-user-approval:197-201` | 未建模 |
| P1 | A | 档位只影响新会话；旧 danger 会话永不收窄 | `dsh-permission-presets:376-395` | 未建模（`PrivacyGate` 固定单档） |
| S2 | A | 未握手也能写 staging（cache 写/磁盘耗尽） | `ProjectSync.ets:867-892` | 部分（`SyncIngress` 只要求 accepted） |
| S4 | A | 提交非事务，异常留部分树 | `ProjectSync.ets:973-1007` | 未建模 |
| S5 | A | 停止接收只关最后一个连接；退后台不关监听 | `ProjectSync.ets:1078-1100` | 未建模 |
| S6 | B | 6 位码 `Math.random()`、明文 hello | `ProjectSync.ets:369-373,560` | 未建模 |
| D1 | B | 密钥遮蔽只在渲染层，落盘/导出原文 | `SecretMask.ets:15-65` | — |
| D2 | B | 隐私政策漏列 gate 缓存/分享图片/本体库 | `docs/privacy.html` §2 | — |
| E3 | B | 本机 gate 缓存 200 条原文 | `LocalGateCache.ets:1-17` | — |
| S7 | B | `resolveInside` 不处理 symlink | `ProjectSync.ets:278-286` | 未建模 |
| M-1 | B | 文档说星闪分片 32KB，代码是 4KB | `NearLinkSync.ets:40`、`docs/PROJECT-SYNC.md:128` | — |

---

## 10. TLA+ 套件：证明了什么，击穿了什么

模型由 Leslie Lamport 发明的 TLA+ 书写，用 TLC 穷举。四个模块、十一个配置，全部可复现：

| 配置 | 期望 | 结果 | 状态数 |
|---|---|---|---|
| `privacy-gate-safe` | 6 条安全不变式全部成立 | ✅ 通过 | 8 050 |
| `privacy-gate-secret` | `SecretNeedsApproval` 被违反 | ✅ 反例 | 333 |
| `privacy-gate-hang` | `NoHangPastDeadline` 被违反 | ✅ 反例 | 3 793 |
| `vault-safe` | git 撤销、store 清理成立 | ✅ 通过 | 6 457 |
| `vault-clear-env` | 清空后 env 仍可用 | ✅ 反例 | 52 |
| `vault-clear-bundled` | 捆绑 key 复活 | ✅ 反例 | 2 |
| `memory-safe` | proposed/retired 永不注入、删除有通知 | ✅ 通过 | 523 |
| `memory-import` | 未确认事实被注入 | ✅ 反例 | 17 |
| `sync-safe` | 错码关端口、提交需完整清单 | ✅ 通过 | 1 535 |
| `sync-two-sessions` | 双会话可同时 accepted | ✅ 反例 | 47 |
| `sync-sessions-early` | 会话先于提交导入 | ✅ 反例 | 26 |

**被证明成立的性质**（不是「没测出问题」，是穷举状态图后无违反）：
1. 越界写永远有 danger 档或一次性授权（`NoWriteOutsideWithoutGrant`）。
2. 没有授权时 read-only 不产生任何写（`NoStandingWriteInReadOnly`）。
3. `never` 策略永不产生 `allowed`（`NeverNoGrant`）。
4. pending 审批期间无任何副作用（`PendingNoEffect`）。
5. 审计 `decided ≤ asked`（`AuditBalanced`）。
6. 断线后不存在 pending 审批（`NoApprovalAfterDrop`）。
7. proposed / retired 事实永不被注入（`NoProposedInjection` / `NoRetiredInjection`）。
8. 注入集合缩小时必有 removal notice（`NoSilentRemoval`）。
9. 错配对码关闭监听（`DeniedGuessClosesPort`）；`done` 只在清单齐备时提交（`DoneOnlyWithAllFiles`）。

**被反例击穿的「设计承诺」**：
1. 「机密只在审批后离开」——`read` 无围栏，直接击穿。
2. 「不答审批会 fail-closed」——无超时，turn 永久挂起。
3. 「清空 key 即撤销」——env 冻结 + 捆绑回落，击穿。
4. 「只有用户确认过的记忆进 prompt」——导入旁路，击穿。
5. 「一个接收端只服务一个会话」——无 second-connection guard，击穿。
6. 「会话随项目一起落地」——sessions blob 先落库，击穿。

复现：

```bash
mkdir -p .build/tla
curl -L -o .build/tla/tla2tools.jar \
  https://github.com/tlaplus/tlaplus/releases/download/v1.7.4/tla2tools.jar
bash docs/tla/run-tlc.sh
```

每个 `results/<name>.log` 保存完整反例轨迹（逐状态变量值）。

---

## 11. 修复优先级（按风险/成本）

1. **给读加围栏**（对应 A2）：在 `dsh-tool-fs` 的读路径上复用 `dsh-fs-sandbox` 的 containment；至少拒绝 `<filesDir>/dsh-home`、`<filesDir>/secrets`、`/proc/self/environ` 前缀。或让 ohos profile 增加 `dsh-tool-fs-read-fence` 插件，把 `read`/`readBytes` 的绝对路径限制在 workspace + 用户显式 @ 引用的文件。**这是唯一「一行不改就会被模型读走 API key」的项。**
2. **让撤销真的撤销**（K1/K2）：清空 key 时同时 `credentials.unset` 并让 `bootstrap` 支持「无 key」启动（不要只依赖 env 冻结）；删除打包 `secrets.json` 的发行路径，或至少让「用户清空」记一个 tombstone，阻止 bundled 回落。
3. **导入加确认门**（O1）：`importBundle` 对 `pinned` 事实写 `proposed` 或要求面板逐条接受；至少把 `source_kind=import` 的 pinned 事实在注入前标记为「来自其他设备，未确认」。
4. **审批超时与内容**（A1/A3/A4）：客户端为 `request_permission` 加计时器（超时 = reject-once）；桥把 `displayReason`/目标档位/路径带进 params；`approvalRequest` 改成按 sessionId 的 Map，切会话不覆盖。
5. **接收端单会话闸门**（S1/S2/S3）：`onConnect` 时若已有未完成 session 直接 close 新连接；`file/chunk` 也要求 `handshaked`；sessions 等 `done` 后再导入。
6. **档位语义统一**（P1/A8）：所有插件用 `ctx.sandboxPolicy.resolve({session})` 而不是部署默认；旧会话恢复时提示「本会话仍处于 X 档」。

---

## 12. 未验证清单（诚实边界）

- 真机上 `read` 打开 `~/dsh-home/.api-key` 的逐字节取证未做（代码路径成立：`resolve` 无 containment、`HOME=filesDir`、同进程同 uid）。
- 断线时服务端卡在审批 await 的工具是否一定响应 abort，未逐行追到 tool executor。
- force-stop 时 `approval/asked` 已 flush、`decided` 未 flush 的概率取决于 session checkpoint 策略，未读具体触发条件。
- 星闪传输层是否允许第三方设备向固定 UUID 写数据（H8）未验证。
- 后台/锁屏时 4518/4519 端口是否仍 LISTEN，未取证。
- 工作区能否存在符号链接（决定 `resolveInside` 可否被绕过），未验证。
- 导入的本地缓存会话是否会被后续 `resume` 当作模型上下文，未独立验证（按文档应不会）。

---

## 13. 扫描覆盖

- ArkTS：`pages/Index.ets`、`model/{AcpClient,AcpProtocol,ChatModel,DshClient,ShareInbox,Protocol,Export}.ets`、`common/{AppConfig,LocalGate,LocalGateCache,ProjectSync,NearLinkSync,Interop,SecretMask,PluginConfig}.ets`、`host/{NodeHost,DirGrant,Payload}.ets`、`view/{SettingsSheet,SyncSheet,InteropSheet,ChatView,OntologyPanel}.ets`、`entryability/EntryAbility.ets`。
- 运行时：`@deepseek-ai/dsh-sandbox`、`dsh-sandbox-policy`、`dsh-user-approval`、`dsh-fs-sandbox`、`dsh-tool-fs`、`dsh-acp`、`dsh-permission-presets`、`dsh-session`、`dsh-session-format-v0-to-v1`、`dsh-base/cordis.patch.yml`。
- 自有插件：`@ohos/dsh-ontology`（store/index/injection）、`@ohos/dsh-credentials-live`、`@ohos/dsh-tool-git`、`@ohos/dsh-tool-html`、`@ohos/dsh-tool-office`、`@ohos/dsh-tool-fs-search-js`。
- 文档口径：`AGENTS.md`、`docs/privacy.html`、`docs/PROJECT-SYNC.md`、`docs/INTEROP-PRODUCT.md`、`docs/STATUS.md`、`docs/SPIKE-ACP.md`。

---

## 14. 修复记录（2026-11-28）

分四批推进，只动「本仓自有代码 + 装配层」，不修改 dsh 包源码、不需要设备即可验证。已完成 18 项，其余明确列为未修。

### 14.1 已修

| ID | 缺陷 | 修法 | 关键位置 | 验证 |
|---|---|---|---|---|
| A2 | `read` / `read_image` 不受沙箱约束，可读 `.api-key`、`.git-token`、会话日志、本体库 | 新增 `host/read-fence.mjs`（纯 Node、无 dsh 依赖的拒绝列表）；装配期把它注入 `dsh-tool-fs` 的 `resolveRegularReadTarget`（两个读工具的唯一公共入口）；`NodeHost` 通过 `DSH_READ_DENY` 传入设备真实路径（dsh-home、patches、local-gate-cache、shared、picked、node.log、HAP `resources/`） | `host/read-fence.mjs`、`scripts/assemble-payload.mjs:189-215,290`、`entry/src/main/ets/host/NodeHost.ets:158-171` | `host/read-fence.test.mjs` 9/9；装配输出 `read fence: patched …`；payload 内 boot smoke（ACP initialize）通过；**设备上实际尝试读 `.api-key` 未验证（无设备）** |
| K6 | 没配 git token 时把 `.api-key` 当 GitHub token 发往 github.com | `readToken()` 只读 `.git-token`；缺 token 直接 `GIT_NO_TOKEN`，不再回落到别的服务凭据 | `@ohos/dsh-tool-git/index.js:618` | 插件套件 49/49（两条用例改为断言**不**回落） |
| K2 | 用户清空 key 后，捆绑 `rawfile/secrets.json` 下次启动复活 | preferences 增 `key_cleared` 墓碑；`load` 只在「从未清空过」时才读 bundled | `entry/src/main/ets/common/AppConfig.ets:76,109,133-142,154,163` | ArkTS 检查通过；逻辑单测在 LocalUnit 之外，未新增 |
| K1（客户端侧） | 清空 key 后运行时仍用冻结 env 旧 key，客户端继续发送新内容 | `dispatchSend` 在进入 ACP/SDK 前检查 `AppConfig.apiKey`，为空则只追加系统提示、不 append 用户轮次、不发 `session/prompt`；本机 gate 仍可用 | `entry/src/main/ets/pages/Index.ets:1232-1242` | ArkTS 检查通过 |
| A1 | 审批无人回答 → turn 无限挂起 | 客户端 120s 看门狗；超时对同一 id 自动 `reject-once` 并提示；回答/断线/页面销毁都清 timer | `entry/src/main/ets/pages/Index.ets:69,251,1862-1902,1904-1915,1948-1958` | ArkTS 检查通过 |
| S1 | 一个接收窗口被多个连接共享（同配对码、同 staging） | `connect` handler 入口判闸：已有 conn 或已结束则立即关闭新连接 | `entry/src/main/ets/common/ProjectSync.ets:1054-1069` | ArkTS 检查通过 |
| S3 | v2 sessions blob 到达即导入，早于文件提交 | blob 只暂存；`finish` 成功、逐文件 rename 之后再导入一次（同时消除原有重复导入） | `entry/src/main/ets/common/ProjectSync.ets:843-851,994-996` | ArkTS 检查通过 |
| S2 | 未握手（或配对码不对）的连接可以直接写 staging | `SyncSession` 增 `accepted` 闸门：只有配对码正确的 hello + 清单接受后才允许 T_FILE/T_CHUNK/T_SESSIONS 落盘，否则 `finish('未握手：先发清单')` | `entry/src/main/ets/common/ProjectSync.ets`（SyncSession.handle） | ArkTS 检查通过 |
| S4 | 提交不是事务：中途 rename 失败会留下半个工作区 | 提交前预检（源存在、目标不冲突），rename 失败时把已移动文件回滚到 staging，`report.files` 归零并报错 | 同上（finish 提交段） | ArkTS 检查通过 |
| S5 | 停止接收只关最后一个连接 | `SyncReceiver` 维护 `conns: Set<TCPSocketConnection>`，`close()` 逐个关闭并清空；连接关闭时移除 | 同上（SyncReceiver） | ArkTS 检查通过 |
| S6 | 6 位配对码只有 1e6 空间 | 改 8 位（1e8），两次随机采样拼接；UI 文案同步为「8 位配对码」 | 同上（makePairCode）、`view/SyncSheet.ets` | ArkTS 检查通过 |
| A3 | 审批弹窗只显示「工具请求」，看不到工具名/参数/目标档位 | ACP 的 `approval/request` 只带 `{sessionId, toolCall:{toolCallId}}`；客户端把审批与**紧邻的 `tool_call` update** 按 `toolCallId` 关联，取 `title` + `rawInput` 的 `command/file_path/path/url/...` 展示；无匹配时明说「无法关联到具体工具」，不编造。这是关联推断，不是协议字段 | `model/ApprovalQueue.ets`（`DETAIL_KEYS`/`describeToolCall`）、`pages/Index.ets` | ArkTS 检查通过 |
| A4 | 跨会话审批单槽覆盖：B 的请求顶掉 A，A 的 turn 挂到 120s 看门狗 | 审批改成按 `sessionId` 的 FIFO 队列：`ApprovalQueue` 每个 session 一条队列，入队/出队/超时都在模型层，UI 只读「当前该显示哪条」；同 session 排队、跨 session 互不覆盖 | 同上（`ApprovalQueue`）、`pages/Index.ets` | ArkTS 检查通过 + LocalUnit 覆盖排序/过期 |
| A8 | `office_write_*` 按「部署默认档」判 read-only，老会话换档重启后出现跨档绕过 | `lib/fsx.js` 新增 `sandboxModeOf(ctx, exec)`：优先 `sandboxPolicy.resolve({session})`（会话建档时固化的档位），取不到才回落 `ctx.fs.sandboxMode`；写入用会话档位判 | `@ohos/dsh-tool-office/lib/fsx.js:46-93` | 插件套件 42/42（新增两条：会话 read-only 压过部署 workspace-write；反向亦然） |
| A7 | `html`/`git` 用 `node:fs` 直写，read-only 档下仍改工作区 | 两个插件各加同样的 `sandboxModeOf`（会话优先）；`html` 的 `create`/`fill`/`chart`/`preset save|remove` 前置 `requireWritable`，`check` 在 read-only 下只分析不写基线；`git` 的 `clone`/`snapshot`/`pull`/`commit`/`push` 前置 `requireWritable`，`log`/`diff`/`status` 不受影响 | `@ohos/dsh-tool-html/index.js:1520-1550,1690-1835`、`@ohos/dsh-tool-git/index.js:828-865,955-962` | html 43/43（新增 2 条）、git 50/50（新增 1 条）、office 42/42 |
| E4 | 图片准入/格式被拒时整条消息消失（draft 已清、transcript 无痕） | 新增 `appendUnsent(text, attachPaths, reason)`：把用户轮次与 `未发送：…` 系统行一起落盘，保留原文与图片引用并明示未送达；两条早退路径改用它 | `entry/src/main/ets/pages/Index.ets`（sendAcp 图1/图2 分支） | ArkTS 检查通过（76 文件 0 error） |
| E5 | 传输层断开被 catch 静默吞掉，界面像已发送 | `isTransportDrop` 分支在重连流程未接管时追加「发送中断…是否送达未知」并 `settlePersist`；重连流程接管时不重复 | 同上（sendAcp catch） | ArkTS 检查通过 |
| P2 | DirGrant 撤销 best-effort：OS 授权撤销失败被吞，UI 仍宣称已解绑 | `DirGrant.revoke` 改为 `Promise<boolean>`；失败时保留绑定并 toast「系统授权撤销失败，绑定未解除」；仅成功才 `unbindDir` | `entry/src/main/ets/host/DirGrant.ets:86-112`、`pages/Index.ets`（unbindProjectDir） | ArkTS 检查通过 |

### 14.2 未修（含原因）

| ID | 为什么没在这一批修 |
|---|---|
| K1 根因 | 撤销要即时，必须让 `credentials.resolve` 不再回落到启动期 env 快照（dsh `credentials-local` 行为），或在 bootstrap 层支持「无 key 运行」；两者都改运行时语义，需真机验证，不能只靠本地推断 |
| K7 | 清空 key 后 `NodeHost.boot()` 直接启动失败（`NodeHost.ets:71-73`）。这是 fail-closed，但 UX 差；改成无凭据启动需要确认 dsh 在无 key 时的启动/请求行为 |
| O1/O5/O8 | 记忆确认门是产品决策：`remember` 是否必须先 `propose`、导入的 pinned 事实是否默认 `proposed`、对端删除如何不复活。改动会影响已验收的跨设备体验（docs/ONTOLOGY.md），需要单独设计 + 真机回归 |
| A9 | `never` 策略下仍写 `approval/asked`+`decided`，审计出现「没有人被问过」的噪声。修法在 dsh `user-approval`（vendored 包）里：策略为 `never` 时不应产生 asked 行；本仓不改 dsh 源码，需上游或装配期补丁，先记录 |
| A7（剩余部分） | `ontology`/`python` 仍用 `node:fs` 写 `dsh-home`。这两者写的是**应用状态**（记忆库 / Python 桥文件），不是工作区；read-only 的语义是「文件工作区只读」还是「一切持久状态只读」是产品口径，需朱拍板 |
| P1 | 档位只影响新会话、旧会话永久保留建档档位（含 danger）。修法要么在会话 UI 明示「本会话创建于 X 档」，要么恢复时提示新建；前者是界面改动（需按 AGENTS §10 加载 UI skill），后者是交互决策，留待下一批 |

### 14.3 本地验证（无设备）

- `bash scripts/test.sh unit`：14 个套件全部通过（含新增 `read-fence` 9/9、`dsh-tool-git` 49/49）。
- `bash scripts/test.sh arkts`：75 个 `.ets` 文件无 error。
- `node scripts/assemble-payload.mjs --skip-install`：装配成功、补丁落地、payload zip 重新生成（ls 229 MB，含补丁）。
- 装配后的 dsh 以 `--profile acp` 完成 `initialize` 冒烟（补丁未破坏启动）。
- 第四批（A8/A7/E4/E5/P2）追加验证：`bash scripts/test.sh arkts` 76 个文件 0 error；`bash scripts/test.sh unit` 14 套全过（office 42、html 43、git 50，各含新增用例）；`scripts/test.sh local` 通过（20.9% 行覆盖）。
- **没有设备连接**（`hdc list targets` 为空），因此 A2 的真机读取尝试、K2 的清空-重启、A1 的 120s 超时、S1/S3 的双机传输、A7/A8 的换档写入均未做真机验收。

### 14.4 防回归

- `read-fence.mjs` 的拒绝列表有单测；装配补丁的锚点找不到时**直接让装配失败**，避免 dsh 升级后悄悄回到「读无围栏」。
- `scripts/test.sh unit` 已纳入 `read-fence` 套件；CI 的 `payload.yml` 调用的就是同一条 `unit`。
- **TLA+ 套件已接进同一条检查线（2026-11-28 补）**：`bash scripts/test.sh tla` 调
  `docs/tla/run-tlc.sh`，11 个配置（4 safe / 7 hunt）全绿、约 7 秒；缺 jar 或 java 时打印 skip
  而不是变红（本地没拉 `.build/tla/tla2tools.jar` 属于正常状态），CI 另起 `tla-suite` 作业
  （Temurin 17 + 下载 jar）保证它不被跳过。任何一条 hunt 配置不再产出指定反例，或 safe 配置
  出现不变量违反，都会让 `test.sh tla` 与 CI 失败。

## 15. 读取面扩围（2026-12-11）：跨应用读取 P0 的风险面

> 背景：`sys_file_pick` / `sys_photo_pick` / `sys_userfile_list` / `sys_userfile_read` 上线（`docs/OS-INTEGRATION.md` §12）。
> 这节只记「新增了哪些可读面、每道闸是什么、哪些是已知缺口」，不重复 §1–§14 的既有结论。

| 新读面 | 触发条件 | 闸 | 落点 | 已知缺口（如实） |
|---|---|---|---|---|
| 系统文件选择器 | 模型调用 `sys_file_pick` | **系统 picker = 用户亲手选**；无额外审批卡 | 选中的文件复制进 `<filesDir>/imports/`，默认保留 7 天 | 模型可读 imports（设计如此）；7 天内文件内容对模型可读，过期清理 |
| 系统图库选择器 | 模型调用 `sys_photo_pick` | 同上（`PhotoViewPicker`，**不申请相册权限、不扫全库**） | 同上（图片原样复制） | HEIC 等格式 `read_image` 兼容性未验 |
| Download / Documents 列目录 | 模型调用 `sys_userfile_list` | 首次：系统**目录权限弹窗**；`ask` 档位：每次**审批卡**；`danger-full-access`：无卡（档位即策略） | 只回元数据（名字/大小/时间），单层 ≤50 条 | `danger-full-access` 下无 dsh 审批卡；靠系统权限（一次性）+ 审计留痕 |
| Download / Documents 读文件 | `sys_userfile_read` | 同上 + 文件名单层校验（`/`、`\`、`..`、控制字符一律拒） | 文本内联预览（≤64KB，截断显式标注）；二进制复制进 imports | 文本预览会进对话上下文（用户主动要求读的）；`danger-full-access` 同上 |

**共同约束（写进代码，不靠自觉）**：

- **不做后台常驻**：没有剪贴板/通知/相册变化的轮询或监听；每次读都由一次模型工具调用或系统 picker 触发。
  常驻采集是**单独立项**（陈景翀 2026-12-11 拍板先按需）。
- **单层只读**：公共目录只开一层，不递归；`name` 非法 → `E_BAD_PARAMS`，不是「尽量读」。
- **全部审计**：每个动作 append `dsh-home/brain/audit/system-actions.jsonl`；
  导入批次目录记录在 json 返回值里（模型/用户都能看见文件从哪来）。
- **档位即策略**：`danger-full-access` 的 dsh 审批策略是 `never`（审批请求被立刻 rejected）——
  读工具在该档位**跳过审批 seam**，由系统权限弹窗/选择器作为用户在场证明，json 标
  `approval:"skipped(danger-full-access)"`；`workspace-write`/`read-only` 仍每次弹卡。
  这是产品口径：切到「完全放开」等于用户自己关掉了逐次确认，不是工具偷偷读。
- **读不到的不装作能读**：通知（system_core）、短信/通话/联系人全库（system_basic）、相册全库
  （`READ_IMAGEVIDEO` system_basic）、使用统计/屏幕内容（无 API / system_core）——矩阵见
  `docs/OS-INTEGRATION.md` §12.2。

**未验证**（接上 §12 的诚实边界）：首次授权那一拍的 EPERM 重试未在「权限重置后」复现；
Documents 空目录未真机验；`workspace-write` 档位下的审批卡路径本轮未真机复验（设备在 `danger-full-access`）。
