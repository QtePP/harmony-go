/**
 * SceneWorkAbility —— 后台周期性采集场景（2026-12-04 12:0x）
 *
 * 陈景翀 2026-12-03 20:44：「当前的情景场景还有端侧的用户的时空连续的数据是不是太少了 我们也没有存起来」
 * 目标第②项「让「点」更密（定时采集）」——**前台 5 分钟一条，但应用一进后台采集就停了。**
 * 实测（2026-12-04 04:00 体检）：场景流最后一次 `02:59:27`，**已 1 小时无新数据**（手机息屏）。
 *
 * **之前的目标文档里写「workScheduler 的 WorkInfo 无「每 N 分钟」字段（系统限制）」——这句是错的。**
 * 查 SDK（`@ohos.resourceschedule.workScheduler.d.ts:134`）：`repeatCycleTime?: number` 存在，
 * 注释「Repeat interval, in milliseconds」`@since 9`，配 `isRepeat: true` 即周期执行。
 *
 * **真限制是间隔下限 + 不保证执行**（多来源，诚实记录，未在本机实测）：
 *   - OpenHarmony 3.2 文档：**至少 20 分钟**
 *     https://raw.gitcode.com/openharmony/docs/raw/OpenHarmony-3.2-Release/en/application-dev/task-management/work-scheduler.md
 *   - HarmonyOS 5 多个问答：**至少 2 小时**（7200000ms）
 *     https://developer.huawei.com.cn/consumer/cn/forum/topic/0201230295146330346
 *   - 另有来源说实际可能被拖到 24–48 小时（按应用活跃度节流）
 *   **本机设备是 OpenHarmony-7.0.0.111，先按 20 分钟试**；`repeatCycleTime` 用一个常量便于调。
 *
 * 边界：
 *   - **只在 `onWorkStart` 里采一次就返回**（不阻塞系统调度），采完写一条 `chain` 的 `scene-collected`。
 *   - 采集失败只吞掉（后台任务失败不许崩）。
 *   - **不申请新权限**：`workScheduler.startWork` 不需要用户授权（它不是受保护权限）。
 */
import { hilog } from '@kit.PerformanceAnalysisKit'
import { common } from '@kit.AbilityKit'
import WorkSchedulerExtensionAbility from '@ohos.WorkSchedulerExtensionAbility'
import workScheduler from '@ohos.resourceschedule.workScheduler'
import { collectScene, writeScene, sceneSummary } from '../common/SceneCollector'
import { recordChain } from '../common/ChainLog'
import { WidgetState } from '../common/WidgetState'

const DOMAIN = 0x0000
const TAG = 'testTag'

export default class SceneWorkAbility extends WorkSchedulerExtensionAbility {
  onWorkStart(work: workScheduler.WorkInfo): void {
    const context = this.context as common.ExtensionContext
    try {
      hilog.info(DOMAIN, TAG, '后台场景采集开始（workId=%{public}d）', work.workId)
      recordChain(context, 'scene-collected', 'background-work')
      // 2026-12-04 12:0x 修：`collectScene` 的签名是 `(foreground: boolean)` **不是 context**——照抄 `EntryAbility.ets:71`。
      collectScene(false)
        .then((scene) => {
          try {
            writeScene(context, scene)
            const oneLine = sceneSummary(scene)
            if (oneLine.length > 0) {
              // **kind 传 'scene'** —— 和前台采集一致，不许顶掉 10 分钟内的答案行（B2 的仲裁规则）
              WidgetState.publish(context, 'idle', oneLine, 'scene')
              recordChain(context, 'widget-pushed', `background:${oneLine.slice(0, 40)}`)
            }
            hilog.info(DOMAIN, TAG, '后台场景采集完成：%{public}s', scene.motion.state)
          } catch (err) {
            hilog.warn(DOMAIN, TAG, '后台采集写入失败：%{public}s', JSON.stringify(err))
          }
        })
        .catch((err: Error) => {
          hilog.warn(DOMAIN, TAG, '后台采集失败：%{public}s', err.message)
        })
    } catch (err) {
      hilog.warn(DOMAIN, TAG, '后台采集异常：%{public}s', JSON.stringify(err))
    }
    // **不 stopWork**：这是周期性任务（`isRepeat: true`），stop 会取消后续周期。
    // 本次回调返回后系统按 `repeatCycleTime` 再叫我们。
  }

  onWorkStop(work: workScheduler.WorkInfo): void {
    hilog.info(DOMAIN, TAG, '后台场景采集结束（workId=%{public}d）', work.workId)
  }
}
