# 证据 · 日程标题不上桌面卡片（相邻缺口 ①）· 2026-12-01 21:03–21:05

## 1. 改动（3 文件 + 1 新增）
```
 M .hong/next.md
 M entry/src/main/ets/common/WidgetState.ets
 M entry/src/test/LocalUnit.test.ets
?? .hong/evidence/calendar-privacy-20261201/
?? entry/src/main/ets/common/CardRedact.ets
```

## 2. 静态检查（复跑）
```bash
bash scripts/test.sh arkts
```
实测输出：✓ arkts（86 个文件）→ 全部通过

## 3. 单测 + 覆盖（复跑，证明新用例真的跑了，不是只看 exit code）
```bash
bash scripts/test.sh local
python3 -c "import json;d=json.load(open('entry/.test/default/outputs/test/reports/coverageReport.json'));print([ (f['summary']['lines'], [(x['name'],x['count']) for x in f['functions']]) for f in d['files'] if 'CardRedact' in f['path'] ])"
```
实测输出：✓ local（19.7% 行覆盖）；CardRedact lines {total 11, covered 11, pct 100}，calendarCardLabel **调用 7 次**
（7 = 本轮 5 个用例里的调用次数之和 1+2+1+2+1，所以用例确实执行了）

## 4. 红证（反例：把代码改回改造前行为，测试必须红）
把 CardRedact.calendarCardLabel 临时改成改造前的 fail-open 写法（`return \`今天 \\``），
再跑 `bash scripts/test.sh local`，实测输出：
```
ERROR: Error in hides the line when the calendar is unreadable, expect 今天 （未授权，读不到） equals 
ERROR: Error in fails closed on an unknown shape instead of echoing raw text, expect 今天 和张总谈裁员 equals 
ERROR: Error in keeps multi-digit counts, expect 今天 12 个，最近：晨会（09:00） equals 今天 12 个
✗ local（4 个断言失败）
```
→ 改回后 `bash scripts/test.sh local` 恢复 ✓（内容与 21:03 执行过的那次逐字节相同）。

## 5. 边界（诚实）
- **真机未验**：21:00 `hdc list targets` = `[Empty]`（平板 6MFGK26527000022 不在线）。
  `uitest dumpLayout` grep 日程标题应 0 命中——这条**没跑**，待解锁后补。
- 本轮只裁**卡片读取点**（`WidgetState.readTodayEventsLabel`）；`DEVICE-STATE.md` 里日程原文保留，
  因为 App 内回答「今天有什么事」要用它。NodeHost 未改。
- `docs/RESTRICTED-VIEW.md` 未改（`docs/` 是发布目录，等人拍板）。
