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
 */

export type WidgetStatus = 'idle' | 'running' | 'approval'

/** One snapshot; `updatedAt` is epoch ms and rendered as HH:mm. */
export interface WidgetSnapshot {
  status: WidgetStatus
  summary: string
  updatedAt: number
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

  private static ensureDir(context: common.Context): string {
    const dir = WidgetState.dirOf(context)
    if (!fs.accessSync(dir)) {
      fs.mkdirSync(dir)
    }
    return dir
  }

  /** Read the current snapshot; an unreadable file is "idle / placeholder". */
  static read(context: common.Context): WidgetSnapshot {
    const empty: WidgetSnapshot = { status: 'idle', summary: PLACEHOLDER, updatedAt: 0 }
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
      return { status: status, summary: summary, updatedAt: updatedAt }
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
      const snapshot: WidgetSnapshot = {
        status: status,
        summary: nextSummary,
        updatedAt: Date.now()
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

  /** Binding data for one snapshot; keys land in the card's LocalStorage. */
  static bindingData(snapshot: WidgetSnapshot): formBindingData.FormBindingData {
    const updated = snapshot.updatedAt > 0
      ? `更新于 ${WidgetState.clock(snapshot.updatedAt)}`
      : ''
    return formBindingData.createFormBindingData({
      status: snapshot.status,
      statusLabel: widgetStatusLabel(snapshot.status),
      summary: snapshot.summary,
      updatedLabel: updated,
      accent: snapshot.status === 'approval' ? '#D97706' : (snapshot.status === 'running' ? '#2563EB' : '#16A34A')
    })
  }

  /** Data the FormExtensionAbility returns from `onAddForm`. */
  static dataFor(context: common.Context): formBindingData.FormBindingData {
    return WidgetState.bindingData(WidgetState.read(context))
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
    const data = WidgetState.bindingData(snapshot)
    for (const id of ids) {
      try {
        await formProvider.updateForm(id, data)
      } catch (error) {
        // The card may have been removed between the list read and this call.
        WidgetState.unregisterForm(context, id)
      }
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
