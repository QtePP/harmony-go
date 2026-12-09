# 证据 · 2026-12-09 08:5x · 部署预检（不部署）：arkts 红→绿 + 载荷旧（应然）+ 监视器/设备在跑

> 线：鸿 · 中台底座（`schedule-4c9f4a3c`）· 设备 `<serial>`（在线、未锁屏、App pid 23816、屏幕 DIM）
> 采样时刻：2026-12-09 08:50–08:53 +08:00 · 结论：**预检 PASS，部署未做（按 06:5x 计划留给 12:50 槽）**

## 1. 预检结果（四条，逐条可复跑）

| # | 检查 | 命令 | 结果 | 判读 |
|---|---|---|---|---|
| ① | ArkTS 静态 | `bash scripts/test.sh arkts` | 首次 **✗ 红（1 项失败 / 7 error）** → 修掉假红后 **✓ 97 个文件 EXIT=0** | 红不是源码问题，是证据目录的 `.ets` 副本被当源码送检（见 §2） |
| ② | 载荷新鲜度 | `bash scripts/deploy.sh --check-payload` | **EXIT=1**，`与源码不同 3`：`lib/observe.js` / `test/observe.test.mjs` / `test/sampler.test.mjs`（zip 里缺 0） | **应然**：04:5x 的日历 stale 修复还没装配进 `dsh-payload.zip`（06:5x 计划原文「应报载荷旧=正常」）；12:50 槽重打后应变绿 |
| ③ | 长跑监视器 | `ps -p 29988` | `node scripts/hong-page-watch.mjs --minutes 720 --every 120`，ELAPSED **08:57:15**，23:55:08 启动 → **预计 11:55 结束** | 在跑，**没提前 deploy**（会打断 12h 长跑） |
| ④ | 设备/采集 | `node scripts/hong-device-status.mjs` | 在线 / 未锁屏 / pid=23816 / DIM / 最近 turn 2 分钟前 / 观测流 **175 行** / 日历 93 条 93 桶 / 场景 82 条 82 桶 / last-sample `recorded:true` / 卡片最后 push 2 分钟前 | 采集没停；与 06:5x（171 行 / 91 桶）相比 2 小时 +4 行、+2 桶，节奏正常 |

## 2. 发现的假红（本次预检的真实产出）

- **现象**：08:50 首跑 arkts 红，7 个 error **全部指向** `.hong/evidence/device-state-refresh-20261209/DeviceStateRefresh.test.ets`
  （`Cannot find module '../main/ets/common/DeviceStateRefresh'` + 6 处 `arkts-no-any-unknown`）；源文件 `entry/src/test/DeviceStateRefresh.test.ets` 同刻是绿的。
- **根因**（两层，缺一不红）：
  1. `scripts/test.sh:suite_arkts` 自 2026-12-04 起把**未跟踪的 `.ets`** 也送检（`git ls-files --others --exclude-standard '*.ets'`）——为的是不漏新源码文件（GATES.md §3）。
  2. 06:5x 槽把两份**与源码逐字节相同的** `.ets` 快照拷进证据目录（`DeviceStateRefresh.ets` / `DeviceStateRefresh.test.ets`）。
     副本位置不在 `entry/src/test/**`，于是 `code-linter.json5` 的 `**/src/test/**/*` ignore 不覆盖它 → 里面的 `any` 报错；
     相对 import `../main/ets/common/...` 在证据目录里也解析不到。**08:50 首跑文件数 99 而 06:5x 记录是 97，差值正是这两份。**
- **修法（最小、可逆、不碰源码/脚本）**：两份副本重命名为 `.ets.txt`（内容逐字节不变，`evidence-rename.txt` 复核 = SAME）。
  证据不丢（它们本来就与源文件相同，diff-`diff-ours.diff` 已有完整改动），只是不再被 arkts 门当源码。
- **红→绿证据**：`arkts-red-before.txt`（首跑原样，7 error / 1 项失败）→ `arkts-green-after.txt`（97 个文件 / 全部通过）。

## 3. 为什么没顺手改 `test.sh`（把类修留给带门禁的槽）

- 类修应做：`files=$( { git ls-files '*.ets'; git ls-files --others --exclude-standard '*.ets'; } | grep -v '^\.hong/' | tr '\n' ' ')`（2 行 + 注释）。
- **但**：①改 `scripts/**` 按本仓 `AGENTS.md` §8 必须开 `gate_*` 门禁并 `gate_verify(close:true)`；
  ②`test.sh` 里还压着卡片线 12-04 的未提交 WIP（`card` 档 + 同一处 arkts 收集改动），本轮再叠加改动会让归属变糊；
  ③本槽授权是「预检」，不是「改门禁配方」。
- 因此写成 **12:50 后/下一件候选**（见 §5 ③），并在此记录约定：**证据目录冻结源码快照必须存 `.ets.txt`，不得用 `.ets`**。

## 4. 12:50 槽部署清单（本预检确认没变）

1. `node scripts/assemble-payload.mjs`（完整重打；**别加 `--help`/`--check-payload`**——这脚本不认这两个参数，会直接全量装配，04:5x 已踩过）
   → 之后 `bash scripts/deploy.sh --check-payload` 应 **EXIT=0**。
2. `bash scripts/test.sh arkts` 应保持 **97 个文件 EXIT=0**（证据目录别再放 `.ets`）。
3. `bash scripts/deploy.sh <serial>`（要等监视器 11:55 自然结束）。
4. 部署后按 `device-state-refresh-20261209/RESULT.md §4` 五条真机判据打勾；真机没打勾前**不许 commit**（D-011）。
5. 批次内容（06:5x 冻结）：12-08 auto-capture name / 02:5x 留迟补洞 / 04:5x 日历 stale（= 本次载荷 3 文件差）/
   06:5x 写端刷新（`DeviceStateRefresh.ets` 新 + `NodeHost.ets` + `EntryAbility.ets` + test）。
   ⚠️ `EntryAbility.ets` 另含别人 12-04 的 1004 行 WIP，部署会一并带上（已记录在案）。
6. 工作区快照：`git status --short` **146 行**（`git-status-precheck.txt`）；与 06:5x 的差异只在本次证据目录 + 证据副本改名。

## 5. 下一件候选（写给 12:50/后续槽，不是本槽做的）

- ① 部署 + 真机五条判据（最高优先，按 §4）。
- ② 部署后若午夜后连续 2 桶 `stale_source` → 把刷新提前到 `onForeground` + 缩短阈值（**先别改判据**）。
- ③ arkts 门的 `.hong/` 排除（§3 的 2 行），开 gate 后做；做完在 `docs/GATES.md §3` 的 arkts 配方补一句。
- ④ `communication_style=简洁` 补录等陈景翀一句话；⑤ `docs/BASE-SIGNALS.md §5.3` reason 词表补 `no_stamp`/`stale_source`。

## 6. 边界（本槽没做什么）

- **没 deploy**（监视器 11:55 才结束）、没写设备文件（只读 `hdc`/`node scripts/hong-device-status.mjs`）、没重启 App；
- 没动 `dsh-payload.zip` / 发布 / 签名 / 支付；没写 `docs/`；没改定时任务；**没改 `scripts/test.sh`**；
- 只在 `.hong/evidence/` 内改名 2 个文件 + 新增本证据目录；未提交、未推送。
