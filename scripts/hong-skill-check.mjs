#!/usr/bin/env node
/**
 * hong-skill-check.mjs — 校验一个技能是否合法（2026-11-29，技能市场的地基）
 *
 * 为什么需要：技能是「用户给鸿加能力」的唯一通道。放错一个字段，dsh 会**静默丢弃整个技能**
 * （`@deepseek-ai/dsh-skill-filesystem` README：「被拒绝的拼写或非布尔值会让整个 skill 随警告一起被丢弃，
 * 而不会静默允许某个接口」）—— 也就是说，用户会以为装了，实际没生效。这个脚本把那种沉默变成报错。
 *
 * 用法：
 *   node scripts/hong-skill-check.mjs <skill目录或SKILL.md或<name>.md>
 *   node scripts/hong-skill-check.mjs --all <skills根目录>
 *   node scripts/hong-skill-check.mjs --json <路径>
 *
 * 退出码：0 = 合法；1 = 不合法；2 = 路径不存在
 *
 * 依据：`<payload>/node_modules/@deepseek-ai/dsh-skill-filesystem/README.zh.md` 的「skill 格式」一节
 */
import { readFileSync, existsSync, statSync, readdirSync } from 'node:fs'
import { join, basename, dirname } from 'node:path'

const args = process.argv.slice(2)
const json = args.includes('--json')
const all = args.includes('--all')
const targets = args.filter((a) => !a.startsWith('--'))

if (!targets.length) {
  console.error('用法：node scripts/hong-skill-check.mjs <路径> | --all <skills根目录> [--json]')
  process.exit(2)
}

const NAME_RE = /^[a-z0-9][a-z0-9-]*$/
const BOOLISH = new Set(['true', 'false', 'yes', 'no', 'on', 'off', '1', '0'])

/** 极简 YAML frontmatter 解析：只认 key: value（够校验用，不引依赖）。 */
function parseFrontmatter(text) {
  const m = /^---\r?\n([\s\S]*?)\r?\n---\r?\n?/.exec(text)
  if (!m) return { ok: false, error: '缺少 YAML frontmatter（文件必须以 --- 开头，到 --- 结束）', fields: {} }
  const fields = {}
  for (const raw of m[1].split(/\r?\n/)) {
    const line = raw.trimEnd()
    if (!line.trim() || line.trimStart().startsWith('#')) continue
    const kv = /^([A-Za-z][A-Za-z0-9_-]*)\s*:\s*(.*)$/.exec(line)
    if (!kv) return { ok: false, error: `frontmatter 行无法解析：${JSON.stringify(line)}`, fields }
    let value = kv[2].trim()
    // 去掉成对引号
    if ((value.startsWith('"') && value.endsWith('"')) || (value.startsWith("'") && value.endsWith("'"))) {
      value = value.slice(1, -1)
    }
    fields[kv[1]] = value
  }
  return { ok: true, fields }
}

/** 校验一个 skill 文件（SKILL.md 或 <name>.md）。 */
function checkFile(file) {
  const problems = []
  const warnings = []
  let text = ''
  try {
    text = readFileSync(file, 'utf8')
  } catch (err) {
    return { file, ok: false, problems: [`读不到文件：${err.message}`], warnings, name: null }
  }

  const fm = parseFrontmatter(text)
  if (!fm.ok) {
    return { file, ok: false, problems: [fm.error], warnings, name: null }
  }
  const f = fm.fields

  // 必填
  if (!f.name) problems.push('缺少必填字段 name')
  if (!f.description) problems.push('缺少必填字段 description')

  // name 规范
  const expected = basename(dirname(file)) === basename(file) ? null : basename(dirname(file))
  if (f.name) {
    if (!NAME_RE.test(f.name)) {
      problems.push(`name「${f.name}」不合规：只能用小写字母/数字/连字符，且以字母数字开头`)
    }
    // 目录 bundle 时，name 必须和目录名一致（dsh 按目录名索引）
    if (expected && expected !== f.name) {
      problems.push(`name「${f.name}」与目录名「${expected}」不一致（dsh 按目录名索引）`)
    }
  }

  // description 质量（不是硬错，是警告——它决定模型会不会选这个技能）
  if (f.description && f.description.length < 20) {
    warnings.push(`description 太短（${f.description.length} 字）：它是模型选择技能的唯一依据，建议写清「什么时候用」`)
  }
  if (f.description && f.description.length > 400) {
    warnings.push(`description 偏长（${f.description.length} 字）：会占用目录预算，建议压到 400 字内`)
  }

  // 布尔字段拼写（dsh 会因拼错丢掉整个 skill）
  for (const key of ['disable-model-invocation', 'user-invocable']) {
    if (f[key] !== undefined && !BOOLISH.has(String(f[key]).toLowerCase())) {
      problems.push(`${key} 的值「${f[key]}」不是布尔：只接受 true/false/yes/no/on/off/1/0（拼错会让 dsh 丢掉整个技能）`)
    }
  }

  // 正文
  const body = text.replace(/^---\r?\n[\s\S]*?\r?\n---\r?\n?/, '').trim()
  if (body.length < 30) {
    warnings.push(`正文只有 ${body.length} 字：技能正文会作为指令交给模型，太短可能没用`)
  }

  return { file, ok: problems.length === 0, problems, warnings, name: f.name ?? null, description: f.description ?? null }
}

/** 展开路径：目录 → 找 SKILL.md 或 <目录名>.md；--all → 遍历子目录。 */
function expand(target) {
  if (!existsSync(target)) return { error: `路径不存在：${target}` }
  const st = statSync(target)
  if (st.isFile()) return { files: [target] }
  const bundle = join(target, 'SKILL.md')
  if (existsSync(bundle)) return { files: [bundle] }
  const flat = join(target, `${basename(target)}.md`)
  if (existsSync(flat)) return { files: [flat] }
  // 当作 skills 根目录处理
  const files = []
  for (const entry of readdirSync(target)) {
    const p = join(target, entry)
    let s
    try { s = statSync(p) } catch { continue }
    if (s.isFile() && entry.endsWith('.md')) { files.push(p); continue }
    if (s.isDirectory()) {
      const b = join(p, 'SKILL.md')
      if (existsSync(b)) files.push(b)
    }
  }
  return { files }
}

const results = []
for (const target of targets) {
  const ex = expand(target)
  if (ex.error) {
    if (json) results.push({ target, ok: false, problems: [ex.error], warnings: [] })
    else console.error(`✗ ${ex.error}`)
    continue
  }
  for (const file of ex.files) results.push(checkFile(file))
}

if (json) {
  console.log(JSON.stringify({ results, ok: results.every((r) => r.ok) }, null, 2))
} else {
  if (!results.length) {
    console.error('没找到任何 skill（目录里既没有 SKILL.md 也没有 *.md）')
    process.exit(1)
  }
  for (const r of results) {
    console.log(`${r.ok ? '✓' : '✗'} ${r.name ? `${r.name} ` : ''}${r.file}`)
    for (const p of r.problems) console.log(`    ✗ ${p}`)
    for (const w of r.warnings) console.log(`    ⚠ ${w}`)
  }
  const bad = results.filter((r) => !r.ok).length
  console.log('')
  console.log(bad === 0 ? `全部合法（${results.length} 个）` : `${bad}/${results.length} 个不合法`)
}

process.exit(results.every((r) => r.ok) ? 0 : 1)
