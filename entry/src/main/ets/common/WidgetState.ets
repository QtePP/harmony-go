import { common } from '@kit.AbilityKit'
import { formBindingData, formProvider } from '@kit.FormKit'
import { fileIo as fs } from '@kit.CoreFileKit'
import { maskSecrets } from './SecretMask'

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
 * Privacy contract (keep it in sync with docs/OS-INTEGRATION.md §9):
 *   - the summary is capped at 40 characters and passed through `maskSecrets`
 *     before it is written, so a key echoed in an answer never reaches the
 *     desktop;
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
 *     `quickask` = want carried `quickAskText`; `shortcut` = want carried
 *     `shortcutId`; `share` = share-target want (action
 *     `ohos.want.action.sendData` or a uri record); `icon` = everything else —
 *     the launcher icon, a notification tap, and any launch whose want carries
 *     no distinguishing mark. Classification lives in
 *     `EntryAbility.openSource()`; it reads the want only, never guesses.
 * Two metrics are derived, and they are *not* interchangeable:
 *   - card open share = open(widget) / all opens — fully countable, reliable;
 *   - open rate per refresh = open(widget) / push — upper-bound denominator
 *     (real impressions are not available: `onChangeFormVisibility` is
 *     system-app-only per the SDK docs).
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
}

/** One line of `card-metrics.jsonl`; `forms` only exists on push events. */
interface WidgetMetricEvent {
  ts: number
  event: string
  status?: string
  forms?: number
  source?: string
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

const SUMMARY_LIMIT = 40
const SUMMARY_INPUT_LIMIT = 2000
const PLACEHOLDER = '还没有结果，打开 HarmonyGo 问一句'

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
    const empty: WidgetSnapshot = { status: 'idle', summary: PLACEHOLDER, updatedAt: 0, memoryCount: WidgetState.readMemoryCount(context) }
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
      const summary = typeof parsed.summary === 'string' && parsed.summary.length > 0
        ? parsed.summary
        : PLACEHOLDER
      const updatedAt = typeof parsed.updatedAt === 'number' && parsed.updatedAt > 0 ? parsed.updatedAt : 0
      return { status: status, summary: summary, updatedAt: updatedAt, memoryCount: WidgetState.readMemoryCount(context) }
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
  static publish(context: common.Context, status: WidgetStatus, summary?: string): void {
    try {
      WidgetState.ensureDir(context)
      const previous = WidgetState.read(context)
      const nextSummary = summary === undefined
        ? previous.summary
        : (WidgetState.sanitize(summary).length > 0 ? WidgetState.sanitize(summary) : PLACEHOLDER)
      const memoryCount = WidgetState.readMemoryCount(context)
      const snapshot: WidgetSnapshot = {
        status: status,
        summary: nextSummary,
        updatedAt: Date.now(),
        memoryCount: memoryCount
      }
      // Identical content is not a new thing to see: keeping `updatedAt` (and
      // skipping the push) is what makes one row in `card-metrics.jsonl` mean
      // "the card got new content once", not "publish() was called".
      // 2026-11-29 16:27：`memoryCount` 也算内容——用户刚记住一件事时
      // status/summary 可能没变，但卡片上的「记住 N 件事」必须跟着变。
      if (previous.updatedAt > 0 && previous.status === snapshot.status
        && previous.summary === snapshot.summary
        && previous.memoryCount === snapshot.memoryCount) {
        return
      }
      WidgetState.writeAtomic(context, WidgetState.statePath(context), JSON.stringify(snapshot))
      void WidgetState.refresh(context, snapshot)
    } catch (error) {
      // A card is a convenience; losing one update is not worth an error row.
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
   * 读 ontology 的 fact 数（给卡片显示「记住 N 件事」）。
   * 0 条是正常状态（刚出生），不是错误——所以返回 0 而不是抛错。
   */
  static readMemoryCount(context: common.Context): number {
    try {
      const path = `${context.filesDir}/dsh-home/ontology/snapshot.json`
      if (!fs.accessSync(path)) {
        return 0
      }
      const parsed = JSON.parse(fs.readTextSync(path)) as Record<string, Object>
      const counts = parsed.counts as Record<string, Object> | undefined
      if (counts === undefined) {
        return 0
      }
      const facts = counts.facts
      return typeof facts === 'number' && facts > 0 ? facts : 0
    } catch (error) {
      return 0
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
      if (body === '无' || body === '') {
        return ''
      }
      if (WidgetState.isUnavailableLabel(body)) {
        return ''
      }
      return `今天 ${body}`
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
    // 主动猜测：卡片上那个能点的问题（点一下直接进输入框，不是只跳到 App）
    const suggestText = WidgetState.guessQuestion(context, snapshot.memoryCount)
    return formBindingData.createFormBindingData({
      status: snapshot.status,
      statusLabel: widgetStatusLabel(snapshot.status),
      summary: snapshot.summary,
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
