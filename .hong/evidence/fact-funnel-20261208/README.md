# 事实漏斗审计 · 2026-12-08 22:50–23:35+08:00

**问题**（schedule-4c9f4a3c · B 项）：底座画像（ontology facts）长不动，卡在代码还是在输入？
**方法**：全量拉设备 172 个会话文件 → 把 `source.kind="user"` 的消息分成「机器生成的 advisory prompt」与「人发的」→ 用**当前抽取器**对账 → 与设备 `facts` 表比对。
**采样时刻**：设备备份 `20261208-225232`（2026-12-08T22:52+08:00），会话文件 22:30 前最后一次写入。**这是快照，不是趋势结论。**

## 结论

1. **设备 facts = 2 / pending = 0 / meta.version = 4**（2 条 asserted + 1 次 propose + 1 次 reject，无新写入）。
   `name=陈景翀`（session b48e6645）、`allergy=花生`（session fbe8d1ef），两条都是真人说的、由模型 `remember` 写入。
2. **198 条 `source.kind=user` 消息里，157 条（79.3%）是机器生成的 advisory prompt**（`你是桌面卡片助手。当前：…`），
   真人消息只有 **41 条**；12-03 之后真人消息 **8 条**，其中画像陈述型 **1 条**（「你叫鸿」，还是关于助手的）。
3. **「抽得窄」已不是主因**：当前抽取器对 41 条真人消息只对 2 条产出候选（见 `extractor-vs-corpus-after-fix.json`），
   对 157 条机器提示 0 误抽——漏斗没坏。
4. **但抓到一个真实可达的精度 bug**（本轮已修，见 RED-GREEN）：11-29 设备原话
   `我叫陈景翀回答简短一点`（**没有逗号**，session b48e6645，15:44:34）被旧 name 正则吞成
   `name="陈景翀回答简短一点"`。真机上 11-29 确实有一条候选被用户「忽略」（12-01 复盘：version 0→3 = remember+propose+reject）。
   旧正则自 11-25（commit b4af963）起就是这个形状；设备部署的 `auto-capture.js:58` 至今仍是旧写法（本轮未部署，见下）。
5. **画像长不动的真瓶颈 = 输入里没有画像陈述**：底座靠「真人说出持久事实」生长；真人日均输入 ≈ 1 条任务句，
   不是陈述句。继续扩抽取面没有目标（41 条语料里已无可抽的第三种模式）。
6. **历史漏的 1 条不能由本会话补写**：`communication_style=简洁`（11-29 原话的一半）当时抽取器不认、现在认了，
   但设备沙箱是 uid 2000 写不进（只能读）；唯一写通道在设备侧（agent 工具 / 面板）。
   用合成 user 消息去触发 write **等于编造来源**——不做，留作决定点（见 `.hong/next.md` 末节「下次」）。

## 本轮改了什么（代码）

`host/profile-ohos/profiles/ohos/node_modules/@ohos/dsh-ontology/lib/auto-capture.js` name 抽取：
右侧必须有边界（标点/空白/句末/明确的子句开头词）+ 最短捕获；句末边界下名字 >4 字不抽（多半是没标点的口语句）。
`test/auto-capture.test.mjs` +1 条**设备原话**回归测试（含「今年28岁」的 fail-closed 断言）：
红 = `actual name="陈景翀回答简短一点"`，绿 = `name=陈景翀 + communication_style=简洁`；本体全包 **142/142**、官方门 **15/15**。
**未部署**：另一条线正在跑夜间 interval 监视（`page-watch.tsv`，21:16–07:16 覆盖停止时刻），部署要重装 App 会打断它；
本改动在设备上表现为「下一次真人说 `我叫X…` 时才可能触发」，等监视结束或下次自然部署窗口再带上去。

## 文件

| 文件 | 内容 |
|---|---|
| `corpus-classified.json` | 172 会话 → 198 条 user-kind 消息分类（157 机器 / 41 真人，含原文与 session id） |
| `extractor-vs-corpus-before-fix.json` | 修前：2 条真人消息出候选，其中一条 name 被吞 |
| `extractor-vs-corpus-after-fix.json` | 修后：同样 2 条，name 正确 |
| `device-facts.txt` | 设备 `ontology.db` 的 facts/meta 原文（sqlite3 输出） |
| `red-green.txt` | 红→绿→官方门的命令与关键输出 |

## 复现

```bash
# 1) 拉设备会话（172 个目录；先 ls 再逐个 file recv）
HDC=/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc
SESS=/data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files/dsh-home/sessions
"$HDC" shell "for d in $SESS/--*--/*/; do echo \$d; done"
# 2) 解压：zstd -d session.v4.jsonl.zstd
# 3) 分类：type=user/message 且 data.source.kind=user；text 以「你是桌面卡片助手」开头 = 机器 advisory
#    结果已存 corpus-classified.json（本文件写入时刻 23:2x）
# 4) 对账：node --input-type=module -e 'import {extractCandidates} from "<repo>/host/.../lib/auto-capture.js"; …'
# 5) 设备事实：node scripts/hong-backup.mjs → sqlite3 <backup>/ontology.db "SELECT status,count(*) FROM fact GROUP BY status"
```

**判据边界**：本审计只回答「抽取器对现有语料的对齐度」，不回答「用户以后会不会说陈述句」；
「157/198 是机器消息」是**采样时刻**的分类，advisory 的节拍会随 App 前台状态变（12-05 06:00→18:00 有 12 小时空档）。
