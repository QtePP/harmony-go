#!/usr/bin/env node
/**
 * One set of numbers for the shipped payload — locally, and on a device when
 * one is plugged in.
 *
 * Every claim about "the payload is N MB" needs the same unit and the same
 * boundary, otherwise the numbers drift between docs (decimal MB vs MiB,
 * zip vs unpacked tree, payload only vs whole sandbox). This script fixes
 * both and writes a JSON report so a later run can be diffed.
 *
 * Units, always both:
 *   mb  = bytes / 1e6   (decimal megabyte — what the OS storage UI shows)
 *   mib = bytes / 2^20  (binary mebibyte — what `du -h` and `ls -h` show)
 *
 * What is measured:
 *   zip      — `entry/src/main/resources/rawfile/dsh-payload.zip` as shipped
 *              inside the HAP (rawfile entries are stored, not recompressed,
 *              so this is also the HAP delta).
 *   payload  — `.build/payload` after assembly (the tree the device unpacks).
 *   unpack   — a local `unzip` of the shipped zip into `.build/measure-unpack`,
 *              timed. This is a *proxy* for first-launch unpack cost on the
 *              device (same deflate stream, different CPU/IO); the device
 *              number still has to come from `--device`.
 *   device   — optional: `du -sk` + file count of the sandbox payload dir via
 *              hdc, plus whether the zip copy was deleted after unpack.
 *
 * Usage:
 *   node scripts/measure-payload.mjs                 # zip + staged tree + local unzip
 *   node scripts/measure-payload.mjs --no-unzip      # skip the 450 MB scratch copy
 *   node scripts/measure-payload.mjs --device        # also read the phone/tablet
 *   node scripts/measure-payload.mjs --device <serial>
 *
 * Output: human summary on stdout, JSON at `.build/payload-measure.json`
 * (override with `--json`). The script never mutates the payload or the zip;
 * the only scratch path it owns is `--unpack-dir` (deleted after measuring
 * unless `--keep-unpacked`).
 */

