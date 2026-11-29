import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';
import { ShareInbox } from '../model/ShareInbox'
import { QuickAskInbox } from '../model/QuickAskInbox';
import { Notify } from '../common/Notify';
import { AppConfig } from '../common/AppConfig';
import { WidgetState } from '../common/WidgetState';

const DOMAIN = 0x0000;

export default class EntryAbility extends UIAbility {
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
      QuickAskInbox.push(text);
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
   *   - `quickask` the launch want carried `quickAskText` (insight intent or
   *                `aa start --ps quickAskText`)
   *   - `shortcut` the launch want carried `shortcutId` (launcher shortcut)
   *   - `share`    the launch want is the share target (action
   *                `ohos.want.action.sendData`, the one declared in module.json5,
   *                or a uri record); same detection the module's skill declares
   *   - `icon`     everything else — the launcher icon, a notification tap, and
   *                anything whose want cannot be told apart. A notification tap
   *                currently lands here: the notifications are published without
   *                a wantAgent, so nothing in the want marks it (see .hong/today.md)
   *
   * Detection reads only what the want carries; when a launch cannot be
   * classified it falls into `icon` instead of being guessed. Record-only: a
   * metrics failure must never stop the app.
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

  /** Classify one launch want; most specific first, exactly one bucket. */
  private static openSource(want: Want): string {
    const params = want.parameters;
    if (params !== undefined) {
      if (params['from'] === 'widget') {
        return 'widget';
      }
      const quickAsk = params['quickAskText'];
      if (typeof quickAsk === 'string' && quickAsk.trim().length > 0) {
        return 'quickask';
      }
      const shortcut = params['shortcutId'];
      if (typeof shortcut === 'string' && shortcut.length > 0) {
        return 'shortcut';
      }
    }
    if (want.action === 'ohos.want.action.sendData') {
      return 'share';
    }
    const uri = want.uri;
    if (typeof uri === 'string' && uri.length > 0) {
      return 'share';
    }
    return 'icon';
  }

  onDestroy(): void {
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onDestroy');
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
  }

  onBackground(): void {
    // Ability has back to background: this is exactly when a finished turn is
    // worth a notification, so the flag is written before anything else.
    Notify.setForeground(false);
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onBackground');
  }
}