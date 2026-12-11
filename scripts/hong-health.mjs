#!/usr/bin/env node
/**
 * hong-health.mjs —— 鸿的一条命令体检（2026-12-04 11:4x）
 *
 * 为什么有它：唤醒例程（`schedule-d76dd620`）每次都说
 *   `cd /Users/apple/dshharmony && node scripts/hong-health.mjs`
 * **但这个文件一直不存在**——例程在叫我跑一个不存在的脚本。
 * 与其改例程的名字，不如把它建出来：**一条命令看到鸿的全部关键状态**。
 *
 * 和 `e2e-acceptance.mjs` 的分工：
 *   - `e2e-acceptance` 是**验收闸**：24+ 项判据，跑得慢（含真机截图+OCR），exit 0/1/2
 *   - `hong-health` 是**体检**：20 秒内出一条看板，**只报状态不判 PASS/FAIL**
 *     （判据留给闸；体检的价值是「一眼看到哪里不对」）
 *
 * 用法：
 *   node scripts/hong-health.mjs          # 看板
 *   node scripts/hong-health.mjs --json   # 机器可读
 *
 * 边界：**只读设备**（读文件），不改任何东西。
 */

import { execFileSync } from 'node:child_process'
import { existsSync, readFileSync } from 'node:fs'
import { resolveDevice } from './lib/hong-device.mjs'

const HDC = '/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc'
// 序列号不进仓库：SHOT_DEV 优先，否则选「装了 HarmonyGo」的那台在线设备（见 lib/hong-device.mjs）。
const DEVICE = process.env.SHOT_DEV ?? resolveDevice()?.serial ?? ''
const BUNDLE = 'com.qtepp.harmonygo'
const FILES = '/data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files'
const DSH_HOME = `${FILES}/dsh-home`
const PIDFILE = '/tmp/watch-send.pid'
const WATCHLOG = '/tmp/watch-send.log'

const args = process.argv.slice(2)
const JSON_OUT = args.includes('--json')

function sh(cmd, argv, timeout = 25_000) {
  try {
    return execFileSync('timeout', [String(Math.ceil(timeout / 1000)), cmd, ...argv], {
      encoding: 'utf8',
      timeout: timeout + 2000,
    })
  } catch (err) {
    return String(err?.stdout ?? '')
  }
}

const hdc = (...a) => sh(HDC, ['-t', DEVICE, ...a])
const devSh = (cmd) => hdc('shell', cmd)

/** 读设备上的文件（不存在返回空串） */
function readRemote(path) {
  return devSh(`cat ${path} 2>/dev/null`).trim()
}

/** 设备上的行数（文件不存在返回 -1） */
function lineCount(path) {
  const out = devSh(`wc -l ${path} 2>/dev/null`).trim()
  const m = out.match(/^(\d+)/)
  return m ? Number(m[1]) : -1
}

/** grep -c（不存在返回 -1） */
function grepCount(path, pattern) {
  const out = devSh(`grep -c '${pattern}' ${path} 2>/dev/null`).trim()
  const m = out.match(/^(\d+)/)
  return m ? Number(m[1]) : -1
}

// ---------------------------------------------------------------- 采集

