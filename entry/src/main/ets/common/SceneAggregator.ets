/**
 * SceneAggregator —— 把「点」连成「线」（2026-12-03 21:1x）
 *
 * 陈景翀 20:56 指出：「端侧的用户的时空连续的数据是不是太少了 我们也没有存起来」
 * 20:50 我又加了定时采集（每 5 分钟一个点）。
 *
 * **但「点」不是「线」**：`events.jsonl` 里 20 条记录，人读不出来「过去 1 小时你在干什么」。
 * 这个文件把原始事件**压成一句话**——那才是「时空连续」的第一次真正回答。
 *
 * 聚合的语义（**先说清「什么算一个场景」**）：
 *   - **主场景**：窗口内出现最多的 `motion.state`（still / walking / driving）
 *     —— 占样本 > 60% 才说「一直」，否则说「断断续续」
 *   - **位置**（还没接 Location Kit）：先用 `network.online` 代替「在不在线」
 *   - **电量**：取窗口内**最低值**（不是平均值）——「最低电量」比「平均电量」对人有意义
 *   - **时段**：按**最后一条**的时间算（「现在是什么时段」）
 *   - **异常**：窗口内电量骤降 > 20%、或从静止变移动 > 50%、或掉线 → 单独标出来
 *
 * 不做什么（有意）：
 *   - **不做「预测」**：只说「过去 N 分钟是什么」，不说「接下来会怎样」
 *   - **不做「位置」**：没接 Location Kit 就说没有，不拿 IP 猜
 *   - **不做「学习用户习惯」**：那是下一步，现在只做「描述」
 */

import { MotionState, SceneSnapshot } from './SceneCollector'

/** 聚合结果：一句话 + 结构化的分项（卡片用 text，诊断用分项）。 */
export interface SceneSummary {
  windowMinutes: number
  samples: number
  /** 一句话描述，如「过去 1 小时：一直待着，电量 100%，在线」 */
  text: string
  /** 主场景（占比最高的运动状态）。 */
  dominant: MotionState
  /** 主场景占样本比例（0..1）。 */
  dominantRatio: number
  /** 电量：最低值（-1 = 读不到）。 */
  batteryMin: number
  /** 电量：最高值。 */
  batteryMax: number
  /** 充电过吗（窗口内任一条 charging=true）。 */
  charged: boolean
  /** 在线过吗。 */
  online: boolean
  /** 网络类型（窗口内出现过 wifi 就算 wifi，否则 cellular / available）。 */
  networkType: string
  /**
   * 推断的「活动类型」（2026-12-04 00:4x 加）。
   * **从已有维度组合推断，零权限**：
   *   - Wi-Fi + 静止 + 深夜/凌晨（22-6 点）→ `sleeping`（在睡觉）
   *   - 流量 或 移动 → `commuting`（通勤/在路上）
   *   - Wi-Fi + 静止 → `at_home`（在家活动）
   *   - 否则 → `unknown`
   * **`string` 类型**（不是联合类型）——避免 ArkTS 的 `return { ... }` 收窄。
   */
  activity: string
  /**
   * 推断的「在哪」（2026-12-04 00:1x 加）。
   * **不读坐标**（位置权限拿不到）：Wi-Fi + 静止 → `home`；流量或移动 → `outside`；否则 `unknown`。
   * **类型是 `string` 不是联合类型**——`place` 上一版 4 轮编译失败，根因就是
   * `'home' | 'outside' | 'unknown'` 在 `return { ... }` 字面量里被收窄成单个字面量。
   * `string` 不会收窄，所以这条路能过。
   */
  place: string
  /**
   * 窗口最后一条是不是周末（2026-12-04 00:0x 加）。
   * **纯时间推断，不需要任何权限**——`time.dayOfWeek` 已经在快照里了。
   * `boolean` 不会触发 ArkTS 的联合类型收窄（`place` 那次就是栽在 `'home'|'outside'|'unknown'` 上）。
   */
  isWeekend: boolean
  /**
   * 窗口内**最长的一段连续前台**（分钟）。
   * 取 `durationMs` 的最大值——每次采集记的是「从进前台到现在」，最大值 = 最长那一段。
   * **不是「累计」**（累计要把各段加起来，但现在数据里同一段会被反复记，加起来会重复）。
   */
  appMinutes: number
  /** 异常描述（空 = 没异常）。 */
  anomalies: string[]
}

