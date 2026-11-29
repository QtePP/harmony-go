#!/usr/bin/env node
/**
 * status-freshness.mjs — 真值源新鲜度闸：`docs/STATUS.md` 的最新记录时间 vs git HEAD 提交时间
 *
 * 为什么要有它：端到端验收闸（`scripts/e2e-acceptance.mjs`）报绿的时候，验的是**当前代码**；
 * 如果验收记录本身停在好几个小时前，这个「绿」就不是对当前代码的绿。过期记录冒充真值，
 * 比没有记录更危险——它让人以为已经验过。所以把「记录有多旧」变成一个会红的退出码，
 * 而不是靠人记得去看文件头的时间。
 *
 * 口径（一页纸见 `docs/TRUTH-SYNC.md`）：
 *   drift = git HEAD 提交时间 − STATUS.md 里最新的 `YYYY-MM-DD HH:mm` 时间戳
 *   · drift ≤ --max-hours（默认 2h）→ exit 0，新鲜
 *   · drift >  --max-hours           → exit 1，过期
 *   · 缺文件 / 文件里一个时间戳都取不到 / 不是 git 仓库 → exit 2，无法判定
 *   · drift < 0（文档比 HEAD 新）→ exit 0：记录常常先写后提交，这段时间文档领先 HEAD
 *     是正常在途状态；只是「代码前进了、记录没跟上」才叫过期，方向是单向的。
 *
 * 时间口径：STATUS.md 里的时间按 **HEAD 提交的时区偏移**解释（本仓 = +0800）。
 * 之所以不按跑脚本的机器时区：记录是人在仓库所在时区写的，机器换时区不该让结论漂。
 *
 * 输出（默认恰好两行，机器读第一行、人读第二行）：
 *   drift=9.7h  (STATUS 2026-11-29 10:38 → HEAD 2026-11-29 20:18)
 *   exit=1  真值源过期：文档落后代码超过 2h
 * `--json` 时改为一段结构化 JSON（顶层 exitCode 与进程退出码一致）。
 *
 * 用法：
 *   node scripts/status-freshness.mjs
 *   node scripts/status-freshness.mjs --max-hours 6
 *   node scripts/status-freshness.mjs --json
 *   node scripts/status-freshness.mjs --status /tmp/copy/STATUS.md   # 对照实验：指定别的记录文件
 *
 * 边界（诚实）：
 *   · 只读：读 `docs/STATUS.md` 与两条 git 命令，不写任何文件、不联网。
 *   · 只判「新旧」，不判「记录对不对」——内容对不对是 B 层（语义）的事，这个闸没有那个能力。
 *   · 它认的是**时间戳形状的文本**，不是「哪条才是验收记录」：文件里任何
 *     `YYYY-MM-DD HH:mm` 都算候选，取最大值。别在文档里写未来时间的示例，否则会提前「变绿」。
 *   · 时间戳只到分钟，drift 的显示取 0.1h；判定用未取整的毫秒（边界以退出码为准）。
 */
import { execFileSync } from 'node:child_process'
import { existsSync, readFileSync } from 'node:fs'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const SCRIPT_DIR = dirname(fileURLToPath(import.meta.url))
const DEFAULT_MAX_HOURS = 2
const TS_RE = /\b(20\d{2})-(\d{2})-(\d{2})[ T](\d{2}):(\d{2})(?::(\d{2}))?\b/g

const args = process.argv.slice(2)
const jsonMode = args.includes('--json')

/** 取 `--flag <value>` 的值；缺省返回 undefined，写了旗标却没给值返回 ''。 */
function option(name) {
  const index = args.indexOf(name)
  if (index < 0) {
    return undefined
  }
  const value = args[index + 1]
  return value === undefined || value.startsWith('--') ? '' : value
}

/** 阈值显示：2 → "2"，1.5 → "1.5"。 */
function formatMax(hours) {
  return String(Number(hours.toFixed(2)))
}

/** 无法判定：打印 exit 2 的固定两行（或 JSON），返回 2。 */
function undecidable(reason, extra = {}) {
  if (jsonMode) {
    console.log(JSON.stringify({ ok: false, exitCode: 2, stale: null, error: reason, ...extra }, null, 2))
  } else {
    console.log(`drift=NA  (${extra.where ?? 'STATUS'} → 无法判定)`)
    console.log(`exit=2  ${reason}`)
  }
  return 2
}

