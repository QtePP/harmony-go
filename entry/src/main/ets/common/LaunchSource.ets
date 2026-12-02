import { Want } from '@kit.AbilityKit';

/**
 * Classify one launch want into exactly one open-source bucket.
 *
 * `WidgetState.recordOpen()` appends one row per open, and the card-open share
 * (`open(widget) / all opens`) only answers a question if the denominator can
 * be explained. Buckets, most specific first:
 *
 *   - `widget`       the card's router action carries `params.from = 'widget'`
 *   - `notification` a notification tap carries `params.from = 'notification'`;
 *                    the tag is attached by `Notify.publish`'s WantAgent.
 *                    Without it a tap is byte-identical to the launcher icon.
 *   - `quickask`     the want carries `quickAskText` (insight intent / aa start)
 *   - `shortcut`     the want carries `shortcutId` (launcher shortcut)
 *   - `share`        share-target want (action `ohos.want.action.sendData`, or
 *                    a uri record — the same detection module.json5 declares)
 *   - `icon`         everything else, including a want that cannot be told
 *                    apart. The fallback is deliberately the dull bucket: this
 *                    reads the want only and never guesses.
 *
 * Pure on purpose. The classification used to live inside `EntryAbility`, where
 * no host-side test can reach it — so the only way to learn whether the
 * notification tag worked was a device that had to be unlocked first. Moving it
 * here lets `LocalUnit.test.ets` cover every branch offline, and the device
 * check shrinks to one ledger row.
 *
 * @param want - the launch want from `onCreate` / `onNewWant`.
 * @returns one of `LAUNCH_SOURCES`.
 */
export function classifyLaunchSource(want: Want): string {
  const params = want.parameters;
  if (params !== undefined) {
    if (params['from'] === 'widget') {
      return 'widget';
    }
    if (params['from'] === 'notification') {
      return 'notification';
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

/**
 * The closed set of buckets. Exported so the tests can assert that nothing
 * produces a source outside it (a typo in a return statement would otherwise
 * show up as a ninth, invisible bucket in the metrics).
 */
export const LAUNCH_SOURCES: string[] = ['widget', 'notification', 'quickask', 'shortcut', 'share', 'icon'];
