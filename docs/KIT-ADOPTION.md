# 可继承的 Kit：dsh-go 的纯 JS 件 + 鸿蒙系统 Kit（2026-11-28）

> 问题：dsh-go 的鸿蒙版把 `bash`/`sh`/`rg` 做出来了，它那套东西里有哪些能**继承进本仓**？
> 顺带盘一遍**鸿蒙系统 Kit** 里还没用上的、能补我们真实缺口的。
>
> 结论先说：
> 1. **just-bash 可以直接继承**——本机 `--jitless` 实测通过（Node 24.14.1，与设备同大版本），
>    见 §1；但**必须裁掉 `sqlite3`（WASM）与三个可选运行时**，并放 Worker 里跑（§2）。
> 2. `re2js` 不用单独接——just-bash 自带 `rg`（re2js 1.3.3 私有构建），接 bash 就一并有了。
> 3. 系统 Kit 里**最值钱的是三个**：`ScanKit`（配对码扫码/生成二维码）、`PDFKit`（PDF 预览）、
>    `BackgroundTasksKit`（同步/长任务保活）。`AssetStoreKit`/`CryptoArchitectureKit` 补隐私债，
>    `AgentFrameworkKit`/`IntentsKit` 是长期入口（§4）。
> 4. dsh-go 的 `publication`/`capabilities` 协议**不要抄**：那是它自家 bridge 的产物，我们走 ACP。

## 1. just-bash 实测（本机，Node 24.14.1 `--jitless`）

环境：`just-bash@3.6.1`，DevEco 自带 Node **v24.14.1**（设备内嵌是 v24.2.0，同一大版本），
`node --jitless`，文件系统用 `ReadWriteFs`（真实目录，root = 工作区）。

| 指标 | 实测值 |
|---|---|
| `import("just-bash")` 冷启动 | **116 ms**（`--jitless`，RSS 67 MB） |
| `new Bash(...)` | 7–9 ms |
| 单条命令（`echo` / `cat` / `ls` / `grep` / `sed` / 管道 / 重定向 / `for`） | **4–6 ms** |
| 内置命令数 | **85**（`getCommandNames()`；去掉 `sqlite3` 后 84） |
| 进程 RSS（跑完一批命令） | 80–97 MB |
| 包体积 | 安装树 **102 MB**（just-bash 27 MB + sql.js 30 + typescript 23 + 其余）；`dist/bundle` 5.4 MB |
| `sqlite3`（默认注册） | **`--jitless` 下失败**：`ReferenceError: WebAssembly is not defined`（exit 1，不崩） |
| `python3` / `node` | 不存在（`python:true` 才挂，且是 WASM 运行时，我们不启） |
| `rg` | **可用**（just-bash 内置，re2js 1.3.3 私有构建，JSON `match` 与 dsh 消费格式一致） |
| `gzip -c` / `tar cf` | 可用（`@mongodb-js/zstd`、`node-liblzma` 这两个原生依赖没被触发） |
| `bzip2` / `zstd` | 命令不存在（`command not found`，不是崩溃） |

**栅栏与超时实测**（同一 `ReadWriteFs({ root: 工作区 })`，cwd `/`）：

| 攻击/用例 | 结果 |
|---|---|
| `cat /etc/passwd` | `No such file or directory`（虚拟根 = 工作区，**看不到宿主**） |
| `cat ../OUTSIDE.txt` | 同上（`..` 在工作区根被钳住） |
| `cat link.txt`（工作区内符号链接指向宿主文件） | 同上（**不跟随越界 symlink**） |
| `echo pwn > ../OUTSIDE.txt` | 宿主上的真实文件**未被改写**（写落在虚拟 `/OUTSIDE.txt`） |
| `while true; do :; done` + `executionLimits.maxExecutionTimeMs = 1500` | **1501 ms 后 exit 124**，stderr「execution exceeded execution deadline」 |
| 同一条死循环放进 `worker_threads`，主线程 1200 ms 后 `terminate()` | **1209 ms 被杀**（主线程不受阻） |

两个踩坑（会把人带沟里）：

- **`ReadWriteFs` 的 root 必须是 `realpath`**。macOS 上 `/tmp` 是 symlink，传 `/tmp/...`
  会得到「文件全看不见 / `ls` 只显示刚写的」这种假象；`fs.realpathSync()` 之后正常。
- **`ReadWriteFs` 的挂载点就是 `/`**（3.6.1 没有 `getMountPoint()`），`cwd` 传宿主路径会落到 `/`。

## 2. 继承它需要改什么（不是 `npm i` 就完事）