/** 把「分钟数」说成人话。 */
function humanWindow(minutes: number): string {
  if (minutes < 1) return '刚才'
  if (minutes < 60) return `过去 ${Math.round(minutes)} 分钟`
  const hours = minutes / 60
  if (hours < 1.5) return '过去 1 小时'
  if (hours < 23) return `过去 ${Math.round(hours)} 小时`
  return `过去 ${Math.round(hours / 24)} 天`
}

/** 运动状态说人话。 */
function humanMotion(state: MotionState, ratio: number): string {
  const always = ratio >= 0.6
  switch (state) {
    case 'still':
      return always ? '一直待着' : '断断续续待着'
    case 'walking':
      return always ? '一直在走动' : '走动过'
    case 'driving':
      return always ? '一直在车上' : '坐过车'
    default:
      return '状态不明'
  }
}

/**
 * 聚合最近 N 分钟的事件。
 * @param events 事件流（时间升序）
 * @param windowMinutes 窗口分钟数（如 60）
 * @param nowMs 当前时刻（测试注入；缺省 Date.now()）
 */
export function summarizeScene(
  events: SceneSnapshot[],
  windowMinutes: number,
  nowMs: number = Date.now(),
): SceneSummary {
  const cutoff = nowMs - windowMinutes * 60_000
  const inWindow = events.filter((e) => {
    const t = Date.parse(e.ts)
    return Number.isFinite(t) && t >= cutoff
  })
  // 空窗口：**明确说「没有数据」，不编造**
  if (inWindow.length === 0) {
    return {
      windowMinutes,
      samples: 0,
      text: `${humanWindow(windowMinutes)}没有采集到场景`,
      dominant: 'unknown',
      dominantRatio: 0,
      batteryMin: -1,
      batteryMax: -1,
      charged: false,
      online: false,
      networkType: 'none',
      activity: 'unknown',
      place: 'unknown',
      isWeekend: false,
      appMinutes: 0,
      anomalies: [],
    }
  }

  // ① 主场景（出现最多的 motion.state）
  const counts = new Map<string, number>()
  for (const e of inWindow) {
    const s = e.motion?.state ?? 'unknown'
    counts.set(s, (counts.get(s) ?? 0) + 1)
  }
  // 2026-12-04 00:1x：**初始值必须断言**——`let dominant: MotionState = 'unknown'`
  // 会让 ArkTS 把变量收窄成字面量 `'unknown'`，后面的 `=== 'walking'` 就被判「无重叠」。
  // 这是 `place` 4 轮失败的同一个病根，只是这次在初始值上。
  let dominant: MotionState = 'unknown' as MotionState
  let dominantCount = 0
  counts.forEach((n, s2) => {
    if (n > dominantCount) {
      dominant = s2 as MotionState
      dominantCount = n
    }
  })

  const dominantRatio = inWindow.length > 0 ? dominantCount / inWindow.length : 0

  // ② 电量：最低/最高（-1 表示读不到，排除）
  const levels = inWindow.map((e) => e.battery?.level ?? -1).filter((n) => n >= 0)
  const batteryMin = levels.length > 0 ? Math.min(...levels) : -1
  const batteryMax = levels.length > 0 ? Math.max(...levels) : -1
  const charged = inWindow.some((e) => e.battery?.charging === true)

  // ③ 在线 + 网络类型（窗口内出现过 wifi 就算 wifi——「在家」比「在线」多一层场景）
  const online = inWindow.some((e) => e.network?.online === true)
  const networkType = inWindow.some((e) => e.network?.type === 'wifi')
    ? 'wifi'
    : (inWindow.some((e) => e.network?.type === 'cellular') ? 'cellular' : (online ? 'available' : 'none'))

  // ③b 应用在前台的时长（最大值 = 这次前台最久持续了多久）
  const durations = inWindow
    .map((e) => e.app?.durationMs ?? -1)
    .filter((n) => typeof n === 'number' && n >= 0)
  const appMinutes = durations.length > 0 ? Math.round(Math.max(...durations) / 60000) : 0

  // ③c 推断「在哪」（不依赖位置权限）
  let placeState = 'unknown'
  if (online) {
    const movingNow: boolean = dominant === 'walking' || dominant === 'driving'
    if (networkType === 'wifi' && !movingNow) {
      placeState = 'home'
    } else if (networkType === 'cellular' || movingNow) {
      placeState = 'outside'
    }
  }
  const place: string = placeState

  // ③c2 活动类型推断（从「在哪」+「时段」+「动不动」组合）
  const lastHourForActivity = inWindow[inWindow.length - 1].time?.hour ?? 0
  let activityState = 'unknown'
  if (online) {
    const movingForActivity: boolean = dominant === 'walking' || dominant === 'driving'
    const isNight = lastHourForActivity >= 22 || lastHourForActivity < 6
    if (networkType === 'wifi' && !movingForActivity) {
      activityState = isNight ? 'sleeping' : 'at_home'
    } else if (networkType === 'cellular' || movingForActivity) {
      activityState = 'commuting'
    }
  }
  const activity: string = activityState

  // ③d 工作日/周末（纯时间推断，零权限）
  const lastDow = inWindow[inWindow.length - 1].time?.dayOfWeek ?? 0
  const isWeekend: boolean = lastDow === 0 || lastDow === 6

  // ④ 异常
  const anomalies: string[] = []
  if (batteryMin >= 0 && batteryMax >= 0 && batteryMax - batteryMin >= 20) {
    anomalies.push(`电量从 ${batteryMax}% 掉到 ${batteryMin}%`)
  }
  const motions = new Set(inWindow.map((e) => e.motion?.state ?? 'unknown'))
  if (motions.size >= 2 && (motions.has('still') || motions.has('walking') || motions.has('driving'))) {
    anomalies.push('运动状态变过')
  }
  if (!online) {
    anomalies.push('全程离线')
  }

  // ⑤ 一句话
  // 2026-12-04 00:0x：**调整拼接顺序**——2×2 卡片只显示前 2 行（≈30 字），
  // 所以「信息量大的」必须靠前。原先顺序是「运动→电量→网络→地点→…」，
  // 结果「在家」被截掉——**而「在家」比「电量 100%」重要得多**（电量 100 是常态，地点不是）。
  // 新顺序：**运动 → 地点 → 网络 → 电量 → 周末 → 时长**。
  const parts: string[] = [humanMotion(dominant, dominantRatio)]
  // ① 「在哪」——不读坐标，从 Wi-Fi/流量 + 动不动推断（信息量最大，紧跟运动）
  if (place === 'home') parts.push('在家')
  else if (place === 'outside') parts.push('在外')
  // ①b 「在干什么」——从地点 + 时段组合推断（比「在哪」更贴近人的语言）。
  // 2026-12-04 00:5x：上一版这段**替换静默失败**（`grep "activity === 'sleeping'"` 返回空），
  // `activity` 算了但没进 text——**算出来的值没被用，等于没算。**
  if (activity === 'sleeping') parts.push('可能睡了')
  else if (activity === 'commuting') parts.push('在路上')
  // ② 网络类型：「Wi-Fi」/「流量」比「在线」多一层场景信息
  if (!online) parts.push('离线')
  else if (networkType === 'wifi') parts.push('Wi-Fi')
  else if (networkType === 'cellular') parts.push('流量')
  else parts.push('在线')
  // ③ 电量（100% 是常态，靠后）
  if (batteryMin >= 0) {
    parts.push(charged ? `电量 ${batteryMin}%→充电` : `电量最低 ${batteryMin}%`)
  }
  // ④ 周末（只在周末说）
  if (isWeekend) parts.push('周末')
  // 「在本应用待了 N 分钟」——这是「使用」维度的一句话
  if (appMinutes > 0) {
    // 2026-12-03 23:5x：文案从 `本应用 N 分钟` 改成 `最长连续 N 分钟`。
    // 原因：`appMinutes` 是窗口内 `durationMs` 的最大值，语义是「最长的一段连续前台」，
    // 但「本应用 35 分钟」会被读成「累计」或「现在连着」——**一个值承载两个语义的经典错**。
    parts.push(`最长连续 ${appMinutes} 分钟`)
  }
  const text = `${humanWindow(windowMinutes)}：${parts.join('，')}`

  return {
    windowMinutes,
    samples: inWindow.length,
    text,
    dominant,
    dominantRatio: Math.round(dominantRatio * 100) / 100,
    batteryMin,
    batteryMax,
    charged,
    online,
    networkType,
    activity,
    place,
    isWeekend,
    appMinutes,
    anomalies,
  }
}

/**
 * 多窗口摘要：给卡片用「短窗口优先」——1 小时有数据就说 1 小时，
 * 没有就退到 3 小时，再没有就退到「今天」。
 * **不硬凑**：窗口里没数据就说没有，不往前无限找。
 */
export function bestWindowSummary(
  events: SceneSnapshot[],
  nowMs: number = Date.now(),
): SceneSummary {
  for (const minutes of [60, 180, 720]) {
    const s = summarizeScene(events, minutes, nowMs)
    if (s.samples > 0) {
      return s
    }
  }
  return summarizeScene(events, 60, nowMs)
}