import { execFileSync } from 'node:child_process'
import { existsSync, lstatSync, mkdirSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs'
import { dirname, join, relative, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
import { performance } from 'node:perf_hooks'

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..')
const args = process.argv.slice(2)

/** Positional option value, or the fallback when the flag is absent. */
function option(name, fallback) {
  const index = args.indexOf(name)
  if (index < 0) {
    return fallback
  }
  const value = args[index + 1]
  return value === undefined || value.startsWith('--') ? fallback : value
}

const PAYLOAD_DIR = resolve(ROOT, option('--payload', '.build/payload'))
const ZIP_PATH = resolve(ROOT, option('--zip', 'entry/src/main/resources/rawfile/dsh-payload.zip'))
const JSON_PATH = resolve(ROOT, option('--json', '.build/payload-measure.json'))
const UNPACK_DIR = resolve(ROOT, option('--unpack-dir', '.build/measure-unpack'))
const skipUnzip = args.includes('--no-unzip')
const keepUnpacked = args.includes('--keep-unpacked')
// `--device` alone means "auto-detect"; `--device <serial>` pins one target.
const deviceFlagged = args.includes('--device')
const deviceSerial = deviceFlagged ? option('--device', '') : ''
const HDC = '/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc'
const DEVICE_BUNDLE = 'com.qtepp.harmonygo'
const DEVICE_PAYLOAD = `/data/app/el2/100/base/${DEVICE_BUNDLE}/haps/entry/files/payload`

const MB = 1e6
const MIB = 1048576

/** Report bytes in both units the repo argues about. */
function sized(bytes) {
  return { bytes, mb: Number((bytes / MB).toFixed(1)), mib: Number((bytes / MIB).toFixed(1)) }
}

/** Recursive size/file/dir walk with the biggest children broken out. */
function treeStats(root) {
  if (!existsSync(root)) {
    return null
  }
  let bytes = 0
  let files = 0
  let links = 0
  let dirs = 0
  const topDirs = new Map()
  const topExtensions = new Map()

  function walk(dir, depth) {
    for (const entry of readdirSync(dir, { withFileTypes: true })) {
      const full = join(dir, entry.name)
      if (entry.isDirectory()) {
        dirs += 1
        walk(full, depth + 1)
        continue
      }
      let stat
      try {
        // lstat, not stat: `stat` follows symlinks, so a 16-link tree would
        // count each target twice and inflate both the file count and the
        // byte sum. The device's `find -type f` does not follow either.
        stat = lstatSync(full)
      } catch {
        continue // a file that vanished mid-walk
      }
      bytes += stat.size
      if (entry.isSymbolicLink()) {
        links += 1
      } else {
        files += 1
      }
      const top = relative(root, full).split('/')[0]
      topDirs.set(top, (topDirs.get(top) ?? 0) + stat.size)
      const dot = entry.name.lastIndexOf('.')
      const extension = dot > 0 ? entry.name.slice(dot) : '(none)'
      topExtensions.set(extension, (topExtensions.get(extension) ?? 0) + stat.size)
    }
  }

  walk(root, 0)
  const rank = (map, limit) => [...map.entries()]
    .sort((a, b) => b[1] - a[1])
    .slice(0, limit)
    .map(([name, value]) => ({ name, ...sized(value) }))
  return { ...sized(bytes), files, links, dirs, topDirs: rank(topDirs, 8), topExtensions: rank(topExtensions, 8) }
}

/** Time a real unzip of the shipped archive — the closest local proxy. */
function unpackStats() {
  if (!existsSync(ZIP_PATH)) {
    return { skipped: 'zip missing (run assemble-payload.mjs first)' }
  }
  rmSync(UNPACK_DIR, { recursive: true, force: true })
  mkdirSync(UNPACK_DIR, { recursive: true })
  const started = performance.now()
  try {
    execFileSync('unzip', ['-q', '-o', ZIP_PATH, '-d', UNPACK_DIR], { stdio: 'pipe' })
  } catch (error) {
    return { error: `unzip failed: ${error.message}` }
  }
  const elapsedMs = Math.round(performance.now() - started)
  const stats = treeStats(UNPACK_DIR)
  if (!keepUnpacked) {
    rmSync(UNPACK_DIR, { recursive: true, force: true })
  }
  return { elapsedMs, keptAt: keepUnpacked ? relative(ROOT, UNPACK_DIR) : null, ...stats }
}

function run(command, commandArgs) {
  return execFileSync(command, commandArgs, { encoding: 'utf8', stdio: 'pipe', timeout: 120000 }).trim()
}

/** Device-side numbers, only when hdc sees a target. */
function deviceStats() {
  if (!deviceFlagged) {
    return { measured: false, reason: 'not requested (pass --device)' }
  }
  if (!existsSync(HDC)) {
    return { measured: false, reason: `hdc not found at ${HDC}` }
  }
  const targetArgs = deviceSerial ? ['-t', deviceSerial] : []
  let targets
  try {
    targets = run(HDC, ['list', 'targets'])
  } catch (error) {
    return { measured: false, reason: `hdc list targets failed: ${error.message}` }
  }
  if (!targets || /\[Empty\]|^$/m.test(targets)) {
    return { measured: false, reason: 'no device attached (hdc list targets is empty)' }
  }
  const serial = deviceSerial || targets.split(/\r?\n/)[0].trim()
  const shell = (command) => run(HDC, ['-t', serial, 'shell', command])
  try {
    const model = shell('param get const.product.model').replace(/^.*?model:\s*/i, '') || 'unknown'
    const duKilobytes = Number.parseInt(shell(`du -sk ${DEVICE_PAYLOAD}`).split(/\s+/)[0], 10)
    const fileCount = Number.parseInt(shell(`find ${DEVICE_PAYLOAD} -type f | wc -l`).trim(), 10)
    const zipCopy = shell(`ls ${DEVICE_PAYLOAD}/../payload.zip 2>/dev/null || echo absent`)
    return {
      measured: true,
      serial,
      model,
      payload: Number.isFinite(duKilobytes) ? sized(duKilobytes * 1024) : null,
      // `du -sk` counts 4 KiB blocks; `files` here is what the app sees on disk.
      files: Number.isFinite(fileCount) ? fileCount : null,
      zipCopyAfterUnpack: /absent/i.test(zipCopy) ? 'deleted' : 'present',
      note: 'du -sk on device counts filesystem blocks, so it is usually larger than the local byte sum'
    }
  } catch (error) {
    return { measured: false, reason: `device query failed: ${error.message}` }
  }
}

function gitRevision() {
  try {
    return run('git', ['-C', ROOT, 'rev-parse', '--short', 'HEAD'])
  } catch {
    return null
  }
}

function dshVersion() {
  try {
    return JSON.parse(readFileSync(join(PAYLOAD_DIR, 'node_modules', '@deepseek-ai', 'dsh', 'package.json'), 'utf8')).version
  } catch {
    return null
  }
}

const report = {
  generatedAt: new Date().toISOString(),
  git: gitRevision(),
  dsh: dshVersion(),
  units: { mb: 'bytes/1e6 (decimal, storage UI)', mib: 'bytes/2^20 (binary, du/ls -h)' },
  paths: {
    zip: relative(ROOT, ZIP_PATH),
    payload: relative(ROOT, PAYLOAD_DIR),
    unpack: skipUnzip ? null : relative(ROOT, UNPACK_DIR)
  },
  zip: existsSync(ZIP_PATH) ? sized(statSync(ZIP_PATH).size) : null,
  payload: treeStats(PAYLOAD_DIR),
  unpack: skipUnzip ? { skipped: '--no-unzip' } : unpackStats(),
  device: deviceStats()
}

mkdirSync(dirname(JSON_PATH), { recursive: true })
writeFileSync(JSON_PATH, `${JSON.stringify(report, null, 2)}\n`)

const show = (value) => (value ? `${value.mb} MB (${value.mib} MiB)` : 'n/a')
console.log(`payload measure — dsh ${report.dsh}, git ${report.git}`)
console.log(`  zip      ${show(report.zip)}  ${report.paths.zip}`)
if (report.payload) {
  console.log(`  payload  ${show(report.payload)}  ${report.payload.files} files / ${report.payload.dirs} dirs  ${report.paths.payload}`)
}
if (report.unpack && !report.unpack.skipped && !report.unpack.error) {
  console.log(`  unpack   ${show(report.unpack)} in ${report.unpack.elapsedMs} ms (local unzip proxy)`)
} else if (report.unpack) {
  console.log(`  unpack   ${report.unpack.skipped ?? report.unpack.error}`)
}
console.log(`  device   ${report.device.measured ? `${show(report.device.payload)}, ${report.device.files} files, zip ${report.device.zipCopyAfterUnpack}` : report.device.reason}`)
console.log(`  json     ${relative(ROOT, JSON_PATH)}`)
