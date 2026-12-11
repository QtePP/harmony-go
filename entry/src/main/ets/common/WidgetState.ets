import { common } from '@kit.AbilityKit'
import { formBindingData, formProvider } from '@kit.FormKit'
import { fileIo as fs } from '@kit.CoreFileKit'
import { maskSecrets } from './SecretMask'
import { calendarCardLabel, cardEmptySummary } from './CardRedact'
import { readScene, sceneSummary, SceneSnapshot } from './SceneCollector'
import { advise, AdviceInput, chooseAdvice, AdviceChoice, MODEL_ADVICE_TTL_MS } from './CardAdvisor'
import { recordChain } from './ChainLog'

/**
 * WidgetState — the one small file the desktop card and the app share.
 *
 * The card is a 2×2 static ArkTS card. It must show three things without
 * opening the app: the latest result summary, the runtime status (idle /
 * running / waiting for approval), and when that snapshot was taken. The
 * card's FormExtensionAbility runs in its own ability context and cannot see
 * the page's in-memory state, so the app writes a tiny JSON snapshot under
 * `dsh-home/widget/state.json` on every status transition, and the extension
 * reads it when a card is added or updated.
 *
 * Privacy contract (keep it in sync with docs/RESTRICTED-VIEW.md):
 *   - the summary is capped at 40 characters and passed through `maskSecrets`
 *     before it is written, so a key echoed in an answer never reaches the
 *     desktop;
 *   - the calendar line is reduced to a derived count (`今天 N 个`) by
 *     `CardRedact.calendarCardLabel`; the event title stays in
 *     `DEVICE-STATE.md` for in-app answers and never reaches the card
 *     (R4: desktop-visible = highest sensitivity);
 *   - the only identity field the card reads is the projected `name` (≤8 chars,
 *     white-listed in `docs/RESTRICTED-VIEW.md` §3), used **only** for the empty
 *     state; it comes from `operator-view.json`, never from `snapshot.json`;
 *   - no message body, tool input/output, file path or session id is stored —
 *     only the sanitized one-line summary;
 *   - the snapshot lives inside the app sandbox like every other local file.
 *
 * Refresh policy: the card is configured with `updateEnabled: false` and
 * `updateDuration: 0`, so the system never refreshes it on a timer. The app
 * pushes once per state transition via `formProvider.updateForm`. (The
 * server-side `requestFormUpdate` some docs mention is not present in this
 * SDK's public `formProvider`; `updateForm` is the documented push API and
 * produces the same `onUpdateForm` on the provider side.)
 *
 * Card metrics (`card-metrics.jsonl`, append-only, one JSON object per line):
 *   - `{"event":"push","status":…,"forms":n}` — the app pushed a snapshot and at
 *     least one form id accepted it. `forms` counts ids, and ids of cards removed
 *     while the app was not running can survive in `forms.json`, so this is an
 *     **upper bound** on "the card was on a desktop", not proof.
 *   - `{"event":"open","source":…}` — the app came to the foreground, one row
 *     per open, mutually exclusive buckets (2026-11-29 split; `other` used to
 *     mix every entry point, which made the share denominator unexplainable):
 *     `widget` = the card's router action carried `params.from = 'widget'`;
 *     `notification` = a notification tap carried `params.from =
 *     'notification'` (tagged by `Notify.publish`'s WantAgent; until
 *     2026-12-02 a tap landed in `icon`, indistinguishable from the icon);
 *     `quickask` = want carried `quickAskText`; `shortcut` = want carried
 *     `shortcutId`; `share` = share-target want (action
 *     `ohos.want.action.sendData` or a uri record); `icon` = everything else —
 *     the launcher icon and any launch whose want carries no distinguishing
 *     mark. Classification lives in `common/LaunchSource.ets`
 *     (`EntryAbility.openSource()` only forwards the want); it reads the want
 *     only, never guesses.
 * Two metrics are derived, and they are *not* interchangeable:
 *   - card open share = open(widget) / all opens — fully countable, reliable;
 *   - open rate per refresh = open(widget) / push — upper-bound denominator
 *     (real impressions are not available: `onChangeFormVisibility` is
 *     system-app-only per the SDK docs).
 * 2026-11-30: the same two ratios are also computed over a **last-7-days**
 * window (product metric is the card's *weekly* open rate; the all-time number
 * mixes weeks of test taps and only grows). Same ledger, same cutoff
 * (`now - 7 * 86400_000`), same wording as `scripts/card-metrics.sh`. A ledger
 * younger than 7 days makes window == all-time — that means "wired, not yet
 * distinguishable by real data", never a PASS.
 * No summary, path or session id goes in; only timestamps, status and counts.
 */

export type WidgetStatus = 'idle' | 'running' | 'approval'

