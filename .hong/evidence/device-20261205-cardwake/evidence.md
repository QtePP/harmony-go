# 卡面「一直找不到」的真因：设备锁屏（2026-12-05 12:0x）

设备：<serial> · 命令均可复跑 · 复核时刻 12:00–12:10

## 1. 熄屏证据（PowerManagerService）

```
$ hdc shell "hidumper -s PowerManagerService -a -s" | grep -E "Current State|OverrideTimeout"
Current State: SLEEP  Reason: 12  Time: 265262537
ScreenOffTime: Timeout=-1ms  OverrideTimeout=10000ms
```

## 2. 卡片在哪一屏（FormMgr，不看屏就能知道）

```
$ hdc shell "hidumper -s FormMgr -a -r" | grep -B8 com.qtepp.harmonygo
  FormId [ 105636407 ]    formLocation [ DESKTOP ]         formVisibility [ INVISIBLE ]  formStatus [ RECYCLED ]
  FormId [ 1253384991 ]   formLocation [ NEGATIVE_SCREEN ] formVisibility [ INVISIBLE ]  formStatus [ RECYCLED ]

$ hdc shell "hidumper -s FormMgr -a '-v com.qtepp.harmonygo_100_0'"
  hasFormVisible [0]
```

→ 两张卡都还绑着：一张在**桌面**、一张在**负一屏**；熄屏时全部 `INVISIBLE/RECYCLED`、`hasFormVisible=0`。
（`storage` 里两张也都在，30 张系统卡片总表可见。）

## 3. 唤醒只到锁屏（这是 7 条路径都「没找到」的真因）

```
$ hdc shell "power-shell timeout -o 90000" ; hdc shell "power-shell wakeup"
已唤醒屏幕（power-shell wakeup）→ 当前 AWAKE
$ hdc shell "uitest dumpLayout -p /data/local/tmp/afterwake.json"
DumpLayout saved to:/data/local/tmp/afterwake.json
$ grep -o "Lock[A-Za-z]*" /tmp/afterwake.json | sort -u
Lock
LockRootComponent
LockWidgetView
```

同刻截图 OCR（`snapshot_display -f` + `read-image.sh`）读到的是锁屏：

```
现在时间
12:04
12/05
星期六
下班倒计时
```

→ `power-shell wakeup` 只把屏幕点亮，**桌面没有加载**；Home/左翻/右滑都停在锁屏上。
之前几轮（12-04 04:15 / 12-05 04:05 等）报「7 条路径都没找到」，扫的就是这一屏。

## 4. 锁屏时 App 也拉不起来（不是 bug，是系统行为）

```
$ hdc shell "aa start -a EntryAbility -b com.qtepp.harmonygo"
error: failed to start ability.
Error Code:10106102  Error Message:The device screen is locked during the application launch, unlock screen failed.
```

## 5. 本轮收口时设备已还原

```
$ hdc shell "power-shell timeout -o 10000"
Override screen off time to 10000
$ hdc shell "power-shell suspend"
SuspendDevice is called
$ hdc shell "hidumper -s PowerManagerService -a -s" | grep Current
Current State: SLEEP  ...  OverrideTimeout=10000ms
```

App 处于 force-stop 后的未启动态（锁屏时 `aa start` 被系统拒绝）；解锁后点图标即正常启动。
卡片注册表 `forms=2`、最后 push `2026-12-05T02:31:45.810Z`（= 本地 10:31）→ 卡片管线仍活着。

## 6. 结论

- 「卡片找不到」不是卡片被移走，也不是 `dumpLayout` 看不到（18:30 那条仍成立，是**另一层**仪器盲区）；
  本轮这层的真因是**屏幕熄屏 + 唤醒后停在锁屏**。
- 要看真实卡面，必须**陈景翀解锁**（我不持有解锁凭据，也不应尝试解锁）。
- 探测器已改成：先问电源状态 → 再问 FormMgr 落位 → 认锁屏立即停 → 只在解锁态翻页。
