import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { abilityAccessCtrl, Permissions } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';
import { ShareInbox } from '../model/ShareInbox'
import { QuickAskInbox } from '../model/QuickAskInbox';
import { Notify } from '../common/Notify';
import { AppConfig } from '../common/AppConfig';
import { WidgetState } from '../common/WidgetState';
import { classifyLaunchSource } from '../common/LaunchSource';
import { collectScene, writeScene, sceneSummary, readRecentEvents, markForegroundStart, markForegroundEnd } from '../common/SceneCollector';
import { recordChain } from '../common/ChainLog';
import workScheduler from '@ohos.resourceschedule.workScheduler';
import { bestWindowSummary } from '../common/SceneAggregator';
import { NodeHost } from '../host/NodeHost';

const DOMAIN = 0x0000;
/** 2026-12-04 12:0x：后台场景采集的 workId（固定值 = 幂等，重复 startWork 不会重复排队）。 */
const SCENE_WORK_ID = 7801;
/**
 * 后台采集间隔。
 *
 * **2026-12-04 04:2x 本机实测（这是真数据，不是文档）**：
 *   20:01:47Z 注册 `scheduled:1200000ms` → **20:02:24Z 触发第一次**（约 37 秒后，首次不等周期）
 *   → 等到 20:22:40Z（+20 分钟）**仍只有 1 次** → **`repeatCycleTime` 设 20 分钟不会按 20 分钟重复**。
 *
 * 多来源说 HarmonyOS 5 的周期性任务下限是 **2 小时**（7200000ms），另有来源说实际会被节流到 24–48h。
 * **按实测把间隔设成 2 小时**：至少不是「设了 20 分钟却不知道它什么时候跑」。
 *
 * 诚实说明：**这条只能让「手机在后台时约每 2 小时记一个点」**，补不上 5 分钟粒度。
 * 真正的连续采样仍依赖「应用在前台」的 5 分钟定时器（`onForeground` 启动）。
 */
const SCENE_WORK_INTERVAL_MS = 2 * 60 * 60 * 1000;

