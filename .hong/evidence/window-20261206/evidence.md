# 证据：近 7 天窗口第一次真的裁掉旧数据（页面 == CLI，2026-12-06 18:22）

> 11-30 的 INCONCLUSIVE 判据是：「最早一行 2026-11-29 16:05:01 在 2026-12-06 16:05:01 掉出窗口，届时才算被真数据区分」。
> 今天 18:22 复跑：**台账 1050 行、跨度 7.0917 天 → 排除 20 行**（窗口 1030/1050），页面与 CLI 同刻逐行相等，含「排除 15 / 排除 5」两行。

## 1. 真机同刻对照（设备 <serial> / MLR-AL00）

| 侧 | 时刻 | 文件 |
|---|---|---|
| 诊断页（uitest dumpLayout，设备内 ArkTS） | 18:22:33 | `page-metrics-1822.txt`（原始 dump：`/tmp/l8.json`，设备 `/data/local/tmp/l8.json`） |
| CLI（`bash scripts/card-metrics.sh <serial>`） | 18:22:34 | `cli-1822.txt` |

**逐行 diff：8/8 行相等，0 处不同**（归一化只去掉 Markdown `**` 与行内多空格；页面无 `**` 是已知渲染差异）。
两行窗口指标逐字相同：`窗口打开 452/467，排除 15`、`窗口推送 579/584，排除 5`。

## 2. 为什么这次「排除 15/5」是真信号而不是新旧口径巧合

- 台账跨度 **7.0917 天**（最早 11-29 16:05:01，最新 12-06 18:17:02），cutoff = 11-29 18:22:41 → **20 行出窗**。
- 落在 cutoff ±120 s 内的行 **0 条**（最近一行距 cutoff **1292 s**）→ 设备时钟与主机时钟的秒级偏差**不可能**改变包含关系，排除数对两侧是同一个数。
- 台账行数 1051 = 窗口内 1031 + 窗口外 20；CLI `--json` 同刻：`window_rows=1030`（18:22:34 跑时台账又 +1 行前的快照），`window_opens=452 / 467`、`window_pushes=578→579 / 583→584`。
- 差值自洽：全部−窗口 = 15 open + 5 push = **20 行**，与跨度算出的出窗行数逐一对上（不是「数字变了」而是「按 ts 裁掉了该裁的」）。

## 3. 复跑（约 1 分钟）

```bash
HDC=/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc; S=<serial>
# 页侧：设置 → 诊断（dumpLayout 里找含 '--- card metrics ---' 的 Text）
"$HDC" -t $S shell "uitest dumpLayout -p /data/local/tmp/l.json"
# CLI 侧，同刻：
bash scripts/card-metrics.sh $S
```

## 4. 边界

- 页面用设备时钟、CLI 用主机时钟算 cutoff：本次两刻相差 1 s，且最近行距 cutoff 1292 s，结论不受影响；未来若恰有行落在 cutoff ±几秒内，需按「同日两刻」重跑。
- 已知非功能性差异仍在（`percentLabel` round-half vs Python `:.0%` 半数取偶；本次 10%/8% 未命中 x.5 分叉）。
