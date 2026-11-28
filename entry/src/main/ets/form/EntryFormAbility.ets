import { FormExtensionAbility, formBindingData, formProvider, formInfo } from '@kit.FormKit'
import { Want } from '@kit.AbilityKit'
import { hilog } from '@kit.PerformanceAnalysisKit'
import { WidgetState } from '../common/WidgetState'

const DOMAIN = 0x0000
const TAG = 'EntryFormAbility'

/**
 * Provider for the 2×2 HarmonyGo status card.
 *
 * The card itself is a static ArkTS card, so every pixel it shows comes from
 * the binding data returned here. The data source is `WidgetState`, i.e. the
 * snapshot the app writes on each status transition (idle / running /
 * approval) under `dsh-home/widget/state.json`.
 *
 * Lifecycle:
 *   onAddForm      — remember the form id (so the app can push later) and
 *                    return the current snapshot;
 *   onUpdateForm   — system-triggered refresh; re-read the snapshot;
 *   onRemoveForm   — forget the id.
 *
 * The form is configured with `updateEnabled: false`, so no timer refresh
 * happens; only the app's explicit `formProvider.updateForm` calls refresh it.
 */
export default class EntryFormAbility extends FormExtensionAbility {
  onAddForm(want: Want): formBindingData.FormBindingData {
    try {
      const id = this.formIdOf(want)
      if (id.length > 0) {
        WidgetState.registerForm(this.context, id)
      }
      hilog.info(DOMAIN, TAG, 'form added: %{public}s', id)
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'onAddForm: %{public}s', String(error))
    }
    return WidgetState.dataFor(this.context)
  }

  onUpdateForm(formId: string, wantParams?: Record<string, Object>): void {
    try {
      formProvider.updateForm(formId, WidgetState.dataFor(this.context)).catch((error: Error) => {
        hilog.warn(DOMAIN, TAG, 'updateForm failed: %{public}s', error.message)
      })
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'onUpdateForm: %{public}s', String(error))
    }
  }

  onRemoveForm(formId: string): void {
    try {
      WidgetState.unregisterForm(this.context, formId)
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'onRemoveForm: %{public}s', String(error))
    }
  }

  /** The form identity the system passes on the add-form want. */
  private formIdOf(want: Want): string {
    const params = want.parameters
    if (params === undefined) {
      return ''
    }
    const raw = params[formInfo.FormParam.IDENTITY_KEY]
    return typeof raw === 'string' ? raw : ''
  }
}
