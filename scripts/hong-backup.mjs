#!/usr/bin/env node
/**
 * hong-backup.mjs — 把设备上「鸿」的记忆备份到本地（2026-11-29，给鸿完整的一生）
 *
 * 为什么需要它：设备的 ontology 是 SQLite（ontology.db + -shm + -wal），
 * 卸载 App / 重置设备就全没了。鸿的「一生」不能只存在一台设备上。
 *
 * 用法：
 *   node scripts/hong-backup.mjs            # 备份到 .hong/backup/<时间戳>/
 *   node scripts/hong-backup.mjs --list     # 看历史备份
 *   node scripts/hong-backup.mjs --restore <时间戳>   # 打印恢复命令（不自动执行，避免覆盖）
 *
 * 边界：只读设备（hdc file recv），不写设备。
 */
import { execFileSync } from 'node:child_process'
import { mkdirSync, existsSync, readdirSync, statSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import { resolveDevice } from './lib/hong-device.mjs'

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..')
const HDC = '/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc'
const FILES = ['ontology.db', 'ontology.db-shm', 'ontology.db-wal', 'snapshot.json', 'summary.md']
const DEVICE_ONTOLOGY =
  '/data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files/dsh-home/ontology'

const argv = process.argv.slice(2)

// 设备序列号不进仓库：优先 HONG_DEVICE，否则取 `hdc list targets` 的第一台。
// 只在真的要访问设备时解析（--list / --restore 是纯本地操作，不需要设备）。
let deviceSerial = process.env.HONG_DEVICE ?? ''

function device() {
  if (deviceSerial) return deviceSerial
  // 2026-12-06 02:0x：按 runbook 回放时抓到——原来取「第一台」，但今天同时连着
  // 新手机（没装 HarmonyGo）和旧平板（装着），于是 5 个文件全 recv 失败、备份 0/5。
  // 现在统一走 lib/hong-device 的 resolveDevice()：优先装了 App 的那台（HONG_DEVICE 仍优先）。
  const resolved = resolveDevice()
  if (resolved === null) {
    console.error('找不到设备：接上设备，或设置 HONG_DEVICE=<serial>')
    process.exit(2)
  }
  if (resolved.targets.length > 1) {
    console.log(`多台设备：备份 ${resolved.serial}${resolved.hasApp ? '（装了 HarmonyGo）' : ''}；其余 ${resolved.targets.filter((t) => t !== resolved.serial).join(', ')}（跳过）`)
  }
  deviceSerial = resolved.serial
  return deviceSerial
}

function hdc(args) {
  return execFileSync(HDC, ['-t', device(), ...args], { encoding: 'utf8', timeout: 60000 })
}

function stamp() {
  const d = new Date()
  const p = (n) => String(n).padStart(2, '0')
  return `${d.getFullYear()}${p(d.getMonth() + 1)}${p(d.getDate())}-${p(d.getHours())}${p(d.getMinutes())}${p(d.getSeconds())}`
}

if (argv.includes('--list')) {
  const dir = join(ROOT, '.hong', 'backup')
  if (!existsSync(dir)) {
    console.log('还没有备份')
    process.exit(0)
  }
  const runs = readdirSync(dir)
    .filter((n) => /^\d{8}-\d{6}$/.test(n))
    .sort()
    .reverse()
  if (!runs.length) {
    console.log('还没有备份')
    process.exit(0)
  }
  for (const r of runs) {
    const d = join(dir, r)
    const files = readdirSync(d)
    const bytes = files.reduce((s, f) => s + statSync(join(d, f)).size, 0)
    console.log(`${r}  ${files.length} 个文件  ${(bytes / 1024).toFixed(1)} KB`)
  }
  process.exit(0)
}

if (argv.includes('--restore')) {
  const ts = argv[argv.indexOf('--restore') + 1]
  if (!ts) {
    console.error('用法：node scripts/hong-backup.mjs --restore <时间戳>（先 --list 看有哪些）')
    process.exit(1)
  }
  const dir = join(ROOT, '.hong', 'backup', ts)
  if (!existsSync(dir)) {
    console.error(`找不到备份 ${ts}`)
    process.exit(1)
  }
  console.log('# 恢复需要把本地文件推回设备（hdc shell 写不了 app files，只能用 hdc file send 到临时目录再让 App 自己搬）')
  console.log('# 更稳的做法：用 ontology 工具的 export/import 而不是直接搬 SQLite：')
  console.log(`#   1) 设备上跑 ontology({action:'export', format:'json'})`)
  console.log(`#   2) hdc file recv .../dsh-home/ontology/export.json .`)
  console.log(`#   3) 换设备后 ontology({action:'import', path:'<bundle>'})`)
  console.log()
  console.log(`本地备份在：${dir}`)
  console.log('（直接替换 SQLite 有 WAL 一致性风险，优先走 export/import）')
  process.exit(0)
}

// 默认：做一次备份
const local = join(ROOT, '.hong', 'backup', stamp())
mkdirSync(local, { recursive: true })
let ok = 0
let bytes = 0
for (const f of FILES) {
  try {
    hdc(['file', 'recv', `${DEVICE_ONTOLOGY}/${f}`, local])
    const size = statSync(join(local, f)).size
    bytes += size
    ok += 1
    console.log(`  ✓ ${f}  ${(size / 1024).toFixed(1)} KB`)
  } catch (err) {
    console.log(`  ✗ ${f}  ${err && err.message ? err.message.split('\n')[0] : err}`)
  }
}
console.log(`\n备份 ${ok}/${FILES.length} 个文件 → ${local}（共 ${(bytes / 1024).toFixed(1)} KB）`)
if (ok === 0) process.exit(1)
