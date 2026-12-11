#!/usr/bin/env node
/**
 * real-device-verify.mjs —— 真机卡片渲染的自动验证（2026-12-04 01:1x）
 *
 * 为什么要有它：
 *   端到端闭环的最后一米是「卡片在真机上显示的对不对」。
 *   之前这一步靠**人看截图**——不是自动化，也不可复跑。
 *   这个脚本把它变成：读 state.json → 触发刷新 → 截图 → OCR → **语义比对**。
 *
 * 比对的不是「字面完全相等」（OCR 会丢空格、把 `…` 读成 `.`），而是**关键语义块**：
 *   state.json 的 summary 里有哪些「场景词」（一直待着 / 在家 / 可能睡了 / Wi-Fi / 电量最低 N%），
 *   OCR 出来的卡片文字里**必须能全部找到**。
 *
 * 用法：
 *   node scripts/real-device-verify.mjs              # 完整验证
 *   node scripts/real-device-verify.mjs --no-shot    # 用最近一张截图（不重新截）
 *   node scripts/real-device-verify.mjs --json       # 机器可读
 *
 * 边界：
 *   - 只读设备（state.json 读、截图），不改任何东西。
 *   - OCR 失败/设备离线 → exit 1，**不假装成功**。
 *   - 卡片截断是设计（2×2 只显示前 2 行），所以只要求「前 2 行能显示的词」命中。
 */

import { execFileSync } from 'node:child_process'
import { readFileSync, existsSync } from 'node:fs'
import { resolveDevice } from './lib/hong-device.mjs'

const HDC = '/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc'
// 序列号不进仓库：SHOT_DEV 优先，否则选「装了 HarmonyGo」的那台在线设备（见 lib/hong-device.mjs）。
const DEVICE = process.env.SHOT_DEV ?? resolveDevice()?.serial ?? ''
const STATE = '/data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files/dsh-home/widget/state.json'
const DEVICE_SHOT = '/data/local/tmp/verify.jpeg'
const LOCAL_SHOT = '/tmp/real-device-verify.jpeg'
const OCR_SCRIPT = '/Users/apple/大肥鱼/scripts/read-image.sh'
const BUNDLE = 'com.qtepp.harmonygo'

const DIAG_CHAIN = '/data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files/dsh-home/diag/chain.jsonl'
const DIAG_ERRORS = '/data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files/dsh-home/diag/prompt-errors.jsonl'

const args = process.argv.slice(2)
const flag = (n) => args.includes(n)

function sh(cmd, argv, opts = {}) {
  return execFileSync(cmd, argv, { encoding: 'utf8', timeout: 60_000, ...opts })
}

/** 读设备上的 state.json；读不到抛（不回落）。 */
function readState() {
  const raw = sh(HDC, ['-t', DEVICE, 'shell', `cat ${STATE} 2>/dev/null`]).trim()
  if (!raw) throw new Error(`读不到 ${STATE}（设备离线或路径变了）`)
  const parsed = JSON.parse(raw)
  if (typeof parsed.summary !== 'string') throw new Error('state.json 里没有 summary 字段')
  return parsed
}

/**
 * 读设备上的 jsonl（不存在返回 []，不是错误）。
 * 2026-12-04 04:3x 加：把**链路**和**prompt 失败**并进同一个验证命令，
 * 这样「按一次发送」之后跑一条命令就能验完所有环。
 */
function readJsonl(path) {
  const raw = sh(HDC, ['-t', DEVICE, 'shell', `cat ${path} 2>/dev/null`]).trim()
  if (!raw) return []
  const out = []
  for (const line of raw.split('\n')) {
    const t = line.trim()
    if (!t) continue
    try {
      const parsed = JSON.parse(t)
      if (parsed !== null && typeof parsed === 'object') out.push(parsed)
    } catch {
      // 坏行跳过（和鸿的 readRecentEvents 同策略）
    }
  }
  return out
}

