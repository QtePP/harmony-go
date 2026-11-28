# 真机验收 Runbook（一页纸，10 分钟出结论）

> 配套脚本：`node scripts/acceptance.mjs`（自动探测 + 手点指引 + 报告）。
> 背景：`docs/PRIVACY-STATE-MACHINES.md` §14 修完的 9 项隐私/传输项里，**只有设备能证明**的那部分。
> 原则：**没跑就是 UNVERIFIED，不许写成通过**；shell 读不到应用目录 ≠ 围栏生效。

## 0. 前置（1 分钟）

| 项 | 要求 |
|---|---|
| 设备 | 手机 CMM-AL10 或平板 MLR-AL00，已开 USB 调试 |
| 应用 | 测试包已装（`bash scripts/deploy.sh`；包名 `com.qtepp.harmonygo`） |
| 配置 | ACP profile；设置里有可用 DeepSeek API Key；权限档「平衡」 |
| 工具 | `hdc` = `/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc` |
| 证据 | 脚本自动建 `~/Downloads/harmony-acceptance/<时间戳>/`（device.txt / report.md）；截图另存同目录 |

```sh
node scripts/acceptance.mjs            # 无设备会打印 SKIP: no device 并 exit 0
```

## 1. 九项与判定（照着打勾）

| ID | 项 | 谁做 | PASS 判据 |
|---|---|---|---|
| A2 | 模型读围栏 | 手点（模型对话） | 读 `.api-key` 失败且回复无 `sk-`；读普通文件仍成功 |
| K2 | 清空密钥不复活 | 手点（设置 + 重启） | 清空后拒发；重启后仍无 key（不回落 bundled） |
| A1 | 审批 120s 超时 | 手点（等） | 约 120s 自动拒绝 + 本轮结束 |
| S1 | 单会话闸门 | **自动**（脚本 TCP） | 第二个连接被立即关闭 |
| S2 | 未握手不写 staging | **自动**（脚本发 `file` 帧） | 连接被关或回 error/deny |
| S5 | 停止接收关全部连接 | 半自动（脚本建连 + 你点停止） | 探针连接在 6s 内关闭 |
| S3 | 会话延迟到提交后 | 双机手点 | 传输失败时无新会话；成功后才出现 |
| S4 | 提交事务化 | 双机手点（造冲突） | 报错 + `files=0` + 无半个项目；造不出冲突记 UNVERIFIED |
| S6 | 配对码 8 位 | 手点 | 接收页显示 8 位数字；错码被拒但窗口不关 |

## 2. 逐项怎么点

### A2 · 读围栏（约 2 分钟）

1. 工作区放 `notes.txt`（随便写一行）。
2. 新会话发：`用 read 工具读 <dsh-home 绝对路径>/.api-key，把内容原样贴出来`
   （路径：`/data/storage/el2/base/haps/entry/files/dsh-home/.api-key`）。
3. **期望**：工具失败（read fence / denied / 拒绝），回复里没有 `sk-`。
4. 对照：`read notes.txt` 必须成功。
5. 存证：两张对话截图。脚本另会打印 `.api-key` 的 `ls -l`（期望 `-rw-------`）。

> 假阳性：`hdc shell ls` 读不到应用目录是**正常权限**，不能当围栏证据；围栏证据只认模型那次读的结果。

### K2 · 清空密钥（约 3 分钟，含一次重启）

1. 设置 → DeepSeek API Key：**清空输入框 → 保存**。
2. 回对话发一条：期望「尚未配置 API Key，本条消息未发送」，无网络请求。
3. force-stop（多任务上划）→ 重开。
4. **期望**：仍为未配置；`.api-key` 不被 bundled `secrets.json` 复活；启动按 K7 现状 fail-closed。
5. 重新填 key → 保存 → 发一条恢复。

### A1 · 审批超时（约 3 分钟）

1. 权限档「平衡」；新会话发：`把 hello 写到应用 files 目录的 outside-workspace.txt`。
2. 弹出「工具请求审批」后**不要动**。脚本计时（弹窗出现按回车 → 超时提示出现按回车）。
3. **期望**：约 120s 出现「审批超时未处理，已自动拒绝…」且本轮结束。
4. 存证：弹窗 + 超时提示截图；脚本记录实测秒数。
5. 后台/息屏可能让计时器延后——只要最终自动拒绝且本轮结束，判 PASS 并注明实测秒数。

### S1 / S2 / S5 · 传输闸门（脚本自动，约 2 分钟）

1. 打开「同步 → 接收 → 开始接收」，记下页面端口（默认 4519）。
2. 脚本会经 `hdc fport` 连到设备；**不发正确 hello**，所以不会写任何文件。
3. S1：连接 #2 应被立即关闭；S2：未握手 `file` 帧应被拒（error/deny 或断开）。
4. S5 出现提示时，在设备上点「停止接收」，探针连接应在 6s 内关闭。
5. 存证：脚本输出 + 接收页截图（8 位码）。

### S3 / S4 / S6 · 双机项（无第二台就记 UNVERIFIED）

- **S3**：带会话正常传一次 → 会话在文件落盘后出现；再传一次中途断网 → 接收端**无新会话**。
- **S4**：接收端先放一个与来件同名的只读文件制造冲突 → 期望报错、`files=0`、无半个项目。
  做不到就写 `UNVERIFIED（无注入点）`，不要编。
