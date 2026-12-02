/**
 * CardRedact — what the desktop card is allowed to show from another screen's text.
 *
 * Why this file exists (2026-12-01, 相邻缺口 ①): the 2×2 card lives on the
 * desktop / negative-one screen, so anyone standing next to the user can read
 * it. Calendar titles are the sharpest case — 「去医院复查」 or 「和张总谈裁员」
 * need no permission to be seen by a passer-by, and the card used to render
 * `<title>（HH:MM）` verbatim (`NodeHost.ets` → `DEVICE-STATE.md` →
 * `WidgetState.readTodayEventsLabel` → `WidgetCard.calendarLabel`).
 *
 * The boundary is the *reader*, not the file: `DEVICE-STATE.md` keeps the full
 * line because the in-app agent needs it to answer 「今天有什么事」. Only the
 * card's copy is reduced to a derived value — the count — per R4 of
 * `docs/RESTRICTED-VIEW.md`: desktop-visible = highest sensitivity, derived
 * values only.
 *
 * Fail closed: anything that is not the expected `N 个…` shape returns `''`.
 * The previous code returned `今天 ${body}` for *any* shape, so an unexpected
 * format (or a future writer that puts free text there) would leak it straight
 * onto the card. Unknown shape → show nothing, not everything.
 */

/** The only accepted shape: a leading count, e.g. `3 个，最近：…`. */
const LEADING_COUNT = /^(\d+)\s*个/

/**
 * Project the `- 今天的日程：` body into the card's line.
 *
 * @param body the text after the line prefix, already trimmed (e.g. `3 个，最近：去医院复查（14:30）`,
 *   `无`, `（未授权，读不到）`). Unknown shapes are dropped, never echoed.
 * @returns `今天 N 个`, or `''` when the card should show nothing.
 */
export function calendarCardLabel(body: string): string {
  const trimmed = body.trim()
  if (trimmed.length === 0 || trimmed === '无') {
    return ''
  }
  const match = LEADING_COUNT.exec(trimmed)
  if (match === null) {
    return ''
  }
  const count = Number(match[1])
  if (!Number.isFinite(count) || count <= 0) {
    return ''
  }
  return `今天 ${count} 个`
}

/**
 * 2026-12-02（受限视图 v0 · 槽位 2）：卡片空态要能称呼用户。
 *
 * `docs/RESTRICTED-VIEW.md` §3 给 `self.name` 的落点是「summary 的空态」：
 * 没有结果时卡片写「陈景翀，还没有结果」，否则新用户不知道这是谁的助手。
 * 白名单里的 `name` 已是投影后的 ≤8 字文本，但卡片端仍按「不可信输入」处理：
 * 折叠空白、限长 8 字、空则原样退回默认文案（失败关闭）。
 *
 * 只接投影里的 name，**不回落任何原文**——回落到 `snapshot.json` 等于把
 * 边界重新打开一次（见 readMemoryCount 的同一理由）。
 */

/** Projected `name` is ≤8 chars (docs/RESTRICTED-VIEW.md §3 / lib/view.js max: 8). */
const DISPLAY_NAME_MAX = 8

/**
 * Project the operator's display name into the card's empty-state line.
 *
 * @param name projected `self.name` (may be '', unknown, or over-long)
 * @param fallback the placeholder to show when there is no usable name
 * @returns `${name}，还没有结果`, or `fallback` when the name is empty
 */
export function cardEmptySummary(name: string, fallback: string): string {
  const collapsed = name.replace(/\s+/g, ' ').trim()
  const safe = collapsed.slice(0, DISPLAY_NAME_MAX)
  if (safe.length === 0) {
    return fallback
  }
  return `${safe}，还没有结果`
}
