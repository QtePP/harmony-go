/**
 * HarmonyGo 2×2 status card (static ArkTS card).
 *
 * Reads the snapshot pushed by the app through formBindingData. Everything is
 * plain text so the card stays readable on both light and dark desktops; the
 * accent colour is chosen by status (green idle / blue running / amber
 * approval). It deliberately shows no message body beyond the sanitized
 * 40-character summary and no path, session id or credential.
 *
 * The whole card is one `FormLink` with a `router` action, so tapping it opens
 * the app (EntryAbility) instead of doing nothing. `FormLink` is the interaction
 * primitive for static widgets (`isDynamic: false` in form_config.json) and
 * needs the explicit bundle/module/ability triple — the system does not infer it.
 *
 * `params.from === 'widget'` is the origin stamp: it is the only way the app can
 * tell "opened from the card" apart from "opened from the launcher icon", i.e.
 * the numerator of the card open rate (denominator = pushes recorded by
 * `WidgetState`, see `card-metrics.jsonl`).
 */
interface CardRouteParams {
  from: string
  /** 2026-11-29：卡片上那个「你可能想问」的问题，点一下直接进输入框。 */
  quickAskText?: string
}

const CARD_ROUTE_PARAMS: CardRouteParams = { from: 'widget' }

@Entry
@Component
struct WidgetCard {
  @LocalStorageProp('statusLabel') statusLabel: string = '空闲'
  @LocalStorageProp('summary') summary: string = '还没有结果，打开 HarmonyGo 问一句'
  @LocalStorageProp('updatedLabel') updatedLabel: string = ''
  @LocalStorageProp('memoryLabel') memoryLabel: string = '还没记住什么'
  @LocalStorageProp('calendarLabel') calendarLabel: string = ''
  @LocalStorageProp('suggestText') suggestText: string = ''
  @LocalStorageProp('accent') accent: string = '#16A34A'

  /**
   * 外层 FormLink 的参数。带上 suggestText 作为 quickAskText——
   * 整张卡都是热区，点哪儿都等于「确认这个猜测」。
   */
  routeParams(): CardRouteParams {
    if (this.suggestText.length > 0) {
      return { from: 'widget', quickAskText: this.suggestText }
    }
    return CARD_ROUTE_PARAMS
  }

  build() {
    FormLink({
      action: 'router',
      bundleName: 'com.qtepp.harmonygo',
      moduleName: 'entry',
      abilityName: 'EntryAbility',
      params: this.routeParams()
    }) {
      Column() {
        Row() {
          Text('HarmonyGo')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor('#6B7280')
          Blank()
          Row() {
            Circle({ width: 6, height: 6 }).fill(this.accent)
            Text(this.statusLabel)
              .fontSize(11)
              .fontColor(this.accent)
              .margin({ left: 4 })
          }
        }
        .width('100%')

        Text(this.summary)
          .fontSize(14)
          .fontColor('#111827')
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .lineHeight(19)
          .margin({ top: 8 })
          .width('100%')
          .layoutWeight(1)

        if (this.calendarLabel.length > 0) {
          Text(this.calendarLabel)
            .fontSize(10)
            .fontColor('#6B7280')
            .margin({ top: 2 })
        }
        Text(this.memoryLabel)
          .fontSize(10)
          .fontColor('#9CA3AF')
          .margin({ top: 2 })
        if (this.suggestText.length > 0) {
          // 2026-11-29：这一行只是显示——点击靠外层 FormLink（ArkUI 的 FormLink 嵌套会被外层吞掉，
          // 实测内层 params 传不进去：点了只跳转、输入框是空的）。
          Text(`「${this.suggestText}」`)
            .fontSize(11)
            .fontColor('#2563EB')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .margin({ top: 4 })
        }
        Text(this.updatedLabel)
          .fontSize(9)
          .fontColor('#9CA3AF')
          .width('100%')
          .maxLines(1)
      }
      .width('100%')
      .height('100%')
      .padding(12)
      .alignItems(HorizontalAlign.Start)
      .justifyContent(FlexAlign.Start)
      .backgroundColor('#F9FAFB')
      .borderRadius(16)
      .border({ width: 1, color: '#E5E7EB' })
    }
    .width('100%')
    .height('100%')
  }
}