function main() {
  // ── 阈值 ────────────────────────────────────────────────────────────────
  const maxArg = option('--max-hours')
  let maxHours = DEFAULT_MAX_HOURS
  if (maxArg !== undefined) {
    if (maxArg === '') {
      return undecidable('--max-hours 需要一个数字，例如 --max-hours 6')
    }
    maxHours = Number(maxArg)
    if (!Number.isFinite(maxHours) || maxHours < 0) {
      return undecidable(`--max-hours 必须是非负数字，收到 "${maxArg}"`)
    }
  }

  // ── 仓库根与 HEAD（在仓库根执行 git）────────────────────────────────────
  let repoRoot
  let headRaw
  try {
    repoRoot = execFileSync('git', ['rev-parse', '--show-toplevel'], {
      cwd: SCRIPT_DIR,
      encoding: 'utf8',
      stdio: ['ignore', 'pipe', 'pipe'],
    }).trim()
    headRaw = execFileSync('git', ['log', '-1', '--format=%ci'], {
      cwd: repoRoot,
      encoding: 'utf8',
      stdio: ['ignore', 'pipe', 'pipe'],
    }).trim()
  } catch {
    return undecidable('不是 git 仓库，或取不到 HEAD 提交时间')
  }

  const headMatch = /^(\d{4})-(\d{2})-(\d{2})[ T](\d{2}):(\d{2}):(\d{2})\s+([+-])(\d{2})(\d{2})$/.exec(headRaw)
  if (!headMatch) {
    return undecidable(`git HEAD 时间格式不认识：${headRaw}`, { where: 'HEAD' })
  }
  const [, hy, hmo, hd, hh, hmi, hs, sign, oh, om] = headMatch
  const headOffset = `${sign}${oh}:${om}`
  const headEpoch = Date.parse(`${hy}-${hmo}-${hd}T${hh}:${hmi}:${hs}${headOffset}`)
  if (!Number.isFinite(headEpoch)) {
    return undecidable(`git HEAD 时间无法解析：${headRaw}`, { where: 'HEAD' })
  }
  const headShort = `${hy}-${hmo}-${hd} ${hh}:${hmi}`

  // ── STATUS.md 路径（默认仓库内 docs/STATUS.md；--status 相对当前目录）──
  const statusArg = option('--status')
  if (statusArg === '') {
    return undecidable('--status 需要一个文件路径')
  }
  const statusPath = statusArg === undefined ? join(repoRoot, 'docs', 'STATUS.md') : resolve(process.cwd(), statusArg)
  const statusDisplay = statusArg === undefined ? 'docs/STATUS.md' : statusPath
  if (!existsSync(statusPath)) {
    return undecidable(`真值源不存在：${statusDisplay}`, { where: statusDisplay })
  }

  let statusText
  try {
    statusText = readFileSync(statusPath, 'utf8')
  } catch (error) {
    return undecidable(`真值源读不了：${statusDisplay}（${error.message}）`, { where: statusDisplay })
  }

  // ── 取文件里最新的时间戳（按 HEAD 的时区偏移解释）───────────────────────
  let latest = null
  for (const match of statusText.matchAll(TS_RE)) {
    const [, y, mo, d, h, mi, s = '00'] = match
    const epoch = Date.parse(`${y}-${mo}-${d}T${h}:${mi}:${s}${headOffset}`)
    if (!Number.isFinite(epoch)) {
      continue
    }
    if (!latest || epoch > latest.epoch) {
      latest = { epoch, raw: `${y}-${mo}-${d} ${h}:${mi}`, iso: `${y}-${mo}-${d}T${h}:${mi}:${s}${headOffset}` }
    }
  }
  if (!latest) {
    return undecidable(`真值源里一个 YYYY-MM-DD HH:mm 时间戳都取不到：${statusDisplay}`, { where: statusDisplay })
  }

  // ── 判分 ────────────────────────────────────────────────────────────────
  const driftMs = headEpoch - latest.epoch
  const driftHours = driftMs / 3600000
  const stale = driftMs > maxHours * 3600000
  const exitCode = stale ? 1 : 0
  const driftText = `${driftHours >= 0 ? '' : '-'}${Math.abs(driftHours).toFixed(1)}h`

  let reason
  if (stale) {
    reason = `真值源过期：文档落后代码超过 ${formatMax(maxHours)}h`
  } else if (driftHours < 0) {
    reason = `真值源新鲜：文档不早于 HEAD（领先 ${Math.abs(driftHours).toFixed(1)}h），不算过期`
  } else {
    reason = `真值源新鲜：文档落后代码 ${driftText}，未超过 ${formatMax(maxHours)}h`
  }

  if (jsonMode) {
    console.log(
      JSON.stringify(
        {
          ok: true,
          stale,
          exitCode,
          driftHours: Number(driftHours.toFixed(2)),
          maxHours,
          status: { path: statusPath, timestamp: latest.raw, iso: latest.iso },
          head: { raw: headRaw, timestamp: headShort, iso: new Date(headEpoch).toISOString(), offset: headOffset },
          reason,
        },
        null,
        2,
      ),
    )
  } else {
    console.log(`drift=${driftText}  (STATUS ${latest.raw} → HEAD ${headShort})`)
    console.log(`exit=${exitCode}  ${reason}`)
  }
  return exitCode
}

process.exitCode = main()
