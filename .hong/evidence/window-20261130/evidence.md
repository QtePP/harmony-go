# 证据：卡片指标「近 7 天」窗口在现有真数据下能不能被区分（2026-11-30 23:08–23:31）

> **结论：B 不可区分（当前数据不足）** —— 窗口 == 全量、排除 0 行；真台账跨度 **31.14 h（1.2975 天）** < 7 天。
> 这是合法结论，不是 PASS：口径已接上、窗口没被真数据区分。
> 设备：平板 **MLR-AL00** / `6MFGK26527000022`（在线；当前横屏 2560×1600）
> 源码锚：`HEAD 08fcee2` + 未提交的 `entry/src/main/ets/common/WidgetState.ets` / `entry/src/main/ets/pages/Index.ets` / `scripts/card-metrics.sh`

## 0. 窗口边界怎么算（读码，不是猜）

| 侧 | 位置 | 算法 |
|---|---|---|
| 页面 | `entry/src/main/ets/common/WidgetState.ets:118-119` | `METRICS_WINDOW_MS = 7 * 86400 * 1000`（= 604800000 ms） |
| 页面 | `WidgetState.ets:481` | `cutoff = Date.now() - METRICS_WINDOW_MS` |
| 页面 | `WidgetState.ets:521` | `inWindow = parsed.ts >= cutoff`（**含边界**：正好 7 天前的行算在窗口内） |
| 脚本 | `scripts/card-metrics.sh:61-62` | `CUTOFF = int(time.time() * 1000) - 7 * 86400 * 1000` |
| 脚本 | `scripts/card-metrics.sh:79` | `r["ts"] >= CUTOFF`（同为含边界） |

- `ts` 是 **epoch 毫秒**（`Date.now()` 写入），比较也在毫秒上：**无时区 / 夏令时问题**。
- 阈值是 **604800000 ms**，不是「第 7 个自然日」——没有 `第 7 天` 的 off-by-one；边界语义是「滚动 7 天（含边界）」。
- 两侧唯一区别：页面用设备时钟、脚本用主机时钟。本机与设备实测同刻相差 ≤1 s（见 §2 时间戳），对边界无影响。
- 已知的**非功能性差异**（不是窗口 bug）：CLI 文案里 `分母是**上界**` 带 Markdown 星号，页面渲染为 `分母是上界`；CLI 两组指标之间多一个空行。这与 2026-11-30 10:15 那轮「页面 == CLI」的口径一致（数字逐项相同）。
- **残留风险（23:31 发现，未改）**：页面 `percentLabel` = `Math.round`（半数进位），CLI = Python `:.0%`（半数取偶）——只有当比值百分数恰为 x.5 且整数位为偶数时差 1（`15/24=62.5%` → 页面 63% / CLI 62%；`1/8=12.5%` → 13% / 12%）。今天两个数 21/24=87.5%、21/120=17.5% 的整数位为奇，两边都进位 → 一致。**这不是窗口 bug，但会让未来的「页面 == CLI 逐行相等」失效**；修法是把 `percentLabel` 改成 round-half-even（本轮不动，避免和并发线抢同一个文件）。

## 1. B 的核心证据：真台账实际跨度（真机，可复跑）

```
$ HDC=/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc; S=6MFGK26527000022
$ "$HDC" -t $S file recv /data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files/dsh-home/widget/card-metrics.jsonl /tmp/ledger.jsonl
$ python3  # 见 span.txt 的完整脚本
rows=144 ts=144
earliest=1795939501049 (2026-11-29 16:05:01)
latest  =1796051605511 (2026-11-30 23:13:25)
span    =31.14 h = 1.2975 d
now     =1796052609891 (2026-11-30 23:30:09)
cutoff  =1795447809891 (2026-11-23 23:30:09)
rows_older_than_cutoff=0          ← 窗口 == 全量 的充要条件成立
oldest_leaves_window_at=2026-12-06 16:05:01 (in 136.6 h)
```

- 台账 144 行全部落在窗口内 → `window_opens == opens`、`window_pushes == pushes`、排除 **0**。
- 按产品口径翻译：**「本周卡片打开率」现在读不出周信号**，它等于上线以来的全量值（18% / 88%）。

## 2. 页面 == 脚本（口径已接，同刻，真机）

页面文本（`uitest dumpLayout` 的 Text 节点，23:16:38；`card-metrics-page-text-2316.txt`）：

```
--- card metrics ---
台账行数 144
  全部 App 打开          120   其中从卡片 21，非卡片 99
  按来源： icon 55 / other 37 / widget 21 / quickask 5 / share 2
  内容变化送达桌卡次数   24   ← 分母是上界：真曝光拿不到
  1) 卡片打开占比           18%   （可信，用这个汇报）
  2) 每次刷新打开率         88%   （只作趋势参考，别拿它判卡片有效性）
  3) 近7天卡片打开占比       18%   （窗口打开 120/120，排除 0）
  4) 近7天每次刷新打开率     88%   （窗口推送 24/24，排除 0）
```

