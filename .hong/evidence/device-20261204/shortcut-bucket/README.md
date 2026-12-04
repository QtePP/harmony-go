# `shortcut` 桶 · 真机复核（2026-12-04 22:0x）

> 起因：`.hong/capabilities.md` §3.2 ② 一直写「`shortcut` 桶没被真机点过（只有分类代码）」。
> 本轮真机走了一遍，结论是**两件事要分开记**：桶逻辑 PASS，启动器入口不存在。

## 1. 桶逻辑：PASS（合成 want，设备 6MFGK26527000022）

```bash
HDC=/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc
D=6MFGK26527000022; F=/data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files
"$HDC" -t $D shell 'aa start -a EntryAbility -b com.qtepp.harmonygo --ps shortcutId new_chat'
"$HDC" -t $D shell "tail -3 $F/dsh-home/widget/card-metrics.jsonl"
```
实测落行：`{"ts":1796393009164,"event":"open","source":"shortcut"}`（`ClassifyLaunchSource` 读 `want.parameters.shortcutId`）。
即：**want 带 `shortcutId` → 台账 `source=shortcut`**，与 `LaunchSource.ets:44-47` 一致。

## 2. 启动器入口：**不存在**（真长按，不是没试）

```bash
"$HDC" -t $D shell "uitest uiInput longClick 337 236"   # 图标图像中心；菜单随后出现
"$HDC" -t $D shell "uitest dumpLayout -p /data/local/tmp/lp3.json"
```
菜单只有三项：**卡片 / 添加应用锁 / 卸载**，**没有 `shortcuts.json` 里声明的「新对话」**
（原文见 `02-launcher-longpress-menu.json` 的 text 节点：`卡片`、`添加应用锁`、`卸载`）。
与 `docs/DSH-GO-PARITY.md:119`（「桌面长按菜单未显示该条目（启动器行为，未深究）」）一致 →
**不是本轮新发现的 bug，是已知未深究项**；本轮只把它从「没点过」升级成「点了，菜单里确实没有」。

## 3. 踩坑（省下一次）

- `uitest uiInput longClick <x> <y>` 打在图标**标签**区（y≈270）时会被当**点击**直接启动 App（台账 `source=icon`）；
  打在**图标图像中心**（337,236）才出长按菜单。坐标取 `AppIcon_Image_...` 的 bounds 中心，不要取标签文字。
- `uitest dumpLayout` 在**应用启动闪屏**上也会成功返回（12 个文本节点，含「正在准备运行时」），
  别把它的成功当「菜单没出来」的证明——两次 dump 之间要留 ≥1.5 s 且确认屏幕类型。

## 4. 结论怎么记

- `shortcut` 桶：**逻辑 PASS（合成 want）**；**真入口未出现（启动器不显示）**。
- 不要把第 2 条写成「桶 FAIL」——分类是对的，缺的是系统入口；也不要把第 1 条写成「真机点过」。