/** One snapshot; `updatedAt` is epoch ms and rendered as HH:mm. */
export interface WidgetSnapshot {
  status: WidgetStatus
  summary: string
  updatedAt: number
  /** 2026-11-29 16:25：ontology 里的 fact 数——让用户在卡片上看见「鸿记得几件事」。 */
  memoryCount: number
  /**
   * 2026-12-04 06:0x（B2）：这个 summary **是谁写的**。
   * `answer` = 对话答案行（Index）；`scene` = 场景摘要（EntryAbility）；`gate` = 本机规则回复。
   *
   * 为什么必须区分：`summary` 是**一个字段**，但有两个写者、两套规则——
   *   Index 写「刚回答的那句话」，EntryAbility 每 5 分钟写「过去一小时场景」。
   * 谁后写谁赢（last-writer-wins）→ **用户刚问完一句话，5 分钟后卡片就把它换成场景了**。
   * 有了 kind 才能定优先级（见 `canOverwrite`）。
   */
  summaryKind: string
  /**
   * 2026-12-04 06:0x（B2）：这个 summary 写入的时刻。
   * 和 `updatedAt` 不同——`updatedAt` 是「快照整体时间」，`summaryAt` 只跟 summary 走，
   * 用于判断「答案还新不新」。
   */
  summaryAt: number
  /**
   * 2026-12-04（陈景翀 05:34「展现用户当前实时状态下的建议」）：
   * 卡片上那句「建议」——由 `CardAdvisor.advise()` 从**当前场景（时间/运动/电量/网络）**
   * + 日程条数 + 剪贴板存在性 + 记忆条数算出来，每次 publish 重算。
   * 存进快照而不是在 bindingData 里临时算：卡片进程读不到行为数据，只有应用侧算得准。
   */
  suggest: string
  /** 2026-12-04：建议来源 `rule`（端侧规则） / `model`（模型生成）。 */
  suggestKind: string
  /** 2026-12-04：建议写入时刻（ms）——模型建议的有效期按它算。 */
  suggestAt: number
}

/** summary 来源。`string` 不是联合类型——ArkTS 会对 `return { kind: 'answer' }` 收窄（今天踩过）。 */
export const SUMMARY_ANSWER = 'answer'
export const SUMMARY_SCENE = 'scene'
export const SUMMARY_GATE = 'gate'

/**
 * 2026-12-04 06:0x（B2）：**`scene` 不许覆盖「还新的 answer」**。
 *
 * 规则：如果已有 summary 是 `answer` 或 `gate`，且是 `ANSWER_PROTECT_MS` 内写的，
 * 那么 `scene` 写入必须让路。
 *
 * 为什么是 10 分钟：场景采集是 5 分钟一条；如果答案 10 分钟内还在，用户大概率还在看。
 * **10 分钟 = 2 个采集周期，足够覆盖「刚问完 → 看结果」的窗口。**
 */
const ANSWER_PROTECT_MS = 10 * 60_000

function canOverwrite(previous: WidgetSnapshot, nextKind: string, now: number, nextSummary: string = ''): boolean {
  if (nextKind !== SUMMARY_SCENE) {
    return true
  }
  // 2026-12-04 06:2x 修：**保护只挡「内容替换」，不挡「同内容的标签纠正」**。
  // 起因：旧文件里场景摘要被打成 `answer`（缺省值 bug），保护规则把它锁住了，改不回来。
  // 判据：请求写入的 summary 和现有字符串**完全一样** → 这不是覆盖，是纠正标签 → 放行。
  if (nextSummary.length > 0 && nextSummary === previous.summary) {
    return true
  }
  const prevKind = String(previous.summaryKind ?? '')
  if (prevKind !== SUMMARY_ANSWER && prevKind !== SUMMARY_GATE) {
    return true
  }
  const prevAt = typeof previous.summaryAt === 'number' && previous.summaryAt > 0 ? previous.summaryAt : previous.updatedAt
  return now - prevAt >= ANSWER_PROTECT_MS
}

/** One line of `card-metrics.jsonl`; `forms` only exists on push events. */
interface WidgetMetricEvent {
  ts: number
  event: string
  status?: string
  forms?: number
  source?: string
}

/** One open-source bucket; diagnostics only. */
export interface WidgetSourceCount {
  source: string
  count: number
}

/** Read-only totals behind the two card metrics; diagnostics only, never written. */
export interface WidgetMetricsSummary {
  rows: number
  opens: number
  opensFromWidget: number
  pushes: number
  sources: WidgetSourceCount[]
  /** Last-7-days window (2026-11-30): same ledger, only `ts >= cutoff`. */
  windowDays: number
  windowCutoff: number
  windowRows: number
  windowOpens: number
  windowOpensFromWidget: number
  windowPushes: number
}

/** Status text shown on the card. */
export function widgetStatusLabel(status: string): string {
  if (status === 'running') {
    return '正在跑'
  }
  if (status === 'approval') {
    return '待确认'
  }
  return '空闲'
}

// 2026-12-03 21:4x：40 → 52。
// 实测：`过去 1 小时：一直待着，电量最低 100%，在 Wi-Fi，在本应用 5 分钟`
// 约 44 字符，40 字上限把它截成 `…在 Wi-…`——**场景摘要被腰斩，反而看不出在干什么**。
// 52 是小卡片的物理上限（再长换行到第 3 行会挤出「更新时间」）。
const SUMMARY_LIMIT = 52
const SUMMARY_INPUT_LIMIT = 2000
const PLACEHOLDER = '还没有结果，打开 HarmonyGo 问一句'
/** Card-metrics "weekly" window — same value and cutoff formula as scripts/card-metrics.sh. */
const METRICS_WINDOW_DAYS = 7
const METRICS_WINDOW_MS = METRICS_WINDOW_DAYS * 86400 * 1000

export class WidgetState {
  /** `<filesDir>/dsh-home/widget` — same tree the rest of the app uses. */
  static dirOf(context: common.Context): string {
    return `${context.filesDir}/dsh-home/widget`
  }

  private static statePath(context: common.Context): string {
    return `${WidgetState.dirOf(context)}/state.json`
  }

  private static formsPath(context: common.Context): string {
    return `${WidgetState.dirOf(context)}/forms.json`
  }

  /** Append-only ledger behind the card open rate. Diagnostics only. */
  private static metricsPath(context: common.Context): string {
    return `${WidgetState.dirOf(context)}/card-metrics.jsonl`
  }

