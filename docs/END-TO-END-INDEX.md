# END-TO-END-INDEX.md — 端到端闭环的入口（2026-12-04 09:3x）

> **这条线有三份文档，别从头读。按下面的顺序看。**

## 30 秒版本

**HarmonyGo 的端到端链路**：用户一句话 → 路由决策 → 执行 → 场景采集 → 结论回流 → 记忆合并 → 卡片呈现。

**五条断点 B1-B5 全部修完**，其中 4 条有真机行为证据；**B4 只做了写端，读端有就绪方案但没做**。

**全量矩阵 22 项全绿 / 本机 142 测试全过 / e2e 24 项 coverage 83.3% 无 FAIL。**

**唯一剩下的动作**：在 HarmonyGo 里发一条消息（解锁 R8/R9/M1/M2 四项验收）。

**今晚也判断错了 17 次**——详见 `docs/MISTAKES-20261204-NIGHT.md`。
**判断错的地方没有测试守着，所以那份清单比修复总账更该先读。**

---

## 读的顺序

| 顺序 | 文件 | 什么时候读 |
|---|---|---|
| **0** | **`docs/MISTAKES-20261204-NIGHT.md`** | **想知道「今晚哪些判断是错的」时先读这份**——17 次错误，比做对了的更值钱 |
| **1** | `docs/END-TO-END-CHAIN-FIXES.md` §0.0 | **要动手时先读这一节**——它写着「现在等什么、去哪看」，是活的状态 |
| 2 | `docs/END-TO-END-CHAIN-FIXES.md` §1-§5 | 想知道五条断点各自怎么修的、证据是什么 |
| 3 | `docs/END-TO-END-CHAIN-FIXES.md` §4 末尾「B4 读端·实现就绪」 | 要接手做读端（代码骨架已写好，照做即可） |
| 4 | `docs/END-TO-END-CHAIN.md` | 想知道七环的原始审计结论、每个落点的 `file:line` |
| 5 | **`docs/ONTOLOGY-DFS.md`** | **想知道「决策树当 DFS 入口」这套架构的设计与实现**（2026-12-04 陈景翀提出） |
| 6 | `/Users/apple/大肥鱼/brain/prefrontal/next.md` 末尾 `nx310`–`nx372` | 想看逐拍的原始记录与踩坑 |

---

## 另一条线：本体 / 记忆（不在端到端链路里，但同一晚做的）

| 做了什么 | 证据 | 结论 |
|---|---|---|
| **「记忆合并组 · 11」排查** | `dsh-fleet-tree/index.js` 的 `mergeGroups` 计算 | **11 → 0**。10 个是「多值谓词被误当冲突」（`PREDICATES.single === false`），1 个是「已取代没退役」 |
| 判据修正 | 只对 `single: true` 的谓词报待合并；`superseded` 单列「可清理」 | `mergeGroups: 0` / `multiValueGroups: 10` / `supersededLeftovers: 0` |
| 退役一条 | `f-88acd187e511`（`identity.self_name`，已被 `f-7651f341ba62` 取代） | 本体 62 facts / 56 confirmed / 0 proposed |
| 鸿侧是否有同样漏洞 | `dsh-ontology` 视图层无分组逻辑；手机本体 `memoryCount: 2` | **无此问题，不用改** |

**复核命令**：
```bash
cd /Users/apple/大肥鱼 && node -e 'import("./dsh-fleet-tree/index.js").then(m=>{const s=m.buildOverview().value.stats;console.log(s.mergeGroups,s.multiValueGroups,s.supersededLeftovers,s.conflicts)})'
# 期望：0 10 0 0
```

---

## 关键命令（复制即用）

```bash
cd /Users/apple/dshharmony

bash scripts/watch-send.sh --detach      # 起守候：你发一条消息，它自动验完并写证据
bash scripts/watch-send.sh --stop        # 停
tail -5 /tmp/watch-send.log              # 看它活着没（1 分钟一行心跳）

node scripts/e2e-acceptance.mjs          # 端到端验收闸（24 项）
node scripts/real-device-verify.mjs      # 卡片渲染 + 链路（真机）
bash scripts/test.sh all                 # 全量矩阵（22 项）

cd /Users/apple/大肥鱼
node --test scripts/test/*.test.mjs      # 本机 142 个
node scripts/glossary-check.mjs          # 统一口径检查（报冲突 exit 1）
```

---

## 现在等什么（2026-12-04 09:3x）

**在 HarmonyGo（设备 `<serial>`）里发一条消息。**

`quickAsk` 是 prefill-only（`Index.ets`：`Sending stays a user action`），脚本触发不了。
发了之后守候会在 15 秒内自动跑完全套并写 `artifacts/watch-send/<时间戳>/结论.md`。
