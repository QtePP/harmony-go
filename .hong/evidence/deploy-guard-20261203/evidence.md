# 载荷新鲜度闸 + 「设备被旧 zip 刷回旧运行时」真机证据（2026-12-03 21:00–21:10）

> 本轮结论只有一句：**仓库里的 `rawfile/dsh-payload.zip` 仍是 11-28 的发布产物；任何一次直接跑
> `scripts/deploy.sh` 都会把设备运行时刷回旧版。今天已经发生过两次（19:21、20:21）。本轮给
> `deploy.sh` 加一道闸：载荷与 `host/` 源码不一致就拒绝装配，并把「验新代码该走哪条路」写在报错里。**

## 1. 真机证据：tools(40) ⇄ tools(39) 来回翻

`dsh-home/bridge.log` 的 `[boot-report] tools(N)` 是每次启动的**机读行**，N 直接反映 payload 新旧
（`calendar_today` 在 → 40；旧 11-28 载荷没有 dsh-tool-system → 39）。原始 UTC 行见
`boot-report-tools-utc.txt`，换算成本机时间（+08）见 `boot-report-tools-local.txt`：

| 本机时间 | boot-report | 说明 |
|---|---|---|
| 19:02:29 | tools(40) | 19:05 那轮把 `calendar.today`→`calendar_today` 后重部署 |
| 19:21:14 | **tools(39)** | 被别人的 deploy 用旧 zip 刷回（20:05 已记录） |
| 20:02:05 | tools(40) | 20:05 那轮重新重打 payload + 重部署 |
| 20:21:18 | **tools(39)** | **第二次被刷回**（本轮发现） |
| 20:45:08 / 20:51:03 / 20:58:06 | tools(39) | 这 3 次启动都在旧运行时上 |
| 21:02:16 | tools(40) | 另一条线在 21:0x 重打 payload 后恢复 |

→ **20:21–21:02 这 41 分钟内，屏上跑的所有验收都在旧运行时上。** 这不是「代码没写对」，
是「装上去的不是那份代码」。

旧运行时的形状（20:21 时设备实测）：

```
$ ls -l dsh-home/profiles/ohos/node_modules/@ohos/dsh-ontology/index.js
38285  （新版 = 45100）
$ grep -c runSampling .../dsh-ontology/index.js
0      （新版 = 2）
$ grep -c calendar_today .../dsh-tool-system/index.js
0
```

21:03 复核（另一条线已恢复，见 `device-runtime-2103.txt`）：`index.js` 45100 / `runSampling=2` /
`dsh-tool-system` 20223 / `calendar_today=3` —— **设备现在是新的；仓库 zip 仍是旧的**，
所以陷阱还在：下一次 `deploy.sh` 会再刷回去。

## 2. 改了什么（单文件 `scripts/deploy.sh`）

- 新增 **第 0 步：载荷新鲜度闸**，在任何设备/构建动作之前跑。
- 判据（不猜、不做启发式）：装配流程是 `cpSync(host/profile-ohos/profiles → staging)` 原样拷贝
  （`scripts/assemble-payload.mjs:114-119`），所以 zip 里的 `@ohos` 插件树应与
  `host/profile-ohos/profiles/ohos/node_modules/@ohos/` **逐字节一致**；
  只跳过装配会主动剥掉的 `.map/.ts/.cts/.mts/.pdb`（`stripNonRuntimeFiles`），避免误报。
- 旧载荷 → `die`，报错里直接给出两条路：`hong-deploy-test.sh <serial>`（重打→部署→还原）与
  `--check-payload`（只查、不碰设备）。
- 新增 `--check-payload`：只读自检，`exit 0` = 新鲜，`exit 1` = 旧/坏；不连设备、不构建。
- 逃生阀 `HONG_ALLOW_STALE_PAYLOAD=1`：只 warn 放行（仅供「就要复现旧运行时」时用）。
- 边界：只读本地 zip 与源码；不联网、不写仓库、不碰设备。

## 3. 验（可复跑，输出见 `guard-branches.txt`）

```bash
bash scripts/deploy.sh --check-payload                                   # 当前仓库 zip → exit 1（旧）
(cd host && zip -qr /tmp/pg/green.zip profile-ohos/profiles/ohos/node_modules/@ohos)
HONG_PAYLOAD_ZIP=/tmp/pg/green.zip bash scripts/deploy.sh --check-payload # 新鲜 → exit 0
HONG_PAYLOAD_ZIP=/tmp/pg/nope.zip bash scripts/deploy.sh --check-payload  # zip 不存在 → exit 1
HONG_PAYLOAD_ZIP=/tmp/pg/bade.zip bash scripts/deploy.sh --check-payload  # zip 无 @ohos → exit 1
HONG_ALLOW_STALE_PAYLOAD=1 DEVECO_CLI=/nonexistent-deveco bash scripts/deploy.sh  # 只 warn，继续往下
bash -n scripts/deploy.sh                                                # 语法 OK
```

当前仓库 zip 的红色读数（21:05，`sha256=b64cb278…`，mtime 仍是 11-28 19:14）：

```
payload：共 84 个插件文件 · 与源码不同 4 · zip 里缺 16
  异：dsh-ontology/index.js ／ dsh-ontology/lib/auto-capture.js ／ dsh-tool-system/index.js ／ test/auto-capture.test.mjs
  缺：dsh-ontology/lib/{a2ui,a2ui-render,observe,plan,sampler,surface,view}.js 等 16 个
exit=1
```

## 4. 诚实边界（本轮没有做的）

1. **没有真的部署**：21:0x 另一条线正在用屏（scene 采集那条），本轮只读设备文件 + 本地自检。
   闸的「红色读数」用的是**当前仓库真实状态**（旧 zip），不是造的。
2. **没有让 `deploy.sh` 自动重打 payload**：那会把 100MB zip 的备份/还原逻辑复制一份，
   而 `hong-deploy-test.sh` 已经做了这件事（它就是 `deploy.sh` 的前置包装）。闸只负责「挡住」。
3. **`hong-deploy-test.sh` 本身没加同样的自检**：它先重打再调 `deploy.sh`，闸会在它内部生效，
   所以重打失败时它也会停在同一个报错上。**未验证**的是「重打成功 → 闸通过」这条组合路径
   （要真跑一次部署，本轮避开占用）。
4. `HONG_PAYLOAD_ZIP` / `HONG_ALLOW_STALE_PAYLOAD` 两个环境变量是给测试与复现用的，不进发布流程。
