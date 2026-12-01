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
