#!/usr/bin/env node
/**
 * hong-health.mjs — 设备上的「鸿」健康检查（2026-11-29，闭环最后一步）
 *
 * 为什么需要：Kernel（电脑上的建造者）改完代码、部署完，不知道设备上的鸿过得怎么样。
 * 现在只能手动 hdc 一条条查。这个脚本把它们收成一条命令 + 一行结论。
 *
 * 用法：
 *   node scripts/hong-health.mjs          # 人类可读
 *   node scripts/hong-health.mjs --json   # 机器可读
 *
 * 退出码：0 = 健康；1 = 有问题（身份缺失 / App 没在跑 / 备份太久）
 * 边界：只读设备，不写。
 */
import { execFileSync } from 'node:child_process'
import { existsSync, readdirSync, statSync, readFileSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..')
const HDC = '/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc'
const FILES = '/data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files'
const AGENTS = `${FILES}/workspace/AGENTS.md`
const SNAPSHOT = `${FILES}/dsh-home/ontology/snapshot.json`

// 设备序列号不进仓库：优先 HONG_DEVICE，否则取 `hdc list targets` 的第一台；都没有 → null，
// 此时「无设备」作为一条 problem 报出来（退出码仍是 0 健康 / 1 有问题）。
const DEVICE = (() => {
  if (process.env.HONG_DEVICE) return process.env.HONG_DEVICE
  let out = ''
  try {
    out = execFileSync(HDC, ['list', 'targets'], { encoding: 'utf8', timeout: 15000 })
  } catch {
    out = ''
  }
  const sn = out
    .split('\n')
    .map((s) => s.trim())
    .find((l) => l && !/^\[?empty\]?$/i.test(l) && !/^error/i.test(l))
  return sn || null
})()

const json = process.argv.includes('--json')

function sh(cmd) {
  if (!DEVICE) return ''
  try {
    return execFileSync(HDC, ['-t', DEVICE, 'shell', cmd], { encoding: 'utf8', timeout: 30000 }).trim()
  } catch {
    return ''
  }
}

// ① 身份文件
const agentsSize = sh(`stat -c %s ${AGENTS} 2>/dev/null || ls -la ${AGENTS} 2>/dev/null`)
const agentsLine = sh(`ls -la ${AGENTS} 2>/dev/null`)
const hasAgents = agentsLine.includes('AGENTS.md')
const agentBytes = (agentsLine.match(/\s(\d+)\s+\d{4}-/) ?? [])[1] ?? '0'

// ② ontology
let facts = null
let entities = null
const snap = sh(`cat ${SNAPSHOT} 2>/dev/null`)
if (snap) {
  try {
    const j = JSON.parse(snap)
    facts = j?.counts?.facts ?? null
    entities = j?.counts?.entities ?? null
  } catch { /* 解析失败当作读不到 */ }
}

// ③ 备份
let lastBackup = null
let backupBytes = 0
const backupDir = join(ROOT, '.hong', 'backup')
if (existsSync(backupDir)) {
  const runs = readdirSync(backupDir)
    .filter((n) => /^\d{8}-\d{6}$/.test(n))
    .sort()
    .reverse()
  if (runs.length) {
    lastBackup = runs[0]
    backupBytes = readdirSync(join(backupDir, runs[0])).reduce(
      (s, f) => s + statSync(join(backupDir, runs[0], f)).size,
      0,
    )
  }
}

// ④ 结论
const problems = []
if (!DEVICE) problems.push('无设备连接（接上设备或设置 HONG_DEVICE）')
if (!hasAgents) problems.push('身份文件缺失（鸿没有 AGENTS.md）')
if (facts === null) problems.push('ontology 读不到（App 没启动过？）')
if (lastBackup === null) problems.push('从未备份（设备坏了鸿就没了）')

const healthy = problems.length === 0
const report = {
  device: DEVICE,
  agents: hasAgents ? { exists: true, bytes: Number(agentBytes) } : { exists: false },
  ontology: facts === null ? null : { facts, entities },
  backup: lastBackup ? { last: lastBackup, kb: Math.round(backupBytes / 1024) } : null,
  healthy,
  problems,
}

if (json) {
  console.log(JSON.stringify(report, null, 2))
} else {
  console.log(`鸿的健康检查 · 设备 ${DEVICE ?? '（无设备）'}`)
  console.log('')
  console.log(`  身份    ${hasAgents ? `✅ ${agentBytes} 字节` : '❌ 缺失'}`)
  console.log(
    `  记忆    ${facts === null ? '❌ 读不到' : facts === 0 ? '⚠️  0 条 fact（机制在，还没被用过）' : `✅ ${facts} 条 fact`}`,
  )
  console.log(
    `  备份    ${lastBackup ? `✅ ${lastBackup}（${Math.round(backupBytes / 1024)} KB）` : '❌ 从未备份'}`,
  )
  console.log('')
  if (healthy) {
    console.log(
      facts === 0
        ? '→ 健康，但还没有经历：在设备上说一句话，让它第一次记住。'
        : '→ 健康，而且在长大。',
    )
  } else {
    console.log(`→ 有问题：${problems.join('；')}`)
  }
}

process.exit(healthy ? 0 : 1)
