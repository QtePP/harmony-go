import AccessibilityExtensionAbility, { AccessibilityElement, AccessibilityEvent } from '@ohos.application.AccessibilityExtensionAbility'
import { hilog } from '@kit.PerformanceAnalysisKit'
import fs from '@ohos.file.fs'

/**
 * NotifyAccessibility — the only lawful way a third-party app can read the
 * system notification stream on HarmonyOS.
 *
 * Why an accessibility extension: `NOTIFICATION_CONTROLLER` is `system_core`
 * and can never be granted to an app, and the notification subscriber API is
 * reserved for system apps. An accessibility service that the user enables by
 * hand is the documented escape hatch (API 26 exposes
 * `eventType: 'notificationUpdate'`). It is **off by default**: the user has to
 * turn it on under 设置 → 辅助功能 → HarmonyGo.
 *
 * Privacy contract (do not relax without updating docs/OS-INTEGRATION.md §10):
 *   - Everything is written to `<filesDir>/dsh-home/notifications.jsonl` only.
 *     No network, no upload, no prompt injection — the file is not fed to the
 *     model yet; that is the next step and needs its own consent switch.
 *   - The file is created 0600. Only bundleName / contents / description are
 *     recorded; accessibility tree dumps and user keystrokes never are.
 *   - Per-field length is capped so one pathological notification cannot fill
 *     the disk.
 *
 * Failure policy: an accessibility event with no target, a throwing attribute
 * read, or a full disk must never crash the extension — the service dies and
 * the user silently loses the stream. Every path is caught and logged.
 */

const DOMAIN: number = 0x0000
const TAG: string = 'NotifyAccessibility'
const MAX_FIELD: number = 2000
const MAX_CONTENTS: number = 20

/** One line of notifications.jsonl. */
interface NotificationRecord {
  ts: number
  iso: string
  bundleName: string
  contents: string[]
  description: string
}

function clip(value: string): string {
  return value.length > MAX_FIELD ? `${value.substring(0, MAX_FIELD)}…` : value
}

export default class NotifyAccessibility extends AccessibilityExtensionAbility {
  onConnect(): void {
    hilog.info(DOMAIN, TAG, 'connected; recording notificationUpdate events to dsh-home/notifications.jsonl')
  }

  onDisconnect(): void {
    hilog.info(DOMAIN, TAG, 'disconnected')
  }

  onAccessibilityEvent(event: AccessibilityEvent): void {
    if (event.eventType !== 'notificationUpdate') {
      return
    }
    // The callback is synchronous; attribute reads are async. Swallow the
    // promise on purpose — a thrown rejection would be an unhandled rejection
    // in the extension process.
    this.record(event).catch((error: Error) => {
      hilog.warn(DOMAIN, TAG, 'record failed: %{public}s', error.message)
    })
  }

  private async record(event: AccessibilityEvent): Promise<void> {
    const target = event.target
    let bundleName: string = ''
    let contents: string[] = []
    let description: string = ''
    if (target !== undefined) {
      bundleName = await this.readString(target, 'bundleName')
      description = await this.readString(target, 'description')
      const list = await target.attributeValue('contents').catch(() => [] as string[])
      if (Array.isArray(list)) {
        contents = list.slice(0, MAX_CONTENTS).map((item: string) => clip(item))
      }
    }
    const record: NotificationRecord = {
      ts: Date.now(),
      iso: new Date().toISOString(),
      bundleName: clip(bundleName),
      contents: contents,
      description: clip(description)
    }
    this.append(`${JSON.stringify(record)}\n`)
  }

  private async readString(target: AccessibilityElement, key: 'bundleName' | 'description'): Promise<string> {
    try {
      const value = await target.attributeValue(key)
      return typeof value === 'string' ? value : ''
    } catch (error) {
      return ''
    }
  }

  /** Append one JSON line; create the file 0600 on first use. */
  private append(line: string): void {
    const dir = `${this.context.filesDir}/dsh-home`
    const file = `${dir}/notifications.jsonl`
    try {
      if (!fs.accessSync(dir)) {
        fs.mkdirSync(dir)
      }
      // The sandbox creates app-private files 0600 by default; `openSync` takes
      // no perm argument on this API level, so we rely on that and never widen.
      const handle = fs.openSync(file, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.APPEND)
      try {
        fs.writeSync(handle.fd, line)
      } finally {
        fs.closeSync(handle)
      }
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'append failed: %{public}s', (error as Error).message)
    }
  }
}
