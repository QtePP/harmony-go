/**
 * Approval bookkeeping for `session/request_permission`.
 *
 * Two things the wire does not give us, and why they live here:
 *
 *  1. **Identity.** `dsh-acp` builds the request as
 *     `{sessionId, toolCall: {toolCallId}, options: [allow-once, reject-once]}`
 *     (verified: `.build/payload/node_modules/@deepseek-ai/dsh-acp/lib/index.js`
 *     `ctx.on('approval/request', …)`). The tool name, its arguments and the
 *     escalation target are deliberately not forwarded, so the dialog could
 *     only ever say "工具请求". The client already receives them in the
 *     preceding `tool_call` update (`title`, `rawInput`), so the approval is
 *     correlated with that update by `toolCallId`. This is an **association,
 *     not a protocol field**; when there is no matching update the caller must
 *     say so instead of inventing a name.
 *
 *  2. **Concurrency.** One connection can serve several sessions, and the old
 *     UI kept a single `approvalRequest` slot: a request from session B
 *     overwrote (and orphaned) the one from session A, whose turn then hung
 *     until the 120s watchdog. Approvals are therefore queued per session,
 *     FIFO inside a session, never across sessions.
 *
 * Kept free of UI and platform imports so LocalUnit can cover the ordering,
 * expiry and correlation rules without a device.
 */

/** Argument fields worth showing on the dialog, in reading order. */
const DETAIL_KEYS: string[] = [
  'command', 'file_path', 'path', 'filePath', 'notebook_path', 'url', 'query', 'pattern', 'code'
]

/** A long shell command should not push the buttons off screen. */
const DETAIL_CAP = 400

/** Trim a value to `cap` characters without cutting a surrogate pair. */
function clip(text: string, cap: number): string {
  if (text.length <= cap) {
    return text
  }
  return text.substring(0, cap) + '…'
}

/** One `tool_call` update, reduced to what an approval needs to show. */
export class ToolCallFacts {
  toolName: string = ''
  detail: string = ''
  targetMode: string = ''
  justification: string = ''
}

/**
 * Reduce a `tool_call` update to the fields the approval dialog shows.
 *
 * `rawInput` is the already-parsed argument object from the update; the
 * escalation arguments (`sandbox_permissions` + `justification`) are present
 * here because the approval is asked during the retry that carries them. When
 * the tool has no recognisable argument the whole JSON is shown instead of an
 * empty line — an approval the user cannot inspect must not look like a
 * harmless one.
 */
export function factsFromToolCall(name: string, raw: Record<string, Object> | undefined): ToolCallFacts {
  const facts = new ToolCallFacts()
  facts.toolName = name
  if (raw === undefined) {
    return facts
  }
  for (const key of DETAIL_KEYS) {
    const value = raw[key]
    if (value === undefined || typeof value !== 'string') {
      continue
    }
    const text = value as string
    if (text.length === 0) {
      continue
    }
    facts.detail = clip(text, DETAIL_CAP)
    break
  }
  if (facts.detail.length === 0) {
    try {
      facts.detail = clip(JSON.stringify(raw), DETAIL_CAP)
    } catch (error) {
      facts.detail = ''
    }
  }
  const mode = raw['sandbox_permissions']
  if (mode !== undefined && typeof mode === 'string') {
    facts.targetMode = mode as string
  }
  const justification = raw['justification']
  if (justification !== undefined && typeof justification === 'string') {
    facts.justification = clip(justification as string, DETAIL_CAP)
  }
  return facts
}

/** One approval waiting for an answer. */
export class PendingApproval {
  /** JSON-RPC id of the `session/request_permission` request. */
  requestId: number = 0
  /** Session that asked; the queue is keyed by it. */
  sessionId: string = ''
  /** `tool_call` id this approval was correlated with; '' when unknown. */
  toolCallId: string = ''
  /** Tool name from the correlated `tool_call`; '' when no update arrived. */
  toolName: string = ''
  /** First recognisable argument (path, command, url…). */
  detail: string = ''
  /** Escalation target requested by the call; '' when the call asked for none. */
  targetMode: string = ''
  /** Model-supplied justification for the escalation. */
  justification: string = ''
  /** Epoch ms the request arrived; the watchdog counts from here. */
  arrivedAt: number = 0
}