function collect() {
  const r = { at: new Date().toISOString(), device: DEVICE }

  // ① 设备在线
  const targets = sh(HDC, ['list', 'targets'], 20_000)
  r.deviceOnline = targets.includes(DEVICE)

  if (!r.deviceOnline) {
    r.note = '设备不在线——下面全部为「不可得」，不是「没有」'
    return r
  }

  // ② 进程与端口
  // 2026-12-04 11:4x 修：**原来用 `ps -A | grep` + 正则提 PID，实测提不出来**——
  // 设备上 `ps -A` 的进程名是 `qtepp.harmonygo`（截断的），且 PID 后面是 `?` 不是数字，
  // 我的正则 `/\s(\d+)\s+\d+\s+\d+:/` 匹配不到 → 误报「进程没在跑」，
  // 而同一屏的「桥端口 4517 在监听」是 ✓ —— **两个信号互相矛盾，说明是我解析错了，不是进程死了。**
  // 改用 `pidof`（实测可用，返回 `8791`）。
  const pidof = devSh(`pidof ${BUNDLE} 2>/dev/null`).trim()
  r.pid = /^\d+/.test(pidof) ? pidof.split(/\s+/)[0] : ''
  r.processAlive = r.pid.length > 0
  r.processLine = devSh(`ps -A 2>/dev/null | grep harmonygo | head -1`).trim()
  r.port4517 = devSh(`netstat -tunlp 2>/dev/null | grep 4517 | head -1`).trim().length > 0

  // ③ 场景事件流
  r.behaviorEvents = lineCount(`${DSH_HOME}/behavior/events.jsonl`)
  r.behaviorTailAt = (() => {
    const t = devSh(`tail -1 ${DSH_HOME}/behavior/events.jsonl 2>/dev/null`).trim()
    try {
      return JSON.parse(t).ts ?? ''
    } catch {
      return ''
    }
  })()

  // ④ 链路（六类 stage）
  const chain = `${DSH_HOME}/diag/chain.jsonl`
  r.chainTotal = lineCount(chain)
  r.stages = {
    route: grepCount(chain, '\\"stage\\":\\"route\\"'),
    promptStart: grepCount(chain, '\\"stage\\":\\"prompt-start\\"'),
    promptDone: grepCount(chain, '\\"stage\\":\\"prompt-done\\"'),
    promptFailed: grepCount(chain, '\\"stage\\":\\"prompt-failed\\"'),
    sceneCollected: grepCount(chain, '\\"stage\\":\\"scene-collected\\"'),
    widgetPushed: grepCount(chain, '\\"stage\\":\\"widget-pushed\\"'),
    findingRecorded: grepCount(chain, '\\"stage\\":\\"finding-recorded\\"'),
    // 2026-12-04 13:4x 加：**后台周期性采集**（今晚新做的功能，体检里必须看得见）
    sceneWork: grepCount(chain, '\\"stage\\":\\"scene-work\\"'),
    backgroundWork: grepCount(chain, '\\"detail\\":\\"background-work\\"'),
  }
  // 后台采集最近一次：注册记录 / 触发记录各取最后一条
  r.bgWork = {
    lastSchedule: (devSh(`grep 'scene-work' ${chain} 2>/dev/null | tail -1`).trim() || ''),
    lastFire: (devSh(`grep 'background-work' ${chain} 2>/dev/null | tail -1`).trim() || ''),
  }

  // ⑤ 回流（B4 写端 + 读端）
  const findingsLs = devSh(`ls -1 ${DSH_HOME}/memory/findings 2>/dev/null`).trim()
  r.findings = {
    files: findingsLs.split('\n').filter((l) => /^f-.*\.json$/.test(l.trim())).length,
    summary: findingsLs.split('\n').some((l) => l.trim() === '_summary.md'),
    injections: lineCount(`${DSH_HOME}/memory/findings/injections.jsonl`),
  }

  // 2026-12-04 13:5x 加：**本体 / DFS 惰性注入**的状态（陈景翀「决策树当 DFS 入口」那套）。
  // 之前体检完全不显示这块——「命中台账没人写」这种信号在体检里看不见。
  const ontoLs = devSh(`ls -1 ${DSH_HOME}/ontology 2>/dev/null`).trim()
  const ontoFiles = ontoLs.split('\n').map((l) => l.trim()).filter(Boolean)
  const hitsLs = devSh(`cat ${DSH_HOME}/ontology/hits.jsonl 2>/dev/null`).trim()
  const hitsLines = hitsLs.split('\n').map((l) => l.trim()).filter(Boolean)
  const hitFacts = new Set()
  for (const line of hitsLines) {
    try {
      const row = JSON.parse(line)
      if (row && typeof row.factId === 'string') hitFacts.add(row.factId)
    } catch {
      // 坏行跳过
    }
  }
  r.ontology = {
    exists: ontoFiles.length > 0,
    hitsLines: hitsLines.length,
    hitFacts: hitFacts.size,
    injections: lineCount(`${DSH_HOME}/ontology/injections.jsonl`),
    summary: ontoFiles.includes('summary.md'),
  }

  // ⑥ 卡片
  const stateRaw = readRemote(`${DSH_HOME}/widget/state.json`)
  try {
    const st = JSON.parse(stateRaw)
    r.card = {
      status: st.status ?? '',
      summary: String(st.summary ?? '').slice(0, 60),
      summaryKind: st.summaryKind ?? '(无字段)',
      updatedAt: st.updatedAt ?? 0,
      memoryCount: st.memoryCount ?? 0,
    }
  } catch {
    r.card = null
  }

  // ⑦ B4 读端插件加载标记
  const injLog = devSh(`cat ${DSH_HOME}/diag/findings-inject.log 2>/dev/null`).trim()
  r.findingsInject = {
    loaded: injLog.length > 0,
    lastLine: injLog.split('\n').filter(Boolean).pop() ?? '',
  }

  // ⑧ 守候进程（本机）
  try {
    const pid = readFileSync(PIDFILE, 'utf8').trim()
    let alive = false
    try {
      execFileSync('kill', ['-0', pid], { timeout: 3000 })
      alive = true
    } catch {
      alive = false
    }
    r.watcher = { pid, alive, logTail: existsSync(WATCHLOG) ? readFileSync(WATCHLOG, 'utf8').trim().split('\n').slice(-1)[0] : '' }
  } catch {
    r.watcher = { pid: '', alive: false, logTail: '' }
  }

  return r
}

// ---------------------------------------------------------------- 输出

/**
 * 2026-12-04 11:4x 修：`behavior/events.jsonl` 的 `ts` 是 **ISO 字符串**
 * （`"2026-12-03T18:59:27.338Z"`），不是数字毫秒；`widget/state.json` 的 `updatedAt` 是数字。
 * 原来一律 `new Date(Number(x))` → 字符串变 NaN → 显示「—」。**两种都要认。**
 */