export default class EntryAbility extends UIAbility {
  // 2026-12-03 20:5x：前台定时采集（每 5 分钟）——「时空连续」要密，不能只在用户打开应用时采一次。
  // 局限：`setInterval` 只在应用前台时跑；要后台也采需要 workScheduler（权限 + 耗电，另议）。
  private sceneTimerId: number = -1
  private static readonly SCENE_INTERVAL_MS = 5 * 60_000

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    // Appearance must be decided before the page exists: switching it later
    // rebuilds the window and blanks the ArkUI tree on this device.
    try {
      AppConfig.applyAppearanceAtBoot(this.context);
      AppConfig.applySpeechAtBoot(this.context);
    } catch (err) {
      hilog.error(DOMAIN, 'testTag', 'Failed to set colorMode. Cause: %{public}s', JSON.stringify(err));
    }
    this.captureShortcut(want);
    this.captureQuickAsk(want);
    this.recordAppOpen(want);
    // Share targets arrive through the want; plain launches reject inside.
    void ShareInbox.handleWant(want, this.context);
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onCreate');
    // 2026-12-03 18:2x：端侧场景采集（陈景翀「多多采集所有端侧数据」）。
    // **不 await**——采集要读传感器（~1 秒），不能拖慢启动。
    // 2026-12-04 00:0x：位置权限请求**从 onCreate 移到 onWindowStageCreate**——
    // 弹框需要窗口，onCreate 时窗口还没创建，所以弹框不会出现（实测 screenshot 无弹框、数据 -999）。
    this.collectSceneQuietly('onCreate')
    // 2026-12-04 12:0x：**后台周期性采集**。
    // 之前 `setInterval` 只在应用前台跑（`:19` 的注释说「要后台也采需要 workScheduler，另议」）——
    // 现在做了：`repeatCycleTime` 字段确实存在（`@ohos.resourceschedule.workScheduler.d.ts:134`），
    // 真限制是「间隔下限 + 不保证执行」，不是「没有这个字段」。
    this.scheduleBackgroundScene()
  }

  /**
   * 请求场景采集需要的权限（位置 + 日历）。
   * **2026-12-03 23:3x 修**：原来只申请了位置，**日历 `READ_CALENDAR` 声明了但从没运行时申请**——
   * 所以 `DEVICE-STATE.md` 永远写「今天的日程：无」，`guessQuestion` 永远落到「你记得我什么？」。
   * **这是今天第 N 次「声明了 ≠ 申请了 ≠ 拿到了」三层里的第二层缺失。**
   * **幂等**：已授权就不弹框；拒绝过就不再问。失败只打日志。
   */
  private async requestScenePermissions(): Promise<void> {
    try {
      const perms: Permissions[] = [
        'ohos.permission.APPROXIMATELY_LOCATION',
        'ohos.permission.READ_CALENDAR',
      ]
      const atManager = abilityAccessCtrl.createAtManager()
      const result = await atManager.requestPermissionsFromUser(this.context, perms)
      const granted = result.authResults
        .map((code: number, i: number) => `${perms[i]}=${code === 0 ? 'Y' : 'N'}`)
        .join(', ')
      hilog.info(DOMAIN, 'testTag', '场景权限：%{public}s', granted)
    } catch (err) {
      hilog.warn(DOMAIN, 'testTag', '场景权限请求失败：%{public}s', JSON.stringify(err))
    }
  }

  /** 采集一次场景写盘；任何失败都只打日志，不影响主流程。 */
  /**
   * 2026-12-04 12:0x：**注册后台周期性场景采集**（workScheduler）。
   *
   * 间隔：`SCENE_WORK_INTERVAL_MS`。**真实下限取决于系统**（OpenHarmony 3.2 文档说 ≥20 分钟，
   * HarmonyOS 5 问答说 ≥2 小时，另有来源说实际会被节流到 24–48 小时）——**本机未实测**。
   * 先用 20 分钟；改这个常量就能调。
   *
   * 幂等：`startWork` 同一个 `workId` 重复调用不会重复排队（系统按 workId 覆盖）。
   * 失败只吞掉：注册不上等于退回「只有前台采集」，不许影响启动。
   */
  private scheduleBackgroundScene(): void {
    const work: workScheduler.WorkInfo = {
      workId: SCENE_WORK_ID,
      bundleName: 'com.qtepp.harmonygo',
      abilityName: 'SceneWorkAbility',
      isRepeat: true,
      repeatCycleTime: SCENE_WORK_INTERVAL_MS,
      // 2026-12-04 13:2x：**不加这个，手机一重启后台采集就没了**（SDK `:65-73`：
      // 「The task can be restored after the system restarts」）。加了之后重启也能恢复，
      // 不用「打开应用」才重新注册。
      isPersisted: true,
      // 不叠加条件：**条件越多越难触发**（多个来源都提到这条）。
      // 只在联网时跑，因为场景摘要里地点/活动三态依赖网络类型。
      networkType: workScheduler.NetworkType.NETWORK_TYPE_ANY,
    }
    // 2026-12-04 12:0x 修：**同一个 workId 重复 `startWork` 会抛异常**（实测：`scheduled` 之后第二次就是 `schedule-failed`）。
    // 我原来注释写「系统按 workId 覆盖」——**那是猜的，错的**。
    // 正确做法：先 `obtainAllWorks()` 查有没有，有就跳过（幂等）。
    workScheduler.obtainAllWorks()
      .then((works: Array<workScheduler.WorkInfo>) => {
        const existing = works.find((w: workScheduler.WorkInfo) => w.workId === SCENE_WORK_ID)
        if (existing !== undefined) {
          // 2026-12-04 12:4x 修：**不能只看「已存在」就跳过**。
          // 实测踩到：我把间隔从 20 分钟改成 2 小时，重新部署后只记 `already-scheduled`，
          // **旧任务（20 分钟）还挂在系统里，新间隔根本没生效。**
          // **改配置必须让「配置不一致」也被识别出来** —— 比对 `repeatCycleTime`，不一致就取消重排。
          const existingCycle = typeof existing.repeatCycleTime === 'number' ? existing.repeatCycleTime : -1
          const existingPersist = existing.isPersisted === true
          // 2026-12-04 13:2x：**比对要覆盖「所有会变的字段」，不只是间隔**。
          // 昨晚刚踩过「只判存在」的坑；如果只比间隔，**给 WorkInfo 加 `isPersisted` 也会被 already-scheduled 吞掉**——
          // 同一个 bug 换一个字段又出现一次。
          if (existingCycle === SCENE_WORK_INTERVAL_MS && existingPersist === true) {
            recordChain(this.context, 'scene-work', 'already-scheduled')
            hilog.info(DOMAIN, 'testTag', '后台场景采集已存在且配置一致，跳过（%{public}dms, persisted=%{public}s）', existingCycle, String(existingPersist))
            return
          }
          hilog.info(DOMAIN, 'testTag', '后台场景采集配置变化（%{public}d→%{public}d, persisted=%{public}s），取消重排', existingCycle, SCENE_WORK_INTERVAL_MS, String(existingPersist))
          workScheduler.stopWork(existing, true)
          recordChain(this.context, 'scene-work', `cycle-changed:${existingCycle}->${SCENE_WORK_INTERVAL_MS};persisted=${existingPersist}`)
        }
        workScheduler.startWork(work)
        recordChain(this.context, 'scene-work', `scheduled:${SCENE_WORK_INTERVAL_MS}ms`)
        hilog.info(DOMAIN, 'testTag', '后台场景采集已注册（%{public}dms）', SCENE_WORK_INTERVAL_MS)
      })
      .catch((err: Error) => {
        hilog.warn(DOMAIN, 'testTag', '查询后台任务失败：%{public}s', err.message)
        try {
          workScheduler.startWork(work)
          recordChain(this.context, 'scene-work', `scheduled:${SCENE_WORK_INTERVAL_MS}ms`)
        } catch (err2) {
          hilog.warn(DOMAIN, 'testTag', '后台场景采集注册失败：%{public}s', JSON.stringify(err2))
          recordChain(this.context, 'scene-work', 'schedule-failed')
        }
      })
  }

  private collectSceneQuietly(where: string): void {
    // 2026-12-09：同一个 5 分钟节奏顺带刷新 DEVICE-STATE.md——跨日必须刷新，
    // 否则采样（lib/observe.js）与卡片（WidgetState）都会读着昨天的「今日日程」。
    // 判据在 common/DeviceStateRefresh.ets（纯函数，host 侧单测）。
    void NodeHost.get().refreshDeviceStateIfStale(this.context)
    collectScene(true)
      .then((scene) => {
        writeScene(this.context, scene)
        // 2026-12-03 21:2x：**有历史就用滑动窗口摘要**（「过去 1 小时：一直待着」），
        // 没有历史才退回单点（「晚上 · 待着」）。
        // 窗口摘要才是「时空连续」的第一次真正回答——单点只是「此刻」。
        let oneLine = sceneSummary(scene)
        try {
          const recent = readRecentEvents(this.context, 200)
          if (recent.length >= 2) {
            const windowed = bestWindowSummary(recent)
            if (windowed.samples >= 2) {
              oneLine = windowed.text
            }
          }
        } catch {
          // 读历史失败就退回单点，不影响主流程
        }
        hilog.info(DOMAIN, 'testTag', '场景已采集（%{public}s）：%{public}s → %{public}s', where, scene.motion.state, oneLine)
        // B1（2026-12-04 05:3x）：**环 4 场景采集也要进链路**——
        // 否则「请求走完了」和「场景采到了」在 chain 里分不出来。
        recordChain(this.context, 'scene-collected', `${where}:${scene.motion.state}`)
        // 2026-12-03 19:2x：**采集成功后顺手 publish 一次卡片**——否则 state.json 只在
        // 「应用状态变化」时写，场景永远进不去。这是「read 改了但 write 没触发」的补丁。
        if (oneLine.length > 0) {
          // 2026-12-04 06:0x（B2）：**场景摘要必须声明自己是 scene**——
          // 否则它会以默认 kind='answer' 覆盖用户刚看到的答案行。
          WidgetState.publish(this.context, 'idle', oneLine, 'scene')
        }
      })
      .catch((err: Error) => {
        hilog.warn(DOMAIN, 'testTag', '场景采集失败（%{public}s）：%{public}s', where, err.message)
      })
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    this.captureShortcut(want);
    this.captureQuickAsk(want);
    this.recordAppOpen(want);
    void ShareInbox.handleWant(want, this.context);
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onNewWant');
  }

  /**
   * A launcher shortcut carries its id in the want. Publishing it through
   * AppStorage lets the page react even when the ability was already running
   * (onNewWant), instead of only on a cold start.
   */
  private captureShortcut(want: Want): void {
    const params = want.parameters;
    if (params === undefined) {
      return;
    }
    const id = params['shortcutId'];
    if (typeof id === 'string' && id.length > 0) {
      AppStorage.setOrCreate('pendingShortcut', id);
    }
  }

  /**
   * Quick-ask prefill carried by a plain want.
   *
   * The insight-intent executor is the normal path, but `aa start` / a future
   * launcher shortcut can pass the same sentence as `quickAskText`; both end
   * up in QuickAskInbox and only prefill the composer — never auto-send.
   */
  private captureQuickAsk(want: Want): void {
    const params = want.parameters;
    if (params === undefined) {
      return;
    }
    const text = params['quickAskText'];
    if (typeof text === 'string' && text.trim().length > 0) {
      // 2026-12-04：卡片点击（from=widget）= 用户确认了这个猜测 → 自动推理一轮；
      // 其它来源仍然只预填（见 QuickAskInbox 的契约注释）。
      QuickAskInbox.push(text, params['from'] === 'widget');
    }
  }

  /**
   * Every open of this ability is one row in the card metric ledger, tagged by
   * origin. Real card impressions cannot be measured (`onChangeFormVisibility`
   * is system-app-only), so the reliable product number is the *share* of opens
   * that came from the card — open(widget) / all opens.
   *
   * 2026-11-29: `other` was one bucket for icon / notification / share /
   * shortcut / `aa start`, so the denominator could not be explained. Split
   * into mutually exclusive sources, one row per open:
   *   - `widget`   the card's router action carried `params.from = 'widget'`
   *                (see `entry/src/main/ets/form/WidgetCard.ets`)
   *   - `notification` a notification tap carried `params.from = 'notification'`;
   *                `Notify.publish` now attaches a WantAgent that puts that tag
   *                on the want (2026-12-02; device not yet verified — before it,
   *                a tap landed in `icon` and the two were indistinguishable)
   *   - `quickask` the launch want carried `quickAskText` (insight intent or
   *                `aa start --ps quickAskText`)
   *   - `shortcut` the launch want carried `shortcutId` (launcher shortcut)
   *   - `share`    the launch want is the share target (action
   *                `ohos.want.action.sendData`, the one declared in module.json5,
   *                or a uri record); same detection the module's skill declares
   *   - `icon`     everything else — the launcher icon and anything whose want
   *                cannot be told apart
   *
   * The buckets themselves live in `common/LaunchSource.ets` (pure, covered by
   * the host-side suite); this method only forwards the want. Detection reads
   * what the want carries; when a launch cannot be classified it falls into
   * `icon` instead of being guessed. Record-only: a metrics failure must never
   * stop the app.
   */
  private recordAppOpen(want: Want): void {
    try {
      const source = EntryAbility.openSource(want);
      WidgetState.recordOpen(this.context, source);
      hilog.info(DOMAIN, 'testTag', 'Ability opened source=%{public}s', source);
    } catch (err) {
      hilog.warn(DOMAIN, 'testTag', 'Failed to record app open. Cause: %{public}s', JSON.stringify(err));
    }
  }

  /** Classify one launch want; the buckets live in `common/LaunchSource.ets`. */
  private static openSource(want: Want): string {
    return classifyLaunchSource(want);
  }

  onDestroy(): void {
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onDestroy');
    if (this.sceneTimerId >= 0) {
      clearInterval(this.sceneTimerId)
      this.sceneTimerId = -1
    }
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    // Main window is created, set main page for this ability
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onWindowStageCreate');

    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, 'testTag', 'Failed to load the content. Cause: %{public}s', JSON.stringify(err));
        return;
      }
      hilog.info(DOMAIN, 'testTag', 'Succeeded in loading the content.');
      // 2026-12-04 00:2x：**页面加载完再请求权限**——此时窗口已存在，弹框才出得来。
      // 上一版放在 onCreate 里，弹框不出现（截图无弹框、数据 -999）——时机错，不是逻辑错。
      void this.requestScenePermissions()
    });
  }

  onWindowStageDestroy(): void {
    // Main window is destroyed, release UI related resources
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onWindowStageDestroy');
  }

  onForeground(): void {
    // Ability has brought to foreground
    Notify.setForeground(true);
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onForeground');
    markForegroundStart()
    this.collectSceneQuietly('onForeground')
    // 定时采集：前台每 5 分钟一条，让 events.jsonl 连续
    if (this.sceneTimerId < 0) {
      this.sceneTimerId = setInterval(() => {
        this.collectSceneQuietly('interval')
      }, EntryAbility.SCENE_INTERVAL_MS)
    }
  }

  onBackground(): void {
    // Ability has back to background: this is exactly when a finished turn is
    // worth a notification, so the flag is written before anything else.
    Notify.setForeground(false);
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onBackground');
    markForegroundEnd()
    // 回后台停定时器（省电）——回前台 onForeground 会重新启动。
    if (this.sceneTimerId >= 0) {
      clearInterval(this.sceneTimerId)
      this.sceneTimerId = -1
    }
  }
}