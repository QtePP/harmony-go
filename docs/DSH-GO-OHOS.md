# dsh-go 的鸿蒙版：事实核对与口径影响（2026-11-27）

> 一句话：**dsh-go 自 v1.4.0（2026-11-25）起发布鸿蒙 HAP**（125.3 MB、未签名、旁加载、未上架），
> 引擎同样是「进程内 Node + dsh」。我们因此**不能再自称「鸿蒙上第一个 / 唯一能原生跑 agent 运行时」**；
> 真正还没被复制的差异是**端侧本体、设备间同步、原生 ArkUI**，不是「鸿蒙能跑 dsh」本身。
>
> 本文只写可复核的事实。对手的能力描述凡未见于其公开文档的，一律写「未见」，不写成「没有」。

## 1. 结论（先看这四条）

1. **事实成立**：dsh-go 有鸿蒙版，而且不是「卓易通里跑 Android 包」——是 `app/ohos/` 下的原生
   HarmonyOS 工程（ArkTS 宿主 + oh-flutter 界面 + 进程内 `libnode`）。
2. **分发现状**：旁加载未签名 HAP，2026-11-06 起在 HBN-AL00 上跑，**未上架应用市场**；
   v1.4.0 的 assets 里有 HAP，**v1.4.1（2026-11-27）没有**（只有 APK / IPA）。
3. **对我们口径的影响**：`README` / `docs/POSITIONING.md` / `docs/index.html` 里
   「让鸿蒙**第一次**能原生承载现代 agent 运行时」这句**已不成立且不可证**，本轮已改。
4. **对我们的实际影响**：护城河没塌（其公开文档里没有端侧本体与设备间同步），但**两条硬指标落后**：
   包体积（267.7 MB vs 125.3 MB，2026-11-28 载荷剪枝后）和工具面（他们有 `bash`/`sh`/`rg`/`git`，我们只有 `git` + 纯 JS 搜索）。

## 2. 证据

### 2.1 发布物（GitHub Releases API，2026-11-27 核对）

| 版本 | 日期 | 资产 | 大小 |
|---|---|---|---|
| **v1.4.1** | 2026-11-27 | `dsh-go-1.4.1-arm64.apk` / `-ios-unsigned.ipa` / 增量包 | 233.4 / 129.7 MB |
| **v1.4.0** | 2026-11-25 | `dsh-go-1.4.0-arm64.apk` / `-ios-unsigned.ipa` / **`-ohos-unsigned.hap`** | 233.4 / 129.7 / **125.3 MB** |
| v1.3.0 | 2026-11-20 | `-arm64.apk` / `-ios-unsigned.ipa` | 239.3 / 126.0 MB |
| v1.2.0 | 2026-11-18 | 同上 | 232.2 / 123.5 MB |
| v1.1.0 | 2026-11-15 | 只有 `-arm64.apk` | 231.5 MB |

复核：

```sh
curl -sS https://api.github.com/repos/ccch1mneyyy/dsh-Go/releases?per_page=8 \
  | python3 -c 'import json,sys
for r in json.load(sys.stdin):
    print(r["tag_name"], r["published_at"])
    for a in r["assets"]: print("   ", a["name"], a["size"])'
```

