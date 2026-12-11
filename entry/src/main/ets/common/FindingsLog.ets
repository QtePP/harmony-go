/**
 * FindingsLog —— 执行结论回流（2026-12-04 07:0x，B4）
 *
 * 起因：`docs/END-TO-END-CHAIN.md` 的断点 **B4**：
 *   **环 5「结论回流」和环 6「记忆合并」在鸿上完全没有写端。**
 *   一轮结束后「这一轮得出了什么」只到三处：聊天落盘（`Index.ets`）、卡片一行、耗时。
 *   同一件事问第二次时，第一次的结论只能靠模型重算。
 *
 * `memory-flow.mjs`（本机）早就有 `returnFindings` / `mergeFindings` 且测试全过，
 * **但鸿上没有对应物**——这就是「库通了 ≠ 产品通了」的第三个例子（前两个是 intent-router / dag）。
 *
 * 这个文件补写端：一轮结束把结论落成 `dsh-home/memory/findings/f-*.json`，
 * 形状**对齐 `memory-flow.mjs:211-220`**，以便：
 *   ① 未来的读端可以直接 `listFindings()` 同款逻辑解析；
 *   ② 有需要时能把鸿的 findings 汇进本机的 `mergeFindings`（同一份形状 = 可搬运）。
 *
 * 边界（重要）：
 *   - **只写结论，不搬运原文**。`refs` 只是 sessionId 指针，原始对话留在 `sessions/`。
 *   - 结论摘要要脱敏：走 `WidgetState.sanitize` 同款（40 字符 + 去敏感），**不写 prompt 正文**。
 *   - 写失败只吞掉（回流是观测，不许影响主流程）。
 */

import { fileIo as fs } from '@kit.CoreFileKit'
import { common } from '@kit.AbilityKit'

/** 一条回流结论的形状——对齐 `memory-flow.mjs:211-220` 的 `record`。 */
export interface FindingRecord {
  /** ISO 时间戳 */
  at: string
  /** 子区 id：鸿上就是 sessionId */
  childId: string
  childName: string
  /** 父区 id：鸿上是设备本机 */
  parentId: string
  parentName: string
  /** **结论摘要**（脱敏后 ≤120 字符），不是原文 */
  summary: string
  /** 指针列表：sessionId / 记忆 id，**不是原文** */
  refs: string[]
  /** 这一轮是否成功（失败也要回流——「失败」本身是结论） */
  ok: boolean
}

/** `dsh-home/memory/findings/` —— 和本机 `memory-flow` 同名列，便于未来合并。 */
export function findingsDir(context: common.Context): string {
  return `${context.filesDir}/dsh-home/memory/findings`
}

/** 文件名安全段（和 `memory-flow.mjs` 的 `safeSegment` 同规则）。 */
function safeSegment(text: string): string {
  const cleaned = String(text ?? '').replace(/[^a-zA-Z0-9._-]/g, '_').slice(0, 64)
  return cleaned.length > 0 ? cleaned : 'x'
}

/**
 * 写一条结论回流。
 *
 * @returns 写成功的文件路径；失败返回空串（**不抛**，回流不许中断主流程）
 */
export function recordFinding(context: common.Context | null, finding: FindingRecord): string {
  if (context === null || context === undefined) {
    return ''
  }
  try {
    const dir = findingsDir(context)
    try {
      fs.mkdirSync(dir, true)
    } catch {
      // 已存在
    }
    const stamp = finding.at.replace(/[^0-9A-Za-z]/g, '')
    const rand = Math.floor(Math.random() * 1679616).toString(36)
    const name = `f-${stamp}-${safeSegment(finding.childId)}-${rand}.json`
    const path = `${dir}/${name}`
    const f = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC)
    try {
      fs.writeSync(f.fd, JSON.stringify(finding, null, 2) + '\n')
    } finally {
      fs.closeSync(f)
    }
    return path
  } catch {
    return ''
  }
}

/**
 * 把 findings 汇成一份 `_summary.md`（对齐 `memory-flow.mjs` 的 `mergeFindings` 产物名）。
 *
 * **每次调用都重算全部 findings**（append-only 的 findings 不被消费），
 * 所以幂等判据是「两次内容相同」，不是「第二次没东西可做」——
 * 这正是 2026-12-04 01:2x 在 `loop-closure.test.mjs` 里踩过并纠正的那条。
 *
 * @returns 写成功的路径；没有 findings 或失败返回空串
 */
export function mergeFindings(context: common.Context | null): string {
  if (context === null || context === undefined) {
    return ''
  }
  try {
    const dir = findingsDir(context)
    // 2026-12-04 14:2x 修：**必须最新在前**。
    // 文件名是 `f-<ISO时间戳>-<sessionId>-<rand>.json`，升序 = **最旧在前**；
    // 而读端插件只注入 `_summary.md` 的**前 40 行**——
    // 所以升序会让「最新的结论」被「最旧的结论」挤出注入窗口，**越用越差**。
    // 改成降序：最新结论永远在注入窗口里。
    const names = fs.listFileSync(dir)
      .filter((n: string) => n.startsWith('f-') && n.endsWith('.json'))
      .sort()
      .reverse()
    if (names.length === 0) {
      return ''
    }
    const rows: FindingRecord[] = []
    for (const n of names) {
      try {
        const text = fs.readTextSync(`${dir}/${n}`) as string
        rows.push(JSON.parse(text) as FindingRecord)
      } catch {
        // 坏文件跳过（和 memory-flow 的容错一致）
      }
    }
    if (rows.length === 0) {
      return ''
    }
    const lines: string[] = [
      '# 结论回流摘要（鸿 · 端侧）',
      '',
      `- 采样时刻：${new Date().toISOString()}（快照，不是结论）`,
      `- 回流条数：${rows.length}`,
      '',
      '> 这里只有「结论」；原始对话留在 `sessions/`，本文件不搬运、不覆盖。',
      '',
    ]
    for (const r of rows) {
      const mark = r.ok ? '✓' : '✗'
      lines.push(`## ${mark} [${r.at}] ${r.childName}（${r.childId}）`)
      lines.push('')
      lines.push(`- 结论：${r.summary}`)
      if (r.refs.length > 0) {
        lines.push(`  - 依据（指针）：${r.refs.join('、')}`)
      }
      lines.push('')
    }
    const path = `${dir}/_summary.md`
    const f = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC)
    try {
      fs.writeSync(f.fd, lines.join('\n'))
    } finally {
      fs.closeSync(f)
    }
    return path
  } catch {
    return ''
  }
}
