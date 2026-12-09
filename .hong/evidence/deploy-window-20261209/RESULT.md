# 证据 · 2026-12-09 12:1x · 部署窗口执行（`hong-deploy-test.sh`）——真机已带 4 项改动，§4 ①⑤ PASS，②③④ 待

> 线：鸿 · 部署窗口 · 设备 `<serial>`（在线、未锁屏）
> 采样时刻：2026-12-09 12:15–12:21 +08:00 · 监视器 29988 已于 11:55 自然结束（`ps` 无 page-watch 进程）= 部署前置条件满足

## 1. 部署前状态

| 项 | 值 |
|---|---|
| 仓库载荷闸 | `bash scripts/deploy.sh --check-payload` → **EXIT=1**（91 文件 · 异 3：`lib/observe.js` / `observe.test.mjs` / `sampler.test.mjs`）= 应然，有新改动未装配 |
| 仓库 zip sha256 | `aa1686350b8423b8965ecdd845a74963580c59fa42f791181a1c3721077df02b`（101,182,583 B） |
| 设备 App | pid=23816 · 屏幕 DIM · 最近 turn 25 分钟前 |
| `DEVICE-STATE.md` | `- 时间：2026-12-08 00:00` · mtime 12-08 00:00（30.9h 未刷新） |
| `.skills-version` | device-check=1 / daily-brief=1 |
| 其他写者 | 无：`next.md` mtime 12-09 08:53；`entry/src` WIP mtime 停在 12-04；无 assemble/deploy 进程 |

## 2. 执行（一条命令）

```bash
bash scripts/hong-deploy-test.sh <serial>   # 重打 payload → deploy.sh → 退出时还原 zip
```

- 装配：`payload written: 97M`；载荷闸复核 **「91 个插件文件与 host/ 源码逐字节一致」**（旧 zip 的 3 处差异已进新 payload）。
- 构建：`BUILD SUCCESSFUL in 10 s 970 ms`；ArkTS 0 error（只有既有 deprecation 类 WARN）。
- 安装启动：`Smoke: PASS`；`重启 App（旧 PID：628 → NEW PID：1276）`。
- 收尾：**已还原部署前的 zip，sha256=`aa1686350…` 与部署前逐字节一致**；`build-profile.json5` 已还原（`git status` 无差异）。
- **仓库 zip 现在是旧的（按设计）**：部署后 `deploy.sh --check-payload` 又回到 EXIT=1（异 3）。下次要验新代码只能再走 `hong-deploy-test.sh`，不能直接 `deploy.sh`。

## 3. 部署后即时验收（可复跑，原始输出 `postdeploy-immediate.txt` / `postdeploy-payload.txt`）

| # | 判据（RESULT §4） | 结果 |
|---|---|---|
| ① | 部署后 `DEVICE-STATE.md` `- 时间：` = 12-09、mtime = 重启时刻 | **PASS**：`- 时间：2026-12-09 12:18`；mtime `2026-12-09 12:18`；**且文件头已变成新版文案**（「启动时与前台每 5 分钟按需刷新」，含 35 分钟新鲜度说明）= 新写端代码在跑 |
| ⑤ | `.skills-version` device-check=2、daily-brief=2 | **PASS**：`device-check=2 / daily-brief=2 / clipboard-help=1` |
| — | 新 payload 真在设备上 | **PASS**：`observe.js` grep `stale_source`=**3**；`index.js` grep `sceneBacklog`=**2**；`lib/scene-backfill.js` 存在；`lib/auto-capture.js` grep `回答\|请`=**1**；`index.js` 53,964 B（12-19 mtime） |
| — | 启动健康 | **PASS**：`[2026-12-09T04:19:40.890Z] [boot-report] tools(40)`（calendar_today 仍在）；pid=1276；最近 turn 2 分钟前；卡片最后 push 2 分钟前 |
| — | 回填诊断落盘 | **PASS**：`dsh-home/ontology/behavior/last-backlog.json`（12-19）`{"windowHours":24,"lines":507,"malformed":0,"buckets":24,"candidates":24,"recorded":0,"skipped":24,"failed":0,"reason":null}` = 健康时 no-op |
| — | 采样恢复 | **PASS**：`last-sample`（日历/场景）均 `bucket:"2026-12-9T12"`、`recorded:true`、`reason:"recorded"`（12:19:51）；观测流 183 行；无 `stale_source`（因写端先刷新了） |
| — | 缺口验收 | `node scripts/hong-behavior-gaps.mjs` → **缺口 0 个小时桶**；候选 24 → 写入 0 / 跳过 24 / 失败 0（EXIT=0） |
| — | 底座基线 | `bash scripts/hong-base-check.sh` → **36/36 全过** |
| — | ArkTS 门（部署前） | `bash scripts/test.sh arkts` → **97 文件 / EXIT=0** |

## 4. 仍未验（不许写成 done）

| # | 判据 | 为什么现在不能判 | 什么时候/怎么判 |
|---|---|---|---|
| ② | 不重启也刷新：部署后 >35 分钟两次采样，mtime 前进且 **pid 不变（1276）** | 12:21 距部署仅 2 分钟，阈值 30 分钟还没到 | 12:50 槽或之后：`hdc shell ls -l …/workspace/DEVICE-STATE.md` + `pidof`；mtime 应 ≈ 最后一次刷新（>12:48），pid 仍 1276 |
| ③ | 跨午夜：00:00 后 ≤35 分钟 `- 时间：`=12-10，首个桶 `ref=calendar:2026-12-10`；**不允许连续 2 桶 `stale_source`** | 需要过 00:00 | 12-10 00:5x 槽 |
| ④ | 卡片同源：卡片「今天 N 个」== 刷新后的 `- 今天的日程：` 行 | 需渲染卡面/读 form，非只读一条命令；且 `hong-card-check.mjs:281` 的 `keyEvent 3` bug 属卡片线 | 交卡片线或下一次不打断采样的懒验收 |
| — | 留迟补洞的**真漏洞**回填 | 设备当前历史桶 0 缺口（健康 no-op） | 等真出现「后台跨小时」的桶：`events.jsonl` 末尾出现 ts 早于写入时刻的 `scene_state`、ref 指向原始快照、该桶此前无行，且下一拍不再新增 |
| — | auto-capture name 修复的**真机行为** | 需要真人说一句 `我叫X…`；沙箱写不进、编造来源不做 | 等下一次真人输入（只读复核 `facts` 表即可） |

## 5. 边界

- 没写 `docs/`；没动签名材料（deploy.sh 自注入自还原）；没碰发布/支付；没改定时任务；没删数据。
- 仓库 zip 与源码现在**故意不一致**（脚本还原所致）；设备上装的是新 payload。任何后续部署必须走 `hong-deploy-test.sh`。
- 代码仍**未 commit**（「真机 PASS 后才 commit」）：待 §4 ②③④ 或至少 ② 打勾后，按 06:5x/08:5x 的批次清单一次性入库。

## 6. 补记（12:2x 再采样，精确化 ①）

部署流程内 App 两次启动：安装后首启（12:18 写 `DEVICE-STATE.md`）→ `deploy.sh` 末尾再次 force-stop+start（12:19:40 boot-report）
→ 重启后 `- 时间：` 重写为 **2026-12-09 12:19**。两次都是**同一次部署**内的启动写，不改变 ① 的 PASS 判据
（部署前是 12-08 00:00，部署后是当天）；**但 ② 的基线应取 12:19**（最后一次重启写），不是 12:18。
