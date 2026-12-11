#!/usr/bin/env node
/**
 * Cross-reference integrity check.
 *
 * A gate that only hashes a file proves the file did not change; it does not
 * prove that the references *inside* the repo still resolve. This script turns
 * "the citation still points at something real" into a machine verdict:
 *
 *   1. Section ids declared in AGENTS.md — `## 4. …`, `### 4.2 …`, and
 *      explicitly numbered list items such as `- **8.4 …**` / `1. **8.4 …**`.
 *   2. Every `AGENTS.md §N[.M]` / `AGENTS §N[.M]` citation in tracked markdown
 *      must resolve to one of those ids. Bare `§N.M` inside AGENTS.md counts too.
 *   3. Every `docs/….md` path mentioned in tracked markdown must exist.
 *
 * Exit 1 with `file:line: …` lines when anything is unresolved, so a gate
 * obligation can depend on it: `node scripts/check-doc-refs.mjs`.
 */
import { execFileSync } from 'node:child_process'
import fs from 'node:fs'
import path from 'node:path'

const ROOT = path.resolve(import.meta.dirname, '..')
const AGENTS = 'AGENTS.md'

/**
 * Paths that are deliberately not in this repository: they describe another
 * project's layout (dsh-go, openBitFun, dsh-harmonyos-pc) or are named only to
 * say they do not exist. Keep this list short and annotated.
 */
const FOREIGN_DOC_PATHS = new Set([
  'docs/design/harmonyos/README.md', // dsh-go repo layout
  'docs/official-parity.md', // dsh-go repo layout
  'docs/roadmap.md', // dsh-go repo layout
  'docs/architecture/peer-device-mode.md', // openBitFun repo layout
  'docs/HARMONY-DESKTOP-PORT.md', // dsh-harmonyos-pc repo layout
  'docs/CODE-STYLE.md', // named as absent: "无独立 docs/CODE-STYLE.md"
])

// `-z` + NUL 分隔：git 会把非 ASCII 文件名加引号转义，按行读会拿到
// `"artifacts/....md"` 这种带引号的伪路径，readFileSync 直接 ENOENT。
const tracked = execFileSync('git', ['ls-files', '-z', '*.md'], { cwd: ROOT, encoding: 'utf8' })
  .split('\0')
  .filter(Boolean)

/** @returns {Map<string, string>} id -> declaring file:line */
function declaredIds() {
  const ids = new Map()
  if (!fs.existsSync(path.join(ROOT, AGENTS))) return ids
  const lines = fs.readFileSync(path.join(ROOT, AGENTS), 'utf8').split('\n')
  lines.forEach((line, index) => {
    const heading = /^#{2,4}\s+(\d+(?:\.\d+)*)(?:[.、\s]|$)/.exec(line)
    if (heading) ids.set(heading[1], `${AGENTS}:${index + 1}`)
    const item = /^\s*(?:[-*]|\d+[.)])\s+\*\*(\d+(?:\.\d+)+)/.exec(line)
    if (item) ids.set(item[1], `${AGENTS}:${index + 1}`)
  })
  return ids
}

const ids = declaredIds()

/** Explicit `<a id="x"></a>` anchors in AGENTS.md: symbolic, shift-proof refs. */
const anchors = new Set(
  [...fs.readFileSync(path.join(ROOT, AGENTS), 'utf8').matchAll(/<a id="([a-z0-9-]+)"><\/a>/g)].map((m) => m[1]),
)

const problems = []

function checkCitation(file, lineNo, raw, id) {
  if (!ids.has(id)) {
    problems.push(`${file}:${lineNo}: unresolved section reference ${raw}`)
  }
}

// 1+2: AGENTS.md section citations everywhere; bare §N.M inside AGENTS.md too.
for (const file of tracked) {
  const lines = fs.readFileSync(path.join(ROOT, file), 'utf8').split('\n')
  lines.forEach((line, index) => {
    const lineNo = index + 1
    for (const match of line.matchAll(/AGENTS(?:\.md)?\s*§\s*(\d+(?:\.\d+)?)/g)) {
      checkCitation(file, lineNo, match[0], match[1])
    }
    for (const match of line.matchAll(/AGENTS\.md#([a-z0-9-]+)/g)) {
      if (!anchors.has(match[1])) problems.push(`${file}:${lineNo}: unresolved anchor ${match[0]}`)
    }
    if (file === AGENTS) {
      for (const match of line.matchAll(/(?<![\w])§(\d+(?:\.\d+)?)/g)) {
        const before = line.slice(0, match.index)
        // `AGENTS.md §X` is already handled above; a bare `§X` that follows
        // another document's name belongs to THAT document, not AGENTS.md.
        if (/AGENTS(?:\.md)?\s*$/.test(before)) continue
        if (/\.md`?[^§]{0,40}$/.test(before)) continue
        checkCitation(file, lineNo, match[0], match[1])
      }
    }
  })
}

// 3: docs/… paths must exist.
const docPathRe = /(?:\(|`|\s)(docs\/[A-Za-z0-9_./-]+\.(?:md|html))/g
for (const file of tracked) {
  const lines = fs.readFileSync(path.join(ROOT, file), 'utf8').split('\n')
  lines.forEach((line, index) => {
    for (const match of line.matchAll(docPathRe)) {
      const target = match[1]
      if (FOREIGN_DOC_PATHS.has(target)) continue
      if (!fs.existsSync(path.join(ROOT, target))) {
        problems.push(`${file}:${index + 1}: missing file ${target}`)
      }
    }
  })
}

// Duplicate ids in AGENTS.md make references ambiguous.
const seen = new Map()
for (const [id, where] of ids) {
  const key = id
  if (seen.has(key)) problems.push(`${where}: duplicate section id §${key} (also ${seen.get(key)})`)
  else seen.set(key, where)
}

if (problems.length > 0) {
  console.error(`check-doc-refs: ${problems.length} problem(s)`)
  for (const problem of problems) console.error(`  ${problem}`)
  process.exit(1)
}

console.log(`check-doc-refs: OK (${ids.size} section ids, ${anchors.size} anchors, ${tracked.length} markdown files)`)
