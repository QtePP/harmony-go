import { InsightIntentExecutor, insightIntent } from '@kit.AbilityKit'
import { window } from '@kit.ArkUI'
import { hilog } from '@kit.PerformanceAnalysisKit'
import { QuickAskInbox } from '../model/QuickAskInbox'

const DOMAIN = 0x0000
const TAG = 'QuickAskExecutor'
const INTENT_NAME = 'HarmonyGoQuickAsk'

/**
 * Executor for the `HarmonyGoQuickAsk` insight intent (configuration-file
 * route, API 11+). The intent is declared in
 * `resources/base/profile/insight_intent.json` and bound to EntryAbility in
 * foreground mode, so the framework starts/raises the ability before calling
 * this method.
 *
 * The executor has exactly one job: take the sentence the system entry point
 * passed and drop it into `QuickAskInbox`. The page turns it into a composer
 * draft. Sending stays a user action.
 *
 * Parameter shape: the configuration-file route leaves parameter naming to the
 * caller, so the common aliases (`text`, `query`, `input`, `content`,
 * `sentence`) are all accepted, and `params`/`parameters` wrappers are
 * unwrapped once. Missing text is not an error: the ability is still raised
 * and the user can type.
 */
export default class QuickAskExecutor extends InsightIntentExecutor {
  async onExecuteInUIAbilityForegroundMode(
    name: string,
    param: Record<string, Object>,
    windowStage: window.WindowStage
  ): Promise<insightIntent.ExecuteResult> {
    const text = QuickAskExecutor.textOf(param)
    hilog.info(DOMAIN, TAG, 'intent %{public}s: text length %{public}d', name, text.length)
    if (text.length > 0) {
      QuickAskInbox.push(text)
    }
    return {
      code: 0,
      result: { accepted: text.length > 0 }
    }
  }

  /** Extract the sentence from the intent parameters (one wrapper level). */
  private static textOf(param: Record<string, Object> | undefined): string {
    if (param === undefined || param === null) {
      return ''
    }
    const direct = QuickAskExecutor.firstString(param, ['text', 'query', 'input', 'content', 'sentence'])
    if (direct.length > 0) {
      return direct
    }
    for (const key of ['params', 'parameters', 'data']) {
      const nested = param[key]
      if (typeof nested === 'object' && nested !== null) {
        const found = QuickAskExecutor.firstString(nested as Record<string, Object>,
          ['text', 'query', 'input', 'content', 'sentence'])
        if (found.length > 0) {
          return found
        }
      }
    }
    return ''
  }

  private static firstString(source: Record<string, Object>, keys: string[]): string {
    for (const key of keys) {
      const value = source[key]
      if (typeof value === 'string' && value.trim().length > 0) {
        return value.trim()
      }
    }
    return ''
  }
}