| 问题 | 处理 |
|---|---|
| `sqlite3` 依赖 sql.js（WASM） | 用 `BashOptions.commands` 白名单**不传 `sqlite3`**（实测过滤后 84 条，`sqlite3` 调用直接 `command not found`）。不要靠「运行时才失败」。 |
| 包体积 | 安装树 102 MB 太大：可裁 `sql.js`(30)、`typescript`(23，只服务 TS transform)、`vendor/cpython-emscripten`(11)、`run`(1.6，QuickJS)；**裁完估 ≈35 MB 未压缩 / 压缩后约 10 MB**——代价仍要记在载荷上（当前 zip 118 MB）。 |
| 原生依赖 | 树里有 `@mongodb-js/zstd`、`node-liblzma` 两个原生包；`--ignore-scripts` 下不会编译。实测 `gzip`/`tar` 不触发它们，但**应显式裁掉**，别把「装了原生包」写进载荷（平台红线：无 `.node`）。 |
| 阻塞主线程 | 解释器是同步 JS：死循环会卡住桥的 event loop（`executionLimits` 只是**合作式**检查）。必须像 `python_run` 一样**放 `worker_threads` + 超时 `terminate()`**（实测 1209 ms 内杀掉）。 |
| 写盘语义 | `ReadWriteFs` 是**原地写**（不是 overlay）：`workspace-write` 档可用；`read-only` 档要换 `OverlayFs({ root, readOnly: true })`，否则只读档会被绕开。 |
| 命令白名单 | `commands: CommandName[]` 是唯一稳定门；`python3`/`js-exec`/`curl`（要 `network` 配置）都不默认开。 |
| 模型名冲突 | 平台补丁已把 stock `tool-bash` 设为 `disabled`；新工具的**模型可见名**建议仍是 `bash`（与 dsh 生态习惯一致），但插件 id 用 `tool-bash-ohos`，并在 Settings 里默认**关**（先例：Python）。 |

## 3. 两种接法（推荐先 B 再 A）

| | A：替换 dsh 的 `subprocess` 提供者 | B：独立 `bash` 工具插件 |
|---|---|---|
| 做法 | 实现一个 `ctx.subprocess` provider（`spawn` 语义映射到 just-bash），保留 stock `tool-bash` + `dsh-user-approval` + `dsh-bash-sandbox` | 新包 `@ohos/dsh-tool-bash`，`defineTool({name:"bash"})`，自己在 Worker 里跑 just-bash |
| 收益 | **一次接通全家**：审批、沙箱档位、超时、spill、`bash`/`sh` 语义都由 stock 层给 | 改动面小，坏了不影响其它工具；可先灰度量 |
| 成本 | `dsh-subprocess` 契约很宽（双向流、spill、process range、PTY 报错码、错误码表）——要对齐 7 个错误码与流语义 | `tool-bash` 的审批/沙箱语义要自己复刻（容易漏，安全债） |
| 建议 | **终态** | **第一步**：先做成 opt-in 工具，真机跑顺后再评估升到 A |

集成时还要注意：`tool-git` 的 `force` 删除、`python` 的“没有 shell”假设都写在文档里
（`AGENTS.md` §2），加了 `bash` 后这些假设不再成立，**口径与测试要一起改**（否则模型会拿 bash 做
`rm -rf`，而 git 插件的栅栏只管 `repos/<slug>`）。

## 4. 鸿蒙系统 Kit：还没用的、值得用的

已用 17 个（`AbilityKit` / `CoreFileKit` / `ArkData` / `ArkWeb` / `NearLinkKit` / `ShareKit` /
`CoreSpeechKit` / `ImageKit` / `MediaLibraryKit` / `NotificationKit` / `NetworkKit` / `ArkTS` /
`ArkUI` / `BasicServicesKit` / `PerformanceAnalysisKit` / `LocalizationKit` / `AudioKit`）。
SDK 里另有 **50+ 个**（OpenHarmony 36 / HMS 60+）。逐个看过后，按「补的缺口 × 成本」排序：

### P1：三个真缺口（建议下一轮就做）

| Kit | 关键 API（已核 d.ts） | 补什么缺口 | 成本/风险 |
|---|---|---|---|
| **ScanKit**（HMS） | `scanBarcode.startScanForResult(context, options)`（系统扫码 UI，注释写明相机权限已预授权，无需再申请）；`detectBarcode.decode(InputImage)`；`generateBarcode.createBarcode(content, {…}) → PixelMap` | ① 同步配对**扫码代替手输 8 位码**；② 反向**生成二维码**（配对码/分享链接/本体 bundle 摘要），现在这些只能画成文字 | 低。系统 UI 承担相机与权限；`createBarcode` 纯本地 |
| **PDFKit**（HMS） | `pdfViewManager`（`PdfView` 组件、批注/选中/滚动/渲染模式）；`pdfservice.loadDocument(path, password?)` | 现在 `FileViewer` 只原生预览 docx/xlsx/图片/文本/网页，**收到 PDF 只能分享出去**；HTML 导出的 PDF 自己也不能看 | 中低。HMS Core 设备依赖；`PdfView` 是 UI 组件，接进 FileViewer 要设计只读壳 |
| **BackgroundTasksKit** | `backgroundTaskManager.startBackgroundRunning(context, BackgroundMode.DATA_TRANSFER, wantAgent)`（需 `ohos.permission.KEEP_BACKGROUND_RUNNING`；注释写明 **DATA_TRANSFER 超过 10 分钟会被系统取消**） | 我们 `module.json5` 目前**没有 `backgroundModes`**：同步/长任务切后台会被挂起；`python_run` 后台冻结 40.2 s 已知 | 低代码、中产品（常驻通知）；只适合**短**任务，长任务别指望 |

