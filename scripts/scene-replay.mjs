#!/usr/bin/env node
/**
 * scene-replay.mjs —— 端侧场景事件流的「回放」验收工具（2026-12-03 22:0x）
 *
 * 为什么要有它：
 *   卡片只回答「现在」。`events.jsonl` 的价值是「同一份数据能回答新问题」——
 *   但 21:51 那次回放是我手敲的一段 `node -e`，用完就没了。
 *   **「一次性脚本」不是验收工具**：下次要证明「回放能算出 20 时你走过路」，
 *   得重新敲一遍、还得记得怎么敲。这个文件把那次回放固化成**一条命令**。
 *
 * 用法：
 *   node scripts/scene-replay.mjs                    # 从设备拉 events.jsonl 并回放
 *   node scripts/scene-replay.mjs --file /tmp/e.jsonl  # 用本地文件
 *   node scripts/scene-replay.mjs --json             # 机器可读
 *
 * 边界：
 *   - 只读。不改设备、不写 index、不触发采集。
 *   - 从设备拉需要 `hdc` 和在线设备；拉不到就明确报错（**不假装成功**）。
 *   - 数据里 `location` 目前是 `-999`（未授权），回放会如实说「位置未采到」。
 */

import { execFileSync } from 'node:child_process'
import { readFileSync, existsSync } from 'node:fs'
import { homedir } from 'node:os'
import { resolveDevice } from './lib/hong-device.mjs'

const HDC = '/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc'
// 序列号不进仓库：--device / SHOT_DEV 优先，否则选「装了 HarmonyGo」的那台在线设备。
const DEFAULT_DEVICE = () => resolveDevice()?.serial ?? ''
const DEVICE_EVENTS =
  '/data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files/dsh-home/behavior/events.jsonl'

const args = process.argv.slice(2)
const flag = (name) => args.includes(name)
const value = (name) => {
  const i = args.indexOf(name)
  return i >= 0 && i + 1 < args.length ? args[i + 1] : null
}

/** 从设备拉 events.jsonl 到临时文件；拉不到就抛（不回落、不假装）。 */
function pullFromDevice(device, dest) {
  if (!existsSync(HDC)) {
    throw new Error(`hdc 不存在：${HDC}`)
  }
  const targets = execFileSync(HDC, ['list', 'targets'], { encoding: 'utf8' }).trim()
  if (!targets.includes(device)) {
    throw new Error(`设备 ${device} 不在线（hdc list targets = ${JSON.stringify(targets)}）`)
  }
  execFileSync(HDC, ['-t', device, 'file', 'recv', DEVICE_EVENTS, dest], { encoding: 'utf8' })
  if (!existsSync(dest)) {
    throw new Error(`拉取失败：${dest} 不存在`)
  }
  return dest
}

/** 读 jsonl；坏行跳过并计数（坏行数要报出来，不能静默吞）。 */
function readEvents(file) {
  const lines = readFileSync(file, 'utf8').split('\n').filter((l) => l.trim().length > 0)
  const events = []
  let bad = 0
  for (const line of lines) {
    try {
      const parsed = JSON.parse(line)
      if (parsed !== null && typeof parsed === 'object') {
        events.push(parsed)
      } else {
        bad++
      }
    } catch {
      bad++
    }
  }
  return { events, bad, total: lines.length }
}