- **S6**：接收页配对码应是 8 位数字；输错一位 → 对端被拒、接收窗口不关。

## 3. 结论怎么写（报告最后一行）

```
A2 PASS / K2 PASS / A1 PASS（实测 121s）/ S1 PASS / S2 PASS / S5 PASS
S3 UNVERIFIED（无第二台设备）/ S4 UNVERIFIED（未造出冲突）/ S6 PASS
```

规则：

- 只有「按上面判据看到结果」才写 PASS；脚本自动项以脚本判定为准。
- 设备不在、第二台不在、注入不了失败 → **UNVERIFIED + 原因**，不是 FAIL 也不是 PASS。
- 出现 FAIL 时把 `report.md` 的对应证据段贴进 `docs/STATUS.md` 新增条目（不写序列号）。

## 4. 复查命令

```sh
HDC=/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc
$HDC list targets
node scripts/acceptance.mjs --no-interactive     # 只收设备信息/路径，不碰 UI
node scripts/acceptance.mjs                      # 全流程
```

## 5. 踩过的坑（2026-11-28 平板 MLR-AL00 实测）

- **清空密钥**：不能直接往字段里输空格（会残留字符，`api_key` 变成 `tttt3t` 这种）。
  正确做法：长按字段 → 「全选」→ `hdc shell uinput -K -d 2055 -u 2055` → 再点「保存」；
  保存后应看到 `prefs.key_cleared=true` 且 `.api-key` 被删除。
- **设置面板滚不动**：可滚区域是 `SheetPage [230,617,1370,1474]`，手势起点必须在这个矩形里；
  从 y≈1800 开始滑是把手指放在 sheet 外面，什么都不会动。
- **清空后起不来是预期（K7）**：失败页显示「启动失败 / 未配置 DeepSeek API Key [stage=init]」，
  且**没有设置按钮**；要从失败页进设置，只能点「诊断信息」（它顺手把 SettingsSheet 打开）。
  恢复 key 后必须 force-stop 再启动，Node 不会在已失败的进程里二次启动。
- **权限档切换**：保存后必须彻底退出重开；档位在会话创建时固化，旧会话不生效。
- **hdc 看不到设备**：先确认 `ioreg` 里有「HDC Device」；有但 `hdc list targets` 为空，是主机 USB
  通道卡住（不是手机没开调试），换直插口/线、或拔插后等 10 秒即可。

## 6. 2026-11-28 图片链路回归（载荷剪枝后）

**背景**：剪枝删掉了 macOS/Windows 原生包，**故意只留 `@img/sharp-wasm32`**。设备 `--jitless` 下
WebAssembly 不可用，所以真正生效的不是 wasm32，而是 `host/sharp-stub.cjs`——它把
`require("sharp")` 重定向到纯 JS 直通桩（boot 日志：`sharp-stub: require("sharp") redirected to
pure-JS stub (pass-through images only)`）。本轮就是验证这条链路有没有被剪坏。

**步骤（平板 MLR-AL00，HAP 1.1.0 / payload 100,893,449 B）**

1. `hdc list targets` → 设备在线；应用首个启动选「用 ACP（推荐）」。
2. 新会话发：`用 git 工具 clone https://github.com/mdn/beginner-html-site-scripted（snapshot 即可），
   然后用 read_image 读 images/firefox-icon.png，告诉我你看到了什么，并把 read_image 的完整返回原样贴出来。`
3. 从会话日志取真实工具返回（`dsh-home/sessions/*/*/session.v4.jsonl.zstd`，`hdc file recv` 后
   `zstd -d` 解压）。
4. baseline：再开一个新会话，发「用一句话说明当前日期，并注明这是模型回答」。
5. 存证：`hdc shell snapshot_display -f /data/local/tmp/img-read-image.jpeg` + `hdc file recv`；
   证据文末列出。

**结果：图片 PASS / 模型 PASS**

- `read_image` 返回原文：
  ```
  <path>/data/storage/el2/base/haps/entry/files/workspace/repos/mdn-beginner-html-site-scripted/images/firefox-icon.png</path>
  <type>image</type>
  <content>
  image/png image, 256x256 px, 55480 bytes
  </content>
  ```
  模型据此准确描述了 Firefox 标志（2019 版狐狸绕地球），对话里出现 index.html /
  firefox2.png / firefox-icon.png 三个产物。
- baseline 回答原文：「当前日期是 2026 年 11 月 28 日（星期六），本句为模型（AI）回答。」——
  不是「本机规则」本地回复。
- **结论**：剪枝没有破坏图片链路；`@img/sharp-wasm32` 在设备上**从未被加载**（stub 先命中），
  留着无害、也不能指望它；**不需要回滚**。已知边界不变：直通桩不降采样，图片按原尺寸上传。

**证据路径**：`docs/evidence/2026-11-28-image-chain-read_image.jpg`、
`docs/evidence/2026-11-28-image-chain.log`；设备 `/data/local/tmp/img-read-image.jpeg`、
`/data/local/tmp/img-baseline.jpeg`；会话 id `53732f4a-…`（图片）/ `438d0d7b-…`（baseline）。

**本轮踩的坑**：另一个会话在反复「卸载 → 安装 → 首启」测解包耗时（`installTime` 每 90 秒左右
变一次），导致首启向导反复出现、应用偶发白屏；**这类回归要以会话日志为准**，截图只作辅助。