### P2：补隐私债（与 `PRIVACY-STATE-MACHINES.md` 的未修项对应）

| Kit | 关键 API | 补什么 | 备注 |
|---|---|---|---|
| **AssetStoreKit** | `asset.add/query/preQuery/update/remove`；`Tag.IS_PERSISTENT` 需 `ohos.permission.STORE_PERSISTENT_DATA` | API key / git token 的**系统资产库**主副本，替代 `<dsh-home>/.api-key` 明文（现在 0600 也还是明文） | 只能「主副本在系统库 + 启动时落临时文件」，Node 侧仍要过桥；收益是**静态泄漏面**变小 |
| **CryptoArchitectureKit** | `cryptoFramework`（对称密钥/加解密/随机数）+ `huks` | 同步 bundle 的**端到端加密**（`PROJECT-SYNC.md` 明写「尚未做的：断点续传 / 加密」） | 中成本：要定密钥生命周期、失败恢复；收益明确 |
| **UserAuthenticationKit** | `userAuth`（指纹/人脸/锁屏密码） | 打开本体面板、切 `danger-full-access` 档前的**本机二次确认** | 低代码；交互要设计成「可选」 |

### P3：长期入口（先不排期）

| Kit | 关键 API | 说明 |
|---|---|---|
| **AgentFrameworkKit**（HMS） | `AgentController` / `FunctionController` / `FunctionComponent` / `ButtonType` | 把 App 能力**注册给系统智能体**（反向入口）；API 新、要 AGC 配置与华为审核 |
| **A2A**（`@hms.ai.A2A`） | `createA2AServer(agentCard, onData, want)` | 让别的 Agent 通过 A2A 调用 HarmonyGo；与 AgentFrameworkKit 同属「对外暴露」路线 |
| **IntentsKit**（HMS） | `insightIntent` 命名空间 + `InsightIntentUIExtensionAbility` | 把「打电话/导航/发消息」交给系统意图——dsh-go 用「系统操作」补手机操控，我们连这个都没有 |
| **ServiceCollaborationKit**（HMS） | `createDevicePickerController()`、`service`/`serviceInteraction` | 跨设备协同的设备选择器，可与现有星闪/WiFi 同步互补 |
| **NaturalLanguageKit**（HMS） | `textProcessing.getWordSegment(text)` / `getEntity(text, config)` | 本体 `auto-capture` 现在是确定性正则；端侧分词/实体可降低漏抽（Node 侧要过桥） |
| **PreviewKit**（HMS） | `filepreview` | 更完整的文件预览（可作为 PDFKit 的替代/补充） |

### 明确不跟

- **AccessibilityKit**（无障碍扩展）：能做 dsh-go 放弃的「手机操控」，但要用户手动授权 + 高误伤风险，
  与「不替用户点屏幕」的定位冲突；dsh-go 自己也换成了「系统操作」。
- **dsh-go 的 TinyEMU 客体**：为了跑 `gh`/`python3`/`pip` 引入一个 RISC-V Linux 虚拟机（首次下载 3.5 MB、
  多占 ~100 MB 内存）。我们不缺 Python（Pyodide），**缺的是 shell**——just-bash 成本低两个数量级。

## 5. 建议顺序

1. **just-bash → opt-in `bash` 工具**（本机验证已过；先 B 方案，Worker + 白名单 + 双档 FS；Settings 默认关）。
   代价：载荷 ≈+10 MB（裁剪后），`tools(N)` 在开启时 +1。
2. **ScanKit**：配对流程加「扫码 / 我的二维码」两个入口（系统 UI，改动只在 ArkTS 侧）。
3. **PDFKit**：`FileViewer` 支持 PDF 只读预览（HMS Core 设备上验）。
4. **BackgroundTasksKit**：同步与 `python_run` 的短任务保活（注意 10 分钟上限与常驻通知）。
5. 隐私两条（AssetStore / HUKS 同步加密）与 P3 入口按 `docs/MOAT-PLAN.md` 的节奏排。

## 6. 复核命令

```sh
# just-bash 在 jitless 下是否仍然可用（设备同大版本 Node）
/Applications/DevEco-Studio.app/Contents/tools/node/bin/node --jitless \
  -e "import('just-bash').then(async m=>{const b=new m.Bash();const r=await b.exec('echo ok | wc -l');console.log(r.stdout.trim(),r.exitCode)})"

# 系统 Kit 是否存在（换 SDK 版本后先跑这个）
ls /Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/ets/kits | grep -i "BackgroundTasks\|AssetStore\|CryptoArchitecture\|Accessibility"
ls /Applications/DevEco-Studio.app/Contents/sdk/default/hms/ets/kits   | grep -i "PDF\|Scan\|Intents\|AgentFramework\|A2A"
```