脚本同刻（23:16:4x、23:22:20 两次；`cli-2316.txt`）：`144 / 120 / 21 / 24`、两条窗口行 `120/120 排除 0`、`24/24 排除 0`，百分比 `18% / 88% / 18% / 88%` —— **数字逐项相等**。
`--json` 的窗口字段：`window_rows=144, window_opens=120, window_opens_from_widget=21, window_pushes=24, window_card_open_share="18%", window_open_rate_per_refresh_upper_bound="88%"`。

## 3. 构建 / 部署 / 静态检查

```
$ bash scripts/test.sh arkts
✓ arkts（86 个文件）  全部通过
$ bash scripts/deploy.sh 6MFGK26527000022
BUILD SUCCESSFUL → Smoke: PASS → 进程已重启：OLD_PID=57368 → NEW_PID=57692
```

二进制锚：我这次 deploy 的 HAP `updateTime 1796051386273` = **2026-11-30 23:09:46**。
页面证据（§2）是在该构建上取的；23:13 期间另一条线在同一工作区重新构建安装（`updateTime 1796051595848` = 23:13:15），23:16 重开「诊断」复验，`pidof` 点击前后同为 **60625**（没有重启），窗口 4 行照旧、数值与 CLI 仍逐项相等 → 当前装机的 HAP（= 同一份工作区代码）含本窗口实现。

## 4. 为什么不能现在造出 A 级证据（诚实边界）

- **shell 写不进沙箱台账**：`hdc shell` 是 `uid=2000(shell)`，台账 `-rw-r--r-- 20020237:20020237`；`[ -w ]` 实测 `READONLY`（目录同）。想「塞一条 8 天前的假行」需要改 App 代码加调试入口 —— 本轮不做（超出「修窗口实现」边界）。
- **自然等**：保留安装与数据不清（不重装、不清缓存），最早一行 `2026-11-29 16:05:01` 将在 **2026-12-06 16:05:01** 掉出窗口（cutoff 越过它），届时 `排除 ≥1`，窗口第一次真正裁掉旧数据。距今 **136.6 h**。
- 也可以找旧设备/旧台账导入（`dsh_usage` 那条**不是**这张台账，见下），或把口径从滚动 7 天改成「自然周 + 上次重置点」。

## 5. 顺带核对（不在本单范围，只作事实澄清）

- `dsh_usage` 是**模型 token 用量**的 preferences 账本（设置页「今天 +1.1k · 近 7 天 +35.3k」），由 `model/Usage.ets` 按**日键**算 7 天（不是这张卡片台账，也不是 ms 滚动窗）。两者不要混：本单的「近 7 天」是 `dsh-home/widget/card-metrics.jsonl` 的 604800000 ms 滚动窗。

## 6. 复跑（约 3 分钟）

```bash
HDC=/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc; S=6MFGK26527000022
# 1) 台账跨度（B 判据）
"$HDC" -t $S file recv /data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files/dsh-home/widget/card-metrics.jsonl /tmp/ledger.jsonl
python3 - <<'EOF'
import json, time, datetime
rows=[json.loads(l) for l in open('/tmp/ledger.jsonl') if l.strip()]
ts=sorted(r['ts'] for r in rows)
now=int(time.time()*1000); cut=now-7*86400*1000
f=lambda ms: datetime.datetime.fromtimestamp(ms/1000).strftime('%F %T')
print("earliest", f(ts[0]), "latest", f(ts[-1]), "span_days %.4f" % ((ts[-1]-ts[0])/86400000))
print("rows_older_than_cutoff", sum(1 for t in ts if t < cut), "cutoff", f(cut))
EOF
# 2) 页面 == 脚本（同刻）
"$HDC" -t $S shell "uitest dumpLayout -p /data/local/tmp/l.json"
"$HDC" -t $S file recv /data/local/tmp/l.json /tmp/l.json
python3 -c "import json;d=json.load(open('/tmp/l.json'));t=d['children'][0]['attributes'].get('text','')"  # 逐节点找含 '--- card metrics ---' 的 Text
bash scripts/card-metrics.sh $S
```

## 7. 证据文件

| 文件 | 内容 |
|---|---|
| `span.txt` | §1 的跨度/窗口计算原始输出 |
| `card-metrics-page-text-2316.txt` | 23:16:38 页面文本（8 行，含 4 行窗口口径） |
| `layout-dump-2316-reinstalled-build.json` | 23:16:38 `uitest dumpLayout` 原始 JSON（页面文本的机器来源） |
| `layout-dump-2311-my-build.json` | 23:11 我这次 deploy 的 dump（142 行时的同一组 8 行） |
| `cli-2316.txt` | 23:16/23:22 `bash scripts/card-metrics.sh` 人读 + `--json` |
| `card-metrics-144rows.jsonl` | 台账快照（144 行；仅 ts/event/source/status/forms，无正文无密钥） |
| `panel-2316.jpeg` | 真机画面（诊断面板，台账行数 144 与窗口行可见区） |
