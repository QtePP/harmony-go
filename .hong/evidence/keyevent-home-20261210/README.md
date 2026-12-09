# 卡面验收仪器两处修复（2026-12-10 04:5x · 鸿·中台底座线 · 槽 `schedule-4c9f4a3c`）

> 设备 `<serial>`（旧平板，已装 HarmonyGo）、未锁屏、屏幕 AWAKE→DIM。
> 本目录是「`node scripts/hong-card-check.mjs --force-stop` 7 条路径**首次真机 PASS**」的全过程证据。
> 本轮没部署、没改设备数据、没写 `docs/`、没碰 `dsh-payload.zip`/签名/发布/支付、没碰别人 ArkTS WIP。

## 一句话结论

**卡面验收仪器坏了两个地方，修好后 `--force-stop` 全路径第一次 PASS（exit 0，非白名单 0 命中）。**

1. `Home` 用 `uitest uiInput keyEvent 3` —— 在本机**不是 Home**，按了毫无效果（只把屏 DIM→AWAKE）。
2. 「App 是否在前台」探针 = `grep -c 'com.qtepp.harmonygo'` —— 桌面上的卡片节点 id 就是
   `CardsView_CardFrame_com.qtepp.harmonygo_<uuid>`，所以**卡片只要在可见页，桌面就被误判成「App 在前台」**
   → `report()` 一律 contaminated → 7 条路径即使找到卡片也永远「未验 exit 2」。
   （force-stop 之后还沿用了杀之前的 `appForeground=true`，叠加同一后果。）

## 证据（全部可复跑）

| 文件 | 内容 |
|---|---|
| `keyevent-test.txt` + `keyevent-test.sh` | 受控实验：App 前台 → `keyEvent 3` → 仍 App；`keyEvent Home` → `com.ohos.sceneboard`；`aa start` 还原（pid 不变）。 |
| `old-probe-on-desktop.txt` | force-stop 后的桌面布局（236 KB）：根 bundleName=`com.ohos.sceneboard`，但旧判据 `grep -c 'com.qtepp.harmonygo'`=**1**（命中卡片 frame id，不是窗口）。 |
| `card-check-after-fix.txt` | 第一次修完 keyEvent 后跑（仍 未验 exit 2）——记录「原地+OCR 已找到文案却被过期 appForeground 判死」的现场。 |
| `card-check-after-fix-2.txt` | 加了「杀完重新探一次」但探针本身仍错（grep 含 frame id）→ 仍 未验 exit 2。 |
| `card-check-after-fix-3.txt` | **探针改成「只看根窗口 bundleName」后：PASS / exit 0**。 |
| `selftest.txt` | `--selftest` **36 项**通过（31 → 36：+Home 字面量、+无 keyEvent 3、+swipe 计数、+两条前台探针回归）。 |
| `hong-base-check.txt` | `bash scripts/hong-base-check.sh` **36 项全过**（离线回归）。 |

## 真机 PASS 原文（`card-check-after-fix-3.txt`）

```text
设备：<serial>
卡片注册表：forms=2 · 最后 push 2026-12-09T20:55:54.693Z (forms=0)
屏幕：AWAKE
已 force-stop App（它在前台会挡住桌面；验收结束会自动重新打开）
找到  路径「原地」+OCR · 卡片文案 3 条：
    记住 2件事
    内容更新于 04:54
    过去1小时：一直待着，在
PASS  非白名单词表 0 命中
已重新打开 App（验收前它本来在跑）
```

- 「记住 2件事」== 投影 `operator-view.json` 的 `memoryCount:2`（投影 mtime 04:56，即卡片那拍推送的源；
  同刻 `hong-view-check` 投影 + surface 两份 PASS、mtime 差 0s）。卡片在恢复后的当前桌面页可见，
  所以 path「原地」就命中，后面的 Home+翻页路径没被用到（下一轮若要验 7 条路径的翻页，需要卡片不在可见页的场景）。
- 收尾设备已还原：App 重新拉起（pid 变化），观测流 215 行、last-sample `bucket 2026-12-10T4 recorded:true`。

## 改动（只一个文件）

`scripts/hong-card-check.mjs`：

- `navCommands(path)` 纯函数（+`gotoPath` 消费它）：`home` → `uitest uiInput keyEvent Home`；
- `isAppForegroundLayout(text)` 纯函数（+`probeAppForeground` 用根窗口 bundleName 判定；force-stop 后重探）；
- `selftest` +5 项（31→36）。

## 归属与回滚（诚实记）

- 12-09 01:54 那轮把这个 keyEvent bug 标成「属卡片线，只报不改（或下轮带证据改）」。
  本轮按「下轮带证据改」执行；**若卡片线不同意**，revert 本目录对应的那一个 commit 即可
  （只动 `scripts/hong-card-check.mjs`，无其它文件耦合）。
- 回归窗口：该探针是 2026-12-07 20:05 为修「假 FAIL」加的（`2fc93e6`），
  从那时起到本轮之前，**只要卡片在可见页，`--force-stop`/默认路径就不可能 PASS**（一直 未验）。
  12-06 的两次 PASS 在探针之前，所以历史 PASS 不受影响。

## 没有验的（诚实）

- 7 条路径的「翻页」分支（本轮卡片在首页，path「原地」就命中；Home/左翻/负一屏分支未执行到）。
- 失败关闭反例（删投影→卡片掉 0）仍做不了：`hdc file send` 写 App 沙箱被拒（04:53 实测
  `Error opening file: permission denied`），仍等 App 侧「模拟投影缺失」调试开关（`docs/FAIL-CLOSED-PROBE.md`）。
- 关权限反例（需人在设置里关日历权限）。
