/**
 * QuickAskInbox — one-shot hand-off from the intent framework to the composer.
 *
 * The Insight Intent executor runs before (or instead of) the page owning the
 * draft: on a cold start it fires between `onWindowStageCreate` and
 * `onForeground`, and on a warm start it fires after `onNewWant`. A static
 * inbox mirrors the ShareInbox pattern: the executor pushes the sentence, the
 * page registers a listener and receives it whenever it is ready.
 *
 * Contract (docs/OS-INTEGRATION.md §9): the text only **prefills** the input
 * box. It is never sent automatically — the user still reviews and taps send.
 * An empty push is ignored, and delivering consumes the pending value so a
 * page rebuild cannot repeat the prefill.
 *
 * Observability (2026-11-30): the cold loop "tap the desktop card → the app
 * opens the chat page with the card's suggestion prefilled" used to be provable
 * only by a screenshot — the last hop (inbox → page listener → composer) left
 * no trace. `deliver()` now writes one `hilog` line with the *length* only, so
 * `hdc shell hilog | grep QuickAskInbox` plus `Ability opened source=widget`
 * are together the machine proof of the whole chain, without the sentence ever
 * leaving the device or entering the log.
 */

import { hilog } from '@kit.PerformanceAnalysisKit'

export type QuickAskListener = (text: string) => void

const DOMAIN = 0x0000
const TAG = 'QuickAskInbox'

const MAX_TEXT = 2000

export class QuickAskInbox {
  private static pending: string = ''
  private static listener: QuickAskListener | null = null

  /** Register the page listener; a pending sentence is delivered right away. */
  static setListener(listener: QuickAskListener): void {
    QuickAskInbox.listener = listener
    QuickAskInbox.deliver()
  }

  static clearListener(): void {
    QuickAskInbox.listener = null
  }

  /** Push one sentence from the intent executor (trimmed, length-capped). */
  static push(text: string): void {
    if (typeof text !== 'string') {
      return
    }
    const trimmed = text.trim()
    if (trimmed.length === 0) {
      return
    }
    QuickAskInbox.pending = trimmed.length > MAX_TEXT ? trimmed.substring(0, MAX_TEXT) : trimmed
    QuickAskInbox.deliver()
  }

  /** True when something is waiting for the page to mount. */
  static hasPending(): boolean {
    return QuickAskInbox.pending.length > 0
  }

  private static deliver(): void {
    const listener = QuickAskInbox.listener
    if (listener === null || QuickAskInbox.pending.length === 0) {
      return
    }
    const text = QuickAskInbox.pending
    QuickAskInbox.pending = ''
    listener(text)
    // Length only: the sentence itself must not reach the log.
    hilog.info(DOMAIN, TAG, 'delivered to page, len=%{public}d', text.length)
  }
}
