/**
 * ChainLog —— 端到端链路追踪（2026-12-04 05:3x，B1）
 *
 * 起因：`docs/END-TO-END-CHAIN.md` 的断点 **B1**：
 *   `recordChain` 原来只在 `Index.ets` 里（private），所以链路只记到 `prompt-done`——
 *   **环 4（场景采集）和环 7（卡片推送）完全没有观测**。
 *   「一次请求走完」和「走完并推到了卡片」是两件事，但只看 `prompt-done` 分不出来。
 *
 * 抽成公共模块后，四个写者都能记：
 *   `Index`            → route / prompt-start / prompt-done / prompt-failed
 *   `EntryAbility`     → scene-collected（环 4）
 *   `WidgetState`      → widget-pushed（环 7）
 *
 * 边界：
 *   - **写完就扔，不读**——读取端是 `scripts/real-device-verify.mjs` / `e2e-acceptance.mjs`（本机）。
 *   - 失败只吞掉（链路是观测，不许影响主流程）。
 *   - `detail` 截断 400 字符：够定位，不塞爆台账。
 *   - **不写用户输入正文**（调用方负责传结构性信息，如 `local:greeting` / `1234ms`）。
 */

import { fileIo as fs } from '@kit.CoreFileKit'
import { common } from '@kit.AbilityKit'

/** 链路台账路径（和 Index 原来写的位置一致，不迁移历史数据）。 */
export function chainPath(context: common.Context): string {
  return `${context.filesDir}/dsh-home/diag/chain.jsonl`
}

/**
 * 追加一条链路记录。
 *
 * @param context 任意 Context（UIAbilityContext 或普通 Context 都可以，只要能拿 filesDir）
 * @param stage   阶段名（route / prompt-start / prompt-done / prompt-failed / scene-collected / widget-pushed）
 * @param detail  结构性细节（**不要放用户输入正文**）
 */
export function recordChain(context: common.Context | null, stage: string, detail: string): void {
  // 2026-12-04 05:4x：接受 null——`Index` 的 `this.context` 是 `UIAbilityContext | null`，
  // 每个调用点都写 `if (this.context === null) return` 太啰嗦，且漏一个就编译错。
  // **context 为空就静默丢弃**（链路是观测，不该因为拿不到 context 就中断主流程）。
  if (context === null || context === undefined) {
    return
  }
  try {
    const path = chainPath(context)
    const dir = `${context.filesDir}/dsh-home/diag`
    try {
      fs.mkdirSync(dir, true)
    } catch {
      // 已存在
    }
    const row = JSON.stringify({
      at: new Date().toISOString(),
      stage,
      detail: String(detail ?? '').slice(0, 400),
    })
    const f = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.APPEND)
    try {
      fs.writeSync(f.fd, row + '\n')
    } finally {
      fs.closeSync(f)
    }
  } catch {
    // 链路追踪失败不许影响主流程
  }
}
