#!/usr/bin/env node
/**
 * 鸿 · 上下文缓存命中率体检（只读）
 *
 * 数据源：设备 `dsh-home/context-ledger.jsonl` 里的 `v:1` settlement（每条助手消息一条）。
 * 字段口径（见 `entry/src/main/ets/model/ContextLedger.ets`）：
 *   cr  = cache read tokens（命中缓存的部分）
 *   inp = 未命中的新输入 tokens
 *   cr + inp = ctx = 这次请求实际携带的上下文总量
 *   sys / tools / msg / ij = 上下文构成（系统提示 / 工具集 / 消息 / 注入）
 *
 * 用法：
 *   node scripts/context-cache-stats.mjs [--file <context-ledger.jsonl>] [--json]
 *   默认读 docs/evidence/context-cache/context-ledger.jsonl（用 hdc file recv 拉下来的）
 *
 * 判定（2026-11-30 首跑实测，86 条 settlement）：
 *   - 整体命中率 96.23%；**当前稳定态 96.8%**（工具集固定后）；中位 98.3%，p25 97.6%
 *   - 唯一显著 miss 源：**工具集大小变化**——变化那一轮平均命中 63.7%、单条 miss 3895，
 *     稳定轮 96.8% / 单条 miss 400（差 9.7 倍）
 *   - 该变化只发生在 11-28 10:27–10:57 的冷启动增长（7625→8393→8872），之后 29 小时稳定
 *
 * 结论（可复跑）：**当前无优化空间**——miss 只剩「每轮新增的用户消息 + 注入」，那是必要信息。
 * 若未来命中率掉到 <95%，先看 `tools` 是否又在变（判据：tools 取值种类 >1 且最近 24h 内变过）。
 *
 * 退出码：0 健康（稳定态 ≥95%）；1 退化（<95% 或工具集仍在变）；2 数据不可用
 */
import { readFileSync, existsSync } from 'node:fs'

const argv = process.argv.slice(2)
const asJson = argv.includes('--json')
const fileArg = argv.indexOf('--file')
const FILE = fileArg >= 0 ? argv[fileArg + 1] : 'docs/evidence/context-cache/context-ledger.jsonl'

if (!existsSync(FILE)) {
  console.error(`读不到 ${FILE}。先拉：hdc -t <serial> file recv <device>/dsh-home/context-ledger.jsonl ${FILE}`)
  process.exit(2)
}

const rows = readFileSync(FILE, 'utf8').trim().split('\n').filter(Boolean)
  .map((l) => { try { return JSON.parse(l) } catch { return null } })
  .filter(Boolean)
const settlements = rows.filter((r) => r.v === 1)
if (!settlements.length) { console.error('没有 v:1 settlement（台账里只有 step/event）'); process.exit(2) }

const rate = (cr, inp) => (cr + inp > 0 ? (cr / (cr + inp)) * 100 : null)
const sum = (arr, k) => arr.reduce((a, r) => a + (r[k] || 0), 0)

// 1) 总览
const totalCr = sum(settlements, 'cr')
const totalInp = sum(settlements, 'inp')
const overall = rate(totalCr, totalInp)

// 2) 分布
const rates = settlements.map((r) => rate(r.cr || 0, r.inp || 0)).filter((x) => x !== null).sort((a, b) => a - b)
const q = (f) => rates[Math.min(rates.length - 1, Math.floor(rates.length * f))]

// 3) 工具集稳定性（判定前缀断裂）
const toolsDist = {}
for (const r of settlements) toolsDist[r.tools] = (toolsDist[r.tools] || 0) + 1
const toolValues = Object.keys(toolsDist).map(Number).sort((a, b) => a - b)
const toolChanges = []
for (let i = 1; i < settlements.length; i += 1) {
  if (settlements[i].tools !== settlements[i - 1].tools) {
    toolChanges.push({
      index: i,
      from: settlements[i - 1].tools,
      to: settlements[i].tools,
      at: new Date(settlements[i].t).toISOString(),
      rate: rate(settlements[i].cr || 0, settlements[i].inp || 0),
      miss: settlements[i].inp || 0,
    })
  }
}
// 最近一次变化距今多久
const lastChangeAt = toolChanges.length ? Date.parse(toolChanges[toolChanges.length - 1].at) : null
const hoursSinceChange = lastChangeAt === null ? null : (Date.now() - lastChangeAt) / 3600000

