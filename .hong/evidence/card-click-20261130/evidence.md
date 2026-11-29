# 卡片点击闭环 · 真机证据（2026-11-30 00:08 · 平板 MLR-AL00 / 6MFGK26527000022）

## 环境
- 装的是本轮源码：`bash scripts/deploy.sh 6MFGK26527000022`
  → `BUILD SUCCESSFUL` + `Smoke: PASS`；`OLD_PID=57404 → NEW_PID=57577`
- 屏幕：竖屏 1600×2560；负一屏「卡片」区 HarmonyGo 2×2 卡 frame bounds `[251,1651][771,2171]`
  （`uitest dumpLayout` 里 id = `CardsView_CardFrame_com.qtepp.harmonygo_*`）

## 复跑命令（约 40 秒）
```bash
HDC=/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc; S=6MFGK26527000022
"$HDC" -t $S shell "uitest uiInput keyEvent Home"; sleep 1
"$HDC" -t $S shell "uitest uiInput swipe 80 1300 1520 1300 600"; sleep 2      # 到负一屏「卡片」区
"$HDC" -t $S shell "uitest dumpLayout -p /data/local/tmp/l.json"               # 取卡 bounds 中心
"$HDC" -t $S shell hilog -r
"$HDC" -t $S shell "uinput -T -c 511 1911"                                     # 触摸点卡中心
sleep 3
"$HDC" -t $S shell "timeout 4 hilog" | grep -E 'Ability opened source=widget|QuickAskInbox'
"$HDC" -t $S shell "tail -2 /data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files/dsh-home/widget/card-metrics.jsonl"
```

## 实测输出（2026-11-30 00:08:48）
台账（`card-metrics.jsonl` 末尾两行）：
```
{"ts":1795968388551,"event":"push","status":"idle","forms":2}
{"ts":1795968528651,"event":"open","source":"widget"}
```
hilog：
```
11-30 00:08:48.652 57577 57577 I A00000/com.qtepp.harmonygo/testTag:        Ability opened source=widget
11-30 00:08:48.679 57577 57577 I A00000/com.qtepp.harmonygo/QuickAskInbox:  delivered to page, len=10
11-30 00:08:48.687 57577 57577 I A00000/com.qtepp.harmonygo/testTag:        Ability onForeground
```
截图 `final-cardtap.jpeg`：App 会话页在前台，输入框预填「帮我看看剪贴板里这段」（10 字，与 `len=10` 对账）。

## 反例（00:09，同一 build）
```
"$HDC" -t $S shell "aa start -a EntryAbility -b com.qtepp.harmonygo"
 → 00:09:22.779 Ability opened source=icon        （无 QuickAskInbox 行）
"$HDC" -t $S shell "aa start -a EntryAbility -b com.qtepp.harmonygo --ps quickAskText 测试预填"
 → 00:09:25.070 QuickAskInbox: delivered to page, len=4
 → 00:09:25.071 Ability opened source=quickask
```

## 这张图是什么卡（口径边界）
- 卡片在**负一屏「卡片」区**（`card-on-negative-one.jpeg` 可见）；桌面的 8 页里**没有**这张卡
  （逐页 `uitest dumpLayout` 扫 `id/key` 无 `CardsView_CardFrame_com.qtepp*`）。
- 两处是同一个 form / 同一个 `FormLink`；本证据证明的是这条链路，**不主张「桌面页上的那张卡已验证」**。
- 重量装会移除卡片；要把卡放回桌面：长按桌面空白 → 卡片 → 搜 `HarmonyGo` → 添加至桌面。

## 2026-11-30 00:30 补记：hilog 会轮转 → 持久锚改用「台账两行 + updateTime」

`contact-pick` 复核时发现 `hilog -x` 已被轮转（最早只到 00:15:15，`QuickAskInbox` 命中 0），
且 App 进程已退出——**我那三条 hilog 行不能随时复跑**（它们是当场读数，不是档案）。
台账不会轮转，所以改用两条**任何时刻都能复读**的设备侧锚：

```bash
HDC=/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc; S=6MFGK26527000022
P=/data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files/dsh-home/widget
"$HDC" -t $S shell "grep -E '1795968562779|1795968565070' $P/card-metrics.jsonl"
# {"ts":1795968562779,"event":"open","source":"icon"}      ← 2026-11-30 00:09:22
# {"ts":1795968565070,"event":"open","source":"quickask"}  ← 2026-11-30 00:09:25
```

为什么这两行只可能由 `3c95763` 的代码写出（已独立复算）：

```bash
git show 46c28e9:entry/src/main/ets/entryability/EntryAbility.ets | grep -c openSource   # 0
git show 46c28e9:entry/src/main/ets/entryability/EntryAbility.ets | grep -c "'icon'"     # 0
git show 3c95763:entry/src/main/ets/entryability/EntryAbility.ets | grep -c openSource   # 2（第100行调用 + 第109行声明）
git show 3c95763:entry/src/main/ets/entryability/EntryAbility.ets | grep -c "'icon'"     # 1
```
`46c28e9` 只有 `recordOpen(fromWidget ? 'widget' : 'other')`（第 88 行），**写不出** `icon` / `quickask` 这两个桶。

所以完整对账口径（写死，别再漂）：
- **二进制锚**：HAP `1.1.0(1010000)` + `updateTime 1795968152535`（= 2026-11-30 00:02:32，我这次 deploy）
- **源码内容**：`3c95763`（构建时这 3 个 `entry/**` 文件还未提交，现已入库）
- **台账锚**：上面两行（`source=icon` / `source=quickask`）
- **hilog 行**（`Ability opened source=widget` / `QuickAskInbox: delivered to page, len=10`）：**当场读数**，缓冲区会滚掉，不当档案用
- HEAD 之后 → `3aa7d7c`（另一条线的补提交，父 `3c95763`），**未重装**；HEAD 与二进制不对上是正常的