  private static ensureDir(context: common.Context): string {
    const dir = WidgetState.dirOf(context)
    if (!fs.accessSync(dir)) {
      fs.mkdirSync(dir)
    }
    return dir
  }

  /** Read the current snapshot; an unreadable file is "idle / placeholder". */
  static read(context: common.Context): WidgetSnapshot {
    const empty: WidgetSnapshot = {
      status: 'idle',
      summary: PLACEHOLDER,
      updatedAt: 0,
      memoryCount: WidgetState.readMemoryCount(context),
      summaryKind: SUMMARY_SCENE,
      summaryAt: 0,
      suggest: '',
      suggestKind: 'rule',
      suggestAt: 0,
    }
    const path = WidgetState.statePath(context)
    try {
      if (!fs.accessSync(path)) {
        return empty
      }
      const parsed = JSON.parse(fs.readTextSync(path)) as WidgetSnapshot
      if (parsed === null || typeof parsed !== 'object') {
        return empty
      }
      const status: WidgetStatus = parsed.status === 'running' || parsed.status === 'approval'
        ? parsed.status
        : 'idle'
      // 2026-12-03 19:0x：summary 为空时**先用场景摘要**，再退回 placeholder。
      // 场景数据来自 SceneCollector 写的 behavior/scene.json——没场景才说「你好，我在」。
      let summary = typeof parsed.summary === 'string' && parsed.summary.length > 0
        ? parsed.summary
        : ''
      if (summary.length === 0) {
        try {
          const scene = readScene(context)
          summary = sceneSummary(scene)
        } catch {
          summary = ''
        }
      }
      if (summary.length === 0) {
        summary = PLACEHOLDER
      }
      const updatedAt = typeof parsed.updatedAt === 'number' && parsed.updatedAt > 0 ? parsed.updatedAt : 0
      // 2026-12-04 06:0x（B2）：旧文件没有这两个字段 → 缺省按 scene（历史数据都是场景摘要），
      // summaryAt 缺省等于 updatedAt（没有更细的信息，不编）。
      const summaryKind = typeof parsed.summaryKind === 'string' && parsed.summaryKind.length > 0
        ? parsed.summaryKind
        : SUMMARY_SCENE
      const summaryAt = typeof parsed.summaryAt === 'number' && parsed.summaryAt > 0 ? parsed.summaryAt : updatedAt
      return {
        status: status,
        summary: summary,
        updatedAt: updatedAt,
        memoryCount: WidgetState.readMemoryCount(context),
        summaryKind: summaryKind,
        summaryAt: summaryAt,
        suggest: typeof parsed.suggest === 'string' ? parsed.suggest : '',
        suggestKind: parsed.suggestKind === 'model' ? 'model' : 'rule',
        suggestAt: typeof parsed.suggestAt === 'number' && parsed.suggestAt > 0 ? parsed.suggestAt : 0,
      }
    } catch (error) {
      return empty
    }
  }