/**
 * 分析链路完整性。
 * 判据：每个 `prompt-start` 后面必须有配对的 `prompt-done` / `prompt-failed`。
 * 有悬空 → `stuck: true`（这是真 bug，链路卡死在中间）。
 */
function analyzeChain(rows) {
  const stages = rows.map((r) => String(r.stage ?? ''))
  const counts = {}
  for (const s of stages) counts[s] = (counts[s] ?? 0) + 1
  let pending = null
  let starts = 0
  let paired = 0
  for (const r of rows) {
    const stage = String(r.stage ?? '')
    if (stage === 'prompt-start') {
      if (pending !== null) {
        pending = String(r.at ?? '')
      } else {
        pending = String(r.at ?? '')
      }
      starts++
    } else if (stage === 'prompt-done' || stage === 'prompt-failed') {
      if (pending !== null) {
        paired++
        pending = null
      }
    }
  }
  return {
    total: rows.length,
    stages: counts,
    starts,
    paired,
    stuck: starts > paired,
    // 最近 8 条（给人看）
    tail: rows.slice(-8).map((r) => ({ at: r.at, stage: r.stage, detail: String(r.detail ?? '').slice(0, 80) })),
  }
}

/** 触发一次卡片刷新（回前台 → 采集 → publish），然后截图拉到本地。 */
function takeShot(dest) {
  sh(HDC, ['-t', DEVICE, 'shell', `snapshot_display -f ${DEVICE_SHOT}`])
  sh(HDC, ['-t', DEVICE, 'file', 'recv', DEVICE_SHOT, dest])
  if (!existsSync(dest)) throw new Error(`截图没拉到：${dest}`)
  return dest
}

/**
 * 回到「有卡片的主屏」并截图。
 *
 * 2026-12-04 03:0x 修：原来只按一次 `Home` 就截图，**实测会落在「应用抽屉」页**
 * （截图里全是 支付宝/WPS/招商银行…），OCR 必然找不到卡片 —— 这不是卡片坏了，是**没回到主屏**。
 * 现在：按 Home → 截图 → OCR 检查有没有卡片标题 `HarmonyGo`；没有就按 Back（退出抽屉）重试，最多 3 次。
 * **最后仍不含 `HarmonyGo` 就抛错**（不拿「抽屉页」冒充「卡片页」）。
 */
function refreshAndShot() {
  // aa start 会触发 onForeground → collectSceneQuietly → publish
  sh(HDC, ['-t', DEVICE, 'shell', `aa start -a EntryAbility -b ${BUNDLE} >/dev/null 2>&1`])
  sh(HDC, ['-t', DEVICE, 'shell', 'sleep 5'])

  const probe = '/tmp/real-device-probe.jpeg'
  // 2026-12-04 09:1x：**页感知**。
  // 起因：我单按一次 Home 截图，主屏上没有卡片 → 差点报「卡片被卸载弄丢了」。
  // 真相是 launcher 有多个主屏页，Home 落在了另一页（截图里能看到页指示点）。
  // **「这一页没有」不等于「没有」**——所以这里把「翻页找」显式做进来：
  //   Home → 查本页 → 没有就向左滑（下一页）→ 再查 → 最多 3 页。
  const CARD_PROBE = '内容更新于'   // 卡片独有文案（应用页没有）
  for (let attempt = 0; attempt < 3; attempt++) {
    // 第 0 次按 Home；后续先按 Back（从应用抽屉退回主屏）再按 Home
    if (attempt > 0) {
      sh(HDC, ['-t', DEVICE, 'shell', 'uitest uiInput keyEvent Back >/dev/null 2>&1'])
      sh(HDC, ['-t', DEVICE, 'shell', 'sleep 1'])
    }
    sh(HDC, ['-t', DEVICE, 'shell', 'uitest uiInput keyEvent Home >/dev/null 2>&1'])
    sh(HDC, ['-t', DEVICE, 'shell', 'sleep 3'])

    // 在这一页的 3 个可能位置找卡片：本页 → 翻 2 页。
    // 2026-12-04 09:2x 修：**必须双向翻**。
    // 原来 3 次 attempt 都按 Home 回原位、只往「下一页」翻 → **三次探索的是同一批页**，
    // 卡片若在 Home 左边那一页（实测存在「小艺发现」这种页）就永远找不到。
    // 现在：偶数 attempt 往右翻（下一批页），奇数 attempt 往左翻（上一批页）。
    const dir = attempt % 2 === 0 ? 'next' : 'prev'
    for (let page = 0; page < 3; page++) {
      if (page > 0) {
        const swipe = dir === 'next'
          ? 'uitest uiInput swipe 1200 1280 240 1280 300 >/dev/null 2>&1'   // 右→左 = 下一页
          : 'uitest uiInput swipe 240 1280 1200 1280 300 >/dev/null 2>&1'   // 左→右 = 上一页
        sh(HDC, ['-t', DEVICE, 'shell', swipe])
        sh(HDC, ['-t', DEVICE, 'shell', 'sleep 2'])
      }
      takeShot(probe)
      const probeText = ocr(probe)
      if (probeText.includes(CARD_PROBE)) {
        sh('cp', [probe, LOCAL_SHOT])
        return LOCAL_SHOT
      }
    }
  }
  throw new Error('按 Home 3 次 × 翻 3 页仍未找到带 HarmonyGo 卡片的主屏（可能停在应用抽屉/锁屏，或卡片被移除）')
}