/** 主回放：返回结构化结论（表格由 render 负责）。 */
function replay(events) {
  if (events.length === 0) {
    return { ok: false, reason: '没有事件（events.jsonl 为空或全坏行）' }
  }
  const withTs = events
    .map((e) => ({ e, t: Date.parse(e.ts) }))
    .filter((x) => Number.isFinite(x.t))
    .sort((a, b) => a.t - b.t)
  if (withTs.length === 0) {
    return { ok: false, reason: '所有事件都缺有效 ts（无法回放时间线）' }
  }

  const first = withTs[0]
  const last = withTs[withTs.length - 1]
  const spanMinutes = Math.round((last.t - first.t) / 60000)

  // 每小时分布
  const byHour = new Map()
  for (const { e, t } of withTs) {
    const h = new Date(t).getHours()
    if (!byHour.has(h)) byHour.set(h, { count: 0, motion: new Map(), network: new Map() })
    const bucket = byHour.get(h)
    bucket.count++
    const m = e.motion?.state ?? 'unknown'
    bucket.motion.set(m, (bucket.motion.get(m) ?? 0) + 1)
    const n = e.network?.type ?? 'unknown'
    bucket.network.set(n, (bucket.network.get(n) ?? 0) + 1)
  }

  // 运动变化（连续去重后的切换次数）
  let motionChanges = 0
  let prevMotion = null
  const motionSet = new Set()
  for (const { e } of withTs) {
    const s = e.motion?.state ?? 'unknown'
    motionSet.add(s)
    if (prevMotion !== null && s !== prevMotion) motionChanges++
    prevMotion = s
  }

  // 网络变化
  let networkChanges = 0
  let prevNet = null
  const netSet = new Set()
  for (const { e } of withTs) {
    const n = e.network?.type ?? 'unknown'
    netSet.add(n)
    if (prevNet !== null && n !== prevNet) networkChanges++
    prevNet = n
  }

  // 电量趋势
  const levels = withTs
    .map(({ e }) => e.battery?.level)
    .filter((n) => typeof n === 'number' && n >= 0)
  const battery = levels.length > 0
    ? { min: Math.min(...levels), max: Math.max(...levels), samples: levels.length }
    : null

  // 使用时长（durationMs 的序列，分钟）
  const durations = withTs
    .map(({ e }) => e.app?.durationMs)
    .filter((n) => typeof n === 'number' && n >= 0)
  const appMinutes = durations.map((n) => Math.round(n / 60000))
  const appMaxMinutes = durations.length > 0 ? Math.round(Math.max(...durations) / 60000) : 0

  // 位置（如实说有没有采到）
  const located = withTs.filter(({ e }) => {
    const lat = e.location?.lat
    return typeof lat === 'number' && lat > -999
  })
  const location = {
    samples: withTs.length,
    located: located.length,
    // 有坐标才说；没有就说「未授权」
    note: located.length === 0 ? '位置未采到（-999 = 未授权）' : `${located.length} 条有坐标`,
  }

  // 采样间隔（相邻 ts 差的众数，秒）
  const gaps = []
  for (let i = 1; i < withTs.length; i++) {
    gaps.push((withTs[i].t - withTs[i - 1].t) / 1000)
  }
  const gapMode = gaps.length > 0
    ? (() => {
        const counts = new Map()
        for (const g of gaps) {
          const k = Math.round(g)
          counts.set(k, (counts.get(k) ?? 0) + 1)
        }
        let best = 0
        let bestN = 0
        counts.forEach((n, k) => {
          if (n > bestN) {
            best = k
            bestN = n
          }
        })
        return { seconds: best, count: bestN }
      })()
    : null

  // 2026-12-04 00:1x：`from`/`to` 原来用 `toISOString()`（UTC），
  // 跨天时会显示「12-03T12:44Z」，但本地其实是「12-04 00:44」——**读的人会以为是前一天**。
  // 改用本地时间字符串（`getFullYear/getMonth/...` 拼，不依赖 locale）。
  const fmtLocal = (t) => {
    const d = new Date(t)
    const pad = (n) => String(n).padStart(2, '0')
    return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())} ${pad(d.getHours())}:${pad(d.getMinutes())}`
  }
  return {
    ok: true,
    samples: withTs.length,
    spanMinutes,
    from: fmtLocal(first.t),
    to: fmtLocal(last.t),
    byHour: [...byHour.entries()]
      .sort((a, b) => a[0] - b[0])
      .map(([h, b]) => ({
        hour: h,
        count: b.count,
        motion: Object.fromEntries([...b.motion.entries()].sort((a, b2) => b2[1] - a[1])),
        network: Object.fromEntries([...b.network.entries()].sort((a, b2) => b2[1] - a[1])),
      })),
    motion: { changes: motionChanges, states: [...motionSet].sort() },
    network: { changes: networkChanges, types: [...netSet].sort() },
    battery,
    app: { maxMinutes: appMaxMinutes, series: appMinutes },
    location,
    gapMode,
  }
}

function render(r) {
  if (!r.ok) {
    console.log(`✗ 回放失败：${r.reason}`)
    return
  }
  console.log(`✓ 回放 ${r.samples} 条事件 | 跨度 ${r.spanMinutes} 分钟`)
  console.log(`  从 ${r.from} 到 ${r.to}`)
  console.log('')
  console.log('每小时分布：')
  for (const h of r.byHour) {
    const motion = Object.entries(h.motion).map(([k, v]) => `${k}:${v}`).join(' ')
    const net = Object.entries(h.network).map(([k, v]) => `${k}:${v}`).join(' ')
    console.log(`  ${String(h.hour).padStart(2, '0')} 时  ${String(h.count).padStart(3)} 条 | 运动 ${motion} | 网络 ${net}`)
  }
  console.log('')
  console.log(`运动：切换 ${r.motion.changes} 次 | 状态集合 ${r.motion.states.join(', ')}`)
  console.log(`网络：切换 ${r.network.changes} 次 | 类型集合 ${r.network.types.join(', ')}`)
  console.log(`电量：${r.battery === null ? '无数据' : `${r.battery.min}% ~ ${r.battery.max}%`}`)
  console.log(`使用时长：最长 ${r.app.maxMinutes} 分钟 | 序列 ${r.app.series.slice(-10).join('→') || '无'}`)
  console.log(`位置：${r.location.located}/${r.location.samples} 条有坐标（${r.location.note}）`)
  if (r.gapMode !== null) {
    console.log(`采样间隔：众数 ${r.gapMode.seconds} 秒（${r.gapMode.count} 次）`)
  }
}

/**
 * 每日场景报告（2026-12-04 00:2x 加）。
 * **这是「连成线」的最后一层**：回放给「按小时分布」，日报给「这一天是什么样」。
 * 每天一行：日期 / 采样数 / 主要状态 / 主要地点 / 网络 / 电量区间 / 运动切换次数。
 */
function dailyReport(events) {
  const byDay = new Map()
  for (const e of events) {
    const t = Date.parse(e.ts)
    if (!Number.isFinite(t)) continue
    const d = new Date(t)
    const key = `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`
    if (!byDay.has(key)) {
      byDay.set(key, { key, samples: 0, motion: new Map(), network: new Map(), levels: [], hours: [], motionChanges: 0, lastMotion: null })
    }
    const b = byDay.get(key)
    b.samples++
    const h = d.getHours()
    b.hours.push(h)
    const m = e.motion?.state ?? 'unknown'
    b.motion.set(m, (b.motion.get(m) ?? 0) + 1)
    if (b.lastMotion !== null && m !== b.lastMotion) b.motionChanges++
    b.lastMotion = m
    const n = e.network?.type ?? 'unknown'
    b.network.set(n, (b.network.get(n) ?? 0) + 1)
    const lv = e.battery?.level
    if (typeof lv === 'number' && lv >= 0) b.levels.push(lv)
  }
  const top = (m) => {
    let best = '—', bestN = 0
    m.forEach((n, k) => { if (n > bestN) { best = k; bestN = n } })
    return best
  }
  return [...byDay.values()].sort((a, b) => a.key.localeCompare(b.key)).map((b) => ({
    date: b.key,
    samples: b.samples,
    motion: top(b.motion),
    network: top(b.network),
    levelRange: b.levels.length > 0 ? `${Math.min(...b.levels)}%~${Math.max(...b.levels)}%` : '无',
    // 2026-12-04 00:5x：加「覆盖时段」——一天里被记录到的是哪几个小时（数据密度）
    hourRange: b.hours.length > 0
      ? (() => {
          const sorted = [...new Set(b.hours)].sort((x, y) => x - y)
          return `${String(sorted[0]).padStart(2, '0')}~${String(sorted[sorted.length - 1]).padStart(2, '0')} 时（${sorted.length} 小时）`
        })()
      : '无',
    motionChanges: b.motionChanges,
  }))
}

function renderDaily(rows) {
  if (rows.length === 0) {
    console.log('✗ 没有可统计的日期')
    return
  }
  console.log(`每日场景报告（${rows.length} 天）`)
  console.log('')
  console.log('日期          采样  主要状态  主要网络  电量区间   覆盖时段              运动切换')
  for (const r of rows) {
    console.log(
      `${r.date}  ${String(r.samples).padStart(4)}  ${String(r.motion).padEnd(8)}  ${String(r.network).padEnd(8)}  ${r.levelRange.padEnd(10)}  ${r.hourRange.padEnd(20)}  ${r.motionChanges}`,
    )
  }
}

function main() {
  const file = value('--file')
  let target = file
  try {
    if (target === null) {
      target = '/tmp/scene-replay-events.jsonl'
      const device = value('--device') ?? DEFAULT_DEVICE()
      if (!device) throw new Error('没有可用设备：传 --device、设 SHOT_DEV，或接上装着 HarmonyGo 的在线设备')
      pullFromDevice(device, target)
    }
    const { events, bad, total } = readEvents(target)
    const result = replay(events)
    const payload = { ok: result.ok, file: target, totalLines: total, badLines: bad, ...result }
    if (flag('--daily')) {
      const rows = dailyReport(events)
      if (flag('--json')) {
        console.log(JSON.stringify({ ok: true, file: target, daily: rows }, null, 2))
      } else {
        renderDaily(rows)
      }
      process.exit(0)
    }
    if (flag('--json')) {
      console.log(JSON.stringify(payload, null, 2))
    } else {
      render(result)
      if (bad > 0) {
        console.log(`\n⚠️ ${bad}/${total} 行是坏的（已跳过，未静默吞）`)
      }
    }
    process.exit(result.ok ? 0 : 1)
  } catch (err) {
    console.error(`✗ ${err instanceof Error ? err.message : String(err)}`)
    process.exit(1)
  }
}

main()
