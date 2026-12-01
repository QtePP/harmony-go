# 底座调研 · 「fact 从哪来」证据（2026-12-01 11:07–11:22 +08）

本轮**只调研，没写任何 fact**。结论与命令全在此目录；数字都能复跑。

## 0. 现场读被挡（先说清楚这层，别把备份当现场）

- 设备 `hdc list targets` → `6MFGK26527000022`（平板 MLR-AL00）。
- 设备 **重启后停在密码锁屏**：`uitest dumpLayout` 里有
  `ScreenLockRootComponent`、`screenLock_Text_enterPsd`、`text:"重启后需要输入密码"`、`numKeyBoard`；
  `aa start -b com.qtepp.harmonygo` 返回 `Error Code:10106102 ... The device screen is locked during the
  application launch, unlock screen failed`。**没有密码，不解锁**（不试猜测，红线）。
- 因此 `hdc file recv .../dsh-home/ontology/snapshot.json` → `[Fail]Error opening file: no such file or directory`
  （CE 存储未解锁，**不是文件没了**；11-30 00:08 的备份里同一路径有真文件）。
- 结论：**「今天现场还是 1 条 fact」这件事本轮没验到**；下面查到的是 11-30 00:08 设备备份。
  解锁后第一件事：`node scripts/hong-backup.mjs` 再拉一次。

## 1. 文件索引

| 文件 | 内容 |
|---|---|
| `device-and-backup.txt` | hdc 在线 / 锁屏证据 / file recv 失败原文 / 三份备份目录 |
| `ontology-backup.txt` | 最新设备备份的 SQLite 全量查询 + 三份备份 counts 演化 + sha256 |
| `extraction-coverage.txt` | auto-capture 对真机原话与常见句式的抽取结果（含 0 条命中）+ 单测 4/4 + 23 谓词/9 pinned |
| `write-entry-inventory.txt` | 写入口 file:line 清单 + LIFE.md 声称的 `system-prompt` 提醒 grep 0 命中 |

## 2. 那 1 条 fact（设备产出，`.hong/backup/20261130-000818/`）

```
id=fact_4d2263fcbb78  subject=self  predicate=name  object=陈景翀
status=asserted  pinned=1  source=user  source_kind=user
source_ref=session:b48e6645-1181-4ff1-969f-74f82cae5cc0
observed_at = valid_from = confirmed_at = 2026-11-29T07:44:35.495Z   (= 15:44:35 +08)
```

`confirmed_at == observed_at` 且 `source_kind=user` ⇒ **模型直调 `ontology action=remember` 写下的**，
不是候选确认（候选走 `propose`：`source_kind=model`、`status=proposed`、确认时间晚于观测时间）。

三份备份的 counts 演化（`ontology-backup.txt` §5）：

```
20261129-153135  facts=0 pending=0 version=0   lastCommand=null
20261129-155955  facts=1 pending=0 version=3   lastCommand={"ok":true,"message":"candidate ignored"}
20261130-000818  facts=1 pending=0 version=3   lastCommand=null
```

`version 0→3` = 三次写（`bumpVersion` 在 remember / propose / reject 各 +1）
⇒ **remember(名字) + propose(候选) + reject(用户忽略)**。即：auto-capture 在设备上确实抽到过一条候选，
但被忽略了；它没变成 fact。

## 3. 写入口（代码事实，不是推测）

| 入口 | 位置 | 触发 | 落库状态 |
|---|---|---|---|
| 模型调工具 `ontology` | `host/profile-ohos/profiles/ohos/node_modules/@ohos/dsh-ontology/index.js:554` 注册；`723` remember / `703` propose / `743` correct | 模型自己决定 | asserted（source_kind 由参数定） |
| auto-capture | `index.js:921` `agent/inbox/inserted` 记最后一条真用户文本；`926` `agent/turn-stopping` 抽取 | 每轮**结束时**，只处理**最后一条用户消息** | proposed（`store.js:584`），必须人工确认 |
| 面板确认/忽略/删除 | `entry/src/main/ets/view/OntologyPanel.ets:270/290` 写 `ontology/commands/*.json`；插件 `index.js:330/339` drain → `store.js:622/669` | 用户在 设置→它知道什么 点按 | confirm → asserted；reject → **硬删**（无痕） |
| 导入/迁移 | `store.js:1099 importBundle`；`index.js:902 migrate_profile` | 面板导入 / 模型显式调用 | asserted |

注入侧：`index.js:948` `agent/pre-step` 只注入 **pinned**（23 个谓词里 9 个 pinned）；
非 pinned 只能靠模型主动 `search`。候选（proposed）**不注入、不被 search 返回、不计入 `counts.facts`**。

## 4. auto-capture 的窄（可复现，`extraction-coverage.txt`）

- 覆盖 12/23 谓词、14 条抽取正则；`vocab.js` 的 `synonyms` **没有被 auto-capture 使用**。
- 真机原话「我叫陈景翀，回答简短一点」→ 只抽出 `name`，`communication_style`（pinned）丢了。
- 「换成中文回答我」「以后回答我简洁点，别啰嗦」「我最近在减肥，晚上不吃主食」→ **0 条**。
- 单测 4/4 通过 ⇒ 不是代码坏了，是**面窄**。

## 5. 别把 LIFE.md:66 当现成机制

`.hong/LIFE.md:66` 写「对话中 `system-prompt` order 60 提醒『什么时候该 remember』」。
实际：`grep -rn 'system-prompt' @ohos/dsh-ontology/` = **0 命中**；`grep '什么时候该 remember'` 排除 node_modules = **0 命中**。
真实存在的只有 `entry/src/main/ets/host/NodeHost.ets:609-629` 的 workspace/AGENTS.md **静态段**（工具描述 + 项目规则）。