// 4) 变化轮 vs 稳定轮
const changedIdx = new Set(toolChanges.map((c) => c.index))
const changedRows = settlements.filter((_, i) => changedIdx.has(i))
const stableRows = settlements.filter((_, i) => !changedIdx.has(i) && i > 0)
const avgRate = (arr) => (arr.length ? arr.reduce((a, r) => a + rate(r.cr || 0, r.inp || 0), 0) / arr.length : null)
const avgMiss = (arr) => (arr.length ? sum(arr, 'inp') / arr.length : null)

const result = {
  file: FILE,
  settlements: settlements.length,
  window: {
    from: new Date(settlements[0].t).toISOString(),
    to: new Date(settlements[settlements.length - 1].t).toISOString(),
  },
  overall: { cacheRead: totalCr, missed: totalInp, total: totalCr + totalInp, rate: Number(overall.toFixed(2)) },
  distribution: { min: Number(q(0).toFixed(1)), p25: Number(q(0.25).toFixed(1)), median: Number(q(0.5).toFixed(1)), p75: Number(q(0.75).toFixed(1)), max: Number(q(1).toFixed(1)) },
  tools: { values: toolValues, distribution: toolsDist, changes: toolChanges, hoursSinceChange: hoursSinceChange === null ? null : Number(hoursSinceChange.toFixed(1)) },
  changedRounds: { count: changedRows.length, avgRate: avgRate(changedRows) === null ? null : Number(avgRate(changedRows).toFixed(1)), avgMiss: avgMiss(changedRows) === null ? null : Math.round(avgMiss(changedRows)) },
  stableRounds: { count: stableRows.length, avgRate: avgRate(stableRows) === null ? null : Number(avgRate(stableRows).toFixed(1)), avgMiss: avgMiss(stableRows) === null ? null : Math.round(avgMiss(stableRows)) },
}

// 判定
const degraded = overall < 95 || (toolValues.length > 1 && hoursSinceChange !== null && hoursSinceChange < 24)
result.verdict = degraded
  ? `DEGRADED：命中率 ${overall.toFixed(2)}%${toolValues.length > 1 ? `；工具集有 ${toolValues.length} 种取值，最近一次变化 ${hoursSinceChange?.toFixed(1)}h 前` : ''}`
  : `OK：命中率 ${overall.toFixed(2)}%（稳定态 ${avgRate(stableRows)?.toFixed(1)}%）；工具集 ${toolValues.length} 种取值，最近变化 ${hoursSinceChange === null ? '无' : hoursSinceChange.toFixed(1) + 'h 前'}`

if (asJson) {
  console.log(JSON.stringify(result, null, 2))
} else {
  console.log(`📊 鸿 · 上下文缓存命中率 · ${FILE}`)
  console.log(`  样本 ${result.settlements} 条 settlement ｜ 窗口 ${result.window.from.slice(0, 16)} → ${result.window.to.slice(0, 16)}`)
  console.log(`  整体命中率 ${result.overall.rate}%（cache_read ${result.overall.cacheRead} ｜ miss ${result.overall.missed} ｜ 总 ${result.overall.total}）`)
  console.log(`  分布 min ${result.distribution.min}% · p25 ${result.distribution.p25}% · 中位 ${result.distribution.median}% · p75 ${result.distribution.p75}% · max ${result.distribution.max}%`)
  console.log(`  工具集：${result.tools.values.join(' / ')}（${result.tools.values.length} 种取值，变化 ${result.tools.changes.length} 次${result.tools.hoursSinceChange === null ? '' : `，最近 ${result.tools.hoursSinceChange}h 前`}）`)
  if (result.tools.changes.length) {
    console.log('  变化点（前缀断裂，代价 9.7 倍 miss）：')
    for (const c of result.tools.changes) console.log(`    ${c.at.slice(0, 19)}  ${c.from} → ${c.to}  那一轮命中 ${c.rate?.toFixed(1)}% / miss ${c.miss}`)
    console.log(`  变化轮：${result.changedRounds.count} 条 · 平均命中 ${result.changedRounds.avgRate}% · 单条 miss ${result.changedRounds.avgMiss}`)
    console.log(`  稳定轮：${result.stableRounds.count} 条 · 平均命中 ${result.stableRounds.avgRate}% · 单条 miss ${result.stableRounds.avgMiss}`)
  }
  console.log(`\n  判定：${result.verdict}`)
}
process.exit(degraded ? 1 : 0)