function fmtTime(value) {
  if (!value) return '—'
  let d
  if (typeof value === 'number') d = new Date(value)
  else if (/^\d+$/.test(String(value))) d = new Date(Number(value))
  else d = new Date(String(value))
  return Number.isNaN(d.getTime()) ? '—' : d.toTimeString().slice(0, 8)
}

function print(r) {
  const L = []
  const line = (s) => L.push(s)
  line(`鸿 · 体检  ${new Date().toTimeString().slice(0, 8)}  （设备 ${r.device}）`)
  line('─'.repeat(58))

  if (!r.deviceOnline) {
    line('设备     ✗ 不在线')
    line('')
    line(r.note ?? '')
    console.log(L.join('\n'))
    return
  }

  line(`设备     ✓ 在线`)
  line(`进程     ${r.processAlive ? `✓ 活着（PID ${r.pid || '?'}）` : '✗ 没在跑'}`)
  line(`桥端口   ${r.port4517 ? '✓ 4517 在监听' : '✗ 4517 没监听'}`)
  line(`场景流   ${r.behaviorEvents >= 0 ? `${r.behaviorEvents} 条 · 最近 ${fmtTime(r.behaviorTailAt)}` : '不可得'}`)
  line('')
  line('链路（diag/chain.jsonl）')
  const s = r.stages
  line(`  route ${s.route} · prompt-start ${s.promptStart} · prompt-done ${s.promptDone} · prompt-failed ${s.promptFailed}`)
  line(`  scene-collected ${s.sceneCollected} · widget-pushed ${s.widgetPushed} · finding-recorded ${s.findingRecorded}`)
  line(`  （共 ${r.chainTotal} 条；prompt-start=0 表示**从没真实发过消息**）`)
  line('')
  line('后台采集（workScheduler）')
  line(`  scene-work 记录 ${s.sceneWork} 条 · 实际触发 ${s.backgroundWork} 次`)
  if (r.bgWork.lastSchedule) {
    try {
      const j = JSON.parse(r.bgWork.lastSchedule)
      line(`  最近注册 ${fmtTime(j.at)}：${j.detail}`)
    } catch { /* 坏行跳过 */ }
  }
  if (r.bgWork.lastFire) {
    try {
      const j = JSON.parse(r.bgWork.lastFire)
      line(`  最近触发 ${fmtTime(j.at)}`)
    } catch { /* 坏行跳过 */ }
  }
  line('')
  line('回流（B4）')
  line(`  写端  f-*.json ${r.findings.files} · _summary.md ${r.findings.summary ? '在' : '不在'}`)
  line(`  读端  injections.jsonl ${r.findings.injections < 0 ? '不存在' : `${r.findings.injections} 行`} · 插件加载 ${r.findingsInject.loaded ? '✓' : '✗'}`)
  line('')
  // 2026-12-04 13:5x 加：本体 / DFS 惰性注入
  line('本体（DFS 惰性注入）')
  if (r.ontology && r.ontology.exists) {
    const h = r.ontology
    line(`  summary.md ${h.summary ? '在' : '不在'} · 注入记录 ${h.injections < 0 ? '无' : `${h.injections} 行`}`)
    line(`  命中台账 hits.jsonl ${h.hitsLines === 0 ? '还没写（部署后还没 search 过本体）' : `${h.hitsLines} 行 · ${h.hitFacts} 条事实被查过`}`)
  } else {
    line('  ontology/ 目录不可得')
  }
  line('')
  if (r.card) {
    line('卡片')
    line(`  status=${r.card.status} summaryKind=${r.card.summaryKind} 更新于 ${fmtTime(r.card.updatedAt)} · 记住 ${r.card.memoryCount} 件`)
    line(`  「${r.card.summary}」`)
  } else {
    line('卡片      不可得（state.json 读不到或不是 JSON）')
  }
  line('')
  line('守候（发送即验证）')
  line(`  ${r.watcher.alive ? `✓ 活着（PID ${r.watcher.pid}）` : '✗ 没在跑'}`)
  if (r.watcher.logTail) line(`  ${r.watcher.logTail.replace(/\x1b\[[0-9;]*m/g, '')}`)
  line('')
  line('待验收（都要一次真实对话才能转绿）')
  const pending = []
  if (s.promptStart === 0) pending.push('R8 链路完整性')
  if (r.findings.files === 0) pending.push('R9 结论回流')
  if (r.findings.injections < 1) pending.push('R10 B4 读端')
  pending.push('M1 一轮真实对话（手点）', 'M2 从卡片点开（手点）')
  for (const p of pending) line(`  ⏳ ${p}`)
  line('')
  line('下一步：在 HarmonyGo 里发一条消息。守候会在 15 秒内自动验完。')
  console.log(L.join('\n'))
}

const result = collect()
if (JSON_OUT) console.log(JSON.stringify(result, null, 2))
else print(result)
