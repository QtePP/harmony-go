/**
 * DeviceStateRefresh —— `DEVICE-STATE.md` 什么时候该重写的纯判据（2026-12-09）
 *
 * 真机现场（2026-12-09 06:5x，设备 <serial>）：
 *   `DEVICE-STATE.md` 的 `- 时间：2026-12-08 00:00`，App 已连续跑 30.8 小时没重启；
 *   12-09 的 7 个采样小时里 `calendar_day_count` 仍记 0（来自 12-08 启动时的快照）。
 *   采样侧已用 `stale_source` fail-closed（`lib/observe.js`），但**写入端不刷新**等于每个跨日
 *   的第一个小时只能丢；卡片读的也是同一份文件（`WidgetState.readTodayEventsLabel`）。
 *
 * 这个文件只回答一个问题：**现在这份快照该重写吗？**
 * 设计约束：
 *   - **纯函数**：不读文件、不碰设备、不 import `@ohos` → host-side 单测（`entry/src/test/DeviceStateRefresh.test.ets`）。
 *   - **跨日必刷**（哪怕只隔 20 分钟）：昨天的「今日日程」不能当今天。
 *   - **同日内按阈值**（默认 30 分钟）：日历 `getEvents` 有代价，没必要每 5 分钟一排。
 *   - **坏 stamp fail-open 到重写**：格式坏/未来时间戳 = 尺子坏了，重写一次比沿用更安全。
 */

/** 同一自然日内，快照最长复用 30 分钟（前台 5 分钟一拍 → 实际最多约 35 分钟旧）。 */
export const DEVICE_STATE_MAX_AGE_MINUTES: number = 30

/** 时间戳比「现在」晚超过这个数 = 时钟回拨/坏 stamp，不当作新鲜。 */
const FUTURE_TOLERANCE_MINUTES: number = 2

/** 重写判定的结果；`refresh=false` 时 `reason` 恒为 `fresh`。 */
export interface DeviceStateRefreshDecision {
  refresh: boolean
  reason: string
}

/**
 * 解析快照里的 `- 时间：YYYY-MM-DD HH:mm`（本地时间，分钟精度）。
 * 返回 null = 空串/格式坏/不存在的日期（如 2026-13-01 被 Date 进位）。
 */
export function parseDeviceStateStamp(stamp: string): Date | null {
  if (stamp.length !== 16) {
    return null
  }
  if (stamp.charAt(4) !== '-' || stamp.charAt(7) !== '-' || stamp.charAt(10) !== ' ' || stamp.charAt(13) !== ':') {
    return null
  }
  const year = Number(stamp.substring(0, 4))
  const month = Number(stamp.substring(5, 7))
  const day = Number(stamp.substring(8, 10))
  const hour = Number(stamp.substring(11, 13))
  const minute = Number(stamp.substring(14, 16))
  if (Number.isNaN(year) || Number.isNaN(month) || Number.isNaN(day) || Number.isNaN(hour) || Number.isNaN(minute)) {
    return null
  }
  if (month < 1 || month > 12 || day < 1 || day > 31 || hour > 23 || minute > 59) {
    return null
  }
  const parsed = new Date(year, month - 1, day, hour, minute, 0, 0)
  // 「数字合法但日期不存在」（2 月 30 日）会被 Date 进位；回读不一致 = 坏 stamp。
  if (parsed.getFullYear() !== year || parsed.getMonth() !== month - 1 || parsed.getDate() !== day
    || parsed.getHours() !== hour || parsed.getMinutes() !== minute) {
    return null
  }
  return parsed
}

/**
 * 判断一份 `- 时间：YYYY-MM-DD HH:mm` 快照是否该重写。
 *
 * @param stamp 快照里的时间戳（本地时间，分钟精度；空串/坏格式都算坏尺子）
 * @param now 现在
 * @param maxAgeMinutes 同一自然日内的最长复用分钟数
 * @returns `{refresh, reason}`；reason ∈ no_stamp / future_stamp / stale_day / stale_age / fresh
 */
export function shouldRefreshDeviceState(
  stamp: string,
  now: Date,
  maxAgeMinutes: number = DEVICE_STATE_MAX_AGE_MINUTES,
): DeviceStateRefreshDecision {
  const written = parseDeviceStateStamp(stamp)
  if (written === null) {
    // 坏尺子不沿用：重写一次，让文件自己恢复可判读
    return { refresh: true, reason: 'no_stamp' }
  }
  const ageMinutes = (now.getTime() - written.getTime()) / 60000
  if (ageMinutes < -FUTURE_TOLERANCE_MINUTES) {
    return { refresh: true, reason: 'future_stamp' }
  }
  // 跨日优先于阈值：23:40 写的「今天的日程」在 00:00 已经变成「昨天的」
  if (written.getFullYear() !== now.getFullYear() || written.getMonth() !== now.getMonth()
    || written.getDate() !== now.getDate()) {
    return { refresh: true, reason: 'stale_day' }
  }
  if (ageMinutes > maxAgeMinutes) {
    return { refresh: true, reason: 'stale_age' }
  }
  return { refresh: false, reason: 'fresh' }
}