  /**
   * Turn model output into the 40-character, secret-free line the card shows.
   * Markdown markers and code fences are stripped: the card renders plain
   * text, so a fence would otherwise eat most of the budget.
   */
  static sanitize(text: string): string {
    if (typeof text !== 'string' || text.trim().length === 0) {
      return ''
    }
    const input = text.length > SUMMARY_INPUT_LIMIT ? text.substring(0, SUMMARY_INPUT_LIMIT) : text
    let out = maskSecrets(input)
    out = out.replace(/```[\s\S]*?```/g, ' [代码] ')
    out = out.replace(/`([^`]*)`/g, '$1')
    out = out.replace(/[#>*_~[\]()]/g, ' ')
    out = out.replace(/\s+/g, ' ').trim()
    if (out.length > SUMMARY_LIMIT) {
      out = `${out.substring(0, SUMMARY_LIMIT - 1)}…`
    }
    return out
  }

  /**
   * Write a new snapshot and push it to every card that has been added.
   *
   * `summary` is optional: a status transition (running/approval) keeps the
   * previous answer visible, while a finished turn passes the new one.
   * Everything is best-effort — a widget failure must never break a turn.
   */
  /**
   * @param kind summary 来源：`answer` / `scene` / `gate`。**不传 = 自动判定**：
   *   ① 显式传了 summary → `answer`（调用方给了新内容，默认是回答）
   *   ② 没传 summary（= 重发当前内容，如首帧/状态变化）→ **保留 `previous.summaryKind`**
   * 2026-12-04 06:1x 修：原来 kind 缺省写死 `answer`，结果 `Index` 的首帧
   * （重发 `read()` 出来的**场景摘要**）把 kind 标成了 `answer` ——
   * **标签不能靠缺省值给，否则「内容是谁写的」和「标签说谁写的」会对不上。**
   */
  static publish(context: common.Context, status: WidgetStatus, summary?: string, kind: string = ''): void {
    try {
      WidgetState.ensureDir(context)
      const previous = WidgetState.read(context)
      // 2026-12-03 20:0x 修：`summary` 是**空字符串**时不该退回 PLACEHOLDER——
      // 那会把场景摘要覆盖掉（实测日志：next="你好，我在" prev="晚上 · 待着"）。
      // 空字符串的语义是「这次没有新内容」，不是「重置为占位」：
      //   - `undefined` → 保留 previous（调用方没给）
      //   - `''`        → 保留 previous（调用方给了空，等于没给）
      //   - 非空        → sanitize 后用它；sanitize 后仍空（如纯符号）才退回 PLACEHOLDER
      let nextSummary: string
      if (summary === undefined || summary === null) {
        nextSummary = previous.summary
      } else {
        const cleaned = WidgetState.sanitize(summary)
        if (cleaned.length > 0) {
          nextSummary = cleaned
        } else if (summary.trim().length === 0) {
          // 空/纯空白：保留旧内容（不覆盖）
          nextSummary = previous.summary
        } else {
          // 有内容但被 sanitize 清空了（如全是符号）：退回占位
          nextSummary = PLACEHOLDER
        }
      }
      const memoryCount = WidgetState.readMemoryCount(context)
      const nowMs = Date.now()
      // 2026-12-04：每次 publish 都按**当前实时状态**重算建议（前台 5 分钟/后台 2 小时各一拍）。
      // 然后和「上一条模型建议」仲裁：running/approval 用规则，模型句未过期就保留模型句。
      const ruleSuggest = WidgetState.adviseNow(context, status, memoryCount)
      const adviceChoice: AdviceChoice = chooseAdvice(
        ruleSuggest,
        previous.suggestKind,
        previous.suggest,
        previous.suggestAt,
        nowMs,
        status,
      )
      // 2026-12-04 06:0x（B2）：**优先级仲裁**——`scene` 不许覆盖「还新的 answer」。
      // 之前双写者 last-writer-wins：用户刚问完一句话，5 分钟后的场景采集会把答案顶掉。
      // 2026-12-04 06:1x：kind 不传时**按内容来源推断**，不再盲目标 answer。
      //   显式 summary（有内容）→ answer；没 summary（重发旧内容）→ 保留 previous.summaryKind。
      const requestedKind = kind.length > 0
        ? kind
        : (typeof summary === 'string' && summary.trim().length > 0
          ? SUMMARY_ANSWER
          : (previous.summaryKind.length > 0 ? previous.summaryKind : SUMMARY_SCENE))
      const effectiveKind = canOverwrite(previous, requestedKind, nowMs, nextSummary)
        ? requestedKind
        : (previous.summaryKind.length > 0 ? previous.summaryKind : SUMMARY_SCENE)
      const serverTookSummary = effectiveKind !== requestedKind
      const finalSummary = serverTookSummary ? previous.summary : nextSummary
      const finalSummaryAt = serverTookSummary
        ? (typeof previous.summaryAt === 'number' && previous.summaryAt > 0 ? previous.summaryAt : previous.updatedAt)
        : nowMs
      if (serverTookSummary) {
        console.info(`[WidgetState.publish] scene 让路：保留 ${effectiveKind} 的 summary（${Math.round((nowMs - finalSummaryAt) / 1000)}s 前写的）`)
      }
      const snapshot: WidgetSnapshot = {
        status: status,
        summary: finalSummary,
        updatedAt: nowMs,
        memoryCount: memoryCount,
        summaryKind: effectiveKind,
        summaryAt: finalSummaryAt,
        suggest: adviceChoice.text,
        suggestKind: adviceChoice.kind,
        suggestAt: adviceChoice.kind === 'model' ? previous.suggestAt : nowMs
      }
      // Identical content is not a new thing to see: keeping `updatedAt` (and
      // skipping the push) is what makes one row in `card-metrics.jsonl` mean
      // "the card got new content once", not "publish() was called".
      // 2026-11-29 16:27：`memoryCount` 也算内容——用户刚记住一件事时
      // status/summary 可能没变，但卡片上的「记住 N 件事」必须跟着变。
      // 2026-12-03 19:4x：定位「场景摘要生成了但 state.json 没变」。
      // 三处不符（日志说生成 / state 说没变 / 卡片说旧）→ 在中间层入口打值。
      console.info(`[WidgetState.publish] next=${JSON.stringify(nextSummary)} prev=${JSON.stringify(previous.summary)} sanitize=${JSON.stringify(WidgetState.sanitize(summary ?? ''))}`)
      if (previous.updatedAt > 0 && previous.status === snapshot.status
        && previous.summary === snapshot.summary
        && previous.memoryCount === snapshot.memoryCount
        && previous.summaryKind === snapshot.summaryKind
        && previous.suggest === snapshot.suggest
        && previous.suggestKind === snapshot.suggestKind) {
        console.info(`[WidgetState.publish] 跳过写入（内容相同）`)
        return
      }
      WidgetState.writeAtomic(context, WidgetState.statePath(context), JSON.stringify(snapshot))
      // B1（2026-12-04 05:3x）：**环 7 卡片推送进链路**。
      // 记录点放在 refresh **之后**——只有 refresh 返回才算「真的推了」；
      // refresh 内部拿不到卡片实例时会早返回（ids.length===0），那时候记「pushed」是假绿。
      void WidgetState.refresh(context, snapshot)
      recordChain(context, 'widget-pushed', `${status}:${nextSummary.slice(0, 60)}`)
    } catch (error) {
      // A card is a convenience; losing one update is not worth an error row.
    }
  }

  /**
   * 写入一条**模型生成**的建议并推送（2026-12-04 陈景翀「每 N 分钟调一次模型来写建议」）。
   *
   * 只改 `suggest` 三件套，不动 summary/status——模型建议不许顶掉答案行。
   * 同一句不重复写（避免每 30 分钟刷一次 push 记录）。
   */
  static publishModelSuggest(context: common.Context, text: string): void {
    try {
      const clean = text.trim()
      if (clean.length === 0) {
        return
      }
      const previous = WidgetState.read(context)
      if (previous.suggestKind === 'model' && previous.suggest === clean) {
        return
      }
      const nowMs = Date.now()
      const snapshot: WidgetSnapshot = {
        status: previous.status,
        summary: previous.summary,
        updatedAt: nowMs,
        memoryCount: previous.memoryCount,
        summaryKind: previous.summaryKind,
        summaryAt: previous.summaryAt,
        suggest: clean,
        suggestKind: 'model',
        suggestAt: nowMs,
      }
      WidgetState.writeAtomic(context, WidgetState.statePath(context), JSON.stringify(snapshot))
      void WidgetState.refresh(context, snapshot)
      recordChain(context, 'widget-pushed', `model-advice:${clean.slice(0, 40)}`)
    } catch (error) {
      // 建议生成失败不影响任何主流程。
    }
  }

  /** Re-push the current snapshot without writing a new one (form added). */
  static publishCurrent(context: common.Context): void {
    try {
      void WidgetState.refresh(context, WidgetState.read(context))
    } catch (error) {
      // Same policy as publish().
    }
  }

  /**
   * 读受限视图投影里的 fact 数（给卡片显示「记住 N 件事」）。
   *
   * 2026-12-01（受限视图 v0 · 读取端）：这里原来读全量 `snapshot.json` 的 `counts.facts`——
   * 那个文件里有 `facts`(≤400) / `pinned` / `pending`，卡片进程能读到整个画像，而卡片是
   * 桌面/负一屏（旁人可见）。现在只读投影 `<dsh-home>/ontology/operator-view.json` 的扁平
   * `memoryCount`：由 `lib/view.js` 的 `operatorView()` 产出、`index.js writeSnapshot()` 写入，
   * 白名单在代码里不可配置（见 `docs/RESTRICTED-VIEW.md` §6）。
   *
   * 失败关闭：文件不存在 / 形状不对 / 解析失败 → 0（刚出生），**不回落到 `snapshot.json`**——
   * 回落等于把边界重新打开一次。0 条是正常状态，不是错误，所以返回 0 而不是抛错。
   */
  static readMemoryCount(context: common.Context): number {
    try {
      const path = `${context.filesDir}/dsh-home/ontology/operator-view.json`
      if (!fs.accessSync(path)) {
        return 0
      }
      const parsed = JSON.parse(fs.readTextSync(path)) as Record<string, Object>
      const count = parsed.memoryCount
      return typeof count === 'number' && count > 0 ? count : 0
    } catch (error) {
      return 0
    }
  }

  /**
   * 读受限视图投影里的 display name（槽位 2：卡片空态称呼用户）。
   *
   * 只读 `operator-view.json` 的扁平 `name`（`docs/RESTRICTED-VIEW.md` §3 白名单，
   * 投影端已截 ≤8 字）；文案拼接与二次限长在 `CardRedact.cardEmptySummary` 里做，
   * 这里只负责「把字段读出来，读不到就是空」。失败关闭、不回落 `snapshot.json`。
   */
  static readOperatorName(context: common.Context): string {
    try {
      const path = `${context.filesDir}/dsh-home/ontology/operator-view.json`
      if (!fs.accessSync(path)) {
        return ''
      }
      const parsed = JSON.parse(fs.readTextSync(path)) as Record<string, Object>
      const name = parsed.name
      return typeof name === 'string' ? name : ''
    } catch (error) {
      return ''
    }
  }

  /**
   * DEVICE-STATE.md 里「今天的日程」这一行是不是「读不到」的第三态。
   *
   * 前缀判断只在这一处：第三态的文案以后还会变（`（未授权，读不到）` 是 2026-11-30 的写法，
   * 更早是 `（读不到，可能没给日历权限）`），散在各调用点写死前缀时必有一处漏改——
   * 本次就是 `readTodayEventsLabel` 改了、`guessQuestion` 没改。
   */
  static isUnavailableLabel(body: string): boolean {
    return body.startsWith('（未授权') || body.startsWith('（读不到')
  }

  /**
   * 读 DEVICE-STATE.md 里的「今天的日程」那一行（同步，给卡片用）。
   * 文件由 NodeHost 启动时写（异步读 cal），这里只做字符串提取——不在卡片里做异步。
   *
   * 2026-12-01（相邻缺口 ①·隐私）：卡片只拿**派生计数**，不拿标题。桌面/负一屏旁人可见，
   * 日程标题（「去医院复查」）不需要任何权限就能被看到；原文保留在 DEVICE-STATE.md 里
   * 给 App 内回答用，这里只在**读取点**裁剪。见 `CardRedact.calendarCardLabel` +
   * `docs/RESTRICTED-VIEW.md` R4。形状不认识时返回空串（失败关闭），不回显原文。
   */
  static readTodayEventsLabel(context: common.Context): string {
    try {
      const path = `${context.filesDir}/workspace/DEVICE-STATE.md`
      if (!fs.accessSync(path)) {
        return ''
      }
      const text = fs.readTextSync(path)
      const line = text.split('\n').find((l: string) => l.startsWith('- 今天的日程：'))
      if (line === undefined) {
        return ''
      }
      const body = line.substring('- 今天的日程：'.length).trim()
      return calendarCardLabel(body)
    } catch (error) {
      return ''
    }
  }

  /**
   * 今天的日程条数（给建议引擎用）：`-1` = 未授权/读不到，`0` = 明确没有，`>0` = 条数。
   * 和 `readTodayEventsLabel` 读同一行，但这里要的是数字。
   */
  static readCalendarCount(context: common.Context): number {
    try {
      const path = `${context.filesDir}/workspace/DEVICE-STATE.md`
      if (!fs.accessSync(path)) {
        return -1
      }
      const text = fs.readTextSync(path)
      const line = text.split('\n').find((l: string) => l.startsWith('- 今天的日程：'))
      if (line === undefined) {
        return -1
      }
      const body = line.substring('- 今天的日程：'.length).trim()
      if (body === '无') {
        return 0
      }
      if (WidgetState.isUnavailableLabel(body)) {
        return -1
      }
      const match = /^(\d+)\s*个/.exec(body)
      return match === null ? -1 : Number(match[1])
    } catch (error) {
      return -1
    }
  }

  /** 剪贴板里有没有**可读且非空**的内容（读失败不算有）。 */
  static readClipboardPresent(context: common.Context): boolean {
    try {
      const path = `${context.filesDir}/workspace/DEVICE-STATE.md`
      if (!fs.accessSync(path)) {
        return false
      }
      const text = fs.readTextSync(path)
      const line = text.split('\n').find((l: string) => l.startsWith('- 剪贴板：'))
      if (line === undefined) {
        return false
      }
      const body = line.substring('- 剪贴板：'.length).trim()
      return body.length > 0 && body !== '（空）' && body !== '（读取失败）'
    } catch (error) {
      return false
    }
  }

  /**
   * 组装建议输入（规则引擎与模型 prompt 共用同一份状态，避免两边口径不同）。
   *
   * 这是「自动推理生成」的落点：每次 `publish`（状态变化 / 前台 5 分钟 / 后台 2 小时）
   * 都按**此刻**的场景重算，建议变了就推送（去重里含 `suggest`）。
   */
  static adviceInput(context: common.Context, status: WidgetStatus, memoryCount: number): AdviceInput {
    try {
      const scene: SceneSnapshot | null = readScene(context)
      const now = new Date()
      const hour = scene !== null ? scene.time.hour : now.getHours()
      const minute = scene !== null ? scene.time.minute : now.getMinutes()
      const dayOfWeek = scene !== null ? scene.time.dayOfWeek : now.getDay()
      const input: AdviceInput = {
        hour: hour,
        minute: minute,
        dayOfWeek: dayOfWeek,
        motion: scene !== null ? scene.motion.state : 'unknown',
        batteryLevel: scene !== null ? scene.battery.level : -1,
        charging: scene !== null ? scene.battery.charging : false,
        online: scene !== null ? scene.network.online : false,
        networkType: scene !== null ? scene.network.type : 'unknown',
        calendarCount: WidgetState.readCalendarCount(context),
        clipboardPresent: WidgetState.readClipboardPresent(context),
        memoryCount: memoryCount,
        status: status,
      }
      return input
    } catch (error) {
      const now = new Date()
      return {
        hour: now.getHours(),
        minute: now.getMinutes(),
        dayOfWeek: now.getDay(),
        motion: 'unknown',
        batteryLevel: -1,
        charging: false,
        online: false,
        networkType: 'unknown',
        calendarCount: -1,
        clipboardPresent: false,
        memoryCount: memoryCount,
        status: status,
      }
    }
  }

  /** 规则建议（`adviceInput` + `advise`）。 */
  static adviseNow(context: common.Context, status: WidgetStatus, memoryCount: number): string {
    try {
      return advise(WidgetState.adviceInput(context, status, memoryCount))
    } catch (error) {
      return ''
    }
  }

  /**
   * 猜用户接下来会问什么（2026-11-29 陈景翀：「FormKit 卡片要主动猜测我要发什么 给出一个可能的选项」）。
   *
   * 只用端侧拿得到的三样东西：今天的日程、剪贴板、鸿记住的条数。
   * 优先级按「用户此刻最可能想做的事」排，不是按数据新旧：
   *   1. 有日程 → 用户大概率想看安排（最有时效性）
   *   2. 剪贴板有内容 → 大概率想处理它（刚复制的东西就是意图）
   *   3. 什么都没发生 → 问它是谁/能干什么（新用户最常见）
   *
   * 返回空串表示不猜——卡片就不会显示按钮，而不是显示一个瞎猜的。
   */
  static guessQuestion(context: common.Context, memoryCount: number): string {
    try {
      const path = `${context.filesDir}/workspace/DEVICE-STATE.md`
      if (fs.accessSync(path)) {
        const text = fs.readTextSync(path)
        const eventLine = text.split('\n').find((l: string) => l.startsWith('- 今天的日程：'))
        if (eventLine !== undefined) {
          const body = eventLine.substring('- 今天的日程：'.length).trim()
          if (body !== '无' && body.length > 0 && !WidgetState.isUnavailableLabel(body)) {
            return '今天剩下的安排是什么？'
          }
        }
        const clipLine = text.split('\n').find((l: string) => l.startsWith('- 剪贴板：'))
        if (clipLine !== undefined) {
          const body = clipLine.substring('- 剪贴板：'.length).trim()
          if (body !== '（空）' && body.length > 0) {
            return '帮我看看剪贴板里这段'
          }
        }
      }
      if (memoryCount > 0) {
        return '你记得我什么？'
      }
      return '你能做什么？'
    } catch (error) {
      return ''
    }
  }

  /** Binding data for one snapshot; keys land in the card's LocalStorage. */
  static bindingData(snapshot: WidgetSnapshot, context: common.Context): formBindingData.FormBindingData {
    // 2026-11-29 16:22：`updatedAt` 只在**内容变化**时更新（同内容推送会被 publish 去重），
    // 所以「更新于」会被误读成「卡片坏了」。改文案说清它是什么。
    const updated = snapshot.updatedAt > 0
      ? `内容更新于 ${WidgetState.clock(snapshot.updatedAt)}`
      : ''
    // 「鸿记得 N 件事」——0 条时说「还没记住」，不显示 0（0 不是成绩，是刚出生）。
    const memoryLabel = snapshot.memoryCount > 0 ? `记住 ${snapshot.memoryCount} 件事` : '还没记住什么'
    // 「今天 N 个日程」——端侧独有：卡片上直接看到今天要做什么
    const calendarLabel = WidgetState.readTodayEventsLabel(context)
    // 建议：优先用快照里「按当前状态算出来」的那条（2026-12-04）；
    // 老快照没有这个字段时才退回固定规则链（guessQuestion）。
    const suggestText = snapshot.suggest.length > 0
      ? snapshot.suggest
      : WidgetState.guessQuestion(context, snapshot.memoryCount)
    // 受限视图 v0 · 槽位 2（2026-12-02）：空态文案称呼用户（「陈景翀，还没有结果」）。
    // name 只来自投影 `<dsh-home>/ontology/operator-view.json` 的白名单字段；
    // 有真实结果时 summary 原样用，空态才拼名字（见 CardRedact.cardEmptySummary）。
    const summary = snapshot.summary === PLACEHOLDER
      ? cardEmptySummary(WidgetState.readOperatorName(context), PLACEHOLDER)
      : snapshot.summary
    return formBindingData.createFormBindingData({
      status: snapshot.status,
      statusLabel: widgetStatusLabel(snapshot.status),
      summary: summary,
      memoryLabel: memoryLabel,
      calendarLabel: calendarLabel,
      suggestText: suggestText,
      updatedLabel: updated,
      accent: snapshot.status === 'approval' ? '#D97706' : (snapshot.status === 'running' ? '#2563EB' : '#16A34A')
    })
  }

  /** Data the FormExtensionAbility returns from `onAddForm`. */
  static dataFor(context: common.Context): formBindingData.FormBindingData {
    return WidgetState.bindingData(WidgetState.read(context), context)
  }

  /** Remember a form id so later app-side transitions can update that card. */
  static registerForm(context: common.Context, formId: string): void {
    try {
      if (formId.length === 0) {
        return
      }
      WidgetState.ensureDir(context)
      const ids = WidgetState.formIds(context)
      if (ids.indexOf(formId) < 0) {
        ids.push(formId)
        WidgetState.writeAtomic(context, WidgetState.formsPath(context), JSON.stringify(ids))
      }
    } catch (error) {
      // Losing the id only delays the next update; onUpdateForm still works.
    }
  }

  /** Drop a removed card so updates stop targeting a dead form. */
  static unregisterForm(context: common.Context, formId: string): void {
    try {
      const ids = WidgetState.formIds(context)
      const kept = ids.filter((id: string) => id !== formId)
      if (kept.length !== ids.length) {
        WidgetState.writeAtomic(context, WidgetState.formsPath(context), JSON.stringify(kept))
      }
    } catch (error) {
      // Best effort.
    }
  }

  private static formIds(context: common.Context): string[] {
    const path = WidgetState.formsPath(context)
    try {
      if (!fs.accessSync(path)) {
        return []
      }
      const parsed = JSON.parse(fs.readTextSync(path)) as string[]
      if (!Array.isArray(parsed)) {
        return []
      }
      const ids: string[] = []
      for (const id of parsed) {
        if (typeof id === 'string' && id.length > 0 && ids.indexOf(id) < 0) {
          ids.push(id)
        }
      }
      return ids
    } catch (error) {
      return []
    }
  }

  private static async refresh(context: common.Context, snapshot: WidgetSnapshot): Promise<void> {
    const ids = WidgetState.formIds(context)
    if (ids.length === 0) {
      return
    }
    const data = WidgetState.bindingData(snapshot, context)
    let delivered = 0
    for (const id of ids) {
      try {
        await formProvider.updateForm(id, data)
        delivered++
      } catch (error) {
        // The card may have been removed between the list read and this call.
        WidgetState.unregisterForm(context, id)
      }
    }
    if (delivered > 0) {
      WidgetState.recordPush(context, snapshot.status, delivered)
    }
  }

  /**
   * One delivery reached `forms` cards that are on a desktop.
   *
   * This is the best available stand-in for "the user could see the card":
   * `onChangeFormVisibility` is documented as system-app-only (`formVisibleNotify
   * = true`), so a third-party provider never learns about real exposure. Pushes
   * counted here are an upper-bound proxy, not the truth — the metric is named
   * accordingly (open rate *per refresh*, not per impression).
   */
  static recordPush(context: common.Context, status: WidgetStatus, forms: number): void {
    WidgetState.appendMetric(context, {
      ts: Date.now(),
      event: 'push',
      status: status,
      forms: forms
    })
  }

  /**
   * The app was opened; `source` is one of the mutually exclusive buckets
   * documented at the top of this file (`widget` is the card's origin stamp —
   * that split is what makes the card open share countable without any
   * impression event; the rest say which *other* door was used).
   */
  static recordOpen(context: common.Context, source: string): void {
    WidgetState.appendMetric(context, { ts: Date.now(), event: 'open', source: source })
  }

  /**
   * Read-only totals behind the two card metrics. Nothing here writes.
   *
   * `scripts/card-metrics.sh` computes the same two ratios from the same
   * ledger; if the diagnostics page and the script disagree, one of them
   * drifted — the user must never see two truths.
   */
  static metricsSummary(context: common.Context): WidgetMetricsSummary {
    const cutoff = Date.now() - METRICS_WINDOW_MS
    const out: WidgetMetricsSummary = {
      rows: 0,
      opens: 0,
      opensFromWidget: 0,
      pushes: 0,
      sources: [],
      windowDays: METRICS_WINDOW_DAYS,
      windowCutoff: cutoff,
      windowRows: 0,
      windowOpens: 0,
      windowOpensFromWidget: 0,
      windowPushes: 0
    }
    let text = ''
    try {
      if (!fs.accessSync(WidgetState.metricsPath(context))) {
        return out
      }
      text = fs.readTextSync(WidgetState.metricsPath(context))
    } catch (error) {
      return out
    }
    const counts = new Map<string, number>()
    for (const line of text.split('\n')) {
      const trimmed = line.trim()
      if (trimmed.length === 0) {
        continue
      }
      let parsed: WidgetMetricEvent | null = null
      try {
        parsed = JSON.parse(trimmed) as WidgetMetricEvent
      } catch (error) {
        continue // a half-written line being appended is not an event
      }
      if (parsed === null) {
        continue
      }
      out.rows++
      // 近 7 天：同一行只判一次 ts，全量与窗口由同一判据派生（和脚本逐行同口径）。
      const inWindow = parsed.ts >= cutoff
      if (inWindow) {
        out.windowRows++
      }
      if (parsed.event === 'push') {
        out.pushes++
        if (inWindow) {
          out.windowPushes++
        }
      } else if (parsed.event === 'open') {
        out.opens++
        if (inWindow) {
          out.windowOpens++
        }
        const source = typeof parsed.source === 'string' && parsed.source.length > 0 ? parsed.source : 'unknown'
        if (source === 'widget') {
          out.opensFromWidget++
          if (inWindow) {
            out.windowOpensFromWidget++
          }
        }
        counts.set(source, (counts.get(source) ?? 0) + 1)
      }
    }
    counts.forEach((count: number, source: string) => {
      out.sources.push({ source: source, count: count })
    })
    // Same order as the script: count desc, then name asc.
    out.sources.sort((a: WidgetSourceCount, b: WidgetSourceCount) =>
      a.count !== b.count ? b.count - a.count : (a.source < b.source ? -1 : 1))
    return out
  }

  /**
   * The lines `bash scripts/card-metrics.sh <serial>` prints, word for word,
   * so 设置 → 诊断 and the CLI can be reconciled line by line.
   */
  static metricsLines(context: common.Context): string[] {
    const summary = WidgetState.metricsSummary(context)
    const pad = (n: number): string => String(n).padStart(3, ' ')
    const bySource = summary.sources.length === 0
      ? '（无）'
      : summary.sources.map((it: WidgetSourceCount) => `${it.source} ${it.count}`).join(' / ')
    return [
      `台账行数 ${summary.rows}`,
      `  全部 App 打开          ${pad(summary.opens)}   其中从卡片 ${summary.opensFromWidget}，非卡片 ${summary.opens - summary.opensFromWidget}`,
      `  按来源： ${bySource}`,
      `  内容变化送达桌卡次数  ${pad(summary.pushes)}   ← 分母是上界：真曝光拿不到`,
      `  1) 卡片打开占比        ${WidgetState.percentLabel(summary.opensFromWidget, summary.opens).padStart(6)}   （可信，用这个汇报）`,
      `  2) 每次刷新打开率      ${WidgetState.percentLabel(summary.opensFromWidget, summary.pushes).padStart(6)}   （只作趋势参考，别拿它判卡片有效性）`,
      // 近 7 天窗口（2026-11-30）：产品指标是「卡片周打开率」。同一台账、同一阈值
      // (`now - 7 * 86400_000`)、与 scripts/card-metrics.sh 逐字同文案；台账不足 7 天时
      // 两数必然等于全量——那是「口径已接、窗口未被真数据区分」，不是 PASS。
      `  3) 近7天卡片打开占比    ${WidgetState.percentLabel(summary.windowOpensFromWidget, summary.windowOpens).padStart(6)}   （窗口打开 ${summary.windowOpens}/${summary.opens}，排除 ${summary.opens - summary.windowOpens}）`,
      `  4) 近7天每次刷新打开率  ${WidgetState.percentLabel(summary.windowOpensFromWidget, summary.windowPushes).padStart(6)}   （窗口推送 ${summary.windowPushes}/${summary.pushes}，排除 ${summary.pushes - summary.windowPushes}）`
    ]
  }

  /** `f"{num/den:.0%}"` equivalent for the diagnostics text. */
  private static percentLabel(num: number, den: number): string {
    if (den === 0) {
      return 'n/a'
    }
    return `${Math.round((num * 100) / den)}%`
  }

  /** One line per event; best effort, a lost line must never break a push. */
  private static appendMetric(context: common.Context, event: WidgetMetricEvent): void {
    try {
      WidgetState.ensureDir(context)
      const file = fs.openSync(WidgetState.metricsPath(context),
        fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.APPEND)
      try {
        fs.writeSync(file.fd, `${JSON.stringify(event)}\n`)
      } finally {
        fs.closeSync(file)
      }
    } catch (error) {
      // Metrics are diagnostics; never surface them to the turn.
    }
  }

  private static clock(at: number): string {
    const date = new Date(at)
    const hours = date.getHours()
    const minutes = date.getMinutes()
    return `${hours < 10 ? '0' : ''}${hours}:${minutes < 10 ? '0' : ''}${minutes}`
  }

  private static writeAtomic(context: common.Context, path: string, text: string): void {
    const tmp = `${path}.tmp`
    const file = fs.openSync(tmp, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC)
    try {
      fs.writeSync(file.fd, text)
    } finally {
      fs.closeSync(file)
    }
    fs.renameSync(tmp, path)
  }
}
