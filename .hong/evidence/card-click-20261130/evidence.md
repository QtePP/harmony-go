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