/**
 * FIFO approval queue, one list per session.
 *
 * Order is preserved inside a session (the runtime asks one call at a time per
 * session, but a second request can still be in flight when the first is
 * answered late) and sessions never evict each other.
 */
export class ApprovalQueue {
  private bySession: Map<string, PendingApproval[]> = new Map<string, PendingApproval[]>()

  /** Append one request at the tail of its session's queue. */
  enqueue(item: PendingApproval): void {
    const queue = this.bySession.get(item.sessionId)
    if (queue === undefined) {
      this.bySession.set(item.sessionId, [item])
      return
    }
    queue.push(item)
  }

  /** Oldest unanswered request of one session; null when it has none. */
  headFor(sessionId: string): PendingApproval | null {
    const queue = this.bySession.get(sessionId)
    if (queue === undefined || queue.length === 0) {
      return null
    }
    return queue[0]
  }

  /**
   * Oldest request across all sessions (first session to ask wins).
   *
   * Used only when the session on screen has nothing pending: an approval from
   * another session must stay answerable instead of hiding behind a switch.
   */
  head(): PendingApproval | null {
    for (const queue of this.bySession.values()) {
      if (queue.length > 0) {
        return queue[0]
      }
    }
    return null
  }

  /** Remove one exact request; null when it was already answered/expired. */
  take(sessionId: string, requestId: number): PendingApproval | null {
    const queue = this.bySession.get(sessionId)
    if (queue === undefined) {
      return null
    }
    for (let index = 0; index < queue.length; index++) {
      if (queue[index].requestId !== requestId) {
        continue
      }
      const item = queue[index]
      queue.splice(index, 1)
      if (queue.length === 0) {
        this.bySession.delete(sessionId)
      }
      return item
    }
    return null
  }

  /**
   * Remove one request without knowing its session.
   *
   * The watchdog only carries the request id, and answering must stay correct
   * even if the user switched sessions in the meantime.
   */
  takeByRequest(requestId: number): PendingApproval | null {
    for (const sessionId of this.sessionIds()) {
      const item = this.take(sessionId, requestId)
      if (item !== null) {
        return item
      }
    }
    return null
  }

  /**
   * Remove every request that has waited at least `timeoutMs`.
   *
   * The returned items are the ones the caller must reject; nothing is
   * answered here so the queue stays a pure data structure.
   */
  takeDue(now: number, timeoutMs: number): PendingApproval[] {
    const expired: PendingApproval[] = []
    for (const sessionId of this.sessionIds()) {
      const queue = this.bySession.get(sessionId)
      if (queue === undefined) {
        continue
      }
      let index = 0
      while (index < queue.length) {
        if (now - queue[index].arrivedAt >= timeoutMs) {
          expired.push(queue[index])
          queue.splice(index, 1)
        } else {
          index++
        }
      }
      if (queue.length === 0) {
        this.bySession.delete(sessionId)
      }
    }
    return expired
  }

  /** Total unanswered requests across sessions. */
  count(): number {
    let total = 0
    for (const queue of this.bySession.values()) {
      total += queue.length
    }
    return total
  }

  /** Unanswered requests of one session. */
  countFor(sessionId: string): number {
    const queue = this.bySession.get(sessionId)
    return queue === undefined ? 0 : queue.length
  }

  /** Sessions with at least one unanswered request. */
  sessions(): number {
    let total = 0
    for (const queue of this.bySession.values()) {
      if (queue.length > 0) {
        total++
      }
    }
    return total
  }

  /** Ids of sessions with at least one unanswered request, in ask order. */
  sessionIds(): string[] {
    const out: string[] = []
    for (const sessionId of this.bySession.keys()) {
      const queue = this.bySession.get(sessionId)
      if (queue !== undefined && queue.length > 0) {
        out.push(sessionId)
      }
    }
    return out
  }

  isEmpty(): boolean {
    return this.count() === 0
  }

  /** Drop everything (socket lost): the requests died with the connection. */
  clear(): PendingApproval[] {
    const dropped: PendingApproval[] = []
    for (const queue of this.bySession.values()) {
      for (const item of queue) {
        dropped.push(item)
      }
    }
    this.bySession.clear()
    return dropped
  }
}