/** 对截图跑 OCR，返回纯文本。 */
function ocr(path) {
  if (!existsSync(OCR_SCRIPT)) throw new Error(`OCR 脚本不存在：${OCR_SCRIPT}`)
  return sh('bash', [OCR_SCRIPT, path])
}

/** 去掉 OCR/原文的噪声：空白、全角半角、常见标点差异。 */
function normalize(s) {
  return String(s)
    .replace(/\s+/g, '')
    .replace(/[，,。.、：:]/g, '')
    .replace(/[…\.]+/g, '')
    .replace(/[「」『』""'']/g, '')
}

/**
 * 从 summary 里抽出「必须验证的语义块」。
 *
 * 2026-12-04 13:5x 修（两次迭代，都是实测驱动的）：
 *   ① 原来取「前 3 个逗号段」——摘要变长时必错：段本身 20+ 字，卡片显示不了，永远「缺」。
 *   ② 改成「按字符预算累加段」——仍然不稳：卡片能显示多少字**取决于内容**（场景摘要能放 2 行 ≈23 字，
 *      模型答案只放 1 行 ≈12 字）。
 *
 * **最终判据：卡片显示的是 summary 的「前缀」，所以验证前缀，不验证逗号段。**
 * 实测（2026-12-04 05:47，真机截图 OCR）：
 *   summary = `想帮你记，但「关键进展」具体是什么我手上没有——…`
 *   卡片   = `想帮你记，但「关键进展」`  ← **前 12 个字符**
 * 取规范化后的前 10 个字符：够长（能证明不是巧合）、够短（场景摘要和长答案都能覆盖）。
 *
 * `normalize()` 会剥掉 `「」` 等标点，所以 OCR 那边同样归一后一定匹配。
 */
const CARD_PREFIX_CHARS = 10

function requiredTokens(summary) {
  const whole = normalize(summary)
  if (whole.length === 0) return []
  // 摘要本身短于预算 → 整个都要出现在卡片上
  if (whole.length <= CARD_PREFIX_CHARS) return [whole]
  // 否则验证前 N 个字符
  return [whole.slice(0, CARD_PREFIX_CHARS)]
}