**HAP 在 v1.4.1 缺席**（v1.4.1 于 2026-11-27 发布，只带 APK / IPA）——说明鸿蒙这条线还不是每个版本
都出包，发版节奏上仍属「测试通道」。
v1.4.1 的更新说明里仍有鸿蒙条目：「**鸿蒙。** 修复真机图像打包、Inspector 与生命周期同步」。
另有一个第三方修复分支 [`QQZping/dsh-go-huawei-droitong`](https://github.com/QQZping/dsh-go-huawei-droitong)
（基于上游 1.0.16），那是给「鸿蒙 + 卓易通容器」修 PRoot 启动的，**不是**官方鸿蒙原生版——两者别混。

### 2.2 源码（`ccch1mneyyy/dsh-Go`，main 分支）

| 事实 | 出处 |
|---|---|
| 鸿蒙工程在 `app/ohos/`，用 [oh-flutter](https://atomgit.com/oh-flutter/flutter_flutter) **3.47.9-ohos** 构建，**minAPI 26** | `app/ohos/README.md` |
| 2026-11-06 起在 **HBN-AL00（HarmonyOS 7.0.0.111）** 旁加载运行，本机引擎 / 远程主机 / 语音 / 通话都在用；**还没有上架应用市场** | `app/ohos/README.md`、`docs/design/harmonyos/README.md` |
| 架构：**Flutter（界面与协议）+ Ark 宿主 + 一个进程内 Node 实例**；远程主机路径可以不加载本机 Node | `docs/design/harmonyos/README.md` §1 |
| Node **24.22.1**、`--jitless`、**一个 App 进程只有一次启动机会**（`consumed` 不复位） | `runtime/ohos/node-version.json`、上述设计文档 |
| 运行时以 `resources/rawfile/dsh-runtime/runtime.zip` 随包，解包到 `filesDir/dsh-runtime/tree`，逐文件核 size/SHA/CRC | 同上 §2 |
| 该归档（2026-11-02 截面）**14,253 文件 / 160,395,773 B 逻辑**，内层 ZIP **48,389,806 B** | 同上 §2 |
| 与 Android 的差异：**没有手机操控**（换成「系统操作」）、没 App 外的宠物与悬浮条、无无障碍、无通知内审批、无 App 内更新 | `app/ohos/README.md`、`docs/design/harmonyos/README.md` |
| 用户文档有独立的鸿蒙版（`harmony-*.md`，1.4.1） | `app/assets/skills/dsh-go-guide/harmony-README.md` |

### 2.3 它怎么绕开同几条平台限制（和我们是同一道题，解法不同）

| 平台限制 | dsh-go 的解法 | 我们的解法 |
|---|---|---|
| 禁 fork/exec | 虚拟进程后端 `runtime/ohos/process/`：`spawn`/`exec`/`fork` 全部替换为**固定报错 `ERR_OHOS_NO_SPAWN`**，命令改由两个 FIFO 队列在 `worker_threads` 里跑 | 平台补丁 `disabled: true` 掉 `tool-bash`（模型拿到 `unknown tool`），文件工具走纯 JS |
| 没有 `bash` | **just-bash 3.6.0**（纯 JS bash 解释器）在专属 Worker 里跑，支持管道/复合语句分段输出 | **没有**（平台补丁把 `tool-bash` 设为 `disabled`，模型拿到 `unknown tool "bash"`，见 AGENTS §4.2） |
| 没有 `rg` 二进制 | 用 **re2js 1.3.3** 自建私有 rg（只实现 dsh 消费的 JSON `match` 记录），并对原生 ripgrep 15.0.0 做 93 项差分 | `@ohos/dsh-tool-fs-search-js` 纯 JS glob/grep（模型工具名不变） |
| 没有 `git` 二进制 | **isomorphic-git 1.44.9** + 自写 diff（`diff 8.0.4`） | `@ohos/dsh-tool-git`（isomorphic-git + 自写 HTTP 流） |
| 无 WASM（jitless） | 同样绕开；其能力清单里 `wasm: unsupported` | `fetch-shim.cjs` + undici ESM 别名 |
| 需要一个「真」Linux 跑 `gh` / `python3` / `pip` | **TinyEMU 嵌入式 RISC-V 客体**（`runtime/ohos/linux/native/patches/*`，含 slirp 网络、只读嵌入盘、guest agent）；首次下载 ~3.5 MB 基础系统，开机后 App 多占 ~100 MB 内存 | **不做**；Python 走 Pyodide-in-WebView（实验，默认关闭） |

> 参考价值：`just-bash` 与 `re2js` 都是纯 JS、npm 可取的包。**「鸿蒙上没有 bash」不是平台结论，
> 是「我们还没接 just-bash」**。这条比他们的体积优势更值得跟进，见 §6。

## 3. 能力对照（只列差异，2026-11-27）

| 维度 | dsh-go 鸿蒙版 | HarmonyGo |
|---|---|---|
| 界面 | Flutter（oh-flutter）+ ArkTS 通道/插件 | **纯 ArkUI**，无 Flutter 运行时 |
| 引擎 | 进程内 Node 24.22.1（`libnode`，`--jitless`，一次启动） | 进程内 Node 24.2.0（`libnode`，`node::Start`，一次启动） |
| dsh 接入 | 自家 bridge（HTTP/WS + 鉴权 Cookie） | ACP 9 方法 / SDK 5 方法（回环 TCP 4517） |
| 包体积 | HAP **125.3 MB**；runtime.zip 48.4 MB → 160.4 MB 逻辑 | HAP **267.7 MB**（2026-11-28 剪枝后；剪前 388 MB）；payload zip ≈100.9 MB（剪前 240 MB）→ 本机解包 ≈333.8 MB |
| 分发 | 未签名 HAP 旁加载；**未上架** | 调试签名装机 / 发布签名走 AGC |
| 工具面 | `bash`/`sh`（just-bash）、`rg`（re2js）、`git`、`node`、Linux 客体里的 `gh`/`python3`/`pip` | 纯 JS `glob`/`grep`、`git`、`html`、`office_*`、`python_run`（实验）、`ontology` |
| 远程主机 | SSH（托管/只连）+ DSH Remote 中继 + DS Bot | **无**（只有本机引擎） |
| 设备间 | 未见文件/会话同步 | **WiFi / 星闪**项目 + 会话 + 本体 bundle |
| 记忆 | 未见端侧本体；记忆属主机插件/workspace 面 | **SQLite 本体**、pinned 硬约束注入、面板查看/删除、bundle 跨设备合并 |
| 产物 | 网页模式、回放分享、宠物、酒馆、插件市场 | HTML 组件库（28 组件）、Office 读写 + 原生预览、长图/PDF 导出 |
| 语音 | 系统 TTS / 流式 ASR / 通话 / 字幕 | 系统语音输入 / 朗读（离线引擎） |
| 手机操控 | 换成「系统操作」（受限） | 无 |
| 2in1 | 未声明（其 `module.json5` 的 `deviceTypes` = phone / tablet） | `deviceTypes` 含 2in1，**真机未验收** |

结论：**它的「宿主适配层」比我们深（Linux 客体、虚拟进程、能力清单协议），我们的「产品面」比它深
（本体、同步、产物、原生 UI）**。两条路线不是同一个产品。

## 4. 我们因此不能再说的三句话（本轮已改）

| 别再这么说 | 原因 | 改成 |
|---|---|---|
| 「让鸿蒙**第一次**能原生承载现代 agent 运行时」 | 他们 2026-11-06 起就在真机上跑同类架构；「第一次」既不可证也没意义 | 「让鸿蒙**能**原生承载现代 agent 运行时」 |
| 「dsh-go 只覆盖 Android」 | 它还有 iOS（v1.1.0 起）与鸿蒙（v1.4.0 起，旁加载） | 「dsh-go 覆盖 Android + iOS + 鸿蒙（旁加载）」 |
| 「鸿蒙上只有我们在跑 dsh」 | 事实不成立 | 「鸿蒙上有两种做法：Flutter 外壳 / 原生 ArkUI」 |

改动落点：`README.md`（三件事第 1 条）、`docs/POSITIONING.md`（§2 第 1 条 + §6 表格新增一行）、
`docs/index.html`（落地页首屏）、`docs/DSH-GO-PARITY-V2.md`（页眉基准 + §12）、`AGENTS.md`（§2 术语、§9 文档地图）。

## 5. 真正的差异还在哪（诚实版）

**还没被复制、且用户能感知的**：

1. **端侧个人本体**：SQLite + 23 谓词 + pinned 注入 + 面板删除 + 跨设备 bundle 合并。
   他们的公开文档里没有等价物（有宠物、酒馆、伙伴小屋，没有「关于你的可查事实库」）。
2. **设备间同步**：WiFi / 星闪，项目文件 + 会话 + 本体 bundle，配对码 + staging 原子落盘。
3. **原生 UI 与系统集成**：ArkUI 双形态（840vp）、长图/PDF 导出、Office 原生预览、ShareKit 长按分享。
   他们用 Flutter，观感统一但系统集成要靠 ArkTS 通道逐个补。

**已经不能算差异的**：同进程 Node、jitless 垫片、纯 JS git、语音、分享、审批三档——这些是 dsh 的能力面，
两条路线都能有，差别只在各自接了多少。

## 6. 两条我们落后的硬指标（建议按此排序跟进）

| # | 差距 | 证据 | 建议 |
|---|---|---|---|
| 1 | **包体积 388 MB vs 125.3 MB**（≈3.1×） | 本仓 AGENTS §6；本文 §2.1 | 先查 `.build/payload/node_modules/@deepseek-ai`（本机 staging 实测 **782 MB**，其中 `dsh-web-frontend` 20 MB、`dsh-experimental-inspector` 28 MB、`dsh-experimental-cua-macos` 12 MB 等**设备端永不加载**）；目标是 HAP ≤ 200 MB。与 `docs/MOAT-PLAN.md` 的 Footprint 地基是同一件事，现在有了外部参照 |
| 2 | **没有 `bash`/`sh`** | 我们平台补丁把 `tool-bash` 设为 `disabled`；他们用 just-bash 做到 | **已实测可行**（2026-11-28）：just-bash 3.6.1 在 Node 24.14.1 `--jitless` 下 116 ms 冷启、4–6 ms/命令、85 命令（含 `rg`），栅栏与 Worker `terminate()` 均验过；继承方案、裁剪与代价见 [`KIT-ADOPTION.md`](KIT-ADOPTION.md) |
| 3 | 远程主机（SSH / 中继） | 他们有；我们无 | **不跟进**：与「端侧、不连电脑」的定位相反，且 `docs/POSITIONING.md` §6 已明确「不是远程调用」 |

## 7. 我们要不要慌

不要，但要把话说准：

- 他们 33k star、功能面宽，**赢在广度**；我们赢在**端侧记忆与多设备**这两个「越用越深」的东西。
- 他们的鸿蒙包**还没上架**、v1.4.1 甚至没出 HAP，说明这条线仍在测试态；
  「鸿蒙版存在」是事实，「鸿蒙版已成熟到能抢用户」是另一回事。
- 真正该紧张的是**体积**：125 MB 对 267.7 MB（2026-11-28 载荷剪枝后，剪前 388 MB）是用户在安装页就能看见的差距，比任何文档口径都直接。

## 8. 复核方法（下次再核对时照抄）

```sh
# 1) 有没有新的 HAP
curl -sS "https://api.github.com/repos/ccch1mneyyy/dsh-Go/releases?per_page=5" | grep -o '"name": "[^"]*hap"'

# 2) 它的鸿蒙工程现状
curl -sS https://raw.githubusercontent.com/ccch1mneyyy/dsh-Go/main/app/ohos/README.md | head -20

# 3) 它的 Node 版本与虚拟进程能力
curl -sS https://raw.githubusercontent.com/ccch1mneyyy/dsh-Go/main/runtime/ohos/node-version.json
curl -sS https://raw.githubusercontent.com/ccch1mneyyy/dsh-Go/main/runtime/ohos/process/README.md | head -40
```
