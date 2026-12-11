# RESULT · 受控「页面切后台 → 采样(turn)停」+ PAGE_LEFT / STALL 活体正控（2026-12-09 00:55–01:53）

> 状态：**完成（3/3 仪器与因果判据全部有真机日志行）**
> 设备 `<serial>` · 会话 `session-cedb3d34`（定时任务 `schedule-4c9f4a3c` · 鸿 · 中台底座）
> 脚本 `run-controlled-probe.sh`（含一次 aborted 的 `keyEvent 3` 尝试）+ `run-background-wait.sh`
> 事前预期 `PREREG.md`；原始日志 `probe-*.log` / `wait-*.log`

## 0. 一句话

**「页面在前台」是 sampling/turn 的必要条件**：把页面切到桌面后 **46 分钟零 turn**（应是 01:30 那拍没有出现），
监视器 41 分钟时记 `STALL`；`aa start` 恢复后 **17 秒**就出现新 turn。监视线至此第一次有**活体正控**
（`PAGE_LEFT` 105s 内记到、`STALL` 41min 记到）——之前 215+ 行全是 `app`、0 事件。

## 1. 判据与实测（PREREG 四条逐条）

| # | 判据 | 预期 | 实测（真机） | 结论 |
|---|---|---|---|---|
| ① | 切后台后监视器 ≤120s 记 `PAGE_LEFT app->launcher` | 应记到 | `2026-12-08T17:04:21.652Z PAGE_LEFT app->launcher lastTurn=3min`（切走 17:02:36Z，**时延 105s**） | **PASS** |
| ② | 后台 40min 内不出现新 turn（基线 `t=1796749224472` = 01:00:24.472+08） | 不应出现 | 后台 17:03:02Z→17:50:33Z，**47.5 分钟 lastTurn 一直是 1796749224472**；01:30 那拍缺席 | **PASS（H1 成立）** |
| ③ | 跨 40min 记 `STALL` | 应记到 | `2026-12-08T17:41:28.671Z STALL since=41min screen=DIM top=launcher` | **PASS** |
| ④ | `aa start` 后 120s 内恢复（新 turn / events 增加） | 应恢复 | `17:50:33Z RESTORE aa start` → `17:50:50Z resume +15s: top=app lastTurn=1796752249030`（**17 秒**出现新 turn；t = 17:50:49.030Z） | **PASS** |

- 恢复后监视器复核：`17:51:39Z DIM app lastTurn=0min`、`17:53:41Z DIM app lastTurn=2min` —— 采样节奏回到前台状态。
- `events.jsonl` 后台期间一直 161 行（turns 停 = 采样停；bucket `2026-12-9T1` 在切后台前已 recorded，符合预期）。
- 设备收尾状态：`top=com.qtepp.harmonygo`、`Current State: DIM`（与实验前一致，App 已回前台）。

## 2. 顺带拿到的两条（真实发现，不是计划内）

### 2.1 `keyEvent 3` 不是 Home —— 仓库里一个真实的仪器 bug

- 受控探针先按**两次** `uitest uiInput keyEvent 3`（`scripts/hong-card-check.mjs:281` 的 home 动作就是这么写的）：
  - 17:00:39Z 第一次 → 只把屏从 `DIM` 唤醒成 `AWAKE`（`ScreenOffTime: Timeout=-1ms`，无锁屏），顶层仍是 `com.qtepp.harmonygo`；
  - 17:02:13Z 第二次 → 仍 `com.qtepp.harmonygo`。`uitest uiInput` 返回 **`No Error`**（注入成功 ≠ 按对了键）。
- 改用**字面量** `uitest uiInput keyEvent Home`（`uitest uiInput` usage：`keyEvent <keyID/Back/Home/Power>`）：
  - `17:02:33Z` → 3s 后顶层 = `"bundleName":"com.ohos.sceneboard"`（桌面）。
- ⇒ `hong-card-check.mjs` 的 `gotoPath`（`Home+左翻3` / `Home+右滑（负一屏）`）**不会先回桌面**，翻页起点不确定。
  这解释了历史上一些「翻 7 页找不到卡 / 假 FAIL」的可能来源（12-05 曾把锁屏当桌面扫）。
  **本轮只报不改**（属卡片线的脚本；且实验中不动设备 UI）。修法一行：`keyEvent 3` → `keyEvent Home`。

### 2.2 我方探针给监视器制造了一段 BLIND（自己造成的，如实记）

- `17:24:42.808Z BLIND top=unknown ...` → `17:27:13.745Z BLIND_END top=launcher`（≈2.5 分钟）。
- 原因：探针 `top_window()` 与监视器**共用** `/data/local/tmp/pw.json`（都 `rm -f` 后 `dumpLayout -p` 再 `cat`），
  并发时互相删文件 → 读到空 → `unknown`。不是设备读失败、也不是页面切走。
- **好处**：无意中把监视器新语义的正控补了一半——读失败记 `BLIND` 而不是 `PAGE_LEFT app->unknown`，行为正确。
- **教训**：多个仪器共用同一临时文件路径 = 造事件；下次探针用独立路径（如 `/data/local/tmp/probe-$$.json`）。

## 3. 对底座（中台）的结论

1. **当前采样驱动器是「表现层绑定」的**：sampling 走 advisory turn 的 pre-step，turn 依赖「页面在前台」。
   ⇒ 「时空连续行为特征」在 App 切后台时**不可能连续**——本轮给出了边界（后台 47.5min、零 turn、41min 进 STALL）。
2. 这条边界不是 bug，是**架构事实**：陈景翀 2026-12-01 的架构里，底座要「常驻底层、主动为运营位做决策」；
   现在的底座只在用户打开 App 时活着。要真「常驻」，得把采样从 advisory turn 挪到后台能力
   （WorkScheduler / agent 心跳 / 独立后台任务），否则「连续行为特征」只能是有洞的。
3. **可复跑**：`bash run-controlled-probe.sh` + `bash run-background-wait.sh`（App 在前台时；总时长≈50min）。

## 4. 给明早巡检的标注（重要）

- `.hong/evidence/page-watch.tsv` 末尾有一行 `# MANUAL-CONTROL-WINDOW ...` 注释（不参与 `grep -cE 'PAGE_LEFT|STALL|BLIND'` 计数）。
- 该文件里 4 条 event 行：**17:04:21 的 PAGE_LEFT、17:41:28 的 STALL、17:24:42–17:27:13 的 BLIND 对**，全部属于
  **人工控制 / 我方探针污染**，不是自然事件。自然段 = 15:55:08Z→17:02:36Z ＋ 17:50:33Z→实验结束。
- **自然样本今晚没有发生，也不该发生**：电源 dump 实测 `Current State: DIM`、`ScreenOffTime: Timeout=-1ms`、
  `Last Screen Off` 距此刻 ≈22.8h（SLEEP 未再发生）⇒ 屏幕不会自动熄，app 一直前台。12-07 那次「后台停」的
  **触发者**仍未找到（不是熄屏），要抓它得靠「有人把 App 切走」或改采集架构。

## 5. 边界

- 未做：deploy / 重打 `dsh-payload.zip` / 改设备设置 / 改仓库代码（`hong-card-check` bug 只报不改）。
- 已做设备动作：两次 `keyEvent 3`、一次 `keyEvent Home`、`aa start` ×1（恢复）。无 force-stop。
- 设备已回前台（`top=com.qtepp.harmonygo`），12h 监视器（pid 29988）继续跑自然段。