function main() {
  if (!DEVICE) {
    console.error('未验  没有可用设备：SHOT_DEV 未设，`hdc list targets` 里也没有装着 HarmonyGo 的设备')
    process.exit(1)
  }
  const result = { ok: false, device: DEVICE, checkedAt: new Date().toISOString(), steps: [] }

  try {
    // ① 数据层
    const state = readState()
    result.summary = state.summary
    result.steps.push({ step: 'read-state', ok: true, detail: `summary 长度 ${state.summary.length}` })

    // ①b 链路 + prompt 失败（不需要截图，先读）
    const chainRows = readJsonl(DIAG_CHAIN)
    const chain = analyzeChain(chainRows)
    const promptErrors = readJsonl(DIAG_ERRORS)
    result.chain = chain
    result.promptErrors = { count: promptErrors.length, last: promptErrors.length ? String(promptErrors[promptErrors.length - 1].message ?? '').slice(0, 200) : null }
    result.steps.push({
      step: 'chain',
      ok: !chain.stuck,
      detail: chain.total === 0
        ? '还没有链路记录（从没发过消息）'
        : `${chain.total} 条 · prompt ${chain.paired}/${chain.starts} 对已收敛${chain.stuck ? ' · 有悬空（卡死）' : ''}`,
    })

    // ② 渲染层
    const shot = flag('--no-shot') ? LOCAL_SHOT : refreshAndShot()
    if (!existsSync(shot)) throw new Error(`没有截图可验证：${shot}`)
    result.screenshot = shot
    result.steps.push({ step: 'screenshot', ok: true, detail: shot })

    // ③ OCR
    const text = ocr(shot)
    result.ocrText = text
    result.steps.push({ step: 'ocr', ok: true, detail: `${text.split('\n').length} 行文字` })

    // ④ 语义比对
    const normalizedOcr = normalize(text)
    const tokens = requiredTokens(state.summary)
    const missing = tokens.filter((t) => !normalizedOcr.includes(t))
    result.tokens = tokens
    result.missing = missing
    result.steps.push({
      step: 'compare',
      ok: missing.length === 0,
      detail: missing.length === 0 ? `${tokens.length} 个语义块全部命中` : `缺 ${JSON.stringify(missing)}`,
    })

    // 2026-12-04 04:3x：`ok` 现在要求「渲染对」**且**「链路不卡死」。
    // 但链路为空不算失败（从没发过消息）——那是 UNVERIFIED 的事，不是 FAIL。
    result.ok = missing.length === 0 && !chain.stuck

    if (flag('--json')) {
      console.log(JSON.stringify(result, null, 2))
    } else {
      console.log(`设备 ${DEVICE}`)
      console.log(`数据层 summary: ${state.summary}`)
      console.log(`截图: ${shot}`)
      console.log(`OCR 关键行:`)
      for (const line of text.split('\n').filter((l) => l.includes('过去') || l.includes('小时') || l.includes('在家') || l.includes('Wi-Fi') || l.includes('更新于'))) {
        console.log(`  ${line}`)
      }
      console.log('')
      console.log('链路（diag/chain.jsonl）：')
      if (chain.total === 0) {
        console.log('  （还没有记录——从没在这个版本上发过消息）')
      } else {
        console.log(`  共 ${chain.total} 条 · 阶段分布 ${JSON.stringify(chain.stages)}`)
        console.log(`  prompt 收敛：${chain.paired}/${chain.starts}${chain.stuck ? '  ✗ 有悬空' : '  ✓'}`)
        for (const t of chain.tail) {
          console.log(`  [${t.at}] ${t.stage} ${t.detail}`)
        }
      }
      if (result.promptErrors.count > 0) {
        console.log(`  prompt 失败 ${result.promptErrors.count} 条 · 最近：${result.promptErrors.last}`)
      }
      console.log('')
      if (result.ok) {
        console.log(`✓ 真机渲染验证通过：${tokens.length} 个语义块全部命中`)
        console.log(`  ${tokens.map((t) => JSON.stringify(t)).join(' / ')}`)
      } else {
        console.log(`✗ 真机渲染验证失败：缺 ${JSON.stringify(missing)}`)
        console.log(`  期望包含: ${JSON.stringify(tokens)}`)
      }
    }
    process.exit(result.ok ? 0 : 1)
  } catch (err) {
    result.error = err instanceof Error ? err.message : String(err)
    if (flag('--json')) {
      console.log(JSON.stringify(result, null, 2))
    } else {
      console.error(`✗ ${result.error}`)
    }
    process.exit(1)
  }
}

main()
