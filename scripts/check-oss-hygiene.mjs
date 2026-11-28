#!/usr/bin/env node
/**
 * The one gate that any reviewer can run without DevEco, a device or a signing
 * account: is this repository still in a shape a stranger can accept?
 *
 * Why a separate script instead of more CI yaml: `.github/workflows/payload.yml`
 * only fires when `host/` or `scripts/` change, and the ArkTS checks need
 * DevEco Studio. Neither covers the failure modes that actually embarrass an
 * open-source repo on first contact — a committed key, a 200 MB blob in git
 * history, a README link that 404s, or a deleted CONTRIBUTING.md. Those are
 * cheap to check and cheap to run, so they run on every push.
 *
 * What this deliberately does NOT check:
 *   · ArkTS / hvigor / device behaviour — see `scripts/test.sh`;
 *   · licence compatibility of the payload — see `THIRD-PARTY-NOTICES.md`
 *     and `scripts/generate-sbom.mjs`;
 *   · commit sign-off of *past* commits — DCO is enforced at review time
 *     (see `.github/DCO.txt`), not by rewriting history.
 *
 * Usage:
 *   node scripts/check-oss-hygiene.mjs
 *   node scripts/check-oss-hygiene.mjs --verbose
 */
import { execFileSync } from 'node:child_process'
import { existsSync, readFileSync, statSync } from 'node:fs'
import { dirname, relative, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..')
const VERBOSE = process.argv.includes('--verbose')

const problems = []
const notes = []

function fail(check, message) {
  problems.push({ check, message })
}

function note(message) {
  notes.push(message)
}

// --------------------------------------------------------------- inventory

/** Tracked paths + sizes, from git rather than from the working tree: an
 *  untracked 2 GB `.build/` is not a repo problem, a committed one is. */
function trackedFiles() {
  const out = execFileSync('git', ['ls-files', '-z'], { cwd: ROOT, maxBuffer: 64 * 1024 * 1024 })
  return out
    .toString('utf8')
    .split('\0')
    .filter((path) => path.length > 0)
}

const tracked = trackedFiles()

// ------------------------------------------------------- 1. required files

// A SIG reviewer opens the repo root first. These are the files whose absence
// makes the project look abandoned or legally unusable; everything else is
// documentation depth, which `docs/OPEN-SOURCE-READINESS.md` scores instead.
const REQUIRED = [
  'LICENSE',
  'README.md',
  'CONTRIBUTING.md',
  'CODE_OF_CONDUCT.md',
  'GOVERNANCE.md',
  'SECURITY.md',
  'TRADEMARK.md',
  'CHANGELOG.md',
  'THIRD-PARTY-NOTICES.md',
  '.github/CODEOWNERS',
  '.github/DCO.txt',
  '.github/PULL_REQUEST_TEMPLATE.md',
  '.github/ISSUE_TEMPLATE/bug_report.md',
  '.github/ISSUE_TEMPLATE/feature_request.md',
  '.github/ISSUE_TEMPLATE/config.yml',
]

for (const path of REQUIRED) {
  if (!tracked.includes(path)) fail('required-files', `缺少 ${path}`)
}

// ------------------------------------------------- 2. never-commit material

// Each pattern is a real incident class, not a guess: `.api-key` is the live
// model credential, `.git-token` the git credential, the two `build-profile`
// variants carry store/key passwords, and `secrets.json` is the rawfile
// fallback for self-builds.
const FORBIDDEN = [
  { pattern: /(^|\/)\.api-key$/, why: '模型密钥' },
  { pattern: /(^|\/)\.git-token$/, why: 'git 凭据' },
  { pattern: /(^|\/)secrets\.json$/, why: 'API Key 回退文件' },
  { pattern: /(^|\/)build-profile\.signing\.json5$/, why: '调试签名材料' },
  { pattern: /(^|\/)build-profile\.release\.json5$/, why: '发布签名材料' },
  { pattern: /\.(p7b|p12|cer|csr)$/, why: '证书材料' },
  { pattern: /(^|\/)\.deveco-cli-path$/, why: '本机绝对路径' },
  { pattern: /(^|\/)local\.properties$/, why: '本机 SDK 路径' },
  { pattern: /(^|\/)agconnect-services\.json$/, why: 'AGC client_secret' },
  { pattern: /(^|\/)dsh-payload\.zip$/, why: '构建产物（走 Release）' },
  { pattern: /(^|\/)oh_modules\//, why: '依赖安装目录' },
]

for (const path of tracked) {
  for (const rule of FORBIDDEN) {
    if (rule.pattern.test(path)) fail('forbidden-path', `${path}（${rule.why}）不该进 git`)
  }
}

// A committed key is worse than a committed blob: it is already spent. This is
// a shape check, not a scanner — it catches the formats this project actually
// handles (DeepSeek/OpenAI-style `sk-…`, GitHub `ghp_…`) in text files only.
const SECRET_SHAPES = [
  { pattern: /\bsk-[A-Za-z0-9]{20,}/, why: 'sk- 形式密钥' },
  { pattern: /\bgh[pousr]_[A-Za-z0-9]{30,}/, why: 'GitHub token' },
  { pattern: /-----BEGIN (RSA |EC )?PRIVATE KEY-----/, why: '私钥' },
]

const TEXT_EXT = /\.(md|mjs|cjs|js|ts|ets|json5?|ya?ml|sh|txt|html|css)$/
for (const path of tracked) {
  if (!TEXT_EXT.test(path)) continue
  const full = resolve(ROOT, path)
  if (!existsSync(full) || statSync(full).size > 512 * 1024) continue
  const text = readFileSync(full, 'utf8')
  for (const rule of SECRET_SHAPES) {
    if (rule.pattern.test(text)) fail('secret-shape', `${path} 含疑似${rule.why}`)
  }
}

// ------------------------------------------- 3a. tracked files stay unsigned
//
// `scripts/deploy.sh` injects signing material into `build-profile.json5` and
// restores it through a trap. A killed build (or two sessions deploying at
// once) can leave the injected version behind — which is how a plaintext
// `keyPassword` almost reached a commit on 2026-11-28. The trap cannot cover
// `kill -9`, so the gate checks the tracked file's *content*: an empty
// `signingConfigs` array is the only acceptable state.
{
  const trackedProfile = tracked.find(path => /(^|\/)build-profile\.json5$/.test(path))
  if (trackedProfile && existsSync(trackedProfile)) {
    const text = readFileSync(trackedProfile, 'utf8')
    if (/signingConfigs\s*:\s*\[\s*\{/.test(text)) {
      fail('signing-leftover', `${trackedProfile} 含注入的签名配置（deploy.sh 未还原）；提交前先 git checkout -- ${trackedProfile}`)
    }
    if (/keyPassword\s*:/.test(text)) {
      fail('signing-leftover', `${trackedProfile} 含 keyPassword 明文`)
    }
  }
}

// ------------------------------------------------------------ 3. blob sizes

// 20 MB: comfortably above the largest legitimate asset (the bundled pybot
// model, 12.3 MB) and far below anything that would make a clone painful.
const MAX_TRACKED_BYTES = 20 * 1024 * 1024
for (const path of tracked) {
  const full = resolve(ROOT, path)
  if (!existsSync(full)) continue
  const size = statSync(full).size
  if (size > MAX_TRACKED_BYTES) {
    fail('blob-size', `${path} = ${(size / 1024 / 1024).toFixed(1)} MB（上限 20 MB）`)
  }
}

// ------------------------------------------------------ 4. relative links

// Only the entry documents. `docs/` holds 40+ design notes whose cross-links
// drift by design; gating those would train people to ignore the check.
const LINK_CHECKED = [
  'README.md',
  'CONTRIBUTING.md',
  'GOVERNANCE.md',
  'SECURITY.md',
  'CODE_OF_CONDUCT.md',
  'TRADEMARK.md',
  'docs/OPEN-SOURCE-READINESS.md',
  'docs/OPEN-SOURCE-STRATEGY.md',
  'docs/PLUGIN-SDK.md',
]

const LINK = /\[[^\]]*\]\(([^)\s]+)(?:\s+"[^"]*")?\)/g
for (const path of LINK_CHECKED) {
  const full = resolve(ROOT, path)
  if (!existsSync(full)) {
    fail('links', `缺少被检查的文档 ${path}`)
    continue
  }
  const text = readFileSync(full, 'utf8')
  let checked = 0
  for (const match of text.matchAll(LINK)) {
    const target = match[1]
    if (/^(https?:|mailto:|#)/.test(target)) continue
    const clean = target.split('#')[0]
    if (clean.length === 0) continue
    checked += 1
    const resolved = resolve(dirname(full), clean)
    if (!existsSync(resolved)) {
      fail('links', `${path} → ${target}（文件不存在）`)
    }
  }
  if (VERBOSE) note(`${path}: ${checked} 个相对链接`)
}

// ---------------------------------------------------------------- report

console.log(`检查 ${tracked.length} 个受版本控制的文件`)

if (problems.length === 0) {
  console.log('✓ 开源卫生检查通过')
  if (VERBOSE) for (const line of notes) console.log(`  · ${line}`)
  process.exit(0)
}

for (const { check, message } of problems) {
  console.log(`  ✗ [${check}] ${message}`)
}
console.log(`\n${problems.length} 项未通过`)
process.exit(1)
