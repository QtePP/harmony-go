# 证据 · 保 interval 跨午夜（12-09 23:50 槽）· §4③ ① 已 PASS

> 槽：`schedule-4c9f4a3c`（鸿·中台底座 23:50）· 设备 `<serial>`（MLR-AL00 · API26 · 在线/未锁屏/DIM · App 前台）
> 采样：2026-12-09T23:50–2026-12-10T00:04:25 +08:00
> 目的：执行 22:5x 交接的「一件」——**保 5 分钟 interval 活着跨午夜**，给 12-10 00:50 槽的 §4③ 跨午夜判据做前置。
> **本轮只读 hdc；未部署、未改代码、未写设备文件、未做任何屏操作。**

## 1. 结论（两条）

1. **interval 活着跨午夜**：原始场景流 `behavior/events.jsonl` 连续三拍 `15:53:57Z / 15:58:57Z / 16:03:57Z`（= 本地 23:53:57 / 23:58:57 / **00:03:57**），间隔恰 **300s**；第三拍 `time.hour=0, minute=3, dayOfWeek=4`。
2. **§4③ 判据 ① 已 PASS**：`workspace/DEVICE-STATE.md` mtime `2026-12-10 00:03`，正文 **`- 时间：2026-12-10 00:03`**
   —— 跨日刷新在 00:03:57 那拍发生，落在预登记窗口（`00:0x`，x∈0–3）内。
   → **00:50 槽只需判 ②（首个 calendar 桶 `ref=calendar:2026-12-10`）**，① 不用再等。

**无干预**：mtime 未超 12 分钟阈值、监视器窗口内无 `PAGE_LEFT`/`STALL`、App 前台 + 屏幕 DIM + 充电 → 按交接「不做别的」，未 `aa force-stop`/`aa start`，故 **不需要** `MANUAL-CONTROL-WINDOW` 行。

## 2. 证据原文（`pre-post-midnight.txt`）

### 2.1 跨午夜第一拍（00:04:13 采样）

```
device date: Thu Dec 10 00:04:14 CST 2026
-rw-r--r-- 2026-12-10 00:03 behavior/scene.json
{"ts":"2026-12-09T16:03:57.419Z", ... "time":{"hour":0,"minute":3,"dayOfWeek":4,"timeZone":"Asia/Shanghai"},
 "app":{"foreground":true,"durationMs":42300456}, "network":{"online":true,"type":"wifi"}, "battery":{"level":80,"charging":true}}
-rw-r--r-- 2026-12-10 00:03 behavior/events.jsonl   （原始场景流，300s 节拍连续）
-rw-rw---- 2026-12-10 00:03 workspace/DEVICE-STATE.md
- 时间：2026-12-10 00:03
```

原始场景流末三拍（`behavior/events.jsonl`，同一文件 75 万→76 万字节，节拍点）：

```
{"ts":"2026-12-09T15:53:57.419Z",...}
{"ts":"2026-12-09T15:58:57.419Z",...}
{"ts":"2026-12-09T16:03:57.419Z",...}   ← 00:03:57 本地，跨午夜后第一拍
```

### 2.2 监视器（`.hong/evidence/page-watch.tsv`，pid 18154 存活，22:56 启动 / 120 分钟 → 覆盖到 00:56）

```
15:47:39Z DIM app lastTurn=27min bucket=2026-12-9T23
15:50:41Z DIM app lastTurn=0min  bucket=2026-12-9T23   ← 23:49:39 turn 落地
15:53:43Z DIM app lastTurn=4min  bucket=2026-12-9T23
15:56:45Z DIM app lastTurn=7min
15:59:47Z DIM app lastTurn=10min
16:02:50Z DIM app lastTurn=13min                       ← 00:02:50 快照
```

窗口内无 `PAGE_LEFT` / `STALL`；`topWindow=app` 全程。

### 2.3 观测流（calendar 侧，`ontology/behavior/events.jsonl`，mtime 23:19 = 上一小时桶）

```
{"kind":"calendar_day_count","value":0,"ref":"calendar:2026-12-09","ts":"2026-12-09T15:19:39.927Z"}   ← 最后一条（23:19:39）
{"kind":"scene_state","value":"still/on","ref":"scene:...","ts":"2026-12-09T15:18:57.415Z"}
```

→ 下一个 calendar 桶应在 **00:19:39** 的 turn（`runSampling`）产生，`ref` 应为 `calendar:2026-12-10`。

## 3. 交接给 00:50 槽

- **① 已 PASS**（本节 §1.2）；00:50 只验 ②：`grep 'calendar' .../ontology/behavior/events.jsonl | tail -1` 应为
  `ref="calendar:2026-12-10"`、`ts≈2026-12-09T16:19:39Z`；`last-sample.json` `bucket:"2026-12-10T0"` `recorded:true`。
- 若 ② 没有：先看监视器 00:00–00:35 有没有 `PAGE_LEFT`/`STALL`（`page-watch.tsv`）；再看 turn 是否发生在 00:19:39（`lastTurn` 归零）。
- 监视器 `--minutes 120` **00:56 自动结束**；00:50 槽若要继续观察需重启（单实例闸：先看无实例再起）。
- ② PASS 后按 21:15 收口「下次 ①」进部署窗口（`hong-deploy-test.sh` → 新行 `srcTime≠ts` → 再入库 `srcTime` 代码）。

## 4. 复跑命令

```bash
HDC=/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc
DSH=/data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files/dsh-home
FILES=/data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files
"$HDC" shell "ls -l $DSH/behavior/scene.json; cat $DSH/behavior/scene.json"
"$HDC" shell "tail -3 $DSH/behavior/events.jsonl"
"$HDC" shell "ls -l $FILES/workspace/DEVICE-STATE.md; sed -n 3p $FILES/workspace/DEVICE-STATE.md"
tail -3 .hong/evidence/page-watch.tsv; ps -p 18154 -o pid,etime,command
```

## 5. 边界

没部署、没改代码、没写 `docs/`、没写设备文件（只读 hdc）、没做屏操作（无 `MANUAL-CONTROL-WINDOW`）、
没动 `dsh-payload.zip`/签名/发布/支付、没碰别人 ArkTS WIP、没改定时任务。

## 6. 变更历史

- 2026-12-10T00:04+08:00 建（23:50 槽）；`pre-post-midnight.txt` 为原始输出（00:04:13 / 00:04:25 两次采样）。
